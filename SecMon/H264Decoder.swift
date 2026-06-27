import Foundation
import CoreMedia
import VideoToolbox

/// Converts raw H.264 AVCC packets into CMSampleBuffers ready for AVSampleBufferDisplayLayer.
///
/// Two fixes vs the old app:
///   1. kCMSampleAttachmentKey_DisplayImmediately = true via CF APIs (not NSMutableDictionary)
///   2. PTS from CMClockGetHostTimeClock() so it matches the running timebase in ViewController

final class H264Decoder {

    private var formatDescription: CMVideoFormatDescription?

    // MARK: - Config (SPS/PPS)

    /// Parse parameter sets from config packet payload and build CMVideoFormatDescription.
    ///
    /// Config payload layout:
    ///   [0..1]  count  (UInt16 BE)
    ///   For each:
    ///     [4 bytes] size (UInt32 BE)
    ///     [size]    raw NAL data (no start code)
    func processConfig(payload: Data) {
        guard payload.count >= 2 else {
            AppLog.warning("Config payload too short (\(payload.count) bytes)", category: .decoder)
            return
        }

        var offset = 0
        guard let count16 = payload.readUInt16BE(at: offset) else {
            AppLog.warning("Config payload too short for count (\(payload.count) bytes)", category: .decoder)
            return
        }
        let count = Int(count16); offset += 2
        guard count >= 2 else {
            if count == 0 {
                AppLog.info("[CONFIG] paramSetCount=0 → keepalive", category: .video)
            } else {
                AppLog.warning("[CONFIG] paramSetCount=\(count) — need at least 2", category: .video)
            }
            return
        }

        AppLog.info("[CONFIG] paramSetCount=\(count) parsing…", category: .video)

        var paramSets: [Data] = []
        for i in 0 ..< count {
            guard offset + 4 <= payload.count else {
                AppLog.error("Config truncated at param set \(i)/\(count)", category: .decoder)
                return
            }
            let size = Int(payload.readUInt32BE(at: offset) ?? 0); offset += 4
            guard size > 0, offset + size <= payload.count else {
                AppLog.error("Config invalid size=\(size) at param set \(i)/\(count)", category: .decoder)
                return
            }
            paramSets.append(Data(payload[offset ..< offset + size]))
            offset += size
        }
        guard paramSets.count >= 2 else {
            AppLog.warning("Only \(paramSets.count) param sets parsed", category: .decoder)
            return
        }

        // Copy into raw memory so pointers stay valid across the API call
        var mems: [UnsafeMutablePointer<UInt8>] = []
        defer { mems.forEach { $0.deallocate() } }

        var ptrs:  [UnsafePointer<UInt8>] = []
        var sizes: [Int] = []

        for ps in paramSets {
            let mem = UnsafeMutablePointer<UInt8>.allocate(capacity: ps.count)
            ps.copyBytes(to: mem, count: ps.count)
            mems.append(mem)
            ptrs.append(UnsafePointer(mem))
            sizes.append(ps.count)
        }

        var desc: CMVideoFormatDescription?
        let status = ptrs.withUnsafeBufferPointer { pBuf in
            sizes.withUnsafeBufferPointer { sBuf in
                CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault,
                    parameterSetCount: paramSets.count,
                    parameterSetPointers: pBuf.baseAddress!,
                    parameterSetSizes: sBuf.baseAddress!,
                    nalUnitHeaderLength: 4,
                    formatDescriptionOut: &desc
                )
            }
        }

        if status == noErr, let d = desc {
            formatDescription = d
            AppLog.info("[CONFIG] paramSetCount=\(count) → OK", category: .video)
        } else {
            AppLog.info("[CONFIG] paramSetCount=\(count) → FAIL \(status)", category: .video)
            AppLog.osStatus("CMVideoFormatDescriptionCreateFromH264ParameterSets", status, category: .video)
        }
    }

    // MARK: - Video frame

    /// Wrap raw AVCC payload in a CMSampleBuffer tagged for immediate display.
    func processFrame(payload: Data, timestamp: UInt64, isIDR: Bool = false) -> CMSampleBuffer? {
        guard let fmt = formatDescription else {
            AppLog.info("[FRAME] dropped — no format description (\(payload.count)b idr=\(isIDR))", category: .video)
            return nil
        }
        guard !payload.isEmpty else {
            AppLog.warning("[FRAME] empty payload", category: .video)
            return nil
        }

        let pts = CMClockGetTime(CMClockGetHostTimeClock())
        AppLog.info("[FRAME] payload=\(payload.count)b pts=\(pts.seconds) idr=\(isIDR)", category: .video)

        // 1. Allocate CMBlockBuffer and fill with AVCC payload
        var blockBuffer: CMBlockBuffer?
        let bbStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: payload.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: payload.count,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard bbStatus == noErr, let bb = blockBuffer else {
            AppLog.osStatus("CMBlockBufferCreateWithMemoryBlock", bbStatus, category: .decoder)
            return nil
        }

        payload.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            let replaceStatus = CMBlockBufferReplaceDataBytes(
                with: base,
                blockBuffer: bb,
                offsetIntoDestination: 0,
                dataLength: payload.count
            )
            if replaceStatus != noErr {
                AppLog.osStatus("CMBlockBufferReplaceDataBytes", replaceStatus, category: .decoder)
            }
        }

        // 2. PTS = host clock; DisplayImmediately attachment below.
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 60),
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )
        var sampleSize = payload.count
        var sb: CMSampleBuffer?

        let sbStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: bb,
            formatDescription: fmt,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sb
        )
        guard sbStatus == noErr, let sampleBuffer = sb else {
            AppLog.info("[FRAME] CMSampleBufferCreateReady FAIL \(sbStatus)", category: .video)
            AppLog.osStatus("CMSampleBufferCreateReady", sbStatus, category: .video)
            return nil
        }
        AppLog.info("[FRAME] sampleBuffer created OK", category: .video)

        // 3. THE KEY FIX: bypass AVSampleBufferDisplayLayer clock entirely.
        //    Use CF APIs directly — NSMutableDictionary bridging is unreliable on iOS 12.
        if let cfArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true),
           CFArrayGetCount(cfArray) > 0,
           let rawPtr = CFArrayGetValueAtIndex(cfArray, 0) {
            let cfDict = Unmanaged<CFMutableDictionary>.fromOpaque(rawPtr).takeUnretainedValue()
            CFDictionarySetValue(
                cfDict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        } else {
            AppLog.warning("Could not set DisplayImmediately attachment", category: .decoder)
        }

        return sampleBuffer
    }
}

// MARK: - Data helpers

private extension Data {
    func readUInt16BE(at offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= count else { return nil }
        return subdata(in: offset ..< (offset + 2)).withUnsafeBytes { $0.load(as: UInt16.self).bigEndian }
    }
    func readUInt32BE(at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= count else { return nil }
        return subdata(in: offset ..< (offset + 4)).withUnsafeBytes { $0.load(as: UInt32.self).bigEndian }
    }
}

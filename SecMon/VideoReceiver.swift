import Foundation
import Network
import CoreMedia

/// Connects to the Mac agent and feeds decoded CMSampleBuffers to the caller.
final class VideoReceiver {

    private static var host: String { NetworkEndpoints.host }
    private static var port: UInt16 { NetworkEndpoints.videoPort }
    private static let headerSize  = 18
    private static let maxPayload  = 2 * 1024 * 1024
    private static let maxBuffer   = 8 * 1024 * 1024

    private let onFrame:  (CMSampleBuffer) -> Void
    private let onStatus: (String)         -> Void
    private let netQueue = DispatchQueue(label: "com.secmon.app.video-receiver", qos: .userInteractive)

    private var connection: NWConnection?
    private var buffer = Data()
    private let decoder = H264Decoder()
    private var isRunning = false
    private var waitingReconnectWork: DispatchWorkItem?
    private var framesDispatched = 0

    init(onFrame: @escaping (CMSampleBuffer) -> Void,
         onStatus: @escaping (String) -> Void) {
        self.onFrame  = onFrame
        self.onStatus = onStatus
    }

    func connect() {
        netQueue.async { [weak self] in
            guard let self else { return }
            guard !self.isRunning else {
                AppLog.debug("connect() ignored — already running", category: .network)
                return
            }
            self.isRunning = true
            self.framesDispatched = 0
            AppLog.info("VideoReceiver.connect()", category: .network)
            self.openConnection()
        }
    }

    private func postStatus(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onStatus(text)
        }
    }

    private func openConnection() {
        assert(!Thread.isMainThread)
        connection?.cancel()
        buffer.removeAll(keepingCapacity: true)
        AppLog.info("Opening TCP connection to \(Self.host):\(Self.port)", category: .network)
        waitingReconnectWork?.cancel()
        waitingReconnectWork = nil

        guard let ip = IPv4Address(Self.host) else {
            AppLog.error("Invalid host IP: \(Self.host)", category: .network)
            postStatus("Invalid Mac IP: \(Self.host)")
            scheduleReconnect()
            return
        }

        let params = NWParameters.tcp
        params.prohibitExpensivePaths = false

        let conn = NWConnection(
            to: NWEndpoint.hostPort(host: .ipv4(ip), port: NWEndpoint.Port(rawValue: Self.port)!),
            using: params
        )
        connection = conn

        conn.stateUpdateHandler = { [weak self] state in
            self?.netQueue.async {
                self?.handleConnectionState(state, conn: conn)
            }
        }
        conn.start(queue: netQueue)
        postStatus("Connecting to \(Self.host):\(Self.port)…")
    }

    private func handleConnectionState(_ state: NWConnection.State, conn: NWConnection) {
        switch state {
        case .ready:
            waitingReconnectWork?.cancel()
            waitingReconnectWork = nil
            AppLog.info("Connection ready", category: .network)
            postStatus("Connected ✓")
            receiveLoop(on: conn)
        case .waiting(let err):
            let detail = Self.describe(err)
            AppLog.warning("Connection waiting: \(detail)", category: .network)
            postStatus("Waiting…\n\(detail)\n\nMac: \(Self.host):\(Self.port)")
            scheduleWaitingReconnect()
        case .failed(let err):
            let detail = Self.describe(err)
            AppLog.error("Connection failed: \(detail)", category: .network)
            postStatus("Failed: \(detail)\nRetrying…")
            scheduleReconnect()
        case .cancelled:
            AppLog.info("Connection cancelled", category: .network)
            isRunning = false
        case .setup:
            AppLog.debug("Connection setup", category: .network)
        case .preparing:
            AppLog.debug("Connection preparing", category: .network)
        @unknown default:
            AppLog.warning("Connection unknown state: \(state)", category: .network)
        }
    }

    private func scheduleWaitingReconnect() {
        waitingReconnectWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning else { return }
            AppLog.warning("Waiting timeout — reconnecting", category: .network)
            self.scheduleReconnect()
        }
        waitingReconnectWork = work
        netQueue.asyncAfter(deadline: .now() + 8, execute: work)
    }

    private func scheduleReconnect() {
        waitingReconnectWork?.cancel()
        waitingReconnectWork = nil
        AppLog.info("Scheduling reconnect in 2s", category: .network)
        connection?.cancel()
        connection = nil
        netQueue.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.isRunning else { return }
            self.openConnection()
        }
    }

    private func receiveLoop(on conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            self.netQueue.async {
                if let error {
                    AppLog.error("Receive error: \(error)", category: .network)
                    self.scheduleReconnect()
                    return
                }
                if isComplete {
                    AppLog.warning("Connection closed by peer (isComplete)", category: .network)
                    self.scheduleReconnect()
                    return
                }
                if let data, !data.isEmpty {
                    self.buffer.append(data)
                    self.processBuffer()
                }
                guard conn === self.connection else { return }
                self.receiveLoop(on: conn)
            }
        }
    }

    private func processBuffer() {
        if buffer.count > Self.maxBuffer {
            AppLog.error("Buffer overflow (\(buffer.count) bytes) — clearing", category: .network)
            buffer.removeAll(keepingCapacity: true)
            return
        }

        // Copy to contiguous storage — avoids Swift Data slice traps on iOS 12.
        if !buffer.isEmpty {
            buffer = Data(buffer)
        }

        while buffer.count >= Self.headerSize {
            let header = [UInt8](buffer.prefix(Self.headerSize))
            guard header.count == Self.headerSize else { break }

            guard header[0] == 0x45, header[1] == 0x46, header[2] == 0x52, header[3] == 0x4D else {
                buffer.removeFirst(1)
                continue
            }
            guard header[4] == 0x01 else {
                buffer.removeFirst(1)
                continue
            }

            let payloadLen = Int(header.readUInt32BE(at: 14))
            guard payloadLen >= 0, payloadLen <= Self.maxPayload else {
                AppLog.warning("Invalid payload length \(payloadLen) — resyncing", category: .network)
                buffer.removeFirst(1)
                continue
            }

            let total = Self.headerSize + payloadLen
            guard buffer.count >= total else { break }

            let frameType = header[5]
            let timestamp = header.readUInt64BE(at: 6)
            let payload = payloadLen > 0 ? Data(buffer.prefix(total).dropFirst(Self.headerSize)) : Data()
            buffer.removeFirst(total)

            dispatch(frameType: frameType, timestamp: timestamp, payload: payload)
        }
    }

    private func dispatch(frameType: UInt8, timestamp: UInt64, payload: Data) {
        AppLog.info("[PKT] type=\(frameType) len=\(payload.count)", category: .network)

        switch frameType {
        case 2:
            if payload.count < 2 {
                AppLog.info("Mac ping / empty config (\(payload.count) bytes)", category: .network)
                return
            }
            decoder.processConfig(payload: payload)

        case 0, 1:
            deliverFrame(payload: payload, timestamp: timestamp, isIDR: frameType == 0)

        default:
            AppLog.warning("Unknown frameType=\(frameType), payload=\(payload.count) bytes", category: .network)
        }
    }

    private func deliverFrame(payload: Data, timestamp: UInt64, isIDR: Bool) {
        framesDispatched += 1
        guard let sb = decoder.processFrame(payload: payload, timestamp: timestamp, isIDR: isIDR) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onFrame(sb)
        }
    }

    private static func describe(_ error: NWError) -> String {
        let ns = error as NSError
        return "\(error.localizedDescription) (domain=\(ns.domain) code=\(ns.code))"
    }
}

private extension Array where Element == UInt8 {
    func readUInt32BE(at offset: Int) -> UInt32 {
        UInt32(self[offset]) << 24 | UInt32(self[offset + 1]) << 16
            | UInt32(self[offset + 2]) << 8 | UInt32(self[offset + 3])
    }

    func readUInt64BE(at offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for i in 0 ..< 8 {
            value = (value << 8) | UInt64(self[offset + i])
        }
        return value
    }
}

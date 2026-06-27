import Foundation
import os

enum AppLog {
    private static let subsystem = "com.secmon.app"
    private static let logFileName = "secmon.log"

    private static let general = OSLog(subsystem: subsystem, category: "general")
    private static let network  = OSLog(subsystem: subsystem, category: "network")
    private static let decoder  = OSLog(subsystem: subsystem, category: "decoder")
    private static let video    = OSLog(subsystem: subsystem, category: "video")
    private static let ui       = OSLog(subsystem: subsystem, category: "ui")

    enum Category {
        case general, network, decoder, video, ui
    }

    static var deviceLogPath: String {
        logFileURL()?.path ?? "Documents/\(logFileName)"
    }

    static func debug(_ message: String, category: Category = .general, file: String = #file, function: String = #function, line: Int = #line) {
        log(message, type: .debug, category: category, file: file, function: function, line: line)
    }

    static func info(_ message: String, category: Category = .general, file: String = #file, function: String = #function, line: Int = #line) {
        log(message, type: .info, category: category, file: file, function: function, line: line)
    }

    static func warning(_ message: String, category: Category = .general, file: String = #file, function: String = #function, line: Int = #line) {
        log(message, type: .default, category: category, file: file, function: function, line: line)
    }

    static func error(_ message: String, category: Category = .general, file: String = #file, function: String = #function, line: Int = #line) {
        log(message, type: .error, category: category, file: file, function: function, line: line)
    }

    static func fault(_ message: String, category: Category = .general, file: String = #file, function: String = #function, line: Int = #line) {
        log(message, type: .fault, category: category, file: file, function: function, line: line)
    }

    static func osStatus(_ label: String, _ status: OSStatus, category: Category = .decoder, file: String = #file, function: String = #function, line: Int = #line) {
        let hex = String(format: "0x%08X", UInt32(bitPattern: status))
        error("\(label): OSStatus \(status) (\(hex))", category: category, file: file, function: function, line: line)
    }

    static func installCrashHandlers() {
        appendToFileSync("=== SecMon session \(isoTimestamp()) ===\n")
        NSSetUncaughtExceptionHandler(secMonUncaughtExceptionHandler)
    }

    private static func log(_ message: String, type: OSLogType, category: Category, file: String, function: String, line: Int) {
        let fileName = (file as NSString).lastPathComponent
        let formatted = "[\(isoTimestamp())] [\(categoryLabel(category))] [\(fileName):\(line)] \(function) — \(message)"
        let log = logFor(category)
        os_log("%{public}@", log: log, type: type, formatted)
        NSLog("[SecMon] %@", formatted)
        fputs("[SecMon] \(formatted)\n", stderr)
        appendToFile("\(formatted)\n")
    }

    /// Synchronous file append — async queue loses lines when the process dies right after launch.
    private static func appendToFile(_ line: String) {
        appendToFileSync(line)
    }

    private static func appendToFileSync(_ line: String) {
        guard let url = logFileURL(), let data = line.data(using: .utf8) else { return }
        let path = url.path
        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: data)
            return
        }
        // FileHandle(forWritingTo:) requires iOS 13+; forUpdatingAtPath works on iOS 12.
        if let handle = FileHandle(forUpdatingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(data)
            handle.closeFile()
        } else if let existing = try? Data(contentsOf: url) {
            var combined = existing
            combined.append(data)
            try? combined.write(to: url, options: .atomic)
        }
    }

    fileprivate static func writeFault(_ message: String) {
        let line = "[\(isoTimestamp())] [FAULT] \(message)\n"
        NSLog("[SecMon] FAULT: %@", message)
        fputs("[SecMon] \(line)", stderr)
        appendToFileSync(line)
    }

    private static func logFileURL() -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent(logFileName)
    }

    private static func logFor(_ category: Category) -> OSLog {
        switch category {
        case .general: return general
        case .network: return network
        case .decoder: return decoder
        case .video:   return video
        case .ui:       return ui
        }
    }

    private static func categoryLabel(_ category: Category) -> String {
        switch category {
        case .general: return "general"
        case .network: return "network"
        case .decoder: return "decoder"
        case .video:   return "video"
        case .ui:       return "ui"
        }
    }

    private static func isoTimestamp() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: Date())
    }
}

private func secMonUncaughtExceptionHandler(_ exception: NSException) {
    let msg = "Uncaught exception: \(exception.name.rawValue) — \(exception.reason ?? "no reason")\n\(exception.callStackSymbols.joined(separator: "\n"))"
    AppLog.writeFault(msg)
}

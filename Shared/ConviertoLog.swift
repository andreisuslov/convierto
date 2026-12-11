import Foundation
import os

/// Logging shared by the app, the Finder extension and the conversion helper.
///
/// Each message goes to the system log (subsystem `Minimal.Convierto`, visible in
/// Console.app) and to `~/Library/Logs/Convierto/Convierto.log`, a plain text file
/// that survives restarts and can be attached to a bug report. The file stays on
/// this Mac; it is rotated to `Convierto.log.1` at 2 MB.
///
/// This file must stay extension-safe (Foundation and os only).
struct ConviertoLog {
    static let subsystem = "Minimal.Convierto"

    private let category: String
    private let logger: Logger

    init(category: String) {
        self.category = category
        self.logger = Logger(subsystem: Self.subsystem, category: category)
    }

    func info(_ message: String) {
        logger.info("\(message, privacy: .public)")
        LogFile.shared.append(level: "INFO", category: category, message: message)
    }

    func error(_ message: String) {
        logger.error("\(message, privacy: .public)")
        LogFile.shared.append(level: "ERROR", category: category, message: message)
    }
}

final class LogFile: @unchecked Sendable {
    static let shared = LogFile()

    /// The real `~/Library/Logs/Convierto`, not the sandbox container's copy.
    static var directory: URL {
        let home = getpwuid(getuid()).flatMap { String(validatingUTF8: $0.pointee.pw_dir) }
            ?? NSHomeDirectory()
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Logs/Convierto", isDirectory: true)
    }

    static var fileURL: URL { directory.appendingPathComponent("Convierto.log") }

    private let queue = DispatchQueue(label: "Minimal.Convierto.LogFile")
    private let maxBytes = 2_000_000
    private let process = ProcessInfo.processInfo.processName
    private let timestamp: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = .current
        return formatter
    }()

    func append(level: String, category: String, message: String) {
        let date = Date()
        queue.async { [self] in
            let line = "\(timestamp.string(from: date)) [\(level)] \(process)/\(category): \(message)\n"
            write(Data(line.utf8))
        }
    }

    private func write(_ data: Data) {
        let fileManager = FileManager.default
        let url = Self.fileURL
        do {
            try fileManager.createDirectory(at: Self.directory, withIntermediateDirectories: true)
            if let size = try? fileManager.attributesOfItem(atPath: url.path)[.size] as? Int, size > maxBytes {
                let rotated = url.appendingPathExtension("1")
                try? fileManager.removeItem(at: rotated)
                try? fileManager.moveItem(at: url, to: rotated)
            }
            if !fileManager.fileExists(atPath: url.path) {
                fileManager.createFile(atPath: url.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch {
            // Never let logging break a conversion; the system log still has the message.
        }
    }
}

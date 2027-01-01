//
//  DebugLogger.swift
//  DockZoom
//

import Foundation
import AppKit
import Darwin

final class DebugLogger {
    static let shared = DebugLogger()

    private let queue = DispatchQueue(label: "com.dockzoom.logger")
    private let fileURL: URL
    private var fileHandle: FileHandle?
    private let maxFileSize: UInt64 = 2 * 1024 * 1024

    /// 用户设置里的日志开关（默认开）
    private let stateLock = NSLock()
    private var loggingEnabled = true
    var enabled: Bool {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return loggingEnabled
        }
        set {
            stateLock.lock()
            loggingEnabled = newValue
            stateLock.unlock()
        }
    }

    init(directory: URL? = nil) {
        let dir = directory ?? FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/DockZoom", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("dockzoom.log")
        rotateIfNeeded()
    }

    func log(_ message: String) {
        guard enabled else { return }
        let date = Date()
        queue.async { [weak self] in
            NSLog("DockZoom: %@", message)
            self?.write("[\(Self.formatter.string(from: date))] \(message)\n")
        }
    }

    func flush() {
        queue.sync { try? fileHandle?.synchronize() }
    }

    func openLogDirectory() {
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }

    private func write(_ line: String) {
        // Reopen after rotation and append at write time. Another instance may
        // have logged a message since the previous write during a relaunch.
        let fd = Darwin.open(fileURL.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return }
        try? fileHandle?.close()
        fileHandle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try? fileHandle?.write(contentsOf: Data(line.utf8))
        rotateIfNeeded()
    }

    private func rotateIfNeeded() {
        guard let size = try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? UInt64,
              size > maxFileSize else { return }
        try? fileHandle?.close()
        fileHandle = nil
        let backup = fileURL.deletingPathExtension()
            .appendingPathExtension("log.1")
        _ = rename(fileURL.path, backup.path)
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()
}

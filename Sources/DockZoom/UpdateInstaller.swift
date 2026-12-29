import AppKit
import Foundation
import Darwin

enum UpdateFailure: LocalizedError {
    case invalidSignature, wrongBundle, unsupportedLocation, companionActive, installFailed, rollbackFailed, unavailable
    var errorDescription: String? {
        switch self {
        case .invalidSignature: return "更新签名不匹配，已停止安装。"
        case .wrongBundle: return "安装包中的应用、签名或版本不符合要求。"
        case .unsupportedLocation: return "需将 DockZoom 放在可写的「应用程序」文件夹中。"
        case .companionActive: return "请先关闭开关和卸载器，自动更新稍后会重试。"
        case .installFailed: return "未能完成更新，已保留原版本。"
        case .rollbackFailed: return "回退未完成，请使用本地备份重新安装。"
        case .unavailable: return "暂时无法获取 GitHub 正式发布信息。"
        }
    }
}

/// A prepared transaction stages the new bundles on the destination volume.
/// Each exchange leaves the previous bundle intact in the private staging directory.
final class UpdateTransaction {
    private let fm = FileManager.default
    private let destination: URL
    let staging: URL
    private let names: [String]
    private var swapped: [String] = []
    private var keepFiles = false

    init(destination: URL, names: [String]) throws {
        self.destination = destination
        self.names = names
        staging = destination.appendingPathComponent(".dockzoom-update-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }

    func apply() throws {
        do {
            for name in names {
                try exchange(name)
                swapped.append(name)
            }
        } catch {
            try rollback()
            throw UpdateFailure.installFailed
        }
    }

    func rollback() throws {
        while let name = swapped.last {
            do { try exchange(name) } catch {
                keepFiles = true
                throw UpdateFailure.rollbackFailed
            }
            swapped.removeLast()
        }
    }

    private func exchange(_ name: String) throws {
        let old = destination.appendingPathComponent(name, isDirectory: true)
        let new = staging.appendingPathComponent(name, isDirectory: true)
        for url in [old, new] {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else { throw UpdateFailure.wrongBundle }
        }
        guard renameatx_np(AT_FDCWD, old.path, AT_FDCWD, new.path, UInt32(RENAME_SWAP)) == 0 else {
            throw UpdateFailure.installFailed
        }
    }

    func cleanUp() {
        if !keepFiles { try? fm.removeItem(at: staging) }
    }
}

enum UpdateInstaller {
    struct Component {
        let file: String
        let identifier: String
    }
    // Replace the main application last. Respect optional companions that were never installed.
    static let components = [
        Component(file: "DockZoom 开关.app", identifier: "com.dockzoom.launcher"),
        Component(file: "卸载 DockZoom.app", identifier: "com.dockzoom.uninstaller"),
        Component(file: "DockZoom.app", identifier: "com.dockzoom.app")
    ]
    static let applications = URL(fileURLWithPath: "/Applications", isDirectory: true)
    static var companionActive: Bool {
        components.dropLast().contains { item in
            NSRunningApplication.runningApplications(withBundleIdentifier: item.identifier).contains { !$0.isTerminated }
        }
    }

    static func publicKey(in bundle: URL) throws -> Data {
        let url = bundle.appendingPathComponent("Contents/Resources/UpdatePublicKey.txt")
        guard let encoded = try? Data(contentsOf: url), let key = Data(base64Encoded: encoded) else {
            throw UpdateFailure.invalidSignature
        }
        return key
    }

    static func validateBundle(_ url: URL, component: Component, version: String) throws {
        let fm = FileManager.default
        guard url.standardizedFileURL.path == url.resolvingSymlinksInPath().path,
              let plist = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              plist["CFBundleIdentifier"] as? String == component.identifier,
              plist["CFBundlePackageType"] as? String == "APPL",
              plist["CFBundleShortVersionString"] as? String == version,
              let executable = plist["CFBundleExecutable"] as? String,
              executable == String(component.file.dropLast(4)),
              fm.isExecutableFile(atPath: url.appendingPathComponent("Contents/MacOS/" + executable).path)
        else { throw UpdateFailure.wrongBundle }
        if let minimum = plist["LSMinimumSystemVersion"] as? String {
            let os = ProcessInfo.processInfo.operatingSystemVersion
            guard !UpdateChecker.isNewer(minimum, than: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")
            else { throw UpdateFailure.wrongBundle }
        }
        // DockZoom's universal bundles contain only ordinary files and directories.
        var readFailed = false
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.isSymbolicLinkKey],
                                            options: [], errorHandler: { _, _ in readFailed = true; return false }) else {
            throw UpdateFailure.wrongBundle
        }
        for case let child as URL in enumerator {
            guard try child.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
                throw UpdateFailure.wrongBundle
            }
        }
        guard !readFailed else { throw UpdateFailure.wrongBundle }
        try run("/usr/bin/codesign", ["--verify", "--all-architectures", "--deep", "--strict", url.path])
    }

    static func prepare(image: Data, signature: Data, package: ReleasePackage,
                        destination: URL, currentBundle: URL) throws -> UpdateTransaction {
        let fm = FileManager.default
        let key = try publicKey(in: currentBundle)
        guard package.verify(image, signature: signature, publicKey: key) else { throw UpdateFailure.invalidSignature }
        guard currentBundle.standardizedFileURL.path == destination.appendingPathComponent("DockZoom.app").path,
              fm.isWritableFile(atPath: destination.path) else { throw UpdateFailure.unsupportedLocation }
        let selected = components.filter { fm.fileExists(atPath: destination.appendingPathComponent($0.file).path) }
        guard selected.last?.identifier == "com.dockzoom.app" else { throw UpdateFailure.unsupportedLocation }
        let temporary = fm.temporaryDirectory.appendingPathComponent("DockZoom-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: temporary, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let disk = temporary.appendingPathComponent("download.dmg")
        let mount = temporary.appendingPathComponent("readonly", isDirectory: true)
        var mounted = false
        defer {
            if mounted {
                do {
                    try run("/usr/bin/hdiutil", ["detach", mount.path])
                    mounted = false
                } catch { DebugLogger.shared.log("暂时无法卸载更新镜像") }
            }
            if !mounted { try? fm.removeItem(at: temporary) }
        }
        try image.write(to: disk, options: .withoutOverwriting)
        try run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", mount.path, disk.path])
        mounted = true
        let transaction = try UpdateTransaction(destination: destination, names: selected.map(\.file))
        do {
            for item in selected {
                let existing = destination.appendingPathComponent(item.file, isDirectory: true)
                let source = mount.appendingPathComponent(item.file, isDirectory: true)
                let target = transaction.staging.appendingPathComponent(item.file, isDirectory: true)
                guard existing.resolvingSymlinksInPath().path == existing.path,
                      let previous = NSDictionary(contentsOf: existing.appendingPathComponent("Contents/Info.plist")),
                      previous["CFBundleIdentifier"] as? String == item.identifier,
                      let old = previous["CFBundleShortVersionString"] as? String,
                      !UpdateChecker.isNewer(old, than: package.version),
                      item.identifier != "com.dockzoom.app" || UpdateChecker.isNewer(package.version, than: old)
                else { throw UpdateFailure.wrongBundle }
                try validateBundle(source, component: item, version: package.version)
                try fm.copyItem(at: source, to: target)
                try validateBundle(target, component: item, version: package.version)
                if item.identifier == "com.dockzoom.app" {
                    guard try publicKey(in: target) == key else { throw UpdateFailure.invalidSignature }
                }
            }
            return transaction
        } catch {
            transaction.cleanUp()
            throw error
        }
    }

    static func saveBackup(_ transaction: UpdateTransaction, in folder: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let draft = folder.appendingPathComponent(UUID().uuidString + ".zip")
        let final = folder.appendingPathComponent("Previous.zip")
        defer { try? fm.removeItem(at: draft) }
        try run("/usr/bin/ditto", ["-c", "-k", transaction.staging.path, draft.path])
        guard rename(draft.path, final.path) == 0 else { throw UpdateFailure.installFailed }
    }

    private static func run(_ path: String, _ args: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateFailure.installFailed }
    }
}

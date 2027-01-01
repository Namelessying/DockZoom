import Foundation
import AppKit
import SwiftUI

/// State and scheduling live on the main queue. Verification, staging, backups
/// and disk image operations run separately from the UI and Dock event tap.
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()
    typealias Request = (URL, Int, @escaping (Result<Data, Error>) -> Void) -> URLSessionDataTask?
    private let request: Request
    private let defaults: UserDefaults
    private let settings: SettingsManager
    private let now: () -> Date
    private let lastCheckKey = "LastUpdateCheckDate"
    private let worker = DispatchQueue(label: "com.dockzoom.install", qos: .utility)
    private var timer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var task: URLSessionDataTask?
    private var generation = 0
    private var wantsFeedback = false
    @Published private(set) var installing = false
    private var preparations = 0
    var protectingFiles: Bool { installing || preparations > 0 }
    // A successful metadata fetch and a completed installation are distinct.
    // Keep the shorter retry deadline across restarts, even with a recent check.
    private var retryAt: Date? {
        get { defaults.object(forKey: "NextUpdateRetryDate") as? Date }
        set { defaults.set(newValue, forKey: "NextUpdateRetryDate") }
    }
    private let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? kDockZoomVersion
    private let releases = URL(string: "https://github.com/Namelessying/DockZoom/releases/latest")!

    @Published private(set) var busy = false
    @Published private(set) var status = ""
    @Published private(set) var automatic: Bool
    @Published private(set) var lastCheck: Date?

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init,
         request: @escaping Request = { url, limit, reply in
        ReleaseTransport(limit: limit, completion: reply).start(url)
    }) {
        self.defaults = defaults
        self.now = now
        self.settings = defaults === UserDefaults.standard ? .shared : SettingsManager(defaults: defaults)
        self.automatic = settings.automaticUpdates
        self.lastCheck = defaults.object(forKey: lastCheckKey) as? Date
        self.request = request
    }

    func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 15 * 60, repeats: true) { [weak self] _ in self?.check(manual: false) }
        t.tolerance = 45
        RunLoop.main.add(t, forMode: .common)
        timer = t
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.check(manual: false) }
        check(manual: false)
    }

    func setAutomatic(_ enabled: Bool) {
        guard !installing, enabled != automatic else { return }
        settings.automaticUpdates = enabled
        automatic = enabled
        retryAt = nil
        if enabled {
            check(manual: false, force: true)
        } else {
            // Opting out also cancels a check that was started manually while auto-update was on.
            generation &+= 1
            wantsFeedback = false
            task?.cancel()
            task = nil
            busy = false
            status = "已关闭自动更新"
        }
    }

    func check(manual: Bool, force: Bool = false) {
        guard !busy else { return }
        wantsFeedback = manual
        if !manual {
            guard automatic else { return }
            if !force {
                let date = now()
                if let retryAt {
                    let remaining = retryAt.timeIntervalSince(date)
                    // Retry deadlines never exceed a day. Recover after a clock reset.
                    if remaining > 0 && remaining <= 86400 { return }
                } else if !UpdateSchedule.isDue(enabled: true, last: lastCheck, now: date) { return }
            }
        }
        busy = true
        status = "正在检查正式版…"
        generation &+= 1
        let id = generation
        task = request(DockRelease.latestURL, 1024 * 1024) { [weak self] result in
            guard let self, self.generation == id else { return }
            guard let data = self.received(result) else { return }
            guard let release = try? JSONDecoder().decode(DockRelease.self, from: data),
                  let version = release.version else {
                self.fail(UpdateFailure.unavailable, retryIn: 3600)
                return
            }
            self.lastCheck = self.now()
            self.defaults.set(self.lastCheck, forKey: self.lastCheckKey)
            self.retryAt = nil
            guard Self.isNewer(version, than: self.current) else {
                let feedback = self.wantsFeedback
                self.finish("没有更新版本")
                if feedback { self.notify("没有可用的新版本", "当前版本 \(self.current)，GitHub 最新正式版 \(version)。") }
                return
            }
            guard let package = release.package(after: self.current) else {
                self.fail(UpdateFailure.invalidSignature, retryIn: 86400,
                          message: "发现 \(version)，缺少可验证的安装包。")
                return
            }
            if self.wantsFeedback && !self.automatic {
                let alert = DockZoomIcon.alert()
                alert.messageText = "发现 DockZoom \(version)"
                alert.informativeText = "安装后将自动重新启动 DockZoom，并保留上一版备份。"
                alert.addButton(withTitle: "下载并安装")
                alert.addButton(withTitle: "稍后")
                guard alert.runModal() == .alertFirstButtonReturn else {
                    self.finish("可更新到 \(version)")
                    return
                }
            }
            guard !UpdateInstaller.companionActive else { self.fail(UpdateFailure.companionActive, retryIn: 900); return }
            guard Bundle.main.bundleURL.path == "/Applications/DockZoom.app" else {
                self.fail(UpdateFailure.unsupportedLocation, retryIn: 86400)
                return
            }
            self.download(package, id: id)
        }
    }

    private func received(_ response: Result<Data, Error>, expectedSize: Int? = nil) -> Data? {
        switch response {
        case .success(let data) where expectedSize == nil || data.count == expectedSize:
            return data
        case .failure(let error as ReleaseTransport.RejectedResponse):
            fail(error, retryIn: 3600, message: error.localizedDescription)
        default:
            fail(UpdateFailure.unavailable, retryIn: 3600)
        }
        return nil
    }

    private func download(_ package: ReleasePackage, id: Int) {
        status = "正在下载 \(package.version)…"
        task = request(package.signatureURL, package.signatureSize) { [weak self] response in
            guard let self, self.generation == id else { return }
            guard let signature = self.received(response, expectedSize: package.signatureSize) else { return }
            self.task = self.request(package.imageURL, package.byteCount) { [weak self] response in
                guard let self, self.generation == id else { return }
                guard let data = self.received(response, expectedSize: package.byteCount) else { return }
                self.prepare(data, signature: signature, package: package, id: id)
            }
        }
    }

    private func prepare(_ data: Data, signature: Data, package: ReleasePackage, id: Int) {
        status = "正在验证更新…"
        preparations += 1
        let main = Bundle.main.bundleURL
        worker.async {
            let result = Result {
                try UpdateInstaller.prepare(image: data, signature: signature, package: package,
                                            destination: UpdateInstaller.applications, currentBundle: main)
            }
            DispatchQueue.main.async {
                self.preparations -= 1
                guard id == self.generation else {
                    if case .success(let transaction) = result { transaction.cleanUp() }
                    return
                }
                switch result {
                case .failure(let error): self.fail(error, retryIn: 3600)
                case .success(let transaction):
                    guard self.automatic || self.wantsFeedback, !UpdateInstaller.companionActive else {
                        transaction.cleanUp()
                        self.fail(UpdateFailure.companionActive, retryIn: 900)
                        return
                    }
                    self.install(transaction, version: package.version)
                }
            }
        }
    }

    private func install(_ transaction: UpdateTransaction, version: String) {
        installing = true
        status = "正在安装 \(version)…"
        let main = Bundle.main.bundleURL
        worker.async {
            do {
                try transaction.apply()
                let support = try FileManager.default.url(for: .applicationSupportDirectory,
                    in: .userDomainMask, appropriateFor: nil, create: true)
                try UpdateInstaller.saveBackup(transaction, in: support.appendingPathComponent("DockZoom/Updates"))
                DispatchQueue.main.async { self.relaunch(main, transaction: transaction) }
            } catch { self.recover(transaction, error: error) }
        }
    }

    private func relaunch(_ url: URL, transaction: UpdateTransaction) {
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        options.createsNewApplicationInstance = true
        options.arguments = ["--after-update", String(ProcessInfo.processInfo.processIdentifier)]
        NSWorkspace.shared.openApplication(at: url, configuration: options) { app, error in
            DispatchQueue.main.async {
                guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                      app.bundleURL?.path == url.path, error == nil else {
                    self.recover(transaction, error: error ?? UpdateFailure.installFailed)
                    return
                }
                self.waitForLaunch(app, transaction: transaction, attempts: 24)
            }
        }
    }

    private func waitForLaunch(_ app: NSRunningApplication, transaction: UpdateTransaction, attempts: Int) {
        guard !app.isTerminated, attempts > 0 else {
            if !app.isTerminated { app.terminate() }
            recover(transaction, error: UpdateFailure.installFailed)
            return
        }
        if app.isFinishedLaunching {
            transaction.cleanUp()
            installing = false
            DebugLogger.shared.log("已完成更新，准备重新启动")
            NSApp.terminate(nil)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            self.waitForLaunch(app, transaction: transaction, attempts: attempts - 1)
        }
    }

    private func recover(_ transaction: UpdateTransaction, error: Error) {
        worker.async {
            var failure = error
            do { try transaction.rollback() } catch { failure = error }
            transaction.cleanUp()
            let reason = failure
            DispatchQueue.main.async { self.fail(reason, retryIn: 3600) }
        }
    }

    private func finish(_ message: String) {
        busy = false
        installing = false
        wantsFeedback = false
        task = nil
        status = message
        if defaults === UserDefaults.standard { DebugLogger.shared.log("检查更新: \(message)") }
    }

    private func fail(_ error: Error, retryIn: TimeInterval, message: String? = nil) {
        let feedback = wantsFeedback
        retryAt = automatic ? now().addingTimeInterval(retryIn) : nil
        let text = message ?? (error as? UpdateFailure)?.errorDescription ?? UpdateFailure.installFailed.localizedDescription
        finish(text)
        if feedback { notify("暂时无法更新", text, link: true) }
    }

    private func notify(_ title: String, _ message: String, link: Bool = false) {
        let alert = DockZoomIcon.alert()
        alert.messageText = title
        alert.informativeText = message
        if link { alert.addButton(withTitle: "打开发布页") }
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn && link { NSWorkspace.shared.open(releases) }
    }

    private static func components(_ version: String) -> [Int]? {
        let text = version.hasPrefix("v") ? version.dropFirst() : version[...]
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var result: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(part) else { return nil }
            result.append(value)
        }
        return result
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        guard let pa = components(a), let pb = components(b) else { return false }
        for i in 0..<max(pa.count, pb.count) {
            let va = i < pa.count ? pa[i] : 0
            let vb = i < pb.count ? pb[i] : 0
            if va != vb { return va > vb }
        }
        return false
    }
}

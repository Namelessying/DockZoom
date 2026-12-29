import Cocoa
import ServiceManagement
import SwiftUI

enum WindowFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case visible = "可见"
    case minimized = "已收起"

    var id: Self { self }
    var heading: String {
        switch self {
        case .all: return "窗口总数"
        case .visible: return "可见窗口"
        case .minimized: return "已收起窗口"
        }
    }
}

struct AppWindowCount: Identifiable, Equatable {
    let id: String
    let name: String
    var visible: Int
    var minimized: Int
    var url: URL?

    func count(_ filter: WindowFilter) -> Int {
        switch filter {
        case .all: return visible + minimized
        case .visible: return visible
        case .minimized: return minimized
        }
    }
}

struct WindowOverview {
    let rows: [AppWindowCount]
    let visible: Int
    let minimized: Int
    let filter: WindowFilter
    var total: Int {
        switch filter {
        case .all: return visible + minimized
        case .visible: return visible
        case .minimized: return minimized
        }
    }

    init(groups: [AppWindowCount], filter: WindowFilter) {
        self.filter = filter
        visible = groups.reduce(0) { $0 + $1.visible }
        minimized = groups.reduce(0) { $0 + $1.minimized }
        rows = groups.filter { $0.count(filter) > 0 }.sorted {
            let left = $0.count(filter), right = $1.count(filter)
            if left != right { return left > right }
            if $0.name != $1.name { return $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return $0.id < $1.id
        }
    }
}

struct PanelSnapshot {
    var groups: [AppWindowCount] = []
    var trusted = false
    var working = false
    var screenAccess = false
    var sampledAt: Date?

    // The background click tracker deliberately skips AX for visible apps. Only the
    // open overview needs both counts. Never read or persist window titles here.
    static func sample(includeWindows: Bool) -> Self {
        var result = Self(trusted: AccessibilityManager.shared.isTrusted,
                          working: AccessibilityManager.shared.isActuallyWorking(),
                          screenAccess: ScreenCaptureManager.shared.hasPermission())
        guard includeWindows, result.working else { return result }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                     kCGNullWindowID) as? [[String: Any]] else { return result }
        var visible: [pid_t: Set<CGWindowID>] = [:]
        for item in list where WindowStateTracker.isLikelyVisibleWindow(item) {
            guard let pid = item[kCGWindowOwnerPID as String] as? pid_t,
                  let id = item[kCGWindowNumber as String] as? CGWindowID else { continue }
            visible[pid, default: []].insert(id)
        }
        var groups: [String: AppWindowCount] = [:]
        for app in RunningAppsCache.shared.apps() where !app.isHidden && !app.isTerminated {
            guard app.activationPolicy == .regular || SteamHandler.handles(app.bundleIdentifier),
                  let bid = SteamHandler.settingsBundleID(for: app.bundleIdentifier),
                  bid != Bundle.main.bundleIdentifier, bid != "com.dockzoom.launcher" else { continue }
            let pid = app.processIdentifier
            let minimized = WindowThumbnailService.shared.minimizedIDs(for: pid)
            let onScreen = (visible[pid] ?? []).subtracting(minimized)
            if onScreen.isEmpty && minimized.isEmpty { continue }
            var group = groups[bid] ?? AppWindowCount(id: bid, name: SteamHandler.handles(bid) ? "Steam" : app.localizedName ?? bid,
                                                   visible: 0, minimized: 0, url: app.bundleURL)
            group.visible += onScreen.count
            group.minimized += minimized.count
            groups[bid] = group
        }
        result.groups = Array(groups.values)
        result.sampledAt = Date()
        return result
    }
}

enum PanelTab: String, CaseIterable, Identifiable {
    case overview = "总览"
    case general = "通用"
    case shortcuts = "快捷键"
    case excluded = "排除应用"
    case about = "关于"
    var id: Self { self }
}

enum PanelAppearance: String, CaseIterable, Identifiable {
    case system = "跟随系统"
    case light = "浅色"
    case dark = "深色"
    var id: Self { self }
    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// The status popover and the standalone dashboard share selections and preferences.
final class PanelModel: ObservableObject {
    static let shared = PanelModel(settings: .shared)
    let settings: SettingsManager
    @Published var tab: PanelTab = .overview {
        didSet { if oldValue != tab { refresh() } }
    }
    @Published var filter: WindowFilter = .all
    @Published var appearance: PanelAppearance {
        didSet { settings.panelAppearance = appearance }
    }
    @Published private(set) var snapshot: PanelSnapshot
    @Published private(set) var refreshing = false
    @Published var loginError: String?
    private var timer: Timer?
    private var windowOpen = false
    private var popoverOpen = false
    private var refreshPending = false
    private let queue = DispatchQueue(label: "com.dockzoom.overview", qos: .utility)

    init(settings: SettingsManager, snapshot: PanelSnapshot = PanelSnapshot()) {
        self.settings = settings
        self.appearance = settings.panelAppearance
        self.snapshot = snapshot
    }

    var overview: WindowOverview { WindowOverview(groups: snapshot.groups, filter: filter) }

    func binding(_ key: ReferenceWritableKeyPath<SettingsManager, Bool>) -> Binding<Bool> {
        Binding(get: { self.settings[keyPath: key] }, set: { value in
            self.objectWillChange.send()
            self.settings[keyPath: key] = value
        })
    }

    var loginBinding: Binding<Bool> {
        Binding(get: { self.settings.launchAtLoginEnabled }, set: { desired in
            let registered = self.settings.setLaunchAtLogin(desired)
            self.loginError = registered && desired == self.settings.launchAtLoginEnabled
                && SMAppService.mainApp.status != .requiresApproval
                ? nil : "请在系统设置的「登录项与扩展」中确认。"
        })
    }

    func setVisible(_ visible: Bool, popover: Bool) {
        if popover { popoverOpen = visible } else { windowOpen = visible }
        if !windowOpen && !popoverOpen {
            timer?.invalidate()
            timer = nil
            refreshPending = false
            snapshot.groups = []
            snapshot.sampledAt = nil
            return
        }
        if timer == nil {
            let t = Timer(timeInterval: 4, repeats: true) { [weak self] _ in
                self?.refresh()
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        refresh()
    }

    func refresh() {
        guard windowOpen || popoverOpen else { return }
        objectWillChange.send()
        guard popoverOpen || tab == .overview || tab == .general else { return }
        if refreshing { refreshPending = true; return }
        refreshing = true
        let includeWindows = popoverOpen || tab == .overview
        queue.async { [weak self] in
            let fresh = PanelSnapshot.sample(includeWindows: includeWindows)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.refreshing = false
                if self.windowOpen || self.popoverOpen { self.snapshot = fresh }
                if self.refreshPending {
                    self.refreshPending = false
                    self.refresh()
                }
            }
        }
    }

    func togglePause() {
        NotificationCenter.default.post(name: SettingsManager.togglePauseNotification, object: nil)
    }
}

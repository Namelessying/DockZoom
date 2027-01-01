import Cocoa
import XCTest
@testable import DockZoom

final class DockRoutingTests: XCTestCase {
    func testLatePreviewCannotReplaceWindowListFromAfterAClick() {
        let cache = WindowListCache()
        // Deterministically interleave two loads without scheduling a real UI event.
        let preview = cache.value {
            cache.invalidate()
            _ = cache.value { [["window": 2]] }
            return [["window": 1]]
        }
        XCTAssertEqual(preview.first?["window"] as? Int, 2)
        let latest = cache.value { [["window": 2]] }
        XCTAssertEqual(latest.first?["window"] as? Int, 2)
    }

    func testInvalidationDuringSamplingForcesTheNextLoad() {
        let cache = WindowListCache()
        _ = cache.value {
            cache.invalidate()
            return [["window": 1]]
        }
        let latest = cache.value { [] }
        XCTAssertTrue(latest.isEmpty)
    }

    func testOutOfOrderWindowSamplesPreferTheLastStartedRequest() {
        let cache = WindowListCache()
        _ = cache.value {
            _ = cache.value { [["window": 4]] }
            return [["window": 3]]
        }
        XCTAssertEqual(cache.value { [["window": 4]] }.first?["window"] as? Int, 4)
    }

    func testWeChatRapidClickRestoresChatBeforeWindowListsCatchUp() {
        XCTAssertEqual(WeChatHandler.chatAction(active: true, visible: true, minimized: false,
                                               focused: true, recentlyMinimized: true), .restore)
        XCTAssertEqual(WeChatHandler.chatAction(active: true, visible: false, minimized: true,
                                               focused: false, recentlyMinimized: false), .restore)
        XCTAssertEqual(WeChatHandler.chatAction(active: false, visible: true, minimized: false,
                                               focused: nil, recentlyMinimized: false), .activate)
    }

    func testWeChatMainIconReturnsToChatInsteadOfMinimizingItBehindAnArticle() {
        XCTAssertEqual(WeChatHandler.chatAction(active: true, visible: true, minimized: false,
                                               focused: false, recentlyMinimized: false), .activate)
        XCTAssertEqual(WeChatHandler.chatAction(active: true, visible: true, minimized: false,
                                               focused: true, recentlyMinimized: false), .minimize)
    }

    func testWeChatHelperMustBeTheAppItself() {
        XCTAssertTrue(WeChatHandler.isHelperURL(URL(fileURLWithPath: "/Applications/WeChat.app/Contents/Frameworks/WeChatAppEx.app/")))
        XCTAssertFalse(WeChatHandler.isHelperURL(URL(fileURLWithPath: "/Applications/WeChatAppEx.app.bak/Another.app")))
        XCTAssertFalse(WeChatHandler.isHelperURL(URL(fileURLWithPath: "/Applications/WeChatAppEx.app/Contents/Helpers/Other.app")))
        XCTAssertFalse(WeChatHandler.isHelperURL(URL(string: "https://example.com/WeChatAppEx.app")))
    }

    func testModifiedClicksBelongToTheSystem() {
        for flags: CGEventFlags in [.maskControl, .maskCommand, .maskAlternate, .maskShift, [.maskCommand, .maskAlternate]] {
            XCTAssertFalse(DockDecision.handlesClick(flags: flags))
        }
        XCTAssertTrue(DockDecision.handlesClick(flags: .maskAlphaShift))
        XCTAssertTrue(DockDecision.handlesClick(flags: []))
    }

    func testExactBoundaryWinsOverPaddingOfAdjacentIcon() {
        let a = DockIconCache.DockIcon(rect: CGRect(x: 0, y: 0, width: 50, height: 60), title: "A", fileURL: nil, isApp: true)
        let b = DockIconCache.DockIcon(rect: CGRect(x: 50, y: 0, width: 50, height: 60), title: "B", fileURL: nil, isApp: true)
        XCTAssertEqual(DockIconCache.hit(at: CGPoint(x: 51, y: 19), in: [a, b])?.title, "B")
        XCTAssertNil(DockIconCache.hit(at: CGPoint(x: 105, y: 19), in: [a, b]))
    }

    func testExcludedSteamAndProxyIconsMatchBothDirections() throws {
        let suite = "DockRoutingTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsManager(defaults: defaults)
        settings.addBlacklist(SteamHandler.mainBundleID)
        XCTAssertTrue(settings.shouldSkipDockHandling(bundleID: SteamHandler.helperBundleID))
        settings.removeBlacklist(SteamHandler.mainBundleID)
        settings.addBlacklist(SteamHandler.helperBundleID)
        XCTAssertTrue(settings.shouldSkipDockHandling(bundleID: SteamHandler.mainBundleID))
        settings.addBlacklist("local.gemini.proxy")
        XCTAssertTrue(settings.shouldSkipDockHandling(bundleID: "com.google.GeminiMacOS", iconBundleID: "local.gemini.proxy"))
        XCTAssertFalse(settings.shouldSkipDockHandling(bundleID: "com.google.GeminiMacOS"))
        settings.addBlacklist("com.google.GeminiMacOS")
        XCTAssertTrue(settings.shouldSkipDockHandling(bundleID: "com.google.GeminiMacOS", iconBundleID: "local.gemini.proxy"))
    }

    func testSteamPicksWindowOwnerOverAnEmptyHost() {
        let inactiveHost = SteamHandler.rank(visible: 0, active: true, recent: false, regular: true)
        let windowOwner = SteamHandler.rank(visible: 2, active: false, recent: false, regular: false)
        XCTAssertGreaterThan(windowOwner, inactiveHost)
        XCTAssertGreaterThan(SteamHandler.rank(visible: 0, active: false, recent: true, regular: false), inactiveHost)
    }

    func testSteamRestoresTheLastWindowOwnerAfterTheClickAnimation() {
        let host = SteamHandler.rank(visible: 0, active: true, recent: false, regular: true)
        let last = SteamHandler.rank(visible: 0, active: false, recent: false, regular: false, lastOwner: true)
        let visible = SteamHandler.rank(visible: 1, active: false, recent: false, regular: false)
        let recent = SteamHandler.rank(visible: 0, active: false, recent: true, regular: false)
        XCTAssertGreaterThan(last, host)
        XCTAssertGreaterThan(visible, last)
        XCTAssertGreaterThan(recent, last)
    }

    func testSteamForegroundCanBeTheHostWhileAHelperOwnsTheWindow() {
        XCTAssertEqual(SteamHandler.resolvedAction(.activate, ownerActive: false, ownerHidden: false,
                                                    frontmostBundleID: SteamHandler.mainBundleID), .minimize)
        XCTAssertEqual(SteamHandler.resolvedAction(.minimize, ownerActive: true, ownerHidden: false,
                                                    frontmostBundleID: "com.apple.finder"), .activate)
        XCTAssertEqual(SteamHandler.resolvedAction(.restore, ownerActive: false, ownerHidden: false,
                                                    frontmostBundleID: SteamHandler.helperBundleID), .restore)
        XCTAssertEqual(SteamHandler.resolvedAction(.activate, ownerActive: false, ownerHidden: true,
                                                    frontmostBundleID: SteamHandler.mainBundleID), .unhideActivate)
    }

    func testMinimizedFloatingPanelIsNeverRestoredWithOrdinaryWindows() {
        let service = WindowThumbnailService.shared
        func window(_ id: CGWindowID, floating: Bool) -> WindowThumbnailService.WindowInfo {
            .init(pid: 13, windowId: id, title: "Demo", axElement: AXUIElementCreateApplication(13),
                  bounds: CGRect(x: 0, y: 0, width: 300, height: 200), isMinimized: true,
                  isOnScreen: false, isFloating: floating, layer: 0, sharingState: 1)
        }
        let windows = [window(1, floating: true), window(2, floating: false)]
        XCTAssertEqual(service.minimizedWindows(windows).map(\.windowId), [2])
    }

    func testUnexpectedAccessibilityValuesDoNotCrash() {
        let service = WindowThumbnailService.shared
        XCTAssertNil(service.axCGPoint("not an AXValue" as CFString))
        XCTAssertNil(service.axCGSize(NSNumber(value: 12)))
    }

    func testGhostAndVisibleWindowsAreNotRestoredAgain() {
        let targets = DockDecision.restoreIDs(live: [(10, true), (20, false), (40, true)],
                                              remembered: [10, 20, 30, 30])
        XCTAssertEqual(targets, [10, 40, 30])
    }

    func testLiveVisibleCopyOverridesDuplicateMinimizedRecords() {
        for live: [(CGWindowID, Bool)] in [[(10, true), (10, false)], [(10, false), (10, true)]] {
            let targets = DockDecision.restoreIDs(live: live + [(15, true), (15, true)], remembered: [10, 15, 20])
            XCTAssertEqual(targets, [15, 20])
        }
    }

    func testNeverHideFinderAndNeverHidePartiallyMinimizedApps() {
        XCTAssertFalse(DockDecision.canHideAfterFailure(bundleID: "com.apple.finder", attempted: 3, succeeded: 0))
        XCTAssertFalse(DockDecision.canHideAfterFailure(bundleID: "com.example", attempted: 2, succeeded: 1))
        XCTAssertTrue(DockDecision.canHideAfterFailure(bundleID: "com.example", attempted: 2, succeeded: 0))
    }
}

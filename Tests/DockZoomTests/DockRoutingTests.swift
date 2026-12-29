import Cocoa
import XCTest
@testable import DockZoom

final class DockRoutingTests: XCTestCase {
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

    func testNeverHideFinderAndNeverHidePartiallyMinimizedApps() {
        XCTAssertFalse(DockDecision.canHideAfterFailure(bundleID: "com.apple.finder", attempted: 3, succeeded: 0))
        XCTAssertFalse(DockDecision.canHideAfterFailure(bundleID: "com.example", attempted: 2, succeeded: 1))
        XCTAssertTrue(DockDecision.canHideAfterFailure(bundleID: "com.example", attempted: 2, succeeded: 0))
    }
}

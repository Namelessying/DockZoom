import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockZoom

final class PanelTests: XCTestCase {
    private var apps: [AppWindowCount] {
        [AppWindowCount(id: "a", name: "A", visible: 2, minimized: 1),
         AppWindowCount(id: "b", name: "B", visible: 0, minimized: 2),
         AppWindowCount(id: "c", name: "C", visible: 3, minimized: 0)]
    }

    func testCountsAndRankingFollowTheSelectedWindowFilter() {
        let all = WindowOverview(groups: apps, filter: .all)
        XCTAssertEqual(all.total, 8)
        XCTAssertEqual(all.visible, 5)
        XCTAssertEqual(all.minimized, 3)
        XCTAssertEqual(all.rows.map(\.id), ["a", "c", "b"])
        let minimized = WindowOverview(groups: apps, filter: .minimized)
        XCTAssertEqual(minimized.total, 3)
        XCTAssertEqual(minimized.rows.map(\.id), ["b", "a"])
        let visible = WindowOverview(groups: apps, filter: .visible)
        XCTAssertEqual(visible.total, 5)
        XCTAssertEqual(visible.rows.map(\.id), ["c", "a"])
    }

    func testNoWindowsNeverCreatesFakeUsage() {
        let empty = WindowOverview(groups: [], filter: .all)
        XCTAssertTrue(empty.rows.isEmpty)
        XCTAssertEqual(empty.total, 0)
    }

    func testFinderLaunchOpensOverviewWhileLoginAndMaintenanceStayQuiet() {
        XCTAssertTrue(LaunchPolicy.showOverview(arguments: ["DockZoom"], isLoginItem: false))
        XCTAssertTrue(LaunchPolicy.showOverview(arguments: ["DockZoom", "--settings"], isLoginItem: false))
        XCTAssertFalse(LaunchPolicy.showOverview(arguments: ["DockZoom"], isLoginItem: true))
        for flag in ["--background", "--after-update", "--uninstall-cleanup", "--fix-login-item"] {
            XCTAssertFalse(LaunchPolicy.showOverview(arguments: ["DockZoom", flag], isLoginItem: false), flag)
        }
    }

    func testLoginItemAppleEventDoesNotOpenAnUntitledWindow() {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenApplication),
            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        XCTAssertFalse(LaunchPolicy.isLoginOrService(nil))
        XCTAssertFalse(LaunchPolicy.isLoginOrService(event))
        for reason in [keyAELaunchedAsLogInItem, keyAELaunchedAsServiceItem] {
            event.setParam(NSAppleEventDescriptor(enumCode: OSType(reason)), forKeyword: AEKeyword(keyAEPropData))
            XCTAssertTrue(LaunchPolicy.isLoginOrService(event))
        }
    }

    func testApplicationIconDoesNotDependOnTheSystemIconCache() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let resources = folder.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let info = folder.appendingPathComponent("Contents/Info.plist")
        let declared = "DockZoomWindow"
        try (["CFBundleIconFile": declared] as NSDictionary).write(to: info)
        XCTAssertNil(DockZoomIcon.load(from: folder))
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Support/AppIcon.icns")
        try FileManager.default.copyItem(at: file, to: resources.appendingPathComponent(declared + ".icns"))
        XCTAssertNotNil(DockZoomIcon.load(from: folder))
    }
}

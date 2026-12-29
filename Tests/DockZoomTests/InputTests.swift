import XCTest
import Cocoa
@testable import DockZoom

final class InputTests: XCTestCase {
    func testRightShiftIsNotControlOrASecondShortcut() {
        let physicalRightShift = CGEventFlags(rawValue: CGEventFlags.maskShift.rawValue | 0x04)
        XCTAssertEqual(HotkeyManager.normalizedMods(physicalRightShift), [3])
        XCTAssertEqual(HotkeyManager.carbonModifiers(from: UInt32(physicalRightShift.rawValue)),
                       HotkeyManager.carbonModifiers(from: UInt32(CGEventFlags.maskShift.rawValue)))
    }

    func testOnlyFunctionKeysCanBeBoundWithoutModifiers() {
        XCTAssertNil(KeyboardShortcut.recorded(code: 123, flags: [], characters: "\u{f702}"))
        XCTAssertNil(KeyboardShortcut.recorded(code: 0, flags: [], characters: "a"))
        XCTAssertEqual(KeyboardShortcut.recorded(code: 105, flags: [], characters: "\u{f710}")?.displayString, "F13")
        XCTAssertEqual(KeyboardShortcut.recorded(code: 123, flags: .command, characters: "\u{f702}")?.displayString, "⌘←")
    }

    func testDuplicatePauseDeliveriesInEitherOrderToggleOnlyOnce() {
        var gate = PauseKeyGate()
        XCTAssertTrue(gate.accept(at: 20))
        XCTAssertFalse(gate.accept(at: 20.03))
        XCTAssertTrue(gate.accept(at: 21))
        XCTAssertFalse(gate.accept(at: 21.01))
    }

    func testShortcutConflictsIgnoreDifferentDisplayLabels() {
        let a = KeyboardShortcut(keyCode: 0, modifiers: UInt32(CGEventFlags.maskCommand.rawValue), keyName: "A")
        var b = a
        b.keyName = "a"
        XCTAssertTrue(a.matches(b))
        b.keyCode = 1
        XCTAssertFalse(a.matches(b))
    }

    func testOnlyValidNewReleaseTagsOfferAnUpdate() {
        XCTAssertFalse(UpdateChecker.isNewer("v0.2.8", than: "0.2.8"))
        XCTAssertTrue(UpdateChecker.isNewer("v0.2.10", than: "0.2.9"))
        XCTAssertTrue(UpdateChecker.isNewer("v0.3.0", than: "0.2.99"))
        XCTAssertFalse(UpdateChecker.isNewer("v0.2.99", than: "0.3.0"))
        XCTAssertFalse(UpdateChecker.isNewer("0.bad.10", than: "0.2.8"))
        XCTAssertFalse(UpdateChecker.isNewer("1..2", than: "0.2.9"))
        XCTAssertFalse(UpdateChecker.isNewer("1.0.0-beta", than: "0.2.9"))
        XCTAssertFalse(UpdateChecker.isNewer("0.2.9", than: "0.2.9.0"))
    }
}

import XCTest
@testable import DockZoom

final class ShakeTests: XCTestCase {
    func testDraggingTextOrResizingIsNotAWindowShake() {
        var gesture = WindowShake()
        let window = CGRect(x: 12, y: 20, width: 500, height: 400)
        for i in 0..<8 {
            XCTAssertFalse(gesture.moved(window, at: Double(i) * 0.08))
        }
        for i in 0..<8 {
            let resized = CGRect(x: i.isMultiple(of: 2) ? 60 : 12, y: 20,
                                 width: i.isMultiple(of: 2) ? 452 : 500, height: 400)
            XCTAssertFalse(gesture.moved(resized, at: 1 + Double(i) * 0.08))
        }
    }

    func testRapidWindowDirectionChangesTriggerOnce() {
        var gesture = WindowShake()
        var triggered = 0
        for (i, x) in [0, 40, -10, 42, 0, 40, -10].enumerated() {
            if gesture.moved(CGRect(x: x, y: 20, width: 500, height: 400), at: Double(i) * 0.12) {
                triggered += 1
            }
        }
        XCTAssertEqual(triggered, 1)
    }

    func testSlowMovementDoesNotCountAsShake() {
        var gesture = WindowShake()
        for (i, x) in [0, 40, -10, 42, 0, 40, -10].enumerated() {
            XCTAssertFalse(gesture.moved(CGRect(x: x, y: 20, width: 500, height: 400), at: Double(i) * 0.45))
        }
    }
}

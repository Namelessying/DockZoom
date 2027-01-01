import XCTest
@testable import DockZoom

final class ShakeTests: XCTestCase {
    func testShakeAfterDraggingForAWhileStillRecognizesThreeFastReversals() {
        var gesture = WindowShake()
        let samples: [(TimeInterval, CGFloat)] = [(0, 0), (0.7, 70), (0.86, 110),
                                                   (0.97, 66), (1.09, 111), (1.21, 67)]
        let hits = samples.map { time, x in
            gesture.moved(CGRect(x: x, y: 40, width: 640, height: 400), at: time)
        }
        XCTAssertEqual(hits, [false, false, false, false, false, true])
    }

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

    func testShortJitterAndIntermediateSamplesDoNotHideARealReversal() {
        var gesture = WindowShake()
        let positions = [0, 36, 60, 59, 61, 24, 12, 48, 59, 24, 20]
        let hits = positions.enumerated().compactMap { i, x in
            gesture.moved(CGRect(x: x, y: 0, width: 500, height: 400), at: Double(i) * 0.06) ? i : nil
        }
        XCTAssertEqual(hits, [9])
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

import XCTest
import AppKit
@testable import DockZoom

final class HoverTests: XCTestCase {
    func testStationaryCursorDoesNotNeedAnotherMouseMove() {
        let delay = HoverDelay(interval: 0.015)
        let shown = expectation(description: "preview")
        delay.enter(pid: 7) { shown.fulfill() }
        wait(for: [shown], timeout: 1)
    }

    func testMovingToAnotherIconAndLeavingCancelsOlderWork() {
        let delay = HoverDelay(interval: 0.015)
        let stale = expectation(description: "stale preview")
        stale.isInverted = true
        delay.enter(pid: 8) { stale.fulfill() }
        delay.enter(pid: 9) { stale.fulfill() }
        delay.leave()
        wait(for: [stale], timeout: 0.075)
    }

    func testContinuouslyMovingInsideAnIconFiresOnlyOnce() {
        let delay = HoverDelay(interval: 0.015)
        var count = 0
        let shown = expectation(description: "shown")
        for _ in 0..<20 {
            delay.enter(pid: 7) { count += 1; shown.fulfill() }
        }
        wait(for: [shown], timeout: 1)
        XCTAssertEqual(count, 1)
    }

    func testStaleImagesAreIgnoredEvenWhenIndexesAreReused() {
        let model = PreviewBarModel()
        let first = model.beginLoad()
        model.items = [PreviewItem(id: 20, title: "old", isMinimized: false)]
        let second = model.beginLoad()
        model.items = [PreviewItem(id: 20, title: "new", isMinimized: false)]
        let image = NSImage(size: NSSize(width: 2, height: 2))
        model.apply(image: image, to: 20, generation: first)
        XCTAssertNil(model.items[0].image)
        model.apply(image: image, to: 30, generation: second)
        XCTAssertNil(model.items[0].image)
        model.apply(image: image, to: 20, generation: second)
        XCTAssertNotNil(model.items[0].image)
    }
}

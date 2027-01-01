import XCTest
@testable import DockZoom

final class DebugLoggerTests: XCTestCase {
    func testOverlappingInstancesAppendWithoutOverwritingEachOther() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let outgoing = DebugLogger(directory: folder)
        let incoming = DebugLogger(directory: folder)
        outgoing.log("before")
        outgoing.flush()
        incoming.log("正在验证更新")
        incoming.flush()
        outgoing.log("done")
        outgoing.flush()
        let lines = try String(contentsOf: folder.appendingPathComponent("dockzoom.log"), encoding: .utf8)
            .split(separator: "\n").map { $0.components(separatedBy: "] ").last ?? "" }
        XCTAssertEqual(lines, ["before", "正在验证更新", "done"])
    }
}

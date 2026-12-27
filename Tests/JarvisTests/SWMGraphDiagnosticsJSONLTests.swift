import Foundation
import XCTest
@testable import JarvisCore

final class SWMGraphDiagnosticsJSONLTests: XCTestCase {
    func testJSONLPreservesZeroAndRecordedDiagnosticsAndOldRecordsDecode() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let metrics = SWMLiteMetrics(persistURL: url)
        let first = UUID()
        metrics.beginTask(taskID: first, command: "zero", swmEnabled: true)
        _ = metrics.finishTask(taskID: first, succeeded: true)
        let second = UUID()
        metrics.beginTask(taskID: second, command: "events", swmEnabled: true)
        let graph = WorldStateGraph(metrics: metrics)
        graph.invalidateAXEvent(pid: 12, notification: "test")
        XCTAssertNil(graph.freshAffordance(matching: "missing"))
        _ = metrics.finishTask(taskID: second, succeeded: true)
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let zero = try decoder.decode(SWMLiteTaskMetrics.self, from: Data(lines[0].utf8))
        XCTAssertEqual(zero.graphDiagnostics?.cacheLookupAttempts, 0)
        let recorded = try decoder.decode(SWMLiteTaskMetrics.self, from: Data(lines[1].utf8))
        XCTAssertEqual(recorded.graphDiagnostics?.axEvents, 1)
        XCTAssertEqual(recorded.graphDiagnostics?.cacheLookupAttempts, 1)
        XCTAssertEqual(recorded.graphDiagnostics?.cacheLookupMisses, 1)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any])
        old.removeValue(forKey: "graphDiagnostics")
        let legacy = try decoder.decode(SWMLiteTaskMetrics.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(legacy.graphDiagnostics)
    }
}

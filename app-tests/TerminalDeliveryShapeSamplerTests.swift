// Swift Testing suite for the delivery-shape sampler's per-publish line count: the one number
// it exists to report. The file privacy of its logs is pinned in CreatedFilePrivacyTests.
import Foundation
import TerminalCore
import Testing

@testable import DanTerm

@MainActor
struct TerminalDeliveryShapeSamplerTests {
    @Test("a screen switch and a hard reset count no scrolled lines")
    func screenSwitchCountsNoLines() throws {
        // Intent: each publish reports the rows the viewport scrolled since the last one,
        //   and a publish that crosses a screen switch or a hard reset reports zero.
        // Why it exists: the engine counts primary and alternate rows from different origins,
        //   so leaving a full-screen program used to read as one publish that scrolled the
        //   whole primary history.
        // Scenario: a shell scrolls, opens a full-screen program, quits it, then is reset.
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("danterm-delivery-shape-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let log = root.appendingPathComponent("window.jsonl")
        let trace = root.appendingPathComponent("trace.jsonl")
        let sampler = try #require(TerminalDeliveryShapeSampler.make(environment: [
            TerminalDeliveryShapeSampler.environmentVariable: log.path,
            TerminalDeliveryShapeSampler.traceEnvironmentVariable: trace.path,
        ]))

        var terminal = try #require(Terminal(columns: 4, rows: 2))
        func publish() {
            sampler.recordPublish(
                viewportPosition: terminal.viewportPosition,
                isFullDamage: false,
                damagedRowCount: 0,
                deliveryCount: 0,
                gridRows: 2
            )
        }
        publish()
        terminal.feed(Array("a\r\nb\r\nc\r\nd\r\ne\r\nf".utf8))
        publish()
        terminal.feed(Array("\u{1B}[?1049h".utf8))
        publish()
        terminal.feed(Array("\u{1B}[?1049l".utf8))
        publish()
        terminal.feed(Array("\r\ng".utf8))
        publish()
        terminal.feed(Array("\u{1B}c".utf8))
        publish()
        sampler.flush(deliveryCount: 0)

        let lines = try String(contentsOf: trace, encoding: .utf8)
            .split(separator: "\n")
            .map { line -> Int in
                let object = try JSONSerialization.jsonObject(with: Data(line.utf8))
                let record = try #require(object as? [String: Any])
                return try #require(record["lines"] as? Int)
            }
        #expect(lines == [0, 4, 0, 0, 1, 0])
    }
}

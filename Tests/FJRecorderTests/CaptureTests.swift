import XCTest
@testable import FJRecorder

final class CaptureTests: XCTestCase {
    func testHeldKeyAtStopAndIgnoredKeyRepeat() throws {
        let track = Track(title: "Demo", sourceSHA256: "fixture")
        var capture = Capture(track: track, durationMs: 1000, zero: 10, deviceStart: 3)
        XCTAssertFalse(capture.input(.f, edge: .down, uptime: 9.99))
        XCTAssertTrue(capture.input(.f, edge: .down, uptime: 10.1))
        XCTAssertFalse(capture.input(.f, edge: .down, uptime: 10.15, repeatEvent: true))
        XCTAssertTrue(capture.input(.j, edge: .down, uptime: 10.2))
        XCTAssertTrue(capture.input(.j, edge: .up, uptime: 10.3))
        let take = capture.finish(.manual, uptime: 10.5)
        XCTAssertEqual(take.events.count, 3)
        XCTAssertEqual(take.presses.map(\.key), [.f, .j])
        XCTAssertNil(take.presses[0].upMs)
        XCTAssertEqual(take.presses[0].observedDurationMs, 400, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(take.presses[1].durationMs), 100, accuracy: 0.001)
    }

    func testReplacedAudioStillUsesOneFolderSummary() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(songFolder: folder)
        for digest in ["first", "replacement"] {
            let track = Track(title: "Demo", sourceSHA256: digest)
            var capture = Capture(track: track, durationMs: 500, zero: 2, deviceStart: 1)
            capture.input(.f, edge: .down, uptime: 2.1)
            capture.input(.f, edge: .up, uptime: 2.2)
            try library.save(capture.finish(.songEnd, uptime: 2.5))
        }
        let takes = try library.load()
        XCTAssertEqual(takes.count, 2)
        let reference = try library.summarize(try XCTUnwrap(takes.first).track)
        XCTAssertEqual(reference.moments.map(\.matchingTakes), [2])
        let summary = folder.appendingPathComponent("user-beat-recording/参考汇总.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: summary.path))
    }
}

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

    func testRetrySaveAfterRestoringRecordingDirectory() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let library = Library(songFolder: folder)
        let track = Track(title: "Demo", sourceSHA256: "fixture")
        let take = Capture(track: track, durationMs: 500, zero: 2, deviceStart: 1).finish(.manual, uptime: 2.25)
        try Data().write(to: library.folder)
        XCTAssertThrowsError(try library.save(take))
        try fm.removeItem(at: library.folder)
        try fm.createDirectory(at: library.folder, withIntermediateDirectories: false)
        try library.save(take)
        XCTAssertEqual(try library.load().map(\.id), [take.id])
    }

    func testSelectedRangeKeepsSongTimestampsAndBoundsCoverage() throws {
        let track = Track(title: "Demo", sourceSHA256: "fixture")
        var full = Capture(track: track, durationMs: 4000, zero: 10, deviceStart: 3)
        for time in [11.0, 12.0, 13.0] {
            XCTAssertTrue(full.input(.f, edge: .down, uptime: time))
            XCTAssertTrue(full.input(.f, edge: .up, uptime: time + 0.1))
        }
        var segment = Capture(track: track, durationMs: 4000, zero: 10, deviceStart: 4.5, rangeMs: 1500...2500)
        XCTAssertFalse(segment.input(.f, edge: .down, uptime: 11.49))
        XCTAssertTrue(segment.input(.f, edge: .down, uptime: 12))
        XCTAssertFalse(segment.input(.f, edge: .up, uptime: 12.51))
        let take = segment.finish(.rangeEnd, uptime: segment.endUptime)
        XCTAssertEqual(take.recordedFromMs, 1500)
        XCTAssertEqual(take.recordedUntilMs, 2500)
        XCTAssertEqual(take.songDurationMs, 4000)
        let press = try XCTUnwrap(take.presses.first)
        XCTAssertEqual(press.downMs, 2000)
        XCTAssertEqual(press.observedDurationMs, 500)
        XCTAssertNil(press.upMs)

        let original = full.finish(.songEnd, uptime: full.endUptime)
        let encoded = try JSONEncoder().encode(original)
        var legacyJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacyJSON.removeValue(forKey: "recordedFromMs")
        let legacy = try JSONDecoder().decode(Take.self, from: JSONSerialization.data(withJSONObject: legacyJSON))
        XCTAssertNil(legacy.recordedFromMs)
        let reference = Comparison.make(track: track, takes: [legacy, take])
        XCTAssertEqual(reference.moments.map(\.matchingTakes), [1, 2, 1])
        XCTAssertEqual(reference.moments.map(\.coveredTakes), [1, 2, 1])
    }
}

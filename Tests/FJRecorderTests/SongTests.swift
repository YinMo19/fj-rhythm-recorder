import AVFoundation
import XCTest
@testable import FJRecorder

final class SongTests: XCTestCase {
    func testDecodedPlaybackHasTheSamplesAtTheSeekPosition() throws {
        let cue = try XCTUnwrap(Bundle.module.url(forResource: "seek-cue", withExtension: "ogg"))
        try XCTSkipIf((try? AVAudioFile(forReading: cue)) == nil, "Native Ogg decoding is unavailable")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.copyItem(at: cue, to: folder.appendingPathComponent("base.ogg"))
        let song = try Song(folder: folder)
        XCTAssertEqual(song.duration, 24, accuracy: 0.001)

        let decoded = folder.appendingPathComponent("playback.wav")
        try song.audio.write(to: decoded)
        let file = try AVAudioFile(forReading: decoded)
        XCTAssertEqual(file.fileFormat.streamDescription.pointee.mFormatID, kAudioFormatLinearPCM)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 2048))
        func peak(at time: TimeInterval) throws -> Float {
            file.framePosition = AVAudioFramePosition(time * file.processingFormat.sampleRate)
            try file.read(into: buffer)
            let samples = try XCTUnwrap(buffer.floatChannelData)[0]
            let count = Int(buffer.frameLength)
            XCTAssertEqual(count, Int(buffer.frameCapacity))
            return (0..<count).map { abs(samples[$0]) }.max() ?? 0
        }

        // The fixture is silent except for a 440 Hz tone between 4 and 6 seconds.
        XCTAssertLessThan(try peak(at: 0.25), 0.01)
        XCTAssertGreaterThan(try peak(at: 4.75), 0.2)
        XCTAssertLessThan(try peak(at: 7), 0.01)
    }
}

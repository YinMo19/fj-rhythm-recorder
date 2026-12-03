import AVFoundation
import CryptoKit
import Foundation

struct Song {
    let track: Track
    let audio: Data
    let duration: TimeInterval

    init(folder: URL) throws {
        let source = folder.appendingPathComponent("base.ogg")
        guard (try? source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw SongError.missing(folder.lastPathComponent)
        }
        // Keep one snapshot for playback and identification, even if the chart editor replaces base.ogg.
        let original = try Data(contentsOf: source)
        let digest = SHA256.hash(data: original).map { String(format: "%02x", $0) }.joined()
        let projectURL = folder.appendingPathComponent("Arcade/Project.arcade")
        let project = (try? Data(contentsOf: projectURL)).flatMap { try? JSONDecoder().decode(Project.self, from: $0) }
        let title = project?.Title?.trimmingCharacters(in: .whitespacesAndNewlines)
        track = Track(title: title.flatMap { $0.isEmpty ? nil : $0 } ?? folder.lastPathComponent, sourceSHA256: digest)
        let native = try? AVAudioPlayer(data: original)
        let sourceDuration = native.map(\.duration).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        if let length = sourceDuration, native?.prepareToPlay() == true {
            audio = original
            duration = length
        } else {
            // Older macOS releases may not have an Ogg decoder. Keep the playback clock
            // identical after decoding by using the same scheduled AVAudioPlayer path.
            let pcm = try Self.decodeWithFFmpeg(original, duration: sourceDuration)
            guard let player = try? AVAudioPlayer(data: pcm), player.duration > 0, player.prepareToPlay() else { throw SongError.invalidAudio }
            audio = pcm
            duration = player.duration
        }
    }

    private struct Project: Decodable { var Title: String? }

    private static func decodeWithFFmpeg(_ data: Data, duration: TimeInterval?) throws -> Data {
        let fm = FileManager.default
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let directories = ["/opt/homebrew/bin", "/usr/local/bin"] + path.split(separator: ":").map(String.init)
        guard let executable = directories.filter({ $0.hasPrefix("/") }).map({
            URL(fileURLWithPath: $0).appendingPathComponent("ffmpeg")
        }).first(where: { fm.isExecutableFile(atPath: $0.path) }) else { throw SongError.decoderUnavailable }
        let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: scratch) }
        let input = scratch.appendingPathComponent("source.ogg"), output = scratch.appendingPathComponent("audio.wav")
        try data.write(to: input)
        let process = Process()
        process.executableURL = executable
        var arguments = ["-nostdin", "-v", "error", "-i", input.path, "-map", "0:a:0"]
        if let duration {
            // Some Ogg files include encoder priming or a padded final packet.
            arguments += ["-af", "asetpts=PTS-STARTPTS,apad", "-t", String(duration)]
        }
        process.arguments = arguments + ["-c:a", "pcm_s16le", output.path]
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw SongError.invalidAudio }
        return try Data(contentsOf: output)
    }
}

private enum SongError: LocalizedError {
    case missing(String), invalidAudio, decoderUnavailable
    var errorDescription: String? {
        switch self {
        case .missing(let name): return "“" + name + "”文件夹中找不到 base.ogg。"
        case .invalidAudio: return "无法解码 base.ogg，请检查音频文件是否完整。"
        case .decoderUnavailable: return "系统无法播放这个 base.ogg。请检查文件，或安装 FFmpeg 后重试。"
        }
    }
}

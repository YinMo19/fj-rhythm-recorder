import AVFoundation
import Foundation

final class Recorder: NSObject, AVAudioPlayerDelegate {
    let track: Track
    let library: Library
    let duration: TimeInterval
    private let audio: Data
    private let leadIn: Double
    private var player: AVAudioPlayer?
    private(set) var capture: Capture?
    private(set) var pending: Take?
    private(set) var lastPosition = 0.0
    private(set) var takeCount = 0
    private(set) var repeatedMoments = 0
    private(set) var message = "准备就绪"
    var changed: (() -> Void)?

    init(song: Song, library: Library, leadIn: Double = 1) {
        self.audio = song.audio
        self.track = song.track
        self.library = library
        self.leadIn = leadIn
        self.duration = song.duration
        super.init()
        do {
            let takes = try library.load()
            takeCount = takes.count
            if !takes.isEmpty {
                let reference = Comparison.make(track: track, takes: takes)
                repeatedMoments = reference.moments.filter { $0.matchingTakes > 1 }.count
            }
        } catch { message = "读取旧记录时遇到问题 · " + error.localizedDescription }
    }

    func start() {
        guard capture == nil, pending == nil else { return }
        do { try library.prepareFolder() }
        catch {
            message = "无法写入 user-beat-recording · " + error.localizedDescription
            changed?()
            return
        }
        do {
            let next = try AVAudioPlayer(data: audio)
            next.delegate = self
            guard next.prepareToPlay() else { throw AudioProblem.start }
            // Bracket the device reading to anchor NSEvent timestamps to scheduled playback.
            let before = ProcessInfo.processInfo.systemUptime
            let deviceStart = next.deviceCurrentTime + leadIn
            let after = ProcessInfo.processInfo.systemUptime
            let zero = (before + after) / 2 + leadIn
            guard next.play(atTime: deviceStart) else { throw AudioProblem.start }
            player = next
            capture = Capture(track: track, durationMs: duration * 1000, zero: zero, deviceStart: deviceStart)
            lastPosition = 0
            message = "正在录制"
        } catch { message = "无法播放 · " + error.localizedDescription }
        changed?()
    }

    func input(_ key: Pad, edge: Edge, uptime: Double, repeating: Bool) {
        if capture?.input(key, edge: edge, uptime: uptime, repeatEvent: repeating) == true { changed?() }
    }

    var position: Double {
        guard let c = capture else { return lastPosition }
        return min(duration, ProcessInfo.processInfo.systemUptime - c.zero)
    }

    @discardableResult
    func finish(_ reason: StopReason) -> Bool {
        guard let c = capture else { return pending == nil || savePending() }
        let now = ProcessInfo.processInfo.systemUptime
        capture = nil
        player?.delegate = nil
        player?.stop()
        player = nil
        if now < c.zero && c.events.isEmpty {
            lastPosition = 0
            message = "已取消倒计时"
            changed?()
            return true
        }
        let take = c.finish(reason, uptime: reason == .songEnd ? c.zero + duration : now)
        lastPosition = take.recordedUntilMs / 1000
        pending = take
        return savePending()
    }

    @discardableResult
    func savePending() -> Bool {
        guard let take = pending else { return true }
        do { try library.save(take) }
        catch {
            message = "保存失败，请重试 · " + error.localizedDescription
            changed?()
            return false
        }
        pending = nil
        takeCount += 1
        let result: String
        switch take.stopReason {
        case .songEnd: result = "播放结束"
        case .focusLost: result = "窗口失去焦点"
        case .interrupted: result = "播放中断"
        case .manual, .quit: result = "录制结束"
        }
        message = "\(result) · 已保存 \(take.presses.count) 次按键"
        do {
            let reference = try library.summarize(track)
            repeatedMoments = reference.moments.filter { $0.matchingTakes > 1 }.count
        } catch { message += " · 汇总更新失败：" + error.localizedDescription }
        changed?()
        return true
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard player === self.player else { return }
        finish(flag ? .songEnd : .interrupted)
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        if player === self.player { finish(.interrupted) }
    }

    private enum AudioProblem: LocalizedError {
        case start
        var errorDescription: String? { "请检查音频输出设备后重试" }
    }
}

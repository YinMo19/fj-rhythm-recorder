import AVFoundation
import Foundation

final class Recorder: NSObject, AVAudioPlayerDelegate {
    let track: Track
    let library: Library
    let duration: TimeInterval
    private let audio: Data
    private let leadIn: Double
    private var player: AVAudioPlayer?
    private var rangeEndTimer: Timer?
    private(set) var capture: Capture?
    private(set) var pending: Take?
    private(set) var recordingRange: ClosedRange<TimeInterval>
    private(set) var previewPosition = 0.0
    private(set) var isPreviewing = false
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
        self.recordingRange = 0...song.duration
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

    var canEditTimeline: Bool { capture == nil && pending == nil && !isPreviewing }
    var hasSelectedRange: Bool { recordingRange != 0...duration }

    func setRecordingStart(_ time: TimeInterval) {
        guard canEditTimeline else { return }
        let latest = max(0, recordingRange.upperBound - 0.001)
        recordingRange = min(max(time, 0), latest)...recordingRange.upperBound
        changed?()
    }

    func setRecordingEnd(_ time: TimeInterval) {
        guard canEditTimeline else { return }
        let earliest = min(duration, recordingRange.lowerBound + 0.001)
        recordingRange = recordingRange.lowerBound...max(earliest, min(time, duration))
        changed?()
    }

    func seekPreview(to time: TimeInterval) {
        guard canEditTimeline else { return }
        previewPosition = min(max(time, 0), duration)
        changed?()
    }

    func startPreview() {
        guard canEditTimeline, previewPosition < duration else { return }
        do {
            let next = try preparedPlayer(at: previewPosition)
            guard next.play() else { throw AudioProblem.start }
            player = next
            isPreviewing = true
        } catch { message = "无法预览 · " + error.localizedDescription }
        changed?()
    }

    func stopPreview() {
        guard isPreviewing else { return }
        isPreviewing = false
        stopPlayer()
        changed?()
    }

    func start() {
        guard canEditTimeline else { return }
        do { try library.prepareFolder() }
        catch {
            message = "无法写入 user-beat-recording · " + error.localizedDescription
            changed?()
            return
        }
        do {
            let next = try preparedPlayer(at: recordingRange.lowerBound)
            // Bracket the device reading to anchor NSEvent timestamps to scheduled playback.
            let before = ProcessInfo.processInfo.systemUptime
            let deviceStart = next.deviceCurrentTime + leadIn
            let after = ProcessInfo.processInfo.systemUptime
            let zero = (before + after) / 2 + leadIn - recordingRange.lowerBound
            guard next.play(atTime: deviceStart) else { throw AudioProblem.start }
            player = next
            let rangeMs = (recordingRange.lowerBound * 1000)...(recordingRange.upperBound * 1000)
            let current = Capture(track: track, durationMs: duration * 1000, zero: zero,
                                  deviceStart: deviceStart, rangeMs: rangeMs)
            capture = current
            if recordingRange.upperBound < duration {
                let timer = Timer(timeInterval: max(0, current.endUptime - ProcessInfo.processInfo.systemUptime),
                                  repeats: false) { [weak self] _ in self?.finish(.rangeEnd) }
                rangeEndTimer = timer
                RunLoop.main.add(timer, forMode: .common)
            }
            message = "正在录制"
        } catch { message = "无法播放 · " + error.localizedDescription }
        changed?()
    }

    func input(_ key: Pad, edge: Edge, uptime: Double, repeating: Bool) {
        if capture?.input(key, edge: edge, uptime: uptime, repeatEvent: repeating) == true { changed?() }
    }

    var countdownRemaining: TimeInterval {
        guard let capture else { return 0 }
        return max(0, capture.startUptime - ProcessInfo.processInfo.systemUptime)
    }

    var position: Double {
        if let capture {
            return min(recordingRange.upperBound, max(recordingRange.lowerBound, ProcessInfo.processInfo.systemUptime - capture.zero))
        }
        if isPreviewing { return player?.currentTime ?? duration }
        return previewPosition
    }

    @discardableResult
    func finish(_ reason: StopReason) -> Bool {
        guard let c = capture else { return pending == nil || savePending() }
        let now = ProcessInfo.processInfo.systemUptime
        capture = nil
        rangeEndTimer?.invalidate()
        rangeEndTimer = nil
        stopPlayer()
        if now < c.startUptime && c.events.isEmpty {
            message = "已取消倒计时"
            changed?()
            return true
        }
        let reachedEnd = reason == .songEnd || reason == .rangeEnd
        let take = c.finish(reason, uptime: reachedEnd ? c.endUptime : now)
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
        case .rangeEnd: result = "区间录制结束"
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
        if isPreviewing {
            // Keep the cursor at the end until the held space key is released.
            if flag {
                stopPlayer()
                changed?()
            } else {
                audioPlayerDecodeErrorDidOccur(player, error: nil)
            }
        } else {
            let endpoint: StopReason = recordingRange.upperBound < duration ? .rangeEnd : .songEnd
            finish(flag ? endpoint : .interrupted)
        }
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        guard player === self.player else { return }
        if isPreviewing {
            message = "预览中断 · " + (error ?? AudioProblem.start).localizedDescription
            stopPreview()
        } else {
            finish(.interrupted)
        }
    }

    private func preparedPlayer(at position: TimeInterval) throws -> AVAudioPlayer {
        let next = try AVAudioPlayer(data: audio)
        next.delegate = self
        next.currentTime = position
        guard next.prepareToPlay() else { throw AudioProblem.start }
        return next
    }

    private func stopPlayer() {
        player?.delegate = nil
        player?.stop()
        player = nil
    }

    private enum AudioProblem: LocalizedError {
        case start
        var errorDescription: String? { "请检查音频输出设备后重试" }
    }
}

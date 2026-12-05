import AppKit

private func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSTextField {
    let view = NSTextField(labelWithString: text)
    view.font = .systemFont(ofSize: size, weight: weight)
    view.lineBreakMode = .byTruncatingTail
    return view
}

private func clockText(_ seconds: Double) -> String {
    let ms = Int((max(0, seconds) * 1000).rounded())
    return String(format: "%02d:%02d.%03d", ms / 60000, ms / 1000 % 60, ms % 1000)
}

private final class KeyTile: NSView {
    private let keyLabel: NSTextField
    private let stateLabel = label("松开", size: 15)
    private let tint: NSColor
    private var active: Bool?

    init(_ key: Pad, tint: NSColor) {
        self.tint = tint
        keyLabel = label(key.rawValue, size: 32, weight: .semibold)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        stateLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        for item in [keyLabel, stateLabel] {
            item.translatesAutoresizingMaskIntoConstraints = false
            addSubview(item)
            item.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            keyLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            stateLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            stateLabel.leadingAnchor.constraint(greaterThanOrEqualTo: keyLabel.trailingAnchor, constant: 8)
        ])
        update(durationMs: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        recolor()
    }
    private func recolor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = tint.withAlphaComponent(active == true ? 0.30 : 0.09).cgColor
            layer?.borderColor = tint.withAlphaComponent(active == true ? 0.85 : 0.28).cgColor
            layer?.borderWidth = active == true ? 2 : 1
        }
        keyLabel.textColor = tint
        stateLabel.textColor = active == true ? .labelColor : .secondaryLabelColor
    }
    func update(durationMs: Double?) {
        if active != (durationMs != nil) { active = durationMs != nil; recolor() }
        stateLabel.stringValue = durationMs.map { String(format: "%.2f s", max(0, $0) / 1000) } ?? "松开"
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private var window: CaptureWindow!
    private var recorder: Recorder?
    private var timer: Timer?
    private var songFolder: URL?
    private var requestedAtLaunch: URL?
    private var loadID: UUID?
    private var loadMessage: String?
    private let loadQueue = DispatchQueue(label: "local.fjrhythmrecorder.load", qos: .userInitiated)
    private let lastFolderKey = "lastSongFolder"
    private let titleLabel = HoverTitleView("选择曲目")
    private let end = label("", size: 16)
    private let chooseSong = NSButton(title: "打开曲目文件夹…", target: nil, action: nil)
    private let clock = label("00:00.000", size: 34)
    private let timeline = TimelineView()
    private let rangeStart = label("", size: 12)
    private let rangeEnd = label("", size: 12)
    private let status = label("", size: 13, weight: .medium)
    private let history = label("", size: 13)
    private let action = NSButton(title: "开始录一遍", target: nil, action: nil)
    private let folder = NSButton(title: "打开记录", target: nil, action: nil)
    private let f = KeyTile(.f, tint: .systemBlue)
    private let j = KeyTile(.j, tint: .systemOrange)

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let application = NSMenuItem()
        menu.addItem(application)
        let items = NSMenu()
        items.addItem(withTitle: "退出 FJ 采音器", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        application.submenu = items
        let fileMenu = NSMenuItem()
        menu.addItem(fileMenu)
        let files = NSMenu(title: "文件")
        let open = files.addItem(withTitle: "打开曲目文件夹…", action: #selector(selectSong), keyEquivalent: "o")
        open.target = self
        fileMenu.submenu = files
        NSApp.mainMenu = menu

        makeWindow()
        refresh()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self, let recorder = self.recorder, recorder.capture != nil || recorder.isPreviewing else { return }
            self.refresh()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sleeping),
            name: NSWorkspace.willSleepNotification, object: nil)
        if let initial = requestedAtLaunch ?? UserDefaults.standard.string(forKey: lastFolderKey).map({ URL(fileURLWithPath: $0) }) {
            loadFolder(initial)
        }
        requestedAtLaunch = nil
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if window == nil { requestedAtLaunch = url }
        else { loadFolder(url) }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action != #selector(selectSong) || (chooseSong.isEnabled && window?.attachedSheet == nil)
    }

    @objc private func selectSong() {
        guard chooseSong.isEnabled, window.attachedSheet == nil else { return }
        window.endPreview()
        let panel = NSOpenPanel()
        panel.title = "打开曲目文件夹"
        panel.prompt = "打开曲目"
        panel.message = "选择含有 base.ogg 的文件夹。"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = songFolder?.deletingLastPathComponent()
        panel.beginSheetModal(for: window) { [weak self] result in
            if result == .OK, let url = panel.url { self?.loadFolder(url) }
        }
    }

    private func loadFolder(_ url: URL) {
        window.endPreview()
        if let recorder, !recorder.finish(.manual) { return }
        window.recorder = nil
        let id = UUID()
        loadID = id
        loadMessage = "正在读取“" + url.lastPathComponent + "”的 base.ogg…"
        refresh()
        loadQueue.async { [weak self] in
            let result = Result { () throws -> Recorder in
                let song = try Song(folder: url)
                let library = Library(songFolder: url)
                return Recorder(song: song, library: library)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.loadID == id else { return }
                self.loadID = nil
                switch result {
                case .success(let next):
                    self.recorder = next
                    self.songFolder = url
                    self.window.representedURL = url
                    self.titleLabel.setTitle(next.track.title)
                    self.chooseSong.toolTip = url.path
                    self.loadMessage = nil
                    next.changed = { [weak self] in self?.refresh() }
                    UserDefaults.standard.set(url.path, forKey: self.lastFolderKey)
                case .failure(let error):
                    self.loadMessage = error.localizedDescription
                }
                self.window.recorder = self.recorder
                self.refresh()
            }
        }
    }

    private func makeWindow() {
        let contentSize = NSSize(width: 600, height: 440)
        window = CaptureWindow(contentRect: NSRect(origin: .zero, size: contentSize),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.contentMinSize = NSSize(width: 520, height: 420)
        window.title = "FJ 采音器"
        window.delegate = self
        window.isReleasedWhenClosed = false
        guard let root = window.contentView else { return }
        let title = titleLabel
        let hint = label("按 F / J 录制 · 拖动两端选区 · 按住空格预览，松开返回", size: 13)
        hint.textColor = .secondaryLabelColor
        end.textColor = .secondaryLabelColor
        end.font = .monospacedDigitSystemFont(ofSize: 16, weight: .regular)
        clock.font = .monospacedDigitSystemFont(ofSize: 34, weight: .medium)
        timeline.toolTip = "拖动两端手柄调整录制区间。点击时间轴或拖动橙色游标，设置预览位置。"
        timeline.onChange = { [weak self] marker, time in
            guard let recorder = self?.recorder else { return }
            switch marker {
            case .start: recorder.setRecordingStart(time)
            case .end: recorder.setRecordingEnd(time)
            case .playhead: recorder.seekPreview(to: time)
            }
        }
        for endpoint in [rangeStart, rangeEnd] {
            endpoint.textColor = .secondaryLabelColor
            endpoint.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        }
        chooseSong.target = self
        chooseSong.action = #selector(selectSong)
        folder.target = self
        folder.action = #selector(openFolder)
        action.target = self
        action.action = #selector(toggle)
        action.bezelStyle = .rounded
        action.bezelColor = .controlAccentColor
        action.controlSize = .large
        folder.bezelStyle = .rounded
        folder.controlSize = .large
        chooseSong.setContentCompressionResistancePriority(.required, for: .horizontal)
        let keys = NSStackView(views: [f, j])
        keys.orientation = .horizontal
        keys.distribution = .fillEqually
        keys.spacing = 14
        history.textColor = .secondaryLabelColor
        let sep = NSBox()
        sep.boxType = .separator
        for v in [title, hint, clock, end, timeline, rangeStart, rangeEnd, keys, action, folder, chooseSong, sep, status, history] as [NSView] {
            root.addSubview(v)
            v.translatesAutoresizingMaskIntoConstraints = false
        }
        let left = root.leadingAnchor, right = root.trailingAnchor
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 25),
            title.leadingAnchor.constraint(equalTo: left, constant: 28),
            title.trailingAnchor.constraint(equalTo: chooseSong.leadingAnchor, constant: -12),
            chooseSong.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            chooseSong.trailingAnchor.constraint(equalTo: right, constant: -28),
            hint.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 6),
            hint.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            hint.trailingAnchor.constraint(equalTo: right, constant: -28),
            clock.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 17),
            clock.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            end.leadingAnchor.constraint(equalTo: clock.trailingAnchor, constant: 10),
            end.lastBaselineAnchor.constraint(equalTo: clock.lastBaselineAnchor),
            timeline.topAnchor.constraint(equalTo: clock.bottomAnchor, constant: 4),
            timeline.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            timeline.trailingAnchor.constraint(equalTo: right, constant: -28),
            timeline.heightAnchor.constraint(equalToConstant: 40),
            rangeStart.topAnchor.constraint(equalTo: timeline.bottomAnchor),
            rangeStart.leadingAnchor.constraint(equalTo: timeline.leadingAnchor),
            rangeEnd.firstBaselineAnchor.constraint(equalTo: rangeStart.firstBaselineAnchor),
            rangeEnd.trailingAnchor.constraint(equalTo: timeline.trailingAnchor),
            keys.topAnchor.constraint(equalTo: rangeStart.bottomAnchor, constant: 16),
            keys.leadingAnchor.constraint(equalTo: timeline.leadingAnchor),
            keys.trailingAnchor.constraint(equalTo: timeline.trailingAnchor),
            keys.heightAnchor.constraint(equalToConstant: 64),
            action.topAnchor.constraint(equalTo: keys.bottomAnchor, constant: 17),
            action.leadingAnchor.constraint(equalTo: keys.leadingAnchor),
            folder.centerYAnchor.constraint(equalTo: action.centerYAnchor),
            folder.trailingAnchor.constraint(equalTo: keys.trailingAnchor),
            sep.topAnchor.constraint(greaterThanOrEqualTo: action.bottomAnchor, constant: 16),
            sep.leadingAnchor.constraint(equalTo: keys.leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: keys.trailingAnchor),
            status.topAnchor.constraint(equalTo: sep.bottomAnchor, constant: 12),
            status.leadingAnchor.constraint(equalTo: keys.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: keys.trailingAnchor),
            history.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 4),
            history.leadingAnchor.constraint(equalTo: keys.leadingAnchor),
            history.trailingAnchor.constraint(equalTo: keys.trailingAnchor),
            history.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18)
        ])
    }

    private func refresh() {
        let loading = loadID != nil
        action.isEnabled = recorder != nil && !loading && recorder?.isPreviewing == false
        chooseSong.isEnabled = recorder?.capture == nil && recorder?.pending == nil
        folder.isEnabled = recorder != nil && recorder?.capture == nil && !loading
        guard let r = recorder else {
            rangeStart.stringValue = "录制起点  --:--.---"
            rangeEnd.stringValue = "录制终点  --:--.---"
            status.stringValue = loadMessage ?? "请选择含有 base.ogg 的曲目文件夹。"
            status.toolTip = status.stringValue
            return
        }
        end.stringValue = "/  " + clockText(r.duration)
        let t = r.position
        clock.stringValue = clockText(t)
        timeline.update(duration: r.duration, range: r.recordingRange, position: t, isEditable: !loading && r.canEditTimeline)
        rangeStart.stringValue = "录制起点  " + clockText(r.recordingRange.lowerBound)
        rangeEnd.stringValue = "录制终点  " + clockText(r.recordingRange.upperBound)
        f.update(durationMs: r.capture?.held[.f].map { t * 1000 - $0 })
        j.update(durationMs: r.capture?.held[.j].map { t * 1000 - $0 })
        if r.capture != nil {
            let countdown = r.countdownRemaining
            action.title = countdown > 0 ? "取消" : "结束并保存"
            status.stringValue = countdown > 0 ? String(format: "%.1f 秒后开始", countdown) : "录制中 · 已记 \(r.capture?.events.count ?? 0) 个按下或松开事件"
        } else {
            if r.pending != nil { action.title = "重试保存" }
            else if r.hasSelectedRange { action.title = r.takeCount == 0 ? "录制选区" : "重录选区" }
            else { action.title = r.takeCount == 0 ? "开始录一遍" : "再录一遍" }
            status.stringValue = loadMessage ?? r.message
        }
        status.toolTip = status.stringValue
        history.stringValue = "已保存 \(r.takeCount) 遍  ·  有 \(r.repeatedMoments) 个落点在多遍出现"
    }

    @objc private func toggle() {
        guard let r = recorder, loadID == nil else { return }
        loadMessage = nil
        if r.pending != nil { r.savePending() }
        else if r.capture != nil { r.finish(.manual) }
        else { r.start() }
    }
    @objc private func openFolder() {
        guard let r = recorder else { return }
        do {
            try r.library.prepareFolder()
            NSWorkspace.shared.open(r.library.folder)
        } catch {
            loadMessage = "无法打开记录文件夹 · " + error.localizedDescription
            refresh()
        }
    }
    @objc private func sleeping() {
        window.endPreview()
        if recorder?.capture != nil { recorder?.finish(.interrupted) }
    }
    func windowDidResignKey(_ notification: Notification) {
        window.endPreview()
        if recorder?.capture != nil { recorder?.finish(.focusLost) }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { recorder?.finish(.quit) ?? true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        recorder?.finish(.quit) == false ? .terminateCancel : .terminateNow
    }
}

@main
private enum Launch {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

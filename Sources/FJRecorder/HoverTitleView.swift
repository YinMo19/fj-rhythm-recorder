import AppKit
import QuartzCore

final class HoverTitleView: NSView {
    private let label: NSTextField
    private var pointerInside = false
    private var tracking: NSTrackingArea?
    private var animationDistance: CGFloat = 0
    private let scrollKey = "titleScroll"

    init(_ title: String) {
        label = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        label.font = .systemFont(ofSize: 22, weight: .semibold)
        label.usesSingleLineMode = true
        label.lineBreakMode = .byTruncatingTail
        label.allowsDefaultTighteningForTruncation = false
        label.allowsExpansionToolTips = false
        label.wantsLayer = true
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: label.intrinsicContentSize.height)
    }

    func setTitle(_ title: String) {
        guard label.stringValue != title else { return }
        label.stringValue = title
        stopScrolling()
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        pointerInside = true
        needsLayout = true
    }

    override func mouseExited(with event: NSEvent) {
        pointerInside = false
        stopScrolling()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let fullWidth = ceil(label.intrinsicContentSize.width)
        let distance = fullWidth - bounds.width
        guard pointerInside, bounds.width > 0, distance > 0 else {
            stopScrolling()
            label.frame = bounds
            return
        }

        label.frame = NSRect(origin: bounds.origin, size: NSSize(width: fullWidth, height: bounds.height))
        guard distance != animationDistance, let layer = label.layer else { return }
        // Pause at each end so the first and last words are both readable.
        let travel = max(0.6, Double(distance) / 52)
        let pause = 0.7
        let duration = 2 * (travel + pause)
        let scroll = CAKeyframeAnimation(keyPath: "transform.translation.x")
        scroll.values = [0, 0, -distance, -distance, 0]
        scroll.keyTimes = [0, pause, pause + travel, 2 * pause + travel, duration].map { NSNumber(value: $0 / duration) }
        scroll.duration = duration
        scroll.repeatCount = .infinity
        layer.add(scroll, forKey: scrollKey)
        animationDistance = distance
    }

    private func stopScrolling() {
        guard animationDistance > 0 else { return }
        label.layer?.removeAnimation(forKey: scrollKey)
        animationDistance = 0
    }
}

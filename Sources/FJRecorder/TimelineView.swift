import AppKit

final class TimelineView: NSView {
    enum Marker { case start, end, playhead }

    private let inset: CGFloat = 14
    private let trackY: CGFloat = 22
    private var duration: TimeInterval = 0
    private var range: ClosedRange<TimeInterval> = 0...0
    private var position: TimeInterval = 0
    private var isEditable = false
    private var drag: (marker: Marker, offset: CGFloat)?
    var onChange: ((Marker, TimeInterval) -> Void)?

    override var isFlipped: Bool { true }
    private var trackWidth: CGFloat { max(0, bounds.width - 2 * inset) }

    func update(duration: TimeInterval, range: ClosedRange<TimeInterval>, position: TimeInterval, isEditable: Bool) {
        guard self.duration != duration || self.range != range || self.position != position || self.isEditable != isEditable else { return }
        self.duration = duration
        self.range = range
        self.position = position
        self.isEditable = isEditable
        if !isEditable { drag = nil }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let track = NSRect(x: inset, y: trackY - 3, width: trackWidth, height: 6)
        fill(track, color: .separatorColor, radius: 3)
        guard duration > 0 else { return }

        let start = x(for: range.lowerBound), end = x(for: range.upperBound)
        let accent = NSColor.controlAccentColor
        fill(NSRect(x: start, y: track.minY, width: end - start, height: track.height),
             color: accent.withAlphaComponent(0.45), radius: 3)
        for rect in [handle(at: start, extendsLeft: true), handle(at: end, extendsLeft: false)] {
            fill(rect, color: accent, radius: 3)
            fill(NSRect(x: rect.midX - 0.75, y: rect.midY - 4, width: 1.5, height: 8),
                 color: .white.withAlphaComponent(0.8), radius: 0.75)
        }

        let cursor = x(for: position)
        let cursorColor = NSColor.systemOrange
        fill(NSRect(x: cursor - 1, y: trackY - 5, width: 2, height: 15), color: cursorColor, radius: 1)
        let pointer = NSBezierPath()
        pointer.move(to: NSPoint(x: cursor, y: trackY + 4))
        pointer.line(to: NSPoint(x: cursor - 6, y: trackY + 13))
        pointer.line(to: NSPoint(x: cursor + 6, y: trackY + 13))
        pointer.close()
        cursorColor.setFill()
        pointer.fill()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEditable, trackWidth > 0 else { return }
        let point = convert(event.locationInWindow, from: nil)
        let start = x(for: range.lowerBound), end = x(for: range.upperBound)
        // The trim grips extend outward. The playhead remains reachable below either grip.
        if handle(at: start, extendsLeft: true).contains(point) {
            drag = (.start, point.x - start)
        } else if handle(at: end, extendsLeft: false).contains(point) {
            drag = (.end, point.x - end)
        } else {
            drag = (.playhead, 0)
            moveMarker(at: point.x)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        moveMarker(at: convert(event.locationInWindow, from: nil).x)
    }

    override func mouseUp(with event: NSEvent) { drag = nil }

    private func moveMarker(at x: CGFloat) {
        guard let drag, trackWidth > 0 else { return }
        let fraction = min(1, max(0, (x - drag.offset - inset) / trackWidth))
        onChange?(drag.marker, Double(fraction) * duration)
    }

    private func x(for seconds: TimeInterval) -> CGFloat {
        inset + trackWidth * CGFloat(seconds / duration)
    }

    private func handle(at x: CGFloat, extendsLeft: Bool) -> NSRect {
        NSRect(x: extendsLeft ? x - 10 : x, y: trackY - 15, width: 10, height: 20)
    }

    private func fill(_ rect: NSRect, color: NSColor, radius: CGFloat) {
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }
}

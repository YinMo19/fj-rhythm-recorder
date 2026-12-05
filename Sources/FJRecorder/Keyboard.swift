import AppKit

final class CaptureWindow: NSWindow {
    var recorder: Recorder?
    private var spaceHeld = false

    func endPreview() {
        spaceHeld = false
        recorder?.stopPreview()
    }

    override func sendEvent(_ event: NSEvent) {
        if let recorder, event.type == .keyDown || event.type == .keyUp {
            let down = event.type == .keyDown
            let shortcut = !event.modifierFlags.intersection([.command, .control, .option]).isEmpty
            if event.keyCode == 49 {
                if !down && spaceHeld {
                    endPreview()
                    return
                }
                if down && (spaceHeld || (!shortcut && attachedSheet == nil)) {
                    if !spaceHeld && !event.isARepeat {
                        spaceHeld = true
                        recorder.startPreview()
                    }
                    return
                }
            }
            let key: Pad?
            switch event.keyCode {
            case 3: key = .f
            case 38: key = .j
            default: key = nil
            }
            if recorder.capture != nil, let key, !down || !shortcut {
                recorder.input(key, edge: down ? .down : .up, uptime: event.timestamp, repeating: down && event.isARepeat)
                return
            }
        }
        super.sendEvent(event)
    }
}

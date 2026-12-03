import AppKit

final class CaptureWindow: NSWindow {
    var recorder: Recorder?

    override func sendEvent(_ event: NSEvent) {
        if let recorder, recorder.capture != nil, event.type == .keyDown || event.type == .keyUp {
            let key: Pad?
            switch event.keyCode {
            case 3: key = .f
            case 38: key = .j
            default: key = nil
            }
            if let key {
                let down = event.type == .keyDown
                let shortcut = !event.modifierFlags.intersection([.command, .control, .option]).isEmpty
                if !down || !shortcut {
                    recorder.input(key, edge: down ? .down : .up, uptime: event.timestamp, repeating: down && event.isARepeat)
                    return
                }
            }
        }
        super.sendEvent(event)
    }
}

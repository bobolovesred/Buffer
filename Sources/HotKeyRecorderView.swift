import AppKit

/// Поле, которое ловит нажатие и превращает его в хоткей.
final class HotKeyRecorderView: NSView {
    var onCapture: ((HotKeyBinding) -> Void)?
    var onRecordingChanged: ((Bool) -> Void)?

    var display: String = "" {
        didSet { needsDisplay = true }
    }

    private(set) var isRecording = false

    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 180, height: 30)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7)

        if isRecording {
            NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
        } else {
            NSColor.labelColor.withAlphaComponent(0.06).setFill()
        }
        path.fill()

        (isRecording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        path.lineWidth = 1
        path.stroke()

        let text = isRecording ? "Нажми сочетание…" : display
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: isRecording ? NSColor.secondaryLabelColor : NSColor.labelColor,
        ]
        let size = text.size(withAttributes: attributes)
        text.draw(
            at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2),
            withAttributes: attributes
        )
    }

    override func mouseDown(with event: NSEvent) {
        startRecording()
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            super.keyDown(with: event)
            return
        }

        if event.keyCode == 53 { // Escape — отмена
            stopRecording()
            return
        }

        let modifiers = HotKeyBinding.carbonModifiers(from: event.modifierFlags)
        guard modifiers != 0 else {
            NSSound.beep()
            return
        }

        let binding = HotKeyBinding(
            keyCode: UInt32(event.keyCode),
            carbonModifiers: modifiers,
            display: HotKeyBinding.display(for: event)
        )

        display = binding.display
        onCapture?(binding)
        stopRecording()
    }

    func startRecording() {
        guard !isRecording else { return }
        isRecording = true
        needsDisplay = true
        window?.makeFirstResponder(self)
        onRecordingChanged?(true)
    }

    func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        needsDisplay = true
        onRecordingChanged?(false)
    }
}

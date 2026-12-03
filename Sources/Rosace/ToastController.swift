import AppKit

/// A small card near the clock side of the screen: progress, then the result.
/// Stands in for ROSACE's progress card until the queue window exists.
final class ToastController {

    private var panel: NSPanel?
    private var label: NSTextField?
    private var hideTimer: Timer?

    func show(_ text: String, sticky: Bool = false) {
        let panel = ensurePanel()
        label?.stringValue = text
        resize(panel)
        place(panel)
        panel.orderFrontRegardless()
        panel.alphaValue = 1

        hideTimer?.invalidate()
        guard !sticky else { return }
        hideTimer = Timer.scheduledTimer(withTimeInterval: 2.6, repeats: false) { [weak self] _ in
            self?.dismiss()
        }
    }

    func dismiss() {
        hideTimer?.invalidate()
        hideTimer = nil
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 44),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered,
                            defer: false)
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        let effect = NSVisualEffectView(frame: panel.contentLayoutRect)
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.masksToBounds = true
        effect.autoresizingMask = [.width, .height]

        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .labelColor
        label.alignment = .center
        label.lineBreakMode = .byTruncatingMiddle
        label.frame = effect.bounds.insetBy(dx: 14, dy: 13)
        label.autoresizingMask = [.width, .height]
        effect.addSubview(label)

        panel.contentView = effect
        self.panel = panel
        self.label = label
        return panel
    }

    private func resize(_ panel: NSPanel) {
        guard let label else { return }
        let width = min(max(label.attributedStringValue.size().width + 40, 180), 460)
        var frame = panel.frame
        frame.size = NSSize(width: width, height: 44)
        panel.setFrame(frame, display: false)
        label.frame = panel.contentView!.bounds.insetBy(dx: 14, dy: 13)
    }

    private func place(_ panel: NSPanel) {
        guard let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        let origin = CGPoint(x: visible.maxX - panel.frame.width - 18,
                             y: visible.maxY - panel.frame.height - 10)
        panel.setFrameOrigin(origin)
    }
}

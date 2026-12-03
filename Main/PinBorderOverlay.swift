import AppKit

/// Draws a very subtle light-blue rounded border around a pinned window.
final class SubtlePinBorderView: NSView {
    private let cornerRadius: CGFloat = 10.0

    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        NSColor.clear.setFill()
        dirtyRect.fill()

        let defaults = UserDefaults.standard
        let storedWidth = defaults.double(forKey: AppConstants.pinBorderWidthKey)
        let borderWidth = CGFloat(storedWidth > 0 ? storedWidth : AppConstants.defaultPinBorderWidthValue)

        let storedOpacity = defaults.double(forKey: AppConstants.pinBorderOpacityKey)
        let borderOpacity = CGFloat(storedOpacity > 0 ? storedOpacity : AppConstants.defaultPinBorderOpacityValue)

        let borderColor = NSColor(calibratedRed: 0.48, green: 0.80, blue: 1.0, alpha: borderOpacity)

        let inset = borderWidth / 2.0 + 1.0
        let rect = bounds.insetBy(dx: inset, dy: inset)
        guard rect.width > 0, rect.height > 0 else { return }

        let path = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
        path.lineWidth = borderWidth
        borderColor.setStroke()
        path.stroke()
    }
}

/// Non-activating, click-through overlay window that frames a pinned window with a subtle light-blue border.
final class PinBorderOverlay {
    private let panel: NSPanel
    private let borderPadding: CGFloat = 2.0

    init(frame: NSRect, followsAllSpaces: Bool = true) {
        let paddedFrame = frame.insetBy(dx: -borderPadding, dy: -borderPadding)
        let panel = NSPanel(
            contentRect: paddedFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = followsAllSpaces
            ? [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            : [.fullScreenAuxiliary, .stationary, .ignoresCycle]

        let borderView = SubtlePinBorderView(frame: NSRect(origin: .zero, size: paddedFrame.size))
        borderView.autoresizingMask = [.width, .height]
        panel.contentView = borderView

        self.panel = panel
    }

    func setFollowsAllSpaces(_ follow: Bool) {
        panel.collectionBehavior = follow
            ? [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            : [.fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    func show() {
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
    }

    func refreshStyle() {
        panel.contentView?.needsDisplay = true
    }

    func updateFrame(_ targetWindowFrame: NSRect) {
        let paddedFrame = targetWindowFrame.insetBy(dx: -borderPadding, dy: -borderPadding)
        if panel.frame != paddedFrame {
            panel.setFrame(paddedFrame, display: true)
            panel.contentView?.needsDisplay = true
        }
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    func close() {
        panel.orderOut(nil)
        panel.close()
    }

    deinit {
        panel.orderOut(nil)
        panel.close()
    }
}

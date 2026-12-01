import AppKit

/// Result of a macOS-style crosshair screen region selection.
struct SelectedScreenRegion {
    let displayID: CGDirectDisplayID
    let screen: NSScreen
    /// Region in display-local top-left coordinates (points), ready for `SCStreamConfiguration.sourceRect`.
    let sourceRect: CGRect
    /// Region in global AppKit screen coordinates (bottom-left origin) for initial overlay placement.
    let cocoaScreenRect: NSRect
}

/// Custom borderless window that can become key so Escape cancels cleanly.
private final class RegionSelectionWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Fullscreen crosshair view for dragging a crop rectangle (similar to macOS Cmd+Shift+4).
private final class RegionSelectionView: NSView {
    private var startPoint: NSPoint?
    private var currentPoint: NSPoint?
    private let screen: NSScreen
    private let onComplete: (SelectedScreenRegion) -> Void
    private let onCancel: () -> Void

    private let scrimColor = NSColor.black.withAlphaComponent(0.22)
    private let borderColor = NSColor(calibratedRed: 0.48, green: 0.80, blue: 1.0, alpha: 0.85)

    init(
        frame frameRect: NSRect,
        screen: NSScreen,
        onComplete: @escaping (SelectedScreenRegion) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.screen = screen
        self.onComplete = onComplete
        self.onCancel = onCancel
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.invalidateCursorRects(for: self)
        NSCursor.crosshair.set()
    }

    override func mouseDown(with event: NSEvent) {
        startPoint = convert(event.locationInWindow, from: nil)
        currentPoint = startPoint
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let start = startPoint else {
            onCancel()
            return
        }
        let end = convert(event.locationInWindow, from: nil)
        let rect = normalizedRect(from: start, to: end)

        guard rect.width >= 24, rect.height >= 24 else {
            onCancel()
            return
        }

        let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID)
            ?? CGMainDisplayID()

        // Convert view-local bottom-left rect to display-local top-left rect for ScreenCaptureKit
        let sourceRect = CGRect(
            x: rect.minX,
            y: bounds.height - rect.maxY,
            width: rect.width,
            height: rect.height
        )

        let cocoaScreenRect = NSRect(
            x: screen.frame.minX + rect.minX,
            y: screen.frame.minY + rect.minY,
            width: rect.width,
            height: rect.height
        )

        onComplete(
            SelectedScreenRegion(
                displayID: displayID,
                screen: screen,
                sourceRect: sourceRect,
                cocoaScreenRect: cocoaScreenRect
            )
        )
    }

    override func rightMouseDown(with event: NSEvent) {
        onCancel()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onCancel()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        // Draw subtle dim scrim over entire screen
        scrimColor.setFill()
        bounds.fill()

        guard let start = startPoint, let current = currentPoint else { return }
        let selection = normalizedRect(from: start, to: current)
        guard selection.width > 1, selection.height > 1 else { return }

        // Clear the scrim inside the selected crop area so the content is crisp
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.compositingOperation = .clear
        NSColor.clear.setFill()
        selection.fill()
        NSGraphicsContext.restoreGraphicsState()

        // Subtle light-blue border around the crop area
        let path = NSBezierPath(roundedRect: selection.insetBy(dx: 0.75, dy: 0.75), xRadius: 4, yRadius: 4)
        path.lineWidth = 1.5
        borderColor.setStroke()
        path.stroke()

        // Dimension badge (W × H)
        let sizeText = "\(Int(selection.width)) × \(Int(selection.height))" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let textSize = sizeText.size(withAttributes: attributes)
        let badgePaddingX: CGFloat = 8
        let badgePaddingY: CGFloat = 4
        let badgeWidth = textSize.width + badgePaddingX * 2
        let badgeHeight = textSize.height + badgePaddingY * 2

        var badgeX = selection.maxX - badgeWidth
        var badgeY = selection.minY - badgeHeight - 6
        if badgeX < 8 { badgeX = selection.minX }
        if badgeY < 8 { badgeY = selection.maxY + 6 }

        let badgeRect = NSRect(x: badgeX, y: badgeY, width: badgeWidth, height: badgeHeight)
        let badgePath = NSBezierPath(roundedRect: badgeRect, xRadius: 5, yRadius: 5)
        NSColor.black.withAlphaComponent(0.7).setFill()
        badgePath.fill()

        sizeText.draw(
            at: NSPoint(x: badgeRect.minX + badgePaddingX, y: badgeRect.minY + badgePaddingY),
            withAttributes: attributes
        )
    }

    private func normalizedRect(from p1: NSPoint, to p2: NSPoint) -> NSRect {
        NSRect(
            x: min(p1.x, p2.x),
            y: min(p1.y, p2.y),
            width: abs(p2.x - p1.x),
            height: abs(p2.y - p1.y)
        )
    }
}

/// Manages fullscreen crosshair selection overlays across all connected displays.
final class RegionSelectorController {
    private var windows: [NSWindow] = []
    private var escapeMonitor: Any?
    private var completion: ((SelectedScreenRegion?) -> Void)?

    var isSelecting: Bool { !windows.isEmpty }

    func beginSelection(completion: @escaping (SelectedScreenRegion?) -> Void) {
        cancel()
        self.completion = completion

        for screen in NSScreen.screens {
            let window = RegionSelectionWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.level = .screenSaver
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = false
            window.ignoresMouseEvents = false
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

            let view = RegionSelectionView(
                frame: NSRect(origin: .zero, size: screen.frame.size),
                screen: screen,
                onComplete: { [weak self] region in
                    self?.finish(with: region)
                },
                onCancel: { [weak self] in
                    self?.finish(with: nil)
                }
            )
            window.contentView = view
            window.makeKeyAndOrderFront(nil)
            windows.append(window)
        }

        NSApp.activate(ignoringOtherApps: true)
        NSCursor.crosshair.push()

        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                self?.finish(with: nil)
                return nil
            }
            return event
        }
    }

    func cancel() {
        finish(with: nil)
    }

    private func finish(with region: SelectedScreenRegion?) {
        let hadWindows = !windows.isEmpty
        if let monitor = escapeMonitor {
            NSEvent.removeMonitor(monitor)
            escapeMonitor = nil
        }

        for window in windows {
            window.orderOut(nil)
            window.close()
        }
        windows.removeAll()

        if hadWindows {
            NSCursor.pop()
        }

        let callback = completion
        completion = nil
        callback?(region)
    }
}

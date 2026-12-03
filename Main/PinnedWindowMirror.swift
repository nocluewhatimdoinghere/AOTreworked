import AppKit
import ScreenCaptureKit

/// Floating borderless live mirror placed directly over a pinned window whenever another app is frontmost.
/// Clicking the mirror focuses the real window and hides the mirror so the user can interact with it naturally.
/// Scrolling over the mirror forwards scroll events directly to the real window.
final class PinnedWindowMirror {
    let windowID: CGWindowID
    let pid: pid_t

    private let panel: NSPanel
    private let videoView: LiveVideoView
    private var captureStream: WindowCaptureStream?
    private var contentFilter: SCContentFilter?
    private var currentCGFrame: CGRect
    private var isStopped = false

    var onClick: (() -> Void)?
    var onCaptureEnded: (() -> Void)?

    var isVisible: Bool { panel.isVisible }

    init(
        windowID: CGWindowID,
        pid: pid_t,
        cgFrame: CGRect,
        followsAllSpaces: Bool = true,
        opacity: Double = AppConstants.defaultPinnedOpacityValue
    ) {
        self.windowID = windowID
        self.pid = pid
        self.currentCGFrame = cgFrame

        let clampedOpacity = max(AppConstants.minWindowOpacityValue, min(opacity, 1.0))
        let cocoaFrame = WindowGeometry.cocoaRect(fromCG: cgFrame)
        let panel = NSPanel(
            contentRect: cocoaFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.alphaValue = clampedOpacity
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = followsAllSpaces
            ? [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            : [.fullScreenAuxiliary, .ignoresCycle]

        let videoView = LiveVideoView(
            frame: NSRect(origin: .zero, size: cocoaFrame.size),
            preservesAspectRatio: false,
            cornerRadius: 0
        )
        videoView.autoresizingMask = [.width, .height]
        panel.contentView = videoView

        self.panel = panel
        self.videoView = videoView

        videoView.onMouseDown = { [weak self] _ in
            self?.onClick?()
        }

        videoView.onScroll = { [weak self] event, normalizedTopLeft, _ in
            guard let self = self else { return }
            let frame = self.currentCGFrame
            let targetPoint = CGPoint(
                x: frame.minX + normalizedTopLeft.x * frame.width,
                y: frame.minY + normalizedTopLeft.y * frame.height
            )
            ScrollForwarder.forward(
                event,
                toPID: self.pid,
                windowID: self.windowID,
                at: targetPoint,
                deltaScale: 1.0
            )
        }
    }

    /// Configures the ScreenCaptureKit stream for this pinned window. Call `try await stream.start()` next.
    func prepareCapture(scWindow: SCWindow) -> WindowCaptureStream {
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        self.contentFilter = filter

        let fallbackScale = WindowGeometry.backingScale(forCGRect: currentCGFrame)
        let pixelSize = WindowCaptureStream.pixelSize(
            for: filter,
            pointSize: currentCGFrame.size,
            fallbackScale: fallbackScale
        )
        let config = WindowCaptureStream.makeConfiguration(
            pixelSize: pixelSize,
            sourceRect: nil,
            showsCursor: false
        )

        let stream = WindowCaptureStream(filter: filter, configuration: config)
        stream.onFrame = { [weak self] surface in
            self?.videoView.updateFrame(surface: surface)
        }
        stream.onStop = { [weak self] _ in
            self?.onCaptureEnded?()
        }
        self.captureStream = stream
        return stream
    }

    func update(cgFrame: CGRect) {
        guard !isStopped else { return }
        let sizeChanged = abs(cgFrame.width - currentCGFrame.width) > 1.0 ||
                          abs(cgFrame.height - currentCGFrame.height) > 1.0
        currentCGFrame = cgFrame

        let cocoaFrame = WindowGeometry.cocoaRect(fromCG: cgFrame)
        if panel.frame != cocoaFrame {
            panel.setFrame(cocoaFrame, display: true)
        }

        if sizeChanged, let filter = contentFilter {
            let fallbackScale = WindowGeometry.backingScale(forCGRect: cgFrame)
            let pixelSize = WindowCaptureStream.pixelSize(
                for: filter,
                pointSize: cgFrame.size,
                fallbackScale: fallbackScale
            )
            captureStream?.updatePixelSize(pixelSize)
        }
    }

    func setFollowsAllSpaces(_ follow: Bool) {
        guard !isStopped else { return }
        panel.collectionBehavior = follow
            ? [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            : [.fullScreenAuxiliary, .ignoresCycle]
    }

    func setOpacity(_ alpha: Double) {
        guard !isStopped else { return }
        let clamped = max(AppConstants.minWindowOpacityValue, min(alpha, 1.0))
        panel.alphaValue = clamped
    }

    func show() {
        guard !isStopped else { return }
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    func hide() {
        if panel.isVisible {
            panel.orderOut(nil)
        }
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        onClick = nil
        onCaptureEnded = nil
        captureStream?.stop()
        captureStream = nil
        contentFilter = nil
        panel.orderOut(nil)
        panel.close()
    }

    deinit {
        captureStream?.stop()
        panel.orderOut(nil)
        panel.close()
    }
}

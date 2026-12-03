import AppKit
import SwiftUI
import ScreenCaptureKit

/// Observable state driving the SwiftUI hover toolbar of a floating Picture-in-Picture overlay.
final class FloatingOverlayState: ObservableObject {
    @Published var opacity: Double = 1.0
    @Published var isClickThrough: Bool = false
    @Published var isHovering: Bool = false
}

/// Top hover toolbar for a floating Picture-in-Picture overlay.
private struct OverlayToolbarView: View {
    let title: String
    let canFocusSource: Bool
    @ObservedObject var state: FloatingOverlayState
    let onOpacityChange: (Double) -> Void
    let onFocusSource: () -> Void
    let onToggleClickThrough: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 7) {
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundColor(.white)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            Image(systemName: "circle.lefthalf.filled")
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.8))

            Slider(value: $state.opacity, in: AppConstants.minWindowOpacityValue...1.0) { _ in }
                .frame(width: 62)
                .controlSize(.mini)
                .onChange(of: state.opacity) { newValue in
                    onOpacityChange(newValue)
                }
                .help("Overlay Opacity")

            if canFocusSource {
                Button(action: onFocusSource) {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.white.opacity(0.92))
                        .padding(4)
                        .background(Color.white.opacity(0.16))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Bring Source Window to Front (or double-click overlay)")
            }

            Button(action: onToggleClickThrough) {
                Image(systemName: "hand.raised.slash.fill")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.92))
                    .padding(4)
                    .background(Color.white.opacity(0.16))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Enable Click-Through (hover over overlay to exit or close)")

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white)
                    .padding(4)
                    .background(Color.red.opacity(0.78))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Close Floating Overlay")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.black.opacity(0.68))
        )
        .padding(6)
    }
}

/// Compact floating pill shown on hover while an overlay is in click-through (ghost) mode,
/// allowing the user to disable click-through or close the overlay at any time.
private struct GhostControlsView: View {
    let onDisableClickThrough: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onDisableClickThrough) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 22, height: 22)
                    .background(Color(red: 0.25, green: 0.62, blue: 0.96).opacity(0.88))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Disable Click-Through")

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 22, height: 22)
                    .background(Color.red.opacity(0.82))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Close Floating Overlay")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.74))
                .overlay(
                    Capsule()
                        .stroke(Color.white.opacity(0.2), lineWidth: 0.75)
                )
        )
    }
}

/// AppKit container view hosting the live video view, subtle light-blue border, and hover-triggered toolbar.
private final class FloatingOverlayContainerView: NSView {
    let videoView: LiveVideoView
    private let borderView: SubtlePinBorderView
    private let toolbarHostingView: NSHostingView<OverlayToolbarView>
    private let state: FloatingOverlayState
    private var trackingArea: NSTrackingArea?

    private let toolbarHeight: CGFloat = 38

    init(
        frame frameRect: NSRect,
        videoView: LiveVideoView,
        toolbarView: OverlayToolbarView,
        state: FloatingOverlayState
    ) {
        self.videoView = videoView
        self.borderView = SubtlePinBorderView(frame: NSRect(origin: .zero, size: frameRect.size))
        self.toolbarHostingView = NSHostingView(rootView: toolbarView)
        self.state = state

        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true

        videoView.frame = bounds
        videoView.autoresizingMask = [.width, .height]
        addSubview(videoView)

        borderView.frame = bounds
        borderView.autoresizingMask = [.width, .height]
        addSubview(borderView)

        toolbarHostingView.frame = NSRect(
            x: 0,
            y: max(0, bounds.height - toolbarHeight),
            width: bounds.width,
            height: toolbarHeight
        )
        toolbarHostingView.autoresizingMask = [.width, .minYMargin]
        toolbarHostingView.isHidden = true
        addSubview(toolbarHostingView)

        refreshBorderVisibility()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard !state.isClickThrough else { return }
        state.isHovering = true
        toolbarHostingView.isHidden = false
    }

    override func mouseExited(with event: NSEvent) {
        state.isHovering = false
        toolbarHostingView.isHidden = true
    }

    func hideToolbar() {
        state.isHovering = false
        toolbarHostingView.isHidden = true
    }

    func refreshBorderVisibility() {
        let show = UserDefaults.standard.bool(forKey: AppConstants.showPinBorderKey)
        borderView.isHidden = !show
        borderView.needsDisplay = true
    }
}

/// Identifies the capture source backing a `FloatingOverlaySession`.
enum OverlaySource {
    /// Captures a specific window (either full window when `cropNormalized == nil`, or a normalized top-left sub-region).
    case window(windowID: CGWindowID, pid: pid_t, cropNormalized: CGRect?)
    /// Fallback display-region capture when no specific app window sits under the selected area.
    case display(displayID: CGDirectDisplayID, regionInDisplay: CGRect, globalCGRect: CGRect, screen: NSScreen)
}

/// Manages a single live-captured floating Picture-in-Picture overlay (full window, window region, or display region).
final class FloatingOverlaySession {
    let id = UUID()
    let source: OverlaySource
    let windowID: CGWindowID?
    let ownerPID: pid_t
    let appName: String
    let windowTitle: String
    let isRegionCapture: Bool

    let state = FloatingOverlayState()
    private(set) var followsAllSpaces: Bool

    private let panel: NSPanel
    private var containerView: FloatingOverlayContainerView?
    private let videoView: LiveVideoView
    private var ghostControlsPanel: NSPanel?
    private var captureStream: WindowCaptureStream?
    private var lastKnownWindowBounds: CGRect
    private var isStopped = false
    private var onSessionEnded: ((UUID) -> Void)?
    private var onStateChanged: (() -> Void)?

    var displayName: String {
        if windowTitle.isEmpty || windowTitle == appName {
            return appName
        }
        return "\(appName) — \(windowTitle)"
    }

    var isClickThrough: Bool {
        state.isClickThrough
    }

    /// Initializer for a full-window floating Picture-in-Picture overlay.
    init(
        scWindow: SCWindow,
        appName: String,
        onSessionEnded: @escaping (UUID) -> Void,
        onStateChanged: @escaping () -> Void
    ) {
        let defaults = UserDefaults.standard
        let defaultSpaces = defaults.object(forKey: AppConstants.overlayFollowsAllSpacesKey) as? Bool ?? true
        let storedOpacity = defaults.double(forKey: AppConstants.defaultOverlayOpacityKey)
        let defaultOpacity = (storedOpacity >= AppConstants.minWindowOpacityValue && storedOpacity <= 1.0) ? storedOpacity : AppConstants.defaultOverlayOpacityValue
        let cornerRaw = defaults.string(forKey: AppConstants.defaultOverlayCornerKey) ?? AppConstants.defaultOverlayCornerValue
        let corner = OverlayCorner(rawValue: cornerRaw) ?? .topRight

        let wid = scWindow.windowID
        let pid = scWindow.owningApplication?.processID ?? 0
        self.source = .window(windowID: wid, pid: pid, cropNormalized: nil)
        self.windowID = wid
        self.ownerPID = pid
        self.appName = appName
        self.windowTitle = scWindow.title ?? ""
        self.isRegionCapture = false
        self.followsAllSpaces = defaultSpaces
        self.lastKnownWindowBounds = scWindow.frame
        self.onSessionEnded = onSessionEnded
        self.onStateChanged = onStateChanged

        let sourceSize = scWindow.frame.size
        let aspect = sourceSize.height > 0 ? (sourceSize.width / sourceSize.height) : (16.0 / 9.0)
        let targetWidth: CGFloat = min(max(sourceSize.width * 0.5, 320), 560)
        let targetHeight: CGFloat = max(targetWidth / max(aspect, 0.35), 160)
        let initialRect = Self.initialRectForCorner(corner, width: targetWidth, height: targetHeight)

        self.panel = Self.makePanel(initialRect: initialRect, followsAllSpaces: defaultSpaces, alpha: defaultOpacity)
        self.videoView = LiveVideoView(frame: NSRect(origin: .zero, size: initialRect.size), preservesAspectRatio: true, cornerRadius: 10)
        self.videoView.contentAspectSize = sourceSize.width > 0 && sourceSize.height > 0 ? sourceSize : initialRect.size
        self.state.opacity = defaultOpacity

        if sourceSize.width > 10 && sourceSize.height > 10 {
            self.panel.contentAspectRatio = sourceSize
        }
        installInteractiveContent()
    }

    /// Initializer for a window-bound cropped region Picture-in-Picture overlay.
    init(
        windowInfo: CapturedWindowInfo,
        regionInWindowCG: CGRect,
        initialCocoaFrame: NSRect,
        onSessionEnded: @escaping (UUID) -> Void,
        onStateChanged: @escaping () -> Void
    ) {
        let defaults = UserDefaults.standard
        let defaultSpaces = defaults.object(forKey: AppConstants.overlayFollowsAllSpacesKey) as? Bool ?? true
        let storedOpacity = defaults.double(forKey: AppConstants.defaultOverlayOpacityKey)
        let defaultOpacity = (storedOpacity >= AppConstants.minWindowOpacityValue && storedOpacity <= 1.0) ? storedOpacity : AppConstants.defaultOverlayOpacityValue

        let winW = max(windowInfo.bounds.width, 1)
        let winH = max(windowInfo.bounds.height, 1)
        let nx = min(max(regionInWindowCG.minX / winW, 0), 0.99)
        let ny = min(max(regionInWindowCG.minY / winH, 0), 0.99)
        let nw = min(max(regionInWindowCG.width / winW, 0.01), 1.0 - nx)
        let nh = min(max(regionInWindowCG.height / winH, 0.01), 1.0 - ny)
        let cropNormalized = CGRect(x: nx, y: ny, width: nw, height: nh)

        self.source = .window(windowID: windowInfo.windowID, pid: windowInfo.ownerPID, cropNormalized: cropNormalized)
        self.windowID = windowInfo.windowID
        self.ownerPID = windowInfo.ownerPID
        self.appName = windowInfo.ownerName
        self.windowTitle = "Region (\(Int(regionInWindowCG.width))×\(Int(regionInWindowCG.height)))"
        self.isRegionCapture = true
        self.followsAllSpaces = defaultSpaces
        self.lastKnownWindowBounds = windowInfo.bounds
        self.onSessionEnded = onSessionEnded
        self.onStateChanged = onStateChanged

        let contentSize = regionInWindowCG.size
        let aspect = contentSize.height > 0 ? (contentSize.width / contentSize.height) : 1.0
        let width = max(min(contentSize.width, 720), 180)
        let height = max(width / max(aspect, 0.25), 90)

        let screenVisible = (NSScreen.screens.first(where: { $0.frame.intersects(initialCocoaFrame) }) ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let clampedX = min(max(initialCocoaFrame.minX, screenVisible.minX + 12), max(screenVisible.minX + 12, screenVisible.maxX - width - 12))
        let clampedY = min(max(initialCocoaFrame.minY, screenVisible.minY + 12), max(screenVisible.minY + 12, screenVisible.maxY - height - 12))
        let initialRect = NSRect(x: clampedX, y: clampedY, width: width, height: height)

        self.panel = Self.makePanel(initialRect: initialRect, followsAllSpaces: defaultSpaces, alpha: defaultOpacity)
        self.videoView = LiveVideoView(frame: NSRect(origin: .zero, size: initialRect.size), preservesAspectRatio: true, cornerRadius: 10)
        self.videoView.cropRect = cropNormalized
        self.videoView.contentAspectSize = contentSize
        self.state.opacity = defaultOpacity

        if contentSize.width > 10 && contentSize.height > 10 {
            self.panel.contentAspectRatio = contentSize
        }
        installInteractiveContent()
    }

    /// Initializer for a fallback display-region floating overlay (when no specific app window is under the crop).
    init(
        region: SelectedScreenRegion,
        regionIndex: Int,
        onSessionEnded: @escaping (UUID) -> Void,
        onStateChanged: @escaping () -> Void
    ) {
        let defaults = UserDefaults.standard
        let defaultSpaces = defaults.object(forKey: AppConstants.overlayFollowsAllSpacesKey) as? Bool ?? true
        let storedOpacity = defaults.double(forKey: AppConstants.defaultOverlayOpacityKey)
        let defaultOpacity = (storedOpacity >= AppConstants.minWindowOpacityValue && storedOpacity <= 1.0) ? storedOpacity : AppConstants.defaultOverlayOpacityValue

        let globalCG = WindowGeometry.cgRect(fromCocoa: region.cocoaScreenRect)
        self.source = .display(
            displayID: region.displayID,
            regionInDisplay: region.sourceRect,
            globalCGRect: globalCG,
            screen: region.screen
        )
        self.windowID = nil
        self.ownerPID = 0
        self.appName = "Screen Region \(regionIndex)"
        self.windowTitle = "\(Int(region.sourceRect.width))×\(Int(region.sourceRect.height))"
        self.isRegionCapture = true
        self.followsAllSpaces = defaultSpaces
        self.lastKnownWindowBounds = globalCG
        self.onSessionEnded = onSessionEnded
        self.onStateChanged = onStateChanged

        let contentSize = region.sourceRect.size
        let aspect = contentSize.height > 0 ? (contentSize.width / contentSize.height) : 1.0
        let width = max(min(contentSize.width, 720), 180)
        let height = max(width / max(aspect, 0.25), 90)

        let visible = region.screen.visibleFrame
        let clampedX = min(max(region.cocoaScreenRect.minX, visible.minX + 12), max(visible.minX + 12, visible.maxX - width - 12))
        let clampedY = min(max(region.cocoaScreenRect.minY, visible.minY + 12), max(visible.minY + 12, visible.maxY - height - 12))
        let initialRect = NSRect(x: clampedX, y: clampedY, width: width, height: height)

        self.panel = Self.makePanel(initialRect: initialRect, followsAllSpaces: defaultSpaces, alpha: defaultOpacity)
        self.videoView = LiveVideoView(frame: NSRect(origin: .zero, size: initialRect.size), preservesAspectRatio: true, cornerRadius: 10)
        self.videoView.contentAspectSize = contentSize
        self.state.opacity = defaultOpacity

        if contentSize.width > 10 && contentSize.height > 10 {
            self.panel.contentAspectRatio = contentSize
        }
        installInteractiveContent()
    }

    private func installInteractiveContent() {
        let canFocus: Bool
        if case .window = source { canFocus = true } else { canFocus = false }

        let toolbarView = OverlayToolbarView(
            title: displayName,
            canFocusSource: canFocus,
            state: state,
            onOpacityChange: { [weak self] newOpacity in
                self?.panel.alphaValue = newOpacity
            },
            onFocusSource: { [weak self] in
                self?.focusSourceWindow()
            },
            onToggleClickThrough: { [weak self] in
                self?.setClickThrough(true)
            },
            onClose: { [weak self] in
                guard let self = self else { return }
                let id = self.id
                let callback = self.onSessionEnded
                self.stop()
                callback?(id)
            }
        )

        let freshContainer = FloatingOverlayContainerView(
            frame: NSRect(origin: .zero, size: panel.frame.size),
            videoView: videoView,
            toolbarView: toolbarView,
            state: state
        )
        self.containerView = freshContainer
        panel.contentView = freshContainer

        videoView.onDoubleClick = { [weak self] _ in
            self?.focusSourceWindow()
        }

        videoView.onScroll = { [weak self] event, normalizedTopLeft, displayedSize in
            self?.handleScroll(event: event, normalizedTopLeft: normalizedTopLeft, displayedSize: displayedSize)
        }
    }

    private static func initialRectForCorner(_ corner: OverlayCorner, width: CGFloat, height: CGFloat) -> NSRect {
        guard let screenFrame = NSScreen.main?.visibleFrame else {
            return NSRect(x: 100, y: 100, width: width, height: height)
        }
        let margin: CGFloat = 28
        switch corner {
        case .topRight:
            return NSRect(x: screenFrame.maxX - width - margin, y: screenFrame.maxY - height - margin, width: width, height: height)
        case .topLeft:
            return NSRect(x: screenFrame.minX + margin, y: screenFrame.maxY - height - margin, width: width, height: height)
        case .bottomRight:
            return NSRect(x: screenFrame.maxX - width - margin, y: screenFrame.minY + margin, width: width, height: height)
        case .bottomLeft:
            return NSRect(x: screenFrame.minX + margin, y: screenFrame.minY + margin, width: width, height: height)
        }
    }

    private static func makePanel(initialRect: NSRect, followsAllSpaces: Bool, alpha: Double) -> NSPanel {
        let panel = NSPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.alphaValue = alpha
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 140, height: 80)
        panel.collectionBehavior = followsAllSpaces ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.fullScreenAuxiliary]
        return panel
    }

    // MARK: - Capture Setup & Start
    func startWindowCapture(scWindow: SCWindow) async throws {
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let fallbackScale = await MainActor.run { WindowGeometry.backingScale(forCGRect: scWindow.frame) }
        let pixelSize = WindowCaptureStream.pixelSize(
            for: filter,
            pointSize: scWindow.frame.size,
            fallbackScale: fallbackScale
        )
        let config = WindowCaptureStream.makeConfiguration(
            pixelSize: pixelSize,
            sourceRect: nil,
            showsCursor: WindowCaptureStream.configuredShowsCursor()
        )
        try await startCapture(filter: filter, config: config)
    }

    func startDisplayRegionCapture(
        display: SCDisplay,
        excludingApps: [SCRunningApplication],
        region: SelectedScreenRegion
    ) async throws {
        let filter = SCContentFilter(display: display, excludingApplications: excludingApps, exceptingWindows: [])
        let scale = await MainActor.run { region.screen.backingScaleFactor }
        let pixelSize = WindowCaptureStream.pixelSize(
            for: filter,
            pointSize: region.sourceRect.size,
            fallbackScale: scale
        )
        let config = WindowCaptureStream.makeConfiguration(
            pixelSize: pixelSize,
            sourceRect: region.sourceRect,
            showsCursor: WindowCaptureStream.configuredShowsCursor()
        )
        try await startCapture(filter: filter, config: config)
    }

    private func startCapture(filter: SCContentFilter, config: SCStreamConfiguration) async throws {
        let stream = WindowCaptureStream(filter: filter, configuration: config)
        stream.onFrame = { [weak self] surface in
            self?.videoView.updateFrame(surface: surface)
        }
        stream.onStop = { [weak self] _ in
            guard let self = self else { return }
            let id = self.id
            let callback = self.onSessionEnded
            self.stop()
            callback?(id)
        }
        self.captureStream = stream
        try await stream.start()

        await MainActor.run {
            if !self.isStopped {
                self.panel.orderFrontRegardless()
            }
        }
    }

    // MARK: - Scroll & Focus Interaction
    private func focusSourceWindow() {
        guard case let .window(wid, pid, _) = source else { return }
        let axWindow = WindowGeometry.axWindow(for: wid, pid: pid)
        WindowFocus.focus(pid: pid, axWindow: axWindow)
    }

    private func handleScroll(event: NSEvent, normalizedTopLeft: CGPoint, displayedSize: CGSize) {
        switch source {
        case let .window(wid, pid, cropNormalized):
            let bounds = WindowGeometry.info(for: wid)?.bounds ?? lastKnownWindowBounds
            lastKnownWindowBounds = bounds
            guard bounds.width > 0, bounds.height > 0 else { return }

            let wx: CGFloat
            let wy: CGFloat
            let sourceHeight: CGFloat
            if let crop = cropNormalized {
                wx = crop.minX + normalizedTopLeft.x * crop.width
                wy = crop.minY + normalizedTopLeft.y * crop.height
                sourceHeight = bounds.height * crop.height
            } else {
                wx = normalizedTopLeft.x
                wy = normalizedTopLeft.y
                sourceHeight = bounds.height
            }

            let targetPoint = CGPoint(
                x: bounds.minX + wx * bounds.width,
                y: bounds.minY + wy * bounds.height
            )
            let deltaScale = displayedSize.height > 0 ? (sourceHeight / displayedSize.height) : 1.0
            ScrollForwarder.forward(
                event,
                toPID: pid,
                windowID: wid,
                at: targetPoint,
                deltaScale: deltaScale
            )

        case let .display(_, _, globalCGRect, _):
            let targetPoint = CGPoint(
                x: globalCGRect.minX + normalizedTopLeft.x * globalCGRect.width,
                y: globalCGRect.minY + normalizedTopLeft.y * globalCGRect.height
            )
            let ownPID = NSRunningApplication.current.processIdentifier
            guard let targetWindow = WindowGeometry.topmostWindow(containing: targetPoint, excludingPID: ownPID) else {
                return
            }
            let deltaScale = displayedSize.height > 0 ? (globalCGRect.height / displayedSize.height) : 1.0
            ScrollForwarder.forward(
                event,
                toPID: targetWindow.ownerPID,
                windowID: targetWindow.windowID,
                at: targetPoint,
                deltaScale: deltaScale
            )
        }
    }

    // MARK: - Click-Through (Ghost) Mode & Hover Escape Pill
    func setClickThrough(_ enabled: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isStopped else { return }
            self.state.isClickThrough = enabled
            self.panel.ignoresMouseEvents = enabled
            if enabled {
                (self.panel.contentView as? FloatingOverlayContainerView)?.hideToolbar()
                self.ensureGhostControlsPanel()
            } else {
                self.ghostControlsPanel?.orderOut(nil)
            }
            self.onStateChanged?()
        }
    }

    private func ensureGhostControlsPanel() {
        guard ghostControlsPanel == nil else { return }
        let pillSize = NSSize(width: 66, height: 30)
        let controlsPanel = NSPanel(
            contentRect: NSRect(origin: .zero, size: pillSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        controlsPanel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        controlsPanel.backgroundColor = .clear
        controlsPanel.isOpaque = false
        controlsPanel.hasShadow = true
        controlsPanel.hidesOnDeactivate = false
        controlsPanel.isReleasedWhenClosed = false
        controlsPanel.ignoresMouseEvents = false
        controlsPanel.collectionBehavior = followsAllSpaces ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.fullScreenAuxiliary]

        let controlsView = GhostControlsView(
            onDisableClickThrough: { [weak self] in
                self?.setClickThrough(false)
            },
            onClose: { [weak self] in
                guard let self = self else { return }
                let id = self.id
                let callback = self.onSessionEnded
                self.stop()
                callback?(id)
            }
        )
        controlsPanel.contentView = NSHostingView(rootView: controlsView)
        self.ghostControlsPanel = controlsPanel
    }

    /// Called by `FloatingOverlayManager`'s mouse-poll timer while click-through mode is active.
    func updateGhostControls(forMouseLocation mouseLocation: NSPoint) {
        guard !isStopped, state.isClickThrough, panel.isVisible else {
            ghostControlsPanel?.orderOut(nil)
            return
        }

        ensureGhostControlsPanel()
        guard let controlsPanel = ghostControlsPanel else { return }

        let pillSize = controlsPanel.frame.size
        let pillOrigin = NSPoint(
            x: panel.frame.maxX - pillSize.width - 8,
            y: panel.frame.maxY - pillSize.height - 8
        )
        let targetFrame = NSRect(origin: pillOrigin, size: pillSize)

        let hoverHitRect = panel.frame.insetBy(dx: -4, dy: -4)
        let isHoveringOverlay = hoverHitRect.contains(mouseLocation) || targetFrame.contains(mouseLocation)

        if isHoveringOverlay {
            if controlsPanel.frame != targetFrame {
                controlsPanel.setFrame(targetFrame, display: true)
            }
            if !controlsPanel.isVisible {
                controlsPanel.orderFrontRegardless()
            }
        } else if controlsPanel.isVisible {
            controlsPanel.orderOut(nil)
        }
    }

    // MARK: - Spaces, Visibility & Styling
    func setFollowsAllSpaces(_ follow: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isStopped else { return }
            self.followsAllSpaces = follow
            let behavior: NSWindow.CollectionBehavior = follow ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.fullScreenAuxiliary]
            self.panel.collectionBehavior = behavior
            self.ghostControlsPanel?.collectionBehavior = behavior
            self.onStateChanged?()
        }
    }

    func setOpacity(_ alpha: Double) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isStopped else { return }
            let clamped = max(AppConstants.minWindowOpacityValue, min(alpha, 1.0))
            self.state.opacity = clamped
            self.panel.alphaValue = clamped
        }
    }

    func setHidden(_ hidden: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isStopped else { return }
            if hidden {
                self.panel.orderOut(nil)
                self.ghostControlsPanel?.orderOut(nil)
            } else {
                self.panel.orderFrontRegardless()
            }
        }
    }

    func refreshBorderStyle() {
        (panel.contentView as? FloatingOverlayContainerView)?.refreshBorderVisibility()
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        onSessionEnded = nil
        onStateChanged = nil
        captureStream?.stop()
        captureStream = nil

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.ghostControlsPanel?.orderOut(nil)
            self.ghostControlsPanel?.close()
            self.ghostControlsPanel = nil
            self.panel.orderOut(nil)
            self.panel.close()
        }
    }

    deinit {
        captureStream?.stop()
        ghostControlsPanel?.orderOut(nil)
        ghostControlsPanel?.close()
        panel.orderOut(nil)
        panel.close()
    }
}

/// Coordinates all active ScreenCaptureKit floating Picture-in-Picture overlays.
final class FloatingOverlayManager {
    private(set) var sessions: [FloatingOverlaySession] = []
    private(set) var areOverlaysHidden: Bool = false
    private var regionCounter: Int = 0
    private var ghostHoverTimer: Timer?
    private var defaultsObserver: NSObjectProtocol?

    var onOverlaysChanged: (() -> Void)?

    init() {
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.sessions.forEach { $0.refreshBorderStyle() }
        }
    }

    deinit {
        ghostHoverTimer?.invalidate()
        ghostHoverTimer = nil
        if let observer = defaultsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        closeAllOverlays()
    }

    // MARK: - Full Window PiP
    func toggleWindowOverlay(
        for app: NSRunningApplication,
        windowID: CGWindowID?,
        focusedWindowTitle: String?,
        completion: @escaping (Result<Bool, Error>) -> Void
    ) {
        guard ScreenCapturePermission.ensure() else {
            completion(.failure(NSError(domain: "FloatingOverlay", code: 1, userInfo: [NSLocalizedDescriptionKey: "Screen Recording permission required"])))
            return
        }

        let pid = app.processIdentifier
        let appName = app.localizedName ?? "Window"

        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                let appWindows = content.windows.filter { window in
                    window.owningApplication?.processID == pid &&
                    window.windowLayer == 0 &&
                    window.frame.width > 50 &&
                    window.frame.height > 50
                }

                let targetWindow: SCWindow?
                if let wid = windowID, let exact = appWindows.first(where: { $0.windowID == wid }) {
                    targetWindow = exact
                } else if let title = focusedWindowTitle, !title.isEmpty,
                          let byTitle = appWindows.first(where: { $0.title == title && $0.isOnScreen }) ?? appWindows.first(where: { $0.title == title }) {
                    targetWindow = byTitle
                } else {
                    targetWindow = appWindows.first(where: { $0.isOnScreen }) ?? appWindows.first
                }

                guard let scWindow = targetWindow else {
                    await MainActor.run {
                        completion(.failure(NSError(domain: "FloatingOverlay", code: 2, userInfo: [NSLocalizedDescriptionKey: "No capturable window found for \(appName)"])))
                    }
                    return
                }

                // Toggle off if a full-window PiP already exists for this window
                let existing = await MainActor.run {
                    self.sessions.first(where: { !$0.isRegionCapture && $0.windowID == scWindow.windowID })
                }
                if let existing = existing {
                    await MainActor.run {
                        self.closeOverlay(id: existing.id)
                        completion(.success(false))
                    }
                    return
                }

                let session = await MainActor.run {
                    FloatingOverlaySession(
                        scWindow: scWindow,
                        appName: appName,
                        onSessionEnded: { [weak self] endedID in
                            self?.removeSession(id: endedID)
                        },
                        onStateChanged: { [weak self] in
                            self?.syncGhostHoverTimer()
                            self?.onOverlaysChanged?()
                        }
                    )
                }

                do {
                    try await session.startWindowCapture(scWindow: scWindow)
                } catch {
                    session.stop()
                    throw error
                }

                await MainActor.run {
                    self.areOverlaysHidden = false
                    for existingSession in self.sessions {
                        existingSession.setHidden(false)
                    }
                    self.sessions.append(session)
                    self.syncGhostHoverTimer()
                    self.onOverlaysChanged?()
                    completion(.success(true))
                }
            } catch {
                await MainActor.run {
                    completion(.failure(error))
                }
            }
        }
    }

    // MARK: - Window-Bound Cropped Region PiP
    func startWindowRegionOverlay(
        window: CapturedWindowInfo,
        regionInWindowCG: CGRect,
        initialCocoaFrame: NSRect,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        guard ScreenCapturePermission.ensure() else {
            completion(.failure(NSError(domain: "FloatingOverlay", code: 1, userInfo: [NSLocalizedDescriptionKey: "Screen Recording permission required"])))
            return
        }

        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                guard let scWindow = content.windows.first(where: { $0.windowID == window.windowID }) else {
                    await MainActor.run {
                        completion(.failure(NSError(domain: "FloatingOverlay", code: 4, userInfo: [NSLocalizedDescriptionKey: "Could not find target window to crop"])))
                    }
                    return
                }

                let session = await MainActor.run {
                    FloatingOverlaySession(
                        windowInfo: window,
                        regionInWindowCG: regionInWindowCG,
                        initialCocoaFrame: initialCocoaFrame,
                        onSessionEnded: { [weak self] endedID in
                            self?.removeSession(id: endedID)
                        },
                        onStateChanged: { [weak self] in
                            self?.syncGhostHoverTimer()
                            self?.onOverlaysChanged?()
                        }
                    )
                }

                do {
                    try await session.startWindowCapture(scWindow: scWindow)
                } catch {
                    session.stop()
                    throw error
                }

                await MainActor.run {
                    self.areOverlaysHidden = false
                    for existingSession in self.sessions {
                        existingSession.setHidden(false)
                    }
                    self.sessions.append(session)
                    self.syncGhostHoverTimer()
                    self.onOverlaysChanged?()
                    completion(.success(()))
                }
            } catch {
                await MainActor.run {
                    completion(.failure(error))
                }
            }
        }
    }

    // MARK: - Fallback Display Region PiP
    func startDisplayRegionOverlay(
        region: SelectedScreenRegion,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        guard ScreenCapturePermission.ensure() else {
            completion(.failure(NSError(domain: "FloatingOverlay", code: 1, userInfo: [NSLocalizedDescriptionKey: "Screen Recording permission required"])))
            return
        }

        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let scDisplay = content.displays.first(where: { $0.displayID == region.displayID }) ?? content.displays.first else {
                    await MainActor.run {
                        completion(.failure(NSError(domain: "FloatingOverlay", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not find target display"])))
                    }
                    return
                }

                let ownBundleID = Bundle.main.bundleIdentifier
                let ownPID = NSRunningApplication.current.processIdentifier
                let excludedApps = content.applications.filter { app in
                    if let ownBundleID = ownBundleID, app.bundleIdentifier == ownBundleID {
                        return true
                    }
                    return app.processID == ownPID
                }

                let session = await MainActor.run { () -> FloatingOverlaySession in
                    self.regionCounter += 1
                    return FloatingOverlaySession(
                        region: region,
                        regionIndex: self.regionCounter,
                        onSessionEnded: { [weak self] endedID in
                            self?.removeSession(id: endedID)
                        },
                        onStateChanged: { [weak self] in
                            self?.syncGhostHoverTimer()
                            self?.onOverlaysChanged?()
                        }
                    )
                }

                do {
                    try await session.startDisplayRegionCapture(
                        display: scDisplay,
                        excludingApps: excludedApps,
                        region: region
                    )
                } catch {
                    session.stop()
                    throw error
                }

                await MainActor.run {
                    self.areOverlaysHidden = false
                    for existingSession in self.sessions {
                        existingSession.setHidden(false)
                    }
                    self.sessions.append(session)
                    self.syncGhostHoverTimer()
                    self.onOverlaysChanged?()
                    completion(.success(()))
                }
            } catch {
                await MainActor.run {
                    completion(.failure(error))
                }
            }
        }
    }

    // MARK: - Ghost Mode Hover Polling
    private func syncGhostHoverTimer() {
        let needsTimer = sessions.contains(where: { $0.isClickThrough })
        if needsTimer {
            if ghostHoverTimer == nil {
                ghostHoverTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                    self?.pollGhostHover()
                }
            }
        } else {
            ghostHoverTimer?.invalidate()
            ghostHoverTimer = nil
        }
    }

    private func pollGhostHover() {
        let mouseLocation = NSEvent.mouseLocation
        for session in sessions where session.isClickThrough {
            session.updateGhostControls(forMouseLocation: mouseLocation)
        }
    }

    // MARK: - Overlay Lifecycle Controls
    @discardableResult
    func toggleAllOverlaysVisibility() -> Bool {
        guard !sessions.isEmpty else { return false }
        areOverlaysHidden.toggle()
        for session in sessions {
            session.setHidden(areOverlaysHidden)
        }
        onOverlaysChanged?()
        return areOverlaysHidden
    }

    func toggleClickThrough(for id: UUID) {
        guard let session = sessions.first(where: { $0.id == id }) else { return }
        session.setClickThrough(!session.isClickThrough)
    }

    func toggleFollowsAllSpaces(for id: UUID) {
        guard let session = sessions.first(where: { $0.id == id }) else { return }
        session.setFollowsAllSpaces(!session.followsAllSpaces)
    }

    func setOpacity(_ alpha: Double, for id: UUID) {
        guard let session = sessions.first(where: { $0.id == id }) else { return }
        session.setOpacity(alpha)
    }

    func closeOverlay(id: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        let session = sessions.remove(at: index)
        session.stop()
        if sessions.isEmpty {
            areOverlaysHidden = false
        }
        syncGhostHoverTimer()
        onOverlaysChanged?()
    }

    func closeOverlays(forPID pid: pid_t) {
        guard pid > 0 else { return }
        let matching = sessions.filter { $0.ownerPID == pid }
        guard !matching.isEmpty else { return }
        for session in matching {
            session.stop()
        }
        sessions.removeAll { $0.ownerPID == pid }
        if sessions.isEmpty {
            areOverlaysHidden = false
        }
        syncGhostHoverTimer()
        onOverlaysChanged?()
    }

    func closeAllOverlays() {
        for session in sessions {
            session.stop()
        }
        sessions.removeAll()
        areOverlaysHidden = false
        syncGhostHoverTimer()
        onOverlaysChanged?()
    }

    private func removeSession(id: UUID) {
        sessions.removeAll { $0.id == id }
        if sessions.isEmpty {
            areOverlaysHidden = false
        }
        syncGhostHoverTimer()
        onOverlaysChanged?()
    }
}

import AppKit
import SwiftUI
import ScreenCaptureKit
import CoreMedia
import CoreVideo
import IOSurface
import QuartzCore

/// Backing view that displays live ScreenCaptureKit IOSurface frames with zero-copy GPU rendering.
final class LiveVideoNSView: NSView {
    let videoLayer = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.85).cgColor
        videoLayer.contentsGravity = .resizeAspect
        videoLayer.frame = bounds
        videoLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(videoLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer.frame = bounds
        CATransaction.commit()
    }

    func updateFrame(surface: IOSurfaceRef) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer.contents = surface
        CATransaction.commit()
    }
}

struct LiveVideoRepresentable: NSViewRepresentable {
    let videoView: LiveVideoNSView

    func makeNSView(context: Context) -> LiveVideoNSView {
        videoView
    }

    func updateNSView(_ nsView: LiveVideoNSView, context: Context) {}
}

/// Observable state for a single floating Picture-in-Picture overlay.
final class FloatingOverlayState: ObservableObject {
    @Published var opacity: Double = 1.0
    @Published var isClickThrough: Bool = false
    @Published var isHovering: Bool = false
}

/// SwiftUI chrome wrapping the live video view with hover controls and a subtle light-blue border.
struct FloatingOverlayContentView: View {
    let title: String
    let videoView: LiveVideoNSView
    @ObservedObject var state: FloatingOverlayState
    let onOpacityChange: (Double) -> Void
    let onToggleClickThrough: () -> Void
    let onClose: () -> Void

    @AppStorage(AppConstants.showPinBorderKey) private var showPinBorder: Bool = true
    @AppStorage(AppConstants.pinBorderWidthKey) private var pinBorderWidth: Double = AppConstants.defaultPinBorderWidthValue
    @AppStorage(AppConstants.pinBorderOpacityKey) private var pinBorderOpacity: Double = AppConstants.defaultPinBorderOpacityValue

    private let subtleLightBlue = Color(red: 0.48, green: 0.80, blue: 1.0)

    var body: some View {
        ZStack(alignment: .top) {
            LiveVideoRepresentable(videoView: videoView)
                .clipShape(RoundedRectangle(cornerRadius: 10))

            if state.isHovering && !state.isClickThrough {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 6)

                    Image(systemName: "circle.lefthalf.filled")
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.8))

                    Slider(value: $state.opacity, in: 0.25...1.0) { _ in }
                        .frame(width: 68)
                        .controlSize(.mini)
                        .onChange(of: state.opacity) { newValue in
                            onOpacityChange(newValue)
                        }
                        .help("Overlay Opacity")

                    Button(action: onToggleClickThrough) {
                        Image(systemName: "hand.raised.slash.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.9))
                            .padding(4)
                            .background(Color.white.opacity(0.15))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Enable Click-Through (disable from menu bar)")

                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.white)
                            .padding(4)
                            .background(Color.red.opacity(0.75))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Close Floating Overlay")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.black.opacity(0.65))
                )
                .padding(6)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(
                    showPinBorder ? subtleLightBlue.opacity(pinBorderOpacity) : Color.clear,
                    lineWidth: CGFloat(pinBorderWidth)
                )
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                state.isHovering = hovering
            }
        }
    }
}

/// Manages a single live-captured floating Picture-in-Picture overlay window (either full window or cropped region).
final class FloatingOverlaySession: NSObject, SCStreamOutput, SCStreamDelegate {
    let id = UUID()
    let windowID: CGWindowID?
    let ownerPID: pid_t
    let appName: String
    let windowTitle: String
    let isRegionCapture: Bool

    let state = FloatingOverlayState()
    private(set) var followsAllSpaces: Bool
    private let panel: NSPanel
    private let videoView: LiveVideoNSView
    private var stream: SCStream?
    private let sampleQueue = DispatchQueue(label: "com.alwaysontop.reworked.overlay.capture", qos: .userInteractive)
    private var onSessionEnded: ((UUID) -> Void)?

    var displayName: String {
        if windowTitle.isEmpty || windowTitle == appName {
            return appName
        }
        return "\(appName) — \(windowTitle)"
    }

    var isClickThrough: Bool {
        state.isClickThrough
    }

    /// Initializer for a full-window floating overlay.
    init(
        scWindow: SCWindow,
        appName: String,
        showSubtleBorder: Bool,
        onSessionEnded: @escaping (UUID) -> Void
    ) {
        let defaults = UserDefaults.standard
        let defaultSpaces = defaults.object(forKey: AppConstants.overlayFollowsAllSpacesKey) as? Bool ?? true
        let storedOpacity = defaults.double(forKey: AppConstants.defaultOverlayOpacityKey)
        let defaultOpacity = (storedOpacity >= 0.25 && storedOpacity <= 1.0) ? storedOpacity : AppConstants.defaultOverlayOpacityValue
        let cornerRaw = defaults.string(forKey: AppConstants.defaultOverlayCornerKey) ?? AppConstants.defaultOverlayCornerValue
        let corner = OverlayCorner(rawValue: cornerRaw) ?? .topRight

        self.windowID = scWindow.windowID
        self.ownerPID = scWindow.owningApplication?.processID ?? 0
        self.appName = appName
        self.windowTitle = scWindow.title ?? ""
        self.isRegionCapture = false
        self.followsAllSpaces = defaultSpaces
        self.onSessionEnded = onSessionEnded

        let sourceSize = scWindow.frame.size
        let aspect = sourceSize.height > 0 ? (sourceSize.width / sourceSize.height) : (16.0 / 9.0)
        let targetWidth: CGFloat = min(max(sourceSize.width * 0.5, 320), 560)
        let targetHeight: CGFloat = max(targetWidth / max(aspect, 0.4), 180)

        let initialRect = Self.initialRectForCorner(corner, width: targetWidth, height: targetHeight)

        self.panel = Self.makePanel(initialRect: initialRect, followsAllSpaces: defaultSpaces, alpha: defaultOpacity)
        self.videoView = LiveVideoNSView(frame: NSRect(origin: .zero, size: initialRect.size))
        self.state.opacity = defaultOpacity

        super.init()
        configureContentView()
    }

    /// Initializer for a cropped screen-region floating overlay.
    init(
        region: SelectedScreenRegion,
        regionIndex: Int,
        showSubtleBorder: Bool,
        onSessionEnded: @escaping (UUID) -> Void
    ) {
        let defaults = UserDefaults.standard
        let defaultSpaces = defaults.object(forKey: AppConstants.overlayFollowsAllSpacesKey) as? Bool ?? true
        let storedOpacity = defaults.double(forKey: AppConstants.defaultOverlayOpacityKey)
        let defaultOpacity = (storedOpacity >= 0.25 && storedOpacity <= 1.0) ? storedOpacity : AppConstants.defaultOverlayOpacityValue

        self.windowID = nil
        self.ownerPID = 0
        self.appName = "Region \(regionIndex)"
        self.windowTitle = "\(Int(region.sourceRect.width))×\(Int(region.sourceRect.height))"
        self.isRegionCapture = true
        self.followsAllSpaces = defaultSpaces
        self.onSessionEnded = onSessionEnded

        let width = max(min(region.sourceRect.width, 720), 180)
        let aspect = region.sourceRect.height > 0 ? (region.sourceRect.width / region.sourceRect.height) : 1.0
        let height = max(width / max(aspect, 0.25), 100)

        let visible = region.screen.visibleFrame
        let clampedX = min(max(region.cocoaScreenRect.minX, visible.minX + 12), visible.maxX - width - 12)
        let clampedY = min(max(region.cocoaScreenRect.minY, visible.minY + 12), visible.maxY - height - 12)
        let initialRect = NSRect(x: clampedX, y: clampedY, width: width, height: height)

        self.panel = Self.makePanel(initialRect: initialRect, followsAllSpaces: defaultSpaces, alpha: defaultOpacity)
        self.videoView = LiveVideoNSView(frame: NSRect(origin: .zero, size: initialRect.size))
        self.state.opacity = defaultOpacity

        super.init()
        configureContentView()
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
        panel.minSize = NSSize(width: 160, height: 90)
        panel.collectionBehavior = followsAllSpaces ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.fullScreenAuxiliary]
        return panel
    }

    private func configureContentView() {
        let contentView = FloatingOverlayContentView(
            title: displayName,
            videoView: videoView,
            state: state,
            onOpacityChange: { [weak self] newOpacity in
                self?.panel.alphaValue = newOpacity
            },
            onToggleClickThrough: { [weak self] in
                self?.setClickThrough(true)
            },
            onClose: { [weak self] in
                guard let self = self else { return }
                self.stop()
                self.onSessionEnded?(self.id)
            }
        )
        panel.contentView = NSHostingView(rootView: contentView)
    }

    private static func configuredFrameRate() -> Int32 {
        let stored = UserDefaults.standard.integer(forKey: AppConstants.overlayFrameRateKey)
        if stored == 15 || stored == 30 || stored == 60 {
            return Int32(stored)
        }
        return Int32(AppConstants.defaultOverlayFrameRateValue)
    }

    private static func configuredShowsCursor() -> Bool {
        UserDefaults.standard.bool(forKey: AppConstants.overlayShowsCursorKey)
    }

    func start(with scWindow: SCWindow) async throws {
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let config = SCStreamConfiguration()
        let scale = await MainActor.run { NSScreen.main?.backingScaleFactor ?? 2.0 }
        config.width = max(Int(scWindow.frame.width * scale), 320)
        config.height = max(Int(scWindow.frame.height * scale), 180)
        config.minimumFrameInterval = CMTime(value: 1, timescale: Self.configuredFrameRate())
        config.showsCursor = Self.configuredShowsCursor()
        config.scalesToFit = true
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.queueDepth = 3

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        self.stream = stream

        try await stream.startCapture()

        await MainActor.run {
            self.panel.orderFrontRegardless()
        }
    }

    func startRegion(display: SCDisplay, excludingApps: [SCRunningApplication], region: SelectedScreenRegion) async throws {
        let filter = SCContentFilter(display: display, excludingApplications: excludingApps, exceptingWindows: [])
        let config = SCStreamConfiguration()
        let scale = await MainActor.run { region.screen.backingScaleFactor }
        config.sourceRect = region.sourceRect
        config.width = max(Int(region.sourceRect.width * scale), 160)
        config.height = max(Int(region.sourceRect.height * scale), 90)
        config.minimumFrameInterval = CMTime(value: 1, timescale: Self.configuredFrameRate())
        config.showsCursor = Self.configuredShowsCursor()
        config.scalesToFit = true
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.queueDepth = 3

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        self.stream = stream

        try await stream.startCapture()

        await MainActor.run {
            self.panel.orderFrontRegardless()
        }
    }

    func setClickThrough(_ enabled: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.state.isClickThrough = enabled
            self.panel.ignoresMouseEvents = enabled
            if enabled {
                self.state.isHovering = false
            }
            NotificationCenter.default.post(name: .floatingOverlaysDidChange, object: nil)
        }
    }

    func setFollowsAllSpaces(_ follow: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.followsAllSpaces = follow
            if follow {
                self.panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            } else {
                self.panel.collectionBehavior = [.fullScreenAuxiliary]
            }
            NotificationCenter.default.post(name: .floatingOverlaysDidChange, object: nil)
        }
    }

    func setHidden(_ hidden: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if hidden {
                self.panel.orderOut(nil)
            } else {
                self.panel.orderFrontRegardless()
            }
        }
    }

    func stop() {
        let activeStream = stream
        stream = nil
        if let activeStream = activeStream {
            Task {
                try? await activeStream.stopCapture()
            }
        }
        DispatchQueue.main.async { [weak self] in
            self?.panel.orderOut(nil)
            self?.panel.close()
        }
    }

    // MARK: - SCStreamOutput
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid else { return }

        guard let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let attachments = attachmentsArray.first,
              let statusRawValue = attachments[.status] as? Int,
              let status = SCFrameStatus(rawValue: statusRawValue),
              status == .complete else {
            return
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let surfaceRef = CVPixelBufferGetIOSurface(pixelBuffer) else {
            return
        }
        let surface = surfaceRef.takeUnretainedValue()

        DispatchQueue.main.async { [weak self] in
            self?.videoView.updateFrame(surface: surface)
        }
    }

    // MARK: - SCStreamDelegate
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        print("FloatingOverlaySession stream stopped: \(error.localizedDescription)")
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.panel.orderOut(nil)
            self.panel.close()
            self.onSessionEnded?(self.id)
        }
    }
}

extension Notification.Name {
    static let floatingOverlaysDidChange = Notification.Name("floatingOverlaysDidChange")
}

/// Coordinates all active ScreenCaptureKit floating Picture-in-Picture overlays.
final class FloatingOverlayManager {
    private(set) var sessions: [FloatingOverlaySession] = []
    private(set) var areOverlaysHidden: Bool = false
    private var regionCounter: Int = 0
    var onOverlaysChanged: (() -> Void)?

    private var notificationObserver: NSObjectProtocol?

    init() {
        notificationObserver = NotificationCenter.default.addObserver(
            forName: .floatingOverlaysDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.onOverlaysChanged?()
        }
    }

    deinit {
        if let observer = notificationObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        closeAllOverlays()
    }

    private func ensureScreenCapturePermission() -> Bool {
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            DispatchQueue.main.async {
                let alert = NSAlert()
                alert.messageText = "Screen Recording Permission Required"
                alert.informativeText = "To float a live Picture-in-Picture or cropped region overlay without stealing focus, enable Screen Recording for \(AppConstants.appName) in System Settings > Privacy & Security > Screen Recording, then restart the app."
                alert.alertStyle = .informational
                alert.addButton(withTitle: "OK")
                alert.runModal()
            }
            return false
        }
        return true
    }

    func toggleOverlay(
        for app: NSRunningApplication,
        focusedWindowTitle: String?,
        showSubtleBorder: Bool,
        completion: @escaping (Result<Bool, Error>) -> Void
    ) {
        guard ensureScreenCapturePermission() else {
            completion(.failure(NSError(domain: "FloatingOverlay", code: 1, userInfo: [NSLocalizedDescriptionKey: "Screen Recording permission required"])))
            return
        }

        let pid = app.processIdentifier
        let appName = app.localizedName ?? "Window"

        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let appWindows = content.windows.filter { window in
                    window.owningApplication?.processID == pid &&
                    window.isOnScreen &&
                    window.windowLayer == 0 &&
                    window.frame.width > 50 &&
                    window.frame.height > 50
                }

                let targetWindow: SCWindow?
                if let title = focusedWindowTitle, !title.isEmpty {
                    targetWindow = appWindows.first(where: { $0.title == title }) ?? appWindows.first
                } else {
                    targetWindow = appWindows.first
                }

                guard let scWindow = targetWindow else {
                    await MainActor.run {
                        completion(.failure(NSError(domain: "FloatingOverlay", code: 2, userInfo: [NSLocalizedDescriptionKey: "No capturable window found for \(appName)"])))
                    }
                    return
                }

                let existing = await MainActor.run {
                    self.sessions.first(where: { $0.windowID == scWindow.windowID })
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
                        showSubtleBorder: showSubtleBorder
                    ) { [weak self] endedID in
                        self?.removeSession(id: endedID)
                    }
                }

                try await session.start(with: scWindow)

                await MainActor.run {
                    self.areOverlaysHidden = false
                    for existingSession in self.sessions {
                        existingSession.setHidden(false)
                    }
                    self.sessions.append(session)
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

    func startRegionOverlay(
        region: SelectedScreenRegion,
        showSubtleBorder: Bool,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        guard ensureScreenCapturePermission() else {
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

                // Exclude our own app so the floating overlay never mirrors itself
                let ownBundleID = Bundle.main.bundleIdentifier
                let excludedApps = content.applications.filter { app in
                    if let ownBundleID = ownBundleID, app.bundleIdentifier == ownBundleID {
                        return true
                    }
                    return app.processID == NSRunningApplication.current.processIdentifier
                }

                let session = await MainActor.run { () -> FloatingOverlaySession in
                    self.regionCounter += 1
                    return FloatingOverlaySession(
                        region: region,
                        regionIndex: self.regionCounter,
                        showSubtleBorder: showSubtleBorder
                    ) { [weak self] endedID in
                        self?.removeSession(id: endedID)
                    }
                }

                try await session.startRegion(display: scDisplay, excludingApps: excludedApps, region: region)

                await MainActor.run {
                    self.areOverlaysHidden = false
                    for existingSession in self.sessions {
                        existingSession.setHidden(false)
                    }
                    self.sessions.append(session)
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

    func closeOverlay(id: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        let session = sessions.remove(at: index)
        session.stop()
        if sessions.isEmpty {
            areOverlaysHidden = false
        }
        onOverlaysChanged?()
    }

    func closeOverlays(forPID pid: pid_t) {
        let matching = sessions.filter { !$0.isRegionCapture && $0.ownerPID == pid }
        guard !matching.isEmpty else { return }
        for session in matching {
            session.stop()
        }
        sessions.removeAll { !$0.isRegionCapture && $0.ownerPID == pid }
        if sessions.isEmpty {
            areOverlaysHidden = false
        }
        onOverlaysChanged?()
    }

    func closeAllOverlays() {
        for session in sessions {
            session.stop()
        }
        sessions.removeAll()
        areOverlaysHidden = false
        onOverlaysChanged?()
    }

    private func removeSession(id: UUID) {
        sessions.removeAll { $0.id == id }
        if sessions.isEmpty {
            areOverlaysHidden = false
        }
        onOverlaysChanged?()
    }
}

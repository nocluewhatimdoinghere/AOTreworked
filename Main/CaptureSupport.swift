import Cocoa
import AppKit
import ScreenCaptureKit
import CoreMedia
import CoreVideo
import IOSurface
import QuartzCore

/// Private ApplicationServices SPI used by macOS window managers (e.g. AltTab) to obtain
/// the exact `CGWindowID` for an `AXUIElement` window without guessing.
@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: inout CGWindowID) -> AXError

/// Lightweight metadata describing a macOS window in CoreGraphics (top-left origin) coordinates.
struct CapturedWindowInfo {
    let windowID: CGWindowID
    let ownerPID: pid_t
    let ownerName: String
    let title: String
    /// Window bounds in global CoreGraphics coordinates (origin at top-left of primary display).
    let bounds: CGRect
    let isOnScreen: Bool
}

/// Shared coordinate, Accessibility, and CGWindowList helpers.
enum WindowGeometry {
    /// Height of the primary display (the screen whose Cocoa origin is `(0, 0)`).
    static var primaryScreenHeight: CGFloat {
        if let primary = NSScreen.screens.first(where: { $0.frame.origin == .zero }) {
            return primary.frame.height
        }
        return NSScreen.screens.first?.frame.height ?? 0
    }

    /// Converts a CoreGraphics rect (top-left origin) into Cocoa screen coordinates (bottom-left origin).
    static func cocoaRect(fromCG cgRect: CGRect) -> NSRect {
        let height = primaryScreenHeight
        return NSRect(
            x: cgRect.origin.x,
            y: height - cgRect.origin.y - cgRect.height,
            width: cgRect.width,
            height: cgRect.height
        )
    }

    /// Converts a Cocoa screen rect (bottom-left origin) into CoreGraphics coordinates (top-left origin).
    static func cgRect(fromCocoa cocoaRect: NSRect) -> CGRect {
        let height = primaryScreenHeight
        return CGRect(
            x: cocoaRect.origin.x,
            y: height - cocoaRect.origin.y - cocoaRect.height,
            width: cocoaRect.width,
            height: cocoaRect.height
        )
    }

    /// Looks up live `CGWindowList` metadata for a specific `CGWindowID`.
    static func info(for windowID: CGWindowID) -> CapturedWindowInfo? {
        guard let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowID) as? [[String: Any]],
              let dict = list.first else {
            return nil
        }
        return parseWindowInfo(dict)
    }

    /// Returns whether the given window is currently on-screen (visible on the active Space and not minimized).
    static func isOnScreen(_ windowID: CGWindowID) -> Bool {
        info(for: windowID)?.isOnScreen ?? false
    }

    /// Finds the topmost normal-layer window containing `cgPoint`, excluding our own process.
    static func topmostWindow(containing cgPoint: CGPoint, excludingPID: pid_t) -> CapturedWindowInfo? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        // CGWindowListCopyWindowInfo returns windows in front-to-back z-order.
        for dict in list {
            guard let layer = dict[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let alpha = dict[kCGWindowAlpha as String] as? Double, alpha > 0.05 else { continue }
            guard let info = parseWindowInfo(dict) else { continue }
            if info.ownerPID == excludingPID { continue }
            guard info.bounds.width >= 40, info.bounds.height >= 40 else { continue }
            if info.bounds.contains(cgPoint) {
                return info
            }
        }
        return nil
    }

    /// Resolves the `CGWindowID` for an `AXUIElement` window, using `_AXUIElementGetWindow` with a geometry fallback.
    static func windowID(for axWindow: AXUIElement, pid: pid_t) -> CGWindowID? {
        var wid: CGWindowID = 0
        if _AXUIElementGetWindow(axWindow, &wid) == .success, wid != 0 {
            return wid
        }

        // Fallback: match by frame (±4 pt) and title against CGWindowList for the same PID.
        let targetFrame = axFrame(of: axWindow)
        let targetTitle = axTitle(of: axWindow)
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        var titleFallback: CGWindowID?
        for dict in list {
            guard let layer = dict[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let info = parseWindowInfo(dict), info.ownerPID == pid else { continue }

            if let targetFrame = targetFrame {
                let dx = abs(info.bounds.origin.x - targetFrame.origin.x)
                let dy = abs(info.bounds.origin.y - targetFrame.origin.y)
                let dw = abs(info.bounds.width - targetFrame.width)
                let dh = abs(info.bounds.height - targetFrame.height)
                if dx <= 4 && dy <= 4 && dw <= 4 && dh <= 4 {
                    if let targetTitle = targetTitle, !targetTitle.isEmpty, info.title == targetTitle {
                        return info.windowID
                    }
                    titleFallback = titleFallback ?? info.windowID
                }
            } else if let targetTitle = targetTitle, !targetTitle.isEmpty, info.title == targetTitle {
                titleFallback = titleFallback ?? info.windowID
            }
        }
        return titleFallback
    }

    /// Finds the `AXUIElement` window belonging to `pid` that matches `windowID`.
    static func axWindow(for windowID: CGWindowID, pid: pid_t) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        let axApp = AXUIElementCreateApplication(pid)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement] else {
            return nil
        }
        for window in windows {
            var wid: CGWindowID = 0
            if _AXUIElementGetWindow(window, &wid) == .success, wid == windowID {
                return window
            }
        }
        return nil
    }

    /// Returns the window frame in CoreGraphics (top-left origin) coordinates via Accessibility.
    static func axFrame(of axWindow: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axWindow, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(axWindow, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posValue = posRef,
              let sizeValue = sizeRef else {
            return nil
        }

        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posValue as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size),
              size.width > 0,
              size.height > 0 else {
            return nil
        }
        return CGRect(origin: point, size: size)
    }

    static func axTitle(of axWindow: AXUIElement) -> String? {
        var titleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axWindow, kAXTitleAttribute as CFString, &titleRef) == .success,
           let title = titleRef as? String {
            return title
        }
        return nil
    }

    static func isMinimized(_ axWindow: AXUIElement) -> Bool {
        var minimizedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axWindow, kAXMinimizedAttribute as CFString, &minimizedRef) == .success,
           let minimized = minimizedRef as? Bool {
            return minimized
        }
        return false
    }

    /// Returns the backing scale factor of the screen containing the center of `cgRect`.
    static func backingScale(forCGRect cgRect: CGRect) -> CGFloat {
        let cocoa = cocoaRect(fromCG: cgRect)
        let center = NSPoint(x: cocoa.midX, y: cocoa.midY)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
            return screen.backingScaleFactor
        }
        return NSScreen.main?.backingScaleFactor ?? 2.0
    }

    private static func parseWindowInfo(_ dict: [String: Any]) -> CapturedWindowInfo? {
        guard let widNumber = dict[kCGWindowNumber as String] as? NSNumber,
              let pidNumber = dict[kCGWindowOwnerPID as String] as? NSNumber,
              let boundsDict = dict[kCGWindowBounds as String] as? [String: Any],
              let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
            return nil
        }
        let ownerName = (dict[kCGWindowOwnerName as String] as? String) ?? "App"
        let title = (dict[kCGWindowName as String] as? String) ?? ""
        let isOnScreen = (dict[kCGWindowIsOnscreen as String] as? Bool) ?? false

        return CapturedWindowInfo(
            windowID: widNumber.uint32Value,
            ownerPID: pidNumber.int32Value,
            ownerName: ownerName,
            title: title,
            bounds: bounds,
            isOnScreen: isOnScreen
        )
    }
}

/// Forwards scroll wheel / trackpad scroll gestures from an overlay or mirror to the underlying app.
enum ScrollForwarder {
    static func forward(
        _ event: NSEvent,
        toPID pid: pid_t,
        windowID: CGWindowID?,
        at cgPoint: CGPoint,
        deltaScale: CGFloat = 1.0
    ) {
        guard pid > 0 else { return }

        let isPrecise = event.hasPreciseScrollingDeltas
        let units: CGScrollEventUnit = isPrecise ? .pixel : .line
        let clampedScale = max(0.25, min(deltaScale, 6.0))

        let rawDY = isPrecise ? event.scrollingDeltaY * clampedScale : event.scrollingDeltaY
        let rawDX = isPrecise ? event.scrollingDeltaX * clampedScale : event.scrollingDeltaX
        let dy = Int32(rawDY.rounded())
        let dx = Int32(rawDX.rounded())
        guard dy != 0 || dx != 0 else { return }

        guard let scrollEvent = CGEvent(
            scrollWheelEvent2Source: nil,
            units: units,
            wheelCount: 2,
            wheel1: dy,
            wheel2: dx,
            wheel3: 0
        ) else {
            return
        }

        scrollEvent.location = cgPoint
        if isPrecise {
            scrollEvent.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        }
        if let wid = windowID {
            // Undocumented CGEvent window-target fields that help background scroll routing.
            if let field91 = CGEventField(rawValue: 91) {
                scrollEvent.setIntegerValueField(field91, value: Int64(wid))
            }
            if let field92 = CGEventField(rawValue: 92) {
                scrollEvent.setIntegerValueField(field92, value: Int64(wid))
            }
        }

        scrollEvent.postToPid(pid)
    }
}

/// Reliably brings a target application window to the front and focuses it.
enum WindowFocus {
    static func focus(pid: pid_t, axWindow: AXUIElement?) {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }

        if let axWindow = axWindow, AXIsProcessTrusted() {
            if WindowGeometry.isMinimized(axWindow) {
                AXUIElementSetAttributeValue(axWindow, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            AXUIElementSetAttributeValue(axWindow, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(axWindow, kAXRaiseAction as CFString)

            let axApp = AXUIElementCreateApplication(pid)
            AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }

        app.activate(options: [.activateIgnoringOtherApps])

        if let axWindow = axWindow, AXIsProcessTrusted() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                AXUIElementSetAttributeValue(axWindow, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(axWindow, kAXRaiseAction as CFString)
            }
        }
    }
}

/// Centralized permission checks and clear user-facing alerts.
enum ScreenCapturePermission {
    static func ensure(showAlertIfDenied: Bool = true) -> Bool {
        if CGPreflightScreenCaptureAccess() {
            return true
        }
        CGRequestScreenCaptureAccess()
        if showAlertIfDenied {
            PermissionAlerts.showScreenRecordingAlert()
        }
        return false
    }
}

enum PermissionAlerts {
    static func showAccessibilityAlert() {
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Accessibility Permission Required"
            alert.informativeText = """
            \(AppConstants.appName) needs Accessibility access to detect and pin windows.

            Open System Settings → Privacy & Security → Accessibility and enable \(AppConstants.appName).

            Tip: If you just updated the app, remove the old entry with the minus (−) button, add the new app again, and restart \(AppConstants.appName).
            """
            alert.alertStyle = .informational
            alert.addButton(withTitle: "Open Accessibility Settings")
            alert.addButton(withTitle: "OK")
            if alert.runModal() == .alertFirstButtonReturn {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    static func showScreenRecordingAlert() {
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Screen Recording Permission Required"
            alert.informativeText = """
            \(AppConstants.appName) uses macOS ScreenCaptureKit to keep pinned windows and floating Picture-in-Picture overlays live on top of other apps.

            Open System Settings → Privacy & Security → Screen & System Audio Recording, enable \(AppConstants.appName), and restart the app.

            Tip: If you just updated the app, remove the old entry with the minus (−) button, add the new app again, and restart \(AppConstants.appName).
            """
            alert.alertStyle = .informational
            alert.addButton(withTitle: "Open Screen Recording Settings")
            alert.addButton(withTitle: "OK")
            if alert.runModal() == .alertFirstButtonReturn {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }
}

/// Reusable ScreenCaptureKit stream wrapper that delivers zero-copy `IOSurfaceRef` frames on the main thread.
final class WindowCaptureStream: NSObject, SCStreamOutput, SCStreamDelegate {
    private let filter: SCContentFilter
    private var config: SCStreamConfiguration
    private var stream: SCStream?
    private let sampleQueue = DispatchQueue(label: "com.alwaysontop.reworked.capture.stream", qos: .userInteractive)
    private var isStopped = false

    var onFrame: ((IOSurfaceRef) -> Void)?
    var onStop: ((Error?) -> Void)?

    init(filter: SCContentFilter, configuration: SCStreamConfiguration) {
        self.filter = filter
        self.config = configuration
        super.init()
    }

    static func configuredFrameRate() -> Int32 {
        let stored = UserDefaults.standard.integer(forKey: AppConstants.overlayFrameRateKey)
        if stored == 15 || stored == 30 || stored == 60 {
            return Int32(stored)
        }
        return Int32(AppConstants.defaultOverlayFrameRateValue)
    }

    static func configuredShowsCursor() -> Bool {
        UserDefaults.standard.bool(forKey: AppConstants.overlayShowsCursorKey)
    }

    static func pixelSize(for filter: SCContentFilter, pointSize: CGSize, fallbackScale: CGFloat) -> CGSize {
        let scale: CGFloat
        if #available(macOS 14.0, *) {
            scale = max(CGFloat(filter.pointPixelScale), 1.0)
        } else {
            scale = max(fallbackScale, 1.0)
        }
        let width = max(Int((pointSize.width * scale).rounded()), 64)
        let height = max(Int((pointSize.height * scale).rounded()), 64)
        return CGSize(width: width, height: height)
    }

    static func makeConfiguration(
        pixelSize: CGSize,
        sourceRect: CGRect? = nil,
        showsCursor: Bool
    ) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = max(Int(pixelSize.width), 64)
        config.height = max(Int(pixelSize.height), 64)
        if let sourceRect = sourceRect {
            config.sourceRect = sourceRect
        }
        config.minimumFrameInterval = CMTime(value: 1, timescale: configuredFrameRate())
        config.showsCursor = showsCursor
        config.scalesToFit = true
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.queueDepth = 5
        if #available(macOS 14.0, *) {
            config.ignoreShadowsSingleWindow = true
        }
        return config
    }

    func start() async throws {
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        self.stream = stream
        try await stream.startCapture()
    }

    func updatePixelSize(_ pixelSize: CGSize) {
        let newWidth = max(Int(pixelSize.width), 64)
        let newHeight = max(Int(pixelSize.height), 64)
        guard newWidth != config.width || newHeight != config.height else { return }
        config.width = newWidth
        config.height = newHeight
        guard let activeStream = stream, !isStopped else { return }
        let updatedConfig = config
        Task {
            try? await activeStream.updateConfiguration(updatedConfig)
        }
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        let activeStream = stream
        stream = nil
        onFrame = nil
        onStop = nil
        if let activeStream = activeStream {
            Task {
                try? await activeStream.stopCapture()
            }
        }
    }

    // MARK: - SCStreamOutput
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid, !isStopped else { return }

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
            guard let self = self, !self.isStopped else { return }
            self.onFrame?(surface)
        }
    }

    // MARK: - SCStreamDelegate
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isStopped else { return }
            self.isStopped = true
            let callback = self.onStop
            self.onStop = nil
            self.onFrame = nil
            callback?(error)
        }
    }
}

/// AppKit view that renders live `IOSurface` frames with optional normalized top-left cropping,
/// drag/click/double-click support, and aspect-aware scroll event mapping.
final class LiveVideoView: NSView {
    private let videoLayer = CALayer()

    /// Normalized crop rectangle in top-left unit coordinates `[0, 1] x [0, 1]`.
    var cropRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1) {
        didSet { layoutVideoLayer() }
    }

    /// Logical aspect size of the visible (cropped) content in points.
    var contentAspectSize: CGSize = CGSize(width: 16, height: 9) {
        didSet { layoutVideoLayer() }
    }

    /// When true, fits the visible content preserving aspect ratio; when false, fills bounds 1:1.
    var preservesAspectRatio: Bool = true {
        didSet { layoutVideoLayer() }
    }

    var cornerRadius: CGFloat = 0 {
        didSet { layer?.cornerRadius = cornerRadius }
    }

    var onMouseDown: ((NSEvent) -> Void)?
    var onDoubleClick: ((NSEvent) -> Void)?
    /// Called with `(event, normalizedTopLeftPointInVisibleContent, displayedContentSizeInPoints)`.
    var onScroll: ((NSEvent, CGPoint, CGSize) -> Void)?

    init(frame frameRect: NSRect, preservesAspectRatio: Bool = true, cornerRadius: CGFloat = 0) {
        self.preservesAspectRatio = preservesAspectRatio
        self.cornerRadius = cornerRadius
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = cornerRadius
        layer?.backgroundColor = NSColor.black.withAlphaComponent(preservesAspectRatio ? 0.85 : 0.0).cgColor

        videoLayer.contentsGravity = .resize
        layer?.addSublayer(videoLayer)
        layoutVideoLayer()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        layoutVideoLayer()
    }

    func updateFrame(surface: IOSurfaceRef) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer.contents = surface
        CATransaction.commit()
    }

    /// Computes the displayed rectangle of the visible content inside `bounds` (Cocoa bottom-left coords).
    private func displayedContentRect() -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return .zero }
        guard preservesAspectRatio, contentAspectSize.width > 0, contentAspectSize.height > 0 else {
            return bounds
        }

        let targetAspect = contentAspectSize.width / contentAspectSize.height
        let viewAspect = bounds.width / bounds.height
        if viewAspect > targetAspect {
            let width = bounds.height * targetAspect
            return CGRect(x: (bounds.width - width) / 2.0, y: 0, width: width, height: bounds.height)
        } else {
            let height = bounds.width / targetAspect
            return CGRect(x: 0, y: (bounds.height - height) / 2.0, width: bounds.width, height: height)
        }
    }

    private func layoutVideoLayer() {
        let dest = displayedContentRect()
        guard dest.width > 0, dest.height > 0 else { return }

        let cropW = max(cropRect.width, 0.001)
        let cropH = max(cropRect.height, 0.001)

        // Position the full-window layer so that only the normalized top-left `cropRect` lands in `dest`.
        let fullWidth = dest.width / cropW
        let fullHeight = dest.height / cropH
        let originX = dest.minX - cropRect.minX * fullWidth
        let bottomMargin = max(0, 1.0 - (cropRect.minY + cropRect.height))
        let originY = dest.minY - bottomMargin * fullHeight

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer.frame = CGRect(x: originX, y: originY, width: fullWidth, height: fullHeight)
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let onDoubleClick = onDoubleClick {
            onDoubleClick(event)
            return
        }
        if let onMouseDown = onMouseDown {
            onMouseDown(event)
        } else {
            window?.performDrag(with: event)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard let onScroll = onScroll else {
            super.scrollWheel(with: event)
            return
        }
        let local = convert(event.locationInWindow, from: nil)
        let dest = displayedContentRect()
        guard dest.width > 0, dest.height > 0 else { return }

        let nx = min(max((local.x - dest.minX) / dest.width, 0.0), 1.0)
        // Convert Cocoa bottom-left y into top-left normalized y.
        let ny = min(max(1.0 - ((local.y - dest.minY) / dest.height), 0.0), 1.0)
        onScroll(event, CGPoint(x: nx, y: ny), dest.size)
    }
}

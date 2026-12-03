import Cocoa
import AppKit
import SwiftUI
import KeyboardShortcuts
import ServiceManagement
import ScreenCaptureKit

/// Represents an individual pinned application window backed by a live floating mirror.
final class PinnedWindow {
    let id = UUID()
    let pid: pid_t
    let windowID: CGWindowID
    let bundleIdentifier: String?
    let appName: String
    var windowTitle: String
    let axWindow: AXUIElement
    let mirror: PinnedWindowMirror
    var borderOverlay: PinBorderOverlay?
    var followsAllSpaces: Bool
    var opacity: Double

    init(
        pid: pid_t,
        windowID: CGWindowID,
        bundleIdentifier: String?,
        appName: String,
        windowTitle: String,
        axWindow: AXUIElement,
        mirror: PinnedWindowMirror,
        borderOverlay: PinBorderOverlay?,
        followsAllSpaces: Bool,
        opacity: Double
    ) {
        self.pid = pid
        self.windowID = windowID
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.windowTitle = windowTitle
        self.axWindow = axWindow
        self.mirror = mirror
        self.borderOverlay = borderOverlay
        self.followsAllSpaces = followsAllSpaces
        self.opacity = opacity
    }

    var displayName: String {
        if windowTitle.isEmpty || windowTitle == appName {
            return appName
        }
        return "\(appName) — \(windowTitle)"
    }
}

class WindowManager: NSObject, NSMenuDelegate {
    var runningApps: [NSRunningApplication] = []
    var selectedAppName: String?
    var statusText: String = "Ready — press shortcut to pin active window"

    private var selectedApp: NSRunningApplication?
    private var pinnedWindows: [PinnedWindow] = []
    private var pendingPinWindowIDs: Set<CGWindowID> = []
    private let floatingOverlayManager = FloatingOverlayManager()
    private let regionSelector = RegionSelectorController()

    private var statusItem: NSStatusItem?
    private var maintenanceTimer: Timer?
    private var settingsWindow: NSWindow?
    private var appSelectionWindow: NSWindow?
    private var unpinNotificationWindow: NSWindow?
    private var pinNotificationWindow: NSWindow?

    private let maintenanceInterval: TimeInterval = 0.2
    private let defaults = UserDefaults.standard
    private let themeManager = ThemeManager.shared
    private var workspaceObservers: [NSObjectProtocol] = []
    private var defaultsObserver: NSObjectProtocol?
    private var isMenuOpen: Bool = false
    private var lastDefaultPinnedOpacity: Double = AppConstants.defaultPinnedOpacityValue

    private var showPinBorder: Bool {
        defaults.bool(forKey: AppConstants.showPinBorderKey)
    }

    private var hideMenuBarIcon: Bool {
        defaults.bool(forKey: AppConstants.hideMenuBarIconKey)
    }

    private var showPinNotifications: Bool {
        defaults.bool(forKey: AppConstants.showPinNotificationsKey)
    }

    private var showPinnedNameInMenuBar: Bool {
        defaults.bool(forKey: AppConstants.showPinnedNameInMenuBarKey)
    }

    private var defaultPinnedOpacity: Double {
        let stored = defaults.double(forKey: AppConstants.defaultPinnedOpacityKey)
        if stored >= AppConstants.minWindowOpacityValue && stored <= 1.0 {
            return stored
        }
        return AppConstants.defaultPinnedOpacityValue
    }

    private var defaultFollowsAllSpaces: Bool {
        defaults.object(forKey: AppConstants.overlayFollowsAllSpacesKey) as? Bool ?? true
    }

    private var hasActivePinsOrOverlays: Bool {
        !pinnedWindows.isEmpty || !floatingOverlayManager.sessions.isEmpty
    }

    override init() {
        super.init()
        AppConstants.registerDefaults(in: defaults)
        lastDefaultPinnedOpacity = defaultPinnedOpacity

        floatingOverlayManager.onOverlaysChanged = { [weak self] in
            self?.updateStatusBarItem()
            self?.updateMenuItems()
        }

        setupStatusBarItem()
        setupWorkspaceObservers()
        setupDefaultsObserver()
        updateRunningApps()
        setupKeyboardShortcuts()
        restoreLastPinnedApp()
        print("WindowManager initialized")
    }

    // MARK: - Persistence
    private func restoreLastPinnedApp() {
        guard defaults.bool(forKey: AppConstants.isAppPersistenceEnabledKey),
              let bundleID = defaults.string(forKey: AppConstants.lastPinnedAppBundleIDKey) else {
            return
        }

        if let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID }),
           app.activationPolicy == .regular,
           app.bundleIdentifier != NSRunningApplication.current.bundleIdentifier {
            selectedApp = app
            selectedAppName = app.localizedName
            if AXIsProcessTrusted() && CGPreflightScreenCaptureAccess() {
                let axApp = AXUIElementCreateApplication(app.processIdentifier)
                if let window = getAccessibleWindow(from: axApp) {
                    pinWindow(window, of: app, showHUD: false)
                } else {
                    statusText = "Cannot access window of persisted app"
                }
            } else {
                statusText = "Accessibility & Screen Recording permissions required"
            }
        } else {
            defaults.removeObject(forKey: AppConstants.lastPinnedAppBundleIDKey)
        }

        updateStatusBarItem()
        updateMenuItems()
    }

    private func syncPersistedBundleID() {
        if let lastPinned = pinnedWindows.last, let bundleID = lastPinned.bundleIdentifier {
            defaults.set(bundleID, forKey: AppConstants.lastPinnedAppBundleIDKey)
        } else {
            defaults.removeObject(forKey: AppConstants.lastPinnedAppBundleIDKey)
        }
    }

    // MARK: - Keyboard Shortcuts
    private func setupKeyboardShortcuts() {
        // 1. Direct toggle pin/unpin for the currently active/focused window
        KeyboardShortcuts.onKeyUp(for: .togglePinActiveWindow) { [weak self] in
            self?.togglePinForActiveWindow()
        }

        // 2. Toggle true floating Picture-in-Picture overlay for the currently active window
        KeyboardShortcuts.onKeyUp(for: .toggleFloatingOverlay) { [weak self] in
            self?.toggleFloatingOverlayForActiveWindow()
        }

        // 3. Crosshair region-crop floating overlay (Cmd+Shift+4 style)
        KeyboardShortcuts.onKeyUp(for: .toggleRegionOverlay) { [weak self] in
            self?.startRegionOverlaySelection()
        }

        // 4. Quick Peek: hide/show all active floating overlays at once
        KeyboardShortcuts.onKeyUp(for: .toggleOverlayVisibility) { [weak self] in
            self?.toggleOverlayVisibility()
        }

        // 5. Open or close the searchable app picker popup
        KeyboardShortcuts.onKeyUp(for: .openAppPicker) { [weak self] in
            guard let self = self else { return }
            if self.appSelectionWindow != nil {
                self.appSelectionWindow?.close()
                self.appSelectionWindow = nil
            } else {
                self.updateRunningApps()
                self.showAppSelectionPopup()
            }
        }

        // 6. Unpin all pinned windows and close all floating overlays
        KeyboardShortcuts.onKeyUp(for: .unpinAllWindows) { [weak self] in
            self?.unpinAll(showHUD: true)
        }

        // 7. Open Settings (especially useful when the menu bar icon is hidden)
        KeyboardShortcuts.onKeyUp(for: .openSettings) { [weak self] in
            self?.openSettingsWindow()
        }

        print("Keyboard shortcut listeners configured")
    }

    // MARK: - Cropped Window / Screen Region Overlay & Quick Peek
    func startRegionOverlaySelection() {
        if regionSelector.isSelecting {
            regionSelector.cancel()
            return
        }

        guard ScreenCapturePermission.ensure() else {
            statusText = "Screen Recording permission required"
            updateMenuItems()
            return
        }

        let ownBundleID = NSRunningApplication.current.bundleIdentifier
        let previousApp: NSRunningApplication?
        if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier != ownBundleID {
            previousApp = front
        } else {
            previousApp = nil
        }

        regionSelector.beginSelection { [weak self] region in
            guard let self = self else { return }

            // Restore focus to whichever app was active before the crosshair overlay appeared
            if let previousApp = previousApp, !previousApp.isTerminated {
                previousApp.activate(options: [])
            }

            guard let region = region else { return }

            let selectedCG = WindowGeometry.cgRect(fromCocoa: region.cocoaScreenRect)
            let centerCG = CGPoint(x: selectedCG.midX, y: selectedCG.midY)
            let ownPID = NSRunningApplication.current.processIdentifier

            if let targetWindow = WindowGeometry.topmostWindow(containing: centerCG, excludingPID: ownPID) {
                let intersection = selectedCG.intersection(targetWindow.bounds)
                if !intersection.isNull && intersection.width >= 20 && intersection.height >= 20 {
                    let regionInWindow = CGRect(
                        x: intersection.minX - targetWindow.bounds.minX,
                        y: intersection.minY - targetWindow.bounds.minY,
                        width: intersection.width,
                        height: intersection.height
                    )
                    let initialCocoa = WindowGeometry.cocoaRect(fromCG: intersection)

                    self.floatingOverlayManager.startWindowRegionOverlay(
                        window: targetWindow,
                        regionInWindowCG: regionInWindow,
                        initialCocoaFrame: initialCocoa
                    ) { [weak self] result in
                        guard let self = self else { return }
                        switch result {
                        case .success:
                            self.statusText = "Floating region of \(targetWindow.ownerName) (\(Int(regionInWindow.width))×\(Int(regionInWindow.height)))"
                            self.showPinNotification()
                        case .failure(let error):
                            self.statusText = "Region overlay: \(error.localizedDescription)"
                        }
                        self.updateStatusBarItem()
                        self.updateMenuItems()
                    }
                    return
                }
            }

            // Fallback when the selected area is not over a specific app window
            self.floatingOverlayManager.startDisplayRegionOverlay(region: region) { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .success:
                    self.statusText = "Floating screen region (\(Int(region.sourceRect.width))×\(Int(region.sourceRect.height)))"
                    self.showPinNotification()
                case .failure(let error):
                    self.statusText = "Region overlay: \(error.localizedDescription)"
                }
                self.updateStatusBarItem()
                self.updateMenuItems()
            }
        }
    }

    func toggleOverlayVisibility() {
        guard !floatingOverlayManager.sessions.isEmpty else {
            statusText = "No floating overlays to hide or show"
            updateMenuItems()
            return
        }
        let nowHidden = floatingOverlayManager.toggleAllOverlaysVisibility()
        statusText = nowHidden ? "Floating overlays hidden" : "Floating overlays shown"
        updateStatusBarItem()
        updateMenuItems()
    }

    // MARK: - Active Window Direct Pin / Unpin
    func togglePinForActiveWindow() {
        guard AXIsProcessTrusted() else {
            statusText = "Accessibility permissions required"
            updateMenuItems()
            PermissionAlerts.showAccessibilityAlert()
            return
        }

        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              frontApp.bundleIdentifier != NSRunningApplication.current.bundleIdentifier else {
            statusText = "Focus another app window to pin it"
            updateMenuItems()
            return
        }

        let axApp = AXUIElementCreateApplication(frontApp.processIdentifier)
        guard let focusedWindow = getAccessibleWindow(from: axApp) else {
            statusText = "Cannot access active window of \(frontApp.localizedName ?? "App")"
            updateMenuItems()
            return
        }

        selectedApp = frontApp
        selectedAppName = frontApp.localizedName

        if let existing = findExistingPin(for: focusedWindow, pid: frontApp.processIdentifier) {
            unpinWindow(id: existing.id, showHUD: true)
        } else {
            pinWindow(focusedWindow, of: frontApp, showHUD: true)
        }
    }

    // MARK: - Floating Live-Overlay (Picture-in-Picture)
    func toggleFloatingOverlayForActiveWindow() {
        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              frontApp.bundleIdentifier != NSRunningApplication.current.bundleIdentifier else {
            statusText = "Focus another app window to float overlay"
            updateMenuItems()
            return
        }

        var focusedWindowID: CGWindowID?
        var focusedTitle: String?
        if AXIsProcessTrusted() {
            let axApp = AXUIElementCreateApplication(frontApp.processIdentifier)
            if let window = getAccessibleWindow(from: axApp) {
                focusedWindowID = WindowGeometry.windowID(for: window, pid: frontApp.processIdentifier)
                focusedTitle = WindowGeometry.axTitle(of: window)
            }
        }

        floatingOverlayManager.toggleWindowOverlay(
            for: frontApp,
            windowID: focusedWindowID,
            focusedWindowTitle: focusedTitle
        ) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let created):
                self.statusText = created
                    ? "Floating overlay: \(frontApp.localizedName ?? "Window")"
                    : "Closed floating overlay"
                if created {
                    self.showPinNotification()
                } else {
                    self.showUnpinNotification()
                }
            case .failure(let error):
                self.statusText = "Overlay: \(error.localizedDescription)"
            }
            self.updateStatusBarItem()
            self.updateMenuItems()
        }
    }

    // MARK: - Multi-Window Pinning Core (Live Floating Mirror)
    private func findExistingPin(for axWindow: AXUIElement, pid: pid_t) -> PinnedWindow? {
        if let wid = WindowGeometry.windowID(for: axWindow, pid: pid),
           let byID = pinnedWindows.first(where: { $0.windowID == wid }) {
            return byID
        }
        return pinnedWindows.first(where: { $0.pid == pid && CFEqual($0.axWindow, axWindow) })
    }

    private func pinWindow(_ axWindow: AXUIElement, of app: NSRunningApplication, showHUD: Bool) {
        guard AXIsProcessTrusted() else {
            statusText = "Accessibility permissions required"
            updateMenuItems()
            PermissionAlerts.showAccessibilityAlert()
            return
        }

        guard ScreenCapturePermission.ensure() else {
            statusText = "Screen Recording permission required"
            updateMenuItems()
            return
        }

        let pid = app.processIdentifier
        if findExistingPin(for: axWindow, pid: pid) != nil {
            return
        }

        guard let cgFrame = WindowGeometry.axFrame(of: axWindow),
              let windowID = WindowGeometry.windowID(for: axWindow, pid: pid) else {
            statusText = "Cannot inspect window of \(app.localizedName ?? "App")"
            updateMenuItems()
            return
        }

        guard !pendingPinWindowIDs.contains(windowID) else { return }
        pendingPinWindowIDs.insert(windowID)

        let appName = app.localizedName ?? "App"
        let bundleID = app.bundleIdentifier
        let title = WindowGeometry.axTitle(of: axWindow) ?? ""

        Task { [weak self] in
            guard let self = self else { return }
            var createdMirror: PinnedWindowMirror?

            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                guard let scWindow = content.windows.first(where: { $0.windowID == windowID })
                        ?? content.windows.first(where: {
                            $0.owningApplication?.processID == pid &&
                            $0.windowLayer == 0 &&
                            abs($0.frame.width - cgFrame.width) <= 8 &&
                            abs($0.frame.height - cgFrame.height) <= 8
                        }) else {
                    await MainActor.run {
                        self.pendingPinWindowIDs.remove(windowID)
                        self.statusText = "Could not capture window of \(appName)"
                        self.updateMenuItems()
                    }
                    return
                }

                let (mirror, stream, initialFollowsSpaces, initialOpacity) = await MainActor.run { () -> (PinnedWindowMirror, WindowCaptureStream, Bool, Double) in
                    let followSpaces = self.defaultFollowsAllSpaces
                    let opacity = self.defaultPinnedOpacity
                    let m = PinnedWindowMirror(
                        windowID: windowID,
                        pid: pid,
                        cgFrame: cgFrame,
                        followsAllSpaces: followSpaces,
                        opacity: opacity
                    )
                    let s = m.prepareCapture(scWindow: scWindow)
                    return (m, s, followSpaces, opacity)
                }
                createdMirror = mirror

                try await stream.start()

                await MainActor.run {
                    self.pendingPinWindowIDs.remove(windowID)

                    if self.pinnedWindows.contains(where: { $0.windowID == windowID }) {
                        mirror.stop()
                        return
                    }

                    var borderOverlay: PinBorderOverlay?
                    if self.showPinBorder {
                        let overlay = PinBorderOverlay(
                            frame: WindowGeometry.cocoaRect(fromCG: cgFrame),
                            followsAllSpaces: initialFollowsSpaces
                        )
                        borderOverlay = overlay
                    }

                    let pinned = PinnedWindow(
                        pid: pid,
                        windowID: windowID,
                        bundleIdentifier: bundleID,
                        appName: appName,
                        windowTitle: title,
                        axWindow: axWindow,
                        mirror: mirror,
                        borderOverlay: borderOverlay,
                        followsAllSpaces: initialFollowsSpaces,
                        opacity: initialOpacity
                    )

                    mirror.onClick = { [weak self, weak pinned] in
                        guard let self = self, let pinned = pinned else { return }
                        pinned.mirror.hide()
                        WindowFocus.focus(pid: pinned.pid, axWindow: pinned.axWindow)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                            self?.maintainPinnedWindows()
                        }
                    }

                    mirror.onCaptureEnded = { [weak self, id = pinned.id] in
                        self?.unpinWindow(id: id, showHUD: false)
                    }

                    self.pinnedWindows.append(pinned)
                    _ = self.updatePresentation(for: pinned)
                    self.startMaintenanceTimerIfNeeded()
                    self.syncPersistedBundleID()

                    self.statusText = self.pinnedWindows.count == 1
                        ? "Pinned: \(pinned.displayName)"
                        : "\(self.pinnedWindows.count) windows pinned"

                    if showHUD {
                        self.showPinNotification()
                    }
                    self.updateStatusBarItem()
                    self.updateMenuItems()
                }
            } catch {
                await MainActor.run {
                    self.pendingPinWindowIDs.remove(windowID)
                    createdMirror?.stop()
                    self.statusText = "Pin failed: \(error.localizedDescription)"
                    self.updateStatusBarItem()
                    self.updateMenuItems()
                }
            }
        }
    }

    private func unpinWindow(id: UUID, showHUD: Bool) {
        guard let index = pinnedWindows.firstIndex(where: { $0.id == id }) else { return }
        let removed = pinnedWindows.remove(at: index)
        removed.mirror.stop()
        removed.borderOverlay?.close()
        removed.borderOverlay = nil

        if pinnedWindows.isEmpty {
            stopMaintenanceTimer()
        }

        syncPersistedBundleID()
        statusText = pinnedWindows.isEmpty
            ? "Unpinned: \(removed.appName)"
            : "\(pinnedWindows.count) window\(pinnedWindows.count == 1 ? "" : "s") pinned"

        if showHUD {
            showUnpinNotification()
        }

        updateStatusBarItem()
        updateMenuItems()
    }

    func unpinAll(showHUD: Bool = true) {
        let hadAny = hasActivePinsOrOverlays
        for pinned in pinnedWindows {
            pinned.mirror.stop()
            pinned.borderOverlay?.close()
            pinned.borderOverlay = nil
        }
        pinnedWindows.removeAll()
        pendingPinWindowIDs.removeAll()
        stopMaintenanceTimer()
        floatingOverlayManager.closeAllOverlays()
        syncPersistedBundleID()

        statusText = "All windows unpinned"
        if hadAny && showHUD {
            showUnpinNotification()
        }
        updateStatusBarItem()
        updateMenuItems()
    }

    // MARK: - Mirror & Border Synchronization
    private func startMaintenanceTimerIfNeeded() {
        guard maintenanceTimer == nil else { return }
        maintenanceTimer = Timer.scheduledTimer(withTimeInterval: maintenanceInterval, repeats: true) { [weak self] _ in
            self?.maintainPinnedWindows()
        }
    }

    private func stopMaintenanceTimer() {
        maintenanceTimer?.invalidate()
        maintenanceTimer = nil
    }

    private func maintainPinnedWindows() {
        guard !pinnedWindows.isEmpty else {
            stopMaintenanceTimer()
            return
        }

        var closedIDs: [UUID] = []
        for pinned in pinnedWindows {
            if !updatePresentation(for: pinned) {
                closedIDs.append(pinned.id)
            }
        }

        if !closedIDs.isEmpty {
            for id in closedIDs {
                unpinWindow(id: id, showHUD: false)
            }
        }
    }

    /// Synchronizes a single pinned window's mirror position, visibility, and subtle border.
    /// Returns `false` if the underlying window no longer exists.
    private func updatePresentation(for pinned: PinnedWindow) -> Bool {
        let windowInfo = WindowGeometry.info(for: pinned.windowID)
        guard let cgFrame = WindowGeometry.axFrame(of: pinned.axWindow) ?? windowInfo?.bounds else {
            return false
        }

        if let currentTitle = WindowGeometry.axTitle(of: pinned.axWindow), !currentTitle.isEmpty {
            pinned.windowTitle = currentTitle
        }

        let minimized = WindowGeometry.isMinimized(pinned.axWindow)
        let onScreen = windowInfo?.isOnScreen ?? false
        let cocoaFrame = WindowGeometry.cocoaRect(fromCG: cgFrame)
        let bordersEnabled = showPinBorder

        pinned.mirror.update(cgFrame: cgFrame)

        if minimized {
            pinned.mirror.hide()
            pinned.borderOverlay?.hide()
            return true
        }

        // If the real window is on another Space, keep showing the floating mirror when `followsAllSpaces` is enabled.
        if !onScreen && !pinned.followsAllSpaces {
            pinned.mirror.hide()
            pinned.borderOverlay?.hide()
            return true
        }

        let isFocusedOnCurrentSpace = onScreen && isPinnedWindowFocused(pinned)
        if isFocusedOnCurrentSpace && !isMenuOpen {
            // The user is actively using this window on the current Space — hide the mirror so they interact directly with the real window.
            pinned.mirror.hide()
        } else {
            // Another app/window is in front, or we are on another Space — show the live floating mirror on top of everything.
            pinned.mirror.show()
        }

        if bordersEnabled {
            if let overlay = pinned.borderOverlay {
                overlay.updateFrame(cocoaFrame)
            } else {
                let overlay = PinBorderOverlay(frame: cocoaFrame, followsAllSpaces: pinned.followsAllSpaces)
                overlay.show()
                pinned.borderOverlay = overlay
            }
        } else {
            pinned.borderOverlay?.hide()
        }

        return true
    }

    private func isPinnedWindowFocused(_ pinned: PinnedWindow) -> Bool {
        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              frontApp.processIdentifier == pinned.pid else {
            return false
        }

        let axApp = AXUIElementCreateApplication(pinned.pid)
        guard let focusedWindow = getAccessibleWindow(from: axApp) else {
            return true
        }

        if CFEqual(focusedWindow, pinned.axWindow) {
            return true
        }
        if let focusedWID = WindowGeometry.windowID(for: focusedWindow, pid: pinned.pid) {
            return focusedWID == pinned.windowID
        }
        return false
    }

    private func setPinnedWindowOpacity(id: UUID, opacity: Double) {
        guard let pinned = pinnedWindows.first(where: { $0.id == id }) else { return }
        let clamped = max(AppConstants.minWindowOpacityValue, min(opacity, 1.0))
        pinned.opacity = clamped
        pinned.mirror.setOpacity(clamped)
        if isMenuOpen && !WindowGeometry.isMinimized(pinned.axWindow) {
            pinned.mirror.show()
        }
    }

    private func resetPinnedWindowOpacity(id: UUID) {
        let targetOpacity = defaultPinnedOpacity
        setPinnedWindowOpacity(id: id, opacity: targetOpacity)
        updateMenuItems()
    }

    private func togglePinnedWindowSpaces(id: UUID) {
        guard let pinned = pinnedWindows.first(where: { $0.id == id }) else { return }
        pinned.followsAllSpaces.toggle()
        pinned.mirror.setFollowsAllSpaces(pinned.followsAllSpaces)
        pinned.borderOverlay?.setFollowsAllSpaces(pinned.followsAllSpaces)
        _ = updatePresentation(for: pinned)
        updateMenuItems()
    }

    private func refreshBorderVisibility() {
        let enabled = showPinBorder
        for pinned in pinnedWindows {
            if enabled {
                let windowInfo = WindowGeometry.info(for: pinned.windowID)
                let onScreen = windowInfo?.isOnScreen ?? false
                if let cgFrame = WindowGeometry.axFrame(of: pinned.axWindow) ?? windowInfo?.bounds,
                   !WindowGeometry.isMinimized(pinned.axWindow),
                   (onScreen || pinned.followsAllSpaces) {
                    let cocoaFrame = WindowGeometry.cocoaRect(fromCG: cgFrame)
                    if let overlay = pinned.borderOverlay {
                        overlay.updateFrame(cocoaFrame)
                        overlay.refreshStyle()
                    } else {
                        let overlay = PinBorderOverlay(frame: cocoaFrame, followsAllSpaces: pinned.followsAllSpaces)
                        overlay.show()
                        pinned.borderOverlay = overlay
                    }
                }
            } else {
                pinned.borderOverlay?.close()
                pinned.borderOverlay = nil
            }
        }
    }

    // MARK: - App Selection Popup
    private func showAppSelectionPopup() {
        if let window = appSelectionWindow {
            window.close()
            appSelectionWindow = nil
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 340),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.center()
        window.title = "\(AppConstants.appName) — Select App"
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear

        let contentView = AppSelectionView(
            apps: runningApps,
            onSelect: { [weak self] appName in
                guard let self = self else { return }
                self.appSelectionWindow?.close()
                self.appSelectionWindow = nil

                guard let appName = appName,
                      let app = self.runningApps.first(where: { $0.localizedName == appName }) else {
                    return
                }

                self.selectedApp = app
                self.selectedAppName = appName

                guard AXIsProcessTrusted() else {
                    self.statusText = "Accessibility permissions required"
                    self.updateMenuItems()
                    PermissionAlerts.showAccessibilityAlert()
                    return
                }

                let axApp = AXUIElementCreateApplication(app.processIdentifier)
                if let axWindow = self.getAccessibleWindow(from: axApp) {
                    if let existing = self.findExistingPin(for: axWindow, pid: app.processIdentifier) {
                        self.unpinWindow(id: existing.id, showHUD: true)
                    } else {
                        self.pinWindow(axWindow, of: app, showHUD: true)
                    }
                } else {
                    self.statusText = "Error: Cannot access window for \(appName)"
                    self.updateMenuItems()
                }
            }
        )
        .environmentObject(themeManager)

        window.contentView = NSHostingView(rootView: contentView)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        appSelectionWindow = window
    }

    // MARK: - HUD Notifications
    private func showUnpinNotification() {
        guard showPinNotifications else { return }
        if let window = unpinNotificationWindow {
            window.close()
            unpinNotificationWindow = nil
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 80, height: 80),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.center()
        window.level = .screenSaver
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true

        let contentView = UnpinNotificationView()
            .environmentObject(themeManager)
        window.contentView = NSHostingView(rootView: contentView)
        window.orderFrontRegardless()

        unpinNotificationWindow = window

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.unpinNotificationWindow?.close()
            self?.unpinNotificationWindow = nil
        }
    }

    private func showPinNotification() {
        guard showPinNotifications else { return }
        if let window = pinNotificationWindow {
            window.close()
            pinNotificationWindow = nil
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 80, height: 80),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.center()
        window.level = .screenSaver
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true

        let contentView = PinNotificationView()
            .environmentObject(themeManager)
        window.contentView = NSHostingView(rootView: contentView)
        window.orderFrontRegardless()

        pinNotificationWindow = window

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.pinNotificationWindow?.close()
            self?.pinNotificationWindow = nil
        }
    }

    // MARK: - Running Apps Management
    func updateRunningApps() {
        runningApps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular &&
            $0.bundleIdentifier != NSRunningApplication.current.bundleIdentifier
        }
        if let currentAppName = selectedAppName,
           !runningApps.contains(where: { $0.localizedName == currentAppName }) {
            selectedApp = nil
            selectedAppName = nil
        }
        updateMenuItems()
    }

    func appSelected(_ appName: String?) {
        guard let appName = appName,
              let app = runningApps.first(where: { $0.localizedName == appName }) else {
            selectedApp = nil
            selectedAppName = nil
            statusText = "Select an app or press shortcut"
            updateStatusBarItem()
            updateMenuItems()
            return
        }
        selectedApp = app
        selectedAppName = appName
        statusText = "Selected: \(appName)"
        updateStatusBarItem()
        updateMenuItems()
    }

    func manualTogglePin() {
        guard let app = selectedApp else {
            statusText = "Error: No app selected"
            updateMenuItems()
            return
        }

        guard AXIsProcessTrusted() else {
            statusText = "Accessibility permissions required"
            updateMenuItems()
            PermissionAlerts.showAccessibilityAlert()
            return
        }

        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        if let window = getAccessibleWindow(from: axApp) {
            if let existing = findExistingPin(for: window, pid: app.processIdentifier) {
                unpinWindow(id: existing.id, showHUD: true)
            } else {
                pinWindow(window, of: app, showHUD: true)
            }
        } else {
            statusText = "Error: Cannot access window for \(app.localizedName ?? "App")"
            updateMenuItems()
        }
    }

    // MARK: - Accessibility Helpers
    private func getAccessibleWindow(from axApp: AXUIElement) -> AXUIElement? {
        var focusedWindow: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focusedWindow) == .success,
           let window = focusedWindow {
            return (window as! AXUIElement)
        }

        var mainWindow: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXMainWindowAttribute as CFString, &mainWindow) == .success,
           let window = mainWindow {
            return (window as! AXUIElement)
        }

        var windows: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windows) == .success,
           let windowList = windows as? [AXUIElement],
           let firstWindow = windowList.first {
            return firstWindow
        }

        return nil
    }

    // MARK: - Status Bar & Menu
    private func setupStatusBarItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem?.isVisible = !hideMenuBarIcon
        if let button = statusItem?.button {
            let systemIcon = NSImage(systemSymbolName: "pin", accessibilityDescription: AppConstants.appName)
            systemIcon?.isTemplate = true
            systemIcon?.size = NSSize(width: 18, height: 18)
            button.image = systemIcon
            button.title = ""
            button.toolTip = AppConstants.appName
        }
        updateMenuItems()
    }

    private func updateStatusBarItem() {
        statusItem?.isVisible = !hideMenuBarIcon
        guard let button = statusItem?.button else { return }
        let totalActive = pinnedWindows.count + floatingOverlayManager.sessions.count
        let iconName = totalActive > 0 ? "pin.fill" : "pin"
        let icon = NSImage(systemSymbolName: iconName, accessibilityDescription: AppConstants.appName)
        icon?.isTemplate = true
        button.image = icon

        if totalActive == 0 || !showPinnedNameInMenuBar {
            button.title = ""
        } else if totalActive == 1 {
            let label = pinnedWindows.first?.appName ?? floatingOverlayManager.sessions.first?.appName ?? "Pinned"
            button.title = " \(label)"
        } else {
            button.title = " \(totalActive)"
        }
    }

    private func updateMenuItems() {
        guard let statusItem = statusItem else { return }
        let menu = NSMenu()

        menu.delegate = self

        // Quick Actions
        let pinActiveItem = NSMenuItem(
            title: "Pin / Unpin Active Window",
            action: #selector(handlePinActiveWindow(_:)),
            keyEquivalent: ""
        )
        pinActiveItem.target = self
        pinActiveItem.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Pin Active Window")
        menu.addItem(pinActiveItem)

        let floatOverlayItem = NSMenuItem(
            title: "Toggle Floating Overlay (PiP)",
            action: #selector(handleToggleFloatingOverlay(_:)),
            keyEquivalent: ""
        )
        floatOverlayItem.target = self
        floatOverlayItem.image = NSImage(systemSymbolName: "pip.enter", accessibilityDescription: "Floating Overlay")
        menu.addItem(floatOverlayItem)

        let regionOverlayItem = NSMenuItem(
            title: "Float App Region (Crop)...",
            action: #selector(handleStartRegionOverlay(_:)),
            keyEquivalent: ""
        )
        regionOverlayItem.target = self
        regionOverlayItem.image = NSImage(systemSymbolName: "crop", accessibilityDescription: "Float App Region")
        menu.addItem(regionOverlayItem)

        let toggleVisibilityTitle = floatingOverlayManager.areOverlaysHidden
            ? "Show All Floating Overlays"
            : "Hide All Floating Overlays"
        let toggleVisibilityItem = NSMenuItem(
            title: toggleVisibilityTitle,
            action: #selector(handleToggleOverlayVisibility(_:)),
            keyEquivalent: ""
        )
        toggleVisibilityItem.target = self
        toggleVisibilityItem.isEnabled = !floatingOverlayManager.sessions.isEmpty
        toggleVisibilityItem.image = NSImage(
            systemSymbolName: floatingOverlayManager.areOverlaysHidden ? "eye" : "eye.slash",
            accessibilityDescription: toggleVisibilityTitle
        )
        menu.addItem(toggleVisibilityItem)

        let openPickerItem = NSMenuItem(
            title: "Open App Picker...",
            action: #selector(handleOpenAppPicker(_:)),
            keyEquivalent: ""
        )
        openPickerItem.target = self
        openPickerItem.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "Open App Picker")
        menu.addItem(openPickerItem)

        // Active Pinned Windows & Overlays section
        if hasActivePinsOrOverlays {
            menu.addItem(.separator())

            let headerItem = NSMenuItem(title: "Active Pins & Overlays", action: nil, keyEquivalent: "")
            headerItem.isEnabled = false
            menu.addItem(headerItem)

            for pinned in pinnedWindows {
                let pinnedItem = NSMenuItem(
                    title: "Pinned: \(pinned.displayName)",
                    action: nil,
                    keyEquivalent: ""
                )
                pinnedItem.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Pinned Window")

                let submenu = NSMenu()

                let opacityItem = NSMenuItem()
                opacityItem.view = MenuOpacitySliderView(initialOpacity: pinned.opacity) { [weak self, id = pinned.id] newOpacity in
                    self?.setPinnedWindowOpacity(id: id, opacity: newOpacity)
                }
                submenu.addItem(opacityItem)

                let resetOpacityItem = NSMenuItem(
                    title: "Reset Opacity to Default (\(Int(round(defaultPinnedOpacity * 100)))%)",
                    action: #selector(handleResetPinnedWindowOpacity(_:)),
                    keyEquivalent: ""
                )
                resetOpacityItem.target = self
                resetOpacityItem.representedObject = pinned.id
                submenu.addItem(resetOpacityItem)

                submenu.addItem(.separator())

                let spacesItem = NSMenuItem(
                    title: "Follow Across All Spaces",
                    action: #selector(handleTogglePinnedWindowSpaces(_:)),
                    keyEquivalent: ""
                )
                spacesItem.target = self
                spacesItem.representedObject = pinned.id
                spacesItem.state = pinned.followsAllSpaces ? .on : .off
                submenu.addItem(spacesItem)

                submenu.addItem(.separator())

                let unpinItem = NSMenuItem(
                    title: "Unpin Window",
                    action: #selector(handleUnpinSpecificWindow(_:)),
                    keyEquivalent: ""
                )
                unpinItem.target = self
                unpinItem.representedObject = pinned.id
                unpinItem.image = NSImage(systemSymbolName: "pin.slash", accessibilityDescription: "Unpin Window")
                submenu.addItem(unpinItem)

                pinnedItem.submenu = submenu
                menu.addItem(pinnedItem)
            }

            for session in floatingOverlayManager.sessions {
                let overlayItem = NSMenuItem(
                    title: "Overlay: \(session.displayName)",
                    action: nil,
                    keyEquivalent: ""
                )
                overlayItem.image = NSImage(
                    systemSymbolName: session.isRegionCapture ? "crop" : "rectangle.on.rectangle",
                    accessibilityDescription: "Overlay"
                )

                let submenu = NSMenu()

                let opacityItem = NSMenuItem()
                opacityItem.view = MenuOpacitySliderView(initialOpacity: session.state.opacity) { [weak self, id = session.id] newOpacity in
                    self?.floatingOverlayManager.setOpacity(newOpacity, for: id)
                }
                submenu.addItem(opacityItem)

                submenu.addItem(.separator())

                let spacesItem = NSMenuItem(
                    title: "Follow Across All Spaces",
                    action: #selector(handleToggleOverlaySpaces(_:)),
                    keyEquivalent: ""
                )
                spacesItem.target = self
                spacesItem.representedObject = session.id
                spacesItem.state = session.followsAllSpaces ? .on : .off
                submenu.addItem(spacesItem)

                let clickThroughItem = NSMenuItem(
                    title: session.isClickThrough ? "Disable Click-Through" : "Enable Click-Through",
                    action: #selector(handleToggleOverlayClickThrough(_:)),
                    keyEquivalent: ""
                )
                clickThroughItem.target = self
                clickThroughItem.representedObject = session.id
                clickThroughItem.state = session.isClickThrough ? .on : .off
                submenu.addItem(clickThroughItem)

                submenu.addItem(.separator())

                let closeItem = NSMenuItem(
                    title: "Close Overlay",
                    action: #selector(handleCloseOverlay(_:)),
                    keyEquivalent: ""
                )
                closeItem.target = self
                closeItem.representedObject = session.id
                submenu.addItem(closeItem)

                overlayItem.submenu = submenu
                menu.addItem(overlayItem)
            }

            let unpinAllItem = NSMenuItem(
                title: "Unpin All",
                action: #selector(handleUnpinAll(_:)),
                keyEquivalent: ""
            )
            unpinAllItem.target = self
            unpinAllItem.image = NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: "Unpin All")
            menu.addItem(unpinAllItem)
        }

        menu.addItem(.separator())

        // App selection submenu
        let selectAppMenuItem = NSMenuItem(title: "Select Application", action: nil, keyEquivalent: "")
        let appMenu = NSMenu()
        let noneItem = NSMenuItem(title: "None", action: #selector(selectApp(_:)), keyEquivalent: "")
        noneItem.target = self
        noneItem.representedObject = nil
        noneItem.state = selectedAppName == nil ? .on : .off
        noneItem.image = NSImage(systemSymbolName: "circle", accessibilityDescription: "No Application Selected")
        appMenu.addItem(noneItem)

        for app in runningApps {
            if let appName = app.localizedName {
                let menuItem = NSMenuItem(title: appName, action: #selector(selectApp(_:)), keyEquivalent: "")
                menuItem.target = self
                menuItem.representedObject = appName
                menuItem.state = appName == selectedAppName ? .on : .off
                menuItem.image = NSImage(
                    systemSymbolName: appName == selectedAppName ? "checkmark.circle.fill" : "circle",
                    accessibilityDescription: "Select Application"
                )
                appMenu.addItem(menuItem)
            }
        }
        selectAppMenuItem.submenu = appMenu
        selectAppMenuItem.image = NSImage(systemSymbolName: "app", accessibilityDescription: "Select Application")
        menu.addItem(selectAppMenuItem)

        let togglePinItem = NSMenuItem(title: "Toggle Selected App Pin", action: #selector(togglePin(_:)), keyEquivalent: "p")
        togglePinItem.target = self
        togglePinItem.isEnabled = selectedAppName != nil
        togglePinItem.image = NSImage(systemSymbolName: "pin", accessibilityDescription: "Toggle Window Pin")
        menu.addItem(togglePinItem)

        let statusMenuItem = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        statusMenuItem.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: "Status")
        menu.addItem(statusMenuItem)

        menu.addItem(.separator())

        // Shortcuts & Preferences
        let shortcutsMenuItem = NSMenuItem(
            title: "Keyboard Shortcuts...",
            action: #selector(openSettingsWindow),
            keyEquivalent: ""
        )
        shortcutsMenuItem.target = self
        shortcutsMenuItem.image = NSImage(systemSymbolName: "command", accessibilityDescription: "Keyboard Shortcuts")
        menu.addItem(shortcutsMenuItem)

        let settingsMenuItem = NSMenuItem(
            title: "Preferences...",
            action: #selector(openSettingsWindow),
            keyEquivalent: ","
        )
        settingsMenuItem.target = self
        settingsMenuItem.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: "Preferences")
        menu.addItem(settingsMenuItem)

        menu.addItem(.separator())

        let refreshAppsItem = NSMenuItem(title: "Refresh Applications", action: #selector(refreshApps), keyEquivalent: "r")
        refreshAppsItem.target = self
        refreshAppsItem.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "Refresh Applications")
        menu.addItem(refreshAppsItem)

        let quitItem = NSMenuItem(
            title: "Quit \(AppConstants.appName)",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.image = NSImage(systemSymbolName: "power", accessibilityDescription: "Quit Application")
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    // MARK: - Settings Window
    @objc func openSettingsWindow() {
        if let window = settingsWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.center()
        window.title = "\(AppConstants.appName) — Settings"
        window.level = .normal
        window.isReleasedWhenClosed = false

        let contentView = SettingsView()
            .environmentObject(themeManager)
        window.contentView = NSHostingView(rootView: contentView)

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow = window
    }

    // MARK: - Menu Actions
    @objc private func handlePinActiveWindow(_ sender: NSMenuItem) {
        togglePinForActiveWindow()
    }

    @objc private func handleToggleFloatingOverlay(_ sender: NSMenuItem) {
        toggleFloatingOverlayForActiveWindow()
    }

    @objc private func handleStartRegionOverlay(_ sender: NSMenuItem) {
        startRegionOverlaySelection()
    }

    @objc private func handleToggleOverlayVisibility(_ sender: NSMenuItem) {
        toggleOverlayVisibility()
    }

    @objc private func handleOpenAppPicker(_ sender: NSMenuItem) {
        updateRunningApps()
        showAppSelectionPopup()
    }

    @objc private func handleUnpinSpecificWindow(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        unpinWindow(id: id, showHUD: true)
    }

    @objc private func handleResetPinnedWindowOpacity(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        resetPinnedWindowOpacity(id: id)
    }

    @objc private func handleTogglePinnedWindowSpaces(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        togglePinnedWindowSpaces(id: id)
    }

    // MARK: - NSMenuDelegate
    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
        maintainPinnedWindows()
    }

    @objc private func handleToggleOverlaySpaces(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        floatingOverlayManager.toggleFollowsAllSpaces(for: id)
    }

    @objc private func handleToggleOverlayClickThrough(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        floatingOverlayManager.toggleClickThrough(for: id)
    }

    @objc private func handleCloseOverlay(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        floatingOverlayManager.closeOverlay(id: id)
    }

    @objc private func handleUnpinAll(_ sender: NSMenuItem) {
        unpinAll(showHUD: true)
    }

    @objc private func selectApp(_ sender: NSMenuItem) {
        let appName = sender.representedObject as? String
        appSelected(appName)
    }

    @objc private func togglePin(_ sender: NSMenuItem) {
        manualTogglePin()
    }

    @objc private func refreshApps() {
        updateRunningApps()
    }

    // MARK: - Observers
    private func setupWorkspaceObservers() {
        let center = NSWorkspace.shared.notificationCenter

        // Auto-refresh running apps when a new app launches
        let launchObserver = center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateRunningApps()
        }

        // Clean up pinned windows & overlays when an app terminates
        let terminateObserver = center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self = self,
                  let terminatedApp = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }

            let pid = terminatedApp.processIdentifier
            let matchingIDs = self.pinnedWindows.filter { $0.pid == pid }.map(\.id)
            for id in matchingIDs {
                self.unpinWindow(id: id, showHUD: false)
            }
            self.floatingOverlayManager.closeOverlays(forPID: pid)

            if self.selectedApp?.processIdentifier == pid {
                self.selectedApp = nil
                self.selectedAppName = nil
            }
            self.updateRunningApps()
        }

        // Immediately show/hide pinned window mirrors when the user switches apps
        let activateObserver = center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self, !self.pinnedWindows.isEmpty else { return }
            self.maintainPinnedWindows()
        }

        // Immediately sync pinned window mirrors when switching macOS Spaces
        let spaceObserver = center.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self, !self.pinnedWindows.isEmpty else { return }
            self.maintainPinnedWindows()
        }

        workspaceObservers = [launchObserver, terminateObserver, activateObserver, spaceObserver]
    }

    private func setupDefaultsObserver() {
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            let currentDefaultOpacity = self.defaultPinnedOpacity
            if abs(currentDefaultOpacity - self.lastDefaultPinnedOpacity) > 0.001 {
                self.lastDefaultPinnedOpacity = currentDefaultOpacity
                for pinned in self.pinnedWindows {
                    pinned.opacity = currentDefaultOpacity
                    pinned.mirror.setOpacity(currentDefaultOpacity)
                }
                if !self.isMenuOpen {
                    self.updateMenuItems()
                }
            }
            self.refreshBorderVisibility()
            self.updateStatusBarItem()
        }
    }

    deinit {
        stopMaintenanceTimer()
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        if let defaultsObserver = defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
        }
        for pinned in pinnedWindows {
            pinned.mirror.stop()
            pinned.borderOverlay?.close()
        }
        floatingOverlayManager.closeAllOverlays()
        settingsWindow?.close()
        appSelectionWindow?.close()
        unpinNotificationWindow?.close()
        pinNotificationWindow?.close()
    }
}

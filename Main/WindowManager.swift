import Cocoa
import AppKit
import SwiftUI
import KeyboardShortcuts
import ServiceManagement

/// Represents an individual pinned application window.
final class PinnedWindow {
    let id = UUID()
    let pid: pid_t
    let bundleIdentifier: String?
    let appName: String
    var windowTitle: String
    let axWindow: AXUIElement
    var borderOverlay: PinBorderOverlay?

    init(
        pid: pid_t,
        bundleIdentifier: String?,
        appName: String,
        windowTitle: String,
        axWindow: AXUIElement,
        borderOverlay: PinBorderOverlay?
    ) {
        self.pid = pid
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.windowTitle = windowTitle
        self.axWindow = axWindow
        self.borderOverlay = borderOverlay
    }

    var displayName: String {
        if windowTitle.isEmpty || windowTitle == appName {
            return appName
        }
        return "\(appName) — \(windowTitle)"
    }
}

class WindowManager {
    var runningApps: [NSRunningApplication] = []
    var selectedAppName: String?
    var statusText: String = "Ready — press shortcut to pin active window"

    private var selectedApp: NSRunningApplication?
    private var pinnedWindows: [PinnedWindow] = []
    private let floatingOverlayManager = FloatingOverlayManager()
    private let regionSelector = RegionSelectorController()

    private var statusItem: NSStatusItem?
    private var maintenanceTimer: Timer?
    private var settingsWindow: NSWindow?
    private var appSelectionWindow: NSWindow?
    private var unpinNotificationWindow: NSWindow?
    private var pinNotificationWindow: NSWindow?

    private let maintenanceInterval: TimeInterval = 0.25
    private let defaults = UserDefaults.standard
    private let themeManager = ThemeManager.shared
    private var workspaceObservers: [NSObjectProtocol] = []
    private var defaultsObserver: NSObjectProtocol?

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

    private var hasActivePinsOrOverlays: Bool {
        !pinnedWindows.isEmpty || !floatingOverlayManager.sessions.isEmpty
    }

    init() {
        AppConstants.registerDefaults(in: defaults)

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
            if AXIsProcessTrusted() {
                let axApp = AXUIElementCreateApplication(app.processIdentifier)
                if let window = getAccessibleWindow(from: axApp) {
                    pinWindow(window, of: app, showHUD: true)
                } else {
                    statusText = "Error: Cannot access window of persisted app"
                }
            } else {
                statusText = "Accessibility permissions required"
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

    // MARK: - Cropped Screen Region Overlay & Quick Peek
    func startRegionOverlaySelection() {
        if regionSelector.isSelecting {
            regionSelector.cancel()
            return
        }

        regionSelector.beginSelection { [weak self] region in
            guard let self = self, let region = region else { return }
            self.floatingOverlayManager.startRegionOverlay(
                region: region,
                showSubtleBorder: self.showPinBorder
            ) { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .success:
                    self.statusText = "Floating region overlay (\(Int(region.sourceRect.width))×\(Int(region.sourceRect.height)))"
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
            statusText = "Cannot access active window"
            updateMenuItems()
            return
        }

        selectedApp = frontApp
        selectedAppName = frontApp.localizedName

        if let existing = pinnedWindows.first(where: { CFEqual($0.axWindow, focusedWindow) }) {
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

        var focusedTitle: String?
        if AXIsProcessTrusted() {
            let axApp = AXUIElementCreateApplication(frontApp.processIdentifier)
            if let window = getAccessibleWindow(from: axApp) {
                focusedTitle = getWindowTitle(from: window)
            }
        }

        floatingOverlayManager.toggleOverlay(
            for: frontApp,
            focusedWindowTitle: focusedTitle,
            showSubtleBorder: showPinBorder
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

    // MARK: - Multi-Window Pinning Core
    private func pinWindow(_ axWindow: AXUIElement, of app: NSRunningApplication, showHUD: Bool) {
        // Avoid duplicating an already-pinned window
        if pinnedWindows.contains(where: { CFEqual($0.axWindow, axWindow) }) {
            raiseWindowWithoutStealingFocus(axWindow)
            return
        }

        let appName = app.localizedName ?? "App"
        let title = getWindowTitle(from: axWindow) ?? ""

        var borderOverlay: PinBorderOverlay?
        if showPinBorder, let frame = getCocoaFrame(for: axWindow), !isWindowMinimized(axWindow) {
            let overlay = PinBorderOverlay(frame: frame)
            overlay.show()
            borderOverlay = overlay
        }

        let pinned = PinnedWindow(
            pid: app.processIdentifier,
            bundleIdentifier: app.bundleIdentifier,
            appName: appName,
            windowTitle: title,
            axWindow: axWindow,
            borderOverlay: borderOverlay
        )

        pinnedWindows.append(pinned)
        raiseWindowWithoutStealingFocus(axWindow)
        startMaintenanceTimerIfNeeded()
        syncPersistedBundleID()

        statusText = pinnedWindows.count == 1
            ? "Pinned: \(pinned.displayName)"
            : "\(pinnedWindows.count) windows pinned"

        if showHUD {
            showPinNotification()
        }

        updateStatusBarItem()
        updateMenuItems()
    }

    private func unpinWindow(id: UUID, showHUD: Bool) {
        guard let index = pinnedWindows.firstIndex(where: { $0.id == id }) else { return }
        let removed = pinnedWindows.remove(at: index)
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
            pinned.borderOverlay?.close()
            pinned.borderOverlay = nil
        }
        pinnedWindows.removeAll()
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

    // MARK: - Non-Focus-Stealing Raise & Border Tracking
    private func raiseWindowWithoutStealingFocus(_ axWindow: AXUIElement) {
        // Perform kAXRaiseAction directly via Accessibility API without activating the app or stealing keyboard focus.
        AXUIElementPerformAction(axWindow, kAXRaiseAction as CFString)
    }

    private func raiseAllPinnedWindowsWithoutStealingFocus() {
        for pinned in pinnedWindows {
            guard !isWindowMinimized(pinned.axWindow) else { continue }
            raiseWindowWithoutStealingFocus(pinned.axWindow)
        }
    }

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
        let bordersEnabled = showPinBorder

        for pinned in pinnedWindows {
            guard let frame = getCocoaFrame(for: pinned.axWindow) else {
                // Window no longer exists or was closed
                closedIDs.append(pinned.id)
                continue
            }

            // Refresh title in case it changed (e.g. browser tab switch)
            if let currentTitle = getWindowTitle(from: pinned.axWindow) {
                pinned.windowTitle = currentTitle
            }

            let minimized = isWindowMinimized(pinned.axWindow)
            if !minimized {
                raiseWindowWithoutStealingFocus(pinned.axWindow)
            }

            // Update subtle light-blue border overlay
            if bordersEnabled && !minimized {
                if let overlay = pinned.borderOverlay {
                    overlay.updateFrame(frame)
                } else {
                    let overlay = PinBorderOverlay(frame: frame)
                    overlay.show()
                    pinned.borderOverlay = overlay
                }
            } else {
                pinned.borderOverlay?.hide()
            }
        }

        if !closedIDs.isEmpty {
            for id in closedIDs {
                unpinWindow(id: id, showHUD: false)
            }
        }
    }

    private func refreshBorderVisibility() {
        let enabled = showPinBorder
        for pinned in pinnedWindows {
            if enabled {
                if let frame = getCocoaFrame(for: pinned.axWindow), !isWindowMinimized(pinned.axWindow) {
                    if let overlay = pinned.borderOverlay {
                        overlay.updateFrame(frame)
                        overlay.refreshStyle()
                    } else {
                        let overlay = PinBorderOverlay(frame: frame)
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

                if AXIsProcessTrusted() {
                    let axApp = AXUIElementCreateApplication(app.processIdentifier)
                    if let axWindow = self.getAccessibleWindow(from: axApp) {
                        if let existing = self.pinnedWindows.first(where: { CFEqual($0.axWindow, axWindow) }) {
                            self.unpinWindow(id: existing.id, showHUD: true)
                        } else {
                            self.pinWindow(axWindow, of: app, showHUD: true)
                        }
                    } else {
                        self.statusText = "Error: Cannot access window for \(appName)"
                        self.updateMenuItems()
                    }
                } else {
                    self.statusText = "Accessibility permissions required"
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
            return
        }

        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        if let window = getAccessibleWindow(from: axApp) {
            if let existing = pinnedWindows.first(where: { CFEqual($0.axWindow, window) }) {
                unpinWindow(id: existing.id, showHUD: true)
            } else {
                pinWindow(window, of: app, showHUD: true)
            }
        } else {
            statusText = "Error: Cannot access window"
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

    private func getWindowTitle(from axWindow: AXUIElement) -> String? {
        var titleRef: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(axWindow, kAXTitleAttribute as CFString, &titleRef)
        if error == .success, let title = titleRef as? String {
            return title
        }
        return nil
    }

    private func isWindowMinimized(_ axWindow: AXUIElement) -> Bool {
        var minimizedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axWindow, kAXMinimizedAttribute as CFString, &minimizedRef) == .success,
           let minimized = minimizedRef as? Bool {
            return minimized
        }
        return false
    }

    /// Converts Accessibility (top-left origin) window bounds into Cocoa (bottom-left origin) screen coordinates.
    private func getCocoaFrame(for axWindow: AXUIElement) -> NSRect? {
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

        guard let primaryScreenHeight = NSScreen.screens.first?.frame.height else {
            return nil
        }

        let cocoaY = primaryScreenHeight - point.y - size.height
        return NSRect(x: point.x, y: cocoaY, width: size.width, height: size.height)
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
            title: "Float Screen Region (Crop)...",
            action: #selector(handleStartRegionOverlay(_:)),
            keyEquivalent: ""
        )
        regionOverlayItem.target = self
        regionOverlayItem.image = NSImage(systemSymbolName: "crop", accessibilityDescription: "Float Screen Region")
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
                let item = NSMenuItem(
                    title: "Unpin: \(pinned.displayName)",
                    action: #selector(handleUnpinSpecificWindow(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = pinned.id
                item.image = NSImage(systemSymbolName: "pin.slash", accessibilityDescription: "Unpin Window")
                menu.addItem(item)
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

        // Gently re-raise pinned windows on workspace activation without stealing focus
        let activateObserver = center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self, !self.pinnedWindows.isEmpty else { return }
            self.raiseAllPinnedWindowsWithoutStealingFocus()
        }

        workspaceObservers = [launchObserver, terminateObserver, activateObserver]
    }

    private func setupDefaultsObserver() {
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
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
            pinned.borderOverlay?.close()
        }
        floatingOverlayManager.closeAllOverlays()
        settingsWindow?.close()
        appSelectionWindow?.close()
        unpinNotificationWindow?.close()
        pinNotificationWindow?.close()
    }
}

// MARK: - AppSelectionView
struct AppSelectionView: View {
    let apps: [NSRunningApplication]
    let onSelect: (String?) -> Void

    @State private var selectedIndex: Int = 0
    @State private var hoveredApp: String?
    @State private var isAppearing = false
    @State private var searchText = ""
    @State private var keyEventMonitor: Any?
    @EnvironmentObject private var themeManager: ThemeManager
    @FocusState private var isSearchFocused: Bool

    private var filteredApps: [NSRunningApplication] {
        if searchText.isEmpty {
            return apps
        }
        return apps.filter { app in
            app.localizedName?.localizedCaseInsensitiveContains(searchText) ?? false
        }
    }

    private var gridColumns: [GridItem] {
        let appCount = filteredApps.count
        let maxColumns = 3
        let idealColumns = min(maxColumns, max(1, appCount))
        return Array(repeating: GridItem(.flexible(), spacing: 16), count: idealColumns)
    }

    var body: some View {
        ZStack {
            VisualEffectView(material: .sidebar, blendingMode: .behindWindow)
                .ignoresSafeArea()
                .overlay(
                    RadialGradient(
                        gradient: Gradient(colors: [
                            themeManager.accentColor.opacity(0.15),
                            themeManager.accentColor.opacity(0.05),
                            .clear
                        ]),
                        center: .topLeading,
                        startRadius: 50,
                        endRadius: 200
                    )
                )

            VStack(spacing: 0) {
                headerView

                if filteredApps.isEmpty {
                    emptyStateView
                } else {
                    appGridView
                }

                footerView
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(isAppearing ? 1.0 : 0.0)
        .scaleEffect(isAppearing ? 1.0 : 0.95)
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) {
                isAppearing = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                isSearchFocused = true
            }
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
        }
        .onChange(of: searchText) { _ in
            selectedIndex = 0
        }
        .preferredColorScheme(themeManager.themeMode.colorScheme)
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch event.keyCode {
            case 126: // Up arrow
                withAnimation(.easeInOut(duration: 0.15)) {
                    selectedIndex = max(0, selectedIndex - 1)
                }
                return nil
            case 125: // Down arrow
                withAnimation(.easeInOut(duration: 0.15)) {
                    selectedIndex = min(max(0, filteredApps.count - 1), selectedIndex + 1)
                }
                return nil
            case 36, 76: // Return / Enter
                selectCurrentApp()
                return nil
            case 53: // Escape
                onSelect(nil)
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyEventMonitor {
            NSEvent.removeMonitor(monitor)
            keyEventMonitor = nil
        }
    }

    // MARK: - Header View
    private var headerView: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "pin.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(themeManager.accentColor)
                    .accessibilityHidden(true)

                Text("Pin Application")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundColor(.primary)

                Spacer()

                Text("\(filteredApps.count) apps")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
                    .accessibilityHidden(true)

                TextField("Search applications...", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, design: .rounded))
                    .focused($isSearchFocused)
                    .onSubmit {
                        if !filteredApps.isEmpty {
                            selectCurrentApp()
                        }
                    }

                if !searchText.isEmpty {
                    Button(action: { searchText = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSearchFocused ? themeManager.accentColor.opacity(0.5) : .clear, lineWidth: 1)
            )
        }
    }

    // MARK: - Empty State View
    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Spacer()

            VStack(spacing: 12) {
                Image(systemName: searchText.isEmpty ? "app.dashed" : "magnifyingglass")
                    .font(.system(size: 48, weight: .light))
                    .foregroundColor(themeManager.accentColor.opacity(0.6))
                    .accessibilityHidden(true)

                Text(searchText.isEmpty ? "No Apps Available" : "No Results Found")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundColor(.primary)

                Text(searchText.isEmpty ?
                     "Open some applications to pin them to the top." :
                     "Try adjusting your search terms.")
                    .font(.system(size: 14, weight: .regular, design: .rounded))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
            }
            .padding(24)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(themeManager.accentColor.opacity(0.2), lineWidth: 1)
            )

            Spacer()
        }
    }

    // MARK: - App Grid View
    private var appGridView: some View {
        ScrollView {
            LazyVGrid(columns: gridColumns, spacing: 16) {
                ForEach(Array(filteredApps.enumerated()), id: \.element.processIdentifier) { index, app in
                    if let appName = app.localizedName {
                        AppItemView(
                            app: app,
                            appName: appName,
                            isSelected: index == selectedIndex,
                            isHovered: hoveredApp == appName,
                            themeManager: themeManager,
                            onTap: {
                                selectedIndex = index
                                selectCurrentApp()
                            },
                            onHover: { isHovered in
                                hoveredApp = isHovered ? appName : nil
                                if isHovered {
                                    selectedIndex = index
                                }
                            }
                        )
                    }
                }
            }
            .padding(.vertical, 16)
        }
        .scrollIndicators(.visible)
    }

    // MARK: - Footer View
    private var footerView: some View {
        VStack(spacing: 8) {
            Divider()
                .background(themeManager.accentColor.opacity(0.2))

            HStack(spacing: 16) {
                Label("↑↓ Navigate", systemImage: "arrow.up.arrow.down")
                Label("⏎ Select", systemImage: "return")
                Label("⎋ Cancel", systemImage: "escape")
            }
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundColor(.secondary)
            .labelStyle(.titleOnly)
        }
        .padding(.top, 8)
    }

    private func selectCurrentApp() {
        guard selectedIndex < filteredApps.count else { return }
        let selectedApp = filteredApps[selectedIndex]
        withAnimation(.easeInOut(duration: 0.2)) {
            onSelect(selectedApp.localizedName)
        }
    }
}

// MARK: - Individual App Item View
struct AppItemView: View {
    let app: NSRunningApplication
    let appName: String
    let isSelected: Bool
    let isHovered: Bool
    let themeManager: ThemeManager
    let onTap: () -> Void
    let onHover: (Bool) -> Void

    @State private var isPressed = false

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 12) {
                Group {
                    if let nsImage = app.icon {
                        Image(nsImage: nsImage)
                            .resizable()
                            .scaledToFit()
                    } else {
                        Image(systemName: "app.fill")
                            .font(.system(size: 32))
                            .foregroundColor(themeManager.accentColor.opacity(0.7))
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(
                            isSelected ? themeManager.accentColor : .clear,
                            lineWidth: 2
                        )
                )
                .shadow(
                    color: isSelected ? themeManager.accentColor.opacity(0.3) : .black.opacity(0.1),
                    radius: isSelected ? 4 : 2
                )

                Text(appName)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundColor(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 100)
            }
            .padding(16)
            .frame(minWidth: 120, minHeight: 120)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(
                                isSelected ? themeManager.accentColor.opacity(0.6) :
                                (isHovered ? themeManager.accentColor.opacity(0.3) : .clear),
                                lineWidth: 1.5
                            )
                    )
            )
            .scaleEffect(isPressed ? 0.95 : (isSelected || isHovered ? 1.02 : 1.0))
            .shadow(
                color: .black.opacity(isSelected ? 0.15 : (isHovered ? 0.08 : 0.03)),
                radius: isSelected ? 8 : (isHovered ? 4 : 2),
                y: isSelected ? 4 : (isHovered ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isSelected)
        .animation(.easeInOut(duration: 0.2), value: isHovered)
        .onHover(perform: onHover)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in isPressed = true }
                .onEnded { _ in isPressed = false }
        )
        .accessibilityLabel("Pin \(appName)")
        .accessibilityHint("Double-tap to pin this application to stay on top")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

// MARK: - Unpin Notification
struct UnpinNotificationView: View {
    @State private var isAppearing = false
    @EnvironmentObject private var themeManager: ThemeManager

    var body: some View {
        ZStack {
            VisualEffectView(material: .sidebar, blendingMode: .behindWindow)
                .overlay(
                    LinearGradient(
                        gradient: Gradient(colors: [themeManager.accentColor.opacity(0.1), .white.opacity(0.1)]),
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(themeManager.accentColor.opacity(0.3), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.1), radius: 2)

            Text("Unpinned")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundColor(themeManager.accentColor.opacity(0.7))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .accessibilityLabel("App unpinned")
        }
        .frame(width: 80, height: 80)
        .offset(y: isAppearing ? 0 : 10)
        .opacity(isAppearing ? 1.0 : 0.0)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.3)) {
                isAppearing = true
            }
            withAnimation(.easeInOut(duration: 0.3).delay(1.2)) {
                isAppearing = false
            }
        }
        .preferredColorScheme(themeManager.themeMode.colorScheme)
    }
}

// MARK: - Pin Notification
struct PinNotificationView: View {
    @State private var isAppearing = false
    @EnvironmentObject private var themeManager: ThemeManager

    var body: some View {
        ZStack {
            VisualEffectView(material: .sidebar, blendingMode: .behindWindow)
                .overlay(
                    LinearGradient(
                        gradient: Gradient(colors: [themeManager.accentColor.opacity(0.1), .white.opacity(0.1)]),
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(themeManager.accentColor.opacity(0.3), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.1), radius: 2)

            Text("Pinned")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundColor(themeManager.accentColor.opacity(0.7))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .accessibilityLabel("App pinned")
        }
        .frame(width: 80, height: 80)
        .offset(y: isAppearing ? 0 : 10)
        .opacity(isAppearing ? 1.0 : 0.0)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.3)) {
                isAppearing = true
            }
            withAnimation(.easeInOut(duration: 0.3).delay(1.2)) {
                isAppearing = false
            }
        }
        .preferredColorScheme(themeManager.themeMode.colorScheme)
    }
}

// MARK: - NSVisualEffectView Bridge
struct VisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

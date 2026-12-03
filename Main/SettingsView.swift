import SwiftUI
import KeyboardShortcuts
import LaunchAtLogin

struct SettingsView: View {
    // Core behavior
    @AppStorage(AppConstants.isAppPersistenceEnabledKey) private var isAppPersistenceEnabled: Bool = false
    @AppStorage(AppConstants.showPinBorderKey) private var showPinBorder: Bool = true
    @AppStorage(AppConstants.hideMenuBarIconKey) private var hideMenuBarIcon: Bool = false

    // Personal preferences
    @AppStorage(AppConstants.defaultPinnedOpacityKey) private var defaultPinnedOpacity: Double = AppConstants.defaultPinnedOpacityValue
    @AppStorage(AppConstants.defaultOverlayOpacityKey) private var defaultOverlayOpacity: Double = AppConstants.defaultOverlayOpacityValue
    @AppStorage(AppConstants.defaultOverlayCornerKey) private var defaultOverlayCorner: String = AppConstants.defaultOverlayCornerValue
    @AppStorage(AppConstants.overlayFrameRateKey) private var overlayFrameRate: Int = AppConstants.defaultOverlayFrameRateValue
    @AppStorage(AppConstants.overlayShowsCursorKey) private var overlayShowsCursor: Bool = false
    @AppStorage(AppConstants.overlayFollowsAllSpacesKey) private var overlayFollowsAllSpaces: Bool = true
    @AppStorage(AppConstants.pinBorderWidthKey) private var pinBorderWidth: Double = AppConstants.defaultPinBorderWidthValue
    @AppStorage(AppConstants.pinBorderOpacityKey) private var pinBorderOpacity: Double = AppConstants.defaultPinBorderOpacityValue
    @AppStorage(AppConstants.showPinNotificationsKey) private var showPinNotifications: Bool = true
    @AppStorage(AppConstants.showPinnedNameInMenuBarKey) private var showPinnedNameInMenuBar: Bool = true

    @StateObject private var themeManager = ThemeManager.shared

    var body: some View {
        generalTabView()
            .frame(minWidth: 560, minHeight: 600)
            .background(Color(NSColor.windowBackgroundColor))
            .preferredColorScheme(themeManager.themeMode.colorScheme)
    }

    // MARK: - General Tab
    private func generalTabView() -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                headerSection(
                    title: AppConstants.appName,
                    subtitle: "Customize shortcuts, personal preferences, behavior, and appearance"
                )

                VStack(spacing: 20) {
                    shortcutsSection()
                    personalPreferencesSection()
                    behaviorSection()
                    startupSection()
                    appearanceSection()
                }

                Spacer(minLength: 20)
            }
            .padding(28)
        }
    }

    // MARK: - Header Section
    private func headerSection(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundColor(themeManager.accentColor)

            Text(subtitle)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.secondary)
        }
    }

    // MARK: - Shortcuts Section
    private func shortcutsSection() -> some View {
        settingsCard {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    sectionTitle("Keyboard Shortcuts", icon: "command")
                    Spacer()
                    Button(action: {
                        KeyboardShortcuts.reset(KeyboardShortcuts.Name.allShortcuts)
                    }) {
                        Label("Reset Defaults", systemImage: "arrow.counterclockwise")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(themeManager.accentColor)
                    }
                    .buttonStyle(.plain)
                    .help("Reset all shortcuts to their default key combinations")
                }

                VStack(alignment: .leading, spacing: 14) {
                    shortcutRow(
                        title: "Pin / Unpin Active Window",
                        subtitle: "Keep the focused window floating above other apps (requires Accessibility + Screen Recording)",
                        name: .togglePinActiveWindow
                    )

                    Divider().background(Color.secondary.opacity(0.2))

                    shortcutRow(
                        title: "Toggle Floating Overlay (PiP)",
                        subtitle: "Float a scrollable, resizable live preview of the active window",
                        name: .toggleFloatingOverlay
                    )

                    Divider().background(Color.secondary.opacity(0.2))

                    shortcutRow(
                        title: "Float App Region (Crop)",
                        subtitle: "Drag a crosshair selection (like ⌘⇧4) to float that region of the app window",
                        name: .toggleRegionOverlay
                    )

                    Divider().background(Color.secondary.opacity(0.2))

                    shortcutRow(
                        title: "Hide / Show Floating Overlays",
                        subtitle: "Temporarily hide or restore all floating overlays at once",
                        name: .toggleOverlayVisibility
                    )

                    Divider().background(Color.secondary.opacity(0.2))

                    shortcutRow(
                        title: "Open App Picker",
                        subtitle: "Open the searchable popup to choose an application",
                        name: .openAppPicker
                    )

                    Divider().background(Color.secondary.opacity(0.2))

                    shortcutRow(
                        title: "Unpin All Windows",
                        subtitle: "Unpin every pinned window and close all floating overlays",
                        name: .unpinAllWindows
                    )

                    Divider().background(Color.secondary.opacity(0.2))

                    shortcutRow(
                        title: "Open Settings",
                        subtitle: "Open this window anytime (useful when the menu bar icon is hidden)",
                        name: .openSettings
                    )
                }
            }
        }
    }

    private func shortcutRow(title: String, subtitle: String, name: KeyboardShortcuts.Name) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.primary)

                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }

            Spacer()

            KeyboardShortcuts.Recorder("", name: name)
                .accentColor(themeManager.accentColor)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Set shortcut for \(title)")
    }

    // MARK: - Personal Preferences Section
    private func personalPreferencesSection() -> some View {
        settingsCard {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    sectionTitle("Personal Preferences", icon: "slider.horizontal.3")
                    Spacer()
                    Button(action: resetPersonalPreferences) {
                        Label("Reset Preferences", systemImage: "arrow.counterclockwise")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(themeManager.accentColor)
                    }
                    .buttonStyle(.plain)
                    .help("Restore all personal preferences to their default values")
                }

                // Default Pinned Window Opacity (3% - 100%)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Pinned Window Opacity (Default)")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(.primary)
                            Text("Standard opacity for pinned windows (3%–100%). Also updates active pins; adjust individually in the menu bar")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Text("\(Int(round(defaultPinnedOpacity * 100)))%")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundColor(themeManager.accentColor)
                    }

                    Slider(value: $defaultPinnedOpacity, in: AppConstants.minWindowOpacityValue...1.0, step: 0.01)
                        .accentColor(themeManager.accentColor)
                }

                Divider().background(Color.secondary.opacity(0.2))

                // Default Overlay Opacity (3% - 100%)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Default Floating Overlay Opacity")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(.primary)
                            Text("Initial transparency when floating a new window or cropped region (3%–100%)")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Text("\(Int(round(defaultOverlayOpacity * 100)))%")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundColor(themeManager.accentColor)
                    }

                    Slider(value: $defaultOverlayOpacity, in: AppConstants.minWindowOpacityValue...1.0, step: 0.01)
                        .accentColor(themeManager.accentColor)
                }

                Divider().background(Color.secondary.opacity(0.2))

                // Default Overlay Corner
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Default Overlay Corner")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.primary)
                        Text("Where newly floated window overlays appear on screen")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Picker("", selection: $defaultOverlayCorner) {
                        ForEach(OverlayCorner.allCases) { corner in
                            Text(corner.rawValue).tag(corner.rawValue)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 140)
                }

                Divider().background(Color.secondary.opacity(0.2))

                // Overlay Frame Rate
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Floating Overlay Frame Rate")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.primary)
                        Text("Higher FPS is smoother for video; lower FPS uses less CPU")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Picker("", selection: $overlayFrameRate) {
                        Text("15 fps (Low CPU)").tag(15)
                        Text("30 fps (Balanced)").tag(30)
                        Text("60 fps (Smooth)").tag(60)
                    }
                    .pickerStyle(.menu)
                    .frame(width: 155)
                }

                Divider().background(Color.secondary.opacity(0.2))

                // Show Cursor in Floating Overlays
                preferenceToggleRow(
                    title: "Show Cursor in Floating Overlays",
                    subtitle: "Include the mouse pointer inside live PiP and region captures",
                    isOn: $overlayShowsCursor
                )

                Divider().background(Color.secondary.opacity(0.2))

                // Default Spaces behavior for pinned windows & overlays
                preferenceToggleRow(
                    title: "Follow Across All Spaces by Default",
                    subtitle: "Pinned windows and floating overlays follow you between macOS Desktops (can still be toggled individually in the menu bar)",
                    isOn: $overlayFollowsAllSpaces
                )

                Divider().background(Color.secondary.opacity(0.2))

                // Subtle Pin Border Thickness & Opacity
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Pin Border Thickness")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(.primary)
                            Text("Adjust how thin or visible the light-blue pin outline is")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Text(String(format: "%.1f pt", pinBorderWidth))
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundColor(themeManager.accentColor)
                    }

                    Slider(value: $pinBorderWidth, in: 1.0...3.0, step: 0.25)
                        .accentColor(themeManager.accentColor)
                        .disabled(!showPinBorder)
                        .opacity(showPinBorder ? 1.0 : 0.45)

                    HStack {
                        Text("Pin Border Opacity")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.primary)
                        Spacer()
                        Text("\(Int(round(pinBorderOpacity * 100)))%")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundColor(themeManager.accentColor)
                    }

                    Slider(value: $pinBorderOpacity, in: 0.20...0.90, step: 0.05)
                        .accentColor(themeManager.accentColor)
                        .disabled(!showPinBorder)
                        .opacity(showPinBorder ? 1.0 : 0.45)
                }

                Divider().background(Color.secondary.opacity(0.2))

                // Show Pin / Unpin Notification Toast
                preferenceToggleRow(
                    title: "Show Pin / Unpin Notification Popup",
                    subtitle: "Display the brief center-screen confirmation when pinning or unpinning",
                    isOn: $showPinNotifications
                )

                Divider().background(Color.secondary.opacity(0.2))

                // Show Pinned App Name in Menu Bar
                preferenceToggleRow(
                    title: "Show Pinned App Name in Menu Bar",
                    subtitle: "Display the active app name or pin count next to the menu bar icon",
                    isOn: $showPinnedNameInMenuBar
                )
            }
        }
    }

    private func preferenceToggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.primary)

                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }

            Spacer()

            Toggle("", isOn: isOn)
                .toggleStyle(SwitchToggleStyle())
                .scaleEffect(0.8)
                .accentColor(themeManager.accentColor)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }

    private func resetPersonalPreferences() {
        defaultPinnedOpacity = AppConstants.defaultPinnedOpacityValue
        defaultOverlayOpacity = AppConstants.defaultOverlayOpacityValue
        defaultOverlayCorner = AppConstants.defaultOverlayCornerValue
        overlayFrameRate = AppConstants.defaultOverlayFrameRateValue
        overlayShowsCursor = false
        overlayFollowsAllSpaces = true
        pinBorderWidth = AppConstants.defaultPinBorderWidthValue
        pinBorderOpacity = AppConstants.defaultPinBorderOpacityValue
        showPinNotifications = true
        showPinnedNameInMenuBar = true
    }

    // MARK: - Behavior Section
    private func behaviorSection() -> some View {
        settingsCard {
            VStack(alignment: .leading, spacing: 16) {
                sectionTitle("Behavior", icon: "gearshape.2")

                preferenceToggleRow(
                    title: "Subtle Pin Border",
                    subtitle: "Show a very subtle light-blue border around pinned windows",
                    isOn: $showPinBorder
                )

                Divider().background(Color.secondary.opacity(0.2))

                preferenceToggleRow(
                    title: "Hide Menu Bar Icon",
                    subtitle: "Hide the pin icon from the menu bar. Reopen Settings anytime via the Open Settings shortcut or by launching the app again.",
                    isOn: $hideMenuBarIcon
                )

                Divider().background(Color.secondary.opacity(0.2))

                preferenceToggleRow(
                    title: "Persist Last Pinned App",
                    subtitle: "Remember pinned windows after app restart",
                    isOn: $isAppPersistenceEnabled
                )
            }
        }
    }

    // MARK: - Startup Section
    private func startupSection() -> some View {
        settingsCard {
            VStack(alignment: .leading, spacing: 16) {
                sectionTitle("Startup", icon: "power")

                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Launch at Login")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(.primary)

                        Text("Automatically start \(AppConstants.appName) when you log in")
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    LaunchAtLogin.Toggle()
                        .scaleEffect(0.8)
                        .accentColor(themeManager.accentColor)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Launch \(AppConstants.appName) at login")
            }
        }
    }

    // MARK: - Appearance Section
    private func appearanceSection() -> some View {
        settingsCard {
            VStack(alignment: .leading, spacing: 20) {
                sectionTitle("Appearance", icon: "paintbrush")

                VStack(alignment: .leading, spacing: 12) {
                    Text("Theme Mode")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.primary)

                    HStack(spacing: 12) {
                        ForEach(ThemeMode.allCases, id: \.rawValue) { mode in
                            themeButton(mode: mode)
                        }
                        Spacer()
                    }
                    .accessibilityLabel("Select theme mode")
                }

                Divider()
                    .background(Color.secondary.opacity(0.3))

                accentColorSection()
            }
        }
    }

    // MARK: - Theme Button
    private func themeButton(mode: ThemeMode) -> some View {
        Button(action: {
            withAnimation(.easeInOut(duration: 0.2)) {
                themeManager.selectedThemeMode = mode
            }
        }) {
            HStack(spacing: 6) {
                Image(systemName: themeIcon(for: mode))
                    .font(.system(size: 12, weight: .medium))

                Text(mode.rawValue)
                    .font(.system(size: 13, weight: .medium))
            }
            .foregroundColor(themeManager.selectedThemeMode == mode ? .white : themeManager.accentColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(themeManager.selectedThemeMode == mode ? themeManager.accentColor : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(themeManager.accentColor.opacity(0.5), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel("\(mode.rawValue) theme")
    }

    // MARK: - Accent Color Section
    private func accentColorSection() -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Accent Color")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.primary)

            LazyVGrid(
                columns: Array(repeating: GridItem(.fixed(36), spacing: 10), count: 6),
                spacing: 10
            ) {
                ForEach(Colors.accentColors, id: \.hex) { color in
                    colorButton(color: color)
                }
            }
        }
    }

    // MARK: - Color Button
    private func colorButton(color: (name: String, hex: String)) -> some View {
        Button(action: {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                themeManager.setAccentColor(hex: color.hex)
            }
        }) {
            Circle()
                .fill(Color(hex: color.hex) ?? .blue)
                .frame(width: 28, height: 28)
                .overlay(
                    Circle()
                        .stroke(Color.white, lineWidth: 2)
                        .opacity(themeManager.selectedAccentColorHex == color.hex ? 1 : 0)
                        .scaleEffect(themeManager.selectedAccentColorHex == color.hex ? 1.3 : 1)
                        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: themeManager.selectedAccentColorHex)
                )
                .scaleEffect(themeManager.selectedAccentColorHex == color.hex ? 1.1 : 1)
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel("Select \(color.name)")
        .accessibilityHint("Tap to set \(color.name) as the accent color")
    }

    // MARK: - Helper Views
    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack {
            content()
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(NSColor.controlBackgroundColor))
                .shadow(color: Color.black.opacity(0.05), radius: 2, x: 0, y: 1)
        )
    }

    private func sectionTitle(_ title: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(themeManager.accentColor)

            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(.primary)
        }
    }

    // MARK: - Helper Functions
    private func themeIcon(for mode: ThemeMode) -> String {
        switch mode {
        case .light:
            return "sun.max"
        case .dark:
            return "moon"
        default:
            return "circle.lefthalf.filled"
        }
    }
}

struct SettingsView_Previews: PreviewProvider {
    static var previews: some View {
        SettingsView()
    }
}

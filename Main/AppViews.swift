import SwiftUI
import AppKit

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

// MARK: - Menu Bar Opacity Slider View
final class MenuOpacitySliderView: NSView {
    private let titleLabel: NSTextField
    private let slider: NSSlider
    private let valueLabel: NSTextField
    private let onChange: (Double) -> Void

    init(initialOpacity: Double, onChange: @escaping (Double) -> Void) {
        let clamped = max(AppConstants.minWindowOpacityValue, min(initialOpacity, 1.0))
        self.onChange = onChange

        self.titleLabel = NSTextField(labelWithString: "Opacity")
        self.titleLabel.font = NSFont.menuFont(ofSize: 13)
        self.titleLabel.textColor = .labelColor

        self.slider = NSSlider(
            value: clamped,
            minValue: AppConstants.minWindowOpacityValue,
            maxValue: 1.0,
            target: nil,
            action: nil
        )
        self.slider.isContinuous = true
        self.slider.controlSize = .small

        self.valueLabel = NSTextField(labelWithString: "\(Int(round(clamped * 100)))%")
        self.valueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        self.valueLabel.textColor = .secondaryLabelColor
        self.valueLabel.alignment = .right

        super.init(frame: NSRect(x: 0, y: 0, width: 244, height: 32))

        self.slider.target = self
        self.slider.action = #selector(sliderValueChanged(_:))

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        slider.translatesAutoresizingMaskIntoConstraints = false
        valueLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(titleLabel)
        addSubview(slider)
        addSubview(valueLabel)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.widthAnchor.constraint(equalToConstant: 52),

            slider.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 6),
            slider.centerYAnchor.constraint(equalTo: centerYAnchor),

            valueLabel.leadingAnchor.constraint(equalTo: slider.trailingAnchor, constant: 8),
            valueLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            valueLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            valueLabel.widthAnchor.constraint(equalToConstant: 36)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func sliderValueChanged(_ sender: NSSlider) {
        let clamped = max(AppConstants.minWindowOpacityValue, min(sender.doubleValue, 1.0))
        valueLabel.stringValue = "\(Int(round(clamped * 100)))%"
        onChange(clamped)
    }
}


import Foundation
import KeyboardShortcuts

enum OverlayCorner: String, CaseIterable, Identifiable {
    case topRight = "Top Right"
    case topLeft = "Top Left"
    case bottomRight = "Bottom Right"
    case bottomLeft = "Bottom Left"

    var id: String { rawValue }
}

enum AppConstants {
    static let appName = "AlwaysOnTop (reworked)"

    // Core behavior keys
    static let showPinBorderKey = "showPinBorder"
    static let hideMenuBarIconKey = "hideMenuBarIcon"
    static let isAppPersistenceEnabledKey = "isAppPersistenceEnabled"
    static let lastPinnedAppBundleIDKey = "lastPinnedAppBundleID"

    // Personal preference keys
    static let defaultPinnedOpacityKey = "defaultPinnedOpacity"
    static let defaultOverlayOpacityKey = "defaultOverlayOpacity"
    static let defaultOverlayCornerKey = "defaultOverlayCorner"
    static let overlayFrameRateKey = "overlayFrameRate"
    static let overlayShowsCursorKey = "overlayShowsCursor"
    static let overlayFollowsAllSpacesKey = "overlayFollowsAllSpacesByDefault"
    static let pinBorderWidthKey = "pinBorderWidth"
    static let pinBorderOpacityKey = "pinBorderOpacity"
    static let showPinNotificationsKey = "showPinNotifications"
    static let showPinnedNameInMenuBarKey = "showPinnedNameInMenuBar"

    // Default values
    static let minWindowOpacityValue: Double = 0.03
    static let defaultPinnedOpacityValue: Double = 1.0
    static let defaultOverlayOpacityValue: Double = 1.0
    static let defaultOverlayCornerValue: String = OverlayCorner.topRight.rawValue
    static let defaultOverlayFrameRateValue: Int = 30
    static let defaultPinBorderWidthValue: Double = 1.5
    static let defaultPinBorderOpacityValue: Double = 0.52

    static func registerDefaults(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            showPinBorderKey: true,
            hideMenuBarIconKey: false,
            isAppPersistenceEnabledKey: false,
            defaultPinnedOpacityKey: defaultPinnedOpacityValue,
            defaultOverlayOpacityKey: defaultOverlayOpacityValue,
            defaultOverlayCornerKey: defaultOverlayCornerValue,
            overlayFrameRateKey: defaultOverlayFrameRateValue,
            overlayShowsCursorKey: false,
            overlayFollowsAllSpacesKey: true,
            pinBorderWidthKey: defaultPinBorderWidthValue,
            pinBorderOpacityKey: defaultPinBorderOpacityValue,
            showPinNotificationsKey: true,
            showPinnedNameInMenuBarKey: true
        ])
    }
}

extension KeyboardShortcuts.Name {
    static let togglePinActiveWindow = Self(
        "togglePinActiveWindow",
        default: .init(.p, modifiers: [.control, .option])
    )
    static let toggleFloatingOverlay = Self(
        "toggleFloatingOverlay",
        default: .init(.o, modifiers: [.control, .option])
    )
    static let toggleRegionOverlay = Self(
        "toggleRegionOverlay",
        default: .init(.r, modifiers: [.control, .option])
    )
    static let toggleOverlayVisibility = Self(
        "toggleOverlayVisibility",
        default: .init(.h, modifiers: [.control, .option])
    )
    static let openAppPicker = Self(
        "openAppPicker",
        default: .init(.a, modifiers: [.control, .option])
    )
    static let unpinAllWindows = Self(
        "unpinAllWindows",
        default: .init(.u, modifiers: [.control, .option])
    )
    static let openSettings = Self(
        "openSettings",
        default: .init(.comma, modifiers: [.control, .option])
    )

    static let allShortcuts: [Self] = [
        .togglePinActiveWindow,
        .toggleFloatingOverlay,
        .toggleRegionOverlay,
        .toggleOverlayVisibility,
        .openAppPicker,
        .unpinAllWindows,
        .openSettings
    ]
}

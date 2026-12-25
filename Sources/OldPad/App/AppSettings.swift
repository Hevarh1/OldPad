import Foundation
import Carbon

struct GridPreset: Equatable, Identifiable {
    let columns: Int
    let rows: Int
    var id: String { "\(columns)x\(rows)" }
    var title: String { "\(columns) × \(rows)" }
    var itemsPerPage: Int { columns * rows }

    static let all: [GridPreset] = [
        GridPreset(columns: 6, rows: 4),
        GridPreset(columns: 7, rows: 5),
        GridPreset(columns: 8, rows: 5),
        GridPreset(columns: 9, rows: 6)
    ]
}

enum HotCornerPosition: String, CaseIterable, Identifiable {
    case none
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "Disabled"
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        }
    }
}

enum HotKeyPreset: String, CaseIterable, Identifiable {
    case f4
    case optionSpace
    case commandSpace
    case controlOptionL
    case commandShiftL

    var id: String { rawValue }

    var title: String {
        switch self {
        case .f4: return "F4"
        case .optionSpace: return "⌥ Space"
        case .commandSpace: return "⌘ Space"
        case .controlOptionL: return "⌃ ⌥ L"
        case .commandShiftL: return "⌘ ⇧ L"
        }
    }

    var keyCode: UInt32 {
        switch self {
        case .f4: return UInt32(kVK_F4)
        case .optionSpace: return UInt32(kVK_Space)
        case .commandSpace: return UInt32(kVK_Space)
        case .controlOptionL: return UInt32(kVK_ANSI_L)
        case .commandShiftL: return UInt32(kVK_ANSI_L)
        }
    }

    var modifiers: UInt32 {
        switch self {
        case .f4: return 0
        case .optionSpace: return UInt32(optionKey)
        case .commandSpace: return UInt32(cmdKey)
        case .controlOptionL: return UInt32(controlKey | optionKey)
        case .commandShiftL: return UInt32(cmdKey | shiftKey)
        }
    }
}

final class AppSettings {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    static let didChangeNotification = Notification.Name("LaunchPadSettingsDidChange")
    static let changeKindUserInfoKey = "changeKind"

    enum ChangeKind {
        case grid
        case triggers
        case appearance
        case icons
        case badges
        case runningIndicators
        case hiddenApps
        case menuBar
        case all
    }

    private enum Keys {
        static let columns = "grid.columns"
        static let rows = "grid.rows"
        static let hotKey = "trigger.hotkey"
        static let hotCorner = "trigger.hotCorner"
        static let blurRadius = "appearance.blurRadius"
        static let backdropDim = "appearance.backdropDim"
        static let showAppLabels = "appearance.showAppLabels"
        static let showNotificationBadges = "appearance.showNotificationBadges"
        static let showRunningIndicators = "appearance.showRunningIndicators"
        static let hiddenAppIDs = "apps.hiddenIDs"
        static let showMenuBarIcon = "general.showMenuBarIcon"
        static let pinchGestureEnabled = "trigger.pinchGestureEnabled"
    }

    var columns: Int {
        get {
            let value = defaults.integer(forKey: Keys.columns)
            return (4...12).contains(value) ? value : 7
        }
        set {
            defaults.set(newValue, forKey: Keys.columns)
            notify(.grid)
        }
    }

    var rows: Int {
        get {
            let value = defaults.integer(forKey: Keys.rows)
            return (3...8).contains(value) ? value : 5
        }
        set {
            defaults.set(newValue, forKey: Keys.rows)
            notify(.grid)
        }
    }

    func setGrid(columns: Int, rows: Int) {
        defaults.set(columns, forKey: Keys.columns)
        defaults.set(rows, forKey: Keys.rows)
        notify(.grid)
    }

    var itemsPerPage: Int {
        columns * rows
    }

    var hotKeyPreset: HotKeyPreset {
        get {
            if let raw = defaults.string(forKey: Keys.hotKey),
               let preset = HotKeyPreset(rawValue: raw) {
                return preset
            }
            return .optionSpace
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.hotKey)
            notify(.triggers)
        }
    }

    var hotCorner: HotCornerPosition {
        get {
            if let raw = defaults.string(forKey: Keys.hotCorner),
               let corner = HotCornerPosition(rawValue: raw) {
                return corner
            }
            return .none
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.hotCorner)
            notify(.triggers)
        }
    }

    var blurRadius: Double {
        get {
            if defaults.object(forKey: Keys.blurRadius) == nil { return 76.8 }
            return max(12.0, min(84.0, defaults.double(forKey: Keys.blurRadius)))
        }
        set {
            defaults.set(max(12.0, min(84.0, newValue)), forKey: Keys.blurRadius)
            notify(.appearance)
        }
    }

    var backdropDim: Double {
        get {
            if defaults.object(forKey: Keys.backdropDim) == nil { return 0.54 }
            return max(0.0, min(0.60, defaults.double(forKey: Keys.backdropDim)))
        }
        set {
            defaults.set(max(0.0, min(0.60, newValue)), forKey: Keys.backdropDim)
            notify(.appearance)
        }
    }

    var showAppLabels: Bool {
        get {
            if defaults.object(forKey: Keys.showAppLabels) == nil { return true }
            return defaults.bool(forKey: Keys.showAppLabels)
        }
        set {
            defaults.set(newValue, forKey: Keys.showAppLabels)
            notify(.icons)
        }
    }

    var showNotificationBadges: Bool {
        get {
            if defaults.object(forKey: Keys.showNotificationBadges) == nil { return true }
            return defaults.bool(forKey: Keys.showNotificationBadges)
        }
        set {
            defaults.set(newValue, forKey: Keys.showNotificationBadges)
            notify(.badges)
        }
    }

    var showRunningIndicators: Bool {
        get {
            if defaults.object(forKey: Keys.showRunningIndicators) == nil { return true }
            return defaults.bool(forKey: Keys.showRunningIndicators)
        }
        set {
            defaults.set(newValue, forKey: Keys.showRunningIndicators)
            notify(.runningIndicators)
        }
    }

    var hiddenAppIDs: Set<String> {
        get {
            let list = defaults.stringArray(forKey: Keys.hiddenAppIDs) ?? []
            return Set(list)
        }
        set {
            defaults.set(Array(newValue).sorted(), forKey: Keys.hiddenAppIDs)
            notify(.hiddenApps)
        }
    }

    func hideApp(id: String) {
        var ids = hiddenAppIDs
        if ids.insert(id).inserted {
            hiddenAppIDs = ids
        }
    }

    func unhideApp(id: String) {
        var ids = hiddenAppIDs
        if ids.remove(id) != nil {
            hiddenAppIDs = ids
        }
    }

    func unhideAllApps() {
        if !hiddenAppIDs.isEmpty {
            hiddenAppIDs = []
        }
    }

    var showMenuBarIcon: Bool {
        get {
            if defaults.object(forKey: Keys.showMenuBarIcon) == nil { return true }
            return defaults.bool(forKey: Keys.showMenuBarIcon)
        }
        set {
            defaults.set(newValue, forKey: Keys.showMenuBarIcon)
            notify(.menuBar)
        }
    }

    var pinchGestureEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.pinchGestureEnabled) == nil { return true }
            return defaults.bool(forKey: Keys.pinchGestureEnabled)
        }
        set {
            defaults.set(newValue, forKey: Keys.pinchGestureEnabled)
            notify(.triggers)
        }
    }

    private func notify(_ kind: ChangeKind) {
        NotificationCenter.default.post(
            name: Self.didChangeNotification,
            object: self,
            userInfo: [Self.changeKindUserInfoKey: kind]
        )
    }
}

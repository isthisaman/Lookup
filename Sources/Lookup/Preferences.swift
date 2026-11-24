import Foundation

/// App-wide settings, stored in UserDefaults.
@MainActor
enum Preferences {
    enum TabPosition: String {
        case side, top
    }

    /// Posted when `tabPosition` or `tabsHidden` changes.
    static let didChange = Notification.Name("LookupPreferencesDidChange")

    private static var defaults: UserDefaults { .standard }

    /// Where the tab bar goes: a sidebar (vertical tabs) or a strip on top (horizontal tabs).
    static var tabPosition: TabPosition {
        get { TabPosition(rawValue: defaults.string(forKey: "tabPosition") ?? "") ?? .side }
        set { defaults.set(newValue.rawValue, forKey: "tabPosition"); changed() }
    }

    static var tabsHidden: Bool {
        get { defaults.bool(forKey: "tabsHidden") }
        set { defaults.set(newValue, forKey: "tabsHidden"); changed() }
    }

    /// Seconds the sidebar / tab bar takes to slide in or out when shown or hidden (0 = instant).
    static var tabBarAnimationDuration: Double {
        get { defaults.object(forKey: "tabBarAnimationDuration") as? Double ?? 0.25 }
        set { defaults.set(newValue, forKey: "tabBarAnimationDuration") }
    }

    /// Width of the tab sidebar, in points.
    static var sidebarWidth: Double {
        get { let width = defaults.double(forKey: "sidebarWidth"); return width > 0 ? width : 220 }
        set { defaults.set(newValue, forKey: "sidebarWidth") }
    }

    private static func changed() {
        NotificationCenter.default.post(name: didChange, object: nil)
    }
}

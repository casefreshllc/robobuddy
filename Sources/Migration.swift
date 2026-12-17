// On first launch Robobuddy imports the settings of the two apps it replaces, so your
// shortcuts, rules and file types carry over without setting anything up again.
// They're read from the old apps' saved preferences; nothing in them is changed.

import AppKit

enum Migration {
    static let launchKeyID = "com.casefresh.launchkey"
    static let switchboardID = "com.casefresh.switchboard"

    private static func value(_ key: String, _ domain: String) -> Any? {
        let d = domain as CFString
        CFPreferencesAppSynchronize(d)
        return CFPreferencesCopyAppValue(key as CFString, d)
    }

    static func launchKey() -> (bindings: [AppBinding], toggleHides: Bool)? {
        guard AppInfo.env("ROBOBUDDY_SELF_TEST") == nil,
              let data = value("bindings", launchKeyID) as? Data,
              let bindings = try? JSONDecoder().decode([AppBinding].self, from: data)
        else { return nil }
        let toggle = (value("toggleHides", launchKeyID) as? Bool) ?? true
        return (bindings, toggle)
    }

    static func switchboard() -> SwitchboardSaved? {
        guard AppInfo.env("ROBOBUDDY_SELF_TEST") == nil,
              let data = value("SwitchboardSettings.v1", switchboardID) as? Data
        else { return nil }
        return try? JSONDecoder().decode(SwitchboardSaved.self, from: data)
    }

    /// The old apps, if they're still running.
    static func runningOldApps() -> [NSRunningApplication] {
        AppInfo.retiredBundleIDs.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
    }
}

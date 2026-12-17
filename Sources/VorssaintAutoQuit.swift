// Compatibility with Vorssaint's "Auto Quit" feature
// (https://github.com/vorssaintapp/vorssaint-utils).
//
// Vorssaint quits an app when its last window closes, but it deliberately
// ignores apps that are merely hidden. LaunchKey's "press again" toggle hides
// the app, so Vorssaint never sees a close. To match, Robobuddy reads
// Vorssaint's own saved settings and, when Vorssaint would quit the app,
// quits it itself (a normal quit, so "save changes?" prompts still appear).
//
// The rules below mirror Vorssaint's AutoQuitSupport.isQuitExempt.

import Cocoa

enum VorssaintAutoQuit {
    /// Release and developer builds of Vorssaint.
    static let bundleIDs = ["com.vorssaint.utils", "com.vorssaint.utils.dev"]

    /// Apps Vorssaint never auto-quits, whatever its exception list says.
    static let mandatoryExceptions = ["com.apple.finder", "com.apple.mobilephone"]

    private static let parallelsHost = "com.parallels.desktop.console"
    private static let parallelsGuestPrefix = "com.parallels.winapp."

    struct Settings: Equatable {
        var enabled: Bool
        var exceptions: [String]
        var dockApps: [String]
    }

    /// Vorssaint's Auto Quit settings, or nil when Vorssaint isn't running
    /// (nothing auto-quits then).
    static func currentSettings() -> Settings? {
        for id in bundleIDs where !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty {
            return read(domain: id)
        }
        return nil
    }

    /// Reads Vorssaint's saved preferences fresh from disk.
    static func read(domain: String) -> Settings {
        let d = domain as CFString
        CFPreferencesAppSynchronize(d)
        func value(_ key: String) -> Any? { CFPreferencesCopyAppValue(key as CFString, d) }
        // Auto Quit is installed by default in Vorssaint, but switched off by default.
        let installed = (value("featureAvailable.autoQuit") as? Bool) ?? true
        let switchedOn = (value("autoQuitEnabled") as? Bool) ?? false
        return Settings(enabled: installed && switchedOn,
                        exceptions: (value("autoQuitExceptions") as? [String]) ?? [],
                        dockApps: (value("autoQuitDockApps") as? [String]) ?? [])
    }

    /// True when Vorssaint would quit this app once its last window closed.
    static func wouldQuit(_ app: NSRunningApplication, settings: Settings?) -> Bool {
        guard let s = settings, s.enabled else { return false }
        return !isExempt(bundleID: app.bundleIdentifier,
                         bundleURL: app.bundleURL,
                         isInDock: app.activationPolicy == .regular,
                         settings: s)
    }

    static func isExempt(bundleID: String?, bundleURL: URL?, isInDock: Bool, settings s: Settings) -> Bool {
        // Vorssaint only manages normal Dock apps.
        if !isInDock { return true }

        let exceptions = mandatoryExceptions + s.exceptions
        if let id = bundleID {
            if exceptions.contains(id) { return true }
            if id.hasPrefix(parallelsGuestPrefix) && exceptions.contains(parallelsHost) { return true }
        }

        // An exception for an app also covers helper apps bundled inside it.
        if var url = bundleURL?.standardizedFileURL.deletingLastPathComponent() {
            while url.path != "/" {
                if url.pathExtension.caseInsensitiveCompare("app") == .orderedSame,
                   let outer = Bundle(url: url)?.bundleIdentifier, exceptions.contains(outer) {
                    return true
                }
                let parent = url.deletingLastPathComponent()
                if parent == url { break }
                url = parent
            }
        }

        // Background-only and menu bar apps are left alone unless chosen in Vorssaint.
        if let url = bundleURL, let bundle = Bundle(url: url) {
            if flag("LSBackgroundOnly", bundle) { return true }
            let allowed = bundleID.map { s.dockApps.contains($0) } ?? false
            if flag("LSUIElement", bundle) && (!allowed || !isInDock) { return true }
        }
        return false
    }

    private static func flag(_ key: String, _ bundle: Bundle) -> Bool {
        (bundle.object(forInfoDictionaryKey: key) as? NSNumber)?.boolValue
            ?? (bundle.object(forInfoDictionaryKey: key) as? NSString)?.boolValue
            ?? false
    }
}

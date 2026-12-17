// Things every part of Robobuddy uses: the app's name and version, alerts,
// Open at Login, and small helpers for working with other apps.

import AppKit
import ServiceManagement
import UniformTypeIdentifiers

enum AppInfo {
    static let name = "Robobuddy"
    /// Releases (and latest.json for 1-click updates) live on this repository.
    static let updatesRepo = "casefreshllc/robobuddy"

    static var version: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.0.0"
    }

    static func env(_ key: String) -> String? {
        let v = ProcessInfo.processInfo.environment[key]
        return (v?.isEmpty ?? true) ? nil : v
    }

    /// The apps Robobuddy replaces. Their settings are imported on first launch, and they
    /// are never treated as a "real" app to hand files to.
    static let retiredBundleIDs = ["com.casefresh.switchboard", "com.casefresh.launchkey"]
}

/// An error with a message meant for people.
struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Alerts {
    static func show(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    /// Asks a yes/no question. Returns true for the first button.
    static func confirm(_ title: String, _ text: String, yes: String, no: String = "Cancel") -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: yes)
        a.addButton(withTitle: no)
        return a.runModal() == .alertFirstButtonReturn
    }
}

enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            Alerts.show("Couldn't change Open at Login",
                        "Move Robobuddy into your Applications folder and try again. You can also add it in System Settings → General → Login Items.\n\n\(error.localizedDescription)")
        }
    }
}

/// Helpers for other apps on the Mac (picking one, its name and icon).
enum AppRef {
    static func exists(_ path: String) -> Bool {
        !path.isEmpty && FileManager.default.fileExists(atPath: path)
    }

    /// Robobuddy itself, or one of the old apps it replaces.
    static func isSelf(_ url: URL) -> Bool {
        if url.standardizedFileURL.path == Bundle.main.bundleURL.standardizedFileURL.path { return true }
        if let id = Bundle(url: url)?.bundleIdentifier {
            if id == Bundle.main.bundleIdentifier || AppInfo.retiredBundleIDs.contains(id) { return true }
        }
        return false
    }

    /// An app we can actually hand files to (exists, and isn't Robobuddy or an app it replaced).
    static func usable(_ path: String) -> Bool {
        exists(path) && !isSelf(URL(fileURLWithPath: path))
    }

    static func name(_ path: String) -> String {
        ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    static func icon(_ path: String) -> NSImage {
        NSWorkspace.shared.icon(forFile: path)
    }

    static func chooseApp(message: String) -> String? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.prompt = "Choose"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}

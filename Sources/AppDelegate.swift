// The menu bar icon, its panel, the Settings window, and the wiring between features.

import AppKit
import SwiftUI
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var settingsWindow: NSWindow?
    private let firstLaunchKey = "robobuddy.hasLaunched"
    private var isSelfTest: Bool { AppInfo.env("ROBOBUDDY_SELF_TEST") != nil }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        buildStatusItem()
        buildPopover()

        // LaunchKey: hotkeys work all the time, whatever the panel is showing.
        HotKeyManager.shared.onPress = { id in
            guard !ShortcutRecorder.shared.isRecording, let b = LaunchKeyStore.shared.binding(id) else { return }
            Launcher.launch(b)
        }
        let launchKey = LaunchKeyStore.shared
        let switchboard = SwitchboardStore.shared
        // Spawnpoint: watches for apps opening (no prompts during the build's self-test).
        Spawnpoint.shared.start(askIfNeeded: !isSelfTest)
        // Lights Out: watches the lid (never turns anything off during the build's self-test).
        LightsOut.shared.start(acts: !isSelfTest)

        if isSelfTest {
            launchKey.applyHotkeys()
            SelfTest.run(app: self)
            return
        }

        if !UserDefaults.standard.bool(forKey: firstLaunchKey) {
            UserDefaults.standard.set(true, forKey: firstLaunchKey)
            firstLaunch(importedKeys: launchKey.importedFromLaunchKey, importedRules: switchboard.importedFromSwitchboard)
        } else {
            launchKey.applyHotkeys()
            warnAboutTakenShortcuts()
        }
        UpdateController.shared.start()
    }

    /// First launch: take over from LaunchKey and Switchboard, start at login,
    /// and send the listed file types to Robobuddy.
    private func firstLaunch(importedKeys: Bool, importedRules: Bool) {
        try? SMAppServiceHelper.registerQuietly()

        let old = Migration.runningOldApps()
        if !old.isEmpty {
            let names = old.compactMap(\.localizedName).joined(separator: " and ")
            if Alerts.confirm("Quit \(names)?",
                              "Robobuddy does everything \(names) did, and they'd fight over the same shortcuts and files. Quit them now? Afterwards you can delete them from Applications.",
                              yes: "Quit Them", no: "Leave Running") {
                old.forEach { $0.terminate() }
            }
        }

        // Give the old apps a moment to quit and free their shortcuts.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            LaunchKeyStore.shared.applyHotkeys()
            Router.claimAll { failedTypes in
                var lines: [String] = []
                if importedKeys { lines.append("• Your LaunchKey apps and shortcuts were brought over.") }
                if importedRules { lines.append("• Your Switchboard rules and file types were brought over.") }
                if !failedTypes.isEmpty {
                    lines.append("• macOS didn't let Robobuddy open " + failedTypes.map { ".\($0)" }.joined(separator: ", ")
                                 + " files yet. Use the Fix button on the Switchboard tab.")
                }
                let taken = LaunchKeyStore.shared.failedNames
                if !taken.isEmpty {
                    lines.append("• These shortcuts are taken by another app: \(taken.joined(separator: ", ")). If LaunchKey is still running, quit it and they'll work after you reopen Robobuddy.")
                }
                lines.append("• Robobuddy lives in your menu bar (the little robot) and opens at login.")
                if importedKeys || importedRules {
                    lines.append("\nOnce everything works, you can delete LaunchKey and Switchboard from Applications.")
                }
                Alerts.show("Welcome to Robobuddy", lines.joined(separator: "\n"))
                self.showPopover()
            }
        }
    }

    private func warnAboutTakenShortcuts() {
        let names = LaunchKeyStore.shared.failedNames
        guard !names.isEmpty else { return }
        Alerts.show("Some shortcuts couldn't be set",
                    "Another app or macOS is already using the shortcut for: \(names.joined(separator: ", ")). Pick new ones in Robobuddy Settings → LaunchKey. If the old LaunchKey app is still running, quit it.")
    }

    // Switchboard: files arrive here instantly because Robobuddy is already running.
    func application(_ sender: NSApplication, open urls: [URL]) {
        Router.open(urls) {}
    }

    // Opening Robobuddy again from Finder or Spotlight shows Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings(nil)
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: Menu bar icon and panel

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = MenuBarIcon.make()
            button.action = #selector(togglePopover(_:))
            button.target = self
        }
    }

    private func buildPopover() {
        let view = PopoverView(close: { [weak self] in self?.popover.performClose(nil) },
                               openSettings: { [weak self] feature in
                                   self?.popover.performClose(nil)
                                   self?.showSettings(feature.map { SettingsPage($0) })
                               })
        let host = NSHostingController(rootView: view)
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = true
    }

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown { popover.performClose(sender) } else { showPopover() }
    }

    func showPopover() {
        guard let button = statusItem.button else { return }
        NSApp.activate(ignoringOtherApps: true)   // so the panel's text box can be typed in
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func closePopover() { popover.performClose(nil) }

    var hasMenuBarIcon: Bool { statusItem?.button?.image != nil }
    var popoverShown: Bool { popover.isShown }

    // MARK: Settings window

    func showSettings(_ page: SettingsPage?) {
        if let page { SettingsState.shared.page = page }
        // Show in the Dock and app switcher only while Settings is open.
        NSApp.setActivationPolicy(.regular)
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 640),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.title = "Robobuddy Settings"
            w.contentViewController = NSHostingController(rootView: SettingsView())
            w.setContentSize(NSSize(width: 860, height: 640))
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            w.setFrameAutosaveName("RobobuddySettings")
            settingsWindow = w
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func closeSettings() { settingsWindow?.close() }

    /// Closes the panel, Settings and the shortcut recorder (before quitting for an update).
    func closeEverything() {
        popover.performClose(nil)
        ShortcutRecorder.shared.cancel()
        settingsWindow?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === settingsWindow else { return }
        // Keep running in the menu bar; just drop out of the Dock.
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: Main menu (needed for copy/paste and ⌘W in the Settings window)

    private func buildMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Robobuddy", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let check = NSMenuItem(title: "Check for Updates…", action: #selector(checkUpdates), keyEquivalent: "")
        check.target = self
        appMenu.addItem(check)
        appMenu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettingsMenu), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Robobuddy", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Robobuddy", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu

        NSApp.mainMenu = main
    }

    @objc private func openSettingsMenu() { showSettings(nil) }

    @objc private func checkUpdates() {
        showSettings(.general)
        UpdateController.shared.check(manual: true)
    }
}

enum SMAppServiceHelper {
    /// Turns on Open at Login without showing an error if macOS refuses.
    static func registerQuietly() throws {
        if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
    }
}

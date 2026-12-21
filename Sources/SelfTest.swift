// Self-test used by the GitHub build (ROBOBUDDY_SELF_TEST=<folder>). It opens the panel on
// each tab and the Settings window on each page (the build takes screenshots meanwhile),
// checks the routing and update logic, writes report.json and quits. Never runs normally.
//
// Timeline (seconds after launch), matched by the screenshots in .github/workflows/build.yml:
//   1  panel, LaunchKey tab        4  panel, Switchboard tab      7  panel, Spawnpoint tab
//   10 Settings → General          13 Settings → LaunchKey        16 Settings → Switchboard
//   19 Settings → Spawnpoint       22 report written, app quits

import AppKit

enum SelfTest {
    static func run(app: AppDelegate) {
        guard let dir = AppInfo.env("ROBOBUDDY_SELF_TEST") else { return }
        var report: [String: Any] = [:]

        func at(_ t: Double, _ work: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: work)
        }

        at(1) {
            PopoverState.shared.tab = .launchKey
            app.showPopover()
        }
        at(2.5) { report["popover_shown"] = app.popoverShown }
        at(4) { PopoverState.shared.tab = .switchboard }
        at(5.5) { report["popover_still_shown_after_tab_switch"] = app.popoverShown }
        at(7) { PopoverState.shared.tab = .spawnpoint }
        at(8.5) { report["popover_shown_spawnpoint_tab"] = app.popoverShown }
        at(10) {
            app.closePopover()
            app.showSettings(.general)
        }
        at(11.5) { report["settings_window_shown"] = NSApp.windows.contains { $0.title == "Robobuddy Settings" && $0.isVisible } }
        at(13) { SettingsState.shared.page = .launchKey }
        at(16) { SettingsState.shared.page = .switchboard }
        at(19) { SettingsState.shared.page = .spawnpoint }
        at(22) {
            report["version"] = AppInfo.version
            report["menu_bar_icon"] = app.hasMenuBarIcon
            report["app_icon_in_bundle"] = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") != nil
            report["hotkeys_registered"] = HotKeyManager.shared.registeredCount
            report["hotkeys_failed"] = LaunchKeyStore.shared.failedNames
            report["launchkey_apps"] = LaunchKeyStore.shared.bindings.map { "\($0.name) \($0.shortcut?.label ?? "-")" }
            report["routing"] = routingChecks()
            report["spawnpoint_relocate"] = Spawnpoint.selfTestChecks()
            report["spawnpoint_screens"] = Spawnpoint.shared.screens.count
            report["update_version_checks"] = [
                "1.0.1 newer than 1.0.0": Updater.isNewer("1.0.1", than: "1.0.0"),
                "1.10.0 newer than 1.9.9": Updater.isNewer("1.10.0", than: "1.9.9"),
                "1.0.0 not newer than 1.0.0": !Updater.isNewer("1.0.0", than: "1.0.0"),
                "v2.0 newer than 1.9": Updater.isNewer("v2.0", than: "1.9"),
            ]
            report["update_url"] = Updater.latestURL.absoluteString
            report["activation_policy_regular_with_settings_open"] = NSApp.activationPolicy() == .regular
            app.closeSettings()
            report["activation_policy_accessory_after_close"] = NSApp.activationPolicy() == .accessory

            let url = URL(fileURLWithPath: dir).appendingPathComponent("report.json")
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: url)
            }
            // Quit the way an update does, with the panel and Settings open, so the build
            // can check that nothing keeps Robobuddy from closing.
            app.showSettings(.general)
            app.showPopover()
            UpdateController.shared.quitForUpdate()
        }
    }

    /// Which app each test file name goes to, using a throwaway set of rules.
    private static func routingChecks() -> [String: String] {
        let textEdit = "/System/Applications/TextEdit.app"
        let preview = "/System/Applications/Preview.app"
        let store = SwitchboardStore(testing: SwitchboardSaved(
            rules: [Rule(text: "(PrusaXL)", appPath: textEdit),
                    Rule(text: "(U1)", appPath: preview),
                    Rule(text: "(Off)", appPath: textEdit, enabled: false)],
            fileTypes: [FileTypeEntry(ext: "3mf", fallbackAppPath: preview)],
            caseSensitive: false))

        func describe(_ name: String) -> String {
            switch Router.destination(forFileName: name, store: store) {
            case .rule(let p, let t): return "rule \(t) -> \(AppRef.name(p))"
            case .fallback(let p): return "fallback -> \(AppRef.name(p))"
            case .systemDefault(let p): return "system default -> \(AppRef.name(p))"
            case .unknown: return "unknown"
            case .ignored: return "ignored"
            }
        }
        return [
            "Benchy (U1).3mf": describe("Benchy (U1).3mf"),
            "Bracket (prusaxl).3MF": describe("Bracket (prusaxl).3MF"),
            "Plain part.3mf": describe("Plain part.3mf"),
            "Disabled (Off).3mf": describe("Disabled (Off).3mf"),
            "photo (U1).jpg": describe("photo (U1).jpg"),
        ]
    }
}

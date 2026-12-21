// The panel that opens from the menu bar icon: a row of icon tabs, one per feature, with
// quick actions and toggles. Heavier editing lives in the Settings window.
// The tabs only choose what's shown here: every feature keeps working whatever tab is open.

import SwiftUI
import AppKit

enum Feature: String, CaseIterable, Identifiable {
    case launchKey, switchboard, spawnpoint, lightsOut
    var id: String { rawValue }

    var title: String {
        switch self {
        case .launchKey: return "LaunchKey"
        case .switchboard: return "Switchboard"
        case .spawnpoint: return "Spawnpoint"
        case .lightsOut: return "Lights Out"
        }
    }

    var symbol: String {
        switch self {
        case .launchKey: return "keyboard"
        case .switchboard: return "arrow.triangle.branch"
        case .spawnpoint: return "display.2"
        case .lightsOut: return "moon.zzz"
        }
    }

    var help: String {
        switch self {
        case .launchKey: return "LaunchKey: open apps with keyboard shortcuts"
        case .switchboard: return "Switchboard: open files in the right app by name"
        case .spawnpoint: return "Spawnpoint: open windows on the screen you opened the app from"
        case .lightsOut: return "Lights Out: turn off the external screen when you close the lid"
        }
    }
}

/// Which tab the popover shows (remembered between openings).
final class PopoverState: ObservableObject {
    static let shared = PopoverState()
    @Published var tab: Feature {
        didSet { UserDefaults.standard.set(tab.rawValue, forKey: "popover.tab") }
    }
    private init() {
        tab = Feature(rawValue: UserDefaults.standard.string(forKey: "popover.tab") ?? "") ?? .launchKey
    }
}

struct PopoverView: View {
    @ObservedObject var state = PopoverState.shared
    @ObservedObject var updates = UpdateController.shared
    var close: () -> Void
    var openSettings: (Feature?) -> Void

    var body: some View {
        VStack(spacing: 14) {
            header
            if let info = updates.available { updateBanner(info) }
            tabBar
            Group {
                switch state.tab {
                case .launchKey: LaunchKeyTab(close: close, openSettings: { openSettings(.launchKey) })
                case .switchboard: SwitchboardTab(openSettings: { openSettings(.switchboard) })
                case .spawnpoint: SpawnpointTab(openSettings: { openSettings(.spawnpoint) })
                case .lightsOut: LightsOutTab(openSettings: { openSettings(.lightsOut) })
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            HStack(spacing: 10) {
                PanelButton(title: "Settings", systemImage: "gearshape") { openSettings(nil) }
                PanelButton(title: "Quit", systemImage: "power") { NSApp.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 370)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var header: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: 52, height: 52)
            .accessibilityLabel("Robobuddy")
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(Feature.allCases) { f in
                Button { state.tab = f } label: {
                    Image(systemName: f.symbol)
                        .font(.system(size: 17, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .foregroundStyle(state.tab == f ? Theme.accent : Color.secondary)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(state.tab == f ? Theme.accent.opacity(0.18) : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(f.help)
            }
        }
        .padding(5)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.cardBorder, lineWidth: 1))
    }

    private func updateBanner(_ info: Updater.Info) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(Theme.accent).font(.system(size: 18))
            VStack(alignment: .leading, spacing: 1) {
                Text("Robobuddy \(info.version) is available").font(.system(size: 12, weight: .semibold))
                Text(updates.installing ? updates.lastResult : "You have \(AppInfo.version)")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Button(updates.installing ? "Updating…" : "Update") { updates.installNow() }
                .disabled(updates.installing)
                .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.accent.opacity(0.14)))
    }
}

// MARK: - LaunchKey tab

struct LaunchKeyTab: View {
    @ObservedObject var store = LaunchKeyStore.shared
    var close: () -> Void
    var openSettings: () -> Void
    @State private var vorssaint = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "LaunchKey")
            Card {
                if store.bindings.isEmpty {
                    Text("No apps yet").foregroundStyle(.secondary)
                }
                VStack(spacing: 2) {
                    ForEach(store.bindings) { b in
                        HoverRow(action: { close(); Launcher.launch(b) }) {
                            Image(nsImage: AppRef.icon(b.iconPath)).resizable().frame(width: 22, height: 22)
                            Text(b.name).font(.system(size: 13)).lineLimit(1)
                            Spacer()
                            if store.failed.contains(b.id) {
                                Chip(text: "⚠︎ taken", warn: true)
                                    .help("Another app or macOS is already using this shortcut. Pick a new one in Settings.")
                            } else {
                                Chip(text: b.shortcut?.label ?? "No shortcut")
                            }
                        }
                        .help("Open \(b.name)")
                    }
                }
                .padding(.horizontal, -8)
                Button(action: openSettings) {
                    Label("Add or change apps and shortcuts…", systemImage: "plus.circle")
                        .font(.system(size: 12))
                }
                .buttonStyle(.link)
            }
            Card {
                Toggle(isOn: $store.toggleHides) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Press a shortcut again to put the app away").font(.system(size: 13))
                        Text(vorssaint).font(.system(size: 11)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
            }
        }
        .onAppear { vorssaint = VorssaintStatus.short() }
    }
}

enum VorssaintStatus {
    static func short() -> String {
        guard let s = VorssaintAutoQuit.currentSettings() else { return "Apps are hidden." }
        return s.enabled ? "Vorssaint Auto Quit is on, so apps quit (except its exceptions)."
                         : "Vorssaint Auto Quit is off, so apps are hidden."
    }

    static func long() -> String {
        guard let s = VorssaintAutoQuit.currentSettings() else {
            return "The app is hidden. If Vorssaint is running with Auto Quit on, apps quit instead, following Vorssaint's exceptions."
        }
        return s.enabled
            ? "Vorssaint Auto Quit is on: apps quit, except those on Vorssaint's exception list, which are hidden."
            : "Vorssaint Auto Quit is off, so the app is hidden. Turn it on in Vorssaint to quit apps instead."
    }
}

// MARK: - Switchboard tab

struct SwitchboardTab: View {
    @ObservedObject var store = SwitchboardStore.shared
    var openSettings: () -> Void
    @State private var refresh = 0
    @State private var testName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Switchboard")
            Card {
                Text("File types").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                if store.fileTypes.isEmpty {
                    Text("No file types yet").foregroundStyle(.secondary)
                }
                ForEach(store.fileTypes) { entry in
                    HStack(spacing: 8) {
                        Text(".\(entry.ext)").font(.system(size: 13, design: .monospaced))
                            .frame(width: 58, alignment: .leading)
                        if AppRef.exists(entry.fallbackAppPath) {
                            Image(nsImage: AppRef.icon(entry.fallbackAppPath)).resizable().frame(width: 16, height: 16)
                            Text(AppRef.name(entry.fallbackAppPath)).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if isActive(entry.ext) {
                            Label("Active", systemImage: "checkmark.circle.fill")
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.green)
                        } else {
                            Label("Not active", systemImage: "exclamationmark.circle.fill")
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)
                                .help("macOS isn't sending .\(entry.ext) files to Robobuddy yet")
                            Button("Fix") {
                                Router.makeDefault(forExtension: entry.ext) { error in
                                    refresh += 1
                                    if let error {
                                        Alerts.show("Couldn't fix .\(entry.ext)",
                                                    "\(error.localizedDescription)\n\nYou can also do it in Finder: Get Info on a .\(entry.ext) file → Open with → Robobuddy → Change All.")
                                    }
                                }
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
            Card {
                Text("Rules").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                if store.rules.isEmpty {
                    Text("No rules yet").foregroundStyle(.secondary)
                }
                ForEach($store.rules) { $rule in
                    HStack(spacing: 8) {
                        Toggle("", isOn: $rule.enabled).toggleStyle(.switch).controlSize(.mini).labelsHidden()
                            .help("Turn this rule on or off")
                        Text(rule.text.isEmpty ? "(empty)" : rule.text).font(.system(size: 13)).lineLimit(1)
                        Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(.secondary)
                        if AppRef.exists(rule.appPath) {
                            Image(nsImage: AppRef.icon(rule.appPath)).resizable().frame(width: 16, height: 16)
                            Text(AppRef.name(rule.appPath)).font(.system(size: 12)).lineLimit(1)
                        } else {
                            Text("No app chosen").font(.system(size: 12)).foregroundStyle(.orange)
                        }
                        Spacer(minLength: 0)
                    }
                    .opacity(rule.enabled ? 1 : 0.5)
                }
                Button(action: openSettings) {
                    Label("Add or change rules and file types…", systemImage: "plus.circle")
                        .font(.system(size: 12))
                }
                .buttonStyle(.link)
            }
            Card {
                TextField("Try a file name, e.g. Benchy (U1).3mf", text: $testName)
                    .textFieldStyle(.roundedBorder)
                if !testName.trimmingCharacters(in: .whitespaces).isEmpty {
                    RouteResult(name: testName)
                }
            }
        }
        .onAppear { refresh += 1 }
    }

    private func isActive(_ ext: String) -> Bool {
        _ = refresh   // re-checked whenever refresh changes
        return Router.isActive(forExtension: ext)
    }
}

/// Which app a typed file name would open in.
struct RouteResult: View {
    let name: String
    var body: some View {
        switch Router.destination(forFileName: name) {
        case .rule(let path, let text):
            line(path, "Matches “\(text)” → \(AppRef.name(path))")
        case .fallback(let path), .systemDefault(let path):
            line(path, "No rule matches → \(AppRef.name(path)) (default app)")
        case .unknown:
            Label("No rule matches and there's no default app. Robobuddy will ask which app to use.",
                  systemImage: "questionmark.circle")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        case .ignored:
            Label("Not one of your Switchboard file types, so it opens normally.", systemImage: "minus.circle")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private func line(_ path: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Image(nsImage: AppRef.icon(path)).resizable().frame(width: 18, height: 18)
            Text(text).font(.system(size: 12))
        }
    }
}

// MARK: - Lights Out tab

struct LightsOutTab: View {
    @ObservedObject var lo = LightsOut.shared
    @ObservedObject var store = LightsOutStore.shared
    var openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Lights Out")
            Card {
                Toggle(isOn: $store.enabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Turn off the external screen when I close the lid").font(.system(size: 13))
                        Text("A USB-C monitor keeps charging your Mac.")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
                if store.enabled {
                    Picker("", selection: $store.action) {
                        ForEach(LightsOutAction.allCases) { Text($0.short).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .help(store.action.title)
                }
            }
            LightsOutStatus(compact: true)
            Button(action: openSettings) {
                Label("Wait time and more…", systemImage: "slider.horizontal.3")
                    .font(.system(size: 12))
            }
            .buttonStyle(.link)
        }
    }
}

/// The lid, the external screens, what happened last, and a button to try it.
struct LightsOutStatus: View {
    @ObservedObject var lo = LightsOut.shared
    var compact = false

    var body: some View {
        let rows = VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "laptopcomputer").frame(width: 20).foregroundStyle(.secondary)
                Text(lidText).font(.system(size: 13))
            }
            HStack(spacing: 8) {
                Image(systemName: "display").frame(width: 20).foregroundStyle(.secondary)
                Text(screensText).font(.system(size: 13))
            }
            if !lo.lastEvent.isEmpty {
                Text(lo.lastEvent).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Try it: turn the screens off now") { lo.sleepScreensNow() }
                .controlSize(.small)
                .help("Turns the screens off like closing the lid would. Move the mouse or press a key to wake them.")
        }
        if compact { Card { rows } } else { rows }
    }

    private var lidText: String {
        switch lo.lidClosed {
        case .some(true): return "Lid closed"
        case .some(false): return "Lid open"
        case .none: return "This Mac has no lid"
        }
    }

    private var screensText: String {
        switch lo.externalScreens {
        case 0: return "No external screen connected"
        case 1: return "1 external screen"
        default: return "\(lo.externalScreens) external screens"
        }
    }
}

// MARK: - Spawnpoint tab

struct SpawnpointTab: View {
    @ObservedObject var sp = Spawnpoint.shared
    @ObservedObject var store = SpawnpointStore.shared
    var openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Spawnpoint")
            Card {
                Toggle(isOn: $store.enabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Open windows on the screen you open apps from").font(.system(size: 13))
                        Text("From the Dock, Spotlight, Finder or a shortcut.")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
                if store.enabled { SpawnpointPermissionRow() }
            }
            Card {
                Text("Screens").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                ForEach(sp.screens) { s in
                    HStack(spacing: 8) {
                        Image(systemName: s.isBuiltIn ? "laptopcomputer" : "display")
                            .frame(width: 20).foregroundStyle(.secondary)
                        Text(s.name).font(.system(size: 13)).lineLimit(1)
                    }
                }
                if sp.screens.count < 2 {
                    Text("Only one screen is connected. Spawnpoint starts working as soon as you connect another.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Button(action: openSettings) {
                Label("Apps to leave alone and more…", systemImage: "slider.horizontal.3")
                    .font(.system(size: 12))
            }
            .buttonStyle(.link)
        }
    }
}

/// Whether Robobuddy may move other apps' windows, with a button to fix it.
struct SpawnpointPermissionRow: View {
    @ObservedObject var sp = Spawnpoint.shared

    var body: some View {
        if sp.trusted {
            Label("Accessibility permission is on", systemImage: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.green)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Label(sp.wasTrusted
                      ? "macOS turned off Robobuddy's Accessibility permission (this happens after each update)"
                      : "Needs Accessibility permission to move windows",
                      systemImage: "exclamationmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button(sp.wasTrusted ? "Fix" : "Allow…") {
                        if sp.wasTrusted { sp.fixPermission() } else { sp.askForPermission() }
                    }
                    .controlSize(.small)
                    Button("Open Accessibility Settings") { Spawnpoint.openAccessibilitySettings() }
                        .buttonStyle(.link)
                        .font(.system(size: 12))
                }
            }
        }
    }
}

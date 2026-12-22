// The Settings window: a sidebar with General and one page per feature, for the heavier
// editing (adding apps, recording shortcuts, rules, file types, updates).

import SwiftUI
import AppKit

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, launchKey, switchboard, spawnpoint, lightsOut
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return "General"
        case .launchKey: return "LaunchKey"
        case .switchboard: return "Switchboard"
        case .spawnpoint: return "Spawnpoint"
        case .lightsOut: return "Lights Out"
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .launchKey: return "keyboard"
        case .switchboard: return "arrow.triangle.branch"
        case .spawnpoint: return "display.2"
        case .lightsOut: return "moon.zzz"
        }
    }
    init(_ f: Feature) {
        switch f {
        case .launchKey: self = .launchKey
        case .switchboard: self = .switchboard
        case .spawnpoint: self = .spawnpoint
        case .lightsOut: self = .lightsOut
        }
    }
}

final class SettingsState: ObservableObject {
    static let shared = SettingsState()
    @Published var page: SettingsPage = .general
}

struct SettingsView: View {
    @ObservedObject var state = SettingsState.shared

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 56, height: 56)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                ForEach(SettingsPage.allCases) { p in
                    Button { state.page = p } label: {
                        Label(p.title, systemImage: p.symbol)
                            .font(.system(size: 13, weight: state.page == p ? .semibold : .regular))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(state.page == p ? Theme.accent.opacity(0.18) : Color.clear))
                            .foregroundStyle(state.page == p ? Theme.accent : Color.primary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Text("Robobuddy \(AppInfo.version)")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 10)
            }
            .padding(.horizontal, 10)
            .frame(width: 180)
            .background(Color.primary.opacity(0.04))

            Divider()

            Group {
                switch state.page {
                case .general: GeneralSettings()
                case .launchKey: LaunchKeySettings()
                case .switchboard: SwitchboardSettings()
                case .spawnpoint: SpawnpointSettings()
                case .lightsOut: LightsOutSettings()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 820, minHeight: 600)
    }
}

// MARK: - General

struct GeneralSettings: View {
    @ObservedObject var updates = UpdateController.shared
    @State private var loginOn = LoginItem.isOn

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Open Robobuddy at login", isOn: Binding(
                    get: { loginOn },
                    set: { LoginItem.set($0); loginOn = LoginItem.isOn }))
            }
            Section {
                HStack {
                    Text("You have version \(AppInfo.version)")
                    Spacer()
                    if let info = updates.available {
                        Button(updates.installing ? "Updating…" : "Update to \(info.version)") { updates.installNow() }
                            .disabled(updates.installing)
                            .keyboardShortcut(.defaultAction)
                    } else {
                        Button(updates.checking ? "Checking…" : "Check for Updates") { updates.check(manual: true) }
                            .disabled(updates.checking)
                    }
                }
                if !updates.lastResult.isEmpty {
                    Text(updates.lastResult).font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Check for updates automatically", isOn: $updates.autoCheck)
            } header: {
                Text("Updates")
            } footer: {
                Text("Updating is one click: Robobuddy downloads the new version, checks it, closes, replaces itself and opens again. Your settings are kept.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("About") {
                Text("Robobuddy puts your utilities in one menu bar app. Each feature has its own tab in the menu bar panel and its own page here, and every feature keeps working in the background whatever tab is open.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            loginOn = LoginItem.isOn
        }
    }
}

// MARK: - LaunchKey

struct LaunchKeySettings: View {
    @ObservedObject var store = LaunchKeyStore.shared
    @State private var selection: UUID?
    @State private var vorssaint = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Apps and their shortcuts").font(.headline)
            Text("Each app gets its own global shortcut. It works anywhere on your Mac, even with the Robobuddy panel closed.")
                .font(.caption).foregroundStyle(.secondary)

            List(selection: $selection) {
                ForEach(store.bindings) { b in
                    HStack(spacing: 10) {
                        Image(nsImage: AppRef.icon(b.iconPath)).resizable().frame(width: 26, height: 26)
                        Text(b.name)
                        Spacer()
                        if store.failed.contains(b.id) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.orange)
                                .help("Another app or macOS is already using this shortcut.")
                        }
                        Button(b.shortcut?.label ?? "Set Shortcut…") { ShortcutRecorder.shared.record(b.id) }
                            .frame(minWidth: 120)
                    }
                    .padding(.vertical, 3)
                    .tag(b.id)
                }
                .onMove { from, to in store.bindings.move(fromOffsets: from, toOffset: to) }
            }
            .frame(minHeight: 260)

            HStack(spacing: 6) {
                // Fixed width AND height: the "minus" symbol is much shorter
                // than "plus", so without a height the − button shrinks.
                Button(action: AppAdder.addApps) { Image(systemName: "plus").frame(width: 16, height: 16) }
                    .help("Add apps")
                Button {
                    if let id = selection {
                        store.bindings.removeAll { $0.id == id }
                        selection = nil
                    }
                } label: { Image(systemName: "minus").frame(width: 16, height: 16) }
                    .disabled(selection == nil)
                    .help("Remove the selected app")
                Spacer()
                Text("Drag to reorder the list").font(.caption).foregroundColor(.secondary)
            }

            Divider()

            Toggle("Pressing a shortcut again puts that app away", isOn: $store.toggleHides)
            Text(vorssaint)
                .font(.caption).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 20)
        }
        .padding(20)
        .onAppear { vorssaint = VorssaintStatus.long() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            vorssaint = VorssaintStatus.long()
        }
    }
}

// MARK: - Switchboard

struct SwitchboardSettings: View {
    @ObservedObject var store = SwitchboardStore.shared
    @State private var testName = ""
    @State private var newExt = ""
    @State private var refresh = 0
    @State private var message: String?

    var body: some View {
        Form {
            fileTypesSection
            rulesSection
            Section("Try a file name") {
                TextField("Test file name", text: $testName, prompt: Text("e.g. Benchy (U1).3mf"))
                    .labelsHidden()
                if !testName.trimmingCharacters(in: .whitespaces).isEmpty {
                    RouteResult(name: testName)
                }
            }
            Section {
                Toggle("Match upper/lower case exactly", isOn: $store.caseSensitive)
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            refresh += 1
        }
        .alert("Switchboard", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") {}
        } message: {
            Text(message ?? "")
        }
    }

    // MARK: Rules

    private var rulesSection: some View {
        Section {
            ForEach(store.rules) { rule in
                let i = store.rules.firstIndex(where: { $0.id == rule.id }) ?? 0
                RuleRow(rule: ruleBinding(rule.id),
                        canMoveUp: i > 0,
                        canMoveDown: i < store.rules.count - 1,
                        moveUp: { move(rule.id, by: -1) },
                        moveDown: { move(rule.id, by: 1) },
                        delete: { store.rules.removeAll { $0.id == rule.id } })
            }
            Button {
                store.rules.append(Rule())
            } label: {
                Label("Add Rule", systemImage: "plus")
            }
        } header: {
            Text("Rules")
        } footer: {
            Text("Checked top to bottom. The first rule whose text appears in the file name decides which app opens it.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func ruleBinding(_ id: UUID) -> Binding<Rule> {
        Binding(
            get: { store.rules.first { $0.id == id } ?? Rule() },
            set: { new in
                if let i = store.rules.firstIndex(where: { $0.id == id }) { store.rules[i] = new }
            })
    }

    private func move(_ id: UUID, by offset: Int) {
        guard let i = store.rules.firstIndex(where: { $0.id == id }) else { return }
        let j = i + offset
        guard j >= 0, j < store.rules.count else { return }
        store.rules.swapAt(i, j)
    }

    // MARK: File types

    private var fileTypesSection: some View {
        Section {
            ForEach(store.fileTypes) { entry in
                FileTypeRow(entry: entry,
                            fallback: fallbackBinding(entry.id),
                            isActive: { _ = refresh; return Router.isActive(forExtension: entry.ext) }(),
                            route: { route(entry.ext) },
                            remove: { remove(entry) })
            }
            HStack {
                TextField("New file types", text: $newExt, prompt: Text("Add file types, e.g. 3mf, stl, gcode"))
                    .labelsHidden()
                    .onSubmit(addType)
                Button("Add", action: addType)
                    .disabled(parsedExts.isEmpty)
            }
        } header: {
            Text("File types Switchboard handles")
        } footer: {
            Text("Only these file types go through Robobuddy. Every other file type is ignored and opens exactly as it normally would. The app next to each type is used when no rule matches.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var parsedExts: [String] {
        newExt.split(whereSeparator: { $0 == "," || $0 == " " })
            .map { SwitchboardStore.normalize(String($0)) }
            .filter { !$0.isEmpty }
    }

    private func fallbackBinding(_ id: UUID) -> Binding<String> {
        Binding(
            get: { store.fileTypes.first { $0.id == id }?.fallbackAppPath ?? "" },
            set: { new in
                if let i = store.fileTypes.firstIndex(where: { $0.id == id }) { store.fileTypes[i].fallbackAppPath = new }
            })
    }

    /// Add the typed file types and immediately make Robobuddy the app that opens them.
    private func addType() {
        for e in parsedExts where !store.fileTypes.contains(where: { $0.ext == e }) {
            store.fileTypes.append(FileTypeEntry(ext: e))
            route(e)
        }
        newExt = ""
    }

    private func route(_ ext: String) {
        Router.makeDefault(forExtension: ext) { error in
            if let error { message = "Couldn't make Robobuddy the default for .\(ext): \(error.localizedDescription)\n\nYou can also do it in Finder: Get Info on a .\(ext) file → Open with → Robobuddy → Change All." }
            refresh += 1
        }
    }

    private func remove(_ entry: FileTypeEntry) {
        if Router.isActive(forExtension: entry.ext) {
            Router.restoreDefault(forExtension: entry.ext) { _ in
                store.fileTypes.removeAll { $0.id == entry.id }
                refresh += 1
            }
        } else {
            store.fileTypes.removeAll { $0.id == entry.id }
        }
    }
}

struct RuleRow: View {
    @Binding var rule: Rule
    let canMoveUp: Bool
    let canMoveDown: Bool
    let moveUp: () -> Void
    let moveDown: () -> Void
    let delete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Toggle("On", isOn: $rule.enabled)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .help("Turn this rule on or off")
            TextField("File name contains", text: $rule.text, prompt: Text("Name contains, e.g. (PrusaXL)"))
                .labelsHidden()
                .frame(minWidth: 160)
            Image(systemName: "arrow.right").foregroundStyle(.secondary)
            AppPickerButton(path: $rule.appPath)
            Menu {
                Button("Move Up", action: moveUp).disabled(!canMoveUp)
                Button("Move Down", action: moveDown).disabled(!canMoveDown)
                Divider()
                Button("Delete Rule", role: .destructive, action: delete)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .opacity(rule.enabled ? 1 : 0.5)
    }
}

struct FileTypeRow: View {
    let entry: FileTypeEntry
    @Binding var fallback: String
    let isActive: Bool
    let route: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(".\(entry.ext)")
                .font(.body.monospaced())
                .frame(width: 64, alignment: .leading)
            AppPickerButton(path: $fallback, placeholder: "Choose default app…")
            Spacer()
            if isActive {
                Label("Active", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .labelStyle(.titleAndIcon)
            } else {
                Label("Not active", systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(.orange)
                    .labelStyle(.titleAndIcon)
                    .help("macOS isn't sending .\(entry.ext) files to Robobuddy yet")
                Button("Fix", action: route)
                    .help("Make Robobuddy the app that opens .\(entry.ext) files")
            }
            Button(role: .destructive, action: remove) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Remove this file type")
        }
    }
}

struct AppPickerButton: View {
    @Binding var path: String
    var placeholder = "Choose App…"

    var body: some View {
        Button {
            if let p = AppRef.chooseApp(message: "Choose the app that should open these files") {
                path = p
            }
        } label: {
            HStack(spacing: 6) {
                if AppRef.exists(path) {
                    Image(nsImage: AppRef.icon(path)).resizable().frame(width: 16, height: 16)
                    Text(AppRef.name(path)).lineLimit(1)
                } else if !path.isEmpty {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("App not found").lineLimit(1)
                } else {
                    Text(placeholder).foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 160, alignment: .leading)
        }
    }
}

// MARK: - Spawnpoint

struct SpawnpointSettings: View {
    @ObservedObject var store = SpawnpointStore.shared
    @ObservedObject var sp = Spawnpoint.shared

    var body: some View {
        Form {
            Section {
                Toggle("Open windows on the screen you open apps from", isOn: $store.enabled)
                Toggle("Also when an app that's already open makes a new window from the Dock or Spotlight",
                       isOn: $store.includeReopen)
                    .disabled(!store.enabled)
                Toggle("Minimized windows come back on the screen where you click the Dock",
                       isOn: $store.includeUnminimize)
                    .disabled(!store.enabled)
                SpawnpointPermissionRow()
            } header: {
                Text("Spawnpoint")
            } footer: {
                Text("Moving other apps' windows needs Accessibility permission. Because Robobuddy isn't signed by Apple, macOS forgets that permission after each update; click Fix when that happens.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                if store.excludedApps.isEmpty {
                    Text("None. Every app's windows follow you.").foregroundStyle(.secondary)
                }
                ForEach(store.excludedApps, id: \.self) { path in
                    HStack(spacing: 10) {
                        Image(nsImage: AppRef.icon(path)).resizable().frame(width: 20, height: 20)
                        Text(AppRef.name(path))
                        Spacer()
                        Button(role: .destructive) {
                            store.excludedApps.removeAll { $0 == path }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("Let Spawnpoint move this app's windows again")
                    }
                }
                Button { store.addExcluded() } label: { Label("Add App…", systemImage: "plus") }
            } header: {
                Text("Apps to leave alone")
            } footer: {
                Text("Spawnpoint never moves these apps' windows.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("How the screen is picked") {
                Text("""
                Spawnpoint goes by the last thing you did before the app opened:
                • Spotlight (or Raycast or Alfred): the screen it was showing on.
                • A click (the Dock, Finder, Launchpad, a link): the screen you clicked on.
                • A keyboard shortcut or anything else: the screen of the window you were working in.
                • A minimized window you click in the Dock: the screen where you clicked the Dock.

                Windows already on that screen aren't touched and full-screen windows are left alone. A moved window keeps its size and its place on the screen, and a window that filled the old screen fills the new one. Nothing happens with only one screen connected.
                """)
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Lights Out

struct LightsOutSettings: View {
    @ObservedObject var store = LightsOutStore.shared

    var body: some View {
        Form {
            Section {
                Toggle("Turn off the external screen when I close the lid", isOn: $store.enabled)
                Picker("When the lid closes", selection: $store.action) {
                    ForEach(LightsOutAction.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)
                .disabled(!store.enabled)
                Picker("Wait after closing the lid", selection: $store.delay) {
                    ForEach(LightsOutStore.delays, id: \.self) { d in
                        Text(d == 0 ? "No wait" : "\(Int(d)) seconds").tag(d)
                    }
                }
                .disabled(!store.enabled)
                Toggle("Keep the screens dark while the lid stays closed", isOn: $store.keepDark)
                    .disabled(!store.enabled)
            } header: {
                Text("Lights Out")
            } footer: {
                Text("While the lid is closed, moving an external mouse, pressing a key or a notification can wake the screens (or the Mac). With this on, Robobuddy turns them off again (or puts the Mac back to sleep) within about half a second, usually before the monitor shows anything. Open the lid to use the Mac again, or turn this off to use it with the lid closed.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Right now") {
                LightsOutStatus()
            }

            Section("Charging") {
                Text("""
                Robobuddy never touches power. A USB-C monitor keeps charging your Mac while its screen is off.

                If your Mac stops charging when the screen goes dark, look in the monitor's own menu for a charging setting. On Dell monitors it's Personalize → USB-C Charging → On in Off Mode.
                """)
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            Section("How it works") {
                Text("""
                Normally, closing the lid with an external screen connected keeps the Mac going on the external screen ("clamshell mode"). With Lights Out on, Robobuddy notices the lid closing and then:
                • Screens off: the screens go to sleep and the Mac keeps running, so downloads and music carry on.
                • Mac sleeps: the whole Mac goes to sleep, like a laptop with nothing plugged in.

                Opening the lid brings everything back. Nothing happens when no external screen is connected, because the Mac sleeps by itself then.
                """)
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }
}

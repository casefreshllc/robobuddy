// LaunchKey — opens any app with its own global keyboard shortcut.
//
// Hotkeys are registered directly with macOS (Carbon RegisterEventHotKey), the
// same way Alfred and Raycast do it. That makes them far more dependable than
// Shortcuts-app keyboard shortcuts, and needs no Accessibility permission.
// They work all the time, whatever Robobuddy is showing.

import Cocoa
import Carbon.HIToolbox
import UniformTypeIdentifiers

// MARK: - Shortcut model

struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32   // Carbon modifier mask (cmdKey, optionKey, ...)
    var label: String       // e.g. "⌃⌥C"

    func sameKeys(as other: Shortcut) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }

    static let functionKeys: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        if flags.contains(.option)  { m |= UInt32(optionKey) }
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.shift)   { m |= UInt32(shiftKey) }
        return m
    }

    static func symbols(for flags: NSEvent.ModifierFlags) -> String {
        var s = ""
        if flags.contains(.control) { s += "⌃" }
        if flags.contains(.option)  { s += "⌥" }
        if flags.contains(.shift)   { s += "⇧" }
        if flags.contains(.command) { s += "⌘" }
        return s
    }

    static func keyName(for event: NSEvent) -> String {
        let special: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
            kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←", kVK_RightArrow: "→",
            kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘",
            kVK_PageUp: "⇞", kVK_PageDown: "⇟",
            kVK_ANSI_KeypadEnter: "⌤", kVK_ANSI_KeypadPlus: "Num+", kVK_ANSI_KeypadMinus: "Num-",
            kVK_ANSI_KeypadMultiply: "Num*", kVK_ANSI_KeypadDivide: "Num/", kVK_ANSI_KeypadEquals: "Num=",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5",
            kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10",
            kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15",
            kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
        ]
        if let name = special[Int(event.keyCode)] { return name }
        if let chars = event.charactersIgnoringModifiers, !chars.isEmpty,
           !chars.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            return chars.uppercased()
        }
        return "Key \(event.keyCode)"
    }
}

// MARK: - App binding (one app + one hotkey)

// Field names match LaunchKey's, so its saved list can be imported as is.
struct AppBinding: Codable, Identifiable, Equatable {
    var id = UUID()
    var appPath: String
    var bundleID: String?
    var name: String
    var shortcut: Shortcut?

    init(url: URL, shortcut: Shortcut? = nil) {
        appPath = url.path
        bundleID = Bundle(url: url)?.bundleIdentifier
        var display = FileManager.default.displayName(atPath: url.path)
        if display.hasSuffix(".app") { display = String(display.dropLast(4)) }
        name = display
        self.shortcut = shortcut
    }

    /// Where the app is now (falls back to its bundle ID if it was moved).
    var resolvedURL: URL? {
        if FileManager.default.fileExists(atPath: appPath) { return URL(fileURLWithPath: appPath) }
        if let id = bundleID { return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) }
        return nil
    }

    var iconPath: String { resolvedURL?.path ?? appPath }
}

// MARK: - Store (saved settings)

final class LaunchKeyStore: ObservableObject {
    static let shared = LaunchKeyStore()
    private let defaults = UserDefaults.standard
    private let bindingsKey = "launchKey.bindings"
    private let toggleKey = "launchKey.toggleHides"

    @Published var bindings: [AppBinding] {
        didSet { save(); applyHotkeys() }
    }
    /// IDs of bindings whose shortcut macOS refused (taken by another app).
    @Published private(set) var failed: Set<UUID> = []

    /// While a shortcut is being recorded, hotkeys are off so the keys reach the recorder.
    var paused = false

    @Published var toggleHides: Bool {
        didSet { defaults.set(toggleHides, forKey: toggleKey) }
    }

    /// True when the settings were brought over from the LaunchKey app.
    private(set) var importedFromLaunchKey = false

    private init() {
        if let data = defaults.data(forKey: bindingsKey),
           let saved = try? JSONDecoder().decode([AppBinding].self, from: data) {
            bindings = saved
            toggleHides = defaults.object(forKey: toggleKey) as? Bool ?? true
        } else if let old = Migration.launchKey() {
            // First launch: bring over everything from the LaunchKey app.
            bindings = old.bindings
            toggleHides = old.toggleHides
            importedFromLaunchKey = true
            defaults.set(try? JSONEncoder().encode(bindings), forKey: bindingsKey)
            defaults.set(toggleHides, forKey: toggleKey)
        } else {
            // Nothing to import: start with Calculator on ⌃⌥C.
            let calc = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.calculator")
                ?? URL(fileURLWithPath: "/System/Applications/Calculator.app")
            bindings = [AppBinding(url: calc, shortcut: Shortcut(keyCode: UInt32(kVK_ANSI_C),
                                                                 modifiers: UInt32(controlKey | optionKey),
                                                                 label: "⌃⌥C"))]
            toggleHides = true
        }
    }

    func binding(_ id: UUID) -> AppBinding? { bindings.first { $0.id == id } }

    func setShortcut(_ s: Shortcut?, for id: UUID) {
        guard let i = bindings.firstIndex(where: { $0.id == id }) else { return }
        bindings[i].shortcut = s
    }

    func applyHotkeys() {
        guard !paused else { return }
        failed = HotKeyManager.shared.register(bindings)
    }

    var failedNames: [String] { bindings.filter { failed.contains($0.id) }.map(\.name) }

    private func save() {
        defaults.set(try? JSONEncoder().encode(bindings), forKey: bindingsKey)
    }
}

// MARK: - Global hotkeys (Carbon)

final class HotKeyManager {
    static let shared = HotKeyManager()
    var onPress: ((UUID) -> Void)?

    private var refs: [EventHotKeyRef] = []
    private var idMap: [UInt32: UUID] = [:]
    private var handlerInstalled = false
    private let signature = OSType(0x524F_424F) // 'ROBO'

    /// Registers every binding that has a shortcut. Returns the IDs that failed.
    func register(_ bindings: [AppBinding]) -> Set<UUID> {
        unregisterAll()
        installHandlerIfNeeded()
        var failed = Set<UUID>()
        var next: UInt32 = 1
        for b in bindings {
            guard let s = b.shortcut else { continue }
            var ref: EventHotKeyRef?
            let hkID = EventHotKeyID(signature: signature, id: next)
            let status = RegisterEventHotKey(s.keyCode, s.modifiers, hkID,
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let r = ref {
                refs.append(r)
                idMap[next] = b.id
            } else {
                failed.insert(b.id)
            }
            next += 1
        }
        return failed
    }

    var registeredCount: Int { refs.count }

    func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        idMap = [:]
    }

    fileprivate func fire(_ hotKeyNumber: UInt32) {
        guard let id = idMap[hotKeyNumber] else { return }
        onPress?(id)
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hk = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hk)
            if status == noErr {
                let number = hk.id
                DispatchQueue.main.async { HotKeyManager.shared.fire(number) }
            }
            return noErr
        }, 1, &spec, nil, nil)
        handlerInstalled = true
    }
}

// MARK: - Launching

enum Launcher {
    static func launch(_ b: AppBinding) {
        guard let url = b.resolvedURL else {
            NSSound.beep()
            Alerts.show("\(b.name) can't be found",
                        "It may have been deleted or renamed. Remove it in Robobuddy Settings → LaunchKey and add it again.")
            return
        }

        // Toggle: if the app is already in front, put it away. If Vorssaint's
        // Auto Quit would quit this app on close, quit it; otherwise hide it.
        if LaunchKeyStore.shared.toggleHides, let front = NSWorkspace.shared.frontmostApplication {
            let sameID = b.bundleID != nil && front.bundleIdentifier == b.bundleID
            let samePath = front.bundleURL?.standardizedFileURL == url.standardizedFileURL
            if sameID || samePath {
                if VorssaintAutoQuit.wouldQuit(front, settings: VorssaintAutoQuit.currentSettings()) {
                    front.terminate()
                } else {
                    front.hide()
                }
                return
            }
        }

        // macOS 14+ "cooperative activation": a background app must hand focus
        // over explicitly, or the launched app may open behind other windows.
        if #available(macOS 14.0, *) {
            if let id = b.bundleID {
                NSApp.yieldActivation(toApplicationWithBundleIdentifier: id)
            }
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { app, error in
            DispatchQueue.main.async {
                if let app = app {
                    app.unhide()
                    app.activate(options: [.activateAllWindows])
                } else if let error = error {
                    NSLog("Robobuddy: couldn't open \(b.name): \(error)")
                    NSSound.beep()
                }
            }
        }
    }
}

// MARK: - Shortcut recorder window

enum RecordResult { case cancelled, cleared, recorded(Shortcut) }

final class ShortcutRecorder: NSObject, NSWindowDelegate {
    static let shared = ShortcutRecorder()

    private var panel: NSPanel?
    private var monitor: Any?
    private var completion: ((RecordResult) -> Void)?
    private let hint = NSTextField(labelWithString: "")
    private let defaultHint = "Hold ⌘, ⌥ or ⌃ and press a key (F-keys work alone).\n⌫ removes the shortcut · Esc cancels"

    var isRecording: Bool { panel != nil }

    /// Records a new shortcut for one app and saves it, checking for clashes.
    func record(_ id: UUID) {
        let store = LaunchKeyStore.shared
        guard let b = store.binding(id) else { return }
        let previous = b.shortcut

        // Turn hotkeys off while recording so pressing an existing combo
        // reaches the recorder instead of launching an app.
        store.paused = true
        HotKeyManager.shared.unregisterAll()

        begin(appName: b.name) { result in
            store.paused = false
            switch result {
            case .cancelled:
                store.applyHotkeys()

            case .cleared:
                store.setShortcut(nil, for: id)

            case .recorded(let s):
                if let other = store.bindings.first(where: { $0.id != id && $0.shortcut?.sameKeys(as: s) == true }) {
                    store.applyHotkeys()
                    Alerts.show("\(s.label) already opens \(other.name)",
                                "Choose a different shortcut, or change \(other.name)'s first.")
                    return
                }
                store.setShortcut(s, for: id)
                if store.failed.contains(id) {
                    store.setShortcut(previous, for: id)
                    Alerts.show("\(s.label) is already taken",
                                "Another app or macOS is using that shortcut. Try a different one.")
                }
            }
        }
    }

    private func begin(appName: String, completion: @escaping (RecordResult) -> Void) {
        if let p = panel { NSApp.activate(ignoringOtherApps: true); p.makeKeyAndOrderFront(nil); return }
        self.completion = completion

        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 140),
                        styleMask: [.titled, .closable], backing: .buffered, defer: false)
        p.title = "Set Shortcut"
        p.isReleasedWhenClosed = false
        p.level = .floating
        p.delegate = self

        let title = NSTextField(labelWithString: "Press the shortcut for \(appName)")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        hint.stringValue = defaultHint
        hint.alignment = .center
        hint.maximumNumberOfLines = 2
        hint.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [title, hint])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = p.contentView!
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])

        panel = p
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event)
            return nil // swallow the key so nothing else reacts
        }
        p.center()
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    private func handle(_ e: NSEvent) {
        let flags = e.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags.isEmpty && e.keyCode == UInt16(kVK_Escape) { finish(.cancelled); return }
        if flags.isEmpty && (e.keyCode == UInt16(kVK_Delete) || e.keyCode == UInt16(kVK_ForwardDelete)) {
            finish(.cleared); return
        }

        let isFKey = Shortcut.functionKeys.contains(Int(e.keyCode))
        if flags.intersection([.command, .option, .control]).isEmpty && !isFKey {
            hint.stringValue = "Include ⌘, ⌥ or ⌃ so normal typing isn't affected.\n⌫ removes the shortcut · Esc cancels"
            NSSound.beep()
            return
        }
        finish(.recorded(Shortcut(keyCode: UInt32(e.keyCode),
                                  modifiers: Shortcut.carbonModifiers(from: flags),
                                  label: Shortcut.symbols(for: flags) + Shortcut.keyName(for: e))))
    }

    private func finish(_ result: RecordResult) {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        let done = completion
        completion = nil
        let p = panel
        panel = nil
        p?.delegate = nil
        p?.orderOut(nil)
        done?(result)
    }

    func windowWillClose(_ notification: Notification) { finish(.cancelled) }

    /// Stops recording without changing anything.
    func cancel() { if isRecording { finish(.cancelled) } }
}

// MARK: - Adding apps

enum AppAdder {
    /// Lets you pick apps and adds them. Adding a single app goes straight to its shortcut.
    static func addApps() {
        let store = LaunchKeyStore.shared
        let panel = NSOpenPanel()
        panel.title = "Choose apps to add"
        panel.prompt = "Add"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }

        var added: [AppBinding] = []
        for url in panel.urls {
            let path = url.standardizedFileURL.path
            if store.bindings.contains(where: { URL(fileURLWithPath: $0.appPath).standardizedFileURL.path == path }) {
                continue // already in the list
            }
            added.append(AppBinding(url: url))
        }
        store.bindings.append(contentsOf: added)

        if added.count == 1, let id = added.first?.id {
            DispatchQueue.main.async { ShortcutRecorder.shared.record(id) }
        }
    }
}

// Switchboard — opens files in different apps depending on text in the file name
// (mainly .3mf files to the right slicer). Only the file types you list go through
// it; every other file type is ignored and opens exactly as it normally would.

import AppKit
import UniformTypeIdentifiers

/// One "if the file name contains X, open it with app Y" rule.
/// Field names match Switchboard's, so its saved settings can be imported as is.
struct Rule: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var text: String = ""
    var appPath: String = ""
    var enabled: Bool = true
}

/// A file type Switchboard handles, plus the app to use when no rule matches.
struct FileTypeEntry: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var ext: String
    var fallbackAppPath: String = ""
}

struct SwitchboardSaved: Codable {
    var rules: [Rule]
    var fileTypes: [FileTypeEntry]
    var caseSensitive: Bool
}

final class SwitchboardStore: ObservableObject {
    static let shared = SwitchboardStore()
    private let key = "switchboard.settings"
    private var loading = true
    private let persist: Bool

    @Published var rules: [Rule] = [] { didSet { save() } }
    @Published var fileTypes: [FileTypeEntry] = [] { didSet { save() } }
    @Published var caseSensitive = false { didSet { save() } }

    /// True when the settings were brought over from the Switchboard app.
    private(set) var importedFromSwitchboard = false

    private init() {
        persist = true
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode(SwitchboardSaved.self, from: data) {
            apply(saved)
        } else if let old = Migration.switchboard() {
            // First launch: bring over everything from the Switchboard app.
            apply(old)
            // Never keep an app Robobuddy replaces as a "default app".
            for i in fileTypes.indices where !fileTypes[i].fallbackAppPath.isEmpty
                && AppRef.isSelf(URL(fileURLWithPath: fileTypes[i].fallbackAppPath)) {
                fileTypes[i].fallbackAppPath = ""
            }
            importedFromSwitchboard = true
        } else {
            // Nothing to import: start with Steven's two examples, apps not chosen yet.
            rules = [Rule(text: "(PrusaXL)"), Rule(text: "(U1)")]
            fileTypes = [FileTypeEntry(ext: "3mf")]
        }
        loading = false
        save()
    }

    /// A store that is never saved (for the self-test).
    init(testing saved: SwitchboardSaved) {
        persist = false
        apply(saved)
        loading = false
    }

    private func apply(_ s: SwitchboardSaved) {
        rules = s.rules
        fileTypes = s.fileTypes
        caseSensitive = s.caseSensitive
    }

    private func save() {
        guard persist, !loading else { return }
        let saved = SwitchboardSaved(rules: rules, fileTypes: fileTypes, caseSensitive: caseSensitive)
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// Is this one of the file types Switchboard is told to handle?
    func handles(extension ext: String) -> Bool {
        let e = Self.normalize(ext)
        return !e.isEmpty && fileTypes.contains { $0.ext == e }
    }

    func fallbackPath(forExtension ext: String) -> String? {
        let e = Self.normalize(ext)
        return fileTypes.first { $0.ext == e && !$0.fallbackAppPath.isEmpty }?.fallbackAppPath
    }

    func setFallback(_ path: String, forExtension ext: String) {
        let e = Self.normalize(ext)
        guard !e.isEmpty else { return }
        if let i = fileTypes.firstIndex(where: { $0.ext == e }) {
            fileTypes[i].fallbackAppPath = path
        } else {
            fileTypes.append(FileTypeEntry(ext: e, fallbackAppPath: path))
        }
    }

    static func normalize(_ ext: String) -> String {
        var e = ext.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while e.hasPrefix(".") { e.removeFirst() }
        return e
    }
}

enum Destination {
    case rule(appPath: String, ruleText: String)
    case fallback(appPath: String)
    case systemDefault(appPath: String)
    case unknown
    /// Not a file type Switchboard handles: open it however macOS normally would.
    case ignored(appPath: String?)
}

private final class ErrorBox { var messages: [String] = [] }

enum Router {
    /// Decide which app a file name should open in.
    static func destination(forFileName name: String, store: SwitchboardStore = .shared) -> Destination {
        let ext = (name as NSString).pathExtension
        guard store.handles(extension: ext) else {
            return .ignored(appPath: otherApp(forExtension: ext)?.path)
        }
        let options: String.CompareOptions = store.caseSensitive ? [] : [.caseInsensitive]
        for rule in store.rules where rule.enabled {
            let text = rule.text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, AppRef.usable(rule.appPath) else { continue }
            if name.range(of: text, options: options) != nil {
                return .rule(appPath: rule.appPath, ruleText: text)
            }
        }
        if let fb = store.fallbackPath(forExtension: ext), AppRef.usable(fb) {
            return .fallback(appPath: fb)
        }
        if let app = otherApp(forExtension: ext) {
            return .systemDefault(appPath: app.path)
        }
        return .unknown
    }

    /// The app macOS would use for this type, skipping Robobuddy and the apps it replaced.
    private static func otherApp(forExtension ext: String) -> URL? {
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return nil }
        if let app = NSWorkspace.shared.urlForApplication(toOpen: type), !AppRef.isSelf(app) {
            return app
        }
        return NSWorkspace.shared.urlsForApplications(toOpen: type).first { !AppRef.isSelf($0) }
    }

    /// Open each file in its matching app. Calls completion on the main thread when done.
    static func open(_ urls: [URL], completion: @escaping () -> Void) {
        var groups: [String: [URL]] = [:]
        for url in urls {
            var appPath: String?
            switch destination(forFileName: url.lastPathComponent) {
            case .rule(let p, _), .fallback(let p), .systemDefault(let p):
                appPath = p
            case .ignored(let p):
                // Only reached if a non-listed file is sent to Robobuddy by hand
                // (Open With). Pass it straight on; with no other app, do nothing.
                appPath = p
            case .unknown:
                let ext = SwitchboardStore.normalize(url.pathExtension)
                let label = ext.isEmpty ? "this file" : ".\(ext) files"
                if let chosen = AppRef.chooseApp(message: "No rule matched \"\(url.lastPathComponent)\" and there's no default app for \(label). Choose the app to use when no rule matches.") {
                    SwitchboardStore.shared.setFallback(chosen, forExtension: ext)
                    appPath = chosen
                }
            }
            if let p = appPath { groups[p, default: []].append(url) }
        }

        guard !groups.isEmpty else { completion(); return }

        let group = DispatchGroup()
        let errors = ErrorBox()
        for (path, files) in groups {
            group.enter()
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.open(files, withApplicationAt: URL(fileURLWithPath: path), configuration: config) { _, error in
                DispatchQueue.main.async {
                    if let error {
                        errors.messages.append("\(AppRef.name(path)): \(error.localizedDescription)")
                    }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            if !errors.messages.isEmpty {
                Alerts.show("Robobuddy couldn't open everything", errors.messages.joined(separator: "\n"))
            }
            completion()
        }
    }

    // MARK: - Default-app handling

    static func currentDefaultApp(forExtension ext: String) -> URL? {
        guard let type = UTType(filenameExtension: SwitchboardStore.normalize(ext)) else { return nil }
        return NSWorkspace.shared.urlForApplication(toOpen: type)
    }

    /// True when macOS sends this file type to Robobuddy itself.
    static func isActive(forExtension ext: String) -> Bool {
        guard let app = currentDefaultApp(forExtension: ext) else { return false }
        if app.standardizedFileURL.path == Bundle.main.bundleURL.standardizedFileURL.path { return true }
        return Bundle(url: app)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    /// Make Robobuddy the default app for a file type, remembering the old default as the fallback.
    static func makeDefault(forExtension ext: String, completion: @escaping (Error?) -> Void) {
        let e = SwitchboardStore.normalize(ext)
        guard let type = UTType(filenameExtension: e) else {
            completion(AppError("macOS doesn't recognize .\(e) as a file type.")); return
        }
        if let current = NSWorkspace.shared.urlForApplication(toOpen: type), !AppRef.isSelf(current),
           SwitchboardStore.shared.fallbackPath(forExtension: e) == nil {
            SwitchboardStore.shared.setFallback(current.path, forExtension: e)
        }
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type) { error in
            DispatchQueue.main.async { completion(error) }
        }
    }

    /// Hand the file type back to its fallback app.
    static func restoreDefault(forExtension ext: String, completion: @escaping (Error?) -> Void) {
        let e = SwitchboardStore.normalize(ext)
        guard let type = UTType(filenameExtension: e) else {
            completion(AppError("macOS doesn't recognize .\(e) as a file type.")); return
        }
        guard let fb = SwitchboardStore.shared.fallbackPath(forExtension: e), AppRef.usable(fb) else {
            completion(AppError("Choose a default app for .\(e) first, so macOS has something to switch back to.")); return
        }
        NSWorkspace.shared.setDefaultApplication(at: URL(fileURLWithPath: fb), toOpen: type) { error in
            DispatchQueue.main.async { completion(error) }
        }
    }

    /// Ask macOS to send every listed file type to Robobuddy. Returns the types that failed.
    static func claimAll(completion: @escaping ([String]) -> Void) {
        let types = SwitchboardStore.shared.fileTypes.map(\.ext)
        guard !types.isEmpty else { completion([]); return }
        let group = DispatchGroup()
        var failed: [String] = []
        for e in types {
            group.enter()
            makeDefault(forExtension: e) { error in
                if error != nil { failed.append(e) }
                group.leave()
            }
        }
        group.notify(queue: .main) { completion(failed) }
    }
}

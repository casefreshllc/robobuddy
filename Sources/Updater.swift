// 1-click updates, the same way HammerSlip does them.
//
// Every release on GitHub has a small latest.json next to the .dmg:
//     {"version": "1.0.1", "notes_url": "...", "mac": {"url": ".../Robobuddy-1.0.1.dmg", "sha256": "…"}}
// Robobuddy reads it, and if the version is newer, downloads the .dmg, checks its SHA-256
// fingerprint (so a damaged or tampered download is never installed), and a small helper
// waits for Robobuddy to quit, copies the new app over this one and opens it.

import AppKit
import CryptoKit

enum Updater {
    struct Info {
        let version: String
        let url: String?
        let sha256: String?
        let notesURL: String?
    }

    static var latestURL: URL {
        URL(string: AppInfo.env("ROBOBUDDY_UPDATE_URL")
            ?? "https://github.com/\(AppInfo.updatesRepo)/releases/latest/download/latest.json")!
    }

    static func versionTuple(_ v: String) -> [Int] {
        var out = v.trimmingCharacters(in: .whitespacesAndNewlines).drop(while: { $0 == "v" })
            .split(separator: ".", omittingEmptySubsequences: false)
            .map { Int(String($0.filter(\.isNumber))) ?? 0 }
        while out.count < 3 { out.append(0) }
        return out
    }

    static func isNewer(_ latest: String, than current: String = AppInfo.version) -> Bool {
        versionTuple(current).lexicographicallyPrecedes(versionTuple(latest))
    }

    private static func request(_ url: URL, timeout: TimeInterval) -> URLRequest {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        r.setValue("Robobuddy/\(AppInfo.version) (Mac)", forHTTPHeaderField: "User-Agent")
        return r
    }

    /// The latest release's details.
    static func check() async throws -> Info {
        let data: Data
        do {
            let (d, r) = try await URLSession.shared.data(for: request(latestURL, timeout: 10))
            if let h = r as? HTTPURLResponse, h.statusCode != 200 { throw AppError("HTTP \(h.statusCode)") }
            data = d
        } catch {
            throw AppError("Couldn't reach the update server (\(error.localizedDescription)).")
        }
        guard let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let v = j["version"] else { throw AppError("The update information was unreadable.") }
        let mac = j["mac"] as? [String: Any]
        return Info(version: "\(v)", url: mac?["url"] as? String, sha256: mac?["sha256"] as? String,
                    notesURL: j["notes_url"] as? String)
    }

    static func sha256(of url: URL) throws -> String {
        let d = try Data(contentsOf: url, options: .mappedIfSafe)
        return SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }

    /// Download the .dmg, check its fingerprint, and return where it is.
    static func download(_ info: Info) async throws -> URL {
        guard let s = info.url, let url = URL(string: s), let want = info.sha256?.lowercased(), want.count == 64 else {
            throw AppError("The update is missing its download details.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("robobuddy_update_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appendingPathComponent(url.lastPathComponent.isEmpty ? "update.dmg" : url.lastPathComponent)
        do {
            let (tmp, r) = try await URLSession.shared.download(for: request(url, timeout: 120))
            if let h = r as? HTTPURLResponse, h.statusCode != 200 { throw AppError("HTTP \(h.statusCode)") }
            try FileManager.default.moveItem(at: tmp, to: dest)
        } catch {
            throw AppError("The download failed (\(error.localizedDescription)).")
        }
        if try sha256(of: dest) != want {
            try? FileManager.default.removeItem(at: dest)
            throw AppError("The download didn't match its fingerprint, so it wasn't installed. Please try again.")
        }
        return dest
    }

    /// Replaces the app with the new version once it has quit, then opens it.
    static let macScript = #"""
    #!/bin/bash
    # Replaces the app with the new version once it has quit, then opens it.
    PID="$1"; APP="$2"; DMG="$3"
    for i in $(seq 1 60); do kill -0 "$PID" 2>/dev/null || break; sleep 0.5; done
    # Still open after 30 seconds: close it, so the new version doesn't open next to the old one.
    if kill -0 "$PID" 2>/dev/null; then
      kill "$PID" 2>/dev/null
      for i in $(seq 1 20); do kill -0 "$PID" 2>/dev/null || break; sleep 0.5; done
      kill -9 "$PID" 2>/dev/null
      sleep 1
    fi
    MNT="$(mktemp -d /tmp/robobuddy_mnt.XXXXXX)"
    if ! hdiutil attach -nobrowse -readonly -mountpoint "$MNT" "$DMG" >/dev/null; then
      open "$DMG"; exit 1
    fi
    NEW="$(ls -d "$MNT"/*.app 2>/dev/null | head -1)"
    if [ -z "$NEW" ]; then hdiutil detach "$MNT" -quiet; open "$DMG"; exit 1; fi
    # The new version is installed under its own name, next to where the old one was.
    DEST="$(dirname "$APP")/$(basename "$NEW")"
    rm -rf "$APP.updating-old"
    if mv "$APP" "$APP.updating-old" && rm -rf "$DEST" && ditto "$NEW" "$DEST"; then
      rm -rf "$APP.updating-old"
    else
      rm -rf "$DEST"; mv "$APP.updating-old" "$APP" 2>/dev/null
      hdiutil detach "$MNT" -quiet; open "$DMG"; exit 1
    fi
    hdiutil detach "$MNT" -quiet
    rm -f "$DMG"
    open "$DEST"
    """#

    /// Start installing the downloaded .dmg. Robobuddy must quit right after this returns
    /// (the helper waits for it). Returns false when it opened the .dmg for a manual install.
    @discardableResult
    static func install(dmg: URL) throws -> Bool {
        let app = Bundle.main.bundleURL
        let parent = app.deletingLastPathComponent()
        if app.pathExtension != "app" || !FileManager.default.isWritableFile(atPath: parent.path) {
            // Can't replace it ourselves (e.g. running from the .dmg): open the new .dmg so
            // it can be dragged into Applications by hand.
            NSWorkspace.shared.open(dmg)
            return false
        }
        let script = dmg.deletingLastPathComponent().appendingPathComponent("install_update.sh")
        try Data(macScript.utf8).write(to: script)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", "nohup /bin/bash \"$0\" \"$1\" \"$2\" \"$3\" >/dev/null 2>&1 &",
                       script.path, "\(ProcessInfo.processInfo.processIdentifier)", app.path, dmg.path]
        try p.run()
        p.waitUntilExit()
        return true
    }
}

/// What the popover and Settings show about updates. Everything here runs on the main thread.
final class UpdateController: ObservableObject {
    static let shared = UpdateController()

    @Published private(set) var available: Updater.Info?
    @Published private(set) var checking = false
    @Published private(set) var installing = false
    @Published private(set) var lastResult = ""

    @Published var autoCheck: Bool {
        didSet { UserDefaults.standard.set(autoCheck, forKey: "updates.autoCheck") }
    }

    private var timer: Timer?

    private init() {
        autoCheck = UserDefaults.standard.object(forKey: "updates.autoCheck") as? Bool ?? true
    }

    /// Checks shortly after launch and then twice a day, while automatic checks are on.
    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            if let self, self.autoCheck { self.check(manual: false) }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 12 * 3600, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                if let self, self.autoCheck { self.check(manual: false) }
            }
        }
    }

    func check(manual: Bool) {
        guard !checking, !installing else { return }
        checking = true
        if manual { lastResult = "Checking…" }
        Task.detached {
            var info: Updater.Info?, err: String?
            do { info = try await Updater.check() } catch { err = error.localizedDescription }
            let i = info, e = err
            DispatchQueue.main.async { [weak self] in self?.checked(i, e, manual: manual) }
        }
    }

    private func checked(_ info: Updater.Info?, _ err: String?, manual: Bool) {
        checking = false
        if let info, Updater.isNewer(info.version) {
            available = info
            lastResult = "Version \(info.version) is available."
        } else if info != nil {
            available = nil
            lastResult = "You have the latest version (\(AppInfo.version))."
        } else if manual {
            lastResult = "Couldn't check for updates right now. \(err ?? "")"
        }
    }

    /// The 1-click update: download, check, then quit so the helper can swap the app.
    func installNow() {
        guard let info = available, !installing else { return }
        installing = true
        lastResult = "Downloading \(info.version)…"
        Task.detached {
            do {
                let dmg = try await Updater.download(info)
                DispatchQueue.main.async { [weak self] in self?.install(dmg, info) }
            } catch {
                let message = error.localizedDescription
                DispatchQueue.main.async { [weak self] in self?.failed(message) }
            }
        }
    }

    private func install(_ dmg: URL, _ info: Updater.Info) {
        lastResult = "Installing \(info.version)…"
        do {
            if try Updater.install(dmg: dmg) {
                quitForUpdate()
            } else {
                installing = false
                lastResult = "Drag the new Robobuddy from the window that opened into Applications."
            }
        } catch {
            failed(error.localizedDescription)
        }
    }

    /// Quit so the update can be installed (same fix as HammerSlip 2.1.2). Open windows,
    /// the panel and any alert are closed first, because macOS won't quit an app while one is
    /// showing, and if anything still keeps Robobuddy open it exits anyway after a few
    /// seconds, so the update never waits.
    func quitForUpdate() {
        if NSApp.modalWindow != nil { NSApp.abortModal() }
        (NSApp.delegate as? AppDelegate)?.closeEverything()
        for w in NSApp.windows where w.isVisible {
            if let sheet = w.attachedSheet { w.endSheet(sheet) }
            w.orderOut(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { NSApp.terminate(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { exit(0) }
    }

    private func failed(_ message: String) {
        installing = false
        lastResult = "The update didn't install."
        Alerts.show("Update", "The update didn't install.\n\n\(message)")
    }
}

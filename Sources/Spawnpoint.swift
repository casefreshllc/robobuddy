// Spawnpoint: with more than one screen, an app's windows open on the screen you opened the
// app from: the Dock you clicked, the screen Spotlight was showing on, the Finder window you
// double-clicked in, or (for keyboard shortcuts) the screen of the window you were working in.
//
// How it works: Robobuddy remembers your last click and where Spotlight (or Raycast/Alfred)
// was last showing. When an app opens, it picks the screen from whichever happened last, then
// watches that app for a few seconds and moves each new window there with the Accessibility
// API, keeping its size and its relative place on the screen.
// Moving other apps' windows needs Accessibility permission.

import AppKit
import ApplicationServices
import Combine

// MARK: - Settings

final class SpawnpointStore: ObservableObject {
    static let shared = SpawnpointStore()

    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "spawnpoint.enabled")
            if enabled && !Spawnpoint.shared.trusted { Spawnpoint.shared.askForPermission() }
        }
    }
    /// Also handle an app that's already open making a new window right after a Dock click or Spotlight.
    @Published var includeReopen: Bool {
        didSet { UserDefaults.standard.set(includeReopen, forKey: "spawnpoint.reopen") }
    }
    /// A minimized window brought back by clicking the Dock comes to the screen where you clicked.
    @Published var includeUnminimize: Bool {
        didSet { UserDefaults.standard.set(includeUnminimize, forKey: "spawnpoint.unminimize") }
    }
    /// Apps whose windows Spawnpoint never moves (paths to .app bundles).
    @Published var excludedApps: [String] {
        didSet { UserDefaults.standard.set(excludedApps, forKey: "spawnpoint.excluded") }
    }

    private init() {
        let d = UserDefaults.standard
        enabled = d.object(forKey: "spawnpoint.enabled") as? Bool ?? true
        includeReopen = d.object(forKey: "spawnpoint.reopen") as? Bool ?? true
        includeUnminimize = d.object(forKey: "spawnpoint.unminimize") as? Bool ?? true
        excludedApps = d.stringArray(forKey: "spawnpoint.excluded") ?? []
    }

    func isExcluded(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return excludedApps.contains { URL(fileURLWithPath: $0).standardizedFileURL.path == path }
    }

    func addExcluded() {
        guard let p = AppRef.chooseApp(message: "Choose an app whose windows Spawnpoint should leave alone") else { return }
        if !excludedApps.contains(p) { excludedApps.append(p) }
    }
}

// MARK: - Engine

final class Spawnpoint: ObservableObject {
    static let shared = Spawnpoint()

    struct ScreenInfo: Identifiable {
        let id: CGDirectDisplayID
        let name: String
        let isBuiltIn: Bool
    }

    @Published private(set) var trusted = AXIsProcessTrusted()
    /// Robobuddy had the permission before. If it's gone now, an update made macOS forget it.
    @Published private(set) var wasTrusted = UserDefaults.standard.bool(forKey: "spawnpoint.wasTrusted")
    @Published private(set) var screens: [ScreenInfo] = []

    private var started = false
    private var startedAt = Date()
    private var observers: [NSObjectProtocol] = []
    private var clickMonitor: Any?
    private var launcherTimer: Timer?
    private var trustTimer: Timer?

    private var lastClick: (point: NSPoint, time: Date)?
    private var lastClickOnDock = false
    /// One observer per open app, telling us when one of its windows comes back from the Dock.
    private var minimizeObservers: [pid_t: AXObserver] = [:]
    private var minimizeAttempts: [pid_t: Int] = [:]
    private var lastLauncher: (rect: CGRect, name: String, time: Date)?
    private var launcherVisibleSince: Date?
    private var currentFront: pid_t?
    private var previousFront: pid_t?
    private var watches: [pid_t: WindowWatch] = [:]

    /// Launcher windows (Spotlight and friends), by the name of the app that owns them.
    private static let launchers: [String: String] = ["Spotlight": "Spotlight", "Raycast": "Raycast", "Alfred": "Alfred"]
    /// Parts of macOS that are never moved.
    private static let skipBundleIDs: Set<String> = [
        "com.apple.dock", "com.apple.Spotlight", "com.apple.loginwindow", "com.apple.systemuiserver",
        "com.apple.controlcenter", "com.apple.notificationcenterui", "com.apple.screencaptureui",
        "com.apple.SecurityAgent", "com.apple.UserNotificationCenter",
    ]

    func start(askIfNeeded: Bool) {
        guard !started else { return }
        started = true
        startedAt = Date()
        refreshScreens()
        currentFront = NSWorkspace.shared.frontmostApplication?.processIdentifier

        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                self?.refreshScreens()
            })
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { self?.appLaunched(app) }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { self?.appActivated(app) }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                self?.watches[app.processIdentifier]?.finish()
                self?.stopWatchingMinimizing(app.processIdentifier)
            }
        })

        // Clicks anywhere (the Dock, Finder, Launchpad, links). Mouse clicks need no extra permission.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] e in
            self?.recordClick(left: e.type == .leftMouseDown)
        }

        let poll = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.pollLaunchers() }
        RunLoop.main.add(poll, forMode: .common)
        launcherTimer = poll

        let trust = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.checkTrust() }
        RunLoop.main.add(trust, forMode: .common)
        trustTimer = trust
        checkTrust()

        if askIfNeeded { askOnStartIfNeeded() }
    }

    var isWorking: Bool { SpawnpointStore.shared.enabled && trusted && screens.count > 1 }

    // MARK: Permission

    private func checkTrust() {
        let t = AXIsProcessTrusted()
        if t != trusted { trusted = t }
        if t && !wasTrusted {
            wasTrusted = true
            UserDefaults.standard.set(true, forKey: "spawnpoint.wasTrusted")
        }
        watchMinimizingInAllApps()
    }

    /// Shows macOS's "Robobuddy would like to control this computer" prompt, and the list in System Settings.
    func askForPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        // The prompt doesn't show if Robobuddy is already in the list but turned off, so open the list too.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { Spawnpoint.openAccessibilitySettings() }
    }

    /// After an update macOS keeps a stale "on" switch for the old copy. Remove it and ask again.
    func fixPermission() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        p.arguments = ["reset", "Accessibility", Bundle.main.bundleIdentifier ?? "com.casefresh.robobuddy"]
        if (try? p.run()) != nil { p.waitUntilExit() }
        askForPermission()
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Once per version: explain and ask for the permission if Spawnpoint is on but can't work.
    private func askOnStartIfNeeded() {
        guard SpawnpointStore.shared.enabled, !trusted else { return }
        let key = "spawnpoint.askedVersion"
        guard UserDefaults.standard.string(forKey: key) != AppInfo.version else { return }
        UserDefaults.standard.set(AppInfo.version, forKey: key)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, !self.trusted else { return }
            if self.wasTrusted {
                if Alerts.confirm("Spawnpoint needs permission again",
                                  "macOS forgets Robobuddy's Accessibility permission after each update. Click Fix, then turn Robobuddy on in the list that opens.",
                                  yes: "Fix", no: "Later") { self.fixPermission() }
            } else {
                if Alerts.confirm("Turn on Spawnpoint?",
                                  "Spawnpoint opens each app's window on the screen you opened it from. To move other apps' windows, Robobuddy needs Accessibility permission.\n\nClick Continue, then turn Robobuddy on in the list that opens.",
                                  yes: "Continue", no: "Later") { self.askForPermission() }
            }
        }
    }

    // MARK: Screens

    private func refreshScreens() {
        screens = NSScreen.screens.compactMap { s in
            guard let id = Self.displayID(s) else { return nil }
            return ScreenInfo(id: id, name: s.localizedName, isBuiltIn: CGDisplayIsBuiltin(id) != 0)
        }
    }

    static func displayID(_ s: NSScreen) -> CGDirectDisplayID? {
        s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    static func screen(_ id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { displayID($0) == id }
    }

    /// Converts a Cocoa rectangle (origin bottom-left) to the Accessibility one (origin top-left
    /// of the main screen), which is what window positions use.
    static func toAX(_ r: NSRect) -> CGRect {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
    }

    static func display(forPoint p: NSPoint) -> CGDirectDisplayID? {
        let s = NSScreen.screens.first { $0.frame.insetBy(dx: -1, dy: -1).contains(p) }
        return s.flatMap(displayID)
    }

    /// The screen that holds most of a rectangle (Accessibility coordinates).
    static func display(forAX r: CGRect) -> CGDirectDisplayID? {
        var best: (CGDirectDisplayID, CGFloat)?
        for s in NSScreen.screens {
            guard let id = displayID(s) else { continue }
            let i = toAX(s.frame).intersection(r)
            let area = i.isNull ? 0 : i.width * i.height
            if area > (best?.1 ?? 0) { best = (id, area) }
        }
        return best?.0
    }

    // MARK: Where did you open it from?

    private func pollLaunchers() {
        guard isWorking,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return }
        for w in list {
            guard let owner = w[kCGWindowOwnerName as String] as? String,
                  let name = Self.launchers[owner],
                  let bounds = w[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.width > 200, rect.height > 40
            else { continue }
            if let alpha = w[kCGWindowAlpha as String] as? Double, alpha < 0.05 { continue }
            let now = Date()
            if launcherVisibleSince == nil { launcherVisibleSince = now }
            // A launcher window that never goes away isn't a search box you just used.
            if let since = launcherVisibleSince, now.timeIntervalSince(since) > 60 { return }
            lastLauncher = (rect, name, now)
            return
        }
        launcherVisibleSince = nil
    }

    /// The screen an app was opened from, and a few words saying how we know.
    private func intendedScreen(for pid: pid_t, at t: Date, reopen: Bool) -> (CGDirectDisplayID, String)? {
        var best: (id: CGDirectDisplayID, why: String, time: Date)?
        if let l = lastLauncher, abs(t.timeIntervalSince(l.time)) < 1.5, let id = Self.display(forAX: l.rect) {
            best = (id, "from \(l.name)", l.time)
        }
        if let c = lastClick {
            let age = t.timeIntervalSince(c.time)
            if age > -0.5, age < (reopen ? 1.5 : 3), let id = Self.display(forPoint: c.point),
               best == nil || c.time > best!.time {
                best = (id, "where you clicked", c.time)
            }
        }
        if let best { return (best.id, best.why) }
        // An app that's already open activating by itself, or from ⌘-Tab: leave it alone.
        if reopen { return nil }
        // Keyboard shortcuts and everything else: the screen of the window you were working in.
        let other = currentFront == pid ? previousFront : currentFront
        if let other, other != pid, let f = AX.focusedWindowFrame(pid: other), let id = Self.display(forAX: f) {
            return (id, "where you were working")
        }
        if let id = Self.display(forPoint: NSEvent.mouseLocation) { return (id, "where the pointer is") }
        return nil
    }

    // MARK: Apps opening

    private func shouldHandle(_ app: NSRunningApplication) -> Bool {
        guard isWorking, app.processIdentifier != getpid(), app.activationPolicy == .regular else { return false }
        if let id = app.bundleIdentifier, Self.skipBundleIDs.contains(id) || AppInfo.retiredBundleIDs.contains(id) { return false }
        if let url = app.bundleURL, SpawnpointStore.shared.isExcluded(url) { return false }
        return true
    }

    private func appLaunched(_ app: NSRunningApplication) {
        // Apps that open at login, right after Robobuddy, weren't opened from anywhere.
        guard Date().timeIntervalSince(startedAt) > 20, shouldHandle(app) else { return }
        let when = app.launchDate ?? Date()
        guard let (target, why) = intendedScreen(for: app.processIdentifier, at: when, reopen: false) else { return }
        begin(app, target: target, why: why, seconds: 10, ignoreExisting: false)
    }

    private func appActivated(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        if pid != currentFront {
            previousFront = currentFront
            currentFront = pid
        }
        // An app that's already open, clicked in the Dock or picked in Spotlight, often makes a new
        // window (a browser with no windows open, Finder). Only windows made right now are moved.
        guard SpawnpointStore.shared.includeReopen, !(watches[pid]?.isActive ?? false), shouldHandle(app) else { return }
        if let d = app.launchDate, Date().timeIntervalSince(d) < 10 { return }
        guard let (target, why) = intendedScreen(for: pid, at: Date(), reopen: true) else { return }
        begin(app, target: target, why: why, seconds: 2.5, ignoreExisting: true)
    }

    private func begin(_ app: NSRunningApplication, target: CGDirectDisplayID, why: String, seconds: Double, ignoreExisting: Bool) {
        let pid = app.processIdentifier
        watches[pid]?.finish()
        let watch = WindowWatch(pid: pid, target: target, seconds: seconds)
        watch.onFinish = { [weak self, weak watch] in
            if let watch, self?.watches[pid] === watch { self?.watches[pid] = nil }
        }
        watches[pid] = watch
        watch.start(ignoreExisting: ignoreExisting)
    }

    // MARK: Minimized windows coming back from the Dock

    private func recordClick(left: Bool) {
        let p = NSEvent.mouseLocation
        lastClick = (p, Date())
        lastClickOnDock = left && isWorking && SpawnpointStore.shared.includeUnminimize && Self.isDock(atPoint: p)
    }

    /// Whether the Dock is what's under a point (Cocoa coordinates).
    static func isDock(atPoint p: NSPoint) -> Bool {
        let h = NSScreen.screens.first?.frame.height ?? 0
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.2)
        var el: AXUIElement?
        guard AXUIElementCopyElementAtPosition(sys, Float(p.x), Float(h - p.y), &el) == .success, let el else { return false }
        var pid: pid_t = 0
        guard AXUIElementGetPid(el, &pid) == .success else { return false }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.dock"
    }

    /// Starts listening to every open app for windows coming back from the Dock. Runs every
    /// couple of seconds, so newly opened apps are picked up too.
    private func watchMinimizingInAllApps() {
        guard trusted, SpawnpointStore.shared.enabled, SpawnpointStore.shared.includeUnminimize else { return }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            watchMinimizing(app.processIdentifier)
        }
    }

    private func watchMinimizing(_ pid: pid_t) {
        guard pid != getpid(), minimizeObservers[pid] == nil else { return }
        // An app that's still starting up refuses; try a few times, then leave it be.
        let tries = minimizeAttempts[pid, default: 0]
        guard tries < 5 else { return }
        minimizeAttempts[pid] = tries + 1
        var obs: AXObserver?
        guard AXObserverCreate(pid, spawnpointWindowDeminiaturized, &obs) == .success, let obs else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard AXObserverAddNotification(obs, app, kAXWindowDeminiaturizedNotification as CFString, nil) == .success else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
        minimizeObservers[pid] = obs
    }

    private func stopWatchingMinimizing(_ pid: pid_t) {
        minimizeAttempts[pid] = nil
        guard let obs = minimizeObservers.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
    }

    /// A minimized window just came back. If that was a click on the Dock, bring it to that screen.
    fileprivate func windowDeminiaturized(_ w: AXUIElement) {
        guard isWorking, SpawnpointStore.shared.includeUnminimize, lastClickOnDock,
              let c = lastClick, Date().timeIntervalSince(c.time) < 2,
              let target = Self.display(forPoint: c.point) else { return }
        var pid: pid_t = 0
        if AXUIElementGetPid(w, &pid) == .success, let url = NSRunningApplication(processIdentifier: pid)?.bundleURL,
           SpawnpointStore.shared.isExcluded(url) { return }
        AXUIElementSetMessagingTimeout(w, 0.5)
        // Again a few times: the window is still animating out of the Dock at first.
        for delay in [0.0, 0.3, 0.8, 1.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { Spawnpoint.moveIfNeeded(w, to: target) }
        }
    }

    // MARK: Moving a window

    static func isMovable(_ w: AXUIElement) -> Bool {
        guard AX.string(w, kAXRoleAttribute) == kAXWindowRole else { return false }
        let sub = AX.string(w, kAXSubroleAttribute) ?? ""
        guard sub.isEmpty || sub == kAXStandardWindowSubrole || sub == kAXDialogSubrole else { return false }
        if AX.bool(w, kAXMinimizedAttribute) == true || AX.bool(w, "AXFullScreen") == true { return false }
        guard let f = AX.frame(w), f.width >= 120, f.height >= 80 else { return false }
        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(w, kAXPositionAttribute as CFString, &settable) == .success,
              settable.boolValue else { return false }
        return true
    }

    /// Moves a window onto the target screen if it isn't there. Returns true if it moved it.
    @discardableResult
    static func moveIfNeeded(_ w: AXUIElement, to target: CGDirectDisplayID) -> Bool {
        guard let f = AX.frame(w), let dst = screen(target) else { return false }
        let current = display(forAX: f)
        if current == target { return false }
        if AX.bool(w, "AXFullScreen") == true { return false }
        guard let src = current.flatMap(screen) ?? NSScreen.screens.first else { return false }
        AX.setFrame(w, relocate(f, from: toAX(src.visibleFrame), to: toAX(dst.visibleFrame)))
        return true
    }

    /// Where a window goes on the new screen: the same size (shrunk to fit) and the same relative
    /// place, so a window in the top-left corner stays top-left and a centered one stays centered.
    /// A window that filled the old screen fills the new one. All rectangles use the same coordinates.
    static func relocate(_ f: CGRect, from s: CGRect, to d: CGRect) -> CGRect {
        if f.width >= s.width - 8 && f.height >= s.height - 8 { return d }
        let w = min(f.width, d.width), h = min(f.height, d.height)
        func share(_ pos: CGFloat, _ start: CGFloat, _ room: CGFloat) -> CGFloat {
            room > 1 ? min(max((pos - start) / room, 0), 1) : 0.5
        }
        let fx = share(f.minX, s.minX, s.width - f.width)
        let fy = share(f.minY, s.minY, s.height - f.height)
        return CGRect(x: (d.minX + fx * (d.width - w)).rounded(),
                      y: (d.minY + fy * (d.height - h)).rounded(),
                      width: w, height: h)
    }

    /// Checks of the placement math, for the GitHub build's self-test.
    static func selfTestChecks() -> [String: Bool] {
        let laptop = CGRect(x: 0, y: 25, width: 1440, height: 875)
        let external = CGRect(x: 1440, y: 0, width: 2560, height: 1415)
        return [
            "full window fills new screen":
                relocate(CGRect(x: 0, y: 25, width: 1440, height: 875), from: laptop, to: external) == external,
            "top-left stays top-left":
                relocate(CGRect(x: 0, y: 25, width: 800, height: 600), from: laptop, to: external)
                    == CGRect(x: 1440, y: 0, width: 800, height: 600),
            "centered stays centered":
                relocate(CGRect(x: 250, y: 200, width: 500, height: 400),
                         from: CGRect(x: 0, y: 0, width: 1000, height: 800),
                         to: CGRect(x: 1000, y: 0, width: 2000, height: 1000))
                    == CGRect(x: 1750, y: 300, width: 500, height: 400),
            "too big shrinks to fit":
                relocate(CGRect(x: 0, y: 0, width: 2500, height: 1500),
                         from: CGRect(x: 0, y: 0, width: 3000, height: 2000),
                         to: CGRect(x: 3000, y: 0, width: 1000, height: 800))
                    == CGRect(x: 3000, y: 0, width: 1000, height: 800),
        ]
    }
}

// MARK: - Watching one app for new windows

private func spawnpointWindowDeminiaturized(_ observer: AXObserver, _ element: AXUIElement,
                                           _ notification: CFString, _ refcon: UnsafeMutableRawPointer?) {
    Spawnpoint.shared.windowDeminiaturized(element)
}

private func spawnpointWindowCreated(_ observer: AXObserver, _ element: AXUIElement,
                                     _ notification: CFString, _ refcon: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    Unmanaged<WindowWatch>.fromOpaque(refcon).takeUnretainedValue().windowCreated(element)
}

private final class WindowWatch {
    let pid: pid_t
    let target: CGDirectDisplayID
    let deadline: Date
    let app: AXUIElement
    var onFinish: (() -> Void)?

    private var observer: AXObserver?
    private var seen: [AXUIElement] = []
    private var timer: Timer?
    private(set) var isActive = true

    init(pid: pid_t, target: CGDirectDisplayID, seconds: Double) {
        self.pid = pid
        self.target = target
        self.deadline = Date().addingTimeInterval(seconds)
        self.app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)   // never let a busy app freeze Robobuddy
    }

    func start(ignoreExisting: Bool) {
        if ignoreExisting { seen = AX.windows(app) }
        attachObserver()
        // Also look every quarter second: some windows appear before the observer is ready,
        // and some apps don't announce new windows.
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    private func attachObserver() {
        guard observer == nil else { return }
        var obs: AXObserver?
        guard AXObserverCreate(pid, spawnpointWindowCreated, &obs) == .success, let obs else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        // Fails until a just-opened app has finished starting up; tick() tries again.
        guard AXObserverAddNotification(obs, app, kAXWindowCreatedNotification as CFString, refcon) == .success else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
        observer = obs
    }

    private func tick() {
        guard isActive else { return }
        if Date() > deadline || NSRunningApplication(processIdentifier: pid) == nil { finish(); return }
        if observer == nil { attachObserver() }
        for w in AX.windows(app) { consider(w) }
    }

    func windowCreated(_ w: AXUIElement) {
        guard isActive else { return }
        AXUIElementSetMessagingTimeout(w, 0.5)
        consider(w)
    }

    private func consider(_ w: AXUIElement) {
        guard !seen.contains(where: { CFEqual($0, w) }), Spawnpoint.isMovable(w) else { return }
        seen.append(w)
        place(w, check: 0)
    }

    /// Moves the window, then checks again a few times: some apps put a new window back where
    /// it was last time a moment after opening it.
    private func place(_ w: AXUIElement, check: Int) {
        Spawnpoint.moveIfNeeded(w, to: target)
        let delays: [Double] = [0.35, 1.0, 2.0]
        guard check < delays.count else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delays[check]) { [weak self] in
            self?.place(w, check: check + 1)
        }
    }

    func finish() {
        guard isActive else { return }
        isActive = false
        timer?.invalidate()
        timer = nil
        if let obs = observer {
            AXObserverRemoveNotification(obs, app, kAXWindowCreatedNotification as CFString)
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
            observer = nil
        }
        // Stay around a little longer so the last re-checks can run.
        let done = onFinish
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { done?() }
    }
}

// MARK: - Accessibility helpers

enum AX {
    static func copy(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success else { return nil }
        return v
    }

    static func string(_ e: AXUIElement, _ name: String) -> String? { copy(e, name) as? String }
    static func bool(_ e: AXUIElement, _ name: String) -> Bool? { copy(e, name) as? Bool }

    static func windows(_ app: AXUIElement) -> [AXUIElement] {
        (copy(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
    }

    static func frame(_ w: AXUIElement) -> CGRect? {
        guard let p = copy(w, kAXPositionAttribute), let s = copy(w, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point),
              AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    static func setFrame(_ w: AXUIElement, _ r: CGRect) {
        var point = r.origin
        var size = r.size
        guard let p = AXValueCreate(.cgPoint, &point), let s = AXValueCreate(.cgSize, &size) else { return }
        // Position, then size, then position again: some apps refuse a size that doesn't fit
        // where the window currently is.
        AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, p)
        AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, s)
        AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, p)
    }

    static func focusedWindowFrame(pid: pid_t) -> CGRect? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard let v = copy(app, kAXFocusedWindowAttribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        let w = v as! AXUIElement
        AXUIElementSetMessagingTimeout(w, 0.3)
        return frame(w)
    }
}

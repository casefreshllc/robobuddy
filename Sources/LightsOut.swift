// Lights Out: when you close the laptop's lid with an external screen connected, the external
// screen goes dark too. Normally macOS switches to "clamshell mode" and keeps using the external
// screen. A USB-C monitor keeps charging the Mac while it's dark (Robobuddy never touches power).
//
// How it works: macOS reports whether the lid is closed (AppleClamshellState on IOPMrootDomain).
// Robobuddy checks it whenever the screens change (closing the lid takes the built-in screen
// away) and once a second as a backup. When the lid goes from open to closed and an external
// screen is connected, it waits a moment, then either puts the screens to sleep
// (`pmset displaysleepnow`, the Mac keeps running) or puts the Mac to sleep (`pmset sleepnow`).
// Neither needs a password or any permission. Opening the lid wakes everything as usual.

import AppKit
import IOKit
import IOKit.pwr_mgt

enum LightsOutAction: String, CaseIterable, Identifiable {
    case displaySleep, systemSleep
    var id: String { rawValue }

    var title: String {
        switch self {
        case .displaySleep: return "Turn off the screens (the Mac keeps running)"
        case .systemSleep: return "Put the Mac to sleep"
        }
    }

    var short: String {
        switch self {
        case .displaySleep: return "Screens off"
        case .systemSleep: return "Mac sleeps"
        }
    }
}

// MARK: - Settings

final class LightsOutStore: ObservableObject {
    static let shared = LightsOutStore()

    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: "lightsout.enabled") }
    }
    @Published var action: LightsOutAction {
        didSet { UserDefaults.standard.set(action.rawValue, forKey: "lightsout.action") }
    }
    /// Seconds to wait after the lid closes, so macOS can finish switching screens first.
    @Published var delay: Double {
        didSet { UserDefaults.standard.set(delay, forKey: "lightsout.delay") }
    }
    /// If something wakes the screens by itself while the lid is still closed, turn them off again.
    @Published var keepDark: Bool {
        didSet { UserDefaults.standard.set(keepDark, forKey: "lightsout.keepDark") }
    }

    static let delays: [Double] = [0, 2, 5, 10]

    private init() {
        let d = UserDefaults.standard
        enabled = d.object(forKey: "lightsout.enabled") as? Bool ?? true
        action = LightsOutAction(rawValue: d.string(forKey: "lightsout.action") ?? "") ?? .displaySleep
        delay = d.object(forKey: "lightsout.delay") as? Double ?? 2
        keepDark = d.object(forKey: "lightsout.keepDark") as? Bool ?? true
    }
}

// MARK: - Engine

final class LightsOut: ObservableObject {
    static let shared = LightsOut()

    /// nil when the Mac has no lid (or macOS doesn't say).
    @Published private(set) var lidClosed: Bool?
    @Published private(set) var externalScreens = 0
    /// What happened last, for the panel ("Lid closed at 12:52: screens turned off").
    @Published private(set) var lastEvent = ""

    private var started = false
    private var acts = true
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    private var pending: DispatchWorkItem?
    /// Keeping the screens dark while the lid stays closed.
    private var keepingDark = false
    private var darkenedAt = Date.distantPast

    private var store: LightsOutStore { .shared }

    /// `acts: false` (the build's self-test) watches the lid but never turns anything off.
    func start(acts: Bool) {
        guard !started else { return }
        started = true
        self.acts = acts
        lidClosed = Self.readLidClosed()
        externalScreens = Self.externalDisplays().count

        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                self?.check()
            })
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.check() })
        }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.check() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func check() {
        let closed = Self.readLidClosed()
        let ext = Self.externalDisplays().count
        if ext != externalScreens { externalScreens = ext }
        let was = lidClosed
        if closed != lidClosed { lidClosed = closed }

        if Self.shouldAct(wasClosed: was, isClosed: closed, externalScreens: ext, enabled: store.enabled) {
            lidJustClosed()
        } else if was == true && closed == false {
            lidJustOpened()
        }
        if keepingDark { keepDark() }
    }

    /// The one decision: act only when the lid goes from open to closed, Lights Out is on and an
    /// external screen is connected. (With no external screen the Mac sleeps by itself anyway.)
    static func shouldAct(wasClosed: Bool?, isClosed: Bool?, externalScreens: Int, enabled: Bool) -> Bool {
        enabled && wasClosed == false && isClosed == true && externalScreens > 0
    }

    private func lidJustClosed() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, Self.readLidClosed() == true, self.store.enabled else { return }
            self.perform(self.store.action, reason: "Lid closed")
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + store.delay, execute: work)
    }

    private func lidJustOpened() {
        pending?.cancel()
        pending = nil
        keepingDark = false
        // Opening the lid wakes the screens by itself; this makes sure the external one comes back too.
        if acts {
            var id: IOPMAssertionID = 0
            if IOPMAssertionDeclareUserActivity("Robobuddy Lights Out: lid opened" as CFString, kIOPMUserActiveLocal, &id) == kIOReturnSuccess {
                IOPMAssertionRelease(id)
            }
        }
    }

    private func perform(_ action: LightsOutAction, reason: String) {
        let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)
        switch action {
        case .displaySleep:
            lastEvent = "\(reason) at \(time): screens turned off"
            keepingDark = store.keepDark
            sleepScreens()
        case .systemSleep:
            lastEvent = "\(reason) at \(time): Mac put to sleep"
            keepingDark = false
            if acts { Self.pmset("sleepnow") }
        }
    }

    private func sleepScreens() {
        darkenedAt = Date()
        if acts { Self.pmset("displaysleepnow") }
    }

    /// While the lid stays closed: if a screen woke up by itself (an app or a notification),
    /// turn it off again. If you woke it (a key or the mouse on an external keyboard), leave it on
    /// until the lid is opened and closed again.
    private func keepDark() {
        guard lidClosed == true, store.enabled, store.action == .displaySleep else { keepingDark = false; return }
        guard Date().timeIntervalSince(darkenedAt) > 5 else { return }
        let awake = Self.externalDisplays().contains { CGDisplayIsAsleep($0) == 0 }
        guard awake else { return }
        if Self.secondsSinceInput() < 5 {
            keepingDark = false
            lastEvent = "You woke the screens, so they stay on until you open and close the lid again"
        } else {
            sleepScreens()
        }
    }

    /// The "try it" button: turns the screens off now (moving the mouse wakes them).
    func sleepScreensNow() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { Self.pmset("displaysleepnow") }
    }

    // MARK: macOS

    static func readLidClosed() -> Bool? {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        guard let v = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() else { return nil }
        return v as? Bool
    }

    /// Connected screens other than the laptop's own, awake or asleep.
    static func externalDisplays() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 }
    }

    static func secondsSinceInput() -> Double {
        let types: [CGEventType] = [.keyDown, .flagsChanged, .mouseMoved, .leftMouseDown, .rightMouseDown,
                                    .otherMouseDown, .scrollWheel, .leftMouseDragged]
        return types.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? .infinity
    }

    private static func pmset(_ arg: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = [arg]
        try? p.run()
    }

    /// Checks of the decision, for the GitHub build's self-test.
    static func selfTestChecks() -> [String: Bool] {
        [
            "closing the lid with an external screen acts": shouldAct(wasClosed: false, isClosed: true, externalScreens: 1, enabled: true),
            "closing with no external screen does nothing": !shouldAct(wasClosed: false, isClosed: true, externalScreens: 0, enabled: true),
            "turned off does nothing": !shouldAct(wasClosed: false, isClosed: true, externalScreens: 1, enabled: false),
            "lid already closed at start does nothing": !shouldAct(wasClosed: nil, isClosed: true, externalScreens: 1, enabled: true),
            "staying closed does nothing": !shouldAct(wasClosed: true, isClosed: true, externalScreens: 1, enabled: true),
            "opening does nothing": !shouldAct(wasClosed: true, isClosed: false, externalScreens: 1, enabled: true),
            "no lid does nothing": !shouldAct(wasClosed: nil, isClosed: nil, externalScreens: 1, enabled: true),
        ]
    }
}

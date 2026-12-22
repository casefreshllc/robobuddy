# Robobuddy

Your Mac utilities in one menu bar app. Click the little robot in the menu bar to open its panel: a row of icon tabs at the top, one per feature, with quick actions and toggles. Heavier editing lives in the Settings window.

Every feature keeps working in the background all the time. The tabs only choose what the panel shows.

Robobuddy replaces two earlier apps, **LaunchKey** and **Switchboard**, and brings over their settings the first time you open it.

## Features

### LaunchKey: open apps with keyboard shortcuts

- Give any app its own global shortcut. It opens the app, or brings it to the front if it's already open.
- Press the same shortcut again to put the app away (you can turn this off). Works with [Vorssaint](https://github.com/vorssaintapp/vorssaint-utils)'s **Auto Quit**: when it's on, the app quits instead of hiding, except apps on Vorssaint's exception list.
- Shortcuts are registered directly with macOS, the same way Alfred and Raycast do it, so they're more reliable than Shortcuts-app shortcuts. No Accessibility permission needed.
- **Panel:** click an app to open it, and switch the "press again" behavior on or off.
- **Settings:** add or remove apps (**+** / **−**), click a shortcut to change it (⌫ removes it, Esc cancels) and drag to reorder. Clashes with another app or macOS are caught right away.

### Switchboard: open files in the right app by name

- Rules like "file name contains `(PrusaXL)` → PrusaSlicer". They're checked top to bottom and the first match wins. When nothing matches, the file type's default app opens it.
- Only the file types you list (like `.3mf`) go through Robobuddy. Every other file type is completely ignored and opens normally.
- **Panel:** see each file type's status (**Active**, or **Not active** with a **Fix** button), turn rules on and off, and try a file name to see where it would go.
- **Settings:** add and edit rules and file types, pick apps, and choose whether matching respects upper/lower case.

### Spawnpoint: windows open on the screen you opened the app from

- With more than one screen (say your laptop and an external display), an app's window opens on the screen you opened it from: the Dock you clicked, the screen Spotlight was showing on (Raycast and Alfred work too), or the Finder window you double-clicked in. Opened with a keyboard shortcut, it opens on the screen of the window you were working in.
- A minimized window you bring back by clicking the Dock (its thumbnail or its app's icon) comes back on the screen where you clicked, not the one you minimized it on. You can turn this part off.
- An app that's already open counts too when it makes a new window right after a Dock click or Spotlight (a browser with no windows open, Finder). You can turn this part off.
- A moved window keeps its size and its place on the screen (shrunk if the new screen is smaller), and a window that filled the old screen fills the new one. Windows already on the right screen and full-screen windows are left alone.
- **Panel:** turn it on or off, see the permission status, and your screens.
- **Settings:** choose apps to leave alone, and whether already-open apps count.
- Needs **Accessibility** permission (System Settings → Privacy & Security → Accessibility) to move other apps' windows. Because Robobuddy isn't signed by Apple, macOS forgets this permission after each update; Robobuddy says so and its **Fix** button asks again.

### Lights Out: close the lid, the external screen goes dark

- Normally, closing a MacBook's lid with an external screen connected keeps the Mac going on that screen ("clamshell mode"). With Lights Out, closing the lid turns the external screen off too.
- Pick what happens: **Screens off** (the Mac keeps running, so downloads and music carry on) or **Mac sleeps**. Opening the lid brings everything back.
- A USB-C monitor keeps charging the Mac while its screen is off. Robobuddy never touches power. If your Mac stops charging, turn on the monitor's own "charging while off" setting (on Dell monitors: Personalize → USB-C Charging → On in Off Mode).
- While the lid stays closed, the screens stay dark: if an external mouse, keyboard or a notification wakes them (or wakes the Mac), Robobuddy turns them off again (or puts the Mac back to sleep) within about half a second. Open the lid to use the Mac again. You can turn this off in Settings.
- **Panel:** turn it on or off, choose Screens off or Mac sleeps, and see the lid and your screens.
- **Settings:** how long to wait after the lid closes, and whether to keep the screens dark.
- Needs no permissions.

## 1-click updates

When a new version is out, the panel shows **Update**. Click it, and Robobuddy downloads the new version, checks its fingerprint, closes, replaces itself and opens again. Your settings are kept. You can also use **Settings → General → Check for Updates**.

## Install

1. Download `Robobuddy-<version>.dmg` from [Releases](../../releases), open it and drag **Robobuddy** into **Applications**.
2. Open it. The first time, Robobuddy:
   - offers to quit LaunchKey and Switchboard if they're running (they'd fight over the same shortcuts and files),
   - brings over your LaunchKey apps and shortcuts and your Switchboard rules and file types,
   - turns on Open at Login and makes itself the app that opens your listed file types.
3. Once everything works, delete LaunchKey and Switchboard from Applications.

If macOS says the app can't be opened because it's from an unidentified developer, right-click it, choose **Open**, then **Open** again. You only have to do this once.

## Build it yourself

You need the Xcode Command Line Tools (`xcode-select --install`), then:

```bash
./build.sh        # makes build/Robobuddy.app and dist/Robobuddy-<version>.dmg
```

Requires macOS 13 (Ventura) or later. Runs on Apple silicon and Intel Macs.

## Releasing an update

Change the number in `VERSION` and push to `main`. GitHub builds and tests the app, then publishes a release with the `.dmg` and a `latest.json` that the in-app updater reads.

## Adding a feature

Each feature is its own source file plus a tab: add a case to `Feature` (panel tab) and `SettingsPage` (Settings page), and a view for each.

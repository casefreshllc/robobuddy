import AppKit

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// Menu bar only. The Settings window switches this to .regular while it's open.
app.setActivationPolicy(.accessory)
app.run()

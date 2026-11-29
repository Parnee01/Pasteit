import AppKit

// Pasteit lives in the menu bar: no Dock icon, no window until it is asked for.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

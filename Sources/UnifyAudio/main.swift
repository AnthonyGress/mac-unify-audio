import AppKit

// NSApplication must exist before the delegate creates its windows.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

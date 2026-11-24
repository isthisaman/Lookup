import AppKit

/// Used only to report startup time when LOOKUP_TIMING=1 is set.
let launchStart = CFAbsoluteTimeGetCurrent()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()

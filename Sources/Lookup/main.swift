import AppKit

/// Used only to report startup time when LOOKUP_TIMING=1 is set.
let launchStart = CFAbsoluteTimeGetCurrent()

// Started as the helper that reads a scanned book's text (OCR)? Then it reads, and exits here: no app, no window.
OCRHelper.runIfRequested()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()

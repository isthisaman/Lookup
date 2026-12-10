import AppKit
import Sparkle

// When Lookup started, for the startup time LOOKUP_TIMING=1 reports (AppDelegate.swift).
launchStart = CFAbsoluteTimeGetCurrent()

// Started as a helper that reads a scanned book's text (OCR) or a book's Contents? Then it reads, and exits here: no
// app, no window.
OCRHelper.runIfRequested()
ContentsHelper.runIfRequested()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
Updates.checker = SparkleUpdates()
app.setActivationPolicy(.regular)
app.run()

/// Sparkle behind `UpdateChecker` (Updates.swift). Here because only the app links Sparkle, not the checks, which
/// compile everything but this file. Sparkle's controller is made in `start()`, not at launch.
@MainActor
final class SparkleUpdates: UpdateChecker {
    private var controller: SPUStandardUpdaterController?

    func start() {
        guard controller == nil else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    }

    var canCheckForUpdates: Bool { controller?.updater.canCheckForUpdates ?? false }

    func checkForUpdates() { controller?.checkForUpdates(nil) }
}

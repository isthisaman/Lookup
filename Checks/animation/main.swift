import AppKit
@testable import Lookup

// Animation checks for the tab bar slide. No key presses: drives Preferences directly,
// so it works even while another app has keyboard focus (the window just has to be on screen).
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class AnimHarness {
    let outDir = ProcessInfo.processInfo.environment["HARNESS_OUT"] ?? "/tmp"
    var failures = 0, passes = 0

    var reader: ReaderWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.first { $0.window?.isVisible == true }
    }
    var content: NSView? { reader?.window?.contentView }
    var pdf: NSRect { reader?.selectedTab?.pdfView?.frame ?? .zero }
    var titlebar: CGFloat { (content?.bounds.height ?? 0) - (reader?.window?.contentLayoutRect.height ?? 0) }

    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok { passes += 1 } else { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")"); fflush(stdout)
    }
    func pause(_ ms: UInt64) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
    func snapshot(_ name: String) {
        guard let view = content, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
    }

    func run() async {
        await pause(800)
        reader?.window?.orderFrontRegardless()
        await pause(300)
        let visible = reader?.window?.occlusionState.contains(.visible) == true
        print("window on screen: \(visible)")
        guard visible else { print("ABORT  window is covered; the display link only runs for visible windows"); failures += 1; return }

        Preferences.tabBarAnimationDuration = 0.25
        let shown = pdf
        check("starts with sidebar shown", shown.minX > 140, "\(shown)")

        let fullWidth = content!.bounds.width
        // Hide, sampling the page frame while it slides.
        var samples: [NSRect] = []
        Preferences.tabsHidden = true
        check("hide does not jump to the end", pdf.minX > 100, "\(pdf.minX)")
        for _ in 0..<14 { await pause(20); samples.append(pdf) }
        await pause(200)
        let xs = samples.map(\.minX)
        let moving = samples.filter { $0.minX > 0 && $0.minX < shown.minX }
        check("page slides through in-between positions", moving.count >= 4, xs.map { "\(Int($0))" }.joined(separator: ","))
        check("page only moves one way while hiding", zip(xs, xs.dropFirst()).allSatisfy { $0 >= $1 })
        check("page keeps its final (full) width while sliding, no per-frame resize",
              moving.allSatisfy { $0.width == fullWidth }, moving.map { "\(Int($0.width))" }.joined(separator: ","))
        check("hidden end state matches instant hide",
              pdf == NSRect(x: 0, y: titlebar, width: fullWidth, height: content!.bounds.height - titlebar), "\(pdf)")

        // Show again, sampling.
        samples = []
        Preferences.tabsHidden = false
        for _ in 0..<14 { await pause(20); samples.append(pdf) }
        await pause(200)
        let showing = samples.filter { $0.minX > 0 && $0.minX < shown.minX }
        check("show: page keeps its final (narrower) width while sliding", !showing.isEmpty && showing.allSatisfy { $0.width == shown.width },
              showing.map { "\(Int($0.minX))/\(Int($0.width))" }.joined(separator: ","))
        check("shown end state matches the start", pdf == shown, "\(pdf)")

        // Reverse halfway: hide, then show again after ~80 ms.
        Preferences.tabsHidden = true
        await pause(80)
        let midway = pdf.minX
        Preferences.tabsHidden = false
        var back: [CGFloat] = []
        for _ in 0..<10 { await pause(10); back.append(pdf.minX) }
        check("reversing turns around smoothly (no jump back)", back.allSatisfy { $0 >= midway - 1 } && zip(back, back.dropFirst()).allSatisfy { $0 <= $1 },
              "midway \(Int(midway)) → " + back.map { "\(Int($0))" }.joined(separator: ","))
        await pause(300)
        check("reversed slide ends fully shown", pdf == shown, "\(pdf)")

        // Duration 0 = instant.
        Preferences.tabBarAnimationDuration = 0
        Preferences.tabsHidden = true
        check("duration 0 hides instantly", pdf.minX == 0, "\(pdf.minX)")
        Preferences.tabsHidden = false
        check("duration 0 shows instantly", pdf == shown)

        // Top bar slides too.
        Preferences.tabBarAnimationDuration = 0.25
        Preferences.tabPosition = .top
        check("switching position is instant", pdf.minY == titlebar + ReaderContentView.topBarHeight + 1, "\(pdf)")
        let topShown = pdf
        Preferences.tabsHidden = true
        await pause(100)
        check("top bar: page top between bar and title bar mid-slide", pdf.minY > titlebar && pdf.minY < topShown.minY, "\(pdf.minY)")
        check("top bar: page keeps its final height while sliding", pdf.height == content!.bounds.height - titlebar, "\(pdf.height)")
        await pause(350)
        check("top bar hidden: page starts under the title bar", pdf.minY == titlebar, "\(pdf)")
        Preferences.tabsHidden = false
        await pause(450)
        check("top bar shown again", pdf == topShown, "\(pdf)")
        Preferences.tabPosition = .side
        await pause(100)

        // A long slide, to measure the per-frame cost on the 500-page PDF.
        Preferences.tabBarAnimationDuration = 1.0
        Preferences.tabsHidden = true
        await pause(1300)
        Preferences.tabsHidden = false
        await pause(1300)

        // Slow slides just for mid-slide pictures (snapshots stall the main thread, so not timed).
        Preferences.tabsHidden = true
        await pause(450); snapshot("anim-hide-mid")
        await pause(800)
        Preferences.tabPosition = .top
        Preferences.tabsHidden = false
        await pause(450); snapshot("anim-top-show-mid")
        await pause(800)
        Preferences.tabPosition = .side

        // Closing the window mid-slide must not crash or leave the display link running.
        Preferences.tabBarAnimationDuration = 0.5
        Preferences.tabsHidden = true
        await pause(60)
        weak var weakReader = reader
        weak var weakContent = content
        reader?.window?.close()
        await pause(400)
        check("closing mid-slide releases the window and its view", weakReader == nil && weakContent == nil,
              "controller alive: \(weakReader != nil), view alive: \(weakContent != nil)")

        print("RESULT \(passes) passed, \(failures) failed"); fflush(stdout)
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = AnimHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()

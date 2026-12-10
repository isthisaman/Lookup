import AppKit
import PDFKit
import ObjectiveC
@testable import Lookup

// Window-free: Lookup's page views keep PDFKit's own page analysis off, and PDFKit can read a page view's document
// from its own queues without stopping the app. With analysis on, PDFKit scanned the pages in view with Vision for
// form fields: with a scanned book the window froze for minutes, and on pages of the owner's kinetic.pdf and
// Archisman.pdf where it found "fields" it read `document` on its queue, which a main-actor override of `document`
// turned into a crash (2026-11-29).
launchStart = CFAbsoluteTimeGetCurrent()

setvbuf(stdout, nil, _IOLBF, 0)   // each line written at once: a regression here crashes the process
nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    let view = ReaderView()
    let switchExists = view.responds(to: NSSelectorFromString("setDocumentAnalysisEnabled:"))
    if switchExists {
        check("a new page view has PDFKit's page analysis off", view.value(forKey: "documentAnalysisEnabled") as? Bool == false)
    } else {
        print("INFO  this PDFKit has no documentAnalysisEnabled switch (nothing to turn off)")
    }

    // `document` must stay PDFKit's own: an override would be main-actor only.
    let getter = #selector(getter: PDFView.document), setter = #selector(setter: PDFView.document)
    check("ReaderView doesn't override document (PDFKit reads it off the main thread)",
          class_getMethodImplementation(ReaderView.self, getter) == class_getMethodImplementation(PDFView.self, getter)
          && class_getMethodImplementation(ReaderView.self, setter) == class_getMethodImplementation(PDFView.self, setter))

    let url = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Checks/out/pdfs/a.pdf")
    guard let document = PDFDocument(url: url) else { check("test PDF opens", false, url.path); return }
    view.frame = NSRect(x: 0, y: 0, width: 600, height: 800)
    var notices = 0
    let observer = NotificationCenter.default.addObserver(forName: .PDFViewDocumentChanged, object: view, queue: nil) { _ in notices += 1 }
    view.document = document
    check("setting a PDF posts the notice the page box listens to", notices == 1, "\(notices)")
    if switchExists {
        check("analysis is still off with a PDF set", view.value(forKey: "documentAnalysisEnabled") as? Bool == false)
    }

    // What PDFKit's analysis did on its queue. With the old override this stopped the process here.
    nonisolated(unsafe) let unsafeView = view
    let done = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var read: PDFDocument?
    DispatchQueue.global().async {
        read = unsafeView.value(forKey: "document") as? PDFDocument
        done.signal()
    }
    let finished = done.wait(timeout: .now() + 5) == .success
    check("reading document on another thread works", finished && read === document)

    view.document = nil
    check("taking the PDF away posts the notice too", notices == 2, "\(notices)")
    NotificationCenter.default.removeObserver(observer)
}

print("RESULT \(failures == 0 ? "PASS" : "FAIL")")
exit(failures == 0 ? 0 : 1)

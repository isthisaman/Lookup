import AppKit
import ObjectiveC

/// Compiled into every test app. Unless HARNESS_QUIET=0, the app stays out of the owner's way:
/// no Dock icon, it never activates (so it never takes keyboard focus), and every window it shows is
/// fully transparent, click-through and floating above everything on every desktop. Such windows still
/// count as visible to macOS (never "covered"), so layout and slide animations run normally. Anything that needs keyboard focus can't run quietly; the test
/// apps skip those checks, and they're run only when the owner allows it (HARNESS_QUIET=0).
@MainActor
enum QuietMode {
    static let isOn = ProcessInfo.processInfo.environment["HARNESS_QUIET"] != "0"

    /// Call right after `NSApplication.shared`, before any window exists.
    static func setUp() {
        // Test apps never search the owner's real folders (~/Downloads is privacy-protected: scanning it makes
        // macOS put up an access prompt for the test app, which also steals focus). A check that tests folder
        // search turns it on with its own folder.
        UserDefaults.standard.register(defaults: ["searchesFolders": false])
        guard isOn else {
            NSApp.setActivationPolicy(.regular)
            return
        }
        NSApp.setActivationPolicy(.accessory)
        hideWindowsBeforeShowing()
        neverActivate()
    }

    /// Every way a window gets on screen goes through one of these; make it invisible first.
    private static func hideWindowsBeforeShowing() {
        typealias WithObject = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        for name in ["orderFront:", "makeKeyAndOrderFront:"] {
            let selector = NSSelectorFromString(name)
            guard let method = class_getInstanceMethod(NSWindow.self, selector) else { continue }
            let original = unsafeBitCast(method_getImplementation(method), to: WithObject.self)
            let replacement: @convention(block) (AnyObject, AnyObject?) -> Void = { window, sender in
                hide(window)
                original(window, selector, sender)
            }
            method_setImplementation(method, imp_implementationWithBlock(replacement))
        }

        typealias Plain = @convention(c) (AnyObject, Selector) -> Void
        let regardless = NSSelectorFromString("orderFrontRegardless")
        if let method = class_getInstanceMethod(NSWindow.self, regardless) {
            let original = unsafeBitCast(method_getImplementation(method), to: Plain.self)
            let replacement: @convention(block) (AnyObject) -> Void = { window in
                hide(window)
                original(window, regardless)
            }
            method_setImplementation(method, imp_implementationWithBlock(replacement))
        }

        typealias Ordering = @convention(c) (AnyObject, Selector, Int, Int) -> Void
        let order = NSSelectorFromString("orderWindow:relativeTo:")
        if let method = class_getInstanceMethod(NSWindow.self, order) {
            let original = unsafeBitCast(method_getImplementation(method), to: Ordering.self)
            let replacement: @convention(block) (AnyObject, Int, Int) -> Void = { window, mode, other in
                if mode != NSWindow.OrderingMode.out.rawValue { hide(window) }
                original(window, order, mode, other)
            }
            method_setImplementation(method, imp_implementationWithBlock(replacement))
        }
    }

    private nonisolated static func hide(_ object: AnyObject) {
        nonisolated(unsafe) let object = object   // AppKit calls these on the main thread
        MainActor.assumeIsolated {
            guard let window = object as? NSWindow else { return }
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            // Above the owner's windows and on every desktop (full-screen apps too), so macOS never
            // considers it covered and keeps running its animations. It's invisible either way.
            window.level = .statusBar
            window.collectionBehavior.formUnion([.canJoinAllSpaces, .fullScreenAuxiliary])
        }
    }

    /// The app (and the test code) may ask to come to the front; quietly, it doesn't.
    private static func neverActivate() {
        typealias Plain = @convention(c) (AnyObject, Selector) -> Void
        typealias WithFlag = @convention(c) (AnyObject, Selector, Bool) -> Void
        if let method = class_getInstanceMethod(NSApplication.self, NSSelectorFromString("activate")) {
            let noOp: @convention(block) (AnyObject) -> Void = { _ in }
            method_setImplementation(method, imp_implementationWithBlock(noOp))
        }
        if let method = class_getInstanceMethod(NSApplication.self, NSSelectorFromString("activateIgnoringOtherApps:")) {
            let noOp: @convention(block) (AnyObject, Bool) -> Void = { _, _ in }
            method_setImplementation(method, imp_implementationWithBlock(noOp))
        }
        _ = (Plain.self, WithFlag.self)
    }
}

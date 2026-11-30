import AppKit

/// Checking for and installing new versions (Lookup ▸ Check for Updates…, and automatic checks once a day if the user
/// agrees: Sparkle asks on the second launch). Sparkle does the work, but only the app itself links it: main.swift
/// sets `Updates.checker`. The checks compile Sources/Lookup without main.swift, so for them it's nil and the menu item
/// is greyed out.
///
/// The feed is `SUFeedURL` in Info.plist (appcast.xml attached to the latest GitHub release, made by release.sh);
/// each update is checked against `SUPublicEDKey` (its private half is in the owner's login keychain) and must be
/// signed with the same certificate as the installed app.
@MainActor
protocol UpdateChecker: AnyObject {
    /// Starts Sparkle: from here on it schedules its own checks. Called a moment after launch.
    func start()
    /// False until started and while a check is already running.
    var canCheckForUpdates: Bool { get }
    /// A check the user asked for: Sparkle shows what it found, including "You're up to date".
    func checkForUpdates()
}

@MainActor
enum Updates {
    static var checker: UpdateChecker?

    /// How long after launch Sparkle starts: well after the first window has drawn, so it costs launch nothing.
    static let startDelay: TimeInterval = 1
}

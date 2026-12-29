// Updates.swift lets Channelwrite update itself, with Sparkle (sparkle-project.org, MIT licence).
// It works the same way as Clearcopy's update check, so one signing key serves both apps.
//
// How it works:
//   - Each GitHub release carries appcast.xml, a small feed that names the newest version and
//     its download. Info.plist's SUFeedURL points at the latest release's copy.
//   - Channelwrite checks the feed once a day unless you choose otherwise (Channelwrite >
//     Automatic Updates), or when you choose Channelwrite > Check for Updates….
//   - A newer version is offered in Sparkle's own window, with its release notes. Install
//     downloads it, checks it, replaces Channelwrite and opens it again.
//   - Each download must carry a signature made with the author's private key (kept in the
//     Keychain). Info.plist's SUPublicEDKey checks it, before the download is unpacked
//     (SUVerifyUpdateBeforeExtraction). Sparkle also checks that the download is signed by the
//     same Apple developer as the copy it replaces, so a download that isn't the author's is refused.
//   - Channelwrite is not sandboxed, so Sparkle replaces it directly, without a helper service.
//
// To try an update before it is published, start the app with a test feed on the command line.
// It is used for that launch only, and the signature checks still apply:
//   open -a Channelwrite --args -updates.testFeed http://127.0.0.1:8765/appcast.xml

import AppKit
import Sparkle

@MainActor
final class Updates: NSObject, SPUUpdaterDelegate, NSMenuItemValidation {
    static let shared = Updates()
    // Read from Sparkle's delegate, which runs off the main actor, so it is not isolated.
    nonisolated static let testFeedKey = "updates.testFeed"

    // Sparkle's standard controller: its windows and the daily check. It is started at launch
    // (start), so a problem starting it is said in words rather than at an odd moment.
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)

    /// Starts the daily check. If updates can't run (a damaged copy, say), the app works on
    /// without them and says why, through VoiceOver.
    func start() {
        do {
            try controller.updater.start()
        } catch {
            announce("Checking for updates isn't available: \(error.localizedDescription)")
        }
    }

    // Channelwrite > Check for Updates…: checks now, and Sparkle's window says what it found.
    @objc func checkForUpdates(_ sender: Any?) {
        controller.checkForUpdates(sender)
    }

    /// How Channelwrite handles updates. Sparkle keeps the state (two settings), so there is no
    /// second copy to fall out of step.
    enum Mode: Int, CaseIterable {
        // The default: checked once a day, shown in Sparkle's window, installed only when you choose Install.
        case askFirst = 0
        // Checked once a day, downloaded and installed by themselves.
        case installAutomatically = 1
        // Never checked by themselves. Check for Updates still works.
        case neverCheck = 2

        var title: String {
            switch self {
            case .askFirst: return "Ask Before Installing"
            case .installAutomatically: return "Install Automatically"
            case .neverCheck: return "Never Check by Itself"
            }
        }
    }

    var mode: Mode {
        let updater = controller.updater
        if !updater.automaticallyChecksForUpdates { return .neverCheck }
        return updater.automaticallyDownloadsUpdates ? .installAutomatically : .askFirst
    }

    // Channelwrite > Automatic Updates: the choice in the submenu.
    @objc func setUpdateMode(_ sender: NSMenuItem) {
        guard let chosen = Mode(rawValue: sender.tag) else { return }
        let updater = controller.updater
        switch chosen {
        case .askFirst:
            updater.automaticallyChecksForUpdates = true
            updater.automaticallyDownloadsUpdates = false
        case .installAutomatically:
            updater.automaticallyChecksForUpdates = true
            updater.automaticallyDownloadsUpdates = true
        case .neverCheck:
            updater.automaticallyChecksForUpdates = false
            updater.automaticallyDownloadsUpdates = false
        }
        announce(chosen == .neverCheck
            ? "Channelwrite doesn't check for updates by itself. Check for Updates in the Channelwrite menu checks now."
            : chosen == .askFirst
                ? "Channelwrite checks for updates once a day and asks before it installs one."
                : "Channelwrite checks for updates once a day and installs them by itself.")
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(checkForUpdates(_:)):
            return controller.updater.canCheckForUpdates
        case #selector(setUpdateMode(_:)):
            item.state = item.tag == mode.rawValue ? .on : .off
            return true
        default:
            return true
        }
    }

    /// The feed: a test feed if one was given on the command line (see the top of this file),
    /// otherwise Info.plist's. A test feed saved in preferences is ignored, so only someone who
    /// starts the app that way can point updates elsewhere.
    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        guard ProcessInfo.processInfo.arguments.contains("-" + Self.testFeedKey) else { return nil }
        let test = UserDefaults.standard.string(forKey: Self.testFeedKey) ?? ""
        return test.isEmpty ? nil : test
    }

    /// Says a message through VoiceOver, as the window does for other changes.
    private func announce(_ message: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: message,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}

// AboutAndHelp.swift opens the About box and the Help page. The About box is the standard Mac one:
// it shows the name, version and copyright from Info.plist, plus the credits written here.
// The Help page is a web page, Help/index.html, copied into the app when it is built, so it opens
// in the Mac's web browser and can be read with VoiceOver's web reading commands.

import AppKit

@MainActor
enum AboutAndHelp {
    /// Channelwrite > About Channelwrite: the standard About box, with the credits.
    static func showAbout() {
        let credits = NSAttributedString(
            string: "Channelwrite reads and writes the memories of the Kenwood TH-D75 radio. "
                + "It currently works with the Kenwood TH-D75 only. Other radios can be added by contributing a driver.\n\n"
                + "Free software under the GNU General Public License, version 3, with no warranty.\n"
                + "Source code, downloads and help: github.com/Scott-H5/Channelwrite\n\n"
                + "Written by Scott Howell, with the help of Claude, Anthropic's AI assistant.\n\n"
                + "Thanks to CHIRP, for the TH-D75 protocol and memory layout (GPL-3), and to Sparkle "
                + "(sparkle-project.org), which keeps Channelwrite up to date. Sparkle's licence is in the app, "
                + "in Sparkle-LICENSE.txt.\n\n"
                + "Not made or endorsed by Kenwood.",
            attributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    /// Help > Channelwrite Help: the Help page in the Mac's web browser.
    static func showHelp() {
        guard let page = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Help") else {
            NSSound.beep()
            return
        }
        NSWorkspace.shared.open(page)
    }
}

/// The menu items' targets. Menu actions must be Objective-C methods, so these call the functions above.
@MainActor
final class AboutItems: NSObject {
    static let shared = AboutItems()

    @objc func showAbout() {
        AboutAndHelp.showAbout()
    }

    @objc func showHelp() {
        AboutAndHelp.showHelp()
    }
}

// ChannelTableView is the channel table, with one change for VoiceOver: it hands over
// the column headings. Without them, VoiceOver guesses a cell's heading from where the
// cell sits on screen, so a cell can be read under the wrong heading. This follows
// the same fix Clearcopy's log table uses.

import AppKit

final class ChannelTableView: NSTableView {
    /// Called with -1 or 1 when the user presses Command-Up or Command-Down. The window moves
    /// the selected memory that many numbers, so the table order is the radio's memory order.
    var onMove: ((Int) -> Void)?

    // The column headings, for VoiceOver. AppKit does not give them as the table's
    // column headers by default, so return the header view's own cells here.
    override func accessibilityColumnHeaderUIElements() -> [Any]? {
        headerView?.accessibilityChildren() ?? super.accessibilityColumnHeaderUIElements()
    }

    // Key codes from Carbon's virtual key list: 126 is Up arrow, 125 is Down arrow.
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), let onMove {
            if event.keyCode == 126 { onMove(-1); return }
            if event.keyCode == 125 { onMove(1); return }
        }
        super.keyDown(with: event)
    }
}

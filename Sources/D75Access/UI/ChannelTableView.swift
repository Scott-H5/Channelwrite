// ChannelTableView is the channel table, with one change for VoiceOver: it hands over
// the column headings. Without them, VoiceOver guesses a cell's heading from where the
// cell sits on screen, so a cell can be read under the wrong heading. This follows
// the same fix Clearcopy's log table uses.

import AppKit

final class ChannelTableView: NSTableView {
    // The column headings, for VoiceOver. AppKit does not give them as the table's
    // column headers by default, so return the header view's own cells here.
    override func accessibilityColumnHeaderUIElements() -> [Any]? {
        headerView?.accessibilityChildren() ?? super.accessibilityColumnHeaderUIElements()
    }
}

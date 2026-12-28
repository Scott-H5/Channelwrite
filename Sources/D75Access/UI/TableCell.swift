// TableCell.swift is a table cell that tells VoiceOver where it sits.
//
// AppKit does not report a column or row position for a plain NSTableCellView
// inside NSTableView: every cell says it is column 0, row 0. VoiceOver uses those
// positions to pick the header to read, so it guessed from the order of the cells,
// and the headers came out shifted. This subclass reports the real position.

import AppKit

final class TableCell: NSTableCellView {
    /// The column this cell shows, counted from 0 in table order.
    var columnIndex = 0
    /// The row this cell shows, counted from 0.
    var rowIndex = 0

    override func accessibilityColumnIndexRange() -> NSRange {
        NSRange(location: columnIndex, length: 1)
    }

    override func accessibilityRowIndexRange() -> NSRange {
        NSRange(location: rowIndex, length: 1)
    }

    /// Makes the cell itself the VoiceOver element, with its text as the value.
    /// VoiceOver then sees an AXCell in each row, as it does for a standard table.
    func exposeAsCell(text: String) {
        cellText = text
        setAccessibilityElement(true)
        setAccessibilityRole(.cell)
    }

    /// The text VoiceOver reads for this cell.
    var cellText = ""

    override func accessibilityValue() -> Any? {
        cellText
    }

    /// No children: the text field is drawing only, so VoiceOver doesn't read it again.
    override func accessibilityChildren() -> [Any]? {
        nil
    }
}

/// The text inside a table cell. VoiceOver walks these text cells directly,
/// not the cell view, so they must report the real position too.
final class TableTextCell: NSTextFieldCell {
    var columnIndex = 0
    var rowIndex = 0

    override func accessibilityColumnIndexRange() -> NSRange {
        NSRange(location: columnIndex, length: 1)
    }

    override func accessibilityRowIndexRange() -> NSRange {
        NSRange(location: rowIndex, length: 1)
    }
}

/// A table row that identifies itself to VoiceOver as a row.
final class TableRow: NSTableRowView {
    override func accessibilityRole() -> NSAccessibility.Role? {
        .row
    }
}

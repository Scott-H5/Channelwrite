// MainWindowController builds the main window: a port picker, a Download button,
// a status line, and a table of channels. VoiceOver reads the table row by row,
// so every column has a label and every control is reachable by keyboard.

import AppKit

@MainActor
final class MainWindowController: NSWindowController {
    private let portPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let downloadButton = NSButton(title: "Download from Radio", target: nil, action: nil)
    private let statusLabel = NSTextField(labelWithString: "Connect the radio, then choose Download from Radio.")
    // Internal, not private, so the --table-check command can read the table.
    let tableView = ChannelTableView()
    private(set) var channels: [ChannelRecord] = []

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 480),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "D75 Access"
        window.minSize = NSSize(width: 600, height: 320)
        self.init(window: window)
        buildContent(in: window)
        window.center()
    }

    private func buildContent(in window: NSWindow) {
        // Port picker: VoiceOver reads it as a pop-up button with a label.
        portPopUp.setAccessibilityLabel("Radio port")
        let portLabel = NSTextField(labelWithString: "Radio port:")
        portLabel.setAccessibilityElement(false)

        downloadButton.target = self
        downloadButton.action = #selector(downloadPressed)
        downloadButton.keyEquivalent = "\r"
        downloadButton.toolTip = "Reads the radio's memories and saves a backup first."
        downloadButton.setAccessibilityHelp("Reads the radio's memories and saves a backup first.")

        statusLabel.setAccessibilityLabel("Status")
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.maximumNumberOfLines = 0

        let top = NSStackView(views: [portLabel, portPopUp, downloadButton])
        top.orientation = .horizontal
        top.spacing = 8

        // The table: one row per used channel, one column per field.
        // Every cell shows text, even when the value is empty, because VoiceOver
        // drops empty cells from a row and then pairs the rest with the wrong headers.
        for column in ChannelColumns.all {
            let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.id))
            tableColumn.title = column.title
            tableColumn.width = column.width
            tableColumn.minWidth = 40
            tableView.addTableColumn(tableColumn)
        }
        // Fit every column to the window, with no sideways scrolling. VoiceOver finds a
        // cell's heading by where the cell is on screen, so a column scrolled out of view
        // can be read under the wrong heading. Text that does not fit is cut short with
        // "...", and VoiceOver still reads the full value.
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = false
        tableView.setAccessibilityLabel("Memory channels")

        let scroll = NSScrollView()
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true

        let stack = NSStackView(views: [top, statusLabel, scroll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -16),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 200),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
        ])
        window.contentView = content

        refreshPorts()
        window.makeFirstResponder(downloadButton)
    }

    /// Shows the given channels in the table. Used by the download and the table check.
    func show(channels: [ChannelRecord]) {
        self.channels = channels
        tableView.reloadData()
    }

    /// Fills the port picker with the radio's serial ports.
    private func refreshPorts() {
        let ports = RadioDownloader.serialPorts()
        portPopUp.removeAllItems()
        portPopUp.addItems(withTitles: ports.isEmpty ? ["No radio port found"] : ports)
    }

    @objc private func downloadPressed() {
        refreshPorts()
        guard let path = portPopUp.titleOfSelectedItem, path.hasPrefix("/dev/") else {
            setStatus("No radio port found. Connect the radio with its USB data cable and try again.")
            return
        }
        downloadButton.isEnabled = false
        portPopUp.isEnabled = false
        setStatus("Reading the radio. Keep it connected and do not unplug it.")

        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try RadioDownloader.download(path: path) { done, total in
                        Task { @MainActor in
                            self.setStatus("Reading block \(done) of \(total).")
                        }
                    }
                }.value
                self.show(channels: ChannelParser.channels(from: result.image))
                let backup = result.backupPath.map { "Backup saved to \($0)." } ?? ""
                self.finish("Read \(result.identity.model). \(self.channels.count) used channels. \(backup)")
            } catch {
                self.finish("Download failed: \(error)")
            }
        }
    }

    private func finish(_ message: String) {
        downloadButton.isEnabled = true
        portPopUp.isEnabled = true
        setStatus(message)
    }

    /// Sets the status line and asks VoiceOver to announce it.
    private func setStatus(_ message: String) {
        statusLabel.stringValue = message
        NSAccessibility.post(element: statusLabel, notification: .valueChanged)
    }
}

extension MainWindowController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        channels.count
    }

    // Each cell is an NSTableCellView holding one text field, the same shape Clearcopy's log
    // table uses. It has no column or row overrides: VoiceOver finds a cell's heading by where
    // the cell is on screen, so the cell only needs its text and the table needs to fit its columns.
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn, row < channels.count else { return nil }
        let text = ChannelColumns.text(for: column.identifier.rawValue, channels[row])
        let cell = tableView.makeView(withIdentifier: column.identifier, owner: self) as? NSTableCellView
            ?? makeCell(identifier: column.identifier)
        cell.textField?.stringValue = text
        return cell
    }

    /// Builds a reusable cell: one text field, filling the cell with a small margin.
    private func makeCell(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = identifier
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

}

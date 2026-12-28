// MainWindowController builds the main window: a port picker, a Download button,
// a status line, and a table of channels. VoiceOver reads the table row by row,
// so every column has a label and every control is reachable by keyboard.

import AppKit
import UniformTypeIdentifiers

@MainActor
final class MainWindowController: NSWindowController {
    private let portPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let downloadButton = NSButton(title: "Download from Radio", target: nil, action: nil)
    private let statusLabel = NSTextField(labelWithString: "Connect the radio, then choose Download from Radio.")
    // Internal, not private, so the --table-check command can read the table.
    let tableView = ChannelTableView()
    private(set) var channels: [ChannelRecord] = []
    // The image the table shows: the radio's image after a download, plus any edits made in
    // this window. Edits stay here until the user saves a copy. The radio is never written.
    private var image: [UInt8]?
    private let editButton = NSButton(title: "Edit Channel…", target: nil, action: nil)
    private let saveCopyButton = NSButton(title: "Save a Copy…", target: nil, action: nil)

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

        editButton.target = self
        editButton.action = #selector(editPressed)
        editButton.setAccessibilityHelp("Changes the selected memory in this window. The radio is not changed.")
        saveCopyButton.target = self
        saveCopyButton.action = #selector(saveCopyPressed)
        saveCopyButton.setAccessibilityHelp("Saves the channels, with your edits, to a new file. The radio is not changed.")

        let top = NSStackView(views: [portLabel, portPopUp, downloadButton, editButton, saveCopyButton])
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
        // Double-clicking a row edits it, as the Edit button does.
        tableView.target = self
        tableView.doubleAction = #selector(editPressed)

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

    /// Shows the given channels in the table. Used by the table check.
    func show(channels: [ChannelRecord]) {
        self.channels = channels
        tableView.reloadData()
    }

    /// Shows the working image in the table, and updates the buttons.
    private func showImage() {
        guard let image else { return }
        show(channels: ChannelParser.channels(from: image))
        updateButtons()
    }

    /// Edit needs a memory picked and an image loaded. Save a Copy needs an image.
    private func updateButtons() {
        editButton.isEnabled = image != nil && tableView.selectedRow >= 0
        saveCopyButton.isEnabled = image != nil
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
                self.image = result.image
                self.showImage()
                let backup = result.backupPath.map { "Backup saved to \($0)." } ?? ""
                self.finish("Read \(result.identity.model). \(self.channels.count) used channels. \(backup)")
            } catch {
                self.finish("Download failed: \(error)")
            }
        }
    }

    /// Opens the editor for the selected memory. Only regular memories can be edited for now.
    @objc private func editPressed() {
        let row = tableView.selectedRow
        guard image != nil, row >= 0, row < channels.count else {
            setStatus("Choose a memory in the table first.")
            return
        }
        let record = channels[row]
        guard record.index < ChannelParser.regularCount else {
            setStatus("Special channels can't be edited yet.")
            return
        }
        guard let window else { return }
        let editor = ChannelEditor(record: record)
        editor.onSave = { [weak self] edit in
            guard let self, var working = self.image else { return }
            // ChannelWriter throws, and changes nothing, if the edit is not one the radio can store.
            try ChannelWriter.apply(edit, to: record.index, in: &working)
            self.image = working
            self.showImage()
            self.setStatus("Memory \(record.index) changed in this window. The radio is unchanged. Save a copy to keep the edits.")
        }
        editor.present(on: window)
    }

    /// Saves the working image to a new file. The panel will not replace an existing file.
    @objc private func saveCopyPressed() {
        guard let image, let window else { return }
        let panel = NSSavePanel()
        // No file type is set on the panel, so it does not add an extension of its own.
        // The app makes sure the name ends in one ".d75" when it saves.
        panel.nameFieldStringValue = "d75-edited"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            let path = MainWindowController.d75Path(url.path)
            do {
                try MCPFile.save(image: image, to: path)
                self.setStatus("Saved a copy to \(path). The radio is unchanged.")
            } catch {
                self.setStatus("Could not save the copy: \(error)")
            }
        }
    }

    /// Makes the path end in exactly one ".d75": "name", "name.d75" and "name.d75.d75"
    /// all become "name.d75". ".d75" is four characters, so each repeat removes four.
    static func d75Path(_ path: String) -> String {
        var result = path
        while result.hasSuffix(".d75.d75") {
            result.removeLast(4)
        }
        if !result.hasSuffix(".d75") {
            result += ".d75"
        }
        return result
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

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateButtons()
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

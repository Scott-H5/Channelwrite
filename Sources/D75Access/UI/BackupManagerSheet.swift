// BackupManagerSheet lists the saved backups in the backup folder, newest first. The operator
// can open one in the window, export a copy to another place, or import a .d75 file from
// elsewhere into the folder. Opening a backup closes the sheet first; the window then asks
// about unsaved edits, as it does for File > Open. Nothing here writes to the radio.

import AppKit

@MainActor
final class BackupManagerSheet: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private let sheet: NSWindow
    private weak var parentWindow: NSWindow?
    // The sheet's buttons hold their target weakly, so the sheet keeps itself alive while open.
    private var keepAlive: BackupManagerSheet?
    private let onOpen: (String) -> Void
    private let onStatus: (String) -> Void

    private let table = BackupTable()
    private let summary = NSTextField(labelWithString: "")
    private let openButton = NSButton(title: "Open", target: nil, action: nil)
    private let exportButton = NSButton(title: "Export a Copy…", target: nil, action: nil)
    private let deleteButton = NSButton(title: "Delete…", target: nil, action: nil)
    private var files: [BackupFile] = []

    init(onOpen: @escaping (String) -> Void, onStatus: @escaping (String) -> Void) {
        self.onOpen = onOpen
        self.onStatus = onStatus
        sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 380),
                         styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        sheet.title = "Backups"
        super.init()

        for (identifier, title, width) in [("name", "Name", 260.0), ("date", "Date", 170.0), ("size", "Size", 90.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        // Several backups can be selected (Command-A selects all). Open, Export and Delete act on
        // one backup at a time, so they wait until exactly one row is selected.
        table.allowsMultipleSelection = true
        table.setAccessibilityLabel("Backups")
        table.target = self
        table.doubleAction = #selector(openPressed)

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true

        summary.setAccessibilityLabel("Backup summary")

        openButton.target = self
        openButton.action = #selector(openPressed)
        openButton.keyEquivalent = "\r"  // Return opens the selected backup
        openButton.setAccessibilityHelp("Opens the selected backup in the window. The radio is not changed.")

        exportButton.target = self
        exportButton.action = #selector(exportPressed)
        exportButton.setAccessibilityHelp("Saves a copy of the selected backup to a place you choose.")

        deleteButton.target = self
        deleteButton.action = #selector(deletePressed)
        deleteButton.setAccessibilityHelp("Moves the selected backup to the Trash after you confirm. You can put it back from the Trash.")

        // The same two actions appear when the operator right-clicks a row, or opens the menu with
        // the keyboard while the list has focus. The table selects the row first (see BackupTable).
        let rowMenu = NSMenu()
        for (title, action) in [("Export a Copy…", #selector(exportPressed)), ("Delete…", #selector(deletePressed))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            rowMenu.addItem(item)
        }
        table.menu = rowMenu
        // Command-Delete moves the selected backup to the Trash, as in Finder.
        table.onDelete = { [weak self] in self?.deletePressed() }

        let importButton = NSButton(title: "Import a File…", target: self, action: #selector(importPressed))
        importButton.setAccessibilityHelp("Copies a .d75 file from elsewhere into the backup folder.")

        let close = NSButton(title: "Close", target: self, action: #selector(closePressed))
        close.keyEquivalent = "\u{1b}"  // Escape closes the sheet
        close.setAccessibilityHelp("Closes the backup list. Nothing is changed.")

        let buttonRow = NSStackView(views: [openButton, exportButton, deleteButton, importButton, close])
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 8

        let stack = NSStackView(views: [summary, scroll, buttonRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        sheet.contentView = content
        sheet.setContentSize(stack.fittingSize)
        sheet.initialFirstResponder = table
        reload()
    }

    /// Shows the backup list on `window`.
    static func present(on window: NSWindow,
                        onOpen: @escaping (String) -> Void,
                        onStatus: @escaping (String) -> Void) {
        let manager = BackupManagerSheet(onOpen: onOpen, onStatus: onStatus)
        manager.parentWindow = window
        manager.keepAlive = manager
        window.beginSheet(manager.sheet) { _ in }
    }

    /// Reads the backup folder again and updates the list and the summary line.
    private func reload() {
        do {
            files = try BackupFiles.list(in: RadioDownloader.backupFolder)
        } catch {
            files = []
            onStatus("Could not list the backups: \(error)")
        }
        table.reloadData()
        updateButtons()
    }

    /// Turns Open, Export and Delete on only when exactly one backup is selected, and says how many
    /// are selected when there are several, so VoiceOver can read the change.
    private func updateButtons() {
        let count = table.numberOfSelectedRows
        let single = count == 1
        openButton.isEnabled = single
        exportButton.isEnabled = single
        deleteButton.isEnabled = single
        if count > 1 {
            summary.stringValue = "\(count) backups selected. Choose one to open, export or delete."
        } else {
            summary.stringValue = files.isEmpty
                ? "No backups yet. Download from the radio to save one, or import a .d75 file."
                : "\(files.count) backups, newest first."
        }
    }

    /// The backup to act on. Nil unless exactly one row is selected.
    private var selectedFile: BackupFile? {
        guard table.numberOfSelectedRows == 1, table.selectedRow < files.count else { return nil }
        return files[table.selectedRow]
    }

    @objc private func openPressed() {
        guard let file = selectedFile else { return }
        closeSheet()
        onOpen(file.path)
    }

    /// Asks where to save a copy, then copies the selected backup there. The save panel is not a
    /// sheet, because a sheet cannot open on top of this sheet.
    @objc private func exportPressed() {
        guard let file = selectedFile else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.name
        panel.canCreateDirectories = true
        panel.begin { [weak self] response in
            guard let self, response == .OK, var url = panel.url else { return }
            if url.pathExtension != "d75" { url.appendPathExtension("d75") }
            do {
                try BackupFiles.copy(from: file.path, to: url.path)
                self.onStatus("Saved a copy as \(url.lastPathComponent). The backup itself is unchanged.")
            } catch {
                self.showError("The copy was not saved. \(error)")
            }
        }
    }

    /// The backups selected for Delete: every selected row, in list order.
    private var selectedFiles: [BackupFile] {
        table.selectedRowIndexes.compactMap { $0 < files.count ? files[$0] : nil }
    }

    /// Asks before moving the selected backups to the Trash, so a stray key press cannot delete them.
    @objc private func deletePressed() {
        let chosen = selectedFiles
        guard !chosen.isEmpty else { return }
        let alert = NSAlert()
        if chosen.count == 1 {
            alert.messageText = "Move \"\(chosen[0].name)\" to the Trash?"
        } else {
            alert.messageText = "Move \(chosen.count) backups to the Trash?"
        }
        alert.informativeText = "The backups and their locations files go to the Trash, so you can put them back from there. The radio is not changed."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        // Escape cancels, as on every Mac dialog. Move to Trash has no shortcut, so Return
        // does not delete by accident.
        alert.buttons[1].keyEquivalent = "\u{1b}"
        // A menu action closes its menu only after it returns, so the alert is shown on the next
        // turn of the run loop. Posting a focus change makes VoiceOver move to the alert at once.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            NSAccessibility.post(element: alert.window, notification: .focusedWindowChanged)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            BackupFiles.moveToTrash(chosen.map(\.path)) { failures in
                if failures.isEmpty {
                    self.onStatus(chosen.count == 1
                        ? "Moved \(chosen[0].name) to the Trash."
                        : "Moved \(chosen.count) backups to the Trash.")
                } else {
                    self.showError("Some backups were not moved to the Trash:\n" + failures.joined(separator: "\n"))
                }
                self.reload()
            }
        }
    }

    /// Asks for a .d75 file elsewhere, copies it into the backup folder, and lists it.
    @objc private func importPressed() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do {
                let path = try BackupFiles.importFile(from: url.path, into: RadioDownloader.backupFolder)
                self.onStatus("Imported \(url.lastPathComponent) into the backups.")
                self.reload()
                if let row = self.files.firstIndex(where: { $0.path == path }) {
                    self.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                }
            } catch {
                self.showError("The file was not imported. \(error)")
            }
        }
    }

    @objc private func closePressed() {
        closeSheet()
    }

    private func closeSheet() {
        parentWindow?.endSheet(sheet)
        keepAlive = nil
    }

    /// Shows a problem in an alert of its own, since the list sheet is not the place for it.
    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Backups"
        alert.informativeText = message
        alert.runModal()
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int {
        files.count
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateButtons()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn, row < files.count else { return nil }
        let file = files[row]
        let text: String
        switch column.identifier.rawValue {
        case "name": text = file.name
        case "date": text = file.date.formatted(date: .abbreviated, time: .shortened)
        default: text = ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file)
        }
        let field = NSTextField(labelWithString: text)
        field.lineBreakMode = .byTruncatingMiddle
        field.translatesAutoresizingMaskIntoConstraints = false
        let cell = NSTableCellView()
        cell.textField = field
        cell.addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}

/// The backup list. A right-click selects the row under the pointer before the menu opens, so
/// Export and Delete always act on the row the operator clicked.
private final class BackupTable: NSTableView {
    /// Runs for Command-Delete on the list.
    var onDelete: (() -> Void)?

    // Key codes: 51 is Delete (Backspace) and 117 is Forward Delete.
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), event.keyCode == 51 || event.keyCode == 117, let onDelete {
            onDelete()
            return
        }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0 { selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        return super.menu(for: event)
    }
}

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
    // Each memory's location (its city), kept beside the image and never sent to the radio.
    private var locations: [Int: String] = [:]
    // The editor sheet while it is open, so Command-S can save from it. Weak: the sheet
    // itself keeps the editor alive until it closes.
    private weak var openEditor: ChannelEditor?
    // True once the window has edits that no saved copy holds yet. Replacing the image, by a
    // download or by opening a file, asks first when this is set.
    private var unsavedChanges = false
    // The radio's image as the window last read it. An upload plan checks that the radio has not
    // changed since then, because writing would overwrite such a change.
    private var radioBase: [UInt8]?
    private let editButton = NSButton(title: "Edit Channel…", target: nil, action: nil)
    private let saveCopyButton = NSButton(title: "Save a Copy…", target: nil, action: nil)
    private let importButton = NSButton(title: "Import CSV…", target: nil, action: nil)
    private let addButton = NSButton(title: "Add Channel…", target: nil, action: nil)

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 480),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Channelwrite"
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
        addButton.target = self
        addButton.action = #selector(addPressed)
        addButton.setAccessibilityHelp("Adds a channel to an empty memory in this window. The radio is not changed.")
        importButton.target = self
        importButton.action = #selector(importPressed)
        importButton.setAccessibilityHelp("Stores the channels of a CHIRP-layout CSV file in this window. The radio is not changed.")
        saveCopyButton.target = self
        saveCopyButton.action = #selector(saveCopyPressed)
        saveCopyButton.setAccessibilityHelp("Saves the channels, with your edits, to a new file. The radio is not changed.")

        let top = NSStackView(views: [portLabel, portPopUp, downloadButton, editButton, addButton, importButton, saveCopyButton])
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
        // The columns are sized by fitColumnsToTable, not by the table, so the table's own
        // autofit is turned off. The two would fight over the widths.
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.dataSource = self
        tableView.delegate = self
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = false
        tableView.setAccessibilityLabel("Memory channels")
        // Double-clicking a row edits it, as the Edit button does.
        tableView.target = self
        tableView.doubleAction = #selector(editPressed)
        // Command-Up and Command-Down move the selected memory, as a reorder of the radio's memories.
        tableView.onMove = { [weak self] in self?.moveSelected(by: $0) }

        let scroll = NSScrollView()
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        // The columns must fit the visible part of the scroll view. Refit whenever that
        // part changes size, which is when the window is resized.
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(tableResized),
                                               name: NSView.frameDidChangeNotification, object: scroll.contentView)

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

    /// Loads an image into the window, as a download does. Used by the menu check.
    func load(image: [UInt8]) {
        self.image = image
        showImage()
    }

    /// Shows the given channels in the table, with their locations. Used by the table check.
    func show(channels: [ChannelRecord], locations: [Int: String] = [:]) {
        self.channels = channels
        self.locations = locations
        tableView.reloadData()
    }

    /// Refreshes the table after an edit to memory `index`. Only the edited row, and any row whose
    /// memory changed, is redrawn, not the whole table. A full redraw moves VoiceOver to the top of
    /// the table, so the edited row stays put and the focus goes back to the table after the sheet closes.
    private func refreshTable(after index: Int) {
        guard let image else { return }
        let old = channels
        let new = ChannelParser.channels(from: image)
        if old.map(\.index) == new.map(\.index) {
            channels = new
            let rows = IndexSet(new.indices.filter { row in new[row] != old[row] || new[row].index == index })
            tableView.reloadData(forRowIndexes: rows, columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns))
            updateButtons()
        } else {
            // The list of channels changed, so the rows no longer line up. Redraw all of them.
            showImage()
        }
        // The editor's sheet is still closing, so the table takes focus on the next turn of the run loop.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, window.attachedSheet == nil else { return }
            window.makeFirstResponder(self.tableView)
        }
    }

    /// Shows the working image in the table, and updates the buttons.
    @objc private func tableResized() {
        fitColumnsToTable()
    }

    /// Sizes the columns so the table, with the gaps between columns, fits the visible width.
    /// VoiceOver matches cells to headings by position, so a column past the edge is read
    /// under the wrong heading.
    func fitColumnsToTable() {
        guard let available = tableView.enclosingScrollView?.contentView.bounds.width, available > 0 else { return }
        let columns = tableView.tableColumns
        let total = columns.reduce(0) { $0 + $1.width }
        guard total > 0 else { return }
        // The table is wider than its columns by the gap after each one, plus a little at
        // the edges. Measure that from the table's current width, and keep it at least
        // the gaps alone.
        let gaps = tableView.intercellSpacing.width * CGFloat(columns.count)
        let overhead = max(gaps, tableView.frame.width - total)
        let forColumns = available - overhead
        guard forColumns > 0 else { return }
        let scale = forColumns / total
        var used: CGFloat = 0
        for column in columns.dropLast() {
            column.width = max(column.minWidth, floor(column.width * scale))
            used += column.width
        }
        // The last column takes whatever is left, so the columns meet the edge exactly.
        if let last = columns.last {
            last.width = max(last.minWidth, forColumns - used)
        }
    }

    private func showImage() {
        guard let image else { return }
        show(channels: ChannelParser.channels(from: image), locations: locations)
        updateButtons()
    }

    /// Edit needs a memory picked and an image loaded. Save a Copy needs an image.
    private func updateButtons() {
        editButton.isEnabled = image != nil && tableView.selectedRow >= 0
        addButton.isEnabled = image != nil
        saveCopyButton.isEnabled = image != nil
    }

    /// Selects the row for memory `index`, if the table shows it, and scrolls to it.
    private func selectMemory(_ index: Int) {
        guard let row = channels.firstIndex(where: { $0.index == index }) else { return }
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
    }

    /// Moves the selected memory `delta` numbers up (-1) or down (1) by swapping it with the
    /// memory next to it. The channel keeps its fields, its skip flag, its group and its
    /// location. Only the working copy changes; the radio is not written.
    private func moveSelected(by delta: Int) {
        let row = tableView.selectedRow
        guard image != nil, row >= 0, row < channels.count else {
            setStatus("Choose a memory in the table first.")
            return
        }
        let source = channels[row].index
        guard source < ChannelParser.regularCount else {
            setStatus("Special channels can't be moved.")
            return
        }
        let target = source + delta
        guard (0..<ChannelParser.regularCount).contains(target) else {
            setStatus("Memory \(source) is already at the end of the memories.")
            return
        }
        guard var working = image else { return }
        do {
            try ChannelWriter.swap(source, target, in: &working)
        } catch {
            setStatus("Memory \(source) was not moved. \(error)")
            return
        }
        image = working
        unsavedChanges = true
        // The locations belong to the memories, so they move with the channels.
        let here = locations[source]
        locations[source] = locations[target]
        locations[target] = here
        showImage()
        selectMemory(target)
        let text = "Moved memory \(source) to memory \(target). The radio is unchanged. Save a copy to keep the change."
        setStatus(text)
        // The focus stays on the table, and VoiceOver does not read a status line that
        // changes out of focus. An announcement is spoken whatever has focus.
        announce(text)
    }

    /// Asks for an empty memory number, then opens the editor for a new channel there.
    @objc func addPressed() {
        guard let image, let window else {
            setStatus("Download from the radio first, so there is a memory image to add to.")
            return
        }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        field.placeholderString = "0 to 999"
        field.setAccessibilityLabel("Memory number, 0 to 999")
        let alert = NSAlert()
        alert.messageText = "Add a channel"
        alert.informativeText = "Type the number of an empty memory, from 0 to 999."
        alert.accessoryView = field
        alert.addButton(withTitle: "Next")
        alert.addButton(withTitle: "Cancel")
        // Put the cursor in the number field when the sheet opens, so the user can type at once.
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            let text = field.stringValue.trimmingCharacters(in: .whitespaces)
            guard let index = Int(text), (0..<ChannelParser.regularCount).contains(index) else {
                self.setStatus("\"\(text)\" is not a memory number from 0 to 999.")
                return
            }
            guard image[ChannelParser.flagsOffset(index)] == 0xFF else {
                self.setStatus("Memory \(index) is already in use. Choose it in the table and use Edit Channel to change it.")
                return
            }
            self.presentNewChannel(at: index)
        }
        // The sheet's window exists now, so make the field first responder explicitly as well.
        alert.window.makeFirstResponder(field)
    }

    /// Opens the editor for a new channel in the empty memory `index`. Saving stores it in
    /// the working copy; the radio is not written.
    private func presentNewChannel(at index: Int) {
        guard let window else { return }
        let editor = ChannelEditor(newMemory: index)
        openEditor = editor
        editor.onSave = { [weak self] edit, place in
            guard let self, var working = self.image else { return }
            // ChannelWriter throws, and changes nothing, if the values are not ones the radio can store.
            try ChannelWriter.store(edit, at: index, in: &working)
            self.image = working
            self.unsavedChanges = true
            self.locations[index] = place.isEmpty ? nil : place
            self.showImage()
            self.selectMemory(index)
            self.setStatus("Memory \(index) added in this window. The radio is unchanged. Save a copy to keep it.")
        }
        editor.present(on: window)
    }

    /// Fills the port picker with the radio's serial ports.
    private func refreshPorts() {
        let ports = RadioDownloader.serialPorts()
        portPopUp.removeAllItems()
        portPopUp.addItems(withTitles: ports.isEmpty ? ["No radio port found"] : ports)
    }

    @objc func downloadPressed() {
        confirmReplacingImage { self.startDownload() }
    }

    private func startDownload() {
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
                self.radioBase = result.image
                self.unsavedChanges = false
                self.showImage()
                let backup = result.backupPath.map { "Backup saved to \($0)." } ?? ""
                self.finish("Read \(result.identity.model). \(self.channels.count) used channels. \(backup)")
            } catch {
                self.finish("Download failed: \(error)")
            }
        }
    }

    /// Opens the editor for the selected memory. Only regular memories can be edited for now.
    @objc func editPressed() {
        let row = tableView.selectedRow
        guard image != nil, row >= 0, row < channels.count else {
            setStatus("Choose a memory in the table first.")
            return
        }
        let record = channels[row]
        guard record.index < ChannelParser.regularCount || ChannelWriter.isSpecialEditable(record.index) else {
            setStatus("\(record.label) can only be read for now. Weather, call and scan edge channels can be edited.")
            return
        }
        guard let window else { return }
        let editor = ChannelEditor(record: record, location: locations[record.index] ?? "")
        openEditor = editor
        editor.onSave = { [weak self] edit, place in
            guard let self, var working = self.image else { return }
            // ChannelWriter throws, and changes nothing, if the edit is not one the radio can store.
            if record.index < ChannelParser.regularCount {
                try ChannelWriter.apply(edit, to: record.index, in: &working)
            } else {
                // A special channel: only its name and frequency change.
                try ChannelWriter.applySpecial(name: edit.name, frequencyHz: edit.frequencyHz, digital: edit.digital,
                                               to: record.index, in: &working)
            }
            self.image = working
            self.unsavedChanges = true
            self.locations[record.index] = place.isEmpty ? nil : place
            self.refreshTable(after: record.index)
            self.setStatus("Memory \(record.index) changed in this window. The radio is unchanged. Save a copy to keep the edits.")
        }
        editor.present(on: window)
    }

    /// Saves the working image to a new file. The panel will not replace an existing file.
    @objc func saveCopyPressed() {
        // With the editor open, Command-S saves only that memory's edits, the same as the
        // editor's Save Changes button. It does not open the file dialog; that is Save a Copy
        // outside the editor. If the values are refused, the editor says why.
        if let editor = openEditor, window?.attachedSheet != nil {
            editor.saveAndClose()
            return
        }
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
                try LocationStore.save(self.locations, beside: path)
                self.unsavedChanges = false
                self.setStatus("Saved a copy to \(path), with locations beside it if there are any. The radio is unchanged.")
            } catch {
                self.setStatus("Could not save the copy: \(error)")
            }
        }
    }

    /// Runs `action` now if the window has no unsaved edits. Otherwise it asks first, because
    /// replacing the image throws those edits away.
    private func confirmReplacingImage(then action: @escaping () -> Void) {
        guard unsavedChanges, let window else {
            action()
            return
        }
        let alert = NSAlert()
        alert.messageText = "Discard the unsaved edits?"
        alert.informativeText = "The edits made in this window have not been saved to a copy. They will be lost if you continue."
        alert.addButton(withTitle: "Discard Edits")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { action() }
        }
    }

    /// Asks for a saved .d75 file and opens it in place of the working image. The panel starts in
    /// the backups folder, so the saved backups are listed there. A file from anywhere else works too.
    @objc func openPressed() {
        confirmReplacingImage { self.showOpenPanel() }
    }

    private func showOpenPanel() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        // Downloads save their backups here (see RadioDownloader), so start in that folder.
        panel.directoryURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("D75-backups", isDirectory: true)
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            self.openImage(at: url.path)
        }
    }

    /// Loads the image in the file at `path`, and the locations saved beside it. The radio is not touched.
    private func openImage(at path: String) {
        do {
            let loaded = try MCPFile.load(from: path)
            let savedLocations = try LocationStore.load(beside: path)
            image = loaded
            locations = savedLocations
            unsavedChanges = false
            showImage()
            setStatus("Opened \(URL(fileURLWithPath: path).lastPathComponent), with \(channels.count) used channels. The radio is unchanged.")
        } catch {
            setStatus("Could not open \(URL(fileURLWithPath: path).lastPathComponent): \(error)")
        }
    }

    /// Lists the saved backups, with open, export and import. Opening one asks about unsaved edits first.
    @objc func backupsPressed() {
        guard let window else { return }
        BackupManagerSheet.present(on: window,
                                   onOpen: { path in self.confirmReplacingImage { self.openImage(at: path) } },
                                   onStatus: { self.setStatus($0) })
    }

    /// Sets the usual offset for each band in the Custom region.
    @objc func customOffsetsPressed() {
        guard let window else { return }
        CustomOffsetsSheet.present(on: window) { self.setStatus($0) }
    }

    /// Reads the radio and shows what an upload would write. The read also saves a backup.
    /// Nothing is written unless the operator presses Write to Radio on the plan.
    @objc func planUploadPressed() {
        guard let working = image else {
            setStatus("Download from the radio first, so there is a working copy to compare.")
            return
        }
        startPlan(working: working)
    }

    /// What a write will send, kept from the plan so the write uses exactly what was shown.
    private struct PendingWrite: Sendable {
        let port: String
        let working: [UInt8]
        let blocks: [Int]
        let backupPath: String?
    }

    /// Reads the radio, plans writing `working` to it, and shows the plan. The Write to Radio
    /// button appears only when the plan allows a write.
    private func startPlan(working: [UInt8]) {
        guard let window else { return }
        guard downloadButton.isEnabled else {
            setStatus("The radio is busy. Wait for the current read or write to finish.")
            return
        }
        refreshPorts()
        guard let path = portPopUp.titleOfSelectedItem, path.hasPrefix("/dev/") else {
            setStatus("No radio port found. Connect the radio with its USB data cable and try again.")
            return
        }
        downloadButton.isEnabled = false
        portPopUp.isEnabled = false
        setStatus("Reading the radio to plan an upload. Nothing is written.")

        Task {
            do {
                let read = try await Task.detached(priority: .userInitiated) {
                    try RadioDownloader.download(path: path) { _, _ in }
                }.value
                let plan = UploadPlan.make(radio: read.image, working: working, base: self.radioBase)
                // A plan with refused blocks or a radio change in edited memories cannot be written.
                let canWrite = plan.refusedBlocks.isEmpty && plan.changedSinceRead.isEmpty
                    && plan.specialChanged.allSatisfy(ChannelWriter.isSpecialEditable) && !plan.blocks.isEmpty
                let pending = PendingWrite(port: path, working: working, blocks: plan.blocks, backupPath: read.backupPath)
                let sheet = UploadPlanSheet(title: "Upload plan", text: UploadPlan.text(plan),
                                            onWrite: canWrite ? { self.writeToRadio(pending) } : nil)
                sheet.present(on: window)
                let backup = read.backupPath.map { " Backup saved to \($0)." } ?? ""
                self.finish("Plan ready: \(plan.memories.count) memories and \(plan.blocks.count) blocks would change.\(backup) Nothing has been written to the radio.")
            } catch {
                self.finish("Could not read the radio for the plan: \(error)")
            }
        }
    }

    /// Writes the planned blocks, then reads the radio back and compares it with what was written.
    /// Runs only from the Write to Radio button on a plan the operator has read.
    private func writeToRadio(_ pending: PendingWrite) {
        downloadButton.isEnabled = false
        portPopUp.isEnabled = false
        setStatus("Writing \(pending.blocks.count) blocks to the radio. Keep it connected and do not unplug it.")
        let backupNote = pending.backupPath.map { " The earlier memories are in \($0)." } ?? ""

        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    let port = try RadioSession.openWithRetry(path: pending.port)
                    defer { port.close() }
                    _ = try RadioSession.identify(on: port)
                    try MemoryUpload.run(on: port, image: pending.working, blocks: pending.blocks)
                }.value
                let readBack = try await Task.detached(priority: .userInitiated) {
                    try RadioDownloader.download(path: pending.port) { _, _ in }
                }.value
                let bad = MemoryUpload.mismatches(readBack: readBack.image, written: pending.working, blocks: pending.blocks)
                if bad.isEmpty {
                    // The radio now holds these memories, so they are no longer unsaved in this window.
                    self.radioBase = readBack.image
                    self.unsavedChanges = false
                    self.finish("Written to the radio and read back: all \(pending.blocks.count) blocks match.\(backupNote)")
                } else {
                    self.radioBase = nil
                    self.finish("Read-back did not match in blocks \(bad.map(String.init).joined(separator: ", ")).\(backupNote)")
                    self.offerRestore(pending)
                }
            } catch {
                self.radioBase = nil
                self.finish("Write failed: \(error).\(backupNote)")
                self.offerRestore(pending)
            }
        }
    }

    /// After a failed or unverified write, offers to plan putting the earlier memories back from
    /// the backup. It only plans: the operator reads the plan and presses Write to Radio.
    private func offerRestore(_ pending: PendingWrite) {
        guard let window, let backupPath = pending.backupPath else { return }
        let alert = NSAlert()
        alert.messageText = "Restore the earlier memories?"
        alert.informativeText = "The radio may hold a mix of old and new memories. Plan a restore from \(URL(fileURLWithPath: backupPath).lastPathComponent). You will read the plan before anything is written."
        alert.addButton(withTitle: "Plan Restore")
        alert.addButton(withTitle: "Not Now")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            do {
                self.startPlan(working: try MCPFile.load(from: backupPath))
            } catch {
                self.setStatus("Could not open the backup for a restore plan: \(error)")
            }
        }
    }

    /// Chooses the region whose usual offsets the editor suggests. The item's tag is the region.
    @objc func setRegionPressed(_ sender: NSMenuItem) {
        guard let region = OffsetRegion(rawValue: sender.tag) else { return }
        OffsetRegion.current = region
        setStatus("Offsets are suggested for \(region.title). Choose plus or minus in the editor to see the suggestion.")
    }

    /// Asks for a CHIRP-layout CSV file and stores its channels in the working copy.
    @objc func importPressed() {
        guard image != nil, let window else {
            setStatus("Download from the radio first, so there is a memory image to import into.")
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            self.importCSV(at: url)
        }
    }

    /// Stores the channels of the file at `url` in the working copy, and writes a report
    /// beside them in Documents. Nothing is written to the radio.
    private func importCSV(at url: URL) {
        guard var working = image else { return }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let report = try ChannelImporter.importCSV(text, into: &working)
            image = working
            unsavedChanges = true
            // Each stored memory takes its new location, or loses the old one if the row has none.
            for index in report.storedIndexes {
                locations[index] = report.locations[index]
            }
            showImage()
            let stamp = Int(Date().timeIntervalSince1970)
            let reportURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("import-report-\(stamp).txt")
            try report.text.write(to: reportURL, atomically: true, encoding: .utf8)
            setStatus("Imported \(report.stored) channels from \(url.lastPathComponent), replacing \(report.replaced) memories that were in use. Left out \(report.skipped.count) rows, listed in \(reportURL.path). Locations are kept in this app and are not sent to the radio. The radio is unchanged. Save a copy to keep the import.")
        } catch {
            setStatus("Could not import \(url.lastPathComponent): \(error)")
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

    /// Has VoiceOver speak `message` at high priority, wherever the focus is.
    private func announce(_ message: String) {
        NSAccessibility.post(element: tableView, notification: .announcementRequested, userInfo: [
            .announcement: message,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    /// Greys out a menu command when its button is greyed out, so the menu and the buttons
    /// agree. While a sheet is open, the window's commands are greyed out too, so Command-S
    /// cannot open a second sheet over the editor. Other commands (Cut, Copy, Undo) are left alone.
    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        // The region choices are always available, and the chosen one is checked.
        if item.action == #selector(setRegionPressed(_:)) {
            item.state = item.tag == OffsetRegion.current.rawValue ? .on : .off
            return true
        }
        let ours = [#selector(downloadPressed), #selector(editPressed), #selector(saveCopyPressed),
                    #selector(addPressed), #selector(importPressed), #selector(openPressed),
                    #selector(customOffsetsPressed), #selector(planUploadPressed), #selector(backupsPressed)]
        guard let action = item.action, ours.contains(action) else { return true }
        // Save is the one command that works with the editor open; the others wait for it to close.
        if window?.attachedSheet != nil, !(action == #selector(saveCopyPressed) && openEditor != nil) {
            return false
        }
        switch action {
        case #selector(downloadPressed): return downloadButton.isEnabled
        case #selector(editPressed): return editButton.isEnabled
        case #selector(saveCopyPressed): return saveCopyButton.isEnabled
        case #selector(addPressed): return addButton.isEnabled
        default: return true  // Import CSV is always available once there is an image to import into
        }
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
        let channel = channels[row]
        let text = ChannelColumns.text(for: column.identifier.rawValue, channel,
                                       location: locations[channel.index])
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

// ChannelEditor.swift is the sheet for editing one memory. Each field is a labeled
// control, reached by Tab, so VoiceOver reads its name and value. A field that does
// not apply to the chosen tone mode is turned off, so it cannot be set by mistake.
//
// The sheet changes nothing itself. When the user saves, it hands the values to
// onSave, and the window applies them to its working copy. If onSave throws, the
// sheet stays open and explains why in an alert.

import AppKit

@MainActor
final class ChannelEditor: NSObject {
    /// The sheet window. The window controller attaches it to the main window.
    let sheet: NSWindow
    /// Called with the typed values. Throw to refuse them; the sheet then stays open.
    /// The second value is the location (the town or city), which is kept in the app and
    /// is not part of the radio's memory. Empty means no location.
    var onSave: ((ChannelWriter.Edit, String) throws -> Void)?

    private let nameField = NSTextField()
    private let locationField = NSTextField()
    private let frequencyField = NSTextField()
    private let modePopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let duplexPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let offsetField = NSTextField()
    // The offset row's label changes to "TX frequency" for a split memory, so it is kept here.
    private let offsetRowLabel = NSTextField(labelWithString: "Offset (MHz)")
    private let skipBox = NSButton(checkboxWithTitle: "Skip when scanning", target: nil, action: nil)
    private let toneModePopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let tonePopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let dtcsPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let crossPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    // Call signs and the DV code, for DV and DR memories. They are turned off for analog memories.
    private let urCallField = NSTextField()
    private let rpt1Field = NSTextField()
    private let rpt2Field = NSTextField()
    private let dvCodeField = NSTextField()
    // Set when the editor is for a special channel, which changes only its name and frequency.
    private var isLocked = false
    // True for a DV call channel: its call-sign fields stay open even though the rest is locked.
    private var callsEditable = false
    // The four call-sign rows, and the stack they sit in. The rows are hidden, not just dimmed, for
    // analog memories: VoiceOver still reaches a dimmed field, but it cannot reach a hidden one.
    private var callRows: [NSGridRow] = []
    private weak var sheetStack: NSStackView?
    private weak var parentWindow: NSWindow?
    // Buttons and popups hold their target weakly. This keeps the editor alive while
    // its sheet is open, so Cancel, Save and the popups still reach it. It is cleared
    // when the sheet closes.
    private var keepAlive: ChannelEditor?

    // The menus show words; these are the values they stand for, in the same order.
    private static let duplexTitles = ["simplex", "plus", "minus", "split"]
    private static let duplexValues = ["", "+", "-", "split"]
    private static let toneModeTitles = ["No tone", "Tone", "TSQL", "DTCS", "Cross"]

    /// The editor for a channel that is already in the memory.
    convenience init(record: ChannelRecord, location: String) {
        // A special channel (weather or call channel) changes only its name and frequency.
        // A DV call channel also has its call signs and DV code open for editing.
        self.init(edit: ChannelWriter.Edit(record), location: location, title: "Edit \(record.label)",
                  locked: record.index >= ChannelParser.regularCount,
                  callsEditable: ChannelWriter.isDigitalCall(record.index))
    }

    /// The editor for an empty memory, filled with the starting values.
    convenience init(newMemory index: Int) {
        self.init(edit: ChannelWriter.blankEdit(), location: "", title: "New memory \(index)", locked: false)
    }

    private init(edit: ChannelWriter.Edit, location: String, title: String, locked: Bool, callsEditable: Bool = false) {
        sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 400),
                         styleMask: [.titled], backing: .buffered, defer: false)
        sheet.title = title
        super.init()

        // Fill the fields with the channel's current values.
        nameField.stringValue = edit.name
        locationField.stringValue = location
        frequencyField.stringValue = ChannelEditor.megahertz(edit.frequencyHz)
        offsetField.stringValue = ChannelEditor.megahertz(edit.offsetHz)
        skipBox.state = edit.skip ? .on : .off

        // Menu items with no action are greyed out by default. These menus only hold
        // values, so the items must stay enabled.
        for popUp in [modePopUp, duplexPopUp, toneModePopUp, tonePopUp, dtcsPopUp, crossPopUp] {
            popUp.menu?.autoenablesItems = false
        }
        modePopUp.addItems(withTitles: ChannelWriter.editableModes + ChannelWriter.digitalModes)
        modePopUp.selectItem(withTitle: edit.mode)
        let digital = edit.digital ?? DigitalFields(urCall: "", rpt1Call: "", rpt2Call: "", dvCode: 0)
        urCallField.stringValue = digital.urCall
        rpt1Field.stringValue = digital.rpt1Call
        rpt2Field.stringValue = digital.rpt2Call
        dvCodeField.stringValue = String(digital.dvCode)
        isLocked = locked
        self.callsEditable = callsEditable
        duplexPopUp.addItems(withTitles: ChannelEditor.duplexTitles)
        duplexPopUp.selectItem(at: ChannelEditor.duplexValues.firstIndex(of: edit.duplex) ?? 0)
        toneModePopUp.addItems(withTitles: ChannelEditor.toneModeTitles)
        toneModePopUp.selectItem(at: ChannelWriter.toneModes.firstIndex(of: edit.toneMode) ?? 0)
        tonePopUp.addItems(withTitles: ChannelParser.tones.map { String(format: "%.1f Hz", $0) })
        tonePopUp.selectItem(at: ChannelParser.tones.firstIndex(of: edit.toneHz) ?? 0)
        dtcsPopUp.addItems(withTitles: ChannelParser.dtcsCodes.map { String(format: "D%03d", $0) })
        dtcsPopUp.selectItem(at: ChannelParser.dtcsCodes.firstIndex(of: edit.dtcsCode) ?? 0)
        crossPopUp.addItems(withTitles: ChannelParser.crossModes)
        crossPopUp.selectItem(at: ChannelParser.crossModes.firstIndex(of: edit.crossMode) ?? 0)

        // Each control gets a name for VoiceOver. The row labels are for sighted readers,
        // so VoiceOver skips them and reads only the control's own name.
        nameField.setAccessibilityLabel("Name, up to 16 characters")
        locationField.setAccessibilityLabel("Location, the town or city. Kept in this app, not sent to the radio")
        frequencyField.setAccessibilityLabel("Frequency in megahertz")
        modePopUp.setAccessibilityLabel("Mode")
        modePopUp.target = self
        modePopUp.action = #selector(updateControls)
        duplexPopUp.setAccessibilityLabel("Duplex")
        offsetField.setAccessibilityLabel("Offset in megahertz")
        skipBox.setAccessibilityLabel("Skip when scanning")
        toneModePopUp.setAccessibilityLabel("Tone mode")
        tonePopUp.setAccessibilityLabel("Tone frequency, for Tone, TSQL and Cross")
        dtcsPopUp.setAccessibilityLabel("DTCS code, for DTCS and Cross")
        crossPopUp.setAccessibilityLabel("Cross mode, for Cross")
        urCallField.setAccessibilityLabel("UR call sign, for DV and DR, up to 8 characters")
        rpt1Field.setAccessibilityLabel("Repeater 1 call sign, for DV and DR, up to 8 characters, with the module letter last")
        rpt2Field.setAccessibilityLabel("Repeater 2 call sign, for DR, up to 8 characters")
        dvCodeField.setAccessibilityLabel("DV code, from 0 to 99")

        // Turn the controls that apply to the current choices on or off as the user changes them.
        duplexPopUp.target = self
        duplexPopUp.action = #selector(duplexChanged)
        toneModePopUp.target = self
        toneModePopUp.action = #selector(updateControls)
        updateControls()

        offsetRowLabel.setAccessibilityElement(false)
        let grid = NSGridView(views: [
            [label("Name"), nameField],
            [label("Location"), locationField],
            [label("Frequency (MHz)"), frequencyField],
            [label("Mode"), modePopUp],
            [label("UR call sign"), urCallField],
            [label("Repeater 1 (RPT1)"), rpt1Field],
            [label("Repeater 2 (RPT2)"), rpt2Field],
            [label("DV code, 0 to 99"), dvCodeField],
            [label("Duplex"), duplexPopUp],
            [offsetRowLabel, offsetField],
            [label("Tone mode"), toneModePopUp],
            [label("Tone frequency"), tonePopUp],
            [label("DTCS code"), dtcsPopUp],
            [label("Cross mode"), crossPopUp],
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .fill

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelPressed))
        cancel.keyEquivalent = "\u{1b}"  // Escape
        let save = NSButton(title: "Save Changes", target: self, action: #selector(savePressed))
        save.keyEquivalent = "\r"        // Return is the default button
        let buttons = NSStackView(views: [cancel, save])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        let stack = NSStackView(views: [grid, skipBox, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        sheet.contentView = content
        // Size the sheet to its contents, so the buttons at the bottom are not cut off.
        sheet.setContentSize(stack.fittingSize)
        // Tab moves through the fields in the order they appear, top to bottom, then to the
        // buttons. Recalculating the loop makes sure the order follows the grid, not the
        // order the views were created in.
        if locked {
            // Only the name and frequency of a special channel can change. The other controls are
            // switched off, so their values cannot be changed by mistake.
            var fixed: [NSControl] = [modePopUp, duplexPopUp, offsetField, toneModePopUp, tonePopUp, dtcsPopUp, crossPopUp, skipBox]
            if !callsEditable {
                fixed += [urCallField, rpt1Field, rpt2Field, dvCodeField]
            }
            for control in fixed {
                control.isEnabled = false
            }
        }
        sheet.initialFirstResponder = nameField
        sheet.recalculateKeyViewLoop()
        sheetStack = stack
        callRows = (4...7).map { grid.row(at: $0) }
        showCallRows(ChannelWriter.digitalModes.contains(edit.mode))
    }

    /// Shows or hides the call-sign rows, then sizes the sheet to what is visible.
    private func showCallRows(_ show: Bool) {
        for row in callRows {
            row.isHidden = !show
        }
        if let sheetStack {
            sheet.setContentSize(sheetStack.fittingSize)
        }
    }

    /// Whether each call-sign field and the DV code field is turned on. The editor check reads this
    /// to confirm which fields a VoiceOver user can reach.
    var callFieldsEnabled: [String: Bool] {
        ["UR call": urCallField.isEnabled, "RPT1": rpt1Field.isEnabled,
         "RPT2": rpt2Field.isEnabled, "DV code": dvCodeField.isEnabled]
    }

    /// Whether the call-sign rows are shown. The editor check reads this too.
    var callRowsShown: Bool { callRows.first.map { !$0.isHidden } ?? false }

    /// Shows the sheet on `window`.
    func present(on window: NSWindow) {
        parentWindow = window
        keepAlive = self
        window.beginSheet(sheet) { _ in }
    }

    @objc private func cancelPressed() {
        close()
    }

    @objc private func savePressed() {
        saveAndClose()
    }

    /// Hands the typed values to onSave and closes the sheet. Returns false, and leaves the
    /// sheet open with the reason in an alert, when the values are refused. Command-S in the
    /// window uses this too, so it saves the same values the Save button would.
    @discardableResult
    func saveAndClose() -> Bool {
        do {
            let edit = try typedEdit()
            try onSave?(edit, locationField.stringValue.trimmingCharacters(in: .whitespaces))
            close()
            return true
        } catch {
            let alert = NSAlert()
            alert.messageText = "This memory was not changed"
            alert.informativeText = "\(error)"
            alert.beginSheetModal(for: sheet) { _ in }
            return false
        }
    }

    private func close() {
        parentWindow?.endSheet(sheet)
        keepAlive = nil
    }

    /// When the user picks plus or minus, fills in the region's usual offset for the band, but
    /// only when the offset is still zero, so a typed offset is never replaced. The direction
    /// stays with the user's choice (see OffsetRegion).
    @objc private func duplexChanged() {
        let duplex = ChannelEditor.duplexValues[duplexPopUp.indexOfSelectedItem]
        let current = Double(offsetField.stringValue.trimmingCharacters(in: .whitespaces)) ?? 0
        if duplex == "+" || duplex == "-", current == 0,
           let mhz = Double(frequencyField.stringValue.trimmingCharacters(in: .whitespaces)),
           let hz = UInt32(exactly: (mhz * 1_000_000).rounded()),
           let suggested = OffsetRegion.current.suggestedOffsetHz(for: hz) {
            offsetField.stringValue = String(format: "%.3f", Double(suggested) / 1_000_000)
        }
        updateControls()
    }

    /// Turns on only the controls that apply to the chosen duplex and tone mode.
    @objc private func updateControls() {
        let duplex = ChannelEditor.duplexValues[duplexPopUp.indexOfSelectedItem]
        offsetField.isEnabled = !duplex.isEmpty
        // A split memory's second frequency is its transmit frequency, not a shift.
        let isSplit = duplex == "split"
        offsetRowLabel.stringValue = isSplit ? "TX frequency (MHz)" : "Offset (MHz)"
        offsetField.setAccessibilityLabel(isSplit ? "Transmit frequency in megahertz, for split" : "Offset in megahertz")

        // A digital memory has no tone in the editor, so its tone controls are turned off, and its
        // call-sign fields are turned on instead (unless this is a locked special channel).
        let isDigital = ChannelWriter.digitalModes.contains(modePopUp.titleOfSelectedItem ?? "")
        showCallRows(isDigital)
        let toneMode = isDigital ? "" : ChannelWriter.toneModes[toneModePopUp.indexOfSelectedItem]
        toneModePopUp.isEnabled = !isDigital
        tonePopUp.isEnabled = ["Tone", "TSQL", "Cross"].contains(toneMode)
        dtcsPopUp.isEnabled = ["DTCS", "Cross"].contains(toneMode)
        crossPopUp.isEnabled = toneMode == "Cross"
        for field in [urCallField, rpt1Field, rpt2Field, dvCodeField] {
            field.isEnabled = isDigital && (!isLocked || callsEditable)
        }
    }

    /// Reads the fields into an edit. Throws with a plain reason when a number is not one.
    private func typedEdit() throws -> ChannelWriter.Edit {
        let duplex = ChannelEditor.duplexValues[duplexPopUp.indexOfSelectedItem]
        // A simplex memory has no offset, so its field is ignored. A split memory's field is its transmit frequency.
        let offset: UInt32 = duplex.isEmpty ? 0 : try ChannelEditor.hertz(offsetField.stringValue, what: "Offset")
        let mode = modePopUp.titleOfSelectedItem ?? "FM"
        let isDigital = ChannelWriter.digitalModes.contains(mode)
        // Call signs are kept in capitals, as the radio shows them. The DV code is read here so a
        // typing mistake is reported plainly; its range is checked when the edit is applied.
        var digital: DigitalFields?
        if isDigital {
            let code = dvCodeField.stringValue.trimmingCharacters(in: .whitespaces)
            guard let dvCode = Int(code) else {
                throw ChannelWriter.Failure.invalid("The DV code must be a whole number from 0 to 99.")
            }
            digital = DigitalFields(urCall: ChannelEditor.call(urCallField), rpt1Call: ChannelEditor.call(rpt1Field),
                                    rpt2Call: ChannelEditor.call(rpt2Field), dvCode: dvCode)
        }
        return ChannelWriter.Edit(
            name: nameField.stringValue.trimmingCharacters(in: .whitespaces),
            frequencyHz: try ChannelEditor.hertz(frequencyField.stringValue, what: "Frequency"),
            mode: mode,
            duplex: duplex,
            offsetHz: offset,
            skip: skipBox.state == .on,
            toneMode: isDigital ? "" : ChannelWriter.toneModes[toneModePopUp.indexOfSelectedItem],
            toneHz: ChannelParser.tones[tonePopUp.indexOfSelectedItem],
            dtcsCode: ChannelParser.dtcsCodes[dtcsPopUp.indexOfSelectedItem],
            crossMode: ChannelParser.crossModes[crossPopUp.indexOfSelectedItem],
            digital: digital)
    }

    /// A call sign field, trimmed and in capitals.
    private static func call(_ field: NSTextField) -> String {
        field.stringValue.trimmingCharacters(in: .whitespaces).uppercased()
    }

    private func label(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.setAccessibilityElement(false)
        return field
    }

    /// Reads a megahertz number, such as "146.520", into hertz.
    private static func hertz(_ text: String, what: String) throws -> UInt32 {
        guard let mhz = Double(text.trimmingCharacters(in: .whitespaces)) else {
            throw ChannelWriter.Failure.invalid("\(what) must be a number in megahertz, such as 146.520.")
        }
        let hz = (mhz * 1_000_000).rounded()
        guard hz >= 0, hz <= Double(UInt32.max) else {
            throw ChannelWriter.Failure.invalid("\(what) is out of range.")
        }
        return UInt32(hz)
    }

    /// Shows hertz as megahertz with three decimals, which is exact for 5 kHz steps.
    private static func megahertz(_ hz: UInt32) -> String {
        String(format: "%.3f", Double(hz) / 1_000_000)
    }
}

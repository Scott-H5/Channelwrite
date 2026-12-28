// CustomOffsetsSheet asks for the usual offset of each band, for the Custom region.
// One labeled field per band, in megahertz. An empty field means no suggestion for that band.
// If a value is not a valid offset, the sheet comes back with the reason and keeps what
// the operator typed, so nothing is saved half-way.

import AppKit

@MainActor
enum CustomOffsetsSheet {
    /// Shows the sheet on `window`. `completion` gets a short line for the status bar when the
    /// operator saves; nothing is called when they cancel.
    static func present(on window: NSWindow, message: String = "", typed: [String]? = nil,
                        completion: @escaping (String) -> Void) {
        let names = OffsetRegion.customBandNames
        var fields: [NSTextField] = []
        var rows: [[NSView]] = []
        for (index, name) in names.enumerated() {
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
            // Show what the operator typed last time when the sheet comes back, otherwise the saved value.
            let saved = OffsetRegion.customOffsetHz(band: index).map { String(format: "%.3f", Double($0) / 1_000_000) }
            field.stringValue = typed?[index] ?? saved ?? ""
            field.placeholderString = "none"
            field.setAccessibilityLabel("Usual offset for \(name), in megahertz. Leave empty for none")
            fields.append(field)

            let label = NSTextField(labelWithString: "\(name) (MHz)")
            label.setAccessibilityElement(false)
            rows.append([label, field])
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 8
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.frame = NSRect(origin: .zero, size: grid.fittingSize)

        let alert = NSAlert()
        alert.messageText = "Custom offsets"
        alert.informativeText = message.isEmpty
            ? "The usual offset for each band, in megahertz, such as 0.600. Leave a band empty for no suggestion."
            : message
        alert.accessoryView = grid
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = fields.first
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            let typedText = fields.map { $0.stringValue.trimmingCharacters(in: .whitespaces) }
            let parsed = parse(typedText, names: names)
            if let problem = parsed.problem {
                present(on: window, message: problem, typed: typedText, completion: completion)
                return
            }
            for (index, hz) in parsed.values.enumerated() {
                OffsetRegion.setCustomOffsetHz(hz, band: index)
            }
            completion("Custom offsets saved. They are used when the Custom region is chosen.")
        }
    }

    /// Reads each field into hertz, or nil for an empty field. The first bad value stops the
    /// read and is returned as the reason. An offset must be a multiple of 5 kHz, up to 100 MHz,
    /// as the editor requires.
    nonisolated static func parse(_ texts: [String], names: [String]) -> (values: [UInt32?], problem: String?) {
        var values: [UInt32?] = []
        for (index, text) in texts.enumerated() {
            if text.isEmpty {
                values.append(nil)
                continue
            }
            guard let mhz = Double(text) else {
                return (values, "\(names[index]) must be a number in megahertz, such as 0.600.")
            }
            let hz = (mhz * 1_000_000).rounded()
            guard hz > 0, hz <= 100_000_000, UInt32(hz) % 5_000 == 0 else {
                return (values, "\(names[index]) must be a multiple of 0.005 MHz, up to 100 MHz, such as 0.600.")
            }
            values.append(UInt32(hz))
        }
        return (values, nil)
    }
}

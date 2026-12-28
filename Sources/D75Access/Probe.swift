import AppKit
// Probe.swift implements the command-line modes `--probe <port>` and
// `--download <port> <file.d75>`. Both only read the radio.

import Foundation

enum Probe {
    static func run(path: String) -> Int32 {
        let port = SerialPort(path: path)
        defer { port.close() }
        do {
            try port.open(baud: RadioSession.detectionBauds[0])
            let identity = try RadioSession.identify(on: port)
            print("Radio: \(identity.model), answered at \(identity.baud) baud on \(path)")
            return 0
        } catch {
            fputs("Probe failed: \(error)\n", stderr)
            return 1
        }
    }

    /// Reads the radio and saves the image to `outputPath`, a new file.
    static func download(path: String, to outputPath: String) -> Int32 {
        do {
            let result = try RadioDownloader.download(path: path) { done, total in
                if done % 100 == 0 || done == total {
                    fputs("\rBlock \(done) of \(total)", stderr)
                }
            }
            fputs("\n", stderr)
            try MCPFile.save(image: result.image, to: outputPath)
            print("Radio: \(result.identity.model) at \(result.identity.baud) baud")
            print("Saved \(result.image.count) bytes of memory to \(outputPath)")
            return 0
        } catch {
            fputs("\nDownload failed: \(error)\n", stderr)
            return 1
        }
    }
}

extension Probe {
    /// Prints the used channels in a saved .d75 file, one per line, for checking against CHIRP.
    static func channels(file: String) -> Int32 {
        guard let data = FileManager.default.contents(atPath: file), data.count > MCPFile.header.count else {
            fputs("Could not read \(file)\n", stderr)
            return 1
        }
        let image = [UInt8](data.dropFirst(MCPFile.header.count))
        // Tab-separated, in the same order as the CHIRP check script. Tones are
        // printed only where CHIRP sets them (not DV), so the two outputs compare.
        for c in ChannelParser.channels(from: image) {
            let tones = c.mode == "DV" || c.mode == "DR" ? "" : [
                c.toneMode,
                c.rtoneHz.map { String(format: "%.1f", $0) } ?? "-",
                c.ctoneHz.map { String(format: "%.1f", $0) } ?? "-",
                c.dtcsCode.map { String($0) } ?? "-",
                c.crossMode,
            ].joined(separator: "\t")
            print("\(c.index)\t\(c.name)\t\(c.frequencyHz)\t\(c.offsetHz)\t\(c.mode)\t\(c.duplex)\t\(c.skip ? "S" : "")\t\(tones)")
        }
        return 0
    }
}

extension Probe {
    /// Loads a saved file into the real window table and reports what VoiceOver sees:
    /// for each row, the number of cells exposed and any cell with no text.
    @MainActor
    static func tableCheck(file: String) -> Int32 {
        guard let data = FileManager.default.contents(atPath: file), data.count > MCPFile.header.count else {
            fputs("Could not read \(file)\n", stderr)
            return 1
        }
        _ = NSApplication.shared
        let image = [UInt8](data.dropFirst(MCPFile.header.count))
        let controller = MainWindowController()
        controller.show(channels: ChannelParser.channels(from: image))
        let table = controller.tableView
        let columns = ChannelColumns.all.count
        var problems = 0
        for row in 0..<table.numberOfRows {
            var exposed = 0
            for position in 0..<table.tableColumns.count {
                guard let cell = table.view(atColumn: position, row: row, makeIfNecessary: true) as? NSTableCellView else { continue }
                exposed += 1
                if (cell.textField?.stringValue ?? "").isEmpty { problems += 1 }
            }
            if exposed != columns {
                problems += 1
                print("row \(row): \(exposed) of \(columns) cells")
            }
        }
        // What VoiceOver walks: the accessibility children of each row.
        for row in [0, table.numberOfRows - 1] {
            let rowChildren = table.rowView(atRow: row, makeIfNecessary: true)?.accessibilityChildren()?.count ?? -1
            print("row \(row): accessibility children in row = \(rowChildren)")
        }
        // Do the cells sit under their headers on screen? Compare each column's header
        // rectangle with the cell in row 0, both in table coordinates.
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        for position in 0..<table.tableColumns.count {
            let header = table.rect(ofColumn: position)
            let cellView = table.view(atColumn: position, row: 0, makeIfNecessary: true) ?? NSView()
            let cellRect = table.convert(cellView.bounds, from: cellView)
            print(String(format: "column %d %@: header x=%.0f w=%.0f, cell x=%.0f w=%.0f",
                         position, table.tableColumns[position].title,
                         header.minX, header.width, cellRect.minX, cellRect.width))
        }
        // Where each cell says it sits: VoiceOver uses these positions to find the header.
        for position in 0..<table.tableColumns.count {
            let cell = table.view(atColumn: position, row: 0, makeIfNecessary: true) as AnyObject
            let col = cell.accessibilityColumnIndexRange?() ?? NSRange(location: -1, length: 0)
            let row = cell.accessibilityRowIndexRange?() ?? NSRange(location: -1, length: 0)
            print("cell at column \(position): column index range \(col.location), row index range \(row.location)")
        }
        // What VoiceOver reads as headers: the header view's accessibility children.
        let headers = table.headerView?.accessibilityChildren() ?? []
        print("header children: \(headers.count)")
        for (i, child) in headers.enumerated() {
            let element = child as AnyObject
            let title = (element.accessibilityLabel?() ?? "<none>")
            let role = (element.accessibilityRole?()?.rawValue ?? "<none>")
            print("  \(i): role=\(role) label=\(title)")
        }
        print("columns in table: \(table.tableColumns.map { $0.title })")
        print("rows: \(table.numberOfRows), columns: \(columns), problems: \(problems)")
        return problems == 0 ? 0 : 1
    }
}

extension Probe {
    /// Walks the window's accessibility tree from inside the app, using the same
    /// NSAccessibility calls VoiceOver makes, and prints each element's role and text.
    @MainActor
    static func dumpTree(file: String) -> Int32 {
        guard let data = FileManager.default.contents(atPath: file), data.count > MCPFile.header.count else {
            fputs("Could not read \(file)\n", stderr)
            return 1
        }
        _ = NSApplication.shared
        let image = [UInt8](data.dropFirst(MCPFile.header.count))
        let controller = MainWindowController()
        controller.show(channels: ChannelParser.channels(from: image))
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        func walk(_ element: AnyObject, depth: Int, limit: Int) {
            let role = element.accessibilityRole?()?.rawValue ?? "-"
            let label = element.accessibilityLabel?() ?? ""
            let value = (element.accessibilityAttributeValue?(.value) as? String) ?? ""
            let col = element.accessibilityColumnIndexRange?().location
            let row = element.accessibilityRowIndexRange?().location
            let extra = [col.map { "col=\($0)" }, row.map { "row=\($0)" }].compactMap { $0 }.joined(separator: " ")
            print(String(repeating: "  ", count: depth) + "\(role) label='\(label)' value='\(value)' \(extra)")
            guard depth < limit else { return }
            for child in element.accessibilityChildren?() ?? [] {
                walk(child as AnyObject, depth: depth + 1, limit: limit)
            }
        }
        let table = controller.tableView
        func describe(_ element: AnyObject) -> String {
            let role = element.accessibilityRole?()?.rawValue ?? "-"
            let label = element.accessibilityLabel?() ?? ""
            let value = (element as? TableCell)?.cellText ?? (element.accessibilityAttributeValue?(.value) as? String) ?? ""
            let col = (element.accessibilityColumnIndexRange?()).map { $0.location } ?? -1
            let row = (element.accessibilityRowIndexRange?()).map { $0.location } ?? -1
            return "\(role) label='\(label)' value='\(value)' col=\(col) row=\(row) class=\(type(of: element))"
        }
        if let cellView = table.view(atColumn: 7, row: 0, makeIfNecessary: true) as? TableCell {
            print("CELL attributes: " + ((cellView as AnyObject).accessibilityAttributeNames?() ?? []).map { $0.rawValue }.joined(separator: ", "))
        }
        print("TABLE attributes: " + ((table as AnyObject).accessibilityAttributeNames?() ?? []).map { $0.rawValue }.joined(separator: ", "))
        let axColumns = (table as AnyObject).accessibilityAttributeValue?(NSAccessibility.Attribute.columns) as? [Any] ?? []
        print("AXColumns count = \(axColumns.count)")
        for (i, col) in axColumns.enumerated() {
            let obj = col as AnyObject
            let header = obj.accessibilityAttributeValue?(NSAccessibility.Attribute.header) as AnyObject?
            let headerTitle = header?.accessibilityAttributeValue?(.title) as? String ?? "<no header>"
            let kids = (obj.accessibilityAttributeValue?(NSAccessibility.Attribute.children) as? [Any]) ?? []
            let firstValue = kids.first.flatMap { ($0 as AnyObject).accessibilityAttributeValue?(.value) as? String } ?? "<none>"
            print("  AXColumn \(i): header='\(headerTitle)' cells=\(kids.count) first cell value='\(firstValue)'")
        }
        print("TABLE header view children:")
        for child in table.headerView?.accessibilityChildren() ?? [] {
            let title = (child as AnyObject).accessibilityAttributeValue?(.title) as? String ?? "<no title>"
            let header = (child as AnyObject).accessibilityAttributeValue?(.value) as? String ?? "<no value>"
            print("  header: title='\(title)' value='\(header)' col=\(describe(child as AnyObject).components(separatedBy: " col=").last ?? "")")
        }
        print("TABLE children, first three: " + (table.accessibilityChildren() ?? []).prefix(3).map { describe($0 as AnyObject) }.joined(separator: " | "))
        print("ROW 0 children (in order):")
        if let rowView = table.rowView(atRow: 0, makeIfNecessary: true) {
            for (i, child) in (rowView.accessibilityChildren() ?? []).enumerated() {
                print("  [\(i)] " + describe(child as AnyObject))
                for grand in (child as AnyObject).accessibilityChildren?() ?? [] {
                    print("      -> " + describe(grand as AnyObject))
                }
            }
        }
        return 0
    }
}

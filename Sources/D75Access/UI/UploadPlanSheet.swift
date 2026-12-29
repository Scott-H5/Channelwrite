// UploadPlanSheet shows an upload plan as text in a sheet. The text is read-only, so VoiceOver
// can move through it line by line. Closing the sheet changes nothing.

import AppKit

@MainActor
final class UploadPlanSheet: NSObject {
    private let sheet: NSWindow
    private weak var parentWindow: NSWindow?
    // The sheet's buttons hold their target weakly, so the sheet keeps itself alive while open.
    private var keepAlive: UploadPlanSheet?
    // Runs when the operator presses Write to Radio. nil means the plan cannot be written,
    // and the sheet offers only Close.
    private let onWrite: (() -> Void)?

    init(title: String, text: String, onWrite: (() -> Void)? = nil) {
        self.onWrite = onWrite
        sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 380),
                         styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        sheet.title = title
        super.init()

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.string = text
        textView.font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        textView.setAccessibilityLabel("Upload plan")
        textView.isVerticallyResizable = true
        textView.textContainer?.widthTracksTextView = true
        textView.autoresizingMask = [.width]

        let scroll = NSScrollView()
        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        let close = NSButton(title: "Close", target: self, action: #selector(closePressed))
        // Escape closes the plan, as on every Mac sheet. Return on Close only when there is no
        // Write button, so Return can never write.
        close.keyEquivalent = "\u{1b}"
        close.setAccessibilityHelp("Closes the plan. Nothing is written to the radio.")
        var buttons: [NSView] = [close]
        if onWrite != nil {
            // Close stays the default, so Return never writes by accident.
            let write = NSButton(title: "Write to Radio", target: self, action: #selector(writePressed))
            write.setAccessibilityHelp("Writes the blocks listed in this plan to the radio, then reads it back. Only the memories shown above change.")
            buttons.insert(write, at: 0)
        }
        let buttonRow = NSStackView(views: buttons)
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 8

        let stack = NSStackView(views: [scroll, buttonRow])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 240).isActive = true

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
        sheet.initialFirstResponder = textView
        if onWrite == nil {
            sheet.defaultButtonCell = close.cell as? NSButtonCell
        }
    }

    /// Shows the plan on `window`.
    func present(on window: NSWindow) {
        parentWindow = window
        keepAlive = self
        window.beginSheet(sheet) { _ in }
    }

    @objc private func closePressed() {
        parentWindow?.endSheet(sheet)
        keepAlive = nil
    }

    /// Closes the sheet, then starts the write. The write itself reports progress in the status line.
    @objc private func writePressed() {
        parentWindow?.endSheet(sheet)
        keepAlive = nil
        onWrite?()
    }
}

# D75 Access (working name)

## One-liner

A VoiceOver-first, native macOS app for programming the Kenwood TH-D75 handheld, so blind ham operators can read, edit and save memories without Windows software. It reuses CHIRP's D75 driver logic (GPL-3).

## Status

Last updated: 2026-12-27

- Phase: building v1, step 1 (read-only)
- Working: `--probe <port>` identifies the radio. `--download <port> <new.d75>` reads the full image (1,955 blocks), byte-identical to CHIRP's own download. Read-only.
- Timing rule: after `0M PROGRAM`, reply waits must stay at 0.25 s (CHIRP's value). Longer waits made the radio drop out of programming mode, and the first block got no reply.
- Also working: window with port picker, Download button, status line and channel table. Parser matches CHIRP's own reading on the saved backup: 24 used channels (8 regular, 10 WX, 6 call channels), tones included, identical output.
- Tone modes: Tone, TSQL, DTCS and Cross are decoded from CHIRP's rules, but the backup only has Tone and WX channels, so TSQL and DTCS are not yet checked against real data.
- VoiceOver: each row's children were bare text fields, not table cells, so VoiceOver had no cell structure to walk in either direction. `TableCell` is now an AXCell with its text as the value and its real column and row, and it has no children. `TableRow` marks rows. `--tree` prints the structure. Needs a VoiceOver check after relaunch. Fix in progress (2026-12-28): the table now fits the window (uniform column resizing, no horizontal scroll), and `ChannelTableView` returns the header cells as column headers, the same fix Clearcopy's log table uses. Check that Tone and Duplex are read under their own headings.
- Names: blank for the saved channels (CHIRP reads the same blanks).
- Next up: confirm channel numbering and call-channel names on the radio's display; check TSQL and DTCS channels against a backup that has them

## Core features (v1)

1. Connect to the radio's serial port (for example `/dev/cu.usbmodem…`), detect baud rate and read the model ID. Done when: the app shows "TH-D75" and the firmware string, with no changes written to the radio.
2. Download the full memory image to a `.d75` file. Done when: the file is saved and CHIRP's Python tooling can open it.
3. Show channels in a keyboard-navigable table that VoiceOver reads row by row. Done when: a VoiceOver user can move through every channel and hear its name and frequency.
4. Edit and upload. Done when: an edit is written, read back and matches. Writes come after read-only features are tested on a real radio, and only with a backup image saved first.

## Non-goals

- No firmware flashing, ever. That is a separate project (OpenD74) and not this app.
- No iOS version in v1.
- No Windows or Linux version.
- No cloud sync or online database downloads in v1.

## Constraints

- Platform: macOS, native AppKit (chosen over SwiftUI for VoiceOver table behavior). Swift 6 toolchain.
- Dependencies: Apple frameworks only. Ask before adding any package.
- License: GPL-3, matching CHIRP. Credit CHIRP in the README and About box.
- Accessibility: VoiceOver-first. Every control has a label, everything works from the keyboard, no drag-only interactions. Also readable at large text sizes and small windows.
- Code style: lean and hardened. Few resources, tight clear code, handle every error path. Split files by area, not by size alone.
- Documentation: comment for future self and for learners. Explain why, not just what.
- Safety: never write to the radio without an explicit user request and a backup image saved first.

## Code map

- Reference driver: CHIRP `chirp/drivers/thd74.py`, class `THD75Radio` (protocol: `ID`, `0M PROGRAM`, 256-byte blocks with `R`/`W` framing, ACK `0x06`, `E` to exit).
- Build: `swift build` (debug binary at `.build/debug/D75Access`)
- Read-only radio check: `.build/debug/D75Access --probe /dev/cu.usbmodemXXXX`
- Channel parser: `Sources/D75Access/Image/ChannelParser.swift` (checked with `--channels <file.d75>` against CHIRP's `get_memory`)
- Window: `Sources/D75Access/UI/MainWindowController.swift`; shared download: `Sources/D75Access/Radio/RadioDownloader.swift`
- Serial wrapper: `Sources/D75Access/Serial/SerialPort.swift`; ID handshake: `Sources/D75Access/Radio/RadioSession.swift`

## Working notes

- Parking lot for scope creep: `docs/parking-lot.md` (create when first needed).
- Decisions: `docs/decisions.md` (create when first needed).

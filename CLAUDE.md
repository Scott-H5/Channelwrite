# Channelwrite

## One-liner

A VoiceOver-first, native macOS app for programming the Kenwood TH-D75 handheld, so blind ham operators can read, edit and save memories without Windows software. It reuses CHIRP's D75 driver logic (GPL-3).

## Status

Last updated: 2026-12-27

- Phase: building v1, step 1 (read-only)
- Working: `--probe <port>` identifies the radio. `--download <port> <new.d75>` reads the full image (1,955 blocks), byte-identical to CHIRP's own download. Read-only.
- Timing rule: after `0M PROGRAM`, reply waits must stay at 0.25 s (CHIRP's value). Longer waits made the radio drop out of programming mode, and the first block got no reply.
- Also working: window with port picker, Download button, status line and channel table. Parser matches CHIRP's own reading on the saved backup: 24 used channels (8 regular, 10 WX, 6 call channels), tones included, identical output.
- Tone modes: Tone, TSQL, DTCS and Cross are decoded from CHIRP's rules, but the backup only has Tone and WX channels, so TSQL and DTCS are not yet checked against real data.
- VoiceOver: fixed and confirmed by VoiceOver on one row in both directions (2026-12-28): each cell is a plain NSTableCellView, the table fits the window (no horizontal scroll), and `ChannelTableView` returns the header cells as column headings, the same approach Clearcopy's log table uses. Other rows still to check.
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
- Dependencies: Apple frameworks, plus Sparkle 2.10.1 for updates (added 2026-12-29 at Scott's request, the same version Clearcopy uses). Ask before adding any other package.
- License: GPL-3, matching CHIRP. Credit CHIRP in the README and About box.
- Accessibility: VoiceOver-first. Every control has a label, everything works from the keyboard, no drag-only interactions. Also readable at large text sizes and small windows.
- Code style: lean and hardened. Few resources, tight clear code, handle every error path. Split files by area, not by size alone.
- Documentation: comment for future self and for learners. Explain why, not just what.
- Safety: never write to the radio without an explicit user request and a backup image saved first.

## Code map

- Reference driver: CHIRP `chirp/drivers/thd74.py`, class `THD75Radio` (protocol: `ID`, `0M PROGRAM`, 256-byte blocks with `R`/`W` framing, ACK `0x06`, `E` to exit).
- Build: `swift build` (debug binary at `.build/debug/Channelwrite`)
- Read-only radio check: `.build/debug/Channelwrite --probe /dev/cu.usbmodemXXXX`
- Channel parser: `Sources/D75Access/Image/ChannelParser.swift` (checked with `--channels <file.d75>` against CHIRP's `get_memory`)
- Digital memories: call signs and DV code are `DigitalFields` in `ChannelParser.swift` (bytes 15-39 of the record); the editor shows them for DV and DR; the writer checks them in `ChannelWriter.apply`
- Window: `Sources/D75Access/UI/MainWindowController.swift`; shared download: `Sources/D75Access/Radio/RadioDownloader.swift`
- Open a saved file: `MCPFile.load` (in `Sources/D75Access/Image/MCPFile.swift`), used by File > Open Backup or Memory File… in `MainWindowController`
- Channel writer (edits, analog memories only): `Sources/D75Access/Image/ChannelWriter.swift`; editor sheet: `Sources/D75Access/UI/ChannelEditor.swift`; also `ChannelWriter.swap` (moves a memory, Command-Up/Down) and `blankEdit` (new memory)
- CSV import (CHIRP layout, analog rows; digital left out; name is the callsign, city kept as a location): `Sources/D75Access/Image/ChannelImporter.swift`; check from Terminal: `.build/debug/Channelwrite --import <image.d75> <channels.csv> <new.d75>`
- Backup list, copy and import (scratch-folder check: `.build/debug/Channelwrite --backup-check <file.d75>`): `Sources/D75Access/Image/BackupFiles.swift`; list window: `Sources/D75Access/UI/BackupManagerSheet.swift` (File > Backup Manager…)
- Locations (city per memory, not sent to the radio; saved as `<name>.locations.json` beside the .d75): `Sources/D75Access/Image/LocationStore.swift`
- Edit check (writer tests, from Terminal): `.build/debug/Channelwrite --edit-check <file.d75>` saves a sample edit beside the file
- Serial wrapper: `Sources/D75Access/Serial/SerialPort.swift`; ID handshake: `Sources/D75Access/Radio/RadioSession.swift`

## Working notes

- Parking lot for scope creep: `docs/parking-lot.md` (create when first needed).
- Decisions: `docs/decisions.md` (create when first needed).

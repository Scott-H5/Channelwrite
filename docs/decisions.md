## 2026-12-28: The editor changes only the fields it shows

- **Decision:** `ChannelWriter` changes only the bits for mode, duplex, tone, name, frequency, offset and skip. Every other bit keeps its value from the radio.
- **Why:** CHIRP clears the whole 40-byte memory before it writes, so any bit it does not know about is lost. The radio may use those bits for settings we have not mapped, so we keep them.
- **Effect:** a save can't wipe a setting we don't understand. The cost is that a memory's unknown bits are carried over even when the channel's meaning changes.

## 2026-12-28: The editor works on analog memories only

- **Decision:** digital (DV and DR), split, weather and call channels are refused, with a plain reason. Frequencies must sit on one of the radio's tuning steps, as CHIRP requires. Offsets must be multiples of 5 kHz.
- **Why:** digital memories have call-sign fields the editor does not show, and a half-written memory is worse than a refused one. CHIRP's tuning-step rule decides which frequencies are valid (146.221 MHz needs a 1 kHz step, which the radio does not have, so it is refused). The memory keeps its stored step when the new frequency still fits it, so an unchanged frequency writes the same bytes.
- **Effect:** digital channels, and frequencies on other steps, need a later change.

## 2026-12-28: Edits stay in the window until a copy is saved

- **Decision:** editing changes a working copy in the window. "Save a Copy" writes a new file, and the panel and `MCPFile.save` both refuse to replace an existing file.
- **Why:** nothing reaches the radio, and an earlier file is never overwritten.

# Decisions

Choices made for the project and why. Newest first.

## 2026-12-28: Show cross-tone modes with CHIRP's wording

- **Decision:** the Tone column shows cross modes in CHIRP's wording, such as `DTCS->`, not the radio's short display form `D/o`.
- **Why:** the wording is clearer when read aloud by VoiceOver, and it matches CHIRP, so the two tools can be compared directly.
- **Effect:** the table won't match the radio's screen word for word for cross modes. The mapping is in `ChannelColumns.toneText`.

## Import from a CHIRP-layout CSV (2026-12-28)

- **Decision:** the importer reads CHIRP's CSV layout, which RepeaterBook's CHIRP export uses. Each analog row is stored in the memory its Location names, and each row goes through the same checks as the editor.
- **Why:** CHIRP's layout is the common format, and one importer covers both. Rows the radio cannot store are listed with the reason.
- **Decision:** the radio's name is the callsign only: the text before the first space in the Name column. The city comes from the Comment column and is kept as a location in this app. Locations are not sent to the radio.
- **Why:** the radio has one name field of 16 characters, and it holds the callsign. It has no field for a location, so locations live in a `<name>.locations.json` file beside the saved `.d75`, keyed by memory number. A location is lost if that file is lost, but the callsign stays on the radio.
- **Decision:** locations stay with the window and are not cleared by Download. They apply to the memory at that number, so a radio that has changed since the import may show a location on the wrong channel.
- **Why:** a download should not silently drop work from an import.
- **Decision:** digital rows (DV, DIG and DR) are left out, and listed.
- **Why:** their call-sign fields are not handled yet.
- **Decision:** an imported row replaces the memory at its Location, including any memory already in use. The report says how many were replaced.
- **Why:** the file's numbers are the radio's memory numbers. A replaced memory is cleared first, as CHIRP writes a new memory, so no old fields are left behind.
- **Decision:** split memories are edited and imported. The offset field holds the transmit frequency, and the table says "TX" before it.
- **Why:** CHIRP stores a split this way, and RepeaterBook files include split rows.
- **Decision:** the writer now sets the narrow bit for NFM and the band byte on every write, as CHIRP does.
- **Why:** an NFM edit would otherwise differ from CHIRP's bytes.
- **Check:** all 361 imported analog rows read back in CHIRP with the same name, frequency, offset, duplex, mode, tones, DTCS code and cross mode as the CSV.


## Moving, adding and the step column (2026-12-28)

- **Decision:** Command-Up and Command-Down move the selected memory one number, by swapping it with the neighbouring memory. The channel keeps its fields, skip flag, group and location. Swapping with an empty memory moves the channel into it.
- **Why:** the table's order is the memory order, and the radio loads memories by number, so moving a row is the same as reordering what goes to the radio. A swap never loses data, and moving twice gives back the original image.
- **Decision:** digital memories can't be moved yet, and the move is refused with a reason.
- **Why:** their call-sign data is not mapped, so it could stay behind at the old number.
- **Decision:** Add Channel asks for an empty memory number from 0 to 999, then opens the editor with starting values (simplex FM on 146.520 MHz). Saving stores the channel in the working copy and clears any location left in that memory.
- **Why:** the table lists only used memories, so the editor needed another way to reach an empty one.
- **Decision:** the table has a Step column, from the memory's tuning step (for example "5 kHz" or "6.25 kHz"). The step list now lives in ChannelParser.
- **Why:** CHIRP shows the step, and the CSV carries it. The parser is the one place that reads the record, so the list belongs there.

## Opening a saved file, and discarding edits (2026-12-28)

- **Decision:** File > Open Backup or Memory File… (Command-O) loads any saved .d75 into the window, with the locations beside it. Its panel opens in the backups folder, so the saved backups are listed there. This is the first step of the backup manager; a separate list window is not built yet.
- **Why:** a file picker already lists and opens files, and the same command opens a file from anywhere, so one command covers both backups and imports. Export is Save a Copy.
- **Decision:** before a download or an open replaces the window's image, the app asks first if there are edits no saved copy holds. Saving a copy, or opening a file, clears that state.
- **Why:** replacing the image throws the window's edits away, and an accidental Command-O or Download should not do that silently.
- **Decision:** a file is opened only if its size and first bytes match a TH-D75 image. Anything else is refused with a reason.
- **Why:** a wrong file loaded as memories would show channels that are not there.

## Location in the editor (2026-12-28)

- **Decision:** the editor has a Location field next to Name. Its value is saved with the memory's other edits, but kept in the app's location file, not in the radio's image.
- **Why:** the radio has no location field. Keeping it beside the image means a city can be fixed by hand without changing anything the radio stores.

## Region for offsets (2026-12-28)

- **Decision:** the editor suggests the usual offset size for the band, for a region the operator picks (Memory > Region for Offsets; North America by default). It fills the offset only when plus or minus is chosen and the offset is zero.
- **Why:** the usual offset depends on the region, and a suggestion saves typing. The direction is not suggested, because it depends on the band plan, and a typed offset is never replaced.
- **Decision:** the region is kept in the app's preferences, not in the radio.

## Custom offsets (2026-12-28)

- **Decision:** a Custom region lets the operator set the usual offset for each of the four listed bands (6 m, 2 m, 1.25 m, 70 cm). Memory > Custom Offsets… holds the values, which start from the North American ones and are kept in the app's preferences.
- **Why:** a split can differ from what the app was built with, or a band can be missing. The operator can correct the suggestion without a code change.
- **Decision:** bands not in the list get no suggestion. The offset can still be typed in the editor, which takes any multiple of 5 kHz up to 100 MHz.
- **Why:** adding a band needs a band edge, and the editor already accepts any offset, so an unlisted band is not blocked.

## Upload plan, read only (2026-12-28)

- **Decision:** File > Plan Upload… reads the radio (saving a backup), compares it with the working copy, and shows the plan in a sheet: the memories that would change, the blocks, any bytes outside the memories the app edits, and any change the radio made since the window last read it. It writes nothing.
- **Why:** the plan is the check the write will depend on, and it can be reviewed without any risk to the radio.
- **Decision:** the window keeps the image from its last read as the base. The plan treats a radio change since then as a warning.
- **Why:** writing would overwrite a change made with the radio's own keys.

## Plan sorts blocks by what changed (2026-12-28)

- **Decision:** the upload plan writes only blocks whose differences are all inside edited memories. Blocks that differ only outside them are listed as radio-only and never written. A block with both kinds is refused.
- **Why:** the radio changes some data outside the memories between reads with nothing edited. Writing that data back would overwrite whatever the radio wrote itself.
- **Decision:** the radio-changed warning counts only changes inside edited memories.
- **Why:** a warning about data the app never writes would stop every upload.

## Write to radio (2026-12-28)

- **Decision:** the only write is the Write to Radio button on a plan sheet. Its plan is the one shown, so the write sends the same blocks the operator read.
- **Why:** nothing should reach the radio without a plan the operator has read.
- **Decision:** the write sends only planned blocks, never blocks 1953 and 1954, and stops at the first block that is not acknowledged. "E" always leaves programming mode.
- **Why:** this matches CHIRP's sequence, and a partial write is safer to stop than to continue.
- **Decision:** after a write, the window reads the radio back and compares the written blocks. A mismatch or failure offers Plan Restore from the backup, never a write.
- **Why:** the backup is the way back, and the operator should see that plan before anything is written.

## Special channels, in the window (2026-12-28)

- **Decision:** weather channels and analog (FM) call channels can be edited in the window, but only their name and frequency change. Their other fields stay as the radio has them.
- **Why:** CHIRP locks the other fields for these channels, and the radio stores them in ways the app has not mapped.
- **Decision:** scan edges, priority, and digital call channels are read only for now.
- **Why:** digital call channels go with digital channels, and the scan edges and priority are not in use on this radio.
- **Decision:** a plan with any special-channel change refuses to write.
- **Why:** writing special channels is not built, so the change would be left out silently. The refusal says so.

## Digital memories (2026-12-28)

- DV and DR memories are edited in the window: mode, UR call, RPT1 and RPT2 call signs, and the DV code. The tone controls are off for them, and their tone bytes are kept as the radio has them.
- The call-sign bytes follow CHIRP exactly: bytes 15-22 UR, 23-30 RPT1, 31-38 RPT2, and byte 39 bits 6-0 the DV code. Calls are padded with zero bytes, as CHIRP writes them. A call is written only when it changed, so an unchanged call keeps its exact bytes.
- DR is stored as mode 7 and DV as mode 1, as CHIRP does. Switching a memory between them changes only the mode bits.
- The DV code is limited to 0 to 99 here. The field is 7 bits (up to 127), and the range the radio accepts has not been confirmed. Check it before relying on codes above 99.
- Call signs are shown and stored in capitals, so typed calls match what the radio shows.
- A digital memory moves with its call signs. Switching a memory from digital to analog leaves its call-sign bytes in place, unseen, as the other hidden bits are kept.

## Updates, universal build and release (2026-12-29)

- **Sparkle 2.10.1** (MIT) is the update checker, the same version Clearcopy pins. It is the app's only outside package, added at Scott's request.
- **One update key.** Sparkle's key tool keeps one signing key per Mac, and Clearcopy's key was already there, so Channelwrite uses it too. Sparkle recommends one key for all apps.
- **Not sandboxed.** Channelwrite has no entitlements, so Sparkle replaces the app directly and needs no installer service.
- **Universal build.** `swift build -c release --arch arm64 --arch x86_64` gives one binary for both chips, so one download serves both. Intel support can be dropped later by building for arm64 only.
- **Ad hoc builds drop the hardened runtime.** Without a team ID, the hardened runtime makes macOS refuse Sparkle's framework. Release builds keep it, signed with the Developer ID, so every part has the same team.
- **The signing name** shows as "William Howell (D58YTXP5JN)", the legal name on the Apple developer account. The app's public name is Channelwrite.

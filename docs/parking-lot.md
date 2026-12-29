# Parking lot

Ideas that are wanted but wait until the core functions work. Each one lists why it waits.

## Backup manager (list, export and import built 2026-12-28)

- **Wanted:** a window or menu item to list the saved backups in `~/Documents/D75-backups/`, open one to read its channels, export a copy to another place, and import a `.d75` file from elsewhere.
- **Why it waits:** the core is still being proven: download, read, and the table with VoiceOver. Backups are saved automatically before every download, so nothing is lost while this waits.
- **Done so far:** File > Open Backup or Memory File… (Command-O) opens any saved .d75 in the window, with the warning for unsaved edits. The open panel starts in the backups folder.
- **Done (built 2026-12-28, waiting for Scott's test):** File > Backup Manager… lists the backups newest first, with name, date and size. Open (or Return), Export a Copy… and Import a File… work from the list. A copy never replaces a file, and it brings the locations file along. The check from Terminal is `--backup-check`.
- **Delete (built 2026-12-28, waiting for Scott's test):** Delete… (button, row menu, Command-Delete) moves one or more selected backups and their locations files to the Trash after one confirmation. Each file is moved on its own, and any that fail are named. Open and Export work on one backup at a time. Nothing is removed permanently by the app.

## Edit and upload channels

- **Wanted:** add channels from outside sources (for example a CSV or a repeater list), add or change names in the table, and upload the result to the radio.
- **Why it waits:** upload writes to the radio, so it needs its own design: a backup first, a read-back check, and your explicit go-ahead for each write. Reading and the table come first.
- **Confirmed so far:** a name typed on the radio shows in the table after a fresh download (channel 11, 2026-12-28).

## Region-based offset suggestions (done 2026-12-28)

- Memory > Region for Offsets chooses North America (the default), Europe, or no suggestion. The editor fills in the usual offset size when plus or minus is chosen and the offset is zero. The direction is still the operator's choice.
- Notes from the first version: 2 m is 600 kHz in both regions, 70 cm is 5 MHz in North America and 7.6 MHz in Europe, 1.25 m is 1.6 MHz in North America, 6 m is 1 MHz in North America. Other bands get no suggestion. These values should be checked against the operator's band plan before relying on them.

- **Custom region (added 2026-12-28):** Memory > Custom Offsets… sets the usual offset for each of the four bands. Custom starts from the North American values. Bands the app does not list get no suggestion; the editor still accepts any offset typed by hand.

### Original notes

- **Wanted:** when a memory is set to plus or minus, suggest the usual repeater offset for the operator's region, for example plus or minus 600 kHz on 70 cm in North America, or plus or minus 5 MHz on 2 m. Europe and other regions use different splits.
- **Why it waits:** it is a convenience, not a radio rule. CHIRP does not check repeater pairs, and nothing in the image says which convention a memory follows.
- **Notes:** all the standard offsets are multiples of 5 kHz, so they already fit the editor's offset rule. The region choice would be a setting in the app, not in the radio.

## Keyboard shortcuts and menu

- **Wanted:** a menu bar menu with the main actions, and Command shortcuts for them: Command-E to edit the selected memory, Command-S to save a copy, Command-D to download from the radio, and Command-U to upload to the radio once upload exists.
- **Why it waits:** Edit, Save a Copy and Download are already buttons, so the shortcuts are a convenience. Upload does not exist yet, so its shortcut waits for it.
- **Notes:** Command-S saves a copy, never the radio. Command-U opens Plan Upload, which reads the radio and shows the plan. Writing happens only through the plan sheet's Write to Radio button (done 2026-12-28).

## Location editing (done 2026-12-28)

- The editor has a Location field, saved in the `.locations.json` file beside the image. The radio is not changed.

## Keyboard navigation in the editor (done 2026-12-28)

- **Wanted:** Tab and Shift-Tab move through every field and option in the editor in a clear order, and the popups respond to the keyboard as a VoiceOver user expects.
- **Done:** tested by Scott with VoiceOver. Tab and Shift-Tab move between fields, and the popups open from the keyboard.

## Standard editing commands in text fields (done 2026-12-28)

- **Wanted:** Command-A to select all, plus Command-C, Command-V, Command-X, Command-Z and the usual arrow and Home/End movement in every text field, including the name, frequency and offset fields and the import and add-memory prompts.
- **Done:** the Edit menu has these commands with their keys. Scott tested them in the text fields and they work.

## Upload: settings

- **Wanted:** write radio settings (the menus) from the app, with the same plan, backup, read-back and restore steps as channels.
- **Why it waits:** settings are not mapped. The plan treats their blocks as radio-only, and the radio changes some of that data itself between reads (blocks 1236, 1237, 1238, 1242). Each setting needs its byte mapped and tested on the radio, one at a time.

## Upload: digital memories (built and radio-tested 2026-12-28/29; CSV import of DV and DR rows built 2026-12-29)

- **Done:** DV and DR memories are read with their call signs (UR, RPT1, RPT2) and DV code. The editor edits them: mode DV or DR, the call signs and the DV code (0 to 99). Their tone controls are turned off. Moves carry the call signs with the memory. The plan and the write treat the record like any other memory.
- **Checked:** the edit checks pass, and CHIRP reads back the same call signs and codes that the app reads from a CHIRP-written file. The byte offsets were confirmed against CHIRP's own record.
- **Radio test (2026-12-29, passed):** `--digital-test <port> --memory 1 --yes` wrote memory 1 as DV (blocks 64 and 256), read it back (UR CQCQCQ, DV code 1), and restored it from the backup, which matched. The first try stopped at block 64 because the radio confirmed late, so writes now wait 1 s for each confirmation (reads still wait 0.25 s). The DV code range 0 to 99 is still unconfirmed.

## Upload: special channels (writing built 2026-12-29; radio tests passed)

- **Done and tested on the radio:** the weather channels, the analog and DV call channels (VHF, 220M, UHF). Name and frequency change; a DV call channel also takes its call signs and DV code. A plan lists them and writes only their blocks.
- **Scan edges (built and radio-written 2026-12-29):** Lower00 and Upper00 can be set to a frequency. An empty edge is started as a new memory is. The edges can be set from the command line with `--scan-edges <port> <lower MHz> <upper MHz> --yes`, which leaves them set. The window can change an edge that is already set, but it cannot start an empty one.
- **Radio write (2026-12-29, done):** Lower00 is set to 146.225 MHz and Upper00 to 147.210 MHz, in blocks 47 and 230. Read back matched. The backup before the write is `d75-2026-12-29T00-58-12Z.d75`. The edges were left set on purpose.
- **Window (built 2026-12-29; Scott tested editing):** Edit Channel… on Lower00 or Upper00 changes frequency and name. Mode, tone and the other fields stay off, as for the other special channels.
- **Priority (radio write 2026-12-29, done):** the priority channel was empty. It is now set to 146.520 MHz, in blocks 49 and 247, and read back. Backup before the write: `d75-2026-12-29T01-26-05Z.d75`. It was left set on purpose. It can be edited in the window.

### Original notes

- **Wanted:** edit and write the weather and call channels.
- **Why it waits:** the window cannot edit them yet, and they have fields the editor does not show.

## Upload: more than one memory, and more tests

- **Wanted:** a plan with several memories, tested on the radio. Then a test of the window's Plan Restore path with a real failure.
- **Why it waits:** the first real test changed one memory. Several memories means more blocks in one write, which should be tried with a backup in hand.
- **Done 2026-12-28:** `--write-test <port> --yes --memories 3` renamed memories 1 to 3 (TESTM1 to TESTM3), wrote, read back, and restored the blank names. All three sit in one block (256), so the test did not yet cross blocks. Next: a test whose memories fall in different blocks.
- **Done 2026-12-28, cross-block:** `--write-test <port> --yes --pick 1,7` changed the names and repeater tones of memories 1 and 7, whose records sit in blocks 64 and 65. It wrote blocks 64, 65 and 256, read them back, and restored the names and tones from the backup. Both memories match the pre-test backup.

## Next radio: Wouxun KG-UV96 amateur (after the D75 is finished)

- **Wanted:** read, edit and write the amateur KG-UV96 (not the GMRS KG-UV96G).
- **Why it waits:** the D75 work comes first. The UV96 is a second radio, so the app would need a second driver.
- **What we know:** CHIRP in this project has only the GMRS driver, `vendor/chirp/chirp/drivers/kguv96g.py` (model KG-UV96G, identify string "T3", experimental). Its transmit frequencies are limited to GMRS, so the amateur radio needs different limits. The amateur model is probably the same hardware family, so the GMRS driver is a starting point, not a finished answer.
- **Needed first:** a read-only identify and full download from the radio, to compare its model string and memory layout with the GMRS driver before writing anything.

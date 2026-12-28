# Parking lot

Ideas that are wanted but wait until the core functions work. Each one lists why it waits.

## Backup manager

- **Wanted:** a window or menu item to list the saved backups in `~/Documents/D75-backups/`, open one to read its channels, export a copy to another place, and import a `.d75` file from elsewhere.
- **Why it waits:** the core is still being proven: download, read, and the table with VoiceOver. Backups are saved automatically before every download, so nothing is lost while this waits.
- **Notes:** the app has no way to load a saved file yet. The `--channels` and `--table-check` modes can read one from Terminal, but not from the window.

## Edit and upload channels

- **Wanted:** add channels from outside sources (for example a CSV or a repeater list), add or change names in the table, and upload the result to the radio.
- **Why it waits:** upload writes to the radio, so it needs its own design: a backup first, a read-back check, and your explicit go-ahead for each write. Reading and the table come first.
- **Confirmed so far:** a name typed on the radio shows in the table after a fresh download (channel 11, 2026-12-28).

## Region-based offset suggestions

- **Wanted:** when a memory is set to plus or minus, suggest the usual repeater offset for the operator's region, for example plus or minus 600 kHz on 70 cm in North America, or plus or minus 5 MHz on 2 m. Europe and other regions use different splits.
- **Why it waits:** it is a convenience, not a radio rule. CHIRP does not check repeater pairs, and nothing in the image says which convention a memory follows.
- **Notes:** all the standard offsets are multiples of 5 kHz, so they already fit the editor's offset rule. The region choice would be a setting in the app, not in the radio.

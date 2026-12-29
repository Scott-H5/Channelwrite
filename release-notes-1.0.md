# Channelwrite 1.0

The first public version. Channelwrite reads, edits and writes the memories of the Kenwood TH-D75 handheld, with VoiceOver in mind. It is built with AppKit, so VoiceOver's table and menu commands work, and the window also reads well at large text sizes.

## What it does

- Downloads the radio's memories and saves a backup of every download.
- Shows the channels in a table: memory, name, location, frequency, offset, mode, step, duplex, tone and skip.
- Edits analog and digital (DV and DR) memories, the weather and call channels, and the scan edges and priority channel. Edits are made in a working copy first.
- Imports a CHIRP-layout CSV file, including its DV and DR rows.
- Plans every upload before anything is written. The plan lists exactly what would change. Only Write to Radio sends it, and the app reads the radio back to check.
- Lists, opens, exports, imports and deletes backups. Deleted backups go to the Trash, so they can be put back.
- Checks for new versions, from the Channelwrite menu.

## Not in this version

- The radio's menu settings cannot be changed.
- DIG (digital) rows are not imported from CSV.
- Only the TH-D75 is supported.

## Before you write to a radio

Reading the radio is safe. Writing overwrites its memories. Keep a copy of any backup you care about, and read the plan before you choose Write to Radio.

## Tested on

One TH-D75, with a backup taken before every write and restored afterward. Other TH-D75 units have not been tested.

Credit: the TH-D75 protocol and memory layout come from CHIRP (GPL-3).

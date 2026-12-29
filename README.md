# Channelwrite

A VoiceOver-first macOS app for reading and editing memories in the Kenwood TH-D75 handheld. It is built with AppKit, so it works with VoiceOver's table and menu commands, and the window also reads well at large text sizes.

This is an independent project. It is not made or endorsed by Kenwood.

## What it does

- Reads the radio's memory image over the USB serial port and saves it as a `.d75` file.
- Shows the channels in a table: memory, name, location, frequency, offset, mode, step, duplex, tone and skip.
- Edits analog and digital memories, and the weather, call and scan-edge channels. Edits are made in a working copy first.
- Imports a CHIRP-layout CSV file into a copy of the memories.
- Plans an upload: it compares the radio with the working copy and lists exactly what would change. Only after you press Write to Radio does it write, and it reads the radio back to check.
- Keeps a backup of every download, and lets you open, export, import and delete backups.

## What it does not do

- It does not change the radio's menu settings.
- It does not flash firmware.
- It does not import DIG (digital) rows from a CSV file.

## Status

Tested on one TH-D75, with a backup taken before every radio write and restored afterward. Other TH-D75 models and other radios are not tested. Expect rough edges.

## Safety

Reading the radio is safe. Writing overwrites the radio's memories. The app always saves a backup first, plans the write before it sends anything, and checks the result by reading the radio back. Keep a copy of any backup you care about, and read the plan before you press Write to Radio.

## Updates

Channelwrite checks for new versions with [Sparkle](https://sparkle-project.org), like Clearcopy does. Use Channelwrite > Check for Updates…, or choose how often it checks under Channelwrite > Automatic Updates. An update is installed only after its signature is checked against the author's key.

## Build

You need macOS 14 or later and the Swift 6 toolchain (Xcode or the Command Line Tools). The app is built for both Apple silicon and Intel Macs, in one file.

```bash
swift build                     # debug build (the bare program cannot find Sparkle; use the app below)
bash build_app.sh               # builds Channelwrite.app and copies it to /Applications
```

`build_app.sh` makes an app bundle, so macOS can list it under Privacy & Security. Give the app access to Documents and the Trash when macOS asks.

To make a release for download, `release.sh` signs the app with a Developer ID, sends it to Apple to be notarized, and makes the download and the update zips. Then `tools/make-appcast.sh` writes the update feed. Publish the zips and `appcast.xml` on a GitHub release.

Command-line checks, from Terminal, are listed in `CLAUDE.md`. The ones that write to the radio need `--yes`.

## Credits

The D75 protocol and memory layout come from [CHIRP](https://github.com/kk7ds/chirp) (`chirp/drivers/thd74.py`, class `THD75Radio`). CHIRP is licensed GPL-3, and this project is too. See `LICENSE`.

The project's own notes are in `docs/`: `decisions.md` records why things are done the way they are, and `parking-lot.md` lists work that is wanted but not yet built.

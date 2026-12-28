# D75 Access (working name)

A VoiceOver-first macOS app for reading and editing memories on the Kenwood TH-D75, built with AppKit.

Status: early planning. Nothing here talks to a radio yet.

## Credits

The D75 protocol comes from [CHIRP](https://github.com/kk7ds/chirp) (`chirp/drivers/thd74.py`, class `THD75Radio`), licensed GPL-3. This project is also GPL-3. See `LICENSE`.

## Safety

Reading the radio is safe. Writing overwrites the radio's memories. Save a backup image before any write.

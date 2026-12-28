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

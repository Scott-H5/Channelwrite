# Upload design

Status: built 2026-12-28, not yet tested on the radio. File > Plan Upload… reads the radio, saves a backup, and shows the plan. The plan sheet's Write to Radio button writes the planned blocks, reads the radio back and compares. A failed write or read-back offers a restore plan, never a write. The first radio test still needs Scott's go-ahead, then a single renamed memory and a restore.

## What upload does

Upload writes the working image (the radio's image with the window's edits) to the radio's memory, over the same programming session the download uses. It is the one feature that can change what the radio does, so everything below makes a bad write reversible or visible before it happens.

## Revision 2026-12-28: radio-only data

Some blocks outside the memories change on the radio between reads, with nothing edited (blocks 1236, 1237, 1238 and 1242 in the 2026-12-28 reads). Those bytes are not channels, and writing them back would overwrite whatever the radio wrote itself. So the plan now sorts every differing block:

- **Write:** every differing byte is inside an edited memory (flags, records or names of the 1000 regular memories).
- **Refused:** the block mixes edited and outside bytes. The upload stops until it is sorted out.
- **Radio-only:** every differing byte is outside the edited memories. Listed, never written.

The "radio changed since the window read it" warning counts only changes inside edited memories, because only those could be overwritten.

## What CHIRP does, and what we chose

From `chirp/drivers/thd74.py` (TH-D75) and `chirp/drivers/thd72.py` (TH-D72):

- Enter programming mode with `0M PROGRAM`, expect `0M`, then switch to 57600 baud.
- Write each block as `W`, the block number (16-bit, big-endian), and a zero, then the 256 bytes. Wait for ACK `0x06`.
- Always end with `E`, even after an error.
- **Which blocks.** The D75 driver writes blocks 0 through 1952 and skips the last two. It does not track changes. The TH-D72 driver does: each setter marks its block as changed, and only those blocks are written. The D75 full write is the driver's default, with no comment giving a reason. It is not an integrity measure we can rely on, because the D72 approach only works if every edit marks its block. We will compare the working image with the fresh download instead, byte for byte, so no change can be missed.
- **Blocks 1953 and 1954.** In the fresh backup from 2026-12-28, every byte of blocks 1951 through 1954 is 0xFF, and so is every block from 1280 to 1954. The image's data ends at block 1279 (image offset 0x4FFFF). The content gives no reason for the skip, so the reason is unknown. Under the changed-blocks rule these two blocks never change, because no field the app edits maps to them, so they are never written. If a later change ever did alter them, the plan would show it and the operator would see it before writing.
- **Failed block.** CHIRP's loop reads up to 10 times for an ACK, then reports the failure, without resending. Ours stops at the first block that is not ACKed.

## Safety steps, in order

Each step runs only when the previous one passes.

1. **Fresh backup, read only.** Download the radio's image and save it to `~/Documents/D75-backups/` before anything else. The download is the tested one, byte-identical to CHIRP.
2. **Base check.** The window keeps the image as it was last read from the radio (the base). Compare the fresh download with the base. If they differ, the radio changed after the window was loaded (for example, a change made with the radio's own keys). Stop and show the differences, because the window's edits would overwrite that change.
3. **Plan.** Compare the working image with the fresh download, block by block, and list what would change: memories added, changed, cleared or moved, and the blocks that differ. Show the list, with the port name, and say that radio settings are not part of the plan.
4. **Write button.** A sheet shows the plan with a **Write to Radio** button and a **Cancel** button. Cancel is the default. Nothing is written unless the operator presses Write to Radio after reading the plan.
5. **Write.** Send only the blocks that differ from the fresh download. Stop at the first block that is not ACKed. Always send `E` at the end.
6. **Read back.** Download the whole radio image and compare it with the working image. Report every block that differs.
7. **Report.** Say what was written, what was read back, and where the backup is. If read-back fails, the window says which blocks differ and does not claim success.

**Restore offer.** If a write fails or read-back does not match, the window says plainly that the radio may hold a mix of old and new blocks, names the backup file, and offers **Restore Previous Memories**. That button opens the same plan and Write button, with the backup as the image to write. It is never started automatically, so the operator can see the plan first.

## What upload does not touch

- **Radio settings** (the menus). They are not mapped, so they are not in the plan. Blocks that hold only settings are written only if their bytes changed, and the app never changes them.
- **Digital memories** and their call-sign data. The app does not read or write those fields yet, so any digital memory in the plan blocks the upload.
- **Special channels** (weather and call channels). The window cannot edit them, so they are not in the plan.

## Commands and state

- Upload is in the File menu with Command-U, as the parking lot says. It is enabled only after a download in this session and only when the plan has changes.
- Upload is blocked while a sheet is open.
- The window keeps the base image and the last backup path, and shows both in the status line after a write.

## Testing plan (needs the radio and Scott at the keys)

1. Read-only check first: download, plan with no changes, confirm the plan is empty and nothing is written.
2. One change: rename one memory in the window, write it, read back, confirm only that memory changed. Then use Restore Previous Memories, read back, and confirm the radio matches the backup.
3. Only after steps 1 and 2 pass does the normal workflow come into use.

Each write in this testing plan needs Scott's explicit go-ahead in chat.

## Decisions

1. **Blocks 1953 and 1954:** not written under the changed-blocks rule. Their reason for being skipped is unknown, and they are empty in this radio.
2. **Changed blocks only:** yes. Writes touch the least of the radio, and settings blocks stay as they are.
3. **Confirmation:** a Write to Radio button after reading the plan.
4. **Restore:** offered after a failed write or read-back, never started automatically.

# Radio settings log

Each setting is found by changing it on the radio, one at a time, and downloading an image
after each change. The bytes that differ from the starting image show where the setting is
stored. Image offsets are given in hex, after the 256-byte file header, so they match
`ChannelParser` and CHIRP's `MEM_FORMAT`.

The starting point for each setting is the value it had before we changed it. Each setting is
put back before the next one is tried.

## Menu 900: Backlight control

Options on the radio: Auto DC/n (default), On, Manual. The radio's label for the default is
"Auto DC/n", as read from the screen.

| State   | Byte 0x1060 | Byte 0x38C |
|---------|-------------|------------|
| Auto    | 03          | 05         |
| On      | 01          | A5         |
| Manual  | 00          | A5         |
| Auto (returned) | 03  | A5         |
| Manual (repeated) | 00 | A5        |

| On (repeated)     | 01 | A5        |

| Auto (plain)      | 02 | A5        |

The second Manual and On images matched the first ones byte for byte, so the readings repeat.
The order when turning the knob clockwise is Auto DC/n, then Manual, then On, then Auto.

The radio was returned to Auto DC/n at the end. That image matches the starting image byte for byte.

So byte 0x1060 holds all four backlight options: Manual = 00, On = 01, Auto = 02, Auto DC/n = 03.
Auto DC/n is the default.

- **0x1060 is the backlight setting.** It changes with each option and returns to 03 when set
  back to Auto.
- **0x38C is not the backlight setting.** It changed between the first baseline and the first
  "On" image, and it did not return when Auto was set again. Nothing else was changed on the
  radio in between, as far as we know. Its cause is still open; a later sweep may show it.

Files (in `~/Documents/D75-backups/`): `baseline-backlight-110549.d75` (Auto),
`backlight-on-111112.d75` (On), `backlight-manual-111231.d75` (Manual),
`backlight-auto-again-111342.d75` (Auto, returned), `sweep-start-111632.d75` (Auto, sweep start).

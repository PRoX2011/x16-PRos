# x16-PRos Configuration Guide

x16-PRos uses configuration files stored in `CONF.DIR` (except `SYSTEM.CFG`, which is at root).

## Configuration Files

| File | Purpose | Format / Notes |
|---|---|---|
| `SYSTEM.CFG` | Boot and MS-DOS compat. settings | `KEY=VALUE` lines |
| `FIRST_B.CFG` | First boot flag | `0` or `1` |
| `USER.CFG` | Username | Plain text, max 31 chars |
| `PASSWORD.CFG` | Encrypted password | XOR-encrypted payload |
| `PROMPT.CFG` | Shell prompt template | Max 63 chars |
| `THEME.CFG` | Terminal color palette | 16 lines of `index, r, g, b` |
| `TIMEZONE.CFG` | Timezone offset | Integer hours from UTC |
| `FONT.CFG` | Active font filename | Plain text, max 15 chars |
| `XMS.CFG` | Load the XMS driver at boot | `ON` or `OFF` |
| `ENV.CFG` | MS-DOS environment variables | `KEY=VALUE` lines |
| `GUI.DIR/IC_ROUND.CFG` | GUI icon corner rounding | Integer `0`-`16` |
| `GUI.DIR/NAME_GAP.CFG` | Gap between GUI icon and label | Integer `0`-`24` |
| `GUI.DIR/WALL.DIR/VARIANT.CFG` | GUI wallpaper mode | `0` = pattern, `1` = `.PCX` image |
| `GUI.DIR/WALL.DIR/PATERN.CFG` | GUI wallpaper pattern | Pattern index / 8-byte pattern |
| `GUI.DIR/WALL.DIR/IMAGE.CFG` | GUI `.PCX` wallpaper filename | File in `PLE.DIR/GUI.DIR/IMAGES.DIR` |

---

## PROMPT.CFG

`PROMPT.CFG` configures the shell prompt.

Default fallback prompt:

```text
[$username@PRos] >
```

### Supported placeholders

- `$username` - value from `USER.CFG`
- `%XX` - raw byte from a two-digit hex code, e.g. `%0A` (line feed) or `%20` (space).
  An invalid hex sequence is emitted as a literal `%`.

### How to edit

1. Open/create `PROMPT.CFG` in `CONF.DIR`
2. Write plain text template (no null byte)
3. Keep length <= 63 characters (the kernel truncates longer prompts)
4. Reboot the OS

---

## SYSTEM.CFG

Controls startup logo, sound, and reported MS-DOS version.

### Keys

- `LOGO=<path>`
  Path to BMP logo, e.g. `LOGO=BMP/LOGO.BMP`, or `FALSE` to disable. Default: `BMP/LOGO.BMP`

- `LOGO_STRETCH=TRUE|FALSE`
  Stretch logo to full screen. Default: `FALSE`

- `START_SOUND=TRUE|FALSE`
  Enable/disable startup melody. Default: `TRUE`

- `DOS_VERSION=3.30|5.00|6.00|6.22`
  MS-DOS version reported to `.COM` and `.EXE` programs by the compatibility layer. Default: `3.30`. Can also be changed with `DOSVER` or `SETTINGS.BIN`.

Boolean values are matched on the first character only and are case-insensitive:
`T`/`t` means true, anything else means false. Lines beginning with `#` are treated as
comments and skipped.

Example:

```text
LOGO=BMP/LOGO.BMP
LOGO_STRETCH=FALSE
START_SOUND=TRUE
DOS_VERSION=3.30
```

---

## USER.CFG

Stores the username used in prompt and user-facing UI.

- Plain text

---

## PASSWORD.CFG

Stores XOR-encrypted password data.  
Encryption key is defined in `src/kernel/features/encrypt.asm`.

Set password by:

1. Running `SETUP.BIN` on first boot (recommended), or
2. Writing encrypted content manually (advanced)

---

## FIRST_B.CFG

Controls first-boot setup behavior.

- `1` -> run setup flow (`SETUP.BIN`)
- `0` -> normal boot

---

## XMS.CFG

Controls the XMS extended memory driver (`PLE.DIR/XMS.PLE`).

- `ON` -> the kernel runs `XMS.PLE LOAD` at boot and the driver stays resident
- `OFF` or a missing file -> the driver is not loaded

`XMS.PLE ON` and `XMS.PLE OFF` write this file themselves.

---

## THEME.CFG

Defines terminal palette.

- Exactly 16 lines, one per palette index
- Each line has the form `index, r, g, b`
  - `index` - palette slot `0`-`15`
  - `r`, `g`, `b` - decimal color components, `0`-`255`
  - Separators are commas; surrounding spaces/tabs are allowed

Example line:

```text
0, 0, 0, 0
1, 0, 0, 170
```

---

## TIMEZONE.CFG

Defines timezone offset

Write a signed integer (hours from UTC) to the file to change your time zone. For example
`5` for UTC+5 or `-3` for UTC-3.

---

## FONT.CFG

Stores the filename of the active console font.

- Plain text, first line only
- Max 15 characters (longer names are trimmed)
- The font is loaded from `FONTS.DIR/<name>`
- If the file is missing or empty, the kernel falls back to `FONTS.DIR/DEFAULT.FNT`
- A font file must be exactly 4096 bytes (256 CP866 glyphs x 8x16 pixels)

---

## ENV.CFG

Stores `KEY=VALUE` environment variables passed to MS-DOS `.COM` and `.EXE` programs (loaded at boot). Lines beginning with `#` are comments.

Example:

```text
COMSPEC=A:\COMMAND.COM
PATH=A:\
TEMP=C:\
TMP=C:\
BLASTER=A220 I5 D1 H5 P330 T6
```

---

## GUI Configuration (`CONF.DIR/GUI.DIR/`)

GUI settings are managed by `SETTINGS.PLE` (or the sparkle menu in `GUI.PLE` itself):

- `IC_ROUND.CFG` - icon corner rounding (`0`-`16`)
- `NAME_GAP.CFG` - vertical spacing between desktop icons and labels (`0`-`24`)
- `WALL.DIR/VARIANT.CFG` - `0` for pattern wallpaper, `1` for `.PCX` image wallpaper
- `WALL.DIR/PATERN.CFG` - selected pattern wallpaper
- `WALL.DIR/IMAGE.CFG` - `.PCX` wallpaper filename from `PLE.DIR/GUI.DIR/IMAGES.DIR` (e.g. `FIELD.PCX`, `MOON.PCX`)
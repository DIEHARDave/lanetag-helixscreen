# LaneTag for HelixScreen

A [HelixScreen](https://github.com/prestonbrown/helixscreen) plugin that makes the printer's touch screen the screen of your LaneTag reader.

It works with either of these:

- **[LaneTag for Klipper](https://github.com/DIEHARDave/lanetag-klipper)** on the same printer. The plugin shows its reader and runs its `NFC_*` commands.
- **A [LaneTag Station Wi-Fi](https://github.com/DIEHARDave/LaneTag)** on your network, when LaneTag for Klipper is not installed. The screen becomes the station's remote screen.

> **Status: experimental.** Tried on a FLSUN T1 and a Flashforge AD5X (Zmod, 4-slot IFS) with LaneTag for Klipper. Testers welcome.

## What you get

- **A lane picker.** When a scanned tag waits for a slot, the screen shows the tag and one card per slot or lane: its color, its material, and whether it is empty. Tap a card to send the spool there. **Add to Spoolman**, **Read again** and **Cancel** are below; the back arrow also cancels.
  - With LaneTag for Klipper 0.8 or newer, the picker replaces LaneTag for Klipper's own slot prompt, so Mainsail and Fluidd do not pop it up. Turn off **Lane picker on this screen** in the plugin settings to keep the web prompt. If HelixScreen stops, the web prompt comes back within 5 minutes.
  - With a Station Wi-Fi, it lists the target printer's slots.
- **A home tile.** It shows the last tag scanned: a color swatch, the filament, and whether the reader is OK. Tap it to open the LaneTag page.
- **The LaneTag page:**
  - where tags come from and the reader state
  - the last tag: name, material, color, Spoolman spool, UID and status
  - **Read again**, **Cancel**, and **Pick a slot** (opens the lane picker for the last tag)
  - with LaneTag for Klipper: **Add to Spoolman** for a tag that has no spool yet, **QR label** (read a spool label with the printer camera), and **Pause / Resume**
  - with a Station Wi-Fi: **Send again**, and the scale (weight, **Zero**, **Send weight**)
- **"Send last tag here"** in the long-press menu of a filament slot. It appears once a tag has been scanned.
- **"Read the tag again"** on the tile's gear menu in home edit mode.

The swatch uses the nearest of 25 fixed colors, because HelixScreen plugins cannot draw any color. The page also shows the exact hex value.

## Requirements

- HelixScreen 1.1.0 or newer
- LaneTag for Klipper 0.5.0 or newer, or a LaneTag Station Wi-Fi on the same network

## Install

1. Copy the `lanetag` folder to `printer_data/config/helixscreen/plugins/lanetag/` on the printer. The Mainsail or Fluidd file manager works. No restart is needed: the screen picks the folder up and shows a notice.
2. On the screen, open **Settings > Plugins > LaneTag** and turn it on. The screen asks you to allow:
   - **Send any G-code command:** to run LaneTag for Klipper's `NFC_*` commands.
   - **Connect to servers on your network:** to reach a Station Wi-Fi.
3. Add the tile: edit the home screen and pick **LaneTag** under **Plugins**.

### Using a Station Wi-Fi

In **Settings > Plugins > LaneTag**:

- **Station Wi-Fi address:** the station's IP address or name, for example `10.0.1.197`.
- **Station web password:** only needed if you set one on the station's web page.
- **Station printer:** which of the station's printers the page sends to. `0` means the station's active printer.
- **Source:** `Auto` uses LaneTag for Klipper when it is installed, and the station otherwise. Pick `Station Wi-Fi` to always use the station.

## How it works

| | LaneTag for Klipper | Station Wi-Fi |
|---|---|---|
| Status | Klipper objects `lane_tags ff_nfc` and `ff_nfc` / `flsun_nfc`, live by subscription | `GET /api/status`, polled (every 2 s by default) |
| Read again | `NFC_RESCAN` | `POST /api/rescan` |
| Lane picker | Holds `NFC_SCREEN CLIENT=helixscreen LEASE=300` (renewed every 4 minutes) and draws `ff_nfc.choices`; a card runs `NFC_ASSIGN SLOT=` | `GET /api/slots`; a card runs `POST /api/assign` |
| Pick a slot | `NFC_PROMPT` (the tag waits again, the picker opens) | the lane picker |
| Slot menu item | `NFC_ASSIGN SLOT=` or `LANE=`, after `NFC_PROMPT` when nothing waits | `POST /api/assign` |
| Cancel | `NFC_CANCEL` | `POST /api/cancel` |

## Development

- `python tools/make_assets.py` rebuilds the icons, `ui/lanetag__swatch.xml`, `ui/lanetag__picker.xml` and `palette.lua`. It needs Pillow.
- `lua tests/harness.lua lanetag` runs the plugin against a fake HelixScreen API and checks both modes. It needs Lua 5.4.
- To try it in a desktop build of HelixScreen, run `HELIX_PLUGIN_DIR=<this repo> ./build/bin/helix-screen --moonraker ws://<printer>:7125 -vv`.
  HelixScreen's [plugin guide](https://github.com/prestonbrown/helixscreen/blob/main/docs/devel/PLUGIN_DEVELOPMENT.md) has the details.

## License

GPL-3.0

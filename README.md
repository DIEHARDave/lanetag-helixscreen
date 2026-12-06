<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/logo/lanetag-helixscreen-logo-dark.svg">
  <img alt="LaneTag for HelixScreen" src="docs/logo/lanetag-helixscreen-logo.svg" width="520">
</picture>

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
- **In the menu of a filament slot** (tap the spool in the filament screen), under LaneTag:
  - **Send last tag here.** It appears once a tag has been scanned.
  - **Scan a spool for this slot** (empty slots). The screen waits up to 60 seconds; the next tag you scan goes straight to this slot, without the lane picker.
  - **Write tag.** Writes the slot's spool to a blank or OpenSpool/OpenPrintTag tag: hold the tag to the reader. With a Spoolman spool it writes that spool; without one, the slot's material, color and brand. Bambu, Creality and other vendor tags, and locked tags, are refused, and the screen waits for another tag.
    - NTAG tags always get OpenSpool. **Tag format to write** in the settings picks OpenPrintTag for ISO 15693 tags (ICODE SLIX2), which needs a reader that reads them (PN5180, ACR1552U; not the PN532 or ACR122U).
    - A Station Wi-Fi writes only Spoolman spools.
  - **Weigh on scale** (slots with a Spoolman spool, and a Station Wi-Fi with a scale). An empty slot offers it for the spool this screen last sent there, so you can weigh a spool before loading it; **Scan a spool for this slot** also offers it once the scan is assigned. Put the whole spool on the station's scale; once the weight settles, **Save to Spoolman** stores it as the spool's measured weight. **Zero** tares the scale.
- **Pressure advance** card on the LaneTag page (Snapmaker U1 and Creator 5 with LaneTag for Klipper's `NFC_PA_CALIBRATE`): **Measure missing** measures every head whose spool has no stored value, **Measure all again** every head with a Spoolman spool, **Head 1** to **Head 4** that head again. After you confirm, the printer measures at the purge position, nothing on the bed, and saves each value in Spoolman. The card shows how far it is; the buttons hide while it runs. (Not in the slot menu: HelixScreen allows a plugin four slot menu items.)
- **"Read the tag again"** on the tile's gear menu in home edit mode.
- **Slot spools kept across a reboot (Z-Mod, Creator 5).** With **Keep Spool Info on Eject** off, HelixScreen drops a slot's spool the moment the slot reads empty. The Creator 5's IFS reads its slots empty for a few seconds after Klipper starts, so after a reboot only the loaded slot kept its Spoolman spool. Z-Mod keeps each slot's spool (`afc_spool_lane<n>`) until the slot stays empty for 30 seconds or takes other filament. Every 15 seconds the plugin gives a slot that holds filament its Z-Mod spool back when HelixScreen's record has none. HelixScreen then fills in the rest from Spoolman. **Give a slot back its Z-Mod spool** in the plugin settings turns it off. This is a stopgap until HelixScreen waits out such a blink itself.

The swatch uses the nearest of 25 fixed colors, because HelixScreen plugins cannot draw any color. The page also shows the exact hex value.

## Screenshots

| | |
|---|---|
| ![Home screen with the LaneTag tile](docs/screenshots/home-tile.png) | ![The LaneTag page](docs/screenshots/lanetag-page.png) |
| The LaneTag tile on the home screen: the last spool scanned | The LaneTag page (here with a Station Wi-Fi and its scale) |
| ![HelixScreen's filament panel](docs/screenshots/filament-panel.png) | ![A slot's menu with the LaneTag column](docs/screenshots/slot-menu.png) |
| Tap a spool in HelixScreen's filament panel... | ...and its menu has a LaneTag column |
| ![Snapmaker U1 home screen with the LaneTag tile](docs/screenshots/u1-home.png) | |
| On a Snapmaker U1: the tile shows the spool its toolhead reader just read | |

## Requirements

- HelixScreen 1.1.0 or newer
- LaneTag for Klipper 0.5.0 or newer, or a LaneTag Station Wi-Fi on the same network
- Writing tags: LaneTag for Klipper 0.8.0 or newer, or a Station Wi-Fi with tag writing (0.5.0)

## Install

Pick the way that fits your printer. Installing from the screen is the simplest.

### From the screen (Printer Plugins): recommended

This is the preferred way on every printer. It needs no Software Updates (update manager) entry, no git clone and no SSH.

1. Install [Printer Plugins for HelixScreen](https://github.com/DIEHARDave/helix-plugin-manager) (v0.3.0 or newer).
2. Open it, go to the **HelixScreen** tab and tap **LaneTag** (**Install**). It downloads the latest release from GitHub into `config/helixscreen/plugins/lanetag`.
3. Turn LaneTag on (below).

Updates show in the same tab, and Printer Plugins checks for them on a schedule (it can also install them by itself, never during a print).

Needs HelixScreen 1.2 or newer: HelixScreen 1.1.2 crashes on a plugin's request to GitHub, so Printer Plugins doesn't offer the install there. On 1.1, use one of the ways below.

Already installed one of the ways below? Remove it first (Zmod: `DISABLE_PLUGIN NAME=lanetag-helixscreen`, then delete its `[update_manager lanetag-helixscreen]` section and the clone; Kiln OS: `REMOVE_PLUGIN NAME=lanetag-helixscreen`; Snapmaker U1: `uninstall.sh` as root). Your LaneTag settings are kept.

### Other ways

The next three keep the plugin up to date from Mainsail or Fluidd (**Software Updates**, release versions only). They link `helixscreen/plugins/lanetag` to a git clone; the clone stays outside the plugins folder.

### Zmod (Flashforge AD5X, Creator 5)

1. Add this to `mod_data/user.moonraker.conf`:

   ```ini
   [update_manager lanetag-helixscreen]
   type: git_repo
   channel: stable
   path: /root/printer_data/config/mod_data/plugins/lanetag-helixscreen
   origin: https://github.com/DIEHARDave/lanetag-helixscreen.git
   is_system_service: False
   primary_branch: main
   ```

2. In the console: `ENABLE_PLUGIN name=lanetag-helixscreen`

`DISABLE_PLUGIN name=lanetag-helixscreen` removes the link again.

### Any other Klipper printer (FLSUN T1 included)

Over SSH, as the user Moonraker runs as (not root):

```sh
cd ~
git clone https://github.com/DIEHARDave/lanetag-helixscreen.git
~/lanetag-helixscreen/install.sh
```

The script links the plugin, adds the update manager entry (`lanetag-helixscreen.conf`, included from `moonraker.conf`) and restarts Moonraker. If your config is not in `~/printer_data/config`, set `PRINTER_DATA` first. `~/lanetag-helixscreen/uninstall.sh` takes it out again.

### Kiln OS (Flashforge AD5X)

1. Over SSH, clone it into Kiln's plugins folder as user `klipper`:

   ```sh
   cd /data/ad5x/plugins
   su -s /bin/sh klipper -c "git clone https://github.com/DIEHARDave/lanetag-helixscreen.git"
   ```

2. In the console: `ENABLE_PLUGIN NAME=lanetag-helixscreen ROOT=1`

`ROOT=1` lets the plugin's root script make the link in `config/helixscreen/plugins`. Updates come from Mainsail or Fluidd. `DISABLE_PLUGIN NAME=lanetag-helixscreen` removes the link again.

### Snapmaker U1 (paxx12's Extended Firmware)

The U1 has no git and its Moonraker has no update manager, so `snapmaker_u1/update.sh` installs and updates the plugin from GitHub. Over SSH, as root:

```sh
curl -fsSL https://raw.githubusercontent.com/DIEHARDave/lanetag-helixscreen/main/snapmaker_u1/update.sh | bash
```

It downloads the latest release to `/home/lava/printer_data/lanetag-helixscreen`, links `config/helixscreen/plugins/lanetag` to it and tells the screen to copy the files. A copy uploaded by hand is moved to `config/helixscreen/lanetag-plugin-backup-<date>`. To update later:

```sh
bash /home/lava/printer_data/lanetag-helixscreen/snapmaker_u1/update.sh
```

It does nothing when the latest release is already installed (`FORCE=1` installs it again). `bash .../snapmaker_u1/update.sh main` takes the newest commit on `main` instead of a release. It refuses to run while a print is running or paused. `uninstall.sh` (as root) removes the link.

The U1 reads a spool with the reader in its toolhead as it loads, so **Write tag** and **Scan a spool for this slot** are not offered there.

### By hand (any printer)


Download `lanetag-helixscreen-vX.Y.Z.zip` from the [latest release](https://github.com/DIEHARDave/lanetag-helixscreen/releases/latest), unzip it, and upload the `lanetag` folder to `printer_data/config/helixscreen/plugins/` with the Mainsail or Fluidd file manager. Updates are by hand too.

### Then, on the screen

The screen picks the plugin up by itself (no restart) and shows a notice.

1. Open **Settings > Plugins > LaneTag** and turn it on. The screen asks you to allow:
   - **Send any G-code command:** to run LaneTag for Klipper's `NFC_*` commands.
   - **Connect to servers on your network:** to reach a Station Wi-Fi.
   - **Change printer settings through Moonraker:** to save a weighed spool's weight in Spoolman.
2. Add the tile: edit the home screen and pick **LaneTag** under **Plugins**.

### Updates

Installed from the screen (Printer Plugins): update it in Printer Plugins' **HelixScreen** tab; the screen loads the new version by itself. Installed as a git clone: update from Mainsail or Fluidd (**lanetag-helixscreen** in the update list). The screen copies a plugin's files only when it connects to Moonraker, or when a file changes under `config/helixscreen/plugins/`. An update changes files in the clone, outside that folder, so the screen does not notice it.

To load the new version, do one of these:

- Restart the screen (or the printer).
- Restart Moonraker. The screen reconnects and copies the files again.

The copy can take a minute. The screen shows a notice when the new version is loaded.

An update that asks for a new permission turns the plugin off until you allow it in **Settings > Plugins**; on some HelixScreen versions it starts only after the screen restarts.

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
| Lane picker | Holds the screen lease (300 s, renewed every 4 minutes) through `printer.ff_nfc.screen`, which leaves nothing in the Mainsail or Fluidd console; with LaneTag for Klipper 0.8.0 through `NFC_SCREEN CLIENT=helixscreen LEASE=300` and draws `ff_nfc.choices`; a card runs `NFC_ASSIGN SLOT=` | `GET /api/slots`; a card runs `POST /api/assign` |
| Pick a slot | `NFC_PROMPT` (the tag waits again, the picker opens) | the lane picker |
| Slot menu item | `NFC_ASSIGN SLOT=` or `LANE=`, after `NFC_PROMPT` when nothing waits | `POST /api/assign` |
| Cancel | `NFC_CANCEL` | `POST /api/cancel` |
| Write tag | `NFC_WRITE SPOOL=` (or `MATERIAL= COLOR= BRAND=`) `FORMAT=`, status `ff_nfc.write`; Cancel runs `NFC_WRITE_CANCEL` | `POST /api/write {spool, format}`, status `write`; Cancel posts `{cancel: true}` |
| Scan for this slot | the next scan runs `NFC_ASSIGN` for the slot | the next scan runs `POST /api/assign` |
| Measure pressure advance | `NFC_PA_CALIBRATE HEAD=<n>\|ALL MISSING=0\|1 BACKGROUND=1`, progress from status `ff_nfc.pressure_advance.calibration` | not offered |
| Slot spool restore (Z-Mod) | every 15 s: Klipper `zmod_color.slots[].hasFilament` and `save_variables` `afc_spool_lane<n>`; a Moonraker `lane_data` record without `spool_id` gets it (`server.database.post_item`) | not offered |
| Weigh on scale | the station's scale (`GET /api/status`, `POST /api/scale {tare}`), then Moonraker `server.spoolman.proxy` `PUT /v1/spool/<id>/measure` | the same |

## Development

- `python tools/make_assets.py` rebuilds the icons, `ui/lanetag__swatch.xml`, `ui/lanetag__picker.xml` and `palette.lua`. It needs Pillow.
- `lua tests/harness.lua lanetag` runs the plugin against a fake HelixScreen API and checks both modes. It needs Lua 5.4.
- To try it in a desktop build of HelixScreen, run `HELIX_PLUGIN_DIR=<this repo> ./build/bin/helix-screen --moonraker ws://<printer>:7125 -vv`.
  HelixScreen's [plugin guide](https://github.com/prestonbrown/helixscreen/blob/main/docs/devel/PLUGIN_DEVELOPMENT.md) has the details.
- `python docs/logo/make_logo.py ../LaneTag/docs/logo ../fonts/Poppins-Bold.ttf docs/logo [path to chrome]` rebuilds the logos from LaneTag's (with Chrome, also the PNG previews). It needs fontTools and Pillow.

## License

GPL-3.0. The HelixScreen icon in the logo belongs to the HelixScreen project; see [docs/logo/third-party](docs/logo/third-party/README.md).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/logo/lanetag-helixscreen-logo-dark.svg">
  <img alt="LaneTag for HelixScreen" src="docs/logo/lanetag-helixscreen-logo.svg" width="520">
</picture>

# LaneTag for HelixScreen

> **Parts:** the printers, boards, readers and other gear that go with this project are listed at [projects.die-hard.net/gear](https://projects.die-hard.net/gear) (Amazon affiliate links).

> **Part of the LaneTag family:** see how the readers, plugins, hub and OrcaSlicer plugin work together at [projects.die-hard.net/lanetag](https://projects.die-hard.net/lanetag).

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
  - with LaneTag for Klipper: **Add to Spoolman** for a tag that has no spool yet, **QR label** (read a spool label with the printer camera), **Reader port** (pick the USB port of a reader on a USB-serial chip, such as a PN532 on a CH340, once; LaneTag for Klipper 0.15 or later), and **Pause / Resume**
  - with a Station Wi-Fi: **Send again**, and the scale (weight, **Zero**, **Send weight**)
  - with a LaneTag Bridge with a scale (LaneTag for Klipper 0.15 or newer): the weight, **Zero**, and **Weigh...**, which opens the scale screen for the spool to weigh (the last scanned, or one picked by lane on LaneTag for Klipper's scale page):
    - **Empty spool**: the weight on the scale is the empty spool's weight, saved on the spool in Spoolman, and on its filament when that has none.
    - **Full spool**: a new full spool; the weight less the empty spool is its starting filament weight, none used yet (and the filament's weight when that has none). Needs the empty spool weight first.
    - **Save weight now**: the spool as it is now; Spoolman works out what is left.
    - While the screen is open, LaneTag for Klipper sends no weight on its own. Calibrating a load cell and setting up the bridge's scale are on LaneTag for Klipper's scale page (`http://<printer>/server/lanetag/scale`).
- **In the menu of a filament slot** (tap the spool in the filament screen), under LaneTag:
  - **Send last tag here.** It appears once a tag has been scanned.
  - **Scan a spool for this slot** (empty slots). The screen waits up to 60 seconds; the next tag you scan goes straight to this slot, without the lane picker.
  - **Write tag.** Writes the slot's spool to a blank or OpenSpool/OpenPrintTag tag: hold the tag to the reader. With a Spoolman spool it writes that spool; without one, the slot's material, color and brand. Bambu, Creality and other vendor tags, and locked tags, are refused, and the screen waits for another tag. A refused NTAG that holds another vendor's data (Elegoo, Anycubic, ...) gets an **Overwrite** button: it writes over that data, which is lost. It needs LaneTag for Klipper or LaneTag Station Wi-Fi with force support; MIFARE Classic tags (Bambu, Creality) are never written.
    - NTAG tags always get OpenSpool. **Tag format to write** in the settings picks OpenPrintTag for ISO 15693 tags (ICODE SLIX2), which needs a reader that reads them (PN5180, ACR1552U; not the PN532 or ACR122U).
    - A Station Wi-Fi writes only Spoolman spools.
  - **Weigh on scale** (slots with a Spoolman spool, and a Station Wi-Fi with a scale or a LaneTag Bridge with one). An empty slot offers it for the spool this screen last sent there, so you can weigh a spool before loading it; **Scan a spool for this slot** also offers it once the scan is assigned. Put the whole spool on the scale; once the weight settles, **Save to Spoolman** stores it as the spool's measured weight. **Zero** tares the scale.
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
| ![The LaneTag page with a LaneTag Bridge's scale](docs/screenshots/scale-card.png) | ![The scale screen](docs/screenshots/scale-screen.png) |
| With a LaneTag Bridge's scale: the weight, **Zero** and **Weigh...** | **Weigh...** opens the scale screen: the spool's empty, full and left weights in Spoolman |
| ![A full spool saved from the scale screen](docs/screenshots/scale-saved.png) | ![A slot's menu with Weigh on scale](docs/screenshots/slot-menu-weigh.png) |
| **Full spool** saved: the toast says what went to Spoolman | **Weigh on scale** in a lane's menu weighs that lane's spool |
| ![LaneTag-Helix settings](docs/screenshots/settings-1.png) | ![More LaneTag-Helix settings](docs/screenshots/settings-2.png) |
| Settings > Plugins > LaneTag-Helix: source, Station Wi-Fi address... | ...notices, the lane picker, tag format to write |

## Requirements

- HelixScreen 1.1.0 or newer
- LaneTag for Klipper 0.5.0 or newer, or a LaneTag Station Wi-Fi on the same network
- Writing tags: LaneTag for Klipper 0.8.0 or newer, or a Station Wi-Fi with tag writing (0.5.0)

## Install

LaneTag is a HelixScreen plugin, so Helix Plugins Manager installs and updates it, on every printer. It needs no Zmod plugin, no Software Updates (update manager) entry, no git clone and no SSH.

### From the screen (Helix Plugins Manager)

1. Install [Helix Plugins Manager](https://github.com/DIEHARDave/helix-plugin-manager).
2. Open it, go to the **Get Plugins** tab and tap **LaneTag**, then **Install**. It downloads the latest release from GitHub into `config/helixscreen/plugins/lanetag`. Installing **LaneTag for Klipper** there offers LaneTag with it.
3. Turn LaneTag on (below).

Needs HelixScreen 1.2 or newer: HelixScreen 1.1.2 crashes on a plugin's request to GitHub, so Helix Plugins Manager doesn't offer the install there. On 1.1, install it by hand.

The U1 reads a spool with the reader in its toolhead as it loads. There **Scan a spool for this slot** reads that toolhead's reader again, and **Write tag** writes the tag of the spool on that toolhead (LaneTag for Klipper 0.15 or later; turn the spool so its tag faces the reader if it does not answer).

### By hand (any printer)

Without Helix Plugins Manager, nothing checks for updates: install again to update.

**With the script**, over SSH on the printer (as root on Zmod, Kiln OS and the Snapmaker U1; elsewhere as the user Moonraker runs as):

```sh
curl -fsSL https://raw.githubusercontent.com/DIEHARDave/lanetag-helixscreen/main/manual-install.sh | sh
```

On Zmod, which has no `curl` outside its own root, use `wget -qO- ` in place of `curl -fsSL `. On Kiln OS (no `curl`, and its `wget` has no HTTPS), download it with Python first: `python3 -c 'import urllib.request as u; u.urlretrieve("https://raw.githubusercontent.com/DIEHARDave/lanetag-helixscreen/main/manual-install.sh", "/tmp/mi.sh")' && sh /tmp/mi.sh`. It copies the latest release into `config/helixscreen/plugins/lanetag`; add `-s vX.Y.Z` after `sh` for a given release. The copy that was there is kept in `config/helixscreen/lanetag-plugin-previous`. It adds no update entry.

**Without SSH:** download `lanetag-helixscreen-vX.Y.Z.zip` from the [latest release](https://github.com/DIEHARDave/lanetag-helixscreen/releases/latest), unzip it, and upload the `lanetag` folder to `printer_data/config/helixscreen/plugins/` with the Mainsail or Fluidd file manager.

Install Helix Plugins Manager later and its HelixScreen tab finds this copy and updates it.

[LaneTag for Klipper](https://github.com/DIEHARDave/lanetag-klipper)'s installers run this script once too, when the printer has HelixScreen.

### Installed the old way?

Earlier versions also installed as a Zmod or Kiln plugin, a git clone, or with a Snapmaker U1 script. Those installers are gone: move to Helix Plugins Manager. Your LaneTag settings are kept.

1. Remove the old install:
   - Zmod: `DISABLE_PLUGIN NAME=lanetag-helixscreen`, then delete the `[update_manager lanetag-helixscreen]` section from `mod_data/user.moonraker.conf`, restart Moonraker, and delete `mod_data/plugins/lanetag-helixscreen`.
   - Kiln OS: `DISABLE_PLUGIN NAME=lanetag-helixscreen`, then delete `/data/ad5x/plugins/lanetag-helixscreen`.
   - Snapmaker U1: as root, `bash /home/lava/printer_data/lanetag-helixscreen/uninstall.sh`, then delete that folder.
   - Other Klipper printers: `~/lanetag-helixscreen/uninstall.sh`, then delete `~/lanetag-helixscreen`.
2. Install it from Helix Plugins Manager's Get Plugins tab (above).

### Then, on the screen

The screen picks the plugin up by itself (no restart) and shows a notice.

1. Open **Settings > Plugins > LaneTag-Helix** and turn it on. The screen asks you to allow:
   - **Send any G-code command:** to run LaneTag for Klipper's `NFC_*` commands.
   - **Connect to servers on your network:** to reach a Station Wi-Fi.
   - **Change printer settings through Moonraker:** to save a weighed spool's weight in Spoolman.
2. Add the tile: edit the home screen and pick **LaneTag** under **Plugins**.

### Updates

Helix Plugins Manager's **HelixScreen** tab shows new versions and installs them; it also checks on a schedule, and can install them by itself (never during a print). The screen loads the new version within a minute or two.

An update that asks for a new permission turns the plugin off until you allow it in **Settings > Plugins**; on some HelixScreen versions it starts only after the screen restarts.

### Using a Station Wi-Fi

In **Settings > Plugins > LaneTag-Helix**:

- **Station Wi-Fi address:** the station's IP address or name, for example `10.0.1.197`.
- **Station web password:** only needed if you set one on the station's web page.
- **Station printer:** which of the station's printers the page sends to. `0` means the station's active printer.
- **Source:** `Auto` uses LaneTag for Klipper when it is installed, and the station otherwise. Pick `Station Wi-Fi` to always use the station.

## How it works

| | LaneTag for Klipper | Station Wi-Fi |
|---|---|---|
| Status | Klipper objects `lane_tags lanetag_klipper` and `lanetag_klipper` (LaneTag for Klipper 0.12+; before: `lane_tags ff_nfc` and `ff_nfc` / `flsun_nfc`), live by subscription | `GET /api/status`, polled (every 2 s by default) |
| Read again | `NFC_RESCAN` | `POST /api/rescan` |
| Lane picker | Holds the screen lease (300 s, renewed every 4 minutes) through `printer.lanetag_klipper.screen` (`printer.ff_nfc.screen` before 0.12), which leaves nothing in the Mainsail or Fluidd console; with LaneTag for Klipper 0.8.0 through `NFC_SCREEN CLIENT=helixscreen LEASE=300` and draws the object's `choices`; a card runs `NFC_ASSIGN SLOT=` | `GET /api/slots`; a card runs `POST /api/assign` |
| Pick a slot | `NFC_PROMPT` (the tag waits again, the picker opens) | the lane picker |
| Slot menu item | `NFC_ASSIGN SLOT=` or `LANE=`, after `NFC_PROMPT` when nothing waits | `POST /api/assign` |
| Cancel | `NFC_CANCEL` | `POST /api/cancel` |
| Write tag | `NFC_WRITE SPOOL=` (or `MATERIAL= COLOR= BRAND=`) `FORMAT=`, status `lanetag_klipper.write`; Cancel runs `NFC_WRITE_CANCEL`; Overwrite adds `FORCE=1` | `POST /api/write {spool, format}`, status `write`; Cancel posts `{cancel: true}`; Overwrite adds `force: true` |
| Scan for this slot | the next scan runs `NFC_ASSIGN` for the slot | the next scan runs `POST /api/assign` |
| Measure pressure advance | `NFC_PA_CALIBRATE HEAD=<n>\|ALL MISSING=0\|1 BACKGROUND=1`, progress from status `lanetag_klipper.pressure_advance.calibration` | not offered |
| Slot spool restore (Z-Mod) | every 15 s: Klipper `zmod_color.slots[].hasFilament` and `save_variables` `afc_spool_lane<n>`; a Moonraker `lane_data` record without `spool_id` gets it (`server.database.post_item`) | not offered |
| Weigh on scale | a LaneTag Bridge's scale (`printer.lanetag_klipper.scale` with `hold`, `action: tare`), else the station's (`GET /api/status`, `POST /api/scale {tare}`); then Moonraker `server.spoolman.proxy` `PUT /v1/spool/<id>/measure` | the station's scale, then the same |
| Scale screen | `printer.lanetag_klipper.scale` every second with `hold: 15`; buttons send `action: tare / empty / full / current` and follow its `action` state | not offered |

### HelixScreen with LaneTag built in

HelixScreen 1.2 and later can drive LaneTag for Klipper itself, with LaneTag for
Klipper releases that report `"contract": "1.0"`. Then HelixScreen holds the
screen lease (as `helixscreen-native`), draws its own lane picker and adds its
own slot-menu items. The plugin sees this through `helix.printer.native("lanetag_klipper")`
and steps aside: it takes no lease, draws no picker, and hides "Send last tag
here", "Scan a spool for this slot" and "Write tag". The tile, the page, Station
Wi-Fi, the scale and the pressure advance card stay.

## Development

- `python tools/make_assets.py` rebuilds the icons, `ui/lanetag__swatch.xml`, `ui/lanetag__picker.xml` and `palette.lua`. It needs Pillow.
- `lua tests/harness.lua lanetag` runs the plugin against a fake HelixScreen API and checks both modes. It needs Lua 5.4.
- To try it in a desktop build of HelixScreen, run `HELIX_PLUGIN_DIR=<this repo> ./build/bin/helix-screen --moonraker ws://<printer>:7125 -vv`.
  HelixScreen's [plugin guide](https://github.com/prestonbrown/helixscreen/blob/main/docs/devel/PLUGIN_DEVELOPMENT.md) has the details.
- `python docs/logo/make_logo.py ../LaneTag/docs/logo ../fonts/Poppins-Bold.ttf docs/logo [path to chrome]` rebuilds the logos from LaneTag's (with Chrome, also the PNG previews). It needs fontTools and Pillow.

## License

GPL-3.0. The HelixScreen icon in the logo belongs to the HelixScreen project; see [docs/logo/third-party](docs/logo/third-party/README.md).

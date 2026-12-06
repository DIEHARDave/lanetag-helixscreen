#!/bin/sh
# LaneTag for HelixScreen: install from this clone.
#
# HelixScreen loads plugins from <Moonraker config>/helixscreen/plugins/<id>/.
# This links helixscreen/plugins/lanetag to the clone's lanetag/ folder, so
# updating the clone (Moonraker's update manager) updates the plugin. The
# clone itself stays outside the plugins folder: HelixScreen copies every
# file of a plugin folder, and Moonraker refuses to open .git folders.
#
#   Zmod (AD5X, Creator 5): ENABLE_PLUGIN name=lanetag-helixscreen runs this
#                           (after the [update_manager lanetag-helixscreen]
#                           entry in mod_data/user.moonraker.conf).
#   Snapmaker U1 (paxx12's Extended Firmware): as root,
#       snapmaker_u1/update.sh downloads the release and runs this. The U1
#       has no git and no update manager: run update.sh again to update.
#   Any other Klipper printer, FLSUN T1 included, as the user Moonraker runs as:
#       cd ~ && git clone https://github.com/DIEHARDave/lanetag-helixscreen.git
#       ~/lanetag-helixscreen/install.sh
#     Environment: PRINTER_DATA (default ~/printer_data).
#
# Running it again is safe. Then turn the plugin on in HelixScreen:
# Settings > Plugins > LaneTag.

set -eu

NAME=lanetag-helixscreen
ID=lanetag
REPO=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)

msg() { printf '%s: %s\n' "$NAME" "$*"; }
die() { printf '%s: ERROR: %s\n' "$NAME" "$*" >&2; exit 1; }

[ -f "$REPO/$ID/manifest.json" ] || die "no $ID/manifest.json next to this script"

if [ -n "${CONFIG_DIR:-}" ]; then
    PLATFORM=custom
elif [ -f /usr/local/bin/firmware-config.py ] && [ -d /home/lava/printer_data/config ]; then
    PLATFORM=paxx
    CONFIG_DIR=/home/lava/printer_data/config
elif [ -d /opt/config/mod_data ]; then
    PLATFORM=zmod
    CONFIG_DIR=/opt/config
elif [ -d /data/ad5x/plugins ]; then
    die "on Kiln OS, install it as a Kiln plugin: ENABLE_PLUGIN NAME=lanetag-helixscreen ROOT=1 (see README)"
else
    PLATFORM=klipper
    CONFIG_DIR="${PRINTER_DATA:-$HOME/printer_data}/config"
fi
[ -d "$CONFIG_DIR" ] || die "$CONFIG_DIR not found (set PRINTER_DATA or CONFIG_DIR)"
CONFIG_REAL=$(CDPATH= cd -- "$CONFIG_DIR" && pwd -P)

if [ "$PLATFORM" = klipper ] && [ "$(id -u)" -eq 0 ]; then
    die "run this as the user Moonraker runs as, not root: Moonraker has to update the clone"
fi

# The link: relative when the clone is inside the config folder (Zmod's
# mod_data/plugins), so it resolves the same inside and outside Zmod's
# chroot; absolute otherwise.
case "$PLATFORM:$REPO/" in
    # /opt/config and /usr/data/config are the same folder on Zmod
    zmod:*/mod_data/plugins/*) SOURCE="../../mod_data/plugins/$(basename "$REPO")/$ID" ;;
    *:"$CONFIG_REAL"/*) SOURCE="../../${REPO#"$CONFIG_REAL"/}/$ID" ;;
    *) SOURCE="$REPO/$ID" ;;
esac

PLUGINS="$CONFIG_REAL/helixscreen/plugins"
TARGET="$PLUGINS/$ID"
mkdir -p "$PLUGINS"
if [ -L "$TARGET" ]; then
    rm "$TARGET"
elif [ -e "$TARGET" ]; then
    # A copy installed by hand: kept next to the plugins folder, not in it
    # (HelixScreen would see a second plugin).
    BACKUP="$CONFIG_REAL/helixscreen/$ID-plugin-backup-$(date +%Y%m%d-%H%M%S)"
    mv "$TARGET" "$BACKUP"
    msg "moved the copy that was there to $BACKUP"
fi
ln -s "$SOURCE" "$TARGET"
[ -f "$TARGET/manifest.json" ] || die "the link $TARGET -> $SOURCE does not resolve"
msg "linked $TARGET -> $SOURCE"

if [ "$PLATFORM" = paxx ]; then
    # No git and no update manager on the U1: snapmaker_u1/update.sh updates.
    chown -h lava:lava "$TARGET" 2>/dev/null || true
    msg "installed. Update with: bash $REPO/snapmaker_u1/update.sh"
    msg "turn it on in HelixScreen: Settings > Plugins > LaneTag"
    exit 0
fi

if [ "$PLATFORM" = zmod ]; then
    # Updates come through the [update_manager lanetag-helixscreen] entry
    # ENABLE_PLUGIN needs in mod_data/user.moonraker.conf.
    msg "installed. Turn it on in HelixScreen: Settings > Plugins > LaneTag"
    exit 0
fi

MOONRAKER_CONF="$CONFIG_REAL/moonraker.conf"
if [ ! -f "$MOONRAKER_CONF" ]; then
    msg "no moonraker.conf in $CONFIG_REAL: updates from the web UI are not set up"
elif grep -q "^\[update_manager $NAME\]" "$MOONRAKER_CONF" \
        || { grep -q "^\[include $NAME\.conf\]" "$MOONRAKER_CONF" && [ -f "$CONFIG_REAL/$NAME.conf" ]; }; then
    msg "the update manager entry is already there"
else
    sed "s#@REPO@#$REPO#" "$REPO/moonraker/$NAME.conf" > "$CONFIG_REAL/$NAME.conf"
    if ! grep -q "^\[include $NAME\.conf\]" "$MOONRAKER_CONF"; then
        cp "$MOONRAKER_CONF" "$MOONRAKER_CONF.$NAME.bak"
        printf '\n[include %s.conf]\n' "$NAME" >> "$MOONRAKER_CONF"
    fi
    msg "added the update manager entry ($NAME.conf); restarting Moonraker"
    if command -v systemctl > /dev/null 2>&1 && systemctl cat moonraker.service > /dev/null 2>&1; then
        sudo systemctl restart moonraker || msg "restart Moonraker yourself to see updates in the web UI"
    else
        msg "restart Moonraker yourself to see updates in the web UI"
    fi
fi
msg "installed. Turn it on in HelixScreen: Settings > Plugins > LaneTag"

#!/bin/sh
# LaneTag for HelixScreen on Kiln OS, as root (ENABLE_PLUGIN ROOT=1, and
# root/update.sh): link config/helixscreen/plugins/lanetag to the plugin's
# lanetag folder. HelixScreen loads plugins from that folder through
# Moonraker. The link goes through config/plugins (Kiln's link to
# /data/ad5x/plugins), so it stays inside Moonraker's config root.
# Nothing from PLUGIN_DIR is run: it is only checked and linked to.

set -eu

CONFIG=/home/klipper/printer_data/config
ID=lanetag

msg() { echo "lanetag-helixscreen: $*"; }
die() { echo "lanetag-helixscreen: ERROR: $*" >&2; exit 1; }

case "${PLUGIN:-}" in
    "" | *[!A-Za-z0-9_-]*) die "unexpected plugin name '${PLUGIN:-}'" ;;
esac
[ -f "/data/ad5x/plugins/$PLUGIN/$ID/manifest.json" ] \
    || die "no $ID/manifest.json in /data/ad5x/plugins/$PLUGIN"
[ -L "$CONFIG/plugins" ] \
    || die "$CONFIG/plugins is not Kiln's link to /data/ad5x/plugins"

SOURCE="../../plugins/$PLUGIN/$ID"
PLUGINS="$CONFIG/helixscreen/plugins"
TARGET="$PLUGINS/$ID"

for d in "$CONFIG/helixscreen" "$PLUGINS"; do
    if [ ! -d "$d" ]; then
        mkdir "$d"
        chown klipper:klipper "$d"
    fi
done

if [ -L "$TARGET" ]; then
    rm "$TARGET"
elif [ -e "$TARGET" ]; then
    # A copy put there by hand: kept next to the plugins folder, not in it
    # (the screen would see a second plugin).
    BACKUP="$CONFIG/helixscreen/$ID-plugin-backup-$(date +%Y%m%d-%H%M%S)"
    mv "$TARGET" "$BACKUP"
    msg "moved the copy that was there to $BACKUP"
fi
ln -s "$SOURCE" "$TARGET"
chown -h klipper:klipper "$TARGET"
if [ ! -f "$TARGET/manifest.json" ]; then
    rm "$TARGET"
    die "the link $TARGET -> $SOURCE does not resolve"
fi
msg "linked $TARGET -> $SOURCE. Turn it on in HelixScreen: Settings > Plugins > LaneTag"

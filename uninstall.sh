#!/bin/sh
# LaneTag for HelixScreen: remove an install made the old way (Zmod plugin,
# git clone, Snapmaker U1 script), before installing it from Printer Plugins.
# Those installers are gone; this stays so the old installs can be removed.
# The clone, and the plugin's settings in HelixScreen, stay.
#   Zmod: DISABLE_PLUGIN name=lanetag-helixscreen runs this.
#   Snapmaker U1: as root, bash /home/lava/printer_data/lanetag-helixscreen/uninstall.sh
#   Elsewhere: ~/lanetag-helixscreen/uninstall.sh, then delete the clone.

set -eu

NAME=lanetag-helixscreen
ID=lanetag

msg() { printf '%s: %s\n' "$NAME" "$*"; }

if [ -n "${CONFIG_DIR:-}" ]; then
    :
elif [ -f /usr/local/bin/firmware-config.py ] && [ -d /home/lava/printer_data/config ]; then
    CONFIG_DIR=/home/lava/printer_data/config
elif [ -d /opt/config/mod_data ]; then
    CONFIG_DIR=/opt/config
else
    CONFIG_DIR="${PRINTER_DATA:-$HOME/printer_data}/config"
fi

TARGET="$CONFIG_DIR/helixscreen/plugins/$ID"
if [ -L "$TARGET" ]; then
    rm "$TARGET"
    msg "removed $TARGET"
elif [ -e "$TARGET" ]; then
    msg "$TARGET is not install.sh's link; left alone"
fi

MOONRAKER_CONF="$CONFIG_DIR/moonraker.conf"
if [ -f "$MOONRAKER_CONF" ] && grep -q "^\[include $NAME\.conf\]" "$MOONRAKER_CONF"; then
    cp "$MOONRAKER_CONF" "$MOONRAKER_CONF.$NAME.bak"
    sed -i "/^\[include $NAME\.conf\]$/d" "$MOONRAKER_CONF"
    rm -f "$CONFIG_DIR/$NAME.conf"
    msg "removed the update manager entry; restart Moonraker"
fi

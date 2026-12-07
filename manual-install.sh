#!/bin/sh
# LaneTag for HelixScreen: install it by hand, without Printer Plugins.
#
# Puts a copy of the plugin in <Moonraker config>/helixscreen/plugins/lanetag.
# It adds no update entry and checks for nothing: run it again to update.
# (Printer Plugins, if you install it later, finds this copy and updates it.)
#
# On the printer, over SSH (as root on Zmod, Kiln OS and the Snapmaker U1;
# elsewhere as the user Moonraker runs as):
#   curl -fsSL https://raw.githubusercontent.com/DIEHARDave/lanetag-helixscreen/main/manual-install.sh | sh
#   curl -fsSL .../manual-install.sh | sh -s v0.3.0       (a given release)
# On Zmod (no curl outside its own root):
#   wget -qO- https://raw.githubusercontent.com/DIEHARDave/lanetag-helixscreen/main/manual-install.sh | sh
# On Kiln OS (no curl; its wget has no HTTPS), download it with python3 first.
# From a clone or an unzipped release, it copies the lanetag folder next to it:
#   sh manual-install.sh
#
# Environment: CONFIG_DIR (the Moonraker config folder), PRINTER_DATA
# (default ~/printer_data). Your LaneTag settings are kept (HelixScreen keeps
# them). Then turn it on in HelixScreen: Settings > Plugins > LaneTag.

set -eu

NAME=lanetag-helixscreen
ID=lanetag
REPO=DIEHARDave/lanetag-helixscreen
TAG=${1:-}

msg() { printf '%s: %s\n' "$NAME" "$*"; }
die() { printf '%s: ERROR: %s\n' "$NAME" "$*" >&2; exit 1; }

if [ -n "${CONFIG_DIR:-}" ]; then
    :
elif [ -f /usr/local/bin/firmware-config.py ] && [ -d /home/lava/printer_data/config ]; then
    CONFIG_DIR=/home/lava/printer_data/config          # Snapmaker U1
elif [ -d /opt/config/mod_data ]; then
    CONFIG_DIR=/opt/config                              # Zmod
elif [ -d /data/ad5x/plugins ] && [ -d /home/klipper/printer_data/config ]; then
    CONFIG_DIR=/home/klipper/printer_data/config        # Kiln OS
else
    CONFIG_DIR="${PRINTER_DATA:-$HOME/printer_data}/config"
fi
[ -d "$CONFIG_DIR" ] || die "$CONFIG_DIR not found (set PRINTER_DATA or CONFIG_DIR)"

PLUGINS="$CONFIG_DIR/helixscreen/plugins"
TARGET="$PLUGINS/$ID"
if [ -L "$TARGET" ]; then
    die "$TARGET is a link left by an old install (Zmod/Kiln plugin, git clone or U1 script): remove that first, see the README, \"Installed the old way?\""
fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/$NAME.XXXXXX")
trap 'rm -rf "$WORK"' EXIT INT TERM

ZMOD_ROOT=/usr/data/.mod/.zmod
# Each way to download, in turn, until one works: some printers have one
# that can't do HTTPS to GitHub (the Creator 5's system curl has no CA
# certificates, Zmod's busybox wget fails, Kiln OS's wget has no HTTPS).
fetch() {   # fetch URL FILE
    if command -v curl > /dev/null 2>&1 && curl -fsSL -o "$2" "$1" 2> /dev/null; then
        return 0
    fi
    # Zmod: the curl in Zmod's own root can.
    if [ -x "$ZMOD_ROOT/usr/bin/curl" ] && chroot "$ZMOD_ROOT" curl -fsSL "$1" > "$2" 2> /dev/null; then
        return 0
    fi
    if command -v python3 > /dev/null 2>&1 && python3 -c 'import sys, urllib.request; sys.stdout.buffer.write(urllib.request.urlopen(sys.argv[1], timeout=60).read())' "$1" > "$2" 2> /dev/null; then
        return 0
    fi
    if command -v wget > /dev/null 2>&1 && wget -q -O "$2" "$1" 2> /dev/null; then
        return 0
    fi
    return 1
}

HERE=""
case "$0" in
    */*) HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P) ;;
    *.sh) HERE=$(pwd -P) ;;
esac

if [ -z "$TAG" ] && [ -n "$HERE" ] && [ -f "$HERE/$ID/manifest.json" ]; then
    SRC="$HERE/$ID"
    msg "copying $SRC"
else
    if [ -z "$TAG" ]; then
        fetch "https://api.github.com/repos/$REPO/releases/latest" "$WORK/latest.json" \
            || die "can't reach GitHub"
        TAG=$(sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' "$WORK/latest.json" | head -n 1)
        [ -n "$TAG" ] || die "no release found"
    fi
    ZIP="$NAME-$TAG.zip"
    msg "downloading $TAG"
    fetch "https://github.com/$REPO/releases/download/$TAG/$ZIP" "$WORK/$ZIP" \
        || die "can't download $ZIP"
    mkdir "$WORK/x"
    if command -v unzip > /dev/null 2>&1; then
        unzip -q "$WORK/$ZIP" -d "$WORK/x"
    elif command -v python3 > /dev/null 2>&1; then
        python3 -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$WORK/$ZIP" "$WORK/x"
    else
        die "needs unzip or python3"
    fi
    SRC="$WORK/x/$ID"
fi
[ -f "$SRC/manifest.json" ] || die "no $ID/manifest.json in $SRC"

# Copy beside the plugins folder, then swap, so HelixScreen never sees half
# a plugin. The copy that was there is kept, outside the plugins folder
# (HelixScreen would load a second plugin from inside it).
# The owner for what this writes, when run as root: that of HelixScreen's
# folder (lava on the U1, klipper on Kiln OS, root on Zmod), else of the
# config folder. Only folders made here get it, besides the plugin.
if [ -d "$CONFIG_DIR/helixscreen" ]; then
    OWNER=$(ls -ld "$CONFIG_DIR/helixscreen/" | awk '{print $3":"$4}')
else
    OWNER=$(ls -ld "$CONFIG_DIR/" | awk '{print $3":"$4}')
fi
NEW_DIRS=""
[ -d "$CONFIG_DIR/helixscreen" ] || NEW_DIRS="$CONFIG_DIR/helixscreen"
[ -d "$PLUGINS" ] || NEW_DIRS="$NEW_DIRS $PLUGINS"
mkdir -p "$PLUGINS"
rm -rf "$PLUGINS/.$ID.new"
cp -R "$SRC" "$PLUGINS/.$ID.new"
PREVIOUS="$CONFIG_DIR/helixscreen/$ID-plugin-previous"
if [ -e "$TARGET" ]; then
    rm -rf "$PREVIOUS"
    mv "$TARGET" "$PREVIOUS"
fi
mv "$PLUGINS/.$ID.new" "$TARGET"

# Readable by Moonraker, whatever the archive's modes were (busybox unzip
# can leave folders 700).
chmod -R u+rwX,go+rX "$TARGET"
if [ "$(id -u)" -eq 0 ]; then
    # shellcheck disable=SC2086
    [ -z "$NEW_DIRS" ] || chown "$OWNER" $NEW_DIRS 2> /dev/null || true
    chown -R "$OWNER" "$TARGET" 2> /dev/null || true
fi

VERSION=$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' "$TARGET/manifest.json" | head -n 1)
msg "installed LaneTag ${VERSION:-?} in $TARGET"
[ -e "$PREVIOUS" ] && msg "the copy that was there is in $PREVIOUS"
msg "turn it on in HelixScreen: Settings > Plugins > LaneTag (restart HelixScreen if it isn't listed)"

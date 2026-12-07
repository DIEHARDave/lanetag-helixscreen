#!/bin/sh
# LaneTag for HelixScreen on Kiln OS, as root: remove the link that the old
# Kiln install made (DISABLE_PLUGIN runs this). The installer is gone: LaneTag
# is installed from Printer Plugins now. The plugin's settings stay.

TARGET=/home/klipper/printer_data/config/helixscreen/plugins/lanetag

if [ -L "$TARGET" ]; then
    case "$(readlink "$TARGET")" in
        ../../plugins/*/lanetag)
            rm "$TARGET"
            echo "lanetag-helixscreen: removed $TARGET" ;;
        *)
            echo "lanetag-helixscreen: $TARGET is not this plugin's link; left alone" ;;
    esac
fi
exit 0

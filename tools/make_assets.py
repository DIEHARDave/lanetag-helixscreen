#!/usr/bin/env python3
"""Build the generated parts of the lanetag plugin.

- icons/*.png: single-color silhouettes. HelixScreen uses only the alpha
  channel as a mask and paints it in the theme color.
- ui/lanetag__swatch.xml and palette.lua: plugin XML cannot bind an
  arbitrary color, so the swatch is a stack of fixed-color circles, one per
  palette entry, and Lua shows the one nearest to the tag's color.

Run from anywhere: python tools/make_assets.py
Needs Pillow.
"""

import math
import os

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PLUGIN = os.path.join(ROOT, "lanetag")

# Index 0 is "no color known"; the rest are spread over the hue wheel plus
# greys, browns and skin tones that filament makers sell a lot of.
PALETTE = [
    ("black", "1A1A1A"),
    ("white", "F5F5F5"),
    ("light grey", "C0C0C0"),
    ("grey", "808080"),
    ("dark grey", "4A4A4A"),
    ("red", "E02020"),
    ("dark red", "8B1414"),
    ("orange", "F07818"),
    ("yellow", "F5D820"),
    ("gold", "C8A040"),
    ("lime", "A0E020"),
    ("green", "30B040"),
    ("dark green", "1E5A28"),
    ("teal", "14A3A3"),
    ("cyan", "30D0F0"),
    ("sky blue", "70A8E8"),
    ("blue", "2050D0"),
    ("navy", "182860"),
    ("purple", "7030A0"),
    ("violet", "B080E0"),
    ("pink", "F090B8"),
    ("magenta", "E020A0"),
    ("brown", "6E4426"),
    ("beige", "E0C8A0"),
    ("olive", "707A30"),
]

SIZE = 128


def save(img, name):
    path = os.path.join(PLUGIN, "icons", name)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img = img.resize((64, 64), Image.LANCZOS)
    img.save(path, optimize=True)
    print("wrote", os.path.relpath(path, ROOT), os.path.getsize(path), "bytes")


def mask_image():
    return Image.new("L", (SIZE, SIZE), 0)


def to_rgba(mask):
    out = Image.new("RGBA", mask.size, (255, 255, 255, 0))
    out.putalpha(mask)
    return out


def arcs(draw, cx, cy, radii, start, end, width, fill):
    for r in radii:
        draw.arc((cx - r, cy - r, cx + r, cy + r), start, end, fill=fill, width=width)


def draw_tag(draw, box, fill=255, hole=0):
    """A luggage tag pointing left: a rectangle with a cut-off left end and a
    punched hole."""
    x0, y0, x1, y1 = box
    h = y1 - y0
    point = h * 0.45
    draw.polygon([(x0 + point, y0), (x1, y0), (x1, y1), (x0 + point, y1), (x0, y0 + h / 2)], fill=fill)
    r = h * 0.12
    cx, cy = x0 + point * 0.75, y0 + h / 2
    draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=hole)


def make_logo():
    """The LaneTag mark as one shape: a spool face with its four windows and
    hub cut out, and a tag hanging off its lower right."""
    m = mask_image()
    d = ImageDraw.Draw(m)
    cx, cy, rx, ry = 52, 64, 40, 56
    d.ellipse((cx - rx, cy - ry, cx + rx, cy + ry), fill=255)
    # windows between the rim and the hub
    for k in range(4):
        a0 = k * 90 + 20
        a1 = a0 + 50
        pts = []
        for a in range(a0, a1 + 1, 5):
            t = math.radians(a)
            pts.append((cx + 30 * math.cos(t), cy + 42 * math.sin(t)))
        for a in range(a1, a0 - 1, -5):
            t = math.radians(a)
            pts.append((cx + 17 * math.cos(t), cy + 23 * math.sin(t)))
        d.polygon(pts, fill=0)
    d.ellipse((cx - 8, cy - 11, cx + 8, cy + 11), fill=0)
    # tag, with a gap around it so it reads as a separate piece
    tag = (70, 72, 124, 108)
    d.polygon([(66, 68), (126, 68), (126, 112), (66, 112)], fill=0)
    draw_tag(d, tag)
    arcs(d, 96, 90, (6, 12), -50, 50, 4, 0)
    save(to_rgba(m), "logo.png")


def make_tag():
    m = mask_image()
    d = ImageDraw.Draw(m)
    draw_tag(d, (8, 30, 120, 98))
    arcs(d, 72, 64, (10, 20, 30), -45, 45, 6, 0)
    save(to_rgba(m), "tag.png")


def make_station():
    """A tag under Wi-Fi arcs: the LaneTag Station Wi-Fi."""
    m = mask_image()
    d = ImageDraw.Draw(m)
    draw_tag(d, (8, 64, 120, 120))
    arcs(d, 64, 58, (14, 30, 46), 225, 315, 9, 255)
    d.ellipse((58, 50, 70, 62), fill=255)
    save(to_rgba(m), "station.png")


def swatch_circles(subject, prefix, indent):
    """One fixed-color circle per palette entry, each hidden unless `subject`
    names it. Index 0 (no color known) is an outlined ring."""
    pad = " " * indent
    lines = [
        pad + '<lv_obj name="%s0" width="100%%" height="100%%" align="center" scrollable="false"' % prefix,
        pad + '        clickable="false" style_radius="1000" style_bg_opa="0" style_border_width="2"',
        pad + '        style_border_color="#text_muted">',
        pad + '  <bind_flag_if_not_eq subject="%s" flag="hidden" ref_value="0"/>' % subject,
        pad + "</lv_obj>",
    ]
    for i, (name, hexv) in enumerate(PALETTE, start=1):
        lines += [
            pad + '<lv_obj name="%s%d" width="100%%" height="100%%" align="center" scrollable="false"' % (prefix, i),
            pad + '        clickable="false" style_radius="1000" style_bg_opa="255" style_bg_color="#%s"' % hexv,
            pad + '        style_border_width="1" style_border_color="#text_muted">',
            pad + '  <bind_flag_if_not_eq subject="%s" flag="hidden" ref_value="%d"/>' % (subject, i),
            pad + "</lv_obj>",
        ]
    return lines


def write(name, lines):
    path = os.path.join(PLUGIN, "ui", name)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", newline="\n") as f:
        f.write("\n".join(lines))
    print("wrote", os.path.relpath(path, ROOT))


def make_swatch_xml():
    lines = [
        '<?xml version="1.0"?>',
        "<component>",
        "  <!-- GENERATED by tools/make_assets.py: do not edit by hand.",
        "       Plugin XML cannot bind an arbitrary color, so this is one fixed",
        "       circle per palette entry, each hidden unless lanetag__color_idx",
        "       names it. Index 0 (no color known) shows the outlined ring. -->",
        '  <view extends="lv_obj" width="100%" height="100%" scrollable="false" clickable="false"',
        '        style_pad_all="0" style_bg_opa="0" style_border_width="0">',
    ]
    lines += swatch_circles("lanetag__color_idx", "lanetag__sw", 4)
    lines += ["  </view>", "</component>", ""]
    write("lanetag__swatch.xml", lines)


# Lane cards in the slot picker. Plugin XML takes no subject through a prop,
# so each card is written out with its own subjects (lanetag__l<k>_*).
PICKER_LANES = 16


def make_picker_xml():
    lines = [
        '<?xml version="1.0"?>',
        "<component>",
        "  <!-- GENERATED by tools/make_assets.py: do not edit by hand.",
        "       The slot picker: the scanned tag, then one card per lane or slot",
        "       (up to %d). Card k shows when lanetag__l<k>_show is 1; tapping it" % PICKER_LANES,
        "       sends lanetag__lane:<k>. -->",
        "  <consts>",
        '    <px name="lanetag__pick_sw_micro" value="26"/>',
        '    <px name="lanetag__pick_sw_tiny" value="30"/>',
        '    <px name="lanetag__pick_sw_small" value="38"/>',
        '    <px name="lanetag__pick_sw_medium" value="48"/>',
        '    <px name="lanetag__pick_sw_large" value="56"/>',
        '    <px name="lanetag__pick_head_micro" value="30"/>',
        '    <px name="lanetag__pick_head_tiny" value="34"/>',
        '    <px name="lanetag__pick_head_small" value="44"/>',
        '    <px name="lanetag__pick_head_medium" value="52"/>',
        '    <px name="lanetag__pick_head_large" value="60"/>',
        "  </consts>",
        '  <view extends="overlay_panel" title="Choose a slot" bg_color="#card_bg">',
        '    <lv_obj name="lanetag__pick_content"',
        '            width="100%" flex_grow="1" style_pad_all="#space_md" style_pad_gap="#space_sm" flex_flow="column"',
        '            scrollable="true">',
        "      <!-- the tag -->",
        '      <lv_obj name="lanetag__pick_tag"',
        '              width="100%" height="content" flex_flow="row" style_pad_all="0" style_pad_gap="#space_sm"',
        '              style_flex_cross_place="center" style_bg_opa="0" style_border_width="0" scrollable="false">',
        '        <lv_obj name="lanetag__pick_tag_sw"',
        '                width="#lanetag__pick_head" height="#lanetag__pick_head" style_pad_all="0" style_bg_opa="0"',
        '                style_border_width="0" scrollable="false" clickable="false">',
        "          <lanetag__swatch/>",
        "        </lv_obj>",
        '        <lv_obj name="lanetag__pick_tag_text"',
        '                height="content" flex_grow="1" flex_flow="column" style_pad_all="0" style_pad_gap="0"',
        '                style_bg_opa="0" style_border_width="0" scrollable="false">',
        '          <lv_label name="lanetag__pick_title"',
        '                    width="100%" bind_text="lanetag__title" long_mode="dots" style_text_font="#font_heading"',
        '                    style_text_color="#text"/>',
        '          <lv_label name="lanetag__pick_detail"',
        '                    width="100%" bind_text="lanetag__detail" long_mode="dots" style_text_font="#font_small"',
        '                    style_text_color="#text_muted"/>',
        "        </lv_obj>",
        "      </lv_obj>",
        '      <lv_label name="lanetag__pick_hint"',
        '                width="100%" bind_text="lanetag__pick_hint" long_mode="wrap" style_text_font="#font_small"',
        '                style_text_color="#primary"/>',
        "      <!-- the lanes -->",
        '      <lv_obj name="lanetag__pick_grid"',
        '              width="100%" height="content" flex_flow="row_wrap" style_pad_all="0" style_pad_gap="#space_sm"',
        '              style_bg_opa="0" style_border_width="0" scrollable="false">',
    ]
    for k in range(1, PICKER_LANES + 1):
        p = "lanetag__l%d_" % k
        lines += [
            '        <lv_button name="lanetag__lane%d"' % k,
            '                   width="24%" height="content" flex_flow="column" style_flex_cross_place="center"',
            '                   style_pad_all="#space_sm" style_pad_gap="#space_xxs" style_radius="#border_radius"',
            '                   style_bg_color="#elevated_bg" style_border_width="1" style_border_color="#border"',
            '                   style_shadow_width="0">',
            '          <bind_flag_if_eq subject="%sshow" flag="hidden" ref_value="0"/>' % p,
            '          <event_cb trigger="clicked" callback="plugin_event" user_data="lanetag__lane:%d"/>' % k,
            '          <lv_obj name="lanetag__lane%d_sw"' % k,
            '                  width="#lanetag__pick_sw" height="#lanetag__pick_sw" style_pad_all="0" style_bg_opa="0"',
            '                  style_border_width="0" scrollable="false" clickable="false">',
        ]
        lines += swatch_circles(p + "color", "lanetag__l%d_sw" % k, 12)
        lines += [
            "          </lv_obj>",
            '          <lv_label name="lanetag__lane%d_label"' % k,
            '                    width="100%%" bind_text="%slabel" long_mode="dots" style_text_font="#font_body"' % p,
            '                    style_text_align="center" style_text_color="#text"/>',
            '          <lv_label name="lanetag__lane%d_info"' % k,
            '                    width="100%%" bind_text="%sinfo" long_mode="dots" style_text_font="#font_xs"' % p,
            '                    style_text_align="center" style_text_color="#text_muted">',
            '            <bind_flag_if_eq subject="%sempty" flag="hidden" ref_value="1"/>' % p,
            "          </lv_label>",
            '          <lv_label name="lanetag__lane%d_empty"' % k,
            '                    width="100%" text="Empty" style_text_font="#font_xs" style_text_align="center"',
            '                    style_text_color="#success">',
            '            <bind_flag_if_eq subject="%sempty" flag="hidden" ref_value="0"/>' % p,
            "          </lv_label>",
            "        </lv_button>",
        ]
    lines += [
        "      </lv_obj>",
        "      <!-- actions -->",
        '      <lv_obj name="lanetag__pick_actions"',
        '              width="100%" height="content" flex_flow="row_wrap" style_pad_all="0" style_pad_gap="#space_xs"',
        '              style_flex_main_place="end" style_bg_opa="0" style_border_width="0" scrollable="false">',
        '        <lv_button name="lanetag__pick_btn_spool" width="content" height="content" style_pad_all="#space_xs">',
        '          <bind_flag_if_eq subject="lanetag__pick_spool" flag="hidden" ref_value="0"/>',
        '          <event_cb trigger="clicked" callback="plugin_event" user_data="lanetag__create_spool"/>',
        '          <lv_label text="Add to Spoolman" style_text_font="#font_small" style_text_color="#text"/>',
        "        </lv_button>",
        '        <lv_button name="lanetag__pick_btn_rescan" width="content" height="content" style_pad_all="#space_xs">',
        '          <event_cb trigger="clicked" callback="plugin_event" user_data="lanetag__rescan"/>',
        '          <lv_label text="Read again" style_text_font="#font_small" style_text_color="#text"/>',
        "        </lv_button>",
        '        <lv_button name="lanetag__pick_btn_cancel" width="content" height="content" style_pad_all="#space_xs"',
        '                   style_bg_color="#danger">',
        '          <event_cb trigger="clicked" callback="plugin_event" user_data="lanetag__pick_cancel"/>',
        '          <lv_label text="Cancel" style_text_font="#font_small" style_text_color="#text"/>',
        "        </lv_button>",
        "      </lv_obj>",
        "    </lv_obj>",
        "  </view>",
        "</component>",
        "",
    ]
    write("lanetag__picker.xml", lines)


def make_palette_lua():
    lines = [
        "-- GENERATED by tools/make_assets.py: do not edit by hand.",
        "-- The swatch colors, in the order of ui/lanetag__swatch.xml (index 1..n).",
        "return {",
    ]
    for name, hexv in PALETTE:
        lines.append('    {name = "%s", r = %d, g = %d, b = %d},'
                     % (name, int(hexv[0:2], 16), int(hexv[2:4], 16), int(hexv[4:6], 16)))
    lines += ["}", ""]
    path = os.path.join(PLUGIN, "palette.lua")
    with open(path, "w", newline="\n") as f:
        f.write("\n".join(lines))
    print("wrote", os.path.relpath(path, ROOT))


if __name__ == "__main__":
    make_logo()
    make_tag()
    make_station()
    make_swatch_xml()
    make_picker_xml()
    make_palette_lua()

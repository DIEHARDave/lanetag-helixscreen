"""Generate the LaneTag for HelixScreen (lanetag-helixscreen) logos from
LaneTag Station Wi-Fi's.

Usage: python make_logo.py LANETAG_LOGO_DIR Poppins-Bold.ttf OUTPUT_DIR [CHROME]

LANETAG_LOGO_DIR is LaneTag's docs/logo (lanetag-logo.svg, lanetag-mark.svg).
The plugin keeps LaneTag's spool and reader card; the ESP32 board at the
cable end becomes a printer touchscreen that shows HelixScreen's own icon
(third-party/helixscreen-icon.png, kept as it is so users recognize it).
LaneTag's tag and Wi-Fi arcs are dropped, the orange accent becomes
HelixScreen's blue, and a "HelixScreen" tag sits under the wordmark
(LaneTag's canvas and wordmark size are kept, so the family logos line up).
The tag is Poppins Bold (SIL OFL), converted to outlines like LaneTag's
wordmark. With CHROME (path to Chrome), it also renders PNG previews.
Needs fontTools and Pillow.
"""
import base64
import io
import os
import re
import subprocess
import sys
import tempfile

from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont
from PIL import Image

SRC, FONT, OUT = sys.argv[1], sys.argv[2], sys.argv[3]
CHROME = sys.argv[4] if len(sys.argv) > 4 else None
HERE = os.path.dirname(os.path.abspath(__file__))

INK = "#1b2632"
SLATE_D = "#243241"
GREY = "#c8d0d8"
WHITE = "#ffffff"
DARK_TEXT = "#eef2f6"
SCREEN = "#0d141c"     # the display, off-black like HelixScreen's dark theme
BLUE = "#1d8fe0"       # HelixScreen's blue (the left of its ring)
BLUE_D = "#11609e"
# LaneTag's orange -> HelixScreen blue
ACCENT = {"#f28a1e": BLUE, "#c9650f": BLUE_D}
TITLE = "<title>LaneTag for HelixScreen (lanetag-helixscreen)</title>"


def f(v):
    s = "%.2f" % v
    s = s.rstrip("0").rstrip(".")
    return "0" if s == "-0" else s


def append(svg, content):
    head, tail = svg.rsplit("</svg>", 1)
    return head + content + "\n</svg>" + tail


def recolor(svg):
    for old, new in ACCENT.items():
        svg = svg.replace(old, new)
    return svg


def helix_icon_data(px=160):
    """HelixScreen's icon, scaled down, as a data URI (embedded, so the SVG stands alone)."""
    im = Image.open(os.path.join(HERE, "third-party", "helixscreen-icon.png")).convert("RGBA")
    im = im.resize((px, px), Image.LANCZOS)
    buf = io.BytesIO()
    im.save(buf, "PNG", optimize=True)
    return "data:image/png;base64," + base64.b64encode(buf.getvalue()).decode("ascii")


ICON = helix_icon_data()


def touchscreen(cx, cy, w, h, angle, gid="touchscreen"):
    """A printer touchscreen: bezel, display with HelixScreen's ring, a short stand."""
    x, y = cx - w / 2, cy - h / 2
    bezel = max(6., w * 0.07)
    dx, dy, dw, dh = x + bezel, y + bezel, w - 2 * bezel, h - 2 * bezel
    icon = min(dw, dh) * 1.3
    o = ['<g id="%s" transform="rotate(%s %s %s)">' % (gid, f(angle), f(cx), f(cy)),
         # offset shadow, like the spool's rim
         '<rect x="%s" y="%s" width="%s" height="%s" rx="%s" fill="%s" stroke="%s" stroke-width="3"/>'
         % (f(x + w * 0.05), f(y + h * 0.05), f(w), f(h), f(w * 0.09), BLUE_D, INK),
         '<rect x="%s" y="%s" width="%s" height="%s" rx="%s" fill="%s" stroke="%s" stroke-width="3"/>'
         % (f(x), f(y), f(w), f(h), f(w * 0.09), SLATE_D, INK),
         '<rect x="%s" y="%s" width="%s" height="%s" rx="%s" fill="%s"/>'
         % (f(dx), f(dy), f(dw), f(dh), f(w * 0.04), SCREEN),
         '<image x="%s" y="%s" width="%s" height="%s" href="%s"/>'
         % (f(dx + dw / 2 - icon / 2), f(dy + dh / 2 - icon / 2), f(icon), f(icon), ICON),
         "</g>"]
    return "\n".join(o)


def text_path(text, x, baseline, size, color, path_id, tracking=0.02):
    font = TTFont(FONT)
    gs, cmap = font.getGlyphSet(), font.getBestCmap()
    s = size / font["head"].unitsPerEm
    px, ds = x, []
    for ch in text:
        pen = SVGPathPen(gs, ntos=f)
        gs[cmap[ord(ch)]].draw(TransformPen(pen, (s, 0, 0, -s, px, baseline)))
        ds.append(pen.getCommands())
        px += gs[cmap[ord(ch)]].width * s + tracking * size
    return '<path id="%s" fill="%s" d="%s"/>' % (path_id, color, "".join(ds)), px - x - tracking * size


def wordmark_ink():
    """Ink box of LaneTag's wordmark (LaneTag make_logo.py: x 444, baseline 244, size 128, tracking -0.01)."""
    font = TTFont(FONT)
    gs, cmap = font.getGlyphSet(), font.getBestCmap()
    s = 128 / font["head"].unitsPerEm
    pen_x, box = 444, None
    for ch in "LaneTag":
        g = gs[cmap[ord(ch)]]
        bp = BoundsPen(gs)
        g.draw(TransformPen(bp, (s, 0, 0, -s, pen_x, 244)))
        if bp.bounds:
            b = bp.bounds
            box = b if box is None else (min(box[0], b[0]), min(box[1], b[1]), max(box[2], b[2]), max(box[3], b[3]))
        pen_x += g.width * s - 0.01 * 128
    return box


def tag(word):
    """Blue tag under the wordmark, right-aligned with its ink, like the family's other tags."""
    size, pad_x, h, gap = 40, 16, 56, 18
    _, _, x1, y1 = wordmark_ink()
    _, w = text_path(word, 0, 0, size, WHITE, "word-tag")
    tw = w + 2 * pad_x
    x, top = x1 - tw, y1 + gap
    glyphs, _ = text_path(word, x + pad_x, top + h / 2 + 0.35 * size, size, WHITE, "word-" + word.lower())
    rect = '<rect x="%s" y="%s" width="%s" height="%d" rx="12" fill="%s"/>' % (f(x), f(top), f(tw), h, BLUE)
    return '<g id="%s-tag">\n%s\n%s\n</g>' % (word.lower(), rect, glyphs)


def lockup(src_svg, lane_color):
    svg = recolor(src_svg)
    d = re.search(r'<g id="cable".*?<path d="([^"]+)"', svg, re.S).group(1)
    nums = [float(v) for v in re.findall(r"-?\d+(?:\.\d+)?", d)]
    ax, ay = nums[-2], nums[-1]           # the cable's free end
    w, h = 132, 92
    screen = touchscreen(ax + 22, ay + h / 2 - 4, w, h, 5)
    svg, n = re.subn(r'<g id="esp32".*?\n</g>\n', screen + "\n", svg, count=1, flags=re.S)
    if not n:
        raise SystemExit("no esp32 group in " + SRC)
    svg = re.sub(r'(<path id="word-lane" fill=")[^"]+', r"\g<1>" + lane_color, svg)
    svg = svg.replace("<title>LaneTag</title>", TITLE)
    return append(svg, tag("HelixScreen"))


def write(name, svg):
    with open(os.path.join(OUT, name), "w", encoding="utf-8", newline="\n") as fh:
        fh.write(svg)
    print("wrote", name)


def render(name, width, height, background):
    """PNG preview at twice the size, with headless Chrome."""
    svg_path = os.path.abspath(os.path.join(OUT, name))
    png = os.path.abspath(os.path.join(OUT, name.replace(".svg", ".png")))
    page = os.path.join(tempfile.mkdtemp(), "page.html")
    with open(page, "w", encoding="utf-8") as fh:
        fh.write('<html><body style="margin:0;background:%s"><img src="file:///%s" width="%d" height="%d">'
                 "</body></html>" % (background, svg_path.replace("\\", "/"), width * 2, height * 2))
    subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--allow-file-access-from-files",
                    "--window-size=%d,%d" % (width * 2, height * 2), "--screenshot=" + png,
                    "file:///" + page.replace("\\", "/")], check=True, capture_output=True)
    print("rendered", os.path.basename(png))


src = open(os.path.join(SRC, "lanetag-logo.svg"), encoding="utf-8").read()
# LaneTag's own tag and Wi-Fi arcs belong to LaneTag Station Wi-Fi only
src = re.sub(r'<g id="(?:esp32-tag|wifi)"[^>]*>.*?</g>\n?', "", src, flags=re.S)
src = re.sub(r"<title>[^<]*</title>", "<title>LaneTag</title>", src)
write("lanetag-helixscreen-logo.svg", lockup(src, SLATE_D))
write("lanetag-helixscreen-logo-dark.svg", lockup(src, DARK_TEXT))

# The mark: LaneTag's spool with the touchscreen at its lower right.
mark = recolor(open(os.path.join(SRC, "lanetag-mark.svg"), encoding="utf-8").read())
mark = mark.replace("<title>LaneTag</title>", TITLE)
write("lanetag-helixscreen-mark.svg", append(mark, touchscreen(292, 300, 172, 120, 5)))

if CHROME:
    render("lanetag-helixscreen-logo.svg", 1018, 400, "#ffffff")
    render("lanetag-helixscreen-logo-dark.svg", 1018, 400, "#0d1117")
    render("lanetag-helixscreen-mark.svg", 400, 400, "#ffffff")

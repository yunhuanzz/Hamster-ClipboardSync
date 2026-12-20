#!/usr/bin/env python3
"""栖字 (Qizi) app icon generator.

Mark geometry (24x24 viewBox, from hamster-redesign/mockups.html v4,
stroke-width 1.9, round caps/joins), abstract 字:
  dot        M12 2.8
  roof       M4.5 9.2 Q7.8 6.2 12 5 Q16.2 6.2 19.5 9.2   (宝盖 arc;
             mockup used straight chevron M4.5 9.2 12 5 19.5 9.2,
             same endpoints/peak, sides gently arched per rebrand-plan §2)
  horizontal M6 12.6 H18
  vertical+hook M12 12.6 V18.8 C12 20.4 13.2 21.2 15 21.2
Mark occupies 112/180 of the icon width, centered (mockup ③ proportions).
Background ink-black #1A1A1C full-bleed square (iOS masks corners).
PNGs drawn with PIL at 4x supersample, downscaled LANCZOS, RGB (no alpha).
"""
import json
import os

from PIL import Image, ImageDraw

INK = (0x1A, 0x1A, 0x1C)
WHITE = (255, 255, 255)
STROKE = 1.9            # in viewBox units
MARK_FRACTION = 112 / 180
SS = 4                  # supersample factor

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
APPICONSET = os.path.join(
    REPO, "Hamster/Assets/Assets.xcassets/AppIcon.appiconset")
CONTENTS_JSON = os.path.join(APPICONSET, "Contents.json")


def quad(p0, p1, p2, n=48):
    pts = []
    for i in range(n + 1):
        t = i / n
        x = (1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * p1[0] + t ** 2 * p2[0]
        y = (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * p1[1] + t ** 2 * p2[1]
        pts.append((x, y))
    return pts


def cubic(p0, p1, p2, p3, n=48):
    pts = []
    for i in range(n + 1):
        t = i / n
        x = ((1 - t) ** 3 * p0[0] + 3 * (1 - t) ** 2 * t * p1[0]
             + 3 * (1 - t) * t ** 2 * p2[0] + t ** 3 * p3[0])
        y = ((1 - t) ** 3 * p0[1] + 3 * (1 - t) ** 2 * t * p1[1]
             + 3 * (1 - t) * t ** 2 * p2[1] + t ** 3 * p3[1])
        pts.append((x, y))
    return pts


# Mark as polylines in viewBox coordinates; dot handled separately.
PATHS = [
    quad((4.5, 9.2), (7.8, 6.2), (12, 5)) + quad((12, 5), (16.2, 6.2), (19.5, 9.2))[1:],
    [(6, 12.6), (18, 12.6)],
    [(12, 12.6), (12, 18.8)] + cubic((12, 18.8), (12, 20.4), (13.2, 21.2), (15, 21.2))[1:],
]
DOT = (12, 2.8)


def render(size, bg, fg):
    """Render square icon PNG image (RGB, no alpha) at `size` px."""
    big = size * SS
    img = Image.new("RGB", (big, big), bg)
    d = ImageDraw.Draw(img)
    scale = big * MARK_FRACTION / 24
    off = (big - big * MARK_FRACTION) / 2
    w = STROKE * scale
    r = w / 2

    def pt(p):
        return (off + p[0] * scale, off + p[1] * scale)

    def disc(p):
        x, y = pt(p)
        d.ellipse([x - r, y - r, x + r, y + r], fill=fg)

    disc(DOT)
    for path in PATHS:
        pts = [pt(p) for p in path]
        d.line(pts, fill=fg, width=max(1, round(w)), joint="curve")
        # Round caps + smooth joints: disc at every vertex.
        for p in path:
            disc(p)
    return img.resize((size, size), Image.LANCZOS)


MARK_SVG_PATHS = """  <path d="M12 2.8h.01"/>
  <path d="M4.5 9.2Q7.8 6.2 12 5Q16.2 6.2 19.5 9.2"/>
  <path d="M6 12.6h12"/>
  <path d="M12 12.6v6.2c0 1.6 1.2 2.4 3 2.4"/>"""


def write_svgs():
    mark = f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="#1A1A1C" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round">
{MARK_SVG_PATHS}
</svg>
'''
    with open(os.path.join(HERE, "qizi-mark.svg"), "w") as f:
        f.write(mark)

    scale = 1024 * MARK_FRACTION / 24
    off = (1024 - 1024 * MARK_FRACTION) / 2
    app = f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">
  <rect width="1024" height="1024" fill="#1A1A1C"/>
  <g transform="translate({off:.2f} {off:.2f}) scale({scale:.4f})" fill="none" stroke="#FFFFFF" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round">
{MARK_SVG_PATHS}
  </g>
</svg>
'''
    with open(os.path.join(HERE, "qizi-appicon.svg"), "w") as f:
        f.write(app)


def main():
    with open(CONTENTS_JSON) as f:
        contents = json.load(f)
    png_dir = APPICONSET
    cache = {}
    for entry in contents["images"]:
        name = entry.get("filename")
        if not name:
            continue  # e.g. mac entry without filename
        pt = float(entry["size"].split("x")[0])
        scale = float(entry.get("scale", "1x").rstrip("x"))
        px = round(pt * scale)
        if px not in cache:
            cache[px] = render(px, INK, WHITE)
        cache[px].save(os.path.join(png_dir, name))
        print(f"{name}: {px}x{px}")



    imageset = os.path.join(REPO, "Hamster/Assets/Assets.xcassets/Hamster.imageset")
    render(1024, INK, WHITE).save(os.path.join(imageset, "Hamster.png"))
    render(1024, WHITE, INK).save(os.path.join(imageset, "HamsterWhite.png"))
    print("Hamster.imageset: launch-screen logo regenerated as Qizi mark")


if __name__ == "__main__":
    main()

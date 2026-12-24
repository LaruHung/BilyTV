#!/usr/bin/env python3
"""Generate minimalist BilyTV splash + launcher icon + TV banner (Pillow only).

Design: dark background, rounded TV outline with two antennas, "BilyTV" inside
("Bili" white, "TV" accent). Rendered at 4x and downsampled for anti-aliasing.
Font: Poppins (SIL OFL 1.1, see fonts/OFL.txt).
"""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
OUT = HERE.parent.parent / "assets" / "branding"
FONT = HERE / "fonts" / "Poppins-SemiBold.ttf"

BG = (18, 18, 18)          # matches app splash Scaffold #121212 (no flash)
ACCENT = (255, 107, 157)   # soft pink
WHITE = (245, 245, 247)
SS = 4                     # supersampling


def draw_logo(d, cx, cy, w, accent=ACCENT):
    h = w * 0.62
    stroke = max(int(w * 0.045), 2)
    r = w * 0.16
    x0, y0, x1, y1 = cx - w / 2, cy - h / 2 + w * 0.06, cx + w / 2, cy + h / 2 + w * 0.06
    d.rounded_rectangle([x0, y0, x1, y1], radius=r, outline=accent, width=stroke)
    ax = w * 0.14
    top = y0 - w * 0.17
    for sx in (-1, 1):
        bx, by = cx + sx * ax * 0.45, y0 + stroke * 0.2
        tx, ty = cx + sx * ax * 1.35, top
        d.line([bx, by, tx, ty], fill=accent, width=stroke)
        dr = stroke * 0.95
        d.ellipse([tx - dr, ty - dr, tx + dr, ty + dr], fill=accent)
    fy = y1 + stroke * 0.2
    fw = w * 0.09
    for sx in (-1, 1):
        fx = cx + sx * w * 0.27
        d.rounded_rectangle([fx - fw / 2, fy, fx + fw / 2, fy + stroke * 1.4],
                            radius=stroke * 0.7, fill=accent)
    inner_w = (x1 - x0) - stroke * 2 - w * 0.14
    size = int(w * 0.30)
    font = ImageFont.truetype(str(FONT), size)
    while d.textlength("BilyTV", font=font) > inner_w:
        size -= 2
        font = ImageFont.truetype(str(FONT), size)
    wb = d.textlength("Bily", font=font)
    wt = d.textlength("TV", font=font)
    tx = cx - (wb + wt) / 2
    ty = (y0 + y1) / 2
    d.text((tx, ty), "Bily", font=font, fill=WHITE, anchor="lm")
    d.text((tx + wb, ty), "TV", font=font, fill=accent, anchor="lm")


def render(w, h, ratio, transparent=False):
    W, H = w * SS, h * SS
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0) if transparent else BG + (255,))
    d = ImageDraw.Draw(img)
    lw = min(W, H * 1.6) * ratio
    draw_logo(d, W / 2, H / 2, lw)
    return img.resize((w, h), Image.LANCZOS)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    render(1920, 1080, 0.42).convert("RGB").save(OUT / "startup_frame.jpg", quality=90, optimize=True)
    render(1024, 1024, 0.78).convert("RGB").save(OUT / "ic_launcher_1024.png", optimize=True)
    # adaptive icon foreground: logo kept inside the 66% safe zone
    render(1024, 1024, 0.56, transparent=True).save(OUT / "ic_launcher_foreground_1024.png", optimize=True)
    # Android TV launcher banner (mdpi 320x180, xhdpi 640x360)
    render(320, 180, 0.58).convert("RGB").save(OUT / "banner_320x180.png", optimize=True)
    render(640, 360, 0.58).convert("RGB").save(OUT / "banner_640x360.png", optimize=True)


if __name__ == "__main__":
    main()

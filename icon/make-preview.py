#!/usr/bin/env python3
"""Composes a review sheet for the app icon: light/dark surfaces, a Dock-like
strip, and actual 128/64/32/16 px renders plus nearest-neighbour zooms."""
import sys
from PIL import Image, ImageDraw, ImageFilter

src, out = sys.argv[1], sys.argv[2]
icon = Image.open(src).convert("RGBA")
# The artwork body occupies 100..924 of the 1024 canvas (824px squircle).
BODY = (100, 100, 924, 924)


def scaled_body(size):
    """Resize the 824px squircle body to `size` px (as macOS displays it)."""
    return icon.crop(BODY).resize((size, size), Image.LANCZOS)


def paste_centered(canvas, img, cx, cy):
    canvas.alpha_composite(img, (int(cx - img.width / 2), int(cy - img.height / 2)))


def shadowed(img, blur=10, offset=6, alpha=110):
    pad = blur * 3
    sh = Image.new("RGBA", (img.width + pad * 2, img.height + pad * 2), (0, 0, 0, 0))
    a = img.split()[3].point(lambda v: alpha if v > 0 else 0)
    black = Image.new("RGBA", img.size, (0, 0, 0, 255))
    black.putalpha(a)
    sh.paste(black, (pad, pad + offset))
    sh = sh.filter(ImageFilter.GaussianBlur(blur))
    sh.alpha_composite(img, (pad, pad))
    return sh


W, H = 1200, 880
LIGHT, DARK = (243, 243, 247, 255), (18, 20, 26, 255)
sheet = Image.new("RGBA", (W, H), LIGHT)
d = ImageDraw.Draw(sheet)

# --- Row 1: big icon on light / dark wallpaper halves ----------------------
d.rectangle([0, 0, W // 2, 420], fill=LIGHT)
d.rectangle([W // 2, 0, W, 420], fill=DARK)
big = shadowed(scaled_body(340), blur=18, offset=12, alpha=120)
paste_centered(sheet, big, 300, 220)
paste_centered(sheet, big, 900, 220)
d.text((36, 22), "Light surface (340px)", fill=(90, 90, 102))
d.text((W // 2 + 36, 22), "Dark surface (340px)", fill=(176, 180, 192))

# --- Row 2: Dock-style translucent strip -----------------------------------
d.rectangle([0, 420, W, 650], fill=(26, 28, 34, 255))
dock = Image.new("RGBA", (W, H), (0, 0, 0, 0))
dd = ImageDraw.Draw(dock)
dd.rounded_rectangle([56, 462, W - 56, 622], radius=32, fill=(255, 255, 255, 28))
dd.rounded_rectangle([56, 462, W - 56, 622], radius=32, outline=(255, 255, 255, 40), width=1)
sheet.alpha_composite(dock)
d = ImageDraw.Draw(sheet)
sx = 600 - (128 + 96 + 64 + 48 + 32 + 16 + 5 * 46) / 2
x = sx
for s in [128, 96, 64, 48, 32, 16]:
    img = scaled_body(s)
    if s >= 48:
        paste_centered(sheet, shadowed(img, blur=7, offset=5, alpha=110), x + s / 2, 538)
    else:
        paste_centered(sheet, img, x + s / 2, 538)
    x += s + 46
d = ImageDraw.Draw(sheet)
d.text((56, 432), "Dock-style strip: 128 / 96 / 64 / 48 / 32 / 16 px", fill=(168, 172, 184))

# --- Row 3: actual sizes on light + zoomed small sizes ---------------------
d.rectangle([0, 650, W, H], fill=LIGHT)
d.rectangle([0, 650, W, 652], fill=(210, 212, 220, 255))
d.text((56, 670), "Actual size on light: 128 / 64 / 32 / 16 px", fill=(90, 90, 102))
x = 90
for s in [128, 64, 32, 16]:
    img = scaled_body(s)
    if s >= 64:
        paste_centered(sheet, shadowed(img, blur=5, offset=4, alpha=90), x + s / 2, 780)
    else:
        paste_centered(sheet, img, x + s / 2, 780)
    x += s + 48

# Zoomed 16 & 32 on dark chips (nearest-neighbour so pixels are visible).
d.rounded_rectangle([760, 678, 1144, 846], radius=22, fill=(24, 26, 32, 255))
for s, cx in [(32, 868), (16, 1040)]:
    z = scaled_body(s).resize((s * 5, s * 5), Image.NEAREST)
    paste_centered(sheet, z, cx, 762)
d = ImageDraw.Draw(sheet)
d.text((790, 690), "32px", fill=(150, 154, 166))
d.text((1012, 690), "16px", fill=(150, 154, 166))
d.text((760, 852), "Enlarged 5x, nearest neighbour (actual pixels)", fill=(120, 122, 134))

sheet.convert("RGB").save(out)
print(f"Wrote {out}")

#!/usr/bin/env python3
"""Generate the NTA app icons and logos from nta/branding/source (NTA Remote manager brand art).

PLACEHOLDER ART: these are built from the NTA wordmark until final icon art exists. Drop final
art into nta/branding/<variant>/ with the same file names (or change this script) and rerun
`python3 nta/apply_variant.py <variant>` in the build.

Each variant gets a distinct tile so the three apps can be told apart on a taskbar:
  host           crimson tile, white NTA
  quick-support  white tile with crimson ring, crimson NTA
  viewer         dark navy tile, white NTA, crimson bar
Run from anywhere: python3 nta/branding/gen_icons.py
"""
from pathlib import Path

from PIL import Image, ImageDraw

HERE = Path(__file__).resolve().parent
SRC = HERE / 'source'
ROOT = HERE.parent.parent
CRIMSON = (0xB5, 0x09, 0x37, 255)
NAVY = (0x12, 0x1C, 0x28, 255)
WHITE = (255, 255, 255, 255)
ICO_SIZES = [(s, s) for s in (16, 20, 24, 32, 40, 48, 64, 96, 128, 256)]


def letters(colour_file: str) -> Image.Image:
    """The "NTA" letters without the tagline, cropped to their bounds."""
    im = Image.open(SRC / colour_file).convert('RGBA')
    top = im.crop((0, 0, im.width, int(im.height * 0.80)))
    return top.crop(top.getbbox())


def tile(variant: str, size: int = 1024) -> Image.Image:
    img = Image.new('RGBA', (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    pad = int(size * 0.06)
    radius = int(size * 0.2)
    box = (pad, pad, size - pad, size - pad)
    if variant == 'host':
        d.rounded_rectangle(box, radius, fill=CRIMSON)
        mark = letters('nta-logo-white.png')
    elif variant == 'quick-support':
        d.rounded_rectangle(box, radius, fill=WHITE, outline=CRIMSON, width=int(size * 0.045))
        mark = letters('nta-logo-red.png')
    else:
        d.rounded_rectangle(box, radius, fill=NAVY)
        mark = letters('nta-logo-white.png')
        bar_h = int(size * 0.05)
        y = int(size * 0.74)
        d.rounded_rectangle((int(size * 0.28), y, int(size * 0.72), y + bar_h), bar_h // 2, fill=CRIMSON)
    inner = size - 2 * pad
    w = int(inner * 0.72)
    h = int(mark.height * w / mark.width)
    mark = mark.resize((w, h), Image.LANCZOS)
    y = (size - h) // 2 - (int(size * 0.04) if variant == 'viewer' else 0)
    img.alpha_composite(mark, ((size - w) // 2, y))
    return img


def template_mark(size: int) -> Image.Image:
    """Black-on-transparent letters for the macOS menu bar (template image)."""
    m = letters('nta-logo-black.png')
    w = size
    h = int(m.height * w / m.width)
    m = m.resize((w, h), Image.LANCZOS)
    out = Image.new('RGBA', (size, size), (0, 0, 0, 0))
    out.alpha_composite(m, (0, (size - h) // 2))
    return out


def main():
    for variant in ('host', 'quick-support', 'viewer'):
        out = HERE / variant
        out.mkdir(exist_ok=True)
        big = tile(variant)
        big.save(out / 'icon.png')                       # res/icon.png, flutter/assets/icon.png
        big.save(out / 'mac-icon.png')                   # res/mac-icon.png
        big.save(out / 'icon.ico', sizes=ICO_SIZES)      # res/icon.ico, windows runner app_icon.ico
        big.resize((32, 32), Image.LANCZOS).save(out / 'tray-icon.ico', sizes=[(32, 32)])
        for s, name in ((32, '32x32.png'), (64, '64x64.png'), (128, '128x128.png'), (256, '128x128@2x.png')):
            big.resize((s, s), Image.LANCZOS).save(out / name)
        big.save(out / 'AppIcon.icns')                   # flutter/macos/Runner/AppIcon.icns
        template_mark(60).save(out / 'mac-tray-dark-x2.png')
        template_mark(48).save(out / 'mac-tray-light-x2.png')
    # Shared logos shown at the top of the main window (max 300x60 there; 2x for HiDPI).
    for src, dst in (('nta-logo-red.png', 'logo_light.png'), ('nta-logo-white.png', 'logo_dark.png'),
                     ('nta-logo-red.png', 'logo.png')):
        im = Image.open(SRC / src).convert('RGBA')
        im = im.crop(im.getbbox())
        im.thumbnail((600, 120), Image.LANCZOS)
        im.save(ROOT / 'flutter' / 'assets' / dst)


if __name__ == '__main__':
    main()

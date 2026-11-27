#!/usr/bin/env python3
"""Draws Stash's original app icon (a stack of cards on a gradient squircle) and writes
Apps/Stash/Assets.xcassets/AppIcon.appiconset plus AppIcon.icns for the Linux cross-build."""
import json, os, sys
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
S = 4  # supersampling
N = 1024 * S

def lerp(a, b, t): return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(len(a)))

def squircle_mask(size, inset, radius):
    m = Image.new("L", (size, size), 0)
    ImageDraw.Draw(m).rounded_rectangle([inset, inset, size - inset, size - inset], radius=radius, fill=255)
    return m

def draw():
    canvas = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    inset, radius = 100 * S, 186 * S
    # Body: diagonal gradient, indigo -> sky.
    grad = Image.new("RGBA", (N, N))
    top, bottom = (88, 86, 214, 255), (52, 199, 236, 255)
    px = grad.load()
    for y in range(0, N, S):
        for x in range(0, N, S):
            t = min(1, max(0, (0.75 * y + 0.25 * x) / N))
            c = lerp(top, bottom, t)
            for dy in range(S):
                for dx in range(S):
                    px[x + dx, y + dy] = c
    # Body drop shadow
    shadow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle([inset, inset + 12 * S, N - inset, N - inset + 12 * S], radius=radius, fill=(0, 0, 0, 90))
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(14 * S)))
    body = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    body.paste(grad, (0, 0), squircle_mask(N, inset, radius))
    canvas.alpha_composite(body)
    # Soft top highlight
    hl = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    ImageDraw.Draw(hl).ellipse([inset - 200 * S, inset - 520 * S, N - inset + 200 * S, N // 2 - 40 * S], fill=(255, 255, 255, 38))
    hl_m = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    hl = hl.filter(ImageFilter.GaussianBlur(40 * S))
    hl_m.paste(hl, (0, 0), squircle_mask(N, inset, radius))
    canvas.alpha_composite(hl_m)

    # Three stacked cards, back to front.
    cx = N // 2
    w, h, r = 470 * S, 330 * S, 64 * S
    cards = [(-150, 0.45, -7), (-75, 0.7, 4), (0, 1.0, 0)]
    for dy, alpha, rot in cards:
        card = Image.new("RGBA", (N, N), (0, 0, 0, 0))
        y0 = N // 2 - h // 2 + 60 * S + dy * S
        box = [cx - w // 2, y0, cx + w // 2, y0 + h]
        sh = Image.new("RGBA", (N, N), (0, 0, 0, 0))
        ImageDraw.Draw(sh).rounded_rectangle([box[0], box[1] + 18 * S, box[2], box[3] + 18 * S], radius=r, fill=(20, 20, 80, int(110 * alpha)))
        sh = sh.filter(ImageFilter.GaussianBlur(22 * S))
        d = ImageDraw.Draw(card)
        d.rounded_rectangle(box, radius=r, fill=(255, 255, 255, int(255 * alpha)))
        if alpha == 1.0:
            # A tray lip on the front card: the "stash" slot.
            lip_y = box[1] + int(h * 0.42)
            d.rounded_rectangle([box[0] + 70 * S, lip_y, box[2] - 70 * S, lip_y + 26 * S], radius=13 * S, fill=(88, 86, 214, 255))
            d.rounded_rectangle([box[0] + 140 * S, lip_y + 70 * S, box[2] - 140 * S, lip_y + 92 * S], radius=11 * S, fill=(52, 199, 236, 200))
        if rot:
            sh = sh.rotate(rot, center=(cx, (box[1] + box[3]) // 2), resample=Image.BICUBIC)
            card = card.rotate(rot, center=(cx, (box[1] + box[3]) // 2), resample=Image.BICUBIC)
        canvas.alpha_composite(sh)
        canvas.alpha_composite(card)
    return canvas.resize((1024, 1024), Image.LANCZOS)

def main():
    icon = draw()
    out = os.path.join(ROOT, "Apps/Stash/Assets.xcassets/AppIcon.appiconset")
    os.makedirs(out, exist_ok=True)
    images = []
    for pt in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            px = pt * scale
            name = f"icon_{pt}x{pt}{'@2x' if scale == 2 else ''}.png"
            icon.resize((px, px), Image.LANCZOS).save(os.path.join(out, name))
            images.append({"idiom": "mac", "size": f"{pt}x{pt}", "scale": f"{scale}x", "filename": name})
    with open(os.path.join(out, "Contents.json"), "w") as f:
        json.dump({"images": images, "info": {"author": "xcode", "version": 1}}, f, indent=2)
    with open(os.path.join(ROOT, "Apps/Stash/Assets.xcassets/Contents.json"), "w") as f:
        json.dump({"info": {"author": "xcode", "version": 1}}, f, indent=2)
    icon.save(os.path.join(ROOT, "Apps/Stash/AppIcon.icns"), sizes=[(16, 16), (32, 32), (64, 64), (128, 128), (256, 256), (512, 512), (1024, 1024)])
    icon.save(os.path.join(sys.argv[1] if len(sys.argv) > 1 else "/tmp", "stash-icon-preview.png"))

main()

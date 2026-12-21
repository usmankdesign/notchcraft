#!/usr/bin/env python3
"""Draws the Notchcraft app icon and writes Resources/AppIcon.icns and docs/icon.png.

Follows the macOS icon grid: an 824 pt body on a 1024 pt canvas with a soft drop shadow.
Needs: pip install cairocffi pillow
"""
import io
import math
from pathlib import Path

import cairocffi as cairo
from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
SIZE = 1024
BODY = 824
INSET = (SIZE - BODY) / 2
RADIUS = 186  # macOS continuous-corner radius for an 824 pt body


def continuous_rect(ctx, x, y, w, h, r):
    """A rounded rect with smoothed (squircle-like) corners, close to Apple's continuous curve."""
    k = 0.62  # handle length; larger than a circle's 0.552 gives the softer continuous look
    s = r * 1.28  # corners start further along the edge
    ctx.new_path()
    ctx.move_to(x + s, y)
    ctx.line_to(x + w - s, y)
    ctx.curve_to(x + w - s + s * k, y, x + w, y + s - s * k, x + w, y + s)
    ctx.line_to(x + w, y + h - s)
    ctx.curve_to(x + w, y + h - s + s * k, x + w - s + s * k, y + h, x + w - s, y + h)
    ctx.line_to(x + s, y + h)
    ctx.curve_to(x + s - s * k, y + h, x, y + h - s + s * k, x, y + h - s)
    ctx.line_to(x, y + s)
    ctx.curve_to(x, y + s - s * k, x + s - s * k, y, x + s, y)
    ctx.close_path()


def pill(ctx, x, y, w, h):
    r = h / 2
    ctx.new_path()
    ctx.arc(x + r, y + r, r, math.pi / 2, 3 * math.pi / 2)
    ctx.arc(x + w - r, y + r, r, -math.pi / 2, math.pi / 2)
    ctx.close_path()


def surface_to_image(surface):
    buf = io.BytesIO()
    surface.write_to_png(buf)
    buf.seek(0)
    return Image.open(buf).convert("RGBA")


def draw():
    # Shadow layer: the body shape, blurred and offset down.
    shadow = cairo.ImageSurface(cairo.FORMAT_ARGB32, SIZE, SIZE)
    sctx = cairo.Context(shadow)
    continuous_rect(sctx, INSET, INSET + 14, BODY, BODY, RADIUS)
    sctx.set_source_rgba(0, 0, 0, 0.42)
    sctx.fill()
    shadow_img = surface_to_image(shadow).filter(ImageFilter.GaussianBlur(18))

    # Glow under the bar.
    glow = cairo.ImageSurface(cairo.FORMAT_ARGB32, SIZE, SIZE)
    gctx = cairo.Context(glow)
    bar_w, bar_h = 400, 88
    bar_x = (SIZE - bar_w) / 2
    bar_y = INSET + 182
    pill(gctx, bar_x, bar_y + 10, bar_w, bar_h)
    gctx.set_source_rgba(1.0, 0.353, 0.122, 0.55)
    gctx.fill()
    glow_img = surface_to_image(glow).filter(ImageFilter.GaussianBlur(34))

    # Body and bar.
    art = cairo.ImageSurface(cairo.FORMAT_ARGB32, SIZE, SIZE)
    ctx = cairo.Context(art)

    continuous_rect(ctx, INSET, INSET, BODY, BODY, RADIUS)
    body = cairo.LinearGradient(0, INSET, 0, INSET + BODY)
    body.add_color_stop_rgb(0.0, 0.165, 0.161, 0.157)
    body.add_color_stop_rgb(0.45, 0.055, 0.055, 0.055)
    body.add_color_stop_rgb(1.0, 0.012, 0.012, 0.012)
    ctx.set_source(body)
    ctx.fill_preserve()

    # Hairline edge, brighter at the top, like light catching glass.
    ctx.save()
    ctx.clip_preserve()
    edge = cairo.LinearGradient(0, INSET, 0, INSET + BODY)
    edge.add_color_stop_rgba(0.0, 1, 1, 1, 0.22)
    edge.add_color_stop_rgba(0.35, 1, 1, 1, 0.05)
    edge.add_color_stop_rgba(1.0, 1, 1, 1, 0.03)
    ctx.set_source(edge)
    ctx.set_line_width(5)
    ctx.stroke()
    ctx.restore()

    art_img = surface_to_image(art)

    bar = cairo.ImageSurface(cairo.FORMAT_ARGB32, SIZE, SIZE)
    bctx = cairo.Context(bar)
    pill(bctx, bar_x, bar_y, bar_w, bar_h)
    fill = cairo.LinearGradient(0, bar_y, 0, bar_y + bar_h)
    fill.add_color_stop_rgb(0.0, 1.0, 0.478, 0.271)
    fill.add_color_stop_rgb(1.0, 0.957, 0.318, 0.090)
    bctx.set_source(fill)
    bctx.fill()
    # Top sheen on the bar.
    pill(bctx, bar_x + 10, bar_y + 6, bar_w - 20, bar_h * 0.42)
    sheen = cairo.LinearGradient(0, bar_y + 6, 0, bar_y + 6 + bar_h * 0.42)
    sheen.add_color_stop_rgba(0, 1, 1, 1, 0.28)
    sheen.add_color_stop_rgba(1, 1, 1, 1, 0.0)
    bctx.set_source(sheen)
    bctx.fill()
    bar_img = surface_to_image(bar)

    out = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    out.alpha_composite(shadow_img)
    out.alpha_composite(art_img)
    # Keep the glow inside the body.
    mask = art_img.split()[3]
    glow_clipped = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    glow_clipped.paste(glow_img, (0, 0), mask)
    out.alpha_composite(glow_clipped)
    out.alpha_composite(bar_img)
    return out


def main():
    icon = draw()
    (ROOT / "docs").mkdir(exist_ok=True)
    icon.save(ROOT / "docs" / "icon.png")
    iconset = ROOT / "Resources" / "AppIcon.iconset"
    iconset.mkdir(parents=True, exist_ok=True)
    for base in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            px = base * scale
            name = f"icon_{base}x{base}{'@2x' if scale == 2 else ''}.png"
            icon.resize((px, px), Image.LANCZOS).save(iconset / name)
    icon.save(
        ROOT / "Resources" / "AppIcon.icns",
        sizes=[(16, 16), (32, 32), (64, 64), (128, 128), (256, 256), (512, 512), (1024, 1024)],
    )
    print("Wrote Resources/AppIcon.icns, Resources/AppIcon.iconset and docs/icon.png")


if __name__ == "__main__":
    main()

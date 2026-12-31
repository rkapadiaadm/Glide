#!/usr/bin/env python3
"""
Generates Apple HIG-compliant macOS AppIcon assets for Project Glide:
- apps/macos/Resources/AppIcon-Master.png (1024x1024 full-bleed master)
- apps/macos/Resources/AppIcon-macOS.png  (1024x1024 with 824x824 continuous-curvature squircle + Liquid Glass rim + soft shadow)
- apps/macos/Resources/AppIcon-UI.png     (256x256 flush squircle for Floating Command Bar / Dashboard UI)
- apps/macos/Resources/AppIcon.icns       (multi-resolution Apple .icns bundle: 16..1024 px)
"""

import io
import math
import os
import struct
import sys
from pathlib import Path
from PIL import Image, ImageChops, ImageDraw, ImageEnhance, ImageFilter


def make_squircle_mask(size: int, corner_span: float = 0.57, corner_exp: float = 2.65, supersample: int = 2) -> Image.Image:
    """
    Creates an anti-aliased Apple macOS continuous-curvature squircle mask.
    Uses straight center edges with G2-continuous superellipse corners matching
    Apple's 824x824 macOS icon template (corner radius ~22.5%).
    """
    hi = size * supersample
    half = (hi - 1) / 2.0
    radius = hi / 2.0 - 0.5
    inv_r = 1.0 / radius
    straight_limit = 1.0 - corner_span
    inv_span = 1.0 / corner_span

    # Precompute corner distance contribution per coordinate
    pows = []
    for i in range(hi):
        u = abs((i - half) * inv_r)
        if u <= straight_limit:
            pows.append(0.0)
        else:
            pows.append(((u - straight_limit) * inv_span) ** corner_exp)

    buf = bytearray(hi * hi)
    for y in range(hi):
        py = pows[y]
        row_off = y * hi
        if py == 0.0:
            # Inside vertical straight band: full opacity for horizontal pixels <= 1.0
            for x in range(hi):
                if pows[x] <= 1.0:
                    buf[row_off + x] = 255
            continue
        for x in range(hi):
            d = pows[x] + py
            if d <= 0.992:
                buf[row_off + x] = 255
            elif d < 1.008:
                t = (1.008 - d) / 0.016
                buf[row_off + x] = int(max(0, min(255, round(t * 255))))
    mask_hi = Image.frombytes("L", (hi, hi), bytes(buf))
    return mask_hi.resize((size, size), Image.Resampling.LANCZOS)


def add_liquid_glass_rim(tile: Image.Image, mask: Image.Image) -> Image.Image:
    """Adds a subtle top-lit iridescent Liquid Glass specular rim inside the squircle boundary."""
    size = tile.size[0]
    filter_size = 5 if size >= 512 else 3
    eroded = mask.filter(ImageFilter.MinFilter(size=filter_size))
    rim_mask = ImageChops.subtract(mask, eroded)

    # Top-to-bottom specular rim (luminous ice-cyan at top, subtle amethyst-blue at bottom)
    rim_color = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    px = rim_color.load()
    for y in range(size):
        t = y / float(max(1, size - 1))
        alpha = int(round((1.0 - t) * 155 + t * 50))
        r = int(round(185 + 50 * t))
        g = int(round(242 - 82 * t))
        b = 255
        for x in range(size):
            px[x, y] = (r, g, b, alpha)

    rim_alpha = ImageChops.multiply(rim_color.getchannel("A"), rim_mask)
    rim_color.putalpha(rim_alpha)
    out = Image.alpha_composite(tile, rim_color)
    out.putalpha(mask)
    return out


def render_macos_canvas(master: Image.Image) -> tuple[Image.Image, Image.Image]:
    """Produces (1024x1024 macOS HIG canvas with 824x824 squircle + shadow, 256x256 flush UI badge)."""
    # Slight vibrance/contrast polish so small Dock sizes glow crisply
    polished = ImageEnhance.Color(master.convert("RGBA")).enhance(1.12)
    polished = ImageEnhance.Contrast(polished).enhance(1.06)

    # 1. Flush 256x256 squircle for in-app UI (Floating Command Bar / Dashboard)
    ui_tile = polished.resize((256, 256), Image.Resampling.LANCZOS)
    ui_mask = make_squircle_mask(256, supersample=2)
    ui_tile.putalpha(ui_mask)
    ui_badge = add_liquid_glass_rim(ui_tile, ui_mask)

    # 2. Apple HIG 1024x1024 canvas: 824x824 squircle centered at (100, 100) + soft elevation shadow
    tile_size = 824
    margin = (1024 - tile_size) // 2  # 100 px
    tile = polished.resize((tile_size, tile_size), Image.Resampling.LANCZOS)
    mask = make_squircle_mask(tile_size, supersample=2)
    tile.putalpha(mask)
    tile = add_liquid_glass_rim(tile, mask)

    canvas = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))

    # Subtle Apple-style elevation drop shadow
    shadow_alpha = Image.new("L", (1024, 1024), 0)
    shadow_alpha.paste(mask, (margin, margin + 14))
    shadow_alpha = shadow_alpha.filter(ImageFilter.GaussianBlur(radius=22))
    shadow_alpha = shadow_alpha.point(lambda a: int(a * 0.34))
    shadow = Image.new("RGBA", (1024, 1024), (4, 8, 20, 255))
    shadow.putalpha(shadow_alpha)

    canvas = Image.alpha_composite(canvas, shadow)
    canvas.paste(tile, (margin, margin), tile)
    return canvas, ui_badge


def write_icns(canvas_1024: Image.Image, out_path: Path) -> None:
    """Packs standard Apple multi-resolution PNG chunks into an .icns container."""
    entries = [
        (b"icp4", 16),
        (b"icp5", 32),
        (b"icp6", 64),
        (b"ic07", 128),
        (b"ic08", 256),
        (b"ic09", 512),
        (b"ic10", 1024),
        (b"ic11", 32),   # 16x16@2x
        (b"ic12", 64),   # 32x32@2x
        (b"ic13", 256),  # 128x128@2x
        (b"ic14", 512),  # 256x256@2x
    ]
    chunks = bytearray()
    cache: dict[int, bytes] = {}
    for ostype, dim in entries:
        if dim not in cache:
            img = canvas_1024 if dim == 1024 else canvas_1024.resize((dim, dim), Image.Resampling.LANCZOS)
            bio = io.BytesIO()
            img.save(bio, format="PNG", optimize=True)
            cache[dim] = bio.getvalue()
        png_data = cache[dim]
        chunks.extend(ostype)
        chunks.extend(struct.pack(">I", 8 + len(png_data)))
        chunks.extend(png_data)

    total_len = 8 + len(chunks)
    with open(out_path, "wb") as f:
        f.write(b"icns")
        f.write(struct.pack(">I", total_len))
        f.write(chunks)


def main() -> None:
    if len(sys.argv) < 2:
        print("Usage: generate_macos_icon.py <source_image_path> [preview_out_path]", file=sys.stderr)
        sys.exit(1)

    src_path = Path(sys.argv[1])
    repo_root = Path(__file__).resolve().parents[2]
    res_dir = repo_root / "apps" / "macos" / "Resources"
    res_dir.mkdir(parents=True, exist_ok=True)

    src = Image.open(src_path).convert("RGBA")
    side = min(src.size)
    left = (src.width - side) // 2
    top = (src.height - side) // 2
    master = src.crop((left, top, left + side, top + side)).resize((1024, 1024), Image.Resampling.LANCZOS)

    master_out = res_dir / "AppIcon-Master.png"
    macos_out = res_dir / "AppIcon-macOS.png"
    ui_out = res_dir / "AppIcon-UI.png"
    icns_out = res_dir / "AppIcon.icns"

    master.save(master_out, format="PNG", optimize=True)
    canvas, ui_badge = render_macos_canvas(master)
    canvas.save(macos_out, format="PNG", optimize=True)
    ui_badge.save(ui_out, format="PNG", optimize=True)
    write_icns(canvas, icns_out)

    print(f"Generated:\n  {master_out}\n  {macos_out}\n  {ui_out}\n  {icns_out} ({icns_out.stat().st_size} bytes)")

    if len(sys.argv) >= 3:
        preview_path = Path(sys.argv[2])
        preview_path.parent.mkdir(parents=True, exist_ok=True)
        # Render dark + light Dock preview sheet at 256px, 128px, 64px, and 32px
        sheet = Image.new("RGBA", (960, 420), (18, 20, 28, 255))
        draw = ImageDraw.Draw(sheet)
        draw.rectangle([480, 0, 960, 420], fill=(238, 241, 247, 255))
        for offset_x in (0, 480):
            icon_256 = canvas.resize((256, 256), Image.Resampling.LANCZOS)
            icon_128 = canvas.resize((128, 128), Image.Resampling.LANCZOS)
            icon_64 = canvas.resize((64, 64), Image.Resampling.LANCZOS)
            icon_32 = canvas.resize((32, 32), Image.Resampling.LANCZOS)
            sheet.alpha_composite(icon_256, (offset_x + 30, 82))
            sheet.alpha_composite(icon_128, (offset_x + 305, 82))
            sheet.alpha_composite(icon_64, (offset_x + 305, 232))
            sheet.alpha_composite(icon_32, (offset_x + 390, 248))
        sheet.save(preview_path, format="PNG")
        print(f"Saved preview sheet: {preview_path}")


if __name__ == "__main__":
    main()

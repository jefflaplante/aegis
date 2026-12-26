#!/usr/bin/env python3
"""Builds the app icons from a render of the avatar.

Input:  design/avatar-source.png, the avatar on its dark backdrop. It comes
        from the app's own renderer:
            AEGIS_SNAPSHOT_DIR=out swift test --package-path Packages/AegisShared \
                --filter AvatarSnapshotTests
        (out/avatar-thinking.png), so the icon is the real avatar.
Output: the AppIcon sets under Apps/{macOS,iOS,watchOS}/Assets.xcassets,
        and Aegis Health's under Apps/Health/{iOS,Watch}: the same avatar in
        green, dimmed, behind a heart with a pulse in it. PROVISIONAL: drawn
        here to tell the two apps apart until it has an icon of its own.

macOS draws icons as given, so its icon is the artwork inside a rounded
square with the standard margin. iOS and watchOS mask the icon themselves,
so theirs is a full square with no transparency.

Needs Pillow:  pip install pillow
"""
import json
import math
import os
import sys

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageOps

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE = os.path.join(ROOT, "design", "avatar-source.png")

# How much of the source's width the icon keeps. The avatar sits in the
# middle ~70% of the render; cropping brings it closer to the edges.
CROP = 0.80
SUPERSAMPLE = 4


def artwork(size):
    """The avatar, cropped square about its centre, at `size` pixels."""
    source = Image.open(SOURCE).convert("RGB")
    side = int(min(source.size) * CROP)
    left = (source.width - side) // 2
    top = (source.height - side) // 2
    return source.crop((left, top, left + side, top + side)).resize((size, size), Image.LANCZOS)


def rounded_mask(size, radius):
    big = Image.new("L", (size * SUPERSAMPLE, size * SUPERSAMPLE), 0)
    ImageDraw.Draw(big).rounded_rectangle(
        (0, 0, big.width - 1, big.height - 1), radius=radius * SUPERSAMPLE, fill=255)
    return big.resize((size, size), Image.LANCZOS)


def mac_master():
    """1024 px: artwork in a rounded square on a transparent canvas."""
    canvas, tile, radius = 1024, 824, 185  # Apple's macOS icon grid
    offset = (canvas - tile) // 2
    mask = rounded_mask(tile, radius)

    icon = Image.new("RGBA", (canvas, canvas), (0, 0, 0, 0))

    # Soft shadow under the tile.
    shadow = Image.new("RGBA", (canvas, canvas), (0, 0, 0, 0))
    shadow.paste((0, 0, 0, 150), (offset, offset + 12), mask)
    icon = Image.alpha_composite(icon, shadow.filter(ImageFilter.GaussianBlur(18)))

    art = artwork(tile).convert("RGBA")
    art.putalpha(mask)
    icon.alpha_composite(art, (offset, offset))

    # A hairline rim so the dark tile reads against a dark Dock.
    inner = rounded_mask(tile - 6, radius - 3)
    rim = ImageChops.subtract(mask, Image.new("L", (tile, tile), 0))
    hole = Image.new("L", (tile, tile), 0)
    hole.paste(inner, (3, 3))
    rim = ImageChops.subtract(rim, hole)
    edge = Image.new("RGBA", (tile, tile), (150, 170, 255, 0))
    edge.putalpha(rim.point(lambda v: int(v * 0.45)))
    icon.alpha_composite(edge, (offset, offset))
    return icon


def health_artwork(size):
    """Aegis Health's icon (provisional): the avatar in green behind a heart."""
    big = size * 2
    grey = ImageOps.grayscale(artwork(big))
    back = ImageOps.colorize(grey, (3, 10, 9), (120, 235, 185), mid=(22, 92, 72))
    back = Image.blend(back, Image.new("RGB", (big, big), (3, 10, 9)), 0.42)

    # The classic heart curve, then the pulse cut through its middle.
    points = []
    for step in range(720):
        t = math.radians(step / 2)
        x = 16 * math.sin(t) ** 3
        y = 13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t)
        points.append((big * (0.5 + x * 0.0195), big * (0.485 - y * 0.0195)))
    heart = Image.new("L", (big, big), 0)
    ImageDraw.Draw(heart).polygon(points, fill=255)
    pulse = [(0.14, 0.50), (0.36, 0.50), (0.42, 0.42), (0.49, 0.63), (0.56, 0.34), (0.62, 0.50), (0.86, 0.50)]
    draw = ImageDraw.Draw(heart)
    line = [(big * x, big * y) for x, y in pulse]
    draw.line(line, fill=0, width=int(big * 0.034), joint="curve")

    glow = heart.filter(ImageFilter.GaussianBlur(big * 0.035)).point(lambda v: int(v * 0.55))
    back.paste((70, 230, 165), (0, 0), glow)
    back.paste((236, 255, 247), (0, 0), heart)
    return back.resize((size, size), Image.LANCZOS)


def write_set(directory, images, files):
    os.makedirs(directory, exist_ok=True)
    for name, image in files.items():
        image.save(os.path.join(directory, name), optimize=True)
    with open(os.path.join(directory, "Contents.json"), "w") as handle:
        json.dump({"images": images, "info": {"author": "xcode", "version": 1}}, handle, indent=2)
        handle.write("\n")


def catalog(platform_dir):
    assets = os.path.join(ROOT, "Apps", platform_dir, "Assets.xcassets")
    os.makedirs(assets, exist_ok=True)
    with open(os.path.join(assets, "Contents.json"), "w") as handle:
        json.dump({"info": {"author": "xcode", "version": 1}}, handle, indent=2)
        handle.write("\n")
    return os.path.join(assets, "AppIcon.appiconset")


def main():
    if not os.path.exists(SOURCE):
        sys.exit(f"missing {SOURCE}")

    master = mac_master()
    files, images = {}, []
    for points in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            pixels = points * scale
            name = f"icon-{pixels}.png"
            files[name] = master.resize((pixels, pixels), Image.LANCZOS)
            images.append({
                "idiom": "mac", "size": f"{points}x{points}", "scale": f"{scale}x", "filename": name,
            })
    write_set(catalog("macOS"), images, files)

    square = artwork(1024)  # RGB: these platforms reject transparency
    for platform_dir, platform in (("iOS", "ios"), ("watchOS", "watchos")):
        write_set(
            catalog(platform_dir),
            [{"idiom": "universal", "platform": platform, "size": "1024x1024", "filename": "icon-1024.png"}],
            {"icon-1024.png": square})

    health = health_artwork(1024)
    for platform_dir, platform in (("Health/iOS", "ios"), ("Health/Watch", "watchos")):
        write_set(
            catalog(platform_dir),
            [{"idiom": "universal", "platform": platform, "size": "1024x1024", "filename": "icon-1024.png"}],
            {"icon-1024.png": health})

    # A copy to look at.
    master.save(os.path.join(ROOT, "design", "icon-macos-preview.png"), optimize=True)
    print("icons written")


if __name__ == "__main__":
    main()

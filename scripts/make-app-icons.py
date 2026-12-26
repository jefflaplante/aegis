#!/usr/bin/env python3
"""Builds the app icons from a render of the avatar.

Input:  design/avatar-source.png, the avatar on its dark backdrop. It comes
        from the app's own renderer:
            AEGIS_SNAPSHOT_DIR=out swift test --package-path Packages/AegisShared \
                --filter AvatarSnapshotTests
        (out/avatar-thinking.png), so the icon is the real avatar.
Output: the AppIcon sets under Apps/{macOS,iOS,watchOS}/Assets.xcassets,
        and Aegis Health's under Apps/Health/{iOS,Watch}: the same avatar,
        dimmed, behind a dumbbell.

macOS draws icons as given, so its icon is the artwork inside a rounded
square with the standard margin. iOS and watchOS mask the icon themselves,
so theirs is a full square with no transparency.

Needs Pillow:  pip install pillow
"""
import json
import os
import sys

from PIL import Image, ImageChops, ImageDraw, ImageFilter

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
    """Aegis Health's icon: the same avatar, dimmed, behind a dumbbell.

    The dumbbell is drawn here: Apple's licence keeps SF Symbols, which the
    app uses for Training, out of app icons.
    """
    big = size * 2
    night = (5, 7, 18)
    # Darker, and red and green more than blue: grey lines would look dusty.
    dim = [channel.point(lambda v, k=k: int(v * k)) for channel, k in zip(artwork(big).split(), (0.42, 0.46, 0.64))]
    back = Image.merge("RGB", dim)

    # The bar, then on each side a tall plate and a shorter one outside it.
    bell = Image.new("L", (big, big), 0)
    draw = ImageDraw.Draw(bell)

    def bar(x0, x1, half, radius):
        draw.rounded_rectangle(
            (big * x0, big * (0.5 - half), big * x1, big * (0.5 + half)), radius=big * radius, fill=255)

    bar(0.12, 0.88, 0.030, 0.030)
    for side in (-1, 1):
        for near, far, half in ((0.150, 0.236, 0.205), (0.254, 0.326, 0.135)):
            a, b = sorted((0.5 + side * near, 0.5 + side * far))
            bar(a, b, half, 0.030)

    # A dark halo parts it from the avatar's lines, then a glow in its blue.
    halo = bell.filter(ImageFilter.GaussianBlur(big * 0.045)).point(lambda v: int(v * 0.80))
    back.paste(night, (0, 0), halo)
    glow = bell.filter(ImageFilter.GaussianBlur(big * 0.022)).point(lambda v: int(v * 0.50))
    back.paste((110, 135, 255), (0, 0), glow)
    back.paste((240, 243, 255), (0, 0), bell)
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

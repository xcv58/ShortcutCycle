#!/usr/bin/env python3
import argparse
import json
from pathlib import Path


PROJECT_ROOT = Path(__file__).resolve().parents[1]
SCREENSHOTS_DIR = PROJECT_ROOT / "ShortcutCycle/App Store Connect Assets/Screenshots"
ICON_PATH = PROJECT_ROOT / "ShortcutCycle/ShortcutCycle/Assets.xcassets/AppIcon.appiconset/1024.png"
OUTPUT_DIR = PROJECT_ROOT / "docs/assets/images"

FILES_TO_PROCESS = {
    "HUD Light.png": "hud-light",
    "HUD-Grid Light.png": "hud-grid-light",
    "HUD Dark.png": "hud-dark",
    "HUD-Grid Dark.png": "hud-grid-dark",
    "General Light.png": "general-light",
    "General Dark.png": "general-dark",
    "Group Light.png": "group-light",
    "Group Dark.png": "group-dark",
    "Menu Bar.png": "menu-bar",
    "Automatic Backups.png": "automatic-backups",
    "Automatic Backups Dark.png": "automatic-backups-dark",
}
TARGET_WIDTHS = {"": 1800, "-small": 900}
MAX_WIDTH_ICON = 160


def write_variant(original, name, size, resampling):
    variant = original.resize(size, resampling) if original.size != size else original
    filename = f"{name}.webp"
    variant.save(OUTPUT_DIR / filename, "WEBP", quality=80)
    print(f"Generated {filename} ({variant.width}x{variant.height})")


def main():
    parser = argparse.ArgumentParser(
        description="Generate responsive website WebP assets from the configured App Store screenshots and app icon.",
    )
    parser.add_argument("--list-output", action="store_true", help="List generated filenames as JSON.")
    args = parser.parse_args()
    screenshots = {SCREENSHOTS_DIR / filename: name for filename, name in FILES_TO_PROCESS.items()}
    for source in (*screenshots, ICON_PATH):
        if not source.is_file():
            parser.exit(1, f"Missing image source: {source}\n")
    if args.list_output:
        print(json.dumps([f"{name}{suffix}.webp" for name in screenshots.values() for suffix in TARGET_WIDTHS]
                         + ["app-icon.webp"]))
        return

    try:
        from PIL import Image
    except ImportError:
        parser.exit(1, "Install Pillow in your Python environment to generate website images.\n")
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    for source, name in screenshots.items():
        with Image.open(source) as original:
            for suffix, width in TARGET_WIDTHS.items():
                width = min(width, original.width)
                height = int(original.height * (width / original.width))
                write_variant(original, name + suffix, (width, height), Image.Resampling.LANCZOS)
    with Image.open(ICON_PATH) as icon:
        size = (MAX_WIDTH_ICON, MAX_WIDTH_ICON) if icon.width > MAX_WIDTH_ICON else icon.size
        write_variant(icon, "app-icon", size, Image.Resampling.LANCZOS)


if __name__ == "__main__":
    main()

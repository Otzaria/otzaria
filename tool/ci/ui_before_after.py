"""Compares two trees of golden PNGs and writes a before/after report.

  python tool/ci/ui_before_after.py --before DIR --after DIR --out DIR

DIR holds PNGs under the same relative paths (test/goldens/<widget>/goldens/<name>.png).
The out directory gets manifest.json and images/<name>.png: before | after | diff
side by side, for every changed, added or removed image.

An image within the golden tolerance (0.05%, DD-22) counts as unchanged, like
the comparator in test/goldens/golden_harness.dart.
"""
import argparse
import json
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw

TOLERANCE = 0.0005
MAX_IMAGES = 40
GAP = 12
LABEL_HEIGHT = 16


def display_name(relative):
    name = relative.with_suffix("").as_posix().removeprefix("test/goldens/")
    return name.replace("/goldens/", "/")


def collect(root):
    return {display_name(path.relative_to(root)): path
            for path in sorted(Path(root).rglob("*.png"))
            if path.parent.name == "goldens"}


def load(path):
    with Image.open(path) as image:
        return image.convert("RGBA")


def difference_mask(before, after):
    mask = Image.new("L", before.size)
    # Flutter's golden comparator reads premultiplied RGBA pixels.
    for channel in ImageChops.difference(before.convert("RGBa"), after.convert("RGBa")).split():
        mask = ImageChops.lighter(mask, channel)
    return mask.point(lambda value: 255 if value else 0)


def diff_fraction(before, after):
    """Share of differing pixels; 1.0 when the sizes differ."""
    if before.size != after.size:
        return 1.0
    mask = difference_mask(before, after)
    same = mask.histogram()[0]
    total = before.size[0] * before.size[1]
    return (total - same) / total if total else 0.0


def diff_panel(before, after):
    base = Image.new("RGBA", after.size, (255, 255, 255, 255))
    base.alpha_composite(after)
    base = Image.blend(base, Image.new("RGBA", base.size, (255, 255, 255, 255)), 0.7)
    if before.size == after.size:
        mask = difference_mask(before, after)
        base.paste(Image.new("RGBA", base.size, (255, 0, 0, 255)), mask=mask)
    return base


def composite(before, after):
    panels = [("before", before), ("after", after), ("diff", diff_panel(before, after) if before and after else None)]
    panels = [(label, image) for label, image in panels if image is not None]
    width = sum(image.size[0] for _, image in panels) + GAP * (len(panels) + 1)
    height = max(image.size[1] for _, image in panels) + LABEL_HEIGHT + GAP * 2
    sheet = Image.new("RGBA", (width, height), (255, 255, 255, 255))
    draw = ImageDraw.Draw(sheet)
    x = GAP
    for label, image in panels:
        draw.text((x, GAP // 2), label, fill=(90, 90, 90, 255))
        sheet.alpha_composite(image, (x, GAP + LABEL_HEIGHT))
        draw.rectangle((x - 1, GAP + LABEL_HEIGHT - 1, x + image.size[0], GAP + LABEL_HEIGHT + image.size[1]),
                       outline=(200, 200, 200, 255))
        x += image.size[0] + GAP
    return sheet


def build_report(before_dir, after_dir, out_dir):
    before, after = collect(before_dir), collect(after_dir)
    out = Path(out_dir)
    (out / "images").mkdir(parents=True, exist_ok=True)
    changes, unchanged = [], 0
    for name in sorted(set(before) | set(after)):
        old = load(before[name]) if name in before else None
        new = load(after[name]) if name in after else None
        if old is None:
            status, percent = "added", None
        elif new is None:
            status, percent = "removed", None
        else:
            fraction = diff_fraction(old, new)
            if fraction <= TOLERANCE:
                unchanged += 1
                continue
            status, percent = "changed", round(fraction * 100, 4)
        change = {"name": name, "status": status, "diff_percent": percent, "image": None}
        if len(changes) < MAX_IMAGES:
            image_name = name.replace("/", "__") + ".png"
            composite(old, new).save(out / "images" / image_name)
            change["image"] = image_name
        changes.append(change)
    manifest = {"changes": changes, "unchanged": unchanged,
                "truncated": any(c["image"] is None for c in changes)}
    (out / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
    return manifest


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--before", required=True)
    parser.add_argument("--after", required=True)
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    manifest = build_report(args.before, args.after, args.out)
    print(f"{len(manifest['changes'])} changed, {manifest['unchanged']} unchanged")


if __name__ == "__main__":
    main()

"""Export the Dove encyclopedia (towers, skills, creeps, and repacked atlases) for configured generations."""
from __future__ import annotations

import argparse
import hashlib
import io
import json
import math
import os
from pathlib import Path
import subprocess
from PIL import Image

from dove_source import BASE, VERSION
from prepare_map import ROOT, write

THUMB_DETECT_FRAC = 0.8
THUMB_DETECT_MAX_INSET = 14
THUMB_DETECT_MAX_SKIP = 3
THUMB_DETECT_MIN_CHANNEL = 170
THUMB_DETECT_MIN_ALPHA = 200
THUMB_SOLID_ALPHA = 210

PAGE_BTN_W = 44
PAGE_BTN_H = 42
PAGE_INNER_FRAC = (10 / 44, 9 / 42, 23 / 44, 24 / 42)
PAGE_NBR_SOURCE = "encyclopedia_pageNbr_0001"
PAGE_CLEAN_FRAME = "encyclopedia_pageNbr_clean"

THUMB_CROP_CONFIG = {
    "tower": {
        "source": "encyclopedia_tower_thumbs_0001",
        "lock": "encyclopedia_tower_thumbs_lock",
        "crop": {"top": 6, "bottom": 10, "left": 9, "right": 8},
    },
    "creep": {
        "source": "encyclopedia_creep_thumbs_0001",
        "lock": "encyclopedia_creep_thumbs_lock",
        "crop": {"top": 4, "bottom": 7, "left": 7, "right": 7},
    },
}

UI_FRAMES = [
    "encyclopedia_bg",
    "encyclopedia_frame",
    "encyclopedia_rightArt",
    "encyclopedia_rightPages_0001",
    "encyclopedia_rightPages_0002",
    "encyclopedia_rightPages_0004",
    "encyclopedia_tower_thumbs_lock",
    "encyclopedia_creep_thumbs_lock",
    *[f"encyclopedia_buttons_notxt_{i:04d}" for i in range(1, 7)],
    *[f"encyclopedia_icons_{i:04d}" for i in range(1, 8)],
]


def save_png_if_changed(image: Image.Image, target: Path) -> None:
    buf = io.BytesIO()
    image.save(buf, format="PNG", compress_level=6)
    content = buf.getvalue()
    buf.close()
    if not target.is_file() or target.read_bytes() != content:
        tmp = target.with_name(target.name + ".tmp")
        tmp.write_bytes(content)
        tmp.replace(target)


def analyze_thumb_tile(tile: Image.Image, crop_frac: dict[str, float]) -> dict:
    """Mirror Dove screen_map.lua analyze_thumb_sprite() border detection and content crop."""
    rgba = tile.convert("RGBA")
    qw, qh = rgba.size
    pixels = rgba.load()
    light = [False] * (qw * qh)
    x0, y0, x1, y1 = qw, qh, -1, -1
    for y in range(qh):
        row = y * qw
        for x in range(qw):
            r, g, b, a = pixels[x, y]
            light[row + x] = (
                a >= THUMB_DETECT_MIN_ALPHA
                and r >= THUMB_DETECT_MIN_CHANNEL
                and g >= THUMB_DETECT_MIN_CHANNEL
                and b >= THUMB_DETECT_MIN_CHANNEL
            )
            if a >= THUMB_SOLID_ALPHA:
                if x < x0:
                    x0 = x
                if y < y0:
                    y0 = y
                if x > x1:
                    x1 = x
                if y > y1:
                    y1 = y

    framed = False
    if x1 >= x0 and y1 >= y0:
        def band_fraction(direction: int, k: int) -> float:
            total = 0
            hits = 0
            if direction in (1, 2):
                y = y0 + k if direction == 1 else y1 - k
                row = y * qw
                for x in range(x0, x1 + 1):
                    total += 1
                    if light[row + x]:
                        hits += 1
            else:
                x = x0 + k if direction == 3 else x1 - k
                for y in range(y0, y1 + 1):
                    total += 1
                    if light[y * qw + x]:
                        hits += 1
            return hits / total if total > 0 else 0.0

        insets = [0, 0, 0, 0]
        for idx, direction in enumerate((1, 2, 3, 4)):
            k = 0
            skipped = 0
            while k < THUMB_DETECT_MAX_INSET and band_fraction(direction, k) < THUMB_DETECT_FRAC and skipped < THUMB_DETECT_MAX_SKIP:
                k += 1
                skipped += 1
            run = 0
            while k < THUMB_DETECT_MAX_INSET and band_fraction(direction, k) >= THUMB_DETECT_FRAC:
                run += 1
                k += 1
            insets[idx] = k if run >= 2 else 0
        framed = max(insets) >= 2

    if x1 < x0 or y1 < y0:
        bx, by, bw, bh = 0, 0, qw, qh
    elif framed:
        bx = math.floor(crop_frac["left"] * qw + 0.5)
        by = math.floor(crop_frac["top"] * qh + 0.5)
        bw = max(1, qw - bx - math.floor(crop_frac["right"] * qw + 0.5))
        bh = max(1, qh - by - math.floor(crop_frac["bottom"] * qh + 0.5))
    else:
        bx, by, bw, bh = x0, y0, x1 - x0 + 1, y1 - y0 + 1

    return {"rect": [bx, by, bw, bh], "framed": framed}


def build_clean_page_frame(tile: Image.Image) -> Image.Image:
    """Mirror Dove get_clean_page_frame(): erase inner baked digit from encyclopedia_pageNbr_0001."""
    clean = tile.convert("RGBA").resize((PAGE_BTN_W, PAGE_BTN_H), Image.Resampling.BILINEAR)
    ix = math.floor(PAGE_INNER_FRAC[0] * PAGE_BTN_W)
    iy = math.floor(PAGE_INNER_FRAC[1] * PAGE_BTN_H)
    iw = math.floor(PAGE_INNER_FRAC[2] * PAGE_BTN_W)
    ih = math.floor(PAGE_INNER_FRAC[3] * PAGE_BTN_H)
    pixels = clean.load()
    for y in range(iy, iy + ih):
        for x in range(ix, ix + iw):
            pixels[x, y] = (0, 0, 0, 0)
    return clean


def align_up(value: int, step: int = 16) -> int:
    return ((value + step - 1) // step) * step


def prepare(source: Path, love: Path, generations: list[str] | None = None) -> None:
    assert subprocess.check_output(["git", "-C", str(source), "rev-parse", "HEAD"], text=True).strip() == BASE
    assert not subprocess.check_output(["git", "-C", str(source), "status", "--porcelain"], text=True).strip()

    catalog = json.loads((ROOT / "data/campaign_content.json").read_text(encoding="utf-8"))
    enc_cfg = catalog.get("encyclopedia", {"folder": "encyclopedia", "generations": ["kr1"], "towers_per_page": 20, "creeps_per_page": 64})
    gen_list = generations or list(enc_cfg.get("generations", ["kr1"]))

    evaluated = ROOT / "output/encyclopedia_export/evaluated.json"
    evaluated.parent.mkdir(parents=True, exist_ok=True)
    env = dict(
        os.environ,
        DOVE_SOURCE_DIR=str(source),
        DOVE_EXPORT_PATH=str(evaluated),
        DOVE_ENCYCLOPEDIA_GENERATIONS=",".join(gen_list),
    )
    result = subprocess.run([str(love), str(ROOT / "tools/encyclopedia_export")], env=env, capture_output=True, timeout=120)
    if result.returncode:
        error_path = Path(str(evaluated) + ".error")
        msg = error_path.read_text(encoding="utf-8", errors="replace") if error_path.is_file() else (result.stderr + result.stdout).decode("utf-8", errors="replace")
        raise RuntimeError(msg)

    data = json.loads(evaluated.read_text(encoding="utf-8"))
    inputs = set(data.pop("inputs")) | {
        "all-desktop/screen_map.lua",
        "kr1-desktop/data/tower_data.lua",
        "kr1-desktop/data/damage_icons.lua",
        "kr1/data/tower_menus_data.lua",
        "kr1/data/slot_template.lua",
    }
    data.update(
        schema_version=1,
        reference_size=[1920, 1080],
        towers_per_page=int(enc_cfg.get("towers_per_page", 20)),
        creeps_per_page=int(enc_cfg.get("creeps_per_page", 64)),
        page_frame={
            "sprite": PAGE_CLEAN_FRAME,
            "w": PAGE_BTN_W,
            "h": PAGE_BTN_H,
            "inner": [
                math.floor(PAGE_INNER_FRAC[0] * PAGE_BTN_W),
                math.floor(PAGE_INNER_FRAC[1] * PAGE_BTN_H),
                math.floor(PAGE_INNER_FRAC[2] * PAGE_BTN_W),
                math.floor(PAGE_INNER_FRAC[3] * PAGE_BTN_H),
            ],
        },
        source={
            "version": VERSION,
            "commit": BASE,
            "inputs": {p: hashlib.sha256((source / p).read_bytes()).hexdigest() for p in sorted(inputs)},
        },
    )

    assert data["towers"] and data["creeps"]
    assert len({row["name"] for row in data["towers"]}) == len(data["towers"])
    assert len({row["template_name"] for row in data["creeps"]}) == len(data["creeps"])
    data["tower_ids"] = [row["name"] for row in data["towers"]]
    data["creep_ids"] = [row["template_name"] for row in data["creeps"]]

    assets = ROOT / "assets/kingdom_rush"
    source_groups = ["encyclopedia", "encyclopedia_creeps", "gui_common", "gui_ico"]
    atlases = {g: json.loads((assets / f"data/atlases/{g}.json").read_text(encoding="utf-8")) for g in source_groups}
    frame_group: dict[str, str] = {}
    for g, atlas in atlases.items():
        for name in (*atlas["frames"], *atlas.get("aliases", {})):
            frame_group.setdefault(name, g)

    wanted: set[str] = set(UI_FRAMES)
    tower_thumbs: set[str] = {THUMB_CROP_CONFIG["tower"]["lock"]}
    creep_thumbs: set[str] = {THUMB_CROP_CONFIG["creep"]["lock"]}

    for row in data["towers"]:
        wanted.add(row["thumbnail"])
        wanted.add(row["portrait"])
        tower_thumbs.add(row["thumbnail"])
        for variant in row["variants"]:
            for stat in variant["stats"]:
                wanted.add(stat["icon"])
            for skill in variant["skills"]:
                wanted.add(skill["icon"])

    for row in data["creeps"]:
        wanted.add(row["thumbnail"])
        wanted.add(row["portrait"])
        creep_thumbs.add(row["thumbnail"])

    missing = sorted(wanted - frame_group.keys())
    assert not missing, f"Missing encyclopedia frames in source atlases: {missing}"

    # Compute crop_frac ratios from Dove reference thumbnail sprites.
    crop_fracs: dict[str, dict[str, float]] = {}
    for kind, cfg in THUMB_CROP_CONFIG.items():
        ref_name = cfg["source"]
        ref_group = frame_group[ref_name]
        ref_canon = atlases[ref_group].get("lookup", {}).get(ref_name, ref_name)
        _, _, sqw, sqh = atlases[ref_group]["frames"][ref_canon]["region"]
        crop_fracs[kind] = {
            "top": cfg["crop"]["top"] / sqh,
            "bottom": cfg["crop"]["bottom"] / sqh,
            "left": cfg["crop"]["left"] / sqw,
            "right": cfg["crop"]["right"] / sqw,
        }

    # Resolve canonical entries and gather packing items.
    canonical: dict[tuple[str, str], tuple[str, dict]] = {}
    aliases: dict[str, str] = {}
    for name in sorted(wanted):
        group = frame_group[name]
        key = atlases[group].get("lookup", {}).get(name, name)
        identity = (group, key)
        canonical.setdefault(identity, (name, atlases[group]["frames"][key]))
        aliases[name] = canonical[identity][0]

    # Load source textures once and extract tiles + thumbnail crop analysis + clean page frame.
    sheet_cache: dict[Path, Image.Image] = {}
    source_hashes: dict[str, str] = {}
    pack_items: list[tuple] = []
    thumb_crops: dict[str, dict] = {}

    def open_sheet(path: Path) -> Image.Image:
        if path not in sheet_cache:
            sheet_cache[path] = Image.open(path).convert("RGBA")
            source_hashes[path.relative_to(ROOT).as_posix()] = hashlib.sha256(path.read_bytes()).hexdigest()
        return sheet_cache[path]

    try:
        for (group, key), (name, fdef) in sorted(canonical.items()):
            tex_dir = ROOT / atlases[group]["texture_directory"].removeprefix("res://")
            img = open_sheet(tex_dir / fdef["sheet"])
            sx, sy, w, h = fdef["region"]
            left, top = math.floor(sx), math.floor(sy)
            width, height = math.ceil(sx + w) - left, math.ceil(sy + h) - top
            assert width <= 2044 and height <= 2044
            tile = img.crop((left, top, left + width, top + height))
            pack_items.append((name, group, key, fdef, tile, sx - left, sy - top, w, h))

        # Analyze every thumbnail (and lock icon) for uniform border cropping.
        for kind, names in (("tower", tower_thumbs), ("creep", creep_thumbs)):
            for tname in sorted(names):
                group = frame_group[tname]
                key = atlases[group].get("lookup", {}).get(tname, tname)
                fdef = atlases[group]["frames"][key]
                tex_dir = ROOT / atlases[group]["texture_directory"].removeprefix("res://")
                img = open_sheet(tex_dir / fdef["sheet"])
                sx, sy, w, h = fdef["region"]
                left, top = math.floor(sx), math.floor(sy)
                tile = img.crop((left, top, math.ceil(sx + w), math.ceil(sy + h)))
                thumb_crops[tname] = analyze_thumb_tile(tile, crop_fracs[kind])
                tile.close()

        # Generate the clean page-number frame (encyclopedia_pageNbr_clean).
        pg_group = frame_group[PAGE_NBR_SOURCE]
        pg_key = atlases[pg_group].get("lookup", {}).get(PAGE_NBR_SOURCE, PAGE_NBR_SOURCE)
        pg_def = atlases[pg_group]["frames"][pg_key]
        pg_dir = ROOT / atlases[pg_group]["texture_directory"].removeprefix("res://")
        pg_img = open_sheet(pg_dir / pg_def["sheet"])
        psx, psy, pw, ph = pg_def["region"]
        pg_tile = pg_img.crop((math.floor(psx), math.floor(psy), math.ceil(psx + pw), math.ceil(psy + ph)))
        clean_tile = build_clean_page_frame(pg_tile)
        pg_tile.close()
        clean_fdef = {
            "logical_size": [PAGE_BTN_W, PAGE_BTN_H],
            "original_size": [PAGE_BTN_W, PAGE_BTN_H],
            "trim": [0, 0],
            "ref_scale": 1.0,
        }
        pack_items.append((PAGE_CLEAN_FRAME, "encyclopedia_generated", PAGE_NBR_SOURCE, clean_fdef, clean_tile, 0.0, 0.0, float(PAGE_BTN_W), float(PAGE_BTN_H)))
        aliases[PAGE_CLEAN_FRAME] = PAGE_CLEAN_FRAME
    finally:
        for img in sheet_cache.values():
            img.close()

    # Shelf-pack sorted by height descending for tight page count.
    pack_items.sort(key=lambda row: (-row[4].height, -row[4].width, row[0]))
    pages_plan: list[tuple[list[tuple], int, int]] = []
    current_items: list[tuple] = []
    x = y = row_h = max_x = 0
    for item in pack_items:
        tile = item[4]
        tw, th = tile.size
        if x + tw + 4 > 2048:
            x = 0
            y += row_h
            row_h = 0
        if y + th + 4 > 2048:
            pages_plan.append((current_items, 2048, 2048))
            current_items = []
            x = y = row_h = max_x = 0
        current_items.append((item, x + 2, y + 2))
        x += tw + 4
        max_x = max(max_x, x)
        row_h = max(row_h, th + 4)
    pages_plan.append((current_items, min(2048, align_up(max(64, max_x))), min(2048, align_up(max(64, y + row_h)))))

    out = ROOT / "data" / enc_cfg.get("folder", "encyclopedia")
    out.mkdir(parents=True, exist_ok=True)
    frames: dict[str, dict] = {}
    for page_idx, (placed, pw, ph) in enumerate(pages_plan):
        canvas = Image.new("RGBA", (pw, ph))
        sheet_name = f"atlas_{page_idx}.png"
        for (name, group, key, fdef, tile, off_x, off_y, w, h), px, py in placed:
            canvas.paste(tile, (px, py))
            tile.close()
            frame = dict(fdef)
            frame.update(
                sheet=sheet_name,
                region=[px + off_x, py + off_y, w, h],
                source_group=group,
                source_frame=key,
            )
            frames[name] = frame
        save_png_if_changed(canvas, out / sheet_name)
        canvas.close()

    for stale in out.glob("atlas_*.png"):
        if int(stale.stem.split("_")[1]) >= len(pages_plan):
            stale.unlink()
            stale.with_name(stale.name + ".import").unlink(missing_ok=True)

    data["thumb_crops"] = thumb_crops

    write(
        out / "atlas.json",
        {
            "schema_version": 1,
            "group": "encyclopedia",
            "texture_directory": f"res://data/{out.name}/",
            "frames": frames,
            "lookup": aliases,
            "aliases": {k: v for k, v in aliases.items() if k != v},
        },
    )

    all_sounds = json.loads((assets / "data/sounds.json").read_text(encoding="utf-8"))
    sound_ids = ["GUIButtonCommon", "GUINotificationPaperOver"]
    sounds = {k: all_sounds[k] for k in sound_ids}
    write(out / "sounds.json", sounds)
    write(out / "definition.json", data)
    write(
        out / "catalog.json",
        {
            "schema_version": 1,
            "groups": {"encyclopedia": {"path": f"res://data/{out.name}/atlas.json"}},
            "static": {"sounds": f"res://data/{out.name}/sounds.json"},
            "audio_directory": "res://assets/kingdom_rush/kr1-desktop/sounds/files/",
        },
    )

    resources = [f"res://data/{out.name}/atlas_{i}.png" for i in range(len(pages_plan))]
    resources += sorted({"res://assets/kingdom_rush/kr1-desktop/sounds/files/" + f for s in sounds.values() for f in s["files"]})
    resources += [
        "res://scripts/map/encyclopedia_room.gd",
        "res://scripts/services/encyclopedia_loader.gd",
    ]
    write(
        out / "manifest.json",
        {
            "schema_version": 1,
            "source": data["source"],
            "resources": resources,
            "data": [f"res://data/{out.name}/{p}.json" for p in ("definition", "catalog", "atlas", "sounds")],
            "frames": len(aliases),
            "source_texture_hashes": source_hashes,
        },
    )
    print(
        json.dumps(
            {
                "generations": data["generations"],
                "towers": len(data["towers"]),
                "creeps": len(data["creeps"]),
                "frames": len(frames),
                "pages": len(pages_plan),
                "tower_variants": sum(len(t["variants"]) for t in data["towers"]),
            },
            ensure_ascii=False,
        )
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=Path("D:/projects/KingdomRushDove"))
    parser.add_argument("--love", type=Path, default=Path("D:/王国保卫战Dove版/love.exe"))
    parser.add_argument("--generations", nargs="+", help="Override generations from campaign_content.json")
    args = parser.parse_args()
    prepare(args.source.resolve(), args.love.resolve(), args.generations)

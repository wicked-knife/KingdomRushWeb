"""Check the full roster, computed text, dependency closure and repacked pixels."""
from pathlib import Path
import hashlib
import json
import math
import re
import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from dove_hero_assets import declarations
from PIL import Image, ImageChops, ImageDraw, ImageOps

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT.parent / "KingdomRushDove"


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def verify():
    folder = ROOT / "data/heroes"
    definition, manifest, atlas = [read(folder / f"{name}.json") for name in ["definition", "manifest", "atlas"]]
    for name, digest in definition["source"]["inputs"].items():
        assert hashlib.sha256((SOURCE / name).read_bytes()).hexdigest() == digest, name
    for name, digest in manifest["source_texture_hashes"].items():
        assert hashlib.sha256((ROOT / name).read_bytes()).hexdigest() == digest, name
    for path in manifest["resources"] + manifest["data"]:
        assert (ROOT / path.removeprefix("res://")).is_file(), path
    rows = definition["heroes"]
    source_ids = [p.parent.name for p, _ in declarations(SOURCE)[1]]
    assert [h["name"] for h in rows] == definition["hero_ids"] == source_ids
    assert definition["portrait_fallbacks"] == []
    generated = manifest.get("generated_portraits", {})
    assert generated == {}, f"Expected Dove official portraits for all heroes, found generated: {list(generated)}"
    assert not list(folder.glob("portrait_hero_*.png")), "Stale generated portrait PNGs remain in data/heroes"
    for hero_id in ("hero_dwarf", "hero_vampiress", "hero_bolverk", "hero_osnir", "hero_princess", "hero_murglun", "hero_jack_o_lantern"):
        row = next(row for row in rows if row["name"] == hero_id)
        assert not row["portrait_fallback"] and row["portrait"] != row["thumbnail"] and not row["portrait"].startswith("generated_portrait_"), hero_id
    map_atlas = read(ROOT / "data/map_kr1/atlas.json")
    sounds = read(folder / "sounds.json")
    for hero in rows:
        assert hero["thumbnail"] in atlas["lookup"] and hero["portrait"] in atlas["lookup"], hero["name"]
        assert hero["map_icon"] in map_atlas["lookup"], hero["name"]
        source_row = (SOURCE / "kr1/heroes" / hero["name"] / "init.lua").read_text(encoding="utf-8")
        assert len(hero["stats"]) == 4
        avail_block = re.search(r"available\s*=\s*\{([^{}]*)\}", source_row, re.S)
        assert avail_block, hero["name"]
        mode_match = re.search(r'mode\s*=\s*"([^"]+)"', avail_block[1])
        assert mode_match, hero["name"]
        expected_avail = {"mode": mode_match[1]}
        if mode_match[1] == "level":
            expected_avail["gen"] = re.search(r'gen\s*=\s*"([^"]+)"', avail_block[1])[1]
            expected_avail["level"] = int(re.search(r"level\s*=\s*(\d+)", avail_block[1])[1])
        assert hero["available"] == expected_avail, (hero["name"], hero["available"], expected_avail)
        assert hero["title"] and hero["bio"] and hero["special"] and hero["details"]
        assert hero.get("sound") in sounds
        for text in [hero["title"], hero["bio"], hero["special"], *[v for entry in hero["details"] for v in entry.values()]]:
            assert not re.search(r"%(?:s|d|[.\d]+f)|HERO_\w+_(?:DESC|NAME|SPECIAL)", text), (hero["name"], text)
    original_atlas = read(ROOT / "assets/kingdom_rush/data/atlases/hero_room.json")
    original_dir = ROOT / original_atlas["texture_directory"].removeprefix("res://")
    originals, pages = {}, {}
    for frame in atlas["frames"].values():
        assert frame.get("source_group") != "generated_heroes"
        source_frame = original_atlas["frames"][frame["source_frame"]]
        for key in ["logical_size", "original_size", "trim", "ref_scale"]:
            assert frame[key] == source_frame[key]
        sheet_name = source_frame["sheet"]
        if sheet_name not in originals:
            originals[sheet_name] = Image.open(original_dir / sheet_name)
        original = originals[sheet_name]
        if frame["sheet"] not in pages:
            pages[frame["sheet"]] = Image.open(folder / frame["sheet"])
        page = pages[frame["sheet"]]
        sx, sy, w, h = source_frame["region"]
        dx, dy, dw, dh = frame["region"]
        assert (w, h) == (dw, dh)
        expected = original.crop((math.floor(sx), math.floor(sy), math.ceil(sx + w), math.ceil(sy + h))).convert("RGBA")
        actual = page.crop((math.floor(dx), math.floor(dy), math.ceil(dx + w), math.ceil(dy + h))).convert("RGBA")
        assert ImageChops.difference(expected, actual).getbbox() is None, frame["source_frame"]
        expected.close(); actual.close()
    for original in originals.values():
        original.close()
    for page in pages.values():
        assert page.size == (2048, 2048)
        page.close()
    report = {"passed": True, "heroes": len(rows), "skills": sum(len(h["details"]) for h in rows), "frames_pixel_verified": len(atlas["frames"]), "pages": len(pages), "generated_portraits": list(generated), "portrait_fallbacks": definition["portrait_fallbacks"], "commit": definition["source"]["commit"]}
    (ROOT / "reports/heroes_assets.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report))


if __name__ == "__main__":
    verify()

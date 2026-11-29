"""Verify Dove encyclopedia source hashes, roster parity, dynamic variants, and repacked pixels."""
from __future__ import annotations

import hashlib
import json
import math
from pathlib import Path
import re
import sys

from PIL import Image, ImageChops

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT.parent / "KingdomRushDove"


def read(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def verify() -> None:
    folder = ROOT / "data/encyclopedia"
    definition, manifest, atlas, sounds = [read(folder / f"{n}.json") for n in ("definition", "manifest", "atlas", "sounds")]
    catalog_doc = read(ROOT / "data/campaign_content.json")

    assert definition["source"]["commit"] == catalog_doc["source"]["commit"]
    assert definition["source"]["version"] == catalog_doc["source"]["version"]
    for rel, digest in definition["source"]["inputs"].items():
        assert hashlib.sha256((SOURCE / rel).read_bytes()).hexdigest() == digest, rel
    for rel, digest in manifest["source_texture_hashes"].items():
        assert hashlib.sha256((ROOT / rel).read_bytes()).hexdigest() == digest, rel
    for path in manifest["resources"] + manifest["data"]:
        assert (ROOT / path.removeprefix("res://")).is_file(), path

    # Verify KR1 tower & creep roster order against Dove source files.
    td_text = (SOURCE / "kr1-desktop/data/tower_data.lua").read_text(encoding="utf-8")
    expected_kr1_towers = [
        m.group(1)
        for m in re.finditer(r'\{name="([^"]+)"([^}]*)\}', td_text)
        if not re.search(r"from_kr\s*=", m.group(2))
    ]
    assert definition["tower_ids"] == expected_kr1_towers
    assert [row["name"] for row in definition["towers"]] == expected_kr1_towers

    ce_text = (SOURCE / "kr1/generations/kr1/encyclopedia_entries.lua").read_text(encoding="utf-8")
    expected_kr1_creeps = re.findall(r"template_name\s*=\s*'([^']+)'", ce_text)
    assert definition["creep_ids"] == expected_kr1_creeps
    assert [row["template_name"] for row in definition["creeps"]] == expected_kr1_creeps
    assert len(expected_kr1_towers) == 10 and len(expected_kr1_creeps) == 68

    assert "GUIButtonCommon" in sounds and "GUINotificationPaperOver" in sounds

    # Verify tower variants, skill metadata, and key Dove difficulty/upgrade invariants.
    towers_by_name = {row["name"]: row for row in definition["towers"]}
    for row in definition["towers"]:
        assert row["thumbnail"] in atlas["lookup"] and row["portrait"] in atlas["lookup"], row["name"]
        assert row["thumbnail"] in definition["thumb_crops"], row["name"]
        assert row["title"] and row["description"], row["name"]
        assert len(row["variant_map"]) == 28, row["name"]
        for d in range(1, 5):
            for lvl in range(7):
                idx = row["variant_map"][f"{d}:{lvl}"]
                assert 0 <= idx < len(row["variants"])
        for v in row["variants"]:
            assert len(v["stats"]) in (3, 4), row["name"]
            for st in v["stats"]:
                assert st["icon"] in atlas["lookup"] and st["text"], (row["name"], st)
            assert v["skills"], row["name"]
            for sk in v["skills"]:
                assert sk["icon"] in atlas["lookup"] and sk["title"] and sk["levels"], (row["name"], sk["id"])
                for lv in sk["levels"]:
                    assert lv["header"] and lv["text"] and lv["runs"], (row["name"], sk["id"], lv)
                    for text in (lv["header"], lv["text"], *(r["text"] for r in lv["runs"])):
                        assert "%$" not in text and "{c:" not in text and "{/c}" not in text, (row["name"], text)

    # Key Dove formula invariants across difficulty & upgrades.
    pal = towers_by_name["tower_paladin"]
    pal_l0 = pal["variants"][pal["variant_map"]["2:0"]]["stats"]
    pal_l6 = pal["variants"][pal["variant_map"]["2:6"]]["stats"]
    assert [s["text"] for s in pal_l0] == ["250", "12-18", "45", "14 秒"], pal_l0
    assert [s["text"] for s in pal_l6] == ["299", "12-18", "55", "11 秒"], pal_l6

    bfg = towers_by_name["tower_bfg"]
    bfg_l0 = bfg["variants"][bfg["variant_map"]["2:0"]]
    bfg_l4 = bfg["variants"][bfg["variant_map"]["2:4"]]
    assert bfg_l0["skills"][0]["levels"][0]["price"] == 175
    assert bfg_l4["skills"][0]["levels"][0]["price"] == 140

    tesla = towers_by_name["tower_tesla"]
    t_l0 = tesla["variants"][tesla["variant_map"]["2:0"]]["stats"]
    t_l5 = tesla["variants"][tesla["variant_map"]["2:5"]]["stats"]
    t_l6 = tesla["variants"][tesla["variant_map"]["2:6"]]["stats"]
    assert t_l0[0]["text"] == "29-53" and t_l5[0]["text"] == "72-132" and t_l6[1]["text"] == "1.98"

    # Verify creep variants across all 4 difficulties.
    creeps_by_name = {row["template_name"]: row for row in definition["creeps"]}
    for row in definition["creeps"]:
        assert row["thumbnail"] in atlas["lookup"] and row["portrait"] in atlas["lookup"], row["template_name"]
        assert row["thumbnail"] in definition["thumb_crops"], row["template_name"]
        assert row["title"] and row["description"], row["template_name"]
        for d in ("1", "2", "3", "4"):
            v = row["variants"][d]
            for key in ("hp", "dmg", "armor", "magic_armor", "speed", "lives"):
                assert isinstance(v[key], str) and v[key], (row["template_name"], d, key)
    assert creeps_by_name["enemy_goblin"]["variants"]["1"]["hp"] == "26"
    assert creeps_by_name["enemy_goblin"]["variants"]["4"]["hp"] == "40"
    assert creeps_by_name["eb_veznan"]["variants"]["1"]["hp"] == "6666"
    assert creeps_by_name["eb_veznan"]["variants"]["4"]["hp"] == "11666"

    # Pixel-exact verification of every repacked source frame + clean page frame audit.
    source_atlases = {}
    originals = {}
    pages = {}
    verified_regular = 0
    try:
        for name, frame in atlas["frames"].items():
            sheet = frame["sheet"]
            if sheet not in pages:
                pages[sheet] = Image.open(folder / sheet).convert("RGBA")
            page = pages[sheet]
            assert page.width <= 2048 and page.height <= 2048
            dx, dy, dw, dh = frame["region"]
            actual = page.crop((math.floor(dx), math.floor(dy), math.ceil(dx + dw), math.ceil(dy + dh)))

            group = frame["source_group"]
            if group == "encyclopedia_generated":
                assert name == "encyclopedia_pageNbr_clean"
                pf = definition["page_frame"]
                assert actual.size == (pf["w"], pf["h"])
                ix, iy, iw, ih = pf["inner"]
                inner_crop = actual.crop((ix, iy, ix + iw, iy + ih))
                assert inner_crop.getchannel("A").getbbox() is None, "Clean page frame interior must be transparent"
                assert actual.getchannel("A").getbbox() is not None, "Clean page frame border must remain visible"
                inner_crop.close()
                actual.close()
                continue

            if group not in source_atlases:
                source_atlases[group] = read(ROOT / f"assets/kingdom_rush/data/atlases/{group}.json")
            src_atlas = source_atlases[group]
            src_frame = src_atlas["frames"][frame["source_frame"]]
            for key in ("logical_size", "original_size", "trim", "ref_scale"):
                assert frame[key] == src_frame[key], (name, key)
            src_path = ROOT / src_atlas["texture_directory"].removeprefix("res://") / src_frame["sheet"]
            if src_path not in originals:
                originals[src_path] = Image.open(src_path).convert("RGBA")
            sx, sy, sw, sh = src_frame["region"]
            assert (sw, sh) == (dw, dh), name
            expected = originals[src_path].crop((math.floor(sx), math.floor(sy), math.ceil(sx + sw), math.ceil(sy + sh)))
            assert ImageChops.difference(expected, actual).getbbox() is None, name
            expected.close()
            actual.close()
            verified_regular += 1
    finally:
        for img in originals.values():
            img.close()
        for img in pages.values():
            img.close()

    # Verify thumb_crops bounds stay inside each thumbnail's atlas region.
    for tname, crop in definition["thumb_crops"].items():
        canon = atlas["lookup"][tname]
        _, _, rw, rh = atlas["frames"][canon]["region"]
        bx, by, bw, bh = crop["rect"]
        assert 0 <= bx and 0 <= by and bw > 0 and bh > 0 and bx + bw <= math.ceil(rw) and by + bh <= math.ceil(rh), (tname, crop, rw, rh)

    report = {
        "passed": True,
        "generations": definition["generations"],
        "towers": len(definition["towers"]),
        "creeps": len(definition["creeps"]),
        "tower_variants": sum(len(t["variants"]) for t in definition["towers"]),
        "frames_pixel_verified": verified_regular,
        "pages": len(pages),
        "thumb_crops": len(definition["thumb_crops"]),
        "commit": definition["source"]["commit"],
    }
    (ROOT / "reports/encyclopedia_assets.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report))


if __name__ == "__main__":
    verify()

"""Check hero combat bundles for source provenance, dependencies, animation frames and pixels."""
import argparse
import hashlib
import json
import math
from pathlib import Path
from PIL import Image
from dove_source import verify
from prepare_hero_combat import HERO_SPECS

ROOT = Path(__file__).resolve().parents[1]


def read(p):
    return json.loads(p.read_text(encoding="utf-8"))


def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()


def check_hero(hero_id="hero_malik"):
    source = Path("D:/projects/KingdomRushDove")
    verify(source)
    folder = ROOT / "data" / HERO_SPECS[hero_id]["folder"]
    data = read(folder / "definition.json")
    manifest = read(folder / "manifest.json")
    atlas = read(folder / "atlas.json")
    animations = read(folder / "animations.json")["animations"]
    for path, digest in data["source"]["inputs"].items():
        assert sha(source / path) == digest, (hero_id, path)
    for path, digest in manifest["source_texture_hashes"].items():
        assert sha(ROOT / path) == digest, (hero_id, path)
    for path in manifest["resources"] + manifest["data"]:
        assert (ROOT / path.removeprefix("res://")).is_file(), (hero_id, path)
    for owner, children in data["dependencies"].items():
        for child in children:
            assert child in data["templates"], (hero_id, owner, child)
    for name, animation in animations.items():
        for frame in animation["frames"]:
            assert f"{animation['prefix']}_{int(frame):04d}" in atlas["lookup"], (hero_id, name)
    for name, template in data["templates"].items():
        for sprite in template.get("render", {}).get("sprites", []):
            prefix = sprite.get("prefix", "")
            sname = sprite["name"]
            key = (prefix + "_" if prefix and not prefix.endswith("_") else prefix) + sname
            dynamic = all(f"{prefix}_{size}_{sname}" in animations or f"{prefix}_{size}" in animations for size in sprite.get("size_names", [])) if sprite.get("size_names") else False
            indexed = (prefix.endswith("_") and any(k.startswith(prefix) and k.endswith("_" + sname) for k in animations)) or (f"{sname}1" in atlas["lookup"])
            custom_freeze = bool(template.get("custom_suffixes")) and any(k.startswith(prefix + "_") for k in animations)
            assert key in animations or sname in atlas["lookup"] or dynamic or indexed or custom_freeze, (hero_id, name, key)
        ps = template.get("particle_system")
        if isinstance(ps, dict) and isinstance(ps.get("name"), str) and ps["name"]:
            assert ps["name"] in animations or ps["name"] in atlas["lookup"], (hero_id, name, ps["name"])
        for key in ["portrait", "hero_portrait"]:
            image = template.get("info", {}).get(key)
            if image:
                assert image in atlas["lookup"], (hero_id, image)
    for shared in (
        "heroPortrait_L_0001", "heroPortrait_L_0003", "heroPortrait_R_0001", "heroPortrait_R_0003", "heroPortrait_separator",
        *(f"confirm_feedback_{index:04d}" for index in range(1, 12)),
    ):
        assert shared in atlas["lookup"], (hero_id, shared)
    images, originals, groups = {}, {}, {}
    for name, frame in atlas["frames"].items():
        group = frame["source_group"]
        if group not in groups:
            groups[group] = read(ROOT / f"assets/kingdom_rush/data/atlases/{group}.json")
        old = groups[group]["frames"][frame["source_frame"]]
        for field in ["logical_size", "original_size", "trim", "ref_scale"]:
            assert frame[field] == old[field], (hero_id, name, field)
        path = ROOT / "assets/kingdom_rush/kr1-desktop/images/fullhd" / old["sheet"]
        if path not in originals:
            originals[path] = Image.open(path).convert("RGBA")
        if frame["sheet"] not in images:
            images[frame["sheet"]] = Image.open(folder / frame["sheet"]).convert("RGBA")
        ox, oy, w, h = old["region"]
        x, y = frame["region"][:2]
        width = math.ceil(ox + w) - math.floor(ox)
        height = math.ceil(oy + h) - math.floor(oy)
        a = originals[path].crop((math.floor(ox), math.floor(oy), math.floor(ox) + width, math.floor(oy) + height))
        b = images[frame["sheet"]].crop((math.floor(x), math.floor(y), math.floor(x) + width, math.floor(y) + height))
        assert a.tobytes() == b.tobytes(), (hero_id, name)
        a.close()
        b.close()
    for im in [*images.values(), *originals.values()]:
        im.close()
    hashes = {p.relative_to(ROOT).as_posix(): sha(p) for p in folder.iterdir() if p.suffix in [".json", ".png"]}
    hashes["tools/verify_hero_malik_assets.py"] = sha(Path(__file__))
    report = {
        "passed": True,
        "hero": hero_id,
        "frames": len(atlas["lookup"]),
        "canonical_frames": len(atlas["frames"]),
        "animations": len(animations),
        "templates": len(data["templates"]),
        "source_hashes": hashes,
        "browser_tested": False,
    }
    report_name = "hero_malik_assets.json" if hero_id == "hero_malik" else f"{hero_id}_assets.json"
    (ROOT / "reports" / report_name).write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print({k: v for k, v in report.items() if k != "source_hashes"})


def check():
    check_hero("hero_malik")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--hero", choices=sorted(HERO_SPECS.keys()), default="hero_malik")
    parser.add_argument("--all", action="store_true")
    args = parser.parse_args()
    targets = list(HERO_SPECS.keys()) if args.all else [args.hero]
    for hid in targets:
        check_hero(hid)

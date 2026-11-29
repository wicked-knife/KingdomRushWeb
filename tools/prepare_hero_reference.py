"""Generate independent hero oracles by executing the pinned Dove source."""
import argparse
import json
import os
import subprocess
from pathlib import Path
from dove_source import verify, provenance
from dove_hero_assets import animations as load_animations

ROOT = Path(__file__).resolve().parents[1]
SOURCE = Path("D:/projects/KingdomRushDove")

SPECS = {
    "hero_malik": {
        "script": "tools/hero_combat_export/reference.lua",
        "fixture": "tests/fixtures/hero_malik_source.json",
        "anim_prefixes": ("hero_malik_",),
        "levels": (3, 7),
        "extra_inputs": ["kr1/heroes/hero_malik/templates.lua", "kr1/heroes/hero_malik/init.lua"],
    },
    "hero_alleria": {
        "script": "tools/hero_combat_export/reference_alleria.lua",
        "fixture": "tests/fixtures/dove_hero_alleria_source.json",
        "anim_prefixes": ("hero_alleria_", "soldier_alleria_"),
        "levels": (6, 12),
        "extra_inputs": ["kr1/heroes/hero_alleria/templates.lua", "kr1/heroes/hero_alleria/init.lua", "all/scripts.lua"],
    },
}


def generate(hero_id: str) -> None:
    spec = SPECS[hero_id]
    output = ROOT / f"output/{hero_id}_reference.json"
    output.parent.mkdir(parents=True, exist_ok=True)
    animation_data, animation_inputs = load_animations(SOURCE)
    animations = animation_data["animations"]
    animation_path = ROOT / f"output/{hero_id}_reference_animations.json"
    filtered = {k: v for k, v in animations.items() if any(k.startswith(p) for p in spec["anim_prefixes"])}
    animation_path.write_text(json.dumps(filtered), encoding="utf-8")
    result = subprocess.run(
        ["D:/王国保卫战Dove版/love.exe", str(ROOT / "tools/hero_combat_export")],
        env=dict(
            os.environ,
            DOVE_SOURCE_DIR=str(SOURCE),
            DOVE_HERO_ID=hero_id,
            DOVE_EXPORT_PATH=str(output),
            DOVE_HERO_REFERENCE=str(ROOT / spec["script"]),
            DOVE_HERO_ANIMATIONS=str(animation_path),
        ),
        capture_output=True,
        timeout=45,
    )
    if result.returncode:
        err_path = Path(str(output) + ".error")
        raise RuntimeError(err_path.read_text(encoding="utf-8") if err_path.exists() else result.stderr.decode("utf-8", "ignore"))
    data = json.loads(output.read_text(encoding="utf-8"))
    inputs = [
        "kr1/heroes.lua", "kr1/hero_scripts.lua", "kr1/hero_utils.lua", "all/script_utils.lua",
        "all/utils.lua", "all/grid_a_star.lua", "all/grid_db.lua", "all/path_db.lua",
        "kr1/game_settings.lua", "kr1/data/game_animations.bin",
        *[f"kr1/generations/kr1/data/levels/level_{level:03d}_{kind}.lua" for level in spec["levels"] for kind in ("paths", "grid")],
    ]
    inputs += [p.relative_to(SOURCE).as_posix() for p in animation_inputs]
    inputs += spec["extra_inputs"]
    data["source"] = provenance(SOURCE, inputs)
    fixture = ROOT / spec["fixture"]
    fixture.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")) + "\n", encoding="utf-8")
    print(hero_id, {key: len(value) for key, value in data.items() if isinstance(value, (list, dict))})


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--hero", choices=sorted(SPECS.keys()), default="hero_malik")
    parser.add_argument("--all", action="store_true")
    args = parser.parse_args()
    verify(SOURCE)
    for hid in (["hero_malik", "hero_alleria"] if args.all else [args.hero]):
        generate(hid)

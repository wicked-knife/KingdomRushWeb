"""Export Dove's shared slot template and generation rules without accessing saves."""
from pathlib import Path
import argparse
import hashlib
import json
import os
import subprocess

ROOT = Path(__file__).resolve().parents[1]
from dove_source import BASE, VERSION
INPUTS = ["kr1/data/slot_template.lua", "kr1/game_settings.lua", "all/storage.lua",
          "all/utils.lua", "all/systems/level.lua", "all/systems/enemy.lua",
          "all/game.lua", "all-desktop/screen_map.lua",
          "kr1/generations/common.lua", "kr1/generations/registry.lua", "kr1/generations/legacy.lua",
          "kr1/generations/kr1/init.lua", "kr1/generations/kr2/init.lua",
          "kr1/generations/kr3/init.lua", "kr1/generations/kr5/init.lua",
          "kr1/generations/kr6/init.lua"]


def prepare(source, love, check=False):
    assert subprocess.check_output(["git", "-C", str(source), "rev-parse", "HEAD"], text=True).strip() == BASE
    assert not subprocess.check_output(["git", "-C", str(source), "status", "--porcelain"], text=True).strip()
    output = ROOT / "output/save_export/evaluated.json"
    output.parent.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, DOVE_SOURCE_DIR=str(source), DOVE_EXPORT_PATH=str(output))
    run = subprocess.run([str(love), str(ROOT / "tools/save_export")], env=env, capture_output=True, timeout=60)
    if run.returncode:
        raise RuntimeError(Path(str(output) + ".error").read_text(encoding="utf-8"))
    data = json.loads(output.read_text(encoding="utf-8"))
    template = data["template"]
    # Lua's empty table has no array/object distinction. Give JSON explicit types.
    for key in ("seen", "upgrades", "heroes", "levels"):
        template[key] = template[key] or {}
    normalized_levels = {}
    for gen_id, gen_levels in template["levels"].items():
        normalized_levels[str(gen_id)] = {
            str(level_key): (value or {})
            for level_key, value in (gen_levels or {}).items()
        }
    template["levels"] = normalized_levels
    normalized_upgrades = {}
    for gen_id, gen_up in template["upgrades"].items():
        gen_up = gen_up or {}
        entry = {
            "list_id": str(gen_up.get("list_id", "1")),
            "levels": dict(gen_up.get("levels") or {}),
        }
        if gen_up.get("initialized") is True:
            entry["initialized"] = True
        normalized_upgrades[str(gen_id)] = entry
    template["upgrades"] = normalized_upgrades
    template["heroes"]["selected"] = []
    # Verify Dove v3 slot schema semantics directly against all/storage.lua.
    storage = (source / "all/storage.lua").read_text(encoding="utf-8")
    assert "storage.SLOT_SCHEMA_VERSION = 3" in storage
    assert template.get("schema_version") == 3 and template.get("last_generation") == "kr1"
    data["legacy"]["gen_map"] = {"1": "kr1", "2": "kr2", "3": "kr3", "5": "kr5", "6": "kr6"}
    data.update(schema_version=3, source={"version": VERSION, "commit": BASE,
        "inputs": {p: hashlib.sha256((source / p).read_bytes()).hexdigest() for p in sorted(INPUTS)}})
    target = ROOT / "data/save/definition.json"
    if check:
        assert json.loads(target.read_text(encoding="utf-8")) == data, "Save definition differs from frozen source"
    else:
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")) + "\n", encoding="utf-8")
    print(json.dumps({"schema_version": template["schema_version"], "generations": sorted(data["generations"]),
                      "max_stars": data["max_stars"], "source_inputs": len(INPUTS),
                      "locked_towers": len(template["locked_towers"])}))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=Path("D:/projects/KingdomRushDove"))
    parser.add_argument("--love", type=Path, default=Path("D:/王国保卫战Dove版/love.exe"))
    parser.add_argument("--check", action="store_true", help="Compare with the frozen export without changing data/save")
    args = parser.parse_args()
    prepare(args.source.resolve(), args.love.resolve(), args.check)

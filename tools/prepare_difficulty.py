"""Export Dove four-tier difficulty factors and constants from the frozen source."""
from pathlib import Path
import argparse
import hashlib
import json
import os
import subprocess
from dove_source import BASE, VERSION

ROOT = Path(__file__).resolve().parents[1]
INPUTS = [
    "all/constants.lua",
    "all/difficulty.lua",
    "all/systems/level.lua",
    "all-desktop/screen_map.lua",
    "kr1/game_settings.lua",
]


def prepare(source, love, check=False):
    assert subprocess.check_output(["git", "-C", str(source), "rev-parse", "HEAD"], text=True).strip() == BASE
    assert not subprocess.check_output(["git", "-C", str(source), "status", "--porcelain"], text=True).strip()
    output = ROOT / "output/difficulty_export/evaluated.json"
    output.parent.mkdir(parents=True, exist_ok=True)
    result = subprocess.run(
        [str(love), str(ROOT / "tools/difficulty_export")],
        env=dict(os.environ, DOVE_SOURCE_DIR=str(source), DOVE_EXPORT_PATH=str(output)),
        capture_output=True,
        timeout=60,
    )
    if result.returncode:
        err_file = Path(str(output) + ".error")
        raise RuntimeError(err_file.read_text(encoding="utf-8") if err_file.exists() else result.stderr.decode("utf-8", errors="replace"))
    data = json.loads(output.read_text(encoding="utf-8"))
    assert data["difficulties"] == [1, 2, 3, 4], data["difficulties"]
    assert data["max_difficulty"] == 4, data["max_difficulty"]
    assert data["constants"]["F_FLYING"] == 128, data["constants"]
    for key, values in data["factors"].items():
        assert isinstance(values, list) and len(values) == 4, (key, values)
    locale = json.loads((ROOT / "assets/kingdom_rush/data/locale_zh-Hans.json").read_text(encoding="utf-8"))
    data["labels"] = [
        locale["LEVEL_SELECT_DIFFICULTY_CASUAL"],
        locale["LEVEL_SELECT_DIFFICULTY_NORMAL"],
        locale["LEVEL_SELECT_DIFFICULTY_VETERAN"],
        locale["LEVEL_SELECT_DIFFICULTY_IMPOSSIBLE"],
    ]
    data.update(
        schema_version=1,
        source={
            "version": VERSION,
            "commit": BASE,
            "inputs": {p: hashlib.sha256((source / p).read_bytes()).hexdigest() for p in INPUTS},
        },
    )
    target = ROOT / "data/difficulty/definition.json"
    if check:
        assert json.loads(target.read_text(encoding="utf-8")) == data
    else:
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":"), allow_nan=False) + "\n", encoding="utf-8")
    print(json.dumps({"difficulties": data["difficulties"], "labels": data["labels"], "enemy_hp_max": data["factors"]["enemy_hp_max"]}, ensure_ascii=False))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=Path("D:/projects/KingdomRushDove"))
    parser.add_argument("--love", type=Path, default=Path("D:/王国保卫战Dove版/love.exe"))
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    prepare(args.source.resolve(), args.love.resolve(), args.check)

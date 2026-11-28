"""Generate the authoritative Dove difficulty reference fixture by executing all/difficulty.lua."""
from pathlib import Path
import argparse
import json
import os
import subprocess
from dove_source import BASE

ROOT = Path(__file__).resolve().parents[1]


def prepare(source, love):
    assert subprocess.check_output(["git", "-C", str(source), "rev-parse", "HEAD"], text=True).strip() == BASE
    assert not subprocess.check_output(["git", "-C", str(source), "status", "--porcelain"], text=True).strip()
    (ROOT / "output").mkdir(parents=True, exist_ok=True)
    result = subprocess.run(
        [str(love), str(ROOT / "tools/difficulty_reference")],
        env=dict(os.environ, DOVE_SOURCE_DIR=str(source), DOVE_PROJECT=str(ROOT)),
        capture_output=True,
        timeout=60,
    )
    error = ROOT / "output/difficulty_reference.error"
    if result.returncode:
        raise RuntimeError(error.read_text(encoding="utf-8") if error.exists() else result.stderr.decode("utf-8", errors="replace"))
    error.unlink(missing_ok=True)
    fixture = json.loads((ROOT / "tests/fixtures/dove_difficulty_source.json").read_text(encoding="utf-8"))
    print(json.dumps({
        "difficulties": sorted(fixture["difficulties"].keys()),
        "templates_per_difficulty": len(fixture["difficulties"]["2"]),
        "stacked_prices": len(fixture["veteran_with_max_upgrades"]["3"]),
        "inert": fixture["unpublished_inert_targets"],
    }, ensure_ascii=False))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=Path("D:/projects/KingdomRushDove"))
    parser.add_argument("--love", type=Path, default=Path("D:/王国保卫战Dove版/love.exe"))
    args = parser.parse_args()
    prepare(args.source.resolve(), args.love.resolve())

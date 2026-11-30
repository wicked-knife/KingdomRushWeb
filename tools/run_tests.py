"""Unified parallel test runner for KingdomRushWeb (Godot headless, native window, and Python asset gates)."""
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path
import argparse
import os
import shutil
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_GODOT = Path("D:/godot/Godot_v4.7.2-stable_win64_console.exe")

QUICK_LOGIC = [
    "verify_current_dove.gd",
    "verify_dove_saves.gd",
    "verify_technology_slot_entry.gd",
    "verify_hero_room.gd",
    "verify_encyclopedia.gd",
    "verify_dual_heroes.gd",
    "verify_difficulty.gd",
]

CORE_LOGIC = QUICK_LOGIC + [
    "verify_hero_malik.gd",
    "verify_hero_motion_animation.gd",
    "verify_barrack_parity.gd",
    "verify_upgrades.gd",
    "verify_content_unification.gd",
    "verify_tower_transactions.gd",
    "verify_level06.gd",
    "verify_level07.gd",
    "verify_level08.gd",
    "verify_level09.gd",
    "verify_level10.gd",
    "verify_level11.gd",
    "verify_level12.gd",
    "verify_elite_levels.gd",
    "verify_elite_mid_levels.gd",
    "verify_gerald_elora.gd",
    "verify_ingvar_thor.gd",
]

EXTENDED_LOGIC = [
    "verify_audio_compat.gd",
    "verify_menu_bootstrap.gd",
    "verify_campaign_map.gd",
    "verify_level05.gd",
    "verify_battle_details.gd",
    "verify_battle_ui_alignment.gd",
    "verify_death_animation.gd",
    "verify_spider.gd",
    "verify_feedback.gd",
    "verify_followup.gd",
    "verify_interaction_fixes.gd",
    "verify_playtest_tools.gd",
    "verify_power_feedback.gd",
    "verify_rally_clamp.gd",
    "verify_ranged_animation.gd",
    "verify_skill_placement.gd",
    "verify_stun_overheal.gd",
    "verify_targeting_music.gd",
    "verify_victory_audio.gd",
    "verify_wave_rewards.gd",
]

EXTENDED_PY = [
    ("check_content_downloads.py", [sys.executable, str(ROOT / "tools/check_content_downloads.py")]),
]

NATIVE_VISUAL = [
    "hero_room_visual.gd",
    "encyclopedia_native.gd",
    "upgrades_native.gd",
    "dual_heroes_native.gd",
    "difficulty_native.gd",
    "loading_screen_visual.gd",
    "verify_technology_slot_entry.gd",
    "level12_visual.gd",
    "elite_levels_native.gd",
    "elite_mid_levels_native.gd",
    "gerald_elora_native.gd",
    "ingvar_thor_native.gd",
    "verify_spider.gd",
    "verify_death_animation.gd",
]

ASSET_VERIFIERS = [
    ("verify_dove_update.py", [sys.executable, str(ROOT / "tools/verify_dove_update.py")]),
    ("verify_content_catalog.py", [sys.executable, str(ROOT / "tools/verify_content_catalog.py")]),
    ("verify_upgrades_assets.py", [sys.executable, str(ROOT / "tools/verify_upgrades_assets.py")]),
    ("verify_hero_malik_assets.py", [sys.executable, str(ROOT / "tools/verify_hero_malik_assets.py"), "--all"]),
    ("verify_ending_assets.py", [sys.executable, str(ROOT / "tools/verify_ending_assets.py")]),
    ("verify_wolf_death_source.py", [sys.executable, str(ROOT / "tools/verify_wolf_death_source.py")]),
    ("verify_hero_assets.py", [sys.executable, str(ROOT / "tests/verify_hero_assets.py")]),
    ("verify_encyclopedia_assets.py", [sys.executable, str(ROOT / "tests/verify_encyclopedia_assets.py")]),
    ("verify_map_assets.py", [sys.executable, str(ROOT / "tests/verify_map_assets.py")]),
    ("test_web_packs.py", [sys.executable, str(ROOT / "tests/test_web_packs.py")]),
    ("test_asset_conversion.py", [sys.executable, str(ROOT / "tests/test_asset_conversion.py")]),
]


def resolve_godot(explicit: str | None) -> str:
    candidates = [
        explicit,
        os.environ.get("GODOT"),
        str(DEFAULT_GODOT) if DEFAULT_GODOT.is_file() else None,
        shutil.which("godot"),
        shutil.which("godot4"),
    ]
    for path in candidates:
        if path and Path(path).is_file():
            return str(Path(path))
    raise SystemExit("Godot executable not found. Pass --godot or set GODOT.")


def run_one(name: str, cmd: list[str], timeout: int) -> dict:
    started = time.perf_counter()
    try:
        proc = subprocess.run(
            cmd,
            cwd=str(ROOT),
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout,
        )
        duration = time.perf_counter() - started
        combined = (proc.stdout + "\n" + proc.stderr).strip()
        lines = [line.strip() for line in combined.splitlines() if line.strip()]
        summary = ""
        for line in reversed(lines):
            if not line.startswith("[godot_ai") and not line.startswith("Godot Engine"):
                summary = line
                break
        if proc.returncode != 0:
            err_lines = [l for l in lines if "ERROR:" in l or "SCRIPT ERROR" in l or "AssertionError" in l or "FAIL" in l]
            if err_lines:
                summary = err_lines[0]
        return {
            "name": name,
            "ok": proc.returncode == 0,
            "rc": proc.returncode,
            "duration": duration,
            "summary": summary[:110],
            "output": combined if proc.returncode != 0 else "",
        }
    except subprocess.TimeoutExpired:
        return {
            "name": name,
            "ok": False,
            "rc": -9,
            "duration": time.perf_counter() - started,
            "summary": f"TIMEOUT after {timeout}s",
            "output": f"{name} timed out after {timeout}s",
        }


def run_group(title: str, jobs: list[tuple[str, list[str]]], workers: int, timeout: int) -> tuple[list[dict], float]:
    if not jobs:
        return [], 0.0
    print(f"\n=== {title} ({len(jobs)} items, workers={workers}) ===", flush=True)
    wall_start = time.perf_counter()
    results_by_name: dict[str, dict] = {}
    if workers <= 1:
        for name, cmd in jobs:
            res = run_one(name, cmd, timeout)
            results_by_name[name] = res
            tag = "PASS" if res["ok"] else "FAIL"
            print(f"  [{tag}] {name:36s} {res['duration']:6.2f}s  {res['summary']}", flush=True)
    else:
        with ThreadPoolExecutor(max_workers=workers) as pool:
            futures = {pool.submit(run_one, name, cmd, timeout): name for name, cmd in jobs}
            for fut in as_completed(futures):
                res = fut.result()
                results_by_name[res["name"]] = res
                tag = "PASS" if res["ok"] else "FAIL"
                print(f"  [{tag}] {res['name']:36s} {res['duration']:6.2f}s  {res['summary']}", flush=True)
    wall = time.perf_counter() - wall_start
    ordered = [results_by_name[name] for name, _ in jobs]
    passed = sum(1 for r in ordered if r["ok"])
    cpu_sum = sum(r["duration"] for r in ordered)
    print(f"--- {title}: {passed}/{len(ordered)} PASS | wall={wall:.2f}s | sum={cpu_sum:.2f}s ---", flush=True)
    return ordered, wall


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--quick", action="store_true", help="Run fast core shared-mechanism headless tests")
    parser.add_argument("--logic", action="store_true", help="Run all core headless logic tests (default)")
    parser.add_argument("--extended", action="store_true", help="Run retained targeted regression tests")
    parser.add_argument("--native", action="store_true", help="Run representative native-window visual tests sequentially")
    parser.add_argument("--assets", action="store_true", help="Run Python asset/catalog/unit verifiers")
    parser.add_argument("--level-assets", action="store_true", help="Run per-level pixel asset verifiers for all registered levels")
    parser.add_argument("--all", action="store_true", help="Run --assets --logic --extended (headless full suite)")
    parser.add_argument("--workers", type=int, default=min(4, os.cpu_count() or 4), help="Parallel worker count")
    parser.add_argument("--timeout", type=int, default=180, help="Per-test timeout in seconds")
    parser.add_argument("--only", default="", help="Substring filter on test name")
    parser.add_argument("--godot", default=None, help="Path to Godot console executable")
    args = parser.parse_args()

    if args.all:
        args.assets = True
        args.logic = True
        args.extended = True
    if not any([args.quick, args.logic, args.extended, args.native, args.assets, args.level_assets]):
        args.logic = True

    needs_godot = args.quick or args.logic or args.extended or args.native
    godot = resolve_godot(args.godot) if needs_godot else ""

    def matches(name: str) -> bool:
        return not args.only or args.only.lower() in name.lower()

    def gd_headless(scripts: list[str]) -> list[tuple[str, list[str]]]:
        return [
            (s, [godot, "--headless", "--path", str(ROOT), "--script", f"res://tests/{s}"])
            for s in scripts
            if matches(s)
        ]

    def gd_native(scripts: list[str]) -> list[tuple[str, list[str]]]:
        return [
            (s, [godot, "--path", str(ROOT), "--resolution", "1280x720", "--script", f"res://tests/{s}"])
            for s in scripts
            if matches(s)
        ]

    all_results: list[dict] = []
    total_wall = 0.0

    if args.assets:
        jobs = [(n, c) for n, c in ASSET_VERIFIERS if matches(n)]
        res, wall = run_group("Assets & Python Verifiers", jobs, max(1, args.workers), args.timeout)
        all_results.extend(res)
        total_wall += wall

    if args.level_assets:
        from campaign_content import level_ids
        jobs = [
            (f"verify_level{lid:02d}_assets", [sys.executable, str(ROOT / "tools/verify_level01_assets.py"), "--level", str(lid)])
            for lid in level_ids()
            if matches(f"level{lid:02d}")
        ]
        res, wall = run_group("Per-Level Pixel Asset Verifiers", jobs, max(1, args.workers), args.timeout)
        all_results.extend(res)
        total_wall += wall

    if args.logic:
        res, wall = run_group("Core Headless Logic", gd_headless(CORE_LOGIC), max(1, args.workers), args.timeout)
        all_results.extend(res)
        total_wall += wall
    elif args.quick:
        res, wall = run_group("Quick Core Logic", gd_headless(QUICK_LOGIC), max(1, args.workers), args.timeout)
        all_results.extend(res)
        total_wall += wall

    if args.extended:
        jobs = gd_headless(EXTENDED_LOGIC) + [(n, c) for n, c in EXTENDED_PY if matches(n)]
        res, wall = run_group("Extended Regressions", jobs, max(1, args.workers), args.timeout)
        all_results.extend(res)
        total_wall += wall

    if args.native:
        res, wall = run_group("Native Window Visual", gd_native(NATIVE_VISUAL), 1, args.timeout)
        all_results.extend(res)
        total_wall += wall

    failed = [r for r in all_results if not r["ok"]]
    print(f"\n=== SUMMARY: {len(all_results) - len(failed)}/{len(all_results)} PASSED | total_wall={total_wall:.2f}s ===")
    for r in failed:
        print(f"\n--- FAILURE: {r['name']} (rc={r['rc']}) ---")
        print(r["output"][-1500:])
    return 0 if not failed else 1


if __name__ == "__main__":
    raise SystemExit(main())

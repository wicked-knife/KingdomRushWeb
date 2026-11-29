"""Export/serve the menu, KR1 map, hero room and registered campaigns with explicit manifests."""
import argparse
import functools
import http.server
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
from campaign_content import read_catalog, level_ids, combinations, export_spec, validate_definition
from upgrades_contract import validate_technology_resources
from battle_shared_atlases import load_merged_level_atlas

ROOT = Path(__file__).resolve().parents[1]
MANIFEST = ROOT / "data/menu_manifest.json"


def validate_runtime_resources(resources):
    """Reject explicit script/scene dependencies omitted from the export manifest."""
    included = set(resources)
    references = re.compile(r"[\"'](res://[^\"'\n]+\.(?:gd|tscn|tres))[\"']")
    for name in resources:
        local = ROOT / name.removeprefix("res://")
        if local.suffix not in {".gd", ".tscn", ".tres"}:
            continue
        for dependency in sorted(set(references.findall(local.read_text(encoding="utf-8")))):
            if dependency not in included:
                raise ValueError(f"Runtime dependency missing from export manifest: {name} -> {dependency}")


def resource_paths():
    manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))
    if manifest["schema_version"] != 1:
        raise ValueError("Unsupported menu manifest")
    resources = [*manifest["scenes"], *manifest["scripts"], *manifest.get("fonts", [manifest["font"]]), manifest["background"], *manifest["textures"], *manifest["audio"].values()]
    data = ["res://data/menu_manifest.json", manifest["catalog"], manifest["locale"], manifest["sounds"], manifest["font_roles"], *manifest["atlases"].values()]
    if isinstance(manifest.get("loading"), dict):
        if manifest["loading"].get("texture"):
            resources.append(manifest["loading"]["texture"])
        if manifest["loading"].get("meta"):
            data.append(manifest["loading"]["meta"])
    data.append("res://data/save/definition.json")
    data.append("res://data/upgrades/definition.json")
    data.append("res://data/difficulty/definition.json")
    content = read_catalog()
    data.append("res://data/campaign_content.json")
    for level_id in level_ids():
        entry = content["levels"][str(level_id)]
        level_name = entry["folder"]
        level = json.loads((ROOT / f"data/{level_name}/manifest.json").read_text(encoding="utf-8"))
        definition = json.loads((ROOT / f"data/{level_name}/definition.json").read_text(encoding="utf-8"))
        validate_definition(definition, export_spec(level_id))
        validate_technology_resources(definition,
            json.loads((ROOT / f"data/{level_name}/animations.json").read_text(encoding="utf-8"))["animations"],
            load_merged_level_atlas(ROOT / f"data/{level_name}"),
            json.loads((ROOT / f"data/{level_name}/sounds.json").read_text(encoding="utf-8")))
        resources += level["resources"]
        data += level["data"] + [f"res://data/{level_name}/manifest.json"]
        for bucket in level.get("shared_groups", []):
            shared = json.loads((ROOT / f"data/battle_shared/{bucket}/manifest.json").read_text(encoding="utf-8"))
            resources += shared["resources"]
            data += shared["data"] + [f"res://data/battle_shared/{bucket}/manifest.json"]
    resources += content["runtime_scripts"]
    if 12 in level_ids():
        ending = json.loads((ROOT / "data/kr1_end/manifest.json").read_text(encoding="utf-8"))
        resources += ending["resources"]
        data += ending["data"] + ["res://data/kr1_end/manifest.json"]
    resources.append("res://scripts/services/content_packs.gd")
    resources += list(content["controllers"].values())
    campaign_map = json.loads((ROOT / "data/map_kr1/manifest.json").read_text(encoding="utf-8"))
    resources += campaign_map["resources"]
    data += campaign_map["data"] + ["res://data/map_kr1/manifest.json"]
    heroes = json.loads((ROOT / "data/heroes/manifest.json").read_text(encoding="utf-8"))
    resources += heroes["resources"]
    data += heroes["data"] + ["res://data/heroes/manifest.json"]
    encyclopedia = json.loads((ROOT / "data/encyclopedia/manifest.json").read_text(encoding="utf-8"))
    resources += encyclopedia["resources"]
    data += encyclopedia["data"] + ["res://data/encyclopedia/manifest.json"]
    for entry in content.get("combat_heroes", {}).values():
        base = "res://data/" + entry["folder"] + "/"
        combat = json.loads((ROOT / base.removeprefix("res://") / "manifest.json").read_text(encoding="utf-8"))
        resources += combat["resources"]
        data += combat["data"] + [base + "manifest.json"]
    resources = list(dict.fromkeys(resources)); data = list(dict.fromkeys(data))
    for path in resources + data:
        local = (ROOT / path.removeprefix("res://")).resolve()
        if not path.startswith("res://") or not local.is_relative_to(ROOT) or not local.is_file():
            raise ValueError(f"Invalid or missing bootstrap resource: {path}")
    validate_runtime_resources(resources)
    return resources, data


def preset_text():
    resources, data = resource_paths()
    return '''; Generated by tools/web_bootstrap.py from campaign_content and resource manifests.
[preset.0]

name="Web Bootstrap"
platform="Web"
runnable=true
advanced_options=false
dedicated_server=false
custom_features=""
export_filter="resources"
export_files=PackedStringArray(%s)
include_filter=%s
exclude_filter="source_assets/*,reports/*,tests/*,tools/*,docs/*,build/*,addons/*"
export_path="build/web/index.html"
script_export_mode=2

[preset.0.options]

variant/extensions_support=false
variant/thread_support=false
vram_texture_compression/for_desktop=false
vram_texture_compression/for_mobile=false
html/custom_html_shell="res://web/shell.html"
html/canvas_resize_policy=2
html/focus_canvas_on_start=true
progressive_web_app/enabled=false
''' % (", ".join(json.dumps(p) for p in resources), json.dumps(",".join(p.removeprefix("res://") for p in data)))


def godot_path(explicit=None):
    candidates = [explicit, shutil.which("godot"), shutil.which("godot4"), "D:/godot/Godot_v4.7.2-stable_win64_console.exe"]
    executable = next((p for p in candidates if p and Path(p).is_file()), None)
    if not executable:
        raise RuntimeError("Godot not found. Pass --godot PATH.")
    version = subprocess.check_output([executable, "--version"], text=True).strip()
    if not version.startswith("4.7.2.stable"):
        raise RuntimeError(f"Expected Godot 4.7.2 stable, found {version}")
    return executable


class Handler(http.server.SimpleHTTPRequestHandler):
    extensions_map = {**http.server.SimpleHTTPRequestHandler.extensions_map, ".wasm": "application/wasm", ".pck": "application/octet-stream", ".js": "text/javascript", ".json": "application/json"}

    def end_headers(self):
        # Avoid stale local builds; no service worker or cross-origin isolation needed.
        self.send_header("Cache-Control", "public, max-age=31536000, immutable" if self.path.startswith("/packs/") else "no-cache")
        super().end_headers()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["preset", "export", "serve"])
    parser.add_argument("--godot")
    parser.add_argument("--debug", action="store_true", help="Export a debug playtest with the developer menu (F8)")
    parser.add_argument("--port", type=int, default=8060)
    parser.add_argument("--check-pack", action="store_true", help="Opt in to the isolated Godot PCK check after export; never opens a browser")
    args = parser.parse_args()
    if args.command in ("preset", "export"):
        (ROOT / "export_presets.cfg").write_text(preset_text(), encoding="utf-8")
    if args.command == "export":
        engine = godot_path(args.godot)
        from verify_dove_update import run as verify_source_transition
        from verify_content_catalog import verify as verify_catalog
        from verify_upgrades_assets import verify as verify_tech_assets
        verify_source_transition()
        if not verify_catalog():
            raise RuntimeError("Content catalog verification failed")
        verify_tech_assets()
        output = ROOT / "build/web/index.html"
        source_output = ROOT / "build/web-source/index.html"
        source_output.parent.mkdir(parents=True, exist_ok=True)
        output.parent.mkdir(parents=True, exist_ok=True)
        # Keep generated artifacts and the isolated verification project out of the editor.
        (ROOT / "build/.gdignore").touch()
        # An earlier build's verification must never be presented as this build's result.
        for name in ("pack_files.json", "export_receipt.json"):
            (output.parent / name).unlink(missing_ok=True)
        # Keep editor-only MCP autoload and plugin metadata out of exported Web builds.
        project_file = ROOT / "project.godot"
        original_project = project_file.read_bytes()
        filtered_lines = [
            line for line in original_project.decode("utf-8").splitlines(keepends=True)
            if not line.startswith("_mcp_game_helper=") and not line.startswith('enabled=PackedStringArray("res://addons/godot_ai/plugin.cfg")')
        ]
        try:
            project_file.write_text("".join(filtered_lines), encoding="utf-8")
            subprocess.run([engine, "--headless", "--path", str(ROOT), "--export-debug" if args.debug else "--export-release", "Web Bootstrap", str(source_output)], check=True)
        finally:
            project_file.write_bytes(original_project)
        for artifact in source_output.parent.iterdir():
            if artifact.suffix in {".html", ".js", ".png", ".wasm"}:
                shutil.copy2(artifact, output.parent / artifact.name)
        for web_asset in ("loading_bg.jpg", "loading_logo.png", "loading_march.png"):
            src = ROOT / "web" / web_asset
            if src.is_file():
                shutil.copy2(src, output.parent / web_asset)
        from web_packs import split_export, digest_file
        pack_index, pack_report = split_export(source_output.with_suffix(".pck"), output.parent)
        if args.check_pack:
            subprocess.run([engine, "--headless", "--path", str(ROOT), "--script", "res://tests/verify_web_pack.gd", "--", str(output.with_suffix(".pck"))], check=True)
        receipt = {
            "source": read_catalog()["source"],
            "source_transition_verified": True,
            "content_catalog_verified": True,
            "technology_assets_verified": True,
            "export_succeeded": True,
            "build_type": "debug" if args.debug else "release",
            "developer_menu": args.debug,
            "includes_kr1_map": True,
            "includes_hero_room": True,
            "includes_encyclopedia": True,
            "playable_levels": level_ids(),
            "playable_modes": sorted({row["mode"] for row in combinations()}),
            "playable_combinations": combinations(),
            "content_catalog_sha256": hashlib.sha256((ROOT / "data/campaign_content.json").read_bytes()).hexdigest(),
            "technology_scheme": "1",
            "challenge_acceptance_basis": "dove_configuration_and_functionality",
            "challenge_victory_replays_required": False,
            "pck_sha256": hashlib.sha256(output.with_suffix(".pck").read_bytes()).hexdigest(),
            "pck_isolated_check": args.check_pack,
            "packs_manifest_sha256": digest_file(output.parent / "web_packs.json"),
            "pack_report": pack_report,
            "browser_tested": False,
        }
        (output.parent / "export_receipt.json").write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf-8")
        print(f"Export complete ({'PCK checked' if args.check_pack else 'no Web validation'}): {output}")
    if args.command == "serve":
        directory = ROOT / "build/web"
        if not (directory / "index.html").is_file():
            parser.error("Run 'python tools/web_bootstrap.py export' first.")
        handler = functools.partial(Handler, directory=str(directory))
        with http.server.ThreadingHTTPServer(("127.0.0.1", args.port), handler) as server:
            print(f"Open http://127.0.0.1:{args.port}/ (Ctrl+C to stop)", flush=True)
            try:
                server.serve_forever()
            except KeyboardInterrupt:
                pass


if __name__ == "__main__":
    main()

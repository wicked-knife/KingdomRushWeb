"""Build and query deterministic cross-level shared battle atlases + per-level delta atlases."""
from __future__ import annotations

from collections import defaultdict
import hashlib
import io
import json
import math
from pathlib import Path
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
SHARED_ROOT = ROOT / "data/battle_shared"
BUCKET_ORDER = ("core", "common", "towers_adv", "theme_ice", "theme_wastelands", "theme_bandits", "theme_rotten")


def write_json(path: Path, value: object) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.is_file() and json.loads(path.read_text(encoding="utf-8")) == value:
        return
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(json.dumps(value, ensure_ascii=False, separators=(",", ":"), allow_nan=False) + "\n", encoding="utf-8")
    tmp.replace(path)


def align_up(value: int, step: int = 16) -> int:
    return ((value + step - 1) // step) * step


def bucket_for_levels(level_nums: set[int]) -> str | None:
    if len(level_nums) < 2:
        return None
    mn = min(level_nums)
    if mn == 1:
        return "core"
    if level_nums <= {10, 11, 12}:
        return "theme_wastelands"
    if level_nums <= {7, 8, 9, 13, 18, 19}:
        return "theme_ice"
    if level_nums <= {16, 17}:
        return "theme_bandits"
    if level_nums <= {15, 22}:
        return "theme_rotten"
    if mn >= 4:
        return "towers_adv"
    return "common"


def shared_group_name(bucket: str) -> str:
    return f"battle_{bucket}"


def shared_dir(bucket: str) -> Path:
    return SHARED_ROOT / bucket


def pack_atlas_dir(
    out_dir: Path,
    group_name: str,
    texture_directory: str,
    canonical_items: dict[tuple[str, str], tuple[str, dict]],
    alias_map: dict[str, str],
    assets_root: Path,
) -> tuple[dict, list[str], dict[str, str]]:
    """Tightly shelf-pack canonical frames into <=2048x2048 PNGs and write atlas.json."""
    out_dir.mkdir(parents=True, exist_ok=True)
    records = []
    for (source_group, source_frame), (canonical_name, definition) in canonical_items.items():
        sx, sy, w, h = definition["region"]
        left, top = math.floor(sx), math.floor(sy)
        width, height = math.ceil(sx + w) - left, math.ceil(sy + h) - top
        assert width <= 2044 and height <= 2044, (canonical_name, width, height)
        records.append((source_group, source_frame, canonical_name, definition, left, top, width, height))

    # Height-descending shelf packing minimizes wasted vertical space per page.
    records.sort(key=lambda row: (-row[7], -row[6], row[0], row[1], row[2]))

    pages_spec = []
    current_items = []
    x = y = row_h = max_x = 0
    for rec in records:
        width, height = rec[6], rec[7]
        if x + width + 4 > 2048:
            x = 0
            y += row_h
            row_h = 0
        if y + height + 4 > 2048:
            pages_spec.append((current_items, min(2048, align_up(max(64, max_x))), min(2048, align_up(max(64, y + row_h)))))
            current_items = []
            x = y = row_h = max_x = 0
        current_items.append((rec, x + 2, y + 2))
        x += width + 4
        max_x = max(max_x, x)
        row_h = max(row_h, height + 4)
    if current_items:
        pages_spec.append((current_items, min(2048, align_up(max(64, max_x))), min(2048, align_up(max(64, y + row_h)))))

    frames = {}
    source_hashes: dict[str, str] = {}
    sheet_cache: dict[Path, Image.Image] = {}
    media: list[str] = []
    try:
        for page_index, (placed, pw, ph) in enumerate(pages_spec):
            canvas = Image.new("RGBA", (pw, ph))
            sheet_name = f"atlas_{page_index}.png"
            for (source_group, source_frame, canonical_name, definition, left, top, width, height), px, py in placed:
                src_path = assets_root / "kr1-desktop/images/fullhd" / definition["sheet"]
                if src_path not in sheet_cache:
                    sheet_cache[src_path] = Image.open(src_path).convert("RGBA")
                    source_hashes[src_path.relative_to(ROOT).as_posix()] = hashlib.sha256(src_path.read_bytes()).hexdigest()
                tile = sheet_cache[src_path].crop((left, top, left + width, top + height))
                canvas.paste(tile, (px, py))
                tile.close()
                sx, sy, w, h = definition["region"]
                entry = dict(definition)
                entry.update(
                    sheet=sheet_name,
                    region=[px + sx - left, py + sy - top, w, h],
                    source_group=source_group,
                    source_frame=source_frame,
                )
                frames[canonical_name] = entry
            encoded = io.BytesIO()
            canvas.save(encoded, format="PNG", compress_level=6)
            canvas.close()
            content = encoded.getvalue()
            encoded.close()
            target = out_dir / sheet_name
            if not target.exists() or content != target.read_bytes():
                tmp = out_dir / f"{sheet_name}.tmp"
                tmp.write_bytes(content)
                tmp.replace(target)
            media.append(f"{texture_directory}{sheet_name}")
    finally:
        for image in sheet_cache.values():
            image.close()

    for stale in out_dir.glob("atlas_*.png"):
        if int(stale.stem.split("_")[1]) >= len(pages_spec):
            stale.unlink()
            stale.with_name(stale.name + ".import").unlink(missing_ok=True)

    sorted_frames = {k: frames[k] for k in sorted(frames)}
    sorted_lookup = {k: alias_map[k] for k in sorted(alias_map)}
    atlas_doc = {
        "schema_version": 1,
        "group": group_name,
        "texture_directory": texture_directory,
        "frames": sorted_frames,
        "lookup": sorted_lookup,
        "aliases": {k: v for k, v in sorted_lookup.items() if k != v},
    }
    write_json(out_dir / "atlas.json", atlas_doc)
    return atlas_doc, media, source_hashes


def build_shared_and_delta(level_plans: list[dict], assets_root: Path) -> dict[int, dict]:
    """Partition multi-level canonical frames into shared buckets and pack shared + delta atlases."""
    # Detect polymorphic aliases (same alias resolving to different Dove source frames across levels).
    alias_identities: dict[str, set[tuple[str, str]]] = defaultdict(set)
    identity_levels: dict[tuple[str, str], set[int]] = defaultdict(set)
    identity_defs: dict[tuple[str, str], dict] = {}
    identity_aliases: dict[tuple[str, str], set[str]] = defaultdict(set)

    for plan in level_plans:
        level_id = plan["level_id"]
        canon_by_name = {cname: ident for ident, (cname, _) in plan["canonical"].items()}
        for ident, (_, fdef) in plan["canonical"].items():
            identity_levels[ident].add(level_id)
            identity_defs.setdefault(ident, fdef)
        for alias, cname in plan["aliases"].items():
            ident = canon_by_name[cname]
            alias_identities[alias].add(ident)
            identity_aliases[ident].add(alias)

    polymorphic_identities = {ident for idents in alias_identities.values() if len(idents) > 1 for ident in idents}

    # Assign each shared identity to its deterministic bucket.
    bucket_canonical: dict[str, dict[tuple[str, str], tuple[str, dict]]] = {b: {} for b in BUCKET_ORDER}
    bucket_aliases: dict[str, dict[str, str]] = {b: {} for b in BUCKET_ORDER}
    bucket_levels: dict[str, set[int]] = {b: set() for b in BUCKET_ORDER}
    identity_bucket: dict[tuple[str, str], str] = {}

    for ident, levels in sorted(identity_levels.items()):
        if ident in polymorphic_identities:
            continue
        bucket = bucket_for_levels(levels)
        if bucket is None:
            continue
        identity_bucket[ident] = bucket
        bucket_levels[bucket].update(levels)
        aliases = sorted(identity_aliases[ident])
        canonical_name = ident[1] if ident[1] in aliases else aliases[0]
        bucket_canonical[bucket][ident] = (canonical_name, identity_defs[ident])
        for alias in aliases:
            bucket_aliases[bucket][alias] = canonical_name

    # Pack each non-empty shared bucket and write its manifest.
    source_meta = {
        "version": level_plans[0]["source"]["version"],
        "commit": level_plans[0]["source"]["commit"],
    }
    shared_manifests: dict[str, dict] = {}
    for bucket in BUCKET_ORDER:
        if not bucket_canonical[bucket]:
            continue
        out_dir = shared_dir(bucket)
        tex_dir = f"res://data/battle_shared/{bucket}/"
        group = shared_group_name(bucket)
        atlas_doc, media, src_hashes = pack_atlas_dir(
            out_dir, group, tex_dir, bucket_canonical[bucket], bucket_aliases[bucket], assets_root
        )
        manifest = {
            "schema_version": 1,
            "bucket": bucket,
            "group": group,
            "source": source_meta,
            "levels": sorted(bucket_levels[bucket]),
            "resources": media,
            "data": [f"{tex_dir}atlas.json"],
            "frames": len(atlas_doc["lookup"]),
            "canonical_frames": len(atlas_doc["frames"]),
            "source_texture_hashes": src_hashes,
        }
        write_json(out_dir / "manifest.json", manifest)
        shared_manifests[bucket] = manifest

    # Pack each level's delta frames (only frames not covered by shared buckets).
    results: dict[int, dict] = {}
    for plan in level_plans:
        level_id = plan["level_id"]
        level_name = plan["level_name"]
        out_dir = plan["out_dir"]
        tex_dir = f"res://data/{level_name}/"
        canon_by_name = {cname: ident for ident, (cname, _) in plan["canonical"].items()}

        used_buckets: set[str] = set()
        delta_canonical: dict[tuple[str, str], tuple[str, dict]] = {}
        delta_aliases: dict[str, str] = {}

        for ident, pair in plan["canonical"].items():
            bucket = identity_bucket.get(ident)
            if bucket is not None:
                used_buckets.add(bucket)
            else:
                delta_canonical[ident] = pair

        for alias, cname in plan["aliases"].items():
            ident = canon_by_name[cname]
            if ident in delta_canonical:
                delta_aliases[alias] = delta_canonical[ident][0]

        atlas_doc, media, src_hashes = pack_atlas_dir(
            out_dir, level_name, tex_dir, delta_canonical, delta_aliases, assets_root
        )
        ordered_buckets = [b for b in BUCKET_ORDER if b in used_buckets]
        results[level_id] = {
            "shared_groups": ordered_buckets,
            "media": media,
            "source_texture_hashes": src_hashes,
            "delta_frames": len(atlas_doc["lookup"]),
            "total_frames": len(plan["aliases"]),
        }
    return results


def pack_single_level_with_shared(plan: dict, assets_root: Path) -> dict:
    """Pack a single level against already-built data/battle_shared buckets without rewriting shared PNGs."""
    # Build lookup of already-published shared identities -> bucket & available aliases.
    shared_ident_map: dict[tuple[str, str], tuple[str, set[str]]] = {}
    for bucket in BUCKET_ORDER:
        atlas_path = shared_dir(bucket) / "atlas.json"
        if not atlas_path.is_file():
            continue
        doc = json.loads(atlas_path.read_text(encoding="utf-8"))
        canon_aliases: dict[str, set[str]] = defaultdict(set)
        for alias, canon in doc["lookup"].items():
            canon_aliases[canon].add(alias)
        for canon, fdef in doc["frames"].items():
            ident = (fdef["source_group"], fdef["source_frame"])
            shared_ident_map[ident] = (bucket, canon_aliases[canon])

    canon_by_name = {cname: ident for ident, (cname, _) in plan["canonical"].items()}
    needed_aliases_by_ident: dict[tuple[str, str], set[str]] = defaultdict(set)
    for alias, cname in plan["aliases"].items():
        needed_aliases_by_ident[canon_by_name[cname]].add(alias)

    used_buckets: set[str] = set()
    delta_canonical: dict[tuple[str, str], tuple[str, dict]] = {}
    delta_aliases: dict[str, str] = {}

    for ident, pair in plan["canonical"].items():
        shared = shared_ident_map.get(ident)
        if shared is not None and needed_aliases_by_ident[ident] <= shared[1]:
            used_buckets.add(shared[0])
        else:
            delta_canonical[ident] = pair

    for alias, cname in plan["aliases"].items():
        ident = canon_by_name[cname]
        if ident in delta_canonical:
            delta_aliases[alias] = delta_canonical[ident][0]

    level_name = plan["level_name"]
    out_dir = plan["out_dir"]
    tex_dir = f"res://data/{level_name}/"
    atlas_doc, media, src_hashes = pack_atlas_dir(
        out_dir, level_name, tex_dir, delta_canonical, delta_aliases, assets_root
    )
    ordered_buckets = [b for b in BUCKET_ORDER if b in used_buckets]
    return {
        "shared_groups": ordered_buckets,
        "media": media,
        "source_texture_hashes": src_hashes,
        "delta_frames": len(atlas_doc["lookup"]),
        "total_frames": len(plan["aliases"]),
    }


def load_merged_level_atlas(level_folder: Path) -> dict:
    """Return the complete logical atlas (level delta + declared shared groups) for verification tools."""
    level_folder = Path(level_folder)
    manifest = json.loads((level_folder / "manifest.json").read_text(encoding="utf-8"))
    local = json.loads((level_folder / "atlas.json").read_text(encoding="utf-8"))
    frames: dict[str, dict] = {}
    lookup: dict[str, str] = {}
    frame_dirs: dict[str, Path] = {}
    shared_groups = list(manifest.get("shared_groups", []))

    # Load shared fallbacks first, then overlay level-local entries so local overrides win.
    for bucket in shared_groups:
        sdir = shared_dir(bucket)
        sdoc = json.loads((sdir / "atlas.json").read_text(encoding="utf-8"))
        for cname, fdef in sdoc["frames"].items():
            frames[cname] = fdef
            frame_dirs[cname] = sdir
        for alias, cname in sdoc["lookup"].items():
            lookup[alias] = cname

    for cname, fdef in local["frames"].items():
        frames[cname] = fdef
        frame_dirs[cname] = level_folder
    for alias, cname in local["lookup"].items():
        lookup[alias] = cname

    return {
        "schema_version": local.get("schema_version", 1),
        "group": local.get("group", level_folder.name),
        "texture_directory": local.get("texture_directory", ""),
        "frames": frames,
        "lookup": lookup,
        "aliases": {k: v for k, v in lookup.items() if k != v},
        "frame_dirs": frame_dirs,
        "shared_groups": shared_groups,
        "local": local,
    }

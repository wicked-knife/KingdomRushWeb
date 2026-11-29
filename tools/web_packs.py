"""Split a Godot 4.7.2 PCK with shared-pack coalescing and export-time JSON compression.

Identical payloads share one physical offset, including when their original
imported resource names differ. Shared packs are grouped by their consumers,
tiny shared groups are coalesced without breaking screen isolation, and large
runtime JSON files are slimmed (atlas provenance) and gzip-compressed in PCKs.
"""
from __future__ import annotations

import collections
from dataclasses import dataclass
import gzip
import hashlib
import json
from pathlib import Path
import re
import struct

ROOT = Path(__file__).resolve().parents[1]
LIMIT = 24 * 1024 * 1024
SMALL_GROUP_LIMIT = 256 * 1024
COALESCE_BUCKET_LIMIT = 512 * 1024
JSON_COMPRESS_MIN_BYTES = 16 * 1024
INDEX = "data/web_packs.json"
HEADER_SIZE = 112
SCREEN_SCOPES = ("map", "heroes", "encyclopedia", "kr1_end")
PLAIN_JSON_PATHS = frozenset({
    "data/web_packs.json",
    "data/menu_manifest.json",
    "data/campaign_content.json",
})
ATLAS_STRIP_TOP_KEYS = frozenset({"aliases"})
ATLAS_STRIP_FRAME_KEYS = frozenset({
    "source_region",
    "declared_texture_size",
    "source_group",
    "source_frame",
})


def digest_file(path):
    with Path(path).open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def encoded_json(value):
    return (json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":")) + "\n").encode()


def aligned(value, alignment=16):
    return (value + alignment - 1) // alignment * alignment


def is_atlas_json(name):
    return name.endswith("/atlas.json")


def should_compress_json(name, size):
    if not name.endswith(".json") or size < JSON_COMPRESS_MIN_BYTES:
        return False
    if name in PLAIN_JSON_PATHS or name.endswith("/manifest.json") or name.endswith("/catalog.json"):
        return False
    return True


def slim_atlas_payload(raw):
    try:
        doc = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        return raw
    if not isinstance(doc, dict) or not isinstance(doc.get("frames"), dict):
        return raw
    slimmed = {k: v for k, v in doc.items() if k not in ATLAS_STRIP_TOP_KEYS}
    slimmed["frames"] = {
        name: ({fk: fv for fk, fv in frame.items() if fk not in ATLAS_STRIP_FRAME_KEYS} if isinstance(frame, dict) else frame)
        for name, frame in doc["frames"].items()
    }
    return encoded_json(slimmed)


def _read_entry_bytes(stream, entry):
    if entry.data is not None:
        return entry.data
    stream.seek(entry.offset)
    data = stream.read(entry.size)
    if len(data) != entry.size:
        raise ValueError("Unexpected end of source PCK: " + entry.name)
    return data


def optimize_export_entry(stream, entry):
    """Slim atlas provenance and deterministically gzip eligible JSON entries for Web PCKs."""
    name = entry.name
    if not name.endswith(".json"):
        return entry
    atlas = is_atlas_json(name)
    if not atlas and not should_compress_json(name, entry.size):
        return entry
    raw = _read_entry_bytes(stream, entry)
    payload = slim_atlas_payload(raw) if atlas else raw
    target_name = name
    if should_compress_json(name, len(payload)):
        compressed = gzip.compress(payload, compresslevel=9, mtime=0)
        if len(compressed) < len(payload):
            payload = compressed
            target_name = name + ".gz"
    if target_name == name and payload == raw:
        return entry
    return Entry(
        target_name,
        0,
        len(payload),
        hashlib.md5(payload).digest(),
        hashlib.sha256(payload).hexdigest(),
        payload,
    )


@dataclass
class Entry:
    name: str
    offset: int
    size: int
    md5: bytes
    sha256: str
    data: bytes | None = None


def read_pack(path):
    """Reject unsupported/encrypted/patch packs instead of silently corrupting them."""
    entries = []
    with Path(path).open("rb") as stream:
        header = stream.read(40)
        if len(header) != 40:
            raise ValueError("Truncated PCK header")
        magic, version, major, minor, patch, flags, base, directory = struct.unpack("<6I2Q", header)
        if (magic, version, major, minor, patch, flags) != (0x43504447, 4, 4, 7, 2, 2):
            raise ValueError("Expected an unencrypted Godot 4.7.2 PCK v4")
        length = Path(path).stat().st_size
        if not HEADER_SIZE <= base <= directory < length:
            raise ValueError("Invalid PCK bounds")
        stream.seek(directory)
        count = struct.unpack("<I", stream.read(4))[0]
        names = set()
        for _ in range(count):
            name_size = struct.unpack("<I", stream.read(4))[0]
            if not 0 < name_size <= 16384:
                raise ValueError("Invalid PCK path size")
            name = stream.read(name_size).rstrip(b"\0").decode("utf-8")
            offset, size = struct.unpack("<QQ", stream.read(16))
            md5 = stream.read(16)
            file_flags = struct.unpack("<I", stream.read(4))[0]
            if file_flags or name in names or name.startswith("/") or ".." in name.split("/") or offset + base + size > directory:
                raise ValueError("Unsupported or invalid PCK entry: " + name)
            names.add(name)
            entries.append(Entry(name, offset + base, size, md5, ""))
        for entry in entries:
            stream.seek(entry.offset)
            sha = hashlib.sha256()
            md5 = hashlib.md5()
            remaining = entry.size
            while remaining:
                block = stream.read(min(1024 * 1024, remaining))
                if not block:
                    raise ValueError("Truncated resource: " + entry.name)
                sha.update(block)
                md5.update(block)
                remaining -= len(block)
            if md5.digest() != entry.md5:
                raise ValueError("Resource checksum mismatch: " + entry.name)
            entry.sha256 = sha.hexdigest()
    return entries


def resource_owners():
    owners = collections.defaultdict(set)

    def add(path, bundle):
        owners[path.removeprefix("res://")].add(bundle)

    def manifest(folder, bundle):
        value = json.loads((ROOT / folder / "manifest.json").read_text(encoding="utf-8"))
        for path in value["resources"] + value["data"]:
            add(path, bundle)
        add("res://" + folder + "/manifest.json", bundle)
        return value

    menu = json.loads((ROOT / "data/menu_manifest.json").read_text(encoding="utf-8"))
    for key in ("scenes", "scripts", "fonts", "textures"):
        for path in menu.get(key, []):
            add(path, "boot")
    for path in [menu["font"], menu["background"], menu["catalog"], menu["locale"], menu["sounds"], menu["font_roles"], *menu["atlases"].values(), *menu["audio"].values()]:
        add(path, "boot")
    if isinstance(menu.get("loading"), dict):
        for path in menu["loading"].values():
            add(path, "boot")
    content = json.loads((ROOT / "data/campaign_content.json").read_text(encoding="utf-8"))
    manifest("data/map_kr1", "map")
    manifest("data/heroes", "heroes")
    manifest("data/encyclopedia", "encyclopedia")
    if "12" in content["levels"]:manifest("data/kr1_end", "kr1_end")
    for key, row in content["levels"].items():
        bundle = "level%02d" % int(key)
        level_manifest = manifest("data/" + row["folder"], bundle)
        for bucket in level_manifest.get("shared_groups", []):
            manifest("data/battle_shared/" + bucket, bundle)
    for key, row in content.get("combat_heroes", {}).items():
        manifest("data/" + row["folder"], "hero:" + key)
    # Save-slot previews need these definitions before opening the map or room.
    for path in ("data/map_kr1/definition.json", "data/heroes/definition.json"):
        owners[path] = {"boot"}
    return owners, content


def classify(source, entries):
    owners, content = resource_owners()
    imported = collections.defaultdict(set)
    blobs = {}
    with Path(source).open("rb") as stream:
        for entry in entries:
            if not entry.name.endswith(".import"):
                continue
            stream.seek(entry.offset)
            descriptor = stream.read(entry.size).decode("utf-8")
            for target in re.findall(r'res://([^"\n]+)', descriptor):
                if target.startswith(".godot/imported/"):
                    imported[target].update(owners.get(entry.name[:-7], {"boot"}))
        for entry in entries:
            original = entry.name[:-7] if entry.name.endswith(".import") else entry.name
            consumers = imported.get(entry.name, owners.get(original, {"boot"}))
            export_entry = optimize_export_entry(stream, entry)
            blob = blobs.setdefault((export_entry.size, export_entry.sha256), {"entries": [], "consumers": set()})
            blob["entries"].append(export_entry)
            blob["consumers"].update(consumers)
    groups = collections.defaultdict(list)
    for blob in blobs.values():
        consumers = blob["consumers"]
        key = ("boot",) if "boot" in consumers else tuple(sorted(consumers))
        blob["entries"].sort(key=lambda e: e.name)
        groups[key].append(blob)
    for group in groups.values():
        group.sort(key=lambda b: b["entries"][0].name)
    return _coalesce_small_groups(groups), content


def _coalesce_small_groups(groups):
    """Merge tiny multi-consumer shared groups without breaking boot/screen/level isolation."""
    merged = {key: list(blobs) for key, blobs in groups.items()}
    if SMALL_GROUP_LIMIT <= 0:
        return merged

    # Phase 1: fold tiny shared groups into their tightest strict superset within the same screen scopes.
    changed = True
    while changed:
        changed = False
        candidates = sorted(
            (k for k in merged if k != ("boot",) and len(k) >= 2 and pack_size(merged[k]) < SMALL_GROUP_LIMIT),
            key=lambda k: (len(k), k),
        )
        for src in candidates:
            if src not in merged or pack_size(merged[src]) >= SMALL_GROUP_LIMIT:
                continue
            src_set = set(src)
            targets = []
            for dst, dst_blobs in merged.items():
                if dst == ("boot",) or dst == src or len(dst) < 2:
                    continue
                if not (src_set < set(dst)):
                    continue
                if any((scope not in src_set) and (scope in dst) for scope in SCREEN_SCOPES):
                    continue
                is_small = 0 if pack_size(dst_blobs) >= SMALL_GROUP_LIMIT else 1
                over_limit = 0 if pack_size(dst_blobs + merged[src]) <= LIMIT else 1
                targets.append((is_small, over_limit, len(dst), dst))
            if not targets:
                continue
            _, _, _, best = min(targets)
            merged[best].extend(merged.pop(src))
            merged[best].sort(key=lambda b: b["entries"][0].name)
            changed = True
            break

    # Phase 2: bin-pack remaining tiny shared groups by primary screen scope
    # (map-shared together, hero-shared together, battle-shared together) so map never absorbs non-map groups.
    buckets = collections.defaultdict(list)
    for key in sorted(merged, key=lambda k: (len(k), k)):
        if key == ("boot",) or len(key) < 2:
            continue
        if pack_size(merged[key]) < SMALL_GROUP_LIMIT:
            scope = next((s for s in SCREEN_SCOPES if s in key), "battle")
            buckets[scope].append(key)
    cap = min(COALESCE_BUCKET_LIMIT, LIMIT)
    for keys in buckets.values():
        if len(keys) < 2:
            continue
        bins = []
        for key in keys:
            blobs = merged.pop(key)
            placed = False
            for bucket_keys, bucket_blobs in bins:
                if pack_size(bucket_blobs + blobs) <= cap:
                    bucket_keys.update(key)
                    bucket_blobs.extend(blobs)
                    placed = True
                    break
            if not placed:
                bins.append((set(key), list(blobs)))
        for bucket_keys, bucket_blobs in bins:
            target_key = tuple(sorted(bucket_keys))
            bucket_blobs.sort(key=lambda b: b["entries"][0].name)
            if target_key in merged:
                merged[target_key].extend(bucket_blobs)
                merged[target_key].sort(key=lambda b: b["entries"][0].name)
            else:
                merged[target_key] = bucket_blobs
    return merged


def pack_size(blobs):
    return HEADER_SIZE + sum(aligned(b["entries"][0].size) for b in blobs) + 4 + sum(
        40 + aligned(len(e.name.encode("utf-8")), 4) for b in blobs for e in b["entries"])


def write_pack(source, target, blobs):
    with Path(source).open("rb") as original, Path(target).open("wb") as stream:
        stream.write(struct.pack("<6I2Q", 0x43504447, 4, 4, 7, 2, 2, HEADER_SIZE, 0))
        stream.write(bytes(HEADER_SIZE - stream.tell()))
        directory = []
        for blob in blobs:
            representative = blob["entries"][0]
            offset = stream.tell() - HEADER_SIZE
            if representative.data is not None:
                stream.write(representative.data)
            else:
                original.seek(representative.offset)
                remaining = representative.size
                while remaining:
                    block = original.read(min(remaining, 1024 * 1024))
                    if not block:
                        raise ValueError("Unexpected end of source PCK")
                    stream.write(block)
                    remaining -= len(block)
            stream.write(bytes(aligned(stream.tell()) - stream.tell()))
            directory.extend((e, offset) for e in blob["entries"])
        directory_offset = stream.tell()
        stream.write(struct.pack("<I", len(directory)))
        for entry, offset in sorted(directory, key=lambda pair: pair[0].name):
            name = entry.name.encode("utf-8")
            padded = aligned(len(name), 4)
            stream.write(struct.pack("<I", padded) + name + bytes(padded - len(name)))
            stream.write(struct.pack("<QQ", offset, entry.size) + entry.md5 + struct.pack("<I", 0))
        stream.seek(32)
        stream.write(struct.pack("<Q", directory_offset))
    if Path(target).stat().st_size != pack_size(blobs):
        raise ValueError("PCK size calculation mismatch")


def verify_split(source, output, index):
    source_entries = read_pack(source)
    expected = {}
    expected_plain = {}
    json_bytes_saved = 0
    with Path(source).open("rb") as stream:
        for entry in source_entries:
            optimized = optimize_export_entry(stream, entry)
            expected[optimized.name] = optimized.sha256
            if optimized.name != entry.name or optimized.sha256 != entry.sha256:
                json_bytes_saved += entry.size - optimized.size
                raw = _read_entry_bytes(stream, entry)
                expected_plain[optimized.name] = slim_atlas_payload(raw) if is_atlas_json(entry.name) else raw
    actual = {}
    physical = {}
    compressed_count = 0
    for path in [output / "index.pck", *(output / row["url"] for row in index["packs"].values())]:
        pack_entries = read_pack(path)
        with Path(path).open("rb") as stream:
            for entry in pack_entries:
                if entry.name in actual:
                    raise ValueError("Resource is owned by multiple packs: " + entry.name)
                actual[entry.name] = entry.sha256
                location = (path.name, entry.offset)
                if entry.sha256 in physical and physical[entry.sha256] != location:
                    raise ValueError("Resource payload was not deduplicated: " + entry.name)
                physical[entry.sha256] = location
                if entry.name.endswith(".json.gz"):
                    compressed_count += 1
                    decompressed = gzip.decompress(_read_entry_bytes(stream, entry))
                    if entry.name not in expected_plain or decompressed != expected_plain[entry.name]:
                        raise ValueError("Compressed JSON round-trip mismatch: " + entry.name)
    actual.pop(INDEX)
    if actual != expected:
        raise ValueError("Split PCK resource union differs from original")
    return {
        "passed": True,
        "resource_paths": len(expected),
        "unique_payloads": len(physical) - 1,
        "json_compressed_files": compressed_count,
        "json_bytes_saved": json_bytes_saved,
    }


def split_export(source, output):
    source, output = Path(source), Path(output)
    output.mkdir(parents=True, exist_ok=True)
    (output / "packs").mkdir(exist_ok=True)
    entries = read_pack(source)
    groups, content = classify(source, entries)
    bundles = {"map": [], "heroes": [], "encyclopedia": []}
    if "12" in content["levels"]:bundles["kr1_end"] = []
    bundles.update({"level%02d" % int(key): [] for key in content["levels"]})
    bundles.update({"hero:" + key: [] for key in content.get("combat_heroes", {})})
    index = {"schema_version": 1, "engine_version": "4.7.2", "packs": {}, "bundles": bundles}
    ids = sorted(int(key) for key in content["levels"])
    index["next_levels"] = {"level%02d" % a: "level%02d" % b for a, b in zip(ids, ids[1:])}
    for consumers, group in sorted(groups.items()):
        if consumers == ("boot",):
            continue
        shards, shard = [], []
        for blob in group:
            if pack_size([blob]) > LIMIT:
                raise ValueError("Single resource exceeds deferred pack limit: " + blob["entries"][0].name)
            if shard and pack_size(shard + [blob]) > LIMIT:
                shards.append(shard)
                shard = []
            shard.append(blob)
        if shard:
            shards.append(shard)
        for shard in shards:
            temporary = output / "packs/.writing.pck"
            write_pack(source, temporary, shard)
            sha = digest_file(temporary)
            path = output / "packs" / (sha + ".pck")
            temporary.replace(path)
            index["packs"][sha] = {"url": "packs/" + path.name, "size": path.stat().st_size, "sha256": sha}
            for consumer in consumers:
                bundles[consumer].append(sha)
    index["build_id"] = hashlib.sha256(encoded_json({e.name: e.sha256 for e in entries})).hexdigest()
    raw = encoded_json(index)
    extra = Entry(INDEX, 0, len(raw), hashlib.md5(raw).digest(), hashlib.sha256(raw).hexdigest(), raw)
    boot = [*groups[("boot",)], {"entries": [extra], "consumers": {"boot"}}]
    temporary = output / "index.pck.tmp"
    write_pack(source, temporary, boot)
    temporary.replace(output / "index.pck")
    (output / "web_packs.json").write_bytes(raw)
    # Publish only referenced packs; old local builds must not inflate the upload.
    active = {sha + ".pck" for sha in index["packs"]}
    for old in (output / "packs").glob("*.pck"):
        if re.fullmatch(r"[0-9a-f]{64}\.pck", old.name) and old.name not in active:
            old.unlink()
    verification = verify_split(source, output, index)
    sizes = {key: sum(index["packs"][sha]["size"] for sha in values) for key, values in bundles.items()}
    seen = set(bundles["map"])
    incremental = {}
    for number in ids:
        key = "level%02d" % number
        incremental[key] = sum(index["packs"][sha]["size"] for sha in set(bundles[key]) - seen)
        seen.update(bundles[key])
    total = (output / "index.pck").stat().st_size + sum(row["size"] for row in index["packs"].values())
    report = {"schema_version": 1, "passed": True, "verification": verification,
              "original_bytes": source.stat().st_size, "total_bytes": total,
              "saved_bytes": source.stat().st_size - total, "boot_bytes": (output / "index.pck").stat().st_size,
              "deferred_pack_count": len(index["packs"]), "deferred_limit_bytes": LIMIT,
              "first_download_bytes": sizes, "sequential_campaign_incremental_bytes": incremental,
              "browser_tested": False}
    (output / "pack_report.json").write_bytes(encoded_json(report))
    html = output / "index.html"
    if html.exists():
        text = html.read_text(encoding="utf-8")
        text, count = re.subn(r'("index\.pck"\s*:\s*)\d+', lambda match: match[1] + str(report["boot_bytes"]), text)
        if count != 1:
            raise ValueError("Cannot update exported HTML PCK size")
        html.write_text(text, encoding="utf-8")
    return index, report


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    options = parser.parse_args()
    _, report = split_export(options.source, options.output)
    print(json.dumps(report, indent=2))

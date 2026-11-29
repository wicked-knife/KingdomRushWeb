"""Copy the installed Dove asset set and convert it without running game code.

Python 3.11+, Pillow 13.0.0. All paths are resolved relative to this file, not cwd.
The original installation is read only. Checkpoints make interrupted runs resumable.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import struct
import sys
import time
import zlib
from collections import Counter, defaultdict

from PIL import Image

SCHEMA = 1
CONVERTER = "dove-assets-1.0"
PROJECT = Path(__file__).resolve().parents[1]
DEFAULT_SOURCE = Path("D:/王国保卫战Dove版/KingdomRushDove")
DEFAULT_REFERENCE = Path("D:/projects/KingdomRushDove")
RESOURCE_ROOT = "res://assets/kingdom_rush/"
AUDIO_SILENCE_ACTION = "empty_ogg_to_silence_v1"


def digest(path: Path) -> str:
    result = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(4 * 1024 * 1024), b""):
            result.update(block)
    return result.hexdigest()


def atomic_bytes(path: Path, data: bytes):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_bytes(data)
    os.replace(tmp, path)


def json_bytes(value) -> bytes:
    return (json.dumps(value, ensure_ascii=False, allow_nan=False, separators=(",", ":")) + "\n").encode("utf-8")


def vorbis_info(path: Path):
    """Read Vorbis format/final granule without decoding or trusting file size as duration."""
    with path.open("rb") as stream:
        header = stream.read(128)
        identification = header.find(b"\x01vorbis")
        if not header.startswith(b"OggS") or identification < 0 or identification + 30 > len(header):
            return None
        channels = header[identification + 11]
        rate = struct.unpack_from("<I", header, identification + 12)[0]
        if channels == 0 or rate == 0:
            return None
        stream.seek(max(0, path.stat().st_size - 65536))
        tail = stream.read()
    page = tail.rfind(b"OggS")
    if page < 0 or page + 27 > len(tail) or not tail[page + 5] & 4:
        return None
    segments = tail[page + 26]
    end = page + 27 + segments
    if end > len(tail) or end + sum(tail[page + 27:end]) != len(tail):
        return None
    return {"channels": channels, "sample_rate": rate,
            "frames": struct.unpack_from("<Q", tail, page + 6)[0]}


def write_empty_ogg_silence(destination: Path, info: dict):
    """Keep empty source audio silent, but give Godot a decodable 10 ms waveform."""
    import soundfile as sf

    frames = max(1, info["sample_rate"] // 100)
    tmp = destination.with_name(destination.name + ".tmp")
    destination.parent.mkdir(parents=True, exist_ok=True)
    with sf.SoundFile(tmp, "w", samplerate=info["sample_rate"], channels=info["channels"],
                      format="OGG", subtype="VORBIS") as output:
        output.write([[0.0] * info["channels"] for _ in range(frames)])
    with sf.SoundFile(tmp) as output:
        decoded = output.read(always_2d=True)
        if output.frames != frames or abs(decoded).max() > 0.000001:
            raise ValueError(f"silence verification failed: {destination}")
    os.replace(tmp, destination)
    return {"source_audio_frames": 0, "runtime_audio_frames": frames,
            "sample_rate": info["sample_rate"], "channels": info["channels"],
            "compatibility_reason": "Godot editor waveform preview cannot decode zero-duration Vorbis"}


def repair_empty_audio(project: Path):
    """Targeted repair of an existing conversion, with its hashes/journal kept consistent."""
    manifest_path = project / "reports/assets_manifest.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    verification_path = project / "reports/assets_verification.json"
    verification = json.loads(verification_path.read_text(encoding="utf-8"))
    repaired = []
    delta = 0
    for entry in manifest["files"]:
        if not entry["destination"].startswith("assets/") or not entry["destination"].endswith(".ogg"):
            continue
        target = project / entry["destination"]
        info = vorbis_info(target)
        if not info or info["frames"] != 0:
            continue
        source = Path(entry["source"])
        if digest(source) != entry["source_sha256"] or digest(target) != entry["sha256"]:
            raise ValueError(f"audio differs from recorded source/runtime: {target}")
        details = write_empty_ogg_silence(target, info)
        previous_bytes = entry["bytes"]
        entry.update(action=AUDIO_SILENCE_ACTION, bytes=target.stat().st_size,
                     sha256=digest(target), **details)
        delta += entry["bytes"] - previous_bytes
        repaired.append(entry)
    manifest["statistics"]["runtime_bytes"] += delta
    verification["statistics"]["runtime_bytes"] += delta
    warnings = verification.setdefault("source_warnings", {})
    paths = warnings.setdefault("empty_ogg", [])
    for entry in repaired:
        if entry["source_relative"] not in paths:
            paths.append(entry["source_relative"])
    if repaired:
        verification["status"] = "passed_with_source_warnings"
        atomic_bytes(manifest_path, json_bytes(manifest))
        atomic_bytes(verification_path, json_bytes(verification))
        with (project / "reports/assets_migration_state.jsonl").open("ab") as journal:
            for entry in repaired:
                journal.write(json_bytes(entry))
    print(json.dumps({"repaired_empty_audio": [e["destination"] for e in repaired],
                      "original_sources_unchanged": True}, ensure_ascii=False), flush=True)


class BinaryReader:
    def __init__(self, data: bytes):
        self.data = data
        self.pos = 0

    def read(self, fmt: str):
        length = struct.calcsize("<" + fmt)
        if self.pos + length > len(self.data):
            raise ValueError(f"truncated binary at {self.pos}, need {length} bytes")
        values = struct.unpack_from("<" + fmt, self.data, self.pos)
        self.pos += length
        return values

    def integer(self, fmt="H"):
        return self.read(fmt)[0]

    def string(self):
        length = self.integer()
        if self.pos + length > len(self.data):
            raise ValueError("truncated UTF-8 string")
        text = self.data[self.pos:self.pos + length].decode("utf-8")
        self.pos += length
        return text

    def end(self):
        if self.pos != len(self.data):
            raise ValueError(f"unconsumed binary data: {len(self.data) - self.pos}")


def dds_info(path: Path):
    with path.open("rb") as stream:
        header = stream.read(148)
    if len(header) < 128 or header[:4] != b"DDS ":
        raise ValueError(f"invalid DDS: {path}")
    height, width = struct.unpack_from("<II", header, 12)
    fourcc = header[84:88].decode("ascii")
    if fourcc == "DX10":
        dxgi = struct.unpack_from("<I", header, 128)[0]
        if dxgi != 98:
            raise ValueError(f"unsupported DXGI format {dxgi}: {path}")
        compression = "BC7"
    else:
        compression = {"DXT1": "DXT1", "DXT5": "DXT5"}.get(fourcc)
        if not compression:
            raise ValueError(f"unsupported DDS format {fourcc}: {path}")
    return {"width": width, "height": height, "compression": compression}


def decode_atlas(data: bytes, textures: dict):
    if data[:5] != b"KRAB\x01":
        raise ValueError("expected KRAB v1 atlas")
    reader = BinaryReader(data)
    reader.pos = 5
    count = reader.integer("I")
    sheets = [reader.string() for _ in range(reader.integer())]
    frames, aliases, lookup, warnings = {}, {}, {}, []
    for _ in range(count):
        name = reader.string()
        sheet_index = reader.integer() - 1
        if not 0 <= sheet_index < len(sheets):
            raise ValueError(f"invalid sheet index in {name}")
        x, y, w, h, aw, ah, tx, ty, scale, sw, sh = reader.read("8Hf2H")
        if aw == 0 or ah == 0 or not math.isfinite(scale):
            raise ValueError(f"invalid atlas dimensions/scale: {name}")
        sheet = Path(sheets[sheet_index]).with_suffix(".png").name
        actual = textures[sheet]
        sx, sy = actual["width"] / aw, actual["height"] / ah
        if x + w > aw or y + h > ah:
            warnings.append({"frame": name, "code": "source_quad_exceeds_declared_size", "excess": [max(0, x + w - aw), max(0, y + h - ah)]})
        if name in frames:
            raise ValueError(f"duplicate canonical frame: {name}")
        frames[name] = {"sheet": sheet, "source_region": [x, y, w, h],
                        "declared_texture_size": [aw, ah], "region": [x * sx, y * sy, w * sx, h * sy],
                        "logical_size": [w, h], "original_size": [sw, sh], "trim": [tx, ty], "ref_scale": scale}
        # Match image_db's sequential assignments, including aliases that collide
        # with canonical keys. Separate dictionaries alone lose assignment order.
        lookup[name] = name
        for _ in range(reader.integer()):
            alias = reader.string()
            if alias in aliases and aliases[alias] != name:
                warnings.append({"frame": alias, "code": "source_alias_overwritten", "previous": aliases[alias], "replacement": name})
            aliases[alias] = name
            lookup[alias] = name
    reader.end()
    return {"schema_version": SCHEMA, "frames": frames, "aliases": aliases, "lookup": lookup}, warnings


def decode_animations(data: bytes):
    reader = BinaryReader(data)
    entries = [(reader.string(), reader.string(), reader.integer("I")) for _ in range(reader.integer("I"))]
    animations = {}
    for name, prefix, count in entries:
        if name in animations:
            raise ValueError(f"duplicate animation {name}")
        numbers = list(reader.read(f"{count}H")) if count else []
        animations[name] = {"prefix": prefix, "frames": numbers}
    reader.end()
    return {"schema_version": SCHEMA, "fps": 30, "animations": animations}


def decode_assets_index_bin(data: bytes) -> dict[str, dict]:
    """Decode Dove 2.1.1.2+ binary assets_index.bin (KRIR/KRIS v2)."""
    if len(data) < 84 + 32:
        raise ValueError("assets_index.bin truncated")
    magic = data[:4]
    if magic not in (b"KRIR", b"KRIS"):
        raise ValueError(f"unsupported assets_index.bin magic: {magic!r}")
    fmt = struct.unpack_from("<H", data, 4)[0]
    if fmt != 2:
        raise ValueError(f"unsupported assets_index.bin format: {fmt}")
    if hashlib.sha256(data[:-32]).digest() != data[-32:]:
        raise ValueError("assets_index.bin trailer SHA-256 mismatch")
    count = struct.unpack_from("<I", data, 8)[0]
    pos = 84
    prev = ""
    entries: dict[str, dict] = {}
    end = len(data) - 32
    for _ in range(count):
        prefix, slen = struct.unpack_from("<HH", data, pos)
        pos += 4
        suffix = data[pos:pos + slen].decode("utf-8")
        pos += slen
        path = prev[:prefix] + suffix
        size = struct.unpack_from("<Q", data, pos)[0]
        pos += 8
        sha = data[pos:pos + 32].hex()
        pos += 32
        entries[path] = {"size": size, "sha256": sha}
        prev = path
    if pos != end:
        raise ValueError(f"assets_index.bin trailing bytes: {end - pos}")
    return entries


def assets_index_path(root: Path) -> Path:
    binary = root / "_assets/assets_index.bin"
    if binary.is_file():
        return binary
    legacy = root / "_assets/assets_index.lua"
    if legacy.is_file():
        return legacy
    raise ValueError(f"not a Dove installation (missing assets_index): {root}")


def load_assets_index(root: Path) -> dict[str, dict]:
    path = assets_index_path(root)
    if path.suffix == ".bin":
        return decode_assets_index_bin(path.read_bytes())
    raw = StaticLua(path.read_text(encoding="utf-8")).parse()
    return {k: {"size": int(v[0]), "sha256": str(v[1])} for k, v in raw.items()}


def decode_exoskeleton(data: bytes):
    header = BinaryReader(data)
    magic, version, flags, reserved, size = header.read("4sHBBI")
    if magic != b"EXO3" or version != 1 or flags & ~1 or reserved:
        raise ValueError("unsupported EXO3 header")
    payload = zlib.decompress(data[12:]) if flags & 1 else data[12:]
    if len(payload) != size:
        raise ValueError("EXO3 payload length mismatch")
    reader = BinaryReader(payload)
    nparts, nattach, nanimations, nframes, nentries = reader.read("HHHII")
    parts = [{"name": reader.string(), "offset": list(reader.read("ff"))} for _ in range(nparts)]
    attach = [reader.string() for _ in range(nattach)]
    animations = {}
    for _ in range(nanimations):
        name, count = reader.string(), reader.integer("I")
        # JSON frame references are zero based; the source file is one based.
        refs = [reader.integer("I") - 1 for _ in range(count)]
        if any(not 0 <= index < nframes for index in refs):
            raise ValueError(f"invalid EXO3 frame reference: {name}")
        if name in animations:
            raise ValueError(f"duplicate EXO3 animation: {name}")
        animations[name] = refs
    counts = list(reader.read(f"{nframes}H")) if nframes else []
    if sum(counts) != nentries:
        raise ValueError("EXO3 entry count mismatch")
    frames = []
    for count in counts:
        entries = []
        for _ in range(count):
            values = list(reader.read("10f"))
            if not all(math.isfinite(value) for value in values):
                raise ValueError("non-finite EXO3 value")
            kind, index = values[:2]
            limit = nparts if kind == 1 else nattach if kind == 8 else -1
            if index != int(index) or not 1 <= index <= limit:
                raise ValueError("invalid EXO3 part/attachment reference")
            entries.append(values)
        frames.append(entries)
    reader.end()
    return {"schema_version": SCHEMA, "fps": 30, "parts": parts, "attach_points": attach,
            "animations": animations, "frames": frames,
            "entry_fields": ["type", "index_1_based", "alpha", "x", "y", "scale_x", "scale_y", "rotation", "skew_x", "skew_y"]}


class StaticLua:
    """Parse data-only Lua: literals, local constants, tables and field references.

    Deliberately does not evaluate functions, require(), expressions inside strings,
    metatables or arbitrary Lua. Unknown syntax is a fatal migration error.
    """
    token = re.compile(r'''(?P<skip>\s+|--\[\[.*?\]\]|--[^\n]*)|(?P<string>"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')|(?P<number>0[xX][\da-fA-F]+|\d+(?:\.\d*)?(?:[eE][+-]?\d+)?)|(?P<name>[A-Za-z_]\w*)|(?P<symbol>\.\.|[{}\[\]=,;.\-+])''', re.S)

    def __init__(self, text):
        self.tokens = []
        pos = 0
        while pos < len(text):
            token = self.token.match(text, pos)
            if not token:
                raise ValueError(f"unsupported Lua syntax at {pos}: {text[pos:pos + 60]!r}")
            if token.lastgroup != "skip":
                self.tokens.append((token.lastgroup, token.group()))
            pos = token.end()
        self.pos, self.locals = 0, {}

    def peek(self, offset=0):
        return self.tokens[self.pos + offset][1] if self.pos + offset < len(self.tokens) else "<eof>"

    def take(self, expected=None):
        token = self.tokens[self.pos]
        if expected is not None and token[1] != expected:
            raise ValueError(f"expected {expected}, found {token[1]}")
        self.pos += 1
        return token

    @staticmethod
    def string(token):
        text, result, i = token[1:-1], bytearray(), 0
        escapes = {"a": 7, "b": 8, "f": 12, "n": 10, "r": 13, "t": 9, "v": 11}
        while i < len(text):
            char = text[i]
            if char != "\\":
                result.extend(char.encode("utf-8")); i += 1; continue
            i += 1
            char = text[i]
            if char.isdigit():
                match = re.match(r"\d{1,3}", text[i:])
                value = int(match[0])
                if value > 255:
                    raise ValueError("invalid Lua decimal escape")
                result.append(value); i += len(match[0])
            elif char in escapes:
                result.append(escapes[char]); i += 1
            elif char in "\\\"'":
                result.extend(char.encode()); i += 1
            elif char == "\n":
                result.append(10); i += 1
            else:
                raise ValueError(f"unsupported Lua string escape \\{char}")
        return result.decode("utf-8")

    def value(self):
        kind, token = self.take()
        if token == "{":
            values, index = {}, 1
            while self.peek() != "}":
                if self.peek() == "[":
                    self.take("["); key = self.value(); self.take("]"); self.take("="); value = self.value()
                elif self.pos + 1 < len(self.tokens) and self.tokens[self.pos][0] == "name" and self.peek(1) == "=":
                    key = self.take()[1]; self.take("="); value = self.value()
                else:
                    key, value = index, self.value(); index += 1
                values[key] = value
                if self.peek() in {",", ";"}:
                    self.take()
                elif self.peek() != "}":
                    raise ValueError(f"expected table separator, found {self.peek()}")
            self.take("}")
            if values and set(values) == set(range(1, len(values) + 1)):
                result = [values[i] for i in range(1, len(values) + 1)]
            else:
                result = {str(k): v for k, v in values.items()}
        elif token in {"true", "false", "nil"}:
            result = {"true": True, "false": False, "nil": None}[token]
        elif token in {"-", "+"}:
            result = self.value() * (-1 if token == "-" else 1)
        elif kind == "string":
            result = self.string(token)
        elif kind == "number":
            result = int(token, 16) if token.lower().startswith("0x") else float(token) if any(c in token for c in ".eE") else int(token)
        elif kind == "name":
            if token not in self.locals:
                raise ValueError(f"unknown Lua constant {token}")
            result = self.locals[token]
            while self.peek() == ".":
                self.take("."); result = result[self.take()[1]]
        else:
            raise ValueError(f"unsupported Lua value {token}")
        if self.peek() == "..":
            self.take(".."); result = str(result) + str(self.value())
        return result

    def parse(self):
        while self.peek() == "local":
            self.take("local"); name = self.take()[1]; self.take("="); self.locals[name] = self.value()
            if self.peek() == ";": self.take()
        self.take("return")
        result = self.value()
        if self.peek() == ";": self.take()
        if self.pos != len(self.tokens):
            raise ValueError(f"unexpected Lua statement: {self.peek()}")
        return result


class Migration:
    def __init__(self, source, project, reference):
        self.source, self.project, self.reference = source.resolve(), project.resolve(), reference.resolve()
        self.raw = self.project / "source_assets/kingdom_rush_dove"
        self.assets = self.project / "assets/kingdom_rush"
        self.reports = self.project / "reports"
        self.entries = []
        self.previous = {}
        self.started = time.monotonic()
        self.converted = 0
        self.reused = 0
        self.source_hashes = {}
        self.warnings = defaultdict(list)
        self.assets_index_file = assets_index_path(self.source)
        if not (self.project / "project.godot").is_file():
            raise ValueError(f"not a Godot project: {self.project}")
        for left, right in [(self.source, self.raw), (self.raw, self.source), (self.source, self.assets), (self.assets, self.source)]:
            if left == right or left.is_relative_to(right):
                raise ValueError("installation and destination must not overlap")
        self.reports.mkdir(parents=True, exist_ok=True)
        atomic_bytes(self.reports / ".gdignore", b"")
        self.raw.mkdir(parents=True, exist_ok=True)
        atomic_bytes(self.raw / ".gdignore", b"")
        self.journal_path = self.reports / "assets_migration_state.jsonl"
        manifest_path = self.reports / "assets_manifest.json"
        if manifest_path.is_file():
            manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
            self.previous = {entry["destination"]: entry for entry in manifest["files"]}
        if self.journal_path.exists():
            for line in self.journal_path.read_text(encoding="utf-8").splitlines():
                try:
                    entry = json.loads(line)
                    self.previous[entry["destination"]] = entry
                except (ValueError, KeyError):
                    pass  # an interrupted final line is safe to replay
        self.journal = self.journal_path.open("a", encoding="utf-8")

    def log(self, message):
        print(f"[{time.monotonic() - self.started:7.1f}s] {message}", flush=True)

    def source_hash(self, source):
        key = str(source)
        if key not in self.source_hashes:
            self.source_hashes[key] = digest(source)
        return self.source_hashes[key]

    def reusable(self, source, destination, action):
        key = destination.relative_to(self.project).as_posix()
        old = self.previous.get(key)
        if old and old.get("converter") == CONVERTER and old.get("source_sha256") == self.source_hash(source) and old.get("action") == action and destination.is_file() and destination.stat().st_size == old["bytes"] and digest(destination) == old["sha256"]:
            self.entries.append(dict(old, source=str(source), source_relative=source.relative_to(self.source).as_posix()))
            self.reused += 1
            return True
        return False

    def record(self, source, destination, action, **details):
        entry = {"source": str(source), "source_relative": source.relative_to(self.source).as_posix(),
                 "destination": destination.relative_to(self.project).as_posix(), "source_bytes": source.stat().st_size,
                 "source_sha256": self.source_hash(source), "bytes": destination.stat().st_size,
                 "sha256": digest(destination), "action": action, "converter": CONVERTER, "verified": True, **details}
        self.entries.append(entry)
        self.journal.write(json.dumps(entry, ensure_ascii=False, allow_nan=False) + "\n")
        self.journal.flush()
        self.converted += 1

    def copy(self, source, destination, action="copy_original"):
        info = vorbis_info(source) if action == "copy_runtime_media" and source.suffix.lower() == ".ogg" else None
        empty_audio = info is not None and info["frames"] == 0
        if empty_audio:
            action = AUDIO_SILENCE_ACTION
            self.warnings["empty_ogg"].append(source.relative_to(self.source).as_posix())
        if self.reusable(source, destination, action): return
        if empty_audio:
            self.record(source, destination, action, **write_empty_ogg_silence(destination, info))
            return
        destination.parent.mkdir(parents=True, exist_ok=True)
        tmp = destination.with_name(destination.name + ".tmp")
        shutil.copy2(source, tmp)
        if digest(tmp) != self.source_hash(source):
            raise ValueError(f"copy verification failed: {source}")
        os.replace(tmp, destination)
        self.record(source, destination, action)

    def output_json(self, source, destination, data, action):
        if self.reusable(source, destination, action): return
        atomic_bytes(destination, json_bytes(data))
        self.record(source, destination, action)

    def output_json_many(self, sources, destination, data, action):
        inputs = {str(path): self.source_hash(path) for path in sources}
        old = self.previous.get(destination.relative_to(self.project).as_posix(), {})
        if old.get("input_sources") == inputs and self.reusable(sources[0], destination, action):
            return
        atomic_bytes(destination, json_bytes(data))
        self.record(sources[0], destination, action, input_sources=inputs)

    def write_raw(self):
        from dove_hero_assets import resource_inputs
        selected = []
        selected.extend(resource_inputs(self.source))
        for relative in ["_assets", "kr1/data", "kr1-desktop/data", "all-desktop/data"]:
            selected.extend(p for p in (self.source / relative).rglob("*") if p.is_file() and p.suffix.lower() not in {".bat", ".exe", ".dll", ".so", ".lnk"})
        for relative in ["version.lua", "current_version_commit_hash.txt", "main_globals.lua", "all/constants.lua"]:
            path = self.source / relative
            if path.is_file(): selected.append(path)
        self.log(f"Copying {len(selected)} original and supporting files")
        for i, path in enumerate(sorted(selected), 1):
            self.copy(path, self.raw / path.relative_to(self.source))
            if i % 500 == 0: self.log(f"Originals {i}/{len(selected)}")
        return len(selected)

    def write_media(self):
        textures, formats = {}, Counter()
        paths = sorted(p for p in (self.source / "_assets").rglob("*") if p.is_file())
        dds = [p for p in paths if p.suffix.lower() == ".dds"]
        for i, path in enumerate(dds, 1):
            relative = path.relative_to(self.source / "_assets").with_suffix(".png")
            destination = self.assets / relative
            info = dds_info(path)
            textures[relative.name] = info
            formats[info["compression"]] += 1
            if not self.reusable(path, destination, "dds_to_png"):
                destination.parent.mkdir(parents=True, exist_ok=True)
                tmp = destination.with_name(destination.name + ".tmp")
                with Image.open(path) as source_image:
                    rgba = source_image.convert("RGBA")
                    expected = hashlib.sha256(rgba.tobytes()).hexdigest()
                    rgba.save(tmp, format="PNG", compress_level=6)
                    with Image.open(tmp) as output:
                        output.load()
                        if output.size != rgba.size or hashlib.sha256(output.convert("RGBA").tobytes()).hexdigest() != expected:
                            raise ValueError(f"DDS/PNG pixel mismatch: {path}")
                    rgba.close()
                os.replace(tmp, destination)
                self.record(path, destination, "dds_to_png", **info, rgba_sha256=expected, pixel_verified=True)
            if i % 10 == 0 or i == len(dds): self.log(f"DDS -> PNG {i}/{len(dds)}")
        allowed = {".png", ".ogg", ".ttf", ".otf", ".ttc"}
        media = [p for p in paths if p.suffix.lower() in allowed]
        for i, path in enumerate(media, 1):
            self.copy(path, self.assets / path.relative_to(self.source / "_assets"), "copy_runtime_media")
            if i % 1000 == 0: self.log(f"Audio/fonts/cursors {i}/{len(media)}")
        return textures, dict(formats)

    def write_metadata(self, textures):
        groups = {}
        all_names = set()
        frame_count = alias_count = 0
        atlas_root = self.source / "_assets/kr1-desktop/images/fullhd"
        for path in sorted(atlas_root.glob("*.bin")):
            data, warnings = decode_atlas(path.read_bytes(), textures)
            data["group"] = path.stem
            data["texture_directory"] = RESOURCE_ROOT + "kr1-desktop/images/fullhd/"
            self.output_json(path, self.assets / "data/atlases" / (path.stem + ".json"), data, "decode_krab_v1_lookup")
            groups[path.stem] = {"path": RESOURCE_ROOT + f"data/atlases/{path.stem}.json", "frames": len(data["frames"]), "aliases": len(data["aliases"])}
            all_names.update(data["frames"]); all_names.update(data["aliases"])
            frame_count += len(data["frames"]); alias_count += len(data["aliases"])
            if warnings: self.warnings["atlas"].append({"group": path.stem, "warnings": warnings})
        self.log(f"Decoded {len(groups)} atlases, {frame_count} frames, {alias_count} aliases")
        from dove_hero_assets import animations as hero_animations, declarations
        animations, animation_inputs = hero_animations(self.source)
        self.output_json_many(animation_inputs, self.assets / "data/animations.json", animations, "decode_registered_animations")
        exoskeletons = {}
        exo_animations = set()
        exo_count = 0
        for i, path in enumerate(sorted((self.source / "kr1/data/exoskeletons").glob("*.exo3")), 1):
            exo = decode_exoskeleton(path.read_bytes())
            exo["name"] = path.stem
            exo_animations.update(path.stem + "_" + name for name in exo["animations"])
            exo_count += len(exo["animations"])
            missing_parts = [part["name"] for part in exo["parts"] if part["name"] not in all_names]
            if missing_parts: self.warnings["exo_missing_parts"].append({"exo": path.stem, "parts": missing_parts})
            self.output_json(path, self.assets / "data/exoskeletons" / (path.stem + ".json"), exo, "decode_exo3_v1_correct_fields")
            exoskeletons[path.stem] = RESOURCE_ROOT + f"data/exoskeletons/{path.stem}.json"
            if i % 200 == 0: self.log(f"EXO3 -> JSON {i}")
        for name, definition in animations["animations"].items():
            missing = [f"{definition['prefix']}_{number:04d}" for number in definition["frames"] if f"{definition['prefix']}_{number:04d}" not in all_names]
            if missing and name not in exo_animations:
                self.warnings["animation_missing_frames"].append({"animation": name, "frames": missing})
        self.log(f"Decoded {len(animations['animations'])} regular and {exo_count} composition animations")
        static_inputs = {"sounds": "_assets/kr1-desktop/sounds/sounds.lua", "sound_groups": "_assets/kr1-desktop/sounds/groups.lua",
                         "sound_settings": "_assets/kr1-desktop/sounds/settings.lua", "fonts": "all-desktop/data/font_subst.lua",
                         "locale_en": "_assets/kr1-desktop/strings/en.lua", "locale_zh-Hans": "_assets/kr1-desktop/strings/zh-Hans.lua"}
        static_paths = {}
        locale_counts = {}
        for name, relative in static_inputs.items():
            path = self.source / relative
            self.log(f"Converting static Lua: {name}")
            data = StaticLua(path.read_text(encoding="utf-8-sig")).parse()
            inputs = [path]
            if name in {"sounds", "sound_groups"}:
                registry, modules = declarations(self.source)
                inputs.append(registry)
                field = "sounds" if name == "sounds" else "groups"
                for declaration, fields in modules:
                    inputs.append(declaration)
                    for module in fields[field]:
                        extra = self.source / "kr1" / (module.replace(".", "/") + ".lua")
                        data.update(StaticLua(extra.read_text(encoding="utf-8-sig")).parse())
                        inputs.append(extra)
            if name in {"sounds", "sound_groups"}:
                for key, definition in data.items():
                    for filename in definition.get("files", []):
                        if not (self.source / "_assets/kr1-desktop/sounds/files" / filename).is_file():
                            self.warnings["missing_audio"].append({"catalog": name, "id": key, "file": filename})
            if name.startswith("locale_"): locale_counts[name] = len(data)
            if name == "fonts":
                available = {p.stem for p in (self.source / "_assets/all-desktop/fonts").iterdir() if p.is_file()}
                used = set(data.get("fallbacks", []))
                for section, rules in data.items():
                    if section != "fallbacks" and isinstance(rules, list):
                        used.update(rule[1] for rule in rules)
                for missing_font in sorted(used - available):
                    self.warnings["missing_font_mappings"].append(missing_font)
            self.output_json_many(inputs, self.assets / "data" / (name + ".json"), data, "static_lua_to_json")
            static_paths[name] = RESOURCE_ROOT + f"data/{name}.json"
        catalog = {"schema_version": SCHEMA, "baseline": "source_snapshot", "fps": 30, "groups": groups, "exoskeletons": exoskeletons,
                   "animations": RESOURCE_ROOT + "data/animations.json", "audio_directory": RESOURCE_ROOT + "kr1-desktop/sounds/files/",
                   "font_directory": RESOURCE_ROOT + "all-desktop/fonts/", "static": static_paths}
        atomic_bytes(self.assets / "catalog.json", json_bytes(catalog))
        self.record(self.assets_index_file, self.assets / "catalog.json", "build_catalog")
        return {"atlases": len(groups), "frames": frame_count, "aliases": alias_count, "animations": len(animations["animations"]),
                "animation_frames": sum(len(a["frames"]) for a in animations["animations"].values()), "exoskeletons": len(exoskeletons),
                "composition_animations": exo_count, "locales": locale_counts}

    def differences(self):
        try:
            expected = load_assets_index(self.reference)
        except ValueError:
            return {"reference_available": False, "reference": str(self.reference)}
        missing = [name for name in expected if not (self.source / "_assets" / name).is_file()]
        def commit(folder):
            if (folder / ".git").is_dir():
                import subprocess
                return subprocess.check_output(["git", "--git-dir=" + str(folder / ".git"),
                                                "--work-tree=" + str(folder), "rev-parse", "HEAD"], text=True).strip()
            path = folder / "current_version_commit_hash.txt"
            return path.read_text(encoding="utf-8").strip() if path.is_file() else None
        current, reference = commit(self.source), commit(self.reference)
        return {"reference_available": True, "reference": str(self.reference), "not_merged": not current or current != reference, "missing_from_installed": missing,
                "missing_extensions": dict(Counter(Path(name).suffix for name in missing))}

    def run(self):
        try:
            originals = self.write_raw()
            textures, formats = self.write_media()
            metadata = self.write_metadata(textures)
            live = {entry['destination'] for entry in self.entries}
            for previous in self.previous.values():
                target = (self.project / previous['destination']).resolve()
                if previous['destination'] not in live and (target.is_relative_to(self.raw.resolve()) or target.is_relative_to(self.assets.resolve())) and target.is_file():
                    target.unlink()
            source_entries = {entry["source_relative"]: {"bytes": entry["source_bytes"], "sha256": entry["source_sha256"]} for entry in self.entries}
            installed_index = load_assets_index(self.source)
            missing_index = [key for key in installed_index if not (self.source / "_assets" / key).is_file()]
            if missing_index: raise ValueError(f"installed index has missing assets: {missing_index}")
            stats = {"original_files": originals, "dds_textures": len(textures), "dds_formats": formats, **metadata,
                     "ogg_files": sum(1 for entry in self.entries if entry["action"] in {"copy_runtime_media", AUDIO_SILENCE_ACTION} and entry["destination"].endswith(".ogg")),
                     "font_files": sum(1 for entry in self.entries if entry["action"] == "copy_runtime_media" and Path(entry["destination"]).suffix in {".ttf", ".ttc", ".otf"}),
                     "original_bytes": sum(entry["bytes"] for entry in self.entries if entry["action"] == "copy_original"),
                     "runtime_bytes": sum(entry["bytes"] for entry in self.entries if entry["action"] != "copy_original")}
            manifest = {"schema_version": SCHEMA, "converter": CONVERTER, "source_root": str(self.source), "baseline": "source_snapshot",
                        "statistics": stats, "files": self.entries, "source_snapshot": source_entries}
            verification = {"schema_version": SCHEMA, "status": "passed_with_source_warnings" if self.warnings else "passed",
                            "copied_file_hashes_verified": True, "all_dds_png_pixels_verified": True, "binary_structures_verified": True,
                            "installed_index_entries": len(installed_index), "installed_index_missing": missing_index,
                            "source_warnings": dict(self.warnings), "newer_source_difference": self.differences(), "statistics": stats}
            atomic_bytes(self.reports / "assets_manifest.json", json_bytes(manifest))
            atomic_bytes(self.reports / "assets_verification.json", json_bytes(verification))
            self.journal.close()
            atomic_bytes(self.journal_path, b"".join(json_bytes(entry) for entry in self.entries))
            self.log(f"COMPLETE: {json.dumps(stats, ensure_ascii=False)}; new={self.converted}, reused={self.reused}")
        finally:
            self.journal.close()


def verify_existing(project: Path, check_source: bool):
    manifest = json.loads((project / "reports/assets_manifest.json").read_text(encoding="utf-8"))
    errors, sources = [], {}
    for entry in manifest["files"]:
        target = project / entry["destination"]
        if not target.is_file() or target.stat().st_size != entry["bytes"] or digest(target) != entry["sha256"]:
            errors.append(entry["destination"])
        if check_source:
            sources[entry["source"]] = entry["source_sha256"]
            sources.update(entry.get("input_sources", {}))
    for path, expected in sources.items():
        if digest(Path(path)) != expected: errors.append("source changed: " + path)
    print(json.dumps({"verified_files": len(manifest["files"]), "source_files_checked": len(sources), "errors": errors}, ensure_ascii=False), flush=True)
    if errors: raise ValueError("manifest verification failed")


def write_summary(project: Path):
    report = json.loads((project / "reports/assets_verification.json").read_text(encoding="utf-8"))
    manifest = json.loads((project / "reports/assets_manifest.json").read_text(encoding="utf-8"))
    stats = report["statistics"]
    commit = (project / "source_assets/kingdom_rush_dove/current_version_commit_hash.txt").read_text(encoding="utf-8").strip()
    lines = ["# Dove 当前素材快照", "", f"源提交：`{commit}`。源元数据与安装媒体只读同步，安装目录未修改。", "",
             "| 项目 | 数量 |", "| --- | ---: |",
             f"| 原始素材与配套数据 | {stats['original_files']:,} |",
             f"| DDS → PNG | {stats['dds_textures']:,} |",
             f"| OGG／字体 | {stats['ogg_files']:,}／{stats['font_files']} |",
             f"| 图集／图像帧 | {stats['atlases']:,}／{stats['frames']:,} |",
             f"| 普通动画／组合动画 | {stats['animations']:,}／{stats['composition_animations']:,} |", "",
             f"清单包含 {len(manifest['files']):,} 份转换记录，保存来源、大小、SHA-256 和验证状态。",
             "源数据引用与图集边界提示见 assets_verification.json；开放内容另行验证全部必需依赖。",
             "全量素材用于本地开发，Web 仅发布关卡、地图与英雄房间 manifest 所需资源。",
             "运行与资源访问说明见 docs/ASSETS.md。", ""]
    atomic_bytes(project / "reports/ASSET_REPORT.md", "\n".join(lines).encode("utf-8"))


def main():
    if hasattr(sys.stdout, "reconfigure"): sys.stdout.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=DEFAULT_SOURCE)
    parser.add_argument("--project", type=Path, default=PROJECT)
    parser.add_argument("--reference", type=Path, default=DEFAULT_REFERENCE)
    parser.add_argument("--verify-only", action="store_true")
    parser.add_argument("--check-source", action="store_true")
    parser.add_argument("--repair-empty-audio", action="store_true", help="Repair empty runtime OGG files and update their recorded hashes")
    args = parser.parse_args()
    if args.repair_empty_audio:
        repair_empty_audio(args.project.resolve())
    elif args.verify_only:
        verify_existing(args.project.resolve(), args.check_source)
    else:
        Migration(args.source, args.project, args.reference).run()
        write_summary(args.project.resolve())


if __name__ == "__main__":
    main()

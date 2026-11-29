"""Packaging contracts: byte preservation, aliases, limits and deterministic output."""
import gzip
import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import web_packs as packs


def memory_blob(paths, data):
    return {"entries": [packs.Entry(name, 0, len(data), hashlib.md5(data).digest(), hashlib.sha256(data).hexdigest(), data) for name in paths], "consumers": set()}


class PackContracts(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name)
        self.raw = self.root / "empty"
        self.raw.touch()

    def tearDown(self):
        self.temporary.cleanup()

    def test_alias_offsets_and_checksum_failure(self):
        output = self.root / "test.pck"
        packs.write_pack(self.raw, output, [memory_blob(["a.txt", "b.txt"], b"same payload")])
        entries = packs.read_pack(output)
        self.assertEqual(entries[0].offset, entries[1].offset)
        with output.open("r+b") as stream:
            stream.seek(entries[0].offset)
            stream.write(b"X")
        with self.assertRaisesRegex(ValueError, "checksum"):
            packs.read_pack(output)

    def test_split_union_shared_ownership_limits_and_determinism(self):
        source = self.root / "source.pck"
        packs.write_pack(self.raw, source, [memory_blob(["boot.txt"], b"bootstrap"),
            memory_blob(["one.txt"], b"shared" * 40), memory_blob(["two.txt"], b"shared" * 40),
            memory_blob(["private.txt"], b"private" * 28), memory_blob(["extra.txt"], b"extra" * 35)])
        owners = {"boot.txt": {"boot"}, "one.txt": {"level01"}, "two.txt": {"level02"},
                  "private.txt": {"level01"}, "extra.txt": {"level01"}}
        content = {"levels": {"1": {}, "2": {}}, "combat_heroes": {}}
        with patch.object(packs, "resource_owners", return_value=(owners, content)), patch.object(packs, "LIMIT", 480):
            index, report = packs.split_export(source, self.root / "first")
            second, _ = packs.split_export(source, self.root / "second")
        self.assertEqual(index, second)
        self.assertTrue(report["verification"]["passed"])
        self.assertEqual(len(index["bundles"]["level02"]), 1)
        self.assertGreater(len(index["bundles"]["level01"]), 1)
        self.assertTrue(set(index["bundles"]["level02"]) <= set(index["bundles"]["level01"]))
        for row in index["packs"].values(): self.assertLessEqual(row["size"], 480)
        with (self.root / "first/index.pck").open("rb") as stream:
            entry = next(e for e in packs.read_pack(self.root / "first/index.pck") if e.name == packs.INDEX)
            stream.seek(entry.offset)
            self.assertEqual(json.loads(stream.read(entry.size)), index)

    def test_rejects_unsupported_pck(self):
        output = self.root / "test.pck"
        packs.write_pack(self.raw, output, [memory_blob(["a"], b"payload")])
        with output.open("r+b") as stream:
            stream.seek(20)
            stream.write((3).to_bytes(4, "little"))
        with self.assertRaisesRegex(ValueError, "unencrypted"):
            packs.read_pack(output)

    def test_coalesce_small_shared_groups_preserves_isolation(self):
        source = self.root / "coalesce.pck"
        # Big shared level pack (level01, level02, level03), tiny subset (level02, level03),
        # two tiny map-shared groups, and single-consumer exclusive files.
        packs.write_pack(self.raw, source, [
            memory_blob(["boot.txt"], b"boot"),
            memory_blob(["data/map_kr1/atlas.png"], b"M" * 4000),
            memory_blob(["data/heroes/atlas.png"], b"H" * 4000),
            memory_blob(["data/encyclopedia/atlas.png"], b"E" * 4000),
            memory_blob(["data/level01/manifest.json"], b'{"schema_version":1}'),
            memory_blob(["data/level02/manifest.json"], b'{"schema_version":2}'),
            memory_blob(["data/level03/manifest.json"], b'{"schema_version":3}'),
            memory_blob(["data/battle_shared/core/atlas_0.png"], b"C" * 8000),
            memory_blob(["shared_23.ogg"], b"S23" * 200),
            memory_blob(["sfx_map_heroes.ogg"], b"MH" * 100),
            memory_blob(["sfx_map_levels.ogg"], b"ML" * 100),
        ])
        owners = {
            "boot.txt": {"boot"},
            "data/map_kr1/atlas.png": {"map"},
            "data/heroes/atlas.png": {"heroes"},
            "data/encyclopedia/atlas.png": {"encyclopedia"},
            "data/level01/manifest.json": {"level01"},
            "data/level02/manifest.json": {"level02"},
            "data/level03/manifest.json": {"level03"},
            "data/battle_shared/core/atlas_0.png": {"level01", "level02", "level03"},
            "shared_23.ogg": {"level02", "level03"},
            "sfx_map_heroes.ogg": {"map", "heroes"},
            "sfx_map_levels.ogg": {"map", "level01", "level02", "level03"},
        }
        content = {"levels": {"1": {}, "2": {}, "3": {}}, "combat_heroes": {}}
        with patch.object(packs, "resource_owners", return_value=(owners, content)), \
             patch.object(packs, "SMALL_GROUP_LIMIT", 4096):
            index, report = packs.split_export(source, self.root / "coalesced")
        self.assertTrue(report["verification"]["passed"])
        # Expected packs: 6 single-consumer (map, heroes, encyclopedia, level01..03) + 1 shared core (absorbing shared_23) + 1 coalesced map SFX = 8.
        self.assertEqual(len(index["packs"]), 8)
        # Single-consumer manifests stay strictly private (level01 must not receive level02/manifest.json).
        l1_files = {
            e.name
            for sha in index["bundles"]["level01"]
            for e in packs.read_pack(self.root / "coalesced" / index["packs"][sha]["url"])
        }
        self.assertIn("data/level01/manifest.json", l1_files)
        self.assertNotIn("data/level02/manifest.json", l1_files)
        self.assertNotIn("data/heroes/atlas.png", l1_files)
        self.assertNotIn("data/encyclopedia/atlas.png", l1_files)
        # Map must never pull hero or encyclopedia artwork or battle-only core atlas.
        map_files = {
            e.name
            for sha in index["bundles"]["map"]
            for e in packs.read_pack(self.root / "coalesced" / index["packs"][sha]["url"])
        }
        self.assertNotIn("data/heroes/atlas.png", map_files)
        self.assertNotIn("data/encyclopedia/atlas.png", map_files)
        self.assertNotIn("data/battle_shared/core/atlas_0.png", map_files)
        self.assertIn("sfx_map_heroes.ogg", map_files)
        self.assertIn("sfx_map_levels.ogg", map_files)
        enc_files = {
            e.name
            for sha in index["bundles"]["encyclopedia"]
            for e in packs.read_pack(self.root / "coalesced" / index["packs"][sha]["url"])
        }
        self.assertEqual(enc_files, {"data/encyclopedia/atlas.png"})

    def test_json_slimming_and_gzip_compression_roundtrip(self):
        source = self.root / "json_opt.pck"
        atlas_doc = {
            "schema_version": 1,
            "group": "level01",
            "texture_directory": "res://data/level01/",
            "aliases": {"a_alias": "frame_0"},
            "lookup": {"a_alias": "frame_0", "frame_0": "frame_0"},
            "frames": {
                f"frame_{i}": {
                    "sheet": "atlas_0.png",
                    "source_region": [0, 0, 16, 16],
                    "declared_texture_size": [2048, 2048],
                    "region": [i % 64, 0, 16, 16],
                    "logical_size": [16, 16],
                    "original_size": [16, 16],
                    "trim": [0, 0],
                    "ref_scale": 1.0,
                    "source_group": "kr1_sprites",
                    "source_frame": f"frame_{i}",
                }
                for i in range(180)
            },
        }
        large_def = json.dumps({"schema_version": 1, "templates": {f"t_{i}": {"hp": 100 + i, "desc": "payload" * 20} for i in range(150)}}).encode("utf-8")
        atlas_raw = json.dumps(atlas_doc, indent=2).encode("utf-8")
        manifest_raw = json.dumps({"schema_version": 1, "padding": "x" * 20000}).encode("utf-8")
        content_raw = json.dumps({"schema_version": 1, "padding": "y" * 20000}).encode("utf-8")
        packs.write_pack(self.raw, source, [
            memory_blob(["data/campaign_content.json"], content_raw),
            memory_blob(["data/level01/manifest.json"], manifest_raw),
            memory_blob(["data/level01/atlas.json"], atlas_raw),
            memory_blob(["data/level01/definition.json"], large_def),
        ])
        owners = {
            "data/campaign_content.json": {"boot"},
            "data/level01/manifest.json": {"level01"},
            "data/level01/atlas.json": {"level01"},
            "data/level01/definition.json": {"level01"},
        }
        content = {"levels": {"1": {}}, "combat_heroes": {}}
        with patch.object(packs, "resource_owners", return_value=(owners, content)):
            index, report = packs.split_export(source, self.root / "json_out")
        self.assertTrue(report["verification"]["passed"])
        self.assertEqual(report["verification"]["json_compressed_files"], 2)
        self.assertGreater(report["verification"]["json_bytes_saved"], 0)
        # campaign_content.json and manifest.json stay plain; atlas.json and definition.json are .json.gz.
        boot_names = {e.name for e in packs.read_pack(self.root / "json_out/index.pck")}
        self.assertIn("data/campaign_content.json", boot_names)
        l1_path = self.root / "json_out" / index["packs"][index["bundles"]["level01"][0]]["url"]
        l1_entries = {e.name: e for e in packs.read_pack(l1_path)}
        self.assertIn("data/level01/manifest.json", l1_entries)
        self.assertIn("data/level01/atlas.json.gz", l1_entries)
        self.assertIn("data/level01/definition.json.gz", l1_entries)
        with l1_path.open("rb") as stream:
            e_atlas = l1_entries["data/level01/atlas.json.gz"]
            stream.seek(e_atlas.offset)
            slim_atlas = json.loads(gzip.decompress(stream.read(e_atlas.size)).decode("utf-8"))
            self.assertNotIn("aliases", slim_atlas)
            self.assertNotIn("source_region", slim_atlas["frames"]["frame_0"])
            self.assertEqual(slim_atlas["frames"]["frame_0"]["region"], [0, 0, 16, 16])
            self.assertEqual(slim_atlas["lookup"]["a_alias"], "frame_0")
            e_def = l1_entries["data/level01/definition.json.gz"]
            stream.seek(e_def.offset)
            self.assertEqual(gzip.decompress(stream.read(e_def.size)), large_def)


if __name__ == "__main__": unittest.main()

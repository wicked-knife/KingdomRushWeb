"""Shared published-content catalog; gameplay rules still come from frozen Dove files."""
from pathlib import Path
import copy
import json

ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / "data/campaign_content.json"
REFERENCE_FIELDS = {"bullet", "mod", "hit_fx", "hit_decal", "hit_blood_fx", "soldier_type", "entity", "hit_payload", "aura", "fx_start", "fx_end", "particles_name", "hit_fx_air"}


def template_dependencies(value, reference_fields=()):
    found = set()
    fields = REFERENCE_FIELDS | set(reference_fields)
    def visit(node):
        if isinstance(node, dict):
            for key, child in node.items():
                if key in fields and isinstance(child, str) and child: found.add(child)
                if key == "death_spawns" and isinstance(child,dict) and child.get("name"): found.add(child["name"])
                if key == "spawns_by_health" and isinstance(child,list): found.update(row[0] for row in child)
                if key in ("mods", "entity_names") and isinstance(child, list): found.update(x for x in child if isinstance(x, str) and x)
                if key == "auras" and isinstance(child, dict):
                    found.update(a["name"] for a in child.get("list", []) if a.get("name"))
                if key == "spawn_groups" and isinstance(child, list):
                    for group in child:
                        for entry in group:
                            for row in (entry[1] if len(entry) > 1 else []):
                                if len(row) >= 3 and isinstance(row[2], str) and row[2]:
                                    found.add(row[2])
                visit(child)
        elif isinstance(node, list):
            for child in node: visit(child)
    visit(value)
    return sorted(found)


def read_catalog():
    catalog = json.loads(CATALOG.read_text(encoding="utf-8"))
    if catalog.get("schema_version") != 1:
        raise ValueError("Unsupported campaign content catalog")
    for key, entry in {**catalog["levels"], **catalog["arenas"]}.items():
        if (key in catalog["levels"] and int(key) != entry["id"]) or not entry["modes"] or not entry["difficulties"]:
            raise ValueError(f"Invalid campaign registration: {key}")
        if key in catalog["levels"]:
            if entry["difficulties"] != [1, 2, 3, 4]:
                raise ValueError(f"{key}: campaign levels must declare difficulties [1, 2, 3, 4]")
        elif entry["difficulties"] != [2]:
            raise ValueError(f"{key}: arena supports difficulty 2 only")
        for feature in entry["features"]:
            if feature not in catalog["features"]:
                raise ValueError(f"Unknown content feature: {key}/{feature}")
        if entry["controller"] not in catalog["controllers"]:
            raise ValueError(f"Unknown level controller: {key}/{entry['controller']}")
    return catalog


def level_ids():
    return sorted(int(key) for key in read_catalog()["levels"])


def combinations():
    return [{"level": row["id"], "mode": mode, "difficulty": difficulty}
            for row in sorted(read_catalog()["levels"].values(), key=lambda row: row["id"])
            for mode in row["modes"] for difficulty in row["difficulties"]]


def export_spec(level_id=1, ranger_arena=False):
    catalog = read_catalog()
    entry = copy.deepcopy(catalog["arenas"]["ranger_arena"] if ranger_arena else catalog["levels"][str(level_id)])
    merged = {}
    for feature in entry["features"]:
        for key, values in catalog["features"][feature].items():
            target = merged.setdefault(key, [])
            for value in values:
                if value not in target:
                    target.append(value)
    entry["export"] = merged
    entry["source"] = catalog["source"]
    return entry


def resolve_behavior(source_id, catalog=None):
    catalog = catalog or read_catalog()
    canonical = catalog["behavior_aliases"].get(source_id, source_id)
    if canonical not in catalog["behaviors"]:
        raise ValueError(f"Unsupported Dove behavior: {source_id}")
    return catalog["behaviors"][canonical]


def validate_definition(data, spec):
    """Check reachable references, including all modes, before publishing a definition."""
    from power_preview_contract import validate_ui
    validate_ui(data)
    from upgrades_contract import validate_technology_dependencies
    validate_technology_dependencies(data)
    templates = data["templates"]
    identity = spec["folder"]
    catalog = read_catalog()
    for owner, rows in catalog.get('runtime_fields', {}).items():
        if owner not in templates:
            continue
        for row in rows:
            value = templates[owner]
            try:
                for key in row['path']:
                    value = value[key]
            except (KeyError, IndexError, TypeError):
                value = None
            if value != row['value']:
                raise ValueError(f"{identity}: {owner} -> missing required runtime field {row['path']}")
    for owner, callbacks in catalog.get("runtime_callbacks", {}).items():
        if owner in templates:
            for event, callback in callbacks.items():
                if data.get("callbacks", {}).get(owner, {}).get(event) != callback:
                    raise ValueError(f"{identity}: {owner}.{event} -> missing required runtime callback {callback}")
    for owner, children in catalog.get("runtime_dependencies", {}).items():
        if owner in templates:
            for child in children:
                if child not in templates: raise ValueError(f"{identity}: {owner} -> missing runtime dependency {child}")
    if any(data.get("source", {}).get(key) != catalog["source"][key] for key in ("version", "commit")):
        raise ValueError(f"{identity}: source differs from current Dove catalog")
    difficulty_path = ROOT / "data/difficulty/definition.json"
    if not difficulty_path.is_file():
        raise ValueError(f"{identity}: missing data/difficulty/definition.json")
    difficulty_def = json.loads(difficulty_path.read_text(encoding="utf-8"))
    if difficulty_def.get("schema_version") != 1 or any(difficulty_def.get("source", {}).get(key) != catalog["source"][key] for key in ("version", "commit")):
        raise ValueError(f"{identity}: difficulty definition differs from current Dove catalog")
    if data.get("level", {}).get("controller") != spec["controller"]:
        raise ValueError(f"{identity}: controller differs from content registration")
    for mode in spec["modes"]:
        if mode != 1 and not str(mode) in data.get("modes", {}):
            raise ValueError(f"{identity}: missing registered mode {mode}")
    for name, source_id in data.get("behaviors", {}).items():
        if name not in templates:
            raise ValueError(f"{identity}: behavior -> missing template {name}")
        try:
            resolve_behavior(source_id, catalog)
        except ValueError as error:
            raise ValueError(f"{identity}: {name} -> {source_id}: {error}") from error
    for name, callbacks in data.get("callbacks", {}).items():
        for event, source_id in callbacks.items():
            if source_id not in catalog.get("callbacks", []):
                raise ValueError(f"{identity}: {name}.main_script.{event} -> unsupported callback {source_id}")
    def validate_callbacks(node, path):
        if isinstance(node, dict):
            for key, value in node.items():
                if key.startswith("fn_") and value not in catalog.get("callbacks", []):
                    raise ValueError(f"{identity}: {path}.{key} -> unsupported callback {value}")
                validate_callbacks(value, f"{path}.{key}")
        elif isinstance(node, list):
            for i, value in enumerate(node): validate_callbacks(value, f"{path}[{i}]")
    validate_callbacks(templates, "templates")
    for name, template in templates.items():
        active_tower = "tower" in template and not template.get("tower", {}).get("type", "").startswith("holder")
        if (template.get("entity") and "cooldown_after" in template) or ("spawn_groups" in template and name != "veznan_portal") or ("particles_name" in template and "angle_variation" in template and name != "veznan_soul") or active_tower or any(key in template for key in ("enemy", "soldier", "bullet", "modifier", "aura", "spawner", "graveyard", "fireball_count")):
            source_id = data.get("behaviors", {}).get(name)
            if not source_id:
                raise ValueError(f"{identity}: missing behavior binding for {name}")
            try:
                resolve_behavior(source_id, catalog)
            except ValueError as error:
                raise ValueError(f"{identity}: {name} -> {source_id}: {error}") from error
            if "bullet" in template:
                actual = template.get("behavior", "")
                canonical = lambda value: catalog["behavior_aliases"].get(value, value)
                if canonical(actual) != canonical(source_id):
                    raise ValueError(f"{identity}: {name} -> projectile behavior {actual} differs from {source_id}")
    layouts = [data["layout"], *(row["layout"] for row in data.get("modes", {}).values())]
    waves = [data["waves"], *(row["waves"] for row in data.get("modes", {}).values())]
    for layout in layouts:
        for entity in layout["entities_list"]:
            required = "tower.holder_id" in entity or entity["template"].startswith(("tunnel", "decal_tunnel_light", "ps_snow", "graveyard_controller", "veznan_portal"))
            if required and entity["template"] not in templates:
                raise ValueError(f"{identity}: layout -> missing template {entity['template']}")
    for program in waves:
        for group in program["groups"]:
            for wave in group["waves"]:
                if not 1 <= wave["path_index"] <= len(data["paths"]["paths"]):
                    raise ValueError(f"Invalid wave path: {wave['path_index']}")
                for spawn in wave["spawns"]:
                    for key in ("creep", "creep_aux"):
                        if spawn.get(key) and spawn[key] not in templates:
                            raise ValueError(f"{identity}: wave/{key} -> missing template {spawn[key]}")
    # Explicitly supported reference fields; extending the exporter must extend
    # this list when a new behavior introduces another kind of child entity.
    for name, template in templates.items():
        for child in template_dependencies(template, spec["export"].get("reference_fields", [])):
            if child not in templates:
                raise ValueError(f"{identity}: missing template dependency: {name} -> {child}")
    if data["level"]["id"] != spec["id"]:
        raise ValueError("Exported identity differs from content registration")

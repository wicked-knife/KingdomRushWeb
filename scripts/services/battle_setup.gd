extends RefCounted
## Immutable slot snapshot at the map/battle boundary. No live save references.
const Upgrades = preload("res://scripts/battle/dove_upgrades.gd")
const Heroes = preload("res://scripts/services/hero_combat.gd")
static var last_error := ""

static func _gen_id(definition: Dictionary) -> String:
	var gen: Variant = definition.get("level", {}).get("generation", 1)
	if gen is String and not gen.is_empty(): return gen
	return "kr%d" % int(gen)

static func create(definition: Dictionary, slot_snapshot: Dictionary) -> Dictionary:
	var gen := _gen_id(definition)
	last_error = Upgrades.slot_error(slot_snapshot, gen)
	if not last_error.is_empty(): return {}
	var extracted := Upgrades.extract_slot_upgrades(slot_snapshot, gen)
	var result := definition.duplicate(true)
	result.seen = slot_snapshot.get("seen", {}).duplicate(true)
	result.slot_locked_towers = slot_snapshot.get("locked_towers", []).duplicate(true)
	result.battle_upgrades = {"list_id": str(extracted.list_id), "levels": Upgrades.levels(extracted.levels)}
	if not Heroes.attach(result,slot_snapshot): last_error=Heroes.last_error; return {}
	return result

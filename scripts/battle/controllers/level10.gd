extends "res://scripts/battle/controllers/default_level.gd"

var graveyards: Array:
	get: return graveyard.controllers
var empty_at: int:
	get: return graveyard.empty_at
	set(value): graveyard.empty_at = value

func extra_fire_point(point: Vector2) -> bool:
	return Rect2(127, 483, 130, 90).has_point(point)

func eligible(sim, e: Dictionary, g: Dictionary) -> bool:
	return graveyard.eligible(sim, e, g)

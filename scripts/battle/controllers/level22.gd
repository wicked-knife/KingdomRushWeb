extends "res://scripts/battle/controllers/default_level.gd"
## Fungal Forest (L22) controller: delays victory until Myconid's on_death_spawn_wait
## completes and all spawned mushrooms & swamp conversions are cleared (level_022.lua).

func can_finish(sim) -> bool:
	if sim.rotten.pending_myconid_spawns(sim):
		return false
	return super.can_finish(sim)

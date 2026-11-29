extends SceneTree
## Migrated tower tier-2/tier-3 transaction, garrison replacement, projectile & Ranger tests running on real campaign levels (no fake arenas).
const Levels = preload("res://scripts/services/campaign_levels.gd")
const Sim = preload("res://scripts/battle/level01_sim.gd")
const Info = preload("res://scripts/battle/dove_unit_info.gd")
const Ranger = preload("res://scripts/battle/dove_ranger.gd")
var failures: Array[String] = []
var checks := 0

func _init() -> void: call_deferred("_run")
func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label); push_error(label)
func dismiss(sim) -> void:
	while not sim.notices.is_empty(): sim.command("confirm")
func advance(sim, ticks: int) -> void:
	for i in range(ticks): sim.step()

func empty_holders(sim) -> Array:
	return sim.towers.filter(func(t): return t.type == "" and not t.holder.begins_with("tower_elf"))

func sim_level(level_id: int, gold: int = 10000, seed_value: int = 42):
	var data := Levels.load_definition(level_id)
	check(not data.is_empty(), "level %d loads: %s" % [level_id, Levels.last_error])
	var sim = Sim.new(data, seed_value)
	dismiss(sim)
	sim.gold = gold
	return sim

func snapshot(sim) -> Array:
	return [sim.gold, sim.towers.duplicate(true), sim.soldiers.duplicate(true), sim.enemies.duplicate(true), sim.projectiles.duplicate(true), sim.modifiers.active.duplicate(true), sim.rng.state, sim.next_id]

func reject(sim, kind: String, args: Dictionary, label: String) -> void:
	var before := snapshot(sim)
	check(not sim.command(kind, args), label + " rejected")
	check(before == snapshot(sim), label + " atomic")

func enemy_at(sim, type: String, point: Vector2) -> Dictionary:
	var e: Dictionary = sim._spawn_enemy(type, 0)
	e.pos = point; e.hp = 10000; e.max_hp = 10000
	return e

func build_ready(sim, holder: String, kind: String, tier: int = 1) -> Dictionary:
	check(sim.command("build", {"id": holder, "type": kind}), kind + " build")
	advance(sim, 25)
	if tier >= 2:
		check(sim.command("upgrade", {"id": holder, "upgrade_to": "tower_" + kind + "_2"}), kind + " tier 2")
	if tier >= 3:
		check(sim.command("upgrade", {"id": holder, "upgrade_to": "tower_" + kind + "_3"}), kind + " tier 3")
	return sim.tower_by_id(holder)

func tier2_transactions(kind: String, price: int, total: int, refund: int) -> void:
	var sim = sim_level(2)
	var holders := empty_holders(sim)
	var site: String = holders[0].id
	var other_site: String = holders[1].id
	build_ready(sim, site, kind, 1)
	var args := {"id": site, "upgrade_to": "tower_" + kind + "_2"}
	sim.gold = price - 1; reject(sim, "upgrade", args, kind + " t2 insufficient")
	sim.gold = price
	reject(sim, "upgrade", {"id": "missing", "upgrade_to": args.upgrade_to}, kind + " t2 missing holder")
	reject(sim, "upgrade", {"id": other_site, "upgrade_to": args.upgrade_to}, kind + " t2 empty holder")
	reject(sim, "upgrade", {"id": site}, kind + " t2 missing target")
	reject(sim, "upgrade", {"id": site, "upgrade_to": "tower_" + kind + "_3"}, kind + " t2 locked tier 3")
	for other in Sim.TYPES:
		if other != kind: reject(sim, "upgrade", {"id": site, "upgrade_to": "tower_" + other + "_2"}, kind + " t2 cross family " + other)
	sim.command("pause"); reject(sim, "upgrade", args, kind + " t2 paused"); sim.command("pause")
	sim.notices.append("TIP_ARMOR"); reject(sim, "upgrade", args, kind + " t2 modal"); dismiss(sim)
	for outcome in ["victory", "defeat"]:
		sim.result = outcome; reject(sim, "upgrade", args, kind + " t2 " + outcome)
	sim.result = ""
	var old: Dictionary = sim.tower_by_id(site).duplicate(true)
	check(sim.command("upgrade", args) and sim.gold == 0, kind + " t2 exact funds commits")
	var tower: Dictionary = sim.tower_by_id(site)
	check(tower.template == args.upgrade_to and tower.spent == total, kind + " t2 tier and total")
	for key in ["id", "pos", "holder", "rally"]: check(tower[key] == old[key], kind + " t2 retains " + key)
	check(tower.pending.is_empty() and tower.shot_at == -1000 and not tower.has("layers"), kind + " t2 clean attack state")
	check(sim.upgrade_target(tower) == "", kind + " t2 level2 terminal")
	reject(sim, "upgrade", args, kind + " t2 duplicate")
	check(sim.sell_refund(tower) == total, kind + " t2 setup quote")
	check(sim.command("sell", {"id": site}) and sim.gold == total, kind + " t2 setup refund")
	check(sim.tower_by_id(site).spent == 0 and sim.tower_by_id(site).template == old.holder, kind + " t2 clean holder")
	check(sim.command("build", {"id": site, "type": kind}), kind + " t2 rebuild")
	reject(sim, "upgrade", args, kind + " t2 during construction")
	advance(sim, 25)
	sim.gold = 1000; check(sim.command("upgrade", args), kind + " t2 upgrade rebuilt")
	check(sim.command("wave"), kind + " t2 start wave")
	var gold: int = sim.gold
	check(sim.sell_refund(sim.tower_by_id(site)) == refund, kind + " t2 combat quote")
	check(sim.command("sell", {"id": site}) and sim.gold == gold + refund, kind + " t2 combat refund")
	check(sim.soldiers.all(func(s): return s.home != site or s.hp <= 0 and s.target == 0 and s.pending.is_empty()), kind + " t2 sale clears garrison combat")
	var campaign = Sim.new(Levels.load_definition(1), 1, true); dismiss(campaign)
	var csite: String = empty_holders(campaign)[0].id
	campaign.command("dev_add_gold"); campaign.command("build", {"id": csite, "type": kind})
	advance(campaign, 25)
	reject(campaign, "upgrade", {"id": csite, "upgrade_to": args.upgrade_to}, kind + " level 1 lock despite debug gold")

func tier3_transactions(kind: String, price: int, total: int) -> void:
	var sim = sim_level(4)
	var holders := empty_holders(sim)
	var site: String = holders[0].id
	var other_site: String = holders[1].id
	build_ready(sim, site, kind, 2)
	var args := {"id": site, "upgrade_to": "tower_" + kind + "_3"}
	sim.gold = price - 1; reject(sim, "upgrade", args, kind + " t3 insufficient")
	sim.gold = price
	reject(sim, "upgrade", {"id": "missing", "upgrade_to": args.upgrade_to}, kind + " t3 missing holder")
	reject(sim, "upgrade", {"id": other_site, "upgrade_to": args.upgrade_to}, kind + " t3 empty holder")
	reject(sim, "upgrade", {"id": site}, kind + " t3 missing target")
	for other in Sim.TYPES:
		if other != kind: reject(sim, "upgrade", {"id": site, "upgrade_to": "tower_" + other + "_3"}, kind + " t3 cross family")
	reject(sim, "upgrade", {"id": site, "upgrade_to": "tower_" + kind + "_1"}, kind + " t3 downgrade")
	sim.command("pause"); reject(sim, "upgrade", args, kind + " t3 paused"); sim.command("pause")
	sim.notices.append("TIP_ARMOR"); reject(sim, "upgrade", args, kind + " t3 modal"); dismiss(sim)
	for outcome in ["victory", "defeat"]:
		sim.result = outcome; reject(sim, "upgrade", args, kind + " t3 " + outcome)
	sim.result = ""
	var old: Dictionary = sim.tower_by_id(site).duplicate(true)
	check(sim.command("upgrade", args) and sim.gold == 0, kind + " t3 exact funds")
	var tower: Dictionary = sim.tower_by_id(site)
	for key in ["id", "pos", "holder", "rally"]: check(tower[key] == old[key], kind + " t3 retains " + key)
	check(tower.template == args.upgrade_to and tower.spent == total, kind + " t3 template and spent")
	reject(sim, "upgrade", args, kind + " t3 duplicate")
	reject(sim, "upgrade", {"id": site, "upgrade_to": "tower_" + kind + "_4"}, kind + " t3 unsupported fourth")
	check(tower.pending.is_empty() and tower.shot_at == -1000, kind + " t3 clean attack state")
	check(sim.sell_refund(tower) == total and sim.command("sell", {"id": site}) and sim.gold == total, kind + " t3 setup refund")
	check(sim.tower_by_id(site).spent == 0 and sim.tower_by_id(site).type == "", kind + " t3 restores holder")
	var battle = sim_level(4); build_ready(battle, site, kind, 2)
	check(battle.command("wave") and battle.command("upgrade", args), kind + " t3 upgrades during wave")
	var gold: int = battle.gold
	check(battle.sell_refund(battle.tower_by_id(site)) == roundi(total * 0.6), kind + " t3 combat quote")
	check(battle.command("sell", {"id": site}) and battle.gold == gold + roundi(total * 0.6), kind + " t3 combat refund")
	var base = sim_level(4); base.command("build", {"id": site, "type": kind})
	reject(base, "upgrade", args, kind + " t3 construction")
	advance(base, 25); reject(base, "upgrade", args, kind + " t3 skip tier 2")
	for lid in [2, 3]:
		var locked = Sim.new(Levels.load_definition(lid), 1, true); dismiss(locked)
		locked.command("dev_add_gold")
		var lid_site: String = empty_holders(locked)[0].id
		build_ready(locked, lid_site, kind, 2)
		reject(locked, "upgrade", {"id": lid_site, "upgrade_to": args.upgrade_to}, kind + " level %d remains locked" % lid)

func garrison_footmen() -> void:
	var sim = sim_level(2)
	var site: String = empty_holders(sim)[0].id
	build_ready(sim, site, "barrack", 1)
	advance(sim, 100)
	check(sim.soldiers.size() == 3, "militia fixture")
	var soldier: Dictionary = sim.soldiers[0]
	var e := enemy_at(sim, "enemy_fat_orc", soldier.pos + Vector2(10, 0))
	soldier.hp = 3; soldier.flip = true; soldier.rallying = false
	soldier.target = e.id; e.blockers = [soldier.id]; e.blocker = soldier.id
	sim._melee(soldier, e, sim.templates[soldier.template])
	var started: int = sim.tick
	sim.soldiers[1].hp = 7; sim.soldiers[1].pos += Vector2(30, 0); sim.soldiers[1].rallying = true
	sim.damage(sim.soldiers[2], 999, 1)
	var old: Array = sim.soldiers.duplicate(true)
	var dead_id: int = sim.soldiers[2].id
	check(sim.command("upgrade", {"id": site, "upgrade_to": "tower_barrack_2"}), "mixed garrison upgrade")
	var tower: Dictionary = sim.tower_by_id(site)
	check(sim.soldiers.size() == 2 and tower.slots[2] == 0, "only live slots replaced; dead slot eligible")
	for s: Dictionary in sim.soldiers:
		check(s.template == "soldier_footmen" and s.hp == 100 and s.max_hp == 100, "fresh full-health footman")
		check(s.pos == old[s.slot].pos and s.pending.is_empty() and s.rally_pending, "footman retains pos and cancels hit")
		check(not old.any(func(o): return o.id == s.id), "footman new entity id")
	check(sim.unit_by_id(dead_id).is_empty() and sim.unit_by_id(old[0].id).is_empty(), "old soldiers and corpse removed")
	var replacement: Dictionary = sim.soldiers[0]
	check(replacement.flip and replacement.target == e.id and e.blockers == [replacement.id] and e.blocker == replacement.id, "block references transferred atomically")
	check(replacement.attack_at == started + 42 and replacement.attack_started_at == started, "melee timestamp inherited into 42-tick period")
	check(sim.soldiers[1].attack_started_at == 0 and sim.soldiers[1].attack_at == 42, "moving soldier retains source zero timestamp")
	var info: Dictionary = Info.snapshot(replacement, sim.templates, sim.data.ui.strings)
	check(info.hp_max == 100 and info.damage_min == 4 and info.damage_max == 6 and is_equal_approx(info.armor, 0.15), "footman info values")
	sim._soldier_step(replacement)
	check(replacement.target == 0 and e.blockers.is_empty() and e.blocker == 0 and replacement.pending.is_empty(), "new rally releases transferred block")
	check(e.hp == 10000, "old pending strike never resolves")
	sim._barrack_step(tower, sim.tower_template(tower))
	check(tower.door_state == "opening", "missing slot opens door")
	var opened_at: int = sim.tick
	for i in range(4): sim.tick += 1; sim._barrack_step(tower, sim.tower_template(tower))
	check(sim.soldiers.size() == 2, "no soldier before 5-frame door")
	sim.tick = opened_at + 5; sim._barrack_step(tower, sim.tower_template(tower))
	check(sim.soldiers.size() == 3 and sim.soldiers.all(func(s): return s.template == "soldier_footmen"), "missing footman exits after door")
	for i in range(25): sim.tick += 1; sim._barrack_step(tower, sim.tower_template(tower))
	check(sim.soldiers.size() == 3 and tower.door_state == "closed", "door closes without duplicate spawn")
	var rally := Vector2.ZERO
	var center: Vector2 = tower.pos + Sim.vec(sim.tower_template(tower).tower.range_offset)
	for dx in range(-150, 151):
		for dy in range(-105, 106):
			var point: Vector2 = tower.pos + Vector2(dx, dy)
			if Sim.distance(point, center) > 145 and Sim.distance(point, center) <= 150 and sim.valid_ground(point): rally = point; break
		if rally != Vector2.ZERO: break
	check(rally != Vector2.ZERO and sim.command("rally", {"id": site, "pos": rally}), "upgraded rally 145-150 band")
	var outside: Vector2 = center + Vector2(151, 0)
	var expected: Vector2 = sim.resolve_rally_point(tower, outside)
	check(sim.command("rally", {"id": site, "pos": outside}) == expected.is_finite() and (not expected.is_finite() or tower.rally.is_equal_approx(expected)), "upgraded rally edge clamp")
	replacement.rally_pending = false; replacement.rallying = false; replacement.pending = {}
	sim.tick = started + 41; sim._melee(replacement, e, sim.templates.soldier_footmen)
	check(replacement.pending.is_empty(), "footman cooldown at 41")
	sim.tick += 1; sim._melee(replacement, e, sim.templates.soldier_footmen)
	check(replacement.pending.at == sim.tick + 5, "footman ready at 42 with 5-frame hit")
	var hp: float = e.hp
	for i in range(4): sim.tick += 1; sim._melee(replacement, e, sim.templates.soldier_footmen)
	check(e.hp == hp, "footman no early damage")
	sim.tick += 1; sim._melee(replacement, e, sim.templates.soldier_footmen)
	check(hp - e.hp >= 2.8 - 0.001 and hp - e.hp <= 4.2 + 0.001, "footman 4-6 physical damage through orc armor")
	check(is_equal_approx(sim.damage(replacement, 10, 2), 8.5), "footman 15 percent armor")
	sim.damage(replacement, 999, 1)
	var death: int = sim.tick
	for i in range(299): sim.tick += 1; sim._barrack_step(tower, sim.tower_template(tower))
	check(tower.slots[0] < 0, "footman 10s replacement wait")
	sim.tick = death + 300
	for i in range(7): sim._barrack_step(tower, sim.tower_template(tower)); sim.tick += 1
	check(sim.unit_by_id(tower.slots[0]).template == "soldier_footmen", "dead footman replenishes as footman")
	var opening = sim_level(2); build_ready(opening, site, "barrack", 1)
	check(opening.command("upgrade", {"id": site, "upgrade_to": "tower_barrack_2"}), "upgrade during initial door")
	advance(opening, 100)
	check(opening.soldiers.size() == 3 and opening.soldiers.all(func(s): return s.template == "soldier_footmen"), "no militia leftovers")

func garrison_knights() -> void:
	var sim = sim_level(4)
	var site: String = empty_holders(sim)[0].id
	build_ready(sim, site, "barrack", 2)
	advance(sim, 100)
	check(sim.soldiers.size() == 3, "three footmen fixture")
	var s: Dictionary = sim.soldiers[0]
	var enemy := enemy_at(sim, "enemy_fat_orc", s.pos + Vector2(10, 0))
	s.hp = 3; s.flip = true; s.target = enemy.id; enemy.blockers = [s.id]; enemy.blocker = s.id
	sim._melee(s, enemy, sim.templates.soldier_footmen)
	sim.soldiers[1].pos += Vector2(30, 0); sim.soldiers[1].rallying = true
	sim.damage(sim.soldiers[2], 999, 1)
	var before: Array = sim.soldiers.duplicate(true)
	var started: int = sim.tick
	check(sim.command("upgrade", {"id": site, "upgrade_to": "tower_barrack_3"}), "replace footmen with knights")
	check(sim.soldiers.size() == 2 and sim.tower_by_id(site).slots[2] == 0, "knight dead slot available")
	for knight: Dictionary in sim.soldiers:
		check(knight.template == "soldier_knight" and knight.hp == 150 and knight.max_hp == 150 and knight.pending.is_empty(), "full health knight")
		check(knight.pos == before[knight.slot].pos and knight.rally_pending and not before.any(func(o): return o.id == knight.id), "knight pos preserved")
	check(sim.soldiers[0].flip and enemy.blocker == sim.soldiers[0].id and enemy.blockers == [sim.soldiers[0].id], "knight blocker transfer")
	check(sim.soldiers[0].attack_at == started + 42 and sim.soldiers[0].attack_started_at == started, "knight attack timestamp")
	check(before.all(func(o): return sim.unit_by_id(o.id).is_empty()), "old footmen removed")
	var info: Dictionary = Info.snapshot(sim.soldiers[0], sim.templates, sim.data.ui.strings)
	check(info.hp_max == 150 and info.damage_min == 8 and info.damage_max == 12 and is_equal_approx(info.armor, 0.3), "knight info values")
	advance(sim, 100)
	check(sim.soldiers.size() == 3 and sim.soldiers.all(func(k): return k.template == "soldier_knight"), "door refills missing knight")
	check(sim.command("sell", {"id": site}) and sim.soldiers.all(func(k): return k.hp <= 0 and k.pending.is_empty() and k.target == 0), "sale retires knights")
	var opening = sim_level(4); build_ready(opening, site, "barrack", 2); advance(opening, 2)
	check(opening.command("upgrade", {"id": site, "upgrade_to": "tower_barrack_3"}), "knight upgrade during door")
	advance(opening, 100)
	check(opening.soldiers.size() == 3 and opening.soldiers.all(func(k): return k.template == "soldier_knight"), "no footmen leftovers")

func ranged_upgrade(level_id: int, from_tier: int, kind: String, period: int, release: int, bullet_name: String, expected_range: float) -> void:
	var sim = sim_level(level_id)
	var site: String = empty_holders(sim)[0].id
	var tower := build_ready(sim, site, kind, from_tier)
	var e := enemy_at(sim, "enemy_fat_orc", tower.pos + Vector2(60, 0))
	tower.attack_at = sim.tick; sim._tower_step(tower)
	check(not tower.pending.is_empty(), "%s t%d old pending attack" % [kind, from_tier + 1])
	var old_bullet: String = sim.tower_template(tower).attacks.list[0].bullet
	sim._projectile(old_bullet, e.id, tower.pos + Vector2(0, 50), e.pos, 1)
	var airborne: Dictionary = sim.projectiles[0].duplicate(true)
	check(sim.command("upgrade", {"id": site, "upgrade_to": "tower_%s_%d" % [kind, from_tier + 1]}), "%s upgrade mid attack" % kind)
	tower = sim.tower_by_id(site)
	check(sim.projectiles[0] == airborne and tower.pending.is_empty(), "%s preserves airborne projectile and cancels windup" % kind)
	var at: int = sim.tick
	for i in range(period - 1): sim.tick += 1; sim._tower_step(tower)
	check(tower.pending.is_empty(), "%s new full cooldown boundary" % kind)
	sim.tick += 1; sim._tower_step(tower)
	var expected_release: int = sim.source_wait_ticks(sim.tick, float(sim.tower_template(tower).attacks.list[0].shoot_time)) if kind == "engineer" else release
	check(sim.tick == at + period and tower.pending.at == sim.tick + expected_release, "%s source attack and release timing" % kind)
	for i in range(expected_release - 1): sim.tick += 1; sim._tower_step(tower)
	check(sim.projectiles.size() == 1, "%s no premature projectile" % kind)
	sim.tick += 1; sim._tower_step(tower)
	check(sim.projectiles.size() == 2 and sim.projectiles[1].template == bullet_name, "%s old and new projectiles coexist" % kind)
	var hp: float = e.hp
	var old_p: Dictionary = sim.projectiles[0]
	for i in range(100):
		sim.tick += 1; sim._bullet_step(old_p)
		if old_p.done: break
	check(old_p.done and e.hp < hp, "%s old projectile still damages" % kind)
	tower.pending = {}; tower.attack_at = sim.tick
	var range_center: Vector2 = tower.pos + Sim.vec(sim.tower_template(tower).tower.range_offset)
	e.pos = range_center + Vector2(expected_range + 0.1, 0); sim._tower_step(tower)
	check(tower.pending.is_empty(), "%s outside range %.0f" % [kind, expected_range])
	e.pos = range_center + Vector2(expected_range, 0); sim._tower_step(tower)
	check(not tower.pending.is_empty(), "%s inclusive range %.0f" % [kind, expected_range])
	if from_tier == 1 and kind == "mage":
		var saved: Vector2 = e.pos
		e.pos = range_center + Vector2(expected_range + 17, 0)
		sim.tick = tower.pending.at; sim._tower_step(tower)
		check(sim.projectiles[-1].target == 0 and sim.projectiles[-1].to == saved, "mage escaped windup fires toward saved point")
	elif from_tier == 1 and kind == "engineer":
		var saved: Vector2 = tower.pending.aim
		e.hp = 0; sim.tick = tower.pending.at; sim._tower_step(tower)
		check(sim.projectiles[-1].to == saved, "artillery dead windup target keeps saved ground point")

func projectiles_and_enemies() -> void:
	for name in ["bolt_1", "bolt_2"]:
		var sim = sim_level(2)
		var e := enemy_at(sim, "enemy_fat_orc", Vector2(500, 400))
		sim.templates.enemy_fat_orc.health.magic_armor = 0.25
		var hit: Vector2 = e.pos + Sim.vec(sim.templates[e.template].unit.hit_offset)
		sim._projectile(name, e.id, hit - Vector2(100, 0), hit, 1)
		var p: Dictionary = sim.projectiles[-1]
		sim._bullet_step(p); check(p.speed == 30 and p.pos == p.from, name + " initial speed")
		sim.tick += 1; sim._bullet_step(p)
		check(p.speed == 300 and p.pos == p.from + Vector2(10, 0), name + " quantized acceleration")
		e.pos += Vector2(3, 5); sim.tick += 1; sim._bullet_step(p)
		check(p.to == e.pos + Sim.vec(sim.templates[e.template].unit.hit_offset), name + " tracks hit offset")
		var hp: float = e.hp
		for i in range(80):
			if p.done: break
			sim.tick += 1; sim._bullet_step(p)
		var b: Dictionary = sim.templates[name].bullet
		check(p.done and p.pos == p.to and p.speed <= 300, name + " reaches endpoint")
		check(hp - e.hp >= b.damage_min * 0.75 and hp - e.hp <= b.damage_max * 0.75, name + " magic armor")
		check(sim.effects.any(func(f): return f.template == "fx_bolt_hit"), name + " hit fx")
		for reason in ["dead", "teleport", "removed"]:
			sim.projectiles.clear(); sim.effects.clear(); e.pos = Vector2(500, 400); e.hp = 10000
			hit = e.pos + Sim.vec(sim.templates[e.template].unit.hit_offset)
			sim._projectile(name, e.id, hit - Vector2(50, 0), hit, 1); p = sim.projectiles[-1]
			if reason == "dead": e.hp = 0
			elif reason == "teleport": e.pos.x += 129
			else: sim.enemies.erase(e)
			hp = e.hp
			for i in range(80):
				if p.done: break
				sim.tick += 1; sim._bullet_step(p)
			check(p.done and e.hp == hp and p.pos == hit and sim.effects.size() == 1, name + " " + reason + " endpoint")
			if reason == "teleport": check(p.target_invalid, name + " permanent teleport cutoff")
	for name in ["bomb", "bomb_dynamite", "bomb_black"]:
		var sim = sim_level(4)
		var center := Vector2(500, 400)
		var radius: float = 67.199 if name == "bomb_black" else 62.399
		sim._projectile(name, 0, center + Vector2(0, 57), center, 31.0 / 30.0)
		var p: Dictionary = sim.projectiles[-1]
		for i in range(30): sim.tick += 1; sim._bullet_step(p)
		check(not p.done, name + " waits 31 ticks")
		var impact: Vector2 = Sim.Projectile.sample_bomb(p, sim.templates[name].bullet, 31.0 / 30.0).pos
		var a := enemy_at(sim, "enemy_fat_orc", impact)
		var edge := enemy_at(sim, "enemy_fat_orc", impact + Vector2(radius, 0))
		var outside := enemy_at(sim, "enemy_fat_orc", impact + Vector2(radius + 0.15, 0))
		sim.tick += 1; sim._bullet_step(p)
		var t: Dictionary = sim.templates[name].bullet
		check(is_equal_approx(10000 - a.hp, float(t.damage_max) * 0.862), name + " center damage")
		check(absf(10000 - edge.hp - float(t.damage_min) * 0.862) < 0.001 and outside.hp == 10000, name + " edge falloff")
	var water = sim_level(4); var wpos := Vector2(552, 385)
	var terrain: Dictionary = water.data.terrain
	var wx := ceili((wpos.x - float(terrain.ox)) / 16.0) - 1
	var wy := ceili((wpos.y - float(terrain.oy)) / 16.0) - 1
	terrain.grid[wx][wy] = 2
	var sounds: Array = []
	water.event.connect(func(kind, payload):
		if kind == "sound": sounds.append(payload.id))
	water._projectile("bomb_black", 0, wpos + Vector2(0, 57), wpos, 31.0 / 30.0)
	var wp: Dictionary = water.projectiles[-1]; water.tick += 31; water._bullet_step(wp)
	check(water.effects.any(func(f): return f.template == "fx_explosion_water") and not water.effects.any(func(f): return f.template == "decal_bomb_crater") and sounds.has("RTWaterExplosion"), "water bomb splash and sound")
	for name in ["arrow_3", "bolt_3"]:
		var sim = sim_level(4)
		var e := enemy_at(sim, "enemy_fat_orc", Vector2(500, 400))
		var point: Vector2 = e.pos + Sim.vec(sim.templates[e.template].unit.hit_offset)
		sim._projectile(name, e.id, point - Vector2(50, 0), point, 20.0 / 30.0)
		var p: Dictionary = sim.projectiles[-1]
		for i in range(80):
			sim.tick += 1; sim._bullet_step(p)
			if p.done: break
		var dmg: float = 10000 - e.hp
		check(p.done and dmg >= (11 * 0.7 if name == "arrow_3" else 47) and dmg <= (20 * 0.7 if name == "arrow_3" else 82), name + " damage and armor")
		if name == "arrow_3": check(sim.tick - p.at == 20, "arrow_3 flight 20 frames")
	var es = sim_level(4)
	var brigand: Dictionary = es._spawn_enemy("enemy_brigand", 0)
	check(brigand.max_hp == 264 and es.templates.enemy_brigand.health.armor == 0.5, "brigand hp and armor")
	check(is_equal_approx(es.damage(brigand, 10, 2), 5) and is_equal_approx(es.damage(brigand, 10, 4), 10), "brigand physical/magic")
	var bandit: Dictionary = es._spawn_enemy("enemy_bandit", 0)
	check(bandit.max_hp == 115 and es.templates.enemy_bandit.dodge.chance == 0.5 and es.templates.enemy_bandit.dodge.silent, "bandit dodge")
	var knight: Dictionary = es._soldier("soldier_knight", "", 0, bandit.pos, bandit.pos)
	bandit.hp = 10000; var dodged := 0
	for i in range(200):
		knight.pending = {}; knight.attack_at = es.tick
		es._melee(knight, bandit, es.templates.soldier_knight)
		es.tick += 4; es._melee(knight, bandit, es.templates.soldier_knight)
		if knight.pending.get("dodged", false): dodged += 1
		es.tick += 1; es._melee(knight, bandit, es.templates.soldier_knight)
	check(dodged > 70 and dodged < 130 and bandit.hp < 10000, "bandit 50 percent dodge")
	check(es.alerts.count("enemy_bandit") == 1 and es.alerts.count("enemy_brigand") == 1, "new enemy alerts once")
	es._spawn_enemy("enemy_bandit", 0); check(es.alerts.count("enemy_bandit") == 1, "alert not repeated")

func ranger_suite() -> void:
	var sim = sim_level(5)
	var holders := empty_holders(sim)
	var site: String = holders[0].id
	var site2: String = holders[1].id
	build_ready(sim, site, "archer", 3)
	var args := {"id": site, "upgrade_to": "tower_ranger"}
	sim.gold = 229; reject(sim, "upgrade", args, "ranger insufficient")
	sim.gold = 230; sim.paused = true; reject(sim, "upgrade", args, "ranger paused"); sim.paused = false
	check(sim.command("upgrade", args) and sim.gold == 0, "ranger exact funds")
	var tower: Dictionary = sim.tower_by_id(site)
	check(tower.spent == 570 and tower.type == "archer" and sim.upgrade_target(tower) == "", "ranger cost/family/terminal")
	reject(sim, "upgrade", args, "ranger duplicate")
	for power in ["poison", "thorn"]:
		for level in range(1, 4):
			var price := 225 if level == 1 else 175
			var pargs := {"id": site, "power": power}
			sim.gold = price - 1; reject(sim, "upgrade_power", pargs, power + " short " + str(level))
			sim.gold = price; sim.paused = true; reject(sim, "upgrade_power", pargs, "skill paused"); sim.paused = false
			sim.notices.append("TEST"); reject(sim, "upgrade_power", pargs, "skill modal"); sim.notices.clear()
			check(sim.command("upgrade_power", pargs) and sim.gold == 0 and tower.powers[power] == level, power + " level " + str(level))
		check(sim.power_price(tower, power) == -1, power + " max quote")
		reject(sim, "upgrade_power", {"id": site, "power": power}, power + " max rejected")
	check(tower.spent == 1720 and sim.sell_refund(tower) == 1720, "ranger setup refund")
	sim.wave = 1; check(sim.sell_refund(tower) == 1032, "ranger combat refund")
	sim.gold = 0; check(sim.command("sell", {"id": site}) and sim.gold == 1032, "ranger sell commits")
	reject(sim, "upgrade_power", {"id": site, "power": "poison"}, "empty tower skill")
	reject(sim, "upgrade_power", {"id": "missing", "power": "poison"}, "missing tower skill")
	reject(sim, "upgrade_power", {"id": site, "power": "other"}, "unknown skill")
	for lid in range(1, 5):
		check(Levels.load_definition(lid).templates.has("tower_ranger") == (lid >= 4), "ranger unlocked from level 4 (%d)" % lid)
	# Poison stacking, immunity, movement slow & kill reward
	sim = sim_level(5); build_ready(sim, site, "archer", 3); sim.command("upgrade", {"id": site, "upgrade_to": "tower_ranger"})
	tower = sim.tower_by_id(site)
	var e := enemy_at(sim, "enemy_ogre", tower.pos + Vector2(0, 90))
	var hp: float = e.hp
	check(sim.modifiers.apply(sim, "mod_ranger_poison", e, 1, site) and is_equal_approx(sim.modifiers.speed(e.id, sim), 0.9), "apply poison and slow")
	var born: int = sim.tick
	for dt in range(1, 91):
		sim.tick = born + dt; sim.modifiers.step(sim)
		if dt in [1, 30, 31, 60, 61, 89, 90]:
			var hits := 1 if dt < 31 else (2 if dt < 61 else 3)
			check(e.hp == hp - hits * 5, "poison tick boundary " + str(dt))
	check(sim.modifiers.active.is_empty() and sim.modifiers.speed(e.id, sim) == 1, "poison expires restores speed")
	for i in range(4): check(sim.modifiers.apply(sim, "mod_ranger_poison", e, 1, site), "poison stack " + str(i))
	check(not sim.modifiers.apply(sim, "mod_ranger_poison", e, 1, site) and sim.modifiers.count(e.id, "mod_ranger_poison") == 4, "poison 4-stack cap")
	check(is_equal_approx(sim.modifiers.speed(e.id, sim), pow(0.9, 4)), "multiplicative poison slow")
	check(sim.modifiers.apply(sim, "mod_ranger_poison", e, 2, site) and sim.modifiers.count(e.id, "mod_ranger_poison") == 1, "higher poison replaces lower")
	check(not sim.modifiers.apply(sim, "mod_ranger_poison", e, 1, site), "lower poison cannot replace higher")
	sim.modifiers.clear(sim)
	var spider := enemy_at(sim, "enemy_spider_small", tower.pos + Vector2(20, 90))
	check(not sim.modifiers.apply(sim, "mod_ranger_poison", spider, 3, site), "spider poison immunity")
	e.hp = 1; sim.modifiers.apply(sim, "mod_ranger_poison", e, 3, site); sim.tick += 1
	var kills: int = sim.kills; sim.modifiers.step(sim)
	check(e.hp == 0 and sim.kills == kills + 1 and not sim.modifiers.has(e.id, "mod_ranger_poison"), "poison kill once and cleans")
	sim.modifiers.step(sim); check(sim.kills == kills + 1, "no duplicate kill reward")
	# Moving slow + two-tower stacking + armor bypass
	var mover: Dictionary = sim._spawn_enemy("enemy_goblin", 0, 0)
	var baseline: Dictionary = mover.duplicate(true); var origin: Vector2 = mover.pos
	sim._enemy_step(baseline)
	check(sim.modifiers.apply(sim, "mod_ranger_poison", mover, 1, site), "moving poison")
	sim._enemy_step(mover)
	check(is_equal_approx(mover.pos.distance_to(origin), baseline.pos.distance_to(origin) * 0.9), "poison slows actual movement")
	sim.tick += 30; sim.modifiers.step(sim)
	check(sim.modifiers.apply(sim, "mod_ranger_poison", mover, 1, site2) and sim.modifiers.active.filter(func(m): return m.visible).size() == 1, "two-tower poison visibility")
	sim.tick += 60; sim.modifiers.step(sim)
	check(sim.modifiers.count(mover.id, "mod_ranger_poison") == 1 and is_equal_approx(sim.modifiers.speed(mover.id, sim), 0.9), "older poison expiry keeps newer")
	sim.tick += 30; sim.modifiers.step(sim); check(sim.modifiers.speed(mover.id, sim) == 1, "last poison releases slow")
	var armored := enemy_at(sim, "enemy_brigand", tower.pos + Vector2(0, 90))
	check(sim.damage(armored, 10, 2) == 5 and sim.damage(armored, 10, 65536 | 2048) == 10, "poison bypasses physical armor")
	sim.templates.enemy_brigand.health.poison_armor = 0.25
	check(sim.damage(armored, 20, 65536 | 2048) == 15, "poison respects poison armor")
	# Ranger cadence, reservation, retarget & sale persistence
	sim = sim_level(5); build_ready(sim, site, "archer", 3); sim.command("upgrade", {"id": site, "upgrade_to": "tower_ranger"})
	tower = sim.tower_by_id(site); e = enemy_at(sim, "enemy_ogre", tower.pos + Vector2(0, 90))
	var shots: Array = []
	sim.event.connect(func(kind, ev):
		if kind == "ranger_shot": shots.append(ev.duplicate()))
	for i in range(70): sim.tick += 1; Ranger.step(sim, tower)
	check(shots.size() >= 4 and shots[0].tick == 25 + 12 + 4, "ranger cadence and initial windup")
	for i in range(shots.size()):
		check(shots[i].sid == 3 + i % 2, "alternating shooter " + str(i))
		if i > 0: check(shots[i].tick - shots[i - 1].tick == 12, "strict 12-tick cadence")
	var e2 := enemy_at(sim, "enemy_fat_orc", tower.pos + Vector2(30, 90))
	sim.command("upgrade_power", {"id": site, "power": "poison"})
	sim.projectiles.clear(); tower.pending = {}; tower.attack_at = sim.tick; tower.ranger.animation_until = sim.tick
	Ranger.step(sim, tower); var first_target: int = tower.pending.target
	sim.tick += 12; Ranger.step(sim, tower)
	check(not tower.pending.is_empty() and tower.pending.target != first_target, "poison reserves in-flight target")
	var pbullet: Dictionary = sim.projectiles[0]
	check(pbullet.poison_level == 1 and pbullet.source == site, "projectile snapshots poison level")
	var victim: Dictionary = sim.unit_by_id(pbullet.target)
	pbullet.to = victim.pos + sim.vec(sim.templates[victim.template].unit.hit_offset)
	pbullet.from = pbullet.to; pbullet.at = sim.tick - pbullet.duration
	sim._bullet_step(pbullet)
	check(sim.modifiers.has(victim.id, "mod_ranger_poison"), "projectile applies poison")
	sim.command("sell", {"id": site}); sim.tick += 1; sim.modifiers.step(sim)
	check(sim.modifiers.has(victim.id, "mod_ranger_poison") and e2.hp > 0, "sale preserves applied poison")
	# Dead windup retarget + launched poison arrow survives sale
	sim = sim_level(5); build_ready(sim, site, "archer", 3); sim.command("upgrade", {"id": site, "upgrade_to": "tower_ranger"})
	tower = sim.tower_by_id(site)
	var dead_e := enemy_at(sim, "enemy_ogre", tower.pos + Vector2(0, 90))
	var repl_e := enemy_at(sim, "enemy_ogre", tower.pos + Vector2(20, 90))
	sim.command("upgrade_power", {"id": site, "power": "poison"})
	tower.attack_at = sim.tick; Ranger.step(sim, tower)
	var first_u: Dictionary = sim.unit_by_id(tower.pending.target)
	first_u.hp = 0; sim.tick += 4; Ranger.step(sim, tower)
	check(sim.projectiles.size() == 1 and sim.projectiles[0].target != first_u.id and dead_e.id != repl_e.id, "dead windup retargets nearby")
	var lb: Dictionary = sim.projectiles[0]; var surv: Dictionary = sim.unit_by_id(lb.target)
	sim.command("sell", {"id": site})
	lb.to = surv.pos + sim.vec(sim.templates[surv.template].unit.hit_offset)
	lb.from = lb.to; lb.at = sim.tick - lb.duration; sim._bullet_step(lb)
	check(sim.modifiers.has(surv.id, "mod_ranger_poison"), "launched poison arrow survives tower sale")
	# Thorn levels 1-3, poison extension, shared 7.2s protection, bans, min targets & sale cancel
	for level in range(1, 4):
		sim = sim_level(5); build_ready(sim, site, "archer", 3); sim.command("upgrade", {"id": site, "upgrade_to": "tower_ranger"})
		tower = sim.tower_by_id(site)
		for i in range(level): sim.command("upgrade_power", {"id": site, "power": "thorn"})
		var base_tick: int = sim.tick
		for i in range(10): enemy_at(sim, "enemy_ogre", tower.pos + Vector2(i * 2, 80))
		for dt in [269, 270, 286, 287]:
			sim.tick = base_tick + dt; Ranger._thorn(sim, tower, tower.pos + sim.vec(sim.tower_template(tower).tower.range_offset))
			check(sim.modifiers.active.size() == (2 + 2 * level if dt == 287 else 0), "thorn count/windup %d/%d" % [level, dt])
		var m: Dictionary = sim.modifiers.active[0]; var rooted: Dictionary = sim.unit_by_id(m.target)
		check(rooted.stun_count == 1 and m.expires == sim.tick + 18 + level * 30, "thorn duration %d" % level)
		var rhp: float = rooted.hp
		sim.tick = m.loop_at + 14; sim.modifiers.step(sim); check(rooted.hp == rhp, "no early thorn dmg")
		sim.tick += 1; sim.modifiers.step(sim); check(rooted.hp == rhp - 20, "thorn first dmg")
		sim.tick = m.expires + 1; sim.modifiers.step(sim); check(rooted.stun_count == 1 and m.phase == "end", "stun persists through end anim")
		sim.tick += 6; sim.modifiers.step(sim); check(rooted.stun_count == 0 and sim.modifiers.active.is_empty(), "thorn releases stun")
	sim = sim_level(5); build_ready(sim, site, "archer", 3); sim.command("upgrade", {"id": site, "upgrade_to": "tower_ranger"})
	build_ready(sim, site2, "archer", 3); sim.command("upgrade", {"id": site2, "upgrade_to": "tower_ranger"})
	tower = sim.tower_by_id(site); var other_t: Dictionary = sim.tower_by_id(site2)
	other_t.pos = tower.pos + Vector2(10, 0)
	for i in range(3): sim.command("upgrade_power", {"id": site, "power": "poison"})
	sim.command("upgrade_power", {"id": site, "power": "thorn"})
	sim.command("upgrade_power", {"id": site2, "power": "thorn"})
	e = enemy_at(sim, "enemy_ogre", tower.pos + Vector2(0, 90))
	e2 = enemy_at(sim, "enemy_ogre", tower.pos + Vector2(20, 90))
	sim.modifiers.apply(sim, "mod_ranger_poison", e, 3, site)
	sim.tick += 270; Ranger._thorn(sim, tower, tower.pos)
	sim.tick += 17; Ranger._thorn(sim, tower, tower.pos)
	var roots: Array = sim.modifiers.active.filter(func(m): return m.template == "mod_thorn" and m.target == e.id)
	check(roots.size() == 1 and roots[0].expires - roots[0].loop_at == 75, "poison extends root by poison level")
	Ranger._thorn(sim, other_t, other_t.pos)
	check(sim.modifiers.count(e.id, "mod_thorn") == 1 and other_t.ranger.casting.is_empty(), "overlapping towers share thorn protection")
	sim.tick += 215; check(Ranger._thorn_targets(sim, other_t, other_t.pos, sim.templates.aura_ranger_thorn.aura).is_empty(), "shared protection lasts 7.2s")
	sim.tick += 1; check(Ranger._thorn_targets(sim, other_t, other_t.pos, sim.templates.aura_ranger_thorn.aura).size() == 2, "shared protection expires at 7.2s")
	other_t.ranger.thorn_ts = sim.tick - 270; Ranger._thorn(sim, other_t, other_t.pos)
	check(not other_t.ranger.casting.is_empty(), "second tower starts thorn windup")
	sim.command("sell", {"id": site2}); advance(sim, 18)
	check(sim.modifiers.count(e2.id, "mod_thorn") == 0, "sale cancels unlaunched thorn")
	sim.modifiers.clear(sim)
	e.vis = {"flags": 32, "bans": 0}; e2.vis = {"flags": 128, "bans": 0}; sim.tick += 300
	check(Ranger._thorn_targets(sim, tower, tower.pos, sim.templates.aura_ranger_thorn.aura).is_empty(), "boss and flying banned from thorn")
	sim.enemies.clear(); sim.spatial_tick = -1; e = enemy_at(sim, "enemy_ogre", tower.pos + Vector2(0, 90))
	tower.ranger.thorn_ts = float(sim.tick - 270); tower.ranger.casting = {}
	Ranger._thorn(sim, tower, tower.pos); check(tower.ranger.casting.is_empty(), "single target never triggers thorn")
	e2 = enemy_at(sim, "enemy_ogre", tower.pos + Vector2(20, 90)); tower.ranger.thorn_ts = float(sim.tick - 270)
	Ranger._thorn(sim, tower, tower.pos); sim.damage(e2, 100000, 1); sim.tick += 17; Ranger._thorn(sim, tower, tower.pos)
	check(not sim.modifiers.has(e.id, "mod_thorn"), "recheck min targets at impact")
	e.pending = {"target": 0}; e.casting = {"at": sim.tick}
	sim.modifiers.apply(sim, "mod_thorn", e, 1, site, 1)
	check(e.pending.is_empty() and e.casting.is_empty(), "root interrupts pending attacks and casting")
	origin = e.pos; sim._enemy_step(e)
	check(e.pos == origin and sim._predict(e, 1) == origin, "root freezes movement and prediction")
	sim.modifiers.clear(sim); sim._enemy_step(e)
	check(e.pos != origin and e.stun_count == 0, "root cleanup resumes movement")

func _run() -> void:
	tier2_transactions("barrack", 110, 180, 108)
	tier2_transactions("engineer", 220, 345, 207)
	tier2_transactions("mage", 160, 260, 156)
	for kind in Sim.TYPES:
		tier3_transactions(kind, {"archer": 160, "barrack": 150, "mage": 240, "engineer": 320}[kind], {"archer": 340, "barrack": 330, "mage": 500, "engineer": 665}[kind])
	garrison_footmen()
	garrison_knights()
	ranged_upgrade(2, 1, "mage", 46, 8, "bolt_2", 160.0)
	ranged_upgrade(2, 1, "engineer", 90, 12, "bomb_dynamite", 160.0)
	ranged_upgrade(4, 2, "archer", 15, 5, "arrow_3", 180.0)
	ranged_upgrade(4, 2, "mage", 46, 8, "bolt_3", 180.0)
	ranged_upgrade(4, 2, "engineer", 90, 12, "bomb_black", 180.0)
	projectiles_and_enemies()
	ranger_suite()
	var report := {"passed": failures.is_empty(), "checks": checks, "failures": failures}
	preload("res://tests/report_writer.gd").json_file("res://reports/tower_transactions_logic.json", report)
	print("TOWER_TRANSACTIONS: ", "PASS" if failures.is_empty() else JSON.stringify(failures), " checks=", checks)
	quit(0 if failures.is_empty() else 1)

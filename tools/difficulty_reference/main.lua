-- Run Dove's actual all/difficulty.lua (and kr1/upgrades.lua for stacking order)
-- against exported campaign templates to build the authoritative difficulty fixture.
function love.load()
  local ok, err = xpcall(function()
    local root = assert(os.getenv("DOVE_SOURCE_DIR"))
    local project = assert(os.getenv("DOVE_PROJECT"))
    package.path = root .. "/?.lua;" .. root .. "/all/?.lua;" .. root .. "/kr1/?.lua;" .. package.path
    require("lib.klua.table")
    require("all.constants")
    local GS = require("kr1.game_settings")
    local json = require("lib.json")
    local function read(p)
      local f = assert(io.open(p, "rb"))
      local text = f:read("*a")
      f:close()
      return text
    end
    local levels = {1, 5, 6, 8, 9, 10, 11, 12}
    local original = {}
    local level_templates = {}
    for _, id in ipairs(levels) do
      local def = json.decode(read(project .. string.format("/data/level%02d/definition.json", id)))
      level_templates[id] = def.templates
      for name, t in pairs(def.templates) do
        if original[name] == nil then
          original[name] = t
        end
      end
    end

    local skipped = {}
    local current = {}
    local function inert(name)
      if name == "necromancer_aura" then
        return {min_health_for_knight = 100}
      end
      if name == "controller_stage_16_overseer" then
        return nil
      end
      local at = {range = 0, max_range = 0, range_base = 0, cooldown = 1, cooldown_factor = 1, cooldown_base = 1, cooldown_inc = 0, cooldown_mixed_base = 1, cooldown_flying = 1, damage_min = 0, damage_max = 0}
      return {
        tower = {price = 0, damage_factor = 1},
        health = {hp_max = 0, armor = 0, armor_lvls = {}, dead_lifetime = 1, magic_armor = 0, spiked_armor = 0},
        health_level = {},
        powers = setmetatable({}, {__index = function(t, k) local v = {cooldown = k == "tree" and 0 or {}, cooldown_dec = 0, cooldown_mixed_dec = 0, cooldown_inc = 0}; rawset(t, k, v); return v end}),
        barrack = {rally_range = 0},
        attacks = {min_cooldown = 1, range = 0, list = {table.deepclone(at), table.deepclone(at), table.deepclone(at), table.deepclone(at)}},
        bullet = {damage_min = 0, damage_max = 0, damage_hooks = {}, reduce_armor = 0},
        dps = {damage_min = 0, damage_max = 0},
        aura = {damage_min = 0, damage_max = 0, damage_inc = 0, cooldown = 1},
        modifier = {damage_min = 0, damage_max = 0},
        boss_damage_config = {},
        ranged = {attacks = {table.deepclone(at)}},
        main_script = {},
        damage_min = 0, damage_max = 0, bounce_damage_min = 0, bounce_damage_max = 0,
        explosion_damage_min = 0, explosion_damage_max = 0, damage = 0, cooldown = 1,
      }
    end

    local E = {entities = current}
    function E:get_template(name)
      if current[name] ~= nil then return current[name] end
      skipped[name] = true
      local placeholder = inert(name)
      if placeholder ~= nil then
        current[name] = placeholder
      end
      return placeholder
    end
    function E:set_template(name, value)
      current[name] = value
    end
    function E:filter_templates(component)
      local out = {}
      for name, t in pairs(current) do
        if original[name] and t[component] then out[#out + 1] = t end
      end
      return out
    end
    package.loaded.entity_db = E

    local DI = require("all.difficulty")
    local UP = require("kr1.upgrades")

    local function project_template(name, t)
      local p = {}
      if t.enemy then
        p.enemy = {gold = t.enemy.gold, lives_cost = t.enemy.lives_cost}
      end
      if t.health then
        p.health = {
          hp_max = t.health.hp_max,
          armor = t.health.armor,
          magic_armor = t.health.magic_armor,
          instakill_resistance = t.health.instakill_resistance or 0,
        }
      end
      if t.motion then
        p.motion = {max_speed = t.motion.max_speed, speed_limit = t.motion.speed_limit}
      end
      if t.death_spawns and t.death_spawns.quantity ~= nil then
        p.death_spawns = {quantity = t.death_spawns.quantity}
      end
      if t.melee and t.melee.attacks then
        p.melee = {}
        for i, a in ipairs(t.melee.attacks) do
          p.melee[i] = {damage_min = a.damage_min, damage_max = a.damage_max, cooldown = a.cooldown}
        end
      end
      if t.ranged then
        p.ranged = {cooldown = t.ranged.cooldown, attacks = {}}
        for i, a in ipairs(t.ranged.attacks or {}) do
          p.ranged.attacks[i] = {cooldown = a.cooldown}
        end
      end
      if t.timed_attacks and t.timed_attacks.list then
        p.timed_attacks = {}
        for i, a in ipairs(t.timed_attacks.list) do
          p.timed_attacks[i] = {
            cooldown = a.cooldown,
            min_cooldown = a.min_cooldown,
            max_cooldown = a.max_cooldown,
            max_count = a.max_count,
            damage_min = a.damage_min,
            damage_max = a.damage_max,
            max_clones = a.max_clones,
            max_per_cast = a.max_per_cast,
          }
        end
      end
      if t.power_block_duration ~= nil then
        p.power_block_duration = t.power_block_duration
      end
      if t.tower and t.tower.price ~= nil then
        p.tower = {price = t.tower.price}
      end
      if name == "tower_arcane_wizard" and t.powers and t.powers.disintegrate then
        p.arcane_upper_damage = table.deepclone(t.powers.disintegrate.upper_damage)
      end
      if t.aura and (t.aura.damage_min ~= nil or t.aura.damage_max ~= nil) then
        p.aura = {damage_min = t.aura.damage_min, damage_max = t.aura.damage_max}
      end
      if t.modifier and t.modifier.duration ~= nil then
        p.modifier = {duration = t.modifier.duration}
      end
      if t.bullet and (t.bullet.damage_min ~= nil or t.bullet.damage_max ~= nil) then
        p.bullet = {damage_min = t.bullet.damage_min, damage_max = t.bullet.damage_max}
      end
      return p
    end

    local result = {
      source = json.decode(read(project .. "/data/campaign_content.json")).source,
      levels = levels,
      hero_xp_gain_per_difficulty_mode = {
        GS.hero_xp_gain_per_difficulty_mode[DIFFICULTY_EASY],
        GS.hero_xp_gain_per_difficulty_mode[DIFFICULTY_NORMAL],
        GS.hero_xp_gain_per_difficulty_mode[DIFFICULTY_HARD],
        GS.hero_xp_gain_per_difficulty_mode[DIFFICULTY_IMPOSSIBLE],
      },
      difficulties = {},
      veteran_with_max_upgrades = {},
    }

    for diff = 1, 4 do
      current = table.deepclone(original)
      E.entities = current
      DI:set_spell_hp_factor(1)
      DI:set_level(diff)
      DI:patch_templates()
      local projected = {}
      for name in pairs(original) do
        local p = project_template(name, current[name])
        if next(p) ~= nil then
          projected[name] = p
        end
      end
      result.difficulties[tostring(diff)] = projected
    end

    -- Verify stacking order: DI:patch_templates() followed by UP:patch_templates(6) on Veteran (3) and Impossible (4).
    for _, diff in ipairs({3, 4}) do
      current = table.deepclone(original)
      for _, t in pairs(current) do
        if type(t) == "table" and t.main_script == nil then t.main_script = {} end
      end
      E.entities = current
      current.power_fireball_control.user_power = {level = 0}
      current.power_thunder_control = {user_power = {}}
      DI:set_spell_hp_factor(1)
      DI:set_level(diff)
      DI:patch_templates()
      UP.levels = {}
      for _, key in ipairs(UP.display_order) do UP.levels[key] = 6 end
      UP.max_level = 6
      UP:set_list_id("1")
      UP:patch_templates(6)
      local prices = {}
      for name, t in pairs(original) do
        if t.tower and t.tower.price ~= nil then
          prices[name] = current[name].tower.price
        end
      end
      result.veteran_with_max_upgrades[tostring(diff)] = prices
    end

    local inert_list = {}
    for name in pairs(skipped) do inert_list[#inert_list + 1] = name end
    table.sort(inert_list)
    result.unpublished_inert_targets = inert_list

    local out_path = project .. "/tests/fixtures/dove_difficulty_source.json"
    local f = assert(io.open(out_path, "wb"))
    f:write(json.encode(result))
    f:close()
  end, debug.traceback)
  if not ok then
    local f = assert(io.open(assert(os.getenv("DOVE_PROJECT")) .. "/output/difficulty_reference.error", "wb"))
    f:write(err)
    f:close()
    io.stderr:write(err, "\n")
  end
  love.event.quit(ok and 0 or 1)
end

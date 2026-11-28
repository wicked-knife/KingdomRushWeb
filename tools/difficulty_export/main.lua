-- Evaluate immutable Dove difficulty constants and factors only.
local source = assert(os.getenv("DOVE_SOURCE_DIR"))
local destination = assert(os.getenv("DOVE_EXPORT_PATH"))

function love.load()
  local ok, err = xpcall(function()
    package.path = source .. "/?.lua;" .. source .. "/all/?.lua;" .. source .. "/kr1/?.lua;" .. package.path
    require("all.constants")
    local gs = require("kr1.game_settings")
    local json = require("lib.json")
    local function list4(tbl)
      assert(type(tbl) == "table" and tbl[1] ~= nil and tbl[2] ~= nil and tbl[3] ~= nil and tbl[4] ~= nil, "Expected 4-element difficulty factor table")
      return {tbl[1], tbl[2], tbl[3], tbl[4]}
    end
    local out = {
      max_difficulty = gs.max_difficulty,
      difficulties = {DIFFICULTY_EASY, DIFFICULTY_NORMAL, DIFFICULTY_HARD, DIFFICULTY_IMPOSSIBLE},
      constants = {
        DIFFICULTY_EASY = DIFFICULTY_EASY,
        DIFFICULTY_NORMAL = DIFFICULTY_NORMAL,
        DIFFICULTY_HARD = DIFFICULTY_HARD,
        DIFFICULTY_IMPOSSIBLE = DIFFICULTY_IMPOSSIBLE,
        F_FLYING = F_FLYING,
        IMPOSSIBLE_INSTAKILL_HP_THRESHOLD = 2000,
      },
      factors = {
        soldier_hp_max = list4(gs.difficulty_soldier_hp_max_factor),
        enemy_hp_max = list4(gs.difficulty_enemy_hp_max_factor),
        enemy_speed = list4(gs.difficulty_enemy_speed_factor),
        enemy_gold = list4(gs.difficulty_enemy_gold_factor),
        tower_gold = list4(gs.difficulty_tower_gold_factor),
        enemy_ranged_attack_cooldown = list4(gs.difficulty_enemy_ranged_attack_cooldown_factor),
        enemy_timed_attack_cooldown = list4(gs.difficulty_enemy_timed_attack_cooldown_factor),
        enemy_armor = list4(gs.difficulty_enemy_armor_factor),
        hero_xp_gain = {
          gs.hero_xp_gain_per_difficulty_mode[DIFFICULTY_EASY],
          gs.hero_xp_gain_per_difficulty_mode[DIFFICULTY_NORMAL],
          gs.hero_xp_gain_per_difficulty_mode[DIFFICULTY_HARD],
          gs.hero_xp_gain_per_difficulty_mode[DIFFICULTY_IMPOSSIBLE],
        },
      },
    }
    local f = assert(io.open(destination, "wb"))
    f:write(json.encode(out))
    f:close()
  end, debug.traceback)
  if not ok then
    local f = assert(io.open(destination .. ".error", "wb"))
    f:write(err)
    f:close()
  end
  love.event.quit(ok and 0 or 1)
end

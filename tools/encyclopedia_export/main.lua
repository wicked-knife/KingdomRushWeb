-- Offline Dove encyclopedia evaluator. Evaluates real templates, UPGR:patch_templates(6),
-- DI:patch_templates(), info.fn, U.format_text_expr, and text_utils without running gameplay or saves.
function love.errorhandler(msg)
  local f = io.open((os.getenv("DOVE_EXPORT_PATH") or "export") .. ".error", "wb")
  if f then f:write(tostring(msg)); f:close() end
  os.exit(1)
end

local source = assert(os.getenv("DOVE_SOURCE_DIR"))
local destination = assert(os.getenv("DOVE_EXPORT_PATH"))
local gens_env = os.getenv("DOVE_ENCYCLOPEDIA_GENERATIONS") or "kr1"

package.path = source .. "/?.lua;" .. source .. "/all/?.lua;" .. source .. "/all-desktop/?.lua;" .. source .. "/kr1/?.lua;" .. source .. "/kr1/?/init.lua;" .. source .. "/kr1-desktop/?.lua;" .. package.path

local loaded_inputs = {}
local original_require = require

local function record_module_file(name)
  local stem = name:gsub("%.", "/") .. ".lua"
  local init_stem = name:gsub("%.", "/") .. "/init.lua"
  for _, prefix in ipairs({"", "all/", "all-desktop/", "kr1/", "kr1-desktop/"}) do
    for _, candidate in ipairs({stem, init_stem}) do
      local rel = prefix .. candidate
      local f = io.open(source .. "/" .. rel, "rb")
      if f then
        f:close()
        loaded_inputs[rel] = true
        return
      end
    end
  end
end

function require(name)
  if package.loaded[name] then return package.loaded[name] end
  if name == "bit" or name == "ffi" or name == "table.clear" or name == "table.new" then
    return original_require(name)
  end
  record_module_file(name)
  return original_require(name)
end

local function chunk(relative)
  loaded_inputs[relative] = true
  local f = assert(io.open(source .. "/" .. relative, "rb"), "Missing source file: " .. relative)
  local text = f:read("*a")
  f:close()
  return assert(loadstring(text, "@" .. relative))()
end

local function parse_generations(raw)
  local list, set, kr_nums = {}, {}, {}
  for token in raw:gmatch("[^,%s]+") do
    local gen = token:lower()
    if not set[gen] then
      set[gen] = true
      list[#list + 1] = gen
      local num = tonumber(gen:match("^kr(%d+)$"))
      if num then kr_nums[num] = gen end
    end
  end
  assert(#list > 0, "DOVE_ENCYCLOPEDIA_GENERATIONS must list at least one generation")
  return list, set, kr_nums
end

local function parse_rich_runs(text, default_hex)
  local runs = {}
  local pos = 1
  local len = #text
  while pos <= len do
    local s, e, r, g, b, inner = text:find("{c:(%d+),(%d+),(%d+)}(.-){/c}", pos)
    if not s then
      local tail = text:sub(pos)
      if #tail > 0 then
        runs[#runs + 1] = {text = tail, color = default_hex}
      end
      break
    end
    if s > pos then
      runs[#runs + 1] = {text = text:sub(pos, s - 1), color = default_hex}
    end
    local hex = string.format("%02x%02x%02x", tonumber(r), tonumber(g), tonumber(b))
    if #inner > 0 then
      runs[#runs + 1] = {text = inner, color = hex}
    end
    pos = e + 1
  end
  if #runs == 0 then
    runs[1] = {text = "", color = default_hex}
  end
  return runs
end

local function run()
  local gen_list, gen_set, kr_nums = parse_generations(gens_env)

  -- Inert runtime singletons so Dove template/script modules load cleanly offline.
  local noop_db = setmetatable({}, {__index = function() return function() end end})
  package.loaded.game_gui = {}
  package.loaded.animation_db = {loaded = false}
  package.loaded.sound_db = {register_sounds = function() end, register_groups = function() end}
  package.loaded.path_db = {}
  package.loaded.grid_db = {}
  package.loaded.wave_db = {}
  package.loaded.level_utils = {}
  package.loaded["all.exoskeleton"] = {}
  package.loaded["all.storage"] = {}
  package.loaded["dove_modules.configer"] = {config = function() return {} end}
  package.loaded["lib.klove.image_db"] = {}
  package.loaded["klove.shader_db"] = {}
  package.loaded["lib.hump.signal"] = {}
  package.loaded.achievements = noop_db
  package.loaded.i18n = {
    current_locale = "zh-Hans",
    cjk = function(_, default, zh) return zh or default end,
    sw = function(_, default, ...)
      local args = {...}
      for i = 1, #args, 2 do
        if args[i] == "zh-Hans" then return args[i + 1] end
      end
      return default
    end
  }

  local strings = chunk("_assets/kr1-desktop/strings/zh-Hans.lua")
  local function tr(key) return strings[key] or key end
  _G._ = tr

  require("lib.klua.table")
  require("all.constants")
  local bit = require("bit")
  local band = bit.band
  local V = require("lib.klua.vector")
  _G.V = V; _G.vec_2 = V.v; _G.vec_1 = V.vv; _G.r = V.r
  _G.IS_PHONE = false; _G.IS_PHONE_OR_TABLET = false; _G.IS_CONSOLE = false

  local E = require("entity_db")
  _G.E = E
  local U = require("utils")
  local GU = require("gui_utils")
  local DI = require("difficulty")
  local UPGR = require("kr1.upgrades")
  local text_diff = require("dove_modules.gui.text_utils")
  local damage_icons = require("kr1-desktop.data.damage_icons")
  local tower_data = require("kr1-desktop.data.tower_data")
  local tower_menus_data = require("kr1.data.tower_menus_data")
  local json = require("lib.json")

  -- Record screen_map.lua as an audited behavioral input as well.
  loaded_inputs["all-desktop/screen_map.lua"] = true

  -- Load base templates once so E.entities_backup is populated cleanly.
  E:Load()

  -- Collect upgrade branch membership per tower name from UPGR tables.
  local branch_of = {}
  for _, name in ipairs(UPGR.archer_towers or {}) do branch_of[name] = "archers" end
  for _, name in ipairs(UPGR.barrack_towers or {}) do branch_of[name] = "barracks" end
  for _, name in ipairs(UPGR.towers_with_barrack or {}) do branch_of[name] = branch_of[name] or "barracks" end
  for _, name in ipairs(UPGR.mage_towers or {}) do branch_of[name] = "mages" end
  for _, name in ipairs(UPGR.engineer_towers or {}) do branch_of[name] = "engineers" end

  -- Filter towers for requested generations (preserving exact tower_data order).
  local selected_towers = {}
  for _, t in ipairs(tower_data) do
    local fk = t.from_kr or 1
    if kr_nums[fk] then
      selected_towers[#selected_towers + 1] = t
    end
  end

  -- Collect creeps for requested generations (preserving exact encyclopedia_entries order).
  local selected_creeps = {}
  for _, gen in ipairs(gen_list) do
    local rel = "kr1/generations/" .. gen .. "/encyclopedia_entries.lua"
    local entries = chunk(rel)
    for _, entry in ipairs(entries) do
      selected_creeps[#selected_creeps + 1] = {
        template_name = entry.template_name,
        thumbnail = entry.thumbnail,
        portrait = entry.portrait,
        generation = gen
      }
    end
  end

  -- Prepare tower/creep static metadata before running difficulty/upgrade sweeps.
  local tower_out = {}
  local tower_by_name = {}
  for _, t in ipairs(selected_towers) do
    local dt = E:create_entity(t.name)
    local di = dt.info.fn(dt)
    local prefix = string.upper(dt.info.i18n_key or t.name)
    local thumb = t.thumb_image_name or U.splicing_from_kr(t.from_kr, string.format("encyclopedia_tower_thumbs_%04i", t.icon))
    local portrait = t.detail_image_name or U.splicing_from_kr(t.from_kr, string.format("encyclopedia_towers_%04i", t.detail_icon))
    local upgrade_class = branch_of[t.name]
    if not upgrade_class then
      if di.type == STATS_TYPE_TOWER_BARRACK then
        upgrade_class = "barracks"
      else
        upgrade_class = "archers"
      end
    end
    local entry = {
      name = t.name,
      generation = kr_nums[t.from_kr or 1],
      from_kr = t.from_kr or 1,
      upgrade_class = upgrade_class,
      tower_type = dt.tower.type,
      kind = (di.type == STATS_TYPE_TOWER_BARRACK) and "barrack" or "attack",
      title = tr(prefix .. "_NAME"),
      description = tr(prefix .. "_DESCRIPTION"),
      thumbnail = thumb,
      portrait = portrait,
      variants = {},
      variant_map = {},
      _variant_index = {}
    }
    tower_out[#tower_out + 1] = entry
    tower_by_name[t.name] = entry
  end

  local creep_out = {}
  for _, entry in ipairs(selected_creeps) do
    local ce = assert(E:get_template(entry.template_name), "Missing creep template: " .. tostring(entry.template_name))
    local name_prefix = ce.info.i18n_key or string.upper(entry.template_name)
    local special_key = string.upper(entry.template_name) .. "_SPECIAL"
    local special = tr(special_key)
    if special == special_key then special = "" end
    creep_out[#creep_out + 1] = {
      template_name = entry.template_name,
      generation = entry.generation,
      title = tr(name_prefix .. "_NAME"),
      description = tr(name_prefix .. "_DESCRIPTION"),
      special = special,
      thumbnail = entry.thumbnail,
      portrait = entry.portrait,
      variants = {}
    }
  end

  -- Helper to snapshot one tower under the current patched E state.
  local icons_list = {
    reload = 5,
    armor = 2,
    range = 6,
    health = 1,
    respawn = 4,
    dmg = 3,
    mdmg = 7
  }
  local level_labels = {
    tr("MAP_UI_SKILL_LEVEL_1"),
    tr("MAP_UI_SKILL_LEVEL_2"),
    tr("MAP_UI_SKILL_LEVEL_3"),
    tr("MAP_UI_SKILL_LEVEL_4")
  }
  local color_old = {193, 33, 33}
  local color_new = {63, 137, 45}

  local function snapshot_tower(t)
    local tower_name = t.name
    local dt = E:create_entity(tower_name)
    local di = dt.info.fn(dt)
    local prefix = string.upper(dt.info.i18n_key or tower_name)
    local stats_keys = (di.type == STATS_TYPE_TOWER_BARRACK)
      and {"health", "dmg", "armor", "respawn"}
      or {"dmg", "reload", "range"}
    local stats = {}
    for _, key in ipairs(stats_keys) do
      local icon_name
      if key == "dmg" then
        icon_name = damage_icons[band(DAMAGE_BASE_TYPES, di.damage_type or 0)] or damage_icons.default
      else
        icon_name = string.format("encyclopedia_icons_%04i", icons_list[key])
      end
      local value_text
      if key == "health" then
        value_text = U.safe_int_string(di.hp_max)
      elseif key == "armor" then
        value_text = U.safe_int_string(di.armor and di.armor * 100 or 0)
      elseif key == "dmg" or key == "mdmg" then
        value_text = U.safe_int_string(di.damage_min) .. "-" .. U.safe_int_string(di.damage_max)
      elseif key == "respawn" then
        value_text = string.format(tr("%i sec."), di.respawn)
      elseif key == "reload" then
        value_text = U.safe_float_string(di.cooldown)
      elseif key == "range" then
        value_text = U.safe_int_string(di.range)
      end
      stats[#stats + 1] = {key = key, icon = icon_name, text = value_text}
    end

    local special_text = U.format_text_expr(tr(string.upper(tower_name) .. "_SPECIAL"), {ent = dt})

    local power_names = {}
    if dt.powers then
      for k in pairs(dt.powers) do power_names[#power_names + 1] = k end
      table.sort(power_names)
    end
    local menu_items = tower_menus_data[dt.tower.type] and tower_menus_data[dt.tower.type][1] or {}
    local skills = {}
    for _, k in ipairs(power_names) do
      local power = dt.powers[k]
      local icon_frame = nil
      for _, item in pairs(menu_items) do
        if item.action_arg == k then
          icon_frame = item.image
          break
        end
      end
      local skill_title
      if t.from_kr == 5 then
        skill_title = tr(string.upper(string.format("%s_%s_1_NAME", prefix, k)))
      else
        skill_title = tr(string.upper(string.format("%s_%s_NAME_1", prefix, k)))
      end
      local levels = {}
      local prev_desc = nil
      for lvl = 1, (power.max_level or 1) do
        local price = (lvl == 1) and power.price_base or power.price_inc
        local header = string.format(tr("MAP_UI_SKILL_LEVEL_PRICE_FMT"), level_labels[lvl] or tostring(lvl), price)
        local desc_key
        if t.from_kr == 5 then
          desc_key = prefix .. "_" .. string.upper(k .. "_" .. lvl .. "_DESCRIPTION")
        else
          desc_key = prefix .. "_" .. string.upper(k .. "_DESCRIPTION_" .. lvl)
        end
        local current_desc = U.format_text_expr(tr(desc_key), {level = lvl, ent = dt})
        local rich_str
        if lvl == 1 then
          rich_str = text_diff.mark_number(current_desc, color_new)
        else
          rich_str = text_diff.create_diff_text(prev_desc, current_desc, color_old, color_new)
        end
        prev_desc = current_desc
        levels[#levels + 1] = {
          level = lvl,
          price = price,
          header = header,
          text = current_desc,
          runs = parse_rich_runs(rich_str, "000000")
        }
      end
      skills[#skills + 1] = {
        id = k,
        icon = assert(icon_frame, "Missing skill icon in tower_menus_data for " .. tower_name .. "." .. k),
        title = skill_title,
        max_level = power.max_level or #levels,
        levels = levels
      }
    end

    return {
      stats = stats,
      special = special_text,
      skills = skills
    }
  end

  -- 1) Sweep 4 difficulties x 7 branch levels (0..6) for towers (all 4 tower branches set simultaneously
  --    to `lvl` because each branch patches strictly disjoint tower families in line1.lua).
  --    Also capture enemy 4-difficulty stats at lvl == 0 (difficulty-only, matching Dove).
  for diff = 1, 4 do
    for lvl = 0, 6 do
      E:Load()
      UPGR:set_list_id("1")
      UPGR:set_levels({
        archers = lvl,
        barracks = lvl,
        mages = lvl,
        engineers = lvl,
        rain = 0,
        reinforcements = 0
      })
      UPGR:patch_templates(6)
      DI:set_level(diff)
      DI:set_spell_hp_factor(1)
      DI:patch_templates()

      for _, t in ipairs(selected_towers) do
        local row = tower_by_name[t.name]
        local snap = snapshot_tower(t)
        local sig = json.encode(snap)
        local idx = row._variant_index[sig]
        if not idx then
          idx = #row.variants
          row.variants[idx + 1] = snap
          row._variant_index[sig] = idx
        end
        row.variant_map[string.format("%d:%d", diff, lvl)] = idx
      end

      if lvl == 0 then
        for i, entry in ipairs(selected_creeps) do
          local ce = E:get_template(entry.template_name)
          local ci = ce.info.fn(ce)
          creep_out[i].variants[tostring(diff)] = {
            hp = tostring(ci.hp_max),
            dmg = GU.damage_value_desc(ci.damage_min, ci.damage_max),
            armor = string.format("%i", (ci.armor or 0) * 100),
            magic_armor = string.format("%i", (ci.magic_armor or 0) * 100),
            speed = string.format("%i", ce.motion and ce.motion.max_speed or 0),
            lives = GU.lives_desc(ci.lives)
          }
        end
      end
    end
  end

  for _, row in ipairs(tower_out) do
    row._variant_index = nil
  end

  local ui_string_keys = {
    "Encyclopedia", "Towers", "Enemies", "Specials", "Skills", "BACK", "None",
    "MAP_UI_SKILL_LEVEL_1", "MAP_UI_SKILL_LEVEL_2", "MAP_UI_SKILL_LEVEL_3", "MAP_UI_SKILL_LEVEL_4",
    "MAP_UI_SKILL_LEVEL_PRICE_FMT"
  }
  local ui_strings = {}
  for _, k in ipairs(ui_string_keys) do
    ui_strings[k] = tr(k)
  end

  local inputs_array = {}
  for p in pairs(loaded_inputs) do inputs_array[#inputs_array + 1] = p end
  table.sort(inputs_array)

  local out = {
    generations = gen_list,
    towers = tower_out,
    creeps = creep_out,
    strings = ui_strings,
    inputs = inputs_array
  }

  local f = assert(io.open(destination, "wb"))
  f:write(json.encode(out))
  f:close()
end

function love.load()
  local ok, err = xpcall(run, debug.traceback)
  if not ok then
    local f = io.open(destination .. ".error", "wb")
    if f then f:write(err); f:close() end
    io.stderr:write(err, "\n")
  end
  love.event.quit(ok and 0 or 1)
end

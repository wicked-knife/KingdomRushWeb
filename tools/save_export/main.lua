-- Evaluate immutable data only; never load storage, the application or user saves.
local source = assert(os.getenv("DOVE_SOURCE_DIR"))
local destination = assert(os.getenv("DOVE_EXPORT_PATH"))
local function read_text(relative)
  local file = assert(io.open(source .. "/" .. relative, "rb"))
  local text = file:read("*a"); file:close()
  return text
end
local function evaluate(relative, env)
  local fn = assert(loadstring(read_text(relative), "@" .. relative))
  setfenv(fn, env or {ipairs=ipairs, pairs=pairs, table=table, string=string, assert=assert,
    DIFFICULTY_EASY=1, DIFFICULTY_NORMAL=2, DIFFICULTY_HARD=3, DIFFICULTY_IMPOSSIBLE=4,
    require=function(name) assert(name == "all.constants") end})
  return fn()
end
function love.load()
  local ok, err = xpcall(function()
    local raw = evaluate("kr1/data/slot_template.lua")
    assert(type(raw.meta) == "table" and type(raw.generations) == "table", "Expected v3 slot_template structure")
    local template = {}
    for k, v in pairs(raw.meta) do template[k] = v end
    template.levels = {}
    template.upgrades = {}
    for gen_id, gen_data in pairs(raw.generations) do
      local levels = {}
      for key, value in pairs(gen_data.levels or {}) do levels[tostring(key)] = value end
      template.levels[gen_id] = levels
      template.upgrades[gen_id] = gen_data.upgrades or {}
    end
    local vec_mod = {v=function(x, y) return {x=x, y=y} end}
    local common = evaluate("kr1/generations/common.lua", {
      ipairs=ipairs, pairs=pairs, string=string, assert=assert,
      require=function(name)
        assert(name == "lib.klua.vector", "Unexpected require in common.lua: " .. name)
        return vec_mod
      end
    })
    local legacy = evaluate("kr1/generations/legacy.lua", {ipairs=ipairs, string=string})
    local gen_ids = {"kr1", "kr2", "kr3", "kr5", "kr6"}
    local generations = {}
    local max_stars = 0
    for _, gen_id in ipairs(gen_ids) do
      local descriptor = evaluate("kr1/generations/" .. gen_id .. "/init.lua", {
        require=function(name)
          if name == "kr1.generations.common" then return common end
          if name == "lib.klua.vector" then return vec_mod end
          if name:find("data", 1, true) or name:find("encyclopedia_entries", 1, true) or name:find("notifications", 1, true) then
            return {}
          end
          error("Unexpected require in generation init: " .. name)
        end
      })
      generations[gen_id] = {
        level_ranges = descriptor.levels.ranges,
        main_campaign_last = descriptor.levels.main_campaign_last,
        count = descriptor.levels.count,
        max_stars = descriptor.levels.max_stars
      }
      max_stars = max_stars + descriptor.levels.max_stars
    end
    package.path = source .. "/?.lua;" .. package.path
    local json = require("lib.json")
    local file = assert(io.open(destination, "wb"))
    file:write(json.encode({
      template = template,
      generations = generations,
      max_stars = max_stars,
      legacy = {ranges = legacy.ranges}
    }))
    file:close()
  end, debug.traceback)
  if not ok then local f=assert(io.open(destination..".error","wb"));f:write(err);f:close() end
  love.event.quit(ok and 0 or 1)
end

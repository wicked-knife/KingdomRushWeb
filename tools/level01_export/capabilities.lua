-- Feature adapters evaluate frozen source templates without running gameplay.
local adapters = {}
  adapters.sarelgaz = function(ctx)
    local text=ctx.read("kr1/boss.lua")
    local header=text:sub(1,assert(text:find('tt = RT(',1,true))-1)
    local a=assert(text:find('tt = RT("eb_sarelgaz"',1,true))
    local b=assert(text:find('tt = RT("eb_gulthak"',a,true))
    ctx.chunk("kr1/boss.lua",header..text:sub(a,b-1))
  end
  adapters.acaroth = function(ctx)
    local text=ctx.read("kr1/boss.lua")
    local header=text:sub(1,assert(text:find('tt = RT(',1,true))-1)
    local a=assert(text:find('tt = RT("eb_gulthak"',1,true))
    local b=assert(text:find('tt = RT("eb_greenmuck"',a,true))
    ctx.chunk("kr1/boss.lua",header..text:sub(a,b-1))
    for _,id in ipairs({"mod_gulthak_heal","aura_forest_troll_regen","aura_goblin_zapper_death","bomb_goblin_zapper"}) do ctx.template(id) end
  end
  adapters.bandits_elite = function(ctx)
    ctx.template("ball_raider")
  end
  adapters.kingpin = function(ctx)
    local text=ctx.read("kr1/boss.lua")
    local header=text:sub(1,assert(text:find('tt = RT(',1,true))-1)
    local a=assert(text:find('tt = RT("eb_kingpin"',1,true))
    local b=assert(text:find('tt = RT("eb_ulgukhai"',a,true))
    ctx.chunk("kr1/boss.lua",header..text:sub(a,b-1))
    for _,id in ipairs({"kingpin_damage_aura","mod_kingpin_heal_others","mod_kingpin_heal_self"}) do ctx.template(id) end
  end
  adapters.troll_ice = function(ctx)
    for _,id in ipairs({"aura_forest_troll_regen","aura_troll_brute_regen","aura_troll_skater_regen","mod_troll_skater"}) do ctx.template(id) end
  end
  adapters.scrat = function(ctx)
    ctx.template("fx_decal_scrat_touch")
  end
  adapters.ulgukhai = function(ctx)
    local text=ctx.read("kr1/boss.lua")
    local header=text:sub(1,assert(text:find('tt = RT(',1,true))-1)
    local a=assert(text:find('tt = RT("eb_ulgukhai"',1,true))
    local b=assert(text:find('tt = RT("eb_moloch"',a,true))
    ctx.chunk("kr1/boss.lua",header..text:sub(a,b-1))
    ctx.template("aura_ulgukhai_regen")
  end
  adapters.rotten = function(ctx)
    for _,id in ipairs({"swamp_controller","enemy_spider_rotten_egg","aura_swamp_thing_regen","bomb_swamp_thing","fx_explosion_rotten_shot"}) do ctx.template(id) end
  end
  adapters.greenmuck = function(ctx)
    local text=ctx.read("kr1/boss.lua")
    local header=text:sub(1,assert(text:find('tt = RT(',1,true))-1)
    local a=assert(text:find('tt = RT("eb_greenmuck"',1,true))
    local b=assert(text:find('tt = RT("eb_kingpin"',a,true))
    ctx.chunk("kr1/boss.lua",header..text:sub(a,b-1))
    for _,id in ipairs({"bomb_greenmuck","decal_demon_portal_big","fx_demon_portal_out"}) do ctx.template(id) end
  end
  adapters.myconid = function(ctx)
    local text=ctx.read("kr1/boss.lua")
    local header=text:sub(1,assert(text:find('tt = RT(',1,true))-1)
    local a=assert(text:find('tt = RT("eb_myconid"',1,true))
    local b=assert(text:find('tt = RT("eb_blackburn"',a,true))
    ctx.chunk("kr1/boss.lua",header..text:sub(a,b-1))
    for _,id in ipairs({"myconid_spawner","aura_rotten_lesser_death","mod_rotten_lesser_pestilence","mod_myconid_poison","fx_myconid_spores"}) do ctx.template(id) end
  end
  adapters.tesla = function(ctx)
    local text=ctx.read("kr1/engineer_towers.lua")
    local header=text:sub(1,assert(text:find('tt = RT(',1,true))-1)
    local a=assert(text:find('tt = RT("tower_tesla"',1,true))
    local b=assert(text:find('local tower_dwaarp = RT(',a,true))
    ctx.chunk("kr1/engineer_towers.lua",header..text:sub(a,b-1))
  end
  adapters.wasteland = function(ctx) ctx.template("graveyard_controller") end
  adapters.sorcerer = function(ctx)
    local text=ctx.read("kr1/mage_towers.lua")
    local header=text:sub(1,assert(text:find('tt = RT(',1,true))-1)
    local a=assert(text:find('tt = RT("tower_sorcerer"',1,true))
    local b=assert(text:find('local tower_archmage = RT(',a,true))
    ctx.chunk("kr1/mage_towers.lua",header..text:sub(a,b-1))
  end
  adapters.sunray = function(ctx)
    local text=ctx.read("kr1/mage_towers.lua")
    local header=text:sub(1,assert(text:find('tt = RT(',1,true))-1)
    local a=assert(text:find('tt = RT("tower_sunray"',1,true))
    local b=assert(text:find('tt = RT("bolt_elves"',a,true))
    ctx.chunk("kr1/mage_towers.lua",header..text:sub(a,b-1))
  end
  adapters.jt = function(ctx)
    local text=ctx.read("kr1/boss.lua")
    local header=text:sub(1,assert(text:find('tt = RT(',1,true))-1)
    local a=assert(text:find('tt = RT("eb_jt"',1,true))
    local b=assert(text:find('tt = RT("eb_veznan"',a,true))
    ctx.chunk("kr1/boss.lua",header..text:sub(a,b-1))
  end
  adapters.veznan = function(ctx)
    local text=ctx.read("kr1/boss.lua")
    local header=text:sub(1,assert(text:find('tt = RT(',1,true))-1)
    local a=assert(text:find('tt = RT("eb_veznan"',1,true))
    local b=assert(text:find('tt = RT("eb_sarelgaz"',a,true))
    ctx.chunk("kr1/boss.lua",header..text:sub(a,b-1))
    for _,id in ipairs({"decal_s12_shoutbox","decal_veznan_strike","fx_veznan_demon_fire","mod_veznan_tower","veznan_soul","ps_veznan_soul","veznan_souls_aura","decal_eb_veznan_white_circle","fx_demon_portal_out"}) do ctx.template(id) end
  end
  adapters.barbarian = function(ctx)
    local text=ctx.read("kr1/barrack_towers.lua")
    local header=text:sub(1,assert(text:find('tt = RT(',1,true))-1)
    local a=assert(text:find('tt = RT("tower_barbarian"',1,true))
    local b=assert(text:find('tt = RT("tower_elf_holder"',a,true))
    ctx.chunk("kr1/barrack_towers.lua",header..text:sub(a,b-1))
  end
  adapters.bfg = function(ctx)
    local text=ctx.read("kr1/engineer_towers.lua")
    ctx.chunk("kr1/engineer_towers.lua",text:sub(1,assert(text:find('tt = RT("tower_tesla"',1,true))-1))
  end
  adapters.sasquash = function(ctx)
    for _,id in ipairs({"tower_sasquash_holder","tower_sasquash","soldier_sasquash"}) do ctx.template(id) end
  end
  adapters.musketeer = function(ctx)
    local text=ctx.read("kr1/archer_towers.lua")
    local header=text:sub(1,assert(text:find('tt = RT(',1,true))-1)
    local a=assert(text:find('tt = RT("tower_musketeer"',1,true))
    local b=assert(text:find('tt = RT("tower_archer_dwarf"',a,true))
    ctx.chunk("kr1/archer_towers.lua",header..text:sub(a,b-1))
    text=ctx.read("kr1/heroes.lua")
    a=assert(text:find('tt = RT("mod_van_helsing_crosshair"',1,true))
    b=assert(text:find('\ntt = ',a+1,true))
    ctx.chunk("kr1/heroes.lua",'local tt;local scripts=require("game_scripts");'..text:sub(a,b-1))
  end
  adapters.snow = function(ctx) ctx.template("aura_troll_regen");ctx.template("ps_stage_snow") end
  adapters.royal_guard = function(ctx) ctx.template("soldier_s6_imperial_guard") end
  adapters.enemy_ranged = function(ctx) ctx.template("arrow_shadow_archer") end
  adapters.paladin = function(ctx)
    local text=ctx.read("kr1/barrack_towers.lua")
    ctx.chunk("kr1/barrack_towers.lua",text:sub(1,assert(text:find('tt = RT("tower_barbarian"',1,true))-1))
	ctx.callback(E.entities.soldier_paladin.timed_actions.list[1].fn_can, "kr1.barrack_towers.soldier_paladin.healing.fn_can")
  end
  adapters.arcane = function(ctx)
    local text=ctx.read("kr1/mage_towers.lua")
    ctx.chunk("kr1/mage_towers.lua",text:sub(1,assert(text:find('tt = RT("tower_sorcerer"',1,true))-1))
  end
  adapters.juggernaut = function(ctx)
    local text=ctx.read("kr1/boss.lua")
    ctx.chunk("kr1/boss.lua",text:sub(1,assert(text:find('tt = RT("eb_jt"',1,true))-1))
  end
  adapters.healer = function(ctx)
    local read,chunk = ctx.read,ctx.chunk
    local game = read("kr1/game_templates.lua")
    local a=assert(game:find('tt = RT("mod_shaman_heal",',1,true))
    local b=assert(game:find('\ntt = ',a+1,true))
    chunk("kr1/game_templates.lua","local tt;local scripts=require('game_scripts');"..game:sub(a,b-1))
  end
  adapters.ranger = function(ctx)
    local read,chunk = ctx.read,ctx.chunk
    local archers=read("kr1/archer_towers.lua")
    chunk("kr1/archer_towers.lua",archers:sub(1,assert(archers:find('local tower_crossbow = RT(',1,true))-1))
	ctx.callback(E.entities.mod_ranger_poison.main_script.insert,"kr1.archer_towers.mod_ranger_poison.insert")
  end
  adapters.elf = function(ctx)
    local read,chunk = ctx.read,ctx.chunk
    local barracks=read("kr1/barrack_towers.lua")
    local header=barracks:sub(1,assert(barracks:find('tt = RT(',1,true))-1)
    local a=assert(barracks:find('tt = RT("tower_elf_holder")',1,true))
    local b=assert(barracks:find('tt = RT("tower_barrack_amazonas"',a,true))
    chunk("kr1/barrack_towers.lua",header..barracks:sub(a,b-1))
    local heroes=read("kr1/heroes.lua")
    local a=assert(heroes:find('tt = RT("ps_arrow_multishot_hero_alleria")',1,true))
    local b=assert(heroes:find('\ntt = ',a+1,true))
    chunk("kr1/heroes.lua","local tt;"..heroes:sub(a,b-1))
  end

return function(ctx)
  for _,feature in ipairs(ctx.features) do
    if adapters[feature] then adapters[feature](ctx) end
  end
end

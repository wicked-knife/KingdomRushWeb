-- Source-only actor bundle exporter. Never opens game saves, plugins or the game itself.
function love.load()
  local ok,err=xpcall(function()
    local root=assert(os.getenv("DOVE_SOURCE_DIR"))
    local output=assert(os.getenv("DOVE_EXPORT_PATH"))
    local hero_id=os.getenv("DOVE_HERO_ID") or "hero_malik"
    package.path=root.."/?.lua;"..root.."/all/?.lua;"..root.."/kr1/?.lua;"..root.."/kr1/?/init.lua;"..package.path
    require("lib.klua.table"); require("all.constants")
    local V=require("lib.klua.vector")
    _G.V=V; _G.vec_2=V.v; _G.vec_1=V.vv; _G.r=V.r; _G.fts=function(v) return v/30 end
    _G.IS_PHONE=false; _G.IS_PHONE_OR_TABLET=false; _G.IS_CONSOLE=false
    local inputs={}; local names={}
    local function functions(prefix)
      return setmetatable({}, {__index=function(t,k)
        local fn=function() error("Behavior execution forbidden in actor exporter") end
        names[fn]=prefix.."."..k; rawset(t,k,fn); return fn
      end})
    end
    local function scripts(prefix)
      return setmetatable({}, {__index=function(t,k) local v=functions(prefix.."."..k);rawset(t,k,v);return v end})
    end
    package.loaded.scripts=scripts("scripts"); package.loaded.game_scripts=scripts("game_scripts")
    package.loaded.script_utils=functions("script_utils")
    package.loaded.hero_utils=functions("hero_utils")
    package.loaded.path_db={};package.loaded.sound_db={register_sounds=function()end,register_groups=function()end}
    package.loaded.animation_db={loaded=false}
    package.loaded.utils={fts=fts}; package.loaded.i18n={cjk=function(_,v) return v end}
    package.loaded["all.rally_utils"]=functions("rally_utils"); package.loaded.achievements=functions("achievements")
    local E={entities={},components={}}
    function E:register_c(n,base) local v=base and table.deepclone(assert(self.components[base])) or {};self.components[n]=v;return v end
    function E:register_c_ffi(n,v) self.components[n]=v end
    function E:clone_c(n) return table.deepclone(assert(self.components[n],n)) end
    function E:register_t(n,base) local v=base and table.deepclone(assert(self.entities[base],base)) or {};v.template_name=n;self.entities[n]=v;return v end
    E.register_t_hot=E.register_t
    function E:add_comps(t,...) for _,n in ipairs({...}) do t[n]=self:clone_c(n) end end
    function E:get_template(n) return self.entities[n] end
    _G.E=E; package.loaded.entity_db=E
    local function read(path) inputs[path]=true;local f=assert(io.open(root.."/"..path,"rb"));local s=f:read("*a");f:close();return s end
    local function chunk(path,text) return assert(loadstring(text or read(path),"@"..path))() end
    chunk("all/components.lua"); package.loaded.components=true
    chunk("all/templates.lua"); package.loaded.templates=true
    chunk("kr1/game_templates_utils.lua"); package.loaded.game_templates_utils=true
    if hero_id=="hero_alleria" then
      local heroes_lua=read("kr1/heroes.lua")
      local a=assert(heroes_lua:find('tt = RT("ps_arrow_multishot_hero_alleria")',1,true))
      local b=assert(heroes_lua:find('\ntt = RT(',a+1,true))
      chunk("kr1/heroes.lua",'local tt;'..heroes_lua:sub(a,b-1))
    elseif hero_id=="hero_gerald" then
      local game_lua=read("kr1/game_templates.lua")
      local a=assert(game_lua:find('tt = RT("decal_paladin_holystrike"',1,true))
      local b=assert(game_lua:find('\ntt = ',a+1,true))
      chunk("kr1/game_templates.lua",'local tt;local scripts=require("game_scripts");'..game_lua:sub(a,b-1))
      local barrack_lua=read("kr1/barrack_towers.lua")
      local c=assert(barrack_lua:find('tt = RT("mod_paladin_silence"',1,true))
      local d=assert(barrack_lua:find('\ntt = ',c+1,true))
      chunk("kr1/barrack_towers.lua",'local tt;local scripts=require("game_scripts");'..barrack_lua:sub(c,d-1))
    elseif hero_id=="hero_thor" then
      local eng_lua=read("kr1/engineer_towers.lua")
      local a=assert(eng_lua:find('tt = RT("ray_tesla"',1,true))
      local b=assert(eng_lua:find('\nlocal tower_dwaarp',a+1,true))
      chunk("kr1/engineer_towers.lua",'local bit=require("bit");local bor=bit.bor;local tt;local scripts=require("game_scripts");'..eng_lua:sub(a,b-1))
    end
    local registry=require("heroes.registry")
    registry:init();registry:ensure_template(hero_id)
    for _,path in ipairs({"all/registry.lua","kr1/heroes/registry.lua","kr1/heroes/name_style.lua","kr1/heroes/"..hero_id.."/init.lua","kr1/heroes/"..hero_id.."/templates.lua","kr1/heroes/"..hero_id.."/groups.lua","kr1/heroes/"..hero_id.."/animations.bin"}) do inputs[path]=true end
    if hero_id=="hero_malik" then
      names[E:get_template("hero_malik").main_script.update]="game_scripts.hero_malik.update"
      names[E:get_template("hero_malik").hero.fn_level_up]="game_scripts.hero_malik.level_up"
      names[E:get_template("aura_malik_fissure").main_script.update]="game_scripts.aura_malik_fissure.update"
    elseif hero_id=="hero_alleria" then
      inputs["kr1/heroes/hero_alleria/sounds.lua"]=true
      names[E:get_template("hero_alleria").main_script.update]="game_scripts.hero_alleria.update"
      names[E:get_template("hero_alleria").hero.fn_level_up]="game_scripts.hero_alleria.level_up"
      names[E:get_template("arrow_multishot_hero_alleria").main_script.insert]="game_scripts.arrow_multishot_hero_alleria.insert"
      local wc=E:get_template("soldier_alleria_wildcat")
      names[wc.main_script.insert]="game_scripts.soldier_alleria_wildcat.insert"
      names[wc.main_script.update]="game_scripts.soldier_alleria_wildcat.update"
      names[wc.fn_level_up]="game_scripts.soldier_alleria_wildcat.level_up"
      names[wc.info.fn]="game_scripts.soldier_alleria_wildcat.get_info"
    elseif hero_id=="hero_gerald" then
      inputs["kr1/heroes/hero_gerald/sounds.lua"]=true
      local g=E:get_template("hero_gerald")
      names[g.main_script.update]="game_scripts.hero_gerald.update"
      names[g.hero.fn_level_up]="game_scripts.hero_gerald.level_up"
      names[g.dodge.can_dodge]="game_scripts.hero_gerald.fn_can_dodge"
      local mc=E:get_template("mod_gerald_courage")
      names[mc.main_script.insert]="game_scripts.mod_gerald_courage.insert"
      names[mc.main_script.remove]="game_scripts.mod_gerald_courage.remove"
    elseif hero_id=="hero_elora" then
      inputs["kr1/heroes/hero_elora/sounds.lua"]=true
      local el=E:get_template("hero_elora")
      names[el.main_script.update]="game_scripts.hero_elora.update"
      names[el.hero.fn_level_up]="game_scripts.hero_elora.level_up"
      names[E:get_template("elora_ice_spike").main_script.update]="game_scripts.elora_ice_spike.update"
    elseif hero_id=="hero_ingvar" then
      inputs["kr1/heroes/hero_ingvar/sounds.lua"]=true
      local ing=E:get_template("hero_ingvar")
      names[ing.main_script.update]="game_scripts.hero_ingvar.update"
      names[ing.hero.fn_level_up]="game_scripts.hero_ingvar.level_up"
      names[ing.info.fn]="game_scripts.hero_ingvar.get_info"
      names[E:get_template("aura_ingvar_bear_regenerate").main_script.update]="game_scripts.aura_ingvar_bear_regenerate.update"
    elseif hero_id=="hero_thor" then
      inputs["kr1/heroes/hero_thor/sounds.lua"]=true
      local th=E:get_template("hero_thor")
      names[th.main_script.update]="game_scripts.hero_thor.update"
      names[th.hero.fn_level_up]="game_scripts.hero_thor.level_up"
      names[th.melee.attacks[2].side_effect]="game_scripts.hero_thor.chain_side_effect"
      names[E:get_template("ray_hero_thor").main_script.update]="game_scripts.ray_hero_thor.update"
      names[E:get_template("mod_hero_thor_chainlightning").main_script.update]="game_scripts.mod_hero_thor_chainlightning.update"
      names[E:get_template("mod_hero_thor_thunderclap").main_script.update]="game_scripts.mod_hero_thor_thunderclap.update"
    else
      error("Unsupported hero_id: "..tostring(hero_id))
    end
    local function clean(v)
      if type(v)=="function" then return assert(names[v],"Unmapped source callback") end
      if type(v)=="number" and math.abs(v)==math.huge then return v>0 and 1e99 or -1e99 end
      if type(v)=="cdata" then
        local ok,x,y=pcall(function() return tonumber(v.x),tonumber(v.y) end)
        if ok then return {x=x,y=y} end
        local ok,c,p=pcall(function() return clean(v.center),clean(v.pos) end)
        if ok then return {center=c,pos=p} end
        error("Unsupported actor cdata: "..tostring(v))
      end
      if type(v)~="table" then return v end
      local out={}; for k,value in pairs(v) do out[k]=clean(value) end;return out
    end
    local fields={"template_name","render","health","health_bar","motion","unit","soldier","melee","ranged","timed_attacks","sound_events","ui","regen","tween","info","vis","hero","nav_grid","modifier","stun","aura","auras","bullet","particle_system","extra_arrows","extra_arrows_range","fn_level_up","dodge","courage","reinforcement","controable","controable_other","slow","custom_offsets","custom_suffixes","custom_animations","run_particles_name","spike_1_anchor_y","freeze_decal_name","lightning_heal","chainlightning","thunderclap","dps","image_width","bounce_scale_y","bounce_scale_y_factor","stun_chance"}
    local refs={hit_aura=true,hit_fx=true,hit_decal=true,hit_blood_fx=true,fx=true,mod=true,mod_stun=true,mod_fx=true,tombstone_decal=true,bullet=true,entity=true,particles_name=true,miss_fx=true,miss_fx_water=true,run_particles_name=true}
    local out={templates={},behaviors={},dependencies={},callbacks={},inputs=inputs}
    local function export(id)
      if out.templates[id] then return end
      local t=assert(E:get_template(id),id);local row={}; for _,key in ipairs(fields) do if t[key]~=nil then row[key]=clean(t[key]) end end
      if t.bullet and t.main_script and t.main_script.update then row.behavior=clean(t.main_script.update) end
      out.templates[id]=row
      if t.hero then row.hero_rally={immune_to=tonumber(t.nav_rally.immune_to),requires_node_nearby=t.nav_rally.requires_node_nearby} end
      if t.main_script and t.main_script.update then out.behaviors[id]=clean(t.main_script.update) end
      out.callbacks[id]={}
      for key,fn in pairs(t.main_script or {}) do if type(fn)=="function" then out.callbacks[id][key]=clean(fn) end end
      local found={}
      if t.auras and t.auras.list then
        for _,a in ipairs(t.auras.list) do if type(a.name)=="string" and a.name~="" then found[a.name]=true end end
      end
      local function visit(v)
        if type(v)~="table" then return end
        for k,child in pairs(v) do if refs[k] and type(child)=="string" and child~="" then found[child]=true end; visit(child) end
      end
      visit(row); out.dependencies[id]={}
      for child in pairs(found) do out.dependencies[id][#out.dependencies[id]+1]=child; export(child) end
      table.sort(out.dependencies[id])
    end
    export(hero_id)
    -- These dependencies are created by the shared hero death coroutine.
    for _,id in ipairs({"fx_soldier_desintegrate","fx_unit_explode","decal_blood_pool"}) do
      export(id);table.insert(out.dependencies[hero_id],id)
    end
    local GS=chunk("kr1/game_settings.lua")
    out.rules={hero_xp_thresholds=GS.hero_xp_thresholds,hero_xp_gain_per_difficulty_mode=GS.hero_xp_gain_per_difficulty_mode,soldier_regen_factor=GS.soldier_regen_factor}
    out.rules.death_hide_types=bit.bor(DAMAGE_DISINTEGRATE,DAMAGE_EAT,DAMAGE_HOST)
    local strings=chunk("_assets/kr1-desktop/strings/zh-Hans.lua")
    out.strings={}
    for id,t in pairs(out.templates) do
      if t.info then
        local key=(t.info.i18n_key or string.upper(id)).."_NAME"
        out.strings[key]=strings[key] or key
        if t.info.random_name_format and t.info.random_name_count then
          for i=1,t.info.random_name_count do
            local rk=string.format(t.info.random_name_format,i)
            if strings[rk] then out.strings[rk]=strings[rk] end
          end
        end
      end
    end
    inputs["kr1/hero_scripts.lua"]=true;inputs["kr1/hero_utils.lua"]=true;inputs["all/script_utils.lua"]=true
    inputs["all/level_utils.lua"]=true;inputs["all/grid_db.lua"]=true;inputs["all/systems/health.lua"]=true
    for _,path in ipairs({"all/grid_a_star.lua","all/path_db.lua","all/utils.lua","all/systems/render.lua","all/systems/level.lua","all-desktop/game_gui.lua","all/scripts.lua"})do inputs[path]=true end
    local json=require("lib.json")
    local function encode(v)
      if type(v)=="number" then return string.format("%.17g",v) end
      if type(v)~="table" then return json.encode(v) end
      local max,count,array=0,0,true
      for k in pairs(v) do count=count+1;if type(k)~="number" or k<1 or k%1~=0 then array=false else max=math.max(max,k) end end
      local parts={}
      if array and count>0 then
        for i=1,max do parts[#parts+1]=v[i]==nil and "null" or encode(v[i]) end
        return "["..table.concat(parts,",").."]"
      end
      local keys={};for k in pairs(v) do keys[#keys+1]=k end;table.sort(keys,function(a,b) return tostring(a)<tostring(b) end)
      for _,k in ipairs(keys) do parts[#parts+1]=json.encode(tostring(k))..":"..encode(v[k]) end
      return "{"..table.concat(parts,",").."}"
    end
    if os.getenv("DOVE_HERO_REFERENCE") then
      out=assert(loadfile(os.getenv("DOVE_HERO_REFERENCE")))()(root,E,GS,read)
    end
    local f=assert(io.open(output,"wb")); f:write(encode(clean(out))); f:close()
  end,debug.traceback)
  if not ok then
    local f=assert(io.open(assert(os.getenv("DOVE_EXPORT_PATH"))..".error","wb"));f:write(err);f:close();io.stderr:write(err,"\n")
  end
  love.event.quit(ok and 0 or 1)
end

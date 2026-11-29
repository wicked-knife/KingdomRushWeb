-- Execute real Dove hero_alleria + arrow_missile + path_db code to build an independent oracle.
return function(root,E,GS,read)
  local V=require("lib.klua.vector");local bit=require("bit");local km=require("lib.klua.macros")
  local SU,U,scripts,P,GR={},{},{},{},{}
  local rows,inserted,removed={},{},{}
  local store={entities={},tick_ts=0,tick_length=1/30,level_difficulty=2,hero_xp_multiplier=.225}
  local draw=.5
  local mathenv=setmetatable({random=function(a,b)return a and math.floor((a+b)/2) or draw end},{__index=math})
  local sound={queue=function()end,stop=function()end}
  local env=setmetatable({SU=SU,U=U,scripts=scripts,E=E,GS=GS,P=P,path_db=P,GR=GR,grid_db=GR,V=V,FPS=30,km=km,math=mathenv,
    random=mathenv.random,max=math.max,min=math.min,ceil=math.ceil,floor=math.floor,abs=math.abs,
    band=bit.band,bor=bit.bor,bnot=bit.bnot,atan2=math.atan2,cos=math.cos,sin=math.sin,S=sound,signal={emit=function()end},
    log={paranoid=function()end,error=function()end,debug=function()end},
    simulation={
      queue_insert_entity=function(_,e)
        inserted[#inserted+1]=e
      end,
      queue_remove_entity=function(_,e)
        removed[#removed+1]={tick=km.round(store.tick_ts*30),name=e.template_name}
      end
    },
    queue_damage=function(_,d)
      rows[#rows+1]={tick=km.round(store.tick_ts*30),value=d.value,kind=d.damage_type,target_id=d.target_id,xp=d.xp_gain_factor or 0}
      local t=store.entities[d.target_id]
      if t and t.health and not t.health.dead then
        t.health.hp=math.max(0,t.health.hp-d.value)
        if t.health.hp<=0 then t.health.dead=true end
      end
    end}, {__index=_G})
  function E:create_entity(name)
    local t=table.deepclone(self:get_template(name));t.pos=V.v(0,0);return t
  end
  function E:clone_entity(e)
    return table.deepclone(e)
  end
  function E.assign_damage(kind,value,source,target)return {damage_type=kind,value=value,source_id=source,target_id=target,hooks={}}end
  local function fn(path,name)
    local body=assert(read(path):match("function "..name:gsub("%.","%%.").."%((.-)\nend"),name)
    local chunk=assert(loadstring("function "..name.."("..body.."\nend"));setfenv(chunk,env);chunk()
  end
  for _,name in ipairs({"update_armor","hero_gain_xp_from_skill","hero_level_up","initial_parabola_speed","create_bullet_damage","y_soldier_do_ranged_attack","soldier_pick_ranged_target_and_attack","y_soldier_ranged_attacks"})do fn("all/script_utils.lua","SU."..name)end
  for _,name in ipairs({"attack_order","heal","y_wait_unconditional","calc_protection","predict_damage","frandom"})do fn("all/utils.lua","U."..name)end
  scripts.arrow={};scripts.arrow_missile={}
  fn("all/scripts.lua","scripts.arrow.insert")
  fn("all/scripts.lua","scripts.arrow_missile.update")
  U.hnum_on_applied_impl=function()end
  U.unblock_target=function()end
  U.animation_name_facing_point=function(_,name)return name,false,1 end
  U.animation_start_default=function(h,name,_,ts)h.animation=name;h.animation_ts=ts;h.render.sprites[1].runs=0 end
  local file=assert(io.open(assert(os.getenv("DOVE_HERO_ANIMATIONS")),"rb"))
  local animations=require("lib.json").decode(file:read("*a"));file:close()
  local lengths={}
  for key,animation in pairs(animations)do lengths[key]=#animation.frames end
  U.animation_finished_default=function(h)
    local prefix=h.render.sprites[1].prefix
    local key=prefix.."_"..h.animation
    return km.round((store.tick_ts-h.animation_ts)*30) >= (lengths[key] or 1)
  end
  U.y_animation_play=function(h,name,_,ts)
    U.animation_start_default(h,name,nil,ts)
    while not U.animation_finished_default(h)do coroutine.yield()end
  end
  U.y_animation_wait_default=function(h)
    while not U.animation_finished_default(h)do coroutine.yield()end
  end
  SU.unit_dodges=function()return false end
  GR.cell_is=function()return false end
  U.flags_pass=function(vis,rule)return bit.band(vis.bans,rule.vis_flags or 0)==0 and bit.band(vis.flags,rule.vis_bans or 0)==0 end
  local function filter_targets(origin,range,flags,bans,filter_fn)
    local out={}
    for _,e in ipairs(store.targets or {}) do
      if e.health and not e.health.dead and U.flags_pass(e.vis,{vis_flags=flags or 0,vis_bans=bans or 0}) then
        local dx=e.pos.x-origin.x;local dy=(e.pos.y-origin.y)/0.7
        if dx*dx+dy*dy <= range*range and (not filter_fn or filter_fn(e)) then out[#out+1]=e end
      end
    end
    table.sort(out,function(a,b) return (a.nodes_left or 0) < (b.nodes_left or 0) end)
    if #out==0 then return nil,nil end
    return out[1],out
  end
  U.find_foremost_enemy_in_range_filter_off=function(origin,range,_,flags,bans) return filter_targets(origin,range,flags,bans,nil) end
  U.find_foremost_enemy_in_range_filter_on=function(origin,range,_,flags,bans,fn_f) return filter_targets(origin,range,flags,bans,fn_f) end
  U.detect_foremost_enemy_in_range_filter_off=function(origin,range,flags,bans) local first=filter_targets(origin,range,flags,bans,nil); return first end
  U.detect_foremost_enemy_between_range_filter_off=function(origin,min_r,max_r,flags,bans)
    local first=filter_targets(origin,max_r,flags,bans,function(e)
      local dx=e.pos.x-origin.x;local dy=(e.pos.y-origin.y)/0.7
      return dx*dx+dy*dy >= min_r*min_r
    end)
    return first
  end
  U.calculate_enemy_ffe_pos=function(e) return V.vclone(e.pos) end
  package.loaded.utils=U;package.loaded.script_utils=SU;package.loaded.grid_db=GR
  package.loaded.path_db=P;package.loaded.sound_db=sound;package.loaded["kr1.game_settings"]=GS
  package.loaded.scripts=scripts
  local HU=assert(loadstring(read("kr1/hero_utils.lua")))()
  package.loaded.hero_utils=HU
  env.level_up_basic=HU.level_up_basic;env.upgrade_skill=HU.upgrade_skill;env.update_hp=HU.update_hp;env.ready_to_use_skill=HU.ready_to_use_skill
  -- Preload shared particle base from kr1/heroes.lua
  local heroes_src=read("kr1/heroes.lua")
  local ps_block=assert(heroes_src:match('(tt = RT%("ps_arrow_multishot_hero_alleria".-\n)tt = '), "missing ps_arrow_multishot_hero_alleria")
  local ps_chunk=assert(loadstring(ps_block));setfenv(ps_chunk,env);ps_chunk()
  local chunk=assert(loadstring(read("kr1/heroes/hero_alleria/templates.lua")));setfenv(chunk,env);chunk()
  local hero_tmpl=E:get_template("hero_alleria")
  local cat_tmpl=E:get_template("soldier_alleria_wildcat")
  local multi_tmpl=E:get_template("arrow_multishot_hero_alleria")
  local function make_hero(level)
    local h=E:create_entity("hero_alleria");h.id=1;h.health.hp=nil
    h.nav_rally={pos=V.v(0,0),center=V.v(0,0),new=false};h.nav_grid.waypoints={}
    for l=1,level do h.hero.level=l;hero_tmpl.hero.fn_level_up(h,store) end
    h.melee.order=U.attack_order(h.melee.attacks)
    h.ranged.order=U.attack_order(h.ranged.attacks)
    return h
  end
  local out={levels={},animation_lengths=lengths,melee_order={},ranged_order={},ranged_attacks={},multishot={},missileshot={},wildcat_pos={},wildcat_info={}}
  for l=1,10 do
    local h=make_hero(l)
    local ab=E:get_template("arrow_hero_alleria").bullet
    local mb=E:get_template("arrow_multishot_hero_alleria")
    local ms=E:get_template("arrow_hero_alleria_missile").bullet
    local cow=h.hero.skills.callofwild
    local cat_n,cat_e,cat_min,cat_max=0,0,0,0
    if cow.level>0 then
      local c=E:create_entity("soldier_alleria_wildcat");c.owner=h
      store.level_difficulty=2;cat_tmpl.fn_level_up(c,store,cow);cat_n=c.health.hp_max;cat_min=c.melee.attacks[1].damage_min;cat_max=c.melee.attacks[1].damage_max
      local c2=E:create_entity("soldier_alleria_wildcat");c2.owner=h
      store.level_difficulty=1;cat_tmpl.fn_level_up(c2,store,cow);cat_e=c2.health.hp_max
      store.level_difficulty=2
    end
    out.levels[#out.levels+1]={
      level=l,hp=h.health.hp,armor=h.health.armor,regen=h.regen.health,
      melee_min=h.melee.attacks[1].damage_min,melee_max=h.melee.attacks[1].damage_max,
      ranged_min=ab.damage_min,ranged_max=ab.damage_max,
      multishot=h.hero.skills.multishot.level,
      multishot_cd=h.ranged.attacks[2].cooldown,
      extra_arrows=mb.extra_arrows,
      missileshot=h.hero.skills.missileshot.level,
      target_num=ms.target_num,
      callofwild=cow.level,
      wildcat_hp_normal=cat_n,wildcat_hp_easy=cat_e,wildcat_min=cat_min,wildcat_max=cat_max
    }
  end
  local h10=make_hero(10)
  out.melee_order=h10.melee.order
  out.ranged_order=h10.ranged.order
  -- Wildcat get_info at level 10
  local c10=E:create_entity("soldier_alleria_wildcat");c10.owner=h10
  cat_tmpl.fn_level_up(c10,store,h10.hero.skills.callofwild)
  local cinfo=cat_tmpl.info.fn(c10)
  out.wildcat_info={hp=cinfo.hp,hp_max=cinfo.hp_max,damage_min=cinfo.damage_min,damage_max=cinfo.damage_max,respawn=cinfo.respawn}

  -- Ranged attacks timing & skill XP
  for index=1,3 do for _,start_tick in ipairs({0,37}) do
    local h=make_hero(10);h.pos=V.v(200,200);h.unit.is_stunned=false;inserted={};rows={}
    local target={id=2,pos=V.v(320,200),vis={flags=F_ENEMY,bans=0},health={hp=1000,hp_max=1000,dead=false,armor=0,magic_armor=0,damage_factor=1},unit={hit_offset=V.v(0,12)},nodes_left=10}
    store.entities={[2]=target};store.targets={target};store.tick_ts=start_tick/30
    local a=h.ranged.attacks[index]
    local shoot_tick=-1;local stop=-1
    local co=coroutine.create(function() SU.y_soldier_do_ranged_attack(store,h,target,a,V.vclone(target.pos)) end)
    for tick=start_tick,start_tick+60 do
      store.tick_ts=tick/30;local before=#inserted
      assert(coroutine.resume(co))
      if #inserted>before and shoot_tick<0 then shoot_tick=tick end
      if coroutine.status(co)=="dead" then stop=tick;break end
    end
    out.ranged_attacks[#out.ranged_attacks+1]={index=index-1,start=start_tick,shoot=shoot_tick,stop=stop,xp_queued=h.hero.xp_queued}
  end end

  -- Multishot insert cases
  local function mk_enemy(id,x,y,hp,nl)
    return {id=id,pos=V.v(x,y),vis={flags=F_ENEMY,bans=0},motion={speed=V.v(0,0)},health={hp=hp,hp_max=hp,dead=false,armor=0,magic_armor=0,poison_armor=0,damage_factor=1,damage_factor_magical=1,instakill_resistance=0},unit={hit_offset=V.v(0,12),blood_color=BLOOD_RED},nodes_left=nl}
  end
  for _,case in ipairs({
    {name="rank1_3targets",level=2,targets={{2,320,200,500,10},{3,340,200,500,20},{4,360,200,500,30}}},
    {name="rank5_2targets_overflow",level=10,targets={{2,320,200,100,10},{3,340,200,500,20}}},
    {name="rank1_no_nearby",level=2,targets={}}
  }) do
    make_hero(case.level);inserted={};store.entities={};store.targets={}
    for _,row in ipairs(case.targets) do
      local e=mk_enemy(row[1],row[2],row[3],row[4],row[5])
      store.entities[e.id]=e;store.targets[#store.targets+1]=e
    end
    local main_t=store.entities[2] or mk_enemy(2,320,200,500,10)
    store.entities[2]=main_t
    local b=E:create_entity("arrow_multishot_hero_alleria");b.id=99
    b.pos=V.v(200,212);b.bullet.from=V.v(200,212);b.bullet.to=V.v(320,212);b.bullet.target_id=2
    multi_tmpl.main_script.insert(b,store)
    local clones={}
    for _,cl in ipairs(inserted) do clones[#clones+1]={target_id=cl.bullet.target_id,damage_max=cl.bullet.damage_max,flight_time=cl.bullet.flight_time} end
    out.multishot[#out.multishot+1]={name=case.name,main_flight=b.bullet.flight_time,clones=clones}
  end

  -- Missileshot multi-target cases (real scripts.arrow_missile.update)
  for _,case in ipairs({
    {name="lv2_5targets",level=2,targets={{2,300,200,500,10},{3,350,200,500,20},{4,400,200,500,30},{5,450,200,500,40},{6,500,200,500,50}}},
    {name="lv6_5targets",level=6,targets={{2,300,200,500,10},{3,350,200,500,20},{4,400,200,500,30},{5,450,200,500,40},{6,500,200,500,50}}},
    {name="lv10_5targets",level=10,targets={{2,300,200,500,10},{3,350,200,500,20},{4,400,200,500,30},{5,450,200,500,40},{6,500,200,500,50}}},
    {name="lv6_1target_alive",level=6,targets={{2,300,200,500,10}}}
  }) do
    make_hero(case.level);rows={};inserted={};removed={};store.entities={};store.targets={};store.tick_ts=0
    for _,row in ipairs(case.targets) do
      local e=mk_enemy(row[1],row[2],row[3],row[4],row[5])
      store.entities[e.id]=e;store.targets[#store.targets+1]=e
    end
    local b=E:create_entity("arrow_hero_alleria_missile");b.id=101
    b.pos=V.v(200,212);b.bullet.from=V.v(200,212);b.bullet.to=V.v(300,212);b.bullet.target_id=2
    scripts.arrow.insert(b,store)
    local co=coroutine.create(function() scripts.arrow_missile.update(b,store) end)
    for tick=0,200 do
      store.tick_ts=tick/30
      assert(coroutine.resume(co))
      if coroutine.status(co)=="dead" then break end
    end
    local hits={}
    for _,r in ipairs(rows) do hits[#hits+1]={tick=r.tick,target_id=r.target_id,value=r.value} end
    out.missileshot[#out.missileshot+1]={name=case.name,target_num=b.bullet.target_num,hits=hits}
  end

  -- Wildcat spawn pos from real path_db:get_all_valid_pos on level 6 & level 12
  local function eval(path,values)local f=assert(loadstring(read(path)));setfenv(f,setmetatable(values or {},{__index=_G}));return f()end
  for _,name in ipairs({"is_node_valid","is_path_active","get_visible_start_node","get_visible_end_node","get_all_valid_pos"})do fn("all/path_db.lua","path_db:"..name)end
  for _,name in ipairs({"get_coords","cell_type"})do fn("all/grid_db.lua","grid_db:"..name)end
  for _,level_id in ipairs({6,12}) do
    local paths=eval(string.format("kr1/generations/kr1/data/levels/level_%03d_paths.lua",level_id),{v=V.v})
    local grid=eval(string.format("kr1/generations/kr1/data/levels/level_%03d_grid.lua",level_id))
    P.paths=paths.paths;P.active_paths=paths.active;P.invalid_ranges={};P.visible_path_start_node={};P.visible_path_end_node={}
    for i,p in ipairs(P.paths) do P.invalid_ranges[i]={};P.visible_path_end_node[i]=#p[1];if P.active_paths[i]==nil then P.active_paths[i]=true end end
    GR.grid=grid.grid;GR.ox=grid.ox;GR.oy=grid.oy;GR.cell_size=16;GR.grid_w=#GR.grid;GR.grid_h=#GR.grid[1]
    local origin=P.paths[1][1][math.min(80,#P.paths[1][1])]
    local positions=P:get_all_valid_pos(origin.x,origin.y,30,50,TERRAIN_LAND,nil,NF_RALLY)
    local first=positions[1]
    out.wildcat_pos[#out.wildcat_pos+1]={level_id=level_id,origin={x=origin.x,y=origin.y},found=first~=nil,pos=first and {x=first.x,y=first.y} or {}}
  end
  return out
end

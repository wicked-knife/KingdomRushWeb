"""Validate frozen input hashes, all runtime animation/audio references and repacked pixels."""
from pathlib import Path
import argparse, hashlib, json, math
from PIL import Image
from campaign_content import export_spec
from battle_shared_atlases import load_merged_level_atlas, shared_dir

ROOT = Path(__file__).resolve().parents[1]

def read(path): return json.loads(path.read_text(encoding="utf-8"))
def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()

def verify(level_id=1):
    level_name=f"level{level_id:02d}"
    folder=ROOT/f"data/{level_name}"; manifest=read(folder/"manifest.json"); data=read(folder/"definition.json")
    spec=export_spec(level_id)
    source=Path("D:/projects/KingdomRushDove")
    for name,digest in data["source"]["inputs"].items(): assert sha(source/name)==digest, name
    for name,digest in manifest["source_texture_hashes"].items(): assert sha(ROOT/name)==digest, name
    for resource in manifest["data"]+manifest["resources"]: assert (ROOT/resource.removeprefix("res://")).is_file(),resource
    for bucket in manifest.get("shared_groups", []):
        sdir=shared_dir(bucket); sman=read(sdir/"manifest.json")
        assert sman["source"]["commit"] == data["source"]["commit"], bucket
        for name,digest in sman["source_texture_hashes"].items(): assert sha(ROOT/name)==digest, (bucket, name)
        for resource in sman["data"]+sman["resources"]: assert (ROOT/resource.removeprefix("res://")).is_file(), (bucket, resource)
    assert set(data["modes"]) == {"2", "3"}
    for mode in (2, 3):
        selected=data["modes"][str(mode)]
        expected_cash = {
            2: {1:230, 2:310, 3:400, 4:750, 5:1000, 6:1200, 7:1000, 8:1100, 9:2000, 10:1800, 11:2100, 12:1600, 13:1400, 14:2000, 15:1000, 16:1250, 17:1500, 18:1500, 19:1900, 22:1700},
            3: {1:360, 2:275, 3:660, 4:1500, 5:1500, 6:800, 7:1200, 8:1200, 9:2400, 10:2200, 11:2600, 12:2800, 13:1400, 14:1600, 15:800, 16:1300, 17:1800, 18:1800, 19:2200, 22:3500},
        }
        assert selected["waves"]["cash"] == expected_cash[mode][level_id]
        assert selected["waves"]["lives"] == 1 and len(selected["waves"]["groups"]) == (6 if mode==2 else 1)
        assert all(e.get("editor.game_mode",0) in (0,mode) for e in selected["layout"]["entities_list"])
        assert f"kr1/generations/kr1/data/waves/level_{level_id:03d}_waves_{'heroic' if mode==2 else 'iron'}.lua" in data["source"]["inputs"]
        for e in selected["layout"]["entities_list"]:
            if "tower.holder_id" in e: assert e["template"] in data["templates"]
        for group in selected["waves"]["groups"]:
            for wave in group["waves"]:
                assert 1 <= wave["path_index"] <= len(data["paths"]["paths"])
                for spawn in wave["spawns"]:
                    for key in ("creep","creep_aux"):
                        if spawn.get(key): assert spawn[key] in data["templates"]
    if level_id==5:
        towers={str(e["tower.holder_id"]):e["template"] for e in data["modes"]["3"]["layout"]["entities_list"] if "tower.holder_id" in e}
        assert {site for site,t in towers.items() if t=="tower_archer_3"}=={"1","3","4"}
        assert {site for site,t in towers.items() if t=="tower_elf_holder"}=={"5","7"}
    atlas=load_merged_level_atlas(folder); animations=read(folder/"animations.json")["animations"]
    if level_id == 9:
        for layout in [data["layout"], *[mode["layout"] for mode in data["modes"].values()]]:
            cave = next(e for e in layout["entities_list"] if e.get("render.sprites[1].name") == "stage9_cave1")
            sprite = data["templates"][cave["template"]]["render"]["sprites"][0]
            assert sprite["name"] == "stage9_cave1" and sprite["z"] == 3000 and sprite["sort_y"] == 100
            assert sprite["anchor"] == {"x": 0.5, "y": 0.08}
            assert sprite["name"] in atlas["lookup"], "Missing cave foreground mask"
    assert {"range_circle","rally_circle"} <= atlas["lookup"].keys(), level_name
    if "tower_arcane_wizard" in data["templates"]:
        assert "tower_arcane_wizard_teleport" in animations, "Missing tower cast animation cancels teleport before emission"
    # Every default sprite must resolve, including suffixes such as explosion_big
    # and explode_small. Merely validating already-selected animations misses them.
    for template_name,template in data["templates"].items():
        for sprite_index,sprite in enumerate(template.get("render",{}).get("sprites",[]),1):
            if any(t.get("sprite_id")==sprite_index for t in template.get("texts",{}).get("list",[])): continue
            name=sprite.get("name", "").replace("%04i","0001")
            key=sprite.get("prefix", "")+"_"+name if sprite.get("prefix") else name
            script_states=[entry.split(":",1)[1] for entry in spec["export"].get("script_animation_starts",[]) if entry.split(":",1)[0]==template["template_name"]]
            size_states=[variant+"_"+name for variant in sprite.get("size_names",[])]
            assert key in animations or name in atlas["lookup"] or any(sprite.get("prefix","")+"_"+state in animations for state in script_states+size_states+sprite.get("size_names",[])), (template_name,key)
            if level_id >= 5:
                for prefix in sprite.get("size_prefixes",[]):
                    for state in ("start","loop","end"): assert prefix+"_"+state in animations,(template_name,prefix,state)
                for state in sprite.get("size_names",[]):
                    states=[state+"_"+c for c in ("red","green","gray","orange","violet")] if sprite.get("use_blood_color") else [state]
                    for variant in states: assert sprite.get("prefix","")+"_"+variant in animations or sprite.get("prefix","")+"_"+variant+"_"+name in animations,(template_name,variant)
        info=template.get("info",{})
        if info.get("portrait"): assert info["portrait"] in atlas["lookup"],template_name
    for template_name,template in data["templates"].items():
        if "bullet" not in template: continue
        bullet=data["templates"][template_name]["bullet"]
        for key in ["hit_fx","hit_decal","hit_blood_fx"]:
            if bullet.get(key): assert bullet[key] in data["templates"],(template_name,key)
        if level_id >= 4 and bullet.get("hit_fx_water"): assert bullet["hit_fx_water"] in data["templates"],template_name
    for name,definition in animations.items():
        for number in definition["frames"]: assert f"{definition['prefix']}_{int(number):04d}" in atlas["lookup"],name
    from upgrades_contract import validate_technology_resources
    validate_technology_resources(data, animations, atlas, read(folder/"sounds.json"))
    images={}; originals={}; original_atlases={}
    frame_dirs=atlas["frame_dirs"]
    for name,f in atlas["frames"].items():
        group=f["source_group"]
        if group not in original_atlases: original_atlases[group]=read(ROOT/f"assets/kingdom_rush/data/atlases/{group}.json")
        old=original_atlases[group]["frames"][f["source_frame"]]
        for field in ["logical_size","original_size","trim","ref_scale"]: assert f[field]==old[field],(name,field)
        original_path=ROOT/"assets/kingdom_rush/kr1-desktop/images/fullhd"/old["sheet"]
        if original_path not in originals: originals[original_path]=Image.open(original_path).convert("RGBA")
        sheet_path=frame_dirs[name]/f["sheet"]
        if sheet_path not in images: images[sheet_path]=Image.open(sheet_path).convert("RGBA")
        x,y,w,h=f["region"]; ox,oy,ow,oh=old["region"]
        width=math.ceil(ox+ow)-math.floor(ox); height=math.ceil(oy+oh)-math.floor(oy)
        a=originals[original_path].crop((math.floor(ox),math.floor(oy),math.floor(ox)+width,math.floor(oy)+height))
        b=images[sheet_path].crop((math.floor(x),math.floor(y),math.floor(x)+width,math.floor(y)+height))
        assert a.tobytes()==b.tobytes(),name
    for alias,canonical in atlas["lookup"].items(): assert canonical in atlas["frames"],alias
    for im in [*images.values(),*originals.values()]: im.close()
    report={"passed":True,"source_commit":data["source"]["commit"],"source_inputs":len(data["source"]["inputs"]),"frames":len(atlas["lookup"]),"canonical_frames":len(atlas["frames"]),"animations":len(animations),"resources":len(manifest["resources"]),"sha256":{p.name:sha(p) for p in sorted(folder.glob('*')) if p.suffix in ['.json','.png']}}
    (ROOT/f"reports/{level_name}_assets.json").write_text(json.dumps(report,indent=2)+"\n",encoding="utf-8")
    print(json.dumps({k:v for k,v in report.items() if k!='sha256'}))

if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    from campaign_content import level_ids
    parser.add_argument("--level",type=int,choices=level_ids(),default=1)
    args=parser.parse_args()
    verify(args.level)

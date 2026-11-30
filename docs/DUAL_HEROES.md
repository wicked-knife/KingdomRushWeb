# 多英雄参战（马利克 / 艾莉瑞雅 / 杰拉尔德 / 英格瓦 / 艾洛拉 / 索尔）

当前基准为 Dove 2.1.1.5 / `71967ce710812a066694e7abe12537518f9ec862`。已打通完整双英雄战斗底座，实装 **马利克（`hero_malik`）**、**艾莉瑞雅·迅风（`hero_alleria`）**、**杰拉尔德·追光者（`hero_gerald`）**、**熊人英格瓦（`hero_ingvar`）**、**艾洛拉·冬歌（`hero_elora`）** 与 **雷神索尔（`hero_thor`）** 共 6 位参战英雄，支持 6 选 2 任意组合同场参战。

## 双英雄底座

- **模块解耦**：
  - `scripts/battle/dove_heroes.gd`：负责多英雄通用出生（兼容 `custom_spawn_pos` 单点／数组与默认 `decal_defend_point`）、入场／升级动画（兼容 `levelup` / `levelUp`）、A* 网格移动与移动免疫、经验与等级结算、统一近战闪避反击入口 `try_dodge`、死亡／墓碑／复活周期，并按 `hero.template` 显式分派至专属英雄模块。
  - `scripts/battle/dove_hero_malik.gd`：马利克专属升级、猛击与地震传播逻辑。
  - `scripts/battle/dove_hero_alleria.gd`：艾莉瑞雅与野猫专属逻辑。
  - `scripts/battle/dove_hero_gerald.gd`：杰拉尔德·追光者专属护盾反击、神圣打击、勇气激励与圣骑士召唤逻辑。
  - `scripts/battle/dove_hero_ingvar.gd`：熊人英格瓦专属双形态变身、3 连击熊爪、熊态回血与先祖召唤（含熊态冷却补偿）逻辑。
  - `scripts/battle/dove_hero_elora.gd`：艾洛拉·冬歌专属冰霜箭、冰风暴地刺、永冻光环与脚下寒霜粒子／特效层同步逻辑。
  - `scripts/battle/dove_hero_thor.gd`：雷神索尔专属连锁闪电（含 `side_effect` 减雷击冷却）、雷霆战锤二段感电晕眩与 `ray_hero_thor` 射线逻辑（并联动 `dove_tesla.gd` 实现特斯拉电塔 × 索尔源版连锁协同）。
- **底部 HUD 与交互（对齐 `all-desktop/game_gui.lua:3379-3423`）**：
  - 单英雄保持原位（头像 `x=15`，技能栏 `x=105`，单位信息栏左边界 `352`）。
  - 双英雄自动切换左右专用头像框（`heroPortrait_L_0001/0003` 位于 `x=8`、`heroPortrait_R_0001/0003` 位于 `x=92`）并在 `x=101` 绘制 `heroPortrait_separator`；技能栏与提前开波冷却奖励特效同步右移至 `x=175`；单位信息栏左边界右移至 `422`，在 `1280×720` 与 `1024×768` 下均无重叠。
  - 点击已选中英雄头像可反选，点击另一存活英雄头像即时切换；新增 Dove 默认英雄快捷键 `A`（1 号英雄）与 `D`（2 号英雄）。
  - 英雄殿堂已移除底部参战／预览提示文案，并将技能详情重做为 Dove 风格左侧木钢按钮栏与内嵌暗木钢框详情面板，同时优化加载中与加载失败浮卡、平滑金色进度条与按钮悬停反馈（修复 Godot 4 `str({})` 悬停态匹配）。
  - **大地图双英雄按钮重设计（`scripts/map/map_interface.gd`）**：单英雄／未选英雄保持原版单圆徽章；双英雄改为对称**双圆拉丝钢框徽章**（沿用原版 `mapButtons_notxt_0001/0002` 的银翼外扩、顶部菱冠与木质铭牌，完整呈现两位英雄面部，避免 Dove 原版无分割斜切导致的半脸拼接），并同步修复地图底部按钮在 Godot 4 中 `str({})` 导致的悬停态（金色外描边 + 暖色木牌）未触发问题。
- **模式限制**：英雄挑战／钢铁挑战的 `locked_hero` 规则对双英雄同时生效，进入挑战不清除大厅选择；选中「已实装 + 仅预览」组合时仅出战已实装英雄，不破坏存档选择。

## 马利克（`hero_malik`）

- **解锁与基础规则**：默认开放，每局从 1 级／0 经验开始（重开／换关归零，英雄大厅选择保存在槽位中）。移动采用 `scripts/battle/dove_grid_path.gd` 的 Dove 网格 A* 与航点规则（保留源堆排序、邻点顺序与迭代上限），移动期间不可被普通攻击选中、毒伤保留；非法落点保留选择并提示，右键取消。
- **经验、回血与死亡复活**：伤害经验按实际减伤后的伤害计算，地震在选中技能时获得固定经验；每批经验独立四舍五入，一次结算最多升一级，升级回血并播放不可中断源动画。闲置回血保留源脱战等待与累计计时。普通死亡播放一次死亡动作并保持尸体，2 秒后切换为墓碑，死亡起算 15 秒后播放复活动作并满血恢复操作；死亡后自动取消指挥选择并禁用头像；解体、吞噬与寄生死亡分别处理隐藏与特效。
- **技能实现（对齐 `kr1/heroes/hero_malik/templates.lua` 与 `all/scripts.lua`）**：
  - 普通攻击、带眩晕重击、范围猛击（`smash`）与地震（`fissure`）均按源模板和实际脚本实现；技能按等级解锁。
  - 地震同时向道路两端及其他主路传播，后续脉冲覆盖两条侧路；地震碎石播放一次后隐藏，地面弹坑独立淡出并移除。

## 艾莉瑞雅·迅风（`hero_alleria`）

- **解锁与基础属性**：通过第 5 关解锁（沿用源 `available = {mode="level", gen="kr1", level=5}`），1–10 级生命 `200–410`、近战 `3–5` 至 `21–34`、普攻箭矢 `4–16` 至 `13–55`、脱战每秒回复 `ceil(hp_max * 0.2)`。
- **科技联动**：`arrow_hero_alleria` 已在 `data/upgrades/definition.json` 的 `groups.arrows` 中，自动吃满弓手科技 `archer_piercing`（破甲）、`archer_precision`（Dove 2.1.1.5 起 15% 暴击，多重射击与追猎箭矢除外）与 `archer_el_bloodletting_shoot`（流血）。
- **技能实现（对齐 `kr1/heroes/hero_alleria/templates.lua` 与 `all/scripts.lua`）**：
  - **多重射击（`multishot`）**：2/4/6/8/10 级提升 1–5 阶，额外分裂 `2/4/6/8/10` 支真实伤害箭矢（`15–50`），`extra_arrows_range = 100`，溢出箭矢按 `predict_damage` 追踪剩余血量并降低 `damage_max -= 20`，附带 `ps_arrow_multishot_hero_alleria` 绿色拖尾粒子。
  - **追猎箭矢（`missileshot`）**：2/4/6/8/10 级提升 1–5 阶，`target_num = 3/4/5/6/7`，真实伤害 `60–120`，扩展 `dove_arrow_missile.gd` 支持多目标追踪与同帧 `goto missile_logic` 重定向，同时保持精灵塔单目标追踪箭（`target_num = 1`）零回归。
  - **野性呼唤（`callofwild` & `soldier_alleria_wildcat`）**：4/7/10 级提升 1–3 阶，按 `path_db:get_all_valid_pos` 在 `(30, 50)` 纯陆地可集结节点处召唤野猫；施法期间无敌且不可打断，野猫播放一次非循环 `spawn` 动画后可拦截地面敌人、随艾莉瑞雅集结移动、随技能升级即时升阶并满血；阵亡时清空主人引用并启动 12 秒冷却，播放一次非循环 `death` 动画后遵守 `unit.hide_after_death = true` 隐藏，待 `dead_lifetime = 2s` 到期后移除实体。

## 杰拉尔德·追光者（`hero_gerald`）

- **解锁与基础属性**：通过第 6 关解锁（沿用源 `available = {mode="level", gen="kr1", level=6}`），1–10 级生命 `430–880`、物理护甲 `0.40–0.85`、近战 `11–18` 至 `29–45`、`shared_cooldown = true`。
- **技能实现（对齐 `kr1/heroes/hero_gerald/templates.lua`）**：
  - **格挡反击（`shield`）**：2/5/8 级提升 1–3 阶，闪避率 `35%/55%/75%`（对 Boss ×0.5、对范围攻击 ×0.6），`time_before_hit` 判定成功后以 200% 真实伤害反击，且神圣打击不可打断。
  - **神圣打击（`holystrike`）**：范围物理伤害并对命中敌人施加 4 秒 `mod_paladin_silence` 沉默。
  - **勇气激励（`courage` & `mod_gerald_courage`）**：为范围内友军提供完整回血／双抗／攻击增益（英雄减半回血与双抗、完整攻击加成），到期干净回滚不残留。
  - **召唤圣骑士援军（`reinforcement`）**：10 帧淡入登场、14 秒存活周期并正确拦截地面敌人。

## 艾洛拉·冬歌（`hero_elora`）

- **解锁与基础属性**：通过第 9 关解锁（沿用源 `available = {mode="level", gen="kr1", level=9}`），1–10 级生命 `250–610`、魔抗 `0.30–0.75`，双层精灵（层 2 `hero_elora_frostEffect` 随隐身／死亡同步切换）与 `ps_elora_run` 移动粒子。
- **科技联动**：`bolt_elora_freeze` 与 `bolt_elora_slow` 已归属 `data/upgrades/definition.json` 的 `groups.bolts`，自动吃满法师科技 `mage_arcane_shatter`（破甲）与 `mage_slow_curse`（减速）。
- **技能实现（对齐 `kr1/heroes/hero_elora/templates.lua` 与 `all/scripts.lua`）**：
  - **寒冰箭（`frost_bolts`）**：27% 概率发射 `bolt_elora_freeze`（触发 `mod_elora_bolt_freeze` 冰封，遵守 `F_FREEZE` 免疫、隐藏原精灵并渲染蓝色定格快照 + 地面／飞行冰块 `freeze_creep_ground/air_*`，到期播放非循环 `end` 碎裂动画），其余 100% 附加减速。
  - **冰风暴（`ice_storm`）**：沿敌军路径生成 `3/5/8` 根 `elora_ice_spike`（`DAMAGE_MAGICAL_EXPLOSION` 魔法爆炸伤害 + 双层地面裂纹贴花）。
  - **永冻（`permafrost`）**：沿路径部署 `6/8/10` 个 `aura_chill_elora` 减速光环（含 0.2 秒淡出收尾）。

## 熊人英格瓦（`hero_ingvar`）

- **解锁与基础属性**：通过第 8 关解锁（沿用源 `available = {mode="level", gen="kr1", level=8}`），1–10 级生命 `430–670`、护甲 `0.13–0.40`、近战 `27–45` 至 `51–85`，普攻附带 `decal_ingvar_attack` 裂地贴花，`attack2` 为 40% 概率 1.2 倍 `DAMAGE_RUDE` 范围打击。
- **技能实现（对齐 `kr1/heroes/hero_ingvar/templates.lua`）**：
  - **先祖召唤（`ancestors_call` & `soldier_ingvar_ancestor`）**：2/4/6/8 级提升 1–4 阶，沿最近可集结路径节点偏移 `±[4, 8]` 召唤 `1/2/3/4` 名先祖灵（`150–300` HP、`25%` 护甲、`raise` 出土动画、14 秒存活）。若在熊形态触发，先变回维京人并按剩余熊态时长补偿 `bear` 冷却。
  - **狂熊形态（`bear` & `aura_ingvar_bear_regenerate`）**：4/7/10 级提升 1–3 阶，血量低于 50% 触发 `toBear` 变身，动态切换精灵前缀为 `hero_ingvar_bear`、`UnitInfo` 同步切至熊爪攻击面板、开启 `DAMAGE_BASE_TYPES` 全常规伤害免疫、每秒通过 `aura_ingvar_bear_regenerate` 回复 5 点生命、使用 3 连击 `hit_times={10,25,41}` 近战（`24–50` 至 `60–86`）；持续 `10/12/14` 秒到期或阵亡前经 `toViking` 还原。

## 雷神索尔（`hero_thor`）与特斯拉电塔协同

- **解锁与基础属性**：通过第 10 关解锁（沿用源 `available = {mode="level", gen="kr1", level=10}`），1–10 级生命 `380–650`、护甲 `0.43–0.70`、近战 `25–31` 至 `44–55`、近战攻速随等级缩短（`1.00s → 0.82s`）、`lightning_heal = 22..40`、`levelUp` 驼峰入场与 5 秒墓碑显影。
- **技能实现（对齐 `kr1/heroes/hero_thor/templates.lua`）**：
  - **连锁闪电（`chainlightning`）**：2/5/8 级提升 1–3 阶，近战 `28%/32%/36%` 概率触发不可闪避电击（`40/50/60` 电伤 + `mod_tesla_overcharge`），`side_effect` 立即缩短「雷霆一击」1 秒冷却，延时 2 帧向 `[40, 110]` 范围内敌人齐射 `5/7/9` 道 `ray_hero_thor` 动态拉伸雷电射线并附加 `mod_ray_hero_thor` 电击持续伤害。
  - **雷霆一击（`thunderclap`）**：4/7/10 级提升 1–3 阶，远程投掷 `hammer_hero_thor` 战锤命中主目标造成 `60/80/120` 电伤与晕眩，延时 3 帧在 `70/77/84` 范围内对周围敌人造成 `50/70/90` 二次电伤、随机 `[2, 3/4/6]` 秒晕眩与 `mod_tesla_overcharge`，同时渲染双层非循环雷暴特效（`mod_hero_thor_thunderclap` / `explosion`）与 `fx_hero_thor_thunderclap_disipate`。
- **特斯拉电塔 × 索尔连锁协同（对齐 `kr1/game_scripts.lua:1989-2058`）**：
  - `dove_tesla.gd` 在 `ray_tesla` 弹射选敌时优先检测范围内尚未命中的存活 `hero_thor`：命中索尔时回复其 `lightning_heal`（`22..40`）生命、不消耗弹射计数（子射线重置 `bounces = 0`）、将弹射范围倍增（`bounce_range *= 2`、`orig_bounce_range += bounce_range`）并将最大弹射次数放大为 **5 倍**；场上无索尔时行为与原有逻辑完全一致。

## 资源与验证

独立跨关卡英雄包均由 `tools/prepare_hero_combat.py --all` 统一导出（双精度保留命中时间、记录输入哈希与隐式死亡特效依赖），并通过 `tools/verify_hero_malik_assets.py --all` 逐帧像素校验：
- `data/hero_malik_combat`（马利克，10 模板 / 212 独立帧 / 21 动画）
- `data/hero_alleria_combat`（艾莉瑞雅，13 模板 / 328 帧引用 / 28 动画 / 12 音效）
- `data/hero_gerald_combat`（杰拉尔德，9 模板 / 364 帧引用 / 27 动画 / 9 音效）
- `data/hero_elora_combat`（艾洛拉，14 模板 / 475 帧引用 / 32 动画 / 12 音效）
- `data/hero_ingvar_combat`（英格瓦，8 模板 / 412 帧引用 / 26 动画 / 11 音效）
- `data/hero_thor_combat`（索尔，13 模板 / 417 帧引用 / 27 动画 / 10 音效）

```powershell
python tools/prepare_hero_combat.py --all
python tools/prepare_hero_reference.py
python tools/verify_hero_malik_assets.py --all
python tools/verify_content_catalog.py
python tools/run_tests.py --all
python tools/run_tests.py --native
```

- 专项测试与验收报告：`tests/verify_hero_malik.gd`（`reports/hero_combat_logic.json`）、`tests/verify_dual_heroes.gd`（`reports/dual_heroes_logic.json`）、`tests/verify_gerald_elora.gd`（`reports/gerald_elora_logic.json`）、`tests/verify_ingvar_thor.gd`（`reports/ingvar_thor_logic.json`），原生窗口脚本 `tests/dual_heroes_native.gd`、`tests/gerald_elora_native.gd`、`tests/ingvar_thor_native.gd` 及各英雄资产报告 `reports/hero_*_assets.json`。

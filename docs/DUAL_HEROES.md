# 双英雄参战与艾莉瑞雅·迅风

当前基准为 Dove 2.1.1.5 / `71967ce710812a066694e7abe12537518f9ec862`。已打通完整双英雄战斗底座，并实装第二名可参战英雄 **艾莉瑞雅·迅风（`hero_alleria`）**，可与 **马利克（`hero_malik`）** 同场参战。

## 双英雄底座

- **模块解耦**：
  - `scripts/battle/dove_heroes.gd`：负责多英雄通用出生（兼容 `custom_spawn_pos` 单点／数组与默认 `decal_defend_point`）、入场／升级动画、A* 网格移动与移动免疫、经验与等级结算、死亡／墓碑／复活周期，并按 `hero.template` 显式分派至专属英雄模块。
  - `scripts/battle/dove_hero_malik.gd`：马利克专属升级、猛击与地震传播逻辑。
  - `scripts/battle/dove_hero_alleria.gd`：艾莉瑞雅与野猫专属逻辑。
- **底部 HUD 与交互（对齐 `all-desktop/game_gui.lua:3379-3423`）**：
  - 单英雄保持原位（头像 `x=15`，技能栏 `x=105`，单位信息栏左边界 `352`）。
  - 双英雄自动切换左右专用头像框（`heroPortrait_L_0001/0003` 位于 `x=8`、`heroPortrait_R_0001/0003` 位于 `x=92`）并在 `x=101` 绘制 `heroPortrait_separator`；技能栏与提前开波冷却奖励特效同步右移至 `x=175`；单位信息栏左边界右移至 `422`，在 `1280×720` 与 `1024×768` 下均无重叠。
  - 点击已选中英雄头像可反选，点击另一存活英雄头像即时切换；新增 Dove 默认英雄快捷键 `A`（1 号英雄）与 `D`（2 号英雄）。
  - 英雄殿堂底部提示文案改为动态读取 `data/campaign_content.json` 的 `combat_heroes`（当前显示「艾莉瑞雅、马利克可参战，其余英雄可预览」），并优化英雄殿堂加载中与加载失败界面的简约深木金边浮卡、平滑金色进度条与按钮悬停反馈（同时修复 Godot 4 `str({})` 悬停态匹配）。
  - **大地图双英雄按钮重设计（[scripts/map/map_interface.gd](file:///D:/projects/KingdomRushWeb/scripts/map/map_interface.gd)）**：单英雄／未选英雄保持原版单圆徽章；双英雄改为对称**双圆拉丝钢框徽章**（沿用原版 `mapButtons_notxt_0001/0002` 的银翼外扩、顶部菱冠与木质铭牌，完整呈现两位英雄面部，避免 Dove 原版无分割斜切导致的半脸拼接），并同步修复地图底部按钮在 Godot 4 中 `str({})` 导致的悬停态（金色外描边 + 暖色木牌）未触发问题。
- **模式限制**：英雄挑战／钢铁挑战的 `locked_hero` 规则对双英雄同时生效；选中「已实装 + 仅预览」组合时仅出战已实装英雄，不破坏存档选择。

## 艾莉瑞雅·迅风（`hero_alleria`）

- **解锁与基础属性**：通过第 5 关解锁（沿用源 `available = {mode="level", gen="kr1", level=5}`），1–10 级生命 `200–410`、近战 `3–5` 至 `21–34`、普攻箭矢 `4–16` 至 `13–55`、脱战每秒回复 `ceil(hp_max * 0.2)`。
- **科技联动**：`arrow_hero_alleria` 已在 `data/upgrades/definition.json` 的 `groups.arrows` 中，自动吃满弓手科技 `archer_piercing`（破甲）、`archer_precision`（Dove 2.1.1.5 起 15% 暴击，多重射击与追猎箭矢除外）与 `archer_el_bloodletting_shoot`（流血）。
- **技能实现（对齐 `kr1/heroes/hero_alleria/templates.lua` 与 `all/scripts.lua`）**：
  - **多重射击（`multishot`）**：2/4/6/8/10 级提升 1–5 阶，额外分裂 `2/4/6/8/10` 支真实伤害箭矢（`15–50`），`extra_arrows_range = 100`，溢出箭矢按 `predict_damage` 追踪剩余血量并降低 `damage_max -= 20`，附带 `ps_arrow_multishot_hero_alleria` 绿色拖尾粒子。
  - **追猎箭矢（`missileshot`）**：2/4/6/8/10 级提升 1–5 阶，`target_num = 3/4/5/6/7`，真实伤害 `60–120`，扩展 `dove_arrow_missile.gd` 支持多目标追踪与同帧 `goto missile_logic` 重定向，同时保持精灵塔单目标追踪箭（`target_num = 1`）零回归。
  - **野性呼唤（`callofwild` & `soldier_alleria_wildcat`）**：4/7/10 级提升 1–3 阶，按 `path_db:get_all_valid_pos` 在 `(30, 50)` 纯陆地可集结节点处召唤野猫；施法期间无敌且不可打断，野猫播放一次非循环 `spawn` 动画后可拦截地面敌人、随艾莉瑞雅集结移动、随技能升级即时升阶并满血；阵亡时清空主人引用并启动 12 秒冷却，播放一次非循环 `death` 动画后遵守 `unit.hide_after_death = true` 隐藏，待 `dead_lifetime = 2s` 到期后移除实体。

## 资源与验证

`data/hero_alleria_combat` 为独立跨关卡英雄包，含 13 个模板、328 个帧引用（239 个独立帧）、28 段动画与 12 个音效，由泛化的 `tools/prepare_hero_combat.py --all` 生成并通过 `tools/verify_hero_malik_assets.py --all` 像素校验。

```powershell
python tools/prepare_hero_combat.py --all
python tools/verify_hero_malik_assets.py --all
python tools/prepare_hero_reference.py --hero hero_alleria
python tools/verify_content_catalog.py
& 'D:/godot/Godot_v4.7.2-stable_win64_console.exe' --headless --path . --script tests/verify_dual_heroes.gd
& 'D:/godot/Godot_v4.7.2-stable_win64_console.exe' --headless --path . --script tests/verify_hero_malik.gd
& 'D:/godot/Godot_v4.7.2-stable_win64_console.exe' --path . --resolution 1280x720 --script tests/dual_heroes_native.gd
& 'D:/godot/Godot_v4.7.2-stable_win64_console.exe' --path . --resolution 1024x768 --script tests/dual_heroes_native.gd
```

- 源参照 `tests/fixtures/dove_hero_alleria_source.json` 直接在 LÖVE 中运行 Dove `hero_alleria/templates.lua` 与 `scripts.arrow_missile.update`。
- Headless 专项验证：`verify_dual_heroes.gd` 通过 **133 项检查／34 个场景**，马利克专项 `verify_hero_malik.gd` 通过 **161 项检查／59 个场景**，相邻回归（`verify_hero_room.gd`、`verify_difficulty.gd`、`verify_upgrades.gd`、`verify_content_unification.gd`）全部零失败。
- 原生窗口验证：`1280×720` 通过 **39 项检查**、`1024×768` 通过 **38 项检查**（均含 **40 个文本框零溢出审计**，覆盖大地图双英雄按钮常态／悬停态与英雄殿堂简约加载／失败浮卡），报告输出至 `reports/dual_heroes_logic.json`、`reports/dual_heroes_native_1280x720.json`、`reports/dual_heroes_native_1024x768.json` 与 `reports/hero_alleria_assets.json`。本次按约定未执行 Web 导出。

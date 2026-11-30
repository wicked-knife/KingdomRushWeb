# 运行、检查与交付

项目使用 Godot 4.7.2 兼容渲染器。直接打开 `project.godot` 后按 F6／F5，或运行：

```powershell
& 'D:/godot/Godot_v4.7.2-stable_win64_console.exe' --path .
```

运行现有内容不依赖 Python、LÖVE 或原游戏安装目录。首次导入需要生成 Godot 缓存。

## 更新 Dove 与生成数据

先在干净的 `D:/projects/KingdomRushDove` 拉取最新代码，更新 `data/campaign_content.json.source`，随后执行：

```powershell
python tools/sync_dove_assets.py
python tools/prepare_difficulty.py
python tools/prepare_upgrades.py
python tools/prepare_level01.py --all
python tools/prepare_ending.py
python tools/prepare_map.py
python tools/prepare_heroes.py
python tools/prepare_encyclopedia.py
python tools/prepare_hero_combat.py --all
python tools/prepare_saves.py
python tools/prepare_menu_web.py
python tools/prepare_upgrades.py --reference
python tools/prepare_difficulty_reference.py
```

Python 依赖见 `tools/requirements.txt`。导出脚本默认使用本机源码和 LÖVE 路径，可通过 `--source`、`--love` 指定；每份产物保留源提交和输入文件哈希。媒体与源元数据合并方式见 [素材说明](ASSETS.md)。

## 专项检查与统一测试入口

日常开发优先使用统一并发入口 `tools/run_tests.py` 按改动范围分层运行，避免不必要的全量回放（约定见 [验证约定](TEST_REDUNDANCY_REVIEW.md)）：

```powershell
# 1. 快速共用机制烟雾（7 项核心）
python tools/run_tests.py --quick

# 2. 核心逻辑回归（22 项，含存档/科技/图鉴/多英雄/四难度/塔交易/主线与精英关机制）
python tools/run_tests.py --logic

# 3. Python 资产与目录契约检查（11 项）
python tools/run_tests.py --assets

# 4. 专项单点回归（21 项，含蜘蛛/死亡动画/技能落点/UI 对齐/分包下载等）
python tools/run_tests.py --extended

# 5. 全量无头（--assets + --logic + --extended，共 54 项）
python tools/run_tests.py --all

# 6. 原生窗口画面/输入/音频检查（14 项代表性脚本，1280x720 顺序执行）
python tools/run_tests.py --native

# 按关键词过滤单项测试或检查全部 20 关逐像素资源
python tools/run_tests.py --logic --only level12
python tools/run_tests.py --level-assets
```

重新采集当前源协程样本：设置 `DOVE_SOURCE_DIR` 为源码绝对路径、`DOVE_CATALOG` 为项目目录清单绝对路径、`DOVE_REFERENCE_OUTPUT` 为 `tests/fixtures/dove_current_source.json` 的绝对路径，然后用 LÖVE 运行 `tools/current_reference`。

原生专项脚本包括 `hero_room_visual.gd`、`encyclopedia_native.gd`、`upgrades_native.gd`、`dual_heroes_native.gd`、`difficulty_native.gd`、`loading_screen_visual.gd`、`verify_technology_slot_entry.gd`、`level12_visual.gd`、`elite_levels_native.gd`、`elite_mid_levels_native.gd`、`gerald_elora_native.gd`、`ingvar_thor_native.gd`、`verify_spider.gd`、`verify_death_animation.gd`，截图及临时日志写入忽略目录。画面、输入、音频优先用 Godot 原生窗口；不为日常检查反复导出 Web。

蜘蛛产卵／孵化专项：`python tools/prepare_spider_reference.py` 生成源样本；使用 Godot 的 `--headless --path . --script tests/verify_spider.gd` 检查逻辑，去掉 `--headless` 并加 `--resolution 1280x720` 检查实际画面。两种运行分别保留完整逐帧比较，原生运行另外生成 `reports/spider_native_frames.png`。

死亡动画专项：先运行 `python tools/verify_wolf_death_source.py`，再用 Godot 的 `--headless --path . --script tests/verify_death_animation.gd` 检查逻辑；去掉 `--headless` 并加 `--resolution 1280x720` 检查原生渲染。包括座狼、小狼及共用隐藏规则的代表单位，不运行完整战役。

默认科技专项：

```powershell
python tools/prepare_upgrades.py --check
python tools/verify_upgrades_assets.py
& 'D:/godot/Godot_v4.7.2-stable_win64_console.exe' --headless --path . --script tests/verify_upgrades.gd
& 'D:/godot/Godot_v4.7.2-stable_win64_console.exe' --path . --resolution 1280x720 --script tests/upgrades_native.gd
& 'D:/godot/Godot_v4.7.2-stable_win64_console.exe' --path . --resolution 1024x768 --script tests/upgrades_native.gd
```

`prepare_upgrades.py --reference` 会重新生成实际源补丁和行为样本；不需每次开发都执行。规则和保留的源行为见 [默认科技](DEFAULT_UPGRADES.md)。

六位参战英雄（马利克、艾莉瑞雅、杰拉尔德、英格瓦、艾洛拉、索尔）的独立战斗资源包、逻辑与原生专项命令见 [多英雄参战](DUAL_HEROES.md)。在英雄大厅最多选中两名后，于源版允许英雄的关卡同场出场；点击左下头像（或按 `A`／`D` 快捷键）或本人，再点有效道路位置可指挥移动。本局经验和等级在重开／换关后归零，英雄大厅的选择仍保留在所属槽位。

## 玩家操作与存档

首波单击入口骷髅开始，后续双击同一入口提前开波，空格可直接开波；悬停显示敌人预告及路线。左键选择／建塔／集结／施法，右键取消，Esc 关闭当前界面或暂停，1／2 选择火雨／援军，`A`／`D` 切换 1／2 号英雄。落点指示器出现时隐藏系统鼠标，退出模式或失焦时恢复。

战役三星开放对应挑战。胜利先保存 `last_victory`（含 `gen_id`），进入地图后更新最好星级与下一关；胜利后直接重开并失败会清除尚未结算胜利，已结算成绩保留。三槽存于 `user://saves/slot_1.json` 至 `slot_3.json`；音量和最后槽位存于 `user://settings.json`。新槽位采用 Dove v3 按代际结构（`schema_version=3`，`levels[gen_id]`、`upgrades[gen_id]={list_id, levels}`，总星数分母 `660`、KR1 地图星数分母 `135`），各代际科技 ID 必须为字符串，移除过时 `bag`/`gems` 字段；已有未知字段原样保留。旧版 `schema_version=1` 合法存档加载时自动备份 `.bak_v1` 并无损迁移至 v3（含旧全局关号 `1..26`、`1000 -> kr1/27`、`27..48 -> kr2/1..22` 等映射）。损坏或较新格式不作为空槽覆盖。

地图科技按钮打开默认方案。可跨级购买、点击已购节点退级、撤销或重置，操作即时保存；未结算的胜利星星不能消费。其他方案存档保留原数据并提示暂不支持，当前禁止科技操作与开战。

## Web 交付

```powershell
python tools/web_bootstrap.py export --check-pack
python tools/package_level01.py
python tools/web_bootstrap.py serve
```

交付时集中导出一次。发布包在 `build/KingdomRush-KR1-Levels01-22-Web.zip`，目录在 `build/web`；使用 HTTP 服务访问，不能直接打开 HTML 文件。导出默认 release，开发者入口关闭；需要调试包时显式加 `--debug`。隔离 PCK 检查验证菜单、地图、英雄房间、图鉴、六位战斗英雄和全部 20 关 60 个模式组合（240 个难度组合）的资源，不代替浏览器验收。浏览器由用户手动检查输入、声音解锁、后台标签页和持久化。

导出前自动校验 `verify_dove_update.py`、`verify_content_catalog.py` 与 `verify_upgrades_assets.py`；交付前可运行 `python tools/run_tests.py --all` 与 `python tools/run_tests.py --native` 完成全量回归。

历史战斗快照的当前基准由 `tests/verify_content_unification.gd` 维护。

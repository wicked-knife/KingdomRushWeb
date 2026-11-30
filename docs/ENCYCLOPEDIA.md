# 图鉴（百科全书）接入说明

图鉴功能以 Dove 2.1.1.5（`all-desktop/screen_map.lua`、`kr1-desktop/data/tower_data.lua`、`kr1/generations/*/encyclopedia_entries.lua`、`all/systems/enemy.lua`）为唯一基准，采用独立离线导出与按需 Web 分包（`encyclopedia`），与启动包、大地图包、英雄大厅和关卡包完全隔离。

## 职责与产物

| 入口 | 职责 |
| --- | --- |
| `data/campaign_content.json` (`encyclopedia`) | 声明已启用世代（首批 `["kr1"]`）、输出目录与分页大小（20 塔/页、64 敌/页） |
| `tools/encyclopedia_export/main.lua` | 在隔离 LÖVE 中运行真实 Dove `E:Load()`、`UPGR:patch_templates(6)`、`DI:patch_templates()`、`info.fn`、`U.format_text_expr` 与 `text_utils`，预求值 4 档难度 × 0..6 级科技变体并去重 |
| `tools/prepare_encyclopedia.py` | 导出 `data/encyclopedia/{definition,atlas,catalog,sounds,manifest}.json` 与重打包图集；离线生成去数字的 `encyclopedia_pageNbr_clean` 与缩略图边框裁切元数据 `thumb_crops` |
| `scripts/services/encyclopedia_loader.gd` | 按需下载 `encyclopedia` 分包、校验清单与目录、分帧加载纹理与音频 |
| `scripts/map/encyclopedia_room.gd` | 复刻 Dove `EncyclopediaView` 布局：防御塔/敌人双书签、统一纯色三态边框、动态滑动页码栏、防御塔基础详情与技能红→绿对比双层视图、敌人 6 项难度联动属性、锁定不剧透提示 |
| `scripts/battle/level01_sim.gd` | 敌人经 `_spawn_enemy` 入场时自动检查 `info.encyclopedia_portrait` 与 `not ignore_seen_tracker`，独立于通知弹窗写入 `seen_enemies`，经 `flush_seen` 持久化至存档 |

## 已有与后续关卡的快速接入

- **已实装 20 关（L1–19、L22）**：各关 `definition.json` 均已携带 `info.encyclopedia_portrait` 与 `layout.unlock_towers`，战斗入场按 Dove `seen_tracker` 语义全量生效（包括无弹窗通知的 Boss 与召唤/分裂敌人）。严格遵循 Dove 语义，不对历史通关存档做自动回补。
- **未实装 KR1 精英关（L20–21、L23–27，0 改动接入）**：图鉴首批已包含 KR1 全量 10 座进阶防御塔与 68 名敌人。后续新关按 [关卡接入](CONTENT_INTEGRATION.md) 正常导出即可：敌人模板自动附带 `info.encyclopedia_portrait` 与 `ignore_seen_tracker`，战斗入场自动点亮图鉴；塔解锁由关卡 `unlock_towers` 自动移出存档 `locked_towers`。
- **未来扩充 KR2 / KR3 / KR5 / KR6 世代（1 条命令接入）**：
  1. 在 `data/campaign_content.json` 的 `encyclopedia.generations` 中追加世代 ID（如 `"kr2"`）。
  2. 执行导出与字体/WebP 同步：
     ```powershell
     python tools/prepare_encyclopedia.py
     python tools/prepare_menu_web.py
     python tools/configure_web_imports.py
     ```
  3. 分页网格（20 塔/页、64 敌/页）、滑动窗口页码栏（超 11 页自动展开 `<`/`>`）、无框缩略图裁切与独立分包均自动生效，无需修改图鉴运行时代码。

## 专项验证命令

```powershell
python tests/verify_encyclopedia_assets.py
& 'D:/godot/Godot_v4.7.2-stable_win64_console.exe' --headless --path . --script tests/verify_encyclopedia.gd
& 'D:/godot/Godot_v4.7.2-stable_win64_console.exe' --path . --resolution 1280x720 --script tests/encyclopedia_native.gd
& 'D:/godot/Godot_v4.7.2-stable_win64_console.exe' --path . --resolution 1024x768 --script tests/encyclopedia_native.gd
```

# 验证范围与报告约定

验证范围随变更确定。局部修复先做专项及必要的相邻检查；仅当修改共用机制、专项失败或发现具体连带风险时扩大范围。不要为局部界面修复重复全战役、多分辨率全量操作或反复导出 Web。

- 数据变更逐项核对源金币、生命、波次、路线、布局、禁塔与升级限制。每波完整比较出生时间线，保留预期／实际列表与首次差异；逐敌条数不称为独立场景数。
- 共用机制使用代表场景。暂停、倍速、深拷贝、重开等不在所有关卡模式重复；特殊预置塔、营地和永久卫兵仍各自覆盖。
- 使用源实际函数生成的独立样本验证转换和算法。以生成数据本身计算预期只能证明执行一致，不能单独证明与 Dove 相同。
- 动画验收分别确认源帧／像素、脚本时序／生命周期、实际渲染结果。抽样必须覆盖动作结束后的状态及隐藏／移除边界；图集引用检查和战斗数值快照不能代替。每种生命周期选代表场景，不增加全关卡逐帧回放。
- 首关、第三关、第五关短战斗检查攻击、弹丸、状态、孵化与 RNG。预期快照只在先验证源规则且说明变化原因后更新，不将自动录下的新结果当作源正确性的证明。
- 挑战以 Dove 配置和功能一致性验收。完整胜利回放默认不跑，不要求 AI 打通；不得为了通关改数值、加钱或降低难度。
- 存档检查保留两阶段结算、失败清除、最高成绩、备份恢复、未知字段、多槽隔离。界面事件链与存档单元检查各有职责。
- 日常逻辑使用 Godot headless；画面、输入、音频使用原生窗口。主分辨率检查实际行为，额外分辨率只查受到影响的布局。
- 交付时集中导出一次 Web，验证资源和隔离 PCK。浏览器由用户手动验收，报告不得将资源检查写成浏览器通过。

报告区分独立场景数、模拟帧数、数据条数和断言次数。只保留有助于定位的汇总；逐帧明细、截图、临时日志与构建包放忽略目录。历史报告不充当当前基准或当前验证结果。

默认科技验证范围与当前计数见 [默认科技](DEFAULT_UPGRADES.md) 和 `reports/upgrades_logic.json`。配置数、模板数据条数与独立行为场景分别计数。完整比较及截图留在本地报告目录。

## 测试体系精简与提速（2026-11-29）

- **运行时缓存与校验优化（无语义变更）**：
  - `scripts/services/campaign_levels.gd` 增加按关卡缓存 `_base_cache` 与已校验资源集 `_verified_resources`（提供 `clear_cache()`，并在 `verify_content_unification.gd` 中验证调用方深拷贝隔离与缓存清除），避免单次测试进程内重复解码数百张 PNG/OGG。
  - `scripts/battle/level01_sim.gd` 增加 `animations.json` 缓存 `_anim_cache` 并去除 `_init()` 中多余的 `base_templates`/`base_rules` 二次深拷贝；`scripts/battle/dove_behaviors.gd` 的 `validate_callbacks()` 跳过标量叶子与无错误路径字符串分配。
  - `tests/verify_level07.gd` 移除已由 `verify_upgrades.gd` 覆盖的全关卡循环。
- **消除独立假测试场、子集封装与过时视觉/回放脚本**：
  - 新建 `tests/verify_tower_transactions.gd`（在真实第 2/4/5 关上运行，738 项校验，7.4 s）承接原二/三级防御塔与游侠塔独有事务、驻军替换、弹丸和毒/藤条断言；彻底移除 `data/ranger_arena/`、3 套独立测试场（`tower_upgrade_arena.*`、`tier3_upgrade_arena.*`、`ranger_arena.*`）及 `campaign_content.json` 中的 `arenas` 注册。
  - 合并 `verify_level11_upgrades.gd` → `verify_upgrades.gd`（并按 Dove 2.1.1.5 刷新 `level11_upgrades_source.json`）、`verify_level12_flow.gd` → `verify_level12.gd`、`verify_advanced_barrack_cooldown.gd` → `verify_level08.gd`、`verify_sorcerer_trail.gd` & `verify_misc_presentation.gd` → `verify_level09.gd`、`verify_tesla_animation.gd` → `verify_level10.gd`、`verify_level01.gd` 独有断言 → `verify_content_unification.gd`；删除 `verify_level11_shared.gd`、`verify_level11_ranged_shared.gd`、`verify_campaign_levels.gd`、`verify_challenges.gd`、`verify_godot_assets.gd`。
  - 解耦 `tests/level12_visual.gd` 为独立脚本，删除 25 个早期逐关/重复视觉脚本与整关胜利回放脚本（`level04..11_visual.gd`、`campaign_playback.gd`、`challenge_playback.gd`、`level05_playback.gd`、`dove_saves_native.gd` 等）。
  - 删除已失效的 `tools/verify_level11_delivery.py`、`tools/verify_level12_delivery.py` 及 6 份无人消费/过期夹具，并更新 `tools/web_bootstrap.py` 导出前校验改用现行 `verify_dove_update.py` + `verify_content_catalog.py` + `verify_upgrades_assets.py`；同步修复 `tests/web_packs_native.gd` 中的旧版 v1 `data.levels` 引用。
  - 全面排查并按 Dove 2.1.1.5 刷新保留的专项回归（`dove_death_source.json`、`dove_spider_source.json`、`feedback_source.json`、`followup_source.json`、`verify_campaign_map.gd`、`verify_wave_rewards.gd`、`verify_skill_placement.gd`、`verify_level05.gd`）。
- **数量与耗时对比**：
  - `tests/` 非 `.uid` 文件数：**101 → 53**（减少 **47.5%**）；`tests/fixtures/`：**26 → 21**；共移除 115 项冗余文件/目录。
  - 统一并发入口 `tools/run_tests.py`（默认 4 路并发）：
    - `--assets`（10 项 Python 资产/目录/单元测试）：**3.94 s**（10/10 PASS）
    - `--quick`（6 项核心共用机制）：**21.73 s**（6/6 PASS）
    - `--logic`（17 项核心无头逻辑，含所有合并项）：**45.80 s**（优化前串行 **~689 s / 11.5 min**，提速 **15.0x**，17/17 PASS）
    - `--extended`（21 项保留专项回归）：**32.92 s**（21/21 PASS）
    - `--all`（48 项全量无头）：**~82.7 s**（48/48 PASS）

## 测试与报告整理（2026-11-25）

- 拆除 7 层历史兼容倒推链（`level07..10_compatibility.py`、`dove_2106_compatibility.py`、`feedback_compatibility.py`、`upgrades_compatibility.py` 及 11.1 MB `*_additions.json` / `dove_2106_delta.json`），改为由 `verify_dove_update.py` 直接校验 Dove 2.1.0.6 源提交与输入哈希，由 `level11_compatibility.json` 保护现状。
- 移除已失效的旧阶段交付门禁（`verify_level07..10_delivery.py`、`verify_feedback_delivery.py`）与无人消费的约 75 份历史阶段报告；`reports/` 下只跟踪当前门禁、资产清单与 Web 分包交付报告。
- 移除已被四塔升级测试覆盖的 `archer_upgrade_*`、一次性 `capture_feedback_combat.gd` 及被 `verify_level09.gd` 覆盖的 `verify_level10_shared.gd`；合并合并后的 2.1.0.6 战斗快照至 `content_combat_baseline.json`；修复 `verify_level06..10.gd` 与 `verify_content_unification.gd` 中硬编码旧关卡上限的过期断言。
- 保留 `TEST_REDUNDANCY_REVIEW.md`（2026-11-02）记录的历史整理原则，已删除过期的 `DOVE_2106_UPDATE.md` 与 `FEEDBACK_REPAIRS.md`（其中永久性游戏规则已并入 `BATTLE_BEHAVIOR.md`）。

## 测试入口整理（2026-11-02）

- 删除旧 `battle_ui_gallery.gd`：布局、禁用／悬停、技能和胜负页使用 `verify_battle_ui_alignment.gd`，教学与开发者入口使用 `battle_visual_smoke.gd`。旧图库独有的建造进度 0／12／25 帧和暂停音量断言并入 `battle_details_visual.gd`，保留原有驻军门动画时刻。援军详情场景先开波再施法，符合现行源准备阶段限制。
- 删除一次性的 `build_level05_replay.gd` 策略生成器，避免它改写既有胜利回放。保留回放文件及其播放器，完整回放仍按需运行。
- 删除过期的阶段流水账和无人消费的旧交付汇总。当前基准、操作命令、模块契约和当前发布证据分别以复刻指南、运行说明、专项文档及 `reports/current_dove_combat.json`、`reports/dove_2106_transition.json` 为准；旧过程记录可从 Git 历史查阅。
- 保留所有当前交付报告递归引用的源哈希证据、历史固定样本、源采样器、当前 Web 包，以及素材清单仍需核验的当前暂存目录。清理旧七关包、隔离 PCK 检查临时工程、一次性导出求值结果与日志。

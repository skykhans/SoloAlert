# SoloAlert P1 验收与数值/国家核对表

更新于 2026-12-17。本文档对应 [TASKS.md](../TASKS.md) 中 **P1（06～11）** 的全部验收材料，所有“实测值”均来自无头回归套件 `tests/verify_p1.gd` 的实际运行输出。

> **外部依据说明**：SoloAlert 当前配置均来自项目内 `scripts/core/game_data.gd`，尚未对接《红色警戒 2》原版 `rules.ini` 外部真值表；所有缺少外部对照依据的字段均明确标注为 `待核实（无外部原版依据）`，未凭印象施加倍率。

## 06　现有单位和建筑数值核对表

### 6.1 实测运行时差异与特殊项摘要

| ID | 字段 | 单位 | 项目值 | 依据及版本 | 实测值 | 差异 | 处理结果 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| harvester | harvest_rate | $/s | 140.0 | game_data.gd:845（外部待核实） | 普通矿 66.7 $/s（4.2s 采 280）；宝石 138.1 $/s（4.2s 采 580） | 代码实际按固定 0.42s 周期调用 harvest_cell()，未读取 harvest_rate 字段 | 保留 0.42s 既有节奏并修正浮点边界（>= 0.42 - 1e-6），字段标注未生效，待核实外部数值后统一处理 |
| apocalypse_tank | weapon.damage (dual_shell) | HP/次 | 148 | game_data.gd:1124 + battle_world.gd:1311（外部待核实） | 单轮双发各 0.55×148=81.4，合计 162.8（对 heavy ×1.05 = 170.94） | dual_shell 发射 2 枚各 55% 伤害弹丸，实际单轮基础伤害为配置值的 1.10× | 已纳入实测表与 07 回归断言；保留双管设定，外部原版数值待核实 |
| tanya | c4_building_damage | HP | 1400（c4 护甲倍率 10.0） | game_data.gd:703 + ARMOR_MULTIPLIERS.c4（外部待核实） | 对建筑单次 C4 实测扣血 14000.0；对步兵/载具 c4 倍率为 0 | 实际对建筑有效伤害 = 1400×10 = 14000（可一击摧毁现存任意建筑） | 已修复谭雅远距攻建筑停步开手枪的缺陷，改为近身安放 C4；数值待核实 |
| gi | deployed_weapon / 部署减伤 | HP / s / px / 倍率 | 28 / 0.30 / 195 / 承伤 ×0.65 | game_data.gd:640 + unit.gd:195（外部待核实） | 部署后武器切换为 28/0.30s/195px，40 炮弹对轻甲实测承伤由 22.0 降至 14.3 | 与未部署 18/0.42s/145px 一致，已修复射程内强火与攻建筑误撤收 | 已通过 07/10 实测验证；外部原版数值待核实 |
| prism_tower | 相邻光棱协同增伤 | 倍率 | 每座 +40%，上限 3 座（230px 内） | building.gd:180（外部待核实） | 单塔对重甲 152.25；3/4 座供电友邻塔均实测 334.95（2.20×） | 仅统计 230px 内已供电友方光棱塔，超过 3 座不再叠加 | 已验证上限、断电与超距排除；外部原版数值待核实 |
| wing (韩国) | display_name / 全属性 | 文本 / 数值 | 黑鹰战机（330 HP / 195 px/s / 55 伤） | game_data.gd:1231（外部待核实） | 韩国产出与读档均为“黑鹰战机”，数值与入侵者战机完全相同 | 当前仅区分名称，尚无血量/伤害/载弹等国家差异 | 在 11 中明确标注为“仅名称差异”，不凭印象加倍率 |
| harvester (苏军) | weapon (阵营覆盖) | HP / s / px | 复用 conscript 武器（14 / 0.44 / 138） | game_data.gd:1220（外部待核实） | 苏军武装采矿车地面回程并自动还击，盟军超时空采矿车无武器但可传送回程 | faction_item 按阵营覆盖武器与名称 | 已验证两方差异并修复精炼厂南格被堵时的传送死循环 |
| cutter (苏军) | weapon (阵营覆盖) | HP / s / px | 复用 flak_track 武器（38 / 0.65 / 215，可对空） | game_data.gd:1228（外部待核实） | 苏军海蝎 38/0.65s/215px 可对空；盟军驱逐舰 55/1.20s/210px 仅对地 | faction_item 按阵营覆盖武器与名称 | 已通过 06/07 运行时核对 |
| outpost / service / dock / airfield / ferry / cutter / wing | build_time | s | 3.6364 / 5.9091 / 6.8182 / 8.6364 / 8.2105 / 6.8421 / 9.4737 | game_data.gd（外部待核实） | 与配置值精确一致（非整数小数，疑为 cost/110 或 cost/95 派生） | 无运行时偏差；outpost 不可造但带有 3.6364s | 保留当前项目值并记录，待外部核实后统一规整 |

### 6.2 建筑全量数值核对表（27 种建筑 · 含阵营变体）

按 `ID / 变体` 覆盖价格、生产时间、生命、护甲、视野、供电、容量及防御武器（射程/攻击间隔/伤害）。

| ID | 名称 (阵营) | 字段 | 单位 | 项目值 | 依据及版本 | 实测值 | 差异 | 处理结果 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `wall` | 合金围墙（双阵营） | `cost` | $ | 60 | 待核实（无外部原版依据；`game_data.gd`） | 60 | 运行时一致；外部待核实 | 保留项目值 |
| `wall` | 合金围墙（双阵营） | `build_time` | s | 1 | 待核实（无外部原版依据；`game_data.gd`） | 1 | 运行时一致；外部待核实 | 保留项目值 |
| `wall` | 合金围墙（双阵营） | `hp` | HP | 700 | 待核实（无外部原版依据；`game_data.gd`） | 700 | 运行时一致；外部待核实 | 保留项目值 |
| `wall` | 合金围墙（双阵营） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `wall` | 合金围墙（双阵营） | `sight` | 格 | 6 | 待核实（无外部原版依据；`game_data.gd`） | 6 | 运行时一致；外部待核实 | 保留项目值 |
| `wall` | 合金围墙（双阵营） | `power` | 电力 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `wall` | 合金围墙（双阵营） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `outpost` | 民用建筑（双阵营） | `cost` | $ | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `outpost` | 民用建筑（双阵营） | `build_time` | s | 3.636 | 待核实（无外部原版依据；`game_data.gd`） | 3.636 | 运行时一致；外部待核实 | 保留项目值 |
| `outpost` | 民用建筑（双阵营） | `hp` | HP | 900 | 待核实（无外部原版依据；`game_data.gd`） | 900 | 运行时一致；外部待核实 | 保留项目值 |
| `outpost` | 民用建筑（双阵营） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `outpost` | 民用建筑（双阵营） | `sight` | 格 | 6 | 待核实（无外部原版依据；`game_data.gd`） | 6 | 运行时一致；外部待核实 | 保留项目值 |
| `outpost` | 民用建筑（双阵营） | `power` | 电力 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `outpost` | 民用建筑（双阵营） | `capacity` | 人数 | 4 | 待核实（无外部原版依据；`game_data.gd`） | 4 | 运行时一致；外部待核实 | 保留项目值 |
| `service` | 维修站（双阵营） | `cost` | $ | 650 | 待核实（无外部原版依据；`game_data.gd`） | 650 | 运行时一致；外部待核实 | 保留项目值 |
| `service` | 维修站（双阵营） | `build_time` | s | 5.909 | 待核实（无外部原版依据；`game_data.gd`） | 5.909 | 运行时一致；外部待核实 | 保留项目值 |
| `service` | 维修站（双阵营） | `hp` | HP | 850 | 待核实（无外部原版依据；`game_data.gd`） | 850 | 运行时一致；外部待核实 | 保留项目值 |
| `service` | 维修站（双阵营） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `service` | 维修站（双阵营） | `sight` | 格 | 6 | 待核实（无外部原版依据；`game_data.gd`） | 6 | 运行时一致；外部待核实 | 保留项目值 |
| `service` | 维修站（双阵营） | `power` | 电力 | -15 | 待核实（无外部原版依据；`game_data.gd`） | -15 | 运行时一致；外部待核实 | 保留项目值 |
| `service` | 维修站（双阵营） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `dock` | 盟军船厂（盟军） | `cost` | $ | 750 | 待核实（无外部原版依据；`game_data.gd`） | 750 | 运行时一致；外部待核实 | 保留项目值 |
| `dock` | 盟军船厂（盟军） | `build_time` | s | 6.818 | 待核实（无外部原版依据；`game_data.gd`） | 6.818 | 运行时一致；外部待核实 | 保留项目值 |
| `dock` | 盟军船厂（盟军） | `hp` | HP | 1100 | 待核实（无外部原版依据；`game_data.gd`） | 1100 | 运行时一致；外部待核实 | 保留项目值 |
| `dock` | 盟军船厂（盟军） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `dock` | 盟军船厂（盟军） | `sight` | 格 | 6 | 待核实（无外部原版依据；`game_data.gd`） | 6 | 运行时一致；外部待核实 | 保留项目值 |
| `dock` | 盟军船厂（盟军） | `power` | 电力 | -25 | 待核实（无外部原版依据；`game_data.gd`） | -25 | 运行时一致；外部待核实 | 保留项目值 |
| `dock` | 盟军船厂（盟军） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `dock` | 苏军船厂（苏军） | `cost` | $ | 750 | 待核实（无外部原版依据；`game_data.gd`） | 750 | 运行时一致；外部待核实 | 保留项目值 |
| `dock` | 苏军船厂（苏军） | `build_time` | s | 6.818 | 待核实（无外部原版依据；`game_data.gd`） | 6.818 | 运行时一致；外部待核实 | 保留项目值 |
| `dock` | 苏军船厂（苏军） | `hp` | HP | 1100 | 待核实（无外部原版依据；`game_data.gd`） | 1100 | 运行时一致；外部待核实 | 保留项目值 |
| `dock` | 苏军船厂（苏军） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `dock` | 苏军船厂（苏军） | `sight` | 格 | 6 | 待核实（无外部原版依据；`game_data.gd`） | 6 | 运行时一致；外部待核实 | 保留项目值 |
| `dock` | 苏军船厂（苏军） | `power` | 电力 | -25 | 待核实（无外部原版依据；`game_data.gd`） | -25 | 运行时一致；外部待核实 | 保留项目值 |
| `dock` | 苏军船厂（苏军） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `airfield` | 空指部（盟军） | `cost` | $ | 950 | 待核实（无外部原版依据；`game_data.gd`） | 950 | 运行时一致；外部待核实 | 保留项目值 |
| `airfield` | 空指部（盟军） | `build_time` | s | 8.636 | 待核实（无外部原版依据；`game_data.gd`） | 8.636 | 运行时一致；外部待核实 | 保留项目值 |
| `airfield` | 空指部（盟军） | `hp` | HP | 950 | 待核实（无外部原版依据；`game_data.gd`） | 950 | 运行时一致；外部待核实 | 保留项目值 |
| `airfield` | 空指部（盟军） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `airfield` | 空指部（盟军） | `sight` | 格 | 6 | 待核实（无外部原版依据；`game_data.gd`） | 6 | 运行时一致；外部待核实 | 保留项目值 |
| `airfield` | 空指部（盟军） | `power` | 电力 | -30 | 待核实（无外部原版依据；`game_data.gd`） | -30 | 运行时一致；外部待核实 | 保留项目值 |
| `airfield` | 空指部（盟军） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `oil` | 油井（双阵营） | `cost` | $ | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `oil` | 油井（双阵营） | `build_time` | s | 1 | 待核实（无外部原版依据；`game_data.gd`） | 1 | 运行时一致；外部待核实 | 保留项目值 |
| `oil` | 油井（双阵营） | `hp` | HP | 850 | 待核实（无外部原版依据；`game_data.gd`） | 850 | 运行时一致；外部待核实 | 保留项目值 |
| `oil` | 油井（双阵营） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `oil` | 油井（双阵营） | `sight` | 格 | 6 | 待核实（无外部原版依据；`game_data.gd`） | 6 | 运行时一致；外部待核实 | 保留项目值 |
| `oil` | 油井（双阵营） | `power` | 电力 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `oil` | 油井（双阵营） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `hospital` | 医院（双阵营） | `cost` | $ | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `hospital` | 医院（双阵营） | `build_time` | s | 1 | 待核实（无外部原版依据；`game_data.gd`） | 1 | 运行时一致；外部待核实 | 保留项目值 |
| `hospital` | 医院（双阵营） | `hp` | HP | 800 | 待核实（无外部原版依据；`game_data.gd`） | 800 | 运行时一致；外部待核实 | 保留项目值 |
| `hospital` | 医院（双阵营） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `hospital` | 医院（双阵营） | `sight` | 格 | 6 | 待核实（无外部原版依据；`game_data.gd`） | 6 | 运行时一致；外部待核实 | 保留项目值 |
| `hospital` | 医院（双阵营） | `power` | 电力 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `hospital` | 医院（双阵营） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `depot` | 维修中心（双阵营） | `cost` | $ | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `depot` | 维修中心（双阵营） | `build_time` | s | 1 | 待核实（无外部原版依据；`game_data.gd`） | 1 | 运行时一致；外部待核实 | 保留项目值 |
| `depot` | 维修中心（双阵营） | `hp` | HP | 800 | 待核实（无外部原版依据；`game_data.gd`） | 800 | 运行时一致；外部待核实 | 保留项目值 |
| `depot` | 维修中心（双阵营） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `depot` | 维修中心（双阵营） | `sight` | 格 | 6 | 待核实（无外部原版依据；`game_data.gd`） | 6 | 运行时一致；外部待核实 | 保留项目值 |
| `depot` | 维修中心（双阵营） | `power` | 电力 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `depot` | 维修中心（双阵营） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `con_yard` | 建造厂（双阵营） | `cost` | $ | 2000 | 待核实（无外部原版依据；`game_data.gd`） | 2000 | 运行时一致；外部待核实 | 保留项目值 |
| `con_yard` | 建造厂（双阵营） | `build_time` | s | 12 | 待核实（无外部原版依据；`game_data.gd`） | 12 | 运行时一致；外部待核实 | 保留项目值 |
| `con_yard` | 建造厂（双阵营） | `hp` | HP | 2600 | 待核实（无外部原版依据；`game_data.gd`） | 2600 | 运行时一致；外部待核实 | 保留项目值 |
| `con_yard` | 建造厂（双阵营） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `con_yard` | 建造厂（双阵营） | `sight` | 格 | 9 | 待核实（无外部原版依据；`game_data.gd`） | 9 | 运行时一致；外部待核实 | 保留项目值 |
| `con_yard` | 建造厂（双阵营） | `power` | 电力 | 30 | 待核实（无外部原版依据；`game_data.gd`） | 30 | 运行时一致；外部待核实 | 保留项目值 |
| `con_yard` | 建造厂（双阵营） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `power_plant` | 发电厂（盟军） | `cost` | $ | 300 | 待核实（无外部原版依据；`game_data.gd`） | 300 | 运行时一致；外部待核实 | 保留项目值 |
| `power_plant` | 发电厂（盟军） | `build_time` | s | 4.5 | 待核实（无外部原版依据；`game_data.gd`） | 4.5 | 运行时一致；外部待核实 | 保留项目值 |
| `power_plant` | 发电厂（盟军） | `hp` | HP | 750 | 待核实（无外部原版依据；`game_data.gd`） | 750 | 运行时一致；外部待核实 | 保留项目值 |
| `power_plant` | 发电厂（盟军） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `power_plant` | 发电厂（盟军） | `sight` | 格 | 6 | 待核实（无外部原版依据；`game_data.gd`） | 6 | 运行时一致；外部待核实 | 保留项目值 |
| `power_plant` | 发电厂（盟军） | `power` | 电力 | 110 | 待核实（无外部原版依据；`game_data.gd`） | 110 | 运行时一致；外部待核实 | 保留项目值 |
| `power_plant` | 发电厂（盟军） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `power_plant` | 磁能反应炉（苏军） | `cost` | $ | 300 | 待核实（无外部原版依据；`game_data.gd`） | 300 | 运行时一致；外部待核实 | 保留项目值 |
| `power_plant` | 磁能反应炉（苏军） | `build_time` | s | 4.5 | 待核实（无外部原版依据；`game_data.gd`） | 4.5 | 运行时一致；外部待核实 | 保留项目值 |
| `power_plant` | 磁能反应炉（苏军） | `hp` | HP | 750 | 待核实（无外部原版依据；`game_data.gd`） | 750 | 运行时一致；外部待核实 | 保留项目值 |
| `power_plant` | 磁能反应炉（苏军） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `power_plant` | 磁能反应炉（苏军） | `sight` | 格 | 6 | 待核实（无外部原版依据；`game_data.gd`） | 6 | 运行时一致；外部待核实 | 保留项目值 |
| `power_plant` | 磁能反应炉（苏军） | `power` | 电力 | 110 | 待核实（无外部原版依据；`game_data.gd`） | 110 | 运行时一致；外部待核实 | 保留项目值 |
| `power_plant` | 磁能反应炉（苏军） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `nuclear_reactor` | 核电站（苏军） | `cost` | $ | 850 | 待核实（无外部原版依据；`game_data.gd`） | 850 | 运行时一致；外部待核实 | 保留项目值 |
| `nuclear_reactor` | 核电站（苏军） | `build_time` | s | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `nuclear_reactor` | 核电站（苏军） | `hp` | HP | 1100 | 待核实（无外部原版依据；`game_data.gd`） | 1100 | 运行时一致；外部待核实 | 保留项目值 |
| `nuclear_reactor` | 核电站（苏军） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `nuclear_reactor` | 核电站（苏军） | `sight` | 格 | 6 | 待核实（无外部原版依据；`game_data.gd`） | 6 | 运行时一致；外部待核实 | 保留项目值 |
| `nuclear_reactor` | 核电站（苏军） | `power` | 电力 | 260 | 待核实（无外部原版依据；`game_data.gd`） | 260 | 运行时一致；外部待核实 | 保留项目值 |
| `nuclear_reactor` | 核电站（苏军） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `refinery` | 矿石精炼厂（双阵营） | `cost` | $ | 1200 | 待核实（无外部原版依据；`game_data.gd`） | 1200 | 运行时一致；外部待核实 | 保留项目值 |
| `refinery` | 矿石精炼厂（双阵营） | `build_time` | s | 8.5 | 待核实（无外部原版依据；`game_data.gd`） | 8.5 | 运行时一致；外部待核实 | 保留项目值 |
| `refinery` | 矿石精炼厂（双阵营） | `hp` | HP | 1350 | 待核实（无外部原版依据；`game_data.gd`） | 1350 | 运行时一致；外部待核实 | 保留项目值 |
| `refinery` | 矿石精炼厂（双阵营） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `refinery` | 矿石精炼厂（双阵营） | `sight` | 格 | 7 | 待核实（无外部原版依据；`game_data.gd`） | 7 | 运行时一致；外部待核实 | 保留项目值 |
| `refinery` | 矿石精炼厂（双阵营） | `power` | 电力 | -35 | 待核实（无外部原版依据；`game_data.gd`） | -35 | 运行时一致；外部待核实 | 保留项目值 |
| `refinery` | 矿石精炼厂（双阵营） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `barracks` | 兵营（双阵营） | `cost` | $ | 500 | 待核实（无外部原版依据；`game_data.gd`） | 500 | 运行时一致；外部待核实 | 保留项目值 |
| `barracks` | 兵营（双阵营） | `build_time` | s | 5.5 | 待核实（无外部原版依据；`game_data.gd`） | 5.5 | 运行时一致；外部待核实 | 保留项目值 |
| `barracks` | 兵营（双阵营） | `hp` | HP | 900 | 待核实（无外部原版依据；`game_data.gd`） | 900 | 运行时一致；外部待核实 | 保留项目值 |
| `barracks` | 兵营（双阵营） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `barracks` | 兵营（双阵营） | `sight` | 格 | 7 | 待核实（无外部原版依据；`game_data.gd`） | 7 | 运行时一致；外部待核实 | 保留项目值 |
| `barracks` | 兵营（双阵营） | `power` | 电力 | -20 | 待核实（无外部原版依据；`game_data.gd`） | -20 | 运行时一致；外部待核实 | 保留项目值 |
| `barracks` | 兵营（双阵营） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `war_factory` | 战车工厂（双阵营） | `cost` | $ | 1400 | 待核实（无外部原版依据；`game_data.gd`） | 1400 | 运行时一致；外部待核实 | 保留项目值 |
| `war_factory` | 战车工厂（双阵营） | `build_time` | s | 9.5 | 待核实（无外部原版依据；`game_data.gd`） | 9.5 | 运行时一致；外部待核实 | 保留项目值 |
| `war_factory` | 战车工厂（双阵营） | `hp` | HP | 1600 | 待核实（无外部原版依据；`game_data.gd`） | 1600 | 运行时一致；外部待核实 | 保留项目值 |
| `war_factory` | 战车工厂（双阵营） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `war_factory` | 战车工厂（双阵营） | `sight` | 格 | 7 | 待核实（无外部原版依据；`game_data.gd`） | 7 | 运行时一致；外部待核实 | 保留项目值 |
| `war_factory` | 战车工厂（双阵营） | `power` | 电力 | -35 | 待核实（无外部原版依据；`game_data.gd`） | -35 | 运行时一致；外部待核实 | 保留项目值 |
| `war_factory` | 战车工厂（双阵营） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `radar` | 雷达站（双阵营） | `cost` | $ | 800 | 待核实（无外部原版依据；`game_data.gd`） | 800 | 运行时一致；外部待核实 | 保留项目值 |
| `radar` | 雷达站（双阵营） | `build_time` | s | 7 | 待核实（无外部原版依据；`game_data.gd`） | 7 | 运行时一致；外部待核实 | 保留项目值 |
| `radar` | 雷达站（双阵营） | `hp` | HP | 950 | 待核实（无外部原版依据；`game_data.gd`） | 950 | 运行时一致；外部待核实 | 保留项目值 |
| `radar` | 雷达站（双阵营） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `radar` | 雷达站（双阵营） | `sight` | 格 | 12 | 待核实（无外部原版依据；`game_data.gd`） | 12 | 运行时一致；外部待核实 | 保留项目值 |
| `radar` | 雷达站（双阵营） | `power` | 电力 | -45 | 待核实（无外部原版依据；`game_data.gd`） | -45 | 运行时一致；外部待核实 | 保留项目值 |
| `radar` | 雷达站（双阵营） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `tech_center` | 作战实验室（双阵营） | `cost` | $ | 1600 | 待核实（无外部原版依据；`game_data.gd`） | 1600 | 运行时一致；外部待核实 | 保留项目值 |
| `tech_center` | 作战实验室（双阵营） | `build_time` | s | 11 | 待核实（无外部原版依据；`game_data.gd`） | 11 | 运行时一致；外部待核实 | 保留项目值 |
| `tech_center` | 作战实验室（双阵营） | `hp` | HP | 1400 | 待核实（无外部原版依据；`game_data.gd`） | 1400 | 运行时一致；外部待核实 | 保留项目值 |
| `tech_center` | 作战实验室（双阵营） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `tech_center` | 作战实验室（双阵营） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `tech_center` | 作战实验室（双阵营） | `power` | 电力 | -65 | 待核实（无外部原版依据；`game_data.gd`） | -65 | 运行时一致；外部待核实 | 保留项目值 |
| `tech_center` | 作战实验室（双阵营） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `spy_satellite` | 间谍卫星（盟军） | `cost` | $ | 950 | 待核实（无外部原版依据；`game_data.gd`） | 950 | 运行时一致；外部待核实 | 保留项目值 |
| `spy_satellite` | 间谍卫星（盟军） | `build_time` | s | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `spy_satellite` | 间谍卫星（盟军） | `hp` | HP | 900 | 待核实（无外部原版依据；`game_data.gd`） | 900 | 运行时一致；外部待核实 | 保留项目值 |
| `spy_satellite` | 间谍卫星（盟军） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `spy_satellite` | 间谍卫星（盟军） | `sight` | 格 | 14 | 待核实（无外部原版依据；`game_data.gd`） | 14 | 运行时一致；外部待核实 | 保留项目值 |
| `spy_satellite` | 间谍卫星（盟军） | `power` | 电力 | -45 | 待核实（无外部原版依据；`game_data.gd`） | -45 | 运行时一致；外部待核实 | 保留项目值 |
| `spy_satellite` | 间谍卫星（盟军） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `pillbox` | 机枪碉堡（盟军） | `cost` | $ | 400 | 待核实（无外部原版依据；`game_data.gd`） | 400 | 运行时一致；外部待核实 | 保留项目值 |
| `pillbox` | 机枪碉堡（盟军） | `build_time` | s | 4 | 待核实（无外部原版依据；`game_data.gd`） | 4 | 运行时一致；外部待核实 | 保留项目值 |
| `pillbox` | 机枪碉堡（盟军） | `hp` | HP | 650 | 待核实（无外部原版依据；`game_data.gd`） | 650 | 运行时一致；外部待核实 | 保留项目值 |
| `pillbox` | 机枪碉堡（盟军） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `pillbox` | 机枪碉堡（盟军） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `pillbox` | 机枪碉堡（盟军） | `power` | 电力 | -15 | 待核实（无外部原版依据；`game_data.gd`） | -15 | 运行时一致；外部待核实 | 保留项目值 |
| `pillbox` | 机枪碉堡（盟军） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `pillbox` | 机枪碉堡（盟军） | `weapon.range` | px | 225 | 待核实（无外部原版依据；`game_data.gd`） | 225 | 运行时一致；外部待核实 | 保留项目值 |
| `pillbox` | 机枪碉堡（盟军） | `weapon.cooldown` | s | 0.30 | 待核实（无外部原版依据；`game_data.gd`） | 0.30 | 运行时一致；外部待核实 | 保留项目值 |
| `pillbox` | 机枪碉堡（盟军） | `weapon.damage` | HP | 28 | 待核实（无外部原版依据；`game_data.gd`） | 28 | 运行时一致；外部待核实 | 保留项目值 |
| `sentry_gun` | 哨戒炮（苏军） | `cost` | $ | 420 | 待核实（无外部原版依据；`game_data.gd`） | 420 | 运行时一致；外部待核实 | 保留项目值 |
| `sentry_gun` | 哨戒炮（苏军） | `build_time` | s | 4 | 待核实（无外部原版依据；`game_data.gd`） | 4 | 运行时一致；外部待核实 | 保留项目值 |
| `sentry_gun` | 哨戒炮（苏军） | `hp` | HP | 720 | 待核实（无外部原版依据；`game_data.gd`） | 720 | 运行时一致；外部待核实 | 保留项目值 |
| `sentry_gun` | 哨戒炮（苏军） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `sentry_gun` | 哨戒炮（苏军） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `sentry_gun` | 哨戒炮（苏军） | `power` | 电力 | -15 | 待核实（无外部原版依据；`game_data.gd`） | -15 | 运行时一致；外部待核实 | 保留项目值 |
| `sentry_gun` | 哨戒炮（苏军） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `sentry_gun` | 哨戒炮（苏军） | `weapon.range` | px | 225 | 待核实（无外部原版依据；`game_data.gd`） | 225 | 运行时一致；外部待核实 | 保留项目值 |
| `sentry_gun` | 哨戒炮（苏军） | `weapon.cooldown` | s | 0.34 | 待核实（无外部原版依据；`game_data.gd`） | 0.34 | 运行时一致；外部待核实 | 保留项目值 |
| `sentry_gun` | 哨戒炮（苏军） | `weapon.damage` | HP | 32 | 待核实（无外部原版依据；`game_data.gd`） | 32 | 运行时一致；外部待核实 | 保留项目值 |
| `patriot` | 爱国者导弹（盟军） | `cost` | $ | 650 | 待核实（无外部原版依据；`game_data.gd`） | 650 | 运行时一致；外部待核实 | 保留项目值 |
| `patriot` | 爱国者导弹（盟军） | `build_time` | s | 5 | 待核实（无外部原版依据；`game_data.gd`） | 5 | 运行时一致；外部待核实 | 保留项目值 |
| `patriot` | 爱国者导弹（盟军） | `hp` | HP | 700 | 待核实（无外部原版依据；`game_data.gd`） | 700 | 运行时一致；外部待核实 | 保留项目值 |
| `patriot` | 爱国者导弹（盟军） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `patriot` | 爱国者导弹（盟军） | `sight` | 格 | 10 | 待核实（无外部原版依据；`game_data.gd`） | 10 | 运行时一致；外部待核实 | 保留项目值 |
| `patriot` | 爱国者导弹（盟军） | `power` | 电力 | -25 | 待核实（无外部原版依据；`game_data.gd`） | -25 | 运行时一致；外部待核实 | 保留项目值 |
| `patriot` | 爱国者导弹（盟军） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `patriot` | 爱国者导弹（盟军） | `weapon.range` | px | 330 | 待核实（无外部原版依据；`game_data.gd`） | 330 | 运行时一致；外部待核实 | 保留项目值 |
| `patriot` | 爱国者导弹（盟军） | `weapon.cooldown` | s | 1.05 | 待核实（无外部原版依据；`game_data.gd`） | 1.05 | 运行时一致；外部待核实 | 保留项目值 |
| `patriot` | 爱国者导弹（盟军） | `weapon.damage` | HP | 95 | 待核实（无外部原版依据；`game_data.gd`） | 95 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_cannon` | 防空炮（苏军） | `cost` | $ | 600 | 待核实（无外部原版依据；`game_data.gd`） | 600 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_cannon` | 防空炮（苏军） | `build_time` | s | 4.8 | 待核实（无外部原版依据；`game_data.gd`） | 4.8 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_cannon` | 防空炮（苏军） | `hp` | HP | 780 | 待核实（无外部原版依据；`game_data.gd`） | 780 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_cannon` | 防空炮（苏军） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `flak_cannon` | 防空炮（苏军） | `sight` | 格 | 10 | 待核实（无外部原版依据；`game_data.gd`） | 10 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_cannon` | 防空炮（苏军） | `power` | 电力 | -25 | 待核实（无外部原版依据；`game_data.gd`） | -25 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_cannon` | 防空炮（苏军） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_cannon` | 防空炮（苏军） | `weapon.range` | px | 300 | 待核实（无外部原版依据；`game_data.gd`） | 300 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_cannon` | 防空炮（苏军） | `weapon.cooldown` | s | 0.72 | 待核实（无外部原版依据；`game_data.gd`） | 0.72 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_cannon` | 防空炮（苏军） | `weapon.damage` | HP | 75 | 待核实（无外部原版依据；`game_data.gd`） | 75 | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tower` | 光棱塔（盟军） | `cost` | $ | 1100 | 待核实（无外部原版依据；`game_data.gd`） | 1100 | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tower` | 光棱塔（盟军） | `build_time` | s | 7.5 | 待核实（无外部原版依据；`game_data.gd`） | 7.5 | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tower` | 光棱塔（盟军） | `hp` | HP | 850 | 待核实（无外部原版依据；`game_data.gd`） | 850 | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tower` | 光棱塔（盟军） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tower` | 光棱塔（盟军） | `sight` | 格 | 10 | 待核实（无外部原版依据；`game_data.gd`） | 10 | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tower` | 光棱塔（盟军） | `power` | 电力 | -55 | 待核实（无外部原版依据；`game_data.gd`） | -55 | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tower` | 光棱塔（盟军） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tower` | 光棱塔（盟军） | `weapon.range` | px | 310 | 待核实（无外部原版依据；`game_data.gd`） | 310 | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tower` | 光棱塔（盟军） | `weapon.cooldown` | s | 2.00 | 待核实（无外部原版依据；`game_data.gd`） | 2.00 | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tower` | 光棱塔（盟军） | `weapon.damage` | HP | 145 | 待核实（无外部原版依据；`game_data.gd`） | 145 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_coil` | 磁暴线圈（苏军） | `cost` | $ | 1100 | 待核实（无外部原版依据；`game_data.gd`） | 1100 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_coil` | 磁暴线圈（苏军） | `build_time` | s | 7.5 | 待核实（无外部原版依据；`game_data.gd`） | 7.5 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_coil` | 磁暴线圈（苏军） | `hp` | HP | 950 | 待核实（无外部原版依据；`game_data.gd`） | 950 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_coil` | 磁暴线圈（苏军） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_coil` | 磁暴线圈（苏军） | `sight` | 格 | 10 | 待核实（无外部原版依据；`game_data.gd`） | 10 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_coil` | 磁暴线圈（苏军） | `power` | 电力 | -55 | 待核实（无外部原版依据；`game_data.gd`） | -55 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_coil` | 磁暴线圈（苏军） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_coil` | 磁暴线圈（苏军） | `weapon.range` | px | 285 | 待核实（无外部原版依据；`game_data.gd`） | 285 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_coil` | 磁暴线圈（苏军） | `weapon.cooldown` | s | 2.10 | 待核实（无外部原版依据；`game_data.gd`） | 2.10 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_coil` | 磁暴线圈（苏军） | `weapon.damage` | HP | 175 | 待核实（无外部原版依据；`game_data.gd`） | 175 | 运行时一致；外部待核实 | 保留项目值 |
| `weather_controller` | 闪电风暴（盟军） | `cost` | $ | 2200 | 待核实（无外部原版依据；`game_data.gd`） | 2200 | 运行时一致；外部待核实 | 保留项目值 |
| `weather_controller` | 闪电风暴（盟军） | `build_time` | s | 13 | 待核实（无外部原版依据；`game_data.gd`） | 13 | 运行时一致；外部待核实 | 保留项目值 |
| `weather_controller` | 闪电风暴（盟军） | `hp` | HP | 1400 | 待核实（无外部原版依据；`game_data.gd`） | 1400 | 运行时一致；外部待核实 | 保留项目值 |
| `weather_controller` | 闪电风暴（盟军） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `weather_controller` | 闪电风暴（盟军） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `weather_controller` | 闪电风暴（盟军） | `power` | 电力 | -100 | 待核实（无外部原版依据；`game_data.gd`） | -100 | 运行时一致；外部待核实 | 保留项目值 |
| `weather_controller` | 闪电风暴（盟军） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `nuclear_silo` | 核弹发射井（苏军） | `cost` | $ | 2200 | 待核实（无外部原版依据；`game_data.gd`） | 2200 | 运行时一致；外部待核实 | 保留项目值 |
| `nuclear_silo` | 核弹发射井（苏军） | `build_time` | s | 13 | 待核实（无外部原版依据；`game_data.gd`） | 13 | 运行时一致；外部待核实 | 保留项目值 |
| `nuclear_silo` | 核弹发射井（苏军） | `hp` | HP | 1500 | 待核实（无外部原版依据；`game_data.gd`） | 1500 | 运行时一致；外部待核实 | 保留项目值 |
| `nuclear_silo` | 核弹发射井（苏军） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `nuclear_silo` | 核弹发射井（苏军） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `nuclear_silo` | 核弹发射井（苏军） | `power` | 电力 | -100 | 待核实（无外部原版依据；`game_data.gd`） | -100 | 运行时一致；外部待核实 | 保留项目值 |
| `nuclear_silo` | 核弹发射井（苏军） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `chronosphere` | 超时空传送（盟军） | `cost` | $ | 1800 | 待核实（无外部原版依据；`game_data.gd`） | 1800 | 运行时一致；外部待核实 | 保留项目值 |
| `chronosphere` | 超时空传送（盟军） | `build_time` | s | 11 | 待核实（无外部原版依据；`game_data.gd`） | 11 | 运行时一致；外部待核实 | 保留项目值 |
| `chronosphere` | 超时空传送（盟军） | `hp` | HP | 1250 | 待核实（无外部原版依据；`game_data.gd`） | 1250 | 运行时一致；外部待核实 | 保留项目值 |
| `chronosphere` | 超时空传送（盟军） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `chronosphere` | 超时空传送（盟军） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `chronosphere` | 超时空传送（盟军） | `power` | 电力 | -85 | 待核实（无外部原版依据；`game_data.gd`） | -85 | 运行时一致；外部待核实 | 保留项目值 |
| `chronosphere` | 超时空传送（盟军） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `iron_curtain` | 铁幕装置（苏军） | `cost` | $ | 1800 | 待核实（无外部原版依据；`game_data.gd`） | 1800 | 运行时一致；外部待核实 | 保留项目值 |
| `iron_curtain` | 铁幕装置（苏军） | `build_time` | s | 11 | 待核实（无外部原版依据；`game_data.gd`） | 11 | 运行时一致；外部待核实 | 保留项目值 |
| `iron_curtain` | 铁幕装置（苏军） | `hp` | HP | 1350 | 待核实（无外部原版依据；`game_data.gd`） | 1350 | 运行时一致；外部待核实 | 保留项目值 |
| `iron_curtain` | 铁幕装置（苏军） | `armor` | 类别 | building | 待核实（无外部原版依据；`game_data.gd`） | building | 运行时一致；外部待核实 | 保留项目值 |
| `iron_curtain` | 铁幕装置（苏军） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `iron_curtain` | 铁幕装置（苏军） | `power` | 电力 | -85 | 待核实（无外部原版依据；`game_data.gd`） | -85 | 运行时一致；外部待核实 | 保留项目值 |
| `iron_curtain` | 铁幕装置（苏军） | `capacity` | 人数 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |

### 6.3 单位全量数值核对表（24 种单位 · 含阵营与国家变体）

按 `ID / 变体` 覆盖价格、生产时间、生命、护甲、速度、视野、容量（或载矿上限）、射程、最小射程、攻击间隔与伤害。

| ID | 名称 (阵营/国家) | 字段 | 单位 | 项目值 | 依据及版本 | 实测值 | 差异 | 处理结果 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `ferry` | 盟军两栖运输艇（盟军） | `cost` | $ | 780 | 待核实（无外部原版依据；`game_data.gd`） | 780 | 运行时一致；外部待核实 | 保留项目值 |
| `ferry` | 盟军两栖运输艇（盟军） | `build_time` | s | 8.21 | 待核实（无外部原版依据；`game_data.gd`） | 8.21 | 运行时一致；外部待核实 | 保留项目值 |
| `ferry` | 盟军两栖运输艇（盟军） | `hp` | HP | 650 | 待核实（无外部原版依据；`game_data.gd`） | 650 | 运行时一致；外部待核实 | 保留项目值 |
| `ferry` | 盟军两栖运输艇（盟军） | `armor` | 类别 | medium | 待核实（无外部原版依据；`game_data.gd`） | medium | 运行时一致；外部待核实 | 保留项目值 |
| `ferry` | 盟军两栖运输艇（盟军） | `speed` | px/s | 92 | 待核实（无外部原版依据；`game_data.gd`） | 92 | 运行时一致；外部待核实 | 保留项目值 |
| `ferry` | 盟军两栖运输艇（盟军） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `ferry` | 盟军两栖运输艇（盟军） | `capacity` | 格 | 4 | 待核实（无外部原版依据；`game_data.gd`） | 4 | 运行时一致；外部待核实 | 保留项目值 |
| `ferry` | 苏军两栖运输艇（苏军） | `cost` | $ | 780 | 待核实（无外部原版依据；`game_data.gd`） | 780 | 运行时一致；外部待核实 | 保留项目值 |
| `ferry` | 苏军两栖运输艇（苏军） | `build_time` | s | 8.21 | 待核实（无外部原版依据；`game_data.gd`） | 8.21 | 运行时一致；外部待核实 | 保留项目值 |
| `ferry` | 苏军两栖运输艇（苏军） | `hp` | HP | 650 | 待核实（无外部原版依据；`game_data.gd`） | 650 | 运行时一致；外部待核实 | 保留项目值 |
| `ferry` | 苏军两栖运输艇（苏军） | `armor` | 类别 | medium | 待核实（无外部原版依据；`game_data.gd`） | medium | 运行时一致；外部待核实 | 保留项目值 |
| `ferry` | 苏军两栖运输艇（苏军） | `speed` | px/s | 92 | 待核实（无外部原版依据；`game_data.gd`） | 92 | 运行时一致；外部待核实 | 保留项目值 |
| `ferry` | 苏军两栖运输艇（苏军） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `ferry` | 苏军两栖运输艇（苏军） | `capacity` | 格 | 4 | 待核实（无外部原版依据；`game_data.gd`） | 4 | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 驱逐舰（盟军） | `cost` | $ | 650 | 待核实（无外部原版依据；`game_data.gd`） | 650 | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 驱逐舰（盟军） | `build_time` | s | 6.842 | 待核实（无外部原版依据；`game_data.gd`） | 6.842 | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 驱逐舰（盟军） | `hp` | HP | 600 | 待核实（无外部原版依据；`game_data.gd`） | 600 | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 驱逐舰（盟军） | `armor` | 类别 | medium | 待核实（无外部原版依据；`game_data.gd`） | medium | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 驱逐舰（盟军） | `speed` | px/s | 105 | 待核实（无外部原版依据；`game_data.gd`） | 105 | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 驱逐舰（盟军） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 驱逐舰（盟军） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 驱逐舰（盟军） | `weapon.range` | px | 210 | 待核实（无外部原版依据；`game_data.gd`） | 210 | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 驱逐舰（盟军） | `weapon.cooldown` | s | 1.20 | 待核实（无外部原版依据；`game_data.gd`） | 1.20 | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 驱逐舰（盟军） | `weapon.damage` | HP | 55 | 待核实（无外部原版依据；`game_data.gd`） | 55 | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 海蝎（苏军） | `cost` | $ | 650 | 待核实（无外部原版依据；`game_data.gd`） | 650 | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 海蝎（苏军） | `build_time` | s | 6.842 | 待核实（无外部原版依据；`game_data.gd`） | 6.842 | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 海蝎（苏军） | `hp` | HP | 600 | 待核实（无外部原版依据；`game_data.gd`） | 600 | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 海蝎（苏军） | `armor` | 类别 | medium | 待核实（无外部原版依据；`game_data.gd`） | medium | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 海蝎（苏军） | `speed` | px/s | 105 | 待核实（无外部原版依据；`game_data.gd`） | 105 | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 海蝎（苏军） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 海蝎（苏军） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 海蝎（苏军） | `weapon.range` | px | 215 | 待核实（无外部原版依据；`game_data.gd`） | 215 | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 海蝎（苏军） | `weapon.cooldown` | s | 0.65 | 待核实（无外部原版依据；`game_data.gd`） | 0.65 | 运行时一致；外部待核实 | 保留项目值 |
| `cutter` | 海蝎（苏军） | `weapon.damage` | HP | 38 | 待核实（无外部原版依据；`game_data.gd`） | 38 | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 入侵者战机（盟军/美国） | `cost` | $ | 900 | 待核实（无外部原版依据；`game_data.gd`） | 900 | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 入侵者战机（盟军/美国） | `build_time` | s | 9.474 | 待核实（无外部原版依据；`game_data.gd`） | 9.474 | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 入侵者战机（盟军/美国） | `hp` | HP | 330 | 待核实（无外部原版依据；`game_data.gd`） | 330 | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 入侵者战机（盟军/美国） | `armor` | 类别 | medium | 待核实（无外部原版依据；`game_data.gd`） | medium | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 入侵者战机（盟军/美国） | `speed` | px/s | 195 | 待核实（无外部原版依据；`game_data.gd`） | 195 | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 入侵者战机（盟军/美国） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 入侵者战机（盟军/美国） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 入侵者战机（盟军/美国） | `weapon.range` | px | 210 | 待核实（无外部原版依据；`game_data.gd`） | 210 | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 入侵者战机（盟军/美国） | `weapon.cooldown` | s | 1.20 | 待核实（无外部原版依据；`game_data.gd`） | 1.20 | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 入侵者战机（盟军/美国） | `weapon.damage` | HP | 55 | 待核实（无外部原版依据；`game_data.gd`） | 55 | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 黑鹰战机（盟军/韩国） | `cost` | $ | 900 | 待核实（无外部原版依据；`game_data.gd`） | 900 | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 黑鹰战机（盟军/韩国） | `build_time` | s | 9.474 | 待核实（无外部原版依据；`game_data.gd`） | 9.474 | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 黑鹰战机（盟军/韩国） | `hp` | HP | 330 | 待核实（无外部原版依据；`game_data.gd`） | 330 | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 黑鹰战机（盟军/韩国） | `armor` | 类别 | medium | 待核实（无外部原版依据；`game_data.gd`） | medium | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 黑鹰战机（盟军/韩国） | `speed` | px/s | 195 | 待核实（无外部原版依据；`game_data.gd`） | 195 | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 黑鹰战机（盟军/韩国） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 黑鹰战机（盟军/韩国） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 黑鹰战机（盟军/韩国） | `weapon.range` | px | 210 | 待核实（无外部原版依据；`game_data.gd`） | 210 | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 黑鹰战机（盟军/韩国） | `weapon.cooldown` | s | 1.20 | 待核实（无外部原版依据；`game_data.gd`） | 1.20 | 运行时一致；外部待核实 | 保留项目值 |
| `wing` | 黑鹰战机（盟军/韩国） | `weapon.damage` | HP | 55 | 待核实（无外部原版依据；`game_data.gd`） | 55 | 运行时一致；外部待核实 | 保留项目值 |
| `gi` | 美国大兵（盟军） | `cost` | $ | 150 | 待核实（无外部原版依据；`game_data.gd`） | 150 | 运行时一致；外部待核实 | 保留项目值 |
| `gi` | 美国大兵（盟军） | `build_time` | s | 2.8 | 待核实（无外部原版依据；`game_data.gd`） | 2.8 | 运行时一致；外部待核实 | 保留项目值 |
| `gi` | 美国大兵（盟军） | `hp` | HP | 145 | 待核实（无外部原版依据；`game_data.gd`） | 145 | 运行时一致；外部待核实 | 保留项目值 |
| `gi` | 美国大兵（盟军） | `armor` | 类别 | light | 待核实（无外部原版依据；`game_data.gd`） | light | 运行时一致；外部待核实 | 保留项目值 |
| `gi` | 美国大兵（盟军） | `speed` | px/s | 68 | 待核实（无外部原版依据；`game_data.gd`） | 68 | 运行时一致；外部待核实 | 保留项目值 |
| `gi` | 美国大兵（盟军） | `sight` | 格 | 6 | 待核实（无外部原版依据；`game_data.gd`） | 6 | 运行时一致；外部待核实 | 保留项目值 |
| `gi` | 美国大兵（盟军） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `gi` | 美国大兵（盟军） | `weapon.range` | px | 145 | 待核实（无外部原版依据；`game_data.gd`） | 145 | 运行时一致；外部待核实 | 保留项目值 |
| `gi` | 美国大兵（盟军） | `weapon.cooldown` | s | 0.42 | 待核实（无外部原版依据；`game_data.gd`） | 0.42 | 运行时一致；外部待核实 | 保留项目值 |
| `gi` | 美国大兵（盟军） | `weapon.damage` | HP | 18 | 待核实（无外部原版依据；`game_data.gd`） | 18 | 运行时一致；外部待核实 | 保留项目值 |
| `sky_trooper` | 火箭飞行兵（盟军） | `cost` | $ | 550 | 待核实（无外部原版依据；`game_data.gd`） | 550 | 运行时一致；外部待核实 | 保留项目值 |
| `sky_trooper` | 火箭飞行兵（盟军） | `build_time` | s | 5.2 | 待核实（无外部原版依据；`game_data.gd`） | 5.2 | 运行时一致；外部待核实 | 保留项目值 |
| `sky_trooper` | 火箭飞行兵（盟军） | `hp` | HP | 185 | 待核实（无外部原版依据；`game_data.gd`） | 185 | 运行时一致；外部待核实 | 保留项目值 |
| `sky_trooper` | 火箭飞行兵（盟军） | `armor` | 类别 | medium | 待核实（无外部原版依据；`game_data.gd`） | medium | 运行时一致；外部待核实 | 保留项目值 |
| `sky_trooper` | 火箭飞行兵（盟军） | `speed` | px/s | 118 | 待核实（无外部原版依据；`game_data.gd`） | 118 | 运行时一致；外部待核实 | 保留项目值 |
| `sky_trooper` | 火箭飞行兵（盟军） | `sight` | 格 | 9 | 待核实（无外部原版依据；`game_data.gd`） | 9 | 运行时一致；外部待核实 | 保留项目值 |
| `sky_trooper` | 火箭飞行兵（盟军） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `sky_trooper` | 火箭飞行兵（盟军） | `weapon.range` | px | 185 | 待核实（无外部原版依据；`game_data.gd`） | 185 | 运行时一致；外部待核实 | 保留项目值 |
| `sky_trooper` | 火箭飞行兵（盟军） | `weapon.cooldown` | s | 0.55 | 待核实（无外部原版依据；`game_data.gd`） | 0.55 | 运行时一致；外部待核实 | 保留项目值 |
| `sky_trooper` | 火箭飞行兵（盟军） | `weapon.damage` | HP | 34 | 待核实（无外部原版依据；`game_data.gd`） | 34 | 运行时一致；外部待核实 | 保留项目值 |
| `tanya` | 特种兵谭雅（盟军） | `cost` | $ | 800 | 待核实（无外部原版依据；`game_data.gd`） | 800 | 运行时一致；外部待核实 | 保留项目值 |
| `tanya` | 特种兵谭雅（盟军） | `build_time` | s | 7.5 | 待核实（无外部原版依据；`game_data.gd`） | 7.5 | 运行时一致；外部待核实 | 保留项目值 |
| `tanya` | 特种兵谭雅（盟军） | `hp` | HP | 260 | 待核实（无外部原版依据；`game_data.gd`） | 260 | 运行时一致；外部待核实 | 保留项目值 |
| `tanya` | 特种兵谭雅（盟军） | `armor` | 类别 | light | 待核实（无外部原版依据；`game_data.gd`） | light | 运行时一致；外部待核实 | 保留项目值 |
| `tanya` | 特种兵谭雅（盟军） | `speed` | px/s | 88 | 待核实（无外部原版依据；`game_data.gd`） | 88 | 运行时一致；外部待核实 | 保留项目值 |
| `tanya` | 特种兵谭雅（盟军） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `tanya` | 特种兵谭雅（盟军） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `tanya` | 特种兵谭雅（盟军） | `weapon.range` | px | 175 | 待核实（无外部原版依据；`game_data.gd`） | 175 | 运行时一致；外部待核实 | 保留项目值 |
| `tanya` | 特种兵谭雅（盟军） | `weapon.cooldown` | s | 0.32 | 待核实（无外部原版依据；`game_data.gd`） | 0.32 | 运行时一致；外部待核实 | 保留项目值 |
| `tanya` | 特种兵谭雅（盟军） | `weapon.damage` | HP | 70 | 待核实（无外部原版依据；`game_data.gd`） | 70 | 运行时一致；外部待核实 | 保留项目值 |
| `chrono_legion` | 时空军团兵（盟军） | `cost` | $ | 950 | 待核实（无外部原版依据；`game_data.gd`） | 950 | 运行时一致；外部待核实 | 保留项目值 |
| `chrono_legion` | 时空军团兵（盟军） | `build_time` | s | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `chrono_legion` | 时空军团兵（盟军） | `hp` | HP | 210 | 待核实（无外部原版依据；`game_data.gd`） | 210 | 运行时一致；外部待核实 | 保留项目值 |
| `chrono_legion` | 时空军团兵（盟军） | `armor` | 类别 | medium | 待核实（无外部原版依据；`game_data.gd`） | medium | 运行时一致；外部待核实 | 保留项目值 |
| `chrono_legion` | 时空军团兵（盟军） | `speed` | px/s | 90 | 待核实（无外部原版依据；`game_data.gd`） | 90 | 运行时一致；外部待核实 | 保留项目值 |
| `chrono_legion` | 时空军团兵（盟军） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `chrono_legion` | 时空军团兵（盟军） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `chrono_legion` | 时空军团兵（盟军） | `weapon.range` | px | 195 | 待核实（无外部原版依据；`game_data.gd`） | 195 | 运行时一致；外部待核实 | 保留项目值 |
| `chrono_legion` | 时空军团兵（盟军） | `weapon.cooldown` | s | 0.95 | 待核实（无外部原版依据；`game_data.gd`） | 0.95 | 运行时一致；外部待核实 | 保留项目值 |
| `chrono_legion` | 时空军团兵（盟军） | `weapon.damage` | HP | 90 | 待核实（无外部原版依据；`game_data.gd`） | 90 | 运行时一致；外部待核实 | 保留项目值 |
| `conscript` | 动员兵（苏军） | `cost` | $ | 100 | 待核实（无外部原版依据；`game_data.gd`） | 100 | 运行时一致；外部待核实 | 保留项目值 |
| `conscript` | 动员兵（苏军） | `build_time` | s | 2 | 待核实（无外部原版依据；`game_data.gd`） | 2 | 运行时一致；外部待核实 | 保留项目值 |
| `conscript` | 动员兵（苏军） | `hp` | HP | 130 | 待核实（无外部原版依据；`game_data.gd`） | 130 | 运行时一致；外部待核实 | 保留项目值 |
| `conscript` | 动员兵（苏军） | `armor` | 类别 | light | 待核实（无外部原版依据；`game_data.gd`） | light | 运行时一致；外部待核实 | 保留项目值 |
| `conscript` | 动员兵（苏军） | `speed` | px/s | 66 | 待核实（无外部原版依据；`game_data.gd`） | 66 | 运行时一致；外部待核实 | 保留项目值 |
| `conscript` | 动员兵（苏军） | `sight` | 格 | 6 | 待核实（无外部原版依据；`game_data.gd`） | 6 | 运行时一致；外部待核实 | 保留项目值 |
| `conscript` | 动员兵（苏军） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `conscript` | 动员兵（苏军） | `weapon.range` | px | 138 | 待核实（无外部原版依据；`game_data.gd`） | 138 | 运行时一致；外部待核实 | 保留项目值 |
| `conscript` | 动员兵（苏军） | `weapon.cooldown` | s | 0.44 | 待核实（无外部原版依据；`game_data.gd`） | 0.44 | 运行时一致；外部待核实 | 保留项目值 |
| `conscript` | 动员兵（苏军） | `weapon.damage` | HP | 14 | 待核实（无外部原版依据；`game_data.gd`） | 14 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_trooper` | 防空步兵（苏军） | `cost` | $ | 280 | 待核实（无外部原版依据；`game_data.gd`） | 280 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_trooper` | 防空步兵（苏军） | `build_time` | s | 3.8 | 待核实（无外部原版依据；`game_data.gd`） | 3.8 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_trooper` | 防空步兵（苏军） | `hp` | HP | 150 | 待核实（无外部原版依据；`game_data.gd`） | 150 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_trooper` | 防空步兵（苏军） | `armor` | 类别 | light | 待核实（无外部原版依据；`game_data.gd`） | light | 运行时一致；外部待核实 | 保留项目值 |
| `flak_trooper` | 防空步兵（苏军） | `speed` | px/s | 62 | 待核实（无外部原版依据；`game_data.gd`） | 62 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_trooper` | 防空步兵（苏军） | `sight` | 格 | 7 | 待核实（无外部原版依据；`game_data.gd`） | 7 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_trooper` | 防空步兵（苏军） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_trooper` | 防空步兵（苏军） | `weapon.range` | px | 182 | 待核实（无外部原版依据；`game_data.gd`） | 182 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_trooper` | 防空步兵（苏军） | `weapon.cooldown` | s | 1.38 | 待核实（无外部原版依据；`game_data.gd`） | 1.38 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_trooper` | 防空步兵（苏军） | `weapon.damage` | HP | 54 | 待核实（无外部原版依据；`game_data.gd`） | 54 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_trooper` | 磁暴步兵（苏军） | `cost` | $ | 480 | 待核实（无外部原版依据；`game_data.gd`） | 480 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_trooper` | 磁暴步兵（苏军） | `build_time` | s | 5.2 | 待核实（无外部原版依据；`game_data.gd`） | 5.2 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_trooper` | 磁暴步兵（苏军） | `hp` | HP | 220 | 待核实（无外部原版依据；`game_data.gd`） | 220 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_trooper` | 磁暴步兵（苏军） | `armor` | 类别 | medium | 待核实（无外部原版依据；`game_data.gd`） | medium | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_trooper` | 磁暴步兵（苏军） | `speed` | px/s | 56 | 待核实（无外部原版依据；`game_data.gd`） | 56 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_trooper` | 磁暴步兵（苏军） | `sight` | 格 | 7 | 待核实（无外部原版依据；`game_data.gd`） | 7 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_trooper` | 磁暴步兵（苏军） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_trooper` | 磁暴步兵（苏军） | `weapon.range` | px | 165 | 待核实（无外部原版依据；`game_data.gd`） | 165 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_trooper` | 磁暴步兵（苏军） | `weapon.cooldown` | s | 1.25 | 待核实（无外部原版依据；`game_data.gd`） | 1.25 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_trooper` | 磁暴步兵（苏军） | `weapon.damage` | HP | 75 | 待核实（无外部原版依据；`game_data.gd`） | 75 | 运行时一致；外部待核实 | 保留项目值 |
| `engineer` | 工程师（双阵营） | `cost` | $ | 400 | 待核实（无外部原版依据；`game_data.gd`） | 400 | 运行时一致；外部待核实 | 保留项目值 |
| `engineer` | 工程师（双阵营） | `build_time` | s | 4.5 | 待核实（无外部原版依据；`game_data.gd`） | 4.5 | 运行时一致；外部待核实 | 保留项目值 |
| `engineer` | 工程师（双阵营） | `hp` | HP | 90 | 待核实（无外部原版依据；`game_data.gd`） | 90 | 运行时一致；外部待核实 | 保留项目值 |
| `engineer` | 工程师（双阵营） | `armor` | 类别 | light | 待核实（无外部原版依据；`game_data.gd`） | light | 运行时一致；外部待核实 | 保留项目值 |
| `engineer` | 工程师（双阵营） | `speed` | px/s | 65 | 待核实（无外部原版依据；`game_data.gd`） | 65 | 运行时一致；外部待核实 | 保留项目值 |
| `engineer` | 工程师（双阵营） | `sight` | 格 | 6 | 待核实（无外部原版依据；`game_data.gd`） | 6 | 运行时一致；外部待核实 | 保留项目值 |
| `engineer` | 工程师（双阵营） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `harvester` | 超时空采矿车（盟军） | `cost` | $ | 1000 | 待核实（无外部原版依据；`game_data.gd`） | 1000 | 运行时一致；外部待核实 | 保留项目值 |
| `harvester` | 超时空采矿车（盟军） | `build_time` | s | 7.5 | 待核实（无外部原版依据；`game_data.gd`） | 7.5 | 运行时一致；外部待核实 | 保留项目值 |
| `harvester` | 超时空采矿车（盟军） | `hp` | HP | 850 | 待核实（无外部原版依据；`game_data.gd`） | 850 | 运行时一致；外部待核实 | 保留项目值 |
| `harvester` | 超时空采矿车（盟军） | `armor` | 类别 | heavy | 待核实（无外部原版依据；`game_data.gd`） | heavy | 运行时一致；外部待核实 | 保留项目值 |
| `harvester` | 超时空采矿车（盟军） | `speed` | px/s | 64 | 待核实（无外部原版依据；`game_data.gd`） | 64 | 运行时一致；外部待核实 | 保留项目值 |
| `harvester` | 超时空采矿车（盟军） | `sight` | 格 | 6 | 待核实（无外部原版依据；`game_data.gd`） | 6 | 运行时一致；外部待核实 | 保留项目值 |
| `harvester` | 超时空采矿车（盟军） | `harvest_capacity` | $ | 700 | 待核实（无外部原版依据；`game_data.gd`） | 700 | 运行时一致；外部待核实 | 保留项目值 |
| `harvester` | 武装采矿车（苏军） | `cost` | $ | 1000 | 待核实（无外部原版依据；`game_data.gd`） | 1000 | 运行时一致；外部待核实 | 保留项目值 |
| `harvester` | 武装采矿车（苏军） | `build_time` | s | 7.5 | 待核实（无外部原版依据；`game_data.gd`） | 7.5 | 运行时一致；外部待核实 | 保留项目值 |
| `harvester` | 武装采矿车（苏军） | `hp` | HP | 850 | 待核实（无外部原版依据；`game_data.gd`） | 850 | 运行时一致；外部待核实 | 保留项目值 |
| `harvester` | 武装采矿车（苏军） | `armor` | 类别 | heavy | 待核实（无外部原版依据；`game_data.gd`） | heavy | 运行时一致；外部待核实 | 保留项目值 |
| `harvester` | 武装采矿车（苏军） | `speed` | px/s | 64 | 待核实（无外部原版依据；`game_data.gd`） | 64 | 运行时一致；外部待核实 | 保留项目值 |
| `harvester` | 武装采矿车（苏军） | `sight` | 格 | 6 | 待核实（无外部原版依据；`game_data.gd`） | 6 | 运行时一致；外部待核实 | 保留项目值 |
| `harvester` | 武装采矿车（苏军） | `harvest_capacity` | $ | 700 | 待核实（无外部原版依据；`game_data.gd`） | 700 | 运行时一致；外部待核实 | 保留项目值 |
| `harvester` | 武装采矿车（苏军） | `weapon.range` | px | 138 | 待核实（无外部原版依据；`game_data.gd`） | 138 | 运行时一致；外部待核实 | 保留项目值 |
| `harvester` | 武装采矿车（苏军） | `weapon.cooldown` | s | 0.44 | 待核实（无外部原版依据；`game_data.gd`） | 0.44 | 运行时一致；外部待核实 | 保留项目值 |
| `harvester` | 武装采矿车（苏军） | `weapon.damage` | HP | 14 | 待核实（无外部原版依据；`game_data.gd`） | 14 | 运行时一致；外部待核实 | 保留项目值 |
| `mcv` | 盟军基地车（盟军） | `cost` | $ | 2000 | 待核实（无外部原版依据；`game_data.gd`） | 2000 | 运行时一致；外部待核实 | 保留项目值 |
| `mcv` | 盟军基地车（盟军） | `build_time` | s | 12 | 待核实（无外部原版依据；`game_data.gd`） | 12 | 运行时一致；外部待核实 | 保留项目值 |
| `mcv` | 盟军基地车（盟军） | `hp` | HP | 1400 | 待核实（无外部原版依据；`game_data.gd`） | 1400 | 运行时一致；外部待核实 | 保留项目值 |
| `mcv` | 盟军基地车（盟军） | `armor` | 类别 | heavy | 待核实（无外部原版依据；`game_data.gd`） | heavy | 运行时一致；外部待核实 | 保留项目值 |
| `mcv` | 盟军基地车（盟军） | `speed` | px/s | 52 | 待核实（无外部原版依据；`game_data.gd`） | 52 | 运行时一致；外部待核实 | 保留项目值 |
| `mcv` | 盟军基地车（盟军） | `sight` | 格 | 7 | 待核实（无外部原版依据；`game_data.gd`） | 7 | 运行时一致；外部待核实 | 保留项目值 |
| `mcv` | 盟军基地车（盟军） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `mcv` | 苏军基地车（苏军） | `cost` | $ | 2000 | 待核实（无外部原版依据；`game_data.gd`） | 2000 | 运行时一致；外部待核实 | 保留项目值 |
| `mcv` | 苏军基地车（苏军） | `build_time` | s | 12 | 待核实（无外部原版依据；`game_data.gd`） | 12 | 运行时一致；外部待核实 | 保留项目值 |
| `mcv` | 苏军基地车（苏军） | `hp` | HP | 1400 | 待核实（无外部原版依据；`game_data.gd`） | 1400 | 运行时一致；外部待核实 | 保留项目值 |
| `mcv` | 苏军基地车（苏军） | `armor` | 类别 | heavy | 待核实（无外部原版依据；`game_data.gd`） | heavy | 运行时一致；外部待核实 | 保留项目值 |
| `mcv` | 苏军基地车（苏军） | `speed` | px/s | 52 | 待核实（无外部原版依据；`game_data.gd`） | 52 | 运行时一致；外部待核实 | 保留项目值 |
| `mcv` | 苏军基地车（苏军） | `sight` | 格 | 7 | 待核实（无外部原版依据；`game_data.gd`） | 7 | 运行时一致；外部待核实 | 保留项目值 |
| `mcv` | 苏军基地车（苏军） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `ifv` | 多功能步兵车（盟军） | `cost` | $ | 550 | 待核实（无外部原版依据；`game_data.gd`） | 550 | 运行时一致；外部待核实 | 保留项目值 |
| `ifv` | 多功能步兵车（盟军） | `build_time` | s | 4.8 | 待核实（无外部原版依据；`game_data.gd`） | 4.8 | 运行时一致；外部待核实 | 保留项目值 |
| `ifv` | 多功能步兵车（盟军） | `hp` | HP | 340 | 待核实（无外部原版依据；`game_data.gd`） | 340 | 运行时一致；外部待核实 | 保留项目值 |
| `ifv` | 多功能步兵车（盟军） | `armor` | 类别 | medium | 待核实（无外部原版依据；`game_data.gd`） | medium | 运行时一致；外部待核实 | 保留项目值 |
| `ifv` | 多功能步兵车（盟军） | `speed` | px/s | 115 | 待核实（无外部原版依据；`game_data.gd`） | 115 | 运行时一致；外部待核实 | 保留项目值 |
| `ifv` | 多功能步兵车（盟军） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `ifv` | 多功能步兵车（盟军） | `capacity` | 格 | 1 | 待核实（无外部原版依据；`game_data.gd`） | 1 | 运行时一致；外部待核实 | 保留项目值 |
| `ifv` | 多功能步兵车（盟军） | `weapon.range` | px | 195 | 待核实（无外部原版依据；`game_data.gd`） | 195 | 运行时一致；外部待核实 | 保留项目值 |
| `ifv` | 多功能步兵车（盟军） | `weapon.cooldown` | s | 0.95 | 待核实（无外部原版依据；`game_data.gd`） | 0.95 | 运行时一致；外部待核实 | 保留项目值 |
| `ifv` | 多功能步兵车（盟军） | `weapon.damage` | HP | 48 | 待核实（无外部原版依据；`game_data.gd`） | 48 | 运行时一致；外部待核实 | 保留项目值 |
| `grizzly_tank` | 灰熊坦克（盟军） | `cost` | $ | 700 | 待核实（无外部原版依据；`game_data.gd`） | 700 | 运行时一致；外部待核实 | 保留项目值 |
| `grizzly_tank` | 灰熊坦克（盟军） | `build_time` | s | 5.8 | 待核实（无外部原版依据；`game_data.gd`） | 5.8 | 运行时一致；外部待核实 | 保留项目值 |
| `grizzly_tank` | 灰熊坦克（盟军） | `hp` | HP | 460 | 待核实（无外部原版依据；`game_data.gd`） | 460 | 运行时一致；外部待核实 | 保留项目值 |
| `grizzly_tank` | 灰熊坦克（盟军） | `armor` | 类别 | heavy | 待核实（无外部原版依据；`game_data.gd`） | heavy | 运行时一致；外部待核实 | 保留项目值 |
| `grizzly_tank` | 灰熊坦克（盟军） | `speed` | px/s | 88 | 待核实（无外部原版依据；`game_data.gd`） | 88 | 运行时一致；外部待核实 | 保留项目值 |
| `grizzly_tank` | 灰熊坦克（盟军） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `grizzly_tank` | 灰熊坦克（盟军） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `grizzly_tank` | 灰熊坦克（盟军） | `weapon.range` | px | 195 | 待核实（无外部原版依据；`game_data.gd`） | 195 | 运行时一致；外部待核实 | 保留项目值 |
| `grizzly_tank` | 灰熊坦克（盟军） | `weapon.cooldown` | s | 1.28 | 待核实（无外部原版依据；`game_data.gd`） | 1.28 | 运行时一致；外部待核实 | 保留项目值 |
| `grizzly_tank` | 灰熊坦克（盟军） | `weapon.damage` | HP | 72 | 待核实（无外部原版依据；`game_data.gd`） | 72 | 运行时一致；外部待核实 | 保留项目值 |
| `mirage_tank` | 幻影坦克（盟军） | `cost` | $ | 1000 | 待核实（无外部原版依据；`game_data.gd`） | 1000 | 运行时一致；外部待核实 | 保留项目值 |
| `mirage_tank` | 幻影坦克（盟军） | `build_time` | s | 7.8 | 待核实（无外部原版依据；`game_data.gd`） | 7.8 | 运行时一致；外部待核实 | 保留项目值 |
| `mirage_tank` | 幻影坦克（盟军） | `hp` | HP | 400 | 待核实（无外部原版依据；`game_data.gd`） | 400 | 运行时一致；外部待核实 | 保留项目值 |
| `mirage_tank` | 幻影坦克（盟军） | `armor` | 类别 | medium | 待核实（无外部原版依据；`game_data.gd`） | medium | 运行时一致；外部待核实 | 保留项目值 |
| `mirage_tank` | 幻影坦克（盟军） | `speed` | px/s | 86 | 待核实（无外部原版依据；`game_data.gd`） | 86 | 运行时一致；外部待核实 | 保留项目值 |
| `mirage_tank` | 幻影坦克（盟军） | `sight` | 格 | 9 | 待核实（无外部原版依据；`game_data.gd`） | 9 | 运行时一致；外部待核实 | 保留项目值 |
| `mirage_tank` | 幻影坦克（盟军） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `mirage_tank` | 幻影坦克（盟军） | `weapon.range` | px | 215 | 待核实（无外部原版依据；`game_data.gd`） | 215 | 运行时一致；外部待核实 | 保留项目值 |
| `mirage_tank` | 幻影坦克（盟军） | `weapon.cooldown` | s | 1.40 | 待核实（无外部原版依据；`game_data.gd`） | 1.40 | 运行时一致；外部待核实 | 保留项目值 |
| `mirage_tank` | 幻影坦克（盟军） | `weapon.damage` | HP | 115 | 待核实（无外部原版依据；`game_data.gd`） | 115 | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tank` | 光棱坦克（盟军） | `cost` | $ | 1200 | 待核实（无外部原版依据；`game_data.gd`） | 1200 | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tank` | 光棱坦克（盟军） | `build_time` | s | 8.8 | 待核实（无外部原版依据；`game_data.gd`） | 8.8 | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tank` | 光棱坦克（盟军） | `hp` | HP | 360 | 待核实（无外部原版依据；`game_data.gd`） | 360 | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tank` | 光棱坦克（盟军） | `armor` | 类别 | medium | 待核实（无外部原版依据；`game_data.gd`） | medium | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tank` | 光棱坦克（盟军） | `speed` | px/s | 74 | 待核实（无外部原版依据；`game_data.gd`） | 74 | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tank` | 光棱坦克（盟军） | `sight` | 格 | 10 | 待核实（无外部原版依据；`game_data.gd`） | 10 | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tank` | 光棱坦克（盟军） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tank` | 光棱坦克（盟军） | `weapon.range` | px | 295 | 待核实（无外部原版依据；`game_data.gd`） | 295 | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tank` | 光棱坦克（盟军） | `weapon.cooldown` | s | 1.95 | 待核实（无外部原版依据；`game_data.gd`） | 1.95 | 运行时一致；外部待核实 | 保留项目值 |
| `prism_tank` | 光棱坦克（盟军） | `weapon.damage` | HP | 135 | 待核实（无外部原版依据；`game_data.gd`） | 135 | 运行时一致；外部待核实 | 保留项目值 |
| `terror_drone` | 恐怖机器人（苏军） | `cost` | $ | 450 | 待核实（无外部原版依据；`game_data.gd`） | 450 | 运行时一致；外部待核实 | 保留项目值 |
| `terror_drone` | 恐怖机器人（苏军） | `build_time` | s | 3.8 | 待核实（无外部原版依据；`game_data.gd`） | 3.8 | 运行时一致；外部待核实 | 保留项目值 |
| `terror_drone` | 恐怖机器人（苏军） | `hp` | HP | 140 | 待核实（无外部原版依据；`game_data.gd`） | 140 | 运行时一致；外部待核实 | 保留项目值 |
| `terror_drone` | 恐怖机器人（苏军） | `armor` | 类别 | medium | 待核实（无外部原版依据；`game_data.gd`） | medium | 运行时一致；外部待核实 | 保留项目值 |
| `terror_drone` | 恐怖机器人（苏军） | `speed` | px/s | 145 | 待核实（无外部原版依据；`game_data.gd`） | 145 | 运行时一致；外部待核实 | 保留项目值 |
| `terror_drone` | 恐怖机器人（苏军） | `sight` | 格 | 7 | 待核实（无外部原版依据；`game_data.gd`） | 7 | 运行时一致；外部待核实 | 保留项目值 |
| `terror_drone` | 恐怖机器人（苏军） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `terror_drone` | 恐怖机器人（苏军） | `weapon.range` | px | 34 | 待核实（无外部原版依据；`game_data.gd`） | 34 | 运行时一致；外部待核实 | 保留项目值 |
| `terror_drone` | 恐怖机器人（苏军） | `weapon.cooldown` | s | 0.55 | 待核实（无外部原版依据；`game_data.gd`） | 0.55 | 运行时一致；外部待核实 | 保留项目值 |
| `terror_drone` | 恐怖机器人（苏军） | `weapon.damage` | HP | 55 | 待核实（无外部原版依据；`game_data.gd`） | 55 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_track` | 防空履带车（苏军） | `cost` | $ | 550 | 待核实（无外部原版依据；`game_data.gd`） | 550 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_track` | 防空履带车（苏军） | `build_time` | s | 4.6 | 待核实（无外部原版依据；`game_data.gd`） | 4.6 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_track` | 防空履带车（苏军） | `hp` | HP | 360 | 待核实（无外部原版依据；`game_data.gd`） | 360 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_track` | 防空履带车（苏军） | `armor` | 类别 | medium | 待核实（无外部原版依据；`game_data.gd`） | medium | 运行时一致；外部待核实 | 保留项目值 |
| `flak_track` | 防空履带车（苏军） | `speed` | px/s | 108 | 待核实（无外部原版依据；`game_data.gd`） | 108 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_track` | 防空履带车（苏军） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_track` | 防空履带车（苏军） | `capacity` | 格 | 5 | 待核实（无外部原版依据；`game_data.gd`） | 5 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_track` | 防空履带车（苏军） | `weapon.range` | px | 215 | 待核实（无外部原版依据；`game_data.gd`） | 215 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_track` | 防空履带车（苏军） | `weapon.cooldown` | s | 0.65 | 待核实（无外部原版依据；`game_data.gd`） | 0.65 | 运行时一致；外部待核实 | 保留项目值 |
| `flak_track` | 防空履带车（苏军） | `weapon.damage` | HP | 38 | 待核实（无外部原版依据；`game_data.gd`） | 38 | 运行时一致；外部待核实 | 保留项目值 |
| `rhino_tank` | 犀牛坦克（苏军） | `cost` | $ | 800 | 待核实（无外部原版依据；`game_data.gd`） | 800 | 运行时一致；外部待核实 | 保留项目值 |
| `rhino_tank` | 犀牛坦克（苏军） | `build_time` | s | 6.4 | 待核实（无外部原版依据；`game_data.gd`） | 6.4 | 运行时一致；外部待核实 | 保留项目值 |
| `rhino_tank` | 犀牛坦克（苏军） | `hp` | HP | 580 | 待核实（无外部原版依据；`game_data.gd`） | 580 | 运行时一致；外部待核实 | 保留项目值 |
| `rhino_tank` | 犀牛坦克（苏军） | `armor` | 类别 | heavy | 待核实（无外部原版依据；`game_data.gd`） | heavy | 运行时一致；外部待核实 | 保留项目值 |
| `rhino_tank` | 犀牛坦克（苏军） | `speed` | px/s | 78 | 待核实（无外部原版依据；`game_data.gd`） | 78 | 运行时一致；外部待核实 | 保留项目值 |
| `rhino_tank` | 犀牛坦克（苏军） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `rhino_tank` | 犀牛坦克（苏军） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `rhino_tank` | 犀牛坦克（苏军） | `weapon.range` | px | 200 | 待核实（无外部原版依据；`game_data.gd`） | 200 | 运行时一致；外部待核实 | 保留项目值 |
| `rhino_tank` | 犀牛坦克（苏军） | `weapon.cooldown` | s | 1.45 | 待核实（无外部原版依据；`game_data.gd`） | 1.45 | 运行时一致；外部待核实 | 保留项目值 |
| `rhino_tank` | 犀牛坦克（苏军） | `weapon.damage` | HP | 92 | 待核实（无外部原版依据；`game_data.gd`） | 92 | 运行时一致；外部待核实 | 保留项目值 |
| `v3_launcher` | V3 火箭发射车（苏军） | `cost` | $ | 900 | 待核实（无外部原版依据；`game_data.gd`） | 900 | 运行时一致；外部待核实 | 保留项目值 |
| `v3_launcher` | V3 火箭发射车（苏军） | `build_time` | s | 7.5 | 待核实（无外部原版依据；`game_data.gd`） | 7.5 | 运行时一致；外部待核实 | 保留项目值 |
| `v3_launcher` | V3 火箭发射车（苏军） | `hp` | HP | 320 | 待核实（无外部原版依据；`game_data.gd`） | 320 | 运行时一致；外部待核实 | 保留项目值 |
| `v3_launcher` | V3 火箭发射车（苏军） | `armor` | 类别 | medium | 待核实（无外部原版依据；`game_data.gd`） | medium | 运行时一致；外部待核实 | 保留项目值 |
| `v3_launcher` | V3 火箭发射车（苏军） | `speed` | px/s | 64 | 待核实（无外部原版依据；`game_data.gd`） | 64 | 运行时一致；外部待核实 | 保留项目值 |
| `v3_launcher` | V3 火箭发射车（苏军） | `sight` | 格 | 9 | 待核实（无外部原版依据；`game_data.gd`） | 9 | 运行时一致；外部待核实 | 保留项目值 |
| `v3_launcher` | V3 火箭发射车（苏军） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `v3_launcher` | V3 火箭发射车（苏军） | `weapon.range` | px | 355 | 待核实（无外部原版依据；`game_data.gd`） | 355 | 运行时一致；外部待核实 | 保留项目值 |
| `v3_launcher` | V3 火箭发射车（苏军） | `weapon.min_range` | px | 95 | 待核实（无外部原版依据；`game_data.gd`） | 95 | 运行时一致；外部待核实 | 保留项目值 |
| `v3_launcher` | V3 火箭发射车（苏军） | `weapon.cooldown` | s | 3.40 | 待核实（无外部原版依据；`game_data.gd`） | 3.40 | 运行时一致；外部待核实 | 保留项目值 |
| `v3_launcher` | V3 火箭发射车（苏军） | `weapon.damage` | HP | 195 | 待核实（无外部原版依据；`game_data.gd`） | 195 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_tank` | 磁暴坦克（苏军/仅苏联） | `cost` | $ | 1100 | 待核实（无外部原版依据；`game_data.gd`） | 1100 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_tank` | 磁暴坦克（苏军/仅苏联） | `build_time` | s | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_tank` | 磁暴坦克（苏军/仅苏联） | `hp` | HP | 490 | 待核实（无外部原版依据；`game_data.gd`） | 490 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_tank` | 磁暴坦克（苏军/仅苏联） | `armor` | 类别 | heavy | 待核实（无外部原版依据；`game_data.gd`） | heavy | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_tank` | 磁暴坦克（苏军/仅苏联） | `speed` | px/s | 80 | 待核实（无外部原版依据；`game_data.gd`） | 80 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_tank` | 磁暴坦克（苏军/仅苏联） | `sight` | 格 | 8 | 待核实（无外部原版依据；`game_data.gd`） | 8 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_tank` | 磁暴坦克（苏军/仅苏联） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_tank` | 磁暴坦克（苏军/仅苏联） | `weapon.range` | px | 210 | 待核实（无外部原版依据；`game_data.gd`） | 210 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_tank` | 磁暴坦克（苏军/仅苏联） | `weapon.cooldown` | s | 1.55 | 待核实（无外部原版依据；`game_data.gd`） | 1.55 | 运行时一致；外部待核实 | 保留项目值 |
| `tesla_tank` | 磁暴坦克（苏军/仅苏联） | `weapon.damage` | HP | 135 | 待核实（无外部原版依据；`game_data.gd`） | 135 | 运行时一致；外部待核实 | 保留项目值 |
| `apocalypse_tank` | 天启坦克（苏军） | `cost` | $ | 1650 | 待核实（无外部原版依据；`game_data.gd`） | 1650 | 运行时一致；外部待核实 | 保留项目值 |
| `apocalypse_tank` | 天启坦克（苏军） | `build_time` | s | 11.5 | 待核实（无外部原版依据；`game_data.gd`） | 11.5 | 运行时一致；外部待核实 | 保留项目值 |
| `apocalypse_tank` | 天启坦克（苏军） | `hp` | HP | 1150 | 待核实（无外部原版依据；`game_data.gd`） | 1150 | 运行时一致；外部待核实 | 保留项目值 |
| `apocalypse_tank` | 天启坦克（苏军） | `armor` | 类别 | heavy | 待核实（无外部原版依据；`game_data.gd`） | heavy | 运行时一致；外部待核实 | 保留项目值 |
| `apocalypse_tank` | 天启坦克（苏军） | `speed` | px/s | 58 | 待核实（无外部原版依据；`game_data.gd`） | 58 | 运行时一致；外部待核实 | 保留项目值 |
| `apocalypse_tank` | 天启坦克（苏军） | `sight` | 格 | 9 | 待核实（无外部原版依据；`game_data.gd`） | 9 | 运行时一致；外部待核实 | 保留项目值 |
| `apocalypse_tank` | 天启坦克（苏军） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `apocalypse_tank` | 天启坦克（苏军） | `weapon.range` | px | 225 | 待核实（无外部原版依据；`game_data.gd`） | 225 | 运行时一致；外部待核实 | 保留项目值 |
| `apocalypse_tank` | 天启坦克（苏军） | `weapon.cooldown` | s | 1.35 | 待核实（无外部原版依据；`game_data.gd`） | 1.35 | 运行时一致；外部待核实 | 保留项目值 |
| `apocalypse_tank` | 天启坦克（苏军） | `weapon.damage` | HP | 148 | 待核实（无外部原版依据；`game_data.gd`） | 148（dual_shell 双发合计 162.8） | 单轮双发 0.55×2=1.10×；外部待核实 | 保留项目值 |
| `kirov` | 基洛夫空艇（苏军） | `cost` | $ | 1800 | 待核实（无外部原版依据；`game_data.gd`） | 1800 | 运行时一致；外部待核实 | 保留项目值 |
| `kirov` | 基洛夫空艇（苏军） | `build_time` | s | 12.5 | 待核实（无外部原版依据；`game_data.gd`） | 12.5 | 运行时一致；外部待核实 | 保留项目值 |
| `kirov` | 基洛夫空艇（苏军） | `hp` | HP | 2200 | 待核实（无外部原版依据；`game_data.gd`） | 2200 | 运行时一致；外部待核实 | 保留项目值 |
| `kirov` | 基洛夫空艇（苏军） | `armor` | 类别 | heavy | 待核实（无外部原版依据；`game_data.gd`） | heavy | 运行时一致；外部待核实 | 保留项目值 |
| `kirov` | 基洛夫空艇（苏军） | `speed` | px/s | 40 | 待核实（无外部原版依据；`game_data.gd`） | 40 | 运行时一致；外部待核实 | 保留项目值 |
| `kirov` | 基洛夫空艇（苏军） | `sight` | 格 | 9 | 待核实（无外部原版依据；`game_data.gd`） | 9 | 运行时一致；外部待核实 | 保留项目值 |
| `kirov` | 基洛夫空艇（苏军） | `capacity` | 格 | 0 | 待核实（无外部原版依据；`game_data.gd`） | 0 | 运行时一致；外部待核实 | 保留项目值 |
| `kirov` | 基洛夫空艇（苏军） | `weapon.range` | px | 75 | 待核实（无外部原版依据；`game_data.gd`） | 75 | 运行时一致；外部待核实 | 保留项目值 |
| `kirov` | 基洛夫空艇（苏军） | `weapon.cooldown` | s | 2.40 | 待核实（无外部原版依据；`game_data.gd`） | 2.40 | 运行时一致；外部待核实 | 保留项目值 |
| `kirov` | 基洛夫空艇（苏军） | `weapon.damage` | HP | 265 | 待核实（无外部原版依据；`game_data.gd`） | 265 | 运行时一致；外部待核实 | 保留项目值 |

### 6.4 护甲克制倍率、晋升倍率与全局常数

| ID | 字段 | 单位 | 项目值 | 依据及版本 | 实测值 | 差异 | 处理结果 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| ARMOR_MULTIPLIERS | bullet (light/medium/heavy/building) | 倍率 | 1.25 / 0.45 / 0.18 / 0.25 | 待核实（无外部原版依据；game_data.gd:60） | 1.25 / 0.45 / 0.18 / 0.25 | 运行时一致；外部待核实 | 32 格护甲矩阵全量通过 |
| ARMOR_MULTIPLIERS | rocket (light/medium/heavy/building) | 倍率 | 0.65 / 1.15 / 1.25 / 1.20 | 待核实（无外部原版依据；game_data.gd:61） | 0.65 / 1.15 / 1.25 / 1.20 | 运行时一致；外部待核实 | 全量通过 |
| ARMOR_MULTIPLIERS | cannon (light/medium/heavy/building) | 倍率 | 0.55 / 1.00 / 1.05 / 1.00 | 待核实（无外部原版依据；game_data.gd:62） | 0.55 / 1.00 / 1.05 / 1.00 | 运行时一致；外部待核实 | 全量通过 |
| ARMOR_MULTIPLIERS | siege (light/medium/heavy/building) | 倍率 | 1.00 / 1.10 / 1.10 / 1.65 | 待核实（无外部原版依据；game_data.gd:63） | 1.00 / 1.10 / 1.10 / 1.65 | 运行时一致；外部待核实 | 全量通过 |
| ARMOR_MULTIPLIERS | prism (light/medium/heavy/building) | 倍率 | 1.15 / 1.15 / 1.05 / 1.25 | 待核实（无外部原版依据；game_data.gd:64） | 1.15 / 1.15 / 1.05 / 1.25 | 运行时一致；外部待核实 | 全量通过 |
| ARMOR_MULTIPLIERS | tesla (light/medium/heavy/building) | 倍率 | 1.50 / 1.20 / 1.10 / 0.90 | 待核实（无外部原版依据；game_data.gd:65） | 1.50 / 1.20 / 1.10 / 0.90 | 运行时一致；外部待核实 | 全量通过 |
| ARMOR_MULTIPLIERS | chrono (light/medium/heavy/building) | 倍率 | 1.20 / 1.20 / 1.15 / 1.00 | 待核实（无外部原版依据；game_data.gd:66） | 1.20 / 1.20 / 1.15 / 1.00 | 运行时一致；外部待核实 | 全量通过 |
| ARMOR_MULTIPLIERS | c4 (light/medium/heavy/building) | 倍率 | 0.00 / 0.00 / 0.00 / 10.0 | 待核实（无外部原版依据；game_data.gd:67） | 0.00 / 0.00 / 0.00 / 10.0 | 运行时一致；外部待核实 | 全量通过 |
| VETERANCY | 老兵 (350 XP) / 精英 (1000 XP) | HP/伤害/间隔/速度/自修 | 1.25/1.25/0.85/1.15/0 ; 1.55/1.55/0.65/1.25/5 HP/s | 待核实（无外部原版依据；entity_base.gd:51-91） | 完全一致 | 运行时一致；外部待核实 | 已通过 07 实测验证 |
| ECONOMY | ORE / GEM / OIL / CRATE / 建筑维修 | $ 或 HP/$ | 28 / 58 / 100(5s) / 500 / 4 HP/$ (48 HP/s) | 待核实（无外部原版依据；game_data.gd & building.gd） | 完全一致 | 运行时一致；外部待核实 | 已通过 08 逐笔平账验证 |
| AI_INCOME | easy / normal / brutal | 倍率 | 0.78 / 1.00 / 1.35（仅收入，不含退款） | 待核实（无外部原版依据；skirmish_ai.gd:30-40） | 0.78 / 1.00 / 1.35（退款固定 1.00） | 运行时一致；外部待核实 | 已通过 08 实测验证 |
| PRODUCTION | 低电减速 / 多厂加速 / 机位 / 建造半径 | 倍率 / 格 | 0.45× / +25%/厂 (上限 2.0×) / 4 机位 / 11 格 | 待核实（无外部原版依据；battle_world.gd & game_data.gd） | 完全一致（已补齐多建造厂加速） | 运行时一致；外部待核实 | 已通过 09 实测验证 |

## 07　攻击判定与节奏实测记录

固定双方位置、等级和初始生命（靶标初始化为 `20000 HP` 且禁反击，60 Hz 基准），记录首击命中时间、第 1～10 击耗时（理论值 `9 × 有效攻击间隔`）、单次扣血与 10 击后剩余生命：

| 攻击者 | 部署 | 等级 | 目标 | 首击时间 (s) | 10 击跨度 (s) | 单次扣血 | 10 击后剩余 HP |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `gi` | 否 | 0 | `conscript` | 0.1667 | 3.7833 | 22.50 | 19775.00 |
| `gi` | 是 | 0 | `conscript` | 0.2333 | 2.7000 | 35.00 | 19650.00 |
| `gi` | 否 | 2 | `conscript` | 0.1667 | 2.4667 | 34.88 | 19651.25 |
| `grizzly_tank` | 否 | 0 | `rhino_tank` | 0.2833 | 11.5333 | 75.60 | 19244.00 |
| `grizzly_tank` | 否 | 1 | `rhino_tank` | 0.2833 | 9.8000 | 94.50 | 19055.00 |
| `grizzly_tank` | 否 | 2 | `rhino_tank` | 0.2833 | 7.5000 | 117.18 | 18828.20 |
| `rhino_tank` | 否 | 0 | `grizzly_tank` | 0.2833 | 13.0500 | 96.60 | 19034.00 |
| `prism_tank` | 否 | 0 | `rhino_tank` | 0.0167 | 17.5500 | 141.75 | 18582.50 |
| `apocalypse_tank` | 否 | 0 | `grizzly_tank` | 0.2833 | 12.1500 | 170.94 | 18290.60 |
| `v3_launcher` | 否 | 0 | `rhino_tank` | 0.7000 | 30.6000 | 214.50 | 17855.00 |
| `tesla_coil` | 否 | 0 | `grizzly_tank` | 0.0167 | 18.9000 | 192.50 | 18075.00 |
| `prism_tower` | 否 | 0 | `rhino_tank` | 0.0167 | 18.0000 | 152.25 | 18477.50 |

- **步长/倍速/中途读档不变性**：对 `gi`、`grizzly_tank`、`prism_tank`、`apocalypse_tank` 在 `20 / 30 / 60 / 120 Hz` 步长、`1.0× / 1.5× / 2.0×` 倍速及第 5 击后中途存读档下复测，单次扣血与 10 击后剩余生命完全一致，10 击耗时误差 `<= 1 tick`。
- **本次修复的战斗缺陷**：
  1. 地面单位锁定的停机战机起飞后，下一帧立即放弃失效空中目标（不再对空射击）。
  2. 光棱坦克折射链禁止命中空中单位。
  3. 无武装单位（基地车、两栖运输艇、盟军矿车、工程维修步兵车及工程师对敌兵）拒绝追击敌方单位。
  4. `find_best_target` 过滤小于 `min_range` 的近距目标，且 V3 自动索敌不再向过近目标冲锋。
  5. 部署态美国大兵在有效射程内攻击建筑（含建筑半径）或强制攻击地面时不再误撤收。
  6. 民用建筑驻军无目标时不空转叠加 1 秒开火冷却，敌军进入射程即刻齐射。

## 08 & 09　资金全流程平账与生产/电力/队列中断验证

- **08 端到端平账验证**：起初 `$2000` + 混矿满载（10 普通矿 280 + 宝石截断至 `700`）+ 油井 `100` + 补给箱 `500` + 出售退款（100%→`150`、50%→`75`、10%保底→`38`、中立建筑禁售）+ 取消就绪建筑退款 `300` − 建筑维修（40 HP→`10`，最后 `$1`→4 HP 停修，占领清零预付维修量 `1`） − 多队列并发缺钱续建（`$60` 截停后补齐 `300+150+700=1150`） = 实测期末 `$2701`，逐笔平账误差为 `0`。
- **08 边界与修复**：修复盟军超时空采矿车在精炼厂正南格被堵死时的反复传送死循环（改为搜寻最近可行走周边格且仅向更近处传送）；修复点击满血建筑进入维修模式的问题；修复占领建筑时未清零 `_repair_credit` 的问题；验证 AI 收入倍率（`0.78 / 1.00 / 1.35`）仅作用于收入而不影响退款。
- **09 前置/电力/多厂/主厂/机位/中断**：验证核电站提供 `power_plant` 前置；验证队列中途断电精确降速至 `0.45×` 且恢复供电后按余款结清无重复扣款；补齐多建造厂建造加速（`1.0× → 1.25×`，上限 `2.0×`）与主生产建筑损毁/易主后自动顺延 `is_primary`；验证两座空指部 8 机位损毁一座后保留最早 2 个有效排队并退还多余队列款项、无重复退款/重复出厂/永久堵塞。

## 10　单位能力与建筑协同逐项验收矩阵

| 能力 / 协同项 | 成功路径 | 目标无效 | 中途取消 | 存读档 | HUD 提示/状态/冷却一致 | 本次修复 |
| --- | --- | --- | --- | --- | --- | --- |
| 美国大兵部署/撤收 (`gi`) | 通过（武器切换 + 35% 减伤） | 通过（超射程自动撤收） | 通过（移动指令撤收） | 通过 | 通过（机动行军/沙袋部署中） | 修复射程内强火与攻建筑误撤收 |
| 基地车展开/基地撤收 (`mcv`/`con_yard`) | 通过（血量比例守恒） | 通过（水域/他单位占位拒绝） | 通过（撤收退还待放建筑款） | 通过 | 通过（撤收刷新选中栏） | 修复 MCV 展开未校验他单位占位 |
| 工程师占领/修建筑/修桥 (`engineer`) | 通过（敌/中立占领、友军满血、断桥修复） | 通过（拒民房/满血友军/完好桥/敌兵） | 通过（停止清零目标与桥 ID；中途满血自动中止不自杀） | 通过 | 通过 | 修复满血/已占目标仍消耗工程师与完好桥误入修桥态 |
| 多功能步兵车乘员切换 (`ifv`) | 通过（工程维修/大兵部署武器等） | 通过（拒飞行兵/载具/敌军/满载/空车部署） | 通过（登车途中停止；无空位卸客保留乘员） | 通过 | 通过（显示工程维修/具体乘员模式与卸客按钮状态） | 修复空载具部署按钮误亮、补齐非工程乘员 HUD 模式提示 |
| 幻影坦克伪装 (`mirage_tank`) | 通过（静止 1.25s 伪装、105px 外不可见） | 通过（105px 内敌军侦测显形） | 通过（移动与开火立即破隐） | 通过 | 通过（已伪装/未伪装提示） | 补齐 HUD 伪装状态提示 |
| 恐怖机器人寄生与解除 (`terror_drone`) | 通过（钻入扣血、0.78× 减速、铁幕/维修清除、脱壳） | 通过（拒步兵/空军/无人机/铁幕/已寄生载具） | 通过（追击途中停止） | 通过 | 通过（HUD 寄生告警） | 修复脱壳丢失阵营、星级血量上限及 0 星无击杀经验 |
| 时空军团兵闪现与减速 (`chrono_legion`) | 通过（>175px 闪现 + 2.8s 冷却；射线 0.45× 减速 2.4s） | 通过（<=175px 步行；深水不可着陆不闪入） | 通过（中途停止冷却继续） | 通过 | 通过（显示时空闪现就绪/剩余冷却） | 补齐 HUD 闪现冷却显示 |
| 谭雅 C4 爆破 (`tanya`) | 通过（远距主动近身爆破 14000 有效伤害） | 通过（铁幕建筑 0 伤害；对步兵用双枪） | 通过（奔袭途中停止） | 通过 | 通过（显示 C4 爆破冷却） | 修复远距攻建筑停步开手枪不去安放 C4 的严重缺陷 |
| 坦克碾压 (`can_crush`) | 通过（碾压动员兵/大兵含部署态/工程师/防空步兵） | 通过（不碾压谭雅/时空兵/磁暴步兵/飞行兵/铁幕步兵） | 通过（停步不触发） | 通过 | 通过 | 无新增缺陷 |
| 战机起降与补给 (`wing`) | 通过（起飞耗油、低油自动返航、通电补给） | 通过（停电不补给、禁登两栖艇） | 通过（部署键主动返航） | 通过 | 通过（停机补给/飞行中/返航+续航秒数） | 无新增缺陷 |
| 建筑协同（光棱塔/核电站/间谍卫星/超时空/铁幕） | 通过（光棱 +40%×3；核电殉爆；卫星全图；超时空传送；铁幕 14s 无敌） | 通过（超距/断电光棱不协同；超时空深水/无目标拒绝并保留就绪；铁幕不含步兵） | 通过（断电/被毁恢复迷雾或暂停充能） | 通过 | 通过 | 修复超时空传送地面单位落入深水区的问题 |

### 项目内生产与操作复验

- 双阵营共 60 个可生产项目和变体分别走实际队列。检查半程扣款、完工总价、出厂或放置后的来源、生命和电力变化。开局建造厂和中立设施不进入付费生产测试。
- 断电时，步兵为指定的己方线圈供电，沿用现有作用距离和冷却。基地电力、其他塔和攻击数值不变。玩家指令、AI 指派、停止、占领、来电和存读档已覆盖。
- 围墙沿横纵轴逐段建造。检查逆向拖拽、暂停读档、阻塞时保留已付墙段和退款。乘员额外检查了保护、减速、闪现及攻击冷却剩余时间，以及运输损失与撤离。
- 物理帧检查覆盖三个倍速的连续点击与停止。以上记录只适用于当时执行的版本，后续待验收项目见 [任务清单](../TASKS.md)。

### 多机场和跨海经济复验

- 两座空指部同时派出六架战机，分别占用四个和两个机位。返航中存读档后均停回原位。第一座被占后，第二座只接收两架，其余两架等待。夺回第一座后全部重新降落。
- 建筑、步兵、载具三条队列共享 37 资金。余额耗尽时停工，补入 1000 后三条队列继续。全部取消后余额为 1037。
- 断潮海峡中，矿车跳过隔海的高价值矿点。地形连通性在断桥、修桥及读档后重新计算，实际路线仍避开建筑。

## 11　九国规则核对表（玩家 / AI / 存档）

逐一核对全部 9 个国家的实际代码行为（`game_data.gd`、`battle_world.gd`、`skirmish_ai.gd`、`battle_hud.gd`、`unit.gd`），区分已生效专属规则、仅名称差异条目、共用阵营规则，并明确标注未实现的《红警 2》原版国家特色：

| 国家 | 所属阵营 | 已生效专属规则 | 仅有名称差异 | 仍共用阵营规则 | 未实现项（明确标注） | 玩家/AI/存档验证 |
| --- | --- | --- | --- | --- | --- | --- |
| 美国 | 盟军 | 无 | 无 | 全套盟军建筑/步兵/载具/战机（入侵者战机）/超武 | 未实现：空降伞兵（美国空指部支援技能） | 通过（盟军默认国） |
| 英国 | 盟军 | 无 | 无 | 与美国完全共用盟军规则 | 未实现：狙击手（Sniper） | 通过（玩家/AI/HUD/存读档/重启） |
| 法国 | 盟军 | 无 | 无 | 与美国完全共用盟军规则 | 未实现：巨炮（Grand Cannon） | 通过（玩家/AI/HUD/存读档/重启） |
| 德国 | 盟军 | 无 | 无 | 与美国完全共用盟军规则 | 未实现：坦克杀手（Tank Destroyer） | 通过（玩家/AI/HUD/存读档/重启） |
| 韩国 | 盟军 | 无（数值与入侵者战机完全一致） | `wing` 名称显示为 **黑鹰战机**（建造栏、出厂及 AI 均生效） | 其余全部盟军单位/建筑与数值（含黑鹰战机 330 HP / 195 速 / 55 伤） | 未实现：黑鹰战机相对入侵者战机的独立数值/耐久/火力差异（外部数值待核实） | 通过（玩家/AI/HUD/存读档/重启） |
| 苏联 | 苏军 | 独占单位 **`tesla_tank`（磁暴坦克）**（`country == "苏联"` 限制，其余 8 国即使占领苏军战车工厂也不可造） | 无 | 其余苏军建筑/步兵/载具/超武（磁能反应炉、武装采矿车、海蝎等属苏军阵营规则） | 无额外缺失国家单位（外部数值待核实） | 通过（苏军默认国） |
| 伊拉克 | 苏军 | 无（不可造磁暴坦克） | 无 | 共用苏军基础阵营规则（不含磁暴坦克） | 未实现：辐射工兵（Desolator） | 通过（玩家/AI 禁选磁暴坦克/HUD/存读档/重启） |
| 古巴 | 苏军 | 无（不可造磁暴坦克） | 无 | 共用苏军基础阵营规则（不含磁暴坦克） | 未实现：恐怖分子（Terrorist） | 通过（玩家/AI 禁选磁暴坦克/HUD/存读档/重启） |
| 利比亚 | 苏军 | 无（不可造磁暴坦克） | 无 | 共用苏军基础阵营规则（不含磁暴坦克） | 未实现：自爆卡车（Demolition Truck） | 通过（玩家/AI 禁选磁暴坦克/HUD/存读档/重启） |

- **跨阵营与旧存档边界**：非苏联国家占领苏军战车工厂后仍无法解锁磁暴坦克；8 国混合对局存读档及重开战局完整保留全部 `team_state[t].country` 与韩国“黑鹰战机”名称；缺少 `country` 字段的旧存档按阵营自动回退为 `美国` / `苏联`。

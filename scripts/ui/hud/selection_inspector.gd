class_name SelectionInspector
extends RefCounted
## Formats selection title, tactical status details, and deploy button state for BattleHUD.

const _WEAPON_NAMES := {
	"bullet": "机枪",
	"rocket": "导弹",
	"tesla": "电弧",
	"chrono_beam": "时空射线",
	"charge": "定时爆破",
	"detonate": "近身自爆",
	"control": "心灵控制",
	"radiation": "辐射射线",
}
const _POWERED_TECH := {"sensor": true, "shroud_generator": true, "cloning_center": true, "ore_purifier": true}

static func refresh(world_ref: BattleWorld, title_lbl: Label, detail_lbl: Label, deploy_btn: Button) -> void:
	var sel: Array[EntityBase] = []
	for e in world_ref.selected_entities:
		if is_instance_valid(e) and e.is_alive:
			sel.append(e)
	if sel.is_empty():
		title_lbl.text = "Ctrl + 数字编队 · 双按数字定位"
		detail_lbl.text = "左键选择或下令，右键取消或拖动视角。生产图标左键排队，右键暂停或取消，Shift 批量生产。"
		deploy_btn.disabled = true
		return

	if sel.size() == 1:
		_refresh_single(world_ref, sel[0], title_lbl, detail_lbl, deploy_btn)
	else:
		_refresh_multi(world_ref, sel, title_lbl, detail_lbl, deploy_btn)

static func _refresh_single(world_ref: BattleWorld, e: EntityBase, title_lbl: Label, detail_lbl: Label, deploy_btn: Button) -> void:
	var team_tag: String = "中立" if e.team == GameData.Team.NEUTRAL else "己方" if e.team == 0 else ("盟友" if world_ref.allied(e.team, 0) else "敌方")
	var vet_tag: String = ""
	if e.vet_rank == 1:
		vet_tag = " [★ 老兵]"
	elif e.vet_rank >= 2:
		vet_tag = " [★★★ 精英]"
	title_lbl.text = "[%s] %s%s  %d/%d" % [team_tag, e.display_name, vet_tag, int(ceil(e.hp)), int(e.max_hp)]
	if not e.demolition.is_empty():
		var action := "派工程师拆除" if e.is_building() else "立即维修拆除"
		detail_lbl.text = "定时装置 %.1f 秒 · %s" % [e.demolition.left, action]
		deploy_btn.disabled = true
	elif e.is_unit():
		_refresh_unit(world_ref, e as Unit, detail_lbl, deploy_btn)
	else:
		_refresh_building(world_ref, e as Building, title_lbl, detail_lbl, deploy_btn)

	if e is Unit and e.team == GameData.Team.PLAYER:
		if e.order_mode == Unit.OrderMode.PATROL:
			title_lbl.text += " · 巡逻中" if e.orders.is_empty() else " · 到点后接续"
		elif e.order_mode == Unit.OrderMode.FOLLOW and is_instance_valid(e.leader):
			title_lbl.text += " · 跟随" + e.leader.display_name
		elif e.order_mode == Unit.OrderMode.BOARD and is_instance_valid(e.target_entity):
			title_lbl.text += " · 前往" + e.target_entity.display_name
		if not e.orders.is_empty(): title_lbl.text += " · 待执行 %d" % e.orders.size()
	if e.capacity > 0:
		title_lbl.text += "   %s %d/%d" % ["驻军" if e.is_building() else "搭载", e.passengers.size(), e.capacity]
		if e.team == GameData.Team.PLAYER or e.team == GameData.Team.NEUTRAL:
			var inbound := EntityBase.Logistics.incoming(e, GameData.Team.PLAYER).size()
			if inbound > 0: title_lbl.text += " · 在途 %d" % inbound
		if e.team == GameData.Team.PLAYER and e.capacity > 1 and not e.passengers.is_empty():
			var counts := {}
			for rider in e.passengers:
				var label: String = GameData.faction_item(GameData.UNITS[rider.id], rider.get("faction", e.faction), world_ref.team_state[0].country).name
				counts[label] = counts.get(label, 0) + 1
			var manifest := PackedStringArray()
			for label in counts: manifest.append("%s×%d" % [label, counts[label]])
			detail_lbl.text = "、".join(manifest) + " · 部署键卸载"

static func _refresh_unit(world_ref: BattleWorld, u: Unit, detail_lbl: Label, deploy_btn: Button) -> void:
	if u.controlled_unit != null:
		detail_lbl.text = "已接管%s · 部署键解除控制" % u.controlled_unit.display_name
	elif u.chrono_primed:
		detail_lbl.text = "时空冻结 · 再次命中将被抹除" if u.chrono_lock > 0.0 else "时空标记 %.1f 秒 · 再次命中将被抹除" % u.chrono_slow_timer
	elif u.chrono_lock > 0.0:
		detail_lbl.text = "时空冻结 · 解除后继续执行指令"
	elif u.controller != null:
		detail_lbl.text = "受心灵控制 · 离开控制者的视野距离后解除"
	elif u.is_parachuting():
		detail_lbl.text = "正在空降 · 着陆后执行指令"
	elif u.order_mode == Unit.OrderMode.SERVICE and is_instance_valid(u.target_entity):
		var working := u.position.distance_to(u.target_entity.position) <= EntityBase.Logistics.VEHICLE_RANGE
		detail_lbl.text = "%s%s · 目标耐久 %d%%" % ["正在维修" if working else "正在跟随", u.target_entity.display_name, ceili(u.target_entity.get_hp_ratio() * 100)]
	elif u.order_mode == Unit.OrderMode.SEEK_SERVICE and is_instance_valid(u.target_entity):
		var arrived := EntityBase.Logistics.at_facility(u.target_entity, u)
		var activity := "治疗中" if u.is_infantry else "维修中"
		if arrived and u.target_entity.entity_id != "depot" and u.target_entity.servicing_unit != u: activity = "入口排队中"
		detail_lbl.text = "%s%s · %s" % ["寄生待清除 · " if u.parasite_team >= 0 else "", u.target_entity.display_name, activity if arrived else "前往途中"]
	elif u.parasite_team >= 0:
		detail_lbl.text = "遭到恐怖机器人寄生 · 按 %s 后点击载具安排维修" % Profile.key_name(KEY_K)
	elif u.order_mode == Unit.OrderMode.CAPTURE_OR_REPAIR and is_instance_valid(u.target_entity):
		var action := "修复" if world_ref.allied(u.team, u.target_entity.team) else "占领"
		if u.entity_id == "spy": action = "渗透"
		detail_lbl.text = "前往%s%s" % [action, u.target_entity.display_name]
		if u.entity_id == "spy" and u.target_entity.entity_id == "tech_center":
			var blueprint: String = GameData.LAB_BLUEPRINTS[u.target_entity.faction]
			detail_lbl.text += " · 可解锁%s" % GameData.UNITS[blueprint].name
	elif u.entity_id == "spy":
		detail_lbl.text = "点选敌方地面步兵伪装" if u.disguise.is_empty() else "伪装为%s · 点选敌方电厂、雷达或生产设施渗透" % GameData.UNITS[u.disguise.id].name
	elif u.grip_left > 0.0:
		detail_lbl.text = "触手缠绕 · 航速下降"
	elif u._is_submerged:
		var exposed := u._fire_cd > 0.0 or u.sonar_mark > 0.0
		detail_lbl.text = ("暂时暴露" if exposed else "潜航中") + " · " + u.def_data.desc
	elif u.entity_id == "carrier":
		match world_ref.fx.sortie_phase(u):
			"air_strike": detail_lbl.text = "舰载机出击中 · 耐久 %d · 停止可召回" % world_ref.fx.planes[u].hp
			"air_return": detail_lbl.text = "舰载机返航中 · 耐久 %d · 等待回收" % world_ref.fx.planes[u].hp
			_: detail_lbl.text = u.def_data.desc
	elif u.order_mode == Unit.OrderMode.REPAIR_BRIDGE:
		detail_lbl.text = "正在前往断桥维修点"
	elif u.order_mode == Unit.OrderMode.CHARGE:
		var action := "协同射击" if world_ref.has_sufficient_power(u.team) else "供电"
		detail_lbl.text = "正在为线圈%s · 停止或移动可中断" % action if u.charging_in_range() else "正在前往线圈"
	elif u.is_repair_vehicle():
		detail_lbl.text = "左键指定受损载具 · Shift 追加维修 · 部署键卸客"
	elif u.entity_id == "ifv" and not u.passengers.is_empty():
		var rider_id: String = u.passengers[0].id
		var rider_name: String = str(GameData.UNITS[rider_id].get("name", rider_id))
		var pt: String = str(u.get_active_weapon().proj_type)
		var mount: String = "高射炮" if rider_id == "flak_trooper" else ("狙击枪" if (pt == "bullet" and rider_id == "sniper") else str(_WEAPON_NAMES[pt]))
		if rider_id == "guard_dog": mount += "、识破伪装"
		if rider_id == "spy": mount += "、视野+3"
		detail_lbl.text = "%s · %s · 部署键卸客" % [rider_name, mount]
	elif u._is_wing:
		var phase := ("待命" if u.ready_for_orders() else "停机补给") if u.landed else ("返航" if u.returning else "飞行中")
		detail_lbl.text = "%s · 续航 %d 秒 · %s" % [phase, u.fuel, "导弹就绪" if u._fire_cd <= 0.0 else ("装填 %.1f 秒" % u._fire_cd if u.landed else "已发射")]
		if not u.has_air_slot(): detail_lbl.text += " · 无可用机位"
		elif u.landed and not u.ready_for_orders() and not u.airfield.is_powered(): detail_lbl.text += " · 断电暂停"
		elif not u.landed and not u.returning: detail_lbl.text += " · 部署键返航"
	elif u.can_harvest:
		detail_lbl.text = "%s · 载矿 $%d / $%d" % [u.harvest_status(), u.cargo, u.harvest_capacity]
	elif u._is_desolator:
		detail_lbl.text = "辐射区已展开 · 移动收起" if u.deployed else "辐射射线 · 按部署键展开辐射区"
	elif u.entity_id == "gi":
		detail_lbl.text = "状态: %s  |  按部署键部署/收起沙袋阵地" % ("沙袋部署中 (+射程+护甲)" if u.deployed else "机动行军")
	elif u.entity_id == "mcv":
		detail_lbl.text = "再点车身或按部署键，在平坦空地展开建造厂"
	elif u.can_cloak:
		detail_lbl.text = "状态: %s  |  %s" % ["已伪装成松树 (静止隐蔽)" if u.cloaked else "未伪装 (静止1.25秒后伪装)", str(u.def_data.get("desc", ""))]
	elif u.can_chrono_blink:
		var cd_txt: String = "就绪" if u._blink_cd <= 0.0 else ("冷却 %.1f 秒" % u._blink_cd)
		detail_lbl.text = "时空闪现: %s  |  %s" % [cd_txt, str(u.def_data.get("desc", ""))]
	elif u.entity_id == "tanya":
		var c4_txt: String = "就绪" if u._fire_cd <= 0.0 else ("冷却 %.1f 秒" % u._fire_cd)
		detail_lbl.text = "C4 爆破: %s  |  %s" % [c4_txt, str(u.def_data.get("desc", ""))]
	else:
		detail_lbl.text = str(u.def_data.get("desc", ""))
	deploy_btn.disabled = u.team != GameData.Team.PLAYER or not u.deployment_available()

static func _refresh_building(world_ref: BattleWorld, b: Building, title_lbl: Label, detail_lbl: Label, deploy_btn: Button) -> void:
	detail_lbl.text = str(b.def_data.get("desc", ""))
	deploy_btn.disabled = b.team != 0 or (b.entity_id != "con_yard" and b.passengers.is_empty())
	if b.entity_id == "barracks" and b.team == 0 and not world_ref.team_state[0].stolen_plans.is_empty():
		var specialists := PackedStringArray()
		for id in world_ref.team_state[0].stolen_plans: specialists.append(GameData.UNITS[id].name)
		detail_lbl.text = "已获取蓝图 · " + "、".join(specialists)
	elif b._is_facility and b.team == 0:
		var operation := "治疗步兵" if b.entity_id == "hospital" else "维修载具并清除寄生"
		var status := "空闲 · 派伤员到入口" if b.entity_id == "hospital" else "空闲 · 派车辆到入口"
		if b.entity_id == "depot":
			operation = "防空对地导弹 · 范围维修"
			status = "范围内无受损载具"
		elif b.entity_id == "dock":
			operation = "舰船生产与维修"
			status = "空闲 · 派舰艇回港"
		if b.servicing_count > 0: status = "服务中 %d" % b.servicing_count
		detail_lbl.text = "%s · %s" % [operation, status]
	elif b.entity_id == "airstrip" and b.team == GameData.Team.PLAYER:
		deploy_btn.disabled = b.drop_left > 0
		detail_lbl.text = "空降准备中 · 还需 %d 秒" % ceili(b.drop_left) if b.drop_left > 0 else "空降就绪 · 按 %s 选择 %d 人落区" % [Profile.key_name(KEY_D), b.def_data.squad_size]
	elif b.entity_id == "refinery" and b.team == GameData.Team.PLAYER:
		var trucks := b.unload_queue()
		detail_lbl.text = "卸矿位空闲" if trucks.is_empty() else "正在卸矿 $%d · 排队 %d 辆" % [trucks[0].cargo, trucks.size() - 1]
	elif b.entity_id == "airfield" and b.team == 0:
		var radar := "雷达在线" if world_ref.is_radar_online(0) else "雷达离线"
		detail_lbl.text = "已分配机位 %d/%d · 排队 %d 架 · %s" % [world_ref.occupied_air_slots(b).size(), GameData.AIR_SLOTS, world_ref.get_item_queue_count(0, "wing"), radar + " · 可补给" if b.is_powered() else "断电暂停"]
		if b.offers_drop():
			deploy_btn.disabled = not b.drop_ready()
			if b.is_powered():
				detail_lbl.text += " · %s 空降" % Profile.key_name(KEY_D) if b.drop_ready() else " · 空降 %d 秒" % ceili(b.drop_remaining())
	elif b.team == GameData.Team.PLAYER and _POWERED_TECH.has(b.entity_id):
		detail_lbl.text = b.def_data.desc if b.is_powered() else "供电不足 · 功能暂停"
		if b.entity_id == "ore_purifier" and b.is_powered():
			detail_lbl.text = "卸矿增收 %d%% · 本队累计精炼加成 $%d" % [roundi(b.def_data.ore_bonus * 100), world_ref.team_state[0].stats.get("ore_bonus", 0)]
		if b.entity_id == "cloning_center" and b.is_powered(): detail_lbl.text = "每笔兵营订单额外复制一人 · 点击空地设置独立集结点"
		if b.entity_id == "sensor" and b.is_powered(): detail_lbl.text = "来袭目标点 %d · 橙色箭头指向目标位置" % world_ref.incoming_orders(b).size()
	elif b.entity_id == "tesla_coil" and b.team == 0:
		if not world_ref.has_sufficient_power(0):
			detail_lbl.text = "磁暴步兵正在供电" if b.is_powered() else "停电 · 选中磁暴步兵后点击线圈供电"
		elif b.charging_trooper() != null:
			detail_lbl.text = "已接入磁暴步兵 · 协同射击"
	elif b.entity_id == "con_yard": detail_lbl.text += "  ·  部署键收起基地"
	if b.team == GameData.Team.PLAYER and (b.supports_rally() or b.entity_id == "con_yard"):
		title_lbl.text += " · 主厂" if b.is_primary else " · 再点设为主厂"

static func _refresh_multi(world_ref: BattleWorld, sel: Array[EntityBase], title_lbl: Label, detail_lbl: Label, deploy_btn: Button) -> void:
	var counts: Dictionary = {}
	var has_deployable: bool = false
	var patrols := 0
	var followers := 0
	var boarding := 0
	for e in sel:
		counts[e.display_name] = int(counts.get(e.display_name, 0)) + 1
		if e.is_unit():
			var su := e as Unit
			match su.order_mode:
				Unit.OrderMode.PATROL: patrols += 1
				Unit.OrderMode.FOLLOW: followers += 1
				Unit.OrderMode.BOARD: boarding += 1
			if su.team == GameData.Team.PLAYER and su.deployment_available(): has_deployable = true
	var parts: Array[String] = []
	for k: String in counts:
		parts.append("%s x%d" % [k, int(counts[k])])
	title_lbl.text = "已选中 %d 个单位 · %s" % [sel.size(), BattleWorld.FORMATIONS[world_ref.formation]]
	if patrols: title_lbl.text += " · 巡逻 %d" % patrols
	if followers: title_lbl.text += " · 跟随 %d" % followers
	if boarding: title_lbl.text += " · 登乘 %d" % boarding
	detail_lbl.text = "  |  ".join(parts)
	deploy_btn.disabled = not has_deployable

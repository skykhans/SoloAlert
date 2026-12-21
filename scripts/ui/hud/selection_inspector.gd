class_name SelectionInspector
extends RefCounted
## Formats selection title, tactical status details, and deploy button state for BattleHUD.

const _WEAPON_NAMES := {
	"bullet": "SELECTION_GUN",
	"rocket": "SELECTION_MISSILE",
	"tesla": "SELECTION_ARC",
	"chrono_beam": "SELECTION_CHRONO",
	"charge": "SELECTION_DEMOLITION",
	"detonate": "SELECTION_DETONATE",
	"control": "SELECTION_CONTROL",
	"radiation": "SELECTION_RADIATION",
}
const _POWERED_TECH := {"sensor": true, "shroud_generator": true, "cloning_center": true, "ore_purifier": true}

static func assignment(u: Unit) -> String:
	var task := u.tr("TASK_" + Unit.OrderMode.keys()[u.order_mode])
	if u.returning: task = u.tr("TASK_RETURN")
	var target := u.target_entity
	if is_instance_valid(target) and target.is_alive and target.visible and not u.world_ref.allied(target.team, u.team) and u.world_ref.spotted(target, u.team):
		task += "  ▸  " + target.display_name
	if u._aw_valid:
		var duration := u._last_reload if u._last_reload > 0.0 else u._aw_cooldown * u._vet_cd_mult
		var loaded := clampi(floori(100.0 * (1.0 - u._fire_cd / duration)), 0, 100)
		task += u.tr("TASK_RELOAD") % loaded
	return task

static func refresh(world_ref: BattleWorld, title_lbl: Label, detail_lbl: Label, deploy_btn: Button) -> bool:
	var sel: Array[EntityBase] = []
	for e in world_ref.selected_entities:
		if is_instance_valid(e) and e.is_alive:
			sel.append(e)
	if sel.is_empty(): return false
	if sel.size() == 1:
		_refresh_single(world_ref, sel[0], title_lbl, detail_lbl, deploy_btn)
	else:
		_refresh_multi(world_ref, sel, title_lbl, detail_lbl, deploy_btn)
	return true

static func summary(world_ref: BattleWorld, e: EntityBase, hover := false) -> String:
	var team_tag: String = world_ref.tr("SELECTION_NEUTRAL") if e.team == GameData.Team.NEUTRAL else world_ref.tr("SELECTION_OWN") if e.team == 0 else (world_ref.tr("SELECTION_ALLY") if world_ref.allied(e.team, 0) else world_ref.tr("SELECTION_ENEMY"))
	var vet_tag: String = ""
	if e.vet_rank == 1:
		vet_tag = world_ref.tr("SELECTION_VETERAN")
	elif e.vet_rank >= 2:
		vet_tag = world_ref.tr("SELECTION_ELITE")
	if hover:
		if e.faction in GameData.FACTIONS: team_tag += " · " + GameData.FACTIONS[e.faction].short_name
		if vet_tag.is_empty() and e.can_gain_xp(): vet_tag = " · " + world_ref.tr("HUD_ROOKIE")
	return "[%s] %s%s  %d/%d" % [team_tag, e.display_name, vet_tag, int(ceil(e.hp)), int(e.max_hp)]

static func _refresh_single(world_ref: BattleWorld, e: EntityBase, title_lbl: Label, detail_lbl: Label, deploy_btn: Button) -> void:
	title_lbl.text = summary(world_ref, e)
	if not e.demolition.is_empty():
		var action := world_ref.tr("SELECTION_DEFUSE_ENGINEER") if e.is_building() else world_ref.tr("SELECTION_DEFUSE_REPAIR")
		detail_lbl.text = world_ref.tr("SELECTION_BOMB_TIMER") % [e.demolition.left, action]
		deploy_btn.disabled = true
	elif e.is_unit():
		_refresh_unit(world_ref, e as Unit, detail_lbl, deploy_btn)
	else:
		_refresh_building(world_ref, e as Building, title_lbl, detail_lbl, deploy_btn)

	if e is Unit and e.team == GameData.Team.PLAYER:
		if e.order_mode == Unit.OrderMode.PATROL:
			title_lbl.text += world_ref.tr("SELECTION_PATROL") if e.orders.is_empty() else world_ref.tr("SELECTION_CONTINUE")
		elif e.order_mode == Unit.OrderMode.FOLLOW and is_instance_valid(e.leader):
			title_lbl.text += world_ref.tr("SELECTION_FOLLOW") + e.leader.display_name
		elif e.order_mode == Unit.OrderMode.BOARD and is_instance_valid(e.target_entity):
			title_lbl.text += world_ref.tr("SELECTION_GOING") + e.target_entity.display_name
		if not e.orders.is_empty(): title_lbl.text += world_ref.tr("SELECTION_QUEUED") % e.orders.size()
	if e.capacity > 0:
		title_lbl.text += "   %s %d/%d" % [world_ref.tr("SELECTION_GARRISON") if e.is_building() else world_ref.tr("SELECTION_PASSENGERS"), e.passengers.size(), e.capacity]
		if e.team == GameData.Team.PLAYER or e.team == GameData.Team.NEUTRAL:
			var inbound := EntityBase.Logistics.incoming(e, GameData.Team.PLAYER).size()
			if inbound > 0: title_lbl.text += world_ref.tr("SELECTION_INBOUND") % inbound
		if e.team == GameData.Team.PLAYER and e.capacity > 1 and not e.passengers.is_empty():
			var counts := {}
			for rider in e.passengers:
				var label: String = GameData.faction_item(GameData.UNITS[rider.id], rider.get("faction", e.faction), world_ref.team_state[0].country).name
				counts[label] = counts.get(label, 0) + 1
			var manifest := PackedStringArray()
			for label in counts: manifest.append("%s×%d" % [label, counts[label]])
			var cargo := "、".join(manifest) + world_ref.tr("SELECTION_UNLOAD")
			detail_lbl.text = detail_lbl.text + "\n" + cargo if e is Unit and e._aw_is_air_strike and world_ref.fx.has_sortie(e) else cargo

static func _refresh_unit(world_ref: BattleWorld, u: Unit, detail_lbl: Label, deploy_btn: Button) -> void:
	if u.controlled_unit != null:
		detail_lbl.text = world_ref.tr("SELECTION_CONTROLLED") % u.controlled_unit.display_name
	elif u.chrono_primed:
		detail_lbl.text = world_ref.tr("SELECTION_FROZEN") if u.chrono_lock > 0.0 else world_ref.tr("SELECTION_MARKED") % u.chrono_slow_timer
	elif u.chrono_lock > 0.0:
		detail_lbl.text = world_ref.tr("SELECTION_THAW")
	elif u.controller != null:
		detail_lbl.text = world_ref.tr("SELECTION_MIND_CONTROL")
	elif u.is_parachuting():
		detail_lbl.text = world_ref.tr("SELECTION_PARACHUTE")
	elif u.order_mode == Unit.OrderMode.SERVICE and is_instance_valid(u.target_entity):
		var working := u.position.distance_to(u.target_entity.position) <= EntityBase.Logistics.VEHICLE_RANGE
		detail_lbl.text = world_ref.tr("SELECTION_SERVICE") % [world_ref.tr("SELECTION_REPAIR") if working else world_ref.tr("SELECTION_FOLLOW_TARGET"), u.target_entity.display_name, ceili(u.target_entity.get_hp_ratio() * 100)]
	elif u.order_mode == Unit.OrderMode.SEEK_SERVICE and is_instance_valid(u.target_entity):
		var arrived := EntityBase.Logistics.at_facility(u.target_entity, u)
		var activity := world_ref.tr("SELECTION_HEALING") if u.is_infantry else world_ref.tr("SELECTION_SERVICING")
		if arrived and u.target_entity.entity_id != "depot" and u.target_entity.servicing_unit != u: activity = world_ref.tr("SELECTION_WAITING")
		detail_lbl.text = "%s%s · %s" % [world_ref.tr("SELECTION_PARASITE") if u.parasite_team >= 0 else "", u.target_entity.display_name, activity if arrived else world_ref.tr("SELECTION_TRAVEL")]
	elif u.parasite_team >= 0:
		detail_lbl.text = world_ref.tr("SELECTION_PARASITE_HINT") % Profile.key_name(KEY_K)
	elif u.order_mode == Unit.OrderMode.CAPTURE_OR_REPAIR and is_instance_valid(u.target_entity):
		var action := world_ref.tr("SELECTION_FIX") if world_ref.allied(u.team, u.target_entity.team) else world_ref.tr("SELECTION_CAPTURE")
		if u.entity_id == "spy": action = world_ref.tr("SELECTION_INFILTRATE")
		detail_lbl.text = world_ref.tr("SELECTION_APPROACH") % [action, u.target_entity.display_name]
		if u.entity_id == "spy" and u.target_entity.entity_id == "tech_center":
			var blueprint: String = GameData.LAB_BLUEPRINTS[world_ref.get_team_faction(u.team)][u.target_entity.faction]
			detail_lbl.text += world_ref.tr("SELECTION_UNLOCK") % GameData.UNITS[blueprint].name
	elif u.entity_id == "spy":
		detail_lbl.text = world_ref.tr("SELECTION_DISGUISE_HINT") if u.disguise.is_empty() else world_ref.tr("SELECTION_DISGUISE") % GameData.UNITS[u.disguise.id].name
	elif u.grip_left > 0.0:
		detail_lbl.text = world_ref.tr("SELECTION_TANGLED")
	elif u._is_submerged:
		var exposed := u._fire_cd > 0.0 or u.sonar_mark > 0.0
		detail_lbl.text = (world_ref.tr("SELECTION_REVEALED") if exposed else world_ref.tr("SELECTION_SUBMERGED")) + " · " + u.def_data.desc
	elif u._aw_is_air_strike or (u._is_cutter and not u._depth_weapon.is_empty()):
		var airborne := world_ref.fx.planes.filter(func(p): return p.carrier == u).size()
		match world_ref.fx.sortie_phase(u):
			"air_patrol": detail_lbl.text = world_ref.tr("SELECTION_ASW_PATROL")
			"air_strike": detail_lbl.text = world_ref.tr("SELECTION_CARRIER_ATTACK") % airborne
			"air_return": detail_lbl.text = world_ref.tr("SELECTION_CARRIER_RETURN") % airborne
			_: detail_lbl.text = u.def_data.desc
	elif u.order_mode == Unit.OrderMode.REPAIR_BRIDGE:
		detail_lbl.text = world_ref.tr("SELECTION_BRIDGE")
	elif u.order_mode == Unit.OrderMode.CHARGE:
		var action := world_ref.tr("SELECTION_LINKED") if world_ref.has_sufficient_power(u.team) else world_ref.tr("SELECTION_POWER")
		detail_lbl.text = world_ref.tr("SELECTION_COIL") % action if u.charging_in_range() else world_ref.tr("SELECTION_COIL_MOVE")
	elif u.is_repair_vehicle():
		detail_lbl.text = world_ref.tr("SELECTION_SERVICE_HINT")
	elif u.entity_id == "ifv" and not u.passengers.is_empty():
		var rider_id: String = u.passengers[0].id
		var rider_name: String = str(GameData.UNITS[rider_id].get("name", rider_id))
		var pt: String = str(u.get_active_weapon().proj_type)
		var mount: String = world_ref.tr("SELECTION_FLAK") if rider_id == "flak_trooper" else (world_ref.tr("SELECTION_RIFLE") if (pt == "bullet" and rider_id == "sniper") else world_ref.tr(_WEAPON_NAMES[pt]))
		if rider_id == "guard_dog": mount += world_ref.tr("SELECTION_DETECTION")
		if rider_id == "spy": mount += world_ref.tr("SELECTION_SIGHT")
		detail_lbl.text = world_ref.tr("SELECTION_MOUNT") % [rider_name, mount]
	elif u._is_wing:
		var phase := (world_ref.tr("SELECTION_STANDBY") if u.ready_for_orders() else world_ref.tr("SELECTION_REFUEL")) if u.landed else (world_ref.tr("SELECTION_RETURN") if u.returning else world_ref.tr("SELECTION_STEALTH" if u.cloaked else "SELECTION_FLIGHT"))
		detail_lbl.text = world_ref.tr("SELECTION_FUEL") % [phase, u.fuel, world_ref.tr("SELECTION_ARMED") if u._fire_cd <= 0.0 else (world_ref.tr("SELECTION_RELOAD") % u._fire_cd if u.landed else world_ref.tr("SELECTION_FIRED"))]
		if not u.has_air_slot(): detail_lbl.text += world_ref.tr("SELECTION_NO_SLOT")
		elif u.landed and not u.ready_for_orders() and not u.airfield.is_powered(): detail_lbl.text += world_ref.tr("SELECTION_POWER_STOP")
		elif not u.landed and not u.returning: detail_lbl.text += world_ref.tr("SELECTION_RETURN_HINT")
	elif u.can_harvest:
		detail_lbl.text = world_ref.tr("SELECTION_CARGO") % [u.harvest_status(), u.cargo, u.harvest_capacity]
	elif u._is_desolator:
		detail_lbl.text = world_ref.tr("SELECTION_RADIATION_ACTIVE") if u.deployed else world_ref.tr("SELECTION_RADIATION_HINT")
	elif u.entity_id == "pla":
		detail_lbl.text = world_ref.tr("SELECTION_SQUAD_ACTIVE") if u.has_squad_support() else world_ref.tr("SELECTION_SQUAD_HINT")
	elif u.entity_id == "gi":
		detail_lbl.text = world_ref.tr("SELECTION_SANDBAGS") % (world_ref.tr("SELECTION_ENTRENCHED") if u.deployed else world_ref.tr("SELECTION_MARCHING"))
	elif u.entity_id == "mcv":
		detail_lbl.text = world_ref.tr("SELECTION_DEPLOY_HINT")
	elif u.can_cloak:
		detail_lbl.text = world_ref.tr("SELECTION_STATE") % [world_ref.tr("SELECTION_CAMOUFLAGED") if u.cloaked else world_ref.tr("SELECTION_VISIBLE"), str(u.def_data.get("desc", ""))]
	elif u.can_chrono_blink:
		var cd_txt: String = world_ref.tr("HUD_READY") if u._blink_cd <= 0.0 else (world_ref.tr("SELECTION_COOLDOWN") % u._blink_cd)
		detail_lbl.text = world_ref.tr("SELECTION_BLINK") % [cd_txt, str(u.def_data.get("desc", ""))]
	elif u.entity_id == "tanya":
		var c4_txt: String = world_ref.tr("HUD_READY") if u._fire_cd <= 0.0 else (world_ref.tr("SELECTION_COOLDOWN") % u._fire_cd)
		detail_lbl.text = world_ref.tr("SELECTION_C4") % [c4_txt, str(u.def_data.get("desc", ""))]
	else:
		detail_lbl.text = str(u.def_data.get("desc", ""))
	deploy_btn.disabled = u.team != GameData.Team.PLAYER or not u.deployment_available()

static func _refresh_building(world_ref: BattleWorld, b: Building, title_lbl: Label, detail_lbl: Label, deploy_btn: Button) -> void:
	detail_lbl.text = str(b.def_data.get("desc", ""))
	deploy_btn.disabled = b.team != 0 or (b.entity_id != "con_yard" and b.passengers.is_empty())
	if b.entity_id == "barracks" and b.team == 0 and not world_ref.team_state[0].stolen_plans.is_empty():
		var specialists := PackedStringArray()
		for id in world_ref.team_state[0].stolen_plans: specialists.append(GameData.UNITS[id].name)
		detail_lbl.text = world_ref.tr("SELECTION_BLUEPRINTS") + "、".join(specialists)
	elif b._is_facility and b.team == 0:
		var operation := world_ref.tr("SELECTION_HOSPITAL") if b.entity_id == "hospital" else world_ref.tr("SELECTION_WORKSHOP")
		var status := world_ref.tr("SELECTION_HOSPITAL_IDLE") if b.entity_id == "hospital" else world_ref.tr("SELECTION_WORKSHOP_IDLE")
		if b.entity_id == "depot":
			operation = world_ref.tr("SELECTION_OUTPOST")
			status = world_ref.tr("SELECTION_NO_DAMAGE")
		elif b.entity_id == "dock":
			operation = world_ref.tr("SELECTION_DOCK")
			status = world_ref.tr("SELECTION_DOCK_IDLE")
		if b.servicing_count > 0: status = world_ref.tr("SELECTION_SERVICE_COUNT") % b.servicing_count
		detail_lbl.text = "%s · %s" % [operation, status]
	elif b.entity_id == "airstrip" and b.team == GameData.Team.PLAYER:
		deploy_btn.disabled = b.drop_left > 0
		detail_lbl.text = world_ref.tr("SELECTION_DROP_TIMER") % ceili(b.drop_left) if b.drop_left > 0 else world_ref.tr("SELECTION_DROP_READY") % [Profile.key_name(KEY_D), b.def_data.squad_size]
	elif b.entity_id == "refinery" and b.team == GameData.Team.PLAYER:
		var trucks := b.unload_queue()
		detail_lbl.text = world_ref.tr("SELECTION_REFINERY_IDLE") if trucks.is_empty() else world_ref.tr("SELECTION_UNLOADING") % [trucks[0].cargo, trucks.size() - 1]
	elif b.entity_id in ["airfield", "air_base"] and b.team == 0:
		var radar := world_ref.tr("SELECTION_ONLINE") if world_ref.is_radar_online(0) else world_ref.tr("SELECTION_OFFLINE")
		detail_lbl.text = world_ref.tr("SELECTION_SLOTS") % [world_ref.occupied_air_slots(b).size(), GameData.AIR_SLOTS, world_ref.get_item_queue_count(0, "j20" if b.entity_id == "air_base" else "wing"), radar + world_ref.tr("SELECTION_SUPPLY") if b.is_powered() else world_ref.tr("SELECTION_NO_POWER")]
		if b.offers_drop():
			deploy_btn.disabled = not b.drop_ready()
			if b.is_powered():
				detail_lbl.text += world_ref.tr("SELECTION_DROP_KEY") % Profile.key_name(KEY_D) if b.drop_ready() else world_ref.tr("SELECTION_DROP_REMAINING") % ceili(b.drop_remaining())
	elif b.team == GameData.Team.PLAYER and _POWERED_TECH.has(b.entity_id):
		detail_lbl.text = b.def_data.desc if b.is_powered() else world_ref.tr("SELECTION_POWER_REQUIRED")
		if b.entity_id == "ore_purifier" and b.is_powered():
			detail_lbl.text = world_ref.tr("SELECTION_BONUS") % [roundi(b.def_data.ore_bonus * 100), world_ref.team_state[0].stats.get("ore_bonus", 0)]
		if b.entity_id == "cloning_center" and b.is_powered(): detail_lbl.text = world_ref.tr("SELECTION_CLONING")
		if b.entity_id == "sensor" and b.is_powered(): detail_lbl.text = world_ref.tr("SELECTION_SENSOR") % world_ref.incoming_orders(b).size()
	elif b.entity_id == "tesla_coil" and b.team == 0:
		if not world_ref.has_sufficient_power(0):
			detail_lbl.text = world_ref.tr("SELECTION_TESLA_ACTIVE") if b.is_powered() else world_ref.tr("SELECTION_TESLA_HINT")
		elif b.charging_trooper() != null:
			detail_lbl.text = world_ref.tr("SELECTION_TESLA_LINKED")
	elif b.entity_id == "con_yard" and b.team == 0:
		deploy_btn.disabled = not world_ref.rule_enabled("repack")
		detail_lbl.text += "\n" + world_ref.tr("BUILDING_REPACK_DISABLED" if deploy_btn.disabled else "SELECTION_REPACK")
	if b.team == GameData.Team.PLAYER and (b.supports_rally() or b.entity_id == "con_yard"):
		title_lbl.text += world_ref.tr("SELECTION_PRIMARY") if b.is_primary else world_ref.tr("SELECTION_PRIMARY_HINT")
		if b.entity_id != "cloning_center":
			var count := world_ref.count_building_type(0, b.entity_id, b.faction)
			detail_lbl.text += "\n" + world_ref.tr("SELECTION_PRODUCTION_SPEED") % [count, world_ref.production.production_speed(0, count)]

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
	title_lbl.text = world_ref.tr("SELECTION_GROUP") % [sel.size(), world_ref.tr(BattleWorld.FORMATIONS[world_ref.formation])]
	if patrols: title_lbl.text += world_ref.tr("SELECTION_PATROL_COUNT") % patrols
	if followers: title_lbl.text += world_ref.tr("SELECTION_FOLLOW_COUNT") % followers
	if boarding: title_lbl.text += world_ref.tr("SELECTION_BOARD_COUNT") % boarding
	detail_lbl.text = "  |  ".join(parts)
	deploy_btn.disabled = not has_deployable

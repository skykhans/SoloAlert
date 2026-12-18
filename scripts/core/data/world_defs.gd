extends RefCounted
## Shared world constants, factions, countries, armor multipliers, and map metadata.

const TILE_SIZE: int = 32
const MAP_WIDTH: int = 84
const MAP_HEIGHT: int = 84

const BUILD_RADIUS_TILES: int = 11
const ORE_UNIT_VALUE: int = 28
const GEM_UNIT_VALUE: int = 58
const SUPERWEAPON_COOLDOWN: float = 135.0
const SUPPORT_COOLDOWN: float = 75.0
const POWER_COOLDOWNS := {
	"weather_controller": SUPERWEAPON_COOLDOWN, "nuclear_silo": SUPERWEAPON_COOLDOWN,
	"chronosphere": SUPPORT_COOLDOWN, "iron_curtain": SUPPORT_COOLDOWN,
}

const COLORS := [Color("61b6ff"), Color("ff6658"), Color("7bde76"), Color("ffd055"), Color("dc90ff"), Color("62edd8"), Color("ff984c"), Color("ff9dc1"), Color("c0c6ce")]

enum Team {
	PLAYER = 0,
	ENEMY = 1,
	NEUTRAL = 8,
}

enum TileType {
	GRASS = 0,
	DIRT = 1,
	ROAD = 2,
	WATER = 3,
	BRIDGE = 4,
	CLIFF = 5,
	ORE = 6,
	GEM = 7,
	TREE = 8,
}

const COUNTRIES := {
	"allied": ["美国", "英国", "法国", "德国", "韩国"],
	"soviet": ["苏联", "伊拉克", "古巴", "利比亚"]
}
const AIR_SLOTS := 4
const LAB_BLUEPRINTS := {
	"allied": {"allied":"phase_ranger", "soviet":"pulse_scout"},
	"soviet": {"allied":"sky_lancer", "soviet":"arc_guard"},
}
const TRAINING_SITES := {"barracks": "步兵", "war_factory": "战车"}
const SABOTAGE_DURATION := 14.0
const VETERAN_XP := 350.0

const FACTIONS := {
	"allied": {
		"id": "allied",
		"name": "盟军 · 蓝鹰",
		"short_name": "盟军",
		"color": Color(0.22, 0.56, 0.98),
		"accent": Color(0.55, 0.82, 1.0),
		"desc": "高机动与光棱科技，大兵可部署沙袋，拥有幻影/光棱坦克与闪电风暴。",
	},
	"soviet": {
		"id": "soviet",
		"name": "苏军 · 红星",
		"short_name": "苏军",
		"color": Color(0.92, 0.22, 0.22),
		"accent": Color(1.0, 0.56, 0.36),
		"desc": "重装火力与磁暴科技，拥有V3远程火箭、磁暴线圈、天启坦克与战术核弹。",
	},
}

const ARMOR_MULTIPLIERS := {
	"bullet": {"light": 1.25, "medium": 0.45, "heavy": 0.18, "building": 0.25},
	"rocket": {"light": 0.65, "medium": 1.15, "heavy": 1.25, "building": 1.20},
	"cannon": {"light": 0.55, "medium": 1.00, "heavy": 1.05, "building": 1.00},
	"siege":  {"light": 1.00, "medium": 1.10, "heavy": 1.10, "building": 1.65},
	"prism":  {"light": 1.15, "medium": 1.15, "heavy": 1.05, "building": 1.25},
	"tesla":  {"light": 1.50, "medium": 1.20, "heavy": 1.10, "building": 0.90},
	"chrono": {"light": 1.20, "medium": 1.20, "heavy": 1.15, "building": 1.00},
	"c4":     {"light": 0.00, "medium": 0.00, "heavy": 0.00, "building": 10.0},
}

# Meadow, exposed soil, offshore water, coastal shelf. Also used by the radar.
const LANDSCAPES := {
	"coral_sea": [Color("568345"), Color("ba945b"), Color("0b3856"), Color("2aa697")],
	"polar_sound": [Color("94a5a7"), Color("726e69"), Color("172d4e"), Color("4c97b3")],
	"split_coast": [Color("596c33"), Color("94734c"), Color("0d344e"), Color("267b83")],
	"tidal_bay": [Color("547848"), Color("aa8e61"), Color("103d4b"), Color("499784")],
	"ring_road": [Color("75733e"), Color("966244"), Color("224555"), Color("42797e")],
	"twin_bridges": [Color("507040"), Color("93764e"), Color("1b4557"), Color("437e80")],
	"ore_valley": [Color("aa824e"), Color("7e452e"), Color("16445c"), Color("3b7b82")],
	"iron_fortress": [Color("576359"), Color("716356"), Color("1d344c"), Color("527983")],
}

const MAPS := [
	{"id": "coral_sea", "name": "珊瑚列岛 (Coral Sea)", "desc": "八座岛屿环绕开阔外海。沿岸设厂，舰队可从中央海域直航或绕岛包抄。"},
	{"id": "polar_sound", "name": "极地水道 (Polar Sound)", "desc": "东西两岸隔海相望。中央岛链分隔航线，抢占机场与宝石矿可控制中路。"},
	{"id": "split_coast", "name": "断潮海峡 (Split Coast)", "desc": "两岸没有陆路。沿海建造船厂，用运输艇将部队送上对岸。"},
	{"id": "ring_road", "name": "环山公路 (Ring Road)", "desc": "环线公路连接四角矿区，穿过山口可直抵中心宝石矿。"},
	{"id": "tidal_bay", "name": "潮汐湾 (Tidal Bay)", "desc": "南北两岸隔海相望，岸边船厂可生产舰船和两栖运输艇。西侧陆桥连接两岸。"},
	{
		"id": "twin_bridges",
		"name": "双桥对峙 (Twin Bridges)",
		"desc": "中央河流与两座钢铁大桥分割战场，中路高价值宝石矿引发激烈争夺。",
	},
	{
		"id": "ore_valley",
		"name": "矿谷决战 (Ore Valley)",
		"desc": "开阔的盆地地形与丰富外围金矿，适合大规模坦克集群会战。",
	},
	{
		"id": "iron_fortress",
		"name": "铁幕要塞 (Iron Fortress)",
		"desc": "多条山地峡谷与中央高地矿区，天然关隘易守难攻。",
	},
]

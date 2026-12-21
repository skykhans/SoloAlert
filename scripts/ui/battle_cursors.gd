extends RefCounted
## Battlefield tools use the yard's steel, painted panels and yellow crane trim.

const STEEL := ["fff8dd", "ced2cc", "858f98", "434854"]
const BLUE := ["b4e3fe", "6398df", "31558f", "162949"]
const GOLD := ["fff4af", "ffc44b", "d98617", "714213"]
const GREEN := ["e2ffc0", "84eb79", "32ad59", "155234"]
const RED := ["ffd6a0", "fd6750", "d13122", "701d18"]
const CYAN := ["c9faff", "68dfea", "3694af", "104759"]
const BOLT := '<circle r="1.35" fill="#242936"/><circle cy="-0.4" r="0.78" fill="#ded8b7"/>'
const HUB := '<circle cx="16" cy="16" r="2.5" fill="#191d24"/><circle cx="16" cy="16" r="1.4" fill="url(#paint)"/>'

# The recessed edge, top bevel and shadow are identical across all silhouettes.
static func plate(path: String, paint := "metal") -> String:
	return ('<g stroke-linejoin="round"><path d="%s" transform="translate(0 1)" stroke="#141821" stroke-width="3"/>' % path
		+ '<path d="%s" stroke="#25252a" stroke-width="2.5"/>' % path
		+ '<path d="%s" fill="url(#%s)" stroke="#fff4cc" stroke-opacity="0.62" stroke-width="0.8"/></g>' % [path, paint])

static func inset(path: String, paint := "paint") -> String:
	return '<path d="%s" fill="url(#%s)" stroke="#242b35" stroke-width="1" stroke-linejoin="round"/>' % [path, paint]

static func bolt(x: int, y: int) -> String:
	return '<g transform="translate(%d %d)">' % [x, y] + BOLT + '</g>'

static func finish(id: String, tones: Array) -> String:
	return ('<linearGradient id="%s" x1="0%%" y1="0%%" x2="35%%" y2="100%%">' % id
		+ '<stop offset="0" stop-color="#%s"/><stop offset="0.4" stop-color="#%s"/><stop offset="0.52" stop-color="#%s"/><stop offset="1" stop-color="#%s"/>' % tones
		+ '</linearGradient>')

static func icon(body: String, paint: Array) -> ImageTexture:
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><defs>'
	svg += finish("metal", STEEL) + finish("trim", GOLD) + finish("paint", paint) + '</defs>' + body + '</svg>'
	var image := Image.new()
	image.load_svg_from_string(svg, 3.0)
	image.resize(32, 32, Image.INTERPOLATE_LANCZOS)
	return ImageTexture.create_from_image(image)

static func pointer() -> ImageTexture:
	return icon(plate("M2 2L26 15 16 17 21 26 15 29 10 19 3 26Z")
		+ inset("M5 7L20 14 12 15 6 20Z") + inset("M12 18L15 17 19 25 16 26Z", "trim")
		+ bolt(9, 13), BLUE)

static func hand() -> ImageTexture:
	return icon(plate("M9 18V4L11 2H13L15 4V11L18 10 20 12 23 11 25 14H28V20L25 25V29H11V26L3 17 5 14Z")
		+ inset("M10 17L14 19 24 18 22 24H14Z") + inset("M11 25H25V29H11Z", "trim")
		+ '<path d="M10 8H14M10 11H14M15 11V16M20 12V17M24 14V18M15 25L13 29M21 25L19 29" stroke="#31353b" stroke-width="1.4"/>'
		+ bolt(17, 21), BLUE)

static func move(step := 0) -> ImageTexture:
	var body := HUB
	for angle in [0, 90, 180, 270]:
		body += '<g transform="rotate(%d 16 16) translate(%d %d)">' % [angle, step, step] + plate("M3 3L13 5 10 8 14 12 12 14 8 10 5 13Z", "paint")
		body += '<path d="M5 5L10 6 6 10Z" fill="#e6ffa8"/><path d="M10 12L12 10" stroke="#384453" stroke-width="1.6"/></g>'
	return icon(body, GREEN)

static func sight(paint: Array, ring := true, step := 0) -> ImageTexture:
	var body := ""
	if ring:
		body = '<circle cx="16" cy="16" r="%s" fill="none" stroke="#18191d" stroke-width="6"/>' % (10.5 - step)
		body += '<circle cx="16" cy="16" r="%s" fill="none" stroke="url(#paint)" stroke-width="3.6"/>' % (10.5 - step)
	body += plate("M14 2H18V9L16 11 14 9ZM14 29H18V23L16 21 14 23ZM2 14H9L11 16 9 18H2ZM30 14H23L21 16 23 18H30Z")
	return icon(body + (HUB if ring else ""), paint)

static func blocked() -> ImageTexture:
	return icon('<circle cx="16" cy="16" r="11.5" stroke="#1b1d21" stroke-width="7.5" fill="none"/>'
		+ '<circle cx="16" cy="16" r="11.5" stroke="url(#paint)" stroke-width="5" fill="none"/>'
		+ plate("M6 10L10 6 26 22 22 26Z", "paint") + bolt(9, 9) + bolt(23, 23), RED)

static func scroll_icons() -> Array[Texture2D]:
	var icons: Array[Texture2D] = []
	var arrow := plate("M30 16L16 4V10H4L8 16 4 22H16V28Z") + inset("M27 16L18 8V24Z")
	arrow += inset("M7 12H16V20H7L10 16Z", "trim") + '<path d="M10 12L14 20M14 12L16 16" stroke="#342f27" stroke-width="2"/>' + bolt(21, 16)
	for i in 8:
		icons.append(icon('<g transform="rotate(%d 16 16)">' % (45 * i) + arrow + '</g>', BLUE))
	return icons

static func repair(disabled: bool, angle := 0) -> ImageTexture:
	var body := plate("M4 4L5 11 10 12 13 8 10 2C16 2 20 8 18 13L29 23Q31 30 24 29L12 18C5 20 0 11 4 4Z")
	body += inset("M13 17L17 14 28 24 24 28Z", "trim") + bolt(25, 25)
	body += '<path d="M16 20L20 17M19 23L23 20" stroke="#3a3630" stroke-width="2"/>'
	if disabled:
		body += '<circle cx="23" cy="23" r="7" fill="url(#paint)" stroke="#191921" stroke-width="2"/><path d="M20 20L26 26M26 20L20 26" stroke="#fff4d7" stroke-width="2"/>'
	return icon('<g transform="rotate(%d 8 7)">' % angle + body + '</g>', RED)

static func yard() -> ImageTexture:
	return icon(plate("M2 15L16 8 30 15V20L16 28 2 20Z") + inset("M2 15L16 22 30 15V20L16 28 2 20Z")
		+ plate("M13 2H19V10H24L16 18 8 10H13Z", "trim") + bolt(7, 20) + bolt(25, 20), BLUE)

static func sale() -> ImageTexture:
	return icon(plate("M14 3H18V6H23L26 9V12H21L20 10H12V13L23 16 25 18V23L22 26H18V29H14V26H9L6 23V20H11L12 22H20V19L9 16 7 14V9L10 6H14Z", "trim") + bolt(10, 11) + bolt(22, 21), GOLD)

static var arrows := scroll_icons()
static var aim := sight(STEEL, false)
static var patrol := icon(plate("M2 11L12 3V8H25L21 14H12V17ZM30 21L20 29V24H7L11 18H20V15Z", "paint") + bolt(9, 11) + bolt(23, 21), GREEN)
static var follow := icon(plate("M4 10L16 3 28 10V16L16 10 4 16ZM4 22L16 15 28 22V28L16 22 4 28Z", "paint") + bolt(16, 7) + bolt(16, 19), CYAN)
static var force_fire := sight(GOLD)
static var sell := sale()
static var wrench := repair(false)
static var wrenches := [wrench, repair(false, 4), repair(false, 7), repair(false, 4)]
static var movements := [move(), move(1), move(2), move(1)]
static var targets := [sight(RED), sight(RED, true, 1), sight(RED, true, 2), sight(RED, true, 1)]
static var blocked_wrench := repair(true)
static var shapes := {
	Input.CURSOR_ARROW: [pointer(), Vector2(2, 2)],
	Input.CURSOR_POINTING_HAND: [hand(), Vector2(11, 2)],
	Input.CURSOR_CAN_DROP: [yard(), Vector2(16, 14)],
	Input.CURSOR_MOVE: [movements[0], Vector2(16, 16)],
	Input.CURSOR_FORBIDDEN: [blocked(), Vector2(16, 16)],
	Input.CURSOR_CROSS: [targets[0], Vector2(16, 16)],
	Input.CURSOR_DRAG: [follow, Vector2(16, 16)],
}

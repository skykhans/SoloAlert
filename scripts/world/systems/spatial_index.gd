class_name SpatialIndex
extends RefCounted
## Flat-grid spatial acceleration structure with per-bucket alliance bitmasks for O(1) updates and fast scans.

const BUCKET_SIZE: float = 64.0
const INV_BUCKET: float = 1.0 / 64.0
const UnitMovement := preload("res://scripts/world/entities/unit_movement.gd")
const GRID_W: int = int(BattleMap.LARGE * BattleMap.TS / BUCKET_SIZE)
const GRID_H: int = GRID_W

var buckets: Dictionary = {} # Vector2i -> Array (out-of-bounds cells only; in-bounds live in `grid`)
var grid: Array = [] # size GRID_W * GRID_H; entries are Array or null
var side_mask: Array = [] # bit (1 << side) per bucket (Array = pass-by-ref, zero copy on read)
var _bucket_radius := PackedFloat64Array()
var building_rows := PackedInt32Array()
var b_grid: Array = [] # size GRID_W * GRID_H; entries are Array[Building] or null
var max_unit_radius: float = 0.0
var max_building_radius: float = 0.0
var _oob_count: int = 0

func _init() -> void:
	grid.resize(GRID_W * GRID_H)
	side_mask.resize(GRID_W * GRID_H)
	_bucket_radius.resize(GRID_W * GRID_H)
	side_mask.fill(0)
	b_grid.resize(GRID_W * GRID_H)
	building_rows.resize(GRID_H)

func clear() -> void:
	buckets.clear()
	grid.fill(null)
	side_mask.fill(0)
	b_grid.fill(null)
	building_rows.fill(0)
	max_unit_radius = 0.0
	max_building_radius = 0.0
	_oob_count = 0

func index_building(b: Building) -> void:
	if b._b_bucket >= 0:
		return
	var cx: int = clampi(floori(b.position.x * INV_BUCKET), 0, GRID_W - 1)
	var cy: int = clampi(floori(b.position.y * INV_BUCKET), 0, GRID_H - 1)
	var gi: int = cy * GRID_W + cx
	var arr = b_grid[gi]
	if arr == null:
		arr = []
		b_grid[gi] = arr
		building_rows[cy] += 1
	b._b_bucket = gi
	b._b_bucket_idx = arr.size()
	arr.append(b)
	if b.radius > max_building_radius:
		max_building_radius = b.radius

func remove_building(b: Building) -> void:
	var gi: int = b._b_bucket
	if gi < 0:
		return
	var arr = b_grid[gi]
	if arr != null:
		var idx: int = b._b_bucket_idx
		var last_idx: int = arr.size() - 1
		if idx >= 0 and idx <= last_idx and arr[idx] == b:
			if idx != last_idx:
				var swapped: Building = arr[last_idx]
				arr[idx] = swapped
				swapped._b_bucket_idx = idx
			arr.pop_back()
		else:
			arr.erase(b)
		if arr.is_empty():
			b_grid[gi] = null
			building_rows[gi / GRID_W] -= 1
	b._b_bucket = -1
	b._b_bucket_idx = -1

static func _side_bit(side: int) -> int:
	return (1 << side) if (side >= 0 and side < 30) else (1 << 30)

func _refresh_bucket(gi: int, arr: Array) -> void:
	var m: int = 0
	var largest := 0.0
	for o: Unit in arr:
		largest = maxf(largest, o.radius)
		var s: int = o._side
		m |= (1 << s) if (s >= 0 and s < 30) else (1 << 30)
	side_mask[gi] = m
	_bucket_radius[gi] = largest

func refresh_unit_side(u: Unit) -> void:
	if u._bucket_idx < 0:
		return
	var bk: Vector2i = u.bucket
	if bk.x >= 0 and bk.x < GRID_W and bk.y >= 0 and bk.y < GRID_H:
		var gi := bk.y * GRID_W + bk.x
		var arr = grid[gi]
		if arr != null:
			_refresh_bucket(gi, arr)

func index_unit(u: Unit) -> void:
	var upos: Vector2 = u.position
	var cx: int = floori(upos.x * INV_BUCKET)
	var cy: int = floori(upos.y * INV_BUCKET)
	var old_b: Vector2i = u.bucket
	if cx == old_b.x and cy == old_b.y:
		return

	# O(1) swap-remove from previous bucket
	if u._bucket_idx >= 0:
		var old_in_bounds := old_b.x >= 0 and old_b.x < GRID_W and old_b.y >= 0 and old_b.y < GRID_H
		var old_gi := old_b.y * GRID_W + old_b.x
		var old_arr: Array = grid[old_gi] if old_in_bounds else buckets.get(old_b)
		if old_arr != null:
			var idx: int = u._bucket_idx
			var last_idx: int = old_arr.size() - 1
			if idx >= 0 and idx <= last_idx and old_arr[idx] == u:
				if idx != last_idx:
					var swapped: Unit = old_arr[last_idx]
					old_arr[idx] = swapped
					swapped._bucket_idx = idx
				old_arr.pop_back()
			else:
				old_arr.erase(u)
			if old_arr.is_empty():
				if old_in_bounds:
					grid[old_gi] = null
					side_mask[old_gi] = 0
				else:
					buckets.erase(old_b)
			elif old_in_bounds:
				_refresh_bucket(old_gi, old_arr)
			if not old_in_bounds:
				_oob_count -= 1

	# O(1) append into new bucket
	var new_key := Vector2i(cx, cy)
	u.bucket = new_key
	if cx >= 0 and cx < GRID_W and cy >= 0 and cy < GRID_H:
		var gi := cy * GRID_W + cx
		var arr = grid[gi]
		if arr == null:
			arr = []
			grid[gi] = arr
			_bucket_radius[gi] = u.radius
		else:
			_bucket_radius[gi] = maxf(_bucket_radius[gi], u.radius)
		u._bucket_idx = arr.size()
		arr.append(u)
		var s: int = u._side
		side_mask[gi] |= (1 << s) if (s >= 0 and s < 30) else (1 << 30)
	else:
		var arr = buckets.get(new_key)
		if arr == null:
			arr = []
			buckets[new_key] = arr
		u._bucket_idx = arr.size()
		arr.append(u)
		_oob_count += 1

func remove_unit(u: Unit) -> void:
	if u._bucket_idx < 0:
		return
	var old_b: Vector2i = u.bucket
	var old_in_bounds := old_b.x >= 0 and old_b.x < GRID_W and old_b.y >= 0 and old_b.y < GRID_H
	var old_gi := old_b.y * GRID_W + old_b.x
	var old_arr: Array = grid[old_gi] if old_in_bounds else buckets.get(old_b)
	if old_arr != null:
		var idx: int = u._bucket_idx
		var last_idx: int = old_arr.size() - 1
		if idx >= 0 and idx <= last_idx and old_arr[idx] == u:
			if idx != last_idx:
				var swapped: Unit = old_arr[last_idx]
				old_arr[idx] = swapped
				swapped._bucket_idx = idx
			old_arr.pop_back()
		else:
			old_arr.erase(u)
		if old_arr.is_empty():
			if old_in_bounds:
				grid[old_gi] = null
				side_mask[old_gi] = 0
			else:
				buckets.erase(old_b)
		elif old_in_bounds:
			_refresh_bucket(old_gi, old_arr)
	if not old_in_bounds:
		_oob_count -= 1
	u.bucket = Vector2i.MIN
	u._bucket_idx = -1

# Broad phase only. Callers still check exact distance and movement layer.
func nearby_units(pos: Vector2, radius: float) -> Array[Unit]:
	var lo_x: int = floori((pos.x - radius) * INV_BUCKET)
	var lo_y: int = floori((pos.y - radius) * INV_BUCKET)
	var hi_x: int = floori((pos.x + radius) * INV_BUCKET)
	var hi_y: int = floori((pos.y + radius) * INV_BUCKET)
	var nearby: Array[Unit] = []
	var gx0 := maxi(0, lo_x)
	var gy0 := maxi(0, lo_y)
	var gx1 := mini(GRID_W - 1, hi_x)
	var gy1 := mini(GRID_H - 1, hi_y)
	for y in range(gy0, gy1 + 1):
		var row := y * GRID_W
		for x in range(gx0, gx1 + 1):
			var arr = grid[row + x]
			if arr != null:
				nearby.append_array(arr)
	if _oob_count > 0:
		for y in range(lo_y, hi_y + 1):
			for x in range(lo_x, hi_x + 1):
				if x >= 0 and x < GRID_W and y >= 0 and y < GRID_H:
					continue
				var key := Vector2i(x, y)
				if buckets.has(key):
					nearby.append_array(buckets[key])
	return nearby

func query_rect(rect: Rect2, out: Array[Unit], pad: float = 0.0) -> void:
	out.clear()
	var lo_x: int = floori((rect.position.x - pad) * INV_BUCKET)
	var lo_y: int = floori((rect.position.y - pad) * INV_BUCKET)
	var hi_x: int = floori((rect.end.x + pad) * INV_BUCKET)
	var hi_y: int = floori((rect.end.y + pad) * INV_BUCKET)
	var gx0 := maxi(0, lo_x)
	var gy0 := maxi(0, lo_y)
	var gx1 := mini(GRID_W - 1, hi_x)
	var gy1 := mini(GRID_H - 1, hi_y)
	for y in range(gy0, gy1 + 1):
		var row := y * GRID_W
		for x in range(gx0, gx1 + 1):
			var arr = grid[row + x]
			if arr != null:
				out.append_array(arr)
	if _oob_count > 0:
		for y in range(lo_y, hi_y + 1):
			for x in range(lo_x, hi_x + 1):
				if x >= 0 and x < GRID_W and y >= 0 and y < GRID_H:
					continue
				var key := Vector2i(x, y)
				if buckets.has(key):
					out.append_array(buckets[key])

func query_buildings_rect(rect: Rect2, out: Array[Building], pad: float = 0.0) -> void:
	out.clear()
	var gx0 := maxi(0, floori((rect.position.x - pad) * INV_BUCKET))
	var gy0 := maxi(0, floori((rect.position.y - pad) * INV_BUCKET))
	var gx1 := mini(GRID_W - 1, floori((rect.end.x + pad) * INV_BUCKET))
	var gy1 := mini(GRID_H - 1, floori((rect.end.y + pad) * INV_BUCKET))
	for y in range(gy0, gy1 + 1):
		if building_rows[y] == 0:
			continue
		var row := y * GRID_W
		for x in range(gx0, gx1 + 1):
			var arr = b_grid[row + x]
			if arr != null:
				out.append_array(arr)

func compute_separation_force(u: Unit, forward := Vector2.ZERO) -> Vector2:
	var upos: Vector2 = u.position
	var ux: float = upos.x
	var uy: float = upos.y
	var ur: float = u.radius
	var uair: bool = u.is_air
	var search_r: float = (ur + max_unit_radius) * 1.1
	var x0: int = maxi(0, floori((ux - search_r) * INV_BUCKET))
	var y0: int = maxi(0, floori((uy - search_r) * INV_BUCKET))
	var x1: int = mini(GRID_W - 1, floori((ux + search_r) * INV_BUCKET))
	var y1: int = mini(GRID_H - 1, floori((uy + search_r) * INV_BUCKET))
	var force := Vector2.ZERO

	var ur_pad: float = ur * 1.1
	for y in range(y0, y1 + 1):
		var row := y * GRID_W
		var by0: float = y * BUCKET_SIZE
		var dy := uy - clampf(uy, by0, by0 + BUCKET_SIZE)
		var dy2 := dy * dy
		for x in range(x0, x1 + 1):
			var gi := row + x
			var arr = grid[gi]
			if arr == null: continue
			# A distant carrier must not expand every infantry encounter to ship size.
			var bx0: float = x * BUCKET_SIZE
			var dx := ux - clampf(ux, bx0, bx0 + BUCKET_SIZE)
			var reach: float = ur_pad + _bucket_radius[gi] * 1.1
			if dx * dx + dy2 >= reach * reach: continue
			for other: Unit in arr:
				if other == u or other.is_air != uair or not other.is_alive:
					continue
				var offset := upos - other.position
				var check_r: float = ur_pad + other.radius * 1.1
				var d2 := offset.length_squared()
				if d2 >= check_r * check_r:
					continue
				if forward != Vector2.ZERO and other.team == u.team and other.idle_at_post():
					UnitMovement.yield_lane(other, forward, -offset)
				if d2 <= 0.01:
					force.x += 1.0 if u.get_instance_id() < other.get_instance_id() else -1.0
				else:
					var d: float = sqrt(d2)
					var inv: float = (check_r - d) / (check_r * d)
					force += offset * inv
	return force

extends RefCounted
## 根据原始路线生成本次移动的连续折线，原始路线仍供选路和索敌使用。

const LOOKAHEAD := 4
const FOOT_CLEARANCE := 4.0
const CORNER_TRIM := 6.0
const MOUNTAIN_CORNER_TRIM := 12.0
const NARROW_CLEARANCE := 2.0
const CURVE_STEPS := 5

var points := PackedVector2Array()
var reached_indices := PackedInt32Array()
var _grid: RefCounted


func _init(grid: RefCounted, start: Vector2, route: PackedVector2Array) -> void:
	_grid = grid
	if route.is_empty():
		return
	var anchors := PackedVector2Array([start])
	var indices := PackedInt32Array()
	var first := 0
	while first < route.size():
		var chosen := _shortcut(anchors[-1], route, first)
		anchors.append(route[chosen])
		indices.append(chosen + 1)
		first = chosen + 1
	_align_mountain_anchors(anchors)

	for index in range(1, anchors.size() - 1):
		var corner := anchors[index]
		var curve := _rounded_corner(anchors[index - 1], corner, anchors[index + 1])
		if curve.is_empty():
			_append(corner, indices[index - 1])
			continue
		for point in curve:
			_append(point, -1)
		reached_indices[-1] = indices[index - 1]
	_append(anchors[-1], indices[-1])


func _align_mountain_anchors(anchors: PackedVector2Array) -> void:
	# 把格心折线拉向相邻路段，可见转角仍受路幅和岩角净空限制。
	for _pass in 2:
		for index in range(1, anchors.size() - 1):
			var corner := anchors[index]
			var cell: Vector2i = _grid.world_to_cell(corner)
			var band: int = _grid.mountain_smoothing_band(cell)
			if band == 0 or band == 3 or _is_stair(band):
				continue
			var cost: float = _grid.smoothing_cost(cell)
			var previous := anchors[index - 1]
			var next := anchors[index + 1]
			if not _same_surface(_grid.world_to_cell(previous), cost, band) or not _same_surface(_grid.world_to_cell(next), cost, band):
				continue
			var narrow := _is_narrow(band)
			var trim := NARROW_CLEARANCE if narrow else FOOT_CLEARANCE
			var center: Vector2 = _grid.cell_center(cell)
			var extent := Vector2.ONE * (GridMapModel.CELL_SIZE * 0.5 - trim)
			var projection := Geometry2D.get_closest_point_to_segment(corner, previous, next)
			var inset := projection.clamp(center - extent, center + extent)
			var candidate := corner.move_toward(inset, 6.0 if narrow else 13.0)
			if candidate.is_equal_approx(corner):
				continue
			if _segment_clear(previous, candidate, cost, band) and _segment_clear(candidate, next, cost, band):
				anchors[index] = candidate


func _append(point: Vector2, reached: int) -> void:
	points.append(point)
	reached_indices.append(reached)


func _shortcut(start: Vector2, route: PackedVector2Array, first: int) -> int:
	var cell: Vector2i = _grid.world_to_cell(start)
	var band: int = _grid.mountain_smoothing_band(cell)
	var cost: float = _grid.smoothing_cost(cell)
	if not is_finite(cost) or _is_stair(band):
		return first
	var limit := first
	while limit < mini(first + LOOKAHEAD, route.size()):
		if not _same_surface(_grid.world_to_cell(route[limit]), cost, band):
			break
		limit += 1
	for candidate in range(limit - 1, first, -1):
		if _segment_clear(start, route[candidate], cost, band):
			return candidate
	return first


func _rounded_corner(previous: Vector2, corner: Vector2, next: Vector2) -> PackedVector2Array:
	var cell: Vector2i = _grid.world_to_cell(corner)
	var band: int = _grid.mountain_smoothing_band(cell)
	var cost: float = _grid.smoothing_cost(cell)
	if not is_finite(cost) or _is_stair(band):
		return PackedVector2Array()
	if band == 0 and (
		not _same_surface(_grid.world_to_cell(previous), cost, band)
		or not _same_surface(_grid.world_to_cell(next), cost, band)
	):
		return PackedVector2Array()
	var incoming := corner - previous
	var outgoing := next - corner
	var trim_limit := MOUNTAIN_CORNER_TRIM if band != 0 else CORNER_TRIM
	var trim := minf(trim_limit, minf(incoming.length(), outgoing.length()) * 0.45)
	if trim < 0.1:
		return PackedVector2Array()
	var alignment := incoming.normalized().dot(outgoing.normalized())
	if alignment > 0.999 or alignment < -0.95:
		return PackedVector2Array()

	# 二次曲线在两端分别与原路线相切，实际步进按短段长度扣减。
	var entry := corner - incoming.normalized() * trim
	var exit := corner + outgoing.normalized() * trim
	var curve := PackedVector2Array([entry])
	for index in range(1, CURVE_STEPS + 1):
		var t := float(index) / CURVE_STEPS
		var point := entry.lerp(corner, t).lerp(corner.lerp(exit, t), t)
		if not _segment_clear(curve[-1], point, cost, band):
			return PackedVector2Array()
		curve.append(point)
	return curve


func _same_surface(cell: Vector2i, cost: float, band: int) -> bool:
	return _grid.mountain_smoothing_band(cell) == band and _grid.smoothing_cost(cell) == cost


func _is_stair(band: int) -> bool:
	return band >= 10 and band < 100


func _is_narrow(band: int) -> bool:
	return band == 2 or _is_stair(band)


func _segment_clear(start: Vector2, finish: Vector2, cost: float, band: int = 0) -> bool:
	var clearance := NARROW_CLEARANCE if _is_narrow(band) else FOOT_CLEARANCE
	var padding := Vector2.ONE * clearance
	var min_cell: Vector2i = _grid.world_to_cell(start.min(finish) - padding)
	var max_cell: Vector2i = _grid.world_to_cell(start.max(finish) + padding)
	for y in range(min_cell.y, max_cell.y + 1):
		for x in range(min_cell.x, max_cell.x + 1):
			var cell := Vector2i(x, y)
			if _same_surface(cell, cost, band):
				continue
			# 扩张阻挡格后做连续线段相交，格角和短暂擦边也会被拦住。
			var cell_box := Rect2(Vector2(cell) * GridMapModel.CELL_SIZE, Vector2.ONE * GridMapModel.CELL_SIZE)
			if _segment_hits_box(start, finish, cell_box.grow(clearance)):
				return false
	return _grid.can_move_segment(start, finish)


func _segment_hits_box(start: Vector2, finish: Vector2, box: Rect2) -> bool:
	var enter := 0.0
	var leave := 1.0
	var delta := finish - start
	for axis in range(2):
		if is_zero_approx(delta[axis]):
			if start[axis] < box.position[axis] or start[axis] > box.end[axis]:
				return false
			continue
		var a := (box.position[axis] - start[axis]) / delta[axis]
		var b := (box.end[axis] - start[axis]) / delta[axis]
		enter = maxf(enter, minf(a, b))
		leave = minf(leave, maxf(a, b))
	return enter <= leave

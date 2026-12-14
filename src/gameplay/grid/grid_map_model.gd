class_name GridMapModel
extends RefCounted

signal navigation_cells_changed(cells: Array[Vector2i])

const Definition = preload("res://src/gameplay/grid/map_definition.gd")
const CELL_SIZE: float = Definition.CELL_SIZE
const GRID_SIZE := Definition.GRID_SIZE
const MAP_BOUNDS := Rect2(Vector2.ZERO, Vector2(GRID_SIZE) * CELL_SIZE)
const BASE_NAVIGATION := {"level": 0, "stair": -1, "ends": []}

var grid_size: Vector2i = GRID_SIZE
var _cells: Array[Dictionary] = []
var _static_occupants: Dictionary = {}
var _occupant_cells: Dictionary = {}
var _resource_sites: Dictionary = {}
var _construction_rows := PackedStringArray()
var revision: int = 0
var _navigation: Dictionary = {}
var _platform_floor: Dictionary[Vector2i, bool] = {}
var _valley_lane: Dictionary[Vector2i, bool] = {}
var _valley_links: Dictionary[Vector4i, bool] = {}
var _navigation_footpoints: Dictionary[Vector2i, Vector2] = {}
var _navigation_barriers: Dictionary[Vector2i, Array] = {}
var _mountain_owners: Dictionary[Vector2i, int] = {}
var _mountain_approaches: Dictionary[Vector2i, int] = {}
var _mountain_smoothing: Dictionary[Vector2i, int] = {}
var _mountain_crossings: Dictionary[Vector4i, bool] = {}
var _mountain_stair_crossings: Dictionary[Vector4i, bool] = {}
var _independent_platforms: Dictionary[int, Array] = {}


func set_navigation_cell(cell: Vector2i, level: int, stair: int = -1, ends: Array = []) -> void:
	var levels: Array[int] = []
	for end in ends:
		levels.append(int(end))
	_navigation[cell] = {"level": level, "stair": stair, "ends": levels}
	_mark_navigation_changed([cell])


func navigation_data(cell: Vector2i) -> Dictionary:
	return _navigation.get(cell, BASE_NAVIGATION)

func navigation_overrides() -> Array:
	return _navigation.keys() + _platform_floor.keys() + _valley_lane.keys() + _navigation_barriers.keys() + _mountain_owners.keys()


func configure_mountain_travel(data: Dictionary) -> void:
	var road := {}
	for pair: Array in data.road_cells:
		var cell := Vector2i(pair[0], pair[1])
		road[cell] = true
		_mountain_smoothing[cell] = 1
	var entrances := {}
	for pair: Array in data.entrances:
		entrances[Vector2i(pair[0], pair[1])] = true
	for index in data.platforms.size():
		var platform: Dictionary = data.platforms[index]
		var id: int = int(index) + 1
		var independent_cells: Array[Vector2i] = []
		for pair: Array in platform.cells:
			var cell := Vector2i(pair[0], pair[1])
			_mountain_owners[cell] = id
			if not platform.connected:
				independent_cells.append(cell)
			if not road.has(cell):
				_mountain_smoothing[cell] = 100 + id
				if entrances.has(cell):
					_mountain_smoothing[cell] = 3
				elif platform.connected:
					_mountain_approaches[cell] = id
		if not independent_cells.is_empty():
			_independent_platforms[id] = independent_cells
	for cell: Vector2i in _navigation:
		var stair: int = _navigation[cell].stair
		if stair >= 0:
			_mountain_smoothing[cell] = 10 + stair
	for cell: Vector2i in _valley_lane:
		_mountain_smoothing[cell] = 2
	_register_crossings(data.boundary_steps, _mountain_crossings)
	_register_crossings(data.get("stair_steps", []), _mountain_stair_crossings)
	var feet := PackedVector2Array()
	for point: Array in data.road_footpoints:
		feet.append(Vector2(point[0], point[1]))
	set_navigation_footpoints(feet)
	var changed: Array[Vector2i] = []
	changed.assign(_mountain_owners.keys())
	_mark_navigation_changed(changed)


func _register_crossings(pairs: Array, crossings: Dictionary[Vector4i, bool]) -> void:
	for pair: Array in pairs:
		var a := Vector2i(pair[0][0], pair[0][1])
		var b := Vector2i(pair[1][0], pair[1][1])
		crossings[Vector4i(a.x, a.y, b.x, b.y)] = true
		crossings[Vector4i(b.x, b.y, a.x, a.y)] = true


func independent_platform(cell: Vector2i) -> int:
	var id: int = _mountain_owners.get(cell, 0)
	return id if _independent_platforms.has(id) else 0


func independent_platform_cells(id: int) -> Array:
	return _independent_platforms.get(id, [])


func mountain_approach_platform(cell: Vector2i) -> int:
	return _mountain_approaches.get(cell, 0)


func mountain_smoothing_band(cell: Vector2i) -> int:
	return _mountain_smoothing.get(cell, 0)


func can_plan_step(from: Vector2i, to: Vector2i) -> bool:
	if not can_step(from, to):
		return false
	var a := mountain_approach_platform(from)
	var b := mountain_approach_platform(to)
	if a != 0 and b != 0 and a != b:
		return false
	if from.x == to.x or from.y == to.y:
		return true
	# 斜行的两侧必须同属当前路线阶段，避免在道路间切进接近区。
	var across_x := mountain_approach_platform(Vector2i(to.x, from.y))
	var across_y := mountain_approach_platform(Vector2i(from.x, to.y))
	if a == b:
		return across_x == a and across_y == a
	return across_x in [a, b] and across_y in [a, b]


func block_navigation_edges(edges: Array) -> void:
	var changed: Array[Vector2i] = []
	for edge: Array in edges:
		var a := Vector2i(edge[0][0], edge[0][1])
		var b := Vector2i(edge[1][0], edge[1][1])
		var offset := (b - a).abs()
		if not is_inside(a) or not is_inside(b) or offset.x + offset.y != 1:
			continue
		var from_a: Array = _navigation_barriers.get_or_add(a, [])
		if b in from_a:
			continue
		from_a.append(b)
		var from_b: Array = _navigation_barriers.get_or_add(b, [])
		from_b.append(a)
		changed.append(a)
		changed.append(b)
	if not changed.is_empty():
		_mark_navigation_changed(changed)


func set_valley_lane(
	cells: Array[Vector2i], footpoints: PackedVector2Array = PackedVector2Array(), links: Array = []
) -> void:
	_valley_lane.clear()

	_valley_links.clear()
	for index in cells.size():
		# 谷底末端接回中路，侧面只开放关卡登记的连接边。
		_valley_lane[cells[index]] = index == cells.size() - 1
	for link: Array in links:
		var a := Vector2i(link[0][0], link[0][1])
		var b := Vector2i(link[1][0], link[1][1])
		_valley_links[Vector4i(a.x, a.y, b.x, b.y)] = true
		_valley_links[Vector4i(b.x, b.y, a.x, a.y)] = true
	_mark_navigation_changed(cells)
	set_navigation_footpoints(footpoints)


func set_navigation_footpoints(points: PackedVector2Array) -> void:
	var cells: Array[Vector2i] = []
	for point in points:
		var cell := world_to_cell(point)
		if is_walkable(cell):
			_navigation_footpoints[cell] = point
			cells.append(cell)
	if not cells.is_empty():
		_mark_navigation_changed(cells)


func enable_platform_floor(cells: Array[Vector2i], entries: Array[Vector2i]) -> void:
	var changed: Array[Vector2i] = []
	var floor_cells := cells.duplicate()
	for entry in entries:
		if entry not in floor_cells:
			floor_cells.append(entry)
	for cell in floor_cells:
		if not is_inside(cell):
			continue
		var data: Dictionary = _cells[_index(cell)]
		if data.terrain_type not in [&"road", &"mountain_grass"]:
			continue
		# 平台只能从原山路或已核对的入口踏面出入，建造权仍由建设分区控制。
		_platform_floor[cell] = data.terrain_type == &"road" or cell in entries
		data.walkable = true
		data.movement_cost = 1.0
		changed.append(cell)
	if not changed.is_empty():
		_mark_navigation_changed(changed)


func navigation_weights() -> PackedFloat64Array:
	var weights := PackedFloat64Array()
	weights.resize(_cells.size())
	for index in range(_cells.size()):
		var data: Dictionary = _cells[index]
		if data.walkable:
			weights[index] = maxf(1.0, float(data.movement_cost))
	for cell: Vector2i in _static_occupants:
		weights[_index(cell)] = 0.0
	return weights


func _mark_navigation_changed(cells: Array[Vector2i]) -> void:
	revision += 1
	navigation_cells_changed.emit(cells)


func can_step(from: Vector2i, to: Vector2i) -> bool:
	if is_solid(from) or is_solid(to) or absi(from.x-to.x)>1 or absi(from.y-to.y)>1:
		return false
	if from.x != to.x and from.y != to.y:
		# 斜行的两个正交分解也须合法，不能切过岩角或跨越平台入口。
		return can_step(from, Vector2i(from.x,to.y)) and can_step(Vector2i(from.x,to.y),to) and can_step(from,Vector2i(to.x,from.y)) and can_step(Vector2i(to.x,from.y),to)
	if _navigation_barriers.has(from) and to in _navigation_barriers[from]:
		return false
	if _valley_lane.has(from) != _valley_lane.has(to):
		var is_link := _valley_links.has(Vector4i(from.x, from.y, to.x, to.y))
		if not is_link and not _valley_lane.get(from, false) and not _valley_lane.get(to, false):
			return false
	var from_platform: int = _mountain_owners.get(from, 0)
	var to_platform: int = _mountain_owners.get(to, 0)
	if from_platform != to_platform and not _mountain_crossings.has(Vector4i(from.x, from.y, to.x, to.y)):
		return false
	if _platform_floor.has(from) != _platform_floor.has(to):
		if not _platform_floor.get(from, false) and not _platform_floor.get(to, false):
			return false
	var a := navigation_data(from)
	var b := navigation_data(to)
	if a.stair >= 0 and b.stair >= 0:
		return a.stair == b.stair
	if a.stair != b.stair and not _mountain_stair_crossings.is_empty():
		if not _mountain_stair_crossings.has(Vector4i(from.x, from.y, to.x, to.y)):
			return false
	if a.stair >= 0:
		return b.level in a.ends
	if b.stair >= 0:
		return a.level in b.ends
	return a.level == b.level


func _init(size: Vector2i = GRID_SIZE) -> void:
	grid_size = size
	_cells.resize(grid_size.x * grid_size.y)
	for index in range(_cells.size()):
		_cells[index] = _make_cell(&"grass", true, true, 1.0)


func world_to_cell(world_position: Vector2) -> Vector2i:
	return Vector2i(floori(world_position.x / CELL_SIZE), floori(world_position.y / CELL_SIZE))


func cell_center(cell: Vector2i) -> Vector2:
	return (Vector2(cell) + Vector2(0.5, 0.5)) * CELL_SIZE


func navigation_point(cell: Vector2i) -> Vector2:
	return _navigation_footpoints.get(cell, cell_center(cell))


func is_inside(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < grid_size.x and cell.y < grid_size.y


func snap_footprint_center(world_position: Vector2, footprint: Vector2i) -> Vector2:
	var safe_size := Vector2i(maxi(1, footprint.x), maxi(1, footprint.y))
	var half_size := Vector2(safe_size) * 0.5
	var top_left := Vector2i(
		roundi(world_position.x / CELL_SIZE - half_size.x),
		roundi(world_position.y / CELL_SIZE - half_size.y)
	)
	return (Vector2(top_left) + half_size) * CELL_SIZE


func footprint_cells(world_center: Vector2, footprint: Vector2i) -> Array[Vector2i]:
	var safe_size := Vector2i(maxi(1, footprint.x), maxi(1, footprint.y))
	var snapped_center := snap_footprint_center(world_center, safe_size)
	var top_left := Vector2i(
		roundi(snapped_center.x / CELL_SIZE - float(safe_size.x) * 0.5),
		roundi(snapped_center.y / CELL_SIZE - float(safe_size.y) * 0.5)
	)
	var result: Array[Vector2i] = []
	for y in range(safe_size.y):
		for x in range(safe_size.x):
			result.append(top_left + Vector2i(x, y))
	return result


func cell_data(cell: Vector2i) -> Dictionary:
	if not is_inside(cell):
		return {}
	return _cells[_index(cell)].duplicate()


func is_walkable(cell: Vector2i) -> bool:
	return is_inside(cell) and bool(_cells[_index(cell)].walkable)


func is_solid(cell: Vector2i) -> bool:
	return not is_walkable(cell) or _static_occupants.has(cell)


func smoothing_cost(cell: Vector2i) -> float:
	if mountain_smoothing_band(cell) == 0:
		return flat_movement_cost(cell)
	if is_solid(cell):
		return INF
	return float(_cells[_index(cell)].movement_cost)


func flat_movement_cost(cell: Vector2i) -> float:
	if is_solid(cell) or _navigation.has(cell) or _valley_lane.has(cell):
		return INF
	if _platform_floor.has(cell) or _navigation_footpoints.has(cell) or _navigation_barriers.has(cell):
		return INF
	var data := _cells[_index(cell)]
	if data.elevation != 0 or data.terrain_type not in [&"grass", &"road"]:
		return INF
	return float(data.movement_cost)


func can_move_segment(start: Vector2, finish: Vector2) -> bool:
	var cell := world_to_cell(start)
	var end_cell := world_to_cell(finish)
	if cell == end_cell:
		return not is_solid(cell)

	var delta := finish - start
	var direction := (end_cell - cell).sign()
	# 按交点顺序走格，正中格角时按对角边校验两侧净通路。
	var boundary := Vector2(cell + Vector2i(int(direction.x > 0), int(direction.y > 0))) * CELL_SIZE
	var tx := (boundary.x - start.x) / delta.x if direction.x != 0 else INF
	var ty := (boundary.y - start.y) / delta.y if direction.y != 0 else INF
	var stride_x := CELL_SIZE / absf(delta.x) if direction.x != 0 else INF
	var stride_y := CELL_SIZE / absf(delta.y) if direction.y != 0 else INF
	while cell != end_cell:
		var next := cell
		var corner := is_equal_approx(tx, ty)
		var crosses_x_first := tx < ty
		if crosses_x_first or corner:
			next.x += direction.x
			tx = INF if next.x == end_cell.x else tx + stride_x
		if not crosses_x_first or corner:
			next.y += direction.y
			ty = INF if next.y == end_cell.y else ty + stride_y
		if not can_step(cell, next):
			return false
		cell = next
	return true


func interaction_clear(from: Vector2, target: Vector2) -> bool:
	# 停距允许站在建筑外围，但不能隔着岩壁、水域或树林完成交互。
	var steps := maxi(1,ceili(from.distance_to(target)/(CELL_SIZE*0.25)))
	for index in range(steps+1):
		var cell := world_to_cell(from.lerp(target,float(index)/steps))
		if not is_inside(cell) or _cells[_index(cell)].terrain_type in [&"cliff",&"water",&"forest",&"boundary"]:
			return false
	return true


func attack_clear(from: Vector2, target: Vector2) -> bool:
	if not interaction_clear(from, target):
		return false
	var target_id: StringName = _static_occupants.get(world_to_cell(target), &"")
	var previous := world_to_cell(from)
	var steps := maxi(1, ceili(from.distance_to(target) / (CELL_SIZE * 0.25)))
	for index in range(1, steps + 1):
		var cell := world_to_cell(from.lerp(target, float(index) / steps))
		if cell == previous:
			continue
		var occupant: StringName = _static_occupants.get(cell, &"")
		if not occupant.is_empty() and occupant != target_id:
			return false
		if occupant.is_empty() and not can_step(previous, cell):
			return false
		previous = cell
	return true


func has_work_access(center: Vector2, footprint: Vector2i, radius: float = 60.0) -> bool:
	var occupied := footprint_cells(center,footprint)
	var mountain := false
	for cell in occupied:
		mountain = mountain or cell_data(cell).get("terrain_type") == &"mountain_grass" or _navigation.has(cell)
	if not mountain:
		return true
	var origin := world_to_cell(center)
	var reach := ceili(radius/CELL_SIZE)+1
	for y in range(origin.y-reach,origin.y+reach+1):
		for x in range(origin.x-reach,origin.x+reach+1):
			var cell := Vector2i(x,y)
			var point := cell_center(cell)
			if cell not in occupied and not is_solid(cell) and point.distance_to(center)<=radius and interaction_clear(point,center):
				return true
	return false


func set_terrain_rect(
	world_rect: Rect2,
	terrain_type: StringName,
	walkable: bool,
	buildable: bool,
	movement_cost: float
) -> void:
	var changed: Array[Vector2i] = []
	for y in range(grid_size.y):
		for x in range(grid_size.x):
			var cell := Vector2i(x, y)
			if world_rect.has_point(cell_center(cell)):
				_cells[_index(cell)] = _make_cell(terrain_type, walkable, buildable, movement_cost)
				changed.append(cell)
	_mark_navigation_changed(changed)


func set_terrain_cells(
	cells: Array[Vector2i],
	terrain_type: StringName,
	walkable: bool,
	buildable: bool,
	movement_cost: float,
	elevation: int = 0
) -> void:
	var changed: Array[Vector2i] = []
	for cell in cells:
		if not is_inside(cell):
			continue
		var data := _make_cell(terrain_type, walkable, buildable, movement_cost)
		data.elevation = elevation
		_cells[_index(cell)] = data
		changed.append(cell)
	if not changed.is_empty():
		_mark_navigation_changed(changed)


func cells_of_type(terrain_type: StringName) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for y in range(grid_size.y):
		for x in range(grid_size.x):
			var cell := Vector2i(x, y)
			if StringName(_cells[_index(cell)].terrain_type) == terrain_type:
				result.append(cell)
	return result


func register_resource_site(
	site_id: StringName,
	site_type: StringName,
	world_position: Vector2,
	footprint: Vector2i = Vector2i(2, 2)
) -> void:
	var center := snap_footprint_center(world_position, footprint)
	var cells := footprint_cells(center, footprint)
	_resource_sites[site_id] = {
		"site_type": site_type,
		"center": center,
		"footprint": footprint,
		"cells": cells,
	}
	for cell in cells:
		if not is_inside(cell):
			continue
		var data := _cells[_index(cell)].duplicate()
		data.terrain_type = &"resource"
		data.walkable = false
		data.buildable = false
		data.movement_cost = INF
		data.resource_site_id = site_id
		_cells[_index(cell)] = data
	_mark_navigation_changed(cells)


func resource_site_center(site_id: StringName) -> Vector2:
	if not _resource_sites.has(site_id):
		return Vector2.INF
	return _resource_sites[site_id].center


func resource_site_type(site_id: StringName) -> StringName:
	if not _resource_sites.has(site_id):
		return &""
	return _resource_sites[site_id].site_type


func set_construction_rows(rows: PackedStringArray) -> void:
	_construction_rows = rows


func is_platform_footprint(world_center: Vector2, footprint: Vector2i) -> bool:
	if _construction_rows.is_empty() or not world_center.is_finite():
		return false
	for cell in footprint_cells(world_center, footprint):
		if not is_inside(cell) or _construction_rows[cell.y][cell.x] != "p":
			return false
	return true


func construction_region_error(
	world_center: Vector2, footprint: Vector2i, fallback: String = ""
) -> String:
	if _construction_rows.is_empty():
		return fallback
	if not world_center.is_finite():
		return "找不到有效的建筑落点。"
	for cell in footprint_cells(world_center, footprint):
		if not is_inside(cell):
			return "建筑的全部占地必须位于建设区内。"
		match _construction_rows[cell.y][cell.x]:
			"l", "p":
				continue
			"b":
				return "沙滩需要专用建筑。"
			"w":
				return "水面需要专用建筑。"
			_:
				return "建筑的全部占地必须位于建设区内。"
	return fallback


func can_place(
	world_center: Vector2,
	footprint: Vector2i,
	resource_site_id: StringName = &""
) -> bool:
	if not world_center.is_finite() or not construction_region_error(world_center, footprint).is_empty():
		return false
	var cells := footprint_cells(world_center, footprint)
	if cells.is_empty():
		return false
	if not resource_site_id.is_empty():
		if not _resource_sites.has(resource_site_id):
			return false
		var site: Dictionary = _resource_sites[resource_site_id]
		if Vector2i(site.footprint) != footprint or site.cells != cells:
			return false
	for cell in cells:
		if not is_inside(cell) or _static_occupants.has(cell):
			return false
		var data: Dictionary = _cells[_index(cell)]
		if resource_site_id.is_empty():
			if not bool(data.buildable):
				return false
		elif StringName(data.resource_site_id) != resource_site_id:
			return false
	return true


func occupy(
	occupant_id: StringName,
	world_center: Vector2,
	footprint: Vector2i,
	resource_site_id: StringName = &""
) -> bool:
	if occupant_id.is_empty() or not can_place(world_center, footprint, resource_site_id):
		return false
	release(occupant_id)
	var cells := footprint_cells(world_center, footprint)
	_occupant_cells[occupant_id] = cells
	for cell in cells:
		_static_occupants[cell] = occupant_id
	_mark_navigation_changed(cells)
	return true


func release(occupant_id: StringName) -> void:
	if not _occupant_cells.has(occupant_id):
		return
	var cells: Array[Vector2i] = _occupant_cells[occupant_id]
	for cell in cells:
		if _static_occupants.get(cell, &"") == occupant_id:
			_static_occupants.erase(cell)
	_occupant_cells.erase(occupant_id)
	_mark_navigation_changed(cells)


func clear_occupancy() -> void:
	var changed: Array[Vector2i] = []
	changed.assign(_static_occupants.keys())
	_static_occupants.clear()
	_occupant_cells.clear()
	_mark_navigation_changed(changed)


func copy_without_occupants_at(positions: Array[Vector2]) -> RefCounted:
	# 只供封路时判断破障方向；实际移动始终读取原网格。
	var result := GridMapModel.new(Vector2i.ZERO)
	result.grid_size = grid_size
	result._cells = _cells.duplicate(true)
	result._navigation = _navigation.duplicate(true)
	result._platform_floor = _platform_floor.duplicate()
	result._valley_lane = _valley_lane.duplicate()
	result._valley_links = _valley_links.duplicate()
	result._navigation_footpoints = _navigation_footpoints.duplicate()
	result._navigation_barriers = _navigation_barriers.duplicate(true)
	result._mountain_owners = _mountain_owners.duplicate()
	result._mountain_approaches = _mountain_approaches.duplicate()
	result._mountain_smoothing = _mountain_smoothing.duplicate()
	result._mountain_crossings = _mountain_crossings.duplicate()
	result._mountain_stair_crossings = _mountain_stair_crossings.duplicate()
	result._independent_platforms = _independent_platforms.duplicate(true)
	result._resource_sites = _resource_sites.duplicate(true)
	result._construction_rows = _construction_rows
	result._static_occupants = _static_occupants.duplicate()
	result._occupant_cells = _occupant_cells.duplicate(true)
	for point in positions:
		var occupant: StringName = _static_occupants.get(world_to_cell(point), &"")
		if not occupant.is_empty(): result.release(occupant)
	result.revision = revision
	return result


func occupied_cells_for(occupant_id: StringName) -> Array[Vector2i]:
	if not _occupant_cells.has(occupant_id):
		return []
	var result: Array[Vector2i] = []
	result.assign(_occupant_cells[occupant_id])
	return result


func _index(cell: Vector2i) -> int:
	return cell.y * grid_size.x + cell.x


func _make_cell(
	terrain_type: StringName,
	walkable: bool,
	buildable: bool,
	movement_cost: float
) -> Dictionary:
	return {
		"terrain_type": terrain_type,
		"walkable": walkable,
		"buildable": buildable,
		"movement_cost": movement_cost,
		"elevation": 0,
		"resource_site_id": &"",
	}

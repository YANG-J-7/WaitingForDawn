class_name TerrainMapData
extends RefCounted
## 权威格由人工地形标注离线生成，图层显隐不影响地形判定。
const Definition = preload("res://src/gameplay/grid/map_definition.gd")
const SHORE_MOVEMENT_COST: float = 1.2

static func apply_to(grid: RefCounted, runtime: RefCounted = null) -> void:
	var groups: Dictionary = (runtime.compiled if runtime != null else Definition.data()).get("cells", {})
	for terrain_type in [&"cliff", &"water", &"forest", &"boundary", &"road", &"ramp"]:
		var cells: Array[Vector2i] = []
		for cell in groups.get(String(terrain_type), []):
			cells.append(Vector2i(cell[0], cell[1]))
		var walkable: bool = terrain_type in [&"road", &"ramp"]
		grid.set_terrain_cells(cells, terrain_type, walkable, terrain_type == &"road", 1.0 if walkable else INF)
	_apply_mountain_navigation(grid, runtime)
	var shores: Array[Vector2i] = []
	var seen := {}
	for water_cell in grid.cells_of_type(&"water"):
		for offset in [Vector2i(-1,-1),Vector2i(0,-1),Vector2i(1,-1),Vector2i(-1,0),Vector2i(1,0),Vector2i(-1,1),Vector2i(0,1),Vector2i(1,1)]:
			var next: Vector2i = water_cell + offset
			if grid.is_inside(next) and grid.is_walkable(next) and not seen.has(next) and grid.cell_data(next).terrain_type in [&"grass", &"road"]:
				seen[next] = true
				shores.append(next)
	grid.set_terrain_cells(shores, &"shore", true, false, SHORE_MOVEMENT_COST)
	if runtime != null:
		_apply_platform_corrections(grid, runtime.construction_rows)
		grid.set_construction_rows(runtime.construction_rows)
		if runtime.navigation_patch.is_empty():
			_apply_walkable_platform(
				grid, runtime.construction_rows, runtime.definition.walkable_platform_outline,
				runtime.definition.walkable_platform_entries
			)
		else:
			_apply_approved_routes(grid, runtime)


static func _apply_approved_routes(grid: RefCounted, runtime: RefCounted) -> void:
	var data: Dictionary = runtime.navigation_patch
	for cell in _route_cells(data.corridor_cells):
		var ground: Dictionary = grid.cell_data(cell)
		if ground.terrain_type in [&"cliff", &"mountain_grass"]:
			var single: Array[Vector2i] = [cell]
			grid.set_terrain_cells(single, &"road", true, ground.buildable, 1.0)
	grid.set_valley_lane(_route_cells(data.valley_lane), runtime.definition.valley_footpoints, data.get("valley_links", []))
	var floor_cells: Array[Vector2i] = []
	var rows: PackedStringArray = runtime.construction_rows
	for y in rows.size():
		for x in rows[y].length():
			if rows[y][x] == "p":
				floor_cells.append(Vector2i(x, y))
	var entrances := _route_cells(data.platform_entries)
	for entry: Vector2 in runtime.definition.walkable_platform_entries:
		entrances.append(Vector2i(entry))
	grid.enable_platform_floor(floor_cells, entrances)
	var west_slope := PackedVector2Array()
	for point: Array in data.get("west_slope_footpoints", []):
		west_slope.append(Vector2(point[0], point[1]))
	grid.set_navigation_footpoints(west_slope)
	_apply_mountain_footpoints(grid, data)
	if not runtime.mountain_travel.is_empty():
		grid.configure_mountain_travel(runtime.mountain_travel)


static func _apply_mountain_footpoints(grid: RefCounted, data: Dictionary) -> void:
	# 开放台面后再按可见岩面、坡肩和踏面确定局部走法。
	var rocks := _route_cells(data.get("mountain_rock_cells", []))
	if not rocks.is_empty():
		grid.set_terrain_cells(rocks, &"cliff", false, false, INF)
	grid.block_navigation_edges(data.get("mountain_blocked_edges", []))
	var landings := _route_cells(data.get("stair_landings", []))
	if not landings.is_empty():
		grid.set_terrain_cells(landings, &"road", true, false, 1.0)
		for cell in landings:
			grid.set_navigation_cell(cell, 0)
	for stair: Dictionary in data.get("stair_treads", []):
		var treads := _route_cells(stair.cells)
		grid.set_terrain_cells(treads, &"ramp", true, false, 1.0)
		for cell in treads:
			grid.set_navigation_cell(cell, int(stair.level), int(stair.index), stair.ends)
	var marks := PackedVector2Array()
	for point: Array in data.get("mountain_footpoints", []):
		marks.append(Vector2(point[0], point[1]))
	grid.set_navigation_footpoints(marks)


static func _route_cells(pairs: Array) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for pair: Array in pairs:
		cells.append(Vector2i(pair[0], pair[1]))
	return cells


static func _apply_walkable_platform(
	grid: RefCounted, rows: PackedStringArray, outline: PackedVector2Array, entry_cells: PackedVector2Array
) -> void:
	if outline.size() < 3:
		return
	var cells: Array[Vector2i] = []
	for y in rows.size():
		for x in rows[y].length():
			if rows[y][x] != "p":
				continue
			var cell := Vector2i(x, y)
			if Geometry2D.is_point_in_polygon(grid.cell_center(cell), outline):
				cells.append(cell)
	var entries: Array[Vector2i] = []
	for entry in entry_cells:
		entries.append(Vector2i(entry))
	grid.enable_platform_floor(cells, entries)


static func _apply_platform_corrections(grid: RefCounted, rows: PackedStringArray) -> void:
	var terraces: Array[Vector2i] = []
	for y in rows.size():
		var row := rows[y]
		for x in row.length():
			if row[x] != "p":
				continue
			var cell := Vector2i(x, y)
			if grid.cell_data(cell).terrain_type == &"cliff":
				terraces.append(cell)
	# 将已复核的圈内台面归为可建山草台，台面通行由关卡配置单独开启。
	if not terraces.is_empty():
		grid.set_terrain_cells(terraces, &"mountain_grass", false, true, INF)


static func _apply_mountain_navigation(grid: RefCounted, runtime: RefCounted = null) -> void:
	var data: Dictionary = runtime.navigation if runtime != null else Definition.navigation_data()
	# 清除旧的宽泛山路/石阶开放；高清图校核后的标注才是当前通行权威。
	for point in data.get("mountainCells", []):
		var cell := Vector2i(point[0],point[1])
		var single: Array[Vector2i] = [cell]
		var kind: StringName = grid.cell_data(cell).terrain_type
		if kind in [&"grass", &"road", &"ramp", &"cliff"]:
			grid.set_terrain_cells(single, &"mountain_grass", false, true, INF)
	for point in data.get("cliffCells", []):
		var cell := Vector2i(point[0],point[1])
		var single: Array[Vector2i] = [cell]
		if grid.cell_data(cell).terrain_type not in [&"water", &"forest"]:
			grid.set_terrain_cells(single, &"cliff", false, false, INF)
	for entry in data.get("cells", []):
		var cell := Vector2i(entry.cell[0],entry.cell[1])
		var single: Array[Vector2i] = [cell]
		if grid.cell_data(cell).terrain_type in [&"water", &"forest"]:
			continue
		grid.set_terrain_cells(single, StringName(entry.kind), true, entry.kind == "road", 1.0)
		grid.set_navigation_cell(cell, int(entry.level), int(entry.stair), entry.ends)

static func is_water_world_point(point: Vector2) -> bool:
	return Definition.runtime().is_water_point(point)

static func first_cell_of_type(grid: RefCounted, terrain_type: StringName) -> Vector2i:
	var cells: Array[Vector2i] = grid.cells_of_type(terrain_type)
	return cells[0] if not cells.is_empty() else Vector2i(-1, -1)

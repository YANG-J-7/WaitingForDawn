class_name LevelMapRuntime
extends RefCounted
## 关卡上下文实例化、局部坐标编译与兼容数据出口；没有全局可写缓存。
const DEFAULT_LEVEL := "res://src/levels/level_001.tres"
var definition: Resource
var bounds := Rect2()
var visual_bounds := Rect2()
var grid_size := Vector2i.ZERO
var city_position := Vector2.ZERO
var modules: Array[Dictionary] = []
var compiled: Dictionary = {}
var navigation: Dictionary = {}
var navigation_patch: Dictionary = {}
var mountain_travel: Dictionary = {}
var spawn_zones: Array[PackedVector2Array] = []
var construction_rows := PackedStringArray()
var errors: Array[String] = []
var spawn_points: Array[Vector2] = []

static func create_default() -> LevelMapRuntime:
	return from_definition(load(DEFAULT_LEVEL))

static func from_definition(source: Resource) -> LevelMapRuntime:
	var scene = source.assembly.instantiate()
	var result := from_assembly(source,scene)
	scene.free()
	return result

static func from_assembly(source: Resource, scene: Node2D) -> LevelMapRuntime:
	var result := LevelMapRuntime.new()
	result.definition = source
	result.bounds = Rect2(Vector2.ZERO,Vector2(source.world_size))
	var margins: Vector4 = source.visual_margins
	result.visual_bounds = result.bounds.grow_individual(margins.x,margins.y,margins.z,margins.w)
	result.grid_size = source.world_size / source.cell_size
	result._load_construction_rows(source.construction_rows)
	result.city_position = source.city_position
	result.compiled = {"worldSize":[float(source.world_size.x),float(source.world_size.y)], "gridSize":[float(result.grid_size.x),float(result.grid_size.y)], "cellSize":source.cell_size, "city":[source.city_position.x,source.city_position.y], "resourceSites":[], "cells":{}, "spawns":[]}
	result.navigation = {"cells":[],"mountainCells":[],"cliffCells":[],"routes":[],"stairs":[]}
	var identities := {}
	for child in scene.get_children():
		if not child is Node2D or child.get("definition") == null: continue
		var component: Resource = child.definition
		var offset_cell := Vector2i(roundi(child.position.x/source.cell_size),roundi(child.position.y/source.cell_size))
		if not child.position.is_equal_approx(Vector2(offset_cell)*source.cell_size) or not child.scale.is_equal_approx(Vector2.ONE) or not is_zero_approx(child.rotation):
			result.errors.append("组件%s必须按格平移，禁止缩放旋转" % child.name)
		if identities.has(child.name): result.errors.append("组件实例ID重复：%s" % child.name)
		identities[child.name] = true
		var payload: Dictionary = component.payload()
		if payload.is_empty() and component.role != "ground": result.errors.append("组件%s缺少数据" % child.name)
		result.modules.append({"instance_id":String(child.name),"module_id":String(component.module_id),"role":component.role,"origin":child.position,"payload":payload,"definition":component})
		for kind in payload.get("terrain",{}):
			var cells: Array = result.compiled.cells.get(kind,[])
			for cell in payload.terrain[kind]: cells.append([float(cell[0])+offset_cell.x,float(cell[1])+offset_cell.y])
			result.compiled.cells[kind] = cells
		for key in ["mountainCells","cliffCells"]:
			for cell in payload.get("navigation",{}).get(key,[]): result.navigation[key].append([float(cell[0])+offset_cell.x,float(cell[1])+offset_cell.y])
		for entry in payload.get("navigation",{}).get("cells",[]):
			var moved: Dictionary = entry.duplicate(true)
			moved.cell = [float(entry.cell[0])+offset_cell.x,float(entry.cell[1])+offset_cell.y]
			result.navigation.cells.append(moved)
		for key in ["routes","stairs"]:
			result.navigation[key].append_array(payload.get("navigation",{}).get(key,[]).duplicate(true))
		# 路线图册使用源坐标注释；实际寻路继续只读已变换的格和层级边。
		for key in ["hardCliffs","junctions","region"]:
			if payload.get("navigation",{}).has(key): result.navigation[key]=payload.navigation[key].duplicate(true)
		for entry in payload.get("resource_sites",[]):
			var moved: Dictionary = entry.duplicate(true)
			moved.position.x += child.position.x
			moved.position.y += child.position.y
			result.compiled.resourceSites.append(moved)
		for point in payload.get("spawn_points",[]):
			var world: Vector2 = Vector2(point[0],point[1])+child.position
			result.spawn_points.append(world)
			result.compiled.spawns.append([world.x,world.y])
	for key in ["cliff","water","forest","boundary","road","ramp"]:
		if not result.compiled.cells.has(key): result.compiled.cells[key] = []
	# 格越界和同类型重复会破坏编译，加载阶段明确拒绝。
	for kind in result.compiled.cells:
		var seen := {}
		for pair in result.compiled.cells[kind]:
			var cell := Vector2i(pair[0],pair[1])
			if cell.x<0 or cell.y<0 or cell.x>=result.grid_size.x or cell.y>=result.grid_size.y: result.errors.append("%s格超出关卡：%s" % [kind,cell])
			if seen.has(cell): result.errors.append("%s格重复：%s" % [kind,cell])
			seen[cell]=true
	result._load_navigation_patch(source.navigation_patch_path)
	return result


func _load_navigation_patch(path: String) -> void:
	if path.is_empty():
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary or not data.has_all(["corridor_cells", "valley_lane", "platform_entries", "forest_spawn_cells"]):
		errors.append("无法加载关卡路线数据：" + path)
		return
	navigation_patch = data
	var mountain_path: String = data.get("mountain_travel_path", "")
	if not mountain_path.is_empty():
		var travel: Variant = JSON.parse_string(FileAccess.get_file_as_string(mountain_path))
		if travel is Dictionary and travel.has_all(["platforms", "road_cells", "entrances", "boundary_steps", "road_footpoints"]):
			mountain_travel = travel
		else:
			errors.append("无法加载山区通行数据：" + mountain_path)
	for region: Array in data.forest_spawn_cells:
		var positions := PackedVector2Array()
		for cell: Array in region:
			positions.append((Vector2(cell[0], cell[1]) + Vector2(0.5, 0.5)) * definition.cell_size)
		if positions.is_empty():
			errors.append("林缘出生区未配置候选脚点。")
			continue
		spawn_zones.append(positions)
	if not spawn_zones.is_empty():
		# 路线数据里的每个刷怪区都登记一个代表脚点，供地图和落城检查使用。
		spawn_points.clear()
		compiled.spawns.clear()
		for region in spawn_zones:
			var representative := region[region.size() / 2]
			spawn_points.append(representative)
			compiled.spawns.append([representative.x, representative.y])


func _load_construction_rows(rows: PackedStringArray) -> void:
	if rows.is_empty():
		return
	if rows.size() == grid_size.y:
		var valid := true
		for row in rows:
			var invalid_symbols := row.replace("l", "").replace("p", "").replace("b", "").replace("w", "").replace(".", "")
			if row.length() != grid_size.x or not invalid_symbols.is_empty():
				valid = false
				break
		if valid:
			construction_rows = rows.duplicate()
			return
	errors.append("建设区必须按关卡网格逐行登记，只允许陆地、沙滩、水面及禁建格。")
	# 配置有误时禁止建造，发布构建也不会退回到全图允许。
	construction_rows.resize(grid_size.y)
	construction_rows.fill(".".repeat(grid_size.x))

func resource_sites() -> Array:
	var sites: Array = compiled.resourceSites.duplicate(true)
	for module in modules:
		for visual in module.payload.get("forest_visuals",[]):
			for site in sites:
				if site.id != visual.id: continue
				site.sprite = visual.path
				var rect: Array = visual.rect
				site.worldRect = [rect[0]+module.origin.x,rect[1]+module.origin.y,rect[2],rect[3]]
	return sites

func is_water_point(point: Vector2) -> bool:
	for module in modules:
		if module.role != "lake": continue
		var local: Vector2 = point-module.origin
		var in_water := false
		for polygon in module.payload.get("water_polygons",[]):
			if Geometry2D.is_point_in_polygon(local,_points(polygon)): in_water = true
		for polygon in module.payload.get("island_polygons",[]):
			if Geometry2D.is_point_in_polygon(local,_points(polygon)): in_water = false
		if in_water: return true
	return false

static func _points(pairs: Array) -> PackedVector2Array:
	var result := PackedVector2Array()
	for pair in pairs: result.append(Vector2(pair[0],pair[1]))
	return result

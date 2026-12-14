extends Node3D

const PICK_LAYER := 1
const SCENERY_LAYER := 2
const CELL_SIZE := GridMapModel.CELL_SIZE
const WATER_LEVEL := -0.20
const SCENERY_STEPS := [0.0, 0.75, 1.5, 2.5, 3.5, 5.0, 7.0, 9.0, 11.0, 13.0, 15.0, 17.0,
	19.0, 21.0, 23.0, 25.0, 27.0, 30.0, 33.0, 36.0, 39.0, 42.0, 45.0, 48.0, 52.0, 56.0,
	60.0, 64.0, 68.0, 72.0, 76.0, 81.0, 86.0, 91.0, 97.0, 103.0, 110.0, 118.0, 128.0, 142.0,
	165.0, 225.0, 300.0, 410.0, 560.0, 760.0, 1040.0, 1440.0]
const TERRAIN_COLORS := {
	&"grass": Color("759e48"),
	&"mountain_grass": Color("849c55"),
	&"road": Color("b6a174"),
	&"ramp": Color("a49c88"),
	&"cliff": Color("817f70"),
	&"forest": Color("567739"),
	&"boundary": Color("5e8140"),
	&"shore": Color("d5b988"),
	&"water": Color("428b9b"),
}

var grid_size: Vector2i
var heights := PackedFloat32Array()
var kinds := PackedStringArray()
var _north_waterline := 0.0
var _south_waterline := 0.0
var _ground_noise := FastNoiseLite.new()
var _foothill_outline := PackedVector2Array()


func build(runtime: RefCounted, grid: GridMapModel) -> void:
	grid_size = runtime.grid_size
	heights.resize(grid_size.x * grid_size.y)
	kinds.resize(heights.size())
	var plateaus: Array[Dictionary] = []
	for data: Dictionary in runtime.mountain_travel.get("platforms", []):
		var outline := PackedVector2Array()
		for point: Array in data.outline_world:
			outline.append(Vector2(point[0], point[1]) / CELL_SIZE)
		if outline.size() < 3:
			continue
		var bounds := Rect2(outline[0], Vector2.ZERO)
		for point: Vector2 in outline:
			bounds = bounds.expand(point)
		var height := clampf((41.0 - bounds.get_center().y) * 0.14, 0.65, 5.2)
		plateaus.append({"polygon": outline, "bounds": bounds, "height": height})
	var valley: Dictionary = {}
	for pair: Array in runtime.navigation_patch.get("valley_lane", []):
		valley[Vector2i(pair[0], pair[1])] = true
	for y in grid_size.y:
		for x in grid_size.x:
			var cell := Vector2i(x, y)
			var center := Vector2(cell) + Vector2.ONE * 0.5
			var kind: StringName = grid.cell_data(cell).terrain_type
			var mark: String = runtime.construction_rows[y][x]
			if mark == "b":
				kind = &"shore"
			elif mark == "w":
				kind = &"water"
			var elevation := _plateau_height(center, plateaus, kind)
			if kind == &"water":
				elevation = WATER_LEVEL
			elif valley.has(cell):
				elevation = 0.23 + minf(float(y) / 60.0, 0.32)
			elif kind == &"shore":
				elevation = -0.04
			heights[_index(cell)] = elevation
			kinds[_index(cell)] = String(kind)
	_grade_stairs(runtime)
	_ground_noise.seed = 12608
	_ground_noise.frequency = 0.074
	_build_mesh()
	_build_surrounds()


func _plateau_height(point: Vector2, plateaus: Array[Dictionary], kind: StringName) -> float:
	if point.x < 106 or kind not in [&"mountain_grass", &"road", &"cliff", &"ramp"]:
		return 0.0
	var edge_height := 0.0
	for plateau: Dictionary in plateaus:
		var bounds: Rect2 = plateau.bounds
		if bounds.has_point(point) and Geometry2D.is_point_in_polygon(point, plateau.polygon):
			return plateau.height
		if kind == &"cliff" and bounds.grow(2.3).has_point(point):
			edge_height = maxf(edge_height, float(plateau.height) * 0.68)
	if kind == &"road":
		return clampf((39.0 - point.y) * 0.072, 0.0, 2.7)
	return edge_height


func _grade_stairs(runtime: RefCounted) -> void:
	var paths: Array = runtime.mountain_travel.get("stair_centerlines", [])
	for stair: Dictionary in runtime.navigation_patch.get("stair_treads", []):
		var index: int = stair.index
		if index >= paths.size():
			continue
		var points: Array = paths[index].points_world
		var start := Vector2(points.front()[0], points.front()[1]) / CELL_SIZE
		var finish := Vector2(points.back()[0], points.back()[1]) / CELL_SIZE
		var direction := (finish - start).normalized()
		var foot := _cell_height(Vector2i((start - direction * 0.7).floor()))
		var top := maxf(foot + 0.78, _cell_height(Vector2i((finish + direction * 0.8).floor())))
		for pair: Array in stair.cells:
			var cell := Vector2i(pair[0], pair[1])
			var center := Vector2(cell) + Vector2.ONE * 0.5
			var weight := clampf((center - start).dot(direction) / start.distance_to(finish), 0.0, 1.0)
			heights[_index(cell)] = lerpf(foot, top, weight)


func to_scene_point(world: Vector2) -> Vector3:
	return Vector3(world.x / CELL_SIZE, height_at(world), world.y / CELL_SIZE)


func height_at(world: Vector2) -> float:
	var point := world / CELL_SIZE
	var cell := Vector2i(point.floor())
	return heights[_index(cell)] if _inside(cell) else _scenery_height(point)


func scenic_tree_position(world: Vector2) -> Vector2:
	var point := world / CELL_SIZE
	var cell := Vector2i(point.floor())
	var inset := minf(point.x, minf(point.y, grid_size.y - point.y))
	# 北、西、南的边缘树都随山脚移动，内陆林丛及山口林木保留原位。
	if not _inside(cell) or inset >= 17.0:
		return world
	if kinds[_index(cell)] in ["cliff", "road", "ramp", "mountain_grass", "shore", "water"]:
		return world
	var sample := _nearest_foothill(point)
	var foot := Vector2(sample.x, sample.y)
	var offset := lerpf(3.0, 12.0, inset / 17.0) + _ground_noise.get_noise_2dv(point * 2.3) * 3.0
	var placed := foot + foot.direction_to(point) * offset
	return placed * CELL_SIZE if placed.x < _scenery_coast(placed) - 4.0 else world


func can_plant_scenery(point: Vector2) -> bool:
	var offshore := point.x - _scenery_coast(point)
	var edge := point.clamp(Vector2.ZERO, Vector2(grid_size))
	if offshore >= -4.0 or _scenery_foothill_distance(point, point.distance_to(edge), offshore) < 2.0:
		return false
	var height := _scenery_height(point)
	for offset: Vector2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
		if absf(_scenery_height(point + offset * 0.7) - height) > 0.56:
			return false
	return true


func _cell_height(cell: Vector2i) -> float:
	return heights[_index(cell)] if _inside(cell) else -0.3


func _index(cell: Vector2i) -> int:
	return cell.y * grid_size.x + cell.x


func _inside(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < grid_size.x and cell.y < grid_size.y


func _build_mesh() -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for y in grid_size.y:
		for x in grid_size.x:
			var cell := Vector2i(x, y)
			var height := _cell_height(cell)
			var kind := StringName(kinds[_index(cell)])
			var base: Color = TERRAIN_COLORS.get(kind, TERRAIN_COLORS[&"grass"])
			var shade := _ground_noise.get_noise_2d(x, y) * 0.11
			var color := _tint(base, shade)
			var a := Vector3(x, height, y)
			var b := Vector3(x + 1, height, y)
			var c := Vector3(x + 1, height, y + 1)
			var d := Vector3(x, height, y + 1)
			var inset := mini(x, mini(y, grid_size.y - y - 1))
			if inset < 12 and kind in [&"grass", &"forest", &"boundary"]:
				_grass_edge(surface, [a, b, c, a, c, d], base, shade)
			else:
				_quad(surface, a, b, c, d, Vector3.UP, color)
			_side(surface, b, a, _cell_height(cell + Vector2i.UP), Vector3.FORWARD, color)
			_side(surface, c, b, _cell_height(cell + Vector2i.RIGHT), Vector3.RIGHT, color)
			_side(surface, d, c, _cell_height(cell + Vector2i.DOWN), Vector3.BACK, color)
			_side(surface, a, d, _cell_height(cell + Vector2i.LEFT), Vector3.LEFT, color)
	var ground := _add_ground_mesh(&"RegisteredBattlefield", surface)
	ground.create_trimesh_collision()
	var collider := ground.get_child(0) as StaticBody3D
	collider.collision_layer = PICK_LAYER
	collider.collision_mask = 0


func _build_surrounds() -> void:
	_north_waterline = _waterline_at_row(0)
	_south_waterline = _waterline_at_row(grid_size.y - 1)
	_build_foothill_outline()
	var columns := _axis_points(grid_size.x)
	var rows := _axis_points(grid_size.y)
	var west := _outer_axis(0.0, -1.0)
	var east := _outer_axis(grid_size.x, 1.0)
	var north := _outer_axis(0.0, -1.0)
	var south := _outer_axis(grid_size.y, 1.0)
	var full_width := west.slice(0, -1)
	full_width.append_array(columns)
	full_width.append_array(east.slice(1))
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	_scenery_strip(surface, full_width, north)
	_scenery_strip(surface, full_width, south)
	_scenery_strip(surface, west, rows)
	_scenery_strip(surface, east, rows)
	var scenery := _add_ground_mesh(&"ScenicSurrounds", surface)
	# 缩放取景可以拾取实际山坡，建造射线仍只进入正式地形层。
	scenery.create_trimesh_collision()
	var collider := scenery.get_child(0) as StaticBody3D
	collider.collision_layer = SCENERY_LAYER
	collider.collision_mask = 0


func _build_foothill_outline() -> void:
	var north := Vector2(11.0, -10.0)
	var west := Vector2(-26.0, float(grid_size.y) * 0.5)
	var south := Vector2(11.0, grid_size.y + 10.0)
	var north_lake := Vector2(_north_waterline + 14.0, -8.0)
	var south_lake := Vector2(_south_waterline + 14.0, grid_size.y + 8.0)
	var south_tangent := Vector2(-7.0, -5.5)
	var north_tangent := Vector2(23.0, -11.0)
	# 相邻段在连接点共用切线方向，山脚从南岸经过西缘走到北岸。
	_foothill_outline = PackedVector2Array([south_lake])
	_append_foothill_arc(south_lake, south_lake + Vector2(-21.0, 14.0), south - south_tangent * 7.0, south)
	_append_foothill_arc(south, south + south_tangent * 2.25, west + Vector2(0.0, 20.0), west)
	_append_foothill_arc(west, west - Vector2(0.0, 20.0), north - north_tangent * 0.70, north)
	_append_foothill_arc(north, north + north_tangent * 2.0, north_lake + Vector2(-55.0, -36.0), north_lake)


func _append_foothill_arc(start: Vector2, first: Vector2, second: Vector2, end: Vector2) -> void:
	for step in range(1, 19):
		_foothill_outline.append(start.bezier_interpolate(first, second, end, float(step) / 18.0))


func _nearest_foothill(point: Vector2) -> Vector3:
	var closest := Vector2.ZERO
	var distance_squared := INF
	var side := 0.0
	for index in _foothill_outline.size() - 1:
		var start := _foothill_outline[index]
		var end := _foothill_outline[index + 1]
		var candidate := Geometry2D.get_closest_point_to_segment(point, start, end)
		var delta := point - candidate
		var overlap := delta.length_squared()
		if overlap < distance_squared:
			closest = candidate
			distance_squared = overlap
			side = -signf((end - start).cross(delta))
	return Vector3(closest.x, closest.y, side * sqrt(distance_squared))


func _waterline_at_row(y: int) -> float:
	for x in range(grid_size.x - 1, -1, -1):
		if kinds[_index(Vector2i(x, y))] != "water":
			return x + 1.0
	return 0.0


func _axis_points(size: int) -> PackedFloat32Array:
	var axis := PackedFloat32Array()
	for index in size + 1:
		axis.append(index)
	return axis


func _outer_axis(edge: float, direction: float) -> PackedFloat32Array:
	var axis := PackedFloat32Array()
	for distance: float in SCENERY_STEPS:
		axis.append(edge + distance * direction)
	if direction < 0.0:
		axis.reverse()
	return axis


func _scenery_strip(surface: SurfaceTool, columns: PackedFloat32Array, rows: PackedFloat32Array) -> void:
	var points := PackedVector3Array()
	var colors := PackedColorArray()
	var normals := PackedVector3Array()
	var width := columns.size()
	var height := rows.size()
	for z: float in rows:
		for x: float in columns:
			var point := Vector2(x, z)
			var distance := point.distance_to(point.clamp(Vector2.ZERO, Vector2(grid_size)))
			var offshore := point.x - _scenery_coast(point)
			var ridge := _scenery_ridge_height(point, distance, offshore)
			points.append(Vector3(x, _scenery_height(point, ridge), z))
			colors.append(_scenery_color(point, ridge))
	for y in height:
		for x in width:
			var west := points[y * width + maxi(x - 1, 0)]
			var east := points[y * width + mini(x + 1, width - 1)]
			var north := points[maxi(y - 1, 0) * width + x]
			var south := points[mini(y + 1, height - 1) * width + x]
			var point := Vector2(columns[x], rows[y])
			if (y == 0 or y == height - 1) and (point.x < 0.0 or point.x > grid_size.x):
				# 同一接缝两侧使用相同的高度探针，避免弧线转角处出现光照折缝。
				north = Vector3(point.x, _scenery_height(point + Vector2.UP), point.y - 1.0)
				south = Vector3(point.x, _scenery_height(point + Vector2.DOWN), point.y + 1.0)
			normals.append((south - north).cross(east - west).normalized())
	for y in height - 1:
		for x in width - 1:
			var index := y * width + x
			_scenic_face(surface, points, colors, normals, index, index + 1, index + width + 1)
			_scenic_face(surface, points, colors, normals, index, index + width + 1, index + width)


func _scenic_face(surface: SurfaceTool, points: PackedVector3Array, colors: PackedColorArray,
		normals: PackedVector3Array, a: int, b: int, c: int) -> void:
	var facet := (points[c] - points[a]).cross(points[b] - points[a]).normalized()
	for corner: int in [a, b, c]:
		var vertex := points[corner]
		var normal := normals[corner].lerp(facet, 0.26).normalized()
		var rock := smoothstep(0.10, 0.42, 1.0 - normal.y)
		var exposed := rock * smoothstep(0.05, 1.25, vertex.y)
		surface.set_color(colors[corner].lerp(Color("868778"), exposed))
		surface.set_normal(normal)
		surface.add_vertex(vertex)


func _scenery_height(point: Vector2, ridge: float = -1.0) -> float:
	var edge := point.clamp(Vector2.ZERO, Vector2(grid_size))
	var upper := grid_size - Vector2i.ONE
	var from := Vector2i((edge - Vector2.ONE * 0.01).floor()).clamp(Vector2i.ZERO, upper)
	var to := Vector2i(edge.floor()).clamp(Vector2i.ZERO, upper)
	var low := minf(_cell_height(from), _cell_height(to))
	var offshore := point.x - _scenery_coast(point)
	var outer := lerpf(0.0, WATER_LEVEL, smoothstep(-2.0, 2.0, offshore))
	var distance := point.distance_to(edge)
	var base := lerpf(low, outer, smoothstep(0.0, 10.0, distance))
	if ridge < 0.0:
		ridge = _scenery_ridge_height(point, distance, offshore)
	return base + ridge * (1.0 - smoothstep(-1.05, 0.25, offshore))


func _scenery_foothill_distance(point: Vector2, distance: float, offshore: float) -> float:
	# 岩壁到水边沿原高差收束，草地在临湖端结束。
	var foothill := _nearest_foothill(point).z if offshore < -3.0 else distance
	return maxf(0.0, lerpf(foothill, distance, smoothstep(-12.0, -3.0, offshore)))


func _scenery_ridge_height(point: Vector2, distance: float, offshore: float) -> float:
	var foothill := _scenery_foothill_distance(point, distance, offshore)
	var crest := point.x * 0.84 + point.y * 0.62
	var folded := foothill + 3.4 * sin(crest * 0.135) + 2.1 * sin(crest * 0.29)
	var first := smoothstep(4.0, 13.0, folded) * (1.0 - smoothstep(17.0, 27.0, folded))
	var second := smoothstep(15.0, 27.0, folded) * (1.0 - smoothstep(37.0, 51.0, folded))
	var outer := smoothstep(35.0, 53.0, folded)
	var grain := _ground_noise.get_noise_2dv(point * 0.72)
	var relief := 1.6 + 2.0 * smoothstep(0.5, 5.0, foothill) + first * (7.0 + 2.3 * sin(crest * 0.18))
	relief += second * (11.8 + 3.0 * sin(crest * 0.10)) + outer * (10.0 + 4.2 * sin(crest * 0.055))
	return clampf(relief + grain * 2.9, 0.0, foothill * 0.70)


func _scenery_coast(point: Vector2) -> float:
	var weight := clampf(point.y / float(grid_size.y), 0.0, 1.0)
	var bend := sin(point.y * 0.073) * 3.0 + sin(point.y * 0.019) * 6.0
	return lerpf(_north_waterline, _south_waterline, weight) + bend


func _scenery_color(point: Vector2, ridge: float) -> Color:
	var edge := point.clamp(Vector2.ZERO, Vector2(grid_size))
	var cell := Vector2i(edge.floor()).clamp(Vector2i.ZERO, grid_size - Vector2i.ONE)
	var base: Color = TERRAIN_COLORS.get(StringName(kinds[_index(cell)]), TERRAIN_COLORS[&"grass"])
	var distance := point.distance_to(edge)
	var offshore := point.x - _scenery_coast(point)
	var meadow := TERRAIN_COLORS[&"grass"] as Color
	if kinds[_index(cell)] in ["grass", "forest", "boundary"]:
		base = meadow
	var slope := meadow.lerp(Color("788561"), smoothstep(0.1, 6.0, ridge))
	slope = slope.lerp(Color("878777"), smoothstep(-4.5, -0.5, offshore))
	var lake: Color = TERRAIN_COLORS[&"water"]
	var water := lake.lerp(Color("36748a"), smoothstep(1.0, 40.0, offshore))
	var shore := slope.lerp(water, smoothstep(-0.15, 0.8, offshore))
	var color := base.lerp(shore, smoothstep(0.0, 8.0, distance))
	var noise := lerpf(
		_ground_noise.get_noise_2dv(point) * 0.11,
		_ground_noise.get_noise_2dv(point * 0.24) * 0.045,
		smoothstep(3.0, 26.0, distance)
	)
	return _tint(color, noise)


func _grass_edge(surface: SurfaceTool, vertices: Array[Vector3], base: Color, shade: float) -> void:
	# 草地与山脚共享边缘顶点的底色和噪声，格子受光向平原内部渐变。
	for vertex: Vector3 in vertices:
		var inset := minf(vertex.x, minf(vertex.z, grid_size.y - vertex.z))
		var tile_weight := smoothstep(0.0, 12.0, inset)
		var edge_shade := _ground_noise.get_noise_2d(vertex.x, vertex.z) * 0.11
		var color: Color = TERRAIN_COLORS[&"grass"].lerp(base, tile_weight)
		surface.set_color(_tint(color, lerpf(edge_shade, shade, tile_weight)))
		surface.set_normal(Vector3.UP)
		surface.add_vertex(vertex)


func _tint(color: Color, shade: float) -> Color:
	return color.lightened(shade) if shade > 0.0 else color.darkened(-shade)


func _add_ground_mesh(mesh_name: StringName, surface: SurfaceTool) -> MeshInstance3D:
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 0.91
	var mesh := MeshInstance3D.new()
	mesh.name = mesh_name
	mesh.mesh = surface.commit()
	mesh.material_override = material
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mesh)
	return mesh


func _side(surface: SurfaceTool, a: Vector3, b: Vector3, low: float, normal: Vector3, top_color: Color) -> void:
	if a.y < low + 0.02:
		return
	var rock := Color("79766b").lerp(top_color, 0.25).darkened(0.10)
	_quad(surface, a, b, Vector3(b.x, low, b.z), Vector3(a.x, low, a.z), normal, rock)


func _quad(surface: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, normal: Vector3, color: Color) -> void:
	for vertex: Vector3 in [a, b, c, a, c, d]:
		surface.set_color(color)
		surface.set_normal(normal)
		surface.add_vertex(vertex)

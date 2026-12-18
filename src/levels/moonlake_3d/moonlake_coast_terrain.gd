extends Node3D

const COAST := preload("res://assets/levels/level_001/3d/terrain/moonlake_coastal_terrain.glb")
const DETAIL := preload("res://assets/levels/level_001/3d/terrain/moonlake_coastal_detail.glb")
const LAND := preload("res://assets/levels/level_001/3d/terrain/moonlake_coastal_surface.gdshader")
const WATER := preload("res://assets/levels/level_001/3d/terrain/moonlake_water.gdshader")
const PROP := preload("res://assets/levels/level_001/3d/terrain/moonlake_canopy_stone.gdshader")
const Understory := preload("res://src/levels/moonlake_3d/moonlake_understory.gd")
# 按海岸基模独立网格的分色实景筛选，含山台的混合网格保留地表材质。
const GROVES := [19, 20, 21, 22, 24, 26, 33, 37, 39, 40, 41, 43, 44, 46, 47, 50,
	52, 54, 55, 56, 57, 58, 59, 60, 61, 62, 65, 66, 67, 70, 72, 74, 75, 77, 80, 85, 87, 89, 90, 91]
# 六块林缘与低坡共用网格。按每个可走格九点射线确定各块草地上限，超过后渐变到树冠。
const GRASS_TOP := {21: 1.36, 46: 1.16, 47: .17, 50: .87, 72: .83, 85: 1.45}
const SHORE := preload("res://assets/levels/level_001/3d/terrain/moonlake_shore_distance.png")
const ROAD_MASK := preload("res://assets/levels/level_001/3d/terrain/moonlake_road_mask.png")
const SHORE_REGION := Vector4(-28.0, -132.0, 356.0, 344.0)
const WATER_LEVEL := -1.05669
const SCENIC_CELLS := Rect2(-8.0, -78.0, 224.0, 236.0)
const PICK_LAYER := 1
const SCENERY_LAYER := 2
# 与山崖同网格的杉树，以树心、冠幅半径、冠底高程标定。
const PINES := [Vector4(123.3, -4.4, 3.12, 0.9), Vector4(148.2, -28.3, 3.1, 1.0),
	Vector4(137.7, -52.5, 2.95, 7.8)]

var grid_size := Vector2i(196, 80)
var water_material: ShaderMaterial
var land_material: ShaderMaterial
var understory := Understory.new()
var _tree_faces := PackedByteArray()


func build(runtime: RefCounted, grid: GridMapModel) -> void:
	grid_size = runtime.grid_size
	var coast := COAST.instantiate() as Node3D
	add_child(coast)
	land_material = _material(LAND)
	land_material.set_shader_parameter(&"pines", PINES)
	land_material.set_shader_parameter(&"show_roads", true)
	water_material = _material(WATER)
	var crowns := [_paint(Color("346749"), true), _paint(Color("285744"), true),
		_paint(Color("447749"), true)]
	var faces := PackedVector3Array()
	for mesh: MeshInstance3D in coast.find_children("*", "MeshInstance3D", true, false):
		if mesh.name == &"LakeSurface":
			# 延伸画外水面，镜头贴近外缘时保持连续的远水。
			mesh.hide()
			continue
		var part := String(mesh.name).trim_prefix("tripo_part_").to_int()
		var crown := part in GROVES
		mesh.material_override = crowns[part % crowns.size()] if crown else land_material
		if GRASS_TOP.has(part):
			var mixed := mesh.material_override.duplicate() as ShaderMaterial
			mixed.set_shader_parameter(&"grass_top", GRASS_TOP[part])
			mixed.set_shader_parameter(&"road_mask", ROAD_MASK)
			mesh.material_override = mixed
		# 导入节点含大倍率缩放，把碰撞顶点预先转换到场景坐标。
		var transform_to_terrain := global_transform.affine_inverse() * mesh.global_transform
		var vertices := mesh.mesh.get_faces()
		var flags := PackedByteArray()
		flags.resize(vertices.size() / 3)
		flags.fill(part if crown else 0)
		_tree_faces.append_array(flags)
		for point: Vector3 in vertices:
			faces.append(transform_to_terrain * point)
	var surface := ConcavePolygonShape3D.new()
	surface.set_faces(faces)
	surface.backface_collision = true
	var shape := CollisionShape3D.new()
	shape.shape = surface
	var land := StaticBody3D.new()
	land.collision_layer = PICK_LAYER
	land.collision_mask = 0
	land.add_child(shape)
	add_child(land)
	# 精修的石阶和岩林沿已登记地表装配，基础碰撞由海岸地形负责。
	var detail := DETAIL.instantiate() as Node3D
	detail.name = "CoastDetail"
	add_child(detail)
	for mesh: MeshInstance3D in detail.find_children("*", "MeshInstance3D", true, false):
		var kind := String(mesh.name).get_slice("_", 0)
		if kind == "路床":
			mesh.material_override = land_material
			continue
		if kind == "树干":
			continue
		var material := mesh.get_active_material(0) as StandardMaterial3D
		var tint := material.albedo_color
		if kind == "石阶":
			tint = tint.lerp(Color("d6be91"), 0.45)
		elif kind == "岩石灰蓝":
			tint = tint.lerp(Color("958c79"), 0.32)
		mesh.material_override = _paint(tint, kind in ["冷杉", "阔叶"], kind == "石阶")
	var plane := PlaneMesh.new()
	plane.size = Vector2(1024, 1024)
	var lake := MeshInstance3D.new()
	lake.name = "LakeSurface"
	lake.mesh = plane
	lake.material_override = water_material
	lake.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	lake.position = Vector3(98.0, WATER_LEVEL, 40.0)
	add_child(lake)
	lake.create_trimesh_collision()
	var water := lake.get_child(0) as StaticBody3D
	water.collision_layer = SCENERY_LAYER
	water.collision_mask = 0
	add_child(understory)
	_plant.call_deferred(grid)


func _plant(grid: GridMapModel) -> void:
	await get_tree().physics_frame
	understory.scatter(self, grid, ROAD_MASK.get_image())


func is_tree_hit(hit: Dictionary) -> bool:
	var point: Vector3 = hit.position
	if hit.face_index >= 0 and hit.face_index < _tree_faces.size():
		var part := _tree_faces[hit.face_index]
		if part != 0:
			return not GRASS_TOP.has(part) or point.y > GRASS_TOP[part]
	for pine: Vector4 in PINES:
		if point.y > pine.w and Vector2(point.x - pine.x, point.z - pine.y).length() < pine.z:
			return true
	return false


func _paint(tint: Color, foliage: bool, slab := false) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = PROP
	material.set_shader_parameter(&"tint", tint)
	material.set_shader_parameter(&"foliage", foliage)
	material.set_shader_parameter(&"slab", slab)
	return material


func _material(shader: Shader) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter(&"road_mask", ROAD_MASK)
	material.set_shader_parameter(&"shoreline_distance", SHORE)
	material.set_shader_parameter(&"shoreline_region", SHORE_REGION)
	return material


func sample_land(point: Vector2) -> Dictionary:
	var start := Vector3(point.x, 40.0, point.y)
	var end := Vector3(point.x, -8.0, point.y)
	var query := PhysicsRayQueryParameters3D.create(start, end, PICK_LAYER)
	return get_world_3d().direct_space_state.intersect_ray(query)


func height_at(world: Vector2) -> float:
	var hit := sample_land(world / GridMapModel.CELL_SIZE)
	return maxf(WATER_LEVEL, hit.position.y) if not hit.is_empty() else WATER_LEVEL


func to_scene_point(world: Vector2) -> Vector3:
	return Vector3(world.x / GridMapModel.CELL_SIZE, height_at(world), world.y / GridMapModel.CELL_SIZE)


func update_lighting(environment: Environment, key: DirectionalLight3D, progress: float) -> void:
	var dawn := smoothstep(55.0 / 60.0, 1.0, progress)
	environment.ambient_light_color = Color("91b7ed").lerp(Color("b1c4e2"), dawn)
	environment.ambient_light_energy = lerpf(0.29, 0.43, dawn)
	key.light_color = Color("bddbff").lerp(Color("ffcd89"), dawn)
	key.light_energy = lerpf(0.44, 1.04, dawn)
	key.rotation_degrees = Vector3(lerpf(-53.0, -24.0, dawn), lerpf(-47.0, 67.0, progress), 0.0)
	water_material.set_shader_parameter(&"dawn_amount", dawn)
	land_material.set_shader_parameter(&"dawn_amount", dawn)

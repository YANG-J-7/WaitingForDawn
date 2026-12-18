extends Node3D

## 独立配准台。只加载 M2 白模，为可见地面与梯段建立专用射线层。
const MAP := preload("res://assets/levels/level_001/3d/terrain/moonlake_m2_whitebox.glb")
const PATCH := preload("res://assets/levels/level_001/3d/terrain/moonlake_routes.glb")
const MODELS := preload("res://src/levels/moonlake_3d/moonlake_models.gd")
const POINTS := preload("res://tools/moonlake_route_points.gd")
const NAMES := ["E2 谷道及中路", "S6 石梯", "西侧林口", "东北新增梯"]
const GROUND := 4
const ROUTES := 8
const STEP := 0.05
var paths: Array[PackedVector2Array] = []
var actor := MODELS.new().wolf()
var camera := Camera3D.new()
var caption := Label.new()
var selected := 0
var cursor := 0
var direction := 1
var playing := true
var elapsed := 0.0
var legs: Array[Node3D] = []


func _ready() -> void:
	var map := MAP.instantiate()
	var patch := PATCH.instantiate()
	for replacement: MeshInstance3D in patch.find_children("*", "MeshInstance3D", true, false):
		var original := map.find_child(replacement.name, true, false) as MeshInstance3D
		original.mesh = replacement.mesh
	patch.free()
	add_child(map)
	for mesh: MeshInstance3D in map.find_children("*", "MeshInstance3D", true, false):
		var layer := 0
		match String(mesh.name):
			"Meadow", "Highlands", "CrescentBays", "OuterFoothillsAndLake":
				layer = GROUND
			"S6", "WestPassMeadow", "S10_Review_P02_P01":
				layer = ROUTES
			_:
				continue
		var body := StaticBody3D.new()
		body.name = "Probe"
		body.collision_layer = layer
		body.collision_mask = 0
		var shape := CollisionShape3D.new()
		var surface := mesh.mesh.create_trimesh_shape()
		surface.backface_collision = true
		shape.shape = surface
		body.add_child(shape)
		mesh.add_child(body)
	_make_paths()
	add_child(actor)
	for i in 4:
		legs.append(actor.get_node("Leg%d" % i))
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	add_child(camera)
	camera.current = true
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-53, -35, 0)
	light.shadow_enabled = true
	add_child(light)
	var sky := WorldEnvironment.new()
	sky.environment = Environment.new()
	sky.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	sky.environment.ambient_light_color = Color("c2d7ef")
	sky.environment.ambient_light_energy = .35
	add_child(sky)
	caption.position = Vector2(18, 15)
	caption.add_theme_constant_override("outline_size", 6)
	add_child(caption)


func _make_paths() -> void:
	for path in POINTS.control_points():
		paths.append(_densify(path))


func _densify(points: PackedVector2Array) -> PackedVector2Array:
	var result := PackedVector2Array([points[0]])
	for i in range(1, points.size()):
		var n := ceili(points[i-1].distance_to(points[i]) / STEP)
		for j in range(1, n+1):
			result.append(points[i-1].lerp(points[i], float(j)/n))
	return result


func probe(p: Vector2, layers := GROUND | ROUTES) -> Dictionary:
	var ray := PhysicsRayQueryParameters3D.create(Vector3(p.x, 32, p.y), Vector3(p.x, -12, p.y), layers)
	return get_world_3d().direct_space_state.intersect_ray(ray)


func place(index: int, frame: int, sign_dir: int) -> bool:
	var path := paths[index]
	var point := path[frame]
	var hit := probe(point)
	if hit.is_empty():
		actor.hide()
		return false
	actor.show()
	actor.position = hit.position
	var delta := path[mini(frame+1, path.size()-1)] - path[maxi(frame-1, 0)]
	actor.rotation.y = atan2(-delta.x*sign_dir, -delta.y*sign_dir)
	# 灰盒狼按脚底中心贴地。保持髋部位置，按每脚独立命中调整腿长。
	for leg in legs:
		var piece := leg.get_child(0) as MeshInstance3D
		var foot := piece.global_position
		var contact := probe(Vector2(foot.x, foot.z))
		if contact.is_empty():
			return false
		var length := (piece.mesh as BoxMesh).size.y * .5 - piece.position.y
		leg.scale.y = (leg.global_position.y - contact.position.y) / length
	return true


func _physics_process(delta: float) -> void:
	var path := paths[selected]
	if playing:
		elapsed += delta * 2.0 / STEP
		cursor += direction * floori(elapsed)
		elapsed = fmod(elapsed, 1.0)
		if cursor >= path.size() or cursor < 0:
			direction *= -1
			cursor = clampi(cursor, 0, path.size()-1)
	var ok := place(selected, cursor, direction)
	var target := actor.position
	camera.size = [11.0, 7.0, 11.0, 6.0][selected]
	camera.look_at_from_position(target + Vector3(35, 50, 34), target)
	caption.text = "白模配准    %s    %s    %d / %d    %s\n1–4 切换路线    空格 暂停    R 反向" % [
		NAMES[selected], "正向" if direction > 0 else "反向", cursor+1, path.size(),
		"高程 %.3f" % target.y if ok else "射线未命中"]


func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	if event.keycode >= KEY_1 and event.keycode <= KEY_4:
		selected = event.keycode - KEY_1
		cursor = 0
		direction = 1
	elif event.keycode == KEY_SPACE:
		playing = not playing
	elif event.keycode == KEY_R:
		direction *= -1

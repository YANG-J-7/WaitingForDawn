extends Node3D

## 林下装饰按实际地表取样，所有可走格及其相邻八格留空。
const LEAF := preload("res://assets/levels/level_001/3d/terrain/moonlake_tuft.gdshader")
const PATCHES := [
	Rect2(99, -54, 66, 67), Rect2(42, -42, 57, 48),
	Rect2(23, 6, 36, 70), Rect2(48, 76, 104, 40),
]
const ATTEMPTS := [720, 285, 235, 390]
const CHUNK := 18.0
const VARIANTS := [0, 0, 1, 2, 2, 2]
var _rng := RandomNumberGenerator.new()


func scatter(terrain: Node3D, grid: GridMapModel, mask: Image) -> void:
	var groups := {}
	for index in PATCHES.size():
		_rng.seed = 371217 + index
		_scatter_patch(terrain, grid, mask, PATCHES[index], ATTEMPTS[index], groups)
	_make_batches(groups)


func _scatter_patch(terrain: Node3D, grid: GridMapModel, mask: Image, patch: Rect2,
		attempts: int, groups: Dictionary) -> void:
	for i in attempts:
		var center := patch.position + Vector2(_rng.randf(), _rng.randf()) * patch.size
		var variant: int = VARIANTS[_rng.randi_range(0, VARIANTS.size() - 1)]
		for j in _rng.randi_range(3, 11):
			var p := center + Vector2.from_angle(_rng.randf()*TAU) * _rng.randf_range(0.12, 2.2)
			var cell := Vector2i(p.floor())
			if _near_lane(grid, cell):
				continue
			var uv := (p - Vector2(0, -80)) / Vector2(196, 240)
			var field := mask.get_pixelv(Vector2i(uv * Vector2(mask.get_size())))
			if field.r > 0.12 or field.g > 0.63:
				continue
			var hit: Dictionary = terrain.sample_land(p)
			if hit.is_empty() or hit.normal.y < 0.85 or hit.position.y < 0.03 or terrain.is_tree_hit(hit):
				continue
			var key := Vector3i(floori(p.x / CHUNK), variant, floori(p.y / CHUNK))
			if not groups.has(key):
				groups[key] = []
			var size := _rng.randf_range(0.53, 1.26)
			var basis := Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3.ONE * size)
			groups[key].append(Transform3D(basis, hit.position - Vector3.UP * 0.043))


func _make_batches(groups: Dictionary) -> void:
	_rng.seed = 371218
	var material := ShaderMaterial.new()
	material.shader = LEAF
	var variants := [_cluster(0), _cluster(1), _cluster(2)]
	for key: Vector3i in groups:
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.mesh = variants[key.y]
		batch.instance_count = groups[key].size()
		for i in batch.instance_count:
			batch.set_instance_transform(i, groups[key][i])
		var node := MultiMeshInstance3D.new()
		node.multimesh = batch
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.material_override = material
		add_child(node)


func _cluster(variant: int) -> ArrayMesh:
	var mesh := SurfaceTool.new()
	mesh.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tip: Color = [Color("94b74e"), Color("b8c35d"), Color("74ad60")][variant]
	for i in 8:
		var axis := Vector3.RIGHT.rotated(Vector3.UP, i * 2.4)
		var across := axis.cross(Vector3.UP)
		var base := axis * _rng.randf_range(0.03, 0.21)
		var end := base + axis * _rng.randf_range(.05,.22) + Vector3.UP * _rng.randf_range(.22,.5)
		mesh.set_color(Color("295237"))
		mesh.add_vertex(base - across * .076)
		mesh.add_vertex(base + across * .076)
		mesh.set_color(tip)
		mesh.add_vertex(end)
		if variant == 1 and i < 3:
			mesh.set_color(Color("ffcf56") if i == 0 else Color("fff1b1"))
			for j in 5:
				mesh.add_vertex(end)
				mesh.add_vertex(end + Vector3.RIGHT.rotated(Vector3.UP, TAU*j/5.0)*.111 + Vector3.UP*.056)
				mesh.add_vertex(end + Vector3.RIGHT.rotated(Vector3.UP, TAU*(j+1)/5.0)*.111 + Vector3.UP*.056)
	return mesh.commit()


func _near_lane(grid: GridMapModel, cell: Vector2i) -> bool:
	for x in range(-1, 2):
		for y in range(-1, 2):
			if grid.is_walkable(cell + Vector2i(x, y)):
				return true
	return false

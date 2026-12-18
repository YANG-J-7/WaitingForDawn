extends Node3D

## 仅在候选场景装配。长十格、宽一格，原岩壁保持封闭，不向正式关卡写入资源。
const X := 145
const TOP := .87


func install(grid: GridMapModel) -> bool:
	for z in range(23, 33):
		var c := Vector2i(X, z)
		if not grid.is_walkable(c) or not grid.can_place(grid.cell_center(c), Vector2i.ONE):
			return false
	var sides := []
	for z in range(23, 33):
		var c := Vector2i(X, z)
		grid.set_terrain_cells([c], &"road", true, false, 1.0)
		if z == 27 or z == 32:
			grid.set_navigation_cell(c, 1 if z == 27 else 0)
		else:
			grid.set_navigation_cell(c, 0, 60 if z < 27 else 6, [0, 1])
		for dx in [-1, 1]:
			sides.append([[X, z], [X + dx, z]])
	grid.block_navigation_edges(sides)
	# 北侧斜路顶面从草皮升至上台。碰撞与可见石板共享三角面。
	var rise := TOP + .06
	var angle := -atan2(rise, 4.0)
	var ramp := _stone(25, (TOP - .06) * .5, Vector2(4, rise).length(), "b0a183")
	ramp.rotation.x = angle
	ramp.position -= ramp.basis.y * .6
	_stone(27.5, TOP - .6, 1, "d4bd91")
	for i in 10:
		_stone(28.2 + .4 * i, TOP - .07 * (i + 1) - .6, .4, "c2b597" if i % 2 else "d1c5a8")
	_stone(32.5, .10 - .6, 1, "b0a183")
	return true


func _stone(z: float, y: float, depth: float, tint: String) -> MeshInstance3D:
	var slab := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(1, 1.2, depth)
	slab.mesh = box
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(tint)
	slab.material_override = mat
	slab.position = Vector3(X + .5, y, z)
	add_child(slab)
	slab.create_trimesh_collision()
	return slab

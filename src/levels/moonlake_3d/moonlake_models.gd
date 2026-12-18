extends RefCounted
## 样区用可替换的原创灰盒网格核对轮廓、比例和受光。

var _materials: Dictionary = {}
var _buildings: Dictionary = {}


func resource_site(kind: StringName) -> Node3D:
	var model := Node3D.new()
	if kind == &"forest":
		for offset: Vector3 in [Vector3(-0.47, 0, -0.38), Vector3(0.49, 0, -0.24), Vector3(0.02, 0, 0.48)]:
			_cylinder(model, offset + Vector3.UP * 0.49, 0.11, 0.18, 0.98, "765a42")
			_cylinder(model, offset + Vector3.UP * 1.13, 0.02, 0.57, 1.15, "55763a")
			_cylinder(model, offset + Vector3.UP * 1.55, 0.0, 0.41, 0.92, "6b9047")
	else:
		var color := "9b775c" if kind == &"iron_deposit" else "adb1b1"
		_sphere(model, Vector3(-0.42, 0.25, 0.15), Vector3(0.94, 0.64, 0.89), color)
		_sphere(model, Vector3(0.36, 0.37, -0.16), Vector3(1.25, 0.89, 1.12), color)
	return model


func building(kind: StringName, footprint: Vector2i) -> Node3D:
	# 将已落位建筑的同材质零件合并，每种占地只生成一次。火光保留独立材质。
	var key := "%s/%d/%d" % [kind, footprint.x, footprint.y]
	if not _buildings.has(key):
		var source := building_preview(kind, footprint)
		var groups := {}
		for piece: MeshInstance3D in source.get_children():
			var material := piece.material_override
			if not groups.has(material):
				groups[material] = SurfaceTool.new()
			groups[material].append_from(piece.mesh, 0, piece.transform)
		source.free()
		var meshes := {}
		for material: Material in groups:
			meshes[material] = groups[material].commit()
		_buildings[key] = meshes
	var model := Node3D.new()
	for material: Material in _buildings[key]:
		var part := MeshInstance3D.new()
		part.mesh = _buildings[key][material]
		part.material_override = material
		model.add_child(part)
	return model


func building_preview(kind: StringName, footprint: Vector2i) -> Node3D:
	var model := Node3D.new()
	var width := float(footprint.x)
	var depth := float(footprint.y)
	match kind:
		&"town_hall":
			_box(model, Vector3(0, 0.14, 0), Vector3(width - 0.16, 0.28, depth - 0.24), "87857b")
			_house(model, Vector3(0, 0.28, -0.19), Vector2(2.94, 2.88), 1.39, "b94f37")
			_box(model, Vector3(0, 0.25, 1.62), Vector3(1.04, 0.20, 0.72), "aea08a")
			_ember(model, Vector3(-0.93, 0.35, 1.67))
			_ember(model, Vector3(0.93, 0.35, 1.67))
			_box(model, Vector3(0, 2.72, -1.02), Vector3(0.05, 0.55, 0.05), "4d3a2c")
			_box(model, Vector3(0.24, 2.98, -1.02), Vector3(0.48, 0.26, 0.065), "a93c32")
		&"arrow_tower":
			_box(model, Vector3(0, 0.17, 0), Vector3(width * 0.92, 0.34, depth * 0.92), "938e79")
			for x: float in [-0.30, 0.30]:
				for z: float in [-0.30, 0.30]:
					_box(model, Vector3(x, 1.03, z), Vector3(0.18, 1.76, 0.18), "825639")
			_box(model, Vector3(0, 1.65, 0), Vector3(0.93, 0.33, 0.94), "685946")
			_roof(model, Vector3(0, 2.13, 0), 1.08, 1.11, 0.45, "537b86")
			_ember(model, Vector3(0, 1.81, 0.44))
		&"wall":
			_box(model, Vector3(0, 0.18, 0), Vector3(width * 0.98, 0.36, depth * 0.98), "858779")
			_box(model, Vector3(0, 0.41, 0), Vector3(width * 0.88, 0.22, depth * 0.88), "9e9c8b")
			for x: float in [-0.26, 0.26]:
				for z: float in [-0.26, 0.26]:
					_box(model, Vector3(x, 0.60, z), Vector3(0.24, 0.25, 0.24), "b1ab96")
		&"farm":
			_box(model, Vector3(0, 0.06, 0), Vector3(width * 0.95, 0.12, depth * 0.96), "866349")
			_house(model, Vector3(-0.39, 0.10, -0.20), Vector2(0.87, 1.17), 0.76, "539296")
			for row in 4:
				var z := -0.67 + row * 0.43
				_box(model, Vector3(0.48, 0.14, z), Vector3(0.70, 0.14, 0.16), "c79c51")
				for clump in 3:
					_sphere(model, Vector3(0.24 + clump * 0.23, 0.25, z), Vector3(0.17, 0.28, 0.19), "e2bc60")
		_:
			var roof := "6c7f72" if kind == &"barracks" else "a27453"
			_box(model, Vector3(0, 0.10, 0), Vector3(width * 0.94, 0.20, depth * 0.94), "949482")
			_house(model, Vector3(0, 0.17, -0.08), Vector2(width * 0.73, depth * 0.69), maxf(0.8, width * 0.41), roof)
	return model


func person(kind: StringName) -> Node3D:
	var model := Node3D.new()
	var coat := "739883" if kind == &"farmer_hat" else "a17665"
	if kind == &"guard":
		coat = "58788c"
	_sphere(model, Vector3(0, 0.68, 0), Vector3(0.65, 0.82, 0.50), coat)
	_sphere(model, Vector3(0, 1.29, -0.04), Vector3(0.59, 0.60, 0.53), "e3b58b")
	if kind == &"farmer_hat":
		_cylinder(model, Vector3(0, 1.51, -0.025), 0.46, 0.42, 0.08, "cca459")
		_cylinder(model, Vector3(0, 1.63, -0.025), 0.24, 0.29, 0.19, "e1bb70")
	elif kind == &"guard":
		_sphere(model, Vector3(0, 1.50, -0.04), Vector3(0.65, 0.36, 0.62), "a8ac9f")
		_box(model, Vector3(0.44, 0.71, -0.10), Vector3(0.30, 0.57, 0.15), "6d8389").rotation.z = 0.16
	else:
		_sphere(model, Vector3(0, 1.47, 0.04), Vector3(0.62, 0.37, 0.58), "eee0c4")
		_sphere(model, Vector3(0, 1.19, 0.20), Vector3(0.48, 0.65, 0.35), "eee0c4")
	for i in 2:
		var side := float(i) * 2.0 - 1.0
		var leg := Node3D.new()
		leg.name = "Leg%d" % i
		leg.position = Vector3(0.14 * side, 0.39, 0)
		model.add_child(leg)
		_box(leg, Vector3(0, -0.19, 0), Vector3(0.22, 0.35, 0.27), "58463c")
		_sphere(model, Vector3(0.34 * side, 0.70, -0.02), Vector3(0.23, 0.34, 0.25), "d9aa80")
	var cargo := _box(model, Vector3(0, 0.77, 0.29), Vector3(0.46, 0.48, 0.30), "ab7f48")
	cargo.name = "Cargo"
	cargo.hide()
	return model


func wolf() -> Node3D:
	var model := Node3D.new()
	_sphere(model, Vector3(0, 0.64, 0.04), Vector3(0.62, 0.63, 1.11), "51505c")
	_sphere(model, Vector3(0, 0.76, -0.49), Vector3(0.70, 0.73, 0.63), "69626a")
	_sphere(model, Vector3(0, 0.59, -0.82), Vector3(0.47, 0.39, 0.57), "4f424f")
	_box(model, Vector3(0, 0.62, -1.10), Vector3(0.28, 0.21, 0.11), "352c39")
	for side: float in [-1.0, 1.0]:
		_cylinder(model, Vector3(side * 0.22, 1.14, -0.53), 0.015, 0.14, 0.30, "676070").rotation.z = -side * 0.22
		_sphere(model, Vector3(side * 0.26, 0.78, -0.76), Vector3(0.11, 0.08, 0.13), "e79955")
		_cylinder(model, Vector3(side * 0.17, 0.45, -0.91), 0.063, 0.012, 0.17, "dcd0aa")
	for crest in 3:
		_cylinder(model, Vector3(0, 0.98, -0.18 + crest * 0.26), 0.019, 0.13, 0.25, "ad7770")
	_sphere(model, Vector3(0, 0.53, 0.77), Vector3(0.18, 0.23, 0.65), "5c5260").rotation.x = 0.48
	for i in 4:
		var leg := Node3D.new()
		leg.name = "Leg%d" % i
		leg.position = Vector3(-0.21 if i % 2 == 0 else 0.21, 0.63, -0.37 if i < 2 else 0.35)
		model.add_child(leg)
		_box(leg, Vector3(0, -0.29, 0.02), Vector3(0.20, 0.57, 0.22), "524953")
	return model


func _house(model: Node3D, at: Vector3, footprint: Vector2, height: float, roof: String) -> void:
	_box(model, at + Vector3(0, height * 0.46, 0), Vector3(footprint.x, height * 0.92, footprint.y), "d3b68a")
	_box(model, at + Vector3(0, height * 0.11, 0), Vector3(footprint.x + 0.06, height * 0.22, footprint.y + 0.04), "8b887b")
	for side: float in [-1.0, 1.0]:
		_box(model, at + Vector3(side * footprint.x * 0.45, height * 0.48, footprint.y * 0.505), Vector3(0.11, height * 0.86, 0.08), "73513d")
		_box(model, at + Vector3(side * footprint.x * 0.29, height * 0.56, footprint.y * 0.51), Vector3(0.20, 0.25, 0.09), "eac36c")
	_box(model, at + Vector3(0, height * 0.32, footprint.y * 0.51), Vector3(0.34 * footprint.x, height * 0.62, 0.11), "714c3a")
	_roof(model, at + Vector3(0, height * 0.91, 0), footprint.x + 0.20, footprint.y + 0.24, height * 0.50, roof)


func _roof(model: Node3D, at: Vector3, width: float, depth: float, rise: float, color: String) -> void:
	var pitch := atan2(rise, depth * 0.5)
	var slope := Vector2(depth * 0.5, rise).length()
	for side: float in [-1.0, 1.0]:
		var tile := _box(model, at + Vector3(0, rise * 0.5, side * depth * 0.25), Vector3(width, 0.15, slope), color)
		tile.rotation.x = side * pitch
		for course in 3:
			var across := (course + 0.5) / 3.0
			_box(model, at + Vector3(0, rise * (1.0 - across) + 0.09, side * depth * across * 0.5),
				Vector3(width + 0.03, 0.047, 0.060), color).rotation.x = side * pitch
	_cylinder(model, at + Vector3(0, rise + 0.054, 0), 0.084, 0.084, width, color).rotation.z = PI * 0.5


func _ember(model: Node3D, at: Vector3) -> void:
	_cylinder(model, at, 0.16, 0.11, 0.22, "695241")
	var flame := _sphere(model, at + Vector3(0, 0.18, 0), Vector3(0.19, 0.32, 0.19), "ffba52")
	var material := flame.material_override.duplicate() as StandardMaterial3D
	material.emission_enabled = true
	material.emission = Color("ff9f45")
	flame.material_override = material


func _box(parent: Node3D, at: Vector3, size: Vector3, color: String) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	return _place(parent, at, mesh, color)


func _sphere(parent: Node3D, at: Vector3, size: Vector3, color: String) -> MeshInstance3D:
	var mesh := SphereMesh.new()
	mesh.radial_segments = 10
	mesh.rings = 5
	var instance := _place(parent, at, mesh, color)
	instance.scale = size
	return instance


func _cylinder(parent: Node3D, at: Vector3, top: float, bottom: float, height: float, color: String) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = top
	mesh.bottom_radius = bottom
	mesh.height = height
	mesh.radial_segments = 10
	mesh.rings = 1
	return _place(parent, at, mesh, color)


func _place(parent: Node3D, at: Vector3, mesh: PrimitiveMesh, color: String) -> MeshInstance3D:
	if not _materials.has(color):
		var material := StandardMaterial3D.new()
		material.albedo_color = Color(color)
		material.roughness = 0.91
		_materials[color] = material
	var piece := MeshInstance3D.new()
	piece.mesh = mesh
	piece.position = at
	piece.material_override = _materials[color]
	parent.add_child(piece)
	return piece

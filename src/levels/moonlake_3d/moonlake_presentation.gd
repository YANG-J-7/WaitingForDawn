extends Node3D

const Terrain = preload("res://src/levels/moonlake_3d/moonlake_terrain.gd")
const CoastTerrain = preload("res://src/levels/moonlake_3d/moonlake_coast_terrain.gd")
const Models = preload("res://src/levels/moonlake_3d/moonlake_models.gd")
const Layout = preload("res://src/gameplay/buildings/map_layout.gd")
const COAST_MINIMAP_WIDTH := 120.0

var game: Node2D
var terrain: Node3D
var camera: Camera3D
var actor_models: Dictionary[int, Dictionary] = {}
var _models := Models.new()
var _environment: Environment
var _key_light: DirectionalLight3D
var _overlay: Node3D
var _ghost: Node3D
var _ghost_kind: StringName
var _outline: MeshInstance3D
var _outline_material: StandardMaterial3D
var _outline_cell := Vector2.INF
var _outline_footprint := Vector2i.ZERO
var _coastal_map := false
var _site_labels: Dictionary[ResourceSite, Label3D] = {}


func configure(owner_game: Node2D, coastal_map: bool) -> void:
	game = owner_game
	_coastal_map = coastal_map
	terrain = CoastTerrain.new() if _coastal_map else Terrain.new()
	add_child(terrain)
	terrain.build(game.map_runtime, game.grid_map_model)
	_build_lighting()
	if _coastal_map:
		# 等地形碰撞体同步后再安放资源点标记。
		_build_coast_sites.call_deferred()
	else:
		_build_forest()
	camera = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.far = 420.0
	add_child(camera)
	camera.make_current()
	game.map_camera.view_camera = camera
	game.map_camera.terrain = terrain
	game.map_camera.sync_view()
	_configure_minimap()
	_overlay = Node3D.new()
	add_child(_overlay)
	_outline = MeshInstance3D.new()
	_outline_material = StandardMaterial3D.new()
	_outline_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_outline_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_outline.material_override = _outline_material
	_outline.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_overlay.add_child(_outline)


func _configure_minimap() -> void:
	# 小地图从正上方绘制同一个场景，留出山脚和两端接湖的范围。
	var cells := CoastTerrain.SCENIC_CELLS if _coastal_map else (
		Rect2(Vector2.ZERO, Vector2(terrain.grid_size)).grow_individual(44.0, 50.0, 8.0, 50.0)
	)
	var preview := SubViewport.new()
	preview.world_3d = get_world_3d()
	preview.size = Vector2i(cells.size * 2.0)
	preview.render_target_update_mode = SubViewport.UPDATE_ONCE
	var top := Camera3D.new()
	top.projection = Camera3D.PROJECTION_ORTHOGONAL
	top.size = cells.size.y
	top.far = 240.0
	top.rotation_degrees.x = -90.0
	var center := cells.get_center()
	top.position = Vector3(center.x, 120.0, center.y)
	preview.add_child(top)
	var bounds := Rect2(cells.position * Terrain.CELL_SIZE, cells.size * Terrain.CELL_SIZE)
	game.map_camera.scenic_bounds = bounds
	var navigation := game.get_node("HUD/MapNavigation")
	if _coastal_map:
		game.map_camera.placement_ray_layers = Terrain.PICK_LAYER | Terrain.SCENERY_LAYER
		navigation.replace_preview(preview, bounds, COAST_MINIMAP_WIDTH)
	else:
		navigation.replace_preview(preview, bounds)
	top.make_current()


func _process(delta: float) -> void:
	if game == null:
		return
	game.map_camera.sync_view()
	_update_lighting()
	var active: Dictionary[int, bool] = {}
	var city: Node2D = game.get_node_or_null("TownHallVisual")
	if game.city_placed and is_instance_valid(city) and not city.is_queued_for_deletion():
		_present(city, &"town_hall", active, delta)
	for building: ResourceBuilding in game.settlement_builder.placed_buildings():
		_present(building, building.definition.card_id, active, delta)
	for wall: BarrierWall in game.wall_manager.active_walls():
		_present(wall, &"wall", active, delta)
	for tower: ArrowTower in [game.arrow_tower] + game.additional_towers:
		if tower.visible and tower.enabled:
			_present(tower, &"arrow_tower", active, delta)
	for barracks: Barracks in [game.barracks] + game.additional_barracks:
		if not barracks.is_built():
			continue
		_present(barracks, &"barracks", active, delta)
		for guard: BarracksGuard in barracks.active_guards():
			_present(guard, &"guard", active, delta)
	for farmer: FarmerAgent in game.farmer_manager.active_farmers():
		var kind := &"farmer_scarf" if posmod(farmer.farmer_index, 5) in [1, 3] else &"farmer_hat"
		_present(farmer, kind, active, delta)
	for enemy: EnemyActor in game.wave_controller.enemies:
		_present(enemy, &"wolf", active, delta)
	for id: int in actor_models.keys():
		if active.has(id):
			continue
		actor_models[id].model.queue_free()
		actor_models.erase(id)
	_update_overlay()


func _present(entity: Node2D, kind: StringName, active: Dictionary[int, bool], delta: float) -> void:
	if not is_instance_valid(entity) or entity.is_queued_for_deletion():
		return
	var id := entity.get_instance_id()
	active[id] = true
	var moving := kind in [&"wolf", &"farmer_hat", &"farmer_scarf", &"guard"]
	var point := entity.global_position
	if not actor_models.has(id):
		var model := _models.wolf() if kind == &"wolf" else (
			_models.person(kind) if moving else _models.building(kind, Layout.footprint_for_card(kind))
		)
		model.name = String(kind) + "_" + str(id)
		model.position = terrain.to_scene_point(point)
		add_child(model)
		actor_models[id] = {"model": model, "point": point, "stride": 0.0}
	var record: Dictionary = actor_models[id]
	var model: Node3D = record.model
	model.position = terrain.to_scene_point(point)
	if moving:
		var displacement: Vector2 = point - record.point
		var step := displacement.length()
		if step > 0.04:
			var facing := atan2(-displacement.x, -displacement.y)
			model.rotation.y = lerp_angle(model.rotation.y, facing, minf(delta * 18.0, 1.0))
			record.stride = fmod(record.stride + step * (0.12 if kind == &"wolf" else 0.18), TAU)
		for i in 4 if kind == &"wolf" else 2:
			var leg := model.get_node("Leg%d" % i) as Node3D
			var phase: float = record.stride + PI * float(i % 2 if i < 2 else 1 - i % 2)
			var swing := sin(phase) * 0.38
			if _coastal_map and kind == &"wolf":
				# 纵向贴地不改变摆腿的前后位移。落脚相贴地，迈步相保留抬爪。
				var angle := swing if step > 0.04 else move_toward(asin(leg.basis.y.z), 0.0, delta * 5.0)
				_ground_paw(leg, angle, maxf(0.0, cos(phase)) * .06 if step > .04 else 0.0)
			else:
				leg.rotation.x = swing if step > 0.04 else move_toward(leg.rotation.x, 0.0, delta * 5.0)
		if entity is FarmerAgent:
			model.get_node("Cargo").visible = entity.carried_amount > 0
	record.point = point


func _ground_paw(leg: Node3D, angle: float, lift: float) -> void:
	var piece := leg.get_child(0) as MeshInstance3D
	var sole := piece.position + Vector3.DOWN * (piece.mesh as BoxMesh).size.y * .5
	var rotation_basis := Basis(Vector3.RIGHT, angle)
	var offset := rotation_basis * sole
	var point := leg.global_position + leg.get_parent_node_3d().global_basis * offset
	var hit: Dictionary = terrain.sample_land(Vector2(point.x, point.z))
	var scale_y := 1.0
	if not hit.is_empty() and absf(hit.position.y - point.y) < .35:
		scale_y = clampf((leg.global_position.y - hit.position.y - lift) / -offset.y, .5, 1.65)
	leg.basis = rotation_basis.scaled(Vector3(1, scale_y, 1))


func _build_lighting() -> void:
	_environment = Environment.new()
	_environment.background_mode = Environment.BG_COLOR
	_environment.background_color = Color("283d47")
	_environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	var atmosphere := WorldEnvironment.new()
	atmosphere.environment = _environment
	add_child(atmosphere)
	_key_light = DirectionalLight3D.new()
	_key_light.shadow_enabled = true
	_key_light.directional_shadow_max_distance = 310.0
	_key_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	if _coastal_map:
		# 用背面写入海岸阴影，避免低坡自投影形成条纹。
		_key_light.shadow_reverse_cull_face = true
		_key_light.shadow_bias = 0.24
		_key_light.shadow_normal_bias = 0.7
		_key_light.directional_shadow_blend_splits = true
	add_child(_key_light)
	_update_lighting()


func _update_lighting() -> void:
	var progress := clampf(RunState.campaign_elapsed_seconds / RunState.CAMPAIGN_DURATION_SECONDS, 0.0, 1.0)
	if _coastal_map:
		terrain.understory.visible = game.map_camera.zoom.x >= 0.28
		terrain.update_lighting(_environment, _key_light, progress)
		return
	var dawn := smoothstep(0.88, 1.0, progress)
	_environment.ambient_light_color = Color("a8bdd4").lerp(Color("f4e2c4"), dawn)
	_environment.ambient_light_energy = lerpf(0.65, 0.79, dawn)
	_key_light.light_color = Color("cadfff").lerp(Color("ffd2a0"), dawn)
	_key_light.light_energy = lerpf(0.79, 1.06, dawn)
	_key_light.rotation_degrees = Vector3(lerpf(-46.0, -34.0, dawn), lerpf(-54.0, 64.0, progress), 0.0)


func _build_coast_sites() -> void:
	await get_tree().physics_frame
	await get_tree().process_frame
	if not is_inside_tree():
		return
	for site: ResourceSite in game.resource_sites:
		var marker := _models.resource_site(site.site_type)
		marker.position = terrain.to_scene_point(site.position)
		add_child(marker)
		var label := Label3D.new()
		label.text = site.display_name
		label.position.y = 2.6
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.pixel_size = 0.018
		label.hide()
		marker.add_child(label)
		_site_labels[site] = label


func _build_forest() -> void:
	var random := RandomNumberGenerator.new()
	random.seed = 121208
	var trunks: Array[Transform3D] = []
	var broadleaves: Array[Transform3D] = []
	var pines: Array[Transform3D] = []
	var rocks: Array[Transform3D] = []
	var planted: Array[Vector2] = []
	var forest: Node2D = game.terrain_grid_layer.forest
	if forest != null:
		for prop: Sprite2D in forest.prop_sprites:
			# 曲线山脚由外围树林沿坡面补植，去掉旧地图边缘的笔直饰树行。
			if prop.has_meta("edge_tree"):
				continue
			var at: Vector3 = terrain.to_scene_point(prop.position)
			if "boulder" in prop.name or "cracked" in prop.name or "layered" in prop.name:
				var scale_factor := random.randf_range(0.60, 1.36)
				var dimensions := Vector3(1.07, 0.55, 0.82) * scale_factor
				rocks.append(Transform3D(Basis.from_scale(dimensions), at + Vector3.UP * dimensions.y * 0.35))
			else:
				planted.append(prop.position)
	for cell: Vector2i in game.grid_map_model.cells_of_type(&"forest"):
		if (cell.x + cell.y * 2) % 5 != 0:
			continue
		var center: Vector2 = game.grid_map_model.cell_center(cell)
		if not planted.any(func(existing: Vector2) -> bool: return existing.distance_squared_to(center) < 55.0 * 55.0):
			planted.append(center)
	_plant_scenic_forest(planted, random)
	for point: Vector2 in planted:
		var jitter := Vector2(random.randf_range(-0.22, 0.22), random.randf_range(-0.22, 0.22))
		var root: Vector2 = terrain.scenic_tree_position(point)
		var at: Vector3 = terrain.to_scene_point(root + jitter * Terrain.CELL_SIZE)
		var height := random.randf_range(2.1, 4.0)
		trunks.append(Transform3D(Basis.from_scale(Vector3(0.25, height * 0.58, 0.25)), at + Vector3.UP * height * 0.29))
		var pine_ratio := 0.72 if at.y > 3.0 else 0.32
		if random.randf() < pine_ratio:
			for tier in 3:
				var spread := height * (0.50 - tier * 0.115)
				var cone := Vector3(spread, height * 0.43, spread)
				pines.append(Transform3D(Basis.from_scale(cone), at + Vector3.UP * height * (0.47 + tier * 0.19)))
		else:
			for ring in 3:
				var angle := float(ring) * TAU / 3.0
				var offset := Vector3(cos(angle) * 0.29, height * (0.67 + ring * 0.060), sin(angle) * 0.29)
				var crown := Vector3(height * 0.62, height * 0.54, height * 0.64)
				broadleaves.append(Transform3D(Basis.from_scale(crown), at + offset))
	var bark := CylinderMesh.new()
	bark.top_radius = 0.33
	bark.bottom_radius = 0.55
	bark.radial_segments = 7
	_grove(bark, trunks, Color("765a42"), false)
	var leaf := SphereMesh.new()
	leaf.radial_segments = 8
	leaf.rings = 5
	_grove(leaf, broadleaves, Color("5a833f"), true)
	var needle := CylinderMesh.new()
	needle.top_radius = 0.0
	needle.bottom_radius = 0.55
	needle.radial_segments = 7
	_grove(needle, pines, Color("426d46"), true)
	var boulder := SphereMesh.new()
	boulder.radial_segments = 5
	boulder.rings = 3
	_grove(boulder, rocks, Color("858476"), true)


func _plant_scenic_forest(planted: Array[Vector2], random: RandomNumberGenerator) -> void:
	var size: Vector2i = terrain.grid_size
	var playable := Rect2(Vector2.ZERO, Vector2(size))
	var stands := FastNoiseLite.new()
	stands.seed = 12047
	stands.frequency = 0.065
	for z in range(-42, size.y + 43, 4):
		for x in range(-42, size.x + 9, 4):
			var point := Vector2(x + random.randf_range(-1.2, 1.2), z + random.randf_range(-1.2, 1.2))
			if playable.grow(2.7).has_point(point) or not terrain.can_plant_scenery(point):
				continue
			var edge := point.clamp(playable.position, playable.end)
			var density := lerpf(-0.31, 0.21, smoothstep(8.0, 43.0, point.distance_to(edge)))
			if stands.get_noise_2dv(point) >= density:
				planted.append(point * Terrain.CELL_SIZE)


func _grove(mesh: PrimitiveMesh, transforms: Array[Transform3D], color: Color, variation: bool) -> void:
	var instance := MultiMeshInstance3D.new()
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_colors = true
	batch.mesh = mesh
	batch.instance_count = transforms.size()
	for i in transforms.size():
		batch.set_instance_transform(i, transforms[i])
		batch.set_instance_color(i, color.lightened((i % 7) * 0.023) if variation else color)
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 0.94
	instance.multimesh = batch
	instance.material_override = material
	add_child(instance)


func job_at_screen(point: Vector2) -> StringName:
	if not game.map_camera.screen_view_rect().has_point(point):
		return &""
	var origin := camera.project_ray_origin(point)
	var finish := origin + camera.project_ray_normal(point) * camera.far
	var nearest := origin.distance_to(finish)
	var ground := camera.get_world_3d().direct_space_state.intersect_ray(
		PhysicsRayQueryParameters3D.create(origin, finish, Terrain.PICK_LAYER)
	)
	if not ground.is_empty():
		nearest = origin.distance_to(ground.position)
	var chosen: StringName = &""
	for job: StringName in game.wave_economy.job_order:
		var target: Node2D = game.wave_economy.job_target(job)
		if not is_instance_valid(target) or not actor_models.has(target.get_instance_id()):
			continue
		var model: Node3D = actor_models[target.get_instance_id()].model
		var box := AABB()
		for part: Node3D in model.get_children():
			if part is MeshInstance3D:
				box = box.merge(part.transform * part.get_aabb())
		var hit: Variant = (model.global_transform * box).intersects_segment(origin, finish)
		if hit != null and origin.distance_to(hit) < nearest:
			nearest = origin.distance_to(hit)
			chosen = job
	return chosen


func _update_overlay() -> void:
	var card: OpeningCardDefinition = game.placement_overlay.dragged_card
	for site: ResourceSite in _site_labels:
		var label := _site_labels[site]
		label.get_parent().visible = not site.is_occupied()
		label.visible = card != null and site.accepts(card)
	var point := Vector2.INF
	var footprint := Vector2i.ZERO
	if card != null:
		var cursor: Vector2 = game.map_camera.screen_to_world(get_viewport().get_mouse_position())
		if cursor.is_finite():
			var preview: Dictionary = game.placement_preview(card, cursor)
			point = preview.position
			footprint = preview.footprint
			_place_ghost(card.card_id, point, footprint)
			_outline_material.albedo_color = Color("89e7ae") if preview.valid else Color("ff7967")
	elif not game.selected_job_id.is_empty():
		var target: Node2D = game.wave_economy.job_target(game.selected_job_id)
		if is_instance_valid(target) and actor_models.has(target.get_instance_id()):
			point = target.global_position
			footprint = Layout.footprint_for_card(target.definition.card_id) if target is ResourceBuilding else Vector2i.ONE
			_outline_material.albedo_color = Color("ffd482")
	if _ghost != null:
		_ghost.visible = card != null and point.is_finite()
	_outline.visible = point.is_finite() and footprint != Vector2i.ZERO
	if _outline.visible and (point != _outline_cell or footprint != _outline_footprint):
		_outline_cell = point
		_outline_footprint = footprint
		_outline.mesh = _outline_mesh(point, footprint)


func _place_ghost(kind: StringName, point: Vector2, footprint: Vector2i) -> void:
	if _ghost == null or _ghost_kind != kind:
		if _ghost != null:
			_ghost.queue_free()
		_ghost = _models.building_preview(kind, footprint)
		_ghost_kind = kind
		for piece: Node3D in _ghost.get_children():
			if piece is MeshInstance3D:
				var translucent := piece.material_override.duplicate() as StandardMaterial3D
				translucent.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				translucent.albedo_color.a = 0.46
				piece.material_override = translucent
				piece.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_overlay.add_child(_ghost)
	_ghost.position = terrain.to_scene_point(point)


func _outline_mesh(point: Vector2, footprint: Vector2i) -> ImmediateMesh:
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for cell: Vector2i in game.grid_map_model.footprint_cells(point, footprint):
		var y: float = terrain.height_at(game.grid_map_model.cell_center(cell)) + 0.055
		var a := Vector3(cell.x + 0.04, y, cell.y + 0.04)
		var b := Vector3(cell.x + 0.96, y, cell.y + 0.04)
		var c := Vector3(cell.x + 0.96, y, cell.y + 0.96)
		var d := Vector3(cell.x + 0.04, y, cell.y + 0.96)
		if _coastal_map:
			a = _grounded_corner(a)
			b = _grounded_corner(b)
			c = _grounded_corner(c)
			d = _grounded_corner(d)
		for vertex: Vector3 in [a, b, b, c, c, d, d, a]:
			mesh.surface_add_vertex(vertex)
	mesh.surface_end()
	return mesh


func _grounded_corner(point: Vector3) -> Vector3:
	point.y = terrain.height_at(Vector2(point.x, point.z) * Terrain.CELL_SIZE) + 0.075
	return point

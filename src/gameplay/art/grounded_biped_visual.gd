class_name GroundedBipedVisual
extends Sprite2D
## 地面双足单位由同一帧驱动本体、承重脚点与地影。

const CELL := 256.0
const ORIGIN := Vector2(128.0, 234.0)
const RUN_FRAMES := 4
const RUN_FRAME_DISTANCE := 8.8
const IDLE_SETTLE_SECONDS := 0.075
const BACK_ANGLE := atan(0.25)
const FACING_MARGIN := PI / 36.0
const SURFACE = preload("res://src/gameplay/art/farmer_surface.gdshader")
const CAST = preload("res://src/gameplay/art/farmer_shadow.gdshader")
const OptionalArt = preload("res://src/gameplay/art/optional_art.gd")
const SHADOW_ROWS := [-0.22, 0.0, 0.13, 0.32, 0.54, 0.75, 0.96, 1.18, 1.38]

var variant_name: StringName
var standing_height: float
var _world_height: float
var _poses: Array
var lighting: WorldLighting
var shadow: Polygon2D
var _surface := ShaderMaterial.new()
var _shade := ShaderMaterial.new()
var _visible_contacts: Array[Vector2] = []
var _stance := 0
var _run_distance := 0.0
var _idle_time := 0.0
var _last_position := Vector2.INF
var _frame_changed := true
var _pose_has_contact := true
var _uses_atlas := false


func configure_sprite(variant: StringName, atlas: Texture2D, pose_data: Dictionary, height: float, world_lighting: WorldLighting) -> void:
	variant_name = variant
	lighting = world_lighting
	_uses_atlas = atlas != null
	if not _uses_atlas:
		var color := Color("8eb9dd") if variant == &"guard" else Color("e4c083")
		if variant == &"female":
			color = Color("c8a1ab")
		texture = OptionalArt.marker(color)
		standing_height = texture.get_height()
		offset = Vector2(-texture.get_width() * 0.5, -standing_height * 0.5)
		scale = Vector2.ONE * height / standing_height
		return
	texture = atlas
	hframes = 4
	vframes = 3
	centered = false
	offset = -ORIGIN
	frame = 0
	flip_h = false
	_stance = 0
	_run_distance = 0.0
	_idle_time = 0.0
	_frame_changed = true
	standing_height = pose_data.standing_height
	_poses = pose_data.feet
	_world_height = height
	scale = Vector2.ONE * (_world_height / standing_height)
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_surface.shader = SURFACE
	material = _surface
	if is_instance_valid(shadow):
		shadow.texture = texture
	if is_inside_tree():
		_update_light()


func _ready() -> void:
	if not _uses_atlas or not is_instance_valid(lighting):
		return
	light_mask = WorldLighting.ACTOR_LIGHT_MASK
	var ground := lighting.actor_ground_layer()
	if ground != null:
		shadow = Polygon2D.new()
		shadow.name = name + "GroundShadow"
		shadow.material = _shade
		shadow.texture = texture
		shadow.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		_shade.shader = CAST
		ground.add_actor_projection(shadow, global_position)
	lighting.main_light_changed.connect(_update_light)
	visibility_changed.connect(_sync_shadow_visibility)
	set_notify_transform(true)
	_update_light()


func _exit_tree() -> void:
	if is_instance_valid(shadow) and not shadow.is_queued_for_deletion():
		shadow.hide()
		shadow.queue_free()


func advance_pose(movement: Vector2, delta: float) -> void:
	if not _uses_atlas:
		return
	var wanted_frame := _stance
	var mirror := false
	if movement.length_squared() > 0.0001:
		_idle_time = 0.0
		var distance := movement.length()
		var previous_left := _stance in [1, 2]
		var left_limit := sin(FACING_MARGIN) * distance
		var left := movement.x < left_limit if previous_left else movement.x < -left_limit
		var previous_back := _stance in [2, 3]
		var back_limit := BACK_ANGLE - FACING_MARGIN if previous_back else BACK_ANGLE + FACING_MARGIN
		var back := atan2(-movement.y, absf(movement.x)) > back_limit
		_stance = (2 if left else 3) if back else int(left)
		var run_row := 2 if back else 1
		wanted_frame = run_row * RUN_FRAMES + floori(_run_distance / RUN_FRAME_DISTANCE)
		mirror = left
		_run_distance = fposmod(_run_distance + distance, RUN_FRAME_DISTANCE * RUN_FRAMES)
	else:
		_idle_time += delta
		if _idle_time < IDLE_SETTLE_SECONDS:
			wanted_frame = frame
			mirror = flip_h
		else:
			_run_distance = 0.0
	if frame != wanted_frame or flip_h != mirror:
		frame = wanted_frame
		flip_h = mirror
		_frame_changed = true
	if _frame_changed or _last_position != global_position:
		_update_light()


func _notification(what: int) -> void:
	if _uses_atlas and what == NOTIFICATION_TRANSFORM_CHANGED and global_position != _last_position:
		_update_light()


func _sync_shadow_visibility() -> void:
	if is_instance_valid(shadow):
		shadow.visible = is_visible_in_tree() and is_instance_valid(lighting) and lighting.lighting_enabled


func _update_light() -> void:
	_last_position = global_position
	var sample := lighting.main_light_sample() if is_instance_valid(lighting) else {}
	_surface.set_shader_parameter("key_enabled", not sample.is_empty())
	_surface.set_shader_parameter("frame_column", float(frame % 4))
	_surface.set_shader_parameter("mirror", flip_h)
	if _frame_changed:
		_visible_contacts.clear()
		_pose_has_contact = frame < _poses.size() and not _poses[frame].is_empty()
		for foot: Vector2 in _poses[frame] if _pose_has_contact else []:
			var point := foot
			if flip_h:
				point.x = CELL - point.x
			_visible_contacts.append((point - ORIGIN) * scale.x)
		if _visible_contacts.is_empty():
			push_warning("单位 %s 的动作帧 %d 缺少承重脚点" % [variant_name, frame])
			_visible_contacts.append(Vector2.ZERO)
		_visible_contacts.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
		_frame_changed = false
	if is_instance_valid(shadow):
		shadow.visible = is_visible_in_tree() and not sample.is_empty()
	if sample.is_empty():
		return
	var key := lighting.actor_key_direction_at(global_position, sample)
	var color: Color = sample.color
	var dawn: float = sample.dawn_weight
	var energy: float = sample.energy
	_surface.set_shader_parameter("key_direction", key)
	_surface.set_shader_parameter("key_color", Vector3(color.r, color.g, color.b))
	_surface.set_shader_parameter("key_strength", WorldLighting.actor_key_strength_at(global_position, sample))
	_surface.set_shader_parameter("dawn_weight", dawn)
	if is_instance_valid(shadow):
		_update_shadow(-key, dawn, energy)


func _update_shadow(direction: Vector2, dawn: float, energy: float) -> void:
	var foot := _visible_contacts[0]
	var slope := 0.0
	var projection := WorldLighting.actor_shadow_vector(-direction, dawn) * _world_height
	var has_direction := not direction.is_zero_approx()
	if not has_direction:
		direction = Vector2.DOWN
		projection = direction * 5.0
	var contact_depth := 6.3
	if _visible_contacts.size() == 2:
		var second := _visible_contacts[1]
		slope = (second.y - foot.y) / maxf(2.0, second.x - foot.x)
		contact_depth += absf((second - foot).dot(direction)) * 0.5
		foot = (foot + second) * 0.5
	var across := Vector2(direction.y, -direction.x) * 0.76
	var box := Vector2(frame_coords) * CELL
	var points := PackedVector2Array()
	var coordinates := PackedVector2Array()
	var triangles: Array[PackedInt32Array] = []
	# 投影横轴固定，条带互不交叠。近脚段包住实际鞋底，交由材质单独计算接触暗部。
	for t in SHADOW_ROWS:
		var row_offset := projection * maxf(0.0, t)
		if t < 0.0:
			row_offset = -direction * contact_depth
		for sprite_x in [0.0, CELL]:
			var lateral: float = (sprite_x - ORIGIN.x) * scale.x - foot.x
			var sole_y := foot.y + slope * lateral
			var sprite_y: float = ORIGIN.y + (sole_y - t * _world_height) / scale.y
			points.append(foot + across * lateral + row_offset)
			var sample_x: float = CELL - sprite_x if flip_h else sprite_x
			coordinates.append(box + Vector2(sample_x, sprite_y))
	for index in SHADOW_ROWS.size() - 1:
		var a := index * 2
		triangles.append(PackedInt32Array([a, a + 1, a + 2]))
		triangles.append(PackedInt32Array([a + 1, a + 3, a + 2]))
	shadow.global_position = global_position
	shadow.polygon = points
	shadow.uv = coordinates
	shadow.polygons = triangles
	_shade.set_shader_parameter("frame_rect", Vector4(box.x, box.y, CELL, CELL))
	_shade.set_shader_parameter("cast_enabled", _pose_has_contact and has_direction)
	_shade.set_shader_parameter("shade", Color(0.025, 0.046, 0.067, (0.42 + 0.30 * energy) * lerpf(1.0, 0.65, dawn)))
	_shade.set_shader_parameter("left_sole", _visible_contacts[0])
	_shade.set_shader_parameter("right_sole", _visible_contacts[-1])

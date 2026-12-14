extends Sprite2D

const OptionalArt = preload("res://src/gameplay/art/optional_art.gd")
## 八向跑动、受光和接影共用当前帧及地图脚点。

static var ATLAS = OptionalArt.texture("res://assets/units/wolf/run.png")
const SURFACE = preload("res://src/gameplay/art/wolf_surface.gdshader")
const GROUND_SHADOW = preload("res://src/gameplay/art/wolf_shadow.gdshader")
const FRAMES := 6
const FRAME_SECONDS := 0.1
const IDLE_SETTLE_SECONDS := 0.075
const FACING_STEP := PI * 0.25
const FACING_MARGIN := PI / 36.0
const PIXEL_SCALE := 0.82
const CELL_SIZE := 128.0
# 地面轴跟随狼的朝向，光源只影响投射的剪切量。
const GROUND_SLOPES := [0.0, -0.53, 0.0, 0.53, 0.0, -0.53, 0.0, 0.53]
const GROUND_Y := [105.0, 100.0, 91.0, 100.0, 107.0, 100.0, 91.0, 100.0]
const MIRROR_ROWS := [0, 1, 2, 3, 4, 3, 2, 1]
# 上、右上、右、右下、下。坐标取自 ASSET-0028 的承重爪复核，腾空帧留空。
const PAW_CONTACTS := [
	[[Vector2(51, 114)], [Vector2(75, 106)], [], [Vector2(52, 106), Vector2(76, 107)], [], [Vector2(73, 112)]],
	[[Vector2(103, 74)], [Vector2(93, 74)], [], [Vector2(38, 102), Vector2(58, 103)], [], [Vector2(97, 72)]],
	[[Vector2(105, 93)], [Vector2(81, 93)], [], [Vector2(31, 90), Vector2(45, 88)], [], [Vector2(85, 94)]],
	[[Vector2(106, 107)], [Vector2(70, 99), Vector2(82, 94)], [], [Vector2(34, 80), Vector2(47, 80)], [], [Vector2(105, 105)]],
	[[Vector2(71, 113)], [Vector2(51, 102), Vector2(73, 103)], [], [Vector2(54, 94), Vector2(76, 92)], [], [Vector2(70, 113)]],
]

var lighting: WorldLighting
var ground: Node
var shadow: Polygon2D
var _surface := ShaderMaterial.new()
var _shade := ShaderMaterial.new()
var _facing := 3
var _run_time := 0.0
var _idle_time := 0.0
var _last_position := Vector2.INF


func _ready() -> void:
	texture = ATLAS
	hframes = FRAMES
	vframes = 8
	centered = false
	scale = Vector2.ONE * PIXEL_SCALE
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_surface.shader = SURFACE
	material = _surface
	light_mask = WorldLighting.ACTOR_LIGHT_MASK

	shadow = Polygon2D.new()
	shadow.name = "WolfGroundShadow"
	shadow.polygon = PackedVector2Array([
		Vector2(-94, -76), Vector2(94, -76), Vector2(94, 76), Vector2(-94, 76),
	])
	_shade.shader = GROUND_SHADOW
	_shade.set_shader_parameter("wolf_atlas", ATLAS)
	_shade.set_shader_parameter("pixel_scale", PIXEL_SCALE)
	shadow.material = _shade
	ground.add_actor_projection(shadow, global_position)
	lighting.main_light_changed.connect(_update_light)
	visibility_changed.connect(_sync_shadow_visibility)
	set_notify_transform(true)
	_set_frame(0)
	_update_light()


func _exit_tree() -> void:
	if is_instance_valid(shadow):
		shadow.hide()
		shadow.queue_free()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED and is_instance_valid(shadow) and _last_position != global_position:
		_update_light()


func face_toward(direction: Vector2) -> void:
	if not direction.is_zero_approx():
		_facing = posmod(roundi(Vector2.UP.angle_to(direction) / FACING_STEP), 8)
	_run_time = 0.0
	_idle_time = 0.0
	_set_frame(0)


func advance_pose(movement: Vector2, delta: float) -> void:
	if movement.length_squared() <= 0.0001:
		_idle_time += delta
		if delta > 0.0 and _idle_time < IDLE_SETTLE_SECONDS:
			return
		_run_time = 0.0
		_set_frame(0)
		if _last_position != global_position:
			_update_light()
		return
	_idle_time = 0.0
	var angle := Vector2.UP.angle_to(movement)
	if absf(angle_difference(_facing * FACING_STEP, angle)) > FACING_STEP * 0.5 + FACING_MARGIN:
		_facing = posmod(roundi(angle / FACING_STEP), 8)
	_run_time = fposmod(_run_time + delta, FRAMES * FRAME_SECONDS)
	_set_frame(floori(_run_time / FRAME_SECONDS))
	if _last_position != global_position:
		_update_light()


func _set_frame(column: int) -> void:
	var next_frame := _facing * FRAMES + column
	if next_frame == frame:
		return
	frame = next_frame
	var origin := Vector2(CELL_SIZE * 0.5, GROUND_Y[_facing])
	offset = -origin
	var contacts := PackedVector2Array([Vector2(999, 999), Vector2(999, 999)])
	var direction_poses: Array = PAW_CONTACTS[MIRROR_ROWS[_facing]]
	var paws: Array = direction_poses[column]
	for index in paws.size():
		contacts[index] = _paw_offset(paws[index], origin)
	# 承重爪固定在地影上。腾空帧沿用朝向的地面基准，不绘制爪底暗部。
	var support := _paw_offset(direction_poses[0][0], origin) if paws.is_empty() else contacts[0]
	var slope: float = GROUND_SLOPES[_facing]
	_shade.set_shader_parameter("ground_plane", Vector2(slope, support.y - slope * support.x))
	_shade.set_shader_parameter("paws", contacts)
	# 用与狼身相同的格子采样。左侧图集行已经镜像，投影无需再次翻转。
	var tile := Vector2(frame_coords) * CELL_SIZE
	_shade.set_shader_parameter("frame_rect", Vector4(tile.x, tile.y, CELL_SIZE, CELL_SIZE))
	_shade.set_shader_parameter("frame_origin", origin)
	_shade.set_shader_parameter("body_opacity", 0.78 if paws.is_empty() else 1.0)


func _paw_offset(paw: Vector2, origin: Vector2) -> Vector2:
	if _facing >= 5:
		paw.x = CELL_SIZE - paw.x
	return (paw - origin) * PIXEL_SCALE


func _sync_shadow_visibility() -> void:
	if is_instance_valid(shadow):
		shadow.visible = is_visible_in_tree() and lighting.lighting_enabled


func _update_light() -> void:
	if not is_instance_valid(lighting):
		return
	var sample := lighting.main_light_sample()
	_last_position = global_position
	_surface.set_shader_parameter("key_enabled", not sample.is_empty())
	shadow.global_position = global_position
	_sync_shadow_visibility()
	if sample.is_empty():
		return
	var dawn: float = sample.dawn_weight
	var strength := WorldLighting.actor_key_strength_at(global_position, sample)
	var key := lighting.actor_key_direction_at(global_position, sample)
	_surface.set_shader_parameter("key_direction", key)
	_surface.set_shader_parameter("key_color", sample.color)
	_surface.set_shader_parameter("key_strength", strength)
	_surface.set_shader_parameter("dawn", dawn)
	_shade.set_shader_parameter("cast_offset", WorldLighting.actor_shadow_vector(key, dawn))
	_shade.set_shader_parameter("strength", strength * lerpf(0.86, 0.65, dawn))

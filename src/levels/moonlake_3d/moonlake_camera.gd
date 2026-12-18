extends "res://src/gameplay/buildings/map_camera.gd"

const PITCH_DEGREES := 47.0
const AZIMUTH_DEGREES := 30.0
const WORLD_PER_CELL := GridMapModel.CELL_SIZE
const Terrain = preload("res://src/levels/moonlake_3d/moonlake_terrain.gd")

var view_camera: Camera3D
var terrain: Node3D
var scenic_bounds := Rect2()
var design_frame_center := Vector2.ZERO
var design_frame_size := Vector2.ZERO
var placement_ray_layers := Terrain.PICK_LAYER
var pitch_degrees := PITCH_DEGREES
var azimuth_degrees := AZIMUTH_DEGREES
var _back := Vector3.ZERO
var _right := Vector3.ZERO
var _up := Vector3.ZERO


func _ready() -> void:
	enabled = false
	var pitch := deg_to_rad(pitch_degrees)
	var yaw := deg_to_rad(azimuth_degrees)
	_back = Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
	_right = Vector3.UP.cross(_back).normalized()
	_up = _back.cross(_right)
	super._ready()


func show_opening_preview() -> void:
	overview = false
	_move_view(design_frame_center, minimum_zoom, false)


func focus_world(point: Vector2) -> void:
	# 从海岸远景点选小地图时恢复可平移的视距，使外围目标也能居中。
	if design_frame_size != Vector2.ZERO and not overview and zoom.x < defense_zoom:
		_move_view(point, defense_zoom, false)
		return
	super.focus_world(point)


func sync_view() -> void:
	if view_camera == null or not view_camera.is_inside_tree():
		return
	var units_per_pixel := 1.0 / (zoom.x * WORLD_PER_CELL)
	var size_pixels := get_viewport_rect().size
	var shift := screen_view_rect().get_center() - size_pixels * 0.5
	# 横拖使用固定高度的世界平面，镜头中心跨过崖边时不会跟着格网高度跳变。
	var target := Vector3(position.x / WORLD_PER_CELL, 0.0, position.y / WORLD_PER_CELL)
	view_camera.size = size_pixels.y * units_per_pixel
	view_camera.global_transform = Transform3D(
		Basis(_right, _up, _back),
		target + _back * 230.0 + (-_right * shift.x + _up * shift.y) * units_per_pixel
	)


func screen_to_world(point: Vector2) -> Vector2:
	var hit := _ground_hit(point, placement_ray_layers)
	if hit.is_empty() or absf(hit.normal.y) < 0.5:
		return Vector2.INF
	if hit.collider.collision_layer != Terrain.PICK_LAYER:
		return Vector2.INF
	var ground: Vector3 = hit.position
	var world := Vector2(ground.x, ground.z) * WORLD_PER_CELL
	return world if map_bounds.has_point(world) else Vector2.INF


func _ground_hit(point: Vector2, layers: int) -> Dictionary:
	if view_camera == null:
		return {}
	sync_view()
	if not screen_view_rect().has_point(point):
		return {}
	var start := view_camera.project_ray_origin(point)
	var end := start + view_camera.project_ray_normal(point) * view_camera.far
	var query := PhysicsRayQueryParameters3D.create(start, end, layers)
	return view_camera.get_world_3d().direct_space_state.intersect_ray(query)


func world_to_screen(point: Vector2) -> Vector2:
	if view_camera == null:
		return super.world_to_screen(point)
	sync_view()
	return view_camera.unproject_position(terrain.to_scene_point(point))


func visible_world_rect() -> Rect2:
	if view_camera == null:
		return map_bounds
	sync_view()
	var frame := screen_view_rect()
	var rect := Rect2(_on_plane(frame.position), Vector2.ZERO)
	for corner: Vector2 in [frame.end, Vector2(frame.end.x, frame.position.y), Vector2(frame.position.x, frame.end.y)]:
		rect = rect.expand(_on_plane(corner))
	return rect


func zoom_at(factor: float, point: Vector2) -> void:
	if view_camera == null:
		return
	_stop_transition()
	var target_zoom := clampf((minimum_zoom if overview else zoom.x) * factor, minimum_zoom, maximum_zoom)
	# 海岸总览已处于最远视距，继续缩小时保留总览和返回点。
	if overview and design_frame_size != Vector2.ZERO and target_zoom <= overview_zoom:
		return
	if not overview and target_zoom == zoom.x:
		return
	var hit := _ground_hit(point, Terrain.PICK_LAYER | Terrain.SCENERY_LAYER)
	var plane_height: float = hit.position.y if not hit.is_empty() else 0.0
	var before := _on_plane(point, plane_height)
	overview = false
	zoom = Vector2.ONE * target_zoom
	sync_view()
	position += before - _on_plane(point, plane_height)
	_clamp_position()


func pan_by(screen_delta: Vector2) -> void:
	if view_camera == null or overview:
		return
	_stop_transition()
	var center := screen_view_rect().get_center()
	position += _on_plane(center) - _on_plane(center + screen_delta)
	_clamp_position()


func _on_plane(point: Vector2, height: float = 0.0) -> Vector2:
	var ray := view_camera.project_ray_origin(point)
	var down := view_camera.project_ray_normal(point)
	var hit := ray + down * ((height - ray.y) / down.y)
	return Vector2(hit.x, hit.z) * WORLD_PER_CELL


func _clamp_position() -> void:
	if overview:
		position = design_frame_center if design_frame_size != Vector2.ZERO else map_bounds.get_center()
	elif design_frame_size != Vector2.ZERO:
		position = _limit_to_design_frame(position)
	else:
		# 白模可移动到小地图标出的外围山坡。
		var bounds := map_bounds.merge(scenic_bounds) if scenic_bounds.has_area() else map_bounds
		position = position.clamp(bounds.position, bounds.end)
	sync_view()


func _limit_to_design_frame(point: Vector2) -> Vector2:
	# 沿相机的投影轴扣除当前视口的半宽和半高，让所有倍率的画边都留在设计图内。
	var right := Vector2(_right.x, _right.z)
	var up := Vector2(_up.x, _up.z)
	var offset_world := point - design_frame_center
	var projected := Vector2(offset_world.dot(right), offset_world.dot(up))
	var margin := ((design_frame_size - screen_view_rect().size / zoom.x) * 0.5).max(Vector2.ZERO)
	var clamped := projected.clamp(-margin, margin)
	return design_frame_center + right * clamped.x + up * (clamped.y / up.length_squared())


func _refresh_fit_zoom() -> void:
	var viewport_size := screen_view_rect().size
	if viewport_size.x <= 0.0 or viewport_size.y <= 0.0:
		return
	if design_frame_size != Vector2.ZERO:
		var cover := maxf(viewport_size.x / design_frame_size.x, viewport_size.y / design_frame_size.y)
		var was_at_minimum := is_equal_approx(zoom.x, minimum_zoom)
		minimum_zoom = minf(cover, maximum_zoom)
		overview_zoom = minimum_zoom
		if not overview and (was_at_minimum or zoom.x < minimum_zoom):
			zoom = Vector2.ONE * minimum_zoom
		return
	var world := map_bounds.size
	var width := absf(_right.x) * world.x + absf(_right.z) * world.y
	var height := absf(_up.x) * world.x + absf(_up.z) * world.y + 12.0 * WORLD_PER_CELL
	overview_zoom = minf(viewport_size.x / width, viewport_size.y / height) * 0.94
	minimum_zoom = minf(defense_zoom * WHEEL_MINIMUM_ZOOM_RATIO, maximum_zoom)

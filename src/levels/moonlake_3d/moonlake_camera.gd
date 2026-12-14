extends "res://src/gameplay/buildings/map_camera.gd"

const PITCH_DEGREES := 47.0
const AZIMUTH_DEGREES := 30.0
const WORLD_PER_CELL := GridMapModel.CELL_SIZE
const Terrain = preload("res://src/levels/moonlake_3d/moonlake_terrain.gd")

var view_camera: Camera3D
var terrain: Node3D
var scenic_bounds := Rect2()
var _back := Vector3.ZERO
var _right := Vector3.ZERO
var _up := Vector3.ZERO


func _ready() -> void:
	enabled = false
	var pitch := deg_to_rad(PITCH_DEGREES)
	var yaw := deg_to_rad(AZIMUTH_DEGREES)
	_back = Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
	_right = Vector3.UP.cross(_back).normalized()
	_up = _back.cross(_right)
	super._ready()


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
	var hit := _ground_hit(point, Terrain.PICK_LAYER)
	if hit.is_empty() or absf(hit.normal.y) < 0.5:
		return Vector2.INF
	var ground: Vector3 = hit.position
	return Vector2(ground.x, ground.z) * WORLD_PER_CELL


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
		position = map_bounds.get_center()
	else:
		# 近景可以移动到小地图标出的外围山坡。总览仍以对局地图为中心。
		var bounds := map_bounds.merge(scenic_bounds) if scenic_bounds.has_area() else map_bounds
		position = position.clamp(bounds.position, bounds.end)
	sync_view()


func _refresh_fit_zoom() -> void:
	var viewport_size := screen_view_rect().size
	if viewport_size.x <= 0.0 or viewport_size.y <= 0.0:
		return
	var world := map_bounds.size
	var width := absf(_right.x) * world.x + absf(_right.z) * world.y
	var height := absf(_up.x) * world.x + absf(_up.z) * world.y + 12.0 * WORLD_PER_CELL
	overview_zoom = minf(viewport_size.x / width, viewport_size.y / height) * 0.94
	minimum_zoom = minf(defense_zoom * WHEEL_MINIMUM_ZOOM_RATIO, maximum_zoom)

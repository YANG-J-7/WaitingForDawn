class_name GridPathFollower
extends RefCounted

const MovementPath = preload("res://src/gameplay/grid/grid_movement_path.gd")

var pathfinder: RefCounted
var path := PackedVector2Array()
var path_index: int = 0
var target_position: Vector2 = Vector2.INF
var stop_radius: float = 0.0
var path_revision: int = -1
var arrived: bool = false
var attack_contact: bool = false
var _movement_path: MovementPath
var _waypoint_index := 0


func set_pathfinder(value: RefCounted) -> void:
	pathfinder = value
	invalidate()


func invalidate() -> void:
	path.clear()
	path_index = 0
	target_position = Vector2.INF
	path_revision = -1
	arrived = false
	_movement_path = null
	_waypoint_index = 0


func prepare(current_position: Vector2, next_target: Vector2, next_stop_radius: float) -> void:
	if pathfinder == null:
		return
	var target_changed := (
		target_position == Vector2.INF
		or target_position.distance_to(next_target) >= 18.0
		or not is_equal_approx(stop_radius, next_stop_radius)
		or (arrived and current_position.distance_to(next_target) > next_stop_radius + .001)
	)
	if target_changed or path_revision != pathfinder.current_revision():
		target_position = next_target
		stop_radius = next_stop_radius
		path = pathfinder.find_path(current_position, next_target, next_stop_radius, attack_contact)
		path_index = 0
		path_revision = pathfinder.current_revision()
		arrived = false
		_movement_path = null
		_waypoint_index = 0


func advance(
	current_position: Vector2,
	next_target: Vector2,
	next_stop_radius: float,
	speed: float,
	delta: float
) -> Dictionary:
	if pathfinder == null or speed <= 0.0 or delta <= 0.0:
		return {"position": current_position, "arrived": false, "has_path": false}
	prepare(current_position, next_target, next_stop_radius)
	if path.is_empty():
		return {"position": current_position, "arrived": false, "has_path": false}
	if pathfinder.smooth_movement and _movement_path == null:
		_movement_path = MovementPath.new(pathfinder.model, current_position, path)
	var waypoints: PackedVector2Array = path if _movement_path == null else _movement_path.points
	var model: RefCounted = pathfinder.model
	var result_position := current_position
	var remaining := speed * delta
	while _waypoint_index < waypoints.size() and remaining > 0.0:
		var waypoint := waypoints[_waypoint_index]
		var distance := result_position.distance_to(waypoint)
		var next := waypoint if distance <= remaining else result_position.move_toward(waypoint, remaining)
		if not model.can_move_segment(result_position, next):
			invalidate()
			return {"position": result_position, "arrived": false, "has_path": false}
		result_position = next
		if distance > remaining:
			break
		remaining -= distance
		if _movement_path == null:
			path_index = _waypoint_index + 1
		else:
			path_index = maxi(path_index, _movement_path.reached_indices[_waypoint_index])
		_waypoint_index += 1
	arrived = _waypoint_index >= waypoints.size()
	return {"position": result_position, "arrived": arrived, "has_path": true}

class_name GridPathfinder
extends RefCounted

const CELL_SIZE: float = 36.0
const MAX_CACHED_PATHS := 1024
const MAX_CACHED_POINTS := 256
const WEST := 1
const NORTH := 2
const WEST_AND_NORTH := WEST | NORTH
const NEIGHBORS := [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP,
	Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]

var model: RefCounted
var smooth_movement: bool
var _astar := AStar2D.new()
var _synced_revision: int = -1
var _path_cache: Dictionary = {}
var _target_cache: Dictionary = {}
var _dirty_cells: Dictionary[Vector2i, bool] = {}
var _weights := PackedFloat64Array()
var _positions := PackedVector2Array()
var _approaches := PackedInt32Array()
var _independent_graphs: Dictionary[int, AStar2D] = {}
var _spawn_cache: Dictionary = {}
var _spawn_revision: int = -1
var _siege_pathfinder: RefCounted
var _siege_key: String = ""


func _init(grid_model: RefCounted, enable_movement_smoothing: bool = false) -> void:
	model = grid_model
	smooth_movement = enable_movement_smoothing
	model.navigation_cells_changed.connect(_on_navigation_cells_changed)


func find_path(
	start_world: Vector2,
	target_world: Vector2,
	stop_radius: float = 0.0,
	attack_contact: bool = false
) -> PackedVector2Array:
	_sync_if_needed()
	var start_cell: Vector2i = model.world_to_cell(start_world)
	if attack_contact and not model.is_solid(start_cell) and start_world.distance_to(target_world) <= stop_radius and model.attack_clear(start_world, target_world):
		return PackedVector2Array([start_world])
	if model.is_solid(start_cell):
		# 地图内的岩壁/离路草台不能用“最近开放格”直线穿越接入。
		# 只有地图外出生兼容入口允许归入边界；正式出生会先选择合法脚点。
		if model.is_inside(start_cell):
			return PackedVector2Array()
		start_cell = _nearest_open_cell(start_cell)
	if not model.is_inside(start_cell) or model.is_solid(start_cell):
		return PackedVector2Array()
	var target_key := [target_world, stop_radius, attack_contact]
	if not _target_cache.has(target_key):
		if _target_cache.size() >= MAX_CACHED_POINTS:
			_target_cache.erase(_target_cache.keys()[0])
		_target_cache[target_key] = _target_candidates(target_world, stop_radius, attack_contact)
	var candidates: Array[Vector2i] = _target_cache[target_key]
	# 脚点只小幅移动且合法入口顺序未变时，共享同一条格路线。
	var key := [start_cell, candidates]
	if _path_cache.has(key):
		return _path_cache[key].duplicate()
	var best_ids := PackedInt64Array()
	var best_cost: float = INF
	var best_approach: float = INF
	var start_id := _id(start_cell)
	var floor_id: int = model.independent_platform(start_cell)
	var stay_on_floor: bool = floor_id != 0 and model.independent_platform(model.world_to_cell(target_world)) == floor_id
	for target_cell in candidates:
		if stay_on_floor and model.independent_platform(target_cell) != floor_id:
			continue
		var target_id := _id(target_cell)
		# 脚点可在格内偏移，按实际位置估算代价下界。
		var lower_bound := _positions[start_id].distance_to(_positions[target_id])
		if lower_bound > best_cost and not is_equal_approx(lower_bound, best_cost):
			continue
		# 相连山台的草面只用于出发或接近终点，进路后不能再从草面绕进另一条路。
		var ids := PackedInt64Array([start_id])
		if start_id != target_id:
			if floor_id != 0 and model.independent_platform(target_cell) == floor_id:
				ids = _independent_graph(floor_id).get_id_path(start_id, target_id)
			else:
				ids = _astar.get_id_path(start_id, _arrival_id(target_id))
		if ids.is_empty():
			continue
		# 正交、斜行与地形权重的实际代价不同，不能按路径点数量选路。
		# 单位只走到交互外围，不把没有实际行走的“外围到目标中心”加入成本。
		var cost := 0.0
		for index in range(1, ids.size()):
			var from_id := ids[index - 1] % _positions.size()
			var to_id := ids[index] % _positions.size()
			cost += _positions[from_id].distance_to(_positions[to_id]) * _weights[to_id]
		var approach := _positions[target_id].distance_to(target_world)
		if cost < best_cost or (is_equal_approx(cost,best_cost) and approach < best_approach):
			best_cost = cost
			best_approach = approach
			best_ids = ids
	var points := PackedVector2Array()
	# 谷道沿原画复核过的格内脚点移动，其他地面沿格心移动。
	# 追逐目标更新时不折返当前格中心，避免双方反复后退而无法接近。
	var first_index: int = 1 if best_ids.size() > 1 else 0
	for index in range(first_index, best_ids.size()):
		points.append(_positions[best_ids[index] % _positions.size()])
	if _path_cache.size() >= MAX_CACHED_PATHS:
		_path_cache.erase(_path_cache.keys()[0])
	_path_cache[key] = points.duplicate()
	return points


func path_cost(start: Vector2, points: PackedVector2Array) -> float:
	if points.is_empty():
		return INF
	var cost := 0.0
	for point in points:
		cost += start.distance_to(point) * float(model.cell_data(model.world_to_cell(point)).movement_cost)
		start = point
	return cost


func current_revision() -> int:
	return int(model.revision)

func prepare_graph() -> void:
	_sync_if_needed()


func find_siege_route(start: Vector2, target: Vector2, radius: float, blockers: Array[Vector2]) -> PackedVector2Array:
	if blockers.is_empty(): return PackedVector2Array()
	var key := "%d/%s" % [model.revision, blockers]
	if key != _siege_key:
		_siege_pathfinder = GridPathfinder.new(model.copy_without_occupants_at(blockers))
		_siege_key = key
	# 仅忽略登记的可摧毁占用，地形、岩壁、石梯跨层及其他占用保持。
	return _siege_pathfinder.find_path(start, target, radius)


func _sync_if_needed() -> void:
	if _synced_revision == int(model.revision):
		return
	_path_cache.clear()
	_target_cache.clear()
	_independent_graphs.clear()
	if _synced_revision < 0:
		_build_graph()
	else:
		_refresh_dirty_cells()
	_synced_revision = int(model.revision)


func _on_navigation_cells_changed(cells: Array[Vector2i]) -> void:
	if _synced_revision >= 0:
		for cell in cells:
			if model.is_inside(cell):
				_dirty_cells[cell] = true


func _build_graph() -> void:
	var size: Vector2i = model.grid_size
	_weights = model.navigation_weights()
	if _weights.is_empty():
		return
	_astar.reserve_space(_weights.size())
	_positions.resize(_weights.size())
	_approaches.resize(_weights.size())
	var special := PackedByteArray()
	special.resize(_weights.size())
	for cell: Vector2i in model.navigation_overrides():
		if model.is_inside(cell):
			special[_id(cell)] = 1
			_approaches[_id(cell)] = model.mountain_approach_platform(cell)
	var orthogonal := PackedByteArray()
	orthogonal.resize(_weights.size())
	for y in range(size.y):
		for x in range(size.x):
			var id := y * size.x + x
			var weight := _weights[id]
			if weight == 0.0:
				continue
			var cell := Vector2i(x, y)
			_positions[id] = model.navigation_point(cell)
			_add_route_point(id, _positions[id], weight)
			var west := id - 1
			var north := id - size.x
			if x > 0 and _weights[west] > 0.0 and (
				(special[id] == 0 and special[west] == 0) or model.can_step(cell, cell + Vector2i.LEFT)
			):
				_connect_stages(west, id)
				orthogonal[id] |= WEST
			if y > 0 and _weights[north] > 0.0 and (
				(special[id] == 0 and special[north] == 0) or model.can_step(cell, cell + Vector2i.UP)
			):
				_connect_stages(north, id)
				orthogonal[id] |= NORTH
			# 每个方格的四条正交边都通过时，两条对角线才允许连接。
			if orthogonal[id] == WEST_AND_NORTH and orthogonal[west] & NORTH and orthogonal[north] & WEST:
				_connect_diagonal(north - 1, id, north, west)
				_connect_diagonal(north, west, north - 1, id)


func _independent_graph(platform_id: int) -> AStar2D:
	if _independent_graphs.has(platform_id):
		return _independent_graphs[platform_id]
	var graph := AStar2D.new()
	var cells: Array = model.independent_platform_cells(platform_id)
	for cell: Vector2i in cells:
		var id := _id(cell)
		if _weights[id] > 0.0:
			graph.add_point(id, _positions[id], _weights[id])
	for cell: Vector2i in cells:
		var id := _id(cell)
		if not graph.has_point(id):
			continue
		for step: Vector2i in NEIGHBORS:
			var next := cell + step
			var next_id := _id(next)
			if not model.is_inside(next) or next_id <= id or not graph.has_point(next_id) or not model.can_step(cell, next):
				continue
			if step.x != 0 and step.y != 0:
				if model.independent_platform(Vector2i(next.x, cell.y)) != platform_id:
					continue
				if model.independent_platform(Vector2i(cell.x, next.y)) != platform_id:
					continue
			graph.connect_points(id, next_id)
	_independent_graphs[platform_id] = graph
	return graph


# 同一接近格有出发与到达两个图节点：出发节点可以接上土路，到达节点只在本台面内继续。
func _arrival_id(id: int) -> int:
	return id + _positions.size() if _approaches[id] != 0 else id


func _connect_stages(a: int, b: int, enabled: bool = true) -> void:
	var a_local := _approaches[a]
	var b_local := _approaches[b]
	if a_local == b_local:
		_set_edge(a, b, true, enabled)
		if a_local != 0:
			_set_edge(_arrival_id(a), _arrival_id(b), true, enabled)
	elif a_local == 0:
		_set_edge(a, _arrival_id(b), false, enabled)
		_set_edge(b, a, false, enabled)
	elif b_local == 0:
		_set_edge(a, b, false, enabled)
		_set_edge(b, _arrival_id(a), false, enabled)


func _set_edge(a: int, b: int, two_way: bool, enabled: bool) -> void:
	var exists := _astar.are_points_connected(a, b, two_way)
	if enabled and not exists:
		_astar.connect_points(a, b, two_way)
	elif not enabled and exists:
		_astar.disconnect_points(a, b, two_way)


func _connect_diagonal(a: int, b: int, side_a: int, side_b: int) -> void:
	var a_local := _approaches[a]
	var b_local := _approaches[b]
	var x_local := _approaches[side_a]
	var y_local := _approaches[side_b]
	if a_local == b_local:
		if x_local == a_local and y_local == a_local:
			_connect_stages(a, b)
	elif (a_local == 0 or b_local == 0) and x_local in [a_local, b_local] and y_local in [a_local, b_local]:
		_connect_stages(a, b)


func _add_route_point(id: int, point: Vector2, weight: float) -> void:
	_astar.add_point(id, point, weight)
	if _approaches[id] != 0:
		_astar.add_point(_arrival_id(id), point, weight)


func _refresh_dirty_cells() -> void:
	for cell in _dirty_cells:
		var id := _id(cell)
		if model.is_solid(cell):
			_weights[id] = 0.0
			if _astar.has_point(id):
				_astar.remove_point(id)
				if _approaches[id] != 0:
					_astar.remove_point(_arrival_id(id))
			continue
		var weight := maxf(1.0, float(model.cell_data(cell).movement_cost))
		_weights[id] = weight
		var point: Vector2 = model.navigation_point(cell)
		if _astar.has_point(id):
			_astar.set_point_weight_scale(id, weight)
			if _approaches[id] != 0:
				_astar.set_point_weight_scale(_arrival_id(id), weight)
			if _positions[id] != point:
				_astar.set_point_position(id, point)
				if _approaches[id] != 0:
					_astar.set_point_position(_arrival_id(id), point)
		else:
			_add_route_point(id, point, weight)
		_positions[id] = point
	# 占用改变只重连受影响格及邻域，斜角边也随正交阻挡更新。
	var affected := {}
	for cell in _dirty_cells:
		for dy in range(-1,2):
			for dx in range(-1,2):
				var nearby := cell+Vector2i(dx,dy)
				if model.is_inside(nearby): affected[nearby] = true
	for cell: Vector2i in affected:
		if not _astar.has_point(_id(cell)): continue
		for offset: Vector2i in NEIGHBORS:
			var next: Vector2i = cell + offset
			if not model.is_inside(next) or not _astar.has_point(_id(next)): continue
			_connect_stages(_id(cell), _id(next), model.can_plan_step(cell, next))
	_dirty_cells.clear()


func _id(cell: Vector2i) -> int:
	return cell.y * model.grid_size.x + cell.x


func spawn_position(preferred: Vector2, anchor: Vector2 = Vector2.INF, radius: float = 96.0) -> Vector2:
	# 出生直接落合法格，不把一条穿岩直线作为初始寻路。
	# 空闲农民每帧也查询待命脚点；地形和占用不变时复用结果。
	if _spawn_revision != int(model.revision):
		_spawn_cache.clear()
		_spawn_revision = int(model.revision)
	var key := "%s/%s/%.4f" % [preferred,anchor,radius]
	if _spawn_cache.has(key):
		return _spawn_cache[key]
	var result := _find_spawn_position(preferred,anchor,radius)
	if _spawn_cache.size() >= MAX_CACHED_POINTS:
		_spawn_cache.erase(_spawn_cache.keys()[0])
	_spawn_cache[key] = result
	return result


func _find_spawn_position(preferred: Vector2, anchor: Vector2, radius: float) -> Vector2:
	if anchor == Vector2.INF:
		var cell := _nearest_open_cell(model.world_to_cell(preferred))
		return model.navigation_point(cell) if model.is_inside(cell) else Vector2.INF
	var candidates := _target_candidates(anchor,radius)
	var best := Vector2.INF
	var distance := INF
	for cell in candidates:
		var point: Vector2 = model.navigation_point(cell)
		if point.distance_squared_to(preferred) < distance:
			best = point
			distance = point.distance_squared_to(preferred)
	return best


func _target_candidates(target_world: Vector2, stop_radius: float, attack_contact: bool = false) -> Array[Vector2i]:
	var target_cell: Vector2i = model.world_to_cell(target_world)
	var search_radius: int = maxi(0, ceili(stop_radius / CELL_SIZE) + 1)
	if stop_radius <= 0.0:
		if model.is_inside(target_cell) and not model.is_solid(target_cell):
			return [target_cell]
		return []
	var candidates: Array[Vector2i] = []
	var effective_radius: float = stop_radius if attack_contact else maxf(stop_radius, CELL_SIZE * 0.75)
	for y in range(target_cell.y - search_radius, target_cell.y + search_radius + 1):
		for x in range(target_cell.x - search_radius, target_cell.x + search_radius + 1):
			var cell := Vector2i(x, y)
			if not model.is_inside(cell) or model.is_solid(cell):
				continue
			var point: Vector2 = model.navigation_point(cell)
			if point.distance_to(target_world) > effective_radius:
				continue
			var clear: bool = model.attack_clear(point, target_world) if attack_contact else model.interaction_clear(point, target_world)
			if clear:
				candidates.append(cell)
	candidates.sort_custom(func(a: Vector2i, b: Vector2i):
		return model.navigation_point(a).distance_squared_to(target_world) < model.navigation_point(b).distance_squared_to(target_world)
	)
	return candidates


func _nearest_open_cell(origin: Vector2i) -> Vector2i:
	for radius in range(0, maxi(model.grid_size.x, model.grid_size.y)):
		for y in range(origin.y - radius, origin.y + radius + 1):
			for x in range(origin.x - radius, origin.x + radius + 1):
				if radius > 0 and x > origin.x - radius and x < origin.x + radius and y > origin.y - radius and y < origin.y + radius:
					continue
				var cell := Vector2i(x, y)
				if model.is_inside(cell) and not model.is_solid(cell):
					return cell
	return Vector2i(-1, -1)

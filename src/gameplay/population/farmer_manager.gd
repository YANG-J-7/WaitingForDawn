class_name FarmerManager
extends Node2D

signal roster_changed(active_count: int)
signal delivery_completed(resource_id: StringName, amount: int)
signal worker_lost(job_id: StringName)

var farmers: Array[FarmerAgent] = []
var city_position: Vector2 = Vector2(480.0, 270.0)
var builder: SettlementBuilder
var arrow_tower: ArrowTower
var barracks: Barracks
var current_assignments: Dictionary = {}
var current_job_order: Array[StringName] = []
var next_farmer_index: int = 0
var economy: WaveEconomy
var pathfinder: RefCounted
var settlement_lighting: WorldLighting


func set_pathfinder(value: RefCounted) -> void:
	pathfinder = value
	for farmer in farmers:
		farmer.set_pathfinder(pathfinder)


func _process(delta: float) -> void:
	if RunState.phase not in [RunState.Phase.DAY_SETUP, RunState.Phase.WAVE_COMBAT, RunState.Phase.WAVE_RESULT]:
		return
	advance(delta)


func configure(
	home_position: Vector2,
	settlement_builder: SettlementBuilder,
	tower: ArrowTower,
	barracks_building: Barracks
) -> void:
	city_position = home_position
	builder = settlement_builder
	arrow_tower = tower
	barracks = barracks_building


func begin_run(farmer_count: int) -> void:
	reset()
	_sync_roster(farmer_count)


func sync_population(farmer_count: int) -> void:
	_sync_roster(farmer_count)
	apply_assignments(current_assignments, current_job_order)


func apply_assignments(assignments: Dictionary, job_order: Array[StringName]) -> void:
	current_assignments = assignments.duplicate(true)
	current_job_order = job_order.duplicate()
	# 先保留仍有效的原岗位，只有失去岗位的农民参与再分配。
	var remaining: Dictionary = current_assignments.duplicate()
	var available: Array[FarmerAgent] = []
	for farmer in farmers:
		if int(remaining.get(farmer.job_id, 0)) > 0 and farmer.workplace == _workplace_for(farmer.job_id) and is_instance_valid(farmer.workplace):
			remaining[farmer.job_id] = int(remaining[farmer.job_id]) - 1
		else:
			available.append(farmer)
	for job_id in current_job_order:
		var workplace: Node2D = _workplace_for(job_id)
		if workplace == null:
			continue
		var worker_count: int = int(remaining.get(job_id, 0))
		for _worker in range(worker_count):
			if available.is_empty():
				break
			var farmer: FarmerAgent = available.pop_front()
			_assign_farmer(farmer, job_id, workplace)
	for farmer in available:
		farmer.clear_job()


func distribute_reachable_jobs(job_order: Array[StringName], capacities: Dictionary) -> Dictionary:
	var assigned := {}
	var available: Array[FarmerAgent] = []
	for farmer in active_farmers():
		var job := farmer.job_id
		if is_instance_valid(farmer.workplace) and farmer.workplace == _workplace_for(job) and int(assigned.get(job, 0)) < int(capacities.get(job, 0)):
			assigned[job] = int(assigned.get(job, 0)) + 1
		else:
			available.append(farmer)
	for farmer in available:
		var start := farmer.global_position
		if farmer.carried_amount > 0:
			var home_path: PackedVector2Array = pathfinder.find_path(start, farmer.city_position, FarmerAgent.DELIVERY_ACCESS_RADIUS)
			if home_path.is_empty():
				continue
			start = home_path[-1]
		var best_job: StringName = &""
		var best_cost := INF
		for job in job_order:
			if int(assigned.get(job, 0)) >= int(capacities[job]):
				continue
			var target := _workplace_for(job)
			if not is_instance_valid(target):
				continue
			var cost: float = pathfinder.path_cost(start, pathfinder.find_path(start, target.global_position, FarmerAgent.WORK_ACCESS_RADIUS))
			if cost < best_cost - 0.001:
				best_job = job
				best_cost = cost
		if not best_job.is_empty():
			assigned[best_job] = int(assigned.get(best_job, 0)) + 1
			_assign_farmer(farmer, best_job, _workplace_for(best_job))
	return assigned


func _assign_farmer(farmer: FarmerAgent, job_id: StringName, workplace: Node2D) -> void:
	var resource_id: StringName = &""
	var amount_per_trip := 0
	if workplace is ResourceBuilding and workplace.definition != null:
		resource_id = workplace.definition.production_resource
		amount_per_trip = maxi(1, roundi(workplace.definition.production_per_second))
	farmer.assign_job(job_id, workplace, resource_id, amount_per_trip)


func advance(delta: float) -> void:
	for farmer in farmers:
		if is_instance_valid(farmer):
			farmer.advance(delta)


func reset() -> void:
	for farmer in farmers:
		if is_instance_valid(farmer):
			farmer.queue_free()
	farmers.clear()
	current_assignments.clear()
	current_job_order.clear()
	next_farmer_index = 0
	roster_changed.emit(0)


func active_farmers() -> Array[FarmerAgent]:
	var result: Array[FarmerAgent] = []
	for farmer in farmers:
		if is_instance_valid(farmer) and farmer.current_health > 0:
			result.append(farmer)
	return result


func _sync_roster(farmer_count: int) -> void:
	var target_count: int = maxi(0, farmer_count)
	if target_count == farmers.size():
		return
	while farmers.size() < target_count:
		var farmer := FarmerAgent.new()
		farmer.settlement_lighting = settlement_lighting
		add_child(farmer)
		farmer.configure(next_farmer_index, city_position)
		farmer.set_pathfinder(pathfinder)
		next_farmer_index += 1
		farmer.delivery_completed.connect(_on_farmer_delivery)
		farmer.died.connect(_on_farmer_died)
		farmers.append(farmer)
	while farmers.size() > target_count:
		var removed: FarmerAgent = farmers.pop_back()
		if is_instance_valid(removed):
			removed.queue_free()
	roster_changed.emit(active_farmers().size())


func _workplace_for(job_id: StringName) -> Node2D:
	if economy != null:
		return economy.job_targets.get(job_id) as Node2D
	if job_id == &"arrow_tower" and arrow_tower != null and arrow_tower.visible:
		return arrow_tower
	if job_id == &"barracks" and barracks != null and barracks.is_built():
		return barracks
	if builder != null:
		for building in builder.placed_buildings():
			if is_instance_valid(building) and building.definition != null and building.definition.card_id == job_id:
				return building
	return null


func _on_farmer_delivery(resource_id: StringName, amount: int) -> void:
	# 对局结果确定后，迟到的交付也不能改变结算资源。
	if RunState.phase in [RunState.Phase.RUN_LOST, RunState.Phase.RUN_WON]:
		return
	if amount <= 0 or not RunEconomy.add_resource(resource_id, amount):
		return
	delivery_completed.emit(resource_id, amount)


func _on_farmer_died(farmer: FarmerAgent) -> void:
	if farmer not in farmers:
		return
	farmers.erase(farmer)
	current_assignments[farmer.job_id] = maxi(0, int(current_assignments.get(farmer.job_id, 0)) - 1)
	worker_lost.emit(farmer.job_id)
	RunEconomy.lose_population(1)
	roster_changed.emit(active_farmers().size())
	farmer.queue_free()

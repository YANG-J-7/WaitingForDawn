class_name WaveEconomy
extends Node

signal workers_assigned(assigned_population: int, idle_population: int)
signal settlement_completed(wave_index: int, report: Dictionary)
signal production_tick(produced_resources: Dictionary)
signal jobs_changed(job_order: Array[StringName])
signal assignments_changed(
	worker_assignments: Dictionary,
	assigned_population: int,
	idle_population: int,
	is_locked: bool
)

var settled_waves: Array[int] = []
var assigned_population: int = 0
var idle_population: int = 0
var arrow_tower_workers: int = 0
var last_report: Dictionary = {}
var last_summary: String = ""
var job_order: Array[StringName] = []
var job_capacities: Dictionary = {}
var job_labels: Dictionary = {}
var worker_assignments: Dictionary = {}
var assignments_locked: bool = false
var user_modified_assignments: bool = false
var production_builder: SettlementBuilder
var production_arrow_tower: ArrowTower
var production_barracks: Barracks
var production_progress: Dictionary = {}
var total_continuous_production: Dictionary = {}
var use_farmer_logistics: bool = false
var choose_reachable_jobs: Callable
var additional_towers: Array[ArrowTower] = []
var additional_barracks: Array[Barracks] = []
var job_targets: Dictionary = {}
var job_serials: Dictionary = {}

func entity_job_id(entity: Node, base_id: StringName) -> StringName:
	if not entity.has_meta("job_id"):
		var serial: int = int(job_serials.get(base_id, 0))
		job_serials[base_id] = serial + 1
		entity.set_meta("job_id", base_id if serial == 0 else StringName("%s#%d" % [base_id, serial + 1]))
	return StringName(entity.get_meta("job_id"))

func tower_entities() -> Array[ArrowTower]:
	var result: Array[ArrowTower] = []
	if is_instance_valid(production_arrow_tower):
		result.append(production_arrow_tower)
	for tower in additional_towers:
		if is_instance_valid(tower):
			result.append(tower)
	return result

func barracks_entities() -> Array[Barracks]:
	var result: Array[Barracks] = []
	if is_instance_valid(production_barracks):
		result.append(production_barracks)
	for building in additional_barracks:
		if is_instance_valid(building):
			result.append(building)
	return result


func _process(delta: float) -> void:
	advance_production(delta)


func refresh_jobs(
	builder: SettlementBuilder,
	arrow_tower: ArrowTower,
	barracks: Barracks = null
) -> void:
	production_builder = builder
	production_arrow_tower = arrow_tower
	production_barracks = barracks
	var next_order: Array[StringName] = []
	var next_capacities: Dictionary = {}
	var next_labels: Dictionary = {}
	job_targets.clear()
	for tower in tower_entities():
		if tower.is_attackable():
			var key: StringName = entity_job_id(tower, &"arrow_tower")
			next_order.append(key)
			next_capacities[key] = 1
			next_labels[key] = "箭塔" + (" " + String(key).get_slice("#", 1) if "#" in String(key) else "")
			job_targets[key] = tower
	for camp in barracks_entities():
		if camp.is_built():
			var key: StringName = entity_job_id(camp, &"barracks")
			next_order.append(key)
			next_capacities[key] = 2
			next_labels[key] = "兵营" + (" " + String(key).get_slice("#", 1) if "#" in String(key) else "")
			job_targets[key] = camp
	for building in builder.placed_buildings():
		if not is_instance_valid(building) or building.definition == null or building.definition.worker_slots <= 0:
			continue
		var key: StringName = entity_job_id(building, building.definition.card_id)
		next_order.append(key)
		next_capacities[key] = building.definition.worker_slots
		next_labels[key] = building.definition.display_name + (" " + String(key).get_slice("#", 1) if "#" in String(key) else "")
		job_targets[key] = building

	var roster_changed: bool = next_order != job_order
	var next_assignments: Dictionary = {}
	for job_id in next_order:
		next_assignments[job_id] = mini(
			int(worker_assignments.get(job_id, 0)),
			int(next_capacities[job_id])
		)
	job_order = next_order
	job_capacities = next_capacities
	job_labels = next_labels
	worker_assignments = next_assignments
	if user_modified_assignments:
		_recalculate_totals()
	else:
		_apply_auto_distribution()
	_apply_assignments_to_entities()
	if roster_changed:
		jobs_changed.emit(job_order.duplicate())
	_emit_assignments_changed()


func adjust_workers(job_id: StringName, delta: int) -> bool:
	if assignments_locked or job_id not in job_capacities or delta == 0:
		return false
	var current: int = int(worker_assignments.get(job_id, 0))
	var next: int = current + delta
	if next < 0 or next > int(job_capacities[job_id]):
		return false
	if delta > 0 and assigned_population + delta > RunEconomy.current_population:
		return false
	worker_assignments[job_id] = next
	user_modified_assignments = true
	_recalculate_totals()
	_apply_assignments_to_entities()
	_emit_assignments_changed()
	return true


func auto_assign_workers() -> bool:
	if assignments_locked:
		return false
	user_modified_assignments = not choose_reachable_jobs.is_valid()
	_apply_auto_distribution()
	_apply_assignments_to_entities()
	_emit_assignments_changed()
	return true


func prepare_wave(
	builder: SettlementBuilder,
	arrow_tower: ArrowTower,
	barracks: Barracks = null
) -> void:
	refresh_jobs(builder, arrow_tower, barracks)
	# 60分钟连续守城没有波间解锁窗口，战斗中允许玩家即时调度人口。
	assignments_locked = false
	_apply_assignments_to_entities()
	workers_assigned.emit(assigned_population, idle_population)
	_emit_assignments_changed()


func unlock_for_planning() -> void:
	assignments_locked = false
	_emit_assignments_changed()


func settle_wave(wave_index: int, _builder: SettlementBuilder) -> bool:
	if wave_index in settled_waves:
		return false

	var required_food: int = RunEconomy.current_population
	var consumed_food: int = RunEconomy.consume_food(required_food)
	settled_waves.append(wave_index)
	last_report = {
		"production": {},
		"continuous_production": total_continuous_production.duplicate(true),
		"food_required": required_food,
		"food_consumed": consumed_food,
		"is_hungry": RunEconomy.is_hungry,
		"assigned_population": assigned_population,
		"idle_population": idle_population,
	}
	last_summary = _format_summary(last_report)
	settlement_completed.emit(wave_index, last_report.duplicate(true))
	return true


func advance_production(delta: float) -> Dictionary:
	var produced_resources: Dictionary = {}
	if use_farmer_logistics:
		return produced_resources
	if delta <= 0.0 or production_builder == null:
		return produced_resources
	if RunState.phase not in [
		RunState.Phase.DAY_SETUP,
		RunState.Phase.WAVE_COMBAT,
		RunState.Phase.WAVE_RESULT,
	]:
		return produced_resources
	for building in production_builder.placed_buildings():
		if not is_instance_valid(building) or building.definition == null:
			continue
		var definition: OpeningCardDefinition = building.definition
		if (
			definition.production_resource.is_empty()
			or definition.production_per_second <= 0.0
			or definition.worker_slots <= 0
		):
			continue
		var workers: int = int(worker_assignments.get(entity_job_id(building, definition.card_id), 0))
		if workers <= 0:
			continue
		var building_key: int = building.get_instance_id()
		var rate: float = (
			definition.production_per_second
			* float(workers)
			/ float(definition.worker_slots)
		)
		var progress: float = float(production_progress.get(building_key, 0.0)) + rate * delta
		var payout: int = floori(progress + 0.000001)
		production_progress[building_key] = progress - float(payout)
		if payout <= 0:
			continue
		var resource_id: StringName = definition.production_resource
		produced_resources[resource_id] = int(produced_resources.get(resource_id, 0)) + payout

	for resource_id: Variant in produced_resources:
		var typed_resource_id := StringName(resource_id)
		var amount: int = int(produced_resources[resource_id])
		RunEconomy.add_resource(typed_resource_id, amount)
		total_continuous_production[typed_resource_id] = (
			int(total_continuous_production.get(typed_resource_id, 0)) + amount
		)
	if not produced_resources.is_empty():
		production_tick.emit(produced_resources.duplicate(true))
	return produced_resources


func record_farmer_delivery(resource_id: StringName, amount: int) -> void:
	if amount <= 0:
		return
	total_continuous_production[resource_id] = int(total_continuous_production.get(resource_id, 0)) + amount
	production_tick.emit({resource_id: amount})


func remove_lost_worker(job_id: StringName) -> void:
	# 死亡人口广播前移除准确岗位，不能从其他建筑末尾扣人。
	if job_id in worker_assignments:
		worker_assignments[job_id] = maxi(0, int(worker_assignments[job_id]) - 1)
	if not choose_reachable_jobs.is_valid():
		user_modified_assignments = true


func refresh_population_totals() -> void:
	if choose_reachable_jobs.is_valid() and not user_modified_assignments and assigned_population + idle_population != RunEconomy.current_population:
		_apply_auto_distribution()
	_recalculate_totals()
	var overflow: int = maxi(0, assigned_population - RunEconomy.current_population)
	for index in range(job_order.size() - 1, -1, -1):
		if overflow <= 0:
			break
		var job_id: StringName = job_order[index]
		var assigned: int = int(worker_assignments.get(job_id, 0))
		var removed: int = mini(assigned, overflow)
		worker_assignments[job_id] = assigned - removed
		overflow -= removed
	_recalculate_totals()
	_apply_assignments_to_entities()
	_emit_assignments_changed()


func reset(builder: SettlementBuilder) -> void:
	for entity in tower_entities() + barracks_entities():
		if entity.has_meta("job_id"):
			entity.remove_meta("job_id")
	job_targets.clear()
	job_serials.clear()
	settled_waves.clear()
	assigned_population = 0
	idle_population = 0
	arrow_tower_workers = 0
	last_report.clear()
	last_summary = ""
	job_order.clear()
	job_capacities.clear()
	job_labels.clear()
	worker_assignments.clear()
	assignments_locked = false
	user_modified_assignments = false
	production_progress.clear()
	total_continuous_production.clear()
	production_builder = null
	production_arrow_tower = null
	if production_barracks != null and is_instance_valid(production_barracks):
		production_barracks.set_assigned_workers(0)
	production_barracks = null
	for building in builder.placed_buildings():
		if is_instance_valid(building):
			building.assign_workers(0)
	jobs_changed.emit(job_order.duplicate())
	_emit_assignments_changed()


func job_label(job_id: StringName) -> String:
	return str(job_labels.get(job_id, job_id))


func job_capacity(job_id: StringName) -> int:
	return int(job_capacities.get(job_id, 0))


func assigned_workers_for(job_id: StringName) -> int:
	return int(worker_assignments.get(job_id, 0))


func job_id_for_target(target: Node) -> StringName:
	if target == null:
		return &""
	for job_id in job_order:
		if job_targets.get(job_id) == target:
			return job_id
	return &""


func job_target(job_id: StringName) -> Node:
	var target: Variant = job_targets.get(job_id)
	return target as Node if target is Node and is_instance_valid(target) else null


func retry_automatic_jobs() -> void:
	if choose_reachable_jobs.is_valid() and not user_modified_assignments and idle_population > 0 and not job_order.is_empty():
		var previous := worker_assignments
		_apply_auto_distribution()
		if previous != worker_assignments:
			_apply_assignments_to_entities()
			_emit_assignments_changed()


func _apply_auto_distribution() -> void:
	if choose_reachable_jobs.is_valid():
		worker_assignments = choose_reachable_jobs.call(job_order, job_capacities)
		_recalculate_totals()
		return
	var available_population: int = RunEconomy.current_population
	for job_id in job_order:
		var assigned: int = mini(int(job_capacities[job_id]), available_population)
		worker_assignments[job_id] = assigned
		available_population -= assigned
	_recalculate_totals()


func _recalculate_totals() -> void:
	assigned_population = 0
	for job_id in job_order:
		assigned_population += int(worker_assignments.get(job_id, 0))
	idle_population = maxi(0, RunEconomy.current_population - assigned_population)


func _apply_assignments_to_entities() -> void:
	arrow_tower_workers = 0
	for tower in tower_entities():
		var count: int = int(worker_assignments.get(entity_job_id(tower, &"arrow_tower"), 0))
		tower.enabled = tower.is_attackable() and count > 0
		arrow_tower_workers += count
	for camp in barracks_entities():
		camp.set_assigned_workers(int(worker_assignments.get(entity_job_id(camp, &"barracks"), 0)))
	if production_builder != null:
		for building in production_builder.placed_buildings():
			if is_instance_valid(building) and building.definition != null:
				building.assign_workers(int(worker_assignments.get(entity_job_id(building, building.definition.card_id), 0)))


func _emit_assignments_changed() -> void:
	assignments_changed.emit(
		worker_assignments.duplicate(true),
		assigned_population,
		idle_population,
		assignments_locked
	)


func _format_summary(report: Dictionary) -> String:
	var hunger_text: String = "，发生饥饿" if bool(report["is_hungry"]) else ""
	return "资源建筑持续生产中；波末消耗%d/%d食；岗位%d/%d（空闲%d）%s" % [
		int(report["food_consumed"]),
		int(report["food_required"]),
		int(report["assigned_population"]),
		RunEconomy.current_population,
		int(report["idle_population"]),
		hunger_text,
	]

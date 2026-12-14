class_name BarracksGuard
extends Node2D

const OptionalArt = preload("res://src/gameplay/art/optional_art.gd")

signal defeated(guard: BarracksGuard)
signal target_released(guard: BarracksGuard)

const DamageRules = preload("res://src/gameplay/combat/damage_calculator.gd")
const ArtVisualScript = preload("res://src/gameplay/art/art_visual.gd")
const GridPathFollowerScript = preload("res://src/gameplay/grid/grid_path_follower.gd")
const BipedVisualScript = preload("res://src/gameplay/art/grounded_biped_visual.gd")
const ART_SCALE = preload("res://src/gameplay/art/world_art_scale.gd")
static var GUARD_ATLAS = OptionalArt.texture("res://assets/units/guards/guard.png")
const GUARD_POSES = preload("res://assets/units/guards/feet.gd").POSES

var definition: GuardDefinition
var guard_index: int = -1
var current_health: int = 0
var active: bool = false
var engaged_enemy: EnemyActor
var attack_elapsed: float = 0.0
var total_damage: int = 0
var kill_count: int = 0
var move_speed: float = 72.0
var path_follower: RefCounted = GridPathFollowerScript.new()
var _grounded_visual: Sprite2D


func set_pathfinder(value: RefCounted) -> void:
	path_follower.set_pathfinder(value)


func _ready() -> void:
	add_to_group(&"map_units")
	var lighting := WorldLighting.for_actor(self)
	if lighting != null and lighting.actor_ground_layer() != null:
		_grounded_visual = BipedVisualScript.new()
		_grounded_visual.name = "GuardVisual"
		_grounded_visual.show_behind_parent = true
		_grounded_visual.configure_sprite(&"guard", GUARD_ATLAS, GUARD_POSES, ART_SCALE.height_for("guard", 25.0), lighting)
		add_child(_grounded_visual)
		return
	var art := ArtVisualScript.new() as ArtVisual
	art.show_behind_parent = true
	add_child(art)
	art.configure_world("guard", Vector2(18, 25), &"walk")


func configure(guard_definition: GuardDefinition, entity_index: int) -> void:
	definition = guard_definition
	guard_index = entity_index
	current_health = definition.maximum_health
	active = true
	engaged_enemy = null
	attack_elapsed = definition.attack_interval
	total_damage = 0
	kill_count = 0
	visible = true
	path_follower.invalidate()
	queue_redraw()


func maximum_health() -> int:
	return definition.maximum_health if definition != null else 0


func armor() -> int:
	return definition.armor if definition != null else 0


func is_active() -> bool:
	return active and current_health > 0


func is_available() -> bool:
	return is_active() and (engaged_enemy == null or not is_instance_valid(engaged_enemy))


func is_attackable() -> bool:
	return is_active()


func attackable_radius() -> float:
	return 18.0


func engage_enemy(enemy: EnemyActor) -> bool:
	if not is_available() or enemy == null or not is_instance_valid(enemy) or not enemy.is_alive():
		return false
	engaged_enemy = enemy
	path_follower.invalidate()
	attack_elapsed = definition.attack_interval
	if not enemy.died.is_connected(_on_engaged_enemy_died):
		enemy.died.connect(_on_engaged_enemy_died)
	return true


func release_enemy() -> void:
	if engaged_enemy != null and is_instance_valid(engaged_enemy):
		if engaged_enemy.died.is_connected(_on_engaged_enemy_died):
			engaged_enemy.died.disconnect(_on_engaged_enemy_died)
	engaged_enemy = null
	path_follower.invalidate()
	target_released.emit(self)


func perform_attack(enemy: EnemyActor) -> int:
	if not is_active() or definition == null:
		return 0
	if enemy == null or not is_instance_valid(enemy) or not enemy.is_alive() or enemy.definition == null:
		return 0
	var final_damage: int = DamageRules.physical_damage(
		definition.base_damage,
		enemy.definition.armor,
		definition.armor_penetration,
		1.0,
		1.0,
		definition.counter_multiplier_for(enemy.definition.enemy_id)
	)
	var applied_damage: int = enemy.apply_damage(final_damage)
	total_damage += applied_damage
	if not enemy.is_alive():
		kill_count += 1
	return applied_damage


func apply_enemy_attack(base_damage: int, _enemy_id: StringName) -> int:
	if not is_active() or base_damage <= 0:
		return 0
	var final_damage: int = DamageRules.physical_damage(base_damage, definition.armor)
	var health_before: int = current_health
	current_health = maxi(0, current_health - final_damage)
	var applied_damage: int = health_before - current_health
	queue_redraw()
	if current_health == 0:
		active = false
		defeated.emit(self)
	return applied_damage


func dismiss() -> void:
	if not active:
		return
	active = false
	current_health = 0
	defeated.emit(self)


func _process(delta: float) -> void:
	if not is_active() or definition == null:
		return
	if RunState.phase != RunState.Phase.WAVE_COMBAT:
		_update_pose(Vector2.ZERO, delta)
		return
	if engaged_enemy == null or not is_instance_valid(engaged_enemy) or not engaged_enemy.is_alive():
		if engaged_enemy != null:
			release_enemy()
		_update_pose(Vector2.ZERO, delta)
		return
	var previous_position := global_position
	if global_position.distance_to(engaged_enemy.global_position) > definition.attack_range_pixels:
		if path_follower.pathfinder != null:
			var movement: Dictionary = path_follower.advance(
				global_position,
				engaged_enemy.global_position,
				definition.attack_range_pixels,
				move_speed,
				delta
			)
			global_position = movement.position
	_update_pose(global_position - previous_position, delta)
	if global_position.distance_to(engaged_enemy.global_position) > definition.attack_range_pixels:
		return
	attack_elapsed = minf(definition.attack_interval, attack_elapsed + delta)
	if attack_elapsed < definition.attack_interval:
		return
	attack_elapsed = 0.0
	perform_attack(engaged_enemy)


func _update_pose(movement: Vector2, delta: float) -> void:
	if is_instance_valid(_grounded_visual):
		_grounded_visual.advance_pose(movement, delta)


func _on_engaged_enemy_died(_enemy: EnemyActor) -> void:
	engaged_enemy = null
	path_follower.invalidate()
	target_released.emit(self)


func _draw() -> void:
	if definition != null and current_health > 0:
		var health_ratio: float = float(current_health) / float(definition.maximum_health)
		var head_y: float = -ART_SCALE.height_for("guard", 25.0) - 7.0
		draw_rect(Rect2(-13.0, head_y, 26.0, 3.0), Color("2b1d25"))
		draw_rect(Rect2(-13.0, head_y, 26.0 * health_ratio, 3.0), Color("7ecf75"))

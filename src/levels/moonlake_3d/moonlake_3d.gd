extends "res://src/main/main.gd"

const SampleCamera = preload("res://src/levels/moonlake_3d/moonlake_camera.gd")
const SampleWorld = preload("res://src/levels/moonlake_3d/moonlake_presentation.gd")

var presentation: Node3D


func _ready() -> void:
	super._ready()
	# 2D 模拟和独立 CanvasLayer 继续运行。三维场景承担地图层的绘制。
	hide()
	presentation = SampleWorld.new()
	presentation.name = "MoonlakePresentation"
	add_child(presentation)
	presentation.configure(self)


func _create_map_camera() -> Camera2D:
	return SampleCamera.new()


func _on_map_card_dropped(card_index: int, map_position: Vector2) -> void:
	if not map_position.is_finite():
		_show_notice("请将建筑牌放到看得见的地表。")
		return
	super._on_map_card_dropped(card_index, map_position)


func _job_at_world_point(world_point: Vector2) -> StringName:
	if presentation != null:
		var job: StringName = presentation.job_at_screen(get_viewport().get_mouse_position())
		if not job.is_empty():
			return job
	return super._job_at_world_point(world_point) if world_point.is_finite() else &""

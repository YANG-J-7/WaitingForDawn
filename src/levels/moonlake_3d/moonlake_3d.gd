extends "res://src/main/main.gd"

const SampleCamera = preload("res://src/levels/moonlake_3d/moonlake_camera.gd")
const SampleWorld = preload("res://src/levels/moonlake_3d/moonlake_presentation.gd")
const COAST_FRAME_CENTER := Vector2(117, 27) * GridMapModel.CELL_SIZE
# 设计图的 16:9 取景尺寸，沿相机的水平轴和垂直轴计量。
const COAST_FRAME_SIZE := Vector2(6784, 3816)

@export var coastal_map := false

var presentation: Node3D


func _ready() -> void:
	super._ready()
	# 2D 模拟和独立 CanvasLayer 继续运行。三维场景承担地图层的绘制。
	hide()
	presentation = SampleWorld.new()
	presentation.name = "MoonlakePresentation"
	add_child(presentation)
	presentation.configure(self, coastal_map)
	if coastal_map:
		map_camera.show_opening_preview()


func _create_map_camera() -> Camera2D:
	var camera := SampleCamera.new()
	if coastal_map:
		camera.pitch_degrees = 45.0
		camera.azimuth_degrees = 46.0
		camera.design_frame_center = COAST_FRAME_CENTER
		camera.design_frame_size = COAST_FRAME_SIZE
		camera.build_zoom = 0.32
		camera.wheel_zoom_step = 1.10
	return camera


func _on_reset_pressed() -> void:
	super._on_reset_pressed()
	if coastal_map:
		_update_map_view_rect()
		map_camera.show_opening_preview()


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

extends Node

## F6 直接用可玩海岸的摄像机、模型和灯光查看样区，正式对局无需调试按键。
@onready var game := $MoonlakeCoast
var _sunrise := false


func _ready() -> void:
	game.start_button.pressed.emit()
	game.set_process(false)
	game.wave_controller.set_process(false)
	game.get_node("HUD").hide()
	_select_view(KEY_1)


func _select_view(key: Key) -> void:
	var camera = game.map_camera
	if key == KEY_5:
		camera.show_full_map()
		return
	if camera.overview:
		camera.toggle_overview()
	camera.set_view_level(&"build" if key == KEY_1 else &"detail")
	var targets := {KEY_1: Vector2(132,-12), KEY_2: Vector2(130,-18),
		KEY_3: Vector2(123,-44), KEY_4: Vector2(146,5), KEY_6: Vector2(107,-26)}
	camera.focus_world(targets[key] * GridMapModel.CELL_SIZE)


func _input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	match event.keycode:
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6:
			_select_view(event.keycode)
		KEY_SPACE:
			_sunrise = not _sunrise
			RunState.campaign_elapsed_seconds = RunState.CAMPAIGN_DURATION_SECONDS if _sunrise else 0.0
		_:
			return
	get_viewport().set_input_as_handled()

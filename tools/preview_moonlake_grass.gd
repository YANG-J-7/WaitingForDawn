extends Node

## 复用海岸实际镜头和时钟。数字键切换固定机位，空格对照月夜和破晓。
const VIEWS := [
	["全景", &"overview", Vector2.ZERO],
	["中央建设", &"build", Vector2(98,42)],
	["中央近景", &"detail", Vector2(98,42)],
	["北侧山脚", &"detail", Vector2(75,4)],
	["西侧林缘", &"detail", Vector2(48,48)],
	["南侧草坡", &"detail", Vector2(94,83)],
	["东侧双湾", &"build", Vector2(141,40)],
	["东北山台", &"detail", Vector2(117,-25)],
	["西岔道", &"detail", Vector2(107,-26)],
]
@onready var game := $MoonlakeCoast
var dawn := true


func _ready() -> void:
	game.start_button.pressed.emit()
	game.set_process(false)
	game.wave_controller.set_process(false)
	game.get_node("HUD").hide()
	show_view(0, true)


func show_view(index: int, sunrise: bool) -> void:
	dawn = sunrise
	RunState.campaign_elapsed_seconds = RunState.CAMPAIGN_DURATION_SECONDS if dawn else 0.0
	var camera = game.map_camera
	if index == 0:
		camera.show_full_map()
	else:
		camera.set_view_level(VIEWS[index][1])
		camera.focus_world(VIEWS[index][2] * GridMapModel.CELL_SIZE)


func _input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	if event.keycode >= KEY_1 and event.keycode <= KEY_9:
		show_view(event.keycode - KEY_1, dawn)
	elif event.keycode == KEY_SPACE:
		dawn = not dawn
		RunState.campaign_elapsed_seconds = RunState.CAMPAIGN_DURATION_SECONDS if dawn else 0.0
	else:
		return
	get_viewport().set_input_as_handled()

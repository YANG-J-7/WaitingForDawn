extends Node

## 使用场内野狼、寻路器和三维表现。评审目标是逐个抵达格心，故仅去掉对城攻击停距。
class SurveyWolf extends EnemyActor:
	func _path_stop_radius() -> float:
		return 0.0

const Survey := preload("res://tools/moonlake_coast_survey.gd")
const Stair := preload("res://tools/moonlake_trial_stair.gd")
const WOLF := preload("res://src/data/enemies/wolf.tres")
const NAMES := ["E2 经中路至平原", "S6 上下口", "西侧林口备选", "东北同层", "自由寻路"]
const MIDDLE := [Vector2i(115,3), Vector2i(116,5), Vector2i(123,5), Vector2i(131,5), Vector2i(139,10),
	Vector2i(147,14), Vector2i(149,18), Vector2i(143,21), Vector2i(143,22)]
const SKIRT := [Vector2i(149,25), Vector2i(148,27), Vector2i(145,32), Vector2i(141,35)]
const STEPS := [Vector2i(145,22), Vector2i(145,27), Vector2i(141,35)]
const CENTERS := [Vector3(132,0,17), Vector3(146,0,28), Vector3(49,0,46), Vector3(157,0,9), Vector3(132,0,17)]
const DT := 1.0 / 60.0
@export var trial_stair := false
@onready var game := $MoonlakeCoast
@onready var grid: GridMapModel = game.grid_map_model
@onready var camera: Camera3D = game.presentation.camera
var wolf := SurveyWolf.new()
var survey: Survey
var selected := 0
var route := []
var index := 1
var direction := 1
var playing := true
var done := false
var overlay := Control.new()
var planned := PackedVector3Array()
var walls := {}
var following := false
var west_overview := false
var installed := false
var initialized := false


func _ready() -> void:
	game.start_button.pressed.emit()
	game.set_process(false)
	game.wave_controller.set_process(false)
	game.presentation.set_process(false)
	game.get_node("HUD").hide()
	await get_tree().physics_frame
	await get_tree().physics_frame
	survey = Survey.new(game)
	if trial_stair:
		for z in range(23, 33):
			if survey.spawns.has(Vector2i(Stair.X, z)):
				push_error("候选梯与出生区重叠，停止走查")
				return
		var stair := Stair.new()
		game.presentation.terrain.add_child(stair)
		installed = stair.install(grid)
		if not installed:
			push_error("候选梯占地已变化，停止走查")
			return
		await get_tree().physics_frame
		await get_tree().physics_frame
	RunState.phase = RunState.Phase.WAVE_COMBAT
	RunState.campaign_elapsed_seconds = RunState.CAMPAIGN_DURATION_SECONDS
	game.add_child(wolf)
	# 统一由评审台步进，否则截图等待绘制时野狼还会自行移动。
	wolf.set_physics_process(false)
	game.wave_controller.enemies.append(wolf)
	wolf.set_pathfinder(game.grid_pathfinder)
	var layer := CanvasLayer.new()
	add_child(layer)
	layer.add_child(overlay)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.draw.connect(_draw_review)
	select(1 if trial_stair else 0)
	initialized = true


func select(which: int, sign_dir := 1) -> void:
	clear_walls()
	west_overview = false
	selected = which
	var exit := STEPS if trial_stair else SKIRT
	route = [MIDDLE + exit, exit, [Vector2i(44,46),Vector2i(55,46)],
		[Vector2i(157,10),Vector2i(157,7)], [MIDDLE[0],exit[-1]]][which]
	direction = sign_dir
	var start := 0 if direction > 0 else route.size() - 1
	index = start + direction
	done = false
	wolf.configure(WOLF, grid.cell_center(route[start]), grid.cell_center(route[index]))
	_replan()
	sync()


func _replan() -> void:
	planned.clear()
	var start := wolf.global_position
	planned.append(game.presentation.terrain.to_scene_point(start))
	for j in range(index, route.size() if direction > 0 else -1, direction):
		var target := grid.cell_center(route[j])
		var path: PackedVector2Array = game.grid_pathfinder.find_path(start, target)
		if path.is_empty():
			break
		for p in path:
			planned.append(game.presentation.terrain.to_scene_point(p))
		start = target


func reverse() -> void:
	index -= direction
	direction *= -1
	done = false
	_aim()
	_replan()


func _aim() -> void:
	wolf.city_target_position = grid.cell_center(route[index])
	wolf.target_position = wolf.city_target_position
	wolf.has_reached_target = false


func advance() -> void:
	if done:
		return
	wolf._physics_process(DT)
	if wolf.has_reached_target:
		var next := index + direction
		if next < 0 or next >= route.size():
			done = true
		else:
			index = next
			_aim()


func sync() -> void:
	game.presentation._process(DT)
	camera.size = 6.5 if following else [46.0, 15.0, 11.0, 7.0, 46.0][selected]
	var at: Vector3 = game.presentation.terrain.to_scene_point(wolf.global_position) if following else CENTERS[selected]
	if west_overview:
		camera.size = 60
		at = Vector3(19, 4, 46)
	camera.global_position = at + camera.global_basis.z * 180
	overlay.queue_redraw()


func _physics_process(_delta: float) -> void:
	if not initialized or not playing:
		return
	if done:
		reverse()
	advance()
	sync()


func block(cell: Vector2i) -> bool:
	var id := StringName("probe_%d_%d" % [cell.x, cell.y])
	if cell == grid.world_to_cell(wolf.global_position) or not grid.occupy(id, grid.cell_center(cell), Vector2i.ONE):
		return false
	walls[cell] = id
	_replan()
	return true


func clear_walls() -> void:
	for id in walls.values():
		grid.release(id)
	walls.clear()


func _input(event: InputEvent) -> void:
	if not initialized or not event is InputEventKey or not event.pressed or event.echo:
		return
	match event.keycode:
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5:
			select(event.keycode - KEY_1)
		KEY_6:
			select(2)
			west_overview = true
		KEY_SPACE:
			playing = not playing
		KEY_R:
			reverse()
		KEY_F:
			west_overview = false
			following = not following
		KEY_B:
			get_tree().change_scene_to_file("res://tools/preview_moonlake_%s.tscn" % ("corridors" if trial_stair else "trial"))
			return
		KEY_P:
			var folder := "res://.codex-temp/coast3/"
			DirAccess.make_dir_recursive_absolute(folder)
			if survey.write_report(folder + "survey.csv"):
				print("原线逐格核对表已保存到 ", folder, "survey.csv")
			else:
				push_error("无法写入海岸逐格核对表")
		KEY_W:
			if walls.is_empty():
				if trial_stair and selected in [0, 1] and (route[index] == Vector2i(145,27) or grid.world_to_cell(wolf.position).x == 145):
					block(Vector2i(145,22))
					block(Vector2i(145,33))
				else:
					block(route[index])
			else:
				clear_walls()
				_replan()
		_:
			return
	sync()


func _draw_review() -> void:
	var width := overlay.size.x
	var font := ThemeDB.fallback_font
	var green := Color("6effcc")
	var red := Color("ff7256")
	var points := PackedVector2Array()
	for p in planned:
		points.append(camera.unproject_position(p))
	if points.size() > 1:
		overlay.draw_polyline(points, Color("103936"), 4.5, true)
		overlay.draw_polyline(points, green, 2, true)
		for p in points:
			overlay.draw_circle(p, 2.5, green)
	for i in range(2,3) if west_overview else range(2):
		for cell: Vector2i in survey.routes[i]:
			var r: Dictionary = survey.routes[i][cell]
			if r.walk:
				continue
			var y: float = r.height if r.height != null else game.presentation.terrain.WATER_LEVEL
			var p := camera.unproject_position(Vector3(cell.x+.5, y, cell.y+.5))
			overlay.draw_circle(p, 5, Color("5d251a"))
			overlay.draw_circle(p, 3.6, red)
	for cell: Vector2i in walls:
		var p := camera.unproject_position(game.presentation.terrain.to_scene_point(grid.cell_center(cell)))
		overlay.draw_rect(Rect2(p - Vector2.ONE * 7, Vector2.ONE * 14), red)
	var at := camera.unproject_position(game.presentation.terrain.to_scene_point(wolf.global_position))
	overlay.draw_arc(at, 16, 0, TAU, 36, Color("ffda74"), 2, true)
	overlay.draw_rect(Rect2(0,0,width,48),Color("102322ed"))
	overlay.draw_rect(Rect2(0,overlay.size.y-32,width,32),Color("102322ed"))
	var mode := "B   候选十级梯" if trial_stair else "A   现有海岸"
	var title := "%s    /    %s    %s     %s" % [mode, NAMES[selected], "正向" if direction>0 else "反向",grid.world_to_cell(wolf.global_position)]
	overlay.draw_string(font,Vector2(16,30),title,0,-1,18,Color.WHITE)
	overlay.draw_string(font,Vector2(width-382,29),"绿线  规划路径      红点  原线冲突      黄圈  实际野狼",0,-1,14,green)
	overlay.draw_string(font,Vector2(16,overlay.size.y-11),
		"1  全段    2  梯口    3  西侧    4  东北    5  自由寻路    6  林口对照     B  换方案    F  跟随    R  折返    W  封路或恢复    空格  暂停",0,-1,14,Color.WHITE)

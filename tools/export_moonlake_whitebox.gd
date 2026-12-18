extends SceneTree

## 读取当前 3D 样区地形，为 Blender 白模导出有坐标的取样数据。
const LEVEL_PATH := "res://src/levels/moonlake_3d/moonlake_3d.tscn"
const SCENERY_MARGIN := 112


func _initialize() -> void:
	_export.call_deferred()


func _export() -> void:
	var arguments := OS.get_cmdline_user_args()
	if arguments.size() != 1:
		push_error("请在 -- 后指定白模取样 JSON 路径。")
		quit(1)
		return
	var level := load(LEVEL_PATH) as PackedScene
	if level == null:
		push_error("无法加载月湖山谷 3D 样区。")
		quit(1)
		return
	var game = level.instantiate()
	root.add_child(game)
	await process_frame
	if game.get("presentation") == null:
		push_error("月湖山谷 3D 样区未完成初始化。")
		quit(1)
		return
	var terrain = game.presentation.terrain
	var runtime = game.map_runtime
	var size: Vector2i = terrain.grid_size
	var kinds: PackedStringArray = terrain.kinds
	var heights: PackedFloat32Array = terrain.heights
	var scenery: Array[Array] = []
	for y in range(-SCENERY_MARGIN, size.y + SCENERY_MARGIN + 1, 2):
		var row: Array[float] = []
		for x in range(-SCENERY_MARGIN, size.x + SCENERY_MARGIN + 1, 2):
			row.append(terrain.height_at(Vector2(x, y) * terrain.CELL_SIZE))
		scenery.append(row)
	var data := {
		"grid_size": [size.x, size.y],
		"cell_size": terrain.CELL_SIZE,
		"kinds": Array(kinds),
		"heights": Array(heights),
		"terrain_rows": runtime.construction_rows,
		"scenery_margin": SCENERY_MARGIN,
		"scenery_step": 2,
		"scenery": scenery,
		"water_level": terrain.WATER_LEVEL,
		"platforms": runtime.mountain_travel.get("platforms", []),
		"stair_centerlines": runtime.mountain_travel.get("stair_centerlines", []),
		"stair_treads": runtime.navigation_patch.get("stair_treads", []),
		"forest_spawns": runtime.navigation_patch.get("forest_spawn_cells", []),
	}
	var controls := preload("res://tools/moonlake_route_points.gd").control_points()
	data["valley_route"] = []
	for point: Vector2 in controls[0]:
		data.valley_route.append([point.x, point.y])
	var output := FileAccess.open(arguments[0], FileAccess.WRITE)
	if output == null:
		push_error("无法写入白模取样数据。")
		quit(1)
		return
	output.store_string(JSON.stringify(data))
	output.close()
	print("已导出 %d × %d 格、%d 段石梯、%d 处山台。" % [
		size.x, size.y, data.stair_centerlines.size(), data.platforms.size()])
	quit()

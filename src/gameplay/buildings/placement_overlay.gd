extends Node2D

const MapLayout = preload("res://src/gameplay/buildings/map_layout.gd")

var main: Node
var dragged_card: OpeningCardDefinition
var _construction_spans: Array[Rect2] = []


func configure(owner_main: Node) -> void:
	main = owner_main
	_construction_spans.clear()
	var rows: PackedStringArray = main.map_runtime.construction_rows
	var cell_size := MapLayout.GRID_CELL_SIZE
	# 合并每行的连续陆地，只在关卡加载时生成绘制矩形。
	for y in rows.size():
		var row := rows[y]
		var start := -1
		for x in row.length() + 1:
			if x < row.length() and (row[x] == "l" or row[x] == "p"):
				if start < 0:
					start = x
			elif start >= 0:
				_construction_spans.append(Rect2(start * cell_size, y * cell_size, (x - start) * cell_size, cell_size))
				start = -1


func _draw() -> void:
	if dragged_card == null or main == null:
		return
	for span in _construction_spans:
		draw_rect(span, Color(0.28, 0.81, 0.53, 0.18))
	_draw_build_grid()
	for footprint in main.building_footprints():
		var center: Vector2 = footprint.position
		var radius: float = footprint.radius
		draw_circle(center, radius, Color(1.0, 0.66, 0.25, 0.18))
		draw_arc(center, radius, 0, TAU, 48, Color("ffc46b"), 1.5)
	var preview: Dictionary = main.placement_preview(dragged_card, get_global_mouse_position())
	var color := Color("73e8ad") if preview.valid else Color("ff7777")
	var footprint_size := Vector2(preview.footprint) * MapLayout.GRID_CELL_SIZE
	var footprint_rect := Rect2(preview.position - footprint_size * 0.5, footprint_size)
	draw_rect(footprint_rect, Color(color, 0.2), true)
	draw_rect(footprint_rect, color, false, 2.0)


func _draw_build_grid() -> void:
	var grid_color := Color(0.52, 0.72, 0.74, 0.16)
	var grid_size: Vector2i = main.map_runtime.grid_size
	var world_size: Vector2 = main.map_runtime.bounds.size
	for x in range(grid_size.x + 1):
		var world_x := float(x) * MapLayout.GRID_CELL_SIZE
		draw_line(Vector2(world_x, 0), Vector2(world_x, world_size.y), grid_color, 1.0)
	for y in range(grid_size.y + 1):
		var world_y := float(y) * MapLayout.GRID_CELL_SIZE
		draw_line(Vector2(0, world_y), Vector2(world_size.x, world_y), grid_color, 1.0)

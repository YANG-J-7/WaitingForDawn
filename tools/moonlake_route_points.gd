extends RefCounted

const LEVEL := preload("res://src/levels/level_001.tres")


static func control_points() -> Array[PackedVector2Array]:
	var nav: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(LEVEL.navigation_patch_path))
	var valley := PackedVector2Array()
	for v: Vector2 in LEVEL.valley_footpoints:
		valley.append(v / GridMapModel.CELL_SIZE)
	var points := {}
	for pair: Array in nav.mountain_footpoints:
		var p := Vector2(pair[0], pair[1]) / GridMapModel.CELL_SIZE
		points[Vector2i(p.floor())] = p
	# 从谷道末端向西绕过山嘴，再沿南侧土路回到 S6 上口。
	for cell in [
		Vector2i(149, 18), Vector2i(148, 18), Vector2i(147, 18), Vector2i(147, 19),
		Vector2i(146, 19), Vector2i(145, 19), Vector2i(145, 20), Vector2i(144, 20),
		Vector2i(143, 20), Vector2i(143, 21), Vector2i(143, 22), Vector2i(144, 22),
		Vector2i(145, 22), Vector2i(145, 23), Vector2i(146, 23), Vector2i(147, 23),
		Vector2i(147, 24), Vector2i(148, 24), Vector2i(149, 24), Vector2i(149, 25),
		Vector2i(150, 25), Vector2i(150, 26), Vector2i(149, 26), Vector2i(149, 27),
		Vector2i(148, 27),
	]:
		valley.append(points[cell])
	var stair := PackedVector2Array([valley[-1]])
	var cells: Array = nav.stair_treads[5].cells.duplicate()
	cells.reverse()
	for cell: Array in cells:
		stair.append(points[Vector2i(cell[0], cell[1])])
	stair.append(points[Vector2i(145, 32)])
	# 林口与新增梯沿 Blender 白模提案中线，保留两端接地段。
	return [valley, stair, PackedVector2Array([Vector2(-17, 43), Vector2(-9, 45),
		Vector2(0, 46), Vector2(8.9, 46)]), PackedVector2Array([Vector2(157, 10.6),
		Vector2(157, 10), Vector2(157, 8), Vector2(157, 7.4)])]

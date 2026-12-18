extends RefCounted

## 与白模共用折线和采样间距。冲突按格去重，高程与坡度保留格心和实际折线两种读数。
const POINTS := preload("res://tools/moonlake_route_points.gd")
const TITLES := ["E2", "S6", "西侧林口", "东北梯"]
var grid: GridMapModel
var terrain: Node3D
var routes: Array[Dictionary] = []
var spawns := {}
var resources := {}


func _init(game: Node) -> void:
	grid = game.grid_map_model
	terrain = game.presentation.terrain
	var zones: Array = game.wave_controller.spawn_zones
	for i in zones.size():
		for point: Vector2 in zones[i]:
			spawns[grid.world_to_cell(point)] = i + 1
	for z in grid.grid_size.y:
		for x in grid.grid_size.x:
			var cell := Vector2i(x, z)
			var site: StringName = grid.cell_data(cell).resource_site_id
			if site != &"":
				resources.get_or_add(site, []).append(cell)
	for path in POINTS.control_points():
		var cells := {}
		var last := path[0]
		for point in path:
			var n := maxi(1, ceili(point.distance_to(last) / .05))
			for j in range(0 if cells.is_empty() else 1, n + 1):
				var p := last.lerp(point, float(j) / n)
				var c := Vector2i(p.floor())
				if not cells.has(c):
					cells[c] = describe(c)
				var r: Dictionary = cells[c]
				var hit: Dictionary = terrain.sample_land(p)
				if hit.is_empty():
					r.misses += 1
					continue
				r.low = minf(r.low, hit.position.y)
				r.high = maxf(r.high, hit.position.y)
				r.peak = maxf(r.peak, slope(hit))
				r.trees += int(terrain.is_tree_hit(hit))
			last = point
		routes.append(cells)


static func slope(hit: Dictionary) -> float:
	return rad_to_deg(acos(clampf(absf(hit.normal.y), 0, 1)))


func describe(c: Vector2i) -> Dictionary:
	var data := grid.cell_data(c)
	var center := grid.cell_center(c)
	var hit: Dictionary = terrain.sample_land(center / GridMapModel.CELL_SIZE)
	return {
		"type": data.get("terrain_type", "越界"), "walk": grid.is_walkable(c),
		"occupied": grid.is_walkable(c) and grid.is_solid(c),
		"build": grid.can_place(center, Vector2i.ONE),
		"site": data.get("resource_site_id", ""), "zone": spawns.get(c, 0),
		"height": hit.position.y if hit else null, "slope": slope(hit) if hit else null,
		"level": grid.navigation_data(c).level, "stair": grid.navigation_data(c).stair,
		"low": INF, "high": -INF, "peak": -1.0, "misses": 0, "trees": 0
	}


func write_report(path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not file:
		return false
	file.store_csv_line(["路线","X","Z","地形","可走","静态占用","可放1格","资源","出生组",
		"格心高度","格心坡度°","导航层","梯号","原线最低","原线最高","原线最大坡度°","漏射","树冠命中"])
	for i in routes.size():
		for cell: Vector2i in routes[i]:
			var r: Dictionary = routes[i][cell]
			var row := PackedStringArray([TITLES[i], str(cell.x), str(cell.y)])
			for value in r.values():
				row.append("" if value == null or (value is float and is_inf(value)) else str(value))
			file.store_csv_line(row)
	file.flush()
	return file.get_error() == OK

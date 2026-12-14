extends Node2D
## 已确认山体作为地表层绘制；主图与小地图共用组件位置及统一尺度。
var layouts: Array[Dictionary] = []
var dawn_materials: Array[ShaderMaterial] = []

func configure(context: RefCounted, overview_only: bool = false, actor_layer: Node2D = null) -> void:
	for component: Dictionary in context.modules:
		if component.role != "mountain": continue
		var path: String = component.payload.get("visual_layout", "")
		if path.is_empty(): continue
		var layout: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
		layouts.append(layout)
		var sprite := Sprite2D.new()
		sprite.name = component.instance_id
		sprite.texture = load(layout.texture)
		sprite.centered = false
		sprite.position = component.origin + Vector2(layout.origin[0], layout.origin[1])
		sprite.scale = Vector2.ONE * float(layout.scale)
		sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		var mask_path: String = layout.get("dawn_arrival_mask", "")
		if not overview_only and not mask_path.is_empty():
			var dawn_material := ShaderMaterial.new()
			dawn_material.shader = preload("res://src/gameplay/art/mountain_dawn.gdshader")
			dawn_material.set_shader_parameter("arrival_mask", load(mask_path))
			sprite.material = dawn_material
			dawn_materials.append(dawn_material)
		add_child(sprite)
		if not overview_only and actor_layer != null and layout.has("valley_foreground"):
			_add_valley_foreground(actor_layer, sprite, layout.valley_foreground)


func _add_valley_foreground(actor_layer: Node2D, mountain: Sprite2D, cutout: Dictionary) -> void:
	var texture := load(cutout.texture) as Texture2D
	var source_origin := Vector2(cutout.source_origin[0], cutout.source_origin[1])
	# 按山嘴的落地边排序，谷内的单位被遮住，走出谷口后自然回到前方。
	var anchor := Node2D.new()
	anchor.name = "ValleyForeground"
	var mountain_origin := actor_layer.to_local(mountain.global_position)
	anchor.position = mountain_origin + Vector2(source_origin.x, cutout.sort_source_y) * mountain.scale
	actor_layer.add_child(anchor)
	var foreground := Sprite2D.new()
	foreground.texture = texture
	foreground.centered = false
	foreground.position = mountain_origin + source_origin * mountain.scale - anchor.position
	foreground.scale = mountain.scale
	foreground.texture_filter = mountain.texture_filter
	if mountain.material is ShaderMaterial:
		var dawn_material := mountain.material.duplicate() as ShaderMaterial
		var source_size := mountain.texture.get_size()
		var origin_uv := source_origin / source_size
		var size_uv := texture.get_size() / source_size
		dawn_material.set_shader_parameter("arrival_uv_rect", Vector4(origin_uv.x, origin_uv.y, size_uv.x, size_uv.y))
		dawn_material.set_shader_parameter("foreground_cutout", true)
		dawn_material.set_shader_parameter("mountain_source", mountain.texture)
		foreground.material = dawn_material
		dawn_materials.append(dawn_material)
	anchor.add_child(foreground)

func set_dawn_progress(progress: float) -> void:
	for dawn_material in dawn_materials:
		dawn_material.set_shader_parameter("dawn_progress", progress)

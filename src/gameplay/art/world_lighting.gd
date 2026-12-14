class_name WorldLighting
extends Node2D
## 每个世界画布一个控制器；置于所有地面贴花之后、单位/建筑主体之前。
signal main_light_changed

const Profile = preload("res://src/gameplay/art/world_lighting_profile.gd")
const SHADOW_SHADER = preload("res://src/gameplay/art/world_shadow.gdshader")
const DAWN_ACTOR_KEY := Vector2(0.68, -0.74)
## 单位材质自行计算主光，仍由 Godot 接收同画布的局部灯。
const ACTOR_LIGHT_MASK := 2
var profile: Resource = Profile.new()
var scope: Node
var world_bounds := Rect2()
var terrain_receiver: Node2D
var sky_light: PointLight2D
var sun_light: PointLight2D
var ambient: CanvasModulate
var lighting_enabled := true
var dawn_progress := 0.0
var dawn_blend: float = 0.0
var preview_dawn: float = -1.0
var casters: Array[WeakRef] = []
var emitters: Array[WeakRef] = []
var drawn_shadow_count := 0
var legacy_shadows: Array[WeakRef] = []
var _draw_colors := PackedColorArray([Color.WHITE])
var ground_layers: Array[WeakRef] = []
var contact_texture: GradientTexture2D
var contact_layer: GroundShadowLayer

# 接触纹理已有羽化，单独绘制，避免再次经过轮廓影的八纹素模糊。
class GroundShadowLayer extends Node2D:
	var lighting: Node2D
	func _draw() -> void:
		lighting._draw_ground_shadows(self)

func _make_contact_texture() -> void:
	contact_texture = GradientTexture2D.new()
	contact_texture.width = 96
	contact_texture.height = 96
	contact_texture.fill = GradientTexture2D.FILL_RADIAL
	contact_texture.fill_from = Vector2(0.5,0.5)
	contact_texture.fill_to = Vector2(1.0,0.5)
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0,0.48,0.78,1.0])
	gradient.colors = PackedColorArray([Color.WHITE,Color(1,1,1,0.92),Color(1,1,1,0.38),Color(1,1,1,0)])
	contact_texture.gradient = gradient

func register_ground_layer(ground: Node2D) -> void:
	# 地面层由组件声明，不依赖主城名称或地图固定坐标。
	for ref in ground_layers:
		if ref.get_ref() == ground: return
	ground_layers.append(weakref(ground))
	_sort_after_ground.call_deferred()

func _sort_after_ground() -> void:
	if not is_inside_tree() or not is_instance_valid(scope): return
	if get_parent() != scope: reparent(scope,true)
	var last_ground := -1
	for ref in ground_layers:
		var ground = ref.get_ref()
		if ground != null and ground.get_parent() == scope:
			last_ground = maxi(last_ground,ground.get_index())
	if last_ground >= 0:
		# 已在最晚地面之后时不重复移动，防止同级索引收缩产生反向越位。
		if get_index() <= last_ground: scope.move_child(self,last_ground)

func register_legacy_shadow(shadow: CanvasItem) -> void:
	for index in range(legacy_shadows.size()-1,-1,-1):
		if legacy_shadows[index].get_ref() == shadow: return
		if legacy_shadows[index].get_ref() == null: legacy_shadows.remove_at(index)
	legacy_shadows.append(weakref(shadow))
	shadow.visible = profile.shadows_enabled and profile.entity_shadows_enabled and not lighting_enabled
	if shadow.get_parent() is Node2D: register_ground_layer(shadow.get_parent())

func _ready() -> void:
	add_to_group(&"world_lighting_systems")
	_make_contact_texture()
	ambient = CanvasModulate.new()
	ambient.name = "Ambient"
	add_child(ambient)
	if world_bounds.has_area():
		sky_light = _add_sky_light("SkyLight", profile.moon_span)
		if profile.layered_dawn:
			sun_light = _add_sky_light("SunLight", 1.2)
			var east := Vector2(world_bounds.end.x, world_bounds.position.y + world_bounds.size.y * 0.28)
			sun_light.global_position = (scope as Node2D).to_global(east) if scope is Node2D else east
	var shadow_material := ShaderMaterial.new()
	shadow_material.shader = SHADOW_SHADER
	material = shadow_material
	contact_layer = GroundShadowLayer.new()
	contact_layer.name = "GroundShadows"
	contact_layer.lighting = self
	var contact_material := CanvasItemMaterial.new()
	contact_material.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	contact_layer.material = contact_material
	add_child(contact_layer)
	RunState.campaign_time_changed.connect(_on_campaign_time_changed)
	_on_campaign_time_changed(RunState.campaign_remaining_seconds())

func _add_sky_light(light_name: String, span: float) -> PointLight2D:
	var light := PointLight2D.new()
	light.name = light_name
	light.texture = WorldLightEmitter.light_texture()
	light.texture_scale = maxf(world_bounds.size.x, world_bounds.size.y) * span / light.texture.get_width()
	add_child(light)
	return light

func register_caster(caster: Node) -> void:
	for ref in casters:
		if ref.get_ref() == caster: return
	casters.append(weakref(caster))
	queue_redraw()
	if is_instance_valid(contact_layer): contact_layer.queue_redraw()

func unregister_caster(caster: Node) -> void:
	for index in range(casters.size()-1,-1,-1):
		if casters[index].get_ref() == caster or casters[index].get_ref() == null: casters.remove_at(index)
	queue_redraw()
	if is_instance_valid(contact_layer): contact_layer.queue_redraw()

func register_emitter(emitter: Node) -> void:
	for ref in emitters:
		if ref.get_ref() == emitter: return
	emitters.append(weakref(emitter))

func unregister_emitter(emitter: Node) -> void:
	for index in range(emitters.size()-1,-1,-1):
		if emitters[index].get_ref() == emitter or emitters[index].get_ref() == null: emitters.remove_at(index)

func set_lighting_enabled(value: bool) -> void:
	lighting_enabled = value
	_apply_ambient()
	for ref in legacy_shadows:
		var shadow = ref.get_ref()
		if shadow != null: shadow.visible = profile.shadows_enabled and profile.entity_shadows_enabled and not value
	for ref in emitters:
		var emitter = ref.get_ref()
		if emitter != null: emitter._process(0.0)
	main_light_changed.emit()
	queue_redraw()
	if is_instance_valid(contact_layer): contact_layer.queue_redraw()

func _on_campaign_time_changed(remaining: float) -> void:
	dawn_progress = clampf(1.0 - remaining / maxf(1.0, profile.dawn_duration), 0.0, 1.0)
	dawn_blend = smoothstep(0.0, 1.0, dawn_progress)
	if preview_dawn >= 0.0:
		dawn_progress = preview_dawn
		dawn_blend = preview_dawn
	if is_instance_valid(sky_light):
		var progress := clampf(1.0-remaining/RunState.CAMPAIGN_DURATION_SECONDS,0.0,1.0)
		var position_on_map := world_bounds.position+Vector2(world_bounds.size.x*progress,0.0)
		sky_light.global_position = (scope as Node2D).to_global(position_on_map) if scope is Node2D else position_on_map
	_apply_ambient()
	main_light_changed.emit()
	queue_redraw()
	if is_instance_valid(contact_layer): contact_layer.queue_redraw()

func _apply_ambient() -> void:
	if is_instance_valid(ambient): ambient.color = profile.night_ambient.lerp(profile.dawn_ambient,dawn_blend) if lighting_enabled else Color.WHITE
	if not is_instance_valid(sky_light):
		return
	if is_instance_valid(sun_light):
		# 山脊先通过局部遮罩见光，泛照延后，保留破晓时的冷暖层次。
		sky_light.color = profile.night_sky_color
		sky_light.energy = profile.night_sky_energy * (1.0 - dawn_blend)
		sky_light.enabled = lighting_enabled and sky_light.energy > 0.0
		sun_light.color = profile.dawn_sky_color
		sun_light.energy = profile.dawn_sky_energy * smoothstep(0.58, 1.0, dawn_progress)
		sun_light.enabled = lighting_enabled and sun_light.energy > 0.0
		if is_instance_valid(terrain_receiver) and terrain_receiver.has_method(&"update_dawn"):
			terrain_receiver.update_dawn(dawn_progress if lighting_enabled else 0.0)
	else:
		sky_light.enabled = lighting_enabled
		sky_light.color = profile.night_sky_color.lerp(profile.dawn_sky_color,dawn_blend)
		sky_light.energy = lerpf(profile.night_sky_energy,profile.dawn_sky_energy,dawn_blend)
	if is_instance_valid(terrain_receiver):
		var terrain_opacity: float = profile.terrain_shadow_opacity*lerpf(1.0,0.65,dawn_blend) if lighting_enabled and profile.shadows_enabled else 0.0
		terrain_receiver.update_terrain_shadow(sky_light.global_position,terrain_opacity,profile.terrain_shadow_reach)
		if terrain_receiver.has_method(&"update_forest_lighting"):
			terrain_receiver.update_forest_lighting(self)

func shadow_direction_at(point: Vector2) -> Vector2:
	if not is_instance_valid(sky_light): return profile.shadow_direction.normalized()
	var away := point-sky_light.global_position
	# 近北缘也保留最小投影纵深，防止光源经过正上方时影子翻转或压成线。
	away.y = maxf(away.y,world_bounds.size.y*0.18)
	return away.normalized()


func actor_key_direction_at(point: Vector2, sample: Dictionary) -> Vector2:
	if not is_instance_valid(sun_light):
		var key_position: Vector2 = sample.position
		return (key_position - point).normalized()
	# 月光按脚点取向，晨光从地图右上以平行光照向单位。
	var moon_direction := (sky_light.global_position - point).normalized()
	return moon_direction.lerp(DAWN_ACTOR_KEY.normalized(), sample.dawn_weight).normalized()


static func actor_key_strength_at(point: Vector2, sample: Dictionary) -> float:
	var light_position: Vector2 = sample.position
	var distance := point.distance_to(light_position) / maxf(1.0, sample.radius)
	var falloff := 1.0 - smoothstep(0.10, 1.0, distance)
	return clampf(sample.energy / 0.48, 0.0, 1.0) * falloff


func actor_ground_layer() -> Node:
	if is_instance_valid(terrain_receiver) and &"forest_lighting" in terrain_receiver:
		return terrain_receiver.get("forest_lighting")
	return null


static func for_actor(actor: CanvasItem) -> WorldLighting:
	for candidate in actor.get_tree().get_nodes_in_group(&"world_lighting_systems"):
		var system := candidate as WorldLighting
		if system != null and is_instance_valid(system.scope) and system.scope.is_ancestor_of(actor) and system.get_canvas() == actor.get_canvas():
			return system
	return null


static func actor_shadow_vector(key_direction: Vector2, dawn_weight: float) -> Vector2:
	# 单位每一单位离地高度沿背光方向投出的地面距离。
	return -key_direction * lerpf(0.49, 0.38, dawn_weight)


func main_light_sample() -> Dictionary:
	if not lighting_enabled or not is_instance_valid(sky_light):
		return {}
	var moon_energy := sky_light.energy if sky_light.enabled else 0.0
	var sun_energy := sun_light.energy if is_instance_valid(sun_light) and sun_light.enabled else 0.0
	var energy := moon_energy + sun_energy
	var dawn_weight := sun_energy / maxf(energy, 0.0001)
	var key_position := sky_light.global_position
	var key_color := sky_light.color
	var key_radius := sky_light.texture.get_width() * sky_light.texture_scale * 0.5
	if is_instance_valid(sun_light):
		key_position = key_position.lerp(sun_light.global_position, dawn_weight)
		key_color = key_color.lerp(sun_light.color, dawn_weight)
		key_radius = lerpf(key_radius, sun_light.texture.get_width() * sun_light.texture_scale * 0.5, dawn_weight)
	return {"position": key_position, "color": key_color, "energy": energy, "radius": key_radius, "dawn_weight": dawn_weight}

func _process(_delta: float) -> void:
	# 只遍历已注册组件；不扫描整棵树、不创建纹理或每帧创建影子节点。
	var active := 0
	for ref in emitters:
		var emitter = ref.get_ref()
		if emitter == null: continue
		emitter.budget_allowed = emitter.is_visible_in_tree() and active < profile.max_local_lights
		if emitter.budget_allowed: active += 1
	queue_redraw()
	contact_layer.queue_redraw()

func _draw() -> void:
	drawn_shadow_count = 0
	if not lighting_enabled or not profile.shadows_enabled or scope == null: return
	var view := get_canvas_transform().affine_inverse()*get_viewport_rect()
	var tint: Color = profile.shadow_color
	tint.a = profile.shadow_opacity * lerpf(1.0,0.65,dawn_blend)
	# 直接提交世界坐标；避免为每个可见物体逐帧建立一份局部点数组。
	draw_set_transform_matrix(global_transform.affine_inverse())
	for ref in casters:
		var caster = ref.get_ref()
		if caster == null or not is_instance_valid(caster.source) or not is_instance_valid(caster.anchor): continue
		if not caster.environment_caster and not profile.entity_shadows_enabled: continue
		var source: Sprite2D = caster.source
		if source.texture == null or caster.strength <= 0.0 or not source.is_visible_in_tree(): continue
		var direction := shadow_direction_at(caster.anchor.global_position)
		if caster.environment_caster:
			_draw_tree_shadow(caster,direction,view,tint)
			continue
		if caster.is_grounded_actor():
			var contacts: Array[Rect2] = caster.ground_contacts()
			if contacts.is_empty() or not _actor_shadow_rect(caster,contacts,direction).intersects(view): continue
			drawn_shadow_count += 1
			continue
		var world_points: PackedVector2Array = caster.projected_points(direction,profile.shadow_length*caster.length_scale)
		var bounds := Rect2(world_points[0],Vector2.ZERO)
		for point in world_points: bounds = bounds.expand(point)
		if not bounds.intersects(view): continue
		var color_with_alpha := tint
		color_with_alpha.a *= caster.strength * source.modulate.a
		var far_color := color_with_alpha
		far_color.a *= 0.65
		_draw_colors = PackedColorArray([far_color,far_color,color_with_alpha,color_with_alpha])
		draw_polygon(world_points,_draw_colors,caster.texture_uvs(),source.texture)
		drawn_shadow_count += 1

func _draw_tree_shadow(caster: WorldShadowCaster, direction: Vector2, view: Rect2, tint: Color) -> void:
	var tree := caster.source
	var foot := caster.anchor.global_position
	var rect := tree.global_transform * tree.get_rect()
	var cast: Vector2 = direction*rect.size.y*profile.shadow_length*caster.length_scale
	if not rect.merge(Rect2(rect.position+cast,rect.size)).intersects(view): return
	# 分段映射同一张轮廓。最下段与树干等宽，覆盖树脚前后；上方再收窄并转向。
	# 各段共享边缘与 UV，树脚不会叠出第二道黑影。
	var rows := [0.0,0.91,0.95,1.0]
	var root_depth := rect.size.y*0.028
	var offsets := [cast,cast*0.09,Vector2.ZERO,Vector2(0,-rect.size.y*0.135)]
	# 给树干边缘的半透明像素留少量余量，避免羽化切断树脚两侧。
	var widths := [caster.directional_projection_width,caster.directional_projection_width,1.08,1.08]
	var uv := caster.texture_uvs()
	tint.a *= caster.strength*tree.modulate.a
	var left := PackedVector2Array()
	var right := PackedVector2Array()
	var colors := PackedColorArray()
	for i in rows.size():
		var center: Vector2 = foot+Vector2(0,root_depth)+offsets[i]
		left.append(center+Vector2((rect.position.x-foot.x)*widths[i],0))
		right.append(center+Vector2((rect.end.x-foot.x)*widths[i],0))
		var row_color := tint
		row_color.a *= lerpf(0.52,1.0,rows[i])
		colors.append(row_color)
	for i in range(rows.size()-1):
		var uvs := PackedVector2Array([uv[0].lerp(uv[3],rows[i]),uv[1].lerp(uv[2],rows[i]),uv[1].lerp(uv[2],rows[i+1]),uv[0].lerp(uv[3],rows[i+1])])
		var points := PackedVector2Array([left[i],right[i],right[i+1],left[i+1]])
		draw_polygon(points,PackedColorArray([colors[i],colors[i],colors[i+1],colors[i+1]]),uvs,tree.texture)
	drawn_shadow_count += 1

func _actor_shadow_rect(caster: Node,contacts: Array[Rect2],direction: Vector2) -> Rect2:
	var bounds := contacts[0]
	for contact in contacts: bounds = bounds.merge(contact)
	var source: Sprite2D = caster.source
	var body_size := source.get_rect().size*Vector2(source.global_transform.x.length(),source.global_transform.y.length())
	var reach: float = body_size.y*0.30*caster.length_scale
	var center := bounds.get_center()+direction*reach*0.42
	var size := Vector2(maxf(body_size.x*1.05,bounds.size.x+reach),maxf(body_size.y*0.40,bounds.size.y+reach*0.85))
	return Rect2(center-size*0.5,size)

func _draw_ground_shadows(layer: Node2D) -> void:
	if not lighting_enabled or not profile.shadows_enabled or not profile.entity_shadows_enabled or scope == null: return
	var view := get_canvas_transform().affine_inverse()*get_viewport_rect()
	layer.draw_set_transform_matrix(layer.global_transform.affine_inverse())
	for ref in casters:
		var caster = ref.get_ref()
		if caster == null or not is_instance_valid(caster.source): continue
		var source: Sprite2D = caster.source
		if source.texture == null or not source.is_visible_in_tree(): continue
		if caster.contact_strength <= 0.0 and not caster.is_grounded_actor(): continue
		var contacts: Array[Rect2] = caster.ground_contacts()
		if contacts.is_empty(): continue
		var tint: Color = profile.shadow_color
		if caster.is_grounded_actor():
			# 让一道短影同时覆盖各脚接触范围，减少独立暗块叠加。
			var direction := shadow_direction_at(caster.anchor.global_position)
			var footprint := _actor_shadow_rect(caster,contacts,direction)
			if not footprint.intersects(view): continue
			tint.a = profile.actor_shadow_opacity*caster.strength*source.modulate.a*lerpf(1.0,0.8,dawn_blend)
			layer.draw_texture_rect(contact_texture,footprint,false,tint)
			continue
		if caster.contact_strength <= 0.0: continue
		tint.a = profile.contact_opacity*caster.strength*caster.contact_strength*source.modulate.a
		for contact in contacts:
			if contact.intersects(view): layer.draw_texture_rect(contact_texture,contact,false,tint)

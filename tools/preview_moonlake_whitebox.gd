extends Node3D

## 在同一机位比较夜色、破晓和北朝上的坐标。
const MapCamera = preload("res://src/levels/moonlake_3d/moonlake_camera.gd")
const TARGET := Vector3(98, 0, 23)
const MINUTES_PER_SECOND := 5.0

@export var water_material: ShaderMaterial
@export var land_material: ShaderMaterial

var minute := 0.0
var playing := false

@onready var camera: Camera3D = $ReviewCamera
@onready var key: DirectionalLight3D = $KeyLight
@onready var atmosphere: Environment = $WorldEnvironment.environment


func _ready() -> void:
	for mesh: MeshInstance3D in $Map.find_children("*", "MeshInstance3D", true, false):
		if mesh.name == &"LakeSurface":
			mesh.material_override = water_material
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		else:
			mesh.material_override = land_material
	set_overview()
	set_campaign_minute(0.0)


func _process(delta: float) -> void:
	if playing:
		set_campaign_minute(minute + delta * MINUTES_PER_SECOND)
		playing = minute < 60.0


func set_campaign_minute(value: float) -> void:
	minute = clampf(value, 0.0, 60.0)
	var progress := minute / 60.0
	var dawn := smoothstep(55.0, 60.0, minute)
	# 黎明保留冷色环境光，右上方暖色主光先照亮高台临湖面。
	atmosphere.ambient_light_color = Color("9ebde5").lerp(Color("aebed4"), dawn)
	atmosphere.ambient_light_energy = lerpf(0.24, 0.42, dawn)
	key.light_color = Color("c6ddff").lerp(Color("ffd2a0"), dawn)
	key.light_energy = lerpf(0.26, 0.84, dawn)
	key.rotation_degrees = Vector3(lerpf(-53.0, -24.0, dawn), lerpf(-47.0, 67.0, progress), 0.0)
	water_material.set_shader_parameter(&"dawn_amount", dawn)


func set_overview() -> void:
	var pitch := deg_to_rad(MapCamera.PITCH_DEGREES)
	var azimuth := deg_to_rad(MapCamera.AZIMUTH_DEGREES)
	var offset := Vector3(sin(azimuth) * cos(pitch), sin(pitch), cos(azimuth) * cos(pitch))
	camera.look_at_from_position(TARGET + offset * 230.0, TARGET)
	camera.size = 125.0


func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	match event.keycode:
		KEY_1:
			playing = false
			set_overview()
			set_campaign_minute(0.0)
		KEY_2:
			playing = false
			set_overview()
			set_campaign_minute(60.0)
		KEY_3:
			var center := Vector3(98, 0, 40)
			camera.look_at_from_position(center + Vector3.UP * 230.0, center, Vector3.FORWARD)
			camera.size = 250.0
		KEY_SPACE:
			playing = not playing
			if playing and minute >= 60.0:
				set_campaign_minute(0.0)

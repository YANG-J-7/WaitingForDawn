extends "res://src/gameplay/art/grounded_biped_visual.gd"

## 两款农民共用站立高度和世界光照，鞋底由各自图集提供。

const HEIGHT := 64.0
static var TEXTURES := {
	&"male": OptionalArt.texture("res://assets/units/farmers/male.png"),
	&"female": OptionalArt.texture("res://assets/units/farmers/female.png"),
}
const POSES = preload("res://assets/units/farmers/feet.gd").POSES


func configure(variant: StringName, world_lighting: WorldLighting) -> void:
	configure_sprite(variant, TEXTURES[variant], POSES[variant], HEIGHT, world_lighting)

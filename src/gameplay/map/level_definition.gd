class_name LevelDefinition
extends Resource
## 只读关卡源配置；占用、单位和编译缓存属于各自运行实例。
@export var level_id: StringName = &"level_001"
@export var revision: int = 1
@export var display_name: String = "月湖山谷"
@export var world_size := Vector2i(7056,2880)
@export var cell_size: int = 36
@export var city_position := Vector2(4176,1908)
@export var assembly: PackedScene
## 制图时关闭对局实体与模拟，其他关卡仍可使用原玩法。
@export var environment_only: bool = false
## 由手牌投放主城后再开始准备；旧灰盒关卡可沿用固定主城。
@export var place_city_at_start: bool = false
## 开放平地上的单位路线可在合法净空内合并脚点并顺角。
@export var smooth_unit_movement: bool = false
## 纯视觉地表摆放，与通行、建造和资源点规则分离。
@export_file("*.json") var surface_layout_path: String
## 从上到下逐行登记，l 为陆地，p 为已复核的山台，b 为沙滩，w 为水面，. 为禁建。
## 空配置沿用原地形建造判定。
@export var construction_rows := PackedStringArray()
## 允许在圈内行走的台面轮廓，使用关卡世界坐标，并通过原有道路出入。
@export var walkable_platform_outline := PackedVector2Array()
## 台面接入原路的踏面格，坐标为列、行。
@export var walkable_platform_entries := PackedVector2Array()
## 第一关按确认图编译的谷底、出口、台面踏面和林缘出生格。
@export_file("*.json") var navigation_patch_path: String
## 在谷道窄处由原画校核的世界脚点，每个指定点只作用于所在通行格。
@export var valley_footpoints := PackedVector2Array()
## 仅调整景观与镜头余量，顺序为左、上、右、下；不扩大可玩网格。
@export var visual_margins := Vector4.ZERO
@export var terrain_tiles: PackedScene
@export var show_resource_forests: bool = true
@export var lighting_profile: Resource = preload("res://src/gameplay/art/world_lighting_profile.gd").new()
## 可选的全图受光遮罩，红色为岩壁、绿色为水域，空缺时从关卡地形格生成。
@export var terrain_light_mask: Texture2D
@export var source_size := Vector2(1672,941)
@export var source_world_size := Vector2(4608,2592)
@export var source_world_origin := Vector2(2448,288)

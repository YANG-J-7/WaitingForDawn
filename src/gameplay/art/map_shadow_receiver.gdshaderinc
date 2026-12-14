#include "res://src/gameplay/art/map_water_coverage.gdshaderinc"
uniform vec4 visual_rect;
uniform bool has_water = false;
uniform sampler2D water_control : filter_linear, repeat_disable;
uniform vec2 world_size;
uniform bool extend_boundary = false;
uniform sampler2D coast_field : filter_linear, repeat_disable;
uniform vec4 field_rect;
uniform float north_coast_x;
uniform bool has_mountain = false;
uniform sampler2D mountain_art : source_color, filter_linear, repeat_disable;
uniform vec4 mountain_rect;
uniform sampler2D actor_surfaces : filter_nearest, repeat_disable;
uniform vec2 actor_surface_size;

bool receiver_in_view(vec2 point) {
	vec2 scene_uv = (point - visual_rect.xy) / visual_rect.zw;
	return all(greaterThanEqual(scene_uv, vec2(0.0))) && all(lessThanEqual(scene_uv, vec2(1.0)));
}

float dry_receiver_at(vec2 point) {
	float land = 1.0;
	if (has_water) {
		float coverage;
		if (extend_boundary && (point.y < 0.0 || point.x > world_size.x)) {
			vec4 field = texture(coast_field, (point - field_rect.xy) / field_rect.zw);
			coverage = extended_water_coverage(field, point, world_size, north_coast_x);
		} else {
			coverage = texture(water_control, point / world_size).r;
		}
		land = 1.0 - coverage;
	}
	return land;
}

float rock_receiver_at(vec2 point, float land, bool unit_projection) {
	if (has_mountain) {
		vec2 uv = (point - mountain_rect.xy) / mountain_rect.zw;
		if (all(greaterThanEqual(uv, vec2(0.0))) && all(lessThanEqual(uv, vec2(1.0)))) {
			vec4 rock_art = texture(mountain_art, uv);
			// 草坡与平台完整接影，蓝岩的墙面减弱投影，沿原画像素软过渡。
			float rock = (rock_art.b - rock_art.g) / max(rock_art.b, 0.08);
			float terrain = unit_projection ? 1.0 - smoothstep(0.14, 0.30, rock)
				: 1.0 - 0.85 * smoothstep(0.05, 0.30, rock);
			return mix(land, unit_projection ? land * terrain : terrain, rock_art.a);
		}
	}
	return land;
}

float receiver_at(vec2 point) {
	return receiver_in_view(point) ? rock_receiver_at(point, dry_receiver_at(point), false) : 0.0;
}

bool on_surface_grid(vec2 point) {
	return all(greaterThanEqual(point, vec2(0.0))) && all(lessThan(point, actor_surface_size));
}

float actor_receiver_at(vec2 point, vec2 anchor) {
	if (!receiver_in_view(point)) {
		return 0.0;
	}
	float land = dry_receiver_at(point);
	if (land <= 0.0) {
		return 0.0;
	}
	if (on_surface_grid(point) && on_surface_grid(anchor)) {
		vec4 ground = round(texture(actor_surfaces, point / actor_surface_size) * 255.0);
		vec4 origin = round(texture(actor_surfaces, anchor / actor_surface_size) * 255.0);
		if (ground.a > 0.0 && origin.a > 0.0) {
			// 同一段踏面连续接影，相邻的独立石梯各自收影。
			return ground.a == origin.a ? land : 0.0;
		}
		if (ground.z < origin.y || origin.z < ground.y) {
			return 0.0;
		}
		if (ground.a > 0.0) {
			return land;
		}
	}
	return rock_receiver_at(point, land, true);
}


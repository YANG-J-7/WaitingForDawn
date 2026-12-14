shader_type canvas_item;
render_mode unshaded;
#include "res://src/gameplay/art/map_shadow_receiver.gdshaderinc"

uniform sampler2D wolf_atlas : filter_linear, repeat_disable;
uniform vec4 frame_rect;
uniform vec2 frame_origin;
uniform float pixel_scale = 0.82;
uniform vec2 ground_plane;
uniform vec2 paws[2];
uniform vec2 cast_offset;
uniform float strength;
uniform float body_opacity;
varying vec2 shadow_point;
varying vec2 world_point;

void vertex() {
	shadow_point = VERTEX;
	world_point = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

float soft_ellipse(vec2 point, vec2 radius) {
	return 1.0 - smoothstep(0.24, 1.0, length(point / radius));
}

float pose_shadow(vec2 point) {
	// 狼身沿自己的地面轴保留头尾长度，光源只改变离地部分的投射偏移。
	float slope = ground_plane.x;
	vec2 ray = cast_offset * vec2(1.26, 0.43);
	float depth = max(0.25, 0.25 + ray.y - slope * ray.x);
	float height = (point.y - slope * point.x - ground_plane.y) / depth;
	if (height < -1.5) {
		return 0.0;
	}
	float lateral = point.x - ray.x * height;
	vec2 texel = frame_origin + vec2(lateral, slope * lateral + ground_plane.y - height) / pixel_scale;
	if (any(lessThan(texel, vec2(1.5))) || any(greaterThanEqual(texel, frame_rect.zw - vec2(1.5)))) {
		return 0.0;
	}
	vec2 atlas_size = vec2(textureSize(wolf_atlas, 0));
	vec2 uv = (frame_rect.xy + texel) / atlas_size;
	float softness = mix(1.7, 4.6, clamp(height / 58.0, 0.0, 1.0)) + (1.0 - body_opacity) * 3.2;
	vec2 blur_x = vec2(softness / atlas_size.x, 0.0);
	vec2 blur_y = vec2(0.0, softness / atlas_size.y);
	float silhouette = texture(wolf_atlas, uv).a * 0.40
		+ (texture(wolf_atlas, uv + blur_x).a + texture(wolf_atlas, uv - blur_x).a
		+ texture(wolf_atlas, uv + blur_y).a + texture(wolf_atlas, uv - blur_y).a) * 0.15;
	return silhouette * mix(1.0, 0.55, smoothstep(0.0, 54.0, height));
}

void fragment() {
	float cast = pose_shadow(shadow_point) * (0.30 + 0.41 * strength) * body_opacity;
	float touch = max(
		soft_ellipse(shadow_point - paws[0], vec2(6.3, 4.3)),
		soft_ellipse(shadow_point - paws[1], vec2(6.3, 4.3))
	) * (0.23 + 0.40 * strength);
	// 轮廓与落爪取同一层的最深值。
	float shade = max(cast, touch);
	if (shade > 0.0) {
		shade *= actor_receiver_at(world_point, world_point - shadow_point);
	}
	COLOR = vec4(0.025, 0.038, 0.056, shade);
}

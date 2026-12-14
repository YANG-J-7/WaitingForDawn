shader_type canvas_item;

uniform sampler2D arrival_mask : filter_linear, repeat_disable;
uniform float dawn_progress = 0.0;
uniform vec4 arrival_uv_rect = vec4(0.0, 0.0, 1.0, 1.0);
uniform bool foreground_cutout = false;
uniform sampler2D mountain_source : filter_linear_mipmap, repeat_disable;
varying vec4 sprite_tint;

void vertex() {
	sprite_tint = COLOR;
}

void fragment() {
	vec2 source_uv = arrival_uv_rect.xy + UV * arrival_uv_rect.zw;
	if (foreground_cutout) {
		// 贴图只提供切口位置；颜色沿用底图的采样，拼接处使用相同的纹素与缩放。
		COLOR = sprite_tint * vec4(texture(mountain_source, source_uv).rgb, texture(TEXTURE, UV).a);
	}
	// 红通道控制见光先后，绿通道压低崖壁背光面的响应。
	if (dawn_progress > 0.0) {
		vec2 arrival = texture(arrival_mask, source_uv).rg;
		float light = smoothstep(arrival.r, arrival.r + 0.17, dawn_progress) * arrival.g;
		light *= mix(1.0, 0.63, smoothstep(0.68, 1.0, dawn_progress));
		COLOR.rgb += light * (COLOR.rgb * vec3(0.47, 0.24, 0.03) + vec3(0.11, 0.048, 0.0));
	}
}

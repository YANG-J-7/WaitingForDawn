shader_type canvas_item;

uniform bool key_enabled = false;
uniform vec2 key_direction;
uniform vec4 key_color : source_color;
uniform float key_strength;
uniform float dawn;

void fragment() {
	if (key_enabled) {
		vec2 cell = fract(UV * vec2(6.0, 8.0));
		vec2 facing = vec2(clamp((cell.x - 0.5) * 3.6, -1.0, 1.0), -0.48 + 0.55 * (cell.y - 0.5));
		float direct = clamp(0.31 + dot(facing, key_direction) * 0.62, 0.0, 1.0) * key_strength;
		vec3 ambient = mix(vec3(0.76, 0.81, 0.91), vec3(0.87, 0.83, 0.80), dawn);
		float ember = smoothstep(0.16, 0.4, COLOR.r - max(COLOR.g, COLOR.b));
		COLOR.rgb *= mix(ambient + key_color.rgb * direct * 0.72, vec3(1.0), ember * 0.72);
	}
}

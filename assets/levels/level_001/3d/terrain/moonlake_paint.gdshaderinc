// 道路、遮蔽、湖底共用 Blender 的世界坐标烘焙范围。
vec2 field_uv(vec2 p) {
	return (p - vec2(0.0, -80.0)) / vec2(196.0, 240.0);
}

float hash_cell(vec2 cell) {
	vec3 p = fract(cell.xyx * vec3(0.1031, 0.1137, 0.1379));
	p += dot(p, p.yzx + 19.19);
	return fract((p.x + p.y) * p.z);
}

float soft_noise(vec2 p) {
	vec2 cell = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash_cell(cell), hash_cell(cell + vec2(1, 0)), f.x),
		mix(hash_cell(cell + vec2(0, 1)), hash_cell(cell + vec2(1)), f.x), f.y);
}

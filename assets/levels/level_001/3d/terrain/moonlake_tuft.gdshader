shader_type spatial;
render_mode cull_disabled;

void vertex() {
	// 只动茎尖，同一簇花叶随根部位置同相摆动。
	vec2 root = MODEL_MATRIX[3].xz;
	float gust = sin(dot(root,vec2(.83,.47))+TIME*1.7);
	VERTEX.x += max(VERTEX.y,0.0)*(.15*gust+.041*sin(root.y+TIME*3.1));
}

void fragment() {
	NORMAL = normalize((VIEW_MATRIX * vec4(0.,1.,0.,0.)).xyz);
	ALBEDO = COLOR.rgb;
	ROUGHNESS = .98;
	SPECULAR = .03;
}

shader_type spatial;
render_mode cull_disabled, unshaded;
#include "moonlake_paint.gdshaderinc"

uniform sampler2D shoreline_distance : filter_linear, repeat_disable;
uniform vec4 shoreline_region;
uniform sampler2D road_mask : filter_linear, repeat_disable;
uniform float dawn_amount : hint_range(0.0, 1.0) = 0.0;
varying vec2 world_xz;

void vertex() {
	world_xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

void fragment() {
	vec2 p = world_xz;
	float shore = texture(shoreline_distance,(p-shoreline_region.xy)/shoreline_region.zw).r*12.;
	float bed = texture(road_mask,field_uv(p)).b;
	float t = TIME;
	vec2 uv = vec2(p.x-p.y,p.x+p.y)*.707;
	float swell = soft_noise(uv*.21+vec2(t*.11,-t*.16));
	float cloud = soft_noise(uv*.08+swell*.39);
	float wave = soft_noise(uv*vec2(.34,1.76)+vec2(swell,t*.45+cloud*2.));
	float glint = soft_noise(uv*vec2(.82,3.7)+vec2(-t*.21,wave*1.45+t*.78));
	float flash = smoothstep(.716,.868,wave*.58+glint*.42);
	float shallow = 1.0-smoothstep(0.,10.4,shore+swell-.5);
	float clear = (1.-smoothstep(.18,1.,bed))*(1.-smoothstep(.15,3.6,shore));
	vec3 deep = mix(vec3(.032,.113,.236),vec3(.071,.233,.338),cloud);
	vec3 color = mix(deep,vec3(.075,.418,.505),shallow);
	color = mix(color,vec3(.46,.62,.56)*(.8+glint*.23),clear*.77);
	color += vec3(.04,.066,.079)*(wave-.42) + vec3(.048,.12,.157)*flash;
	// 浪花在岸距场内分段推进，避免整条岸线同时明灭。
	float pulse = sin(t*1.77+cloud*11.);
	float x = shore + (swell-.5)*.62 + (glint-.5)*.23;
	float edge = 1.-smoothstep(.035,.265,abs(x-.35+.12*pulse));
	float lace = 1.-smoothstep(.026,.183,abs(x-1.31+.33*pulse));
	float foam = edge*(.22+.45*glint) + lace*smoothstep(.36,.74,wave)*.54;
	color = mix(color,vec3(.74,.91,.90),foam);
	// 反光沿屏幕横向断开，位置跟随世界坐标，拖图时不会粘住镜头。
	float pool = 1.-smoothstep(0.,32.,abs(uv.x-118.+8.*(cloud-.5)));
	float ray = pool * smoothstep(0.,5.,shore) * (.084+.19*wave+.63*flash);
	color += mix(vec3(.11,.21,.29),vec3(.91,.52,.155),dawn_amount)*ray;
	color += dawn_amount*vec3(.095,.056,.034)*(.64+cloud);
	ALBEDO = color;
}

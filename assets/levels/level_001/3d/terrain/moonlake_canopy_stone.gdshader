shader_type spatial;
#include "moonlake_paint.gdshaderinc"
#include "moonlake_meadow.gdshaderinc"

uniform vec3 tint : source_color;
uniform float grass_top = -10.0;
uniform sampler2D road_mask : filter_linear, repeat_disable;
uniform bool foliage = false;
uniform bool slab = false;
varying vec3 point;
varying vec3 up_normal;

void vertex() {
	point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	up_normal = MODEL_NORMAL_MATRIX * NORMAL;
	if (foliage) {
		float bend = sin(TIME * 1.64 + point.x * 0.94 + point.z * 0.53) * 0.026;
		bend += sin(TIME * 2.61 + point.z * 1.3) * 0.012;
		bend *= smoothstep(grass_top,grass_top+.85,point.y);
		VERTEX += inverse(mat3(MODEL_MATRIX)) * vec3(bend,0.0,bend*0.34);
	}
}

void fragment() {
	float up = normalize(up_normal).y;
	vec2 p = point.xz + point.y * vec2(0.52,0.67);
	float patch = soft_noise(p*1.48);
	float cut = soft_noise(p*vec2(3.35,5.4));
	vec3 paint = tint;
	if (foliage) {
		float light = smoothstep(-.25,.92,up + (patch-.5)*.61);
		paint *= mix(vec3(.5,.58,.79), vec3(1.11,1.12,1.03),light);
		paint *= mix(.72,1.,smoothstep(.25,2.6,point.y));
		paint += vec3(.081,.082,.034)*smoothstep(.58,.74,patch*.68+cut*.32)*light;
		if (grass_top > -10.0) {
			// 焊入树丛的低坡与主地表共用世界坐标和草叶，树冠保留原色。
			float canopy = smoothstep(grass_top,grass_top+.85,point.y);
			float pixel = max(length(dFdx(point.xz)),length(dFdy(point.xz)));
			float shade = texture(road_mask,field_uv(point.xz)).g;
			vec3 turf = meadow_color(point.xz,pixel,shade,point.y);
			turf *= 1.0-shade*vec3(.39,.32,.25);
			paint = mix(turf,paint,canopy);
			NORMAL = normalize(mix(NORMAL,VIEW_MATRIX[1].xyz,(1.0-canopy)*smoothstep(.85,.985,up)*.78));
		}
	} else {
		paint *= (.63+.31*max(0.0,up)+.16*patch+.085*cut);
		float moss = smoothstep(.62,.8,patch*.7+cut*.3)*max(0.0,up);
		paint = mix(paint,vec3(.32,.432,.244),moss*(slab?.28:.82));
	}
	ALBEDO = paint;
	SPECULAR = 0.08;
	ROUGHNESS = .96;
}

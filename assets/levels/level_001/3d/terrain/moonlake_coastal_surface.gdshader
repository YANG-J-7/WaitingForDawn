shader_type spatial;
#include "moonlake_paint.gdshaderinc"

uniform sampler2D shoreline_distance : filter_linear, repeat_disable;
uniform vec4 shoreline_region;
uniform sampler2D road_mask : filter_linear, repeat_disable;
uniform bool show_roads = false;
uniform vec4 pines[3];
uniform float dawn_amount = 0.0;

varying vec3 world_point;
varying vec3 world_normal;

void vertex() {
	world_point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
}

// 土路和沙地保留原来的碎粒笔触。
vec2 strokes(vec2 p) {
	vec2 q = vec2(p.x - p.y, p.x + p.y) * vec2(1.25, 2.3);
	q.x += floor(q.y) * 0.47;
	float seed = hash_cell(floor(q));
	vec2 f = fract(q) - 0.5;
	f.y += f.x * (seed - 0.5) * 0.8;
	float mark = 1.0 - smoothstep(0.24, 0.43, abs(f.x) + abs(f.y) * 1.72);
	return vec2(mark * smoothstep(0.62, 0.91, seed), mark * (1.0 - smoothstep(0.06, 0.22, seed)));
}

#include "moonlake_meadow.gdshaderinc"

float strata(vec2 p) {
	vec2 q = p * vec2(0.28, 0.41);
	q.y += 0.33 * soft_noise(q * 1.3) + 0.07 * soft_noise(q * 4.0);
	q.x += floor(q.y) * 0.43 + q.y * 0.17 + 0.09 * soft_noise(q * 3.0);
	vec2 d = min(fract(q), 1.0-fract(q));
	float split = min(d.x * 1.35, d.y);
	float seam = 1.0-smoothstep(0.0,0.047,split);
	float bevel = (1.0-smoothstep(0.04,0.105,split)) * smoothstep(0.0,0.042,split);
	return 0.83 + hash_cell(floor(q))*0.29 - seam*0.31 + bevel*0.11;
}

void fragment() {
	vec2 p = world_point.xz;
	float height = world_point.y;
	float shore = texture(shoreline_distance, (p-shoreline_region.xy)/shoreline_region.zw).g * 12.0;
	vec3 field = show_roads ? texture(road_mask, field_uv(p)).rgb : vec3(0.0);
	// 减面后少数缓坡顶点继承了陡面的法线。只在平缓面上修正明显偏离的方向。
	vec3 dx = dFdx(world_point);
	vec3 dy = dFdy(world_point);
	vec3 area = cross(dx,dy);
	vec3 face = area*inversesqrt(max(dot(area,area),1e-14));
	face *= sign(face.y);
	vec3 imported = normalize(world_normal);
	float repair = smoothstep(.89,.97,face.y)*(1.0-smoothstep(.83,.978,dot(face,imported)));
	vec3 ground = normalize(mix(imported,face,repair));
	vec3 n = abs(ground);
	float meadow = soft_noise(p*0.095);
	float moss = soft_noise(p*0.52 + 1.9*meadow);
	float dab = soft_noise(vec2(p.x-p.y,p.x+p.y)*vec2(1.04,2.5));
	float grain = soft_noise(p*5.4);
	float detail = 1.0-smoothstep(0.07,0.28,length(fwidth(p)));
	vec2 fleck = strokes(p) * detail;
	float pixel = max(length(dx.xz),length(dy.xz));
	vec3 grass = meadow_color(p,pixel,field.g,height);
	float slope = 1.0-n.y+(moss-0.5)*0.19+(dab-0.5)*0.09;
	float stone = smoothstep(0.24,0.49,slope);
	vec3 land = grass;
	if (stone > 0.0) {
		float layer = mix(strata(world_point.xy),strata(world_point.zy),n.x/(n.x+n.z+0.001));
		vec3 rock = mix(vec3(0.344,0.394,0.46),vec3(0.585,0.589,0.628),n.y*0.60+moss*0.43);
		rock *= layer + (grain-0.5)*0.09;
		rock = mix(rock,grass*0.78,smoothstep(0.38,0.66,n.y*0.46+moss*0.43+dab*0.14));
		land = mix(land,rock,stone);
	}
	float path = smoothstep(0.15,0.88,field.r+(moss-.5)*.56+(dab-.5)*.52)*smoothstep(.0,.15,field.r);
	vec3 dirt = mix(vec3(0.415,0.328,0.24),vec3(0.69,0.557,0.376),0.42*moss+0.31*dab+0.27*grain);
	dirt *= 0.85+0.15*path + fleck.x*0.29 - fleck.y*0.28;
	land = mix(land,dirt,path*(1.0-stone));
	// 水距场在内陆小洞也会归零，用高程排除高处的假沙斑。
	float beach = (1.0-smoothstep(1.8,4.9,shore+(moss-.5)*1.6+(dab-.5)*.62)) *
		(1.0-smoothstep(-0.34,0.17,height))*(1.0-stone);
	float wet = 1.0-smoothstep(0.38,1.55,shore+0.36*(moss-.5));
	vec3 sand = mix(vec3(.82,.71,.51),vec3(.495,.473,.393),wet);
	sand *= .88+grain*.13+dab*.105+fleck.x*.16-fleck.y*.26;
	land = mix(land,sand,beach);
	land *= 1.0-field.g*vec3(.39,.32,.25);
	land *= mix(vec3(1.0),vec3(1.13,1.02,.9),dawn_amount*smoothstep(0.,12.,height));
	// 独立树之外，按实测冠幅处理焊进基模的杉树。
	float pine = 0.0;
	for (int i = 0; i < 3; i++) {
		float r = distance(p,pines[i].xy);
		pine = max(pine,(1.0-smoothstep(pines[i].z-.66,pines[i].z,r)) *
			smoothstep(pines[i].w,pines[i].w+1.13,height));
	}
	vec3 needles = mix(vec3(.075,.215,.176),vec3(.245,.455,.262),
		smoothstep(-.28,.96,normalize(world_normal).y+.46*(moss-.5)));
	land = mix(land,needles*(.89+.22*dab),pine);
	// 只柔化开阔草地的受光法线。真实坡折、岩面、道路及树影仍按原地形显示。
	float flat_grass = smoothstep(.85,.985,ground.y) *
		(1.0-stone)*(1.0-path)*(1.0-beach)*(1.0-pine);
	vec3 lighting_normal = mix(NORMAL,mat3(VIEW_MATRIX)*ground,repair*(1.0-pine));
	NORMAL = normalize(mix(lighting_normal,VIEW_MATRIX[1].xyz,flat_grass*.78));
	ALBEDO = land;
	ROUGHNESS = 0.94 - wet*beach*0.36;
	SPECULAR = 0.09;
}

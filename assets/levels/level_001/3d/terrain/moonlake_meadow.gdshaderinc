// 梯度插值让明暗跨过采样格线，避免大块草色沿格边拉直。
float grass_gradient(vec2 cell, vec2 point) {
	float angle = hash_cell(cell)*6.2831853;
	return dot(vec2(cos(angle),sin(angle)),point);
}

float grass_noise(vec2 p) {
	vec2 c = floor(p);
	vec2 f = fract(p);
	vec2 s = f*f*f*(f*(f*6.0-15.0)+10.0);
	vec2 x = vec2(1.0,0.0);
	vec2 y = vec2(0.0,1.0);
	return .5+mix(mix(grass_gradient(c,f),grass_gradient(c+x,f-x),s.x),
		mix(grass_gradient(c+y,f-y),grass_gradient(c+1.0,f-1.0),s.x),s.y);
}

// 尖叶在根部较宽，按当前像素覆盖范围柔化叶尖。
float blade(vec2 p, float lean, float aa) {
	float t = clamp(p.y, 0.0, 1.0);
	float edge = abs(p.x - lean*t*(.65+.35*t)) - .145*(1.0-t);
	return 1.0 - smoothstep(-aa, aa, max(edge, max(-p.y, p.y-1.0)));
}

// 从世界坐标生成疏密不同的小丛，固定在地表，缩远时先撤去单叶。
vec3 meadow_tuft(vec2 p, float pixel, float density) {
	vec2 cell = floor(p);
	float seed = hash_cell(cell + 17.2);
	vec2 offset = vec2(hash_cell(cell + 2.3), hash_cell(cell - 8.1)) - .5;
	vec2 q = fract(p) - .5 - offset*vec2(.55,.56);
	float size = mix(.15,.292,seed);
	q = (q + vec2(0.0,.128))/size;
	q.x *= offset.x > 0.0 ? 1.0 : -1.0;
	float aa = min(.42, .52*pixel/size);
	float a = blade(q, .12 + offset.y*.48, aa);
	float b = blade(q*vec2(1.0,1.34)+vec2(.14,0.0), -.48, aa);
	float c = blade(q*vec2(1.0,1.62)-vec2(.13,0.0), .51, aa);
	float tip = max(a,max(b,c));
	float root = 1.0-smoothstep(.02,.50,length(q*vec2(.77,2.1)));
	vec3 paint = mix(vec3(-.038,-.05,-.013),vec3(.222,.18,.052),smoothstep(.02,.54,q.y));
	return (tip*paint-root*vec3(.05,.059,.018))*smoothstep(.42,.68,density*.64+seed*.36);
}

vec3 meadow_color(vec2 p, float pixel, float shade, float height) {
	// 不同方向的宽色带与细碎色块叠加，避免出现沿格网排列的明暗交叉纹。
	vec2 uv = mat2(vec2(.8,.6),vec2(-.6,.8))*p;
	vec2 drift = vec2(soft_noise(uv*.059),soft_noise(uv*.075+23.5))-.5;
	float field = grass_noise(uv*vec2(.029,.042)+drift*.29);
	float cluster = grass_noise((p+drift*3.8)*.155);
	float leaf = grass_noise(uv*vec2(.52,.94)+drift*2.2);
	float close = 1.0-smoothstep(.060,.196,pixel);
	float growth = field*.59 + cluster*.26 + mix(.5,leaf,.46+.54*close)*.15;
	float light = smoothstep(.10,.9,growth);
	vec3 turf = mix(vec3(.252,.451,.298),vec3(.402,.551,.254),light);
	// 向阳草坡偏暖，林脚与洼地保留冷绿过渡。
	turf += vec3(.012,.006,-.006)*smoothstep(.3,5.5,height);
	turf = mix(turf,vec3(.18,.362,.246),smoothstep(.08,.68,shade)*.65);
	float brush = soft_noise(vec2(p.x-p.y,p.x+p.y)*vec2(1.36,1.79) + leaf*1.5);
	float edge = (leaf-.5)*.26+(brush-.5)*.19;
	turf += vec3(.038,.026,.001)*smoothstep(.65,.80,cluster+edge);
	turf -= vec3(.022,.019,.003)*(1.0-smoothstep(.22,.35,cluster+edge));
	turf += (.46+.54*close)*(vec3(.029,.028,.012)*(leaf-.5) + vec3(.028,.024,.008)*(brush-.5));
	turf += vec3(.054,.045,.009)*smoothstep(.68,.86,brush*.67+leaf*.33)*close;
	if (close > .0) {
		// 与相机水平方向近似对齐，根部朝向前景。
		vec2 local = vec2(p.x-p.y,-p.x-p.y)*.7071;
		turf += close*meadow_tuft(local*.81, pixel*.81, leaf*.55+cluster*.45);
	}
	return turf;
}

shader_type canvas_item;
render_mode unshaded;

// The full-resolution mask follows navigation cells. Coarser mip levels
// measure how enclosed the water is, even around moving bridge boundaries.
uniform sampler2D grain : repeat_enable, filter_linear;
uniform sampler2D terrain_mask : repeat_disable, filter_linear;
uniform int climate;
uniform float cell_size;
uniform float field_time;
uniform vec4 waves[4];
uniform int wave_count;
uniform vec4 meadow : source_color;
uniform vec4 earth : source_color;
uniform vec4 ocean : source_color;
uniform vec4 shelf : source_color;

float noise_at(vec2 p) {
	return texture(grain, p).r - 0.5;
}

// Broad folded strata, broken into smaller outcrops at the exposed edges.
float rock_height(vec2 p) {
	float fold = noise_at(p / vec2(2500.0, 3340.0));
	float crack = noise_at(p / vec2(685.0, 870.0));
	return 0.47 - abs(fold + 0.27 * crack) - 0.32 * abs(crack) + noise_at(p / 168.0) * 0.048;
}

vec3 district(vec2 p, vec2 cells, float road, float grit, float speck, float cleared, vec3 base) {
	vec2 block = abs(mod(cells + 5.0, 10.0) - 5.0);
	vec2 upper = cells.y > 0.0 ? -cells : cells;
	vec2 lot = mod(upper,10.0);
	cells = abs(cells);
	float lane = min(block.x, block.y);
	float along = max(block.x, block.y);
	if (max(cells.x, cells.y) < 21.0 && road < 0.04) {
		vec2 slab = abs(fract(p / 18.0) - 0.5);
		float join = smoothstep(0.44, 0.5, max(slab.x,slab.y));
		base = mix(base, vec3(0.61,0.60,0.56),0.68) + grit * 0.10 - join * 0.065;
		// A tree court and marked parking bays on opposite corners of each block.
		bool mine = cells.y < 10.0 && (floor(upper.x / 10.0) == -1.0 || floor(upper.x / 10.0) == 1.0);
		if (cells.x < 20.0 && cells.y < 20.0 && !mine) {
			vec2 court = abs(lot - vec2(2.5,6.5));
			float lawn = max(court.x, court.y * 0.67) + 0.22 * length(court);
			float kerb = 1.0 - smoothstep(0.04,0.085,abs(lawn - 1.24));
			vec3 turf = mix(vec3(0.32,0.435,0.21), earth.rgb, cleared);
			base = mix(turf + grit * 0.21,base,smoothstep(1.14,1.24,lawn)) + kerb * 0.18;
			vec2 bay = lot - vec2(7.45,3.5);
			if (abs(bay.x) < 1.0 && abs(bay.y) < 1.92) {
				float marks = step(0.91,fract(1.35 * bay.y)) * step(-0.66,bay.x);
				base = vec3(0.36,0.365,0.36) + grit * 0.13 + marks * 0.37;
			}
		}
	}
	if (road > 0.24) {
		base = vec3(0.245,0.265,0.28) + grit * 0.065 + speck * 0.064;
		float curb = smoothstep(0.82,0.93,lane);
		base += curb * 0.36 - 0.10 * smoothstep(0.71,0.8,lane);
		if (along > 1.58 || max(cells.x, cells.y) > 21.0) {
			float paint = (1.0 - smoothstep(0.025,0.05,lane)) * step(0.36,fract(along * 1.25));
			base += vec3(0.66,0.51,0.20) * paint;
			base += 0.45 * (1.0 - smoothstep(0.01,0.034,abs(lane - 0.71)));
		} else if (along > 1.08 && along < 1.48 && lane < 0.72) {
			base += step(0.47,fract(lane * 6.0)) * 0.52;
		}
	}
	return base;
}

vec3 landscape(vec2 p, vec2 uv, vec2 texel, vec3 base, float broad, float tuft, float grit) {
	vec4 detail = texture(terrain_mask, uv);
	float soft = smoothstep(0.17,0.82,detail.g + tuft * 0.21);
	if (climate == 3 && soft > 0.0) {
		float ripple = noise_at(p / vec2(228.0,91.0) + vec2(field_time * 0.015,0.0));
		float reed = noise_at(p / vec2(19.0,82.0));
		float mire = smoothstep(-0.08,0.10,broad + tuft * 0.77);
		vec3 mud = mix(vec3(0.19,0.26,0.18),vec3(0.44,0.44,0.21),mire);
		mud += (1.0 - mire) * vec3(0.29,0.56,0.54) * (0.18 + ripple * 0.56);
		float pool = smoothstep(0.17,0.23,-broad - tuft * 0.72 + grit * 0.07);
		float glint = noise_at(p / vec2(138.0,22.0) + vec2(0.01,0.05)*field_time);
		mud = mix(mud, vec3(0.25,0.37,0.36) + ripple*0.28 + smoothstep(0.18,0.39,glint)*0.31,pool);
		mud += smoothstep(0.19,0.37,reed + grit * 0.38) * vec3(0.29,0.35,0.08) * (1.0 - smoothstep(0.04,0.25,detail.r));
		base = mix(base, mud + grit * 0.14,soft);
	} else if (climate == 4) {
		float wind = p.y + 0.32 * p.x + broad * 55.0 + tuft * 4.0;
		float dune = fract(wind / 105.0);
		float crest = smoothstep(0.03,0.78,dune) - smoothstep(0.78,0.82,dune);
		float lee = smoothstep(0.76,0.83,dune) * (1.0 - smoothstep(0.83,1.0,dune));
		float comb = sin(wind * 0.63 + grit + 1.2 * sin(p.x*0.035));
		float ripples = (comb + 0.42 * comb * comb) * smoothstep(-0.3,0.28,tuft + broad) * 0.072;
		vec3 sand = vec3(0.84,0.58,0.31) + vec3(0.19,0.24,0.20) * crest - lee * 0.17;
		base = mix(base, sand + ripples + grit * 0.10,soft);
	} else if (climate == 5) {
		float drift = noise_at((p + broad * 38.0) / vec2(760.0,138.0));
		base = mix(base, vec3(0.89,0.95,1.0) + drift * 0.24 + grit * 0.09,soft);
		if (detail.b > 0.01) {
			float split = abs(noise_at(p / 820.0) + tuft * 0.17 + grit * 0.022);
			float seam = 1.0 - smoothstep(0.0,0.016,split);
			vec3 ice = mix(vec3(0.31,0.61,0.75),vec3(0.70,0.91,0.98),0.51 + drift + broad);
			ice += seam * 0.37 + grit * 0.06 + smoothstep(0.21,0.32,tuft) * 0.12;
			base = mix(base,ice,smoothstep(0.18,0.82,detail.b));
		}
	}
	if (climate == 2 || climate == 6) {
		float top = smoothstep(0.25,0.65,detail.r);
		vec2 cast = texel * vec2(0.55, 0.82);
		float near_shadow = texture(terrain_mask,uv - cast * 0.52).r;
		float far_shadow = texture(terrain_mask,uv - cast * 1.44).r;
		float south = smoothstep(0.25,0.65,texture(terrain_mask,uv + vec2(0.0,texel.y * 0.35)).r);
		vec3 mesa = mix(meadow.rgb,vec3(0.89,0.75,0.38),0.42) * (1.02 + tuft * 0.36 + broad * 0.48);
		base = mix(base,mesa + grit * 0.14,top);
		base *= 1.0 - max(0.0,near_shadow * 0.67 + far_shadow * 0.33 - top) * (0.55 + grit * 0.22);
		base += max(0.0,south - top) * 0.26;
		if (detail.a > 0.01) {
			float magma = noise_at(p / 480.0 + vec2(0.013,-0.009) * field_time);
			float cracks = abs(magma + tuft * 0.32 + grit * 0.12);
			float heat = 1.0 - smoothstep(0.02,0.19,cracks);
			vec3 lava = mix(vec3(0.29,0.065,0.039),vec3(1.0,0.29,0.025),heat);
			lava += vec3(0.24,0.51,0.19) * (1.0 - smoothstep(0.0,0.043,cracks));
			base += vec3(0.58,0.095,0.0) * detail.a;
			base = mix(base,lava,smoothstep(0.18,0.70,detail.a));
		}
	}
	return base;
}

void fragment() {
	vec2 p = floor(UV / TEXTURE_PIXEL_SIZE * cell_size);
	float broad = noise_at(p / 920.0);
	float tuft = noise_at(p / 160.0);
	float grit = noise_at(p / 34.0);
	float speck = noise_at(p / 11.0);
	vec2 wobble = vec2(tuft, noise_at(p.yx / 182.0)) * 0.34 + grit * 0.12;
	vec2 uv = UV + wobble * TEXTURE_PIXEL_SIZE;
	vec4 mask = texture(TEXTURE, uv);
	vec3 ground = vec3(0.0);
	if (mask.b < 1.0) {
		float relief = broad * 0.64 + tuft * 0.24 + grit * 0.10;
		float soil = smoothstep(0.02, 0.92, mask.r + relief * 1.28 + speck * 0.07);
		float slope = tuft - noise_at((p - vec2(1.0, 1.7)) / 160.0);
		float flecks = smoothstep(0.23, 0.36, grit + speck * 0.37);
		ground = mix(meadow.rgb, earth.rgb, soil) * (0.97 + relief * 0.81 + slope * 0.22);
		ground += speck * 0.024 + flecks * vec3(0.038, 0.036, 0.022);
		if (climate > 1) {
			ground = landscape(p, uv, TEXTURE_PIXEL_SIZE, ground, broad, tuft, grit);
		}
		float road = texture(TEXTURE, UV).g + grit * 0.08;
		if (climate == 1) {
			float cleared = smoothstep(0.04,0.25,texture(terrain_mask, UV).r);
			ground = district(p, (UV - 0.5) * 84.0, road, grit, speck, cleared, ground);
		} else if (road > 0.04) {
			vec2 joint = abs(fract(p / 48.0) - 0.5);
			float seam = smoothstep(0.465, 0.50, max(joint.x, joint.y));
			vec3 pavement = mix(vec3(0.32,0.33,0.335), ground, 0.23) + grit * 0.08 + speck * 0.06 - seam * 0.035;
			if (climate == 4 || climate == 6) {
				vec3 track = (climate == 4) ? vec3(0.65,0.45,0.26) : vec3(0.32,0.27,0.25);
				float rut = smoothstep(0.79,0.84,road) - smoothstep(0.90,0.96,road);
				pavement = track * (1.0 + tuft * 0.26 + grit * 0.18 - rut * 0.24) + speck * 0.06;
			}
			float shoulder = road + tuft * 0.14 + grit * 0.09;
			ground = mix(ground, earth.rgb * (0.82 + grit * 0.17), 0.65 * smoothstep(0.04,0.28,shoulder));
			ground = mix(ground, pavement, smoothstep(0.16,0.48,shoulder));
		}
		if (road > 0.4) {
			vec2 offset_uv = TEXTURE_PIXEL_SIZE * 0.85;
			float dx = texture(TEXTURE, UV + vec2(offset_uv.x, 0.0)).g + texture(TEXTURE, UV - vec2(offset_uv.x, 0.0)).g;
			float dy = texture(TEXTURE, UV + vec2(0.0, offset_uv.y)).g + texture(TEXTURE, UV - vec2(0.0, offset_uv.y)).g;
			float side = dx > dy ? p.y : p.x;
			float groove = abs(abs(mod(side + tuft, 32.0) - 16.0) - 8.0);
			float crack = abs(tuft + 0.16 * grit + 0.035 * speck);
			ground *= 1.0 - (1.0 - smoothstep(1.1, 3.4, groove)) * (0.08 + 0.10 * broad);
			ground -= (1.0 - smoothstep(0.0, 0.025, crack)) * smoothstep(0.05, 0.22, grit) * 0.12;
		} else if (climate == 0 && mask.b < 0.1) {
			float scatter = smoothstep(0.11, 0.32, tuft + broad * 0.65);
			vec2 tip = p + vec2(sin(field_time * 1.7 + dot(p,vec2(0.013,0.007))) * 1.2,0.0);
			for (int i = 0; i < wave_count; i++) {
				vec2 d = p - waves[i].xy;
				float bend = (1.0 - smoothstep(0.0,34.0,abs(length(d)-waves[i].z))) * waves[i].w;
				tip -= d / max(1.0,length(d)) * bend * 8.0;
			}
			float blades = noise_at(tip / vec2(39.0, 144.0) + tuft * 0.01);
			ground += vec3(0.16, 0.29, 0.07) * blades * scatter * (1.0 - soil);
			ground = mix(ground, earth.rgb, smoothstep(0.32, 0.57, -tuft + grit * 0.2) * 0.48);
			ground = mix(ground, vec3(0.54,0.51,0.39) + speck * 0.23, smoothstep(0.39,0.48, grit + 0.22 * speck) * 0.7);
		}
		if (road < 0.15 && mask.b < 0.1 && (climate == 0 || climate == 2 || climate == 6)) {
			float outcrop = smoothstep(0.29,0.44,-broad + tuft*0.58 + grit*0.12);
			float face = floor(7.0*(grit + tuft*0.64 + speck*0.15)) * 0.024;
			vec3 stone = mix(earth.rgb,vec3(0.46,0.44,0.39),0.74) + face + slope * 0.52;
			ground = mix(ground,stone,outcrop * 0.68);
		}
		// A displaced shadow below the ledge, with a striated face and sunlit rim.
		float cliff = 1.0 - mask.a;
		float ledge = 1.0 - texture(TEXTURE, uv + TEXTURE_PIXEL_SIZE * vec2(0.0,0.96)).a;
		float shadow = 1.0 - texture(TEXTURE, uv - TEXTURE_PIXEL_SIZE * vec2(0.55,0.35)).a;
		ground *= 1.0 - 0.43 * smoothstep(0.12,0.58,shadow);
		if (max(ledge,cliff) > 0.26) {
			float height = rock_height(p);
			vec2 sun = vec2(3.0, 4.0);
			float facing = rock_height(p + sun) - rock_height(p - sun);
			float facet = clamp(facing * 3.2, -0.32, 0.44);
			float strata = fract(8.0 * height + tuft * 0.24);
			float ledge_light = smoothstep(0.75,1.0,strata) - 1.0 + smoothstep(0.0,0.31,strata);
			float veins = noise_at(p / vec2(143.0,450.0));
			float plane = floor((veins + grit * 0.52 + 0.5) * 6.0) / 6.0;
			float top = smoothstep(0.41,0.50,ledge);
			float lip = 1.0 - smoothstep(0.015,0.095,abs(ledge-0.53));
			vec3 rock = mix(vec3(0.39,0.36,0.32),earth.rgb,0.30);
			vec3 moss = mix(rock, meadow.rgb, smoothstep(0.12,0.34,broad + tuft * 0.38) * 0.67);
			vec3 stone = mix(rock * (0.27 + plane * 0.72), moss * (0.62 + height * 1.16 + facet + ledge_light * 0.23), top);
			if (climate == 5) {
				stone = mix(stone, vec3(0.84,0.92,0.98) + facet * 0.5, top * smoothstep(0.13,0.37,height));
			}
			stone += rock * (lip * 0.59 + 0.12 * veins);
			ground = mix(ground,stone + grit * 0.15,smoothstep(0.26,0.46,max(cliff,ledge)));
		}
	}
	if (mask.b > 0.035) {
		float exposure = textureLod(TEXTURE,uv,2.0).b * 0.44 + textureLod(TEXTURE,uv,3.5).b * 0.56;
		float depth = smoothstep(0.51,1.02,exposure + broad * 0.19 + tuft * 0.055);
		float swell = noise_at(p / vec2(536.0,192.0) + field_time * vec2(0.011,0.021));
		vec2 flow = p + vec2(15.0 * broad, 13.0 * swell);
		float ripple = noise_at(flow / vec2(251.0,56.0) + field_time * vec2(-0.032,0.042));
		float chop = noise_at((flow + vec2(0.0,p.x * 0.15)) / vec2(114.0,27.0) + field_time * vec2(0.036,0.055));
		float spark = smoothstep(0.30,0.50,ripple + chop * 0.56 + swell * 0.32);
		vec3 sea = mix(shelf.rgb, ocean.rgb, depth);
		sea *= 0.99 + broad * 0.34 + swell * 0.34 + ripple * 0.29;
		sea += vec3(0.72,0.91,1.0) * (chop * 0.092 + spark * 0.38);
		float shore = mask.b + (ripple + chop) * 0.13;
		float tide = 0.50 + 0.085 * sin(field_time * 1.91 + broad * 9.0 + tuft * 2.1);
		vec3 sand = mix(earth.rgb,vec3(0.87,0.82,0.68),0.58) + grit * 0.19 + speck * 0.12;
		if (climate == 4) {
			ground = mix(ground, vec3(0.43,0.58,0.25) + tuft * 0.39 + grit * 0.17,
				smoothstep(0.02,0.27,textureLod(TEXTURE, uv, 1.6).b) * (1.0 - mask.r));
			sand = mix(sand,vec3(0.34,0.50,0.21),0.62);
		}
		ground = mix(ground,sand,smoothstep(0.035,0.32,shore));
		float reef = smoothstep(0.19,0.32,tuft + grit * 0.25) * smoothstep(0.52,0.72,shore) * (1.0 - smoothstep(0.75,0.98,mask.b));
		sea = mix(sea, vec3(0.27,0.32,0.32) + grit * 0.30 + chop * 0.12, reef * 0.86);
		ground = mix(ground,sea,smoothstep(0.27,0.76,shore));
		float foam = 1.0 - smoothstep(0.01,0.14,abs(shore - tide));
		float breaker = 0.30 + 0.075 * sin(field_time * 2.3 + broad * 9.0 + tuft * 2.1);
		foam += (1.0 - smoothstep(0.025,0.16,abs(shore - tide - breaker))) * 0.57;
		foam *= 1.0 - smoothstep(0.78, 0.99, mask.b);
		if (climate == 3 || climate == 4) { foam *= 0.17; }
		ground = mix(ground,vec3(0.89,0.98,1.0),foam * clamp(0.69 + speck + chop,0.12,0.98));
	}
	COLOR = vec4(ground, 1.0);
}

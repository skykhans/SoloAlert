shader_type canvas_item;
render_mode unshaded;

// The full-resolution mask follows navigation cells. Coarser mip levels
// measure how enclosed the water is, even around moving bridge boundaries.
uniform sampler2D grain : repeat_enable, filter_linear;
uniform float cell_size;
uniform float field_time;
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
		float relief = broad * 0.58 + tuft * 0.32 + grit * 0.19;
		float soil = smoothstep(0.05, 0.86, mask.r + relief * 1.35 + speck * 0.18);
		float slope = tuft - noise_at((p - vec2(1.0, 1.7)) / 160.0);
		float flecks = smoothstep(0.23, 0.36, grit + speck * 0.37);
		ground = mix(meadow.rgb, earth.rgb, soil) * (0.96 + relief + slope * 0.48);
		ground += speck * 0.083 + flecks * vec3(0.12, 0.105, 0.066);
		float road = texture(TEXTURE, UV).g + grit * 0.08;
		if (road > 0.04) {
			vec2 joint = abs(fract(p / 48.0) - 0.5);
			float seam = smoothstep(0.465, 0.50, max(joint.x, joint.y));
			vec3 pavement = vec3(0.32,0.33,0.335) + grit * 0.09 + speck * 0.08 - seam * 0.065;
			ground = mix(ground, earth.rgb * 0.69, smoothstep(0.04,0.24,road));
			ground = mix(ground, pavement, smoothstep(0.23,0.31,road));
			ground += vec3(0.42,0.34,0.18) * (smoothstep(0.32,0.355,road) - smoothstep(0.38,0.425,road));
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
		ground = mix(ground,sand,smoothstep(0.035,0.32,shore));
		ground = mix(ground,sea,smoothstep(0.27,0.76,shore));
		float foam = 1.0 - smoothstep(0.01,0.14,abs(shore - tide));
		float breaker = 0.30 + 0.075 * sin(field_time * 2.3 + broad * 9.0 + tuft * 2.1);
		foam += (1.0 - smoothstep(0.025,0.16,abs(shore - tide - breaker))) * 0.57;
		ground = mix(ground,vec3(0.89,0.98,1.0),foam * clamp(0.69 + speck + chop,0.12,0.98));
	}
	COLOR = vec4(ground, 1.0);
}

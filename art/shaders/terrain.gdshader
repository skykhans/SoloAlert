shader_type canvas_item;
render_mode unshaded;

// One texel per map cell. Linear sampling joins the dirt, pavement and river masks.
uniform sampler2D grain : repeat_enable, filter_linear;
uniform float cell_size;

void fragment() {
	vec2 p = floor(UV / TEXTURE_PIXEL_SIZE * cell_size);
	float broad = texture(grain, p / 1280.0).r;
	float tuft = texture(grain, p / 170.0).r;
	float grit = texture(grain, p / 31.0).r;
	float relief = broad * 0.46 + tuft * 0.32 + grit * 0.22;
	vec4 mask = texture(TEXTURE, UV);
	float dirt = smoothstep(0.13, 0.83, mask.r + (relief - 0.5) * 1.45);
	vec3 grass = mix(vec3(0.105, 0.212, 0.156), vec3(0.418, 0.491, 0.247), relief);
	vec3 soil = mix(vec3(0.241, 0.198, 0.153), vec3(0.635, 0.52, 0.315), relief);
	vec3 ground = mix(grass, soil, dirt);
	ground += 0.085 * step(0.76, grit) * smoothstep(0.4, 0.7, tuft);

	float road = mask.g + (grit - 0.5) * 0.11;
	vec3 asphalt = vec3(0.26, 0.272, 0.275) + (relief - 0.5) * 0.24;
	ground = mix(ground, soil * 0.83, smoothstep(0.06, 0.23, road));
	ground = mix(ground, asphalt, smoothstep(0.23, 0.31, road));
	ground += vec3(0.39, 0.34, 0.2) * (smoothstep(0.32, 0.35, road) - smoothstep(0.37, 0.4, road));

	float shore = mask.b + (tuft - 0.5) * 0.24 + (grit - 0.5) * 0.09;
	if (shore > 0.16) {
		float wave = texture(grain, p / vec2(295.0, 48.0) + TIME * vec2(0.015, 0.024)).r;
		vec3 sea = mix(vec3(0.19, 0.46, 0.48), vec3(0.054, 0.233, 0.349), smoothstep(0.43, 0.99, shore));
		sea += (wave - 0.5) * 0.15 + (broad - 0.5) * 0.14 + smoothstep(0.76, 0.85, wave) * 0.17;
		ground = mix(ground, soil * 1.22, smoothstep(0.16, 0.41, shore));
		ground = mix(ground, sea, smoothstep(0.43, 0.53, shore));
		ground += vec3(0.34, 0.29, 0.25) * (1.0 - smoothstep(0.01, 0.075, abs(shore - 0.54 - wave * 0.1)));
	}
	float cliff = 1.0 - mask.a + (tuft - 0.5) * 0.36;
	if (cliff > 0.18) {
		// Stepped rock faces with a lit upper lip and a shaded southern edge.
		vec2 uv = p / vec2(490.0, 330.0);
		float face = texture(grain, uv).r;
		float slope = face - texture(grain, uv - vec2(0.006, 0.015)).r;
		float rim = texture(TEXTURE, UV + TEXTURE_PIXEL_SIZE * 0.36).a - mask.a;
		float shade = floor((face * 0.55 + slope * 0.9 - rim * 0.8 + 0.21) * 7.0) / 7.0;
		vec3 rock = mix(vec3(0.135, 0.127, 0.136), vec3(0.8, 0.73, 0.6), clamp(shade, 0.0, 1.0));
		rock += (grit - 0.5) * 0.11;
		ground = mix(ground, ground * 0.5, smoothstep(0.18, 0.42, cliff));
		ground = mix(ground, rock, smoothstep(0.41, 0.48, cliff));
	}
	COLOR = vec4(ground, 1.0);
}

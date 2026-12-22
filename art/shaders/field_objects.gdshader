shader_type canvas_item;
render_mode unshaded;

uniform float field_time;
uniform vec4 waves[4];
uniform int wave_count;
uniform int climate;
uniform sampler2D stock : filter_nearest, repeat_disable;
varying float phase;

// Ore, gems and trees in SpriteAtlas.TERRAIN_OBJECTS.
const vec2 atlas = vec2(3.0, 8.0);

void vertex() {
	vec2 tile = UV * atlas;
	vec2 local = fract(tile);
	vec2 center = (MODEL_MATRIX * vec4(VERTEX - local * 64.0, 0.0, 1.0)).xy;
	phase = dot(center, vec2(0.013, 0.007));
	if (tile.x >= 2.0) {
		float wind = sin(field_time * 1.7 + phase) + 0.36 * sin(field_time * 3.1 + phase * 2.7);
		VERTEX.x += (0.83 - local.y) * wind * 2.3;
		for (int i = 0; i < wave_count; i++) {
			vec2 d = center + vec2(32.0,48.0) - waves[i].xy;
			float bend = (1.0 - smoothstep(0.0,42.0,abs(length(d)-waves[i].z))) * waves[i].w;
			VERTEX += (0.83-local.y) * d / max(1.0,length(d)) * bend * 16.0;
		}
	} else {
		// Anchor the scatter to the map, independent of camera and game RNG.
		vec2 cell = floor(center / 32.0);
		float fullness = textureLod(stock, (cell + vec2(1.5)) / vec2(textureSize(stock, 0)), 0.0).r;
		VERTEX -= (local - 0.5) * 64.0 * 0.56 * (1.0 - fullness);
		vec3 jitter = fract(sin(vec3(dot(cell, vec2(12.3, 45.1)), dot(cell, vec2(34.7, 8.9)), dot(cell, vec2(9.3, 27.5)))) * 4375.8) - 0.5;
		VERTEX += jitter.xy * 10.0 + (local - 0.5) * 64.0 * jitter.z * 0.38;
	}
}

void fragment() {
	if (UV.x * atlas.x >= 2.0) {
		if (climate == 5) {
			float frost = smoothstep(0.17,0.45,COLOR.g) * 0.89;
			COLOR.rgb = mix(COLOR.rgb,vec3(0.9,0.96,1.0),frost);
		} else if (climate == 3 || climate == 4) {
			COLOR.rgb *= vec3(0.93,1.23,1.07);
		}
	} else {
		vec2 local = fract(UV * atlas) - 0.5;
		float sweep = fract(field_time * 0.29 + phase) * 2.0 - 1.0;
		float gleam = 1.0 - smoothstep(0.0, 0.074, abs(local.x + local.y * 0.42 - sweep));
		COLOR.rgb += vec3(1.0, 0.94, 0.79) * gleam * smoothstep(0.42, 0.98, COLOR.r + 0.25 * COLOR.b) * 0.62;
	}
}

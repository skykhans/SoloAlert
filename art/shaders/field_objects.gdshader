shader_type canvas_item;
render_mode unshaded;

uniform float field_time;
uniform int climate;
varying float phase;

// Four columns in SpriteAtlas.TERRAIN_OBJECTS. Anchor each crown at its trunk.
void vertex() {
	vec2 tile = UV * vec2(4.0, 8.0);
	vec2 local = fract(tile);
	vec2 center = (MODEL_MATRIX * vec4(VERTEX - local * 64.0, 0.0, 1.0)).xy;
	phase = dot(center, vec2(0.013, 0.007));
	if (tile.x >= 3.0) {
		float wind = sin(field_time * 1.7 + phase) + 0.36 * sin(field_time * 3.1 + phase * 2.7);
		VERTEX.x += (0.83 - local.y) * wind * 2.3;
	}
}

void fragment() {
	if (UV.x >= 0.75) {
		if (climate == 5) {
			float frost = smoothstep(0.17,0.45,COLOR.g) * 0.89;
			COLOR.rgb = mix(COLOR.rgb,vec3(0.9,0.96,1.0),frost);
		} else if (climate == 3 || climate == 4) {
			COLOR.rgb *= vec3(0.93,1.23,1.07);
		}
	}
	if (UV.x >= 0.25 && UV.x < 0.75) {
		vec2 local = fract(UV * vec2(4.0, 8.0)) - 0.5;
		float sweep = fract(field_time * 0.29 + phase) * 2.0 - 1.0;
		float gleam = 1.0 - smoothstep(0.0, 0.074, abs(local.x + local.y * 0.42 - sweep));
		COLOR.rgb += vec3(1.0, 0.94, 0.79) * gleam * smoothstep(0.42, 0.98, COLOR.r + 0.25 * COLOR.b) * 0.62;
	}
}

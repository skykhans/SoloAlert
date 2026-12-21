shader_type canvas_item;

uniform float phase = 0.0;
uniform bool wheels = false;

// Map each atlas frame to the same 80-unit wheel and tread coordinates.
void fragment() {
	bool strip = TEXTURE_PIXEL_SIZE.y > 0.01;
	vec2 atlas = strip ? vec2(4.0, 1.0) : vec2(8.0, 4.0);
	vec2 cell = floor(UV * atlas);
	vec2 p = (fract(UV * atlas) - 0.5) * 80.0;
	float yaw = strip ? (cell.x == 3.0 ? -0.79 : cell.x * 0.79) : (cell.x + 8.0 * cell.y) * 0.19635;
	float c = cos(yaw);
	float s = sin(yaw);
	float direction = sign(c);
	float spread = abs(c);
	if (spread > 0.22 && p.y > 2.0 && COLOR.a > 0.3) {
		float y = strip ? (wheels ? 17.5 : 13.0) : 12.0;
		vec2 along = normalize(vec2(c, s * 0.64));
		vec2 origin = vec2(-s * direction * 16.0, y * spread);
		float spacing = wheels ? 16.0 : 8.5;
		float index = clamp(round(dot(p - origin, along) / spacing), -2.0, 2.0);
		vec2 hub = origin + along * index * spacing;
		vec2 v = (p - hub) / vec2(spread, 1.0);
		float r = wheels ? 6.8 : 3.9;
		if (length(v) < r && max(COLOR.r, COLOR.b) < 0.55) {
			float angle = -phase * direction;
			vec2 sample_pos = mat2(vec2(cos(angle),sin(angle)), vec2(-sin(angle),cos(angle))) * v;
			vec2 sample_uv = (cell + 0.5 + (hub + sample_pos * vec2(spread,1.0)) / 80.0) / atlas;
			COLOR.rgb = mix(COLOR.rgb, texture(TEXTURE, sample_uv).rgb, 0.76);
		}
		if (!wheels && abs(dot(p-origin,along)) < 24.0 && abs(dot(p-origin,vec2(-along.y,along.x))*direction-5.0) < 1.7) {
			COLOR.rgb *= 0.94 + 0.38 * sin(dot(p,along) * 1.64 + phase * 6.0);
		}
	}
}

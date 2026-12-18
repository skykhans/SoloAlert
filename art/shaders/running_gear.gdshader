shader_type canvas_item;

uniform float phase = 0.0;
uniform bool wheels = false;

// Both vehicle atlases use 80 px cells. Rotate the wheel faces in their
// own plane, then run the tread highlights along the lower contact edge.
void fragment() {
	vec2 pixel = UV / TEXTURE_PIXEL_SIZE;
	vec2 cell = floor(pixel / 80.0);
	vec2 p = mod(pixel, vec2(80.0)) - 40.0;
	bool strip = TEXTURE_PIXEL_SIZE.y > 0.01;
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
			vec2 sample_uv = (cell * 80.0 + 40.0 + hub + sample_pos * vec2(spread,1.0)) * TEXTURE_PIXEL_SIZE;
			COLOR.rgb = mix(COLOR.rgb, texture(TEXTURE, sample_uv).rgb, 0.76);
		}
		if (!wheels && abs(dot(p-origin,along)) < 24.0 && abs(dot(p-origin,vec2(-along.y,along.x))*direction-5.0) < 1.7) {
			COLOR.rgb *= 0.94 + 0.38 * sin(dot(p,along) * 1.64 + phase * 6.0);
		}
	}
}

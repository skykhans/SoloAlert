shader_type canvas_item;

uniform float progress;
uniform bool ready;
uniform vec4 accent : source_color;

void fragment() {
	vec2 p = (UV - 0.5) / TEXTURE_PIXEL_SIZE;
	vec2 inset = 0.5 / TEXTURE_PIXEL_SIZE - abs(p);
	float edge = min(inset.x, inset.y);
	float corners = 1.0 - smoothstep(7.0, 10.0, max(inset.x, inset.y));
	float rim = 1.0 - smoothstep(0.5, 1.65, edge);
	vec3 ink = accent.rgb;
	if (ready) {
		ink = vec3(0.37, 1.0, 0.63);
		float pulse = 0.5 + 0.5 * sin(TIME * 4.0);
		COLOR.rgb += ink * (0.12 + 0.10 * pulse) * exp(-edge * 0.19);
		rim *= 0.46 + 0.22 * pulse + 0.30 * corners;
	} else {
		// Clockwise from noon. Use distances in texture pixels to feather both rays.
		float angle = progress * TAU;
		vec2 ray = vec2(sin(angle), -cos(angle));
		float sweep = p.x * ray.y - p.y * ray.x;
		float sector = progress < 0.5 ? min(p.x, sweep) : max(p.x, sweep);
		float lit = smoothstep(-1.0, 1.0, sector);
		if (progress == 0.0 || progress == 1.0) { lit = progress; }
		float luma = dot(COLOR.rgb, vec3(0.30, 0.59, 0.11));
		vec3 shade = mix(vec3(luma), COLOR.rgb, 0.46) * 0.36 + vec3(0.012, 0.022, 0.036);
		COLOR.rgb = mix(shade, COLOR.rgb, lit);
		float lead = smoothstep(1.0, 9.0, dot(p, ray)) * smoothstep(0.0, 0.015, min(progress, 1.0 - progress));
		float line = 1.0 - smoothstep(0.1, 1.25, abs(sweep));
		COLOR.rgb += ink * lead * (0.48 * line + 0.16 * exp(-abs(sweep) * 0.36));
		rim *= 0.12 + 0.16 * lit + 0.52 * corners;
	}
	COLOR.rgb = mix(COLOR.rgb, ink, rim);
}

shader_type canvas_item;

uniform float phase = 0.0;
uniform bool wheels = false;
uniform bool chassis = false;
uniform bool instanced = false;
uniform vec4 cutaway = vec4(0.0);
varying vec2 world_pos;
varying vec4 tint;

void vertex() {
	if (instanced) UV = INSTANCE_CUSTOM.xy + UV * INSTANCE_CUSTOM.zw;
	tint = COLOR;
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

// Use the same orthographic projection as the 32-heading vehicle renders.
void fragment() {
	// Measure both axes so rectangular buildings and upright sprites retain the same detail.
	vec4 base = texture(TEXTURE, UV, -0.48);
	float footprint = max(length(dFdx(UV) / TEXTURE_PIXEL_SIZE), length(dFdy(UV) / TEXTURE_PIXEL_SIZE));
	vec4 broad = textureLod(TEXTURE, UV, 1.1 + log2(max(1.0, footprint)));
	vec3 paint = base.rgb;
	if (chassis && base.a > 0.3) {
		bool strip = TEXTURE_PIXEL_SIZE.y > 3.0 * TEXTURE_PIXEL_SIZE.x;
		vec2 atlas = strip ? vec2(7.0, 1.0) : vec2(8.0, 4.0);
		vec2 cell = floor(UV * atlas);
		vec2 p = (fract(UV * atlas) - 0.5) * 80.0;
		float yaw = strip ? (cell.x - 3.0) * PI / 6.0 : (cell.x + 8.0 * cell.y) * TAU / 32.0;
		float c = cos(yaw);
		float s = sin(yaw);
		float grain = fract(dot(floor(p), vec2(0.75488,0.56984)));
		float rim = smoothstep(0.025, 0.19, base.g - broad.g);
		float gleam = pow(max(0.0, 0.82*c - 0.57*s), 8.0);
		paint += vec3(0.95,0.96,1.0) * rim * (0.05 + 0.18*gleam + 0.12*step(0.85,grain));
		float mud = smoothstep(10.0, 27.0, p.y + grain * 8.0);
		paint = mix(paint, vec3(0.28,0.20,0.13) * (0.55 + grain), mud * 0.38);
		if (abs(c) > 0.22 && p.y > 1.0) {
			vec2 along = vec2(c, s * 0.55557);
			vec2 origin = vec2(-s, c * 0.55557) * sign(c) * 19.0;
			origin.y += wheels ? 0.56 : 1.65;
			float spacing = wheels ? 18.0 : 8.56;
			float offset = wheels ? 0.0 : 0.5;
			if (strip) {
				along = normalize(vec2(c, s * 0.64));
				origin = vec2(-s * sign(c) * 16.0, (wheels ? 17.5 : 13.0) * abs(c));
				spacing = wheels ? 16.0 : 8.5;
				offset = 0.0;
			}
			float distance_along = dot(p - origin, along) / dot(along, along);
			float index = round(distance_along / spacing - offset) + offset;
			vec2 hub = origin + along * index * spacing;
			vec2 delta = p - hub;
			vec2 axis = strip ? vec2(abs(c), 0.0) : along;
			float height = strip ? 1.0 : 0.83147;
			float x = delta.x / axis.x;
			vec2 v = vec2(x, (delta.y - x * axis.y) / height);
			if (abs(index) <= (wheels ? 1.0 : 2.5) && length(v) < (wheels ? 6.8 : 3.9)) {
				float a = strip ? -phase * sign(c) : -phase;
				vec2 spun = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a))) * v;
				vec2 sample_pos = hub + axis * spun.x + vec2(0.0, height * spun.y);
				vec2 sample_uv = (cell + 0.5 + sample_pos / 80.0) / atlas;
				paint = mix(paint, texture(TEXTURE, sample_uv).rgb, 0.76);
			}
			if (!wheels && abs(distance_along) < 24.0 && abs(p.y - origin.y - along.y * distance_along - 4.7) < 1.2) {
				paint *= 0.94 + 0.32 * sin(distance_along * 2.2 + phase * 6.0);
			}
		}
	}
	vec3 detail = clamp(base.rgb - broad.rgb, vec3(-0.14), vec3(0.18));
	paint += detail * (0.56 * broad.a);
	if (cutaway.z > 0.0) {
		vec2 d = (world_pos - cutaway.xy) / cutaway.zw;
		base.a *= 0.26 + 0.74 * smoothstep(0.46, 1.0, dot(d,d));
	}
	COLOR = vec4(clamp(paint, vec3(0.0), vec3(1.0)), base.a) * tint;
}

shader_type canvas_item;
render_mode unshaded;

// Single-channel visibility map: 0 = unexplored, 1 = shroud, 2 = visible (stored as raw bytes 0/1/2).
void fragment() {
	float v = texture(TEXTURE, UV).r * 255.0;
	float t1 = clamp(v, 0.0, 1.0);
	float t2 = clamp(v - 1.0, 0.0, 1.0);
	vec4 unexplored = vec4(0.01, 0.02, 0.03, 0.96);
	vec4 shroud = vec4(0.02, 0.03, 0.05, 0.56);
	vec4 clear = vec4(0.0, 0.0, 0.0, 0.0);
	COLOR = mix(mix(unexplored, shroud, t1), clear, t2);
}

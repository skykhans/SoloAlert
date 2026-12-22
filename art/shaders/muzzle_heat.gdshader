shader_type canvas_item;
render_mode unshaded;

uniform sampler2D scene : hint_screen_texture, repeat_disable, filter_linear;
varying float intensity;
varying float shock;

void vertex() {
	intensity = COLOR.a;
	shock = 1.0 - COLOR.g;
}

void fragment() {
	float age = 1.0 - intensity;
	vec2 phase = UV * vec2(15.0, 23.0) + age * vec2(8.0, 19.0);
	vec2 shift = vec2(sin(phase.y + sin(phase.x)), cos(phase.x + phase.y * 0.4));
	float fade = 1.0 - smoothstep(0.08, 0.5, length(UV - 0.5));
	if (shock > 0.5) {
		vec2 radial = UV - 0.5;
		float front = length(radial) - 58.0 / 128.0;
		fade = 1.0 - smoothstep(0.0,0.045,abs(front));
		shift = radial * 5.0 * sin(front * 76.0);
	}
	COLOR = vec4(texture(scene, SCREEN_UV + shift * SCREEN_PIXEL_SIZE * 2.4).rgb, fade * intensity);
}

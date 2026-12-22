shader_type canvas_item;
render_mode unshaded;

uniform sampler2D coast : filter_linear, repeat_disable;
uniform vec2 map_size;
uniform float field_time;
varying vec2 point;
varying vec4 tint;

void vertex() {
	point = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
	tint = COLOR;
}

void fragment() {
	float water = smoothstep(0.58, 0.93, texture(coast, point / map_size).b);
	float row = floor(point.y * 0.45);
	float wave = sin(row * 2.13 + field_time * 3.1 + point.x * 0.07);
	float swell = sin(point.y * 0.21 - field_time * 2.0);
	vec2 uv = UV + dFdx(UV) * (2.0 * wave + swell);
	vec4 image = texture(TEXTURE, uv);
	image.rgb = mix(image.rgb, vec3(0.08,0.29,0.36), 0.32);
	image.a *= water * smoothstep(-0.76, 0.22, wave + 0.32 * swell);
	COLOR = image * tint;
}

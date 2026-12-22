shader_type canvas_item;
render_mode unshaded;

uniform float field_time;
varying vec2 field;
varying float opacity;

void vertex() {
	field = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
	opacity = COLOR.a;
}

void fragment() {
	vec2 uv = (field - vec2(14.0, 4.5) * field_time) / vec2(3420.0,2720.0);
	float cover = texture(TEXTURE, uv).r + texture(TEXTURE, uv * 2.7 + field_time * 0.001).r * 0.26;
	COLOR = vec4(0.055, 0.105, 0.19, smoothstep(0.61, 0.95, cover) * opacity);
}

shader_type canvas_item;
render_mode unshaded;

// Extrude each rotating armor plate vertically in world space.
varying vec2 up_uv;
varying vec4 tint;
void vertex() {
	up_uv = -vec2(MODEL_MATRIX[0].y, MODEL_MATRIX[1].y) * TEXTURE_PIXEL_SIZE;
	tint = COLOR;
	VERTEX -= normalize(up_uv) * 1.5;
	VERTEX *= 1.36;
	UV = (UV - 0.5) * 1.36 + 0.5;
}
void fragment() {
	vec4 sample_color = vec4(0.0);
	for (int i = 0; i <= 4; i++) {
		vec2 uv = UV + up_uv * float(i);
		if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) continue;
		sample_color = texture(TEXTURE, uv);
		if (sample_color.a > 0.45) {
			if (i > 0) {
				sample_color.rgb *= 0.76 - float(i) * 0.075;
				sample_color.a = 1.0;
			}
			break;
		}
	}
	COLOR = sample_color * tint;
}

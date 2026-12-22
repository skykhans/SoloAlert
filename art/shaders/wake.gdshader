shader_type canvas_item;
render_mode unshaded;

// Ship-local coordinates in units of hull length. The bow faces positive X.
varying vec2 local;
void vertex() {
	local = VERTEX;
}
float hash(vec2 p) {
	vec3 a = fract(vec3(p.xyx) * vec3(0.1031, 0.11369, 0.13787));
	a += dot(a, a.yzx + 19.19);
	return fract((a.x + a.y) * a.z);
}
float foam(vec2 p) {
	vec2 i = floor(p);
	vec2 f = smoothstep(vec2(0.0), vec2(1.0), fract(p));
	return mix(mix(hash(i),hash(i+vec2(1,0)),f.x),mix(hash(i+vec2(0,1)),hash(i+vec2(1,1)),f.x),f.y);
}
void fragment() {
	float speed = COLOR.r;
	float distance_aft = 0.44 - local.x;
	float aft = max(distance_aft - 0.76, 0.0);
	float bend = (COLOR.b - 0.5) * speed * aft * aft * 0.72;
	float side = abs(local.y - bend);
	float noise = foam(local * vec2(24.0, 46.0) + vec2(TIME * 8.0, 0.0));
	float texture_noise = foam(local * vec2(64.0, 98.0) + vec2(TIME * 23.0, 0.0));
	float width = COLOR.g * smoothstep(-0.055, 0.28, distance_aft);
	float edge = width + max(distance_aft - 0.33, 0.0) * 0.177 * speed + (noise-0.5)*0.045;
	float bow = 1.0-smoothstep(0.006, 0.036 + distance_aft * 0.025, abs(side - edge));
	float prop = abs(side - width * 0.45 * (1.0 - aft));
	float turbulent = 1.0 - smoothstep(0.0, 0.069 + aft * 0.22, prop);
	float trail = smoothstep(0.66,0.92,distance_aft) * turbulent;
	float wash = (1.0 - smoothstep(0.0, 0.14, abs(side - edge + 0.08))) * texture_noise;
	float fade = (1.0-smoothstep(0.64, 0.92 + speed * 0.74, distance_aft)) * smoothstep(-0.04,0.06,distance_aft);
	float bubbles = fade * (bow * (0.57 + speed * 0.28) + (trail + wash * 0.47) * speed) * (0.25 + noise * 0.6 + texture_noise * 0.57);
	float waterline = fade * (1.0 - smoothstep(0.0, 0.09, abs(side - edge))) * 0.28;
	float crest = 1.0 - smoothstep(0.015, 0.062, abs(side - edge - 0.025));
	bubbles += crest * speed * fade * (1.0 - smoothstep(0.1, 0.44, distance_aft)) * texture_noise;
	bubbles += waterline * (1.0 - speed);
	COLOR = vec4(mix(vec3(0.19,0.69,0.75),vec3(0.94,1.0,1.0),smoothstep(0.22,0.77,bubbles)),bubbles * COLOR.a);
}

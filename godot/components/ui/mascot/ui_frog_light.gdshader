shader_type canvas_item;

uniform float anger : hint_range(0.0, 1.0) = 0.0;
uniform float brightness : hint_range(0.0, 1.0) = 0.0;
uniform vec2 source = vec2(0.91, 0.57);
uniform bool alarm = false;

void fragment() {
	vec3 paint = COLOR.rgb;
	float skin = smoothstep(0.05, 0.28, paint.g - paint.r);
	float blush = smoothstep(0.015, 0.09, paint.g - paint.r) * anger;
	vec3 red = vec3(paint.g * 1.5, paint.g * 0.33, paint.g * 0.24);
	float glow = 1.0 - smoothstep(0.0, 0.58, distance(UV, source));
	vec3 light = vec3(0.07, 0.32, 0.37) * brightness * glow;
	if (alarm) {
		light = vec3(0.71, 0.08, 0.015) * brightness * glow;
		COLOR.rgb = mix(paint, red, blush) + light * skin;
	} else {
		COLOR.rgb = mix(paint + light * skin, red, blush);
	}
}

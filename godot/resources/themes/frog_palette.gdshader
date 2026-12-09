shader_type canvas_item;
uniform float error_amount : hint_range(0.0, 1.0) = 0.0;
void fragment() {
	vec4 pixel = texture(TEXTURE, UV);
	float skin = step(pixel.r * 1.35, pixel.g) * step(pixel.b * 1.35, pixel.g);
	vec3 red = vec3(pixel.g * 0.95, pixel.g * 0.22, pixel.g * 0.18);
	COLOR = vec4(mix(pixel.rgb, red, skin * error_amount), pixel.a);
}

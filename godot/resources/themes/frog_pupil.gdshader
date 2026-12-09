shader_type canvas_item;
uniform sampler2D eye_mask;
uniform vec2 pupil_center = vec2(0.55, 0.52);
uniform vec2 pupil_size = vec2(0.17, 0.25);
void fragment() {
	vec2 point = (UV - pupil_center) / pupil_size + vec2(0.5);
	float inside = step(0.0, point.x) * step(point.x, 1.0) * step(0.0, point.y) * step(point.y, 1.0);
	vec4 pupil = texture(TEXTURE, clamp(point, vec2(0.0), vec2(1.0)));
	COLOR = vec4(pupil.rgb, pupil.a * texture(eye_mask, UV).a * inside);
}

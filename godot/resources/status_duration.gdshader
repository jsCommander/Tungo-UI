shader_type canvas_item;

uniform float progress : hint_range(0.0, 1.0) = 1.0;
uniform vec4 remaining_color : source_color = vec4(1.0);
uniform vec4 spent_color : source_color = vec4(0.48, 0.48, 0.48, 1.0);

void fragment() {
	vec2 center = UV - vec2(0.5);
	float radius = length(center);
	float feather = max(fwidth(radius), 0.001);
	float circle = 1.0 - smoothstep(0.5 - feather, 0.5, radius);
	// Only the circular backing changes. The original PNG is a separate child.
	float angle = mod(atan(center.x, -center.y) + TAU, TAU) / TAU;
	float spent = 1.0 - progress;
	float covered = step(angle, spent) * (1.0 - step(0.9999, progress));
	vec4 backing = mix(remaining_color, spent_color, covered);
	COLOR *= vec4(backing.rgb, backing.a * circle);
}

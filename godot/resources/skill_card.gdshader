shader_type canvas_item;

uniform float progress : hint_range(0.0, 1.0) = 0.0;
uniform vec4 curtain_color : source_color = vec4(0.08, 0.12, 0.13, 0.65);
uniform vec4 edge_color : source_color = vec4(1.0, 0.88, 0.50, 0.8);

void fragment() {
	// One overlay covers the backing and icon together. The existing PNG alpha
	// clips it to the handmade card, including its rounded, irregular edges.
	float mask = texture(TEXTURE, UV).a;
	float boundary = 1.0 - progress;
	float covered = 1.0 - step(boundary, UV.y);
	float partial = step(0.001, progress) * (1.0 - step(0.999, progress));
	float edge = (1.0 - smoothstep(0.002, 0.009, abs(UV.y - boundary))) * partial;
	vec3 tint = mix(curtain_color.rgb, edge_color.rgb, edge);
	float opacity = mix(covered * curtain_color.a, edge_color.a, edge);
	COLOR = vec4(tint, mask * opacity * COLOR.a);
}

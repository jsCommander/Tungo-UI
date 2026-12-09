shader_type canvas_item;

uniform float amount : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	// COLOR already includes the texture and modulation; retain its silhouette/alpha.
	COLOR.rgb = mix(COLOR.rgb, vec3(1.0), amount);
}

shader_type canvas_item;

// Transparent lenses and visor glass must also become an opaque silhouette.
void fragment() {
	COLOR = vec4(vec3(0.0), step(0.05, COLOR.a));
}

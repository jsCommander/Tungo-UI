shader_type canvas_item;
render_mode unshaded;

varying vec2 surface_position;

void vertex() {
	surface_position = VERTEX;
}

void fragment() {
	// The approved finish uses a 151° silver gradient under a regular 4 px repeat.
	vec2 direction = vec2(0.4848, 0.8746);
	vec2 viewport_size = 1.0 / SCREEN_PIXEL_SIZE;
	float along = dot(UV * viewport_size, direction) / dot(viewport_size, direction);
	vec3 silver_top = vec3(237.0, 240.0, 240.0) / 255.0;
	vec3 silver_middle = vec3(220.0, 225.0, 225.0) / 255.0;
	vec3 silver_bottom = vec3(194.0, 202.0, 203.0) / 255.0;
	vec3 silver = mix(silver_top, silver_middle, clamp((along - 0.01) / 0.36, 0.0, 1.0));
	silver = mix(silver, silver_bottom, clamp((along - 0.37) / 0.63, 0.0, 1.0));

	float line = mod(floor(surface_position.y), 4.0);
	if (line < 1.0) {
		silver = mix(silver, vec3(1.0), 2.0 / 15.0);
	} else if (line < 2.0) {
		silver = mix(silver, vec3(69.0, 82.0, 87.0) / 255.0, 18.0 / 255.0);
	}
	COLOR = vec4(silver, 1.0);
}

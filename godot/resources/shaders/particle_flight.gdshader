shader_type particles;
render_mode disable_force, disable_velocity;

uniform bool lightning = false;
uniform int particle_count = 7;
uniform vec2 origin = vec2(0.0);
uniform vec2 target = vec2(0.0);
uniform vec2 dimensions = vec2(100.0, 120.0);
uniform vec2 trail_dimensions = vec2(38.0, 58.0);
uniform float trail_spacing = 18.0;
uniform float travel_fraction = 0.45;
uniform float angle_offset = 1.570796327;
uniform float path_spacing = 60.0;
uniform vec2 source_offset = vec2(-65.0, 0.0);
uniform float source_y = 270.0;

void start() {
	CUSTOM = vec4(0.0);
}

void process() {
	CUSTOM.x += DELTA;
	float progress = clamp(CUSTOM.x / LIFETIME, 0.0, 1.0);
	float index = float(INDEX);
	float count = float(particle_count);
	vec2 start = lightning ? vec2(target.x + source_offset.x, source_y) : origin;
	vec2 delta = target - start;
	float distance = length(delta);
	vec2 direction = distance > 0.0 ? delta / distance : vec2(1.0, 0.0);
	float angle = atan(direction.y, direction.x) + angle_offset;
	vec2 point;
	vec2 size = dimensions;
	float alpha = sin(progress * PI);
	if (lightning) {
		count = min(count, max(2.0, ceil(distance / max(path_spacing, 1.0))));
		point = mix(start, target, (index + 0.5) / count);
		point.x += sin(index * 8.0 + floor(progress * 18.0)) * 16.0;
		if (index >= count) {
			ACTIVE = false;
		}
	} else {
		float travel = min(1.0, progress / max(travel_fraction, 0.001));
		point = mix(start, target, travel) - direction * index * trail_spacing;
		if (INDEX > uint(0)) {
			size = trail_dimensions;
		}
		alpha *= 1.0 - index / count;
	}
	vec2 scale = size / vec2(256.0);
	TRANSFORM = mat4(1.0);
	TRANSFORM[0].xy = vec2(cos(angle), sin(angle)) * scale.x;
	TRANSFORM[1].xy = vec2(-sin(angle), cos(angle)) * scale.y;
	TRANSFORM[3].xy = point;
	COLOR = vec4(1.0, 1.0, 1.0, alpha);
	if (CUSTOM.x >= LIFETIME) {
		ACTIVE = false;
	}
}

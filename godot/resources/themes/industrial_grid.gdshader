shader_type canvas_item;
uniform vec4 dot_color : source_color = vec4(0.58, 0.66, 0.70, 0.10);
void fragment() {
	vec2 grid = mod(FRAGCOORD.xy, vec2(12.0)) - vec2(6.0);
	float dot = 1.0 - smoothstep(0.6, 1.15, length(grid));
	COLOR = vec4(dot_color.rgb, dot_color.a * dot);
}

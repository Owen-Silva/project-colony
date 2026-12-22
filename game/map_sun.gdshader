shader_type canvas_item;
render_mode blend_mul, unshaded;
// lane sun-l5: the sun's terminator over the map (game/map_sun.gd). Day and night sweep across the world:
// screen x -> world longitude -> local day phase -> a 256 x 1 LUT baked once from night_overlay's
// darkness_at / tint_at (game/map_sun.gd bake_lut). Multiplies what's under it (terrain, fog), like the world
// view's grade multiplies its tint. One texture fetch per pixel; drawn only while the map is open with the sun on.
uniform sampler2D lut : filter_linear, repeat_enable;
uniform float t0 = 0.0;     // local day phase (0..1) at the rect's left edge
uniform float span = 0.0;   // day phase across the rect's width (tiles across / WORLD_W)

void fragment() {
	COLOR = vec4(texture(lut, vec2(t0 + UV.x * span, 0.5)).rgb, 1.0);
}

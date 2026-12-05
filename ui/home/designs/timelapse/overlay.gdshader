shader_type canvas_item;
// Worn ground (paths, plaza, building pads, tilled fields) revealed by the growth clock.
// TEXTURE = the colour of the worn ground; `wear` R = the growth time (/ G_MAX) a pixel wears in.
// Paths wear centre-first, so they widen as g grows; during the rewind g runs back and they heal.

uniform sampler2D wear : filter_nearest;
uniform float grow = 0.0;      // g / G_MAX
uniform float soft = 0.012;    // ramp width in the same units
uniform float fade = 1.0;      // colony opacity (rewind)

void fragment() {
	vec4 c = texture(TEXTURE, UV);
	float th = texture(wear, UV).r;
	float a = clamp((grow - th) / soft, 0.0, 1.0);
	COLOR = vec4(c.rgb, c.a * a * fade);
}

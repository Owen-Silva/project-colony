extends RefCounted
## Small drawing helpers shared by the Landing Day layers (call from inside a CanvasItem's _draw).

## Draw sprite `name` of ArtSet `s` with its foot point at `foot` (art px, rounded so pixels stay
## crisp), mirrored when face < 0, optionally scaled / rotated about the foot point.
static func spr(ci: CanvasItem, s, name: String, foot: Vector2, face: int = 1, mod: Color = Color.WHITE,
		scale: float = 1.0, rot: float = 0.0) -> void:
	var r: Rect2i = s.regions.get(name, Rect2i())
	if r.size.x <= 0:
		return
	var o: Vector2i = s.origins.get(name, Vector2i.ZERO)
	ci.draw_set_transform(foot.round(), rot, Vector2(scale * face, scale))
	ci.draw_texture_rect_region(s.atlas, Rect2(-Vector2(o), Vector2(r.size)), Rect2(r), mod)
	ci.draw_set_transform_matrix(Transform2D.IDENTITY)

## Same, but the sprite turns around an arbitrary pivot (offset from the foot point).
static func spr_pivot(ci: CanvasItem, s, name: String, foot: Vector2, pivot: Vector2, rot: float,
		mod: Color = Color.WHITE) -> void:
	var r: Rect2i = s.regions.get(name, Rect2i())
	if r.size.x <= 0:
		return
	var o: Vector2i = s.origins.get(name, Vector2i.ZERO)
	ci.draw_set_transform((foot + pivot).round(), rot, Vector2.ONE)
	ci.draw_texture_rect_region(s.atlas, Rect2(-Vector2(o) - pivot, Vector2(r.size)), Rect2(r), mod)
	ci.draw_set_transform_matrix(Transform2D.IDENTITY)

## Integer hash -> 0..1 (own function, stable across engine versions).
static func rnd(a: int, b: int) -> float:
	var h := (a * 374761393 + b * 668265263) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	return float(h ^ (h >> 16)) / 2147483647.0

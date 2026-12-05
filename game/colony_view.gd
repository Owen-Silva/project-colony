extends Node2D
## Draws the colony: buildings, construction sites (with build/supply bars), output piles,
## colonists (interpolated between ticks) with what they carry, the hero's gathering progress,
## the selected building and the placement ghost. Visual only: reads the sim, never writes it.
## One node and one _draw per frame (tens of items), positioned against the floating origin
## and drawn at the copy of each wrapped x that is nearest the camera (seam-safe).

const Defs = preload("res://sim/defs.gd")
const TileArt = preload("res://game/tile_art.gd")
const TPX := Defs.TILE_PX
const SUB_PER_PX := Defs.SUB / Defs.TILE_PX
const WPX := float(Defs.WORLD_W * Defs.TILE_PX)

var sim
var origin := Vector2.ZERO       # floating origin (px), same as the chunk renderer's
var cam_ux := 0.0                # camera centre x in unwrapped world px
var alpha := 1.0                 # interpolation between the last two ticks
var ghost_kind := ""
var ghost_tile := Vector2i.ZERO
var ghost_ok := false
var selected_id := 0

var _tex := {}
var _colonist: Texture2D
var _goods: Array = []

func _ready() -> void:
	_colonist = TileArt.build_colonist()
	_goods = TileArt.build_goods()

func _building_tex(kind: String, done: bool) -> Texture2D:
	var key := kind if done else "site:" + kind
	if not _tex.has(key):
		var s: Vector2i = Defs.BUILDINGS[kind].size
		_tex[key] = TileArt.build_building(kind, s.x, s.y) if done else TileArt.build_site(s.x, s.y)
	return _tex[key]

## Unwrapped px nearest the camera for a wrapped world px x.
func near_x(wx: float) -> float:
	var d := fposmod(wx - fposmod(cam_ux, WPX) + WPX * 0.5, WPX) - WPX * 0.5
	return cam_ux + d

func _tile_pos(tx: int, ty: int) -> Vector2:
	return Vector2(near_x(float(tx * TPX)) - origin.x, float(ty * TPX) - origin.y)

func _draw() -> void:
	if sim == null:
		return
	var c = sim.colony
	for b in c.buildings:
		_draw_building(c, b)
	for a in c.agents:
		var fx: float = a.px + Defs.wrap_delta_sub(a.x, a.px) * alpha
		var fy: float = lerpf(a.py, a.y, alpha)
		var p := Vector2(near_x(fx / SUB_PER_PX) - origin.x, fy / SUB_PER_PX - origin.y)
		var bob := 0.0
		if a.task.get("w", false):
			bob = -1.0 if (sim.tick / 6) % 2 == 0 else 0.0     # working: a little hop
		draw_texture(_colonist, (p + Vector2(-8, -12 + bob)).round())
		if a.carry >= 0:
			draw_texture(_goods[a.carry], (p + Vector2(-4, -17 + bob)).round())
	if sim.hero_gather >= 0:
		var t := Defs.key_tile(sim.hero_gather)
		var tp := _tile_pos(t.x, t.y)
		var f := float(sim.hero_work) / Defs.HERO_WORK_TICKS
		draw_rect(Rect2(tp + Vector2(1, -4), Vector2(14, 3)), Color(0, 0, 0, 0.7))
		draw_rect(Rect2(tp + Vector2(2, -3), Vector2(12.0 * f, 1)), Color(1.0, 0.85, 0.3))
	if ghost_kind != "":
		var d: Dictionary = Defs.BUILDINGS[ghost_kind]
		var gp := _tile_pos(ghost_tile.x, ghost_tile.y)
		var size := Vector2(d.size) * TPX
		if d.has("radius"):
			_draw_radius(ghost_tile, d.size, int(d.radius), Color(1, 1, 1, 0.35))
		draw_texture(_building_tex(ghost_kind, true), gp, Color(1, 1, 1, 0.55))
		draw_rect(Rect2(gp, size), Color(0.3, 1.0, 0.4, 0.3) if ghost_ok else Color(1.0, 0.25, 0.2, 0.4))
		draw_rect(Rect2(gp, size), Color(0.3, 1.0, 0.4) if ghost_ok else Color(1.0, 0.3, 0.2), false, 1.0)

func _draw_building(c, b: Dictionary) -> void:
	var p := _tile_pos(b.x, b.y)
	var size := Vector2(b.w, b.h) * TPX
	var d: Dictionary = Defs.BUILDINGS[b.kind]
	draw_texture(_building_tex(b.kind, b.done), p)
	if not b.done:
		var cost: Array = d.cost
		var need: int = cost[0] + cost[1] + cost[2] + cost[3]
		var got: int = b.delivered[0] + b.delivered[1] + b.delivered[2] + b.delivered[3]
		var supply := 1.0 if need == 0 else float(got) / need
		var built := float(b.progress) / (int(d.build) * 100)
		draw_rect(Rect2(p + Vector2(1, size.y - 6), Vector2(size.x - 2, 5)), Color(0, 0, 0, 0.6))
		draw_rect(Rect2(p + Vector2(2, size.y - 5), Vector2((size.x - 4) * supply, 1)), Color(0.85, 0.6, 0.3))
		draw_rect(Rect2(p + Vector2(2, size.y - 3), Vector2((size.x - 4) * built, 1)), Color(0.4, 0.9, 0.4))
	else:
		# Output pile: one icon per kind of good it holds.
		var i := 0
		for r in Defs.RES_COUNT:
			if b.out[r] > 0:
				draw_texture(_goods[r], p + Vector2(size.x - 9 - i * 7, size.y - 8))
				i += 1
		if b.inp[Defs.Res.LOGS] > 0:
			draw_texture(_goods[Defs.Res.LOGS], p + Vector2(1, size.y - 8))
	if b.id == selected_id:
		draw_rect(Rect2(p - Vector2.ONE, size + Vector2(2, 2)), Color(1, 0.95, 0.4), false, 1.0)
		if d.has("radius"):
			_draw_radius(Vector2i(b.x, b.y), d.size, int(d.radius), Color(1, 0.95, 0.4, 0.5))

## Outline of a building's work area (radius in tiles around its centre tile).
func _draw_radius(top_left: Vector2i, size: Vector2i, radius: int, col: Color) -> void:
	var cx := top_left.x + size.x / 2
	var cy := top_left.y + size.y / 2
	var p := _tile_pos(cx - radius, cy - radius)
	draw_rect(Rect2(p, Vector2(2 * radius + 1, 2 * radius + 1) * TPX), col, false, 1.0)

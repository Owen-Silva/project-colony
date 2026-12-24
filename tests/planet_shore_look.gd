extends RefCounted
## Lane planet-shore: how far a planet's water stands off what lies next to it, measured the way the eye gets it: the
## mean colour of the baked ground layers (what a far zoom and the map show), through the screen's grade by day and by
## night, as OKLab lightness and OKLab distance. Used by tests/test_planet_shore.gd and tools/planet_shore_sheet.gd.

const Defs = preload("res://sim/defs.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Params = preload("res://sim/space/planet_params.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const Art = preload("res://game/art/art.gd")
const TM = preload("res://game/art/terrain_material.gd")
const MapView = preload("res://game/map_view.gd")
const Night = preload("res://game/night_overlay.gd")
const T = Defs.Terrain

## The landscapes in sets that fit the material rows (14 beside the shared one).
const GROUPS := [[1, 2, 3, 4, 5, 6, 7, 8, 9], [10, 11, 12, 13, 14, 15, 16, 17, 18], [19, 20, 21, 22, 23, 24, 25, 26]]
const NOON := Defs.NIGHT_START / 2
const MIDNIGHT := (Defs.NIGHT_START + Defs.DAY_TICKS) / 2

## The planet that has the landscapes `ids`, every one with ground pick g and water pick w.
static func bake(ids: Array, g: int, w: int, foliage := 0):
	var pv := PackedByteArray()
	pv.resize(ids.size())
	pv.fill(Params.pal_pack(foliage, g, w))
	return Bake.planet(PackedByteArray(ids), pv)

## Mean colour of the ground biome b draws for a terrain.
static func mean(p, b: int, terrain: int) -> Color:
	return MapView._layer_avg(p.rows[p.mat(p.row_of[b], terrain)][0])

## A flat ground colour as grade.gdshader puts it on the screen (no lamp near, no weather, mid screen): t = time of day,
## sky / sun / moons as night_overlay.gd reads them off the planet.
static func on_screen(c: Color, t: int, sky := 0, sun := 0, moons := 0) -> Color:
	var d := Night.darkness_at(t)
	var tn: Color = Night.tint_at(t) * Night.SKY_TINT[sky] * (Night.SUN_TINT[sun] as Color).lerp(Color.WHITE, d)
	var dark: float = d * Night.MAX_DARK * Night.MOON_DARK[moons]
	var v := Vector3(c.r, c.g, c.b)
	var l := v.dot(Vector3(0.299, 0.587, 0.114))
	var g := v * Vector3(1.03, 1.0, 0.96) + Vector3(0.008, 0.004, 0.0)
	g += (1.0 - smoothstep(0.0, 0.42, l)) * Vector3(0.028, 0.0, 0.04)
	g = Vector3(l, l, l).lerp(g, 1.08)
	g += 0.12 * g * (Vector3.ONE - g) * (1.0 - dark)
	g *= Vector3(tn.r, tn.g, tn.b)
	var gl := g.dot(Vector3(0.299, 0.587, 0.114))
	var nc: Color = Night.SKY_NIGHT[sky]
	g = g.lerp(Vector3(gl, gl, gl).lerp(g, 0.5) * Vector3(nc.r, nc.g, nc.b) * 1.25, dark)
	return Color(clampf(g.x, 0.0, 1.0), clampf(g.y, 0.0, 1.0), clampf(g.z, 0.0, 1.0))

## OKLab (x = lightness 0..1, y = green..red, z = blue..yellow).
static func lab(c: Color) -> Vector3:
	var s := c.srgb_to_linear()
	var l := pow(maxf(0.4122214708 * s.r + 0.5363325363 * s.g + 0.0514459929 * s.b, 0.0), 1.0 / 3.0)
	var m := pow(maxf(0.2119034982 * s.r + 0.6806995451 * s.g + 0.1073969566 * s.b, 0.0), 1.0 / 3.0)
	var n := pow(maxf(0.0883024619 * s.r + 0.2817188376 * s.g + 0.6299787005 * s.b, 0.0), 1.0 / 3.0)
	return Vector3(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * n,
		1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * n,
		0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * n)

## [lightness apart, OKLab distance] of two ground colours on the screen.
static func apart(a: Color, b: Color, t: int, sky := 0, sun := 0, moons := 0) -> Vector2:
	var x := lab(on_screen(a, t, sky, sun, moons))
	var y := lab(on_screen(b, t, sky, sun, moons))
	return Vector2(absf(x.x - y.x), x.distance_to(y))

## planet-look's own number (0..3): the sum over r, g, b.
static func rgb_sum(a: Color, b: Color) -> float:
	return absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)

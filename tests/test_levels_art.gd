extends RefCounted
## v0.2.4 LV-E level art and tall-building render (auto-discovered by tests/run_tests.gd).
## Every (family, level) look the sim can produce has a sprite; same seed = same pixels; KEYED night colours appear
## only in level art; the long-shadow layer re-records only on change; fade, cut-away, scaffold, crane and dust.
## Budget and the ArtSet digest over adopted level sprites: tests/test_art.gd.

const Art = preload("res://game/art/art.gd")
const LL = preload("res://game/art/levels_ladder.gd")
const LevelsAtlas = preload("res://game/art/levels_atlas.gd")
const LevelsView = preload("res://game/levels_view.gd")
const TallFade = preload("res://game/tall_fade.gd")
const Levels = preload("res://sim/levels.gd")
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Defs = preload("res://sim/defs.gd")
const KEY_TOL := 0.025          # the grade's exact key match (game/art/grade.gdshader keyed(), key_exact)

## [family, level, kind, sprite name] for every level of every kind with levels (kinds sorted).
static func looks() -> Array:
	var out: Array = []
	var kinds: Array = Levels.FAMILY.keys()
	kinds.sort()
	for kind: String in kinds:
		var fam := Levels.family(kind)
		for l in range(Levels.min_level(kind), Levels.max_level(kind) + 1):
			out.append([fam, l, kind, LevelsAtlas.wanted(fam, l, kind)])
	return out

## The distinct "lv/" sprite names (sorted) and the lowest level each stands for.
static func level_names() -> Dictionary:
	var out := {}
	for lk: Array in looks():
		var n := String(lk[3])
		if n.begins_with("lv/") and (not out.has(n) or int(lk[1]) < int(out[n])):
			out[n] = int(lk[1])
	return out

## Int RGB (r | g << 8 | b << 16, the low bytes of an RGBA8 pixel) -> true for every colour within KEY_TOL of a key.
static func key_lut() -> Dictionary:
	var lut := {}
	var rad := int(ceil(KEY_TOL * 255.0))
	var lim := KEY_TOL * 255.0
	for c: Color in P.KEYED:
		var r := int(round(c.r * 255.0))
		var g := int(round(c.g * 255.0))
		var b := int(round(c.b * 255.0))
		for dr in range(-rad, rad + 1):
			for dg in range(-rad, rad + 1):
				for db in range(-rad, rad + 1):
					if float(dr * dr + dg * dg + db * db) >= lim * lim:
						continue
					var rr := r + dr
					var gg := g + dg
					var bb := b + db
					if rr < 0 or gg < 0 or bb < 0 or rr > 255 or gg > 255 or bb > 255:
						continue
					lut[rr | (gg << 8) | (bb << 16)] = true
	return lut

## Opaque pixels of im whose colour is a KEYED colour (exact key match).
static func keyed_px(im: Image, lut: Dictionary) -> int:
	var src := im
	if src.get_format() != Image.FORMAT_RGBA8:
		src = im.duplicate()
		src.convert(Image.FORMAT_RGBA8)
	var n := 0
	for v: int in src.get_data().to_int32_array():
		if ((v >> 24) & 0xFF) > 127 and lut.has(v & 0xFFFFFF):
			n += 1
	return n

## The first KEYED-matching colour in im as #rrggbb, for the failure message.
static func first_key_hex(im: Image, lut: Dictionary) -> String:
	var src := im
	if src.get_format() != Image.FORMAT_RGBA8:
		src = im.duplicate()
		src.convert(Image.FORMAT_RGBA8)
	for v: int in src.get_data().to_int32_array():
		if ((v >> 24) & 0xFF) > 127 and lut.has(v & 0xFFFFFF):
			return "#%02x%02x%02x" % [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF]
	return ""

func test_levels_every_look_drawn_and_deterministic(t) -> void:
	var names := level_names()
	t.check(names.size() >= 80, "only %d level sprites (expected every family x level x per-kind look)" % names.size())
	var lut := key_lut()
	var dark: Array = []
	var bad: Array = []
	var by_level := {}                                  # "works_<l>" -> {digest: name}: every works kind reads as its own
	for n: String in names:
		var a: Image = LL.image_for(n)
		var b: Image = LL.image_for(n)
		if a == null or b == null:
			bad.append(n + " (no image)")
			continue
		if Px.digest(a) != Px.digest(b):
			bad.append(n + " (same seed, different pixels)")
		if n.begins_with("lv/works_"):
			var lv_key := n.get_slice(":", 0)
			if not by_level.has(lv_key):
				by_level[lv_key] = {}
			var seen: Dictionary = by_level[lv_key]
			var dg := Px.digest(a)
			if seen.has(dg):
				bad.append("%s (same pixels as %s)" % [n, seen[dg]])
			seen[dg] = n
		if a.get_width() > 1024 - 2 * LevelsAtlas.PAD or a.get_height() > 1024:
			bad.append("%s (%dx%d: too big for the band)" % [n, a.get_width(), a.get_height()])
		var o := LL.origin(a)
		var foot := false
		for x in a.get_width():
			if a.get_pixel(x, o.y).a > 0.5:
				foot = true
				break
		if not foot:
			bad.append(n + " (nothing on the foot row)")
		if int(names[n]) >= 4 and keyed_px(a, lut) == 0:
			dark.append(n)
	t.check(bad.is_empty(), "level sprites wrong: %s" % ", ".join(bad))
	t.check(dark.is_empty(), "L4+ level sprites with no KEYED (night-lit) pixel: %s" % ", ".join(dark))

func test_levels_low_looks_and_keyed_only_in_level_art(t) -> void:
	var s = Art.build(Art.ART_SEED, false)
	var missing: Array = []
	for lk: Array in looks():
		var n := String(lk[3])
		# Kinds the sim does not build yet (Defs.BUILDINGS_LEVELS ahead of their defs) get their L1 art when they go live;
		# the LL.NEW_L1 works kinds draw theirs lazily as lv/works_1:<kind> (skipped here as lv/).
		if n.begins_with("lv/") or Art.PENDING_BUILDINGS.has(String(lk[2])) or not Defs.has_kind(String(lk[2])):
			continue
		if not s.has(n):
			missing.append("%s L%d -> %s" % [lk[2], lk[1], n])
	t.check(missing.is_empty(), "low levels with no building sprite: %s" % ", ".join(missing))
	# The night grade lights every KEYED pixel on screen: no other sprite may carry one.
	var lut := key_lut()
	var hits: Array = []
	var names: Array = s.images.keys()
	names.sort()
	for n: String in names:
		if n.begins_with("lv/"):
			continue
		var k := keyed_px(s.images[n], lut)
		if k > 0:
			hits.append("%s (%d px, %s)" % [n, k, first_key_hex(s.images[n], lut)])
	for i in s.ground_images.size():
		var k := keyed_px(s.ground_images[i], lut)
		if k > 0:
			hits.append("ground %d (%d px, %s)" % [i, k, first_key_hex(s.ground_images[i], lut)])
	t.check(hits.is_empty(), "non-level sprites carry KEYED night colours (they would glow): %s" % ", ".join(hits))

func test_levels_shadow_union_records_only_on_change(t) -> void:
	var sl = LevelsView.ShadowLayer.new()
	sl.put(1, Vector2(100, 200), 3, 3, 300)
	sl.put(2, Vector2(160, 210), 3, 3, 120)     # overlaps 1: clipped, one SHADOW deep
	sl.put(3, Vector2(900, 200), 3, 3, 200)
	t.check(sl.dirty, "put() did not mark the shadow layer dirty")
	sl.rebuild()
	t.check(sl.rebuilds == 1 and not sl.dirty, "rebuild() did not record once")
	t.check(sl.polys.size() >= 3, "expected >= 3 shadow pieces, got %d" % sl.polys.size())
	sl.move(3, Vector2(900, 200))
	t.check(not sl.dirty, "moving a shadow to the same foot marked it dirty (would re-record every frame)")
	sl.move(3, Vector2(964, 200))
	t.check(sl.dirty, "moving a shadow did not mark it dirty")
	sl.drop(9)
	sl.rebuild()
	sl.drop(9)
	t.check(not sl.dirty and sl.rebuilds == 2, "dropping an unknown id marked the layer dirty")
	var hx: PackedVector2Array = LevelsView.ShadowLayer.hexagon(Vector2(0, 0), 96, 96, 30.0)
	t.check(hx.size() == 6 and hx[2].x > 48.0, "the long shadow does not reach east of the lot")
	sl.free()

## A fake colony view: just what levels_view.gd and tall_fade.gd read.
class FakeView extends Node2D:
	var art
	var _bld := {}
	var _ags := {}
	var ghost_kind := ""
	var ghost_tile := Vector2i.ZERO
	var hero_node: Node2D = null
	var zoom := 0.5
	var origin := Vector2.ZERO

	func _tile_pos(tx: int, ty: int) -> Vector2:
		return Vector2(tx * 32, ty * 32)

func _entry(lvw, view, b: Dictionary, foot: Vector2) -> Dictionary:
	var k: String = lvw.key(b)
	var e := {"key": k, "s": view.art.make_sprite(k), "lk": -1, "wt": "", "sc": null, "cut": null, "oy": 0, "tall": 0}
	view.add_child(e.s)
	e.s.position = foot
	view._bld[b.id] = e
	return e

## The topmost opaque pixel's centre column, a few rows down (colony view local px), for pick().
func _body_point(art, k: String, foot: Vector2) -> Vector2:
	var im: Image = art.images[k]
	var o: Vector2i = art.origin(k)
	for y in im.get_height():
		for x in range(im.get_width() / 2 - 8, im.get_width() / 2 + 8):
			if im.get_pixel(x, y).a > 0.5 and im.get_pixel(x, y + 4).a > 0.5:
				return foot - Vector2(o) + Vector2(x, y + 4) + Vector2(0.5, 0.5)
	return foot

func scene_test_levels_view_tower_fade_cut_scaffold(t) -> void:
	var view := FakeView.new()
	view.art = Art.build(Art.ART_SEED, true)
	t.root.add_child(view)
	var lvw = LevelsView.new(view)
	lvw.attach(view)
	var b := {"id": 7, "kind": "stone_house", "done": true, "lv": 6, "x": 90, "y": 90, "w": 3, "h": 3}
	var foot := Vector2(3000, 3000)
	var first: String = lvw.key(b)
	t.check(not first.begins_with("lv/"), "a level sprite was ready before any build: %s" % first)
	t.check(lvw.atlas.busy(), "asking for homes_6 started no build")
	lvw.flush()
	var e := _entry(lvw, view, b, foot)
	t.check(String(e.key) == "lv/homes_6", "homes L6 drew %s" % e.key)
	lvw.made(b, e, -1, false, foot)
	t.check(lvw.count() == 1, "the L6 tower is not tracked")
	t.check(int(e.tall) > TallFade.TALL, "homes_6 is not tall (%d px over the lot)" % int(e.tall))
	lvw.track(b, e, foot)
	lvw.end(0.0)
	t.check(lvw.shade.rebuilds == 1, "shadow recorded %d times on the first frame" % lvw.shade.rebuilds)
	for i in 5:
		lvw.begin()
		lvw.track(b, e, foot)
		lvw.end(0.016)
	t.check(lvw.shade.rebuilds == 1, "shadow re-recorded on idle frames (%d)" % lvw.shade.rebuilds)
	# pick: the upper body hits, empty ground misses
	var p := _body_point(view.art, "lv/homes_6", foot)
	t.check(lvw.pick(p) == 7, "pick() missed the tower body at %s" % p)
	t.check(lvw.pick(foot + Vector2(400, 0)) == 0, "pick() hit empty ground")
	# fade: a point behind the tower fades it (only it), one in front does not
	var fade = lvw.fade
	fade.extra = [Vector4(foot.x, foot.y - 30.0, 10.0, 13.0)]
	lvw.end(0.0)
	t.check(fade.fading == 1 and e.s.material == fade.mats[TallFade.STEPS - 1],
		"a colonist behind the tower did not fade it (fading %d)" % fade.fading)
	fade.extra = [Vector4(foot.x, foot.y + 20.0, 10.0, 13.0)]
	lvw.end(0.05)
	t.check(e.s.material != null and e.s.material != fade.mats[TallFade.STEPS - 1], "the fade did not ease out")
	lvw.end(0.0)
	t.check(fade.fading == 0 and e.s.material == null, "a colonist in front kept the tower faded")
	# cut-away: by hand, then automatic while placing
	fade.set_cut(true)
	lvw.end(0.0)
	t.check(fade.cut_count == 1 and e.s.region_enabled and e.cut != null, "the cut-away did not cut the tower")
	t.check(e.s.get_node_or_null("Lid") != null, "the cut tower has no lid")
	t.check(lvw.pick(p) == 0, "pick() hit the cut-away upper body")
	fade.set_cut(false)
	lvw.end(0.0)
	t.check(not e.s.region_enabled and e.cut == null and e.s.offset == -Vector2(view.art.origin("lv/homes_6")),
		"the tower did not come back whole after the cut-away")
	view.ghost_kind = "house"
	lvw.end(0.0)
	t.check(fade.cut_auto and fade.cut_count == 1, "placing a building did not cut tall towers away")
	view.ghost_kind = ""
	lvw.end(0.0)
	t.check(fade.cut_count == 0 and e.cut == null, "the auto cut stayed after placing")
	# upgrade L6 -> L7: scaffold to the target height, crane, planks rise with progress, dust when done
	b["up"] = 7
	b["up_prog"] = 0
	lvw.track(b, e, foot)
	t.check(lvw.scaffolds == 1 and e.sc != null and e.sc.crane, "no scaffold + crane on the L6 -> L7 upgrade")
	t.check(lvw.atlas.busy() or view.art.has("lv/homes_7"), "the scaffold did not prefetch homes_7")
	lvw.flush()
	b["up_prog"] = Levels.step_work("stone_house", 7) * 100 / 2
	lvw.track(b, e, foot)
	var sc = e.sc
	t.check(sc.sized and sc.th == view.art.origin("lv/homes_7").y - 2, "the scaffold is not sized to homes_7")
	t.check(sc.lifts > 0 and sc.lifts < sc.th / LevelsView.Scaffold.LIFT + 1, "planks did not rise half way (%d lifts)" % sc.lifts)
	b["lv"] = 7
	b.erase("up")
	b.erase("up_prog")
	t.check(lvw.stale(b, e), "the finished upgrade did not mark the sprite stale")
	var old_lk := int(e.lk)
	var was_up: bool = e.sc != null
	lvw.freed(7)
	e.s.queue_free()
	var e2 := _entry(lvw, view, b, foot)
	lvw.made(b, e2, old_lk, was_up, foot)
	lvw.track(b, e2, foot)
	t.check(String(e2.key) == "lv/homes_7" and lvw.scaffolds == 0, "after the upgrade: %s, %d scaffolds" % [e2.key, lvw.scaffolds])
	t.check(lvw.puffs_made == 1 and lvw.fx.puffs.size() == 1, "no dust puff when the upgrade finished")
	lvw.end(1.0)
	t.check(lvw.fx.puffs.is_empty(), "the dust puff never ended")
	t.check(lvw.shade.rebuilds == 2, "shadow should re-record once for the upgrade (%d)" % lvw.shade.rebuilds)
	# after the charter an econ firm expands it ("eup", LV-C: no progress key): the same scaffold, planked half way
	t.check(LevelsView.up_to({}) == 0 and LevelsView.up_done({}) == 0.0, "no upgrade keys still read as an upgrade")
	b["lv"] = 6
	b["eup"] = 7
	lvw.track(b, e2, foot)
	t.check(lvw.scaffolds == 1 and e2.sc != null and e2.sc.crane, "no scaffold + crane on the econ L6 -> L7 expansion")
	t.check(LevelsView.up_done(b) == 0.5 and e2.sc.lifts == int(0.5 * float(e2.sc.th) / LevelsView.Scaffold.LIFT),
		"the econ expansion's scaffold is not planked half way (%d lifts)" % e2.sc.lifts)
	b.erase("eup")
	lvw.track(b, e2, foot)
	t.check(lvw.scaffolds == 0 and e2.sc == null, "the scaffold stayed after the econ expansion ended")
	b["lv"] = 7
	lvw.freed(7)
	t.check(lvw.count() == 0 and lvw.shade.recs.is_empty(), "freeing the tower left a record")
	view.queue_free()

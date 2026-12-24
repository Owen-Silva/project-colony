extends RefCounted
## LV-E (v0.2.4 building levels, render side): what game/colony_view.gd draws for a building with levels.
## VIEW ONLY: reads the sim (sim/levels.gd), never writes it.
##
## - Sprite choice: a finished building at a level with its own art ("lv/..." names, game/art/levels_ladder.gd)
##   shows that sprite once game/art/levels_atlas.gd has built and adopted it (lazily, on a worker); until then it
##   shows the nearest lower level that is ready (never waits). The entry remembers what it waits for and goes
##   stale (one rebuild) the frame it is ready.
## - Long cast shadows (research 6): every "lv/" building's lot swept to the lower right by
##   L = clamp(0.3 x height, 10, 110), dy = L / 3, a six-point polygon in the SHADOW tone. All of them are ONE
##   CanvasItem under the shadow layer, re-recorded only when one is placed, upgraded, removed or moved (floating
##   origin / world wrap), never per frame. Overlaps are clipped away on the CPU at record time, so two shadows
##   never double-darken.
## - Upgrading on screen: a scaffold overlay (child of the building sprite, sized to the target level's height,
##   planked up to the step's progress) with a tower crane from L4 up; a dust puff when the level changes. The same
##   scaffold stands over an econ firm's expansion after the charter ("eup", planked half way: it has no progress).
## - Tall buildings (art more than 48 px above the lot's back edge) are handed to game/tall_fade.gd: the fade of
##   things behind them and the cut-away view.
## - pick(p): a click on a tower's upper body finds the tower by an alpha test on the CPU copy of its image.
##
## - Early loading (towers-t3): nothing culls a tower by its foot, so what popped in was the ART: a lower level's sprite
##   standing in until the worker had drawn the right one. _look_ahead() asks before it shows: the L6 / L7 sprites of
##   the kinds my colony has from the moment their research card is started or queued, and a rival's buildings while
##   the fog still hides them. When many wait (a load), the ones nearest the screen are drawn first (_nearness()).
##
## Hooks (game/colony_view.gd): levels_view = LevelsView.new(self) in _init; attach(shadows) in attach; begin() /
## end(delta) around the building pass of update_sprites; level_of(b) / key(b) / made() / track() / freed(id) in
## the building entry code. The fade's extra points and the cut-away toggle are reachable for other lanes as
## colony_view.levels_view.fade (see game/tall_fade.gd).

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const LevelsAtlas = preload("res://game/art/levels_atlas.gd")
const LL = preload("res://game/art/levels_ladder.gd")
const P = preload("res://game/art/palette.gd")
const TallFade = preload("res://game/tall_fade.gd")
const KeyMask = preload("res://game/key_mask.gd")
const MeView = preload("res://game/me_view.gd")
const TPX := Defs.TILE_PX

var view                      # game/colony_view.gd
var art                       # ArtSet
var atlas                     # LevelsAtlas (shared through art.levels)
var fade                      # game/tall_fade.gd (child of the view)
var shade: ShadowLayer        # the one shadow CanvasItem (child of the view's shadow layer)
var fx: FxLayer               # dust puffs (child of the view: above the y-sorted world)
var mask := KeyMask.new()     # where the night grade may light KEYED colours
var _cuts := 0                # towers drawn cut when the mask was last made
var _lv := {}                 # building id -> entry, every building drawn with an "lv/" sprite
var _tall := {}               # the entries of _lv that fade and cut (art over TallFade.TALL)
var scaffolds := 0            # scaffolds up now (tests, bench)
var _up := {}                 # building id -> its Scaffold (any level, plain or level sprite)
var puffs_made := 0           # dust puffs started (tests)
const AHEAD_N := 24           # buildings _look_ahead() checks a frame (a round of 1000 takes under a second)
const AHEAD_CARDS := {6: "skyscrapers", 7: "arcologies"}   # level -> the research card that opens it (sim/levels.gd GATE)
const ROOF_PX := 420.0        # px over the foot a tower not drawn yet may reach (_nearness)
var _ahead_pid := 0           # _look_ahead()'s place: player, building
var _ahead_i := 0
const AHEAD_REST := 500        # ms between two rounds (a card started or finished: the next round starts at once)
var _ahead_until := 0         # Time.get_ticks_msec() the rest ends at
var _ahead_mine: Array = []   # ahead_levels() of my tech in this round
var _ahead_kinds := {}        # kinds of mine asked for in this round: a second building of a kind asks for nothing new
const HINT_LV := 6            # my first tower at this level explains the cut-away view, once ever
const HINT_KEY := "tall_towers"   # its key in the [hints] part of the UI preferences file (ui/ui_prefs.gd keeps keys it does not know)
const HINT_TITLE := "Your first tall tower"
const HINT_LINE := "It can hide the streets behind it. Press V for command mode, then U to cut tall buildings down. Press U again to bring them back."
const PREFS := "user://ui_prefs.cfg"
var hints_shown := 0          # tower hints put on screen (tests)
var _hint_sim = null          # the sim whose buildings were all seen once: a tower new after that was finished now, not loaded

func _init(p_view = null) -> void:
	view = p_view
	art = p_view.art if p_view != null else null
	if art != null:
		if art.levels == null:
			art.levels = LevelsAtlas.new(art)
		atlas = art.levels
	fade = TallFade.new()
	fade.name = "TallFade"
	fx = FxLayer.new()
	fx.name = "LevelsFx"
	shade = ShadowLayer.new()
	shade.name = "LevelShadows"
	if p_view != null:
		p_view.add_child(fade)
		p_view.add_child(fx)

func attach(p_shadows: Node2D) -> void:
	if shade.get_parent() != null:
		shade.get_parent().remove_child(shade)
	if p_shadows != null:
		p_shadows.add_child(shade)

## A new game / load: every record goes (the sprites are freed by the view).
func reset() -> void:
	_lv.clear()
	_tall.clear()
	mask.dirty = true
	shade.recs.clear()
	shade.dirty = true
	fx.puffs.clear()
	fade.clear()
	_up.clear()
	scaffolds = 0
	_ahead_pid = 0
	_ahead_i = 0
	_ahead_until = 0
	_ahead_mine = []
	_ahead_kinds.clear()
	_hint_sim = null

## Before the building pass: adopt finished level sprites, start the next build (never blocks).
func begin() -> void:
	if atlas != null:
		_look_ahead()
		if atlas.crowded():
			atlas.near = _nearness()
		atlas.pump()

## After the building pass: the shadow record (only if something changed), the dust and the fade.
func end(delta: float) -> void:
	if shade.dirty:
		shade.rebuild()
	fx.tick(delta)
	if view != null:
		_hint_sim = view.get("sim")
		var sv = view.get("space_view")
		if sv != null:
			sv.tall_in(_tall, fade)     # SPACE: a standing rocket fades like a tower
		fade.update(delta, _tall, view)
		if fade.cut_count != _cuts:
			_cuts = fade.cut_count
			mask.dirty = true

## After the night pass set its uniforms: where the KEYED colours are on screen (nothing to do by day).
func feed_mask(mat: ShaderMaterial, cam: Vector2, zoom: float, vs: Vector2) -> void:
	var on = mat.get_shader_parameter("keyed_on") if mat != null else null
	if on != null and int(on) > 0:
		mask.feed(mat, _lv, atlas.stamps if atlas != null else {}, cam, zoom, vs)

## The levels whose card tech is researching, has queued or has done, 6 and up.
static func ahead_levels(tech) -> Array:
	var out: Array = []
	if tech != null:
		for l: int in AHEAD_CARDS:
			var card: String = AHEAD_CARDS[l]
			if tech.current == card or tech.queue.has(card) or tech.done.has(card):
				out.append(l)
	return out

## Ask for sprites before they show, AHEAD_N buildings a frame: mine at the levels being researched, a rival's still in
## the fog at the level it stands at (everything drawn asks for its own, in key()).
func _look_ahead() -> void:
	var sim = view.get("sim") if view != null else null
	if sim == null:
		return
	var mp := MeView.is_mp(sim)
	var me: int = int(view.me) if mp else 0
	var my_col = sim.colony
	if mp:
		my_col = sim.players[me].colony if me >= 0 and me < sim.players.size() else null
	var lvs: Array = ahead_levels(my_col.tech) if my_col != null else []
	if lvs != _ahead_mine:
		_ahead_mine = lvs
		_ahead_kinds.clear()
		_ahead_pid = 0
		_ahead_i = 0
		_ahead_until = 0
	if Time.get_ticks_msec() < _ahead_until:
		return
	if _ahead_pid >= sim.players.size():
		_ahead_pid = 0
		_ahead_i = 0
		_ahead_until = Time.get_ticks_msec() + AHEAD_REST
		_ahead_kinds.clear()
		return
	var pid := _ahead_pid
	var col = sim.players[pid].colony if mp else sim.colony
	if col == null or (pid == me and lvs.is_empty()):
		_ahead_pid += 1
		_ahead_i = 0
		return
	var stop := mini(_ahead_i + AHEAD_N, col.buildings.size())
	while _ahead_i < stop:
		var b: Dictionary = col.buildings[_ahead_i]
		_ahead_i += 1
		var kind := String(b.kind)
		if not Levels.has_levels(kind):
			continue
		if pid == me:
			if _ahead_kinds.has(kind):
				continue
			_ahead_kinds[kind] = true
			for l: int in lvs:
				if l <= Levels.max_level(kind):
					_ask(kind, l)
		elif not view._bld.has(b.id) and level_of(b) > 0:
			_ask(kind, level_of(b))
	if _ahead_i >= col.buildings.size():
		_ahead_pid += 1
		_ahead_i = 0

func _ask(kind: String, l: int) -> void:
	var n := LevelsAtlas.wanted(Levels.family(kind), l, kind)
	if n.begins_with("lv/"):
		atlas.request(n)

## Every sprite a building on the map waits for -> how far that building is from the screen (px, 0 = any part of it may
## be on screen: a foot below the edge counts by its roof).
func _nearness() -> Dictionary:
	var out := {}
	if view == null or not view.is_inside_tree():
		return out
	var scr: Rect2 = view.get_canvas_transform().affine_inverse() * view.get_viewport().get_visible_rect()
	for id in view._bld:
		var e: Dictionary = view._bld[id]
		var n := String(e.wt)
		if n == "" or e.s == null:
			continue
		var p: Vector2 = e.s.global_position
		var dx := maxf(0.0, maxf(scr.position.x - p.x - 48.0, p.x - 48.0 - scr.end.x))
		var dy := maxf(0.0, maxf(scr.position.y - p.y, p.y - ROOF_PX - scr.end.y))
		out[n] = minf(float(out.get(n, INF)), maxf(dx, dy))
	return out

## Tests / tools: build every level sprite asked for so far, now.
func flush() -> void:
	if atlas != null:
		atlas.flush()

## The level a finished building with levels stands at (-1 = no levels / not finished: nothing to track).
static func level_of(b: Dictionary) -> int:
	if not bool(b.get("done", false)) or not Levels.has_levels(String(b.kind)):
		return -1
	return Levels.lv(b)

## The sprite for a finished building with levels, or "" when its plain building/<kind> art is right (levels 0-1,
## the homes and storage family kinds up to L2). A level not built yet shows the nearest lower level ready.
func key(b: Dictionary) -> String:
	var l := level_of(b)
	if l < 0 or atlas == null:
		return ""
	var kind := String(b.kind)
	var fam := Levels.family(kind)
	if not LevelsAtlas.wanted(fam, l, kind).begins_with("lv/"):
		return ""
	return atlas.resolve(fam, l, kind)

## The colony view made entry e for b (key chosen, sprite under ysort). old_lk / was_up: the replaced entry's level
## and whether it carried a scaffold (an upgrade just finished: dust).
func made(b: Dictionary, e: Dictionary, old_lk: int, was_up: bool, foot: Vector2) -> void:
	e.lk = level_of(b)
	e.wt = ""
	e.sc = null
	e.cut = null
	mask.dirty = true
	var k := String(e.key)
	if e.lk >= 0 and atlas != null:
		var want := LevelsAtlas.wanted(Levels.family(String(b.kind)), int(e.lk), String(b.kind))
		if want != k and want.begins_with("lv/") and not atlas.failed.has(want):
			e.wt = want
	if k.begins_with("lv/") and e.s != null:
		_lv[int(b.id)] = e
		var o: Vector2i = art.origin(k)
		e.oy = o.y
		e.dp = int(b.h) * TPX
		e.tall = int(atlas.tall.get(k, 0))
		if e.tall > TallFade.TALL:
			_tall[int(b.id)] = e
			e.box = Rect2(-Vector2(o), e.s.texture.get_size() if e.s.texture != null else Vector2.ZERO)
		else:
			_tall.erase(int(b.id))
		shade.put(int(b.id), foot, int(b.w), int(b.h), o.y)
	else:
		_lv.erase(int(b.id))
		_tall.erase(int(b.id))
		shade.drop(int(b.id))
	if was_up and e.lk != old_lk and e.lk >= 0:
		fx.puff(foot, int(b.w) * TPX)
		puffs_made += 1
	if e.lk >= HINT_LV and old_lk < HINT_LV and _hint_sim != null and is_same(_hint_sim, view.get("sim")):
		_tower_hint(int(b.id))

## The one-time hint about the cut-away view (the plan's section 3): my colony's first finished tower at HINT_LV+.
func _tower_hint(id: int) -> void:
	var main = fade.main_scene()
	if main == null or main.get("hud") == null or MeView.colony(_hint_sim, int(view.me)) == null \
			or MeView.colony(_hint_sim, int(view.me)).building(id) == null:
		return
	var path := String(main.prefs.path) if main.get("prefs") != null else PREFS
	var cf := ConfigFile.new()
	cf.load(path)                 # missing = nothing shown yet
	if bool(cf.get_value("hints", HINT_KEY, false)):
		return
	cf.set_value("hints", HINT_KEY, true)
	cf.save(path)
	hints_shown += 1
	main.hud.notice(HINT_TITLE, HINT_LINE, Color(0, 0, 0, 0), 14000)

## For a finished building with levels (e.lk >= 0) that upgrades, waits for a sprite or just changed (colony_view.gd
## skips the rest, "live"): stale when its level changed or the level sprite it waited for is ready.
func stale(b: Dictionary, e: Dictionary) -> bool:
	if Levels.lv(b) != int(e.lk):
		return true
	return e.wt != "" and art.has(e.wt)

## The same buildings, and all of them when the feet moved, after the sprite is placed at foot: shadow moves (only when the
## foot moved), the scaffold while it upgrades.
func track(b: Dictionary, e: Dictionary, foot: Vector2) -> void:
	if _lv.has(int(b.id)) and shade.move(int(b.id), foot):
		mask.dirty = true
	if _tall.has(int(b.id)):
		e.gbox = Rect2(e.s.global_position + e.box.position, e.box.size)   # for the fade's first test (tall_fade.gd)
	var up := up_to(b) > 0
	if up and e.s != null:
		if e.sc == null:
			_scaffold_on(b, e)
		_scaffold_step(b, e)
	elif e.sc != null:
		_scaffold_off(int(b.id), e)

## The view freed building id's sprite (its scaffold went with it as a child).
func freed(id: int) -> void:
	_up.erase(id)
	scaffolds = _up.size()
	_tall.erase(id)
	if _lv.erase(id):
		mask.dirty = true
	shade.drop(id)
	fade.forget(id)

# --- Scaffold --------------------------------------------------------------------------------------------------------

## The level an upgrade under way is heading for, 0 = none: the colonists' "up" (before the charter: hauled for, its
## progress in "up_prog") or the econ firm's "eup" (after it, LV-C: no progress key). One scaffold look for both.
static func up_to(b: Dictionary) -> int:
	if b.has("up"):
		return int(b.up)
	return int(b.get("eup", 0))

## How far that upgrade is, 0..1: "up_prog" against the step's work; an "eup" carries no progress: half way.
static func up_done(b: Dictionary) -> float:
	if not b.has("up"):
		return 0.5 if b.has("eup") else 0.0
	var need: int = maxi(1, Levels.step_work(String(b.kind), int(b.up))) * 100
	return clampf(float(b.get("up_prog", 0)) / float(need), 0.0, 1.0)

func _target_name(b: Dictionary) -> String:
	var kind := String(b.kind)
	return LevelsAtlas.wanted(Levels.family(kind), up_to(b), kind)

func _scaffold_on(b: Dictionary, e: Dictionary) -> void:
	var sc := Scaffold.new()
	sc.name = "Scaffold"
	sc.w = int(b.w) * TPX
	sc.d = int(b.h) * TPX
	sc.crane = up_to(b) >= 4
	var want := _target_name(b)
	if want.begins_with("lv/") and atlas != null:
		atlas.request(want)      # prefetch: the new level's sprite is ready by the time the step finishes
	sc.want = want
	sc.th = _target_h(b, want)
	e.s.add_child(sc)
	e.sc = sc
	_up[int(b.id)] = sc
	mask.dirty = true
	scaffolds = _up.size()

func _scaffold_off(id: int, e: Dictionary) -> void:
	if is_instance_valid(e.sc):
		e.sc.queue_free()
	e.sc = null
	mask.dirty = true
	_up.erase(id)
	scaffolds = _up.size()

## How tall the scaffold stands: the target sprite's height once it is built, else the current one's plus a storey.
func _target_h(b: Dictionary, want: String) -> int:
	if art.has(want):
		return art.origin(want).y - 2
	var cur: int = art.origin(String(view._bld[b.id].key)).y if view != null and view._bld.has(b.id) else 64
	return maxi(cur + 18, 48)

func _scaffold_step(b: Dictionary, e: Dictionary) -> void:
	var sc: Scaffold = e.sc
	if sc.want != "" and not sc.sized and art.has(sc.want):
		sc.th = art.origin(sc.want).y - 2
		sc.sized = true
		mask.dirty = true
		sc.queue_redraw()
	var lifts := int(up_done(b) * float(sc.th) / Scaffold.LIFT)
	if lifts != sc.lifts:
		sc.lifts = lifts
		sc.queue_redraw()

# --- Picking ---------------------------------------------------------------------------------------------------------

## The building drawn at p (colony view local px) by an alpha test on its level sprite's CPU image, front-most (largest
## foot y) first; 0 = none. For a click on a tower's upper body (the ground tile pick stays first: game/main.gd).
func pick(p: Vector2) -> int:
	var best := 0
	var best_y := -INF
	for id in _lv:
		var e: Dictionary = _lv[id]
		if e.s == null or not is_instance_valid(e.s) or not e.s.visible:
			continue
		var k := String(e.key)
		var im: Image = art.images.get(k)
		if im == null:
			continue
		var foot: Vector2 = e.s.position
		var local := p - foot + Vector2(art.origin(k))
		var xi := int(floor(local.x))
		var yi := int(floor(local.y))
		if xi < 0 or yi < 0 or xi >= im.get_width() or yi >= im.get_height():
			continue
		if e.get("cut") != null and yi < int(e.cut):
			continue           # cut away: the upper body is not drawn
		if im.get_pixel(xi, yi).a > 0.5 and foot.y > best_y:
			best_y = foot.y
			best = int(id)
	return best

## Buildings with a level sprite (tests, bench).
func count() -> int:
	return _lv.size()

## Something on the map has KEYED colours to light at night: a level sprite, or a launch pad (SPACE).
func lit_any() -> bool:
	return not _lv.is_empty() or not mask.more.is_empty()

# --- Inner nodes -----------------------------------------------------------------------------------------------------

## All level shadows: one CanvasItem. recs[id] = [foot, w px, d px, L]; rebuild() clips each hexagon by the bigger
## ones already kept (CPU, only when dirty) so overlaps stay one SHADOW deep.
class ShadowLayer extends Node2D:
	var recs := {}
	var dirty := false
	var polys: Array = []         # PackedVector2Array pieces drawn
	var rebuilds := 0             # times re-recorded (tests: never per frame)

	func put(id: int, foot: Vector2, w_t: int, h_t: int, height: int) -> void:
		var lpx := clampf(0.3 * float(height), 10.0, 110.0)
		recs[id] = [foot, w_t * TPX, h_t * TPX, roundf(lpx)]
		dirty = true

	func move(id: int, foot: Vector2) -> bool:
		var r = recs.get(id)
		if r == null or r[0] == foot:
			return false
		r[0] = foot
		dirty = true
		return true

	func drop(id: int) -> void:
		if recs.erase(id):
			dirty = true

	static func hexagon(foot: Vector2, w: int, d: int, lpx: float) -> PackedVector2Array:
		var l := foot.x - w * 0.5
		var r := foot.x + w * 0.5
		var t := foot.y - d + 1.0
		var btm := foot.y + 1.0
		var dy := roundf(lpx / 3.0)
		return PackedVector2Array([Vector2(l, t), Vector2(r, t), Vector2(r + lpx, t + dy), Vector2(r + lpx, btm + dy),
				Vector2(l + lpx, btm + dy), Vector2(l, btm)])

	func rebuild() -> void:
		dirty = false
		rebuilds += 1
		polys.clear()
		var ids := recs.keys()
		ids.sort_custom(func(a, b): return recs[a][3] > recs[b][3] or (recs[a][3] == recs[b][3] and a < b))
		var kept: Array = []      # [hexagon, bounds]
		for id in ids:
			var r: Array = recs[id]
			var hx := hexagon(r[0], r[1], r[2], r[3])
			var bb := Rect2(hx[0], Vector2.ZERO)
			for v in hx:
				bb = bb.expand(v)
			var pieces: Array = [hx]
			for k in kept:
				if not bb.intersects(k[1]):
					continue
				var inside := true
				for v in k[0]:
					if not Geometry2D.is_point_in_polygon(v, hx):
						inside = false
						break
				if inside:
					continue      # a smaller shadow wholly inside this one: clipping would leave a hole
				var next: Array = []
				for pc in pieces:
					next.append_array(Geometry2D.clip_polygons(pc, k[0]))
				pieces = next
				if pieces.is_empty():
					break
			polys.append_array(pieces)
			kept.append([hx, bb])
		queue_redraw()

	func _draw() -> void:
		for pc in polys:
			if pc.size() >= 3:
				draw_colored_polygon(pc, P.SHADOW)

## Scaffold over an upgrading building (child of its sprite, foot = 0, 0): poles across the lot front up to the
## target height, planks up to the step's progress, netting above, a tower crane from L4 up. Redrawn only when a
## lift is planked or the target sprite arrives.
class Scaffold extends Node2D:
	const LIFT := 12
	const BAY := 16
	var w := 96                   # lot width px
	var d := 96                   # lot depth px
	var th := 64                  # target height above the foot (art px)
	var lifts := 0                # lifts planked so far
	var crane := false
	var want := ""
	var sized := false

	## The KEYED px a crane shows (cab window, two beacons), relative to the foot: drawn below, lit through the mask.
	func lights() -> Array:
		if not crane:
			return []
		var mx := w / 2 + 8
		var my := -th - 30
		return [Rect2(mx - 5, my + 3, 3, 2), Rect2(mx + 2, my - 11, 2, 2), Rect2(mx - w - 10, my - 3, 2, 2)]

	func _draw() -> void:
		var x0 := -w / 2 - 2
		var x1 := w / 2 + 2
		var top := -th
		var planked := -lifts * LIFT
		# netting on the bays not planked yet (translucent: the old building shows through)
		if planked > top:
			draw_rect(Rect2(x0, top, x1 - x0, planked - top), Color(P.CLOTH_TEAL[2], 0.30))
			for y in range(top + 3, planked, 6):
				draw_rect(Rect2(x0, y, x1 - x0, 1), Color(P.CLOTH_TEAL[3], 0.35))
		# planks, one per lift, from the ground up to the progress
		for i in range(1, lifts + 1):
			var y := -i * LIFT
			draw_rect(Rect2(x0 - 1, y + 3, x1 - x0 + 2, 1), Color(P.INK, 0.35))
			draw_rect(Rect2(x0 - 1, y, x1 - x0 + 2, 3), P.WOOD[3])
			draw_rect(Rect2(x0 - 1, y, x1 - x0 + 2, 1), P.WOOD[4])
		# ledgers (thin tubes) on every lift above the planks
		for y in range(-(lifts + 1) * LIFT, top, -LIFT):
			draw_rect(Rect2(x0, y, x1 - x0, 1), P.METAL[2])
		# braces in every other bay, below the planked height
		var bx := x0
		var bay_i := 0
		while bx + BAY <= x1:
			if bay_i % 2 == 0 and lifts > 0:
				draw_line(Vector2(bx + 1, 0), Vector2(bx + BAY, planked), P.METAL[1], 1.0)
			bx += BAY
			bay_i += 1
		# poles
		var x := x0
		while x <= x1:
			draw_rect(Rect2(x, top - 2, 2, th + 2), P.METAL[1])
			draw_rect(Rect2(x, top - 2, 1, th + 2), P.METAL[3])
			x += BAY
		if crane:
			_crane(x1 + 6, top)

	func _crane(mx: int, top: int) -> void:
		var mh := -top + 30                         # mast height above the foot
		var my := -mh
		draw_rect(Rect2(mx - 4, -5, 13, 6), P.CONCRETE[2])          # ballast block
		draw_rect(Rect2(mx - 4, -5, 13, 1), P.CONCRETE[4])
		draw_rect(Rect2(mx, my, 1, mh), P.BRASS[1])                 # mast rails
		draw_rect(Rect2(mx + 5, my, 1, mh), P.BRASS[1])
		for y in range(my, 0, 6):                                   # lattice
			draw_line(Vector2(mx, y), Vector2(mx + 5, y + 6), P.BRASS[2], 1.0)
			draw_rect(Rect2(mx, y, 6, 1), P.BRASS[2])
		var jl := mx - w - 10                                       # jib: over the building
		var jr := mx + 22                                           # counter-jib
		draw_rect(Rect2(jl, my - 1, jr - jl, 3), P.BRASS[2])
		draw_rect(Rect2(jl, my - 1, jr - jl, 1), P.BRASS[3])
		for x in range(jl, jr, 6):
			draw_line(Vector2(x, my + 1), Vector2(x + 3, my - 1), P.BRASS[1], 1.0)
		draw_rect(Rect2(mx + 1, my - 9, 4, 8), P.BRASS[2])            # apex
		draw_line(Vector2(mx + 3, my - 9), Vector2(jl, my - 1), P.METAL[2], 1.0)
		draw_line(Vector2(mx + 3, my - 9), Vector2(jr, my - 1), P.METAL[2], 1.0)
		draw_rect(Rect2(jr - 8, my + 2, 8, 6), P.CONCRETE[1])         # counterweight
		draw_rect(Rect2(mx - 6, my + 2, 6, 5), P.BRASS[3])            # cab
		var lit := lights()
		draw_rect(lit[0], P.LIT)                 # the operator's lit cab window
		draw_rect(lit[1], P.BEACON)             # aviation beacons (KEYED: they glow at night)
		draw_rect(lit[2], P.BEACON)
		var tx := (jl + mx) / 2                                     # trolley, hook, a beam on the hook
		draw_rect(Rect2(tx - 2, my + 2, 5, 2), P.METAL[1])
		var hy := mini(top + 18, -12)
		draw_rect(Rect2(tx, my + 4, 1, hy - my - 4), P.METAL[1])
		draw_rect(Rect2(tx - 9, hy, 19, 3), P.WOOD[2])
		draw_rect(Rect2(tx - 9, hy, 19, 1), P.WOOD[3])

## Dust puffs (a level just finished): drawn above the world for about 0.7 s, then nothing (no redraw while idle).
class FxLayer extends Node2D:
	const LIFE := 0.7
	var puffs: Array = []         # [foot, width px, age s]

	func puff(foot: Vector2, w: int) -> void:
		puffs.append([foot, w, 0.0])
		queue_redraw()

	func tick(delta: float) -> void:
		if puffs.is_empty():
			return
		for p in puffs:
			p[2] += delta
		puffs = puffs.filter(func(p): return p[2] < LIFE)
		queue_redraw()

	func _draw() -> void:
		for p in puffs:
			var foot: Vector2 = p[0]
			var w: int = p[1]
			var t: float = p[2] / LIFE
			var a := 0.85 * (1.0 - t)
			var n := 6 + w / 16
			for i in n:
				var u := (float(i) + 0.5) / float(n)
				var c := foot + Vector2((u - 0.5) * (w + 12) * (1.0 + 0.3 * t), -2.0 - 10.0 * t * (0.6 + 0.4 * sin(i * 2.3)))
				var r := 3.0 + 6.0 * t + float(i % 3)
				# A round cel-shaded billow: the body, then a lit cap up-left (two flat bands, no gradient).
				draw_circle(c, r, Color(P.GRAVEL[2] if i % 2 == 0 else P.DIRT[2], a))
				draw_circle(c + Vector2(-0.3 * r, -0.35 * r), 0.62 * r, Color(P.GRAVEL[3] if i % 2 == 0 else P.DIRT[3], a))

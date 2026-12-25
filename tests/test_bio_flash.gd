extends RefCounted
## Lane bio-flash (Owen 12-18: "when you first load into the game the new biomes dont load in for a few seconds it
## just shows the old plains biome ... and its trees and stuff"): game/landing_cover.gd, put up by
## chunk_renderer._sync_planet while a gen 2 landing bake is on the workers. In the real game (main, headless):
## a gen 2 world's first frames are covered (the renderer is still on the plains table under it) until the swap
## frame, then the cover fades (FADE_S) and frees itself over the baked biomes; a gen 1 world never gets one; the
## cover follows the world's visibility (title up = no cover); a second gen 2 landing covers again; the 20 s cap
## drops it with one "landing cover timeout" line while the bake is still out, and the later swap still lands.
## Not testable headless: what is drawn (tools/bio_flash_shots.gd shoots the first frames on cloud, base vs lane).

const Bake = preload("res://game/art/biome_bake.gd")
const LandingCover = preload("res://game/landing_cover.gd")
const Defs = preload("res://sim/defs.gd")
const MapView = preload("res://game/map_view.gd")
const SEED_A := 77
const SEED_B := 424242

func _main(t, tag: String):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "bioflash_saves_%s/" % tag
	m.worlds_dir = t.tmp_dir + "bioflash_worlds_%s/" % tag
	t.root.add_child(m)
	m.settings.path = t.tmp_dir + "bioflash_%s.cfg" % tag
	return m

## One game frame: main (sim, camera, world visibility, chunks.update_view = the swap check), then the cover's own.
static func _frame(m, d := 0.016) -> void:
	m._process(d)
	for c in _covers(m):            # (not chunks.cover: the renderer lets go of one that begins to fade)
		c._process(d)

static func _covers(m) -> Array:
	var out: Array = []
	for n in m.chunks.get_children():
		if n.get_script() == LandingCover and not n.is_queued_for_deletion():
			out.append(n)
	return out

## Run frames until the landing bake swaps in (30 s guard). Returns [frames while pending, frames not covered].
static func _until_swap(t, m) -> Array:
	var frames := 0
	var bare := 0
	var t0 := Time.get_ticks_msec()
	while m.chunks.bake_pending() and Time.get_ticks_msec() - t0 < 30000:
		_frame(m)
		if m.chunks.bake_pending():
			frames += 1
			var c = m.chunks.cover
			if c == null or not is_instance_valid(c) or not c.covering() or c.bg.modulate.a < 1.0:
				bare += 1
			OS.delay_msec(5)
	return [frames, bare]

## Chunks on the screen without their ground or without their finished objects (counted here, not by the renderer).
static func _bare(m) -> int:
	var r = m.chunks
	var v: Vector2 = m.get_viewport().get_visible_rect().size / float(m.zoom)
	var mid: Vector2 = m.camera.position + Vector2(r.origin_x, r.origin_y)
	var a := (mid - v * 0.5) / float(Defs.CHUNK_SIZE * Defs.TILE_PX)
	var b := (mid + v * 0.5) / float(Defs.CHUNK_SIZE * Defs.TILE_PX)
	var n := 0
	for y in range(maxi(floori(a.y), 0), mini(floori(b.y), Defs.WORLD_HEIGHT_CHUNKS - 1) + 1):
		for x in range(floori(a.x), floori(b.x) + 1):
			var k := Vector2i(x, y)
			n += int(not r._live.has(k) or r._stale.has(k) or not r.objects._live.has(k) or not r.objects._live[k].ready or r.objects._jobs.has(k))
	return n

## Run frames until the cover starts to fade. Returns [frames, frames not covered with a chunk that is not ready].
static func _until_down(m, c) -> Array:
	var bad := 0
	for i in 600:
		_frame(m)
		if c == null or not is_instance_valid(c) or not c.covering():
			return [i + 1, bad + int(_bare(m) > 0)]
	return [600, bad + 1]

static func _two(m):
	var s = m.new_sim(SEED_B, 0, -1, 2)
	m.add_debug_players(s, 2)
	return s

## Lane join-hitch: she joins, leaves and joins again: the planet is baked already, so nothing covered the bare ground
## while its trees came in chunk by chunk.
func scene_test_bio_flash_second_join_is_covered(t) -> void:
	var m = _main(t, "again")
	Bake.reset()
	m._attach(_two(m), true)
	_until_swap(t, m)
	_until_down(m, m.chunks.cover)
	for i in 30:
		_frame(m, 0.05)
	t.check(_covers(m).is_empty(), "first join done, no cover left")
	m._attach(_two(m), true)
	t.check(not m.chunks.bake_pending(), "the planet is baked already")
	var bare := 0
	var most := 0
	for i in 600:
		_frame(m)
		var c = m.chunks.cover
		var n := _bare(m)
		if c == null or not is_instance_valid(c) or not c.covering():
			bare += int(n > 0)
			most = maxi(most, n)
			if n == 0:
				break
	t.check(bare == 0, "second join: %d frames showed a screen without its trees (at most %d chunks)" % [bare, most])
	t.check(m.chunks.cover == null and _bare(m) == 0, "the cover went once the trees stood")
	for i in 30:
		_frame(m, 0.05)
	m._net_attached(_two(m), false)
	t.check(m.chunks.cover == null and _covers(m).is_empty(), "somebody else joins: no loading picture over the game")
	m._attach(m.new_sim(SEED_B, 0, -1, 2), true)
	t.check(m.chunks.cover == null and _covers(m).is_empty(), "a host alone on a baked planet: no loading picture")
	m.start_new_game(SEED_B, 0, -1, 2)
	t.check(m.chunks.cover == null and _covers(m).is_empty(), "single player on a baked planet: no loading picture")
	m.queue_free()
	Bake.reset()

## Lane join-hitch: her minimap was orange (the colours from before the art is measured) for some seconds after the
## loading picture had gone. A machine slow at the colours: they start over before every frame until the trees stand.
## On the second join, where the cover is up before any frame has run (on a small screen the swap frame does it all).
func scene_test_bio_flash_cover_waits_for_the_map_colours(t) -> void:
	var m = _main(t, "colours")
	Bake.reset()
	m._attach(_two(m), true)
	_until_swap(t, m)
	_until_down(m, m.chunks.cover)
	for i in 30:
		_frame(m, 0.05)
	m._attach(_two(m), true)
	var c = m.chunks.cover
	var start := _bare(m)
	t.check(c != null and is_instance_valid(c) and c.covering() and start > 0, "covered, the trees are not in yet (%d chunks)" % start)
	var resets := 0
	var n := 0
	while m.chunks.cover != null and n < 600:
		if _bare(m) > 0:
			MapView._pal_planet = null
			MapView._pal_avg.clear()
			MapView._pal_known.clear()
			resets += 1
		_frame(m)
		n += 1
	var waits: int = MapView._pal_todo.size() + MapView._pal_work.size()
	t.check(m.chunks.cover == null and _bare(m) == 0, "the cover went once the trees stood (%d frames, %d chunks missing)" % [n, _bare(m)])
	t.check(resets > 0, "the colours were still to come under the cover")
	t.check(MapView._pal_planet == Bake.current() and waits == 0, "the map has its colours when the cover goes (%d still waited)" % waits)
	MapView._pal_todo.clear()        # the planet was forgotten by hand above: leave no half-done row to the next test
	MapView._pal_work = []
	m.queue_free()
	Bake.reset()

func scene_test_bio_flash_gen2_cover_until_swap(t) -> void:
	var m = _main(t, "gen2")
	Bake.reset()
	m.start_new_game(SEED_A, 0, -1, 2)
	var r = m.chunks
	t.check(r.bake_pending(), "a gen 2 landing bakes on the workers")
	var c = r.cover
	t.check(c != null and is_instance_valid(c) and c.get_script() == LandingCover and _covers(m).size() == 1,
			"the landing call itself put the cover up (before any frame is drawn)")
	if c == null:
		m.queue_free()
		Bake.reset()
		return
	t.check(c.layer > m.hud.layer and c.layer > m.hud_colony.layer and c.layer > m.map_layer.layer and c.layer > m.night.layer,
			"the cover is above the world, the night grade, the map and every HUD (layer %d)" % c.layer)
	t.check(c.layer < m.title.layer and c.layer < m.sleep.layer, "... and under the title and the sleep dark")
	t.check(c.bg.mouse_filter == Control.MOUSE_FILTER_IGNORE and c.label.mouse_filter == Control.MOUSE_FILTER_IGNORE,
			"view only: the cover takes no clicks")
	_frame(m)
	t.check(m.world_root.visible and c.visible and c.covering() and is_equal_approx(c.bg.modulate.a, 1.0),
			"first world frame: the world runs under an opaque cover")
	var mid: Vector2 = c.bg.get_global_rect().get_center()
	t.check(c.bar.visible and c.bar.value >= 0.0 and c.bar.value <= 1.0 and absf(c.bar.get_global_rect().get_center().x - mid.x) < 2.0
			and c.bar.get_global_rect().position.y > mid.y and c.bar.mouse_filter == Control.MOUSE_FILTER_IGNORE, "the bar shows the bake, under the words")
	t.check(c.label.horizontal_alignment == HORIZONTAL_ALIGNMENT_CENTER and c.label.vertical_alignment == VERTICAL_ALIGNMENT_CENTER
			and c.label.get_theme_font_size("font_size") >= 2 * c.bar.get_theme_font_size("font_size"), "the words are big and in the middle")
	t.check(r.planet.gen1, "under it the renderer still draws the plains table (what the player used to see)")
	var tick0: int = m.sim.tick
	var fb: Array = _until_swap(t, m)
	t.check(not r.bake_pending() and not r.planet.gen1, "the bake swapped in (%d frames, %.0f ms)" % [fb[0], r.landing_wait_ms])
	t.check(fb[1] == 0, "every frame before the swap was covered (%d of %d bare)" % [fb[1], fb[0]])
	t.check(m.sim.tick > tick0 or fb[0] == 0, "the sim kept ticking under the cover (%d -> %d)" % [tick0, m.sim.tick])
	# lane join-hitch: the cover stays until the screen has its own trees; a small screen may have them all in the swap frame.
	var late := _bare(m)
	t.check(late == 0 or (r.cover == c and c.covering() and is_equal_approx(c.bg.modulate.a, 1.0)),
			"the swap frame is still covered (%d chunks not ready)" % late)
	var held: Array = _until_down(m, c) if c.covering() else [0, 0]
	t.check(held[1] == 0, "no uncovered frame with old or missing trees (%d of %d)" % [held[1], held[0]])
	t.check(r.cover == null and is_instance_valid(c) and c.fading and _bare(m) == 0, "the complete screen starts the fade (%d chunks not ready)" % _bare(m))
	t.check(c.bg.modulate.a < 1.0, "the fade is under way on that frame (alpha %.2f)" % c.bg.modulate.a)
	var n := 0
	while is_instance_valid(c) and not c.is_queued_for_deletion() and n < 60:
		m._process(0.016)
		c._process(0.016)
		n += 1
	t.check(n * 0.016 <= LandingCover.FADE_S + 0.05, "faded out in %.2f s (FADE_S %.2f)" % [n * 0.016, LandingCover.FADE_S])
	t.check(_covers(m).is_empty(), "no cover left once the biomes show")
	print("BIOFLASH gen 2 landing seed %d: %d covered frames, wait %.0f ms, swap %.1f ms, fade %d frames" % [
			SEED_A, fb[0], r.landing_wait_ms, r.landing_swap_ms, n])
	# A second gen 2 landing with another set (a new world / load in the same process) covers again.
	Bake.reset()
	m.start_new_game(SEED_B, 0, -1, 2)
	if r.bake_pending():
		t.check(r.cover != null and is_instance_valid(r.cover) and _covers(m).size() == 1, "second gen 2 landing: covered again")
		var prev_gen1: bool = r.planet.gen1
		fb = _until_swap(t, m)
		t.check(fb[1] == 0 and not r.bake_pending(), "second landing: every frame covered until its swap (%d frames, was gen1 table %s)" % [fb[0], prev_gen1])
	else:
		t.check(false, "second gen 2 landing should bake (Bake.reset ran)")
	m.queue_free()
	Bake.reset()

func scene_test_bio_flash_gen1_no_cover(t) -> void:
	var m = _main(t, "gen1")
	Bake.reset()
	m.start_new_game(SEED_A, 0, -1, 1)
	var r = m.chunks
	t.check(not r.bake_pending() and r.planet.gen1, "a gen 1 world needs no bake")
	t.check(r.cover == null and _covers(m).is_empty(), "gen 1: no cover at the landing")
	for i in 5:
		_frame(m)
	t.check(r.cover == null and _covers(m).is_empty() and m.world_root.visible, "gen 1: no cover on any frame, world shown")
	m.queue_free()
	Bake.reset()

func scene_test_bio_flash_cover_follows_world_visibility(t) -> void:
	var m = _main(t, "vis")
	Bake.reset()
	m.start_new_game(SEED_A, 0, -1, 2)
	var c = m.chunks.cover
	t.check(c != null and m.chunks.bake_pending(), "covered landing")
	if c == null:
		m.queue_free()
		Bake.reset()
		return
	m.title.visible = true
	_frame(m)
	t.check(not m.world_root.visible and not c.visible, "title up: world hidden, no cover over the title")
	m.title.visible = false
	_frame(m)
	t.check(m.world_root.visible and c.visible and c.covering(), "title gone: the cover is back over the world")
	m.chunks.drain_bake()
	t.check(not m.chunks.bake_pending() and c.fading and m.chunks.cover == null, "drain_bake (the swap) fades it")
	m.queue_free()
	Bake.reset()

func scene_test_bio_flash_cap_drops_cover(t) -> void:
	var m = _main(t, "cap")
	Bake.reset()
	var cap0: int = LandingCover.cap_ms
	var n0: int = LandingCover.timeouts
	LandingCover.cap_ms = 30
	m.start_new_game(SEED_A, 0, -1, 2)
	var r = m.chunks
	var c = r.cover
	t.check(c != null and r.bake_pending(), "covered landing")
	if c != null:
		OS.delay_msec(40)
		c._process(0.016)              # the cover's own frame only: the bake stays pending (no update_view swap)
		t.check(r.bake_pending() and c.timed_out and c.fading and LandingCover.timeouts == n0 + 1,
				"the cap dropped the cover while the bake was still pending")
		var k := 0
		while is_instance_valid(c) and not c.is_queued_for_deletion() and k < 60:
			c._process(0.016)
			k += 1
		t.check(_covers(m).is_empty(), "cover gone after the cap")
	r.drain_bake()
	t.check(not r.bake_pending() and not r.planet.gen1 and _covers(m).is_empty(), "the late swap still lands, no new cover")
	t.check(r._hold_t0 == 0, "no cover: no big build budgets either")
	LandingCover.cap_ms = cap0
	m.queue_free()
	Bake.reset()

## The MP guest's landing (a join / rejoin: main._attach(s, true), the path a snapshot takes) covers the same way.
func scene_test_bio_flash_mp_attach_covers(t) -> void:
	var m = _main(t, "mp")
	Bake.reset()
	m._attach(m.new_sim(SEED_B, 0, -1, 2), true)
	var r = m.chunks
	t.check(r.bake_pending() and r.cover != null and is_instance_valid(r.cover), "MP attach of a gen 2 world: covered")
	var fb: Array = _until_swap(t, m)
	t.check(fb[1] == 0 and not r.bake_pending() and not r.planet.gen1, "MP attach: every frame covered until the swap (%d frames)" % fb[0])
	m.queue_free()
	Bake.reset()

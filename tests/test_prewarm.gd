extends RefCounted
## Lane prewarm (2026-12-10) + prewarm2: game/prewarm.gd (under a cover: real Build mode, the world at Build's zoom and the map, drawn after a world
## loads, then put back), the badge's zoom over the map, the UI sounds for refused actions and Q, and the server this
## game started being stopped after Save & Quit to Title (window closed from the title, or another world started).
## Not testable headless: the shader compile itself (nothing is drawn on the headless display; tools/perf/
## cloud_spike.sh measures it on llvmpipe), the frame count (Engine.get_frames_drawn does not move here: step() is
## called by hand), the real window close notification and a real second process.

const Prewarm = preload("res://game/prewarm.gd")
const TallFade = preload("res://game/tall_fade.gd")
const Session = preload("res://net/session.gd")
const Contract = preload("res://ui/contract.gd")
const Defs = preload("res://sim/defs.gd")
const WorldLock = preload("res://game/world_lock.gd")
const ServerMain = preload("res://game/server_main.gd")
const App = preload("res://tests/test_server_app.gd")
const BioFlash = preload("res://tests/test_bio_flash.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const LandingCover = preload("res://game/landing_cover.gd")

func _main(t, tag: String):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "prewarm_saves_%s/" % tag
	m.worlds_dir = t.tmp_dir + "prewarm_worlds_%s/" % tag
	t.root.add_child(m)
	m.settings.path = t.tmp_dir + "prewarm_%s.cfg" % tag
	return m

static func _tone() -> AudioStreamWAV:
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = 22050
	var d := PackedByteArray()
	d.resize(22050 * 2)
	w.data = d
	return w

static func _quiet(m) -> void:
	for p in m.sfx.all_players():
		p.stop()
	m.sfx._last_ms.clear()

static func _start(m):
	Prewarm.done = false
	Prewarm.force = true
	var n0: int = m.get_child_count()
	m.prewarm()
	Prewarm.force = false
	return m.get_child(m.get_child_count() - 1) if m.get_child_count() > n0 else null

func scene_test_prewarm_shows_both_screens_then_restores(t) -> void:
	var m = _main(t, "show")
	var bm = m.build_mode
	var root: Control = bm.ui.get_child(0)
	var z0: float = m.zoom
	t.check(not bm.ui.visible and not m.map_view.visible, "before: no Build screen, no map")
	Prewarm.done = false
	t.check(not Prewarm.wanted(), "never on the headless display unless forced")
	var p = _start(m)
	t.check(p != null and p.get_script() == Prewarm, "main.prewarm() added the Prewarm node")
	if p == null:
		m.queue_free()
		return
	t.check(p.cover != null and p.cover.layer == Prewarm.COVER_LAYER and p.cover.get_child_count() == 1, "a full-screen cover over everything")
	t.check(p.cover.layer > m.title.layer and p.cover.layer > bm.ui.layer and p.cover.layer > m.map_layer.layer, "the cover is above the title, Build and the map")
	t.check((p.cover.get_child(0) as Control).mouse_filter == Control.MOUSE_FILTER_STOP, "the cover eats clicks")
	t.check(bm.is_active() and p._own_build and bm.ui.visible and is_equal_approx(root.modulate.a, 1.0), "stage 0: real Build mode (screen + world preview) at full alpha under the cover")
	t.check(not bm.is_processing_input(), "stage 0: Build's input is off under the cover")
	t.check(bm._z_t >= 1.0 and is_equal_approx(m.zoom, z0) and not m.map_view.visible, "stage 0: its enter glide held: the hero zoom, no map")
	t.check(not Prewarm.wanted(), "once per process")
	bm.camera_px(m.render_px, 0.5)   # (a long first frame: the held glide must not move the zoom)
	t.check(is_equal_approx(m.zoom, z0), "the held glide stays put (%s)" % m.zoom)
	p.step()
	t.check(p.stage == 1 and is_equal_approx(m.zoom, Prewarm.MID_ZOOM) and bm.is_active() and not m.chunks.offscreen and not m.chunks.far, "stage 1: Build at %sx, the ground straight on the screen" % Prewarm.MID_ZOOM)
	p.step()
	t.check(p.stage == 2 and is_equal_approx(m.zoom, Prewarm.FAR_ZOOM) and bm.is_active(), "stage 2: Build at %sx (its enter zoom)" % Prewarm.FAR_ZOOM)
	t.check(m.world_root.texture_filter == CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS, "stage 2: mipmapped")
	t.check(bm.ui.visible, "stage 2: Build screen still up")
	p.step()
	t.check(p.stage == 3 and not bm.is_active() and not p._own_build and is_equal_approx(m.zoom, z0), "stage 3: Build left, the zoom is back (%s)" % m.zoom)
	t.check(not bm.ui.visible and is_equal_approx(root.modulate.a, 1.0), "stage 3: Build screen hidden (full alpha)")
	t.check(not bm.steering(), "stage 3: no glide home left running")
	t.check(m.map_view.visible and is_equal_approx(m.map_view.modulate.a, 1.0) and m.map_view.sim == m.sim, "stage 3: this world's map at full alpha")
	t.check(not m.world_root.visible, "stage 3: the world hidden under the map, as a real open")
	m._process(0.016)
	t.check(not m.world_root.visible and not m._world_under_map, "main keeps the world hidden under the map")
	var n := 0
	while p.stage != Prewarm.DONE_STAGE and n < Prewarm.MAP_MAX + 2:
		p.step()
		n += 1
	t.check(p.stage == Prewarm.DONE_STAGE and n >= Prewarm.MAP_MIN and n <= Prewarm.MAP_MAX, "done after %d map frames" % n)
	t.check(not m.map_view.visible and is_equal_approx(m.map_view.modulate.a, 1.0), "map put back (closed, full alpha)")
	t.check(m.world_root.visible and not m._world_under_map, "world shown, no slide state left")
	t.check(p.cover == null and is_equal_approx(m.zoom, z0), "cover gone, hero view as before")
	p.queue_free()
	Prewarm.done = false
	m.queue_free()

## The see-through fade of tall art (pads with a rocket, ships, tall buildings) is drawn once under the cover, in the state
## a landing draws it: nearest filter, a mipmapped texture that is no power of two. Then nothing of it is left.
func scene_test_prewarm_draws_the_tall_fade(t) -> void:
	var m = _main(t, "fade")
	var p = _start(m)
	if p == null:
		t.check(false, "no Prewarm node")
		m.queue_free()
		return
	t.check(_fades(p).is_empty(), "stage 0: not yet")
	p.step()
	t.check(_fades(p).is_empty(), "stage 1: not yet (Build's own pictures are drawn)")
	p.step()
	var f := _fades(p)
	t.check(p.stage == 2 and f.size() == 1, "stage 2: one piece with the tall fade shader (%d)" % f.size())
	if f.size() == 1:
		var sp: Sprite2D = f[0]
		var im: Image = sp.texture.get_image()
		t.check(sp.is_visible_in_tree() and m.world_root.is_ancestor_of(sp), "it stands in the world, where a rocket does")
		t.check(sp.texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST, "nearest filter, as at the landing's zoom")
		t.check(im.has_mipmaps() and (im.get_width() & (im.get_width() - 1)) != 0, "a texture like a pad's: mipmaps, no power of two")
		var a: float = (sp.get_parent() as CanvasItem).modulate.a
		t.check(a > 0.0 and a < 0.06 and p.cover != null, "near-transparent and under the cover (%s)" % a)
		p.step()
		t.check(p.stage == 3 and p.cover != null and not sp.is_visible_in_tree() and sp.get_parent().is_queued_for_deletion(), "gone before the next picture, the cover still up")
		t.check(_fades(p).is_empty(), "none left")
	while p.stage != Prewarm.DONE_STAGE:
		p.step()
	p.queue_free()
	Prewarm.done = false
	m.queue_free()

static func _fades(p) -> Array:
	var out := []
	for r in p._swatch:
		for c in r.get_children():
			if c is Sprite2D and c.material is ShaderMaterial and c.material.shader == TallFade.SHADER:
				out.append(c)
	return out

func scene_test_prewarm_draws_the_dusk_mask(t) -> void:
	var m = _main(t, "dusk")
	var p = _start(m)
	if p == null:
		t.check(false, "no Prewarm node")
		m.queue_free()
		return
	var live: ShaderMaterial = m.night.mat
	var before = live.get_shader_parameter("key_mask")
	t.check(m.night.get_node_or_null("PrewarmGrade") == null, "stage 0: no dusk patch")
	p.step()
	p.step()
	var pieces := []
	for r in p._swatch:
		for c in r.get_children():
			if c is ColorRect and c.material is ShaderMaterial and c.material.shader == live.shader:
				pieces.append(c)
	t.check(p.stage == 2 and pieces.size() == 1, "stage 2: one patch with the night shader (%d)" % pieces.size())
	if pieces.size() == 1:
		var patch: ColorRect = pieces[0]
		var mat: ShaderMaterial = patch.material
		var mask: Texture2D = mat.get_shader_parameter("key_mask")
		t.check(patch.is_visible_in_tree() and m.night.is_ancestor_of(patch) and patch.size == Vector2.ONE * Prewarm.SWATCH_PX, "a few pixels in the night layer")
		t.check(mat != live and mat.get_shader_parameter("keyed_on") == 1 and mat.get_shader_parameter("darkness") > 0.006, "dusk on its own material")
		t.check(patch.texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST and mask != null, "nearest with a mask")
		if mask != null:
			var im := mask.get_image()
			var w := im.get_width()
			var h := im.get_height()
			t.check(im.get_format() == Image.FORMAT_L8 and not im.has_mipmaps() and (w & (w - 1)) == 0 and (h & (h - 1)) != 0, "like the 2x light mask")
		var a: float = (patch.get_parent() as CanvasItem).modulate.a
		t.check(a > 0.0 and a < 0.06 and p.cover.layer > m.night.layer, "dimmed under the cover")
		p.step()
		t.check(p.stage == 3 and p.cover != null and not patch.is_visible_in_tree() and patch.get_parent().is_queued_for_deletion(), "gone before the map draws")
	t.check(live.get_shader_parameter("key_mask") == before, "the real mask is untouched")
	while p.stage != Prewarm.DONE_STAGE:
		p.step()
	p.queue_free()
	Prewarm.done = false
	m.queue_free()

func scene_test_prewarm_player_open_wins(t) -> void:
	var m = _main(t, "player")
	var z0: float = m.zoom
	var p = _start(m)
	if p == null:
		t.check(false, "no Prewarm node")
		m.queue_free()
		return
	m.open_map()   # the player's M inside the prewarm frames
	p.step()
	t.check(is_equal_approx(m.zoom, z0), "the camera stays put while the player's map is up")
	p.step()
	p.step()
	p.step()
	t.check(m.map_view.visible, "the player's map stays open")
	p.step()
	t.check(p.stage == Prewarm.DONE_STAGE and m.map_view.visible, "done: the restore leaves the player's map open")
	m.close_map()
	# the player presses B on one of the frames: this node's Build mode goes (with its glide home), nothing re-enters it
	var pb = _start(m)
	if pb != null:
		t.check(m.build_mode.is_active() and pb._own_build, "the warm-up's Build mode is on")
		pb.step()
		pb.step()   # Build at FAR_ZOOM
		m.build_mode.leave()   # the player's B / Esc: a glide home
		pb.step()
		t.check(not m.build_mode.is_active(), "the player's leave stands")
		pb.finish()
		for i in 5:
			m.build_mode.camera_px(m.render_px, 1.0)   # the glide ends
		t.check(is_equal_approx(m.zoom, z0), "the glide home lands on the player's zoom (%s)" % m.zoom)
		t.check(not m.map_view.visible and m.world_root.visible, "the warm-up's map closed")
		pb.queue_free()
	# the player enters Build on the map frames: their Build closes the warm-up's map; screen and camera stay
	var p1 = _start(m)
	if p1 != null:
		p1.step()
		p1.step()
		p1.step()   # Build left, the map up
		m.build_mode.enter()
		var active: bool = m.build_mode.is_active()
		p1.finish()
		t.check(active and m.build_mode.is_active() and m.build_mode.ui.visible, "the player's Build screen stays up")
		t.check(not m.map_view.visible, "their Build closed the warm-up's map")
		m.build_mode.leave(true)
		t.check(is_equal_approx(m.zoom, z0), "leaving Build goes back to the player's zoom, not the warm-up's (%s)" % m.zoom)
		p1.queue_free()
	# freed early (a quit inside the frames, Build still on at FAR_ZOOM): _exit_tree restores
	var p2 = _start(m)
	if p2 != null:
		var root: Control = m.build_mode.ui.get_child(0)
		p2.step()
		p2.step()
		m.remove_child(p2)
		p2.free()
		t.check(not m.build_mode.is_active() and not m.build_mode.ui.visible and is_equal_approx(root.modulate.a, 1.0), "freed early: Build mode left, screen hidden")
		t.check(not m.map_view.visible and is_equal_approx(m.map_view.modulate.a, 1.0), "freed early: no map")
		t.check(is_equal_approx(m.zoom, z0), "freed early: zoom put back (%s)" % m.zoom)
	Prewarm.done = false
	m.queue_free()

func scene_test_prewarm_badge_zoom_over_map(t) -> void:
	var m = _main(t, "badge")
	t.check(is_equal_approx(m.badge_zoom(), float(m.zoom)), "world: the camera zoom (%s)" % m.zoom)
	m.open_map()
	m._update_hud()
	var mz: float = m.map_view.zoom_readout()
	t.check(is_equal_approx(m.badge_zoom(), mz), "map up: the map's zoom %s (world %s)" % [mz, m.zoom])
	t.check(m.status_text(false, 1, m.badge_zoom()).ends_with("Zoom 3x"), "the map opens at 3 px per tile: 'Zoom 3x'")
	m.map_view.zoom_at(m.map_view.size * 0.5, -1)
	t.check(is_equal_approx(m.badge_zoom(), m.map_view.ppt) and m.badge_zoom() < mz, "map zoomed out: the badge follows")
	m.close_map()
	t.check(is_equal_approx(m.badge_zoom(), float(m.zoom)), "map closed: the world zoom again")
	m.queue_free()

static func _key(k: Key, down: bool) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = down
	return e

static func _tap(t, k: Key) -> void:
	t.root.push_input(_key(k, true))
	t.root.push_input(_key(k, false))

## Lane prewarm3: under the cover the player's menu, mode and camera keys do nothing unseen, so finish() leaves
## nothing half-open; once the cover is gone the same keys work again. The quiet label shows after LABEL_MS.
func scene_test_prewarm_swallows_keys_under_cover(t) -> void:
	var m = _main(t, "keys")
	var z0: float = m.zoom
	var p = _start(m)
	if p == null:
		t.check(false, "no Prewarm node")
		m.queue_free()
		return
	t.check(p.label == null, "no label on a fresh cover")
	_tap(t, KEY_B)
	_tap(t, KEY_V)
	t.check(m.build_mode.is_active() and p._own_build and not m.command.is_active(), "stage 0: B / V under the cover change nothing")
	p._t0 -= Prewarm.LABEL_MS + 50    # the cover has been up longer than LABEL_MS
	p._process(0.016)
	t.check(p.label != null and p.cover != null and p.label.get_parent() == p.cover, "the label shows once the cover is LABEL_MS old")
	if p.label != null:
		t.check(p.label.text == Prewarm.LABEL_TEXT and p.label.mouse_filter == Control.MOUSE_FILTER_IGNORE, "'%s', clicks go to the still" % p.label.text)
	while p.stage < 3:
		p.step()
	t.check(p._map and m.map_view.visible, "the warm-up's map is up")
	var slot0: int = m.menus.open_slot()
	var ppt0: float = m.map_view.ppt
	for k in [KEY_M, KEY_ESCAPE, KEY_TAB, KEY_1, KEY_2, KEY_5, KEY_V, KEY_G, KEY_R, KEY_P, KEY_E, KEY_T, KEY_F1, KEY_F5, KEY_EQUAL]:
		_tap(t, k)
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	wheel.position = Vector2(200, 200)
	t.root.push_input(wheel)
	t.check(m.map_view.visible and m.menus.open_slot() == slot0, "the map stays the warm-up's own (slot %d -> %d)" % [slot0, m.menus.open_slot()])
	t.check(not m.build_mode.is_active() and not m.command.is_active() and not m.console.is_open() and not m.hud.menu_open(), "no Build, command mode, console or pause menu opened")
	t.check(not m.hud_hidden and is_equal_approx(m.map_view.ppt, ppt0), "no HUD toggle, no map zoom")
	p.finish()
	t.check(p.cover == null and p.label == null, "finish: cover and label gone")
	t.check(not m.map_view.visible and m.menus.open_slot() == -1 and not m.build_mode.is_active() and m.world_root.visible, "finish: nothing left half-open")
	t.check(is_equal_approx(m.zoom, z0) and not m.command.is_active(), "finish: the hero view as before (%s)" % m.zoom)
	_tap(t, KEY_M)
	t.check(m.map_view.visible, "after the cover: M opens the map again")
	m.close_map()
	p.queue_free()
	Prewarm.done = false
	m.queue_free()

## Lane small-4: a new planet's land is painted on the workers for some seconds, and until then the view draws stand-in
## plains. Warming those left the player's first Build press to draw the real land for the first time (1.35 s).
func scene_test_prewarm_waits_for_the_planets_land(t) -> void:
	var m = _main(t, "land")
	Bake.reset()
	m.start_new_game(77, 0, -1, 2)
	var z0: float = m.zoom
	var p = _start(m)
	t.check(p != null and m.chunks.bake_pending() and m.chunks.planet.gen1, "the land is not in yet, the view has the stand-in plains")
	if p == null:
		m.queue_free()
		return
	# everything but the land, while the land is being painted
	t.check(m.build_mode.is_active() and p._own_build and p.get("_land_off") == true and p.get("_world_off") == false, "the Build screen is warmed meanwhile, without the stand-in land")
	for k in [KEY_B, KEY_V, KEY_M]:
		_tap(t, k)
	t.check(m.build_mode.is_active() and not m.command.is_active() and not m.map_view.visible, "the cover takes the keys")
	p.step()
	t.check(p.stage == 2 and m.zoom < 1.0 and p.get("_land_off") == true, "... at the far zoom too")
	p.step()
	t.check(p.stage == 3 and m.map_view.visible and is_equal_approx(m.zoom, z0), "... then the map")
	var n := 0
	while p.stage == 3 and n < 20:
		p.step()
		n += 1
	t.check(p.stage == Prewarm.WAIT and p.get("_land_off") == true and p.get("_world_off") == true and p.cover != null, "then it waits for the land, still covered (%d)" % n)
	t.check(not m.map_view.visible and not m.build_mode.is_active() and is_equal_approx(m.zoom, z0), "... with nothing left open")
	var early := 0
	var late := 0
	var frames := 0
	var t0 := Time.get_ticks_msec()
	while p.stage == Prewarm.WAIT and Time.get_ticks_msec() - t0 < 30000:
		p._process(0.016)
		if p.stage != Prewarm.WAIT:
			break
		if frames == 0:
			for k in [KEY_B, KEY_V, KEY_M]:
				_tap(t, k)
			t.check(not m.build_mode.is_active() and not m.command.is_active() and not m.map_view.visible, "the wait takes the keys too")
			p._t0 -= Prewarm.LABEL_MS + 50
		BioFlash._frame(m)
		frames += 1
		early += int(not is_equal_approx(m.zoom, z0))
		late += int(p.cover == null)
		OS.delay_msec(5)
	t.check(p.stage == Prewarm.LAND_HERO, "then the land has its turn (%d frames)" % frames)
	t.check(not m.chunks.bake_pending() and not m.chunks.planet.gen1, "it is the planet's own land, not the stand-in")
	t.check(BioFlash._bare(m) == 0, "... with every piece of ground and every tree on the screen")
	t.check(frames > 0 and early == 0 and late == 0, "the cover stayed up and the camera stayed put while it waited (%d, %d)" % [early, late])
	t.check(p.get("bar") != null and p.bar.visible and is_equal_approx(p.bar.value, 1.0), "the loading bar is on the cover, and full")
	t.check(p.get("_land_off") == false and p.get("_world_off") == false, "the land is drawn again")
	var zooms := [m.zoom]
	n = 0
	while p.cover != null and n < 20:
		p.step()
		if not is_equal_approx(m.zoom, zooms[-1]):
			zooms.append(m.zoom)
		n += 1
	t.check(zooms.size() == 4 and zooms[0] >= 1.5 and zooms[1] >= 1.0 and zooms[1] < 1.5 and zooms[2] < 1.0 and is_equal_approx(zooms[3], z0), "the land is drawn once in each of its three ways, then the zoom is back %s" % [zooms])
	var c = m.chunks.cover
	t.check(c != null and is_instance_valid(c) and c.covering(), "the landing cover takes over without a gap")
	t.check(not m.map_view.visible and not m.build_mode.is_active() and not m.command.is_active() and m.menus.open_slot() == -1 and m.world_root.visible, "nothing is left open")
	for i in 60:
		BioFlash._frame(m, 0.05)
	t.check(BioFlash._covers(m).is_empty(), "... and fades away")
	p.queue_free()
	# the host leaves while a friend's land is still on its way: the title is not kept under the cover
	Bake.reset()
	m.start_new_game(424242, 0, -1, 2)
	var p1 = _start(m)
	t.check(m.chunks.bake_pending() and p1 != null and p1.cover != null, "a second landing waits")
	m.quit_to_title()
	if p1 != null:
		p1._process(0.016)
		t.check(p1.cover == null and p1.is_queued_for_deletion() and not Prewarm.done, "back at the title: the cover is gone, and the next world still warms up")
	Prewarm.done = false
	m.queue_free()
	Bake.reset()

## Lane save-safe: the landing cover's time cap ends while the land is still being painted. The land's frames used to run on the
## stand-in plains then, and the process counted as warm for good. Now they wait for the next world to open.
func scene_test_prewarm_waits_past_the_covers_time_cap(t) -> void:
	var cap: int = LandingCover.cap_ms
	var m = _main(t, "cap")
	Bake.reset()
	m.start_new_game(77, 0, -1, 2)
	var z0: float = m.zoom
	var p = _to_the_cap(t, m)
	t.check(m.chunks.bake_pending() and m.chunks.planet.gen1, "the cap came before the land")
	t.check(p.cover == null and p.is_queued_for_deletion() and is_equal_approx(m.zoom, z0), "the world is shown (stage %d, zoom %s)" % [p.stage, m.zoom])
	t.check(p.get("_land_off") == false and p.get("_world_off") == false and not m.build_mode.is_active(), "... all of it, with nothing left open")
	# he plays now: no cover comes back when the land is in, and a key he presses in those frames is his
	BioFlash._until_swap(t, m)
	var up := 0
	for i in 5:
		if is_instance_valid(p):
			p._process(0.016)
			up += int(p.cover != null)
	t.check(not m.chunks.planet.gen1 and up == 0 and is_equal_approx(m.zoom, z0), "the land comes in under his eyes, without a cover (%d frames with one)" % up)
	m._held.clear()
	t.root.push_input(_key(KEY_W, true))
	t.check(m._held.has(KEY_W), "W pressed then walks")
	t.root.push_input(_key(KEY_W, false))
	t.check(Prewarm.done and not Prewarm.ground_done, "Build is warm, the land is not")
	if is_instance_valid(p):
		p.queue_free()
	Bake.reset()
	m.start_new_game(77, 0, -1, 2)
	Prewarm.force = true
	t.check(Prewarm.wanted(), "the next world warms the land")
	m.prewarm()
	Prewarm.force = false
	p = m.get_child(m.get_child_count() - 1)
	t.check(p.get("stage") == Prewarm.WAIT and not m.build_mode.is_active(), "... and only that")
	p.finish()
	p.queue_free()
	LandingCover.cap_ms = cap
	Prewarm.done = false
	m.queue_free()
	Bake.reset()

## Lane small-8: a stage whose frame is never drawn had no time limit: the cover stayed and took every key. After the landing
## cover's time the world is shown as it is, and what was not warmed is warmed when the next one opens.
func scene_test_prewarm_no_frame_drawn_has_a_time_cap(t) -> void:
	for land in [false, true]:
		var m = _main(t, "nodraw_%s" % land)
		Bake.reset()
		m.start_new_game(77, 0, -1, 2)
		BioFlash._until_swap(t, m)
		BioFlash._until_down(m, m.chunks.cover)
		var z0: float = m.zoom
		Prewarm.done = land                       # (true: only the land is left)
		Prewarm.ground_done = false
		Prewarm.force = true
		m.prewarm()
		Prewarm.force = false
		var p = m.get_child(m.get_child_count() - 1)
		p.step()
		t.check(p.stage == (Prewarm.LAND_MID if land else 1) and not is_equal_approx(m.zoom, z0), "stage %d, zoom %s" % [p.stage, m.zoom])
		p._process(0.016)
		t.check(p.cover != null and not p.is_queued_for_deletion(), "stage %d: it waits for its frame" % p.stage)
		var at: int = p.stage
		LandingCover.cap_ms = 0
		p._process(0.016)
		LandingCover.cap_ms = LandingCover.CAP_MS
		t.check(p.cover == null and p.is_queued_for_deletion(), "stage %d: the cover stays though nothing is drawn" % at)
		t.check(is_equal_approx(m.zoom, z0) and not m.build_mode.is_active() and not m.map_view.visible, "stage %d: the world as it was" % at)
		t.check(Prewarm.done == land and not Prewarm.ground_done, "stage %d: the next world warms the rest (%s, %s)" % [at, Prewarm.done, Prewarm.ground_done])
		Prewarm.done = false
		m.queue_free()
		Bake.reset()

## A prewarm that waits for the land when the landing cover reaches its time cap.
static func _to_the_cap(t, m):
	var p = _start(m)
	var n := 0
	while p.stage != Prewarm.WAIT and n < 20:
		p.step()
		n += 1
	t.check(p.stage == Prewarm.WAIT and m.chunks.cover != null, "it waits for the land")
	LandingCover.cap_ms = 0
	m.chunks.cover._process(0.016)
	LandingCover.cap_ms = LandingCover.CAP_MS
	p._process(0.016)
	return p

## The same wait for a guest: his world comes in through _net_attached, with a landing of its own.
func scene_test_prewarm_waits_for_a_guest_too(t) -> void:
	var m = _main(t, "guest")
	Bake.reset()
	Prewarm.done = false
	Prewarm.force = true
	m._net_attached(BioFlash._two(m), true)
	Prewarm.force = false
	var p = m.get_node_or_null("Prewarm")
	t.check(p != null and m.chunks.bake_pending(), "a guest's first world warms up as well")
	if p != null:
		var n := 0
		while p.stage != Prewarm.WAIT and n < 20:
			p.step()
			n += 1
		p._process(0.016)
		t.check(p.stage == Prewarm.WAIT and p.cover != null and not m.build_mode.is_active(), "... and waits for the land")
		BioFlash._until_swap(t, m)
		BioFlash._until_down(m, m.chunks.cover)
		p._process(0.016)
		t.check(p.stage == Prewarm.LAND_HERO and p.get("_land_off") == false and not m.chunks.planet.gen1, "... then his planet's own land")
		p.finish()
		t.check(not m.build_mode.is_active() and m.world_root.visible, "nothing left open")
		p.queue_free()
	Prewarm.done = false
	m.queue_free()
	Bake.reset()

func scene_test_prewarm_ui_sounds(t) -> void:
	var m = _main(t, "sfx")
	for id: String in ["ui_click", "ui_deny"]:
		m.sfx._streams[id] = _tone()
	m.set_hand("campfire")
	_quiet(m)
	var n0: int = m.sfx.played
	m.stow_hand()
	t.check(m.sfx.played == n0 + 1 and m.sfx.last_id == "ui_click", "Q stows the building: a click (%s)" % m.sfx.last_id)
	_quiet(m)
	m.stow_hand()
	t.check(m.sfx.played == n0 + 1, "Q with an empty hand: silent")
	var locked := -1
	for i in m.menus.entries.size():
		if not m.menus.is_unlocked(i):
			locked = i
			break
	if locked >= 0:
		_quiet(m)
		m.press_menu(locked)
		t.check(m.sfx.last_id == "ui_deny", "a locked menu key: deny (%s)" % m.sfx.last_id)
	_quiet(m)
	m.take_screenshot()   # headless: "Screenshot needs a window"
	t.check(m.sfx.last_id == "ui_deny", "a refused screenshot: deny (%s)" % m.sfx.last_id)
	m.queue_free()

## Run as server, play, Save & Quit to Title (the session closes), then `leave` (close the window from the title, or
## start another world): the server this game started saves and exits 0.
func _server_left(t, tag: String, leave: Callable) -> void:
	WorldLock.own_pid = 0
	var was: int = Session.mp_ui
	Session.mp_ui = 1
	var dir: String = App._tmp(t) + "prewarm_srv_%s/" % tag
	var m = App._game(t, dir)
	var id := String(m.world_store.create_world("Prewarm " + tag, 7533, Defs.Difficulty.CHILL, "").get("id", ""))
	var holder: Array = []
	m.server_spawn = func(_exe: String, args: Array) -> int:
		holder.append(App._server(t, dir, args.slice(args.find("--") + 1)))
		return 778
	var quits: Array = []
	m.game_quit = func() -> void: quits.append(1)
	m.title.show_page("multiplayer")
	m.title.select_host(id)
	m.title.server_selected()
	m.title._join_name.text = "Hosty"
	m.title._name_changed("Hosty")
	m.title.names_continue()
	if holder.size() != 1 or holder[0].server == null or holder[0].server.net == null:
		t.check(false, "%s: the server did not start" % tag)
		for x in holder:
			App._drop_server(t, x)
		App._end(m, was)
		return
	var srv = holder[0].server
	srv.net.log_lines = false
	srv.net.ls.pace = false
	if m.net != null:
		m.net.log_lines = false
	App._pump(func(): return [srv.net, m.net], func(): return m.playing or m._srv_pid == 0, 15000)
	t.check(m.playing and m._srv_own == 778, "%s: playing on the server it started" % tag)
	if m.playing:
		m.quit_to_title()
		t.check(not m.playing and m.net == null, "%s: Save & Quit to Title closed the session" % tag)
		t.check(not m._stop_own_server(), "%s: no session left to ask through (the old gap)" % tag)
		t.check(srv.state != "done", "%s: the server still runs" % tag)
		leave.call(m)
		t.check(m._stopper != null, "%s: a stop is under way" % tag)
		App._pump(func(): return [srv.net, m._stopper], func(): return srv.state == "done" and m._stopper == null, 10000,
			func(): srv._process(0.0); m._stop_watch())
		t.check(srv.state == "done" and srv.exit_code == ServerMain.EXIT_OK and srv.save_error == "",
			"%s: the server saved and quit 0 (state %s, exit %d)" % [tag, srv.state, srv.exit_code])
		t.check(m._srv_own == 0 and m._stopper == null, "%s: nothing left to stop" % tag)
		t.check(WorldLock.read(m.world_store.world_dir(id)).is_empty(), "%s: the server let the world go" % tag)
		if tag == "close":
			t.check(quits.size() == 1, "%s: the game quit once the stop went out (%d)" % [tag, quits.size()])
		else:
			t.check(quits.is_empty(), "%s: another world never quits the game" % tag)
	App._drop_server(t, holder[0])
	App._end(m, was)

func scene_test_prewarm_title_close_stops_own_server(t) -> void:
	_server_left(t, "close", func(m) -> void:
		m._leave_on_close()   # v021-mp-menu: it asks first ("... is still running as a server")
		t.check(m.mp_confirm.is_open() and m.mp_confirm.yes_btn.text == "Stop it",
			"close: asks Stop it / Keep it running first ('%s')" % m.mp_confirm.title_label.text)
		t.check(m._stopper == null, "close: nothing stopped before the answer")
		m.mp_confirm.yes_btn.pressed.emit())

func scene_test_prewarm_other_world_stops_own_server(t) -> void:
	_server_left(t, "other", func(m) -> void:
		m._stop_other_server(m._srv_own_world)   # the same world: joined again, never stopped
		t.check(m._stopper == null, "other: the same world does not stop it")
		var id2 := String(m.world_store.create_world("Prewarm other 2", 7534, Defs.Difficulty.CHILL, "").get("id", ""))
		m._on_new_world(id2))

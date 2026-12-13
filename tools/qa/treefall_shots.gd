extends SceneTree
## Lane v021-treefall2: a chopped tree falls, lands and hands over to its lying trunk with nothing of it on the
## ground before the landing, through the REAL play path: the hero is teleported next to a lone tree and the tree is
## chopped by the player's own gather command (main._enq(Commands.gather(...))), worked and felled inside main's
## normal sim.step. No direct hero_harvest, no debug_work.
##   --mode=base   (boot world gen 1): base trees (tree/*), falling E then W
##   --mode=bio    (--worldgen=2):     biome trees (bio/<key>/*) of up to 3 biomes, falling S, N, then W
## The last look of each mode lets the hero carry on as in play (buck the trunk into logs, pick them up); the others
## stop the hero right after the felling (a player letting go), so the lying trunk stays to be looked at.
## Shots per look (each frame grabbed right after it was drawn, so the image and the checked state are one frame):
##   NN_standing, NN_hit (first chop impact), NN_chop, NN_fall_000 (the felling frame), NN_fall_<ms> every ~70 ms of
##   the fall, NN_land_<ms> (the frame break_fx.felled fired: the last fall frame), NN_after_1f / _2f (the pile has
##   taken over), NN_after_150ms / 400ms / 1000ms.
## Every shot is saved as "<mode>_<tag>_NN_<label>.png": a 400x300 crop centred on main.tile_to_screen(tree), x2
## nearest; key frames also as "..._full.png" (1280x720); and "<mode>_<tag>_sheet.png" holds all crops of a look in
## order (5 per row) to read a look at a glance.
## Asserts (the trunk pile's draw decisions are watched through ground_items.hide_trunk, which _pile_draws asks for
## every TRUNK / LOGS pile at chunk build):
##   - every chunk build that met the felled tree's pile before the landing hid it (there must be at least one: the
##     felling frame's), so nothing of the fallen tree shows on the ground until it lands
##   - the pile is drawn (a TRUNK) in a build after the landing, no later than the frame after it
##   - the falling tree exists on every frame from the felling to the landing (no frame where the tree vanishes)
## Logs "TREEFALL LOOK", "TREEFALL SHOT", "TREEFALL ASSERT", then "TREEFALL PASS OK <mode> looks=N" or
## "TREEFALL PASS FAIL <mode> ...". tools/qa/cloud_treefall_shots.sh runs both modes and prints "TREEFALL GATE OK".
## Usage: <godot> --path . --resolution 1280x720 -s tools/qa/treefall_shots.gd -- --no-title [--worldgen=2] --seed=S --mode=base|bio --out=DIR

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const BiomeBake = preload("res://game/art/biome_bake.gd")
const Hauling = preload("res://sim/hauling.gd")
const T = Defs.Terrain
const CROP := Vector2i(400, 300)
## fall side -> the hero's chop tile offset from the tree (the sim lays the trunk away from the chopper's tile)
const SIDES := {"E": Vector2i(-1, 0), "W": Vector2i(1, 0), "S": Vector2i(0, -1), "N": Vector2i(0, 1)}
const FULL := ["standing", "hit", "fall_000", "after_1f", "after_1000ms"]

var main
var out := "shots"
var mode := "base"
var _shots := 0
var _fails: Array[String] = []
var _watch := Vector2i(-1000000, 0)   # the tree under test (wrapped)
var _landed := {}                      # tile -> Engine frame break_fx.felled fired for it
var _hide_log: Array = []              # [frame, hidden, landed, pile kind] per hide_trunk call on _watch
var _orig_hide := Callable()           # main's hook (break_fx.owns_tree)
var _cells: Array = []                 # this look's crops (sheet)
var _fulls: Array = []                 # [name, Image] key frames, saved after the look

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--mode="):
			mode = a.substr(7)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func _wait(s: float) -> void:
	await create_timer(s).timeout

func _run() -> void:
	await _wait(3.0)
	var sim = main.sim
	main.mouse_override = Vector2(-4000, -4000)
	var ll = main.get("landing_laws")
	if ll != null and ll.is_open():
		ll.close()
	for i in 80:
		var p = BiomeBake.current()
		if p != null and (p.gen1 or sim.world.gen_ver < 2 or p.baked.size() > 0) and main.chunks.get("_bake") == null:
			break
		await _wait(0.5)
	print("TREEFALL mode %s gen %d seed %s" % [mode, sim.world.gen_ver, sim.seed])
	# watch the trunk pile's draw decisions (main.gd HOOK breakfx: ground_items.hide_trunk -> break_fx.owns_tree)
	_orig_hide = main.ground_items.hide_trunk
	if not _orig_hide.is_valid():
		_fails.append("ground_items.hide_trunk is not hooked")
	main.ground_items.hide_trunk = _hide
	main.break_fx.felled.connect(_on_felled)
	var sides: Array = ["E", "W"] if mode == "base" else ["S", "N", "W"]
	var looks := _find(sim, sides)
	var done := 0
	for i in looks.size():
		if await _look(sim, "abc"[i], looks[i], i == looks.size() - 1):
			done += 1
	var need := 1 if mode == "base" else 2
	if done < need:
		_fails.append("%d looks done, need %d" % [done, need])
	print("TREEFALL SHOTS %d" % _shots)
	if _fails.is_empty():
		print("TREEFALL PASS OK %s looks=%d" % [mode, done])
	else:
		print("TREEFALL PASS FAIL %s: %s" % [mode, "; ".join(PackedStringArray(_fails))])
	quit()

## [tile, sprite, side] per look: base mode = tree/* trees, bio mode = bio/<key>/* trees of different biomes. A
## lone tree (see _clear) whose chop tile the hero can stand on.
func _find(sim, sides: Array) -> Array:
	var h: Vector2i = sim.hero_tile()
	var res := []
	var keys := {}
	var r := 2
	while r < 500 and res.size() < sides.size():
		for k in 8 * r:
			if res.size() >= sides.size():
				break
			var p := _ring(h, r, k)
			p.x = posmod(p.x, Defs.WORLD_W)
			if p.y < Defs.POLAR_BAND + 4 or p.y >= Defs.WORLD_H - Defs.POLAR_BAND - 4 or sim.world.tile(p.x, p.y) != T.FOREST:
				continue
			var sp: Array = main.objects.object_sprite(p.x, p.y, T.FOREST)
			if sp.is_empty():
				continue
			var nm := String(sp[0])
			var key := "tree"
			if mode == "base":
				if not nm.begins_with("tree/"):
					continue
			else:
				if not nm.begins_with("bio/"):
					continue
				key = nm.get_slice("/", 1)
				if keys.has(key):
					continue
			var side: String = sides[res.size()]
			if not _clear(sim, p, SIDES[side]):
				continue
			keys[key] = true
			res.append([p, nm, side])
		r += 1
	if res.is_empty():
		_fails.append("no %s trees found" % mode)
	return res

## ground_items asks this for every TRUNK / LOGS pile at chunk build (true = hidden): the game's answer, logged.
func _hide(t: Vector2i) -> bool:
	var r: bool = _orig_hide.call(t) if _orig_hide.is_valid() else false
	if t == _watch:
		var pl = main.sim.colony.ground.pile_at(t.x, t.y)
		_hide_log.append([Engine.get_process_frames(), r, _landed.has(t), int(pl[Hauling.K]) if pl != null else -1])
	return r

## Connected after main's own handler (release + refresh_tile): the landing frame.
func _on_felled(t: Vector2i, _h: int) -> void:
	var k := Vector2i(posmod(t.x, Defs.WORLD_W), t.y)
	if not _landed.has(k):
		_landed[k] = Engine.get_process_frames()

func _ring(c: Vector2i, r: int, k: int) -> Vector2i:
	var side := k / (2 * r)
	var o := k % (2 * r)
	match side:
		0: return c + Vector2i(-r + o, -r)
		1: return c + Vector2i(r, -r + o)
		2: return c + Vector2i(r - o, r)
	return c + Vector2i(-r, r - o)

## A lone tree: no other tree within 2-3 tiles of it nor of the 4 tiles it falls over (nothing hides it), no pile on
## it, and the hero can stand on its chop tile.
func _clear(sim, p: Vector2i, from: Vector2i) -> bool:
	var w := p + from
	if not sim.hero_free(posmod(w.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2, w.y * Defs.SUB + Defs.SUB / 2):
		return false
	if sim.colony.ground.pile_at(p.x, p.y) != null:
		return false
	for i in range(0, 5):
		var q := p - from * i
		for dy in range(-3, 3):
			for dx in range(-2, 3):
				var e := q + Vector2i(dx, dy)
				if e != p and sim.world.tile(posmod(e.x, Defs.WORLD_W), e.y) == T.FOREST:
					return false
	return true

## One tree, chopped by the hero from `look[2]`'s side. Returns false if it could not be run.
func _look(sim, tag: String, look: Array, keep: bool) -> bool:
	var p: Vector2i = look[0]
	var side: String = look[2]
	var w: Vector2i = p + SIDES[side]
	w.x = posmod(w.x, Defs.WORLD_W)
	tag = "%s_%s" % [mode, tag]
	print("TREEFALL LOOK %s %s %s falls %s (hero chops from %s; %s)" % [tag, p, look[1], side, w, "carries on: buck + pick up" if keep else "stops after the felling"])
	_watch = p
	_hide_log.clear()
	_landed.erase(p)
	_cells.clear()
	_fulls.clear()
	main._enq(Commands.cheat(sim.tick, "tp", [w.x, w.y]))
	await _wait(1.0)
	var ht: Vector2i = sim.hero_tile()
	if Vector2i(posmod(ht.x, Defs.WORLD_W), ht.y) != w:
		print("TREEFALL NOTE %s hero landed on %s, not %s: skipped" % [tag, ht, w])
		return false
	sim.explore.reveal_disc(sim.world, w.x, w.y, 40)
	await _wait(2.5)
	await RenderingServer.frame_post_draw
	_grab(tag, "standing", p)
	var floor0 := _floor_id(p)
	var key := Defs.tkey(p.x, p.y)
	main._enq(Commands.gather(sim.tick, p.x, p.y))      # the player's chop order: the sim works it in main's step
	var fell_ms := -1
	var land_f := -1
	var land_ms := -1
	var last := 0
	var shot_hit := false
	var shot_chop := false
	var after_f: Array = [1, 2]
	var after_ms: Array = [150, 400, 1000]
	var fall_frames := 0
	var gap_after := false
	var deadline := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < deadline:
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_msec()
		var fr := Engine.get_process_frames()
		var h: int = main.break_fx.handle_at(p)
		if int(sim.world.tile(p.x, p.y)) == T.FOREST:
			var hw := int(sim.hero_work)
			if not shot_hit and int(sim.hero_gather) == key and hw >= 10:
				shot_hit = true
				_grab(tag, "hit", p)
			elif shot_hit and not shot_chop and hw >= 26:
				shot_chop = true
				_grab(tag, "chop", p)
			continue
		if fell_ms < 0:
			fell_ms = now
			if not keep:
				main._enq(Commands.gather(sim.tick, -1, 0))  # the player lets go: the trunk stays lying
			var pl = sim.colony.ground.pile_at(p.x, p.y)
			print("TREEFALL %s felled at frame %d: tile %d, pile %s, fall handle %d" % [tag, fr, sim.world.tile(p.x, p.y), pl, h])
			if h == 0:
				_fails.append("%s: no falling tree on the felling frame" % tag)
			if pl == null or int(pl[Hauling.K]) != Hauling.TRUNK:
				_fails.append("%s: no TRUNK pile on the stump after the felling" % tag)
			_grab(tag, "fall_000", p)
			_shade_note(tag, "fall_000")
			_floor_note(tag, "fall_000", p, floor0)
			last = now
			continue
		if land_f < 0:
			if _landed.has(p):
				land_f = int(_landed[p])
				land_ms = now
				_grab(tag, "land_%03d" % (now - fell_ms), p)
				continue
			fall_frames += 1
			if now - fell_ms <= 450:
				_shade_note(tag, "fall_%03d" % (now - fell_ms))
			if h == 0:
				_fails.append("%s: the tree vanished mid-fall (%d ms)" % [tag, now - fell_ms])
			if now - last >= 70:
				last = now
				_grab(tag, "fall_%03d" % (now - fell_ms), p)
			continue
		if fr == land_f + 1:
			gap_after = h == 0 and not _drawn_after()
		if not after_f.is_empty() and fr - land_f >= int(after_f[0]):
			_grab(tag, "after_%df" % int(after_f.pop_front()), p)
		elif not after_ms.is_empty() and now - land_ms >= int(after_ms[0]):
			_grab(tag, "after_%dms" % int(after_ms.pop_front()), p)
		if after_f.is_empty() and after_ms.is_empty():
			break
	if fell_ms < 0:
		_fails.append("%s: the hero never felled the tree (hero_gather %d, work %d)" % [tag, sim.hero_gather, sim.hero_work])
	elif land_f < 0:
		_fails.append("%s: the fall never landed" % tag)
	else:
		_check(tag, land_f, gap_after, fall_frames, keep)
		_floor_note(tag, "after", p, floor0)
	main._enq(Commands.gather(sim.tick, -1, 0))
	_save(tag)
	await _wait(0.5)
	return fell_ms >= 0

## The falling tree's ground shadows (break_fx.shade_draws) this frame: the standing tree's must still be there,
## near full, while the tree has barely tipped (it fades as the lying one fades in). Also where the Shade node sits.
func _shade_note(tag: String, label: String) -> void:
	var fx = main.break_fx
	var recs: Array = fx.shade_draws()
	var stand := -1.0
	var parts := PackedStringArray()
	for d in recs:
		parts.append("%s a%.2f at %s" % [d[0], d[3], d[1]])
		if not String(d[0]).begins_with("haul/"):
			stand = maxf(stand, float(d[3]))
	var sh: Node = fx._shade
	var at := "none"
	if sh != null and sh.get_parent() != null:
		var par: Node = sh.get_parent()
		at = "%s #%d of %d (ysort #%d), visible %s, pos %s, origin %s" % [par.name, sh.get_index(), par.get_child_count(), \
				main.ysort.get_index(), sh.is_visible_in_tree(), sh.position, fx._origin]
	print("TREEFALL SHADE %s %s: %s | node %s" % [tag, label, ", ".join(parts) if not parts.is_empty() else "NONE", at])
	if label == "fall_000" and sh != null and sh.get_parent() != null:
		var order := PackedStringArray()
		for c in sh.get_parent().get_children():
			var scr = c.get_script()
			var nm: String = scr.resource_path.get_file() if scr != null and scr.resource_path != "" else c.get_class()
			if c == sh:
				nm = "SHADE"
			elif c == main.ysort:
				nm = "YSORT"
			order.append("%s%s" % [nm, "" if c.visible else "(hidden)"] if c is CanvasItem else nm)
		print("TREEFALL SHADE %s world_root order: %s" % [tag, " < ".join(order)])
	if label == "fall_000" and stand < 0.67:
		_fails.append("%s: the standing tree's ground shadow is not drawn as the fall starts (%s)" % [tag, recs])

## The terrain shader's ground material under tile p (main.chunks.id_map: what its chunk is built from).
func _floor_id(p: Vector2i) -> int:
	var n := Defs.CHUNK_SIZE
	var ids: PackedByteArray = main.chunks.id_map(Vector2i(floori(float(p.x) / n), floori(float(p.y) / n)))
	return int(ids[(posmod(p.y, n) + 1) * (n + 2) + posmod(p.x, n) + 1])

## The stump keeps its tree's forest floor: the ground under the felled tile is the material it was standing.
func _floor_note(tag: String, label: String, p: Vector2i, floor0: int) -> void:
	var now_id := _floor_id(p)
	print("TREEFALL FLOOR %s %s: tile %s terrain %d, ground material %d (standing %d)" % [tag, label, p, \
			int(main.sim.world.tile(p.x, p.y)), now_id, floor0])
	if now_id != floor0:
		_fails.append("%s: the ground under the tree changed at %s (material %d -> %d)" % [tag, label, floor0, now_id])

func _drawn_after() -> bool:
	for e in _hide_log:
		if e[2] and not e[1]:
			return true
	return false

func _check(tag: String, land_f: int, gap: bool, fall_frames: int, keep: bool) -> void:
	var before := 0
	var shown_before := 0
	var drawn_f := -1
	var drawn_k := -1
	for e in _hide_log:
		if not e[2]:
			before += 1
			if not e[1]:
				shown_before += 1
		elif not e[1] and drawn_f < 0:
			drawn_f = int(e[0])
			drawn_k = int(e[3])
	# the hero carrying on bucks the trunk 1 s after the felling (sim timing) and the fall lands at 0.9 s: on a slow
	# frame the logs may already be what lies there (hidden until the landing too)
	var kind_ok := drawn_k == Hauling.TRUNK or (keep and drawn_k == Defs.Res.LOGS)
	var ok := before > 0 and shown_before == 0 and drawn_f >= 0 and drawn_f <= land_f + 1 and kind_ok and not gap
	print("TREEFALL ASSERT %s %s: %d fall frames; pile builds before the landing %d, drawn in %d; drawn after the landing at +%d frames (kind %d, TRUNK %d); gap after landing %s" \
			% [tag, "ok" if ok else "FAIL", fall_frames, before, shown_before, drawn_f - land_f if drawn_f >= 0 else -1, drawn_k, Hauling.TRUNK, gap])
	if before == 0:
		_fails.append("%s: no chunk build met the trunk before the landing (nothing proven)" % tag)
	if shown_before > 0:
		_fails.append("%s: the trunk pile was drawn in %d builds while the tree was still falling" % [tag, shown_before])
	if drawn_f < 0:
		_fails.append("%s: the trunk pile was never drawn after the landing" % tag)
	elif drawn_f > land_f + 1:
		_fails.append("%s: the pile came %d frames after the landing" % [tag, drawn_f - land_f])
	if drawn_f >= 0 and not kind_ok:
		_fails.append("%s: the first pile drawn after the landing was kind %d, not the trunk" % [tag, drawn_k])
	if gap:
		_fails.append("%s: nothing of the tree was drawn on the frame after the landing" % tag)

## The frame just drawn: a crop centred on the tree tile (main.tile_to_screen), kept for the sheet and saved x2;
## key frames also whole.
func _grab(tag: String, label: String, p: Vector2i) -> void:
	var img: Image = root.get_viewport().get_texture().get_image()
	var name := "%s_%02d_%s" % [tag, _cells.size(), label]
	var c := Vector2i(main.tile_to_screen(p))
	var o := c - CROP / 2
	var cr := Image.create_empty(CROP.x, CROP.y, false, img.get_format())
	cr.fill(Color.BLACK)
	var rc := Rect2i(o, CROP).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	if rc.has_area():
		cr.blit_rect(img, rc, rc.position - o)
	_cells.append([name, cr])
	if FULL.has(label):
		_fulls.append([name + "_full", img])
	_shots += 1
	var z: float = root.get_viewport().get_canvas_transform().x.x
	print("TREEFALL SHOT %s (zoom %.2f, tree tile on screen %s)" % [name, z, c])

func _save(tag: String) -> void:
	for e in _fulls:
		e[1].save_png("%s/%s.png" % [out, e[0]])
	if _cells.is_empty():
		return
	var cols := 5
	var rows := (_cells.size() + cols - 1) / cols
	var sheet := Image.create_empty(cols * (CROP.x + 4), rows * (CROP.y + 4), false, _cells[0][1].get_format())
	sheet.fill(Color(0.9, 0.9, 0.9))
	for i in _cells.size():
		var cr: Image = _cells[i][1]
		sheet.blit_rect(cr, Rect2i(Vector2i.ZERO, CROP), Vector2i((i % cols) * (CROP.x + 4), (i / cols) * (CROP.y + 4)))
		var big: Image = cr.duplicate()
		big.resize(CROP.x * 2, CROP.y * 2, Image.INTERPOLATE_NEAREST)
		big.save_png("%s/%s.png" % [out, _cells[i][0]])
	sheet.save_png("%s/%s_sheet.png" % [out, tag])
	print("TREEFALL SHEET %s_sheet.png (%d crops, in shot order)" % [tag, _cells.size()])

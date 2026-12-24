extends SceneTree
## Lane v023-outui: outposts UI driven through the REAL controls in the running game (main.tscn).
## The player's path: borders round every home square / claim (game/border_layer.gd), the hover note over another
## player's land, Build mode (the dock), a real click on the "Outpost" row, the mouse moved over a valid and an invalid
## spot (the claim ring green / red, the sim's reason as the ghost text), a real click places it, the site finished
## (colony.debug_complete), then a real click on a woodcutter-type row and a real click inside the new claim.
## Nothing here sends a place command itself; colony.placement_error stays the only judge.
##
## One seeded world: me at home h0, a second player "Rival" landed ~2 home squares east (sim.add_player).
##   own       my home square border drawn (rings / segments), shot.
##   rival     before I explore its land: no hover note; after (explore.reveal_disc): ring drawn and the hover reads
##             "<Rival>'s land", shot. Borders on vs off frame time (OUTPOSTS FPS line), idle frames never rebuild.
##   ghost     (needs the core lane's "outpost" row) green ring + no reason on a valid spot, red ring + the sim's
##             reason on an invalid one, shots; the UI verdict == my_placement_error every time.
##   place     real click -> one outpost site; finished -> a claim; the panel shows "At outpost:" and porters, shot.
##   inside    a woodcutter-type kind placed inside the claim, outside the home square, by a real click, shot.
##
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/outposts_qa.gd --no-title -- --out=shots --tag=1280x720
## Output: "OUTPOSTS ROW PASS|FAIL|SKIP|INFO | case | what | got", "OUTPOSTS SHOT", "OUTPOSTS FPS ...", then
## "OUTPOSTS SUMMARY res=<tag> pass=N fail=M skip=K errors=E shots=S". Exit 0 when fail == 0 and errors == 0.
## SKIP rows are the cases that need the core lane (sim/outposts.gd bodies, the defs row); they are listed, never hidden.

const Defs = preload("res://sim/defs.gd")
const Industry = preload("res://sim/industry.gd")
const SimS = preload("res://sim/sim.gd")
const Outposts = preload("res://sim/outposts.gd")
const MeView = preload("res://game/me_view.gd")
const Contract = preload("res://ui/contract.gd")   # ROAD: the Road row's id
const ColonyHud = preload("res://ui/colony_hud.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const CrewSail = preload("res://sim/crew_sail.gd")

const SEED := 4242
const SETTLE_S := 0.7                    # > border_layer.CHECK_S (0.5 s): the signature has been re-checked
const R := Defs.COLONY_RADIUS
const FPS_FRAMES := 150
const RING_ZOOM := 0.3                   # 42 tiles x 32 px x 0.3 = 403 px: the claim ring shows whole across the view
const IN_CLAIM_KINDS := ["woodcutter", "quarry", "farm", "fisher", "hunter", "mine", "storage"]

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("OUTPOSTS error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var c
var bl
var out := "shots"
var tag := "x"
var errs := Errs.new()
var counts := {"PASS": 0, "FAIL": 0, "SKIP": 0}
var nshot := 0
var h0 := Vector2i.ZERO
var rival_home := Vector2i(-1, -1)

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

# --- Plumbing -----------------------------------------------------------------------------------------------------

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func settle() -> void:
	await _frames(2)
	await create_timer(SETTLE_S).timeout
	await _frames(2)

func run_ticks(n: int) -> void:
	for i in n:
		s.step()

func row(v: String, where: String, what: String, got: String) -> void:
	if counts.has(v):
		counts[v] = int(counts[v]) + 1
	print("OUTPOSTS ROW %s | %s | %s | %s" % [v, where, what, got.replace("\n", " / ")])

func ok(where: String, what: String, cond: bool, got: String) -> bool:
	row("PASS" if cond else "FAIL", where, what, got)
	return cond

func shot(name: String) -> void:
	await _frames(3)
	var img: Image = root.get_texture().get_image()
	nshot += 1
	var p := out.path_join("outposts_%02d_%s_%s.png" % [nshot, name, tag])
	img.save_png(p)
	print("OUTPOSTS SHOT %s %s" % [p, img.get_size()])

func press(b) -> String:
	if b == null:
		return "missing"
	if not b.is_visible_in_tree():
		return "hidden"
	if b.disabled:
		return "disabled"
	b.pressed.emit()
	return ""

func _mouse_move(at: Vector2) -> void:
	main.mouse_override = at
	var mv := InputEventMouseMotion.new()
	mv.position = at
	mv.global_position = at
	root.push_input(mv, true)
	await process_frame

func _mouse_button(at: Vector2, down: bool, btn := MOUSE_BUTTON_LEFT) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = btn
	e.pressed = down
	e.position = at
	e.global_position = at
	e.button_mask = (MOUSE_BUTTON_MASK_LEFT if btn == MOUSE_BUTTON_LEFT else 0) if down else 0
	root.push_input(e, true)
	await process_frame

func _wheel_down(at: Vector2, up := false) -> void:
	main.mouse_override = at
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
		e.pressed = down
		e.factor = 1.0
		e.position = at
		e.global_position = at
		root.push_input(e, true)
	await process_frame

## A real left click at a screen point.
func click_at(at: Vector2) -> void:
	await _mouse_move(at)
	await _mouse_button(at, true)
	await _mouse_button(at, false)

func click(cn: Control) -> void:
	await click_at(cn.get_global_transform_with_canvas() * (cn.size * 0.5))

func tile_at(dx: int, dy: int) -> Vector2i:
	return Vector2i(Defs.wrap_x(h0.x + dx), h0.y + dy)

func dist_home(t: Vector2i) -> int:
	return Defs.tile_dist(Vector2i(posmod(t.x, Defs.WORLD_W), t.y), h0)

## The hero (and so the normal camera) on tile t.
func look_at_tile(t: Vector2i) -> void:
	var hx := t.x * Defs.SUB + Defs.SUB / 2
	var hy := t.y * Defs.SUB + Defs.SUB / 2
	s.hero_x = hx; s.prev_x = hx; s.hero_y = hy; s.prev_y = hy

## The build-mode free camera centred on tile t (unwrapped world px next to the hero).
func cam_to(t: Vector2i) -> void:
	var hx: float = float(s.hero_x) / float(Defs.SUB) * Defs.TILE_PX
	var tx: float = (float(t.x) + 0.5) * Defs.TILE_PX
	var wpx := float(Defs.WORLD_W * Defs.TILE_PX)
	tx = hx + (fposmod(tx - hx + wpx * 0.5, wpx) - wpx * 0.5)
	main.build_mode._cx = tx
	main.build_mode._cy = (float(t.y) + 0.5) * Defs.TILE_PX

## Screen point under which the ghost of `kind` covers top-left tile t (the footprint is centred on the cursor).
func ghost_point(kind: String, t: Vector2i) -> Vector2:
	var sz: Vector2i = Defs.bdef(kind).size
	return main.tile_to_screen(t) + Vector2(sz - Vector2i.ONE) * Defs.TILE_PX * float(main.zoom) * 0.5

## The words of the note at the mouse as they were given: the note breaks long lines, and where is not judged here.
func tip_text() -> String:
	var h = main.hud_colony
	if h == null or h.tip == null or not h._tip_box.visible:
		return ""
	return GameTheme.note_text(h.tip)

func rings_of(who: String, id: int) -> Array:
	var r: Array = []
	for g in bl.rings:
		if String(g.who) == who and int(g.id) == id:
			r.append(g)
	return r

func has_kind(kind: String) -> bool:
	return Defs.has_kind(kind)

func unlock_kind(kind: String) -> void:
	var bt := String(Defs.bdef(kind).get("tech", ""))
	if bt != "":
		c.tech.done[bt] = true          # the outpost's lock is its row's tech (no node lists the kind)
	if c.tech.kind_unlocked(kind):
		return
	for n in c.tech.NODES:
		if n.kinds.has(kind):
			c.tech.done[n.id] = true
	var bd: Dictionary = Defs.bdef(kind)
	if String(bd.get("tech", "")) != "":
		c.tech.done[String(bd.tech)] = true

## Brings the dock row of `kind` into the list's view with real wheel notches and clicks it. "" = held.
func pick_row(kind: String, locked_too := false) -> String:
	var dock = main.build_mode.dock
	var rw = dock.find_child("Row_" + kind, true, false) if dock != null else null
	if rw == null or not rw.is_visible_in_tree():
		return "no visible Row_%s in the Build dock" % kind
	if dock.is_locked(kind) and not locked_too:   # locked_too: click it anyway (the lock case: the click must not hold it)
		return "the %s row is locked" % kind
	var over: Vector2 = dock.scroll.get_global_rect().get_center()
	var notches := 0
	while not dock.scroll.get_global_rect().encloses(rw.get_global_rect()) and notches < 80:
		# toward the row: up while it sits above the list's view (the list may be scrolled down from an earlier pick)
		await _wheel_down(over, rw.get_global_rect().position.y < dock.scroll.get_global_rect().position.y)
		notches += 1
	await settle()
	await click(rw)
	await settle()
	if String(main.build_kind) != kind:
		return "build_kind='%s' after a real click on Row_%s (%d wheel notches)" % [main.build_kind, kind, notches]
	return ""

# --- World --------------------------------------------------------------------------------------------------------

func build_world() -> void:
	s = SimS.new()
	s.new_game(SEED)
	s.players[0].name = "Owen"
	c = s.players[0].colony
	h0 = c.home
	c.tech.done["roads"] = true
	# The rival lands just past two home squares east, on the first passable tile found.
	for dx in range(2 * R + 12, 2 * R + 40):
		for dy in [0, -4, 4, -8, 8, -12, 12]:
			var t := tile_at(dx, dy)
			if Defs.is_passable(s.world.tile(t.x, t.y)):
				rival_home = t
				break
		if rival_home.x >= 0:
			break
	var p = s.add_player("Rival", "", 3, rival_home) if rival_home.x >= 0 else null
	if p != null:
		rival_home = p.colony.home
	row("INFO", "world", "seed / homes", "seed=%d me=%s rival=%s players=%d" % [SEED, h0, rival_home, s.players.size()])

# --- Cases --------------------------------------------------------------------------------------------------------

func case_own() -> void:
	look_at_tile(tile_at(R - 8, 0))
	await settle()
	var own := rings_of("p", 0)
	ok("own", "my home square ring built", own.size() == 1 and bool(own[0].square) and int(own[0].r) == R,
		"rings=%s segments=%d" % [str(own), bl.segments])
	ok("own", "segments drawn near my east border", bl.segments > 0, "segments=%d rebuilds=%d" % [bl.segments, bl.rebuilds])
	ok("own", "no hover note over my own land outside Build mode", not bl.hover_shown() and bl.hover_text() == "",
		"shown=%s text='%s'" % [bl.hover_shown(), bl.hover_text()])
	await shot("own_border")

func case_rival() -> void:
	if s.players.size() < 2:
		row("FAIL", "rival", "second player landed", "add_player returned null at %s" % rival_home)
		return
	var mid := Vector2i(Defs.wrap_x(h0.x + (Defs.wrap_dx(rival_home.x, h0.x)) / 2), h0.y)
	look_at_tile(mid)
	await settle()
	var probe := Vector2i(Defs.wrap_x(rival_home.x - R + 3), h0.y)        # just inside the rival's west border
	var ex = s.players[0].explore
	main.mouse_override = main.tile_to_screen(probe)
	await settle()
	var label := "%s's land" % MeView.label(s, 1)
	if not ex.is_explored(probe.x, probe.y):
		ok("rival", "unexplored land: no hover note", bl.hover_text() == "" and not bl.hover_shown(),
			"text='%s'" % bl.hover_text())
		await shot("rival_unexplored")
	else:
		row("INFO", "rival", "probe tile already explored at start", str(probe))
	ex.reveal_disc(s.world, rival_home.x, rival_home.y, R + 24)
	await settle()
	await settle()
	var rv := rings_of("p", 1)
	ok("rival", "rival's home ring built", rv.size() == 1 and bool(rv[0].square), "rings=%s" % str(rv))
	ok("rival", "hover over the rival's land", bl.hover_text() == label and bl.hover_shown(),
		"text='%s' want '%s' shown=%s" % [bl.hover_text(), label, bl.hover_shown()])
	ok("rival", "hover note on screen", root.get_visible_rect().encloses(bl.hover_rect()), "rect=%s" % bl.hover_rect())
	await shot("rival_border_hover")
	# Idle: no camera move, no claim change -> no rebuild.
	var rb: int = bl.rebuilds
	await _frames(90)
	ok("rival", "90 idle frames: no rebuild", bl.rebuilds == rb, "rebuilds %d -> %d" % [rb, bl.rebuilds])
	await fps_pass()

## Borders on vs off, same view, alternating twice (frame wall time and the engine's process time).
func fps_pass() -> void:
	var vs := DisplayServer.window_get_vsync_mode()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var mf := Engine.max_fps
	Engine.max_fps = 0
	var res := {true: [0.0, 0.0, 0], false: [0.0, 0.0, 0]}
	for rep in 2:
		for on in [true, false]:
			bl.enabled = on
			await _frames(20)
			var t0 := Time.get_ticks_usec()
			var proc := 0.0
			for i in FPS_FRAMES:
				await process_frame
				proc += Performance.get_monitor(Performance.TIME_PROCESS)
			var dt := float(Time.get_ticks_usec() - t0) / 1000.0
			res[on][0] += dt
			res[on][1] += proc * 1000.0
			res[on][2] += FPS_FRAMES
	bl.enabled = true
	# One forced rebuild, timed (the cost of a claim change / a camera leaving the covered area).
	bl.reset()
	var t1 := Time.get_ticks_usec()
	bl.update_view(main.camera.position.x + main.chunks.origin_x, main.camera.position.y + main.chunks.origin_y,
		root.get_visible_rect().size, 0.0)
	var rebuild_ms := float(Time.get_ticks_usec() - t1) / 1000.0
	Engine.max_fps = mf
	DisplayServer.window_set_vsync_mode(vs)
	var on_ms: float = res[true][0] / res[true][2]
	var off_ms: float = res[false][0] / res[false][2]
	print("OUTPOSTS FPS res=%s borders_on=%.2fms (%.1f fps, process %.3fms) borders_off=%.2fms (%.1f fps, process %.3fms) rebuild=%.3fms segments=%d" % [
		tag, on_ms, 1000.0 / maxf(on_ms, 0.001), res[true][1] / res[true][2], off_ms, 1000.0 / maxf(off_ms, 0.001),
		res[false][1] / res[false][2], rebuild_ms, bl.segments])
	row("INFO", "fps", "borders on vs off", "on %.2f ms, off %.2f ms, rebuild %.3f ms" % [on_ms, off_ms, rebuild_ms])

func case_outpost() -> void:
	if not has_kind(Outposts.KIND):
		row("SKIP", "ghost", "outpost ghost / place / build inside a claim", "core not final: no '%s' row in Defs" % Outposts.KIND)
		return
	await case_outpost_locked()
	await case_tech_card()
	unlock_kind(Outposts.KIND)
	var ex = s.player(0).explore
	ex.reveal_disc(s.world, Defs.wrap_x(h0.x - R - 60), h0.y, 70)   # the land west of home (an outpost needs explored land)
	# Just the goods to build with (an outpost, one in-claim building, a road tile): +600 of everything overflowed the
	# storage and put the STORAGE FULL banner over every shot.
	var kinds: Array = [Outposts.KIND, "dock"]     # case_dock builds a dock on the claim's shore
	for k in IN_CLAIM_KINDS:
		if Defs.has_kind(k) and Outposts.allowed_in_claim(k):
			kinds.append(k)              # the one case_inside will build
			break
	for k in kinds:
		var cost: Array = Defs.bdef(k).cost
		for r in mini(c.stock.size(), cost.size()):
			c.stock[r] = maxi(int(c.stock[r]), int(cost[r]) * 2)
	c.stock[Defs.Res.STONE] = maxi(int(c.stock[Defs.Res.STONE]), 40 + Defs.ROAD_COST * 2)
	main.mouse_override = root.get_visible_rect().size * 0.5
	look_at_tile(tile_at(-(R - 10), 0))
	main._set_zoom(0.75)
	await settle()
	main.build_mode.enter()
	await settle()
	main._set_zoom(0.75)
	var why := await pick_row(Outposts.KIND)
	if not ok("ghost", "a real click on the Outpost row holds it", why == "", why):
		return
	# A valid spot: walk west out of the home square until the sim says yes; an invalid one: inside the home square.
	var good := Vector2i(-1, -1)
	for d in range(R + 1, R + 120):
		for dy in [0, -6, 6, -12, 12]:
			var t := tile_at(-d, dy)
			if main.my_placement_error(Outposts.KIND, t.x, t.y) == "":
				good = t
				break
		if good.x >= 0:
			break
	if not ok("ghost", "a valid outpost spot west of home", good.x >= 0, "none in %d..%d tiles" % [R + 1, R + 120]):
		return
	var bad := tile_at(-(R - 6), 0)
	var bad_err: String = main.my_placement_error(Outposts.KIND, bad.x, bad.y)
	if bad_err == "":
		bad = tile_at(-(R + 400), 0)
		bad_err = main.my_placement_error(Outposts.KIND, bad.x, bad.y)
	for cs in [[good, true, "ghost_ok"], [bad, false, "ghost_bad"]]:
		var t: Vector2i = cs[0]
		main._set_zoom(RING_ZOOM)        # the claim ring (OUTPOST_R tiles) fits on screen only zoomed out
		cam_to(t)
		await settle()
		await _mouse_move(ghost_point(Outposts.KIND, t))
		await settle()
		var sim_err: String = main.my_placement_error(Outposts.KIND, int(main.ghost_tile.x), int(main.ghost_tile.y))
		var gr: Array = main.build_mode.ghost_ring()
		var tip := tip_text()
		ok(cs[2], "ghost on the intended tile", main.ghost_tile == t, "ghost_tile=%s want %s" % [main.ghost_tile, t])
		ok(cs[2], "ring shown, colour = the sim's verdict", gr.size() == 3 and bool(gr[2]) == (sim_err == "") and bool(gr[2]) == cs[1],
			"ring=%s sim_err='%s'" % [str(gr), sim_err])
		if cs[1]:
			ok(cs[2], "ghost text carries no reason", tip != "" and tip.split("\n").size() == 1, "tip='%s'" % tip)
		else:
			ok(cs[2], "ghost text = the sim's reason", sim_err != "" and tip.ends_with(sim_err), "tip='%s' sim='%s'" % [tip, sim_err])
		await shot(cs[2])
	# Place: a real click on the valid spot.
	cam_to(good)
	await settle()
	var n0 := _count(Outposts.KIND)
	await click_at(ghost_point(Outposts.KIND, good))
	await settle()
	run_ticks(3)
	await settle()
	var bid := _find(Outposts.KIND)
	if not ok("place", "a real click places one outpost site", _count(Outposts.KIND) == n0 + 1 and bid != 0,
			"outposts %d -> %d" % [n0, _count(Outposts.KIND)]):
		return
	c.debug_complete(bid)
	run_ticks(3)
	main.set_hand("")                  # drop the outpost from the hand: its ghost would cover the finished building
	main._set_zoom(RING_ZOOM)
	cam_to(good)
	await settle()
	var cl: Array = Outposts.claims_of(c)
	ok("place", "the finished outpost holds a claim", cl.size() >= 1 and bool(cl[0].done), "claims=%s" % str(cl))
	await shot("outpost_built")
	main._set_zoom(0.75)
	# Its panel: store + porters.
	main.select_building(bid)
	await settle()
	var panel := _panel_text()
	ok("panel", "panel shows 'At outpost:' and the porters line", panel.contains("At outpost:") and panel.contains("Porters"),
		"panel='%s'" % panel.left(300))
	if c.building(bid) != null:
		_check_red_line("panel", c.building(bid), panel)
	await shot("outpost_panel")
	main.deselect()
	if cl.is_empty():
		return
	await case_inside(cl[0])

func case_inside(claim: Dictionary) -> void:
	var kind := ""
	for k in IN_CLAIM_KINDS:
		if has_kind(k) and Outposts.allowed_in_claim(k):
			kind = k
			break
	if not ok("inside", "a woodcutter-type kind is allowed in a claim", kind != "", ("kind=" + kind) if kind != "" else "none of %s" % str(IN_CLAIM_KINDS)):
		return
	unlock_kind(kind)
	var cc: Vector2i = claim.c
	var spot := Vector2i(-1, -1)
	for rr in range(3, int(claim.r) - 2):
		for dir in [Vector2i(-1, 0), Vector2i(0, -1), Vector2i(0, 1), Vector2i(-1, -1), Vector2i(-1, 1), Vector2i(1, 0)]:
			var t := Vector2i(Defs.wrap_x(cc.x + dir.x * rr), cc.y + dir.y * rr)
			if dist_home(t) > R + 2 and main.my_placement_error(kind, t.x, t.y) == "":
				spot = t
				break
		if spot.x >= 0:
			break
	if not ok("inside", "a free %s spot inside the claim, outside the home square" % kind, spot.x >= 0, "claim=%s" % str(claim)):
		return
	main.set_hand("")
	await settle()
	var why := await pick_row(kind)
	if not ok("inside", "a real click on Row_%s holds it" % kind, why == "", why):
		return
	cam_to(spot)
	await settle()
	await _mouse_move(ghost_point(kind, spot))
	await settle()
	ok("inside", "ghost green inside the claim", bool(main.ghost_ok) and tip_text().split("\n").size() == 1,
		"ghost_ok=%s tip='%s'" % [main.ghost_ok, tip_text()])
	ok("inside", "hover note reads my outpost's land", bl.hover_text() == "Your outpost's land", "text='%s'" % bl.hover_text())
	await shot("inside_ghost")
	var n0 := _count(kind)
	await click_at(ghost_point(kind, spot))
	await settle()
	run_ticks(3)
	await settle()
	ok("inside", "a real click places the %s inside the claim" % kind, _count(kind) == n0 + 1, "%s %d -> %d" % [kind, n0, _count(kind)])
	await shot("inside_placed")
	await case_road(cc)
	await case_dock(claim)
	main.set_hand("")
	main.build_mode.leave(true)
	await settle()

## v0.2.3 outglue: before Logistics (Owen 12-16) the Outpost row is locked, its cost line reads "Needs the Logistics tech: ..."
## (Contract.locked_text, the sim's own lock) and a real click on it holds nothing.
func case_outpost_locked() -> void:
	var sim_locked: bool = not c.tech.kind_unlocked(Outposts.KIND)
	main.build_mode.enter()
	await settle()
	var dock = main.build_mode.dock
	var cost_l = dock._costs.get(Outposts.KIND) if dock != null else null
	var txt := String(cost_l.text).replace("\n", " ") if cost_l != null else ""
	ok("lock", "Outpost row locked before Logistics, as the sim says", dock != null and dock.is_locked(Outposts.KIND) and sim_locked,
		"dock_locked=%s sim_locked=%s" % [dock.is_locked(Outposts.KIND) if dock != null else "no dock", sim_locked])
	ok("lock", "its row reads 'Needs the Logistics tech'", txt.contains("Needs the Logistics tech"), "row text='%s'" % txt)
	var why := await pick_row(Outposts.KIND, true)
	ok("lock", "a real click on the locked row holds nothing", String(main.build_kind) != Outposts.KIND,
		"build_kind='%s' (%s)" % [main.build_kind, why])
	await shot("outpost_locked")
	main.set_hand("")
	main.build_mode.leave(true)
	await settle()

## Lane owen-recs (Owen 12-16): the research screen (R) with the mouse over the Logistics card: it says it unlocks the
## Outpost (ui/tech_screen.gd describe), the outpost's own tech row.
func case_tech_card() -> void:
	main.tech_screen.open(s)
	await settle()
	var card = main.tech_screen.cards.get("logistics")
	if card == null or not card.is_visible_in_tree():
		row("FAIL", "tech", "the Logistics card is on the research screen", "card=%s" % card)
	else:
		await _mouse_move(card.get_global_rect().get_center())
		await settle()
		var txt := String(main.tech_screen.detail.text).replace("\n", " ")
		ok("tech", "mouse over Logistics: the card says it unlocks the Outpost", txt.contains("Unlocks: Outpost."),
			"detail='%s'" % txt.left(200))
		await shot("tech_logistics")
	main.tech_screen.close()
	await settle()

## v0.2.3 outglue: the Road row laid on claim land with the real road tool (row pick, press, drag, release). The UI's
## verdict (main.road_error) and the sim's (the tiles actually laid) must both be yes.
func case_road(cc: Vector2i) -> void:
	var a := Vector2i(-1, -1)
	for dy in [3, -3, 5, -5, 7]:
		for dx in range(2, 16):
			var ok3 := true
			for k in 3:                 # a 3-tile run west of a, all clear
				var t := Vector2i(Defs.wrap_x(cc.x - dx - k), cc.y + dy)
				if not Defs.is_passable(s.world.tile(t.x, t.y)) or s.world.blocked.has(Defs.tkey(t.x, t.y)) \
						or Industry.ROAD_COVER.has(s.world.tile(t.x, t.y)) or c.is_road(t.x, t.y):
					ok3 = false
					break
			if ok3:
				a = Vector2i(Defs.wrap_x(cc.x - dx), cc.y + dy)
				break
		if a.x >= 0:
			break
	if a.x < 0:
		row("SKIP", "road", "road on claim land with the real road tool", "no clear 3-tile run near %s" % cc)
		return
	var b := Vector2i(Defs.wrap_x(a.x - 2), a.y)
	var ui_err: String = main.road_error(a)
	ok("road", "claim tile outside the home square, UI says ok", dist_home(a) > R and ui_err == "",
		"tile=%s dist_home=%d ui='%s'" % [a, dist_home(a), ui_err])
	main.set_hand("")
	await settle()
	var why := await pick_row(Contract.ROAD)
	if not ok("road", "a real click on the Road row holds it", why == "", why):
		return
	main._set_zoom(0.75)
	cam_to(a)
	await settle()
	var pa: Vector2 = main.tile_to_screen(a)
	var pb: Vector2 = main.tile_to_screen(b)
	ok("road", "the press lands on the intended tile", main.screen_to_tile(pa) == a and main.screen_to_tile(pb) == b,
		"%s->%s, %s->%s" % [pa, main.screen_to_tile(pa), pb, main.screen_to_tile(pb)])
	var n_roads: int = c.roads.size()
	var stone0 := int(c.stock[Defs.Res.STONE])
	await _mouse_move(pa)
	await _mouse_button(pa, true)
	await _mouse_move((pa + pb) * 0.5)
	await _mouse_move(pb)
	await _mouse_button(pb, false)
	await settle()
	run_ticks(3)
	await settle()
	var laid := 0
	for t in [a, Vector2i(Defs.wrap_x(a.x - 1), a.y), b]:
		laid += int(c.is_road(t.x, t.y))
	ok("road", "the real road tool lays the run on claim land (sim)", laid == 3 and c.roads.size() >= n_roads + 3,
		"%d / 3 tiles laid, roads %d -> %d, stone %d -> %d" % [laid, n_roads, c.roads.size(), stone0, int(c.stock[Defs.Res.STONE])])
	ok("road", "UI and sim agree on claim land", (main.road_error(a) == "" or c.is_road(a.x, a.y)) and laid == 3,
		"ui='%s' laid=%d" % [main.road_error(a), laid])
	main.set_hand("")
	await shot("road_on_claim")

## v0.2.3 outglue: a Dock picked from the Build dock and placed on the shore inside the claim with a real click, then
## built: the panel's title and port line match the sim (the building, its port record and its line count).
func case_dock(claim: Dictionary) -> void:
	if not has_kind("dock"):
		row("SKIP", "dock", "dock on a claim's shore", "no 'dock' row in Defs")
		return
	unlock_kind("dock")
	var cc: Vector2i = claim.c
	var rr := int(claim.r) - 4
	var spot := _dock_spot(cc, rr)
	var painted := false
	if spot.x < 0:                     # no natural shore in the claim: dig a pond (sim terrain, the views re-bake on edit_ver)
		for cand: Vector2i in [Vector2i(-18, 10), Vector2i(-18, -14), Vector2i(-26, 0), Vector2i(-10, 18), Vector2i(-10, -20)]:
			var x0 := cc.x + cand.x
			var y0 := cc.y + cand.y
			for y in range(y0 - 1, y0 + 4):
				for x in range(x0 - 4, x0):
					s.world.tile(Defs.wrap_x(x), y)
					if not s.world.blocked.has(Defs.tkey(Defs.wrap_x(x), y)) and not c.is_road(Defs.wrap_x(x), y):
						s.world.set_tile(Defs.wrap_x(x), y, Defs.Terrain.WATER)
			var t := Vector2i(Defs.wrap_x(x0), y0)
			if dist_home(t) > R + 2 and Outposts.outpost_at(c, t) >= 0 and main.my_placement_error("dock", t.x, t.y) == "":
				spot = t
				painted = true
				break
	if not ok("dock", "a shore spot for a dock inside the claim", spot.x >= 0, "claim=%s" % str(claim)):
		return
	row("INFO", "dock", "spot", "%s (%s), dist_home=%d" % [spot, "pond dug" if painted else "natural shore", dist_home(spot)])
	main.set_hand("")
	await settle()
	var why := await pick_row("dock")
	if not ok("dock", "a real click on Row_dock holds it", why == "", why):
		return
	main._set_zoom(0.75)
	cam_to(spot)
	await settle()
	await _mouse_move(ghost_point("dock", spot))
	await settle()
	var sim_err: String = main.my_placement_error("dock", int(main.ghost_tile.x), int(main.ghost_tile.y))
	ok("dock", "ghost on the shore tile, green = the sim's verdict", main.ghost_tile == spot and bool(main.ghost_ok) and sim_err == "",
		"ghost_tile=%s want %s ghost_ok=%s sim='%s' tip='%s'" % [main.ghost_tile, spot, main.ghost_ok, sim_err, tip_text()])
	await shot("dock_ghost")
	var n0 := _count("dock")
	await click_at(ghost_point("dock", spot))
	await settle()
	run_ticks(3)
	await settle()
	var bid := _find("dock")
	if not ok("dock", "a real click places the dock inside the claim", _count("dock") == n0 + 1 and bid != 0,
			"docks %d -> %d" % [n0, _count("dock")]):
		return
	c.debug_complete(bid)
	run_ticks(3)
	main.set_hand("")
	await settle()
	var b = c.building(bid)
	var pid: int = int(s.transport.port_of_building(bid)) if s.transport != null else 0
	ok("dock", "the dock is built and has a port (sim)", b != null and bool(b.done) and pid > 0,
		"done=%s port=%d" % [b.done if b != null else "gone", pid])
	main.select_building(bid)
	await settle()
	var panel := _panel_text()
	var nl := 0
	if s.transport != null:
		for l in s.transport.lines_of(0):
			if int(l.a) == pid or int(l.b) == pid:
				nl += 1
	var want := "%s: %d line%s" % [load("res://ui/transport/lines_panel.gd").port_label(s, pid), nl, "" if nl == 1 else "s"]
	ok("dock", "panel title = the sim's building (built, not a site)", panel.contains(String(Defs.bdef("dock").name)) \
		and not panel.contains("construction site"), "panel='%s'" % panel.left(300))
	ok("dock", "panel port line = the sim's port and lines", pid > 0 and panel.contains(want), "want '%s' panel='%s'" % [want, panel.left(300)])
	_check_red_line("dock", b, panel)
	await shot("dock_panel")
	main.deselect()

## v0.2.3 crew boats: an island outpost built in real play by colonists who SAIL from a home dock (no debug_complete on
## the outpost). A bay is dug at the home square's edge with an island in it (sim terrain); the home dock is built by
## the sim (debug_complete: the dock is not under test); the outpost is placed with a real click on its row and on the
## island; then the sim runs: a crew boards at the dock and sails (shot: boat + crew, the vessel layer shows it), the
## panel line = the sim's crossing (shot), and the crews land, carry and build it (shot: built).
func case_island() -> void:
	if not has_kind(Outposts.KIND) or not has_kind("dock"):
		row("SKIP", "isle", "island outpost built by crew boats", "no outpost / dock row in Defs")
		return
	unlock_kind(Outposts.KIND)
	unlock_kind("dock")
	var w = s.world
	var sg := 1 if h0.y < Defs.WORLD_H / 2 else -1
	var near := h0.y + sg * (R - 16)        # the bay's home-side edge (inside the home square)
	var far := h0.y + sg * (R + 64)
	var ia := h0.y + sg * (R + 26)          # the island's home-side row
	var ib := h0.y + sg * (R + 46)
	for y in range(mini(near, far), maxi(near, far) + 1):
		for x in range(h0.x - 24, h0.x + 25):
			var wx := Defs.wrap_x(x)
			w.tile(wx, y)
			if w.blocked.has(Defs.tkey(wx, y)) or c.is_road(wx, y):
				continue
			var isle := y >= mini(ia, ib) and y <= maxi(ia, ib) and absi(x - h0.x) <= 14   # 29 x 21 tiles: over REACH_FLOOD_TILES (not 'enclosed')
			w.set_tile(wx, y, Defs.Terrain.GRASS if isle else Defs.Terrain.WATER)
	c._reach_memo.clear()
	var dry := Vector2i(-1, -1)             # anyone the bay put on water goes back to dry land by the crate
	for r in range(1, 6):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if dry.x < 0 and w.passable(Defs.wrap_x(h0.x + dx), h0.y + dy):
					dry = Vector2i(Defs.wrap_x(h0.x + dx), h0.y + dy)
	for a in c.agents:
		if not w.passable(int(a.x) / Defs.SUB, int(a.y) / Defs.SUB) and dry.x >= 0:
			c._abort(a)
			a.x = dry.x * Defs.SUB + Defs.SUB / 2
			a.y = dry.y * Defs.SUB + Defs.SUB / 2
			a.px = a.x
			a.py = a.y
			a.path.clear()
	s.player(0).explore.reveal_disc(w, Defs.wrap_x(h0.x), (ia + ib) / 2, 50)
	for r in [Defs.Res.LOGS, Defs.Res.STONE]:
		c.stock[r] = maxi(int(c.stock[r]), 120)
	# The home dock on the bay's home shore (the sim's first yes).
	var dk := 0
	for y in range(near - 4, near + 5):
		for x in range(h0.x - 20, h0.x + 20):
			if dk == 0 and c.placement_error("dock", Defs.wrap_x(x), y) == "":
				dk = c.place("dock", Defs.wrap_x(x), y)
	if dk > 0:
		c.debug_complete(dk)
		run_ticks(3)
	var port: int = int(s.transport.port_of_building(dk)) if s.transport != null and dk > 0 else 0
	if not ok("isle", "a home dock on the bay (sim, not under test)", dk > 0 and port > 0, "dock=%d port=%d near row %d" % [dk, port, near]):
		return
	# The outpost spot: island tiles, home-side rows first, the sim's first yes.
	var good := Vector2i(-1, -1)
	for k in range(0, 21):
		var y := ia + sg * k - (1 if sg < 0 else 0)
		for x in range(h0.x - 14, h0.x + 14):
			if good.x < 0 and main.my_placement_error(Outposts.KIND, Defs.wrap_x(x), y) == "":
				good = Vector2i(Defs.wrap_x(x), y)
		if good.x >= 0:
			break
	if not ok("isle", "a valid outpost spot on the island (rule 2: coastal, no walk)", good.x >= 0,
			"island rows %d..%d: '%s'" % [ia, ib, main.my_placement_error(Outposts.KIND, h0.x, ia)]):
		return
	main.set_hand("")
	main.build_mode.enter()
	await settle()
	main._set_zoom(0.75)
	var why := await pick_row(Outposts.KIND)
	if not ok("isle", "a real click on the Outpost row holds it", why == "", why):
		return
	cam_to(good)
	await settle()
	await _mouse_move(ghost_point(Outposts.KIND, good))
	await settle()
	var n0 := _count(Outposts.KIND)
	await click_at(ghost_point(Outposts.KIND, good))
	await settle()
	run_ticks(3)
	await settle()
	main.set_hand("")
	var bid := _find(Outposts.KIND)
	if not ok("isle", "a real click places the island outpost site", _count(Outposts.KIND) == n0 + 1 and bid != 0,
			"outposts %d -> %d at %s" % [n0, _count(Outposts.KIND), good]):
		return
	ok("isle", "the site is an island (sim: no walk from the crate)", CrewSail.isle_live(c, bid), "bid=%d" % bid)
	# A crew boards at the dock.
	var aid := -1
	var n := 0
	while aid < 0 and n < 12000:
		s.step()
		n += 1
		for a in c.agents:
			if a.has("sv") and int(a.sv.ph) == 1:
				aid = int(a.id)
				break
	if not ok("isle", "a colonist boards a crew boat at the home dock (sim)", aid >= 0, "%d ticks, trips %d" % [n, c.crew_trips]):
		return
	var ag = _agent(aid)
	run_ticks(maxi(1, CrewSail._total(ag.sv.p, int(ag.sv.tpt)) / 3))
	ag = _agent(aid)
	if ok("isle", "a third of the way over the colonist is still aboard", ag != null and ag.has("sv") and int(ag.sv.ph) == 1,
			"agent %d" % aid):
		var at := Vector2i(int(ag.x) / Defs.SUB, int(ag.y) / Defs.SUB)
		main._set_zoom(1.0)
		cam_to(at)
		await settle()
		var vl = _vessel_layer()
		ok("isle", "the boat and its crew are on the map (vessel layer)", vl != null and vl.crew_shown(0, aid),
			"at %s water=%s layer=%s" % [at, w.tile(at.x, at.y) == Defs.Terrain.WATER, vl])
		await shot("crewsail_boat")
	main._set_zoom(0.75)
	cam_to(good)
	main.select_building(bid)
	await settle()
	var b = c.building(bid)
	var want: String = ColonyHud.crew_sail_line(c, b) if b != null else ""
	var panel := _panel_text()
	ok("isle", "panel line = the sim's crossing: 'Crews sail from the home dock, about N s'",
		want.begins_with("Crews sail from the home dock, about ") and panel.contains(want) and not panel.contains("Crews can't get here"),
		"want '%s' crossing=%s panel='%s'" % [want, str(CrewSail.known(c, bid)), panel.left(400)])
	ok("isle", "no 'can't reach' red line on the site while crews sail to it",
		not panel.contains("can't reach") and not panel.contains("can't find a way"), "panel='%s'" % panel.left(400))
	await shot("crewsail_panel")
	main.deselect()
	# The crews land, carry and build it.
	var built := false
	n = 0
	while not built and n < 40000:
		s.step()
		n += 1
		b = c.building(bid)
		built = b != null and bool(b.done)
		if n % 5000 == 0:
			await _frames(1)
	var wet := 0
	for a in c.agents:
		if not (a.has("sv") and int(a.sv.ph) == 1) and not w.passable(int(a.x) / Defs.SUB, int(a.y) / Defs.SUB):
			wet += 1
	if not ok("isle", "the island outpost is built by sailing crews (no debug_complete)", built and c.crew_trips > 0,
			"%d ticks, trips %d, progress %s" % [n, c.crew_trips, str(b.progress) if b != null else "gone"]):
		return
	ok("isle", "nobody stands on water off a boat", wet == 0, "wet=%d" % wet)
	main._set_zoom(0.75)
	cam_to(good)
	await settle()
	await shot("crewsail_built")
	main.select_building(bid)
	await settle()
	panel = _panel_text()
	ok("isle", "built panel keeps the crossing line", panel.contains("Crews sail from the home dock, about "), "panel='%s'" % panel.left(400))
	_check_red_line("isle", c.building(bid), panel)
	main.deselect()

func _agent(id: int):
	for a in c.agents:
		if int(a.id) == id:
			return a
	return null

func _vessel_layer():
	var st: Array = [main]
	while not st.is_empty():
		var nd = st.pop_back()
		var sc = nd.get_script()
		if sc != null and String(sc.resource_path) == "res://game/vessel_layer.gd":
			return nd
		for ch in nd.get_children():
			st.append(ch)
	return null

## polish2 item 5: the panel's red line matches the sim. Unreachable (Colony.building_status) shows the head line;
## when the sim's own reach test (Colony._cut_off: no walk joins the crate to the building) says so for a claim
## building, it also says why and what to do in plain words (home-side sites with no walk are refused at placement);
## with a walking route it must not claim there is none. Reachable: no red line.
func _check_red_line(tag: String, b: Dictionary, panel: String) -> void:
	var unr: bool = String(c.building_status(b)) == "unreachable"
	var cut: bool = c._cut_off(posmod(int(b.x), Defs.WORLD_W), int(b.y), Vector2i(int(b.w), int(b.h)))
	var claim: bool = String(b.kind) == Outposts.KIND or int(c.claim_op(b)) != 0
	row("INFO", tag, "reach (sim)", "unreachable=%s no_walk_route=%s in_claim=%s dist_home=%d" % [unr, cut, claim,
		dist_home(c.center(b))])
	if not unr:
		ok(tag, "reachable (sim): no red line", not panel.contains("can't reach"), "panel='%s'" % panel.left(300))
		return
	ok(tag, "unreachable (sim): the red line says so", panel.contains("can't reach this") or panel.contains("can't reach anything"),
		"panel='%s'" % panel.left(300))
	if cut and claim:
		# v0.2.3 crew boats: an island claim is reached by boat; the red line adds why when no crossing exists yet.
		var want: String = ColonyHud.no_walk_route_line(c, b)
		if want != "":
			ok(tag, "no walk and no crossing (sim): the panel says why and what to do", want.begins_with("Crews can't get here") \
				and panel.contains(want), "want '%s' panel='%s'" % [want, panel.left(400)])
		else:
			ok(tag, "no walk but crews sail (sim): the panel doesn't say they can't get here",
				not panel.contains("Crews can't get here"), "panel='%s'" % panel.left(400))
	elif not cut:
		ok(tag, "a walking route exists (sim): the panel doesn't claim crews can't get here",
			not panel.contains("Crews can't get here"), "panel='%s'" % panel.left(400))

## The first top-left tile (rows from the claim centre outward) where the sim takes a dock: inside the claim, out of
## the home square. (-1, -1) = none.
func _dock_spot(cc: Vector2i, rr: int) -> Vector2i:
	for d in range(3, rr):
		for dy in range(-d, d + 1):
			for dx in ([-d, d] if absi(dy) != d else range(-d, d + 1)):
				var t := Vector2i(Defs.wrap_x(cc.x + dx), cc.y + dy)
				if dx * dx + dy * dy > rr * rr or dist_home(t) <= R + 2:
					continue
				if main.my_placement_error("dock", t.x, t.y) == "":
					return t
	return Vector2i(-1, -1)

func _count(kind: String) -> int:
	var n := 0
	for b in c.buildings:
		if String(b.kind) == kind:
			n += 1
	return n

func _find(kind: String) -> int:
	var id := 0
	for b in c.buildings:
		if String(b.kind) == kind:
			id = int(b.id)
	return id

func _panel_text() -> String:
	var parts: Array = []
	var stack: Array = [main.hud_colony]
	while not stack.is_empty():
		var n = stack.pop_back()
		for ch in n.get_children():
			stack.append(ch)
		if (n is Label or n is RichTextLabel) and n.is_visible_in_tree() and String(n.text) != "":
			parts.append(String(n.text))
	return " | ".join(parts)

# --- Run ----------------------------------------------------------------------------------------------------------

func _run() -> void:
	await _frames(30)
	build_world()
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	bl = main.border_layer
	s.paused = true
	main._set_zoom(0.75)
	main.mouse_override = root.get_visible_rect().size * 0.5
	await settle()
	if not ok("setup", "border layer present", bl != null, "main.border_layer=%s" % bl):
		_finish()
		return
	await case_own()
	await case_rival()
	await case_outpost()
	await case_island()
	_finish()

func _finish() -> void:
	print("OUTPOSTS SUMMARY res=%s pass=%d fail=%d skip=%d errors=%d shots=%d" % [tag, counts.PASS, counts.FAIL,
		counts.SKIP, errs.count, nshot])
	quit(0 if counts.FAIL == 0 and errs.count == 0 else 1)

extends SceneTree
## Lane v021-courier: swimming couriers driven through the REAL letters UI in the running game (main.tscn).
## The player's path: the HUD's Letters button (a real mouse click), the mailbox's "Write a letter", the To picker,
## the letter box, the gift picker and +, then Send. The road is found by the dialog's own CourierRoute.Job (stepped
## per frame, STEP_US); nothing here sends a sim command itself. The sim is held paused between steps.
##
## One seeded world, painted so each case is unambiguous (grass band around the home, buildings never touched):
##   river  "Mom" 86 tiles east, a 3-tile river across the whole band at +50..+52: the courier swims it.
##          Shots: mid-swim (world, zoom 0.25) and the map after the courier is home (the revealed strip).
##          Checks: sent, wet tiles = the river only, run <= 8, live on MY map mid-swim, the strip past my hero's
##          sight explored on MY map afterwards and narrow, the other players' maps untouched, the gift arrives whole.
##   sea    "Gran" on a small island ringed by 16 tiles of water: the red reason "Too much open water between you
##          and Gran. It needs a bridge or a boat.", no ETA line, nothing sent, the dialog stays open. Shot.
##   lake   "Kit" 86 tiles west behind a 19-wide lake: sent, no swim, the courier walks round it. Shot mid-detour.
##   fit    the dialog's labels inside the viewport and the panel, no line cut off.
##   slice  a fresh Job per case stepped with STEP_US: per-step wall time (median / p95 / max).
##
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/courier_qa.gd --no-title -- --out=shots --tag=1280x720
## Cloud: tools/qa/cloud_courier.sh (xvfb so the real UI draws).
## Output: "COURIER PASS <name>" / "COURIER FAIL <name> <why>", "COURIER INFO ..." lines, every shot
## "COURIER SHOT <path> <size>", then "COURIER SUMMARY pass=N fail=M shots=K res=<tag>". Exit 0 when fail == 0.

const Defs = preload("res://sim/defs.gd")
const SimS = preload("res://sim/sim.gd")
const CR = preload("res://sim/courier_route.gd")
const Letters = preload("res://sim/letters.gd")
const LettersUI = preload("res://ui/letters/letters_ui.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")
const WriteDialog = preload("res://ui/letters/write_dialog.gd")

const SEED := 5150
const SETTLE_S := 0.5
const W := Defs.Terrain.WATER
const G := Defs.Terrain.GRASS
const RIVER_X0 := 50          # river columns (dx from my home): 50..52
const RIVER_X1 := 52
const LAKE_X0 := -62          # lake: dx -62..-44, dy -16..16
const LAKE_X1 := -44
const LAKE_R := 16
const SEA_DY := 72            # Gran's island centre (dy, signed by room); island radius 7, water out to 24
const FAR_DX := 58            # strip checks: tiles this far east of my home are past my hero's and colonists' sight

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("COURIER error: %s:%d: %s" % [file, line, why if why != "" else code])

class FakeSession extends RefCounted:
	signal roster_changed
	signal pings_changed
	signal sys_line(line: Dictionary)
	var role := "host"
	var world := "Courier Bay"
	var code := "BAY-5150"
	var my_pid := 0
	var list: Array = []
	var sys_lines: Array = []
	func world_title() -> String:
		return world
	func players_info() -> Array:
		return list.duplicate(true)
	func kick(_pid: int) -> String:
		return ""
	func ban(_pid: int) -> String:
		return ""
	func rotate_code() -> String:
		return code

var main
var s
var lui
var out := "shots"
var tag := "x"
var errs := Errs.new()
var npass := 0
var nfail := 0
var nshot := 0
var h0 := Vector2i.ZERO
var sea_dir := 1
var mom := Vector2i.ZERO
var kit := Vector2i.ZERO
var gran := Vector2i.ZERO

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

## n sim ticks now (no frames between): the sim stays paused for the UI.
func run_ticks(n: int) -> void:
	s.paused = false
	for i in n:
		s.step()
	s.paused = true

func ok(name: String, cond: bool, why := "") -> bool:
	if cond:
		npass += 1
		print("COURIER PASS %s" % name)
	else:
		nfail += 1
		print("COURIER FAIL %s %s" % [name, why])
	return cond

func info(t: String) -> void:
	print("COURIER INFO " + t)

func shot(name: String) -> String:
	await _frames(2)
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("courier_%s_%s.png" % [name, tag])
	img.save_png(p)
	nshot += 1
	print("COURIER SHOT %s %s" % [p, img.get_size()])
	return p

## Fires a button the way govqa does ("" = pressed) or says why it could not be.
func press(b) -> String:
	if b == null:
		return "missing"
	if not b.is_visible_in_tree():
		return "hidden"
	if b.disabled:
		return "disabled"
	b.pressed.emit()
	return ""

## A real left click at the control's centre (viewport coordinates through its canvas transform).
func click(c: Control) -> void:
	var at: Vector2 = c.get_global_transform_with_canvas() * (c.size * 0.5)
	var mv := InputEventMouseMotion.new()
	mv.position = at
	mv.global_position = at
	root.push_input(mv, true)
	await process_frame
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = at
		e.global_position = at
		root.push_input(e, true)
		await process_frame

func tile_at(dx: int, dy: int) -> Vector2i:
	return Vector2i(Defs.wrap_x(h0.x + dx), h0.y + dy)

func paint(x0: int, y0: int, x1: int, y1: int, terr: int, skip_blocked := true) -> void:
	var w = s.world
	for y: int in range(y0, y1 + 1):
		if h0.y + y < 0 or h0.y + y >= Defs.WORLD_H:
			continue
		for x: int in range(x0, x1 + 1):
			var t := tile_at(x, y)
			if skip_blocked and w.blocked.has(Defs.tkey(t.x, t.y)):
				continue
			w.tile(t.x, t.y)            # load (generate) the chunk first: set_tile only edits cached chunks
			w.set_tile(t.x, t.y, terr)

func state(pid: int, t: Vector2i) -> int:
	var e = s.players[pid].explore
	return int(e.tile_state(t.x, t.y)) if e != null else -1

func courier_of(to: int):
	for c in s.letters.couriers:
		if int(c.pid) == 0 and int(c.to) == to:
			return c
	return null

func letter_of(id: int):
	for l in s.letters.letters:
		if int(l.id) == id:
			return l
	return null

# --- The world --------------------------------------------------------------------------------------------------

func build_world() -> void:
	s = SimS.new()
	s.new_game(SEED)
	s.players[0].name = "Owen"
	h0 = s.players[0].colony.home
	sea_dir = 1 if h0.y + SEA_DY + 30 < Defs.WORLD_H else -1
	# Grass band (my home's buildings and anything built stay as they are), then the water.
	paint(-100, -48, 100, 48, G)
	paint(RIVER_X0, -48, RIVER_X1, 48, W)
	paint(LAKE_X0, -LAKE_R, LAKE_X1, LAKE_R, W)
	var sy: int = sea_dir * SEA_DY
	paint(-24, sy - 24, 24, sy + 24, W)
	paint(-7, sy - 7, 7, sy + 7, G)
	mom = tile_at(86, 0)
	kit = tile_at(-86, 0)
	gran = tile_at(0, sy)
	var pm = s.add_player("Mom", "Free Folk", 1, mom)
	var pk = s.add_player("Kit", "Free Folk", 2, kit)
	var pg = s.add_player("Gran", "Free Folk", 3, gran)
	ok("world_players", pm != null and pk != null and pg != null and s.players.size() == 4,
		"add_player failed: %s %s %s" % [pm, pk, pg])
	if s.letters == null:
		s.letters = Letters.new()
	info("seed=%d home=%s mom=%s kit=%s gran=%s sea_dir=%d" % [SEED, h0, mom, kit, gran, sea_dir])

# --- The real path through the UI -------------------------------------------------------------------------------

## Letters button (real click) -> mailbox -> Write -> To = pid. Returns the open dialog or null.
func open_write_to(pid: int, cn: String):
	var b: Control = lui.button
	if not ok("%s_button_visible" % cn, b != null and b.is_visible_in_tree(), "Letters button not on the HUD"):
		return null
	await click(b)
	await _frames(3)
	if not ok("%s_click_opens_desk" % cn, lui.desk.is_open(), "a real click on Letters did not open the desk"):
		press(b)
		await _frames(3)
	press(lui.desk.tab_letters)          # civs-b2: the mailbox is the desk's Letters tab
	await _frames(3)
	if not ok("%s_letters_tab" % cn, lui.mailbox.is_open(), "the Letters tab did not show the mailbox"):
		return null
	var wb = lui.mailbox.find_child("Write", true, false)
	var pr := press(wb)
	await _frames(3)
	var wd = lui.write_dialog
	if not ok("%s_write_opens" % cn, pr == "" and wd.is_open(), "Write: %s, dialog open=%s" % [pr, wd.is_open()]):
		return null
	lui.desk.close()                     # the desk stays open under the dialog; the cases want the map after Send
	var i: int = wd._pids.find(pid)
	if i < 0:
		ok("%s_to_listed" % cn, false, "pid %d not in To (%s)" % [pid, wd._pids])
		return null
	wd.to_pick.select(i)
	wd.to_pick.item_selected.emit(i)
	await _frames(2)
	ok("%s_to_picked" % cn, wd.to == pid, "to=%d" % wd.to)
	return wd

func write_body(wd, text: String) -> void:
	wd.body.text = text
	wd.body.text_changed.emit()
	await _frames(2)

## Press Send, then wait (frames) until the dialog closes (sent) or shows a road error. true = it closed.
func send_and_wait(wd, cn: String) -> bool:
	var pr := press(wd.send_btn)
	if not ok("%s_send_pressed" % cn, pr == "", "Send: %s (reason '%s')" % [pr, wd.reason()]):
		return false
	for f in 1200:
		await process_frame
		if wd.is_routing():      # lane fs-fix-ui: the dialog closes on Send while the road is found
			continue
		if not wd.is_open() or wd.route_error != "":
			break
	return not wd.is_open()

## A fresh Job (same world, same homes) stepped with the dialog's STEP_US: wall time per step.
func slice_check(cn: String, a: Vector2i, b: Vector2i) -> void:
	var j = CR.Job.new(s.world, a, b)
	var times: Array = []
	var guard := 0
	while guard < 20000:
		guard += 1
		var t0 := Time.get_ticks_usec()
		var fin: bool = j.step(WriteDialog.STEP_US)
		times.append(Time.get_ticks_usec() - t0)
		if fin:
			break
	times.sort()
	var n := times.size()
	var med: int = times[n / 2]
	var p95: int = times[mini(n - 1, n * 95 / 100)]
	var mx: int = times[n - 1]
	var over := 0
	for t in times:
		if int(t) > WriteDialog.STEP_US + 500:
			over += 1
	info("slice %s steps=%d median_us=%d p95_us=%d max_us=%d over_step+500=%d step_us=%d reason=%d keys=%d" % [cn, n, med,
		p95, mx, over, WriteDialog.STEP_US, int(j.reason), j.keys.size()])
	ok("slice_%s" % cn, p95 <= WriteDialog.STEP_US + 600, "p95 %d us > STEP_US %d + 600" % [p95, WriteDialog.STEP_US])

func label_fits(cn: String, l: Label, panel: Control) -> void:
	var vp: Rect2 = root.get_visible_rect()
	var r: Rect2 = Rect2(l.get_global_transform_with_canvas() * Vector2.ZERO, l.size)
	var pr: Rect2 = Rect2(panel.get_global_transform_with_canvas() * Vector2.ZERO, panel.size)
	var lines: int = l.get_line_count()
	var vis: int = l.get_visible_line_count()
	info("fit %s label rect=%s panel=%s viewport=%s lines=%d visible=%d text='%s'" % [cn, r, pr, vp.size, lines, vis, l.text])
	ok("fit_%s" % cn, vp.encloses(r.grow(-0.5)) and pr.encloses(r.grow(-0.5)) and vis >= lines,
		"rect %s panel %s viewport %s lines %d visible %d" % [r, pr, vp.size, lines, vis])

# --- Cases ------------------------------------------------------------------------------------------------------

func case_sea() -> void:
	var sends0: int = lui.write_dialog.sends
	var nc: int = s.letters.couriers.size()
	var wd = await open_write_to(3, "sea")
	if wd == null:
		return
	await write_body(wd, "Are you out there on your island?")
	var closed: bool = await send_and_wait(wd, "sea")
	await settle()
	var want := LettersView.no_route_text("Gran", CR.R_WATER)
	ok("sea_not_sent", not closed and wd.sends == sends0, "dialog closed=%s sends %d -> %d" % [closed, sends0, wd.sends])
	ok("sea_reason", wd.route_error == want and wd.reason_label.is_visible_in_tree() and wd.reason_label.text == want,
		"route_error '%s' label visible=%s text '%s'" % [wd.route_error, wd.reason_label.is_visible_in_tree(), wd.reason_label.text])
	ok("sea_no_eta", not wd.travel_label.is_visible_in_tree(), "ETA line shown: '%s'" % wd.travel_label.text)
	label_fits("sea_reason", wd.reason_label, wd.panel)
	await shot("sea_reason")
	run_ticks(4)
	await _frames(2)
	ok("sea_no_courier", s.letters.couriers.size() == nc and courier_of(3) == null, "couriers %d -> %d" % [nc, s.letters.couriers.size()])
	press(wd.cancel_btn)
	await _frames(2)
	slice_check("sea", h0, gran)

func case_river() -> void:
	# Before: the strip past my sight is dark on every map (my map: nothing past FAR_DX; the others' too).
	var far_tiles: Array = []
	for dx in range(FAR_DX, FAR_DX + 15, 3):
		far_tiles.append(tile_at(dx, 0))
	var pre := ""
	for t in far_tiles:
		for pid in [0, 2, 3]:
			if state(pid, t) != 0:
				pre += " p%d@%s=%d" % [pid, t, state(pid, t)]
	info("river pre-dark check:%s" % (pre if pre != "" else " all dark"))
	var wd = await open_write_to(1, "river")
	if wd == null:
		return
	await write_body(wd, "Swimming over with some logs for the new hall!")
	# The gift through the real pickers: logs if there are any free, else the first giftable.
	var gi := -1
	for i in wd._gifts.size():
		if String(wd._gifts[i][0]) == "logs" and int(wd._gifts[i][2]) >= 5:
			gi = i + 1
	if gi < 0 and not wd._gifts.is_empty():
		gi = 1
	if gi > 0:
		wd.gift_pick.select(gi)
		wd.gift_pick.item_selected.emit(gi)
		for k in 4:
			press(wd.plus_btn)
		await _frames(2)
	info("river gift res='%s' amount=%d travel='%s' visible=%s" % [wd.res, wd.amount, wd.travel_label.text,
		wd.travel_label.is_visible_in_tree()])
	label_fits("river_travel", wd.travel_label, wd.panel)
	await shot("river_write")
	var closed: bool = await send_and_wait(wd, "river")
	ok("river_sent", closed and wd.route_error == "", "closed=%s route_error '%s'" % [closed, wd.route_error])
	run_ticks(2)
	var c = courier_of(1)
	if not ok("river_courier_out", c != null, "no courier to Mom after Send"):
		return
	var keys: PackedInt32Array = c.path
	var wet: Array = []
	for k in keys:
		var t := Defs.key_tile(k)
		if s.world.terrain_peek(t.x, t.y) == W:
			wet.append(Defs.wrap_dx(t.x, h0.x))
	var mr: int = CR.max_run(CR.wet_of(s.world, keys))
	info("river route steps=%d wet_dx=%s max_run=%d leg_ticks=%d" % [keys.size(), wet, mr, s.letters.leg_end(c) - int(c.t0)])
	var in_river := not wet.is_empty()
	for dx in wet:
		if int(dx) < RIVER_X0 or int(dx) > RIVER_X1:
			in_river = false
	ok("river_swims", in_river and mr >= 3 and mr <= CR.SWIM_RUN, "wet dx %s max_run %d" % [wet, mr])
	var lt = letter_of(int(c.letter))
	var gift_n: int = int(lt.n) if lt != null else -1
	# Mid-swim: step until the courier stands on water, then one reveal stride more.
	var limit: int = s.letters.leg_end(c)
	var swim_t := Vector2i(-1, -1)
	while int(s.tick) < limit:
		run_ticks(2)
		var t: Vector2i = s.letters.tile_at(c, int(s.tick))
		if s.world.terrain_peek(t.x, t.y) == W:
			swim_t = t
			break
	if not ok("river_mid_swim", swim_t.x >= 0, "the courier never stood on water"):
		return
	run_ticks(4)
	main._set_zoom(0.25)
	await settle()
	var here: Vector2i = s.letters.tile_at(c, int(s.tick))
	info("river mid-swim tick=%d tile=%s dx=%d terrain=%d my_state=%d kit=%d gran=%d" % [s.tick, here,
		Defs.wrap_dx(here.x, h0.x), s.world.terrain_peek(here.x, here.y), state(0, here), state(2, here), state(3, here)])
	ok("river_swim_live_on_my_map", state(0, here) == 2, "my state at the courier %d" % state(0, here))
	ok("river_swim_not_on_others", state(2, here) == 0 and state(3, here) == 0,
		"Kit %d Gran %d at the courier" % [state(2, here), state(3, here)])
	await shot("river_swim")
	# On to Mom and home again.
	var guard := 0
	while courier_of(1) != null and guard < 400:
		run_ticks(30)
		guard += 1
	ok("river_courier_home", courier_of(1) == null, "still on the road at tick %d" % s.tick)
	lt = letter_of(int(c.letter))
	info("river letter state=%s n=%d got=%d" % [lt.state if lt != null else "?", gift_n, int(lt.got) if lt != null else -2])
	ok("river_delivered", lt != null and String(lt.state) == "delivered", "letter %s" % [lt])
	if gift_n > 0:
		ok("river_gift_whole", lt != null and int(lt.got) == gift_n, "sent %d got %s" % [gift_n, lt.got if lt != null else "?"])
	# The strip past my sight: explored on MY map, narrow, dark on Kit's and Gran's.
	var mine := 0
	var narrow_bad := ""
	var others_bad := ""
	var nfar := 0
	for k in keys:
		var t := Defs.key_tile(k)
		var dx := Defs.wrap_dx(t.x, h0.x)
		if dx < FAR_DX or dx > FAR_DX + 14:
			continue
		nfar += 1
		if state(0, t) >= 1:
			mine += 1
		var off := Vector2i(t.x, t.y + 24 * sea_dir * -1)
		if state(0, off) != 0:
			narrow_bad += " %s=%d" % [off, state(0, off)]
		if state(2, t) != 0 or state(3, t) != 0:
			others_bad += " %s kit=%d gran=%d" % [t, state(2, t), state(3, t)]
	info("river strip far_tiles=%d explored_on_mine=%d" % [nfar, mine])
	ok("river_strip_on_my_map", nfar > 0 and mine == nfar, "%d of %d far route tiles explored on my map" % [mine, nfar])
	ok("river_strip_narrow", narrow_bad == "", "my map explored 24 tiles off the road:%s" % narrow_bad)
	ok("river_strip_not_on_others", others_bad == "", others_bad)
	main._set_zoom(2.0)
	main.open_map()
	main.map_view.center_on(float(h0.x + 45), float(h0.y))
	await settle()
	await shot("river_map")
	main.close_map()
	await settle()
	slice_check("river", h0, mom)

func case_lake() -> void:
	var wd = await open_write_to(2, "lake")
	if wd == null:
		return
	await write_body(wd, "Walking the long way round the lake.")
	var closed: bool = await send_and_wait(wd, "lake")
	ok("lake_sent", closed and wd.route_error == "", "closed=%s route_error '%s'" % [closed, wd.route_error])
	run_ticks(2)
	var c = courier_of(2)
	if not ok("lake_courier_out", c != null, "no courier to Kit after Send"):
		return
	var keys: PackedInt32Array = c.path
	var nwet := 0
	var max_dy := 0
	var at_dy := -1
	for i in keys.size():
		var t := Defs.key_tile(keys[i])
		if s.world.terrain_peek(t.x, t.y) == W:
			nwet += 1
		var dx := Defs.wrap_dx(t.x, h0.x)
		if dx >= LAKE_X0 and dx <= LAKE_X1 and absi(t.y - h0.y) > max_dy:
			max_dy = absi(t.y - h0.y)
			at_dy = i
	info("lake route steps=%d wet=%d max_dy_beside_lake=%d" % [keys.size(), nwet, max_dy])
	ok("lake_walks_round", nwet == 0 and max_dy > LAKE_R, "wet %d max |dy| %d (lake half-height %d)" % [nwet, max_dy, LAKE_R])
	# Step until the courier is at the widest point of the detour, then shoot it.
	if at_dy >= 0:
		var want := Defs.key_tile(keys[at_dy])
		var limit: int = s.letters.leg_end(c)
		while int(s.tick) < limit:
			run_ticks(4)
			if s.letters.tile_at(c, int(s.tick)) == want:
				break
	main._set_zoom(0.25)
	await settle()
	var here: Vector2i = s.letters.tile_at(c, int(s.tick))
	info("lake shot tick=%d tile=%s dx=%d dy=%d" % [s.tick, here, Defs.wrap_dx(here.x, h0.x), here.y - h0.y])
	await shot("lake_detour")
	main._set_zoom(2.0)
	slice_check("lake", h0, kit)

# --- Run --------------------------------------------------------------------------------------------------------

func _run() -> void:
	await _frames(30)
	build_world()
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.mouse_override = Vector2(4, 4)
	s.paused = true
	var sess := FakeSession.new()
	sess.list = [_p(0, "Owen", true, true), _p(1, "Mom", true), _p(2, "Kit", true), _p(3, "Gran", true)]
	main.hud.bind_session(sess)
	if main.letters_ui == null:
		main.letters_ui = LettersUI.new()
		main.add_child(main.letters_ui)
	lui = main.letters_ui
	lui.attach(main, sess)
	await settle()
	run_ticks(30)
	await settle()
	await case_sea()
	await case_river()
	await case_lake()
	if errs.count > 0:
		ok("script_errors", false, "%d engine/script errors logged" % errs.count)
	print("COURIER SUMMARY pass=%d fail=%d shots=%d res=%s" % [npass, nfail, nshot, tag])
	quit(0 if nfail == 0 else 1)

static func _p(pid: int, nm: String, on: bool, me := false) -> Dictionary:
	return {"pid": pid, "name": nm, "civ": "Free Folk", "color": pid, "online": on, "host": me, "me": me,
		"banned": false, "ping": 40 if on and not me else -1, "late": false}

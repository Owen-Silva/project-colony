extends SceneTree
## Lane v023-j2: the write dialog's "Send by" picker driven through the REAL letters UI in the running game (main.tscn).
## The player's path: the HUD's Letters button (a real mouse click), the mailbox's "Write a letter", the To / By / gift
## pickers (real clicks on each OptionButton), +, then a real click on Send. Nothing here sends a letter command itself:
## every letter that travels was handed to main._enq by the dialog's own _send_now. The sim is held paused between steps.
##
## One seeded world, painted so each case is unambiguous (a grass band round the home, buildings never touched):
##   "Sam"  90 tiles east. A 6-wide channel (barge water, never deep) runs from my berth to Sam's berth; both of us own
##          a dock, a harbour and an airport (Transport.add_port on the channel, geometry only, as the sim checks).
##   "Ned"  86 tiles west. A dock and a harbour on a closed pond (no water route to me), no airport.
## Cases: no port (before my ports exist: each greyed mode's tooltip and the inline reason = the sim's event), foot,
## barge (the "Finding a water route" state, then the travel time from the planned route), ship, gift over the cap (80
## logs by barge), MAX_OUT (the 4th letter), plane (fuel line, heavy goods, short of fuel, then sent), their side has no
## port (plane to Ned: the sim's "goes on foot" line, a foot refusal prefixed by it, then sent on foot), no water route
## (ship to Ned), close drops the plan. Every refusal is compared with the event the real sim posts for the same command
## (main._enqueue_ui_command, read in the same frame). Every sent letter is run to delivery and its gift checked whole.
## Fit: the panel, its labels and buttons inside the viewport at each resolution.
##
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/letters_qa.gd --no-title -- --out=shots --tag=1280x720
## Cloud: tools/cloud_letters_qa.sh. Output: "LETTERSQA PASS/FAIL/INFO/SHOT" lines, then
## "LETTERSQA SUMMARY pass=N fail=M shots=K errors=E res=<tag>". Exit 0 when fail == 0.

const Defs = preload("res://sim/defs.gd")
const SimS = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Letters = preload("res://sim/letters.gd")
const LettersUI = preload("res://ui/letters/letters_ui.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")
const WriteDialog = preload("res://ui/letters/write_dialog.gd")
const Transport = preload("res://sim/transport/transport.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const AirRoute = preload("res://sim/transport/air_route.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")

const SEED := 5150
const SETTLE_S := 0.4
const W := Defs.Terrain.WATER
const G := Defs.Terrain.GRASS
const SAM_DX := 90
const NED_DX := -86
const CH_DY := 20             # channel rows CH_DY..CH_DY+5 (signed by sd)
const R := Defs.Res

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("LETTERSQA error: %s:%d: %s" % [file, line, why if why != "" else code])

class FakeSession extends RefCounted:
	signal roster_changed
	signal pings_changed
	signal sys_line(line: Dictionary)
	var role := "host"
	var world := "Letter Bay"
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
var sd := 1                   # the channel's side (+1 south, -1 north): the one with no deep water under it
var b_me := Vector2i.ZERO
var b_sam := Vector2i.ZERO
var b_ned := Vector2i.ZERO
var sent: Array = []          # [letter id, to, mode, res, n, case]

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
	s.paused = false
	for i in n:
		s.step()
	s.paused = true

func ok(name: String, cond: bool, why := "") -> bool:
	if cond:
		npass += 1
		print("LETTERSQA PASS %s" % name)
	else:
		nfail += 1
		print("LETTERSQA FAIL %s %s" % [name, why])
	return cond

func info(t: String) -> void:
	print("LETTERSQA INFO " + t)

func shot(name: String) -> String:
	await _frames(3)
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("letters_%s_%s.png" % [name, tag])
	img.save_png(p)
	nshot += 1
	print("LETTERSQA SHOT %s %s" % [p, img.get_size()])
	return p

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

## A real click on the OptionButton (its popup opens), then item i the way a popup pick lands (select + item_selected).
func pick(o: OptionButton, i: int) -> void:
	await click(o)
	await _frames(2)
	var pop := o.get_popup()
	if pop != null and pop.visible:
		pop.hide()
	o.select(i)
	o.item_selected.emit(i)
	await _frames(2)

func view() -> Rect2:
	return Rect2(Vector2.ZERO, root.get_visible_rect().size)

func tile_at(dx: int, dy: int) -> Vector2i:
	return Vector2i(Defs.wrap_x(h0.x + dx), h0.y + dy)

func paint(x0: int, y0: int, x1: int, y1: int, terr: int) -> void:
	var w = s.world
	for y: int in range(mini(y0, y1), maxi(y0, y1) + 1):
		if h0.y + y < 0 or h0.y + y >= Defs.WORLD_H:
			continue
		for x: int in range(x0, x1 + 1):
			var t := tile_at(x, y)
			if w.blocked.has(Defs.tkey(t.x, t.y)):
				continue
			w.tile(t.x, t.y)
			w.set_tile(t.x, t.y, terr)

## Public goods from outside (as Colony.deposit_goods, past the room cap): the citizens' ledger stays whole.
func give(pid: int, r: int, n: int) -> void:
	var c = s.players[pid].colony
	c.stock[r] = int(c.stock[r]) + n
	if c.cit != null:
		c.cit.deposit(0, r, n)

func letter_of(id: int):
	for l in s.letters.letters:
		if int(l.id) == id:
			return l
	return null

func cmd_for(to: int, mode: int, text: String, res := "", n := 0, pts: Array = []) -> Dictionary:
	return Commands.letter(int(s.tick), to, Letters.clean(text), res, n, "", mode, pts)

## What the real sim says to me for `cmd` (main._enqueue_ui_command, read in the same frame as the step that applied
## it: main's 4 Hz HUD beat toasts and clears sim.events). For refusals (a refused letter changes nothing).
func sim_says(cmd: Dictionary) -> String:
	s.events.clear()
	s.event_to.clear()
	main._enqueue_ui_command(cmd)
	for i in 30:
		run_ticks(1)
		for k in s.events.size():
			var to := int(s.event_to[k]) if k < s.event_to.size() else -1
			if to == 0 or to == -1:
				return String(s.events[k])
	return "(no event)"

func gift_index(wd, id: String) -> int:
	for i in wd._gifts.size():
		if String(wd._gifts[i][0]) == id:
			return i + 1
	return -1

## Mode item index in the picker.
func mi(m: int) -> int:
	return WriteDialog.MODES.find(m)

func wait_plan(wd, cn: String) -> void:
	for f in 3000:
		if not wd.is_planning():
			break
		await process_frame
	await _frames(2)
	ok("%s_plan_done" % cn, not wd.is_planning(), "still planning after 3000 frames")
	info("%s plan rc=%d pts=%d key=%s" % [cn, int(wd.plan_rc), (wd.plan_pts as Array).size(), wd.plan_key])

## A refusal shown inline before Send == the sim's event for the same command; Send off.
func same_as_sim(cn: String, wd, cmd: Dictionary) -> void:
	var shown: String = wd.reason_label.text
	var said := sim_says(cmd)
	ok("%s_reason_is_sim_event" % cn, shown != "" and shown == said, "screen '%s' sim '%s'" % [shown, said])
	ok("%s_send_off" % cn, wd.send_btn.disabled and wd.reason_label.is_visible_in_tree(), "Send disabled=%s" % wd.send_btn.disabled)

func fits(cn: String, wd) -> void:
	var vp := view().grow(0.5)
	var pr: Rect2 = wd.panel.get_global_rect()
	ok("fit_%s_panel" % cn, vp.encloses(pr), "panel %s view %s" % [pr, view()])
	for l: Label in [wd.title_label, wd.how_label, wd.travel_label, wd.fuel_label, wd.reason_label]:
		if not l.is_visible_in_tree() or l.text == "":
			continue
		var r := l.get_global_rect()
		ok("fit_%s_%s" % [cn, l.name if l.name != "" else "label"], pr.grow(0.5).encloses(r) and vp.encloses(r)
			and l.get_visible_line_count() >= l.get_line_count(),
			"'%s' rect %s panel %s lines %d visible %d" % [l.text, r, pr, l.get_line_count(), l.get_visible_line_count()])
	for c: Control in [wd.mode_pick, wd.to_pick, wd.gift_pick, wd.plus_btn, wd.send_btn, wd.cancel_btn]:
		var r := c.get_global_rect()
		var ms := c.get_combined_minimum_size()
		ok("fit_%s_%s" % [cn, c.name if c.name != "" else "ctl"], c.is_visible_in_tree() and pr.grow(0.5).encloses(r)
			and r.size.x >= ms.x - 0.5 and r.size.y >= ms.y - 0.5, "rect %s min %s panel %s" % [r, ms, pr])
	# The picked gift's name must show whole (clip_text would hide it silently on a narrow phone).
	var gp: OptionButton = wd.gift_pick
	var gfont: Font = gp.get_theme_font(&"font")
	var gsize: int = gp.get_theme_font_size(&"font_size")
	var tw: float = gfont.get_string_size(gp.text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, gsize).x
	var arrow: Texture2D = gp.get_theme_icon(&"arrow")
	var sbn: StyleBox = gp.get_theme_stylebox(&"normal")
	var need: float = tw
	if arrow != null:
		need += float(arrow.get_width())
	if sbn != null:
		need += sbn.get_minimum_size().x
	ok("fit_%s_gift_text" % cn, gp.size.x >= need - 0.5, "'%s' needs %.0f has %.0f" % [gp.text, need, gp.size.x])

# --- The world ----------------------------------------------------------------------------------------------------

func deep_count(dy0: int) -> int:
	var n := 0
	for y in range(dy0, dy0 + 6 * signi(dy0), signi(dy0)):
		for x in range(-2, SAM_DX + 6):
			var t := tile_at(x, y)
			if WaterRoute.is_deep(s.world, t.x, t.y):
				n += 1
	return n

func build_world() -> void:
	s = SimS.new()
	s.new_game(SEED)
	s.players[0].name = "Owen"
	h0 = s.players[0].colony.home
	var dn := deep_count(-CH_DY) if h0.y - CH_DY - 8 >= 0 else 99999
	var ds := deep_count(CH_DY) if h0.y + CH_DY + 8 < Defs.WORLD_H else 99999
	sd = 1 if ds <= dn else -1
	paint(-100, -48, 100, 48, G)
	paint(-2, sd * CH_DY, SAM_DX + 5, sd * (CH_DY + 5), W)           # the channel, my berth to Sam's
	paint(NED_DX - 6, sd * (CH_DY - 2), NED_DX + 6, sd * (CH_DY + 5), W)   # Ned's closed pond
	var ps = s.add_player("Sam", "Free Folk", 1, tile_at(SAM_DX, 0))
	var pn = s.add_player("Ned", "Free Folk", 2, tile_at(NED_DX, 0))
	ok("world_players", ps != null and pn != null and s.players.size() == 3, "add_player: %s %s" % [ps, pn])
	if s.letters == null:
		s.letters = Letters.new()
	b_me = tile_at(4, sd * (CH_DY + 2))
	b_sam = tile_at(SAM_DX - 2, sd * (CH_DY + 2))
	b_ned = tile_at(NED_DX, sd * (CH_DY + 1))
	info("seed=%d home=%s sd=%d deep(n,s)=%d,%d berths me=%s sam=%s ned=%s" % [SEED, h0, sd, dn, ds, b_me, b_sam, b_ned])

func add_ports() -> void:
	if s.transport == null:
		s.transport = Transport.new()
	var land_me := tile_at(4, sd * (CH_DY - 2))
	var land_sam := tile_at(SAM_DX - 2, sd * (CH_DY - 2))
	var land_ned := tile_at(NED_DX, sd * (CH_DY - 4))
	for k in [DT.P_DOCK, DT.P_HARBOUR, DT.P_AIRPORT]:
		s.transport.add_port(s, 0, k, 0, b_me, land_me)
		s.transport.add_port(s, 1, k, 0, b_sam, land_sam)
	for k in [DT.P_DOCK, DT.P_HARBOUR]:
		s.transport.add_port(s, 2, k, 0, b_ned, land_ned)
	give(0, R.LOGS, 300)
	give(0, R.WOOL, 120)
	info("ports %d; logs %d wool %d fuel %d" % [s.transport.ports.size(), int(s.players[0].colony.stock[R.LOGS]),
		int(s.players[0].colony.stock[R.WOOL]), Letters.fuel_have(s.players[0].colony)])

# --- The real path through the UI ---------------------------------------------------------------------------------

func open_write_to(pid: int, cn: String):
	var b: Control = lui.button
	if not ok("%s_button_visible" % cn, b != null and b.is_visible_in_tree(), "Letters button not on the HUD"):
		return null
	await click(b)
	await _frames(3)
	if not lui.desk.is_open():
		info("%s: a click on Letters did not open the desk; pressed by signal" % cn)
		b.pressed.emit()
		await _frames(3)
	lui.desk.tab_letters.pressed.emit()  # civs-b2: the mailbox is the desk's Letters tab
	await _frames(3)
	var wb = lui.mailbox.write_btn
	if wb != null and wb.is_visible_in_tree() and not wb.disabled:
		wb.pressed.emit()
	await _frames(3)
	var wd = lui.write_dialog
	if not ok("%s_write_opens" % cn, wd.is_open(), "write dialog not open"):
		return null
	lui.desk.close()                     # it stays open under the dialog; the cases want the map after Send
	ok("%s_opens_on_foot" % cn, wd.mode == DT.M_FOOT and wd.mode_pick.selected == 0, "mode %d sel %d" % [wd.mode, wd.mode_pick.selected])
	var i: int = wd._pids.find(pid)
	if not ok("%s_to_listed" % cn, i >= 0, "pid %d not in To (%s)" % [pid, wd._pids]):
		return null
	await pick(wd.to_pick, i)
	ok("%s_to_picked" % cn, wd.to == pid, "to=%d" % wd.to)
	return wd

func write_body(wd, text: String) -> void:
	wd.body.text = text
	wd.body.text_changed.emit()
	await _frames(2)

func pick_gift(wd, id: String, n: int, cn: String) -> void:
	var gi := gift_index(wd, id)
	if not ok("%s_gift_listed_%s" % [cn, id], gi > 0, "gifts %s" % [wd._gifts]):
		return
	await pick(wd.gift_pick, gi)
	if not wd.plus_btn.disabled:
		await click(wd.plus_btn)           # the real + once, then straight to n
	wd.set_amount(n)
	await _frames(2)

## Click Send; wait (frames) until the dialog closes or shows a road error. Then 2 ticks so the sim takes it.
func send_and_take(wd, cn: String, to: int, mode: int, res: String, n: int) -> int:
	var why: String = wd.reason_label.text
	if not ok("%s_send_on" % cn, not wd.send_btn.disabled, "Send off: '%s'" % why):
		return -1
	var l0: int = s.letters.letters.size()
	await click(wd.send_btn)
	for f in 2400:
		if (not wd.is_open() and wd.job == null) or wd.route_error != "":   # it closes at once; the road is found behind it
			break
		await process_frame
	if not ok("%s_sent_closed" % cn, not wd.is_open(), "open=%s route_error '%s'" % [wd.is_open(), wd.route_error]):
		return -1
	s.events.clear()
	s.event_to.clear()
	run_ticks(2)
	var evs: Array = s.events.duplicate()
	if not ok("%s_letter_made" % cn, s.letters.letters.size() == l0 + 1, "letters %d -> %d events %s" % [l0, s.letters.letters.size(), evs]):
		return -1
	var l: Dictionary = s.letters.letters[l0]
	var ri: int = int(R.get(res.to_upper(), -1)) if res != "" else -1
	ok("%s_letter_fields" % cn, int(l.to) == to and int(l.get("mode", 0)) == mode and int(l.get("res", -1)) == ri
		and int(l.n) == n, "letter %s (want res %d)" % [l, ri])
	sent.append([int(l.id), to, mode, res, n, cn])
	info("%s sent id=%d at=%d now=%d events %s" % [cn, int(l.id), int(l.get("at", -1)), int(s.tick), evs])
	return int(l.id)

## Runs the sim until every sent letter is delivered (or `cap` ticks), then checks each gift arrived whole.
func deliver_all(cn: String, cap := 30000) -> void:
	var t0 := int(s.tick)
	while int(s.tick) - t0 < cap:
		var left := 0
		for e in sent:
			var l = letter_of(int(e[0]))
			if l == null or String(l.state) != "delivered":
				left += 1
		if left == 0:
			break
		run_ticks(50)
	info("%s deliver: %d ticks" % [cn, int(s.tick) - t0])
	for e in sent:
		var l = letter_of(int(e[0]))
		ok("%s_arrived_%s" % [cn, e[5]], l != null and String(l.state) == "delivered" and int(l.got) == int(e[4]),
			"letter %s (sent n %d)" % [l, int(e[4])])
	sent.clear()

func cancel(wd) -> void:
	if wd.is_open():
		await click(wd.cancel_btn)
		await _frames(2)
	if wd.is_open():
		wd.close()

# --- Cases --------------------------------------------------------------------------------------------------------

func case_no_port() -> void:
	var wd = await open_write_to(1, "noport")
	if wd == null:
		return
	await write_body(wd, "Have you got a harbour yet?")
	for m in [DT.M_BARGE, DT.M_SHIP, DT.M_PLANE]:
		var i := mi(m)
		var said := sim_says(cmd_for(1, m, wd.body.text))
		ok("noport_greyed_%d" % m, wd.mode_pick.is_item_disabled(i) and wd.mode_pick.get_item_tooltip(i) == said,
			"disabled %s tooltip '%s' sim '%s'" % [wd.mode_pick.is_item_disabled(i), wd.mode_pick.get_item_tooltip(i), said])
	ok("noport_foot_open", not wd.mode_pick.is_item_disabled(0), "On foot greyed")
	# a greyed item can't be clicked; the dialog still says why if the mode is set
	wd.pick_mode(DT.M_SHIP)
	await _frames(2)
	same_as_sim("noport_ship", wd, cmd_for(1, DT.M_SHIP, wd.body.text))
	await shot("noport")
	await cancel(wd)

func case_foot() -> void:
	var wd = await open_write_to(1, "foot")
	if wd == null:
		return
	await pick(wd.mode_pick, mi(DT.M_FOOT))
	await write_body(wd, "Walking this one over.")
	await pick_gift(wd, "logs", 5, "foot")
	ok("foot_how", wd.how_label.text == "Plain text. A courier walks it over.", "'%s'" % wd.how_label.text)
	ok("foot_no_fuel", not wd.fuel_label.is_visible_in_tree(), "fuel line on foot")
	await send_and_take(wd, "foot", 1, DT.M_FOOT, "logs", 5)

func case_barge() -> void:
	var wd = await open_write_to(1, "barge")
	if wd == null:
		return
	await write_body(wd, "A barge of logs for the mill.")
	await pick(wd.mode_pick, mi(DT.M_BARGE))
	ok("barge_picked", wd.mode == DT.M_BARGE, "mode %d" % wd.mode)
	var finding := WriteDialog.water_finding_text(LettersView.name_of(s, 1, lui.roster()))
	if wd.is_planning():
		ok("barge_finding_text", wd.reason_label.text == finding and wd.send_btn.disabled, "'%s' send off %s" % [wd.reason_label.text, wd.send_btn.disabled])
		ok("barge_no_eta_yet", not wd.travel_label.is_visible_in_tree(), "'%s'" % wd.travel_label.text)
		fits("finding", wd)
		await shot("barge_finding")
	else:
		info("barge plan finished within the pick's frames; no finding shot")
	await wait_plan(wd, "barge")
	ok("barge_route_found", int(wd.plan_rc) == 0 and (wd.plan_pts as Array).size() >= 2, "rc %d" % int(wd.plan_rc))
	var want := LettersView.vessel_travel_text(DT.M_BARGE, LettersView.name_of(s, 1, lui.roster()),
		Transport.letter_ticks(DT.M_BARGE, wd.plan_pts))
	ok("barge_travel_text", wd.travel_label.is_visible_in_tree() and wd.travel_label.text == want, "'%s' want '%s'" % [wd.travel_label.text, want])
	ok("barge_how", wd.how_label.text == "Plain text. A courier takes it by barge.", "'%s'" % wd.how_label.text)
	await pick_gift(wd, "logs", 100, "barge")
	ok("barge_cap_40", wd.amount == 40 and wd.amount_max_label.text == "of 40", "amount %d '%s'" % [wd.amount, wd.amount_max_label.text])
	fits("barge", wd)
	await shot("barge_ready")
	await send_and_take(wd, "barge", 1, DT.M_BARGE, "logs", 40)

func case_ship_and_cap() -> void:
	var wd = await open_write_to(1, "ship")
	if wd == null:
		return
	await write_body(wd, "Eighty logs by sea.")
	await pick(wd.mode_pick, mi(DT.M_SHIP))
	await wait_plan(wd, "ship")
	await pick_gift(wd, "logs", 80, "ship")
	ok("ship_cap_80", wd.amount == 80, "amount %d" % wd.amount)
	# 80 logs, then By = Barge: the gift is kept and the sim's cap text shows
	await pick(wd.mode_pick, mi(DT.M_BARGE))
	await wait_plan(wd, "cap")
	var vs: Dictionary = wd.vessel_state(true)
	same_as_sim("cap", wd, cmd_for(1, DT.M_BARGE, wd.body.text, "logs", 80, vs.pts))
	await shot("cap_refused")
	await pick(wd.mode_pick, mi(DT.M_SHIP))
	await wait_plan(wd, "ship2")
	ok("ship_ok_again", wd.reason_label.text == "", "'%s'" % wd.reason_label.text)
	await send_and_take(wd, "ship", 1, DT.M_SHIP, "logs", 80)

func case_max_out() -> void:
	var wd = await open_write_to(1, "maxout")
	if wd == null:
		return
	await write_body(wd, "One too many.")
	await pick(wd.mode_pick, mi(DT.M_PLANE))
	await pick_gift(wd, "wool", 5, "maxout")
	same_as_sim("maxout", wd, cmd_for(1, DT.M_PLANE, wd.body.text, "wool", 5))
	await cancel(wd)

func case_plane(need: int) -> void:
	var col = s.players[0].colony
	var wd = await open_write_to(1, "plane")
	if wd == null:
		return
	await write_body(wd, "Wool by air.")
	await pick(wd.mode_pick, mi(DT.M_PLANE))
	ok("plane_no_plan", not wd.is_planning(), "planes plan no water route")
	var have := Letters.fuel_have(col)
	ok("plane_fuel_line", wd.fuel_label.is_visible_in_tree() and wd.fuel_label.text == "Fuel: %d (you have %d)" % [need, have],
		"'%s' need %d have %d" % [wd.fuel_label.text, need, have])
	await pick_gift(wd, "logs", 5, "plane_heavy")
	same_as_sim("light", wd, cmd_for(1, DT.M_PLANE, wd.body.text, "logs", 5))
	await shot("plane_light")
	await pick_gift(wd, "wool", 10, "plane")
	same_as_sim("fuel_short", wd, cmd_for(1, DT.M_PLANE, wd.body.text, "wool", 10))
	fits("fuel_short", wd)
	await shot("plane_fuel_short")
	give(0, R.FUEL, 10)
	await pick(wd.mode_pick, mi(DT.M_PLANE))
	have = Letters.fuel_have(col)
	ok("plane_fuel_enough", wd.fuel_label.text == "Fuel: %d (you have %d)" % [need, have] and wd.reason_label.text == "",
		"'%s' reason '%s'" % [wd.fuel_label.text, wd.reason_label.text])
	var want := LettersView.vessel_travel_text(DT.M_PLANE, LettersView.name_of(s, 1, lui.roster()),
		Transport.letter_ticks(DT.M_PLANE, AirRoute.route(b_me, b_sam)))
	ok("plane_travel_text", wd.travel_label.is_visible_in_tree() and wd.travel_label.text == want, "'%s' want '%s'" % [wd.travel_label.text, want])
	fits("plane", wd)
	await shot("plane_ready")
	await send_and_take(wd, "plane", 1, DT.M_PLANE, "wool", 10)
	ok("plane_fuel_paid", Letters.fuel_have(col) == have - need, "fuel %d -> %d (need %d)" % [have, Letters.fuel_have(col), need])

func case_their_port() -> void:
	var wd = await open_write_to(1, "theirport")
	if wd == null:
		return
	await write_body(wd, "Ned has no airport.")
	await pick(wd.mode_pick, mi(DT.M_PLANE))
	await pick_gift(wd, "wool", 30, "theirport")
	ok("theirport_30_by_plane", wd.amount == 30, "amount %d" % wd.amount)
	await pick(wd.to_pick, wd._pids.find(2))       # To = Ned: the letter would walk, and 30 is past a courier's 20
	same_as_sim("theirport_cap", wd, cmd_for(2, DT.M_PLANE, wd.body.text, "wool", 30))
	await shot("theirport_cap")
	wd.set_amount(10)
	await _frames(2)
	var line := Letters.their_port_text(Letters.who(s.players[2]), DT.M_PLANE)
	ok("theirport_line", wd.reason_label.text == "" and wd.travel_label.is_visible_in_tree()
		and wd.travel_label.text.begins_with(line + " A colonist carries it to "), "'%s' reason '%s'" % [wd.travel_label.text, wd.reason_label.text])
	ok("theirport_walks", wd.how_label.text == "Plain text. A courier walks it over." and not wd.fuel_label.is_visible_in_tree(),
		"'%s' fuel shown %s" % [wd.how_label.text, wd.fuel_label.is_visible_in_tree()])
	fits("theirport", wd)
	await shot("theirport")
	var id := await send_and_take(wd, "theirport", 2, DT.M_FOOT, "wool", 10)
	info("theirport letter id %d" % id)

func case_no_water() -> void:
	var wd = await open_write_to(2, "nowater")
	if wd == null:
		return
	await write_body(wd, "Can a ship reach your pond?")
	for m in [DT.M_SHIP, DT.M_BARGE]:
		var cn := "nowater_%d" % m
		await pick(wd.mode_pick, mi(m))
		await wait_plan(wd, cn)
		ok("%s_planner_refused" % cn, int(wd.plan_rc) != 0, "rc %d" % int(wd.plan_rc))
		ok("%s_route_text" % cn, wd.reason_label.text == Letters.route_text(int(wd.plan_rc), m), "'%s'" % wd.reason_label.text)
		ok("%s_no_eta" % cn, not wd.travel_label.is_visible_in_tree(), "'%s'" % wd.travel_label.text)
		# The planner's R_NO_WATER can't come back from the sim for a letter (Lines.check_route only returns it with no
		# water seam), so the sim is shown the nearest it checks: the straight berth-to-berth line over land. Its event
		# must be Letters.route_text of its own rc: the same function, so the same words, the dialog used above.
		var said := sim_says(cmd_for(2, m, wd.body.text, "", 0, [b_me, b_ned]))
		ok("%s_sim_words" % cn, said == Letters.route_text(Lines.R_BLOCKED, m), "sim '%s'" % said)
		ok("%s_send_off" % cn, wd.send_btn.disabled, "Send on with no water route")
	await shot("nowater")
	# close drops a running plan
	await pick(wd.mode_pick, mi(DT.M_FOOT))
	await pick(wd.mode_pick, mi(DT.M_SHIP))
	var was: bool = wd.is_planning()
	await cancel(wd)
	ok("close_drops_plan", not wd.is_planning() and not wd.is_processing(), "was planning %s; now %s / %s" % [was, wd.is_planning(), wd.is_processing()])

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
	sess.list = [_p(0, "Owen", true, true), _p(1, "Sam", true), _p(2, "Ned", true)]
	main.hud.bind_session(sess)
	if main.letters_ui == null:
		main.letters_ui = LettersUI.new()
		main.add_child(main.letters_ui)
	lui = main.letters_ui
	lui.attach(main, sess)
	await settle()
	run_ticks(30)
	await settle()
	await case_no_port()
	add_ports()
	var need := Letters.plane_fuel(AirRoute.route(b_me, b_sam))
	var have0 := Letters.fuel_have(s.players[0].colony)
	if need - 1 - have0 > 0:
		give(0, R.FUEL, need - 1 - have0)
	info("plane fuel need %d have %d" % [need, Letters.fuel_have(s.players[0].colony)])
	await case_foot()
	await case_barge()
	await case_ship_and_cap()
	await case_max_out()
	deliver_all("first3")
	await case_plane(need)
	await case_their_port()
	deliver_all("plane_theirport")
	await case_no_water()
	if errs.count > 0:
		ok("script_errors", false, "%d engine/script errors logged" % errs.count)
	print("LETTERSQA SUMMARY pass=%d fail=%d shots=%d errors=%d res=%s" % [npass, nfail, nshot, errs.count, tag])
	quit(0 if nfail == 0 else 1)

static func _p(pid: int, nm: String, on: bool, me := false) -> Dictionary:
	return {"pid": pid, "name": nm, "civ": "Free Folk", "color": pid, "online": on, "host": me, "me": me,
		"banned": false, "ping": 40 if on and not me else -1, "late": false}

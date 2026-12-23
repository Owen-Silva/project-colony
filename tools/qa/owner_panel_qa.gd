extends SceneTree
## Lane owner-panel: the building panel and the hover card of the running game (main.tscn) for every kind of owner:
## public, a family's, a company's, a closed company's, a public work the state ordered through the economy; then all
## of them in command mode. The town signs its charter with the Town Hall's real Sign / Confirm buttons. The company
## building is one the economy built itself when that happens within MAX_DAYS, else one set up by hand for a founded
## company (printed: "company building: real|set up"). The closed one and the state work are always set up by hand.
## Cloud: tools/qa/cloud_owner_panel.sh. Output: "OWNERQA ROW ..", "OWNERQA SHOT ..", "OWNERQA SUMMARY res=.. ..".

const Defs = preload("res://sim/defs.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const T = preload("res://tests/test_citizens_charter.gd")

const CHUNK := 900
const SETTLE_S := 0.8
const MAX_DAYS := 14

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("OWNERQA error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var out := "shots"
var tag := "x"
var case_id := "a"
var errs := Errs.new()
var counts := {"PASS": 0, "FAIL": 0, "SKIP": 0}
var nshot := 0
var last_shot := ""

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

func ff(n: int) -> void:
	var until: int = int(s.tick) + n
	while int(s.tick) < until:
		s.paused = false
		var k := 0
		while k < CHUNK and int(s.tick) < until:
			s.step()
			k += 1
		s.paused = true
		await process_frame
	await settle()

func row(verdict: String, what: String, should: String, got: String, sh := "") -> void:
	counts[verdict] = int(counts.get(verdict, 0)) + 1
	print("OWNERQA ROW %s | %s | %s | %s | %s | %s" % [verdict, case_id, what, should, got.replace("\n", " / "),
		sh if sh != "" else last_shot])

func check(ok: bool, what: String, should: String, got: String, sh := "") -> bool:
	row("PASS" if ok else "FAIL", what, should, got, sh)
	return ok

func shot(name: String) -> String:
	await _frames(2)
	var img: Image = root.get_texture().get_image()
	nshot += 1
	var p := out.path_join("owner_%s_%02d_%s_%s.png" % [case_id, nshot, name, tag])
	img.save_png(p)
	last_shot = p.get_file()
	print("OWNERQA SHOT %s %s" % [p, img.get_size()])
	return last_shot

func fnd(scope: Node, nm: String) -> Node:
	return scope.find_child(nm, true, false) if scope != null else null

func press(b) -> String:
	if b == null:
		return "missing"
	if not (b is BaseButton):
		return "not a button"
	if not b.is_visible_in_tree():
		return "hidden"
	if b.disabled:
		return "disabled"
	if b.toggle_mode:
		b.set_pressed_no_signal(not b.button_pressed)
		b.toggled.emit(b.button_pressed)
	b.pressed.emit()
	return ""

# --- Run ----------------------------------------------------------------------------------------------------------

func _econ(kind: String, acct: int) -> int:
	var c = s.colony
	for off: Vector2i in c._rings(30):
		if maxi(absi(off.x), absi(off.y)) < 5:
			continue
		var p := Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
		if c.placement_error(kind, p.x, p.y) == "":
			var id: int = c.econ_place(kind, Defs.tkey(p.x, p.y), acct, 1)
			if id > 0:
				return id
	return 0

func _find(ok: Callable) -> int:
	for b in s.colony.buildings:
		if b.done and bool(ok.call(b)):
			return int(b.id)
	return 0

func _posts(b) -> bool:
	return int(Defs.bdef(b.kind).get("cap", 0)) > 0

func _live_firm(skip := -1) -> int:
	for i in s.colony.econ.snapshot().get("firms", {}).get("fid", []):
		if int(i) != skip and s.colony.econ.firms.status[int(i)] != DE.FS_LIQUIDATING:
			return int(i)
	return -1

func _look(b, zoom: float) -> void:
	s.hero_x = posmod(int(b.x) + int(b.w) + 1, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = (int(b.y) + int(b.h)) * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	main._set_zoom(zoom)

func _run() -> void:
	await _frames(30)
	HostColony.jobs_new_worlds = true
	s = T._town(T.SEED)
	HostColony.jobs_new_worlds = false
	var c = s.colony
	if not Charter.hall_done(c):
		c.tech.unlock("civics")
		var hp: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
		var hall: int = c.place_checked(Charter.KIND, hp.x, hp.y)
		if hall != 0:
			c.debug_complete(hall)
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main._set_zoom(1.0)
	main.mouse_override = Vector2(4, 4)
	s.paused = true
	await ff(Defs.DAY_TICKS / 4)
	await sign_charter()
	if c.econ == null:
		quit(1)
		return
	var firm := func(b): return int(b.get("eo", 0)) >= DE.ACC_FIRM and not b.has("ab") and int(b.get("own", 0)) == 0
	var days := 0
	while days < MAX_DAYS and _find(firm) == 0:
		await ff(Defs.DAY_TICKS)
		days += 1
	await ff(posmod(Defs.DAY_TICKS / 2 - int(s.tick) % Defs.DAY_TICKS, Defs.DAY_TICKS))     # daylight for the pictures
	var ids := {"company": _find(firm)}
	print("OWNERQA company building: %s after %d days" % ["real" if ids.company != 0 else "set up", days])
	if ids.company == 0:
		var f1 := _live_firm()
		ids.company = _econ("farm", DE.ACC_FIRM + f1)
		if ids.company != 0:
			var fb = c.building(ids.company)
			c.econ.firms.cell[f1] = Defs.tkey(int(fb.x), int(fb.y))
			c.econ.firms.want_c[f1 * DE.CLS_COUNT] = 5
			c.econ.firms.workers_c[f1 * DE.CLS_COUNT] = 3
	var f2 := _live_firm(int(c.building(ids.company).eo) - DE.ACC_FIRM)
	ids["closed"] = _econ("farm", DE.ACC_FIRM + f2)
	var cb = c.building(ids.closed)
	c.econ_abandon(Defs.tkey(int(cb.x), int(cb.y)), 0)
	c.econ.firms.status[f2] = DE.FS_LIQUIDATING
	c.econ._snap_dirty = true
	ids["state"] = _econ("farm", 0)
	ids["public"] = _find(func(b): return int(b.get("own", 0)) == 0 and not b.has("eo") and _posts(b))
	ids["family"] = _find(func(b): return int(b.get("own", 0)) > 0 and _posts(b))
	# [Add crew offered, words the panel and the card must carry]
	var want := {"public": [true, "Public"], "family": [false, "Private"], "company": [false, "It hires its own staff."],
		"closed": [false, "You can remove it, with no refund."], "state": [false, "No crew can be sent here."]}
	for k in ["public", "family", "company", "closed", "state"]:
		case_id = k
		var b = c.building(int(ids[k])) if int(ids[k]) != 0 else null
		if b == null:
			row("FAIL", "building", "one stands", "none")
			continue
		_look(b, 1.0)
		main.mouse_override = Vector2(4, 4)
		main.select_building(int(b.id))
		await settle()
		var h = main.hud_colony
		var word := String((h._badge.get_node("Word") as Label).text) if h._badge != null and h._badge.visible else ""
		var add = fnd(h, "CrewAdd")
		await shot("panel")
		check(word.contains(want[k][1]), "panel owner line", want[k][1], word)
		check((add != null and add.is_visible_in_tree()) == want[k][0], "Add crew offered", str(want[k][0]),
			str(add != null and add.is_visible_in_tree()))
		print("OWNERQA panel %s (%s): badge '%s' info '%s' upgrade=%s" % [k, b.kind, word, String(h._info.text).replace("\n", " / "),
			h.levels.is_visible_in_tree()])
		main.deselect()
		main.mouse_override = main.tile_to_screen(Vector2i(int(b.x), int(b.y)))
		await settle()
		var card := String(main.selection.cit_view.hover_at(main.mouse_override).get("text", ""))
		await shot("hover")
		check(card.contains(want[k][1]), "hover card", want[k][1], card)
	case_id = "marks"
	main.mouse_override = Vector2(4, 4)
	main.open_command()
	main.toggle_owners()                   # the Owners view (O): every building flies its mark
	var marks := {"public": "StandardPin", "family": "CrestPin", "company": "VacantPin", "closed": "VacantPin",
		"state": "StandardPin"}
	for k in marks:
		var mb = c.building(int(ids[k])) if int(ids[k]) != 0 else null
		if mb == null:
			row("FAIL", "mark " + k, "one stands", "none")
			continue
		await settle()                     # the enter / last zoom tween is over
		main._set_zoom(2.0)
		main.command._cx = (int(mb.x) + int(mb.w) / 2.0) * Defs.TILE_PX
		main.command._cy = (int(mb.y) + int(mb.h) / 2.0) * Defs.TILE_PX - root.get_visible_rect().size.y * 0.13 / 2.0   # below the top banners
		await settle()
		await shot(k)
		var rec = main.selection.cit_view._builds.get(int(mb.id))
		var got := "none"
		if rec != null and rec.pin != null:
			got = String(rec.pin.name)
		check(got == marks[k], "mark " + k, marks[k], got)
	print("OWNERQA SUMMARY res=%s pass=%d fail=%d skip=%d errors=%d shots=%d" % [tag, counts.PASS, counts.FAIL,
		counts.SKIP, errs.count, nshot])
	quit(0 if counts.FAIL == 0 and errs.count == 0 else 1)

## The charter through the Town Hall panel's real Sign / Confirm buttons (as govqa does), then one day.
func sign_charter() -> void:
	var c = s.colony
	var hid := 0
	for b in c.buildings:
		if String(b.kind) == Charter.KIND and b.done:
			hid = int(b.id)
	case_id = "setup"
	if hid == 0:
		row("FAIL", "Town Hall", "a finished Town Hall", "none")
		return
	main.select_building(hid)
	await settle()
	var why := press(fnd(main.hud_colony, "SignCharter"))
	await settle()
	var why2 := press(fnd(main.hud_colony, "ConfirmCharter"))
	await ff(Defs.DAY_TICKS / 2)
	check(why == "" and why2 == "" and Charter.chartered(c), "Sign + Confirm charter", "the town is chartered",
		"%s/%s chartered=%s" % [why, why2, str(Charter.chartered(c))])
	main.deselect()
	await settle()

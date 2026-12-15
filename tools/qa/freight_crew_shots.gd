extends SceneTree
## Lane v023-freight4 (FREIGHTQA, crew + founding): in the running game (main.tscn) at 1280x720, a chartered sandbox
## citizens town with wage jobs on (the start tools/qa/crewwage_shots.gd uses) gets two airports (transport.add_port,
## no runway building: placement is not what this checks) and a cargo plane line with cloth in its hold.
##   wait     the plane is linked to the freight economy but the town has no free hands: the Lines window says
##            "Cargo plane at Airport 1: Waiting for crew: 0 of 2."
##   board    one grown-up is free again: the Businesses page's Freight crew view shows the job being filled ("1 of 2")
##   founded  the port's unmet-freight run and the national freight price are held at the founding rule's bar and the
##            owners' households get the money for a plane + 30 days of wages (QA hooks, logged as "FREIGHTQA hook");
##            the real transport path founds the company at the next day's try: the Freight page lists it with its
##            family, the News page carries the notice.
## Hooks, all logged: idle grown-ups are held (a placeholder "fcv" so nobody else hires them) until the board step.
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/freight_crew_shots.gd -- --out=shots
## Output: FREIGHTSHOT <path> <size>, FREIGHTQA PASS|FAIL <what> | <got>, then
## "FREIGHTQA SUMMARY pass=.. fail=.. shots=.. errors=.. res=crew".

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Lines = preload("res://sim/transport/lines.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Transport = preload("res://sim/transport/transport.gd")
const FreightS = preload("res://sim/econ/freight.gd")

const SEED := 4343
const HELD := -7                      # the placeholder vessel id a held grown-up carries

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("FREIGHTQA error %s:%d %s" % [file, line, why if why != "" else code])

var main
var out := "shots"
var errs := Errs.new()
var npass := 0
var nfail := 0
var nshot := 0
var _q: Array = []
var _t := 0.0
var pa := 0
var pb := 0
var vid := 0
var lines_win = null

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([0.2, func(): root.get_window().size = Vector2i(1280, 720)])
	_q.append([3.0, func(): _land()])
	_q.append([0.5, func(): _charter()])
	_q.append([0.5, func(): _step(600)])
	_q.append([0.2, func(): _line()])
	_q.append([0.2, func(): _open_lines()])
	_q.append([0.8, func(): _check_wait(); _shot("wait")])
	_q.append([0.1, func(): _close_lines(); _release_one(); _open_board()])
	_q.append([0.8, func(): _check_board(); _shot("board")])
	_q.append([0.1, func(): main.econ_screen.close(); _found()])
	_q.append([0.2, func(): _open_page("freight")])
	_q.append([0.8, func(): _check_freight(); _shot("founded")])
	_q.append([0.1, func(): _open_page("news")])
	_q.append([0.8, func(): _check_news(); _shot("news")])
	# v023-wording: press the real Buy out button; the status says the price is set when it goes through, then (once
	# the sim's news records it) the price really paid.
	_q.append([0.1, func(): _open_page("freight")])
	_q.append([0.8, func(): _buyout_press()])
	_q.append([0.0, func(): _shot("buyout_sent")])   # next frame: the status poll (0.25 s) has not seen the news yet
	_q.append([0.1, func(): _buyout_land()])
	_q.append([1.0, func(): _check_buyout_done(); _shot("buyout_done")])
	_q.append([0.2, func(): _finish()])

func _process(d: float) -> bool:
	_t += d
	if _q.is_empty():
		return true
	if _t >= float(_q[0][0]):
		var step: Callable = _q.pop_front()[1]
		_t = 0.0
		step.call()
	return false

func check(ok: bool, what: String, got: String) -> void:
	if ok:
		npass += 1
	else:
		nfail += 1
	print("FREIGHTQA %s %s | %s" % ["PASS" if ok else "FAIL", what, got])

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("freight4_%s.png" % name)
	img.save_png(p)
	nshot += 1
	print("FREIGHTSHOT %s %s" % [p, img.get_size()])

func _texts(scope: Node) -> Array:
	var outv: Array = []
	if scope == null:
		return outv
	for c in scope.find_children("*", "Control", true, false):
		if ((c is Label) or (c is Button)) and c.is_visible_in_tree():
			outv.append(String(c.text))
	return outv

func _has_text(scope: Node, needle: String) -> bool:
	for t in _texts(scope):
		if String(t).contains(needle):
			return true
	return false

# --- the town ------------------------------------------------------------------------------------------------------

func _land() -> void:
	main.prefs.jobs = true
	var meta: Dictionary = main.world_store.create_world("Freight crew", SEED, Defs.Difficulty.CHILL, "")
	meta["world_type"] = "sandbox"
	meta["sandbox_start"] = "town"
	meta["instant_build"] = true
	main.world_store.save_meta(meta)
	var err: String = main._land_new_world(String(meta.id))
	if main.title != null:
		main.title.visible = false
	main.mouse_override = Vector2(-4000, -4000)
	if main.get("landing_laws") != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var sh = main.get("hud_survival")
	if sh != null and sh.has_method("close_help"):
		sh.close_help()
	var s = main.sim
	if UiApi.on(s) and not s.colony.cit.jobs_on:
		HostColony.jobs_after_load(s, true)
	s.paused = true
	check(err == "" and UiApi.on(s), "citizens sandbox town", "err '%s' citizens %s" % [err, UiApi.on(s)])

func _charter() -> void:
	var c = main.sim.colony
	var hid := 0
	for b in c.buildings:
		if String(b.kind) == "town_hall" and b.done:
			hid = int(b.id)
	if c.tech != null:
		c.tech.unlock("civics")
	main.select_building(hid)
	main.hud_colony.charter.press_sign()
	main.hud_colony.charter.press_confirm()
	_step(3)
	main.deselect()
	check(c.econ != null and c.econ.chartered(), "chartered", "hall %d" % hid)

## Hold every idle grown-up (a placeholder crew mark) so the plane is short of crew; QA hook.
func _hold() -> int:
	var n := 0
	for a in main.sim.colony.agents:
		if not a.has("qa_free") and HostColony._firm_idle(a):
			a["fcv"] = HELD
			n += 1
	return n

func _step(n: int) -> void:
	for i in n:
		main.sim.step()
		_hold()

func _line() -> void:
	var s = main.sim
	var c = s.colony
	var hall := Vector2i(-1, -1)
	for b in c.buildings:
		if String(b.kind) == "town_hall":
			hall = c.center(b)
	var held := _hold()
	print("FREIGHTQA hook held %d idle grown-ups (the charter books the rest on the camp crew)" % held)
	if s.transport == null:
		s.transport = Transport.new()            # the sim makes it with the first port building (sim.port_built)
	var a0: Vector2i = hall + Vector2i(6, 0)
	var b0: Vector2i = hall + Vector2i(-40, 8)
	pa = s.transport.add_port(s, 0, DT.P_AIRPORT, 0, a0, a0, 0, false)
	pb = s.transport.add_port(s, 0, DT.P_AIRPORT, 0, b0, b0, 0, false)
	for r in [Defs.Res.STEEL, Defs.Res.PARTS, Defs.Res.ENGINE, Defs.Res.FUEL]:
		if int(c.stock[r]) < 200:
			c.stock[r] = 200                     # QA hook: the plane's goods + fuel in store
	var rc: int = s.transport.apply_line(s, 0, {"a": pa, "b": pb, "v": DT.V_CARGO_PLANE, "res": [], "dir": 0, "n": 1})
	check(rc == Lines.R_OK, "plane line", "rc %d" % rc)
	s.transport.buffer_add(s, pa, Defs.Res.CLOTH, 40)
	_step(2 * DT.RETRY)
	var vs: Array = s.transport.vessels_of(0)
	var v: Dictionary = vs[0] if not vs.is_empty() else {}
	vid = int(v.get("id", 0))
	var wt: String = s.transport.wait_text(s, v) if not v.is_empty() else ""
	check(int(v.get("wait", 0)) == Lines.R_NO_CREW and wt == "Waiting for crew: 0 of 2", "plane waits for crew",
		"wait %d '%s' fl %s" % [int(v.get("wait", 0)), wt, str(v.get("fl", "-"))])

func _open_lines() -> void:
	lines_win = load("res://ui/transport/lines_panel.gd").new()
	lines_win.name = "LinesWindow"
	main.hud_colony.add_child(lines_win)
	lines_win.open(main.sim, pa)

func _close_lines() -> void:
	if lines_win != null:
		lines_win.queue_free()
		lines_win = null

func _check_wait() -> void:
	check(_has_text(lines_win, "Waiting for crew: 0 of 2"), "Lines window says the plane waits for crew",
		" / ".join(_texts(lines_win).filter(func(x): return String(x).contains("crew"))))
	# v023-wording: a plane line counts its planes flying / parked, never sailing / docked.
	check(_has_text(lines_win, "1 cargo plane (0 flying, 1 parked)") and not _has_text(lines_win, "sailing"),
		"Lines window words the plane line flying / parked",
		" / ".join(_texts(lines_win).filter(func(x): return String(x).contains("cargo plane ("))))
	# smallfix: two airports and a cargo plane line: the window is titled for planes, not boats.
	check(lines_win != null and lines_win.title.text == "Flight routes", "Lines window over airports is titled Flight routes",
		"'%s'" % (lines_win.title.text if lines_win != null else "<none>"))

## Free one grown-up: one held idle, else one taken off the camp crew (the Government screen's crew -, cit_set_gov);
## QA hook. The plane's next try hires them.
func _release_one() -> void:
	var h = main.sim.colony.cit_host
	var freed := -1
	for a in main.sim.colony.agents:
		if int(a.get("fcv", 0)) == HELD and int(a.get("hh", 0)) > 0:
			a.erase("fcv")
			a["qa_free"] = true
			freed = int(a.id)
			break
	if freed < 0:
		for a in main.sim.colony.agents:
			if int(a.get("hh", 0)) <= 0 or a.has("fcv") or int(a.get("gov", 0)) != 1:
				continue
			h.cit_set_gov(int(a.id), false)
			if HostColony._firm_idle(a):
				a["qa_free"] = true
				freed = int(a.id)
				break
	print("FREIGHTQA hook freed agent %d" % freed)
	_step(DT.RETRY + 10)
	check(freed >= 0 and int(h.fr_crew_count(vid)) == 1, "one hand hired", "have %d" % int(h.fr_crew_count(vid)))

func _open_board() -> void:
	main.open_econ()
	main.econ_screen.show_page("business")
	main.econ_screen.pages.business._show_view("crew")

func _check_board() -> void:
	var pg = main.econ_screen.pages.business
	var row = pg.find_child("Crew_%d" % vid, true, false)
	var t := " | ".join(_texts(row)) if row != null else "missing"
	check(row != null and t.contains("1 of 2 hired") and t.contains("Cargo plane"), "jobs board crew row filling", t)

func _found() -> void:
	var s = main.sim
	var e = s.colony.econ
	var fr = e.freight
	var v: Dictionary = s.transport.vessels.get(vid, {})
	var top: int = DE.ACC_HH + DE.CLS_COUNT - 1
	var price: int = fr.vessel_price(DT.vdef(DT.V_CARGO_PLANE).get("cost", []))
	var need: int = fr.found_need(2, price)
	if e.ledger.bal(top) < 2 * need:
		e.ledger.transfer(DE.ACC_FOREIGN, top, 2 * need - e.ledger.bal(top), DE.Tag.MISC, DE.Cause.NONE)
	var fl := int(v.get("fl", -1))
	print("FREIGHTQA hook founding: run %d price %d floor %d need %d top %d" % [fr.unmet_run(pa),
		e.market.freight_price(), fr.unit_cost(fl), need, e.ledger.bal(top)])
	var n := 0
	while fr.fo_n == 0 and n < Defs.DAY_TICKS + 2 * DT.RETRY:
		fr.pu_run[pa] = DE.FREIGHT_FOUND_RUN                        # QA hook: 3 day closes of unmet freight
		var p: PackedInt64Array = e.market.prices
		p[DE.FREIGHT] = maxi(int(p[DE.FREIGHT]), fr.unit_cost(fl) * 3)    # QA hook: the price pays the route
		e.market.prices = p
		_step(1)
		n += 1
	_step(5)
	e._snap_dirty = true
	var co: int = fr.co_acct.size() - 1
	check(fr.fo_n == 1 and co >= 0 and fr.port_of(co) == pa, "a family founded a company at the airport",
		"after %d ticks: fo_n %d companies %d" % [n, fr.fo_n, fr.co_acct.size()])
	check(s.transport.vessels_of(0).size() == 2, "it bought a second plane", "vessels %d" % s.transport.vessels_of(0).size())
	if co >= 0:
		print("FREIGHTQA founded '%s' by '%s' cash %d" % [fr.company_name(co), fr.family_name(fr.co_fam[co]),
			e.ledger.bal(fr.co_acct[co])])

func _open_page(id: String) -> void:
	main.open_econ()
	main.econ_screen.show_page(id)

func _check_freight() -> void:
	var fr = main.sim.colony.econ.freight
	var co: int = fr.co_acct.size() - 1
	var pg = main.econ_screen.pages.freight
	var row = pg.find_child("Carrier_%d" % co, true, false) if co >= 0 else null
	var t := " | ".join(_texts(row)) if row != null else "missing"
	var fam: String = fr.family_name(fr.co_fam[co]) if co >= 0 else "?"
	check(row != null and t.contains(fr.company_name(co)) and t.contains(fam), "Freight page lists the family company", t)

func _check_news() -> void:
	var fr = main.sim.colony.econ.freight
	var co: int = fr.co_acct.size() - 1
	var want := "%s founded %s at the airport." % [fr.family_name(fr.co_fam[co]), fr.company_name(co)] if co >= 0 else "?"
	var pg = main.econ_screen.pages.get("news")
	check(pg != null and _has_text(pg, want), "News carries the founding notice", want)

# --- v023-wording: the Buy out status ---------------------------------------------------------------------------------

var _bo_co := -1
var _bo_name := ""

func _buyout_press() -> void:
	var e = main.sim.colony.econ
	var fr = e.freight
	_bo_co = fr.co_acct.size() - 1
	_bo_name = fr.company_name(_bo_co) if _bo_co >= 0 else "?"
	var price: int = fr.buyout_price(_bo_co) if _bo_co >= 0 else 0
	var want: int = 2 * price + 1
	if e.ledger.bal(DE.ACC_GOV) < want:                              # QA hook: the treasury can pay the family
		e.ledger.transfer(DE.ACC_FOREIGN, DE.ACC_GOV, want - e.ledger.bal(DE.ACC_GOV), DE.Tag.MISC, DE.Cause.NONE)
		e._snap_dirty = true
	print("FREIGHTQA hook buyout: co %d price now %d treasury %d" % [_bo_co, price, e.ledger.bal(DE.ACC_GOV)])
	var pg = main.econ_screen.pages.freight
	var b = pg.find_child("BuyOut_%d" % _bo_co, true, false) if _bo_co >= 0 else null
	check(b != null and b.is_visible_in_tree() and String(b.text).begins_with("Buy out"), "Buy out button on the carrier row",
		String(b.text) if b != null else "missing")
	if b != null:
		b.pressed.emit()
		_check_buyout_sent()   # at once: a paused sim still applies queued commands, so it can land within a frame

func _check_buyout_sent() -> void:
	var st: String = main.econ_screen.status_label.text
	check(st.begins_with("Sent: buy out %s" % _bo_name) and st.contains("final price when it goes through")
		and not st.contains(" for "), "Buy out status: the shown price is an estimate", st)

func _buyout_land() -> void:
	_step(90)
	main.sim.colony.econ._snap_dirty = true

func _check_buyout_done() -> void:
	var fr = main.sim.colony.econ.freight
	var st: String = main.econ_screen.status_label.text
	var gone: bool = _bo_co >= 0 and int(fr.co_st[_bo_co]) != FreightS.CO_ACTIVE
	check(gone and st.begins_with("Bought out %s for " % _bo_name) and st.contains("the price when it went through"),
		"Buy out status: the price really paid, once it went through", "%s (company gone %s)" % [st, gone])

func _finish() -> void:
	if errs.count > 0:
		check(false, "script errors", "%d logged" % errs.count)
	print("FREIGHTQA SUMMARY pass=%d fail=%d shots=%d errors=%d res=crew" % [npass, nfail, nshot, errs.count])
	quit(0 if nfail == 0 and errs.count == 0 else 1)

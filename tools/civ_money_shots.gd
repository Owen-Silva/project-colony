extends SceneTree
## Lane civs-d1: the civilisations' currencies and companies in the running game. Lands the Developed city (its
## exchange is open), meets every living civilisation, runs 30 of this lane's day ends, then works the real Economy
## window with real mouse clicks (root.push_input): Exchange tab, Companies abroad, a company, Buy, Sell, Currencies.
## After each click the text on screen is compared with the sim. Cloud: tools/cloud_civ_money_shots.sh.
## Prints "CIVMONEY OK|BAD <what>" per check, "CIVSHOT <png> <size>" per picture, and at the end
## "CIVMONEY GATE OK|BAD checks N bad M errors E".

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const DevBuild = preload("res://game/dev_build.gd")
const CivMoney = preload("res://sim/econ/civ_money.gd")
const Page = preload("res://ui/econ/page_exchange.gd")
const LC = preload("res://sim/civs/life_constants.gd")

const SEED := 4242

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("CIVMONEY error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var out := "shots"
var tag := "x"
var _t := 0.0
var _step := 0
var _errs := Errs.new()
var _n := 0
var _bad := 0
var _fid := -1
var _gov := 0

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	DevBuild.force_dev_starts = true
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _check(ok: bool, what: String) -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("CIVMONEY %s %s" % ["OK" if ok else "BAD", what])

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("civmoney_%s_%s.png" % [name, tag])
	img.save_png(p)
	print("CIVSHOT %s %s" % [p, img.get_size()])

## A left click in the middle of a control, through the window like a real mouse.
func _click(c: Control) -> void:
	var at := c.get_global_transform_with_canvas() * (c.size / 2.0)
	_check(c.is_visible_in_tree() and Rect2(Vector2.ZERO, root.get_visible_rect().size).has_point(at), "%s is on screen" % c.name)
	var mv := InputEventMouseMotion.new()
	mv.position = at
	mv.global_position = at
	root.push_input(mv, true)
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.position = at
		ev.global_position = at
		ev.pressed = down
		root.push_input(ev, true)

func _econ():
	return main.sim.colony.econ

func _row() -> Dictionary:
	return _econ().exchange.foreign_row(_fid)

func _meet_and_run() -> void:
	var s = main.sim
	var e = _econ()
	for id in s.civs.civ_ids():
		if s.civs.macro(id).get("alive", false):
			s.trade.met[id] = [int(s.tick), "explored"]
	for d in 30:
		s.civs.advance_to(int(s.tick) + (d + 1) * LC.DAY_TICKS)      # the civs really live these days
		e.sim = s
		CivMoney.day(e, d)
		e.fx.day(d)
		CivMoney.quotes(e)
		if d % DE.QUARTER_DAYS == 2:
			CivMoney.quarter(e)
		e.sim = null
	e._snap_dirty = true
	_check(e.fx.ids.size() == s.trade.met_ids().size() and e.fx.ids.size() > 0, "%d civs met, %d currencies, %d companies" % [
		s.trade.met_ids().size(), e.fx.ids.size(), e.exchange.foreign.size()])
	for i in e.fx.ids.size():
		print("CIVMONEY money %s %s (%s) of %s, rate %d, target %d" % [e.fx.ids[i], e.fx.names[i], e.fx.syms[i], e.fx.owner[i],
			e.fx.rate[i], e.fx.target_bp(i)])
	for x in e.exchange.foreign:
		print("CIVMONEY company %s %s price %d fair %d shares %d last quarter %d ask %d bid %d" % [x.sym, x.name, x.price, x.fair,
			x.shares, x.lq, x.ask, x.bid])

func _next() -> void:
	_step += 1
	_t = 0.0

func _process(d: float) -> bool:
	_t += d
	var scr = main.econ_screen
	var pg = scr.pages.get("exchange") if scr != null else null
	if _step == 0 and _t > 3.0:
		var meta: Dictionary = main.world_store.create_world("Developed city", SEED, Defs.Difficulty.CHILL, "")
		meta["dev_start"] = "city"
		main.world_store.save_meta(meta)
		var err: String = main._land_new_world(String(meta.id))
		if main.title != null:
			main.title.visible = false
		_check(err == "" and _econ() != null and _econ().exchange.is_open, "the city stands, its exchange is open %s" % err)
		main.mouse_override = Vector2(-4000, -4000)
		_next()
	elif _step == 1 and _t > 1.5:
		main.press_menu(main.menus.slot_of("economy"))
		if main.cit_ui != null and main.cit_ui.gov != null:
			main.cit_ui.gov.show_tab("economy")
		_next()
	elif _step == 2 and _t > 1.0:
		var g = main.cit_ui.gov if main.cit_ui != null else null
		if g != null and g.econ_open_button != null:
			g.econ_open_button.pressed.emit()
		_next()
	elif _step == 3 and _t > 1.0:
		scr.show_page("exchange")
		_next()
	elif _step == 4 and _t > 1.5:
		_check(not pg.tab_row.visible, "nobody met: no buttons over the list")
		_shot("0_nobody_met")
		_meet_and_run()
		_next()
	elif _step == 5 and _t > 1.5:
		_check(pg.tab_row.visible, "civs met: the buttons are there")
		_shot("1_home")
		_click(pg.tab_btns.abroad)
		_next()
	elif _step == 6 and _t > 1.0:
		_check(pg.abroad_box.is_visible_in_tree() and pg.abroad_rows.size() == _econ().exchange.foreign.size(), "Companies abroad lists all %d" % pg.abroad_rows.size())
		_fid = int(pg.abroad_rows.keys()[1])
		_click(pg.abroad_rows[_fid].btn)
		_next()
	elif _step == 7 and _t > 1.0:
		var row := _row()
		_check(pg.sel_fid == _fid and pg.d_name.text == row.name and pg.d_whose.text.contains(row.owner), "card: %s | %s" % [pg.d_name.text, pg.d_whose.text])
		for f in pg.abroad_rows:
			var x: Dictionary = _econ().exchange.foreign_row(int(f))
			var c: Array = pg.abroad_rows[f].cells
			var ours: int = int(x.price) * _econ().fx.rate_bp(x.cur) / DE.BP
			_check(c[0].text == x.sym and c[1].text == x.name and c[2].text == pg._amt(ours), "row %s %s %s" % [c[0].text, c[1].text, c[2].text])
		_shot("2_abroad")
		_gov = _econ().ledger.bal(DE.ACC_GOV)
		print("CIVMONEY hint '%s' buy tip '%s'" % [pg.d_hint.text, pg.buy_btn.tooltip_text])
		_check(not pg.buy_btn.disabled and pg.d_hint.text.contains(pg._amt(100 * int(row.ask))), "the hint names the price of 100 shares")
		_click(pg.buy_btn)
		_next()
	elif _step == 8 and _t > 2.0:
		var row := _row()
		_check(int(row.gov_shares) == 100, "a real click on Buy bought 100 (%d)" % int(row.gov_shares))
		_check(pg.abroad_rows[_fid].cells[5].text == Page.EUI.pct(int(row.gov_shares) * 10000 / int(row.shares)), "Ours column %s" % pg.abroad_rows[_fid].cells[5].text)
		_shot("3_bought")
		_click(pg.sell_btn)
		_next()
	elif _step == 9 and _t > 2.0:
		_check(int(_row().gov_shares) == 0, "a real click on Sell sold them (%d left)" % int(_row().gov_shares))
		_click(pg.tab_btns.money)
		_next()
	elif _step == 10 and _t > 1.0:
		var fx = _econ().fx
		for i in fx.ids.size():
			var c: Array = pg.money_rows[fx.ids[i]].cells
			_check(c[0].text == fx.syms[i] and c[1].text == fx.names[i] and c[2].text == fx.owner[i] and c[3].text == Page.rate_text(fx.rate[i]),
				"currency row %s %s %s %s %s" % [c[0].text, c[1].text, c[2].text, c[3].text, c[4].text])
		_click(pg.money_rows[fx.ids[0]].btn)
		_next()
	elif _step == 11 and _t > 1.0:
		_check(String(pg._sel().get("cur", "")) == String(_econ().fx.ids[0]), "a currency's row shows that civ's company")
		_shot("4_currencies")
		print("CIVMONEY GATE %s checks %d bad %d errors %d" % ["OK" if _bad == 0 and _errs.count == 0 else "BAD", _n, _bad, _errs.count])
		return true
	return false

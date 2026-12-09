extends SceneTree
## Lane cit-ui: screenshots of the Government screen, the People screen and the build pickers in a citizens world
## (cloud: tools/cloud_cit_ui.sh).
##   godot --path . --resolution 1280x720 -s tools/cit_ui_shots.gd --no-title --seed=424242 -- --out=shots --tag=720
## Turns citizens on for the new world, lets it run ~4 game minutes (families site and build), places one public
## site, then shoots: Government crew tab with crew 0 (the hint), Laws, crew hired after volunteers came, Petitions,
## Stockpile, Priorities, People (two families), the full picker (E) and the Build mode dock; lane crew-work: the
## Works crew roster with 6 crew in mixed jobs, the Move picker and a crew member's world card; lane gov-laws-ui: Laws
## with Long + By the fires (effect lines), Petitions with one open and one granted, Bounties with 2 open + the form. Prints
## "CITUI SHOT <png> <size>" per shot, "CITUI <facts>" lines (real state at the shot) and "CITUI SHOTS errors: N".
## Lane pub-priv-menus: `-- --pp=on` / `--pp=off` shoots only the public / private marks in the menus, citizens on or
## off: the picker (E) whole and zoomed, its tooltip on a family-built and a public kind, the Build dock whole and
## zoomed, and a storage screen whole and zoomed (pp_* shots; zooms are 2x nearest crops).
## Lane pub-priv-stock: then the Overview (Stock card zoomed) and the Trade screen (first four goods zoomed).
## Lane pub-priv-hud: then the top resource bar (pp_hud_*, whole and zoomed).

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const Inventory = preload("res://ui/inventory.gd")

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("CITUI SHOTS error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var out := "shots"
var tag := "x"
var _t := 0.0
var _step := 0
var _ran := 0
var _errs := Errs.new()
var pp := ""                    # lane pub-priv-menus: "on" / "off" = only the marks shots, citizens on / off

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a.begins_with("--pp="):
			pp = a.substr(5)
	DirAccess.make_dir_recursive_absolute(out)
	Sim.citizens_new_worlds = pp != "off"
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("citui_%s_%s.png" % [name, tag])
	img.save_png(p)
	print("CITUI SHOT %s %s" % [p, img.get_size()])

## A 2x nearest crop of the frame (clipped to it), for reading chips and small words.
func _crop(name: String, r: Rect2, zoom := 2) -> void:
	var img: Image = root.get_texture().get_image()
	var ri := Rect2i(r.grow(6)).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	if ri.size.x <= 0 or ri.size.y <= 0:
		print("CITUI crop %s empty (%s)" % [name, r])
		return
	var sub := img.get_region(ri)
	sub.resize(ri.size.x * zoom, ri.size.y * zoom, Image.INTERPOLATE_NEAREST)
	var p := out.path_join("citui_%s_%s.png" % [name, tag])
	sub.save_png(p)
	print("CITUI SHOT %s %s" % [p, sub.get_size()])

func _fast(ticks: int) -> void:
	for i in ticks:
		main.sim.step()

func _public_site() -> int:
	var s = main.sim
	var h: Vector2i = s.hero_tile()
	for dx in range(-10, 11):
		for dy in range(-10, 11):
			var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
			if Defs.tile_dist(p, h) >= 3 and s.placement_error("storage", p.x, p.y) == "":
				return s.colony.place("storage", p.x, p.y)
	return 0

func _gov():
	return main.cit_ui.gov

func _process(d: float) -> bool:
	_t += d
	var s = main.sim
	if _step == 0 and _t > 3.0 and pp != "":
		_fast(1200)
		_ran += 1
		if _ran >= 6:
			print("CITUI pp=%s citizens %s; families %d, day %d" % [pp, UiApi.on(s), UiApi.family_ids(s).size() if UiApi.on(s) else 0, int(s.day)])
			main.open_picker()
			_step = 100
			_t = 0.0
	elif _step >= 100:
		return _pp_step(s)
	elif _step == 0 and _t > 3.0:
		if not UiApi.on(s):
			print("CITUI SHOTS errors: %d (citizens are off in this world)" % (_errs.count + 1))
			return true
		_fast(1200)                         # ~4 game minutes in 6 frames (no long frame)
		_ran += 1
		if _ran >= 6:
			var site := _public_site()
			print("CITUI public site %d; families %d, people %d, day %d" % [site, UiApi.family_ids(s).size(), UiApi.people(s), int(s.day)])
			main.cit_ui.sync()
			main.press_menu(main.menus.slot_of("economy"))
			_gov().show_tab("crew")
			_step = 1
			_t = 0.0
	elif _step == 1 and _t > 1.0:
		print("CITUI crew0 hint: '%s'" % _gov().crew_hint.text)
		_shot("1_gov_crew0")
		_gov().show_tab("laws")
		_step = 2
		_t = 0.0
	elif _step == 2 and _t > 0.8:
		_shot("2_gov_laws")
		_gov().show_tab("crew")
		(_gov().hire_button as Button).pressed.emit()
		_step = 3
		_t = 0.0
	elif _step == 3 and _t > 0.5:
		# Review rounds (each household reviews every 3600 ticks) until someone volunteers, at most 10 game minutes.
		_fast(1200)
		_ran += 1
		var cr := UiApi.crew(s)
		if int(cr.hired) > 0 or _ran >= 6 + 15:
			_gov().refresh()
			print("CITUI crew after hire: %d of %d places, pay %d, %d ticks after the hire" % [int(cr.hired),
				int(cr.slots), int(cr.pay), (_ran - 6) * 1200])
			_step = 4
			_t = 0.0
	elif _step == 4 and _t > 1.0:
		_shot("3_gov_crew_hired")
		_gov().show_tab("petitions")
		_step = 5
		_t = 0.0
	elif _step == 5 and _t > 0.8:
		print("CITUI petitions %d, approval %d" % [UiApi.petitions(s).size(), UiApi.approval(s)])
		_shot("4_gov_petitions")
		_gov().show_tab("stock")
		_step = 6
		_t = 0.0
	elif _step == 6 and _t > 0.8:
		_shot("5_gov_stock")
		_gov().show_tab("priorities")
		_step = 7
		_t = 0.0
	elif _step == 7 and _t > 0.8:
		_shot("6_gov_priorities")
		main.press_menu(main.menus.slot_of("people"))
		_step = 8
		_t = 0.0
	elif _step == 8 and _t > 1.0:
		_shot("7_people")
		var ids := UiApi.family_ids(s)
		if ids.size() > 2:
			main.cit_ui.people.select(ids[2])
		_step = 9
		_t = 0.0
	elif _step == 9 and _t > 0.8:
		_shot("8_people_family3")
		main.press_menu(main.menus.slot_of("people"))
		main.open_picker()
		_step = 10
		_t = 0.0
	elif _step == 10 and _t > 1.0:
		_shot("9_picker")
		main.inventory.close()
		main.press_menu(main.menus.slot_of("build"))
		_step = 11
		_t = 0.0
	elif _step == 11 and _t > 1.2:
		_shot("10_build_dock")
		main.press_menu(main.menus.slot_of("build"))       # build mode off: the plain world + HUD
		_step = 12
		_t = 0.0
	elif _step == 12 and _t > 1.0:
		# lane cit-ui2: the resource bar's citizens line (public / families stock, approval)
		print("CITUI hud line: '%s'" % main.hud_colony.cit_label.text)
		_shot("11_hud")
		_win = 0
		_step = 13
		_t = 0.0
	elif _step == 13:
		# lane cit-ui2: a toast with each full-screen window open (it must sit in the strip under the window)
		var wins := _windows()
		if _win >= wins.size():
			_step = 20
			_t = 0.0
			return false
		if _t > 0.0 and not _opened:
			(wins[_win][1] as Callable).call()
			main.hud.toast("3 buildings finished")
			_opened = true
		elif _opened and _t > 0.8:
			var nm: String = wins[_win][0]
			var tb: Control = main.hud.toast_box
			print("CITUI toast %s: visible %s at %s, windows %s" % [nm, tb.visible, tb.get_global_rect(), main.hud.open_screen_rects()])
			_shot("12_toast_" + nm)
			wins[_win][2].close()
			_opened = false
			_win += 1
			_t = 0.0
	elif _step == 20:
		_crew_setup()
		_gov().open()
		_gov().show_tab("crew")
		_gov().refresh()
		_step = 21
		_t = 0.0
	elif _step == 21 and _t > 1.0:
		_gov().refresh()
		for aid in _crew:
			print("CITUI roster %d: '%s'" % [aid, (_gov().roster_rows[aid] as Label).text if _gov().roster_rows.has(aid) else "(no row)"])
		_shot("13_crew_roster")
		_gov().open_picker(_crew[_crew.size() - 1])
		_step = 22
		_t = 0.0
	elif _step == 22 and _t > 0.8:
		print("CITUI picker: %s | %s" % [_gov().picker_title.text, _gov().picker_now.text])
		_shot("14_move_picker")
		_gov().close_picker()
		_gov().close()
		main.menu_bar.sync_open()
		var a = s.colony.agent(_crew[0])
		_goto_tile(Vector2i(int(a.x) / Defs.SUB, int(a.y) / Defs.SUB))
		_step = 23
		_t = 0.0
	elif _step == 23 and _t > 1.0:
		var aid: int = _crew[0]
		var e = main.colony_view._ags.get(aid)
		var sp: Vector2 = main.get_viewport().get_visible_rect().size * 0.5
		if e != null and e.n != null:
			sp = e.n.get_global_transform_with_canvas().origin
		main.mouse_override = sp
		var ok: bool = main.selection.cit_view.pin_citizen(aid, sp)
		print("CITUI world card %d pinned %s: %s" % [aid, ok, main.selection.cit_view.tip_label.text.replace("\n", " | ")])
		_step = 24
		_t = 0.0
	elif _step == 24 and _t > 0.5:
		_shot("15_crew_card")
		main.selection.cit_view._pin_t = 0.0
		main.selection.cit_view._hide_tip()
		main.mouse_override = null
		_gov_laws_setup()
		_gov().open()
		_gov().show_tab("laws")
		_gov().refresh()
		_step = 25
		_t = 0.0
	elif _step == 25 and _t > 1.0:
		_gov().refresh()
		var lw := UiApi.laws(s)
		print("CITUI laws: work_day %s, night_work %s | '%s' | '%s'" % [lw.get("work_day"), lw.get("night_work"),
			_gov().law_effects["work_day"].text, _gov().law_effects["night_work"].text])
		_shot("16_gov_laws_effects")
		_gov().show_tab("petitions")
		_gov().refresh()
		_step = 26
		_t = 0.0
	elif _step == 26 and _t > 1.0:
		_gov().refresh()
		for p in UiApi.petitions(s):
			print("CITUI petition family %d (hid %d): '%s' granted day %d" % [p[0], p[2], p[1], p[3]])
		_shot("17_gov_petitions_answer")
		_gov().show_tab("bounties")
		_gov().refresh()
		_step = 27
		_t = 0.0
	elif _step == 27 and _t > 1.0:
		_gov().refresh()
		print("CITUI bounties: %s | post disabled %s | '%s'" % [str(UiApi.bounty_rows(s)), _gov().bounty_post.disabled,
			_gov().bounty_why.text])
		_shot("18_gov_bounties")
		s.paused = false
		_gov().close()
		# lane bldg-crew: the building panel's crew section (public farm with its 2 kept crew, Move, a family's farm)
		main.mouse_override = Vector2(4, 4)
		if _crew_farm > 0:
			var fb = s.colony.building(_crew_farm)
			_goto_tile(Vector2i(int(fb.x), int(fb.y)))
			main.select_building(_crew_farm)
		_step = 30
		_t = 0.0
	elif _step == 30 and _t > 1.0:
		var hc = main.hud_colony
		var cr = hc.crew
		print("CITUI bldg crew: farm %d, section %s, rows %s, head '%s', add %s, -/+ row %s" % [_crew_farm,
			cr != null and cr.visible, str(cr.rows.keys()) if cr != null else "-", cr._head.text if cr != null else "-",
			cr != null and cr.add_button.visible, hc._workers_row.visible])
		_shot("19_bldg_crew")
		_crop("19b_bldg_crew_panel", hc.panel.get_global_rect())
		var mv: Button = null
		if cr != null and not cr.rows.is_empty():
			mv = hc.panel.find_child("CrewAtMove_%d" % int(cr.rows.keys()[0]), true, false)
		if mv != null:
			mv.pressed.emit()
		_step = 31
		_t = 0.0
	elif _step == 31 and _t > 0.8:
		var g = _gov()
		print("CITUI bldg move: picker open %s, alone %s, screen open %s: %s | %s" % [g.picker_open(),
			g.picker.get_parent() == g, g.is_open(), g.picker_title.text, g.picker_now.text])
		_shot("20_bldg_move_picker")
		g.close_picker()
		var pf: Array = _family_farm()
		print("CITUI family farm: %s" % str(pf))
		if pf[0] > 0:
			main.select_building(pf[0])
		_step = 32
		_t = 0.0
	elif _step == 32 and _t > 1.0:
		var hc = main.hud_colony
		var cr = hc.crew
		var moves := 0
		if cr != null:
			for aid in cr.rows:
				if hc.panel.find_child("CrewAtMove_%d" % int(aid), true, false) != null:
					moves += 1
		print("CITUI bldg private: section %s, rows %s, moves %d, add %s, note '%s'" % [cr != null and cr.visible,
			str(cr.rows.keys()) if cr != null else "-", moves, cr != null and cr.add_button.visible,
			cr._note.text if cr != null and cr._note.visible else "(hidden)"])
		_shot("21_bldg_private")
		_crop("21b_bldg_private_panel", hc.panel.get_global_rect())
		print("CITUI SHOTS errors: %d" % _errs.count)
		return true
	return false

## Lane gov-laws-ui: Long work day + By the fires, two open petitions with one granted, two open bounties. Real
## commands first (the sim runs them on the next steps); a petition is seeded on two families (petitions come from
## needs, which a short run may not raise) and pet_granted is seeded only when the grant command did not take.
func _gov_laws_setup() -> void:
	var s = main.sim
	s.enqueue({"type": "cit_law", "tick": int(s.tick), "name": "work_day", "value": "long"})
	s.enqueue({"type": "cit_law", "tick": int(s.tick), "name": "night_work", "value": "fires"})
	var c = s.colony.cit
	var ids := UiApi.family_ids(s)
	var asked: Array = []
	for hid in ids:
		if asked.size() >= 2:
			break
		if String(c.hh.petition[hid]) == "":
			c.hh.petition[hid] = "a depot for their goods"
		asked.append(hid)
	if not asked.is_empty() and UiApi.petitions_answerable(s):
		s.enqueue({"type": "cit_petition", "tick": int(s.tick), "hid": int(asked[0]), "answer": "grant"})
	if UiApi.bounties_on(s):
		s.enqueue({"type": "cit_bounty", "tick": int(s.tick), "op": "post", "res": Defs.Res.LOGS, "units": 60, "reward": 3})
		s.enqueue({"type": "cit_bounty", "tick": int(s.tick), "op": "post", "res": Defs.Res.STONE, "units": 40, "reward": 5})
	_fast(3)
	if not asked.is_empty() and UiApi.petitions_answerable(s) and int(c.hh.pet_granted[asked[0]]) == 0:
		print("CITUI petition grant did not take: seeding pet_granted")
		if String(c.hh.petition[asked[0]]) == "":
			c.hh.petition[asked[0]] = "a depot for their goods"
		c.hh.pet_granted[asked[0]] = int(s.day)
	for hid in asked:
		if String(c.hh.petition[hid]) == "":
			c.hh.petition[hid] = "a depot for their goods"
	s.paused = true      # hold the three shots still: this world has a depot, so the next review would close the seeded petitions

## Lane pub-priv-menus: the --pp shots (see the header).
func _pp_step(s) -> bool:
	var inv = main.inventory
	if _step == 100 and _t > 1.0:
		_shot("pp_picker_" + pp)
		var pr: Rect2 = inv.panel.get_global_rect()
		_crop("pp_picker_zoom_" + pp, Rect2(pr.position, Vector2(pr.size.x * 0.5, pr.size.y * 0.45)))
		print("CITUI pp picker: key %s, chips %d, note '%s'" % [inv._cit_key != null and inv._cit_key.visible,
			inv._cit_tags.size(), inv._cit_note.text if inv._cit_note.visible else ""])
		_pp_hover(inv, true)
		_step = 101
		_t = 0.0
	elif _step == 101 and _t > 0.6:
		_crop("pp_tip_family_" + pp, inv.tip.get_global_rect().merge(inv.tiles[_hov].get_global_rect()))
		print("CITUI pp tip %s: '%s'" % [_hov, inv._tip_cit.text.replace("\n", " | ") if inv._tip_cit.visible else ""])
		_pp_hover(inv, false)
		_step = 102
		_t = 0.0
	elif _step == 102 and _t > 0.6:
		_crop("pp_tip_public_" + pp, inv.tip.get_global_rect().merge(inv.tiles[_hov].get_global_rect()))
		print("CITUI pp tip %s: '%s'" % [_hov, inv._tip_cit.text.replace("\n", " | ") if inv._tip_cit.visible else ""])
		inv.close()
		main.press_menu(main.menus.slot_of("build"))
		_step = 103
		_t = 0.0
	elif _step == 103 and _t > 1.2:
		_shot("pp_dock_" + pp)
		var dock: Control = root.find_child("BuildDock", true, false)
		if dock != null:
			_crop("pp_dock_zoom_" + pp, dock.get_global_rect())
			print("CITUI pp dock: key rows %d, chips %d" % [dock._cit_note.get_child_count(), dock._cit_tags.size()])
		main.press_menu(main.menus.slot_of("build"))
		var sid := 0
		for b in s.colony.buildings:
			if String(b.kind) in ["crate", "storage", "warehouse"] and bool(b.done if "done" in b else true):
				sid = int(b.id)
				break
		main.open_storage(sid)
		_step = 104
		_t = 0.0
	elif _step == 104 and _t > 1.0:
		var sc = main.storage_screen
		_shot("pp_storage_" + pp)
		_crop("pp_storage_zoom_" + pp, (sc.panel as Control).get_global_rect())
		var rows: Array = []
		for r in 4:
			var f := ""
			if sc._cit_on:
				f = "+fam " + (sc.fam_cells[r].get_node("Word") as Label).text
			rows.append("%s %s %s" % [Defs.RES_IDS[r], (sc.store_count[r] as Label).text, f])
		print("CITUI pp storage %d: %s (stock %s)" % [sc.storage_id, rows, Array(s.colony.stock).slice(0, 4)])
		sc.close()
		main.overview.open(s)                # lane pub-priv-stock: the Overview's Stock card, then the Trade screen
		_step = 105
		_t = 0.0
	elif _step == 105 and _t > 1.0:
		var ov = main.overview
		_shot("pp_overview_" + pp)
		_crop("pp_overview_zoom_" + pp, (ov._stock_box as Control).get_global_rect())
		var rows: Array = []
		for r in 4:
			var f := ""
			if ov._cit_on:
				f = "+fam " + (ov.fam_cells[r].get_node("Word") as Label).text
			rows.append("%s %s %s" % [Defs.RES_IDS[r], (ov._stock[r] as Label).text, f])
		print("CITUI pp overview: %s (stock %s)" % [rows, Array(s.colony.stock).slice(0, 4)])
		ov.close()
		main.trade_screen.open(s)
		_step = 106
		_t = 0.0
	elif _step == 106 and _t > 1.0:
		var ts = main.trade_screen
		_shot("pp_trade_" + pp)
		_crop("pp_trade_zoom_" + pp, (ts.levers[0].row as Control).get_global_rect().merge((ts.levers[3].row as Control).get_global_rect()))
		var have: Array = []
		for r in 4:
			have.append("%s %s" % [Defs.RES_IDS[r], (ts.levers[r].have as Label).text])
		print("CITUI pp trade: %s | tip '%s'" % [have, String((ts.levers[0].row as Control).tooltip_text).replace("\n", " | ")])
		ts.close()
		_step = 107
		_t = 0.0
	elif _step == 107 and _t > 1.0:
		var hc = main.hud_colony           # lane pub-priv-hud: the top resource bar (public share in brass, tooltips)
		_shot("pp_hud_" + pp)
		_crop("pp_hud_zoom_" + pp, (hc._res_bar as Control).get_global_rect())
		var counts: Array = []
		for r in 4:
			counts.append("%s %s" % [Defs.RES_IDS[r], (hc._res_counts[r] as Label).text])
		print("CITUI pp hud: %s (stock %s) | tip '%s'" % [counts, Array(s.colony.stock).slice(0, 4),
			String((hc._res_chips[0] as Control).tooltip_text).replace("\n", " | ")])
		print("CITUI SHOTS errors: %d" % _errs.count)
		return true
	return false

var _hov := ""
## Hover the first unlocked picker tile families build (fam) or the first public one.
func _pp_hover(inv, fam: bool) -> void:
	for id in inv.tiles:
		if Inventory.families_build(String(id)) == fam and not inv.is_locked(String(id)):
			_hov = String(id)
			inv._hover(_hov, inv.tiles[_hov])
			return
	_hov = String(inv.tiles.keys()[0])
	inv._hover(_hov, inv.tiles[_hov])

var _win := 0
var _opened := false
var _crew: Array = []
var _crew_farm := 0

## Lane bldg-crew: a farm owned by a landed family, with two of its adults set working there (shot setup only), so the
## panel shows a private building's people. [farm id, [aids]].
func _family_farm() -> Array:
	var s = main.sim
	var hid := 0
	var who: Array = []
	for a in s.colony.agents:
		if a == null or int(a.get("hh", 0)) == 0 or int(a.get("ls", 0)) != 0 or int(a.b) != 0 or _crew.has(int(a.id)):
			continue
		if hid == 0:
			hid = int(a.hh)
		if int(a.hh) == hid and who.size() < 2:
			who.append(int(a.id))
	if hid == 0:
		return [0, []]
	var h: Vector2i = s.hero_tile()
	for r in range(4, 18):
		for dy in range(-r, r + 1):
			for dx in [-r, r]:
				var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if s.colony.placement_error("farm", p.x, p.y) == "":
					var id: int = s.colony.place_for("farm", p.x, p.y, hid)
					if id > 0:
						s.colony.debug_complete(id)
						for aid in who:
							s.colony.agent(aid).b = id
						s.colony.building(id).workers = who.size()
					return [id, who]
	return [0, who]

## Lane crew-work: a works crew of 6 in mixed jobs (two kept at a farm, one at a woodcutter, one sent to build the
## public site, one back on auto, one left to the auto fill), so the roster shows each kind of line.
func _crew_setup() -> void:
	var s = main.sim
	var cit = s.colony.cit
	var DC = load("res://sim/citizens/defs_cit.gd")
	cit.gov.crew_slots = maxi(int(cit.gov.crew_slots), 6)
	for aid in cit.crew_ids():
		_crew.append(int(aid))
	for a in s.colony.agents:
		if _crew.size() >= 6:
			break
		if int(a.get("hh", 0)) != 0 and int(a.get("ls", 0)) == 0 and int(a.b) == 0 and not _crew.has(int(a.id)):
			cit.set_job(int(a.id), DC.Job.CREW, 0)
			_crew.append(int(a.id))
	var farm := _public_kind("farm")
	_crew_farm = farm
	var wc := _public_kind("woodcutter")
	var h = s.colony.cit_host
	var why := []
	if _crew.size() > 0 and farm > 0:
		why.append(h.cit_set_post(_crew[0], farm))
	if _crew.size() > 1 and farm > 0:
		why.append(h.cit_set_post(_crew[1], farm))
	if _crew.size() > 2 and wc > 0:
		why.append(h.cit_set_post(_crew[2], wc))
	if _crew.size() > 3:
		for st in UiApi.public_sites(s):
			s.enqueue(load("res://sim/commands.gd").order(s.tick, "target", [_crew[3]], int(st.x), int(st.y)))
			break
	if _crew.size() > 4:
		why.append(h.cit_set_post(_crew[4], 0))
	_fast(90)
	print("CITUI crew setup: %d crew, farm %d, woodcutter %d, posts %s" % [_crew.size(), farm, wc, str(why)])

func _public_kind(kind: String) -> int:
	var s = main.sim
	var h: Vector2i = s.hero_tile()
	for r in range(4, 16):
		for dy in range(-r, r + 1):
			for dx in [-r, r]:
				var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if s.colony.placement_error(kind, p.x, p.y) == "":
					var id: int = s.colony.place(kind, p.x, p.y)
					if id > 0:
						s.colony.debug_complete(id)
					return id
	return 0

func _goto_tile(tile: Vector2i) -> void:
	var s = main.sim
	if main.command != null and main.command.active:
		main.command.leave(true)
	s.hero_x = posmod(tile.x + 3, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = (tile.y - 2) * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	main._set_zoom(2.0)
	main._reset_view()

func _windows() -> Array:
	var s = main.sim
	return [
		["gov", func(): main.cit_ui.gov.open(), main.cit_ui.gov],
		["people", func(): main.cit_ui.people.open(), main.cit_ui.people],
		["economy", func(): main.econ_screen.open(s), main.econ_screen],
		["trade", func(): main.trade_screen.open(s), main.trade_screen],
		["tech", func(): main.tech_screen.open(s), main.tech_screen],
		["build", func(): main.inventory.open(s), main.inventory],
		["overview", func(): main.overview.open(s), main.overview],
	]

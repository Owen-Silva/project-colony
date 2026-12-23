extends SceneTree
## Lane nits-1223: pictures of the small screen fixes in the running game (main.tscn, the Developed city start):
## the note of a civ's town and the placement tip at the right edge, the Works office's shortlist, the menu bar's
## bubble near Health and Pack, a closed company's panel, "1 log" on the diplomacy desk, a long tooltip.
## Runs on the lane's base too (the "before" pictures), so it calls nothing the lane added.
## Cloud: tools/cloud_nits_shots.sh. Prints "NITS OK|BAD <what>", "NITSHOT <png>", "NITS GATE res=.. checks .. bad .. errors ..".

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const DevBuild = preload("res://game/dev_build.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const SEED := 4242

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("NITS error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var out := "shots"
var tag := "x"
var errs := Errs.new()
var n := 0
var bad := 0

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	DevBuild.force_dev_starts = true
	root.gui_embed_subwindows = true          # a tooltip is drawn into the picture, not into its own window
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func check(ok: bool, what: String) -> void:
	n += 1
	bad += 0 if ok else 1
	print("NITS %s %s" % ["OK" if ok else "BAD", what.replace("\n", " / ")])

func wait(sec: float) -> void:
	await create_timer(sec).timeout
	await process_frame

func shot(nm: String) -> void:
	await process_frame
	await process_frame
	var p := out.path_join("%s_%s.png" % [nm, tag])
	root.get_texture().get_image().save_png(p)
	print("NITSHOT %s" % p)

func view() -> Rect2:
	return root.get_visible_rect()

func inside(c: Control, what: String) -> void:
	var r := c.get_global_rect()
	check(c.is_visible_in_tree() and view().encloses(r), "%s inside the screen %s of %s" % [what, r, view().size])

func hero_to(x: int, y: int) -> void:
	s.hero_x = posmod(x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y

func _run() -> void:
	await wait(3.0)
	var meta: Dictionary = main.world_store.create_world("Developed city", SEED, Defs.Difficulty.CHILL, "")
	meta["dev_start"] = "city"
	main.world_store.save_meta(meta)
	var err: String = main._land_new_world(String(meta.id))
	if main.title != null:
		main.title.visible = false
	s = main.sim
	check(err == "" and s != null and s.colony.econ != null, "the city stands %s" % err)
	main.mouse_override = Vector2(4, 4)
	await wait(2.0)
	s.paused = true
	await bubble()
	await closed_company()
	await officials()
	await placement_tip()
	await desk()
	await town_note()
	print("NITS GATE res=%s checks %d bad %d errors %d" % [tag, n, bad, errs.count])
	quit(0)

## Item 4: the bubble of the menu bar: a menu's name, and a locked menu's longer line.
func bubble() -> void:
	for f in ["name", "locked"]:
		if f == "name":
			main.menu_bar.flash_name(2)
		else:
			main.menu_bar.show_hint(6)
		await process_frame
		await process_frame
		var r: Rect2 = main.menu_bar.hint_box.get_global_rect()
		for c: Control in [main.hud_survival.hp_bar, main.hud_colony.pack_box]:
			check(not c.is_visible_in_tree() or not r.intersects(c.get_global_rect()), "bubble '%s' %s clear of %s %s" % [
				main.menu_bar.hint_label.text, r, c.name, c.get_global_rect()])
		inside(main.menu_bar.hint_box, "bubble")
		await shot("4_bubble_" + f)
	main.menu_bar.hint_box.visible = false

## Item 5.
func closed_company() -> void:
	var c = s.colony
	var firm := -1
	for i in c.econ.snapshot().get("firms", {}).get("fid", []):
		if c.econ.firms.status[int(i)] != DE.FS_LIQUIDATING:
			firm = int(i)
	var id := 0
	for off: Vector2i in c._rings(40):
		var p := Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
		if firm >= 0 and c.placement_error("farm", p.x, p.y) == "":
			id = c.econ_place("farm", Defs.tkey(p.x, p.y), DE.ACC_FIRM + firm, 1)
			if id > 0:
				break
	check(id > 0, "a company's farm stands")
	if id <= 0:
		return
	var b = c.building(id)
	c.econ_abandon(Defs.tkey(int(b.x), int(b.y)), 0)
	hero_to(int(b.x) + int(b.w) + 1, int(b.y) + int(b.h))
	main.select_building(id)
	await wait(1.5)
	var said := 0
	for l: Label in main.hud_colony.panel.find_children("*", "Label", true, false):
		if l.is_visible_in_tree():
			said += l.text.count("no refund")
	check(said == 1, "closed company: 'no refund' said %d times" % said)
	await shot("5_closed_company")
	main.deselect()

## Item 3: the shortlist of the Works office, and then the longest tooltip of the page under a real mouse.
func officials() -> void:
	main.press_menu(main.menus.slot_of("economy"))
	if main.cit_ui != null and main.cit_ui.gov != null:
		main.cit_ui.gov.show_tab("economy")
		await wait(1.0)
		if main.cit_ui.gov.econ_open_button != null:
			main.cit_ui.gov.econ_open_button.pressed.emit()
	await wait(1.0)
	main.econ_screen.show_page("officials")
	await wait(1.0)
	var pg = main.econ_screen.pages.get("officials")
	pg._t_pick("works")
	await wait(1.0)
	for cc in pg.cand_cards:
		for k in ["style", "pay", "hint"]:
			var l: Label = cc.get(k)
			if l == null or not l.is_visible_in_tree():
				continue
			var w: float = l.get_theme_font("font").get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x
			check(w <= l.size.x, "shortlist %s '%s' fits: %d of %d px" % [k, l.text, w, l.size.x])
		check(not cc.card.is_visible_in_tree() or main.econ_screen.panel.get_global_rect().encloses(cc.card.get_global_rect()), "the card is inside the window")
	inside(main.econ_screen.panel, "economy window")
	await shot("3_officials")
	var best: Control = null
	for c: Control in main.econ_screen.find_children("*", "Control", true, false):
		if c.is_visible_in_tree() and c.mouse_filter != Control.MOUSE_FILTER_IGNORE and view().encloses(c.get_global_rect()) \
				and (best == null or c.tooltip_text.length() > best.tooltip_text.length()):
			best = c
	if best != null and best.tooltip_text != "":
		for k in 3:
			var mv := InputEventMouseMotion.new()
			mv.position = best.get_global_rect().get_center() + Vector2(k, 0)
			mv.global_position = mv.position
			mv.relative = Vector2(1, 0)
			root.push_input(mv, true)
			await process_frame
		await wait(1.5)
		await shot("1_tooltip")
		print("NITS tooltip '%s'" % best.tooltip_text)
	main.econ_screen.close()
	await wait(0.5)
	while main.menus.open_slot() >= 0:
		main.press_menu(main.menus.open_slot())
		await wait(0.3)

## Item 1: a long placement tip with the mouse near the right edge.
func placement_tip() -> void:
	main.hud_colony.set_tip("Too far from your town: build next to a road or beside another building, so that your people can walk to it.",
		Vector2(view().size.x - 40, view().size.y * 0.5), false)
	inside(main.hud_colony._tip_box, "placement tip")
	await shot("1_placement_tip")
	main.hud_colony.set_tip("", Vector2.ZERO, true)

## Item 2: an agreement that pays one log a day.
func desk() -> void:
	for id in s.civs.civ_ids():
		if s.civs.macro(id).get("alive", false):
			s.trade.met[id] = [int(s.tick), "explored"]
	if s.diplo == null:
		s.diplo = Diplo.new()
	var cid: int = s.trade.met_ids()[0]
	s.diplo.opened |= 1
	s.diplo._row(s, cid, 0)
	var ts := [Diplo._read_term({"k": "tribute", "s": 0, "n": 1, "res": "logs"}), Diplo._read_term({"k": "tribute", "s": 1, "n": 1, "res": "planks"})]
	s.diplo._write(cid, 0, 1, "offered", s.tick, s.tick + 3 * Defs.DAY_TICKS, ts, 15, 0, "", {})
	s.diplo._after(s, s.tick)
	main.open_diplomacy(cid)
	await wait(1.5)
	var seen := ""
	for l: Label in root.find_children("TermText", "Label", true, false):
		if l.is_visible_in_tree():
			seen += l.text + ". "
	check(seen.contains("1 log a day") and seen.contains("1 plank a day"), "the desk says '%s'" % seen)
	await shot("2_desk")
	for d in root.find_children("*", "", true, false):
		if d.get_script() != null and String(d.get_script().resource_path).ends_with("ui/diplo_screen.gd") and d.is_open():
			d.close()
	await wait(0.5)

## Item 1: the town with the longest line, its note under a mouse near the right edge.
func town_note() -> void:
	var sid := -1
	var line := ""
	for k in s.civs.sets:
		var q := String(s.civs.settlement(int(k)).get("line", ""))
		if q.length() > line.length() and s.trade.is_met(int(s.civs.sets[k].civ)):
			sid = int(k)
			line = q
	print("NITS town %d '%s'" % [sid, line])
	var st: Dictionary = s.civs.sets[sid]
	hero_to(int(st.x), int(st.y))
	s.paused = false
	await wait(2.0)                     # the fog opens round the hero
	s.paused = true
	var tile := Vector2i(int(st.x), int(st.y))
	var tpx: float = main.tile_to_screen(tile + Vector2i(1, 0)).x - main.tile_to_screen(tile).x
	hero_to(int(st.x) - int(view().size.x * 0.42 / maxf(tpx, 1.0)), int(st.y))
	await wait(2.0)
	main.mouse_override = main.tile_to_screen(tile)
	await wait(1.0)
	var box: Control = main.civ_layer._hover_box
	check(main.civ_layer.hover_shown(), "town note is up at %s: '%s'" % [main.mouse_override, main.civ_layer._hover_label.text])
	inside(box, "town note")
	await shot("1_town_note")

extends SceneTree
## Lane store-sells: what a player READS about the town store's credit, in the real game (main.tscn, a town that runs by
## itself), at SIZES ("cs_<what>_<width>.png"):
##   waits   the site card before market day         news    the store's news line on the day it lends
##   lent    the same site card, now owing          family  the family's card in the People screen
##   owes    a later site of a family that still owes
## The town, the loan and the news are the game's own; the mouse is real. "CS ok|FAIL" lines, then "CS SUMMARY pass=.. fail=..".
## LOOK at the pictures. Cloud: tools/qa/cloud_credit_shots.sh

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const ViewApi = preload("res://sim/citizens/view_api.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const SIZES := [Vector2i(1280, 720), Vector2i(393, 852)]
const MARKET_WAIT := 18000 * 12      # a town that never lends in twelve days is a failed run

var main
var qa
var s
var cit
var out := "shots"
var seed_no := 56                    # lends on day 2, and family 5 owes while its next site waits (12-24, day 5)
var _pass := 0
var _fail := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--seed="):
			seed_no = int(a.substr(7))
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()

func check(cond: bool, what: String) -> bool:
	_pass += 1 if cond else 0
	_fail += 0 if cond else 1
	print("CS %s %s" % ["ok" if cond else "FAIL", what.replace("\n", " / ")])
	return cond

func _step_until(done: Callable, most: int) -> bool:
	for i in most:
		s.paused = false
		s.step()
		s.paused = true
		if done.call():
			return true
		if i % 600 == 599:
			await process_frame
	return false

## A family with an unfinished workshop that still lacks something, owing (or not). 0 = none.
func _waiting(owing: bool) -> int:
	for h in cit.hh.ids():
		var bid: int = cit.hh.plan_site[h]
		if cit.hh.is_alive(h) and bid > 0 and (cit.hh.debt[h] > 0) == owing and DC.is_business(cit.hh.plan_kind[h]) \
				and cit.hh.plan_state[h] == DC.Plan.SUPPLYING and not cit.site_lacks(bid).is_empty():
			return h
	return 0

func _run() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.set_window(SIZES[0])
	await qa.wait(3.0)
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = true
	s = Sim.new()
	s.new_game(seed_no)
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	main._attach(s)
	s.paused = true
	cit = s.colony.cit
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.hud_survival.close_help()
	# Hour by hour, so the site card is read while the family still waits for its first market day.
	var fam := 0
	if await _step_until(func(): return s.tick % 600 == 0 and s.tick > 18000 and _waiting(false) > 0, MARKET_WAIT):
		fam = _waiting(false)
	if check(fam > 0, "a family's workshop waits for goods before the store lent anything (tick %d)" % s.tick):
		await _site("waits", cit.hh.plan_site[fam], ["Waits for", "lends"])
	s.events.clear()
	s.event_to.clear()
	var said := [""]
	var lent := func():
		for e in s.events:
			if String(e).contains("lent families"):
				said[0] = String(e)
		return said[0] != ""
	check(await _step_until(lent, MARKET_WAIT), "the store lends (tick %d): %s" % [s.tick, said[0]])
	fam = 0
	for h in cit.hh.ids():
		if cit.hh.debt[h] > 0:
			fam = h
	if check(fam > 0, "family %d owes %d" % [fam, cit.hh.debt[fam] if fam > 0 else 0]):
		await _news(said[0])
		await _site("lent", cit.hh.plan_site[fam], ["The town store lent this family goods", "still owed"])
		await _family(fam)
	fam = 0
	if await _step_until(func(): return s.tick % 600 == 0 and _waiting(true) > 0, MARKET_WAIT):
		fam = _waiting(true)
	if check(fam > 0, "a family that still owes waits for its next site (tick %d)" % s.tick):
		await _site("owes", cit.hh.plan_site[fam], ["still owes the town store", "no new loan"])
	print("CS SUMMARY pass=%d fail=%d" % [_pass, _fail])
	quit()

func _shot(name: String, sz: Vector2i) -> void:
	await qa.shot("cs_%s_%d" % [name, sz.x])

func _quiet() -> void:
	main.hud.clear_news()
	main.hud._toast_until = 0

## The game's own news line: said once by the world, said again for the second size.
func _news(text: String) -> void:
	for sz: Vector2i in SIZES:
		await qa.set_window(sz)
		await qa.wait(0.6)
		_quiet()
		main.hud.news(Defs.one_words(text), [], 6000)
		await qa.wait(0.5)
		var box: Rect2 = main.hud.toast_box.get_global_rect()
		check(main.hud.toast_box.is_visible_in_tree() and main.hud.toast_text() == Defs.one_words(text), "news at %d: %s" % [sz.x, main.hud.toast_text()])
		check(root.get_visible_rect().encloses(box), "news at %d inside the window: %s" % [sz.x, box])
		await _shot("news", sz)
	_quiet()

## The hover card of site bid, by a real mouse at rest on it. The hero stands beside it only for the picture; on a phone
## above it, so the site lies below the goal cards and the map (they fill the top half of a 393 wide window).
func _site(name: String, bid: int, want: Array) -> void:
	var b = s.colony.building(bid)
	if not check(b != null, "%s: site %d is there" % [name, bid]):
		return
	var was := [s.hero_x, s.hero_y, s.prev_x, s.prev_y]
	var cv = main.selection.cit_view
	for sz: Vector2i in SIZES:
		var phone := sz.x < 600
		s.hero_x = posmod(int(b.x) + (int(b.w) / 2 if phone else int(b.w) + 1), Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
		s.hero_y = (int(b.y) + (-1 if phone else int(b.h))) * Defs.SUB + Defs.SUB / 2
		s.prev_x = s.hero_x
		s.prev_y = s.hero_y
		await qa.set_window(sz)
		main._set_zoom(2.0)
		main.cit_ui.sync()
		_quiet()
		await qa.point(Vector2(3, sz.y - 3))
		await qa.wait(1.2)
		var at: Vector2 = main.tile_to_screen(Vector2i(int(b.x) + int(b.w) / 2, int(b.y) + int(b.h) - 1))
		await qa.point(at)
		await qa.wait(1.5)
		var text := String(cv.tip_label.text)
		var flat := " ".join(text.replace("\n", " ").split(" ", false))
		check(cv.tip_layer.visible and want.all(func(w): return flat.contains(w)), "%s card at %d: %s" % [name, sz.x, text])
		var r: Rect2 = cv.tip.get_global_rect()
		check(root.get_visible_rect().encloses(r), "%s card at %d inside the window: %s" % [name, sz.x, r])
		await _shot(name, sz)
	s.hero_x = was[0]
	s.hero_y = was[1]
	s.prev_x = was[2]
	s.prev_y = was[3]

func _family(hid: int) -> void:
	var p = main.cit_ui.people
	for sz: Vector2i in SIZES:
		await qa.set_window(sz)
		_quiet()
		p.open()
		p.show_side("families")
		p.select(hid)
		await qa.wait(0.8)
		var l: Label = p.d["goods"]
		await qa.scroll_into_view(l)
		await qa.wait(0.5)
		check(l.is_visible_in_tree() and l.text.begins_with("owes the town store"), "family card at %d: %s" % [sz.x, l.text])
		check(root.get_visible_rect().encloses(l.get_global_rect()), "family card at %d: the line is inside the window: %s" % [sz.x, l.get_global_rect()])
		var wide: float = l.get_theme_font(&"font").get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x
		check(l.autowrap_mode != TextServer.AUTOWRAP_OFF or wide <= l.size.x + 1.0, "family card at %d: the line is not cut (%d px in %d)" % [sz.x, wide, l.size.x])
		var page: Rect2 = p.panel.get_global_rect()
		check(root.get_visible_rect().encloses(page), "family card at %d: the whole page is inside the window: %s" % [sz.x, page])
		await _shot("family", sz)
		p.close()

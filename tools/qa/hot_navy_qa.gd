extends SceneTree
## Lane hot-navy (v0.2.10): can a player of a NORMAL world (no sandbox, no unlock_all, no /unlock_tech) get from the
## Research screen to warships, warplanes and their defences? Every action is a real key press or mouse click in the
## running game (main.tscn); the sim alone judges.
## Granted by this script (setup only): every node the three navy cards NEED (never the three themselves), a dock, a
## harbour, an airport, research huts, colonists, arms, fuel, goods in the stores.
##   research  R opens the Research screen; the tree's bars are dragged to the card; a click on Card_<id>; the huts'
##             workers earn the points in the sim until the node is done (naval_yards, shipbuilding_heavy, radar_aa).
##   recruit   Army screen, Recruit tab: patrol boat at the dock, destroyer at the harbour, scout and fighter at the airport.
##   build     key 1, the dock's Row_coastal_gun / Row_aa_gun / Row_radar_post, a click on the ground.
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/hot_navy_qa.gd --no-title -- --out=shots --tag=1280x720 [--citizens=0]
## Output: "HOTNAVY ROW PASS|FAIL|INFO | case | what | got", "HOTNAVY SHOT", "HOTNAVY SUMMARY res= pass= fail= errors= shots=".

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Tech = preload("res://sim/tech.gd")
const AD = preload("res://sim/army/army_defs.gd")
const B = preload("res://sim/army/barracks.gd")
const Walls = preload("res://sim/army/walls.gd")
const Outposts = preload("res://sim/outposts.gd")
const Colony = preload("res://sim/colony.gd")
const OP = preload("res://tests/test_outposts_port.gd")
const NC = preload("res://tests/test_navy_cmds.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const R = Defs.Res

const SEED := 727272
const CARDS := ["naval_yards", "shipbuilding_heavy", "radar_aa"]
const DC = preload("res://sim/citizens/defs_cit.gd")
const CREW := 24                 # works crew the player hires: six huts take 12, the rest keep the public jobs going
const STORES := 8                # finished storages, so the research goods always have room
const MAX_TICKS := 120000        # a card not researched after this many sim ticks (over an hour of play) is a FAIL

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("HOTNAVY error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var qa
var s
var c
var h := Vector2i.ZERO
var dock_a := 0
var harbour := 0
var airport := 0
var ob := 0
var out := "shots"
var tag := "x"
var cits := true
var errs := Errs.new()
var counts := {"PASS": 0, "FAIL": 0}
var nshot := 0

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a == "--citizens=0":
			cits = false
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func row(v: String, where: String, what: String, got) -> void:
	if counts.has(v):
		counts[v] = int(counts[v]) + 1
	print("HOTNAVY ROW %s | %s | %s | %s" % [v, where, what, str(got).replace("\n", " / ")])

func ok(where: String, what: String, cond: bool, got) -> bool:
	row("PASS" if cond else "FAIL", where, what, got)
	return cond

func settle() -> void:
	await qa.frames(3)
	await qa.wait(0.35)
	await qa.frames(3)

func steps(n: int) -> void:
	for i in n:
		s.step()

func shot(name: String) -> void:
	await qa.frames(3)
	nshot += 1
	var p := out.path_join("hotnavy_%02d_%s_%s.png" % [nshot, name, tag])
	root.get_texture().get_image().save_png(p)
	print("HOTNAVY SHOT %s" % p)

# --- World --------------------------------------------------------------------------------------------------------

func _grant_reqs(id: String) -> void:
	for n in c.tech.nodes():
		if String(n.id) != id:
			continue
		for q in n.req:
			if not CARDS.has(String(q)) and not c.tech.unlocked(String(q)):
				_grant_reqs(String(q))
				c.tech.unlock(String(q))
			elif CARDS.has(String(q)):
				_grant_reqs(String(q))

## Goods for the huts and mouths, as if the town made them. Counted in the PUBLIC share: the crew works from that,
## not from what the families hold.
func _supply() -> void:
	for g in [[R.PLANKS, 60], [R.CLOTH, 40], [R.BREAD, 60]]:
		var have: int = c.cit.public_stock(g[0]) if c.cit != null else int(c.stock[g[0]])
		if have < int(g[1]):
			c.deposit_goods(g[0], int(g[1]) - have)

## The test helpers write c.stock directly; book the difference to the public share, so the stock the player sees is
## the stock the colony can use.
func _book() -> void:
	if c.cit == null:
		return
	for r in Defs.RES_COUNT:
		var sum: int = c.cit.public_stock(r)
		for f in c.cit.hh.ids():
			sum += c.cit.hh.claim(f, r)
		if int(c.stock[r]) > sum:
			c.cit.deposit(0, r, int(c.stock[r]) - sum)
		elif int(c.stock[r]) < sum:
			c.cit.take(0, r, sum - int(c.stock[r]))
	var bad: String = c.cit.check_ledger()
	if bad != "":
		row("INFO", "setup", "ledger", bad)

## A works crew as a player sets it (Government -> crew places), filled with housed grown-ups who have no job.
func _hire() -> void:
	if c.cit == null:
		return
	c.cit.gov.crew_slots = maxi(int(c.cit.gov.crew_slots), CREW)
	var n: int = c.cit.crew_ids().size()
	for a in c.agents:
		if n >= CREW:
			return
		if int(a.get("hh", 0)) != 0 and int(a.get("ls", 0)) == 0 and int(a.b) == 0 and not c.cit.crew_ids().has(int(a.id)):
			c.cit.set_job(int(a.id), DC.Job.CREW, 0)
			n += 1

## Why research stands still, for a FAIL row.
func _hut_state() -> String:
	var o := "public planks %d; planks %d cloth %d room %d crew %d/%d" % [c.cit.public_stock(R.PLANKS) if c.cit != null else -1, c.stock[R.PLANKS], c.stock[R.CLOTH], c.room_for(R.PLANKS),
		c.cit.crew_ids().size() if c.cit != null else -1, int(c.cit.gov.crew_slots) if c.cit != null else -1]
	for b in c.buildings:
		if String(b.kind) == "research_hut":
			o += " | hut %d workers %d %s" % [int(b.id), int(b.workers), c.cit.host.pub_staff_why(int(b.id)) if c.cit != null else ""]
	return o

func build_world() -> bool:
	var was: bool = Sim.citizens_new_worlds
	Sim.citizens_new_worlds = cits
	var d := OP.claim_docks(SEED)
	Sim.citizens_new_worlds = was
	s = d[0]
	c = d[1]
	h = d[2]
	dock_a = int(d[5])
	ob = int(d[7])
	s.players[0].name = "Owen"
	for id in CARDS:
		_grant_reqs(id)
	harbour = OP._done(c, "harbour", h.x + 74, h.y + 5)
	airport = OP._done(c, "airport", h.x + 20, h.y - 30)
	var huts := 0
	for off: Vector2i in Colony._rings(14):
		if huts >= 6:
			break
		if Defs.tile_dist(Vector2i.ZERO, off) < 4 or c.placement_error("research_hut", h.x + off.x, h.y + off.y) != "":
			continue
		var hid := OP._done(c, "research_hut", h.x + off.x, h.y + off.y)
		huts += 1 if hid > 0 else 0
	var stores := 0
	for off: Vector2i in Colony._rings(18):
		if stores >= STORES:
			break
		if Defs.tile_dist(Vector2i.ZERO, off) < 5 or c.placement_error("storage", h.x + off.x, h.y + off.y) != "":
			continue
		stores += 1 if OP._done(c, "storage", h.x + off.x, h.y + off.y) > 0 else 0
	c.add_colonists(40)
	NC._stock_arms(c)
	NC._home_fuel(c, 80)
	Outposts.store_add(c, ob, R.FUEL, 80)
	_book()
	_supply()
	row("INFO", "setup", "world", "seed=%d citizens=%s jobs_on=%s sandbox=%s huts=%d colonists=%d" % [SEED, c.cit != null,
		c.tech.jobs_on, s.get("sandbox"), huts, c.agents.size()])
	var locked := true
	for id in CARDS:
		locked = locked and not c.tech.unlocked(id)
	ok("setup", "the three navy nodes are NOT researched, everything they need is", locked and c.tech.available("naval_yards")
		and c.tech.available("radar_aa"), "done=%s" % [c.tech.done.keys()])
	return ok("setup", "dock, harbour, airport and a research hut stand", int(d[3]) != 0 and harbour > 0 and airport > 0 and huts > 0,
		"dock %d harbour %d airport %d huts %d (%s / %s)" % [dock_a, harbour, airport, huts,
		c.placement_error("harbour", h.x + 74, h.y + 5), c.placement_error("airport", h.x + 20, h.y - 30)])

# --- Research -----------------------------------------------------------------------------------------------------

func _view_rect(sc: ScrollContainer) -> Rect2:
	var r: Rect2 = qa.rect_of(sc)
	if sc.get_h_scroll_bar().visible:
		r.size.y -= sc.get_h_scroll_bar().size.y
	if sc.get_v_scroll_bar().visible:
		r.size.x -= sc.get_v_scroll_bar().size.x
	return r

## Drags the sideways bar's grabber to the right end and wheels to the bottom, as a player would.
func scroll_to_navy(ts) -> void:
	var sc: ScrollContainer = ts.tree_scroll
	var hb: HScrollBar = sc.get_h_scroll_bar()
	if hb.visible:
		var r: Rect2 = qa.rect_of(hb)
		var y: float = r.get_center().y
		var grab: float = r.position.x + r.size.x * (hb.value + hb.page * 0.5) / maxf(1.0, hb.max_value)
		await qa.drag(Vector2(grab, y), Vector2(r.end.x + 200.0, y))
		await settle()
	for i in 20:
		if sc.scroll_vertical >= int(sc.get_v_scroll_bar().max_value - sc.get_v_scroll_bar().page) - 1:
			break
		await qa.wheel(_view_rect(sc).get_center(), false, 1)
	await settle()

func open_research() -> bool:
	if not main.tech_screen.is_open():
		await qa.tap(KEY_R)
		await settle()
	return ok("research", "R opens the Research screen", main.tech_screen.is_open(), main.tech_screen.is_open())

## The label's own text width against the room it has: a clipped name reads as cut off.
func _clipped(l: Label) -> String:
	var f := l.get_theme_font("font")
	var w: float = f.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x
	return "" if w <= l.size.x + 0.5 else "'%s' %.0f px in %.0f" % [l.text, w, l.size.x]

func look_cards() -> void:
	var ts = main.tech_screen
	await scroll_to_navy(ts)
	var view := _view_rect(ts.tree_scroll)
	for id in CARDS:
		var cd = ts.cards.get(id)
		if not ok("look", "the tree has a card for %s" % id, cd != null and cd.is_visible_in_tree(), cd):
			continue
		var r: Rect2 = qa.rect_of(cd)
		ok("look", "scrolled right and down, the whole %s card is in view" % id, view.grow(1.0).encloses(r), "card %s view %s" % [r, view])
		var bad: Array = []
		for k in ["name", "cost"]:
			var w := _clipped(ts.parts[id][k])
			if w != "":
				bad.append(w)
		ok("look", "%s: name and cost are not clipped" % id, bad.is_empty(), "%s name='%s' cost='%s'" % [bad, ts.parts[id].name.text, ts.parts[id].cost.text])
	await qa.point(view.position + Vector2(4, 4))
	await shot("research_three_cards")

func research(id: String) -> bool:
	if not await open_research():
		return false
	var ts = main.tech_screen
	await scroll_to_navy(ts)
	var cd = ts.cards.get(id)
	if not ok("research", "the %s card is there to click" % id, cd != null and cd.is_visible_in_tree() and _view_rect(ts.tree_scroll).has_point(qa.center_of(cd)), cd):
		return false
	await qa.click(cd)
	steps(2)
	await settle()
	if not ok("research", "a click on the %s card starts it" % id, c.tech.current == id, "current='%s'" % c.tech.current):
		return false
	await shot("research_%s" % id)
	await qa.tap(KEY_R)
	await settle()
	var t0: int = s.tick
	while not c.tech.unlocked(id) and int(s.tick) - t0 < MAX_TICKS:
		if (int(s.tick) - t0) % 300 == 0:
			_supply()
			_hire()
		s.step()
		if (int(s.tick) - t0) % 900 == 0:
			await process_frame
	return ok("research", "the huts finish %s in the sim" % id, c.tech.unlocked(id), "%d ticks (%.1f min of play), progress %d of %d; %s" % [
		int(s.tick) - t0, (int(s.tick) - t0) / 1800.0, c.tech.progress(id), c.tech.cost(id), _hut_state()])

# --- Recruit ------------------------------------------------------------------------------------------------------

func rows_of(k: String) -> Array:
	var r: Array = []
	for u in NC._rows(c):
		if String(AD.UNITS[int(s.army.kind[u])].id) == k:
			r.append(int(u))
	return r

func _find(name: String):
	return main.army_screen.root.find_child(name, true, false)

func recruit(cls: String, port: int, where: String) -> void:
	var before := rows_of(cls)
	NC._home_fuel(c, 60)
	_book()
	if not main.army_screen.is_open():
		await qa.tap(KEY_1 + main.menus.slot_of("army"))
		await settle()
	var scr = main.army_screen
	if not ok("recruit", "the Army screen opens", scr.is_open(), scr.is_open()):
		return
	await qa.click(_find("Tab_Recruit"))
	await settle()
	var cb = _find("Cls_" + cls)
	if not ok("recruit", "%s is listed and open" % cls, cb != null and not cb.disabled, cb):
		await shot("recruit_%s_blocked" % cls)
		return
	scr.scroll.ensure_control_visible(cb)
	await settle()
	await qa.click(cb)
	await settle()
	var pb = _find("Port_%d" % port)
	if not ok("recruit", "%s: the port picker lists the %s" % [cls, where], pb != null, pb):
		await shot("recruit_%s_blocked" % cls)
		return
	scr.scroll.ensure_control_visible(pb)
	await settle()
	await qa.click(pb)
	await settle()
	var go = _find("Recruit")
	var pw = _find("PortWhy")
	if not ok("recruit", "%s: Recruit is open" % cls, go != null and not go.disabled, "why='%s'" % [pw.text if pw != null else ""]):
		await shot("recruit_%s_blocked" % cls)
		return
	scr.scroll.ensure_control_visible(go)
	await settle()
	await shot("recruit_%s" % cls)
	await qa.click(go)
	await settle()
	steps(3)
	await settle()
	var no := ""
	for e in s.events:
		if String(e).begins_with("Can't recruit"):
			no = String(e)
	ok("recruit", "the sim has a new %s at the %s" % [cls, where], rows_of(cls).size() == before.size() + 1 and no == "",
		"%d -> %d refusal='%s'" % [before.size(), rows_of(cls).size(), no])

# --- Build --------------------------------------------------------------------------------------------------------

func place(kind: String, near: Vector2i) -> void:
	for i in Defs.RES_COUNT:      # its price, as if the town made the goods
		var price := int(Defs.BUILDINGS_ARMY[kind].cost[i])
		if price > 0:
			c.deposit_goods(i, price)
	var bm = main.build_mode
	if not bm.active:
		await qa.tap(KEY_1 + main.menus.slot_of("build"))
		await settle()
	if not ok("build", "%s: Build mode opens" % kind, bm.active, bm.active):
		return
	var dock = bm.dock
	var rw = dock.find_child("Row_" + kind, true, false)
	if not ok("build", "%s: a row in the Build dock, not locked" % kind, rw != null and rw.is_visible_in_tree() and not dock.is_locked(kind),
			"row=%s locked=%s" % [rw, dock.is_locked(kind)]):
		await shot("build_%s_blocked" % kind)
		return
	var view: Rect2 = qa.rect_of(dock.scroll)
	for i in 120:
		if view.encloses(qa.rect_of(rw)):
			break
		await qa.wheel(view.get_center(), qa.rect_of(rw).position.y < view.position.y, 1)
	await settle()
	await shot("build_dock_%s" % kind)
	await qa.click(rw)
	await settle()
	if not ok("build", "%s: a click on the row starts placing it" % kind, main.army_overlay.placing() == kind, main.army_overlay.placing()):
		return
	main.map_view.center_on(near.x + 0.5, near.y + 0.5)    # framing only
	await settle()
	var at := Vector2i(-1, -1)
	for off: Vector2i in Colony._rings(14):
		var p := Vector2i(posmod(near.x + off.x, Defs.WORLD_W), near.y + off.y)
		if s._wall_tile_why(c, p.x, p.y) != "" or main.building_at(p) != 0 or c.is_road(p.x, p.y):
			continue
		if kind == "coastal_gun" and not s.shore_tile(p.x, p.y):
			continue
		if qa.world_point(p, 70.0) == null:
			continue
		at = p
		break
	if not ok("build", "%s: a free tile on screen" % kind, at.x >= 0, at):
		return
	await qa.click(qa.world_point(at, 70.0))
	steps(4)
	await settle()
	var k: int = c.walls.kind_at(at.x, at.y)
	ok("build", "%s: the click puts it in the sim" % kind, k >= 0 and Walls.kind_name(k) == kind, "at %s kind '%s'" % [at,
		Walls.kind_name(k) if k >= 0 else "-"])
	await shot("build_%s_placed" % kind)
	await qa.click(qa.world_point(at, 70.0), MOUSE_BUTTON_RIGHT)
	await settle()

# --- Run ----------------------------------------------------------------------------------------------------------

func _run() -> void:
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.frames(30)
	if not build_world():
		_finish()
		return
	main._attach(s)
	if main.title != null:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var sh = main.get("hud_survival")
	if sh != null and sh.has_method("close_help"):
		sh.close_help()
	s.paused = true
	await settle()
	if await open_research():
		await look_cards()
		await qa.tap(KEY_R)
		await settle()
	for id in CARDS:
		await research(id)
	await open_research()
	await scroll_to_navy(main.tech_screen)
	await qa.point(Vector2(4, 4))
	await shot("research_all_done")
	await qa.tap(KEY_R)
	await settle()
	await recruit("patrol_boat", dock_a, "dock")
	await recruit("destroyer", harbour, "harbour")
	await recruit("scout_plane", airport, "airport")
	await recruit("fighter", airport, "airport")
	await qa.tap(KEY_ESCAPE)
	await settle()
	for kind in ["coastal_gun", "aa_gun", "radar_post"]:
		await place(kind, h + (Vector2i(18, 17) if kind == "coastal_gun" else Vector2i(4, 3)))
	_finish()

func _finish() -> void:
	print("HOTNAVY SUMMARY res=%s citizens=%d pass=%d fail=%d errors=%d shots=%d" % [tag, int(cits), counts.PASS, counts.FAIL, errs.count, nshot])
	quit(0 if counts.FAIL == 0 and errs.count == 0 else 1)

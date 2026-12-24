extends SceneTree
## Lane v023-j1: TRANSPORTQA gate. Ports, boat lines and boarding driven through the REAL controls of the running game
## (main.tscn): the Build dock's Dock row and a real map click, the building panel's Port row, the Boat lines window's
## pickers and buttons, the Board window. Every on-screen number is checked against the sim, every refusal text
## against the event the sim posts for the same command, and every press against the sim state it changed.
## One seeded world, painted east of my home (the tests/test_transport_hooks.gd arena): grass dx 5..40, dy -40..40;
## water strips dx 12..15 and dx 30. Dock A is pre-built at (10, -1); dock B is placed by a real click at (10, 29).
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/transport_qa.gd --no-title -- --out=shots --tag=1280x720
## Output: "TRANSPORTQA PASS/FAIL/INFO/SHOT", "TRANSPORTQA SUMMARY pass=N fail=M shots=K errors=E res=<tag>", then
## "TRANSPORTQA GATE OK" or "TRANSPORTQA GATE FAIL <first failed check>". Exit 0 when OK.

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("TRANSPORTQA error: %s:%d: %s" % [file, line, why if why != "" else code])

const Defs = preload("res://sim/defs.gd")
const SimS = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const LinesPanel = preload("res://ui/transport/lines_panel.gd")
const BoardPanel = preload("res://ui/transport/board_panel.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const WorldStore = preload("res://game/world_store.gd")   # v0.2.3 polish: the planet name for SEED
const R = Defs.Res

const SEED := 515151
const SETTLE_S := 0.4
const W := Defs.Terrain.WATER
const G := Defs.Terrain.GRASS

var main
var s
var c
var ov
var out := "shots"
var tag := "x"
var errs := Errs.new()
var npass := 0
var nfail := 0
var nshot := 0
var first_fail := ""
var h0 := Vector2i.ZERO
var bid_a := 0
var bid_b := 0
var pa := 0
var pb := 0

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

# --- Plumbing (tools/qa/bridges_qa.gd) ----------------------------------------------------------------------------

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
		print("TRANSPORTQA PASS %s" % name)
	else:
		nfail += 1
		if first_fail == "":
			first_fail = name
		print("TRANSPORTQA FAIL %s %s" % [name, why])
	return cond

func info(t: String) -> void:
	print("TRANSPORTQA INFO " + t)

func shot(name: String) -> void:
	await _frames(3)
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("transport_%s_%s.png" % [name, tag])
	img.save_png(p)
	nshot += 1
	print("TRANSPORTQA SHOT %s %s" % [p, img.get_size()])

func _mouse_move(at: Vector2, held: bool) -> void:
	main.mouse_override = at
	var mv := InputEventMouseMotion.new()
	mv.position = at
	mv.global_position = at
	mv.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	root.push_input(mv, true)
	await process_frame

func _mouse_button(at: Vector2, down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	e.position = at
	e.global_position = at
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	root.push_input(e, true)
	await process_frame

func _wheel_down(at: Vector2) -> void:
	main.mouse_override = at
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_WHEEL_DOWN
		e.pressed = down
		e.factor = 1.0
		e.position = at
		e.global_position = at
		root.push_input(e, true)
	await process_frame

## A real left click at a screen point / at a control's centre.
func click_at(at: Vector2) -> void:
	await _mouse_move(at, false)
	await _frames(3)
	await _mouse_button(at, true)
	await _mouse_button(at, false)

func click(cn: Control) -> void:
	await click_at(cn.get_global_transform_with_canvas() * (cn.size * 0.5))

## An OptionButton picked as a player does: a real click opens it, then item i (simp_title_qa.gd _pick).
func pick(o: OptionButton, i: int) -> void:
	await click(o)
	await _frames(3)
	var pop := o.get_popup()
	if pop != null and pop.visible:
		pop.hide()
	o.select(i)
	o.item_selected.emit(i)
	await _frames(3)

func view() -> Rect2:
	return Rect2(Vector2.ZERO, root.get_visible_rect().size)

func fits(name: String, cn: Control) -> void:
	var r := cn.get_global_rect()
	ok(name + "_on_screen", cn.is_visible_in_tree() and view().grow(0.5).encloses(r), "rect %s view %s" % [r, view()])

## v0.2.3 polish: the HUD at this size (393 / 320 clipped the health text, hotbar, resource bar, PAUSED badge): every
## piece on screen, the health text's own width too (centred on its bar), and the bar clear of the clock card.
func hud_fits(when: String) -> void:
	var hc = main.hud_colony
	var hs = main.hud_survival
	fits("hud_res_bar_" + when, hc._res_bar)
	fits("hud_hotbar_" + when, hc._hotbar_col)
	fits("hud_health_bar_" + when, hs.hp_bar)
	fits("hud_clock_card_" + when, hs._card)
	if main.hud.status_label.is_visible_in_tree():
		var sl: Label = main.hud.status_label
		var sw := sl.get_combined_minimum_size().x
		var sr := sl.get_global_rect()
		ok("hud_badge_on_screen_" + when, sr.end.x <= view().size.x + 0.5 and sr.end.x - sw >= -0.5,
			"badge '%s' ends %.0f width %.0f view %s" % [sl.text, sr.end.x, sw, view()])
		ok("hud_badge_clear_of_card_" + when, not Rect2(sr.end.x - sw, sr.position.y, sw, sr.size.y).intersects(hs.card_rect()),
			"badge x %.0f..%.0f card %s" % [sr.end.x - sw, sr.end.x, hs.card_rect()])
	var hl: Label = hs.hp_label
	var hr := hl.get_global_rect()
	var tw := hl.get_combined_minimum_size().x
	var cx := hr.get_center().x
	ok("hud_health_text_on_screen_" + when, cx - tw * 0.5 >= -0.5 and cx + tw * 0.5 <= view().size.x + 0.5,
		"'%s' x %.0f..%.0f view %s" % [hl.text.replace("\n", " | "), cx - tw * 0.5, cx + tw * 0.5, view()])
	ok("hud_bar_clear_of_card_" + when, not hc.top_rect().intersects(hs.card_rect()),
		"bar %s card %s" % [hc.top_rect(), hs.card_rect()])
	var mm = main.minimap
	if mm is Control and mm.visible:
		ok("hud_minimap_clear_of_bar_" + when, not mm.get_global_rect().intersects(hc.top_rect()),
			"minimap %s bar %s" % [mm.get_global_rect(), hc.top_rect()])
		ok("hud_minimap_on_screen_" + when, mm.get_global_rect().end.y <= view().size.y + 0.5,
			"minimap %s view %s" % [mm.get_global_rect(), view()])
	info("hud %s k=%d bar %s card %s hotbar %s health %s" % [when, GameTheme.ui_scale, hc.top_rect(), hs.card_rect(),
		hc._hotbar_col.get_global_rect(), hs.hp_bar.get_global_rect()])

## Clicks a Port row button. When the row is off screen (393x852 in run 4: the building panel is wider than the
## screen, not this lane's code), port_row_on_screen has already failed with the rect; this names the cause and
## presses the button by its signal so the windows behind it are still tested.
func press_row(pr: Control, b: Button) -> void:
	if view().grow(0.5).encloses(b.get_global_rect()):
		await click(b)
		return
	var bp := pr.get_parent() as Control
	while bp != null and not (bp is PanelContainer):
		bp = bp.get_parent() as Control
	var pw := bp.get_combined_minimum_size().x if bp != null else -1.0
	print("TRANSPORTQA INFO row off screen: building panel min width %d > view %d (ui_scale %d); pressed %s by signal" % [
		int(pw), int(view().size.x), int(GameTheme.ui_scale), b.name])
	b.pressed.emit()
	await _frames(2)

func tile_at(dx: int, dy: int) -> Vector2i:
	return Vector2i(Defs.wrap_x(h0.x + dx), h0.y + dy)

func paint(x0: int, y0: int, x1: int, y1: int, terr: int) -> void:
	var w = s.world
	for y: int in range(y0, y1 + 1):
		for x: int in range(x0, x1 + 1):
			var t := tile_at(x, y)
			if w.blocked.has(Defs.tkey(t.x, t.y)):
				continue
			w.tile(t.x, t.y)
			w.set_tile(t.x, t.y, terr)

func look_tile(t: Vector2i) -> void:
	var hx := t.x * Defs.SUB + Defs.SUB / 2
	var hy := t.y * Defs.SUB + Defs.SUB / 2
	s.hero_x = hx; s.prev_x = hx; s.hero_y = hy; s.prev_y = hy

func cam_to(dx: int, dy: int) -> void:
	var t := tile_at(dx, dy)
	var hx: float = float(s.hero_x) / float(Defs.SUB) * Defs.TILE_PX
	var tx: float = (float(t.x) + 0.5) * Defs.TILE_PX
	var wpx := float(Defs.WORLD_W * Defs.TILE_PX)
	tx = hx + (fposmod(tx - hx + wpx * 0.5, wpx) - wpx * 0.5)
	main.build_mode._cx = tx
	main.build_mode._cy = (float(t.y) + 0.5) * Defs.TILE_PX

## The screen point whose ghost is a `kind` footprint with its top-left on tile (dx, dy).
func scr_place(kind: String, dx: int, dy: int) -> Vector2:
	var sz: Vector2i = Defs.bdef(kind).size
	var t := tile_at(dx, dy)
	return ov.to_screen(float(t.x) + sz.x * 0.5, float(t.y) + sz.y * 0.5)

## A screen point over the bare map: the pointer there hovers no Control (no window, bar or dock).
func free_spot() -> Vector2:
	var vs: Vector2 = main.get_viewport().get_visible_rect().size
	for fy in [0.5, 0.4, 0.6, 0.3, 0.7]:
		for fx in [0.5, 0.6, 0.4, 0.7, 0.8, 0.85, 0.9, 0.3, 0.2]:
			var p := Vector2(vs.x * fx, vs.y * fy)
			await _mouse_move(p, false)
			await _frames(2)
			if main.get_viewport().gui_get_hovered_control() == null:
				return p
	info("free_spot: none found, using the centre")
	return vs * 0.5

## Pans the build camera so a `kind` footprint on tile (dx, dy) sits on a free screen point; returns that point.
func clear_place(kind: String, dx: int, dy: int) -> Vector2:
	var want := await free_spot()
	cam_to(dx, dy)
	await settle()
	var t := tile_at(dx, dy)
	var ppt: float = (ov.to_screen(float(t.x) + 1.0, float(t.y)) - ov.to_screen(float(t.x), float(t.y))).x
	var q := scr_place(kind, dx, dy)
	if ppt > 0.0:
		main.build_mode._cx += (q.x - want.x) / ppt * Defs.TILE_PX
		main.build_mode._cy += (q.y - want.y) / ppt * Defs.TILE_PX
		await settle()
	q = scr_place(kind, dx, dy)
	info("clear_place %s (%d, %d) at %s (free spot %s)" % [kind, dx, dy, q, want])
	return q

func last_event() -> String:
	return String(s.events[s.events.size() - 1]) if s.events.size() > 0 else ""

## Sends `cmd` the way a window's `command` signal does (main._enqueue_ui_command) and returns the sim's new event,
## read in the same frame it was made. Root cause of '(no event)' in runs 3-5: main._update_hud runs at 4 Hz
## (_hud_timer 0.25 s) and toasts then clears sim.events; the old read came after `await _frames(2)`, so whenever the
## HUD beat fell inside those two frames the event was already gone (timing, hence it moved between resolutions).
## After the frames, said_toast is the HUD's toast: what the player actually saw.
var said_toast := ""

func sim_says(cmd: Dictionary) -> String:
	s.events.clear(); s.event_to.clear()              # the log holds 20 and a repeat of the last line would look like no event
	var t0 := int(s.tick)
	var q0: int = s.pending_count()
	main._enqueue_ui_command(cmd)
	var q1: int = s.pending_count()
	# No frame may pass between the enqueue and the step (main's clock would apply it and the HUD consume the event).
	var said := "(no event)"
	var to := -2
	var steps := 0
	for i in 30:
		run_ticks(1)
		steps += 1
		if s.events.size() > 0:
			said = last_event()
			to = int(s.event_to[s.event_to.size() - 1]) if s.event_to.size() == s.events.size() else -3
			break
	info("sim_says %s tick %d->%d queue %d->%d->%d steps %d main.sim==s %s by=%s me=%d players %d event_to %d '%s'" % [
		String(cmd.get("type", "")), t0, int(s.tick), q0, q1, int(s.pending_count()), steps, str(main.sim == s),
		str(cmd.get("by", "-")), int(main.me), s.players.size(), to, said])
	main.hud.clear_news()
	main.hud._toast = ""
	main.hud._toast_until = 0                         # (nothing up: the next message shows at once)
	await settle()                                    # >= one 4 Hz HUD beat: main toasts the newest event
	said_toast = String(main.hud._toast)
	return said

func docks_at(dx: int, dy: int) -> int:
	var t := tile_at(dx, dy)
	for b in c.buildings:
		if b.kind == "dock" and int(b.x) == t.x and int(b.y) == t.y:
			return int(b.id)
	return 0

# --- World --------------------------------------------------------------------------------------------------------

func build_world() -> void:
	s = SimS.new()
	s.new_game(SEED)
	s.players[0].name = "Owen"
	c = s.players[0].colony
	h0 = c.home
	paint(5, -40, 40, 40, G)
	paint(12, -40, 15, 40, W)
	paint(30, -40, 30, 40, W)
	c.tech.unlock("boatbuilding")
	bid_a = c.place("dock", tile_at(10, -1).x, tile_at(10, -1).y)
	if bid_a > 0:
		c.debug_complete(bid_a)
	c.stock[R.PLANKS] += 300
	c.stock[R.PARTS] += 30
	var room_id: int = c.place("storage", tile_at(6, -12).x, tile_at(6, -12).y)
	if room_id > 0:
		c.debug_complete(room_id)
	for guard in 64:          # the arena's trim (test_transport_hooks.two_docks): room for unloads
		if 200 - int(c.room_for(R.IRON_ORE)) <= 0:
			break
		var best := -1
		for r in Defs.RES_COUNT:
			if r == R.PLANKS or r == R.PARTS or c.is_food(r):
				continue
			if best < 0 or int(c.stock[r]) > int(c.stock[best]):
				best = r
		if best < 0 or int(c.stock[best]) <= 0:
			break
		c.stock[best] = maxi(0, int(c.stock[best]) - 50)
	info("seed=%d home=%s dockA=%d" % [SEED, h0, bid_a])

# --- Cases --------------------------------------------------------------------------------------------------------

## The Build dock's Dock row, a refused click inland (the toast = placement_error), a real click on the shore.
func case_build() -> void:
	# lane simp-c item 5: with one dock the Port row says what a second dock is for; Lines/Board wait for it
	main.select_building(bid_a)
	await settle()
	var pr1 = row()
	if ok("port_row_one_dock", pr1 != null and pr1.is_visible_in_tree(), "no PortRow in dock A's panel"):
		ok("port_hint_one_dock", pr1.hint.is_visible_in_tree() and pr1.hint.text == pr1.ONE_DOCK_HINT
			and not pr1.btn_row.visible and not pr1.lines_btn.is_visible_in_tree() and not pr1.board_btn.is_visible_in_tree(),
			"hint '%s' shown=%s buttons shown=%s" % [pr1.hint.text, pr1.hint.is_visible_in_tree(), pr1.btn_row.visible])
		fits("port_row_one_dock", pr1)
		await shot("port_row_one_dock")
	main.select_building(-1)
	await settle()
	look_tile(tile_at(8, 10))
	main._set_zoom(1.0)
	await settle()
	main.build_mode.enter()
	await settle()
	main._set_zoom(1.0)
	cam_to(10, 20)
	await settle()
	var dock = main.build_mode.dock
	var row = dock.find_child("Row_dock", true, false) if dock != null else null
	if not ok("dock_row_shown", row != null and row.visible, "no visible Row_dock after boatbuilding"):
		return
	var air = dock.find_child("Row_airport", true, false)
	ok("airport_row_hidden_before_tech", air != null and not air.visible, "airport row visible without its tech")
	var hb = dock.find_child("Row_harbour", true, false)
	info("harbour row visible=%s" % [hb != null and hb.visible])
	var over: Vector2 = dock.scroll.get_global_rect().get_center()
	var notches := 0
	while not dock.scroll.get_global_rect().encloses(row.get_global_rect()) and notches < 80:
		await _wheel_down(over)
		notches += 1
	await settle()
	# v023-polish2: at 320 the top-right minimap covered the right edge of the build list; it now narrows to clear
	# the picker column (or hides) while Build mode is open, at every size.
	var mmb = main.minimap
	if mmb is Control and mmb.visible:
		ok("build_list_clear_of_minimap", not mmb.get_global_rect().intersects(dock.get_global_rect()),
			"minimap %s build list %s" % [mmb.get_global_rect(), dock.get_global_rect()])
	info("build list %s minimap %s visible %s" % [dock.get_global_rect(), mmb.get_global_rect() if mmb is Control else Rect2(),
		mmb.visible if mmb is Control else false])
	await shot("build_dock")
	await click(row)
	await settle()
	if not ok("dock_row_holds_dock", main.build_kind == "dock", "build_kind='%s'" % main.build_kind):
		return
	# Refused: an inland grass tile.
	await click_at(scr_place("dock", 20, 22))
	await settle()
	var g: Vector2i = main.ghost_tile
	var err: String = main.my_placement_error("dock", g.x, g.y)
	ok("inland_refused", err != "", "placement_error empty at %s" % g)
	ok("toast_is_placement_error", main.hud._toast == "Can't build here: " + err, "toast '%s' err '%s'" % [main.hud._toast, err])
	await shot("dock_refused")
	# Placed: the arena's dock B spot on the strip's west bank. The camera brings it to a screen point with no window
	# or bar under the pointer first (at 1280x720 it sat under the hotbar, at 393x852 under the Build dock).
	await click_at(await clear_place("dock", 10, 29))
	await settle()
	run_ticks(3)
	await settle()
	bid_b = docks_at(10, 29)
	ok("dock_placed_by_click", bid_b > 0, "no dock at %s (ghost %s, toast '%s')" % [tile_at(10, 29), main.ghost_tile, main.hud._toast])
	main.build_kind = ""
	main.build_mode.leave(true)
	await settle()
	if bid_b > 0:
		c.debug_complete(bid_b)
	run_ticks(3)
	await settle()
	ok("two_ports", s.transport != null and s.transport.ports_of(0).size() == 2, "ports=%s" % ("null" if s.transport == null else str(s.transport.ports_of(0).size())))
	if s.transport != null:
		pa = int(s.transport.port_of_building(bid_a))
		pb = int(s.transport.port_of_building(bid_b))

func row() -> Node:
	return main.hud_colony.find_child("PortRow", true, false)

func lines_win() -> Node:
	return main.hud_colony.find_child("LinesWindow", true, false)

func board_win() -> Node:
	return main.hud_colony.find_child("BoardWindow", true, false)

func wait_plan(lp) -> void:
	for i in 900:
		if int(lp.code) != -1:
			return
		await process_frame

## The Port row, the Boat lines window: a refusal (= the sim's event), the preview (= the planner + the sim's tpt),
## Open line (= the line the sim made), the list.
func case_lines() -> void:
	main.select_building(bid_a)
	await settle()
	var pr = row()
	if not ok("port_row_shown", pr != null and pr.is_visible_in_tree(), "no PortRow in dock A's panel"):
		return
	ok("port_row_text", pr.info.text == "Dock 1: 0 lines", "'%s'" % pr.info.text)
	ok("port_buttons_two_docks", pr.lines_btn.is_visible_in_tree() and pr.board_btn.is_visible_in_tree()
		and not pr.hint.is_visible_in_tree() and pr.lines_btn.tooltip_text == pr.LINES_TIP and pr.board_btn.tooltip_text == pr.BOARD_TIP,
		"Lines %s Board %s hint %s" % [pr.lines_btn.is_visible_in_tree(), pr.board_btn.is_visible_in_tree(), pr.hint.is_visible_in_tree()])
	fits("port_row", pr)
	await shot("port_row")
	await press_row(pr, pr.lines_btn)
	await settle()
	var lp = lines_win()
	if not ok("lines_window_open", lp != null and lp.visible, "Lines did not open the window"):
		return
	fits("lines_window", lp.panel)
	ok("from_is_this_dock", lp.from_pick.get_item_text(lp.from_pick.selected) == "Dock 1", lp.from_pick.get_item_text(lp.from_pick.selected))
	ok("vessel_is_barge", lp.vkind() == DT.V_BARGE, "vkind %d" % lp.vkind())
	# Refusal: To = From.
	await pick(lp.to_pick, 0)
	await wait_plan(lp)
	var shown: String = lp.preview.text
	ok("same_refused_on_screen", shown == LinesPanel.refusal(Lines.R_SAME, DT.V_BARGE), "'%s'" % shown)
	ok("same_send_disabled", lp.send_btn.disabled, "Open line enabled on a refusal")
	await shot("lines_refused")
	var said := await sim_says(lp.build_cmd())
	ok("same_text_is_sim_event", said == shown, "sim '%s' screen '%s'" % [said, shown])
	ok("same_toast_is_sim_event", said_toast == said, "toast '%s' sim '%s'" % [said_toast, said])
	ok("same_no_line", s.transport.lines_of(0).size() == 0, "a refused line exists")
	# Preview: To = dock B, goods = planks, way = both.
	await pick(lp.to_pick, 1)
	var pi: int = lp.goods.find(R.PLANKS)
	await pick(lp.res_pick, maxi(pi, 0))
	await pick(lp.dir_pick, 0)
	await wait_plan(lp)
	var pta: Dictionary = s.transport.port(pa)
	var ptb: Dictionary = s.transport.port(pb)
	var vd := DT.vdef(DT.V_BARGE)
	var wr = WaterRoute.plan(s.world, pta.berth, ptb.berth, bool(vd.get("deep", false)), int(vd.range))
	var want_len := Vessel.route_len(wr.result) if int(wr.reason) == 0 else -1
	var want_eta := want_len * int(vd.tpt)
	var want := "Route %d tiles, %s each way." % [want_len, LinesPanel.eta_text(want_eta)]
	ok("preview_is_planner_len_x_tpt", lp.preview.text == want, "screen '%s' want '%s' (planner reason %d)" % [lp.preview.text, want, int(wr.reason)])
	ok("send_enabled", not lp.send_btn.disabled, "Open line disabled, code %d" % int(lp.code))
	await shot("lines_preview")
	var planks0 := int(c.stock[R.PLANKS])
	await click(lp.send_btn)
	await _frames(2)
	run_ticks(5)
	await settle()
	var ls: Array = s.transport.lines_of(0)
	if ok("line_opened", ls.size() == 1, "lines=%d last event '%s'" % [ls.size(), last_event()]):
		var l: Dictionary = ls[0]
		ok("line_len_is_shown_len", int(l.len) == want_len and int(l.len) == int(lp.route_len), "sim %d screen %d" % [int(l.len), int(lp.route_len)])
		ok("line_fields", int(l.a) == pa and int(l.b) == pb and int(l.v) == DT.V_BARGE and int(l.dir) == 2 and (l.res as Array) == [R.PLANKS], str(l))
		ok("barge_built", s.transport.vessels_of(0).size() == 1 and int(c.stock[R.PLANKS]) < planks0, "vessels=%d planks %d -> %d" % [s.transport.vessels_of(0).size(), planks0, int(c.stock[R.PLANKS])])
		var entry = lp.list_box.get_node_or_null("Line_%d" % int(l.id))
		var txt := String(entry.get_node("Text").text) if entry != null else ""
		ok("list_shows_line", txt == lp.line_text(l) and txt.begins_with("Dock 1 <> Dock 2") and txt.contains("%d tiles" % int(l.len)), "'%s'" % txt)
		fits("lines_window_listed", lp.panel)
		await shot("lines_list")
		await case_add(lp, int(l.id))
		await case_remove(lp, int(l.id))
	await click(lp.close_btn)
	await settle()
	ok("lines_closed", not lp.visible, "x did not close")

## Lane reach-2: "Add boat" in the line's row, a real click: the row's price is what the sim takes, the row's count is
## what the sim holds, and with both berths taken it is grey with the sim's own words.
func case_add(lp, lid: int) -> void:
	var entry = lp.list_box.get_node_or_null("Line_%d" % lid)
	if not ok("add_row", entry != null and entry.has_node("Buttons/Add"), "no Add in Line_%d" % lid):
		return
	var add: Button = entry.get_node("Buttons/Add")
	var del: Button = entry.get_node("Buttons/Delete")
	var note: Label = entry.get_node("AddNote")
	c.stock[R.PLANKS] = int(c.stock[R.PLANKS]) + 200
	c.stock[R.PARTS] = int(c.stock[R.PARTS]) + 50
	run_ticks(Defs.TICK_RATE)
	await settle()
	lp.list_scroll.ensure_control_visible(note)
	lp.list_scroll.ensure_control_visible(add)
	await settle()
	info("add row: scale %d add %s delete %s note %s scroll %s" % [int(GameTheme.ui_scale), add.get_global_rect(),
		del.get_global_rect(), note.get_global_rect(), lp.list_scroll.get_global_rect()])
	var room: Rect2 = lp.list_scroll.get_global_rect().grow(0.5)
	ok("add_in_view", room.encloses(add.get_global_rect()), "add %s scroll %s" % [add.get_global_rect(), room])
	for cn in [add, del, note]:
		var r: Rect2 = cn.get_global_rect()
		ok("add_width_%s" % cn.name, r.position.x >= room.position.x and r.end.x <= room.end.x, "%s in %s" % [r, room])
	ok("add_as_tall_as_delete", is_equal_approx(add.size.y, del.size.y), "%s vs %s" % [add.size, del.size])
	ok("add_lit", not add.disabled and add.text == "Add boat", "'%s' '%s'" % [add.text, note.text])
	ok("add_price", note.text == "One more river barge costs 40 planks, 5 parts.", "'%s'" % note.text)
	await shot("lines_add")
	var n0: int = s.transport.vessels_of(0).size()
	var pl0 := int(c.stock[R.PLANKS]) + planks_aboard()
	await click(add)
	run_ticks(2)
	await settle()
	ok("add_built", s.transport.vessels_of(0).size() == n0 + 1, "vessels %d -> %d event '%s'" % [n0, s.transport.vessels_of(0).size(), last_event()])
	# The line carries planks, so the docked boats load some in the same ticks: count those too, the rest is the price.
	var pl1 := int(c.stock[R.PLANKS]) + planks_aboard()
	ok("add_paid", pl0 - pl1 == 40, "planks %d -> %d (aboard %d)" % [pl0, pl1, planks_aboard()])
	run_ticks(Defs.TICK_RATE)
	await settle()
	ok("add_counted", String(entry.get_node("Text").text).contains("%d river barges (" % (n0 + 1)), "'%s'" % entry.get_node("Text").text)
	ok("add_full_grey", add.disabled and note.text.ends_with(LinesPanel.refusal(Lines.R_BERTHS, DT.V_BARGE)), "'%s' '%s'" % [add.text, note.text])
	lp.list_scroll.ensure_control_visible(note)
	fits("lines_window_added", lp.panel)
	await shot("lines_add_full")

## Lane reach-3: "Remove boat" in the line's row, a real click: one barge off, its goods back, grey at the last one.
func case_remove(lp, lid: int) -> void:
	var entry = lp.list_box.get_node_or_null("Line_%d" % lid)
	if not ok("remove_row", entry != null and entry.has_node("Buttons/Remove"), "no Remove in Line_%d" % lid):
		return
	var rem: Button = entry.get_node("Buttons/Remove")
	var note: Label = entry.get_node("RemoveNote")
	lp.list_scroll.ensure_control_visible(rem)
	await settle()
	var room: Rect2 = lp.list_scroll.get_global_rect().grow(0.5)
	ok("remove_in_view", room.encloses(rem.get_global_rect()), "%s in %s" % [rem.get_global_rect(), room])
	ok("remove_lit", not rem.disabled and rem.text == "Remove boat" and not note.visible, "'%s' '%s'" % [rem.text, note.text])
	var n0: int = lp.vessels_on(lid)
	var pl0 := int(c.stock[R.PLANKS]) + planks_aboard() + planks_at_ports()
	await click(rem)
	run_ticks(2)
	await settle()
	ok("remove_done", lp.vessels_on(lid) == n0 - 1, "on the line %d -> %d event '%s'" % [n0, lp.vessels_on(lid), last_event()])
	var pl1 := int(c.stock[R.PLANKS]) + planks_aboard() + planks_at_ports()
	ok("remove_goods_kept", pl0 == pl1, "planks %d -> %d" % [pl0, pl1])
	run_ticks(Defs.TICK_RATE)
	await settle()
	ok("remove_last_grey", rem.disabled and note.visible and note.text == sim_words_last(), "'%s' '%s'" % [rem.text, note.text])
	lp.list_scroll.ensure_control_visible(note)
	await settle()
	fits("lines_window_removed", lp.panel)
	await shot("lines_remove_last")

func sim_words_last() -> String:
	return LinesPanel.refusal(Lines.R_LAST, DT.V_BARGE)

func planks_at_ports() -> int:
	var n := 0
	for p in s.transport.ports_of(0):
		n += int(s.transport.buffer_of(int(p.id))[R.PLANKS])
	return n

func planks_aboard() -> int:
	var n := 0
	for v in s.transport.vessels_of(0):
		n += int(v.hold[R.PLANKS])
	return n

## The Board window: far (= the sim's refusal), at the dock (Board -> aboard; hero status), sailing.
func case_board() -> void:
	main.select_building(bid_a)
	await settle()
	var pr = row()
	if pr == null or not pr.is_visible_in_tree():
		ok("board_row", false, "no PortRow")
		return
	look_tile(tile_at(0, 0))
	await press_row(pr, pr.board_btn)
	await settle()
	var bw = board_win()
	if not ok("board_window_open", bw != null and bw.visible, "Board did not open the window"):
		return
	fits("board_window", bw.panel)
	var b = bw.list_box.get_node_or_null("Board_%d" % pb)
	if not ok("board_button", b != null, "no Board_%d (lines %d)" % [pb, s.transport.lines_of(0).size()]):
		return
	ok("board_far_disabled", b.disabled, "enabled with the hero at home")
	var shown: String = bw.note.text
	await shot("board_far")
	var said := await sim_says(Commands.board(int(s.tick), pa, pb))
	ok("far_text_is_sim_event", said == shown and shown == "%s." % Lines.reason_text(Lines.R_HERO_FAR, 0), "sim '%s' screen '%s'" % [said, shown])
	ok("far_toast_is_sim_event", said_toast == said, "toast '%s' sim '%s'" % [said_toast, said])
	var pt: Dictionary = s.transport.port(pa)
	look_tile(pt.land)
	await settle()
	ok("board_near_enabled", not b.disabled, "still disabled at the dock: '%s' (vessel %s)" % [bw.note.text, str(s.transport.vessels_of(0))])
	await click(b)
	await _frames(2)
	run_ticks(3)
	await settle()
	var vid := int(s.transport.hero_aboard(0))
	ok("hero_aboard", vid != 0 and s.hero_riding(0), "hero_aboard=%d event '%s'" % [vid, last_event()])
	if vid != 0:
		var v: Dictionary = s.transport.vessel(vid)
		var st: String = BoardPanel.hero_status(s, 0)
		var want := ("Aboard River barge" if int(v.st) == Vessel.ST_SAILING else "Waiting at dock (River barge)")
		ok("status_text", st == want and bw.status.text == st, "status '%s' window '%s' want '%s'" % [st, bw.status.text, want])
		ok("hud_status", String(main.hud_survival.hp_label.text).ends_with("\n" + st), "'%s'" % main.hud_survival.hp_label.text)
		var far_txt := "%s." % Lines.reason_text(Lines.R_HERO_FAR, 0)   # v0.2.3 polish: boarding drops the stale refusal
		ok("no_stale_far_toast", not (main.hud.toast_box.visible and String(main.hud._toast) == far_txt),
			"toast '%s' still up after boarding" % main.hud._toast)
		ok("hero_hidden_aboard", not main.colony_view.hero_node.visible, "hero drawn at the dock while aboard")
		await shot("board_waiting")
		await click(bw.close_btn)
		await settle()
		var sailed := false
		for i in 40:
			run_ticks(100)
			if int(s.transport.vessel(vid).get("st", -1)) == Vessel.ST_SAILING:
				sailed = true
				break
		await settle()
		if sailed:
			ok("status_aboard_sailing", BoardPanel.hero_status(s, 0) == "Aboard River barge" and String(main.hud_survival.hp_label.text).ends_with("\nAboard River barge"), "'%s'" % main.hud_survival.hp_label.text)
			ok("hero_hidden_sailing", not main.colony_view.hero_node.visible, "hero drawn at the dock while sailing")
			hud_fits("sailing")
			await shot("board_sailing")
			await boat_hover(vid)
		else:
			info("the barge did not sail within 4000 ticks (st %d)" % int(s.transport.vessel(vid).get("st", -1)))

## Lane fs-final c: the real pointer over the sailing barge opens its hover card, and the card's time is the sim's
## own arrival tick in game hours, the lines panel's words (LinesPanel.eta_text), not real minutes and seconds.
func boat_hover(vid: int) -> void:
	var layer = null
	for ch in main.colony_view.get_children():
		if ch.has_method("hover_text") and ch.has_method("node_of"):
			layer = ch
	if not ok("boat_hover_layer", layer != null, "no vessel layer under colony_view"):
		return
	# Close the dock panel first: hover cards sit on layer 2, under the HUD (same as border/civ/courier hovers),
	# so an open panel next to the boat would hide part of the card in the shot.
	main.select_building(-1)
	await _frames(2)
	var keep = main.mouse_override
	var txt := ""
	for i in 6:
		var n: Node2D = layer.node_of(vid)
		if n == null:
			break
		await _mouse_move(layer.get_global_transform_with_canvas() * (n.position + Vector2(0, -6)), false)
		await _frames(3)
		txt = String(layer.hover_text())
		if txt != "":
			break
	var v: Dictionary = s.transport.vessel(vid)
	var want := "Arrives in %s" % LinesPanel.eta_text(int(v.get("t1", 0)) - int(s.tick))
	var clock := RegEx.create_from_string("[0-9]+m [0-9]{2}s|\\b[0-9]+s\\b").search(txt) != null
	ok("boat_hover_game_hours", txt.contains(want) and not clock,
		"card '%s' want '%s' (sim t1 %d tick %d)" % [txt.replace("\n", " | "), want, int(v.get("t1", 0)), int(s.tick)])
	await shot("boat_hover")
	main.mouse_override = keep
	await _mouse_move(keep if keep != null else root.get_visible_rect().size * 0.5, false)

## The list's Delete button (= Commands.line_del: the line is gone).
func case_delete() -> void:
	main.select_building(bid_a)
	await settle()
	var pr = row()
	if pr == null or not pr.is_visible_in_tree():
		ok("delete_row", false, "no PortRow")
		return
	await press_row(pr, pr.lines_btn)                 # 393 run 5: a plain click missed the off-screen row; the window stayed shut
	await settle()
	var lp = lines_win()
	if not ok("delete_lines_open", lp != null and lp.visible, "Lines did not open the window"):
		return
	var ls: Array = s.transport.lines_of(0)
	if ls.is_empty():
		ok("delete_has_line", false, "no line to delete")
		return
	var lid := int(ls[0].id)
	info("before delete: %s" % lp.line_text(ls[0]).replace("\n", " | "))
	var entry = lp.list_box.get_node_or_null("Line_%d" % lid)
	if not ok("delete_button", entry != null, "no Line_%d" % lid):
		return
	await click(entry.get_node("Buttons/Delete"))
	await _frames(2)
	run_ticks(3)
	await settle()
	ok("line_deleted", s.transport.lines_of(0).size() == 0, "lines=%d event '%s'" % [s.transport.lines_of(0).size(), last_event()])
	ok("list_empty", lp.list_head.text == "Your lines: none yet", "'%s'" % lp.list_head.text)
	await shot("lines_deleted")
	await click(lp.close_btn)
	await settle()

# --- Run --------------------------------------------------------------------------------------------------------

func _run() -> void:
	await _frames(30)
	build_world()
	main._attach(s)
	# v0.2.3 polish: main booted its own world on a random seed (no --seed) and named the planet from it; _attach
	# swaps the sim but not the name, so the shots showed a different name each run for SEED. Name it from SEED, as
	# a world entered with no meta name would be (main._enter_world / WorldStore.shown_planet).
	main.planet_name = WorldStore.shown_planet("", int(s.seed))
	main.hud_survival.set_planet(main.planet_name)
	info("planet=%s" % main.planet_name)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.mouse_override = root.get_visible_rect().size * 0.5
	s.paused = true
	ov = main.army_overlay
	await settle()
	run_ticks(20)
	await settle()
	hud_fits("start")
	await shot("hud_start")
	await case_build()
	if pa > 0 and pb > 0:
		await case_lines()
		await case_board()
		await case_delete()
	else:
		ok("ports_ready", false, "pa=%d pb=%d" % [pa, pb])
	if errs.count > 0:
		ok("script_errors", false, "%d engine/script errors logged" % errs.count)
	print("TRANSPORTQA SUMMARY pass=%d fail=%d shots=%d errors=%d res=%s" % [npass, nfail, nshot, errs.count, tag])
	if nfail == 0:
		print("TRANSPORTQA GATE OK")
	else:
		print("TRANSPORTQA GATE FAIL %s" % first_fail)
	quit(0 if nfail == 0 else 1)

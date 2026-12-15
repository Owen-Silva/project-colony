extends SceneTree
## Lane v021-fixup proof: drives the real game (main.tscn) through the v0.2.1 layout fixes at one resolution
## (pass --resolution; the runner loops 1280x720 and 1920x1080), shots into --out, one FIXUP PASS|FAIL line per check,
## then "FIXUP SUMMARY res=<tag> pass=N fail=N errors=N".
##   5e  joined as a guest (an in-process host, the title's real Multiplayer / Join / Continue controls): the resource
##       row is filled within a few frames of the world starting, not after the ticker's next 0.5 s poll.
##   5d  the "You are <name>, <colour>" card hides while the pause menu is open (Esc) and comes back after Resume.
##   5c  a session line bound while the bar is hidden (on the title) sits under the resource strip once the bar shows,
##       centred, on its chip: never over the strip.
##   5a  a town with many goods: the ticker's edge fade, shot of the strip.
##   5f  the Government (G) and Economy (Y) windows' close hints name the real keys.
##   5b  the Economy charts' axis labels sit inside the chart.
## godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/fixup_shots.gd -- --out=shots --tag=1280x720

const QA = preload("res://tools/qa/qa_lib.gd")
const Session = preload("res://net/session.gd")
const Sim = preload("res://sim/sim.gd")
const NetPorts = preload("res://tests/net_ports.gd")
const Defs = preload("res://sim/defs.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const Prewarm = preload("res://game/prewarm.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const T = preload("res://tests/test_citizens_charter.gd")
const GovScreen = preload("res://ui/gov_screen.gd")
const EconScreen = preload("res://ui/econ/econ_screen.gd")

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			if (why + code).contains("res://game/audio/") or (why + code).contains(".ogg"):
				return
			count += 1
			print("FIXUP error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var qa
var out := "shots"
var tag := "x"
var fails := 0
var passes := 0
var _errs := Errs.new()
var _host

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QA.new(self, out)
	qa.main = main
	main.game_quit = func() -> void: pass
	_run.call_deferred()

func check(what: String, ok: bool, detail: String = "") -> bool:
	if ok:
		passes += 1
	else:
		fails += 1
	print("FIXUP %s %s %s %s" % ["PASS" if ok else "FAIL", tag, what, detail])
	return ok

func shot(name: String) -> void:
	await qa.shot("fixup_%s_%s" % [tag, name])

func _run() -> void:
	await qa.frames(30)
	var parts := tag.split("x")
	if parts.size() == 2 and int(parts[0]) > 0:
		await qa.set_window(Vector2i(int(parts[0]), int(parts[1])))
	Session.save_name("Owen")
	await _step_join()
	await _step_town()
	if _host != null and is_instance_valid(_host):
		_host.close()
	check("no script errors", _errs.count == 0, "errors %d" % _errs.count)
	print("FIXUP SUMMARY res=%s pass=%d fail=%d errors=%d" % [tag, passes, fails, _errs.count])
	quit(0 if fails == 0 and _errs.count == 0 else 1)

# --- 5e / 5d: join a host as a guest -----------------------------------------------------------------------------

func _step_join() -> void:
	var s = Sim.new()
	s.new_game(31337)
	_host = Session.new()
	_host.log_lines = false
	_host.key_override = "qa-fixup-host-0123456789abcdef"
	_host.players_path = "user://qa_fixup_players.json"
	root.add_child(_host)
	var err: String = NetPorts.start_host(_host, s, "Hosty")
	if not check("in-process host listens", err == "", err):
		return
	# The host's own line is a fixture here (its HUD-less label would sit at y=6); step 5c places it through the HUD.
	if _host._label != null:
		_host._label.get_parent().visible = false
	OS.set_environment("COLONY_MP_URL", "ws://127.0.0.1:%d" % NetPorts.port_of(_host))
	if not await _mp_page():
		return
	var e = qa.node("InviteCode")
	var j = qa.node("JoinaFriend")
	if not check("invite box and Join button", e != null and j != null):
		return
	await qa.fill(e, String(_host.code))
	await qa.click(j)
	var ok: bool = await qa.until(func(): return main.playing or main.title.current_page() == "names", 20.0)
	if ok and not main.playing:
		await qa.frames(4)
		await qa.fill(main.title._join_name, "Sam")
		await qa.click(main.title._continue_btn)
	# 5e: count frames from the world starting to the resource row holding goods.
	ok = await qa.until(func(): return main.playing and main.net != null, 20.0)
	if not check("joined as a guest", ok and main.menu_role() == "guest", "role %s" % main.menu_role()):
		return
	var hc = main.hud_colony
	var n := 0
	while hc.tick_shown.is_empty() and n < 240:
		await process_frame
		n += 1
	check("5e resource row filled right after the join", n <= 4 and not hc.tick_shown.is_empty(),
		"frames %d goods %d" % [n, hc.tick_shown.size()])
	# The title fades out over the first frames: the row must already be up (and drawn) the frame it is gone.
	ok = await qa.until(func(): return not main.title.visible, 10.0)
	check("5e the row is up the frame the title is gone", ok and not hc.tick_shown.is_empty()
		and hc._tick_view != null and hc._tick_view.is_visible_in_tree(),
		"title_gone=%s goods %d" % [str(ok), hc.tick_shown.size()])
	# The shipped prewarm cover (game/prewarm.gd: a still of the last frame, "Loading world...") sits over the world
	# for its first frames; the shots wait for it to go so they show what the player then sees.
	var cf := 0
	while _cover_up() and cf < 1200:
		await process_frame
		cf += 1
	print("FIXUP note %s prewarm cover up %d frames after the title hid" % [tag, cf])
	await shot("join_row")
	# 5d: the "You are" card, then the pause menu over it.
	ok = await qa.until(_card_up, 8.0)
	check("5d 'You are' card shows after the join", ok, "'%s'" % String(main.hud.notice_text))
	await shot("you_are_card")
	var q: Button = await _pause()
	if not check("pause menu opens (Esc)", q != null):
		return
	await qa.frames(3)
	var nb: Control = main.hud.notice_box
	check("5d the card hides while the pause menu is open", nb == null or not nb.visible)
	var hud = main.hud
	var pi: int = hud.panel.get_index()
	var lb = hud.letters_button
	check("the players chip and Letters draw under the pause menu", hud.players_chip.get_index() < pi
		and (lb == null or not is_instance_valid(lb) or lb.get_parent() != hud.root or lb.get_index() < pi),
		"chip %d letters %d menu %d" % [hud.players_chip.get_index(), lb.get_index() if lb != null and
		is_instance_valid(lb) else -1, pi])
	await shot("pause_over_card")
	await qa.click(main.hud._resume)
	await qa.frames(4)
	check("5d Resume closes the pause menu", not main.hud.menu_open())
	ok = await qa.until(func(): return nb != null and nb.visible, 2.0)
	check("5d the card comes back after Resume", ok)
	await shot("card_after_resume")
	# Leave to the title (the real button), for the single-player town next.
	q = await _pause()
	if q != null:
		await qa.click(q)
	ok = await qa.until(func(): return main.title.visible and not main.playing, 15.0)
	check("Leave goes to the title", ok)
	await qa.frames(10)

# --- 5c / 5a / 5f / 5b: a chartered town -------------------------------------------------------------------------

func _sign_charter(s) -> void:
	var c = s.colony
	var hid := 0
	for b in c.buildings:
		if String(b.kind) == Charter.KIND and b.done:
			hid = int(b.id)
	if not check("the town has a finished Town Hall", hid != 0):
		return
	main.select_building(hid)
	await qa.frames(10)
	var hc = main.hud_colony
	var sign = hc.find_child("SignCharter", true, false)
	var sign_up: bool = sign != null and sign.is_visible_in_tree() and not sign.disabled
	if sign_up:
		await qa.click(sign)
		await qa.frames(10)
	var conf = hc.find_child("ConfirmCharter", true, false)
	var conf_up: bool = conf != null and conf.is_visible_in_tree() and not conf.disabled
	if conf_up:
		await qa.click(conf)
		await qa.frames(4)
	var was_paused: bool = s.paused
	var until: int = int(s.tick) + Defs.DAY_TICKS
	while int(s.tick) < until:
		s.paused = false
		var k := 0
		while k < 200 and int(s.tick) < until:
			s.step()
			k += 1
		s.paused = true
		await qa.frames(1)
	s.paused = was_paused
	main.deselect()
	await qa.frames(10)
	check("Sign + Confirm on the Town Hall charter the town", Charter.chartered(c) and bool(main.econ_chartered()),
		"sign_up=%s confirm_up=%s chartered=%s" % [str(sign_up), str(conf_up), str(Charter.chartered(c))])

func _step_town() -> void:
	# 5c: the HUD follows a hosting session while the bar is hidden (the title), the way main's own host session is
	# followed through the title's names page; its "Hosting: ..." line must land under the bar once the bar shows.
	if _host != null and is_instance_valid(_host) and _host._label != null:
		_host._label.get_parent().visible = true
		main.hud.bind_session(_host)
		await qa.frames(4)
	HostColony.jobs_new_worlds = true
	var s = T._town(T.SEED)
	HostColony.jobs_new_worlds = false
	var c = s.colony
	if not Charter.hall_done(c):
		c.tech.unlock("civics")
		var hp: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
		var hid: int = c.place_checked(Charter.KIND, hp.x, hp.y)
		if hid != 0:
			c.debug_complete(hid)
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.mouse_override = Vector2(4, 4)
	await qa.frames(30)
	var hc = main.hud_colony
	var top: Rect2 = hc.top_rect()
	print("FIXUP note %s top_rect %s goods %d fade_px %.1f" % [tag, str(top), hc.tick_shown.size(),
		float(hc._tick_view.fade_px) if hc._tick_view != null else -1.0])
	if _host != null and is_instance_valid(_host) and _host._label != null:
		var l: Label = _host._label
		var ok: bool = await qa.until(func(): return l.visible and l.text != "", 3.0)
		var r := Rect2(l.get_global_transform_with_canvas().origin, l.size)
		var vw := float(root.get_visible_rect().size.x)
		check("5c hosting line shows", ok, "'%s'" % l.text)
		check("5c hosting line sits under the resource strip", top.has_area() and r.position.y >= top.end.y - 0.5
			and not r.intersects(top), "line %s strip %s" % [str(r), str(top)])
		# v0.2.3 polish3: the line is a chip centred under the resource bar (slid aside only to clear a HUD control)
		var clear := true
		for o in main.hud.session_line_avoid():
			if (o as Rect2).has_area() and r.intersects(o):
				clear = false
		var centred := absf(r.get_center().x - top.get_center().x) <= 2.0
		var dodged := r.position.y > top.end.y + r.size.y
		var mid := Rect2(Vector2(top.get_center().x - r.size.x * 0.5, r.position.y), r.size)
		for o in main.hud.session_line_avoid():
			if (o as Rect2).has_area() and mid.intersects(o):
				dodged = true
		check("5c hosting line is centred under the resource bar", clear and (centred or dodged),
			"line %s bar centre %.1f of %.1f" % [str(r), top.get_center().x, vw])
		await shot("hosting_line_strip")
		# Lane v021-names: STORAGE FULL while hosting starts below the "Hosting: invite code" chip, not over it.
		var stock0: Array = _fill_storage(c)
		var hs = main.hud_survival
		ok = await qa.until(func(): return hs.banner_rect().has_area(), 3.0)
		var br: Rect2 = hs.banner_rect()
		r = Rect2(l.get_global_transform_with_canvas().origin, l.size)
		check("5g STORAGE FULL banner shows (hosting)", ok, "free %d" % int(c.storage_free()))
		check("5g banner's top is below the hosting chip's bottom", ok and br.position.y >= r.end.y - 0.5
			and not br.intersects(r), "banner %s chip %s" % [str(br), str(r)])
		await shot("storage_full_hosting")
		main.hud.bind_session(null)
		_host.close()
		_host.queue_free()
		_host = null
		await qa.frames(6)
		# Single player (no session line): the banner sits where it always did, under the bar.
		var k := float(GameTheme.ui_scale)
		var want := maxf(60.0 * k, hc.top_rect().end.y + 3.0 * k)
		br = hs.banner_rect()
		check("5g single player: banner top unchanged (under the bar)", br.has_area() and absf(br.position.y - want) <= 0.5
			and main.hud._line_h == 0.0, "banner %s want top %.1f line_h %.1f" % [str(br), want, float(main.hud._line_h)])
		await shot("storage_full_single")
		_restore_storage(c, stock0)
		await qa.frames(4)
	# 5a: a town's worth of goods scrolling, edges faded.
	check("5a ticker has goods", hc.tick_shown.size() > 0, "goods %d" % hc.tick_shown.size())
	await shot("ticker_town")
	# The Economy window opens only after the charter (cit_ui.econ_unlocked), so sign it the way a player does (as
	# govqa's sign_charter): select the finished Town Hall, click Sign, click Confirm, then let a day pass.
	await _sign_charter(s)
	# 5f: Government (G), then the Economy window (Y in a citizens world).
	await qa.tap(KEY_G)
	await qa.frames(10)
	var g = main.cit_ui.gov if main.cit_ui != null else null
	if check("G opens the Government window", g != null and g.is_open()):
		var h = g.find_child("CloseHint", true, false)
		check("5f Government close hint", h != null and String(h.text) == GovScreen.HINT_CLOSE,
			"'%s'" % (String(h.text) if h != null else "none"))
		await shot("gov_close_hint")
		# The Economy window through the Government's Economy tab and its real "Economy (Y)" button (as govqa).
		await qa.click(g.tab_buttons["economy"])
		await qa.frames(10)
		if g.econ_open_button != null and g.econ_open_button.is_visible_in_tree():
			await qa.click(g.econ_open_button)
			await qa.frames(10)
	var es = main.econ_screen
	if not check("the Government's Economy button opens the Economy window", es.is_open(),
			"gov_open=%s playing=%s modal=%s" % [str(g != null and g.is_open()), str(main.playing), str(main._modal())]):
		return
	var h2 = es.find_child("CloseHint", true, false)
	var want := EconScreen.HINT_CLOSE_CIT if UiApi.on(s) else EconScreen.HINT_CLOSE
	check("5f Economy close hint", h2 != null and String(h2.text) == want,
		"'%s' want '%s'" % [String(h2.text) if h2 != null else "none", want])
	# 5b: every page with a chart: the axis labels inside the chart's box.
	var charts := 0
	for p in EconScreen.PAGES:
		var id := String(p[0])
		if not es.tab_shown(id):
			continue
		await qa.click(es.tab_buttons[id])
		await qa.frames(12)
		if es.current != id:
			check("econ page %s shows" % id, false, "current %s" % str(es.current))
			continue
		var seen := 0
		for hi in es.find_children("AxisHi", "", true, false):
			var ch = hi.get_parent()
			if not (ch is Control) or not (ch as Control).is_visible_in_tree():
				continue
			var cr := Rect2(ch.get_global_transform_with_canvas().origin,
				ch.size * ch.get_global_transform_with_canvas().get_scale())
			for nm in ["AxisHi", "AxisLo"]:
				var lb = ch.find_child(nm, false, false)
				if lb == null or not (lb as Control).visible or String(lb.text) == "":
					continue
				var xf: Transform2D = lb.get_global_transform_with_canvas()
				var lr := Rect2(xf.origin, lb.size * xf.get_scale())
				check("5b %s chart %d %s inside the chart" % [id, seen, nm], cr.grow(0.5).encloses(lr),
					"label %s chart %s" % [str(lr), str(cr)])
			seen += 1
		if seen > 0:
			charts += seen
			await shot("econ_%s" % id)
	check("5b at least one chart checked", charts > 0, "charts %d" % charts)
	# 5f: the keys the hint names close it: Y (citizens world), then Esc.
	await qa.tap(KEY_Y)
	await qa.frames(6)
	check("5f Y closes the Economy window", not es.is_open())
	await qa.tap(KEY_Y)
	await qa.frames(6)
	check("5f Y opens the Economy window again", es.is_open(), "gov_open=%s modal=%s menu=%s" % [
		str(g != null and g.is_open()), str(main._modal()), str(main.hud.menu_open())])
	await qa.tap(KEY_ESCAPE)
	await qa.frames(6)
	check("5f Esc closes the Economy window", not es.is_open())

## Lane v021-names: storage at capacity (a shot-only stock edit, as tools/qa/goal_shots.gd _fill); returns the old stock.
func _fill_storage(c) -> Array:
	var old: Array = c.stock.duplicate()
	var free: int = c.storage_free()
	if free > 0:
		c.stock[0] += free
	return old

func _restore_storage(c, old: Array) -> void:
	for i in old.size():
		c.stock[i] = old[i]

func _cover_up() -> bool:
	for ch in main.get_children():
		if ch.get_script() == Prewarm and ch.cover != null and is_instance_valid(ch.cover):
			return true
	return false

func _card_up() -> bool:
	var nb = main.hud.notice_box
	return nb != null and nb.visible and String(main.hud.notice_text).begins_with("You are")

# --- Helpers (as tools/qa/mpmenu_qa.gd) -----------------------------------------------------------------------------

func _mp_page() -> bool:
	for i in 5:
		if main.title.visible and main.title.current_page() == "multiplayer":
			return true
		var b: Button = qa.button("Multiplayer", main.title)
		if b == null:
			b = qa.button("Back", main.title)
		if b == null:
			break
		await qa.click(b)
		await qa.frames(6)
	return check("on the Multiplayer page", main.title.current_page() == "multiplayer", main.title.current_page())

func _pause() -> Button:
	for i in 5:
		var q = qa.node("QuitButton")
		if q != null:
			return q as Button
		await qa.tap(KEY_ESCAPE)
		await qa.frames(4)
	return qa.node("QuitButton") as Button

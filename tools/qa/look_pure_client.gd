extends SceneTree
## Lane look-pure: the real game (game/main.gd, really drawn) on one copy of the grown town of tests/look_town.gd,
## every menu, tab and building panel opened in turn while the town's command script runs; a second copy without any
## screen gets the same commands. The two must stay the same world, hash for hash, after every frame that stepped.
##   xvfb-run godot --path . --rendering-driver opengl3 --fixed-fps 30 -s tools/qa/look_pure_client.gd -- --ticks=6000
## (--fixed-fps 30 = one step a frame, as fast as the machine draws.) Ends "LOOKPURE CLIENT GATE OK|BAD ...".

const Town = preload("res://tests/look_town.gd")

var o := {"ticks": "6000", "families": "60", "seed": "4242", "hold": "6"}
var w = Town.new()
var main
var log_cmds: Array = []      # [tick, command]: everything the looked copy was told, script and screens alike
var ui_sent := 0
var opened := {}              # what was opened -> how often it really was open
var refused := {}
var start := 0
var scripted := -1            # last tick the script ran for
var landed: Array = []
var checks := 0
var views: Array = []
var frame_n := 0
var over := false

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=")
		if kv.size() == 2:
			o[kv[0]] = kv[1]
	_go.call_deferred()

func _go() -> void:
	var why: String = w.make(int(o.seed), int(o.families), true)
	if why != "":
		_end(false, "no town: " + why)
		return
	_meet()
	main = load("res://game/main.gd").new()
	main.show_title = false
	main.save_dir = "user://lookpure_saves/"
	main.worlds_dir = "user://lookpure_worlds/"
	root.add_child(main)
	main._attach(w.looked)
	w.looked.net_out = _told
	start = w.looked.tick
	_views()
	process_frame.connect(_frame)

## The Trade slot stays locked until a first contact: the same civilizations met in both worlds (those in reach of a
## caravan, else the first one).
func _meet() -> void:
	for sm in [w.looked, w.plain]:
		var tr = sm.players[0].trade
		var ids: Array = sm.civs.civ_ids()
		for cid in ids:
			if tr.in_reach(cid):
				tr.meet(sm, cid, "explored")
		if not tr.any_met() and not ids.is_empty():
			tr.meet(sm, ids[0], "explored")

func _told(c: Dictionary) -> void:
	ui_sent += 1
	_tell(c)

func _tell(c: Dictionary) -> void:
	log_cmds.append([w.looked.tick, c.duplicate(true)])
	w.looked.enqueue_net(c.duplicate(true))

## Every screen, as [name, open, is_open].
func _views() -> void:
	for i in main.menus.entries.size():
		var id := String(main.menus.entries[i].id)
		if id != "command" and id != "more":
			views.append([id, func(): main.menus.press(i), func(): return main.menus.is_open(i)])
	for pg in main.econ_screen.PAGES:
		var id := String(pg[0])
		views.append(["econ " + id, func(): main.open_econ(); main.econ_screen.show_page(id), func(): return main.econ_screen.is_open()])
	for i in main.army_screen.TABS.size():
		views.append(["army " + main.army_screen.TABS[i], func(): main.army_screen.open(main.sim); main.army_screen.show_tab(i),
			func(): return main.army_screen.is_open()])
	if main.cit_ui.gov != null:
		for t in main.cit_ui.gov.TABS:
			views.append(["gov " + t[0], func(): main.cit_ui.gov.open(); main.cit_ui.gov.show_tab(t[0]), func(): return main.cit_ui.gov.is_open()])
	if main.cit_ui.people != null:
		for sd in ["families", "notables"]:
			views.append(["people " + sd, func(): main.cit_ui.people.open(); main.cit_ui.people.show_side(sd), func(): return main.cit_ui.people.is_open()])
	views.append(["overview", func(): main.overview.open(main.sim), func(): return main.overview.is_open()])
	views.append(["diplomacy", func(): main.open_diplomacy(), func(): return main.civ_desk != null and main.civ_desk.is_open()])
	var kinds := {}
	for b in w.looked.players[0].colony.buildings:
		if not kinds.has(b.kind):
			kinds[b.kind] = true
			var id := int(b.id)
			views.append(["building " + String(b.kind), func(): main.select_building(id), func(): return main.selected_id == id])

func _close() -> void:
	main.menus.close_all()
	main.econ_screen.close()
	main.army_screen.close()
	main.overview.close()
	if main.cit_ui.gov != null:
		main.cit_ui.gov.close()
	if main.cit_ui.people != null:
		main.cit_ui.people.close()
	if main.civ_desk != null and main.civ_desk.is_open():
		main.civ_desk.close()
	main.deselect()

## Before main's own frame: the world without screens catches up and is compared, then the next screen, the script.
func _frame() -> void:
	if over:
		return
	var was: int = w.plain.tick
	while w.plain.tick < w.looked.tick:
		_hand_over()
		w.plain.step()
	if w.plain.tick != was:
		checks += 1
		if w.plain.state_hash() != w.looked.state_hash():
			w._diff(w.plain.to_dict(), w.looked.to_dict(), "")
			_end(false, "differ_at=%d %s" % [w.plain.tick, "; ".join(w.bad_what)])
			return
	if w.looked.tick - start >= int(o.ticks):
		_end(true, "")
		return
	var hold := int(o.hold)
	var v: Array = views[(frame_n / hold) % views.size()]
	if frame_n % hold == 0:
		_close()
		(v[1] as Callable).call()
	elif frame_n % hold == hold - 1:
		var d: Dictionary = opened if bool((v[2] as Callable).call()) else refused
		d[v[0]] = int(d.get(v[0], 0)) + 1
	frame_n += 1
	if w.looked.tick != scripted:
		scripted = w.looked.tick
		for c in landed:             # last tick's commands have landed by now
			w._after(c)
		landed = w.script_at(scripted)
		for c in landed:
			_tell(c)
	if frame_n % 1000 == 0:
		print("LOOKPURE CLIENT %d ticks, %d frames, %d s" % [w.looked.tick - start, frame_n, Time.get_ticks_msec() / 1000])

func _hand_over() -> void:
	while not log_cmds.is_empty() and int(log_cmds[0][0]) <= w.plain.tick:
		w.plain.enqueue_net(log_cmds.pop_front()[1])

func _end(ok: bool, why: String) -> void:
	over = true
	var never: Array = []
	for k in refused:
		if not opened.has(k):
			never.append(k)
	var all: bool = opened.size() + never.size() == views.size()   # every view had its turn
	print("LOOKPURE CLIENT open %s" % [opened])
	print("LOOKPURE CLIENT never open %s" % [never])
	print("LOOKPURE CLIENT GATE %s ticks=%d compared=%d views=%d opened=%d ui_commands=%d %s" % ["OK" if ok and all and opened.size() > 20 else "BAD",
		(w.looked.tick - start) if w.looked != null else 0, checks, views.size(), opened.size(), ui_sent, why])
	quit(0 if ok else 1)

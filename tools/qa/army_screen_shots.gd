extends SceneTree
## Lane army-ui-screen: screenshots of ui/army_screen.gd in the real game (main.tscn). main does not create the
## screen yet (the lead wires it), so this tool makes one, adds it under main and opens it on main.sim.
## World setup (QA only, like the tests): the no-barracks state first; then a finished barracks, 4 militia +
## 2 archers recruited through the real recruit command and the sim stepped; one raid launched from a camp placed
## north-east of the colony (raids.gd add_camp + _launch, deterministic); later a second player for Relations.
## Every tab is shot at 1280x720 and 1920x1080. Judge by the "ARMY SHOT" lines, "ARMY DONE" and no SCRIPT ERROR.
## Run: see tools/qa/cloud_army_screen_shots.sh.

const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080)]
const Defs = preload("res://sim/defs.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")
const B = preload("res://sim/army/barracks.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")

var main
var scr
var out := "shots"
var _q: Array = []
var _t := 0.0
var _shots := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([3.0, func(): _boot()])
	_size(SIZES[0])
	_q.append([0.3, func(): scr.open(main.sim); scr.show_tab(ArmyScreen.T_RECRUIT)])
	_q.append([0.5, func(): _shot("empty_recruit_720")])
	_q.append([0.1, func(): _world()])
	for sz in SIZES:
		_size(sz)
		var tag := str(sz.y)
		_q.append([0.2, func(): scr.open(main.sim)])
		for i in ArmyScreen.TABS.size():
			var k: int = i
			_q.append([0.1, func(): scr.show_tab(k)])
			_q.append([0.5, func(): _shot("%s_%s" % [String(ArmyScreen.TABS[k]).to_lower(), tag])])
		_q.append([0.1, func(): _confirm_and_select()])
		_q.append([0.5, func(): _shot("squads_confirm_%s" % tag); scr._confirm = -1])
	_q.append([0.1, func(): _second_player()])
	for sz in SIZES:
		_size(sz)
		var tag := str(sz.y)
		_q.append([0.2, func(): scr.open(main.sim); scr.show_tab(ArmyScreen.T_RELATIONS)])
		_q.append([0.5, func(): _shot("relations_2p_%s" % tag)])
	_q.append([0.3, func(): print("ARMY SHOTS total %d" % _shots); print("ARMY DONE")])

func _size(sz: Vector2i) -> void:
	_q.append([0.2, func(): root.get_window().size = sz; Input.warp_mouse(Vector2(sz) - Vector2(4, 4))])
	_q.append([1.0, func(): print("ARMY window %s (asked %s) ui_scale %s" % [root.get_window().size, sz, load("res://ui/game_theme.gd").ui_scale])])

func _process(d: float) -> bool:
	_t += d
	if _q.is_empty():
		return true
	if _t >= float(_q[0][0]):
		var step: Callable = _q.pop_front()[1]
		_t = 0.0
		step.call()
	return _q.is_empty()

func _boot() -> void:
	if main.get("landing_laws") != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var sh = main.get("hud_survival")
	if sh != null and sh.has_method("close_help"):
		sh.close_help()
	scr = ArmyScreen.new()
	scr.me = int(main.me)
	main.add_child(scr)
	scr.command.connect(func(c): print("ARMY CMD %s" % [c]))
	scr.place.connect(func(k): print("ARMY PLACE %s" % k))
	scr.select_squads.connect(func(ids): print("ARMY SELECT %s" % [ids]))
	print("ARMY boot window %s me %d" % [root.get_window().size, int(main.me)])

func _spot(c, kind: String) -> Vector2i:
	var sz: Vector2i = Defs.bdef(kind).size
	for off: Vector2i in Colony._rings(20):
		var x: int = c.home.x + off.x
		var y: int = c.home.y + off.y
		if c.placement_error(kind, x, y) != "":
			continue
		var ok := true
		for oy in range(-1, sz.y + 1):
			for ox in range(-1, sz.x + 1):
				if not c.world.passable(x + ox, y + oy):
					ok = false
		if ok:
			return Vector2i(posmod(x, Defs.WORLD_W), y)
	return Vector2i(-1, -1)

func _world() -> void:
	var s = main.sim
	var c = s.players[int(main.me)].colony
	for i in Defs.RES_COUNT:
		c.stock[i] = maxi(int(c.stock[i]), 500)
	c.add_colonists(12)   # QA world: 5 starters leave room for only 1 recruit above the work floor
	var p := _spot(c, B.KIND)
	var bid := 0
	if p.x >= 0:
		bid = c.place(B.KIND, p.x, p.y)
		if bid > 0:
			c.complete(c.building(bid))
	print("ARMY barracks %d at %s labour %d" % [bid, p, load("res://sim/colony_army.gd").labour(c)])
	if bid > 0:
		for cmd in [Commands.recruit(s.tick, bid, "militia", 4), Commands.recruit(s.tick, bid, "archer", 2)]:
			s.enqueue(cmd)
		s.apply_due()
		for i in 40:
			s.step()
	var rd = s.raids
	if rd != null:
		var camp: int = rd.add_camp(posmod(c.home.x + 70, Defs.WORLD_W), c.home.y - 50, int(main.me), s.tick)
		if camp >= 0:
			rd._launch(camp, int(main.me), 9, s.tick, 0, 0, 0, 0, 0, 0)
		print("ARMY raid camp %d raids %d" % [camp, rd.raid_count()])
	var n := 0
	if c.mil != null:
		n = c.mil.count()
	print("ARMY soldiers %d squads %d" % [n, scr._my_squads().size()])

func _confirm_and_select() -> void:
	scr.show_tab(ArmyScreen.T_SQUADS)
	var sqs: Array = scr._my_squads()
	if not sqs.is_empty():
		scr.set_selected([sqs[0]])
		scr._on_confirm(int(sqs[-1]))

func _second_player() -> void:
	var s = main.sim
	var p = s.add_player("Sam", "Free Folk", 1)
	print("ARMY second player %s" % ("ok" if p != null else "FAIL"))

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	img.save_png("%s/army_%s.png" % [out, name])
	_shots += 1
	var pr: Rect2 = scr.panel.get_global_rect()
	var vp := Vector2(root.get_window().size)
	var inside := pr.position.x >= 0 and pr.position.y >= 0 and pr.end.x <= vp.x and pr.end.y <= vp.y
	print("ARMY SHOT %s %dx%d panel %s %s builds %d" % [name, img.get_width(), img.get_height(), pr,
		"inside" if inside else "OFFSCREEN", scr.builds])

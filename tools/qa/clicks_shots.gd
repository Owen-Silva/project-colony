extends SceneTree
## Lane v030-clicks: pictures of the new buttons in the real game (main.tscn), at 1280x720, 1920x1080 and 2560x1440.
## There is no text size setting: the HUD scale follows the window (2, 3, 4), so 2560x1440 is the biggest text.
## Every card is opened by a real mouse event at the piece's place on the screen (tests/clicks_rig.gd).
## Per size:
##   storage      a storage building's screen: the Building button in its header
##   wall         the card of a stone wall: what comes back, Take down
##   wall_ask     the same after one press: Press again to take down
##   gate         the card of a gate: Lock
##   tower        the card of a tower: soldiers in and out
##   tower_squad  the same with squad 1 selected (does the card touch the squads panel, bottom left?)
##   ring         Build mode: the ring while a shelter is held to take it down (let go before it ends)
##   bridge       as the hero: a bridge's panel, and the ring round the whole bridge about half full
##   recruit      the Army screen's Recruit tab: the training line
##   starter      the world-start controls card
##   controls     the full controls list
## Judge by "CLK SHOT lines: 33", "CLK DONE", no "CLK BAD", no SCRIPT ERROR, and by eye.
## Run: see tools/qa/cloud_clicks_shots.sh.

const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1440)]
const Defs = preload("res://sim/defs.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")
const Bridges = preload("res://sim/bridges.gd")
const Barracks =preload("res://sim/army/barracks.gd")
const CommandsArmy = preload("res://sim/army/commands_army.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const Rig = preload("res://tests/clicks_rig.gd")
const AD = preload("res://sim/army/army_defs.gd")

## What clicks_rig's helpers want of a test: a failed check prints a line.
class Checks extends RefCounted:
	func check(ok: bool, msg: String) -> void:
		if not ok:
			print("CLK BAD %s" % msg)

var main
var out := "shots"
var sizes: Array = SIZES       # --sizes=1280x720,393x852 (lane own-levers)
var only := ""                 # --only=tower: just the two tower cards
var _t := Checks.new()
var _q: Array = []
var _wait := 0.0
var _shots := 0
var _sq := -1
var _storage := 0
var _shelter := 0
var _bridge := 0
var _deck := Vector2i(-1, -1)   # the deck tile that is pressed
var _at := {}          # "stone_wall" / "gate" / "tower" -> its tile

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--only="):
			only = a.substr(7)
		elif a.begins_with("--sizes="):
			sizes = Array(a.substr(8).split(",")).map(func(x): return Vector2i(int(x.get_slice("x", 0)), int(x.get_slice("x", 1))))
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([3.0, func(): _boot()])
	_q.append([0.5, func(): _world()])
	_q.append([1.0, func(): _pick()])
	for sz: Vector2i in sizes:
		_size(sz)
		if only == "tower":
			_tower(str(sz.x))
			continue
		var tag := str(sz.y)
		_q.append([0.2, func(): _open_storage()])
		_q.append([0.6, func(): _shot("storage_%s" % tag); _clean()])
		_q.append([0.3, func(): _open_piece("stone_wall")])
		_q.append([0.6, func(): _shot("wall_%s" % tag); _ask()])
		_q.append([0.4, func(): _shot("wall_ask_%s" % tag); _clean()])
		_q.append([0.3, func(): _open_piece("gate")])
		_q.append([0.6, func(): _shot("gate_%s" % tag); _clean()])
		_tower(tag)
		_q.append([0.3, func(): Rig.key(main, KEY_1)])
		_q.append([1.2, func(): _hold()])
		_q.append([0.7, func(): _shot("ring_%s" % tag); _let_go()])
		_q.append([0.3, func(): main.build_mode.leave(true)])
		_q.append([1.0, func(): _hold_bridge()])
		_q.append([0.7, func(): _shot("bridge_%s" % tag); _let_go_bridge()])
		_q.append([0.6, func(): Rig.key(main, KEY_8); main.army_screen.show_tab(ArmyScreen.T_RECRUIT)])
		_q.append([0.6, func(): _shot("recruit_%s" % tag); main.army_screen.close()])
		_q.append([0.3, func(): main.hud_survival.show_help()])
		_q.append([0.6, func(): _shot("starter_%s" % tag); main.hud_survival.show_help(0.0)])
		_q.append([0.6, func(): _shot("controls_%s" % tag); main.hud_survival.close_help()])
	_q.append([0.3, func(): print("CLK shots total %d" % _shots); print("CLK DONE")])

func _tower(tag: String) -> void:
	_q.append([0.3, func(): _uncover("tower")])
	_q.append([1.0, func(): _open_piece("tower")])
	_q.append([0.6, func(): _shot("tower_%s" % tag); _clean()])
	_q.append([0.3, func(): main.squad_chips.set_selection([_sq])])
	_q.append([0.3, func(): _open_piece("tower")])
	_q.append([0.6, func(): _shot("tower_squad_%s" % tag); _clean()])

func _size(sz: Vector2i) -> void:
	_q.append([0.2, func(): root.get_window().size = sz; Input.warp_mouse(Vector2(sz) - Vector2(4, 4))])
	_q.append([1.0, func(): print("CLK window %s (asked %s) ui_scale %s" % [root.get_window().size, sz, load("res://ui/game_theme.gd").ui_scale])])

func _process(d: float) -> bool:
	_wait += d
	if _q.is_empty():
		return true
	if _wait >= float(_q[0][0]):
		var step: Callable = _q.pop_front()[1]
		_wait = 0.0
		step.call()
	return _q.is_empty()

func _boot() -> void:
	if main.get("landing_laws") != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.hud_survival.close_help()
	print("CLK boot window %s me %d" % [root.get_window().size, int(main.me)])

## Everything researched, goods, one of each piece near the hero, a barracks with 6 militia.
func _world() -> void:
	Rig.unlock(main)
	var s = main.sim
	var c = main.my_colony()
	c.add_colonists(14)
	for i in Defs.RES_COUNT:
		c.stock[i] = 5000
	_river(c)   # first: it has to lie close to the hero and clear of the bars at the bottom of a small window
	_storage = Rig.built(_t, main, "storage")
	_shelter = Rig.built(_t, main, "shelter")
	var b := _spot(c, Barracks.KIND)
	var bid: int = c.place(Barracks.KIND, b.x, b.y) if b.x >= 0 else 0
	_t.check(bid > 0, "no room for a barracks")
	if bid > 0:
		c.complete(c.building(bid))
		s.enqueue(Commands.recruit(s.tick, bid, "militia", 6))
		s.apply_due()
		Rig.steps(main, 40)
		# Off to the north-west: they gather around the hero, and a small window has no free tile clear of them there.
		var h: Vector2i = main.my_hero_tile()
		s.enqueue(Commands.army_order(s.tick, main.army_screen._my_squads(), "move", Defs.wrap_x(h.x - 3), h.y - 7))
		s.apply_due()
		Rig.steps(main, 600)
	# The pieces after the soldiers and clear of them: a click on a soldier picks his squad, before a wall or a gate.
	# The tower comes first and within their reach, so its card can take them in.
	for kind in ["tower", "stone_wall", "gate"]:
		var near: int = CommandsArmy.GARRISON_REACH if kind == "tower" else Defs.WORLD_W
		var ok := func(x: int, y: int): return s._wall_tile_why(c, x, y) == "" and _apart(Vector2i(x, y)) and not _men_near(x, y, 1) and _men_near(x, y, near)
		var p := Rig.spot_near(main, ok, 2)
		_t.check(p.x >= 0, "no room for a %s" % kind)
		if p.x < 0:
			continue
		s.enqueue(Commands.wall(s.tick, p.x, p.y, p.x, p.y, kind))
		s.apply_due()
		_t.check(c.walls.kind_at(p.x, p.y) >= 0, "the %s was not built at %s" % [kind, p])
		_at[kind] = p
	for i in Defs.RES_COUNT:
		c.stock[i] = 10   # more of each would hang the STORAGE FULL banner over the pictures (and over the storage)
	print("CLK world storage %d shelter %d pieces %s barracks %d" % [_storage, _shelter, _at, bid])

## A soldier of mine within `d` tiles of (x, y).
func _men_near(x: int, y: int, d: int) -> bool:
	var a = main.sim.army
	for u in a.n:
		if a.faction[u] == AD.player_faction(main.me) and a.state[u] != AD.St.FREE and Defs.tile_dist(Vector2i(a.x[u] / Defs.SUB, a.y[u] / Defs.SUB), Vector2i(x, y)) <= d:
			return true
	return false

## Two tiles clear of the pieces already placed, so each stands alone.
func _apart(p: Vector2i) -> bool:
	for q: Vector2i in _at.values():
		if maxi(absi(p.x - q.x), absi(p.y - q.y)) < 3:
			return false
	return true

## Room for the barracks, 9 tiles or more from home: his soldiers wait beside it, away from the pieces.
func _spot(c, kind: String) -> Vector2i:
	for off: Vector2i in Colony._rings(20):
		if maxi(absi(off.x), absi(off.y)) < 9:
			continue
		var p := Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
		if c.placement_error(kind, p.x, p.y) == "":
			return p
	return Vector2i(-1, -1)

func _pick() -> void:
	main.squad_chips.refresh()
	var ids: Array = main.army_screen._my_squads()
	_sq = int(ids[0]) if not ids.is_empty() else -1
	_t.check(_sq >= 0, "no squad was recruited")

func _tile_of(id: int) -> Vector2i:
	var b = main.my_colony().building(id)
	return Vector2i(b.x, b.y) if b != null else Vector2i(-1, -1)

func _open_storage() -> void:
	Rig.click_tile(main, _tile_of(_storage), MOUSE_BUTTON_RIGHT)
	main.mouse_override = null
	_t.check(main.storage_screen.is_open(), "a right click did not open the storage")

## The control that would take a click on the piece (null: the ground gets it).
func _cover(kind: String) -> Control:
	var sp: Vector2 = main.tile_to_screen(_at[kind])
	for c: Control in root.find_children("*", "Control", true, false):
		if c.mouse_filter == Control.MOUSE_FILTER_STOP and c.is_visible_in_tree() and c.get_global_rect().has_point(sp):
			return c
	return null

## Lane own-levers: at 393x852 the goal cards lie over the tower. Put them away with their x, as a player does.
func _uncover(kind: String) -> void:
	if not _at.has(kind):
		return
	var c := _cover(kind)
	print("CLK over the %s at %s: %s" % [kind, main.tile_to_screen(_at[kind]), c.get_path() if c != null else "nothing"])
	var g = main.get_node_or_null("GoalCards")
	if c == null or g == null or not g.is_ancestor_of(c):
		return
	for b: Button in g.col.find_children("*", "Button", true, false):
		if b.text == "x" and b.tooltip_text.begins_with("Hide goals"):
			Rig.click_at(root, b.get_global_rect().get_center())
			print("CLK the goal cards put away with their x")
			return

func _open_piece(kind: String) -> void:
	if not _at.has(kind):
		return
	var over := _cover(kind)
	_t.check(over == null, "%s lies over the %s" % [over.get_path() if over != null else "", kind])
	Rig.click_tile(main, _at[kind])
	main.mouse_override = null
	var ins = main.army_overlay.inspector
	_t.check(ins.is_open() and ins.tile == _at[kind], "a click did not open the card of the %s (a soldier beside it: %s)" % [kind, _men_near(_at[kind].x, _at[kind].y, 2)])
	print("CLK card %s '%s'" % [kind, ins.lines.text.replace("\n", " | ")])

## One press on Take down: the card asks (nothing is taken down).
func _ask() -> void:
	var b: Button = main.army_overlay.inspector.down_button
	if b.is_visible_in_tree():
		Rig.click_at(root, b.get_global_rect().get_center())

func _hold() -> void:
	_t.check(main.build_mode.is_active(), "key 1 did not open Build mode")
	Rig.button(main, main.tile_to_screen(_tile_of(_shelter)), true)

func _let_go() -> void:
	print("CLK ring %.2f of %.2f s" % [main.decon_t, main.DECON_HOLD_S])
	_t.check(main.decon_t > 0.0, "no ring in the picture")
	Rig.button(main, main.tile_to_screen(_tile_of(_shelter)), false)
	main.mouse_override = null
	main.deselect()

## Three tiles of water carved beside the hero and a finished wooden bridge over them, within his reach.
func _river(c) -> void:
	var w = main.sim.world
	var h: Vector2i = main.my_hero_tile()
	var free := func(x: int, y: int) -> bool:
		if y == h.y or y > h.y + 2 or Defs.tile_dist(h, Vector2i(Defs.wrap_x(x + 2), y)) > 3:
			return false
		for i in 5:
			var q := Vector2i(Defs.wrap_x(x + i), y)
			if main.building_at(q) != 0 or q in _at.values() or _men_near(q.x, q.y, 1):
				return false
		return true
	var p := Rig.spot_near(main, free, 1)
	_t.check(p.x >= 0, "no room for a bridge")
	if p.x < 0:
		return
	for i in 5:
		var x := Defs.wrap_x(p.x + i)
		w.tile(x, p.y)
		w.set_tile(x, p.y, Defs.Terrain.WATER if i > 0 and i < 4 else Defs.Terrain.GRASS)
	_bridge = Bridges.place(c, "bridge_wood", p.x, p.y, Defs.wrap_x(p.x + 4), p.y)
	_t.check(_bridge > 0, "the bridge was not placed")
	if _bridge > 0:
		c.debug_complete(_bridge)
	_deck = Vector2i(Defs.wrap_x(p.x + 1), p.y)   # the west end of the water: the bridge's own panel covers the middle at 720

func _hold_bridge() -> void:
	if _bridge > 0:
		main.select_building(_bridge)
		Rig.button(main, main.tile_to_screen(_deck), true)

func _let_go_bridge() -> void:
	print("CLK bridge ring %.2f of %.2f s" % [main.decon_t, main.DECON_HOLD_S])
	_t.check(main.decon_t > 0.0, "no ring on the bridge (somebody on it: %s, Build mode: %s, hero at %s, deck %s)" % [
		main.bridge_busy(main.my_colony().building(_bridge)) if _bridge > 0 else false, main.build_mode.is_active(), main.my_hero_tile(), _deck])
	_t.check(main.hud_colony.panel.visible, "the bridge's panel is not open")
	if _bridge > 0:
		Rig.button(main, main.tile_to_screen(_deck), false)
	main.mouse_override = null
	main.deselect()

func _clean() -> void:
	main.storage_screen.close()
	for i in 2:                       # one Esc closes one thing
		main.army_overlay.escape()
	main.squad_chips.clear()
	main.deselect()

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	img.save_png("%s/clicks_%s.png" % [out, name])
	_shots += 1
	print("CLK SHOT %s %dx%d" % [name, img.get_width(), img.get_height()])

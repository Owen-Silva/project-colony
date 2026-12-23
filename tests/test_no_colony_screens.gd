extends RefCounted
## Lane space2: the real game (main.tscn: every view, HUD part and screen) as a player who has no colony in this world,
## and as the players beside them. `walk` runs the _process of every node by hand, so a test needs no frames of its
## own; the runner fails a test on any script error inside it. World A: 0 and 1 have colonies, 2 is a visitor.
## World B: player 0 never landed, 1 has a colony. tools/qa/no_colony_qa.gd presses the real keys on the same worlds.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Contract = preload("res://ui/contract.gd")
const NoColony = preload("res://ui/no_colony.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const LettersUi = preload("res://ui/letters/letters_ui.gd")
const LT = preload("res://tests/test_letters_ui.gd")

const SEED := 424242
const DT := 1.0 / 60.0

# --- Worlds (the driver uses them too) ------------------------------------------------------------------------------

## 0 and 1 have colonies, 2 is a visitor standing beside colony 0. null on failure.
static func world_a():
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(SEED)
	Sim.citizens_new_worlds = false
	s.step()
	if s.add_player("Sam", "Free Folk", 1) == null:
		return null
	var h: Vector2i = s.colony.home
	if s.add_visitor("Vic", "Star Folk", 2, _spot(s, h)) == null:
		return null
	for i in 5:
		s.step()
	return s

## Player 0 never landed (their colony is on another planet); 1 has a colony. null on failure.
static func world_b():
	var s = Sim.new()
	s.new_world(SEED)
	if s.add_player("Sam", "Free Folk", 1) == null:
		return null
	for i in 5:
		s.step()
	return s

## Dry free ground near `h`.
static func _spot(s, h: Vector2i) -> Vector2i:
	for r in range(5, 30):
		for x in [h.x + r, h.x - r]:
			var p := Vector2i(posmod(x, Defs.WORLD_W), h.y)
			if s.world.passable(p.x, p.y):
				return p
	return h

## The stand-in session, with the world where the real one keeps it (session.ls.sim): the players list asks it who has
## a colony.
class WorldSession extends LT.FakeSession:
	var ls = null

static func fake_session(s, me: int):
	var f = WorldSession.new()
	f.ls = {"sim": s}
	f.my_pid = me
	for p in s.players:
		f.list.append({"pid": int(p.pid), "name": String(p.name), "civ": String(p.civ), "color": int(p.color),
			"ping": -1, "online": true, "host": int(p.pid) == 0, "me": int(p.pid) == me})
	return f

# --- The game by hand -------------------------------------------------------------------------------------------------

static func _open_game(t):
	var m = load("res://main.tscn").instantiate()
	t.root.add_child(m)
	return m

static func enter(m, s, me: int) -> void:
	m.me_flag = str(me)
	m._attach(s)
	m.title.visible = false
	if m.landing_laws != null and m.landing_laws.is_open():
		m.landing_laws.close()
	m.playing = true
	m.mouse_override = Vector2(-4000, -4000)      # main._update_target reads my colony for a building under the mouse
	m.set_hand("")

static func _close_game(m) -> void:
	m.free()
	Contract.me_override = -1
	HostColony.adopt_old_saves = false
	Sim.citizens_new_worlds = false

static func _walk(n: Node) -> void:
	if n.is_processing() and n.has_method(&"_process"):
		n._process(DT)
	for ch in n.get_children():
		if is_instance_valid(ch) and not ch.is_queued_for_deletion():
			_walk(ch)

static func _frames(m, n: int) -> void:
	for i in n:
		_walk(m)

## Every screen of the game: [name, root Control, open, close, does a visitor get the one line there].
static func screens(m, s) -> Array:
	return [
		["overview", m.overview.root, m.overview.open.bind(s), m.overview.close, true],
		["people", m.cit_ui.people.root, m.cit_ui.people.open, m.cit_ui.people.close, true],
		["government", m.cit_ui.gov.root, m.cit_ui.gov.open, m.cit_ui.gov.close, true],
		["economy", m.econ_screen.root, m.econ_screen.open.bind(s), m.econ_screen.close, true],
		["trade", m.trade_screen.root, m.trade_screen.open.bind(s), m.trade_screen.close, true],
		["army", m.army_screen.root, m.army_screen.open.bind(s), m.army_screen.close, true],
		["pack", m.inventory.root, m.inventory.open.bind(s), m.inventory.close, true],
		["research", m.tech_screen.root, m.tech_screen.open.bind(s), m.tech_screen.close, false],
		["storage", m.storage_screen.root, m.storage_screen.open.bind(s, _store(s)), m.storage_screen.close, true],
	]

static func _store(s) -> int:
	for p in s.players:
		if p.colony != null:
			for b in p.colony.buildings:
				if int(Defs.bdef(b.kind).get("store", 0)) > 0:
					return int(b.id)
	return 0

static func line_up(root: Node) -> bool:
	for l in root.find_children(NoColony.LINE, "Label", true, false):
		if l.is_visible_in_tree():
			return true
	return false

static func _tabs(m, nm: String) -> Array:
	match nm:
		"government": return m.cit_ui.gov.tab_buttons.values()
		"economy": return m.econ_screen.tab_buttons.values()
		"army": return m.army_screen.tab_buttons
	return []

## Every screen and view of the game for player `me` in world `s`.
static func _tour(t, m, s, me: int) -> void:
	enter(m, s, me)
	var who := "player %d of %d" % [me, s.players.size()]
	var home: bool = s.players[me].colony != null
	t.check(m.me == me and Contract.me(s) == me, "%s: the game plays as %d, the screens as %d" % [who, m.me, Contract.me(s)])
	t.check(Contract.has_colony(s) == home, "%s: has_colony is wrong" % who)
	_frames(m, 120)
	for e in screens(m, s):
		(e[2] as Callable).call()
		if e[0] != "storage":                    # main shuts a store the hero is not standing at
			_frames(m, 20)
		var up: bool = (e[1] as Control).visible
		t.check(up, "%s: %s did not open" % [who, e[0]])
		t.check(line_up(e[1]) == (up and not home and bool(e[4])), "%s: %s: the no colony line is %s" % [who, e[0],
			"up" if line_up(e[1]) else "missing"])
		for b in _tabs(m, e[0]):
			if b.is_visible_in_tree() and not b.disabled:
				t.check(home, "%s: %s still shows the tab %s" % [who, e[0], b.text])
				b.pressed.emit()
				_frames(m, 3)
		(e[3] as Callable).call()
		_frames(m, 2)
	# the nine menu slots, twice each (open, close)
	for i in range(1, 10):
		m.press_menu(i)
		_frames(m, 15)
		m.press_menu(i)
		_frames(m, 3)
	m.menus.close_all()
	# the map with every layer the keys switch on
	m.open_map()
	_frames(m, 20)
	m.map_view.toggle_power_overlay()
	_frames(m, 20)
	m.map_view.toggle_power_overlay()
	m.close_map()
	m.toggle_owners()
	_frames(m, 10)
	m.toggle_owners()
	m.open_console("/")
	_frames(m, 5)
	m.console.close()
	m.open_diplomacy()
	_frames(m, 20)
	if m.civ_desk != null and m.civ_desk.is_open():
		m.civ_desk.escape()
	# night, a storm and a raid's worth of time pass
	_frames(m, 100)

static func _world(t, s, what: String) -> void:
	if s == null:
		t.check(false, "world %s could not be made" % what)
		return
	var m = _open_game(t)
	for me in s.players.size():
		_tour(t, m, s, me)
	_close_game(m)

# --- Tests ------------------------------------------------------------------------------------------------------------

func scene_test_two_colonies_and_a_visitor(t) -> void:
	_world(t, world_a(), "A")

func scene_test_player_0_is_the_visitor(t) -> void:
	_world(t, world_b(), "B")

## Letters, the players list and the desk, as each of the three.
func scene_test_letters_and_players_list(t) -> void:
	var s = world_a()
	if s == null:
		t.check(false, "world A could not be made")
		return
	var m = _open_game(t)
	for me in 3:
		enter(m, s, me)
		var f = fake_session(s, me)
		var l = LettersUi.new()
		m.add_child(l)
		l.attach(m, f)
		_frames(m, 5)
		l.toggle_mailbox()
		_frames(m, 5)
		l.mailbox.show_tab("sent")
		_frames(m, 5)
		l.open_deals(-1)
		_frames(m, 5)
		l.escape()
		l.open_write((me + 1) % 3)
		_frames(m, 5)
		t.check(l.is_open(), "player %d: the letter window did not open" % me)
		l.escape()
		l.detach()
		l.free()
		var pp = load("res://ui/players_panel.gd").new()
		m.add_child(pp)
		pp.open(f)
		_frames(m, 5)
		t.check(pp.is_open(), "player %d: the players list did not open" % me)
		for p in s.players:                     # a courier walks from colony to colony: no Letter button without both
			var other: int = p.pid
			if other != me:
				t.check(pp.buttons.has("letter_%d" % other) == (s.players[me].colony != null and p.colony != null),
					"player %d: the Letter button for player %d is wrong" % [me, other])
				t.check(pp.buttons.has("deals_%d" % other), "player %d: no Deals button for player %d" % [me, other])
		pp.close()
		pp.free()
	_close_game(m)

## The line comes and goes with the colony: a screen left open while the same game changes from a visitor to a player
## with a colony shows its own rows again.
func scene_test_line_goes_when_a_colony_is_there(t) -> void:
	var s = world_a()
	if s == null:
		t.check(false, "world A could not be made")
		return
	var m = _open_game(t)
	for me in [2, 0, 2, 1]:
		enter(m, s, me)
		for e in screens(m, s):
			(e[2] as Callable).call()
			if e[0] != "storage":
				_frames(m, 12)
			t.check(line_up(e[1]) == (me == 2 and bool(e[4])), "as %d: %s: line %s" % [me, e[0], line_up(e[1])])
			(e[3] as Callable).call()
	_close_game(m)

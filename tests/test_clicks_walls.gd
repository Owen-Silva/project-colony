extends RefCounted
## Lane v030-clicks items 3, 4, 5: the card of a wall, gate, tower or trap takes it down, locks a gate, and sends soldiers
## into a tower and out again. Every step is a real mouse click: on the piece in the world, then on the card's button.
## Red before: ui/wall_inspector.gd had no down_button, lock_button, in_button or out_button, its info() was empty on a
## trap (no card), and ui/map_overlays.gd dropped the picked squad on a tower click.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const Defences = preload("res://sim/army/defences.gd")
const CommandsArmy = preload("res://sim/army/commands_army.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Session = preload("res://net/session.gd")
const WallInspector = preload("res://ui/wall_inspector.gd")
const ScreenTest = preload("res://tests/test_army_screen.gd")
const Rig = preload("res://tests/clicks_rig.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")

const VP := Vector2i(1280, 720)

func _main(t, tag: String, s = null):
	if s == null:
		s = Sim.new()
		s.new_game(6161)
		s.step()
	for i in Defs.RES_COUNT:
		s.colony.stock[i] = 1000
	return Rig.main_at(t, tag, VP, s)

static func _apply(s, cmds: Array) -> void:
	for c in cmds:
		c["tick"] = s.tick
		s.enqueue(c)
	s.apply_due()

## Open ground near the hero, with open ground left and right of it.
static func _ground(m) -> Vector2i:
	var s = m.sim
	return Rig.spot_near(m, func(x: int, y: int): return s._wall_tile_why(s.colony, x, y) == "" \
		and s.world.passable(posmod(x + 1, Defs.WORLD_W), y) and s.world.passable(posmod(x - 1, Defs.WORLD_W), y), 3)

func _piece(t, m, kind: String) -> Vector2i:
	var p := _ground(m)
	if p.x >= 0:
		_apply(m.sim, [Commands.wall(0, p.x, p.y, p.x, p.y, kind)])
	t.check(p.x >= 0 and m.sim.colony.walls.kind_at(p.x, p.y) == Walls.kind_id(kind), "a %s stands near the hero (%s)" % [kind, p])
	return p

static func _soldiers(s, pid: int, at: Vector2i, n: int) -> Array:
	var out: Array = []
	for i in n:
		out.append(s.army.spawn("militia", AD.player_faction(pid), posmod(at.x + 1, Defs.WORLD_W) * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2))
	return out

static func _see(ins) -> void:
	ins._next = 0.0
	ins._process(0.016)

## Click the piece and check its card came up.
func _open(t, m, p: Vector2i, what: String):
	Rig.settle(m)
	Rig.click_tile(m, p)
	var ins = m.army_overlay.inspector
	t.check(ins.is_open() and ins.tile == p, "%s: a click on it opens its card" % what)
	return ins

func _down_twice(t, m, ins, type: String, what: String) -> void:
	if not Rig.press(t, m, ins.down_button, what + ": Take down"):
		return
	t.check(Rig.queued(m, type).is_empty() and ins.down_button.text == "Press again to take down", "%s: one press only asks (%s)" % [what, ins.down_button.text])
	if Rig.press(t, m, ins.down_button, what + ": Press again"):
		t.check(Rig.queued(m, type).size() == 1, "%s: the second press sends one %s" % [what, type])
		Rig.steps(m, 2)

func scene_test_clicks_take_down_a_wall(t) -> void:
	var m = _main(t, "walldown")
	var c = m.sim.colony
	var p := _piece(t, m, "stone_wall")
	if p.x >= 0:
		var ins = _open(t, m, p, "a stone wall")
		var back: Array = c.walls.refund_of(p.x, p.y)
		t.check(ins.lines.text.contains("If taken down:"), "the card says what comes back (%s)" % ins.lines.text)
		t.check(not ins.lock_button.visible and not ins.men_row.visible, "no gate or tower buttons on a wall")
		var before: Array = Array(c.stock).duplicate()
		_down_twice(t, m, ins, "wall_remove", "a stone wall")
		t.check(c.walls.kind_at(p.x, p.y) < 0 and m.sim.world.passable(p.x, p.y), "the wall is gone and the ground is open")
		var some := false
		for i in back.size():
			if int(back[i]) > 0:
				some = true
				t.check(int(c.stock[i]) > int(before[i]), "%s came back (%d, was %d)" % [Defs.RES_NAMES[i], int(c.stock[i]), int(before[i])])
		t.check(some, "a stone wall gives something back")
		_see(ins)
		t.check(not ins.is_open(), "its card closed")
	Rig.done(m)

## The question runs out after 3 seconds: the next press asks again.
func scene_test_clicks_take_down_asks_again(t) -> void:
	var m = _main(t, "wallask")
	var p := _piece(t, m, "palisade")
	if p.x >= 0:
		var ins = _open(t, m, p, "a palisade")
		if Rig.press(t, m, ins.down_button, "Take down"):
			t.check(ins._sure_until > Time.get_ticks_msec() and ins._sure_until <= Time.get_ticks_msec() + 3000, "it asks for at most 3 seconds")
			ins._sure_until = Time.get_ticks_msec() - 1   # the 3 seconds are over
			_see(ins)
			t.check(ins.down_button.text == "Take down", "the button is itself again (%s)" % ins.down_button.text)
			Rig.press(t, m, ins.down_button, "Take down, later")
			t.check(Rig.queued(m, "wall_remove").is_empty(), "a late press only asks again")
	Rig.done(m)

func scene_test_clicks_take_down_traps(t) -> void:
	var m = _main(t, "traps")
	for kind in [Defences.TRAP_SPIKE, Defences.TRAP_MINE]:
		var what := "a landmine" if kind == Defences.TRAP_MINE else "a spike trap"
		var p := _ground(m)
		if p.x < 0:
			t.check(false, "room for %s" % what)
			continue
		m.sim.defences.add_trap(p.x, p.y, 0, m.sim.tick, kind)
		t.check(m.sim.defences.has_trap(p.x, p.y), "%s lies there" % what)
		var ins = _open(t, m, p, what)
		t.check(ins.title.text == ("Landmine" if kind == Defences.TRAP_MINE else "Spike trap"), "the card names it (%s)" % ins.title.text)
		_down_twice(t, m, ins, "trap_remove", what)
		t.check(not m.sim.defences.has_trap(p.x, p.y), "%s is gone" % what)
	Rig.done(m)

func scene_test_clicks_lock_a_gate(t) -> void:
	var m = _main(t, "gate")
	var p := _piece(t, m, "gate")
	if p.x >= 0:
		var w = m.sim.colony.walls
		var ins = _open(t, m, p, "a gate")
		t.check(ins.lock_button.text == "Lock" and ins.lines.text.contains("Your people walk through it."), "an open gate says so (%s)" % ins.lines.text)
		if Rig.press(t, m, ins.lock_button, "Lock"):
			Rig.steps(m, 2)
			t.check(w.is_locked(p.x, p.y) and not m.sim.world.passable(p.x, p.y), "the gate is locked: nobody walks through")
			_see(ins)
			t.check(ins.lock_button.text == "Unlock" and ins.lines.text.contains("Locked: nobody gets through"), "the card says it is locked (%s)" % ins.lines.text)
		if Rig.press(t, m, ins.lock_button, "Unlock"):
			Rig.steps(m, 2)
			t.check(not w.is_locked(p.x, p.y) and m.sim.world.passable(p.x, p.y), "open again")
	Rig.done(m)

func scene_test_clicks_soldiers_into_a_tower(t) -> void:
	var m = _main(t, "tower")
	var d = m.sim.defences
	var p := _piece(t, m, "tower")
	if p.x >= 0:
		var ins = _open(t, m, p, "a tower")
		t.check(ins.in_button.disabled and ins.men_why.visible and ins.men_why.text == "You have no free soldiers.", "no soldiers: it says so (%s)" % ins.men_why.text)
		t.check(ins.out_button.disabled, "nobody is in it: Bring them out is grey")
		var far := _soldiers(m.sim, 0, Vector2i(p.x + 11, p.y), 1)
		_see(ins)
		t.check(ins.in_button.disabled and ins.men_why.text.begins_with("Your soldiers are too far away."), "too far: it says so (%s)" % ins.men_why.text)
		var near := _soldiers(m.sim, 0, p, 3)
		_see(ins)
		t.check(not ins.in_button.disabled and not ins.men_why.visible, "soldiers beside it: the button is live (%s)" % ins.men_why.text)
		if Rig.press(t, m, ins.in_button, "Put soldiers in"):
			Rig.steps(m, 2)
			t.check(int(d.garrison_count(p.x, p.y)) == 2, "two climbed in, it holds two (%d)" % int(d.garrison_count(p.x, p.y)))
			t.check(int(d.garrison_tower(far[0])) < 0, "the far one stayed where he is")
			_see(ins)
			t.check(ins.in_button.disabled and ins.men_why.text == "No free place left.", "full: it says so (%s)" % ins.men_why.text)
		if Rig.press(t, m, ins.out_button, "Bring them out"):
			Rig.steps(m, 2)
			t.check(int(d.garrison_count(p.x, p.y)) == 0, "the tower is empty")
			for u in near:
				t.check(m.sim.army.is_live(u) and int(d.garrison_tower(u)) < 0 and int(m.sim.army.state[u]) != AD.St.GARRISON, "soldier %d is out and well" % u)
	Rig.done(m)

## A picked squad stays picked on a click on my tower, and it is the one that goes in.
func scene_test_clicks_the_picked_squad_goes_in(t) -> void:
	var r: Array = ScreenTest._with_squad(6161)
	if int(r[1]) <= 0 or r[2].is_empty():
		t.check(false, "a squad")
		return
	var m = _main(t, "towersquad", r[0])
	var a = m.sim.army
	var sq: int = r[2][0]
	var p := _piece(t, m, "tower")
	if p.x >= 0:
		_soldiers(m.sim, 0, p, 1)   # a loose man, as near as they are: not picked, so he stays out
		for u in a.squads.members[sq]:
			CommandsArmy.put(a, u, posmod(p.x - 1, Defs.WORLD_W), p.y)
		m.squad_chips.select_only(sq)
		var ins = _open(t, m, p, "a tower with a squad picked")
		t.check(m.squad_chips.selected == PackedInt32Array([sq]), "the squad is still picked (%s)" % [m.squad_chips.selected])
		if Rig.press(t, m, ins.in_button, "Put soldiers in"):
			Rig.steps(m, 2)
			var inside: Array = Array(m.sim.defences.garrison_units(p.x, p.y))
			t.check(inside.size() == 2, "two climbed in (%s)" % [inside])
			for u in inside:
				t.check(int(a.squad[u]) == sq, "soldier %d is of the picked squad" % u)
	Rig.done(m)

## Lane own-levers: at 1280x720 the squad strip lay over "If taken down: ... back", and on narrow windows the menu bar did.
## Red without ui/wall_inspector.gd's lift in _layout.
func scene_test_clicks_card_clear_of_the_squad_strip(t) -> void:
	var r: Array = ScreenTest._with_squad(6161)
	if int(r[1]) <= 0 or r[2].is_empty():
		t.check(false, "a squad")
		return
	var was := GameTheme.ui_scale
	var m = _main(t, "cardclear", r[0])
	var p := _piece(t, m, "tower")
	if p.x >= 0:
		m.squad_chips.select_only(int(r[2][0]))
		var ins = _open(t, m, p, "a tower with a squad picked")
		for vp: Vector2i in [VP, Vector2i(1024, 768), Vector2i(393, 852), Vector2i(1920, 1080)]:
			m.get_parent().size = vp
			Rig.settle(m)
			m.squad_chips.refresh()
			Rig._sort(m)
			_see(ins)
			Rig._sort(m)
			var card: Rect2 = ins.card.get_global_rect()
			t.check(ins.is_open() and Rect2(Vector2.ZERO, Vector2(vp)).encloses(card), "%s: the whole card is on the screen (%s)" % [vp, card])
			var strip: Array[Rect2] = m.squad_chips.strip_rects()
			t.check(not strip.is_empty(), "%s: the squad strip shows" % vp)
			var over: Array = strip.filter(func(x: Rect2): return x.intersects(card))
			t.check(over.is_empty(), "%s: no squad button lies over the card (%s, %s)" % [vp, card, over])
			t.check(not m.hud_colony.menu_bar.bar_rect().intersects(card), "%s: nor the menu bar (%s, %s)" % [vp, card, m.hud_colony.menu_bar.bar_rect()])
	Rig.done(m)
	GameTheme.ui_scale = was

## Lane own-levers: on a phone (393x852) the goal cards lie over the ground up and left of the hero. A tower there: the x
## puts the cards away, and then a tap opens the tower's card, whole on the screen.
func scene_test_clicks_tower_on_a_phone(t) -> void:
	var was := GameTheme.ui_scale
	var vp := Vector2i(393, 852)
	var m = _main(t, "phonetower")
	m.get_parent().size = vp
	m.hud_survival.close_help()
	var g = m.get_node_or_null("GoalCards")
	if g == null:
		g = load("res://ui/goal_cards.gd").attach(m)
	g.auto_refresh = false
	for i in 2:
		Rig.settle(m)
		g.refresh()
		Rig._sort(g.root)
	g.refresh()
	t.check(g.shown == "strip" and g.placed.has_area(), "the goal cards show (%s, %s)" % [g.shown, g.placed])
	var under: Rect2 = g.placed.grow_individual(-8, -50, -8, -8)      # clear of the "Goals" button that stays
	var hero: Vector2i = m.my_hero_tile()
	var p := Vector2i(-1, -1)
	for dy in range(-8, 9):
		for dx in range(-8, 9):
			var q := Vector2i(posmod(hero.x + dx, Defs.WORLD_W), hero.y + dy)
			if p.x < 0 and under.has_point(m.tile_to_screen(q)) and m.building_at(q) == 0 and m.sim._wall_tile_why(m.sim.colony, q.x, q.y) == "":
				p = q
	t.check(p.x >= 0, "a free tile under the goal cards (%s)" % under)
	if p.x >= 0:
		_apply(m.sim, [Commands.wall(0, p.x, p.y, p.x, p.y, "tower")])
		t.check(m.sim.colony.walls.kind_at(p.x, p.y) == Walls.kind_id("tower"), "a tower stands there (%s)" % p)
		var ins = m.army_overlay.inspector
		Rig.click_tile(m, p)
		t.check(not ins.is_open(), "the cards take the tap while they lie over it")
		var x: Array = g.col.find_children("*", "Button", true, false).filter(func(b): return b.text == "x" and b.tooltip_text.begins_with("Hide goals"))
		t.check(x.size() == 1, "the cards have an x")
		if x.size() == 1 and Rig.press(t, m, x[0], "the x of the goal cards"):
			Rig.steps(m, 2)
			g.refresh()
			Rig._sort(g.root)
			g.refresh()
			t.check(not g.placed.has_point(m.tile_to_screen(p)), "the x uncovers the tower (%s, %s)" % [g.shown, g.placed])
			_open(t, m, p, "a tower on a phone")
			_see(ins)
			Rig._sort(m)
			var card: Rect2 = ins.card.get_global_rect()
			t.check(Rect2(Vector2.ZERO, Vector2(vp)).encloses(card), "the whole card is on the screen (%s)" % card)
	Rig.done(m)
	GameTheme.ui_scale = was

func test_card_words_and_lines(t) -> void:
	var f := {"name": "Tower", "kind": 0, "back": "12 stone, 9 planks, 4 iron, 3 cloth", "cost": "40 stone, 20 planks, 12 iron, 6 cloth"}
	var back: String = WallInspector._back_line(f)
	var cost: String = WallInspector._wrap_list("Upgrade costs:", f.cost, "")
	t.check(back.replace("\n", " ") == "If taken down: 12 stone, 9 planks, 4 iron, 3 cloth back", "every word is there (%s)" % back)
	t.check(cost.replace("\n", " ") == "Upgrade costs: " + f.cost, "and of the cost (%s)" % cost)
	for line in (back + "\n" + cost).split("\n"):
		t.check(PixelFont.text_width(line) <= WallInspector.LINE_W, "a line is no wider than the card (%s)" % line)
	t.check(WallInspector._back_line({"back": "2 logs"}) == "If taken down: 2 logs back", "a short list stays on one line")
	t.check(WallInspector._back_line({"back": ""}) == "If taken down: nothing back", "nothing comes back")

func scene_test_clicks_card_says_upgrade_costs(t) -> void:
	var m = _main(t, "cardcost")
	var p := _piece(t, m, "palisade")
	if p.x >= 0:
		var ins = _open(t, m, p, "a palisade")
		t.check(ins.lines.text.contains("Upgrade costs:") and not ins.lines.text.contains("\nCost:"), "it says what the cost is for (%s)" % ins.lines.text)
	Rig.done(m)

# --- Two players over a real connection (as tests/test_server_net2.gd) ------------------------------------------------

const HOST_KEY := "clicks-host-key-0123456789abcdef"
const SAM_KEY := "clicks-sam-key-0123456789abcdef"

class Probe extends RefCounted:
	var ended := ""
	var sim = null
	func _init(c) -> void:
		c.ls.pace = false
		c.ended.connect(func(w: String): ended = w)
		c.attached.connect(func(s, _first: bool): sim = s)

func _pump(sessions: Array, done: Callable, ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - t0 < ms:
		for x in sessions:
			x.tick(0.0)
		OS.delay_usec(500)

## Turns enough for a command sent now to have run on both machines (lockstep plays it INPUT_DELAY turns later).
const CMD_TURNS := Lockstep.INPUT_DELAY * 2 + 10

func _run(h, c, n: int) -> void:
	var goal: int = h.ls.turn + n
	_pump([h, c], func(): return h.ls.turn >= goal, 8000)
	_pump([h, c], func(): return c.ls.turn >= h.ls.turn, 3000)

func _equal(t, h, c, what: String) -> void:
	t.check(c.ls.turn == h.ls.turn and Lockstep.state_hash(c.ls.sim) == Lockstep.state_hash(h.ls.sim),
		"%s: same state at turn %d / %d" % [what, h.ls.turn, c.ls.turn])

static func _free_tile(s, pid: int) -> Vector2i:
	var c = s.players[pid].colony
	for dy in range(6, 30):
		for dx in range(-12, 13):
			var x := posmod(c.home.x + dx, Defs.WORLD_W)
			if s._wall_tile_why(c, x, c.home.y + dy) == "" and s.world.passable(posmod(x + 1, Defs.WORLD_W), c.home.y + dy):
				return Vector2i(x, c.home.y + dy)
	return Vector2i(-1, -1)

func _guest_press(t, h, c, ins, btn: Button, what: String) -> void:
	_see(ins)
	Rig.press(t, ins, btn, what)
	_run(h, c, CMD_TURNS)

## The guest empties and takes down his own tower with the card's buttons; the host's pieces open no card for him, and a
## made-up command on them changes nothing. Both machines agree after each step.
func scene_test_clicks_guest_and_host_walls(t) -> void:
	var port := 41980
	while Session.port_problem(port) != "" and port < 41989:
		port += 1
	var s = Sim.new()
	s.new_game(515)
	var h = Session.new()
	h.log_lines = false
	h.key_override = HOST_KEY
	h.mp_path = t.tmp_dir + "clicks_walls/mp.json"
	var err: String = h.start_host(s, "Owen", port)
	t.check(err == "", "the host listens on %d: %s" % [port, err])
	if err != "":
		h.free()
		return
	h.ls.pace = false
	var c = Session.new()
	c.log_lines = false
	c.key_override = SAM_KEY
	var pr := Probe.new(c)
	err = c.start_join("ws://127.0.0.1:%d" % port, h.code, "Sam", "", "")
	_pump([h, c], func(): return pr.sim != null or pr.ended != "", 6000)
	_run(h, c, 4)
	var both: bool = err == "" and pr.ended == "" and h.ls.sim.players.size() == 2 and c.ls.sim.players.size() == 2 and h.ls.sim.players[1].colony != null
	t.check(both, "Sam is in (%s%s)" % [err, pr.ended])
	if both:
		_equal(t, h, c, "joined")
		_guest_walls(t, h, c)
	for x in [c, h]:
		x.close()
		x.free()

func _guest_walls(t, h, c) -> void:
	var at: Array = [_free_tile(h.ls.sim, 0), _free_tile(h.ls.sim, 1)]
	t.check(at[0].x >= 0 and at[1].x >= 0, "room at both homes %s" % [at])
	if at[0].x < 0 or at[1].x < 0:
		return
	for sim in [h.ls.sim, c.ls.sim]:   # the same set-up on both machines, at the same turn
		for pid in 2:
			for i in Defs.RES_COUNT:
				sim.players[pid].colony.stock[i] = 1000
			_soldiers(sim, pid, at[pid], 2)
	h.ls.local_command(Commands.wall(h.ls.sim.tick, at[0].x, at[0].y, at[0].x, at[0].y, "tower"))
	c.ls.local_command(Commands.wall(c.ls.sim.tick, at[1].x, at[1].y, at[1].x, at[1].y, "tower"))
	_run(h, c, CMD_TURNS)
	for pid in 2:
		t.check(h.ls.sim.players[pid].colony.walls.kind_at(at[pid].x, at[pid].y) == Walls.TOWER, "player %d has a tower" % pid)
	_equal(t, h, c, "two towers")
	var sv := SubViewport.new()
	sv.size = VP
	sv.gui_disable_input = false
	t.root.add_child(sv)
	var ins = WallInspector.new()
	sv.add_child(ins)
	ins.command.connect(func(cmd: Dictionary): c.ls.local_command(cmd))
	t.check(not ins.open(c.ls.sim, 1, at[0].x, at[0].y), "the host's tower opens no card for the guest")
	t.check(ins.open(c.ls.sim, 1, at[1].x, at[1].y), "his own does")
	var d = h.ls.sim.defences
	_guest_press(t, h, c, ins, ins.in_button, "guest: Put soldiers in")
	t.check(int(d.garrison_count(at[1].x, at[1].y)) == 2, "on the host's machine two are in (%d)" % int(d.garrison_count(at[1].x, at[1].y)))
	_equal(t, h, c, "guest's men in")
	_guest_press(t, h, c, ins, ins.out_button, "guest: Bring them out")
	t.check(int(d.garrison_count(at[1].x, at[1].y)) == 0, "and out again")
	_equal(t, h, c, "guest's men out")
	# The host fills his own tower; the guest's made-up commands on it do nothing.
	var men: Dictionary = WallInspector.men_for(h.ls.sim, 0, at[0].x, at[0].y, PackedInt32Array())
	h.ls.local_command(Commands.garrison(h.ls.sim.tick, at[0].x, at[0].y, men.ids))
	_run(h, c, CMD_TURNS)
	var inside: Array = Array(d.garrison_units(at[0].x, at[0].y))
	t.check(inside.size() == 2, "the host's tower is manned (%s)" % [men])
	c.ls.local_command(Commands.wall_remove(c.ls.sim.tick, at[0].x, at[0].y))
	c.ls.local_command(Commands.ungarrison(c.ls.sim.tick, inside))
	_run(h, c, CMD_TURNS)
	t.check(h.ls.sim.players[0].colony.walls.kind_at(at[0].x, at[0].y) == Walls.TOWER and int(d.garrison_count(at[0].x, at[0].y)) == 2,
		"the guest cannot touch the host's tower")
	_equal(t, h, c, "guest refused")
	_guest_press(t, h, c, ins, ins.down_button, "guest: Take down")
	t.check(h.ls.sim.players[1].colony.walls.kind_at(at[1].x, at[1].y) == Walls.TOWER, "one press only asks")
	ins._sure_until = Time.get_ticks_msec() + 3000   # the turns above took real time
	_guest_press(t, h, c, ins, ins.down_button, "guest: Press again")
	t.check(h.ls.sim.players[1].colony.walls.kind_at(at[1].x, at[1].y) < 0 and c.ls.sim.players[1].colony.walls.kind_at(at[1].x, at[1].y) < 0,
		"his tower is down on both machines")
	_equal(t, h, c, "guest's tower down")
	sv.queue_free()

extends RefCounted
## The lanes of the orbit step together: what the screen sends does what it says, with every real part in its place (the pad,
## the ships, the fights, the soldiers on the ground, the launchers). No stand-ins here.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Ships = preload("res://sim/space/ship.gd")
const Flights = preload("res://sim/space/flights.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const Pad = preload("res://sim/space/pad.gd")
const PadPanel = preload("res://ui/pad_panel.gd")
const F = preload("res://tests/test_space_flights.gd")
const R = preload("res://tests/test_space_rest.gd")
const Away = preload("res://tests/test_orbit_away.gd")
const Rig = preload("res://tests/test_space_pad.gd")
const Craft = preload("res://tests/test_orbit_craft.gd")

const FIGHTER := Ships.Kind.FIGHTER
const TRANSPORT := Ships.Kind.TRANSPORT
const PLATFORM := Ships.Kind.PLATFORM

# --- The pad ---------------------------------------------------------------------------------------------------------

## Each of the three buttons builds its own kind: from the press through the game's own order queue to the pad's row.
func scene_test_joined_each_button_builds_its_kind(t) -> void:
	for k in 3:
		var s = Rig._town(0, true)
		var b := Rig._pad(s)
		var p = PadPanel.new()
		t.root.add_child(p)
		p.command.connect(func(cmd: Dictionary): s.enqueue(cmd))
		p.show_building(s, int(b.id))
		(p.kind_row.get_child(k) as Button).pressed.emit()
		p.build_btn.pressed.emit()
		s.step()
		t.check(b.has("rk") and Pad.kind_of(b) == k, "%s: on the pad: %s" % [PadPanel.KINDS[k][1], b.get("rk")])
		p.show_building(s, int(b.id))
		t.check(p.info.text.begins_with(Pad.NAMES[k]), "%s: and the panel says so: %s" % [PadPanel.KINDS[k][1], p.info.text])
		p.queue_free()

# --- Up from the ground ------------------------------------------------------------------------------------------------

## By the game's own order: with the pad named (nothing is loaded yet) or with the ship that loads there.
func test_joined_up_from_the_ground(t) -> void:
	for kind in 3:
		for by_ship in ([false, true] if kind == TRANSPORT else [false]):
			var g := Craft._game(kind)
			var u = g[0]
			var n := "kind %d, %s" % [kind, "by its ship" if by_ship else "by its pad"]
			if by_ship:
				F._do(u, Commands.space_load(0, g[1], {"goods": [[Defs.Res.BREAD, 10]]}))
			var cmd := Commands.orbit_go(0, int(u.fleet.rows[0].id), 0) if by_ship else Commands.orbit_up(0, g[1], 0)
			t.check(u.orbit_why(0, cmd) == "" and u.orbit_why(1, cmd) != "", "%s: his to send up, nobody else's: '%s'" % [n, u.orbit_why(0, cmd)])
			F._do(u, cmd.duplicate())
			t.check(u.fleet.rows.size() == 1 and int(u.fleet.rows[0].ph) == Ships.Ph.WAY and int(u.fleet.rows[0].kind) == kind, "%s: on its way: %s" % [n, u.fleet.rows])
			R._steps(u, Orbit.UP + 1)
			t.check(int(u.fleet.rows[0].ph) == Ships.Ph.ORBIT and int(u.fleet.rows[0].to) == u.HOME, "%s: up there: %s" % [n, u.fleet.rows[0]])

## Eight ships of his over a planet, however they come and go: from another planet and from the ground it is one count.
func test_joined_one_count_of_eight(t) -> void:
	for how in ["up there", "on its way up", "on its way down", "told to come", "told to leave"]:
		var g := Away._war(true)
		var u = g[0]
		var to: int = g[1]
		F._rocket(u)
		for i in 7:
			Away._ship(u, 0, u.HOME, i % 2)
		var go := Commands.orbit_go(0, int(Away._ship(u, 0, to, FIGHTER).id), u.HOME)
		var up := Commands.orbit_up(0, int(Rig._pad(u.home).id), u.HOME)
		t.check(u.orbit_why(0, go) == "" and u.orbit_why(0, up) == "", "seven there: room for one more")
		var r := Away._ship(u, 0, to if how == "told to come" else u.HOME, TRANSPORT)
		if how == "on its way up":
			r.ph = Ships.Ph.WAY
			r.t1 = u.tick + 9
		elif how == "on its way down":
			r.ph = Ships.Ph.WAY
			r.t1 = u.tick + 9
			r.erase("stay")
			r["down"] = 1
		elif how.begins_with("told"):
			r["exit"] = u.tick + 9
			r["go"] = u.HOME if how == "told to come" else to
		t.check(u.orbit_why(0, go) == Orbit.E_FULL, "%s: no room from the other planet: '%s'" % [how, u.orbit_why(0, go)])
		t.check(u.orbit_why(0, up) == Orbit.E_FULL, "%s: nor from the pad: '%s'" % [how, u.orbit_why(0, up)])

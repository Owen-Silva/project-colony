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

extends RefCounted
## Navy N9 air menus (briefs/navy-n9.md). Scene tests (tree up): a real Sim from the air arena of tests/test_air.gd (a
## home airport and an outpost-claim airport, a home dock and a claim dock), the Army screen's buttons pressed through
## their `pressed` signals; every check reads what the screen emits or the rows it built, against the sim's numbers.

const Commands = preload("res://sim/commands.gd")
const B = preload("res://sim/army/barracks.gd")
const Air = preload("res://sim/army/air.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const TA = preload("res://tests/test_air.gd")
const NC = preload("res://tests/test_navy_cmds.gd")

func _screen(t, s):
	var scr = ArmyScreen.new()
	t.root.add_child(scr)
	scr.open(s)
	return scr

static func _find(scr, name: String):
	return scr.root.find_child(name, true, false)

static func _txt(scr, name: String) -> String:
	var n = _find(scr, name)
	return String(n.text) if n != null else ""

## Step 2: the Planes section lists the four plane classes (never in Ships / Vehicles); picking one shows the airport
## picker (airports only, named as the transport registry names them), "Berths: N of M taken." from Air.based_at and
## the port's berths, the fuel line; Recruit emits the real command at that airport; a full airport greys Recruit with
## the sim's own E_PORT_FULL text, and the sim refusing a press shows its "Can't recruit: ..." line.
func scene_test_air_ui_recruit_planes(t) -> void:
	var d := TA.air_arena()
	if not TA.ok(t, d):
		return
	var s = d[0]
	var idh: int = d[5]
	var idc: int = d[6]
	var ph: int = d[3]
	var scr = _screen(t, s)
	var got := []
	scr.command.connect(func(cmd): got.append(cmd))
	var planes = _find(scr, "Planes")
	t.check(planes != null, "a Planes section (finished airports)")
	for i in B.CLASSES.size():
		if B.is_air_cls(i):
			var id := String(B.CLASSES[i].id)
			t.check(planes != null and planes.find_child("Cls_" + id, true, false) != null, "Planes lists %s" % id)
	var ships = _find(scr, "Ships")
	t.check(ships == null or ships.find_child("Cls_fighter", true, false) == null, "no plane in Ships")
	var fb = _find(scr, "Cls_fighter")
	t.check(fb != null and not fb.disabled, "fighter pickable (radar_aa researched)")
	if fb == null:
		scr.queue_free()
		return
	fb.pressed.emit()
	var home = _find(scr, "Port_%d" % idh)
	var claim = _find(scr, "Port_%d" % idc)
	t.check(home != null and claim != null, "the airport picker lists both airports")
	t.check(_find(scr, "Port_%d" % int(d[8])) == null, "no dock in the airport picker")
	if home == null:
		scr.queue_free()
		return
	t.check(String(home.text) == "%s (home)" % s.transport.port_name(ph), "home airport named '%s'" % home.text)
	home.pressed.emit()
	var cap: int = int(s.transport.ports[ph].berths)
	t.check(_txt(scr, "PortBerths") == "Berths: %d of %d taken." % [Air.based_at(s.army, ph), cap],
		"berth line: '%s'" % _txt(scr, "PortBerths"))
	var need := B.fuel_goods_of_cls(B.cls_index("fighter"), 100)
	t.check(_txt(scr, "PortFuel").contains("takes %d" % need), "fuel line: '%s'" % _txt(scr, "PortFuel"))
	var go = _find(scr, "Recruit")
	t.check(go != null and not go.disabled and _txt(scr, "PortWhy") == "", "empty airport: Recruit open")
	go.pressed.emit()
	var want := Commands.recruit(s.tick, idh, "fighter", 1)
	t.check(got.size() == 1 and str(got[0]) == str(want), "Recruit emits %s (got %s)" % [want, got])
	# fill the home airport the sim's way; the screen then shows the berths taken and the sim's refusal text
	t.check(TA.rec(s, idh, "fighter", cap) == "", "the sim bases %d fighters at home" % cap)
	scr._refresh(true)
	t.check(_txt(scr, "PortBerths") == "Berths: %d of %d taken." % [cap, cap], "full: '%s'" % _txt(scr, "PortBerths"))
	t.check(_txt(scr, "PortWhy") == B.E_PORT_FULL % ["airport", cap, cap], "full airport: '%s'" % _txt(scr, "PortWhy"))
	go = _find(scr, "Recruit")
	t.check(go != null and go.disabled, "Recruit greyed at a full airport")
	# the claim airport still has room; its first tanks come from its outpost's store (sim: empty store refuses)
	_find(scr, "Port_%d" % idc).pressed.emit()
	t.check(_txt(scr, "PortWhy").begins_with("needs "), "claim airport, empty store: '%s'" % _txt(scr, "PortWhy"))
	TA.Outposts.store_add(d[1], int(d[7]), TA.R.FUEL, 20)
	scr._refresh(true)
	_find(scr, "Port_%d" % idc).pressed.emit()
	t.check(_txt(scr, "PortWhy") == "" and not _find(scr, "Recruit").disabled, "claim airport with FUEL: Recruit open ('%s')" % _txt(scr, "PortWhy"))
	# a press the sim refuses (the home airport filled after the press): the screen shows the sim's own line
	_find(scr, "Port_%d" % idh).pressed.emit()
	scr._rec_snap = (s.events as Array).duplicate()
	scr._rec_pressed = true
	NC._now(s, [Commands.recruit(s.tick, idh, "fighter", 1)])
	scr._refresh(true)
	var ev := ""
	for e in s.events:
		if String(e).begins_with("Can't recruit: "):
			ev = String(e)
	t.check(ev.contains(B.E_PORT_FULL % ["airport", cap, cap]) and _txt(scr, "RecruitRefusal") == ev,
		"sim refusal shown: '%s' / '%s'" % [_txt(scr, "RecruitRefusal"), ev])
	scr.queue_free()

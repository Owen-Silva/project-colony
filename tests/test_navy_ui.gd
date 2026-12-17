extends RefCounted
## Navy N8 UI (briefs/navy-n8.md). Scene tests (tree up): a real Sim from the navy N5 port arena (a home dock and an
## outpost-claim dock), the Army screen's buttons pressed through their `pressed` signals; every check reads what the
## screen emits or the rows it built. The sim is changed only by the test itself (the emitted command applied).

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const B = preload("res://sim/army/barracks.gd")
const Outposts = preload("res://sim/outposts.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const OP = preload("res://tests/test_outposts_port.gd")
const NC = preload("res://tests/test_navy_cmds.gd")
const R = Defs.Res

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

## Ships section: only the three warships, never a plane; the vehicle list holds no port row; the port picker names
## the home dock and the outpost dock as the Boat lines window does; the fuel line reads that port's store; an empty
## outpost store greys Recruit with the sim's own E_FUEL text; Recruit emits the real command with the port's id.
func scene_test_navy_ui_recruit_ships(t) -> void:
	var d := OP.claim_docks()
	var s = d[0]
	var c = d[1]
	var ida: int = d[5]
	var idc: int = d[6]
	var ob: int = d[7]
	if int(d[3]) == 0 or idc <= 0 or ob <= 0:
		t.check(false, "port arena built (home dock, outpost dock)")
		return
	NC._navy_ready(c)
	t.check(NC._home_fuel(c, 30) == 30, "30 FUEL at home")
	var scr = _screen(t, s)
	var got := []
	scr.command.connect(func(cmd): got.append(cmd))
	var ships = _find(scr, "Ships")
	t.check(ships != null, "a Ships section (finished docks, no barracks)")
	for id in ["patrol_boat", "landing_craft", "destroyer"]:
		t.check(ships != null and ships.find_child("Cls_" + id, true, false) != null, "Ships lists %s" % id)
	var dz = _find(scr, "Cls_destroyer")
	t.check(dz != null and dz.disabled and String(dz.tooltip_text) != "", "destroyer locked by its tech (%s)" %
		[dz.tooltip_text if dz != null else "-"])
	for i in B.CLASSES.size():
		if B.is_air_cls(i):
			t.check(_find(scr, "Cls_" + String(B.CLASSES[i].id)) == null, "no plane row: %s" % B.CLASSES[i].id)
	var veh = _find(scr, "Vehicles")
	t.check(veh == null or veh.find_child("Cls_patrol_boat", true, false) == null, "no ship in the vehicle list")
	var pb = _find(scr, "Cls_patrol_boat")
	if pb != null:
		pb.pressed.emit()
	var home = _find(scr, "Port_%d" % ida)
	var out = _find(scr, "Port_%d" % idc)
	t.check(home != null and out != null, "the port picker lists both docks")
	if home == null or out == null:
		scr.queue_free()
		return
	var pa: int = s.transport.port_of_building(ida)
	var pc: int = s.transport.port_of_building(idc)
	t.check(String(home.text) == "%s (home)" % s.transport.port_name(pa), "home dock named '%s'" % home.text)
	t.check(String(out.text) == "%s (outpost 1)" % s.transport.port_name(pc), "outpost dock named '%s'" % out.text)
	var need := B.fuel_goods_of_cls(B.cls_index("patrol_boat"), 100)
	t.check(_txt(scr, "PortFuel").contains("takes %d" % need), "fuel line: '%s'" % _txt(scr, "PortFuel"))
	out.pressed.emit()
	var have := int(Outposts.store_of(c, ob).get(R.FUEL, 0))
	t.check(_txt(scr, "PortWhy") == B.E_FUEL % [need, have], "outpost store short: '%s'" % _txt(scr, "PortWhy"))
	var go = _find(scr, "Recruit")
	t.check(go != null and go.disabled, "Recruit greyed while the port is short")
	_find(scr, "Port_%d" % ida).pressed.emit()
	go = _find(scr, "Recruit")
	t.check(go != null and not go.disabled and _txt(scr, "PortWhy") == "", "home dock: Recruit open")
	if go != null:
		go.pressed.emit()
	var want := Commands.recruit(s.tick, ida, "patrol_boat", 1)
	t.check(got.size() == 1 and str(got[0]) == str(want), "Recruit emits %s (got %s)" % [want, got])
	# the sim refuses (the fuel went elsewhere before the order landed): the screen shows the sim's own text
	if got.size() == 1:
		c.stock[R.FUEL] = 0
		NC._now(s, [got[0]])
		scr._refresh(true)
		var ev := ""
		for e in s.events:
			if String(e).begins_with("Can't recruit: "):
				ev = String(e)
		t.check(ev != "" and _txt(scr, "RecruitRefusal") == ev, "refusal shown as the sim said it: '%s' / '%s'" %
			[_txt(scr, "RecruitRefusal"), ev])
	scr.queue_free()

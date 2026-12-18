extends RefCounted
## navy-n14 (N12 soak find): Tech.unlock_all(true) (the sandbox, "/sandbox on", "/unlock_tech all") opens every node
## list: the modern tree, TRANSPORT_NODES (dock, harbour, airport) and NAVY_NODES (warships, warplanes, the coastal
## gun, AA and radar), so the navy-n14 part craft rows (arms 28-34) are open too. unlock_all() (v0.2.0 tree) unchanged.

const Defs = preload("res://sim/defs.gd")
const Tech = preload("res://sim/tech.gd")
const Commands = preload("res://sim/commands.gd")
const ArmsMarket = preload("res://sim/army/arms_market.gd")
const TH = preload("res://tests/test_transport_hooks.gd")

class TechHost:
	var tech
	func am_has_tech(node: String) -> bool:
		return tech.unlocked(node)

## Every craft row with an arms out id in 28..34 ([kind, row]).
static func _part_rows() -> Array:
	var out: Array = []
	for kind in ["vehicle_factory", "arms_factory"]:
		for row in Defs.bdef(kind).get("crafts", []):
			if bool(row.get("arms", false)) and int(row.out) >= 28 and int(row.out) <= 34:
				out.append([kind, row])
	return out

func test_unlock_all_modern_opens_every_list(t) -> void:
	var tc = Tech.new()
	tc.unlock_all(true)
	for n in Tech.TRANSPORT_NODES + Tech.NAVY_NODES:
		t.check(tc.unlocked(String(n.id)), "%s researched by unlock_all(true)" % n.id)
	for k in ["dock", "harbour", "airport", "coastal_gun"]:
		t.check(tc.kind_unlocked(k), "%s unlocked" % k)
	t.check(tc.rule_unlocked("naval_yards") and tc.rule_unlocked("destroyer") and tc.rule_unlocked("air_combat"),
		"the navy and air rules on")
	var rows := _part_rows()
	t.check(rows.size() == 7, "seven part craft rows (28-34): %d" % rows.size())
	var h := TechHost.new()
	h.tech = tc
	var am = ArmsMarket.new(h)
	for kr in rows:
		var row: Dictionary = kr[1]
		t.check(tc.unlocked(String(row.tech)), "%s row %d: its tech %s is open" % [kr[0], int(row.out), row.tech])
		t.check(not am._row_for(String(kr[0]), int(row.out)).is_empty(), "%s crafts arms %d after unlock_all" % [kr[0], int(row.out)])
	# a fresh tree: every part row still closed
	var fresh = Tech.new()
	h.tech = fresh
	for kr in rows:
		t.check(am._row_for(String(kr[0]), int(kr[1].out)).is_empty(), "%s arms %d closed on a fresh tree" % [kr[0], int(kr[1].out)])
	# the v0.2.0 default leaves them out (old saves / fixtures that pass false)
	var base = Tech.new()
	base.unlock_all()
	t.check(not base.kind_unlocked("dock") and not base.unlocked("naval_yards"), "unlock_all() (v0.2.0) leaves them out")
	t.check(JSON.stringify(tc.to_dict()).contains("boatbuilding") and JSON.stringify(tc.to_dict()).contains("radar_aa"),
		"the save names them")

## The repro: a new world, "/sandbox on" (or "/unlock_tech all"), place a dock / an airport: no "locked" line.
func test_sandbox_and_unlock_tech_all_open_ports(t) -> void:
	for how in ["sandbox", "unlock_tech"]:
		var a: Array = TH.arena()
		var s = a[0]
		var c = a[1]
		var h: Vector2i = a[2]
		var e0: String = c.placement_error("dock", h.x + 10, h.y - 1)
		t.check(e0 == "locked: research Boatbuilding first", "%s: locked before ('%s')" % [how, e0])
		s.enqueue(Commands.cheat(s.tick, how, ["on"] if how == "sandbox" else ["all"]))
		s.step()
		var e: String = c.placement_error("dock", h.x + 10, h.y - 1)
		t.check(not e.begins_with("locked"), "%s: the dock is no longer locked ('%s')" % [how, e])
		var ea: String = c.placement_error("airport", h.x + 6, h.y - 30)
		t.check(not ea.begins_with("locked"), "%s: the airport is no longer locked ('%s')" % [how, ea])
		t.check(c.tech.unlocked("naval_yards") and c.tech.unlocked("aviation"), "%s: naval yards and aviation researched" % how)

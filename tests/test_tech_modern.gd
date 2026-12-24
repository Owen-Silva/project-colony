extends RefCounted
## v0.2.1 lane L2 (army-modern plan 3.1, 7.5, 9.3): the 16 modern military nodes appended to sim/tech.gd, era(),
## has(), the one kind gate for public and family builders, and v0.2.0 save / hash compatibility.

const Defs = preload("res://sim/defs.gd")
const Tech = preload("res://sim/tech.gd")

## v0.2.0 tree, from `git show 99c28194:sim/tech.gd` (lane/v020-int): [id, cost, req]. Never changes.
const OLD := [
	["mining", 20, []], ["fire_safety", 25, []], ["surveying", 15, []], ["work_orders", 30, []], ["carts", 20, []],
	["smelting", 40, ["mining"]], ["better_tools", 40, ["mining"]], ["roads", 40, ["mining"]], ["power", 60, ["smelting"]],
	["logistics", 50, ["work_orders"]], ["civics", 100, ["logistics"]], ["machining", 80, ["power"]],
	["wind_power", 70, ["power"]], ["deep_mining", 60, ["better_tools", "smelting"]], ["blast_furnace", 70, ["smelting"]],
	["long_wires", 50, ["power"]], ["maintenance", 60, ["machining"]], ["big_storage", 60, ["logistics"]],
]
## Plan 7.5, in order: [id, cost, req].
const NEW := [
	["armoury", 40, ["smelting"]], ["crossbows", 50, ["armoury"]], ["saltpeter", 50, ["mining"]],
	["gunpowder", 80, ["saltpeter", "smelting"]], ["firearms", 100, ["gunpowder", "machining"]],
	["rifling", 160, ["firearms"]], ["cannon", 160, ["firearms", "blast_furnace"]],
	["steelmaking", 200, ["blast_furnace", "power"]], ["oil", 160, ["deep_mining"]],
	["combustion", 240, ["oil", "machining"]], ["fortification", 180, ["steelmaking"]],
	["automatic_weapons", 260, ["rifling", "steelmaking"]], ["explosives", 210, ["cannon", "steelmaking"]],
	["motor_vehicles", 290, ["combustion", "steelmaking"]], ["armour", 260, ["motor_vehicles", "explosives"]],
	["heavy_armour", 300, ["armour"]],
]
## kind -> node that unlocks it (plan 7.5 "unlocks" column; building names as the plan writes them).
const KIND_NODE := {
	"smithy": "armoury", "saltpeter_works": "saltpeter", "nitre_bed": "saltpeter", "powder_mill": "gunpowder",
	"arsenal": "firearms", "steel_mill": "steelmaking", "oil_pump": "oil", "refinery": "oil",
	"engine_works": "combustion", "concrete_wall": "fortification", "bunker": "fortification",
	"mg_nest": "fortification", "at_gun": "fortification", "landmine": "explosives", "arms_factory": "automatic_weapons",
	"vehicle_factory": "motor_vehicles", "vehicle_depot": "motor_vehicles",
}

## Unlocks id's prereqs (recursively) and id, the way research would.
func _research(tech, id: String) -> void:
	for r in tech.node(id).req:
		_research(tech, String(r))
	tech.unlock(id)

func test_tech_modern_ids_appended(t) -> void:
	t.check(Tech.NODES.size() == OLD.size() + NEW.size(), "18 old + 16 new nodes: %d" % Tech.NODES.size())
	t.check(Tech.BASE_NODE_COUNT == OLD.size(), "BASE_NODE_COUNT = %d" % Tech.BASE_NODE_COUNT)
	var rows: Array = OLD + NEW
	for i in mini(rows.size(), Tech.NODES.size()):
		var n: Dictionary = Tech.NODES[i]
		var want: Array = rows[i]
		t.check(String(n.id) == want[0], "row %d id %s (want %s)" % [i, n.id, want[0]])
		t.check(int(n.cost) == int(want[1]), "%s cost %d (want %d)" % [n.id, int(n.cost), int(want[1])])
		t.check(Array(n.req) == Array(want[2]), "%s req %s (want %s)" % [n.id, str(n.req), str(want[2])])
	var tech = Tech.new()
	for i in range(OLD.size(), Tech.NODES.size()):
		var n: Dictionary = Tech.NODES[i]
		t.check(String(n.rule) == "" and String(n.effect) == "", "%s adds no rule / effect" % n.id)
		for r in n.req:
			t.check(int(tech.node(r).col) < int(n.col), "%s prereq %s sits to the left" % [n.id, r])

func test_tech_modern_era(t) -> void:
	var tech = Tech.new()
	t.check(tech.era() == 0, "fresh tree: era 0")
	tech.unlock_all()
	t.check(tech.era() == 0, "the whole v0.2.0 tree (unlock_all default): era 0")
	for id in ["armoury", "crossbows", "saltpeter", "gunpowder"]:
		tech.unlock(id)
		t.check(tech.era() == 0, "%s: still era 0" % id)
	tech.unlock("firearms")
	t.check(tech.era() == 1, "firearms: era 1 (%d)" % tech.era())
	for id in ["rifling", "cannon", "steelmaking", "oil", "combustion", "fortification", "explosives"]:
		tech.unlock(id)
		t.check(tech.era() == 1, "%s: still era 1" % id)
	var a = Tech.new()
	_research(a, "automatic_weapons")
	t.check(a.era() == 2, "automatic_weapons: era 2 (%d)" % a.era())
	var m = Tech.new()
	_research(m, "motor_vehicles")
	t.check(m.has("firearms") == false and m.era() == 2, "motor_vehicles alone (no firearms): era 2 (%d)" % m.era())
	var full = Tech.new()
	full.unlock_all(true)
	t.check(full.era() == 2, "unlock_all(true): era 2")
	# Never saved: a save round trip carries only the done list, and the era comes back from it.
	var back = Tech.new()
	back.from_dict(JSON.parse_string(JSON.stringify(a.to_dict())))
	t.check(back.era() == 2 and not a.to_dict().has("era"), "era rebuilt on load, no era key saved")
	t.check(Tech.era_of(null) == 0, "era_of(null) = 0")
	var colony := {"tech": a}
	t.check(Tech.era_of(colony) == 2, "era_of reads colony.tech")

func test_tech_modern_has(t) -> void:
	var tech = Tech.new()
	t.check(not tech.has("rifling") and not tech.has("nope"), "has: false before / unknown")
	_research(tech, "rifling")
	t.check(tech.has("rifling") and tech.has("firearms") and tech.has("mining"), "has after research")
	t.check(tech.has("rifling") == tech.unlocked("rifling"), "has == unlocked")

func test_tech_modern_v020_state(t) -> void:
	# A v0.2.0 save's tech dict (only old ids, written in NODES order as to_dict writes it): loads, re-saves
	# byte-identical, era 0, no modern kind open.
	var old := {"done": ["mining", "fire_safety", "smelting", "better_tools", "power", "machining", "deep_mining",
		"blast_furnace"], "current": "long_wires", "points": [["work_orders", 7], ["long_wires", 12]],
		"queue": ["maintenance", "big_storage"]}
	var s_old := JSON.stringify(old)
	var tech = Tech.new()
	tech.from_dict(JSON.parse_string(s_old))
	t.check(JSON.stringify(tech.to_dict()) == s_old, "v0.2.0 tech load -> save identical: %s" % JSON.stringify(tech.to_dict()))
	t.check(tech.era() == 0, "v0.2.0 state: era 0")
	for kind in KIND_NODE:
		t.check(not tech.kind_unlocked(kind), "v0.2.0 state: %s locked" % kind)
	var again = Tech.new()
	again.from_dict(JSON.parse_string(JSON.stringify(tech.to_dict())))
	t.check(JSON.stringify(again.to_dict()) == s_old, "second round trip identical")
	# unlock_all() (default; the sandbox, /unlock_tech all and bench pass true since v0.2.1) saves exactly the v0.2.0 list, in v0.2.0 order.
	var sb = Tech.new()
	sb.unlock_all()
	var want: Array = []
	for row in OLD:
		want.append(row[0])
	t.check(sb.to_dict() == {"done": want, "current": "", "points": [], "queue": []},
		"unlock_all() saves the v0.2.0 list only: %s" % str(sb.to_dict().done))
	# Modern ids save after the old ones, in node order, and round-trip.
	var mod = Tech.new()
	mod.unlock_all(true)
	var d: Dictionary = mod.to_dict()
	# navy-n14: unlock_all(true) also opens TRANSPORT_NODES and NAVY_NODES (the sandbox reaches docks, harbours, airports).
	t.check(d.done.size() == Tech.NODES.size() + Tech.TRANSPORT_NODES.size() + Tech.NAVY_NODES.size()
		and d.done.slice(0, OLD.size()) == want, "modern ids appended in the save: %d" % d.done.size())
	var mb = Tech.new()
	mb.from_dict(JSON.parse_string(JSON.stringify(d)))
	t.check(mb.to_dict() == d, "modern round trip")

func test_tech_modern_kind_unlocked(t) -> void:
	for kind in KIND_NODE:
		var node_id: String = KIND_NODE[kind]
		var owners: Array = []
		for n in Tech.NODES:
			if n.kinds.has(kind):
				owners.append(n.id)
		t.check(owners == [node_id], "%s listed by %s only: %s" % [kind, node_id, str(owners)])
		var tech = Tech.new()
		for r in tech.node(node_id).req:
			_research(tech, String(r))
		t.check(not tech.kind_unlocked(kind), "%s locked with every prereq of %s done" % [kind, node_id])
		tech.unlock(node_id)
		t.check(tech.kind_unlocked(kind), "%s open after %s" % [kind, node_id])
	# BUILDINGS_ARMY rows: their "tech" gates them ("" = open), same answer for every builder.
	for kind in Defs.BUILDINGS_ARMY:
		var at: String = String(Defs.BUILDINGS_ARMY[kind].get("tech", ""))
		var tech = Tech.new()
		var listed := false
		for n in Tech.NODES:
			listed = listed or n.kinds.has(kind)
		if listed:
			continue
		if at == "":
			t.check(tech.kind_unlocked(kind), "army %s open (no tech)" % kind)
		else:
			if not Tech.NODES.any(func(n): return n.id == at):
				tech.levels_switch_on()                     # a space node (Rocketry) is only there in a game with levels
			t.check(not tech.kind_unlocked(kind), "army %s locked before %s" % [kind, at])
			_research(tech, at)
			t.check(tech.kind_unlocked(kind), "army %s open after %s" % [kind, at])
	var fresh = Tech.new()
	for kind in Defs.BUILDINGS:
		t.check(fresh.kind_unlocked(kind), "stage 1-2 %s still open" % kind)
	t.check(fresh.kind_unlocked("nope") and fresh.kind_unlocked("research_hut"), "unknown kind / research hut open")
	t.check(not fresh.kind_unlocked("mine"), "stage 3 mine still locked (v0.2.0 path)")

func test_tech_modern_requirements(t) -> void:
	var tech = Tech.new()
	for row in NEW:
		t.check(not tech.available(row[0]), "%s not available on a fresh tree" % row[0])
	t.check(tech.set_current("heavy_armour") == "needs Armour", "heavy_armour needs Armour: %s" % tech.set_current("heavy_armour"))
	_research(tech, "smelting")
	t.check(tech.available("armoury") and not tech.available("crossbows"), "armoury after smelting, crossbows not yet")
	tech.unlock("saltpeter")
	t.check(tech.available("gunpowder"), "gunpowder after saltpeter + smelting")
	tech.unlock("gunpowder")
	t.check(not tech.available("firearms") and tech.set_current("firearms") == "needs Machining", "firearms waits for machining")
	_research(tech, "machining")
	t.check(tech.available("firearms"), "firearms after gunpowder + machining")
	# queue_add pulls every missing prereq, each before the nodes that need it.
	var q = Tech.new()
	t.check(q.queue_add("heavy_armour") == "", "queue heavy_armour")
	var order: Array = [q.current] + q.queue
	t.check(order.back() == "heavy_armour", "heavy_armour last: %s" % str(order))
	var pos := {}
	for i in order.size():
		pos[order[i]] = i
	for id in order:
		for r in q.node(id).req:
			t.check(pos.has(r) and int(pos[r]) < int(pos[id]), "%s queued after its prereq %s" % [id, r])
	t.check(not pos.has("crossbows") and not pos.has("fortification") and not pos.has("wind_power"), "only what heavy_armour needs")
	# Research it all with points: the queue drains in order and the era steps on the way.
	var fin: Array = q.add_points(100000)
	t.check(fin == order and q.current == "" and q.queue.is_empty(), "all researched in queue order: %d of %d" % [fin.size(), order.size()])
	t.check(q.era() == 2 and q.has("heavy_armour"), "heavy_armour done, era 2")

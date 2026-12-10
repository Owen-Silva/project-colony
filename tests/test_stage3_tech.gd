extends RefCounted
## Stage 3 research tree (sim/tech.gd): data shape, locks, research flow, queue, bonuses, save round-trip.

const Defs = preload("res://sim/defs.gd")
const Tech = preload("res://sim/tech.gd")

func test_tech_nodes_shape(t) -> void:
	t.check(Tech.NODES.size() == 34, "34 nodes (lane hauling added carts, lane qol-wp surveying, lane charter civics, v0.2.1 16 modern military): %d" % Tech.NODES.size())
	var seen := {}
	var cells := {}
	for n in Tech.NODES:
		t.check(not seen.has(n.id), "unique id %s" % n.id)
		for r in n.req:
			t.check(seen.has(r), "%s needs %s, which is known and earlier" % [n.id, r])
		seen[n.id] = true
		var cell := "%d,%d" % [int(n.col), int(n.row)]
		t.check(not cells.has(cell), "%s cell %s free" % [n.id, cell])
		cells[cell] = true
		t.check(n.cost > 0 and String(n.name) != "" and String(n.desc) != "", "%s has cost, name, desc" % n.id)
	var tech = Tech.new()
	for n in Tech.NODES:
		for r in n.req:
			t.check(int(tech.node(r).col) < int(n.col), "%s prereq %s sits to the left" % [n.id, r])
	# Every stage 3 kind with a tech is unlocked by exactly that node.
	for kind in Defs.BUILDINGS_S3:
		var want: String = Defs.BUILDINGS_S3[kind].tech
		var owners: Array = []
		for n in Tech.NODES:
			if n.kinds.has(kind):
				owners.append(n.id)
		if want == "":
			t.check(owners.is_empty(), "%s always open, listed by no node" % kind)
		else:
			t.check(owners == [want], "%s unlocked by %s: %s" % [kind, want, str(owners)])

func test_tech_locks(t) -> void:
	var tech = Tech.new()
	t.check(not tech.kind_unlocked("mine"), "mine locked at start")
	t.check(tech.kind_unlocked("research_hut"), "research hut open")
	for kind in Defs.BUILDINGS:
		t.check(tech.kind_unlocked(kind), "stage 1-2 %s open" % kind)
	t.check(not tech.rule_unlocked("roads"), "roads locked")
	t.check(tech.available("mining") and not tech.available("smelting"), "mining available, smelting not")
	tech.unlock("mining")
	t.check(tech.unlocked("mining") and tech.kind_unlocked("mine"), "mining unlocks the mine")
	t.check(tech.available("smelting") and not tech.available("mining"), "smelting available, mining done")
	tech.unlock("roads")
	t.check(tech.rule_unlocked("roads"), "roads rule after unlock")
	t.check(tech.node("nope").is_empty() and tech.cost("nope") == 0, "unknown node")

func test_tech_set_current(t) -> void:
	var tech = Tech.new()
	t.check(tech.set_current("nope") == "unknown", "unknown refused")
	t.check(tech.set_current("smelting") == "needs Mining", "locked prereq: %s" % tech.set_current("smelting"))
	t.check(tech.current == "", "still none")
	t.check(tech.set_current("mining") == "" and tech.current == "mining", "mining current")
	tech.add_points(20)
	t.check(tech.set_current("mining") == "already researched", "done refused")
	t.check(tech.set_current("") == "" and tech.current == "", "\"\" stops research")

func test_tech_add_points_and_queue(t) -> void:
	var tech = Tech.new()
	tech.set_current("mining")
	t.check(tech.add_points(15).is_empty() and tech.progress("mining") == 15, "15 banked")
	tech.queue = ["deep_mining", "smelting"]   # deep_mining is blocked until smelting + better_tools
	var fin: Array = tech.add_points(10)
	t.check(fin == ["mining"], "mining finished: %s" % str(fin))
	t.check(tech.current == "smelting", "skipped blocked deep_mining: %s" % tech.current)
	t.check(tech.progress("smelting") == 5, "overflow carried: %d" % tech.progress("smelting"))
	t.check(tech.queue == ["deep_mining"], "blocked entry stays: %s" % str(tech.queue))
	tech.queue_add("better_tools")
	fin = tech.add_points(35 + 40 + 5)
	t.check(fin == ["smelting", "better_tools"], "two finished at once: %s" % str(fin))
	t.check(tech.current == "deep_mining" and tech.progress("deep_mining") == 5, "then deep_mining with 5: %s %d" % [tech.current, tech.progress("deep_mining")])
	t.check(tech.queue.is_empty(), "queue drained")
	fin = tech.add_points(1000)
	t.check(fin == ["deep_mining"] and tech.current == "", "last one done, nothing current")
	t.check(tech.add_points(10).is_empty(), "no current: nothing happens")

func test_tech_queue_add_pulls_prereqs(t) -> void:
	var tech = Tech.new()
	t.check(tech.queue_add("maintenance") == "", "queue maintenance")
	t.check(tech.current == "mining", "first available became current: %s" % tech.current)
	t.check(tech.queue == ["smelting", "power", "machining", "maintenance"], "prereqs in order: %s" % str(tech.queue))
	tech.queue_add("deep_mining")
	t.check(tech.queue == ["smelting", "power", "machining", "maintenance", "better_tools", "deep_mining"], "no duplicates: %s" % str(tech.queue))
	t.check(tech.queue_add("nope") == "unknown", "unknown refused")
	tech.unlock("mining")
	t.check(tech.current == "smelting" and not tech.queue.has("smelting"), "cheat unlock pops to smelting")
	t.check(tech.queue_add("mining") == "already researched", "done refused")
	tech.queue_remove("power")
	t.check(not tech.queue.has("power"), "removed")
	tech.queue_clear()
	t.check(tech.queue.is_empty() and tech.current == "smelting", "cleared, current kept")

func test_tech_switch_keeps_points(t) -> void:
	var tech = Tech.new()
	tech.set_current("mining"); tech.add_points(12)
	tech.set_current("work_orders"); tech.add_points(7)
	t.check(tech.progress("mining") == 12 and tech.progress("work_orders") == 7, "both banked")
	tech.set_current("mining"); var fin: Array = tech.add_points(8)
	t.check(fin == ["mining"] and tech.progress("work_orders") == 7, "mining finished on resume")

func test_tech_bonus_pct(t) -> void:
	var tech = Tech.new()
	for e in ["tools", "deep_mining", "blast_furnace", "long_wires", "maintenance", "big_storage", "", "nope"]:
		t.check(tech.bonus_pct(e) == 100, "%s 100 before" % e)
	tech.unlock_all()
	t.check(tech.bonus_pct("tools") == Defs.TOOLS_PCT, "tools")
	t.check(tech.bonus_pct("deep_mining") == Defs.DEEP_MINING_PCT, "deep mining")
	t.check(tech.bonus_pct("blast_furnace") == Defs.BLAST_FURNACE_PCT, "blast furnace")
	t.check(tech.bonus_pct("long_wires") == Defs.LONG_WIRES_PCT, "long wires")
	t.check(tech.bonus_pct("big_storage") == Defs.BIG_STORAGE_PCT, "big storage")
	t.check(tech.bonus_pct("maintenance") == 200, "maintenance halves wear")
	t.check(tech.rule_unlocked("logistics") and tech.kind_unlocked("wind_turbine"), "all unlocked")

func test_tech_json_round_trip(t) -> void:
	var tech = Tech.new()
	tech.queue_add("long_wires")
	tech.add_points(30)          # mining done, 10 into smelting
	tech.set_current("work_orders"); tech.add_points(4)
	tech.queue_add("big_storage")
	var d: Dictionary = tech.to_dict()
	var back = Tech.new()
	back.from_dict(JSON.parse_string(JSON.stringify(d)))
	t.check(back.to_dict() == d, "round trip: %s vs %s" % [str(back.to_dict()), str(d)])
	t.check(back.progress("smelting") == 10 and back.current == "work_orders", "state restored")
	var fresh = Tech.new()
	fresh.from_dict({})
	t.check(fresh.to_dict() == Tech.new().to_dict() and fresh.current == "", "{} = fresh tree")

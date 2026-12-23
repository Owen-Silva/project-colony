extends RefCounted
## Lane hot-unlock (v0.2.10 live bug): in a shared world the locks in the build menu follow MY research, not the first
## player's. Two players; one kind of every lock family is researched by one of them only, both ways round:
## a stage 3 kind, an army kind, a navy defence, the road, a stone bridge, the outpost and a port.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Contract = preload("res://ui/contract.gd")
const Inventory = preload("res://ui/inventory.gd")
const BuildDock = preload("res://ui/build_dock.gd")

const SEED := 4242
const IDS := ["smelter", "barracks", "coastal_gun", "road", "bridge_stone", "outpost", "dock"]

static func _two():
	var s = Sim.new()
	s.new_game(SEED)
	load("res://game/main.gd").add_debug_players(s, 2)
	return s

static func _tech(s, pid: int):
	return s.colony.tech if pid == 0 else s.players[pid].colony.tech

## The node a fresh colony still needs for `id`, from the data (never from the function under test).
static func _node(id: String) -> String:
	if id == Contract.ROAD:
		return Contract._rule_node("roads")
	if Defs.is_transport_kind(id):
		return String(Defs.transport_rows()[id].tech)
	return String(Defs.bdef(id).get("tech", ""))

## `who` researches everything in IDS, the other nothing: every lock answer is each player's own.
func _own_research(t, who: int) -> void:
	var s = _two()
	t.check(s.players.size() == 2, "two players")
	for id: String in IDS:
		var node := _node(id)
		t.check(node != "", "%s waits for a node" % id)
		_tech(s, who).done[node] = true
	for pid in 2:
		Contract.me_override = pid
		for id: String in IDS:
			var mine: bool = pid == who
			var txt: String = Contract.locked_text(s, id)
			t.check((txt == "") == mine, "player %d researched, player %d looks at %s: lock text '%s'" % [who, pid, id, txt])
			if Defs.is_transport_kind(id):
				continue        # ports have their own lock text; unlock_node does not list them
			t.check(Contract.is_unlocked(s, id) == mine, "player %d researched, player %d: is_unlocked %s = %s" % [who, pid, id, not mine])
			t.check(Contract.unlock_node(s, id) == ("" if mine else _node(id)), "player %d researched, player %d: unlock_node %s = '%s'"
				% [who, pid, id, Contract.unlock_node(s, id)])
	Contract.me_override = -1

func test_hot_unlock_second_player_research_is_his(t) -> void:
	_own_research(t, 1)

func test_hot_unlock_first_player_research_is_his(t) -> void:
	_own_research(t, 0)

## The real menus: the Build dock's rows and the E picker's tiles open for the player who did the research, while open.
func scene_test_hot_unlock_menus(t) -> void:
	var s = _two()
	Contract.me_override = 1
	var dock = BuildDock.new()
	var inv = Inventory.new()
	t.root.add_child(dock)
	t.root.add_child(inv)
	inv.open(s)
	dock.refresh(s)
	inv.refresh(s)
	t.check(dock.is_locked("smelter") and inv.is_locked("smelter"), "both menus: the smelter starts locked for player 1")
	_tech(s, 0).done[_node("smelter")] = true
	dock.refresh(s)
	inv.refresh(s)
	t.check(dock.is_locked("smelter") and inv.is_locked("smelter"), "player 0's research opens nothing for player 1")
	_tech(s, 1).done[_node("smelter")] = true
	_tech(s, 1).done[_node("road")] = true
	dock.refresh(s)
	inv.refresh(s)
	t.check(not dock.is_locked("smelter") and not inv.is_locked("smelter"), "his own research opens the smelter in both menus")
	t.check(not dock.is_locked("road") and not inv.is_locked("road"), "and the road")
	Contract.me_override = -1
	dock.queue_free()
	inv.queue_free()

## The menus remember the locks by the research they came from, not by how many nodes it holds: another world with the
## same number of nodes researched (leave my own world, join a friend's) shows that world's locks.
func scene_test_hot_unlock_other_world_same_count(t) -> void:
	var a = _two()
	var b = _two()
	Contract.me_override = 1
	_tech(a, 1).done[_node("smelter")] = true
	_tech(b, 1).done[_node("road")] = true
	t.check(_tech(a, 1).done.size() == _tech(b, 1).done.size(), "the same number of nodes in both worlds")
	var dock = BuildDock.new()
	var inv = Inventory.new()
	t.root.add_child(dock)
	t.root.add_child(inv)
	inv.open(a)
	for m in [dock, inv]:
		m.refresh(a)
		t.check(not m.is_locked("smelter") and m.is_locked("road"), "world a: smelter open, road locked")
		m.refresh(b)
		t.check(m.is_locked("smelter") and not m.is_locked("road"), "world b: smelter locked, road open")
	Contract.me_override = -1
	dock.queue_free()
	inv.queue_free()

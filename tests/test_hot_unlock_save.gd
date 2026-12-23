extends RefCounted
## v0.2.11 (lane rel-0211): a shared world saved before the update. sim/, net/ and the save format are the same files in
## v0.2.10 and v0.2.11, so the save made here is what v0.2.10 writes. A real host opens it, the friend joins over a
## WebSocket with his old key, and his menus open what he had finished, with nothing researched again; what only the
## host had finished stays locked for him, and the game refuses to place it.

const Net = preload("res://tests/test_mp_net.gd")   # its host / client / pump helpers
const NetPorts = preload("res://tests/net_ports.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Contract = preload("res://ui/contract.gd")
const Inventory = preload("res://ui/inventory.gd")
const BuildDock = preload("res://ui/build_dock.gd")

const MINE := ["mining", "smelting"]       # the friend's finished research: opens the smelter
const HIS := ["roads"]                     # the host's: opens the road

func scene_test_hot_unlock_old_world_friend_rejoins(t) -> void:
	var nt = Net.new()
	Contract.me_override = -1
	var mp: String = t.tmp_dir + "unlock_old/mp.json"
	var h = nt._host(t, mp)
	if h == null:
		return
	var c = nt._client(Net.SAM_KEY)
	var pr := Net.Probe.new(c)
	var why: String = nt._join([h], c, pr, "ws://127.0.0.1:%d" % NetPorts.port_of(h), h.code, "Sam")
	t.check(pr.sim != null and c.my_pid == 1, "Sam joins the new world: pid %d '%s'" % [c.my_pid, why])
	nt._play([h, c], 20)
	nt._close([c])
	nt._pump([h], func(): return h.ls.sim.players.size() == 2 and not bool(h.ls.sim.players[1].present), 3000)
	if h.ls.sim.players.size() != 2:
		nt._close([h])
		return
	for id in MINE:
		h.ls.sim.players[1].colony.tech.done[id] = true
	for id in HIS:
		h.ls.sim.colony.tech.done[id] = true
	var text := SaveSystem.to_json(h.ls.sim, h.ls.settings_version)
	nt._close([h])
	# The update: the host opens the saved world, the friend joins with the key he always had.
	var s2 = Sim.new()
	t.check(SaveSystem.from_json(text, s2) == "", "the save loads")
	h = nt._host(t, mp, s2)
	if h == null:
		return
	c = nt._client(Net.SAM_KEY)
	pr = Net.Probe.new(c)
	why = nt._join([h], c, pr, "ws://127.0.0.1:%d" % NetPorts.port_of(h), "", "Sam")
	t.check(pr.sim != null and c.my_pid == 1, "Sam is back on colony 1: pid %d '%s'" % [c.my_pid, why])
	if pr.sim != null:
		_menus(t, c, 1, "smelter", "road")
		_menus(t, h, 0, "road", "smelter")
		var s = c.ls.sim
		var tech = s.players[1].colony.tech
		t.check(tech.done.size() == MINE.size() and tech.current == "" and tech.queue.is_empty(),
			"nothing was researched again: done %s, current '%s'" % [tech.done.keys(), tech.current])
		t.check(_spots(s, "smelter", 1) > 0, "Sam can place a smelter right away")
		var home: Vector2i = s.colony.home
		var e: String = s.placement_error_for("smelter", home.x + 6, home.y + 6, 0)
		t.check(e == "locked: research Smelting first", "the one who has not researched it is refused: '%s'" % e)
	Contract.unbind_net()
	nt._close([c, h])

## The real menus in the session `n` (MY pid comes from the session, as in the game): `open` is open, `shut` is locked.
func _menus(t, n, pid: int, open: String, shut: String) -> void:
	Contract.bind_net(n)
	var s = n.ls.sim
	t.check(Contract.me(s) == pid, "this machine plays colony %d: %d" % [pid, Contract.me(s)])
	var dock = BuildDock.new()
	var inv = Inventory.new()
	t.root.add_child(dock)
	t.root.add_child(inv)
	inv.open(s)
	for m in [dock, inv]:
		m.refresh(s)
		t.check(not m.is_locked(open), "colony %d, %s: the %s he researched is open" % [pid, m.get_script().resource_path, open])
		t.check(m.is_locked(shut), "colony %d, %s: the %s only the other researched is locked" % [pid, m.get_script().resource_path, shut])
	dock.queue_free()
	inv.queue_free()

func _spots(s, kind: String, pid: int) -> int:
	var home: Vector2i = s.players[pid].colony.home
	var n := 0
	for dy in range(-10, 11):
		for dx in range(-10, 11):
			if s.placement_error_for(kind, home.x + dx, home.y + dy, pid) == "":
				n += 1
	return n

extends RefCounted
## Lane v030-last, item 8: zones painted outside the world, and a guest's cheat request that names another colony.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Zoning = preload("res://sim/econ/zoning.gd")
const Commands = preload("res://sim/commands.gd")
const CmdCheck = preload("res://sim/cmd_check.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Net2 = preload("res://tests/test_server_net2.gd")

# --- Zones: only the world's own rows -----------------------------------------------------------------------------

static func _zones(z) -> Array:
	return z.to_dict().zones

func test_zones_outside_the_world_paint_nothing(t) -> void:
	var z = Zoning.new()
	z.reset()
	z.paint(3, -10, 4, -9, DE.Z_RES)
	t.check(_zones(z).is_empty(), "above the world: %s" % str(_zones(z)))
	z.paint(3, Defs.WORLD_H, 4, Defs.WORLD_H + 1, DE.Z_RES)
	t.check(_zones(z).is_empty(), "below the world: %s" % str(_zones(z)))
	z.paint(3, 1, 4, -2, DE.Z_RES)      # (dragged upwards: rows 1 and 0 are inside)
	var want: Array = [[Defs.tkey(3, 0), DE.Z_RES], [Defs.tkey(4, 0), DE.Z_RES],
		[Defs.tkey(3, 1), DE.Z_RES], [Defs.tkey(4, 1), DE.Z_RES]]
	t.check(_zones(z) == want, "half outside: the inner half: %s" % str(_zones(z)))
	var last := Defs.WORLD_H - 1
	z.reset()
	z.paint(3, last, 4, last + 5, DE.Z_RES)
	t.check(_zones(z).size() == 2 and z.zone_at(3, last) == DE.Z_RES, "the last row is the world's: %s" % str(_zones(z)))
	z.paint(-1, last, 4, last + 5, DE.Z_NONE)
	t.check(_zones(z).is_empty(), "and it can be cleared the same way")

func test_zones_save_with_outside_tiles_loads_without_them(t) -> void:
	var z = Zoning.new()
	var inside := Defs.tkey(7, 5)
	var past := Defs.WORLD_W * Defs.WORLD_H
	z.from_dict({"zones": [[-40, DE.Z_RES], [inside, DE.Z_RES], [past, DE.Z_RES]], "claimed": []})
	t.check(_zones(z) == [[inside, DE.Z_RES]], "only the real tile is left: %s" % str(_zones(z)))

# --- Cheats: the shape --------------------------------------------------------------------------------------------

func _cheat(name, args) -> Dictionary:
	return {"type": "cheat", "tick": 1, "name": name, "args": args}

func test_cheat_shape_checked(t) -> void:
	var long := "x".repeat(CmdCheck.MAX_WORD + 1)
	for bad in [_cheat(null, []), _cheat("", []), _cheat(5, []), _cheat(["give"], []), _cheat(long, []),
			_cheat("give", null), _cheat("give", 5), _cheat("give", "logs"), _cheat("give", {}), _cheat("give", ["logs", 5, 6]),
			_cheat("give", [long, 5]), _cheat("give", [["logs"], 5]), _cheat("give", [{}, 5]), _cheat("give", [null]),
			_cheat("give", ["logs", INF]), _cheat("give", ["logs", NAN]), {"type": "cheat", "tick": 1}]:
		t.check(CmdCheck.refusal(bad) != "", "refused: %s" % str(bad).left(90))
	for pid in [-1, 1.5, "1", null, [], NAN]:
		var c := _cheat("give", ["logs", 5])
		c["pid"] = pid
		t.check(CmdCheck.refusal(c) != "", "refused: pid %s" % str(pid))
	for ok in [Commands.cheat(1, "give", ["logs", 5]), Commands.cheat(1, "give", ["logs", 5], 3), Commands.cheat(1, "charter"),
			Commands.cheat(1, "tp", [100, -40]), Commands.cheat(1, "give", ["logs", "99999999999999999999"]),
			_cheat("instant", [true]), _cheat("time_set", [3000.0]), {"type": "cheat", "tick": 1, "name": "charter"}]:
		t.check(CmdCheck.refusal(ok) == "", "taken: %s" % str(ok))
		t.check(CmdCheck.refusal(JSON.parse_string(JSON.stringify(ok))) == "", "and after the trip as JSON: %s" % str(ok))

# --- Cheats: a guest asks for his own colony ----------------------------------------------------------------------

## Sam (colony 1) asks a normal host for a cheat, without a "pid" and with the host's (0): the host is asked about
## colony 1 both times, and Allow gives it to Sam. A broken cheat asks nobody.
func test_guest_cheat_request_is_for_his_own_colony(t) -> void:
	var n = Net2.new()
	var port: int = Net2.NetPorts.own_port()
	var h = n._start(t, port, t.tmp_dir + "v030_last2/mp.json", false)
	if h == null:
		return
	var hr = Net2.Req.new(h)
	var s = n._client(Net2.SAM_KEY)
	var sp = Net2.Probe.new(s)
	var why: String = n._join([h], s, sp, "ws://127.0.0.1:%d" % port, h.code, "Sam")
	t.check(sp.sim != null and s.my_pid == 1, "Sam joins as colony 1: '%s'" % why)
	if sp.sim == null:
		n._close([s, h])
		return
	var ids: Array = ["logistics", "boatbuilding"]
	for i in 2:
		var id: String = ids[i]
		var cmd: Dictionary = Commands.cheat(s.ls.sim.tick, "unlock_tech", [id])
		if i == 1:
			cmd["pid"] = 0
		hr.got.clear()
		Net2._ask(s, cmd)
		n._pump([h, s], func(): return hr.got.size() > 0, 4000)
		t.check(hr.got.size() == 1 and int(hr.got[0][0]) == 1, "%s: the host is asked: %s" % [id, str(hr.got)])
		if hr.got.size() != 1:
			continue
		var asked: Dictionary = hr.got[0][1]
		t.check(int(asked.get("pid", -1)) == 1, "%s: for colony 1: %s" % [id, str(asked)])
		var ps: Array = h.ls.sim.players
		t.check(not ps[0].colony.tech.has(id) and not ps[1].colony.tech.has(id), "%s: nobody has it before the answer" % id)
		t.check(h.grant(asked, 1) == "" and h.world_requests().is_empty(), "%s: Allow finds the request" % id)
		n._pump([h, s], func(): return ps[0].colony.tech.has(id) or ps[1].colony.tech.has(id), 4000)
		t.check(ps[1].colony.tech.has(id) and not ps[0].colony.tech.has(id), "%s: Sam has it, the host does not" % id)
	hr.got.clear()
	Net2._ask(s, _cheat("x".repeat(CmdCheck.MAX_WORD + 1), []))
	Net2._ask(s, _cheat("give", [["logs"], 5]))
	n._run([h, s], Lockstep.INPUT_DELAY * 2 + 20)
	t.check(hr.got.is_empty() and h.world_requests().is_empty(), "a broken cheat asks nobody: %s" % str(hr.got))
	n._equal(t, h, s, "after the cheats")
	n._close([s, h])

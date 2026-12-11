extends RefCounted
## TEMPORARY diagnostic (lane v021-fix): why no colonist takes the wall upgrade / the landmine re-arm in
## test_army_commands_v021. Prints only; removed after the run.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Walls = preload("res://sim/army/walls.gd")
const AD = preload("res://sim/army/army_defs.gd")
const ArmsScr = preload("res://sim/army/arms.gd")
const T = preload("res://tests/test_army_commands_v021.gd")
const A = ArmsScr.Arms

static func _dump(tag: String, s, c) -> void:
	var line := "DIAG %s tick=%d night=%s wupg=%s dirty=%s defg=%s supg=%s def=%s sup=%s orders=%s cit=%s fam=%s" % [
		tag, s.tick, str(c.night_call), str(c._wupg), str(c._wupg_dirty), str(c._def_gate), str(c._sup_gate),
		"null" if c.defences == null else ("empty" if c.defences.is_empty() else "job%d" % c.defences.job_find_v021(c.pid)),
		str(c.supply != null), str(c.orders != null), str(c.cit_host != null), str(c.families != null)]
	print(line)
	var kinds := {}
	for a in c.agents:
		var k := "%s/%s" % [String(a.task.get("k", "-")), String(a.task.get("s", ""))]
		kinds[k] = int(kinds.get(k, 0)) + 1
	print("DIAG %s agents=%d b0=%d tasks=%s" % [tag, c.agents.size(), _b0(c), str(kinds)])

static func _b0(c) -> int:
	var n := 0
	for a in c.agents:
		if int(a.b) == 0:
			n += 1
	return n

static func _probe(tag: String, s, c) -> void:
	for a in c.agents:
		print("DIAG %s agent id=%d b=%d wait=%d path=%d carry=%d down=%s ask=%s task=%s" % [tag, a.id, a.b, a.wait,
			a.path.size(), a.carry, str(a.down), str(a.get("ask")), str(a.task).left(160)])
	for a in c.agents:
		if int(a.b) == 0 and a.task.is_empty():
			var b: Dictionary = a.duplicate(true)
			c._idle_left = -1
			c._think(b)
			print("DIAG %s think(copy of %d) -> %s wait=%d" % [tag, a.id, str(b.task).left(160), b.wait])
			var b2: Dictionary = a.duplicate(true)
			print("DIAG %s think_wupg(copy) -> %s %s" % [tag, str(c._think_wupg(b2)), str(b2.task).left(120)])
			break

func test_diag_wupg(t) -> void:
	var s = T._solo(T.SEED_C)
	var c = s.colony
	c.tech.unlock_all(true)
	var at := T._free_block(s, c, 2, 1)
	T._apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "gun_turret")])
	print("DIAG wupg at=%s home=%s order='%s'" % [str(at), str(c.home), T._try(s, Commands.wall_upgrade(0, at.x, at.y, "mg_nest"))])
	print("DIAG reach old block %s: cut_off=%s reachable=%s; reach block 2x1=%s 3x1=%s" % [str(at), str(c._cut_off(at.x, at.y, Vector2i(2, 1))),
		str(T._reachable(c, at, 2, 1)), str(T._free_block(s, c, 2, 1, true)), str(T._free_block(s, c, 3, 1, true))])
	print("DIAG wupg pending=%d kind=%d pid=%d cpid=%d" % [c.walls.upgrade_pending_at(at.x, at.y), c.walls.kind_at(at.x, at.y),
		c.walls.pid_at(at.x, at.y), c.pid])
	_dump("wupg0", s, c)
	_probe("wupg0", s, c)
	for i in Defs.DAY_TICKS * 2:
		s.step()
		if i % 3000 == 0:
			_dump("wupg", s, c)
		if i == 1500 or i == 9000:
			_probe("wupg%d" % i, s, c)
		if c.walls.kind_at(at.x, at.y) == Walls.MG_NEST:
			print("DIAG wupg DONE tick=%d" % s.tick)
			break
	t.check(true, "diag")

func test_diag_mine(t) -> void:
	var s = T._solo(T.SEED_C)
	var c = s.colony
	var at := T._free_block(s, c, 3, 1)
	c.tech.unlock_all(true)
	c.arms.add(A.LANDMINE, 0, 2)
	print("DIAG mine at=%s lay='%s' left=%d" % [str(at), T._try(s, Commands.mine(0, at.x, at.y)), c.arms.total(A.LANDMINE)])
	var v: int = s.army.spawn("bandit_thug", AD.Faction.BANDIT, at.x * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2)
	for i in 600:
		s.step()
		if not s.defences.trap_armed(at.x, at.y):
			break
	print("DIAG mine sprung=%s has=%s" % [str(not s.defences.trap_armed(at.x, at.y)), str(s.defences.has_trap(at.x, at.y))])
	if s.army.is_live(v):
		s.army.kill(v)
	_dump("mine0", s, c)
	_probe("mine0", s, c)
	var k: int = s.defences.job_find_v021(c.pid)
	print("DIAG mine job=%d want=%s short=%s stocked=%d" % [k, str(s.defences.job_want_v021(k, 0)) if k >= 0 else "-",
		str(c._arm_item_short("landmine")), c._arm_find_stocked(0)])
	for i in Defs.DAY_TICKS * 2:
		s.step()
		if i % 3000 == 0:
			_dump("mine", s, c)
		if i == 1500:
			_probe("mine1500", s, c)
		if s.defences.trap_armed(at.x, at.y):
			print("DIAG mine REARMED tick=%d left=%d" % [s.tick, c.arms.total(A.LANDMINE)])
			break
	t.check(true, "diag")

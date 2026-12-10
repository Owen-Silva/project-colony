extends SceneTree
## Lane charter-handover: what signing costs per sim tick in a citizens town (headless; cloud via
## tools/cloud_simbench_ab.sh). Two copies of the Developed citizens town (seed SEED, 8 families, Town Hall) run in step;
## one signs the charter at PRE, then both run one game day, timed tick by tick in the same loop (alternating, so
## runner noise lands on both). Prints "CITTICK side=plain|chartered ticks=N avg_us=A worst_us=W" and "CITTICK errors: N".
##   godot --headless --path . -s tools/cit_charter_tickcost.gd

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const Commands = preload("res://sim/commands.gd")
const CE = preload("res://sim/econ/commands_econ.gd")

const SEED := 424242
const PRE := Defs.DAY_TICKS / 2

static func _town():
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(SEED)
	Sim.citizens_new_worlds = false
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	Sandbox.setup_new(s, Sandbox.START_TOWN)
	s.step()
	var c = s.colony
	if not Charter.hall_done(c):
		c.tech.unlock("civics")
		var hp: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
		var hid: int = c.place_checked(Charter.KIND, hp.x, hp.y)
		if hid != 0:
			c.debug_complete(hid)
	return s

func _initialize() -> void:
	var a = _town()
	var b = _town()
	while a.tick < PRE or a.tick % 750 != 5:
		a.step()
		b.step()
	b.enqueue(CE.charter(b.tick))
	a.step()
	b.step()
	print("CITTICK signed chartered=%s pop=%d" % [str(Charter.chartered(b.colony)), b.colony.agents.size()])
	var sum := [0, 0]
	var worst := [0, 0]
	for i in Defs.DAY_TICKS:
		var t0 := Time.get_ticks_usec()
		a.step()
		var t1 := Time.get_ticks_usec()
		b.step()
		var t2 := Time.get_ticks_usec()
		sum[0] += t1 - t0
		sum[1] += t2 - t1
		worst[0] = maxi(worst[0], t1 - t0)
		worst[1] = maxi(worst[1], t2 - t1)
	for k in 2:
		print("CITTICK side=%s ticks=%d avg_us=%d worst_us=%d" % [["plain", "chartered"][k], Defs.DAY_TICKS,
			sum[k] / Defs.DAY_TICKS, worst[k]])
	print("CITTICK end pop plain=%d chartered=%d" % [a.colony.agents.size(), b.colony.agents.size()])
	quit()

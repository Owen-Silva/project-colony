extends SceneTree
## Lane charter-handover: what signing costs per sim tick in a citizens town (headless; cloud via
## tools/cloud_simbench_ab.sh, which runs it in the lane's base tree and in this one, alternating). Two copies of the
## Developed citizens town (seed SEED, Town Hall) run in step; one signs at PRE through Sandbox.charter (the console
## /charter path: in this lane it hands the town over; at the lane's base 20e4bb30 the command path refuses a citizens
## world, and this direct call starts econ households beside the families with no handover). Then both run DAYS game
## days, timed tick by tick in the same loop (alternating, so runner noise lands on both). Day 1 = the handover day.
## Prints "CITTICK day=D side=plain|chartered ticks=N avg_us=A worst_us=W" per day, the same with day=all, and
## "CITTICK end pop ...". Must run unchanged in both trees (only APIs that exist at 20e4bb30).
##   godot --headless --path . -s tools/cit_charter_tickcost.gd

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const Commands = preload("res://sim/commands.gd")

const SEED := 424242
const PRE := Defs.DAY_TICKS / 2
const DAYS := 3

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
	var why: String = Sandbox.charter(b)
	print("CITTICK signed chartered=%s why='%s' pop=%d tick=%d" % [str(Charter.chartered(b.colony)), why,
		b.colony.agents.size(), b.tick])
	var tot := [0, 0]
	var wall := [0, 0]
	for d in DAYS:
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
			print("CITTICK day=%d side=%s ticks=%d avg_us=%d worst_us=%d" % [d + 1, ["plain", "chartered"][k],
				Defs.DAY_TICKS, sum[k] / Defs.DAY_TICKS, worst[k]])
			tot[k] += sum[k]
			wall[k] = maxi(wall[k], worst[k])
	for k in 2:
		print("CITTICK day=all side=%s ticks=%d avg_us=%d worst_us=%d" % [["plain", "chartered"][k],
			DAYS * Defs.DAY_TICKS, tot[k] / (DAYS * Defs.DAY_TICKS), wall[k]])
	print("CITTICK end pop plain=%d chartered=%d firms=%d" % [a.colony.agents.size(), b.colony.agents.size(),
		_firms(b.colony)])
	quit()

## Handover firms in the chartered copy (-1 = this tree has no handover, i.e. the lane's base).
static func _firms(c) -> int:
	if c.econ == null or not c.econ.has_method("handover_firms"):
		return -1
	return c.econ.handover_firms().size()

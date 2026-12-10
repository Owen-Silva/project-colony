extends SceneTree
## Lane charter-perf: where a signed citizens town's extra tick cost goes (headless; cloud via tools/cloud_cit_charter_prof.sh).
## The same two towns as tools/cit_charter_tickcost.gd (seed 424242 Developed citizens town + Town Hall; one signs at
## PRE). Both run DAYS game days in step with Sim/Colony/HostColony profiling on, and per tick the parts are summed:
##   step   = whole Sim.step
##   cmd..  = Sim.prof slots 0..4 (commands, creatures refresh, hero, clock/weather, creatures/army)
##   colony = Colony.prof[3] (colony.step: agents in col_agents = Colony.prof[2])
##   host   = HostColony.prof[0] (cit_host.step = cit.step + _staff_step + _firm_sync)
##   cit    = host - (staff + firm sync)          staff_firm = cit.prof[8] (_staff_step + _firm_sync)
##   econ   = Sim.prof[5] - colony - host         (econ.tick + Sandbox.top_up; top_up runs on both sides)
##   rest   = Sim.prof[6] (explore, civs, trade, the 30-tick pass: families.step, orders...)
## Prints "CITPROF day=D side=S part=P avg_us=A worst_us=W" (A = sum / ticks, so the parts add up to step), plus
## "CITPROF econ_ticks side=S n=N" (ticks whose econ part > 100 us) and "CITPROF micro ..." lines timing
## handover_firms() and the firm-sync row loop on the signed town after the run (pure reads, no state change).
##   godot --headless --path . -s tools/cit_charter_prof.gd

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const TickCost = preload("res://tools/cit_charter_tickcost.gd")
const DE = preload("res://sim/econ/defs_econ.gd")

const PRE := Defs.DAY_TICKS / 2
const DAYS := 2
const PARTS := ["step", "cmd", "cre_refresh", "hero", "clock", "cre_army", "colony", "col_agents", "host", "cit",
	"staff_firm", "econ", "rest"]

func _clock() -> int:
	return Time.get_ticks_usec()

func _one(s, k: int, sums: Array, worst: Array, eticks: Array) -> void:
	for i in HostColony.prof.size():
		HostColony.prof[i] = 0
	var c = s.colony
	var sf0: int = int(c.cit.prof[8]) if c.cit != null else 0
	var t0 := Time.get_ticks_usec()
	s.step()
	var dt := Time.get_ticks_usec() - t0
	var sf: int = (int(c.cit.prof[8]) if c.cit != null else 0) - sf0
	var host: int = int(HostColony.prof[0])
	var col: int = int(Colony.prof[3])
	var econ: int = int(Sim.prof[5]) - col - host
	var v := [dt, Sim.prof[0], Sim.prof[1], Sim.prof[2], Sim.prof[3], Sim.prof[4], col, Colony.prof[2], host,
		host - sf, sf, econ, Sim.prof[6]]
	for p in PARTS.size():
		sums[k][p] += int(v[p])
		worst[k][p] = maxi(worst[k][p], int(v[p]))
	if econ > 100:
		eticks[k] += 1

func _initialize() -> void:
	var a = TickCost._town()
	var b = TickCost._town()
	while a.tick < PRE or a.tick % 750 != 5:
		a.step()
		b.step()
	var why: String = Sandbox.charter(b)
	print("CITPROF signed chartered=%s why='%s' pop=%d tick=%d" % [str(Charter.chartered(b.colony)), why,
		b.colony.agents.size(), b.tick])
	Sim.prof_on = true
	Colony.prof_on = true
	HostColony.prof_on = true
	HostColony.prof_clock = Callable(self, "_clock")
	for d in DAYS:
		var sums := [[], []]
		var worst := [[], []]
		for k in 2:
			sums[k].resize(PARTS.size())
			sums[k].fill(0)
			worst[k].resize(PARTS.size())
			worst[k].fill(0)
		var eticks := [0, 0]
		for i in Defs.DAY_TICKS:
			_one(a, 0, sums, worst, eticks)
			_one(b, 1, sums, worst, eticks)
		for k in 2:
			for p in PARTS.size():
				print("CITPROF day=%d side=%s part=%s avg_us=%.1f worst_us=%d" % [d + 1, ["plain", "chartered"][k],
					PARTS[p], float(sums[k][p]) / Defs.DAY_TICKS, worst[k][p]])
			print("CITPROF econ_ticks day=%d side=%s n=%d" % [d + 1, ["plain", "chartered"][k], eticks[k]])
	Sim.prof_on = false
	Colony.prof_on = false
	HostColony.prof_on = false
	_micro(b)
	print("CITPROF end pop plain=%d chartered=%d" % [a.colony.agents.size(), b.colony.agents.size()])
	quit()

## Pure-read timings on the signed town: handover_firms() and the firm-sync row loop without the shed/take calls.
func _micro(s) -> void:
	var c = s.colony
	var e = c.econ
	if e == null or not e.has_method("handover_firms"):
		print("CITPROF micro none")
		return
	const N := 2000
	var t0 := Time.get_ticks_usec()
	for i in N:
		e.handover_firms()
	var t1 := Time.get_ticks_usec()
	var mism := 0
	for i in N:
		for row in e.handover_firms():
			var bb = c.building(int(row[0]))
			if bb == null or not bb.done:
				continue
			var w := 0
			for k in DE.WORK_CLS:
				w += int(e.labor.workers_at(DE.ACC_FIRM + int(row[1]), k))
			var want: int = mini(int(Defs.bdef(bb.kind).get("cap", 0)), (w + HostColony.ECON_SCALE - 1) / HostColony.ECON_SCALE)
			if want != int(bb.workers):
				mism += 1
	var t2 := Time.get_ticks_usec()
	print("CITPROF micro handover_firms_us=%.1f firm_loop_us=%.1f rows=%d mismatched_rows=%d" % [
		float(t1 - t0) / N, float(t2 - t1) / N, e.handover_firms().size(), mism / N])
	var t3 := Time.get_ticks_usec()
	for i in N:
		c.cit_host._firm_sync()     # (after the run; with every count matched this changes nothing)
	print("CITPROF micro firm_sync_us=%.1f" % (float(Time.get_ticks_usec() - t3) / N))
	var idle := 0
	for ag in c.agents:
		if HostColony._firm_idle(ag):
			idle += 1
	print("CITPROF micro agents=%d firm_idle=%d" % [c.agents.size(), idle])

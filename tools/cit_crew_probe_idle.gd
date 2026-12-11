extends SceneTree
## Lane cit-idle probe: the crew test's default-pay run (seed 1, 3 places at 5 meals from minute 1), printing every
## crew change with the leaving member's family notes, and the pay days. Headless.
##   godot --headless --path . -s tools/cit_crew_probe_idle.gd -- --pay=5 --min=11

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

func _init() -> void:
	var pay := DC.CREW_PAY_DEFAULT
	var minutes := 11
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--pay="):
			pay = int(a.substr(6))
		elif a.begins_with("--min="):
			minutes = int(a.substr(6))
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(1)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	s.enqueue({"type": "cit_crew", "tick": 0, "slots": 0, "pay": DC.CREW_PAY_DEFAULT})
	s.enqueue({"type": "cit_crew", "tick": 1800, "slots": 3, "pay": pay})
	var end: int = minutes * 60 * Defs.TICK_RATE
	var prev := PackedInt32Array()
	while s.tick < end:
		var cit = s.colony.cit
		var pd0: int = cit.gov.pay_day
		s.step()
		if cit.gov.pay_day != pd0:
			print("PROBE t=%d payday %d crew %s" % [s.tick, cit.gov.pay_day, Array(cit.crew_ids())])
		var now: PackedInt32Array = cit.crew_ids()
		if now != prev:
			for aid in prev:
				if not now.has(aid):
					var hid: int = cit.household_of(aid)
					var q: PackedStringArray = cit.hh.reasons[hid]
					var tail := []
					for i in range(maxi(0, q.size() - 3), q.size()):
						tail.append(q[i])
					var ag = s.colony.agent(aid)
					print("PROBE t=%d left #%d hh %d job %s jt %s | %s" % [s.tick, aid, hid,
						ag.get("job", -1) if ag != null else -9, ag.get("jt", -1) if ag != null else -9, " || ".join(tail)])
			for aid in now:
				if not prev.has(aid):
					print("PROBE t=%d joined #%d hh %d" % [s.tick, aid, cit.household_of(aid)])
			prev = now.duplicate()
	print("PROBE end crew %s hash %d" % [Array(prev), s.state_hash()])
	quit()

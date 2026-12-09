extends SceneTree
## Lane cit-sbx: the sandbox worlds on the real Sim, using only what main also has when --cit=0 (Sim.new_game,
## Sandbox.setup_new, Sim.step, Sim.state_hash), so one runner times main and this lane with the same file
## (tools/cloud_sbx_ab.sh copies it into the main clone). Per seed and start: Sim.step mean / p99 / worst usec over
## MINUTES game minutes, the state hash at every quarter and at the end ("q" + "hash": flag off must be byte-identical
## to main). --cit=1 (this lane only) also prints the citizens town: households, owners, the ledger at tick 0 and at
## the end, missed meals, deaths; --charter=1 then signs the charter after the run and runs CHARTER_MIN more minutes
## (the "what happens if a citizens town charters" probe).
##   godot --headless --path . -s tools/sbx_ab.gd -- [--seeds=1-3] [--minutes=5] [--cit=0] [--start=town|empty]
##     [--charter=0] [--tag=x]
const Defs = preload("res://sim/defs.gd")
const SimScript = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")

const CHARTER_MIN := 2

var opt := {"seeds": "1-3", "minutes": 5, "cit": 0, "start": "town", "charter": 0, "tag": "x"}

func _init() -> void:
	for s in OS.get_cmdline_user_args():
		var kv := s.trim_prefix("--").split("=", true, 1)
		if kv.size() == 2 and opt.has(kv[0]):
			opt[kv[0]] = kv[1] if kv[0] in ["seeds", "tag", "start"] else int(kv[1])
	var ab := String(opt.seeds).split("-")
	for sd in range(int(ab[0]), int(ab[ab.size() - 1]) + 1):
		SimScript.citizens_new_worlds = int(opt.cit) == 1
		var s = SimScript.new()
		s.new_game(sd)
		SimScript.citizens_new_worlds = false
		s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
		var b0 := Time.get_ticks_usec()
		Sandbox.setup_new(s, String(opt.start), true)
		var build_ms := (Time.get_ticks_usec() - b0) / 1000.0
		var c = s.colony
		var cit_on: bool = c.get("cit") != null
		var led0 := ""
		if cit_on:
			led0 = c.cit.check_ledger()
			print("SBX town seed=%d %s ledger0=%s" % [sd, _town(s), "ok" if led0 == "" else led0])
		var h0 := str(s.state_hash())
		var end: int = int(opt.minutes) * 60 * Defs.TICK_RATE
		var step := PackedInt64Array()
		step.resize(end)
		var q := PackedStringArray([h0])
		var led_bad := 0
		var led_first := ""
		for i in end:
			var t0 := Time.get_ticks_usec()
			s.step()
			step[i] = Time.get_ticks_usec() - t0
			if cit_on and i % Defs.TICK_RATE == 0:
				var w: String = c.cit.check_ledger()
				if w != "":
					led_bad += 1
					if led_first == "":
						led_first = "tick %d: %s" % [s.tick, w]
			if (i + 1) % maxi(1, end / 4) == 0 and i + 1 < end:
				q.append(str(s.state_hash()))
		print("SBX run tag=%s seed=%d start=%s cit=%d build_ms=%.1f %s hash=%s q=[%s] pop=%d" % [opt.tag, sd, opt.start,
			int(opt.cit), build_ms, _stats(step), str(s.state_hash()), ",".join(q), c.agents.size()])
		if cit_on:
			var st: Dictionary = c.cit.stats()
			print("SBX cit seed=%d ledger_bad_checks=%d first=%s %s stats=%s" % [sd, led_bad, led_first, _town(s), st])
			if int(opt.charter) == 1:
				_charter_probe(s)
	quit(0)

## Households, owners and hunger of a citizens town.
func _town(s) -> String:
	var c = s.colony
	var cit = c.cit
	var hids: PackedInt32Array = cit.household_ids()
	var priv := 0
	var pub := 0
	var bad := 0
	var homes := 0
	for b in c.buildings:
		var own := int(b.get("own", 0))
		if own > 0:
			priv += 1
			if not hids.has(own):
				bad += 1
		else:
			pub += 1
	for h in hids:
		if int(cit.card(h).get("home", 0)) > 0:
			homes += 1
	var hungry := 0
	for a in c.agents:
		if int(a.get("hun", 0)) > 0:
			hungry += 1
	var meals := 0
	var claims := 0
	for h in hids:
		for r in Defs.FOOD_EAT_ORDER:
			meals += int(cit.held(h, r))
		for r in Defs.RES_COUNT:
			claims += int(cit.held(h, r))
	return "households=%d people=%d private=%d public=%d bad_owner=%d housed_families=%d hungry_now=%d family_food=%d family_goods=%d crew=%d" % [
		hids.size(), c.agents.size(), priv, pub, bad, homes, hungry, meals, claims, cit.crew_ids().size()]

## What happens today when a citizens town signs the charter (console /charter: Sandbox.charter, no Town Hall gate).
func _charter_probe(s) -> void:
	var c = s.colony
	var why: String = Sandbox.charter(s, 0)
	print("SBX charter signed=%s why=%s econ=%s" % [why == "", why, c.econ != null])
	var bad := 0
	var first := ""
	var stock0: int = c.stock_total()
	for i in CHARTER_MIN * 60 * Defs.TICK_RATE:
		s.step()
		if i % Defs.TICK_RATE == 0 and c.cit != null:
			var w: String = c.cit.check_ledger()
			if w != "":
				bad += 1
				if first == "":
					first = "tick %d: %s" % [s.tick, w]
	var inv: Array = c.econ.check_invariants() if c.econ != null and c.econ.has_method("check_invariants") else []
	print("SBX charter after %d min: ledger_bad_checks=%d first=%s econ_invariants=%s stock %d -> %d pop=%d %s" % [
		CHARTER_MIN, bad, first, inv, stock0, c.stock_total(), c.agents.size(), _town(s)])

func _stats(v: PackedInt64Array) -> String:
	var n := v.size()
	if n == 0:
		return "mean=0 p99=0 worst=0"
	var sum := 0
	for x in v:
		sum += x
	var srt := v.duplicate()
	srt.sort()
	return "mean=%.1f p99=%d worst=%d" % [float(sum) / n, srt[mini(n - 1, n * 99 / 100)], srt[n - 1]]

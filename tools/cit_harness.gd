extends SceneTree
## CIT-BAL hands-off balance harness (plan `self-running-citizens.md` section 5, the gate for turning citizens on
## for new worlds). The real Sim with citizens on, default laws (Balanced), NO player input at all: the landing party
## of the difficulty (DefsCit.party) runs --minutes game minutes (default 60) on each seed x difficulty.
##   godot --headless --path . -s tools/cit_harness.gd -- [--seeds=1-10] [--diffs=0,1,2] [--minutes=60] [--cit=1]
## --diffs: 0 = Easy (Peaceful), 1 = Normal (Chill), 2 = Hard. --cit=0 runs the old world (citizens off; perf baseline).
## One "CITH ..." line per run (key=value). tools/cit_harness_verdict.py reads them and prints the HARNESS VERDICT.
## Rules (judged by the verdict script, not here):
##   R1 Easy/Normal: zero starvation deaths (the colony has no starvation death: hunger only slows work, so the line
##      also carries every death by cause, missed meals `miss` and the most people hungry at once `hmax`);
##   R2 every landing family has its own finished home by minute 20 (`housed`: the minute the last one moved in);
##   R3 Easy/Normal: population at the end above the landing party (`pop` > `party`);
##   R4 Hard: keeps at least half its people (2 * `pop` >= `party`).
## Perf columns: Sim.step usec mean / p99 / worst over three windows: landing (minute 0-1), minute 29-31, minute 59-60.
## CPU-heavy: run it through cloudtest (tools/cloud_cit_harness.sh), not by hand.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

const TICKS_MIN := Defs.TICK_RATE * 60
const SAMPLE := 30                   # people / hunger / homes sampled every second of game time

var opt := {"seeds": "1-10", "diffs": "0,1,2", "minutes": 60, "cit": 1}

func _init() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--") and arg.contains("="):
			var k := arg.substr(2, arg.find("=") - 2)
			var v := arg.substr(arg.find("=") + 1)
			opt[k] = int(v) if v.is_valid_int() and k != "seeds" and k != "diffs" else v
	for d in String(opt.diffs).split(","):
		for seed in _seeds(String(opt.seeds)):
			print(_line(_run(seed, int(d), int(opt.minutes), int(opt.cit) == 1)))
	quit(0)

static func _seeds(spec: String) -> Array:
	var out: Array = []
	for part in spec.split(","):
		if part.contains("-"):
			for s in range(int(part.get_slice("-", 0)), int(part.get_slice("-", 1)) + 1):
				out.append(s)
		elif part != "":
			out.append(int(part))
	return out

func _run(seed: int, diff: int, minutes: int, cit: bool) -> Dictionary:
	var was: bool = Sim.citizens_new_worlds
	Sim.citizens_new_worlds = cit
	var s = Sim.new()
	s.new_game(seed)
	Sim.citizens_new_worlds = was
	s.enqueue({"type": "difficulty", "tick": 0, "value": diff})
	var end: int = minutes * TICKS_MIN
	var dts := PackedInt32Array()
	dts.resize(end)
	var party: int = int(DC.party(diff)["people"]) if cit else Defs.START_COLONISTS
	var deaths := {}
	var last_ev := ""
	var hun := {}                    # agent id -> last seen missed-meal count
	var miss := 0
	var hmax := 0
	var landing_hids := PackedInt32Array()
	var housed_at := {}              # hid -> first sampled tick with its own finished home
	var fam_wait := {}               # later households: hid -> [founded tick, housed tick or -1]
	var ledger_bad := ""
	var pop_min := 1 << 30
	var i := 0
	while s.tick < end:
		var t0 := Time.get_ticks_usec()
		s.step()
		dts[i] = Time.get_ticks_usec() - t0
		i += 1
		var ev: Array = s.events
		if not ev.is_empty() and String(ev[-1]) != last_ev:
			var j := ev.size() - 1
			while j >= 0 and String(ev[j]) != last_ev:
				j -= 1
			for k in range(j + 1, ev.size()):
				var e := String(ev[k])
				if e.begins_with("A colonist died ("):
					var cause := e.get_slice("(", 1).get_slice(")", 0)
					deaths[cause] = int(deaths.get(cause, 0)) + 1
			last_ev = String(ev[-1])
		if s.tick % SAMPLE != 0:
			continue
		var c = s.colony
		pop_min = mini(pop_min, c.agents.size())
		var hn := 0
		for a in c.agents:
			var h := int(a.get("hun", 0))
			var p := int(hun.get(int(a.id), 0))
			if h > p:
				miss += h - p
			hun[int(a.id)] = h
			if h > 0:
				hn += 1
		hmax = maxi(hmax, hn)
		if c.cit == null:
			continue
		var hh = c.cit.hh
		if landing_hids.is_empty():
			landing_hids = c.cit.household_ids().duplicate()
		for hid in c.cit.household_ids():
			var home := int(hh.home[hid])
			var b = c.building(home) if home > 0 else null
			var in_home: bool = b != null and b.done
			if landing_hids.has(hid):
				if in_home and not housed_at.has(hid):
					housed_at[hid] = s.tick
			elif not fam_wait.has(hid):
				fam_wait[hid] = [int(hh.founded[hid]), s.tick if in_home else -1]
			elif in_home and int(fam_wait[hid][1]) < 0:
				fam_wait[hid][1] = s.tick
		if s.tick % 300 == 0 and ledger_bad == "":
			var le: String = c.cit.check_ledger()
			if le != "":
				ledger_bad = "t%d:%s" % [s.tick, le.replace(" ", "_")]
	var c = s.colony
	var housed := -1                 # minute the last landing family had its own home; 999 = some never did
	if c.cit != null:
		for hid in landing_hids:
			if not c.cit.hh.is_alive(hid):
				continue
			if not housed_at.has(hid):
				housed = 999
				break
			housed = maxi(housed, int(housed_at[hid]))
		if housed >= 0 and housed != 999:
			housed = (housed + TICKS_MIN - 1) / TICKS_MIN
	var wait_max := 0                # later families: longest wait for a home, minutes (still waiting: to the end)
	var wait_open := 0
	for hid in fam_wait:
		var w: Array = fam_wait[hid]
		var stop: int = int(w[1]) if int(w[1]) >= 0 else end
		if int(w[1]) < 0:
			wait_open += 1
		wait_max = maxi(wait_max, (stop - int(w[0])) / TICKS_MIN)
	var homes := 0
	var fam_farms := 0
	var pub_built := 0
	for b in c.buildings:
		if not b.done:
			continue
		if int(b.get("own", 0)) > 0:
			if DC.is_home(b.kind):
				homes += 1
			elif b.kind == "farm" or b.kind == "forager":
				fam_farms += 1
		else:
			pub_built += 1
	var food := 0
	for r in Defs.FOOD_EAT_ORDER:
		food += int(c.stock[r])
	var hungry_end := 0
	for a in c.agents:
		if int(a.get("hun", 0)) > 0:
			hungry_end += 1
	var st: Dictionary = c.cit.stats() if c.cit != null else {}
	var r := {"seed": seed, "diff": diff, "cit": 1 if cit else 0, "party": party, "pop": c.agents.size(),
		"pop_min": pop_min, "deaths": deaths, "miss": miss, "hmax": hmax, "hungry_end": hungry_end, "food": food,
		"housed": housed, "fams": c.cit.household_ids().size() if c.cit != null else 0, "fam_wait": wait_max,
		"fam_open": wait_open, "homes": homes, "fam_food": fam_farms, "pub_built": pub_built,
		"births": int(st.get("births", 0)), "arrivals": int(st.get("arrivals", 0)), "ledger": ledger_bad,
		"hash": s.state_hash()}
	for w in [["land", 0, TICKS_MIN], ["m30", 29 * TICKS_MIN, 31 * TICKS_MIN], ["m60", end - TICKS_MIN, end]]:
		var lo: int = clampi(int(w[1]), 0, end)
		var hi: int = clampi(int(w[2]), lo, end)
		var part := dts.slice(lo, hi)
		part.sort()
		var sum := 0
		for v in part:
			sum += v
		var n: int = maxi(1, part.size())
		r["us_" + String(w[0])] = "%d/%d/%d" % [sum / n, part[mini(part.size() - 1, part.size() * 99 / 100)] if part.size() > 0 else 0,
			part[-1] if part.size() > 0 else 0]
	return r

static func _line(r: Dictionary) -> String:
	var parts: Array = ["CITH"]
	for k in r:
		var v = r[k]
		if typeof(v) == TYPE_DICTIONARY:
			var ds: Array = []
			for kk in v:
				ds.append("%s:%d" % [String(kk).replace(" ", "_"), int(v[kk])])
			v = ",".join(ds) if not ds.is_empty() else "none"
		parts.append("%s=%s" % [k, str(v)])
	return " ".join(parts)

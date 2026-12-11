extends SceneTree
## Lane v021-edminister before/after probe (cloud: tools/qa/cloud_edminister.sh). CPU-heavy: cloud only.
##   godot --headless --path . -s tools/qa/edminister_probe.gd -- [--days=8] [--seed=43]
## The test's chartered town (tests/test_edminister.gd _town: Chill citizens town, 12 families, 9 school-age
## children, wage jobs on, Town Hall + charter signed), the treasury topped up the same way in both runs
## (_fund: six schools' price moved from the households), then --days game days at the real build speed (no
## debug_complete: the normal builders build what is ordered), twice: WITHOUT an Education minister and WITH one
## (the first candidate, hired right after the charter). Prints per day and per run:
##   EDPROBE <run> day=N schools=<town schools done> sites=<open school sites> seats=<free> waiting=<children with
##     no seat> seated=<children in school> staff=<teachers> spend=<treasury paid for schools> gov=<treasury>
## and a closing "EDPROBE <run> SUMMARY ..." line (orders, first build day, the day the school opened, hash).

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const OF = preload("res://sim/econ/officials.gd")
const TE = preload("res://tests/test_edminister.gd")

func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % name):
			return a.substr(name.length() + 3)
	return def

func _initialize() -> void:
	var days := _arg("days", "8").to_int()
	var sd := _arg("seed", str(TE.SEED)).to_int()
	for with_min in [false, true]:
		_run(sd, days, with_min)
	print("EDPROBE done")
	quit()

func _row(s, run: String, day: int, spend: int) -> Dictionary:
	var c = s.colony
	var e = c.econ
	var done := 0
	var sites := 0
	var staff := 0
	for b in c.buildings:
		if String(b.kind) != "school" or int(b.get("own", 0)) != 0:
			continue
		if bool(b.done):
			done += 1
			staff += int(c.cit.schools.staff_of(int(b.id)))
		else:
			sites += 1
	var rep: PackedInt64Array = c.cit.schools.seat_report(c.cit)
	print("EDPROBE %s day=%d schools=%d sites=%d seats=%d waiting=%d seated=%d staff=%d spend=%d gov=%d tick=%d" % [run, day,
		done, sites, int(rep[2]), maxi(0, int(rep[0]) - int(rep[1])), int(rep[1]), staff, spend,
		e.ledger.bal(DE.ACC_GOV), s.tick])
	return {"done": done, "seated": int(rep[1])}

func _spend(e) -> int:
	var n := 0
	for x in e.officials.record[OF.R_EDU]:
		if int(x[1]) == OF.EDU_BUILD or int(x[1]) == OF.EDU_BUILD_UNI:
			n += int(x[5])
	return n

func _run(sd: int, days: int, with_min: bool) -> void:
	var run := "with" if with_min else "without"
	var t0 := Time.get_ticks_msec()
	var s = TE._town(sd)
	var c = s.colony
	var e = c.econ
	if e == null:
		print("EDPROBE %s SUMMARY no econ (charter failed)" % run)
		return
	TE._fund(e)
	if with_min:
		var cands: Array = e.officials.candidates(OF.R_EDU)
		if not cands.is_empty():
			TE._send(s, CE.hire_official(s.tick, "education", int(cands[0].cand)))
		print("EDPROBE %s hired=%s name=%s" % [run, str(e.officials.filled(OF.R_EDU)), e.officials.official_name(OF.R_EDU)])
	var first_order := -1
	var opened := -1
	var seated_max := 0
	_row(s, run, 0, _spend(e))
	for d in range(1, days + 1):
		var stop: int = s.tick + Defs.DAY_TICKS
		while s.tick < stop:
			s.step()
			if first_order < 0 and _spend(e) > 0:
				first_order = s.tick
		var r := _row(s, run, d, _spend(e))
		if opened < 0 and int(r.done) > 0:
			opened = d
		seated_max = maxi(seated_max, int(r.seated))
	var orders := 0
	for x in e.officials.record[OF.R_EDU]:
		if int(x[1]) == OF.EDU_BUILD or int(x[1]) == OF.EDU_BUILD_UNI:
			orders += 1
	var news: Array = []
	for n in e.news.headlines(60):
		if int(n.kind) == DE.NewsKind.SCHOOL_ORDERED:
			news.append(int(n.h))
	print("EDPROBE %s SUMMARY days=%d orders=%d first_order_tick=%d opened_day=%d seated_max=%d spend=%d news_ordered_h=%s hash=%d ms=%d" % [
		run, days, orders, first_order, opened, seated_max, _spend(e), news, s.state_hash(), Time.get_ticks_msec() - t0])

extends SceneTree
## Lane v021-bankprobe (2026-12-11): DIAGNOSE ONLY, reads the sim and changes nothing in it. A chartered Developed
## city (DevCity.setup_new, v0.2.1 jobs on, Chill), stepped with real Sim.step ticks for --days game days; at
## --fire (game day offset, at --frac of that day, i.e. at night) it sends the command Fire all sends
## ({"type":"cit_crew","slots":0,"pay":unchanged}, ui/gov_screen.gd _send_crew(0, -1)) and keeps printing.
##   godot --headless --path . -s tools/qa/probe_bank.gd -- [--seed=4242] [--days=16] [--fire=6] [--frac=85] [--drain=9]
## --drain: at that day's econ day close the PROBE moves the treasury's cash to the outside world (keeps half a day's
## public payroll), so the state must borrow from then on (bonds, interest, repay); -1 = off.
## Prints BANKPROBE lines: SETUP, ROW (public job rows), DAY (one per game day at sunrise), ECON (one per econ day
## close), FIRE, CREWTICK (town crew size changes after the fire), GONE (colonists removed), EVENT, SUMMARY, NEVER.
## CPU-heavy: cloud only (tools/qa/probe_bank.sh).

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DevCity = preload("res://sim/dev_city.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

const TAGS := ["LEND", "REPAY", "WRITE_OFF", "INTEREST_LOAN", "INTEREST_DEP", "DIVIDEND", "WAGE_PUBLIC",
	"OFFICIAL_SALARY", "BENEFIT", "SALE_GOV", "CONTRACT_PAY", "SUBSIDY", "STATE_BUY", "TAX_INCOME", "TAX_PROFIT",
	"TAX_SALES", "TAX_LAND", "STATE_SALE", "WAGE"]

var s
var c
var e
var cit
var tot := {}          # tag -> summed PER_PREV_DAY flow over the run
var cnt := {}          # tag -> econ days it was non-zero
var gov_lend := 0
var gov_repay := 0
var gov_int_paid := 0
var firm_int := 0
var rate_moves := 0
var cond_moves := 0
var wo_gov0 := 0
var restr0 := 0
var drain := -1
var drained := false
var start_day := 0

func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % name):
			return a.substr(name.length() + 3)
	return def

func _k(v: int) -> String:
	return "%.1f" % (v / 1000.0)     # mills -> money units

func _tag(n: String) -> int:
	return int(DE.Tag.get(n, -1))

func _posts() -> Array:
	# [camp crew posts (rows with sector < 0), all posts] per class summed over WORK_CLS
	var crew := 0
	var all := 0
	for row in e.gov.pub_jobs:
		var p: int = int(row[2]) + int(row[3]) + int(row[4])
		all += p
		if int(row[1]) < 0:
			crew += p
	return [crew, all]

func _pub_heads() -> int:
	var n := 0
	for k in DE.WORK_CLS:
		n += int(e.labor.workers_at(DE.ACC_GOV, k))
	return n

func _pub_food() -> int:
	var f := 0
	for r in Defs.FOOD_EAT_ORDER:
		f += int(cit.public_stock(r))
	return f

func _crew_mix() -> String:
	# what the town crew members are doing now: at a building (public / firm), task kind, or nothing
	var by := {}
	var ids: PackedInt32Array = cit.crew_ids()
	var idset := {}
	for aid in ids:
		idset[int(aid)] = true
	for a in c.agents:
		if not idset.has(int(a.id)):
			continue
		var key := ""
		if int(a.b) != 0:
			var b = c.building(int(a.b))
			key = "bld_pub" if b != null and int(b.get("own", 0)) == 0 else "bld_own"
		else:
			var t: Dictionary = a.get("task", {})
			key = "task_" + str(t.get("k", "none")) if not t.is_empty() else "idle"
		if int(a.get("job", 0)) != DC.Job.CREW:
			key += "(job%d)" % int(a.get("job", 0))
		by[key] = int(by.get(key, 0)) + 1
	var out := PackedStringArray()
	for k in by:
		out.append("%s=%d" % [k, by[k]])
	out.sort()
	return ",".join(out)

func _initialize() -> void:
	var sd := _arg("seed", "4242").to_int()
	var days := _arg("days", "16").to_int()
	var fire := _arg("fire", "6").to_int()
	var frac := _arg("frac", "85").to_int()
	drain = _arg("drain", "9").to_int()
	var t0 := Time.get_ticks_msec()
	HostColony.jobs_new_worlds = true
	Sim.citizens_new_worlds = true
	s = Sim.new()
	s.new_game(sd)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	var r: Dictionary = DevCity.setup_new(s)
	c = s.colony
	e = c.econ
	cit = c.cit
	if e == null or cit == null:
		print("BANKPROBE ERROR no econ or no citizens: %s" % str(r.get("charter", "")))
		quit(1)
		return
	var pp: Array = _posts()
	print("BANKPROBE SETUP seed=%d setup_ms=%d charter=%s cit_chartered=%s econ_chartered=%s jobs_on=%s tick=%d day=%d econ_h=%d pop=%d hh=%d" % [
		sd, Time.get_ticks_msec() - t0, str(r.get("charter", "")).left(60), str(cit.chartered), str(e.chartered()),
		str(cit.jobs_on), s.tick, s.day, e.h, c.agents.size(), cit.hh.count()])
	print("BANKPROBE SETUP crew=%d crew_slots=%d crew_pay=%d crew_set=%s crew_places=%d bank_places=%d camp_posts=%d all_posts=%d pub_heads=%d pub_wage=%s" % [
		cit.crew_ids().size(), cit.gov.crew_slots, cit.gov.crew_pay, str(cit.gov.crew_set), cit.crew_places(),
		c.cit_host.bank_places(), pp[0], pp[1], _pub_heads(), str(Array(e.gov.pub_wage))])
	for row in e.gov.pub_jobs:
		print("BANKPROBE ROW bldg=%d sector=%d lab=%d skl=%d pro=%d" % [int(row[0]), int(row[1]), int(row[2]), int(row[3]), int(row[4])])
	start_day = s.day
	var end_day: int = s.day + days
	var fire_day: int = s.day + fire
	var fired := false
	var fire_tick := -1
	var last_crew: int = cit.crew_ids().size()
	var last_day: int = s.day
	var last_eday: int = e.h / DE.HOURS_PER_DAY
	var last_rate: int = e.bank.rate
	var last_cond: int = e.bank.credit_cond
	wo_gov0 = e.bank.gov_wo_total
	restr0 = e.gov.restructures
	var ids := {}
	for a in c.agents:
		ids[int(a.id)] = true
	var deaths0: int = c.families.deaths_year if c.families != null else 0
	var ev_seen: String = c.events[c.events.size() - 1] if c.events.size() > 0 else ""
	var tday := Time.get_ticks_msec()
	_day_line(fired)
	while s.day < end_day:
		var pre_crew: int = cit.crew_ids().size()
		var pre_pay: int = int(cit.gov.crew_pay)
		var pre_food: int = _pub_food()
		var pre_cday: int = s.day
		var pre_bor: int = e.gov.borrowed_y
		var pre_rep: int = e.gov.repaid_y
		var pre_restr: int = e.gov.restructures
		var pre_ids: PackedInt32Array = cit.crew_ids().duplicate()
		var pre_payday: int = int(cit.gov.pay_day)
		s.step()
		# government borrowing / repaying (year counters roll at the year end: then the new value is the delta)
		var db: int = e.gov.borrowed_y - pre_bor if e.gov.borrowed_y >= pre_bor else e.gov.borrowed_y
		var dr: int = e.gov.repaid_y - pre_rep if e.gov.repaid_y >= pre_rep else e.gov.repaid_y
		gov_lend += db
		gov_repay += dr
		if e.gov.restructures != pre_restr:
			print("BANKPROBE RESTRUCTURE h=%d n=%d" % [e.h, e.gov.restructures])
		if e.bank.rate != last_rate:
			rate_moves += 1
			print("BANKPROBE RATE h=%d %d -> %d bp" % [e.h, last_rate, e.bank.rate])
			last_rate = e.bank.rate
		if e.bank.credit_cond != last_cond:
			cond_moves += 1
			last_cond = e.bank.credit_cond
		# crew pay: the tick on which gov.pay_crew actually ran (its pay_day moved), not the calendar day change
		if int(cit.gov.pay_day) != pre_payday:
			print("BANKPROBE PAY day=%d day_time=%d pre_cday=%d crew_before=%d pay=%d meals_due=%d pub_food %d -> %d (drop %d)" % [
				s.day, s.day_time, pre_cday, pre_crew, pre_pay, pre_crew * pre_pay, pre_food, _pub_food(), pre_food - _pub_food()])
		# fire all at night of fire_day
		if not fired and s.day == fire_day and s.day_time >= Defs.DAY_TICKS * frac / 100:
			fired = true
			fire_tick = s.tick
			var pay: int = int(cit.gov.crew_pay)
			s.enqueue({"type": "cit_crew", "tick": s.tick, "slots": 0, "pay": pay})
			var pp2: Array = _posts()
			print("BANKPROBE FIRE tick=%d day=%d day_time=%d crew=%d crew_slots=%d pay=%d crew_places=%d camp_posts=%d pub_heads=%d mix=%s" % [
				s.tick, s.day, s.day_time, cit.crew_ids().size(), cit.gov.crew_slots, pay, cit.crew_places(), pp2[0],
				_pub_heads(), _crew_mix()])
		var cn: int = cit.crew_ids().size()
		if cn != last_crew:
			if fired:
				print("BANKPROBE CREWTICK tick=+%d day=%d day_time=%d crew %d -> %d slots=%d places=%d" % [
					s.tick - fire_tick, s.day, s.day_time, last_crew, cn, cit.gov.crew_slots, cit.crew_places()])
			last_crew = cn
		# colonists removed (deaths, soldiers, couriers)
		if c.agents.size() < ids.size():
			var now := {}
			for a in c.agents:
				now[int(a.id)] = true
			for id in ids:
				if not now.has(id):
					print("BANKPROBE GONE tick=%d day=%d aid=%d crew_member_before=%s" % [s.tick, s.day, int(id),
						str(pre_ids.has(int(id)))])
			ids = now
		elif c.agents.size() > ids.size():
			for a in c.agents:
				ids[int(a.id)] = true
		if c.events.size() > 0 and c.events[c.events.size() - 1] != ev_seen:
			var i: int = c.events.size() - 1
			var news := []
			while i >= 0 and c.events[i] != ev_seen:
				news.push_front(c.events[i])
				i -= 1
			for m in news:
				var ms := str(m)
				if ms.findn("die") >= 0 or ms.findn("dead") >= 0 or ms.findn("down") >= 0 or ms.findn("left") >= 0 \
						or ms.findn("leave") >= 0 or ms.findn("starv") >= 0 or ms.findn("hung") >= 0 or ms.findn("crew") >= 0:
					print("BANKPROBE EVENT day=%d %s" % [s.day, ms.left(160)])
			ev_seen = c.events[c.events.size() - 1]
		# econ day close
		var eday: int = e.h / DE.HOURS_PER_DAY
		if eday != last_eday:
			last_eday = eday
			_econ_line(eday)
			if drain >= 0 and not drained and s.day >= start_day + drain:
				# PROBE-ONLY intervention (no sim file changed): move the treasury's cash out (to the outside world,
				# tag MISC) down to DRAIN_LEFT of one day's public payroll, so the next bills must be borrowed.
				drained = true
				var lg = e.ledger
				var keep: int = int(e.gov.public_payroll_day()) / 2
				var amt: int = maxi(0, int(lg.bal(DE.ACC_GOV)) - keep)
				lg.transfer(DE.ACC_GOV, DE.ACC_FOREIGN, amt, DE.Tag.MISC, 0)
				print("BANKPROBE DRAIN eday=%d day=%d moved=%s left=%s payroll_day=%s credit_limit_gov=%s debt_gdp_bp=%d" % [
					eday, s.day, _k(amt), _k(lg.bal(DE.ACC_GOV)), _k(int(e.gov.public_payroll_day())),
					_k(int(e.bank.credit_limit(DE.ACC_GOV))), int(e.bank.debt_gdp_bp())])
		if s.day != last_day:
			last_day = s.day
			print("BANKPROBE MS day=%d ms=%d" % [s.day, Time.get_ticks_msec() - tday])
			tday = Time.get_ticks_msec()
			_day_line(fired)
	_summary(deaths0)
	HostColony.jobs_new_worlds = false
	quit(0)

func _day_line(fired: bool) -> void:
	var pp: Array = _posts()
	var hungry := 0
	var down := 0
	for a in c.agents:
		hungry += int(int(a.get("hun", 0)) > 0)
		down += int(bool(a.get("down", false)))
	print("BANKPROBE DAY day=%d fired=%s pop=%d hh=%d hungry=%d down=%d crew=%d slots=%d pay=%d set=%s places=%d bank_places=%d pub_food=%d camp_posts=%d all_posts=%d pub_heads=%d mix=%s" % [
		s.day, str(fired), c.agents.size(), cit.hh.count(), hungry, down, cit.crew_ids().size(), cit.gov.crew_slots,
		cit.gov.crew_pay, str(cit.gov.crew_set), cit.crew_places(), c.cit_host.bank_places(), _pub_food(), pp[0], pp[1],
		_pub_heads(), _crew_mix()])

func _econ_line(eday: int) -> void:
	var lg = e.ledger
	var f := {}
	for n in TAGS:
		var t := _tag(n)
		var v: int = lg.flow(t, DE.PER_PREV_DAY) if t >= 0 else 0
		f[n] = v
		tot[n] = int(tot.get(n, 0)) + v
		if v != 0:
			cnt[n] = int(cnt.get(n, 0)) + 1
	var rev: int = int(f["TAX_INCOME"]) + int(f["TAX_PROFIT"]) + int(f["TAX_SALES"]) + int(f["TAX_LAND"]) + int(f["STATE_SALE"])
	var spend := 0
	for n in ["WAGE_PUBLIC", "OFFICIAL_SALARY", "BENEFIT", "SALE_GOV", "CONTRACT_PAY", "SUBSIDY", "STATE_BUY"]:
		spend += int(f[n])
	var nfd := 0
	for acct in range(DE.ACC_FIRM, lg._loan.size()):
		if lg.loan(acct) > 0:
			nfd += 1
	var b: Dictionary = e.gov.budget()
	var kv := PackedStringArray()
	kv.append("eday=%d h=%d" % [eday, e.h])
	kv.append("gov_cash=" + _k(lg.bal(DE.ACC_GOV)))
	kv.append("gov_debt=" + _k(lg.loan(DE.ACC_GOV)))
	kv.append("rev=" + _k(rev))
	kv.append("spend=" + _k(spend))
	for n in TAGS:
		kv.append("%s=%s" % [String(n).to_lower(), _k(int(f[n]))])
	kv.append("gov_int_due_d=" + _k(e.bank.gov_interest_due()))
	kv.append("owed_i=" + _k(e.gov.owed_i))
	kv.append("int_due_q=" + _k(e.gov.int_due_q))
	kv.append("borrowed_y=" + _k(e.gov.borrowed_y))
	kv.append("repaid_y=" + _k(e.gov.repaid_y))
	kv.append("arrears=" + str(b.get("arrears", "")))
	kv.append("paid_bp=%d" % e.gov.paid_bp)
	# the budget strip (ui/econ/page_levers.gd) and the advisor (page_overview.gd budget_balance_y) both use
	# gov.budget(): PER_YEAR flows = this charter year SO FAR, labelled "a year"
	var ry := 0
	var sy := 0
	for k in b.rev:
		ry += int(b.rev[k])
	for k in b.spend:
		sy += int(b.spend[k])
	var iy := int(b.get("interest", 0))
	kv.append("ui_rev_ytd=" + _k(ry))
	kv.append("ui_spend_ytd=" + _k(sy))
	kv.append("ui_interest_y=" + _k(iy))
	kv.append("ui_balance_ytd=" + _k(ry - sy - iy))
	kv.append("day_of_year=%d" % ((e.h % DE.HOURS_PER_YEAR) / DE.HOURS_PER_DAY))
	kv.append("econ_pop=%d" % int(e.households.pop_total()))
	kv.append("host_pop=%d" % int(e.households.host_pop))
	kv.append("gdp_y=" + _k(e.indicator(DE.Ind.GDP_Y)))
	kv.append("gdp_growth_bp=%d" % e.indicator(DE.Ind.GDP_GROWTH_BP))
	kv.append("u_bp=%d" % int(e.indicator(DE.Ind.U_BP)))
	kv.append("migr=" + str(e.households.migration_terms()).replace(" ", ""))
	kv.append("sat=" + str(Array(e.households.sat)).replace(" ", ""))
	kv.append("money_I1=" + _k(lg.charter_total + lg.loans_total + lg.written_off_total))
	kv.append("money_supply=" + _k(lg.money_supply()))
	kv.append("cpi=%d infl_bp=%d" % [e.indicator(DE.Ind.CPI), e.indicator(DE.Ind.INFL_BP)])
	kv.append("rate=%d cond=%d" % [e.bank.rate, e.bank.credit_cond])
	kv.append("equity=" + _k(e.bank.equity()))
	kv.append("loans_firm=" + _k(e.bank.loans_firm()))
	kv.append("loans_gov=" + _k(e.bank.loans_gov()))
	kv.append("firms_in_debt=%d" % nfd)
	kv.append("lent_q=" + _k(e.bank.lent_q))
	kv.append("refused_q=" + _k(e.bank.refused_q))
	kv.append("int_q=" + _k(e.bank.int_q))
	kv.append("gov_wo=" + _k(e.bank.gov_wo_total))
	kv.append("restructures=%d" % e.gov.restructures)
	var pp: Array = _posts()
	kv.append("camp_posts=%d all_posts=%d pub_heads=%d town_crew=%d" % [pp[0], pp[1], _pub_heads(), cit.crew_ids().size()])
	print("BANKPROBE ECON " + " ".join(kv))

func _summary(deaths0: int) -> void:
	var parts := PackedStringArray()
	for n in TAGS:
		parts.append("%s=%s/%dd" % [n, _k(int(tot.get(n, 0))), int(cnt.get(n, 0))])
	print("BANKPROBE SUMMARY flows %s" % " ".join(parts))
	print("BANKPROBE SUMMARY gov_lend=%s gov_repay=%s rate_moves=%d cond_moves=%d gov_wo=%s restructures=%d deaths_year_delta=%d pop=%d crew=%d" % [
		_k(gov_lend), _k(gov_repay), rate_moves, cond_moves, _k(e.bank.gov_wo_total - wo_gov0), e.gov.restructures - restr0,
		(c.families.deaths_year - deaths0) if c.families != null else -1, c.agents.size(), cit.crew_ids().size()])
	var checks := {"bank_lend_any": int(cnt.get("LEND", 0)), "bank_repay_any": int(cnt.get("REPAY", 0)),
		"loan_interest": int(cnt.get("INTEREST_LOAN", 0)), "deposit_interest": int(cnt.get("INTEREST_DEP", 0)),
		"bank_dividend": int(cnt.get("DIVIDEND", 0)), "write_off": int(cnt.get("WRITE_OFF", 0)),
		"gov_borrow": 1 if gov_lend > 0 else 0, "gov_repay": 1 if gov_repay > 0 else 0, "rate_move": rate_moves,
		"credit_cond_move": cond_moves, "restructure": e.gov.restructures - restr0}
	for k in checks:
		if int(checks[k]) == 0:
			print("BANKPROBE NEVER %s" % k)
	print("BANKPROBE DONE")

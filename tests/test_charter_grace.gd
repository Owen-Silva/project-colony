extends RefCounted
## v0.2.4 merge-cd (lead decision b; Owen: "make sure when you sign the charter the transition to currency works
## properly"): at the charter each citizens family workplace becomes a firm whose level is never above its building's
## level on the map nor above what research has unlocked (econ_level_max). A firm that brought more workers than that
## level's posts keeps them all through its grace (econ.CHARTER_GRACE_D econ days, held longer while its expansion
## builds): no layoff wave at the charter. Meanwhile it may grow its family's building (the expansion scan, LV-C's
## grow gate). After the grace a firm still above its posts lets firms.TAPER_PER_DAY go a day (its losses while it
## carries them do not count towards mothballing it): no layoff wave when the grace ends either.
## The suite runs the short town (sign at half a day, one day on); the long one (the whole grace and two days past it)
## runs on cloud with COLONY_CIT_CHARTER=1.

const Defs = preload("res://sim/defs.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Levels = preload("res://sim/levels.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Firms = preload("res://sim/econ/firms.gd")
const CitT = preload("res://tests/test_citizens_charter.gd")

const SEED := 31
const HOUR := 750

## Signs the 20-family town at `pre` ticks, then runs `post` ticks, checking every econ hour. Returns the numbers.
static func _run(seed: int, pre: int, post: int) -> Dictionary:
	var s = CitT._town(seed)
	var c = s.colony
	if not Charter.hall_done(c):
		c.tech.unlock("civics")
		var hp: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
		var hid: int = c.place_checked(Charter.KIND, hp.x, hp.y)
		if hid != 0:
			c.debug_complete(hid)
	while s.tick < pre or s.tick % HOUR != 5:
		s.step()
	CitT._send(s, CE.charter(s.tick))
	var r := {"refused": "" if Charter.chartered(c) else CitT._last_event(s), "firms": 0, "over": 0, "lv_bad": [],
		"cap_bad": [], "drops": [], "want_drops": [], "grown": 0, "post_grace_ok": true,
		"over_rows": [], "w_gh": -1, "w_end": 0, "w0": 0, "day_drop": 0, "post_cut": 0, "post_cut_at": ""}
	var e = c.econ
	if e == null or not e.chartered():
		return r
	var fm = e.firms
	var rows: Array = e.cit_hand.get("rows", [])
	r.firms = rows.size()
	r.gh = int(e.cit_hand.get("gh", -1))
	r.h0 = int(e.h)
	var w0 := {}
	var lv0 := {}
	for row in rows:
		var fid := int(row[1])
		var w := CitT._firm_workers(e, fid)
		w0[fid] = w
		lv0[fid] = int(fm.level[fid])
		if w > int(fm.jobs_at(fm.kind[fid], fm.level[fid])):
			r.over += 1
			var b0 = c.building(int(row[0]))
			var kk := String(b0.kind) if b0 != null else "?"
			r.over_rows.append("fid %d %s w=%d posts=%d L%d bld L%d max %d cash %d" % [fid, kk, w,
				int(fm.jobs_at(fm.kind[fid], fm.level[fid])), int(fm.level[fid]), Levels.lv(b0) if b0 != null else -1,
				int(c.econ_level_max(kk)) if b0 != null else -1, int(e.ledger.bal(DE.ACC_FIRM + fid))])
			var si0 := int(fm.kind[fid])
			var l0 := int(fm.level[fid])
			var cx := maxi(1, int(e.construction.expansion_cost(String(DE.SECTORS[si0].kind), l0, l0 + 1)))
			var posts := []
			for lv in range(1, 8):
				posts.append(int(fm.jobs_at(si0, lv)))
			r.over_rows.append("   capex %d free %d plim %d gate %d site %d lvtop %d posts/lv %s" % [cx,
				maxi(0, int(e.ledger.bal(DE.ACC_FIRM + fid)) - int(fm.reserve(fid))), int(e.bank.project_limit(cx)),
				int(e.entry._grow_gate(e, fid, si0, l0)), int(fm.site(fid)), int(fm.s_lvmax[si0]), str(posts)])
	for fid in w0:
		r.w0 += int(w0[fid])
	var end: int = s.tick + post
	var last_h := -1
	var w_day := -1                  # charter staff at the last econ day's start (after the grace)
	var want_day := {}               # fid -> its posts at the last econ day's start (after the grace)
	while s.tick < end:
		s.step()
		if int(e.h) == last_h:
			continue
		last_h = int(e.h)
		var wsum := 0
		for row in rows:
			if fm.serial_of(int(row[1])) == int(row[3]):
				wsum += CitT._firm_workers(e, int(row[1]))
		if int(e.h) == r.gh - 1:
			r.w_gh = wsum
		r.w_end = wsum
		# After the grace, day over day: the town's charter staff, and each charter firm's posts (the taper: at most
		# firms.TAPER_PER_DAY posts cut a day, plus the people who quit on their own and are not replaced).
		if int(e.h) >= r.gh and int(e.h) % DE.HOURS_PER_DAY == 0:
			if w_day >= 0:
				r.day_drop = maxi(int(r.day_drop), w_day - wsum)
			w_day = wsum
			for row in rows:
				var f2 := int(row[1])
				if fm.serial_of(f2) != int(row[3]):
					continue
				var pw := 0
				for k in DE.WORK_CLS:
					pw += int(fm.want_c[f2 * DE.CLS_COUNT + k])
				if want_day.has(f2) and int(want_day[f2]) - pw > int(r.post_cut):
					r.post_cut = int(want_day[f2]) - pw
					r.post_cut_at = "h%d fid %d posts %d -> %d (staff %d)" % [e.h, f2, int(want_day[f2]), pw,
						CitT._firm_workers(e, f2)]
				want_day[f2] = pw
		for row in rows:
			var bid := int(row[0])
			var fid := int(row[1])
			if fm.serial_of(fid) != int(row[3]):
				continue                     # the firm closed (and its fid may be reused): no longer the family's
			var b = c.building(bid)
			var flv := int(fm.level[fid])
			if b != null and Levels.has_levels(String(b.kind)):
				var blv := Levels.lv(b)
				if flv > blv:
					r.lv_bad.append("h%d bid %d firm L%d > building L%d" % [e.h, bid, flv, blv])
				var mx := int(c.econ_level_max(String(b.kind)))
				# (a level the firm already had at the charter may only be above a max research later lowered: none)
				if flv > maxi(1, mx) and flv > int(lv0[fid]):
					r.cap_bad.append("h%d bid %d firm L%d > unlocked max %d" % [e.h, bid, flv, mx])
			if flv > int(lv0[fid]):
				r.grown += 1
			if int(e.h) < r.gh:
				var w := CitT._firm_workers(e, fid)
				if w < int(w0[fid]):
					r.drops.append("h%d fid %d workers %d < %d at the charter" % [e.h, fid, w, int(w0[fid])])
				var want := 0
				for k in DE.WORK_CLS:
					want += int(fm.want_c[fid * DE.CLS_COUNT + k])
				if want < int(w0[fid]):
					r.want_drops.append("h%d fid %d posts %d < %d at the charter" % [e.h, fid, want, int(w0[fid])])
	for row in rows:
		var f3 := int(row[1])
		if fm.serial_of(f3) == int(row[3]) and int(fm.proj[f3]) >= 0:
			var pj = e.construction._find(int(fm.proj[f3]))
			if pj != null:
				r.over_rows.append("   fid %d project %d %s work %d/%d h mats %d bp cell %d" % [f3, int(fm.proj[f3]),
					String(pj.state), int(pj.done_mh) / 1000, int(pj.work_h), int(pj.materials_bp), int(pj.cell)])
	r.over_rows.append("entry expanded %d; firm levels at the end %s" % [int(e.entry.expanded),
		str(rows.map(func(rw): return int(fm.level[int(rw[1])])))])
	r.over_rows.append("statuses at the end %s; staff %s" % [str(rows.map(func(rw): return int(fm.status[int(rw[1])]) if fm.serial_of(int(rw[1])) == int(rw[3]) else -9)),
		str(rows.map(func(rw): return CitT._firm_workers(e, int(rw[1])) if fm.serial_of(int(rw[1])) == int(rw[3]) else -9))])
	# The charter level itself (checked at the first hour above too): firm level <= building level, <= unlocked max.
	return r

func _check(t, r: Dictionary, tag: String) -> void:
	print("charter_grace %s: firms=%d overstaffed=%d grown_firm_hours=%d gh=%d h0=%d lv_bad=%d cap_bad=%d drops=%d want_drops=%d" % [
		tag, int(r.firms), int(r.over), int(r.grown), int(r.get("gh", -1)), int(r.get("h0", -1)), r.lv_bad.size(),
		r.cap_bad.size(), r.drops.size(), r.want_drops.size()])
	print("charter_grace %s: firm staff at the charter %d, at the grace's last hour %d, at the end %d" % [tag, int(r.w0),
		int(r.w_gh), int(r.w_end)])
	print("charter_grace %s: after the grace, most charter staff lost in one day %d; most posts one firm cut in a day %d %s" % [
		tag, int(r.day_drop), int(r.post_cut), String(r.post_cut_at)])
	for i in mini(20, r.over_rows.size()):
		print("  over: %s" % r.over_rows[i])
	for k in ["lv_bad", "cap_bad", "drops", "want_drops"]:
		for i in mini(4, r[k].size()):
			print("  %s: %s" % [k, r[k][i]])
	t.check(String(r.refused) == "", "%s: signed at the hall (refused '%s')" % [tag, r.refused])
	t.check(int(r.firms) > 0, "%s: the families' workplaces became firms (%d)" % [tag, int(r.firms)])
	t.check(int(r.get("gh", -1)) == int(r.get("h0", 0)) + Econ.CHARTER_GRACE_D * DE.HOURS_PER_DAY,
		"%s: the grace ends %d econ days after the charter" % [tag, Econ.CHARTER_GRACE_D])
	t.check(r.lv_bad.is_empty(), "%s: no charter firm above its building's level (%d)" % [tag, r.lv_bad.size()])
	t.check(r.cap_bad.is_empty(), "%s: no charter firm above the unlocked max (%d)" % [tag, r.cap_bad.size()])
	t.check(r.want_drops.is_empty(), "%s: no charter firm cuts its posts below its charter staff in the grace (%d)" % [tag, r.want_drops.size()])
	t.check(r.drops.is_empty(), "%s: no charter firm's staff drops in the grace (%d)" % [tag, r.drops.size()])
	# After it, no layoff wave: a firm above its posts lets TAPER_PER_DAY go a day (its posts may fall one more when
	# someone also quits that day), and the town's charter staff never loses a quarter of its people in one day (before
	# the taper the late town went 92 -> 16 in the day the grace ended).
	t.check(int(r.post_cut) <= Firms.TAPER_PER_DAY + 1, "%s: after the grace no charter firm cuts more than %d posts in a day (%d: %s)" % [
		tag, Firms.TAPER_PER_DAY + 1, int(r.post_cut), String(r.post_cut_at)])
	t.check(int(r.day_drop) * 4 <= maxi(4, int(r.w_gh)), "%s: after the grace the charter staff never loses a quarter in one day (%d of %d)" % [
		tag, int(r.day_drop), int(r.w_gh)])

func test_charter_grace_short(t) -> void:
	_check(t, _run(SEED, Defs.DAY_TICKS / 2, Defs.DAY_TICKS), "short")

## The whole grace and two days past it. Cloud only (COLONY_CIT_CHARTER=1).
func test_charter_grace_long(t) -> void:
	if OS.get_environment("COLONY_CIT_CHARTER") != "1":
		print("SKIP test_charter_grace.gd:test_charter_grace_long (COLONY_CIT_CHARTER=1)")
		return
	_check(t, _run(SEED, Defs.DAY_TICKS / 2, (Econ.CHARTER_GRACE_D + 2) * Defs.DAY_TICKS), "long")

## Signed after three days of work (the families' farms hold 10 people on a level-1 building of 2 posts, as in
## real play) and run to five days past the grace. Cloud only (COLONY_CIT_CHARTER=1).
func test_charter_grace_late(t) -> void:
	if OS.get_environment("COLONY_CIT_CHARTER") != "1":
		print("SKIP test_charter_grace.gd:test_charter_grace_late (COLONY_CIT_CHARTER=1)")
		return
	_check(t, _run(SEED, 3 * Defs.DAY_TICKS, (Econ.CHARTER_GRACE_D + 5) * Defs.DAY_TICKS), "late")

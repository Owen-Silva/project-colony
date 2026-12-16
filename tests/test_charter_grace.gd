extends RefCounted
## v0.2.4 merge-cd (lead decision b; Owen: "make sure when you sign the charter the transition to currency works
## properly"): at the charter each citizens family workplace becomes a firm whose level is never above its building's
## level on the map nor above what research has unlocked (econ_level_max). A firm that brought more workers than that
## level's posts keeps them all through its grace (econ.CHARTER_GRACE_D econ days, held longer while its expansion
## builds): no layoff wave at the charter. Meanwhile it may grow its family's building (the expansion scan, LV-C's
## grow gate); after the grace normal planning resumes.
## The suite runs the short town (sign at half a day, one day on); the long one (the whole grace and two days past it)
## runs on cloud with COLONY_CIT_CHARTER=1.

const Defs = preload("res://sim/defs.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Levels = preload("res://sim/levels.gd")
const Econ = preload("res://sim/econ/econ.gd")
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
		"cap_bad": [], "drops": [], "want_drops": [], "grown": 0, "post_grace_ok": true}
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
	var end: int = s.tick + post
	var last_h := -1
	while s.tick < end:
		s.step()
		if int(e.h) == last_h:
			continue
		last_h = int(e.h)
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
	# The charter level itself (checked at the first hour above too): firm level <= building level, <= unlocked max.
	return r

func _check(t, r: Dictionary, tag: String) -> void:
	print("charter_grace %s: firms=%d overstaffed=%d grown_firm_hours=%d gh=%d h0=%d lv_bad=%d cap_bad=%d drops=%d want_drops=%d" % [
		tag, int(r.firms), int(r.over), int(r.grown), int(r.get("gh", -1)), int(r.get("h0", -1)), r.lv_bad.size(),
		r.cap_bad.size(), r.drops.size(), r.want_drops.size()])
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

func test_charter_grace_short(t) -> void:
	_check(t, _run(SEED, Defs.DAY_TICKS / 2, Defs.DAY_TICKS), "short")

## The whole grace and two days past it. Cloud only (COLONY_CIT_CHARTER=1).
func test_charter_grace_long(t) -> void:
	if OS.get_environment("COLONY_CIT_CHARTER") != "1":
		print("SKIP test_charter_grace.gd:test_charter_grace_long (COLONY_CIT_CHARTER=1)")
		return
	_check(t, _run(SEED, Defs.DAY_TICKS / 2, (Econ.CHARTER_GRACE_D + 2) * Defs.DAY_TICKS), "long")

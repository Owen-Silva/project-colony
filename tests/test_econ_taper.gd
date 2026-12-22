extends RefCounted
## Lane econ-levels: a big charter works above its posts once its grace is over lets a tenth of its staff go a day, like
## any other firm that sheds people, not one a day whatever its size. At one a day the gate town's works (62 people on
## 8 posts) borrowed the wages of the idle 54 until they all failed together a month after the charter. A family's
## firm of ten still lets one go a day (tests/test_charter_grace.gd runs that town).

const DE = preload("res://sim/econ/defs_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const Sim = preload("res://tools/econ_sim.gd")
const Firms = preload("res://sim/econ/firms.gd")

const SEED := 5        # not one of the seeds the cause was found on (1-4)
const POP := 2000
const BIG := 40        # staff of a works this test is about
const DAYS := 24       # the grace is CHARTER_GRACE_D = 9

static func _staff(e, fid: int) -> int:
	var w := 0
	for c in DE.WORK_CLS:
		w += e.labor.workers_at(DE.ACC_FIRM + fid, c)
	return w

static func _posts(e, fid: int) -> int:
	return int(e.firms.jobs_at(e.firms.kind[fid], e.firms.level[fid]))

func test_taper_is_a_share_of_the_staff(t) -> void:
	t.check(Firms.taper(3) == 1, "a small team lets one go a day")
	t.check(Firms.taper(19) == 1, "a team under 20 lets one go a day")
	t.check(Firms.taper(62) == 6, "a works of 62 lets six go a day, got %d" % Firms.taper(62))

func test_big_charter_works_reach_their_posts(t) -> void:
	var host = Host.new(SEED, POP)
	var e = Econ.new()
	e.debug_checks = false
	var inp: Dictionary = host.colony.econ_charter_input()
	Sim._cit_input(inp, POP)
	t.check(e.charter(inp, 0) == "", "charter refused")
	var fm = e.firms
	var big := {}                       # fid -> [serial, staff at the charter]
	for fid in fm.n:
		var w := _staff(e, fid)
		if w >= BIG and w > _posts(e, fid) * 2:
			big[fid] = [fm.serial_of(fid), w]
	t.check(big.size() >= 2, "the town should charter at least 2 overstaffed works, got %d" % big.size())
	var last := {}
	var worst := 0
	var grace_ok := true
	for d in DAYS:
		for hr in DE.HOURS_PER_DAY:
			e.hour(host)
			if hr == 0:
				host.public_day(e)
		for fid in big:
			if fm.serial_of(fid) != int(big[fid][0]):
				continue
			var w := _staff(e, fid)
			if d < Econ.CHARTER_GRACE_D - 1 and w * 10 < int(big[fid][1]) * 8:
				grace_ok = false
			if last.has(fid) and int(last[fid]) >= BIG:
				worst = maxi(worst, (int(last[fid]) - w) * 100 / int(last[fid]))
			last[fid] = w
	t.check(grace_ok, "a works lost over a fifth of its staff during the grace")
	t.check(worst <= 25, "a works lost %d %% of its staff in one day (a layoff wave)" % worst)
	for fid in big:
		var alive: bool = fm.serial_of(fid) == int(big[fid][0]) and fm.status[fid] != DE.FS_LIQUIDATING and fm.status[fid] != DE.FS_FREE
		t.check(alive, "works %d (%d people at the charter) failed" % [fid, big[fid][1]])
		if alive:
			t.check(_staff(e, fid) * 2 <= int(big[fid][1]), "works %d still pays %d of its %d people on %d posts %d days on" % [fid, _staff(e, fid), big[fid][1], _posts(e, fid), DAYS])

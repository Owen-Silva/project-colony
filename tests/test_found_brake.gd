extends RefCounted
## Lane firm-goods: the founding brake (entry.gd FOUND_BRAKE_D, off). Who is held back when it is asked with 30 days.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const SQ = preload("res://tests/test_site_queue.gd")      # its town and sites

var q := SQ.new()

func _held(e, kind: String, days: int = 30) -> bool:
	return e.entry._held(e, DE.sector(kind), [[DE.good_of_res(Defs.Res.PLANKS), 10]], days)

func test_foundbrake_who_waits(t) -> void:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	t.check(e.entry.FOUND_BRAKE_D == 0, "the brake is off")
	q._site(e, "shop", g, 300)
	e.market.supply_ema[g] = 0
	t.check(not _held(e, "shop"), "no supply known yet (the town's first day): nobody waits")
	e.market.supply_ema[g] = 10
	t.check(not _held(e, "shop"), "300 missing, 10 a day: just 30 days, nobody waits")
	q._site(e, "shop", g, 1)
	t.check(_held(e, "shop") and _held(e, "workshop") and _held(e, "farm"), "301 missing: the others wait")
	t.check(not _held(e, "sawmill") and not _held(e, "woodcutter"), "the makers of planks and of their logs do not")
	t.check(not _held(e, "housing"), "homes do not")
	t.check(not _held(e, "shop", 31), "31 days allowed: nobody waits")
	t.check(not e.entry._held(e, DE.sector("shop"), [], 30), "a site without materials never waits")
	t.check(e.entry._held(e, DE.sector("shop"), [[DE.good_of_res(Defs.Res.LOGS), 4], [g, 10]], 30), "what it needs most decides: planks")
	t.check(not e.entry._held(e, DE.sector("shop"), [[DE.good_of_res(Defs.Res.LOGS), 40], [g, 10]], 30), "what it needs most decides: logs")

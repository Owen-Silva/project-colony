extends RefCounted
## Lane site-finish: when a building good is short, the ONE oldest company site that has missed goods for WAIT_FIRST_D days
## and has the cash for them stands first in the line until it has them. Before, who missed the least always went first and
## a big site stood behind every smaller one that came later.

const DE = preload("res://sim/econ/defs_econ.gd")
const Con = preload("res://sim/econ/construction.gd")
const SQ = preload("res://tests/test_site_queue.gd")
const L3 = preload("res://tests/test_econ_l3.gd")
const R = preload("res://sim/defs.gd").Res
const OLD_H := Con.WAIT_FIRST_D * DE.HOURS_PER_DAY

var q := SQ.new()

func _age(e, pid: int, hours: int) -> void:
	e.construction._by_pid[pid].h0 = e.h - hours

func test_siteold_goes_first(t) -> void:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	var a := [q._site(e, "shop", g, 40), q._site(e, "shop", g, 10), q._site(e, "sawmill", g, 30)]
	_age(e, a[0], OLD_H)
	var pr := int(e.market.prices[g])
	q._offer(e, g, 45)
	q._round(e, a)
	t.check(q._has(e, a) == [40, 0, 5], "the old one has its 40, before the smaller one and the sawmill: %s" % str(q._has(e, a)))
	t.check(q._cash(e, a[0]) == (SQ.RICH - 40) * pr, "and paid for exactly 40: %d" % q._cash(e, a[0]))

func test_siteold_not_a_day_before(t) -> void:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	var a := [q._site(e, "shop", g, 40), q._site(e, "shop", g, 10)]
	_age(e, a[0], OLD_H - 1)
	q._offer(e, g, 30)
	q._round(e, a)
	t.check(q._has(e, a) == [20, 10], "an hour too young: who misses the least goes first: %s" % str(q._has(e, a)))

func test_siteold_one_at_a_time(t) -> void:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	var a := [q._site(e, "shop", g, 30), q._site(e, "shop", g, 40), q._site(e, "shop", g, 10)]
	_age(e, a[0], OLD_H + 5)
	_age(e, a[1], OLD_H + 6)
	q._offer(e, g, 45)
	q._round(e, a)
	t.check(q._has(e, a) == [0, 40, 5], "only the older of two old ones goes first: %s" % str(q._has(e, a)))

func test_siteold_same_age(t) -> void:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	var a := [q._site(e, "shop", g, 40), q._site(e, "shop", g, 30)]
	for pid in a:
		_age(e, pid, OLD_H)
	t.check(e.construction._waits_longest() == a[0], "posted in the same hour: the lower number, not the last (%d of %s)" % [e.construction._waits_longest(), str(a)])

## Without the cash for all it misses it does not hold the place; the next one that can pay has it.
func test_siteold_without_cash(t) -> void:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	var a := [q._site(e, "shop", g, 40, 39), q._site(e, "shop", g, 30), q._site(e, "shop", g, 10)]
	_age(e, a[0], OLD_H + 9)
	_age(e, a[1], OLD_H)
	q._offer(e, g, 35)
	q._round(e, a)
	t.check(q._has(e, a) == [0, 30, 5], "cash for 39 of 40: the place goes to the next old one: %s" % str(q._has(e, a)))

## Once it has its goods the place is free again.
func test_siteold_then_the_next(t) -> void:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	var c = e.construction
	var a := [q._site(e, "shop", g, 20), q._site(e, "shop", g, 30), q._site(e, "shop", g, 10)]
	_age(e, a[0], OLD_H + 9)
	_age(e, a[1], OLD_H)
	t.check(c._waits_longest() == a[0], "first the oldest")
	q._offer(e, g, 20)
	q._round(e, a)
	t.check(q._has(e, a) == [20, 0, 0] and c._waits_longest() == a[1], "it has all: now the next old one (%s, %d)" % [str(q._has(e, a)), c._waits_longest()])
	q._offer(e, g, 30)
	q._round(e, a.slice(1))
	t.check(q._has(e, a) == [20, 30, 0] and c._waits_longest() == -1, "then nobody: %s, %d" % [str(q._has(e, a)), c._waits_longest()])

## The place holds for every good it misses.
func test_siteold_every_good(t) -> void:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	var g2: int = DE.good_of_res(R.CUT_STONE)
	var a := [q._site(e, "shop", g, 40), q._site(e, "shop", g2, 10)]
	e.construction._by_pid[a[0]].mats.append([g2, 40, 0, 0])
	_age(e, a[0], OLD_H)
	q._offer(e, g2, 30)
	q._round(e, a)
	var has2 := int(e.construction._by_pid[a[0]].mats[1][2])
	t.check(has2 == 30 and q._has(e, [a[1]]) == [0], "the stone too: %d and %s" % [has2, str(q._has(e, [a[1]]))])

func test_siteold_no_permit(t) -> void:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	var a := [q._site(e, "shop", g, 40), q._site(e, "shop", g, 30)]
	_age(e, a[0], OLD_H + 9)
	_age(e, a[1], OLD_H)
	e.construction._by_pid[a[0]].approved = false
	t.check(e.construction._waits_longest() == a[1], "a site without its permit does not hold the place: %d of %s" % [e.construction._waits_longest(), str(a)])

## A public site is not in the line, so it must not hold the place either.
func test_siteold_public(t) -> void:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	var pub: int = e.construction.post(DE.ACC_GOV, "house", -1, 100, [[g, 1]])
	var own := q._site(e, "shop", g, 30)
	_age(e, pub, OLD_H + 9)
	_age(e, own, OLD_H)
	t.check(int(e.ledger.bal(DE.ACC_GOV)) >= int(e.market.prices[g]) and bool(e.construction._by_pid[pub].approved), "setup: the town could pay, and may build")
	t.check(e.construction._waits_longest() == own, "the company's site: %d of %d, %d" % [e.construction._waits_longest(), pub, own])

## A few planks an hour, once unbroken and once saved and loaded between the clear (slot 2) and the taking in (slot 4).
func test_siteold_save_load(t) -> void:
	var runs: Array = []
	for reload: bool in [false, true]:
		var l3 = L3.new()
		var r: Array = l3._new_econ(7, 2000)
		var e = r[0]
		var g: int = DE.good_of_res(R.PLANKS)
		var a: Array = []
		for k in ["shop", "sawmill", "tavern", "shop"]:
			a.append(q._site(e, k, g, 200 - a.size() * 30, 2000))
		_age(e, a[0], OLD_H - 6)             # (its time comes on the way)
		var sel := DE.ACC_FIRM + int(e.firms.create("tavern", -1, SQ.OWN))
		for i in 36:
			q._offer(e, g, 4, sel)
			if reload and i % 2 == 1:
				for s in 4:
					e.run_next_slot(r[1])
				e = l3._reload(e)
				for s in 24:
					if int(e.phase_next) != 0:
						e.run_next_slot(r[1])
			else:
				e.hour(r[1])
		runs.append([e.state_hash(), q._has(e, a), e.canonical()])
	print("SITEQUEUE the oldest first, after 36 hours: %s" % str(runs[0][1]))
	t.check(int(runs[0][1][0]) > int(runs[0][1][1]) and int(runs[0][1][0]) < 200, "the old one is ahead of the sawmill, and still waits: %s" % str(runs[0][1]))
	t.check(runs[0][1] == runs[1][1] and runs[0][0] == runs[1][0] and runs[0][2] == runs[1][2], "saved and loaded on the way: the same run (%s and %s)" % [str(runs[0][1]), str(runs[1][1])])

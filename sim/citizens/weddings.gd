## Weddings after the charter (lane births, 12-24). Before the charter a household's review pairs it (citizens._pair);
## after it nobody reviews, so nobody married any more and every old town shrank (four towns of 80 days: 20 weddings
## before the charter, 0 after, couples 70 -> 36). This is the same event once a day for the whole town, at the sunrise
## after the crew's pay (citizens._step_chartered): one walk over the households, never one per household.
##
## Who: a grown-up under 84 (life stage 0) who is alone in the household, as citizens._single_adult asks; and one grown
## child of a full family home (three or more grown-ups in it: the youngest), when there is a home to go to.
## Order, lowest household ids first inside each: one with a home and one without; two with homes; two without.
## A pair keeps the bigger home; the other becomes a public home. A pair without one takes a free public home.
## Brothers and sisters, or a parent and his child, never pair (births-fix, citizens.kin): the next one does instead.
## At most one wedding a day for every 20 people begun, and as many moves into free homes.
##
## Integers only, no dice, no state of its own: everything it changes is in the households and buildings already.
extends RefCounted

const DC = preload("res://sim/citizens/defs_cit.gd")

const PER := 20               # one wedding a day for every PER people begun
const CHILD_ROOM := 3         # a pair's new home should have a bed for a child
const LOOK := 60              # homes looked at for a grown child in one day; a bigger town starts further on every day

## Returns [people, homes with three or more in them], for home_growth.gd: one walk over the households for both.
static func day(c) -> Array:
	c.host.cit_pass(true)
	var out: Array = _day(c)
	c.host.cit_pass(false)
	return out

static func _day(c) -> Array:
	var hh = c.hh
	var sorts: Array = _sort_out(hh)
	var with_home: PackedInt32Array = sorts[0]
	var without: PackedInt32Array = sorts[1]
	var big: PackedInt32Array = sorts[2]
	var bare: PackedInt32Array = sorts[3]
	var homeless: int = sorts[5]
	var limit: int = (int(sorts[4]) + PER - 1) / PER
	var said := PackedStringArray()
	var fam: PackedInt32Array = _todays(c, big).duplicate()
	var fi := 0                              # of those, looked at so far (their people are read only when one is needed)
	# 1. One with a home and one without: a single household first, then a grown child of a full home.
	var a := _next(c, with_home, 0)
	var b := _next(c, without, 0)
	# Whoever is passed over as a relative takes the place of the one chosen, and is asked again for the next pair.
	var over := PackedInt32Array()           # with a home, and only relatives to marry so far
	while a < with_home.size() and said.size() < limit:
		var h: int = with_home[a]
		var x: int = hh.members[h][0]
		var j := _other(c, without, b, x)
		if j < without.size():
			var h2: int = without[j]
			without[j] = without[b]
			said.append(_wed(c, h, h2))
			homeless -= 1
			b = _next(c, without, b + 1)
		else:
			fi = _next_full(c, fam, fi)
			j = _other_full(c, fam, fi, x)
			if j < fam.size():
				var kid: int = _grown_child(c, fam[j])
				fam[j] = fam[fi]
				said.append(_wed_child(c, h, kid))
				fi += 1
			elif b < without.size() or fi < fam.size():
				over.append(h)
			else:
				break
		a = _next(c, with_home, a + 1)
	if not over.is_empty():
		over.append_array(with_home.slice(a))
		with_home = over
		a = 0
	# 2. Two with homes.
	while a < with_home.size() and said.size() < limit:
		var a2 := _next(c, with_home, a + 1)
		if a2 >= with_home.size():
			break
		var j := _other(c, with_home, a2, hh.members[with_home[a]][0])
		if j >= with_home.size():
			a = a2                           # the others are all relatives of this one
			continue
		var h2: int = with_home[j]
		with_home[j] = with_home[a2]
		said.append(_wed(c, with_home[a], h2))
		a = _next(c, with_home, a2 + 1)
	# 3. Two without.
	var seek := PackedInt32Array()           # households that take a free home now
	while b < without.size() and said.size() < limit:
		var b2 := _next(c, without, b + 1)
		if b2 >= without.size():
			break
		var j := _other(c, without, b2, hh.members[without[b]][0])
		if j >= without.size():
			b = b2
			continue
		var h2: int = without[j]
		without[j] = without[b2]
		seek.append(mini(without[b], h2))
		said.append(_wed(c, without[b], h2))
		b = _next(c, without, b2 + 1)
	# Free homes: the new pairs, then the pairs already without one, then grown children of full homes.
	if limit > 0 and not (seek.is_empty() and bare.is_empty() and fi >= fam.size()):
		var free: Array = c.host.cit_public_homes()
		free[0] = int(free[0]) - homeless    # at most this many beds to spare; _exact counts them when one could be given
		free.append(false)
		var moved := 0
		var fresh := seek.size()
		seek.append_array(bare)
		var none := {}                       # household sizes there is no home for
		for i in seek.size():
			if moved >= limit or (free[1] as Array).is_empty():
				break
			var h: int = seek[i]
			var n: int = hh.size_of(h)
			if none.has(n):
				continue
			if _pick(free, n, n) < 0:
				none[n] = true
				continue
			if i >= fresh and not _two_able(c, h):
				continue
			_exact(c, free)
			if _take(c, free, h, n):
				moved += 1
			else:
				none[n] = true
		while moved < limit and _pick(free, 1, 0) >= 0:
			fi = _next_full(c, fam, fi)
			if fi >= fam.size():
				break
			var kid: int = _grown_child(c, fam[fi])
			fi += 1
			_exact(c, free)
			if _pick(free, 1, 0) < 0:
				break
			var nh: int = c.leave_family(kid)
			var rough := 0                   # how many of them slept in public beds
			# a single without a home, or the next grown child, comes along: the pair starts together
			if said.size() < limit:
				var j := _other(c, without, b, kid)
				if j < without.size():
					var h2: int = without[j]
					without[j] = without[b]
					said.append(_wed(c, nh, h2))
					nh = mini(nh, h2)
					b = _next(c, without, b + 1)
					rough = 1
				else:
					fi = _next_full(c, fam, fi)
					j = _other_full(c, fam, fi, kid)
					if j < fam.size():
						var kid2: int = _grown_child(c, fam[j])
						fam[j] = fam[fi]
						said.append(_wed_child(c, nh, kid2))
						fi += 1
			_take(c, free, nh, rough)
			moved += 1
	if said.size() == 1:
		c.log_line("Wedding: %s are one family now" % said[0])
	elif said.size() > 1:
		c.log_line("%d weddings today, the first: %s" % [said.size(), said[0]])
	return [int(sorts[4]), big]

## One walk over the households, reading nobody's record: [people alone with a home, alone without one, three or more
## in a home, two or more without one, people, people without a home].
static func _sort_out(hh) -> Array:
	var with_home := PackedInt32Array()
	var without := PackedInt32Array()
	var big := PackedInt32Array()
	var bare := PackedInt32Array()
	var people := 0
	var homeless := 0
	var mem: Array = hh.members
	var homes: PackedInt32Array = hh.home
	for h in hh.ids():
		var m: PackedInt32Array = mem[h]
		var n: int = m.size()
		people += n
		if homes[h] > 0:
			if n >= 3:
				big.append(h)
			elif n == 1:
				with_home.append(h)
		else:
			homeless += n
			if n == 1:
				without.append(h)
			elif n > 1:
				bare.append(h)
	return [with_home, without, big, bare, people, homeless]

## The next one-person household from i on whose person can marry (life stage 0); list.size() = none.
static func _next(c, list: PackedInt32Array, i: int) -> int:
	return i if i >= list.size() else int(c.host.cit_next_able(c.hh.members, list, i))

## From list[i] on, a one-person household that _next gives: the first whose person is no relative of x; list.size() = none.
static func _other(c, list: PackedInt32Array, i: int, x: int) -> int:
	while i < list.size() and c.kin(x, c.hh.members[list[i]][0]):
		i = _next(c, list, i + 1)
	return i

## The same for the grown children of full homes (_next_full).
static func _other_full(c, list: PackedInt32Array, i: int, x: int) -> int:
	while i < list.size() and c.kin(x, _grown_child(c, list[i])):
		i = _next_full(c, list, i + 1)
	return i

## The homes looked at for a grown child today: all of them, or LOOK of them from a place that moves on every day.
static func _todays(c, big: PackedInt32Array) -> PackedInt32Array:
	if big.size() <= LOOK:
		return big
	var out := PackedInt32Array()
	var start: int = posmod(int(c.host.cit_day()) * LOOK, big.size())
	for i in LOOK:
		out.append(big[(start + i) % big.size()])
	return out

## The next home from i on that is full and has a grown child who can marry; list.size() = none.
static func _next_full(c, list: PackedInt32Array, i: int) -> int:
	while i < list.size():
		i = int(c.host.cit_next_grown(c.hh.members, list, i))
		if i >= list.size() or _grown_child(c, list[i]) != 0:
			break
		i += 1
	return i

static func _two_able(c, h: int) -> bool:
	var able := 0
	for aid in c.hh.members[h]:
		if int(c.host.cit_ls(aid)) == 0:
			able += 1
			if able == 2:
				return true
	return false

## Two single households become one: the higher id joins the lower, as citizens._pair. "Families 3 and 9" for the news.
static func _wed(c, x: int, y: int) -> String:
	var hh = c.hh
	var keep: int = mini(x, y)
	var gone: int = maxi(x, y)
	var text := "Families %d and %d" % [hh.crest[keep], hh.crest[gone]]
	var hk: int = hh.home[keep]
	var hg: int = hh.home[gone]
	var stay: int = hk
	if hg > 0 and (hk == 0 or int(c.host.cit_home_beds(hg)) > int(c.host.cit_home_beds(hk))):
		stay = hg
	var left: int = hk + hg - stay           # the home they leave (0 = none)
	var gm: PackedInt32Array = hh.members[gone]
	var aid: int = gm[0]
	c.move_member(aid, gone, keep)
	hh.home[keep] = stay
	for p in hh.members[keep]:
		c.host.cit_set_home(p, stay)
	c.note(keep, "a wedding: #%d joins the family" % aid)
	c.count_stat("weddings")
	c._dissolve(gone, keep, true)
	if hh.housing != null:
		hh.housing.on_wedding(c, keep, gone, stay, left)
	if left > 0 and int(c.host.cit_building(left).get("own", 0)) == keep:
		c._set_owner(left, 0)
	return text

## A grown child leaves its family and marries into household h.
static func _wed_child(c, h: int, aid: int) -> String:
	var from: int = c.household_of(aid)
	var text := "Families %d and %d" % [c.hh.crest[h], c.hh.crest[from]]
	c.move_member(aid, from, h)
	c.host.cit_set_home(aid, c.hh.home[h])
	c.note(h, "a wedding: #%d joins the family" % aid)
	c.note(from, "#%d married and moved out" % aid)
	c.count_stat("weddings")
	return text

## The youngest grown-up of h when its home is full, three or more grown-ups live there and that one can marry, else 0.
## Equal ages: the last to come. births-fix: only grown-ups who are here count (with a grown child away at war the two
## left are the couple), and never the mother or father of somebody in the home.
static func _grown_child(c, h: int) -> int:
	var m: PackedInt32Array = c.hh.members[h]
	var n: int = m.size()
	var beds: int = int(c.host.cit_home_beds(c.hh.home[h]))
	if beds == 0 or n < beds:
		return 0
	var kids := 0
	for i in range(n - 1, -1, -1):           # children come last: most homes are answered after a few of them
		if absi(int(c.host.cit_ls(m[i]))) == 1:   # (-1: away)
			kids += 1
			if n - kids < 3:
				return 0
	var best := 0
	var born := 0
	var parents := {}
	for aid in m:
		var par: int = c.host.cit_par(aid)
		if par != 0:
			parents[par & c.PAR_MASK] = true
			parents[par >> c.PAR_BITS] = true
	for i in range(n - 1, -1, -1):
		if absi(int(c.host.cit_ls(m[i]))) == 1 or parents.has(m[i]):
			continue
		var t: int = int(c.host.cit_born(m[i]))
		if best == 0 or t > born:
			best = m[i]
			born = t
	return best if best != 0 and int(c.host.cit_ls(best)) == 0 else 0

## free = [beds to spare, [[bid, beds] ...] ascending, counted]: the public homes that are nobody's family home, and
## the public beds left once everybody without one has one. Until counted, a cheap answer that is never too low.
static func _exact(c, free: Array) -> void:
	if bool(free[2]):
		return
	free[2] = true
	var used := {}                           # a family can still live in a public home (its landlord died)
	for h in c.hh.ids():
		if c.hh.home[h] > 0:
			used[c.hh.home[h]] = true
	var out: Array = []
	for r in free[1]:
		if not used.has(int(r[0])):
			out.append(r)
	free[0] = int(c.host.cit_bed_balance()) if not out.is_empty() else 0
	free[1] = out

## Index of the home for `n` people, `rough` of them in public beds until today: the fewest beds with room for a child,
## else the most; and never one that would leave somebody else without a bed. -1 = none.
static func _pick(free: Array, n: int, rough: int) -> int:
	var best := -1
	var bb := 0
	var rows: Array = free[1]
	for i in rows.size():
		var beds: int = int(rows[i][1])
		if beds < n or int(free[0]) - beds + rough < 0:
			continue
		var better: bool = best < 0
		if not better:
			if bb >= CHILD_ROOM:
				better = beds >= CHILD_ROOM and beds < bb
			else:
				better = beds > bb
		if better:
			best = i
			bb = beds
	return best

## Household h moves into a free public home, which is its own from now on. False = there is none for it.
static func _take(c, free: Array, h: int, rough: int) -> bool:
	var i := _pick(free, c.hh.size_of(h), rough)
	if i < 0:
		return false
	var row: Array = free[1][i]
	(free[1] as Array).remove_at(i)
	free[0] = int(free[0]) - int(row[1]) + rough
	var bid: int = int(row[0])
	c._set_owner(bid, h)
	c.hh.home[h] = bid
	for aid in c.hh.members[h]:
		c.host.cit_set_home(aid, bid)
	c.note(h, "moved into a free public home")
	c.count_stat("free_homes")
	return true

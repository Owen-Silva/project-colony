## Weddings after the charter (lane births, 12-24). Before the charter a household's review pairs it (citizens._pair);
## after it nobody reviews, so nobody married any more and every old town shrank (four towns of 80 days: 20 weddings
## before the charter, 0 after, couples 70 -> 36). This is the same event once a day for the whole town, at the sunrise
## after the crew's pay (citizens._step_chartered): one walk over the households, never one per household.
##
## Who: a grown-up under 84 (life stage 0) who is alone in the household, as citizens._single_adult asks; and one grown
## child of a full family home (three or more grown-ups in it: the youngest), when there is a home to go to.
## Order, lowest household ids first inside each: one with a home and one without; two with homes; two without.
## A pair keeps the bigger home; the other becomes a public home. A pair without one takes a free public home.
## At most one wedding a day for every 20 people begun, and as many moves into free homes.
##
## Integers only, no dice, no state of its own: everything it changes is in the households and buildings already.
extends RefCounted

const DC = preload("res://sim/citizens/defs_cit.gd")

const PER := 20               # one wedding a day for every PER people begun
const CHILD_ROOM := 3         # a pair's new home should have a bed for a child

static func day(c) -> void:
	var hh = c.hh
	var host = c.host
	var ids: PackedInt32Array = hh.ids().duplicate()
	var with_home := PackedInt32Array()      # single households with a home
	var without := PackedInt32Array()        # single households without
	var full := PackedInt32Array()           # full homes with three or more grown-ups
	var roofless := PackedInt32Array()       # households of two or more grown-ups without a home
	var people := 0
	for h in ids:
		var m: PackedInt32Array = hh.members[h]
		var n: int = m.size()
		people += n
		var home: int = hh.home[h]
		if n == 1:
			if int(host.cit_ls(m[0])) == 0:
				if home > 0:
					with_home.append(h)
				else:
					without.append(h)
		elif home == 0:
			var able := 0
			for aid in m:
				if int(host.cit_ls(aid)) == 0:
					able += 1
			if able >= 2:
				roofless.append(h)
		elif n >= 3:
			var grown := 0
			for aid in m:
				if int(host.cit_ls(aid)) != 1:
					grown += 1
			if grown >= 3:
				full.append(h)
	var limit: int = (people + PER - 1) / PER
	var said := PackedStringArray()
	var fi := 0                              # full homes looked at so far (their beds are read only when one is needed)
	# 1. One with a home and one without: a single household first, then a grown child of a full home.
	var a := 0
	var b := 0
	while a < with_home.size() and said.size() < limit:
		var h: int = with_home[a]
		if b < without.size():
			said.append(_wed(c, h, without[b]))
			b += 1
		else:
			var kid := 0
			while fi < full.size() and kid == 0:
				kid = _grown_child(c, full[fi])
				fi += 1
			if kid == 0:
				break
			said.append(_wed_child(c, h, kid))
		a += 1
	# 2. Two with homes.
	while a + 1 < with_home.size() and said.size() < limit:
		said.append(_wed(c, with_home[a], with_home[a + 1]))
		a += 2
	# 3. Two without.
	var seek := PackedInt32Array()           # households that take a free home now
	while b + 1 < without.size() and said.size() < limit:
		seek.append(mini(without[b], without[b + 1]))
		said.append(_wed(c, without[b], without[b + 1]))
		b += 2
	seek.append_array(roofless)
	# Free homes: the new pairs, then the pairs already without one, then grown children of full homes.
	if (not seek.is_empty() or fi < full.size()) and limit > 0:
		var free: Array = _free_homes(c)
		var moved := 0
		for h in seek:
			if moved >= limit or (free[1] as Array).is_empty():
				break
			var n: int = hh.size_of(h)
			if _take(c, free, h, n):
				moved += 1
		while moved < limit and fi < full.size() and _pick(free, 1, 0) >= 0:
			var kid: int = _grown_child(c, full[fi])
			fi += 1
			if kid == 0:
				continue
			var nh: int = c.leave_family(kid)
			var rough := 0                   # how many of them slept in public beds
			# a single without a home, or the next grown child, comes along: the pair starts together
			if said.size() < limit:
				if b < without.size():
					said.append(_wed(c, nh, without[b]))
					nh = mini(nh, without[b])
					b += 1
					rough = 1
				else:
					var other := 0
					while fi < full.size() and other == 0:
						other = _grown_child(c, full[fi])
						fi += 1
					if other != 0:
						said.append(_wed_child(c, nh, other))
			_take(c, free, nh, rough)
			moved += 1
	if said.size() == 1:
		c.log_line("Wedding: %s are one family now" % said[0])
	elif said.size() > 1:
		c.log_line("%d weddings today, the first: %s" % [said.size(), said[0]])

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

## The youngest grown-up of h when its home is full and that one can marry, else 0. Equal ages: the higher id.
static func _grown_child(c, h: int) -> int:
	var m: PackedInt32Array = c.hh.members[h]
	var beds: int = int(c.host.cit_home_beds(c.hh.home[h]))
	if beds == 0 or m.size() < beds:
		return 0
	var best := 0
	var born := 0
	for aid in m:
		if int(c.host.cit_ls(aid)) == 1:
			continue
		var t: int = int(c.host.cit_born(aid))
		if best == 0 or t >= born:
			best = aid
			born = t
	return best if best != 0 and int(c.host.cit_ls(best)) == 0 else 0

## [spare beds for newcomers, [[bid, beds] ...] ascending]: finished public homes that are nobody's family home.
static func _free_homes(c) -> Array:
	var rows: Array = c.host.cit_public_homes()
	if rows.is_empty():
		return [0, rows]
	var used := {}                           # a family can still live in a public home (its landlord died)
	for h in c.hh.ids():
		if c.hh.home[h] > 0:
			used[c.hh.home[h]] = true
	var out: Array = []
	for r in rows:
		if not used.has(int(r[0])):
			out.append(r)
	return [int(c.host.cit_bed_balance()) if not out.is_empty() else 0, out]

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

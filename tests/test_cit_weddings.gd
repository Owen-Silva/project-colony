extends RefCounted
## Lane births: weddings after the charter (sim/citizens/weddings.gd). Before it a family's own review pairs it; after
## it nobody reviews, and every town stopped marrying on the day it signed. Checked on the host stub: who marries whom
## first, which home they keep, the daily limit, free public homes, grown children of full homes, one line of news a
## day, the ledger and the housing registry, saves, and that nothing happens before the charter or on any other tick.
## The cost is measured in the real colony with about 1,000 people (row WEDCOST). Auto-discovered.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Citizens = preload("res://sim/citizens/citizens.gd")
const HostStub = preload("res://sim/citizens/host_stub.gd")
const Housing = preload("res://sim/citizens/housing.gd")
const Weddings = preload("res://sim/citizens/weddings.gd")
const HomeGrowth = preload("res://sim/citizens/home_growth.gd")
const Levels = preload("res://sim/levels.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")

## A chartered town of these families ([grown-ups, children, elders] each); nobody has a home.
func _town(fams: Array, jobs := false) -> Array:
	var host = HostStub.new(3, 1, {"families": fams})
	var cit = Citizens.new()
	cit.setup(host, 3, 1)
	host.attach(cit)
	if jobs:
		cit.jobs_switch_on(false)
	cit.form_landing(host.landing_groups())
	cit.chartered = true
	return [host, cit]

## A finished home of `kind`: family h's own (0 = public). Returns its id.
func _home(host, cit, kind: String, h: int) -> int:
	var p: Vector2i = host.free_spot(kind, host.cit_center())
	var b: int = host.place_done(kind, p.x, p.y, 0)
	if h > 0 and b > 0:
		cit._set_owner(b, h)
		cit.hh.home[h] = b
		for aid in cit.hh.members[h]:
			host.cit_set_home(aid, b)
	return b

func _own(host, b: int) -> int:
	return int(host.cit_building(b).get("own", -1))

func _wed(cit) -> int:
	return int(cit.stats().get("weddings", 0))

func _sizes(cit) -> Array:
	var out: Array = []
	for h in cit.hh.ids():
		out.append(cit.hh.size_of(h))
	return out

## Everybody's home is their household's, and the books balance ("" = fine).
func _sound(host, cit) -> String:
	for h in cit.hh.ids():
		if cit.hh.size_of(h) == 0:
			return "household %d is empty" % h
		var b: int = cit.hh.home[h]
		if b > 0 and _own(host, b) != h and not (cit.hh.housing != null and cit.hh.housing.tenant_of(b) == h):
			return "household %d lives in %d, which is %d's" % [h, b, _own(host, b)]
		for aid in cit.hh.members[h]:
			if cit.household_of(aid) != h or int(host.cit_agent(aid).get("hh", 0)) != h or int(host.cit_agent(aid).get("sh", 0)) != b:
				return "#%d of household %d: hh %s, home %s" % [aid, h, host.cit_agent(aid).get("hh"), host.cit_agent(aid).get("sh")]
	if cit.hh.housing != null:
		var err: String = cit.hh.housing.check(cit)
		if err != "":
			return err
	return cit.check_ledger()

func _singles(n: int) -> Array:
	var out: Array = []
	for i in n:
		out.append([1, 0, 0])
	return out

func test_wed_once_a_day_after_the_charter(t) -> void:
	var p := _town(_singles(8))
	var host = p[0]
	var cit = p[1]
	for k in 200:
		host.step(k)
		cit.step(k)
	t.check(_wed(cit) == 1, "the first morning after the charter: one wedding (%d)" % _wed(cit))
	for k in range(200, Defs.DAY_TICKS + 10):
		host.step(k)
		cit.step(k)
		if k % 500 == 0:
			t.check(_wed(cit) <= 2, "never more than one a day (%d at tick %d)" % [_wed(cit), k])
	t.check(_wed(cit) == 2, "the next sunrise: the second wedding (%d)" % _wed(cit))
	var err := _sound(host, cit)
	t.check(err == "", "households sound: %s" % err)

func test_wed_home_and_no_home_first(t) -> void:
	var p := _town(_singles(5))
	var host = p[0]
	var cit = p[1]
	var ids: PackedInt32Array = cit.hh.ids().duplicate()
	var small := _home(host, cit, "shelter", ids[2])
	var big := _home(host, cit, "house", ids[3])
	Weddings.day(cit)
	t.check(_wed(cit) == 1 and cit.hh.size_of(ids[0]) == 2 and cit.hh.home[ids[0]] == small and _own(host, small) == ids[0],
		"the first with a home and the first without: they live in that home (%s)" % [_sizes(cit)])
	Weddings.day(cit)
	t.check(_wed(cit) == 2 and cit.hh.size_of(ids[1]) == 2 and cit.hh.home[ids[1]] == big, "then the next with a home and without (%s)" % [_sizes(cit)])
	Weddings.day(cit)
	t.check(_wed(cit) == 2 and _sizes(cit) == [2, 2, 1], "one is left alone (%s)" % [_sizes(cit)])
	var err := _sound(host, cit)
	t.check(err == "", "households sound: %s" % err)

func test_wed_two_homes_keep_the_bigger(t) -> void:
	var p := _town(_singles(2))
	var host = p[0]
	var cit = p[1]
	var ids: PackedInt32Array = cit.hh.ids().duplicate()
	var small := _home(host, cit, "shelter", ids[0])
	var big := _home(host, cit, "house", ids[1])
	Weddings.day(cit)
	t.check(_wed(cit) == 1 and cit.hh.home[ids[0]] == big and _own(host, big) == ids[0], "they keep the bigger home")
	t.check(_own(host, small) == 0, "the other one is a public home (owner %d)" % _own(host, small))
	var err := _sound(host, cit)
	t.check(err == "", "households sound: %s" % err)

func test_wed_two_without_take_a_free_home(t) -> void:
	var p := _town(_singles(3))
	var host = p[0]
	var cit = p[1]
	Weddings.day(cit)
	t.check(_wed(cit) == 1 and int(cit.stats().get("free_homes", 0)) == 0, "two without a home marry when there is none")
	var big := _home(host, cit, "house", 0)
	var small := _home(host, cit, "shelter", 0)
	Weddings.day(cit)
	var h: int = cit.hh.ids()[0]
	t.check(cit.hh.home[h] == small and _own(host, small) == h, "a free home is there: the pair moves into the smallest that fits a child")
	t.check(_own(host, big) == 0 and cit.hh.home[cit.hh.ids()[1]] == 0, "the big one stays public, the single waits for a partner")
	var err := _sound(host, cit)
	t.check(err == "", "households sound: %s" % err)

func test_wed_leaves_a_bed_for_everybody(t) -> void:
	# one shelter (4 beds) and three elders who sleep in it: a pair must not take it from them
	var p := _town([[1, 0, 0], [1, 0, 0], [0, 0, 3]])
	var host = p[0]
	var cit = p[1]
	var b := _home(host, cit, "shelter", 0)
	Weddings.day(cit)
	t.check(_wed(cit) == 1 and _own(host, b) == 0, "the public shelter stays public while three others sleep in it")
	_home(host, cit, "shelter", 0)
	Weddings.day(cit)
	t.check(int(cit.stats().get("free_homes", 0)) == 1, "with a second one the pair gets a home")

func test_wed_limit_and_one_line(t) -> void:
	var p := _town(_singles(41))
	var host = p[0]
	var cit = p[1]
	var lines: int = cit._log.size()
	Weddings.day(cit)
	t.check(_wed(cit) == 3, "41 people: three weddings a day (%d)" % _wed(cit))
	var said := 0
	for i in range(lines, cit._log.size()):
		said += 1
		t.check(str(cit._log[i]).contains("3 weddings today, the first: Families "), "the news: %s" % cit._log[i])
	t.check(said == 1, "one line for all of them (%d)" % said)
	var q := _town(_singles(2))
	Weddings.day(q[1])
	t.check(str(q[1]._log[q[1]._log.size() - 1]).contains("Wedding: Families "), "one wedding: %s" % q[1]._log[q[1]._log.size() - 1])
	t.check(_sound(host, cit) == "", "households sound: %s" % _sound(host, cit))

func test_wed_not_children_or_elders(t) -> void:
	var p := _town([[0, 0, 1], [0, 0, 1], [0, 1, 0], [1, 0, 0]])
	Weddings.day(p[1])
	t.check(_wed(p[1]) == 0 and _sizes(p[1]) == [1, 1, 1, 1], "elders and children do not marry")

func test_wed_grown_child_of_a_full_home(t) -> void:
	# a full shelter with four grown-ups, a single with a house: the youngest marries over there
	var p := _town([[4, 0, 0], [1, 0, 0]])
	var host = p[0]
	var cit = p[1]
	var ids: PackedInt32Array = cit.hh.ids().duplicate()
	_home(host, cit, "shelter", ids[0])
	var house := _home(host, cit, "house", ids[1])
	var young := 0
	for aid in cit.hh.members[ids[0]]:
		if young == 0 or host.cit_born(aid) >= host.cit_born(young):
			young = aid
	Weddings.day(cit)
	t.check(_wed(cit) == 1 and cit.household_of(young) == ids[1] and int(host.cit_agent(young)["sh"]) == house, "the youngest of the full home marries the single with a house")
	Weddings.day(cit)
	t.check(_wed(cit) == 1 and _sizes(cit) == [3, 2], "the home is not full any more: nobody else leaves (%s)" % [_sizes(cit)])
	# two full homes and free houses: a child of each, together in one of them
	var q := _town([[4, 0, 0], [4, 0, 0]])
	ids = q[1].hh.ids().duplicate()
	_home(q[0], q[1], "shelter", ids[0])
	_home(q[0], q[1], "shelter", ids[1])
	Weddings.day(q[1])
	t.check(_wed(q[1]) == 0 and _sizes(q[1]) == [4, 4], "no free home: they stay with their parents")
	_home(q[0], q[1], "house", 0)
	Weddings.day(q[1])
	t.check(_wed(q[1]) == 1 and _sizes(q[1]) == [3, 3, 2], "a free house: one of each family, together (%s)" % [_sizes(q[1])])
	t.check(_sound(q[0], q[1]) == "", "households sound: %s" % _sound(q[0], q[1]))
	# a couple with small children in a full home: nobody leaves
	var r := _town([[2, 2, 0]])
	_home(r[0], r[1], "shelter", r[1].hh.ids()[0])
	_home(r[0], r[1], "house", 0)
	Weddings.day(r[1])
	t.check(_sizes(r[1]) == [4], "a couple with two children stays together (%s)" % [_sizes(r[1])])

func test_wed_goods_and_houses_to_let(t) -> void:
	var p := _town(_singles(4), true)
	var host = p[0]
	var cit = p[1]
	var ids: PackedInt32Array = cit.hh.ids().duplicate()
	for h in ids:
		_home(host, cit, "shelter", h)
	var hs = cit.hh.hs()
	for h in [ids[0], ids[0], ids[1], ids[1], ids[1]]:       # five spare houses between the first two
		var b := _home(host, cit, "shelter", 0)
		cit._set_owner(b, h)
		t.check(hs.claim_spare(cit, h, b, Housing.Mode.RENT), "spare house %d of family %d" % [b, h])
	t.check(_sound(host, cit) == "", "before: %s" % _sound(host, cit))
	Weddings.day(cit)
	t.check(_wed(cit) == 1 and hs.spares_of(ids[0]) == Housing.MAX_SPARE, "one family now, with no more than %d spare houses (%d)" % [Housing.MAX_SPARE, hs.spares_of(ids[0])])
	t.check(_sound(host, cit) == "", "after: %s" % _sound(host, cit))
	# family 3 rents a house of family 1 and marries family 4, which has a bigger one of its own
	var rented: int = hs.houses()[0]
	var i: int = hs._find(rented)
	cit._set_owner(cit.hh.home[ids[2]], 0)
	hs.tenant[i] = ids[2]
	hs._set_home(cit, ids[2], rented)
	var own4 := _home(host, cit, "house", ids[3])
	Weddings.day(cit)
	t.check(_wed(cit) == 2 and cit.hh.home[ids[2]] == own4 and hs.tenant_of(rented) == 0 and _own(host, rented) == ids[0], "the rented house stays its owner's, and is empty")
	t.check(_sound(host, cit) == "", "after the tenant's wedding: %s" % _sound(host, cit))

func test_wed_save_and_same_twice(t) -> void:
	var hashes: Array = []
	for run in 2:
		var fams := _singles(30)
		fams.append_array([[4, 0, 0], [2, 1, 0], [3, 1, 0]])
		var p := _town(fams)
		var host = p[0]
		var cit = p[1]
		var ids: PackedInt32Array = cit.hh.ids().duplicate()
		for i in 6:
			_home(host, cit, "shelter" if i % 2 == 0 else "house", ids[i * 3])
		_home(host, cit, "shelter", ids[30])
		for i in 3:
			_home(host, cit, "house", 0)
		for d in 4:
			Weddings.day(cit)
			t.check(_sound(host, cit) == "", "day %d: %s" % [d, _sound(host, cit)])
		hashes.append(JSON.stringify(cit.canonical()).sha256_text())
		var again = Citizens.new()
		again.setup(host, 3, 1, JSON.parse_string(JSON.stringify(cit.to_save())))
		t.check(JSON.stringify(again.canonical()).sha256_text() == hashes[run], "a save after the weddings loads to the same hash")
	t.check(hashes[0] == hashes[1], "the same town marries the same people twice")

## A big town looks at 60 homes a day for a grown child; every home has its turn within three days here.
func test_wed_every_big_home_has_its_turn(t) -> void:
	var cit := {"host": DayHost.new()}
	var all := PackedInt32Array(range(1, 151))
	var seen := {}
	for d in 3:
		cit.host.day = d + 7
		var some: PackedInt32Array = Weddings._todays(cit, all)
		t.check(some.size() == Weddings.LOOK, "day %d looks at %d homes" % [d, some.size()])
		for h in some:
			seen[h] = true
	t.check(seen.size() == 150, "%d of 150 homes had their turn" % seen.size())
	var few := PackedInt32Array([3, 5, 9])
	t.check(Weddings._todays(cit, few) == few, "a small town looks at all of them every day")

class DayHost:
	var day := 0
	func cit_day() -> int:
		return day

func test_wed_cost_with_1000_people(t) -> void:
	_cost(t, "crowded", [1, 1, 2, 4], 5)          # half of them without a home, no bed to spare
	_cost(t, "old_town", [1, 2, 4, 6, 6, 4], 12)  # most in a home of their own, children and old people

## 12 mornings of a town of 1,000 people in households of these sizes; one home in every `pub` is public.
func _cost(t, name: String, sizes: Array, pub: int) -> void:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(31)
	Sim.citizens_new_worlds = false
	Sandbox.setup_new(s, Sandbox.START_TOWN)
	s.step()
	var c = s.colony
	var cit = c.cit
	var n := 0
	while c.agents.size() < 1000:                 # singles, couples and families of four
		var size: int = sizes[n % sizes.size()]
		var first := 0
		for k in size:
			var a: Dictionary = c._new_agent(c.home)
			c.agents.append(a)
			if k >= 2:
				a["ls"] = 1
			elif size == 1 and n % 5 != 0:
				a["ls"] = 2
			c.cit_host.added(a, first, true)
			if k == 0:
				first = int(a.id)
		n += 1
	var hs: PackedInt32Array = cit.hh.ids().duplicate()
	var made := 0
	var next := 0
	var spots: Array = []                         # rings round the Town Hall (colony._rings stops at 20)
	for r in range(3, 75):
		for k in range(-r, r + 1, 3):
			spots.append_array([Vector2i(k, -r), Vector2i(k, r), Vector2i(-r, k), Vector2i(r, k)])
	for off: Vector2i in spots:
		if made >= 300:
			break
		var q := Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
		var kind: String = "shelter" if made % 3 == 0 else "house"
		var id: int = c.place(kind, q.x, q.y)
		if id == 0:                              # (a lot nobody can walk to does for this one)
			var free := true
			for at in 9:
				var tx: int = posmod(q.x + at % 3, Defs.WORLD_W)
				free = free and Defs.is_passable(c.world.tile(tx, q.y + at / 3)) and not c.world.blocked.has(Defs.tkey(tx, q.y + at / 3))
			if not free:
				continue
			id = c.place_checked(kind, q.x, q.y)
		c.debug_complete(id)
		made += 1
		if made % pub != 0:                      # the others are families' homes
			while next < hs.size() and cit.hh.home[hs[next]] > 0:
				next += 1
			if next < hs.size():
				cit._set_owner(id, hs[next])
				cit.hh.home[hs[next]] = id
				for aid in cit.hh.members[hs[next]]:
					c.cit_host.cit_set_home(aid, id)
				next += 2 if pub == 5 else 1
	for r in Defs.RES_COUNT:                     # goods for bigger homes, and a charter, so the homes are looked at too
		c.stock[r] += 3000
		c.cit.pub[r] += 3000
	for g in Levels.gate_techs("shelter", 1) + Levels.gate_techs("house", 2):
		c.tech.unlock(g)
	Sandbox.charter(s)
	var p0 := Time.get_ticks_usec()                # where the time goes on a quiet day (printed, not judged)
	var sorts: Array = Weddings._sort_out(cit.hh)
	var p1 := Time.get_ticks_usec()
	Weddings._next(cit, sorts[1], 0)
	Weddings._next(cit, sorts[0], 0)
	var p2 := Time.get_ticks_usec()
	c.cit_host.cit_public_homes()
	var p3 := Time.get_ticks_usec()
	Weddings._next_full(cit, Weddings._todays(cit, sorts[2]), 0)
	print("WEDPARTS %s sort=%d singles=%d public=%d grown=%d big=%d bare=%d" % [name, p1 - p0, p2 - p1, p3 - p2, Time.get_ticks_usec() - p3, sorts[2].size(), sorts[3].size()])
	var us: Array = []
	var grow: Array = []
	var weds: Array = []
	for d in 12:
		var w0: int = int(cit.stats().get("weddings", 0))
		var t0 := Time.get_ticks_usec()
		var fams: Array = Weddings.day(cit)
		var t1 := Time.get_ticks_usec()
		HomeGrowth.day(cit, fams)
		us.append(t1 - t0)
		grow.append(Time.get_ticks_usec() - t1)
		weds.append(int(cit.stats().get("weddings", 0)) - w0)
	print("WEDCOST %s people=%d households=%d buildings=%d homes=%d us=%s grow_us=%s weddings=%s free_homes=%d homes_grown=%d" % [name, c.agents.size(), hs.size(), c.buildings.size(), made, us, grow, weds, int(cit.stats().get("free_homes", 0)), int(cit.stats().get("homes_grown", 0))])
	t.check(c.agents.size() >= 1000 and made >= 100, "a town of %d people and %d homes" % [c.agents.size(), made])
	t.check(int(us[11]) + int(grow[11]) <= 1000, "a day with nothing left to do costs %d + %d us" % [us[11], grow[11]])
	t.check(cit.check_ledger() == "", "ledger: %s" % cit.check_ledger())

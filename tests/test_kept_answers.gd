extends RefCounted
## Lane late-fast: the answers sim/colony.gd keeps until a building changes (campfire_tiles, capacity, idle_blds) are
## always what a fresh walk gives. A writer that forgot Colony._bld_changed() would be a multiplayer desync, so every
## way the building list changes is tried here, in both slots of sim/look.gd. Whole game days with fire, demolition and
## a siege: tools/kept_long.gd (tools/qa/cloud_kept.sh).

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Look = preload("res://sim/look.gd")
const Colony = preload("res://sim/colony.gd")
const Levels = preload("res://sim/levels.gd")
const Bridges = preload("res://sim/bridges.gd")
const Automation = preload("res://sim/automation.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const TB = preload("res://tests/test_bridges.gd")
const Town = preload("res://tests/look_town.gd")

var _keep: Array = []

static func _fresh(c) -> Array:
	return [c._capacity_walk(c.cit_host != null), c._campfires(), Colony._ids_of(c._idle_lists())]

## What each slot answers now, against a fresh walk: "" or what is wrong.
static func _stale(c) -> String:
	var want := _fresh(c)
	var out := ""
	for slot in [Look.STEP, Look.LOOK]:
		Look.on = slot
		var got := [c.capacity(), c.campfire_tiles(), Colony._ids_of(c.idle_blds())]
		for i in 3:
			if got[i] != want[i]:
				out += " slot %d %s: %s, fresh %s" % [slot, ["capacity", "campfire_tiles", "idle_blds"][i], got[i], want[i]]
	Look.on = Look.LOOK
	return out

## After a writer: both slots are right, and the writer did move a fresh answer (else this proves nothing).
func _moved(t, c, was: Array, what: String) -> Array:
	var now := _fresh(c)
	t.check(now != was, "%s changes no answer: the check is empty" % what)
	var bad := _stale(c)
	t.check(bad == "", "%s:%s" % [what, bad])
	return now

func _town() -> Array:
	var a := TB.arena()
	_keep.append(a[0])
	a[1].tech.unlock_all()
	return a

func _built(c, h: Vector2i, kind: String, ox: int, oy: int):
	var id: int = c.place(kind, h.x + ox, h.y + oy)
	if id <= 0:
		return null
	c.debug_complete(id)
	return c.building(id)

func test_kept_place_finish_cancel_remove(t) -> void:
	var a := _town()
	var c = a[1]
	var h: Vector2i = a[2]
	var was := _fresh(c)
	t.check(_stale(c) == "", "at the start:" + _stale(c))
	var id: int = c.place("campfire", h.x + 12, h.y + 12)
	t.check(id > 0, "a campfire site")
	was = _moved(t, c, was, "a site is placed")
	c.debug_complete(id)
	was = _moved(t, c, was, "a site is finished")
	t.check(c.campfire_tiles().has(Vector2i(posmod(h.x + 12, Defs.WORLD_W), h.y + 12)), "the new campfire is in the list")
	var st: int = c.place("storage", h.x + 15, h.y + 24)
	was = _moved(t, c, was, "a storage site")
	var room: int = c.capacity()
	c.debug_complete(st)
	was = _moved(t, c, was, "a storage is finished")
	t.check(c.capacity() > room, "a finished storage adds room (%d -> %d)" % [room, c.capacity()])
	var site: int = c.place("house", h.x + 12, h.y - 14)
	was = _moved(t, c, was, "a house site")
	t.check(c.cancel(site), "the site is cancelled")
	was = _moved(t, c, was, "a site is cancelled")
	c._release_all_for(id)
	c._remove_building(c.building(id))
	was = _moved(t, c, was, "a campfire is lost")
	# one lost and one won between two reads: the size of the list is the same
	c._remove_building(c.building(st))
	c.place("campfire", h.x + 12, h.y + 12)
	_moved(t, c, was, "one lost, one placed")

func test_kept_priority(t) -> void:
	var a := _town()
	var c = a[1]
	var b = _built(c, a[2], "sawmill", 12, 12)
	t.check(b != null, "a sawmill")
	if b == null:
		return
	var was := _fresh(c)
	_stale(c)
	for v in [2, 0, 1]:
		t.check(Automation.set_rule(c, int(b.id), "prio", v) == "", "priority %d is taken" % v)
		was = _moved(t, c, was, "priority %d" % v)

func test_kept_upgrade(t) -> void:
	var a := _town()
	var c = a[1]
	var st = _built(c, a[2], "storage", 15, 20)
	t.check(st != null, "a storage")
	if st == null:
		return
	_stale(c)
	var room: int = c.capacity()
	var e: String = Levels.apply_upgrade(c, {"id": int(st.id), "to": 2})
	t.check(e == "", "the upgrade starts: '%s'" % e)
	t.check(_stale(c) == "", "mid upgrade:" + _stale(c))
	Levels.cancel_upgrade(c, st)
	t.check(_stale(c) == "", "upgrade cancelled:" + _stale(c))
	e = Levels.apply_upgrade(c, {"id": int(st.id), "to": 2})
	t.check(e == "", "the upgrade starts again: '%s'" % e)
	var was := _fresh(c)
	_stale(c)
	Levels.finish_upgrade(c, st)
	was = _moved(t, c, was, "an upgrade is finished")
	t.check(c.capacity() > room, "level 2 holds more (%d -> %d)" % [room, c.capacity()])
	c.tech.done.erase("big_storage")   # research moves the room of a level 2 storage without any building changing
	t.check(_stale(c) == "", "Big storage not known:" + _stale(c))
	was = _fresh(c)
	c.tech.done["big_storage"] = true
	was = _moved(t, c, was, "Big storage is researched")
	c.tech.done.erase("big_storage")
	c.tech.done["not_a_node"] = true   # as many researched as before, another set
	_moved(t, c, was, "another set of the same size")

func test_kept_bridge(t) -> void:
	var a := _town()
	var c = a[1]
	var h: Vector2i = a[2]
	var was := _fresh(c)
	_stale(c)
	var id := Bridges.place(c, "bridge_wood", h.x + 19, h.y, h.x + 28, h.y)
	t.check(id > 0, "a bridge site")
	if id <= 0:
		return
	was = _moved(t, c, was, "a bridge site")
	c.debug_complete(id)
	was = _moved(t, c, was, "a bridge is finished")
	var e := Bridges.upgrade(c, id, "bridge_stone")
	t.check(e == "", "a stone bridge over it: '%s'" % e)
	was = _moved(t, c, was, "a bridge upgrade starts")
	t.check(c.cancel(id), "the bridge upgrade is cancelled")
	_moved(t, c, was, "a bridge upgrade is cancelled")
	# a finished bridge is in none of the kept answers: only one lost while it is a site moves them
	t.check(Bridges.upgrade(c, id, "bridge_stone") == "", "the upgrade starts again")
	was = _fresh(c)
	_stale(c)
	c._remove_building(c.building(id))
	_moved(t, c, was, "a bridge is lost")

func test_kept_economy_building(t) -> void:
	var a := _town()
	var c = a[1]
	var h: Vector2i = a[2]
	var was := _fresh(c)
	_stale(c)
	var cell := Defs.tkey(posmod(h.x + 13, Defs.WORLD_W), h.y - 14)
	var id: int = c.econ_place("sawmill", cell, 1)
	t.check(id > 0, "the economy puts up a sawmill")
	if id <= 0:
		return
	was = _moved(t, c, was, "an instant building")
	c.econ_demolish(cell, 0)
	t.check(c.building(id) == null, "the economy pulls it down")
	_moved(t, c, was, "an economy demolition")

func test_kept_load(t) -> void:
	var a := _town()
	var c = a[1]
	_built(c, a[2], "campfire", 12, 12)
	_built(c, a[2], "storage", 15, 24)
	_stale(c)
	var text: String = SaveSystem.to_json(a[0], 1)
	var h0: int = a[0].state_hash()
	t.check(not text.contains("_bver") and not text.contains("_ib2") and not text.contains("_fires2"), "nothing kept is saved")
	var q = Sim.new()
	_keep.append(q)
	t.check(SaveSystem.from_json(text, q) == "", "it loads")
	t.check(_stale(q.players[0].colony) == "", "after a load:" + _stale(q.players[0].colony))
	t.check(q.state_hash() == h0 and a[0].state_hash() == h0, "the kept answers are not in the hash")
	# a load over a colony that already answered (join, rewind): nothing of the old town is left
	var b := _town()
	_built(b[1], b[2], "house", 12, 12)
	_stale(b[1])
	t.check(SaveSystem.from_json(text, b[0]) == "", "it loads over a running world")
	t.check(_stale(b[0].players[0].colony) == "", "after a load over it:" + _stale(b[0].players[0].colony))

## Colony.from_dict on a colony that already answered (the case above makes a new Colony): the other town has as many
## buildings, so only _bld_changed() tells that the answers are old.
func test_kept_load_in_place(t) -> void:
	var a := _town()
	var c = a[1]
	_built(c, a[2], "campfire", 12, 12)
	_built(c, a[2], "storage", 15, 24)
	var b := _town()
	var o = b[1]
	_built(o, b[2], "sawmill", 12, 12)
	var site: int = o.place("house", b[2].x + 12, b[2].y - 14)
	t.check(site > 0, "a house site")
	t.check(o.buildings.size() == c.buildings.size(), "as many buildings (%d, %d)" % [o.buildings.size(), c.buildings.size()])
	var was := _fresh(c)
	t.check(_stale(c) == "", "before the load:" + _stale(c))      # both slots hold an answer
	c.from_dict(JSON.parse_string(JSON.stringify(o.to_dict())))
	var now := _fresh(c)
	for i in 3:
		t.check(now[i] != was[i], "the load changes no %s: the check is empty" % ["capacity", "campfire_tiles", "idle_blds"][i])
	t.check(now == _fresh(o), "it is the other town now: %s, not %s" % [now, _fresh(o)])
	t.check(_stale(c) == "", "after a load in place:" + _stale(c))
	# its own save again: the same ids, but the lists must hold the loaded buildings, not the old ones
	c.from_dict(JSON.parse_string(JSON.stringify(c.to_dict())))
	for slot in [Look.STEP, Look.LOOK]:
		Look.on = slot
		var n := 0
		for l in c.idle_blds():
			for x in l:
				n += 1
				t.check(is_same(x, c.building(int(x.id))), "slot %d: building %d in the list is the old town's" % [slot, int(x.id)])
		t.check(n > 0, "slot %d: some buildings in the lists" % slot)
	Look.on = Look.LOOK

## The order counts: an idle colonist takes the first site in the list, so a list kept in another order would send
## people elsewhere. The orders are written out here, not taken from the walk that makes the lists.
func test_kept_order(t) -> void:
	var a := _town()
	var c = a[1]
	var h: Vector2i = a[2]
	var first: int = c.place("storage", h.x + 15, h.y + 24)
	var second: int = c.place("storage", h.x + 12, h.y + 12)
	t.check(first > 0 and second > first, "two sites (%d, %d)" % [first, second])
	if first <= 0 or second <= 0:
		return
	var mine := [first, second]
	_order(t, c, Colony.IB_OPEN, mine, "sites")
	# supplied one after the other, not in turns and not the second one first
	c.stock[Defs.Res.LOGS] = 500
	c.stock_reserved[Defs.Res.LOGS] = 0
	var who: Dictionary = c.agents[0]
	var went: Array = []
	for i in 60:
		who.task = {}
		c._think_idle(who)
		if String(who.task.get("k", "")) != "haul" or not mine.has(int(who.task.get("to", 0))):
			break
		went.append(int(who.task.to))
	var want := went.duplicate()
	want.sort()                          # the first site has the lower id
	t.check(went.has(first) and went.has(second), "both sites are supplied: %s" % [went])
	t.check(went == want, "the first site first: %s" % [went])
	who.task = {}
	# finished ones: every other list, and the campfires
	var a2 := _town()
	c = a2[1]
	h = a2[2]
	var m1 = _built(c, h, "sawmill", 12, 12)
	var m2 = _built(c, h, "sawmill", 12, -14)
	var f1 = _built(c, h, "campfire", 17, 24)
	var f2 = _built(c, h, "campfire", 15, 20)
	t.check(m1 != null and m2 != null and f1 != null and f2 != null, "two sawmills and two campfires")
	if m1 == null or m2 == null or f1 == null or f2 == null:
		return
	mine = [int(m1.id), int(m2.id)]
	_order(t, c, Colony.IB_OUT, mine, "sawmills with an output")
	_order(t, c, Colony.IB_FEED, mine, "sawmills with a recipe")
	_order(t, c, Colony.IB_NORMAL, mine, "sawmills that take logs")
	for v in [[2, Colony.IB_HIGH, "high priority"], [0, Colony.IB_LOW, "low priority"]]:
		for id in [mine[1], mine[0]]:      # set the other way round: the list still goes by building
			t.check(Automation.set_rule(c, id, "prio", v[0]) == "", "%s is taken" % v[2])
		_order(t, c, v[1], mine, v[2])
	for slot in [Look.STEP, Look.LOOK]:
		Look.on = slot
		t.check(c.campfire_tiles() == [Vector2i(f1.x, f1.y), Vector2i(f2.x, f2.y)], "slot %d: campfires in building order: %s" % [slot, c.campfire_tiles()])
	Look.on = Look.LOOK

## Both slots' list `which` is exactly `want`, asked twice (made, then kept).
static func _order(t, c, which: int, want: Array, what: String) -> void:
	for slot in [Look.STEP, Look.LOOK]:
		Look.on = slot
		for go in 2:
			var got: Array = Colony._ids_of(c.idle_blds())[which]
			t.check(got == want, "slot %d, %s: %s, should be %s" % [slot, what, got, want])
	Look.on = Look.LOOK

## A panel's read fills only the panel's slot; the next step works its own out.
func test_kept_look_and_step_apart(t) -> void:
	var a := _town()
	var c = a[1]
	_built(c, a[2], "campfire", 12, 12)
	_stale(c)
	_built(c, a[2], "storage", 15, 24)
	var key: int = c._bld_key()
	Look.on = Look.LOOK
	c.capacity()
	c.campfire_tiles()
	c.idle_blds()
	for k in [c._cap_key2, c._fires_key2, c._ib_key2]:
		t.check(k[Look.LOOK] == key and k[Look.STEP] != key, "only the panel's answer is made (%s, now %d)" % [k, key])
	t.check(_stale(c) == "", "the step's own:" + _stale(c))
	var fires: Array = c.campfire_tiles()
	t.check(fires.is_read_only(), "nobody can change the kept list")

## The check itself: a change behind _bld_changed's back is seen.
func test_kept_check_sees_a_missed_writer(t) -> void:
	var a := _town()
	var c = a[1]
	var b = _built(c, a[2], "campfire", 12, 12)
	_stale(c)
	_check_on()
	c.pid = 99                         # its KEPT WRONG lines are meant (cloud_kept.sh leaves pid 99 out)
	c.campfire_tiles()
	t.check(Colony.cache_stats[2] == 0 and Colony.cache_stats[0] == 1, "one good answer (%s)" % Colony.cache_stats)
	b.done = false
	c.campfire_tiles()
	c.idle_blds()
	t.check(Colony.cache_stats[2] == 2, "both wrong answers are reported (%s)" % [Colony.cache_wrong])
	c.pid = 0
	_check_off()

static func _check_on() -> void:
	Colony.cache_verify = true
	Colony.cache_stats.fill(0)
	Colony.cache_wrong.clear()

static func _check_off() -> void:
	Colony.cache_verify = false
	Colony.cache_stats.fill(0)
	Colony.cache_wrong.clear()

## A small town plays and is looked at; every kept answer is worked out twice.
func test_kept_short_town(t) -> void:
	var w = Town.new()
	_check_on()
	var why: String = w.make(4242, 24, false)
	t.check(why == "", "a town: " + why)
	if why == "":
		w.run(600, 100)
		t.check(w.bad_at < 0, "the two copies differ at %d: %s" % [w.bad_at, w.bad_what])
		t.check(w.reads.problems() == "", w.reads.problems())
		print("KEPT short town: kept %d, made %d, wrong %d" % [Colony.cache_stats[0], Colony.cache_stats[1], Colony.cache_stats[2]])
		t.check(Colony.cache_stats[2] == 0, "wrong answers: %s" % [Colony.cache_wrong])
		t.check(Colony.cache_stats[0] > 1000, "too few kept answers to prove anything (%d)" % Colony.cache_stats[0])
	_check_off()

extends RefCounted
## v0.2.4 LV-B: building upgrades in the running sim (sim/levels.gd "Upgrades", the upgrade / upgrade_cancel commands,
## research/building-levels.md 3.3-3.6). The lot grows SE, SW when SE is taken, and a boxed-in lot is refused with a
## plain reason; the refusals; the commands (by forced to the government); residents and crews stay put mid-step and
## beds switch at the finish; goods are hauled per step and builders capped; a cancel refunds exactly what was
## delivered; sandbox is instant; same seed + commands give the same hash, also across a save / load mid-upgrade;
## an old save differs only by padding; the econ ignores the five level goods.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Commands = preload("res://sim/commands.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const TB = preload("res://tests/test_bridges.gd")
const R = Defs.Res
const T = Defs.Terrain

const OLD_SAVE := "res://tests/fixtures/charter_pre_save_3fd5885.json"   # v5, 15 goods per array (main 3fd5885)

# --- Helpers -------------------------------------------------------------------------------------------------------

## The bridges arena (grass from home x+10 to x+21) plus two storages so refunds always fit. Returns [sim, colony, home].
static func _arena(seed_v: int) -> Array:
	var r: Array = TB.arena(seed_v)
	var c = r[1]
	var h: Vector2i = r[2]
	for ox: int in [15, 18]:
		var id: int = c.place("storage", h.x + ox, h.y + 24)
		if id > 0:
			c.debug_complete(id)
	return r

## Place and finish `kind` with its top-left at home + (ox, oy); null if refused.
static func _built(c, h: Vector2i, kind: String, ox: int, oy: int):
	var id: int = c.place(kind, h.x + ox, h.y + oy)
	if id <= 0:
		return null
	c.debug_complete(id)
	return c.building(id)

## Stock b's step to level `to` on top of what is there; returns the step cost.
static func _fill(c, b, to: int) -> Array:
	var need: Array = Levels.step_cost(String(b.kind), to)
	for r in need.size():
		c.stock[r] = int(c.stock[r]) + int(need[r])
	return need

static func _sum(a: Array) -> int:
	var n := 0
	for v in a:
		n += int(v)
	return n

static func _has_event(s, c, part: String) -> bool:
	for e in s.events:
		if String(e).contains(part):
			return true
	for e in c.events:
		if String(e).contains(part):
			return true
	return false

## Every event line (sim's, then the colony's) that contains `part` (failure messages name what really happened).
static func _events_with(s, c, part: String) -> Array:
	var out := []
	for src in [s.events, c.events]:
		for e in src:
			if String(e).contains(part):
				out.append(String(e))
	return out

## Ids of the colonists whose `key` is bid (a.sh: residents, a.b: the crew).
static func _who(c, key: String, bid: int) -> Array:
	var out := []
	for a in c.agents:
		if int(a.get(key, 0)) == bid:
			out.append(int(a.id))
	return out

## Builders on b's upgrade step right now.
static func _builders(c, bid: int) -> int:
	var n := 0
	for a in c.agents:
		var tk: Dictionary = a.task
		if tk.has("up") and String(tk.get("k", "")) == "build" and int(tk.get("b", 0)) == bid:
			n += 1
	return n

## Colonists hauling for b's step with the goods in hand.
static func _carrying(c, bid: int) -> int:
	var n := 0
	for a in c.agents:
		var tk: Dictionary = a.task
		if tk.has("up") and String(tk.get("k", "")) == "haul" and int(tk.get("to", 0)) == bid and String(tk.get("s", "")) == "dst":
			n += 1
	return n

static func _numbers(a: Array) -> bool:
	for v in a:
		if typeof(v) != TYPE_INT and typeof(v) != TYPE_FLOAT:
			return false
	return not a.is_empty()

## Walk the old save and its re-save side by side. A number array that is RES_COUNT long now and was shorter must keep
## its old values and add only zeros. out = [padded count, bad paths, other length changes].
static func _pad_walk(o, n, path: String, out: Array) -> void:
	if o is Dictionary and n is Dictionary:
		for k in o:
			if n.has(k):
				_pad_walk(o[k], n[k], path + "/" + str(k), out)
	elif o is Array and n is Array:
		if _numbers(o) and _numbers(n):
			if n.size() == Defs.RES_COUNT and o.size() < n.size():
				out[0] = int(out[0]) + 1
				var pad := -1 if path.ends_with("/trade/keep") else 0   # trade keep: -1 = auto, a new good's default
				for i in n.size():
					var want: int = int(o[i]) if i < o.size() else pad
					if int(n[i]) != want:
						out[1].append("%s[%d] %d != %d" % [path, i, int(n[i]), want])
						break
			elif n.size() != o.size():
				out[2].append("%s %d -> %d" % [path, o.size(), n.size()])
		elif o.size() == n.size():
			for i in o.size():
				_pad_walk(o[i], n[i], path + "/" + str(i), out)

# --- Growing -------------------------------------------------------------------------------------------------------

func test_lvsim_grow_se_sw_boxed(t) -> void:
	var r: Array = _arena(5151)
	var c = r[1]
	var h: Vector2i = r[2]
	var a = _built(c, h, "house", 12, 12)
	var b = _built(c, h, "house", 12, -14)
	var bx = _built(c, h, "house", 17, -2)
	t.check(a != null and b != null and bx != null, "three houses placed on the arena grass")
	if a == null or b == null or bx == null:
		return
	# SE: open ground, the lot keeps its top-left and grows right and down
	var ax0 := int(a.x)
	var ay0 := int(a.y)
	t.check(Levels.grow_anchor(c, a, 2) == Vector2i(ax0, ay0), "open ground: grows SE (%s)" % str(Levels.grow_anchor(c, a, 2)))
	var e: String = Levels.apply_upgrade(c, {"id": int(a.id), "to": 2})
	t.check(e == "", "house -> stone house starts: '%s'" % e)
	t.check(int(a.w) == 3 and int(a.h) == 3 and int(a.x) == ax0 and int(a.y) == ay0,
		"3x3 at once, SE: %d,%d %dx%d" % [int(a.x) - h.x, int(a.y) - h.y, int(a.w), int(a.h)])
	t.check(int(c.world.blocked.get(Defs.tkey(ax0 + 2, ay0 + 2), 0)) == int(a.id), "the new corner tile is its own")
	t.check(String(a.kind) == "house" and int(a.up) == 2 and int(a.up_by) == 0 and a.up_from == [ax0, ay0, 2, 2],
		"still a house mid-step: up %s by %s from %s" % [str(a.get("up")), str(a.get("up_by")), str(a.get("up_from"))])
	t.check(c._upg == [int(a.id)], "listed as upgrading: %s" % str(c._upg))
	t.check(Levels.can_upgrade(c, a, 3) == "already upgrading", "a second step waits: '%s'" % Levels.can_upgrade(c, a, 3))
	# SW: the SE corner is water
	var bx0 := int(b.x)
	var by0 := int(b.y)
	TB.paint(c.world, bx0 + 2, by0 + 2, bx0 + 2, by0 + 2, T.WATER)
	t.check(Levels.grow_anchor(c, b, 2) == Vector2i(bx0 - 1, by0), "SE is water: grows SW (%s)" % str(Levels.grow_anchor(c, b, 2)))
	e = Levels.apply_upgrade(c, {"id": int(b.id), "to": 2})
	t.check(e == "" and int(b.x) == bx0 - 1 and int(b.y) == by0 and int(b.w) == 3 and int(b.h) == 3,
		"SW grow: '%s' at %d,%d" % [e, int(b.x) - h.x, int(b.y) - h.y])
	t.check(int(c.world.blocked.get(Defs.tkey(bx0 - 1, by0 + 2), 0)) == int(b.id) and not c.world.blocked.has(Defs.tkey(bx0 + 2, by0)),
		"SW lot covers the west column, not the east one")
	var want: Array = [int(a.id), int(b.id)]
	want.sort()
	t.check(c._upg == want, "upgrade list in id order: %s" % str(c._upg))
	# boxed in: water all round
	var cx0 := int(bx.x)
	var cy0 := int(bx.y)
	for y in range(cy0 - 1, cy0 + 3):
		for x in range(cx0 - 1, cx0 + 3):
			if x < cx0 or x > cx0 + 1 or y < cy0 or y > cy0 + 1:
				TB.paint(c.world, x, y, x, y, T.WATER)
	t.check(Levels.grow_anchor(c, bx, 2) == Vector2i(-1, -1), "boxed in: no corner fits")
	var why: String = Levels.can_upgrade(c, bx, 2)
	t.check(why.begins_with("no room to grow to 3x3: "), "boxed in, plain reason: '%s'" % why)
	t.check(Levels.apply_upgrade(c, {"id": int(bx.id), "to": 2}) == why and not bx.has("up") and int(bx.w) == 2
		and int(bx.x) == cx0, "refused, nothing changed")

## v0.2.4 wire (doc 3.3): a lot beside a road keeps its road-side edge and grows away from the road; the SE..NW
## fallbacks still follow when that corner is blocked.
func test_lvsim_grow_keeps_road_side(t) -> void:
	var r: Array = _arena(5151)
	var c = r[1]
	var h: Vector2i = r[2]
	var s = _built(c, h, "house", 12, 12)
	var e = _built(c, h, "house", 12, -14)
	t.check(s != null and e != null, "two houses placed on the arena grass")
	if s == null or e == null:
		return
	var sx := int(s.x)
	var sy := int(s.y)
	t.check(Levels.grow_anchor(c, s, 2) == Vector2i(sx, sy), "no road: SE as before")
	for x in range(sx, sx + 2):
		c.roads[Defs.tkey(x, sy + 2)] = 1                   # a road along the south edge
	t.check(Levels.road_offset(c, s, 1, 1) == Vector2i(0, -1), "road south: keep the south edge")
	t.check(Levels.grow_anchor(c, s, 2) == Vector2i(sx, sy - 1), "road south: grows north, away from it (%s)" % str(Levels.grow_anchor(c, s, 2)))
	var ex := int(e.x)
	var ey := int(e.y)
	for y in range(ey, ey + 2):
		c.roads[Defs.tkey(ex + 2, y)] = 1                   # a road along the east edge
	t.check(Levels.grow_anchor(c, e, 2) == Vector2i(ex - 1, ey), "road east: grows west, away from it (%s)" % str(Levels.grow_anchor(c, e, 2)))
	TB.paint(c.world, ex - 1, ey, ex - 1, ey, T.WATER)      # the road-side corner is blocked: the fallbacks follow
	var g: Vector2i = Levels.grow_anchor(c, e, 2)
	t.check(g != Vector2i(-1, -1) and g != Vector2i(ex - 1, ey), "road-side corner blocked: a fallback corner (%s)" % str(g))
	var why: String = Levels.apply_upgrade(c, {"id": int(s.id), "to": 2})
	t.check(why == "" and int(s.x) == sx and int(s.y) == sy - 1 and int(s.h) == 3, "the upgrade grows north: '%s' at %d,%d" % [why, int(s.x) - h.x, int(s.y) - h.y])

# --- Refusals and the commands -------------------------------------------------------------------------------------

func test_lvsim_refusals_and_commands(t) -> void:
	var r: Array = _arena(6262)
	var s = r[0]
	var c = r[1]
	var h: Vector2i = r[2]
	var a = _built(c, h, "house", 12, 12)
	TB.paint(s.world, h.x + 16, h.y + 7, h.x + 21, h.y + 9, T.FOREST)   # the bridges arena is bare grass: trees to cut
	var w = _built(c, h, "woodcutter", 16, 4)
	t.check(a != null and w != null, "a house and a woodcutter placed")
	if a == null or w == null:
		return
	var aid := int(a.id)
	var wid := int(w.id)
	t.check(Levels.can_upgrade(c, null, 2) == "no such building", "null: no such building")
	var plain = null
	for pb in c.buildings:
		if not Levels.has_levels(String(pb.kind)):
			plain = pb
			break
	if plain != null:
		t.check(Levels.can_upgrade(c, plain, 2) == "this building has no levels", "%s: '%s'" % [plain.kind, Levels.can_upgrade(c, plain, 2)])
	var sid: int = c.place("house", h.x + 12, h.y + 18)
	t.check(sid > 0 and Levels.can_upgrade(c, c.building(sid), 2) == "still being built", "a site can't step up")
	t.check(Levels.can_upgrade(c, a, 2, 5) == "only the government upgrades public buildings",
		"a family can't pay for a public house: '%s'" % Levels.can_upgrade(c, a, 2, 5))
	var had_own: bool = a.has("own")
	var own0: int = int(a.get("own", 0))
	a.own = 3
	t.check(Levels.can_upgrade(c, a, 2) == "a family owns it", "the government can't step up a family's house: '%s'" % Levels.can_upgrade(c, a, 2))
	t.check(Levels.can_upgrade(c, a, 2, 3) == "", "its family may: '%s'" % Levels.can_upgrade(c, a, 2, 3))
	if had_own:
		a.own = own0
	else:
		a.erase("own")
	var had_fire: bool = a.has("fire")
	var fire0: int = int(a.get("fire", 0))
	a.fire = 40
	t.check(Levels.can_upgrade(c, a, 2) == "it is on fire", "burning: '%s'" % Levels.can_upgrade(c, a, 2))
	if had_fire:
		a.fire = fire0
	else:
		a.erase("fire")
	t.check(Levels.can_upgrade(c, a, 3) == "one level at a time", "skipping a level: '%s'" % Levels.can_upgrade(c, a, 3))
	w.lv = 2
	var gate: String = Levels.can_upgrade(c, w, 3)
	t.check(gate.begins_with("research ") or gate.begins_with("needs the town charter"), "L3 waits on its tech: '%s'" % gate)
	w.erase("lv")
	t.check(Levels.can_upgrade(c, a, 2) == "" and Levels.can_upgrade(c, w, 2) == "", "both may step up to L2")
	# crews and residents before
	c.set_workers(wid, 2)
	var crew: Array = _who(c, "b", wid)
	var n := 0
	for ag in c.agents:
		if n < 2 and int(ag.b) == 0:
			ag.sh = aid
			n += 1
	var res: Array = _who(c, "sh", aid)
	var cap0: int = c.housing_capacity()
	t.check(crew.size() == int(w.workers) and crew.size() > 0 and res.size() == n, "crew %d, residents %d" % [crew.size(), res.size()])
	# the command: `by` is forced to the government (online lockstep stamps the player id there)
	var pid: int = s.players.size() - 1   # a present sender (a pid with no player is dropped by MP-CORE routing)
	s.enqueue(Commands.upgrade(s.tick, aid, 2, pid))
	s.enqueue(Commands.upgrade(s.tick, wid, 2))
	s.step()
	t.check(a.has("up") and int(a.up_by) == 0, "upgrade command started (paid by the government): %s (own %s, events %s)" % [str(a.get("up_by")), str(a.get("own")), str(s.events)])
	t.check(w.has("up") and int(w.w) == 3, "the woodcutter steps up too")
	t.check(_has_event(s, c, "Upgrading the wood house to a stone house."), "event names both levels: %s" % str(s.events))
	t.check(_who(c, "sh", aid) == res and c.housing_capacity() == cap0, "residents stay and beds stay %d mid-step" % cap0)
	t.check(_who(c, "b", wid) == crew and int(w.workers) == crew.size(), "the crew stays mid-step")
	s.enqueue(Commands.upgrade(s.tick, aid, 2))
	s.step()
	t.check(_has_event(s, c, "Can't upgrade that: already upgrading."), "a refused command says why: %s" % str(s.events))
	# upgrade_cancel
	w.up_by = 4
	s.enqueue(Commands.upgrade_cancel(s.tick, wid))
	s.step()
	t.check(w.has("up") and _has_event(s, c, "Can't cancel that upgrade: a family is paying for that one."), "a family's step is theirs to cancel")
	w.up_by = 0
	s.enqueue(Commands.upgrade_cancel(s.tick, aid))
	s.enqueue(Commands.upgrade_cancel(s.tick, wid))
	s.step()
	t.check(not a.has("up") and int(a.w) == 2 and not w.has("up") and int(w.w) == 2, "cancel shrinks both lots back")
	t.check(_has_event(s, c, "Upgrade cancelled: "), "cancel event")
	t.check(_who(c, "b", wid) == crew and _who(c, "sh", aid) == res and c._upg.is_empty(), "crew and residents untouched by the cancel")
	s.enqueue(Commands.upgrade_cancel(s.tick, aid))
	s.step()
	t.check(_has_event(s, c, "Can't cancel that upgrade: it isn't being upgraded."), "nothing to cancel says so")
	for i in 20:
		s.step()
	t.check(not a.has("up") and c._upg.is_empty(), "settles after the cancels")

# --- A whole step: goods hauled, builders, beds at the finish ------------------------------------------------------

func test_lvsim_step_hauled_built_beds(t) -> void:
	var r: Array = _arena(7373)
	var s = r[0]
	var c = r[1]
	var h: Vector2i = r[2]
	var a = _built(c, h, "house", 12, 12)
	t.check(a != null, "house placed")
	if a == null:
		return
	var id := int(a.id)
	var need: Array = _fill(c, a, 2)
	var before: Array = c.stock.duplicate()
	var cap0: int = c.housing_capacity()
	s.enqueue(Commands.upgrade(s.tick, id, 2))
	s.step()
	t.check(a.has("up"), "the command started the step")
	var ticks := 0
	var most := 0
	var early := 0
	var supplied_at := -1
	var dl_exact := false
	var beds_held := true
	while a.has("up") and ticks < 6000:
		var nb := _builders(c, id)
		most = maxi(most, nb)
		if supplied_at < 0:
			if Levels.up_supplied(a):
				supplied_at = ticks
				dl_exact = a.up_dl == need
			elif nb > 0:
				early += 1
		if c.housing_capacity() != cap0:
			beds_held = false
		s.step()
		ticks += 1
	t.check(not a.has("up"), "the step finished in %d ticks (supplied at %d, delivered %s)" % [ticks, supplied_at,
		str(a.get("up_dl", []))])
	t.check(supplied_at >= 0 and dl_exact, "exactly the step's goods were delivered (no more)")
	t.check(early == 0, "no building before every good was in (%d ticks)" % early)
	t.check(most >= 1 and most <= Levels.max_builders(2), "builders 1..%d (most %d)" % [Levels.max_builders(2), most])
	t.check(beds_held, "beds stay at %d until the finish" % cap0)
	t.check(String(a.kind) == "stone_house" and not a.has("lv") and int(a.w) == 3 and int(a.h) == 3, "now a 3x3 stone house")
	t.check(c.housing_capacity() == cap0 + 6, "beds switch at the finish: %d -> %d" % [cap0, c.housing_capacity()])
	t.check(c._upg.is_empty() and not a.has("up_dl") and not a.has("up_from"), "the up keys are gone")
	t.check(_has_event(s, c, "is now a stone house (12 beds)."), "finish event with beds")
	var withdrawn := true
	for i in need.size():
		if int(need[i]) > 0 and i != R.LOGS and i != R.STONE and i != R.FOOD and int(c.stock[i]) != int(before[i]) - int(need[i]):
			withdrawn = false
	t.check(withdrawn, "storage gave exactly the step cost (cloth, cut stone, planks)")

# --- Cancel: the exact refund --------------------------------------------------------------------------------------

func test_lvsim_cancel_refunds_exactly(t) -> void:
	var r: Array = _arena(8484)
	var s = r[0]
	var c = r[1]
	var h: Vector2i = r[2]
	var a = _built(c, h, "house", 12, 12)
	t.check(a != null, "house placed")
	if a == null:
		return
	var id := int(a.id)
	var x0 := int(a.x)
	var y0 := int(a.y)
	var cap0: int = c.housing_capacity()
	_fill(c, a, 2)
	s.enqueue(Commands.upgrade(s.tick, id, 2))
	s.step()
	var ticks := 0
	while ticks < 2000 and a.has("up") and not (_sum(a.up_dl) > 0 and _carrying(c, id) > 0):
		s.step()
		ticks += 1
	t.check(a.has("up") and _sum(a.up_dl) > 0, "goods delivered mid-step (%d after %d ticks, %d in hand)" % [_sum(a.get("up_dl", [])), ticks, _carrying(c, id)])
	if not a.has("up"):
		return
	var dl: Array = a.up_dl.duplicate()
	var hand := Defs.zeros()
	var held := Defs.zeros()
	for ag in c.agents:
		var tk: Dictionary = ag.task
		if tk.has("up") and String(tk.get("k", "")) == "haul" and int(tk.get("to", 0)) == id:
			if String(tk.s) == "dst":
				hand[int(ag.carry)] += int(ag.amt)
			else:
				held[int(tk.r)] += int(tk.n)
	var st0: Array = c.stock.duplicate()
	var rs0: Array = c.stock_reserved.duplicate()
	t.check(c.storage_free() >= _sum(dl) + _sum(hand), "room for the refund (%d free)" % c.storage_free())
	Levels.cancel_upgrade(c, a)
	var exact := true
	var unres := true
	for i in Defs.RES_COUNT:
		if int(c.stock[i]) != int(st0[i]) + int(dl[i]) + int(hand[i]):
			exact = false
		if int(c.stock_reserved[i]) != int(rs0[i]) - int(held[i]):
			unres = false
	t.check(exact, "stock + delivered + in hand: nothing made, nothing lost (%d back, %d in hand)" % [_sum(dl), _sum(hand)])
	t.check(unres, "reservations for the step released (%d)" % _sum(held))
	t.check(_has_event(s, c, "Upgrade cancelled: %d goods back in storage." % _sum(dl)), "cancel event counts the goods")
	t.check(int(a.x) == x0 and int(a.y) == y0 and int(a.w) == 2 and int(a.h) == 2 and String(a.kind) == "house", "lot back to 2x2")
	var own_tiles := true
	for oy in 2:
		for ox in 2:
			if int(c.world.blocked.get(Defs.tkey(x0 + ox, y0 + oy), 0)) != id:
				own_tiles = false
	t.check(own_tiles and not c.world.blocked.has(Defs.tkey(x0 + 2, y0 + 2)) and not c.world.blocked.has(Defs.tkey(x0 + 2, y0)),
		"its own tiles kept, the grown ones freed")
	var tasks := 0
	for ag in c.agents:
		if ag.task.has("up"):
			tasks += 1
	t.check(tasks == 0 and c._upg.is_empty() and not a.has("up_dl") and not a.has("up_by"), "no task or key left (%d tasks)" % tasks)
	t.check(c.housing_capacity() == cap0, "beds unchanged")
	# deconstruct mid-step cancels the step first
	t.check(Levels.apply_upgrade(c, {"id": id, "to": 2}) == "", "steps up again")
	t.check(c.deconstruct(id) == "" and c.building(id) == null and c._upg.is_empty(), "deconstruct mid-step: gone, list empty")
	for i in 30:
		s.step()
	var stray := 0
	for ag in c.agents:
		if ag.task.has("up"):
			stray += 1
	t.check(stray == 0, "no colonist works on a removed step")

# --- Sandbox and the tech mirrors ----------------------------------------------------------------------------------

func test_lvsim_sandbox_instant_and_mirrors(t) -> void:
	var r: Array = _arena(9595)
	var c = r[1]
	var h: Vector2i = r[2]
	var a = _built(c, h, "house", 12, 12)
	t.check(a != null, "house placed")
	if a == null:
		return
	t.check(c.tech.levels_on, "levels are live in a new game")
	t.check(c.tech.sandbox == c.sandbox and c.tech.chartered == (c.econ != null and c.econ.chartered()), "tech mirrors the colony at start")
	c.sandbox = true
	t.check(c.tech.sandbox, "sandbox setter mirrors into tech")
	c.instant_build = true
	var st0: Array = c.stock.duplicate()
	var cap0: int = c.housing_capacity()
	var e: String = Levels.apply_upgrade(c, {"id": int(a.id), "to": 2})
	t.check(e == "" and not a.has("up") and String(a.kind) == "stone_house" and int(a.w) == 3, "sandbox: done at once ('%s', %s)" % [e, a.kind])
	t.check(c.stock == st0 and c._upg.is_empty() and c.housing_capacity() == cap0 + 6, "free, nothing left over, beds 12")
	c.sandbox = false
	t.check(not c.tech.sandbox, "sandbox off mirrors too")

# --- Determinism, save / load mid-upgrade --------------------------------------------------------------------------

## One scripted game: the arena, a house, its step's goods, the upgrade command on the next tick. [sim, house].
static func _scripted(seed_v: int) -> Array:
	var r: Array = _arena(seed_v)
	var s = r[0]
	var c = r[1]
	var h: Vector2i = r[2]
	var a = _built(c, h, "house", 12, 12)
	if a != null:
		_fill(c, a, 2)
		s.enqueue(Commands.upgrade(s.tick, int(a.id), 2))
	return [s, a]

func test_lvsim_determinism_and_save_mid_upgrade(t) -> void:
	var x: Array = _scripted(1212)
	var y: Array = _scripted(1212)
	var sx = x[0]
	var sy = y[0]
	var ax = x[1]
	t.check(ax != null and y[1] != null, "both runs placed the house")
	if ax == null or y[1] == null:
		return
	var ticks := 0
	while ticks < 1500 and (ticks < 2 or (ax.has("up") and _sum(ax.up_dl) == 0)):
		sx.step()
		sy.step()
		ticks += 1
	t.check(ax.has("up") and _sum(ax.up_dl) > 0, "mid-step at tick %d (%d goods in)" % [int(sx.tick), _sum(ax.get("up_dl", []))])
	t.check(sx.state_hash() == sy.state_hash(), "same seed + commands: same hash mid-upgrade")
	var text: String = SaveSystem.to_json(sx, 1)
	var sz = Sim.new()
	var err: String = SaveSystem.from_json(text, sz)
	t.check(err == "", "mid-upgrade save loads: '%s'" % err)
	if err != "":
		return
	t.check(sz.state_hash() == sx.state_hash(), "loaded mid-upgrade: same hash")
	var bz = sz.colony.building(int(ax.id))
	t.check(bz != null and bz.has("up") and sz.colony._upg == sx.colony._upg, "the upgrade list is rebuilt on load: %s" % str(sz.colony._upg))
	for i in 700:
		sx.step()
		sy.step()
		sz.step()
	t.check(sx.state_hash() == sy.state_hash(), "tick %d: the twin run agrees" % int(sx.tick))
	t.check(sx.state_hash() == sz.state_hash(), "tick %d: the run loaded mid-upgrade agrees" % int(sx.tick))

# --- Old saves, the econ -------------------------------------------------------------------------------------------

func test_lvsim_old_save_only_padding(t) -> void:
	var text := FileAccess.get_file_as_string(OLD_SAVE)
	var old = JSON.parse_string(text)
	t.check(typeof(old) == TYPE_DICTIONARY, "fixture parses")
	var s = Sim.new()
	var err: String = SaveSystem.from_json(text, s)
	t.check(err == "", "old save loads: '%s'" % err)
	if err != "" or typeof(old) != TYPE_DICTIONARY:
		return
	var c = s.colony
	t.check(c.stock.size() == Defs.RES_COUNT and c.stock_reserved.size() == Defs.RES_COUNT and c.produced.size() == Defs.RES_COUNT,
		"per-good arrays are %d long" % Defs.RES_COUNT)
	var lv_empty := true
	for i in range(Defs.RES_COUNT_V023, Defs.RES_COUNT):
		if int(c.stock[i]) != 0 or int(c.stock_reserved[i]) != 0 or int(c.produced[i]) != 0:
			lv_empty = false
	t.check(lv_empty, "no level goods in an old save")
	t.check(c._upg.is_empty(), "nothing upgrading in an old save")
	var again = JSON.parse_string(SaveSystem.to_json(s, 1))
	t.check(typeof(again) == TYPE_DICTIONARY, "re-save parses")
	if typeof(again) != TYPE_DICTIONARY:
		return
	var out: Array = [0, [], []]
	_pad_walk(old["sim"], again["sim"], "", out)
	t.check(int(out[0]) >= 9, "the old per-good arrays were padded (%d; other length changes: %s)" % [int(out[0]), str(out[2])])
	t.check(out[1].is_empty(), "padding only adds zeros, the old values stay: %s" % str(out[1]))

func test_lvsim_econ_ignores_level_goods(t) -> void:
	var ids := ["bricks", "concrete", "glass", "electronics", "alloy"]
	var res := [R.BRICKS, R.CONCRETE, R.GLASS, R.ELECTRONICS, R.ALLOY]
	for i in ids.size():
		var ri: int = int(res[i])
		t.check(ri == Defs.RES_COUNT_V023 + i and String(Defs.RES_IDS[ri]) == ids[i], "%s is good %d" % [ids[i], ri])
		# v0.2.4 LV-C: the level goods are econ goods now (firms make them; level costs are bought at market).
		t.check(DE.good_of_res(ri) >= 0 and String(DE.GOOD_IDS[DE.good_of_res(ri)]) == ids[i], "the econ trades %s" % ids[i])
	t.check(DE.good_of_res(R.LOGS) == 0 and DE.good_of_res(R.CUT_STONE) == 10, "the old goods still map")
	t.check(DE.good_of_res(Defs.RES_COUNT) == -1, "past the end: -1")

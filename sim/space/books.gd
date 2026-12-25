extends RefCounted
## Lane space-books: an empty colony on another planet sleeps. Its Sim is put away as text, and simple totals (the
## books) are counted for it until somebody comes back. Nothing here is wired into the turn loop: the Universe calls it.
## Everything in the books is a whole number (goods and people in thousandths), keys are read in sorted order and there
## are no dice, so every machine counts the same.
##
##   diary.note(sim)              after each step of an away colony (Diary below): one compare, a copy at each sunrise
##   sleep(sim, diary, last)      -> {"text", "hash", "books"}
##   catch_up(books, ticks)       counts every whole day up to `ticks` asleep (day(books) = one day)
##   read(text)                   the slow part of waking, safe on a worker (Reader does that)
##   land(reading, books, ticks)  the short part, on the agreed turn -> {"sim", "why", "news"}
##   wake(text, books, ticks)     both in one call
##
## A town with a charter is not put in books (refusal() says why): keep it awake. A town with nobody left stands still.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Families = preload("res://sim/families.gd")
const Levels = preload("res://sim/levels.gd")

const K := 1000                 # the books count in thousandths
const V := 1                    # version of the books' own shape
const KEEP := 7                 # sunrises the diary keeps: 6 full days
const MEALS_A_DAY := 5          # Colony: an adult eats every EAT_INTERVAL (a fifth of a day)
const BIRTH_MEALS := Families.BIRTH_MEALS_PER_HEAD   # the game's own rule: no children below this many stored meals a head
const MOOD_HIT := 8             # approval each family loses for a whole day without enough food...
const MOOD_FLOOR := 20          # ...never below this: nobody leaves or dies while the colony sleeps

## Why this planet cannot be put in books yet ("" = it can). Its money moves in the hourly steps of the companies, the
## market, the bank and the taxes, and each step depends on the one before: a daily total cannot give back the same
## coins. Such a town stays awake while somebody lives there. If it is put to sleep all the same it is held still:
## nothing is counted. A town with nobody left is always held still: nobody works, eats or moves in (Sim._relief).
static func refusal(sim) -> String:
	for p in sim.players:
		if p.colony != null and _chartered(p.colony) and int(p.colony.population()) > 0:
			return "This town has a charter. Its companies, wages and taxes cannot be counted while it sleeps."
	return ""

static func _chartered(c) -> bool:
	return c.econ != null or (c.cit != null and bool(c.cit.chartered))

## Puts a Sim away: its own text and hash, and the books. The Sim itself is not changed. `last` = the books of the
## sleep before this one, used when the colony was not awake long enough for two sunrises.
static func sleep(sim, diary = null, last: Dictionary = {}) -> Dictionary:
	return {"text": to_text(sim), "hash": sim.state_hash(), "books": open(sim, diary, last)}

## The save's own form without the wall clock, so the save system reads it back (and moves old ones up).
static func to_text(sim) -> String:
	return JSON.stringify({"format": SaveSystem.SAVE_FORMAT, "version": SaveSystem.save_version_for(sim),
			"sim": sim.to_dict()})

## The books of a Sim as it is now.
static func open(sim, diary = null, last: Dictionary = {}) -> Dictionary:
	var towns: Array = []
	var pids: Array = []
	var by_pid := {}
	for p in sim.players:
		if p.colony != null:
			pids.append(int(p.colony.pid))
			by_pid[int(p.colony.pid)] = p.colony
	pids.sort()
	for pid in pids:
		towns.append(_open_town(by_pid[pid], [] if diary == null else diary.rows(pid), _town_of(last, pid)))
	return {"v": V, "ticks": 0, "towns": towns}

static func _town_of(books: Dictionary, pid: int) -> Dictionary:
	for t in books.get("towns", []):
		if int(t.pid) == pid:
			return t
	return {}

static func _open_town(c, rows: Array, last: Dictionary) -> Dictionary:
	var stock: Array = []
	for r in Defs.RES_COUNT:
		stock.append(int(c.stock[r]) * K)
	var t := {"pid": int(c.pid), "still": 1 if _chartered(c) or int(c.population()) == 0 else 0, "stock": stock, "make": _zeros(), "use": _zeros(),
		"cap": int(c.capacity()) * K, "room": int(c.food_room()) * K, "beds": _beds_for(c) * K,
		"pop": int(c.population()) * K, "pop0": int(c.population()) * K, "eat": 0, "grow": 0, "hungry": 0,
		"cribs": _cribs(c).size() * K, "born": 0, "kids": 0, "dep": _deposits(c)}
	if rows.size() >= 2:
		_rates(t, rows)
	elif not last.is_empty():
		t.make = (last.make as Array).duplicate()
		t.use = (last.use as Array).duplicate()
		t.eat = int(last.eat)
		t.grow = int(last.grow)
		t.born = int(last.born)
	return t

## The deposits this town's mines dig, by number, four numbers each: which one, its ore, what is left in it, what was dug
## while the town sleeps (both in thousandths). A deposit number of -1: a workshop here makes that ore without a deposit.
static func _deposits(c) -> Array:
	var ore_of := {}
	var kinds := {}
	for b in c.buildings:
		if not b.done:
			continue
		if not Defs.bdef(b.kind).get("deposit", false):
			kinds[String(b.kind)] = true
			continue
		var d: Dictionary = c.world.deposit(int(b.get("dep", -1)))
		if not d.is_empty():
			ore_of[int(b.dep)] = int(Defs.DEPOSIT_RES[int(d.kind)])
	var ids: Array = ore_of.keys()
	ids.sort()
	var out: Array = []
	for id: int in ids:
		out.append_array([id, ore_of[id], int(c.deposit_left(id)) * K, 0])
	for r: int in _ores():
		for k: String in kinds:
			if Defs.crafts_of(k).any(func(rc): return typeof(rc.out) == TYPE_INT and int(rc.out) == r):
				out.append_array([-1, r, 0, 0])
				break
	return out

static func _ores() -> Array:
	return Defs.DEPOSIT_RES.slice(1)

## The most of this ore the town can still bring in: what is left in its deposits, or no limit (-1).
static func _ore_left(dep: Array, r: int) -> int:
	var n := 0
	for i in range(0, dep.size(), 4):
		if int(dep[i + 1]) == r:
			if int(dep[i]) < 0:
				return -1
			n += int(dep[i + 2])
	return n

## n of this ore came out of the town's deposits, the first one emptied first.
static func _dig(dep: Array, r: int, n: int) -> void:
	for i in range(0, dep.size(), 4):
		if int(dep[i + 1]) == r and int(dep[i]) >= 0:
			var take := mini(n, int(dep[i + 2]))
			dep[i + 2] = int(dep[i + 2]) - take
			dep[i + 3] = int(dep[i + 3]) + take
			n -= take

## How many people the town has a bed for: the game's own rule for letting a settler in (Colony.growth_rate).
static func _beds_for(c) -> int:
	var pop: int = c.population()
	var spare: int = maxi(0, int(c.housing_capacity()) - pop)
	if c.cit != null and (int(c.cit.idle_mode) & 256) != 0:
		if (int(c.cit.idle_mode) & 4096) != 0:
			spare = mini(spare, maxi(0, int(c.cit_host.newcomer_beds())))
		elif int(c.cit_host.rough_sleepers()) > 0:
			spare = 0
	return pop + spare

## The homes with room for a child, one entry [home, parent] for each child that fits: a free bed in the family's own
## home and a couple living there (Families._try_conceive). Children on the way have their bed already.
static func _cribs(c) -> Array:
	var out: Array = []
	if c.families == null:
		return out
	var grown := {}                 # home -> the grown people who sleep there
	for a in c.agents:
		if int(a.get("ls", Families.ADULT)) == Families.ADULT and not a.down and int(a.get("sh", 0)) != 0:
			if not grown.has(int(a.sh)):
				grown[int(a.sh)] = []
			grown[int(a.sh)].append(int(a.id))
	var pend := {}
	for p in c.families.pregnant:
		pend[int(p[1])] = int(pend.get(int(p[1]), 0)) + 1
	var homes: Array = grown.keys()
	homes.sort()
	var free := {}
	for hid in homes:
		var home = c.building(hid)
		if home != null and home.done and (grown[hid] as Array).size() >= 2:
			free[hid] = int(Levels.row(home).get("beds", 0)) - int(c._slots_used(hid)) - int(pend.get(hid, 0))
	var more := true
	while more:                     # one child a home, then round again
		more = false
		for hid in homes:
			if int(free.get(hid, 0)) > 0:
				free[hid] -= 1
				more = true
				out.append([hid, int(grown[hid][0])])
	return out

## What the town makes, uses and eats in a day, from its last full days. A town whose stores were full made only what
## there was room for, so there its best day counts as what it can make.
static func _rates(t: Dictionary, rows: Array) -> void:
	var a: Array = rows[0]
	var b: Array = rows[rows.size() - 1]
	var days: int = maxi(1, int(b[0]) - int(a[0]))
	var made := 2 + Defs.RES_COUNT
	var cap: int = int(t.cap) / K
	var room: int = int(t.room) / K
	var people := 0
	var short := false
	var goods_full := false
	var food_full := false
	for row in rows:
		var all := 0
		var food := 0
		var meals := 0
		for r in Defs.RES_COUNT:
			all += int(row[2 + r])
			if int(Defs.MEAL_VALUE[r]) > 0:
				food += int(row[2 + r])
				meals += int(row[2 + r]) * int(Defs.MEAL_VALUE[r])
		people += int(row[1])
		short = short or meals < int(row[1])
		food_full = food_full or all * 10 >= cap * 9
		goods_full = goods_full or all * 10 >= cap * 9 or (all - food) * 10 >= (cap - room) * 9
	var best := [0, 0]               # the best day: goods, food
	var sum := [0, 0]
	for i in range(1, rows.size()):
		var got := [0, 0]
		for r in Defs.RES_COUNT:
			got[1 if int(Defs.MEAL_VALUE[r]) > 0 else 0] += maxi(0, int(rows[i][made + r]) - int(rows[i - 1][made + r]))
		var gap: int = maxi(1, int(rows[i][0]) - int(rows[i - 1][0]))
		for k in 2:
			best[k] = maxi(best[k], got[k] / gap)
			sum[k] += got[k]
	for r in Defs.RES_COUNT:
		var k := 1 if int(Defs.MEAL_VALUE[r]) > 0 else 0
		var m: int = maxi(0, int(b[made + r]) - int(a[made + r]))
		t.use[r] = maxi(0, m - _moved(b, a, r) - int(b[2 + r]) + int(a[2 + r])) * K / days
		t.make[r] = m * K / days
		if m > 0 and (food_full if k == 1 else goods_full):
			t.make[r] = maxi(int(t.make[r]), m * int(best[k]) * K / int(sum[k]))
	for r in Defs.RES_COUNT:
		if int(Defs.MEAL_VALUE[r]) > 0:
			t.eat = int(t.eat) + int(t.use[r]) * int(Defs.MEAL_VALUE[r])
			t.use[r] = 0
	t.eat = int(t.eat) * rows.size() / maxi(1, people)      # meals a head
	if short:
		t.eat = maxi(int(t.eat), MEALS_A_DAY * K)            # they went hungry: they would eat more than they got
	var kids := maxi(0, int(b[made + Defs.RES_COUNT]) - int(a[made + Defs.RES_COUNT]))
	t.born = kids * K / days
	t.grow = maxi(0, (int(b[1]) - int(a[1]) + _moved(b, a, Defs.RES_COUNT) - kids) * K / days)

## Carried out of the town between two rows of the diary, less what was carried in (rows of an older save: nothing).
static func _moved(b: Array, a: Array, r: int) -> int:
	var i: int = 3 + 2 * Defs.RES_COUNT + r
	return (int(b[i]) if b.size() > i else 0) - (int(a[i]) if a.size() > i else 0)

static func _zeros() -> Array:
	var out: Array = []
	out.resize(Defs.RES_COUNT)
	out.fill(0)
	return out

# --- Asleep: the days ----------------------------------------------------------------------------------------------

## One day of an asleep colony.
static func day(books: Dictionary, off: Array = []) -> void:
	_step(books, Defs.DAY_TICKS, off)

## Counts the whole days that have passed once the colony has slept `ticks` in all. Calling it every turn, once a day or
## only at the end gives the same books: the piece of a day left over is counted by land(). `off` = the players out of the
## game as the day ends (Sim.away): nobody is born in their towns (Families.step). Nobody grows older here at all.
static func catch_up(books: Dictionary, ticks: int, off: Array = []) -> void:
	while int(books.ticks) + Defs.DAY_TICKS <= ticks:
		day(books, off)

static func _step(books: Dictionary, ticks: int, off: Array = []) -> void:
	books.ticks = int(books.ticks) + ticks
	for t in books.towns:
		if int(t.still) == 0:
			_step_town(t, ticks, not off.has(int(t.pid)))

static func _step_town(t: Dictionary, ticks: int, births := true) -> void:
	var stock: Array = t.stock
	var make: Array = []
	for r in Defs.RES_COUNT:
		make.append(int(t.make[r]) * ticks / Defs.DAY_TICKS)
	for rc in _recipes():                                  # no more bread than there is flour
		make[rc[1]] = mini(int(make[rc[1]]), int(stock[rc[0]]) * int(rc[3]) / int(rc[2]))
	var dep: Array = t.get("dep", [])
	if t.has("dep"):                                       # and no more ore than there is in the ground
		for r: int in _ores():
			var left := _ore_left(dep, r)
			if left >= 0:
				make[r] = mini(int(make[r]), left)
	var used := 0
	for r in Defs.RES_COUNT:
		var n: int = mini(int(stock[r]), int(t.use[r]) * ticks / Defs.DAY_TICKS)
		stock[r] = int(stock[r]) - n
		used += n
	var meals: int = int(t.pop) * int(t.eat) / K * ticks / Defs.DAY_TICKS
	var before := _food_in(stock)
	var owed := _eat(make, _eat(stock, meals))             # from the stores first, then straight from the field
	var food := _food_in(stock)
	var up_food := _food_in(make)
	var total := 0
	var up := 0
	for r in Defs.RES_COUNT:
		total += int(stock[r])
		up += int(make[r])
	up -= up_food
	# Storage. What was eaten is replaced by food and what was used by goods; of the room beyond that the game keeps
	# the food room free of everything else, and hands with no room for goods bring in food.
	var free := maxi(0, int(t.cap) - total)
	var may_food := mini(up_food, mini(before - food, free))
	var may := mini(up, mini(used, free - may_food))
	var rest := free - may_food - may
	var extra := mini(up - may, maxi(0, rest - maxi(0, int(t.room) - food - may_food)))
	may += extra
	may_food += mini(up_food - may_food + up - may, rest - extra)
	var given := 0
	for r in Defs.RES_COUNT:
		if int(make[r]) <= 0:
			continue
		if int(Defs.MEAL_VALUE[r]) > 0:
			var n: int = int(make[r]) * may_food / up_food
			stock[r] = int(stock[r]) + n
			given += n
		else:
			var n: int = int(make[r]) * may / up
			stock[r] = int(stock[r]) + n
			_dig(dep, r, n)
	if up_food == 0:
		stock[Defs.Res.FOOD] = int(stock[Defs.Res.FOOD]) + may_food - given
	owed = _eat(stock, owed)
	if owed * 20 > meals:
		t.hungry = int(t.hungry) + ticks          # no food left: nobody comes, the mood drops, nobody dies
		return
	var top := maxi(int(t.pop), mini(int(t.beds) + int(t.kids), Defs.POP_MAX * K))
	t.pop = mini(top, int(t.pop) + int(t.grow) * ticks / Defs.DAY_TICKS)
	var stored := 0
	for r in Defs.FOOD_EAT_ORDER:
		stored += int(stock[r]) * int(Defs.MEAL_VALUE[r])
	if births and stored >= int(t.pop) * BIRTH_MEALS:
		var kids: int = mini(int(t.born) * ticks / Defs.DAY_TICKS, mini(int(t.cribs) - int(t.kids), Defs.POP_MAX * K - int(t.pop)))
		if kids > 0:
			t.kids = int(t.kids) + kids
			t.pop = int(t.pop) + kids

static func _food_in(stock: Array) -> int:
	var n := 0
	for r in Defs.FOOD_EAT_ORDER:
		n += int(stock[r])
	return n

## Takes this many (thousandths of) meals out of the stores in the order the people eat. Returns what is missing.
static func _eat(stock: Array, meals: int) -> int:
	for r in Defs.FOOD_EAT_ORDER:
		if meals <= 0:
			break
		var meal := int(Defs.MEAL_VALUE[r])
		var n := mini(int(stock[r]), (meals + meal - 1) / meal)
		stock[r] = int(stock[r]) - n
		meals -= n * meal
	return maxi(0, meals)

## [in, out, how many in, how many out] of every workshop that turns one good into another, by building name.
static func _recipes() -> Array:
	var kinds: Array = Defs.BUILDINGS.keys()
	kinds.sort()
	var out: Array = []
	for k in kinds:
		var d: Dictionary = Defs.BUILDINGS[k]
		if d.has("recipe"):
			out.append([int(d.recipe["in"]), int(d.recipe.out), int(d.recipe.in_n), int(d.recipe.out_n)])
	return out

# --- Waking --------------------------------------------------------------------------------------------------------

## The save system reads and checks the text; this takes the finished dictionary where a Sim would stand.
class Catch extends RefCounted:
	var d := {}
	func from_dict(x: Dictionary) -> void:
		d = x

## The slow part of waking: the text parsed, checked and moved up to today's shape. Touches no Sim, so it can run on a
## worker. Returns {"why": "" or the reason it cannot be read, "sim": dictionary}.
static func read(text: String) -> Dictionary:
	var c := Catch.new()
	var why: String = SaveSystem.from_json(text, c)
	return {"why": why, "sim": c.d}

## Set when nobody can take a worker's answer any more: slow work given to Reader.make() may look at it and end early. It
## then hands back nothing worth reading, and nobody reads it.
class Stop extends RefCounted:
	var on := false

## read() on a worker thread. start() on any turn, land the result on the turn everybody agreed on: take() waits when
## the worker is not finished, so a slow machine lands on the same turn as a fast one.
class Reader extends RefCounted:
	var _task := -1
	var _text := ""
	var _job := Callable()
	var _out := {}
	var stop := Stop.new()           # on only once this reader is gone (its world was left): never in a running game
	var spots := {}                  # make(): the landing places whose land is made too (universe.gd ground_ahead)

	func start(text: String) -> void:
		_text = text
		_task = WorkerThreadPool.add_task(_work, false, "wake a colony")

	## Any other slow work that gives a Dictionary and touches nothing of the main thread's.
	func make(job: Callable) -> void:
		_job = job
		_task = WorkerThreadPool.add_task(_work, false, "make a planet")

	func _work() -> void:
		_out = _job.call() if _job.is_valid() else load("res://sim/space/books.gd").read(_text)

	func done() -> bool:
		return _task < 0 or WorkerThreadPool.is_task_completed(_task)

	func take() -> Dictionary:
		if _task >= 0:
			WorkerThreadPool.wait_for_task_completion(_task)
			_task = -1
		_text = ""
		_job = Callable()
		return _out

	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE and _task >= 0:
			stop.on = true
			WorkerThreadPool.wait_for_task_completion(_task)

static func wake(text: String, books: Dictionary, ticks := -1) -> Dictionary:
	return land(read(text), books, ticks)

## The short part of waking: the Sim built from the reading, then the totals applied. `ticks` = how long it slept in all
## (-1 = the days the books have counted), `today` = the day it is now (-1 = as many as it slept). Returns {"sim": Sim or null, "why": "" or the reason, "news": what changed}.
static func land(reading: Dictionary, books: Dictionary, ticks := -1, today := -1) -> Dictionary:
	if String(reading.get("why", "nothing read")) != "":
		return {"sim": null, "why": String(reading.get("why", "nothing read")), "news": {}}
	var s = Sim.new()
	s.from_dict(reading.sim)      # sets each town's clock too: who is born or comes in apply() is dated from today
	return {"sim": s, "why": "", "news": apply(s, books, ticks, today)}

## The totals onto a Sim just read back. Nothing at all when no time has passed.
static func apply(sim, books: Dictionary, ticks := -1, today := -1) -> Dictionary:
	var slept: int = int(books.ticks) if ticks < 0 else ticks
	catch_up(books, slept)
	if int(books.ticks) < slept:
		_step(books, slept - int(books.ticks))
	var news := {"ticks": slept, "towns": []}
	if slept <= 0:
		return news
	calendar(sim, slept, maxi(0, today - int(sim.day)) if today >= 0 else -1)
	for p in sim.players:
		if p.colony == null:
			continue
		var t := _town_of(books, int(p.colony.pid))
		if not t.is_empty() and int(t.still) == 0:
			news.towns.append(_apply_town(p.colony, t))
	return news

## Books of a save from before they knew the deposits: they are looked up now, and ore that was never there goes again.
static func _dep_old(c, t: Dictionary) -> void:
	t["dep"] = _deposits(c)
	for r: int in _ores():
		var got: int = int(t.stock[r]) - int(c.stock[r]) * K
		var left := _ore_left(t.dep, r)
		if got > 0:
			if left >= 0 and got > left:
				t.stock[r] = int(t.stock[r]) - got + left
				got = left
			_dig(t.dep, r, got)

## What was dug while the town slept is gone from its deposits. `lost` = ore that found no room: it is still down there.
static func _dug(c, dep: Array, lost: Dictionary) -> void:
	for i in range(0, dep.size(), 4):
		var id := int(dep[i])
		var n: int = int(dep[i + 3]) / K
		var back := mini(n, int(lost.get(int(dep[i + 1]), 0)))
		if id < 0 or n <= 0:
			continue
		lost[int(dep[i + 1])] = int(lost.get(int(dep[i + 1]), 0)) - back
		if n > back:
			c.mined[id] = int(c.mined.get(id, 0)) + n - back
			if c.deposit_left(id) == 0:
				c.deposit_ended(int(dep[i + 1]))

static func _apply_town(c, t: Dictionary) -> Dictionary:
	if not t.has("dep"):
		_dep_old(c, t)
	var lost := {}
	var goods := {}
	for r in Defs.RES_COUNT:                       # out first, so there is room for what comes in
		var d: int = int(t.stock[r]) / K - int(c.stock[r])
		if d < 0:
			goods[r] = -int(c.stock_take(r, -d))
	for r in Defs.RES_COUNT:
		var d: int = int(t.stock[r]) / K - int(c.stock[r])
		if d > 0 and not goods.has(r):
			var n := _put_in(c, r, d)
			if n > 0:
				goods[r] = n
			if n < d:
				lost[r] = d - n
	_dug(c, t.dep, lost)
	var born := 0
	for crib in _cribs(c).slice(0, int(t.kids) / K):
		var was: int = c.agents.size()
		c.families._birth(c, [int(c.tick), crib[0], crib[1]])
		born += c.agents.size() - was
	var came: int = c.agents.size()
	var more: int = (int(t.pop) - int(t.pop0)) / K - born
	if more > 0:
		c.add_colonists(more)       # all at once: it looks for a way to the crate for each tile
		while c.agents.size() - came < more:       # no free ground left round the crate: the rest stand by it, nobody is lost
			c.agents.append(c._new_agent(c.home))
			if c.cit_host != null:
				c.cit_host.added(c.agents[-1], 0)
	came = c.agents.size() - came
	var hungry: int = int(t.hungry) / Defs.DAY_TICKS
	if hungry > 0 and c.cit != null:
		for hid in c.cit.hh.ids():
			var a := int(c.cit.hh.approval[hid])
			c.cit.hh.approval[hid] = mini(a, maxi(MOOD_FLOOR, a - MOOD_HIT * hungry))
	return {"pid": int(c.pid), "goods": goods, "came": came, "born": born, "hungry_days": hungry}

## n more of good r into storage: the families keep the share they had of it, the rest is public.
static func _put_in(c, r: int, n: int) -> int:
	n = mini(n, maxi(0, int(c.storage_free())))
	var fam := 0
	if c.cit != null and not bool(c.cit.chartered):
		var have := int(c.stock[r])
		var held := maxi(0, have - int(c.cit.pub[r]))
		if held > 0:
			fam = n * held / have
			var seen := 0
			var given := 0
			for hid in c.cit.hh.ids():
				seen += int(c.cit.hh.claim(hid, r))
				var upto: int = fam * mini(seen, held) / held
				if upto > given:
					c.stock[r] += upto - given
					c.cit.redeposit(hid, r, upto - given)
					given = upto
			fam = given
	return fam + int(c.deposit(r, n - fam))

## The calendar moved on by `ticks`. The planet's own `tick` stood still, so everything due at a tick is as far off as
## when it fell asleep. What is written down as a calendar DAY moves by the whole days asleep. A sunrise inside the last
## piece of a day is not counted there: its pay, rent and crew day still run, once, on the first tick awake.
static func calendar(sim, ticks: int, days := -1) -> void:
	var t: int = int(sim.day_time) + ticks
	sim.day_time = t % Defs.DAY_TICKS
	sim.day += t / Defs.DAY_TICKS
	if sim.weather_on:
		sim.wx_cal += ticks                          # the season follows the calendar
	if t >= Defs.DAY_TICKS and sim.sun_pending:
		sim._sun_start()                             # "/sun on" waits for a sunrise, and one has passed
	var n: int = ticks / Defs.DAY_TICKS
	if days >= 0:                                    # the calendar was set on or back meanwhile: no stored day lies ahead of it
		n = clampi(n, maxi(0, days - 1), days)
	for p in sim.players:
		if p.colony != null and p.colony.cit != null:
			shift_days(p.colony.cit, n)

## Every stored calendar day of a citizens town, n days on. Values that mean "none" or "never" stay.
static func shift_days(cit, n: int) -> void:
	if n == 0:
		return
	cit.gov.pay_day = _on(cit.gov.pay_day, n, 0)
	cit._mk_day = _on(cit._mk_day, n, 0)
	if cit.barter != null:
		cit.barter._day = _on(cit.barter._day, n, 0)      # the market of today, if it is still going
	_on_all(cit._crew_day, n, 0)
	var hh = cit.hh
	_on_all(hh.pet_quiet, n, 0)
	_on_all(hh.pet_granted, n, 0)
	if hh.housing != null:
		_on_all(hh.housing.paid, n, 0)
		_on_all(hh.housing.notice, n, 0)
	if hh.stores != null:
		hh.stores.day = _on(hh.stores.day, n, 0)
		_on_all(hh.stores.l_paid, n, 0)
		_on_all(hh.stores.l_notice, n, 0)
	if cit.jobs != null:
		var j = cit.jobs
		j.pay_day = _on(j.pay_day, n, 0)
		j.last_day = _on(j.last_day, n, -1)
		for a in [j.hired, j.notice, j.app_day, j.op_day, j.b_fire]:
			_on_all(a, n, 0)
		_on_all(j.b_loss_day, n, -1)
	if cit.schools != null:
		cit.schools.last_day = _on(cit.schools.last_day, n, -1)
		_on_all(cit.schools.since, n, 0)
	if cit.sk != null:
		_on_all(cit.sk.last, n, -1)
		_on_all(cit.sk.dday, n, 0)

static func _on(v: int, n: int, none: int) -> int:
	return v + n if v > none else v

static func _on_all(a: PackedInt32Array, n: int, none: int) -> void:
	for i in a.size():
		if a[i] > none:
			a[i] += n

# --- Saving the books ----------------------------------------------------------------------------------------------

## Books read back from a save (JSON gives every number back as a float).
static func from_save(d: Dictionary) -> Dictionary:
	var towns: Array = []
	for t in d.get("towns", []):
		var o := {}
		for k in t:
			o[k] = _ints(t[k]) if typeof(t[k]) == TYPE_ARRAY else int(t[k])
		towns.append(o)
	return {"v": int(d.get("v", V)), "ticks": int(d.get("ticks", 0)), "towns": towns}

static func _ints(a: Array) -> Array:
	var out: Array = []
	for x in a:
		out.append(int(x))
	return out

## One number for the books, for the state hash of whoever holds them.
static func books_hash(books: Dictionary) -> int:
	return hash(JSON.stringify(books))

## The last few sunrises of one planet's colonies. The game keeps no daily figures for stores or people, and money by
## day only under a charter, so this is collected beside the Sim and only for a colony away from home: home never has
## one. It is not part of the Sim's save or hash. Whoever holds it saves and hashes it (a joiner needs the same rows).
class Diary extends RefCounted:
	var _day := -1
	var _rows := {}      # pid -> [[day, people, stock of each good..., made so far of each good..., born so far,
	                     # carried out so far of each good..., people who left by ship so far], ...], oldest first
	var _out := {}       # pid -> carried out so far less carried in, each good and people: the end of the next row

	## Call after each step. One compare on every tick that is not a sunrise.
	func note(sim) -> void:
		if sim.day == _day:
			return
		gather(sim)
		var first := _day < 0
		_day = sim.day
		if first and int(sim.day_time) != 0:
			return           # put on in the middle of a day: the next sunrise is the first full one
		for p in sim.players:
			var c = p.colony
			if c == null:
				_rows.erase(int(p.pid))      # his town here is gone: the next one starts its own rows
				_out.erase(int(p.pid))
				continue
			var row: Array = [_day, int(c.population())]
			for r in Defs.RES_COUNT:
				row.append(int(c.stock[r]))
			for r in Defs.RES_COUNT:
				row.append(int(c.produced[r]))
			row.append(int(c.families.births_total) if c.families != null else 0)
			row.append_array(_out[int(c.pid)] if _out.has(int(c.pid)) else _none())
			var list: Array = _rows.get(int(c.pid), [])
			list.append(row)
			if list.size() > KEEP:
				list.pop_front()
			_rows[int(c.pid)] = list

	## Takes over what the towns noted since the last look (Colony.moved). -> whether that was anything. The first row
	## starts from nothing, so what was carried before it does not count.
	func gather(sim) -> bool:
		var any := false
		for p in sim.players:
			var c = p.colony
			if c == null or c.moved.is_empty():
				continue
			if _day >= 0:
				if not _out.has(int(c.pid)):
					_out[int(c.pid)] = _none()
				for r: int in c.moved:
					_out[int(c.pid)][r] += int(c.moved[r])
				any = true
			c.moved.clear()
		return any

	## This player's town is gone. -> whether there was anything of it
	func drop(pid: int) -> bool:
		var had := _rows.erase(pid)
		return _out.erase(pid) or had

	static func _none() -> Array:
		return Defs.zeros() + [0]

	func rows(pid: int) -> Array:
		return _rows.get(pid, [])

	func to_save() -> Dictionary:
		var out := {}
		for pid in _rows:
			out[str(pid)] = _rows[pid].duplicate(true)
		var d := {"day": _day, "rows": out}
		if not _out.is_empty():
			d["out"] = {}
			for pid in _out:
				d["out"][str(pid)] = _out[pid].duplicate()
		return d

	func from_save(d: Dictionary) -> void:
		_day = int(d.get("day", -1))
		_rows = {}
		var rows_in: Dictionary = d.get("rows", {})
		for k in rows_in:
			var list: Array = []
			for row in rows_in[k]:
				var o: Array = []
				for x in row:
					o.append(int(x))
				list.append(o)
			_rows[int(k)] = list
		_out = {}
		var out_in: Dictionary = d.get("out", {})
		for k in out_in:
			_out[int(k)] = (out_in[k] as Array).map(func(x): return int(x))

	func canonical() -> int:
		return hash(JSON.stringify(to_save()))

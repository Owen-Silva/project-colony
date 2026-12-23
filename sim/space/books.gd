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
## A town with a charter is not put in books (refusal() says why): keep it awake.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const K := 1000                 # the books count in thousandths
const V := 1                    # version of the books' own shape
const KEEP := 4                 # sunrises the diary keeps: 3 full days
const MEALS_A_DAY := 5          # Colony: an adult eats every EAT_INTERVAL (a fifth of a day)
const MOOD_HIT := 8             # approval each family loses for a whole day without enough food...
const MOOD_FLOOR := 20          # ...never below this: nobody leaves or dies while the colony sleeps

## Why this planet cannot be put in books yet ("" = it can). Its money moves in the hourly steps of the companies, the
## market, the bank and the taxes, and each step depends on the one before: a daily total cannot give back the same
## coins. Such a town stays awake. If it is put to sleep all the same it is held still: nothing is counted.
static func refusal(sim) -> String:
	for p in sim.players:
		if p.colony != null and _chartered(p.colony):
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
	var pop: int = c.population()
	var rate := _zeros()
	var grow := 0
	var pop_avg := pop * K
	if rows.size() >= 2:
		var a: Array = rows[0]
		var b: Array = rows[rows.size() - 1]
		var days: int = maxi(1, int(b[0]) - int(a[0]))
		for r in Defs.RES_COUNT:
			rate[r] = (int(b[2 + r]) - int(a[2 + r])) * K / days
		grow = maxi(0, (int(b[1]) - int(a[1])) * K / days)
		var sum := 0
		for row in rows:
			sum += int(row[1])
		pop_avg = sum * K / rows.size()
	elif not last.is_empty():
		for r in Defs.RES_COUNT:
			rate[r] = int(last.rate[r])
		grow = int(last.grow)
		pop_avg = int(last.pop_avg)
	var stock: Array = []
	for r in Defs.RES_COUNT:
		stock.append(int(c.stock[r]) * K)
	return {"pid": int(c.pid), "still": 1 if _chartered(c) else 0, "stock": stock, "rate": rate,
		"cap": int(c.capacity()) * K, "room": int(c.food_room()) * K, "beds": int(c.housing_capacity()) * K,
		"pop": pop * K, "pop0": pop * K, "pop_avg": pop_avg, "grow": grow, "hungry": 0}

static func _zeros() -> Array:
	var out: Array = []
	out.resize(Defs.RES_COUNT)
	out.fill(0)
	return out

# --- Asleep: the days ----------------------------------------------------------------------------------------------

## One day of an asleep colony.
static func day(books: Dictionary) -> void:
	_step(books, Defs.DAY_TICKS)

## Counts the whole days that have passed once the colony has slept `ticks` in all. Calling it every turn, once a day or
## only at the end gives the same books: the piece of a day left over is counted by land().
static func catch_up(books: Dictionary, ticks: int) -> void:
	while int(books.ticks) + Defs.DAY_TICKS <= ticks:
		day(books)

static func _step(books: Dictionary, ticks: int) -> void:
	books.ticks = int(books.ticks) + ticks
	for t in books.towns:
		if int(t.still) == 0:
			_step_town(t, ticks)

static func _step_town(t: Dictionary, ticks: int) -> void:
	var stock: Array = t.stock
	var rate: Array = t.rate
	var miss := maxi(0, (int(t.pop) - int(t.pop_avg)) * MEALS_A_DAY * ticks / Defs.DAY_TICKS)   # meals of those who came since
	var total := 0
	var food := 0
	var up := 0
	var up_food := 0
	for r in Defs.RES_COUNT:
		var d: int = int(rate[r]) * ticks / Defs.DAY_TICKS
		var meal := int(Defs.MEAL_VALUE[r])
		if d < 0:
			var left: int = int(stock[r]) + d
			if left < 0:
				miss += -left * meal      # what this food can no longer give comes out of the others
				left = 0
			stock[r] = left
		elif meal > 0:
			up_food += d
		else:
			up += d
		total += int(stock[r])
		if meal > 0:
			food += int(stock[r])
	# Storage: the game keeps the food room free of everything else.
	var free := maxi(0, int(t.cap) - total)
	var may := mini(up, maxi(0, free - maxi(0, int(t.room) - food)))
	var may_food := mini(up_food, free - may)
	for r in Defs.RES_COUNT:
		var d: int = int(rate[r]) * ticks / Defs.DAY_TICKS
		if d > 0:
			stock[r] = int(stock[r]) + (d * may_food / up_food if int(Defs.MEAL_VALUE[r]) > 0 else d * may / up)
	for r in Defs.FOOD_EAT_ORDER:
		if miss <= 0:
			break
		var meal := int(Defs.MEAL_VALUE[r])
		var n := mini(int(stock[r]), (miss + meal - 1) / meal)
		stock[r] = int(stock[r]) - n
		miss -= n * meal
	if miss > 0:
		t.hungry = int(t.hungry) + ticks          # no food left: nobody comes, the mood drops, nobody dies
		return
	var top := maxi(int(t.pop), mini(int(t.beds), Defs.POP_MAX * K))
	t.pop = mini(top, int(t.pop) + int(t.grow) * ticks / Defs.DAY_TICKS)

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

## read() on a worker thread. start() on any turn, land the result on the turn everybody agreed on: take() waits when
## the worker is not finished, so a slow machine lands on the same turn as a fast one.
class Reader extends RefCounted:
	var _task := -1
	var _text := ""
	var _out := {}

	func start(text: String) -> void:
		_text = text
		_task = WorkerThreadPool.add_task(_work, false, "wake a colony")

	func _work() -> void:
		_out = load("res://sim/space/books.gd").read(_text)

	func done() -> bool:
		return _task < 0 or WorkerThreadPool.is_task_completed(_task)

	func take() -> Dictionary:
		if _task >= 0:
			WorkerThreadPool.wait_for_task_completion(_task)
			_task = -1
		_text = ""
		return _out

	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE and _task >= 0:
			WorkerThreadPool.wait_for_task_completion(_task)

static func wake(text: String, books: Dictionary, ticks := -1) -> Dictionary:
	return land(read(text), books, ticks)

## The short part of waking: the Sim built from the reading, then the totals applied. `ticks` = how long it slept in all
## (-1 = the days the books have counted). Returns {"sim": Sim or null, "why": "" or the reason, "news": what changed}.
static func land(reading: Dictionary, books: Dictionary, ticks := -1) -> Dictionary:
	if String(reading.get("why", "nothing read")) != "":
		return {"sim": null, "why": String(reading.get("why", "nothing read")), "news": {}}
	var s = Sim.new()
	s.from_dict(reading.sim)
	return {"sim": s, "why": "", "news": apply(s, books, ticks)}

## The totals onto a Sim just read back. Nothing at all when no time has passed.
static func apply(sim, books: Dictionary, ticks := -1) -> Dictionary:
	var slept: int = int(books.ticks) if ticks < 0 else ticks
	catch_up(books, slept)
	if int(books.ticks) < slept:
		_step(books, slept - int(books.ticks))
	var news := {"ticks": slept, "towns": []}
	if slept <= 0:
		return news
	calendar(sim, slept)
	for p in sim.players:
		if p.colony == null:
			continue
		var t := _town_of(books, int(p.colony.pid))
		if not t.is_empty() and int(t.still) == 0:
			news.towns.append(_apply_town(p.colony, t))
	return news

static func _apply_town(c, t: Dictionary) -> Dictionary:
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
	var came := 0
	for i in (int(t.pop) - int(t.pop0)) / K:
		var before: int = c.agents.size()
		c.add_colonists(1)
		if c.agents.size() == before:
			break
		came += 1
	var hungry: int = int(t.hungry) / Defs.DAY_TICKS
	if hungry > 0 and c.cit != null:
		for hid in c.cit.hh.ids():
			var a := int(c.cit.hh.approval[hid])
			c.cit.hh.approval[hid] = mini(a, maxi(MOOD_FLOOR, a - MOOD_HIT * hungry))
	return {"pid": int(c.pid), "goods": goods, "came": came, "hungry_days": hungry}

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
static func calendar(sim, ticks: int) -> void:
	var t: int = int(sim.day_time) + ticks
	sim.day_time = t % Defs.DAY_TICKS
	sim.day += t / Defs.DAY_TICKS
	if sim.weather_on:
		sim.wx_cal += ticks                          # the season follows the calendar
	if t >= Defs.DAY_TICKS and sim.sun_pending:
		sim._sun_start()                             # "/sun on" waits for a sunrise, and one has passed
	var n: int = ticks / Defs.DAY_TICKS
	for p in sim.players:
		if p.colony != null and p.colony.cit != null:
			shift_days(p.colony.cit, n)

## Every stored calendar day of a citizens town, n days on. Values that mean "none" or "never" stay.
static func shift_days(cit, n: int) -> void:
	if n == 0:
		return
	cit.gov.pay_day = _on(cit.gov.pay_day, n, 0)
	cit._mk_day = _on(cit._mk_day, n, 0)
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
	var _rows := {}      # pid -> [[day, people, stock of each good...], ...], oldest first

	## Call after each step. One compare on every tick that is not a sunrise.
	func note(sim) -> void:
		if sim.day == _day:
			return
		var first := _day < 0
		_day = sim.day
		if first and int(sim.day_time) != 0:
			return           # put on in the middle of a day: the next sunrise is the first full one
		for p in sim.players:
			var c = p.colony
			if c == null:
				continue
			var row: Array = [_day, int(c.population())]
			for r in Defs.RES_COUNT:
				row.append(int(c.stock[r]))
			var list: Array = _rows.get(int(c.pid), [])
			list.append(row)
			if list.size() > KEEP:
				list.pop_front()
			_rows[int(c.pid)] = list

	func rows(pid: int) -> Array:
		return _rows.get(pid, [])

	func to_save() -> Dictionary:
		var out := {}
		for pid in _rows:
			out[str(pid)] = _rows[pid].duplicate(true)
		return {"day": _day, "rows": out}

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

	func canonical() -> int:
		return hash(JSON.stringify(to_save()))

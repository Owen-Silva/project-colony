extends RefCounted
## Lane space-books: an empty colony on another planet sleeps. Its Sim is put away as text, and simple totals (the
## books) are counted for it until somebody comes back. Nothing here is wired into the turn loop: the Universe calls it.
## Everything in the books is a whole number (goods and people in thousandths), keys are read in sorted order and there
## are no dice, so every machine counts the same.
##
##   diary.note(sim)              after each step of an away colony (Diary below): one compare, a copy at each sunrise
##   sleep(sim, diary, last)      -> {"text", "hash", "books"}
##
## A town with a charter is not put in books (refusal() says why): keep it awake.

const Defs = preload("res://sim/defs.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const K := 1000                 # the books count in thousandths
const V := 1                    # version of the books' own shape
const KEEP := 4                 # sunrises the diary keeps: 3 full days
const MEALS_A_DAY := 5          # Colony: an adult eats every EAT_INTERVAL (a fifth of a day)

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

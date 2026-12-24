extends RefCounted
## Lane space-books: a colony put to sleep, counted in totals and woken again (sim/space/books.gd).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Books = preload("res://sim/space/books.gd")
const Families = preload("res://sim/families.gd")
const Levels = preload("res://sim/levels.gd")
const Charter = preload("res://tests/test_citizens_charter.gd")

const SEED := 4242

static func _run(s, ticks: int, diary = null) -> void:
	for i in ticks:
		s.step()
		if diary != null:
			diary.note(s)

## The first few places where two saved states differ.
static func _differs(a, b, path: String) -> String:
	if typeof(a) != typeof(b):
		return " " + path
	if a is Dictionary:
		var out := ""
		for k in a:
			if out.length() > 3000:
				break
			out += " %s.%s missing" % [path, k] if not b.has(k) else _differs(a[k], b[k], "%s.%s" % [path, k])
		return out
	if a is Array:
		if a.size() != b.size():
			return " %s size %d/%d" % [path, a.size(), b.size()]
		var out := ""
		for i in a.size():
			if out.length() > 3000:
				break
			out += _differs(a[i], b[i], "%s[%d]" % [path, i])
		return out
	if a is String and String(a).contains("Day "):
		return ""                                # the town's diary for people to read: the day is written in the text
	return "" if a == b else " %s %s/%s" % [path, str(a), str(b)]

func test_sleep_leaves_the_sim_alone_and_its_text_reads_back(t) -> void:
	var s = Charter._town(SEED)
	_run(s, 700)
	var h: int = s.state_hash()
	var bed: Dictionary = Books.sleep(s)
	t.check(s.state_hash() == h and int(bed.hash) == h, "going to sleep changes nothing in the Sim")
	var back = Sim.new()
	t.check(SaveSystem.from_json(String(bed.text), back) == "" and back.state_hash() == h, "the text reads back to the same hash")
	t.check(Books.to_text(back) == String(bed.text), "and writes the same text again")
	t.check(Books.refusal(s) == "", "a town without a charter can be put in books")

func test_the_diary_keeps_the_last_sunrises(t) -> void:
	var s = Charter._town(SEED)
	var diary = Books.Diary.new()
	diary.note(s)
	var pid: int = s.colony.pid
	t.check(diary.rows(pid).is_empty(), "put on in the middle of a day: no row yet")
	var seen: Array = []
	for i in Books.KEEP + 2:
		s.day_time = Defs.DAY_TICKS - 2    # a short day: only the sunrise matters here
		s.step()
		diary.note(s)
		s.step()
		diary.note(s)
		seen.append(int(s.colony.stock[Defs.Res.FOOD]))
		_run(s, 40, diary)
	var rows: Array = diary.rows(pid)
	t.check(rows.size() == Books.KEEP, "%d rows are kept (got %d)" % [Books.KEEP, rows.size()])
	if rows.size() == Books.KEEP:
		t.check(int(rows[-1][0]) == s.day and int(rows[0][0]) == s.day - Books.KEEP + 1, "one row a day, the newest last")
		t.check(int(rows[-1][2 + Defs.Res.FOOD]) == seen[-1], "a row is the stock at that sunrise")
		var b: Dictionary = Books.open(s, diary)
		var logs: int = Defs.Res.LOGS
		var net: int = int(rows[-1][2 + logs]) - int(rows[0][2 + logs])
		var made: int = int(rows[-1][2 + Defs.RES_COUNT + logs]) - int(rows[0][2 + Defs.RES_COUNT + logs])
		t.check(int(b.towns[0].use[logs]) == maxi(0, made - net) * Books.K / (Books.KEEP - 1), "what is used up a day is the average of those days")
	var d2 = Books.Diary.new()
	d2.from_save(JSON.parse_string(JSON.stringify(diary.to_save())))
	t.check(d2.canonical() == diary.canonical(), "the diary saves and loads")
	var bk: Dictionary = Books.open(s, diary)
	t.check(Books.books_hash(Books.from_save(JSON.parse_string(JSON.stringify(bk)))) == Books.books_hash(bk), "the books save and load")

func test_sleep_and_wake_at_once_is_the_same_colony(t) -> void:
	var s = Charter._town(SEED)
	_run(s, 700)
	var bed: Dictionary = Books.sleep(s)
	var up: Dictionary = Books.wake(String(bed.text), bed.books, 0)
	t.check(String(up.why) == "" and up.sim.state_hash() == int(bed.hash), "no time asleep: the same hash")
	_run(s, 300)
	_run(up.sim, 300)
	t.check(up.sim.state_hash() == s.state_hash(), "and it plays on as the one that never slept")
	t.check(String(Books.wake("{}", bed.books, 0).why) != "", "a text that is no colony is refused with a reason")

func test_the_worker_lands_the_same_colony(t) -> void:
	var s = Charter._town(SEED)
	_run(s, 700)
	var bed: Dictionary = Books.sleep(s)
	var ticks: int = 5 * Defs.DAY_TICKS + 321
	var a: Dictionary = Books.wake(String(bed.text), bed.books.duplicate(true), ticks)
	var rd = Books.Reader.new()
	rd.start(String(bed.text))
	var b: Dictionary = Books.land(rd.take(), bed.books.duplicate(true), ticks)
	t.check(b.why == "" and a.sim.state_hash() == b.sim.state_hash() and a.news == b.news, "with and without the worker: the same hash and news")
	var early: Dictionary = bed.books.duplicate(true)
	for i in 6:
		Books.catch_up(early, i * Defs.DAY_TICKS + 5)
	t.check(Books.wake(String(bed.text), early, ticks).sim.state_hash() == a.sim.state_hash(), "counted day by day or all at the end: the same")

## Everything due on a calendar day must be as far off as before. One twin sleeps a piece of a day, the other three days
## and that piece, both with nothing changing in the stores. They must then play the same: with the three days taken off
## again the hashes agree. A new stored day that shift_days does not know breaks this.
func test_the_calendar_moves_without_anything_firing_twice(t) -> void:
	var s = Charter._town(SEED)
	_run(s, 2 * Defs.DAY_TICKS)
	var bed: Dictionary = Books.sleep(s)
	for town in bed.books.towns:
		town.still = 1
	var piece: int = Defs.DAY_TICKS - s.day_time - 500 if s.day_time < Defs.DAY_TICKS - 500 else 100
	var a = Books.wake(String(bed.text), bed.books.duplicate(true), piece).sim
	var b = Books.wake(String(bed.text), bed.books.duplicate(true), 3 * Defs.DAY_TICKS + piece).sim
	t.check(b.day == a.day + 3 and b.day_time == a.day_time and b.tick == a.tick, "three days later on the calendar, the same tick")
	t.check(b.state_hash() != a.state_hash(), "the calendar is part of the hash")
	for k in 6:
		_run(a, 500)
		_run(b, 500)
		var day: int = b.day
		b.day -= 3
		Books.shift_days(b.colony.cit, -3)
		# The families' notes are text with the day written in ("Day 6 05:24 ..."), so they differ by design.
		var da: Dictionary = a.to_dict()
		var db: Dictionary = b.to_dict()
		da.citizens.hh.erase("reasons")
		db.citizens.hh.erase("reasons")
		var where := _differs(da, db, "sim")
		var same := where == ""
		b.day = day
		Books.shift_days(b.colony.cit, 3)
		t.check(same, "%d ticks awake: nothing fired early, late or twice%s" % [(k + 1) * 500, "" if same else ": " + where])
		if not same:
			break

func test_wake_after_days_plays_and_saves(t) -> void:
	for start in ["town", "landing"]:
		var s
		if start == "town":
			s = Charter._town(SEED)
		else:
			Sim.citizens_new_worlds = true
			s = Sim.new()
			s.new_game(SEED)
			Sim.citizens_new_worlds = false
		var diary = Books.Diary.new()
		diary.note(s)
		for k in 3:
			_run(s, 1500, diary)
			s.day_time = Defs.DAY_TICKS - 1
			_run(s, 1, diary)
		var bed: Dictionary = Books.sleep(s, diary)
		for days in [0, 1, 10, 60]:
			var up: Dictionary = Books.wake(String(bed.text), bed.books.duplicate(true), days * Defs.DAY_TICKS)
			var w = up.sim
			var what := "%s after %d days" % [start, days]
			t.check(w.day == s.day + days, "%s: the calendar is at today" % what)
			var low := 0
			for r in Defs.RES_COUNT:
				low = mini(low, int(w.colony.stock[r]))
			t.check(low == 0 and w.colony.stock_total() <= maxi(s.colony.stock_total(), w.colony.capacity()), "%s: nothing below 0 or over the storage" % what)
			t.check(w.colony.population() >= s.colony.population(), "%s: nobody died" % what)
			t.check(w.colony.cit == null or w.colony.cit.check_ledger() == "", "%s: every good has one owner" % what)
			_run(w, 3000)
			var back = Sim.new()
			t.check(SaveSystem.from_json(SaveSystem.to_json(w, 1), back) == "" and back.state_hash() == w.state_hash(), "%s: 3,000 ticks on it saves and loads the same" % what)

## Who is born or comes while the planet sleeps is as old as on one that plays: dated from its clock, not from its first day.
func test_the_ages_of_who_came_asleep(t) -> void:
	var s = Charter._town(SEED)
	_run(s, 700)
	var c = s.colony
	var home := {}
	for b in c.buildings:
		if home.is_empty() and b.done and int(Levels.row(b).get("beds", 0)) >= 3:
			home = b
	t.check(not home.is_empty(), "the town has a home with three beds")
	if home.is_empty():
		return
	for i in c.agents.size():
		c.agents[i].sh = int(home.id) if i < 2 else 0        # a couple with a free bed
	var had := {}
	for a in c.agents:
		had[int(a.id)] = true
	var bed: Dictionary = Books.sleep(s)
	var town: Dictionary = bed.books.towns[0]
	town.still = 0
	town.kids = Books.K
	town.pop = int(town.pop0) + 4 * Books.K
	var w = Books.wake(String(bed.text), bed.books, 1).sim
	var kids := 0
	var came := 0
	for a in w.colony.agents:
		if had.has(int(a.id)):
			continue
		if int(a.ls) == Families.CHILD:
			kids += 1
			t.check(int(a.born) == s.tick - 1, "the child is born today: %d, the planet's clock is at %d" % [int(a.born), s.tick])
		else:
			came += 1
			t.check(int(a.born) == int(Families.arrival_fields(s.tick - 1, int(a.id)).born), "newcomer %d has the age of one who comes today" % int(a.id))
	t.check(kids == 1 and came >= 1, "a child and newcomers: %d and %d" % [kids, came])

## The rules of one day, on books written by hand.
func test_a_day_in_the_books(t) -> void:
	var K: int = Books.K
	var town := {"pid": 0, "still": 0, "stock": Books._zeros(), "make": Books._zeros(), "use": Books._zeros(), "cap": 100 * K,
		"room": 20 * K, "beds": 12 * K, "pop": 10 * K, "pop0": 10 * K, "eat": 5 * K, "grow": 1 * K, "hungry": 0,
		"cribs": 1 * K, "born": 0, "kids": 0}
	var F: int = Defs.Res.FOOD
	var L: int = Defs.Res.LOGS
	town.stock[F] = 80 * K
	town.stock[L] = 5 * K
	town.make[L] = 40 * K
	town.use[L] = 10 * K
	var bk := {"v": 1, "ticks": 0, "towns": [town]}
	Books.day(bk)
	t.check(int(town.stock[F]) == 30 * K and int(town.stock[L]) == 40 * K, "ten people eat fifty meals, the logs come in")
	t.check(int(town.pop) == 11 * K, "one settler came")
	Books.day(bk)
	t.check(int(town.stock[F]) == 0 and int(town.pop) == 11 * K and int(town.hungry) == Defs.DAY_TICKS, "no food: nobody comes, the day counts as hungry")
	town.make[F] = 60 * K
	town.stock[F] = 60 * K
	town.stock[L] = 90 * K
	Books.day(bk)
	t.check(int(town.stock[L]) == 80 * K, "goods stop at the storage with the food room kept")
	t.check(int(town.stock[F]) == 20 * K and int(town.pop) == 12 * K, "and the food fills its room")
	for i in 5:
		Books.day(bk)
	t.check(int(town.pop) == 12 * K, "no more people than beds")
	t.check(int(town.stock[F]) + int(town.stock[L]) == 100 * K, "a full town stays full")
	town.cap = 2000 * K
	town.stock[F] = 900 * K
	town.cribs = 2 * K
	town.born = 1 * K
	for i in 3:
		Books.day(bk)
	t.check(int(town.kids) == 2 * K and int(town.pop) == 14 * K, "children come while there is food and a free bed at home")

func test_200_sleeps_keep_the_memory_flat(t) -> void:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(SEED)
	Sim.citizens_new_worlds = false
	_run(s, 200)
	var books := {}
	var text := ""
	var mem := 0
	var objs := 0
	for i in 200:
		var bed: Dictionary = Books.sleep(s, null, books)
		books = bed.books
		text = String(bed.text)
		s = null
		s = Books.wake(text, books.duplicate(true), 900).sim
		_run(s, 2)
		if i == 19:
			mem = int(Performance.get_monitor(Performance.MEMORY_STATIC))
			objs = int(Performance.get_monitor(Performance.OBJECT_COUNT))
	var up := int(Performance.get_monitor(Performance.MEMORY_STATIC)) - mem
	t.check(up < 2000000, "180 more sleeps: memory up by %d bytes" % up)
	t.check(int(Performance.get_monitor(Performance.OBJECT_COUNT)) - objs < 50, "and no objects left behind")

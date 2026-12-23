extends RefCounted
## Lane space-books: a colony put to sleep, counted in totals and woken again (sim/space/books.gd).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Books = preload("res://sim/space/books.gd")
const Charter = preload("res://tests/test_citizens_charter.gd")

const SEED := 4242

static func _run(s, ticks: int, diary = null) -> void:
	for i in ticks:
		s.step()
		if diary != null:
			diary.note(s)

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
	for i in 6:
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
		t.check(int(rows[3][0]) == s.day and int(rows[0][0]) == s.day - 3, "one row a day, the newest last")
		t.check(int(rows[3][2 + Defs.Res.FOOD]) == seen[5], "a row is the stock at that sunrise")
		var b: Dictionary = Books.open(s, diary)
		t.check(int(b.towns[0].rate[Defs.Res.FOOD]) == (seen[5] - seen[2]) * Books.K / 3, "the books' rate is the average of those days")
	var d2 = Books.Diary.new()
	d2.from_save(JSON.parse_string(JSON.stringify(diary.to_save())))
	t.check(d2.canonical() == diary.canonical(), "the diary saves and loads")
	var bk: Dictionary = Books.open(s, diary)
	t.check(Books.books_hash(Books.from_save(JSON.parse_string(JSON.stringify(bk)))) == Books.books_hash(bk), "the books save and load")

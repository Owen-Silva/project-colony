extends RefCounted
## lane cit-ui2: the People card's Why lines in plain words (ui/cit_why.gd), raw scores in the hover only.

const CitWhy = preload("res://ui/cit_why.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")

const LOG := [
	"Day 1 09:40 plans a forager: grows 3 of the 12 meals a day it eats",
	"Day 1 10:16 adult #3: gather logs by hand, worth 41840 a day (next best: gather food by hand, 30000). Food 40% covered without them.",
	"Day 1 14:00 adult #3: build their forager, worth 1403136 a day (next best: gather logs by hand, 41840). Food 40% covered without them.",
	"Day 1 15:25 finished its forager",
	"Day 2 06:10 adult #2: work their forager, worth 91 a day (next best: gather food by hand, 50). Food 70% covered without them.",
	"Day 2 06:20 elder #5: join the works crew, worth 120 a day (next best: rest, 0). Food 30% covered without them.",
]

func test_cit_why_plain_words(t) -> void:
	var out: Array = CitWhy.lines(LOG, {})
	t.check(out.size() == LOG.size(), "one line per reason: %d" % out.size())
	for pair in out:
		var s := String(pair[0])
		for raw in ["1403136", "41840", "30000", "worth", "next best"]:
			t.check(not s.contains(raw), "raw score '%s' left in: %s" % [raw, s])
		for ch in s:
			t.check(PixelFont.GLYPHS.has(ch) or PixelFont.EXTRA.has(ch), "glyph '%s' missing (%s)" % [ch, s])
	# newest first; the day shows on its newest line only
	t.check(String(out[0][0]).begins_with("Day 2 06:20 Elder #5 joins the works crew: short of food, paid in food; "), "crew: %s" % out[0][0])
	t.check(String(out[1][0]).begins_with("06:10 Adult #2 works their forager: food only 70% covered; well ahead of gathering food by hand"), "work: %s" % out[1][0])
	t.check(String(out[2][0]) == "Day 1 15:25 Finished its forager", "finished: %s" % out[2][0])
	var b := String(out[3][0])
	t.check(b == "14:00 Adult #3 builds their forager: short of food (grows 3 of 12 meals a day); far ahead of gathering logs by hand", "build: %s" % b)
	t.check(String(out[3][1]).contains("1403136") and String(out[3][1]).begins_with("Day 1 14:00 "), "hover keeps the scores and day: %s" % out[3][1])
	t.check(String(out[4][0]).contains("logs for their forager") and String(out[4][0]).contains("ahead of gathering food by hand"), "gather: %s" % out[4][0])
	t.check(String(out[5][0]) == "09:40 Plans a forager: short of food (grows 3 of 12 meals a day)", "plan: %s" % out[5][0])
	t.check(String(out[0][0]).ends_with("nothing else was worth the time"), "next best rest: %s" % out[0][0])
	t.check(CitWhy.lines(LOG, {}, 2).size() == 2, "cap keeps the newest")

func test_cit_why_reasons_and_fallbacks(t) -> void:
	t.check(CitWhy.plain_reason("no home of its own (4 people)") == "no roof of its own", "no home")
	t.check(CitWhy.plain_reason("5 people, 4 beds") == "not enough beds (4 for 5 people)", "beds")
	t.check(CitWhy.plain_reason("logs short 3 market days running") == "the market is short of logs", "short")
	t.check(CitWhy.plain_reason("something new") == "something new", "unknown passes through")
	# build with no plan line in the log: the live card's plan, else the kind's class
	var one := ["Day 3 08:00 adult #1: build their shelter, worth 500 a day (next best: gather food by hand, 400). Food 100% covered without them."]
	var a: Array = CitWhy.lines(one, {"plan": {"kind": "shelter", "reason": "no home of its own (3 people)"}})
	t.check(String(a[0][0]).contains("no roof of its own") and String(a[0][0]).contains("ahead of gathering food by hand"), "card plan: %s" % a[0][0])
	a = CitWhy.lines(one, {})
	t.check(String(a[0][0]).contains("needs a home"), "kind class: %s" % a[0][0])
	a = CitWhy.lines(["Day 3 09:00 home waits: food only 20% covered (food first)", "no stamp line"], {})
	t.check(String(a[0][0]) == "No stamp line" and String(a[1][0]) == "Day 3 09:00 Home waits: food comes first (only 20% covered)", "others: %s" % [a])

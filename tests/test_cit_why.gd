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
	var texts: Array = out.map(func(p): return String(p[0]))
	t.check(out.size() == LOG.size() + 2, "one row per reason + a row per day: %d %s" % [out.size(), texts])
	for pair in out:
		var s := String(pair[0])
		for raw in ["1403136", "41840", "30000", ", worth ", "next best", "covered", "ahead of", "level with"]:
			t.check(not s.contains(raw), "raw score '%s' left in: %s" % [raw, s])
		for ch in s:
			t.check(PixelFont.GLYPHS.has(ch) or PixelFont.EXTRA.has(ch), "glyph '%s' missing (%s)" % [ch, s])
		t.check(s.length() <= 124, "at most two lines at 1280x720: %d %s" % [s.length(), s])
	if out.size() != 8:
		return
	# newest first; a "Day N" row before each day's lines
	t.check(texts[0] == "Day 2" and texts[3] == "Day 1", "day rows: %s" % [texts])
	t.check(texts[1] == "Elder #5 joins the works crew: the crew pays in food, and without that the family goes short of food. No other work paid.", "crew: %s" % texts[1])
	t.check(texts[2] == "Adult #2 works their forager: without them the family has 70% of its food. Worth much more than gathering food.", "work: %s" % texts[2])
	t.check(texts[4] == "Finished its forager", "finished: %s" % texts[4])
	t.check(texts[5] == "Adult #3 builds their forager: short of food. Worth far more than gathering logs.", "build: %s" % texts[5])
	t.check(String(out[5][1]).contains("1403136") and String(out[5][1]).begins_with("Day 1 14:00 "), "hover keeps the scores and day: %s" % out[5][1])
	t.check(texts[6] == "Adult #3 gathers logs by hand: logs for their forager. Worth more than gathering food.", "gather: %s" % texts[6])
	t.check(texts[7] == "Plans a forager: short of food (grows 3 of 12 meals a day)", "plan: %s" % texts[7])
	t.check(CitWhy.lines(LOG, {}, 2).size() == 3, "cap keeps the newest 2 reasons (+ their day row)")

func test_cit_why_reasons_and_fallbacks(t) -> void:
	t.check(CitWhy.plain_reason("no home of its own (4 people)") == "no roof of its own", "no home")
	t.check(CitWhy.plain_reason("5 people, 4 beds") == "not enough beds (4 for 5 people)", "beds")
	t.check(CitWhy.plain_reason("4 people, 4 beds") == "room for a child (4 beds, all taken)",
		"a full home: no contradiction ('%s')" % CitWhy.plain_reason("4 people, 4 beds"))
	t.check(CitWhy.plain_reason("logs short 3 market days running") == "the market is short of logs", "short")
	t.check(CitWhy.plain_reason("something new") == "something new", "unknown passes through")
	# build with no plan line in the log: the live card's plan, else the kind's class
	var one := ["Day 3 08:00 adult #1: build their shelter, worth 500 a day (next best: gather food by hand, 400). Food 100% covered without them."]
	var a: Array = CitWhy.lines(one, {"plan": {"kind": "shelter", "reason": "no home of its own (3 people)"}})
	t.check(String(a[0][0]) == "Day 3" and String(a[1][0]) == "Adult #1 builds their shelter: no roof of its own. Worth more than gathering food.", "card plan: %s" % [a])
	a = CitWhy.lines(one, {})
	t.check(String(a[1][0]).contains("needs a home"), "kind class: %s" % [a])
	a = CitWhy.lines(["Day 3 09:00 home waits: food only 20% covered (food first)", "no stamp line"], {})
	t.check(a.size() == 3 and String(a[0][0]) == "No stamp line" and String(a[1][0]) == "Day 3" and String(a[2][0]) == "Their home waits: food comes first, and the family has only 20% of it", "others: %s" % [a])
	# v024-simp (item 14): the resting line in plain words (the sim's note from sim/citizens/choices.gd)
	a = CitWhy.lines(["Day 3 10:00 adult #3 rests: needs met, and nothing they could make is short at market. Food 100% covered."], {})
	t.check(a.size() == 2 and String(a[1][0]) == "Adult #3 is resting: has everything it needs", "resting: %s" % [a])

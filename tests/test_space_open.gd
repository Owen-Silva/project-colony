extends RefCounted
## Lane space-open: the way into space in a normal game. The four late researches open with the town charter, Skyscrapers
## and Arcologies stay shut with a true sentence, and no company founds an electronics plant or an alloy foundry itself.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Tech = preload("res://sim/tech.gd")
const Levels = preload("res://sim/levels.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Entry = preload("res://sim/econ/entry.gd")
const PayT = preload("res://tests/test_econ_pay.gd")
const TechScreen = preload("res://ui/tech_screen.gd")

const LATE := ["electronics", "space_alloys", "rocketry", "space_flight"]     # in the order their needs ask for
const NEED := "needs the town charter (Town Hall)"
const NOT_YET := "not in the game yet"

## Research as a normal town has it, with everything up to the charter's own page done.
static func _tree(tc) -> void:
	tc.levels_switch_on()
	for n in tc.nodes():
		if int(n.get("stage", 3)) <= 4:
			tc.done[String(n.id)] = true

func test_space_open_with_the_charter(t) -> void:
	var tc = Tech.new()
	_tree(tc)
	for id in LATE:
		t.check(tc.set_current(id) == NEED and tc.queue_add(id) == NEED, "%s before the charter: %s" % [id, tc.set_current(id)])
	tc.chartered = true
	t.check(tc.set_current("space_flight") == "needs Rocketry", "its own needs still count: %s" % tc.set_current("space_flight"))
	for id in LATE:
		t.check(tc.set_current(id) == "", "%s after the charter: %s" % [id, tc.set_current(id)])
		t.check(tc.add_points(tc.cost(id)) == [id], "%s is researched for its own points" % id)
	for id in ["skyscrapers", "arcologies"]:
		t.check(tc.set_current(id) == NOT_YET and tc.queue_add(id) == NOT_YET, "%s stays shut: %s" % [id, tc.set_current(id)])
	t.check(not tc.level_unlocked(6) and not tc.level_unlocked(7), "levels 6 and 7 stay shut")
	for kind in ["electronics_plant", "alloy_foundry", "launch_pad"]:
		t.check(tc.kind_unlocked(kind), "the town may build a %s" % kind)

## One order for the last card puts all four in line, in an order that works.
func test_space_open_queue(t) -> void:
	var tc = Tech.new()
	_tree(tc)
	tc.chartered = true
	t.check(tc.queue_add("space_flight") == "", "queued")
	var got: Array = []
	for i in 6:
		if tc.current != "":
			got += tc.add_points(tc.cost(tc.current) - tc.progress(tc.current))
	got.sort()
	var want := LATE.duplicate()
	want.sort()
	t.check(got == want, "all four done, one after another: %s" % [got])

## The real tabs and the real card: what they say, and that a press starts the research.
func test_space_open_screen(t) -> void:
	var s = Sim.new()
	s.new_game(4242)
	var tc = s.colony.tech
	_tree(tc)
	var ts = TechScreen.new()
	var sent: Array = []
	ts.command.connect(func(cmd): sent.append(cmd))
	ts.refresh(s)
	(ts.stage_tabs[8] as Button).pressed.emit()
	t.check(ts.stage_note.text == "After the town charter: Space alloys, Rocketry, Space flight. Not in the game yet: Arcologies.",
		"Space age before the charter: %s" % ts.stage_note.text)
	(ts.stage_tabs[6] as Button).pressed.emit()
	t.check(ts.stage_note.text == "After the town charter: Electronics. Not in the game yet: Skyscrapers.",
		"City before the charter: %s" % ts.stage_note.text)
	t.check(TechScreen.node_state(tc, "electronics") == TechScreen.State.LOCKED, "Electronics is shut")
	tc.chartered = true
	ts.refresh(s)
	t.check(ts.stage_note.text == "Open now: Electronics. Not in the game yet: Skyscrapers.", "City after it: %s" % ts.stage_note.text)
	(ts.cards["electronics"] as Button).pressed.emit()
	t.check(sent.size() == 1 and String(sent[0].type) == "research_set" and String(sent[0].node) == "electronics", "a press on the card: %s" % [sent])
	s.enqueue(sent[0])
	s.step()
	t.check(tc.current == "electronics" or tc.unlocked("electronics"), "the town researches it: '%s'" % tc.current)
	ts.free()

## Companies: a town that misses electronics and alloy badly, and an owner class with money to spend.
func test_space_open_no_company_founds_them(t) -> void:
	var s = PayT._town_signed()
	var c = s.colony
	var e = c.econ
	t.check(e != null and e.chartered() and not c.tech.sandbox, "setup: a normal town with its charter")
	var en = e.entry
	for kind in ["electronics_plant", "alloy_foundry"]:
		t.check(not c.econ_may_found(kind), "%s: not by a company" % kind)
		var si := -1
		for i in DE.SECTORS.size():
			if String(DE.SECTORS[i].kind) == kind:
				si = i
		var g: int = e.firms.s_g[si]
		var dem: int = e.market.dem_cat[g * DE.CAT_COUNT]
		var sh: int = e.market.short_bp[g]
		e.market.dem_cat[g * DE.CAT_COUNT] = 200000
		e.market.short_bp[g] = 9000
		en._scan(e)
		en._in_units.fill(1000000)
		en.blocked.fill(0)
		en._pool = 1 << 40
		en._bk = 0
		for i in DE.SECTORS.size():
			en._chosen[i] = 0 if i == si else Entry.MAX_PER_SECTOR      # nobody else enters now
		var ev: PackedInt64Array = en._eval(e, si, en._left[si], en._prod_n[si], en._pool, en._tax, true, en._wmx[si])
		t.check(not ev.is_empty() and ev[0] > 0, "setup: an owner would earn well with a %s: %s" % [kind, ev])
		var n0: int = e.firms.n
		e.sim = s                       # as in a tick: a round asks the town (econ.host()) what a company may found
		t.check(e.host() == c, "setup: the round asks this town")
		en._round(e)
		e.sim = null
		var made := 0
		for f in range(e.firms.n):
			made += 1 if int(e.firms.kind[f]) == si and int(e.firms.status[f]) != DE.FS_FREE else 0
		t.check(made == 0 and en._chosen[si] == 0 and e.firms.n == n0, "no company builds a %s" % kind)
		e.market.dem_cat[g * DE.CAT_COUNT] = dem
		e.market.short_bp[g] = sh
	en._clear_run()
	t.check(c.econ_may_found("bakery") and c.econ_may_found("steel_mill"), "everything else as before")
	c.tech.sandbox = true
	t.check(c.econ_may_found("alloy_foundry"), "in a sandbox a company may, as before")
	c.tech.sandbox = false

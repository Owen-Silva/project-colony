extends RefCounted
## Lane reach-3: "Remove boat" / "Remove plane" on a line in the lines window, and the command behind it (vessel_del):
## which vessel goes, where its goods go (counted before and after), save and hash with a vessel at sea, the refusals,
## and the row's own button pressed in a real Sim.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Lines = preload("res://sim/transport/lines.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const LinesPanel = preload("res://ui/transport/lines_panel.gd")
const TR = preload("res://tests/test_transport.gd")
const R2 = preload("res://tests/test_reach2.gd")

const LOGS := Defs.Res.LOGS

## [fake sim, transport, port a, port b, line id]: two barges on the river line a -> b, `logs` waiting at a.
static func _two(t, logs: int) -> Array:
	var w: Array = TR._river()
	t.check(w[1].apply_line(w[0], 0, TR._barge_cmd(w[2], w[3], 0, [], 2)) == Lines.R_OK, "a line with 2 barges")
	w[1].buffer_add(w[0], w[2], LOGS, logs)
	w.append(int(w[1].lines_of(0)[0].id))
	return w

static func _ids(tr, lid: int) -> Array:
	var out: Array = []
	for v in tr.vessels_of(0):
		if tr.works_on(v, lid):
			out.append(int(v.id))
	return out

static func _del(w: Array, p := 0) -> int:
	return w[1].apply_vessel_del(w[0], p, {"line": w[4]})

func test_docked_one_goes_first(t) -> void:
	var w := _two(t, 140)
	var s = w[0]
	var tr = w[1]
	TR._run_to(s, tr, 500)
	var ids := _ids(tr, w[4])
	t.check(int(tr.vessel(ids[0]).st) == Vessel.ST_SAILING and int(tr.vessel(ids[1]).hold[LOGS]) == 20, "one at sea, one docked with 20 logs")
	var before := TR._total(s, tr)
	var stock: Array = TR._col(s, 0).stock.duplicate()
	t.check(_del(w) == Lines.R_OK, "one barge taken off")
	t.check(_ids(tr, w[4]) == [ids[0]] and tr.vessels.size() == 1, "the docked one is gone at once")
	t.check(int(tr.buffer_of(w[2])[LOGS]) == 20, "its 20 logs are back at the dock (%d)" % int(tr.buffer_of(w[2])[LOGS]))
	t.check(TR._total(s, tr) == before and TR._col(s, 0).stock == stock, "no goods made or lost, nothing of its price back")
	TR._run_to(s, tr, 2121)
	t.check(int(tr.buffer_of(w[3])[LOGS]) == 120 and tr.lines_of(0).size() == 1, "the line runs on: 120 delivered")

## One coming home (tick 3521), one still on its way out that docks sooner (2261) but is home later: the first goes.
func test_at_sea_the_first_home_goes(t) -> void:
	var w := _two(t, 120)
	var s = w[0]
	var tr = w[1]
	TR._run_to(s, tr, 500)
	tr.buffer_add(s, w[2], LOGS, 120)
	TR._run_to(s, tr, 2200)
	var home := 0
	var out := 0
	for id in _ids(tr, w[4]):
		var v: Dictionary = tr.vessel(id)
		if int(v.st) == Vessel.ST_SAILING and int(v.to) == int(w[2]):
			home = id
		elif int(v.st) == Vessel.ST_SAILING:
			out = id
	if home == 0 or out == 0:
		t.check(false, "one bound for home and one bound out")
		return
	t.check(int(tr.vessel(out).t1) < int(tr.vessel(home).t1), "the one bound out docks sooner")
	t.check(_del(w) == Lines.R_OK and _ids(tr, w[4]) == [out], "the one that gets home first leaves the line")
	t.check(tr.vessels.size() == 2, "it still finishes its trip")
	TR._run_to(s, tr, int(tr.vessel(home).t1))
	t.check(tr.vessel(home).is_empty(), "and is gone when it lands")

func test_goods_at_sea_are_kept(t) -> void:
	var w := _two(t, 240)
	var s = w[0]
	var tr = w[1]
	TR._run_to(s, tr, 700)
	var ids := _ids(tr, w[4])
	t.check(int(tr.vessel(ids[0]).st) == Vessel.ST_SAILING and int(tr.vessel(ids[1]).st) == Vessel.ST_SAILING, "both at sea with 120 logs")
	var before := TR._total(s, tr)
	t.check(_del(w) == Lines.R_OK and _ids(tr, w[4]).size() == 1, "one taken off at sea")
	var bad := 0
	while s.tick < 6000:
		TR._run_to(s, tr, s.tick + 1)
		bad += 1 if TR._total(s, tr) != before else 0
	t.check(bad == 0, "no goods made or lost on any tick (%d bad)" % bad)
	t.check(tr.vessels.size() == 1 and int(tr.buffer_of(w[3])[LOGS]) == 240, "both loads delivered, one barge left")

## Turned back by a new bridge and then taken off: the goods land where the barge lands.
func test_turned_back_keeps_goods(t) -> void:
	var w := _two(t, 240)
	var s = w[0]
	var tr = w[1]
	var before := TR._total(s, tr)
	TR._run_to(s, tr, 500)
	s.world.decks[Defs.tkey(80, 100)] = true
	TR._run_to(s, tr, 700)
	t.check(int(tr.vessel(_ids(tr, w[4])[0]).wait) != 0, "turned back")
	t.check(_del(w) == Lines.R_OK, "one taken off")
	TR._run_to(s, tr, 4000)
	t.check(tr.vessels.size() == 1 and int(tr.buffer_of(w[2])[LOGS]) == 120, "its 120 logs are at the dock (%d)" % int(tr.buffer_of(w[2])[LOGS]))
	t.check(TR._total(s, tr) == before, "no goods made or lost")

## Lane reach-fix: taken off at sea first, the bridge built after. It turns back like the one still on the line (it used
## to sail on through the bridge), also when the game was saved and loaded in between.
func test_taken_off_then_bridge(t) -> void:
	for k in 2:
		var w := _two(t, 240)
		var s = w[0]
		var tr = w[1]
		var before := TR._total(s, tr)
		TR._run_to(s, tr, 700)
		var was := _ids(tr, w[4])
		t.check(was.size() == 2 and not str(tr.to_dict()).contains("\"go\""), "nobody taken off: nothing extra in the save")
		t.check(_del(w) == Lines.R_OK, "one taken off at sea")
		var off := int(was[0]) if not _ids(tr, w[4]).has(int(was[0])) else int(was[1])
		if k == 1:
			tr = TR._reload(tr)
		s.world.decks[Defs.tkey(80, 100)] = true
		TR._run_to(s, tr, 1201)     # the lines are looked at every 600 ticks
		var back := 0
		for id in was:
			back += 1 if int(tr.vessel(id).wait) != 0 else 0
		t.check(back == 2, "both turn back at the new bridge (%d of 2)" % back)
		t.check(int(tr.vessel(off).to) == int(w[2]), "the one taken off sails back to its dock")
		TR._run_to(s, tr, 5000)
		t.check(tr.vessel(off).is_empty() and tr.vessels.size() == 1, "it is gone once it lands")
		t.check(TR._total(s, tr) == before and int(tr.buffer_of(w[3])[LOGS]) == 0, "no goods made or lost, none passed the bridge")
		var ids := []
		for v in tr.vessels_of(0):
			ids.append(int(v.line))
			t.check(not v.has("go"), "no mark left")
		t.check(ids == [int(w[4])], "the other one still has its line")

## Taken off, then the line is deleted: no vessel keeps the id of a line that is no more, no goods lost by the mark.
func test_taken_off_then_line_gone(t) -> void:
	var w := _two(t, 240)
	var s = w[0]
	var tr = w[1]
	TR._run_to(s, tr, 700)
	t.check(_del(w) == Lines.R_OK, "one taken off at sea")
	t.check(tr.apply_line_del(s, 0, {"line": w[4]}) == Lines.R_OK, "then the whole line")
	for v in tr.vessels_of(0):
		t.check(int(v.line) == 0 and not v.has("go"), "no line, no mark")
	TR._run_to(s, tr, 6000)
	t.check(tr.vessels.is_empty() and int(tr.buffer_of(w[3])[LOGS]) == 240, "both land their loads and go")

func test_refusals(t) -> void:
	var w := _two(t, 0)
	var tr = w[1]
	var was := TR._js(tr)
	t.check(_del(w, 1) == Lines.R_NOT_YOURS, "not yours")
	t.check(tr.apply_vessel_del(w[0], 0, {"line": 999}) == Lines.R_NO_LINE, "no such line")
	t.check(TR._js(tr) == was, "a refusal changes nothing")
	t.check(_del(w) == Lines.R_OK, "two barges: one goes")
	was = TR._js(tr)
	t.check(_del(w) == Lines.R_LAST and TR._js(tr) == was, "the last one stays")
	t.check(Lines.reason_text(Lines.R_LAST, DT.V_BARGE) == "The last boat: delete the line instead"
		and Lines.reason_text(Lines.R_LAST, DT.V_CARGO_PLANE) == "The last plane: delete the line instead", "the words")

## Saved and loaded with the removed barge still at sea: the same goods, the same hash, the same end.
func test_save_with_one_at_sea(t) -> void:
	var ends: Array = []
	for k in 2:
		var w := _two(t, 240)
		var s = w[0]
		var tr = w[1]
		TR._run_to(s, tr, 700)
		var h0 := str(tr.canonical())
		t.check(_del(w) == Lines.R_OK and str(tr.canonical()) != h0, "the hash sees it")
		if k == 1:
			var t2 = TR._reload(tr)
			t.check(str(t2.canonical()) == str(tr.canonical()), "same hash after loading")
			tr = t2
		TR._run_to(s, tr, 6000)
		ends.append([TR._js(tr), str(tr.canonical()), TR._total(s, tr)])
	t.check(ends[0] == ends[1], "loaded at sea ends as never saved")

## The whole game, through the command queue: two machines and one that loads the save agree.
func test_real_sim_hash_and_save(t) -> void:
	var sims: Array = []
	for k in 2:
		var w: Array = R2._with_line(t, DT.P_DOCK, DT.V_BARGE)
		var s = w[0]
		R2._stock(s, DT.V_BARGE, 1)
		s.enqueue(Commands.vessel(int(s.tick), int(w[1])))
		s.step()
		s.transport.buffer_add(s, int(s.transport.line(int(w[1])).a), LOGS, 240)
		for i in 400:
			s.step()
		var sea := 0
		for v in s.transport.vessels_of(0):
			sea += 1 if int(v.st) == Vessel.ST_SAILING else 0
		t.check(sea == 2, "both barges at sea (%d)" % sea)
		s.enqueue(Commands.vessel_del(int(s.tick), int(w[1])))
		s.step()
		t.check(R2._on_line(s, int(w[1])) == 1 and s.transport.vessels_of(0).size() == 2, "one left the line, still at sea")
		sims.append(s)
	t.check(sims[0].state_hash() == sims[1].state_hash(), "two machines agree")
	var b = Sim.new()
	b.from_dict(JSON.parse_string(JSON.stringify(sims[0].to_dict())))
	b.transport.water = R2.OpenWater.new()
	t.check(b.state_hash() == sims[0].state_hash(), "the save has the same hash")
	for i in 100:
		b.step()
		sims[0].step()
	t.check(b.state_hash() == sims[0].state_hash(), "and stays the same 100 ticks on")

func _remove_on(t, port_kind: int, vk: int, word: String) -> void:
	var w: Array = R2._with_line(t, port_kind, vk)
	var s = w[0]
	var lid: int = w[1]
	if lid == 0:
		return
	var p = LinesPanel.new()
	t.root.add_child(p)
	var sent: Array = []
	p.command.connect(func(c): sent.append(c); s.enqueue(c))
	p.open(s)
	var row = p.list_box.get_node("Line_%d" % lid)
	var rem: Button = row.get_node("Buttons/Remove")
	var note: Label = row.get_node("RemoveNote")
	var why := "The last %s: delete the line instead." % word

	# one on the line: grey, with the words the sim says for the same command
	t.check(rem.is_visible_in_tree() and rem.disabled and rem.text == "Remove %s" % word, "%s: one left: grey ('%s')" % [word, rem.text])
	t.check(note.visible and note.text == why, "%s: it says why ('%s')" % [word, note.text])
	s.events.clear()
	s.colony.events.clear()
	s.enqueue(Commands.vessel_del(int(s.tick), lid))
	s.step()
	t.check(why in (s.events + s.colony.events).map(func(e): return String(e)) and R2._on_line(s, lid) == 1, "%s: the sim refuses with the same words" % word)

	R2._stock(s, vk, 1)
	s.enqueue(Commands.vessel(int(s.tick), lid))
	s.step()
	R2._redraw(p)
	t.check(R2._on_line(s, lid) == 2 and not rem.disabled and not note.visible, "%s: two on the line: lit" % word)
	sent.clear()
	rem.pressed.emit()
	t.check(sent.size() == 1 and String(sent[0].type) == "vessel_del" and int(sent[0].line) == lid, "%s: one press sends one command (%s)" % [word, sent])
	R2._redraw(p)
	t.check(rem.disabled and rem.text == "Removing..." and row.get_node("Buttons/Add").text == "Add %s" % word, "%s: it waits for the sim ('%s')" % [word, rem.text])
	rem.pressed.emit()
	p.add_vessel(lid)
	t.check(sent.size() == 1, "%s: a second press while it waits sends nothing" % word)
	s.step()
	R2._redraw(p)
	t.check(R2._on_line(s, lid) == 1 and rem.disabled and rem.text == "Remove %s" % word and note.text == why, "%s: one left: grey again" % word)
	t.check(row.get_node("Text").text == p.line_text(s.transport.line(lid)), "%s: the row counts what the sim holds" % word)
	p.free()

func scene_test_reach3_remove_boat(t) -> void:
	_remove_on(t, DT.P_DOCK, DT.V_BARGE, "boat")

func scene_test_reach3_remove_plane(t) -> void:
	_remove_on(t, DT.P_AIRPORT, DT.V_CARGO_PLANE, "plane")

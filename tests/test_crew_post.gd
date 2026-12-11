extends RefCounted
## Lane crew-work: the Government roster's "where they work" line and the cit_post command (Owen puts a works crew
## member at a public building; bid 0 = back to auto). Pure tests on the real Sim with citizens on: every rule of
## cit_post (accept, each refusal), the pin surviving the crew auto fill (_staff_step) and colony.set_workers' -,
## back to auto, the building removed, leaving the crew, save / load with and without pins, canonical() and a
## lockstep pair (one machine gets the commands back from JSON) plus a save mid-run that plays on the same.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Families = preload("res://sim/families.gd")

const SEED := 31
var _keep: Array = []

func _world(seed := SEED):
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	_keep.append(s)
	s.new_game(seed)
	Sim.citizens_new_worlds = false
	for i in 3:
		s.step()
	return s

## Landed adults, ascending id.
func _adults(s) -> Array:
	var out: Array = []
	for a in s.colony.agents:
		if int(a.get("hh", 0)) != 0 and Families.can_work(a):
			out.append(int(a.id))
	out.sort()
	return out

## n adults made crew (test setup through the facade: as a family's choice would).
func _crew(s, n: int) -> Array:
	var cit = s.colony.cit
	cit.gov.crew_slots = maxi(int(cit.gov.crew_slots), n)
	var out: Array = []
	for aid in _adults(s):
		if out.size() >= n:
			break
		var a = s.colony.agent(aid)
		if int(a.b) != 0:
			continue
		cit.set_job(aid, DC.Job.CREW, 0)
		out.append(aid)
	return out

## A public building of `kind` placed near the landing; finished unless `site`.
func _build(s, kind: String, site := false) -> int:
	var h: Vector2i = s.colony.home
	for r in range(4, 30):
		for dy in range(-r, r + 1):
			for dx in [-r, r]:
				var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if s.colony.placement_error(kind, p.x, p.y) == "":
					var id: int = s.colony.place(kind, p.x, p.y)
					if id > 0:
						if not site:
							s.colony.debug_complete(id)
						return id
	return 0

func _post(s, aid: int, bid: int) -> String:
	return String(s.colony.cit.apply_command({"type": "cit_post", "tick": s.tick, "aid": aid, "bid": bid}))

func _host(s):
	return s.colony.cit_host

# --- The where line (pure) ------------------------------------------------------------------------------------

func test_where_text(t) -> void:
	var base := {"down": false, "shelter": false, "order": "", "site": "", "area": 0, "area_kind": "", "job": "",
		"jid": 0, "n": 0, "cap": 0, "pinned": false, "task": "", "res": "", "to": "", "to_site": false}
	var cases := [
		[{"job": "farm", "n": 2, "cap": 2}, "Farm (2/2 working)"],
		[{"job": "farm", "n": 1, "cap": 2, "pinned": true}, "Farm (1/2 working), kept here"],
		[{"job": "farm", "n": 1, "cap": 2, "shelter": true}, "Farm (1/2 working) - sheltering (night or storm)"],
		[{"job": "quarry", "n": 1, "cap": 2, "order": "area", "area": 2, "area_kind": "clear"},
			"Quarry (1/2 working) - work area 2: clear"],
		[{"task": "build", "to": "well", "to_site": true}, "Building the Well"],
		[{"order": "build", "site": "well"}, "Building the Well"],
		[{"task": "haul", "res": "logs", "to": "well", "to_site": true}, "Fetching logs for the Well"],
		[{"task": "haul", "res": "stone"}, "Hauling stone"],
		[{"task": "gather", "res": "stone"}, "Gathering stone"],
		[{"order": "area", "area": 2, "area_kind": "clear"}, "Work area 2: clear"],
		[{"shelter": true, "task": "shelter"}, "Sheltering (night or storm)"],
		[{"down": true}, "Hurt, can't work till healed"],
		[{}, "Idle"],
	]
	for c in cases:
		var w: Dictionary = base.duplicate()
		w.merge(c[0], true)
		var got := UiApi.where_text(w)
		t.check(got == String(c[1]), "where_text %s: '%s' (want '%s')" % [c[0], got, c[1]])
	t.check(UiApi.where_text({}) == "", "no facts (citizens off): empty")
	t.check(UiApi.crew_rows(null).is_empty() and UiApi.post_options(null, 1).buildings.is_empty(), "null sim: empty reads")

# --- cit_post rules -------------------------------------------------------------------------------------------

func test_cit_post_accept_and_refusals(t) -> void:
	var s = _world()
	var c = s.colony
	var crew := _crew(s, 3)
	t.check(crew.size() == 3, "3 crew made (%d)" % crew.size())
	if crew.size() < 3:
		return
	var farm := _build(s, "farm")
	var mill := _build(s, "woodcutter")
	var site := _build(s, "quarry", true)
	t.check(farm > 0 and mill > 0 and site > 0, "farm %d, woodcutter %d, quarry site %d placed" % [farm, mill, site])
	var a0 = c.agent(crew[0])
	# accept, through the sim's queue (routing + scope)
	s.enqueue({"type": "cit_post", "tick": s.tick, "aid": crew[0], "bid": farm})
	s.step()
	t.check(int(a0.b) == farm and int(c.building(farm).workers) >= 1 and _host(s).pin_of(crew[0]) == farm,
		"cit_post on the queue: at the farm and pinned (b %d, workers %d)" % [int(a0.b), int(c.building(farm).workers)])
	var w0 := int(c.building(farm).workers)
	# leaving the old building frees its spot
	t.check(_post(s, crew[0], mill) == "", "move to the woodcutter accepted")
	t.check(int(a0.b) == mill and int(c.building(farm).workers) == w0 - 1 and _host(s).pin_of(crew[0]) == mill,
		"the farm's spot is free again (%d -> %d), pinned at the woodcutter" % [w0, int(c.building(farm).workers)])
	# again at the same place: fine, no double count
	var wm := int(c.building(mill).workers)
	t.check(_post(s, crew[0], mill) == "" and int(c.building(mill).workers) == wm, "same post twice: no double count")
	# refusals, each with its reason
	var private_id := -1
	for aid in _adults(s):
		if not crew.has(aid):
			private_id = aid
			break
	t.check(_post(s, 999999, farm).contains("gone"), "a gone person")
	if private_id > 0:
		t.check(_post(s, private_id, farm).contains("Only the works crew"), "not crew")
	t.check(_post(s, crew[1], 999999).contains("building is gone"), "building gone")
	t.check(_post(s, crew[1], site).contains("not finished"), "unfinished site")
	var own := _build(s, "forager")
	c.building(own)["own"] = int(c.agent(crew[2]).get("hh", 0))
	t.check(_post(s, crew[1], own).contains("family staffs its own"), "family-owned")
	var a1 = c.agent(crew[1])
	a1["down"] = true
	t.check(_post(s, crew[1], farm).contains("hurt"), "hurt: can't work")
	a1["down"] = false
	var ls0 := int(a1.get("ls", 0))
	a1["ls"] = Families.CHILD
	t.check(_post(s, crew[1], farm).contains("Children"), "child")
	a1["ls"] = ls0
	# full: fill the woodcutter (cap 2) then a third is refused
	var cap := int(Defs.bdef("woodcutter").cap)
	var b = c.building(mill)
	while int(b.workers) < cap:
		b.workers += 1
	var r := _post(s, crew[1], mill)
	t.check(r.contains("full"), "full: '%s'" % r)
	t.check(int(a1.b) != mill, "a refusal changes nothing")

func test_pin_survives_staff_step_and_set_workers(t) -> void:
	var s = _world(SEED + 1)
	var c = s.colony
	var crew := _crew(s, 2)
	var farm := _build(s, "farm")
	if crew.size() < 2 or farm == 0:
		t.check(false, "setup: crew %d, farm %d" % [crew.size(), farm])
		return
	t.check(_post(s, crew[0], farm) == "" and _post(s, crew[1], farm) == "", "both crew posted to the farm")
	# Lane cit-idle3: public food fine by the reserve and the income (idle_mode bit 64 keeps food jobs' hands while the
	# public food is short; this test is about pins, not that).
	c.cit.pub[Defs.Res.FOOD] = int(c.cit.pub[Defs.Res.FOOD]) + 1000
	c.cit.gov.food_in = PackedInt32Array([0, 1000, 1000])
	var site := _build(s, "quarry", true)
	t.check(site > 0 and _host(s).staff_keep() >= 1, "a public site is open: the auto fill wants a free crew member")
	var h = _host(s)
	h._staff_step(h.STAFF_TICKS - 1)
	t.check(int(c.agent(crew[0]).b) == farm and int(c.agent(crew[1]).b) == farm,
		"_staff_step gives nobody back from a building where everyone is pinned")
	# control: without pins the same step gives one back
	_post(s, crew[1], 0)
	t.check(h.pin_of(crew[1]) == 0 and int(c.agent(crew[1]).b) == farm, "back to auto: unpinned, the job stays theirs")
	h._staff_step(h.STAFF_TICKS - 1)
	t.check(int(c.agent(crew[0]).b) == farm and int(c.agent(crew[1]).b) == 0,
		"the unpinned one is given back for the site, the pinned one stays")
	# set_workers' -: the unpinned leave first; only pinned left -> the newest goes and loses the pin
	_post(s, crew[1], farm)
	_post(s, crew[0], 0)
	c.set_workers(farm, 1)
	t.check(int(c.agent(crew[1]).b) == farm and int(c.agent(crew[0]).b) == 0, "set_workers - takes the unpinned first")
	c.set_workers(farm, 0)
	t.check(int(c.agent(crew[1]).b) == 0 and h.pin_of(crew[1]) == 0 and not h.pins.has(crew[1]),
		"Owen's own - on a building with only pinned workers: they go and the pin with them")

func test_pin_ends_when_building_goes_or_crew_leaves(t) -> void:
	var s = _world(SEED + 2)
	var c = s.colony
	var crew := _crew(s, 2)
	var farm := _build(s, "farm")
	var wc := _build(s, "woodcutter")
	if crew.size() < 2 or farm == 0 or wc == 0:
		t.check(false, "setup: crew %d, farm %d, woodcutter %d" % [crew.size(), farm, wc])
		return
	_post(s, crew[0], farm)
	_post(s, crew[1], wc)
	var r: String = c.deconstruct(farm)
	t.check(r == "", "farm removed ('%s')" % r)
	t.check(_host(s).pin_of(crew[0]) == 0 and int(c.agent(crew[0]).b) == 0, "the building went: no job, no pin")
	_host(s)._staff_step(_host(s).STAFF_TICKS - 1)
	t.check(not _host(s).pins.has(crew[0]), "the stale pin is pruned at the next staff step")
	c.cit.set_job(crew[1], DC.Job.NONE, 0)
	t.check(not _host(s).pins.has(crew[1]) and int(c.agent(crew[1]).get("gov", 0)) == 0, "left the crew: pin gone")

# --- Save / load / hash ---------------------------------------------------------------------------------------

func _strip_pins(v) -> void:
	if typeof(v) == TYPE_DICTIONARY:
		v.erase("pins")
		for k in v:
			_strip_pins(v[k])
	elif typeof(v) == TYPE_ARRAY:
		for x in v:
			_strip_pins(x)

func test_pins_save_load_and_canonical(t) -> void:
	var s = _world(SEED + 3)
	var crew := _crew(s, 2)
	var farm := _build(s, "farm")
	if crew.size() < 2 or farm == 0:
		t.check(false, "setup: crew %d, farm %d" % [crew.size(), farm])
		return
	t.check(not str(_host(s).canonical()).contains("pins"), "no pins: canonical() unchanged (older hashes hold)")
	_post(s, crew[0], farm)
	t.check(str(_host(s).canonical()).contains("pins"), "a pin is in canonical() (the lockstep hash)")
	var j := SaveSystem.to_json(s, 1)
	var b = Sim.new()
	_keep.append(b)
	var err := SaveSystem.from_json(j, b)
	t.check(err == "" and b.colony.cit_host.pin_of(crew[0]) == farm and b.state_hash() == s.state_hash(),
		"save / load keeps the pin and the hash (err '%s')" % err)
	for i in 300:
		s.step()
		b.step()
	t.check(b.state_hash() == s.state_hash(), "the loaded game plays on the same 300 ticks")
	# an older save (no pins key) loads with none
	var d = JSON.parse_string(j)
	_strip_pins(d.get("sim", {}).get("citizens"))   # the sim state sits under "sim"
	var o = Sim.new()
	_keep.append(o)
	var err2 := SaveSystem.from_json(JSON.stringify(d), o)
	t.check(err2 == "" and o.colony.cit_host != null and o.colony.cit_host.pins.is_empty(),
		"a save from before pins loads with none (err '%s')" % err2)

func test_cit_post_lockstep_json(t) -> void:
	var a = _world(SEED + 4)
	var b = _world(SEED + 4)
	var ca := _crew(a, 3)
	var cb := _crew(b, 3)
	var fa := _build(a, "farm")
	var fb := _build(b, "farm")
	t.check(ca == cb and fa == fb and fa > 0, "the pair set up alike")
	if ca.size() < 3 or fa == 0:
		return
	var cmds: Array = [
		{"type": "cit_post", "tick": a.tick, "aid": ca[0], "bid": fa},
		{"type": "cit_post", "tick": a.tick, "aid": ca[1], "bid": fa},
		{"type": "cit_post", "tick": a.tick + 400, "aid": ca[1], "bid": 0},
	]
	for cmd in cmds:
		a.enqueue(cmd.duplicate())
		b.enqueue(JSON.parse_string(JSON.stringify(cmd)))     # numbers back as floats, as off the wire
	var ok := true
	var saves: Array = []
	for i in 900:
		a.step()
		b.step()
		if i % 150 == 0:
			if i > 400:                  # after the last post ran (queued commands aren't in a save)
				saves.append(SaveSystem.to_json(a, 1))
			if a.state_hash() != b.state_hash():
				ok = false
				t.check(false, "state_hash differs at tick %d" % a.tick)
				break
	t.check(ok and a.state_hash() == b.state_hash(), "lockstep pair: same state after the posts (JSON copies on one)")
	t.check(a.colony.cit_host.pin_of(ca[0]) == fa or int(a.colony.agent(ca[0]).get("gov", 0)) == 0,
		"the first post held (or they left the crew)")
	var bad := 0
	for j in saves:
		var c = Sim.new()
		_keep.append(c)
		SaveSystem.from_json(j, c)
		while c.tick < a.tick:
			c.step()
		if c.state_hash() != a.state_hash():
			bad += 1
	t.check(bad == 0, "%d of %d saves taken with pins set play on differently" % [bad, saves.size()])

# --- The roster read (UiApi) ----------------------------------------------------------------------------------

func test_crew_rows_and_options(t) -> void:
	var s = _world(SEED + 5)
	var crew := _crew(s, 2)
	var farm := _build(s, "farm")
	var site := _build(s, "quarry", true)
	if crew.size() < 2 or farm == 0:
		t.check(false, "setup")
		return
	_post(s, crew[0], farm)
	var rows := UiApi.crew_rows(s)
	# Lane cit-idle r2: a landing volunteer hired for the day stays till paid at sunrise, so the crew may hold more
	# than the two this test hires: one row per crew member, ascending id, the test's two among them.
	var ids: PackedInt32Array = s.colony.cit.crew_ids()
	var by := {}
	var asc := true
	for i in rows.size():
		by[int(rows[i].aid)] = rows[i]
		if i > 0 and int(rows[i].aid) <= int(rows[i - 1].aid):
			asc = false
	print("CITCREWROWS crew %s, crew_ids %s, slots %d, tick %d" % [str(crew), str(Array(ids)),
		int(s.colony.cit.gov.crew_slots), int(s.tick)])
	t.check(rows.size() == ids.size() and asc and by.has(crew[0]) and by.has(crew[1]),
		"one row per crew member, ascending id: %d rows, crew %s" % [rows.size(), str(Array(ids))])
	if not by.has(crew[0]) or not by.has(crew[1]):
		return
	var r0: Dictionary = by[crew[0]]
	var r1: Dictionary = by[crew[1]]
	t.check(String(r0.text).begins_with("Farm (1/2 working), kept here"), "row text: '%s'" % r0.text)
	var fb = s.colony.building(farm)
	var want := Vector2((fb.x + fb.w * 0.5) * Defs.TILE_PX, (fb.y + fb.h * 0.5) * Defs.TILE_PX)
	var got := Vector2(int(r0.gx), int(r0.gy))
	t.check(got.distance_to(want) <= 1.0, "Go = the farm's centre: %s vs %s" % [got, want])
	var a1 = s.colony.agent(crew[1])
	if int(a1.b) == 0:
		var ap := Vector2(float(a1.x) * Defs.TILE_PX / Defs.SUB, float(a1.y) * Defs.TILE_PX / Defs.SUB)
		t.check(Vector2(int(r1.gx), int(r1.gy)).distance_to(ap) <= 1.5, "no job: Go = the person")
	var op := UiApi.post_options(s, crew[1])
	var fo: Dictionary = {}
	for b in op.buildings:
		if int(b.id) == farm:
			fo = b
	t.check(not fo.is_empty() and int(fo.n) == 1 and int(fo.cap) == 2 and not bool(fo.full), "farm offered 1/2: %s" % fo)
	var has_site := false
	for st in op.sites:
		has_site = has_site or int(st.id) == site
	t.check(has_site, "the unfinished public quarry is offered as a site")
	_post(s, crew[1], farm)
	var op2 := UiApi.post_options(s, crew[0])
	for b in op2.buildings:
		if int(b.id) == farm:
			t.check(bool(b.here) and not bool(b.full), "their own building: here, not shown full to them")
	var others: Array = _adults(s).filter(func(x): return not crew.has(x))
	if not others.is_empty():
		for b in UiApi.post_options(s, int(others[0])).buildings:
			if int(b.id) == farm:
				t.check(bool(b.full), "full for anyone else")

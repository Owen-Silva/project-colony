extends RefCounted
## Lane cit-bal: old saves become citizens worlds at load (Owen's answer B; plan section 6 "Old saves";
## sim/citizens/host_colony.gd adopt + citizens.gd adopt). An old save = a save with no "citizens" key, which is
## exactly what main wrote for every world (the flag-off game is byte-identical to main: tools/cloud_cit_ab.sh).
## Worlds saved with citizens off now carry the off marker and load as they were. Sandbox and chartered worlds keep
## the old colony. The long proof on real mid-game towns (the balance player's, Chill + Hard) is tools/cit_adopt_proof.gd.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Families = preload("res://sim/families.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const SEED := 5
const OLD_FIXTURE := "res://tests/fixtures/charter_pre_save_3fd5885.json"   # a save written by main 3fd5885

## An old-colony town (citizens off): 12 people, two shelters, a house, a farm (2 workers), a woodcutter (1 worker)
## and a storage site still open, 20 game seconds in. Returns the Sim.
static func _old_town():
	var s = Sim.new()
	s.new_game(SEED)
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	s.step()
	var c = s.colony
	c.add_colonists(12 - c.agents.size())
	for kind in ["shelter", "shelter", "house", "farm", "woodcutter"]:
		var p: Vector2i = Sandbox._spot(s, kind, c.home)
		var id: int = c.place_checked(kind, p.x, p.y)
		c.debug_complete(id)
		if kind == "farm":
			c.set_workers(id, 2)
		elif kind == "woodcutter":
			c.set_workers(id, 1)
	var ps: Vector2i = Sandbox._spot(s, "storage", c.home)
	c.place_checked("storage", ps.x, ps.y)
	for _i in 600:
		s.step()
	return s

## Save as main would have (no "citizens" key) and load it into a fresh Sim.
static func _as_old_save(s) -> Dictionary:
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	d.erase("citizens")
	return d

## adopt = HostColony.adopt_old_saves for this load (the game's setting); the static goes back to its default (off).
static func _load(d: Dictionary, adopt := true):
	HostColony.adopt_old_saves = adopt
	var s2 = Sim.new()
	s2.from_dict(d.duplicate(true))
	HostColony.adopt_old_saves = false
	return s2

func test_citizens_adopt_old_town(t) -> void:
	var old = _old_town()
	t.check(old.colony.cit == null, "the old town runs without citizens")
	var d := _as_old_save(old)
	var s = _load(d)
	var c = s.colony
	var cit = c.cit
	t.check(cit != null and c.cit_host != null and c.cit_host.landed, "old save adopted: citizens on and landed")
	if cit == null:
		return
	t.check(c.agents.size() == old.colony.agents.size(), "nobody added or lost: %d" % c.agents.size())
	var seen := {}
	var in_homes := 0
	for hid in cit.household_ids():
		var cd: Dictionary = cit.card(hid)
		var home := int(cd.home)
		var n: int = int(cd.adults) + int(cd.children) + int(cd.elders)
		if home > 0:
			var b = c.building(home)
			t.check(b != null and b.done and DC.is_home(b.kind) and int(b.get("own", 0)) == hid, "family %d owns its home %d" % [hid, home])
			t.check(n <= int(Defs.bdef(b.kind).beds), "family %d fits its home: %d people" % [hid, n])
			in_homes += n
		for aid in cit.hh.members[hid]:
			t.check(not seen.has(aid), "agent %d in one family only" % aid)
			seen[aid] = true
	t.check(seen.size() == c.agents.size(), "everyone in a family: %d of %d" % [seen.size(), c.agents.size()])
	t.check(in_homes == 12, "all 12 beds (4 + 4 + 6 = 14) go to people: %d housed" % in_homes)
	var crew: PackedInt32Array = cit.crew_ids()
	var staffed := 0
	for b in c.buildings:
		if b.done and not DC.is_home(b.kind):
			t.check(int(b.get("own", 0)) == 0, "%s stays public" % b.kind)
			staffed += int(b.workers)
	t.check(crew.size() == 3 and staffed == 3, "the 3 workers became the crew and kept their jobs: crew %d, staffed %d" % [crew.size(), staffed])
	# the fixture has no open public site, so adoption posts no spare crew place (host_colony.adopt, lane cit-bal)
	t.check(cit.gov.crew_slots == 3, "crew places: %d" % cit.gov.crew_slots)
	for a in c.agents:
		if crew.has(int(a.id)):
			t.check(int(a.gov) == 1 and int(a.b) != 0, "crew %d: gov and job kept" % int(a.id))
	for k in DC.LAW_DEFAULTS:
		t.check(cit.law(k) == DC.LAW_DEFAULTS[k], "law %s is the default (Balanced)" % k)
	var pub_ok := true
	for r in Defs.RES_COUNT:
		pub_ok = pub_ok and cit.public_stock(r) == int(c.stock[r])
	t.check(pub_ok, "the whole stockpile is public")
	t.check(cit.check_ledger() == "", "ledger at load: %s" % cit.check_ledger())
	var s2 = _load(d)
	t.check(s.state_hash() == s2.state_hash(), "adopting is deterministic (same hash on two loads)")
	var dead := 0
	var missed := 0
	var ledger := ""
	for i in 3 * 60 * Defs.TICK_RATE:
		var n0: int = c.agents.size()
		s.step()
		s2.step()
		dead += maxi(0, n0 - c.agents.size())
		if i % 300 == 0:
			for a in c.agents:
				missed += int(a.get("hun", 0))
			if ledger == "":
				ledger = cit.check_ledger()
	t.check(s.state_hash() == s2.state_hash(), "same hash 3 game minutes after two loads")
	t.check(dead == 0, "nobody died in the 3 minutes after the switch: %d" % dead)
	t.check(missed == 0, "nobody hungry after the switch (sampled missed meals %d)" % missed)
	t.check(ledger == "" and cit.check_ledger() == "", "ledger every 10 s and after 3 minutes: '%s' '%s'" % [ledger, cit.check_ledger()])
	# The adopted world saves its citizens and loads as itself (no second adoption).
	var d3: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	t.check(typeof(d3.get("citizens")) == TYPE_DICTIONARY and not d3["citizens"].has("off"), "adopted world saves its citizens")
	var s3 = _load(d3)
	t.check(s3.state_hash() == s.state_hash(), "adopted world round trip: same hash")

## Lane cit-adopt: a home packed to its last bed, with empty homes in town, splits at adoption. Citizens have a child
## only with a free bed in their own home, so a packed household never grew again (adopt proof Chill s3: 14 vs 16).
func test_citizens_adopt_packed_home_splits(t) -> void:
	var old = _old_town()
	var homes: Array = []
	for b in old.colony.buildings:
		if b.done and DC.is_home(String(b.kind)):
			homes.append(b)
	homes.sort_custom(func(x, y): return int(x.id) < int(y.id))
	var ids: Array = []
	for a in old.colony.agents:
		ids.append(int(a.id))
	ids.sort()
	var four: Array = ids.slice(0, 4)
	for a in old.colony.agents:      # a night save: four grown-ups sleep in the first shelter, nobody else has a bed
		a.sh = int(homes[0].id) if four.has(int(a.id)) else 0
	var s = _load(_as_old_save(old))
	var cit = s.colony.cit
	t.check(cit != null, "adopted")
	if cit == null:
		return
	var h0: int = cit.household_of(four[0])
	var h2: int = cit.household_of(four[2])
	t.check(h0 == cit.household_of(four[1]) and h2 == cit.household_of(four[3]) and h0 != h2,
		"the packed shelter splits in two pairs: %d %d / %d %d" % [h0, cit.household_of(four[1]), h2, cit.household_of(four[3])])
	t.check(int(cit.card(h0).home) == int(homes[0].id), "the lower pair keeps the shelter")
	t.check(int(cit.card(h2).home) == int(homes[1].id), "the upper pair moves to the empty shelter: home %d" % int(cit.card(h2).home))
	var housed := 0
	for hid in cit.household_ids():
		var cd: Dictionary = cit.card(hid)
		if int(cd.home) > 0:
			housed += int(cd.adults) + int(cd.children) + int(cd.elders)
	t.check(housed == 12, "still every bed in use before anyone goes homeless: %d housed" % housed)

## Lane cit-adopt2: a person with no bed joins a lone adult (one more makes a couple, and only couples have children),
## then the lived-in home with the most free beds, not the lowest-id home's spare bed (adopt proof Chill s3: two people
## with no bed took the two shelters' spare beds while a settler lived alone in a 6-bed house: 15 people vs 16).
func test_citizens_adopt_bedless_make_couples(t) -> void:
	var old = _old_town()
	var homes: Array = []
	for b in old.colony.buildings:
		if b.done and DC.is_home(String(b.kind)):
			homes.append(b)
	homes.sort_custom(func(x, y): return int(x.id) < int(y.id))
	t.check(homes.size() == 3 and String(homes[2].kind) == "house", "two shelters and a house: %d homes" % homes.size())
	if homes.size() != 3:
		return
	var ids: Array = []
	for a in old.colony.agents:
		ids.append(int(a.id))
	ids.sort()
	var sleeps := {}                 # a night save: two pairs in the shelters, one settler alone in the house, 7 bedless
	sleeps[ids[0]] = int(homes[0].id)
	sleeps[ids[1]] = int(homes[0].id)
	sleeps[ids[2]] = int(homes[1].id)
	sleeps[ids[3]] = int(homes[1].id)
	sleeps[ids[4]] = int(homes[2].id)
	for a in old.colony.agents:
		a.sh = int(sleeps.get(int(a.id), 0))
	var s = _load(_as_old_save(old))
	var cit = s.colony.cit
	t.check(cit != null, "adopted")
	if cit == null:
		return
	var lone: int = cit.household_of(ids[4])
	t.check(int(cit.card(lone).home) == int(homes[2].id), "the lone settler keeps the house")
	t.check(cit.household_of(ids[5]) == lone, "the first person with no bed joins the lone settler (a couple), not a shelter's spare bed")
	t.check(cit.household_of(ids[6]) == lone, "the next goes to the most free beds (house 4 free vs shelters 2)")
	t.check(cit.household_of(ids[0]) == cit.household_of(ids[1]) and cit.household_of(ids[2]) == cit.household_of(ids[3])
		and cit.household_of(ids[0]) != cit.household_of(ids[2]), "the shelter pairs stay as they slept")
	var housed := 0
	for hid in cit.household_ids():
		var cd: Dictionary = cit.card(hid)
		if int(cd.home) > 0:
			housed += int(cd.adults) + int(cd.children) + int(cd.elders)
	t.check(housed == 12, "every bed but the spare ones in use: %d housed" % housed)

## Lane cit-adopt2: a day save (nobody in bed) seats people as couples, each couple opening its own home while another
## home stays empty for the next settler (adopt proof Chill s3: piling everyone into the biggest home left 5 adults
## with 1 free bed, 14 people vs 16; the old order left 3 + 3 in two shelters and one settler alone in the house).
func test_citizens_adopt_day_save_spreads_couples(t) -> void:
	var old = _old_town()
	var homes: Array = []
	for b in old.colony.buildings:
		if b.done and DC.is_home(String(b.kind)):
			homes.append(b)
	homes.sort_custom(func(x, y): return int(x.id) < int(y.id))
	t.check(homes.size() == 3 and String(homes[2].kind) == "house", "two shelters and a house: %d homes" % homes.size())
	if homes.size() != 3:
		return
	var ids: Array = []
	var grown := 0
	for a in old.colony.agents:
		ids.append(int(a.id))
		a.sh = 0
		if int(a.get("ls", Families.ADULT)) == Families.ADULT:
			grown += 1
	ids.sort()
	t.check(grown == 12, "twelve grown-ups: %d" % grown)
	var s = _load(_as_old_save(old))
	var cit = s.colony.cit
	t.check(cit != null, "adopted")
	if cit == null:
		return
	var first: int = cit.household_of(ids[0])
	var second: int = cit.household_of(ids[2])
	t.check(first == cit.household_of(ids[1]) and int(cit.card(first).home) == int(homes[2].id),
		"the first two open the house (most beds) as a couple: home %d" % int(cit.card(first).home))
	t.check(second == cit.household_of(ids[3]) and int(cit.card(second).home) == int(homes[0].id),
		"the next two open the lower shelter, leaving the other one empty: home %d" % int(cit.card(second).home))
	t.check(cit.household_of(ids[8]) == cit.household_of(ids[9]) and cit.household_of(ids[8]) != first
		and cit.household_of(ids[8]) != second, "the last empty shelter takes a couple once the others are full")
	var housed := 0
	for hid in cit.household_ids():
		var cd: Dictionary = cit.card(hid)
		if int(cd.home) > 0:
			housed += int(cd.adults) + int(cd.children) + int(cd.elders)
	t.check(housed == 12, "everyone housed: %d" % housed)

func test_citizens_adopt_off_marker_stays_off(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	for _i in 60:
		s.step()
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	t.check(typeof(d.get("citizens")) == TYPE_DICTIONARY and d["citizens"].has("off"), "a world without citizens saves the off marker: %s" % str(d.get("citizens")))
	var s2 = _load(d)
	t.check(s2.colony.cit == null and s2.colony.cit_host == null, "... and loads without citizens")
	t.check(s2.state_hash() == s.state_hash(), "same hash after load")
	var s3 = _load(_as_old_save(s), false)
	t.check(s3.colony.cit == null and s3.state_hash() == s.state_hash(), "adopt_old_saves off (tools): an old save loads as before")

func test_citizens_adopt_main_fixture(t) -> void:
	var text := FileAccess.get_file_as_string(OLD_FIXTURE)
	var s = Sim.new()
	HostColony.adopt_old_saves = true
	var err: String = SaveSystem.from_json(text, s)
	HostColony.adopt_old_saves = false
	t.check(err == "", "main's save loads: '%s'" % err)
	if err != "":
		return
	var c = s.colony
	t.check(c.cit != null and c.cit.household_ids().size() == 5, "5 people, 5 families (no homes yet): %d" % (c.cit.household_ids().size() if c.cit != null else -1))
	t.check(c.population() == 5 and c.cit.check_ledger() == "", "people kept, ledger holds")
	for _i in 1800:
		s.step()
	t.check(c.population() >= 5 and c.cit.check_ledger() == "", "a game minute later: %d people, ledger '%s'" % [c.population(), c.cit.check_ledger()])

func test_citizens_adopt_skips_sandbox_and_chartered(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	Sandbox.setup_new(s, Sandbox.START_TOWN)
	for _i in 60:
		s.step()
	t.check(s.colony.cit == null and Charter.chartered(s.colony), "the old sandbox town: chartered, no citizens")
	var s2 = _load(_as_old_save(s))
	t.check(s2.colony.cit == null, "an old sandbox / chartered save keeps the old colony")
	t.check(s2.state_hash() == s.state_hash(), "same hash after load")

## Lead decision 2: the Create New World form has a citizens toggle bound to the saved setting (default on).
func scene_test_citizens_title_toggle(t) -> void:
	var TitleMenu = load("res://ui/title_menu.gd")
	var WorldStore = load("res://game/world_store.gd")
	var UiPrefs = load("res://ui/ui_prefs.gd")
	var root: String = t.tmp_dir + "cit_title_worlds/"
	DirAccess.make_dir_recursive_absolute(root)
	var m = TitleMenu.new()
	m.store = WorldStore.new(root)
	var p = UiPrefs.new()
	p.path = t.tmp_dir + "cit_title_prefs.cfg"
	m.prefs = p
	m.version_text = "test build"
	t.root.add_child(m)
	m.open()
	m.show_page("create")
	var b: Button = m.find_child("Citizens", true, false)
	t.check(b != null and b.button_pressed and b.text.ends_with("On") and m.find_child("CitizensRow", true, false).visible, "citizens toggle on by default, shown for Survival")
	# v024-simp (item 15): the row's label names the setting, the switch only shows On / Off
	var row_l := m.find_child("CitizensRow", true, false).get_child(0) as Label
	t.check(row_l != null and row_l.text == "Self-running citizens" and b.text == "On", "label + On/Off switch: '%s' '%s'" % [
		row_l.text if row_l != null else "?", b.text])
	var jl := m.find_child("JobsRow", true, false).get_child(0) as Label
	t.check(jl != null and jl.text == "Wage jobs" and not jl.text.contains(":"), "Wage jobs label carries no state")
	t.check(m.find_child("BottomPad", true, false) != null, "More options list keeps room under its last row")
	b.toggled.emit(false)
	var p2 = UiPrefs.new()
	p2.path = p.path
	p2.load_cfg()
	t.check(not p.citizens and not p2.citizens and b.text.ends_with("Off"), "toggle off saves the setting (citizens_new_worlds = false)")
	m.set_world_type("sandbox")
	t.check(not m.find_child("CitizensRow", true, false).visible, "hidden for Sandbox worlds")
	m.set_world_type("survival")
	m.set_citizens(true)
	t.check(b.button_pressed and p.citizens, "back on")
	m.queue_free()

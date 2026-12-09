extends RefCounted
## Lane cit0 (CIT-CORE): self-running citizens on the host stub. Ledger hooks and invariant, laws, the starting
## party, weddings, a 60-game-minute Normal colony (houses and feeds itself, every choice has a reason), replay
## hashes, save round trip, CPU per review and per tick, and the "no float / RNG / clock in sim/citizens" scan.
## Auto-discovered by run_tests.gd. Prints "CITCORE ..." lines for the lead.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Citizens = preload("res://sim/citizens/citizens.gd")
const HostStub = preload("res://sim/citizens/host_stub.gd")
const Trade = preload("res://sim/trade.gd")

const FOOD := Defs.Res.FOOD
const LOGS := Defs.Res.LOGS

func _colony(seed: int = 1, difficulty: int = 1, opts: Dictionary = {}) -> Array:
	var host = HostStub.new(seed, difficulty, opts)
	var cit = Citizens.new()
	cit.setup(host, seed, difficulty)
	host.attach(cit)
	cit.form_landing(host.landing_groups())
	return [host, cit]

## Run ticks [from, to); returns "" or the first ledger error.
func _run(host, cit, from: int, to: int, check_every: int = 1) -> String:
	for t in range(from, to):
		host.step(t)
		cit.step(t)
		if check_every > 0 and t % check_every == 0:
			var err: String = cit.check_ledger()
			if err != "":
				return "tick %d: %s" % [t, err]
	return ""

func _hash(cit) -> String:
	return JSON.stringify(cit.canonical()).sha256_text()

# --- Tables -----------------------------------------------------------------------------------------------------

func test_cit_defs_party_and_values(t) -> void:
	t.check(DC.BASE_VP == Trade.CENTS, "BASE_VP equals Trade.CENTS")
	var want := [[30, 8, 16, 10, 4, [270, 60, 210], 610, true], [20, 6, 12, 6, 2, [180, 40, 140], 490, true],
		[10, 3, 6, 3, 1, [90, 20, 70], 370, false]]
	for d in 3:
		var p: Dictionary = DC.party(d)
		var a := 0
		var c := 0
		var e := 0
		for f in p["families"]:
			a += int(f[0])
			c += int(f[1])
			e += int(f[2])
		var w: Array = want[d]
		var sup: Array = p["supplies"]
		t.check(int(p["people"]) == int(w[0]) and p["families"].size() == int(w[1]) and a == int(w[2]) and c == int(w[3])
			and e == int(w[4]), "party %d: %d people, %d families, %d/%d/%d" % [d, p["people"], p["families"].size(), a, c, e])
		t.check(int(sup[LOGS]) == int(w[5][0]) and int(sup[Defs.Res.STONE]) == int(w[5][1]) and int(sup[FOOD]) == int(w[5][2]),
			"party %d supplies %s" % [d, [sup[LOGS], sup[Defs.Res.STONE], sup[FOOD]]])
		t.check(int(p["crate"]) == int(w[6]) and bool(p["campfire"]) == bool(w[7]), "party %d crate/campfire" % d)
	t.check(DC.MEALS_PER_DAY == 5 and DC.DAY_WORK_TICKS == Defs.NIGHT_START, "meal and work-day constants")

# --- Ledger -----------------------------------------------------------------------------------------------------

func test_cit_ledger_levy_take_lose(t) -> void:
	var pair := _colony(3, 1)
	var host = pair[0]
	var cit = pair[1]
	t.check(cit.check_ledger() == "", "ledger holds after landing: %s" % cit.check_ledger())
	t.check(cit.public_stock(FOOD) == 140 and cit.public_stock(LOGS) == 180, "landing supplies are public")
	var h: int = cit.household_ids()[0]
	var pub0: int = cit.public_stock(FOOD)
	for i in 3:                       # 3 x 10 berries at a 15 % levy: 1 + 2 + 1 public, carry exact
		host.stock[FOOD] += 10
		cit.deposit(h, FOOD, 10)
	t.check(cit.held(h, FOOD) == 26 and cit.public_stock(FOOD) == pub0 + 4, "levy 15 %%: family %d public +%d" % [
		cit.held(h, FOOD), cit.public_stock(FOOD) - pub0])
	t.check(cit.check_ledger() == "", "ledger after deposits")
	var got: int = cit.take(h, FOOD, 100)
	host.stock[FOOD] -= got
	t.check(got == 26 and cit.held(h, FOOD) == 0, "take caps at the balance (%d)" % got)
	# lose: public first, then households by largest remainder
	var h2: int = cit.household_ids()[1]
	host.stock[LOGS] += 30
	cit.deposit(h, LOGS, 10)
	cit.deposit(h2, LOGS, 20)
	var before: int = cit.held(h, LOGS) + cit.held(h2, LOGS)
	host.stock[LOGS] -= cit.public_stock(LOGS) + 5
	cit.lose(LOGS, cit.public_stock(LOGS) + 5)
	t.check(cit.public_stock(LOGS) == 0 and cit.held(h, LOGS) + cit.held(h2, LOGS) == before - 5, "lose: public first, then 5 from families")
	t.check(cit.check_ledger() == "", "ledger after lose: %s" % cit.check_ledger())
	# transfer leaves stock alone
	var moved: int = cit.transfer(h2, h, LOGS, 3)
	t.check(moved == 3 and cit.check_ledger() == "", "transfer keeps the ledger")

func test_cit_rations_laws(t) -> void:
	var pair := _colony(4, 1)
	var host = pair[0]
	var cit = pair[1]
	var aid: int = host.landing_groups()[0][0]
	var pub0: int = cit.public_stock(FOOD)
	var r: int = cit.take_meal(aid)
	t.check(r == FOOD and cit.public_stock(FOOD) == pub0 - 1, "hungry law: a family with no food eats a public ration")
	host.stock[FOOD] -= 1
	t.check(cit.apply_command({"type": "cit_law", "name": "rations", "value": "off"}) == "", "rations off")
	t.check(cit.take_meal(aid) == -1, "rations off: no public meal")
	t.check(cit.apply_command({"type": "cit_law", "name": "levy", "value": 9000}) != "", "levy over 50 % refused")
	t.check(cit.apply_command({"type": "cit_law", "name": "levy", "value": 2000.0}) == "" and cit.law("levy") == 2000,
		"levy from a JSON number")
	t.check(cit.apply_command({"type": "cit_law", "name": "work_day", "value": "forever"}) != "", "bad work day refused")
	t.check(cit.apply_command({"type": "cit_crew", "slots": 3, "pay": 6}) == "" and cit.gov.crew_slots == 3, "crew slots")
	t.check(cit.apply_command({"type": "cit_nope"}) != "", "unknown command refused")
	t.check(cit.stats().get("rations", 0) == 1, "one ration counted")

# --- Households --------------------------------------------------------------------------------------------------

func test_cit_landing_households_and_wedding(t) -> void:
	var pair := _colony(5, 1)
	var host = pair[0]
	var cit = pair[1]
	var ids: PackedInt32Array = cit.household_ids()
	t.check(ids.size() == 6, "Normal lands 6 households (%d)" % ids.size())
	var people := 0
	for h in ids:
		people += cit.hh.size_of(h)
		for aid in cit.hh.members[h]:
			t.check(int(host.cit_agent(aid).get("hh", 0)) == h, "agent %d knows its household" % aid)
	t.check(people == 20, "20 people in households (%d)" % people)
	var s1: int = host.add_agent(0, 0)
	var s2: int = host.add_agent(0, 0)
	t.check(cit.household_ids().size() == 8, "two settlers found two households")
	_run(host, cit, 0, 120, 0)        # event reviews pair them
	t.check(cit.household_of(s1) == cit.household_of(s2) and cit.household_ids().size() == 7,
		"the settlers pair up (wedding): %d households" % cit.household_ids().size())
	t.check(cit.stats().get("weddings", 0) == 1, "one wedding counted")
	t.check(cit.check_ledger() == "", "ledger after the wedding")

# --- The 60-minute colony ----------------------------------------------------------------------------------------

func test_cit_normal_colony_runs_itself_60_minutes(t) -> void:
	var pair := _colony(1, 1)
	var host = pair[0]
	var cit = pair[1]
	var ticks := 30 * 60 * 60
	var worst := 0
	var total := 0
	var err := ""
	for tk in ticks:
		host.step(tk)
		var t0 := Time.get_ticks_usec()
		cit.step(tk)
		var dt := Time.get_ticks_usec() - t0
		total += dt
		worst = maxi(worst, dt)
		if err == "" and tk % 30 == 0:
			err = cit.check_ledger()
			if err != "":
				err = "tick %d: %s" % [tk, err]
		if tk % (30 * 600) == 0:
			var rep: Dictionary = host.report()
			print("CITCORE min=%d pop=%s homes=%s homeless=%s hungry=%s food_public=%d sites=%s" % [tk / 1800, rep.get("pop"),
				rep.get("homes"), rep.get("homeless_now"), rep.get("hungry_now"), cit.public_stock(FOOD), rep.get("sites")])
	t.check(err == "", "ledger invariant held for 60 minutes: %s" % err)
	var housed := 0
	var fam_food := 0
	var reasons_ok := true
	for h in cit.household_ids():
		if cit.hh.home[h] > 0:
			housed += 1
		fam_food += cit.held(h, FOOD)
		var why: Array = cit.reasons(h)
		if why.is_empty():
			reasons_ok = false
		print("CITCORE reasons F%d: %s" % [cit.hh.crest[h], why.slice(maxi(0, why.size() - 2))])
	var rep2: Dictionary = host.report()
	var st: Dictionary = cit.stats()
	print("CITCORE end: households=%d housed=%d fam_food=%d pub_food=%d report=%s" % [cit.household_ids().size(), housed,
		fam_food, cit.public_stock(FOOD), rep2])
	print("CITCORE stats: %s" % st)
	print("CITCORE log: %s" % [cit.town_log(8)])
	print("CITCORE cpu: avg_ms=%.4f worst_ms=%.3f over %d ticks" % [total / 1000.0 / ticks, worst / 1000.0, ticks])
	print(host.ascii(host.cit_center().x, host.cit_center().y, 20))
	t.check(housed == cit.household_ids().size(), "every household has its own home by minute 60 (%d of %d)" % [housed,
		cit.household_ids().size()])
	t.check(int(rep2.get("hungry_now", 1)) == 0, "nobody hungry at minute 60 (%s)" % rep2.get("hungry_now"))
	t.check(fam_food + cit.public_stock(FOOD) > 0, "food in stock at minute 60 (%d)" % (fam_food + cit.public_stock(FOOD)))
	t.check(reasons_ok and int(st.get("job_changes", 0)) > 0, "every household logged reasons; %s job changes" % st.get("job_changes"))
	t.check(int(st.get("market_days", 0)) >= 5, "market days held: %s" % st.get("market_days"))
	t.check(total / ticks <= 250, "avg citizens.step %d us (budget 100 on the laptop; loose bound 250 here)" % (total / ticks))

# --- Determinism and save ----------------------------------------------------------------------------------------

func test_cit_replay_hash_matches(t) -> void:
	var ticks := 30 * 60 * 15
	var a := _colony(7, 1)
	var b := _colony(7, 1)
	_run(a[0], a[1], 0, ticks, 0)
	_run(b[0], b[1], 0, ticks, 0)
	var ha := _hash(a[1])
	t.check(ha == _hash(b[1]), "two runs of seed 7 hash the same (%s)" % ha.substr(0, 12))
	var c := _colony(8, 1)
	_run(c[0], c[1], 0, ticks, 0)
	t.check(ha != _hash(c[1]), "a different seed hashes differently")
	print("CITCORE replay seed 7 15 min: %s" % ha)

func test_cit_save_round_trip(t) -> void:
	var pair := _colony(9, 1)
	_run(pair[0], pair[1], 0, 30 * 60 * 13, 0)     # past the first market day
	var cit = pair[1]
	var d: Dictionary = JSON.parse_string(JSON.stringify(cit.to_save()))
	var cit2 = Citizens.new()
	cit2.setup(pair[0], 9, 1, d)
	t.check(_hash(cit2) == _hash(cit), "from_save(to_save()) through JSON hashes the same")
	t.check(cit2.check_ledger() == "", "loaded ledger holds: %s" % cit2.check_ledger())

# --- CPU ---------------------------------------------------------------------------------------------------------

func test_cit_review_cpu(t) -> void:
	var pair := _colony(11, 0)
	_run(pair[0], pair[1], 0, 30 * 60 * 5, 0)
	var cit = pair[1]
	var ids: PackedInt32Array = cit.household_ids()
	var n := 0
	var t0 := Time.get_ticks_usec()
	for i in 200:
		cit.ch.value_snapshot(cit, ids[i % ids.size()])
		n += 1
	var snap_us := (Time.get_ticks_usec() - t0) / n
	t0 = Time.get_ticks_usec()
	for i in 100:
		cit._review(ids[i % ids.size()], true)
	var rev_us := (Time.get_ticks_usec() - t0) / 100
	print("CITCORE cpu per review: %d us (snapshot+values %d us), %d households" % [rev_us, snap_us, ids.size()])
	t.check(rev_us <= 400, "a review costs %d us (target ~40, loose bound 400)" % rev_us)

# --- Source scan -------------------------------------------------------------------------------------------------

## No floats, RNG or wall clock in sim/citizens (plan 1.7; the econ scan copied). Strings and comments stripped first.
func test_cit_no_float_rng_clock_in_sim_citizens(t) -> void:
	var dir := DirAccess.open("res://sim/citizens")
	t.check(dir != null, "sim/citizens exists")
	if dir == null:
		return
	var banned := RegEx.new()
	banned.compile("\\b(float|randf|randi|randf_range|randi_range|randomize|RandomNumberGenerator|Time|OS|sqrt|pow|exp|sin|cos|tan|lerp|lerpf|INF|NAN|PI|TAU|Vector2|Vector3|snapped|floor|ceil|round|fmod|fposmod)\\b")
	var flit := RegEx.new()
	flit.compile("(?<![\\w.])(\\d+\\.\\d*|\\.\\d+)(e[+-]?\\d+)?(?![\\w.])|\\b\\d+e[+-]?\\d+\\b")
	var strs := RegEx.new()
	strs.compile("\"(\\\\.|[^\"\\\\])*\"")
	var files := 0
	var hits: Array = []
	for f in dir.get_files():
		if not f.ends_with(".gd"):
			continue
		files += 1
		var src := FileAccess.get_file_as_string("res://sim/citizens/" + f)
		var ln := 0
		for line in src.split("\n"):
			ln += 1
			var code := strs.sub(line, "\"\"", true)
			var hashp := code.find("#")
			if hashp >= 0:
				code = code.substr(0, hashp)
			var m := banned.search(code)
			if m != null:
				hits.append("%s:%d %s" % [f, ln, m.get_string()])
			var m2 := flit.search(code)
			if m2 != null:
				hits.append("%s:%d float literal %s" % [f, ln, m2.get_string()])
	t.check(files >= 9, "scanned %d files" % files)
	t.check(hits.is_empty(), "no float/RNG/clock in sim/citizens: %s" % [hits])
	t.check(banned.search("var x: float = 1") != null and flit.search("var y := 0.5") != null
		and banned.search("var r = randi()") != null and flit.search("a.b.c(3)") == null, "scanner self-check")

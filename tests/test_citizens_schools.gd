extends RefCounted
## v0.2.1 jobs, lane J3a (jobs-plan.md 7 + 4.2): schools, university and clinic. Pure tests on the citizens host stub
## (the clinic on a stand-in colony object): child enrolment and the adult study decision, Learning for children and
## adults, the School certificate and a degree, the clinic's faster healing and fewer deaths (a doctor doubles both),
## the jobs tech block hidden with jobs off and live with jobs on, the 4.2 no-deadlock path (schooled settlers,
## Writing needs nothing, any staff opens seats), save round trip and a two-run hash match with jobs on, and jobs off =
## no schools state, no save key, no hash row, no clinic effect. Auto-discovered.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Citizens = preload("res://sim/citizens/citizens.gd")
const HostStub = preload("res://sim/citizens/host_stub.gd")
const Schools = preload("res://sim/citizens/schools.gd")
const Families = preload("res://sim/families.gd")
const Tech = preload("res://sim/tech.gd")

const FOOD := Defs.Res.FOOD

## The two fields families.clinic_heal / clinic_save read off the colony.
class FakeColony extends RefCounted:
	var tick := 0
	var cit = null

func _colony(seed: int, jobs: bool) -> Array:
	var host = HostStub.new(seed, 1, {})
	var cit = Citizens.new()
	cit.setup(host, seed, 1)
	host.attach(cit)
	if jobs:
		cit.jobs_switch_on(false)
	# Idle bit 2 (an idle adult hand-gathers while the public food is short) asks host.pub_food_short(), which the
	# host stub does not have (host_colony only); idle adults are common here (graduates, unseated students).
	cit.idle_mode = cit.idle_mode & ~2
	cit.form_landing(host.landing_groups())
	return [host, cit]

func _hash(cit) -> String:
	return JSON.stringify(cit.canonical()).sha256_text()

func _place_done(host, kind: String, owner: int) -> int:
	var p: Vector2i = host.free_spot(kind, host.cit_center())
	if p.x < 0:
		return 0
	return host.place_done(kind, p.x, p.y, owner)

## Step both from tick k until the game day changes, then `extra` more ticks (the schools pass runs after sunrise).
func _next_day(host, cit, k: int, extra: int = 400) -> int:
	var d0: int = int(host.cit_day())
	var guard := 0
	while int(host.cit_day()) == d0 and guard < Defs.DAY_TICKS + 2:
		host.step(k)
		cit.step(k)
		k += 1
		guard += 1
	for i in extra:
		host.step(k)
		cit.step(k)
		k += 1
	return k

## A school-age child in the first household (born SCHOOL_AGE_DAYS + 1 days ago), and that household.
func _child(host, cit) -> Array:
	var hid: int = cit.hh.ids()[0]
	var parent: int = cit.hh.members[hid][0]
	var kid: int = host.add_agent(1, parent)
	host.cit_agent(kid)["born"] = int(host.tick) - (Schools.SCHOOL_AGE_DAYS + 1) * Defs.DAY_TICKS
	return [kid, hid]

## The scenario most tests share: jobs on, a public school with two teachers, a school-age child, research paying well
## (so adults choose to study) and food in every family's store.
func _scenario(seed: int) -> Array:
	var pair := _colony(seed, true)
	var host = pair[0]
	var cit = pair[1]
	var school := _place_done(host, "school", 0)
	if school > 0:
		host.cit_building(school)["workers"] = 2
	var ck := _child(host, cit)
	cit.jobs.going[DC.SK_LEARN] = 40
	for hid in cit.hh.ids():
		host._add_stock(hid, FOOD, 200)   # stock + the family's claim together (the ledger holds)
	return [host, cit, school, int(ck[0]), int(ck[1])]

## Seated adults (kid flag 0), ascending.
func _adult_students(sc) -> PackedInt32Array:
	var out := PackedInt32Array()
	for aid in sc.na:
		if sc.seat[aid] > 0 and sc.kid[aid] == 0:
			out.append(aid)
	return out

# --- Enrolment, learning, credentials ------------------------------------------------------------------------------

func test_citizens_schools_enrol_learn_graduate(t) -> void:
	var s := _scenario(5)
	var host = s[0]
	var cit = s[1]
	var school: int = s[2]
	var kid: int = s[3]
	t.check(school > 0, "a school was placed")
	var sc = cit.schools
	t.check(sc != null and sc.bids.has(school), "the finished school is on the schools list")
	var k := _next_day(host, cit, 0)
	t.check(sc.staff_of(school) == 2, "sunrise counted the two teachers (got %d)" % sc.staff_of(school))
	t.check(sc.seat_of(kid) == school and sc.goal_of(kid) == DC.CRED_SCHOOL, "the school-age child is enrolled")
	var ec: PackedInt32Array = sc.enrolled_counts()
	t.check(ec[0] >= 1, "enrolled_counts sees the child (%s)" % str(ec))
	var ads := _adult_students(sc)
	t.check(ads.size() >= 1, "an adult chose to study (research pays 40 meals)")
	t.check(ec[1] == ads.size() and sc.enrolled(school) == ec[0] + ec[1], "enrolled counts agree")
	t.check(sc.free_units(school) == 2 * Schools.TEACHER_UNITS - ec[0] * Schools.KID_UNITS - ec[1] * Schools.ADULT_UNITS,
		"seat units: a child takes 1, an adult 2, of 8 a teacher")
	var adult: int = ads[0] if ads.size() > 0 else 0
	if adult > 0:
		t.check(int(host.cit_agent(adult).get("job", 0)) == DC.Job.STUDY and int(host.cit_agent(adult).get("jt", 0)) == school,
			"the adult student's job is STUDY at the school")
		var hid: int = cit.household_of(adult)
		var saw := false
		for line in cit.reasons(hid):
			saw = saw or str(line).contains("studying at the school")
		t.check(saw, "the family's reason line says why")
	# Learning: the child (this pass) and the adult (their household review, Job.STUDY -> Learning).
	var kx0: int = cit.sk.xp[kid * DC.SK_COUNT + DC.SK_LEARN] if kid < cit.sk.n else 0
	var aw0: int = cit.sk.wt[adult * DC.SK_COUNT + DC.SK_LEARN] if adult > 0 and adult < cit.sk.n else 0
	k = _next_day(host, cit, k)
	var kx1: int = cit.sk.xp[kid * DC.SK_COUNT + DC.SK_LEARN] if kid < cit.sk.n else 0
	t.check(kx1 > kx0, "the child gained Learning at school (%d -> %d)" % [kx0, kx1])
	t.check(sc.days_done(kid) >= 0 and sc.att[kid] > 0, "the child's attendance counts")
	if adult > 0 and sc.seat_of(adult) == school:
		var aw1: int = cit.sk.wt[adult * DC.SK_COUNT + DC.SK_LEARN]
		t.check(aw1 > aw0 and sc.att[adult] > 0, "the adult gained Learning ticks studying (%d -> %d)" % [aw0, aw1])
	# Credentials: the days in -> the certificate at the next pass, +10 every skill and +20 Learning.
	var lv0: int = cit.sk.level(kid, DC.SK_LEARN)
	sc.att[kid] = Schools.SCHOOL_DAYS * DC.WORK_DAY
	var still: bool = adult > 0 and sc.seat_of(adult) == school
	if still:
		sc.att[adult] = Schools.ADULT_SCHOOL_DAYS * DC.WORK_DAY
	var g0: int = sc.grads
	k = _next_day(host, cit, k)
	t.check(cit.sk.has_cred(kid, DC.CRED_SCHOOL), "the child earned the School certificate")
	t.check(sc.seat_of(kid) == 0, "a graduate gives the seat back")
	t.check(cit.sk.level(kid, DC.SK_LEARN) >= lv0 + Schools.GRAD_ALL + Schools.GRAD_LEARN,
		"graduation: Learning +30 (%d -> %d)" % [lv0, cit.sk.level(kid, DC.SK_LEARN)])
	t.check(cit.sk.level(kid, DC.SK_FARM) >= Schools.GRAD_ALL, "graduation: every skill +10")
	if still:
		t.check(cit.sk.has_cred(adult, DC.CRED_SCHOOL), "the adult earned the School certificate")
	t.check(sc.grads > g0, "graduations counted")
	# A degree: a university with a lecturer (4 seats). Schooled adults not studying go on when the degree pays; the
	# lowest-id one seated there gets UNI_DAYS of attendance and the degree at the next pass.
	var uni := _place_done(host, "university", 0)
	t.check(uni > 0, "a university was placed")
	if uni <= 0:
		return
	host.cit_building(uni)["workers"] = 1
	cit.jobs.going[DC.SK_LEARN] = 60
	cit.jobs.going[DC.SK_HEAL] = 60
	cit.jobs.going[DC.SK_CRAFT] = 60
	k = _next_day(host, cit, k)
	var us := 0
	for aid in sc.na:
		if sc.seat[aid] == uni:
			us = aid
			break
	t.check(us > 0 and (sc.goal_of(us) & DC.CRED_DEGREE) != 0 and cit.sk.has_cred(us, DC.CRED_SCHOOL),
		"a schooled adult went on to the university (aid %d)" % us)
	t.check(sc.enrolled_counts()[2] >= 1 and sc.free_units(uni) <= Schools.LECTURER_SEATS - 1,
		"enrolled_counts sees the university student; one lecturer seats 4")
	if us <= 0:
		return
	var g: int = sc.goal_of(us)
	sc.att[us] = Schools.UNI_DAYS * DC.WORK_DAY
	k = _next_day(host, cit, k)
	t.check(cit.sk.has_cred(us, g), "the adult earned the %s degree" % Schools._degree_name(g))
	t.check(cit.check_ledger() == "", "the ledger holds (%s)" % cit.check_ledger())

## Capacity: no teacher, no seats; one teacher seats at most 8 children.
func test_citizens_schools_capacity(t) -> void:
	var pair := _colony(9, true)
	var host = pair[0]
	var cit = pair[1]
	var school := _place_done(host, "school", 0)
	cit.jobs.going[DC.SK_LEARN] = 0   # research pays nothing: no adult takes a seat, the children get them all
	var kids := PackedInt32Array()
	for i in 10:
		kids.append(int(_child(host, cit)[0]))
	var k := _next_day(host, cit, 0)
	var n := 0
	for a in kids:
		n += int(cit.schools.seat_of(a) > 0)
	t.check(n == 0, "an unstaffed school seats nobody (%d)" % n)
	host.cit_building(school)["workers"] = 1
	k = _next_day(host, cit, k)
	n = 0
	for a in kids:
		n += int(cit.schools.seat_of(a) > 0)
	# An idle adult may take a seat too (2 units each), so the children get at most the 8 units, not exactly 8.
	t.check(n >= 1 and n <= Schools.TEACHER_UNITS, "one teacher seats at most 8 of 10 children (%d)" % n)
	t.check(cit.schools.seat_of(kids[0]) > 0 and cit.schools.free_units(school) == 0, "the lowest id is seated; the school is full")
	cit.on_building_removed(school)
	n = 0
	for a in kids:
		n += int(cit.schools.seat_of(a) > 0)
	t.check(n == 0 and cit.schools.bids.is_empty(), "a removed school unseats its students")

# --- Clinic ---------------------------------------------------------------------------------------------------------

func test_citizens_schools_clinic_heals_and_saves(t) -> void:
	var pair := _colony(3, true)
	var host = pair[0]
	var cit = pair[1]
	var fam = Families.new()
	var fc := FakeColony.new()
	fc.cit = cit
	var a := {"id": 7, "hp": 30, "down": false}
	fam.clinic_heal(fc, a)
	t.check(int(a.hp) == 30, "no clinic: no extra healing")
	t.check(_saves(fam, fc, 400, "hunger") == 0, "no clinic: no deaths saved")
	var clinic := _place_done(host, "clinic", 0)
	t.check(clinic > 0, "a clinic was placed")
	host.cit_building(clinic)["workers"] = 1
	cit.schools._sunrise(cit)
	fam.clinic_heal(fc, a)
	t.check(int(a.hp) == 30 + Schools.CLINIC_HEAL_HP, "a nurse: hurt colonists heal %d more a day (hp %d)"
		% [Schools.CLINIC_HEAL_HP, int(a.hp)])
	var nurse := _saves(fam, fc, 400, "hunger")
	t.check(nurse >= 60 and nurse <= 140, "a nurse saves about 25%% of 400 deaths (%d)" % nurse)
	t.check(_saves(fam, fc, 400, "old age") == 0, "old age is never saved")
	# A Medicine degree holder working there is a doctor: both effects double.
	var doc := 0
	for aid in host.cit_agent_ids():
		if int(host.cit_agent(aid).get("ls", 1)) == 0:
			doc = aid
			break
	cit.sk.give_cred(doc, DC.CRED_MED)
	cit.set_job(doc, DC.Job.BUILDING, clinic)
	cit.schools._sunrise(cit)
	t.check(cit.schools.clinic_heal_hp() == 2 * Schools.CLINIC_HEAL_HP, "a doctor doubles the healing")
	var doctor := _saves(fam, fc, 400, "hunger")
	t.check(doctor > nurse and doctor >= 150 and doctor <= 250, "a doctor saves about 50%% (%d, nurse %d)" % [doctor, nurse])
	var b := {"id": 8, "hp": 95, "down": false}
	fam.clinic_heal(fc, b)
	t.check(int(b.hp) == Defs.COLONIST_HP, "healing stops at full hp")
	var dead := {"id": 9, "hp": 0, "down": true}
	fam.clinic_heal(fc, dead)
	t.check(int(dead.hp) == 0, "hp 0 is left to the colony's own rules")
	var hit := {"id": 11, "hp": -5, "down": false}
	var saved := false
	for tick in 64:
		fc.tick = tick
		if fam.clinic_save(fc, hit, "hunger"):
			saved = true
			break
	t.check(saved and int(hit.hp) == 1 and bool(hit.down), "a saved colonist is down at 1 hp")

func _saves(fam, fc, n: int, cause: String) -> int:
	var c := 0
	for id in range(1, n + 1):
		var a := {"id": id, "hp": -3, "down": false}
		fc.tick = 1000 + id * 7
		if fam.clinic_save(fc, a, cause):
			c += 1
	return c

# --- Tech gate, defs, the 4.2 path ---------------------------------------------------------------------------------

func test_citizens_schools_tech_gate(t) -> void:
	var tc = Tech.new()
	t.check(Tech.NODES.size() == 34 and tc.nodes().size() == 34 + Tech.TRANSPORT_NODES.size() + Tech.NAVY_NODES.size(),
		"jobs off: the tree is the 34 v0.2.1 nodes plus the v0.2.3 transport and navy/air N1 rows (%d)" % tc.nodes().size())
	t.check(not tc.available("writing") and not tc.has("writing"), "jobs off: Writing is not offered")
	tc.unlock("writing")
	tc.unlock_all(true)
	t.check(not tc.unlocked("writing") and not tc.kind_unlocked("school") and not tc.kind_unlocked("clinic"),
		"jobs off: the jobs nodes can't be unlocked and their buildings stay locked")
	t.check(not JSON.stringify(tc.to_dict()).contains("writing"), "jobs off: the tech save never names them")
	var on = Tech.new()
	on.jobs_switch_on()
	t.check(on.nodes().size() == 37 + Tech.TRANSPORT_NODES.size() + Tech.NAVY_NODES.size(), "jobs on: Writing, Medicine, Higher learning listed (%d)" % on.nodes().size())
	t.check(on.available("writing") and not on.available("medicine"), "Writing needs nothing; Medicine needs Writing")
	t.check(not on.kind_unlocked("school"), "the school needs Writing")
	on.unlock("writing")
	t.check(on.kind_unlocked("school") and not on.kind_unlocked("clinic") and not on.kind_unlocked("university"),
		"Writing opens the school only")
	t.check(on.available("medicine") and not on.available("higher_learning"), "Higher learning also needs Logistics")
	on.unlock("medicine")
	t.check(on.kind_unlocked("clinic"), "Medicine opens the clinic")
	var d: Dictionary = on.to_dict()
	var back = Tech.new()
	back.from_dict(d)
	t.check(back.done.has("writing") and not back.kind_unlocked("school"), "loaded before the switch: kept but not live")
	back.jobs_switch_on()
	t.check(back.kind_unlocked("school") and back.kind_unlocked("clinic"), "after the switch: live again")
	t.check(Defs.bdef("school")["size"] == Vector2i(2, 2) and Defs.bdef("university")["size"] == Vector2i(3, 3)
		and Defs.bdef("clinic")["size"] == Vector2i(2, 2), "sizes: school 2x2, university 3x3, clinic 2x2")
	t.check(Defs.has_kind("school") and Defs.is_jobs_kind("clinic") and Defs.catalog_jobs().size() == 3,
		"the jobs kinds are known and catalogued")

## 4.2: research needs the School certificate, the school needs research; the landing brings schooled adults who can
## work the research hut, Writing has no prerequisite, and any staff opens school seats.
func test_citizens_schools_no_deadlock(t) -> void:
	var pair := _colony(4, true)
	var host = pair[0]
	var cit = pair[1]
	var schooled := 0
	var hut_ok := 0
	for aid in host.cit_agent_ids():
		if int(host.cit_agent(aid).get("ls", 1)) != 0:
			continue
		if cit.sk.has_cred(aid, DC.CRED_SCHOOL):
			schooled += 1
			hut_ok += int(cit.jobs.qualifies(aid, "research_hut"))
	t.check(schooled >= 1 and hut_ok == schooled, "the landing brings schooled adults who may research (%d)" % schooled)
	var tc = Tech.new()
	tc.jobs_switch_on()
	t.check(tc.available("writing"), "Writing is researchable at once")
	var school := _place_done(host, "school", 0)
	host.cit_building(school)["workers"] = 1
	var kid: int = int(_child(host, cit)[0])
	_next_day(host, cit, 0)
	t.check(cit.schools.seat_of(kid) == school, "the first school opens seats with any staff")

# --- Save, determinism, jobs off -----------------------------------------------------------------------------------

func test_citizens_schools_round_trip_and_two_runs(t) -> void:
	var runs: Array = []
	var us := 0
	for r in 2:
		var s := _scenario(13)
		var t0 := Time.get_ticks_usec()
		var kk := _next_day(s[0], s[1], 0, 600)
		us = Time.get_ticks_usec() - t0
		s.append(kk)
		runs.append(s)
	var ha := _hash(runs[0][1])
	t.check(ha == _hash(runs[1][1]), "jobs on: two runs hash the same (%s)" % ha.substr(0, 12))
	var cit = runs[0][1]
	var sc = cit.schools
	var ec: PackedInt32Array = sc.enrolled_counts()
	t.check(ec[0] + ec[1] >= 1, "students mid-study at the save (%s)" % str(ec))
	var row: Array = cit.canonical()[cit.canonical().size() - 1]
	t.check(str(row[0]) == "jobs" and row.size() == 4 and str(row[3][0]) == "schools", "the schools row sits in the jobs row")
	var d: Dictionary = JSON.parse_string(JSON.stringify(cit.to_save()))
	t.check(d.has("jobs") and d["jobs"].has("sc"), "the save carries the schools inside the jobs key")
	var host2 = runs[1][0]
	var cit2 = Citizens.new()
	cit2.setup(host2, 13, 1, d)
	cit2.idle_mode = cit.idle_mode   # a run setting, not saved (see _colony: the stub has no pub_food_short)
	host2.cit = cit2                 # rebind only: attach() would deposit the host's stock into pub a second time
	t.check(cit2.schools != null and _hash(cit2) == ha, "jobs on: save round trip hashes the same")
	t.check(cit2.schools.free_units(runs[1][2]) == sc.free_units(runs[0][2]), "seat units recounted on load")
	# The loaded copy decides the same as the original from here on (host2 is in the same state as host 1).
	var k: int = runs[0][5]
	var k1 := _next_day(runs[0][0], cit, k)
	var k2 := _next_day(host2, cit2, k)
	t.check(JSON.stringify(cit.schools.canonical()) == JSON.stringify(cit2.schools.canonical()),
		"loaded and original schools stay in step a day later")
	var ca: Array = cit.canonical()
	var cb: Array = cit2.canonical()
	var diff := PackedStringArray()
	for i in mini(ca.size(), cb.size()):
		if JSON.stringify(ca[i]) != JSON.stringify(cb[i]):
			diff.append(str(ca[i][0]) if ca[i] is Array and not ca[i].is_empty() else str(i))
	print("CITSCHOOLS continue: k %d/%d whole hash %s rows differing %s" % [k1, k2,
		"same" if _hash(cit) == _hash(cit2) else "DIFFERS", str(diff)])
	print("CITSCHOOLS seed 13: %s enrolled=%s grads=%d first day %d us" % [ha.substr(0, 12), str(ec), sc.grads, us])

func test_citizens_schools_jobs_off_neutral(t) -> void:
	var pair := _colony(2, false)
	var host = pair[0]
	var cit = pair[1]
	var school := _place_done(host, "school", 0)
	if school > 0:
		host.cit_building(school)["workers"] = 2
	var kid: int = int(_child(host, cit)[0])
	_next_day(host, cit, 0)
	t.check(cit.schools == null and not cit.jobs_on, "jobs off: no schools state")
	t.check(int(host.cit_agent(kid).get("job", 0)) != DC.Job.STUDY, "jobs off: nobody studies")
	t.check(not cit.to_save().has("jobs"), "jobs off: no save key")
	for row in cit.canonical():
		if row is Array and not row.is_empty() and (str(row[0]) == "jobs" or str(row[0]) == "schools"):
			t.check(false, "jobs off: a jobs / schools row in the hash")
	var fam = Families.new()
	var fc := FakeColony.new()
	fc.cit = cit
	var a := {"id": 3, "hp": 20, "down": true}
	fam.clinic_heal(fc, a)
	t.check(int(a.hp) == 20, "jobs off: the clinic hook heals nothing")
	t.check(_saves(fam, fc, 200, "hunger") == 0, "jobs off: the clinic hook saves nobody")
	fc.cit = null
	fam.clinic_heal(fc, a)
	t.check(int(a.hp) == 20 and not fam.clinic_save(fc, a, "hunger"), "citizens off: the clinic hook is a no-op")

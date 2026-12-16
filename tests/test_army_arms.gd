extends RefCounted
## Armoury tests (v0.2.1 lane L4: sim/army/arms.gd). The frozen id table; add / take_best best-grade-first;
## ammo grade clamp; kit_ok (empty, repeated ids, bad ids, too long); the public order queue (add / remove /
## reorder / keep-N / capacity) and next_public_job / job_done; grade_for over stub colonies (no cit, cit without
## jobs, flag off, quality 49 / 50 / 74 / 75); save round trip (direct and through JSON); empty arms -> empty save
## and empty canonical; bad ids rejected without an engine error.

const ArmsScr = preload("res://sim/army/arms.gd")
const A = ArmsScr.Arms

class JobsStub:
	var qv = 0
	var asked := -1
	func quality_of(bid: int):
		asked = bid
		return qv

class CitStub:
	var jobs = null

class CitNoJobs:
	var people := 0

class ColonyStub:
	var cit = null
	var cit_jobs = false

class ColonyNoFlag:
	var cit = null

static func _no_floats(v) -> bool:
	match typeof(v):
		TYPE_FLOAT:
			return false
		TYPE_DICTIONARY:
			for k in v:
				if not _no_floats(v[k]):
					return false
		TYPE_ARRAY:
			for e in v:
				if not _no_floats(e):
					return false
	return true

# --- id table ---------------------------------------------------------------------------------------------

func test_army_arms_id_table_frozen(t) -> void:
	t.check(ArmsScr.ARMS_COUNT == 35 and ArmsScr.GRADES == 3 and A.size() == 35, "35 ids x 3 grades (navy/air N1 appended 28..34)")
	t.check(A.SPEAR == 0 and A.CROSSBOW == 5 and A.MUSKET == 6 and A.MORTAR == 11, "era 0 / era 1 ids")
	t.check(A.ASSAULT_RIFLE == 12 and A.LANDMINE == 17, "era 2 ids")
	t.check(A.ARROWS == 18 and A.SHOT == 19 and A.SHELLS == 20 and A.CARTRIDGES == 21 and A.ROCKETS == 22, "ammo ids")
	t.check(A.ARMORED_CAR == 23 and A.APC == 24 and A.LIGHT_TANK == 25 and A.HEAVY_TANK == 26 and A.SP_ARTILLERY == 27, "vehicle ids")
	var a = ArmsScr.new()
	t.check(a.stock.size() == 105 and a.tot.size() == 35, "stock is 105 ints")
	t.check(ArmsScr.is_ammo(18) and ArmsScr.is_ammo(22) and not ArmsScr.is_ammo(17) and not ArmsScr.is_ammo(23), "ammo range")
	t.check(ArmsScr.is_vehicle(23) and ArmsScr.is_vehicle(27) and not ArmsScr.is_vehicle(22), "vehicle range")
	t.check(ArmsScr.item_name(A.MUSKET) == "MUSKET" and ArmsScr.item_name(ArmsScr.ARMS_COUNT) == "" and ArmsScr.item_name(-1) == "", "names")

# --- stock ------------------------------------------------------------------------------------------------

func test_army_arms_add_take_best_order(t) -> void:
	var a = ArmsScr.new()
	t.check(a.add(A.RIFLE, 0, 5) == 5 and a.add(A.RIFLE, 1, 2) == 2 and a.add(A.RIFLE, 2, 1) == 1, "adds return the amount")
	t.check(a.count(A.RIFLE, 0) == 5 and a.count(A.RIFLE, 1) == 2 and a.count(A.RIFLE, 2) == 1 and a.total(A.RIFLE) == 8, "counts")
	var got: Array = a.take_best(A.RIFLE, 2)
	t.check(got == [[2, 1], [1, 1]], "best grade first: %s" % [got])
	got = a.take_best(A.RIFLE, 4)
	t.check(got == [[1, 1], [0, 3]], "then fine, then standard: %s" % [got])
	t.check(a.total(A.RIFLE) == 2 and a.count(A.RIFLE, 0) == 2, "2 standard left")
	got = a.take_best(A.RIFLE, 10)
	t.check(got == [[0, 2]] and a.total(A.RIFLE) == 0, "short: takes what is there: %s" % [got])
	t.check(a.take_best(A.RIFLE, 1) == [], "none left -> []")
	t.check(a.is_empty(), "all taken -> empty")
	a.add(A.SWORD, 1, 3)
	t.check(a.take(A.SWORD, 1, 5) == 3 and a.take(A.SWORD, 1, 1) == 0, "take one cell, capped")
	t.check(a.take(A.SWORD, 0, 0) == 0 and a.take_best(A.SWORD, 0) == [] and a.take_best(A.SWORD, -3) == [], "n <= 0 takes nothing")

func test_army_arms_ammo_grade_clamp(t) -> void:
	var a = ArmsScr.new()
	t.check(a.add(A.CARTRIDGES, 2, 10) == 10 and a.add(A.ARROWS, 1, 4) == 4, "ammo at grades 1-2 is accepted")
	t.check(a.count(A.CARTRIDGES, 0) == 10 and a.count(A.CARTRIDGES, 2) == 0, "...and stored as grade 0")
	t.check(a.count(A.ARROWS, 0) == 4 and a.count(A.ARROWS, 1) == 0, "arrows grade 0")
	t.check(a.add(A.HEAVY_TANK, 2, 1) == 1 and a.count(A.HEAVY_TANK, 2) == 1, "vehicles keep grade 2")
	t.check(a.add(A.SHELLS, 3, 1) == 0 and a.add(A.SHELLS, -1, 1) == 0 and a.total(A.SHELLS) == 0, "ammo with a bad grade is rejected")

func test_army_arms_bad_ids_rejected(t) -> void:
	var a = ArmsScr.new()
	t.check(a.add(-1, 0, 5) == 0 and a.add(ArmsScr.ARMS_COUNT, 0, 5) == 0 and a.add(999, 1, 1) == 0, "bad items")
	t.check(a.add(A.SPEAR, 3, 5) == 0 and a.add(A.SPEAR, -1, 5) == 0, "bad grades")
	t.check(a.add(A.SPEAR, 0, 0) == 0 and a.add(A.SPEAR, 0, -4) == 0, "n <= 0")
	t.check(a.count(-1, 0) == 0 and a.count(ArmsScr.ARMS_COUNT, 0) == 0 and a.count(A.SPEAR, 9) == 0 and a.total(40) == 0, "bad reads = 0")
	t.check(a.take(ArmsScr.ARMS_COUNT, 0, 1) == 0 and a.take(A.SPEAR, -2, 1) == 0 and a.take_best(-5, 1) == [], "bad takes")
	t.check(a.is_empty() and a.canonical().is_empty(), "still empty")
	t.check(a.queue_add(-1, 5, 0) == -1 and a.queue_add(ArmsScr.ARMS_COUNT, 5, 0) == -1 and a.queue_size() == 0, "bad queue item")
	t.check(not a.queue_remove(0) and not a.queue_move(0, 0) and not a.queue_set_keep(-1, 3) and not a.queue_set_count(5, 1), "bad rows")
	t.check(a.queue_row(3).is_empty() and not a.job_done(-1) and not a.job_done(A.SPEAR), "bad row read / job_done")
	t.check(a.add(A.SPEAR, 0, ArmsScr.STOCK_MAX + 5) == ArmsScr.STOCK_MAX and a.add(A.SPEAR, 0, 1) == 0, "cell cap")

func test_army_arms_kit_ok(t) -> void:
	var a = ArmsScr.new()
	t.check(a.kit_ok([]) and a.kit_ok(PackedInt32Array()), "empty kit (militia) is always ok")
	var guard := PackedInt32Array([A.SPEAR, A.SHIELD])
	t.check(not a.kit_ok(guard), "nothing in stock")
	a.add(A.SPEAR, 2, 1)
	t.check(not a.kit_ok(guard), "spear but no shield")
	a.add(A.SHIELD, 0, 1)
	t.check(a.kit_ok(guard) and a.kit_ok([A.SPEAR, A.SHIELD]), "both in stock (any grade)")
	t.check(not a.kit_ok([A.SPEAR, A.SPEAR]), "a repeated id needs 2")
	a.add(A.SPEAR, 0, 1)
	t.check(a.kit_ok([A.SPEAR, A.SPEAR, A.SHIELD]), "2 spears across grades + shield")
	t.check(not a.kit_ok([A.SPEAR, A.SHIELD, A.SPEAR, A.SPEAR]), "more than 3 entries is not a kit")
	t.check(not a.kit_ok([A.SPEAR, 28]) and not a.kit_ok([-1]), "a bad id fails")
	t.check(not a.kit_ok(null) and not a.kit_ok(7), "not a list fails")

# --- public order queue -----------------------------------------------------------------------------------

func test_army_arms_queue_ops(t) -> void:
	var a = ArmsScr.new()
	t.check(a.queue_add(A.MUSKET, 10) == 0, "make 10 muskets -> row 0")
	t.check(a.queue_add(A.CARTRIDGES, 0, 20) == 1, "keep 20 cartridges -> row 1")
	t.check(a.queue_add(A.PISTOL, 3, 0) == 2, "make 3 pistols -> row 2")
	t.check(a.queue_add(A.RIFLE, 0, 0) == -1 and a.queue_add(A.RIFLE, -5, -1) == -1, "a row with nothing to do is refused")
	t.check(a.queue_size() == 3 and a.queue_row(1) == PackedInt32Array([A.CARTRIDGES, 0, 20]), "rows kept in order")
	t.check(a.queue_move(2, 0), "move pistols to the front")
	t.check(a.queue_row(0)[0] == A.PISTOL and a.queue_row(1)[0] == A.MUSKET and a.queue_row(2)[0] == A.CARTRIDGES, "order after move to front")
	t.check(a.queue_move(0, 2), "move pistols to the back")
	t.check(a.queue_row(0)[0] == A.MUSKET and a.queue_row(1)[0] == A.CARTRIDGES and a.queue_row(2)[0] == A.PISTOL, "order after move to back")
	t.check(a.queue_move(1, 1) and not a.queue_move(1, 3), "same place ok; out of range refused")
	t.check(a.queue_set_keep(0, 5) and a.queue_row(0) == PackedInt32Array([A.MUSKET, 10, 5]), "keep-N on a make row")
	t.check(a.queue_set_keep(1, 0) and a.queue_size() == 2 and a.queue_row(1)[0] == A.PISTOL, "keep 0 on a keep-only row removes it")
	t.check(a.queue_set_count(1, 0) and a.queue_size() == 1, "count 0 on a make-only row removes it")
	t.check(a.queue_remove(0) and a.queue_size() == 0 and a.is_empty(), "remove the last row")
	for i in ArmsScr.QUEUE_CAP:
		t.check(a.queue_add(i % ArmsScr.ARMS_COUNT, 1) == i, "fill row %d" % i)
	t.check(a.queue_add(A.SPEAR, 1) == -1 and a.queue_size() == ArmsScr.QUEUE_CAP, "a full queue refuses")
	t.check(a.queue_remove(ArmsScr.QUEUE_CAP - 1) and a.queue_add(A.SPEAR, 1) == ArmsScr.QUEUE_CAP - 1, "room again after a remove")
	t.check(a.queue_add(A.SWORD, ArmsScr.QTY_MAX + 9) == -1, "still full")
	a.queue_remove(0)
	var r: int = a.queue_add(A.SWORD, ArmsScr.QTY_MAX + 9, ArmsScr.QTY_MAX * 2)
	t.check(a.queue_row(r) == PackedInt32Array([A.SWORD, ArmsScr.QTY_MAX, ArmsScr.QTY_MAX]), "counts are capped")

func test_army_arms_next_public_job(t) -> void:
	var a = ArmsScr.new()
	t.check(a.next_public_job() == -1, "empty queue -> -1")
	a.queue_add(A.CARTRIDGES, 0, 3)     # keep 3 cartridges
	a.queue_add(A.MUSKET, 2)            # make 2 muskets
	t.check(a.next_public_job() == A.CARTRIDGES, "keep row below target comes first")
	a.add(A.CARTRIDGES, 0, 3)
	t.check(a.next_public_job() == A.MUSKET, "keep target met -> next row")
	var no_muskets := func(item: int) -> bool: return item != A.MUSKET
	t.check(a.next_public_job(no_muskets) == -1, "the workshop can't make muskets -> -1")
	t.check(a.take_best(A.CARTRIDGES, 1) == [[0, 1]], "spend a cartridge")
	t.check(a.next_public_job() == A.CARTRIDGES and a.next_public_job(no_muskets) == A.CARTRIDGES, "below target again")
	var no_cart := func(item: int) -> bool: return item != A.CARTRIDGES
	t.check(a.next_public_job(no_cart) == A.MUSKET, "skips a row it can't make, takes the next")
	t.check(not a.job_done(A.CARTRIDGES), "a keep-only row has no count to tick")
	t.check(a.job_done(A.MUSKET) and a.queue_row(1) == PackedInt32Array([A.MUSKET, 1, 0]), "one musket made")
	t.check(a.job_done(A.MUSKET) and a.queue_size() == 1, "the make row is done and removed")
	t.check(not a.job_done(A.MUSKET), "nothing left to tick")
	a.add(A.CARTRIDGES, 0, 1)
	t.check(a.next_public_job() == -1 and a.queue_size() == 1, "keep row satisfied stays queued")
	a.queue_add(A.RIFLE, 1, 0)
	a.queue_add(A.RIFLE, 2, 0)
	t.check(a.job_done(A.RIFLE) and a.queue_size() == 2 and a.queue_row(1) == PackedInt32Array([A.RIFLE, 2, 0]), "job_done ticks the first rifle row")

# --- quality ----------------------------------------------------------------------------------------------

func test_army_arms_grade_for(t) -> void:
	t.check(ArmsScr.GRADE_FINE_Q == 50 and ArmsScr.GRADE_SUPERIOR_Q == 75, "thresholds")
	t.check(ArmsScr.grade_for(null, 4) == 0, "no colony")
	var c := ColonyStub.new()
	c.cit_jobs = true
	t.check(ArmsScr.grade_for(c, 4) == 0, "no cit")
	c.cit = CitNoJobs.new()
	t.check(ArmsScr.grade_for(c, 4) == 0, "cit without jobs")
	var cit := CitStub.new()
	c.cit = cit
	t.check(ArmsScr.grade_for(c, 4) == 0, "jobs null")
	cit.jobs = CitNoJobs.new()
	t.check(ArmsScr.grade_for(c, 4) == 0, "jobs without quality_of")
	var j := JobsStub.new()
	cit.jobs = j
	var want := {49: 0, 50: 1, 74: 1, 75: 2, 0: 0, 100: 2, -20: 0, 400: 2}
	for qv in [49, 50, 74, 75, 0, 100, -20, 400]:
		j.qv = qv
		t.check(ArmsScr.grade_for(c, 7) == int(want[qv]), "quality %d -> grade %d" % [qv, int(want[qv])])
	t.check(j.asked == 7, "quality_of is asked for the building id")
	j.qv = "high"
	t.check(ArmsScr.grade_for(c, 7) == 0, "a non-number quality reads as 0")
	j.qv = 80
	c.cit_jobs = false
	t.check(ArmsScr.grade_for(c, 7) == 0, "jobs flag off -> 0")
	c.cit_jobs = 1
	t.check(ArmsScr.grade_for(c, 7) == 2, "an int flag on works too")
	c.cit_jobs = "yes"
	t.check(ArmsScr.grade_for(c, 7) == 0, "a non-bool flag is off")
	var nf := ColonyNoFlag.new()
	nf.cit = cit
	t.check(ArmsScr.grade_for(nf, 7) == 0, "no flag on the colony -> 0")
	t.check(ArmsScr.grade_for({"cit_jobs": true, "cit": {"jobs": j}}, 7) == 2, "a Dictionary host works")
	t.check(ArmsScr.grade_of_q(49) == 0 and ArmsScr.grade_of_q(50) == 1 and ArmsScr.grade_of_q(75) == 2, "grade_of_q")

# --- save / hash ------------------------------------------------------------------------------------------

func _filled():
	var a = ArmsScr.new()
	a.add(A.SPEAR, 0, 12); a.add(A.SPEAR, 2, 1); a.add(A.RIFLE, 1, 4)
	a.add(A.CARTRIDGES, 0, 300); a.add(A.SP_ARTILLERY, 2, 2)
	a.queue_add(A.MUSKET, 10, 0); a.queue_add(A.CARTRIDGES, 0, 200); a.queue_add(A.LIGHT_TANK, 1, 2)
	return a

func test_army_arms_empty_save_and_hash(t) -> void:
	var a = ArmsScr.new()
	t.check(a.is_empty() and a.to_save().is_empty() and a.canonical().is_empty(), "empty -> {} save and no hash rows")
	a.add(A.BOW, 1, 2)
	t.check(not a.is_empty() and not a.to_save().is_empty() and not a.canonical().is_empty(), "stock -> saved and hashed")
	a.take_best(A.BOW, 2)
	t.check(a.is_empty() and a.to_save().is_empty() and a.canonical().is_empty(), "back to empty")
	a.queue_add(A.BOW, 1)
	t.check(not a.is_empty() and not a.to_save().is_empty() and not a.canonical().is_empty(), "a queue row alone is saved")
	a.queue_remove(0)
	t.check(a.is_empty() and a.canonical().is_empty(), "empty again")
	var b = ArmsScr.new()
	b.from_save({})
	t.check(b.is_empty(), "from_save({}) = empty (old save, no key)")
	b.from_save(null)
	t.check(b.is_empty(), "from_save(null) = empty")

func test_army_arms_save_round_trip(t) -> void:
	var a = _filled()
	var d: Dictionary = a.to_save()
	t.check(_no_floats(d), "ints only in the save")
	t.check(int(d.v) == 1 and int(d.qc) == 3 and d.q.size() == 9 and d.s.size() == 10, "save shape: %s" % [d])
	var b = ArmsScr.new()
	b.from_save(d)
	t.check(b.stock == a.stock and b.tot == a.tot and b.q == a.q and b.qn == a.qn, "direct round trip")
	t.check(b.canonical() == a.canonical(), "same hash rows")
	var parsed = JSON.parse_string(JSON.stringify(d))
	var c = ArmsScr.from_dict(parsed)
	t.check(c.canonical() == a.canonical() and c.to_save() == d, "JSON round trip (floats cast back)")
	t.check(c.next_public_job() == a.next_public_job() and c.total(A.CARTRIDGES) == 300, "loaded state behaves the same")
	c.load_dict(a.to_dict())
	t.check(c.canonical() == a.canonical(), "to_dict / load_dict aliases")
	# A loaded state keeps working identically.
	for x in [a, b]:
		x.take_best(A.SPEAR, 2); x.job_done(A.MUSKET); x.queue_move(2, 0); x.add(A.RIFLE, 2, 1)
	t.check(a.canonical() == b.canonical(), "same ops after load -> same hash")
	var h0: PackedInt32Array = a.canonical()
	a.add(A.RIFLE, 2, 1)
	t.check(a.canonical() != h0, "a stock change moves the hash")
	a.take(A.RIFLE, 2, 1)
	t.check(a.canonical() == h0, "and back")
	a.queue_move(0, 1)
	t.check(a.canonical() != h0, "queue order is in the hash")

func test_army_arms_load_tolerates_bad_rows(t) -> void:
	var b = ArmsScr.new()
	b.from_save({"v": 1, "s": [-3, 5, 84, 5, 3 * A.SHIELD + 1, 0, 3 * A.SHIELD + 1, 7, 3 * A.ARROWS + 2, 9, 5],
		"qc": 4, "q": [A.MUSKET, 2, 0, 99, 40, 1, 1, 77, A.APC, 0, 0, 1, A.APC, 1, 0, 0, 7]})
	t.check(b.count(A.SHIELD, 1) == 7 and b.total(A.SHIELD) == 7, "valid cell loaded; zero / out-of-range cells skipped")
	t.check(b.count(A.ARROWS, 0) == 9 and b.count(A.ARROWS, 2) == 0, "an ammo cell above grade 0 folds into grade 0")
	t.check(b.queue_size() == 2 and b.queue_row(0) == PackedInt32Array([A.MUSKET, 2, 0]) and b.queue_row(1) == PackedInt32Array([A.APC, 1, 0]),
		"a wider (future) column set loads; bad and do-nothing rows dropped; trailing partial row ignored")
	var c = ArmsScr.new()
	c.from_save({"s": "junk", "q": 5})
	t.check(c.is_empty(), "junk fields load as empty")
	c.from_save({"qc": 2, "q": [A.SPEAR, 1]})
	t.check(c.is_empty(), "fewer columns than the code knows -> queue skipped")

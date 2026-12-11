extends RefCounted
## Schools, university and clinic (v0.2.1 jobs, lane v021-J3a; research/jobs-plan.md 7 + 4.2). Exists only while
## citizens.jobs_on (the facade makes it in jobs_switch_on / its load; with jobs off there is no instance, no save key
## and no canonical row, so jobs-off games stay byte-identical).
##
## Who studies (7.2 / 7.4; the study decision runs HERE, in this module's own daily pass, not at the household review:
## the review file belongs to another lane):
##   - Children (ls 1) from SCHOOL_AGE_DAYS old attend a public school with a free seat: Job.STUDY, jt = the school,
##     set through citizens.set_job. SCHOOL_DAYS days of attendance earn the School certificate.
##   - Adults (ls 0) study full-time (Job.STUDY) when the family decides it pays: ADULT_SCHOOL_DAYS at a school for the
##     certificate, UNI_DAYS at the university for a degree (Medicine, Science or Engineering by their best skill).
##     At most one adult of a family studies at a time.
## Learning gain: adults through jobs.credit (Job.STUDY -> Learning at STUDY_GAIN_PCT, at the household review);
## children here (jobs.credit skips children). Attended ticks: host.cit_take_worked(aid) when the host has it, else
## the elapsed ticks scaled to the work day (as jobs.gd does).
## Seats: a school teacher (a worker at the school) teaches 8 children or 4 adults (a child takes 1 unit of 8, an
## adult 2); a lecturer 4 students. Clinic: its workers are nurses; a worker with the Medicine degree is a doctor and
## doubles the effect (families.gd asks clinic_heal_hp / clinic_save_pct).
## Integer only, deterministic: households and agents in ascending id order, buildings in ascending bid order, no
## RNG here (the clinic's save roll lives in families.gd on its salted roll). CPU: one cheap staff refresh at sunrise,
## then SLICE households a tick until the day's pass is done.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

const SCHOOL_AGE_DAYS := 8           # children attend from this age (game days)
const SCHOOL_DAYS := 8               # a child's days of attendance for the School certificate
const ADULT_SCHOOL_DAYS := 2         # an adult's days at school for the certificate
const UNI_DAYS := 4                  # days at the university for a degree
const STUDY_HORIZON_DAYS := 20       # 7.4: the wage gain is weighed over this many days
const JOBLESS_BONUS_PCT := 150       # 7.4: members with no job weigh the gain +50%
const DEGREE_WAGE_PCT := 120         # a degree's job pays the going wage +20% (the qualified wage of a degree)
const KID_UNITS := 1                 # school seat units: a teacher has TEACHER_UNITS
const ADULT_UNITS := 2
const TEACHER_UNITS := 8
const LECTURER_SEATS := 4
const GRAD_ALL := 10                 # School certificate: every skill +10 ...
const GRAD_LEARN := 20               # ... and Learning +20 (on top)
const GRAD_DEGREE := 15              # a degree: its skill +15
const CLINIC_HEAL_HP := 20           # a staffed clinic: hurt colonists heal this much more a day (doubled by a doctor)
const CLINIC_SAVE_PCT := 25          # ... and this % of deaths that are not old age become "down" (doubled by a doctor)
const SLICE := 8                     # households per tick in the daily pass

enum K { SCHOOL, UNI, CLINIC }
const KIND_IDS := ["school", "university", "clinic"]

# Per agent (index = aid). seat 0 = not studying.
var seat := PackedInt32Array()       # school / university bid
var goal := PackedInt32Array()       # DC.CRED_* bits the study earns
var att := PackedInt64Array()        # attended ticks so far
var w0 := PackedInt64Array()         # adults: Learning worked ticks (sk.wt) at the last look
var tk := PackedInt64Array()         # children, fallback clock: tick of the last take
var kid := PackedByteArray()         # 1 = seated as a child (no adult job yet)
var since := PackedInt32Array()      # day seated (view)
var na := 0

# Jobs buildings, ascending bid (finished ones only). Read from the host at the switch (start), then kept by the
# building hooks; saved with the students (staff / doctor are the last sunrise's, so a loaded game decides the same).
var bids := PackedInt32Array()
var bk := PackedByteArray()          # K per row
var staff := PackedInt32Array()      # workers there at the last sunrise
var doc := PackedByteArray()         # clinic: a doctor worked there at the last sunrise
var used := PackedInt32Array()       # seat units taken (school: kids 1, adults 2; university: 1 a student)

var last_day := -1
var cur := 0                         # daily pass: households with id <= cur are done today
var running := false                 # daily pass in progress
var grads := 0                       # certificates + degrees given (stat)
## v021-edminister: true once an Education minister has run the schools of a chartered town. Then the schools keep
## stepping after the charter (citizens._step_chartered), children only (the economy runs the grown-ups' work).
## Saved ("ch") and hashed only when true, so a town without that minister saves and hashes as before.
var charter_on := false

func _ga(aid: int) -> void:
	if aid < na:
		return
	var m := maxi(aid + 1, na * 2)
	seat.resize(m)
	goal.resize(m)
	att.resize(m)
	w0.resize(m)
	tk.resize(m)
	kid.resize(m)
	since.resize(m)
	for i in range(na, m):
		seat[i] = 0
		goal[i] = 0
		att[i] = 0
		w0[i] = 0
		tk[i] = -1
		kid[i] = 0
		since[i] = 0
	na = m

# --- reads (J4 UI, J5 helper) ------------------------------------------------------------------------------------

## The school / university bid aid studies at (0 = none).
func seat_of(aid: int) -> int:
	return seat[aid] if aid > 0 and aid < na else 0

## The credential bits aid is studying for (0 = none).
func goal_of(aid: int) -> int:
	return goal[aid] if aid > 0 and aid < na and seat[aid] > 0 else 0

## Whole days of attendance so far, and the days the goal needs (0 when not studying).
func days_done(aid: int) -> int:
	return int(att[aid] / DC.WORK_DAY) if seat_of(aid) > 0 else 0

func days_need(c, aid: int) -> int:
	if seat_of(aid) <= 0:
		return 0
	return _need_days(c, aid)

## Students seated at bid.
func enrolled(bid: int) -> int:
	var n := 0
	for aid in na:
		n += int(seat[aid] == bid and bid > 0)
	return n

## [children at school, adults at school, students at university] (ascending scan; view only).
func enrolled_counts() -> PackedInt32Array:
	var out := PackedInt32Array([0, 0, 0])
	for aid in na:
		var b: int = seat[aid]
		if b <= 0:
			continue
		var i := bids.bsearch(b)
		if i < bids.size() and bids[i] == b and bk[i] == K.UNI:
			out[2] += 1
		elif kid[aid] == 1:
			out[0] += 1
		else:
			out[1] += 1
	return out

## Workers counted at bid at the last sunrise (teachers / lecturers / nurses).
func staff_of(bid: int) -> int:
	var i := _row(bid)
	return staff[i] if i >= 0 else 0

## Seat units free at bid now (a school: a child takes KID_UNITS, an adult ADULT_UNITS; a university: 1 a student).
func free_units(bid: int) -> int:
	var i := _row(bid)
	return maxi(0, _cap(i) - used[i]) if i >= 0 else 0

## Clinic effects (0 = no staffed clinic). A doctor anywhere doubles them.
func clinic_heal_hp() -> int:
	return CLINIC_HEAL_HP * _clinic_mult()

func clinic_save_pct() -> int:
	return CLINIC_SAVE_PCT * _clinic_mult()

func _clinic_mult() -> int:
	var nurse := false
	for i in bids.size():
		if bk[i] == K.CLINIC and staff[i] > 0:
			if doc[i] == 1:
				return 2
			nurse = true
	return 1 if nurse else 0

# --- facade hooks -------------------------------------------------------------------------------------------------

func on_building_done(c, bid: int, kind: String) -> void:
	var k := KIND_IDS.find(kind)
	if k < 0 or bid <= 0 or _row(bid) >= 0:
		return
	var i := bids.bsearch(bid)
	bids.insert(i, bid)
	bk.insert(i, k)
	staff.insert(i, _workers(c, bid))
	doc.insert(i, 0)
	used.insert(i, 0)

func on_building_removed(c, bid: int) -> void:
	var i := _row(bid)
	if i < 0:
		return
	bids.remove_at(i)
	bk.remove_at(i)
	staff.remove_at(i)
	doc.remove_at(i)
	used.remove_at(i)
	for aid in na:
		if seat[aid] == bid:
			_unseat(c, aid, true)

func on_agent_removed(aid: int) -> void:
	if aid <= 0 or aid >= na:
		return
	if seat[aid] > 0:
		var i := _row(seat[aid])
		if i >= 0:
			used[i] = maxi(0, used[i] - _units(i, aid))
	seat[aid] = 0
	goal[aid] = 0
	att[aid] = 0
	w0[aid] = 0
	tk[aid] = -1
	kid[aid] = 0
	since[aid] = 0

# --- the daily pass ----------------------------------------------------------------------------------------------

func step(c, day: int, heavy: bool) -> void:
	if day != last_day:
		last_day = day
		_sunrise(c)
		return                       # the sunrise refresh is this tick's work
	if not running or heavy:
		return
	var ids: PackedInt32Array = c.hh.ids()
	var done := 0
	var i := ids.bsearch(cur + 1)
	while i < ids.size() and done < SLICE:
		var hid: int = ids[i]
		cur = hid
		_household(c, hid, day)
		done += 1
		i += 1
	if i >= ids.size():
		running = false

## Sunrise: staff per building (few), the doctor flag, then the day's household pass starts.
func _sunrise(c) -> void:
	for i in bids.size():
		staff[i] = _workers(c, bids[i])
		doc[i] = 0
	if bids.size() > 0 and c.sk != null:
		var sk = c.sk
		for aid in range(1, sk.n):   # Medicine degree holders only (rare): a doctor working at a clinic
			if (sk.cred[aid] & DC.CRED_MED) == 0:
				continue
			var a: Dictionary = c.host.cit_agent(aid)
			if a.is_empty():
				continue
			var i := _row(int(a.get("jt", 0)))
			if i >= 0 and bk[i] == K.CLINIC and int(a.get("job", 0)) != DC.Job.STUDY:
				doc[i] = 1
	cur = 0
	running = c.hh.ids().size() > 0 and bids.size() > 0

func _household(c, hid: int, day: int) -> void:
	var mem: PackedInt32Array = c.hh.members[hid]
	var adult_student := false
	for aid in mem:
		_ga(aid)
		if seat[aid] > 0:
			_attend(c, hid, aid, day)
			if seat[aid] > 0 and kid[aid] == 0:
				adult_student = true
	for aid in mem:                  # children to school
		if seat[aid] == 0:
			_enrol_child(c, aid, day)
	if not adult_student and not bool(c.chartered):
		_decide(c, hid, day)         # v021-edminister: after the charter only children are seated (no family study plans)

## Credit one student and graduate them when the days are in.
func _attend(c, hid: int, aid: int, day: int) -> void:
	var a: Dictionary = c.host.cit_agent(aid)
	if a.is_empty():
		return
	var bid: int = seat[aid]
	var child := int(a.get("ls", 0)) == 1
	if child:
		var worked := _take(c, aid)
		if worked > 0:
			c.sk.gain(aid, DC.SK_LEARN, worked, day, DC.STUDY_GAIN_PCT)
			att[aid] += worked
	else:
		if kid[aid] == 1:            # grew up at school: keeps the seat as an adult student
			kid[aid] = 0
			w0[aid] = _wt(c, aid)
			var i := _row(bid)
			if i >= 0:
				used[i] += ADULT_UNITS - KID_UNITS
			c.set_job(aid, DC.Job.STUDY, bid)
		elif int(a.get("job", 0)) != DC.Job.STUDY or int(a.get("jt", 0)) != bid:
			_unseat(c, aid, false)   # took other work: the seat goes (no certificate)
			return
		var w: int = _wt(c, aid)
		att[aid] += maxi(0, w - w0[aid])
		w0[aid] = w
	if att[aid] >= int(_need_days(c, aid)) * DC.WORK_DAY:
		_graduate(c, hid, aid, day)

func _graduate(c, hid: int, aid: int, day: int) -> void:
	var g: int = goal[aid]
	var sk = c.sk
	sk.give_cred(aid, g)
	if g == DC.CRED_SCHOOL:
		for s in DC.SK_COUNT:
			sk.set_level(aid, s, sk.level(aid, s) + GRAD_ALL + (GRAD_LEARN if s == DC.SK_LEARN else 0), day)
		c.note(hid, "member %d earned the School certificate" % aid)
	else:
		var s := _degree_skill(g)
		sk.set_level(aid, s, sk.level(aid, s) + GRAD_DEGREE, day)
		c.note(hid, "member %d earned a %s degree" % [aid, _degree_name(g)])
	grads += 1
	c.count_stat("graduates")
	_unseat(c, aid, false)

## Seat a school-age child at the first school (ascending bid) with room.
func _enrol_child(c, aid: int, day: int) -> void:
	if c.sk.has_cred(aid, DC.CRED_SCHOOL):
		return
	var a: Dictionary = c.host.cit_agent(aid)
	if a.is_empty() or int(a.get("ls", 0)) != 1:
		return
	var born = a.get("born")
	if born != null and (int(c._tick) - int(born)) / Defs.DAY_TICKS < SCHOOL_AGE_DAYS:
		return
	var i := _free_row(K.SCHOOL, KID_UNITS)
	if i < 0:
		return
	_seat(c, aid, i, DC.CRED_SCHOOL, true, day)

## 7.4: the family's study decision, one adult at most, ascending aid. Reason line in the family's notes.
func _decide(c, hid: int, day: int) -> void:
	var sk = c.sk
	var jobs = c.jobs
	for aid in c.hh.members[hid]:
		var a: Dictionary = c.host.cit_agent(aid)
		if a.is_empty() or int(a.get("ls", 0)) != 0:
			continue
		var job: int = int(a.get("job", 0))
		if job == DC.Job.CREW or job == DC.Job.STUDY:
			continue                 # the works crew is the government's; already studying
		var cred: int = sk.cred_of(aid)
		var k: int
		var g: int
		var s: int
		var qw: int
		if (cred & DC.CRED_SCHOOL) == 0:
			k = K.SCHOOL
			g = DC.CRED_SCHOOL
			s = DC.SK_LEARN
			qw = int(jobs.going[s])
		elif (cred & DC.CRED_DEGREE) == 0:
			k = K.UNI
			s = sk.top_skill(aid)
			g = _degree_for(s)
			s = _degree_skill(g)
			qw = int(jobs.going[s]) * DEGREE_WAGE_PCT / 100
		else:
			continue
		var units := ADULT_UNITS if k == K.SCHOOL else 1
		var i := _free_row(k, units)
		if i < 0:
			continue
		var days := ADULT_SCHOOL_DAYS if k == K.SCHOOL else UNI_DAYS
		var cw: int = _cur_wage(c, aid, job, int(a.get("jt", 0)))
		var gain: int = (qw - cw) * STUDY_HORIZON_DAYS
		if job == DC.Job.NONE:
			gain = gain * JOBLESS_BONUS_PCT / 100
		var lost: int = cw * days - _grant(c) * days
		if gain <= lost:
			continue
		if c.held(hid, Defs.Res.FOOD) < cw * DC.WAGE_RESERVE_DAYS:
			continue                 # the family can't cover the lost wage for WAGE_RESERVE_DAYS
		_seat(c, aid, i, g, false, day)
		c.note(hid, "member %d is studying at the %s: %s earn %d meals, they earn %d" \
				% [aid, KIND_IDS[k], _earners(s), qw, cw])
		return

# --- internals ----------------------------------------------------------------------------------------------------

func _seat(c, aid: int, i: int, g: int, child: bool, day: int) -> void:
	_ga(aid)
	seat[aid] = bids[i]
	goal[aid] = g
	att[aid] = 0
	kid[aid] = 1 if child else 0
	since[aid] = day
	tk[aid] = c._tick
	w0[aid] = _wt(c, aid)
	used[i] += _units(i, aid)
	c.set_job(aid, DC.Job.STUDY, bids[i])

func _unseat(c, aid: int, gone: bool) -> void:
	var bid: int = seat[aid]
	var i := _row(bid)
	if i >= 0:
		used[i] = maxi(0, used[i] - _units(i, aid))
	seat[aid] = 0
	goal[aid] = 0
	att[aid] = 0
	kid[aid] = 0
	since[aid] = 0
	tk[aid] = -1
	var a: Dictionary = c.host.cit_agent(aid)
	if not a.is_empty() and int(a.get("job", 0)) == DC.Job.STUDY and int(a.get("jt", 0)) == bid:
		c.set_job(aid, DC.Job.NONE, 0)
	elif gone and not a.is_empty() and int(a.get("ls", 0)) == 1:
		c.set_job(aid, DC.Job.NONE, 0)

## Attended ticks of a seated child since the last take: the host's counter, else elapsed scaled to the work day.
func _take(c, aid: int) -> int:
	if c.host.has_method("cit_take_worked"):
		return int(c.host.cit_take_worked(aid))
	var t0: int = tk[aid]
	tk[aid] = c._tick
	if t0 < 0:
		return 0
	return int((c._tick - t0) * DC.WORK_DAY / Defs.DAY_TICKS)

func _wt(c, aid: int) -> int:
	var sk = c.sk
	return int(sk.wt[aid * DC.SK_COUNT + DC.SK_LEARN]) if aid < sk.n else 0

func _need_days(c, aid: int) -> int:
	var i := _row(seat[aid])
	if i >= 0 and bk[i] == K.UNI:
		return UNI_DAYS
	if kid[aid] == 1:
		return SCHOOL_DAYS
	return ADULT_SCHOOL_DAYS

func _units(i: int, aid: int) -> int:
	if bk[i] == K.UNI:
		return 1
	return KID_UNITS if kid[aid] == 1 else ADULT_UNITS

func _cap(i: int) -> int:
	match bk[i]:
		K.SCHOOL:
			return staff[i] * TEACHER_UNITS
		K.UNI:
			return staff[i] * LECTURER_SEATS
	return 0

func _free_row(k: int, units: int) -> int:
	for i in bids.size():
		if bk[i] == k and _cap(i) - used[i] >= units:
			return i
	return -1

func _row(bid: int) -> int:
	if bid <= 0:
		return -1
	var i := bids.bsearch(bid)
	return i if i < bids.size() and bids[i] == bid else -1

func _workers(c, bid: int) -> int:
	var b: Dictionary = c.host.cit_building(bid)
	if b.is_empty() or not bool(b.get("done", true)):
		return 0
	return int(b.get("workers", 0))

func _cur_wage(c, aid: int, job: int, jt: int) -> int:
	var w: int = int(c.jobs.wage_of(aid))
	if w > 0 or job == DC.Job.NONE:
		return w
	var js: PackedInt32Array = c.jobs.job_skill(c, aid, job, jt)
	return int(c.jobs.going[js[0]]) if js[0] >= 0 else 0

func _grant(c) -> int:
	var g = c.gov.get("study_grant") if c.gov != null else null
	return int(g) if g != null else 0

static func _degree_for(s: int) -> int:
	if s == DC.SK_HEAL:
		return DC.CRED_MED
	if s == DC.SK_LEARN:
		return DC.CRED_SCI
	return DC.CRED_ENG

static func _degree_skill(g: int) -> int:
	if g == DC.CRED_MED:
		return DC.SK_HEAL
	if g == DC.CRED_SCI:
		return DC.SK_LEARN
	return DC.SK_CRAFT

static func _degree_name(g: int) -> String:
	if g == DC.CRED_MED:
		return "Medicine"
	if g == DC.CRED_SCI:
		return "Science"
	return "Engineering"

static func _earners(s: int) -> String:
	match s:
		DC.SK_LEARN:
			return "researchers"
		DC.SK_HEAL:
			return "nurses"
		DC.SK_CRAFT:
			return "craftsmen"
	return "workers"

## At the switch (the facade's jobs_switch_on): the finished jobs buildings from the host, ascending.
func start(c, day: int) -> void:
	last_day = day
	bids = PackedInt32Array()
	bk = PackedByteArray()
	staff = PackedInt32Array()
	doc = PackedByteArray()
	used = PackedInt32Array()
	var all: PackedInt32Array = c.host.cit_building_ids().duplicate()
	all.sort()
	for bid in all:
		var b: Dictionary = c.host.cit_building(bid)
		if b.is_empty() or not bool(b.get("done", false)):
			continue
		var k := KIND_IDS.find(str(b.get("kind", "")))
		if k < 0:
			continue
		bids.append(bid)
		bk.append(k)
		staff.append(int(b.get("workers", 0)))
		doc.append(0)
		used.append(0)

## Seat units from the seated students (after a load).
func _recount() -> void:
	used = PackedInt32Array()
	used.resize(bids.size())
	used.fill(0)
	for aid in na:
		var i := _row(seat[aid]) if seat[aid] > 0 else -1
		if i >= 0:
			used[i] += _units(i, aid)

# --- save / canonical ---------------------------------------------------------------------------------------------

func _rows() -> Array:
	var out: Array = []
	for aid in na:
		if seat[aid] > 0:
			out.append([aid, seat[aid], goal[aid], att[aid], w0[aid], tk[aid], kid[aid], since[aid]])
	return out

func _brows() -> Array:
	var out: Array = []
	for i in bids.size():
		out.append([bids[i], bk[i], staff[i], doc[i]])
	return out

func to_save() -> Dictionary:
	var d := {"st": _rows(), "bl": _brows(), "last_day": last_day, "cur": cur, "run": 1 if running else 0,
		"grads": grads}
	if charter_on:
		d["ch"] = 1
	return d

func from_save(d: Dictionary) -> void:
	seat = PackedInt32Array()
	goal = PackedInt32Array()
	att = PackedInt64Array()
	w0 = PackedInt64Array()
	tk = PackedInt64Array()
	kid = PackedByteArray()
	since = PackedInt32Array()
	na = 0
	for r in d.get("st", []):
		var aid := int(r[0])
		if aid <= 0:
			continue
		_ga(aid)
		seat[aid] = int(r[1])
		goal[aid] = int(r[2])
		att[aid] = int(r[3])
		w0[aid] = int(r[4])
		tk[aid] = int(r[5])
		kid[aid] = int(r[6])
		since[aid] = int(r[7])
	bids = PackedInt32Array()
	bk = PackedByteArray()
	staff = PackedInt32Array()
	doc = PackedByteArray()
	for r in d.get("bl", []):
		bids.append(int(r[0]))
		bk.append(int(r[1]))
		staff.append(int(r[2]))
		doc.append(int(r[3]))
	_recount()
	last_day = int(d.get("last_day", -1))
	cur = int(d.get("cur", 0))
	running = int(d.get("run", 0)) == 1
	grads = int(d.get("grads", 0))
	charter_on = int(d.get("ch", 0)) == 1

func canonical() -> Array:
	var out := ["schools", _rows(), _brows(), last_day, cur, 1 if running else 0, grads]
	if charter_on:
		out.append_array(["ch", 1])
	return out

## v021-edminister: the Education minister's daily reading (one pass over the families, ascending ids):
## [children of school age with no seat and no certificate, children seated, free child units in staffed schools,
##  schools, schools with no staff, universities, anchor x, anchor y]. The anchor is the home of the family with the
## most children waiting (the lower id on a tie), else the town centre: a new school goes near it.
func seat_report(c) -> PackedInt64Array:
	var out := PackedInt64Array([0, 0, 0, 0, 0, 0, 0, 0])
	for i in bids.size():
		if bk[i] == K.SCHOOL:
			out[3] += 1
			if staff[i] <= 0:
				out[4] += 1
			out[2] += maxi(0, _cap(i) - used[i])
		elif bk[i] == K.UNI:
			out[5] += 1
	var at: Vector2i = c.host.cit_center()
	var best := 0
	var best_hid := 0
	for hid in c.hh.ids():
		var w := 0
		for aid in c.hh.members[hid]:
			if aid < na and seat[aid] > 0:
				if kid[aid] == 1:
					out[1] += 1
				continue
			if c.sk != null and c.sk.has_cred(aid, DC.CRED_SCHOOL):
				continue
			var a: Dictionary = c.host.cit_agent(aid)
			if a.is_empty() or int(a.get("ls", 0)) != 1:
				continue
			var born = a.get("born")
			if born != null and (int(c._tick) - int(born)) / Defs.DAY_TICKS < SCHOOL_AGE_DAYS:
				continue
			w += 1
		out[0] += w
		if w > best:
			best = w
			best_hid = hid
	if best_hid > 0:
		var hb: int = c.hh.home[best_hid]
		var b: Dictionary = c.host.cit_building(hb) if hb > 0 else {}
		if not b.is_empty():
			at = Vector2i(int(b.get("x", at.x)), int(b.get("y", at.y)))
	out[6] = at.x
	out[7] = at.y
	return out

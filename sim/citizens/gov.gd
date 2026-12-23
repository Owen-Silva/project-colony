extends RefCounted
## Self-running citizens: Owen's government before the charter (plan section 3, phase 0 part): the laws (rations,
## levy, shelter grant, work day, night work), the works crew (slots + pay in meals), land-use painting (forwarded to
## land.gd), approval and petitions. Commands arrive as "cit_*" dicts (CITIZENS_CONTRACT section 2) and are refused
## with a plain sentence when invalid. Lane gov-laws: the work day and night work laws act in the colony, Owen answers
## petitions (cit_petition) and posts bounties (cit_bounty). Grants for a kind, the public stall and procurement are
## still phase 3. Integer only.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

var laws: Dictionary = DC.LAW_DEFAULTS.duplicate()
var crew_slots := 0
## Lane cit-idle: Owen set the crew places himself (a cit_crew command). Until he does, the host grows and shrinks
## them with the public jobs left empty and the public food that pays them (host_colony._crew_auto).
var crew_set := false
var crew_pay := DC.CREW_PAY_DEFAULT
var pay_day := 0              # last game day the crew was paid
## Lane cit-idle r2: meals credited to the public food (pub jobs, the levy, bounty loads; not the landing): today,
## yesterday, the day before. Rolled at each sunrise (pay_crew); host._crew_auto keeps the crew bill within it.
var food_in := PackedInt32Array([0, 0, 0])
## Lane gov-laws: open bounties, ascending id: {"id", "res", "units", "reward" (meals per 10), "done", "paid"}.
var bounties: Array = []
var bounty_next_id := 1
## Derived from laws (set by _set_law and from_save, never saved): read every work tick by the colony.
## v0.2.1 jobs (lane v021-J2, plan 6.3), two levers for wage jobs and schooling, in meals a day from the public food
## (0 = off, the default; set only while the world has jobs on): study_grant to a student's family for each member in
## Job.STUDY; post_bonus on top of the crew pay for a crew member at a skilled post (a kind with a DefsCit.QUAL_OF_KIND
## row). Plain fields beside `laws` (DefsCit.LAW_NAMES is the J1 list): saved and hashed only when not 0, so a world
## that never sets them stays byte-identical. Plan 6.4 is unchanged: the military is the government's alone (army
## buildings stay public; families never own or staff them).
var study_grant := 0
var post_bonus := 0
const JOBS_LAW_MAX := 10
var wpct := 100
var fires := false

const PET_CAMPFIRE := "a campfire to sleep by until their home is built"
const PET_DEPOT := "a depot for their goods"
const PET_DEPOT_KIND := "storage"   # a granted depot petition places this (the crate is not buildable)
const PET_STUMPS := "the stumps round their home dug out"   # lane v021-qol2: granted = a public "stumps" work area

func law(name: String) -> Variant:
	return laws.get(name, null)

func levy_bp() -> int:
	return int(laws["levy"])

func work_pct() -> int:
	return wpct

func _derive() -> void:
	var i: int = DC.WORK_DAYS.find(str(laws["work_day"]))
	wpct = int(DC.WORK_DAY_PCT[maxi(0, i)])
	fires = str(laws["night_work"]) == "fires"

## 0 off, 1 hungry only, 2 equal shares.
func ration_mode() -> int:
	return maxi(0, DC.RATIONS.find(str(laws["rations"])))

func grants_on() -> bool:
	return int(laws["shelter_grant"]) == 1

## Apply a cit_* command. "" = applied, else the refusal (shown to Owen as is).
func apply(cmd: Dictionary, c) -> String:
	var t: String = str(cmd.get("type", ""))
	if t == "cit_law":
		return _set_law(str(cmd.get("name", "")), cmd.get("value", null), c)
	if t == "cit_crew":
		var slots: int = int(cmd.get("slots", crew_slots))
		var pay: int = int(cmd.get("pay", crew_pay))
		if slots < 0 or slots > DC.CREW_SLOTS_MAX:
			return "The works crew is 0 to %d people" % DC.CREW_SLOTS_MAX
		if pay < 0 or pay > 20:
			return "Crew pay is 0 to 20 meals a day"
		crew_slots = slots
		crew_pay = pay
		crew_set = true
		c.log_line("Works crew: %d places at %d meals a day" % [slots, pay])
		return ""
	if t == "cit_zone":
		var z: int = DC.ZONE_NAMES.find(str(cmd.get("zone", "")))
		if z < 0:
			return "Land use is open, homes, farms, workshops or reserve"
		c.land.paint(int(cmd.get("x0", 0)), int(cmd.get("y0", 0)), int(cmd.get("x1", 0)), int(cmd.get("y1", 0)), z)
		c.log_line("Land use: %s painted" % DC.ZONE_NAMES[z])
		return ""
	if t == "cit_petition":
		return _answer(int(cmd.get("hid", 0)), str(cmd.get("answer", "")), c)
	if t == "cit_bounty":
		return _bounty_cmd(cmd, c)
	return "Unknown citizens command %s" % t

func _set_law(name: String, value, c) -> String:
	match name:
		"rations":
			if not DC.RATIONS.has(str(value)):
				return "Rations are off, hungry or equal"
			laws[name] = str(value)
		"levy":
			var bp := -1
			if value is String:
				if str(value).is_valid_int():
					bp = int(value)
			elif value != null:
				bp = int(value)   # int, or a JSON number
			if bp < 0 or bp > DC.LEVY_MAX:
				return "Levy is 0 to %d %%" % (DC.LEVY_MAX / 100)
			laws[name] = bp
		"shelter_grant":
			var on := int(value)
			if on != 0 and on != 1:
				return "Shelter grant is 0 (off) or 1 (on)"
			laws[name] = on
		"work_day":
			if not DC.WORK_DAYS.has(str(value)):
				return "Work day is short, normal or long"
			laws[name] = str(value)
		"night_work":
			if not DC.NIGHT_WORK.has(str(value)):
				return "Night work is home or fires"
			laws[name] = str(value)
		"study_grant", "post_bonus":   # v0.2.1 jobs (lane v021-J2)
			return _set_jobs_law(name, value, c)
		_:
			return "Unknown law %s" % name
	_derive()
	c.log_line("Law: %s = %s" % [name, str(laws[name])])
	return ""

## v0.2.1 jobs: study_grant / post_bonus, 0..JOBS_LAW_MAX meals a day; only in a world with wage jobs on.
func _set_jobs_law(name: String, value, c) -> String:
	if not bool(c.jobs_on):
		return "Wage jobs are off in this world"
	var n := -1
	if value is String:
		if str(value).is_valid_int():
			n = int(value)
	elif value != null:
		n = int(value)
	if n < 0 or n > JOBS_LAW_MAX:
		return "%s is 0 to %d meals a day" % ["Study grant" if name == "study_grant" else "Skilled post bonus", JOBS_LAW_MAX]
	if name == "study_grant":
		study_grant = n
	else:
		post_bonus = n
	c.log_line("Law: %s = %d" % [name, n])
	return ""

## v0.2.1 jobs: the day's study grants and skilled-post bonuses from the public food (pay_crew, once a day; the
## agents in their fixed list order, the crew in crew order). Returns the people it could not pay in full.
func _pay_jobs_laws(c) -> int:
	var short := 0
	if study_grant > 0:
		for aid in c.host.cit_agent_ids():
			var a: Dictionary = c.host.cit_agent(int(aid))
			if int(a.get("job", 0)) != DC.Job.STUDY:
				continue
			var hid: int = c.household_of(int(aid))
			if hid > 0 and _pay_meals(c, hid, study_grant) < study_grant:
				short += 1
	if post_bonus > 0:
		for aid in c.crew_ids():
			var a: Dictionary = c.host.cit_agent(int(aid))
			var bid := int(a.get("b", 0))
			if bid <= 0 or int(DC.qual_of_kind(c.jobs.kind_of(c, bid))[3]) == DC.QM_NONE:
				continue
			var hid: int = c.household_of(int(aid))
			if hid > 0 and _pay_meals(c, hid, post_bonus) < post_bonus:
				short += 1
	return short

static func _pay_meals(c, hid: int, want: int) -> int:
	var paid := 0
	for r in Defs.FOOD_EAT_ORDER:
		if paid >= want:
			break
		paid += c.transfer(0, hid, r, want - paid)
	return paid

## Approval drifts a quarter of the way to its target at each review (no dice: every term has a cause).
func update_approval(c, hid: int) -> void:
	var hh = c.hh
	var target := 70
	if hh.hungry[hid] > 0:
		target -= 25
	if hh.rations[hid] > 0:
		target -= 10
	var levy := levy_bp()
	if levy > DC.LEVY_UNPOPULAR:
		target -= (levy - DC.LEVY_UNPOPULAR) / 100
	elif levy < 1000:
		target += 5
	if str(laws["work_day"]) == "long":
		target -= 10
	elif str(laws["work_day"]) == "short":
		target += 5
	if hh.get_sat(hid, DC.Tier.SHELTER) >= DC.BP:
		target += 10
	if hh.petition[hid] != "" and hh.pet_granted[hid] == 0:
		target -= 5               # lane gov-laws: a granted petition is a promise; the family waits on it
	target = clampi(target, 0, 100)
	var a: int = hh.approval[hid]
	hh.approval[hid] = a + (target - a) / 4

## Petitions (plan 3): an unmet need only public works can fix. One open per household; met = approval + 10.
## Lane gov-laws: a granted petition not met within DC.PROMISE_DAYS game days costs approval once and reopens; a
## declined one keeps the family quiet until hh.pet_quiet.
func update_petition(c, hid: int) -> void:
	var hh = c.hh
	var cur: String = hh.petition[hid]
	if hh.pet_quiet[hid] != 0 and int(c.host.cit_day()) >= hh.pet_quiet[hid]:
		hh.pet_quiet[hid] = 0     # the quiet after a refusal is over
	var want := ""
	if hh.home[hid] == 0 and not c.has_campfire():
		want = PET_CAMPFIRE
	elif c.host.cit_depots().size() == 0:
		want = PET_DEPOT
	elif bool(c.jobs_on) and hh.home[hid] > 0 and (cur == PET_STUMPS or (cur == "" and hh.pet_quiet[hid] == 0)):
		# Lane v021-qol2: stumps crowding the home plot (no stump left = met). Only scanned while it can matter. A
		# v0.2.1 petition: worlds without jobs (old saves) keep their v0.2.0 petitions exactly (CIT_JOBS off_control).
		var n := _home_stumps(c, hid)
		if n >= DC.PET_STUMPS_MIN or (n > 0 and cur == PET_STUMPS):
			want = PET_STUMPS
	if cur != "" and want == "":
		hh.petition[hid] = ""
		hh.approval[hid] = mini(100, hh.approval[hid] + 10)
		c.log_line("Family %d's petition was met (%s)" % [hh.crest[hid], cur])
		hh.pet_granted[hid] = 0
	elif cur != "" and hh.pet_granted[hid] > 0 and int(c.host.cit_day()) - hh.pet_granted[hid] >= DC.PROMISE_DAYS:
		hh.pet_granted[hid] = 0
		hh.approval[hid] = maxi(0, hh.approval[hid] - DC.PROMISE_BROKEN)
		c.note(hid, "was promised %s %d days ago and is still waiting" % [cur, DC.PROMISE_DAYS])
		c.log_line("Family %d's granted petition is still not met after %d days (%s): approval -%d" % [hh.crest[hid],
			DC.PROMISE_DAYS, cur, DC.PROMISE_BROKEN])
	elif want != "" and cur == "" and hh.pet_quiet[hid] == 0:
		hh.petition[hid] = want
		c.note(hid, "petitions the government for %s" % want)
		c.log_line("Family %d asks for %s" % [hh.crest[hid], want])

## Crew pay at the first tick of each new day: pay meals from the public food to each crew member's household.
func pay_crew(c, day: int) -> void:
	if day == pay_day:
		return
	pay_day = day
	food_in[2] = food_in[1]
	food_in[1] = food_in[0]
	food_in[0] = 0
	if (study_grant > 0 or post_bonus > 0) and bool(c.jobs_on):   # v0.2.1 jobs: before the crew pay's early return
		var js := _pay_jobs_laws(c)
		if js > 0:
			c.log_line("The public stock could not pay %d study grants or post bonuses today" % js)
	if crew_pay <= 0:
		return
	if bool(c.chartered) and bool(c.jobs_on):
		return   # lane v021-crewwage: after the charter the economy pays the crew the public wage in money (no meals)
	var short := 0
	for aid in c.crew_ids():
		var hid: int = c.household_of(aid)
		if hid <= 0:
			continue
		var paid := 0
		for r in Defs.FOOD_EAT_ORDER:
			var want := crew_pay - paid
			if want <= 0:
				break
			paid += c.transfer(0, hid, r, want)
		if paid < crew_pay:
			short += 1
	if short > 0:
		c.log_line("The public stock could not pay %d of the crew today" % short)

# --- Petitions answered (lane gov-laws) ---------------------------------------------------------------------------

## Owen answers family hid's open petition. Grant: the asked-for public work is placed as a public site (a campfire by
## the family's home or members, a depot by the town centre; an unfinished public site of that kind already placed
## is taken as the promise instead), approval + DC.GRANT_GAIN. Decline: approval - DC.DECLINE_HIT, the petition
## closes, no new one for DC.DECLINE_QUIET_DAYS days.
func _answer(hid: int, ans: String, c) -> String:
	var hh = c.hh
	if ans != "grant" and ans != "decline":
		return "A petition is answered grant or decline"
	if not hh.is_alive(hid):
		return "There is no such family"
	var fam := "Family %d" % hh.crest[hid]
	var cur: String = hh.petition[hid]
	if cur == "":
		return "%s has no open petition" % fam
	if hh.pet_granted[hid] > 0:
		return "%s's petition is already granted" % fam
	var day: int = maxi(1, int(c.host.cit_day()))
	if ans == "decline":
		hh.petition[hid] = ""
		hh.approval[hid] = maxi(0, hh.approval[hid] - DC.DECLINE_HIT)
		hh.pet_quiet[hid] = day + DC.DECLINE_QUIET_DAYS
		c.note(hid, "was refused %s" % cur)
		c.log_line("%s's petition was declined (%s)" % [fam, cur])
		return ""
	if cur == PET_STUMPS:
		return _grant_stumps(c, hid, fam, day)
	var kind: String = "campfire" if cur == PET_CAMPFIRE else PET_DEPOT_KIND
	var bid := _open_site(c, kind)
	if bid == 0:
		var spot := _free_spot(c, kind, _pet_anchor(c, hid, kind))
		if spot.y == NO_SPOT:
			return "There is no room for a %s near %s" % [kind, "their home" if kind == "campfire" else "the town centre"]
		bid = int(c.host.cit_place(kind, spot.x, spot.y, 0))
		if bid <= 0:
			return "There is no room for a %s near %s" % [kind, "their home" if kind == "campfire" else "the town centre"]
	hh.pet_granted[hid] = day
	hh.approval[hid] = mini(100, hh.approval[hid] + DC.GRANT_GAIN)
	c.note(hid, "was promised %s" % cur)
	c.log_line("%s's petition was granted: a public %s (site %d) within %d days" % [fam, kind, bid, DC.PROMISE_DAYS])
	return ""

const NO_SPOT := -(1 << 30)

## Lane v021-qol2: the home plot a stump petition is about: family hid's home footprint grown by DC.PET_STUMPS_R
## tiles each way (x may run past the seam; the host wraps it). Size 0 = no home.
func _stump_plot(c, hid: int) -> Rect2i:
	var hb: int = c.hh.home[hid]
	if hb <= 0:
		return Rect2i()
	var b: Dictionary = c.host.cit_building_pos(hb)
	if b.is_empty():
		return Rect2i()
	var sz: Vector2i = Levels.size(str(b.kind), int(b.lv)) if b.has("lv") else Defs.bdef(str(b.kind)).size   # the grown lot
	var r := DC.PET_STUMPS_R
	return Rect2i(int(b.x) - r, int(b.y) - r, sz.x + 2 * r, sz.y + 2 * r)

## Stumps on family hid's home plot (about 36 tile reads, once per household review, and only while it can matter).
func _home_stumps(c, hid: int) -> int:
	var rc := _stump_plot(c, hid)
	var n := 0
	for y in range(rc.position.y, rc.end.y):
		for x in range(rc.position.x, rc.end.x):
			if int(c.host.cit_terrain(x, y)) == Defs.Terrain.STUMP:
				n += 1
	return n

## Grant a stump petition: a public "stumps" work area over the home plot (the crew dig it out; an open one there
## already is the promise again). Met when no stump is left on the plot.
func _grant_stumps(c, hid: int, fam: String, day: int) -> String:
	var hh = c.hh
	var rc := _stump_plot(c, hid)
	var area := 0
	if rc.size.x > 0:
		area = int(c.host.cit_dig_area(rc.position.x, rc.position.y, rc.end.x - 1, rc.end.y - 1))
	if area <= 0:
		return "There are no stumps left to dig round %s's home" % fam
	hh.pet_granted[hid] = day
	hh.approval[hid] = mini(100, hh.approval[hid] + DC.GRANT_GAIN)
	c.note(hid, "was promised %s" % PET_STUMPS)
	c.log_line("%s's petition was granted: the crew dig out the stumps round their home (area %d) within %d days" % [
		fam, area, DC.PROMISE_DAYS])
	return ""

## An unfinished public site that answers `kind` (any depot kind for a depot), else 0.
func _open_site(c, kind: String) -> int:
	var depot: bool = DC.DEPOT_KINDS.has(kind)
	for bid in c.host.cit_building_ids():
		var b: Dictionary = c.host.cit_building(bid)
		if b.is_empty() or bool(b.get("done", true)) or int(b.get("own", 0)) != 0:
			continue
		var k: String = str(b.get("kind", ""))
		if k == kind or (depot and DC.DEPOT_KINDS.has(k)):
			return int(bid)
	return 0

## Where to look: a campfire by the family's home, else its first member, else the town centre; a depot by the centre.
func _pet_anchor(c, hid: int, kind: String) -> Vector2i:
	var at: Vector2i = c.host.cit_center()
	if kind != "campfire":
		return at
	var hb: int = c.hh.home[hid]
	if hb > 0:
		var b: Dictionary = c.host.cit_building(hb)
		if not b.is_empty():
			return Vector2i(int(b.get("x", at.x)), int(b.get("y", at.y)))
	for aid in c.hh.members[hid]:
		var a: Dictionary = c.host.cit_agent(aid)
		if not a.is_empty() and a.has("x"):
			return Vector2i(int(a.x), int(a.y))
	return at

## A deterministic ring search round `at` (rings 2..DC.PETITION_SPOT_RINGS, clockwise from the top-left corner): the
## footprint plus a one-tile walkway free of blocked tiles (cheap), then the host's full placement check (at most
## DC.PETITION_SPOT_CHECKS of them). (x, NO_SPOT) = none.
func _free_spot(c, kind: String, at: Vector2i) -> Vector2i:
	var host = c.host
	var sz: Vector2i = Defs.bdef(kind).size
	var checks := 0
	for d in range(2, DC.PETITION_SPOT_RINGS + 1):
		for k in 8 * d:
			var side: int = k / (2 * d)
			var o: int = k % (2 * d)
			var dx := 0
			var dy := 0
			match side:
				0:
					dx = -d + o
					dy = -d
				1:
					dx = d
					dy = -d + o
				2:
					dx = d - o
					dy = d
				_:
					dx = -d
					dy = d - o
			var x: int = posmod(at.x + dx, Defs.WORLD_W)
			var y: int = at.y + dy
			var clear := true
			for ry in range(-1, sz.y + 1):
				for rx in range(-1, sz.x + 1):
					if int(host.cit_blocked(posmod(x + rx, Defs.WORLD_W), y + ry)) != 0:
						clear = false
						break
				if not clear:
					break
			if not clear:
				continue
			if str(host.cit_placement_error(kind, x, y)) == "":
				return Vector2i(x, y)
			checks += 1
			if checks >= DC.PETITION_SPOT_CHECKS:
				return Vector2i(0, NO_SPOT)
	return Vector2i(0, NO_SPOT)

# --- Bounties (lane gov-laws) ------------------------------------------------------------------------------------

func _bounty_cmd(cmd: Dictionary, c) -> String:
	var op: String = str(cmd.get("op", ""))
	if op == "cancel":
		var id: int = int(cmd.get("id", 0))
		var i := _bounty_index(id)
		if i < 0:
			return "There is no open bounty %d" % id
		var b: Dictionary = bounties[i]
		bounties.remove_at(i)
		c.log_line("Bounty %d on %s cancelled: %d of %d delivered, %d meals paid" % [id,
			Defs.RES_NAMES[int(b.res)], int(b.done), int(b.units), int(b.paid)])
		return ""
	if op != "post":
		return "A bounty is posted or cancelled"
	var res: int = _int_of(cmd.get("res", -1))
	var units: int = _int_of(cmd.get("units", 0))
	var reward: int = _int_of(cmd.get("reward", 0))
	if not DC.BOUNTY_RES.has(res):
		return "Bounties are for food, logs or stone"
	if units < DC.BOUNTY_UNITS_MIN or units > DC.BOUNTY_UNITS_MAX or units % 10 != 0:
		return "A bounty asks %d to %d units, in tens" % [DC.BOUNTY_UNITS_MIN, DC.BOUNTY_UNITS_MAX]
	if reward < 1 or reward > DC.BOUNTY_REWARD_MAX:
		return "A bounty pays 1 to %d meals per 10 delivered" % DC.BOUNTY_REWARD_MAX
	if bounties.size() >= DC.BOUNTY_MAX:
		return "At most %d bounties are open at once" % DC.BOUNTY_MAX
	var nb := {"id": bounty_next_id, "res": res, "units": units, "reward": reward, "done": 0, "paid": 0}
	bounty_next_id += 1
	bounties.append(nb)
	c.log_line("Bounty %d posted: %d %s, %d meals per 10 delivered" % [int(nb.id), units, Defs.RES_NAMES[res], reward])
	return ""

## A whole number off the wire (JSON gives floats) or the UI; anything else = -1 (refused by the range checks).
static func _int_of(v) -> int:
	if v is int:
		return v
	if typeof(v) == TYPE_FLOAT:
		return int(v) if int(v) == v else -1   # whole numbers only; 2.5 is refused
	if v is String and str(v).is_valid_int():
		return int(v)
	return -1

func _bounty_index(id: int) -> int:
	for i in bounties.size():
		if int(bounties[i].id) == id:
			return i
	return -1

## The good bounty `id` asks for, -1 = closed or none.
func bounty_res(id: int) -> int:
	var i := _bounty_index(id)
	return int(bounties[i].res) if i >= 0 else -1

func bounty(id: int) -> Dictionary:
	var i := _bounty_index(id)
	return bounties[i] if i >= 0 else {}

## n units of r reached storage under bounty `id` from family hid (citizens.deposit: already in the public stock).
## The open bounty counts up to what it still asks; the family is paid reward per 10 counted, in meals from the public
## food (integer: the total paid is reward * done / 10 rounded down, tracked in "paid", so nothing leaks); short public
## food pays what is there. Filled = closed. A closed bounty or the wrong good: public goods, no pay.
func bounty_delivered(c, id: int, hid: int, r: int, n: int) -> void:
	var i := _bounty_index(id)
	if i < 0:
		return
	var b: Dictionary = bounties[i]
	if int(b.res) != r:
		return
	var count: int = mini(n, int(b.units) - int(b.done))
	if count <= 0:
		return
	var owed_before: bool = int(b.paid) < int(b.reward) * int(b.done) / 10
	b.done = int(b.done) + count
	var due: int = int(b.reward) * int(b.done) / 10 - int(b.paid)   # what is owed so far (earlier arrears included)
	var paid := 0
	if due > 0 and c.hh.is_alive(hid):
		for fr in Defs.FOOD_EAT_ORDER:
			if paid >= due:
				break
			paid += c.transfer(0, hid, fr, due - paid)
		b.paid = int(b.paid) + paid
		if paid < due and not owed_before:     # logged when it first falls short, not at every load after
			c.log_line("The public food could not pay bounty %d in full: %d of %d meals to family %d" % [id, paid, due,
				c.hh.crest[hid]])
	if int(b.done) >= int(b.units):
		bounties.remove_at(i)
		c.log_line("Bounty %d filled: %d %s delivered, %d meals paid" % [id, int(b.units), Defs.RES_NAMES[r],
			int(b.paid)])
		c.bounty_closed(id)

## Rows for the Government screen: open bounties ascending by id, with how many are working each (takers(id)).
func bounty_rows(c) -> Array:
	var out: Array = []
	for b in bounties:
		out.append({"id": int(b.id), "res": int(b.res), "units": int(b.units), "done": int(b.done),
			"reward": int(b.reward), "paid": int(b.paid), "takers": int(c.bounty_takers(int(b.id)))})
	return out

func to_save() -> Dictionary:
	var d := {"laws": laws.duplicate(), "crew_slots": crew_slots, "crew_pay": crew_pay, "pay_day": pay_day}
	if laws_extra():                          # lane gov-laws: optional keys (an old save loads with none)
		d["bounties"] = bounties.duplicate(true)
		d["bounty_next_id"] = bounty_next_id
	if crew_set:
		d["crew_set"] = true
	d["food_in"] = Array(food_in)
	if study_grant != 0:                      # v0.2.1 jobs: optional keys (0 = no key)
		d["study_grant"] = study_grant
	if post_bonus != 0:
		d["post_bonus"] = post_bonus
	return d

## Lane gov-laws: any bounty state off its default (hashed and saved only then).
func laws_extra() -> bool:
	return not bounties.is_empty() or bounty_next_id != 1

func from_save(d: Dictionary) -> void:
	var l: Dictionary = d.get("laws", {})
	laws = DC.LAW_DEFAULTS.duplicate()
	for k in DC.LAW_NAMES:
		if l.has(k):
			laws[k] = int(l[k]) if (k == "levy" or k == "shelter_grant") else str(l[k])
	crew_slots = int(d.get("crew_slots", 0))
	crew_pay = int(d.get("crew_pay", DC.CREW_PAY_DEFAULT))
	pay_day = int(d.get("pay_day", 0))
	crew_set = bool(d.get("crew_set", false))
	food_in = PackedInt32Array([0, 0, 0])
	var fi: Array = d.get("food_in", [])
	for i in mini(3, fi.size()):
		food_in[i] = int(fi[i])
	bounties = []
	for row in d.get("bounties", []):
		bounties.append({"id": int(row.get("id", 0)), "res": int(row.get("res", 0)), "units": int(row.get("units", 0)),
			"reward": int(row.get("reward", 0)), "done": int(row.get("done", 0)), "paid": int(row.get("paid", 0))})
	bounty_next_id = int(d.get("bounty_next_id", 1))
	study_grant = int(d.get("study_grant", 0))
	post_bonus = int(d.get("post_bonus", 0))
	_derive()

func canonical() -> Array:
	var out: Array = []
	for k in DC.LAW_NAMES:
		out.append(str(laws[k]))
	out.append(crew_slots)
	out.append(crew_pay)
	out.append(pay_day)
	out.append(Array(food_in))
	if study_grant != 0 or post_bonus != 0:   # v0.2.1 jobs: hashed only when set
		out.append_array(["jobs_laws", study_grant, post_bonus])
	return out

## Lane cit-idle r2: the meals a day the public food took in over the last two whole days.
func food_income() -> int:
	return (food_in[1] + food_in[2]) / 2

## Lane gov-laws: the bounty block for the hash ([] at the default: citizens.canonical then leaves it out).
func bounty_canonical() -> Array:
	if not laws_extra():
		return []
	var out: Array = [bounty_next_id]
	for b in bounties:
		out.append_array([int(b.id), int(b.res), int(b.units), int(b.reward), int(b.done), int(b.paid)])
	return out

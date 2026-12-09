extends RefCounted
## Self-running citizens: Owen's government before the charter (plan section 3, phase 0 part): the laws (rations,
## levy, shelter grant, work day, night work), the works crew (slots + pay in meals), land-use painting (forwarded to
## land.gd), approval and petitions. Commands arrive as "cit_*" dicts (CITIZENS_CONTRACT section 2) and are refused
## with a plain sentence when invalid. Bounties, grants for a kind, the public stall and procurement are phase 3.
## Integer only.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

var laws: Dictionary = DC.LAW_DEFAULTS.duplicate()
var crew_slots := 0
var crew_pay := DC.CREW_PAY_DEFAULT
var pay_day := 0              # last game day the crew was paid

func law(name: String) -> Variant:
	return laws.get(name, null)

func levy_bp() -> int:
	return int(laws["levy"])

func work_pct() -> int:
	var i: int = DC.WORK_DAYS.find(str(laws["work_day"]))
	return int(DC.WORK_DAY_PCT[maxi(0, i)])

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
		c.log_line("Works crew: %d places at %d meals a day" % [slots, pay])
		return ""
	if t == "cit_zone":
		var z: int = DC.ZONE_NAMES.find(str(cmd.get("zone", "")))
		if z < 0:
			return "Land use is open, homes, farms, workshops or reserve"
		c.land.paint(int(cmd.get("x0", 0)), int(cmd.get("y0", 0)), int(cmd.get("x1", 0)), int(cmd.get("y1", 0)), z)
		c.log_line("Land use: %s painted" % DC.ZONE_NAMES[z])
		return ""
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
		_:
			return "Unknown law %s" % name
	c.log_line("Law: %s = %s" % [name, str(laws[name])])
	return ""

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
	if hh.petition[hid] != "":
		target -= 5
	target = clampi(target, 0, 100)
	var a: int = hh.approval[hid]
	hh.approval[hid] = a + (target - a) / 4

## Petitions (plan 3): an unmet need only public works can fix. One open per household; met = approval + 10.
func update_petition(c, hid: int) -> void:
	var hh = c.hh
	var want := ""
	if hh.home[hid] == 0 and not c.has_campfire():
		want = "a campfire to sleep by until their home is built"
	elif c.host.cit_depots().size() == 0:
		want = "a depot for their goods"
	var cur: String = hh.petition[hid]
	if cur != "" and want == "":
		hh.petition[hid] = ""
		hh.approval[hid] = mini(100, hh.approval[hid] + 10)
		c.log_line("Family %d's petition was met (%s)" % [hh.crest[hid], cur])
	elif want != "" and cur == "":
		hh.petition[hid] = want
		c.note(hid, "petitions the government for %s" % want)
		c.log_line("Family %d asks for %s" % [hh.crest[hid], want])

## Crew pay at the first tick of each new day: pay meals from the public food to each crew member's household.
func pay_crew(c, day: int) -> void:
	if day == pay_day:
		return
	pay_day = day
	if crew_pay <= 0:
		return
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

func to_save() -> Dictionary:
	return {"laws": laws.duplicate(), "crew_slots": crew_slots, "crew_pay": crew_pay, "pay_day": pay_day}

func from_save(d: Dictionary) -> void:
	var l: Dictionary = d.get("laws", {})
	laws = DC.LAW_DEFAULTS.duplicate()
	for k in DC.LAW_NAMES:
		if l.has(k):
			laws[k] = int(l[k]) if (k == "levy" or k == "shelter_grant") else str(l[k])
	crew_slots = int(d.get("crew_slots", 0))
	crew_pay = int(d.get("crew_pay", DC.CREW_PAY_DEFAULT))
	pay_day = int(d.get("pay_day", 0))

func canonical() -> Array:
	var out: Array = []
	for k in DC.LAW_NAMES:
		out.append(str(laws[k]))
	out.append(crew_slots)
	out.append(crew_pay)
	out.append(pay_day)
	return out

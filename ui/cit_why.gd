extends RefCounted
## lane cit-ui2: the People card's "Why" lines in plain words (research/self-running-citizens.md risk 5: if Owen
## cannot see why a family did something, it will feel random). The sim's decision log (sim/citizens, read-only here)
## writes raw scores: "adult #3: build their forager, worth 1403136 a day (next best: gather logs by hand, 41840).
## Food 40% covered without them." That becomes: what they did, the need that drove it ("short of food", "no roof of
## its own", "the market is short of logs") and how it compared with the next best option ("far ahead of gathering
## logs by hand"). The exact scores stay in the hover only.
## Lane play-fix: said the way a person would ("without them the family has 56% of its food", "Worth much more than
## gathering food"), one sentence for the need and one for the comparison.
##
## The need comes from the line itself (its "Food N% covered" figure and the good the job makes) and, for building,
## from the family's own "plans a <kind>: <why>" line earlier in the log (else its live plan, else the kind's class).
## Pure and static: no sim access, so the screen calls it only when the reasons change.
##
## API: lines(reasons: Array, card: Dictionary, n) -> Array of [text, hover], NEWEST FIRST (reasons is oldest first, as
## UiApi.family().reasons gives it): a ["Day N", ""] row before each day's lines, then one row per reason (the time
## of day in its hover: a row wraps onto a second line at 1280x720 when it must). Unknown formats pass
## through with a capital letter.

const DC = preload("res://sim/citizens/defs_cit.gd")
const Defs = preload("res://sim/defs.gd")

static var _re := {}

static func _rx(key: String, pat: String) -> RegEx:
	if not _re.has(key):
		var r := RegEx.new()
		r.compile(pat)
		_re[key] = r
	return _re[key]

## Every reason as [text, hover], newest first; `n` caps how many (newest kept), <= 0 = all.
static func lines(reasons: Array, card: Dictionary, n: int = 0) -> Array:
	var out: Array = []
	var last := reasons.size() - 1
	var stop := -1 if n <= 0 else maxi(-1, last - n)
	var prev_day := ""
	for i in range(last, stop, -1):
		var pair := line(reasons, i, card)
		var day := String(pair[2])
		if day != "" and day != prev_day:
			out.append(["Day " + day, ""])               # a day row before that day's lines (newest first)
		prev_day = day
		var t := String(pair[0])
		out.append([t, String(pair[1])])                  # the clock time is in the hover (keeps the row on one line)
	return out

## The newest reason in plain words, no stamp and no scores ("" when none): the in-world citizen tooltip's "Why" line
## (game/citizen_view.gd, lane cit-view2), the same wording as the People card's top row.
static func latest(reasons: Array, card: Dictionary) -> String:
	return String(line(reasons, reasons.size() - 1, card)[0]) if not reasons.is_empty() else ""

## Reason `i` of `reasons`: [text without stamp, hover (full stamp + text + scores), day, clock].
static func line(reasons: Array, i: int, card: Dictionary) -> Array:
	var raw := String(reasons[i])
	var day := ""
	var clock := ""
	var body := raw
	var m := _rx("stamp", "^Day (\\d+) (\\d+:\\d+) (.*)$").search(raw)
	if m != null:
		day = m.get_string(1)
		clock = m.get_string(2)
		body = m.get_string(3)
	var scores := ""
	var text := ""
	var w := _rx("work", "^(adult|elder) #(\\d+): (.+?), worth (-?\\d+) a day \\(next best: (.+), (-?\\d+)\\)\\. Food (\\d+)% covered without them\\.$").search(body)
	if w != null:
		var who := "%s #%s" % [w.get_string(1).capitalize(), w.get_string(2)]
		var act := w.get_string(3)
		var bv := int(w.get_string(4))
		var alt := w.get_string(5)
		var sv := int(w.get_string(6))
		var food := int(w.get_string(7))
		text = "%s %s: %s. %s." % [who, _does(act), _need(act, food, reasons, i, card), _compare(bv, sv, alt)]
		scores = "\nScores (value a day to the family): %d, next best %d. Food %d%% covered without them." % [bv, sv, food]
	else:
		text = _other(body)
	var stamp := ("Day %s %s " % [day, clock]) if day != "" else ""
	return [text, stamp + text + scores, day, clock]

# --- the pieces -----------------------------------------------------------------------------------------------------

## "work their forager" -> "works their forager" (kind ids -> lower-case display names).
static func _does(act: String) -> String:
	if act == "join the works crew":
		return "works for the town now"   # panel-1222: plain words for the works crew
	var a := _named(act)
	for v in ["work", "gather", "build", "join", "keep"]:   # lane v021-J4: "keep their hired job at the sawmill"
		if a.begins_with(v + " "):
			return v + "s" + a.substr(v.length())
	return a

## "gather food by hand" -> "gathering food" (the option it lost to; "by hand" is implied); "rest" -> "resting".
static func _doing(act: String) -> String:
	if act == "join the works crew":
		return "working for the town"
	var a := _named(act).trim_suffix(" by hand")
	if a == "rest":
		return "resting"
	for v in [["work", "working"], ["gather", "gathering"], ["build", "building"], ["join", "joining"],
			["keep", "keeping"]]:
		if a.begins_with(String(v[0]) + " "):
			return String(v[1]) + a.substr(String(v[0]).length())
	return a

## Plain comparison with the next best option (the friction rule is 15 %, so "about the same" happens on a forced move).
static func _compare(bv: int, sv: int, alt: String) -> String:
	if alt == "rest" or sv <= 0:
		return "No other work paid" if bv > 0 else "No work pays right now"
	var d := _doing(alt)
	if bv >= sv * 3:
		return "Worth far more than " + d
	if bv * 2 >= sv * 3:
		return "Worth much more than " + d
	if bv * 10 >= sv * 11:
		return "Worth more than " + d
	return "Worth about the same as " + d

## The need behind a work choice.
static func _need(act: String, food: int, reasons: Array, i: int, card: Dictionary) -> String:
	var a := _rx("act", "^(work their|build their|gather) (.+?)( by hand)?$").search(act)
	if act == "join the works crew":
		return "the town pays them" + (", and " + _food_need(food, "that") if food < 100 else "")   # paid in public meals
	if a == null:
		return _food_need(food)
	var verb := a.get_string(1)
	var obj := a.get_string(2)
	if verb == "build their":
		var plan := _plan_why(obj, reasons, i, card).get_slice(" (", 0)   # the detail stays on the Plans line
		return plan if plan != "" else _kind_need(obj)
	var r := -1
	if verb == "gather":
		r = Defs.RES_NAMES.find(obj)
	elif DC.UNITS_DAY.has(obj):
		r = int(DC.UNITS_DAY[obj][0])
	return _good_need(r, food, reasons, i)

## The log's figure is the family's food WITHOUT this person's work (choices.gd), and the words say so.
static func _food_need(food: int, without := "them") -> String:
	if food < 50:
		return "without %s the family goes short of food" % without
	if food < 100:
		return "without %s the family has %d%% of its food" % [without, food]
	return "the family has enough food"

## Why a good `r` (Defs.Res) is wanted, as of reason i.
static func _good_need(r: int, food: int, reasons: Array, i: int) -> String:
	if r < 0:
		return _food_need(food)
	var tier: int = int(DC.GOOD_TIER[r]) if r < DC.GOOD_TIER.size() else -1
	if tier == DC.Tier.FOOD:
		return _food_need(food) if food < 100 else "food to sell"
	var open := _open_plan(reasons, i)
	if open != "" and tier == DC.Tier.SHELTER:
		return "%s for their %s" % [Defs.RES_NAMES[r], _kind_name(open)]
	if tier == DC.Tier.TOOLS:
		return "the family wants tools"
	if tier == DC.Tier.COMFORT:
		return "the family wants comforts"
	return "%s to sell" % Defs.RES_NAMES[r]

## The kind of the family's project still open at reason i ("" if none): its newest "plans a K" with no later
## "finished its K" / "drops its K plan" up to i.
static func _open_plan(reasons: Array, i: int) -> String:
	for j in range(i, -1, -1):
		var s := String(reasons[j])
		var m := _rx("plan_any", " (plans a|finished its|drops its) ([a-z_]+)").search(s)
		if m != null:
			return m.get_string(2) if m.get_string(1) == "plans a" else ""
	return ""

## The plan's own reason for `kind` in plain words: the newest "plans a <kind>: why" at or before i, else the live
## card's plan if it is the same kind; "" if neither.
static func _plan_why(kind: String, reasons: Array, i: int, card: Dictionary) -> String:
	for j in range(i, -1, -1):
		var m := _rx("plans", " plans a ([a-z_]+): (.*)$").search(String(reasons[j]))
		if m != null and m.get_string(1) == kind:
			return plain_reason(m.get_string(2))
	var plan: Dictionary = card.get("plan", {})
	if String(plan.get("kind", "")) == kind and String(plan.get("reason", "")) != "":
		return plain_reason(String(plan.reason))
	return ""

## A plan reason from the sim (choices.gd) in plain words. Once sited the family's plan reason is "<need>; <site>"
## (citizens.gd), and the planner's site reasons start with the kind ("farm: on soil 4 tiles from home", "home: ...",
## planner.gd) that the line around them already names ("plans a farm: farm: on soil"): polish-b drops that lead word
## from every part, so each reads once ("Plans a farm: on soil 4 tiles from home").
static func plain_reason(why: String) -> String:
	if not why.contains("; "):
		return _plain_part(why)
	var parts := PackedStringArray()
	for p: String in why.split("; "):
		parts.append(_plain_part(p))
	return "; ".join(parts)

## The planner's "<kind>: " lead (a building kind id, or "home"), "" if `why` has none.
static func site_lead(why: String) -> String:
	var m := _rx("lead", "^([a-z_]+): ").search(why)
	if m == null:
		return ""
	var k := m.get_string(1)
	return m.get_string(0) if k == "home" or Defs.has_kind(k) else ""

static func _plain_part(part: String) -> String:
	var why := part.substr(site_lead(part).length())
	var m := _rx("nohome", "^no home of its own").search(why)
	if m != null:
		return "no roof of its own"
	m = _rx("beds", "^(\\d+) people, (\\d+) beds$").search(why)
	if m != null:
		# lane fs-fix-ui (item 7): a full home (beds = people) builds bigger for a child (choices.gd want = members
		# + 1); "not enough beds (4 for 4 people)" read as a contradiction.
		if int(m.get_string(2)) >= int(m.get_string(1)):
			return "room for a child (%s beds, all taken)" % m.get_string(2)
		return "not enough beds (%s for %s people)" % [m.get_string(2), m.get_string(1)]
	m = _rx("grows", "^grows (\\d+) of the (\\d+) meals a day it eats$").search(why)
	if m != null:
		return "short of food (grows %s of %s meals a day)" % [m.get_string(1), m.get_string(2)]
	m = _rx("short", "^(.+) short (\\d+) market days running$").search(why)
	if m != null:
		return "the market is short of %s" % m.get_string(1)
	return why

## Fallback need for building `kind` with no plan line: its class (homes, food, raw goods, workshops).
static func _kind_need(kind: String) -> String:
	if DC.FOOD_KINDS.has(kind):
		return "short of food"
	if Defs.has_kind(kind) and int(Defs.bdef(kind).get("beds", 0)) > 0:
		return "needs a home"
	if DC.UNITS_DAY.has(kind):
		var r := int(DC.UNITS_DAY[kind][0])
		if r >= 0 and r < Defs.RES_NAMES.size():
			return "the market is short of %s" % Defs.RES_NAMES[r]
	return "wants a " + _kind_name(kind)

## The non-work lines: kind ids to names, a capital first letter.
static func _other(body: String) -> String:
	var m := _rx("rests", "^(adult|elder) #(\\d+) rests: .*$").search(body)
	if m != null:
		return "%s #%s is resting: has everything it needs" % [m.get_string(1).capitalize(), m.get_string(2)]   # v024-simp item 14
	m = _rx("waits", "^home waits: food only (\\d+)% covered").search(body)
	if m != null:
		return "Their home waits: food comes first, and the family has only %s%% of it" % m.get_string(1)
	m = _rx("plansl", "^plans a ([a-z_]+): (.*)$").search(body)
	if m != null:
		return "Plans a %s: %s" % [_kind_name(m.get_string(1)), plain_reason(m.get_string(2))]
	m = _rx("sites", "^sites its ([a-z_]+): (.*)$").search(body)     # polish-b: "sites its farm: farm: on soil"
	if m != null:
		return "Sites its %s: %s" % [_kind_name(m.get_string(1)), plain_reason(m.get_string(2))]
	var j := _jobs_line(body)
	if j != "":
		return j
	return _cap(_named(body))

## Lane v021-J4: the jobs / school / house-market lines in plain words ("" = not one of them).
static func _jobs_line(body: String) -> String:
	var m := _rx("lostjob", "^#(\\d+) lost their job at the ([a-z_]+): (.*)$").search(body)
	if m != null:
		return "Member #%s lost their job at the %s: %s" % [m.get_string(1), _kind_name(m.get_string(2)), _the_kinds(m.get_string(3))]
	m = _rx("notice", "^#(\\d+) was given notice at the ([a-z_]+): (.*)$").search(body)
	if m != null:
		return "Member #%s was given notice at the %s: %s" % [m.get_string(1), _kind_name(m.get_string(2)), _the_kinds(m.get_string(3))]
	m = _rx("cert", "^member (\\d+) earned the School certificate").search(body)
	if m != null:
		return "Member #%s earned the School certificate" % m.get_string(1)
	m = _rx("degree", "^member (\\d+) earned a ([A-Za-z]+) degree").search(body)
	if m != null:
		return "Member #%s earned a %s degree" % [m.get_string(1), m.get_string(2)]
	m = _rx("study", "^member (\\d+) is studying at the ([a-z_]+): (.+) earn (\\d+) meals, they earn (\\d+)$").search(body)
	if m != null:
		return "Member #%s went to the %s: %s earn %s meals a day, they earned %s" % [m.get_string(1),
			_kind_name(m.get_string(2)), m.get_string(3), m.get_string(4), m.get_string(5)]
	m = _rx("keeps", "^keeps its old ([a-z_]+) to (let|sell)$").search(body)
	if m != null:
		return "Keeps its old %s to %s" % [_kind_name(m.get_string(1)), m.get_string(2)]
	return ""

## "the lumber_mill is losing money" -> "the lumber mill is losing money" (every "the <kind id>").
static func _the_kinds(s: String) -> String:
	var out := s
	for m in _rx("thekind", "\\bthe ([a-z_]+)").search_all(s):
		if Defs.has_kind(m.get_string(1)):
			out = out.replace("the " + m.get_string(1), "the " + _kind_name(m.get_string(1)))
	return out

## Kind ids in a sentence -> lower-case display names ("stone_house" -> "stone house").
static func _named(s: String) -> String:
	var m := _rx("kind", "\\b(their|its|a) ([a-z_]+)").search(s)
	if m != null and Defs.has_kind(m.get_string(2)):
		return s.substr(0, m.get_start(2)) + _kind_name(m.get_string(2)) + s.substr(m.get_end(2))
	return _the_kinds(s) if s.contains("_") else s   # lane v021-J4: "hired job at the lumber_mill"

static func _kind_name(kind: String) -> String:
	return String(Defs.bdef(kind).get("name", kind)).to_lower() if Defs.has_kind(kind) else kind.replace("_", " ")

static func _cap(s: String) -> String:
	return s.substr(0, 1).to_upper() + s.substr(1) if s != "" else s

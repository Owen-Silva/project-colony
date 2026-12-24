extends RefCounted
## Goal cards (lane goal-cards): one player's chosen goal and the card list. Pure sim data and rules, like
## sim/tech.gd: no nodes, no RNG, no wall clock. One instance per player (Player.goals).
##
## With no active goal the player is offered up to OFFER_N cards (offer(): computed from the colony and this state,
## never stored). A "goal" command (PLAYER scope, sim/commands.gd) picks one ("pick"), abandons it ("drop"), hides
## the offer ("dismiss") or shows it again ("show"). The sim checks the active goal every CHECK_TICKS ticks
## (Sim._goal_check): a step once met stays met (the `steps` bit mask), and when every step is met the goal joins
## `done`, the active goal clears and the next offer appears. Ignoring goals is always fine: "no goal" is valid.
##
## Rewards: none yet. Sim._goal_check is the one place a finished goal is handled; a reward would go there, keyed by
## the card id (and a "reward" field on the card for its text).
##
## Save: the optional "goals" key (to_save / load_save), written only when has_state(); hashed the same way, so the
## hashes of games that never touch goals are unchanged. Old saves load as "no goal".

const Defs = preload("res://sim/defs.gd")
const Tech = preload("res://sim/tech.gd")
const Charter = preload("res://sim/charter.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Levels = preload("res://sim/levels.gd")
const Res = Defs.Res

const OFFER_N := 3
const CHECK_TICKS := 30          # the completion check cadence (1 s at 30 Hz), on the sim's tick % 30 pass

## Step kinds: ["b", kind, n] = n finished buildings of kind; ["t", id] = tech researched ("" = any tech);
## ["p", res, n] = n of res produced (lifetime, colony.produced); ["beds", n] = n beds in finished homes;
## ["charter"] = the town charter is signed; ["firm", n] = n companies in the chartered town;
## ["lv", kind, level] = a finished building of kind at that level or higher.
## Every building kind is in Defs (bdef), every tech in sim/tech.gd (tests/test_goals.gd checks both).
## "tier": 1 = the landing, 2 = once anyone has a bed, 3 = once the first tech is done (as the helper's stages),
## 4 = once the town charter is signed.
const CARDS := [
	{"id": "roof", "tier": 1, "name": "A roof overhead", "desc": "Shelter, warmth and a place to keep things.",
		"steps": [["b", "shelter", 1], ["b", "campfire", 1], ["b", "storage", 1]]},
	{"id": "food", "tier": 1, "name": "Full bellies", "desc": "Food from bushes and fields. Wheat needs a mill.",
		"steps": [["b", "forager", 1], ["b", "farm", 1], ["p", Res.WHEAT, 20]]},
	{"id": "lumber", "tier": 1, "name": "Lumber yard", "desc": "Logs in, planks out.",
		"steps": [["b", "woodcutter", 1], ["b", "sawmill", 1], ["p", Res.PLANKS, 20]]},
	{"id": "homes", "tier": 2, "name": "Proper homes", "desc": "Wooden houses with room to grow.",
		"steps": [["b", "house", 2], ["beds", 16]]},
	{"id": "bread", "tier": 2, "name": "Daily bread", "desc": "Wheat to flour to bread.",
		"steps": [["b", "mill", 1], ["b", "bakery", 1], ["p", Res.BREAD, 10]]},
	{"id": "cloth", "tier": 2, "name": "Warm cloth", "desc": "Sheep, wool and a weaver.",
		"steps": [["b", "ranch", 1], ["b", "weaver", 1], ["p", Res.CLOTH, 10]]},
	{"id": "stonework", "tier": 2, "name": "Stonework", "desc": "Cut stone and a bigger store.",
		"steps": [["b", "quarry", 1], ["b", "mason", 1], ["b", "warehouse", 1]]},
	{"id": "lab", "tier": 2, "name": "Open the lab", "desc": "Build a research hut and learn something new.",
		"steps": [["b", "research_hut", 1], ["t", ""]]},
	{"id": "iron", "tier": 3, "name": "Iron age", "desc": "Dig ore and smelt iron.",
		"steps": [["t", "smelting"], ["b", "mine", 1], ["b", "smelter", 1], ["p", Res.IRON, 10]]},
	{"id": "power", "tier": 3, "name": "Power up", "desc": "Research Power and Machining, then make parts.",
		"steps": [["b", "coal_generator", 1], ["b", "power_pole", 1], ["b", "machine_shop", 1], ["p", Res.PARTS, 5]]},
	{"id": "safe", "tier": 3, "name": "Safe town", "desc": "Wells for fires and wind for power.",
		"steps": [["t", "fire_safety"], ["b", "well", 1], ["t", "wind_power"], ["b", "wind_turbine", 1]]},
	{"id": "town", "tier": 3, "name": "Found a town", "desc": "Civics, a town hall and stone houses.",
		"steps": [["t", "civics"], ["b", "town_hall", 1], ["b", "stone_house", 2]]},
	{"id": "charter", "tier": 3, "name": "Town charter", "desc": "Sign it for money, taxes and companies.",
		"steps": [["charter"]]},
	{"id": "company", "tier": 3, "name": "First company", "desc": "Sell a town workplace, or wait until someone opens one.",
		"steps": [["firm", 1]]},
	{"id": "faster", "tier": 4, "name": "Faster research", "desc": "More huts and a Laboratory learn quicker.",
		"steps": [["t", "brickmaking"], ["b", "research_hut", 3], ["lv", "research_hut", 3]]},
]

const LUMBER := "lumber"
## The building that makes a good the town can not gather by hand (first-hour). All of them are "b" kinds on the cards,
## so offer()'s one count over the buildings covers them.
const MAKERS := {Res.PLANKS: "sawmill", Res.WHEAT: "farm", Res.FLOUR: "mill", Res.BREAD: "bakery", Res.WOOL: "ranch",
	Res.CLOTH: "weaver", Res.CUT_STONE: "mason", Res.COAL: "mine", Res.IRON_ORE: "mine", Res.IRON: "smelter",
	Res.PARTS: "machine_shop"}
## What a card's "make n of it" step starts from, where another card leads there.
const MADE_FROM := {Res.BREAD: Res.WHEAT, Res.PARTS: Res.IRON}

var active := ""          # the chosen card id ("" = no goal)
var steps := 0            # bit i = the active card's step i met (sticky)
var done: Array = []      # finished card ids, in order
var dismissed := false    # the player hid the offer (the "goal" command, op "show", brings it back)
var _cnt := {}            # scratch for count_kinds (kind -> finished count), reused so the cadence check allocates nothing
var _kinds := {}          # every card's "b" kind -> 0 (_all_kinds), filled on the first offer()

# ---- card data ----

static func card(id: String) -> Dictionary:
	for cd in CARDS:
		if cd.id == id:
			return cd
	return {}

static func name_of(id: String) -> String:
	var cd := card(id)
	return String(cd.name) if not cd.is_empty() else id

## The colony's tier: 4 once the charter is signed, 3 once a tech is done, 2 once it has a bed (1-3 as
## ui/helper/world_snapshot.gd's stages).
static func tier(c) -> int:
	var econ = c.get("econ")
	if econ != null and econ.chartered():
		return 4
	if not c.tech.done.is_empty():
		return 3
	if c.housing_capacity() > 0:
		return 2
	return 1

## One step's checklist text ("Build 2 houses", "Research Smelting", "Make 10 bread", "16 beds").
static func step_text(st: Array, c = null) -> String:
	match String(st[0]):
		"b":
			var nm := String(Defs.bdef(String(st[1])).get("name", st[1]))
			var n := int(st[2])
			return "Build %s" % (nm.to_lower() if n == 1 else "%d %s" % [n, _plural(nm.to_lower())])
		"t":
			if String(st[1]) == "":
				return "Research any tech"
			return "Research %s" % tech_name(String(st[1]))
		"p":
			return "Make %d %s" % [int(st[2]), Defs.RES_NAMES[int(st[1])].to_lower()]
		"beds":
			return "Have %d beds" % int(st[1])
		"charter":
			return "Sign the charter at the Town Hall"
		"firm":
			return "Have a company in town" if int(st[1]) == 1 else "Have %d companies in town" % int(st[1])
		"lv":
			return "Upgrade a %s to %s" % [String(Defs.bdef(String(st[1])).get("name", st[1])).to_lower(), Levels.a_name(String(st[1]), int(st[2]))]
	return "?"

## The same step in a few words, for the folded Goals button (first-hour): "sawmill", "research Smelting", "16 beds".
static func step_short(st: Array) -> String:
	match String(st[0]):
		"b":
			return step_text(st).trim_prefix("Build ")
		"t":
			return "research" if String(st[1]) == "" else "research " + tech_name(String(st[1]))
		"p":
			return step_text(st).trim_prefix("Make ")
		"beds":
			return step_text(st).trim_prefix("Have ")
		"charter":
			return "sign the charter"
		"firm":
			return "first company"
		"lv":
			return "upgrade to " + Levels.a_name(String(st[1]), int(st[2]))
	return "?"

## A tech's display name from the tree (the id if it is unknown).
static func tech_name(id: String) -> String:
	return Tech.title_of(id)

static func _plural(s: String) -> String:
	return s + ("es" if s.ends_with("sh") or s.ends_with("ch") else "s")

## Finished buildings per kind, in ONE pass over c.buildings, for the "b" steps of `sts` whose bit is not in `skip`
## (lane goal-cards-2: was one pass per step). `cnt` is cleared and filled (kind -> count); empty = no such step.
## Pass it to step_met / step_progress so they read it instead of walking the buildings again.
static func count_kinds(c, sts: Array, cnt: Dictionary, skip := 0) -> Dictionary:
	cnt.clear()
	for i in sts.size():
		var st: Array = sts[i]
		if not (skip & (1 << i)) and String(st[0]) == "b":
			cnt[String(st[1])] = 0
	if cnt.is_empty():
		return cnt
	for b in c.buildings:
		if b.done and cnt.has(b.kind):
			cnt[b.kind] += 1
	return cnt

## Every "b" kind on any card, kind -> 0 (offer()'s count set; the same for every call).
static func _all_kinds() -> Dictionary:
	var d := {}
	for cd in CARDS:
		for st in cd.steps:
			if String(st[0]) == "b":
				d[String(st[1])] = 0
	return d

## Step `st` met by colony c now. `cnt` = count_kinds' result (a "b" step whose kind is in it reads the count).
static func step_met(c, st: Array, cnt = null) -> bool:
	match String(st[0]):
		"b":
			var kind := String(st[1])
			var need := int(st[2])
			if cnt != null and cnt.has(kind):
				return int(cnt[kind]) >= need
			var n := 0
			for b in c.buildings:
				if b.done and b.kind == kind:
					n += 1
					if n >= need:
						return true
			return false
		"t":
			if String(st[1]) == "":
				return not c.tech.done.is_empty()
			return c.tech.unlocked(String(st[1]))
		"p":
			return int(c.produced[int(st[1])]) >= int(st[2])
		"beds":
			return c.housing_capacity() >= int(st[1])
		"charter":
			return _chartered(c)
		"firm":
			return _chartered(c) and _firms(c.econ.firms, int(st[1]))
		"lv":
			for b in c.buildings:
				if b.done and b.kind == String(st[1]) and Levels.lv(b) >= int(st[2]):
					return true
	return false

static func _chartered(c) -> bool:
	return c.get("econ") != null and Charter.chartered(c)

## At least `need` companies stand (stops at the last one it needs).
static func _firms(f, need: int) -> bool:
	for fid: int in f.n:
		if f.status[fid] != DE.FS_FREE:
			need -= 1
			if need <= 0:
				return true
	return false

## Progress of a step for the checklist: [have, need] (need 1 for a yes/no step).
static func step_progress(c, st: Array, cnt = null) -> Array:
	match String(st[0]):
		"b":
			if cnt != null and cnt.has(String(st[1])):
				return [mini(int(cnt[String(st[1])]), int(st[2])), int(st[2])]
			var n := 0
			for b in c.buildings:
				if b.done and b.kind == String(st[1]):
					n += 1
			return [mini(n, int(st[2])), int(st[2])]
		"p":
			return [mini(int(c.produced[int(st[1])]), int(st[2])), int(st[2])]
		"beds":
			return [mini(c.housing_capacity(), int(st[1])), int(st[1])]
	return [1 if step_met(c, st, cnt) else 0, 1]

## Every step of card `cd` met now (a card already complete is never offered). `cnt` as step_met.
static func all_met(c, cd: Dictionary, cnt = null) -> bool:
	for st in cd.steps:
		if not step_met(c, st, cnt):
			return false
	return true

## The town can get `need` of good r (first-hour): anyone gathers logs, stone and food by hand; every other good needs
## its maker standing, or made once before, or that much in store (bought or found). `cnt` as fits. A sandbox has all.
static func can_get(c, r: int, need: int, cnt: Dictionary) -> bool:
	if need <= 0 or not MAKERS.has(r) or int(cnt.get(MAKERS[r], 0)) > 0:
		return true
	return int(c.produced[r]) > 0 or int(c.stock[r]) >= need or c.get("sandbox") == true

## Card `cd` makes sense to offer now (words-1222; the offer only: can_pick, so the command, is unchanged): no
## "Proper homes" once its houses stand, and (first-hour) nothing that needs a good this town can not get yet, unless
## the card builds that good's maker itself. The card that leads to the good is offered instead: planks "lumber",
## cut stone "stonework", cloth "cloth", iron "iron", wheat "food".
## `cnt` = finished buildings per kind (offer()'s count).
static func fits(c, cd: Dictionary, cnt: Dictionary) -> bool:
	if String(cd.id) == "homes" and int(cnt.get("house", 0)) + int(cnt.get("stone_house", 0)) >= int(cd.steps[0][2]):
		return false
	var own: Array = []        # makers this card has the player build
	for st in cd.steps:
		if String(st[0]) == "b":
			own.append(String(st[1]))
	for st in cd.steps:
		match String(st[0]):
			"b":
				var left := int(st[2]) - int(cnt.get(String(st[1]), 0))
				if left <= 0:
					continue
				var cost: Array = Defs.bdef(String(st[1])).get("cost", [])
				for r: int in cost.size():
					if int(cost[r]) > 0 and not own.has(MAKERS.get(r, "")) and not can_get(c, r, int(cost[r]) * left, cnt):
						return false
			"charter":
				if int(cnt.get(Charter.KIND, 0)) == 0:
					return false         # signed at a finished Town Hall
			"firm":
				if not _chartered(c):
					return false
			"t":
				if not step_met(c, st, cnt) and not can_get(c, Res.PLANKS, 1, cnt):
					return false         # the research hut works planks up into research
			"p":
				var from := int(MADE_FROM.get(int(st[1]), -1))
				if from >= 0 and not step_met(c, st, cnt) and not own.has(MAKERS.get(from, "")) and not can_get(c, from, 1, cnt):
					return false
	return true

## No planks and nobody to saw them: the sawmill card leads the offer (first-hour), from the first bed on. (At the
## landing all three cards are on offer anyway, and players there keep their different first picks.)
static func lumber_first(c, cnt: Dictionary) -> bool:
	return int(c.stock[Res.PLANKS]) == 0 and int(cnt.get("sawmill", 0)) == 0 and c.get("sandbox") != true

# ---- this player's state ----

## A card this player may pick now: known, not done, not active, its tier reached.
func can_pick(c, id: String) -> String:
	var cd := card(id)
	if cd.is_empty():
		return "unknown goal"
	if done.has(id):
		return "already done"
	if id == active:
		return "already chosen"
	if int(cd.tier) > tier(c):
		return "not yet"
	return ""

## Up to OFFER_N card ids for colony c and player pid (deterministic, from state only): the current tier's cards
## first, rotated by the player's done count and pid so colonies get different first picks, then the lower
## tiers' leftovers in list order. Skips cards done, active, already complete, or that do not fit
## the town yet (fits). One card may lead the offer (_lead). [] with an active goal.
func offer(c, pid := 0) -> Array:
	var out: Array = []
	if active != "":
		return out
	var top := tier(c)     # once: tier() walks the buildings (housing_capacity)
	var t := top
	# One pass over the buildings counts every card's "b" kinds (lane goal-cards-2: was one pass per step per card).
	if _kinds.is_empty():
		_kinds = _all_kinds()
	_cnt.clear()
	_cnt.merge(_kinds)
	for b in c.buildings:
		if b.done and _cnt.has(b.kind):
			_cnt[b.kind] += 1
	while t >= 1 and out.size() < OFFER_N:
		var row: Array = []
		for cd in CARDS:
			if int(cd.tier) == t and not done.has(cd.id) and not all_met(c, cd, _cnt) and fits(c, cd, _cnt):
				row.append(cd.id)
		if not row.is_empty():
			var r := (done.size() + pid) % row.size() if t == top else 0
			for i in row.size():
				if out.size() >= OFFER_N:
					break
				out.append(row[(r + i) % row.size()])
		t -= 1
	var first := _lead(c, top)
	if first != "":
		out.erase(first)
		out.push_front(first)
		if out.size() > OFFER_N:
			out.pop_back()
	return out

## The card that comes first whatever the rotation says ("" = none): the sawmill in a town without planks, then the
## charter once the Town Hall stands, then the first company. Reads offer()'s building counts.
func _lead(c, top: int) -> String:
	if top >= 2 and not done.has(LUMBER) and lumber_first(c, _cnt):
		return LUMBER
	if top >= 3:
		for id: String in ["charter", "company"]:
			var cd := card(id)
			if not done.has(id) and fits(c, cd, _cnt) and not all_met(c, cd, _cnt):
				return id
	return ""

## The first unmet step of card `id` ([] = none). Right after offer() only: it reads that call's building counts.
func first_open(c, id: String) -> Array:
	for st: Array in card(id).get("steps", []):
		if not step_met(c, st, _cnt):
			return st
	return []

## The "goal" command, as the acting player: "" or the reason it did nothing.
func run(c, cmd: Dictionary) -> String:
	match String(cmd.get("op", "")):
		"pick":
			var id := String(cmd.get("goal", ""))
			var e := can_pick(c, id)
			if e != "":
				return e
			active = id
			steps = 0
			dismissed = false
			return ""
		"drop":
			active = ""
			steps = 0
			return ""
		"dismiss":
			dismissed = true
			return ""
		"show":
			dismissed = false
			return ""
	return "unknown op"

## The cadence check (Sim._goal_check, every CHECK_TICKS ticks, only with an active goal): marks newly met steps
## (sticky) and returns true when the goal just finished (then it is in `done` and `active` is "").
## One pass over the buildings for the unmet "b" steps (count_kinds into the reused _cnt), then the steps.
func check(c) -> bool:
	var cd := card(active)
	if cd.is_empty():
		active = ""
		steps = 0
		return false
	var sts: Array = cd.steps
	count_kinds(c, sts, _cnt, steps)
	var all := true
	for i in sts.size():
		var bit := 1 << i
		if steps & bit:
			continue
		if step_met(c, sts[i], _cnt):
			steps |= bit
		else:
			all = false
	if not all:
		return false
	done.append(active)
	active = ""
	steps = 0
	return true

## Index of the first step not met yet (-1 = none): the checklist's highlighted step. `cnt` as step_met.
func next_step(c, cnt = null) -> int:
	var cd := card(active)
	if cd.is_empty():
		return -1
	var sts: Array = cd.steps
	for i in sts.size():
		if not (steps & (1 << i)) and not step_met(c, sts[i], cnt):
			return i
	return -1

## Step i of the active goal is met (sticky bit, or met now). `cnt` as step_met.
func is_met(c, i: int, cnt = null) -> bool:
	var cd := card(active)
	if cd.is_empty() or i >= cd.steps.size():
		return false
	return bool(steps & (1 << i)) or step_met(c, cd.steps[i], cnt)

## The active goal's checklist in one pass over the buildings: per step [met, have, need] (the UI's refresh).
## [] with no active goal.
func checklist(c) -> Array:
	var out: Array = []
	var cd := card(active)
	if cd.is_empty():
		return out
	var sts: Array = cd.steps
	count_kinds(c, sts, _cnt)
	for i in sts.size():
		var pr: Array = step_progress(c, sts[i], _cnt)
		out.append([bool(steps & (1 << i)) or step_met(c, sts[i], _cnt), int(pr[0]), int(pr[1])])
	return out

func has_state() -> bool:
	return active != "" or not done.is_empty() or dismissed

func canonical() -> Array:
	return [active, steps, done.duplicate(), dismissed]

func to_save() -> Dictionary:
	return {"active": active, "steps": steps, "done": done.duplicate(), "dismissed": dismissed}

## Load a saved "goals" value into this (fresh) state; null / missing / bad = no goal (older saves).
func load_save(v) -> void:
	active = ""
	steps = 0
	done = []
	dismissed = false
	if typeof(v) != TYPE_DICTIONARY:
		return
	var a := String(v.get("active", ""))
	active = a if not card(a).is_empty() else ""
	steps = int(v.get("steps", 0)) if active != "" else 0
	var dl = v.get("done", [])
	if typeof(dl) == TYPE_ARRAY:
		for id in dl:
			var s := String(id)
			if not card(s).is_empty() and not done.has(s):
				done.append(s)
	dismissed = bool(v.get("dismissed", false))

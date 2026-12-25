extends SceneTree
## Lane bricks-031: does a normal town ever finish a level 3 building? The scripted player of the space line's
## tools/qa/space_chain.gd (--space=0 --raise=1), without anything of space. He sends the same commands the buttons send
## (place, upgrade, the crew's + and -, research, the charter). No goods are given, nothing is unlocked for him. The world
## is made as game/main.gd makes it: citizens on, wage jobs off, the easy difficulty of the title page.
##   - Until Logistics and the first part he is the stage 3 player of tests/test_stage3_pacing.gd, unchanged.
##   - From then on he is TownPlayer here: Town Hall, charter, the late research, the works, and with Brickmaking known he
##     orders one public building after the other to --raise, whatever is in the store.
## Lines: MS = a milestone, T D S N Q E F = rows every --trace minutes, STUCK = nothing new for --stuck minutes, LV = the
## finished levels at the end. HASH = the state at the end. It also runs in a v0.3.0 tree (copy it there), to compare.
## The last line is judged:  TOWN3 seed=1 end=.. day=.. lv3=.. ms=[..] OK|BAD     (OK = a public level 3 or higher stands)
## Every run ends: at --days game days, --wall real seconds, or 2 MB of its own lines.
## godot --headless --path . -s tools/qa/bricks_town.gd -- --seed=1 [--days=40] [--raise=3|4|5] [--farms=2..5] [--diff=chill|hard|peaceful]
##   [--stuck=40] [--wall=9000] [--trace=60] [--births=5] [--beds=newcomer] [--rock=1: R rows]
##   [--outpost=1: he follows the stone warning, O rows]
##   [--crewlog=10: every 10th day a C line about the works crew and a HASH line, see _crew_day. Reads only]
##   [--closed=1: every game hour, who stands on ground shut in with no way to the crate; rows CLOSED, CLOSEDB. Reads only]
## --save=FILE: the world as a save file at the end (tools/qa/births_oldsave.gd loads it in a newer build).
## --births=N: every N days who lives here and why no child came (rows PEOPLE, HOMES, ASKED, PAY; read only: same HASH).
## --beds=newcomer: he builds a house when a newcomer finds fewer than 3 beds. Without it he counts every free bed, also
## those in a family's own home, which no newcomer gets (as in all runs before 12-24).
## Cloud: tools/qa/cloud_bricks_town.sh.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Colony = preload("res://sim/colony.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const Tech = preload("res://sim/tech.gd")
const Levels = preload("res://sim/levels.gd")
const Power = preload("res://sim/power.gd")
const Automation = preload("res://sim/automation.gd")
const Charter = preload("res://sim/charter.gd")
const Outp = preload("res://sim/outposts.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const TB = preload("res://tests/test_balance.gd")
const S3 = preload("res://tests/test_stage3_pacing.gd")
const R = Defs.Res

const MIN := 1800                       # ticks in a minute at 1x
const DAY := 18000
const HOUR := DAY / 24
const LOG_MAX := 2000000                # bytes of own lines
const LATE_WAIT := 30 * MIN             # no part this long after Logistics: the late player takes over anyway
const RETRY := 5 * MIN                  # a kind with no free place is looked at again this much later
const TIGHT := 6 * MIN                  # a good this long under its low mark: one more place that makes it
const SITES_MAX := 2                    # public sites open at once (poles not counted)
const ROOM_MIN := 150                   # another storage under this much free room
const PLANTS := ["kiln", "cement_works", "glassworks"]   # Defs.TOWN_PLANTS, for a tree without it

const EARLY_TECH := ["civics", "brickmaking"]
const LATE_TECH := ["brickmaking", "blast_furnace", "steelmaking", "cement", "glassmaking"]
const HIGH_TECH := ["", "", "", "", "reinforced_concrete", "high_rise"]     # --raise=4, 5: also these

## What stands in the end at the least, in the order he builds it. mine_iron and mine_coal are both a mine.
const WISH := [["woodcutter", 1], ["quarry", 1], ["sawmill", 1], ["mason", 1], ["forager", 1], ["farm", 1],
	["weaver", 1], ["research_hut", 1], ["mine_coal", 1], ["mine_iron", 1], ["smelter", 1], ["coal_generator", 1],
	["machine_shop", 1], ["town_hall", 1], ["research_hut", 2], ["sawmill", 2], ["woodcutter", 2], ["kiln", 1],
	["research_hut", 3], ["mine_coal", 2], ["steel_mill", 1], ["cement_works", 1], ["glassworks", 1]]

## good -> [take a crew back under this, send the crew away over this, the kind that makes it, how many at most].
## In the order a chain starves: the first one short is the cause.
const MARKS := {R.LOGS: [80, 200, "woodcutter", 5], R.STONE: [60, 180, "quarry", 4], R.COAL: [60, 200, "mine_coal", 5],
	R.IRON_ORE: [30, 100, "mine_iron", 4], R.PLANKS: [120, 260, "sawmill", 4], R.CUT_STONE: [40, 120, "mason", 3],
	R.IRON: [40, 120, "smelter", 3], R.PARTS: [20, 60, "machine_shop", 2], R.CLOTH: [20, 60, "weaver", 2],
	R.BRICKS: [40, 120, "kiln", 2], R.STEEL: [60, 140, "steel_mill", 3], R.CONCRETE: [60, 160, "cement_works", 2],
	R.GLASS: [20, 60, "glassworks", 2]}
const FOOD_KINDS := ["farm", "forager"]
const FOOD_KINDS_MAX := 4

## --births: the game's own families, which also write down the first reason _try_conceive has to say no, for each grown-up
## on his daily turn, in its order (sim/families.gd). It decides nothing: it asks, notes, and lets the game's code run.
class NotedFamilies extends "res://sim/families.gd":
	var asked := {}              # "who:reason" -> turns since the last row
	var died := {}               # cause -> since the last row
	var died_age: Array = []     # ages in days at death since the last row

	## Takes the place of the game's own families, with the same state.
	func take(sim) -> void:
		var old = sim.families
		for q in old.get_property_list():
			if int(q.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE:
				set(q.name, old.get(q.name))
		sim.colony.families = self
		sim.families = self

	## pair = another grown-up of 24 to 83 days in the same home (no home now: in the same family), alone = nobody else in his
	## family, left = a family without a second one (children, elders).
	func _who(c, a: Dictionary) -> String:
		var hid := int(a.get("sh", 0))
		var fam := int(a.get("hh", 0))
		var kin := 0
		for o in c.agents:
			if int(o.id) == int(a.id):
				continue
			kin += int(fam > 0 and int(o.get("hh", 0)) == fam)
			var same: bool = int(o.get("sh", 0)) == hid if hid != 0 else fam > 0 and int(o.get("hh", 0)) == fam
			if same and int(o.get("ls", ADULT)) == ADULT:
				return "pair"
		return "left" if kin > 0 else "alone"

	func _reason(c, a: Dictionary) -> String:
		var hid := int(a.get("sh", 0))
		if hid == 0:
			return "no_home_now"
		if a.down:
			return "hurt"
		if c.hunger != 0:
			return "hunger"
		var home = c.building(hid)
		if home == null or not home.done:
			return "no_home_now"
		var nb := int(Levels.row(home).get("beds", 0))
		if nb == 0:
			return "no_beds_there"
		var pop: int = c.population()
		if pop + pregnant.size() >= mini(Defs.POP_MAX, int(c.housing_capacity())):
			return "town_full"
		var pend := 0
		for q in pregnant:
			pend += int(int(q[1]) == hid)
		if c.cit_host != null and c._slots_used(hid) + pend >= nb:
			return "own_home_full"
		if c.food_meals() < (pop + pregnant.size()) * BIRTH_MEALS_PER_HEAD:
			return "food"
		var fertile := 0
		for o in c.agents:
			fertile += int(int(o.get("sh", 0)) == hid and int(o.get("ls", ADULT)) == ADULT and not o.down)
		if fertile < 2:
			return "no_partner"
		return "expecting" if fertile / 2 <= pend else "chance"

	func _try_conceive(c, a: Dictionary) -> void:
		var why := _who(c, a) + ":" + _reason(c, a)
		var n := pregnant.size()
		super(c, a)
		if pregnant.size() > n:
			why = why.get_slice(":", 0) + ":YES"
		asked[why] = int(asked.get(why, 0)) + 1

	func on_death(c, a: Dictionary, cause: String) -> void:
		died[cause] = int(died.get(cause, 0)) + 1
		died_age.append(age_days(a, int(c.tick)))
		super(c, a, cause)


class TownPlayer extends S3.S3Player:
	var births_days := 0         # --births
	var beds_new := false        # --beds=newcomer
	var noted = null             # NotedFamilies
	var last_aid := 0
	var came: Array = []         # ages in days of the people who came since the last row (babies apart)
	var born0 := 0
	var wed0 := 0
	var bed_days := 0            # days since the last row that began with a bed for a newcomer
	var late_by := 0             # --neutral: ticks the first order after the charter waits (how far chance alone moves a town)
	var late_at := -1
	var late_from := 0           # --late-from=DAY: from that day on he always looks `late_by` ticks later (0 = the one order above)
	var late_said := false
	var farm_to := 0              # --farms: he also raises the town's farms, up to this level (0 = never, as before)
	var raising := 3             # --raise: the level he orders, without having the goods for it, as a real player can
	var seen_ent := 0            # founding rows: the quarter's entrants, trades and money at the last step
	var seen_st := 0
	var seen_pool := 0
	var seen_ch := PackedInt64Array()
	var broke := 0               # companies gone bankrupt since the charter
	var broke_st := {}           # company -> true while it is being wound up
	var trace_min := 60
	var crewlog := 0             # --crewlog: a C line every this many days, 0 = none
	var closed_on := false       # --closed
	var cl_now := {}             # colonist -> the row of the time he is shut in now
	var cl_rows: Array = []      # all of them, in the order they began
	var clb_now := {}            # the same for finished buildings (looked at every 6 hours)
	var clb_rows: Array = []
	var died_of := {}            # cause -> how many
	var stuck_min := 40
	var ms := {}                 # milestone -> tick
	var ms_rows: Array = []
	var stuck_n := 0
	var moved_at := 0            # tick of the last new thing
	var moved_sig := ""
	var told_stuck := -1
	var out_bytes := 0
	var recent: Array = []
	var late := -1               # tick the late player took over
	var logi_at := -1
	var pubs: Array = []         # this think's public buildings
	var owed4: Array = []        # goods the open public sites still wait for
	var busy4 := {}              # building id -> true a full crew, false nobody: the last order sent
	var tight_at := {}           # good -> tick it went under its low mark
	var wait_till := {}          # kind, tech or order -> tick it is tried again
	var wish_now := ""           # what he wants next and why not yet
	var said := {}               # order -> the game's last refusal
	var hungry_at := -1
	var crew4_at := 0
	var crew4_open := -1

	func _init(sd: int, diff: int) -> void:
		super(sd, diff)
		Colony.prof_on = false
		Sim.prof_on = false
		var cw: bool = Sim.citizens_new_worlds
		var jw: bool = HostColony.jobs_new_worlds
		Sim.citizens_new_worlds = true
		HostColony.jobs_new_worlds = false
		s = Sim.new()
		s.new_game(sd & 0x7fffffff, -1, -1, Sim.GEN_GAME)
		Sim.citizens_new_worlds = cw
		HostColony.jobs_new_worlds = jw
		s.enqueue(Commands.set_difficulty(0, diff))
		_pop = s.colony.population()

	# --- The loop, the lines ---

	func say(line: String) -> void:
		out_bytes += line.length() + 1
		if out_bytes <= LOG_MAX:
			print(line)

	func clock4(t: int) -> String:
		var m := t / MIN
		return "day=%.1f 1x=%dh%02dm" % [float(t) / DAY, m / 60, m % 60]

	func mark(id: String, more := "") -> void:
		if ms.has(id):
			return
		ms[id] = int(s.tick)
		ms_rows.append("%s@%d" % [id, int(s.tick) / MIN])
		say("MS seed=%d %-14s %s real=%ds people=%d %s" % [seed_v, id, clock4(s.tick),
			Time.get_ticks_msec() / 1000, s.colony.population(), more])

	## Plays until the milestone, or a limit. Returns why it ended.
	func play_chain(days: float, wall_s: int) -> String:
		var last_tick := int(days * DAY)
		while int(s.tick) < last_tick:
			var t: int = s.tick
			if t % TB.THINK_TICKS == 0:
				_think()
				_marks()
				if t > 0 and s.colony.population() <= 0:     # the landing party comes ashore on the first step
					return "dead"
				if out_bytes > LOG_MAX:
					return "log"
				if Time.get_ticks_msec() > wall_s * 1000:
					return "wall"
				_stalled()
				_rock_rows()
				if t % (10 * MIN) == 0:
					_food_day()
				if t % (trace_min * MIN) == 0:
					_row()
			Pathfind.fail_log.clear()
			_hero()
			var pop0: int = s.colony.population()
			if births_days > 0:
				_births(t)
			s.step()
			_foundings()
			deaths += maxi(0, pop0 - int(s.colony.population()))
			_note()
			_hear()
			if crewlog > 0 and int(s.tick) % (crewlog * DAY) == 0:
				_crew_day()
			if closed_on and int(s.tick) % HOUR == 0:
				_closed_hour()
			if power_on and int(s.tick) % HOUR == 0:
				_power_hour()
			if late_at >= 0 and int(s.tick) >= late_at:
				_late_order()
		return "days"

	# --- --closed: who is shut in ---

	## The ground round p, 4 ways: [] = open (Defs.REACH_FLOOD_TILES tiles or more, or it touches the crate), else
	## [tiles, the buildings round it (id -> true), a wall piece in its edge?, water, rock or trees in its edge?].
	## `known` = tile -> the answer, for this look.
	func _closed_ground(p: Vector2i, crate: Dictionary, known: Dictionary) -> Array:
		var w = s.world
		var k0 := Defs.tkey(p.x, p.y)
		if known.has(k0):
			return known[k0]
		var seen := {k0: true}
		var q: Array = [p]
		var i := 0
		var got: Array = [seen, {}, false, false]
		while i < q.size():
			var at: Vector2i = q[i]
			i += 1
			var ak := Defs.tkey(at.x, at.y)
			if crate.has(ak) or seen.size() >= Defs.REACH_FLOOD_TILES or (known.has(ak) and known[ak].is_empty()):
				got = []
				break
			for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var n := Vector2i(posmod(at.x + d.x, Defs.WORLD_W), at.y + d.y)
				var k := Defs.tkey(n.x, n.y)
				if seen.has(k):
					continue
				if w.passable(n.x, n.y):
					seen[k] = true
					q.append(n)
				elif int(w.blocked.get(k, 0)) > 0:
					got[1][int(w.blocked[k])] = true
				elif w.blocked.has(k):
					got[2] = true
				else:
					got[3] = true
		if w.passable(p.x, p.y):                # from a blocked tile the flood may have run into two grounds
			for k in seen:
				known[k] = got
		return got

	## How far through the colony's own buildings to open ground joined to the crate, from any tile of the pocket: how
	## many building tiles in a row at the most, 99 = no such way (water, rock, walls all round).
	func _closed_thru(tiles: Dictionary, crate: Dictionary, known: Dictionary) -> int:
		var w = s.world
		var best := {}
		var q: Array = []
		for k in tiles:
			best[k] = 0
			q.append(k)
		for thru in range(1, 13):
			var next: Array = []
			for k in q:
				var at := Defs.key_tile(k)
				for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var n := Vector2i(posmod(at.x + d.x, Defs.WORLD_W), at.y + d.y)
					var nk := Defs.tkey(n.x, n.y)
					if best.has(nk):
						continue
					if w.passable(n.x, n.y):
						if _closed_ground(n, crate, known).is_empty() and Pathfind.connected(w, n, crate, true) != 0:
							return thru - 1
					elif int(w.blocked.get(nk, 0)) > 0:
						best[nk] = thru
						next.append(nk)
			q = next
		return 99

	func _closed_what(g: Array, crate: Dictionary, known: Dictionary) -> String:
		var by := 0
		for id in g[1]:
			by = maxi(by, int(id))
		var b = s.colony.building(by)
		return "pocket=%d thru=%d walls=%d nature=%d houses=%d by=%s" % [g[0].size(), _closed_thru(g[0], crate, known), int(g[2]),
			int(g[3]), g[1].size(), "none" if b == null else "%s%d%s own=%d lv=%d" % [b.kind, by, "" if b.done else "(site)",
			int(b.get("own", 0)), Levels.lv(b)]]

	func _closed_hour() -> void:
		var c = s.colony
		if c.buildings.is_empty():
			return
		var t := int(s.tick)
		var crate: Dictionary = c._ring_goals(c.buildings[0])
		var known := {}
		var still := {}
		for a in c.agents:
			if a.has("sv"):
				continue                        # at sea, or on the way there and back
			var p: Vector2i = Colony._agent_tile(a)
			var g := _closed_ground(p, crate, known)
			if g.is_empty():
				continue
			var id := int(a.id)
			still[id] = true
			if not cl_now.has(id):
				var wb = c.building(int(a.b)) if int(a.b) != 0 else null
				cl_now[id] = {"id": id, "from": t, "at": "%d/%d" % [p.x, p.y], "ls": int(a.get("ls", 0)), "job": int(a.get("job", 0)),
					"work": "none" if wb == null else "%s%d" % [wb.kind, int(wb.id)], "what": _closed_what(g, crate, known), "tasks": {}, "pf": 0}
				cl_rows.append(cl_now[id])
			var r: Dictionary = cl_now[id]
			var tk: String = a.task.get("k", "idle") + ("+%d" % int(a.carry) if int(a.carry) >= 0 else "")
			r.tasks[tk] = int(r.tasks.get(tk, 0)) + 1
			r.pf = maxi(r.pf, int(a.get("pf", 0)))
			r["to"] = t
			r["last"] = "%d/%d" % [p.x, p.y]
		for id in cl_now.keys():
			if not still.has(id):
				cl_now[id]["end"] = "out" if c.agent(int(id)) != null else "gone"
				cl_now.erase(id)
		if t % (6 * HOUR) != 0:
			return
		var stillb := {}
		for b in c.buildings:
			if not b.done or b.kind == "crate":
				continue
			var g: Array = []
			var none := true
			for k in c._ring_goals(b):
				none = false
				g = _closed_ground(Defs.key_tile(k), crate, known)
				if g.is_empty():
					break
			if not none and g.is_empty():
				continue
			var id := int(b.id)
			stillb[id] = true
			if not clb_now.has(id):
				clb_now[id] = {"id": id, "kind": String(b.kind), "from": t, "own": int(b.get("own", 0)),
					"what": "no free tile round it" if none else _closed_what(g, crate, known)}
				clb_rows.append(clb_now[id])
			clb_now[id]["to"] = t
		for id in clb_now.keys():
			if not stillb.has(id):
				clb_now.erase(id)

	func _closed_rows() -> void:
		var n := [0, 0, 0, 0]
		for r in cl_rows:
			var h: int = (int(r.to) - int(r.from)) / HOUR + 1
			n[0] += 1
			n[1] += int(h > 6)
			n[2] += int(h > 24)
			n[3] += int(not r.has("end"))
			if h > 6 or not r.has("end"):
				say("CLOSED seed=%d id=%d at=%s last=%s from=%.2f to=%.2f hours=%d end=%s age=%d job=%d work=%s pf=%d tasks=%s %s" % [seed_v, r.id, r.at,
					r.last, float(r.from) / DAY, float(r.to) / DAY, h, r.get("end", "never"), r.ls, r.job, r.work, r.pf, str(r.tasks), r.what])
		var nb := 0
		for r in clb_rows:
			nb += int(clb_now.has(r.id))
			say("CLOSEDB seed=%d id=%d %s own=%d from=%.2f to=%.2f end=%s %s" % [seed_v, r.id, r.kind, r.own, float(r.from) / DAY,
				float(r.to) / DAY, "never" if clb_now.has(r.id) else "open again", r.what])
		var built := 0
		for b in s.colony.buildings:
			built += int(b.done)
		say("CLOSEDSUM seed=%d day=%.1f times=%d over6h=%d over1d=%d to_end=%d buildings=%d buildings_to_end=%d people=%d built=%d/%d searches=%d failed=%d tiles=%d" % [seed_v,
			float(s.tick) / DAY, n[0], n[1], n[2], n[3], clb_rows.size(), nb, s.colony.population(), built, s.colony.buildings.size(),
			Pathfind.calls, Pathfind.fails, Pathfind.expanded_total])

	# --- --power=1: does the town's power station go dark while coal lies in the store? Counted by tools/qa/power_hours.gd ---

	var power_on := false
	var coal_keep := 0                   # --coalkeep=50: the player sets this coal reserve by the real order once the town is chartered
	var ph = null

	func _power_hour() -> void:
		if coal_keep > 0 and Charter.chartered(s.colony):
			s.enqueue(CE.set_reserve(s.tick, "coal", coal_keep))
			say("KEEP seed=%d %s ordered a coal reserve of %d" % [seed_v, clock4(s.tick), coal_keep])
			coal_keep = 0
		if ph == null:
			ph = load("res://tools/qa/power_hours.gd").new()
			ph.setup(s, "seed=%d" % seed_v, say)
		ph.hour()

	func power_total() -> void:
		if ph != null:
			ph.total("charter=%.1f" % (float(ms.get("charter", -DAY)) / DAY))

	## --crewlog. nowork = nobody's hand, fams = gathers for the family by hand, sent = sent to gather because out of work
	## (hungry_hands), other = builds the family's site, fills a bounty or studies. meals = the public food, in units.
	func _crew_day() -> void:
		var c = s.colony
		var n := {"nowork": 0, "fams": 0, "sent": 0, "other": 0}
		for aid in c.cit_host.cit_idle_adults():
			var a = c.agent(int(aid))
			var k := "other"
			match int(a.get("job", 0)):
				0:
					k = "nowork"
				HostColony.DC.Job.COMMONS:
					k = "sent" if int(a.get("hg", 0)) == 1 else "fams"
			n[k] += 1
		var food := 0
		for r in Defs.FOOD_EAT_ORDER:
			food += int(c.cit.pub[r])
		say("C seed=%d day=%d charter=%d people=%d crew=%d places=%d nowork=%d fams=%d sent=%d other=%d food=%d died=%s" % [seed_v,
			int(s.tick) / DAY, int(c.cit.chartered), c.population(), c.cit.crew_ids().size(), c.cit.crew_places(), n.nowork, n.fams,
			n.sent, n.other, food, str(died_of)])
		c.forget_tick()                     # the answers asked here are not kept for the next step
		say("HASH seed=%d day=%.1f hash=%d" % [seed_v, float(s.tick) / DAY, s.state_hash()])

	## Each step: the colony keeps its last 20 messages only. Every death is one of them, with its cause.
	func _hear() -> void:
		for e in s.events:
			var line := str(e).left(110)
			if line.begins_with("A colonist died ("):
				var why := line.get_slice("(", 1).get_slice(")", 0)
				died_of[why] = int(died_of.get(why, 0)) + 1
			if not recent.has(line):
				recent.append(line)
		while recent.size() > 10:
			recent.pop_front()
		s.events.clear()

	func _marks() -> void:
		var c = s.colony
		if first.has("planks"):
			mark("planks")
		if first.has("cloth"):
			mark("cloth")
		if first.has("parts"):
			mark("part")
		for id in ["logistics", "civics", "brickmaking", "steelmaking", "glassmaking", "cement", "reinforced_concrete", "high_rise"]:
			if c.tech.unlocked(id):
				mark(id)
		if Charter.hall_done(c):
			mark("town_hall")
		if Charter.chartered(c):
			mark("charter")
		for e in [[R.BRICKS, "first_brick"], [R.CONCRETE, "first_concrete"], [R.GLASS, "first_glass"],
				[R.STEEL, "first_steel"]]:
			if int(c.produced[e[0]]) > 0:
				mark(e[1])
		for b in pubs:
			for lv in range(3, Levels.lv(b) + 1 if b.done else 3):
				mark("level%d" % lv)
			if PLANTS.has(b.kind):
				mark("%s_%s" % [b.kind, "built" if b.done else "placed"])
				if b.done:
					mark("%s_placed" % b.kind)
		var want: PackedInt64Array = c.econ_works_want() if c.has_method("econ_works_want") else PackedInt64Array()
		for e in [[R.GLASS, "glass"], [R.CONCRETE, "concrete"], [R.BRICKS, "bricks"]]:
			if not want.is_empty() and want[e[0]] > 0:
				mark(e[1] + "_asked", "the town wants %d" % want[e[0]])
			if _have(e[0]) > 0:
				mark(e[1] + "_here")

	## Every stuck_min without anything new prints one STUCK line with why.
	func _stalled() -> void:
		var c = s.colony
		var sig := "%d %d" % [ms.size(), c.tech.done.size()]
		var pts := 0
		for id in LATE_TECH + EARLY_TECH:
			pts += int(c.tech.points.get(id, 0))
		sig += " %d" % (pts / 50)
		for b in c.buildings:
			if int(b.get("own", 0)) == 0 and b.done:
				sig += " %s%d" % [b.kind, Levels.lv(b)]
		if sig != moved_sig:
			moved_sig = sig
			moved_at = s.tick
			told_stuck = -1
			return
		var for_min := (int(s.tick) - moved_at) / MIN
		if for_min >= stuck_min and for_min / stuck_min != told_stuck:
			told_stuck = for_min / stuck_min
			stuck_n += 1
			say("STUCK seed=%d %s for=%dmin why=%s" % [seed_v, clock4(s.tick), for_min, _why4()])

	func _stock_line() -> String:
		var line := ""
		for r in Defs.RES_COUNT:
			if _have(r) > 0:
				line += " %s=%d" % [Defs.RES_NAMES[r], _have(r)]
		return line.strip_edges()

	func _why4() -> String:
		var c = s.colony
		var cr: Dictionary = UiApi.crew(s)
		var line := "want[%s]" % (wish_now if late >= 0 else "the stage 3 player's own plan")
		line += " stock[%s]" % _stock_line()
		line += " room=%d people=%d beds=%d broke=%d idle=%d hunger=%d meals=%d hero_down=%d" % [c.room_for(R.LOGS), c.population(),
			c.housing_capacity(), broke, c.idle_count(), c.hunger, _pub_food(), int(s.hero_down)]
		line += " crew=%s/%s pay=%s" % [cr.get("hired", "?"), cr.get("slots", "?"), cr.get("pay", "?")]
		var huts := 0
		var rows := ""
		for b in c.buildings:
			if int(b.get("own", 0)) != 0:
				continue
			if not b.done:
				var cost: Array = Defs.bdef(b.kind).cost
				var left := ""
				for r in Defs.RES_COUNT:
					var n := int(cost[r]) - int(b.delivered[r])
					if n > 0:
						left += " %d %s" % [n, Defs.RES_NAMES[r]]
				rows += " %s(site%s%s)" % [b.kind, " unreachable" if c.is_unreachable(b) else "", left]
			elif Levels.crew_max(b) > 0:
				huts += int(b.kind == "research_hut")
				rows += " %s%d(%d/%d %s%s)" % [b.kind, Levels.lv(b), int(b.workers), Levels.crew_max(b), c.building_status(b),
					" up" if b.has("up") else ""]
		line += " research[%s %d/%d queue=%d huts=%d]" % [c.tech.current, c.tech.progress(c.tech.current) if c.tech.current != "" else 0,
			c.tech.cost(c.tech.current) if c.tech.current != "" else 0, c.tech.queue.size(), huts]
		line += " public[%s] said%s events%s" % [rows.strip_edges(), str(said), str(recent.slice(-6))]
		return line.left(3500)

	## --births, before each step: who is new, and a row every births_days days. Reads only.
	func _births(t: int) -> void:
		var c = s.colony
		var n: int = c.agents.size()
		var top := last_aid
		for i in range(n - 1, -1, -1):
			var a: Dictionary = c.agents[i]
			if int(a.id) <= last_aid:
				break
			top = maxi(top, int(a.id))
			var age: int = noted.age_days(a, t)
			if age > 0 or t < DAY:
				came.append(age)
		last_aid = top
		if t % DAY == 0 and c.cit != null and c.cit.hh != null:
			bed_days += int(int(c.cit_host.newcomer_beds()) > 0)
		if t > 0 and t % (births_days * DAY) == 0 or t == 60:
			_births_row(t)

	func _births_row(t: int) -> void:
		var c = s.colony
		if c.cit == null or c.cit.hh == null:
			return
		var hh = c.cit.hh
		var pre := "seed=%d day=%.0f" % [seed_v, float(t) / DAY]
		var g := [0, 0, 0, 0]                    # 0-23, 24-53, 54-83, 84 and older
		var by_id := {}
		for a in c.agents:
			var age: int = noted.age_days(a, t)
			g[0 if age < 24 else (1 if age < 54 else (2 if age < 84 else 3))] += 1
			by_id[int(a.id)] = a
		say("PEOPLE %s all=%d child=%d young=%d older=%d old=%d born=%d wed=%d came=%s died=%s at=%s meals_a_head=%d hunger=%d charter=%d" % [
			pre, c.population(), g[0], g[1], g[2], g[3], noted.births_total - born0, int(c.cit._stats.get("weddings", 0)) - wed0,
			str(came).replace(" ", ""), str(noted.died).replace(" ", ""), str(noted.died_age).replace(" ", ""),
			c.food_meals() / maxi(1, c.population()), c.hunger, int(Charter.chartered(c))])
		# Families by who is in them: [families, without a home, people, free beds in their own homes, own homes full]
		var fam := {}
		var homes_of := {}
		var couples := 0
		var room_couples := 0
		for h in hh.ids():
			var ad := 0
			var kids := 0
			for aid in hh.members[h]:
				var ls := int(by_id.get(int(aid), {}).get("ls", 0))
				ad += int(ls == NotedFamilies.ADULT)
				kids += int(ls == NotedFamilies.CHILD)
			var size: int = hh.size_of(h)
			var key := "couple" if ad >= 2 else ("single" if ad == 1 and size == 1 else ("parent" if ad == 1 and kids > 0 else ("one+elder" if ad == 1 else "no_adult")))
			if ad >= 4:
				key = "couples2+"
			if not fam.has(key):
				fam[key] = [0, 0, 0, 0, 0]
			var hb = c.building(int(hh.home[h])) if int(hh.home[h]) > 0 else null
			var nb := int(Levels.row(hb).get("beds", 0)) if hb != null and hb.done else 0
			fam[key][0] += 1
			fam[key][2] += size
			couples += ad / 2
			if nb == 0:
				fam[key][1] += 1
				continue
			homes_of[int(hb.id)] = true
			fam[key][3] += maxi(0, nb - size)
			fam[key][4] += int(nb <= size)
			room_couples += mini(ad / 2, maxi(0, nb - size))
		var pub := 0
		var pub_n := 0
		var lost := 0                             # beds in a family's house nobody of that family lives in
		for b in c.buildings:
			var nb := int(Levels.row(b).get("beds", 0)) if b.done else 0
			if nb > 0 and int(b.get("own", 0)) == 0:
				pub += nb
				pub_n += 1
			elif nb > 0 and not homes_of.has(int(b.id)):
				lost += nb
		say("HOMES %s beds=%d free=%d newcomer_beds=%d days_with_one=%d public=%d/%d empty_family_beds=%d couples=%d with_room=%d expecting=%d families%s" % [
			pre, c.housing_capacity(), c.housing_capacity() - c.population(), int(c.cit_host.newcomer_beds()), bed_days, pub_n, pub,
			lost, couples, room_couples, noted.pregnant.size(), str(fam).replace(" ", "")])
		var ks: Array = noted.asked.keys()
		ks.sort()
		var line := ""
		for k in ks:
			line += " %s=%d" % [k, int(noted.asked[k])]
		say("ASKED %s%s" % [pre, line])
		_pay_row(pre, by_id)
		noted.asked = {}
		noted.died = {}
		noted.died_age = []
		came = []
		bed_days = 0
		born0 = noted.births_total
		wed0 = int(c.cit._stats.get("weddings", 0))

	## Could the full family homes with a couple pay for the next kind of home? Household money is kept by class, not by
	## family, so a family's savings are its people's even share of what the three working classes hold: "can" above the
	## six days of needs the economy keeps back, "can_all" of everything. Price = the step's goods at today's market price.
	func _pay_row(pre: String, by_id: Dictionary) -> void:
		var c = s.colony
		if c.econ == null or not Charter.chartered(c):
			return
		var e = c.econ
		var need: int = DE.needs_cost(e.market.prices, 2)
		var bal := 0
		var above := 0
		var heads := 0
		for k in 3:
			var d: int = maxi(0, e.ledger.bal(DE.ACC_HH + k))
			bal += d
			above += maxi(0, d - need * int(e.households.pop(k)) * DE.BUFFER_DAYS)
			heads += int(e.households.pop(k))
		var full := 0
		var open := 0
		var can := 0
		var can_all := 0
		var goods := 0
		var sum := 0
		var least := 0
		var why := {}
		for h in c.cit.hh.ids():
			var ad := 0
			for aid in c.cit.hh.members[h]:
				ad += int(int(by_id.get(int(aid), {}).get("ls", 0)) == NotedFamilies.ADULT)
			var size: int = c.cit.hh.size_of(h)
			var b = c.building(int(c.cit.hh.home[h])) if int(c.cit.hh.home[h]) > 0 else null
			if ad < 2 or b == null or not b.done or size < int(Levels.row(b).get("beds", 0)):
				continue
			full += 1
			var to: int = Levels.lv(b) + 1
			var no: String = Levels.can_upgrade(c, b, to, h)
			if no != "":
				no = no.replace(" ", "_").left(34)
				why[no] = int(why.get(no, 0)) + 1
				continue
			open += 1
			var step: Array = Levels.step_cost(String(b.kind), to)
			var price := 0
			var there := true
			for r in step.size():
				if int(step[r]) > 0:
					price += int(step[r]) * e.market.price(DE.good_of_res(r))
					there = there and c.cit_host.avail_for(b, r) >= int(step[r])
			sum += price
			least = price if least == 0 else mini(least, price)
			can += int(size * DE.BED_SCALE * (above / maxi(1, heads)) >= price)
			can_all += int(size * DE.BED_SCALE * (bal / maxi(1, heads)) >= price)
			goods += int(there)
		say("PAY %s full=%d open=%d can=%d can_all=%d goods=%d price=%d least=%d head=%d head_above=%d need_day=%d people=%d why%s" % [
			pre, full, open, can, can_all, goods, sum / maxi(1, open), least, bal / maxi(1, heads), above / maxi(1, heads), need, heads,
			str(why).replace(" ", "")])

	func _row() -> void:
		var c = s.colony
		var cr: Dictionary = UiApi.crew(s)
		say("T seed=%d %s real=%ds people=%d dead=%d crew=%s/%s hunger=%d tech=%s want[%s] %s" % [seed_v,
			clock4(s.tick), Time.get_ticks_msec() / 1000, c.population(), deaths, cr.get("hired", "?"), cr.get("slots", "?"), c.hunger,
			c.tech.current, wish_now, _stock_line()])
		var told := 0
		for why: String in died_of:
			told += int(died_of[why])
		say("D seed=%d %s people=%d born=%d gone=%d left=%d died=%s" % [seed_v, clock4(s.tick), c.population(),
			c.families.births_total if c.families != null else -1, deaths, deaths - told, str(died_of)])
		_farm_row()
		_site_row()
		_maker_rows()
		_town_rows()

	## Lane farm-levels, once a day after the charter: is what people eat near the lowest price the market allows?
	var food_days := 0
	var food_low := {"food": 0, "wheat": 0, "bread": 0}
	func _food_floor(e, g: int) -> int:
		return maxi(DE.PRICE_MIN, e.market.ref_cost[g] * DE.GUARD_LO_BP / DE.BP)
	func _food_day() -> void:
		var c = s.colony
		if c.econ == null or not Charter.chartered(c):
			return
		food_days += 1
		for k: String in food_low:
			var g: int = DE.good(k)
			food_low[k] += int(c.econ.market.prices[g] * 10 <= _food_floor(c.econ, g) * 11)

	## Lane farm-levels: finished farms by owner and level, and what one can eat in store. Reads only.
	func _farm_row() -> void:
		var c = s.colony
		var n := {}
		for b in c.buildings:
			if b.kind == "farm" and b.done:
				var who := "town" if int(b.get("own", 0)) == 0 else "family"
				if c.cit_host != null and c.cit_host.firm_rests(b):
					who = "company"
				var k := "%s_L%d" % [who, Levels.lv(b)]
				n[k] = int(n.get(k, 0)) + 1
		var town := 0
		for b in c.buildings:
			town += int(b.workers) if b.kind == "farm" and b.done and not (c.cit_host != null and c.cit_host.firm_rests(b)) else 0
		var staff := 0
		var px := ""
		if c.econ != null and Charter.chartered(c):
			var fm = c.econ.firms
			for f in fm.n:
				if fm.status[f] in [DE.FS_ACTIVE, DE.FS_DISTRESS] and String(DE.SECTORS[fm.kind[f]].kind) == "farm":
					for k in 4:
						staff += int(fm.workers_c[f * 4 + k])
			for k: String in food_low:
				px += " %s:%d/floor%d/lowdays%d" % [k, c.econ.market.prices[DE.good(k)], _food_floor(c.econ, DE.good(k)), food_low[k]]
		var line := ""
		var keys: Array = n.keys()
		keys.sort()
		for k: String in keys:
			line += " %s:%d" % [k, n[k]]
		say("FARMS seed=%d %s [%s] food=%d wheat=%d flour=%d bread=%d grown=%d farmers[town=%d company=%d] price[%s] days=%d starved=%s" % [seed_v, clock4(s.tick), line.strip_edges(), _have(R.FOOD),
			_have(R.WHEAT), _have(R.FLOUR), _have(R.BREAD), int(c.produced[R.FOOD]) + int(c.produced[R.WHEAT]),
			town, staff, px.strip_edges(), food_days, str(died_of).replace(" ", "")])

	## The open public sites with what each still lacks (+ what is on its way), the free crew against the hold, and the
	## beds and bankruptcies. Reads only.
	func _site_row() -> void:
		var c = s.colony
		var rows := ""
		for b in pubs:
			if b.done and not b.has("up"):
				continue
			var cost: Array = Levels.step_cost(String(b.kind), int(b.up)) if b.done else Defs.cost_of(b)
			var got = b.up_dl if b.done else b.delivered
			var inc = b.up_inc if b.done else b.incoming
			rows += " %s%d%s(" % [b.kind, int(b.id), "up" if b.done else ""]
			for r in Defs.RES_COUNT:
				if int(got[r]) < int(cost[r]):
					rows += " %d+%d %s" % [int(cost[r]) - int(got[r]), int(inc[r]), Defs.RES_NAMES[r]]
			rows += ")"
		var no_job: int = c.econ.indicator(DE.Ind.U_BP) if c.econ != null else -1   # people without a job, of 10000
		say("S seed=%d %s beds=%d broke=%d no_job=%d crew=%d free=%d keep=%d sites[%s]" % [seed_v, clock4(s.tick), c.housing_capacity(), broke, no_job,
			c.cit.crew_ids().size(), _free4().size(), c.cit_host.staff_keep(), rows.strip_edges()])

	## One B line per company founded (trade, the owners' share it took, what is left), and when the quarter's foundings
	## end one W line: every trade that scored above 0 and got none, with the share it would take. Reads only.
	func _foundings() -> void:
		var e = s.colony.econ
		if e == null:
			return
		for fid in e.firms.status.size():
			if e.firms.status[fid] != DE.FS_LIQUIDATING:
				broke_st.erase(fid)
			elif not broke_st.has(fid):
				broke_st[fid] = true
				broke += 1
		var en = e.entry
		if en._ent > seen_ent and seen_ch.size() == en._chosen.size():
			for si in seen_ch.size():
				if en._chosen[si] > seen_ch[si]:
					say("B seed=%d %s %s share=%d left=%d" % [seed_v, clock4(s.tick), DE.SECTORS[si].kind, seen_pool - int(en._pool), en._pool])
		if seen_st == 2 and en._st == 3:
			var rows := ""
			for si in DE.SECTORS.size():
				var kind := String(DE.SECTORS[si].kind)
				if en._chosen[si] > 0 or en.blocked[si] != 0:
					continue
				var ev: PackedInt64Array = en._eval(e, si, en._left[si], en._prod_n[si], 1 << 60, en._tax, en._drv[si] != 0, en._wmx[si])
				if not ev.is_empty() and ev[0] > 0:
					rows += " %s(score=%d share=%d capex=%d lv=%d)" % [kind, ev[0], ev[3] - ev[4], ev[2], ev[1]]
			say("W seed=%d %s left=%d founded=%d owners=%d credit=%d none:%s" % [seed_v, clock4(s.tick), en._pool, en._ent,
				e.ledger.bal(DE.ACC_HH + DE.Cls.OWN), e.bank.credit_cond, rows])
		seen_ent = en._ent
		seen_st = en._st
		seen_pool = en._pool
		seen_ch = en._chosen.duplicate()

	## The town as a whole: companies by trade, prices, the state's and the owners' money; and why a public quarry or
	## mine stands empty. Reads only.
	func _town_rows() -> void:
		var c = s.colony
		if c.econ == null or not Charter.chartered(c):
			return
		var e = c.econ
		var rows := ""
		var all := 0
		for si in DE.SECTORS.size():
			var n: int = e.firms.producers(si)
			all += n
			if n > 0:
				rows += " %s:%d" % [DE.SECTORS[si].kind, n]
		var px := ""
		var seen := {}
		for si in DE.SECTORS.size():
			var out := String(DE.SECTORS[si].out)
			if not seen.has(out):
				seen[out] = true
				px += " %s:%d" % [out, e.market.prices[DE.good(out)]]
		say("N seed=%d %s people=%d gov=%d owners=%d born=%d firms=%d [%s] prices[%s]" % [seed_v, clock4(s.tick), c.population(),
			e.ledger.bal(DE.ACC_GOV), e.ledger.bal(DE.ACC_HH + DE.Cls.OWN), e.entry.born, all, rows.strip_edges(), px.strip_edges()])
		rows = ""
		for b in pubs:
			if b.done and b.kind in ["quarry", "mine", "glassworks", "cement_works", "kiln"]:
				rows += " %s%d:%d/%d(%s)" % [b.kind, int(b.id), int(b.workers), Levels.crew_max(b), c.cit_host.pub_staff_why(int(b.id)).left(48)]
		say("Q seed=%d %s free=%d keep=%d stone=%d%s" % [seed_v, clock4(s.tick), _free4().size(), c.cit_host.staff_keep(),
			_have(R.STONE), rows])

	## Lane stone-dry, --rock=1: where the town's rock is, every ten days. Reads only.
	## R row, in rock tiles (2 stone each, a boulder 3): home = in the home square, lone = of these in no standing quarry's
	## range, far = outside it, to twice the way; sites = places on a grid of 3 where the game would take a quarry now, best =
	## the most tiles one of them reaches, get = the tiles all of them reach together, new = of these the lone ones.
	## no[..] = why it takes none where 8 or more are in range. K rows: every quarry with its tiles in reach.
	var rock_on := false
	var rock_next := 0
	func _rock_rows() -> void:
		if not rock_on or int(s.tick) < rock_next or s.colony.population() <= 0:
			return
		rock_next = (int(s.tick) / (10 * DAY) + 1) * 10 * DAY
		var c = s.colony
		var cr := Defs.COLONY_RADIUS
		var rad := int(Defs.bdef("quarry").radius)
		var cover := {}
		var quarries: Array = []
		for b in c.buildings:
			if b.kind != "quarry":
				continue
			quarries.append("%d:own%d,lv%d,%s,crew%d/%d,dry%d,reach%d,range%d" % [int(b.id), int(b.get("own", 0)), Levels.lv(b),
				"done" if b.done else "site", int(b.workers), Levels.crew_max(b), int(b.get("dry", 0)),
				c.gather_tiles("quarry", b.x, b.y), c.gather_count("quarry", b.x, b.y, false)])
			_rock_mark(cover, c, int(b.x), int(b.y), rad)
		var home_n := 0
		var stone := 0
		var lone := 0
		var far := 0
		for dy in range(-2 * cr, 2 * cr + 1):
			for dx in range(-2 * cr, 2 * cr + 1):
				var t := Vector2i(posmod(c.home.x + dx, Defs.WORLD_W), c.home.y + dy)
				if t.y < 0 or t.y >= Defs.WORLD_H:
					continue
				var tt: int = s.world.tile(t.x, t.y)
				if tt != Defs.Terrain.ROCK and tt != Defs.Terrain.BOULDER:
					continue
				if maxi(absi(dx), absi(dy)) > cr:
					far += 1
					continue
				home_n += 1
				stone += int(Defs.GATHER[tt][1])
				lone += int(not cover.has(t))
		var no := {}
		var sites := 0
		var best := 0
		var best_at := Vector2i(-1, -1)
		var union := {}
		for oy in range(-cr, cr, 3):
			for ox in range(-cr, cr, 3):
				var x := posmod(c.home.x + ox, Defs.WORLD_W)
				var y: int = c.home.y + oy
				if c.gather_count("quarry", x, y, false) < Defs.GATHER_MIN_TILES:
					continue
				var e: String = c.placement_error("quarry", x, y)
				if e != "":
					no[e.left(24)] = int(no.get(e.left(24), 0)) + 1
					continue
				sites += 1
				_rock_mark(union, c, x, y, rad)
				var n: int = c.gather_tiles("quarry", x, y)
				if n > best:
					best = n
					best_at = Vector2i(x, y)
		var fresh := 0
		for t in union:
			fresh += int(not cover.has(t))
		var works := "none"
		if c.econ != null and Charter.chartered(c):
			works = str(c.econ.officials.filled(c.econ.officials.R_WORKS)) if c.econ.officials.has_method("filled") else "?"
		say("R seed=%d %s home=%d stone=%d lone=%d far=%d sites=%d best=%d at=%s get=%d new=%d store=%d made=%d people=%d minister=%s player_spot=%s no%s" % [
			seed_v, clock4(s.tick), home_n, stone, lone, far, sites, best, best_at, union.size(), fresh, _have(R.STONE),
			int(c.produced[R.STONE]), c.population(), works, _gather_spot("quarry"), no])
		for q in quarries:
			say("K seed=%d %s %s" % [seed_v, clock4(s.tick), q])

	## The rock tiles colonists can walk to from a quarry at (x, y), added to `into`.
	func _rock_mark(into: Dictionary, c, x: int, y: int, rad: int) -> void:
		var reach: PackedByteArray = c._gather_reach("quarry", x, y)
		var w := 2 * rad + 1
		for j in w:
			for i in w:
				if reach[j * w + i] != 1:
					continue
				var t := Vector2i(posmod(x + 1 - rad + i, Defs.WORLD_W), y + 1 - rad + j)
				var tt: int = s.world.tile(t.x, t.y)
				if tt == Defs.Terrain.ROCK or tt == Defs.Terrain.BOULDER:
					into[t] = true

	func _free4() -> Array:
		var out := []
		for aid in s.colony.cit.crew_ids():
			var a = s.colony.agent(int(aid))
			if a != null and HostColony._free_crew(a):
				out.append(int(aid))
		return out

	## After the charter, one line for each trade behind glass and concrete: what the owners who may found one see
	## (sim/econ/entry.gd, as of the last quarter) and what the state does. Reads only.
	func _maker_rows() -> void:
		var c = s.colony
		if c.econ == null or not Charter.chartered(c):
			return
		var e = c.econ
		var m = e.market
		var en = e.entry
		if en.gap.size() < DE.SECTORS.size() or en._in_units.size() < DE.SECTORS.size():
			return
		say("E seed=%d %s gov=%d arrears=%s pool=%d owners=%d hurdle=%d booked=%d no_site=%d born=%d stage=%d stone[off=%d in=%d sold=%d pub=%d] coal[off=%d in=%d sold=%d pub=%d]" % [
			seed_v, clock4(s.tick), e.ledger.bal(DE.ACC_GOV), e.gov.in_arrears(), en._pool, e.ledger.bal(DE.ACC_HH + DE.Cls.OWN),
			en.hurdle, en.booked, en.no_site, en.born, en._st,
			m.supply(DE.good("stone")), m.supply_ema[DE.good("stone")], m.sales_ema[DE.good("stone")], c.econ_stock(R.STONE),
			m.supply(DE.good("coal")), m.supply_ema[DE.good("coal")], m.sales_ema[DE.good("coal")], c.econ_stock(R.COAL)])
		for si in DE.SECTORS.size():
			var kind := String(DE.SECTORS[si].kind)
			if not ["glassworks", "cement_works", "kiln", "quarry"].has(kind):
				continue
			var g: int = DE.good(String(DE.SECTORS[si].out))
			var dem := 0
			for k in DE.CAT_COUNT:
				dem += m.dem_cat[g * DE.CAT_COUNT + k]
			say("F seed=%d %s %s firms=%d building=%d gap=%d roi=%d blocked=%d inputs_for=%d dem=%d short=%d price=%d ref=%d wtp=%d capex=%d wage=%d" % [
				seed_v, clock4(s.tick), kind, e.firms.producers(si), en._build_n[si] if en._build_n.size() > si else -1, en.gap[si], en.roi[si],
				en.blocked[si], en._in_units[si], dem, m.short_bp[g], m.prices[g], m.ref_cost[g], en._wtp[g] if en._wtp.size() > g else -1,
				e.construction.cost_estimate(kind, 1), en._wage_mix(e, si)])

	# --- The late player ---

	## --neutral: the first order after the charter is given `late_by` ticks late, once; all else is played the same.
	func _late_order() -> void:
		late_at = -1
		var n: int = s.pending_count()
		_late_player()
		if late_from > 0:
			if not late_said:
				late_said = true
				say("NEUTRAL seed=%d every look %d ticks late, from day %.4f" % [seed_v, late_by, float(s.tick) / DAY])
		elif s.pending_count() > n:
			say("NEUTRAL seed=%d first order after the charter %d ticks late, at day %.4f" % [seed_v, late_by, float(s.tick) / DAY])
			late_by = 0

	func _think() -> void:
		if late_by > 0 and (int(s.tick) >= late_from if late_from > 0 else s.colony.cit != null and s.colony.cit.chartered):
			late_at = int(s.tick) + late_by
			return
		_late_player()

	func _late_player() -> void:
		var c = s.colony
		if late < 0:
			if c.tech.unlocked("logistics") and logi_at < 0:
				logi_at = s.tick
			if logi_at < 0 or (not first.has("parts") and int(s.tick) - logi_at < LATE_WAIT):
				super._think()
				return
			late = s.tick
			say("MS seed=%d late player from here %s" % [seed_v, clock4(s.tick)])
		_look4()
		_tech4()
		_clean4()
		_staff4()
		_crew4()
		_sign4()
		_outpost4()
		_build4()
		_poles4()
		_upgrade4()

	## True (and the clock set) when `key` may be tried again.
	func _may(key: String, wait: int) -> bool:
		if int(s.tick) < int(wait_till.get(key, 0)):
			return false
		wait_till[key] = int(s.tick) + wait
		return true

	func _look4() -> void:
		var c = s.colony
		pubs = []
		owed4 = Defs.zeros()
		for b in c.buildings:
			if int(b.get("own", 0)) != 0 or b.has("eo"):
				continue
			pubs.append(b)
			if not b.done:
				var cost: Array = Defs.bdef(b.kind).cost
				for r in Defs.RES_COUNT:
					owed4[r] += maxi(0, int(cost[r]) - int(b.delivered[r]))

	func _tech4() -> void:
		var t = s.colony.tech
		for id in (LATE_TECH + HIGH_TECH.slice(4, maxi(raising, farm_to) + 1) if Charter.chartered(s.colony) else EARLY_TECH):
			if not t.unlocked(id) and t.current != id and not t.queue.has(id) and _may("tech " + id, MIN):
				s.enqueue(Commands.research_queue(s.tick, id, "add"))

	## Takes down a site nobody can walk to, a gatherer with nothing left near it and an empty mine. _build4 puts
	## another one up elsewhere.
	func _clean4() -> void:
		var c = s.colony
		for b in pubs:
			if not b.done:
				if c.is_unreachable(b):
					cancelled += 1
					s.enqueue(Commands.cancel(s.tick, b.id))
				continue
			var gone := false
			if Defs.bdef(b.kind).get("deposit", false):
				gone = int(b.get("dep", -1)) >= 0 and c.deposit_left(int(b.dep)) <= 0
			elif int(b.get("dry", 0)) == 1 and not gave_up.has(b.id):
				gave_up[b.id] = true
				gone = _gather_spot(b.kind).x >= 0
			if gone and _may("down %d" % int(b.id), RETRY):
				rebuilt += 1
				s.enqueue(Commands.deconstruct(s.tick, b.id))

	## The + and - on each public building: a full crew while its good is short, nobody once there is plenty.
	func _staff4() -> void:
		var c = s.colony
		var full := {}               # good -> true: somebody is asked to make it
		for b in pubs:
			var cap: int = Levels.crew_max(b)
			if not b.done or cap <= 0:
				continue
			var on: bool = busy4.get(int(b.id), true)
			var out: int = Automation.output_res(c, b)
			if b.kind == "research_hut":
				on = c.tech.current != ""
			elif MARKS.has(out):
				if _have(out) >= int(MARKS[out][1]):
					on = false
				elif _have(out) < int(MARKS[out][0]):
					on = true
				if on:
					full[out] = true
			else:
				on = true            # food and wool: always. Said once, the stage 3 player may have sent the crew away
			if not busy4.has(int(b.id)) or bool(busy4[int(b.id)]) != on:
				busy4[int(b.id)] = on
				s.enqueue({"type": "cit_staff", "tick": int(s.tick), "id": int(b.id), "n": cap if on else 0})
		for r in MARKS:
			if not full.has(r) or _have(r) >= int(MARKS[r][0]):
				tight_at.erase(r)
			elif not tight_at.has(r):
				tight_at[r] = int(s.tick)

	## Works crew on the Government screen: places for the jobs there are, as many as the public food pays.
	func _crew4() -> void:
		var c = s.colony
		if int(s.tick) - crew4_at < S3.CREW_EVERY:
			return
		var cr: Dictionary = UiApi.crew(s)
		if cr.is_empty():
			return
		var slots := int(cr.slots)
		var pay := int(cr.pay)
		var hired := int(cr.hired)
		var food := _pub_food()
		if bool(cr.get("money", false)):
			food = 1 << 20           # wage jobs on: the treasury pays, not the food
		if food < maxi(1, hired) * pay * S3.CREW_LOW_DAYS:
			if hungry_at < 0:
				hungry_at = int(s.tick)
			if int(s.tick) - cut_at < S3.CREW_CUT_WAIT or slots <= S3.CREW_SLOTS_FLOOR:
				return
			cut_at = s.tick
			crew4_at = s.tick
			crew_cuts += 1
			s.enqueue({"type": "cit_crew", "tick": int(s.tick), "slots": maxi(S3.CREW_SLOTS_FLOOR, mini(slots, hired) - 1), "pay": pay})
			return
		hungry_at = -1
		if hired < slots:
			if crew4_open < 0:
				crew4_open = s.tick
			elif int(s.tick) - crew4_open >= S3.CREW_WAIT and pay + S3.CREW_PAY_STEP <= 20 \
					and food >= slots * (pay + S3.CREW_PAY_STEP) * S3.CREW_PAY_DAYS:
				crew4_open = s.tick
				crew4_at = s.tick
				pay_raises += 1
				s.enqueue({"type": "cit_crew", "tick": int(s.tick), "slots": slots, "pay": pay + S3.CREW_PAY_STEP})
			return
		crew4_open = -1
		var need := 0
		for b in pubs:
			if not b.done:
				need += S3.CREW_SITE_HANDS
			elif bool(busy4.get(int(b.id), true)):
				need += Levels.crew_max(b)
		var top: int = mini(int(cr.max), maxi(3, c.population() * 2 / 3))
		if slots >= mini(need, top) or food < (slots + 1) * pay * S3.CREW_PAY_DAYS:
			return
		crew4_at = s.tick
		crew_raises += 1
		s.enqueue({"type": "cit_crew", "tick": int(s.tick), "slots": slots + 1, "pay": pay})

	func _sign4() -> void:
		var c = s.colony
		if Charter.chartered(c) or not Charter.hall_done(c) or not _may("charter", MIN):
			return
		var no: String = Charter.refusal(c)
		said["charter"] = no
		if no == "":
			s.enqueue(CE.charter(s.tick))

	# --- Stone from an outpost (--outpost=1): the player follows the warning ---

	## Once the town is told that rock near home runs low: an outpost at the nearest rock outside, two quarries on its
	## land, and the next one when that rock is gone. _staff4 fills the porters and the crews as any other. An outpost
	## stands on explored land only: while the rock he sees is not, the hero walks there and back home.
	const OUT_SEE := 176         # tiles from home he looks
	const OUT_ROCK := 150        # rock tiles in a square of 30 round an outpost worth building
	var out_on := false
	var out_next := 0
	var out_rows := 0
	var scout := Vector2i(-1, -1)      # where the hero is walking to
	var scout_till := 0                # he gives a target up at this tick
	var scouted: Array = []            # targets he gave up
	var scouts := 0

	func _hero() -> void:
		if scout.x < 0 or s.hero_down > 0:
			super._hero()
			return
		var h: Vector2i = s.hero_tile()
		var home: bool = scout == s.colony.home
		var there: bool = Defs.tile_dist(h, scout) <= 6 if home \
			else int(s.tick) % 30 == 0 and s.placement_error("outpost", scout.x, scout.y) != Outp.E_UNEXPLORED
		if there or int(s.tick) >= scout_till:
			if home:
				scout = Vector2i(-1, -1)
				_move(Vector2i.ZERO)
				return
			if there:
				mark("rock_seen", "at=%s" % scout)
				wait_till.erase("outpost")
			else:
				scouted.append(scout)
			scout = s.colony.home
			scout_till = int(s.tick) + 2 * MIN
		var dx := wrapi(scout.x - h.x, -Defs.WORLD_W / 2, Defs.WORLD_W / 2)
		var dy := scout.y - h.y
		_unstick(Vector2i(signi(dx) if absi(dx) > 1 else 0, signi(dy) if absi(dy) > 1 else 0))

	## The place on outpost b's land with the most rock in a quarry's range (every second tile looked at).
	func _best_quarry(b: Dictionary) -> Vector2i:
		var c = s.colony
		var o: Vector2i = c.center(b)
		var q := int(Defs.bdef("quarry").radius)
		var m := Defs.OUTPOST_R + q
		var w := 2 * m + 1
		var sum := _rock_sum(o, m)
		var v := w + 1
		var spots: Array = []
		for y in range(0, 2 * Defs.OUTPOST_R, 2):
			for x in range(0, 2 * Defs.OUTPOST_R, 2):
				var a := y * v + x
				var n := sum[a + (2 * q + 1) * v + 2 * q + 1] - sum[a + (2 * q + 1) * v] - sum[a + 2 * q + 1] + sum[a]
				if n >= Defs.GATHER_MIN_TILES:
					spots.append([-n, y, x])
		spots.sort()
		for e in spots.slice(0, 300):
			var p := Vector2i(posmod(o.x - Defs.OUTPOST_R + int(e[2]), Defs.WORLD_W), o.y - Defs.OUTPOST_R + int(e[1]))
			if s.placement_error("quarry", p.x, p.y) == "":
				return p
		return c.quarry_place(o, Defs.OUTPOST_R, b)

	## sum[y * v + x] = the rock tiles above and left of (x, y) in the square of m tiles round o (v = 2 * m + 2).
	func _rock_sum(o: Vector2i, m: int) -> PackedInt32Array:
		var w := 2 * m + 1
		var terr: PackedByteArray = s.colony._tile_rect(o.x - m, o.y - m, w, w)
		var v := w + 1
		var sum := PackedInt32Array()
		sum.resize(v * v)
		for y in w:
			var row := 0
			for x in w:
				var tt := terr[y * w + x]
				row += int(tt == Defs.Terrain.ROCK or tt == Defs.Terrain.BOULDER)
				sum[(y + 1) * v + x + 1] = sum[y * v + x + 1] + row
		return sum

	func _outpost4() -> void:
		var c = s.colony
		if not out_on or c.rock.is_empty():
			return
		mark("stone_warned", "store=%d" % _have(R.STONE))
		_out_row()
		if int(s.tick) < out_next:
			return
		out_next = int(s.tick) + MIN
		var ops := 0
		var room := false            # an outpost that is not done yet, or whose quarries still have rock
		for b in pubs:
			if b.kind != "outpost":
				continue
			ops += 1
			if not b.done:
				room = true
				continue
			mark("outpost_done", "id=%d" % int(b.id))
			var live := 0
			for q in pubs:
				if q.kind == "quarry" and int(c.claim_op(q)) == int(b.id):
					live += int(int(q.get("dry", 0)) == 0)
					if q.done:
						mark("outpost_quarry_done", "id=%d" % int(q.id))
			if live < 2 and _may("outq %d" % int(b.id), RETRY):
				var p := _best_quarry(b)
				if p.x >= 0:
					var no: String = s.placement_error("quarry", p.x, p.y)
					said["outpost quarry"] = no
					if no == "":
						s.enqueue(Commands.place(s.tick, "quarry", p.x, p.y))
						live += 1
				else:
					said["outpost quarry"] = "no place on outpost %d" % int(b.id)
			room = room or live > 0
		if room or ops >= Defs.OUTPOST_MAX or not _may("outpost", RETRY):
			return
		var at := _out_spot()
		if at.x < 0:
			return
		mark("outpost_ordered", "at=%s dist=%d store=%d cost=%s" % [at, Defs.tile_dist(c.home, at), _have(R.STONE), c.outpost_cost()])
		s.enqueue(Commands.place(s.tick, "outpost", at.x, at.y))

	## The nearest place the game takes an outpost now with enough rock round it; said[] keeps why the nearest rock is not.
	func _out_spot() -> Vector2i:
		var c = s.colony
		var m := OUT_SEE + 30
		var v := 2 * m + 2
		var sum := _rock_sum(c.home, m)
		var spots: Array = []
		for oy in range(-OUT_SEE, OUT_SEE + 1, 4):
			for ox in range(-OUT_SEE, OUT_SEE + 1, 4):
				if maxi(absi(ox), absi(oy)) <= Defs.COLONY_RADIUS:
					continue
				var a := (oy + m - 30) * v + ox + m - 30
				var n := sum[a + 61 * v + 61] - sum[a + 61 * v] - sum[a + 61] + sum[a]
				if n >= OUT_ROCK:
					spots.append([ox * ox + oy * oy, ox, oy])
		spots.sort()
		var no := {}
		var dark := Vector2i(-1, -1)
		for e in spots:
			var x := posmod(c.home.x + int(e[1]), Defs.WORLD_W)
			var y: int = c.home.y + int(e[2])
			if y < 0 or y >= Defs.WORLD_H:
				continue
			var err: String = s.placement_error("outpost", x, y)
			if err == "":
				return Vector2i(x, y)
			no[err.left(40)] = int(no.get(err.left(40), 0)) + 1
			if dark.x < 0 and err == Outp.E_UNEXPLORED \
					and scouted.all(func(p): return Defs.tile_dist(p, Vector2i(x, y)) > 24):
				dark = Vector2i(x, y)
		if dark.x >= 0 and scout.x < 0:
			scout = dark
			scout_till = int(s.tick) + 2 * MIN
			scouts += 1
		said["outpost"] = "%d spots with rock: %s scouts=%d given up=%d" % [spots.size(), no, scouts, scouted.size()]
		return Vector2i(-1, -1)

	## O row, twice a day: each outpost with its store and porters, each quarry on its land, what the town has.
	func _out_row() -> void:
		if int(s.tick) < out_rows:
			return
		out_rows = int(s.tick) + DAY / 2
		var c = s.colony
		var line := ""
		for b in pubs:
			if b.kind == "outpost":
				line += " op%d[%s d%d stone%d all%d porters%d/%d]" % [int(b.id), "done" if b.done else "site %s" % [b.delivered.slice(0, 2)],
					Defs.tile_dist(c.home, c.center(b)), int(Outp.store_of(c, int(b.id)).get(R.STONE, 0)), c.op_stored(int(b.id)),
					int(b.workers), Levels.crew_max(b)]
			elif b.kind == "quarry" and int(c.claim_op(b)) > 0:
				line += " q%d[%s dry%d tiles%d crew%d/%d]" % [int(b.id), "done" if b.done else "site", int(b.get("dry", 0)),
					c.gather_tiles("quarry", b.x, b.y), int(b.workers), Levels.crew_max(b)]
		say("O seed=%d %s store=%d made=%d people=%d rock=%s%s said=[%s|%s]" % [seed_v, clock4(s.tick), _have(R.STONE),
			int(c.produced[R.STONE]), c.population(), c.rock, line, said.get("outpost", ""), said.get("outpost quarry", "")])

	# --- Building ---

	func _real(name: String) -> String:
		return "mine" if name.begins_with("mine_") else name

	func _dep_of(name: String) -> int:
		return Defs.Deposit.OIL if name == "oil_pump" else Defs.Deposit.COAL if name == "mine_coal" else Defs.Deposit.IRON

	func _count4(name: String) -> int:
		var n := 0
		for b in pubs:
			if b.kind != _real(name):
				continue
			if b.kind == "mine":
				var here := false
				for oy in 2:
					for ox in 2:
						here = here or int(s.world.deposit_at(posmod(int(b.x) + ox, Defs.WORLD_W), int(b.y) + oy)) == _dep_of(name)
				if not here:
					continue
			n += 1
		return n

	## Power a kind draws.
	func _draw4(kind: String, level: int) -> int:
		if Levels.has_levels(kind):
			return Levels.power_use(kind, level)
		return int(Defs.bdef(kind).get("power_use", 0))

	## Power every public machine wants, and what the generators give, those still being built too.
	func _power4() -> Vector2i:
		var q := Vector2i.ZERO
		for b in pubs:
			q.x += _draw4(b.kind, Levels.lv(b))
			if b.kind == "coal_generator":
				q.y += Levels.power_gen(b.kind, Levels.lv(b))
		return q

	## "" and the site is ordered, else why not.
	func _put4(name: String) -> String:
		var c = s.colony
		var kind := _real(name)
		if not c.tech.kind_unlocked(kind):
			return "locked"
		if not Defs.has_kind(kind):          # its research is done and the build menu has no such building
			return "not in the build menu"
		if int(s.tick) < int(wait_till.get("spot " + name, 0)):
			return "no place"
		var cost: Array = Defs.bdef(kind).cost
		# Companies make these, and they start when the town asks: the site is what asks.
		var asks: bool = PLANTS.has(kind)
		for r in Defs.RES_COUNT:
			if asks and r in [R.GLASS, R.CONCRETE, R.BRICKS]:
				continue
			if int(cost[r]) > 0 and _have(r) - int(owed4[r]) < mini(int(cost[r]), 20):
				return "short of %s" % Defs.RES_NAMES[r]
		var p := _place_for(name, kind)
		if p.x < 0:
			wait_till["spot " + name] = int(s.tick) + RETRY
			said["place " + name] = "no free place"
			return "no place"
		s.enqueue(Commands.place(s.tick, kind, p.x, p.y))
		for r in Defs.RES_COUNT:
			owed4[r] += int(cost[r])
		return ""

	func _place_for(name: String, kind: String) -> Vector2i:
		var d := Defs.bdef(kind)
		if d.get("deposit", false):
			return _dep_spot(kind, _dep_of(name))
		if d.has("gather"):
			return _gather_spot(kind)
		var near: Vector2i = s.colony.home
		if _draw4(kind, 1) > 0 or kind == "coal_generator":
			for b in pubs:
				if b.kind == "coal_generator":
					near = Vector2i(b.x, b.y)
					break
		return _spot3(kind, near)

	## The stage 3 player's _mine_spot for any kind that stands on a deposit.
	func _dep_spot(kind: String, dep: int) -> Vector2i:
		var c = s.colony
		var rad: int = Defs.COLONY_RADIUS
		var tiles: Array = []
		for d in s.world.deposits_in_rect(c.home.x - rad, c.home.y - rad, 2 * rad + 1, 2 * rad + 1):
			if int(d.kind) == dep and c.deposit_left(int(d.id)) > 0:
				tiles.append_array(d.tiles)
		tiles.sort_custom(func(a, b): return Defs.tile_dist(c.home, a) < Defs.tile_dist(c.home, b))
		for p in tiles:
			for oy in [0, -1]:
				for ox in [0, -1]:
					var x := posmod(int(p.x) + ox, Defs.WORLD_W)
					var y: int = int(p.y) + oy
					if s.placement_error(kind, x, y) == "":
						return Vector2i(x, y)
		return Vector2i(-1, -1)

	func _open4(kind := "") -> int:
		var n := 0
		for b in pubs:
			n += int(not b.done and b.kind != "power_pole" and (kind == "" or b.kind == kind))
		return n

	func _build4() -> void:
		var c = s.colony
		wish_now = ""
		# Room first: a full storage stops everything.
		if c.room_for(R.LOGS) < ROOM_MIN and _open4("storage") + _open4("warehouse") == 0:
			if _put4("warehouse") == "" or _put4("storage") == "":
				return
			wish_now = "storage"
		if _open4() >= SITES_MAX:
			wish_now += " sites open"
			return
		var spare: int = int(c.cit_host.newcomer_beds()) if beds_new and c.cit_host != null else c.housing_capacity() - int(c.population())
		if spare < 3 and _open4("house") == 0 and _put4("house") == "":
			return
		if hungry_at >= 0 and int(s.tick) - hungry_at > TIGHT:
			for kind in FOOD_KINDS:
				if _count4(kind) < FOOD_KINDS_MAX and _open4(kind) == 0 and _put4(kind) == "":
					hungry_at = int(s.tick)
					return
		for w in WISH:
			var name: String = w[0]
			if _count4(name) >= int(w[1]):
				continue
			var q := _power4()
			if q.y < q.x + _draw4(_real(name), 1) and name != "coal_generator":
				if _more_power():
					return
			var no := _put4(name)
			if no == "":
				return
			if no != "locked":
				wish_now += " %s: %s;" % [name, no]
		var pq := _power4()
		if pq.y < pq.x and _more_power():
			return
		for r in MARKS:
			if tight_at.has(r) and int(s.tick) - int(tight_at[r]) > TIGHT:
				var maker: String = MARKS[r][2]
				if _count4(maker) < int(MARKS[r][3]) and _put4(maker) == "":
					tight_at.clear()
					return

	func _more_power() -> bool:
		return _count4("coal_generator") < 6 and _open4("coal_generator") == 0 and _put4("coal_generator") == ""

	## One more pole toward a machine or generator that has none in reach, from the nearest pole there is.
	func _poles4() -> void:
		var c = s.colony
		if not c.tech.kind_unlocked("power_pole") or _have(R.LOGS) < 2 or _have(R.IRON) < 1:
			return
		var reach: int = Power.reach_range(c)
		var poles: Array = []
		for b in pubs:
			if b.kind == "power_pole":
				poles.append(Vector2i(b.x, b.y))
		for b in pubs:
			if b.kind != "coal_generator" and _draw4(b.kind, Levels.lv(b)) <= 0:
				continue
			var near := Vector2i(-1, -1)
			var nd := 1 << 30
			for p: Vector2i in poles:
				var pd: int = _foot_dist(p, b)
				if pd < nd:
					nd = pd
					near = p
			if nd <= reach:
				continue
			if near.x < 0:
				near = Vector2i(b.x, b.y)
				nd = 1 << 30
			var best := Vector2i(-1, -1)
			for oy in range(-Defs.POLE_LINK, Defs.POLE_LINK + 1):
				for ox in range(-Defs.POLE_LINK, Defs.POLE_LINK + 1):
					var p := Vector2i(posmod(near.x + ox, Defs.WORLD_W), near.y + oy)
					var pd: int = _foot_dist(p, b)
					if pd < nd and s.placement_error("power_pole", p.x, p.y) == "":
						nd = pd
						best = p
			if best.x < 0:
				said["pole"] = "no place toward %s" % b.kind
				continue
			s.enqueue(Commands.place(s.tick, "power_pole", best.x, best.y))
			return

	## One bigger building at a time: power when it is short, then the research huts to a Laboratory, then what is short.
	func _upgrade4() -> void:
		var c = s.colony
		var kinds: Array = []
		var q := _power4()
		if q.y < q.x + 20:
			kinds.append("coal_generator")
		kinds.append("research_hut")
		for r in MARKS:
			if tight_at.has(r):
				kinds.append(_real(MARKS[r][2]))
		for b in pubs:
			if b.has("up") and not (int(b.up) >= 3):
				return
		if _farms4():
			return
		if _raise4():
			return
		for kind in kinds:
			for b in pubs:
				if b.kind != kind or not b.done or (kind == "research_hut" and Levels.lv(b) >= 3):
					continue
				var to_lv: int = Levels.lv(b) + 1
				if Levels.can_upgrade(c, b, to_lv) != "":
					continue
				var cost: Array = Levels.upgrade_cost(kind, to_lv - 1, to_lv)
				var ok := true
				for r in Defs.RES_COUNT:
					ok = ok and _have(r) - int(owed4[r]) >= (int(cost[r]) + 1) / 2
				if ok and _may("up %d" % int(b.id), MIN):
					s.enqueue(Commands.upgrade(s.tick, b.id, to_lv))
					return

	## Lane farm-levels: the town's farms go up to --farms, one at a time, with half the goods in store. True when ordered now.
	func _farms4() -> bool:
		for b in pubs:
			var to_lv: int = Levels.lv(b) + 1
			if b.kind != "farm" or not b.done or to_lv > farm_to or Levels.can_upgrade(s.colony, b, to_lv) != "":
				continue
			var cost: Array = Levels.upgrade_cost("farm", to_lv - 1, to_lv)
			var ok := true
			for r in Defs.RES_COUNT:
				ok = ok and _have(r) >= (int(cost[r]) + 1) / 2
			if ok and _may("up %d" % int(b.id), MIN):
				s.enqueue(Commands.upgrade(s.tick, b.id, to_lv))
				mark("farm%d_ordered" % to_lv, "farm%d" % int(b.id))
				return true
		return false

	## With bricks known, a public building of level 2 is ordered to level 3 (then on, up to --raise), whatever is in the
	## store. One at a time. True when it was ordered now.
	func _raise4() -> bool:
		var c = s.colony
		if not Charter.chartered(c) or not c.tech.unlocked("brickmaking"):
			return false
		for b in pubs:
			if b.has("up"):
				return false
		for to_lv in range(raising, 2, -1):
			for kind in ["research_hut", "sawmill", "mason", "quarry"]:
				for b in pubs:
					if b.kind == kind and b.done and Levels.lv(b) == to_lv - 1 and Levels.can_upgrade(c, b, to_lv) == "" and _may("raise %d" % int(b.id), MIN):
						s.enqueue(Commands.upgrade(s.tick, b.id, to_lv))
						mark("raise%d_ordered" % to_lv, "%s%d" % [kind, int(b.id)])
						return true
		return false

	## Finished buildings by level, the town's and everybody's, and the orders still open.
	func levels() -> String:
		var mine := [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
		var all := mine.duplicate()
		var wait := 0
		for b in s.colony.buildings:
			var own: bool = int(b.get("own", 0)) == 0 and not b.has("eo")
			if b.done:
				all[mini(Levels.lv(b), 9)] += 1
				mine[mini(Levels.lv(b), 9)] += int(own)
			wait += int(own and b.has("up") and int(b.up) >= 3)
		return "lv3=%d lv4=%d lv5=%d waiting=%d all_lv3=%d all_lv4=%d all_lv5=%d" % [mine[3], mine[4], mine[5], wait, all[3], all[4], all[5]]


func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return a.substr(name.length() + 3)
	return def

func _initialize() -> void:
	var names := {"peaceful": Defs.Difficulty.PEACEFUL, "chill": Defs.Difficulty.CHILL, "hard": Defs.Difficulty.HARD}
	var diff := _arg("diff", "chill")
	if not names.has(diff):
		print("TOWN3 end=bad-arguments BAD")
		quit(1)
		return
	var sd := int(_arg("seed", "1"))
	var p := TownPlayer.new(sd, names[diff])
	p.raising = clampi(int(_arg("raise", "3")), 3, 5)
	p.farm_to = clampi(int(_arg("farms", "0")), 0, 5)
	p.stuck_min = maxi(5, int(_arg("stuck", "40")))
	p.trace_min = maxi(5, int(_arg("trace", "60")))
	p.late_by = clampi(int(_arg("neutral", "0")), 0, TB.THINK_TICKS - 1)
	p.late_from = int(clampf(float(_arg("late-from", "0")), 0.0, 200.0) * DAY)
	p.rock_on = _arg("rock", "0") == "1"
	p.out_on = _arg("outpost", "0") == "1"
	p.beds_new = _arg("beds", "all") == "newcomer"
	p.births_days = clampi(int(_arg("births", "0")), 0, 100)
	if p.births_days > 0:
		p.noted = NotedFamilies.new()
		p.noted.take(p.s)
	p.crewlog = maxi(0, int(_arg("crewlog", "0")))
	p.closed_on = _arg("closed", "0") == "1"
	p.power_on = _arg("power", "0") == "1"
	p.coal_keep = maxi(0, int(_arg("coalkeep", "0")))
	var end := p.play_chain(clampf(float(_arg("days", "40")), 0.1, 200.0), clampi(int(_arg("wall", "9000")), 10, 20000))
	p._row()
	if p.births_days > 0:
		p._births_row(p.s.tick)
	if p.power_on:
		p.power_total()
	p.rock_next = 0
	p._rock_rows()
	if p.closed_on:
		p._closed_rows()
	p.say("HASH seed=%d day=%.1f hash=%d" % [sd, float(p.s.tick) / DAY, p.s.state_hash()])
	if _arg("save", "") != "":
		var f := FileAccess.open(_arg("save", ""), FileAccess.WRITE)
		f.store_string(load("res://sim/save_system.gd").to_json(p.s, 1))
		f.close()
	p.say("END seed=%d %s why=%s" % [sd, end, p._why4()])
	print("TOWN3 seed=%d end=%s %s real=%ds people=%d dead=%d broke=%d stuck=%d %s ms=[%s] %s" % [sd, end, p.clock4(p.s.tick),
		Time.get_ticks_msec() / 1000, p.s.colony.population(), p.deaths, p.broke, p.stuck_n, p.levels(),
		",".join(p.ms_rows), "OK" if p.ms.has("level3") else "BAD"])
	quit()

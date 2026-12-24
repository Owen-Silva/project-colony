extends SceneTree
## Lane space-open, item 6: one whole played game from a new world to a town on another planet, and how long it takes.
## A scripted player sends the same commands the buttons send (place, upgrade, the crew's + and -, research, the
## charter, the rocket, the ship). No goods are given and nothing is unlocked for him. The world is made as game/main.gd
## makes it: citizens on, wage jobs off, the game's own land, the easy difficulty of the title page.
##   - Until Logistics and the first part it is the stage 3 player of tests/test_stage3_pacing.gd, unchanged.
##   - From then on it is ChainPlayer here: Town Hall, charter, the late research, the works, the pad, the rocket,
##     a ship with settlers, a shelter and food there, then 3 days alive.
## Lines: MS = a milestone (the game day, and the minutes a player at 1x has waited), T = a row every --trace minutes,
## STUCK = nothing new for --stuck minutes, with why (the run goes on until --give_up). The last line is judged:
##   CHAIN seed=1 cost=100 planet=.. end=.. day=.. min=.. stuck=.. ms=[..] OK|BAD     (OK = it got to --until)
## Every run ends: at --days game days, --wall real seconds, --give_up stuck minutes, or 2 MB of its own lines.
## godot --headless --path . -s tools/qa/space_chain.gd -- --seed=1 [--until=charter|pad|launch|town] [--days=40]
##   [--cost=100|60|40: what Space alloys, Rocketry and Space flight cost, in percent. Only in this tool]
##   [--planet=lava|barren|...: the first planet of that kind near home] [--diff=chill|hard|peaceful]
##   [--stuck=40] [--give_up=200] [--wall=9000] [--trace=60]
##   [--space=0: a town that never goes for space] [--raise=1: he orders level 3 without having the bricks]
##   [--crewlog=50: from day 50 one C and one P line a day about the works crew, see _crew_day. Reads only]
##   HASH = the state at the end: two runs that played the same game give the same number.
##   --list=20 = no game: the kinds of planets near home for seeds 1 to 20, to choose a seed for --planet
## Cloud: tools/qa/cloud_space_chain.sh.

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
const CE = preload("res://sim/econ/commands_econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Universe = preload("res://sim/space/universe.gd")
const Galaxy = preload("res://sim/space/galaxy.gd")
const Pad = preload("res://sim/space/pad.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const TB = preload("res://tests/test_balance.gd")
const S3 = preload("res://tests/test_stage3_pacing.gd")
const R = Defs.Res

const MIN := 1800                       # ticks in a minute at 1x
const DAY := 18000
const LOG_MAX := 2000000                # bytes of own lines
const LATE_WAIT := 30 * MIN             # no part this long after Logistics: the late player takes over anyway
const RETRY := 5 * MIN                  # a kind with no free place is looked at again this much later
const TIGHT := 6 * MIN                  # a good this long under its low mark: one more place that makes it
const SITES_MAX := 2                    # public sites open at once (no poles, and see _busy4)
const WORKS_GOODS := [R.BRICKS, R.CONCRETE, R.GLASS, R.ELECTRONICS, R.ALLOY]
const ROOM_MIN := 150                   # another storage under this much free room
const ALIVE := 3 * DAY
const UNTIL := {"charter": "charter", "pad": "pad", "launch": "launch", "town": "alive"}

const EARLY_TECH := ["civics", "brickmaking"]
const LATE_TECH := ["brickmaking", "blast_furnace", "steelmaking", "cement", "glassmaking", "electronics", "oil",
	"combustion", "aviation", "space_alloys", "rocketry", "space_flight"]
const LATE_FIVE := ["electronics", "aviation", "space_alloys", "rocketry", "space_flight"]

## What stands in the end at the least, in the order he builds it. mine_iron and mine_coal are both a mine.
const WISH := [["woodcutter", 1], ["quarry", 1], ["sawmill", 1], ["mason", 1], ["forager", 1], ["farm", 1],
	["weaver", 1], ["research_hut", 1], ["mine_coal", 1], ["mine_iron", 1], ["smelter", 1], ["coal_generator", 1],
	["machine_shop", 1], ["town_hall", 1], ["research_hut", 2], ["sawmill", 2], ["woodcutter", 2], ["kiln", 1],
	["research_hut", 3], ["mine_coal", 2], ["steel_mill", 1], ["cement_works", 1], ["glassworks", 1],
	["electronics_plant", 1], ["oil_pump", 1], ["refinery", 1], ["engine_works", 1], ["alloy_foundry", 1],
	["launch_pad", 1]]

## good -> [take a crew back under this, send the crew away over this, the kind that makes it, how many at most].
## In the order a chain starves: the first one short is the cause.
const MARKS := {R.LOGS: [80, 200, "woodcutter", 5], R.STONE: [60, 180, "quarry", 4], R.COAL: [60, 200, "mine_coal", 5],
	R.IRON_ORE: [30, 100, "mine_iron", 4], R.PLANKS: [120, 260, "sawmill", 4], R.CUT_STONE: [40, 120, "mason", 3],
	R.IRON: [40, 120, "smelter", 3], R.PARTS: [20, 60, "machine_shop", 2], R.CLOTH: [20, 60, "weaver", 2],
	R.BRICKS: [40, 120, "kiln", 2], R.STEEL: [60, 140, "steel_mill", 3], R.CONCRETE: [60, 160, "cement_works", 2],
	R.GLASS: [20, 60, "glassworks", 2], R.OIL: [20, 80, "oil_pump", 2], R.FUEL: [30, 90, "refinery", 2],
	R.ELECTRONICS: [30, 70, "electronics_plant", 2], R.ENGINE: [4, 10, "engine_works", 2],
	R.ALLOY: [20, 50, "alloy_foundry", 2]}
const FOOD_KINDS := ["farm", "forager"]
const FOOD_KINDS_MAX := 4
const NO_SPACE := ["electronics_plant", "oil_pump", "refinery", "engine_works", "alloy_foundry", "launch_pad"]
const FREE_MIN := 8                     # --post=1: this many of the crew stay free for the sites
const PACK := [[R.LOGS, 80], [R.STONE, 20], [R.PLANKS, 30], [R.FOOD, 100]]
const SETTLERS := 4
const AWAY_PLAN := ["shelter", "forager", "campfire", "shelter", "farm", "woodcutter"]


## The research tree with cheaper rocket research, to measure what another price would mean. Never in the game.
class CheapTech extends Tech:
	var pct := 100

	func cost(id: String) -> int:
		var n: int = super.cost(id)
		return n * pct / 100 if id in ["space_alloys", "rocketry", "space_flight"] else n


class ChainPlayer extends S3.S3Player:
	var u = null
	var cost_pct := 100
	var want_kind := ""
	var posting := false         # --post=1: he presses Add crew at a short good's empty building (the panel's button)
	var no_space := false        # --space=0: a town that never goes for space
	var raising := false         # --raise=1: he orders a level 3 without having the bricks for it, as a real player can
	var posted := 0
	var seen_ent := 0            # founding rows: the quarter's entrants, trades and money at the last step
	var seen_st := 0
	var seen_pool := 0
	var seen_ch := PackedInt64Array()
	var broke := 0               # companies gone bankrupt since the charter
	var broke_st := {}           # company -> true while it is being wound up
	var until := "alive"
	var trace_min := 60
	var stuck_min := 40
	var give_min := 200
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
	var to := -1                 # the planet he flies to
	var spots: Array = []
	var spot_i := 0
	var land_tick := -1
	var away_i := 0
	var away_at := {}            # AWAY_PLAN index -> true once placed
	var crewlog := -1            # --crewlog: the first day of the crew's lines, -1 = none
	var cl_prev := {}            # crew member -> true at the last step
	var cl_old := {}             # crew member -> true once old
	var cl_places := 0
	var cl_n := {}               # what happened to the crew since the last C line

	func _init(sd: int, diff: int, pct: int) -> void:
		super(sd, diff)
		Colony.prof_on = false
		Sim.prof_on = false
		cost_pct = pct
		var cw: bool = Sim.citizens_new_worlds
		var jw: bool = HostColony.jobs_new_worlds
		Sim.citizens_new_worlds = true
		HostColony.jobs_new_worlds = false
		s = Sim.new()
		s.new_game(sd & 0x7fffffff, -1, -1, Sim.GEN_GAME)
		Sim.citizens_new_worlds = cw
		HostColony.jobs_new_worlds = jw
		s.enqueue(Commands.set_difficulty(0, diff))
		if pct != 100:
			var old = s.colony.tech
			var t := CheapTech.new()
			t.pct = pct
			for k in ["done", "current", "points", "queue", "_idx", "jobs_on", "levels_on", "chartered", "_lv0", "sandbox"]:
				t.set(k, old.get(k))
			s.colony.tech = t
		_pop = s.colony.population()
		u = Universe.around(s)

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
		say("MS seed=%d cost=%d %-14s %s real=%ds people=%d %s" % [seed_v, cost_pct, id, clock4(s.tick),
			Time.get_ticks_msec() / 1000, s.colony.population(), more])

	## Plays until the milestone, or a limit. Returns why it ended.
	func play_chain(days: float, wall_s: int) -> String:
		var last_tick := int(days * DAY)
		while int(s.tick) < last_tick:
			var t: int = s.tick
			if t % TB.THINK_TICKS == 0:
				_think()
				_marks()
				if ms.has(until):
					return "done"
				if t > 0 and s.colony.population() <= 0:     # the landing party comes ashore on the first step
					return "dead"
				if out_bytes > LOG_MAX:
					return "log"
				if Time.get_ticks_msec() > wall_s * 1000:
					return "wall"
				if _stalled():
					return "stuck"
				if t % (trace_min * MIN) == 0:
					_row()
			Pathfind.fail_log.clear()
			if u.where(0) == Universe.HOME:
				_hero()
			var pop0: int = s.colony.population()
			u.step()
			_foundings()
			if crewlog >= 0:
				_crew_watch()
			deaths += maxi(0, pop0 - int(s.colony.population()))
			_note()
			if t % 64 == 0:
				_hear()
		return "days"

	func _hear() -> void:
		for e in s.events:
			var line := str(e).left(110)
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
		for id in ["logistics", "civics", "brickmaking", "steelmaking", "glassmaking", "cement"] + LATE_FIVE:
			if c.tech.unlocked(id):
				mark(id)
		if Charter.hall_done(c):
			mark("town_hall")
		if Charter.chartered(c):
			mark("charter")
		for e in [[R.BRICKS, "first_brick"], [R.CONCRETE, "first_concrete"], [R.GLASS, "first_glass"],
				[R.STEEL, "first_steel"], [R.ELECTRONICS, "first_electro"], [R.ALLOY, "first_alloy"], [R.ENGINE, "first_engine"]]:
			if int(c.produced[e[0]]) > 0:
				mark(e[1])
		for b in pubs:
			if b.done and Levels.lv(b) >= 3:
				mark("level3")
			if Defs.is_town_plant(b.kind):
				mark("%s_%s" % [b.kind, "built" if b.done else "placed"])
				if b.done:
					mark("%s_placed" % b.kind)
			elif b.kind == Pad.KIND:
				mark("pad_placed")
		var want: PackedInt64Array = c.econ_works_want()
		for e in [[R.GLASS, "glass"], [R.CONCRETE, "concrete"], [R.BRICKS, "bricks"]]:
			if not want.is_empty() and want[e[0]] > 0:
				mark(e[1] + "_asked", "the town wants %d" % want[e[0]])
			if _have(e[0]) > 0:
				mark(e[1] + "_here")
		for b in _pads():
			mark("pad")
			if b.has("rk"):
				mark("rocket_begun")
			if Pad.state(b) == Pad.READY:
				mark("rocket")

	## His finished launch pads (Pad.of gives their ids).
	func _pads() -> Array:
		return Pad.of(s, 0).map(func(id): return s.colony.building(int(id)))

	## True once nothing new has happened for give_min. Every stuck_min of it prints one STUCK line with why.
	func _stalled() -> bool:
		var c = s.colony
		var sig := "%d %d" % [ms.size(), c.tech.done.size()]
		var pts := 0
		for id in LATE_TECH + EARLY_TECH:
			pts += int(c.tech.points.get(id, 0))
		sig += " %d" % (pts / 50)
		for b in c.buildings:
			if int(b.get("own", 0)) == 0 and b.done:
				sig += " %s%d" % [b.kind, Levels.lv(b)]
				if b.has("rk"):
					sig += "r%d.%d" % [int(b.rk.s), int(b.rk.n)]
		if sig != moved_sig:
			moved_sig = sig
			moved_at = s.tick
			told_stuck = -1
			return false
		var for_min := (int(s.tick) - moved_at) / MIN
		if for_min >= stuck_min and for_min / stuck_min != told_stuck:
			told_stuck = for_min / stuck_min
			stuck_n += 1
			say("STUCK seed=%d cost=%d %s for=%dmin why=%s" % [seed_v, cost_pct, clock4(s.tick), for_min, _why4()])
		return for_min >= give_min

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

	func _row() -> void:
		var c = s.colony
		var cr: Dictionary = UiApi.crew(s)
		say("T seed=%d cost=%d %s real=%ds people=%d dead=%d crew=%s/%s hunger=%d tech=%s want[%s] %s" % [seed_v, cost_pct,
			clock4(s.tick), Time.get_ticks_msec() / 1000, c.population(), deaths, cr.get("hired", "?"), cr.get("slots", "?"), c.hunger,
			c.tech.current, wish_now, _stock_line()])
		_site_row()
		_maker_rows()
		_town_rows()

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

	## --crewlog: who came to the crew and who left it in this step, and why. Reads only.
	func _crew_watch() -> void:
		var c = s.colony
		var places := int(c.cit.crew_places())
		var now := {}
		for aid in c.cit.crew_ids():
			now[int(aid)] = true
			if not cl_prev.has(int(aid)):
				_cl("came")
		for aid in cl_prev:
			if now.has(aid):
				continue
			var a = c.agent(int(aid))
			if a == null:
				_cl("gone_old" if cl_old.has(aid) else "gone")
			elif int(a.b) != 0:
				var b = c.building(int(a.b))
				_cl("company" if b != null and b.has("eo") else ("family" if b != null and int(b.get("own", 0)) != 0 else "post"))
			elif places < cl_places:
				_cl("cut")
			else:
				_cl("job%d" % int(a.get("job", 0)))
		cl_prev = now
		cl_places = places
		if int(s.tick) % DAY == 0:
			cl_old.clear()
			for aid in now:
				if int(c.agent(aid).get("ls", 0)) == HostColony.Families.ELDER:
					cl_old[aid] = true
			if int(s.tick) >= crewlog * DAY:
				_crew_day()
			cl_n.clear()

	func _cl(k: String) -> void:
		cl_n[k] = int(cl_n.get(k, 0)) + 1

	## C = places, crew, how many came and left since yesterday and why, what every grown-up does (idle: the test the
	## companies and the crew hire by), food, pay and wages. P = the hands at each public building, h = held under full.
	func _crew_day() -> void:
		var c = s.colony
		var crew: int = c.cit.crew_ids().size()
		var g := {}
		for a in c.agents:
			var k := "other"
			if not HostColony.Families.can_work(a):
				k = "child"
			elif int(a.get("gov", 0)) == 1:
				k = "crew"
			elif a.has("fcv"):
				k = "vessel"
			elif int(a.b) != 0:
				var ab = c.building(int(a.b))
				k = "company" if ab != null and ab.has("eo") else "building"
			elif int(a.get("hh", 0)) <= 0:
				k = "no_family"
			elif a.get("down", false):
				k = "down"
			elif HostColony._firm_idle(a):
				k = "idle"
				if int(a.get("hg", 0)) == 1:
					g["idle_gathers"] = int(g.get("idle_gathers", 0)) + 1
			g[k] = int(g.get(k, 0)) + 1
		var why := "nobody idle"
		if int(g.get("idle", 0)) > 0:
			why = "places full" if crew >= int(c.cit.crew_places()) else "places open and nobody hired them"
		var wages: Array = []
		for k in DE.WORK_CLS:
			wages.append(int(c.econ.labor.wage(k)) if c.econ != null else 0)
		say("C seed=%d %s places=%d crew=%d old=%d moves%s grown%s idle_why=[%s] food=%d pay=%d set=%s wage%s state=%d jobless=%d" % [
			seed_v, clock4(s.tick), c.cit.crew_places(), crew, cl_old.size(), str(cl_n), str(g), why, _pub_food(),
			c.cit.gov.crew_pay, str(c.cit.gov.crew_set), str(wages),
			int(c.econ.ledger.bal(DE.ACC_GOV)) if c.econ != null else 0,
			int(c.econ.indicator(DE.Ind.U_BP)) if c.econ != null else -1])
		var rows := ""
		for b in c.buildings:
			var cap := Levels.crew_max(b)
			if b.done and cap > 0 and HostColony._state_staffs(b):
				rows += " %s%d=%d/%d%s" % [b.kind, int(b.id), int(b.workers), cap, "h" if c.cit_host.held.has(int(b.id)) else ""]
		say("P seed=%d %s free=%d keep=%d%s" % [seed_v, clock4(s.tick), _free4().size(), c.cit_host.staff_keep(), rows])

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
				if en._chosen[si] > 0 or en.blocked[si] != 0 or not s.colony.econ_may_found(kind):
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
		say("Q seed=%d %s free=%d keep=%d posted=%d stone=%d%s" % [seed_v, clock4(s.tick), _free4().size(), c.cit_host.staff_keep(),
			posted, _have(R.STONE), rows])

	func _free4() -> Array:
		var out := []
		for aid in s.colony.cit.crew_ids():
			var a = s.colony.agent(int(aid))
			if a != null and HostColony._free_crew(a):
				out.append(int(aid))
		return out

	## --post=1: Add crew on the panel of each public building whose good is short, while more than FREE_MIN stand free.
	func _post4() -> void:
		var free := _free4()
		for b in pubs:
			if not b.done or not bool(busy4.get(int(b.id), false)):
				continue
			var out: int = Automation.output_res(s.colony, b)
			if not MARKS.has(out) or _have(out) >= int(MARKS[out][0]) or int(b.workers) >= Levels.crew_max(b):
				continue
			if free.size() <= FREE_MIN:
				return
			posted += 1
			s.enqueue({"type": "cit_post", "tick": int(s.tick), "aid": int(free.pop_back()), "bid": int(b.id), "any": true})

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

	func _think() -> void:
		var c = s.colony
		if late < 0:
			if c.tech.unlocked("logistics") and logi_at < 0:
				logi_at = s.tick
			if logi_at < 0 or (not first.has("parts") and int(s.tick) - logi_at < LATE_WAIT):
				super._think()
				return
			late = s.tick
			say("MS seed=%d cost=%d late player from here %s" % [seed_v, cost_pct, clock4(s.tick)])
		_look4()
		_tech4()
		_clean4()
		_staff4()
		if posting:
			_post4()
		_crew4()
		_sign4()
		_build4()
		_poles4()
		_upgrade4()
		_fly4()
		_away4()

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
		for id in (LATE_TECH if Charter.chartered(s.colony) else EARLY_TECH):
			if no_space and id in LATE_FIVE:
				continue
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
			if b.kind == Pad.KIND:
				on = Pad.busy(b)
			elif b.kind == "research_hut":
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

	## Power a kind draws. The oil pump, the refinery, the engine works and the launch pad have no levels: their own row.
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
		var asks: bool = Defs.is_town_plant(kind) or kind == Pad.KIND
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

	## Public sites that hold a place under SITES_MAX: not those that wait only for goods of the town's works while the
	## store has none. No crew can help such a site, and the kiln or cement works that would is itself a new site.
	func _busy4() -> int:
		var n := 0
		for b in pubs:
			if b.done or b.kind == "power_pole":
				continue
			var cost: Array = Defs.cost_of(b)
			var waits := false
			var busy := false
			for r in Defs.RES_COUNT:
				if int(b.delivered[r]) >= int(cost[r]):
					continue
				if r in WORKS_GOODS and int(b.incoming[r]) == 0 and _have(r) == 0:
					waits = true
				else:
					busy = true
			n += int(busy or not waits)
		return n

	func _build4() -> void:
		var c = s.colony
		wish_now = ""
		# Room first: a full storage stops everything.
		if c.room_for(R.LOGS) < ROOM_MIN and _open4("storage") + _open4("warehouse") == 0:
			if _put4("warehouse") == "" or _put4("storage") == "":
				return
			wish_now = "storage"
		if _busy4() >= SITES_MAX:
			wish_now += " sites open"
			return
		if c.housing_capacity() - int(c.population()) < 3 and _open4("house") == 0 and _put4("house") == "":
			return
		if hungry_at >= 0 and int(s.tick) - hungry_at > TIGHT:
			for kind in FOOD_KINDS:
				if _count4(kind) < FOOD_KINDS_MAX and _open4(kind) == 0 and _put4(kind) == "":
					hungry_at = int(s.tick)
					return
		for w in WISH:
			var name: String = w[0]
			if no_space and name in NO_SPACE:
				continue
			if _count4(name) >= int(w[1]):
				continue
			if name == Pad.KIND and not c.tech.unlocked(Pad.TECH):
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
				if Defs.is_town_plant(maker) and _open4(maker) > 0:      # the first one still waits: a second would too
					continue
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
			if b.has("up") and not (raising and int(b.up) == 3):
				return
		if raising and _raise4():
			return
		for kind in kinds:
			for b in pubs:
				if b.kind != kind or not b.done or (kind == "research_hut" and Levels.lv(b) >= 3):
					continue
				var to_lv: int = Levels.lv(b) + 1
				if Levels.can_upgrade(c, b, to_lv) != "":
					continue
				var cost: Array = Levels.upgrade_cost(kind, to_lv - 1, to_lv)
				var ok := int(cost[R.ELECTRONICS]) == 0 and int(cost[R.ALLOY]) == 0   # those are for the rocket
				for r in Defs.RES_COUNT:
					ok = ok and _have(r) - int(owed4[r]) >= (int(cost[r]) + 1) / 2
				if ok and _may("up %d" % int(b.id), MIN):
					s.enqueue(Commands.upgrade(s.tick, b.id, to_lv))
					return

	## --raise=1: with bricks known, a public building of level 2 is ordered to level 3, whatever is in the store. One
	## at a time. True when it was ordered now.
	func _raise4() -> bool:
		var c = s.colony
		if not Charter.chartered(c) or not c.tech.unlocked("brickmaking"):
			return false
		for b in pubs:
			if b.has("up"):
				return false
		for kind in ["research_hut", "sawmill", "mason", "quarry"]:
			for b in pubs:
				if b.kind == kind and b.done and Levels.lv(b) == 2 and Levels.can_upgrade(c, b, 3) == "" and _may("raise %d" % int(b.id), MIN):
					s.enqueue(Commands.upgrade(s.tick, b.id, 3))
					mark("raise_ordered", "%s%d" % [kind, int(b.id)])
					return true
		return false

	# --- The flight ---

	func _pick_planet() -> void:
		var gal = u.gal()
		var other := -1
		for id in gal.body_ids(Galaxy.system_of(Universe.HOME)):
			var row: Dictionary = gal.body(id)
			if id == Universe.HOME or not row.landable:
				continue
			if want_kind == "" or Galaxy.Kind.keys()[int(row.kind)] == want_kind:
				spots = u.good_spots(id, 0)
				if not spots.is_empty():
					to = id
					break
			elif other < 0:
				other = id
		if to < 0 and other >= 0:
			say("NOTE seed=%d no %s planet to land on near home, another one instead" % [seed_v, want_kind])
			spots = u.good_spots(other, 0)
			to = other if not spots.is_empty() else -1
		said["planet"] = "" if to >= 0 else "no planet with a place to land"

	func _fly4() -> void:
		if to >= 0 and u.where(0) == to:
			return
		# A loaded ship standing on its pad: he is aboard already.
		for row in u.ships(0):
			if int(row.phase) == Universe.Ships.Ph.LOADING and int(row.from) == Universe.HOME:
				if to < 0 or not _may("launch", MIN):
					return
				var no: String = u.why_launch(0, int(row.pad), to)
				said["launch"] = no
				if no == "":
					var at: Vector2i = spots[0]
					u.send(Universe.HOME, Commands.space_launch(s.tick, int(row.pad), to, at.x, at.y))
				return
		if u.where(0) != Universe.HOME:
			_steer4()
			return
		var pads: Array = _pads()
		if pads.is_empty() or ms.has("landing"):
			return
		var c = s.colony
		var b: Dictionary = pads[0]
		if Pad.state(b) == Pad.EMPTY:
			var err: String = Pad.order_error(c, b)
			said["rocket"] = err
			if err == "" and _may("rocket", MIN):
				u.send(Universe.HOME, Commands.space_rocket(s.tick, int(b.id), true))
		elif Pad.state(b) == Pad.READY:
			if to < 0 and _may("planet", 10 * MIN):
				_pick_planet()
			if to >= 0 and _may("load", MIN):
				u.send(Universe.HOME, Commands.space_load(s.tick, int(b.id), _pack4()))
				said["load"] = "sent"
		else:
			var lack: int = Pad.missing(c, b)
			said["rocket"] = "%d%% built, %d%% fuel, waits for %s" % [Pad.built_pct(b), Pad.fuel_pct(b),
				"nothing" if lack < 0 else Defs.RES_NAMES[lack]]

	func _pack4() -> Dictionary:
		var c = s.colony
		var who: Array = []
		for a in c.agents:
			if who.size() < SETTLERS and Manifest.Families.can_work(a) and Manifest._people_error(c, who + [int(a.id)], {}) == "":
				who.append(int(a.id))
		var goods: Array = []
		for e in PACK:
			var n: int = mini(int(e[1]), Manifest.free_goods(c, e[0]))
			if n > 0:
				goods.append([e[0], n])
		return {"hero": true, "people": who, "squads": [], "goods": goods}

	## On the way: the milestone, and another place when the ship waits over its own.
	func _steer4() -> void:
		mark("launch", "to %s" % u.body_name(to))
		for row in u.ships(0):
			if int(row.to) == to and String(row.phase_name) != "" and int(row.phase) == Universe.Ships.Ph.WAITING and _may("land", MIN):
				spot_i = (spot_i + 1) % spots.size()
				var at: Vector2i = spots[spot_i]
				said["landing"] = "the ship waits"
				u.send(to, Commands.space_land(s.tick, int(row.id), at.x, at.y))

	# --- The town there ---

	func _away4() -> void:
		if to < 0 or u.where(0) != to:
			return
		mark("launch")
		if land_tick < 0:
			land_tick = s.tick
			mark("landing", "on %s, %s" % [u.body_name(to), Galaxy.KIND_TEXT[int(u.gal().body(to).kind)]])
		var there = u.bodies.get(to)
		var heads: int = u.population(0, to)
		if heads <= 0:
			said["town"] = "nobody left there"
			return
		if int(s.tick) - land_tick >= ALIVE:
			mark("alive", "%d people there" % heads)
		if there == null:
			return
		var c = there.player(0).colony
		var open := 0
		for b in c.buildings:
			open += int(not b.done and int(b.get("own", 0)) == 0)
			if b.done and int(Levels.beds(b.kind, Levels.lv(b))) > 0:
				mark("away_shelter", "%s, %d people there" % [b.kind, heads])
		for r in Defs.FOOD_EAT_ORDER:
			if int(c.produced[r]) > 0:
				mark("away_food", Defs.RES_NAMES[r])
		while open == 0 and away_i < AWAY_PLAN.size():
			var kind: String = AWAY_PLAN[away_i]
			away_i += 1
			var p := _away_spot(there, c, kind)
			if p.x < 0:
				said["there " + kind] = "no place"
				continue
			u.send(to, Commands.place(there.tick, kind, p.x, p.y))
			break

	func _away_spot(there, c, kind: String) -> Vector2i:
		for rad in range(2, 24):
			for oy in range(-rad, rad + 1):
				for ox in range(-rad, rad + 1):
					if maxi(absi(ox), absi(oy)) != rad:
						continue
					var p := Vector2i(posmod(int(c.home.x) + ox, Defs.WORLD_W), int(c.home.y) + oy)
					if c.placement_error(kind, p.x, p.y) != "":
						continue
					if Defs.bdef(kind).has("gather") and int(c.gather_tiles(kind, p.x, p.y)) < 8:
						continue
					return p
		return Vector2i(-1, -1)


func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return a.substr(name.length() + 3)
	return def

func _initialize() -> void:
	if _arg("list", "") != "":
		_list(clampi(int(_arg("list", "20")), 1, 200))
		quit()
		return
	var names := {"peaceful": Defs.Difficulty.PEACEFUL, "chill": Defs.Difficulty.CHILL, "hard": Defs.Difficulty.HARD}
	var goal := _arg("until", "town")
	var diff := _arg("diff", "chill")
	if not UNTIL.has(goal) or not names.has(diff):
		print("CHAIN end=bad-arguments BAD")
		quit(1)
		return
	var sd := int(_arg("seed", "1"))
	var pct := clampi(int(_arg("cost", "100")), 1, 100)
	var p := ChainPlayer.new(sd, names[diff], pct)
	p.until = UNTIL[goal]
	p.posting = _arg("post", "0") == "1"
	p.no_space = _arg("space", "1") == "0"
	p.raising = _arg("raise", "0") == "1"
	p.want_kind = _arg("planet", "").to_upper()
	p.stuck_min = maxi(5, int(_arg("stuck", "40")))
	p.give_min = maxi(p.stuck_min, int(_arg("give_up", "200")))
	p.trace_min = maxi(5, int(_arg("trace", "60")))
	p.crewlog = int(_arg("crewlog", "-1"))
	var end := p.play_chain(clampf(float(_arg("days", "40")), 0.1, 200.0), clampi(int(_arg("wall", "9000")), 10, 20000))
	p._row()
	p.say("HASH seed=%d day=%.1f hash=%d" % [sd, float(p.s.tick) / DAY, p.s.state_hash()])
	if end != "done":
		p.say("END seed=%d cost=%d %s why=%s" % [sd, pct, end, p._why4()])
	var kind := "none"
	if p.to >= 0:
		kind = String(Galaxy.Kind.keys()[int(p.u.gal().body(p.to).kind)]).to_lower()
	print("CHAIN seed=%d cost=%d until=%s planet=%s end=%s %s min=%d real=%ds people=%d dead=%d stuck=%d ms=[%s] %s" % [sd, pct,
		goal, kind, end, p.clock4(p.s.tick), int(p.s.tick) / MIN, Time.get_ticks_msec() / 1000, p.s.colony.population(), p.deaths,
		p.stuck_n, ",".join(p.ms_rows), "OK" if end == "done" else "BAD"])
	quit()

## The planets round home's star for seeds 1 to n: which seed has a lava or a barren one.
func _list(n: int) -> void:
	for sd in range(1, n + 1):
		var gal = Galaxy.new(sd)
		var row := ""
		for id in gal.body_ids(Galaxy.system_of(Universe.HOME)):
			var b: Dictionary = gal.body(id)
			if id != Universe.HOME:
				row += " %s%s" % [Galaxy.Kind.keys()[int(b.kind)], "" if b.landable else "(no landing)"]
		print("LIST seed=%d%s" % [sd, row])
	print("CHAIN list=%d OK" % n)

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
const Outp = preload("res://sim/outposts.gd")
const Universe = preload("res://sim/space/universe.gd")
const Galaxy = preload("res://sim/space/galaxy.gd")
const Pad = preload("res://sim/space/pad.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const TB = preload("res://tests/test_balance.gd")
const S3 = preload("res://tests/test_stage3_pacing.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const RaidWords = preload("res://sim/army/raid_words.gd")
const Turns = preload("res://tools/qa/turns.gd")
const R = Defs.Res

const MIN := 1800                       # ticks in a minute at 1x
const DAY := 18000
const LOG_MAX := 2000000                # bytes of own lines
const LATE_WAIT := 30 * MIN             # no part this long after Logistics: the late player takes over anyway
const RETRY := 5 * MIN                  # a kind with no free place is looked at again this much later
const TIGHT := 6 * MIN                  # a good this long under its low mark: one more place that makes it
const SITES_MAX := 2                    # public sites open at once (poles not counted)
const ROOM_MIN := 150                   # another storage under this much free room
const ALIVE := 3 * DAY
const UNTIL := {"charter": "charter", "pad": "pad", "launch": "launch", "town": "alive", "kiln": "kiln_built"}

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
## The goods the game names a way out for (Colony.way_out), with the word its lines use.
const WAY_WORD := {R.STONE: "rock", R.COAL: "coal", R.IRON_ORE: "iron ore"}
const FOOD_KINDS := ["farm", "forager"]
const FOOD_KINDS_MAX := 4
const NO_SPACE := ["electronics_plant", "oil_pump", "refinery", "engine_works", "alloy_foundry", "launch_pad"]
const FREE_MIN := 8                     # --post=1: this many of the crew stay free for the sites
const PACK := [[R.LOGS, 80], [R.STONE, 20], [R.PLANKS, 30], [R.FOOD, 100]]
const SETTLERS := 4
const SCOUT_RINGS := [104, 168]         # tiles from home he walks out to, looking for rock (he sees 40 tiles far)
const SCOUT_R := 200                    # his way out stays this near home
const NEAR_HOME := 40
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
	var hut_why := {}            # what each place in a research hut did, counted at every think of this day
	var hut_pts := 0             # research points up to the last R line
	var hut_men := {}            # hut id -> its workers at the last look
	var hut_left := 0            # workers who left a hut today
	var hut_orders := 0          # crew orders he sent to huts today
	var rock_said := {}          # the game's lines about rock and outposts, each printed once
	var told := false            # one of them told him to go for rock at an outpost
	var step4 := ""              # the game's next step to more stone, while stone is short
	var told_m := {}             # coal, iron ore -> true: a line or a card told him the way to more of it
	var steps := {}              # good -> the game's next step to more of it, while it is short (step4 = stone's)
	var steps_said := {}
	var read4 := {}              # good -> the advice he follows now (a row of advs)
	var advs: Array = []         # every piece of advice he read, in order: where, when, the step, what became of it
	var zero := {}               # good -> [tick the store fell to 0 (-1: there is some), first tick at 0, ticks at 0 in all, times]
	var asked := {}              # good -> true: he asked the traders for it
	var legs: Array = []         # places he still walks to, looking for rock
	var leg_path: Array = []     # tile keys, the end first
	var leg_ring := 0            # rings of SCOUT_RINGS begun
	var leg_next := 0            # tick of the next ring: the game looks at the land he has seen once a day
	var leg_still := 0
	var leg_pos := Vector2i.ZERO
	var leg_stuck := 0
	var ops_sent := 0            # outposts ordered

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
	var turns := Turns.new()                  # hands that go from an outpost's digger to its porter and back

	func play_chain(days: float, wall_s: int) -> String:
		var last_tick := int(days * DAY)
		while int(s.tick) < last_tick:
			var t: int = s.tick
			if t % TB.THINK_TICKS == 0:
				_think()
				_marks()
				_hut_look()
				if t % DAY == 0:
					_hut_row()
					_op_row()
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
			turns.look(s.colony, int(s.tick))
			_foundings()
			deaths += maxi(0, pop0 - int(s.colony.population()))
			_note()
			if t % 64 == 0:
				_hear()
				_zeros()
		return "days"

	func _hear() -> void:
		for e in s.events:
			var line := str(e).left(110)
			if not recent.has(line):
				recent.append(line)
			var whole := str(e)
			for r in WAY_WORD:           # one good a line: "Coal near home is running low", "A deposit of iron ore is used up"
				var of: String = WAY_WORD[r]
				if whole.containsn(of + " near home") or whole.contains("deposit of " + of + " is") or whole.contains("no " + of + " to dig") \
						or (r == R.STONE and whole.contains("another quarry is left")):
					_read4(r, "event", whole)
			if (whole.containsn("rock") or whole.containsn("outpost") or whole.contains(" near home") or whole.contains("deposit of")) \
					and rock_said.size() < 100 and not rock_said.has(whole):
				rock_said[whole] = true
				say("H seed=%d %s the game says: %s" % [seed_v, clock4(s.tick), whole.left(300)])
		while recent.size() > 10:
			recent.pop_front()
		s.events.clear()

	## When coal, ore and stone lay at 0 in the town's store.
	func _zeros() -> void:
		for r in WAY_WORD:
			var z: Array = zero.get_or_add(r, [-1, -1, 0, 0])
			if _have(r) > 0:
				z[0] = -1
				continue
			if z[0] < 0:
				z[0] = int(s.tick)
				z[3] += 1
				if z[1] < 0:
					z[1] = int(s.tick)
			z[2] += 64

	func zero_row() -> String:
		var line := ""
		for r in zero:
			var z: Array = zero[r]
			line += " %s: %s;" % [WAY_WORD[r], "never at 0" if z[1] < 0 else "%s, first day %.1f, %.1f days in all, %d times" % [
				"at 0 since day %.1f" % (float(z[0]) / DAY) if z[0] >= 0 else "%d in store" % _have(r), float(z[1]) / DAY, float(z[2]) / DAY, z[3]]]
		return line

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
		for e in [[R.STEEL, "first_steel"], [R.ELECTRONICS, "first_electro"], [R.ALLOY, "first_alloy"], [R.ENGINE, "first_engine"]]:
			if int(c.produced[e[0]]) > 0:
				mark(e[1])
		if int(c.produced[R.BRICKS]) > 0:
			mark("first_bricks")
		if _have(R.BRICKS) > 0:
			mark("bricks_here")
		for b in pubs:
			if Defs.TOWN_MAKERS.has(b.kind):
				mark("%s_%s" % [b.kind, "built" if b.done else "placed"])
			if Defs.SPACE_PLANTS.has(b.kind):
				mark("%s_%s" % [b.kind, "built" if b.done else "placed"])
				if b.done:
					mark("%s_placed" % b.kind)
			elif b.kind == Pad.KIND:
				mark("pad_placed")
		var want: PackedInt64Array = c.econ_works_want()
		for e in [[R.GLASS, "glass"], [R.CONCRETE, "concrete"]]:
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

	## What every place in the town's research huts does right now, added up over the day for the R line. Reads only.
	func _hut_look() -> void:
		var c = s.colony
		for b in pubs:
			if b.kind != "research_hut" or not b.done:
				continue
			var id := int(b.id)
			var men := int(b.workers)
			hut_left += maxi(0, int(hut_men.get(id, 0)) - men)
			hut_men[id] = men
			var empty: int = Levels.crew_max(b) - men
			if empty > 0:
				var why := "nobody: no topic" if c.tech.current == "" else "nobody: " + str(c.cit_host.pub_staff_why(id)).left(40)
				hut_why[why] = int(hut_why.get(why, 0)) + empty
			for a in c.agents:
				if int(a.b) == id:
					var does := _hut_does(b, a)
					hut_why[does] = int(hut_why.get(does, 0)) + 1

	func _hut_does(b: Dictionary, a: Dictionary) -> String:
		var c = s.colony
		var k := str(a.task.get("k", ""))
		if k == "craft":
			return "works" if a.task.has("w") else "walks in"
		if k == "haul":
			return "fetches %s" % Defs.RES_NAMES[int(a.task.get("r", 0))]
		if k != "":
			return "does " + k
		if c.tech.current == "":
			return "no topic"
		if int(b.get("fire", 0)) > 0:
			return "fire"
		if int(b.inp[R.PLANKS]) >= 2 * Levels.batch_of(Levels.row(b)):
			return "between two rounds"
		if c.cit.held(0, R.PLANKS) <= 0:
			return "no planks in town"
		if c.cit_host.avail_for(b, R.PLANKS) <= 0:
			return "planks kept from it"
		if int(c.stock[R.PLANKS]) - int(c.stock_reserved[R.PLANKS]) <= 0:
			return "planks promised"
		return "waits"

	## One line a day: the research done since yesterday, the topic, the huts, what their places did, and what the huts may
	## draw of planks and cloth: held in the store, kept by the state, needed by open sites, the hut's share. Reads only.
	func _hut_row() -> void:
		var c = s.colony
		var pts := 0
		for id in c.tech.done:
			pts += int(c.tech.cost(id))
		for id in c.tech.points:
			pts += int(c.tech.points[id])
		var huts := 0
		var men := 0
		var places := 0
		var goods := ""
		for b in pubs:
			if b.kind == "research_hut" and b.done:
				huts += 1
				men += int(b.workers)
				places += Levels.crew_max(b)
				if huts == 1:
					for r in [R.PLANKS, R.CLOTH]:
						goods += " %s[held=%d kept=%d sites=%d share=%d inside=%d]" % [Defs.RES_NAMES[r], c.cit.held(0, r),
							c.cit_host._state_keep(r), c.cit_host._site_need(0, r), c.cit_host.avail_for(b, r), int(b.inp[r])]
			elif b.kind == "sawmill" and b.done:
				goods += " sawmill%d[%d/%d %s logs held=%d kept=%d share=%d]" % [int(b.id), int(b.workers), Levels.crew_max(b),
					c.building_status(b), c.cit.held(0, R.LOGS), c.cit_host._state_keep(R.LOGS), c.cit_host.avail_for(b, R.LOGS)]
		var all := 0
		var rows: Array = []
		for k in hut_why:
			all += int(hut_why[k])
			rows.append([int(hut_why[k]), str(k)])
		rows.sort_custom(func(x, y): return x[0] > y[0] or (x[0] == y[0] and x[1] < y[1]))
		var did := ""
		for r in rows.slice(0, 8):
			did += " %s:%d%%" % [str(r[1]).replace(" ", "_"), int(r[0]) * 100 / maxi(1, all)]
		say("R seed=%d %s points=%d topic=%s %d/%d queue=%d huts=%d jobs=%d/%d left=%d orders=%d did[%s]%s" % [seed_v, clock4(s.tick),
			pts - hut_pts, c.tech.current, c.tech.progress(c.tech.current) if c.tech.current != "" else 0,
			c.tech.cost(c.tech.current) if c.tech.current != "" else 0, c.tech.queue.size(), huts, men, places, hut_left, hut_orders,
			did.strip_edges(), goods])
		if _have(R.STONE) <= 0 or c.rock.has("none") or c.rock.has("low"):
			say("K seed=%d %s stone=%d rock_known_near=%s outposts=%d way: %s" % [seed_v, clock4(s.tick), _have(R.STONE),
				not c.rock.has("none"), c.op_count(), str(c.rock_way()).left(200) if c.rock.has("none") else "-"])
		hut_pts = pts
		hut_why.clear()
		hut_left = 0
		hut_orders = 0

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
		say("S seed=%d %s beds=%d broke=%d crew=%d free=%d keep=%d sites[%s]" % [seed_v, clock4(s.tick), c.housing_capacity(), broke,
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
			if b.done and b.kind in ["quarry", "mine", "glassworks", "cement_works"]:
				rows += " %s%d:%d/%d(%s)" % [b.kind, int(b.id), int(b.workers), Levels.crew_max(b), c.cit_host.pub_staff_why(int(b.id)).left(48)]
		var works := ""
		if c.econ != null and c.econ.get("officials") != null:
			works = str(c.econ.officials.filled(c.econ.officials.R_WORKS))
		say("Q seed=%d %s free=%d keep=%d posted=%d stone=%d works_minister=%s asked=%s%s" % [seed_v, clock4(s.tick), _free4().size(),
			c.cit_host.staff_keep(), posted, _have(R.STONE), works, str(c.works_ask), rows])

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
		_way4()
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
				var cost: Array = Defs.cost_of(b)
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
					if b.kind == Outp.KIND or c.claim_op(b) > 0:
						_told_note("he takes the %s site at %s down: colonists can't reach it" % [b.kind, _where4(b)])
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
				hut_orders += int(b.kind == "research_hut")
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
			if told and b.kind == "quarry" and int(b.get("dry", 0)) == 1:
				continue             # nothing left in it: the game told him to build one at an outpost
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
		if c.works_refused(kind) != "":      # the game says why (v0.3.2: a kiln, cement works or glassworks only once asked for)
			return "not allowed: " + c.works_refused(kind).left(60)
		var cost: Array = Defs.bdef(kind).cost
		# Only companies make these two, and they start when the town asks: the site is what asks.
		var asks: bool = Defs.SPACE_PLANTS.has(kind) or kind == Pad.KIND
		for r in Defs.RES_COUNT:
			if asks and r in [R.GLASS, R.CONCRETE]:
				continue
			# The same for the bricks of a cement works or glassworks: the kiln may be built only when a site asks for bricks.
			if r == R.BRICKS and Defs.TOWN_MAKERS.has(kind):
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
			var good := R.COAL if name == "mine_coal" else R.IRON_ORE if name == "mine_iron" else -1
			var out := String(steps.get(good, "")).begins_with("build a mine at your outpost")
			var at := _op_mine(kind, _dep_of(name)) if out else Vector2i(-1, -1)
			if at.x < 0:
				at = _dep_spot(kind, _dep_of(name), _named_place(good) if String(steps.get(good, "")).begins_with("build a mine on") else Vector2i(-1, -1))
			return at if at.x >= 0 or out or not told_m.has(good) else _op_mine(kind, _dep_of(name))
		if kind == "quarry" and told:
			var there := _op_spot() if step4.begins_with("build a quarry at your outpost") else Vector2i(-1, -1)
			if there.x < 0:
				there = _gather_spot(kind)
			return there if there.x >= 0 else _op_spot()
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
	## Only on land he has seen, the deposit the game named first.
	func _dep_spot(kind: String, dep: int, named := Vector2i(-1, -1)) -> Vector2i:
		var c = s.colony
		var rad: int = Defs.COLONY_RADIUS
		var tiles: Array = []
		for d in s.world.deposits_in_rect(c.home.x - rad, c.home.y - rad, 2 * rad + 1, 2 * rad + 1):
			if int(d.kind) == dep and c.deposit_left(int(d.id)) > 0:
				tiles.append_array(d.tiles)
		var seen: Array = tiles.filter(func(p): return s.explore.is_explored(int(p.x), int(p.y)))
		if seen.is_empty() and not tiles.is_empty():
			_told_note("a deposit for a %s lies near home on land he has not seen: he does not know of it" % kind)
		tiles = seen
		var near: Vector2i = named if named.x >= 0 else c.home
		tiles.sort_custom(func(a, b): return Defs.tile_dist(near, a) < Defs.tile_dist(near, b))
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

	## Of those, the ones the crew can do nothing for: they lack bricks, glass or concrete and the town has none. They take no
	## place in SITES_MAX. An electronics plant and a cement works filled both and the kiln they waited for was never ordered.
	func _stuck4() -> int:
		var n := 0
		for b in pubs:
			if b.done or b.kind == "power_pole":
				continue
			var cost: Array = Defs.bdef(b.kind).cost
			for r in [R.BRICKS, R.GLASS, R.CONCRETE]:
				if int(cost[r]) > int(b.delivered[r]) and _have(r) <= 0:
					n += 1
					break
		return n

	func _build4() -> void:
		var c = s.colony
		wish_now = ""
		# Room first: a full storage stops everything.
		if c.room_for(R.LOGS) < ROOM_MIN and _open4("storage") + _open4("warehouse") == 0:
			if _put4("warehouse") == "" or _put4("storage") == "":
				return
			wish_now = "storage"
		for r in steps:
			if String(steps[r]).begins_with("build an outpost") and _outpost4(r):
				wish_now += " outpost: %s" % said.get("outpost", "ordered")
				return
			if String(steps[r]).contains("give up the one") and _give_up4(r):
				return
		if step4.begins_with("build a quarry at your outpost") and _open4("quarry") == 0:
			var why := _put4("quarry")
			if why == "":
				return
			said["quarry at the outpost"] = why
			_told_note("no quarry ordered at the outpost: %s" % why)
			_adv_no(R.STONE, why)
		for r in [R.COAL, R.IRON_ORE]:
			if String(steps.get(r, "")).begins_with("build a mine") and _open4("mine") == 0:
				var why := _put4(MARKS[r][2])
				if why == "":
					return
				_adv_no(r, why)
				_told_note("no mine ordered for %s, where the game says: %s" % [WAY_WORD[r], why])
		if _open4() - _stuck4() >= SITES_MAX:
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
			if b.has("up"):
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

	# --- Rock farther out: he does what the game's line says, step by step (Colony.way_out, the words on the screen) ---

	func _told_note(line: String) -> void:
		if rock_said.size() < 260 and not rock_said.has(line):
			rock_said[line] = true
			say("NOTE seed=%d %s %s" % [seed_v, clock4(s.tick), line.left(330)])

	func _where4(b) -> String:
		return "%d,%d (%d tiles from home)" % [int(b.x), int(b.y), Defs.tile_dist(Vector2i(int(b.x), int(b.y)), s.colony.home)]

	## The step of the last advice he read about each good, while the town is short of it. What he reads: the events, and once
	## a minute the card of a building that stands still for want of it, a used-up mine's card and the line under the clock.
	func _way4() -> void:
		var c = s.colony
		step4 = ""
		_op_marks()
		steps = {}
		for r in WAY_WORD:
			if _may("look %d" % r, MIN):
				var seen: Array = _screen4(r)
				if not seen.is_empty():
					_read4(r, seen[0], seen[1])
		for a in advs:
			_adv_look(a)
		for r in read4:
			var a: Dictionary = read4[r]
			if a.end != "" or _have(r) >= int(MARKS[r][1]):
				continue
			var st: String = a.step
			var there = c.building(int(a.op)) if int(a.op) != 0 else null
			if there != null:
				st = "build a %s at your outpost" % c.WAYS[r].kind if there.done else "the outpost is being built"
			elif st.begins_with("explore"):
				if a.place.x < 0 and _may("seen %d" % r, MIN):
					a.place = _seen_place(r, -1, "", a.known)
				if a.place.x >= 0:
					st = "build an outpost at the %s he found himself" % WAY_WORD[r]
			steps[r] = st
			if st != String(steps_said.get(r, "")):
				steps_said[r] = st
				wait_till.erase("spot " + String(MARKS[r][2]))   # something changed: he looks for a place again
				_told_note("%s=%d, his next step: %s" % [String(Defs.RES_NAMES[r]).to_lower(), _have(r), st])
			if st.contains("trade with") and not st.contains("another player"):
				_trade4(r)
		step4 = String(steps.get(R.STONE, ""))
		if steps.is_empty():
			return
		if not steps.values().any(func(st): return st.begins_with("explore")):
			if not legs.is_empty() and legs[0] != c.home:
				legs = [c.home]
				leg_path = []
			return
		if not legs.is_empty() or int(s.tick) < leg_next or s.shelter_call():
			return
		if leg_ring >= SCOUT_RINGS.size():
			_told_note("he has looked all round and the game still says explore: %s" % str(steps))
			return
		var far: int = SCOUT_RINGS[leg_ring]
		leg_ring += 1
		leg_next = int(s.tick) + DAY + 2 * MIN
		for d: Vector2i in [Vector2i(10, 0), Vector2i(7, 7), Vector2i(0, 10), Vector2i(-7, 7), Vector2i(-10, 0), Vector2i(-7, -7),
				Vector2i(0, -10), Vector2i(7, -7)]:
			legs.append(Vector2i(posmod(c.home.x + d.x * far / 10, Defs.WORLD_W), c.home.y + d.y * far / 10))
		legs.append(c.home)
		_told_note("he goes to look for %s, about %d tiles out" % [" and ".join(steps.keys().map(func(r): return WAY_WORD[r])), far])

	## What stands on the screen about good r now: [where, the words], [] = nothing.
	func _screen4(r: int) -> Array:
		var c = s.colony
		if r == R.STONE and SurvivalHud.short_good(c) == r:
			return ["line under the clock", SurvivalHud.short_text(c, r)]
		for b in pubs:
			if not b.done:
				continue
			var st: String = c.building_status(b)
			var line := ""
			if st == "deposit used up":
				if int(b.get("ore", -1)) == r:
					line = ColonyHud.status_words(c, b, st)
			else:
				line = ColonyHud.no_ore_line(c, b, Defs.bdef(b.kind), st)
				if not line.begins_with("No %s in the store" % Defs.RES_NAMES[r]):
					line = ""
			if line != "":
				return ["card of a " + String(b.kind), line]
		return []

	## The step in the game's words, "" = it names none.
	func _step_of(line: String, r: int) -> String:
		var t := line.to_lower().replace("for an outpost at ", "build an outpost at ").replace(", and build a ", " and a ")
		for way in ["north-east", "north-west", "south-east", "south-west", "north", "south", "east", "west"]:
			t = t.replace("explore %s to find" % way, "explore to find")   # lane way-words: the game names the direction, he looks all round anyway
		for k in ["no more %s is in reach" % WAY_WORD[r], "explore to find", "build an outpost at", "at your outpost", "build a mine on the",
				"build a mine at the", "most for now"]:
			var i := t.find(k)
			if i < 0:
				continue
			if k == "at your outpost":
				i = t.rfind("build a ", i)
			elif k == "most for now":
				i = t.rfind("your ", i)
			return t.substr(maxi(i, 0)).get_slice(".", 0).strip_edges()
		return ""

	func _read4(r: int, src: String, line: String) -> void:
		var st := _step_of(line, r)
		if st == "":
			return
		var a: Dictionary = read4.get(r, {})
		if not a.is_empty():
			if a.step == st and (a.end == "" or (src != "event" and a.gone == "" and int(s.tick) - int(a.endt) < DAY)):
				return                                       # a card still says it: he gives what he built a day
			if a.end == "":
				a.end = "the game said something else on day %.1f" % (float(s.tick) / DAY)
		a = {"n": advs.size() + 1, "r": r, "step": st, "src": src, "at": int(s.tick), "had": _makers4(r), "op": 0, "op_at": Vector2i(-1, -1),
			"place": Vector2i(-1, -1), "known": {}, "bid": 0, "did": "", "no": "", "end": "", "endt": 0, "gone": "",
			"keep": line.contains("Keep ") or line.containsn("no place for another") or line.contains("No rock is left")}
		if st.begins_with("explore"):
			_seen_place(r, -1, "", {}, a.known)
		advs.append(a)
		read4[r] = a
		if line.contains("outpost"):
			told_m[r] = true
			told = told or r == R.STONE
		say("ADV seed=%d %s no=%d good=%s from=%s: %s" % [seed_v, clock4(s.tick), a.n, WAY_WORD[r], src, line.left(300)])

	func _adv_no(r: int, why: String) -> void:
		if read4.has(r):
			read4[r].no = why

	## The town's own quarries, or its mines on good r (sites too): their ids.
	func _makers4(r: int) -> Array:
		var out := []
		for b in s.colony.buildings:
			if int(b.get("own", 0)) != 0 or b.has("eo") or b.kind != String(s.colony.WAYS[r].kind):
				continue
			if r != R.STONE:
				var here := false
				for i in 4:
					here = here or int(s.world.deposit_at(posmod(int(b.x) + i % 2, Defs.WORLD_W), int(b.y) + i / 2)) == int(s.colony.WAYS[r].dep)
				if not here:
					continue
			out.append(int(b.id))
		return out

	## What became of one piece of advice.
	func _adv_look(a: Dictionary) -> void:
		var c = s.colony
		if a.end != "" and int(a.endt) == 0:
			a.endt = int(s.tick)
		if a.gone != "" or (a.end != "" and int(a.bid) == 0):
			return
		if int(a.bid) != 0:
			var b = c.building(int(a.bid))
			var day := float(s.tick) / DAY
			if b == null:
				a.gone = "gone on day %.1f" % day
				if a.end == "":                          # the site was refused or taken down: he starts that half again
					a.no = "the site was taken down on day %.1f" % day
					a.gone = ""
					a.bid = 0
				return
			if b.done and a.end == "":
				a.end = "%s stands since day %.1f at %s" % [b.kind, day, _where4(b)]
			if b.done and (int(b.get("dry", 0)) == 1 or (int(b.get("dep", -1)) >= 0 and c.deposit_left(int(b.dep)) <= 0)):
				a.gone = "dug out on day %.1f" % day
			return
		if a.op_at.x >= 0 and int(a.op) == 0:
			for b in pubs:
				if b.kind == Outp.KIND and Vector2i(int(b.x), int(b.y)) == a.op_at:
					a.op = int(b.id)
		elif int(a.op) != 0 and c.building(int(a.op)) == null:
			a.no = "the outpost at %s was taken down" % str(a.op_at)
			a.op = 0
			a.op_at = Vector2i(-1, -1)
			a.place = Vector2i(-1, -1)
		if int(a.get("give", 0)) != 0 and c.building(int(a.give)) == null:
			a.end = "he gave that outpost up"
			return
		var out: bool = a.step.contains("outpost") or a.step.begins_with("explore")
		for id in _makers4(a.r):
			if not a.had.has(id) and (not out or c.claim_op(c.building(id)) > 0):
				a.bid = id
				return

	func adv_rows() -> Array:
		var out := []
		for a in advs:
			var how: String = a.end if a.end != "" else ("open, last refusal: " + a.no if a.no != "" else "open")
			out.append("ADVEND no=%d day=%.1f good=%s from=%s step=[%s] did=[%s] outcome=[%s%s]" % [a.n, float(a.at) / DAY, WAY_WORD[a.r], a.src,
				a.step, a.did, how, "; " + a.gone if a.gone != "" else ""])
		return out

	## The place the last advice names by distance and direction, found on the part of the map he has seen.
	func _named_place(r: int) -> Vector2i:
		var a: Dictionary = read4.get(r, {})
		if a.is_empty():
			return Vector2i(-1, -1)
		if a.place.x < 0:
			var re := RegEx.create_from_string("(\\d+) tiles ([a-z-]+)")
			var m := re.search(a.step)
			a.place = _seen_place(r, int(m.get_string(1)), m.get_string(2)) if m != null else _seen_place(r, -1, "")
			var note: Dictionary = s.colony._way_note(r)   # for the log only: how far off he is
			_told_note("for \"%s\" he picks %d,%d on the map%s" % [a.step, a.place.x, a.place.y, "; the game means a place %d tiles from it" % Defs.tile_dist(
				a.place, Vector2i(int(note.ox), int(note.oy))) if note.has("ox") and a.place.x >= 0 else ""])
		return a.place

	## The seen deposit (or thickest seen rock) nearest to `far` tiles from home in that direction; far = -1: the nearest one
	## outside home's land. `not_in` = places left out; `all` gets the key of every place there is.
	func _seen_place(r: int, far: int, dir_word: String, not_in := {}, all = null) -> Vector2i:
		var c = s.colony
		var home: Vector2i = c.home
		var rad: int = far + 12 if far >= 0 else SCOUT_R
		var rows: Array = []                       # [key, x, y, how much]
		if r != R.STONE:
			for d in s.world.deposits_in_rect(home.x - rad, home.y - rad, 2 * rad + 1, 2 * rad + 1):
				if int(d.kind) != int(c.WAYS[r].dep) or c.deposit_left(int(d.id)) <= 0:
					continue
				var seen: Array = d.tiles.filter(func(p): return s.explore.is_explored(int(p.x), int(p.y)))
				if not seen.is_empty():               # its middle when he sees that, else a part of it he does see
					var mid := s.explore.is_explored(int(d.cx), int(d.cy)) as bool
					rows.append([int(d.id), int(d.cx) if mid else posmod(int(seen[0].x), Defs.WORLD_W), int(d.cy) if mid else int(seen[0].y), 1])
		else:
			var cells := {}                        # 8 x 8 tiles -> [seen rock tiles looked at, their x, their y (from home)]
			for oy in range(-rad, rad + 1, 2):
				for ox in range(-rad, rad + 1, 2):
					var x := posmod(home.x + ox, Defs.WORLD_W)
					var y := home.y + oy
					if y < 0 or y >= Defs.WORLD_H or not s.explore.is_explored(x, y) or not int(s.world.tile(x, y)) in [Defs.Terrain.ROCK, Defs.Terrain.BOULDER]:
						continue
					var e: Array = cells.get_or_add(Vector2i(x / 8, y / 8), [0, 0, 0])
					e[0] += 1
					e[1] += ox
					e[2] += oy
			for k in cells:
				var e: Array = cells[k]
				if e[0] >= 6:
					rows.append([k, posmod(home.x + e[1] / e[0], Defs.WORLD_W), home.y + e[2] / e[0], e[0]])
		var best := Vector2i(-1, -1)
		var bv := 1 << 30
		for q in rows:
			var p := Vector2i(q[1], q[2])
			var dist := Defs.tile_dist(p, home)
			if far < 0 and dist <= Defs.COLONY_RADIUS + 8:
				continue
			if all != null:
				all[q[0]] = true
			if not_in.has(q[0]) or (far >= 0 and RaidWords.way([p.x, p.y], [home.x, home.y]) != dir_word):
				continue
			var v: int = dist * 10 if far < 0 else absi(dist - far) * 10 - int(q[3])
			if v < bv:
				bv = v
				best = p
		return best

	## "trade with ... for it": on the Trade screen he asks for a store of it, and the traders bring what they have.
	func _trade4(r: int) -> void:
		if asked.has(r):
			return
		asked[r] = true
		read4[r].did = "asked the traders for it on day %.1f" % (float(s.tick) / DAY)
		_told_note("he asks the traders for %s: keep at least 300" % WAY_WORD[r])
		s.enqueue({"type": "trade", "op": "policy", "tick": int(s.tick), "res": r, "keep": 300, "buy": true})

	## "give up the one ...": what stands on that outpost's land goes first, the game refuses it else, then the outpost.
	func _give_up4(r: int) -> bool:
		var c = s.colony
		var id := 0
		for b in pubs:                             # the one the words name: "give up the one 96 tiles south-east"
			if b.kind == Outp.KIND and b.done:
				var mid: Vector2i = c.center(b)
				if String(steps[r]).ends_with("give up the one " + c._from_home(mid.x, mid.y)):
					id = int(b.id)
		if id != 0:
			read4[r]["give"] = id
		var op = c.building(id) if id != 0 else null
		if op == null or not _may("give up", MIN):
			return false
		var left := 0
		for b in pubs:
			if b.kind != Outp.KIND and int(c.claim_op(b)) == id:
				left += 1
				s.enqueue(Commands.deconstruct(s.tick, b.id) if b.done else Commands.cancel(s.tick, b.id))
		if left == 0:
			s.enqueue(Commands.deconstruct(s.tick, id))
		_told_note("he gives up the outpost at %s: %s" % [_where4(op), "first %d buildings on its land" % left if left > 0
			else "it goes" + (" (" + Outp.removal_error(c, op) + ")" if Outp.removal_error(c, op) != "" else "")])
		return true

	func _hero() -> void:
		if not _scout():
			super._hero()

	## True while he is out looking for rock. At night he stays near home like any other day.
	func _scout() -> bool:
		if legs.is_empty() or s.hero_down > 0:
			leg_path = []
			return false
		var home: Vector2i = s.colony.home
		var h: Vector2i = s.hero_tile()
		if s.shelter_call():
			if Defs.tile_dist(h, home) <= NEAR_HOME or int(s.tick) < int(wait_till.get("way home", 0)):
				leg_path = []
				return false
			if legs[0] != home:
				legs.push_front(home)
				leg_path = []
		path = null
		gathering = false
		target = Vector2i(-1, -1)
		var hp := Vector2i(s.hero_x, s.hero_y)
		leg_still = leg_still + 1 if hp == leg_pos and dir != Vector2i.ZERO else 0
		leg_pos = hp
		if leg_still >= 20:
			leg_still = 0
			leg_stuck += 1
			leg_path = []
		if leg_path.is_empty():
			var there: bool = legs[0] == home and Defs.tile_dist(h, home) <= NEAR_HOME / 2
			if there or leg_stuck > 5 or not _leg_plan(legs[0]):
				if not there and legs[0] == home:
					wait_till["way home"] = int(s.tick) + MIN
					_told_note("he finds no way home from %d,%d" % [h.x, h.y])
				legs.pop_front()
				leg_stuck = 0
				_move(Vector2i.ZERO)
				return true
		var w := Defs.key_tile(leg_path.back())
		var dx := Defs.wrap_delta_sub(w.x * Defs.SUB + Defs.SUB / 2, s.hero_x)
		var dy: int = w.y * Defs.SUB + Defs.SUB / 2 - s.hero_y
		if absi(dx) <= 40 and absi(dy) <= 40:
			leg_path.pop_back()
		_move(Vector2i(signi(dx) if absi(dx) > 40 else 0, signi(dy) if absi(dy) > 40 else 0))
		return true

	## The way to the seen ground nearest to `goal` that he can walk to; there he sees more and plans again. False when
	## that is no nearer than where he stands.
	func _leg_plan(goal: Vector2i) -> bool:
		var home: Vector2i = s.colony.home
		var h: Vector2i = s.hero_tile()
		var w := 2 * SCOUT_R + 1
		var from := PackedInt32Array()
		from.resize(w * w)
		from.fill(-1)
		var i0 := Defs.wrap_delta_sub(h.x * Defs.SUB, home.x * Defs.SUB) / Defs.SUB + SCOUT_R
		var j0 := h.y - home.y + SCOUT_R
		if i0 < 0 or j0 < 0 or i0 >= w or j0 >= w:
			return false
		var open := PackedInt32Array([j0 * w + i0])
		from[open[0]] = open[0]
		var best := open[0]
		var bd := Defs.tile_dist(h, goal)
		var need := bd - 4
		var k := 0
		while k < open.size():
			var q := open[k]
			k += 1
			for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var i := q % w + d.x
				var j := q / w + d.y
				if i < 0 or j < 0 or i >= w or j >= w or from[j * w + i] >= 0:
					continue
				var x := posmod(home.x - SCOUT_R + i, Defs.WORLD_W)
				var y := home.y - SCOUT_R + j
				if not s.explore.is_explored(x, y) or not s.world.passable(x, y):
					continue
				from[j * w + i] = q
				open.append(j * w + i)
				var td := Defs.tile_dist(Vector2i(x, y), goal)
				if td < bd:
					bd = td
					best = j * w + i
		if bd > need:
			return false
		leg_path = []
		while best != open[0]:
			leg_path.append(Defs.tkey(posmod(home.x - SCOUT_R + best % w, Defs.WORLD_W), home.y - SCOUT_R + best / w))
			best = from[best]
		return not leg_path.is_empty()

	## Orders the outpost at the place the game names for good r, or right beside it. True when nothing else is begun now:
	## it is ordered, or he saves for it because home has no place for a quarry (for a mine: none of his has any left).
	func _outpost4(r0: int) -> bool:
		var c = s.colony
		var a: Dictionary = read4[r0]
		if _open4(Outp.KIND) > 0:
			return false
		for b in pubs:
			if r0 == R.STONE and b.kind == "quarry" and c.claim_op(b) > 0 and int(b.get("dry", 0)) == 0:
				return false         # one out there still digs, or is being built
			if r0 != R.STONE and b.kind == "mine" and c.claim_op(b) > 0 and not b.done:
				return false
		var at := _named_place(r0)
		if at.x < 0:
			said["outpost"] = "he finds no such place on the map"
			_adv_no(r0, "he finds no such place on the part of the map he has seen")
			if _may("place %d" % r0, RETRY):
				_told_note("\"%s\": he finds no such place on the map he has seen" % a.step)
			return false
		var cost: Array = c.outpost_cost()
		for r in Defs.RES_COUNT:
			if _have(r) < int(cost[r]):
				said["outpost"] = "short of %s, %d of %d" % [Defs.RES_NAMES[r], _have(r), int(cost[r])]
				_adv_no(r0, "outpost " + said["outpost"])
				return bool(a.keep) if r0 == R.STONE else _count4(MARKS[r0][2]) == 0 and _have(r0) < int(MARKS[r0][0])
		if int(s.tick) < int(wait_till.get("outpost", 0)):
			return false
		var no: String = s.placement_error(Outp.KIND, at.x, at.y)
		var p := at if no == "" else _beside(Outp.KIND, at, 12)
		if p.x < 0:
			wait_till["outpost"] = int(s.tick) + RETRY
			said["outpost"] = no
			_adv_no(r0, "outpost refused: " + no)
			_told_note("no outpost at %d,%d, where he takes the words to mean, nor within 12 tiles: %s" % [at.x, at.y, no])
			return false
		wait_till["outpost"] = int(s.tick) + MIN
		said.erase("outpost")
		ops_sent += 1
		a.op_at = p
		a.did = "%s outpost ordered day %.1f at %d,%d" % [a.did, float(s.tick) / DAY, p.x, p.y]
		_told_note("he orders outpost %d for %s at %d,%d (%d tiles from home), %d logs and %d stone%s" % [ops_sent, WAY_WORD[r0], p.x, p.y,
			Defs.tile_dist(p, c.home), int(cost[R.LOGS]), int(cost[R.STONE]), "" if no == "" else "; the place he picked: " + no])
		s.enqueue(Commands.place(s.tick, Outp.KIND, p.x, p.y))
		return true

	func _beside(kind: String, at: Vector2i, far: int) -> Vector2i:
		for rad in range(1, far + 1):
			for oy in range(-rad, rad + 1):
				for ox in range(-rad, rad + 1):
					if maxi(absi(ox), absi(oy)) == rad:
						var p := Vector2i(posmod(at.x + ox, Defs.WORLD_W), at.y + oy)
						if s.placement_error(kind, p.x, p.y) == "":
							return p
		return Vector2i(-1, -1)

	## The place for a quarry with the most rock in the land of his finished outposts, looked at every third tile.
	func _op_spot() -> Vector2i:
		var c = s.colony
		for e in Outp.claims_of(c):
			if not e.done:
				continue
			var rows: Array = []
			for oy in range(-int(e.r), int(e.r) + 1, 3):
				for ox in range(-int(e.r), int(e.r) + 1, 3):
					var n: int = c.gather_count("quarry", posmod(int(e.c.x) + ox, Defs.WORLD_W), int(e.c.y) + oy, false)
					if n >= Defs.GATHER_MIN_TILES:
						rows.append([-n, oy, ox])
			rows.sort()
			var no := "no rock in its land"
			for row in rows:
				var p := Vector2i(posmod(int(e.c.x) + int(row[2]), Defs.WORLD_W), int(e.c.y) + int(row[1]))
				var err: String = s.placement_error("quarry", p.x, p.y)
				if err == "" and int(c.gather_tiles("quarry", p.x, p.y)) >= Defs.GATHER_MIN_TILES:
					return p
				no = err if err != "" else "the rock can't be walked to"
			_told_note("no place for a quarry at the outpost at %d,%d: %s" % [e.c.x, e.c.y, no])
		return Vector2i(-1, -1)

	## A place for a mine on a deposit in the land of his finished outposts.
	func _op_mine(kind: String, dep: int) -> Vector2i:
		var c = s.colony
		for e in Outp.claims_of(c):
			if not e.done:
				continue
			var no := "no such deposit in its land"
			var rad := int(e.r)
			for d in s.world.deposits_in_rect(int(e.c.x) - rad, int(e.c.y) - rad, 2 * rad + 1, 2 * rad + 1):
				if int(d.kind) != dep or c.deposit_left(int(d.id)) <= 0:
					continue
				for p in d.tiles:
					if not s.explore.is_explored(int(p.x), int(p.y)):
						continue
					for i in 4:
						var x := posmod(int(p.x) - i % 2, Defs.WORLD_W)
						var y: int = int(p.y) - i / 2
						no = s.placement_error(kind, x, y)
						if no == "":
							return Vector2i(x, y)
			_told_note("no place for a mine at the outpost at %d,%d: %s" % [e.c.x, e.c.y, no])
		return Vector2i(-1, -1)

	func _op_marks() -> void:
		var c = s.colony
		var n := 0
		var q := 0
		var m := 0
		for b in pubs:
			if b.kind == Outp.KIND:
				n += 1
				mark("outpost%d" % n, "at %s" % _where4(b))
				if b.done:
					mark("outpost%d_built" % n)
				if int(Outp.store_of(c, int(b.id)).get(R.STONE, 0)) > 0:
					mark("outpost_stone", "the first stone lies in an outpost's store")
			elif b.kind == "quarry" and c.claim_op(b) > 0:
				q += 1
				mark("out_quarry%d" % q, "at %s" % _where4(b))
				if b.done:
					mark("out_quarry%d_built" % q)
			elif b.kind == "mine" and c.claim_op(b) > 0:
				m += 1
				mark("out_mine%d" % m, "at %s" % _where4(b))
				if b.done:
					mark("out_mine%d_built" % m)

	## Once a day: every outpost and every quarry in its land.
	func _op_row() -> void:
		var c = s.colony
		var row := ""
		for b in pubs:
			if b.kind == Outp.KIND or (b.kind in ["quarry", "mine"] and c.claim_op(b) > 0):
				row += " %s at %s %s" % [b.kind, _where4(b), "" if b.done else "site %s," % str(b.delivered.slice(0, 2))]
				row += "%d/%d %s dry=%d" % [int(b.workers), Levels.crew_max(b), c.building_status(b), int(b.get("dry", 0))]
				if b.kind == Outp.KIND:
					row += " store=%s" % str(Outp.store_of(c, int(b.id)))
				row += ";"
		say("ZERO seed=%d %s%s" % [seed_v, clock4(s.tick), zero_row()])
		if true:
			say("OP seed=%d %s stone=%d made=%d coal=%d made=%d ore=%d made=%d steps%s%s" % [seed_v, clock4(s.tick), _have(R.STONE),
				int(c.produced[R.STONE]), _have(R.COAL), int(c.produced[R.COAL]), _have(R.IRON_ORE), int(c.produced[R.IRON_ORE]),
				str(steps), row.left(900)])

	## What the launch pad and the rocket still lack at the end, with what is in store and what was ever made.
	func lack_row() -> String:
		var c = s.colony
		var pads: Array = _pads()
		var line := ""
		if pads.is_empty():
			var need: Array = Defs.bdef(Pad.KIND).cost.duplicate()
			line = "no pad (%s), it wants" % ("research missing" if not c.tech.unlocked(Pad.TECH) else "not ordered")
			for b in pubs:
				if b.kind == Pad.KIND:
					line = "pad begun, it still wants"
					for r in Defs.RES_COUNT:
						need[r] = maxi(0, int(need[r]) - int(b.delivered[r]))
			for r in Defs.RES_COUNT:
				if int(need[r]) > 0:
					line += _lack1(r, int(need[r]))
		else:
			line = "pad stands"
		var pad: Dictionary = {} if pads.is_empty() else pads[0]
		line += "; rocket %s, it still wants" % ("not begun" if not pad.has("rk") else "%d%% built, %d%% fuel" % [Pad.built_pct(pad), Pad.fuel_pct(pad)])
		for e in Pad.to_go(pad):
			line += _lack1(int(e[0]), int(e[1]))
		return line

	func _lack1(r: int, n: int) -> String:
		return " %d %s (%s; store %d, made %d)" % [n, Defs.RES_NAMES[r], "there" if _have(r) >= n else "SHORT", _have(r),
			int(s.colony.produced[r])]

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
	p.want_kind = _arg("planet", "").to_upper()
	p.stuck_min = maxi(5, int(_arg("stuck", "40")))
	p.give_min = maxi(p.stuck_min, int(_arg("give_up", "200")))
	p.trace_min = maxi(5, int(_arg("trace", "60")))
	var end := p.play_chain(clampf(float(_arg("days", "40")), 0.1, 200.0), clampi(int(_arg("wall", "9000")), 10, 20000))
	p.turns.end(int(p.s.tick))
	if end != "done":
		p.say("END seed=%d cost=%d %s why=%s" % [sd, pct, end, p._why4()])
	for line in p.adv_rows():
		p.say("%s seed=%d" % [line, sd])
	p.say("ZERO seed=%d %s%s" % [sd, p.clock4(p.s.tick), p.zero_row()])
	p.say("LACK seed=%d %s %s" % [sd, p.clock4(p.s.tick), p.lack_row()])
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

extends RefCounted
## The whole game state + the rules that advance it one fixed tick at a time.
## Never touches nodes, Input, or wall-clock time. Only Commands change it.

const Defs = preload("res://sim/defs.gd")
const Look = preload("res://sim/look.gd")   # lane look-pure
const World = preload("res://sim/world.gd")
const Colony = preload("res://sim/colony.gd")
const Creatures = preload("res://sim/creatures.gd")
const Industry = preload("res://sim/industry.gd")
const Bridges = preload("res://sim/bridges.gd")   # v0.2.2 bridges
const Automation = preload("res://sim/automation.gd")
const Hazards = preload("res://sim/hazards.gd")
const Army = preload("res://sim/army/army.gd")   # stage 5 (lane A1): the army core
const RaidWords = preload("res://sim/army/raid_words.gd")   # what the raid news calls a camp
const Raids = preload("res://sim/army/raids.gd")           # army wave 1 (raids.gd H1): bandit camps and raids
const Relations = preload("res://sim/army/relations.gd")   # army wave 1 (relations.gd H1): the PvP setting
const Defences = preload("res://sim/army/defences.gd")     # army wave 1 (defences.gd H1): turrets, traps, garrisons
const CA = preload("res://sim/colony_army.gd")            # army wave 1 (barracks.gd B2-B4): soldiers of a colony
const ArmsMarket = preload("res://sim/army/arms_market.gd")   # v0.2.1 L5: slow tick phase (SLOW_TICKS / SLOW_PHASE)
const Walls = preload("res://sim/army/walls.gd")           # army wave 1 (walls.gd hooks): colony.walls layers
const CommandsArmy = preload("res://sim/army/commands_army.gd")   # wire-b8: garrison rows (defences.gd H3 / H4)
const AD = preload("res://sim/army/army_defs.gd")         # army wave 1: faction ids (relations.gd H3 tables)
const Hauling = preload("res://sim/hauling.gd")   # lane hauling: piles on the ground (colony.ground)
const Explore = preload("res://sim/explore.gd")   # mapfog: exploration memory + waypoints
const Orders = preload("res://sim/orders.gd")   # lane orders: the player's direct orders (select + right-click)
const Civs = preload("res://sim/civs/civs.gd")   # lane civs
const Families = preload("res://sim/families.gd")   # lane families
const Sandbox = preload("res://sim/sandbox.gd")     # lane sandbox: unlimited stock, all unlocked, instant build, developed town
const Trade = preload("res://sim/trade.gd")   # lane trade: contact, caravans, automatic barter (coin from stage 4)
const CitHost = preload("res://sim/citizens/host_colony.gd")   # citizens phase 1 (lane cit1): off unless switched on
const CmdCheck = preload("res://sim/cmd_check.gd")   # rel-fix-net 2: fields of upgrade / place / pact / district
const Commands = preload("res://sim/commands.gd")   # MP-CORE: Commands.scope_of (by / scope routing in _apply)
const Player = preload("res://sim/player.gd")       # MP-CORE (net/MP_CONTRACT.md 1): one player's seat
const AwayBook = preload("res://sim/away_book.gd")   # v0.3.1: "While you were away"
const Sun = preload("res://sim/sun.gd")   # lane sun-l1: the real sun (local time of day by longitude; sun_on)
const Weather = preload("res://sim/weather.gd")   # lane sun-l3: live weather (weather_on)
const WD = preload("res://sim/weather_defs.gd")
const Hero = preload("res://sim/hero.gd")
const Letters = preload("res://sim/letters.gd")   # lane letters: letters and couriers (null until the first letter)
const Deals = preload("res://sim/deals.gd")   # civs-b1
const Diplo = preload("res://sim/civs/diplo.gd")   # civs-c1
const CivWar = preload("res://sim/civs/civ_war.gd")   # war-l1
const TownFight = preload("res://sim/civs/town_fight.gd")   # war-l4
const HeldTowns = preload("res://sim/civs/held_towns.gd")   # war-l6
const Drops = preload("res://sim/space/drops.gd")   # orbit-3
const Transport = preload("res://sim/transport/transport.gd")   # v0.2.3 transport (sim/transport/API.md 1): null until the first port
const Pad = preload("res://sim/space/pad.gd")   # SPACE pad: the launch pad and the rocket on it
const OrderTable = preload("res://sim/space/order_table.gd")   # SPACE: orders from another planet
const Landing = preload("res://sim/space/landing.gd")   # SPACE: the first landing on an away planet, landing_report
const Outp = preload("res://sim/outposts.gd")   # v0.2.3 outposts: claims (land_owner, _land_error)
const TransportLines = preload("res://sim/transport/lines.gd")   # v0.2.3 transport: reason codes and their text
const OldFirms = preload("res://sim/econ/old_firms.gd")   # lane old-lvl: companies of saves from before building levels
const Levels = preload("res://sim/levels.gd")   # v0.2.4 LV-B: building upgrades (upgrade / upgrade_cancel)
## v0.2.3 transport: hero_guard while the hero rides a vessel (set by the hero_board sim event, cleared by hero_land).
## The hero block (move, gather, attack, the guard countdown) is skipped at or above it, and hurt_hero / creatures
## already ignore a guarded hero, so riding costs no per-tick lookup. A respawn guard never reaches it.
const ABOARD_GUARD := 1 << 20
static var citizens_new_worlds := false   # citizens phase 1: /citizens on|off, read by new_game (default OFF)
static var sun_new_worlds := Defs.SUN_NEW_WORLDS   # lane sun-l1: new worlds start with the real sun (tests / bench flip it)
static var weather_new_worlds: bool = WD.WEATHER_NEW_WORLDS   # lane sun-l3: new worlds start with live weather (tests / bench)
## BIO-GEN (sim/biomes/BIOMES_CONTRACT.md 12): world gens. 1 = the original worlds (frozen forever), 2 = biome worlds.
## A world keeps the gen it was made with for life (saved as "gen"; a save with no "gen" is gen 1). GEN_GAME is the gen
## the game's Create New World lands (game/main.gd new_sim: single player, New World to Host and the dedicated server).
## gen_new_worlds is new_game's default when no gen is passed: 1, so the sim tools, tests, fixtures and the bench
## (--worldgen=N) keep building the frozen gen 1 worlds unless they ask for gen 2.
const GEN_GAME := 2
static var gen_new_worlds := 1
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const PlanetRules = preload("res://sim/space/planet_rules.gd")   # lane planet-rules: gravity, air, weather
const Climate = preload("res://sim/biomes/climate.gd")   # BIO-WIDE: the wide start-set roll for new gen 2 worlds

var seed: int = 0
var tick: int = 0
var world
var rng := RandomNumberGenerator.new()   # the only randomness source in the sim

# MP-CORE (net/MP_CONTRACT.md 2): players[pid], index == pid, never reordered or reused; a fresh Sim holds player 0.
# `acting` is the pid whose command or per-player phase is running, 0 at every other moment (read-only; Sim moves
# it only through _enter_player / _leave_player). The compat fields below (colony, explore, orders, trade, families,
# hero, hero_x ... pack, game_over) are plain fields holding the acting player's values: reads and writes cost nothing.
# The hero values (hero_x ... pack) do NOT write through: `_flush_hero()` copies them into players[acting].hero when
# Sim switches away from that player, at phase boundaries, before the shared phases and at the end of a step with two
# or more players, so players[p].hero is current at phase boundaries and inside shared phases; with one player only
# where something reads it (net/MP_CONTRACT.md, changes 11). The rare
# ones (colony, explore, orders, trade, families, hero, game_over) still write through to the Player.
var players: Array = []
## v0.2.3 JOINSPREAD: friends on their way in (a player_join with "spread": the host's mid-game joins), first come
## first served: {"pid", "name", "civ", "color", "ls": Player.spread_new}. The head's landing search runs one
## Player.spread_step a tick (the first in the join's own command) and lands it (add_player) on the tick it answers.
## Saved under the optional key "joining" (absent = nobody on the way).
var joining: Array = []
## fix13 #3: pids whose landing search found no site, in the order they failed (each in the numbering of the moment it
## failed). Not state (never saved or hashed): Lockstep.run_next takes it after every turn (take_join_failed) and
## moves its roster the same way the queue moved (net/MP_CONTRACT.md "A landing that fails").
var join_failed: Array = []
## SPACE: a world new_world started (nobody had a colony in it): {"x", "y": the landing it was made round (its landmass
## is gen.home_land), "cit", "sandbox", "instant": the rules of the first colony that lands}. Empty in every other
## world; saved and hashed only when set (optional key "land_rules").
var land_rules: Dictionary = {}
## SPACE: the players who are in the game but whose hero is on another planet or aboard a ship: {pid: true}. The Universe
## sets it before every step from its own saved state; never saved or hashed here. Empty in a game without space.
var afar := {}
## SPACE: what goes on over the planets (space/orbit.gd) and which of them this one is. Set by the Universe, never saved or
## hashed here; null in a game without one.
var sky = null
var sky_id := -1
## SPACE, Hard only, set beside `afar`: who is not defeated here: {pid: true} = a town of his lives on another planet,
## {pid: false} = none does, but home (a shared world) gets people again by itself (_relief): he stays down until then.
## `homeward`: those of them whose knock-out ends this tick (universe.gd takes them to the living town).
var kept := {}
var homeward: Array = []
var _acting := 0
var _act = null           # players[_acting]
var _ah: Hero = null      # _act.hero, typed (_flush_hero is one direct method call)
var acting: int:
	get:
		return _acting
	set(_v):
		push_warning("Sim.acting is read-only: refused")

# Hero, in fixed-point SUB units. x wraps to [0, WORLD_W_SUB). (Compat: the acting player's Hero.)
var hero = null:
	set(v):
		hero = v
		if _act != null:
			_act.hero = v
			_ah = v
var hero_x: int = 0
var hero_y: int = 0
var prev_x: int = 0     # position at the start of the last tick (for render interpolation)
var prev_y: int = 0
var move_dx: int = 0    # current movement intent, -1..1 per axis
var move_dy: int = 0
var gait := "walk"      # "walk" / "sprint" / "sneak" (from the move command; HERO_GAIT_PCT)

# Time controls are sim state too (set via commands) so they replay identically.
var paused: bool = false
var speed: int = 1

var difficulty: int = Defs.Difficulty.CHILL   # part B's new-game picker sets it (command "difficulty")
var colony:                                   # sim/colony.gd: stockpile, buildings, colonists (compat: acting player's)
	set(v):
		colony = v
		if _act != null: _act.colony = v
var hero_gather: int = -1                    # tile key the hero is gathering by hand, -1 = none
var hero_work: int = 0                       # ticks spent on it
var hero_dig: int = -1                       # lane v021-qol2: the tile the last gather command said to dig out (its "dig" flag), -1 = none

# Stage 1B: day/night, weather, hero health and combat, creatures, exploration.
var day_time: int = Defs.START_DAY_TIME   # ticks since sunrise, 0..DAY_TICKS-1
var day: int = 1
var storm_t: int = 0                      # ticks left of the current storm (0 = clear)
var storm_next: int = Defs.STORM_FIRST    # tick the next storm hits
# Lane sun-l1 (sim/sun.gd): the real sun. Off: one shared clock (day_time) for the whole planet, as before. On: day_time
# is the time at longitude 0 and every colony, hero and creature reads its own LOCAL time (local_time_at). The econ,
# citizens, market and contracts stay on the planet clock. Saved and hashed only once set (older hashes unchanged).
var sun_on := false                       # new worlds: Defs.SUN_NEW_WORLDS; running worlds: the host's one-way "/sun on"
var sun_pending := false                  # "/sun on" ran: the sun comes on at the next planet day boundary
var sun_since := 0                        # tick the sun came on (players already here get their first-night grace from it)
# Lane sun-l3: live weather (sim/weather.gd). Off = the old planet-wide storm, bit for bit. Hashed and saved only once
# switched ("wx"; save v9). On: storm_t stays 0 and storm_next is parked at WX_NO_STORM.
const WX_NO_STORM := 1 << 40
var weather_on := false                  # new worlds: WD.WEATHER_NEW_WORLDS; running worlds: the host's one-way "/weather on"
var wx_pending := false                  # "/weather on" ran: live weather starts at the next epoch boundary
var wx_since := 0                        # tick it came on
var wx_cal := 0                          # calendar offset: season day = (tick + wx_cal) / DAY_TICKS
var wx_force := PackedInt32Array()       # cheat-forced systems (Weather.F_N ints each); hashed / saved while non-empty
var wxs = null:                          # Weather.State: the systems and the env table (derived; rebuilt on load)
	set(v):
		wxs = v
		wx_at = Weather.STALE
		wx_gen = -1
var wx_at := Weather.STALE               # derived, set by Weather.refresh: the aligned tick the table is good from (for
var wx_gen := -1                         # WD.REFRESH ticks), its stamp id (-1 = every colony works its fields out anew)
var wx_day := -1                         # and the day it was made
var hero_hp: int = Defs.HERO_HP
var hero_down: int = 0                   # ticks until the knocked-out hero respawns (0 = up)
var hero_calm: int = 0                   # ticks since the hero last took damage
var hero_cold: int = 0                   # seconds the hero has been out in the night cold
var hero_cd: int = 0                     # ticks until the hero can swing again
var hero_swing: int = 0                  # ticks left of the current swing (view)
var hero_guard: int = 0                  # QA-1: ticks of respawn calm left (no stalker target; no damage in its first HERO_RESPAWN_GUARD ticks)
var hero_stuck: int = 0                  # QA-1: ticks the hero has pushed without moving (unstick check)
var hero_air: int = 0                    # breath used swimming (Hero.air; hashed and saved only when non-zero)
# Lane planet-rules (derived from the world's params by _reset_survival; never saved or hashed; plain at home):
var pl_walk := 100                       # walking speed in per cent (gravity)
var pl_work := 100                       # outdoor work in per cent (air)
var pl_air := 0                          # PlanetRules.GOOD / THIN / TOXIC
var air_ships := {}                      # toxic planets: pid -> tiles of his standing ships (Universe._sync_afar, every tick)
var pl_storm := 100                      # weather systems born, in per cent
var attack_on: bool = false              # attack intent (held), from the "attack" command
var attack_id: int = 0                   # preferred target creature (0 = nearest in reach)
var game_over: bool = false:              # Hard only: every colonist dead and the hero down (= acting player's defeated)
	set(v):
		game_over = v
		if _act != null: _act.defeated = v
var explored := {}                        # chunk key -> explored cell bits (= explore.masks; map view; repointed)
var explore:                              # mapfog: sim/explore.gd (vision, last-seen terrain, waypoints)
	set(v):
		explore = v
		if _act != null: _act.explore = v
var creatures                             # sim/creatures.gd
var army                                  # stage 5: sim/army/army.gd (unit rows, squads); empty = ~0 cost
var raids                                 # army wave 1: sim/army/raids.gd; no camps or raids = unsaved, unhashed
var relations                             # army wave 1: sim/army/relations.gd; unhashed until relations.hashed()
var defences                              # army wave 1: sim/army/defences.gd; none placed = unsaved, unhashed, never ticked
var _rel_came := 0           # orbit-3: relations.came_key the tables were built for (derived, with _rel_key)
var _rel_key := -1                        # relations.gd H3: matrix_key the army's tables were built for (derived; -1 = never synced)
var _walls_on := false                    # army wave 1: some colony has a wall piece (derived: the army sees walls)
var _def_gate: Array = [1]                # army-perf-n1: defences.gate (shared Array; [0] == 0 = no piece ever: step skips is_empty())
var _bail_wait := false                   # v0.2.1 L5: a crewed player vehicle died this tick (never saved: cleared the same tick)
var letters = null                        # lane letters: sim/letters.gd; null = no letter ever = unsaved, unhashed, never ticked
var deals = null            # civs-b1 (sim/deals.gd): trade deals between players; null until the first "deal" command
## v0.2.3 transport (sim/transport/API.md 1, read by game/vessel_layer.gd): null = no port ever = unsaved, unhashed,
## never ticked, so games without one keep their hashes. Ports, lines and sim events (API.md 3, 5) are lane D.
var transport = null
var civs                                  # lane civs: sim/civs/civs.gd, other civilizations (exist from day 1)
var fx: Array = []                        # stage 3: view-only effects (fires, lightning, repairs); never saved or hashed
var events: Array = []                    # view-only messages for toasts (not saved, not hashed)
var event_to: Array = []                  # MP-CORE: recipient pid per `events` entry, -1 = everyone (view-only)
var answers: Array = []                   # which of them refuse an order: their words, see answer() (view-only too)
var view_rev := 0                         # mapfog: +1 per applied command; view caches (minimap) skip work while tick and this stand (not saved, not hashed)

# Stage 2: the hero's pack (DESIGN "Hero carrying"). Resource id (Defs.RES_IDS) -> count, only
# non-zero entries. Hand-gathering and hunting fill it; deposit/withdraw at storage buildings.
# (Compat: the acting player's hero.pack; _flush_hero stores this Dictionary object there.)
var pack := {}

var ahead_tick := -1     # way-cheap: the tick a piece of a way was worked out ahead in (Colony._ahead_turn); not saved or hashed
var ahead_kind := 0      # way-cheap: what that piece was (0 a question, 1 a search); not saved or hashed
var ahead_want := PackedInt32Array([-9, -9])   # way-cheap: the last tick each kind was refused in; not saved or hashed
var look_tick := -1       # stone-dry: the tick a town's look for rock did its dear step on (Colony._tick_look); not saved or hashed
var _queue: Array = []   # pending command dictionaries, in arrival order
var net_out = null        # lane lockstep: a Callable while a multiplayer world runs (net/lockstep.gd); not saved or hashed
static var prof_on := false   # simfix4 (balance tooling): time step()'s parts into `prof` (usec, last step): [commands,
static var prof := PackedInt64Array([0, 0, 0, 0, 0, 0, 0])   # creatures.refresh, hero, clock + weather, creatures.step + army.tick,
static var prof_cmd := ""     # colony.step, the rest (explore, civs, orders, families)]; prof_cmd: the slowest command ("type usec")
var ground:                 # lane hauling: = colony.ground (sim/hauling.gd); saved as the optional "ground" key
	get:
		return colony.ground if colony != null else null
var orders:                 # lane orders (sim/orders.gd); saved as the optional "orders" key, hashed when not empty
	set(v):
		orders = v
		if _act != null: _act.orders = v
var families:               # lane families (sim/families.gd): ages, births, migrants; = colony.families; optional "families" key
	set(v):
		families = v
		if _act != null: _act.families = v
var diplo = null            # civs-c1 (sim/civs/diplo.gd): agreements with civs; null until the first "diplo" command
var civ_war = null          # war-l1 (sim/civs/civ_war.gd): civs that march on a player; always there, saved and hashed only with rows
var town_fight = null       # war-l4 (sim/civs/town_fight.gd): player soldiers in a civ's town; the same rule
var held_towns = null       # war-l6 (sim/civs/held_towns.gd): towns players keep; the same rule
var drops = null            # orbit-3 (sim/space/drops.gd): soldiers who came down from orbit; the same rule
var _dip_key := 0           # _wars_on() the army tables were built for (derived, with _rel_key)
var trade:                  # lane trade (sim/trade.gd): met civs, caravans, deals; optional "trade" key, hashed when it has state
	set(v):
		trade = v
		if _act != null: _act.trade = v

func _init() -> void:
	players = [Player.new(0)]
	_enter_player(players[0])

## Colonies point at each other through `others` (a RefCounted cycle with two or more players): break it when the
## Sim goes, so a dropped multiplayer Sim frees its colonies. The army and its defences point at each other too
## (army.defences / defences.army): break that as well, or every Sim leaks its army, defences and world at exit.
## net-left: with two or more players and a wall piece anywhere, defences.walls is a WallsView over all the players, and
## each of their colonies points back at the defences.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for p in players:
			if p.colony != null:
				p.colony.others = []
		if defences != null:
			defences.set_army(null)
			defences.set_walls(null)

# --- Players (MP-CORE, net/MP_CONTRACT.md 2) ---------------------------------------------

## Make p the acting player: repoint every compat field at p (returns at once when p already acts). The player
## being left gets its live hero values back first (_flush_hero). With `_act` null during the repoint the
## remaining setters skip their write-through.
func _enter_player(p) -> void:
	if p == _act:
		return
	if _ah != null:
		_flush_hero()
	_acting = p.pid
	_act = null
	_ah = null
	var h = p.hero
	hero = h
	colony = p.colony
	explore = p.explore
	explored = p.explore.masks if p.explore != null else {}
	orders = p.orders
	trade = p.trade
	families = p.families
	hero_x = h.x
	hero_y = h.y
	prev_x = h.prev_x
	prev_y = h.prev_y
	move_dx = h.move_dx
	move_dy = h.move_dy
	gait = h.gait
	hero_gather = h.gather
	hero_work = h.work
	hero_dig = h.dig
	hero_hp = h.hp
	hero_down = h.down
	hero_calm = h.calm
	hero_cold = h.cold
	hero_cd = h.cd
	hero_swing = h.swing
	hero_guard = h.guard
	hero_stuck = h.stuck
	hero_air = h.air
	attack_on = h.attack_on
	attack_id = h.attack_id
	pack = h.pack
	game_over = p.defeated
	_ah = h
	_act = p

## The acting player's live compat hero values into its Hero (one call; net/MP_CONTRACT.md, changes 11).
func _flush_hero() -> void:
	if _ah != null:
		_ah.put(hero_x, hero_y, prev_x, prev_y, move_dx, move_dy, gait, hero_gather, hero_work, hero_hp, hero_down,
			hero_calm, hero_cold, hero_cd, hero_swing, hero_guard, hero_stuck, attack_on, attack_id, pack, hero_air)
		_ah.dig = hero_dig

## Back to player 0 (the acting player between steps, in shared phases, views and tests).
func _leave_player() -> void:
	_enter_player(players[0])

## A fresh roster of one: player 0 (new_game, from_dict).
func _reset_players() -> void:
	for q in players:   # a reused Sim (new_game / from_dict again): break the old colonies' `others` cycle first
		if q.colony != null:
			q.colony.others = []
	players = [Player.new(0)]
	_enter_player(players[0])

## SPACE: the colony the world's rules are read from (sandbox, citizens, instant build, the sun's first dawn): player
## 0's, else the first player that has one, else null (nobody has landed here yet).
func rules_colony():
	for p in players:
		if p.colony != null:
			return p.colony
	return null

## SPACE: a player who is in this world without a colony (a friend whose colony is on another planet): a hero at `at`,
## its own explore map and orders, colony, families and trade null. No protection, no camps, no landing party. null when
## Player.MAX are in or colonies are still on their way (their pids are taken).
func add_visitor(p_name: String, p_civ: String, p_color: int, at: Vector2i):
	var pid := players.size()
	if pid >= Player.MAX or not joining.is_empty():
		return null
	var p = Player.new(pid)
	p.name = p_name
	p.civ = p_civ
	p.color = clampi(p_color, 0, Player.COLORS.size() - 1)
	p.joined = tick
	p.explore = Explore.new()
	players.append(p)
	var was := _acting
	_enter_player(p)
	_place_visitor(at)
	_enter_player(players[was])
	return p

## SPACE: a player who is in the game but has never been on this planet: listed under his number, his hero nowhere here,
## his map black. null as add_visitor.
func add_absent(p_name: String, p_civ: String, p_color: int):
	var p = add_visitor(p_name, p_civ, p_color, Vector2i(int(land_rules.get("x", 0)), int(land_rules.get("y", 0))))
	if p != null:
		_leave_map(p)
	return p

func _leave_map(p) -> void:
	set_present(p.pid, false)
	p.explore = Explore.new()
	p.explore.hero_on = false
	if p == _act:
		explore = p.explore
		explored = p.explore.masks

## The acting player's hero stands at `at` and sees (no colony: no landing party, no Home waypoint).
func _place_visitor(at: Vector2i) -> void:
	hero_x = posmod(at.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	hero_y = clampi(at.y, 0, Defs.WORLD_H - 1) * Defs.SUB + Defs.SUB / 2
	prev_x = hero_x
	prev_y = hero_y
	_reveal()

## The player with this pid, or null.
func player(pid: int):
	return players[pid] if pid >= 0 and pid < players.size() else null

## In the game: his hero on this map, or on another planet or aboard a ship (afar). What concerns a player's TOWN asks
## this (who marches on it, the animals round it), what concerns his hero asks `present`. The same without space.
func online(pid: int) -> bool:
	return pid >= 0 and pid < players.size() and (players[pid].present or afar.has(pid))

## JOINSPREAD: one step of the first arriving friend's landing search; lands it on the tick the search answers.
## fix13 #3: a search that answers "no site" inside the join's own command (in_cmd) is only marked ("fail", saved and
## hashed); the next step() takes it out. So a failure always happens in step(), after every SYS command of its turn,
## and every roster command the host numbers between turns already sees it (net/MP_CONTRACT.md).
func _join_step(in_cmd := false) -> void:
	var j: Dictionary = joining[0]
	var at: Vector2i = Vector2i(-1, -1) if bool(j.get("fail", false)) else Player.spread_step(self, j["ls"])
	if at == Player.SPREAD_WAIT:
		return
	if at.x < 0 and in_cmd:
		j["fail"] = true
		return
	joining.pop_front()
	if at.x < 0 or int(j["pid"]) != players.size():
		_join_failed(int(j["pid"]))
		return
	var pid := int(j["pid"])
	add_player(String(j["name"]), String(j["civ"]), int(j["color"]), at)
	if bool(j.get("off", false)) and player(pid) != null:   # its player left while it was on the way
		set_present(pid, false)
		if relations != null:
			relations.set_presence(pid, false, tick)
			raids.set_presence(pid, false, tick)

## fix13 #3: the head of the queue found no site (it is already popped): nothing lands for it, and every colony behind
## it moves up one pid (pids stay players.size() + place in the queue, so each still lands at its pid). Their searches
## have not started (only the head searches): each gets a fresh one under its new pid. join_failed tells Lockstep.
func _join_failed(pid: int) -> void:
	push_warning("Sim: no landing site for player %d" % pid)   # (as add_player's: the colony never lands)
	join_failed.append(pid)
	for i in joining.size():
		var k: Dictionary = joining[i]
		var np := players.size() + i
		if int(k["pid"]) != np:
			k["pid"] = np
			k["ls"] = Player.spread_new(np)
	event("A colony on its way found no place to land.")

## fix13 #3: the failed landings since the last call (Lockstep.run_next, once per turn), oldest first; clears them.
func take_join_failed() -> Array:
	var a := join_failed
	join_failed = []
	return a

## True while colony `pid` is on its way in (its landing search still running).
func arriving(pid: int) -> bool:
	for j: Dictionary in joining:
		if int(j["pid"]) == pid:
			return true
	return false

## The pid the next new colony gets: after every landed and arriving one.
func next_pid() -> int:
	return players.size() + joining.size()

## True once the world is multiplayer: a second player, or player 0 named (the save then carries "players").
func mp_world() -> bool:
	return players.size() > 1 or players[0].name != ""

## A new player lands (net/MP_CONTRACT.md 2). null when Player.MAX are in or no landing site is found.
## `at` (tests, bench) or Player.pick_landing. Builds the colony like new_game (the landing party), copying the
## world's rules from player 0's colony (difficulty, sandbox, citizens on/off).
func add_player(p_name: String, p_civ: String, p_color: int, at := Vector2i(-1, -1)):
	var pid := players.size()
	if pid >= Player.MAX:
		return null
	var spot: Vector2i = at if at.x >= 0 else Player.pick_landing(self, pid)
	if spot.x < 0:
		push_warning("Sim.add_player: no landing site for player %d" % pid)
		return null
	var p = Player.new(pid)
	p.name = p_name
	p.civ = p_civ
	p.color = clampi(p_color, 0, Player.COLORS.size() - 1)
	p.joined = tick
	p.present = true
	players.append(p)
	_found_colony(p, spot)
	if relations != null:
		relations.colony_founded(pid, tick)   # relations.gd H2: founding starts the 2-day protection
	if raids != null and p.colony != null:
		raids.set_colony(pid, p.colony.home.x, p.colony.home.y, 0, 0, tick, false)   # raids.gd H3 founding
	event(("%s (the %s) has landed." % [p_name, p_civ]) if p_civ != "" else "%s has landed." % p_name)
	return p

## The founding body (add_player; a Hard restart after elimination, relations.gd H11): p's hero at `spot`, a fresh
## explore map, the colony with its landing party, families and trade, copying the world's rules from player 0's
## colony (rules_colony; difficulty, sandbox, citizens on/off); then every colony's `others`. The acting player is kept. p must
## not be the acting player when its hero, orders or colony were replaced (_enter_player returns at once then).
func _found_colony(p, spot: Vector2i) -> void:
	var pid: int = p.pid
	var c0 = rules_colony()   # (player 0's whenever it has one)
	var cit: bool = c0.cit_host != null if c0 != null else bool(land_rules.get("cit", false))
	var was := _acting
	_enter_player(p)
	hero_x = spot.x * Defs.SUB + Defs.SUB / 2
	hero_y = spot.y * Defs.SUB + Defs.SUB / 2
	prev_x = hero_x
	prev_y = hero_y
	explore = Explore.new()
	explored = explore.masks
	colony = Colony.new(world, rng)
	colony.pid = pid
	colony.difficulty = difficulty
	colony.events = events
	colony.event_to = event_to
	colony.fx = fx
	colony.creatures = creatures
	colony.defences = defences   # army wave 1 (defences H9 restock jobs; runtime ref, not saved)
	colony.supply = army.supply if army != null else null   # wire-c H1b: supply H5 turret restock jobs (runtime ref, not saved here)
	colony.orders = orders
	colony.civs = civs
	colony.port_host = self   # v0.2.3 transport (API.md 2): port add/remove hooks; inert while transport is null
	var cit_h = CitHost.new().pre(self) if cit else null
	colony.land(hero_tile())
	if cit_h != null: cit_h.attach()
	families = Families.new().setup(self)
	trade = Trade.new().setup(self)
	_reveal()
	explore.sync_home(self)
	if c0 != null and c0.sandbox:              # lane sandbox rules, as Sandbox.setup_new after new_game
		Sandbox.enable(self, true)
		colony.instant_build = c0.instant_build
	elif c0 == null and bool(land_rules.get("sandbox", false)):
		Sandbox.enable(self, true)
		colony.instant_build = bool(land_rules.get("instant", false))
	colony.tick = maxi(0, tick - 1)   # lane first-turn: a step's clock between two steps (founded while paused: orders come first). After the landing: its people keep their "born"
	_enter_player(players[was])
	_wire_others()
	_rel_key = 1 if _rel_key > 0 else -1   # the new town's walls have no masks yet: the next _rel_sync sets them, whatever its key (1 is no real key; > 0 = tables are up)

## Every colony's `others`: the other colonies, pid order.
func _wire_others() -> void:
	for p in players:
		var o: Array = []
		for q in players:
			if q != p and q.colony != null:
				o.append(q.colony)
		if p.colony != null:
			p.colony.others = o
	for p in players:   # every colony's change-log mirror again (colony.gd sync_chg)
		if p.colony != null:
			p.colony.sync_chg()

## orbit-3: whose shield clocks run here: he has a town, or soldiers of his came down from orbit, or what he agreed or was
## offered then still stands.
func _keeps_clock(pid: int) -> bool:
	var p = player(pid)
	return p != null and (p.colony != null or relations.keeps_clock(pid))

## Online: the hero stands at home (_safe_spot rules) and sees again; with `stay` (he was gone less than the grace) he
## stands where he left the world, so a dropped line in a fight takes nobody home with a full pack. Offline: the hero leaves the world (not
## moved, no health tick, no damage, not a vision source; intents cleared, pack kept).
func set_present(pid: int, on: bool, stay := false) -> void:
	var p = player(pid)
	if p == null or p.present == on:
		return
	var was := _acting
	_enter_player(p)
	if on:
		if not (stay and (hero_riding() or hero_swim_free(hero_x, hero_y))):
			var spot := _safe_spot()
			hero_x = spot.x * Defs.SUB + Defs.SUB / 2
			hero_y = spot.y * Defs.SUB + Defs.SUB / 2
		prev_x = hero_x
		prev_y = hero_y
		hero_stuck = 0
	else:
		move_dx = 0
		move_dy = 0
		attack_on = false
		attack_id = 0
		hero_gather = -1
		hero_work = 0
		hero_stuck = 0
	explore.hero_on = on                 # (sim/explore.gd, lane mp-core-b: the hero's vision source)
	p.present = on
	_enter_player(players[was])

## pid of the colony owning building `id` (ids are world-unique), -1 none.
func building_owner(id: int) -> int:
	for p in players:
		if p.colony != null and p.colony.building(id) != null:
			return p.pid
	return -1

## pid of the colony owning colonist `id`, -1 none.
func agent_owner(id: int) -> int:
	for p in players:
		if p.colony != null and p.colony.agent(id) != null:
			return p.pid
	return -1

## pid of the building whose footprint covers the tile, -1 none.
func owner_at(x: int, y: int) -> int:
	var id = world.blocked.get(Defs.tkey(x, y))
	return -1 if id == null else building_owner(int(id))

## pid whose Defs.COLONY_RADIUS square round the landing crate holds the tile (wrap-aware), else whose outpost claim
## holds it (v0.2.3, sim/outposts.gd), -1 none; pid order.
func land_owner(x: int, y: int) -> int:
	return Outp.land_owner(self, Vector2i(x, y))

## Start a fresh world. spawn_x / spawn_y >= 0 pick where to search for a landing spot (bench/tests). gen: the world
## gen (1 or 2; 0 = gen_new_worlds). The game's Create New World passes GEN_GAME.
func new_game(world_seed: int, spawn_x: int = -1, spawn_y: int = -1, gen: int = 0) -> void:
	_new_game(world_seed, spawn_x, spawn_y, gen, true)

## SPACE: new_game's world with nobody landed in it: player 0 is a visitor (no colony) standing where new_game would
## have landed it. add_player / add_visitor bring the others. `rules` {"sandbox", "instant"}: for the first colony (the
## later ones copy a colony's, as always); citizens come from citizens_new_worlds, as new_game.
func new_world(world_seed: int, spawn_x: int = -1, spawn_y: int = -1, gen: int = 0, rules := {}) -> void:
	_new_game(world_seed, spawn_x, spawn_y, gen, false)
	land_rules["sandbox"] = bool(rules.get("sandbox", false))
	land_rules["instant"] = bool(rules.get("instant", false))

## SPACE: another planet of this game (Universe.make_body): the surface seed and the settings come from the galaxy, the
## rules from the home planet: {difficulty, sun, weather, cit, sandbox, instant, day, day_time}, never from this machine's own switches.
## Nobody is on it: player 0 is listed as every world needs, absent, and his map of it is black.
## `made` = planet_ground(world_seed, params) when a worker has done it already.
func new_planet(world_seed: int, params: Dictionary, rules: Dictionary, made := {}) -> void:
	difficulty = int(rules.difficulty)
	var m := made if not made.is_empty() else planet_ground(world_seed, params)
	if m.water != null:
		Landing.know_water(m.world.gen, m.water)
	_new_game(world_seed, -1, -1, 2, false, params, rules, m)
	land_rules["sandbox"] = bool(rules.sandbox)
	land_rules["instant"] = bool(rules.instant)
	_leave_map(players[0])
	_set_difficulty(difficulty)

## SPACE: the slow part of new_planet, from the seed and the settings alone: {world, p0, water (is there any in
## reach), spot, civs}. It may run on
## a worker thread (Rest.tick starts one when a ship leaves): nothing in it reads or writes what the main thread holds,
## after warm_ground(). spot.x < 0 = no such place, _new_game looks on by the older rules and places the peoples itself.
## `stop` (Books.Stop): on = nobody takes the answer any more, it ends early and gives back nothing.
static func planet_ground(world_seed: int, params: Dictionary, stop = null) -> Dictionary:
	var w := World.new(world_seed, 2, Climate.roll_start_set_wide(world_seed) if params.is_empty() else PackedByteArray(), params)
	if stop != null and stop.on:
		return {}
	var p0 := Player.land_point(world_seed, 0, w.gen, stop)
	if stop != null and stop.on:
		return {}
	var out := {"world": w, "p0": p0, "water": null, "spot": Vector2i(-1, -1), "civs": null}
	if not Landing.is_away(w.gen):
		return out
	var f: Dictionary = Landing.find(w, p0.x, p0.y, stop)
	if stop != null and stop.on:
		return {}
	out.water = int(f.water) >= 0
	out.spot = f.spot
	if f.spot.x >= 0:
		w.gen.home_land = w.gen.land_label(f.spot.x, f.spot.y)
		out.civs = Civs.new()
		out.civs.setup_new(world_seed, w, f.spot)
	return out

## ... and the land around `at`, all that a landing there looks at (Landing.NEAR_CHUNKS). Only what World keeps in its
## cache: nothing of the game depends on it. Returns `made`.
static func ground_near(made: Dictionary, at: Vector2i) -> Dictionary:
	if at.x >= 0:
		Landing.make_near(made.world, at)
	return made

## The two tables planet_ground() shares with the main thread, filled before a worker reads them.
static func warm_ground() -> void:
	World.WorldGen.same_ids()
	Biomes.land_mild_table()

func _new_game(world_seed: int, spawn_x: int, spawn_y: int, gen: int, land: bool, params := {}, rules := {}, made := {}) -> void:
	_reset_players()
	seed = world_seed
	tick = 0
	var g := gen if gen > 0 else gen_new_worlds
	# BIO-WIDE: a new gen 2 home planet rolls 8-14 Earth-like biomes (saved as "biomes"; older gen 2 saves keep
	# the 4-6 roll they were made with, see from_dict)
	world = made.world if not made.is_empty() else \
			World.new(seed, g, Climate.roll_start_set_wide(seed) if g >= 2 and params.is_empty() else PackedByteArray(), params)
	rng.seed = _rng_seed(seed)
	var sx := spawn_x
	var sy := spawn_y
	if g >= 2 and spawn_x < 0:
		# BIO-WIDE (Owen 2026-12-10: "completely random"): the first landing searches from a random point anywhere
		# outside the polar ice, drawn from a local rng seeded by (seed, player 0), never sim.rng.
		var p0: Vector2i = made.p0 if not made.is_empty() else Player.land_point(seed, 0, world.gen)   # v0.2.3: reuses the world just built
		sx = p0.x
		sy = p0.y
	if sx < 0:
		sx = rng.randi_range(0, Defs.WORLD_W - 1)
	if sy < 0:
		sy = Defs.WORLD_H / 2 + rng.randi_range(-Defs.WORLD_H / 8, Defs.WORLD_H / 8)
	var spot: Vector2i = made.spot if not made.is_empty() and made.civs != null else _ocean_landing(sx, sy, spawn_x >= 0)
	hero_x = spot.x * Defs.SUB + Defs.SUB / 2
	hero_y = spot.y * Defs.SUB + Defs.SUB / 2
	prev_x = hero_x
	prev_y = hero_y
	move_dx = 0
	move_dy = 0
	gait = "walk"
	paused = false
	speed = 1
	_queue.clear()
	hero_gather = -1
	hero_work = 0
	_reset_survival()
	if not land:
		_new_empty(spot, rules, made.get("civs"))
		return
	colony = Colony.new(world, rng)
	colony.difficulty = difficulty
	colony.events = events
	colony.event_to = event_to   # MP-CORE (colony.pid stays 0)
	colony.fx = fx
	colony.creatures = creatures
	colony.defences = defences   # army wave 1 (defences H9 restock jobs; runtime ref, not saved)
	colony.supply = army.supply if army != null else null   # wire-c H1b: supply H5 turret restock jobs (runtime ref, not saved here)
	orders = Orders.new()        # lane orders
	colony.orders = orders
	var cit_h = CitHost.new().pre(self) if citizens_new_worlds else null   # citizens (lane cit1)
	colony.land(hero_tile())
	sun_on = sun_new_worlds   # lane sun-l1 (off: _reset_survival left the shared clock)
	if sun_on:   # the landing's LOCAL clock starts where the shared one always has: same first dusk, same first night
		day_time = posmod(Defs.START_DAY_TIME - Sun.offset(colony.home.x), Defs.DAY_TICKS)
	if weather_new_worlds:
		_wx_start(false)   # lane sun-l3
	if cit_h != null: cit_h.attach()
	civs = Civs.new()                                   # lane civs: placed from the seed, far from the landing
	civs.setup_new(seed, world, colony.home, self)
	civ_war.bind(civs, difficulty)   # war-l1
	town_fight.bind(civs)   # war-l4
	held_towns.bind(civs)   # war-l6
	colony.civs = civs
	colony.port_host = self   # v0.2.3 transport (API.md 2): port add/remove hooks; inert while transport is null
	families = Families.new().setup(self)   # lane families
	trade = Trade.new().setup(self)   # lane trade
	pack = {}
	_reveal()
	explore.sync_home(self)       # lane qol-wp: the built-in Home waypoint at the landing crate
	relations.colony_founded(0, tick)   # relations.gd H2: the pid-0 colony start (players[0].joined = 0)
	raids.set_colony(0, colony.home.x, colony.home.y, 0, 0, tick, false)   # raids.gd H3 founding (inputs on events)

## new_world's half of _new_game, after the shared start: what new_game sets up besides player 0's colony.
func _new_empty(spot: Vector2i, rules := {}, made_civs = null) -> void:
	land_rules = {"x": spot.x, "y": spot.y, "cit": bool(rules.get("cit", citizens_new_worlds))}
	sun_on = bool(rules.get("sun", sun_new_worlds))
	if rules.has("day"):   # another planet of a running game: its calendar is home's (the weather reads it just below)
		day = int(rules.day)
		day_time = int(rules.day_time)
	elif sun_on:
		day_time = posmod(Defs.START_DAY_TIME - Sun.offset(spot.x), Defs.DAY_TICKS)
	if bool(rules.get("weather", weather_new_worlds)):
		_wx_start(false)
	if made_civs != null:
		civs = made_civs
		civs._sim = weakref(self)
	else:
		civs = Civs.new()
		civs.setup_new(seed, world, spot, self)
	civ_war.bind(civs, difficulty)
	town_fight.bind(civs)   # war-l4, SPACE
	held_towns.bind(civs)   # war-l6
	pack = {}
	_reveal()

func _reset_survival() -> void:
	var pr = PlanetRules.of(world)   # lane planet-rules
	pl_walk = pr.walk_pct
	pl_work = pr.work_pct
	pl_air = pr.air
	pl_storm = pr.storm_pct
	land_rules = {}
	letters = null   # lane letters
	deals = null
	diplo = null
	_dip_key = 0
	civ_war = CivWar.new()
	town_fight = TownFight.new()
	held_towns = HeldTowns.new()
	drops = Drops.new()
	transport = null   # v0.2.3 transport (API.md 1)
	day_time = Defs.START_DAY_TIME
	day = 1
	sun_on = false   # lane sun-l1: from_dict / new_game set it
	sun_pending = false
	sun_since = 0
	weather_on = false   # lane sun-l3: from_dict / new_game set it
	wx_pending = false
	wx_since = 0
	wx_cal = 0
	wx_force = PackedInt32Array()
	wxs = null
	storm_t = 0
	storm_next = Defs.STORM_FIRST
	hero_hp = Defs.HERO_HP
	hero_down = 0
	hero_calm = 0
	hero_cold = 0
	hero_cd = 0
	hero_swing = 0
	hero_guard = 0
	hero_stuck = 0
	hero_air = 0
	attack_on = false
	attack_id = 0
	game_over = false
	explore = Explore.new()                  # mapfog
	explored = explore.masks
	creatures = Creatures.new()
	if defences != null:
		defences.set_army(null)   # the replaced army <-> defences pair would otherwise keep each other alive (see _notification)
	army = Army.new()   # stage 5: fresh army, bound to this world (new_game and from_dict)
	army.attach(self)
	army.sim = null    # no Sim <-> Army RefCounted cycle (it would leak every Sim); tick(self) rebinds it
	raids = Raids.new()   # raids.gd H1 (fresh; DORMANT until the first army event = not saved, not hashed)
	raids.lazy = true     # coordinator Decision 1: dormant camps rebuild on load (raids.rebuild)
	raids.setup(seed, difficulty)
	raids.site_ok = _raid_site_ok(world)         # camp spawns: generated terrain only (a pure function of the seed)
	raids.site_clear = _raid_site_clear(world)   # regrow: current tiles and no building near
	creatures.raids = raids   # raids.gd H12: MP night packs sized by colony_mod_bp (0 while shielded)
	relations = Relations.new()   # relations.gd H1: PvP on by default (the lobby's setting arrives as a host "pvp" command)
	relations.setup(difficulty, true)
	defences = Defences.new()   # defences.gd H1 (fresh; no turret / trap / garrison = not saved, hashed or ticked)
	_def_gate = defences.gate   # army-perf-n1: the shared perf gate (step tests it before defences.is_empty())
	defences.set_army(army)
	defences.pvp_hit_fn = relations.pvp_hit
	defences.building_damage_fn = relations.building_damage
	army.defences = defences   # defences.gd H7 (trap slows, read only while defences.has_slows())
	defences.set_supply(army.supply)   # wire-c H8: turret rounds live in the army's supply (one store, saved once)
	army.on_dead = _on_army_dead   # barracks.gd B4 (a Callable holds the object id, not a reference: no Sim <-> Army cycle)
	army.veh.parts_take = Army.Supply.parts_taker(weakref(self))   # v0.2.1 L8: repair PARTS from the colony (weak: no cycle)
	army.supply.stock_take = Army.Supply.stock_taker(weakref(self))   # v0.2.1 L11 (L8 item 1): home refills draw the colony's stores
	var sim_w: WeakRef = weakref(self)   # v0.2.1 L11 (L9 item 1): raid era from the target colony's tech (weak: no Sim -> Raids cycle)
	raids.colony_era = func(pid: int) -> int:
		var s = sim_w.get_ref()
		if s == null:
			return 0
		var pl = s.player(pid)
		return pl.colony.tech.era() if pl != null and pl.colony != null and pl.colony.tech != null else 0
	for p in players:   # (new_game, add_player and a load set the ref on the colonies they build)
		if p.colony != null:
			p.colony.defences = defences
			p.colony.supply = army.supply   # wire-c H1b
	_rel_came = 0
	_rel_key = -1   # (the fresh army has the default tables; the first sync also sets every walls.shield_mask)
	_walls_on = false
	events.clear()
	event_to.clear()

static func _rng_seed(s: int) -> int:
	return (s * 2654435761 + 0x5bd1e995) & 0x7fffffffffff

## Nearest tile (square rings outward) whose 3x3 neighbourhood is all passable and which
## opens onto at least LANDING_MIN_AREA reachable tiles including forest (QA-1: no landing in
## a tiny pocket with nothing to gather). Tiles of a pocket that failed are skipped after.
## QA-2: the landing also needs LANDING_FOREST_MIN forest tiles within LANDING_FOREST_RADIUS (a woodcutter
## next to the crate has trees to cut; seed 8 landed 40 tiles from the nearest tree). Forest counts come
## from a summed-area table over a box round the start, built in stages (most seeds stop in the first).
## BIO-LAND (gen 2, lead-approved): the LANDING_TEMPERATE_RADIUS box (129 x 129) round the landing must also be at least
## `min_pct` % mild (BIO-WIDE: any biome but Biomes.LAND_HARSH; counted from a second summed-area table). BIO-LAND-3 (lead-approved): none within the
## stages (r < 400): the same search goes on outward to LANDING_WIDE_STAGES (_land_wide; `wide` false skips it, for
## tools); none there either: the passing mild tile with the highest share within the stages (first in search
## order on ties), as before. Gen 1 skips all of it (unchanged).
## Each ring walks only its own tiles (whole top and bottom rows, both ends of the rows between), in the same order
## as filtering the full square (BIO-LAND-3: that filter cost O(r^3) loop steps, ~85 M at r 400).
## OCEANS (gen 2): the first landing goes on a big continent near a coast (world_gen.coast_starts), and that
## landmass becomes world.gen.home_land: every later player, AI colony and bandit camp lands on it (no boats
## before v0.2.1). Derived from the seed and the saved home, never saved. Gen 1 = find_landing as before.
const OCEAN_COAST_MAX := 400   # tiles from the landing to the open sea (test_oceans checks it)
func _ocean_landing(sx: int, sy: int, explicit: bool) -> Vector2i:
	var g = world.gen
	g.home_land = -1
	if g.gen_ver < 2:
		return find_landing(sx, sy)
	if Landing.is_away(g):   # SPACE: the rest of this function is the home planet's rule
		var a: Vector2i = Landing.find(world, sx, sy).spot
		if a.x < 0:
			a = find_landing(sx, sy)
		g.home_land = g.land_label(a.x, a.y)
		return a
	var spot := Vector2i(-1, -1)
	if not explicit or g.is_ocean(sx, sy):
		var fb := Vector2i(-1, -1)
		for st in g.coast_starts(sx, sy, 6, 900, 1280, 3):
			var c := find_landing(st.x, st.y)
			var lab: int = g.land_label(c.x, c.y)
			if lab < 0 or lab != g.land_label(st.x, st.y) or not _land_ring_same(g, c, lab):
				continue
			if fb.x < 0:
				fb = c
			var cd: int = g.coast_dist(c.x, c.y, 7)
			if cd >= 0 and cd <= OCEAN_COAST_MAX:
				spot = c
				break
		if spot.x < 0:
			spot = fb
	if spot.x < 0:
		spot = find_landing(sx, sy)
	g.home_land = g.land_label(spot.x, spot.y)
	return spot

## SPACE: may player `pid` (-1 = the acting one) land on this tile? Keys ok, why, water, wood, room, harsh: see
## Landing.report. Any planet; read only.
func landing_report(x: int, y: int, pid: int = -1) -> Dictionary:
	return Landing.report(self, x, y, players[pid] if pid >= 0 else _act)

## BIO-WIDE: the colony's crate lands up to 6 tiles from the hero (Colony.land), so a coast landing also needs the
## corners of that 13 x 13 box on the same landmass (a landing at the very edge of a labelled area could otherwise
## put the home on an unlabelled tile, outside home_land).
const LAND_HOME_SLACK := 6
func _land_ring_same(g, c: Vector2i, lab: int) -> bool:
	for k in 4:
		var dx := LAND_HOME_SLACK if (k & 1) == 1 else -LAND_HOME_SLACK
		var dy := LAND_HOME_SLACK if (k & 2) == 2 else -LAND_HOME_SLACK
		if g.land_label(c.x + dx, c.y + dy) != lab:
			return false
	return true

func find_landing(sx: int, sy: int, min_pct: int = Defs.LANDING_TEMPERATE_PCT, wide: bool = true) -> Vector2i:
	var bad := {}
	var r0 := 0
	var g2: bool = world.gen_ver >= 2
	var fb := Vector2i(-1, -1)      # BIO-LAND: best below-share landing so far, and its temperate count
	var fb_n := -1
	var mild := Biomes.land_mild_table()
	for r_end: int in Defs.LANDING_SEARCH_STAGES:
		var box := r_end + Defs.LANDING_FOREST_RADIUS
		var sat := _forest_sat(sx, sy, box)
		var tbox := r_end + Defs.LANDING_TEMPERATE_RADIUS
		var tsat := _temperate_sat(sx, sy, tbox) if g2 else PackedInt32Array()
		for r in range(r0, r_end):
			for oy in range(-r, r + 1):
				for ox in range(-r, r + 1, 1 if r == 0 or absi(oy) == r else 2 * r):
					var x := posmod(sx + ox, Defs.WORLD_W)
					var y := sy + oy
					if bad.has(Defs.tkey(x, y)):
						continue
					if world.gen_ver >= 2 and mild[world.biome(x, y)] == 0:   # BIO-WIDE: land in a mild biome
						continue
					if not _clear3(x, y):
						continue
					if _sat_count(sat, box, ox, oy, Defs.LANDING_FOREST_RADIUS - Defs.LANDING_CRATE_SLACK) < Defs.LANDING_FOREST_MIN:
						continue
					if g2:
						var n := _sat_count(tsat, tbox, ox, oy, Defs.LANDING_TEMPERATE_RADIUS)
						if not land_share_ok(n, min_pct):
							if n > fb_n and _open_land(x, y, bad):
								fb_n = n
								fb = Vector2i(x, y)
							continue
					if _open_land(x, y, bad):
						return Vector2i(x, y)
		r0 = r_end
	if g2 and wide:
		var far := _land_wide(sx, sy, r0, min_pct, bad)
		if far.x >= 0:
			return far
	if fb.x >= 0:
		return fb
	return Vector2i(posmod(sx, Defs.WORLD_W), sy)

## BIO-LAND-3 (gen 2, lead-approved): find_landing's search carried on outward from ring `r_from` to the last
## LANDING_WIDE_STAGES radius, with the same tests (mild tile, clear 3x3, LANDING_FOREST_MIN forest within
## reach, the mild share, open land) and the same order (ring, then row, then column). Band by band (stage
## to stage): each band is cut into four strips (top, bottom, left, right) with their own summed-area tables, read
## a chunk row at a time (the forest table only once a strip has a tile past the share, biome and 3x3 tests); the
## band's passing tiles are sorted into ring order and flooded (_open_land, failed pockets into `bad`) in that
## order. Returns the first that opens onto land (the tile the stage loop run out that far would return), else
## (-1, -1). Integer only, fixed order: the same on every OS and for every peer.
func _land_wide(sx: int, sy: int, r_from: int, min_pct: int, bad: Dictionary) -> Vector2i:
	var need: int = (min_pct * LAND_BOX_AREA + 99) / 100      # n >= need  <=>  land_share_ok(n, min_pct)
	var rmax: int = Defs.LANDING_WIDE_STAGES[-1]
	var span := 2 * rmax + 1
	var ra := r_from
	for rb: int in Defs.LANDING_WIDE_STAGES:
		if rb <= ra:
			continue
		var keys := PackedInt64Array()   # (ring, row, column) packed so that sorting gives the search order
		for st: Array in [[-(rb - 1), -(rb - 1), 2 * rb - 1, rb - ra], [-(rb - 1), ra, 2 * rb - 1, rb - ra],
				[-(rb - 1), -(ra - 1), rb - ra, 2 * ra - 1], [ra, -(ra - 1), rb - ra, 2 * ra - 1]]:
			keys.append_array(_land_strip(sx, sy, st[0], st[1], st[2], st[3], need, rmax))
		keys.sort()
		for k: int in keys:
			var x := posmod(sx + k % span - rmax, Defs.WORLD_W)
			var y: int = sy + (k / span) % span - rmax
			if bad.has(Defs.tkey(x, y)):
				continue
			if _open_land(x, y, bad):
				return Vector2i(x, y)
		ra = rb
	return Vector2i(-1, -1)

## BIO-LAND-3: _land_wide's tests over the strip of w x h offsets from (sx + ox0, sy + oy0); returns every tile that
## passes all but the open-land flood as (ring * span + oy + rmax) * span + ox + rmax (span = 2 * rmax + 1).
func _land_strip(sx: int, sy: int, ox0: int, oy0: int, w: int, h: int, need: int, rmax: int) -> PackedInt64Array:
	var keys := PackedInt64Array()
	if w <= 0 or h <= 0:
		return keys
	var trad: int = Defs.LANDING_TEMPERATE_RADIUS
	var td := 2 * trad + 1
	var tw := w + 2 * trad + 1          # temperate table row length (the strip plus trad each side, plus the zero column)
	var tsat := _rect_sat(sx + ox0 - trad, sy + oy0 - trad, w + 2 * trad, h + 2 * trad, false)
	var frad: int = Defs.LANDING_FOREST_RADIUS - Defs.LANDING_CRATE_SLACK
	var fd := 2 * frad + 1
	var fw := w + 2 * frad + 1
	var fsat := PackedInt32Array()
	var span := 2 * rmax + 1
	var mild := Biomes.land_mild_table()
	for j in h:
		var t0 := j * tw
		var t1 := (j + td) * tw
		var oy := oy0 + j
		var y := sy + oy
		for i in w:
			if tsat[t1 + i + td] - tsat[t1 + i] - tsat[t0 + i + td] + tsat[t0 + i] < need:
				continue
			var x := sx + ox0 + i
			if mild[world.biome(x, y)] == 0 or not _clear3(x, y):
				continue
			if fsat.is_empty():
				fsat = _rect_sat(sx + ox0 - frad, sy + oy0 - frad, w + 2 * frad, h + 2 * frad, true)
			var f0 := j * fw
			var f1 := (j + fd) * fw
			if fsat[f1 + i + fd] - fsat[f1 + i] - fsat[f0 + i + fd] + fsat[f0 + i] < Defs.LANDING_FOREST_MIN:
				continue
			var ox := ox0 + i
			keys.append((maxi(absi(ox), absi(oy)) * span + oy + rmax) * span + ox + rmax)
	return keys

## BIO-LAND-3: summed-area table over the w x h tiles from (x0, y0), x wrapping: (w + 1) * (h + 1) ints, row-major,
## entry [j][i] = matching tiles in local rows < j and columns < i. `forest`: Terrain FOREST (rows off the map have
## none, as world.tile's ICE); else mild biome (BIO-WIDE: not harsh; rows off the map read the edge row, as world.biome). Same counts
## as _forest_sat / _temperate_sat, read a chunk row at a time (one cache lookup per 32 tiles).
func _rect_sat(x0: int, y0: int, w: int, h: int, forest: bool) -> PackedInt32Array:
	var n := Defs.CHUNK_SIZE
	var sw := w + 1
	var hit := Biomes.land_mild_table()      # biome: mild ids (BIO-WIDE); forest: the FOREST id only
	if forest:
		hit = PackedByteArray()
		hit.resize(256)
		hit[Defs.Terrain.FOREST] = 1
	var sat := PackedInt32Array()
	sat.resize(sw * (h + 1))
	for j in h:
		var y := y0 + j
		var up := j * sw
		var at := up + sw
		if forest and (y < 0 or y >= Defs.WORLD_H):
			for i in w:
				sat[at + i + 1] = sat[up + i + 1]
			continue
		var yy := clampi(y, 0, Defs.WORLD_H - 1)
		var ly := (yy % n) * n
		var row := 0
		var i := 0
		while i < w:
			var wx := posmod(x0 + i, Defs.WORLD_W)
			var lx := wx % n
			var c: PackedByteArray = world.get_chunk(wx / n, yy / n) if forest else world.biome_chunk(wx / n, yy / n)
			var k := ly + lx
			var stop := i + mini(n - lx, w - i)
			while i < stop:
				if hit[c[k]] == 1:
					row += 1
				i += 1
				k += 1
				sat[at + i] = sat[up + i] + row
	return sat

## BIO-LAND: tiles in the LANDING_TEMPERATE_RADIUS landing box (129 x 129 = 16641).
const LAND_BOX_AREA := (2 * Defs.LANDING_TEMPERATE_RADIUS + 1) * (2 * Defs.LANDING_TEMPERATE_RADIUS + 1)

## BIO-LAND: `n` mild (BIO-WIDE: not harsh) tiles in the landing box make at least `min_pct` % of it (integer math).
static func land_share_ok(n: int, min_pct: int = Defs.LANDING_TEMPERATE_PCT) -> bool:
	return n * 100 >= min_pct * LAND_BOX_AREA

## BIO-LAND: mild (BIO-WIDE: not harsh) tiles in the landing box round (x, y), for tools and tests (whole percent: n * 100 / LAND_BOX_AREA).
func landing_temperate(x: int, y: int) -> int:
	var tsat := _temperate_sat(x, y, Defs.LANDING_TEMPERATE_RADIUS)
	return _sat_count(tsat, Defs.LANDING_TEMPERATE_RADIUS, 0, 0, Defs.LANDING_TEMPERATE_RADIUS)

## BIO-LAND: _forest_sat's layout, counting mild (BIO-WIDE: not Biomes.LAND_HARSH) biome tiles (gen 2 only).
func _temperate_sat(sx: int, sy: int, box: int) -> PackedInt32Array:
	var w := 2 * box + 2
	var sat := PackedInt32Array()
	sat.resize(w * w)
	var mild := Biomes.land_mild_table()
	for j in range(1, w):
		var row := 0
		var y := sy - box + j - 1
		for i in range(1, w):
			if mild[world.biome(sx - box + i - 1, y)] == 1:
				row += 1
			sat[j * w + i] = sat[(j - 1) * w + i] + row
	return sat

## Summed-area table of forest tiles over the square of radius `box` round (sx, sy): (2*box+2)^2 ints,
## row-major, entry [j][i] = forest tiles in local rows < j and columns < i.
func _forest_sat(sx: int, sy: int, box: int) -> PackedInt32Array:
	var w := 2 * box + 2
	var sat := PackedInt32Array()
	sat.resize(w * w)
	for j in range(1, w):
		var row := 0
		var y := sy - box + j - 1
		for i in range(1, w):
			if world.tile(sx - box + i - 1, y) == Defs.Terrain.FOREST:
				row += 1
			sat[j * w + i] = sat[(j - 1) * w + i] + row
	return sat

## Forest tiles in the square of radius `rad` round offset (ox, oy) from the table's centre.
static func _sat_count(sat: PackedInt32Array, box: int, ox: int, oy: int, rad: int) -> int:
	var w := 2 * box + 2
	var x0 := clampi(ox - rad + box, 0, w - 1)
	var x1 := clampi(ox + rad + box + 1, 0, w - 1)
	var y0 := clampi(oy - rad + box, 0, w - 1)
	var y1 := clampi(oy + rad + box + 1, 0, w - 1)
	return sat[y1 * w + x1] - sat[y0 * w + x1] - sat[y1 * w + x0] + sat[y0 * w + x0]

## True if a 4-way flood from (x, y) reaches LANDING_MIN_AREA tiles and a forest tile, or
## LANDING_FLOOD_MAX tiles (open land); otherwise (a closed pocket) its tiles go into `bad`.
func _open_land(x: int, y: int, bad: Dictionary) -> bool:
	var seen := {Defs.tkey(x, y): true}
	var open: Array = [Vector2i(x, y)]
	var forest: bool = world.tile(x, y) == Defs.Terrain.FOREST
	var i := 0
	while i < open.size() and seen.size() < Defs.LANDING_FLOOD_MAX:
		if forest and seen.size() >= Defs.LANDING_MIN_AREA:
			return true
		var q: Vector2i = open[i]
		i += 1
		for dd: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nx := posmod(q.x + dd.x, Defs.WORLD_W)
			var ny: int = q.y + dd.y
			var k := Defs.tkey(nx, ny)
			if seen.has(k) or not world.passable(nx, ny):
				continue
			seen[k] = true
			forest = forest or world.tile(nx, ny) == Defs.Terrain.FOREST
			open.append(Vector2i(nx, ny))
	if seen.size() >= Defs.LANDING_FLOOD_MAX or (forest and seen.size() >= Defs.LANDING_MIN_AREA):
		return true                   # open land (forest somewhere), or a big enough valley with forest
	bad.merge(seen)                   # a closed pocket: none of its tiles will do
	return false

## A row near the middle of the map with open land across the seam (x = W-half .. half-1),
## for tests and the bench that need the colony right on the seam.
static func seam_row(w, half: int = 8, rows: int = 10) -> int:
	for y in range(Defs.WORLD_H / 2, Defs.WORLD_H - Defs.POLAR_BAND - 200):
		var ok := true
		for dy in rows:
			for x in range(-half, half):
				if not w.passable(x, y + dy):
					ok = false
					break
			if not ok:
				break
		if ok:
			return y + rows / 2
	return Defs.WORLD_H / 2

func _clear3(x: int, y: int) -> bool:
	for oy in range(-1, 2):
		for ox in range(-1, 2):
			if not world.passable(x + ox, y + oy):
				return false
	return true

# --- Commands -------------------------------------------------------------------

func enqueue(cmd: Dictionary) -> void:
	if net_out != null:          # lane lockstep: multiplayer; the command travels first and comes back via enqueue_net
		net_out.call(cmd)
		return
	_queue.append(cmd)

## Lane lockstep (net/lockstep.gd): a command every machine agreed on, for this tick, in the agreed order.
func enqueue_net(cmd: Dictionary) -> void:
	_queue.append(cmd)

func pending_count() -> int:
	return _queue.size()

## Apply every queued command due at or before the current tick (late ones apply now).
## Called at the start of step(), and by the clock while paused so "unpause" can land.
func apply_due() -> void:
	if _queue.is_empty():
		return
	var was := Look.on   # lane look-pure: a command decides, also when it runs between two steps (paused, lockstep)
	Look.on = Look.STEP
	var keep: Array = []
	var worst := -1
	for cmd in _queue:
		if int(cmd.get("tick", 0)) <= tick:
			var t0 := Time.get_ticks_usec() if prof_on else 0
			_apply(cmd)
			if prof_on and Time.get_ticks_usec() - t0 > worst:
				worst = Time.get_ticks_usec() - t0
				prof_cmd = "%s %d" % [String(cmd.get("type", "")), worst]
		else:
			keep.append(cmd)
	_queue = keep
	if paused:
		_forget_tick()   # no step comes before the next orders, and a save (someone joins) may
		if relations != null and (relations.active() or _rel_key > 0 or _dip_moved()): _rel_sync()   # as his load does
		if not world.fell.is_empty(): Bridges.rescue(self)   # a bridge pulled down in the pause: `fell` is not saved
		if transport != null and not transport._sim_ev.is_empty(): _transport_events()   # his boat is gone: ashore now, the list is not saved
	Look.on = was

## MP-CORE (net/MP_CONTRACT.md 3): route by `by` and the type's scope, then run the command as its player.
## `by` absent = player 0, every scope (single player, tests, replays: today exactly); >= 0 = the sender's pid,
## PLAYER commands only, the sender present; -1 = the host's system list, WORLD and SYS only. Anything else: ignored.
func _apply(cmd: Dictionary) -> void:
	view_rev += 1   # mapfog
	var ty := String(cmd.get("type", ""))
	var scope := Commands.scope_of(ty)
	if scope == "":
		push_warning("Sim: unknown command %s" % [cmd])
		return
	var who := 0
	var bv = cmd.get("by")
	if bv != null:
		var by := int(bv)
		if by >= 0:
			if scope != Commands.PLAYER or by >= players.size():
				return
			if not players[by].present and not (afar.has(by) and OrderTable.of(ty) == OrderTable.TOWN):   # SPACE: his town listens
				return
			who = by
			if ty == "squad_set" or ty in NAVY_SQ:   # army_order keeps "by": orders_army.gd refuses another player's squad
				cmd = _own_squads(cmd, ty, by)
				if cmd.is_empty():
					return
		elif by != -1 or scope == Commands.PLAYER:
			return
	elif scope == Commands.PLAYER and not players[0].present and afar.has(0) and OrderTable.of(ty) != OrderTable.TOWN:
		return   # SPACE: single player, the hero is on another planet
	if ty == "cheat":                  # WORLD, acting on player "pid" (absent = 0); an unknown pid = no-op
		who = int(cmd.get("pid", 0))
		if who < 0 or who >= players.size():
			return
	_enter_player(players[who])
	if colony != null or ty in NO_COLONY_OK or (ty in SOLDIER_CMDS and _has_men(who)):   # SPACE: a player with no colony here only walks, looks and fights
		_run(ty, cmd)
	_leave_player()

## SPACE: the commands that run for an acting player with no colony in this world (the world's own ones run as player 0,
## who may have none). Everything else needs a colony: it does nothing, on every machine.
const COLONY_CHEATS := ["give", "unlock_tech", "research", "start_fire", "wear", "sandbox", "instant", "unlockall",
	"unlock_all", "charter", "gift", "law"]   # these work on the acting player's colony
const NO_COLONY_OK := ["move", "gather", "attack", "waypoint", "letter_read", "pause", "speed", "difficulty", "cheat",
	"army_spawn", "pvp", "player_join", "player_online", "player_offline", "player_names", "player_banned",
	"world_opened", "towns_home",
	"pact"]                 # (may_deal() in relations.gd says who may: also one whose town is on another planet, or with only soldiers there)
const SOLDIER_CMDS := ["army_order", "army_focus", "squad_set"]   # ... and these while soldiers of his stand here (orbit-3)

## Has player `pid` a living squad on this planet?
func _has_men(pid: int) -> bool:
	if army == null or army.live == 0:
		return false
	var f := Player.faction_of(pid)
	for sq in army.squads.n:
		if army.squads.faction[sq] == f and army.squads.is_live(sq):
			return true
	return false

## navy-n5: one-squad ("sq") ship commands from a player keep only that player's own squad (as squad_set).
const NAVY_SQ := ["ship_order", "unload_at", "return_to_base", "air_order", "ship_board"]

## A copy of an army command from player `by` keeping only that player's own squads ({} = none left).
func _own_squads(cmd: Dictionary, ty: String, by: int) -> Dictionary:
	var f := Player.faction_of(by)
	var fac: PackedInt32Array = army.squads.faction
	var c := cmd.duplicate()
	if ty == "squad_set" or ty in NAVY_SQ:
		var sq := int(c.get("sq", -1))
		return c if sq >= 0 and sq < fac.size() and fac[sq] == f else {}
	var keep: Array = []
	for s in c.get("squads", []):
		var sq := int(s)
		if sq >= 0 and sq < fac.size() and fac[sq] == f:
			keep.append(s)
	if keep.is_empty():
		return {}
	c["squads"] = keep
	return c

## The command's effect, run as the acting player (the compat names are that player's).
func _run(ty: String, cmd: Dictionary) -> void:
	var bad := CmdCheck.refusal(cmd)   # rel-fix-net 2: a field missing, of the wrong type or out of range: nothing runs
	if bad != "":
		answer(bad, _acting)
		return
	if ty.begins_with("cit_"):      # citizens (lane cit1, CITIZENS_CONTRACT 2): the families' government commands
		var why_c: String = colony.cit.apply_command(cmd) if colony.cit != null else "Citizens are off in this world."
		if why_c != "": event(why_c, _acting)
		return
	if ty.begins_with("econ_"):     # stage 4 (ECON_CONTRACT 10 item 6): the economy validates and applies its own commands
		var why: String = Sandbox.econ_command(self, cmd)
		if why != "":
			event(why, _acting)
		return
	if ty in SWIM_NO_BUILD and hero_swimming() and not afar.has(_acting):   # (SPACE: his hero left the planet: where he stood is no matter)
		event("You can't build while swimming.", _acting)   # swim lane: back on land (or a bridge deck) first
		return
	match ty:
		"move":
			move_dx = clampi(int(cmd.get("dx", 0)), -1, 1)
			move_dy = clampi(int(cmd.get("dy", 0)), -1, 1)
			gait = String(cmd.get("gait", "walk"))
			if not Defs.HERO_GAIT_PCT.has(gait):
				gait = "walk"
		"pause":
			paused = bool(cmd.get("on", false))
		"speed":
			speed = clampi(int(cmd.get("value", 1)), 1, 3)
		"place":
			var kind := String(cmd.get("kind", ""))
			var x := int(cmd.get("x", 0))
			var y := int(cmd.get("y", 0))
			var plv := -1   # v0.2.4 wire (doc 3.9): "lv" places a level directly; none (older saves, replays) = L1 as before
			if cmd.has("lv"):
				var pa := Levels.place_as(kind, int(cmd.get("lv", -1)))
				kind = String(pa[0]) if not pa.is_empty() else ""
				plv = int(pa[1]) if not pa.is_empty() else -1
			if kind != "" and placement_error(kind, x, y, plv) == "":
				var pid: int = colony.place_checked(kind, x, y, plv)   # (Sim.placement_error ran Colony's check: simfix4-spikes)
				if colony.sandbox and colony.instant_build and pid != 0:
					colony.debug_complete(pid)   # lane sandbox: Instant build
		"cancel":
			colony.cancel(int(cmd.get("id", 0)))
		"workers":
			colony.set_workers(int(cmd.get("id", 0)), int(cmd.get("n", 0)))
		"gather":
			var gx := int(cmd.get("x", -1))
			var gy := int(cmd.get("y", 0))
			var gk := -1 if gx < 0 else Defs.tkey(gx, gy)
			if gk >= 0 and pack_total() >= pack_limit() and _hero_needs_room(Vector2i(gx, gy)):   # lane hauling
				gk = -1
				_pack_full_msg()
			if gk != hero_gather:
				hero_gather = gk
				hero_work = 0
			hero_dig = gk if int(cmd.get("dig", 0)) != 0 else -1   # lane v021-qol2: only a flagged gather digs a stump
		"difficulty":
			difficulty = clampi(int(cmd.get("value", 1)), 0, Defs.DIFFICULTY_NAMES.size() - 1)
			_set_difficulty(difficulty)
		"attack":
			attack_on = bool(cmd.get("on", false))
			attack_id = int(cmd.get("id", 0))
			if attack_on and hero_swimming():
				event("You can't fight while swimming.", _acting)
		"deconstruct":
			var why: String = colony.deconstruct(int(cmd.get("id", 0)))
			if why != "":
				event("Can't remove that: %s." % why, _acting)
		"pack_deposit":
			_pack_deposit(int(cmd.get("storage_id", 0)), String(cmd.get("res", "")), int(cmd.get("n", -1)))
		"pack_withdraw":
			_pack_withdraw(int(cmd.get("storage_id", 0)), String(cmd.get("res", "")), int(cmd.get("n", -1)))
		# Stage 3 (NOTES "Stage 3 contract"): research, automation rules, roads.
		"research_set":
			var e: String = colony.tech.set_current(String(cmd.get("node", "")))
			if e != "":
				event("Can't research that: %s." % e, _acting)
		"goal":   # lane goal-cards (sim/goals.gd): pick / drop / dismiss / show; a stale pick does nothing
			players[_acting].goals.run(colony, cmd)
		"research_queue":
			var node := String(cmd.get("node", ""))
			match String(cmd.get("op", "add")):
				"add":
					var e: String = colony.tech.queue_add(node)
					if e != "":
						event("Can't queue that: %s." % e, _acting)
				"remove":
					colony.tech.queue_remove(node)
				"clear":
					colony.tech.queue_clear()
		"set_target", "set_restock", "set_priority":
			var rule: String = {"set_target": "target", "set_restock": "restock", "set_priority": "prio"}[String(cmd.type)]
			var e: String = Automation.set_rule(colony, int(cmd.get("id", 0)), rule, int(cmd.get("value" if rule == "prio" else "n", 0)))
			if e != "":
				event("Can't set that: %s." % e, _acting)
		"auto_assign":
			var e: String = Automation.set_auto_assign(colony, bool(cmd.get("on", false)))
			if e != "":
				event("Can't auto-assign: %s." % e, _acting)
		"road":
			var e: String = Industry.road(colony, int(cmd.get("x", 0)), int(cmd.get("y", 0)), int(cmd.get("x2", cmd.get("x", 0))), int(cmd.get("y2", cmd.get("y", 0))))
			if e != "":
				event("Can't lay road: %s." % e, _acting)
		"bridge":   # v0.2.2 (sim/bridges.gd): a public works site over the water a drag crosses bank to bank
			var bkind := String(cmd.get("kind", "bridge_wood"))
			var bx := int(cmd.get("x", 0))
			var by := int(cmd.get("y", 0))
			var bx2 := int(cmd.get("x2", bx))
			var by2 := int(cmd.get("y2", by))
			var be: String = Bridges.error(colony, bkind, bx, by, bx2, by2)
			if be != "":
				event("Can't build a bridge: %s." % be, _acting)
			else:
				var bid: int = Bridges.place(colony, bkind, bx, by, bx2, by2)
				if colony.sandbox and colony.instant_build and bid != 0:
					colony.debug_complete(bid)
		"bridge_upgrade":   # v0.2.2: in place, wood -> stone -> steel
			var ub = colony.building(int(cmd.get("id", 0)))
			var uto := String(cmd.get("to", ""))
			if uto == "" and ub != null:
				uto = Bridges.next_kind(String(ub.kind))
			var ue: String = Bridges.upgrade(colony, int(cmd.get("id", 0)), uto)
			if ue != "":
				event("Can't upgrade that bridge: %s." % ue, _acting)
			elif colony.sandbox and colony.instant_build:
				colony.debug_complete(int(cmd.get("id", 0)))
		"upgrade":   # v0.2.4 LV-B (building-levels 3.2): the government raises one of its buildings a level
			# Online, lockstep stamps "by" with the sender's pid, so it never names a payer here: a player's upgrade is
			# always the government's (households start their own from the citizens sim, never by command).
			var uc: Dictionary = cmd.duplicate()
			uc["by"] = 0
			var lvu: String = Levels.apply_upgrade(colony, uc)
			if lvu != "":
				event("Can't upgrade that: %s." % lvu, _acting)
		"upgrade_cancel":   # v0.2.4 LV-B (building-levels 3.6): stop it; every delivered good goes back to storage
			var cub = colony.building(int(cmd.get("id", 0)))
			var cue := ""
			if cub == null:
				cue = "no such building"
			elif not cub.has("up"):
				cue = "it isn't being upgraded"
			elif int(cub.get("up_by", 0)) != 0:
				cue = "a family is paying for that one"
			if cue != "":
				event("Can't cancel that upgrade: %s." % cue, _acting)
			else:
				Levels.cancel_upgrade(colony, cub)
		"line", "line_del", "vessel", "vessel_del", "board":   # v0.2.3 transport (sim/transport/API.md 3)
			_transport_cmd(ty, cmd)
		"space_rocket":   # SPACE pad (sim/space/pad.gd): order a ship on a launch pad, or stop the one being built
			var pe: String = Pad.command(colony, cmd.get("pad", 0), cmd.get("on", true), cmd.get("kind", 0))
			if pe != "":
				answer(pe, _acting)
		"road_remove":
			Industry.road_remove(colony, int(cmd.get("x", 0)), int(cmd.get("y", 0)), int(cmd.get("x2", cmd.get("x", 0))), int(cmd.get("y2", cmd.get("y", 0))))
		# stage 5: army commands, validated in Army; navy-n5 appended the ship ones (PROTO 7)
		"army_order", "army_focus", "squad_set", "army_spawn", "ship_order", "unload_at", "return_to_base", "air_order", "ship_board":
			var pr: String = relations.pact_refusal(self, _acting, cmd) if relations != null else ""
			if pr != "":     # pacts-a1: no attack order on a pact partner
				event(pr, _acting)
				return
			var was_s = army.sim
			if ty in NAVY_SQ or CommandsArmy.spawns_plane(cmd):    # navy-n14: a plane army_spawn finds an airport
				army.sim = self     # navy-n5: return_to_base reads the port registry (unbound again: no RefCounted cycle)
			army.orders.one_point = ty == "army_order" and town_fight != null and town_fight.one_point(self, _acting, cmd)   # war-l4
			var e: String = army.apply_command(cmd)
			army.orders.one_point = false
			army.sim = was_s
			if e != "":
				event("Can't order that: %s." % e, _acting)
		"pvp":   # relations.gd H9 (WORLD, host only): routing admits by absent (= 0) and the host list (-1); set_pvp refuses by > 0
			var why_p: String = relations.set_pvp(bool(cmd.get("on", true)), int(cmd.get("by", 0)), tick)
			if why_p != "":
				event("Can't change PvP: %s." % why_p, _acting)
		"pact":   # pacts-a1 (PLAYER): peace and alliances, relations.gd H16
			relations.pact_cmd(self, _acting, cmd)
		"wall":   # army wave 1 (walls.gd hooks)
			_wall_run(cmd)
		"wall_remove":
			_wall_unrun(cmd)
		"recruit":   # barracks.gd B2 (colony_army.gd: all or nothing)
			var was_r = army.sim
			army.sim = self         # navy-n5: a ship's port is looked up in the transport registry (its outpost store)
			var e: String = CA.cmd_recruit(colony, army, cmd, _acting, tick)
			army.sim = was_r
			if e != "":
				event("Can't recruit: %s." % e, _acting)
		"discharge":   # barracks.gd B2
			var e: String = CA.cmd_discharge(colony, army, cmd, _acting)
			if e != "":
				event("Can't discharge: %s." % e, _acting)
		"arms_order", "arms_offer", "arms_request", "arms_deal", "wall_upgrade", "wall_upgrade_cancel", "mine":   # v0.2.1 L11
			var e: String = CommandsArmy.apply_v021(colony, defences, world, cmd, _acting, tick)
			if e != "":
				event("Can't %s: %s." % [String(_V021_VERB.get(String(cmd.type), "do that")), e], _acting)
		"retrain":   # v0.2.1 L11 (ColonyArmy.retrain: all or nothing, rank kept)
			var e: String = CommandsArmy.validate_v021(cmd)
			if e == "":
				e = CA.retrain(colony, army, Array(_ids_sorted(cmd.ids)), String(cmd.cls), tick)
			if e != "":
				event("Can't retrain: %s." % e, _acting)
		"gate_lock":   # defences.gd H4 via colony.gate_lock (it also moves the gate in / out of world.blocked)
			var lx := int(cmd.get("x", 0))
			var ly := int(cmd.get("y", 0))
			var lon := bool(cmd.get("on", true))
			# wire-b8 (H4): locking runs the enclosure check with the gate counted as a wall (an unlocked gate never does)
			var shut := ""
			if lon and Walls.kind_name(maxi(0, colony.walls.kind_at(lx, ly))) in Walls.GATES \
					and colony.walls.owner_at(lx, ly) == Player.faction_of(_acting) and not colony.walls.is_locked(lx, ly):
				shut = _closes_why(colony, _acting, lx, ly)
			if shut != "":
				event("This closes off the %s: add a gate." % shut, _acting)
			elif not colony.gate_lock(lx, ly, lon):
				event("Can't lock that: no gate of yours there.", _acting)
			elif lon and Defences.cuts(_enc_walls(), lx, ly, Player.faction_of(_acting), defences.hos, _enc_blocked):
				_gateless_note(colony, _acting, PackedInt32Array([Defs.tkey(lx, ly)]))   # H13 (wire-d3)
		"trap":   # wire-b8 (defences.gd H4): spike traps along a run, each paid on its own
			_trap_run(cmd)
		"trap_remove":
			_trap_unrun(cmd)
		"garrison":   # wire-b8 (defences.gd H4): soldiers climb into a watchtower (CommandsArmy.garrison_in)
			_garrison_cmd(cmd)
		"ungarrison":
			_ungarrison_cmd(cmd)
		"waypoint":
			explore.apply_cmd(self, cmd)    # mapfog: add / edit / hide / delete (sim/explore.gd)
		"order":                     # lane orders
			orders.apply(self, cmd)
		"letter":                    # lane letters: {"to", "text", "res", "n"} (sim/letters.gd apply_letter)
			_letter_cmd(cmd)
		"deal":                      # civs-b1: {"op", ...} (sim/deals.gd apply)
			if deals == null: deals = Deals.new()   # an empty one is neither saved nor hashed (as letters)
			deals.apply(self, _acting, cmd)
		"diplo":                     # civs-c1: {"op", ...} (sim/civs/diplo.gd apply)
			if diplo == null: diplo = Diplo.new()   # an empty one is neither saved nor hashed
			diplo.apply(self, _acting, cmd)
		"letter_read":               # lane letters: {"ids"} (sim/letters.gd apply_read)
			if letters != null: letters.apply_read(self, _acting, cmd)
		"held_town":   # war-l6
			held_towns.apply(self, _acting, cmd)
		"towns_home":   # war-l6 (SYS): a banned player
			var ph := int(cmd.get("pid", 0))
			if ph > 0 and ph < players.size() and held_towns != null:
				held_towns.on_restart(self, ph)
		"trade":                     # lane trade: {"op": "policy" | "reset", ...} (Trade.cmd_policy / cmd_reset)
			if trade != null: trade.apply_cmd(self, cmd)
		"set_immigration_policy":    # lane families: {"policy": "open" | "limited" | "closed"}
			if families != null: families.apply_policy(self, cmd)
		"cheat":
			var args = cmd.get("args", [])
			_cheat(String(cmd.get("name", "")), args if typeof(args) == TYPE_ARRAY else [args])
		# MP-CORE SYS commands (net/MP_CONTRACT.md 3): the roster, written by the host.
		"player_join":
			var jp := int(cmd.get("pid", -1))
			if jp == next_pid(): _wake_idle(jp)
			if bool(cmd.get("spread", false)):   # JOINSPREAD: the landing search runs over ticks (pids stay in order)
				if jp == players.size() + joining.size() and jp < Player.MAX:
					var jn := String(cmd.get("name", ""))
					joining.append({"pid": jp, "name": jn, "civ": String(cmd.get("civ", "")),
							"color": int(cmd.get("color", 0)), "ls": Player.spread_new(jp)})
					if joining.size() == 1:
						_join_step(true)
					if not joining.is_empty() and int(joining[-1]["pid"]) == jp:
						event("%s is on the way: finding a place to land." % (jn if jn != "" else "A new colony"))
			elif jp == players.size() and joining.is_empty():
				add_player(String(cmd.get("name", "")), String(cmd.get("civ", "")), int(cmd.get("color", 0)))
		"player_online", "player_offline":
			var pid_on := int(cmd.get("pid", -1))
			var soon: bool = relations != null and relations.just_left(pid_on, tick)
			if ty == "player_online" and (player(pid_on) != null or arriving(pid_on)): _wake_idle(pid_on)
			for j: Dictionary in joining:   # JOINSPREAD: still on the way: it lands offline / online as last told
				if int(j["pid"]) == pid_on:
					j["off"] = ty == "player_offline"
			set_present(pid_on, ty == "player_online" and bool(cmd.get("hero", true)), soon)   # SPACE: "hero" false = his hero is elsewhere
			if player(pid_on) != null and players[pid_on].colony != null:      # v0.3.1 away: "While you were away" (SPACE: no town here, no book)
				if ty == "player_offline": AwayBook.start(player(pid_on), tick)
				else:
					AwayBook.finish(player(pid_on), tick)
					var home = player(pid_on).colony
					if home.families != null: home.families.wake(home, _on_the_road(home))
			if relations != null and _keeps_clock(pid_on):   # (SPACE: no colony and no soldiers from orbit, no shield clocks)
				if ty == "player_online" and diplo != null and away(pid_on): diplo.warnings_wait(self, pid_on)
				relations.set_presence(pid_on, ty == "player_online", tick)   # relations.gd H8 (host-stamped)
			if relations != null and player(pid_on) != null and players[pid_on].colony != null:
				raids.set_presence(pid_on, ty == "player_online", tick)       # raids.gd H4 (same command, same tick)
			if deals != null:
				deals.presence(pid_on, ty == "player_online", tick)
		"world_opened":   # v0.3.1 away: a saved world is open again, and was shut for nobody knows how long
			_rest_away(int(cmd.get("pid", -1)))
		"player_banned":   # v0.3.1 away: nobody is coming back to answer them
			var pid_b := int(cmd.get("pid", -1))
			if player(pid_b) != null:
				if relations != null: relations.banned(self, pid_b)
				if deals != null: deals.banned(self, pid_b)
		"player_names":
			var pl = player(int(cmd.get("pid", -1)))
			if pl != null:
				pl.name = String(cmd.get("name", ""))
				pl.civ = String(cmd.get("civ", ""))
				pl.color = clampi(int(cmd.get("color", 0)), 0, Player.COLORS.size() - 1)
		_:
			push_warning("Sim: unknown command %s" % [cmd])

## Player pid comes in. When nobody was on, the world stood still and the five minutes of grace after leaving
## (raids.gd, relations.gd) counted nothing: the others who are away get their shield now, not five minutes into his
## visit. Who drops while others play keeps the grace, and so does pid himself: leaving and coming back is no shield.
func _wake_idle(pid: int) -> void:
	if relations == null or raids == null:
		return
	for p in players:
		if p.present or (p.pid != pid and online(p.pid)):   # (SPACE: or his hero is on another planet: this world did not stand still)
			return
	for j: Dictionary in joining:   # (on the way in and not dropped: he is here)
		if not bool(j.get("off", false)):
			return
	_rest_away(pid)

## Everybody who is away but pid has his shield now.
func _rest_away(pid: int) -> void:
	if relations == null or raids == null:
		return
	for p in players:
		if p.pid != pid:
			relations.past_grace(p.pid, tick)
			raids.past_grace(p.pid, tick)

## Player pid is offline and past the grace: what needs him waits (tribute, offers, a new landing under attack).
func away(pid: int) -> bool:
	return relations != null and relations.shield_state(pid, tick) == 2

## The tick from which he counts as away (only while away(pid)).
func away_from(pid: int) -> int:
	return relations.away_from(pid)

## A town with nobody left always starts again (v0.3.1 away; the acting player, once a second): one day after the last
## one is gone a new landing party comes (Colony.land_again). Nothing is removed. Nobody lands in the middle of an
## attack on a colony whose player is away, nor in a colony that is lost (Hard with the hero down). At home only: to
## another planet people come by ship, so a town there with nobody left stays empty until its owner sends some.
func _relief() -> void:
	if colony.population() > 0 or game_over or not world.is_home() or (colony.cit_host != null and not colony.cit_host.landed):
		colony.relief = 0
	elif colony.relief == 0:
		colony.relief = tick + Defs.DAY_TICKS
	elif tick >= colony.relief and not (away(colony.pid) and _foes_in(colony)) and colony.land_again():
		note_away(colony.pid, "came", colony.agents.size(), "")
		event("New settlers have landed: your town has people again.", colony.pid)

## The acting player's families, once a second. While he is away nobody of his grows older, couriers on the road included.
func _families_step() -> void:
	var rest := away(colony.pid)
	families.step(colony, rest, _on_the_road(colony) if rest or families.rest_left > 0 else [])
	if rest and not colony.agents.is_empty():
		note_away(colony.pid, "rest", 30, "")

## The couriers of town c (sim/letters.gd): people of the town who are not in c.agents.
func _on_the_road(c) -> Array:
	var out := []
	if letters != null and c.couriers > 0:
		for cr in letters.couriers:
			if int(cr.pid) == c.pid:
				out.append(cr.agent)
	return out

## Colony.note_away: `kind` of sim/away_book.gd happened in pid's town.
func note_away(pid: int, kind: String, n: int, cause: String) -> void:
	if pid >= 0 and pid < players.size():
		AwayBook.add(players[pid], kind, n, cause)

## Somebody who fights colony c stands inside its square.
func _foes_in(c) -> bool:
	if army == null:
		return false
	var me := AD.player_faction(c.pid)
	for u in army.alive_in_rect(Rect2i(c.home.x - Defs.COLONY_RADIUS, c.home.y - Defs.COLONY_RADIUS,
			2 * Defs.COLONY_RADIUS + 1, 2 * Defs.COLONY_RADIUS + 1)):
		if army.state[u] != AD.St.DOWNED and army.HOS[army.faction[u] * AD.FACTION_MAX + me] != 0:
			return true
	return false

## A colony lost in a shared world (mp_world; Hard, everybody dead and the hero down): one day later its people land again at a new
## place, by themselves. Pid order, every 30 ticks. Who is away waits until he is back. People who still found their way
## to the lost town (a ship already at sea) keep it.
func _lost_pass() -> void:
	for p in players:
		if not p.defeated or p.colony == null:
			continue
		if p.colony.population() > 0:
			var was := _acting
			_enter_player(p)
			game_over = false
			p.lost_at = 0
			_enter_player(players[was])
			event("Newcomers moved into your empty town: it lives again.", p.pid)
		elif not world.is_home() and kept.has(p.pid):   # SPACE: he lives on elsewhere: this town is only empty, he is not lost
			var was := _acting
			_enter_player(p)
			game_over = false
			p.lost_at = 0
			_enter_player(players[was])
		elif p.lost_at == 0:
			p.lost_at = maxi(1, tick)     # (a save from before v0.3.1)
		elif world.is_home() and online(p.pid) and tick - p.lost_at >= Defs.DAY_TICKS:   # (SPACE: his hero may be on another planet)
			_lost_restart(p)

## The old town goes with everything in it, then the restart of an eliminated colony (_rel_restart), without loot for
## anybody. `joined` moves to now: relations and raids count the new protection from it, on a loaded save too.
func _lost_restart(p) -> void:
	var was := _acting
	_enter_player(p)
	for b in p.colony.buildings.duplicate():
		p.colony._remove_building(b)
	if transport != null:   # who was on the way to the old town does not turn up in the new one
		var others := func(e: Dictionary) -> bool: return int(e.get("pid", -1)) != p.pid
		transport.arrivals = transport.arrivals.filter(others)
		transport._sim_ev = transport._sim_ev.filter(others)
		transport.version += 1
	p.joined = tick
	if p.founded >= 0:
		p.founded = tick   # (SPACE: a planet town's protection counts from here)
	_rel_restart(p, false)
	_walls_view()
	_rel_key = -1
	_enter_player(players[was])
	_tell_others(p, "%s has landed again.")

## msg (with his name) to every player but p.
func _tell_others(p, msg: String) -> void:
	for o in players:
		if o != p:
			event(msg % (p.name if p.name != "" else "Another colony"), o.pid)

## Every colony plays at the world's difficulty.
func _set_difficulty(v: int) -> void:
	for p in players:
		if p.colony != null:
			p.colony.difficulty = v
	if raids != null:
		raids.set_difficulty(v, tick)       # raids.gd H5
	if relations != null:
		relations.set_difficulty(v, tick)   # relations.gd H9 (Peaceful forces PvP off)

# --- Tick -----------------------------------------------------------------------

## MP-CORE: two or more players (step() calls this; one player runs step() itself, no extra call per tick).
func _step_multi() -> void:
	var pt := Time.get_ticks_usec() if prof_on else 0
	if prof_on:
		prof_cmd = ""
	apply_due()
	if not world.fell.is_empty():
		Bridges.rescue(self)   # v0.2.2: colonists of every colony step off a deck that fell
	# MP-CORE (net/MP_CONTRACT.md 2, changes 11): two or more players. Per-player phases run `for p in players` in pid
	# order with p acting (the compat names are p's); neighbouring per-player phases share one loop so Sim switches
	# players as few times as it can. Shared phases (creatures, army, civs) run with player 0 acting and every Hero
	# flushed. This order differs from one player's (step) only where the merged loops need it.
	if prof_on:
		prof[0] = Time.get_ticks_usec() - pt
		pt += prof[0]
	creatures.refresh(self)     # QA-1: the hero's attack below reads the light cache (N >= 2: before scan_more)
	if prof_on:
		prof[1] = Time.get_ticks_usec() - pt
		pt += prof[1]
	for p in players:
		if p.colony == null and not p.present and not p.orders._scanning: continue   # SPACE: not here, no town here: nothing to do
		if p != _act: _enter_player(p)
		orders.scan_more(self)      # lane integ3: big new work areas list their tiles over a few ticks
		if p.present:               # present heroes only (an offline hero is out of the world)
			prev_x = hero_x
			prev_y = hero_y
			if hero_down == 0 and hero_guard < ABOARD_GUARD:   # v0.2.3: not while riding a vessel
				if hero_guard > 0:
					hero_guard -= 1
				_move_hero()
				_check_stuck()
				_tick_hero_gather()
				_tick_hero_attack()
	if prof_on:
		prof[2] = Time.get_ticks_usec() - pt   # (N >= 2: orders.scan_more + the heroes)
		pt += prof[2]
	# Day/night clock and weather (shared; no compat reads), then per player night warnings and hero health, last pid
	# first (lane mp-core5): each player's pair reads the shared clock, weather, creatures and its own colony and
	# writes only its own hero, explore waypoint and events (no RNG), so the players are independent of each other;
	# starting from the player the hero loop left acting and ending on player 0 saves two switches a step.
	_tick_clock()
	_tick_weather()
	var hi := players.size() - 1
	while hi >= 0:
		var hp = players[hi]
		hi -= 1
		if hp.colony == null and not hp.present: continue   # SPACE
		if hp != _act: _enter_player(hp)
		_night_warnings()
		if hp.present:
			_tick_hero_health()
	if sun_on:
		_sun_colony_fields()   # lane sun-l1: each colony's dusk call and cold from its own home's local time
	else:
		var sh_call := shelter_call()
		var night := is_night()
		for p in players:
			var c = p.colony
			if c == null: continue
			c.night_call = sh_call
			c.cold_now = night
			c.storm_now = storm_t > 0
			c.move_pct = Defs.STORM_SPEED_PCT if storm_t > 0 else 100
	if weather_on:
		_wx_colony_fields()   # lane sun-l3
	if prof_on:
		prof[3] = Time.get_ticks_usec() - pt
		pt += prof[3]
	if _acting != 0: _leave_player()   # (flushes the player left)
	else: _flush_hero()
	creatures.step(self)
	var ne: int = raids._next_event   # wire-c: typed locals for the untyped raids / army reads (none-rung cost)
	if tick >= ne:
		_raids_event()   # raids.gd H2/H3: one int compare on every tick that is not a raid event
	_flush_hero()       # creatures may have hurt player 0's hero
	if relations != null and (relations.active() or _rel_key > 0 or _rel_came != 0 or _dip_moved() or relations.has_pacts()):
		if not relations.pacts.is_empty(): relations.pact_step(self)   # pacts-a1: offers and notices that end now
		_rel_sync()     # relations.gd H3 + walls shield (wire-b): 2+ colonies (or the last war tables to undo)
	var live: int = army.live
	if live != 0:
		_calm_sync()
		army.tick(self)     # stage 5 (army.tick returns at once with no unit rows: the call is skipped)
	if _def_gate[0] != 0 and not defences.is_empty():
		_defences_tick()   # defences.gd H3: turrets, traps, garrisons (none placed = this one check)
	if live != 0:
		live = army.live   # (rows may have died this tick; none can appear without rows)
	if live != 0:
		_mil_tick()   # barracks.gd B3: graduations (no unit rows = no soldiers = this one check)
		if tick % 30 == 0 and raids.camp_count() > 0:
			_camps_pass()   # raids.gd H7: player squads at bandit camps (no unit rows = never reached)
	if tick % ArmsMarket.SLOW_TICKS == ArmsMarket.SLOW_PHASE or _bail_wait:
		_arms_tick()   # v0.2.1 L5: arms market slow tick + vehicle crew bail-outs (else this one check)
	if tick % Raids.PARTY_CHECK_TICKS == 0 and not raids.parties.is_empty():
		_raids_parties()   # raids.gd H6: raiders on the map (one int compare on the other ticks)
	if held_towns.due(self):
		held_towns.step(self)   # war-l6
	if town_fight.due(self):
		town_fight.step(self)   # war-l4: before civ_war (squad ids are used again)
	if civ_war.due(self):
		civ_war.step(self)   # war-l1: civs that march (nothing before a player's first dealings with one)
	if tick % 30 == 0 and relations != null and relations.active():
		_rel_pass()   # relations.gd H7 theft, H12 elimination (two or more colonies only)
	if tick % 30 == 0 and relations != null:
		_lost_pass()
	army.sim = null     # (drop the back-reference again: see _reset_survival)
	if _walls_on:
		_walls_breached()   # army wave 1 (walls.gd hooks): broken pieces leave world.blocked
	if prof_on:
		prof[4] = Time.get_ticks_usec() - pt   # creatures.step + army.tick
		pt += prof[4]
	for p in players:
		if p.colony == null: continue   # SPACE: no colony on this planet
		if p != _act: _enter_player(p)
		colony.step(tick)
		if colony.econ != null:
			colony.econ.tick(self, tick)   # stage 4 (ECON_CONTRACT 10 item 5): null until the charter
		if colony.cit_host != null:
			colony.cit_host.step(tick)     # citizens (lane cit1): the households' tick, after colony.step
		if colony.sandbox and tick % Defs.TICK_RATE == 0:
			Sandbox.top_up(self)           # lane sandbox: the stock never runs out
	# explore.step after EVERY colony's step (it snapshots the world tiles that leave view, which a later colony's
	# step may still change). The players' explore steps are independent of each other (each reads its own colony,
	# hero and the world), so they run last pid first: from the player acting now down to player 0, no more switches
	# than one merged loop and player 0 acting for civs.step.
	if prof_on:
		prof[5] = Time.get_ticks_usec() - pt   # colony.step ... (explore.step in slot 6, as with one player)
		pt += prof[5]
	var ei := players.size() - 1
	while ei >= 0:
		var ep = players[ei]
		ei -= 1
		if ep.colony == null and not ep.present and ep.explore.blind(self): continue   # SPACE
		if ep != _act: _enter_player(ep)
		explore.step(self)          # mapfog: vision sources moved -> explored / live / last-seen (incremental)
	if civs != null and tick >= civs.next_due:   # lane civs2: other civs' daily macro life (spread over the day)
		if _acting != 0: _leave_player()
		else: _flush_hero()
		civs.step(tick)
	var home := tick % Explore.HOME_SYNC_TICKS == 0
	var t30 := tick % 30 == 0
	var hard := difficulty == Defs.Difficulty.HARD
	for p in players:
		# Skip (no switch) a player with nothing due: trade, Home sync, the 30-tick pass, or a defeat to check.
		if not (home or t30 or (p.trade != null and tick >= p.trade.next_due) \
				or (hard and not p.defeated and p.colony != null and p.colony.population() == 0)):
			continue
		if p.colony == null: continue   # SPACE: no Home to sync, no families, no goal
		if p != _act: _enter_player(p)
		if trade != null and tick >= trade.next_due:   # lane trade: contact checks, daily caravan checks, caravan legs
			trade.step(self)
		if home:
			explore.sync_home(self)   # lane qol-wp: Home marker follows the town hall / the charter
		if t30:
			orders.tick(colony)       # lane orders: forget the dead (no-op without orders)
			if families != null: _families_step()   # lane families: births due, the daily life pass (spread), pull score per day
			if p.goals.active != "": _goal_check(p)   # lane goal-cards: the active goal's steps (sim/goals.gd)
		if not game_over and hard and colony.population() == 0 and hero_down > 0 and not kept.has(p.pid):
			game_over = true
			p.lost_at = maxi(1, tick)
			event("The colony is lost: every colonist is dead. Your people will land again in one day.", p.pid)
			_tell_others(p, "%s lost every colonist. Their people land again in one day.")
		if t30 and (colony.relief > 0 or colony.agents.is_empty()): _relief()
	if prof_on:
		prof[6] = Time.get_ticks_usec() - pt
	if _acting != 0: _leave_player()   # acting is 0 after every step, every Hero current
	else: _flush_hero()
	if letters != null and tick >= letters.next_due: letters.step(self)   # lane letters: arrivals, homecomings, PvP
	if deals != null and tick >= deals.next_due: deals.step(self)   # civs-b1: offers run out
	if diplo != null and tick >= diplo.next_due:   # civs-c1: answers, end dates, civ days
		diplo.step(self)
	if transport != null:   # v0.2.3 transport (API.md 1, 5): step when due, then its sim events in the same tick
		if tick >= transport.next_due: transport.step(self)
		transport.look_ahead(self)   # remembers ship routes for the next recheck, changes nothing else
		if not transport._sim_ev.is_empty(): _transport_events()
	if not world.fell.is_empty(): Bridges.rescue(self)   # a deck that fell in this tick (a fire, a siege, a lost town): `fell` is not saved
	tick += 1
	if relations != null and (relations.active() or _rel_key > 0 or _dip_moved()): _rel_sync()   # join-3, left-fix (a shield or a pact too): now, as a joiner's load does (heroes act before the next sync)

## One tick. Everything it runs uses a step's own cached answers, never one a panel left behind (sim/look.gd).
func step() -> void:
	var was := Look.on
	Look.on = Look.STEP
	_step()
	_forget_tick()
	Look.on = was

## Lane mirror-audit: answers remembered "for this tick" end with the step. Orders run before the next step moves the
## clocks they are stamped with, so on a machine that played on they would still hold, and on one that has just loaded
## the save (a friend who joins) they do not: the same order would read two different answers.
func _forget_tick() -> void:
	look_tick = -1
	ahead_tick = -1
	ahead_kind = 0
	ahead_want = PackedInt32Array([-9, -9])
	for p in players:
		if p.colony != null:
			p.colony.forget_tick()
	if army != null:
		army._era_t = -1

## One player (MP-CORE perf): today's single-player tick, phase for phase and draw for draw, with no player loops and
## no switching (players[0] acts throughout). The Hero gets the compat values only where something may read it:
## before army.tick when it has units and before civs.step when it is due; between ticks it is brought current by
## whatever reads it (player_state, _player_dict, a switch to another player: add_player).
func _step() -> void:
	if not joining.is_empty():
		_join_step()   # JOINSPREAD: before this tick's commands (a join's first step ran in its own command)
	if players.size() != 1 or colony == null:   # (SPACE: alone in a world without a colony: the loops below ask for one)
		_step_multi()
		return
	var pt := Time.get_ticks_usec() if prof_on else 0
	if prof_on:
		prof_cmd = ""
	apply_due()
	if not world.fell.is_empty():
		Bridges.rescue(self)   # v0.2.2: colonists of every colony step off a deck that fell
	orders.scan_more(self)      # lane integ3: big new work areas list their tiles over a few ticks
	if prof_on:
		prof[0] = Time.get_ticks_usec() - pt
		pt += prof[0]
	creatures.refresh(self)     # QA-1: the hero's attack below reads the light cache
	if prof_on:
		prof[1] = Time.get_ticks_usec() - pt
		pt += prof[1]
	var here: bool = _act.present   # an offline hero (a multiplayer world opened alone) is out of the world
	if here:
		prev_x = hero_x
		prev_y = hero_y
		if hero_down == 0 and hero_guard < ABOARD_GUARD:   # v0.2.3: not while riding a vessel
			if hero_guard > 0:
				hero_guard -= 1
			_move_hero()
			_check_stuck()
			_tick_hero_gather()
			_tick_hero_attack()
	if prof_on:
		prof[2] = Time.get_ticks_usec() - pt
		pt += prof[2]
	# Day/night clock, then hazards (cold, storms), then creatures, then the colony.
	_tick_clock()
	_night_warnings()
	if not weather_on or tick <= wx_at or tick >= wx_at + WD.REFRESH:   # lane sun-l3: once a table stamp
		_tick_weather()
	if here:
		_tick_hero_health()
	if sun_on:   # lane sun-l1 (perf): one local-time lookup for both fields
		var hlt := Sun.local_time(day_time, colony.home.x)
		colony.night_call = _shelter_at(hlt)
		colony.cold_now = hlt >= Defs.NIGHT_START
	else:
		colony.night_call = shelter_call()
		colony.cold_now = is_night()
	if weather_on:   # lane sun-l3 (sets storm_now and move_pct too); skipped while the last answer stands (colony.wx_quiet)
		if colony.wx_quiet != wx_gen or tick == wx_at or day_time == 0 or day != wx_day:
			_wx_colony(colony)
	else:
		colony.storm_now = storm_t > 0
		colony.move_pct = Defs.STORM_SPEED_PCT if storm_t > 0 else 100
	if prof_on:
		prof[3] = Time.get_ticks_usec() - pt
		pt += prof[3]
	creatures.step(self)
	var ne: int = raids._next_event   # wire-c: typed locals for the untyped raids / army reads (none-rung cost)
	if tick >= ne:
		_raids_event()   # raids.gd H2/H3: one int compare on every tick that is not a raid event
	if relations != null and _dip_moved():
		_rel_sync()   # war-l1: alone too, a civ at war is an enemy to soldiers and turrets
	var live: int = army.live
	if live != 0:
		_calm_sync()
		_flush_hero()
		army.tick(self)     # stage 5 (army.tick returns at once with no unit rows: the call is skipped)
	if _def_gate[0] != 0 and not defences.is_empty():
		_defences_tick()   # defences.gd H3: turrets, traps, garrisons (none placed = this one check)
	if live != 0:
		live = army.live   # (rows may have died this tick; none can appear without rows)
	if live != 0:
		_mil_tick()   # barracks.gd B3: graduations (no unit rows = no soldiers = this one check)
		if tick % 30 == 0 and raids.camp_count() > 0:
			_camps_pass()   # raids.gd H7: player squads at bandit camps (no unit rows = never reached)
	if tick % ArmsMarket.SLOW_TICKS == ArmsMarket.SLOW_PHASE or _bail_wait:
		_arms_tick()   # v0.2.1 L5: arms market slow tick + vehicle crew bail-outs (else this one check)
	if tick % Raids.PARTY_CHECK_TICKS == 0 and not raids.parties.is_empty():
		_raids_parties()   # raids.gd H6: raiders on the map (one int compare on the other ticks)
	if held_towns.due(self):
		held_towns.step(self)   # war-l6
	if town_fight.due(self):
		town_fight.step(self)   # war-l4: before civ_war (squad ids are used again)
	if civ_war.due(self):
		civ_war.step(self)   # war-l1: civs that march (nothing before a player's first dealings with one)
	if tick % 30 == 0 and relations != null and relations.active():
		_rel_pass()   # relations.gd H7 theft, H12 elimination (two or more colonies only)
	if game_over and tick % 30 == 0 and mp_world():
		_lost_pass()   # a hosted world with one colony in it (a server with its first player): it lands again too
	army.sim = null     # (drop the back-reference again: see _reset_survival)
	if _walls_on:
		_walls_breached()   # army wave 1 (walls.gd hooks): broken pieces leave world.blocked
	if prof_on:
		prof[4] = Time.get_ticks_usec() - pt   # creatures.step + army.tick
		pt += prof[4]
	colony.step(tick)
	if colony.econ != null:
		colony.econ.tick(self, tick)   # stage 4 (ECON_CONTRACT 10 item 5): null until the charter
	if colony.cit_host != null:
		colony.cit_host.step(tick)     # citizens (lane cit1): the households' tick, after colony.step
	if colony.sandbox and tick % Defs.TICK_RATE == 0:
		Sandbox.top_up(self)           # lane sandbox: the stock never runs out
	if prof_on:
		prof[5] = Time.get_ticks_usec() - pt
		pt += prof[5]
	explore.step(self)          # mapfog: vision sources moved -> explored / live / last-seen (incremental)
	if civs != null and tick >= civs.next_due:   # lane civs2: other civs' daily macro life (spread over the day)
		_flush_hero()
		civs.step(tick)
	if trade != null and tick >= trade.next_due:   # lane trade: contact checks, daily caravan checks, caravan legs
		trade.step(self)
	if tick % Explore.HOME_SYNC_TICKS == 0:
		explore.sync_home(self)   # lane qol-wp: Home marker follows the town hall / the charter
	if tick % 30 == 0:
		orders.tick(colony)       # lane orders: forget the dead (no-op without orders)
		if families != null: _families_step()   # lane families: births due, the daily life pass (spread), pull score per day
		if players[0].goals.active != "": _goal_check(players[0])   # lane goal-cards (sim/goals.gd)
	if prof_on:
		prof[6] = Time.get_ticks_usec() - pt
	if not game_over and difficulty == Defs.Difficulty.HARD and colony.population() == 0 and hero_down > 0 and not kept.has(_acting):
		game_over = true
		if mp_world():   # as in _step_multi: a world that is or was hosted goes on, whoever else lives in it
			players[0].lost_at = maxi(1, tick)
			event("The colony is lost: every colonist is dead. Your people will land again in one day.", 0)
		else:
			event("The colony is lost: every colonist is dead.", _acting)
	if tick % 30 == 0 and (colony.relief > 0 or colony.agents.is_empty()): _relief()
	# No flush here (lane mp-core5, perf): with one player nothing reads players[0].hero between ticks except through
	# a flush of its own (player_state, _player_dict, a switch to another player), so the Hero may lag the compat
	# fields until then (net/MP_CONTRACT.md, changes 11).
	if letters != null and tick >= letters.next_due: letters.step(self)   # lane letters
	if deals != null and tick >= deals.next_due: deals.step(self)   # civs-b1
	if diplo != null and tick >= diplo.next_due:   # civs-c1
		diplo.step(self)
	if transport != null:   # v0.2.3 transport (API.md 1, 5): step when due, then its sim events in the same tick
		if tick >= transport.next_due: transport.step(self)
		transport.look_ahead(self)   # remembers ship routes for the next recheck, changes nothing else
		if not transport._sim_ev.is_empty(): _transport_events()
	tick += 1
	if relations != null and _dip_moved(): _rel_sync()   # join-3: now, as a joiner's load does (heroes act before the next sync)

# --- Day / night and weather ---------------------------------------------------------

## Night at the ACTING colony's home (lane sun-l1 shim). Sun off: the one shared clock, as always.
func is_night() -> bool:
	if not sun_on:
		return day_time >= Defs.NIGHT_START
	return Sun.local_time(day_time, _home_x()) >= Defs.NIGHT_START

## The column the acting player's "home" clock reads: its colony's home, with no colony here where its hero stands.
func _home_x() -> int:
	return colony.home.x if colony != null else hero_x / Defs.SUB

## Lane sun-l1: local time of day (0 = sunrise .. DAY_TICKS-1) at tile column x. Sun off: day_time everywhere.
func local_time_at(x: int) -> int:
	if not sun_on:
		return day_time
	return Sun.local_time(day_time, x)

## Lane sun-l1: is it night at tile column x?
func is_night_at(x: int) -> bool:
	if not sun_on:
		return day_time >= Defs.NIGHT_START
	return Sun.local_time(day_time, x) >= Defs.NIGHT_START

## Lane sun-l1: is it night where the ACTING hero stands (cold, exposure)? Sun off: is_night().
func hero_is_night() -> bool:
	if not sun_on:
		return day_time >= Defs.NIGHT_START
	return Sun.local_time(day_time, hero_x / Defs.SUB) >= Defs.NIGHT_START

## Colonists head for (and stay in) shelter: night, just before it, a storm or one about to hit. Sun on: the dusk
## call at the acting colony's home (lane sun-l1).
func shelter_call() -> bool:
	if sun_on:
		return _shelter_at(Sun.local_time(day_time, _home_x()))
	return day_time >= Defs.NIGHT_START - Defs.DUSK_CALL or storm_t > 0 \
		or storm_next - tick <= Defs.STORM_CALL

## Lane sun-l1: shelter_call for a colony whose home's local time is lt.
func _shelter_at(lt: int) -> bool:
	return lt >= Defs.NIGHT_START - Defs.DUSK_CALL or storm_t > 0 or storm_next - tick <= Defs.STORM_CALL

## Lane sun-l1: the host's one-way "/sun on" switch. It arms the switch (sun_pending); the sun comes on at the next
## planet day boundary (_tick_clock), where day_time is rebased so the host's local clock runs on without a jump.
## Returns the chat line. The cheat path (WORLD scope, hashed) is host only in multiplayer.
func sun_switch_on() -> String:
	if sun_on:
		return "The real sun is already on."
	if sun_pending:
		return "The real sun comes on at the next dawn."
	sun_pending = true
	return "The real sun comes on at the next dawn: from then each colony's day follows its own longitude. It cannot be undone."

## Lane sun-l1: at the planet day boundary after "/sun on". The host's local time stays continuous (dawn of the next
## local day): day_time = -offset(host home), and when that is not 0 the planet day number holds back one (planet
## day N simply runs `offset` ticks longer; no day is skipped or counted twice).
func _sun_start() -> void:
	var rc = rules_colony()
	var hx: int = rc.home.x if rc != null else int(land_rules.get("x", 0))
	var off := Sun.offset(hx)
	if off > 0:
		day_time = Defs.DAY_TICKS - off
		day -= 1
	sun_on = true
	sun_pending = false
	sun_since = tick
	event("The real sun is up: each colony's day and night now follow its own longitude.")

## Lane sun-l1 (sun on): every colony's dusk call, cold, storm and speed from its own home's local time. O(players).
func _sun_colony_fields() -> void:
	var storm := storm_t > 0
	var sc := storm or storm_next - tick <= Defs.STORM_CALL
	var mv := Defs.STORM_SPEED_PCT if storm else 100
	for p in players:
		var c = p.colony
		if c == null: continue
		var lt := Sun.local_time(day_time, c.home.x)
		c.night_call = sc or lt >= Defs.NIGHT_START - Defs.DUSK_CALL   # = Sun.dusk_call(lt), inline (per player per tick)
		c.cold_now = lt >= Defs.NIGHT_START and not _sun_cold_held(int(p.pid), lt)   # = Sun.is_night(lt)
		c.storm_now = storm
		c.move_pct = mv

## Lane sun-l1, first-night grace (Owen Q1): the tick player pid's grace counts from: when it landed, or when the sun
## came on if later. -1 = no grace (the host / founder: its clock never jumps).
func _sun_grace_start(pid: int) -> int:
	if pid <= 0 or pid >= players.size():
		return -1
	return maxi(int(players[pid].joined), sun_since)

## Is local night `lt` (>= NIGHT_START, now) player pid's first local night since its grace start?
func _sun_first_night(pid: int, lt: int) -> bool:
	var st := _sun_grace_start(pid)
	if st < 0:
		return false
	var night_end := tick - (lt - Defs.NIGHT_START) + (Defs.DAY_TICKS - Defs.NIGHT_START)
	return night_end - st <= Defs.DAY_TICKS

## Colony cold grace x SUN_GRACE_COLD_MULT on the first local night: the colony's cold is held off for the extra
## grace from nightfall (or the landing, if it landed in the dark), then colony.gd's own COLD_GRACE runs as always.
func _sun_cold_held(pid: int, lt: int) -> bool:
	if pid <= 0 or not _sun_first_night(pid, lt):
		return false
	var from := maxi(tick - (lt - Defs.NIGHT_START), _sun_grace_start(pid))
	return tick - from < int(Defs.COLD_GRACE[difficulty]) * Defs.TICK_RATE * (Defs.SUN_GRACE_COLD_MULT - 1)

## Lane sun-l1 (sun on): ticks it has been night at tile column x for player pid's stalkers, -1 = day there. A
## joiner's (or, after "/sun on", a non-host's) first night counts from its grace start, so no stalker comes for the
## usual STALKER_FIRST_SPAWN window after landing in the dark (Owen Q1).
func sun_night_age(pid: int, x: int) -> int:
	var lt := Sun.local_time(day_time, x)
	if lt < Defs.NIGHT_START:
		return -1
	var age := lt - Defs.NIGHT_START
	var st := _sun_grace_start(pid)
	if st >= 0 and tick - st < age:
		age = tick - st
	return age

## Seconds until the next storm hits if it is within the warning window, else -1.
func storm_warning() -> int:
	if weather_on:   # lane sun-l3: the next storm system over home
		var h: Vector2i = colony.home if colony != null else hero_tile()
		var e := Weather.storm_eta(self, h.x, h.y)
		return -1 if e <= 0 else e / Defs.TICK_RATE
	if storm_t > 0 or storm_next - tick > Defs.STORM_WARN:
		return -1
	return maxi(0, storm_next - tick) / Defs.TICK_RATE

func _tick_clock() -> void:
	day_time += 1
	if day_time >= Defs.DAY_TICKS:
		day_time = 0
		day += 1
		if sun_pending:
			_sun_start()   # lane sun-l1: "/sun on" takes effect here

## QA-1: a minute before the dusk call, if some colonists would have no bed and there is no
## campfire, say so (every difficulty); at nightfall on Hard, say what the night does.
## CPU (lane cit-idle-perf): the two warning ticks are checked first, so every other tick of the day skips the bed
## count and the campfire scan (both pure reads). Same events on the same ticks as before.
func _night_warnings() -> void:
	if colony == null: return
	var lt: int = day_time if not sun_on else Sun.local_time(day_time, colony.home.x)   # lane sun-l1: the home's dusk
	var warn_tick := lt == Defs.NIGHT_START - Defs.DUSK_CALL - Defs.NIGHT_WARN
	if not warn_tick and not (lt == Defs.NIGHT_START and difficulty == Defs.Difficulty.HARD):
		return
	var short: int = colony.population() - colony.shelter_capacity()
	if short <= 0 or not colony.campfire_tiles().is_empty():
		return
	if warn_tick:
		event("Night falls in a minute: %d colonist%s without a bed. Build a shelter, or a campfire to keep them warm." % [short, "" if short == 1 else "s"], _acting)
	elif lt == Defs.NIGHT_START and difficulty == Defs.Difficulty.HARD:
		event("Night: colonists outside a shelter or campfire light will freeze and be hunted.", _acting)

## QA-1 hook for the HUD: the hero is losing health to the weather right now (night cold away
## from a campfire or shelter, or a Hard storm away from a shelter).
func hero_exposed() -> bool:
	if hero_down > 0:
		return false
	if (storm_t > 0 or (weather_on and _wx_hero_storm())) and Defs.STORM_DMG[difficulty] > 0 and not hero_near_shelter():
		return true
	return hero_is_night() and Defs.HERO_COLD_DMG[difficulty] > 0 and not hero_warm()

## MP-CORE: the same for player `pid` (-1 = the acting player): enters that player when another acts.
func hero_exposed_for(pid: int) -> bool:
	if pid < 0 or pid == _acting:
		return hero_exposed()
	var was := _acting
	_enter_player(players[pid])
	var r := hero_exposed()
	_enter_player(players[was])
	return r

func _tick_weather() -> void:
	if weather_on:   # lane sun-l3
		if tick <= wx_at or tick >= wx_at + WD.REFRESH:   # else nothing is due before the next stamp
			_tick_wx()
		return
	if wx_pending:
		_tick_wx()
		if weather_on:
			return
	if storm_t > 0:
		storm_t -= 1
		if storm_t == 0:
			storm_next = tick + rng.randi_range(Defs.STORM_GAP[0], Defs.STORM_GAP[1])
			event("The storm has passed.")
	elif tick >= storm_next:
		storm_t = rng.randi_range(Defs.STORM_LEN[0], Defs.STORM_LEN[1])
		event("A storm hits! Everyone slows down; colonists take shelter.")

## Bench/tests: start a storm now for `ticks`.
func debug_storm(ticks: int) -> void:
	if weather_on:   # lane sun-l3: a heavy rain over the hero instead (the old storm stays off)
		Weather.force(self, Weather.RAIN, hero_x / Defs.SUB, hero_y / Defs.SUB, ticks, WD.STORM_LEVEL)
		return
	storm_t = ticks
	storm_next = tick

# --- Lane sun-l3: live weather (sim/weather.gd; balance in sim/weather_defs.gd) ------------------------------------

## The host's one-way "/weather on": live weather starts at the next weather epoch boundary (WD.EPOCH ticks).
func wx_switch_on() -> String:
	if weather_on:
		return "Live weather is already on."
	var s: int = (WD.EPOCH - posmod(tick, WD.EPOCH)) / Defs.TICK_RATE
	if wx_pending:
		return "Live weather comes on in %d s." % s
	wx_pending = true
	return "Live weather comes on in %d s: storms drift in on the wind and the seasons turn. It cannot be undone." % s

## Live weather starts: the old planet-wide storm stops for good (storm_next parked), the calendar is pinned to the
## planet day, the table is built.
func _wx_start(announce: bool = true) -> void:
	weather_on = true
	wx_pending = false
	wx_since = tick
	wx_cal = day * Defs.DAY_TICKS + day_time - tick
	storm_t = 0
	storm_next = WX_NO_STORM
	wxs = null
	Weather.refresh(self)
	if announce:
		event("Live weather is on: storms drift in on the wind, and the seasons turn.")

## Per tick, from _tick_weather: the pending switch at the epoch boundary, the forced systems' end, the table.
func _tick_wx() -> void:
	if wx_pending and posmod(tick, WD.EPOCH) == 0:
		_wx_start()
	if not weather_on:
		return
	if posmod(tick, WD.REFRESH) == 0:
		Weather.prune_force(self)
	Weather.refresh(self)

## MP tick: every colony's weather (after the night / sun fields).
func _wx_colony_fields() -> void:
	for p in players:
		if p.colony != null:
			_wx_colony(p.colony)

## One colony's weather this tick. Between the once-a-second counters and the day's start, and while nothing it reads has
## changed, the last answer stands (colony.wx_hold); else it is worked out.
func _wx_colony(c) -> void:
	if wx_gen >= 0 and tick % Defs.TICK_RATE != 0 and day_time != 0 and c.wx_hold(wx_gen, day, tick):
		if day != wx_day:
			c.wx_quiet = -2
		return
	c.wx_quiet = -2
	Weather.apply_colony(self, c, c.night_call, c.cold_now)
	Weather.count_colony(self, c)

## The acting hero stands in a storm (heavy rain, snow, gale or sand at its tile).
func _wx_hero_storm() -> bool:
	return Weather.stormy(Weather.cell_at(self, hero_x / Defs.SUB, hero_y / Defs.SUB))

## The colonies whose weather counters are hashed and saved, in player order.
func _wx_cols() -> Array:
	var out := []
	for p in players:
		if p.colony != null:
			out.append(p.colony)
	if out.is_empty() and colony != null:
		out.append(colony)
	return out

## Hashed (state_array, the lockstep clock slice) only once switched: the flag, the calendar, each colony's drought
## days and wet seconds, and the forced systems while there are any.
func wx_state() -> Array:
	var cols := []
	for c in _wx_cols():
		cols.append([c.drought_days, c.rain_s])
	var a := ["wx", weather_on, wx_pending, wx_since, wx_cal, cols]
	if not wx_force.is_empty():
		a.append(wx_force)
	return a

func _wx_save() -> Dictionary:
	var cols := []
	for c in _wx_cols():
		cols.append([c.drought_days, c.rain_s])
	var d := {"on": weather_on, "pending": wx_pending, "since": wx_since, "cal": wx_cal, "cols": cols}
	if not wx_force.is_empty():
		d["force"] = Array(wx_force)
	return d

## from_dict, after every colony: the switch, the counters, the table at the save's tick, and each colony's weather
## fields (so a joiner's first tick reads what the host's does).
func _wx_load(w, fields) -> void:
	wx_force = PackedInt32Array()
	wxs = null
	if typeof(w) != TYPE_DICTIONARY:
		w = {}
	weather_on = bool(w.get("on", false))
	wx_pending = bool(w.get("pending", false))
	wx_since = int(w.get("since", 0))
	wx_cal = int(w.get("cal", 0))
	if typeof(w.get("force")) == TYPE_ARRAY:
		for v in w["force"]:
			wx_force.append(int(v))
	var cols = w.get("cols", [])
	var cs := _wx_cols()
	if typeof(cols) == TYPE_ARRAY:
		for i in mini(cs.size(), cols.size()):
			if typeof(cols[i]) == TYPE_ARRAY and cols[i].size() >= 2:
				cs[i].drought_days = int(cols[i][0])
				cs[i].rain_s = int(cols[i][1])
	if weather_on:
		Weather.refresh(self)
	for i in cs.size():
		var c = cs[i]
		var last = fields[i] if typeof(fields) == TYPE_ARRAY and i < fields.size() else null
		if typeof(last) == TYPE_ARRAY and last.size() == 4:
			c.wx_cell = int(last[0])
			c.storm_now = bool(last[1])
			c.night_call = bool(last[2])
			c.cold_now = bool(last[3])
		elif tick > 0:   # Older saves have only the clock and weather.
			var lt := local_time_at(c.home.x)
			c.night_call = _shelter_at(lt)
			c.cold_now = lt >= Defs.NIGHT_START and not (sun_on and _sun_cold_held(c.pid, lt))
			if weather_on:
				Weather.apply_colony(self, c, c.night_call, c.cold_now)
				continue
			c.storm_now = storm_t > 0
		if weather_on:
			c.wx_on = true
			c.move_pct = Weather.move_pct_b(c.wx_cell)
			c.wx_season = Weather.season_at(int(day), c.home.y)
			c.grace_pct = Weather.grace_pct(c)
			c.crop_pct = Weather.crop_pct(c)
		else:
			c.move_pct = Defs.STORM_SPEED_PCT if c.storm_now else 100

## "/weather ..." once live weather is on (or "/weather on" before): a forced system over the acting hero.
func _wx_cheat(arg: String, a1) -> void:
	if arg == "on":
		event(wx_switch_on())
		return
	var kinds := {"rain": [Weather.RAIN, 2], "storm": [Weather.RAIN, WD.STORM_LEVEL], "snow": [Weather.SNOW, WD.STORM_LEVEL],
		"fog": [Weather.FOG, WD.FORCE_LEVEL], "gale": [Weather.GALE, WD.STORM_LEVEL], "heat": [Weather.HEAT, 1], "clear": [Weather.CLEAR, 0]}
	var usage := "Usage: /weather rain|storm|snow|fog|gale|heat|clear [seconds 1-%d]" % Defs.CHEAT_STORM_MAX_S
	if not kinds.has(arg) or (a1 != null and (not _is_num(a1) or _arg_int(a1, 0) <= 0)):
		event(usage)
		return
	var secs: int = mini(_arg_int(a1, 0), Defs.CHEAT_STORM_MAX_S) if a1 != null else Defs.STORM_LEN[1] / Defs.TICK_RATE
	if arg == "clear":
		wx_force = PackedInt32Array()
	var k: Array = kinds[arg]
	Weather.force(self, int(k[0]), hero_x / Defs.SUB, hero_y / Defs.SUB, secs * Defs.TICK_RATE, int(k[1]))
	event("The sky clears here." if arg == "clear" else "The weather turns: %s here for %d s." % [arg, secs])

## A view-only toast. `to` = the recipient pid, -1 = everyone (net/MP_CONTRACT.md 2 "Events").
## event_to is put back to events' length first (a caller that cleared only `events` left it longer; the oldest
## entries go, in place, as events keeps the newest). Same arrays (colony.gd shares them by reference).
## Lane goal-cards: player p's active goal, checked on the tick % 30 pass (as p acting). A finished goal joins
## p.goals.done; the toast and chime are the view's (game/alerts.gd diffs the done count), so no event here.
## Rewards, when there are any, go in the `if` (keyed by the finished id, p.goals.done.back()).
func _goal_check(p) -> void:
	if p.goals.check(p.colony):
		pass

func event(msg: String, to := -1) -> void:
	var n := events.size()
	if event_to.size() != n:
		if event_to.size() > n:
			var keep := event_to.slice(event_to.size() - n)
			event_to.assign(keep)
		else:
			var at := event_to.size()
			event_to.resize(n)
			for i in range(at, n):
				event_to[i] = -1
	events.append(Defs.one_words(msg))   # view only (never saved or hashed): "1 log", not "1 logs"
	event_to.append(to)
	if events.size() > 20:
		events.pop_front()
		event_to.pop_front()

## An order of player `to` was refused, `msg` says why: the HUD shows it at once, where news waits for its turn or for a
## screen to close (game/main.gd _say_events). Told by its words: colony.gd puts lines of its own into `events`.
func answer(msg: String, to: int) -> void:
	event(msg, to)
	answers.append(events.back())
	if answers.size() > 20:
		answers.pop_front()

# --- Hero health, combat, respawn ------------------------------------------------------

func hero_near_shelter() -> bool:
	if colony == null: return false
	var h := hero_tile()
	for b in colony.buildings:
		if b.done and Colony.is_housing_kind(b.kind) and Defs.tile_dist(h, colony.center(b)) <= Defs.SHELTER_WARM_RADIUS:
			return true
	return false

## MP-CORE: the same for player `pid` (-1 = the acting player): enters that player when another acts.
func hero_near_shelter_for(pid: int) -> bool:
	if pid < 0 or pid == _acting:
		return hero_near_shelter()
	var was := _acting
	_enter_player(players[pid])
	var r := hero_near_shelter()
	_enter_player(players[was])
	return r

func hero_warm() -> bool:
	return colony != null and (colony.near_campfire(hero_tile(), Defs.WARM_RADIUS) or hero_near_shelter())

## MP-CORE: the same for player `pid` (-1 = the acting player): enters that player when another acts.
func hero_warm_for(pid: int) -> bool:
	if pid < 0 or pid == _acting:
		return hero_warm()
	var was := _acting
	_enter_player(players[pid])
	var r := hero_warm()
	_enter_player(players[was])
	return r

func _tick_hero_health() -> void:
	if hero_down > 0:
		if not game_over:
			if hero_down == 1 and kept.has(_acting) and colony != null and colony.population() == 0:
				homeward.append(_acting)   # SPACE
				return
			hero_down -= 1
			if hero_down == 0:
				_respawn()
		return
	if pl_air == PlanetRules.TOXIC and not hero_swimming():   # lane planet-rules
		if tick % PlanetRules.TOXIC_EVERY == 0:
			_tick_hero_toxic()
			if hero_down > 0:
				return
	elif hero_air > 0 or hero_swimming():
		_tick_hero_breath()
		if hero_down > 0:
			return
	hero_calm += 1
	if tick % Defs.TICK_RATE == 0:
		var dmg := 0
		var night := hero_is_night()   # lane sun-l1: local night where the hero stands (sun off: is_night())
		if night and not hero_warm():
			hero_cold += 1
			var every: int = Defs.HERO_COLD_EVERY[difficulty]
			if hero_cold > Defs.HERO_COLD_GRACE and hero_cold % every == 0 and hero_hp > Defs.HERO_COLD_FLOOR[difficulty] \
					and not (sun_on and hero_cold <= Defs.HERO_COLD_GRACE * Defs.SUN_GRACE_COLD_MULT \
						and _sun_first_night(_acting, Sun.local_time(day_time, hero_x / Defs.SUB))):   # Q1 grace x2
				dmg += Defs.HERO_COLD_DMG[difficulty]
		else:
			hero_cold = maxi(0, hero_cold - 3)
		if (storm_t > 0 or (weather_on and _wx_hero_storm())) and not hero_near_shelter():   # lane sun-l3: a storm at the hero
			dmg += Defs.STORM_DMG[difficulty]
		if dmg > 0:
			hurt_hero(dmg, "the cold" if night else "the storm")
	if hero_calm >= Defs.HERO_REGEN_DELAY and hero_cold == 0 and hero_hp < Defs.HERO_HP \
			and tick % Defs.HERO_REGEN_EVERY == 0:
		hero_hp += 1

## Swimming: BREATH_REFILL_TICKS of hero_air a tick in water (HERO_BREATH_TICKS ticks of breath), then drowning,
## DROWN_PCT_PER_SEC of max hp a second until land (the knock-out path: back at base). On land the breath comes
## back in BREATH_REFILL_TICKS ticks.
func _tick_hero_breath() -> void:
	var full := Defs.HERO_BREATH_TICKS * Defs.BREATH_REFILL_TICKS
	if not hero_swimming():
		hero_air = maxi(0, mini(hero_air, full) - Defs.HERO_BREATH_TICKS)
		return
	var hit := false
	if hero_air < full:
		hero_air += Defs.BREATH_REFILL_TICKS
		if hero_air >= full:
			hero_air = full
			hit = true
	else:
		hero_air += 1
		if hero_air >= full + Defs.TICK_RATE:
			hero_air = full
			hit = true
	if hit:
		hurt_hero(maxi(1, Defs.HERO_HP * Defs.DROWN_PCT_PER_SEC / 100), "drowning")

## Lane planet-rules: toxic air uses the same breath, slowly (planet_rules.gd): 4 minutes, back in seconds near his own
## buildings or his own standing ship, a warning 30 s before the end, then slow damage. A town he holds is as good as his own. Only a hero who is here runs
## this, so someone offline or on another planet is never hurt. Swimming keeps its own faster rate and drowning.
func _tick_hero_toxic() -> void:
	var full := Defs.HERO_BREATH_TICKS * Defs.BREATH_REFILL_TICKS
	if hero_air_safe():
		hero_air = maxi(0, mini(hero_air, full) - PlanetRules.TOXIC_REFILL)
		return
	var was := hero_air
	hero_air = mini(full, was + PlanetRules.TOXIC_AIR)
	var warn := full - PlanetRules.TOXIC_WARN * PlanetRules.TOXIC_AIR / PlanetRules.TOXIC_EVERY
	if was < warn and hero_air >= warn:
		event(PlanetRules.TOXIC_MSG, _acting)
	if was >= full and tick % PlanetRules.TOXIC_HURT_EVERY == 0:
		hurt_hero(PlanetRules.TOXIC_HURT, "the toxic air")

## Good air for the acting hero on a toxic planet: near one of his own finished buildings (the crate is one) or ships, or
## near a house of a town he holds, for as long as he holds it.
func hero_air_safe() -> bool:
	var h := hero_tile()
	for p: Vector2i in air_ships.get(_acting, []):
		if Defs.tile_dist(h, p) <= PlanetRules.AIR_SAFE_R:
			return true
	if held_towns != null and held_towns.air_near(self, _acting, h, PlanetRules.AIR_SAFE_R):
		return true
	if colony == null:
		return false
	for b in colony.buildings:
		if b.done and Defs.tile_dist(h, colony.center(b)) <= PlanetRules.AIR_SAFE_R + maxi(b.w, b.h) / 2:
			return true
	return false

## The acting hero stands in water (its centre tile): swimming, slow, can't build or fight.
const SWIM_NO_BUILD := ["place", "wall", "trap", "road"]

func hero_swimming() -> bool:
	return world.tile(hero_x >> 8, hero_y >> 8) == Defs.Terrain.WATER

## Breath left for the HUD: 0..100 (100 = full); -1 = not swimming and full (bar hidden).
func hero_breath_pct() -> int:
	if hero_air == 0 and not hero_swimming():
		return -1
	var full := Defs.HERO_BREATH_TICKS * Defs.BREATH_REFILL_TICKS
	return maxi(0, (full - mini(hero_air, full)) * 100 / full)

## `pid` (MP-CORE): whose hero; -1 = the acting player's. Another player's: that player acts for the call (the same
## rules on its values: event to that pid, its explore's knock-out waypoint), then the previous one again.
# --- v0.2.3 transport hooks (sim/transport/API.md 2, 3, 5) -------------------------------------------------------

## Colony.complete -> a finished dock / harbour / airport becomes a port (the transport object is made on the first).
## Stock-side when a finished store is within Colony.PORT_STORE_R of its land tile, else an outpost (its own buffer).
func port_built(c, b: Dictionary) -> void:
	var row: Dictionary = Defs.transport_rows().get(String(b.kind), {})
	if row.is_empty():
		return
	if transport == null:
		transport = Transport.new()
	if transport.port_of_building(int(b.id)) != 0:
		return
	var ts: Dictionary = c.transport_site(String(b.kind), int(b.x), int(b.y))
	var land: Vector2i = ts.land if ts.land.x >= 0 else c.center(b)
	transport.add_port(self, int(c.pid), int(row.port), int(b.id), ts.berth, land, 0, c.port_near_store(land))

## A store finished or went: every port of colony c re-checks whether it is stock-side (only the ones that change).
func ports_restock(c) -> void:
	if transport == null:
		return
	for p in transport.ports_of(int(c.pid)):
		var on: bool = c.port_near_store(p.land)
		if on != (int(p.side) == 1):
			transport.set_port_stock_side(int(p.id), on)

## The five transport commands, run as the acting player. Refusals change nothing and say why (Lines.reason_text).
func _transport_cmd(ty: String, cmd: Dictionary) -> void:
	var code := TransportLines.R_NO_PORT
	var vk := 0
	if ty == "line":
		vk = int(cmd.get("v", 0))
	elif (ty == "vessel" or ty == "vessel_del") and transport != null:
		vk = int(transport.line(int(cmd.get("line", 0))).get("v", 0))
	if transport != null:
		match ty:
			"line":
				code = transport.apply_line(self, _acting, cmd)
			"line_del":
				code = transport.apply_line_del(self, _acting, cmd)
			"vessel":
				code = transport.apply_vessel(self, _acting, cmd)
			"vessel_del":
				code = transport.apply_vessel_del(self, _acting, cmd)
			"board":
				code = transport.apply_board(self, _acting, cmd, hero_tile()) if hero_down == 0 else TransportLines.R_HERO_FAR
	elif ty == "line_del" or ty == "vessel" or ty == "vessel_del":
		code = TransportLines.R_NO_LINE
	if code != TransportLines.R_OK:
		event("%s." % TransportLines.reason_text(code, vk), _acting)

## Apply transport's sim events (API.md 5) in order, each as its player: the hero boards (guarded, still) or lands on
## a land tile, migrants step off a ship.
func _transport_events() -> void:
	for e in transport.take_sim_events():
		var pid := int(e.get("pid", -1))
		if pid < 0 or pid >= players.size() or players[pid] == null:
			continue
		var was := _acting
		if pid != was:
			_enter_player(players[pid])
		match String(e.get("k", "")):
			"hero_board":
				hero_guard = ABOARD_GUARD
				move_dx = 0
				move_dy = 0
				hero_gather = -1
				hero_work = 0
			"hero_land":
				var t: Vector2i = e.tile
				_set_hero(t.x * Defs.SUB + Defs.SUB / 2, t.y * Defs.SUB + Defs.SUB / 2)
				prev_x = hero_x
				prev_y = hero_y
				hero_guard = 0
			"migrants" when colony != null:
				colony.ship_migrants(int(e.get("n", 0)), e.tile, int(e.get("nc", 0)), int(e.get("ne", 0)))
		if pid != was:
			_enter_player(players[was])

## True while player pid's hero rides a vessel (views hide the hero; hero_aboard gives the vessel).
func hero_riding(pid := -1) -> bool:
	return transport != null and transport.hero_aboard(_acting if pid < 0 else pid) != 0

func hurt_hero(dmg: int, cause: String, pid := -1) -> void:
	if pid >= 0 and pid != _acting:
		var was := _acting
		_enter_player(players[pid])
		hurt_hero(dmg, cause)
		_enter_player(players[was])
		return
	if hero_down > 0 or dmg <= 0 or Defs.hero_safe(hero_guard):
		return
	hero_hp -= dmg
	hero_calm = 0
	if hero_hp <= 0:
		hero_hp = 0
		hero_down = Defs.HERO_RESPAWN_TICKS
		hero_gather = -1
		hero_work = 0
		hero_cold = 0
		hero_air = 0
		event("You were knocked out by %s." % cause, _acting)   # lane fs-fix-ui: the HUD holds the one countdown
		explore.knocked_out(hero_x / Defs.SUB, hero_y / Defs.SUB)   # mapfog: "Last knocked out" waypoint

## Back on your feet at a safe spot (_safe_spot): no damage for HERO_RESPAWN_GUARD ticks, and night stalkers walk away
## and leave him alone for HERO_RESPAWN_CALM ticks (QA-1 and playfix-1222: the knock-out loop). Hitting one ends both.
func _respawn() -> void:
	var spot := _safe_spot()
	hero_x = spot.x * Defs.SUB + Defs.SUB / 2
	hero_y = spot.y * Defs.SUB + Defs.SUB / 2
	prev_x = hero_x
	prev_y = hero_y
	hero_hp = Defs.HERO_HP
	hero_calm = 0
	hero_cold = 0
	hero_stuck = 0
	hero_air = 0
	hero_guard = Defs.HERO_RESPAWN_CALM
	event("You're back at base." if colony != null else "You're back on your feet.", _acting)

## QA-1: a free tile next to a finished campfire (in its light: stalkers never step in), else
## next to housing (warm), else next to the crate; within the best kind, the tile farthest
## from any night stalker (ties: building order, then ring order: deterministic).
func _safe_spot() -> Vector2i:
	var stalkers: Array = []
	for c in creatures.list:
		if c.k == Defs.Creature.STALKER:
			stalkers.append(Vector2i(c.x / Defs.SUB, c.y / Defs.SUB))
	if colony == null:   # nowhere to go home to: the nearest free tile to where he fell
		var h := hero_tile()
		for off: Vector2i in Colony._rings(16):
			var q := Vector2i(posmod(h.x + off.x, Defs.WORLD_W), h.y + off.y)
			if hero_free(q.x * Defs.SUB + Defs.SUB / 2, q.y * Defs.SUB + Defs.SUB / 2):
				return q
		return h
	var best: Vector2i = colony.home
	var best_score := -1
	for b in colony.buildings:
		if not b.done:
			continue
		var tier := 0
		if b.kind == "campfire":
			tier = 2
		elif Colony.is_housing_kind(b.kind):
			tier = 1
		elif b.kind != "crate":
			continue
		for k in colony._ring_goals(b):
			var p := Defs.key_tile(k)
			if not hero_free(p.x * Defs.SUB + Defs.SUB / 2, p.y * Defs.SUB + Defs.SUB / 2):
				continue
			var dmin := 30
			for st: Vector2i in stalkers:
				dmin = mini(dmin, Defs.tile_dist(p, st))
			var score := tier * 1000 + dmin
			if score > best_score:
				best = p
				best_score = score
	return best

## QA-1: pushing without moving for HERO_UNSTICK_TICKS inside a small pocket closed off by
## buildings (walled in by his own colony): moved to the nearest free tile outside it.
func _check_stuck() -> void:
	if (move_dx == 0 and move_dy == 0) or hero_x != prev_x or hero_y != prev_y:
		hero_stuck = 0
		return
	hero_stuck += 1
	if hero_stuck < Defs.HERO_UNSTICK_TICKS:
		return
	hero_stuck = 0
	var h := hero_tile()
	var pocket := _pocket(h, {})
	if pocket.is_empty():
		return
	for off: Vector2i in Colony._rings(16):
		var p := Vector2i(posmod(h.x + off.x, Defs.WORLD_W), h.y + off.y)
		if pocket.has(Defs.tkey(p.x, p.y)) or not hero_free(p.x * Defs.SUB + Defs.SUB / 2, p.y * Defs.SUB + Defs.SUB / 2):
			continue
		if not _pocket(p, {}).is_empty():
			continue                  # another closed pocket: keep looking
		hero_x = p.x * Defs.SUB + Defs.SUB / 2
		hero_y = p.y * Defs.SUB + Defs.SUB / 2
		prev_x = hero_x
		prev_y = hero_y
		event("You squeezed out between the buildings.", _acting)
		return

## The tiles of the small pocket round `start` (4-way flood over passable tiles, `extra` keys
## counted as building tiles) if it is closed within HERO_TRAP_TILES and a building is part of
## its wall; else {} (open ground, or a natural pocket the colony didn't make).
func _pocket(start: Vector2i, extra: Dictionary) -> Dictionary:
	var seen := {Defs.tkey(start.x, start.y): true}
	var open: Array = [start]
	var walled := false
	var i := 0
	while i < open.size():
		var q: Vector2i = open[i]
		i += 1
		for dd: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nx: int = q.x + dd.x
			var ny: int = q.y + dd.y
			var k := Defs.tkey(nx, ny)
			if seen.has(k):
				continue
			if extra.has(k) or world.blocked.has(k):
				walled = true
				continue
			if not world.passable(nx, ny):
				continue
			seen[k] = true
			if seen.size() >= Defs.HERO_TRAP_TILES:
				return {}
			open.append(Vector2i(posmod(nx, Defs.WORLD_W), ny))
	return seen if walled else {}

func _tick_hero_attack() -> void:
	if hero_cd > 0:
		hero_cd -= 1
	if hero_swing > 0:
		hero_swing -= 1
	if not attack_on or hero_cd > 0 or hero_swimming():
		return                                       # (no strikes from the water: swim lane)
	hero_cd = Defs.HERO_ATTACK_TICKS
	hero_swing = 6
	var c = creatures.in_reach(self, attack_id)
	if c != null:
		creatures.hit(self, c, Defs.HERO_DMG)

func _reveal() -> void:
	explore.reveal_now(self)    # mapfog: every vision source at its cell now (was: REVEAL_CHUNKS squares)

## Hand gathering: the hero works the target tile while it stays in reach and gatherable.
func _tick_hero_gather() -> void:
	if hero_gather < 0:
		return
	var p := Defs.key_tile(hero_gather)
	var step := hero_step(p)
	if step == "" or not can_hero_gather(p):
		hero_gather = -1
		hero_work = 0
		return
	if pack_total() >= pack_limit() and _hero_needs_room(p):
		hero_gather = -1
		hero_work = 0
		_pack_full_msg()
		return
	if hero_swimming():
		return                                       # swim lane: no work from the water (the target is kept)
	hero_work += 1
	if hero_work < hero_work_need(step, p):
		return
	hero_work = 0
	match step:
		"cut":
			var y: Array = colony.hero_harvest(p, hero_tile())
			if not y.is_empty():                 # light things (berries) go straight into the pack
				hero_gather = -1
				var got := pack_add(y[0], y[1])
				if got < int(y[1]) or pack_total() >= pack_limit():
					_pack_full_msg()
			# else lane hauling: a trunk / stone chunks lie there now; keep working the spot (buck, pick up)
		"buck":
			colony.ground.buck(hero_gather)
		"take":
			hero_gather = -1
			var g = colony.ground.get_pile(Defs.tkey(p.x, p.y))
			var r := Hauling.res_of(int(g[Hauling.K]))
			var want: int = colony.ground.free_units(Defs.tkey(p.x, p.y))
			var got: int = pack_add(r, colony.ground.take(Defs.tkey(p.x, p.y), mini(want, pack_limit() - pack_total())))
			if got < want:
				_pack_full_msg()

## Lane hauling: what working tile p by hand does next: "cut" (a tree, rock, boulder or bush), "buck" (cut a
## trunk lying there into logs), "take" (pick a pile up into the pack) or "" (nothing to do there).
func hero_step(p: Vector2i, dig: bool = false) -> String:
	if colony == null:
		return ""   # what he cuts lies on a colony's ground: no colony, no gathering
	var tk := Defs.tkey(p.x, p.y)
	var cur: int = world.tile(p.x, p.y)
	if Defs.GATHER.has(cur) and not world.blocked.has(tk):
		return "cut"
	# Lane v021-qol2: a stump is dug out only once nothing lies on it, so felling a tree (trunk, logs, pick up) ends
	# with the stump left standing; working the bare stump digs it out only when asked to (`dig`, or the gather
	# command's "dig" flag = hero_dig), so an old command stream that gathers at a stump still does nothing there.
	var g = null if colony.ground.is_empty() else colony.ground.get_pile(tk)
	if g == null:
		return "cut" if Defs.DIG.has(cur) and (dig or tk == hero_dig) and not world.blocked.has(tk) else ""
	if int(g[Hauling.K]) == Hauling.TRUNK:
		return "buck"
	return "take" if colony.ground.free_units(tk) > 0 else ""

## MP-CORE: the same for player `pid` (-1 = the acting player): enters that player when another acts.
func hero_step_for(p: Vector2i, pid: int, dig: bool = false) -> String:
	if pid < 0 or pid == _acting:
		return hero_step(p, dig)
	var was := _acting
	_enter_player(players[pid])
	var r := hero_step(p, dig)
	_enter_player(players[was])
	return r

## Ticks of work the hero's next step on tile p takes (better tools speed up cutting and bucking). Lane hauling:
## felling + bucking + picking up a tree (mining + picking up a rock) adds up to HERO_WORK_TICKS, as one cut did.
func hero_work_need(step: String, p: Vector2i) -> int:
	var need := _hero_work_plain(step, p)
	return need if pl_work == 100 else need * 100 / pl_work   # lane planet-rules: thin or toxic air slows outdoor work

func _hero_work_plain(step: String, p: Vector2i) -> int:
	var tools: int = colony.tech.bonus_pct("tools") if colony != null else 100
	match step:
		"buck":
			return Hauling.HERO_BUCK_TICKS * 100 / tools
		"take":
			return Hauling.HERO_PICKUP_TICKS
	var cut := Defs.HERO_WORK_TICKS
	if Defs.DIG.has(world.tile(p.x, p.y)):   # lane v021-qol2: dig a stump (then pick its log up): 2 s in all
		cut = int(Defs.DIG[world.tile(p.x, p.y)][3]) - Hauling.HERO_PICKUP_TICKS
		return cut * 100 / tools
	var g = Defs.GATHER.get(world.tile(p.x, p.y))
	if g != null and Hauling.is_ground_res(int(g[0])):
		cut -= Hauling.HERO_PICKUP_TICKS + (Hauling.HERO_BUCK_TICKS if world.tile(p.x, p.y) == Defs.Terrain.FOREST else 0)
	return cut * 100 / tools   # stage 3: better tools

## View: 0..1 progress of the hero's current step (break cracks).
func hero_work_frac() -> float:
	if hero_gather < 0:
		return 0.0
	var p := Defs.key_tile(hero_gather)
	return float(hero_work) / maxi(1, hero_work_need(hero_step(p), p))

## MP-CORE: the same for player `pid` (-1 = the acting player): enters that player when another acts.
func hero_work_frac_for(pid: int) -> float:
	if pid < 0 or pid == _acting:
		return hero_work_frac()
	var was := _acting
	_enter_player(players[pid])
	var r := hero_work_frac()
	_enter_player(players[was])
	return r

## True if a full pack stops the hero's next step on p (DESIGN "Hero carrying": gathering stops with "Pack
## full"): cutting anything and picking a pile up do; cutting a trunk lying there into logs does not.
func _hero_needs_room(p: Vector2i) -> bool:
	return hero_step(p) != "buck"

func can_hero_gather(p: Vector2i, dig: bool = false) -> bool:
	return Defs.tile_dist(hero_tile(), Vector2i(posmod(p.x, Defs.WORLD_W), p.y)) <= Defs.HERO_REACH 		and hero_step(p, dig) != ""

## MP-CORE: the same for player `pid` (-1 = the acting player): enters that player when another acts.
func can_hero_gather_for(p: Vector2i, pid: int, dig: bool = false) -> bool:
	if pid < 0 or pid == _acting:
		return can_hero_gather(p, dig)
	var was := _acting
	_enter_player(players[pid])
	var r := can_hero_gather(p, dig)
	_enter_player(players[was])
	return r

## "" if a building can be placed with its top-left at (x, y), else the reason (UI ghost uses it).
## MP-CORE: with more than one player also no other present hero on the footprint, never wall any present hero
## in, and not inside another player's land (net/MP_CONTRACT.md 2). One player: today's checks, order and strings.
## v0.2.4 wire: `lv` as Colony.placement_error's (a Levels.place_as'd level, -1 = the kind's own row).
func placement_error(kind: String, x: int, y: int, lv: int = -1) -> String:
	if colony == null:
		return "you have no colony here"
	var e: String = colony.placement_error(kind, x, y, lv)
	if e != "":
		return e
	var s: Vector2i = Defs.bdef(kind).size if lv < 0 else Levels.size(kind, lv)
	var multi := players.size() > 1
	if multi:
		e = _land_error(x, y, s)
		if e != "":
			return e
	return hero_block(x, y, s)

## "" if no hero in the world stands on the footprint s at (x, y) or would be walled in by it, else the reason. Used by
## a placement and by a lot that grows (Levels.grow_error; there the acting player may be away: his hero isn't there).
func hero_block(x: int, y: int, s: Vector2i) -> String:
	var multi := players.size() > 1
	var here: bool = _act == null or _act.present
	if here and _hero_on(hero_x, hero_y, x, y, s):
		return "the hero is standing there"
	if multi:
		for p in players:
			if p != _act and p.present and _hero_on(p.hero.x, p.hero.y, x, y, s):
				return "%s's hero is standing there" % _who(p)
	# QA-1: never close the last way out round the hero.
	var foot := {}
	if here and _walls_in(hero_tile(), x, y, s, foot):
		return "that would wall the hero in"
	if multi:
		for p in players:
			if p != _act and p.present and _walls_in(p.hero.tile(), x, y, s, foot):
				return "that would wall %s's hero in" % _who(p)
	return ""

## MP-CORE: the same for player `pid` (-1 = the acting player): enters that player when another acts.
func placement_error_for(kind: String, x: int, y: int, pid: int, lv: int = -1) -> String:
	if pid < 0 or pid == _acting:
		return placement_error(kind, x, y, lv)
	var was := _acting
	_enter_player(players[pid])
	var r := placement_error(kind, x, y, lv)
	_enter_player(players[was])
	return r

## True if a hero hitbox centred at (hx, hy) overlaps the footprint s at (x, y).
func _hero_on(hx: int, hy: int, x: int, y: int, s: Vector2i) -> bool:
	var h := Defs.HERO_HALF
	var hx0 := _fdiv(hx - h, Defs.SUB)
	var hx1 := _fdiv(hx + h - 1, Defs.SUB)
	var hy0 := _fdiv(hy - h, Defs.SUB)
	var hy1 := _fdiv(hy + h - 1, Defs.SUB)
	for ty in range(hy0, hy1 + 1):
		for tx in range(hx0, hx1 + 1):
			var rx := Defs.wrap_dx(tx, x)
			if rx >= 0 and rx < s.x and ty >= y and ty < y + s.y:
				return true
	return false

## True if the footprint s at (x, y) would close a small pocket round the hero tile ht (QA-1). `foot` is filled
## with the footprint's tile keys on first need, so several heroes share it.
func _walls_in(ht: Vector2i, x: int, y: int, s: Vector2i, foot: Dictionary) -> bool:
	if Defs.tile_dist(ht, Vector2i(posmod(x, Defs.WORLD_W), y)) > maxi(s.x, s.y) + 8:
		return false
	if foot.is_empty():
		for oy in s.y:
			for ox in s.x:
				foot[Defs.tkey(x + ox, y + oy)] = true
	return not _pocket(ht, foot).is_empty()

## MP-CORE: a footprint tile inside another player's land (its Defs.COLONY_RADIUS square, or v0.2.3 one of its
## outpost claims), else "". `me`: the player asking.
func _land_error(x: int, y: int, s: Vector2i, me = _act) -> String:
	for p in players:
		if p == me or p.colony == null:
			continue
		var home: Vector2i = p.colony.home
		for oy in s.y:
			for ox in s.x:
				if Defs.tile_dist(Vector2i(posmod(x + ox, Defs.WORLD_W), y + oy), home) <= Defs.COLONY_RADIUS:
					return _land_msg(p)
	for oy in s.y:
		for ox in s.x:
			var co := Outp.claim_owner(self, Vector2i(posmod(x + ox, Defs.WORLD_W), y + oy))
			if co >= 0 and players[co] != me:
				return _land_msg(players[co])
	return ""

static func _land_msg(p) -> String:
	return ("that land belongs to the %s" % p.civ) if p.civ != "" else "that land belongs to another colony"

## A player's name for messages.
static func _who(p) -> String:
	return p.name if p.name != "" else "another player"

func _move_hero() -> void:
	if move_dx == 0 and move_dy == 0:
		return
	var v := Defs.HERO_SPEED if (move_dx == 0 or move_dy == 0) else Defs.HERO_SPEED_DIAG
	v = v * int(Defs.HERO_GAIT_PCT[gait]) / 100      # sprint 150 %, sneak 40 % (integer math)
	if pl_walk != 100:
		v = PlanetRules.part(v, pl_walk)             # lane planet-rules: gravity (game/hero_predict.gd does the same)
	if colony != null and not colony.roads.is_empty() and colony.roads.has(Defs.tkey(hero_x / Defs.SUB, hero_y / Defs.SUB)):
		v = v * Defs.ROAD_SPEED_PCT / 100            # stage 3: roads
	if weather_on:
		if colony != null:
			v = v * colony.move_pct / 100   # lane sun-l3: the weather at home (Weather.move_pct_b)
	elif storm_t > 0:
		v = v * Defs.STORM_SPEED_PCT / 100
	if hero_cold > 0:
		v = v * Defs.HERO_COLD_SLOW_PCT / 100
	if not pack.is_empty():
		v = v * Hauling.hero_pct(pack) / 100         # lane hauling: a heavy pack slows the hero
	if hero_swimming():
		v = v * Defs.SWIM_SPEED_PCT / 100            # swimming (rivers and lakes; a bridge deck is not water)
	if move_dx != 0:
		_move_axis(move_dx * v, 0)
	if move_dy != 0:
		_move_axis(0, move_dy * v)

## Move along one axis as far as possible (up to amount) without overlapping impassable tiles.
func _move_axis(ax: int, ay: int) -> void:
	var amount := absi(ax + ay)
	var sx := signi(ax)
	var sy := signi(ay)
	if not hero_swim_free(hero_x, hero_y) or hero_swim_free(hero_x + ax, hero_y + ay):
		_set_hero(hero_x + ax, hero_y + ay)
		return
	var lo := 0
	var hi := amount
	while hi - lo > 1:
		var mid := (lo + hi) / 2
		if hero_swim_free(hero_x + sx * mid, hero_y + sy * mid):
			lo = mid
		else:
			hi = mid
	_set_hero(hero_x + sx * lo, hero_y + sy * lo)

func _set_hero(x: int, y: int) -> void:
	hero_x = posmod(x, Defs.WORLD_W_SUB)
	hero_y = clampi(y, 0, Defs.WORLD_H_SUB - 1)

static func _fdiv(a: int, b: int) -> int:
	return (a - posmod(a, b)) / b

## True if the hero hitbox centred at (x, y) overlaps no impassable tile.
func hero_free(x: int, y: int) -> bool:
	var h := Defs.HERO_HALF
	var tx0 := _fdiv(x - h, Defs.SUB)
	var tx1 := _fdiv(x + h - 1, Defs.SUB)
	var ty0 := _fdiv(y - h, Defs.SUB)
	var ty1 := _fdiv(y + h - 1, Defs.SUB)
	for ty in range(ty0, ty1 + 1):
		for tx in range(tx0, tx1 + 1):
			if not world.passable(tx, ty):
				return false
	return true

## hero_free for walking: the hero also swims, so open water counts as free (hero_free stays land-only: safe spots).
func hero_swim_free(x: int, y: int) -> bool:
	var h := Defs.HERO_HALF
	var tx0 := _fdiv(x - h, Defs.SUB)
	var tx1 := _fdiv(x + h - 1, Defs.SUB)
	var ty0 := _fdiv(y - h, Defs.SUB)
	var ty1 := _fdiv(y + h - 1, Defs.SUB)
	for ty in range(ty0, ty1 + 1):
		for tx in range(tx0, tx1 + 1):
			if not world.passable(tx, ty) and (world.tile(tx, ty) != Defs.Terrain.WATER or world.blocked.has(Defs.tkey(tx, ty))):
				return false
	return true

func hero_tile() -> Vector2i:
	return Vector2i(hero_x / Defs.SUB, hero_y / Defs.SUB)

## MP-CORE: player `pid`'s hero tile (-1 = the acting player's; another player's Hero is current, changes 11).
func hero_tile_for(pid: int) -> Vector2i:
	if pid < 0 or pid == _acting:
		return Vector2i(hero_x / Defs.SUB, hero_y / Defs.SUB)
	return players[pid].hero.tile()

# --- Stage 2: hero pack ---------------------------------------------------------------

func pack_limit() -> int:
	return Defs.HERO_PACK_LIMIT

func pack_total() -> int:
	var n := 0
	for k in pack:
		n += int(pack[k])
	return n

## How many of resource r (index) the pack holds.
func pack_count(r: int) -> int:
	return int(pack.get(Defs.RES_IDS[r], 0))

## MP-CORE: the pack calls for player `pid` (-1 = the acting player; another player's Hero is current, changes 11).
func pack_limit_for(_pid: int) -> int:
	return Defs.HERO_PACK_LIMIT

func pack_total_for(pid: int) -> int:
	var pk: Dictionary = pack if pid < 0 or pid == _acting else players[pid].hero.pack
	var n := 0
	for k in pk:
		n += int(pk[k])
	return n

func pack_count_for(r: int, pid: int) -> int:
	if pid < 0 or pid == _acting:
		return int(pack.get(Defs.RES_IDS[r], 0))
	return int(players[pid].hero.pack.get(Defs.RES_IDS[r], 0))

## Add up to n of resource r (index) to the pack, as much as fits. Returns what went in.
func pack_add(r: int, n: int) -> int:
	var got := mini(n, maxi(0, pack_limit() - pack_total()))
	if got > 0:
		var k: String = Defs.RES_IDS[r]
		pack[k] = int(pack.get(k, 0)) + got
	return got

## Remove up to n of resource r (index) from the pack. Returns what came out.
func pack_take(r: int, n: int) -> int:
	var k: String = Defs.RES_IDS[r]
	var got := mini(n, int(pack.get(k, 0)))
	if got > 0:
		pack[k] = int(pack[k]) - got
		if int(pack[k]) == 0:
			pack.erase(k)
	return got

var _pack_msg_tick := -1000   # view-only: throttles the "pack full" toast (not saved/hashed)
func _pack_full_msg() -> void:
	if tick - _pack_msg_tick >= Defs.TICK_RATE * 2:
		_pack_msg_tick = tick
		event("Pack full (%d/%d): deposit at storage or the crate." % [pack_total(), pack_limit()], _acting)

## The storage building the hero is using, or null (with a toast saying why).
func _use_storage(storage_id: int):
	if hero_down > 0:
		return null
	var b = colony.storage_building(storage_id)
	if b == null:
		event("That isn't a finished storage building.", _acting)
		return null
	if colony.dist_to_building(hero_tile(), b) > Defs.HERO_USE_REACH:
		event("Too far away: walk up to the %s." % Levels.name_of(b).to_lower(), _acting)
		return null
	return b

## Pack -> storage. res "" = everything; n -1 = all of it. Capped by free storage.
func _pack_deposit(storage_id: int, res: String, n: int) -> void:
	if _use_storage(storage_id) == null:
		return
	var list: Array = []
	if res == "":
		for r in Defs.RES_COUNT:
			list.append(r)
		n = -1
	else:
		var r := Defs.res_index(res)
		if r < 0:
			return
		list.append(r)
	var moved := 0
	var full := false
	for r in list:
		var want := pack_count(r) if n < 0 else mini(n, pack_count(r))
		if want <= 0:
			continue
		var got: int = colony.deposit_goods(r, want)   # QA-2: keeps the food room free
		pack_take(r, got)
		moved += got
		if got < want:
			full = true
	if full:
		event("Storage full: %s." % ("nothing fit" if moved == 0 else "only %d went in" % moved), _acting)

## Storage -> pack. n -1 = as much as fits. Capped by the pack limit and unreserved stock.
func _pack_withdraw(storage_id: int, res: String, n: int) -> void:
	if _use_storage(storage_id) == null:
		return
	var r := Defs.res_index(res)
	if r < 0:
		return
	var room := pack_limit() - pack_total()
	var want := room if n < 0 else mini(n, room)
	if want <= 0:
		if room <= 0:
			_pack_full_msg()
		return
	var got: int = colony.hand_out(r, want)
	pack_add(r, got)

# --- Stage 2: console cheats (deterministic commands) -------------------------------------

func _cheat(name: String, args: Array) -> void:
	var a0 = args[0] if args.size() > 0 else null
	var a1 = args[1] if args.size() > 1 else null
	if colony == null and name.to_lower() in COLONY_CHEATS:
		event("You have no colony here.")
		return
	match name.to_lower():
		"time_set", "time":
			var t := -1
			var key := _arg_str(a0)
			match key:
				"day", "morning": t = Defs.START_DAY_TIME
				"noon": t = Defs.NIGHT_START / 2
				"night": t = Defs.NIGHT_START
				"midnight": t = Defs.NIGHT_START + (Defs.DAY_TICKS - Defs.NIGHT_START) / 2
				_:
					if key.is_valid_int() or key.is_valid_float():
						t = posmod(_arg_int(a0, 0), Defs.DAY_TICKS)
			if t < 0:
				event("Usage: /time set day|noon|night|midnight|<ticks>")
				return
			day_time = t if not sun_on else posmod(t - Sun.offset(_home_x()), Defs.DAY_TICKS)   # sun on: the home's local time
			event("Time set to %s." % ("night" if is_night() else "day"))
		"sun":   # lane sun-l1: "/sun on", the one-way real-sun switch (applies at the next planet day boundary)
			if _arg_str(a0) == "on":
				event(sun_switch_on())
			else:
				event("Usage: /sun on  (the real sun is %s)" % ("on" if sun_on else ("coming on at the next dawn" if sun_pending else "off")))
		"weather":
			if _arg_str(a0) == "on" or weather_on:   # lane sun-l3: the one-way switch, then forced systems
				_wx_cheat(_arg_str(a0), a1)
				return
			match _arg_str(a0):
				"clear":
					storm_t = 0
					storm_next = tick + Defs.STORM_GAP[0]
					event("The sky clears.")
				"storm", "rain":
					# QA-2: a length must be a positive number of seconds, at most CHEAT_STORM_MAX_S
					# ("/weather storm 999999" was an 8-hour storm; "-5" a silent random one).
					if a1 != null and (not _is_num(a1) or _arg_int(a1, 0) <= 0):
						event("Usage: /weather storm [seconds 1-%d]" % Defs.CHEAT_STORM_MAX_S)
						return
					var secs := mini(_arg_int(a1, 0), Defs.CHEAT_STORM_MAX_S)
					storm_t = secs * Defs.TICK_RATE if secs > 0 else rng.randi_range(Defs.STORM_LEN[0], Defs.STORM_LEN[1])
					storm_next = tick
					event("A storm hits! Everyone slows down; colonists take shelter.%s" % [
						" (Length capped at %d s.)" % Defs.CHEAT_STORM_MAX_S if a1 != null and _arg_int(a1, 0) > secs else ""])
				_:
					event("Usage: /weather clear|storm|on")
		"citizens":   # citizens phase 1 (lane cit1): the flag for new worlds; a world keeps what it landed with
			var v := _arg_str(a0)
			if v == "on" or v == "off":
				citizens_new_worlds = v == "on"
			event("Citizens: %s for new worlds (this world: %s). Usage: /citizens on|off" % [
				"on" if citizens_new_worlds else "off", "on" if colony != null and colony.cit != null else "off"])
		"give":
			var r := Defs.res_index(a0) if a0 != null else -1
			var n := _arg_int(a1, 1)
			if r < 0 or (a1 != null and not _is_num(a1)):   # QA-2: "/give food abc" gave 1
				event("Usage: /give <resource> <n>  (%s)" % ", ".join(Defs.RES_IDS))
				return
			if n >= 0:
				var got: int = colony.deposit_goods(r, n)   # QA-2: keeps the food room free
				event("Gave %d %s%s." % [got, Defs.RES_NAMES[r], "" if got == n else " (storage full)"])
			else:
				var took: int = colony.hand_out(r, -n)
				event("Took %d %s." % [took, Defs.RES_NAMES[r]])
		"tp", "teleport":
			if a0 == null or a1 == null or not _is_num(a0) or not _is_num(a1):
				event("Usage: /tp <x> <y>  (numbers)")
				return
			# QA-2: y is kept out of the polar ice, and the nearest free tile is searched up to
			# CHEAT_TP_SEARCH rings; none = refused (the hero used to land stuck in the ice).
			var tx := posmod(_arg_int(a0, 0), Defs.WORLD_W)
			var ty := clampi(_arg_int(a1, 0), Defs.POLAR_BAND, Defs.WORLD_H - 1 - Defs.POLAR_BAND)
			var spot := Vector2i(-1, -1)
			for off: Vector2i in Colony._rings(Defs.CHEAT_TP_SEARCH):
				var q := Vector2i(posmod(tx + off.x, Defs.WORLD_W), ty + off.y)
				if hero_free(q.x * Defs.SUB + Defs.SUB / 2, q.y * Defs.SUB + Defs.SUB / 2):
					spot = q
					break
			if spot.x < 0:
				event("No free ground near %d, %d: try somewhere else." % [tx, ty])
				return
			hero_x = spot.x * Defs.SUB + Defs.SUB / 2
			hero_y = spot.y * Defs.SUB + Defs.SUB / 2
			prev_x = hero_x
			prev_y = hero_y
			hero_gather = -1
			hero_work = 0
			_reveal()
			event("Teleported to %d, %d." % [spot.x, spot.y])
		"spawn":
			var kind := -1
			var ks := _arg_str(a0).replace("_", " ")
			for i in Defs.CREATURE_NAMES.size():
				if ks == Defs.CREATURE_NAMES[i] or Defs.CREATURE_NAMES[i].ends_with(ks) and ks != "" or ks == str(i):
					kind = i
					break
			if ks == "sheep":
				kind = Defs.Creature.GRAZER
			if kind < 0:
				event("Usage: /spawn grazer|stalker [n]")
				return
			var n := clampi(_arg_int(a1, 1), 1, 50)
			var made := 0
			var h := hero_tile()
			for i in n * 12:
				if made >= n:
					break
				var p := Vector2i(posmod(h.x + rng.randi_range(-6, 6), Defs.WORLD_W), h.y + rng.randi_range(-6, 6))
				if Defs.tile_dist(p, h) < 2 or not world.passable(p.x, p.y):
					continue
				var c: Dictionary = creatures.spawn(kind, p)
				c.t = rng.randi_range(10, 120)
				made += 1
			event("Spawned %d %s." % [made, Defs.CREATURE_NAMES[kind]])
		"difficulty":
			var v := -1
			var ds := _arg_str(a0)
			for i in Defs.DIFFICULTY_NAMES.size():
				if ds == Defs.DIFFICULTY_NAMES[i].to_lower() or ds == str(i):
					v = i
			if v < 0:
				event("Usage: /difficulty peaceful|chill|hard")
				return
			difficulty = v
			_set_difficulty(v)
			event("Difficulty: %s." % Defs.DIFFICULTY_NAMES[v])
		"speed":
			var v := _arg_int(a0, 0)
			if v < 1 or v > 3:
				event("Usage: /speed 1|2|3")
				return
			speed = v
			event("Speed %dx." % v)
		"unlock_tech":
			var id := _arg_str(a0)
			if id == "all":
				colony.tech.unlock_all(true)
			elif colony.tech.node(id).is_empty():
				event("Usage: /unlock_tech <id>|all")
				return
			else:
				colony.tech.unlock(id)
			event("Unlocked %s." % ("everything" if id == "all" else colony.tech.name_of(id)))
		"research":
			var done: Array = colony.tech.add_points(maxi(0, _arg_int(a0, 50)))
			for id in done:
				event("Research complete: %s." % colony.tech.name_of(id))
		"start_fire":
			var target = colony.building(_arg_int(a0, 0)) if a0 != null else null
			if target == null:
				var best_d := 1 << 30
				for b in colony.buildings:
					var dd := Defs.tile_dist(hero_tile(), colony.center(b))
					if b.done and Hazards.can_burn(b) and int(b.get("fire", 0)) == 0 and dd < best_d:
						target = b
						best_d = dd
			if target == null or not Hazards.ignite(colony, target):
				event("Nothing wooden to set alight.")
		"wear":
			var wb = colony.building(_arg_int(a0, 0))
			if wb == null or not Defs.bdef(wb.kind).get("wears", false):
				event("Usage: /wear <building id> <0..100>")
				return
			wb.wear = clampi(_arg_int(a1, 50), 0, 100)
		"sandbox", "instant", "unlockall", "unlock_all", "charter", "gift", "law":
			Sandbox.cheat(self, name.to_lower(), args)   # lane sandbox: /sandbox on|off, /instant on|off, /unlockall, /charter; lane cit-sbx: /gift, /law
		_:
			event("Unknown command: %s" % name)

## An int from a cheat argument (int, float after JSON, or numeric string), else `fallback`.
## QA-2: every value is clamped to +-CHEAT_ARG_MAX before it becomes an int (a 20-digit
## "/give logs 99999999999999999999" printed an engine overflow error; "1e300" would too).
static func _arg_int(v, fallback: int) -> int:
	var m := Defs.CHEAT_ARG_MAX
	match typeof(v):
		TYPE_INT:
			return clampi(v, -m, m)
		TYPE_FLOAT:
			return int(clampf(v, -m, m)) if not is_nan(v) else fallback
		TYPE_STRING, TYPE_STRING_NAME:
			var s := str(v).strip_edges()
			if s.is_valid_int():
				var digits := s.trim_prefix("-").trim_prefix("+").lstrip("0")
				if digits.length() > 12:
					return -m if s.begins_with("-") else m
				return clampi(s.to_int(), -m, m)
			if s.is_valid_float():
				var f := s.to_float()
				return int(clampf(f, -m, m)) if not is_nan(f) else fallback
	return fallback

## True if a cheat argument reads as a number (ints, floats, numeric strings).
static func _is_num(v) -> bool:
	match typeof(v):
		TYPE_INT, TYPE_FLOAT:
			return true
		TYPE_STRING, TYPE_STRING_NAME:
			var s := str(v).strip_edges()
			return s.is_valid_int() or s.is_valid_float()
	return false

## A cheat argument as trimmed lower-case text ("" if missing). Ints from JSON (floats) lose ".0".
static func _arg_str(v) -> String:
	if v == null:
		return ""
	if typeof(v) == TYPE_FLOAT and v == floorf(v):
		return str(int(v))
	return str(v).strip_edges().to_lower()

# --- State ----------------------------------------------------------------------

## Everything that defines the game state, in a fixed order (used by tests and saves).
## MP-CORE: one player, not mp_world() = exactly the single-player array; else + player 0's identity and
## player_state(p) for every p >= 1 (net/MP_CONTRACT.md 6).
func state_array() -> Array:
	var a := _state_p0()
	if mp_world():
		var p0 = players[0]
		a.append([p0.name, p0.civ, p0.color, p0.joined, p0.present])
		if p0.lost_at > 0:
			a.append(["lost0", p0.lost_at])   # only while lost (older hashes unchanged)
		for i in range(1, players.size()):
			a.append(player_state(i))
	if letters != null and letters.has_state():
		a.append(letters.canonical())   # lane letters: only once a letter exists (older hashes unchanged)
	if deals != null and deals.has_state():
		a.append(deals.canonical())   # civs-b1: only once a deal exists (older hashes unchanged)
	if diplo != null and diplo.has_state():
		a.append(diplo.canonical())   # civs-c1: the same
	if civ_war != null and civ_war.has_state():
		a.append(civ_war.canonical())   # war-l1: only while a civ is at war with a colony
	if town_fight != null and town_fight.has_state():
		a.append(town_fight.canonical())   # war-l4: only once soldiers fought in a town
	if held_towns != null and held_towns.has_state():
		a.append(held_towns.canonical())   # war-l6: only once a town was taken
	if drops != null and not drops.is_empty():
		a.append(drops.canonical())   # orbit-3: only while soldiers from orbit are down
	if transport != null and transport.has_state():
		a.append(transport.canonical())   # v0.2.3 transport: only once a port exists (older hashes unchanged)
	if sun_on or sun_pending:
		a.append(["sun", sun_on, sun_pending, sun_since])   # lane sun-l1: only once switched (older hashes unchanged)
	if weather_on or wx_pending:
		a.append(wx_state())   # lane sun-l3: only once switched (older hashes unchanged)
	if not land_rules.is_empty():
		a.append(["land_rules", JSON.stringify(land_rules, "", true)])   # only in a world begun by new_world
	if not joining.is_empty():
		a.append(_joining_state())   # fix13: only while a colony is on its way (older hashes unchanged)
	if ids_kept() > 0:
		a.append(["ids", ids_kept()])   # SPACE: only on a planet whose last town is gone (all others unchanged)
	return a

## SPACE: the world's id counter while no colony is there to carry it into the save and the hash: the last town here is
## gone, and the next one goes on counting where that one stopped. 0 = a colony carries it, or nothing was ever counted.
func ids_kept() -> int:
	return world.next_id if world.next_id > 1 and rules_colony() == null else 0

## fix13 (rc-review-player #2): the hashed part of the join queue: each colony on its way and how far its landing
## search has got (the counters every machine reaches on the same tick: steps, units, memo / flood memo / seen
## sizes, the cursors). A peer whose search answered a step differently shows up at once, not when the colony lands.
func _joining_state() -> Array:
	var a: Array = ["joining"]
	for j: Dictionary in joining:
		a.append([int(j["pid"]), String(j["name"]), String(j["civ"]), int(j["color"]), bool(j.get("off", false))]
				+ Player.spread_canonical(j["ls"]) + (["fail"] if bool(j.get("fail", false)) else []))
	return a

## The shared (world) part of the hashed state: clock, weather, RNG, queue, terrain diffs, creatures, army.
func world_state() -> Array:
	return [seed, tick, paused, speed, rng.state, _queue.size(), difficulty, world.diffs_to_array(),
		day_time, day, storm_t, storm_next, creatures.canonical()] + _army_state() + _war_state()

## One player's part of the hashed state (MP-NET's sliced hash). Reads the player directly (no acting switch); the
## acting hero's live values are flushed to its Hero first (net/MP_CONTRACT.md, changes 11).
func player_state(pid: int, with_colony := true) -> Array:
	_flush_hero()
	var p = players[pid]
	var h = p.hero
	var c = p.colony
	var a := [p.present, p.defeated, h.x, h.y, h.prev_x, h.prev_y, h.move_dx, h.move_dy, h.gait, h.gather, h.work,
		h.hp, h.down, h.calm, h.cold, h.cd, h.swing, h.guard, h.stuck, h.attack_on, h.attack_id,
		JSON.stringify(h.pack, "", true), p.explore.canonical()]
	if h.air != 0:
		a.append(["air", h.air])   # swimming breath: only while short of it (dry hashes unchanged)
	if h.dig >= 0:
		a.append(["dig", h.dig])   # net-small: only once a dig was asked (older hashes unchanged)
	if not p.orders.is_empty():
		a.append(p.orders.canonical())
	if c == null:   # no colony on this world
		a.append("no colony")
		if p.goals.has_state():
			a.append(p.goals.canonical())
		return a
	if not c.ground.is_empty():
		a.append(c.ground.canonical())
	if p.families != null and p.families.has_state():
		a.append(p.families.canonical())
	if p.trade != null and p.trade.has_state():
		a.append(p.trade.canonical())
	if c.cit_host != null:
		a.append(c.cit_host.canonical())
	if p.goals.has_state():
		a.append(p.goals.canonical())   # lane goal-cards: only once goals are touched (older hashes unchanged)
	if p.lost_at > 0:
		a.append(["lost", p.lost_at])   # only while his colony is lost (older hashes unchanged)
	if with_colony:
		a.append(c.canonical())
	return a

## Today's (single-player) hashed array: player 0 at the top level.
func _state_p0() -> Array:
	return [seed, tick, hero_x, hero_y, prev_x, prev_y, move_dx, move_dy, paused, speed, rng.state, _queue.size(),
		difficulty, hero_gather, hero_work, colony.canonical() if colony != null else "no colony", world.diffs_to_array(),
		day_time, day, storm_t, storm_next, hero_hp, hero_down, hero_calm, hero_cold, hero_cd, hero_swing, hero_guard, hero_stuck,
		attack_on, attack_id, game_over, creatures.canonical(), explored.size(), gait,
		JSON.stringify(pack, "", true), explore.canonical()] + ([orders.canonical()] if not orders.is_empty() else []) 		+ ([colony.ground.canonical()] if colony != null and not colony.ground.is_empty() else []) \
		+ ([families.canonical()] if families != null and families.has_state() else []) \
		+ ([trade.canonical()] if trade != null and trade.has_state() else []) \
		+ _army_state() + _war_state() \
		+ ([colony.cit_host.canonical()] if colony != null and colony.cit_host != null else []) \
		+ ([players[0].goals.canonical()] if players[0].goals.has_state() else []) \
		+ ([["air", hero_air]] if hero_air != 0 else []) \
		+ ([["dig", hero_dig]] if hero_dig >= 0 else [])   # lane orders, hauling, families, trade, stage 5 (army), citizens, goal cards

## Stage 5: the army's canonical rows, only when it has any (hashes of army-free games stay unchanged).
## wire-c H7: the army's Supply rides in this one entry (army.get: test stubs carry no supply).
func _army_state() -> Array:
	if army == null or (army.live == 0 and army.squads.n == 0):
		return []
	var sp = army.get("supply")
	if sp == null or sp.is_empty():
		return [army.canonical()]
	return [army.canonical() + sp.canonical()]

func state_hash() -> int:
	return hash(state_array())

## Plain-data snapshot. Big ints are strings because JSON numbers are doubles.
## lend: the buildings and people in it are the live ones, not copies (SaveSystem: text at once, or a copy of the whole).
func to_dict(lend := false) -> Dictionary:
	var q: Array = []
	for c in _queue:
		q.append(c.duplicate())
	var pd := _player_dict(players[0], lend)   # MP-CORE: player 0's keys stay at the top level, in today's order
	var d := {
		"seed": str(seed), "tick": tick, "gen": world.gen_ver,   # BIO-GEN: missing on load = 1
		"hero": pd["hero"], "prev": pd["prev"], "move": pd["move"], "gait": pd["gait"],
		"paused": paused, "speed": speed, "rng_state": str(rng.state), "queue": q,
		"difficulty": difficulty, "hero_gather": pd["hero_gather"], "hero_work": pd["hero_work"],
		"colony": pd["colony"], "diffs": world.diffs_to_array(),
		"day_time": day_time, "day": day, "weather": [storm_t, storm_next],
		"hero_health": pd["hero_health"],
		"attack": pd["attack"], "game_over": pd["game_over"],
		"creatures": creatures.to_dict(),   # mapfog: "explored" (chunk keys) now lives in "explore"
		"pack": pd["pack"],
		"explore": pd["explore"],     # mapfog (optional key; older saves get a fallback reveal)
		"orders": pd["orders"],   # lane orders (optional on load: older saves have none)
		"ground": pd["ground"],   # lane hauling (optional on load: older saves have nothing on the ground)
		"civs": civs.to_save() if civs != null else null,   # lane civs (optional key; absent in older saves)
		"families": pd["families"],   # lane families (optional key)
		"trade": pd["trade"],   # lane trade (optional key; absent = nothing met yet)
	}.merged({"army": army.to_dict()} if army != null and (army.live > 0 or army.squads.n > 0) else {}) \
		.merged({"citizens": pd["citizens"]})   # stage 5, citizens (off = marker; lane cit-bal)
	var rd: Dictionary = raids.to_dict() if raids != null else {}
	if not rd.is_empty():
		d["raids"] = rd   # raids.gd H8 (optional key: absent = fresh)
	var dd: Dictionary = defences.to_dict() if defences != null else {}
	if not dd.is_empty():
		d["defences"] = dd   # defences.gd H11 (optional key: absent = none placed)
	var sp = army.get("supply") if army != null else null
	var sd: Dictionary = sp.to_dict() if sp != null else {}
	if not sd.is_empty():
		d["army_supply"] = sd   # wire-c H7 (optional key: absent = nothing tracked; older saves migrate in _supply_load)
	var ld: Dictionary = relations.save_dict(tick) if relations != null else {}
	if not ld.is_empty():
		d["relations"] = ld   # relations.gd H13 (optional key: absent = rebuilt from the players' joined ticks)
	if not joining.is_empty():   # JOINSPREAD (optional key: absent = nobody on the way)
		var jl: Array = []
		for j: Dictionary in joining:
			var je := {"pid": j["pid"], "name": j["name"], "civ": j["civ"], "color": j["color"],
					"ls": Player.spread_to_save(j["ls"])}
			if bool(j.get("off", false)):
				je["off"] = true
			if bool(j.get("fail", false)):
				je["fail"] = true   # fix13 #3 (optional: absent = still searching)
			jl.append(je)
		d["joining"] = jl
	if pd.has("hero_dig"):
		d["hero_dig"] = pd["hero_dig"]   # lane v021-qol2: optional (a dig asked of player 0's hero)
	if pd.has("goals"):
		d["goals"] = pd["goals"]   # lane goal-cards: player 0's goals at the top level (optional; from_dict reads it)
	if not land_rules.is_empty():
		d["land_rules"] = land_rules.duplicate()   # optional: only in a world begun by new_world
	if ids_kept() > 0:
		d["ids"] = ids_kept()   # SPACE: optional, only on a planet whose last town is gone
	if mp_world():   # MP-CORE (net/MP_CONTRACT.md 5): optional; a single-player save never has it
		var pl: Array = [_player_id(players[0])]
		for i in range(1, players.size()):
			pl.append(_player_id(players[i]).merged(_player_dict(players[i], lend)))
		d["players"] = pl
	elif not players[0].present:
		d["absent"] = true   # SPACE: optional, a player without a name whose hero is on another planet or aboard a ship
	if not d.has("players") and players[0].founded >= 0:
		d["founded"] = players[0].founded   # SPACE: optional
	if world.gen_ver >= 2:   # BIO-WIDE (save v7): the planet's start set, slot order; missing = the v6 4-6 roll
		d["biomes"] = world.biome_set().hex_encode()
		var pp: Dictionary = world.gen.params_to_save()   # SPACE: the planet's settings (optional: absent = home planet)
		if not pp.is_empty():
			d["params"] = pp
	if letters != null and letters.has_state():
		d["letters"] = letters.to_dict()   # lane letters (optional key: absent = no letter ever)
	if deals != null and deals.has_state():
		d["deals"] = deals.to_dict()   # civs-b1 (optional key: absent = no deal ever)
	if diplo != null and diplo.has_state():
		d["diplo"] = diplo.to_dict()   # civs-c1 (optional key)
	if civ_war != null and civ_war.has_state():
		d["civ_war"] = civ_war.to_dict()   # war-l1 (optional key)
	if town_fight != null and town_fight.has_state():
		d["town_fight"] = town_fight.to_dict()   # war-l4 (optional key)
	if held_towns != null and held_towns.has_state():
		d["held_towns"] = held_towns.to_dict()   # war-l6 (optional key)
	if drops != null and not drops.is_empty():
		d["drops"] = drops.to_dict()   # orbit-3 (optional key)
	if transport != null and transport.has_state():
		d["transport"] = transport.to_dict()   # v0.2.3 transport (optional key: absent = no port ever)
	if sun_on or sun_pending:
		d["sun"] = [sun_on, sun_pending, sun_since]   # lane sun-l1 (optional key: absent = the shared clock; save v8)
	if weather_on or wx_pending:
		d["wx"] = _wx_save()   # lane sun-l3 (optional key: absent = the old storm; save v9)
	# Commands and heroes read the last step's fields. The clock or weather may already have changed.
	var fields := []
	for c in _wx_cols():
		fields.append([c.wx_cell, c.storm_now, c.night_call, c.cold_now])
	d["colony_weather"] = fields
	return d

## A player's identity (the "players" save entries).
static func _player_id(p) -> Dictionary:
	var d := {"pid": p.pid, "name": p.name, "civ": p.civ, "color": p.color, "joined": p.joined, "present": p.present}
	if p.lost_at > 0:
		d["lost_at"] = p.lost_at     # only while his colony is lost (older saves unchanged)
	if not p.away.is_empty():
		d["away"] = p.away.duplicate(true)   # only once he was away (older saves unchanged); not in the hash
	if p.founded >= 0:
		d["founded"] = p.founded   # SPACE: optional
	return d

## The tick this player's town began: new towns are protected from here.
static func _founded(p) -> int:
	return p.founded if p.founded >= 0 else p.joined

## One player's save keys, the top-level names (player 0's live at the top level, pid >= 1 in "players").
func _player_dict(p, lend := false) -> Dictionary:
	_flush_hero()   # the acting hero's live values reach its Hero (changes 11)
	var h = p.hero
	var c = p.colony
	var d := {
		"hero": [h.x, h.y], "prev": [h.prev_x, h.prev_y], "move": [h.move_dx, h.move_dy], "gait": h.gait,
		"hero_gather": h.gather, "hero_work": h.work,
		"colony": c.to_dict(lend) if c != null else null,   # null = no colony on this world
		"hero_health": [h.hp, h.down, h.calm, h.cold, h.cd, h.swing, h.guard, h.stuck] + ([h.air] if h.air != 0 else []),
		"attack": [h.attack_on, h.attack_id], "game_over": p.defeated,
		"pack": h.pack.duplicate(),
		"explore": p.explore.to_dict(),
		"orders": p.orders.to_dict(),
		"ground": c.ground.to_dict() if c != null else [],
		"families": p.families.to_save() if p.families != null else null,
		"trade": p.trade.to_save() if p.trade != null else null,
	}
	d["citizens"] = c.cit_host.to_save() if c != null and c.cit_host != null else CitHost.OFF_SAVE   # off = marker (lane cit-bal)
	if h.dig >= 0:
		d["hero_dig"] = h.dig   # lane v021-qol2: optional (no key = no dig asked), so saves stay byte-identical
	if p.goals.has_state():
		d["goals"] = p.goals.to_save()   # lane goal-cards: optional (no key = no goal)
	return d

func from_dict(d: Dictionary) -> void:
	var i := 0
	while load_step(d, i):
		i += 1

## from_dict one part at a time, always in this order (lane join-hitch: a join spreads them over frames): 0 the world and
## colony 0, 1 its hero, the army and the creatures, 2 the civs and the people, then one more colony each, then what
## needs them all. True = there is a part i + 1. The world is whole, and may be stepped or saved, only after the last.
func load_step(d: Dictionary, i: int) -> bool:
	var list: Array = d["players"] if typeof(d.get("players")) == TYPE_ARRAY else []
	match i:
		0: _load_world(d)
		1: _load_hero(d)
		2: _load_people(d)
		_:
			if i - 3 < list.size():
				_load_seat(list[i - 3], _old_guard(d))
			else:
				if typeof(d.get("players")) == TYPE_ARRAY:
					_load_seats_end()
				_load_end(d)
				return false
	return true

func _load_world(d: Dictionary) -> void:
	_reset_players()   # MP-CORE: player 0 loads below exactly as before; "players" (optional) adds the rest at the end
	seed = String(d["seed"]).to_int()
	# BIO-GEN: saves before v6 have no "gen" = gen 1. BIO-WIDE: gen 2 saves before v7 have no "biomes" = the old
	# 4-6 roll (Climate.roll_start_set, World's default), so their terrain and biomes stay bit-identical.
	# SPACE: "params" (optional) = the planet's settings; no save before them has any = the home planet.
	var bset := String(d.get("biomes", "")).hex_decode()
	world = World.new(seed, int(d.get("gen", 1)), bset, World.WorldGen.params_from_save(bset, d.get("params", {})))
	rng.seed = _rng_seed(seed)
	rng.state = String(d["rng_state"]).to_int()
	tick = int(d["tick"])
	hero_x = int(d["hero"][0]); hero_y = int(d["hero"][1])
	prev_x = int(d["prev"][0]); prev_y = int(d["prev"][1])
	move_dx = int(d["move"][0]); move_dy = int(d["move"][1])
	gait = String(d.get("gait", "walk"))      # older saves: walking
	if not Defs.HERO_GAIT_PCT.has(gait):
		gait = "walk"
	paused = bool(d["paused"])
	speed = int(d["speed"])
	_queue.clear()
	for c in d.get("queue", []):
		var cmd: Dictionary = c.duplicate()
		cmd["tick"] = int(cmd.get("tick", 0))
		for k in ["dx", "dy", "value", "x", "y", "id", "n", "storage_id", "x2", "y2", "by", "pid", "color"]:   # (bools like "on" survive JSON; MP-CORE: by, pid, color)
			if cmd.has(k) and typeof(cmd[k]) != TYPE_ARRAY:   # stage 5: squad_set "rally" value is an [x, y] array
				cmd[k] = int(cmd[k])
		_queue.append(cmd)
	difficulty = int(d.get("difficulty", Defs.Difficulty.CHILL))
	hero_gather = int(d.get("hero_gather", -1))
	hero_work = int(d.get("hero_work", 0))
	hero_dig = int(d.get("hero_dig", -1))
	world.diffs_from_array(d.get("diffs", []))
	_reset_survival()
	colony = Colony.new(world, rng)
	colony.difficulty = difficulty
	colony.events = events
	colony.event_to = event_to   # MP-CORE (colony.pid stays 0)
	colony.fx = fx
	colony.creatures = creatures
	colony.defences = defences   # army wave 1 (defences H9 restock jobs; runtime ref, not saved)
	colony.supply = army.supply if army != null else null   # wire-c H1b: supply H5 turret restock jobs (runtime ref, not saved here)
	if typeof(d.get("colony")) == TYPE_DICTIONARY:
		colony.from_dict(d["colony"])
	elif typeof(d.get("land_rules")) == TYPE_DICTIONARY:
		colony = null   # begun by new_world: player 0 has no colony here
		world.next_id = maxi(1, int(d.get("ids", 1)))   # (a colony of another player brings its own: from_dict)
	else:
		colony.land(hero_tile())   # v1 save (no colony yet): a fresh landing where the hero stood
	if typeof(d.get("land_rules")) == TYPE_DICTIONARY:
		var lr: Dictionary = d["land_rules"]
		land_rules = {"x": int(lr.get("x", 0)), "y": int(lr.get("y", 0)), "cit": bool(lr.get("cit", false)),
			"sandbox": bool(lr.get("sandbox", false)), "instant": bool(lr.get("instant", false))}
	var spot0 := _load_spot(d)
	world.gen.home_land = world.gen.land_label(spot0.x, spot0.y) if world.gen.gen_ver >= 2 else -1   # OCEANS: derived, not saved
	if colony != null:
		colony.ground.from_dict(d.get("ground", []))   # lane hauling: optional key
	orders = Orders.new()            # lane orders: optional key, older saves load with no orders
	orders.from_dict(d.get("orders", {}))
	if colony != null:
		colony.orders = orders

## Where this world was begun: the spot new_world was given, else colony 0's home.
func _load_spot(d: Dictionary) -> Vector2i:
	if typeof(d.get("land_rules")) == TYPE_DICTIONARY:
		return Vector2i(land_rules["x"], land_rules["y"])
	return colony.home if colony != null else hero_tile()

func _load_hero(d: Dictionary) -> void:
	# v3 (stage 1B). Older saves (migrated) lack these: morning, clear sky, full health.
	day_time = int(d.get("day_time", Defs.START_DAY_TIME))
	day = int(d.get("day", 1))
	var sn = d.get("sun")   # lane sun-l1 (optional: absent = the old shared clock, as every pre-sun save)
	if typeof(sn) == TYPE_ARRAY and sn.size() >= 3:
		sun_on = bool(sn[0]); sun_pending = bool(sn[1]); sun_since = int(sn[2])
	var w: Array = d.get("weather", [0, tick + Defs.STORM_FIRST])
	storm_t = int(w[0]); storm_next = int(w[1])
	var hh: Array = d.get("hero_health", [Defs.HERO_HP, 0, 0, 0, 0, 0])
	hero_hp = int(hh[0]); hero_down = int(hh[1]); hero_calm = int(hh[2])
	hero_cold = int(hh[3]); hero_cd = int(hh[4]); hero_swing = int(hh[5])
	hero_guard = _load_guard(hh, _old_guard(d))     # QA-1 fields (older v4 saves: 0)
	hero_stuck = int(hh[7]) if hh.size() > 7 else 0
	hero_air = int(hh[8]) if hh.size() > 8 else 0      # swimming breath (only saved while short of it)
	var at: Array = d.get("attack", [false, 0])
	attack_on = bool(at[0]); attack_id = int(at[1])
	game_over = bool(d.get("game_over", false))
	if typeof(d.get("creatures")) == TYPE_DICTIONARY:
		creatures.from_dict(d["creatures"])
	explore.load_dict(self, d)    # mapfog: exploration + waypoints; saves without them get the fallback reveal
	explore.sync_home(self, true)   # lane qol-wp: older saves get the Home waypoint (moves wait for step's check)
	# v4 (stage 2): the hero's pack. Older saves: empty.
	pack = {}
	var pk = d.get("pack", {})
	if typeof(pk) == TYPE_DICTIONARY:
		for k in pk:
			var r := Defs.res_index(k)
			if r >= 0 and int(pk[k]) > 0:
				pack[Defs.RES_IDS[r]] = int(pk[k])
	if typeof(d.get("army")) == TYPE_DICTIONARY:   # stage 5: optional (older saves have no army)
		army.from_dict(d["army"])
	if typeof(d.get("raids")) == TYPE_DICTIONARY:   # raids.gd H8 (optional: absent = fresh from _reset_survival)
		raids.from_dict(d["raids"])
	if typeof(d.get("defences")) == TYPE_DICTIONARY:   # defences.gd H11 (optional: absent = none placed)
		defences.load_dict(d["defences"])
	_supply_load(d.get("army_supply"))   # wire-c H7: after the army and defences rows it tracks
	joining = []
	if typeof(d.get("joining")) == TYPE_ARRAY:   # JOINSPREAD: friends on their way in, searches mid-way
		for e in d["joining"]:
			if typeof(e) == TYPE_DICTIONARY:
				joining.append({"pid": int(e.get("pid", 0)), "name": String(e.get("name", "")),
						"civ": String(e.get("civ", "")), "color": int(e.get("color", 0)),
						"ls": Player.spread_from_save(e.get("ls", {}))})
				if bool(e.get("off", false)):
					joining[-1]["off"] = true
				if bool(e.get("fail", false)):
					joining[-1]["fail"] = true
	if typeof(d.get("relations")) == TYPE_DICTIONARY:   # relations.gd H13 (ensure_colony waits for colony_founded, wire-b)
		relations.from_dict(d["relations"])
	creatures.refresh(self)   # QA-1: derived light cache (stalkers by a campfire after a load)

func _load_people(d: Dictionary) -> void:
	# lane civs: saved civs, or (older save) place them now, only in land the player has not explored.
	civs = Civs.new()
	if not civs.from_save(d.get("civs"), seed, world, self):
		var spot0 := _load_spot(d)
		civs.setup_old_save(seed, world, spot0, explored, [spot0, hero_tile()], self)   # SWITCH-OVER (lane mapfog): pass sim/explore.gd's explored set instead of `explored`
	civ_war.bind(civs, difficulty)   # war-l1
	town_fight.bind(civs)   # war-l4
	held_towns.bind(civs)   # war-l6
	if colony != null:
		colony.civs = civs
		colony.port_host = self   # v0.2.3 transport (API.md 2): port add/remove hooks; inert while transport is null
		families = Families.new().setup(self, d.get("families"))   # lane families: older saves = everyone an adult, spread ages
		trade = Trade.new().setup(self, d.get("trade"))   # lane trade: older saves = nobody met yet
		CitHost.on_load(self, d.get("citizens"))   # citizens: saved state, the off marker, or none = an old save adopted (lane cit-bal)
	else:
		families = null
		trade = null
	players[0].goals.load_save(d.get("goals"))   # lane goal-cards: no key = no goal
	if typeof(d.get("players")) != TYPE_ARRAY:   # SPACE (with "players", player 0's identity has them)
		players[0].founded = int(d.get("founded", -1))
		if bool(d.get("absent", false)):
			players[0].present = false
			players[0].explore.hero_on = false

## Every colony is in ("players", net/MP_CONTRACT.md 5: no key = one player).
func _load_end(d: Dictionary) -> void:
	for p in players:   # relations.gd H13: rebuild every unsaved colony slot (saved ones are kept)
		if p.colony != null:
			relations.ensure_colony(p.pid, _founded(p))
	if typeof(d.get("raids")) != TYPE_DICTIONARY:
		_raids_rebuild()   # Decision 1: dormant raids were not saved; rebuilt as a pure function of the save
	_walls_attach()   # army wave 1: every colony loaded; wall pieces back in world.blocked, the army's view
	if relations.active():
		_rel_sync()   # relations.gd H3 / walls H6: tables and shield masks right after load, before army.tick
	if typeof(d.get("letters")) == TYPE_DICTIONARY:   # lane letters: after every colony (couriers counted back in)
		letters = Letters.new()
		letters.from_dict(self, d["letters"])
	if typeof(d.get("deals")) == TYPE_DICTIONARY:   # civs-b1
		deals = Deals.new()
		deals.from_dict(d["deals"], self)
		deals.load_rest(self)
	relations.load_rest(tick)
	if typeof(d.get("held_towns")) == TYPE_DICTIONARY:   # war-l6 (after civs and players, before the wars and fights)
		held_towns.from_dict(self, d["held_towns"])
	if typeof(d.get("diplo")) == TYPE_DICTIONARY:   # civs-c1 (after players, civs and relations)
		diplo = Diplo.new()
		diplo.from_dict(self, d["diplo"])
	if relations != null and _dip_moved(): _rel_sync()   # wars with civs, and a rising (war-l6)
	if typeof(d.get("civ_war")) == TYPE_DICTIONARY:   # war-l1 (after civs)
		civ_war.from_dict(d["civ_war"])
	if typeof(d.get("town_fight")) == TYPE_DICTIONARY:   # war-l4 (after civs)
		town_fight.from_dict(d["town_fight"], self)
	if typeof(d.get("drops")) == TYPE_DICTIONARY:   # orbit-3
		drops.from_dict(d["drops"])
	if typeof(d.get("transport")) == TYPE_DICTIONARY:   # v0.2.3 transport (API.md 1): after every colony
		transport = Transport.new()
		transport.from_dict(self, d["transport"])
	_wx_load(d.get("wx"), d.get("colony_weather"))   # after every colony
	for p in players:
		if p.colony == null: continue   # SPACE: a player without a town here
		p.colony.refield_old()    # lane farm-levels: a save from before farms grew by level, once
		OldFirms.seat(p.colony)   # lane old-lvl: a save from before building levels, once (needs every lot and wall)
		p.colony.tick = maxi(0, tick - 1)   # lane first-turn: not saved; what a playing machine holds between two steps (orders of the first turn read it)

# --- Army wave 1: walls, raids, relations (sim/army/walls.gd, raids.gd, relations.gd hooks) ----------------------

## raids.gd H1, camp spawns: a passable GENERATED terrain tile (World.base_tile; diffs and buildings ignored), so a
## dormant world's camps are a pure function of the seed and the colonies' homes (Decision 1 rebuild).
static func _raid_site_ok(w) -> Callable:
	return func(tx: int, ty: int) -> bool:
		if ty < 0 or ty >= Defs.WORLD_H or not Defs.is_passable(w.base_tile(tx, ty)):
			return false
		var g = w.gen   # OCEANS (gen 2): camps only on the players' landmass (no boats before v0.2.1)
		return g.gen_ver < 2 or g.home_land < 0 or g.land_label(tx, ty) == g.home_land

## raids.gd H1, regrow of a fallen camp: a passable land tile with no building or wall (world.blocked) within
## REGROW_CLEAR_TILES. Static, so the lambda holds the World only (no Sim reference, no RefCounted cycle).
static func _raid_site_clear(w) -> Callable:
	return func(tx: int, ty: int) -> bool:
		if ty < 0 or ty >= Defs.WORLD_H or not Defs.is_passable(w.tile(tx, ty)):
			return false
		var r: int = Raids.REGROW_CLEAR_TILES
		var bl: Dictionary = w.blocked
		if bl.size() < (2 * r + 1) * (2 * r + 1):
			for k in bl:
				var kk := int(k)
				if absi(kk / Defs.WORLD_W - ty) <= r and absi(Defs.wrap_dx(kk % Defs.WORLD_W, tx)) <= r:
					return false
			return true
		for yy in range(maxi(0, ty - r), mini(Defs.WORLD_H, ty + r + 1)):
			for xx in range(tx - r, tx + r + 1):
				if bl.has(Defs.tkey(xx, yy)):
					return false
		return true

## raids.gd H2/H3 on a raid event tick (tick >= raids._next_event): every colony's inputs are pushed first, so a
## camp decides on this tick's colony state (a pure function of it; nothing stale survives a load), then the tick.
func _raids_event() -> void:
	for p in players:
		var c = p.colony
		if c != null:
			raids.set_colony(p.pid, c.home.x, c.home.y, _raid_wealth(c), CA.count_of(c) * Raids.UNIT_POWER,
				p.joined, c.walls != null and c.walls.n > 0)
	raids.tick(tick)
	if raids.arrived_count() > 0:
		_raids_arrive(raids.take_arrived())

## raids.gd H3 wealth: stock 100 % + buildings 50 % of their build cost (every resource unit counts 1); only on
## raid event ticks (a few a game day), never per tick.
static func _raid_wealth(c) -> int:
	var w := 0
	for b in c.buildings:
		for v in (Levels.cost_of(b) if b.has("lv") else Defs.bdef(b.kind).get("cost", [])):   # level-nums: its own level's
			w += int(v)
	return c.stock_total() + w / 2

## raids.gd H2: an arrived party becomes BANDIT squads at its approach edge (kinds in a fixed order, at most
## AD.SQUAD_MAX a squad, rows registered in raids.parties); a target that is gone sends it home at once. Hard
## parties are killers (aggressive, and army.gd finishes the downed); the others walk in and fight back.
const _V021_VERB := {"arms_order": "change the arms orders", "arms_offer": "answer that offer",
	"arms_request": "change that request", "arms_deal": "cancel that deal", "wall_upgrade": "upgrade that",
	"wall_upgrade_cancel": "cancel that upgrade", "mine": "lay a mine"}
const RAID_KINDS := Raids.KINDS_ALL   # v0.2.1 L11 (L9 item 2): era kinds sit next to the slot they replace; era-0 order unchanged
const RAID_KINDS_V020 := ["bandit_thug", "bandit_archer", "bandit_sapper", "bandit_boss"]   # era-0 kinds keep v0.2.0 ammo (fixtures)

func _raids_arrive(rids: PackedInt32Array) -> void:
	for rid in rids:
		var info: Dictionary = raids.raid_info(rid)
		if info.is_empty():
			continue
		var pid: int = info.pid
		var pl = player(pid)
		if pl == null or pl.colony == null:
			raids.resolve_raid(rid, int(info.units), 0, tick)
			continue
		var e: Array = info.edge
		var at := _raid_spawn_tile(int(e[0]), int(e[1]))
		var hx: int = int(info.target[0])
		var hy: int = int(info.target[1])
		var kinds: Dictionary = info.kinds
		var sq := -1
		var k := 0
		for kind in RAID_KINDS:
			for i in int(kinds.get(kind, 0)):
				if sq < 0 or army.squads.size(sq) >= AD.SQUAD_MAX:
					sq = army.squads.create(AD.Faction.BANDIT)
					if bool(info.killers):
						army.squads.stance[sq] = AD.Stance.AGGRESSIVE
					raids.party_add(rid, sq)
				var tx := posmod(at.x + k % 4, Defs.WORLD_W)
				var ty := at.y + (k / 4) % 4
				if ty < 0 or ty >= Defs.WORLD_H or not world.passable(tx, ty):
					tx = at.x
					ty = at.y
				var ru: int = army.spawn(kind, AD.Faction.BANDIT, tx * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2, sq)
				if ru >= 0 and not (kind in RAID_KINDS_V020):   # L11-fix: a v0.2.0 bandit_archer keeps its 30 arrows (fixtures)
					army.ammomax[ru] = 0   # v0.2.1 L11 (L8 item 3 / L9 item 4): era raiders are unsupplied and never burn ammo
				k += 1
		var sqs: PackedInt32Array = raids.party_squads(rid)
		if sqs.is_empty():
			raids.resolve_raid(rid, 0, 0, tick)
			continue
		for s in sqs:
			army.set_order(s, AD.Op.MOVE, hx, hy)
		raids.set_raid_state(rid, Raids.RS_ASSAULT)
		if pl.families != null:
			pl.families.note_raid(tick)
		event("Bandits are raiding your colony (%d of them)." % int(info.units), pid)

## Nearest passable tile to the approach edge (rings out to 6 tiles; terrain and walls, the same answer on every peer).
func _raid_spawn_tile(x: int, y: int) -> Vector2i:
	for r in 7:
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var tx := posmod(x + dx, Defs.WORLD_W)
				var ty := y + dy
				if ty >= 0 and ty < Defs.WORLD_H and world.passable(tx, ty):
					return Vector2i(tx, ty)
	return Vector2i(posmod(x, Defs.WORLD_W), clampi(y, 0, Defs.WORLD_H - 1))

## away-fix 9: bandits and a civ's soldiers who came for a player whose shield is up by now do him no harm any more, from
## this very tick until they are off the map. Only them and only him: the men of a camp or a town he attacks fight as ever.
func _calm_sync() -> void:
	if not army.calm.is_empty():
		army.calm.clear()
		army.calm_shell.clear()
	if not raids.parties.is_empty():
		for rid in raids.party_raids():
			var pid: int = raids.raid_info(rid).get("pid", -1)
			if pid >= 0 and raids.colony_shielded(pid, tick):
				for sq in raids.party_squads(rid):
					_calm_add(sq, AD.Faction.BANDIT, pid)
	if not civ_war.rows.is_empty():
		civ_war.calm(self)

func _calm_add(sq: int, fac: int, pid: int) -> void:
	army.calm[sq] = AD.player_faction(pid)
	army.calm_shell[fac * AD.FACTION_MAX + AD.player_faction(pid)] = true

## raids.gd H6: raiders on the map (every PARTY_CHECK_TICKS, only while a party exists). At the target's home (or out
## of rations) the party robs and turns back; at its edge (or out of time) it leaves the map: survivors and loot go
## home to the camp (resolve_raid). A party wiped out is resolved by _on_army_dead.
func _raids_parties() -> void:
	for rid in raids.party_raids():
		var info: Dictionary = raids.raid_info(rid)
		var sqs: PackedInt32Array = raids.party_squads(rid)
		var lead := -1
		var alive := 0
		for sq in sqs:
			if not army.squads.is_live(sq):
				continue
			for u in army.squads.members[sq]:
				if army.state[u] != AD.St.DOWNED:
					alive += 1
			if lead < 0 and army.squads.size(sq) > 0:
				lead = army.squads.leader[sq] if army.squads.leader[sq] >= 0 else army.squads.members[sq][0]
		if info.is_empty() or lead < 0:   # (no man left on the map: _on_army_dead normally resolved it already)
			raids.party_drop(rid)
			raids.resolve_raid(rid, 0, 0, tick)
			continue
		var lx: int = army.x[lead] / AD.SUB
		var ly: int = army.y[lead] / AD.SUB
		var arrive: int = info.arrive
		var pid: int = info.pid
		var st: int = raids.raid_state(rid)
		if st == Raids.RS_ASSAULT:
			var pl = player(pid)
			var home: Array = info.target
			var near := maxi(absi(Defs.wrap_dx(lx, int(home[0]))), absi(ly - int(home[1]))) <= Raids.LOOT_REACH_TILES
			# (away-fix 2: the shield went up, or the player landed again, after they came: they turn round wherever they are)
			var safe: bool = raids.colony_shielded(pid, tick)
			if pl == null or pl.colony == null or near or safe or tick >= arrive + Raids.STAY_TICKS:
				var got := 0
				if near and not safe and pl != null and pl.colony != null:
					got = _raid_rob(pl.colony, int(info.loot_cap_pct), alive * Raids.CARRY_PER_UNIT)
				var got_arms := 0
				if near and not safe and pl != null and pl.colony != null:   # v0.2.1 L11 (L9 item 3): arms stock and private shops
					got_arms = Raids.loot_arms(pl.colony.get("arms"), pl.colony.get("arms_market"), int(info.loot_cap_pct),
						alive * Raids.CARRY_PER_UNIT - got)
					got += got_arms
				raids.add_loot(rid, got)
				note_away(pid, "goods", got, "")
				raids.set_raid_state(rid, Raids.RS_LEAVING)
				var edge: Array = info.edge
				for sq in sqs:
					if army.squads.is_live(sq):
						army.set_order(sq, AD.Op.RETREAT, int(edge[0]), int(edge[1]))
				if safe:
					event(RaidWords.turned_back(info), pid)
				if got - got_arms > 0:
					event(RaidWords.carried(info, got - got_arms, "goods"), pid)
				if got_arms > 0:
					event(RaidWords.carried(info, got_arms, "arms"), pid)
		elif st == Raids.RS_LEAVING:
			var edge: Array = info.edge
			var out := maxi(absi(Defs.wrap_dx(lx, int(edge[0]))), absi(ly - int(edge[1]))) <= 2
			if out or tick >= arrive + Raids.STAY_TICKS + Raids.LEAVE_TICKS:
				var loot: int = raids.raid_loot(rid)
				raids.party_drop(rid)   # first: these removals are not a wipe (_on_army_dead)
				for sq in sqs:
					if army.squads.is_live(sq):
						for u in army.squads.members[sq].duplicate():
							army.kill(u)
				raids.resolve_raid(rid, alive, loot, tick)

## raids.gd H6 loot: up to loot_cap_pct of the target's stock and what the party can carry, taken from every resource
## in proportion (Defs.Res order), then any rounding remainder from the lowest resource up (Colony.stock_take).
static func _raid_rob(c, cap_pct: int, carry: int) -> int:
	var total: int = c.stock_total()
	return _take_split(c, mini(total * cap_pct / 100, carry), total, null)

## The raiders' split, for an exact amount (relations.gd H7 theft reuses it): `want` (<= total = c.stock_total()) goods
## out of c, every resource in proportion (Defs.Res order), then the rounding remainder from the lowest resource up
## (Colony.stock_take). With `dst`, each resource taken goes into dst's storage (deposit_goods: what does not fit is
## lost). Returns what left c.
static func _take_split(c, want: int, total: int, dst) -> int:
	if want <= 0 or total <= 0:
		return 0
	var got := 0
	var n: int = c.stock.size()
	for r in n:
		var s := int(c.stock[r])
		if s > 0:
			var k: int = c.stock_take(r, s * want / total)
			got += k
			if dst != null and k > 0:
				dst.deposit_goods(r, k)
	for r in n:
		if got >= want:
			break
		var k: int = c.stock_take(r, want - got)
		got += k
		if dst != null and k > 0:
			dst.deposit_goods(r, k)
	return got

## Decision 1 load: the dormant camps at the last processed tick, from the players' homes and joined ticks, then the
## presence relations kept (offline / return window; relations saves those slots).
func _raids_rebuild() -> void:
	var regs: Array = []
	for p in players:
		if p.colony != null:
			regs.append([p.pid, p.colony.home.x, p.colony.home.y, _founded(p)])
	regs.sort_custom(func(a, b): return a[3] < b[3] or (a[3] == b[3] and a[0] < b[0]))
	raids.difficulty = difficulty
	raids.rebuild(regs, tick - 1)
	for p in players:
		var o: int = p.pid * Relations.K_N
		if p.colony != null and o + Relations.K_N <= relations.cols.size():
			raids.restore_presence(p.pid, relations.cols[o + Relations.K_ONLINE] == 1,
				relations.cols[o + Relations.K_OFF_SINCE], relations.cols[o + Relations.K_BACK_UNTIL], tick - 1)

## A walls layer that ever held a piece: saved (Colony.to_dict) and hashed from then on; a never-used one is neither.
static func _walls_used(w) -> bool:
	return w != null and (w.n > 0 or w.nav_version != 0 or w.broken != 0)

## relations.gd H3 + H6 walls (wire-b): when relations.matrix_key(tick) changes, rebuild the army's hostility tables
## (HOS = relations.hostile, HOSM = relations.may_target), hand them to the turrets and set every colony's
## walls.shield_mask. Called before army.tick and after a load, only while relations.active() (2+ colonies) or
## war tables are still up. The tables are a pure function of the key, so a loaded world (key -1, default
## tables) rebuilds the same ones on its first sync.
func _rel_sync() -> void:
	var k: int = relations.matrix_key(tick)
	var dk: int = _wars_on()   # civs-c1: wars with civs lie over the same tables
	var ck: int = relations.came_key(tick)   # orbit-3: soldiers from orbit, whose player may have no town here
	if k == _rel_key and dk == _dip_key and ck == _rel_came:
		return
	_rel_came = ck
	_rel_key = k
	_dip_key = dk
	if k == 0 and dk == 0:
		army.set_hostility(PackedByteArray(), PackedInt32Array())
		defences.set_hostility(PackedByteArray())   # defences.gd H2: back to HOS0 (no PvP fire)
	else:
		var n := AD.FACTION_MAX
		var hos := PackedByteArray()
		hos.resize(n * n)
		var hosm := PackedInt32Array()
		hosm.resize(n)
		for a in n:
			for b in n:
				var dw: bool = dk != 0 and Diplo.at_war(dk, a, b)
				if dw or relations.hostile(a, b, tick):
					hos[a * n + b] = 1
				if dw or (b != a and relations.may_target(a, b, tick)):
					hosm[a] |= 1 << b
		army.set_hostility(hos, hosm)
		defences.set_hostility(hos)   # defences.gd H2: the turrets read the army's table (re-injected every rebuild)
	var allies := PackedInt32Array()   # pacts-2: vehicle paths know whose gates they may cross
	for p in players:
		var am: int = relations.pact_mask(p.pid, 2)
		if am != 0:
			if allies.is_empty():
				allies.resize(AD.FACTION_MAX)
			allies[AD.player_faction(p.pid)] = am
	army.ally_mask = allies
	var m: int = relations.shield_mask(tick)
	for p in players:
		if p.colony != null and p.colony.walls != null:
			p.colony.walls.shield_mask = m
			p.colony.walls.friend_mask = relations.pact_mask(p.pid, 2)   # pacts-a1: open gates let allies through
			p.colony.walls.shut_mask = relations.pact_mask(p.pid, 1)     # and stay shut to a peace partner

## Wars with civs and risings in towns a player keeps, as diplo.gd `wars`.
func _dip_wars() -> int:
	return (diplo.wars if diplo != null else 0) | (held_towns.wars if held_towns != null else 0)

## Those that are fought now: without those of a player who is away or shielded. Nobody harms his people then and they
## harm nobody, on open ground as in a town (town_fight.gd). A pure function of the save.
func _wars_on() -> int:
	var out := _dip_wars()
	if out == 0:
		return 0
	for p in players:
		var his: int = Diplo.wars_of(out, p.pid)
		if his != 0 and not CivWar._open(self, p.pid):
			out &= ~his
	return out

func _dip_moved() -> bool:
	return (_dip_key != 0 or _dip_wars() != 0) and _wars_on() != _dip_key

## Hash words of raids, relations and every used walls layer, each only when it has state (peace hashes unchanged).
func _war_state() -> Array:
	var a: Array = []
	if raids != null:
		var rc = raids.canonical()
		if rc.size() > 0:
			a.append(rc)
	if relations != null:
		var lc = relations.canonical()
		if lc.size() > 0:
			a.append(lc)
	for p in players:
		if p.colony != null and _walls_used(p.colony.walls):
			a.append([p.pid, p.colony.walls.canonical()])
	if defences != null and not defences.is_empty():
		a.append(defences.canonical())   # defences.gd H12 (only with a turret, trap or garrison)
	# wire-c H7: with no army entry (only defences turrets tracked) the supply words follow the defences entry, folded
	# into it so the entry count stays as before
	if army != null and army.live == 0 and army.squads.n == 0:
		var sp = army.get("supply")
		if sp != null and not sp.is_empty():
			var sc: PackedInt32Array = sp.canonical()
			if a.size() > 0 and defences != null and not defences.is_empty():
				var last: PackedInt32Array = a[a.size() - 1]
				a[a.size() - 1] = last + sc
			else:
				a.append(sc)
	return a

## wire-c H7: the army's Supply from a save (key "army_supply"), or an older save migrated: each turret (a defences
## gun turret, an army F_FIXED row) gets its saved own-mode rounds (supply then owns them: defences H8, combat H4), each
## live player squad its full rations (at home; army.gd's once-a-second pass marks it away). Then garrisoned rows
## saved outside St.GARRISON (the old per-tick pin reset them) are put back in it, and army.gd's turret-row flag is
## rebuilt. Runs after army.from_dict and defences.load_dict.
const _SUP_ROW := 1 << 30   # = combat.gd SUP_ROW: an army row u's supply turret key is _SUP_ROW + u

func _supply_load(sd) -> void:
	var sp = army.supply
	if typeof(sd) == TYPE_DICTIONARY:
		sp.load_dict(sd)
	else:
		var tk: PackedInt32Array = defences.t_key
		var ta: PackedInt32Array = defences.t_ammo
		for i in tk.size():
			_supply_turret(sp, tk[i], Defences.T_CAP, ta[i])
		var an: int = army.n
		for u in an:
			if army.is_live(u) and (int(army.flags[u]) & AD.F_FIXED) != 0 and int(army.ammomax[u]) > 0:
				_supply_turret(sp, _SUP_ROW + u, int(army.ammomax[u]), int(army.ammo[u]))
		var sq_n: int = army.squads.n
		for sq in sq_n:
			if army.squads.is_live(sq) and AD.is_player(int(army.squads.faction[sq])):
				sp.add_squad(sq, tick)
	var gu: PackedInt32Array = defences.g_u
	for i in gu.size():
		var u: int = gu[i]
		if not army.is_live(u):
			continue
		var st: int = army.state[u]
		if st != AD.St.GARRISON and st != AD.St.DOWNED and st != AD.St.ROUT:
			army.release_target(u)
			army.stand[u] = 0
			army.state[u] = AD.St.GARRISON
	army.sup_sync()

## Old-save migration: turret key k tracked by sp with cap rounds, holding `rounds` (its request opened if low).
func _supply_turret(sp, k: int, cap: int, rounds: int) -> void:
	sp.add_turret(k, tick, {"ammo": cap}, true)
	var h: int = sp._tu.get(k, -1)
	var ar: int = sp.res_index("ammo")
	if h < 0 or ar < 0:
		return
	var j: int = h * int(sp.R) + ar
	var am: PackedInt32Array = sp.amt
	am[j] = clampi(rounds, 0, cap)
	sp.amt = am
	var rq: PackedInt32Array = sp.req
	rq[j] = 0
	sp.req = rq
	sp._check_req(h, ar, tick)

## defences.gd H3: after army.tick (army.sim still bound, so a turret kill takes the army's normal death path), only
## while a turret, trap or garrison exists. Garrisons have no command yet, so `evicted` is only cleared here.
## barracks.gd B3: each colony with soldiers ticks its graduations (ColonyArmy returns at once until the next one).
func _mil_tick() -> void:
	for p in players:
		if p.colony != null and p.colony.mil != null:
			CA.tick(p.colony, army, tick)

## v0.2.1 L5: every colony's arms market slow tick (ArmsMarket works on t % 30 == 15 only) and, when a crewed vehicle of
## a player died, its crew's bail-out (the army's records are taken only then, so they stay as before otherwise).
func _arms_tick() -> void:
	var recs := PackedInt32Array()
	if _bail_wait:
		_bail_wait = false
		if army != null and army.veh != null:
			recs = army.veh.take_bailouts()
	for p in players:
		var c = p.colony
		if c == null:
			continue
		if c.mil != null and not c.mil.bail_wait.is_empty():
			CA.bail_out(c, army, recs, p.pid, tick)
		if tick % ArmsMarket.SLOW_TICKS == ArmsMarket.SLOW_PHASE:
			CA.arms_tick(c, tick, army)

## barracks.gd B4: an army row died; a soldier's colonist leaves its colony (pop, household, family counts).
## raids.gd H6 wipe: the last man of a raid's last squad fell = the party is resolved (no survivors; its loot is lost).
func _on_army_dead(u: int, fac: int, cause: String) -> void:
	if not defences.g_u.is_empty():
		defences.garrison_remove(u)   # wire-b8 (H3): at once, before the row frees, so a reused id is never garrisoned
	if town_fight != null and not town_fight.bags.is_empty():
		town_fight.on_dead(u)   # war-l4: the same for who carries loot
	if drops != null and not drops.is_empty() and drops.on_dead(u):   # orbit-3: his player may have no town here
		drops.tidy(self)
	if fac == AD.Faction.BANDIT:
		var sq: int = army.squad[u]
		if not raids.garr.is_empty() and sq >= 0:
			_garr_dead(sq, cause)   # raids.gd H7: a camp's man fell
		if not raids.parties.is_empty():
			if sq >= 0 and not army.squads.is_live(sq):
				var rid: int = raids.party_drop_sq(sq)
				if rid >= 0 and raids.party_squads(rid).is_empty():
					raids.resolve_raid(rid, 0, 0, tick)
		return
	var pl = player(AD.faction_pid(fac))
	if pl != null and pl.colony != null and pl.colony.mil != null:
		CA.on_unit_dead(pl.colony, u, cause)
		if pl.colony.mil != null and not pl.colony.mil.bail_wait.is_empty():
			_bail_wait = true   # v0.2.1 L5: a crewed vehicle died; _arms_tick lets its crew out this tick

## raids.gd H7: player squads at bandit camps (every 30 ticks, only while unit rows and camps exist). A live camp with
## a live player squad within CAMP_TOUCH_TILES (leader tile, Chebyshev; the nearest, lowest squad id on a tie) gets
## its men at home (camp_garrison) as BANDIT squads holding the camp: boss first from Raids.BOSS_TIER, every 5th an
## archer, the rest thugs, AD.SQUAD_MAX a squad, rows [camp, squad, toucher pid] in raids.garr (materializing wakes
## the raids). No player squad near: the rows go FIRST, then the men go home unharmed (army.kill = "removed": the
## camp's strength only drops on kills, in _garr_dead).
const CAMP_TOUCH_TILES := 40

func _camps_pass() -> void:
	var near := PackedInt32Array()   # [pid, leader tile x, y] of every live player squad, squad id order
	for sq in army.squads.n:
		if not army.squads.is_live(sq) or army.squads.size(sq) == 0:
			continue
		var f: int = army.squads.faction[sq]
		if not AD.is_player(f):
			continue
		var ld: int = army.squads.leader[sq]
		if ld < 0:
			ld = army.squads.members[sq][0]
		var lx: int = army.x[ld] / AD.SUB
		var ly: int = army.y[ld] / AD.SUB
		near.append(AD.faction_pid(f))
		near.append(lx)
		near.append(ly)
	if near.is_empty() and raids.garr.is_empty():
		return
	for c in raids.camp_count():
		if not raids.camp_alive(c):
			continue   # (a fallen camp's rows went with its last man: _garr_dead)
		var at: Vector2i = raids.camp_xy(c)
		var pid := -1
		var best := CAMP_TOUCH_TILES + 1
		for i in range(0, near.size(), 3):
			var d := maxi(absi(Defs.wrap_dx(near[i + 1], at.x)), absi(near[i + 2] - at.y))
			if d < best:
				best = d
				pid = near[i]
		var has: bool = raids.garr_has(c)
		if pid < 0:
			if has:
				var sqs: PackedInt32Array = raids.garr_squads(c)
				raids.garr_drop(c)   # first: these removals are not kills (_on_army_dead)
				for s in sqs:
					if army.squads.is_live(s):
						for v in army.squads.members[s].duplicate():
							army.kill(v)
			continue
		if has:
			continue
		var n: int = raids.camp_garrison(c)
		if n <= 0:
			continue
		var tier: int = raids.camp_field(c, Raids.C_TIER)
		var sp := _raid_spawn_tile(at.x, at.y)
		var sq := -1
		for i in n:
			var kind := "bandit_thug"
			if i == 0 and tier >= Raids.BOSS_TIER:
				kind = "bandit_boss"
			elif i % 5 == 4:
				kind = "bandit_archer"
			if sq < 0 or army.squads.size(sq) >= AD.SQUAD_MAX:
				sq = army.squads.create(AD.Faction.BANDIT)
				raids.garr_add(c, sq, pid)
			var tx := posmod(sp.x + i % 4, Defs.WORLD_W)
			var ty := sp.y + (i / 4) % 4
			if ty < 0 or ty >= Defs.WORLD_H or not world.passable(tx, ty):
				tx = sp.x
				ty = sp.y
			army.spawn(kind, AD.Faction.BANDIT, tx * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2, sq)
		for s in raids.garr_squads(c):
			army.set_order(s, AD.Op.HOLD, at.x, at.y)
		event("Your soldiers came upon a bandit camp: %d bandits hold it." % n, pid)

## raids.gd H7: a garrison man of a camp died. A kill (not a removal) costs the camp one man (damage_camp, a grudge on
## the attacker); the attacker is the killer row's player when known, else the squad that touched the camp. The last
## man = the camp falls: its loot goes to that player's colony as food (what does not fit is lost), the rows go, and
## any man left (the camp shrank meanwhile) goes home. A garrison squad that died out leaves raids.garr.
func _garr_dead(sq: int, cause: String) -> void:
	var c: int = raids.garr_cid(sq)
	if c < 0:
		return
	if cause != "removed":
		var pid: int = raids.garr_pid(sq)
		var by: int = army.dead_by
		if by >= 0 and army.is_live(by):
			var bf: int = army.faction[by]
			if AD.is_player(bf):
				pid = AD.faction_pid(bf)
		var loot: int = raids.damage_camp(c, 1, pid, tick)
		if loot > 0:
			var sqs: PackedInt32Array = raids.garr_squads(c)
			raids.garr_drop(c)   # first: the rest go as removals
			var got := 0
			var pl = player(pid)
			if pl != null and pl.colony != null:
				got = pl.colony.deposit_goods(Defs.Res.FOOD, loot)
			event("Your soldiers took a bandit camp and carried home %d food." % got, pid)
			for s in sqs:
				if army.squads.is_live(s):
					for v in army.squads.members[s].duplicate():
						army.kill(v)
			return
	if not army.squads.is_live(sq):
		raids.garr_drop_sq(sq)

## raids.gd H11 (relations.gd H6 contract): after `relations.building_lost(att, vic, ...)` returned true, on Chill the
## victim was defeated: the raids give it the same fresh protection window (raids.reprotect) and both hear of it. On
## Hard a true building_lost is an elimination (the restart, H11, credits the killer in this same pass): both hear of
## it. Called by _rel_siege_fall (wire-d5, relations.gd H6b) right after a true building_lost.
func _rel_defeated(att: int, vic: int) -> void:
	if difficulty != Defs.Difficulty.CHILL:
		if relations.eliminated(vic):
			event("Your colony was eliminated.", vic)
			if att >= 0 and att != vic:
				event("You eliminated a rival colony.", att)
		return
	raids.reprotect(vic, tick)
	event("Your colony was defeated: raiders leave it alone for %d days." % Raids.PROTECTION_DAYS, vic)
	if att >= 0 and att != vic:
		event("You defeated a rival colony.", att)

## Relations hooks that run every 30 ticks while relations.active() (two or more colonies; never in single player),
## in both step paths after the army's passes: H7 theft, H6b siege, H12 elimination.
func _rel_pass() -> void:
	if army.live != 0 and relations.war(tick):
		_rel_rob()
		_rel_siege()
	if difficulty == Defs.Difficulty.HARD and relations.pvp_on():
		_rel_elim()
	if relations.restart_count() > 0:
		_rel_restarts()   # H11: whatever the setting is now, a queued restart is always served

## relations.gd H12 (Hard, PvP on, two or more colonies): a colony whose last building is gone by any path but a PvP
## hit (fire: hazards.gd _remove_building on Hard; demolish) is eliminated, killer -1 (check_eliminated flips the
## hash gate and queues the restart, H11). No HQ concept yet: hq_left is false. Checked every 30 ticks, pid order.
func _rel_elim() -> void:
	for p in players:
		if p.colony != null and p.colony.buildings.is_empty():
			if relations.check_eliminated(p.pid, false, 0, -1, tick):
				event("Your colony was eliminated.", p.pid)

## relations.gd H11 restarts (wire-b6; the plan of wire-b2): every pid relations.take_restarts() returns, in that
## order, gets a fresh starter colony. The old one is cleaned first: its soldiers and squads leave the army, its wall
## pieces leave world.blocked, its turrets, traps and garrisons leave the defences (its ground piles go with the old
## colony object). The killer (relations.killer, when >= 0) is credited Relations.elim_loot(old stock) once, taken
## out of the old stock by the raiders' split and deposited into its storage (deposit_goods: what does not fit is
## lost). Then the colony is founded at Player.pick_landing (name, civ, colour and joined kept; a fresh hero, orders,
## explore map, families and trade), relations.colony_founded gives the fresh 2-day protection and the raids slot is
## founded again (remove_colony + set_colony: protection from now, as a join; a dormant raids state pins).
## Only reached with a queued restart: no cost otherwise.
func _rel_restarts() -> void:
	var was := _acting
	for pid in relations.take_restarts():
		var p = player(pid)
		if p != null:
			_rel_restart(p)
	_walls_view()
	_rel_key = -1   # the new colony's walls layer gets its shield_mask at the next sync (wire-b2)
	_enter_player(players[was])

func _rel_restart(p, loot := true) -> void:
	var pid: int = p.pid
	var old = p.colony
	if _act == p:   # _found_colony must enter p afresh (its new hero, orders and colony)
		if players.size() > 1:
			_enter_player(players[1 if pid == 0 else 0])
		else:            # nobody else to act meanwhile (a hosted world with one colony): nobody does
			_act = null
			_ah = null
	_rel_clear_army(pid, old)
	held_towns.on_restart(self, pid)   # war-l6: his towns go home
	if diplo != null: diplo.on_restart(self, pid)   # civs-c1: its agreements end
	civ_war.on_restart(self, pid)   # war-l1: a host on its way goes home
	if deals != null: deals.on_restart(self, pid)   # civs-b1: its open offers end (before its couriers are lost)
	if letters != null: letters.on_restart(self, pid)   # lane letters: the old colony's couriers go with it
	var home := Vector2i(-1, -1)
	var got := 0
	var by: int = relations.killer(pid) if loot else -1
	var kp = player(by) if by != pid else null
	if old != null:
		home = old.home
		if not old.walls.is_empty():
			for kk in old.walls.sorted_keys():
				var tx: int = kk % Defs.WORLD_W
				var ty: int = kk / Defs.WORLD_W
				if Walls.is_gun(old.walls.kind_at(tx, ty)):
					defences.remove_turret(tx, ty)
				old.wall_block(tx, ty, false)   # (a no-op unless the tile is blocked: unlocked gates are not)
		if kp != null:
			var total: int = old.stock_total()
			var want: int = Relations.elim_loot(total)
			var bag = null
			if kp.colony == null and drops != null:   # as in _rel_rob: soldiers from orbit carry it to the ship
				bag = drops.bag_against(by, pid)
				want = mini(want, bag.room()) if bag != null else 0
			if kp.colony != null or bag != null:
				got = _take_split(old, want, total, bag if bag != null else kp.colony)
			if got > 0 and bag != null:
				Drops.eat(self, bag.r)
		old.others = []   # (break the old colony's `others` cycle, as _reset_players)
	if not world.is_home():
		_town_gone(p, old)
		if got > 0:
			event("You took %d goods from the fallen colony of %s." % [got, p.name], by)
		return
	var spot: Vector2i = Player.pick_landing(self, pid)
	if spot.x < 0 and home.x >= 0:
		spot = find_landing(home.x, home.y)
	if spot.x < 0:
		spot = home
	p.hero = Hero.new()
	p.orders = Orders.new()
	p.defeated = false
	p.lost_at = 0
	_found_colony(p, spot)   # (replaces colony, explore, families and trade; the old colony still gives pid 0's rules)
	relations.colony_founded(pid, tick)   # relations.gd H2: fresh 2-day protection
	if raids != null and p.colony != null:
		raids.remove_colony(pid)
		raids.set_colony(pid, p.colony.home.x, p.colony.home.y, 0, 0, tick, false)   # raids.gd H3 founding
	event("Your people make a fresh start at a new landing.", pid)
	if got > 0:
		event("You took %d goods from the fallen colony of %s." % [got, p.name], by)

## SPACE: people land by themselves at home only. A town destroyed on another planet is gone with everything in it; its
## player is a visitor there again (what he has seen and his hero stay) and founds the next one from a ship.
func _town_gone(p, old) -> void:
	_enter_player(p)
	if old != null:
		for b in old.buildings.duplicate():
			old._remove_building(b)
	if transport != null:   # who was on the way to it does not turn up in the next one
		var others := func(e: Dictionary) -> bool: return int(e.get("pid", -1)) != p.pid
		transport.arrivals = transport.arrivals.filter(others)
		transport._sim_ev = transport._sim_ev.filter(others)
		transport.version += 1
	if p.explore != null:
		p.explore.waypoints = p.explore.waypoints.filter(func(w): return w.auto != "home")
		p.explore.version += 1
	_enter_player(players[1 if p.pid == 0 else 0])   # (whoever acts holds his own colony, orders and families)
	p.orders = Orders.new()
	p.defeated = false
	p.lost_at = 0
	p.founded = -1
	p.colony = null
	p.families = null
	p.trade = null
	relations.remove_colony(p.pid)
	if raids != null:
		raids.remove_colony(p.pid)
	_wire_others()
	event("Your town here is gone. People from a ship can found a new one.", p.pid)

## H11 cleanup: pid's army rows (garrisons first, then the rows, "removed": no casualty effects), every squad left of
## its faction, and its turrets and traps. The old colony's `mil` goes first so the death hook finds no record.
func _rel_clear_army(pid: int, old) -> void:
	var fac: int = Player.faction_of(pid)
	if old != null:
		old.mil = null
	if army != null and army.live != 0:
		var n: int = army.n
		for u in n:
			if army.is_live(u) and int(army.faction[u]) == fac:
				if defences != null:
					defences.garrison_remove(u)
				army.kill(u)
		for sq in army.squads.n:
			if army.squads.is_live(sq) and int(army.squads.faction[sq]) == fac:
				army.supply.remove_squad(sq)   # wire-c H2 (an empty squad's ids are reused)
				army.squads.destroy(sq)
				if army.orders != null:
					army.orders.clear(sq)
	if defences != null and not defences.is_empty():
		var keys := PackedInt32Array()
		for i in defences.t_key.size():
			if int(defences.t_pid[i]) == pid:
				keys.append(int(defences.t_key[i]))
		for k in keys:
			var t: Vector2i = Defences.key_tile(k)
			defences.remove_turret(t.x, t.y)
		keys.clear()
		for i in defences.r_key.size():
			if int(defences.r_pid[i]) == pid:
				keys.append(int(defences.r_key[i]))
		for k in keys:
			var t: Vector2i = Defences.key_tile(k)
			defences.remove_trap(t.x, t.y)

## relations.gd H7 theft (wire-b5, the wire-b3 design; Owen 2026-12-10: "a successful assault on a storage or depot
## lets the attacker carry off up to 10% of stored goods per assault, capped, never more"). A live player squad set
## on fighting (no orders module, or orders pvp_intent: ATTACK / ENGAGE / GUARD) whose leader stands within
## Raids.LOOT_REACH_TILES of another player's finished store building (crate / storage / warehouse), with no standing
## (non-downed) unit of that player within the same reach of the leader, has won the assault: it carries off up to
## (standing men) * Raids.CARRY_PER_UNIT goods. relations.rob caps that at 10 % of the victim's stock per assault (a
## new assault only after ASSAULT_GAP_TICKS without theft), refuses a protected or offline-shielded victim (can_rob)
## and records the PvP event. The goods leave by the raiders' split and go into the attacker's storage. No command.
func _rel_rob() -> void:
	# v0.2.3 outposts: home-only on purpose (design rule 10: raids and sieges ignore outposts; claims hold no stock).
	var reach := Raids.LOOT_REACH_TILES
	var rad := Defs.COLONY_RADIUS + reach
	for sq in army.squads.n:
		if not army.squads.is_live(sq) or army.squads.size(sq) == 0:
			continue
		var f: int = army.squads.faction[sq]
		if not AD.is_player(f) or (army.orders != null and not army.orders.pvp_intent(sq)):
			continue
		var att: int = AD.faction_pid(f)
		var pa = player(att)
		if pa == null or (pa.colony == null and not relations.came_any(att)):   # orbit-3: or soldiers from orbit
			continue
		var alive := 0
		for u in army.squads.members[sq]:
			if int(army.state[u]) != AD.St.DOWNED:
				alive += 1
		if alive == 0:
			continue
		var ld: int = army.squads.leader[sq]
		if ld < 0:
			ld = army.squads.members[sq][0]
		var at := Vector2i(int(army.x[ld]) / AD.SUB, int(army.y[ld]) / AD.SUB)
		for pv in players:
			var c = pv.colony
			if pv.pid == att or c == null or not relations.can_rob(att, pv.pid, tick):
				continue   # (a protected or shielded victim: nothing, and no PvP event)
			if maxi(absi(Defs.wrap_dx(at.x, c.home.x)), absi(at.y - c.home.y)) > rad:
				continue
			if not _rel_at_store(c, at, reach) or _rel_guarded(AD.player_faction(pv.pid), at, reach):
				continue
			var total: int = c.stock_total()
			var bag = pa.colony if pa.colony != null else drops.bag(army.squads.members[sq])   # orbit-3: he carries it to the ship
			if bag == null:
				continue
			var want: int = alive * Raids.CARRY_PER_UNIT
			if pa.colony == null:
				want = mini(want, bag.room())
			var got: int = relations.rob(att, pv.pid, total, want, tick)
			if got <= 0:
				continue
			_take_split(c, got, total, bag)
			note_away(pv.pid, "goods", got, "")
			if pa.colony == null:
				Drops.eat(self, bag.r)
			event("Raiders from %s carried off %d goods." % [pa.name, got], pv.pid)
			event("Your soldiers carried off %d goods from %s." % [got, pv.name], att)

## relations.gd H6b + raids.gd H11 (wire-d5): PvP building damage. A live player squad set on fighting (as _rel_rob:
## no orders module, or orders pvp_intent) whose leader stands within Raids.LOOT_REACH_TILES of another player's
## building, with no standing unit of that player within the same reach of the leader, hits the nearest such building
## (footprint Chebyshev; the first in building order on a tie) for (standing men) * Relations.BLD_DMG_PER_MAN through
## relations.building_damage (pvp_hit's gates and the Chill floor, others_left = buildings.size()). A protected or
## shielded victim is skipped before that (relations.can_damage: no damage and no PvP event, as _rel_rob). One target
## per squad per pass (victims in pid order). The starting crate (buildings[0]) is never a target, so it never falls.
## The damage is kept in relations.bdmg (saved / hashed only while non-empty); at Relations.building_hp the building
## falls (_rel_siege_fall). Every 30 ticks only while relations.war and army.live != 0: no cost otherwise.
func _rel_siege() -> void:
	# v0.2.3 outposts: home-only on purpose (design rule 10: raids and sieges ignore outposts).
	if not relations.bdmg.is_empty():
		_rel_bld_prune()
	var reach := Raids.LOOT_REACH_TILES
	var rad := Defs.COLONY_RADIUS + reach
	for sq in army.squads.n:
		if not army.squads.is_live(sq) or army.squads.size(sq) == 0:
			continue
		var f: int = army.squads.faction[sq]
		if not AD.is_player(f) or (army.orders != null and not army.orders.pvp_intent(sq)):
			continue
		var att: int = AD.faction_pid(f)
		var pa = player(att)
		if pa == null or (pa.colony == null and not relations.came_any(att)):   # orbit-3: or soldiers from orbit
			continue
		var alive := 0
		for u in army.squads.members[sq]:
			if int(army.state[u]) != AD.St.DOWNED:
				alive += 1
		if alive == 0:
			continue
		var ld: int = army.squads.leader[sq]
		if ld < 0:
			ld = army.squads.members[sq][0]
		var at := Vector2i(int(army.x[ld]) / AD.SUB, int(army.y[ld]) / AD.SUB)
		for pv in players:
			var c = pv.colony
			if pv.pid == att or c == null or c.buildings.size() < 2 or not relations.can_damage(att, pv.pid, tick):
				continue   # (a protected or shielded victim: nothing, and no PvP event; a lone crate never falls)
			if maxi(absi(Defs.wrap_dx(at.x, c.home.x)), absi(at.y - c.home.y)) > rad:
				continue
			var b = _rel_siege_target(c, at, reach)
			if b == null or _rel_guarded(AD.player_faction(pv.pid), at, reach):
				continue
			var dmg: int = relations.building_damage(att, pv.pid, false, c.buildings.size(), alive * Relations.BLD_DMG_PER_MAN, tick)
			if dmg > 0 and relations.add_bld_damage(pv.pid, int(b.id), dmg) >= _bld_hp(b):
				_rel_siege_fall(att, pv, b)
			break   # one target per squad per pass

## The nearest building of colony c (the crate, buildings[0], excepted) within `reach` tiles of `at` (footprint,
## Chebyshev; the first in building order on a tie), or null.
## A building's hit points: a bridge's grow with its span (Bridges.hp_of), the rest by kind and level.
static func _bld_hp(b: Dictionary) -> int:
	if b.has("ax"):
		return Bridges.hp_of(b)
	return Relations.building_hp(String(b.kind), Levels.cost_of(b) if b.has("lv") else [])

static func _rel_siege_target(c, at: Vector2i, reach: int):
	var best = null
	var bd := reach + 1
	for i in range(1, c.buildings.size()):
		var b: Dictionary = c.buildings[i]
		var d: int = c.dist_to_building(at, b)
		if d < bd:
			bd = d
			best = b
	return best

## A besieged building fell: its workers, haulers and sheep go as in a fire (hazards.gd), it leaves the colony, its
## damage entry goes, then relations.building_lost decides (no HQ concept yet: is_hq / hq_left false). Chill counts
## every building left (the crate too, as the floor did: buildings.size()); Hard counts what can still fall (the
## crate never does: buildings.size() - 1), so the last other building gone eliminates, killer = att.
func _rel_siege_fall(att: int, pv, b: Dictionary) -> void:
	var c = pv.colony
	var vic: int = pv.pid
	var bid: int = int(b.id)
	var what := Levels.name_of(b).to_lower() + Pad.on_it(b)   # SPACE pad: the rocket and everything on the pad is lost
	relations.clear_bld(vic, bid)
	c._release_all_for(bid)
	if b.kind == "ranch":
		c._free_sheep(b, int(b.get("herd", 0)))
	c._remove_building(b)
	note_away(vic, "lost", 1, "")
	var pa = player(att)
	event("Soldiers from %s destroyed your %s." % [pa.name if pa != null else "a rival", what], vic)
	event("Your soldiers destroyed a %s of %s." % [what, pv.name], att)
	var left: int = c.buildings.size() - (1 if difficulty == Defs.Difficulty.HARD else 0)
	if relations.building_lost(att, vic, false, false, left, tick):
		_rel_defeated(att, vic)

## Drops damage entries whose building is gone by another path (fire, deconstruct, a cancelled site). Only reached
## while some building is damaged.
func _rel_bld_prune() -> void:
	for k in relations.bdmg.keys():
		var pv = player(int(k) >> Relations.BLD_SHIFT)
		if pv == null or pv.colony == null or pv.colony.building(int(k) & ((1 << Relations.BLD_SHIFT) - 1)) == null:
			relations.bdmg.erase(k)

## A finished store building (crate, storage, warehouse) of colony c within `reach` tiles of `at` (footprint, Chebyshev).
static func _rel_at_store(c, at: Vector2i, reach: int) -> bool:
	for b in c.buildings:
		if b.done and Colony._store_of(b.kind) > 0 and c.dist_to_building(at, b) <= reach:
			return true
	return false

## A standing (live, not downed) unit of faction vf within `reach` tiles of `at` (Chebyshev, row order).
func _rel_guarded(vf: int, at: Vector2i, reach: int) -> bool:
	for u in army.n:
		if army.is_live(u) and int(army.faction[u]) == vf and int(army.state[u]) != AD.St.DOWNED \
				and maxi(absi(Defs.wrap_dx(at.x, int(army.x[u]) / AD.SUB)), absi(at.y - int(army.y[u]) / AD.SUB)) <= reach:
			return true
	return false

func _defences_tick() -> void:
	defences.tick(tick)
	if not defences.evicted.is_empty():   # H3: the sweep dropped these garrison members (tower gone, faction changed)
		for u in defences.evicted:   # v0.2.1 L11: evicted_big (sorted) held BUNKER_RANGE
			CommandsArmy.garrison_out(army, u, Defences.BUNKER_RANGE if defences.evicted_big.has(u) else Defences.GARRISON_RANGE)
		defences.evicted_big.clear()
		defences.evicted.clear()
	if not defences.g_u.is_empty():
		CommandsArmy.pin(army, defences)   # wire-b8: holds garrisoned rows on their towers (army.gd think hand-off)

## The army sees the walls once any colony has a piece: that colony's own layer with one player, a WallsView over
## every layer with more (the same answers); no piece anywhere = null (the army's unwalled paths, exactly as before).
func _walls_view() -> void:
	_walls_on = false
	for p in players:
		if p.colony != null and not p.colony.walls.is_empty():
			_walls_on = true
	if army == null:
		return
	if not _walls_on:
		army.set_walls(null)
	elif players.size() == 1:
		army.set_walls(players[0].colony.walls)
	else:
		army.set_walls(WallsView.new(players))
	if town_fight != null and town_fight.on_walls(self):
		_walls_on = true   # war-l4: a civ's town is solid while soldiers fight in it
	if defences != null:
		defences.set_walls(army.los.walls)   # defences.gd H1: the same view the army reads (null = no piece anywhere)

## After a load: every colony's non-gate pieces back into world.blocked (the colony loads rebuilt it from buildings).
func _walls_attach() -> void:
	for p in players:
		var c = p.colony
		if c == null or c.walls.is_empty():
			continue
		for kk in c.walls.sorted_keys():
			if Walls.K_GATE[c.walls.kind_at(kk % Defs.WORLD_W, kk / Defs.WORLD_W)] == 0:   # wire-d6: every gate kind (stone_gate too)
				world.blocked[kk] = Colony.WALL_BLOCK
	_walls_view()

## After army.tick while some colony has walls: pieces broken this tick leave world.blocked (colonists and heroes walk
## the gap) and their owner hears of the breach.
func _walls_breached() -> void:
	var any := false
	for p in players:
		var c = p.colony
		if c == null or c.walls.breaches.is_empty():
			continue
		any = true
		var b0: int = c.walls.breaches[0]
		for kk in c.walls.breaches:
			c.wall_block(kk % Defs.WORLD_W, kk / Defs.WORLD_W, false)
		event("Your wall was breached at %d, %d!" % [b0 % Defs.WORLD_W, b0 / Defs.WORLD_W], p.pid)
		if p.families != null:
			p.families.note_raid(tick)   # walls.gd W6b (wire-d): a breach scares migrants off like a raid
		note_away(p.pid, "walls", c.walls.breaches.size(), "")
		c.walls.clear_breaches()
	any = town_fight.breached(self) or any   # war-l4
	if any:
		_walls_view()

## Why the acting colony may not put a piece on (tx, ty) ("" = it may): open passable land in its radius, no building,
## crate, wall piece (any colony's) or hero on it.
func _wall_tile_why(c, tx: int, ty: int) -> String:
	if ty < 0 or ty >= Defs.WORLD_H:
		return "off the map"
	if Defs.tile_dist(Vector2i(tx, ty), c.home) > Defs.COLONY_RADIUS:   # v0.2.3 outposts: walls stay home-only (rule 4)
		return "too far from your colony"
	for p in players:
		if p.colony != null and p.colony.walls.piece_at(tx, ty) >= 0:
			return "there is a wall here already"
		if hero_tile_for(p.pid) == Vector2i(tx, ty):
			return "someone is standing there"
	if not world.passable(tx, ty):
		return "the ground there is blocked"
	if world.is_deck(tx, ty):   # v0.2.2: a deck carries no walls, traps or mines (it would block or vanish with the bridge)
		return "that's a bridge: build on the banks"
	if defences.has_trap(tx, ty):
		return "there is a trap here"
	return ""

## navy-n5: a shore tile = a land tile with a water tile (not a bridge deck) among its 8 neighbours. A coastal gun
## stands only on one (_wall_run). Command time only; reads tiles, changes nothing.
func shore_tile(tx: int, ty: int) -> bool:
	if world.tile(posmod(tx, Defs.WORLD_W), ty) == Defs.Terrain.WATER:
		return false
	for oy in range(-1, 2):
		var ny := ty + oy
		if ny < 0 or ny >= Defs.WORLD_H:
			continue
		for ox in range(-1, 2):
			if ox == 0 and oy == 0:
				continue
			var nx := posmod(tx + ox, Defs.WORLD_W)
			if world.tile(nx, ny) == Defs.Terrain.WATER and not world.is_deck(nx, ny):
				return true
	return false

## "wall" (PLAYER): pieces along Industry.road_run (x, y) -> (x2, y2), paid from the acting colony's stock. Over one
## of the colony's roads a piece is a gate (walls.gd ROAD_BECOMES_GATE). Stops at the first piece it cannot pay for.
func _wall_run(cmd: Dictionary) -> void:
	var c = colony
	var pid := _acting
	var kv = cmd.get("kind", "palisade")
	var k0: int = int(kv) if typeof(kv) == TYPE_INT or typeof(kv) == TYPE_FLOAT else Walls.kind_id(str(kv))
	if k0 < 0 or k0 >= Walls.kind_count():
		event("Can't build wall: unknown wall piece.", pid)
		return
	if k0 >= Walls.KINDS.size() and c.tech != null and not c.tech.kind_unlocked(Walls.kind_name(k0)):   # v0.2.1 L11: modern pieces
		event("Can't build wall: not researched.", pid)
		return
	var x := int(cmd.get("x", 0))
	var y := int(cmd.get("y", 0))
	var why := ""
	var placed := 0
	var turrets: Array = []
	var cut := PackedInt32Array()   # H13 (wire-d3): placed blocking pieces that split their ring
	for t in Industry.road_run(x, y, int(cmd.get("x2", x)), int(cmd.get("y2", y))):
		var tx: int = t.x
		var ty: int = t.y
		var e := _wall_tile_why(c, tx, ty)
		if e != "":
			if why == "":
				why = e
			continue
		var k: int = Walls.GATE if Walls.ROAD_BECOMES_GATE and c.roads.has(Defs.tkey(tx, ty)) else k0
		if k == Walls.COASTAL_GUN and not shore_tile(tx, ty):   # navy-n5: it guards the water, so it stands on the shore
			if why == "":
				why = "a coastal gun needs a shore tile (land next to open water)"
			continue
		if not (Walls.kind_name(k) in Walls.GATES):   # wire-b8 (H4): gates never close off
			var shut := _closes_why(c, pid, tx, ty)
			if shut != "":
				event("This closes off the %s: add a gate." % shut, pid)   # the run stops here; nothing of this piece changes
				break
		e = c.walls.place_paid(c.stock, tx, ty, k, Player.faction_of(pid), pid)
		if e != "":
			if why == "":
				why = e
			break
		placed += 1
		if Walls.K_GATE[k] == 0:   # wire-d6: an unlocked stone_gate passes its owner like a wooden gate
			c.wall_block(tx, ty, true)
		if not (Walls.kind_name(k) in Walls.GATES) \
				and Defences.cuts(_enc_walls(), tx, ty, Player.faction_of(pid), defences.hos, _enc_blocked):
			cut.append(Defs.tkey(tx, ty))
		if Walls.is_gun(k):   # v0.2.1 L11: gun_turret, mg_nest, at_gun
			turrets.append(Vector2i(tx, ty))   # defences.gd H4: the gun registers once the walls view sees the piece
	if why != "":
		event("Can't build wall: %s." % why, pid)
	if placed > 0:
		_walls_view()
	for tt: Vector2i in turrets:
		defences.add_turret(tt.x, tt.y, pid, tick, true)   # defences.gd H4 (paid with the piece; starts full)
	_gateless_note(c, pid, cut)

## H13 (wire-d3, defences.gd H13): after a wall run or gate lock that went through, pid's anchors (building doors, the
## hero; _enc_anchors) that its walkers can no longer leave get ONE note, "No way out: add a gate." `near` = the tile
## keys of the placed / locked pieces that split their ring (Defences.cuts): only those change who reaches what, and
## only for anchors within ENCLOSE_RADIUS of them (enclosed() floods that box), so nothing else is flooded. Catches
## the pockets _closes_why lets through (a ring wider than its box, an area already walled in, e.g. the hero back
## inside); an anchor shut in by terrain and buildings alone (_enc_terrain) is not reported: no gate fixes that.
## Command time only.
func _gateless_note(c, pid: int, near: PackedInt32Array) -> void:
	if near.is_empty():
		return
	var an: Dictionary = _enc_anchors(c, pid, -1)
	var keys := PackedInt32Array()
	var r := Defences.ENCLOSE_RADIUS
	for k in an.keys():
		var ak: int = k
		for nk in near:
			var dx: int = posmod(ak % Defs.WORLD_W - nk % Defs.WORLD_W + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2
			if absi(dx) <= r and absi(ak / Defs.WORLD_W - nk / Defs.WORLD_W) <= r:
				keys.append(ak)
				break
	if keys.is_empty():
		return
	var fac: int = Player.faction_of(pid)
	var h: PackedByteArray = defences.hos
	for ak in Defences.gateless(_enc_walls(), fac, keys, h, r, _enc_blocked):
		if not Defences.enclosed(null, ak % Defs.WORLD_W, ak / Defs.WORLD_W, fac, h, r, _enc_terrain):
			event("No way out: add a gate.", pid)
			return

## "wall_remove" (PLAYER): the acting colony's own pieces along the run come down, refunded (walls.gd remove_by).
func _wall_unrun(cmd: Dictionary) -> void:
	var c = colony
	var pid := _acting
	var x := int(cmd.get("x", 0))
	var y := int(cmd.get("y", 0))
	var why := ""
	var removed := 0
	for t in Industry.road_run(x, y, int(cmd.get("x2", x)), int(cmd.get("y2", y))):
		var tx: int = t.x
		var ty: int = t.y
		if c.walls.piece_at(tx, ty) < 0:
			for p in players:
				if why == "" and p.colony != null and p.colony != c and p.colony.walls.piece_at(tx, ty) >= 0:
					why = "not your wall"
			continue
		var was_turret: bool = Walls.is_gun(c.walls.kind_at(tx, ty))
		var e: String = c.walls.remove_by(c.stock, tx, ty, pid)
		if e != "":
			if why == "":
				why = e
			continue
		removed += 1
		c.wall_block(tx, ty, false)
		if was_turret:
			defences.remove_turret(tx, ty)   # defences.gd H4: the gun goes with its piece
	if why != "":
		event("Can't remove wall: %s." % why, pid)
	if removed > 0:
		_walls_view()

# --- wire-b8: enclosure refusal, spike traps, garrisons (defences.gd H3 / H4) -----------------------------------

## Enclosure checks' blocked test: ground a colonist cannot cross (terrain, building footprints, wall pieces and
## locked gates, all in world.blocked).
func _enc_blocked(x: int, y: int) -> bool:
	return not world.passable(x, y)

## H13: _enc_blocked without the wall pieces (terrain and building footprints only): what no gate can open.
func _enc_terrain(x: int, y: int) -> bool:
	return not Defs.is_passable(world.tile(x, y)) or int(world.blocked.get(Defs.tkey(x, y), 0)) > 0

## The walls the enclosure checks read: the acting colony's layer with one player, a WallsView over every layer with
## more. Live (not army.los.walls): pieces placed earlier in the same run count.
func _enc_walls():
	return colony.walls if players.size() == 1 else WallsView.new(players)

## Anchors for c's enclosure check, tile key -> name: one door per building (sites and the crate included; id order,
## the first building claims a shared door) = the ring tile under its middle column if walkable, else its lowest-key
## walkable ring tile; plus pid's hero tile. `skip` (the piece's own tile) is never a door.
func _enc_anchors(c, pid: int, skip: int) -> Dictionary:
	var out := {}
	for b in c.buildings:
		var bx: int = b.x
		var by: int = b.y
		var bw: int = b.w
		var bh: int = b.h
		var door := -1
		var dx: int = bx + bw / 2
		if by + bh < Defs.WORLD_H and world.passable(dx, by + bh) and Defs.tkey(dx, by + bh) != skip:
			door = Defs.tkey(dx, by + bh)
		else:
			for oy in range(-1, bh + 1):
				for ox in range(-1, bw + 1):
					if ox >= 0 and ox < bw and oy >= 0 and oy < bh:
						continue
					var ry: int = by + oy
					if ry < 0 or ry >= Defs.WORLD_H or not world.passable(bx + ox, ry):
						continue
					var rk: int = Defs.tkey(bx + ox, ry)
					if rk != skip and (door < 0 or rk < door):
						door = rk
		if door >= 0 and not out.has(door):
			out[door] = Levels.name_of(b).to_lower()
	var h := hero_tile_for(pid)
	if h.y >= 0 and h.y < Defs.WORLD_H and world.passable(h.x, h.y):
		var hk: int = Defs.tkey(h.x, h.y)
		if hk != skip and not out.has(hk):
			out[hk] = "hero"
	return out

## "" = a blocking piece on (tx, ty) closes off nothing of c's; else the name of what it closes off (H4: the lowest
## anchor key in a pocket the piece makes). The eight-read ring test runs first; anchors are built only for a piece
## that splits its ring.
func _closes_why(c, pid: int, tx: int, ty: int) -> String:
	var w = _enc_walls()
	var fac: int = Player.faction_of(pid)
	var h: PackedByteArray = defences.hos
	if not Defences.cuts(w, tx, ty, fac, h, _enc_blocked):
		return ""
	var an: Dictionary = _enc_anchors(c, pid, Defs.tkey(tx, ty))
	var keys := PackedInt32Array(an.keys())
	keys.sort()
	var hit: int = Defences.closes_off(w, tx, ty, fac, keys, h, Defences.ENCLOSE_RADIUS, _enc_blocked)
	return "" if hit < 0 else str(an[hit])

## "trap" (PLAYER): spike traps along Industry.road_run, each on open walkable ground in the colony's radius with no
## piece, trap or building, paid from the acting colony's stock (Defences.trap_cost); stops at the first it cannot pay.
func _trap_run(cmd: Dictionary) -> void:
	var c = colony
	var pid := _acting
	var x := int(cmd.get("x", 0))
	var y := int(cmd.get("y", 0))
	var why := ""
	var cost: Array = Defences.trap_cost()
	for t in Industry.road_run(x, y, int(cmd.get("x2", x)), int(cmd.get("y2", y))):
		var tx: int = posmod(t.x, Defs.WORLD_W)
		var ty: int = t.y
		var e := ""
		if ty < 0 or ty >= Defs.WORLD_H:
			e = "off the map"
		elif Defs.tile_dist(Vector2i(tx, ty), c.home) > Defs.COLONY_RADIUS:   # v0.2.3 outposts: traps are defences,
			e = "too far from your colony"                                   # home-only (design rule 4)
		elif not world.passable(tx, ty):
			e = "the ground there is blocked"
		elif world.is_deck(tx, ty):
			e = "that's a bridge: build on the banks"
		else:
			e = defences.can_add_trap(tx, ty)
		if e != "":
			if why == "":
				why = e
			continue
		var short := false
		for r in cost.size():
			if int(c.stock[r]) < int(cost[r]):
				short = true
		if short:
			if why == "":
				why = "not enough materials"
			break
		for r in cost.size():
			c.stock[r] = int(c.stock[r]) - int(cost[r])
		e = defences.add_trap(tx, ty, pid, tick)
		if e != "":   # can_add_trap passed: unreachable, but never keep the payment for nothing
			for r in cost.size():
				c.stock[r] = int(c.stock[r]) + int(cost[r])
			if why == "":
				why = e
	if why != "":
		event("Can't set trap: %s." % why, pid)

## "trap_remove" (PLAYER): the sender's own traps on the run come up, refunded (Defences.trap_refund: cost x hp / hpmax).
func _trap_unrun(cmd: Dictionary) -> void:
	var c = colony
	var pid := _acting
	var x := int(cmd.get("x", 0))
	var y := int(cmd.get("y", 0))
	var why := ""
	for t in Industry.road_run(x, y, int(cmd.get("x2", x)), int(cmd.get("y2", y))):
		var tx: int = posmod(t.x, Defs.WORLD_W)
		var ty: int = t.y
		if ty < 0 or ty >= Defs.WORLD_H or not defences.has_trap(tx, ty):
			continue
		if defences.trap_pid(tx, ty) != pid:
			if why == "":
				why = "not your trap"
			continue
		var back: Array = defences.trap_refund(tx, ty)
		for r in back.size():
			c.stock[r] = int(c.stock[r]) + int(back[r])
		defences.remove_trap(tx, ty)
	if why != "":
		event("Can't remove trap: %s." % why, pid)

## "garrison" (PLAYER) {x, y, ids}: the sender's soldiers climb into its watchtower at (x, y), ascending id, each
## on its own (the first refusal is reported). Army rows are written in CommandsArmy (never army.gd).
func _garrison_cmd(cmd: Dictionary) -> void:
	var tx: int = posmod(int(cmd.get("x", 0)), Defs.WORLD_W)
	var ty: int = int(cmd.get("y", 0))
	var fac: int = Player.faction_of(_acting)
	var why := ""
	for u: int in _ids_sorted(cmd.get("ids", [])):
		var e: String = CommandsArmy.garrison_in(army, defences, u, tx, ty, fac)
		if e != "" and why == "":
			why = e
	if why != "":
		event("Can't garrison: %s." % why, _acting)

## Lane letters: the letters object is made on the first "letter" command (a refused one leaves it empty, and an
## empty one is neither saved nor hashed, so games with no letters keep their old hashes).
func _letter_cmd(cmd: Dictionary) -> void:
	if letters == null:
		letters = Letters.new()
	letters.apply_letter(self, _acting, cmd)

## "ungarrison" (PLAYER) {ids}: the sender's garrisoned soldiers climb down.
func _ungarrison_cmd(cmd: Dictionary) -> void:
	var fac: int = Player.faction_of(_acting)
	for u: int in _ids_sorted(cmd.get("ids", [])):
		if u < 0 or u >= int(army.n) or int(army.faction[u]) != fac or defences.garrison_tower(u) < 0:
			continue
		var reach: int = defences.garrison_reach(u)   # v0.2.1 L11: bunker members take BUNKER_RANGE back off
		defences.garrison_remove(u)
		CommandsArmy.garrison_out(army, u, reach)

## A command's id list as ascending unique ints (peers may send any order or repeats; ints / floats only).
static func _ids_sorted(v) -> PackedInt32Array:
	var out := PackedInt32Array()
	if typeof(v) != TYPE_ARRAY and typeof(v) != TYPE_PACKED_INT32_ARRAY:
		return out
	for e in v:
		if typeof(e) == TYPE_INT or typeof(e) == TYPE_FLOAT:
			out.append(int(e))
	out.sort()
	var j := 0
	for i in out.size():
		if i == 0 or out[i] != out[j - 1]:
			out[j] = out[i]
			j += 1
	out.resize(j)
	return out

## The army's walls view over every player colony's layer (two or more players). A tile holds at most one piece in
## the world (the "wall" command refuses a tile any layer holds), so the first layer holding it answers. Holds the
## players Array only, never the Sim (no RefCounted cycle).
class WallsView:
	var players: Array
	func _init(p: Array) -> void:
		players = p
	func _at(tx: int, ty: int):
		for p in players:
			if p.colony != null and p.colony.walls.piece_at(tx, ty) >= 0:
				return p.colony.walls
		return null
	func piece_at(tx: int, ty: int) -> int:
		var w = _at(tx, ty)
		return -1 if w == null else w.piece_at(tx, ty)
	func passable(tx: int, ty: int, fac: int, hos: PackedByteArray = PackedByteArray()) -> bool:   # defences.gd gates
		var w = _at(tx, ty)
		return w == null or w.passable(tx, ty, fac, hos)
	func blocks_move(tx: int, ty: int, fac: int) -> bool:
		var w = _at(tx, ty)
		return w != null and w.blocks_move(tx, ty, fac)
	func blocks_los(tx: int, ty: int) -> bool:
		var w = _at(tx, ty)
		return w != null and w.blocks_los(tx, ty)
	func cover_at(tx: int, ty: int) -> int:
		var w = _at(tx, ty)
		return 0 if w == null else w.cover_at(tx, ty)
	func elev_at(tx: int, ty: int) -> int:
		var w = _at(tx, ty)
		return 0 if w == null else w.elev_at(tx, ty)
	func armour_at(tx: int, ty: int) -> int:
		var w = _at(tx, ty)
		return 0 if w == null else w.armour_at(tx, ty)
	func hpmax_at(tx: int, ty: int) -> int:
		var w = _at(tx, ty)
		return 0 if w == null else w.hpmax_at(tx, ty)
	func hp_at(tx: int, ty: int) -> int:
		var w = _at(tx, ty)
		return 0 if w == null else w.hp_at(tx, ty)
	func kind_at(tx: int, ty: int) -> int:
		var w = _at(tx, ty)
		return -1 if w == null else w.kind_at(tx, ty)
	func pid_at(tx: int, ty: int) -> int:
		var w = _at(tx, ty)
		return -1 if w == null else w.pid_at(tx, ty)
	func owner_at(tx: int, ty: int) -> int:
		var w = _at(tx, ty)
		return -1 if w == null else w.owner_at(tx, ty)
	func damage(tx: int, ty: int, milli: int) -> bool:
		var w = _at(tx, ty)
		return w != null and w.damage(tx, ty, milli)
	func damage_by(tx: int, ty: int, milli: int, attacker_fac: int) -> bool:
		var w = _at(tx, ty)
		return w != null and w.damage_by(tx, ty, milli, attacker_fac)
	## navy-n13f: every colony's own walls layer, in player order (defences.gd radar_near scans each layer's pieces).
	func layers() -> Array:
		var out: Array = []
		for p in players:
			if p.colony != null and p.colony.walls != null:
				out.append(p.colony.walls)
		return out
	## navy-n13f: changes whenever any layer's topology does (each layer's nav_version only rises; +1 per present layer
	## so a new layer counts). Not named nav_version on purpose: vehicles.gd nav_version() keys path caches on that
	## name, and giving the view one would change MP vehicle paths (a separate, hash-moving change).
	func layers_version() -> int:
		var v := 0
		for p in players:
			if p.colony != null and p.colony.walls != null:
				v += p.colony.walls.nav_version + 1
		return v

## A save from v0.2.9 or older: any respawn guard above 0 protected, for HERO_RESPAWN_GUARD ticks. Now it counts down from
## HERO_RESPAWN_CALM and protects only in its first HERO_RESPAWN_GUARD ticks. Every save since v0.3.0 has "colony_weather"
## and no released older one does, so that key tells them apart without a new field.
static func _old_guard(d: Dictionary) -> bool:
	return not d.has("colony_weather")

## "hero_health" row 6. An old countdown keeps the protection it had left; the guard of a hero aboard stays as it is.
static func _load_guard(hh: Array, old_guard: bool) -> int:
	var g := int(hh[6]) if hh.size() > 6 else 0
	if old_guard and g > 0 and g <= Defs.HERO_RESPAWN_GUARD:
		g += Defs.HERO_RESPAWN_CALM - Defs.HERO_RESPAWN_GUARD
	return g

## MP-CORE: the "players" save key. Entry pid 0 = player 0's identity; every pid >= 1 entry (in pid order) is a
## whole player, loaded with the per-player loaders player 0 uses, then every colony's `others` is wired.
func _load_seat(e, old_guard: bool) -> void:
	if typeof(e) != TYPE_DICTIONARY:
		return
	var pid := int(e.get("pid", -1))
	if pid == 0:
		_load_identity(players[0], e)
		return
	if pid != players.size() or pid >= Player.MAX:
		return
	var p = Player.new(pid)
	_load_identity(p, e)
	players.append(p)
	_enter_player(p)
	_load_player(e, old_guard)
	explore.hero_on = p.present          # (sim/explore.gd, lane mp-core-b: the hero's vision source)
	_leave_player()

func _load_seats_end() -> void:
	if not players[0].present:
		players[0].explore.hero_on = false
	_wire_others()

static func _load_identity(p, e: Dictionary) -> void:
	p.name = String(e.get("name", ""))
	p.civ = String(e.get("civ", ""))
	p.color = clampi(int(e.get("color", p.color)), 0, Player.COLORS.size() - 1)
	p.joined = int(e.get("joined", 0))
	p.lost_at = int(e.get("lost_at", 0))
	p.away = AwayBook.from_save(e.get("away"))
	p.founded = int(e.get("founded", -1))
	p.present = bool(e.get("present", true))

## One pid >= 1 player from its "players" entry (same keys as the top level), as the acting player.
func _load_player(e: Dictionary, old_guard: bool) -> void:
	var hp: Array = e.get("hero", [0, 0])
	hero_x = int(hp[0]); hero_y = int(hp[1])
	var pv: Array = e.get("prev", hp)
	prev_x = int(pv[0]); prev_y = int(pv[1])
	var mv: Array = e.get("move", [0, 0])
	move_dx = int(mv[0]); move_dy = int(mv[1])
	gait = String(e.get("gait", "walk"))
	if not Defs.HERO_GAIT_PCT.has(gait):
		gait = "walk"
	hero_gather = int(e.get("hero_gather", -1))
	hero_work = int(e.get("hero_work", 0))
	hero_dig = int(e.get("hero_dig", -1))
	explore = Explore.new()
	explored = explore.masks
	colony = Colony.new(world, rng)
	colony.pid = _acting
	colony.difficulty = difficulty
	colony.events = events
	colony.event_to = event_to
	colony.fx = fx
	colony.creatures = creatures
	colony.defences = defences   # army wave 1 (defences H9 restock jobs; runtime ref, not saved)
	colony.supply = army.supply if army != null else null   # wire-c H1b: supply H5 turret restock jobs (runtime ref, not saved here)
	if typeof(e.get("colony")) == TYPE_DICTIONARY:
		colony.from_dict(e["colony"], true)   # keep the other colonies' footprints
	elif e.has("colony"):
		colony = null   # saved with no colony on this world
	else:
		colony.land(hero_tile())
	orders = Orders.new()
	orders.from_dict(e.get("orders", {}))
	if colony != null:
		colony.ground.from_dict(e.get("ground", []))
		colony.orders = orders
	var hh: Array = e.get("hero_health", [Defs.HERO_HP, 0, 0, 0, 0, 0])
	hero_hp = int(hh[0]); hero_down = int(hh[1]); hero_calm = int(hh[2])
	hero_cold = int(hh[3]); hero_cd = int(hh[4]); hero_swing = int(hh[5])
	hero_guard = _load_guard(hh, old_guard)
	hero_stuck = int(hh[7]) if hh.size() > 7 else 0
	hero_air = int(hh[8]) if hh.size() > 8 else 0      # swimming breath (only saved while short of it)
	var at: Array = e.get("attack", [false, 0])
	attack_on = bool(at[0]); attack_id = int(at[1])
	game_over = bool(e.get("game_over", false))
	explore.load_dict(self, e)
	explore.sync_home(self, true)
	pack = _load_pack(e.get("pack", {}))
	if colony != null:
		colony.civs = civs
		colony.port_host = self   # v0.2.3 transport (API.md 2): port add/remove hooks; inert while transport is null
		families = Families.new().setup(self, e.get("families"))
		trade = Trade.new().setup(self, e.get("trade"))
		CitHost.on_load(self, e.get("citizens"))   # as player 0 (lane cit-bal): saved, the off marker, or none = adopted
	else:
		families = null
		trade = null
	players[_acting].goals.load_save(e.get("goals"))   # lane goal-cards

## A saved pack: known resources with a positive count.
static func _load_pack(pk) -> Dictionary:
	var out := {}
	if typeof(pk) == TYPE_DICTIONARY:
		for k in pk:
			var r := Defs.res_index(k)
			if r >= 0 and int(pk[k]) > 0:
				out[Defs.RES_IDS[r]] = int(pk[k])
	return out

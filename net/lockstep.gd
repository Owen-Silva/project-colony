extends RefCounted
## Lockstep turn engine (lane lockstep). Transport-free: net/session.gd moves the messages; tests drive it directly.
##
## Every machine runs the same deterministic sim; only player commands travel. Real time is cut into TURNS
## (TURN_HZ per second). A turn applies that turn's commands at the sim's current tick, then steps the sim
## `sim.speed` ticks (0 while paused), so 1x = 30 ticks/s and pause/speed stay ordinary sim commands. A shared world
## never skips the night (lane sun-l2: the v021 sleep vote is retired, net/MP_CONTRACT.md "Sun").
## Star shape: the host assembles each turn. A player's commands go out as its INPUT for a later turn (one per turn,
## empty = the "no-op" marker); the host builds the BUNDLE for turn u only when it has the input of every player in
## the roster for u, then broadcasts it; nobody (host included) runs turn u without its bundle.
## Input delay (lane v021-mp-lag, PROTO 6, net/MP_CONTRACT.md "Input delay"): bundle u names a send-through turn
## u + delay. Each machine keeps next_in (its first input turn not yet sent) and, for bundle u, sends inputs
## next_in..u + delay (its commands in the first, the rest empty); a client does it when bundle u ARRIVES, the host
## after running u. The host picks `delay` from measured round trips (adaptive, only with pace) and states a change in
## the bundle that starts it ("dl"); every machine switches at that bundle. The sim and the hashes never see it.
## The host runs the exact JSON text it broadcast, so every machine applies byte-identical commands.
## Joins: the host lists the joiner in a bundle ("j"); after running that turn EVERY machine does the same
## save -> JSON -> load round trip (no "loaded == ran on" assumption), and the joiner gets the host's text.
## Desyncs (MP-NET, sliced): after every turn each machine hashes ONE slice of the state (turn u: slice u mod S of a
## list built from the shared state: world parts, each player, each colony key, buildings/agents in id ranges) plus a
## tiny "pulse" (clock, RNG, every player's hero, people and stock). Every HASH_EVERY turns the window's records
## combine into a checkpoint hash; clients send theirs to the host, the host puts its own in a later bundle ("hh"),
## so both sides compare. On a mismatch the host asks that client for its records and names the part that differs
## ("Desync in Sam's colony (agents) at tick T").
## MP-NET (net/MP_CONTRACT.md 7): slot = a live connection, pid = a colony (roster slot -> pid). Every "c" command is
## stamped by = its sender's pid; the host's own list "sys" (roster changes, WORLD changes it allowed) runs first with
## by = -1. A client's WORLD command becomes a request (signal `request`) unless it may act at once (resume, slow down).

signal reloaded(new_sim)            # after a join round trip: the view must re-attach to new_sim
signal desynced(info: Dictionary)   # {"turn", "tick", "mine", "theirs", "who", "why", host: "healing"}: the run goes
                                    # on; the host reloads that player's world from its own (host_resync)
signal bundle_out(text: String)     # host: broadcast this bundle to every active client
signal to_host(msg: Dictionary)     # client: send this to the host
signal snapshot_out(slots: Array, turn: int, text: String)   # host: these joiners start at `turn` from `text`
signal checkpoint(turn: int, tick: int, h: int)   # my hash at a checkpoint (logs, tools)
signal request(slot: int, pid: int, cmd: Dictionary)   # host: a client asked for a WORLD change; grant = host_sys(cmd)
signal input_refused(slot: int, why: String)   # net-fix A3: host: a client's input was not taken, or not all of it
signal want_parts(slot: int, u: int)   # host: a client's checkpoint u differs; ask it for its records (window_recs)
signal desync_part(text: String, info: Dictionary)   # host: the part that differs, named (after host_parts)
signal resynced(info: Dictionary)   # a desync healed: client = the host's world replaced mine {"turn", "count"};
                                    # host = it sent its world to these players {"turn", "slots"}
signal landing_failed(pid: int, slot: int)   # fix13 #3: colony pid found no place to land (every machine, same turn;
											# slot = the roster slot that was to play it, -1 none); the roster has moved
signal resync_refused(slot: int, why: String)   # host: this player desyncs again and again; the session drops them

const SaveSystem = preload("res://sim/save_system.gd")
const Sim = preload("res://sim/sim.gd")
const Universe = preload("res://sim/space/universe.gd")
const Flights = preload("res://sim/space/flights.gd")
const Commands = preload("res://sim/commands.gd")
const Player = preload("res://sim/player.gd")
const Econ = preload("res://sim/econ/econ.gd")

const TURN_HZ := 30
const TURN_DT := 1.0 / TURN_HZ
const INPUT_DELAY := 6            # turns (200 ms): the start delay, and the fixed one without pace (tests, tools)
const DELAY_MIN := 2              # adaptive floor (67 ms): one turn of send + one of slack even on a LAN
const DELAY_MAX := 12             # adaptive ceiling (400 ms): a worse link stalls rather than lag further
const DELAY_MARGIN_MS := 12       # jitter margin on top of the measured round trip
const DELAY_DROP_HOLD := 90       # turns (3 s) the need must stay below the delay before it drops one turn
const DELAY_JOIN := 6             # a join bundle never runs below this (the joiner loads the world meanwhile)
const RT_KEEP := 90               # round-trip samples kept per player (3 s of turns)
const RT_MIN_SAMPLES := 8         # fewer than this: the player is "unsure" (raises still count, drops wait)
const RT_SKIP_JOIN := 60          # turns after a player's first input with no samples (it is loading in)
const RT_SKIP_RS := 120           # turns after a player's reload ("rs") with no samples
const RT_SKIP_TRIP := 60          # turns after any round trip (join / reload: every machine stalls) with no samples
# net-fix A3: what the host takes from a client. A real client sends for turn u + delay at most, u = the last bundle it
# got (< turn); INPUT_AHEAD more is allowed. Commands: every order in the UI is one command whatever its size (a road,
# wall or trap drag, a box order for any number of units), movement and attack send one when they change, at most once a
# frame, and the few buttons that send several (a law preset, a patrol route, Apply taxes) send one per law / point /
# tax. So CMD_PER_TURN (240 a second) is above one command every frame, and CMD_BURST is for the pile a client sends as
# one input after the world stood still for a load: 34 commands a second for all of the session's LOAD_MS (120 s).
const INPUT_AHEAD := 20
const CMD_PER_TURN := 8
const CMD_BURST := 4096
# orders-hard F3: what one player's orders may cost every machine in one turn, in tenths of a millisecond, measured in a
# big world by tools/qa/orders_cost.gd. An order that does not fit waits for the next turn with all that came after it:
# nothing is lost and nobody waits for it but its sender. By hand it never happens: a person gives one such order per
# click, and two water routes fit in every turn, 60 a second. A way the simulation plans itself is a turn's worth.
# Measured on a slow cloud machine: a route 15 to 20 ms, an order for people 7 to 10 (each far one more), a move of an
# army 23 for the first of a turn and 1 to 3 for each after it. So a full turn is about 40 to 45 ms.
const COST_PER_TURN := 420
const COST := {"order": 105, "army_order": 35, "line": COST_ROUTE, "ship_order": COST_ROUTE, "wall": 85,
	"wall_remove": 30, "road": COST_DRAG, "road_remove": COST_DRAG, "trap": COST_DRAG, "trap_remove": COST_DRAG,
	"bridge": COST_DRAG, "econ_district_paint": 25, "econ_zone_paint": 10}
# wall 85: the longest drag took 8.1 ms, each piece looks whether it closes something off. wall_remove 30: 2.8 ms.
# econ_district_paint 25: the biggest box (64 x 64) took 2.3 ms. econ_zone_paint 10: the same box took 0.9 ms.
# cit_zone goes by its box (_zone_cost), wide x high: 129 x 129 (the whole colony) took 4.5 ms, 65 x 65 1.3, 21 x 21 0.3,
# 11 x 11 0.1, 3 x 129 0.8 (each row looks at the whole width), 129 x 3 0.1.
const COST_ROUTE := 200           # a way over water of up to 3000 tiles, checked tile by tile
const COST_DRAG := 15             # the longest trap drag took 1.6 ms, a road 0.7 (a bridge was not measured)
const COST_OTHER := 2
const ZONE_SIDE := 129            # a land use box is cut to the colony: 2 * Defs.COLONY_RADIUS + 1
# What waits is gone ten seconds after the player's last order: the rest of a longer pile is dropped, and the player reads
# why (_hold_back). That is 300 ways the simulation plans, 600 water routes or 1200 orders for people: nobody gives so
# many by hand. Cheap orders alone never reach it: a whole CMD_BURST of them is out in 20 turns.
const WAIT_TURNS := 10 * TURN_HZ
# net-fix B7: the same for the size of its messages with commands (as text). A box order for 2000 units is about 12 KB.
# So one turn takes in at most BYTES_BURST per player. Orders that waited go out by size too, as the bundle writes them:
# at most BYTES_BURST a turn (or one single order), so every bundle fits the send buffer (Session.WS_BUNDLES).
const BYTES_PER_TURN := 8192
const BYTES_BURST := 524288
const BYTES_MSG := 256   # every message costs this on top of its size, an empty one too: one a turn is 3 % of what comes back
const BYTES_WAIT := 2 * BYTES_BURST   # what may wait of one player: a whole burst, numbers written longer ("5" is "5.0")
# Lane fix-1222: lists inside lists in one command. Godot reads JSON to a fixed depth, and a bundle holds a command two
# levels deeper than the message it came in: one at the limit parsed here and then made the whole turn unreadable, for
# the host and every client. A real command goes 3 deep (a letter's route: command, list, point).
const CMD_DEPTH_MAX := 16
const HASH_EVERY := 90            # turns (3 s) between state-hash checkpoints
const MAX_TURNS_PER_FRAME := 12
const CATCH_UP := 1               # a client more than this many bundles behind runs them without waiting for the clock
const KEEP_HASHES := 64
const KEEP_RECS := 4              # windows of slice records kept (the desync report reads one)
const RESYNC_MAX := 3             # reloads of one player within RESYNC_SPAN turns; the next desync drops them instead
const RESYNC_SPAN := TURN_HZ * 300   # 5 minutes
const IN_PIECES := ["buildings", "agents", "econ"]   # a colony's keys that take more than one slice (the economy: Econ.piece())
const SLICE_IDS := 32             # buildings / agents per slice (ids lo..lo+31). small-8: 64 full rows of a big town's
                                  # buildings took 1.2 ms of one turn on a cloud machine; a round over all slices is longer now
# Always all of them, in this order: a world without a deal, a paper or a pact has the slice too (hash 0), so the list
# never depends on who made one first. Lane net-slices: every part of Sim.state_array() has a slice here, in a player's
# "p" slice or in his colony's keys; a new part needs one too (tests/test_net_slices_all.gd names the one forgotten).
const WORLD_SLICES := ["w:clock", "w:terrain", "w:creatures", "w:army", "w:civs", "w:queue", "w:deals", "w:diplo",
	"w:relations", "w:defences", "w:drops", "w:war", "w:traffic", "w:rules"]

var uni = null                    # SPACE: the whole game, every planet of it; the turns step this
var sim = null:                   # its home planet; setting it (a lone Sim or a Universe) sets uni too
	set(v):
		uni = Universe.around(v)
		sim = Universe.home_of(v)
var is_host := false
var me := 0                       # my slot (host = 0)
var turn := 0                     # the next turn to run
var roster := {}                  # slot -> {"name": String, "from": first turn whose input is required, "pid": colony}
var pace := true                  # false (tests): run turns as fast as inputs allow
var stopped := ""                 # non-empty = halted (a reload failed, or the host said stop); the reason
var out_of_step := ""             # client: non-empty = my world differs from the host's (the reason); a reload is coming
var resyncs := 0                  # client: times my world was reloaded from the host's; host: reloads it sent
var settings_version := 1

var _outbox: Array = []           # my commands since my last input
var _inputs := {}                 # host: turn -> {slot: Array of commands}
var _bundles := {}                # client: turn -> bundle (parsed)
var _joins: Array = []            # host: players to list in the next bundle ({slot, name, pid, new})
var _leaves: Array = []
var _sys: Array = []              # host: its own commands for the next bundle (roster changes, allowed WORLD changes)
var _next_pid := 0                # host: one past the last colony promised to a joiner
var _recs := {}                   # turn -> [tick, slice name, slice hash, pulse (Array of ints)]
var hash_us := 0                  # the last turn's slice + pulse hashing time (tools)
var hash_us_max := 0
var _hashes := {}                 # turn -> my hash at that checkpoint
var _host_hash: Array = []        # host: [turn, hash] to put in the next bundle
var _resyncs: Array = []          # host: slots whose world is reloaded from mine after the next bundle ("rs")
var _resync_at := {}              # host: slot -> turn of its last "rs" bundle (its hashes up to then are stale)
var _resync_log := {}             # host: pid -> turns of its recent "rs" bundles (the RESYNC_MAX cap)
var _await_snap := false          # client: I ran my "rs" bundle; the turns wait for the host's world
var _snap_ready = null            # client: [sim, turn, roster] from the host, kept until I reach my "rs" bundle
var spread := false               # a round trip takes several frames, not one (a real session; only with pace)
var step_ms := 12                 # ... and one frame loads parts of the world for about this long
var hold_ms := 0                  # how long the last spread round trip held the turns
var packed: Array = []            # host, while snapshot_out fires: [bytes of the text, the text packed] if already made
var _rj = null                    # the round trip that is running: {slots, rs, b, u, box, th, sim, ds, i}
var _acc := 0.0
var turns_run := 0
var turns_per_advance := MAX_TURNS_PER_FRAME   # tools that act between turns set 1
var ran_cmds := {}                # slot -> commands run (from bundles), for logs and tools
var last_stall_ms := 0            # Time.get_ticks_msec() when the next turn started waiting (0 = not waiting)

# Input delay (lane v021-mp-lag). See the header and net/MP_CONTRACT.md "Input delay".
var delay := INPUT_DELAY          # turns: bundle u sends through u + delay (host picks it; clients take "dl")
var adaptive := true              # host: pick the delay from round trips (only with pace; tests stay fixed)
var next_in := INPUT_DELAY        # my first input turn not yet sent
var late_carried := 0             # host: late inputs moved to the next open turn (should stay 0)
var _send_u := 0                  # client: the next bundle whose send-through I have not done
var _mine := {}                   # turn -> my non-empty commands sent for it (prediction reads them; view only)
var _sent_at := {}                # host: input turn -> msec the bundle that first asked for it left (round trips)
var _rt := {}                     # host: slot -> recent round-trip samples (ms)
var _late_at := {}                # host: slot -> the newest turn it answered after that turn ran
var _rt_need := {}                # host: slot -> turns its round trips need (cached when a sample lands)
var _low := 0                     # host: turns in a row the need stayed below the delay
var _dl_said := INPUT_DELAY       # host: the delay the clients last heard (a change goes out as "dl")
var _dl_again := false            # host: say "dl" in the next bundle even if unchanged (a joiner starts there)
var _want_delay := -1             # host: a delay set by host_set_delay (tests, tools) for the next bundle
var _rt_quiet_until := 0          # host: no samples for input turns before this (a round trip stalled everyone)
var _cmd_credit := {}             # host: slot -> [commands it may still send, turn of that count, bytes] (_allowed)
var _late := {}                   # host: slot -> late commands for the next bundle built
var _wait := {}                   # host: slot -> [command, cost, bytes] each, what did not fit into the last turn
var _emit_ms := 0                 # host: when the last bundle left
var _adv_ms := 0                  # host: the last advance() (a long gap = my own hitch, not the link)
static var _active: WeakRef = null   # the running engine (the view's own-hero prediction reads it)

# --- Setup ---------------------------------------------------------------------------------------------------------

func start_host(p_sim, name: String, pid := 0) -> void:
	is_host = true
	me = 0
	turn = 0
	roster = {0: {"name": name, "from": INPUT_DELAY, "pid": pid}}
	delay = INPUT_DELAY
	_dl_said = INPUT_DELAY
	next_in = INPUT_DELAY
	_resync_log.clear()
	_attach(p_sim)

func start_client(p_sim, slot: int, first_turn: int, p_roster: Dictionary) -> void:
	is_host = false
	me = slot
	turn = first_turn
	_set_roster(p_roster)
	delay = INPUT_DELAY                          # until the host's "dl" (the bundle after my join states it)
	next_in = int(roster.get(me, {}).get("from", first_turn + INPUT_DELAY))
	_send_u = first_turn
	_mine.clear()
	_attach(p_sim)
	_pump_sends()                                # bundles that arrived while the world loaded

func _set_roster(p_roster: Dictionary) -> void:
	roster = {}
	for k in p_roster:
		roster[int(k)] = {"name": String(p_roster[k].get("name", "")), "from": int(p_roster[k].get("from", 0)),
			"pid": int(p_roster[k].get("pid", int(k)))}

## My colony (pid), or -1 before I am in the roster.
func my_pid() -> int:
	return pid_of_slot(me)

func pid_of_slot(slot: int) -> int:
	return int(roster.get(slot, {}).get("pid", -1))

func _attach(p_sim) -> void:
	sim = p_sim
	uni.set_net_out(local_command)
	_active = weakref(self)

## The engine running now (or null): the view's own-hero prediction reads my_pending() from it. View only.
static func current():
	return _active.get_ref() if _active != null else null

## Sim.net_out: every command the player makes (Sim.enqueue) lands here and leaves with my next input.
func local_command(cmd: Dictionary) -> void:
	_outbox.append(cmd)

func stop() -> void:
	_rj_drop()
	if sim != null:
		uni.set_net_out(null)
	if _active != null and _active.get_ref() == self:
		_active = null

# --- Input delay (lane v021-mp-lag) ----------------------------------------------------------------------------------

## Sends my inputs next_in..h (my commands in the first, the rest empty); nothing while h < next_in.
func _send_through(h: int) -> void:
	if h < next_in:
		return
	var cmds := _outbox
	_outbox = []
	var timed := is_host and adaptive and pace
	for t in range(next_in, h + 1):
		var c: Array = cmds if t == next_in else []
		if not c.is_empty():
			_mine[t] = c
		if is_host:
			if timed:
				_sent_at[t] = _emit_ms                   # the bundle just sent is the one that asks every player for t
			host_input(me, t, c)
		else:
			to_host.emit({"t": "in", "u": t, "c": c})
	next_in = h + 1

## Client: the send-through of every bundle that has arrived, in order, as it arrives (pace only; tests send when a
## turn runs). A "dl" switches my delay at its bundle, before that bundle's send.
func _pump_sends() -> void:
	if is_host or not pace or sim == null or stopped != "" or _await_snap:
		return
	while _bundles.has(_send_u):
		var b: Dictionary = _bundles[_send_u]
		if b.has("dl"):
			delay = int(b.dl)
		_send_through(_send_u + delay)
		_send_u += 1

## Host: the delay for bundle u, before its "j" (a joiner's first input turn uses it). Adaptive (pace only): the
## slowest player's trimmed round trip + DELAY_MARGIN_MS in turns, clamped DELAY_MIN..DELAY_MAX; a raise is at once,
## a drop is one turn after the need stayed lower for DELAY_DROP_HOLD turns (never while a player has too few samples).
func _pick_delay() -> void:
	var d := delay
	if _want_delay >= 0:
		d = _want_delay
		_want_delay = -1
		_low = 0
	elif adaptive and pace:
		var need := DELAY_MIN
		var unsure := false
		var remote := 0
		for s in roster:
			if s == me:
				continue
			remote += 1
			if (_rt.get(s, []) as Array).size() < RT_MIN_SAMPLES:
				unsure = true
			need = maxi(need, int(_rt_need.get(s, DELAY_MIN)))
		need = mini(need, DELAY_MAX)
		if need > d:
			d = need
			_low = 0
		elif need < d and (remote == 0 or not unsure):
			_low += 1
			if remote == 0 or _low >= DELAY_DROP_HOLD:
				d -= 1
				_low = 0
		else:
			_low = 0
		if not _joins.is_empty():
			d = maxi(d, DELAY_JOIN)
	delay = clampi(d, 1, DELAY_MAX if adaptive and pace else 99)

## Host: one round-trip sample for a remote player's input for turn u (now - when the bundle asking for it left).
func _rt_sample(slot: int, u: int) -> void:
	if not (adaptive and pace) or not _sent_at.has(u):
		return
	if u < int(roster[slot].get("from", 0)) + RT_SKIP_JOIN or u < int(_resync_at.get(slot, -RT_SKIP_RS)) + RT_SKIP_RS:
		return                                   # loading in, or reloading: not the link
	if u < _rt_quiet_until:
		return                                   # a round trip or a host hitch held every message
	var a: Array = _rt.get_or_add(slot, [])
	a.append(Time.get_ticks_msec() - int(_sent_at[u]))
	if a.size() > RT_KEEP:
		a.pop_front()
	var srt := a.duplicate()
	srt.sort()
	var top := srt.size() - 1 - (2 if srt.size() > 10 else 0)   # the two worst are dropped (one-off spikes)
	_rt_need[slot] = ceili((float(srt[top]) + DELAY_MARGIN_MS) * TURN_HZ / 1000.0)

func _rt_forget(slot: int) -> void:
	_rt.erase(slot)
	_rt_need.erase(slot)
	_late_at.erase(slot)

## Tests and tools: the delay for the next bundle (>= 1); with adaptive + pace the pick takes over again after it.
func host_set_delay(d: int) -> void:
	_want_delay = maxi(d, 1)

## My commands sent but not run yet, oldest first: [[turn, commands], ...]; the unsent outbox last, at next_in.
## View only (the own-hero prediction); the sim never reads it.
func my_pending() -> Array:
	var out: Array = []
	var ks := _mine.keys()
	ks.sort()
	for t in ks:
		if int(t) >= turn:
			out.append([int(t), _mine[t]])
	if not _outbox.is_empty():
		out.append([maxi(next_in, turn), _outbox])
	return out

## Turns between the next turn to run and my first unsent input (how far ahead my commands land).
func horizon() -> int:
	return maxi(next_in - turn, 0)

# --- Host ----------------------------------------------------------------------------------------------------------

## A client's input for turn u (host side; inputs arrive in order per client).
func host_input(slot: int, u: int, cmds: Array, bytes := 0) -> void:
	if not roster.has(slot):
		return                                   # from a player who already left
	if slot != me:                               # (net-fix A3: my own input is not checked)
		if u < 0 or u > turn + maxi(DELAY_MAX, delay) + INPUT_AHEAD:
			input_refused.emit(slot, "for turn %d while the host is at %d" % [u, turn])
			return
		cmds = _allowed(slot, cmds, bytes)
		var again: bool = _inputs.get(u, {}).has(slot) if u >= turn else u <= int(_late_at.get(slot, -1))
		if not again:
			_rt_sample(slot, u)                  # the first answer to a turn is the round trip
			if u < turn:
				_late_at[slot] = u
		elif cmds.is_empty():
			return                               # lane kept-fix: nothing new in it, so it costs nothing more
	if u < turn:
		# Late (the host ran u without it; the turn rule should make this impossible): history is never re-ordered and
		# nothing is dropped: its commands go in the next bundle built, so every machine runs them at the same turn.
		if not cmds.is_empty():
			(_late.get_or_add(slot, []) as Array).append_array(cmds)
			late_carried += 1
		return
	if not _inputs.has(u):
		_inputs[u] = {}
	var had = _inputs[u].get(slot)
	_inputs[u][slot] = cmds if had == null else (had as Array) + cmds   # never replaces what already came

## net-fix A3: the commands of one input that may go on: well-formed ones, as long as this player has credit. The credit
## fills by CMD_PER_TURN each turn up to CMD_BURST; what is over it is dropped, never kept for later. net-fix B7: so does
## a credit for the message's size (`bytes`, and BYTES_MSG); a message over it loses its commands, never its turn.
func _allowed(slot: int, cmds: Array, bytes := 0) -> Array:
	var b: Array = _cmd_credit.get(slot, [CMD_BURST, turn, BYTES_BURST])
	var credit := mini(CMD_BURST, int(b[0]) + maxi(0, turn - int(b[1])) * CMD_PER_TURN)
	var room := mini(BYTES_BURST, int(b[2]) + maxi(0, turn - int(b[1])) * BYTES_PER_TURN)
	if bytes + BYTES_MSG > room:
		_cmd_credit[slot] = [credit, turn, room]
		input_refused.emit(slot, "too many messages at once" if cmds.is_empty() else "%d KB of commands at once" % (bytes / 1024))
		return []
	var out: Array = []
	var over := 0
	var unfit := 0
	for c in cmds:
		if typeof(c) != TYPE_DICTIONARY or not (c.get("type") is String):
			continue                             # (a type that is no text would stop _build_bundle half way)
		if _unfit(c):
			unfit += 1
			continue
		if credit > 0:
			credit -= 1
			out.append(c)
		else:
			over += 1
	_cmd_credit[slot] = [credit, turn, room - bytes - BYTES_MSG]
	if over > 0:
		input_refused.emit(slot, "%d commands over the limit" % over)
	if unfit > 0:
		input_refused.emit(slot, "%d commands nested too deep or with a broken number" % unfit)
	return out

## A command a bundle could not carry to every machine: more than CMD_DEPTH_MAX dictionaries and lists inside each other
## (itself the first), or a number that is not finite anywhere in it (1e999 in a message). Level by level, no recursion.
static func _unfit(cmd: Dictionary) -> bool:
	var level: Array = [cmd]
	for i in CMD_DEPTH_MAX:
		var below: Array = []
		for e in level:
			for v in (e.values() if e is Dictionary else e):
				if v is Dictionary or v is Array:
					below.append(v)
				elif v is float and not is_finite(v):
					return true
		if below.is_empty():
			return false
		level = below
	return true

## A joiner (validated by the session) playing colony `pid`. It is listed in the next bundle ("j") with its SYS
## command: player_join for a new colony (pid -1 = the next free one; tests pass no civ name), player_online for a
## colony coming back. Its input is required from that turn + 1 + delay (it starts at the turn after the bundle, which
## states the delay again, and sends its first input then). Returns the pid.
func host_add_player(slot: int, name: String, pid := -1, civ := "") -> int:
	var is_new := pid < 0 or pid >= host_next_pid()
	if pid < 0:
		pid = host_next_pid()
	if is_new:
		_next_pid = pid + 1
	_sys.append(Commands.player_join(0, pid, name, civ, pid % 6, true) if is_new else Commands.player_online(0, pid))
	_joins.append({"slot": slot, "name": name, "pid": pid, "new": is_new})
	return pid

## The pid the next new colony gets (a landed colony's pid is never reused; a promised colony counts before it lands;
## a colony that found no place to land gives its pid to the one behind it: _landing_failed).
func host_next_pid() -> int:
	return maxi(sim.next_pid() if sim != null else 1, _next_pid)   # JOINSPREAD: colonies on their way count too

## A connection is gone. Its colony stays, offline: a join still waiting for its turn lands offline (the colony was
## promised when the welcome went out), a rostered player goes offline in the next bundle.
func host_remove_player(slot: int) -> void:
	for i in range(_joins.size() - 1, -1, -1):
		if int(_joins[i].slot) == slot:
			if int(_joins[i].pid) >= 0:
				_sys.append(Commands.player_offline(0, int(_joins[i].pid)))
			_joins.remove_at(i)              # left before its turn came: never listed
	_resyncs.erase(slot)                     # a slot may come back as someone else: no reloads carried over
	_resync_at.erase(slot)                   # (net-fix C4: _resync_log stays: it is the colony's, a rejoin is no fresh start)
	_rt_forget(slot)
	_late.erase(slot)
	_wait.erase(slot)
	_cmd_credit.erase(slot)
	if roster.has(slot):
		if pid_of_slot(slot) >= 0:               # (-1: a server's own slot, or a colony that found no place to land)
			_sys.append(Commands.player_offline(0, pid_of_slot(slot)))
		roster.erase(slot)
		_leaves.append(slot)

## Host: a command for the host's own list in the next bundle (SYS roster commands; WORLD changes the host makes as
## admin or after the players agreed). It runs before the players' commands, with by = -1.
func host_sys(cmd: Dictionary) -> void:
	_sys.append(cmd.duplicate(true))

## Players the next turn is waiting for (host).
func missing() -> Array:
	var out: Array = []
	for s in roster:
		if turn >= int(roster[s].from) and not (_inputs.has(turn) and _inputs[turn].has(s)):
			out.append(s)
	return out

func _host_ready() -> bool:
	return missing().is_empty()

func _build_bundle() -> String:
	var u := turn
	var b := {"u": u}
	_pick_delay()
	if delay != _dl_said or _dl_again:
		b["dl"] = delay                          # every machine sends through u + delay from this bundle on
		_dl_said = delay
		_dl_again = false
	_sent_at.erase(u - 120)
	var got: Dictionary = _inputs.get(u, {})
	var c: Array = []
	var slots := got.keys()
	for e in [_late, _wait]:
		for s in e:
			if not slots.has(s):
				slots.append(s)
	slots.sort()
	var sys: Array = _sys
	_sys = []
	for s in slots:
		if not roster.has(s):
			continue
		var keep: Array = []
		var cmds_in: Array = got.get(s, [])
		if _late.has(s):
			cmds_in = (_late[s] as Array) + cmds_in      # carried late commands first (they were meant earlier)
		var weighed := _wait.has(s)          # only behind orders that wait: an ordinary turn measures nothing
		if weighed:
			cmds_in = (_wait[s] as Array) + _weigh(cmds_in)
			_wait.erase(s)
		var spent := 0
		var written := 0
		for i in cmds_in.size():
			var cmd = cmds_in[i][0] if weighed else cmds_in[i]
			if typeof(cmd) != TYPE_DICTIONARY:
				continue
			if s != me:
				var cost: int = cmds_in[i][1] if weighed else cost_of(cmd)
				var size: int = cmds_in[i][2] if weighed else 0
				if _turn_full(spent, written, cost, size):
					_hold_back(s, cmds_in.slice(i) if weighed else _weigh(cmds_in.slice(i)))
					break
				spent += cost
				written += size
			var scope := Commands.scope_of(String(cmd.get("type", "")))
			if scope == Commands.PLAYER:
				var t := String(cmd.get("type", ""))
				if _malformed(cmd):   # rel-fix-net 2: never sent on, and its sender is told
					letter_dropped.emit(pid_of_slot(s), "bad")
					continue
				if t == "letter" or t == "letter_read" or t == "deal" or t == "diplo":   # the host's gates (below)
					var ok := _gate(t, pid_of_slot(s), cmd, u)
					if not ok.is_empty():
						keep.append(ok)
				elif t == "pact" and String(cmd.get("op", "")) == "offer" and deal_bar.is_valid() and bool(deal_bar.call(int(cmd.get("to", -1)))):
					letter_dropped.emit(pid_of_slot(s), "banned")   # he never comes back to answer it
				else:
					keep.append(cmd)
			elif scope == Commands.WORLD:
				if s == me or _at_once(cmd):
					sys.append(cmd)          # the host's own (admin), or one anyone may make: resume, slow down
				elif _malformed(cmd):        # v030-last: nobody is asked about a broken cheat
					letter_dropped.emit(pid_of_slot(s), "bad")
				else:
					request.emit(s, pid_of_slot(s), cmd)
			# SYS or unknown from a player: dropped (only the host writes the roster)
		if not keep.is_empty():
			c.append([s, keep])
	if not sys.is_empty():
		b["sys"] = sys
	if not c.is_empty():
		b["c"] = c
	if not _joins.is_empty():
		var j: Array = []
		for e in _joins:
			j.append({"slot": e.slot, "name": e.name, "from": u + 1 + delay, "pid": e.pid})
		b["j"] = j
		_joins.clear()
		_dl_again = true                         # the joiner starts at the next bundle: it states the delay again
	if not _leaves.is_empty():
		b["l"] = _leaves.duplicate()
		_leaves.clear()
	if not _resyncs.is_empty():
		var rs: Array = []
		for s in _resyncs:
			if roster.has(s) and s != me:
				rs.append(s)
				_resync_at[s] = u
				_rt_forget(s)
				(_resync_log.get_or_add(pid_of_slot(s), []) as Array).append(u)
		_resyncs.clear()
		if not rs.is_empty():
			b["rs"] = rs
	if not _host_hash.is_empty():
		b["hh"] = _host_hash
		_host_hash = []
	if b.has("j") or b.has("rs"):
		_rt_quiet_until = maxi(_rt_quiet_until, u + delay + RT_SKIP_TRIP)   # every machine stalls for the reload
	_inputs.erase(u)
	_late.clear()
	return JSON.stringify(b)

## What this order may cost every machine (COST_PER_TURN). Any field may be of any type here.
static func cost_of(cmd: Dictionary) -> int:
	var ty := String(cmd.get("type", ""))
	match ty:
		"unload_at", "return_to_base":      # without a way of its own the simulation plans one
			var pts = cmd.get("pts")
			return COST_ROUTE if pts is Array and not pts.is_empty() else COST_PER_TURN
		"trade":
			return COST_ROUTE if cmd.get("op") is String and cmd["op"] == "route" else COST_OTHER
		"cit_zone":
			return _zone_cost(cmd)
	return int(COST.get(ty, COST_OTHER))

## A land use box: a little for each row and for each tile, always above what it took. A small box costs 2, the colony 49.
static func _zone_cost(cmd: Dictionary) -> int:
	var rows := _side(cmd.get("y0", 0), cmd.get("y1", 0))
	return COST_OTHER + rows / 16 + rows * _side(cmd.get("x0", 0), cmd.get("x1", 0)) / 420

## Tiles from a to b, at most ZONE_SIDE. What is no number counts as the whole side.
static func _side(a, b) -> int:
	if not (a is int or a is float) or not (b is int or b is float):
		return ZONE_SIDE
	return int(minf(absf(float(b) - float(a)) + 1.0, ZONE_SIDE))

## Whether an order must wait for the next turn. The first one of a turn always goes.
static func _turn_full(spent: int, written: int, cost: int, size: int) -> bool:
	return spent > 0 and (spent + cost > COST_PER_TURN or written + size > BYTES_BURST)

## Orders with their price and their size as the bundle writes them: [command, cost, bytes] each.
static func _weigh(cmds: Array) -> Array:
	var out: Array = []
	for cmd in cmds:
		if typeof(cmd) == TYPE_DICTIONARY:
			out.append([cmd, cost_of(cmd), JSON.stringify(cmd).to_utf8_buffer().size()])
	return out

## These orders of a player (_weigh) wait for the next turn, in their order: as many as are out within WAIT_TURNS, and
## at most BYTES_WAIT and CMD_BURST of them. The rest is dropped, and the player is told.
func _hold_back(slot: int, pile: Array) -> void:
	var turns := 1
	var spent := 0
	var written := 0
	var bytes := 0
	var n := 0
	for e in pile:
		if _turn_full(spent, written, e[1], e[2]):
			turns += 1
			spent = 0
			written = 0
		spent += e[1]
		written += e[2]
		bytes += e[2]
		if turns > WAIT_TURNS or bytes > BYTES_WAIT or n >= CMD_BURST:
			break
		n += 1
	if n < pile.size():
		input_refused.emit(slot, "%d commands more than may wait" % (pile.size() - n))
		letter_dropped.emit(pid_of_slot(slot), "many")
		pile.resize(n)
	if n > 0:
		_wait[slot] = pile

# --- Letters gate (lane letters-net, net/MP_CONTRACT.md "Letters and couriers") ------------------------------------
## The host checks every "letter" / "letter_read" command BEFORE it enters a bundle, so every machine runs the same
## stream (a dropped command never reaches anyone's sim). Runs wherever the lockstep host runs: a player's host, or
## the headless friends server (session.server). Malformed commands and text over LETTER_CHARS characters or
## LETTER_BYTES UTF-8 bytes are dropped silently (the game's own UI never sends them); the rest are rebuilt with only
## the known keys and the text cleaned (Letters.clean; the sim cleans again). Rate limit per colony (pid, so a
## reconnect does not refill it), counted in turns (TURN_HZ per second): LETTER_BURST letters at once, then one per
## LETTER_EVERY turns (10 s). Over the limit: dropped, and letter_dropped(pid, "slow") tells the session, which shows
## the sender a "slow" line. letter_read is only validated (at most Letters.KEEP ids).
## Route (lane letters-net, route3): every letter carries "route", the sender's planned road (CourierRoute.encode:
## 1..LETTER_ROUTE chars '0'-'7'); letter_ok drops a missing or misshapen one silently. AFTER the credit is consumed
## (so the rate limit caps host time: worst ~1.5 ms for a hand-built 4096-step route, real ones 0.1-0.35 ms), the gate
## runs CourierRoute.land_ok on the host's map from the sender's home; a road through water or a building drops the
## letter and letter_dropped(pid, "route") tells the session. letter_gate only runs inside _build_bundle, which only
## the host (a player's host or the headless server) calls; sim is null there only in tests (no land check then).
## Size caps (route3): text <= LETTER_BYTES (1120 B UTF-8), route <= LETTER_ROUTE (4096 B, ASCII only). One max letter
## (280 four-byte chars, 20 iron_ore, to 4095, by 5, a 4096-char route) is ~5.3 KB as JSON; the rate limit lets at most
## LETTER_BURST (3) per colony into one bundle, so 6 colonies x 3 = 18 max letters make a ~96 KB bundle (3 letters =
## ~16 KB): under Session.MAX_BUFFERED (256 KiB, a send hold, not a cap) and Session.WS_BUFFER (1 MiB, the socket's
## in/out buffer = the real per-message limit). A client's "in" message carries only its own letters (the gate runs on
## the host after it arrives), also bounded by WS_BUFFER. Snapshots are cut into Session.CHUNK parts; bundles are not.
## tests/test_letters_net.gd measures these numbers.

signal letter_dropped(pid: int, why: String)   # host: a letter was dropped: "slow" (rate limit) or "route" (land_ok); a deal: also "banned", "asleep"

const Letters = preload("res://sim/letters.gd")
const LETTER_BURST := 3                  # letters a colony may send at once...
const LETTER_EVERY := TURN_HZ * 10       # ...then one per 300 turns = 10 s
const LETTER_CHARS := 280                # == Letters.MAX_TEXT
const LETTER_BYTES := 1120               # 280 characters of 4-byte UTF-8 (the text only)
const CourierRoute = preload("res://sim/courier_route.gd")
const LETTER_ROUTE := 4096               # route chars (== bytes: '0'-'7' only) == CourierRoute.MAX_STEPS (tests check)
const LETTER_KEYS := ["type", "tick", "to", "text", "res", "n", "route", "mode", "pts"]
## v0.2.3 letters by vessel (lane v023-wire, sim/letters.gd header): optional "mode" (DT.M_FOOT 0 / M_BARGE 1 / M_SHIP 2 /
## M_PLANE 3) and "pts" (the client-planned water polyline, [[x, y], ...], sender's berth first). pts is capped at
## LETTER_PTS points = WaterRoute.MAX_PTS (the transport refuses a longer route anyway), which keeps a max bundle under
## WS_BUFFER: one 1024-point polyline is ~13 KB of JSON, so 18 max vessel letters are ~0.35 MB.
const LETTER_MODE_MAX := 3               # DT.M_PLANE
const LETTER_PTS := 1024                 # == WaterRoute.MAX_PTS (tests check)

var _letter_credit := {}                  # host: pid -> [credit in turns (cap LETTER_BURST * LETTER_EVERY), turn]

## lane letters-net, civs-b1 (deal), civs-c1 (diplo): the gate for one command that may send a courier.
## SPACE: the gates know no "body": it comes off here, the gate checks that planet's map and deals, and it goes back on.
## A sleeping planet has no map to look at: its roads are checked on every machine when it wakes (sim/space/rest.gd).
func _gate(t: String, pid: int, cmd: Dictionary, u: int) -> Dictionary:
	var on = sim
	var body := 0
	if cmd.has("body"):
		body = Flights.whole(cmd["body"])
		if uni == null or not (uni.bodies.has(body) or uni.naps.has(body)):
			return {}
		on = uni.bodies.get(body)
		cmd = cmd.duplicate()
		cmd.erase("body")
	if t == "deal" and body != 0 and on == null and cmd.get("op") is String and cmd.op in ["counter", "accept"]:
		letter_dropped.emit(pid, "asleep")   # (nobody can look up here whose deal it is, so a ban could not stop it)
		return {}
	var ok := {}
	match t:
		"deal": ok = deal_gate(pid, cmd, u, on)
		"diplo": ok = diplo_gate(pid, cmd, u, on)
		_: ok = letter_gate(pid, cmd, u, on)
	if body != 0 and not ok.is_empty():
		ok["body"] = body
	return ok

## The command to put in the bundle (a clean copy), or {} = drop it. u = the turn being built (the rate clock).
## on = the planet it is for (home's Sim; null = none to look at: no land check).
func letter_gate(pid: int, cmd: Dictionary, u: int, on = sim) -> Dictionary:
	if pid < 0:
		return {}
	if String(cmd.get("type", "")) == "letter_read":
		var ids = cmd.get("ids")
		if not (ids is Array) or (ids as Array).size() > Letters.KEEP:
			return {}
		var out: Array = []
		for i in ids:
			if not _whole(i) or int(i) < 0:
				return {}
			out.append(int(i))
		return {"type": "letter_read", "tick": int(cmd.get("tick", 0)) if _whole(cmd.get("tick")) else 0, "ids": out}
	var ok := letter_ok(cmd)
	if ok.is_empty():
		return {}
	return _letter_pass(pid, ok, u, on)

## The rate limit and the land check for one command that sends a courier (a letter; civs-b1: a deal).
func _letter_pass(pid: int, ok: Dictionary, u: int, on = sim) -> Dictionary:
	var full := LETTER_BURST * LETTER_EVERY
	var b: Array = _letter_credit.get(pid, [full, u])
	var credit := mini(full, int(b[0]) + maxi(0, u - int(b[1])))
	if credit < LETTER_EVERY:
		_letter_credit[pid] = [credit, u]
		letter_dropped.emit(pid, "slow")
		return {}
	_letter_credit[pid] = [credit - LETTER_EVERY, u]
	# Land check after the credit is spent, so a bad route still costs credit and the rate limit caps host time.
	# v0.2.3: a vessel letter may come without a route (no foot fallback then); a route that is there is checked.
	if ok.has("route") and on != null and pid < on.players.size() and on.players[pid].colony != null:
		var home: Vector2i = on.players[pid].colony.home
		if CourierRoute.land_ok(on.world, home, String(ok.get("route", ""))) != "":
			letter_dropped.emit(pid, "route")
			return {}
	return ok

## A well-formed letter command as a clean copy, or {} (wrong types, unknown keys, text too long, gift out of range,
## a route that is not 1..LETTER_ROUTE chars '0'-'7', empty cleaned text without a gift). Gift-only letters (empty
## text, n > 0 of a GIFTABLE res) pass: the UI shows them as "A gift from X".
static func letter_ok(cmd: Dictionary) -> Dictionary:
	for k in cmd:
		if not (k in LETTER_KEYS) and k != "by":
			return {}
	var to = cmd.get("to")
	var text = cmd.get("text")
	var res = cmd.get("res", "")
	var n = cmd.get("n", 0)
	var route = cmd.get("route")
	# v0.2.3 mode: absent or 0 = foot (the route is required and the cleaned dict is the old one, byte for byte);
	# 1..3 = barge / ship / plane: the route is optional (the sim's foot fallback), pts optional (planes ignore it).
	var mode = cmd.get("mode", 0)
	if not _whole(mode) or int(mode) < 0 or int(mode) > LETTER_MODE_MAX:
		return {}
	var md := int(mode)
	var pts: Array = []
	if cmd.has("pts"):
		if md == 0:
			return {}
		pts = _pts_clean(cmd.get("pts"))
		if pts.is_empty():
			return {}
	if md != 0 and route is String and (route as String) == "":
		route = null   # Commands.letter's default "" on a vessel letter = no foot fallback route (not a bad shape)
	if (md == 0 or route != null) and not _route_shape(route):
		return {}
	if not _whole(to) or int(to) < 0 or int(to) > 4095 or not (text is String) or not (res is String) or not _whole(n):
		return {}
	if (text as String).length() > LETTER_CHARS or (text as String).to_utf8_buffer().size() > LETTER_BYTES:
		return {}
	if int(n) < 0 or int(n) > Letters.gift_cap(md) or (res == "" and int(n) != 0) \
			or (res != "" and not (res in Commands.GIFTABLE)):
		return {}
	var t := Letters.clean(text)
	var has_gift: bool = res != "" and int(n) > 0
	if t == "" and not has_gift:
		return {}   # nothing to carry
	var out := {"type": "letter", "tick": int(cmd.get("tick", 0)) if _whole(cmd.get("tick")) else 0, "to": int(to),
		"text": t, "res": res, "n": int(n)}
	if route != null:
		out["route"] = String(route)
	if md != 0:   # optional keys only on a vessel letter (a foot letter's bundle bytes are unchanged)
		out["mode"] = md
		if not pts.is_empty():
			out["pts"] = pts
	return out

## A vessel letter's pts as a clean [[x, y], ...] (whole numbers; Vector2i points from a local command accepted), or
## [] when the shape is wrong: not an Array, fewer than 2 or more than LETTER_PTS points, a point that is not a pair.
## The sim checks the geometry (berths at both ends, the water route) with the transport.
static func _pts_clean(raw) -> Array:
	if not (raw is Array):
		return []
	var a: Array = raw
	if a.size() < 2 or a.size() > LETTER_PTS:
		return []
	var out: Array = []
	for p in a:
		if p is Vector2i:
			out.append([int(p.x), int(p.y)])
			continue
		if not (p is Array) or (p as Array).size() != 2 or not _whole(p[0]) or not _whole(p[1]):
			return []
		out.append([int(p[0]), int(p[1])])
	return out

## A route's shape only: a String of 1..LETTER_ROUTE chars, each '0'-'7' (CourierRoute.encode's alphabet).
static func _route_shape(r) -> bool:
	if not (r is String):
		return false
	var rs: String = r
	var m: int = rs.length()
	if m < 1 or m > LETTER_ROUTE:
		return false
	for i in m:
		var c: int = rs.unicode_at(i)
		if c < 48 or c > 55:
			return false
	return true

static func _whole(v) -> bool:
	if v is int:
		return true
	return v is float and is_finite(v) and v == floorf(v) and absf(v) < 1e9

## civs-b1 (MP_CONTRACT "Deals"): the host's check of a "deal" command: a clean copy, or {} = drop it. offer, counter and
## accept may send a courier, so they spend a letter credit and pass the letters' land check; decline and withdraw send
## nothing and pass free. deal_bar (Session: is this pid banned?) stops a deal with a banned player: only the host knows.
const Deals = preload("res://sim/deals.gd")
var deal_bar := Callable()

func deal_gate(pid: int, cmd: Dictionary, u: int, on = sim) -> Dictionary:
	if pid < 0:
		return {}
	var ok := Deals.read(cmd)
	if ok.is_empty():
		return {}
	ok["tick"] = int(cmd.get("tick", 0)) if _whole(cmd.get("tick", 0)) else 0
	var op := String(ok.op)
	if op == "decline" or op == "withdraw":
		return ok
	if (ok.pts as Array).size() > LETTER_PTS or (String(ok.route) != "" and not _route_shape(ok.route)):
		return {}
	var other := int(ok.get("to", -1))
	if op != "offer" and on != null and on.deals != null:
		other = int(on.deals.theirs(on.deals.deal(int(ok.id)), pid).get("pid", -1))
	if other >= 0 and deal_bar.is_valid() and bool(deal_bar.call(other)):
		letter_dropped.emit(pid, "banned")
		return {}
	if String(ok.route) == "":
		ok.erase("route")   # nothing for the land check
	return _letter_pass(pid, ok, u, on)

## Host gate for a client's "diplo" command (civs-c1): rebuilt from its known keys; offers and counters spend a letter
## credit (the same bucket), answers pass free.
const Diplo = preload("res://sim/civs/diplo.gd")

## Is a field of this command missing, of the wrong type or out of range? (rel-fix-net 2; the sim asks the same again)
const CmdCheck = preload("res://sim/cmd_check.gd")

static func _malformed(cmd: Dictionary) -> bool:
	match String(cmd.get("type", "")):
		"deal":
			return Deals.read(cmd).is_empty()
		"diplo":
			return Diplo.read(cmd).is_empty()
	return CmdCheck.refusal(cmd) != ""

func diplo_gate(pid: int, cmd: Dictionary, u: int, on = sim) -> Dictionary:
	if pid < 0:
		return {}
	var ok := Diplo.read(cmd)
	if ok.is_empty():
		return {}
	ok["tick"] = int(cmd.get("tick", 0)) if _whole(cmd.get("tick", 0)) else 0
	return _letter_pass(pid, ok, u, on) if ok.op == "offer" or ok.op == "counter" else ok

## A client's WORLD command anyone may make at once (plan section 6): resume, and slowing down.
func _at_once(cmd: Dictionary) -> bool:
	match String(cmd.get("type", "")):
		"pause":
			var on = cmd.get("on", false)
			return on is bool and not on
		"speed":
			var v = cmd.get("value", 1)
			return sim != null and _whole(v) and int(v) <= int(sim.speed)
	return false

## A client's checkpoint hash (host side).
func host_hash(slot: int, u: int, h: int, tick: int) -> void:
	if stopped != "" or not _hashes.has(u) or _stale(slot, u):
		return
	if int(_hashes[u]) != h:
		_desync(u, tick, int(_hashes[u]), h, slot)
		want_parts.emit(slot, u)

## Host: a hash or report from this player about turn u predates a reload of its world (already being healed).
func _stale(slot: int, u: int) -> bool:
	return _resyncs.has(slot) or u <= int(_resync_at.get(slot, -1))

## Host: this player's world differs from mine (checkpoint u, -1 = unknown). Every machine re-loads its world at the
## next bundle, as for a join, and this player loads MINE instead of its own: the desync heals without a rejoin and
## nobody else stops. false = it already desynced RESYNC_MAX times within RESYNC_SPAN turns (a reload does not fix
## that bug): resync_refused, and the session drops the player (they can rejoin).
func host_resync(slot: int, u := -1) -> bool:
	if not is_host or slot == me or not roster.has(slot):
		return false
	if _resyncs.has(slot) or (u >= 0 and _stale(slot, u)):
		return true
	var pid := pid_of_slot(slot)
	var recent: Array = []
	for t in _resync_log.get(pid, []):
		if turn - int(t) < RESYNC_SPAN:
			recent.append(t)
	_resync_log[pid] = recent
	if recent.size() >= RESYNC_MAX:
		resync_refused.emit(slot, "Your world keeps falling out of step with the host's. Rejoin to load it again.")
		return false
	_resyncs.append(slot)
	return true

# --- Client --------------------------------------------------------------------------------------------------------

func client_bundle(b: Dictionary) -> void:
	var u := int(b.get("u", -1))
	if u >= turn:
		_bundles[u] = b
		_pump_sends()                            # my inputs leave as the bundle asking for them arrives

func buffered() -> int:
	var n := 0
	while _bundles.has(turn + n):
		n += 1
	return n

# --- Running turns -------------------------------------------------------------------------------------------------

## Per frame. Returns the render interpolation alpha. Runs as many turns as the clock (and inputs) allow.
func advance(delta: float) -> float:
	if stopped != "" or sim == null:
		return 1.0
	if is_host and adaptive and pace:
		var now := Time.get_ticks_msec()
		if _adv_ms > 0 and now - _adv_ms > 100:
			_rt_quiet_until = maxi(_rt_quiet_until, next_in + 15)   # my frame hitched: inputs waited on me, not the link
		_adv_ms = now
	if _rj != null:                              # the world is being loaded again: the turns hold, the screen goes on
		_acc = minf(_acc + delta, TURN_DT)
		last_stall_ms = 0
		_rt_quiet_until = maxi(_rt_quiet_until, next_in + 15)
		_rj_run()
		return clampf(_acc / TURN_DT, 0.0, 1.0)
	_acc = minf(_acc + delta, TURN_DT * 4)       # never bank more than a few turns: a stall must not end in a burst
	var ran := 0
	while ran < turns_per_advance and stopped == "":
		if not ready():
			if last_stall_ms == 0:
				last_stall_ms = Time.get_ticks_msec()
			break
		var behind := buffered() if not is_host else 1
		if pace and _acc < TURN_DT and behind <= CATCH_UP:
			break
		run_next()
		_acc = maxf(_acc - TURN_DT, 0.0)
		ran += 1
	return clampf(_acc / TURN_DT, 0.0, 1.0)

## The next turn can run now (host: every needed input is in; client: its bundle arrived).
func ready() -> bool:
	return stopped == "" and not _await_snap and _rj == null and sim != null and (_host_ready() if is_host else _bundles.has(turn))

## Milliseconds the next turn has been waiting (0 = not waiting).
func stall_ms() -> int:
	return 0 if last_stall_ms == 0 else Time.get_ticks_msec() - last_stall_ms

## Runs exactly one turn (its bundle must be ready).
func run_next() -> void:
	last_stall_ms = 0
	var b: Dictionary
	if is_host:
		var text := _build_bundle()
		_emit_ms = Time.get_ticks_msec()
		bundle_out.emit(text)
		b = JSON.parse_string(text)              # the host runs what it sent, exactly as the clients parse it
	else:
		b = _bundles[turn]
		_bundles.erase(turn)
	var u := turn
	_run_bundle(b)
	var lf: Array = sim.take_join_failed() if sim.has_method("take_join_failed") else []
	turn = u + 1
	turns_run += 1
	if b.has("j") or b.has("l"):
		for e in b.get("j", []):
			roster[int(e.slot)] = {"name": String(e.name), "from": int(e.from), "pid": int(e.get("pid", int(e.slot)))}
		for s in b.get("l", []):
			roster.erase(int(s))
	for f in lf:                                 # fix13 #3: after this turn's joiners are listed (they may be behind it)
		_landing_failed(int(f))
	# Joiners, and players whose world fell out of step ("rs"), start from the host's world after this turn: every
	# machine re-loads its own world here; a client listed in "rs" waits for the host's instead.
	var rt: Array = []
	for e in b.get("j", []):
		rt.append(int(e.slot))
	var rs: Array = []
	for s in b.get("rs", []):
		rs.append(int(s))
	rt.append_array(rs)
	var reload_mine := not is_host and rs.has(me)
	if reload_mine:
		_await_snap = true
	elif not rt.is_empty():
		if spread and pace:
			_rj_start(rt, rs, b, u)
			return                               # (advance ends this turn once the world is loaded: _rj_run)
		_round_trip(rt)
		_round_trip_said(rs)
	_end_turn(b, u, reload_mine)

func _round_trip_said(rs: Array) -> void:
	if is_host and not rs.is_empty() and stopped == "":
		resyncs += rs.size()
		resynced.emit({"turn": turn, "slots": rs})

## The rest of turn u after any reload: my next inputs leave, the turn's hashes are taken.
func _end_turn(b: Dictionary, u: int, reload_mine: bool) -> void:
	# My inputs through u + delay (the host keeps its own; a client with pace sent them when bundle u arrived).
	_mine.erase(u)
	if is_host:
		_send_through(u + delay)
	elif _send_u <= u:
		if b.has("dl"):
			delay = int(b.dl)
		_send_through(u + delay)
		_send_u = u + 1
	if reload_mine:
		if _snap_ready != null:
			_apply_snap()
		return                                   # my world is replaced: nothing of it to hash
	# This turn's slice + pulse; every HASH_EVERY turns the window's checkpoint (a joiner skips its partial window).
	_record(u)
	if u % HASH_EVERY == HASH_EVERY - 1 and _recs.has(u - HASH_EVERY + 1):
		var h := _window_hash(u)
		_hashes[u] = h
		_hashes.erase(u - HASH_EVERY * KEEP_HASHES)
		checkpoint.emit(u, sim.tick, h)
		if is_host:
			_host_hash = [u, h, sim.tick]
		else:
			to_host.emit({"t": "hash", "u": u, "h": h, "tick": sim.tick})
	if not is_host and b.has("hh"):
		var hu := int(b.hh[0])
		if _hashes.has(hu) and int(_hashes[hu]) != int(b.hh[1]):
			_desync(hu, int(b.hh[2]), int(_hashes[hu]), int(b.hh[1]), 0)

## fix13 #3 (net/MP_CONTRACT.md "A landing that fails"): colony f found no place to land in the turn just run; the
## sim moved every colony behind it up one pid. Every machine moves its roster the same way at the same turn: the slot
## that was to play f gets pid -1 (its commands are dropped: _run_bundle), every pid above f goes down one (only
## colonies still on their way are above f: f == players.size() when it failed). The host also moves what it has
## promised but not yet sent (_next_pid, waiting joins, roster commands), so the next new colony gets the next free pid.
func _landing_failed(f: int) -> void:
	var who := -1
	for s in roster:
		var p := int(roster[s].pid)
		if p == f:
			roster[s]["pid"] = -1
			who = int(s)
		elif p > f:
			roster[s]["pid"] = p - 1
	if is_host:
		if _next_pid > f:
			_next_pid -= 1
		var moved := {}
		for p in _resync_log:                    # (net-fix C4)
			if int(p) != f:
				moved[int(p) - 1 if int(p) > f else int(p)] = _resync_log[p]
		_resync_log = moved
		# Anything still waiting that names f itself (it went offline, or came back, before the turn its search failed)
		# is dropped: f is now the pid of the colony behind it. The session refuses a waiting joiner of f (by its pid).
		for i in range(_joins.size() - 1, -1, -1):
			var e: Dictionary = _joins[i]
			if int(e.pid) == f:
				_joins.remove_at(i)
			elif int(e.pid) > f:
				e["pid"] = int(e.pid) - 1
		for i in range(_sys.size() - 1, -1, -1):
			var c: Dictionary = _sys[i]
			var t := String(c.get("type", ""))
			if t == "player_join" or t == "player_online" or t == "player_offline" or t == "player_banned":
				var p := int(c.get("pid", -1))
				if p == f:
					_sys.remove_at(i)
				elif p > f:
					c["pid"] = p - 1
	landing_failed.emit(f, who)

func _run_bundle(b: Dictionary) -> void:
	for cmd in b.get("sys", []):
		cmd["tick"] = sim.tick
		cmd["by"] = -1
		uni.enqueue_net(cmd)
	for e in b.get("c", []):
		var slot := int(e[0])
		var pid := pid_of_slot(slot)
		if pid < 0:
			continue
		ran_cmds[slot] = int(ran_cmds.get(slot, 0)) + (e[1] as Array).size()
		for cmd in e[1]:
			cmd["tick"] = sim.tick
			cmd["by"] = pid
			uni.enqueue_net(cmd)
	uni.apply_due()
	if sim.paused:
		return
	for i in sim.speed:
		uni.step()
		if sim.paused:
			break                                # paused mid-turn

## Client: the host's world for my "rs" bundle (the session loaded it). It replaces mine once I have run that bundle.
func client_snap(p_sim, first_turn: int, p_roster: Dictionary) -> void:
	_snap_ready = [p_sim, first_turn, p_roster]
	if _await_snap:
		_apply_snap()

## Client: waiting for the host's world (my "rs" bundle ran; the turns hold).
func awaiting_world() -> bool:
	return _await_snap

func _apply_snap() -> void:
	var p_sim = _snap_ready[0]
	var first_turn: int = _snap_ready[1]
	var p_roster: Dictionary = _snap_ready[2]
	_snap_ready = null
	_await_snap = false
	if first_turn != turn:
		_stop("Could not reload the host's world (it is turn %d, mine is %d)." % [first_turn, turn])
		return
	if sim != null:
		uni.set_net_out(null)
	_set_roster(p_roster)
	_attach(p_sim)
	_recs.clear()                                # my old records describe the old world: the next full window hashes
	_hashes.clear()
	for k in _bundles.keys():
		if int(k) < turn:
			_bundles.erase(k)
	out_of_step = ""
	resyncs += 1
	reloaded.emit(sim)
	resynced.emit({"turn": turn, "count": resyncs})
	_pump_sends()                                # bundles that arrived while I waited for the host's world

## After a join or a resync: every machine re-loads its own state from JSON at the same turn; the host sends its
## text on to these slots.
func _round_trip(slots: Array) -> void:
	var text := SaveSystem.to_json(uni, settings_version)
	var u2 = Universe.new()
	var err := SaveSystem.from_json(text, u2)
	if err != "":
		_stop("Could not reload the world for a new player: " + err)
		return
	uni.set_net_out(null)
	_attach(u2)
	reloaded.emit(sim)
	if is_host:
		snapshot_out.emit(slots, turn, text)

# --- The same round trip over several frames (lane join-hitch) -------------------------------------------------------
## With `spread` the game does not stand still for it: this frame copies the world (nothing changes it while the turns
## hold), a thread writes the copy as text and reads that text back, and the next frames load it part by part
## (Universe.load_step, on the main thread, the order from_dict has). Same data, same way, same turn as _round_trip.

## Everything a frame does before the thread starts. The save's text is SaveSystem.to_json's: same dictionary.
func _rj_start(slots: Array, rs: Array, b: Dictionary, u: int) -> void:
	var box := {"save": SaveSystem.to_save_copy(uni, settings_version), "pack": is_host}
	_rj = {"slots": slots, "rs": rs, "b": b, "u": u, "box": box, "t0": Time.get_ticks_msec(), "sim": null, "ds": {}, "i": 0}
	var th := Thread.new()
	if th.start(_rj_text.bind(box)) == OK:
		_rj["th"] = th
	else:
		_rj_text(box)                            # no thread to be had: here, now

## On the thread: only `box` is touched. The host's packed text for the joiners is made here too.
static func _rj_text(box: Dictionary) -> void:
	var text := SaveSystem.to_text(box.save)
	box.erase("save")
	box["text"] = text
	if box.pack:
		var raw := text.to_utf8_buffer()
		box["raw"] = raw.size()
		box["z"] = raw.compress(FileAccess.COMPRESSION_ZSTD)
	box["parsed"] = JSON.parse_string(text)

## One frame of it: at least one part, more while they fit in step_ms.
func _rj_run() -> void:
	var t0 := Time.get_ticks_msec()
	if _rj.has("th"):
		if _rj.th.is_alive():
			return
		_rj.th.wait_to_finish()
		_rj.erase("th")
	if _rj.sim == null:
		var got: Array = SaveSystem.unpack(_rj.box.get("parsed"))
		_rj.box.erase("parsed")
		if got[0] != "":
			_rj = null
			_stop("Could not reload the world for a new player: " + String(got[0]))
			return
		_rj.ds = got[1]
		_rj.sim = Universe.new()
	if _rj.i >= 0:
		while _rj.i >= 0:
			_rj.i = _rj.i + 1 if _rj.sim.load_step(_rj.ds, _rj.i) else -1
			if Time.get_ticks_msec() - t0 >= step_ms:
				break
		return                                   # (the view gets a frame of its own)
	var j: Dictionary = _rj
	_rj = null
	uni.set_net_out(null)
	_attach(j.sim)
	hold_ms = Time.get_ticks_msec() - int(j.t0)
	reloaded.emit(sim)
	if is_host and stopped == "":
		packed = [j.box.raw, j.box.z]
		snapshot_out.emit(j.slots, turn, j.box.text)
		packed = []
	_round_trip_said(j.rs)
	_end_turn(j.b, j.u, false)

## The world is being loaded again, over some frames.
func loading() -> bool:
	return _rj != null

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rj != null and _rj.has("th"):
		_rj.th.wait_to_finish()                  # in place: while a RefCounted is freed no function of its own can be called

func _rj_drop() -> void:
	if _rj != null and _rj.has("th"):
		_rj.th.wait_to_finish()
	_rj = null

# --- Hash ----------------------------------------------------------------------------------------------------------

## After turn u: hash slice u mod S and the pulse (the list is rebuilt from shared state, so every machine picks the
## same slice).
func _record(u: int) -> void:
	var t0 := Time.get_ticks_usec()
	var nm := uni_pick(uni, u)
	_recs[u] = [sim.tick, nm, uni_hash(uni, nm), uni_pulse(uni)]
	_recs.erase(u - HASH_EVERY * KEEP_RECS)
	hash_us = Time.get_ticks_usec() - t0
	hash_us_max = maxi(hash_us_max, hash_us)

func _window_hash(u: int) -> int:
	var a: Array = []
	for t in range(u - HASH_EVERY + 1, u + 1):
		var r = _recs.get(t)
		if r == null:
			return 0
		a.append(r[2])
		a.append(r[3])
	return hash(a)

## The slices, in order: the world's parts, then per player its hero/map/orders ("p<pid>") and its colony's keys
## ("c<pid>:<key>"; buildings and agents in id ranges, and the economy in its pieces, "c<pid>:<key>:<i>").
static func slice_names(s) -> Array:
	var out: Array = WORLD_SLICES.duplicate()
	for pid in s.players.size():
		out.append("p%d" % pid)
		var c = s.players[pid].colony
		if c == null: continue   # SPACE: a player with no colony here has only its own slice
		var chunks := maxi(1, ceili(float(c.next_id) / SLICE_IDS))
		for k in c.canonical_keys():
			if k in IN_PIECES:
				for i in (Econ.pieces() if k == "econ" else chunks):
					out.append("c%d:%s:%d" % [pid, k, i])
			else:
				out.append("c%d:%s" % [pid, k])
	return out

## small-8: what a player's save keeps that the whole-world hash does not hold (it must not move): the tile his hero is told
## to dig out, the jobs the works crew left open, the plants nobody goes to for now (each only while there is any), what his
## look-out counted last, and the households' books that canonical() leaves out. SPACE: the tick a ship founded his town (the
## shelter of a new town counts from it after a load). A visitor has no town here: his look-out and his dig are all there is.
static func _seat_more(p) -> Array:
	var a: Array = []
	if p.explore != null:
		a.append(["seen", p.explore._b_count, p.explore._a_count, p.explore._next_seen])
	if p.hero.dig >= 0:
		a.append(["dig", p.hero.dig])
	if p.founded >= 0:
		a.append(["founded", p.founded])
	var h = p.colony.cit_host if p.colony != null else null
	if h == null:
		return a
	if not h.posts.is_empty():
		var ks: Array = h.posts.keys()
		ks.sort()
		a.append(["posts", ks.map(func(k): return [k, h.posts[k]])])
	if not h._commons_skip.is_empty():
		a.append(["skip", h._commons_skip])
	a.append(["rest", h.cit.rest_words()])
	return a

## slice_names(s)[u % size] without building the list (one name per turn).
static func slice_pick(s, u: int) -> String:
	var chunks := maxi(1, ceili(float(s.world.next_id) / SLICE_IDS))   # (what every colony's next_id reads)
	var ks: Array = []
	var total: int = WORLD_SLICES.size()
	for p in s.players:
		if p.colony == null:   # SPACE: as slice_names
			ks.append(PackedStringArray())
			total += 1
			continue
		var k: PackedStringArray = p.colony.canonical_keys()
		ks.append(k)
		total += 1 + k.size() - 2 + 2 * chunks + (Econ.pieces() - 1 if k.has("econ") else 0)
	var i := u % total
	if i < WORLD_SLICES.size():
		return WORLD_SLICES[i]
	i -= WORLD_SLICES.size()
	for pid in ks.size():
		if i == 0:
			return "p%d" % pid
		i -= 1
		for k in ks[pid]:
			if k in IN_PIECES:
				var n: int = Econ.pieces() if k == "econ" else chunks
				if i < n:
					return "c%d:%s:%d" % [pid, k, i]
				i -= n
			else:
				if i == 0:
					return "c%d:%s" % [pid, k]
				i -= 1
	return WORLD_SLICES[0]

## SPACE: slice_names(s).size(), without the list.
static func slice_count(s) -> int:
	var chunks := maxi(1, ceili(float(s.world.next_id) / SLICE_IDS))
	var n: int = WORLD_SLICES.size()
	for p in s.players:
		n += 1
		if p.colony != null:
			var ks: PackedStringArray = p.colony.canonical_keys()
			n += ks.size() - 2 + 2 * chunks
			if ks.has("econ"):
				n += Econ.pieces() - 1
	return n

## SPACE: the same three over the whole game: home's own first, under its own names, then every away planet's in id
## order as "b<id>/<name>". With home alone they answer just what slice_pick, slice_hash and pulse do.
static func uni_pick(w, u: int) -> String:
	if not w.has_space():
		return slice_pick(w.home, u)
	var counts: Array = w.ids.map(func(id): return slice_count(w.bodies[id]))
	var more := 1 if w.has_state() else 0   # "w:space": who is where and the ships, last
	var i: int = u % (int(counts.reduce(func(a, n): return a + n, 0)) + more)
	for k in counts.size():
		if i < counts[k]:
			return ("" if k == 0 else "b%d/" % w.ids[k]) + slice_pick(w.bodies[w.ids[k]], i)
		i -= counts[k]
	return "w:space"

static func uni_hash(w, nm: String) -> int:
	if nm == "w:space":
		return w.space_hash()
	if not nm.begins_with("b"):
		return slice_hash(w.home, nm)
	return slice_hash(w.bodies[int(nm.get_slice("/", 0).trim_prefix("b"))], nm.get_slice("/", 1))

static func uni_pulse(w) -> Array:
	var out := pulse(w.home)
	for id: int in w.ids:
		if id != 0:
			out.append_array(pulse(w.bodies[id]))
	if w.has_state():
		out.append(w.space_hash())
	return out

static func slice_hash(s, nm: String) -> int:
	match nm:
		"w:clock":
			var ck := [s.seed, s.tick, s.paused, s.speed, s.rng.state, s._queue.size(), s.difficulty, s.day_time,
				s.day, s.storm_t, s.storm_next]
			if s.sun_on or s.sun_pending:
				ck.append(["sun", s.sun_on, s.sun_pending, s.sun_since])   # lane sun-a: same rule as Sim.state_array() (sun-off hashes unchanged)
			if s.weather_on or s.wx_pending:
				ck.append(s.wx_state())   # lane sun-l3: same rule (weather-off hashes unchanged)
			if s.ids_kept() > 0:
				ck.append(["ids", s.ids_kept()])   # SPACE: same rule (a planet with a town, or never one: unchanged)
			return hash(ck)
		"w:terrain":
			return hash(s.world.diffs_to_array())
		"w:creatures":
			return hash(s.creatures.canonical())
		"w:army":
			var am: Array = s._army_state()
			if am.is_empty() and s.army != null:   # supplies without a soldier (a gun position alone): Sim._war_state() has them
				var sp = s.army.get("supply")
				if sp != null and not sp.is_empty():
					am = [sp.canonical()]
			return hash(am)
		"w:civs":
			return JSON.stringify(s.civs.to_save(), "", true).hash() if s.civs != null else 0
		"w:queue":
			return JSON.stringify(s._queue, "", true).hash()
		# rel-fix-net 5: the same words, under the same conditions, as Sim.state_array() (0 = nothing there).
		"w:deals":
			return hash(s.deals.canonical()) if s.deals != null and s.deals.has_state() else 0
		"w:diplo":
			return hash(s.diplo.canonical()) if s.diplo != null and s.diplo.has_state() else 0
		"w:relations":                 # pacts, and who fought whom once a fight between players was recorded
			var rc: PackedInt32Array = s.relations.canonical() if s.relations != null else PackedInt32Array()
			return hash(rc) if not rc.is_empty() else 0
		"w:defences":                  # guns, traps and who mans a tower (a sky launcher's next shot at a ship in orbit)
			return hash(s.defences.canonical()) if s.defences != null and not s.defences.is_empty() else 0
		"w:drops":                     # soldiers from orbit, and what they robbed
			return hash(s.drops.canonical()) if s.drops != null and not s.drops.is_empty() else 0
		# Lane net-slices: the parts that had no slice, grouped by meaning, one line each.
		"w:war":                       # raids, a civilization's war with a colony, fights inside its towns, towns players took
			var wa: Array = []
			var ra: Array = s.raids.live_words() if s.raids != null else []
			if not ra.is_empty(): wa.append(["raids", ra])
			if s.civ_war != null and s.civ_war.has_state(): wa.append(["civ_war", s.civ_war.canonical()])
			if s.town_fight != null and s.town_fight.has_state(): wa.append(["town_fight", s.town_fight.canonical()])
			if s.held_towns != null and s.held_towns.has_state(): wa.append(["held_towns", s.held_towns.canonical()])
			return hash(wa) if not wa.is_empty() else 0
		"w:traffic":                   # letters on their way, ports and what sails or flies between them
			var tr: Array = []
			if s.letters != null and s.letters.has_state(): tr.append(["letters", s.letters.canonical()])
			if s.transport != null and s.transport.has_state(): tr.append(["transport", s.transport.canonical()])
			return hash(tr) if not tr.is_empty() else 0
		"w:rules":                     # what a world begun without a colony lands its first with, who is on his way in, how far his landing search is
			var ru: Array = []
			if not s.land_rules.is_empty(): ru.append(["land_rules", JSON.stringify(s.land_rules, "", true)])
			if not s.joining.is_empty(): ru.append([s._joining_state(), s.joining.map(func(j): return Player.spread_contents(j["ls"]))])
			return hash(ru) if not ru.is_empty() else 0
	var parts := nm.substr(1).split(":")
	var pid := int(parts[0])
	if pid < 0 or pid >= s.players.size():
		return 0
	var p = s.players[pid]
	if nm.begins_with("p"):
		return hash(s.player_state(pid, false) + [p.name, p.civ, p.color, p.joined] + _seat_more(p))
	if p.colony == null:
		return 0
	if parts.size() >= 3 and parts[1] == "econ":
		return p.colony.canonical_part("econ", int(parts[2]), int(parts[2]) + 1).hash()
	if parts.size() >= 3:
		var lo := int(parts[2]) * SLICE_IDS
		var last := int(parts[2]) + 1 >= maxi(1, ceili(float(p.colony.next_id) / SLICE_IDS))
		return p.colony.canonical_part(parts[1], lo, -1 if last else lo + SLICE_IDS).hash()
	return p.colony.canonical_part(parts[1]).hash()

## The per-turn quick check: the clock and RNG, then per player its presence, hero, people and stock.
static func pulse(s) -> Array:
	s._flush_hero()
	var out: Array = [hash([s.tick, s.rng.state, s._queue.size(), s.paused, s.speed])]
	for p in s.players:
		var h = p.hero
		if p.colony == null:
			out.append(hash([p.present, h.x, h.y, h.hp]))
			continue
		out.append(hash([p.present, h.x, h.y, h.hp, p.colony.population(), p.colony.stock]))
	return out

## My records of the window ending at turn u: [[turn, tick, slice name, slice hash, pulse], ...] (the desync report).
func window_recs(u: int) -> Array:
	var out: Array = []
	for t in range(u - HASH_EVERY + 1, u + 1):
		if _recs.has(t):
			var r: Array = _recs[t]
			out.append([t, r[0], r[1], r[2], r[3]])
	return out

## Host: a client's records of window u came back; name the first part that differs. Returns the text ("" = no
## difference found) and emits desync_part.
func host_parts(slot: int, u: int, theirs: Array) -> String:
	var by_turn := {}
	for r in theirs:
		if r is Array and (r as Array).size() >= 5 and _whole(r[0]) and r[2] is String and (r[3] is float or r[3] is int):
			by_turn[int(r[0])] = r
	var pulse_at := []          # [tick, index] of the first pulse difference
	var text := ""
	for t in range(u - HASH_EVERY + 1, u + 1):
		if not _recs.has(t) or not by_turn.has(t):
			continue
		var m: Array = _recs[t]
		var o: Array = by_turn[t]
		if pulse_at.is_empty():
			var pm: Array = m[3]
			var po: Array = o[4] if o[4] is Array else []
			for i in maxi(pm.size(), po.size()):
				if i >= pm.size() or i >= po.size() or not (po[i] is float or po[i] is int) or int(pm[i]) != int(po[i]):
					pulse_at = [int(m[0]), i]
					break
		if String(o[2]) != String(m[1]):
			text = "Desync in %s at tick %d (the list of parts differs)." % [part_name(String(m[1])), int(m[0])]
			break
		if int(o[3]) != int(m[2]):
			var tk: int = int(m[0]) if pulse_at.is_empty() else mini(int(pulse_at[0]), int(m[0]))
			text = "Desync in %s at tick %d." % [part_name(String(m[1])), tk]
			break
	if text == "" and not pulse_at.is_empty():
		var i: int = pulse_at[1]
		var on := ""
		var ships := false
		for id: int in uni.ids if uni != null else []:   # SPACE: which planet's part of the pulse
			var n: int = 1 + uni.bodies[id].players.size()
			if i < n or (id == uni.ids[-1] and not uni.has_state()):
				on = _planet(id)
				break
			i -= n
			ships = id == uni.ids[-1]
		var where := ("the world (clock)" if i == 0 else "%s (hero, people or stock)" % _owner(i - 1)) + on
		if ships:
			where = part_name("w:space")
		text = "Desync in %s at tick %d." % [where, int(pulse_at[0])]
	if text != "":
		desync_part.emit(text, {"turn": u, "who": slot})
	return text

## A slice name in words: "the world (creatures)", "Sam's colony (agents)", "Sam's hero and map".
func part_name(nm: String) -> String:
	if nm.begins_with("b"):
		return part_name(nm.get_slice("/", 1)) + _planet(int(nm.get_slice("/", 0).trim_prefix("b")))
	match nm:
		"w:clock": return "the world (clock and weather)"
		"w:terrain": return "the world (terrain)"
		"w:creatures": return "the world (creatures)"
		"w:army": return "the world (armies)"
		"w:civs": return "the world (other civilizations)"
		"w:queue": return "the world (command queue)"
		"w:deals": return "the world (deals between players)"
		"w:diplo": return "the world (agreements with other civilizations)"
		"w:relations": return "the world (pacts and fights between players)"
		"w:defences": return "the world (guns, traps and launchers)"
		"w:drops": return "the world (soldiers from orbit)"
		"w:space": return "the ships, what goes on in orbit and who is where"
		"w:war": return "the world (raids and wars)"
		"w:traffic": return "the world (letters, ships and planes)"
		"w:rules": return "the world (landing rules and players on their way in)"
	var parts := nm.substr(1).split(":")
	if nm.begins_with("p"):
		return "%s hero and map" % _owner(int(parts[0]))
	return "%s colony (%s)" % [_owner(int(parts[0])), parts[1] if parts.size() > 1 else "?"]

## SPACE: " on planet 2"; nothing for home.
static func _planet(id: int) -> String:
	return " on planet %d" % id if id != 0 else ""

func _owner(pid: int) -> String:
	var n := ""
	if sim != null and pid >= 0 and pid < sim.players.size():
		n = String(sim.players[pid].name)
	if n == "":
		n = "player %d" % pid if pid > 0 else "the host"
	return n + "'s"

## The multiplayer desync hash: the sim's state hash plus saved state it does not cover (lockstep-audit: civs are
## saved but not hashed, the queue only by size, families only once has_state(); ~+1 ms on a 36-pop town).
static func state_hash(s) -> int:
	var parts: Array = [s.state_hash(), JSON.stringify(s._queue, "", true).hash()]
	if s.civs != null:
		parts.append(JSON.stringify(s.civs.to_save(), "", true).hash())
	if s.families != null:
		parts.append(String(s.families.canonical()).hash())
	return hash(parts)

## A checkpoint differs. Nobody stops: the host reloads that player's world from its own (host_resync); a client
## marks itself out of step and keeps running until its "rs" bundle (the host hears of it twice: its own compare and
## the client's desync_seen, which also covers a lost compare).
func _desync(u: int, tick: int, mine: int, theirs: int, who: int) -> void:
	var info := {"turn": u, "tick": tick, "mine": mine, "theirs": theirs, "who": who}
	var why := "Desync at tick %d (turn %d): this world no longer matches %s." % [tick, u,
		"the host's" if not is_host else "%s's" % String(roster.get(who, {}).get("name", "player %d" % who))]
	info["why"] = why
	push_warning("Lockstep: " + why)
	if is_host:
		info["healing"] = host_resync(who, u)
	elif out_of_step != "" or _await_snap:
		return                                   # already being healed: one report per episode
	else:
		out_of_step = why
	desynced.emit(info)

func _stop(why: String) -> void:
	stopped = why
	push_warning("Lockstep stopped: " + why)

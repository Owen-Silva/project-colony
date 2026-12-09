extends RefCounted
## Lockstep turn engine (lane lockstep). Transport-free: net/session.gd moves the messages; tests drive it directly.
##
## Every machine runs the same deterministic sim; only player commands travel. Real time is cut into TURNS
## (TURN_HZ per second). A turn applies that turn's commands at the sim's current tick, then steps the sim
## `sim.speed` ticks (0 while paused), so 1x = 30 ticks/s and pause/speed stay ordinary sim commands.
## Star shape: the host assembles each turn. A player's commands go out as its INPUT for turn u + INPUT_DELAY
## (one per turn, empty = the "no-op" marker); the host builds the BUNDLE for turn u only when it has the input of
## every player in the roster for u, then broadcasts it; nobody (host included) runs turn u without its bundle.
## The host runs the exact JSON text it broadcast, so every machine applies byte-identical commands.
## Joins: the host lists the joiner in a bundle ("j"); after running that turn EVERY machine does the same
## save -> JSON -> load round trip (no "loaded == ran on" assumption), and the joiner gets the host's text.
## Desyncs: every HASH_EVERY turns each machine hashes its state; clients send theirs to the host, the host puts its
## own in a later bundle ("hh"), so both sides compare.

signal reloaded(new_sim)            # after a join round trip: the view must re-attach to new_sim
signal desynced(info: Dictionary)   # {"turn", "tick", "mine", "theirs", "who"}: the run is stopped
signal bundle_out(text: String)     # host: broadcast this bundle to every active client
signal to_host(msg: Dictionary)     # client: send this to the host
signal snapshot_out(slots: Array, turn: int, text: String)   # host: these joiners start at `turn` from `text`
signal checkpoint(turn: int, tick: int, h: int)   # my hash at a checkpoint (logs, tools)

const SaveSystem = preload("res://sim/save_system.gd")
const Sim = preload("res://sim/sim.gd")

const TURN_HZ := 30
const TURN_DT := 1.0 / TURN_HZ
const INPUT_DELAY := 6            # turns (200 ms): covers a round trip through the tunnel
const HASH_EVERY := 90            # turns (3 s) between state-hash checkpoints
const MAX_TURNS_PER_FRAME := 12
const CATCH_UP := 1               # a client more than this many bundles behind runs them without waiting for the clock
const KEEP_HASHES := 64

var sim
var is_host := false
var me := 0                       # my slot (host = 0)
var turn := 0                     # the next turn to run
var roster := {}                  # slot -> {"name": String, "from": first turn whose input is required}
var pace := true                  # false (tests): run turns as fast as inputs allow
var stopped := ""                 # non-empty = halted (desync); the reason
var settings_version := 1

var _outbox: Array = []           # my commands since my last input
var _inputs := {}                 # host: turn -> {slot: Array of commands}
var _bundles := {}                # client: turn -> bundle (parsed)
var _joins: Array = []            # host: players to list in the next bundle
var _leaves: Array = []
var _hashes := {}                 # turn -> my hash at that checkpoint
var _host_hash: Array = []        # host: [turn, hash] to put in the next bundle
var _acc := 0.0
var turns_run := 0
var turns_per_advance := MAX_TURNS_PER_FRAME   # tools that act between turns set 1
var ran_cmds := {}                # slot -> commands run (from bundles), for logs and tools
var last_stall_ms := 0            # Time.get_ticks_msec() when the next turn started waiting (0 = not waiting)

# --- Setup ---------------------------------------------------------------------------------------------------------

func start_host(p_sim, name: String) -> void:
	is_host = true
	me = 0
	turn = 0
	roster = {0: {"name": name, "from": INPUT_DELAY}}
	_attach(p_sim)

func start_client(p_sim, slot: int, first_turn: int, p_roster: Dictionary) -> void:
	is_host = false
	me = slot
	turn = first_turn
	roster = {}
	for k in p_roster:
		roster[int(k)] = {"name": String(p_roster[k].get("name", "")), "from": int(p_roster[k].get("from", 0))}
	_attach(p_sim)

func _attach(p_sim) -> void:
	sim = p_sim
	sim.net_out = local_command

## Sim.net_out: every command the player makes (Sim.enqueue) lands here and leaves with my next input.
func local_command(cmd: Dictionary) -> void:
	_outbox.append(cmd)

func stop() -> void:
	if sim != null:
		sim.net_out = null

# --- Host ----------------------------------------------------------------------------------------------------------

## A client's input for turn u (host side; inputs arrive in order per client).
func host_input(slot: int, u: int, cmds: Array) -> void:
	if not roster.has(slot) or u < turn:
		return                                   # late or from a player who already left: never re-orders history
	if not _inputs.has(u):
		_inputs[u] = {}
	_inputs[u][slot] = cmds

## A joiner (validated by the session). It is listed in the next bundle; its input is required from that turn
## + 1 + INPUT_DELAY (it starts at the turn after the bundle and sends its first input then).
func host_add_player(slot: int, name: String) -> void:
	_joins.append({"slot": slot, "name": name})

func host_remove_player(slot: int) -> void:
	for i in range(_joins.size() - 1, -1, -1):
		if int(_joins[i].slot) == slot:
			_joins.remove_at(i)              # left before its turn came: never listed
	if roster.has(slot):
		roster.erase(slot)
		_leaves.append(slot)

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
	var got: Dictionary = _inputs.get(u, {})
	var c: Array = []
	var slots := got.keys()
	slots.sort()
	for s in slots:
		if not (got[s] as Array).is_empty():
			c.append([s, got[s]])
	if not c.is_empty():
		b["c"] = c
	if not _joins.is_empty():
		var j: Array = []
		for e in _joins:
			j.append({"slot": e.slot, "name": e.name, "from": u + 1 + INPUT_DELAY})
		b["j"] = j
		_joins.clear()
	if not _leaves.is_empty():
		b["l"] = _leaves.duplicate()
		_leaves.clear()
	if not _host_hash.is_empty():
		b["hh"] = _host_hash
		_host_hash = []
	_inputs.erase(u)
	return JSON.stringify(b)

## A client's checkpoint hash (host side).
func host_hash(slot: int, u: int, h: int, tick: int) -> void:
	if stopped != "" or not _hashes.has(u):
		return
	if int(_hashes[u]) != h:
		_desync(u, tick, int(_hashes[u]), h, slot)

# --- Client --------------------------------------------------------------------------------------------------------

func client_bundle(b: Dictionary) -> void:
	var u := int(b.get("u", -1))
	if u >= turn:
		_bundles[u] = b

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
	return stopped == "" and sim != null and (_host_ready() if is_host else _bundles.has(turn))

## Milliseconds the next turn has been waiting (0 = not waiting).
func stall_ms() -> int:
	return 0 if last_stall_ms == 0 else Time.get_ticks_msec() - last_stall_ms

## Runs exactly one turn (its bundle must be ready).
func run_next() -> void:
	last_stall_ms = 0
	var b: Dictionary
	if is_host:
		var text := _build_bundle()
		bundle_out.emit(text)
		b = JSON.parse_string(text)              # the host runs what it sent, exactly as the clients parse it
	else:
		b = _bundles[turn]
		_bundles.erase(turn)
	var u := turn
	_run_bundle(b)
	turn = u + 1
	turns_run += 1
	if b.has("j") or b.has("l"):
		for e in b.get("j", []):
			roster[int(e.slot)] = {"name": String(e.name), "from": int(e.from)}
		for s in b.get("l", []):
			roster.erase(int(s))
	if b.has("j"):
		_round_trip(b.j)
	# My input for u + INPUT_DELAY (the host keeps its own; a client sends it).
	var cmds := _outbox
	_outbox = []
	if is_host:
		host_input(me, u + INPUT_DELAY, cmds)
	else:
		to_host.emit({"t": "in", "u": u + INPUT_DELAY, "c": cmds})
	# Checkpoint hash.
	if u % HASH_EVERY == HASH_EVERY - 1:
		var h := state_hash(sim)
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

func _run_bundle(b: Dictionary) -> void:
	for e in b.get("c", []):
		ran_cmds[int(e[0])] = int(ran_cmds.get(int(e[0]), 0)) + (e[1] as Array).size()
		for cmd in e[1]:
			cmd["tick"] = sim.tick
			sim.enqueue_net(cmd)
	sim.apply_due()
	if sim.paused:
		return
	var n: int = sim.speed
	for i in n:
		sim.step()
		if sim.paused:
			break

## After a join: every machine re-loads its own state from JSON at the same turn; the host sends its text on.
func _round_trip(joins: Array) -> void:
	var text := SaveSystem.to_json(sim, settings_version)
	var s2 = Sim.new()
	var err := SaveSystem.from_json(text, s2)
	if err != "":
		_stop("Could not reload the world for a new player: " + err)
		return
	sim.net_out = null
	_attach(s2)
	reloaded.emit(s2)
	if is_host:
		var slots: Array = []
		for e in joins:
			slots.append(int(e.slot))
		snapshot_out.emit(slots, turn, text)

# --- Hash ----------------------------------------------------------------------------------------------------------

## The multiplayer desync hash: the sim's state hash plus saved state it does not cover (lockstep-audit: civs are
## saved but not hashed, the queue only by size, families only once has_state(); ~+1 ms on a 36-pop town).
static func state_hash(s) -> int:
	var parts: Array = [s.state_hash(), JSON.stringify(s._queue, "", true).hash()]
	if s.civs != null:
		parts.append(JSON.stringify(s.civs.to_save(), "", true).hash())
	if s.families != null:
		parts.append(String(s.families.canonical()).hash())
	return hash(parts)

func _desync(u: int, tick: int, mine: int, theirs: int, who: int) -> void:
	var info := {"turn": u, "tick": tick, "mine": mine, "theirs": theirs, "who": who}
	_stop("Desync at tick %d (turn %d): this world no longer matches %s." % [tick, u,
		"the host's" if not is_host else "%s's" % String(roster.get(who, {}).get("name", "player %d" % who))])
	desynced.emit(info)

func _stop(why: String) -> void:
	stopped = why
	push_warning("Lockstep stopped: " + why)

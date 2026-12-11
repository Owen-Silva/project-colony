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
signal want_parts(slot: int, u: int)   # host: a client's checkpoint u differs; ask it for its records (window_recs)
signal desync_part(text: String, info: Dictionary)   # host: the part that differs, named (after host_parts)
signal resynced(info: Dictionary)   # a desync healed: client = the host's world replaced mine {"turn", "count"};
                                    # host = it sent its world to these players {"turn", "slots"}
signal resync_refused(slot: int, why: String)   # host: this player desyncs again and again; the session drops them

const SaveSystem = preload("res://sim/save_system.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")

const TURN_HZ := 30
const TURN_DT := 1.0 / TURN_HZ
const INPUT_DELAY := 6            # turns (200 ms): covers a round trip through the tunnel
const HASH_EVERY := 90            # turns (3 s) between state-hash checkpoints
const MAX_TURNS_PER_FRAME := 12
const CATCH_UP := 1               # a client more than this many bundles behind runs them without waiting for the clock
const KEEP_HASHES := 64
const KEEP_RECS := 4              # windows of slice records kept (the desync report reads one)
const RESYNC_MAX := 3             # reloads of one player within RESYNC_SPAN turns; the next desync drops them instead
const RESYNC_SPAN := TURN_HZ * 300   # 5 minutes
const SLICE_IDS := 64             # buildings / agents per slice (ids lo..lo+63)
const WORLD_SLICES := ["w:clock", "w:terrain", "w:creatures", "w:army", "w:civs", "w:queue"]

var sim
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
var _resync_log := {}             # host: slot -> turns of its recent "rs" bundles (the RESYNC_MAX cap)
var _await_snap := false          # client: I ran my "rs" bundle; the turns wait for the host's world
var _snap_ready = null            # client: [sim, turn, roster] from the host, kept until I reach my "rs" bundle
var _acc := 0.0
var turns_run := 0
var turns_per_advance := MAX_TURNS_PER_FRAME   # tools that act between turns set 1
var ran_cmds := {}                # slot -> commands run (from bundles), for logs and tools
var last_stall_ms := 0            # Time.get_ticks_msec() when the next turn started waiting (0 = not waiting)

# --- Setup ---------------------------------------------------------------------------------------------------------

func start_host(p_sim, name: String, pid := 0) -> void:
	is_host = true
	me = 0
	turn = 0
	roster = {0: {"name": name, "from": INPUT_DELAY, "pid": pid}}
	_attach(p_sim)

func start_client(p_sim, slot: int, first_turn: int, p_roster: Dictionary) -> void:
	is_host = false
	me = slot
	turn = first_turn
	_set_roster(p_roster)
	_attach(p_sim)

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

## A joiner (validated by the session) playing colony `pid`. It is listed in the next bundle ("j") with its SYS
## command: player_join for a new colony (pid -1 = the next free one; tests pass no civ name), player_online for a
## colony coming back. Its input is required from that turn + 1 + INPUT_DELAY (it starts at the turn after the bundle
## and sends its first input then). Returns the pid.
func host_add_player(slot: int, name: String, pid := -1, civ := "") -> int:
	var is_new := pid < 0 or pid >= host_next_pid()
	if pid < 0:
		pid = host_next_pid()
	if is_new:
		_next_pid = pid + 1
	_sys.append(Commands.player_join(0, pid, name, civ, pid % 6) if is_new else Commands.player_online(0, pid))
	_joins.append({"slot": slot, "name": name, "pid": pid, "new": is_new})
	return pid

## The pid the next new colony gets (pids are never reused; a promised colony counts before it lands).
func host_next_pid() -> int:
	return maxi(sim.players.size() if sim != null else 1, _next_pid)

## A connection is gone. Its colony stays, offline: a join still waiting for its turn lands offline (the colony was
## promised when the welcome went out), a rostered player goes offline in the next bundle.
func host_remove_player(slot: int) -> void:
	for i in range(_joins.size() - 1, -1, -1):
		if int(_joins[i].slot) == slot:
			_sys.append(Commands.player_offline(0, int(_joins[i].pid)))
			_joins.remove_at(i)              # left before its turn came: never listed
	_resyncs.erase(slot)                     # a slot may come back as someone else: no reloads carried over
	_resync_at.erase(slot)
	_resync_log.erase(slot)
	if roster.has(slot):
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
	var got: Dictionary = _inputs.get(u, {})
	var c: Array = []
	var slots := got.keys()
	slots.sort()
	var sys: Array = _sys
	_sys = []
	for s in slots:
		if not roster.has(s):
			continue
		var keep: Array = []
		for cmd in got[s]:
			if typeof(cmd) != TYPE_DICTIONARY:
				continue
			var scope := Commands.scope_of(String(cmd.get("type", "")))
			if scope == Commands.PLAYER:
				var t := String(cmd.get("type", ""))
				if t == "letter" or t == "letter_read":   # lane letters-net: the host's gate (letter_gate)
					var ok := letter_gate(pid_of_slot(s), cmd, u)
					if not ok.is_empty():
						keep.append(ok)
				else:
					keep.append(cmd)
			elif scope == Commands.WORLD:
				if s == me or _at_once(cmd):
					sys.append(cmd)          # the host's own (admin), or one anyone may make: resume, slow down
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
			j.append({"slot": e.slot, "name": e.name, "from": u + 1 + INPUT_DELAY, "pid": e.pid})
		b["j"] = j
		_joins.clear()
	if not _leaves.is_empty():
		b["l"] = _leaves.duplicate()
		_leaves.clear()
	if not _resyncs.is_empty():
		var rs: Array = []
		for s in _resyncs:
			if roster.has(s) and s != me:
				rs.append(s)
				_resync_at[s] = u
				(_resync_log.get_or_add(s, []) as Array).append(u)
		_resyncs.clear()
		if not rs.is_empty():
			b["rs"] = rs
	if not _host_hash.is_empty():
		b["hh"] = _host_hash
		_host_hash = []
	_inputs.erase(u)
	return JSON.stringify(b)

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

signal letter_dropped(pid: int, why: String)   # host: a letter was dropped: "slow" (rate limit) or "route" (land_ok)

const Letters = preload("res://sim/letters.gd")
const LETTER_BURST := 3                  # letters a colony may send at once...
const LETTER_EVERY := TURN_HZ * 10       # ...then one per 300 turns = 10 s
const LETTER_CHARS := 280                # == Letters.MAX_TEXT
const LETTER_BYTES := 1120               # 280 characters of 4-byte UTF-8 (the text only)
const CourierRoute = preload("res://sim/courier_route.gd")
const LETTER_ROUTE := 4096               # route chars (== bytes: '0'-'7' only) == CourierRoute.MAX_STEPS (tests check)
const LETTER_KEYS := ["type", "tick", "to", "text", "res", "n", "route"]

var _letter_credit := {}                  # host: pid -> [credit in turns (cap LETTER_BURST * LETTER_EVERY), turn]

## The command to put in the bundle (a clean copy), or {} = drop it. u = the turn being built (the rate clock).
func letter_gate(pid: int, cmd: Dictionary, u: int) -> Dictionary:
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
	var full := LETTER_BURST * LETTER_EVERY
	var b: Array = _letter_credit.get(pid, [full, u])
	var credit := mini(full, int(b[0]) + maxi(0, u - int(b[1])))
	if credit < LETTER_EVERY:
		_letter_credit[pid] = [credit, u]
		letter_dropped.emit(pid, "slow")
		return {}
	_letter_credit[pid] = [credit - LETTER_EVERY, u]
	# Land check after the credit is spent, so a bad route still costs credit and the rate limit caps host time.
	if sim != null and pid < sim.players.size() and sim.players[pid].colony != null:
		var home: Vector2i = sim.players[pid].colony.home
		if CourierRoute.land_ok(sim.world, home, String(ok.get("route", ""))) != "":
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
	if not _route_shape(route):
		return {}
	if not _whole(to) or int(to) < 0 or int(to) > 4095 or not (text is String) or not (res is String) or not _whole(n):
		return {}
	if (text as String).length() > LETTER_CHARS or (text as String).to_utf8_buffer().size() > LETTER_BYTES:
		return {}
	if int(n) < 0 or int(n) > Letters.GIFT_CAP or (res == "" and int(n) != 0) \
			or (res != "" and not (res in Commands.GIFTABLE)):
		return {}
	var t := Letters.clean(text)
	var has_gift: bool = res != "" and int(n) > 0
	if t == "" and not has_gift:
		return {}   # nothing to carry
	return {"type": "letter", "tick": int(cmd.get("tick", 0)) if _whole(cmd.get("tick")) else 0, "to": int(to),
		"text": t, "res": res, "n": int(n), "route": String(route)}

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

## A client's WORLD command anyone may make at once (plan section 6): resume, and slowing down.
func _at_once(cmd: Dictionary) -> bool:
	match String(cmd.get("type", "")):
		"pause":
			return not bool(cmd.get("on", false))
		"speed":
			return sim != null and int(cmd.get("value", 1)) <= int(sim.speed)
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
	var recent: Array = []
	for t in _resync_log.get(slot, []):
		if turn - int(t) < RESYNC_SPAN:
			recent.append(t)
	_resync_log[slot] = recent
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
	return stopped == "" and not _await_snap and sim != null and (_host_ready() if is_host else _bundles.has(turn))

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
			roster[int(e.slot)] = {"name": String(e.name), "from": int(e.from), "pid": int(e.get("pid", int(e.slot)))}
		for s in b.get("l", []):
			roster.erase(int(s))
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
		_round_trip(rt)
		if is_host and not rs.is_empty() and stopped == "":
			resyncs += rs.size()
			resynced.emit({"turn": turn, "slots": rs})
	# My input for u + INPUT_DELAY (the host keeps its own; a client sends it).
	var cmds := _outbox
	_outbox = []
	if is_host:
		host_input(me, u + INPUT_DELAY, cmds)
	else:
		to_host.emit({"t": "in", "u": u + INPUT_DELAY, "c": cmds})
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

func _run_bundle(b: Dictionary) -> void:
	for cmd in b.get("sys", []):
		cmd["tick"] = sim.tick
		cmd["by"] = -1
		sim.enqueue_net(cmd)
	for e in b.get("c", []):
		var slot := int(e[0])
		var pid := pid_of_slot(slot)
		if pid < 0:
			continue
		ran_cmds[slot] = int(ran_cmds.get(slot, 0)) + (e[1] as Array).size()
		for cmd in e[1]:
			cmd["tick"] = sim.tick
			cmd["by"] = pid
			sim.enqueue_net(cmd)
	sim.apply_due()
	if sim.paused:
		return
	var n: int = sim.speed
	for i in n:
		sim.step()
		if sim.paused:
			break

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
		sim.net_out = null
	_set_roster(p_roster)
	_attach(p_sim)
	_recs.clear()                                # my old records describe the old world: the next full window hashes
	_hashes.clear()
	for k in _bundles.keys():
		if int(k) < turn:
			_bundles.erase(k)
	out_of_step = ""
	resyncs += 1
	reloaded.emit(p_sim)
	resynced.emit({"turn": turn, "count": resyncs})

## After a join or a resync: every machine re-loads its own state from JSON at the same turn; the host sends its
## text on to these slots.
func _round_trip(slots: Array) -> void:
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
		snapshot_out.emit(slots, turn, text)

# --- Hash ----------------------------------------------------------------------------------------------------------

## After turn u: hash slice u mod S and the pulse (the list is rebuilt from shared state, so every machine picks the
## same slice).
func _record(u: int) -> void:
	var t0 := Time.get_ticks_usec()
	var nm := slice_pick(sim, u)
	_recs[u] = [sim.tick, nm, slice_hash(sim, nm), pulse(sim)]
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
## ("c<pid>:<key>"; buildings and agents in id ranges "c<pid>:<key>:<i>").
static func slice_names(s) -> Array:
	var out: Array = WORLD_SLICES.duplicate()
	for pid in s.players.size():
		out.append("p%d" % pid)
		var c = s.players[pid].colony
		var chunks := maxi(1, ceili(float(c.next_id) / SLICE_IDS))
		for k in c.canonical_keys():
			if k == "buildings" or k == "agents":
				for i in chunks:
					out.append("c%d:%s:%d" % [pid, k, i])
			else:
				out.append("c%d:%s" % [pid, k])
	return out

## slice_names(s)[u % size] without building the list (one name per turn).
static func slice_pick(s, u: int) -> String:
	var chunks := maxi(1, ceili(float(s.players[0].colony.next_id) / SLICE_IDS))   # next_id is the world's
	var ks: Array = []
	var total: int = WORLD_SLICES.size()
	for p in s.players:
		var k: PackedStringArray = p.colony.canonical_keys()
		ks.append(k)
		total += 1 + k.size() - 2 + 2 * chunks
	var i := u % total
	if i < WORLD_SLICES.size():
		return WORLD_SLICES[i]
	i -= WORLD_SLICES.size()
	for pid in ks.size():
		if i == 0:
			return "p%d" % pid
		i -= 1
		for k in ks[pid]:
			if k == "buildings" or k == "agents":
				if i < chunks:
					return "c%d:%s:%d" % [pid, k, i]
				i -= chunks
			else:
				if i == 0:
					return "c%d:%s" % [pid, k]
				i -= 1
	return WORLD_SLICES[0]

static func slice_hash(s, nm: String) -> int:
	match nm:
		"w:clock":
			return hash([s.seed, s.tick, s.paused, s.speed, s.rng.state, s._queue.size(), s.difficulty, s.day_time,
				s.day, s.storm_t, s.storm_next])
		"w:terrain":
			return hash(s.world.diffs_to_array())
		"w:creatures":
			return hash(s.creatures.canonical())
		"w:army":
			return hash(s._army_state())
		"w:civs":
			return JSON.stringify(s.civs.to_save(), "", true).hash() if s.civs != null else 0
		"w:queue":
			return JSON.stringify(s._queue, "", true).hash()
	var parts := nm.substr(1).split(":")
	var pid := int(parts[0])
	if pid < 0 or pid >= s.players.size():
		return 0
	var p = s.players[pid]
	if nm.begins_with("p"):
		return hash(s.player_state(pid, false) + [p.name, p.civ, p.color, p.joined])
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
		if r is Array and (r as Array).size() >= 5:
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
				if i >= pm.size() or i >= po.size() or int(pm[i]) != int(po[i]):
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
		var where := "the world (clock)" if i == 0 else "%s (hero, people or stock)" % _owner(i - 1)
		text = "Desync in %s at tick %d." % [where, int(pulse_at[0])]
	if text != "":
		desync_part.emit(text, {"turn": u, "who": slot})
	return text

## A slice name in words: "the world (creatures)", "Sam's colony (agents)", "Sam's hero and map".
func part_name(nm: String) -> String:
	match nm:
		"w:clock": return "the world (clock and weather)"
		"w:terrain": return "the world (terrain)"
		"w:creatures": return "the world (creatures)"
		"w:army": return "the world (armies)"
		"w:civs": return "the world (other civilizations)"
		"w:queue": return "the world (command queue)"
	var parts := nm.substr(1).split(":")
	if nm.begins_with("p"):
		return "%s hero and map" % _owner(int(parts[0]))
	return "%s colony (%s)" % [_owner(int(parts[0])), parts[1] if parts.size() > 1 else "?"]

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

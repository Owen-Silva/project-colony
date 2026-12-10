extends RefCounted
## Server mode (net/MP_CONTRACT.md "Server mode + Link another PC"): the host process plays no colony; the PC with the
## server's own key (or a PC linked to colony 0) plays colony 0 from a client and is the admin; one PC per colony;
## the server holds still with nobody here; normal hosting is unchanged. Real WebSockets on 127.0.0.1, fixed test keys
## (never the player's), mp.json in t.tmp_dir, free ports from 41820 up (tests/test_mp_link.gd uses 41790-41819).

const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Session = preload("res://net/session.gd")
const WorldMp = preload("res://net/world_mp.gd")

const HOST_KEY := "srv-host-key-0123456789abcdef"
const LINK_KEY := "srv-link-key-0123456789abcdef"
const LINK2_KEY := "srv-link2-key-0123456789abcdef"
const SAM_KEY := "srv-sam-key-0123456789abcdef"
const ODD_KEY := "srv-odd-key-0123456789abcdef"

const WRONG := "Wrong claim code. Check it, or ask the host for a new one (each code works once)."
const HOST_COLONY := "The host's colony is played on the host's PC."
const OWN_KEY := "That is the host's own player key. To run a second copy on this PC, start it with --profile=2."
const OTHER_PC := "Opened on another PC"
const STOPPED := "The server was stopped."

class Probe extends RefCounted:
	var ended := ""
	var sim = null
	func _init(c) -> void:
		c.ls.pace = false
		c.ended.connect(_on_ended)
		c.attached.connect(_on_attached)
	func _on_ended(w: String) -> void:
		ended = w
	func _on_attached(s, _first: bool) -> void:
		sim = s

## The admin client's answers (admin_note): [op, why] in arrival order.
class Note extends RefCounted:
	var got: Array = []
	func _init(c) -> void:
		c.admin_note.connect(_on_note)
	func _on_note(op: String, why: String) -> void:
		got.append([op, why])
	func has(op: String) -> bool:
		for e in got:
			if e[0] == op:
				return true
		return false
	func why_of(op: String) -> String:
		for e in got:
			if e[0] == op:
				return String(e[1])
		return "(no answer)"

static func _h(key: String) -> String:
	return WorldMp.key_hash(key)

## A free port from `from` up (Session.port_problem: nothing else listens there).
static func _free_port(from: int) -> int:
	var p := from
	while Session.port_problem(p) != "" and p < from + 9:
		p += 1
	return p

func _start(t, port: int, mp: String, as_server: bool):
	var s = Sim.new()
	s.new_game(515)
	var h = Session.new()
	h.log_lines = false
	h.key_override = HOST_KEY
	h.mp_path = mp
	h.server = as_server
	var err: String = h.start_host(s, "Owen", port)
	t.check(err == "", "%s listens on %d: %s" % ["server" if as_server else "host", port, err])
	if err != "":
		h.free()
		return null
	h.ls.pace = false
	return h

func _client(key: String):
	var c = Session.new()
	c.log_lines = false
	c.key_override = key
	return c

func _join(sessions: Array, c, pr: Probe, url: String, code: String, name: String, claim := "") -> String:
	var err: String = c.start_join(url, code, name, "", claim)
	if err != "":
		return err
	_pump(sessions + [c], func(): return pr.sim != null or pr.ended != "", 6000)
	return pr.ended

## A join that must be refused: returns the reason ("" = it got in).
func _refused(sessions: Array, url: String, key: String, code: String, claim: String) -> String:
	var c = _client(key)
	var pr := Probe.new(c)
	var why := _join(sessions, c, pr, url, code, "Odd", claim)
	var got_in: bool = pr.sim != null
	_close([c])
	return "" if got_in else why

func _pump(sessions: Array, done: Callable, ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - t0 < ms:
		for x in sessions:
			if is_instance_valid(x):
				x.tick(0.0)
		OS.delay_usec(500)

func _run(sessions: Array, n: int) -> void:
	var h = sessions[0]
	var goal: int = h.ls.turn + n
	_pump(sessions, func(): return h.ls.turn >= goal, 8000)

func _equal(t, h, c, what: String) -> void:
	_pump([h, c], func(): return c.ls.turn >= h.ls.turn, 3000)
	t.check(c.ls.turn == h.ls.turn and Lockstep.state_hash(c.ls.sim) == Lockstep.state_hash(h.ls.sim),
		"%s: same state at turn %d / %d" % [what, h.ls.turn, c.ls.turn])

func _close(sessions: Array) -> void:
	for x in sessions:
		if x != null and is_instance_valid(x):
			x.close()
			x.free()

## The admin's answer to `op` (pumps until it arrives); the note forgets it so the same op can be asked again.
func _answer(sessions: Array, note: Note, op: String) -> String:
	_pump(sessions, func(): return note.has(op), 4000)
	var why := note.why_of(op)
	var keep: Array = []
	for e in note.got:
		if e[0] != op:
			keep.append(e)
	note.got = keep
	return why

## The server's own key joins (no code: it is colony 0's key) and plays colony 0 as the admin.
func _admin(t, h, url: String, key := HOST_KEY, claim := ""):
	var a = _client(key)
	var pr := Probe.new(a)
	var why := _join([h], a, pr, url, "", "Owen", claim)
	t.check(pr.sim != null and a.my_pid == 0, "the admin plays colony 0: pid %d '%s'" % [a.my_pid, why])
	if pr.sim == null:
		_close([a])
		return null
	return a

# --- Tests ---------------------------------------------------------------------------------------------------------

## The server plays no colony and holds still while empty; the server's own key joins as colony 0 with admin; the
## colony comes online, both ends agree; it goes offline again when the admin leaves.
func test_server_mode_host_key_is_colony_0_admin(t) -> void:
	var port := _free_port(41820)
	var h = _start(t, port, t.tmp_dir + "srv_admin/mp.json", true)
	if h == null:
		return
	var url := "ws://127.0.0.1:%d" % port
	_pump([h], func(): return false, 300)   # the start-up turn (colony 0 goes offline), then nothing
	t.check(not bool(h.ls.sim.players[0].present), "colony 0 is offline on an empty server")
	t.check(h.server_mode() and h.my_pid == -1 and h.idle(), "server mode, no colony of its own, idle")
	var a = _admin(t, h, url)
	if a == null:
		_close([h])
		return
	t.check(a.is_admin() and a.server_mode(), "the welcome said server + admin")
	_run([h, a], 20)
	t.check(bool(h.ls.sim.players[0].present), "colony 0 is online while its PC plays")
	_equal(t, h, a, "admin on colony 0")
	_pump([h, a], func(): return a.linked_pcs(0).size() == 1, 2000)
	var pcs: Array = a.linked_pcs(0)
	t.check(pcs.size() == 1 and bool(pcs[0].online) and not bool(pcs[0].linked) and String(pcs[0].id).length() == 8,
		"the admin sees colony 0's one PC (online, short id): %s" % str(pcs))
	# The admin's WORLD changes are granted by the server (pause on is not an at-once change).
	a.ls.local_command(Commands.set_paused(a.ls.sim.tick, true))
	_run([h, a], Lockstep.INPUT_DELAY * 2 + 10)
	_equal(t, h, a, "after the admin's pause")
	t.check(bool(h.ls.sim.paused) and bool(a.ls.sim.paused), "the admin's pause is granted on the server")
	a.ls.local_command(Commands.set_paused(a.ls.sim.tick, false))
	_run([h, a], Lockstep.INPUT_DELAY * 2 + 10)
	t.check(not bool(h.ls.sim.paused), "and resume")
	_close([a])
	_pump([h], func(): return not bool(h.ls.sim.players[0].present), 3000)
	t.check(not bool(h.ls.sim.players[0].present), "colony 0 goes offline when the admin leaves")
	_close([h])

## A link code adds a PC to colony 0; opening the colony there drops the PC that had it ("Opened on another PC");
## a second link drops the first linked PC too; unlink forgets a linked PC; the own PC can't be unlinked.
func test_server_mode_link_drops_older_pc(t) -> void:
	var port := _free_port(41830)
	var h = _start(t, port, t.tmp_dir + "srv_link/mp.json", true)
	if h == null:
		return
	var url := "ws://127.0.0.1:%d" % port
	var a = _admin(t, h, url)
	if a == null:
		_close([h])
		return
	var apr := Probe.new(a)
	var an := Note.new(a)
	t.check(a.new_link(0) == "", "the admin asks for a link code for colony 0")
	t.check(_answer([h, a], an, "new_link") == "", "made")
	_pump([h, a], func(): return not a.link_info(0).is_empty(), 2000)
	var code := String(a.link_info(0).get("code", ""))
	t.check(code != "" and code == String(h.link_info(0).get("code", "")), "the admin sees the server's link code")
	var l1 = _client(LINK_KEY)
	var p1 := Probe.new(l1)
	var why := _join([h, a], l1, p1, url, "", "Owen", code)
	t.check(p1.sim != null and l1.my_pid == 0 and l1.is_admin(), "the linked PC plays colony 0 as admin: '%s'" % why)
	_pump([h, a, l1], func(): return apr.ended != "", 3000)
	t.check(apr.ended == OTHER_PC, "the first PC is dropped: '%s'" % apr.ended)
	t.check(h.wm.keys_of(0) == [_h(HOST_KEY), _h(LINK_KEY)] and h.wm.is_linked(_h(LINK_KEY)),
		"mp.json: colony 0 has both keys")
	t.check(h.wm.link_pid(Session.normalize_code(code), h._now()) == -1, "the link code is used up")
	if p1.sim == null:
		_close([a, l1, h])
		return
	_run([h, l1], 10)
	_equal(t, h, l1, "after the link")
	var pcs: Array = h.linked_pcs(0)
	t.check(pcs.size() == 2 and not bool(pcs[0].online) and bool(pcs[1].online) and bool(pcs[1].linked),
		"linked_pcs: own PC offline, the linked one online: %s" % str(pcs))
	# A second link: a third PC takes colony 0 from the first linked one.
	var n1 := Note.new(l1)
	t.check(l1.new_link(0) == "" and _answer([h, l1], n1, "new_link") == "", "the linked admin makes a link code")
	_pump([h, l1], func(): return not l1.link_info(0).is_empty(), 2000)
	var code2 := String(l1.link_info(0).get("code", ""))
	var l2 = _client(LINK2_KEY)
	var p2 := Probe.new(l2)
	why = _join([h, l1], l2, p2, url, "", "Owen", code2)
	t.check(p2.sim != null and l2.my_pid == 0, "the third PC plays colony 0: '%s'" % why)
	_pump([h, l1, l2], func(): return p1.ended != "", 3000)
	t.check(p1.ended == OTHER_PC, "the first linked PC is dropped: '%s'" % p1.ended)
	t.check(h.wm.keys_of(0).size() == 3, "three PCs on colony 0")
	# Unlink: the own PC can't go this way; a linked one is forgotten.
	var n2 := Note.new(l2)
	t.check(l2.unlink(0, _h(HOST_KEY).left(8)) == "", "asked")
	t.check(_answer([h, l2], n2, "unlink") == "Only a linked PC can be removed.", "the own PC stays")
	l2.unlink(0, _h(LINK_KEY).left(8))
	t.check(_answer([h, l2], n2, "unlink") == "", "the linked PC is removed")
	t.check(h.wm.pid_of(_h(LINK_KEY)) == -1 and h.wm.keys_of(0).size() == 2, "its key is forgotten")
	l2.unlink(0, "zzzzzzzz")
	t.check(_answer([h, l2], n2, "unlink") == "That PC is not linked to this colony.", "an unknown id")
	if p2.sim != null:
		_equal(t, h, l2, "after the second link")
	_close([a, l1, l2, h])

## Admin ops over the wire: a non-admin is refused ("Only the host can do that.", at once and on the server); the
## admin's codes, links, claims and kicks work.
func test_server_mode_admin_ops(t) -> void:
	var port := _free_port(41840)
	var h = _start(t, port, t.tmp_dir + "srv_ops/mp.json", true)
	if h == null:
		return
	var url := "ws://127.0.0.1:%d" % port
	var a = _admin(t, h, url)
	if a == null:
		_close([h])
		return
	var an := Note.new(a)
	var s = _client(SAM_KEY)
	var sp := Probe.new(s)
	var why := _join([h, a], s, sp, url, h.code, "Sam")
	t.check(sp.sim != null and s.my_pid == 1, "Sam joins as colony 1: '%s'" % why)
	if sp.sim == null:
		_close([s, a, h])
		return
	t.check(s.server_mode() and not s.is_admin(), "Sam: server, not admin")
	t.check(s.kick(0) == "The host cannot remove themselves." and s.new_link(1) == Session.NOT_ADMIN and s.rotate_code() == ""
		and s.stop_server() == Session.NOT_ADMIN, "Sam's admin ops are refused at once")
	var sn := Note.new(s)
	var old: String = h.code
	s._send_client({"t": "admin", "op": "rotate_code", "pid": -1, "id": ""})
	t.check(_answer([h, a, s], sn, "rotate_code") == Session.NOT_ADMIN, "the server refuses Sam too")
	t.check(h.code == old, "the invite code is unchanged")
	# The admin.
	t.check(a.rotate_code() == "", "asked")
	t.check(_answer([h, a, s], an, "rotate_code") == "", "rotated")
	_pump([h, a, s], func(): return a.code == h.code, 2000)
	t.check(h.code != old and a.code == h.code, "new invite code, the admin sees it")
	a.new_link(1)
	t.check(_answer([h, a, s], an, "new_link") == "", "a link code for Sam's colony")
	_pump([h, a, s], func(): return not a.link_info(1).is_empty(), 2000)
	t.check(String(a.link_info(1).get("code", "")) == String(h.link_info(1).get("code", "")) and h.link_info(1).size() > 0,
		"the admin sees it")
	a.cancel_link(1)
	t.check(_answer([h, a, s], an, "cancel_link") == "" and h.link_info(1).is_empty(), "cancelled")
	a.new_claim(1)
	t.check(_answer([h, a, s], an, "new_claim") == "" and not h.claim_info(1).is_empty(), "a claim code")
	_pump([h, a, s], func(): return not a.claim_info(1).is_empty(), 2000)
	t.check(String(a.claim_info(1).get("code", "")) == String(h.claim_info(1).get("code", "")), "the admin sees it")
	a.cancel_claim(1)
	t.check(_answer([h, a, s], an, "cancel_claim") == "" and h.claim_info(1).is_empty(), "claim cancelled")
	a.kick(0)
	t.check(_answer([h, a, s], an, "kick") == "The host cannot remove themselves.", "the admin can't kick itself")
	a.kick(1)
	t.check(_answer([h, a, s], an, "kick") == "", "Sam kicked")
	_pump([h, a, s], func(): return sp.ended != "", 3000)
	t.check(sp.ended == "Removed by the host", "Sam is told: '%s'" % sp.ended)
	_pump([h, a], func(): return not bool(h.ls.sim.players[1].present), 3000)
	t.check(not bool(h.ls.sim.players[1].present), "Sam's colony is offline")
	_run([h, a], 10)
	_equal(t, h, a, "after the admin ops")
	_close([s, a, h])

## Normal hosting is unchanged: the host's own key is refused, colony 0 can't be linked or claimed (not even with
## codes planted in mp.json), a key linked to colony 0 is refused, and players get no server/admin in the welcome.
func test_server_mode_normal_host_refuses(t) -> void:
	var port := _free_port(41850)
	var h = _start(t, port, t.tmp_dir + "srv_normal/mp.json", false)
	if h == null:
		return
	var url := "ws://127.0.0.1:%d" % port
	t.check(h.is_admin() and not h.server_mode(), "a normal host is the admin, not a server")
	t.check(_refused([h], url, HOST_KEY, h.code, "") == OWN_KEY, "the host's own key is refused")
	t.check(h.new_link(0) == "The host's colony can be linked only when the world runs as a server.",
		"colony 0 can't be linked")
	t.check(h.stop_server() == "This world is not running as a server.", "no stop on a normal host")
	h.wm.set_link(0, "LNKZ-ZERO", h._now())
	t.check(_refused([h], url, ODD_KEY, "", "LNKZ-ZERO") == HOST_COLONY, "a planted link code for colony 0")
	h.wm.cancel_link(0)
	h.wm.set_claim(0, "CLMZ-ZERO", h._now())
	t.check(_refused([h], url, ODD_KEY, "", "CLMZ-ZERO") == WRONG, "a planted claim code for colony 0")
	h.wm.cancel_claim(0)
	h.wm.take_link(0, _h(LINK_KEY), h._now())
	t.check(_refused([h], url, LINK_KEY, h.code, "") == HOST_COLONY, "a key linked to colony 0 (from server mode)")
	var s = _client(SAM_KEY)
	var sp := Probe.new(s)
	var why := _join([h], s, sp, url, h.code, "Sam")
	t.check(sp.sim != null and s.my_pid == 1, "Sam joins as colony 1: '%s'" % why)
	t.check(not s.server_mode() and not s.is_admin(), "the welcome has no server/admin")
	t.check(s.new_link(1) == Session.NOT_ADMIN and s.kick(0) == "The host cannot remove themselves."
		and s.new_claim(1) == "Only the host can move a colony.", "a client is no admin (old messages kept)")
	if sp.sim != null:
		_run([h, s], 10)
		_equal(t, h, s, "normal hosting")
	_close([s, h])

## The server runs no turns with nobody here, resumes when a player joins, and stops again when they leave.
func test_server_mode_idle_until_someone_joins(t) -> void:
	var port := _free_port(41860)
	var h = _start(t, port, t.tmp_dir + "srv_idle/mp.json", true)
	if h == null:
		return
	var url := "ws://127.0.0.1:%d" % port
	_pump([h], func(): return false, 300)
	var t0: int = h.ls.turn
	_pump([h], func(): return false, 400)
	t.check(h.idle() and h.ls.turn == t0, "no turns with zero clients: %d -> %d" % [t0, h.ls.turn])
	var s = _client(SAM_KEY)
	var sp := Probe.new(s)
	var why := _join([h], s, sp, url, h.code, "Sam")
	t.check(sp.sim != null and s.my_pid == 1, "Sam joins as colony 1: '%s'" % why)
	if sp.sim == null:
		_close([s, h])
		return
	t.check(not h.idle(), "not idle with a player")
	_run([h, s], 20)
	t.check(h.ls.turn >= t0 + 20, "turns run again: %d -> %d" % [t0, h.ls.turn])
	_equal(t, h, s, "Sam on a server")
	_close([s])
	_pump([h], func(): return not bool(h.ls.sim.players[1].present), 3000)
	t.check(not bool(h.ls.sim.players[1].present), "Sam's colony goes offline")
	_pump([h], func(): return h.idle(), 1000)
	var t1: int = h.ls.turn
	_pump([h], func(): return false, 400)
	t.check(h.idle() and h.ls.turn == t1, "idle again once empty: %d -> %d" % [t1, h.ls.turn])
	_close([h])

## The admin's stop: every player is told "The server was stopped." and the server emits stop_requested.
func test_server_mode_stop(t) -> void:
	var port := _free_port(41870)
	var h = _start(t, port, t.tmp_dir + "srv_stop/mp.json", true)
	if h == null:
		return
	var url := "ws://127.0.0.1:%d" % port
	var stopped := [false]
	h.stop_requested.connect(func(): stopped[0] = true)
	var a = _admin(t, h, url)
	if a == null:
		_close([h])
		return
	var apr := Probe.new(a)
	var s = _client(SAM_KEY)
	var sp := Probe.new(s)
	_join([h, a], s, sp, url, h.code, "Sam")
	t.check(a.stop_server() == "", "the admin asks to stop")
	_pump([h, a, s], func(): return stopped[0] and apr.ended != "" and sp.ended != "", 4000)
	t.check(stopped[0], "stop_requested")
	t.check(apr.ended == STOPPED and sp.ended == STOPPED, "everyone is told: '%s' / '%s'" % [apr.ended, sp.ended])
	_close([s, a, h])

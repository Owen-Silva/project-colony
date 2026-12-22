extends RefCounted
## Claims (net/MP_CONTRACT.md "Move a colony to a new PC"): the host makes a one-time claim code for one colony; a
## hello carrying it binds that colony to a new player key and the old key is refused afterwards. WebSocket tests run
## real host and client Sessions over ws://127.0.0.1 in this process (OS-picked ports; keys fixed per player; mp.json in
## t.tmp_dir). Pure tests cover mp.json (pending claims kept, an mp.json from before claims still loads) and the
## Players panel's Move to new PC button and Claims rows (a fake session).

const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Session = preload("res://net/session.gd")
const WorldMp = preload("res://net/world_mp.gd")
const NetPorts = preload("res://tests/net_ports.gd")
const Contract = preload("res://ui/contract.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")

const HOST_KEY := "host-key-0123456789abcdef"
const SAM_KEY := "sam-key-0123456789abcdef"
const BOB_KEY := "bob-key-0123456789abcdef"
const ANN_KEY := "ann-key-0123456789abcdef"
const NEW_KEY := "sam-new-pc-key-0123456789abcdef"
const ODD_KEY := "odd-key-0123456789abcdef"

const WRONG := "Wrong claim code. Check it, or ask the host for a new one (each code works once)."
const EXPIRED := "That claim code has expired. Ask the host for a new one."
const MOVED := "The host moved your colony to another PC. Ask the host if that was a mistake."
const MOVED_LIVE := "The host moved your colony to another PC."
const TAKEN := "This PC already has a colony in this world, so it can't take another one."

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

static func _has_wp(pl, name: String) -> bool:
	for w in pl.explore.waypoints:
		if String(w.get("name", "")) == name:
			return true
	return false

# --- WebSocket helpers (as tests/test_mp_net.gd) -------------------------------------------------------------------

## Lane flaky-tests: a port the OS says is free, retried on a bind failure (tests/net_ports.gd), not the fixed
## per-PID 50000-51999 (inside Linux's ephemeral range: another socket could hold it). The port is NetPorts.port_of(h).
func _host(t, mp: String):
	var s = Sim.new()
	s.new_game(515)
	var h = Session.new()
	h.log_lines = false
	h.key_override = HOST_KEY
	h.mp_path = mp
	var err: String = NetPorts.start_host(h, s, "Owen")
	t.check(err == "", "host listens on %d: %s" % [NetPorts.port_of(h) if err == "" else -1, err])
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

## Start a join (optionally with a claim code) and pump until the world arrives or the session ends.
func _join(sessions: Array, c, pr: Probe, url: String, code: String, name: String, claim := "") -> String:
	var err: String = c.start_join(url, code, name, "", claim)
	if err != "":
		return err
	_pump(sessions + [c], func(): return pr.sim != null or pr.ended != "", 6000)
	return pr.ended

## A join that must be refused: returns the reason ("" = it got in, which the caller reports).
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
			x.tick(0.0)
		OS.delay_usec(500)

## n more host turns (nobody driving).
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

## Sam joins as colony 1 with SAM_KEY, leaves a waypoint "Sam mark" and (unless stay) leaves. Returns Sam's open
## session when stay, else the host; null on failure.
func _sam(t, h, url: String, stay := false):
	var c = _client(SAM_KEY)
	var pr := Probe.new(c)
	var why := _join([h], c, pr, url, h.code, "Sam")
	t.check(pr.sim != null and c.my_pid == 1, "Sam joined as colony 1: pid %d '%s'" % [c.my_pid, why])
	if pr.sim == null:
		_close([c])
		return null
	var home: Vector2i = c.ls.sim.players[1].colony.home
	c.ls.local_command(Commands.waypoint_add(c.ls.sim.tick, home.x + 2, home.y - 2, "Sam mark", 1))
	_run([h, c], Lockstep.INPUT_DELAY * 2 + 10)
	t.check(_has_wp(h.ls.sim.players[1], "Sam mark"), "Sam's waypoint is on the host")
	if stay:
		return c
	_close([c])
	_pump([h], func(): return not bool(h.ls.sim.players[1].present), 3000)
	t.check(not bool(h.ls.sim.players[1].present), "Sam's colony is offline")
	return h

# --- WebSocket -----------------------------------------------------------------------------------------------------

## The whole move: Sam's colony gets a claim code, a new PC (new key) joins with only that code and plays colony 1
## (names, buildings, waypoint kept; Rejoin code handed over); mp.json maps the new key; the old key is refused with
## the moved reason (even with the invite code); the used code is refused; the new key rejoins without a code.
func test_mp_claim_websocket_happy_path(t) -> void:
	var mp: String = t.tmp_dir + "claim_happy/mp.json"
	var h = _host(t, mp)
	if h == null:
		return
	var port: int = NetPorts.port_of(h)
	var url := "ws://127.0.0.1:%d" % port
	if _sam(t, h, url) == null:
		_close([h])
		return
	var nb: int = h.ls.sim.players[1].colony.buildings.size()
	var npop: int = h.ls.sim.players[1].colony.population()
	t.check(h.new_claim(1) == "", "host makes a claim code for colony 1")
	var info: Dictionary = h.claim_info(1)
	var cc := String(info.get("code", ""))
	t.check(Session.normalize_code(cc).length() == 8 and cc != h.code, "an 8-character code, not the invite: '%s'" % cc)
	t.check(int(info.get("expires", 0)) - WorldMp.now() > WorldMp.CLAIM_TTL - 60, "works for 24 h: %s" % [info])
	t.check(String(h.players_info()[1].get("claim", "")) == cc, "players_info shows the host the claim")
	var mid = WorldMp.new()
	mid.open(mp)
	t.check(String(mid.claim_of(1, WorldMp.now()).get("code", "")) == cc, "the pending claim is in mp.json")
	# The new PC: new key, no invite code, lower-case claim code without the dash.
	var c = _client(NEW_KEY)
	var pr := Probe.new(c)
	var why := _join([h], c, pr, url, "", "Whoever", cc.to_lower().replace("-", ""))
	t.check(pr.sim != null and c.my_pid == 1, "the new PC plays colony 1: pid %d '%s'" % [c.my_pid, why])
	if pr.sim == null:
		_close([h, c])
		return
	t.check(c.my_name == "Sam" and h.ls.sim.players.size() == 2, "it keeps Sam's name, no new colony: '%s', %d colonies"
		% [c.my_name, h.ls.sim.players.size()])
	t.check(c.code == h.code, "the welcome hands over the invite code for Rejoin: '%s'" % c.code)
	_run([h, c], 30)
	var hs = h.ls.sim
	t.check(bool(hs.players[1].present) and bool(c.ls.sim.players[1].present), "Sam's hero is back on both machines")
	t.check(hs.players[1].colony.buildings.size() >= nb and hs.players[1].colony.population() > 0 and _has_wp(hs.players[1], "Sam mark"),
		"colony intact: %d buildings (had %d), %d people (had %d), waypoint kept" % [hs.players[1].colony.buildings.size(),
			nb, hs.players[1].colony.population(), npop])
	_equal(t, h, c, "after the claim join")
	t.check(h.claim_info(1).is_empty() and String(h.players_info()[1].get("claim", "")) == "", "the claim is used up")
	var disk = WorldMp.new()
	disk.open(mp)
	t.check(disk.pid_of(Session.PlayerId.labelled(NEW_KEY).id) == 1 and disk.pid_of(Session.PlayerId.labelled(SAM_KEY).id) == -1,
		"mp.json: the new key owns colony 1, the old one nothing")
	t.check(disk.was_moved(Session.PlayerId.labelled(SAM_KEY).id) and disk.claims.is_empty(), "mp.json: old key moved, no claims left")
	# The old PC: refused with the reason, with or without the invite code.
	for code in ["", h.code]:
		var w := _refused([h, c], url, SAM_KEY, code, "")
		t.check(w == MOVED, "old key refused (code '%s'): '%s'" % [code, w])
	# The used code works once.
	var w2 := _refused([h, c], url, ANN_KEY, h.code, cc)
	t.check(w2 == WRONG, "a used claim code is refused: '%s'" % w2)
	t.check(h.ls.sim.players.size() == 2, "no colony made by the refusals")
	# The new PC rejoins by key alone.
	_close([c])
	_pump([h], func(): return not bool(h.ls.sim.players[1].present), 3000)
	c = _client(NEW_KEY)
	pr = Probe.new(c)
	why = _join([h], c, pr, url, "", "Whoever")
	t.check(pr.sim != null and c.my_pid == 1 and c.my_name == "Sam", "the new PC rejoins colony 1 by key: pid %d '%s'" % [c.my_pid, why])
	if pr.sim != null:
		_equal(t, h, c, "after the rejoin")
	_close([h, c])

## The old PC still online when the claim is used: it is refused ("moved") and dropped, the new PC plays on.
func test_mp_claim_websocket_drops_old_pc(t) -> void:
	var h = _host(t, t.tmp_dir + "claim_live/mp.json")
	if h == null:
		return
	var port: int = NetPorts.port_of(h)
	var url := "ws://127.0.0.1:%d" % port
	var old = _sam(t, h, url, true)
	if old == null:
		_close([h])
		return
	var opr := Probe.new(old)   # (a second listener on the same session: only `ended` matters here)
	t.check(h.new_claim(1) == "", "claim made while Sam is online")
	var c = _client(NEW_KEY)
	var pr := Probe.new(c)
	var why := _join([h, old], c, pr, url, "", "Sam", String(h.claim_info(1).code))
	t.check(pr.sim != null and c.my_pid == 1, "the new PC plays colony 1: pid %d '%s'" % [c.my_pid, why])
	_pump([h, old, c], func(): return opr.ended != "", 3000)
	t.check(opr.ended == MOVED_LIVE, "the old PC is told and dropped: '%s'" % opr.ended)
	var online := 0
	for p in h.players_info():
		if bool(p.online):
			online += 1
	t.check(online == 2 and h.ls.sim.players.size() == 2, "host + one Sam online, two colonies: %d online" % online)
	if pr.sim != null:
		_run([h, c], 20)
		t.check(bool(h.ls.sim.players[1].present), "Sam's hero stays in the world")
		_equal(t, h, c, "after the live move")
	_close([old, h, c])

## Wrong, replaced, expired and cancelled codes are all refused; Sam's own key is untouched by any of it.
func test_mp_claim_websocket_wrong_expired_replaced_cancelled(t) -> void:
	var h = _host(t, t.tmp_dir + "claim_bad/mp.json")
	if h == null:
		return
	var port: int = NetPorts.port_of(h)
	var url := "ws://127.0.0.1:%d" % port
	if _sam(t, h, url) == null:
		_close([h])
		return
	t.check(_refused([h], url, NEW_KEY, "", "ZZZZ-ZZZZ") == WRONG, "a made-up code is refused")
	t.check(_refused([h], url, NEW_KEY, h.code, "ABC") != "", "a short claim code never gets in")
	var sc = _client(NEW_KEY)
	var serr: String = sc.start_join(url, "", "Sam", "", "ABC")
	sc.free()
	t.check(serr == "A claim code has 8 letters and numbers.", "start_join checks the claim code's length: '%s'" % serr)
	# A new code replaces the old one.
	t.check(h.new_claim(1) == "", "first claim")
	var c1 := String(h.claim_info(1).code)
	t.check(h.new_claim(1) == "", "second claim")
	var c2 := String(h.claim_info(1).code)
	t.check(c1 != c2, "a new code: %s -> %s" % [c1, c2])
	t.check(_refused([h], url, NEW_KEY, "", c1) == WRONG, "the replaced code is refused")
	# Expired: past the 24 h, by the host's clock.
	var exp_at := int(h.claim_info(1).expires)
	h.clock_override = exp_at
	t.check(h.claim_info(1).is_empty() and String(h.players_info()[1].claim) == "", "an expired claim no longer shows")
	t.check(_refused([h], url, NEW_KEY, "", c2) == EXPIRED, "an expired code is refused with its own reason")
	h.clock_override = exp_at - 1
	t.check(String(h.claim_info(1).get("code", "")) == c2, "one second earlier it still works")
	h.clock_override = -1
	# Cancel.
	t.check(h.new_claim(1) == "", "third claim")
	var c3 := String(h.claim_info(1).code)
	t.check(h.cancel_claim(1) == "", "cancel")
	t.check(h.claim_info(1).is_empty() and String(h.players_info()[1].claim) == "", "nothing shows after cancel")
	t.check(h.cancel_claim(1) == "That colony has no claim code.", "cancel twice: '%s'" % h.cancel_claim(1))
	t.check(_refused([h], url, NEW_KEY, "", c3) == WRONG, "a cancelled code is refused")
	t.check(h.wm.pid_of(Session.PlayerId.labelled(NEW_KEY).id) == -1 and h.ls.sim.players.size() == 2, "no refusal took a colony")
	# Sam's own PC is untouched.
	var c = _client(SAM_KEY)
	var pr := Probe.new(c)
	var why := _join([h], c, pr, url, "", "Sam")
	t.check(pr.sim != null and c.my_pid == 1, "Sam still rejoins colony 1: pid %d '%s'" % [c.my_pid, why])
	_close([h, c])

## The host's colony can't be claimed (not even with a code planted for pid 0); a banned key can't claim; a key that
## already has a landed colony can't take a second; only the host makes claims.
func test_mp_claim_websocket_host_banned_taken(t) -> void:
	var h = _host(t, t.tmp_dir + "claim_guard/mp.json")
	if h == null:
		return
	var port: int = NetPorts.port_of(h)
	var url := "ws://127.0.0.1:%d" % port
	t.check(h.new_claim(0) == "The host's own colony can't be moved.", "host colony: '%s'" % h.new_claim(0))
	t.check(h.new_claim(1) == "That colony has not joined yet.", "unlanded colony: '%s'" % h.new_claim(1))
	h.wm.set_claim(0, "HHHH-JJJJ", WorldMp.now())   # planted straight into mp.json: still never hands out colony 0
	t.check(_refused([h], url, NEW_KEY, "", "HHHH-JJJJ") == WRONG, "a code for colony 0 is refused")
	h.wm.cancel_claim(0)
	var sam = _sam(t, h, url, true)
	if sam == null:
		_close([h])
		return
	t.check(sam.new_claim(1) == "Only the host can move a colony." and sam.claim_info(1).is_empty(), "a client can't make claims")
	var players: Array = []
	for pair in [[BOB_KEY, "Bob"], [ANN_KEY, "Ann"]]:
		var c = _client(pair[0])
		var pr := Probe.new(c)
		var why := _join([h, sam] + players, c, pr, url, h.code, pair[1])
		t.check(pr.sim != null, "%s joined: '%s'" % [pair[1], why])
		players.append(c)
	t.check(h.ls.sim.players.size() == 4, "four colonies: %d" % h.ls.sim.players.size())
	t.check(h.new_claim(2) == "", "claim for Bob's colony")
	var cb := String(h.claim_info(2).code)
	t.check(h.ban(1) == "", "ban Sam")
	_close([sam])
	var all: Array = [h] + players
	t.check(_refused(all, url, SAM_KEY, "", cb) == "You can't join this world", "a banned key can't claim")
	t.check(_refused(all, url, ANN_KEY, "", cb) == TAKEN, "Ann (colony 3) can't take Bob's colony too")
	t.check(String(h.claim_info(2).get("code", "")) == cb, "the refusals left Bob's claim pending")
	t.check(h.wm.pid_of(Session.PlayerId.labelled(BOB_KEY).id) == 2 and h.wm.pid_of(Session.PlayerId.labelled(ANN_KEY).id) == 3, "locks unchanged")
	_close(all)

# --- mp.json ------------------------------------------------------------------------------------------------------

## Pending claims and moved keys survive a reopen (a new host session) with everything else; expiry still applies.
func test_mp_claim_world_mp_keeps_pending_claims(t) -> void:
	var path: String = t.tmp_dir + "claim_wm/mp.json"
	var a = WorldMp.new()
	a.open(path)
	a.set_code("ABCD-EFGH")
	var sam: String = Session.PlayerId.labelled(SAM_KEY).id
	var bob: String = Session.PlayerId.labelled(BOB_KEY).id
	var nk: String = Session.PlayerId.labelled(NEW_KEY).id
	a.lock(sam, 1)
	a.lock(bob, 2)
	a.lock(Session.PlayerId.labelled(ANN_KEY).id, 3)
	a.ban(Session.PlayerId.labelled(ODD_KEY).id)
	a.set_claim(1, "KLMN-PQRS", 1000)
	a.set_claim(2, "TUVW-XYZ2", 1000)
	a.take_claim(2, nk)                       # Bob moved to a new PC
	var b = WorldMp.new()
	b.open(path)
	t.check(b.code == "ABCD-EFGH" and b.created == a.created, "code and created kept")
	t.check(b.pid_of(sam) == 1 and b.pid_of(nk) == 2 and b.pid_of(bob) == -1 and b.pid_of(Session.PlayerId.labelled(ANN_KEY).id) == 3,
		"locks kept: %s" % [b.players])
	t.check(b.is_banned(Session.PlayerId.labelled(ODD_KEY).id) and b.banned.size() == 1, "ban kept")
	t.check(b.claims.size() == 1 and b.claims.has(1), "the pending claim is kept (pid as int): %s" % [b.claims])
	t.check(String(b.claim_of(1, 1000).get("code", "")) == "KLMN-PQRS" and int(b.claim_of(1, 1000).expires) == 1000 + WorldMp.CLAIM_TTL,
		"claim kept: %s" % [b.claim_of(1, 1000)])
	t.check(b.claim_pid("KLMNPQRS", 1000) == 1 and b.claim_pid("KLMNPQRS", 1000 + WorldMp.CLAIM_TTL) == -2
		and b.claim_pid("TUVWXYZ2", 1000) == -1 and b.claim_pid("", 1000) == -1, "claim_pid: found, expired, used, empty")
	t.check(b.was_moved(bob) and not b.was_moved(nk) and not b.was_moved(sam), "moved: only Bob's old key")
	b.cancel_claim(1)
	var c = WorldMp.new()
	c.open(path)
	t.check(c.claims.is_empty() and c.pid_of(sam) == 1, "a cancel is saved too")

## An mp.json written before claims (no "claims", no "moved") loads with none and its locks intact.
func test_mp_claim_old_mp_json_loads(t) -> void:
	var path: String = t.tmp_dir + "claim_old/mp.json"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var sam: String = Session.PlayerId.labelled(SAM_KEY).id
	var bad: String = Session.PlayerId.labelled(ODD_KEY).id
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify({"code": "WXYZ-2345", "players": {sam: 1}, "banned": [bad], "created": 1700000000}))
	f.close()
	var w = WorldMp.new()
	w.open(path)
	t.check(w.claims.is_empty() and w.moved.is_empty(), "no claims, nothing moved")
	t.check(w.code == "WXYZ-2345" and w.pid_of(sam) == 1 and w.is_banned(bad) and w.created == 1700000000,
		"the rest loads: %s %s" % [w.code, w.players])
	t.check(not w.was_moved(sam) and w.claim_pid("WXYZ2345", 0) == -1, "the invite code is not a claim code")
	w.set_claim(1, "ABCD-EFGH", 5)
	var v = WorldMp.new()
	v.open(path)
	t.check(v.claim_pid("ABCDEFGH", 5) == 1 and v.pid_of(sam) == 1, "and saves claims from then on")

# --- Players panel -------------------------------------------------------------------------------------------------

## Stands in for the host session: roster_changed, role, code, my_pid, players_info() plus the claim calls.
class FakeSession extends RefCounted:
	signal roster_changed
	var role := "host"
	var code := "ABCD-1234"
	var my_pid := 0
	var list: Array = []
	var claims := {}
	var calls: Array = []
	func players_info() -> Array:
		var out := list.duplicate(true)
		for p in out:
			p["claim"] = String(claims.get(int(p.pid), "")) if role == "host" else ""
		return out
	func kick(_pid: int) -> String:
		return ""
	func ban(_pid: int) -> String:
		return ""
	func rotate_code() -> String:
		return code
	func new_claim(pid: int) -> String:
		calls.append(["claim", pid])
		if pid == 0:
			return "The host's own colony can't be moved."
		claims[pid] = "QRST-%04d" % (1000 + calls.size())
		roster_changed.emit()
		return ""
	func claim_info(pid: int) -> Dictionary:
		return {"code": claims[pid], "expires": 0} if claims.has(pid) else {}
	func cancel_claim(pid: int) -> String:
		calls.append(["cancel", pid])
		if not claims.erase(pid):
			return "That colony has no claim code."
		roster_changed.emit()
		return ""

static func _p(pid: int, nm: String, on: bool, host := false, banned := false) -> Dictionary:
	return {"pid": pid, "name": nm, "civ": "Civ%d" % pid, "color": pid, "online": on, "host": host, "me": host,
		"banned": banned}

func scene_test_mp_claim_panel(t) -> void:
	var s := FakeSession.new()
	s.list = [_p(0, "Owen", true, true), _p(1, "Sam", false), _p(2, "Mia", true), _p(3, "Leo", false, false, true)]
	var p = PlayersPanel.new()
	t.root.add_child(p)
	p.open(s)
	t.check(p.buttons.has("move_1") and p.buttons.has("move_2"), "Move to new PC on other players' rows")
	t.check(not p.buttons.has("move_0") and not p.buttons.has("move_3"), "none on the host's own row or a banned row")
	t.check(not p.claim_box.visible, "no Claims box before a claim")
	p.buttons["move_1"].pressed.emit()
	t.check(s.calls == [["claim", 1]], "Move calls new_claim: %s" % [s.calls])
	var code := String(s.claims.get(1, ""))
	t.check(p.claim_box.visible and p.claim_box.has_node("Claim_1"), "a Claims row for Sam")
	if p.claim_box.has_node("Claim_1"):
		t.check(String(p.claim_box.get_node("Claim_1/ClaimCode").text) == code, "the row shows the code '%s'" % code)
	t.check(p.claim_of(1) == code and p.msg_label.text.contains(code), "the message names the code: %s" % p.msg_label.text)
	t.check(p.buttons.has("claim_copy_1") and p.buttons.has("claim_cancel_1") and not p.buttons.has("claim_copy_2"),
		"Copy and Cancel for Sam's claim only")
	t.check(p.move_player(0) != "" and s.claims.size() == 1, "the host's colony gives a message, no claim")
	p.buttons["claim_cancel_1"].pressed.emit()
	t.check(s.calls[-1] == ["cancel", 1] and s.claims.is_empty(), "Cancel calls cancel_claim: %s" % [s.calls])
	t.check(not p.claim_box.visible and not p.buttons.has("claim_cancel_1"), "the Claims box goes away")
	p.close()
	# A client never sees Move or claims.
	s.role = "client"
	s.my_pid = 2
	s.list[0].me = false
	s.list[2].me = true
	s.claims[1] = "ABCD-WXYZ"
	p.open(s)
	var any := false
	for k in p.buttons.keys():
		if String(k).begins_with("move_") or String(k).begins_with("claim_"):
			any = true
	t.check(not any and not p.claim_box.visible, "a client sees no Move or claim codes")
	t.check(p.move_player(1) != "" and s.calls.size() == 3, "client Move never reaches the session: %s" % [s.calls])
	p.queue_free()
	Contract.unbind_net()
	Contract.me_override = -1
	PlayersPanel.removed_pids.clear()

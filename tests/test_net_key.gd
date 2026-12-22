extends RefCounted
## Lane net-key: joining with a signature: hello -> prove -> proof, and moving colonies off old keys. All loopback, all
## keys made here.

const Rig = preload("res://tests/net_rig.gd")
const Session = preload("res://net/session.gd")
const WorldMp = preload("res://net/world_mp.gd")
const PlayerId = preload("res://net/player_id.gd")
const DevBuild = preload("res://game/dev_build.gd")

const SAM := "netkey-sam"
const EVE := "netkey-eve"
const OLD := "netkey-old-key-0123456789abcdef0123456789"
const OLD_PC := "netkey-old-laptop-0123456789abcdef0123456"
const HERE := "play.example.org"

static func _id(label: String) -> String:
	return PlayerId.labelled(label).id

static func _nonce(x) -> String:
	return String(x.got[0].nonce) if not x.got.is_empty() and String(x.got[0].t) == "prove" else ""

static func _flipped(m: Dictionary) -> Dictionary:
	m.sig = ("1" if String(m.sig)[0] == "0" else "0") + String(m.sig).substr(1)
	return m

## x (greeted) sends proof m; what the host says then: "" = in (who), else the refusal or "(hung up)".
func _say(r, x, m) -> String:
	x.got.clear()
	x.say(m)
	r.pump(func(): return not x.got.is_empty() or x.closed(), 3000)
	if not x.got.is_empty() and String(x.got[0].t) == "who":
		return ""
	return x.why() if x.why() != "" else "(hung up)"

## A world where colony 1 is Sam's, still under the old key's entry.
func _old_world(t, name: String, server := false):
	var r = Rig.new(t, name, server)
	if r.h == null:
		return null
	var c = r.join(SAM, "Sam")
	t.check(r.inside(c) and c.my_pid == 1, "Sam has colony 1: '%s'" % r.ended(c))
	r.leave(c)
	r.wait(100)
	r.h.wm.players.erase(_id(SAM))
	r.h.wm.lock(OLD.sha256_text(), 1)
	return r

func test_net_key_proof(t) -> void:
	var r = Rig.new(t, "nk_proof")
	if r.h == null:
		return
	r.h.own_addresses = [HERE]
	var me = PlayerId.labelled(SAM)
	var hi: Dictionary = r.hello(SAM, r.h.code)
	var x = r.greet(hi)
	var n1 := _nonce(x)
	t.check(PlayerId.is_hex(n1, 64) and x.got[0].keys().size() == 2, "the host asks for a proof, and says nothing else")
	var good: Dictionary = me.proof(n1, HERE)
	t.check(_say(r, x, good) == "", "the right key gets in")
	x.got.clear()
	x.say(good)
	r.wait(200)
	t.check(x.got.is_empty() and not x.closed(), "the same proof again on this connection: nothing")
	var seen := {n1: true}
	var tries := {
		"a used proof on another connection": func(_n): return good,
		"another key's signature": func(n): return PlayerId.labelled(EVE).proof(n, HERE),
		"signed for another address, saying this one": func(n): return me.proof(n, "evil.example.org").merged({"addr": HERE}, true),
		"a flipped signature": func(n): return _flipped(me.proof(n, HERE)),
		"an address with its scheme": func(n): return me.proof(n, "wss://" + HERE),
	}
	for what in tries:
		x = r.greet(hi)
		var n := _nonce(x)
		t.check(n != "" and not seen.has(n), "%s: a new nonce" % what)
		seen[n] = true
		t.check(_say(r, x, tries[what].call(n)) == Session.BAD_KEY, "%s: refused: '%s'" % [what, x.why()])
	x = r.greet(hi)
	t.check(_say(r, x, me.proof(_nonce(x), "evil.example.org")) == Session.WRONG_ADDRESS, "signed for another server: '%s'" % x.why())
	# a proof for one connection's nonce, sent on another that is open at the same time
	var a = r.greet(hi)
	var b = r.greet(hi)
	t.check(_say(r, b, me.proof(_nonce(a), HERE)) == Session.BAD_KEY, "another connection's proof: '%s'" % b.why())
	t.check(_say(r, a, me.proof(_nonce(a) if _nonce(a) != "" else "", HERE)) == "", "that connection's own is still good")
	for ad in ["localhost:1234", "127.0.0.1"]:
		x = r.greet(hi)
		t.check(_say(r, x, me.proof(_nonce(x), ad)) == "", "from this PC (%s): in" % ad)
	r.stop()

func test_net_key_malformed(t) -> void:
	var r = Rig.new(t, "nk_malformed")
	if r.h == null:
		return
	var me = PlayerId.labelled(SAM)
	var hi: Dictionary = r.hello(SAM, r.h.code)
	for field in ["addr", "sig", "old"]:
		for v in [5, [], {}, null, true, "", "zz", "0".repeat(511), "g".repeat(512), "0".repeat(513), "-"]:
			var x = r.greet(hi)
			var m: Dictionary = me.proof(_nonce(x), "127.0.0.1")
			m[field] = v
			t.check(_say(r, x, m) == Session.BAD_KEY, "proof with %s = %s: '%s'" % [field, str(v).left(12), x.why()])
		if field != "old":
			var x = r.greet(hi)
			var m: Dictionary = me.proof(_nonce(x), "127.0.0.1")
			m.erase(field)
			t.check(_say(r, x, m) == Session.BAD_KEY, "proof without %s: '%s'" % [field, x.why()])
	for pub in ["", "x", me.pub.left(300), me.key.save_to_string(false), "-----BEGIN PUBLIC KEY-----\n-----END PUBLIC KEY-----\n"]:
		var x = r.greet(hi.merged({"pub": pub}, true))
		t.check(x.why() == Session.BAD_KEY, "no such key: '%s'" % x.why())
	# the order of the messages
	var y = r.raw()
	r.pump(func(): return y.open(), 3000)
	t.check(_say(r, y, me.proof(PlayerId.new_nonce(), "127.0.0.1")) == "(hung up)", "a proof before the hello")
	for m in [hi, {"t": "names", "name": "Sam", "civ": "Samland"}, {"t": "ping", "ms": 1}, [1], "proof"]:
		y = r.greet(hi)
		t.check(_nonce(y) != "" and _say(r, y, m) == "(hung up)", "%s instead of a proof" % str(m).left(20))
	r.pump(func(): return r.h._peers.is_empty(), 3000)
	t.check(r.h._peers.is_empty() and r.h.ls.host_next_pid() == 1, "nobody is left and no colony was made")
	r.stop()

## Nothing about the world is said or looked up before the proof: a wrong and a right code read the same.
func test_net_key_nothing_before_the_proof(t) -> void:
	var r = _old_world(t, "nk_before")
	if r == null:
		return
	r.h.wm.banned.append(_id(EVE))
	var sizes := {}
	for hi in [r.hello(SAM, r.h.code), r.hello(SAM, "AAAA-AAAA"), r.hello(EVE, ""), r.hello(Rig.HOST_KEY, "")]:
		var x = r.greet(hi)
		t.check(_nonce(x) != "", "asked for a proof, whoever it is")
		sizes[JSON.stringify(x.got).length()] = true
	t.check(sizes.size() == 1, "and in the same words: %s" % [sizes.keys()])
	for p in r.h._peers.values():
		t.check(String(p.kh) == "" and int(p.pid) < 0, "nobody is anyone yet")
	r.stop()

func test_net_key_old_colony_moves_once(t) -> void:
	var r = _old_world(t, "nk_old")
	if r == null:
		return
	var hash := OLD.sha256_text()
	t.check(r.h.old_keys() == {"on": true, "pids": [1]}, "the admin sees colony 1 on an old key: %s" % [r.h.old_keys()])
	var eve = r.join(EVE, "Eve", Rig.NO_CODE, "not-that-old-key-0123456789abcdef0123")
	t.check(r.ended(eve) == Session.WRONG_CODE, "another old key moves nothing: '%s'" % r.ended(eve))
	# the public id or the old hash itself, sent as if it were the proof
	for old in [hash, _id(SAM).trim_prefix("id1-")]:
		var x = r.greet(r.hello(EVE, ""))
		t.check(_say(r, x, PlayerId.labelled(EVE).proof(_nonce(x), "127.0.0.1").merged({"old": old}, true)) == Session.WRONG_CODE,
			"a hash is no proof: '%s'" % x.why())
	var c = r.join(SAM, "Sam", Rig.NO_CODE, OLD)
	t.check(r.inside(c) and c.my_pid == 1, "Sam is back in colony 1 without a code: '%s'" % r.ended(c))
	t.check(r.h.wm.pid_of(_id(SAM)) == 1 and not r.h.wm.players.has(hash), "the entry is his id's, the old one is gone")
	t.check(r.h.old_keys().pids.is_empty(), "nobody is on an old key any more")
	var disk = WorldMp.new()
	disk.open(r.h.mp_path)
	t.check(disk.pid_of(_id(SAM)) == 1 and not FileAccess.get_file_as_string(r.h.mp_path).contains(hash), "on disk too")
	eve = r.join(EVE, "Eve", Rig.NO_CODE, OLD)   # the same old key from another PC
	t.check(r.ended(eve) == Session.WRONG_CODE, "it moves nothing twice: '%s'" % r.ended(eve))
	r.leave(c)
	r.wait(100)
	c = r.join(SAM, "Sam", Rig.NO_CODE, OLD)
	t.check(r.inside(c) and c.my_pid == 1, "and Sam just comes back: '%s'" % r.ended(c))
	var all := "\n".join(r.logs)
	for secret in [OLD, hash, _id(SAM), PlayerId.labelled(SAM).pub.substr(100, 40)]:
		t.check(not all.contains(secret), "not in the log")
	r.stop()

func test_net_key_old_ban_and_move(t) -> void:
	var r = _old_world(t, "nk_ban")
	if r == null:
		return
	var hash := OLD.sha256_text()
	r.h.wm.ban(hash)
	var c = r.join(SAM, "Sam", Rig.NO_CODE, OLD)
	t.check(r.ended(c) == "You can't join this world", "a banned old key stays out: '%s'" % r.ended(c))
	t.check(r.h.wm.pid_of(hash) == 1 and r.h.wm.pid_of(_id(SAM)) < 0, "and moves nothing")
	r.h.wm.banned.clear()
	r.h.wm.players.erase(hash)
	r.h.wm.moved.append(hash)
	c = r.join(SAM, "Sam", Rig.NO_CODE, OLD)
	t.check(r.ended(c).contains("moved your colony to another PC"), "an old key whose colony was moved: '%s'" % r.ended(c))
	r.stop()

func test_net_key_linked_pc_moves(t) -> void:
	var r = _old_world(t, "nk_linked", true)
	if r == null:
		return
	r.h.wm.take_link(1, OLD_PC.sha256_text(), 1234567)
	var c = r.join(EVE, "Sam", Rig.NO_CODE, OLD_PC)
	t.check(r.inside(c) and c.my_pid == 1, "the linked PC plays colony 1: '%s'" % r.ended(c))
	t.check(r.h.wm.is_linked(_id(EVE)) and int(r.h.wm.linked[_id(EVE)]) == 1234567 and r.h.wm.linked.size() == 1, "it is still the linked one")
	t.check(r.h.wm.pid_of(OLD.sha256_text()) == 1 and r.h.old_keys().pids == [1], "the first PC has yet to move")
	var pcs: Array = r.h.linked_pcs(1).filter(func(e): return e.linked)
	t.check(pcs.size() == 1 and PlayerId.is_hex(String(pcs[0].id), 8), "its short id in the list: %s" % [pcs])
	t.check(r.h.unlink(1, String(pcs[0].id)) == "" and r.h.wm.pid_of(_id(EVE)) < 0, "and it can be unlinked by it")
	r.stop()

func test_net_key_old_keys_off(t) -> void:
	var r = _old_world(t, "nk_off", true)
	if r == null:
		return
	var admin = r.join(Rig.HOST_KEY, "Owen")
	r.pump(func(): return not admin._admin_info.is_empty(), 3000)
	t.check(admin.old_keys() == {"on": true, "pids": [1]} or admin.old_keys().pids == [1.0], "the admin's client sees it: %s" % [admin.old_keys()])
	admin.set_old_keys(false)
	r.pump(func(): return r.h.wm.old_off, 3000)
	t.check(r.h.wm.old_off and FileAccess.get_file_as_string(r.h.mp_path).contains("\"old_off\": true"), "switched off, and saved")
	var c = r.join(SAM, "Sam", r.h.code, OLD)
	t.check(r.ended(c) == Session.OLD_KEY_OFF, "refused in words, code or not: '%s'" % r.ended(c))
	t.check(r.h.new_claim(1) == "", "the host makes a claim code")
	c = r.client(SAM, "Sam", "", OLD)
	c.claim = r.h.claim_info(1).code
	r.pump(func(): return r.inside(c) or r.ended(c) != "", 8000)
	t.check(r.inside(c) and c.my_pid == 1, "which works: '%s'" % r.ended(c))
	r.h.set_old_keys(true)
	t.check(not FileAccess.get_file_as_string(r.h.mp_path).contains("old_off"), "on again: the file as before")
	r.stop()

## A game from before signed joins reads today's version words, and the world's record is not touched.
func test_net_key_old_client(t) -> void:
	var r = _old_world(t, "nk_oldgame")
	if r == null:
		return
	var before := FileAccess.get_file_as_bytes(r.h.mp_path)
	var x = r.greet({"t": "hello", "proto": 8, "ver": "0.4.0", "key": OLD, "code": r.h.code})
	t.check(x.why() == DevBuild.channel_mismatch_text("0.4.0", Session.game_version()), "'%s'" % x.why())
	t.check(FileAccess.get_file_as_bytes(r.h.mp_path) == before, "mp.json is the same, byte for byte")
	t.check(not "\n".join(r.logs).contains(OLD), "the key it sent is not in the log")
	r.stop()

## Strangers who say hello and never prove anything hold no place a player needs.
func test_net_key_silent_proving(t) -> void:
	var r = Rig.new(t, "nk_silent")
	if r.h == null:
		return
	for i in Session.MAX_WAITING:
		r.greet(r.hello(EVE, ""))
	var proving: int = r.h._peers.values().filter(func(p): return p.state == "proving").size()
	t.check(proving == Session.MAX_WAITING, "the waiting room is full of them: %d" % proving)
	var t0 := Time.get_ticks_msec()
	var c = r.join(SAM, "Sam")
	while not r.inside(c) and Time.get_ticks_msec() - t0 < Session.HELLO_TIMEOUT_MS:   # (Sam presses Join again)
		r.leave(c)
		r.wait(250)
		c = r.join(SAM, "Sam")
	var took := Time.get_ticks_msec() - t0
	t.check(r.inside(c) and took < Session.HELLO_TIMEOUT_MS, "Sam gets in after %d ms: '%s'" % [took, r.ended(c)])
	r.pump(func(): return r.h._peers.size() == 1, Session.HELLO_TIMEOUT_MS + Session.KICK_AFTER_MS + 2000)
	t.check(r.h._peers.size() == 1 and r.inside(c), "and they are gone in the end")
	r.stop()

## A first join while this PC's key is still being made: it says so, then goes on by itself.
func test_net_key_made_while_joining(t) -> void:
	var r = Rig.new(t, "nk_first")
	if r.h == null:
		return
	var c = Session.new()
	c.log_lines = false
	c.ls.pace = false
	var said: Array = []
	c.status.connect(func(l): said.append(String(l)))
	c.set_meta("ended", "")
	c.ended.connect(func(w): c.set_meta("ended", w))
	c._me = PlayerId.of(t.tmp_dir + "nk_first_player.key")
	t.check(c.start_join(r.url, r.h.code, "Sam") == "", "the join starts at once")
	r.clients.append(c)
	r.pump(func(): return r.inside(c) or r.ended(c) != "", 20000)
	t.check(r.inside(c) and c.my_pid == 1, "and lands: '%s' %s" % [r.ended(c), said])
	t.check(not said.is_empty() and said[0] in ["Setting up your player key...", "Connecting..."] and said.has("Connecting..."), "%s" % [said])
	var e = Session.new()
	e.log_lines = false
	e.key_override = SAM
	for bad in ["", "not an address", "https://x.org"]:
		t.check(e.start_join(bad, "", "Sam") != "" and e.role == "", "'%s' is no address" % bad)
	e.free()
	r.stop()

extends RefCounted
## Lane letters-net (net/MP_CONTRACT.md "Letters and couriers"): free-text chat is gone; letters ride with couriers.
## Covers the host's letter gate (Lockstep.letter_gate / letter_ok inside _build_bundle: malformed and oversized
## letters dropped, the per-colony rate limit, letter_read checks, max letters fit the packet limits), the session's
## system lines (shape, cap, join / leave words, the "slow" note routed only to the sender), the letter news worded
## per player (sender, recipient, stopper; a third player hears nothing), the helper's letters section (only my own
## letters, never any text, never another pair's letters), and a real WebSocket host + client: join lines, a 4th
## letter in a burst refused with a "slow" line on the sender's screen only, no desync, leave line.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Session = preload("res://net/session.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Letters = preload("res://sim/letters.gd")
const WorldSnapshot = preload("res://ui/helper/world_snapshot.gd")
const NetPorts = preload("res://tests/net_ports.gd")

const HOST_KEY := "letters-host-key-0123456789abcdef"
const SAM_KEY := "letters-sam-key-0123456789abcdef"

class Probe extends RefCounted:
	var ended := ""
	var sim = null
	func _init(c) -> void:
		c.ls.pace = false
		c.ended.connect(func(w): ended = w)
		c.attached.connect(func(s, _first): sim = s)

## Just what Session (names, colours), Lockstep.stop and WorldSnapshot.mail read from a sim.
class FakePlayer extends RefCounted:
	var name := ""
	var civ := ""
	var color := 0
	func _init(n: String, c: int) -> void:
		name = n
		color = c

class FakeSim extends RefCounted:
	var players: Array = []
	var letters = null
	var net_out = null
	func _init() -> void:
		players = [FakePlayer.new("Owen", 0), FakePlayer.new("Sam", 1), FakePlayer.new("Jake", 2)]

static func _session(sim, me: int):
	var s = Session.new()
	s.log_lines = false
	s.my_pid = me
	s.ls.sim = sim
	s.ms_override = 5000
	return s

static func _done(s) -> void:
	s._peers = {}   # (fake peers have no socket to close)
	s.close()
	s.free()

static func _texts(s) -> Array:
	var out: Array = []
	for ln in s.sys_lines:
		out.append(String(ln.text))
	return out

static func _letter(text: String, res := "", n := 0, to := 1) -> Dictionary:
	return Commands.letter(10, to, text, res, n)

# --- the gate ------------------------------------------------------------------------------------------------------

func test_letters_net_gate_drops_malformed_and_oversized(t) -> void:
	t.check(Commands.scope_of("letter") == Commands.PLAYER and Commands.scope_of("letter_read") == Commands.PLAYER,
		"letter / letter_read are PLAYER commands")
	t.check(Lockstep.LETTER_CHARS == Letters.MAX_TEXT and Lockstep.LETTER_BYTES == 4 * Letters.MAX_TEXT,
		"limits: %d chars, %d bytes" % [Lockstep.LETTER_CHARS, Lockstep.LETTER_BYTES])
	var raw := "  hi [b]Sam[/b]\nhow are you  "
	var ok := Lockstep.letter_ok(_letter(raw))
	t.check(ok == {"type": "letter", "tick": 10, "to": 1, "text": Letters.clean(raw), "res": "", "n": 0},
		"a letter is rebuilt with the cleaned text: %s" % [ok])
	t.check(not String(ok.get("text", "")).contains("[") and not String(ok.get("text", "")).contains("\n"),
		"plain text only: %s" % [ok.get("text")])
	var with_by := _letter("hi")
	with_by["by"] = 1
	t.check(not Lockstep.letter_ok(with_by).has("by") and not Lockstep.letter_ok(with_by).is_empty(),
		"a stray by is accepted but never forwarded (the lockstep stamps it)")
	var gift := Lockstep.letter_ok(_letter("", "logs", Letters.GIFT_CAP))
	t.check(gift.get("n") == Letters.GIFT_CAP and gift.get("res") == "logs" and gift.get("text") == "",
		"a gift with no text is a letter: %s" % [gift])
	t.check(Lockstep.letter_ok(_letter("x".repeat(Letters.MAX_TEXT))).size() == 6, "280 characters pass")
	t.check(Lockstep.letter_ok(_letter("x".repeat(Letters.MAX_TEXT + 1))).is_empty(), "281 characters: dropped")
	var wide := String.chr(0x1F600).repeat(Letters.MAX_TEXT)
	t.check(wide.to_utf8_buffer().size() == Lockstep.LETTER_BYTES and not Lockstep.letter_ok(_letter(wide)).is_empty(),
		"280 four-byte characters (%d bytes) pass" % wide.to_utf8_buffer().size())
	var bad: Array = [
		[_letter(""), "empty text, no gift"],
		[_letter("   \n\t "), "only spaces"],
		[_letter("[b][/b]"), "only tags"],
		[_letter("hi", "planks", 5), "a crafted good"],
		[_letter("hi", "gold", 5), "not a resource"],
		[_letter("hi", "logs", Letters.GIFT_CAP + 1), "over the gift cap"],
		[_letter("hi", "logs", -1), "negative goods"],
		[_letter("hi", "", 5), "goods with no resource"],
		[_letter("hi", "", 0, -1), "to -1"],
		[_letter("hi", "", 0, 4096), "to 4096"],
	]
	var odd := _letter("hi")
	odd["to"] = 1.5
	bad.append([odd, "to 1.5"])
	odd = _letter("hi")
	odd["to"] = "1"
	bad.append([odd, "to as text"])
	odd = _letter("hi")
	odd["text"] = 42
	bad.append([odd, "text not a String"])
	odd = _letter("hi")
	odd["text"] = ["hi"]
	bad.append([odd, "text an Array"])
	odd = _letter("hi", "logs", 5)
	odd["n"] = 2.5
	bad.append([odd, "n not whole"])
	odd = _letter("hi", "logs", 5)
	odd["res"] = 3
	bad.append([odd, "res not a String"])
	odd = _letter("hi")
	odd["x"] = 1
	bad.append([odd, "an unknown key"])
	odd = _letter("hi")
	odd["n"] = INF
	bad.append([odd, "n infinite"])
	for b in bad:
		t.check(Lockstep.letter_ok(b[0]).is_empty(), "dropped: %s" % b[1])
	# Packet size: the biggest letter a turn can carry, 6 colonies x 3 letters, fits every limit with room to spare.
	var big := Lockstep.letter_ok(_letter(wide, "iron_ore", Letters.GIFT_CAP, 4095))
	big["by"] = 5
	var one := JSON.stringify(big).to_utf8_buffer().size()
	var c: Array = []
	for s in 6:
		c.append([s, [big, big, big]])
	var bundle := JSON.stringify({"u": 999999, "c": c}).to_utf8_buffer().size()
	t.check(one < 4000 and bundle < Session.MAX_BUFFERED and bundle < Session.WS_BUFFER,
		"max letter %d B, 18 of them in one bundle %d B (chunk %d, buffered %d, buffer %d)" % [one, bundle,
		Session.CHUNK, Session.MAX_BUFFERED, Session.WS_BUFFER])

func test_letters_net_rate_limit(t) -> void:
	t.check(Lockstep.LETTER_BURST == 3 and Lockstep.LETTER_EVERY == Lockstep.TURN_HZ * 10, "burst 3, then one per 10 s")
	t.check(Session.T_SLOW.contains("one letter every %d seconds" % (Lockstep.LETTER_EVERY / Lockstep.TURN_HZ)),
		"the slow line says the real rate: %s" % Session.T_SLOW)
	var ls = Lockstep.new()
	var dropped: Array = []
	ls.letter_dropped.connect(func(pid, why): dropped.append([pid, why]))
	var u := 100
	for i in 3:
		t.check(not ls.letter_gate(1, _letter("hi %d" % i), u).is_empty(), "letter %d of the burst passes" % (i + 1))
	t.check(ls.letter_gate(1, _letter("4th"), u).is_empty() and dropped == [[1, "slow"]], "the 4th is dropped: %s" % [dropped])
	t.check(not ls.letter_gate(2, _letter("hi"), u).is_empty(), "another colony has its own allowance")
	t.check(ls.letter_gate(1, _letter("hi"), u + Lockstep.LETTER_EVERY - 1).is_empty(), "one turn early: still dropped")
	t.check(not ls.letter_gate(1, _letter("hi"), u + Lockstep.LETTER_EVERY).is_empty(), "10 s later: one more")
	t.check(ls.letter_gate(1, _letter("hi"), u + Lockstep.LETTER_EVERY).is_empty(), "...and only one")
	var later := u + 100 * Lockstep.LETTER_EVERY
	var n := 0
	for i in 10:
		if not ls.letter_gate(1, _letter("hi"), later).is_empty():
			n += 1
	t.check(n == Lockstep.LETTER_BURST, "a long quiet spell refills only the burst: %d" % n)
	var d0 := dropped.size()
	t.check(ls.letter_gate(3, _letter(""), u).is_empty() and dropped.size() == d0, "a malformed letter: dropped, no slow note")
	for i in 3:
		t.check(not ls.letter_gate(3, _letter("ok"), u).is_empty(), "...and it cost no allowance (%d)" % (i + 1))
	t.check(ls.letter_gate(-1, _letter("hi"), u).is_empty() and dropped.size() == d0,
		"the host's own system slot never sends letters, silently")
	# letter_read: checked, rebuilt, never rate limited.
	var r := Commands.letter_read(10, [1, 2.0, 3])
	t.check(ls.letter_gate(1, r, u) == {"type": "letter_read", "tick": 10, "ids": [1, 2, 3]}, "letter_read rebuilt")
	for i in 10:
		t.check(not ls.letter_gate(1, Commands.letter_read(10, [i]), u).is_empty(), "letter_read %d: no limit" % i)
	var many: Array = []
	for i in Letters.KEEP + 1:
		many.append(i)
	t.check(ls.letter_gate(1, Commands.letter_read(10, many), u).is_empty(), "more than KEEP ids: dropped")
	t.check(ls.letter_gate(1, Commands.letter_read(10, [-1]), u).is_empty(), "a negative id: dropped")
	t.check(ls.letter_gate(1, Commands.letter_read(10, [1.5]), u).is_empty(), "a fractional id: dropped")
	t.check(ls.letter_gate(1, {"type": "letter_read", "tick": 10, "ids": "1"}, u).is_empty(), "ids not an Array: dropped")

func test_letters_net_build_bundle_gates_letters(t) -> void:
	var ls = Lockstep.new()
	ls.is_host = true
	ls.me = 0
	ls.turn = 40
	ls.roster = {0: {"name": "Owen", "from": 0, "pid": 0}, 1: {"name": "Sam", "from": 0, "pid": 1}}
	var dropped: Array = []
	ls.letter_dropped.connect(func(pid, why): dropped.append([pid, why]))
	var mv := {"type": "move", "tick": 10, "dx": 1, "dy": 0}
	var evil := _letter("hi")
	evil["evil"] = true
	ls._inputs = {40: {1: [_letter("one [b]x[/b]"), _letter("two"), mv, evil, _letter("three"), _letter("four"),
		Commands.letter_read(10, [0])]}}
	var b = JSON.parse_string(ls._build_bundle())
	var cmds: Array = b.c[0][1] if b is Dictionary and b.has("c") else []
	var kinds: Array = []
	for c in cmds:
		kinds.append(String(c.type) + (":" + String(c.text) if c.has("text") else ""))
	t.check(kinds == ["letter:" + Letters.clean("one [b]x[/b]"), "letter:two", "move", "letter:three", "letter_read"],
		"the bundle every peer runs: %s" % [kinds])
	t.check(dropped == [[1, "slow"]], "one slow note, for Sam: %s" % [dropped])
	t.check(int(b.c[0][0]) == 1 and not JSON.stringify(b).contains("evil") and not JSON.stringify(b).contains("four"),
		"nothing dropped reaches the stream")

# --- system lines --------------------------------------------------------------------------------------------------

func test_letters_net_sys_lines_and_slow_note(t) -> void:
	var sim := FakeSim.new()
	var s = _session(sim, 0)
	s.role = "host"
	s._peers = {1: {"state": "active", "slot": 1, "pid": 1, "q": []}, 2: {"state": "joining", "slot": 2, "pid": 2, "q": []},
		3: {"state": "active", "slot": 3, "pid": 2, "q": []}}
	var heard: Array = []
	s.sys_line.connect(func(ln): heard.append(ln))
	s._sys_out(1, "join", "joined")
	var m = JSON.parse_string(String(s._peers[1].q[0])) if s._peers[1].q.size() == 1 else {}
	t.check(m is Dictionary and m.get("t") == "sys" and m.get("kind") == "join" and int(m.get("pid", -1)) == 1
		and m.get("name") == "Sam" and int(m.get("color", -1)) == 1, "join sent to peers: %s" % [m])
	t.check(s._peers[2].q.is_empty() and s._peers[3].q.size() == 1, "active peers only")
	var ln: Dictionary = s.sys_lines[-1] if s.sys_lines.size() == 1 else {}
	t.check(ln == {"kind": "join", "text": "Sam joined", "pid": 1, "color": 1, "ms": 5000}, "the line shape: %s" % [ln])
	t.check(heard.size() == 1 and heard[0] == ln, "sys_line emitted with the same line")
	s._sys_out(1, "leave", "left")
	s._sys_out(2, "leave", "timeout")
	s._sys_out(0, "join", "joined")
	t.check(_texts(s).slice(1) == ["Sam left", "Jake lost connection", "You joined"], "words: %s" % [_texts(s)])
	sim.players[1].name = "[b]Bob[/b]\n" + "x".repeat(80)
	s._sys_out(1, "join", "joined")
	var nm := String(JSON.parse_string(String(s._peers[1].q[-1])).name)
	t.check(nm.length() <= Session.NAME_CHARS and not nm.contains("[") and not nm.contains("\n"), "a name is cleaned: %s" % nm)
	sim.players[1].name = "Sam"
	# The slow note: to the sender only, at most one per colony per second; the host's own colony gets a local line.
	var q1: int = s._peers[1].q.size()
	var q3: int = s._peers[3].q.size()
	s.ls.letter_dropped.emit(1, "slow")
	t.check(s._peers[1].q.size() == q1 + 1 and JSON.parse_string(String(s._peers[1].q[-1])) == {"t": "letter_no", "why": "slow"},
		"Sam's PC gets letter_no")
	t.check(s._peers[3].q.size() == q3, "Jake's PC gets nothing")
	s.ls.letter_dropped.emit(1, "slow")
	t.check(s._peers[1].q.size() == q1 + 1, "a second drop in the same second: no second note")
	s.ms_override = 6000
	s.ls.letter_dropped.emit(1, "slow")
	t.check(s._peers[1].q.size() == q1 + 2, "a second later: one more")
	var n0: int = s.sys_lines.size()
	s.ls.letter_dropped.emit(-1, "slow")
	t.check(s.sys_lines.size() == n0, "the system slot: nothing")
	s.ls.letter_dropped.emit(0, "slow")
	t.check(s.sys_lines.size() == n0 + 1 and s.sys_lines[-1].kind == "slow" and s.sys_lines[-1].text == Session.T_SLOW
		and int(s.sys_lines[-1].pid) == -1, "the host player's own slow line: %s" % [s.sys_lines[-1]])
	for i in Session.SYS_KEEP + 10:
		s._sys_add("slow", "n%d" % i)
	t.check(s.sys_lines.size() == Session.SYS_KEEP and s.sys_lines[0].text == "n10" and s.sys_lines[-1].text == "n%d" % (Session.SYS_KEEP + 9),
		"capped at %d, oldest first" % Session.SYS_KEEP)
	t.check(not ("chat_lines" in s) and not s.has_method("send_chat") and not s.has_signal("chat_line"), "no chat left")
	s._peers = {}
	s.close()
	t.check(s.sys_lines.is_empty(), "close clears the lines")
	s.free()

static func _news() -> Array:
	var L := Defs.Res.LOGS
	return [
		{"kind": "sent", "from": 0, "to": 1, "letter": 0, "res": -1, "n": 0, "kept": -1},
		{"kind": "sent", "from": 0, "to": 1, "letter": 1, "res": L, "n": 20, "kept": -1},
		{"kind": "arrived", "from": 1, "to": 0, "letter": 2, "res": -1, "n": 0, "kept": -1},
		{"kind": "arrived", "from": 1, "to": 0, "letter": 3, "res": L, "n": 20, "kept": 20},
		{"kind": "arrived", "from": 1, "to": 0, "letter": 4, "res": L, "n": 20, "kept": 15},
		{"kind": "arrived", "from": 1, "to": 0, "letter": 5, "res": L, "n": 20, "kept": 0},
		{"kind": "home", "from": 0, "to": 1, "letter": 1, "res": L, "n": 5, "kept": 15},
		{"kind": "home", "from": 0, "to": 1, "letter": 0, "res": -1, "n": 0, "kept": -1},
		{"kind": "lost", "from": 0, "to": 2, "letter": 7, "res": -1, "n": 0, "kept": -1},
		{"kind": "home", "from": 0, "to": 2, "letter": 7, "res": -1, "n": 0, "kept": -1},
		{"kind": "stopped", "from": 2, "to": 1, "letter": 8, "res": -1, "n": 0, "kept": -1, "by": 0},
	]

static func _lt() -> Object:
	var lt = Letters.new()
	lt.letters = [
		{"id": 0, "from": 0, "to": 1, "text": "hello Sam", "res": -1, "n": 0, "got": 0, "sent": 1, "state": "delivered", "at": 9, "read": false},
		{"id": 1, "from": 0, "to": 1, "text": "logs for you", "res": Defs.Res.LOGS, "n": 20, "got": 15, "sent": 2, "state": "delivered", "at": 9, "read": true},
		{"id": 7, "from": 0, "to": 2, "text": "hi Jake", "res": -1, "n": 0, "got": -1, "sent": 3, "state": "lost", "at": 9, "read": false},
		{"id": 8, "from": 2, "to": 1, "text": "JAKE-TO-SAM secret", "res": Defs.Res.WOOL, "n": 13, "got": -1, "sent": 4, "state": "lost", "at": 9, "read": false},
	]
	lt.news = _news()
	return lt

func test_letters_net_news_worded_per_player(t) -> void:
	t.check(Defs.RES_NAMES[Defs.Res.LOGS] == "logs", "logs are called logs")
	var sim := FakeSim.new()
	var want := {
		0: [["letter", "Your courier left for Sam's colony", 1], ["letter", "Your courier left for Sam's colony with 20 logs", 1],
			["letter", "A letter from Sam arrived (L to read)", 1],
			["letter", "A letter from Sam arrived (L to read)", 1], ["gift", "Sam sent you 20 logs", 1],
			["letter", "A letter from Sam arrived (L to read)", 1], ["gift", "Sam sent you 20 logs: 15 fit in storage, 5 went back", 1],
			["letter", "A letter from Sam arrived (L to read)", 1], ["gift", "Sam sent you 20 logs: none fit in storage, so it all went back", 1],
			["letter", "Your courier is back from Sam's colony with 5 logs that didn't fit", 1],
			["letter", "Your courier is back from Sam's colony", 1],
			["lost", "Your courier to Jake never arrived.", 2], ["letter", "Your courier is back home.", 2],
			["stopped", "Your soldiers stopped a courier from Jake's colony.", 2]],
		1: [],
		2: [["lost", "Your courier to Sam never arrived.", 1]],
	}
	for me in [0, 1, 2]:
		var s = _session(sim, me)
		var lt = _lt()
		var heard: Array = []
		s.sys_line.connect(func(ln): heard.append(ln))
		s._letter_news(lt)
		var got: Array = []
		for ln in s.sys_lines:
			got.append([String(ln.kind), String(ln.text), int(ln.pid)])
			t.check(ln.keys() == ["kind", "text", "pid", "color", "ms"] and int(ln.color) == int(sim.players[int(ln.pid)].color)
				and int(ln.ms) == 5000, "line shape: %s" % [ln])
		t.check(got == want[me], "player %d hears exactly: %s" % [me, got])
		t.check(heard.size() == got.size(), "one signal per line")
		t.check((lt.news as Array).is_empty(), "news drained")
		for ln in s.sys_lines:
			for l in lt.letters:
				t.check(not String(ln.text).contains(String(l.text)), "a line never carries a letter's text")
		# Lost then stopped for the same letter: one lost line.
		lt.news = [{"kind": "stopped", "from": 0, "to": 2, "letter": 7, "res": -1, "n": 0, "kept": -1, "by": 1}]
		var n0: int = s.sys_lines.size()
		s._letter_news(lt)
		t.check(s.sys_lines.size() == n0 + (1 if me == 1 else 0), "player %d: no second lost line for letter 7" % me)
		_done(s)
	# Sam's view of the news Sam is part of (the arrived ones are from Sam, so Sam hears nothing about them: the
	# sender's "sent" line came when it left).
	var s1 = _session(sim, 1)
	var lt1 = _lt()
	lt1.news = [{"kind": "sent", "from": 1, "to": 0, "letter": 2, "res": -1, "n": 0, "kept": -1},
		{"kind": "arrived", "from": 0, "to": 1, "letter": 0, "res": -1, "n": 0, "kept": -1}]
	s1._letter_news(lt1)
	t.check(_texts(s1) == ["Your courier left for Owen's colony", "A letter from Owen arrived (L to read)"], "Sam: %s" % [_texts(s1)])
	_done(s1)
	# The friends server (no colony of its own) words nothing, and still drains.
	var srv = _session(sim, -1)
	var lt2 = _lt()
	srv._letter_news(lt2)
	t.check(srv.sys_lines.is_empty() and (lt2.news as Array).is_empty(), "the server: no lines, news drained")
	_done(srv)

# --- the helper ----------------------------------------------------------------------------------------------------

func test_letters_net_helper_sees_only_my_letters(t) -> void:
	var sim := FakeSim.new()
	var snap = WorldSnapshot.new()
	var names: Array = []
	for c in snap.sections():
		names.append((c as Callable).get_method())
	t.check(names.has("mail"), "the letters section is in the summary: %s" % [names])
	t.check(snap.mail({"sim": sim, "me": 0}).lines.is_empty(), "no letters yet: no section")
	sim.letters = _lt()
	sim.letters.news = []
	sim.letters.couriers = [{"id": 7, "pid": 0, "to": 2, "letter": 7, "leg": 1, "path": PackedInt32Array(), "t0": 0, "res": -1, "n": 0, "lost": true}]
	var all := ""
	for me in [0, 1, 2]:
		var text := "\n".join(PackedStringArray(snap.mail({"sim": sim, "me": me}).lines))
		all += text
		for l in sim.letters.letters:
			t.check(not text.contains(String(l.text)), "player %d: never a letter's text (%s)" % [me, l.text])
		if me == 0:
			t.check(text.contains("3 letters, 1 unread") == false and text.contains("3 letters, 0 unread, 1 of 3 couriers out."),
				"Owen's counts: %s" % text)
			t.check(text.contains("To \"Sam\": delivered, gift 20 logs (15 fit).") and text.contains("To \"Jake\": lost on the way."),
				"Owen's letters: %s" % text)
			t.check(not text.contains("wool") and not text.contains("13"), "Owen never sees Jake's letter to Sam: %s" % text)
		elif me == 1:
			t.check(text.contains("3 letters, 1 unread, 0 of 3 couriers out.") and text.contains("From \"Owen\": delivered, unread.")
				and text.contains("From \"Jake\": lost on the way, gift 13 wool."), "Sam's letters: %s" % text)
		else:
			t.check(text.contains("2 letters") and not text.contains("logs") and not text.contains("\"Sam\": delivered"),
				"Jake sees his two letters only: %s" % text)
	t.check(not all.contains("secret") and not all.contains("hello") and not all.contains("logs for you"), "no text anywhere")
	# No other path: the snapshot source reads letters only through visible_to / out_count, in mail() alone.
	var src := FileAccess.get_file_as_string("res://ui/helper/world_snapshot.gd")
	t.check(src.count("get(\"letters\")") == 1, "sim.letters is read once (mail)")
	var rx := RegEx.new()
	rx.compile("\\blt\\.([A-Za-z_]+)")
	var used := {}
	for m in rx.search_all(src):
		used[m.get_string(1)] = true
	t.check(used.keys().all(func(k): return k in ["visible_to", "out_count"]), "letters reads: %s" % [used.keys()])
	var body := src.substr(src.find("func mail("), src.find("func recent_events(") - src.find("func mail("))
	t.check(body.length() > 100 and not body.contains(".text") and not body.contains("\"text\"") and not body.contains("lt.letters"),
		"mail() never touches a letter's text or the raw list")

# --- over a real socket --------------------------------------------------------------------------------------------

func _pump(sessions: Array, done: Callable, ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - t0 < ms:
		for x in sessions:
			x.tick(0.0)
		OS.delay_usec(500)

static func _has_line(s, kind: String, pid: int, text := "") -> bool:
	for ln in s.sys_lines:
		if ln.kind == kind and int(ln.pid) == pid and (text == "" or ln.text == text):
			return true
	return false

func test_letters_net_websocket(t) -> void:
	var sim = Sim.new()
	sim.new_game(515)
	var h = Session.new()
	h.log_lines = false
	h.key_override = HOST_KEY
	h.mp_path = t.tmp_dir + "letters_net/mp.json"
	var err: String = NetPorts.start_host(h, sim, "Owen")
	t.check(err == "", "host listens: %s" % err)
	if err != "":
		h.free()
		return
	h.ls.pace = false
	var c = Session.new()
	c.log_lines = false
	c.key_override = SAM_KEY
	var pr := Probe.new(c)
	var url := "ws://127.0.0.1:%d" % NetPorts.port_of(h)
	t.check(c.start_join(url, h.code, "Sam", "") == "", "join starts")
	_pump([h, c], func(): return (pr.sim != null and _has_line(c, "join", 1)) or pr.ended != "", 8000)
	t.check(pr.sim != null and c.my_pid == 1, "Sam joined: %s" % pr.ended)
	if pr.sim == null:
		c.close(); h.close(); c.free(); h.free()
		return
	var desyncs: Array = []
	h.ls.desynced.connect(func(i): desyncs.append(i))
	c.ls.desynced.connect(func(i): desyncs.append(i))
	t.check(_has_line(h, "join", 1, "Sam joined") and _has_line(c, "join", 1, "You joined"), "both see Sam's join line: %s / %s"
		% [_texts(h), _texts(c)])
	# Sam sends 4 letters at once: the host's gate lets 3 through and tells Sam's PC to slow down.
	var cs = c.ls.sim
	for i in 4:
		c.ls.local_command(Commands.letter(cs.tick, 0, "letter %d" % i))
	_pump([h, c], func(): return _has_line(c, "slow", -1), 6000)
	t.check(_has_line(c, "slow", -1, Session.T_SLOW), "Sam: %s" % [_texts(c)])
	t.check(not _has_line(h, "slow", -1), "the host's screen has no slow line")
	var goal: int = h.ls.turn + 100
	_pump([h, c], func(): return c.ls.turn >= goal, 8000)
	t.check(c.ls.turn >= goal and desyncs.is_empty(), "100 more turns, hashes compared, no desync: turn %d, %s" % [c.ls.turn, desyncs])
	c.close()
	_pump([h], func(): return _has_line(h, "leave", 1), 6000)
	t.check(_has_line(h, "leave", 1), "host: Sam left: %s" % [_texts(h)])
	c.free()
	h.close()
	h.free()

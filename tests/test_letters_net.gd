extends RefCounted
## Lane letters-net (net/MP_CONTRACT.md "Letters and couriers"): free-text chat is gone; letters ride with couriers.
## Covers the host's letter gate (Lockstep.letter_gate / letter_ok inside _build_bundle: malformed and oversized
## letters dropped, the per-colony rate limit, letter_read checks, max letters fit the packet limits; route3: the route
## shape in letter_ok, the host's land check after the credit, gift-only letters), the session's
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
const World = preload("res://sim/world.gd")
const CR = preload("res://sim/courier_route.gd")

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

## Just what Lockstep.letter_gate's land check reads: sim.world, sim.players[pid].colony.home.
class GateColony extends RefCounted:
	var home := Vector2i.ZERO
	func _init(h: Vector2i) -> void:
		home = h

class GatePlayer extends RefCounted:
	var colony = null
	func _init(h: Vector2i) -> void:
		colony = GateColony.new(h)

class GateSim extends RefCounted:
	var world = null
	var players: Array = []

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

## route "0": a well-shaped one-step route (the land check needs a sim; tests without one only check the shape).
static func _letter(text: String, res := "", n := 0, to := 1, route := "0") -> Dictionary:
	return Commands.letter(10, to, text, res, n, route)

# --- the gate ------------------------------------------------------------------------------------------------------

func test_letters_net_gate_drops_malformed_and_oversized(t) -> void:
	t.check(Commands.scope_of("letter") == Commands.PLAYER and Commands.scope_of("letter_read") == Commands.PLAYER,
		"letter / letter_read are PLAYER commands")
	t.check(Lockstep.LETTER_CHARS == Letters.MAX_TEXT and Lockstep.LETTER_BYTES == 4 * Letters.MAX_TEXT,
		"limits: %d chars, %d bytes" % [Lockstep.LETTER_CHARS, Lockstep.LETTER_BYTES])
	var raw := "  hi [b]Sam[/b]\nhow are you  "
	var ok := Lockstep.letter_ok(_letter(raw))
	t.check(ok == {"type": "letter", "tick": 10, "to": 1, "text": Letters.clean(raw), "res": "", "n": 0, "route": "0"},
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
	var gift2 := Lockstep.letter_ok(_letter("  [b][/b] \n", "logs", 1))
	t.check(gift2.get("text") == "" and gift2.get("n") == 1, "gift-only: text that cleans to nothing + a gift passes: %s" % [gift2])
	t.check(Lockstep.letter_ok(_letter("", "logs", 0)).is_empty(), "a resource with 0 units is no gift: empty text dropped")
	t.check(Lockstep.letter_ok(_letter("x".repeat(Letters.MAX_TEXT))).size() == 7, "280 characters pass")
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
		[_letter("hi", "", 0, 1, ""), "an empty route"],
		[_letter("hi", "", 0, 1, "00x"), "a route with a bad char"],
		[_letter("hi", "", 0, 1, "8"), "a route with char '8'"],
		[_letter("hi", "", 0, 1, "0 1"), "a route with a space"],
		[_letter("hi", "", 0, 1, "0" + String.chr(0x0660)), "a route with a non-ASCII digit"],
		[_letter("hi", "", 0, 1, "0".repeat(Lockstep.LETTER_ROUTE + 1)), "a route over 4096 chars"],
		[_letter("", "", 0, 1, "0".repeat(10)), "a good route, empty text, no gift"],
	]
	var no_route := _letter("hi")
	no_route.erase("route")
	bad.append([no_route, "no route key"])
	var odd := _letter("hi")
	odd["route"] = 0
	bad.append([odd, "route not a String"])
	odd = _letter("hi")
	odd["route"] = ["0"]
	bad.append([odd, "route an Array"])
	odd = _letter("hi")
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
	t.check(Lockstep.LETTER_ROUTE == CR.MAX_STEPS and "route" in Lockstep.LETTER_KEYS, "route cap %d == MAX_STEPS"
		% Lockstep.LETTER_ROUTE)
	var all8 := Lockstep.letter_ok(_letter("hi", "", 0, 1, "01234567"))
	t.check(all8.get("route") == "01234567", "all 8 direction chars pass, the route is kept as sent: %s" % [all8])
	var longest := Lockstep.letter_ok(_letter("hi", "", 0, 1, "7".repeat(Lockstep.LETTER_ROUTE)))
	t.check(String(longest.get("route", "")).length() == Lockstep.LETTER_ROUTE, "a 4096-char route passes")
	# Packet size: the biggest letter a turn can carry (280 four-byte chars, a 4096-char route, a full gift), 3 in one
	# bundle and 6 colonies x 3 letters (the rate limit's most per turn), fits every limit with room to spare.
	var big := Lockstep.letter_ok(_letter(wide, "iron_ore", Letters.GIFT_CAP, 4095, "0".repeat(Lockstep.LETTER_ROUTE)))
	t.check(not big.is_empty(), "the biggest letter passes the gate")
	big["by"] = 5
	var one := JSON.stringify(big).to_utf8_buffer().size()
	var three := JSON.stringify({"u": 999999, "c": [[5, [big, big, big]]]}).to_utf8_buffer().size()
	var c: Array = []
	for s in 6:
		c.append([s, [big, big, big]])
	var bundle := JSON.stringify({"u": 999999, "c": c}).to_utf8_buffer().size()
	var inbox := JSON.stringify({"t": "in", "u": 999999, "c": [big, big, big]}).to_utf8_buffer().size()
	t.check(one < 9000 and three < Session.MAX_BUFFERED and bundle < Session.MAX_BUFFERED and bundle < Session.WS_BUFFER
		and inbox < Session.WS_BUFFER,
		"max letter %d B, 3 in a bundle %d B, 18 in one bundle %d B, a client's in-message with 3 %d B (chunk %d, buffered %d, buffer %d)"
		% [one, three, bundle, inbox, Session.CHUNK, Session.MAX_BUFFERED, Session.WS_BUFFER])
	print("LETTER_SIZES one=%d three=%d eighteen=%d in3=%d" % [one, three, bundle, inbox])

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

## The host's land check (route3): after the credit, CourierRoute.land_ok on the host's map from the sender's home.
func test_letters_net_route_gate(t) -> void:
	var w = World.new(777)
	var rx := 6000
	var ry := 4000
	for x: int in range(rx - 2, rx + 61, 8):
		w.tile(x, ry)   # load the chunks first: set_tile only edits cached chunks, and land_ok reads loaded ones
	w.tile(rx + 60, ry)
	for y: int in range(ry - 2, ry + 3):
		for x: int in range(rx - 2, rx + 61):
			w.set_tile(Defs.wrap_x(x), y, Defs.Terrain.GRASS)
	var gs := GateSim.new()
	gs.world = w
	gs.players = [GatePlayer.new(Vector2i(rx, ry)), GatePlayer.new(Vector2i(rx + 50, ry))]
	var keys := PackedInt32Array()
	for i: int in 51:
		keys.append(Defs.tkey(rx + i, ry))
	var road := CR.encode(keys)
	t.check(road == "0".repeat(50) and CR.land_ok(w, Vector2i(rx, ry), road) == "", "the test road: 50 steps east on grass")
	var ls = Lockstep.new()
	ls.sim = gs
	var dropped: Array = []
	ls.letter_dropped.connect(func(pid, why): dropped.append([pid, why]))
	var u := 100
	var full := Lockstep.LETTER_BURST * Lockstep.LETTER_EVERY
	var good: Dictionary = ls.letter_gate(0, _letter("hi Sam", "", 0, 1, road), u)
	t.check(good.get("route") == road and good.get("text") == "hi Sam" and dropped.is_empty(), "a good road: accepted: %s" % [good])
	var gift_only: Dictionary = ls.letter_gate(1, _letter("", "logs", 5, 0, "0"), u)
	t.check(gift_only.get("text") == "" and gift_only.get("n") == 5 and dropped.is_empty(), "gift-only letter: accepted: %s"
		% [gift_only])
	# v0.21: couriers swim up to SWIM_RUN water tiles in a row; one tile more is refused.
	for i: int in CR.SWIM_RUN:
		w.set_tile(rx + 20 + i, ry, Defs.Terrain.WATER)
	t.check(CR.land_ok(w, Vector2i(rx, ry), road) == "", "a swim of SWIM_RUN water tiles is allowed")
	w.set_tile(rx + 20 + CR.SWIM_RUN, ry, Defs.Terrain.WATER)
	t.check(CR.land_ok(w, Vector2i(rx, ry), road) == "water", "the road now crosses too much water")
	t.check(ls.letter_gate(0, _letter("wet", "", 0, 1, road), u).is_empty() and dropped == [[0, "route"]],
		"water on the road: dropped, letter_dropped route: %s" % [dropped])
	var c0: Array = ls._letter_credit.get(0, [])
	t.check(c0.size() == 2 and int(c0[0]) == full - 2 * Lockstep.LETTER_EVERY, "...and the credit was still spent: %s" % [c0])
	for i: int in CR.SWIM_RUN + 1:
		w.set_tile(rx + 20 + i, ry, Defs.Terrain.GRASS)
	w.blocked[Defs.tkey(rx + 30, ry)] = 9
	t.check(CR.land_ok(w, Vector2i(rx, ry), road) == "building", "the road now crosses a building")
	t.check(ls.letter_gate(0, _letter("bump", "", 0, 1, road), u).is_empty() and dropped == [[0, "route"], [0, "route"]],
		"a building on the road: dropped, letter_dropped route: %s" % [dropped])
	w.blocked.erase(Defs.tkey(rx + 30, ry))
	t.check(ls.letter_gate(0, _letter("ok now", "", 0, 1, road), u).is_empty() and dropped.back() == [0, "slow"],
		"3 letters spent the burst (2 of them bad roads): the 4th good one is slow: %s" % [dropped])
	t.check(not ls.letter_gate(0, _letter("ok now", "", 0, 1, road), u + Lockstep.LETTER_EVERY).is_empty(),
		"10 s later the good road passes again")
	# Homes are exempt: a road starting and ending on blocked home tiles passes.
	w.blocked[Defs.tkey(rx, ry)] = 1
	w.blocked[Defs.tkey(rx + 50, ry)] = 2
	var back := Lockstep.new()
	back.sim = gs
	t.check(not back.letter_gate(1, _letter("west", "", 0, 0, "4".repeat(50)), u).is_empty(), "blocked homes on both ends: passes")
	# Through a home (not the last tile): "040" steps east, back onto the blocked home, east again.
	var through_dropped: Array = []
	back.letter_dropped.connect(func(pid, why): through_dropped.append([pid, why]))
	t.check(back.letter_gate(0, _letter("loop", "", 0, 1, "040"), u).is_empty() and through_dropped == [[0, "route"]],
		"a road back over the sender's own home: dropped: %s" % [through_dropped])
	# No sim colony for a pid (or no sim): only the shape is checked (the sim refuses later).
	var nos := Lockstep.new()
	t.check(not nos.letter_gate(0, _letter("hi", "", 0, 1, road), u).is_empty(), "no sim: the shape alone decides")
	var nd: int = w.diff_count()
	var nc: int = w.cached_count()
	var far_keys := PackedInt32Array()
	for i: int in 101:
		far_keys.append(Defs.tkey(rx + i, ry + 2000))
	gs.players[0].colony.home = Vector2i(rx, ry + 2000)
	var nf := Lockstep.new()
	nf.sim = gs
	t.check(not nf.letter_gate(0, _letter("far", "", 0, 1, CR.encode(far_keys)), u).is_empty() and w.cached_count() == nc
		and w.diff_count() == nd, "unloaded terrain is trusted and the gate never generates a chunk")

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
	# The route note (route3): to the sender only, never throttled (each one is a letter the player wrote).
	t.check(Session.T_ROUTE == "That road crosses water or a building.", "the route line: %s" % Session.T_ROUTE)
	q1 = s._peers[1].q.size()
	q3 = s._peers[3].q.size()
	s.ls.letter_dropped.emit(1, "route")
	s.ls.letter_dropped.emit(1, "route")
	t.check(s._peers[1].q.size() == q1 + 2 and JSON.parse_string(String(s._peers[1].q[-1])) == {"t": "letter_no", "why": "route"},
		"Sam's PC gets letter_no route, twice: %s" % [s._peers[1].q.slice(q1)])
	t.check(s._peers[3].q.size() == q3, "Jake's PC gets no route note")
	n0 = s.sys_lines.size()
	s.ls.letter_dropped.emit(0, "route")
	t.check(s.sys_lines.size() == n0 + 1 and s.sys_lines[-1].kind == "route" and s.sys_lines[-1].text == Session.T_ROUTE
		and int(s.sys_lines[-1].pid) == -1, "the host player's own route line: %s" % [s.sys_lines[-1]])
	# A deal answered from a town that sleeps (rev-wire-2): the sender is told.
	q1 = s._peers[1].q.size()
	s.ls.letter_dropped.emit(1, "asleep")
	t.check(s._peers[1].q.size() == q1 + 1 and JSON.parse_string(String(s._peers[1].q[-1])) == {"t": "letter_no", "why": "asleep"},
		"Sam's PC gets letter_no asleep")
	s.ls.letter_dropped.emit(0, "asleep")
	t.check(s.sys_lines[-1].text == Session.T_DEAL_ASLEEP, "the host player's own line: %s" % [s.sys_lines[-1]])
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
	# A gift-only letter (empty text, route3): "A gift from Sam arrived", then the gift line.
	var s0 = _session(sim, 0)
	var lt0 = Letters.new()
	lt0.letters = [{"id": 3, "from": 1, "to": 0, "text": "", "res": Defs.Res.LOGS, "n": 5, "got": 5, "sent": 1, "state": "delivered",
		"at": 9, "read": false}]
	lt0.news = [{"kind": "arrived", "from": 1, "to": 0, "letter": 3, "res": Defs.Res.LOGS, "n": 5, "kept": 5}]
	s0._letter_news(lt0)
	t.check(_texts(s0) == ["A gift from Sam arrived (L to read)", "Sam sent you 5 logs"], "gift only: %s" % [_texts(s0)])
	_done(s0)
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
	# Sam sends 4 letters at once. The first one's road ("040": east, back over Sam's own home, east) fails the
	# host's land check; it still spends a credit, so of the 3 good ones ("0": one step east, the last tile is
	# exempt) 2 pass and 1 is slow. Sam's PC hears both notes; the host's screen hears neither.
	var cs = c.ls.sim
	var hs = h.ls.sim
	t.check(CR.land_ok(hs.world, hs.players[1].colony.home, "040") != "" and CR.land_ok(hs.world, hs.players[1].colony.home, "0") == "",
		"precondition: on the host's map 040 from Sam's home is bad and 0 is fine")
	c.ls.local_command(Commands.letter(cs.tick, 0, "letter bad road", "", 0, "040"))
	for i in 3:
		c.ls.local_command(Commands.letter(cs.tick, 0, "letter %d" % i, "", 0, "0"))
	_pump([h, c], func(): return _has_line(c, "slow", -1) and _has_line(c, "route", -1), 6000)
	t.check(_has_line(c, "route", -1, Session.T_ROUTE), "Sam hears the route line: %s" % [_texts(c)])
	t.check(_has_line(c, "slow", -1, Session.T_SLOW), "Sam hears the slow line: %s" % [_texts(c)])
	t.check(not _has_line(h, "slow", -1) and not _has_line(h, "route", -1), "the host's screen has neither line")
	var goal: int = h.ls.turn + 100
	_pump([h, c], func(): return c.ls.turn >= goal, 8000)
	t.check(c.ls.turn >= goal and desyncs.is_empty(), "100 more turns, hashes compared, no desync: turn %d, %s" % [c.ls.turn, desyncs])
	c.close()
	_pump([h], func(): return _has_line(h, "leave", 1), 6000)
	t.check(_has_line(h, "leave", 1), "host: Sam left: %s" % [_texts(h)])
	c.free()
	h.close()
	h.free()

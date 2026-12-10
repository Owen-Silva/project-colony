extends RefCounted
## Lane chat-gift (net/MP_CONTRACT.md "Chat and gifts"): the "gift" PLAYER command (Sim._gift: all or nothing, every
## refusal changes nothing hashed), the session's chat (clean_chat, the per-sender rate limit, the host relay to active
## players only, host-player chat, gift lines from Sim.gifts) and a real WebSocket host + client: join line, chat both
## ways, a gift over lockstep (same stock and hash on both machines, a line for each side), leave line.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Session = preload("res://net/session.gd")
const NetPorts = preload("res://tests/net_ports.gd")

const HOST_KEY := "chat-host-key-0123456789abcdef"
const SAM_KEY := "chat-sam-key-0123456789abcdef"

class Probe extends RefCounted:
	var ended := ""
	var sim = null
	func _init(c) -> void:
		c.ls.pace = false
		c.ended.connect(func(w): ended = w)
		c.attached.connect(func(s, _first): sim = s)

## A 2-player world: player 0 "Owen" from new_game, player 1 "Sam" (add_player, explicit landing as a fallback).
static func _duo(t, seed: int):
	var s = Sim.new()
	s.new_game(seed)
	s.players[0].name = "Owen"
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null and s.players.size() == 2, "two players")
	return s if p != null else null

static func _gift(s, by, to: int, res: String, n: int) -> void:
	var c := Commands.gift(s.tick, to, res, n)
	if by != null:
		c["by"] = by
	s.enqueue_net(c)
	s.apply_due()

static func _stock(s, pid: int, r: int) -> int:
	return int(s.players[pid].colony.stock[r])

static func _ledger(s, pid: int) -> String:
	var col = s.players[pid].colony
	return col.cit.check_ledger() if col.cit != null else ""

## Events since index `from` for pid (or everyone).
static func _events_for(s, pid: int, from: int) -> Array:
	var out: Array = []
	for i in range(from, s.events.size()):
		var to := int(s.event_to[i]) if i < s.event_to.size() else -1
		if to == pid or to == -1:
			out.append(String(s.events[i]))
	return out

func test_chat_gift_command_shape(t) -> void:
	t.check(Commands.scope_of("gift") == Commands.PLAYER, "gift is a PLAYER command")
	var c := Commands.gift(7, 1, "logs", 40)
	t.check(c == {"type": "gift", "tick": 7, "to": 1, "res": "logs", "n": 40}, "constructor: %s" % [c])
	for r in Commands.GIFTABLE:
		t.check(Defs.res_index(r) >= 0, "giftable %s is a resource" % r)
	for r in ["planks", "flour", "cloth", "cut_stone", "iron", "parts"]:
		t.check(not Commands.GIFTABLE.has(r), "crafted %s is not giftable" % r)

func test_chat_gift_moves_stock_both_ways(t) -> void:
	var s = _duo(t, 515)
	if s == null:
		return
	var L := Defs.Res.LOGS
	s.players[0].colony.deposit_goods(L, 100)
	var a0 := _stock(s, 0, L)
	var b0 := _stock(s, 1, L)
	var e0: int = s.events.size()
	_gift(s, 0, 1, "logs", 40)
	t.check(_stock(s, 0, L) == a0 - 40 and _stock(s, 1, L) == b0 + 40,
		"40 logs moved: %d -> %d, %d -> %d" % [a0, _stock(s, 0, L), b0, _stock(s, 1, L)])
	t.check(_events_for(s, 0, e0).has("You sent Sam 40 logs."), "sender hears: %s" % [_events_for(s, 0, e0)])
	t.check(_events_for(s, 1, e0).has("Owen sent you 40 logs."), "receiver hears: %s" % [_events_for(s, 1, e0)])
	t.check(s.gifts == [{"from": 0, "to": 1, "res": L, "n": 40}], "Sim.gifts: %s" % [s.gifts])
	t.check(_ledger(s, 0) == "" and _ledger(s, 1) == "", "citizens ledgers hold: %s / %s" % [_ledger(s, 0), _ledger(s, 1)])
	t.check(s._acting == 0, "acting player back to 0")
	# Sam gives back (by 1); food goes into the food room.
	var F := Defs.Res.FOOD
	s.players[1].colony.deposit_goods(F, 30)
	var f0 := _stock(s, 0, F)
	var f1 := _stock(s, 1, F)
	_gift(s, 1, 0, "food", 25)
	t.check(_stock(s, 0, F) == f0 + 25 and _stock(s, 1, F) == f1 - 25, "Sam gave 25 food")
	t.check(s.gifts.size() == 2 and int(s.gifts[1].from) == 1, "second gift listed")
	# The list stays short when nobody drains it.
	for i in Sim.GIFTS_KEEP + 5:
		_gift(s, 0, 1, "logs", 1)
	t.check(s.gifts.size() <= Sim.GIFTS_KEEP, "gifts capped at %d: %d" % [Sim.GIFTS_KEEP, s.gifts.size()])
	s.free()

func test_chat_gift_refusals_change_nothing(t) -> void:
	var s = _duo(t, 515)
	var s2 = _duo(t, 515)
	if s == null or s2 == null:
		return
	var L := Defs.Res.LOGS
	var e0: int = s.events.size()
	var free0: int = _stock(s, 0, L) - int(s.players[0].colony.stock_reserved[L])
	var cases := [[0, 0, "logs", 1, "self"], [0, 5, "logs", 1, "no such player"], [0, -1, "logs", 1, "pid -1"],
		[0, 1, "planks", 1, "crafted"], [0, 1, "gold", 1, "unknown"], [0, 1, "logs", 0, "zero"], [0, 1, "logs", -4, "negative"],
		[0, 1, "logs", free0 + 1000000, "more than I have"]]
	for c in cases:
		var a := _stock(s, 0, L)
		var b := _stock(s, 1, L)
		_gift(s, c[0], c[1], c[2], c[3])
		t.check(_stock(s, 0, L) == a and _stock(s, 1, L) == b and s.gifts.is_empty(), "refused (%s): nothing moved" % c[4])
	t.check(_events_for(s, 0, e0).size() >= 5, "the sender hears why: %s" % [_events_for(s, 0, e0)])
	# The receiver's storehouses are full of stone: no room for logs.
	var rc = s.players[1].colony
	rc.deposit_goods(Defs.Res.STONE, 1000000)
	s.players[0].colony.deposit_goods(L, 50)
	var room: int = rc.room_for(L)
	if room < 50:
		var a := _stock(s, 0, L)
		_gift(s, 0, 1, "logs", room + 1)
		t.check(_stock(s, 0, L) == a and s.gifts.is_empty(), "no room: refused whole (room %d)" % room)
		var ev := _events_for(s, 0, e0)
		t.check(String(ev[-1]).contains("room for only"), "the sender hears about the room: %s" % [ev[-1]])
	else:
		t.check(false, "could not fill Sam's storage (room %d)" % room)
	# A defeated colony takes nothing; a sender who is not present cannot send.
	s.players[1].defeated = true
	var a2 := _stock(s, 0, L)
	_gift(s, 0, 1, "logs", 1)
	t.check(_stock(s, 0, L) == a2 and s.gifts.is_empty(), "defeated receiver: refused")
	s.players[1].defeated = false
	s.players[1].present = false
	var b2 := _stock(s, 1, L)
	_gift(s, 1, 0, "logs", 1)
	t.check(_stock(s, 1, L) == b2 and s.gifts.is_empty(), "an absent sender's command is ignored")
	s.free()
	# Refused gifts leave the hash alone: two equal worlds, one sent nonsense gifts, same hash after 60 ticks.
	var s3 = _duo(t, 515)
	if s3 != null:
		for c in cases:
			_gift(s3, c[0], c[1], c[2], c[3])
		for i in 60:
			s2.step()
			s3.step()
		t.check(s2.state_hash() == s3.state_hash(), "refused gifts change no hash: %d / %d" % [s2.state_hash(), s3.state_hash()])
		s3.free()
	s2.free()

func test_chat_gift_clean_chat(t) -> void:
	t.check(Session.clean_chat("  hi\tthere\nfriend  ") == "hi there friend", "tabs/newlines -> spaces, trimmed")
	t.check(Session.clean_chat("a\u0001b\u0007c\u007fd\u0085e") == "abcde", "control characters dropped")
	t.check(Session.clean_chat("x‮y⁦z​w﻿") == "xyzw", "bidi / zero-width dropped")
	t.check(Session.clean_chat("[b]bold[/b] [url=x]y[/url]") == "[b]bold[/b] [url=x]y[/url]",
		"markup is kept as literal text (the UI never parses it)")
	var long := "é".repeat(500)
	t.check(Session.clean_chat(long).length() == Session.CHAT_MAX, "capped at %d" % Session.CHAT_MAX)
	t.check(Session.clean_chat("\n\t \u0001") == "", "nothing left = empty")

func test_chat_gift_rate_limit(t) -> void:
	var s = Session.new()
	s.ms_override = 10000
	var b := {}
	var got: Array = []
	for i in 4:
		got.append(s._chat_take(b))
	t.check(got == [true, true, true, false], "burst of 3 then refused: %s" % [got])
	s.ms_override = 10000 + Session.CHAT_EVERY_MS - 1
	t.check(not s._chat_take(b), "not yet after %d ms" % (Session.CHAT_EVERY_MS - 1))
	s.ms_override = 10000 + Session.CHAT_EVERY_MS
	t.check(s._chat_take(b), "one more after %d ms" % Session.CHAT_EVERY_MS)
	t.check(not s._chat_take(b), "then refused again")
	s.ms_override = 60000
	got = []
	for i in 4:
		got.append(s._chat_take(b))
	t.check(got == [true, true, true, false], "a long quiet refills only to the burst: %s" % [got])
	s.free()

func test_chat_gift_host_relay(t) -> void:
	var sim = _duo(t, 515)
	if sim == null:
		return
	var s = Session.new()
	s.log_lines = false
	s.role = "host"
	s.my_pid = 0
	s.ls.sim = sim
	s.ms_override = 5000
	s._peers = {1: {"state": "active", "slot": 1, "pid": 1, "q": []}, 2: {"state": "joining", "slot": 2, "pid": 2, "q": []},
		3: {"state": "active", "slot": -1, "pid": -1, "q": []}}
	var heard: Array = []
	s.chat_line.connect(func(ln): heard.append(ln))
	s._host_msg(1, {"t": "chat", "text": " hi [b]all[/b]\n"})
	var q: Array = s._peers[1].q
	var m = JSON.parse_string(String(q[0])) if q.size() == 1 else {}
	t.check(m is Dictionary and String(m.get("t", "")) == "chat" and int(m.get("pid", -1)) == 1 and m.get("name") == "Sam"
		and m.get("text") == "hi [b]all[/b]" and m.get("kind") == "chat" and int(m.get("color", -1)) == 1, "relayed: %s" % [m])
	t.check(s._peers[2].q.is_empty(), "a joining peer gets no chat")
	t.check(s._peers[3].q.size() == 1, "every active peer gets it")
	t.check(heard.size() == 1 and heard[0].name == "Sam" and heard[0].kind == "chat" and s.chat_lines.size() == 1,
		"the host's own list: %s" % [heard])
	s._host_msg(2, {"t": "chat", "text": "early"})
	s._host_msg(3, {"t": "chat", "text": "no colony"})
	s._host_msg(1, {"t": "chat", "text": 42})
	s._host_msg(1, {"t": "chat", "text": "   "})
	t.check(s.chat_lines.size() == 1, "joining / no pid / not text / empty: dropped")
	s._host_msg(1, {"t": "chat", "text": "2"})
	s._host_msg(1, {"t": "chat", "text": "3"})
	s._host_msg(1, {"t": "chat", "text": "4 too fast"})
	var last = JSON.parse_string(String(s._peers[1].q[-1]))
	t.check(s.chat_lines.size() == 3 and last is Dictionary and String(last.get("t", "")) == "chat_no",
		"4th in a burst: chat_no to the sender only (%d lines, %s)" % [s.chat_lines.size(), last])
	t.check(s._peers[3].q.size() == 3, "others never see the refused one")
	# The host player chats too (its own bucket).
	t.check(s.send_chat("hello from the host") == "" and s.chat_lines[-1].pid == 0 and s.chat_lines[-1].name == "Owen",
		"host player chat: %s" % [s.chat_lines[-1]])
	s.send_chat("b")
	s.send_chat("c")
	t.check(s.send_chat("d") == Session.CHAT_SLOW and s.chat_lines[-1].kind == "note", "the host is rate limited too")
	# Gift lines: the giver and the receiver each get one; the list is drained.
	sim.gifts = [{"from": 1, "to": 0, "res": Defs.Res.LOGS, "n": 40}, {"from": 0, "to": 1, "res": Defs.Res.FOOD, "n": 5}]
	var n0: int = s.chat_lines.size()
	s._gift_lines()
	t.check(sim.gifts.is_empty(), "gifts drained")
	var g: Array = s.chat_lines.slice(n0)
	t.check(g.size() == 2 and g[0].kind == "gift" and g[0].name == "Sam" and g[0].text == "sent you 40 logs."
		and g[1].text == "You sent Sam 5 food." and g[1].name == "", "gift lines: %s" % [g])
	for i in Session.CHAT_KEEP + 10:
		s._chat_add(-1, "n%d" % i, "note")
	t.check(s.chat_lines.size() == Session.CHAT_KEEP, "scrollback capped at %d" % Session.CHAT_KEEP)
	s._peers = {}   # (fake peers have no socket to close)
	s.close()
	t.check(s.chat_lines.is_empty(), "close clears the lines")
	s.free()
	sim.free()

func _pump(sessions: Array, done: Callable, ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - t0 < ms:
		for x in sessions:
			x.tick(0.0)
		OS.delay_usec(500)

static func _has_line(s, kind: String, pid: int, text := "") -> bool:
	for ln in s.chat_lines:
		if ln.kind == kind and int(ln.pid) == pid and (text == "" or ln.text == text):
			return true
	return false

func test_chat_gift_websocket(t) -> void:
	var sim = Sim.new()
	sim.new_game(515)
	var h = Session.new()
	h.log_lines = false
	h.key_override = HOST_KEY
	h.mp_path = t.tmp_dir + "chat_gift/mp.json"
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
	t.check(_has_line(h, "join", 1) and _has_line(c, "join", 1), "both see Sam's join line")
	# Chat both ways; the sender's own line comes back from the host.
	t.check(c.send_chat("hello [i]host[/i]") == "", "Sam sends")
	_pump([h, c], func(): return _has_line(c, "chat", 1), 4000)
	t.check(_has_line(h, "chat", 1, "hello [i]host[/i]") and _has_line(c, "chat", 1, "hello [i]host[/i]"), "Sam's line on both")
	h.send_chat("hi Sam")
	_pump([h, c], func(): return _has_line(c, "chat", 0), 4000)
	var ln: Dictionary = {}
	for x in c.chat_lines:
		if x.kind == "chat" and int(x.pid) == 0:
			ln = x
	t.check(ln.get("name") == "Owen" and ln.get("text") == "hi Sam" and int(ln.get("color", -1)) == int(c.ls.sim.players[0].color),
		"the host's line on Sam's screen, named and coloured by the host: %s" % [ln])
	# Sam gives the host 5 logs over lockstep.
	var L := Defs.Res.LOGS
	var cs = c.ls.sim
	var have: int = int(cs.players[1].colony.stock[L]) - int(cs.players[1].colony.stock_reserved[L])
	if cs.players[1].colony.cit != null:
		have = mini(have, cs.players[1].colony.cit.public_stock(L))
	t.check(have >= 5, "Sam has 5 free logs to give: %d" % have)
	c.ls.local_command(Commands.gift(cs.tick, 0, "logs", 5))
	_pump([h, c], func(): return _has_line(h, "gift", 1) and _has_line(c, "gift", -1), 6000)
	t.check(_has_line(h, "gift", 1, "sent you 5 logs."), "host: Sam sent you 5 logs")
	t.check(_has_line(c, "gift", -1, "You sent Owen 5 logs."), "Sam: You sent Owen 5 logs")
	t.check(h.ls.sim.gifts.is_empty() and c.ls.sim.gifts.is_empty(), "both drained Sim.gifts")
	var goal: int = h.ls.turn + 100
	_pump([h, c], func(): return c.ls.turn >= goal, 8000)
	t.check(c.ls.turn >= goal and desyncs.is_empty(), "100 more turns, hashes compared, no desync: turn %d, %s" % [c.ls.turn, desyncs])
	# Sam leaves: the host sees a leave line.
	c.close()
	_pump([h], func(): return _has_line(h, "leave", 1), 6000)
	t.check(_has_line(h, "leave", 1), "host: Sam left")
	c.free()
	h.close()
	h.free()

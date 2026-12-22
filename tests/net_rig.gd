extends RefCounted
## Lane net-fix: loopback helpers for the tests/test_net_*.gd connection tests (not a test file: the runner loads
## tests/test_*.gd only). A real host Session on 127.0.0.1 with real client Sessions, and Raw: a bare WebSocket that
## sends whatever the test says, for the messages a real client never sends. Fixed test keys, never the player's.

const Sim = preload("res://sim/sim.gd")
const Session = preload("res://net/session.gd")
const Ports = preload("res://tests/net_ports.gd")

const NO_CODE := "none"   # client(), join(): send no invite code ("" = the host's)
const HOST_KEY := "rig-host-key-0123456789abcdef"

var t
var h                       # the host Session (null: it did not start)
var url := ""
var logs: Array = []        # the host's log lines
var clients: Array = []     # the client Sessions made here
var raws: Array = []

## A bare WebSocket to the host.
class Raw extends RefCounted:
	var ws := WebSocketPeer.new()
	var got: Array = []       # the JSON messages the host sent
	func open() -> bool:
		return ws.get_ready_state() == WebSocketPeer.STATE_OPEN
	func closed() -> bool:
		return ws.get_ready_state() == WebSocketPeer.STATE_CLOSED
	func poll() -> void:
		ws.poll()
		while ws.get_available_packet_count() > 0:
			var pkt := ws.get_packet()
			if ws.was_string_packet():
				var m = JSON.parse_string(pkt.get_string_from_utf8())
				if m is Dictionary:
					got.append(m)
	func say(m) -> void:
		ws.send_text(JSON.stringify(m))
	func why() -> String:     # the reason it was refused, "" = it was not
		for m in got:
			if String(m.get("t", "")) == "refuse":
				return String(m.get("why", ""))
		return ws.get_close_reason()   # the message and the close may land together: then the close has the words

## `world`: host this one, not a new game.
func _init(test, name: String, as_server := false, world = null) -> void:
	t = test
	var s = world if world != null else Sim.new()
	if world == null:
		s.new_game(515)
	h = Session.new()
	h.log_lines = false
	h.log_tap = func(line): logs.append(line)
	h.key_override = HOST_KEY
	h.mp_path = t.tmp_dir + name + "/mp.json"
	h.server = as_server
	var err: String = Ports.start_host(h, s, "Owen")
	t.check(err == "", "%s: the host listens: '%s'" % [name, err])
	if err != "":
		h.free()
		h = null
		return
	h.ls.pace = false
	url = "ws://127.0.0.1:%d" % Ports.port_of(h)

func pump(done: Callable, ms: int) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < ms:
		if done.call():
			return true
		h.tick(0.0)
		for c in clients:
			c.tick(0.0)
		for r in raws:
			r.poll()
		OS.delay_usec(500)
	return done.call()

func wait(ms: int) -> void:
	pump(func(): return false, ms)

## Run the world n turns on.
func turns(n: int, ms := 8000) -> bool:
	var goal: int = h.ls.turn + n
	return pump(func(): return h.ls.turn >= goal, ms)

## A real client on its way in. Its end reason is in ended(c).
## `old`: the old key this player had before signed joins.
func client(key: String, name: String, code := "", old := ""):
	var c = Session.new()
	c.log_lines = false
	c.key_override = key
	c.old_key_override = old
	c.ls.pace = false
	c.set_meta("ended", "")
	c.ended.connect(func(w): c.set_meta("ended", w))
	var err: String = c.start_join(url, "" if code == NO_CODE else code if code != "" else h.code, name, "")
	t.check(err == "", "%s starts to join: '%s'" % [name, err])
	clients.append(c)
	return c

func ended(c) -> String:
	return String(c.get_meta("ended", ""))

## In the world, its own colony landed or on its way.
func inside(c) -> bool:
	return c.ls.sim != null and ended(c) == ""

func join(key: String, name: String, code := "", old := ""):
	var c = client(key, name, code, old)
	pump(func(): return inside(c) or ended(c) != "", 8000)
	return c

func leave(c) -> void:
	clients.erase(c)
	c.close()
	c.free()

func raw() -> Raw:
	var r := Raw.new()
	r.ws.connect_to_url(url)
	raws.append(r)
	return r

## The hello a player with this label sends.
func hello(key: String, code := "") -> Dictionary:
	return {"t": "hello", "proto": Session.PROTO, "ver": Session.game_version(), "code": code, "pub": Session.PlayerId.labelled(key).pub}

## A new Raw that has said m (a hello) and has the host's first answer.
func greet(m: Dictionary) -> Raw:
	var x := raw()
	pump(func(): return x.open(), 3000)
	x.say(m)
	pump(func(): return not x.got.is_empty() or x.closed(), 3000)
	return x

## greet(), then the right proof: x.got holds only what the host said after it.
func knock(key: String, code := "", extra := {}) -> Raw:
	var x := greet(hello(key, code).merged(extra, true))
	if not x.got.is_empty() and String(x.got[0].t) == "prove":
		var nonce: String = x.got[0].nonce
		x.got.clear()
		x.say(Session.PlayerId.labelled(key).proof(nonce, "127.0.0.1"))
		pump(func(): return not x.got.is_empty() or x.closed(), 3000)
	return x

## The host's row for the player with this name ({} = none).
func row(name: String) -> Dictionary:
	for p in h._peers.values():
		if String(p.name) == name:
			return p
	return {}

func logged(part: String) -> int:
	var n := 0
	for l in logs:
		if String(l).contains(part):
			n += 1
	return n

func stop() -> void:
	for c in clients:
		c.close()
		c.free()
	clients.clear()
	for r in raws:
		r.ws.close()
	raws.clear()
	if h != null:
		h.close()
		h.free()
		h = null

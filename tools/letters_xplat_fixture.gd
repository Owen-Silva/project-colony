extends SceneTree
## Lane letters-fix: the letters + couriers cross-platform fixture (record, then replay on every OS).
## 3 players, seed 11 (host + joins at 300 / 600), Hard difficulty, PvP on (the default) and every colony's 2-day
## protection ended at PROT_T (a non-command poke of relations.cols, done identically by record and replay). Scenario:
##   1000  host -> P1: a letter with a gift of 10 logs (host given 200 logs at 950 by a host cheat)
##   1100  host -> P2: a gift of 20 logs into a FULL storehouse (P2 given 99999 logs at 1100 and again at the courier's
##         arrival tick - 1 and arrival tick): the courier keeps nothing there, the leftover rides home
##   1200  P2 -> host: a plain letter; two squads of host swordsmen are spawned on its path just before it passes:
##         the courier is stopped by PvP (Hard: the colonist dies), the letter is lost
##   after the first letter arrives at P1 (+30 ticks): P1 marks it read and writes back to the host (the reply)
## Commands are stamped, JSON round-tripped and recorded as [tick, cmd] (record enqueues the same round-tripped copy the
## replay enqueues). Hashes are recorded every `every` ticks (as strings) with per-part hashes for diagnosis.
##
## Routes are real, and only real: record plans each letter at the tick it is sent with CourierRoute.plan on the
## live world (sender's colony home -> recipient's colony home) and stores CourierRoute.encode(keys) in the command's
## "route" (contract C1/C2: the sim checks + decodes it and never plans). Replay applies the recorded commands exactly
## as recorded and never plans; a fixture whose "route" is not "real" is refused (re-record it). The ambush squads stand
## on tiles of the recorded route (the courier's decoded path). There is no synthetic route and no --real-route flag.
##
## godot --headless --path . -s tools/letters_xplat_fixture.gd -- [--seed=11 --ticks=30000 --every=500 --out=path.json]
##     (30000 ticks: real routes on seed 11 are 447-596 steps at 16-23 ticks a step, so the 0>2 courier is back by ~28.5k)
##     (record; prints LETTERS REC start / routes / travel / counts / facts / end, then
##      LETTERS REC os=<os> end=<hash> sha=<sha256 of the fixture JSON without its "os" and "arch" keys>)
## godot --headless --path . -s tools/letters_xplat_fixture.gd -- --replay=path.json   (replay + verdict)
## Replay prints: LETTERS XPLAT start ..., LETTERS routes ..., LETTERS travel ..., LETTERS counts ...,
##   LETTERS recorder_match checked=N diff=M, then one of
##   LETTERS XPLAT ok os=<os> checked=.. end=<hash> route=real ...   |   LETTERS XPLAT FAIL os=<os> <reasons>
## The fixture JSON is not committed (tools/cloud_letters_xplat.sh records into xplat_out/).

const Sim = preload("res://sim/sim.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Commands = preload("res://sim/commands.gd")
const CA = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const CourierRoute = preload("res://sim/courier_route.gd")
const Rel = preload("res://sim/army/relations.gd")
const R = preload("res://tools/lockstep_replay.gd")

const PROT_T := 900          # every colony's protection ends here (setup poke, record and replay alike)
const HOST := 0
const P1 := 1
const P2 := 2

var s
var rec: Array = []          # [[tick, cmd], ...] (JSON round-tripped)
var todo: Array = []         # record: [[tick, cmd, by], ...] still to send (insertion order within a tick)
var routes := {}            # "from>to" -> route length in steps (from the letter commands as enqueued)
var no_route: PackedStringArray = []   # "from>to" of letters enqueued with an empty route
var facts := {}              # "from>to" -> {id, sent, n, arrived, got, home, back, lost, stopped, kill}
var counts := {"sent": 0, "delivered": 0, "lost": 0, "home": 0, "gift_got": 0, "leftover": 0, "stopped": 0,
	"kills": 0}
var reacted := {}            # record: reactions already scheduled

func _initialize() -> void:
	# A recording starts in a world with the shared clock and the old storms, whatever a new world of the game starts with.
	Sim.sun_new_worlds = false
	Sim.weather_new_worlds = false
	var args := {}
	for a: String in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	if args.has("replay"):
		_replay(String(args["replay"]))
		quit(0)
		return
	var ok := _record(int(args.get("seed", "11")), int(args.get("ticks", "30000")), int(args.get("every", "500")),
		String(args.get("out", "res://xplat_out/letters_xplat.json")))
	quit(0 if ok else 1)

# --- shared ------------------------------------------------------------------------------------------------------

## Non-command world setup, called before the tick's commands in record AND replay (same ticks, same effect).
func _setup(t: int) -> void:
	if t == PROT_T and s.relations != null:
		var c: PackedInt64Array = s.relations.cols
		for p in s.players.size():
			c[p * Rel.K_N + Rel.K_PROT_UNTIL] = t
		s.relations.cols = c

## Notes a letter command as it is enqueued (record and replay alike): its route length, or no_route when empty.
func _note_route(cmd: Dictionary) -> void:
	if String(cmd.get("type", "")) != "letter":
		return
	var k := "%d>%d" % [int(cmd.get("by", -1)), int(cmd.get("to", -1))]
	var rt := String(cmd.get("route", ""))
	routes[k] = rt.length()
	if rt == "":
		no_route.append(k)

## The route and travel lines (pre = "LETTERS REC " in record, "LETTERS " in replay). travel ticks run from the step
## the letter was sent to the step it arrived (or was lost); -1 when neither happened.
func _route_lines(pre: String) -> void:
	var ks: Array = routes.keys()
	ks.sort()
	var lens: PackedStringArray = []
	for k in ks:
		lens.append("%s:%d" % [k, int(routes[k])])
	print("%sroutes route=real lens=%s no_route=%d" % [pre, ",".join(lens), no_route.size()])
	for k in ks:
		var f: Dictionary = facts.get(k, {})
		var sent: int = int(f.get("sent", -1))
		var arr: int = int(f.get("arrived", -1))
		var lost: int = int(f.get("lost", -1))
		var stop_t: int = arr if arr >= 0 else lost
		var how: String = "arrived" if arr >= 0 else ("lost" if lost >= 0 else "none")
		var tt: int = -1
		if sent >= 0 and stop_t >= 0:
			tt = stop_t - sent
		print("%stravel %s len=%d sent=%d %s=%d ticks=%d sec=%.1f" % [pre, k, int(routes[k]), sent, how, stop_t, tt,
			float(tt) / float(Defs.TICK_RATE) if tt >= 0 else -1.0])

## The real route from `by`'s colony home to `to`'s (CourierRoute.plan on the live world, then encode); "" when either
## colony is missing or the planner found nothing that passes check().
func _real_route(by: int, to: int) -> String:
	var a = s.player(by)
	var b = s.player(to)
	if a == null or b == null or a.colony == null or b.colony == null:
		return ""
	var ah: Vector2i = a.colony.home
	var bh: Vector2i = b.colony.home
	var keys: PackedInt32Array = CourierRoute.plan(s.world, ah, bh)
	if keys.size() < 2:
		return ""
	var rt: String = CourierRoute.encode(keys)
	if not CourierRoute.check(ah, rt, bh):
		return ""
	return rt

## One tick: setup, the tick's commands (enq), step, the news drained into facts / counts, housekeeping.
func _tick(enq: Callable) -> Array:
	var t: int = s.tick
	_setup(t)
	enq.call(t)
	s.step()
	var seen: Array = []
	if s.letters != null:
		seen = (s.letters.news as Array).duplicate()
		s.letters.news.clear()
		for e in seen:
			_fact(e)
	if s.tick % 64 == 0:
		s.events.clear()
		s.event_to.clear()
		Pathfind.fail_log.clear()
	return seen

func _fact(e: Dictionary) -> void:
	var k := "%d>%d" % [int(e.from), int(e.to)]
	if not facts.has(k):
		facts[k] = {"id": int(e.letter), "sent": -1, "n": 0, "arrived": -1, "got": -1, "home": -1, "back": -1,
			"lost": -1, "stopped": -1, "kill": 0}
	var f: Dictionary = facts[k]
	var now: int = s.tick - 1          # the tick the step ran
	match String(e.kind):
		"sent":
			counts["sent"] += 1
			f["sent"] = now
			f["n"] = int(e.n)
		"arrived":
			counts["delivered"] += 1
			f["arrived"] = now
			f["got"] = int(e.kept)
			counts["gift_got"] += maxi(0, int(e.kept))
			counts["leftover"] += maxi(0, int(e.n) - maxi(0, int(e.kept)))
		"home":
			counts["home"] += 1
			f["home"] = now
			f["back"] = int(e.n)
		"lost":
			counts["lost"] += 1
			f["lost"] = now
		"stopped":
			counts["stopped"] += 1
			f["stopped"] = now
			if _courier(int(e.letter)).is_empty():
				counts["kills"] += 1
				f["kill"] = 1

func _courier(id: int) -> Dictionary:
	if s.letters == null:
		return {}
	for c in s.letters.couriers:
		if int(c.letter) == id:
			return c
	return {}

func _new_sim(sd: int) -> void:
	s = Sim.new()
	s.new_game(sd)

## The scenario's requirements, [] when all were met.
func _unmet() -> PackedStringArray:
	var bad: PackedStringArray = []
	for k in no_route:
		bad.append("no_route(%s)" % k)
	var g: Dictionary = facts.get("0>1", {})
	if g.is_empty() or int(g.arrived) < 0 or int(g.got) <= 0:
		bad.append("no_gift_delivered(0>1 %s)" % JSON.stringify(g))
	var r: Dictionary = facts.get("1>0", {})
	if r.is_empty() or int(r.arrived) < 0:
		bad.append("no_reply_delivered(1>0 %s)" % JSON.stringify(r))
	var f: Dictionary = facts.get("0>2", {})
	if f.is_empty() or int(f.arrived) < 0 or int(f.n) - maxi(0, int(f.got)) <= 0:
		bad.append("no_storage_full_leftover(0>2 %s)" % JSON.stringify(f))
	var p: Dictionary = facts.get("2>0", {})
	if p.is_empty() or int(p.lost) < 0 or int(p.kill) != 1:
		bad.append("no_pvp_kill(2>0 %s)" % JSON.stringify(p))
	return bad

func _counts_line() -> String:
	return "sent=%d delivered=%d lost=%d couriers_home=%d gift_got=%d storage_full_leftover=%d stopped=%d pvp_kills=%d" % [
		counts.sent, counts.delivered, counts.lost, counts.home, counts.gift_got, counts.leftover, counts.stopped,
		counts.kills]

static func _canon(v) -> String:
	return JSON.stringify(JSON.parse_string(JSON.stringify(v)), "", true)

# --- record ------------------------------------------------------------------------------------------------------

func _plan(t: int, cmd: Dictionary, by: int) -> void:
	todo.append([t, cmd, by])

func _send_due(t: int) -> void:
	var keep: Array = []
	for d in todo:
		if int(d[0]) != t:
			keep.append(d)
			continue
		var cmd: Dictionary = d[1]
		cmd["tick"] = t
		cmd["by"] = int(d[2])
		if String(cmd.get("type", "")) == "letter" and String(cmd.get("route", "")) == "":
			cmd["route"] = _real_route(int(d[2]), int(cmd.get("to", -1)))   # planned now, on the live world
		var c: Dictionary = JSON.parse_string(JSON.stringify(cmd))
		rec.append([t, c.duplicate(true)])
		_note_route(c)
		s.enqueue_net(c)
	todo = keep

func _record(sd: int, ticks: int, every: int, out: String) -> bool:
	_new_sim(sd)
	print("LETTERS REC start seed=%d ticks=%d every=%d route=real os=%s" % [sd, ticks, every,
		OS.get_name().to_lower()])
	_plan(0, Commands.player_names(0, HOST, "Host", "Free Folk", 0), -1)
	_plan(0, Commands.set_difficulty(0, Defs.Difficulty.HARD), -1)
	_plan(0, Commands.pvp(0, true), -1)              # the default: a no-op that puts the type in the stream
	_plan(300, Commands.player_join(0, P1, "P1", "Free Folk", P1), -1)
	_plan(600, Commands.player_join(0, P2, "P2", "Free Folk", P2), -1)
	_plan(950, Commands.cheat(0, "give", ["logs", 200], HOST), -1)
	_plan(1000, Commands.letter(0, P1, "Greetings from the Host colony. Ten logs for your first winter.", "logs", 10),
		HOST)
	_plan(1100, Commands.cheat(0, "give", ["logs", 99999], P2), -1)
	_plan(1100, Commands.letter(0, P2, "Twenty logs, if you have room for them.", "logs", 20), HOST)
	_plan(1200, Commands.letter(0, HOST, "A letter that never arrives.", "", 0), P2)
	var hashes: Array = []
	var part_rows: Array = []
	for _i in ticks:
		var seen := _tick(_send_due)
		for e in seen:
			_react(e)
		if s.tick % every == 0:
			hashes.append([s.tick, str(s.state_hash())])
			var pd := {}
			for pr in R.parts(s):
				pd[pr[0]] = pr[1]
			part_rows.append([s.tick, pd])
	var end_h := str(s.state_hash())
	var bad := _unmet()
	_route_lines("LETTERS REC ")
	print("LETTERS REC counts %s" % _counts_line())
	print("LETTERS REC facts %s" % _canon(facts))
	print("LETTERS REC end tick=%d hash=%s cmds=%d checks=%d unsent=%d scenario=%s" % [s.tick, end_h, rec.size(),
		hashes.size(), todo.size(), "ok" if bad.is_empty() else "; ".join(bad)])
	var doc := {"made_by": "tools/letters_xplat_fixture.gd", "seed": sd, "ticks": ticks, "every": every,
		"route": "real", "prot_t": PROT_T, "cmds": rec,
		"hashes": hashes, "parts": part_rows, "end": {"tick": s.tick, "hash": end_h}, "facts": facts,
		"counts": counts, "engine": Engine.get_version_info().string, "os": OS.get_name(),
		"arch": Engine.get_architecture_name()}
	var core: Dictionary = doc.duplicate()
	core.erase("os")
	core.erase("arch")
	var sha: String = JSON.stringify(core).sha256_text()   # host-independent: equal on every OS iff the content is
	var ok := _write(out, JSON.stringify(doc))
	if ok:
		print("LETTERS REC os=%s end=%s sha=%s" % [OS.get_name().to_lower(), end_h, sha])
	return ok

## Record-only reactions to what happened this step (scheduled as commands, so the replay just replays them).
func _react(e: Dictionary) -> void:
	var kind := String(e.kind)
	var from := int(e.from)
	var to := int(e.to)
	var id := int(e.letter)
	if kind == "arrived" and from == HOST and to == P1 and not reacted.has("reply"):
		reacted["reply"] = true
		_plan(s.tick + 30, Commands.letter_read(0, [id]), P1)
		_plan(s.tick + 30, Commands.letter(0, HOST, "Thank you for the logs, [b]neighbour[/b]! Write again.", "",
			0), P1)
	elif kind == "sent" and from == HOST and to == P2 and not reacted.has("full"):
		reacted["full"] = true
		var c := _courier(id)
		if not c.is_empty():
			var at: int = s.letters.leg_end(c)
			for t in [at - 1, at]:
				if t >= s.tick:
					_plan(t, Commands.cheat(0, "give", ["logs", 99999], P2), -1)
	elif kind == "sent" and from == P2 and to == HOST and not reacted.has("ambush"):
		reacted["ambush"] = true
		var c := _courier(id)
		if c.is_empty():
			return
		var keys: PackedInt32Array = c.path
		var cum: PackedInt32Array = s.letters.cum_of(c)
		var used := {}
		for frac in [2, 3]:            # at about 1/2 and 3/4 of the way, on open ground if there is any near
			var k := _open_index(keys, keys.size() * frac / 4)
			if k < 0 or used.has(k):
				continue
			used[k] = true
			var tile := Defs.key_tile(keys[k])
			var when := maxi(s.tick, int(c.t0) + cum[k] - 45)
			_plan(when, CA.army_spawn(0, "swordsman", AD.player_faction(HOST), tile.x, tile.y, 3, -2), -1)

## The path index nearest `want` (searching outward) whose tile is passable and not built on; -1 if the path is empty.
func _open_index(keys: PackedInt32Array, want: int) -> int:
	if keys.is_empty():
		return -1
	want = clampi(want, 0, keys.size() - 1)
	for d in keys.size():
		for k in [want + d, want - d]:
			if k < 0 or k >= keys.size():
				continue
			var t := Defs.key_tile(keys[k])
			if s.world.passable(t.x, t.y) and not s.world.blocked.has(keys[k]):
				return k
	return want

func _write(out: String, text: String) -> bool:
	var dir := out.get_base_dir()
	if dir != "" and not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(out, FileAccess.WRITE)
	if f == null:
		print("LETTERS REC error: cannot write %s" % out)
		return false
	f.store_string(text)
	f.close()
	print("LETTERS REC wrote %s bytes=%d" % [out, text.length()])
	return true

# --- replay ------------------------------------------------------------------------------------------------------

func _replay(path: String) -> void:
	var osn := OS.get_name().to_lower()
	var text := FileAccess.get_file_as_string(path)
	var fx = JSON.parse_string(text) if text != "" else null
	if typeof(fx) != TYPE_DICTIONARY:
		print("LETTERS error: cannot read fixture %s" % path)
		print("LETTERS XPLAT FAIL os=%s no_fixture" % osn)
		return
	var fx_route := String(fx.get("route", "synthetic"))
	if fx_route != "real":
		print("LETTERS XPLAT FAIL os=%s fixture_route=%s (re-record: routes are real only)" % [osn, fx_route])
		return
	var ticks := int(fx.get("ticks", 0))
	var every := int(fx.get("every", 150))
	var cmds: Array = fx.get("cmds", [])
	var want := {}
	for hh in fx.get("hashes", []):
		want[int(hh[0])] = String(hh[1])
	var want_parts := {}
	for row in fx.get("parts", []):
		want_parts[int(row[0])] = row[1]
	print("LETTERS XPLAT start os=%s arch=%s engine=%s seed=%d ticks=%d every=%d cmds=%d route=real rec_os=%s fixture=%s" % [
		osn, Engine.get_architecture_name(), Engine.get_version_info().string, int(fx.get("seed", 11)), ticks, every,
		cmds.size(), String(fx.get("os", "?")), path])
	var t0 := Time.get_ticks_msec()
	_new_sim(int(fx.get("seed", 11)))
	var ci := [0]
	var enq := func(t: int) -> void:
		while ci[0] < cmds.size() and int(cmds[ci[0]][0]) == t:
			var c: Dictionary = (cmds[ci[0]][1] as Dictionary).duplicate(true)
			_note_route(c)
			s.enqueue_net(c)
			ci[0] += 1
	var checked := 0
	var ndiff := 0
	var first_diff := -1
	for _i in ticks:
		_tick(enq)
		if s.tick % every == 0 and want.has(s.tick):
			checked += 1
			var hv := str(s.state_hash())
			if hv != String(want[s.tick]):
				ndiff += 1
				if first_diff < 0:
					first_diff = s.tick
				if ndiff <= 5:
					print("LETTERS rec tick=%d DIFF rec=%s replay=%s parts=%s" % [s.tick, want[s.tick], hv,
						",".join(R._diff_names(R.parts(s), want_parts.get(s.tick, {})))])
	var end_h := str(s.state_hash())
	var fend: Dictionary = fx.get("end", {})
	var end_ok: bool = int(fend.get("tick", -1)) == s.tick and String(fend.get("hash", "")) == end_h
	_route_lines("LETTERS ")
	print("LETTERS counts %s" % _counts_line())
	print("LETTERS facts %s" % _canon(facts))
	print("LETTERS end tick=%d hash=%s rec_hash=%s %s unapplied_cmds=%d ms=%d" % [s.tick, end_h,
		String(fend.get("hash", "?")), "same" if end_ok else "DIFF", cmds.size() - ci[0], Time.get_ticks_msec() - t0])
	print("LETTERS recorder_match checked=%d diff=%d first_diff=%d" % [checked, ndiff, first_diff])
	var bad := _unmet()
	if checked == 0 or ndiff != 0:
		bad.append("recorder_match checked=%d diff=%d first_diff=%d" % [checked, ndiff, first_diff])
	if not end_ok:
		bad.append("end_hash rec=%s replay=%s" % [String(fend.get("hash", "?")), end_h])
	if ci[0] != cmds.size():
		bad.append("unapplied_cmds=%d" % (cmds.size() - ci[0]))
	if _canon(facts) != _canon(fx.get("facts", {})):
		bad.append("facts_differ rec=%s replay=%s" % [_canon(fx.get("facts", {})), _canon(facts)])
	if _canon(counts) != _canon(fx.get("counts", {})):
		bad.append("counts_differ rec=%s replay=%s" % [_canon(fx.get("counts", {})), _canon(counts)])
	if bad.is_empty():
		print("LETTERS XPLAT ok os=%s checked=%d end=%s route=real %s" % [osn, checked, end_h,
			_counts_line().replace(" ", ",")])
	else:
		print("LETTERS XPLAT FAIL os=%s %s" % [osn, "; ".join(bad)])

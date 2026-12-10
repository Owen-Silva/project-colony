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
## Routes: CourierRoute.plan is a stub today, so by default both record and replay install a deterministic synthetic
## route through the Letters.plan_fn test seam: from the tile next to the sender's home, straight (diagonal while the
## rows differ) toward the recipient's home, stopping 2 tiles short of it or after --route_len steps (default 40), wrap
## aware, terrain ignored. sim.letters is created up front for that (it is null until the first letter otherwise; an
## empty Letters has no state, so it is neither hashed nor saved and the hashes are those of a lazily created one).
## --real-route leaves sim.letters null and plan_fn unset (the real planner): re-record with it once letters-route
## merges. The fixture's "route" key tells the replay which one to use.
##
## godot --headless --path . -s tools/letters_xplat_fixture.gd -- [--seed=11 --ticks=5400 --every=150 --route_len=40
##     --real-route --out=path.json]                     (record)
## godot --headless --path . -s tools/letters_xplat_fixture.gd -- --replay=path.json   (replay + verdict)
## Replay prints: LETTERS XPLAT start ..., LETTERS counts ..., LETTERS recorder_match checked=N diff=M, then one of
##   LETTERS XPLAT ok os=<os> ...   |   LETTERS XPLAT FAIL os=<os> <reasons>
## The fixture JSON is not committed (tools/cloud_letters_xplat.sh records into xplat_out/).

const Sim = preload("res://sim/sim.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Commands = preload("res://sim/commands.gd")
const CA = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const Letters = preload("res://sim/letters.gd")
const Rel = preload("res://sim/army/relations.gd")
const R = preload("res://tools/lockstep_replay.gd")

const PROT_T := 900          # every colony's protection ends here (setup poke, record and replay alike)
const HOST := 0
const P1 := 1
const P2 := 2

var s
var rec: Array = []          # [[tick, cmd], ...] (JSON round-tripped)
var todo: Array = []         # record: [[tick, cmd, by], ...] still to send (insertion order within a tick)
var synthetic := true
var route_len := 40
var facts := {}              # "from>to" -> {id, sent, n, arrived, got, home, back, lost, stopped, kill}
var counts := {"sent": 0, "delivered": 0, "lost": 0, "home": 0, "gift_got": 0, "leftover": 0, "stopped": 0,
	"kills": 0}
var reacted := {}            # record: reactions already scheduled

func _initialize() -> void:
	var args := {}
	for a: String in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	if args.has("replay"):
		_replay(String(args["replay"]))
		quit(0)
		return
	synthetic = not args.has("real-route")
	route_len = maxi(2, int(args.get("route_len", "40")))
	var ok := _record(int(args.get("seed", "11")), int(args.get("ticks", "5400")), int(args.get("every", "150")),
		String(args.get("out", "res://xplat_out/letters_xplat.json")))
	quit(0 if ok else 1)

# --- shared ------------------------------------------------------------------------------------------------------

## Non-command world setup, called before the tick's commands in record AND replay (same ticks, same effect).
func _setup(t: int) -> void:
	if t == 0 and synthetic:
		s.letters = Letters.new()
		s.letters.plan_fn = Callable(self, "_synth_route")
	if t == PROT_T and s.relations != null:
		var c: PackedInt64Array = s.relations.cols
		for p in s.players.size():
			c[p * Rel.K_N + Rel.K_PROT_UNTIL] = t
		s.relations.cols = c

## The synthetic route (Letters.plan_fn): tile keys in walking order from the tile next to `a` toward `b`.
func _synth_route(_world, a: Vector2i, b: Vector2i) -> PackedInt32Array:
	var out := PackedInt32Array()
	var x := a.x
	var y := a.y
	var sx := signi(Defs.wrap_dx(b.x, a.x))
	var sy := signi(b.y - a.y)
	while out.size() < route_len:
		if Defs.wrap_dx(b.x, x) != 0:
			x = posmod(x + sx, Defs.WORLD_W)
		if y != b.y:
			y += sy
		out.append(Defs.tkey(x, y))
		if Defs.tile_dist(Vector2i(x, y), b) <= 2:
			break
	return out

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
		var c: Dictionary = JSON.parse_string(JSON.stringify(cmd))
		rec.append([t, c.duplicate(true)])
		s.enqueue_net(c)
	todo = keep

func _record(sd: int, ticks: int, every: int, out: String) -> bool:
	_new_sim(sd)
	print("LETTERS REC start seed=%d ticks=%d every=%d route=%s route_len=%d os=%s" % [sd, ticks, every,
		"synthetic" if synthetic else "real", route_len, OS.get_name()])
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
	print("LETTERS REC counts %s" % _counts_line())
	print("LETTERS REC facts %s" % _canon(facts))
	print("LETTERS REC end tick=%d hash=%s cmds=%d checks=%d unsent=%d scenario=%s" % [s.tick, end_h, rec.size(),
		hashes.size(), todo.size(), "ok" if bad.is_empty() else "; ".join(bad)])
	var doc := {"made_by": "tools/letters_xplat_fixture.gd", "seed": sd, "ticks": ticks, "every": every,
		"route": "synthetic" if synthetic else "real", "route_len": route_len, "prot_t": PROT_T, "cmds": rec,
		"hashes": hashes, "parts": part_rows, "end": {"tick": s.tick, "hash": end_h}, "facts": facts,
		"counts": counts, "engine": Engine.get_version_info().string, "os": OS.get_name(),
		"arch": Engine.get_architecture_name()}
	return _write(out, doc)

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

func _write(out: String, doc: Dictionary) -> bool:
	var text := JSON.stringify(doc)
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
	synthetic = String(fx.get("route", "synthetic")) == "synthetic"
	route_len = int(fx.get("route_len", 40))
	var ticks := int(fx.get("ticks", 0))
	var every := int(fx.get("every", 150))
	var cmds: Array = fx.get("cmds", [])
	var want := {}
	for hh in fx.get("hashes", []):
		want[int(hh[0])] = String(hh[1])
	var want_parts := {}
	for row in fx.get("parts", []):
		want_parts[int(row[0])] = row[1]
	print("LETTERS XPLAT start os=%s arch=%s engine=%s seed=%d ticks=%d every=%d cmds=%d route=%s route_len=%d rec_os=%s fixture=%s" % [
		osn, Engine.get_architecture_name(), Engine.get_version_info().string, int(fx.get("seed", 11)), ticks, every,
		cmds.size(), "synthetic" if synthetic else "real", route_len, String(fx.get("os", "?")), path])
	var t0 := Time.get_ticks_msec()
	_new_sim(int(fx.get("seed", 11)))
	var ci := [0]
	var enq := func(t: int) -> void:
		while ci[0] < cmds.size() and int(cmds[ci[0]][0]) == t:
			s.enqueue_net((cmds[ci[0]][1] as Dictionary).duplicate(true))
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
		print("LETTERS XPLAT ok os=%s checked=%d end=%s route=%s %s" % [osn, checked, end_h,
			"synthetic" if synthetic else "real", _counts_line().replace(" ", ",")])
	else:
		print("LETTERS XPLAT FAIL os=%s %s" % [osn, "; ".join(bad)])

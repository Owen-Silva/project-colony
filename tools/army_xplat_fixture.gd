extends SceneTree
## Lane army-xplat: generates the army lockstep fixtures (recorder schema of tools/lockstep_record.gd, so
## tools/lockstep_replay.gd and tools/army_pvp_replay.gd replay them). A scripted bot reads the world (homes, free
## ground, the squad ids its spawns got) and sends commands the way a lockstep peer does: each command is stamped with
## the tick it lands on, recorded as [tick, cmd] (a deep copy, before any JSON round trip) and enqueued with
## enqueue_net before step(); hashes + per-part hashes every `every` ticks. Commands never depend on combat outcomes,
## so the stream is the same on every tree that has the same world, homes and squad ids.
##
##   --scenario=army  (job b) N=1 sandbox town, seed 11: palisade run crossing a road (the crossing tile = a gate), a
##       stone wall, a tower, militia + archer squads with formation / stance, patrol / guard / focus, a bandit band
##       attacking the gate, engage, part of the stone wall taken down, retreat / stop. gate_lock and barracks recruit
##       are added only when this tree has them (see hooks(); else skipped and listed in "skipped").
##       -> tools/fixtures/lockstep_xplat_army.json
##   --scenario=sky   (v0.3.3) the army scenario in a world with the real sun and the weather ("sky": 1 in the file, the
##       replay starts the same world): Hard, from late afternoon through a whole night (tick 1500 to 6900) to the next
##       morning, a storm over the town from tick 2400 for two minutes.
##       -> tools/fixtures/lockstep_xplat_sky.json
##   --scenario=pvp   (job f) 6 players, seed 11: host + joins (pid p at p * 300; E = pid 5 joins late at 30000 and
##       stays protected), walls for B and E, then (after the others' protection ends) A raids B, B counterattacks A,
##       C joins the fight near B and goes offline mid-fight (host-stamped player_offline at 40200, back at 52000).
##       Writes TWO fixtures from one stream: role "on" (world PvP on = the default) and role "off" (the same commands
##       + a host "pvp off" at tick 0; on today's tree this is the "PvP off = today's hashes" baseline).
##       -> tools/fixtures/lockstep_xplat_army_pvp.json + lockstep_xplat_army_pvp_off.json
## Both runs carry the Probe facts of tools/army_pvp_replay.gd ("probe"), the hooks seen ("hooks") and the skipped
## steps ("skipped"). Regenerate after the army wiring lands (cloud): tools/cloud_lockstep_xplat.sh MODE=army_record
## and tools/cloud_army_pvp_xplat.sh MODE=record (both write to xplat_out/; copy into tools/fixtures/ to commit).
## godot --headless --path . -s tools/army_xplat_fixture.gd -- --scenario=army|sky|pvp [--seed=11 --ticks=N --every=E
##     --out=path(.json|.json.gz) --out_off=path]

const Sim = preload("res://sim/sim.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Commands = preload("res://sim/commands.gd")
const CA = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const R = preload("res://tools/lockstep_replay.gd")
const PR = preload("res://tools/army_pvp_replay.gd")
const Defences = preload("res://sim/army/defences.gd")
const Weather = preload("res://sim/weather.gd")

const E_PID := 5
const C_PID := 3
const C_OFF := 40200
const C_ON := 52000

var s
var rec: Array = []          # [[tick, cmd], ...]
var hk := {}
var skipped: PackedStringArray = []
var known := {}              # squad id -> true (already named)
var sq := {}                 # name -> squad id
var pending: Array = []      # [[name, faction], ...] spawned this tick, named after step()
var pre_live := {}           # squad id -> true: live before this tick's step (a freed id is reused by squads.create)
var notes := {}
var sky := false             # --scenario=sky
var seen := {"night": 0, "storm": 0, "night_storm": 0, "fallen": 0}   # sky: ticks at the home, soldiers lost
var men := 0

func _initialize() -> void:
	# A recording starts in a world with the shared clock and the old storms, whatever a new world of the game starts with.
	Sim.sun_new_worlds = false
	Sim.weather_new_worlds = false
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var sc := String(args.get("scenario", "army"))
	var sd := int(args.get("seed", "11"))
	hk = PR.hooks()
	print("GEN hooks %s" % PR.hooks_line(hk))
	var ok := false
	if sc == "army":
		ok = _gen_army(sd, int(args.get("ticks", "9000")), int(args.get("every", "300")),
			String(args.get("out", "res://tools/fixtures/lockstep_xplat_army.json")))
	elif sc == "sky":
		sky = true
		Sim.sun_new_worlds = true
		Sim.weather_new_worlds = true
		ok = _gen_army(sd, int(args.get("ticks", "9000")), int(args.get("every", "300")),
			String(args.get("out", "res://tools/fixtures/lockstep_xplat_sky.json")))
	elif sc == "pvp":
		ok = _gen_pvp(sd, int(args.get("ticks", "57000")), int(args.get("every", "900")),
			String(args.get("out", "res://tools/fixtures/lockstep_xplat_army_pvp.json")),
			String(args.get("out_off", "res://tools/fixtures/lockstep_xplat_army_pvp_off.json")))
	else:
		print("GEN error: unknown scenario ", sc)
	quit(0 if ok else 1)

# --- Sending ---------------------------------------------------------------------------------------------------------

## Stamp, record, enqueue (the lockstep recorder's net_out). by: absent = player 0 (N=1), -1 = host list, p = player.
func _send(cmd: Dictionary, by: int = -2) -> void:
	cmd["tick"] = s.tick
	if by != -2:
		cmd["by"] = by
	rec.append([s.tick, cmd.duplicate(true)])
	s.enqueue_net(cmd)

func _spawn(name: String, kind: String, fac: int, at: Vector2i, n: int, by: int = -2) -> void:
	if pending.is_empty() and s.army != null:
		pre_live.clear()
		var sqs = s.army.squads
		for i in sqs.n:
			if sqs.is_live(i):
				pre_live[i] = true
	_send(CA.army_spawn(0, kind, fac, at.x, at.y, n, -2), by)
	pending.append([name, fac])

## After step(): name the squads the spawns of this tick created (lowest new live id of the wanted faction first).
## squads.create reuses a freed id (free_ids): an id named before, dead before this step and live again after it is
## new too (W1500 got B3's id once B3 died in the trap field). The first pass alone is the old rule (pvp unchanged).
func _name_new() -> void:
	if pending.is_empty() or s.army == null:
		return
	var sqs = s.army.squads
	var now := {}
	for pe in pending:
		for i in sqs.n:
			if sqs.is_live(i) and not known.has(i) and int(sqs.faction[i]) == int(pe[1]):
				known[i] = true
				now[i] = true
				sq[pe[0]] = i
				break
		if not sq.has(pe[0]):
			for i in sqs.n:
				if sqs.is_live(i) and not pre_live.has(i) and not now.has(i) and int(sqs.faction[i]) == int(pe[1]):
					now[i] = true
					sq[pe[0]] = i
					break
		if not sq.has(pe[0]):
			sq[pe[0]] = -1
			skipped.append("squad %s not created" % pe[0])
	pending.clear()

func _order(names: Array, op: String, at: Vector2i, arg: int = 0, by: int = -2, at2: Vector2i = Vector2i(-1, -1),
		q: bool = false, target: int = -1) -> void:
	var ids: Array = []
	for nm in names:
		if int(sq.get(nm, -1)) >= 0:
			ids.append(int(sq[nm]))
	if ids.is_empty():
		skipped.append("order %s %s: no squad" % [op, str(names)])
		return
	_send(Commands.army_order(0, ids, op, at.x, at.y, q, arg, at2.x, at2.y, target), by)

## The first live member (army unit id) of squad `name`, -1 if none (read-only; used as an attack target / garrison id).
func _unit_of(name: String, k: int = 0) -> int:
	var i := int(sq.get(name, -1))
	if i < 0 or s.army == null or not s.army.squads.is_live(i):
		return -1
	var m = s.army.squads.members[i]
	return int(m[k]) if k < m.size() else -1

## Every army_order op once, plus q / arg / the drag line (a drill on squad `own` with enemy squad `foe` as target).
func _drill(own: String, foe: String, at: Vector2i, by: int = -2) -> void:
	_order([own], "move", at, 0, by, at + Vector2i(0, 3))
	_order([own], "hold", at, 120, by, Vector2i(-1, -1), true)
	_order([own], "idle", at, 0, by)
	_order([own], "attack", at, 0, by, Vector2i(-1, -1), false, _unit_of(foe))
	_order([own], "move", at + Vector2i(2, 0), 0, by, Vector2i(-1, -1), true)

## A w x h rectangle of open ground (passable, nothing built) near `near`, scanning rings outward like
## Sandbox._spot; Vector2i(-1, -1) if none within 30 tiles.
func _free_rect(near: Vector2i, w: int, h: int) -> Vector2i:
	for r in range(2, 30):
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var x := posmod(near.x + ox, Defs.WORLD_W)
				var y := near.y + oy
				var ok := true
				for ry in h:
					for rx in w:
						if s.world.blocked.has(Defs.tkey(x + rx, y + ry)) or not s.world.passable(x + rx, y + ry):
							ok = false
							break
					if not ok:
						break
				if ok:
					return Vector2i(x, y)
	return Vector2i(-1, -1)

func _home(pid: int) -> Vector2i:
	if pid < s.players.size() and s.players[pid].colony != null:
		return s.players[pid].colony.home
	return s.colony.home

# --- Recording loop ----------------------------------------------------------------------------------------------------

## Runs `ticks` ticks calling act(tick) before each step (it sends that tick's commands), the Probe after each step,
## and records hashes / parts every `every` ticks. Returns {hashes, parts, probe, end}.
func _run(ticks: int, every: int, act: Callable, probe) -> Dictionary:
	var hashes: Array = []
	var part_rows: Array = []
	for i in ticks:
		act.call(s.tick)
		s.step()
		_name_new()
		probe.step(s)
		if obs.is_valid():
			obs.call()
		if s.tick % 64 == 0:
			s.events.clear()
			s.event_to.clear()
			Pathfind.fail_log.clear()
		if s.tick % every == 0:
			var h: int = s.state_hash()
			hashes.append([s.tick, h])
			var pd := {}
			for pr in R.parts(s):
				pd[pr[0]] = pr[1]
			part_rows.append([s.tick, pd])
			if s.tick % (every * 10) == 0:
				print("GEN tick=%d hash=%d cmds=%d squads=%d pvp_hits=%d" % [s.tick, h, rec.size(),
					s.army.squads.n if s.army != null else 0, probe.pvp_total()])
	return {"hashes": hashes, "parts": part_rows, "probe": JSON.parse_string(JSON.stringify(probe.facts())),
		"end": {"tick": s.tick, "hash": s.state_hash()}}

func _write(out: String, doc: Dictionary) -> bool:
	var text := JSON.stringify(doc)
	var f := FileAccess.open(out, FileAccess.WRITE)
	if f == null:
		print("GEN error: cannot write ", out)
		return false
	if out.ends_with(".gz"):
		f.store_buffer(text.to_utf8_buffer().compress(FileAccess.COMPRESSION_GZIP))
	else:
		f.store_string(text)
	f.close()
	print("GEN wrote %s bytes=%d" % [out, text.length()])
	return true

func _doc(sd: int, start: String, ticks: int, every: int, run: Dictionary, extra: Dictionary) -> Dictionary:
	var types := {}
	for r in rec:
		var ty := String(r[1].get("type", "?"))
		types[ty] = int(types.get(ty, 0)) + 1
	print("GEN types %s" % JSON.stringify(types, "", true))
	var miss: PackedStringArray = []
	for ty in ["army_order", "army_focus", "squad_set", "wall", "wall_remove", "gate_lock", "recruit", "discharge",
			"trap", "trap_remove", "garrison", "ungarrison", "army_spawn", "pvp", "place"]:
		if int(types.get(ty, 0)) == 0:
			miss.append(ty)
	var ops := {}
	for r in rec:
		if String(r[1].get("type", "")) == "army_order":
			ops[String(r[1].get("op", ""))] = true
			if bool(r[1].get("q", false)):
				ops["q"] = true
	for op in CA.ORDER_OPS + ["q"]:
		if not ops.has(op):
			miss.append("op:" + op)
	print("GEN types missing %s" % ("none" if miss.is_empty() else ",".join(miss)))
	var d := {"seed": sd, "start": start, "ticks": ticks, "every": every, "cmds": rec, "hashes": run["hashes"],
		"parts": run["parts"], "end": run["end"], "probe": run["probe"], "hooks": hk, "skipped": Array(skipped),
		"made_by": "tools/army_xplat_fixture.gd", "engine": Engine.get_version_info().string, "os": OS.get_name(),
		"arch": Engine.get_architecture_name()}
	d.merge(extra)
	return d

# --- (b) N=1 army fixture ---------------------------------------------------------------------------------------------

var _a := {}   # layout of the army scenario (tiles), filled at tick 0

func _gen_army(sd: int, ticks: int, every: int, out: String) -> bool:
	s = Sim.new()
	s.new_game(sd)
	Sandbox.setup_new(s, "town", true)
	var h: Vector2i = s.colony.home
	var r1 := _free_rect(h + Vector2i(10, -6), 11, 13)     # road across the middle row, palisade down the middle col
	var r2 := _free_rect(h + Vector2i(-14, -6), 1, 13)     # stone wall column
	_a = {"r1": r1, "r2": r2, "h": h}
	print("GEN army home=%s r1=%s r2=%s" % [h, r1, r2])
	if r1.x < 0:
		skipped.append("no 11x13 open ground for the palisade + road")
	if r2.x < 0:
		skipped.append("no 1x13 open ground for the stone wall")
	var probe = PR.Probe.new(-1)
	obs = _obs_army
	var run := _run(ticks, every, _act_army, probe)
	obs = Callable()
	print("GEN reached army %s" % _reached_line(["a", "b", "c", "d"]))
	print("GEN army corridor at=%s events=%s" % [_a.get("cor", Vector2i(-1, -1)), str(_a.get("cor_ev", []))])
	print("GEN army rows %s" % _rows_line())
	var w = s.colony.walls
	notes = {"walls": w.n, "squads": s.army.squads.n if s.army != null else 0,
		"fx_head": s.army.fx_head if s.army != null else 0, "squad_ids": sq}
	print("GEN army end tick=%d hash=%d walls=%d squads=%d fx_head=%d skipped=%s" % [s.tick, s.state_hash(), w.n,
		notes["squads"], notes["fx_head"], str(skipped)])
	var extra := {"scenario": "army", "notes": notes, "reached": reached}
	if sky:
		extra["scenario"] = "sky"
		extra["sky"] = 1
		notes["seen"] = seen
		print("GEN sky sun=%s weather=%s difficulty=%d seen=%s" % [s.sun_on, s.weather_on, s.difficulty, str(seen)])
	return _write(out, _doc(sd, "town", ticks, every, run, extra))

func _act_sky(t: int) -> void:
	match t:
		0:
			_send(Commands.cheat(0, "difficulty", ["hard"]))      # Hard: the weather also changes sight and hits
			_send(Commands.cheat(0, "time_set", [Defs.NIGHT_START - 1500]))
		2400:
			_send(Commands.cheat(0, "weather", ["storm", 120]))

func _obs_sky() -> void:
	var h: Vector2i = s.colony.home
	var night: bool = s.is_night_at(h.x)
	var storm: bool = Weather.stormy(Weather.cell_at(s, h.x, h.y))
	seen.night += int(night)
	seen.storm += int(storm)
	seen.night_storm += int(night and storm)
	var n := 0
	if s.army != null:
		for u in s.army.n:
			n += int(s.army.state[u] != AD.St.FREE)
	seen.fallen += maxi(0, men - n)
	men = n

func _act_army(t: int) -> void:
	var r1: Vector2i = _a["r1"]
	var r2: Vector2i = _a["r2"]
	var h: Vector2i = _a["h"]
	var gate := r1 + Vector2i(5, 6)
	if sky:
		_act_sky(t)
	_act_army_x(t)
	match t:
		30:
			_send(Commands.cheat(0, "give", ["logs", 400]))
			_send(Commands.cheat(0, "give", ["stone", 400]))
		60:
			if r1.x >= 0:
				_send(Commands.road(0, r1.x, gate.y, r1.x + 10, gate.y))
		90:
			if r1.x >= 0:
				_send(Commands.wall(0, gate.x, r1.y, gate.x, r1.y + 12, "palisade"))
		120:
			if r2.x >= 0:
				_send(Commands.wall(0, r2.x, r2.y, r2.x, r2.y + 12, "stone_wall"))
		150:
			if r1.x >= 0:
				_send(Commands.wall(0, gate.x + 1, r1.y, gate.x + 1, r1.y, "tower"))
		200:
			_spawn("P1", "militia", AD.player_faction(0), h + Vector2i(2, 2), 8)
		201:
			_spawn("P2", "archer", AD.player_faction(0), h + Vector2i(-2, 2), 4)
		230:
			if int(sq.get("P1", -1)) >= 0:
				_send(CA.squad_set(0, int(sq["P1"]), "formation", AD.Form.COLUMN))
				_send(CA.squad_set(0, int(sq["P1"]), "stance", AD.Stance.AGGRESSIVE))
			if int(sq.get("P2", -1)) >= 0:
				_send(CA.squad_set(0, int(sq["P2"]), "formation", AD.Form.LOOSE))
				_send(CA.squad_set(0, int(sq["P2"]), "rally", [h.x - 1, h.y + 3]))
		260:
			var tgt := gate + Vector2i(-6, 0) if r1.x >= 0 else h + Vector2i(8, 0)
			_order(["P1"], "patrol", tgt, 0, -2, h + Vector2i(3, 0))
			_order(["P2"], "guard", h + Vector2i(1, 3), 10)
		300:
			_send(CA.army_focus(0, [[gate.x, gate.y] if r1.x >= 0 else [h.x + 8, h.y], [h.x, h.y]]))
		900:   # a bandit band outside the gate (bandit squads run on their own AI; army_order moves own squads only)
			_spawn("B1", "bandit_thug", AD.Faction.BANDIT, _bandit_at(0), 6)
		901:
			_spawn("B2", "bandit_archer", AD.Faction.BANDIT, _bandit_at(2), 3)
		2400:   # the militia go out through the gate at them
			_order(["P1"], "engage", _bandit_at(0))
		3600:
			if r2.x >= 0:
				_send(Commands.wall_remove(0, r2.x, r2.y + 5, r2.x, r2.y + 7))
		3700:
			_gate_lock(gate, true)
		4000:
			_recruit(h)
		5000:
			_gate_lock(gate, false)
		6000:
			_order(["P1"], "retreat", h)
			_order(["P2"], "stop", Vector2i(-1, -1))
		7000:   # colonists had 3000 ticks to build the barracks placed at 4000
			_recruit_send()

func _gate_lock(gate: Vector2i, on: bool) -> void:
	_send(Commands.gate_lock(0, gate.x, gate.y, on))

func _recruit(h: Vector2i) -> void:
	var at := Sandbox._spot(s, "barracks", h)
	if at.x < 0:
		skipped.append("recruit (no barracks spot)")
		return
	_send(Commands.place(0, "barracks", at.x, at.y))
	_a["barracks_at"] = at

## recruit at the barracks placed at 4000 (building id read from the colony; refused, still recorded, if unbuilt).
func _recruit_send() -> void:
	if not _a.has("barracks_at"):
		return
	var at: Vector2i = _a["barracks_at"]
	for b in s.colony.buildings:
		if String(b.get("kind", "")) == "barracks" and int(b.get("x", -1)) == at.x and int(b.get("y", -1)) == at.y:
			_send(Commands.recruit(0, int(b.get("id", -1)), "militia", 3))
			notes["barracks_done"] = bool(b.get("done", false))
			return
	skipped.append("recruit (barracks not placed)")

## The bandit band's spawn tile: on the road outside the gate (or east of home without the palisade layout).
func _bandit_at(dy: int) -> Vector2i:
	var r1: Vector2i = _a["r1"]
	if r1.x >= 0:
		return r1 + Vector2i(10 + 6, 6 + dy)
	return _a["h"] + Vector2i(22, dy)

# --- (f) 6-player PvP war ---------------------------------------------------------------------------------------------

func _gen_pvp(sd: int, ticks: int, every: int, out: String, out_off: String) -> bool:
	s = Sim.new()
	s.new_game(sd)
	var probe = PR.Probe.new(E_PID)
	var run := _run(ticks, every, _act_pvp, probe)
	var stream: Array = rec.duplicate(true)
	print("GEN reached pvp %s" % _pvp_reached(probe))
	print("GEN pvp on end tick=%d hash=%d players=%d squads=%s pvp_hits=%d e_hits=%d flips=%s prot=%s skipped=%s" % [
		s.tick, s.state_hash(), s.players.size(), str(sq), probe.pvp_total(), probe.e_hits, str(probe.flips),
		str(probe.prot_flips), str(skipped)])
	var meta := {"scenario": "pvp", "protected": E_PID, "offline": [C_PID, C_OFF, C_ON], "war_pair": [1, 2],
		"squad_ids": sq}
	var d_on := _doc(sd, "survival", ticks, every, run, meta)
	d_on["pvp"] = "on"
	d_on["reached"] = _pvp_reached(probe)
	var ok := _write(out, d_on)
	# role "off": the same stream with the world's PvP setting off from tick 0 (what Session sends at start).
	s = Sim.new()
	s.new_game(sd)
	var off_cmd := Commands.pvp(0, false)
	off_cmd["by"] = -1
	rec = []
	var put := false
	for r in stream:
		if not put and int(r[0]) > 0:
			rec.append([0, off_cmd])
			put = true
		rec.append(r)
	if not put:
		rec.append([0, off_cmd])
	var probe_off = PR.Probe.new(E_PID)
	var ci := [0]
	var replay := func(t: int) -> void:
		while ci[0] < rec.size() and int(rec[ci[0]][0]) == t:
			s.enqueue_net((rec[ci[0]][1] as Dictionary).duplicate(true))
			ci[0] += 1
	var run_off := _run(ticks, every, replay, probe_off)
	print("GEN pvp off end tick=%d hash=%d pvp_hits=%d flips=%s" % [s.tick, s.state_hash(), probe_off.pvp_total(),
		str(probe_off.flips)])
	var d_off := _doc(sd, "survival", ticks, every, run_off, meta)
	d_off["pvp"] = "off"
	d_off["on_end"] = int(d_on["end"]["hash"])
	print("GEN reached pvp_off %s" % _pvp_reached(probe_off))
	return _write(out_off, d_off) and ok

func _act_pvp(t: int) -> void:
	if t == 0:
		_send(Commands.player_names(0, 0, "Host", "Free Folk", 0), -1)
	for p in range(1, 5):
		if t == p * 300:
			_send(Commands.player_join(0, p, "P%d" % p, "Free Folk", p), -1)
	if t == 30000:
		_send(Commands.player_join(0, E_PID, "P5", "Free Folk", E_PID), -1)
	var A := 1
	var B := 2
	var C := C_PID
	var D := 4
	_act_pvp_x(t)
	match t:
		31000:
			for p in [B, E_PID]:
				_send(Commands.cheat(0, "give", ["logs", 300], p), -1)
		31030:
			for p in [B, E_PID]:
				var at := _free_rect(_home(p) + Vector2i(-4, -9), 9, 1)
				if at.x >= 0:
					_send(Commands.wall(0, at.x, at.y, at.x + 8, at.y, "palisade"), p)
				else:
					skipped.append("no open ground for pid %d's palisade" % p)
		36000:
			_spawn("A1", "swordsman", AD.player_faction(A), _home(B) + Vector2i(-14, -3), 8, -1)
		36001:
			_spawn("A2", "archer", AD.player_faction(A), _home(B) + Vector2i(-16, 1), 4, -1)
		36002:
			_spawn("A3", "swordsman", AD.player_faction(A), _home(E_PID) + Vector2i(-12, 0), 6, -1)
		36003:
			_spawn("B1", "militia", AD.player_faction(B), _home(B) + Vector2i(1, 1), 8, -1)
		36004:
			_spawn("B2", "archer", AD.player_faction(B), _home(B) + Vector2i(-1, 3), 4, -1)
		36005:
			_spawn("B3", "guard", AD.player_faction(B), _home(A) + Vector2i(14, 2), 6, -1)
		36006:
			_spawn("A4", "militia", AD.player_faction(A), _home(A) + Vector2i(1, 1), 4, -1)
		36007:
			_spawn("C1", "guard", AD.player_faction(C), _home(B) + Vector2i(10, -6), 6, -1)
		36008:
			_spawn("D1", "militia", AD.player_faction(D), _home(D) + Vector2i(2, 2), 4, -1)
		36009:   # E1 holds far from A3's walk to E's home: a protected colony whose unit strikes first ends its own
			# protection (relations.pvp_hit: A3 cannot target protected E, so E is never retaliating)
			_p["e1"] = _e_post()
			_spawn("E1", "militia", AD.player_faction(E_PID), _p["e1"], 6, -1)
		37800:
			_order(["A1", "A2"], "engage", _home(B) + Vector2i(-14, -3), 0, A)
			_order(["A3"], "engage", _home(E_PID), 0, A)
			_order(["E1"], "hold", _p.get("e1", _home(E_PID)), 0, E_PID)
			_order(["D1"], "patrol", _home(D) + Vector2i(6, 0), 0, D, _home(D) + Vector2i(-6, 0))
			_order(["B1", "B2"], "engage", _home(B) + Vector2i(-14, -3), 0, B)
		38400:
			_order(["C1"], "engage", _home(B) + Vector2i(2, -2), 0, C)
		39600:
			_order(["B3"], "engage", _home(A), 0, B)
			_order(["A4"], "guard", _home(A), 8, A)
		C_OFF:
			_send(Commands.player_offline(0, C), -1)
		C_ON:
			_send(Commands.player_online(0, C), -1)
		54000:
			_order(["A1"], "retreat", _home(A), 0, A)

# --- army scenario: every command type + behaviours (a) trap struck back, (b) bandit steps around an armed trap,
# (c) "No way out: add a gate." (a palisade corridor wider than the enclosure box shuts a campfire site in), (d) haulers
# restock an army gun_turret row (wire-d4: F_FIXED unit rows T1/T2) the bandit waves ran below the request line ----------

const NO_WAY := "No way out: add a gate."
const ROW_KEY := 1 << 30     # = supply.ROW_KEY / combat.gd SUP_ROW: army turret row u's supply key is ROW_KEY + u
var reached := {}            # behaviour -> first tick seen (read-only observation of sim state)
var obs := Callable()        # called after each step (before the event clear)

func _act_army_x(t: int) -> void:
	var r1: Vector2i = _a["r1"]
	var h: Vector2i = _a["h"]
	var gate := r1 + Vector2i(5, 6)
	var tower := Vector2i(gate.x + 1, r1.y)
	if t == 0:
		_send(Commands.pvp(0, true))        # sim default is on: a no-op that puts the type in the stream
	elif t == 31:
		for g in [["iron", 400], ["planks", 300], ["parts", 60]]:
			_send(Commands.cheat(0, "give", g))
	elif t == 330:   # (a) a 3 x 3 trap field; (b) a trap line across the bandits' road approach
		var tf := _free_rect(h + Vector2i(6, 9), 3, 3)
		_a["tf"] = tf
		if tf.x >= 0:
			for k in 3:
				_send(Commands.trap(0, tf.x, tf.y + k, tf.x + 2, tf.y + k))
		else:
			skipped.append("no 3x3 ground for the trap field")
		if r1.x >= 0:
			_send(Commands.trap(0, r1.x + 12, r1.y + 3, r1.x + 12, r1.y + 9))
	elif t == 340:   # (d) gun turrets near the bandit waves; a defence through place (refused: wall tool) on record
		if r1.x >= 0:
			_send(Commands.wall(0, r1.x + 8, r1.y + 2, r1.x + 8, r1.y + 2, "gun_turret"))
			_send(Commands.wall(0, r1.x + 8, r1.y + 10, r1.x + 8, r1.y + 10, "gun_turret"))
		_send(Commands.place(0, "gun_turret", h.x + 5, h.y - 5))
	elif t == 352:   # (c) a campfire site, then a 38 x 4 palisade corridor round it (below)
		var cr := _corridor_rect(h + Vector2i(-19, -22), h)
		_a["cor"] = cr
		if cr.x < 0:
			skipped.append("no 40 x 6 open ground for the corridor")
		else:
			_send(Commands.cheat(0, "give", ["logs", 300]))
			_send(Commands.place(0, "campfire", cr.x + 18, cr.y + 1))   # its door (cr + (18, 2)) is an anchor
	elif t == 356 and _a.get("cor", Vector2i(-1, -1)).x >= 0:
		var c0: Vector2i = _a["cor"]   # every piece but the west end's lower one: open ground, no ring split yet
		_send(Commands.wall(0, c0.x, c0.y, c0.x + 37, c0.y, "palisade"))
		_send(Commands.wall(0, c0.x, c0.y + 3, c0.x + 37, c0.y + 3, "palisade"))
		_send(Commands.wall(0, c0.x + 37, c0.y + 1, c0.x + 37, c0.y + 2, "palisade"))
		_send(Commands.wall(0, c0.x, c0.y + 1, c0.x, c0.y + 1, "palisade"))
	elif t == 360 and _a.get("cor", Vector2i(-1, -1)).x >= 0:
		# The last piece shuts the corridor. Its inside runs 36 tiles east, past the 32-tile box, so _closes_why's
		# floods both reach the box edge and let it through; _gateless_note then finds the campfire door shut in.
		var c1: Vector2i = _a["cor"]
		_send(Commands.wall(0, c1.x, c1.y + 2, c1.x, c1.y + 2, "palisade"))
	elif t == 400:
		_send(Commands.move(0, 0, 1))      # a hero step (the move command type)
	elif t == 404:
		_send(Commands.move(0, 0, 0))
	elif t == 420 and _a.get("cor", Vector2i(-1, -1)).x >= 0:
		var c2: Vector2i = _a["cor"]       # open the corridor again
		_send(Commands.wall_remove(0, c2.x, c2.y + 2, c2.x, c2.y + 2))
	elif t == 1400:   # (d) wire-d4: two player gun_turret ARMY rows (F_FIXED; supply key ROW_KEY + u) in the waves' reach
		_send(Commands.cheat(0, "give", ["iron", 600]))   # the haulers' ammo crates (Defs.ARMY_JOB_RES "ammo" = iron)
		for j in 2:
			var ra := _row_at(j)
			if ra.x >= 0:
				_spawn("T%d" % (j + 1), "gun_turret", AD.player_faction(0), ra, 1)
			else:
				skipped.append("no open tile for turret row T%d" % (j + 1))
	elif t == 4600:   # the waves are over: iron for the restock whatever the builders took
		_send(Commands.cheat(0, "give", ["iron", 400]))
	match t:
		600:
			_order(["P2"], "move", tower + Vector2i(-1, 1))
		1000:
			var g := [_unit_of("P2", 0), _unit_of("P2", 1)]
			_a["garr"] = g
			_send(Commands.garrison(0, tower.x, tower.y, g))
		1200:
			if _a.has("tf") and _a["tf"].x >= 0:
				_spawn("B3", "bandit_thug", AD.Faction.BANDIT, _a["tf"] + Vector2i(1, 1), 5)
		2000:
			_send(Commands.ungarrison(0, _a.get("garr", [])))
		2100:
			_drill("P2", "B1", h + Vector2i(4, 4))
		7500:
			_send(Commands.discharge(0, [_unit_of("P2", 2)]))
			_send(Commands.discharge(0, [], int(sq.get("P1", -1))))
		8000:
			if r1.x >= 0:
				_send(Commands.trap_remove(0, r1.x + 12, r1.y + 3, r1.x + 12, r1.y + 4))
	# (d) bandit waves in the turrets' reach (11 tiles), hard enough to run a gun below the request line; quiet after
	# 4500 so the haulers can restock
	if t >= 1500 and t <= 4500 and (t - 1500) % 300 == 0:
		var wat := _free_rect(_bandit_at((t / 300) % 3 - 1), 3, 3)
		if wat.x >= 0:
			_spawn("W%d" % t, "bandit_thug", AD.Faction.BANDIT, wat + Vector2i(1, 1), 10)
		else:
			skipped.append("no open ground for wave W%d" % t)

## (d) Turret row j's tile: east of the palisade between the two defences turrets (r1 + (8, 4) / (8, 8)), 6..10 tiles
## from the waves (gun_turret rng 110 = 11 tiles); without the layout 15 east of home. A taken tile (wall piece, road,
## trap, building) moves to the nearest open one.
func _row_at(j: int) -> Vector2i:
	var r1: Vector2i = _a["r1"]
	var hh: Vector2i = _a["h"]
	var at: Vector2i = r1 + Vector2i(8, 4 + 4 * j) if r1.x >= 0 else hh + Vector2i(15, -2 + 4 * j)
	at.x = posmod(at.x, Defs.WORLD_W)
	var k := Defs.tkey(at.x, at.y)
	if s.world.blocked.has(k) or not s.world.passable(at.x, at.y) or s.colony.roads.has(k) \
			or s.colony.walls.piece_at(at.x, at.y) >= 0 or (s.defences != null and s.defences.has_trap(at.x, at.y)):
		return _free_rect(at, 1, 1)
	return at

## (d) Read-only: the rows' rounds (supply.turret_amount(ROW_KEY + u, "ammo")); reached d = a row at or below the
## request line (REQ_PCT of army.ammomax) got rounds back (a hauler's delivery: nothing else adds row rounds).
func _obs_rows(t: int) -> void:
	var ar = s.army
	if ar == null or (not _a.has("rows") and not sq.has("T1")):
		return
	if not _a.has("rows"):
		var ru: Array = []
		for nm in ["T1", "T2"]:
			var u0 := _unit_of(nm)
			if u0 >= 0 and ar.supply.has_turret(ROW_KEY + u0):
				ru.append(u0)
			else:
				skipped.append("turret row %s not tracked" % nm)
		_a["rows"] = ru
		_a["row_st"] = {}
	var st: Dictionary = _a["row_st"]
	for u in _a["rows"]:
		var ui := int(u)
		var e: Dictionary = st.get(ui, {"lo": -1, "dry": -1, "up": -1, "gone": -1, "end": -1})
		var k: int = ROW_KEY + ui
		if int(e["gone"]) < 0 and (not ar.is_live(ui) or not ar.supply.has_turret(k)):
			e["gone"] = t
		if int(e["gone"]) < 0:
			var am: int = ar.supply.turret_amount(k, "ammo")
			var lo: int = int(e["lo"])
			if lo < 0 or am < lo:
				e["lo"] = am
			elif am > lo and lo * 100 <= int(ar.ammomax[ui]) * Defences.REQ_PCT and int(e["up"]) < 0:
				e["up"] = t
				if not reached.has("d"):
					reached["d"] = t   # a row at or below the request line got rounds back
			if am == 0 and int(e["dry"]) < 0:
				e["dry"] = t
			e["end"] = am
		st[ui] = e

func _rows_line() -> String:
	var parts: PackedStringArray = []
	var st: Dictionary = _a.get("row_st", {})
	for u in _a.get("rows", []):
		var e: Dictionary = st.get(int(u), {})
		var at := Vector2i(-1, -1)
		if s.army != null and s.army.is_live(int(u)):
			at = Defs.key_tile(int(s.army.tk[int(u)]))
		parts.append("u%d@%s:min=%d dry@%d up@%d gone@%d end=%d" % [int(u), str(at), int(e.get("lo", -1)),
			int(e.get("dry", -1)), int(e.get("up", -1)), int(e.get("gone", -1)), int(e.get("end", -1))])
	return "n=%d %s" % [parts.size(), " ".join(parts)]

## (c) The top-left of a 38 x 4 corridor whose tiles and a 1-tile margin (40 x 6) are open ground with no road (a
## road piece would be a gate), trap, wall piece or building, inside the colony radius and 3+ tiles from the hero (a
## wall skips the hero's tile); rings outward from `near`, (-1, -1) if none within 24.
func _corridor_rect(near: Vector2i, home: Vector2i) -> Vector2i:
	var hero: Vector2i = s.hero_tile_for(0)
	for r in range(0, 24):
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var x := posmod(near.x + ox, Defs.WORLD_W)
				if _corridor_ok(x, near.y + oy, home, hero):
					return Vector2i(x, near.y + oy)
	return Vector2i(-1, -1)

func _corridor_ok(x: int, y: int, home: Vector2i, hero: Vector2i) -> bool:
	for ry in range(-1, 5):
		var ty := y + ry
		if ty < 0 or ty >= Defs.WORLD_H:
			return false
		for rx in range(-1, 39):
			var tx := posmod(x + rx, Defs.WORLD_W)
			var k := Defs.tkey(tx, ty)
			if Defs.tile_dist(Vector2i(tx, ty), home) > Defs.COLONY_RADIUS - 2 or Defs.tile_dist(Vector2i(tx, ty), hero) <= 2 \
					or s.world.blocked.has(k) or not s.world.passable(tx, ty) or s.colony.roads.has(k) \
					or s.colony.walls.piece_at(tx, ty) >= 0 or (s.defences != null and s.defences.has_trap(tx, ty)):
				return false
	return true

func _obs_army() -> void:
	if sky:
		_obs_sky()
	var t: int = s.tick
	var d = s.defences
	if t >= 352 and t <= 362:   # diagnostics: what the corridor's commands said
		for e in s.events:
			var es := str(e)
			if es.contains("wall") or es.contains("close") or es.contains("way out") or es.contains("place") \
					or es.contains("reach"):
				_a["cor_ev"] = _a.get("cor_ev", []) + ["%d:%s" % [t, es]]
	if not reached.has("c") and s.events.has(NO_WAY):
		reached["c"] = t
	_obs_rows(t)
	if d == null:
		return
	var full: int = Defences.TRAP_HP * AD.MILLI
	var nt: int = d.r_key.size()
	if not reached.has("a"):
		for i in nt:
			if d.r_hp[i] < full:
				reached["a"] = t
				break
		if nt < int(_a.get("traps_n", 0)) and t < 8000:
			reached["a"] = t   # a trap broke under the blow back
	_a["traps_n"] = nt
	if not reached.has("b") and t % 4 == 0 and nt > 0 and s.army != null:
		var ar = s.army
		var cand: Dictionary = _a.get("b_cand", {})
		for u in ar.n:
			if not ar.is_live(u) or int(ar.faction[u]) != AD.Faction.BANDIT:
				continue
			var ux: int = posmod(int(ar.x[u]), Defs.WORLD_W_SUB) >> 8
			var uy: int = int(ar.y[u]) >> 8
			for i in nt:
				var k: int = d.r_key[i]
				var kx: int = k % Defs.WORLD_W
				var ky: int = k / Defs.WORLD_W
				if d.r_armed[i] == 1 and maxi(absi(kx - ux), absi(ky - uy)) == 1 and not cand.has(k):
					cand[k] = t
		for k in cand:
			if t - int(cand[k]) >= 40 and d.trap_armed(int(k) % Defs.WORLD_W, int(k) / Defs.WORLD_W):
				reached["b"] = int(cand[k])
				break
		_a["b_cand"] = cand

func _reached_line(keys: Array) -> String:
	var parts: PackedStringArray = []
	for k in keys:
		parts.append("%s=%s" % [k, ("yes@%d" % int(reached[k])) if reached.has(k) else "no"])
	return " ".join(parts)

# --- pvp scenario: every command type; theft (A6 on B's crate while B1/B2 fight A1/A2 in the field) and a siege
# (A5 on B's remote barracks until it falls) -----------------------------------------------------------------------

var _p := {}

## E1's post: of a few spots ~24 tiles out from E's home, the open one farthest from every home and from A3's spawn
## (out of the 12-tile sight of anything that walks to a home).
func _e_post() -> Vector2i:
	var he := _home(E_PID)
	var best := he + Vector2i(1, 1)
	var best_d := -1
	for off: Vector2i in [Vector2i(24, 0), Vector2i(0, 24), Vector2i(0, -24), Vector2i(18, 18), Vector2i(18, -18),
			Vector2i(-18, 18), Vector2i(-18, -18), Vector2i(-24, 0)]:
		var at := _free_rect(he + off, 3, 3)
		if at.x < 0:
			continue
		at += Vector2i(1, 1)
		var dmin := Defs.tile_dist(at, he + Vector2i(-12, 0))
		for p in s.players.size():
			if s.players[p].colony != null:
				dmin = mini(dmin, Defs.tile_dist(at, s.players[p].colony.home))
		if dmin > best_d:
			best_d = dmin
			best = at
	if best_d < 16:
		skipped.append("E1 post only %d tiles from a home or A3" % best_d)
	return best

func _crate(pid: int) -> Vector2i:
	var c = s.players[pid].colony if pid < s.players.size() else null
	if c == null or c.buildings.is_empty():
		return _home(pid)
	return Vector2i(int(c.buildings[0].x), int(c.buildings[0].y))

## B's building id of kind `kind` at tile `at` (-1 if not there).
func _bid(pid: int, kind: String, at: Vector2i) -> int:
	for b in s.players[pid].colony.buildings:
		if String(b.kind) == kind and int(b.x) == at.x and int(b.y) == at.y:
			return int(b.id)
	return -1

func _act_pvp_x(t: int) -> void:
	var A := 1
	var B := 2
	if t == 0:
		_send(Commands.pvp(0, true), -1)      # no-op on (the default): the type is in the stream
	match t:
		31001:
			for g in [["stone", 200], ["planks", 200], ["iron", 120], ["parts", 20], ["logs", 200]]:
				for p in [A, B]:
					_send(Commands.cheat(0, "give", g, p), -1)
		31040:   # B: a gate at the palisade's end, a watchtower, a trap row; A: a gun turret
			var at := _free_rect(_home(B) + Vector2i(-4, -9), 9, 1)
			_p["bgate"] = Vector2i(at.x + 9, at.y) if at.x >= 0 else Vector2i(-1, -1)
			if at.x >= 0:
				_send(Commands.wall(0, at.x + 9, at.y, at.x + 9, at.y, "gate"), B)
			var tw := _free_rect(_home(B) + Vector2i(2, 2), 1, 1)
			_p["btower"] = tw
			_send(Commands.wall(0, tw.x, tw.y, tw.x, tw.y, "tower"), B)
			var tr := _free_rect(_home(B) + Vector2i(-7, 2), 1, 3)
			_p["btrap"] = tr
			_send(Commands.trap(0, tr.x, tr.y, tr.x, tr.y + 2), B)
			var gt := _free_rect(_home(A) + Vector2i(4, -4), 1, 1)
			_send(Commands.wall(0, gt.x, gt.y, gt.x, gt.y, "gun_turret"), A)
			_send(Commands.wall_remove(0, gt.x, gt.y), A)
			_send(Commands.wall(0, gt.x, gt.y, gt.x, gt.y, "gun_turret"), A)
		31050, 31051, 31052, 31053:   # B places four barracks (the last, farthest out, is the siege target)
			var offs := [Vector2i(5, 5), Vector2i(-9, 5), Vector2i(5, -10), Vector2i(12, 0)]
			var bt := _free_rect(_home(B) + offs[t - 31050], 3, 3)
			if bt.x >= 0:
				_send(Commands.place(0, "barracks", bt.x, bt.y), B)
				_p["bar%d" % (t - 31050)] = bt
		33000:
			var bg: Vector2i = _p.get("bgate", Vector2i(-1, -1))
			_send(Commands.gate_lock(0, bg.x, bg.y, true), B)
		34000:
			var bg2: Vector2i = _p.get("bgate", Vector2i(-1, -1))
			_send(Commands.gate_lock(0, bg2.x, bg2.y, false), B)
		36010:
			_spawn("A6", "swordsman", AD.player_faction(A), _crate(B) + Vector2i(-11, 0), 6, -1)
		36011:
			var tgt: Vector2i = _p.get("bar3", _home(B) + Vector2i(12, 0))
			_spawn("A5", "swordsman", AD.player_faction(A), tgt + Vector2i(8, 1), 8, -1)
		36300:
			var tw2: Vector2i = _p.get("btower", Vector2i(-1, -1))
			_send(Commands.garrison(0, tw2.x, tw2.y, [_unit_of("B2", 0), _unit_of("B2", 1)]), B)
		37000:
			if int(sq.get("A1", -1)) >= 0:
				_send(CA.squad_set(0, int(sq["A1"]), "formation", AD.Form.LOOSE), A)
				_send(CA.squad_set(0, int(sq["A1"]), "stance", AD.Stance.AGGRESSIVE), A)
			if int(sq.get("B1", -1)) >= 0:
				_send(CA.squad_set(0, int(sq["B1"]), "rally", [_home(B).x, _home(B).y + 2]), B)
			_send(CA.army_focus(0, [[_home(B).x, _home(B).y]]), A)
		37700:
			_send(Commands.ungarrison(0, [_unit_of("B2", 0), _unit_of("B2", 1)]), B)
		37800:   # the raid: A6 on B's crate, A5 on the remote barracks
			_order(["A6"], "engage", _crate(B), 0, A)
			_order(["A5"], "engage", _p.get("bar3", _home(B) + Vector2i(12, 0)), 0, A)
		38400:
			_order(["A5"], "guard", _p.get("bar3", _home(B) + Vector2i(12, 0)) + Vector2i(1, 1), 3, A)
		40000:
			_drill("A4", "B3", _home(A) + Vector2i(3, 0), A)
		45000:
			var b0: Vector2i = _p.get("bar0", Vector2i(-1, -1))
			_send(Commands.recruit(0, _bid(B, "barracks", b0), "militia", 2), B)
		50000:
			var tr2: Vector2i = _p.get("btrap", Vector2i(-1, -1))
			_send(Commands.trap_remove(0, tr2.x, tr2.y), B)
			_send(Commands.discharge(0, [], int(sq.get("B3", -1))), B)
			_send(Commands.discharge(0, [_unit_of("B1", 0)]), B)
		55000:
			_order(["B1", "B2"], "stop", Vector2i(-1, -1), 0, B)

func _pvp_reached(probe) -> String:
	var on_c := false
	for f in probe.flips:
		if int(f[0]) == C_PID:
			on_c = true
	return "theft=%d siege_fall=%d bdmg=%d ab=%d ba=%d c_off=%s e_hits=%d" % [probe.stolen_from[2], probe.fell[2],
		probe.bd_max[2], probe.pair(1, 2), probe.pair(2, 1), "yes" if on_c else "no", probe.e_hits]

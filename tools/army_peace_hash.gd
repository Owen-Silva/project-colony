extends SceneTree
## Stage 5 merge guard: an army-free game must play out exactly as on main. Uses only Sim / Defs / Sandbox (no army
## code), so the same file runs on main's tree and on the army tree; tools/cloud_army_peace.sh runs both on one
## runner and diffs the output. Per seed, three games with a scripted hero walk:
##   chill (the default new game), hard (difficulty 2), town (sandbox world, developed town).
## Prints "PEACE <seed> <case> t=<tick> h=<state_hash>" every PEACE_EVERY ticks, then the save JSON hash and a save
## round-trip check ("PEACE <seed> <case> save=<hash> reload=<state_hash after 300 more ticks> same=<bool>").
## Multiplayer cases (the real MP path: host-stamped SYS commands with "by" -1, player commands with "by" = pid):
##   mp2, mp6 (2 / 6 players): the host names player 0 at tick 0, players 1.. join at staggered ticks (player_join),
##   every hero walks (its own "move" commands from its join tick), player 1 goes offline and comes back
##   (player_offline / player_online), run PEACE_MP_TICKS (default 45000 = 2.5 days, past the 2-day new-colony
##   protection). mp2off: mp2 with the "pvp" lobby setting off, granted only when the tree knows the "pvp" command
##   (Commands.scope_of); a tree without it has no PvP at all, so the line must still match base.
## After each MP case an info line the diff ignores: "PEACE raids <seed> <case> wired=<bool> launched=<n>
##   raids_off=<n> pvp_cmd=<bool>" (raids shield wiring: sim.raids or creatures.raids; 0 / false on base).
## Gate (c), coordinator 12-10: games are compared only up to their first army event. The first tick (after a step)
##   that one shows prints "PEACE first_army <seed> <case> t=<tick> kind=<raid|scout|camp|called_off|pack_shield|pvp>"
##   (raid: a raid launched; camp: a bandit camp exists; called_off: a raid reached a shielded target; pack_shield:
##   creatures skipped a shielded target; pvp: relations recorded a PvP event or restart; scout is reserved: no scout
##   state exists yet), and each game ends with "PEACE compared <seed> <case> samples=<n>/<total>" (samples with
##   t < first_army). A base tree has none of these objects, so it never prints first_army; the cloud script drops
##   head-and-base samples from t >= first_army and that game's save line, then diffs the rest.
## mp2off saves the host's PvP-off choice (relations.save_dict), which base cannot: its save JSON hash goes on an
##   ignored "PEACE info <seed> mp2off save=<hash>" line; reload / same / game_over stay compared.
##   godot --headless --path . -s tools/army_peace_hash.gd   (env PEACE_SEEDS "77,4242,9001", PEACE_TICKS 36000,
##   PEACE_EVERY 3000, PEACE_CASES "chill,hard,town,mp2,mp6,mp2off", PEACE_MP_TICKS 45000)

const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Commands = preload("res://sim/commands.gd")

const DIRS := [[1, 0], [1, 1], [0, 1], [-1, 1], [-1, 0], [-1, -1], [0, -1], [1, -1], [0, 0]]

func _env(k: String, d: String) -> String:
	var v := OS.get_environment(k)
	return v if v != "" else d

func _init() -> void:
	var ticks := int(_env("PEACE_TICKS", "36000"))
	var every := maxi(1, int(_env("PEACE_EVERY", "3000")))
	var cases := _env("PEACE_CASES", "chill,hard,town,mp2,mp6,mp2off").split(",", false)
	var mp_ticks := int(_env("PEACE_MP_TICKS", "45000"))
	var t0 := Time.get_ticks_msec()
	for p in _env("PEACE_SEEDS", "77,4242,9001").split(",", false):
		for c in cases:
			var c0 := Time.get_ticks_msec()
			if String(c).begins_with("mp"):
				_run_mp(int(p), String(c), mp_ticks, every)
			else:
				_run(int(p), String(c), ticks, every)
			printerr("PEACE time %s %s ms=%d" % [p, c, Time.get_ticks_msec() - c0])
	printerr("PEACE time ms=%d" % (Time.get_ticks_msec() - t0))
	print("PEACE DONE")
	quit(0)

func _run(sd: int, c: String, ticks: int, every: int) -> void:
	var s = Sim.new()
	s.new_game(sd)
	if c == "hard":
		s.enqueue({"type": "difficulty", "value": 2, "tick": 0})
	elif c == "town":
		Sandbox.setup_new(s, Sandbox.START_TOWN)
	# The hero walks: a new heading every 450 ticks (seed-picked), sprinting a third of the time.
	var k := sd
	for t in range(0, ticks, 450):
		k = (k * 1103515245 + 12345) & 0x7fffffff
		var d: Array = DIRS[(k >> 8) % DIRS.size()]
		s.enqueue({"type": "move", "dx": d[0], "dy": d[1], "gait": "sprint" if (k >> 4) % 3 == 0 else "walk", "tick": t})
	var fa := _walk(s, sd, c, ticks, every)
	_save_check(s, sd, c, fa)

## Steps the game `ticks` times, printing a hash sample every `every` ticks, the first army event (gate c) when it
## shows and the compared-samples count at the end. Returns the first army tick, -1 = none.
func _walk(s, sd: int, c: String, ticks: int, every: int) -> int:
	var fa := -1
	var n := 0
	var tot := 0
	for i in ticks:
		s.step()
		if fa < 0:
			var kind := _army_kind(s)
			if kind != "":
				fa = s.tick
				print("PEACE first_army %d %s t=%d kind=%s" % [sd, c, fa, kind])
		if s.tick % every == 0:
			print("PEACE %d %s t=%d h=%d" % [sd, c, s.tick, s.state_hash()])
			tot += 1
			if fa < 0:
				n += 1
	print("PEACE compared %d %s samples=%d/%d" % [sd, c, n, tot])
	return fa

## The first army event visible after a step, "" = none (base trees have no raids / relations / shield counter).
func _army_kind(s) -> String:
	var r = s.get("raids")
	if r == null and s.get("creatures") != null:
		r = s.creatures.get("raids")
	var aw = r.get("awake") if r != null else null
	if r != null and (aw == null or bool(aw)):   # a dormant (lazy) Raids is not hashed or saved: no event yet
		if int(r.get("launched") if r.get("launched") != null else 0) > 0:
			return "raid"
		if int(r.get("called_off") if r.get("called_off") != null else 0) > 0:
			return "called_off"
		var cp = r.get("camps")
		if cp != null and not cp.is_empty():
			return "camp"
	var cr = s.get("creatures")
	if cr != null:
		var k = cr.get("shield_skipped")
		if k != null and int(k) > 0:
			return "pack_shield"
	var rel = s.get("relations")
	if rel != null and rel.has_method("hashed") and rel.hashed():
		return "pvp"
	return ""

## The save JSON hash and a save round-trip check: 300 more ticks on the live game and on the reloaded copy.
## fa: the game's first army tick (-1 none; the cloud script drops this line when >= 0).
func _save_check(s, sd: int, c: String, _fa: int = -1) -> void:
	var js := JSON.stringify(s.to_dict(), "", true)
	var s2 = Sim.new()
	s2.from_dict(JSON.parse_string(js))
	for i in 300:
		s.step()
		s2.step()
	if c == "mp2off":   # the PvP-off choice is saved on the army tree only (coordinator 12-10: ignored prefix)
		print("PEACE info %d %s save=%d" % [sd, c, js.hash()])
		print("PEACE %d %s reload=%d same=%s game_over=%s" % [sd, c, s2.state_hash(), str(s.state_hash() == s2.state_hash()), str(s.game_over)])
	else:
		print("PEACE %d %s save=%d reload=%d same=%s game_over=%s" % [sd, c, js.hash(), s2.state_hash(), str(s.state_hash() == s2.state_hash()), str(s.game_over)])

## A multiplayer world, joined the way net/lockstep.gd + net/session.gd do it: SYS commands from the host's system
## list ("by" -1), stamped with the tick they land on; each hero's moves as that player's own commands ("by" = pid).
## Commands for a player not yet joined, or offline, are dropped by Sim._apply on both trees alike.
func _run_mp(sd: int, c: String, ticks: int, every: int) -> void:
	var n := 6 if c == "mp6" else 2
	var s = Sim.new()
	s.new_game(sd)
	var pvp_cmd := c == "mp2off" and Commands.scope_of("pvp") != ""
	_host(s, Commands.player_names(0, 0, "Host", "Free Folk", 0))
	if pvp_cmd:   # what Session sends once at start when the world's PvP setting is off
		_host(s, {"type": "pvp", "tick": 0, "on": false})
	for pid in range(1, n):
		_host(s, Commands.player_join(pid * 1500 + pid * 7, pid, "P%d" % pid, "Free Folk", pid % 6))
	_host(s, Commands.player_offline(20000, 1))   # player 1 drops (colony keeps running) and comes back home
	_host(s, Commands.player_online(26000, 1))
	if n > 2:   # a second drop spanning the end of player 3's protection, back before the end
		_host(s, Commands.player_offline(30000, 3))
		_host(s, Commands.player_online(40000, 3))
	var k := sd
	for t in range(0, ticks, 450):
		for pid in n:
			var j := 0 if pid == 0 else pid * 1500 + pid * 7
			k = (k * 1103515245 + 12345) & 0x7fffffff
			if t < j:
				continue
			var d: Array = DIRS[(k >> 8) % DIRS.size()]
			s.enqueue({"type": "move", "dx": d[0], "dy": d[1], "gait": "sprint" if (k >> 4) % 3 == 0 else "walk",
				"tick": t, "by": pid})
	var fa := _walk(s, sd, c, ticks, every)
	print("PEACE %d %s players=%d" % [sd, c, s.players.size()])
	var r = s.get("raids")
	if r == null and s.get("creatures") != null:
		r = s.creatures.get("raids")
	var launched = r.get("launched") if r != null else null
	var off = r.get("called_off") if r != null else null
	print("PEACE raids %d %s wired=%s launched=%d raids_off=%d pvp_cmd=%s" % [sd, c, str(r != null),
		int(launched) if launched != null else 0, int(off) if off != null else 0, str(pvp_cmd)])
	_save_check(s, sd, c, fa)

func _host(s, cmd: Dictionary) -> void:
	cmd["by"] = -1
	s.enqueue(cmd)

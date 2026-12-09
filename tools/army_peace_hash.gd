extends SceneTree
## Stage 5 merge guard: an army-free game must play out exactly as on main. Uses only Sim / Defs / Sandbox (no army
## code), so the same file runs on main's tree and on the army tree; tools/cloud_army_peace.sh runs both on one
## runner and diffs the output. Per seed, three games with a scripted hero walk:
##   chill (the default new game), hard (difficulty 2), town (sandbox world, developed town).
## Prints "PEACE <seed> <case> t=<tick> h=<state_hash>" every PEACE_EVERY ticks, then the save JSON hash and a save
## round-trip check ("PEACE <seed> <case> save=<hash> reload=<state_hash after 300 more ticks> same=<bool>").
##   godot --headless --path . -s tools/army_peace_hash.gd   (env PEACE_SEEDS "77,4242,9001", PEACE_TICKS 36000,
##   PEACE_EVERY 3000, PEACE_CASES "chill,hard,town")

const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")

const DIRS := [[1, 0], [1, 1], [0, 1], [-1, 1], [-1, 0], [-1, -1], [0, -1], [1, -1], [0, 0]]

func _env(k: String, d: String) -> String:
	var v := OS.get_environment(k)
	return v if v != "" else d

func _init() -> void:
	var ticks := int(_env("PEACE_TICKS", "36000"))
	var every := maxi(1, int(_env("PEACE_EVERY", "3000")))
	var cases := _env("PEACE_CASES", "chill,hard,town").split(",", false)
	var t0 := Time.get_ticks_msec()
	for p in _env("PEACE_SEEDS", "77,4242,9001").split(",", false):
		for c in cases:
			_run(int(p), String(c), ticks, every)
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
	for i in ticks:
		s.step()
		if s.tick % every == 0:
			print("PEACE %d %s t=%d h=%d" % [sd, c, s.tick, s.state_hash()])
	var js := JSON.stringify(s.to_dict(), "", true)
	var s2 = Sim.new()
	s2.from_dict(JSON.parse_string(js))
	for i in 300:
		s.step()
		s2.step()
	print("PEACE %d %s save=%d reload=%d same=%s game_over=%s" % [sd, c, js.hash(), s2.state_hash(), str(s.state_hash() == s2.state_hash()), str(s.game_over)])

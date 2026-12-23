extends SceneTree
## lane join-hitch: the same world out of the old and the new way of saving, loading and joining.
##   mode=equal save=FILE label=L [steps=1800]  "JE L ..." lines hold no times: run it on the base's code and on this
##              code (tools/qa/cloud_join_equal.sh) and the lines must be the same, letter for letter
##   mode=spread save=FILE label=L [reps=5]     this code only: every frame of a join spread over frames (Lockstep.spread)
## This file must run on the base's code too: what only this code has is called on a script taken by load().

const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")

var a := {}
var label := "w"
var text := ""

func _initialize() -> void:
	for x in OS.get_cmdline_user_args():
		var kv := String(x).trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else "1"
	label = String(a.get("label", "w"))
	text = FileAccess.get_file_as_string(String(a.get("save", "")))
	if text == "":
		print("JE %s: no save" % label)
		quit(1)
		return
	if String(a.get("mode", "equal")) == "spread":
		_spread()
	else:
		_equal()
	quit(0)

## The save as text, without the one thing the clock writes into it.
static func _txt(sim) -> String:
	var re := RegEx.create_from_string("\"saved_at\":[0-9]+,")
	return re.sub(SaveSystem.to_json(sim, 0), "")

func _say(what: String, sim) -> void:
	var tx := _txt(sim)
	print("JE %s %s | tick=%d hash=%d text=%d md5=%s" % [label, what, sim.tick, Lockstep.state_hash(sim), tx.length(), tx.md5_text()])

func _equal() -> void:
	var steps := int(a.get("steps", "1800"))
	var s = Sim.new()
	var err := SaveSystem.from_json(text, s)
	if err != "":
		print("JE %s: load failed: %s" % [label, err])
		return
	_say("the file, loaded", s)
	for i in 5:
		s.step()
	_say("five steps on", s)
	var js := SaveSystem.to_json(s, 0)
	var s2 = Sim.new()
	SaveSystem.from_json(js, s2)
	_say("saved and loaded", s2)
	for i in steps:
		s2.step()
	_say("saved, loaded, %d steps on" % steps, s2)
	# a join on a host in one frame, then in the way of this code; both must say the same as the base's one
	for spread in [false, true]:
		var h = _host(js, spread)
		h.host_add_player(1, "P1", 1)      # (a player of this world comes back: a late world has no free seat)
		_run(h, h.turn + 1 + steps / 3)
		_say("host, a join, %d turns on" % (steps / 3), h.sim)
		h.stop()

func _host(js: String, spread: bool):
	var s = Sim.new()
	SaveSystem.from_json(js, s)
	var h = Lockstep.new()
	if "spread" in h:
		h.set("spread", spread)
	h.pace = spread and "spread" in h
	h.adaptive = false
	h.turns_per_advance = 1
	h.start_host(s, "Host")
	return h

## The joiner is only a name here (it never answers), so it is taken off once the world was sent.
func _run(h, turn: int) -> void:
	var sent := [false]
	h.snapshot_out.connect(func(_sl, _u, _t): sent[0] = true)
	var n := 0
	while h.turn < turn and n < 200000:
		n += 1
		var was: int = h.turn
		h.advance(Lockstep.TURN_DT)
		if sent[0] and h.roster.has(1):
			h.host_remove_player(1)
		if h.turn == was:
			OS.delay_usec(200)

func _spread() -> void:
	for step_ms in [12, 60]:
		var worst := {}
		for r in int(a.get("reps", "5")):
			var h = _host(text, true)
			h.set("step_ms", step_ms)
			for i in 20:
				h.advance(Lockstep.TURN_DT)
				OS.delay_usec(500)
			var emitted := [0]
			h.reloaded.connect(func(_s): emitted[0] = Time.get_ticks_usec())
			h.host_add_player(1, "P1", 1)      # (a player of this world comes back: a late world has no free seat)
			var frames: Array = []
			var was := false
			for i in 3000:
				var t0 := Time.get_ticks_usec()
				h.advance(1.0 / 60.0)
				var us := Time.get_ticks_usec() - t0
				var on: bool = h.call("loading")
				if on or was:
					frames.append(us)
				if was and not on:
					break
				was = on
				OS.delay_usec(maxi(16600 - us, 0))
			var shown: Array = []
			var wait := 0
			for us: int in frames:
				if us < 1000:
					wait += 1
				else:
					shown.append("%.0f" % (us / 1000.0))
			print("JH %s spread step_ms=%d #%d | worst frame %.1f ms | copy, load parts, last: %s ms | %d idle frames | turns held %d ms" % [
				label, step_ms, r, (int(frames.max()) if not frames.is_empty() else 0) / 1000.0, " ".join(PackedStringArray(shown)), wait, int(h.get("hold_ms"))])
			h.stop()

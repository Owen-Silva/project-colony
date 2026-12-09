extends SceneTree
## Lane cit-perf: Colony._enclosed_calc (byte-grid flood) vs _enclosed_calc_ref (the QA-1 / perf5 flood) on a real
## Sim: every tile of a (2 R + 1)^2 square round the crate, footprints 1x1, 2x2 and 3x3, at several game minutes, with
## citizens on and off. Prints "ENCB seed=S min=M cit=C n=N same=K enclosed=E ref_us=A new_us=B" per sample (answers
## and read boxes compared, so same=n is the pass) and "ENCB total same=K/N" at the end.
##   godot --headless --path . -s tools/enclosed_bench.gd -- [--seeds=1-3] [--mins=0,10,30] [--r=12]
const Defs = preload("res://sim/defs.gd")
const SimScript = preload("res://sim/sim.gd")

var opt := {"seeds": "1-3", "mins": "0,10,30", "r": 12}

func _init() -> void:
	for s in OS.get_cmdline_user_args():
		var kv := s.trim_prefix("--").split("=", true, 1)
		if kv.size() == 2 and opt.has(kv[0]):
			opt[kv[0]] = int(kv[1]) if kv[0] == "r" else kv[1]
	var ab := String(opt.seeds).split("-")
	var mins: Array = []
	for m in String(opt.mins).split(","):
		mins.append(int(m))
	var tot := 0
	var tot_same := 0
	for sd in range(int(ab[0]), int(ab[ab.size() - 1]) + 1):
		for on in [true, false]:
			SimScript.citizens_new_worlds = on
			var s = SimScript.new()
			s.new_game(sd)
			SimScript.citizens_new_worlds = false
			s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
			for m in mins:
				while s.tick < int(m) * 60 * Defs.TICK_RATE:
					s.step()
				var got := _sample(s.colony, int(opt.r))
				tot += int(got[0])
				tot_same += int(got[1])
				print("ENCB seed=%d min=%d cit=%d n=%d same=%d enclosed=%d ref_us=%.1f new_us=%.1f" % [sd, m, 1 if on else 0,
					got[0], got[1], got[2], got[3], got[4]])
	print("ENCB total same=%d/%d" % [tot_same, tot])
	quit(0)

func _sample(c, r: int) -> Array:
	var cx: int = int(c.home.x)
	var cy: int = int(c.home.y)
	var n := 0
	var same := 0
	var encl := 0
	var ref_us := 0
	var new_us := 0
	for sz in [Vector2i(1, 1), Vector2i(2, 2), Vector2i(3, 3)]:
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var x := posmod(cx + dx, Defs.WORLD_W)
				var y := cy + dy
				var t0 := Time.get_ticks_usec()
				var a: Array = c._enclosed_calc_ref(x, y, sz)
				var t1 := Time.get_ticks_usec()
				var b: Array = c._enclosed_calc(x, y, sz)
				var t2 := Time.get_ticks_usec()
				ref_us += t1 - t0
				new_us += t2 - t1
				n += 1
				if a == b:
					same += 1
				elif n - same <= 5:
					print("ENCB DIFF at %d,%d size %s: ref %s new %s" % [x, y, sz, a, b])
				if bool(a[0]):
					encl += 1
	return [n, same, encl, float(ref_us) / maxi(1, n), float(new_us) / maxi(1, n)]

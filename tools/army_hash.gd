extends SceneTree
## Bit-exact guard for army perf work (stage 5, lane A1 perf). For every scenario in tools/army_scenarios.gd
## names(), in HOT and in WARM detail: build it, run 900 ticks (its events fire at their tick, as run_ctx does,
## but with no early stop) and hash army.canonical() every 150 ticks into one SHA-256. Then the same for the
## perf layouts build_perf(400, false) and build_perf(1000, true) over 300 ticks. A pure optimisation leaves
## every line identical.
##   godot --headless --path . -s tools/army_hash.gd -- [--only=name[,name]|perf400|giant1000] [--ticks=900]
## Prints "HASH <case> <lod> <hex> live=<n> t=<ms>" per case and "HASH ALL <hex>" over all of them last.

const AD = preload("res://sim/army/army_defs.gd")

func _init() -> void:
	var AS = load("res://tools/army_scenarios.gd")
	if AS == null or not AS.can_instantiate():
		print("HASH FAIL (tools/army_scenarios.gd does not compile)")
		quit(1)
		return
	var opts := {}
	for s in OS.get_cmdline_user_args():
		if s.begins_with("--"):
			var kv := s.substr(2).split("=", true, 1)
			opts[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var only := PackedStringArray()
	if opts.has("only"):
		only = String(opts.only).split(",")
	var ticks := int(opts.get("ticks", "900"))
	var all := HashingContext.new()
	all.start(HashingContext.HASH_SHA256)
	var cases := 0
	for nm in AS.names():
		if only.size() > 0 and not only.has(nm):
			continue
		for l in [AD.Lod.HOT, AD.Lod.WARM]:
			var c: Dictionary = AS.build(nm, l)
			var h := _run(c, ticks)
			print("HASH %-9s %s %s live=%d t=%dms" % [nm, "HOT " if l == AD.Lod.HOT else "WARM", h[0], c.army.live, h[1]])
			all.update(String(h[0]).to_utf8_buffer())
			cases += 1
	for p in [["perf400", 400, false], ["giant1000", 1000, true]]:
		if only.size() > 0 and not only.has(p[0]):
			continue
		var c: Dictionary = AS.build_perf(p[1], p[2])
		c["events"] = []
		var h := _run(c, 300)
		print("HASH %-9s AUTO %s live=%d t=%dms" % [p[0], h[0], c.army.live, h[1]])
		all.update(String(h[0]).to_utf8_buffer())
		cases += 1
	if cases == 0:
		print("HASH FAIL (no cases)")
		quit(1)
		return
	print("HASH ALL %s cases=%d" % [all.finish().hex_encode().substr(0, 16), cases])
	quit(0)

## Ticks c.army `ticks` times firing c.events; returns [hex16 of the chained canonical hashes, wall ms].
func _run(c: Dictionary, ticks: int) -> Array:
	var a = c.army
	var ev: Array = c.events
	var ei := 0
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	var t0 := Time.get_ticks_msec()
	for t in ticks:
		while ei < ev.size() and int(ev[ei][0]) <= t:
			(ev[ei][1] as Callable).call(a)
			ei += 1
		a.tick(null)
		if (t + 1) % 150 == 0 or t + 1 == ticks:
			hc.update(a.canonical().to_byte_array())
	var extra := PackedInt32Array([a.live, a.n, c.walls.broken if c.get("walls") != null else -1])
	hc.update(extra.to_byte_array())
	return [hc.finish().hex_encode().substr(0, 16), Time.get_ticks_msec() - t0]

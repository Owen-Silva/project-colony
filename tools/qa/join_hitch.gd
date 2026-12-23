extends SceneTree
## lane join-hitch: what a join and a server save cost, part by part, on one saved world (made by late_prof.gd).
##   mode=bench save=FILE label=L [reps=7]   headless: text parts, load parts, the first steps after, the store's save
##   mode=probe save=FILE label=L            headless, after late_prof_patch.py: time per function in to_dict / from_dict
##   mode=killee save=FILE dir=user://X/     headless: saves without end (tools/qa/kill_save.sh kills it), "JK landed <tick>"
##   mode=killcheck save=FILE dir=user://X/ min=TICK   headless: what the kill left must load, no older than TICK
##   mode=receive save=FILE label=L [reps=5]   headless: the machine that gets the host's world, frame by frame
##   mode=view  save=FILE label=L [reps=5]   a display: the real main scene, re-attach steps and the frames after
## Lines start with "JH ". Times are the median (and worst) of the repeats, in ms. Never pointed at a player's saves.

const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const World = preload("res://sim/world.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const WorldStore = preload("res://game/world_store.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Session = preload("res://net/session.gd")
const Acc = preload("res://tools/qa/late_prof_acc.gd")
const AFTER := 60

var a := {}
var label := "w"
var text := ""
var main

func _arg(k: String, d: String) -> String:
	return String(a.get(k, d))

func _initialize() -> void:
	for x in OS.get_cmdline_user_args():
		var kv := String(x).trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else "1"
	label = _arg("label", "w")
	text = FileAccess.get_file_as_string(_arg("save", ""))
	if text == "":
		print("JH %s: no save at %s" % [label, _arg("save", "")])
		quit(1)
		return
	match _arg("mode", "bench"):
		"view":
			Engine.max_fps = 0
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
			main = load("res://main.tscn").instantiate()
			root.add_child(main)
			_view.call_deferred()
		"killee":
			_killee()
			quit(1)
		"killcheck":
			quit(_killcheck())
		"receive":
			_receive()
			quit(0)
		"probe":
			_probe()
			quit(0)
		_:
			_bench()
			quit(0)

static func _ms(v: Array) -> String:
	var w := v.duplicate()
	w.sort()
	return "%.1f (worst %.1f)" % [float(w[w.size() / 2]) / 1000.0, float(w[-1]) / 1000.0]

func _load() -> Object:
	var s = Sim.new()
	var err := SaveSystem.from_json(text, s)
	if err != "":
		print("JH %s: load failed: %s" % [label, err])
	return s

## name -> [usec, ...]; print order = first use.
var t := {}
func _put(name: String, t0: int) -> int:
	if not t.has(name):
		t[name] = []
	t[name].append(Time.get_ticks_usec() - t0)
	return Time.get_ticks_usec()

func _flush(what: String) -> void:
	for k in t:
		print("JH %s %s | %s | %s" % [label, what, k, _ms(t[k])])
	t.clear()

func _bench() -> void:
	var s = _load()
	for i in 5:
		s.step()
	var reps := int(_arg("reps", "7"))
	print("JH %s world: tick=%d day=%d players=%d text=%dKB hash=%d" % [label, s.tick, s.day, s.players.size(),
		text.length() / 1024, Lockstep.state_hash(s)])
	for i in reps:
		var t0 := Time.get_ticks_usec()
		var d: Dictionary = s.to_dict()
		t0 = _put("host+all: to_dict", t0)
		var js := JSON.stringify(d)
		t0 = _put("host+all: stringify", t0)
		var raw := js.to_utf8_buffer()
		t0 = _put("server: utf8", t0)
		var z := raw.compress(FileAccess.COMPRESSION_ZSTD)
		t0 = _put("server: zstd", t0)
		var back := z.decompress(raw.size(), FileAccess.COMPRESSION_ZSTD).get_string_from_utf8()
		t0 = _put("joiner: unzstd+utf8", t0)
		var p: Dictionary = JSON.parse_string(back)
		t0 = _put("host+all: parse", t0)
		var s2 = Sim.new()
		t0 = _put("host+all: Sim.new", t0)
		s2.from_dict(p)
		t0 = _put("host+all: from_dict", t0)
		var h := Lockstep.state_hash(s2)
		_put("state_hash", t0)
		if i == 0:
			print("JH %s zstd=%dKB reload %s" % [label, z.size() / 1024, "same_hash" if h == Lockstep.state_hash(s) else "HASH_DIFFERS"])
		# parts of from_dict that can be timed from outside
		t0 = Time.get_ticks_usec()
		Colony._ints(p["colony"])
		for e in p.get("players", []):
			if typeof(e) == TYPE_DICTIONARY and typeof(e.get("colony")) == TYPE_DICTIONARY:
				Colony._ints(e["colony"])
		t0 = _put("  of from_dict: Colony._ints, all colonies", t0)
		var bset := String(p.get("biomes", "")).hex_decode()
		var wd = World.new(s.seed, int(p.get("gen", 1)), bset, World.WorldGen.params_from_save(bset, p.get("params", {})))
		t0 = _put("  of from_dict: World.new", t0)
		wd.diffs_from_array(p.get("diffs", []))
		_put("  of from_dict: diffs", t0)
	_flush("round trip")
	# the first steps after, on the fresh world and on the one that was already running
	var b = _load()
	for i in 5:
		b.step()
	var js2 := SaveSystem.to_json(b, 0)
	var c = Sim.new()
	SaveSystem.from_json(js2, c)
	for w in [["running world", b], ["re-loaded world", c]]:
		var x = w[1]
		var g0: int = x.world.gen_count
		var sum := 0
		var top := 0
		var first := 0
		for i in AFTER:
			var t1 := Time.get_ticks_usec()
			x.step()
			var dt := Time.get_ticks_usec() - t1
			sum += dt
			top = maxi(top, dt)
			if i == 0:
				first = dt
		print("JH %s next %d steps, %s | first %.1f | worst %.1f | sum %.1f | chunks made %d | hash %d" % [label, AFTER, w[0],
			first / 1000.0, top / 1000.0, sum / 1000.0, x.world.gen_count - g0, Lockstep.state_hash(x)])
	_store(s, reps)

func _store(s, reps: int) -> void:
	var store = WorldStore.new("user://jh_worlds/")
	var m: Dictionary = store.create_world("jh", 1, 1, "jh")
	if m.is_empty():
		print("JH %s store: no world made" % label)
		return
	for i in reps:
		s.step()
		var t0 := Time.get_ticks_usec()
		var err: String = store.save_sim(m.id, s, 0)
		_put("store.save_sim, all in the frame", t0)
		if err != "":
			print("JH %s store error: %s" % [label, err])
	for i in reps:   # the running server's save: only the start and the collecting are in a frame
		s.step()
		var t0 := Time.get_ticks_usec()
		var err: String = store.save_sim_start(m.id, s, 0)
		t0 = _put("store.save_sim_start, in the frame", t0)
		while store._thread != null and store._thread.is_alive():
			OS.delay_usec(200)
		t0 = _put("  on its thread", t0)
		err += String(store.save_poll().get("error", "nothing landed"))
		_put("store.save_poll, in the frame", t0)
		if err != "":
			print("JH %s store error: %s" % [label, err])
	for i in reps:
		var t0 := Time.get_ticks_usec()
		var d := SaveSystem.to_save(s, 0)
		t0 = _put("  to_save", t0)
		var bytes := var_to_bytes(d)
		t0 = _put("  the copy as bytes: var_to_bytes", t0)
		var back = bytes_to_var(bytes)
		t0 = _put("  the copy as bytes: bytes_to_var", t0)
		if i == 0:
			print("JH %s copy as bytes: %d KB, text %s" % [label, bytes.size() / 1024,
				"same" if SaveSystem.to_text(back) == SaveSystem.to_text(d) else "DIFFERS"])
		t0 = Time.get_ticks_usec()
		d = d.duplicate(true)
		_put("  before: to_save, then duplicate", t0)
		t0 = Time.get_ticks_usec()
		var cp := SaveSystem.to_save_copy(s, 0)
		t0 = _put("  of save_sim_start: to_save_copy", t0)
		cp = {}
		t0 = _put("  freeing that copy", t0)
		bytes = var_to_bytes(SaveSystem.to_save(s, 0, true))
		_put("  the copy as bytes, all of it", t0)
	var p := "user://jh_part.json"
	for i in reps:
		var js := SaveSystem.to_json(s, 0)
		var t0 := Time.get_ticks_usec()
		var f := FileAccess.open(p, FileAccess.WRITE)
		f.store_string(js)
		f.close()
		t0 = _put("  write", t0)
		var rb := FileAccess.get_file_as_string(p)
		t0 = _put("  read back", t0)
		JSON.new().parse(rb)
		t0 = _put("  parse check", t0)
		DirAccess.copy_absolute(p, p + ".b")
		_put("  copy (day backup)", t0)
	_flush("save")
	store.delete_world(m.id)

## What Session does with the host's world, without a network: a joiner (no world yet) and a machine out of step (it has
## one), in one frame as before and over frames of 16.6 ms. The time from the last chunk to the world being in.
func _receive() -> void:
	var raw := text.to_utf8_buffer()
	var z := raw.compress(FileAccess.COMPRESSION_ZSTD)
	var want := 0
	for who in ["joiner", "out of step"]:
		for spread in [false, true]:
			var all: Array = []
			var show := ""
			for i in int(_arg("reps", "5")):
				var c = Session.new()
				c.log_lines = false
				c.role = "client"
				c.ls.spread = spread
				if who != "joiner":
					c.ls.start_client(_load(), 0, 7, {0: {"name": "P", "from": 0, "pid": 0}})
				c._snap = {"t": "snap", "z": z.size(), "raw": raw.size(), "u": 7, "me": 0, "roster": {"0": {"name": "P", "from": 0, "pid": 0}}}
				var got = null
				var f: Array = []
				var t0 := Time.get_ticks_usec()
				var from := t0
				c._snap_chunk(z)
				f.append(Time.get_ticks_usec() - t0)
				while c._coming != null:
					OS.delay_usec(maxi(16600 - int(f[-1]), 0))
					t0 = Time.get_ticks_usec()
					c._coming_run()
					f.append(Time.get_ticks_usec() - t0)
				_put("%s, %s: the worst frame" % [who, "spread" if spread else "one frame"], Time.get_ticks_usec() - int(f.max()))
				_put("%s, %s: until it is in" % [who, "spread" if spread else "one frame"], from)
				got = c.ls.sim if who == "joiner" else c.ls._snap_ready[0]
				var h := Lockstep.state_hash(got)
				if want == 0:
					want = h
				all.append(h == want)
				show = " ".join(PackedStringArray(f.map(func(us): return "%.0f" % (us / 1000.0))))
				c.close()
				c.free()
			print("JH %s receive | %s, %s | same world %d of %d | frames ms %s" % [label, who, "spread" if spread else "one frame",
				all.count(true), all.size(), show])
	_flush("receive")

## The world id is always the first one made in dir.
func _killee() -> void:
	var store = WorldStore.new(_arg("dir", "user://jk/"))
	var s = _load()
	var ids: Array = store.list_worlds()
	var id := ""
	if ids.is_empty():
		id = String(store.create_world("jk", 1, 1, "jk").id)
	else:
		id = String(ids[0].id)
		var err0: String = store.load_sim(id, s)
		if err0 != "":
			print("JK load error: %s" % err0)
			return
	while true:
		var tick := int(s.tick)
		var err: String = store.save_sim_start(id, s, 0)
		while err == "" and store.save_busy():
			s.step()
			var r: Dictionary = store.save_poll()
			err = String(r.get("error", ""))
			if not r.is_empty() and err == "":
				print("JK landed %d" % tick)
		if err != "":
			print("JK save error: %s" % err)
			return

func _killcheck() -> int:
	var store = WorldStore.new(_arg("dir", "user://jk/"))
	var ids: Array = store.list_worlds()
	var s = Sim.new()
	var err: String = store.load_sim(String(ids[0].id), s) if not ids.is_empty() else "no world"
	var ok := err == "" and int(s.tick) >= int(_arg("min", "0"))
	print("JK check %s tick=%d min=%s note='%s' err='%s'" % ["ok" if ok else "FAILED", int(s.tick), _arg("min", "0"), store.load_note, err])
	return 0 if ok else 1

func _probe() -> void:
	var names: Array = JSON.parse_string(FileAccess.get_file_as_string("res://tools/qa/late_prof_names.json"))
	var cal := Acc.calibrate()
	var s = _load()
	var d: Dictionary = {}
	for part in ["to_dict", "from_dict", "first_step"]:
		var js := JSON.stringify(s.to_dict())
		var p: Dictionary = JSON.parse_string(js)
		var s2 = Sim.new()
		if part == "first_step":
			s2.from_dict(p)
		Acc.reset()
		Acc.on = true
		var t0 := Time.get_ticks_usec()
		match part:
			"to_dict": d = s.to_dict()
			"from_dict": s2.from_dict(p)
			_: s2.step()
		var us := Time.get_ticks_usec() - t0
		Acc.on = false
		var rows: Array = []
		for i in names.size():
			if int(Acc.calls[i]) > 0:
				rows.append([float(Acc.self_us[i]) - float(Acc.calls[i]) * cal[0] - float(Acc.kids[i]) * cal[1], i])
		rows.sort_custom(func(x, y): return x[0] > y[0])
		print("JH %s probe %s: %.1f ms with probes" % [label, part, us / 1000.0])
		for r in rows.slice(0, 28):
			print("JH %s probe %s self %.2f incl %.2f calls %d %s" % [label, part, r[0] / 1000.0,
				float(Acc.incl_us[r[1]]) / 1000.0, int(Acc.calls[r[1]]), names[r[1]]])

func _covered() -> bool:
	for n in main.get_children():
		if n is CanvasLayer or n is Node:
			var sc = n.get_script()
			if sc != null and String(sc.resource_path).ends_with("prewarm.gd"):
				return true
	return false

func _frames(n: int) -> Array:
	var out: Array = []
	var last := Time.get_ticks_usec()
	for i in n:
		await process_frame
		var now := Time.get_ticks_usec()
		out.append(now - last)
		last = now
	return out

func _view() -> void:
	await create_timer(3.0).timeout
	if main.title != null:
		main.title.visible = false
	var s = _load()
	var ta := Time.get_ticks_usec()
	main._attach(s, true, false)
	print("JH %s view first attach (a joiner's) | %.1f ms (%s)" % [label, (Time.get_ticks_usec() - ta) / 1000.0, ", ".join(PackedStringArray(main._att_steps))])
	for i in 480:
		await create_timer(0.25).timeout
		if i > 40 and not _covered():
			break
	await create_timer(5.0).timeout
	print("JH %s view: covered=%s chunks=%d fps_max=%d me=%d" % [label, _covered(), main.chunks.loaded_count(), Engine.max_fps, main.me])
	print("JH %s view frame before | %s" % [label, _ms(await _frames(120))])
	for i in int(_arg("reps", "5")):
		await create_timer(2.0).timeout
		var js := SaveSystem.to_json(main.sim, 0)
		var s2 = Sim.new()
		SaveSystem.from_json(js, s2)
		await process_frame
		var t0 := Time.get_ticks_usec()
		main._attach(s2, true, true)
		var us := Time.get_ticks_usec() - t0
		var f: Array = await _frames(90)
		var show: Array = []
		for k in 12:
			show.append("%.0f" % (int(f[k]) / 1000.0))
		var over := 0
		var sum := 0
		for v in f:
			over += int(int(v) > 50000)
			sum += int(v)
		print("JH %s view re-attach %d | attach %.1f ms (%s) | first frames ms %s | worst %.1f | over 50 ms %d of 90 | sum %.0f" % [
			label, i, us / 1000.0, ", ".join(PackedStringArray(main._att_steps)), " ".join(PackedStringArray(show)),
			int(f.max()) / 1000.0, over, sum / 1000.0])
	quit(0)

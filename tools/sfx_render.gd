extends SceneTree
## Renders every synthesized sound effect (game/audio/sfx_synth.gd) to WAV files for the picks page.
## Usage: godot --headless --path . -s tools/sfx_render.gd -- --out=<dir>
## Writes <dir>/<id>--s<n>.wav (n = 1..VARIANTS) and <dir>/index.json (id, variant, file, title, dur_s, peak_dbfs),
## prints one line per file (length ms, peak dBFS), then "SFX RENDER ok N files"; quits 1 on any failure.
## A relative <dir> is relative to the project folder.

const SfxSynth = preload("res://game/audio/sfx_synth.gd")

func _init() -> void:
	var out := "sfx_out"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	if not out.is_absolute_path():
		out = ProjectSettings.globalize_path("res://").path_join(out)
	if DirAccess.make_dir_recursive_absolute(out) != OK:
		printerr("SFX RENDER FAILED: cannot create %s" % out)
		quit(1)
		return
	var fails := 0
	var count := 0
	var index: Array = []
	var t0 := Time.get_ticks_usec()
	for id: String in SfxSynth.IDS:
		for v in SfxSynth.VARIANTS:
			var name := "%s--s%d.wav" % [id, v + 1]
			var w: AudioStreamWAV = SfxSynth.build(id, v)
			if w == null or w.data.size() < 4:
				printerr("FAIL %s: empty build" % name)
				fails += 1
				continue
			var n := w.data.size() / 2
			var peak := 0
			for i in n:
				peak = maxi(peak, absi(w.data.decode_s16(i * 2)))
			var db := 20.0 * log(maxf(float(peak), 1.0) / 32767.0) / log(10.0)
			var ms := 1000.0 * n / SfxSynth.RATE
			var err := w.save_to_wav(out.path_join(name))
			if err != OK:
				printerr("FAIL %s: save_to_wav error %d" % [name, err])
				fails += 1
				continue
			count += 1
			print("%-28s %4d ms  peak %6.1f dBFS  %s" % [name, int(round(ms)), db, SfxSynth.title(id, v)])
			index.append({"id": id, "variant": v, "file": name, "title": SfxSynth.title(id, v),
					"dur_s": snappedf(ms / 1000.0, 0.001), "peak_dbfs": snappedf(db, 0.1)})
	print("built and saved in %d ms" % ((Time.get_ticks_usec() - t0) / 1000))
	var f := FileAccess.open(out.path_join("index.json"), FileAccess.WRITE)
	if f == null:
		printerr("FAIL index.json: cannot write")
		fails += 1
	else:
		f.store_string(JSON.stringify(index, "  "))
		f.close()
	var want: int = SfxSynth.IDS.size() * SfxSynth.VARIANTS
	if fails > 0 or count != want:
		print("SFX RENDER FAILED %d of %d files (%d failures)" % [count, want, fails])
		quit(1)
	else:
		print("SFX RENDER ok %d files" % count)
		quit(0)

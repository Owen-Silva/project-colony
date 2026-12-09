extends RefCounted
## Lane sfx-synth: the synthesized sound effects (game/audio/sfx_synth.gd). Every id x variant builds, is audible,
## soft, short, click-free and cached; unknown ids give null; building never touches the game's global RNG.

const SfxSynth = preload("res://game/audio/sfx_synth.gd")

## longest allowed length per id, ms (UI 150; open/close 250; deny 300; pickup/deposit 250; hero 900)
const MAX_MS := {"ui_open": 250, "ui_close": 250, "ui_deny": 300, "pickup": 250, "deposit": 250,
		"hero_knockout": 900, "hero_respawn": 900}

func _max_ms(id: String) -> int:
	return MAX_MS.get(id, 150)

func test_every_variant_builds_soft_short_clean(t) -> void:
	t.check(SfxSynth.IDS.size() == 16 and SfxSynth.VARIANTS == 3, "16 ids x 3 variants")
	var t0 := Time.get_ticks_usec()
	for id: String in SfxSynth.IDS:
		t.check(SfxSynth.has(id), "%s: has() false" % id)
		var datas: Array = []
		for v in SfxSynth.VARIANTS:
			var tag := "%s s%d" % [id, v + 1]
			var w: AudioStreamWAV = SfxSynth.build(id, v)
			if w == null:
				t.check(false, "%s: build returned null" % tag)
				continue
			t.check(w.format == AudioStreamWAV.FORMAT_16_BITS and w.mix_rate == 22050 and not w.stereo
					and w.loop_mode == AudioStreamWAV.LOOP_DISABLED, "%s: format" % tag)
			var n := w.data.size() / 2
			var ms := 1000.0 * n / 22050.0
			t.check(ms >= 30.0 and ms <= _max_ms(id), "%s: %.0f ms (30..%d)" % [tag, ms, _max_ms(id)])
			var peak := 0
			for i in n:
				peak = maxi(peak, absi(w.data.decode_s16(i * 2)))
			var db := 20.0 * log(maxf(float(peak), 1.0) / 32767.0) / log(10.0)
			t.check(peak > 0, "%s: silent" % tag)
			t.check(db >= -20.0 and db <= -6.0, "%s: peak %.1f dBFS (-20..-6)" % [tag, db])
			t.check(absi(w.data.decode_s16(0)) < 200 and absi(w.data.decode_s16(w.data.size() - 2)) < 200,
					"%s: first/last sample not ~0 (click)" % tag)
			t.check(not datas.has(w.data), "%s: same samples as another variant" % tag)
			datas.append(w.data)
	var ms_all := (Time.get_ticks_usec() - t0) / 1000
	print("  sfx_synth: built %d sounds in %d ms" % [SfxSynth.IDS.size() * SfxSynth.VARIANTS, ms_all])
	t.check(ms_all < 5000, "building all took %d ms" % ms_all)

func test_builds_are_deterministic(t) -> void:
	for id: String in ["ui_road", "pickup", "hero_respawn"]:
		for v in SfxSynth.VARIANTS:
			t.check(SfxSynth.build(id, v).data == SfxSynth.build(id, v).data, "%s s%d differs between builds" % [id, v + 1])

func test_stream_caches_and_unknown_is_null(t) -> void:
	var a: AudioStreamWAV = SfxSynth.stream("ui_click", 1)
	t.check(a != null and SfxSynth.stream("ui_click", 1) == a, "stream() not cached")
	t.check(SfxSynth.is_cached("ui_click", 1), "is_cached false after stream()")
	t.check(SfxSynth.stream("ui_click", 0) != a, "variants share one stream")
	t.check(SfxSynth.stream("ui_click") == SfxSynth.stream("ui_click", 0), "default variant is not 0")
	t.check(SfxSynth.stream("no_such_sound") == null, "unknown id stream() not null")
	t.check(SfxSynth.build("no_such_sound", 0) == null, "unknown id build() not null")
	t.check(not SfxSynth.has("no_such_sound"), "unknown id has() true")
	SfxSynth.warm(["ui_deny"])
	for v in SfxSynth.VARIANTS:
		t.check(SfxSynth.is_cached("ui_deny", v), "warm() did not cache ui_deny s%d" % (v + 1))

## Building every sound works and is timed. That synthesis never touches the global RNG is proven by a source
## scan in test_sfx.gd (test_audio_scripts_never_touch_global_rng); this test must not seed() the global RNG either.
func test_building_all_sounds(t) -> void:
	var t0 := Time.get_ticks_usec()
	var built := 0
	for id: String in SfxSynth.IDS:
		for v in SfxSynth.VARIANTS:
			if SfxSynth.build(id, v) != null:
				built += 1
	print("  sfx_synth: build() of all %d alone: %d ms" % [built, (Time.get_ticks_usec() - t0) / 1000])
	t.check(built == SfxSynth.IDS.size() * SfxSynth.VARIANTS.size(), "some sounds did not build: %d" % built)

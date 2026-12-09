extends RefCounted
## Lane sfx: sound buses (Master > Music, UI, Actions, Ambience, Creatures, Citizens), the master + per-group
## volume/mute settings (save, load, v1 sfx_volume migration), the bus math, the Sfx manager's voice caps, and
## proof that sounds never touch the sim (state hash) or the global RNG.

const Settings = preload("res://ui/settings.gd")
const SfxScript = preload("res://game/audio/sfx.gd")

const BUSES := ["Music", "UI", "Actions", "Ambience", "Creatures", "Citizens"]

func test_bus_layout(t) -> void:
	for b: String in BUSES:
		var bi := AudioServer.get_bus_index(b)
		t.check(bi > 0 and AudioServer.get_bus_send(bi) == &"Master", "bus %s missing or not sending to Master (%d)" % [b, bi])
	for g: String in Settings.GROUPS:
		t.check(AudioServer.get_bus_name(Settings.group_bus_index(g)) == Settings.GROUP_BUS[g], "group %s bus" % g)
	t.check(Settings.sfx_bus_index() == AudioServer.get_bus_index("UI"), "alert chimes not on the UI bus")
	t.check(AudioServer.bus_count == 7, "extra buses: %d" % AudioServer.bus_count)

func test_settings_defaults_save_load(t) -> void:
	var st = Settings.new()
	st.path = t.tmp_dir + "sfx_settings.cfg"
	t.check(st.master_volume == 100 and not st.master_mute and not st.music_mute, "master/music defaults")
	for g: String in Settings.GROUPS:
		t.check(st.level(g) == Settings.GROUP_DEFAULT[g] and not st.muted(g), "group %s default" % g)
	st.set_level("master", 80)
	st.set_muted("music", true)
	st.set_level("ambience", 25)
	st.set_muted("creatures", true)
	st.set_level("citizens", 0)
	st.set_level("actions", 140)            # clamped
	st.save_cfg()
	var re = Settings.new()
	re.path = st.path
	re.load_cfg()
	t.check(re.master_volume == 80 and re.music_mute and not re.master_mute, "master/music not saved")
	t.check(re.level("ambience") == 25 and re.muted("creatures") and re.level("citizens") == 0 and re.level("actions") == 100,
			"groups not saved: %s %s" % [str(re.volumes), str(re.mutes)])
	var cf := ConfigFile.new()
	cf.load(st.path)
	t.check(int(cf.get_value("meta", "version", 0)) == Settings.VERSION and Settings.VERSION == 2, "version")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(st.path))

func test_settings_migrate_v1(t) -> void:
	var p: String = t.tmp_dir + "sfx_v1.cfg"
	for v in [35, 0]:
		var old := ConfigFile.new()
		old.set_value("meta", "version", 1)
		old.set_value("audio", "music_volume", 50)
		old.set_value("audio", "sfx_volume", v)
		old.save(p)
		var st = Settings.new()
		st.path = p
		st.load_cfg()
		t.check(st.music_volume == 50 and st.level("ui") == v and st.sfx_volume == v, "v1 sfx_volume %d -> ui %d" % [v, st.level("ui")])
		t.check(st.group_on("ui") == (v > 0), "v1 sfx 0 must stay silent")
		for g: String in ["actions", "ambience", "creatures", "citizens"]:
			t.check(st.level(g) == Settings.GROUP_DEFAULT[g] and not st.muted(g), "v1 file: %s default" % g)
		t.check(st.master_volume == 100 and not st.master_mute, "v1 file: master default")
	# a very old file (no audio section at all) loads defaults
	var bare := ConfigFile.new()
	bare.set_value("display", "fps_cap", 60)
	bare.save(p)
	var b = Settings.new()
	b.path = p
	b.load_cfg()
	t.check(b.level("ui") == Settings.GROUP_DEFAULT["ui"] and b.fps_cap == 60, "bare file defaults")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(p))

func test_mute_volume_math(t) -> void:
	var st = Settings.new()
	st.apply_audio()
	for g: String in Settings.GROUPS:
		var gi := Settings.group_bus_index(g)
		t.check(not AudioServer.is_bus_mute(gi) and is_equal_approx(AudioServer.get_bus_volume_db(gi), Settings.music_db(Settings.GROUP_DEFAULT[g])),
				"%s default dB" % g)
	t.check(is_equal_approx(AudioServer.get_bus_volume_db(0), 0.0) and not AudioServer.is_bus_mute(0), "master 100 = 0 dB")
	# one group muted: only its bus
	st.set_muted("actions", true)
	st.apply_audio()
	t.check(AudioServer.is_bus_mute(Settings.group_bus_index("actions")) and not AudioServer.is_bus_mute(Settings.group_bus_index("ui")), "group mute")
	t.check(st.group_gain("actions") == 0.0 and not st.group_audible("actions") and st.group_audible("ui"), "group gain muted")
	st.set_muted("actions", false)
	# volume 0 = muted
	st.set_level("citizens", 0)
	st.apply_audio()
	t.check(AudioServer.is_bus_mute(Settings.group_bus_index("citizens")) and not st.group_audible("citizens"), "volume 0 mutes")
	st.set_level("citizens", 50)
	# master mute silences everything (music too, so no song decodes)
	st.master_mute = true
	st.apply_audio()
	var all_muted := AudioServer.is_bus_mute(0) and AudioServer.is_bus_mute(Settings.music_bus_index())
	for g: String in Settings.GROUPS:
		all_muted = all_muted and AudioServer.is_bus_mute(Settings.group_bus_index(g)) and not st.group_audible(g)
	t.check(all_muted, "master mute did not silence every bus")
	st.master_mute = false
	# master x group gain on the squared curve: 50 x 50 = 0.25 x 0.25
	st.master_volume = 50
	st.set_level("ui", 50)
	st.apply_audio()
	t.check(absf(st.group_gain("ui") - 0.0625) < 0.001, "gain 50x50 = %.4f" % st.group_gain("ui"))
	t.check(is_equal_approx(AudioServer.get_bus_volume_db(0), Settings.music_db(50)), "master dB")
	t.check(not AudioServer.is_bus_mute(Settings.music_bus_index()), "music unmuted after master back on")
	Settings.new().apply_audio()            # restore defaults for later tests

func _tone() -> AudioStreamWAV:
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = 22050
	var d := PackedByteArray()
	d.resize(22050 * 2)                     # 1 s of silence: long enough to still be playing
	w.data = d
	return w

func _sfx(t) -> Node:
	var s: Node = SfxScript.new()
	t.root.add_child(s)
	var w := _tone()
	for id: String in SfxScript.SOUNDS:
		s._streams[id] = w
	return s

func scene_test_voice_caps(t) -> void:
	Settings.new().apply_audio()
	var s := _sfx(t)
	t.check(SfxScript.current == s, "Sfx.current not set")
	# world group: at most CAPS voices; extra sounds are dropped, never steal
	var acts: Array = []
	for id: String in SfxScript.SOUNDS:
		if SfxScript.SOUNDS[id].g == "actions":
			acts.append(id)
	var started := 0
	for id: String in acts:
		if s.play(id):
			started += 1
	var cap: int = SfxScript.CAPS["actions"]
	t.check(started == cap and s.pool_size("actions") == cap and s.voices("actions") <= cap,
			"actions: started %d pool %d voices %d (cap %d)" % [started, s.pool_size("actions"), s.voices("actions"), cap])
	t.check(s.dropped >= acts.size() - cap, "drops not counted (%d)" % s.dropped)
	# ui steals: every click starts, the pool never grows past its cap
	var ui_ok := 0
	for id: String in ["ui_click", "ui_open", "ui_close", "ui_toggle", "ui_tab", "ui_deny", "ui_place"]:
		if s.play(id):
			ui_ok += 1
	t.check(ui_ok == 7 and s.pool_size("ui") == SfxScript.CAPS["ui"], "ui steal: %d started, pool %d" % [ui_ok, s.pool_size("ui")])
	# the same id: refused inside MIN_GAP_MS, and at most PER_ID_MAX at once
	t.check(not s.play("ui_click"), "same id within the gap played twice")
	var n := 0
	for i in 6:
		s._last_ms.erase("hit_flesh")
		if s.play("hit_flesh"):
			n += 1
	t.check(n == SfxScript.PER_ID_MAX, "per-id limit: %d" % n)
	# a muted group plays nothing; a silent id (no pick, no synth) plays nothing
	var st = Settings.new()
	st.set_muted("creatures", true)
	st.apply_audio()
	s._last_ms.clear()
	t.check(not s.play("stalker_growl") and s.group_silent("creatures"), "muted group still played")
	Settings.new().apply_audio()
	s._streams["grazer_call"] = false
	t.check(not s.play("grazer_call"), "a silent id played")
	t.check(not s.play("no_such_id"), "unknown id played")
	# group override: a colonist's chop goes to the Citizens bus
	s._last_ms.clear()
	t.check(s.play("chop", "citizens") and s.last_group == "citizens", "group override")
	s.free()
	t.check(SfxScript.current == null, "Sfx.current kept after free")

func scene_test_positional_culling(t) -> void:
	Settings.new().apply_audio()
	var world := Node2D.new()
	t.root.add_child(world)
	var cam := Camera2D.new()
	world.add_child(cam)
	cam.make_current()
	var s := _sfx(t)
	s.attach_world(world)
	t.check(s.play_at("chop", cam.position + Vector2(40, 10)), "on-screen sound not played")
	t.check(s.last_group == "actions" and s.pool_size("actions") == 1, "positional pool")
	var far := cam.position + Vector2(100000, 0)
	var c0: int = s.culled
	t.check(not s.play_at("mine_rock", far) and s.culled == c0 + 1, "off-screen sound not culled")
	s.free()
	world.free()

## Sounds are view-only: playing every id (flat, positional, break_fx's signal) leaves the sim hash exactly as
## it was. (The global RNG is covered by the source scan below, so no test here seeds or reads it.)
func scene_test_no_hash_change(t) -> void:
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "sfx_saves/"
	m.worlds_dir = t.tmp_dir + "sfx_worlds/"
	t.root.add_child(m)
	m.settings.path = t.tmp_dir + "sfx_main.cfg"
	t.check(m.sfx != null and SfxScript.current == m.sfx, "main has no Sfx node")
	var w := _tone()
	for id: String in SfxScript.SOUNDS:
		m.sfx._streams[id] = w
	var h0: int = m.sim.state_hash()
	for id: String in SfxScript.SOUNDS:
		m.sfx._last_ms.clear()
		m.sfx.play(id)
		m.sfx.play_at(id, Vector2(10, 10))
	if m.break_fx != null:
		m.break_fx.sound.emit("chop", 0.0, 0.0, true)
	t.check(m.sim.state_hash() == h0, "sounds changed the sim hash")
	t.check(m.sfx.played > 0, "no sound played in main")
	m.queue_free()

## No audio script calls the global random functions (randi, randf, seed, randomize...): every random pick goes
## through the script's own RandomNumberGenerator, so sound can never shift the global RNG. A source scan, so
## the test itself never touches the global RNG.
const AUDIO_SCRIPTS := ["res://game/audio/sfx.gd", "res://game/audio/sfx_synth.gd",
	"res://game/audio/sfx_events.gd", "res://game/audio/ambience.gd"]

func test_audio_scripts_never_touch_global_rng(t) -> void:
	var re := RegEx.new()
	re.compile("(?<![\\w.])(randi|randf|randf_range|randi_range|randfn|seed|randomize|rand_from_seed)\\s*\\(")
	for path: String in AUDIO_SCRIPTS:
		var f := FileAccess.open(path, FileAccess.READ)
		t.check(f != null, "can't read " + path)
		if f == null:
			continue
		var n := 0
		for line: String in f.get_as_text().split("\n"):
			n += 1
			var code := line
			var hash_at := code.find("#")
			if hash_at >= 0:
				code = code.substr(0, hash_at)
			var hit := re.search(code)
			t.check(hit == null, "%s:%d calls the global RNG: %s" % [path, n, line.strip_edges()])

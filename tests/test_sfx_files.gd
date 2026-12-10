extends RefCounted
## Lane sfx-final: every sound is a recorded file (Owen 12-09: no code-made sound anywhere; one style for all).
## The generated game/audio/sfx_index.gd (tools/sfx_import.js) against game/audio/sfx/SOUNDS.md, the game's ids
## (Sfx.SOUNDS + one alert_<kind> per Chimes.KINDS), the files themselves (OGG Vorbis; the 8 ambience loops loop,
## nothing else does), the credits line, random takes on the Sfx node's own RNG, and no code-made audio left.

const SfxScript = preload("res://game/audio/sfx.gd")
const SfxIndex = preload("res://game/audio/sfx_index.gd")
const Chimes = preload("res://game/audio/chimes.gd")
const Ambience = preload("res://game/audio/ambience.gd")
const OptionsPanel = preload("res://ui/options_panel.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const Settings = preload("res://ui/settings.gd")
const SOUNDS_MD := "res://game/audio/sfx/SOUNDS.md"
const SFX_DIR := "res://game/audio/sfx/"

## The ids SOUNDS.md lists: every table row whose first cell is a bare id (not a header row: the line after a
## header is the |---| separator).
static func _md_ids() -> Array:
	var ids: Array = []
	var f := FileAccess.open(SOUNDS_MD, FileAccess.READ)
	if f == null:
		return ids
	var re := RegEx.new()
	re.compile("^[a-z_]+$")
	var lines := f.get_as_text().split("\n")
	for i in lines.size():
		var l := lines[i].strip_edges()
		if not l.begins_with("|"):
			continue
		if i + 1 < lines.size() and lines[i + 1].strip_edges().replace(" ", "").replace(":", "").begins_with("|---"):
			continue
		var first := l.substr(1).get_slice("|", 0).strip_edges()
		if re.search(first) != null:
			ids.append(first)
	return ids

## The ids the game plays: Sfx.SOUNDS (aliases too) and alert_<kind> for every Chimes.KINDS entry.
static func _game_ids() -> Array:
	var ids: Array = SfxScript.SOUNDS.keys()
	for k: String in Chimes.KINDS:
		ids.append("alert_" + k)
	return ids

static func _is_loop(id: String) -> bool:
	return bool(SfxScript.SOUNDS.get(id, {}).get("loop", false))

func test_sfx_ids_match_sounds_md(t) -> void:
	var md := _md_ids()
	t.check(not md.is_empty(), "no ids read from " + SOUNDS_MD)
	var game := _game_ids()
	for id: String in md:
		t.check(game.has(id), "SOUNDS.md lists %s, which the game never plays" % id)
		t.check(md.count(id) == 1, "SOUNDS.md lists %s twice" % id)
	for id: String in game:
		t.check(md.has(id), "%s has no row in SOUNDS.md" % id)
	# FILES names exactly the ids that need files: every non-alias SOUNDS id plus the alerts
	for id: String in SfxIndex.FILES:
		t.check(game.has(id) and not SfxScript.SOUNDS.get(id, {}).has("src"), "sfx_index FILES has a stray id " + id)

func test_sfx_every_id_has_files(t) -> void:
	for id: String in _game_ids():
		var src := String(SfxScript.SOUNDS.get(id, {}).get("src", ""))
		if src != "":
			t.check(SfxScript.SOUNDS.has(src) and not SfxScript.SOUNDS[src].has("src") and not (SfxIndex.FILES.get(src, []) as Array).is_empty(),
					"alias %s -> %s has no files" % [id, src])
			t.check(not SfxIndex.FILES.has(id), "alias %s has files of its own" % id)
			continue
		var files: Array = SfxIndex.FILES.get(id, [])
		t.check(not files.is_empty(), "%s has no sound file" % id)
		for i in files.size():
			var want := SFX_DIR + id + (".ogg" if files.size() == 1 else "_%d.ogg" % (i + 1))
			t.check(files[i] == want, "%s take %d is %s (expected %s)" % [id, i + 1, files[i], want])

func test_sfx_files_load_as_ogg(t) -> void:
	var t0 := Time.get_ticks_usec()
	var n := 0
	var loops := 0
	for id: String in SfxIndex.FILES:
		for path: String in SfxIndex.FILES[id]:
			t.check(ResourceLoader.exists(path), path + " missing")
			var s = load(path)
			t.check(s is AudioStreamOggVorbis, "%s did not load as OGG Vorbis (%s)" % [path, s])
			if not s is AudioStreamOggVorbis:
				continue
			n += 1
			t.check(s.loop == _is_loop(id), "%s loop=%s (only the 8 ambience loops loop)" % [path, s.loop])
			t.check(s.get_length() > 0.02, "%s is empty (%.3f s)" % [path, s.get_length()])
			if s.loop:
				loops += 1
	var loop_ids := 0
	for id: String in SfxScript.SOUNDS:
		if _is_loop(id):
			loop_ids += 1
			t.check(Ambience.LOOPS.has(id), "%s loops but ambience.gd does not play it as a bed" % id)
	t.check(loop_ids == 8 and Ambience.LOOPS.size() == 8, "loop ids: %d in SOUNDS, %d beds (expected 8)" % [loop_ids, Ambience.LOOPS.size()])
	print("  %d sound files loaded (%d looping) in %d ms" % [n, loops, (Time.get_ticks_usec() - t0) / 1000])

func test_sfx_credits(t) -> void:
	t.check(not SfxIndex.CREDITS.is_empty(), "sfx_index CREDITS is empty")
	for c: Dictionary in SfxIndex.CREDITS:
		var lic := String(c.get("license", ""))
		t.check(String(c.get("author", "")) != "", "a credit with no author: %s" % c)
		t.check(lic == "CC0" or lic.begins_with("CC BY"), "credit %s has licence %s (CC0 or CC BY only)" % [c, lic])
	var text := OptionsPanel.sound_credits_text()
	t.check(text.begins_with("Sound effects: ") and text.ends_with(". Full list: " + OptionsPanel.SOUND_CREDITS_URL)
			and text.length() <= OptionsPanel.SOUND_CREDITS_MAX, "credits line: %s" % text)
	var missing := ""
	for ch in text:
		if not PixelFont.GLYPHS.has(ch) and not PixelFont.EXTRA.has(ch) and not missing.contains(ch):
			missing += ch
	t.check(missing == "", "credit characters the pixel font cannot draw: '%s'" % missing)
	for c: Dictionary in SfxIndex.CREDITS:
		if String(c.get("license", "")) != "CC0":
			t.check(text.contains(String(c.get("author", ""))), "credits line drops CC BY author %s" % c)
	# all CC0: one-author sites by name, the rest counted per site
	var url := ". Full list: " + OptionsPanel.SOUND_CREDITS_URL
	var cc0: Array = [{"author": "Kenney (kenney.nl)", "license": "CC0", "site": "kenney.nl"}]
	for i in 32:
		cc0.append({"author": "Someone%02d" % i, "license": "CC0", "site": "freesound.org"})
	var line := OptionsPanel.sound_credits_text(cc0)
	t.check(line == "Sound effects: Kenney (kenney.nl) and 32 Freesound.org creators, all CC0" + url, "CC0 credits line: %s" % line)
	# CC BY authors by name, before the CC0 summary
	var mixed: Array = [{"author": "Ann", "license": "CC BY 4.0", "site": "freesound.org"},
			{"author": "Bo", "license": "CC BY 3.0", "site": "opengameart.org"}]
	line = OptionsPanel.sound_credits_text(mixed + cc0)
	t.check(line == "Sound effects: Ann (CC BY 4.0) and Bo (CC BY 3.0); CC0: Kenney (kenney.nl) and 32 Freesound.org creators" + url,
			"mixed credits line: %s" % line)
	# many CC BY names: past the limit the rest fold into "N more CC BY creators" (all in the linked list)
	var lots: Array = []
	for i in 40:
		lots.append({"author": "Author%02d" % i, "license": "CC BY 4.0", "site": "freesound.org"})
	line = OptionsPanel.sound_credits_text(lots)
	t.check(line.length() <= OptionsPanel.SOUND_CREDITS_MAX and line.contains("Author00 (CC BY 4.0)")
			and line.contains(" more CC BY creators") and line.ends_with(url), "long credits line: %s" % line)
	t.check(OptionsPanel.sound_credits_text([]) == "", "no credits should mean no line")

func scene_test_sfx_sound_page_credits(t) -> void:
	var st = Settings.new()
	st.path = t.tmp_dir + "test_sfx_files_opts.cfg"
	var p = OptionsPanel.new()
	p.settings = st
	t.root.add_child(p)
	p.show_sound_page(true)
	t.check(p.sound_credits != null and p.sound_credits.visible and p.sound_credits.text == OptionsPanel.sound_credits_text(),
			"Sound page credits line missing")
	var h: float = p.get_combined_minimum_size().y
	t.check(h < 600.0, "options panel on the Sound page is %d px tall (credits too long, or wrapped one word a line?)" % int(h))
	p.queue_free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(st.path))

func test_sfx_no_code_made_sound(t) -> void:
	t.check(not FileAccess.file_exists("res://game/audio/sfx_synth.gd") and not ResourceLoader.exists("res://game/audio/sfx_synth.gd"),
			"game/audio/sfx_synth.gd is back")
	for k: String in Chimes.KINDS:
		t.check(Chimes.stream(k) is AudioStreamOggVorbis, "%s alert is not a recorded OGG" % k)
	var bad := ["AudioStreamWAV" + ".new", "AudioStream" + "Generator"]    # split: this file never matches itself
	var files: Array = []
	_gd_files("res://game", files)
	_gd_files("res://ui", files)
	t.check(files.size() > 20, "source scan found only %d scripts" % files.size())
	for path: String in files:
		var text := FileAccess.get_file_as_string(path)
		for b: String in bad:
			t.check(not text.contains(b), "%s makes sound in code (%s)" % [path, b])

static func _gd_files(dir: String, out: Array) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	for sub: String in d.get_directories():
		if not sub.begins_with("."):
			_gd_files(dir.path_join(sub), out)
	for f: String in d.get_files():
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))

## An id with several takes: with a seeded RNG, repeated plays reach every take (not just the first).
func test_sfx_takes_all_reached(t) -> void:
	var multi := ""
	for id: String in SfxIndex.FILES:
		if (SfxIndex.FILES[id] as Array).size() > 1 and SfxScript.SOUNDS.has(id):
			multi = id
			break
	if multi == "":
		print("  note: no sound id has several takes; the random-take check had nothing to try")
		return
	var s: Node = SfxScript.new()                  # not in the tree: no _ready, so the seed below stays
	s._rng.seed = 20261209
	var seen := {}
	for i in 200:
		var st: AudioStream = s._pick(multi)
		if st != null:
			seen[st.resource_path] = true
	var files: Array = SfxIndex.FILES[multi]
	for path: String in files:
		t.check(seen.has(path), "%s: take %s never picked in 200 plays" % [multi, path])
	t.check(seen.size() == files.size(), "%s: picked %d distinct takes of %d" % [multi, seen.size(), files.size()])
	s.free()

## Playing sounds never moves the global RNG (takes, volume and pitch all draw from the node's own _rng).
func scene_test_sfx_play_keeps_global_rng(t) -> void:
	var s: Node = SfxScript.new()
	t.root.add_child(s)
	seed(77123)
	for id: String in ["ui_click", "hit_flesh", "cit_hoe", "amb_thunder", "colonist_down"]:
		if SfxScript.SOUNDS.has(id):
			s._last_ms.clear()
			s.play(id)
	var a := randi()
	seed(77123)
	var b := randi()
	randomize()                                    # leave the global RNG as random as the runner had it
	t.check(s.played > 0, "no sound played (no files?)")
	t.check(a == b, "Sfx.play moved the global RNG")
	s.queue_free()

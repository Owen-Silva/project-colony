extends RefCounted
## Lane music: the Minecraft-style schedule (game/audio/music_scheduler.gd), the player (game/audio/music.gd),
## the Music volume setting (ui/settings.gd) and the Options row + credits (ui/options_panel.gd).

const Scheduler = preload("res://game/audio/music_scheduler.gd")
const Settings = preload("res://ui/settings.gd")
const OptionsPanel = preload("res://ui/options_panel.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const MusicScript = preload("res://game/audio/music.gd")
const AudioExit = preload("res://game/audio/audio_exit.gd")

func test_music_first_song_delay_in_range(t) -> void:
	var bad := 0
	for seed_value in range(1, 301):
		var s = Scheduler.new(4, seed_value)
		s.enter_world()
		if s.state != Scheduler.State.WAITING or s.countdown < 20.0 or s.countdown > 60.0 or s.next < 0:
			bad += 1
	t.check(bad == 0, "first delay outside 20-60 s in %d of 300 worlds" % bad)
	var s2 = Scheduler.new(4, 7)
	s2.enter_world()
	var d: float = s2.countdown
	t.check(s2.tick(d - 0.5) == -1, "a song started before its delay")
	var i: int = s2.tick(1.0)
	t.check(i >= 0 and i < 4 and s2.state == Scheduler.State.PLAYING, "no song once the delay passed (got %d)" % i)

func test_music_gaps_in_range_and_no_repeat(t) -> void:
	var s = Scheduler.new(4, 99)
	s.enter_world()
	var prev := -1
	var repeats := 0
	var bad_gap := 0
	var seen := {}
	for n in 400:
		var i: int = s.tick(1000.0)
		if i < 0:
			bad_gap += 1
			continue
		seen[i] = true
		if i == prev:
			repeats += 1
		prev = i
		t.check(s.tick(1000.0) == -1, "a second song started while one is playing")
		s.song_finished()
		if s.countdown < 90.0 or s.countdown > 240.0 or s.next == i:
			bad_gap += 1
	t.check(repeats == 0, "same song twice in a row %d times" % repeats)
	t.check(bad_gap == 0, "gaps outside 90-240 s (or next == last) %d times" % bad_gap)
	t.check(seen.size() == 4, "only %d of 4 songs ever played" % seen.size())

func test_music_title_screen_plays_nothing(t) -> void:
	var s = Scheduler.new(4, 3)
	t.check(s.tick(10000.0) == -1, "a song started before any world")
	s.enter_world()
	s.leave_world()
	t.check(s.state == Scheduler.State.OFF and s.tick(10000.0) == -1, "a song started after leaving the world")

func test_music_volume_setting_persists(t) -> void:
	var path: String = t.tmp_dir + "test_music_settings.cfg"
	var a = Settings.new()
	a.path = path
	t.check(a.music_volume == 70, "default music volume %d" % a.music_volume)
	a.music_volume = 35
	a.save_cfg()
	var b = Settings.new()
	b.path = path
	b.load_cfg()
	t.check(b.music_volume == 35, "music volume after reload %d" % b.music_volume)
	b.music_volume = 0
	b.apply_audio()
	var bi := Settings.music_bus_index()
	t.check(bi > 0 and AudioServer.get_bus_name(bi) == "Music", "Music bus %d" % bi)
	t.check(AudioServer.is_bus_mute(bi), "volume 0 did not mute the Music bus")
	b.music_volume = 70
	b.apply_audio()
	t.check(not AudioServer.is_bus_mute(bi) and absf(AudioServer.get_bus_volume_db(bi) - Settings.music_db(70)) < 0.01,
			"volume 70 -> bus %.2f dB" % AudioServer.get_bus_volume_db(bi))
	t.check(Settings.music_db(100) > -0.01 and Settings.music_db(50) < Settings.music_db(70), "volume curve")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func test_music_credits_all_drawable(t) -> void:
	var missing := ""
	for ch in OptionsPanel.MUSIC_CREDITS:
		if not PixelFont.GLYPHS.has(ch) and not PixelFont.EXTRA.has(ch) and not missing.contains(ch):
			missing += ch
	t.check(missing == "", "credit characters the pixel font cannot draw: '%s'" % missing)
	for who in ["Scott Buckley", "CC BY 4.0", "écrivain", "The Cynic Project", "Cleyton RX", "CC0"]:
		t.check(OptionsPanel.MUSIC_CREDITS.contains(who), "credits line lacks " + who)

func test_music_songs_load(t) -> void:
	for p in MusicScript.SONGS:
		var s = load(p)
		t.check(s is AudioStreamOggVorbis, "%s did not load as OGG Vorbis" % p)
		if s is AudioStreamOggVorbis:
			t.check(not s.loop and s.get_length() > 60.0, "%s loop %s length %.1f" % [p, s.loop, s.get_length()])

func scene_test_music_player_world_and_title(t) -> void:
	var m = MusicScript.new()
	m.auto_poll = false
	t.root.add_child(m)
	var bi := Settings.music_bus_index()
	AudioServer.set_bus_mute(bi, false)
	m.poll(1000.0, false)
	t.check(not m.is_playing_song(), "music on the title screen")
	m.poll(0.5, true)
	t.check(m.scheduler.state == Scheduler.State.WAITING and m.scheduler.countdown >= 19.0, "world entry did not schedule")
	m.poll(61.0, true)
	t.check(m.is_playing_song(), "no song 61 s into a world")
	var first: int = m.current
	m.poll(0.5, false)
	t.check(m.scheduler.state == Scheduler.State.OFF, "leaving the world kept the schedule running")
	m.stop_now()
	t.check(not m.is_playing_song() and not m.player.playing and m.player.stream == null, "song still playing on the title")
	m.poll(1000.0, false)
	t.check(not m.is_playing_song(), "a song started on the title screen")
	# Back in a world: the next song is never the one that just played.
	m.poll(0.5, true)
	m.poll(61.0, true)
	t.check(m.current >= 0 and m.current != first, "repeat across worlds: %d then %d" % [first, m.current])
	m.stop_now()
	# Volume 0: songs are skipped (nothing decoded) and the gap follows.
	AudioServer.set_bus_mute(bi, true)
	m.poll(0.5, false)
	m.poll(0.5, true)
	m.poll(61.0, true)
	t.check(not m.is_playing_song() and m.scheduler.state == Scheduler.State.WAITING and m.scheduler.countdown >= 89.0,
			"muted music still started a song")
	AudioServer.set_bus_mute(bi, false)
	m.stop_now()
	m.queue_free()

## v0.1.5 Mac smoke: a song still playing at quit was "2 resources still in use at exit" (solace.ogg and its packet
## sequence, held by the AudioServer's playback list). Leaving the tree must stop the song and let the audio thread
## drop it before returning (game/audio/audio_exit.gd), and must not wait when nothing plays.
func scene_test_music_exit_releases_song(t) -> void:
	var m = MusicScript.new()
	m.auto_poll = false
	t.root.add_child(m)
	var bi := Settings.music_bus_index()
	AudioServer.set_bus_mute(bi, false)
	m.poll(0.5, true)
	m.poll(61.0, true)
	t.check(m.player.has_stream_playback(), "no song playing before exit")
	var t0 := Time.get_ticks_msec()
	t.root.remove_child(m)
	var ms := Time.get_ticks_msec() - t0
	t.check(not m.player.has_stream_playback(), "song still has a playback after the Music node left the tree")
	t.check(ms < AudioExit.MAX_WAIT_MS, "exit waited %d ms: no audio mix seen (cap %d ms)" % [ms, AudioExit.MAX_WAIT_MS])
	t.check(AudioExit.stop_and_flush([m.player]) == -1, "flush waited with nothing playing")
	t.check(AudioExit.wait_mixes(2, AudioExit.MAX_WAIT_MS) < AudioExit.MAX_WAIT_MS, "headless audio never mixed")
	m.free()

func scene_test_music_options_slider(t) -> void:
	var st = Settings.new()
	st.path = t.tmp_dir + "test_music_opts.cfg"
	st.music_volume = 70
	var p = OptionsPanel.new()
	p.settings = st
	t.root.add_child(p)
	t.check(p.music_slider != null and int(p.music_slider.value) == 70, "slider shows the saved volume")
	t.check(p.music_credits != null and p.music_credits.text == OptionsPanel.MUSIC_CREDITS, "credits line missing")
	t.check(p.get_combined_minimum_size().y < 600.0, "options panel %d px tall (credits wrapped one word a line?)" % int(p.get_combined_minimum_size().y))
	p.music_slider.value = 0
	var bi := Settings.music_bus_index()
	t.check(st.music_volume == 0 and AudioServer.is_bus_mute(bi) and p.music_value.text == "Off", "slider 0 did not mute")
	p.music_slider.value = 40
	var re = Settings.new()
	re.path = st.path
	re.load_cfg()
	t.check(re.music_volume == 40 and not AudioServer.is_bus_mute(bi), "slider change not saved/applied (%d)" % re.music_volume)
	st.music_volume = Settings.MUSIC_DEFAULT
	st.apply_audio()
	p.queue_free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(st.path))

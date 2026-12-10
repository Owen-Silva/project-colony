extends RefCounted
## Lane sfx: the sound hooks. game/audio/sfx_events.gd (buttons, hero, creatures, citizens) and
## game/audio/ambience.gd (beds + one-shots) only READ the sim. Ids with no sound file stay silent
## and cost nothing (no creature walk, no ambience timer). Tests inject a silent tone for an id to make it "sound".

const SfxScript = preload("res://game/audio/sfx.gd")
const Ev = preload("res://game/audio/sfx_events.gd")
const Amb = preload("res://game/audio/ambience.gd")
const Defs = preload("res://sim/defs.gd")
const AudioExit = preload("res://game/audio/audio_exit.gd")

func _tone() -> AudioStreamWAV:
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = 22050
	var d := PackedByteArray()
	d.resize(22050 * 2)
	w.data = d
	return w

func _main(t, tag: String):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "sfxev_saves_%s/" % tag
	m.worlds_dir = t.tmp_dir + "sfxev_worlds_%s/" % tag
	t.root.add_child(m)
	m.settings.path = t.tmp_dir + "sfxev_%s.cfg" % tag
	return m

## Give `ids` a (silent) stream, as if Owen had picked files for them.
func _give(m, ids: Array) -> void:
	var w := _tone()
	for id: String in ids:
		m.sfx._streams[id] = w

## Free every voice and the same-id gap so the next sound is never refused by a cap.
func _quiet(m) -> void:
	for p in m.sfx.all_players():
		p.stop()
	m.sfx._last_ms.clear()

## Advance the sim clock one tick and look (the view-only poll).
func _step(m) -> void:
	m.sim.tick += 1
	_quiet(m)
	m.sfx_events.poll()

func scene_test_events_and_ambience_nodes_exist(t) -> void:
	var m = _main(t, "nodes")
	t.check(m.sfx_events != null and m.sfx_events.get_parent() == m, "main has no SfxEvents node")
	t.check(m.ambience != null and m.ambience.get_parent() == m, "main has no Ambience node")
	t.check(m.sfx_events.buttons > 0, "no button was hooked (%d)" % m.sfx_events.buttons)
	m.queue_free()

func scene_test_buttons_click_and_toggle(t) -> void:
	var m = _main(t, "btn")
	var ev = m.sfx_events
	var n0: int = ev.buttons
	var b := Button.new()
	m.add_child(b)
	var c := CheckBox.new()
	m.add_child(c)
	t.check(ev.buttons == n0 + 2, "new buttons not hooked: %d -> %d" % [n0, ev.buttons])
	_quiet(m)
	b.pressed.emit()
	t.check(m.sfx.last_id == "ui_click", "button press: %s" % m.sfx.last_id)
	_quiet(m)
	c.toggled.emit(true)
	t.check(m.sfx.last_id == "ui_toggle", "toggle: %s" % m.sfx.last_id)
	ev._on_node_added(b)
	t.check(ev.buttons == n0 + 2, "a button was hooked twice")
	m.queue_free()

func scene_test_place_and_speed_say_ui(t) -> void:
	var m = _main(t, "ui")
	_quiet(m)
	m.ui_sound("ui_place")
	t.check(m.sfx.last_id == "ui_place", "ui_sound did not play: %s" % m.sfx.last_id)
	_quiet(m)
	var played: int = m.sfx.played
	m.ui_sound("no_such_sound")
	t.check(m.sfx.played == played, "an unknown id played")
	m.queue_free()

func scene_test_hero_diffs(t) -> void:
	var m = _main(t, "hero")
	var ev = m.sfx_events
	var sim = m.sim
	ev._timer.stop()
	_give(m, ["hero_hurt", "swing", "step_grass", "step_sand", "step_rock", "step_snow", "step_water"])
	ev.poll()                                       # baseline: records, plays nothing
	var p0: int = m.sfx.played
	_step(m)
	t.check(m.sfx.played == p0, "a quiet tick played something: %s" % m.sfx.last_id)
	sim.hero_hp -= 5
	_step(m)
	t.check(m.sfx.last_id == "hero_hurt", "hp drop: %s" % m.sfx.last_id)
	p0 = m.sfx.played
	sim.hero_hp -= 1
	_step(m)
	t.check(m.sfx.played == p0, "a 1 hp nibble said hero_hurt")
	sim.hero_cd = Defs.HERO_ATTACK_TICKS
	_step(m)
	t.check(m.sfx.last_id == "swing", "swing: %s" % m.sfx.last_id)
	p0 = m.sfx.played
	sim.hero_cd -= 1
	_step(m)
	t.check(m.sfx.played == p0, "a cooling-down swing played again")
	sim.hero_cd = 0
	sim.hero_x += Defs.SUB * 2 + 8
	_step(m)
	t.check(String(m.sfx.last_id).begins_with("step_"), "two tiles walked, no footstep: %s" % m.sfx.last_id)
	p0 = m.sfx.played
	sim.hero_x += Defs.SUB * 40
	_step(m)
	t.check(m.sfx.played == p0, "a teleport played a footstep")
	sim.hero_down = 100
	_step(m)
	t.check(m.sfx.last_id == "hero_knockout", "knockout: %s" % m.sfx.last_id)
	sim.hero_down = 0
	_step(m)
	t.check(m.sfx.last_id == "hero_respawn", "respawn: %s" % m.sfx.last_id)
	m.queue_free()

func scene_test_creatures_cost_nothing_until_picked(t) -> void:
	var m = _main(t, "cr")
	var ev = m.sfx_events
	var sim = m.sim
	ev._timer.stop()
	for id: String in Ev.CREATURE_IDS:
		m.sfx._streams[id] = false                  # every id has a recorded file since sfx-final: start with none picked
	var c := {"id": 987654, "k": Defs.Creature.GRAZER, "x": sim.hero_x, "y": sim.hero_y, "s": "idle", "hit": 0, "cd": 0}
	sim.creatures.list.append(c)
	ev.poll()
	_step(m)
	_step(m)
	t.check(ev._cr.is_empty(), "creatures walked with no creature sound picked (%d)" % ev._cr.size())
	_give(m, Ev.CREATURE_IDS)
	m.sfx._streams["grazer_call"] = false          # the random call stays out of this test's way
	m.sfx._world = null                             # play_at plays flat: no culling by where the camera is
	_step(m)                                        # first walk only records
	t.check(ev._cr.has(987654), "the creature walk did not run once picked")
	c.hit = 1
	_step(m)
	t.check(m.sfx.last_id == "hit_flesh", "creature hit: %s" % m.sfx.last_id)
	c.s = "flee"
	_step(m)
	t.check(m.sfx.last_id == "grazer_flee", "grazer flee: %s" % m.sfx.last_id)
	sim.creatures.list.erase(c)
	_step(m)
	t.check(not ev._cr.has(987654), "a gone creature was not pruned")
	m.queue_free()

func scene_test_ambience_off_until_picked(t) -> void:
	var m = _main(t, "amb")
	var a = m.ambience
	var none := true
	for id: String in Amb.LOOPS + Amb.SHOTS:
		if m.sfx.stream(id) != null:
			none = false
	if none:
		t.check(not a.active and a._timer.is_stopped(), "ambience timer runs with no ambience sound")
	_give(m, Amb.LOOPS)
	a.refresh()
	t.check(a.active and not a._timer.is_stopped(), "ambience timer did not start once picked")
	m.sim.storm_t = 0
	a.tick()
	var bed: String = "amb_night" if m.sim.is_night() else "amb_day"
	t.check(float(a.want.get(bed, 0.0)) == 1.0, "%s bed not wanted: %s" % [bed, a.want])
	t.check(a._players.has(bed), "%s bed has no player: %s" % [bed, a._players.keys()])
	t.check(float(a.want.get("amb_rain", 0.0)) == 0.0, "rain with no storm")
	m.sim.storm_t = 100
	a.tick()
	t.check(float(a.want.get("amb_rain", 0.0)) == 1.0 and float(a.want.get("amb_wind", 0.0)) == 1.0, "storm beds: %s" % a.want)
	t.check(float(a.want.get(bed, 0.0)) < 1.0, "the day/night bed did not duck under the storm")
	m.sfx.enabled = false
	a.tick()
	t.check(float(a.want.get("amb_rain", 0.0)) == 0.0, "beds wanted with sound off")
	m.sim.storm_t = 0
	m.queue_free()

## v0.1.8 dry run (Mac + Windows export smoke, new-world run): the ambience beds loop, so two were still playing
## when the game quit, and the Ambience node never stopped them: "4 resources still in use at exit" (each bed's .ogg
## and its packet sequence, held by the AudioServer's playback list). The game leaving the tree must stop every bed
## and let the audio thread drop it (game/audio/audio_exit.gd), like tests/test_music.gd's v0.1.5 song check.
func scene_test_exit_releases_ambience_beds(t) -> void:
	var m = _main(t, "exit")
	var a = m.ambience
	_give(m, Amb.LOOPS)
	a.refresh()
	m.sim.storm_t = 100                       # storm: the day/night bed + rain + wind all start
	a.tick()
	var live := 0
	for id in a._players:
		if a._players[id].has_stream_playback():
			live += 1
	t.check(live >= 2, "fewer than 2 beds playing before exit: %s" % [a._players.keys()])
	t.root.remove_child(m)
	for id in a._players:
		t.check(not a._players[id].has_stream_playback(), "bed %s still has a playback after the game left the tree" % id)
	m.sim.storm_t = 0
	m.free()

## The quit flush takes every player kind: sfx.gd's positional voices are AudioStreamPlayer2D, which the old
## `as AudioStreamPlayer` cast skipped (stopped nothing, waited nothing).
func scene_test_exit_flush_stops_positional_players(t) -> void:
	var p := AudioStreamPlayer2D.new()
	p.stream = _tone()
	t.root.add_child(p)
	p.play()
	t.check(p.has_stream_playback(), "positional player did not start")
	var ms: int = AudioExit.stop_and_flush([p, null])
	t.check(ms >= 0 and ms < AudioExit.MAX_WAIT_MS, "flush skipped the 2D player or saw no mix (%d ms)" % ms)
	t.check(not p.has_stream_playback(), "2D player still has a playback after the flush")
	p.free()
	t.check(AudioExit.stop_and_flush([p]) == -1, "a freed player was not skipped")

func test_biome_hook_and_steps(t) -> void:
	t.check(Amb.biome_bed(Defs.Terrain.GRASS) == "amb_temperate", "grass is not temperate")
	t.check(Amb.biome_bed(Defs.Terrain.WATER) == "", "water has a biome bed")
	t.check(Ev.STEP_BY_TERRAIN.size() >= Defs.Terrain.size(), "a terrain has no footstep (%d < %d)" % [Ev.STEP_BY_TERRAIN.size(), Defs.Terrain.size()])
	for id: String in Ev.STEP_BY_TERRAIN:
		t.check(SfxScript.SOUNDS.has(id), "footstep id %s is not a sound" % id)
	for id: String in Amb.LOOPS + Amb.SHOTS + Ev.CREATURE_IDS + Ev.CIT_IDS:
		t.check(SfxScript.SOUNDS.has(id), "%s is not a sound" % id)

## Polling and ambience ticks with every sound live never change the sim.
func scene_test_hooks_leave_sim_hash(t) -> void:
	var m = _main(t, "hash")
	_give(m, SfxScript.SOUNDS.keys())
	m.ambience.refresh()
	var h0: int = m.sim.state_hash()
	for i in 5:
		m.sfx_events.poll()
		m.ambience.tick()
	m.sfx_events._on_break_sound("chop", 0.0, 0.0, false)
	t.check(m.sim.state_hash() == h0, "sound hooks changed the sim hash")
	m.queue_free()

extends RefCounted
## Lane qol-alerts: done alerts (toast + recorded chime on the UI bus, lane sfx-final), the Options rows (Sounds volume,
## alert switches, the "Last knocked out" waypoint) and their settings round-trip.

const Settings = preload("res://ui/settings.gd")
const OptionsPanel = preload("res://ui/options_panel.gd")
const Chimes = preload("res://game/audio/chimes.gd")
const Alerts = preload("res://game/alerts.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const Sandbox = preload("res://sim/sandbox.gd")

func test_chimes_are_recorded(t) -> void:
	var t0 := Time.get_ticks_usec()
	for k: String in Chimes.KINDS:
		Chimes._cache.erase(k)
		var path := Chimes.file_of(k)
		t.check(path.begins_with("res://game/audio/sfx/alert_" + k) and path.ends_with(".ogg"), "%s chime file %s" % [k, path])
		var s: AudioStream = Chimes.stream(k)
		t.check(s is AudioStreamOggVorbis, "%s chime is not a recorded OGG (%s)" % [k, s])
		if not s is AudioStreamOggVorbis:
			continue
		t.check(not s.loop, "%s chime loops" % k)
		var len_s := s.get_length()
		t.check(len_s >= 0.15 and len_s <= 3.0, "%s chime %.2f s (short)" % [k, len_s])
		t.check(Chimes.is_cached(k) and Chimes.stream(k) == s, "%s chime not cached" % k)
	print("  chimes loaded in %d ms" % ((Time.get_ticks_usec() - t0) / 1000))
	var r: AudioStream = Chimes.stream("research")
	var b: AudioStream = Chimes.stream("building")
	t.check(r != null and b != null and r != b and r.resource_path != b.resource_path, "kinds share one chime")
	t.check(Chimes.stream("no_such_kind") == b, "unknown kind does not fall back to the building chime")
	t.check(Chimes.db_of("milestone") == 0.0 and Chimes.db_of("research") == -1.0 and Chimes.db_of("trade") == -1.0
			and Chimes.db_of("no_such_kind") == Chimes.db_of("building"), "chime levels: %s" % Chimes.DB)

func test_settings_round_trip(t) -> void:
	var st = Settings.new()
	st.path = t.tmp_dir + "qol_alerts_settings.cfg"
	t.check(st.sfx_volume == Settings.SFX_DEFAULT and st.death_waypoint, "defaults")
	for k in Settings.ALERT_KINDS:
		t.check(st.alert_on(k), "alert %s off by default" % k)
	st.sfx_volume = 35
	st.alerts["trade"] = false
	st.alerts["building"] = false
	st.death_waypoint = false
	st.save_cfg()
	var re = Settings.new()
	re.path = st.path
	re.load_cfg()
	t.check(re.sfx_volume == 35, "sfx volume not saved (%d)" % re.sfx_volume)
	t.check(not re.alert_on("trade") and not re.alert_on("building") and re.alert_on("research") and re.alert_on("milestone"),
			"alert switches not saved: %s" % str(re.alerts))
	t.check(re.death_waypoint == false, "death_waypoint not saved")
	# a settings.cfg from before this lane: everything on, default volume
	var old := ConfigFile.new()
	old.set_value("audio", "music_volume", 50)
	old.save(st.path)
	var o = Settings.new()
	o.path = st.path
	o.load_cfg()
	t.check(o.sfx_volume == Settings.SFX_DEFAULT and o.death_waypoint and o.alert_on("trade"), "old cfg defaults")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(st.path))

## simp-a 13: "Sheltered 20/20" is calm ink; red only when below need (storm and downed lines stay red).
func test_weather_red_only_below_need(t) -> void:
	t.check(not SurvivalHud.shelter_short(20, 20), "Sheltered 20/20 is red")
	t.check(SurvivalHud.shelter_short(19, 20), "Sheltered 19/20 is not red")
	t.check(SurvivalHud.shelter_short(0, 1), "Sheltered 0/1 is not red")

func test_sfx_bus_and_volume(t) -> void:
	var si := Settings.sfx_bus_index()
	t.check(si > 0 and AudioServer.get_bus_name(si) == "UI" and AudioServer.get_bus_send(si) == &"Master", "UI bus (alert chimes) -> Master")
	t.check(Settings.sfx_bus_index() == si and AudioServer.get_bus_index("UI") == si, "UI bus added twice")
	var st = Settings.new()
	st.sfx_volume = 0
	st.apply_audio()
	t.check(AudioServer.is_bus_mute(si), "sfx 0 not muted")
	st.sfx_volume = 50
	st.apply_audio()
	t.check(not AudioServer.is_bus_mute(si) and is_equal_approx(AudioServer.get_bus_volume_db(si), Settings.music_db(50)), "sfx 50 dB")
	st.sfx_volume = Settings.SFX_DEFAULT
	st.apply_audio()

func scene_test_options_rows(t) -> void:
	var st = Settings.new()
	st.path = t.tmp_dir + "qol_alerts_opts.cfg"
	st.sfx_volume = 60
	st.alerts["milestone"] = false
	var p = OptionsPanel.new()
	p.settings = st
	t.root.add_child(p)
	var sz: Vector2 = p.get_combined_minimum_size()
	print("  options panel min size %s" % sz)
	t.check(sz.y < 600.0 and sz.x <= 1200.0, "options panel %s does not fit 1280x720" % sz)
	t.check(int(p.sfx_slider.value) == 60 and p.sfx_value.text == "60", "sounds slider shows saved volume")
	t.check(p.alert_checks.size() == 4 and not p.alert_checks["milestone"].button_pressed and p.alert_checks["research"].button_pressed,
			"alert switches show settings")
	t.check(p.death_wp_check.button_pressed, "death waypoint shows on")
	# simp-a 13: one name for it, the waypoint's own ("Last knocked out"); the row only says it is a waypoint
	var row_l: Label = p.death_wp_check.get_parent().get_child(0)
	t.check(row_l.text == "Waypoint" and p.death_wp_check.text == "Last knocked out"
			and p.death_wp_check.tooltip_text.contains("\"Last knocked out\"") and not p.death_wp_check.tooltip_text.contains("Death"),
			"waypoint row: %s / %s / %s" % [row_l.text, p.death_wp_check.text, p.death_wp_check.tooltip_text])
	p.sfx_slider.value = 0
	t.check(st.sfx_volume == 0 and p.sfx_value.text == "Off" and AudioServer.is_bus_mute(Settings.sfx_bus_index()), "sounds 0 = off")
	p.sfx_slider.value = 45
	p.alert_checks["research"].button_pressed = false
	p.alert_checks["milestone"].button_pressed = true
	p.death_wp_check.button_pressed = false
	var re = Settings.new()
	re.path = st.path
	re.load_cfg()
	t.check(re.sfx_volume == 45 and not re.alert_on("research") and re.alert_on("milestone") and not re.death_waypoint,
			"options rows not saved: sfx %d %s dw %s" % [re.sfx_volume, str(re.alerts), str(re.death_waypoint)])
	st.sfx_volume = Settings.SFX_DEFAULT
	st.apply_audio()
	p.queue_free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(st.path))

# --- the alerts node on a real game ---------------------------------------------------------------------------

func _new_main(t):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "qol_alerts_saves/"
	m.worlds_dir = t.tmp_dir + "qol_alerts_worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	m.settings.path = t.tmp_dir + "qol_alerts_main.cfg"    # never the player's settings.cfg
	m.settings.sfx_volume = 70
	for k in Settings.ALERT_KINDS:
		m.settings.alerts[k] = true
	return m

func _alerts(m):
	var a = m.get_node_or_null("Alerts")
	if a != null:
		a.auto_poll = false
		if a.timer != null:
			a.timer.stop()
		a._last_sound_ms = -1000000
		a.chimes_ready(true)
	return a

## A real construction site near the crate (placed by the colony's own rules; nothing else ticks between polls).
func _site(m, kind := "shelter") -> Dictionary:
	var c = m.sim.colony
	for r in range(3, 30):
		for dy in range(-r, r + 1, 3):
			for dx in range(-r, r + 1, 3):
				var id: int = c.place(kind, c.home.x + dx, c.home.y + dy)
				if id != 0:
					for b: Dictionary in c.buildings:
						if int(b.id) == id:
							return b
	return {}

func _untried_tech(m) -> String:
	for n: Dictionary in m.sim.colony.tech.NODES:
		if not m.sim.colony.tech.done.has(n.id):
			return String(n.id)
	return ""

func scene_test_alerts_research_and_buildings(t) -> void:
	var m = _new_main(t)
	var a = _alerts(m)
	t.check(a != null and a.player != null and a.player.bus == &"UI", "alerts node / SFX player missing")
	if a == null:
		m.queue_free()
		return
	a.poll()                                           # primes on this sim
	a.poll()
	t.check(a.fired == 0 and a.sounds == 0, "alerts on a fresh game: %d (%s)" % [a.fired, a.last_toast])
	# research complete -> exactly one toast + the research chime
	var c = m.sim.colony
	var id := _untried_tech(m)
	c.tech.done[id] = true
	a.poll()
	a.poll()
	t.check(a.fired == 1 and a.sounds == 1 and a.last_kind == "research", "research: fired %d sounds %d kind %s" % [a.fired, a.sounds, a.last_kind])
	t.check(a.last_toast == "Research complete: %s." % c.tech.name_of(id) and m.hud._toast == a.last_toast, "research toast: %s" % a.last_toast)
	t.check(a.player.stream == Chimes.stream("research") and a.player.bus == &"UI", "research chime not on the SFX player")
	# a building finished -> one alert; three at once -> still one
	var b := _site(m)
	a.poll()
	t.check(a.fired == 1, "a new site alerted")
	b.done = true
	a._last_sound_ms = -1000000
	a.poll()
	t.check(a.fired == 2 and a.sounds == 2 and a.last_kind == "building" and a.last_toast.ends_with("finished"), "building: %d %s" % [a.fired, a.last_toast])
	var three: Array = [_site(m), _site(m), _site(m, "sawmill")]
	a.poll()
	for s: Dictionary in three:
		s.done = true
	a._last_sound_ms = -1000000
	a.poll()
	t.check(a.fired == 3 and a.sounds == 3 and a.last_toast == "3 buildings finished", "burst: %d alerts, toast %s" % [a.fired, a.last_toast])
	# chimes never pile up: news inside the gap toasts but plays no second chime
	var b2 := _site(m)
	a.poll()
	b2.done = true
	a.poll()
	t.check(a.fired == 4 and a.sounds == 3, "chime gap: sounds %d" % a.sounds)
	# switches off: no alert at all
	m.settings.alerts["research"] = false
	m.settings.alerts["building"] = false
	c.tech.done[_untried_tech(m)] = true
	var b3 := _site(m)
	a.poll()
	b3.done = true
	a._last_sound_ms = -1000000
	a.poll()
	t.check(a.fired == 4 and a.sounds == 3, "disabled switches still alerted (%s)" % a.last_toast)
	m.settings.alerts["research"] = true
	m.settings.alerts["building"] = true
	# SFX at 0: the toast stays, no chime
	m.settings.sfx_volume = 0
	c.tech.done[_untried_tech(m)] = true
	a.poll()
	t.check(a.fired == 5 and a.sounds == 3, "muted SFX still played a chime")
	m.settings.sfx_volume = 70
	m.queue_free()

func scene_test_alerts_quiet_on_load_and_milestones(t) -> void:
	var m = _new_main(t)
	var a = _alerts(m)
	if a == null:
		t.check(false, "alerts node missing")
		m.queue_free()
		return
	a.poll()
	# a world with lots already done, as a load would bring: prime it, no alerts
	var c = m.sim.colony
	for i in 4:
		var id := _untried_tech(m)
		if id != "":
			c.tech.done[id] = true
	var path: String = m.quick_path
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(m.save_dir))
	m.quick_save()
	t.check(FileAccess.file_exists(path), "quick save for the load test")
	var before: int = a.fired
	m.load_game(path)
	a.poll()
	a.poll()
	t.check(a.fired == before, "alerts on load: %s" % a.last_toast)
	t.check(a._sim == m.sim, "baseline not primed on the loaded sim")
	# population marks: the highest mark passed, once
	t.check(Alerts.pop_mark(8, 9) == 0 and Alerts.pop_mark(9, 10) == 10 and Alerts.pop_mark(9, 30) == 25
			and Alerts.pop_mark(25, 49) == 0 and Alerts.pop_mark(49, 50) == 50, "pop marks")
	# a menu slot unlocking = a milestone (slot 5 Tech is always open: pretend it was locked)
	a._menu_open[4] = false
	a._last_sound_ms = -1000000
	var f0: int = a.fired
	a.poll()
	t.check(a.fired == f0 + 1 and a.last_toast == "Tech unlocked (5)" and a.last_kind == "milestone", "menu unlock: %s" % a.last_toast)
	t.check(a.MENU_TEXT.has("trade") and a.MENU_TEXT.has("economy"), "milestone texts")
	m.settings.alerts["milestone"] = false
	a._menu_open[4] = false
	a._last_sound_ms = -1000000
	a.poll()
	t.check(a.fired == f0 + 1, "milestone switch off still alerted")
	m.settings.alerts["milestone"] = true
	# trade deal: one alert with the sim's caravan wording
	if m.sim.trade != null:
		var tr = m.sim.trade
		var fired0: int = a.fired
		tr.deals.append({"tick": m.sim.tick, "civ": 1, "got": {}, "gave": {}, "coin_in": 0, "coin_out": 0, "how": "barter", "prices": {}})
		tr.trades += 1
		a._last_sound_ms = -1000000
		a.poll()
		t.check(a.fired == fired0 + 1 and a.last_kind == "trade" and a.last_toast.begins_with("Caravan from "), "trade: %s" % a.last_toast)
		tr.deals.pop_back()
		tr.trades -= 1
	m.queue_free()

## Lane first-hour: "Stage N reached" comes up once for each stage, from the colony itself (the Army menu is always open:
## read as stage 5 it put every world at the last stage from the start and no card ever came). A drop and a regain, and a
## loaded world, tell nothing again.
func scene_test_stage_cards_come_once(t) -> void:
	var m = _new_main(t)
	var a = _alerts(m)
	if a == null:
		t.check(false, "alerts node missing")
		m.queue_free()
		return
	var c = m.sim.colony
	a.poll()
	t.check(a.stage == 1 and a.stage_ups == 0, "a new world is at stage %d with %d cards" % [a.stage, a.stage_ups])
	var home := _site(m)
	home.done = true
	_two_polls(a)
	t.check(a.stage == 2 and a.stage_ups == 1 and a.last_stage_text.begins_with("Stage 2 reached"), "first home: %d cards, %s" % [a.stage_ups, a.last_stage_text])
	t.check(m.hud.notice_box != null, "the HUD has its notice card")
	home.done = false          # the home is lost, then there is one again
	_two_polls(a)
	home.done = true
	_two_polls(a)
	t.check(a.stage_ups == 1, "a stage told twice (%d cards)" % a.stage_ups)
	c.tech.done[_untried_tech(m)] = true
	_two_polls(a)
	t.check(a.stage == 3 and a.stage_ups == 2, "first research: stage %d, %d cards" % [a.stage, a.stage_ups])
	var bar := _site(m, "barracks")
	t.check(not bar.is_empty(), "a barracks site stands")
	if not bar.is_empty():
		bar.done = true
		_two_polls(a)
		t.check(a.stage == 3 and a.stage_ups == 2, "a barracks before the charter skips no stage (%d)" % a.stage)
		bar.done = false
	t.check(Sandbox.charter(m.sim) == "", "the town charter is signed")
	_two_polls(a)
	t.check(a.stage == 4 and a.stage_ups == 3 and a.last_stage_text.begins_with("Stage 4 reached"), "the charter: %d cards, %s" % [a.stage_ups, a.last_stage_text])
	if not bar.is_empty():
		bar.done = true
		_two_polls(a)
		t.check(a.stage == 5 and a.stage_ups == 4, "the first barracks: stage %d, %d cards" % [a.stage, a.stage_ups])
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(m.save_dir))
	m.quick_save()
	var cards: int = a.stage_ups
	m.load_game(m.quick_path)
	_two_polls(a)
	t.check(a.stage_ups == cards and a.stage >= 4, "a loaded world told %d old stages again (stage %d)" % [a.stage_ups - cards, a.stage])
	m.queue_free()

static func _two_polls(a) -> void:
	a._last_sound_ms = -1000000
	a.poll()
	a.poll()

# --- Lane first-hour, row 16: a fire and a robbery each get the card, once ---

const Hazards = preload("res://sim/hazards.gd")
const Raids = preload("res://sim/army/raids.gd")

## Red without the _new_fires(c) call in game/alerts.gd poll; the cause is red without `bolt` in sim/hazards.gd ignite.
func scene_test_fire_card_comes_once_and_names_the_cause(t) -> void:
	var m = _new_main(t)
	var a = _alerts(m)
	var b := _site(m)
	b.done = true
	a.poll()
	a.poll()
	m.hud.notice_text = ""
	m.sim.events.clear()
	t.check(Hazards.ignite(m.sim.colony, b, true), "the house burns")
	t.check(not m.sim.events.is_empty() and str(m.sim.events[-1]).contains("Lightning set the"), "the news names the cause: %s" % [m.sim.events])
	a.poll()
	t.check(m.hud.notice_text.begins_with("The ") and m.hud.notice_text.contains("is on fire!"), "the fire card: %s" % m.hud.notice_text)
	m.hud.notice_text = ""
	a.poll()
	t.check(m.hud.notice_text == "", "told once: %s" % m.hud.notice_text)
	m.queue_free()

## Red without the _new_robberies(s) call in game/alerts.gd poll.
func scene_test_robbery_card_tells_the_loss_once(t) -> void:
	var m = _new_main(t)
	var a = _alerts(m)
	var s = m.sim
	var home = s.colony.home
	s.raids.set_colony(0, home.x, home.y, 1000, 0, 0, false)
	var cid: int = s.raids.add_camp(home.x + 300, home.y, 0, s.tick)
	var rid: int = s.raids.next_raid_id
	s.raids._launch(cid, 0, 4, s.tick, 0, 0, 0, 0, 0, 10000)
	s.raids.party_add(rid, 0)
	a.poll()
	a.poll()
	m.hud.notice_text = ""
	s.raids.add_loot(rid, 40)
	a.poll()
	t.check(m.hud.notice_text == "", "no card while they still rob: %s" % m.hud.notice_text)
	s.raids.set_raid_state(rid, Raids.RS_LEAVING)
	a.poll()
	t.check(m.hud.notice_text.contains("They took 40 goods"), "the robbery card: %s" % m.hud.notice_text)
	m.hud.notice_text = ""
	a.poll()
	t.check(m.hud.notice_text == "", "told once: %s" % m.hud.notice_text)
	m.queue_free()

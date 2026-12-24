extends RefCounted
## Lane v030-clicks item 10. Red before:
##   - a guest's "The colony is lost" card offered "Load last save", which opened another world of his own
##     (ui/survival_hud.gd refresh only set game_over_panel.visible; the button was always there);
##   - "L" was on no controls list (_HELP_TOP, STARTER_TEXT);
##   - the Officials page said "vacant, you run it" for zoning and for the study grant and the skilled post bonus, which
##     no screen let a player set. Lane own-levers gave the player both, so the page must say "you run it" again;
##   - no text said how a town is taken (ui/diplo/civ_words.gd war_text).

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Contract = preload("res://ui/contract.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const PageOfficials = preload("res://ui/econ/page_officials.gd")
const CW = preload("res://ui/diplo/civ_words.gd")
const TownFight = preload("res://sim/civs/town_fight.gd")
const TF = preload("res://tests/test_town_fight.gd")
const MV = preload("res://tests/test_mp_view_ui.gd")
const Rig = preload("res://tests/clicks_rig.gd")

const VP := Vector2i(1280, 720)

func _lost_world(t, tag: String):
	var m = Rig.main_at(t, tag, VP, null, true)
	m.title.create_from_form("Clicks " + tag, "7", Defs.Difficulty.HARD)
	if m.landing_laws != null and m.landing_laws.is_open():
		m.landing_laws.close()
	return m

func scene_test_clicks_guest_lost_card(t) -> void:
	MV._reset()
	var m = _lost_world(t, "guestlost")
	var fake = MV._fake_net("client", 0)
	Contract.bind_net(fake)          # what joining a friend's world does; main.net stays null (no lockstep here)
	m.sim.game_over = true
	_hud_pass(m)
	var h = m.hud_survival
	t.check(h.game_over_panel.visible, "the lost card is up")
	t.check(not h.game_over_load.is_visible_in_tree(), "a guest is not offered a save he does not have")
	t.check(h.game_over_guest.is_visible_in_tree() and h.game_over_guest.text == "This world lives with its host.", "the card says where the world is")
	var r: Rect2 = h.game_over_panel.get_global_rect()
	t.check(absf(r.get_center().x - VP.x / 2.0) < 4.0 and absf(r.get_center().y - VP.y / 2.0) < 4.0, "the card is still in the middle (%s)" % r)
	if Rig.press(t, m, h.game_over_title, "Back to title"):
		t.check(m.title.visible and not m.playing, "the guest is back at the title")
	MV._reset()
	fake.free()
	Rig.done(m)

## Frames enough for the HUD to look at the colony again (main.gd refreshes it 4 times a second).
static func _hud_pass(m) -> void:
	Rig.frames(m, 20)
	Rig.settle(m)

func scene_test_clicks_own_lost_card(t) -> void:
	MV._reset()
	var m = _lost_world(t, "ownlost")
	m.sim.game_over = true
	_hud_pass(m)
	var h = m.hud_survival
	t.check(h.game_over_load.is_visible_in_tree() and not h.game_over_guest.is_visible_in_tree(), "single player: Load last save as before")
	m.sim.game_over = false
	_hud_pass(m)
	t.check(not h.game_over_panel.visible, "the card goes when the colony stands again")
	var fake = MV._fake_net("host", 0)
	Contract.bind_net(fake)
	m.sim.game_over = true
	_hud_pass(m)
	t.check(h.game_over_load.is_visible_in_tree() and not h.game_over_guest.is_visible_in_tree(), "the host: Load last save as before")
	MV._reset()
	fake.free()
	Rig.done(m)

func scene_test_clicks_l_on_the_controls_card(t) -> void:
	MV._reset()
	var m = Rig.main_at(t, "lkey", VP)
	var h = m.hud_survival
	h.show_help()
	t.check(h.help_label.text.contains("L Diplomacy"), "the short list names L")
	if Rig.press(t, m, h.help_more, "More keys"):
		t.check(h.help_full and h.help_label.text.contains("L Diplomacy") and not h.help_label.text.contains("L Letters"), "the full list names L:\n%s" % h.help_label.text)
	for down in [true, false]:
		var e := InputEventKey.new()
		e.physical_keycode = KEY_L
		e.keycode = KEY_L
		e.pressed = down
		m.get_viewport().push_input(e, true)
	t.check(m.civ_desk != null and m.civ_desk.is_open(), "and L opens Diplomacy")
	if m.civ_desk != null and m.civ_desk.is_open():
		m.civ_desk.close()
	var fake = MV._fake_net("client", 0)
	Contract.bind_net(fake)
	h.show_help()
	t.check(h.help_label.text.contains("L Letters") and not h.help_label.text.contains("L Diplomacy"), "a shared world: the short list says Letters")
	if Rig.press(t, m, h.help_more, "More keys (shared world)"):
		t.check(h.help_full and h.help_label.text.contains("L Letters") and not h.help_label.text.contains("L Diplomacy"), "a shared world: the full list says Letters")
	for l in (SurvivalHud.help_text(true, true) + "\n" + SurvivalHud.help_text(false) + "\n" + SurvivalHud.STARTER_TEXT).split("\n"):
		t.check(l.length() <= 33, "'%s' is %d long" % [l, l.length()])
	MV._reset()
	fake.free()
	Rig.done(m)

func test_clicks_vacant_offices_say_what_is_true(t) -> void:
	var plan: int = DE.ROLE_IDS.find("planning")
	var edu: int = DE.ROLE_IDS.find("education")
	t.check(plan >= 0 and edu >= 0, "both offices exist")
	for r in [plan, edu]:
		var w: String = PageOfficials.vacant_words(r)
		t.check(w == "vacant, you run it", "%s: %s" % [DE.ROLE_IDS[r], w])
		t.check(PageOfficials.shortlist_words(r).contains("you run this yourself"), "%s: %s" % [DE.ROLE_IDS[r], PageOfficials.shortlist_words(r)])
	t.check(String(PageOfficials.WHERE.planning).contains("Paint zones") and String(PageOfficials.WHERE.education).contains("study grant")
		and String(PageOfficials.WHERE.education).contains("skilled post bonus"), "each says where its work is done")
	for r in DE.ROLE_COUNT:
		if (DE.ROLES[r].cmds as Array).is_empty():
			t.check(not PageOfficials.vacant_words(r).contains("you run it") and not PageOfficials.shortlist_words(r).contains("you run"),
				"%s has nothing to run" % DE.ROLE_IDS[r])

func test_clicks_war_text_says_how_a_town_falls(t) -> void:
	t.check(CW.take_text().contains("plaza") and CW.take_text().contains("%d seconds" % (TownFight.HOLD_TICKS / Defs.TICK_RATE)), CW.take_text())
	var w: Array = TF._siege(t)
	if w[0] == null:
		return
	var said: String = CW.war_text(w[0], 0, int(w[1]))
	t.check(said.contains("is at war with you") and said.ends_with(CW.take_text()), said)

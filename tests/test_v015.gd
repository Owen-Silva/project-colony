extends RefCounted
## v0.1.5 integration (lane v015, 2026-12-08): the clock card (top left) vs the resource bar and the toast, and the
## rule behind the sleep offer (only colonists with a bed go inside, so "everyone sheltered" needs a bed each).

const Defs = preload("res://sim/defs.gd")
const Skies = preload("res://tests/sky.gd")
const Sim = preload("res://sim/sim.gd")
const SleepNode = preload("res://game/sleep.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const QolWp = preload("res://game/qol_wp.gd")

const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080)]

## One finished shelter next to the hero (4 places). True if placed.
func _one_shelter(s) -> bool:
	var h: Vector2i = s.hero_tile()
	for r in range(2, 9):
		for dx in range(-r, r + 1):
			for dy in [-r, r]:
				var id: int = s.colony.place("shelter", posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if id != 0:
					s.colony.debug_complete(id)
					return true
	return false

## The real game: 5 colonists, one shelter (4 beds), a whole night of ticks. Never more than 4 inside, so the sleep
## offer never shows while the card warns "shelter places 4" (the qol shot forced all 5 inside: a staged state).
func test_v015_inside_never_exceeds_beds(t) -> void:
	Skies.both(func(_live): _v015_inside_never_exceeds_beds(t))

func _v015_inside_never_exceeds_beds(t) -> void:
	var s = Sim.new(); s.new_game(5150)
	var c = s.colony
	t.check(_one_shelter(s), "test setup: no shelter spot by the hero")
	var cap: int = c.shelter_capacity()
	t.check(c.population() > cap, "test setup: %d colonists, %d places (a new game lands 5)" % [c.population(), cap])
	Skies.clock(s, Defs.NIGHT_START + 1)
	var most := 0
	var offered := false
	for i in 1500:
		s.step()
		if not s.is_night():
			break
		most = maxi(most, c.sheltered_count())
		offered = offered or SleepNode.can_sleep(s)
	t.check(most <= cap, "%d inside with %d places" % [most, cap])
	t.check(most > 0, "nobody went inside all night (the check proves nothing)")
	t.check(not offered, "sleep offered with %d colonists and %d places" % [c.population(), cap])

# --- the clock card at 1280x720 and 1920x1080 -----------------------------------------------------------------

func _main_at(t, vp: Vector2i):
	var sv := SubViewport.new()
	sv.size = vp
	t.root.add_child(sv)
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "v015_saves/"
	m.worlds_dir = t.tmp_dir + "v015_worlds/"
	sv.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	for sc in m.find_children("ThemeScaler", "", true, false):
		sc._check()
	m.set_hand("")
	return m

static func _sort(n: Node) -> void:
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

## Lay out now (no frames in a synchronous test); the card grows to its content like it does in a frame.
func _settle(m) -> void:
	for i in 4:
		for r in [m.hud_colony.root, m.hud_survival.root, m.hud.root]:
			_sort(r)
		var card: Control = m.hud_survival._card
		card.size = card.size.max(card.get_combined_minimum_size())
		m.hud._place_toast()

## Worst case at each size: every good in the resource bar (its widest), coordinates on, the night shelter warning
## plus a storm line, and a two-alert toast. Card clear of the bar, toast clear of the card, lines not cut.
func scene_test_v015_clock_card_clear(t) -> void:
	Skies.both(func(live): _v015_clock_card_clear(t, live))

func _v015_clock_card_clear(t, live: bool) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var m = _main_at(t, vp)
		var k: int = GameTheme.ui_scale              # the headless root's scaler may set the shared scale back later
		var s = m.sim
		var c = s.colony
		c.tech.unlock_all()
		for r in Defs.RES_COUNT:
			c.stock[r] = 10000
		Skies.clock(s, Defs.NIGHT_START + 60)
		Skies.storm(s, 40 * Defs.TICK_RATE)
		for i in 3:
			m._process(0.3)
		m.hud_survival.set_coords(QolWp.line(Vector2i(18732, 5954), Vector2i(18732, 5954)))   # after main's frames (qol_wp clears it before Surveying)
		var w: String = m.hud_survival._weather_raw + "\n" + m.hud_survival._shelter_raw   # simp-a 13: two labels
		t.check(m.hud_survival._shelter_raw.contains("shelter places") and (m.hud_survival.weather_chip.storm() if live else w.contains("STORM")), "%s: test setup: warning '%s'" % [vp, w])
		m.hud.toast("Research complete: Surveying.   |   Shelter finished")
		_settle(m)
		var card: Rect2 = m.hud_survival.card_rect()
		var res: Rect2 = m.hud_colony._res_bar.get_global_rect()
		var toast: Rect2 = m.hud.toast_box.get_global_rect()
		t.check(card.has_area() and res.has_area() and m.hud.toast_box.visible, "%s: no card / bar / toast" % vp)
		t.check(not card.intersects(res), "%s: clock card %s covers the resource bar %s" % [vp, card, res])
		t.check(not toast.intersects(card), "%s: toast %s covers the clock card %s" % [vp, toast, card])
		# every line of the card inside it (nothing cut at the right edge)
		for l: Label in [m.hud_survival.clock_label, m.hud_survival.weather_label, m.hud_survival.shelter_label, m.hud_survival.coords_label] + ([m.hud_survival.weather_chip.label] if live else []):
			var lw: float = SurvivalHud._text_w(l)
			t.check(l.global_position.x + lw <= card.end.x + 0.5, "%s: '%s' (%.0f px) past the card's right edge %.0f" % [vp, l.text.replace("\n", " / "), lw, card.end.x])
		# a long day line goes away: the card shrinks back
		Skies.calm(s, Defs.DAY_TICKS)
		Skies.clock(s, Defs.NIGHT_START / 2)
		for i in 2:
			m._process(0.3)
		_settle(m)
		var day_card: Rect2 = m.hud_survival.card_rect()
		t.check(day_card.size.x <= card.size.x and day_card.size.y < card.size.y,
			"%s: card did not shrink back after the warning (%s, was %s)" % [vp, day_card.size, card.size])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

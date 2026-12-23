extends RefCounted
## Lane nits-1223: hover notes stay on the screen, one of a good reads as one, the menu bar's bubble keeps off Health
## and Pack. (The closed company's panel: tests/test_fix_1222.gd.)

const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const Defs = preload("res://sim/defs.gd")
const Contract = preload("res://ui/contract.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const MenuBarT = preload("res://tests/test_menu_bar.gd")

const LONG := "Vaehi (Kaekhe): 2028 people. Crowded: more people than homes, so some of them will look for another town soon."

func test_long_notes_break_into_lines(t) -> void:
	var w := GameTheme.wrap_note(LONG)
	t.check(w.contains("\n") and w.replace("\n", " ") == LONG, "same words, more lines: '%s'" % w)
	for line in w.split("\n"):
		t.check(PixelFont.text_width(line) <= GameTheme.NOTE_W, "'%s' is %d wide" % [line, PixelFont.text_width(line)])
	t.check(GameTheme.wrap_note("Farm\nlevel 2") == "Farm\nlevel 2" and GameTheme.wrap_note("") == "", "short text stays")

func test_note_spot_stays_on_screen(t) -> void:
	var was: int = GameTheme.ui_scale
	for v: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080)]:
		GameTheme.ui_scale = GameTheme.scale_for(v)
		var sz := Vector2(GameTheme.px(GameTheme.NOTE_W + 12), GameTheme.px(40))
		for x in [0.0, 0.25, 0.5, 0.75, 1.0]:
			for y in [0.0, 0.5, 1.0]:
				var at: Vector2 = v * Vector2(x, y)
				var p := GameTheme.note_spot(at, sz, v)
				t.check(Rect2(Vector2.ZERO, v).encloses(Rect2(p, sz)), "%s: mouse %s, note %s" % [v, at, p])
		var right := GameTheme.note_spot(Vector2(v.x - 20, v.y * 0.5), sz, v)
		t.check(right.x + sz.x < v.x - 20, "%s: left of the mouse at the right edge (%s)" % [v, right])
	GameTheme.ui_scale = was

func scene_test_tooltip_is_broken_into_lines(t) -> void:
	var l := Label.new()
	l.theme_type_variation = &"TooltipLabel"
	l.text = LONG + " " + LONG
	GameTheme.wrap_tooltip(l)
	t.check(l.text.contains("\n") and l.text.replace("\n", " ") == LONG + " " + LONG, "a tooltip breaks: '%s'" % l.text)
	var other := Label.new()
	other.text = LONG
	GameTheme.wrap_tooltip(other)
	t.check(other.text == LONG, "any other label stays")
	l.free()
	other.free()

func test_one_of_a_good_reads_as_one(t) -> void:
	for r in Defs.RES_COUNT:
		var nm := String(Defs.RES_NAMES[r])
		var one := Defs.amount(1, r)
		t.check(one == "1 " + String(Defs.SINGULAR.get(nm, nm)) and Defs.amount(2, r) == "2 " + nm, "%s / %s" % [one, Defs.amount(2, r)])
		t.check(Defs.one_words("You pay 1 %s a day." % nm) == "You pay %s a day." % one, "a line says '%s'" % Defs.one_words("You pay 1 %s a day." % nm))
		t.check(Contract.amount(1, r) == one, "the contract's word is the same")
	for same in ["21 logs", "0.1 logs", "1,1 planks", "1/1 parts", "11 bricks", "1 partsman", "1 stone"]:
		t.check(Defs.one_words(same) == same, "'%s' stays, got '%s'" % [same, Defs.one_words(same)])
	t.check(Defs.one_words("1 logs, 1 planks and 21 logs") == "1 log, 1 plank and 21 logs", "each one in a line")

func test_only_the_games_own_letters_change(t) -> void:
	t.check(LettersView.card_text({"text": "Our deal: 1 logs.", "deal": 4}, false, "Mia") == "Our deal: 1 log.", "a deal's letter")
	t.check(LettersView.card_text({"text": "i have 1 logs", "deal": 0}, false, "Mia") == "i have 1 logs", "a player's words stay as typed")

func test_menu_bubble_goes_above_what_it_covers(t) -> void:
	var sz := Vector2(84, 42)
	var health := Rect2(378, 568, 250, 36)
	var pack := Rect2(652, 570, 250, 38)
	var ko := Rect2(480, 520, 200, 30)          # straight above Health: over one is onto the next
	for rects: Array in [[health, pack], [ko, health, pack], [pack, health, ko]]:
		for x in range(360, 900, 20):
			var p := Vector2(x, 598)
			p.y = GameMenuBar.lift_over(p, sz, rects, 4.0)
			for r: Rect2 in rects:
				t.check(not Rect2(p, sz).intersects(r), "bubble at %s of %s covers %s" % [p, rects, r])
	t.check(GameMenuBar.lift_over(Vector2(100, 598), sz, [health, pack], 4.0) == 598.0, "nothing in the way: it stays")

## The places on a real screen: tools/nits_shots.gd (here nothing is laid out yet).
func scene_test_menu_bar_knows_health_and_pack(t) -> void:
	var m = MenuBarT.new()._new_main(t)
	t.check(m.menu_bar.hint_clear.is_valid() and not m._hint_clear().is_empty(), "Health or Pack is told to the bar")
	m.queue_free()

func scene_test_second_game_scene_connects_tooltips_once(t) -> void:
	for k in 2:
		var m = MenuBarT.new()._new_main(t)
		var hooks := 0
		for c in t.node_added.get_connections():
			hooks += 1 if c.callable == GameTheme.wrap_tooltip else 0
		t.check(hooks == 1, "scene %d: %d tooltip hooks" % [k + 1, hooks])
		m.queue_free()

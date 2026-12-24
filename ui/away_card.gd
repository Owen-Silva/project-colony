extends PanelContainer
## "While you were away" (v0.3.1 away 5): one card on his return, from the book the sim kept (sim/away_book.gd), plus what
## waits for him now (offers, letters). Up until he closes it (the button or Esc), for one game day at most.
## survival_hud owns it and calls refresh() with the rest of the HUD.

const Defs = preload("res://sim/defs.gd")
const Book = preload("res://sim/away_book.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Contract = preload("res://ui/contract.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const CivWords = preload("res://ui/diplo/civ_words.gd")

const EVERY := 30                      # ticks between two looks at what waits

static var _closed := {}               # the reports he closed: "seed:pid:t1"

var lines: Label
var scroll: ScrollContainer            # the lines scroll where the window is too low for them all
var close_btn: Button
var _key := ""
var _next := -1

func _init() -> void:
	name = "AwayCard"
	theme_type_variation = &"GamePanel"
	visible = false
	var m := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 24)
	add_child(m)
	var v := VBoxContainer.new()
	GameTheme.set_sep(v, 6)
	m.add_child(v)
	var t := _label(v, 2)
	t.text = "While you were away"
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	scroll = ScrollContainer.new()
	scroll.name = "Lines"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	lines = _label(scroll, 1)
	lines.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	close_btn = Button.new()
	close_btn.name = "Close"
	close_btn.text = "Close"
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.theme_type_variation = &"GameButton"
	close_btn.pressed.connect(close)
	v.add_child(close_btn)

static func _label(parent: Node, k: int) -> Label:
	var l := Label.new()
	GameTheme.set_font(l, k)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

## Shows, updates or hides the card. `blocked` = another card has the middle of the screen.
func refresh(sim, blocked: bool) -> void:
	if not ("players" in sim):            # a test's stand-in
		visible = false
		return
	var me: int = Contract.me(sim)
	var b: Dictionary = sim.players[me].away
	if blocked or not Book.fresh(b, sim.tick):
		visible = false
		return
	var key := "%d:%d:%d" % [sim.seed, me, int(b.t1)]
	if _closed.has(key):
		visible = false
		return
	if key != _key or not visible or sim.tick >= _next or sim.tick < _next - EVERY:
		_key = key
		_next = sim.tick + EVERY
		var said := text(sim, me)
		if lines.text != said or not visible:
			lines.text = said
			scroll.custom_minimum_size = Vector2.ZERO     # measured and put in the middle again
	_fit()
	visible = true

## As tall as its lines, or as the window lets it be: then they scroll, and Close stays on the screen.
func _fit() -> void:
	var want := lines.get_combined_minimum_size()
	var around := get_combined_minimum_size().y - scroll.get_combined_minimum_size().y
	var tall := clampf(floorf(get_parent_area_size().y - around - GameTheme.px(4)), GameTheme.px(20), want.y)
	var bar := scroll.get_v_scroll_bar().get_combined_minimum_size().x + GameTheme.px(2) if tall < want.y else 0.0
	var fit := Vector2(want.x + bar, tall)
	if fit == scroll.custom_minimum_size:
		return
	scroll.custom_minimum_size = fit
	set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BOTH

## True if it was up (so Esc stops there).
func close() -> bool:
	if not visible:
		return false
	_closed[_key] = true
	visible = false
	return true

## Offers that wait for his answer: his friends', peace and alliances, and the civilizations'.
static func offers(sim, me: int) -> int:
	var n: int = sim.deals.incoming(me).size() if sim.deals != null else 0
	for p in sim.players.size():
		if p != me:
			for row in PlayersPanel.pact_view(sim, me, p).get("buttons", []):
				if String(row[1]) == "accept":
					n += 1
	return n + CivWords.waiting(sim, me)

static func text(sim, me: int) -> String:
	var b: Dictionary = sim.players[me].away
	var days: int = (int(b.t1) - int(b.t0)) / Defs.DAY_TICKS
	var out := PackedStringArray(["Less than a day passed." if days == 0 else ("1 day passed." if days == 1 else "%d days passed." % days)])
	var dead := 0
	var by := PackedStringArray()
	var causes: Array = b.died.keys()
	causes.sort()
	for cause in causes:
		dead += int(b.died[cause])
		by.append("%s %d" % [cause, int(b.died[cause])])
	var c = sim.players[me].colony
	for row in [["Born", int(b.born)], ["Died", dead], ["Moved in", int(b.came)], ["Buildings finished", int(b.built)],
			["Research finished", int(b.tech)], ["Buildings lost", int(b.get("lost", 0))], ["Walls broken", int(b.get("walls", 0))],
			["Outposts lost", int(b.get("posts", 0))], ["Goods lost", int(b.get("goods", 0))]]:
		if int(row[1]) > 0:
			out.append("%s: %d" % row)
			if row[0] == "Died":
				for i in range(0, by.size(), 2):      # two causes a line: the card stays narrow
					out.append("   " + ", ".join(by.slice(i, i + 2)))
	if out.size() == 1:
		out.append("Your town is as you left it.")
	if int(b.get("rest", 0)) >= Defs.DAY_TICKS:
		out.append("Nobody grew older while you were away.")
	var ways := offers(sim, me)
	if ways > 0:
		out.append("Offers waiting for you: %d" % ways)
	var mail: int = sim.letters.unread(me) if sim.letters != null else 0
	if mail > 0:
		out.append("Letters to read: %d" % mail)
	if dead > 0 and c != null and c.cit_host != null:
		out.append("The town log on the People screen names the dead.")
	return "\n".join(out)

extends RefCounted
## civs-b2: the plain words and small art both halves of the Diplomacy desk share (the thread and the deal form).
## Reads the sim only.

const Commands = preload("res://sim/commands.gd")
const Deals = preload("res://sim/deals.gd")
const Defs = preload("res://sim/defs.gd")
const Letters = preload("res://sim/letters.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")
const Inventory = preload("res://ui/inventory.gd")
const Contract = preload("res://ui/contract.gd")

const ICON_ART := Vector2(12, 12)

## sim.deals, or an empty one before the first deal of a world (its refusals are the same).
static func engine(sim):
	var dl = sim.get("deals") if sim != null else null
	return dl if dl != null else Deals.new()

## The name the sim uses in its refusals (its own "another player" for a blank one).
static func sim_name(sim, pid: int) -> String:
	return Letters.who(sim.players[pid]) if LettersView.player_ok(sim, pid) else "another player"

static func goods(res: int, n: int) -> String:
	return Contract.amount(n, res)

## "10 stone and a copy of your map" / "nothing". map_words "" = no map.
static func gives(res: int, n: int, map_words: String) -> String:
	var a: Array = []
	if res >= 0 and n > 0:
		a.append(goods(res, n))
	if map_words != "":
		a.append(map_words)
	return " and ".join(a) if not a.is_empty() else "nothing"

static func have(sim, pid: int, res: int) -> int:
	if res < 0 or not LettersView.player_ok(sim, pid) or sim.players[pid].colony == null:
		return 0
	return Letters.gift_free(sim.players[pid].colony, res)

static func icon(parent: Control, res: int) -> void:
	var t := TextureRect.new()
	t.texture = Inventory.good_icon(res)
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	t.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	GameTheme.set_min(t, ICON_ART)
	parent.add_child(t)

## A label with a line drawn through it: the old amount of a counter-offer.
static func struck(parent: Control, text: String) -> Label:
	var l := EUI.note(parent, text)
	l.set_meta(&"struck", true)
	l.draw.connect(func():
		var y := roundf(l.size.y * 0.5)
		l.draw_line(Vector2(0, y), Vector2(l.size.x, y), EUI.BAD, maxf(1.0, GameTheme.px(1))))
	return l

## A label that wraps in `art_w` art px.
static func wrap(parent: Control, text: String, art_w: float) -> Label:
	var l := EUI.label(parent, text)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	GameTheme.set_min(l, Vector2(art_w, 0))
	return l

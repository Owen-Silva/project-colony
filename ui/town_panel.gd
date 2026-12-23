extends CanvasLayer
## A town you took (lane war-l6), two cards at one place on the left of the screen (ui/map_overlays.gd owns this):
##  - the PAPER, by itself when a town falls to me: loot and leave, or keep it, and what each costs in trust. Closed with
##    "Decide later" it comes back with a click on the town or from Army > Raids.
##  - the TOWN panel, on a click on a town somebody holds: its people, their mood, my soldiers, the tax, giving it back.
##    Another player's town says whose it is and that nobody can take it from him.
## Reads sim/civs/held_towns.gd; every button is a command. Looking never changes the world.

signal command(cmd: Dictionary)

const Defs = preload("res://sim/defs.gd")
const CivGen = preload("res://sim/civs/civ_gen.gd")
const Commands = preload("res://sim/commands.gd")
const HT = preload("res://sim/civs/held_towns.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const Contract = preload("res://ui/contract.gd")
const MeView = preload("res://game/me_view.gd")
const FireConfirm = preload("res://ui/fire_confirm.gd")

const REFRESH_S := 0.25
const W := 186.0                     # art px of text
const W_PAPER := 292.0               # the paper: so wide that the longest one (a capital) is clear of the HUD
const TOP := 46                      # art px the cards of the HUD take above ...
const BOTTOM := 104                  # ... and the squads, health and hot bar below
const WARN := EUI.BAD                # ink on parchment
const GOOD := EUI.GOOD
const DIM := GameTheme.TEXT_MUTED
const UNEASY := Color("8a5200")
const TAX_NAMES := ["None", "Light", "Full"]
const T_LOOT := "Loot and leave"
const T_KEEP := "Keep the town"

var sim = null
var me := 0
var sid := -1                        # the town the open card is about
var paper := false                   # the open card is the paper
var root: Control
var card: PanelContainer
var title: Label
var body: VBoxContainer
var later := {}                      # sid -> until of a paper I put away
var _next := 0.0
var _last := ""
var _settle := 0                     # frames in which the card is laid out again (its words know their height after one)
var _live: Dictionary = {}           # name -> the control that follows without a rebuild

func _init() -> void:
	layer = 7   # over the squads and the red lines of the HUD (6), under the full screens (8)
	name = "TownPanel"
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	var scaler := GameTheme.apply(root)
	if scaler != null and scaler.has_signal("rescaled"):
		scaler.rescaled.connect(func(_s): _layout())
	card = PanelContainer.new()
	card.name = "TownCard"
	card.theme_type_variation = &"GamePanel"
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(card)
	var col := VBoxContainer.new()
	GameTheme.set_sep(col, 3)
	card.add_child(col)
	title = _label(col, "TownTitle", "")
	title.theme_type_variation = &"PanelTitle"
	body = VBoxContainer.new()
	GameTheme.set_sep(body, 2)
	col.add_child(body)
	card.visible = false

func setup(p_sim, p_me: int) -> void:
	sim = p_sim
	me = p_me
	later = {}
	close()

# --- Opening -----------------------------------------------------------------------------------

func _towns():
	return sim.get("held_towns") if sim != null else null

## The card of one town: the paper while its choice is mine, else the panel of a held town. False = nothing to show.
func open(p_sid: int) -> bool:
	var h = _towns()
	if h == null:
		return false
	var ask: bool = h.asks.has(p_sid) and int(h.asks[p_sid].pid) == me
	if not ask and not h.rows.has(p_sid):
		return false
	sid = p_sid
	paper = ask
	if ask:
		later.erase(p_sid)
	_last = ""
	card.visible = true
	_refresh()
	return true

## The town with a house on this tile (the world) that has a card for me, or -1.
func town_at(tile: Vector2i) -> int:
	var h = _towns()
	if h == null or not h.has_state() or sim.civs == null:
		return -1
	var ids: Array = h.rows.keys() + h.asks_of(me).filter(func(s): return not h.rows.has(s))
	for s: int in ids:
		var c: Dictionary = sim.civs.sets[s]
		if absi(Defs.wrap_dx(tile.x, int(c.x))) > int(c.r) + CivGen.CELL_BUILD.x or absi(tile.y - int(c.y)) > int(c.r) + CivGen.CELL_BUILD.y:
			continue
		for b in sim.civs.layout(s).buildings:
			var dx := posmod(tile.x - int(b[1]), Defs.WORLD_W)
			var dy := tile.y - int(b[2])
			if dx < CivGen.CELL_BUILD.x and dy >= 0 and dy < CivGen.CELL_BUILD.y:
				return s
	return -1

## A town somebody took, or is choosing about.
func any() -> bool:
	var h = _towns()
	return h != null and h.has_state()

func has_card(p_sid: int) -> bool:
	var h = _towns()
	return h != null and (h.rows.has(p_sid) or (h.asks.has(p_sid) and int(h.asks[p_sid].pid) == me))

func close() -> void:
	sid = -1
	paper = false
	_last = ""
	if card != null:
		card.visible = false

func is_open() -> bool:
	return card != null and card.visible

## Put away by me: the paper does not come back by itself.
func dismiss() -> void:
	var h = _towns()
	if paper and h != null and h.asks.has(sid):
		later[sid] = int(h.asks[sid].until)
	close()

# --- Following the sim ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	if _settle > 0:
		_settle -= 1
		_place()
	_next -= delta
	if _next > 0.0 or sim == null:
		return
	_next = REFRESH_S
	var h = _towns()
	if h == null:
		return
	if not is_open() and not h.asks.is_empty():
		for s: int in h.asks_of(me):
			if int(later.get(s, -1)) != int(h.asks[s].until):
				open(s)
				break
	if is_open():
		if not has_card(sid) or paper != (h.asks.has(sid) and int(h.asks[sid].pid) == me):
			var again := sid
			close()
			if h.rows.has(again):   # kept: the paper turns into the town's panel
				open(again)
			return
		_refresh()

func _refresh() -> void:
	var f := paper_info(sim, me, sid) if paper else panel_info(sim, me, sid)
	var key := str([paper, sid, f.key])
	if key != _last:
		_last = key
		for c in body.get_children():
			body.remove_child(c)
			c.queue_free()
		_live = {}
		if paper:
			_build_paper(f)
		else:
			_build_panel(f)
		GameTheme.rescale_tree(card)
		_layout()
	if _live.has("Left"):
		_live.Left.text = f.left_text

func _layout() -> void:
	if card == null:
		return
	_settle = 3
	_place()

## At the left, in the middle of what the HUD leaves free.
func _place() -> void:
	var k := GameTheme.ui_scale
	card.reset_size()
	var room := root.size.y - (TOP + BOTTOM) * k
	card.position = Vector2(6 * k, maxf(TOP * k, TOP * k + roundf((room - card.size.y) * 0.5)))

# --- The paper -----------------------------------------------------------------------------------

## What the paper says. key = rebuild when it changes; the clock follows by itself.
static func paper_info(s, pid: int, p_sid: int) -> Dictionary:
	var h = s.held_towns
	var a: Dictionary = h.asks[p_sid]
	var cid := int(a.civ)
	var pre: Dictionary = h.preview(p_sid, s)
	var left := maxi(0, int(a.until) - int(s.tick)) / 30
	var out := {"town": String(s.civs.sets[p_sid].name), "civ": cid, "civ_name": Contract.civ_title(s, cid, MeView.trade(s, pid)), "people": int(pre.people), "need": int(pre.need),
		"cap": bool(pre.cap), "villages": int(pre.villages), "stay": int(pre.left), "loot": int(a.loot) != 0, "why": h.keep_refusal(s, pid, p_sid),
		"loot_cost": HT.word_cost(s, pid, cid, -HT.LOOT_HIT if int(a.loot) != 0 else 0), "keep_cost": HT.word_cost(s, pid, cid, -h.keep_hit(p_sid)),
		"left_text": "Choose within %d:%02d, or %s." % [left / 60, left % 60, "you leave with the loot" if int(a.loot) != 0 else "the town goes back to its people"]}
	out.key = [out.people, out.need, out.cap, out.villages, out.stay, out.loot, out.why, out.loot_cost, out.keep_cost]
	return out

## "Aru's trust in you: 10 to -10. 3 other peoples trust you less, by up to 5."
static func cost_text(f: Dictionary, cost: Array) -> String:
	var own := ""
	var others := 0
	var most := 0
	for e in cost:
		if int(e[1]) == int(e[2]):
			continue
		if int(e[0]) == int(f.civ):
			own = "%s's trust in you: %d to %d." % [f.civ_name, int(e[1]), int(e[2])]
		else:
			others += 1
			most = maxi(most, int(e[1]) - int(e[2]))
	var out := own
	if others > 0:
		out += "%s%s trust%s you less, by up to %d." % [" " if out != "" else "", "One other people" if others == 1 else "%d other peoples" % others,
			"s" if others == 1 else "", most]
	return out if out != "" else "It costs you no trust."

func _build_paper(f: Dictionary) -> void:
	title.text = "You took %s" % f.town
	_live.Left = _wrap(body, "Left", f.left_text)
	_gap()
	_wrap(body, "LootHead", T_LOOT, GOOD)
	_wrap(body, "LootText", "Your soldiers carry the loot home. The town stays with its people. Once loot reaches home, you have chosen to leave." if f.loot else "There is nothing to carry home. The town stays with its people.")
	_wrap(body, "LootCost", cost_text(f, f.loot_cost), DIM)
	_gap()
	_wrap(body, "KeepHead", T_KEEP, GOOD)
	var gives := "%d people pay you tax every day." % f.people
	if f.cap and f.stay > 0:
		gives += " This is the capital%s. %s lives on in %s, because another player is there." % ["" if f.villages == 0 else (", and one other town is yours too" if f.villages == 1
			else ", and %d other towns are yours too" % f.villages), f.civ_name, "one town" if f.stay == 1 else "%d towns" % f.stay]
	elif f.cap:
		gives += " This is the capital: %s ends%s." % [f.civ_name, "" if f.villages == 0 else (", and its other town is yours too" if f.villages == 1
			else ", and its %d other towns are yours too" % f.villages)]
	_wrap(body, "KeepText", gives)
	_wrap(body, "KeepNeed", "Leave %d soldier%s there, or the people rise against you.%s" % [f.need, "" if f.need == 1 else "s",
		"" if f.cap else " %s may come to take it back." % f.civ_name])
	_wrap(body, "KeepCost", cost_text(f, f.keep_cost), DIM)
	if f.why != "":
		_wrap(body, "KeepWhy", f.why, WARN)
	_gap()
	var row := _row(body)
	_button(row, T_LOOT, "TownLoot", func(): _send("loot"))
	var k := _button(row, T_KEEP, "TownKeep", func(): _send("keep"))
	k.disabled = f.why != ""
	k.tooltip_text = f.why
	_button(row, "Decide later", "TownLater", dismiss)

# --- The town's panel ------------------------------------------------------------------------------

static func panel_info(s, pid: int, p_sid: int) -> Dictionary:
	var out: Dictionary = s.held_towns.info(s, p_sid)
	out.mine = int(out.pid) == pid
	out.civ_name = Contract.civ_title(s, int(s.held_towns.rows[p_sid].civ), MeView.trade(s, pid))
	out.gain = HT.BACK_GAIN if s.civs.life.alive(int(s.held_towns.rows[p_sid].civ)) else 0
	out.key = [out.pid, out.people, out.unrest, out.men, out.need, out.tax, out.last, out.due, out.hungry, out.warn, out.rise, out.again, out.gain]
	return out

## "12 food, 4 cloth" from [resource, n, ...].
static func goods_text(l: Array) -> String:
	var out := PackedStringArray()
	for i in range(0, l.size(), 2):
		if int(l[i + 1]) > 0:
			out.append(Contract.amount(int(l[i + 1]), int(l[i])))
	return ", ".join(out)

static func unrest_color(v: int) -> Color:
	return GOOD if v < HT.UNREST_CALM else (UNEASY if v < 800 else WARN)

func _build_panel(f: Dictionary) -> void:
	title.text = f.town
	if not f.mine:
		_wrap(body, "TownWhose", "%s holds this town. %d people live here." % [f.owner, f.people])
		_wrap(body, "TownWhy", "You can't take a town that another player holds.", DIM)
		_button(_row(body), "Close", "TownClose", close)
		return
	_wrap(body, "TownWhose", "Your town. %d people, once of %s." % [f.people, f.civ_name])
	var mood := _row(body)
	_label(mood, "TownMood", "Mood: %s" % f.word, unrest_color(f.unrest)).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var bar := EUI.bar(mood, 70)
	bar.name = "TownUnrest"
	bar.max_value = HT.UNREST_MAX
	bar.value = f.unrest
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var fill := StyleBoxFlat.new()   # (the theme's own fill is one colour, and tinted it is too dark to read)
	fill.bg_color = unrest_color(f.unrest).lightened(0.3)
	fill.border_color = GameTheme.INK
	fill.set_border_width_all(int(GameTheme.px(1)))
	bar.add_theme_stylebox_override(&"fill", fill)
	bar.tooltip_text = "How close the people are to a rising: %d of %d" % [f.unrest, HT.UNREST_MAX]
	if f.rise:
		_wrap(body, "TownNews", "The people are fighting you! Win, or the town is lost.", WARN)
	elif f.again:
		_wrap(body, "TownNews", "They will rise again in less than a quarter of a day. Send soldiers now.", WARN)
	elif f.warn:
		_wrap(body, "TownNews", "They will rise in less than a day.", WARN)
	elif f.hungry:
		_wrap(body, "TownNews", "They have nothing to eat.", WARN)
	var short: bool = f.men < f.need
	_wrap(body, "TownMen", "Soldiers there: %d. Needed: %d.%s" % [f.men, f.need, " Send %d more." % (f.need - f.men) if short else ""], WARN if short else GOOD)
	var tax := _row(body)
	_label(tax, "TownTax", "Tax")
	for i in TAX_NAMES.size():
		var b := _button(tax, TAX_NAMES[i], "Tax%d" % i, func(): _send("tax", i))
		b.toggle_mode = true
		b.set_pressed_no_signal(i == f.tax)
		b.tooltip_text = ["They pay nothing, and calm down faster", "A tenth of what they make", "A quarter of what they make"][i]
	var got := goods_text(f.last)
	_wrap(body, "TownPaid", "Last tax: %s." % got if got != "" else "No tax came in yet.", DIM)
	var due := goods_text(f.due)
	if due != "":
		_wrap(body, "TownDue", "Waiting for room in your storage: %s." % due, WARN)
	_gap()
	var row := _row(body)
	var back := _button(row, "Give back", "TownBack", Callable())
	back.pressed.connect(func():
		if FireConfirm.press(back, "Sure? Click again"):
			_send("back"))
	back.disabled = f.rise or f.again
	back.tooltip_text = "Not while they fight you" if f.rise else "Not before they have fought you" if f.again else ("%s gets the town back and trusts you %d more" % [f.civ_name, f.gain] if f.gain > 0
		else "%s starts again with this town" % f.civ_name)
	_button(row, "Close", "TownClose", close)

func _send(op: String, v := 0) -> void:
	if sim != null and sid >= 0:
		command.emit(Commands.held_town(int(sim.tick), op, sid, v))
	_last = ""

# --- Small parts ---------------------------------------------------------------------------------

func _label(parent: Node, nm: String, text: String, color = null) -> Label:
	var l := Label.new()
	l.name = nm
	l.text = text
	GameTheme.set_font(l, 1)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if color != null:
		l.add_theme_color_override(&"font_color", color)
	parent.add_child(l)
	return l

func _wrap(parent: Node, nm: String, text: String, color = null) -> Label:
	var l := _label(parent, nm, text, color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_min(l, Vector2(W_PAPER if paper else W, 0))
	return l

func _row(parent: Node) -> HBoxContainer:
	var h := HBoxContainer.new()
	GameTheme.set_sep(h, 3)
	parent.add_child(h)
	return h

func _gap() -> void:
	var c := Control.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(c, Vector2(0, 2))
	body.add_child(c)

func _button(parent: Node, text: String, nm: String, f: Callable) -> Button:
	var b := Button.new()
	b.name = nm
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = &"GameButton"
	GameTheme.set_font(b, 1)
	if f.is_valid():
		b.pressed.connect(f)
	parent.add_child(b)
	return b

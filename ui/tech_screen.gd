extends CanvasLayer
## Tech tree screen (stage 3). The research tree laid out from Tech.NODES (col = depth, row = lane;
## empty rows/cols are squeezed out), one carved-wood card per node:
##   name, cost ("40 pts" / "12 / 40" / "Done" / "Locked"), the building or effect icon, a thin
##   progress bar while banked points exist, a "#n" badge when queued; brass ring = researching.
## Wires between cards follow `req` (brass once the prereq is done). Hover a card: its description,
## prereqs and unlocks show in the strip under the tree (and as the card's tooltip).
## Click: research it now (an available node), or queue it with its missing prereqs (a locked one).
## Shift-click: queue it, or take it out of the queue. Buttons: stop research, clear the queue.
## Visual only: it never touches the sim; every action is a Command dict (sim/commands.gd) sent
## through `command` (main enqueues it, same as the storage screen). Part B wiring:
##   tech_screen = preload("res://ui/tech_screen.gd").new(); add_child(tech_screen)
##   tech_screen.command.connect(_enqueue_ui_command); tech_screen.open(sim) / close() / refresh(sim)
## Laid out on the 640x360 art-px HUD canvas (GameTheme: 1280x720 = 2x, 1920x1080 = 3x).

signal command(cmd: Dictionary)
signal closed

const Tech = preload("res://sim/tech.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Inventory = preload("res://ui/inventory.gd")
const P = preload("res://game/art/palette.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const Charter = preload("res://sim/charter.gd")   # lane th-text: the Civics text in a citizens world
const Contract = preload("res://ui/contract.gd")   # lane mp-ui-s1b: MY colony / trade / hero (player 0 in single player)

enum State { LOCKED, AVAILABLE, RESEARCHING, DONE }

const CARD := Vector2(108, 36)       # art px per node card
const GAP := Vector2(14, 6)          # art px between cards (wires run in the column gaps)
const PAD := Vector2(7, 3)           # card content inset (at 8 "Automatic weapons" lost its last letter at 1920x1080)
const FIT_MARGIN := 1                # art px kept clear above and below the panel (1: the whole tree still fits 1366x768)
const MIN_TREE := 60                 # art px of card tree the scroll keeps on a very short screen
const BAR_ROOM := 2                  # art px between the last card column and the tree's scrollbar (QA sb2560 05)
## v0.2.1: card columns shown at once (the v0.2.0 tree's 5, so the panel keeps its size and fits the 640x360 HUD);
## a wider tree (12 columns with the modern military nodes) scrolls sideways.
const VIEW_COLS := 5
const NEXT_SHOWN := 3                # fs-tech: queued names the status line spells out before "+N more"
## qa-fun #8: what each multi-card branch is for, from what its cards unlock (Tech.NODES kinds / effects / rules):
## mining -> mines, smelters, coal generators, poles, machine shops, wind turbines, faster tools / mines / smelters;
## work_orders -> work orders, logistics (haulers restock), big storage, the Town Hall (civics).
const BRANCH := {
	"mining": "Industry branch: ore, iron, power and machine parts.",
	"work_orders": "Town branch: work orders, haulers, storage and the Town Hall.",
}
## Card icon for nodes that unlock no building (effect / rule nodes): an existing atlas icon.
const NODE_ICON := {
	"work_orders": "icon/storage", "logistics": "icon/crate", "roads": "icon/cut stone",
	"better_tools": "icon/woodcutter", "deep_mining": "icon/iron ore", "blast_furnace": "icon/iron",
	"long_wires": "icon/power_pole", "maintenance": "icon/parts", "big_storage": "icon/warehouse",
}

var root: Control
var panel: PanelContainer
var title: Label
var status: Label
var detail: Label
var tree: Control                    # holds `wires` (drawn) + the card grid
var tree_scroll: ScrollContainer     # the tree's viewport: the whole tree when it fits above the menu bar, else it scrolls
var wires: Control
var grid: GridContainer
var stop_btn: Button
var clear_btn: Button
var cards := {}                      # node id -> Button
var parts := {}                      # node id -> {"name": Label, "cost": Label, "icon": TextureRect, "badge": Label, "bar": ProgressBar}
var layout := {}                     # node id -> Vector2i (squeezed col, row)
var grid_size := Vector2i.ZERO
var hovered := ""
var _sim = null
var _cit_on := false                 # lane th-text: the shown sim is a citizens world (Civics' text follows it)
var _open := false
var _drawn := {}                     # node id -> State last styled (theme overrides + wires change only with it)
var _fit_key := ""                   # viewport + panel heights the tree scroll was last fitted for
# fs-fix-ui 13: the default is tech.nodes() with jobs off, so it holds TRANSPORT_NODES (Boatbuilding, Seafaring,
# Aviation): the grid was built from Tech.NODES alone and only rebuilt when jobs switched on, so those cards never showed.
# play-fix: NAVY_NODES too, or a world without jobs could not research warships and warplanes.
var _nodes: Array = Tech.NODES + Tech.TRANSPORT_NODES + Tech.NAVY_NODES   # lane v021-J4: the shown sim's tech.nodes() (+ jobs nodes when on)
var _jobs := false                   # lane v021-J4: those nodes are in the grid
var _hbar_h := 0.0                   # screen px the sideways scrollbar takes under the cards (0 when the tree fits)
var _pad: Control                    # fs-tech: empty strip under the tree scroll (the rest of a part row, see _fit)
var _cards_h := 0.0                  # fs-tech: screen px of the card rows alone (the tree's min height adds the h-bar room)

func _init() -> void:
	layer = 8
	_compute_layout()
	root = Control.new()
	root.name = "TechRoot"
	var scaler := GameTheme.apply(root)
	scaler.rescaled.connect(func(_s):
		_rescale()
		_fit())
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(root)
	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.03, 0.06, 0.5)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(center)
	panel = PanelContainer.new()
	panel.name = "TechPanel"
	panel.theme_type_variation = &"GamePanel"
	center.add_child(panel)
	var col := VBoxContainer.new()
	GameTheme.set_sep(col, 4)
	panel.add_child(col)

	var top := HBoxContainer.new()
	col.add_child(top)
	title = Label.new()
	title.text = "Research"
	title.theme_type_variation = &"PanelTitle"
	top.add_child(title)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(gap)
	var esc := _label(top, "Esc to close")
	esc.modulate = Color(1, 1, 1, 0.7)
	status = _label(col, "")
	status.name = "Status"
	# fs-tech: a long queue never widens the panel (it pushed Stop / Clear queue and the cards off a 1280 screen):
	# the line names at most NEXT_SHOWN queued cards (+N more, full list in the tooltip) and clips with an ellipsis.
	status.clip_text = true
	status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	status.mouse_filter = Control.MOUSE_FILTER_PASS   # the full-queue tooltip shows on hover

	tree_scroll = ScrollContainer.new()     # QA V-1: the tree scrolls instead of pushing the panel over the menu bar
	tree_scroll.name = "TreeScroll"
	tree_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO   # v0.2.1: wider than VIEW_COLS columns
	tree_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	tree_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	# fs-tech: the scroll and a pad under it share one VBox (no separator between them): when the tree scrolls, _fit trims
	# the view to whole card rows and the pad keeps the panel its full height
	var tree_box := VBoxContainer.new()
	tree_box.name = "TreeBox"
	tree_box.add_theme_constant_override(&"separation", 0)
	col.add_child(tree_box)
	tree_box.add_child(tree_scroll)
	_pad = Control.new()
	_pad.name = "TreePad"
	_pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tree_box.add_child(_pad)
	tree = Control.new()
	tree.name = "Tree"
	tree.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tree_scroll.add_child(tree)
	wires = Control.new()
	wires.name = "Wires"
	wires.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wires.draw.connect(_draw_wires)
	tree.add_child(wires)
	grid = GridContainer.new()
	grid.name = "Grid"
	grid.columns = grid_size.x
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tree.add_child(grid)
	_fill_grid()

	detail = _label(col, "")
	detail.name = "Detail"
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_min(detail, Vector2(0, 18))
	var bottom := HBoxContainer.new()
	GameTheme.set_sep(bottom, 4)
	col.add_child(bottom)
	var hint := _label(bottom, "Click: research   Shift-click: queue / unqueue")
	hint.modulate = Color(1, 1, 1, 0.75)
	var gap2 := Control.new()
	gap2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(gap2)
	stop_btn = _button(bottom, "Stop")
	stop_btn.name = "Stop"
	stop_btn.pressed.connect(stop_research)
	clear_btn = _button(bottom, "Clear queue")
	clear_btn.name = "ClearQueue"
	clear_btn.pressed.connect(clear_queue)
	_rescale()
	root.visible = false

func _ready() -> void:
	get_viewport().size_changed.connect(_fit)
	_fit()

# --- Pure helpers (tests use these) -----------------------------------------------------------------

## The card grid from `layout`: a card per node, an empty cell elsewhere.
func _fill_grid() -> void:
	grid.columns = grid_size.x
	var at := {}
	for id in layout:
		at[layout[id]] = id
	for r in grid_size.y:
		for c in grid_size.x:
			var id: String = at.get(Vector2i(c, r), "")
			if id == "":
				var hole := Control.new()
				hole.mouse_filter = Control.MOUSE_FILTER_IGNORE
				GameTheme.set_min(hole, CARD)
				grid.add_child(hole)
			else:
				grid.add_child(_make_card(id))

## Lane v021-J4: the shown sim's node list changed (jobs on: Writing, Medicine and Higher learning join row 6;
## tech.nodes()): the grid is rebuilt from it. Rare (a world switch, or the jobs system switching on).
func _rebuild(nodes: Array) -> void:
	_nodes = nodes
	for ch in grid.get_children():
		grid.remove_child(ch)
		ch.queue_free()
	cards.clear()
	parts.clear()
	_drawn.clear()
	_compute_layout()
	_fill_grid()
	_rescale()
	_cit_on = not _cit_on                # re-apply the card tooltips below

## Squeezed grid position per node: Tech.NODES (or `nodes`: tech.nodes()) col/row with empty columns and rows removed.
static func compute_layout(nodes: Array = Tech.NODES) -> Dictionary:
	var cols := {}
	var rows := {}
	for n in nodes:
		cols[int(n.col)] = true
		rows[int(n.row)] = true
	var ck := cols.keys()
	ck.sort()
	var rk := rows.keys()
	rk.sort()
	var out := {}
	for n in nodes:
		out[String(n.id)] = Vector2i(ck.find(int(n.col)), rk.find(int(n.row)))
	return out

static func node_state(tech, id: String) -> int:
	if tech.unlocked(id):
		return State.DONE
	if tech.current == id:
		return State.RESEARCHING
	if tech.available(id):
		return State.AVAILABLE
	return State.LOCKED

## The command a click on node `id` sends ({} = none): click = research now (available) or queue
## with its prereqs (locked); shift = queue / unqueue. Done nodes and the current one do nothing.
static func click_command(tech, tick: int, id: String, shift: bool) -> Dictionary:
	var st := node_state(tech, id)
	if st == State.DONE:
		return {}
	if shift:
		if tech.queue.has(id):
			return Commands.research_queue(tick, id, "remove")
		if st == State.RESEARCHING:
			return {}
		return Commands.research_queue(tick, id, "add")
	if st == State.AVAILABLE:
		return Commands.research_set(tick, id)
	if st == State.LOCKED:
		return Commands.research_queue(tick, id, "add")
	return {}

## fs-tech: the status line's queue part: "Next: A, B, C +6 more" (at most NEXT_SHOWN names; "" when the queue is empty).
static func next_text(tech) -> String:
	if tech.queue.is_empty():
		return ""
	var qn: Array = []
	for i in mini(NEXT_SHOWN, tech.queue.size()):
		qn.append(tech.name_of(tech.queue[i]))
	var s := "Next: " + ", ".join(qn)
	if tech.queue.size() > NEXT_SHOWN:
		s += " +%d more" % (tech.queue.size() - NEXT_SHOWN)
	return s

## The whole queue, in order, for the status line's tooltip ("" when empty).
static func full_queue_text(tech) -> String:
	if tech.queue.is_empty():
		return ""
	var qn: Array = []
	for i in tech.queue.size():
		qn.append("%d. %s" % [i + 1, tech.name_of(tech.queue[i])])
	return "Research queue:\n" + "\n".join(qn)

## "12 / 40" style cost line for a card.
static func cost_text(tech, id: String) -> String:
	match node_state(tech, id):
		State.DONE:
			return "Done"
		State.RESEARCHING:
			return "%d / %d" % [tech.progress(id), tech.cost(id)]
	if tech.progress(id) > 0:
		return "%d / %d" % [tech.progress(id), tech.cost(id)]
	return "%d pts" % tech.cost(id)

## The hover text: name, cost, description, prereqs, unlocks. `citizens`: a citizens world (Charter.tech_desc).
static func describe(tech, id: String, citizens := false) -> String:
	var n: Dictionary = tech.node(id)
	var s := "%s (%d pts): %s" % [n.name, int(n.cost), Charter.tech_desc(id, String(n.desc), citizens)]
	if BRANCH.has(id):
		s += "  " + String(BRANCH[id])
	if not n.req.is_empty():
		var names: Array = []
		for r in n.req:
			names.append(tech.name_of(r))
		s += "  Needs: " + ", ".join(names) + "."
	var ks: Array = []
	for k in n.kinds:
		ks.append(String(Defs.bdef(k).get("name", k)))
	for k in Defs.BUILDINGS_OUTPOST:   # Owen 12-16: the Outpost row names its own tech (Logistics), no node lists it
		if String(Defs.BUILDINGS_OUTPOST[k].get("tech", "")) == id:
			ks.append(String(Defs.BUILDINGS_OUTPOST[k].name))
	if not ks.is_empty():
		s += "  Unlocks: " + ", ".join(ks) + "."
	return s

static func node_icon(id: String) -> String:
	var n: Dictionary = _node(id)
	if not n.kinds.is_empty():
		return "icon/" + String(n.kinds[0])
	return NODE_ICON.get(id, "")

## The card's icon texture: a code-drawn one for nodes without atlas art (lane qol-wp: Surveying), else the atlas.
static func node_tex(id: String) -> Texture2D:
	if id == "surveying":
		return survey_icon()
	return Inventory.art_tex(node_icon(id)) if node_icon(id) != "" else null

## Surveying (lane qol-wp): 16x16 pocket compass in our palette (ink rim, brass case, parchment face,
## red north needle, ink south needle, a brass ring on top). Built once.
static var _survey_tex: ImageTexture
const SURVEY_ICON := ["......####......", "......#BB#......", "....##bbbb##....", "...#BBBBBBBB#...",
	"..#BppppppppB#..", ".#Bpppprrppppb#.", ".#Bpppprrppppb#.", ".#Bppprrrrpppb#.", ".#Bppp#BB#pppb#.",
	".#Bpppkkkkpppb#.", "..#bpppkkpppb#..", "..#bpppkkpppb#..", "...#bbppppbb#...", "....##bbbb##....",
	"......####......", "................"]

static func survey_icon() -> ImageTexture:
	if _survey_tex != null:
		return _survey_tex
	var cols := {"#": P.INK, "b": P.BRASS[1], "B": P.BRASS[2], "p": P.PARCHMENT[3], "r": P.ROOF[2], "k": P.INK_SOFT}
	var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	for y in SURVEY_ICON.size():
		var row: String = SURVEY_ICON[y]
		for x in row.length():
			if cols.has(row[x]):
				img.set_pixel(x, y, cols[row[x]])
	_survey_tex = ImageTexture.create_from_image(img)
	return _survey_tex

static func _index(id: String) -> int:
	for i in Tech.NODES.size():
		if Tech.NODES[i].id == id:
			return i
	return -1

## Lane v021-J4: node `id` from Tech.NODES, JOBS_NODES, TRANSPORT_NODES or NAVY_NODES ({} if none).
static func _node(id: String) -> Dictionary:
	var i := _index(id)
	if i >= 0:
		return Tech.NODES[i]
	for n in Tech.JOBS_NODES + Tech.TRANSPORT_NODES + Tech.NAVY_NODES:   # every list tech.nodes() can show
		if n.id == id:
			return n
	return {}

# --- Public API ---------------------------------------------------------------------------------------

func open(sim) -> void:
	_sim = sim
	_open = true
	root.visible = true
	_fit()
	refresh(sim)

func close() -> void:
	if not _open:
		return
	_open = false
	root.visible = false
	closed.emit()

func is_open() -> bool:
	return _open

## Card looks, cost lines, queue badges, the status and detail strips. Cheap: call every frame
## while open (main does that for the storage screen too).
func refresh(sim) -> void:
	_sim = sim
	if sim == null:
		return
	var col = Contract.colony(sim)
	var tech = col.tech
	var restyled := false
	var open_n := 0                      # cards the player can start now (the bright ones)
	var done_n := 0
	var jn := bool(tech.jobs_on)          # lane v021-J4: the jobs nodes come and go with the shown sim's jobs system
	if jn != _jobs:
		_jobs = jn
		_rebuild(tech.nodes())
	var on := Charter.citizens_world(col)
	if on != _cit_on:                    # lane th-text: citizens on/off for this sim changed: the card tooltips
		_cit_on = on
		for id in cards:
			(cards[id] as Button).tooltip_text = Charter.tech_desc(id, String(_node(id).desc), on)
	for id in cards:
		var st := node_state(tech, id)
		if st == State.AVAILABLE:
			open_n += 1
		elif st == State.DONE:
			done_n += 1
		var p: Dictionary = parts[id]
		(p.cost as Label).text = cost_text(tech, id)
		var qi: int = tech.queue.find(id)
		(p.badge as Label).text = "#%d" % (qi + 1) if qi >= 0 else ""
		var bar: ProgressBar = p.bar
		bar.max_value = tech.cost(id)
		bar.value = tech.progress(id)
		bar.visible = st != State.DONE and tech.progress(id) > 0 or st == State.RESEARCHING
		var card: Button = cards[id]
		card.button_pressed = st == State.RESEARCHING
		if int(_drawn.get(id, -1)) == st:
			continue                     # perf: a colour override re-themes the label (10 Hz refresh)
		_drawn[id] = st
		restyled = true
		# available = the plain carved card (the inviting one); done = calmer, green-tinted with a green
		# "Done"; locked = dark and faded; researching = pressed + the brass ring (drawn in _draw_wires)
		match st:
			State.DONE:
				card.self_modulate = Color(0.72, 0.86, 0.66)
				(p.name as Label).modulate = Color(1, 1, 1, 0.85)
				(p.cost as Label).add_theme_color_override(&"font_color", P.STAMINA[3])
			State.AVAILABLE, State.RESEARCHING:
				card.self_modulate = Color.WHITE
				(p.name as Label).modulate = Color.WHITE
				(p.cost as Label).add_theme_color_override(&"font_color", P.UI_TEXT_LIGHT)
			_:
				card.self_modulate = Color(0.55, 0.5, 0.6)
				(p.name as Label).modulate = Color(1, 1, 1, 0.65)
				(p.cost as Label).add_theme_color_override(&"font_color", P.UI_TEXT_LIGHT)
		(p.icon as TextureRect).modulate = Color(1, 1, 1, 0.55) if st == State.LOCKED else Color.WHITE
	var cur: String = tech.current
	var line: String
	if cur != "":
		line = "Researching: %s  %d / %d pts" % [tech.name_of(cur), tech.progress(cur), tech.cost(cur)]
	elif open_n > 0:                     # QA sb2560 05: only point at cards that can actually be started
		line = "Researching: nothing. Click a bright card to start (%d open)." % open_n
	elif done_n == cards.size():
		line = "Research complete: every card is done."
	else:
		line = "Researching: nothing. No card is open yet: each needs the cards wired before it."
	if not tech.queue.is_empty():
		line += "     " + next_text(tech)
	status.text = line
	var tip := full_queue_text(tech)
	if status.tooltip_text != tip:
		status.tooltip_text = tip
	var show := hovered if hovered != "" else cur
	detail.text = describe(tech, show, _cit_on) if show != "" else "Hover a card to read it. Research huts turn planks and cloth into points."
	stop_btn.disabled = cur == ""
	clear_btn.disabled = tech.queue.is_empty()
	var all_done: bool = done_n == cards.size()   # polish-1210b: nothing left to research or queue: no Stop / Clear
	stop_btn.visible = not all_done or cur != ""
	clear_btn.visible = not all_done or not tech.queue.is_empty()
	if restyled:                         # wires + the brass ring only change with a card's state
		wires.queue_redraw()
	_fit()                               # a longer hover text can make the panel taller

## QA V-1: keep the panel on screen above the menu bar at every size: the root stops at the bar's reserve
## (as GameMenuBar.fit_above), and the tree scroll gets the height the rest of the panel leaves (the whole tree when it
## fits). Cheap when nothing changed (refresh calls it).
func _fit() -> void:
	if root == null or not root.is_inside_tree():
		return
	var vp := root.get_viewport().get_visible_rect().size
	var k := float(GameTheme.scale_for(vp))
	var reserve := GameMenuBar.reserve_px(vp)
	# fs-tech: the sideways bar's room is part of the tree's own height (an empty strip under the last row), not extra
	# scroll height. Godot shows the side bar only when the tree is taller than the WHOLE scroll (the sideways bar's
	# height not counted), so a scroll between "cards" and "cards + bar" tall hid the side bar while the sideways bar
	# covered the bottom row (Boatbuilding / Seafaring, fs-rc HUD shots at 1280 and 1920). Now any scroll shorter than
	# cards + bar shows the side bar, and scrolled down the last row ends above the sideways bar.
	var room := 0.0
	if _hbar_h > 0.0:
		room = ceilf(maxf(_hbar_h, tree_scroll.get_h_scroll_bar().get_combined_minimum_size().y + BAR_ROOM * k))
	if tree.custom_minimum_size.y != _cards_h + room:
		tree.custom_minimum_size.y = _cards_h + room
	var want := tree.get_combined_minimum_size().y
	var other := panel.get_combined_minimum_size().y - tree_scroll.custom_minimum_size.y - _pad.custom_minimum_size.y
	var key := "%s|%d|%d" % [vp, int(want), int(other)]
	if key == _fit_key:
		return
	_fit_key = key
	root.offset_bottom = -reserve
	var avail := vp.y - reserve - 2.0 * FIT_MARGIN * k - other
	var h := floorf(clampf(avail, minf(want, MIN_TREE * k), want))
	var pad := 0.0
	if h < want:
		# fs-tech: the tree scrolls (1280x720 and 1920x1080: 6 rows, room for ~5): the view stops right under a whole
		# card row, so no row sits half under the sideways bar (only the next row's top 2 art px, behind the bar);
		# the pad under the scroll takes the rest, so the panel keeps its height
		var pitch := (CARD.y + GAP.y) * k
		var bar := maxf(0.0, room - BAR_ROOM * k)
		var rows := floorf((h - bar + GAP.y * k) / pitch)
		if rows >= 1.0 and rows < grid_size.y:
			var snapped := rows * pitch - GAP.y * k + bar
			pad = h - snapped
			h = snapped
	tree_scroll.custom_minimum_size.y = h
	_pad.custom_minimum_size.y = pad

## A click on a card (shift from the keyboard state); tests call it with an explicit shift.
func click_node(id: String, shift: bool) -> void:
	if _sim == null:
		return
	var cmd := click_command(Contract.colony(_sim).tech, int(_sim.tick), id, shift)
	if not cmd.is_empty():
		command.emit(cmd)

func stop_research() -> void:
	if _sim != null and Contract.colony(_sim).tech.current != "":
		command.emit(Commands.research_set(int(_sim.tick), ""))

func clear_queue() -> void:
	if _sim != null and not Contract.colony(_sim).tech.queue.is_empty():
		command.emit(Commands.research_queue(int(_sim.tick), "", "clear"))

var _since := 0.0

## Keeps itself current while open (10 Hz), so the caller only opens and closes it.
func _process(delta: float) -> void:
	if not _open:
		return
	_since += delta
	if _since >= 0.1:
		_since = 0.0
		refresh(_sim)

func _unhandled_key_input(e: InputEvent) -> void:
	if _open and e.is_pressed() and (e as InputEventKey).keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()

# --- Building ---------------------------------------------------------------------------------------

func _compute_layout() -> void:
	layout = compute_layout(_nodes)
	grid_size = Vector2i.ZERO
	for id in layout:
		grid_size = Vector2i(maxi(grid_size.x, layout[id].x + 1), maxi(grid_size.y, layout[id].y + 1))

func _make_card(id: String) -> Button:
	var n: Dictionary = _node(id)
	var b := Button.new()
	b.name = "Card_" + id
	b.theme_type_variation = &"GameButton"
	b.toggle_mode = true
	b.action_mode = BaseButton.ACTION_MODE_BUTTON_RELEASE
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = n.desc
	GameTheme.set_min(b, CARD)
	b.pressed.connect(func(): click_node(id, Input.is_key_pressed(KEY_SHIFT)))
	b.mouse_entered.connect(func():
		hovered = id
		refresh(_sim))
	b.mouse_exited.connect(func():
		if hovered == id:
			hovered = ""
			refresh(_sim))
	var box := VBoxContainer.new()
	box.name = "Box"
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(box)
	var name_l := _light(box, String(n.name))
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(row)
	var cost_l := _light(row, "")
	cost_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var badge := _light(row, "")
	badge.clip_text = false
	badge.add_theme_color_override(&"font_color", P.BRASS[3])
	var icon := TextureRect.new()
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.texture = node_tex(id)
	GameTheme.set_min(icon, Vector2(16, 16))
	row.add_child(icon)
	var bar := ProgressBar.new()
	bar.name = "Bar"
	bar.show_percentage = false
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(bar, Vector2(0, 3))
	box.add_child(bar)
	cards[id] = b
	parts[id] = {"name": name_l, "cost": cost_l, "icon": icon, "badge": badge, "bar": bar}
	return b

## Re-apply the code-placed pieces at the current ui_scale (grid gaps, card insets, tree size).
func _rescale() -> void:
	var k := float(GameTheme.ui_scale)
	grid.add_theme_constant_override(&"h_separation", int(GAP.x * k))
	grid.add_theme_constant_override(&"v_separation", int(GAP.y * k))
	for id in cards:
		var box: Control = (cards[id] as Button).get_node("Box")
		box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		box.offset_left = PAD.x * k
		box.offset_top = PAD.y * k
		box.offset_right = -PAD.x * k
		box.offset_bottom = -2.0 * k
		box.add_theme_constant_override(&"separation", int(k))
	var sz := Vector2(grid_size.x * CARD.x + (grid_size.x - 1) * GAP.x, grid_size.y * CARD.y + (grid_size.y - 1) * GAP.y)
	# QA sb2560 05: room for the scrollbar right of the last card column, so it never sits over a card
	tree.custom_minimum_size = Vector2(sz.x + Inventory.SCROLLBAR_W + BAR_ROOM, sz.y) * k
	_cards_h = ceilf(sz.y * k)           # _fit adds the sideways bar's room under the last row
	wires.size = sz * k
	grid.size = sz * k
	# v0.2.1: the view is VIEW_COLS columns wide at most; the rest of the tree scrolls sideways under a themed bar
	var shown := minf(sz.x, VIEW_COLS * CARD.x + (VIEW_COLS - 1) * GAP.x)
	tree_scroll.custom_minimum_size.x = (shown + Inventory.SCROLLBAR_W + BAR_ROOM) * k
	_hbar_h = (Inventory.SCROLLBAR_W + BAR_ROOM) * k if shown < sz.x else 0.0
	detail.custom_minimum_size.x = shown * k
	wires.queue_redraw()
	tree_scroll.get_v_scroll_bar().custom_minimum_size.x = Inventory.SCROLLBAR_W * k   # themed bar, as the inventory
	tree_scroll.get_h_scroll_bar().custom_minimum_size.y = Inventory.SCROLLBAR_W * k
	_fit_key = ""

## Prereq wires: elbow lines from the prereq card's right edge to the node's left edge, an INK
## casing with a wood core (brass once the prereq is researched).
func _draw_wires() -> void:
	var k := float(GameTheme.ui_scale)
	var tech = Contract.colony(_sim).tech if _sim != null else null
	for n in _nodes:
		var to: Vector2i = layout[n.id]
		for r in n.req:
			var fr: Vector2i = layout[r]
			var a := _cell_pos(fr, k) + Vector2(CARD.x, CARD.y * 0.5) * k
			var b := _cell_pos(to, k) + Vector2(0, CARD.y * 0.5) * k
			var mx := b.x - GAP.x * 0.5 * k
			var pts := PackedVector2Array([a, Vector2(mx, a.y), Vector2(mx, b.y), b])
			var lit: bool = tech != null and tech.unlocked(r)
			wires.draw_polyline(pts, P.INK, 4.0 * k)
			wires.draw_polyline(pts, P.BRASS[3] if lit else P.UI_WOOD[3], 2.0 * k)
	# brass ring round the current project
	if tech != null and tech.current != "" and layout.has(tech.current):
		var p := _cell_pos(layout[tech.current], k)
		wires.draw_rect(Rect2(p - Vector2(2, 2) * k, (CARD + Vector2(4, 4)) * k), P.BRASS[3], false, 2.0 * k)

func _cell_pos(c: Vector2i, k: float) -> Vector2:
	return Vector2(c.x * (CARD.x + GAP.x), c.y * (CARD.y + GAP.y)) * k

func _label(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	GameTheme.set_font(l, 1)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _light(parent: Control, text: String) -> Label:
	var l := _label(parent, text)
	l.add_theme_color_override(&"font_color", P.UI_TEXT_LIGHT)
	l.clip_text = true
	return l

func _button(parent: Control, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = &"GameButton"
	b.focus_mode = Control.FOCUS_NONE
	GameTheme.set_font(b, 1)
	GameTheme.set_min(b, Vector2(0, 17))
	parent.add_child(b)
	return b

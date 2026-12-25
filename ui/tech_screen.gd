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
const EconPhone = preload("res://ui/econ/econ_phone.gd")
const P = preload("res://game/art/palette.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const Charter = preload("res://sim/charter.gd")   # lane th-text: the Civics text in a citizens world
const PixelFont = preload("res://ui/theme/pixel_font.gd")   # v0.2.4 LV-D: card width from the name
const Contract = preload("res://ui/contract.gd")   # lane mp-ui-s1b: MY colony / trade / hero (player 0 in single player)
const NewsRoom = preload("res://ui/news_room.gd")   # phone-hud: room for news on the open page

enum State { LOCKED, AVAILABLE, RESEARCHING, DONE }

const CARD := Vector2(108, 36)       # art px per node card (the narrowest; see `card`)
const CARD_MAX_W := 150.0            # v024-simp: art px a card widens to at most; a longer name takes two lines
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
	"space_flight": "icon/rocket",   # SPACE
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
var _hint: Label                     # "Click: research ..." (hidden with no colony of mine)
var _blank = null                    # lane space2: an empty tree (names, costs, what needs what) for a player with no colony
var _cit_on := false                 # lane th-text: the shown sim is a citizens world (Civics' text follows it)
var card := CARD                     # v0.2.4 LV-D: this page's card size: wider when a name would not fit (High-rise construction)
var _tips_dirty := true              # v0.2.4 LV-D: cards were rebuilt (a stage page or the node list changed)
var _open := false
var _drawn := {}                     # node id -> State last styled (theme overrides + wires change only with it)
var _fit_key := ""                   # viewport + panel heights the tree scroll was last fitted for
# fs-fix-ui 13: the default holds TRANSPORT_NODES (Boatbuilding, Seafaring, Aviation) too. merge lv-port: refresh rebuilds
# the grid from tech.nodes() whenever its size changes (v0.2.4 LV-D), so navy, jobs and levels nodes all come in there.
var _nodes: Array = Tech.NODES + Tech.TRANSPORT_NODES + Tech.NAVY_NODES   # lane v021-J4: the shown sim's tech.nodes(), one stage page of it
var _all: Array = Tech.NODES         # v0.2.4 LV-D: every node of the shown sim (tech.nodes()); `_nodes` is one stage page
var _nodes_key := -1                 # v0.2.4 LV-D: tech.nodes().size() the grid was built for (jobs / levels switch on)
var page := 3                        # v0.2.4 LV-D: the stage page shown (3, 4, 6, 8: the nodes' "stage")
var stage_row: HBoxContainer         # v0.2.4 LV-D: one tab per stage that has nodes (hidden with a single stage)
var stage_tabs := {}                 # stage -> Button ("StageTab<N>")
var stage_note: Label                # v0.2.4 LV-D: whether the shown stage is open, in plain words
var _hbar_h := 0.0                   # screen px the sideways scrollbar takes under the cards (0 when the tree fits)
var _view_art := INF                 # nits-3: art px the tree may take across (INF: the window is wide enough)
var _view_k := 0.0                   # nits-3: the UI scale the three rows were last wrapped at
var _news: Control                   # the strip for news under the tree (ui/news_room.gd)
var _top_row: HBoxContainer          # nits-3: title, "Esc to close"
var _bottom_row: HBoxContainer       # nits-3: the hint, Stop, Clear queue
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
	_top_row = top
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
	stage_row = HBoxContainer.new()      # v0.2.4 LV-D: the stage pages
	stage_row.name = "StageTabs"
	GameTheme.set_sep(stage_row, 4)
	col.add_child(stage_row)
	stage_note = _label(col, "")
	stage_note.name = "StageNote"
	stage_note.visible = false
	stage_row.visible = false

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
	_news = NewsRoom.add(panel, tree_box, [], _fit)   # the tree gets shorter: its sideways bar stays in view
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
	_bottom_row = bottom
	GameTheme.set_sep(bottom, 4)
	col.add_child(bottom)
	_hint = _label(bottom, "Click: research   Shift-click: queue / unqueue")
	_hint.modulate = Color(1, 1, 1, 0.75)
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
				GameTheme.set_min(hole, card)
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
	card = card_size(nodes)
	_compute_layout()
	_fill_grid()
	_rescale()
	_tips_dirty = true                   # re-apply the card tooltips in refresh (new cards carry the raw text)

## v0.2.4 LV-D: the card size for `nodes`: CARD, wider when a name would be cut ("High-rise construction").
## v024-simp (item 11): never wider than CARD_MAX_W; a longer name breaks at a word onto a second line (the card one
## line taller) instead of being clipped.
static func card_size(nodes: Array) -> Vector2:
	var c := CARD
	var two := false
	for n in nodes:
		var need := PixelFont.text_width(String(n.get("name", ""))) + PAD.x * 2 + 4
		c.x = maxf(c.x, minf(need, CARD_MAX_W))
		two = two or need > CARD_MAX_W
	if two:
		c.y += PixelFont.SIZE
	return c

## v024-simp (item 11): `name` as the card shows it in `inner_w` art px: one line when it fits, else broken at the last
## word that fits onto two lines (the autowrap gotcha: a wrapped Label asks for one glyph per line at zero width, so
## the break is done here and the Label keeps autowrap off).
static func name_lines(name: String, inner_w: float) -> String:
	if PixelFont.text_width(name) <= inner_w:
		return name
	var words := name.split(" ", false)
	var first := ""
	var i := 0
	while i < words.size():
		var t := words[i] if first == "" else first + " " + words[i]
		if first != "" and PixelFont.text_width(t) > inner_w:
			break
		first = t
		i += 1
	if i >= words.size():
		return name
	return first + "\n" + " ".join(words.slice(i))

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
		ks.append(String(Defs.row_lv(k).get("name", k)))   # row_lv: the v0.2.4 levels kinds (kiln ..) are not in bdef
	for k in Defs.BUILDINGS_OUTPOST:   # Owen 12-16: the Outpost row names its own tech (Logistics), no node lists it
		if String(Defs.BUILDINGS_OUTPOST[k].get("tech", "")) == id:
			ks.append(String(Defs.BUILDINGS_OUTPOST[k].name))
	if not ks.is_empty():
		s += "  Unlocks: " + ", ".join(ks) + "."
	if not tech.unlocked(id) and not tech.node_open(id):   # space-open: a closed card says what opens it, or that nothing does
		s += "  Opens when you sign the town charter (Town Hall)." if tech.open_stage(id) == 4 else "  Not in the game yet."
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

## Lane v021-J4: node `id` from Tech.NODES or Tech.JOBS_NODES; fs-fix-ui 13 / v0.2.4 LV-D: TRANSPORT_NODES and
## LEVELS_NODES too (the stage pages build their cards from them); merge lv-port: NAVY_NODES as well, since tech.nodes()
## lists them and the grid now rebuilds from it ({} if none).
static func _node(id: String) -> Dictionary:
	var i := _index(id)
	if i >= 0:
		return Tech.NODES[i]
	for n in Tech.JOBS_NODES + Tech.TRANSPORT_NODES + Tech.NAVY_NODES + Tech.LEVELS_NODES + Tech.SPACE_NODES:
		if n.id == id:
			return n
	return {}

# --- Stage pages (v0.2.4 LV-D, building-levels 2.9) -----------------------------------------------------------------

## The stages that have nodes in `nodes`, sorted (3 when a node has no "stage").
static func stages_of(nodes: Array) -> Array:
	var out: Array = []
	for n in nodes:
		var st := int(n.get("stage", 3))
		if not out.has(st):
			out.append(st)
	out.sort()
	return out

## The nodes of one stage page.
static func page_nodes(nodes: Array, stage: int) -> Array:
	var out: Array = []
	for n in nodes:
		if int(n.get("stage", 3)) == stage:
			out.append(n)
	return out

## v0.2.4 LV-D: the status line once every card on the shown page is done. It looks at every page, so it never
## says "complete" while a card can still be started on another stage page.
static func done_line(tech, all: Array, shown: int) -> String:
	var open_pages: Array = []
	var later := false
	for n in all:
		var id := String(n.id)
		if tech.unlocked(id):
			continue
		if tech.available(id):
			var st: int = tech.node_stage(id)
			if st != shown and not open_pages.has(st):
				open_pages.append(st)
		else:
			later = true
	if not open_pages.is_empty():
		open_pages.sort()
		return "Every card on this page is done. Open cards wait on Stage %s." % ", ".join(open_pages.map(func(x): return str(x)))
	if not later:
		return "Research complete: every card is done."
	return "Research complete: every card you can research now is done. " + ("The rest is not in the game yet."
		if tech.stage_open(4) else "More open when you sign the town charter (Town Hall).")

## space-open: the status line of page `stage` when no card on it can start because of stages ("" = some card there is
## open and not done, so what it needs is on the card). `nodes`: the page's cards.
static func closed_line(tech, nodes: Array, stage: int) -> String:
	var some := false
	for n in nodes:
		var id := String(n.id)
		if tech.node_open(id):
			if not tech.unlocked(id):
				return ""
			some = true
	return "What is left here is not in the game yet." if some else "%s cards aren't open yet." % stage_tab(stage)

## Lane v024-simp: a stage page's tab names its era, not "Stage 4" (the tab's tooltip says the stage and what it gives).
const STAGE_TABS := {3: ["Settlement", "Farms, mines, workshops and brick buildings."],
	4: ["Town", "Opens when you sign the town charter: cement, glass, apartment blocks and high-rises."],
	6: ["City", "Electronics and glass skyscrapers."],
	8: ["Space age", "Space alloy, launch pads, rockets and megatowers."]}

static func stage_tab(stage: int) -> String:
	return String(STAGE_TABS[stage][0]) if STAGE_TABS.has(stage) else "Stage %d" % stage

static func stage_tip(stage: int) -> String:
	return "Stage %d: %s" % [stage, String(STAGE_TABS[stage][1])] if STAGE_TABS.has(stage) else "Stage %d" % stage

## Whether stage `stage` is open, in plain words ("" for stage 3: always open).
static func stage_line(tech, stage: int) -> String:
	if stage <= 3:
		return ""
	if tech != null and bool(tech.get("sandbox")):
		return "Sandbox: every stage is open."
	var nm := stage_tab(stage)
	if tech != null and tech.stage_open(stage):
		return "%s cards are open: the town charter is signed." % nm if stage == 4 else "%s cards are open." % nm
	if stage == 4:
		return "%s cards open when you sign the town charter (Town Hall). Read them now, research them then." % nm
	var late: Array = []                 # space-open: some cards of a shut stage open with the charter (Tech.LATE_OPEN)
	var shut: Array = []
	for n in Tech.LEVELS_NODES + Tech.SPACE_NODES:
		if int(n.get("stage", 3)) == stage:
			(late if Tech.LATE_OPEN.has(String(n.id)) else shut).append(String(n.name))
	if late.is_empty():
		return "%s cards aren't open yet. Read them now, research them later." % nm
	var s := "Open now: " if tech != null and tech.stage_open(4) else "After the town charter: "
	s += ", ".join(late) + "."
	return s if shut.is_empty() else s + " Not in the game yet: " + ", ".join(shut) + "."

## Show stage page `stage` (a tab press). Rebuilds the card grid from that stage's nodes.
func show_stage(stage: int) -> void:
	if not stages_of(_all).has(stage):
		return
	page = stage
	_rebuild(page_nodes(_all, page))
	_style_tabs()
	if _sim != null:
		refresh(_sim)

## The shown sim's node list changed (a world switch, jobs or levels switching on): tabs + the page again.
func _set_all(all: Array) -> void:
	_all = all
	var sts := stages_of(_all)
	if not sts.has(page):
		page = 3 if sts.has(3) else (int(sts[0]) if not sts.is_empty() else 3)
	for ch in stage_row.get_children():
		stage_row.remove_child(ch)
		ch.queue_free()
	stage_tabs.clear()
	for st in sts:
		var b := _button(stage_row, stage_tab(int(st)))
		b.name = "StageTab%d" % int(st)
		b.tooltip_text = stage_tip(int(st))
		b.toggle_mode = true
		var stv := int(st)
		b.pressed.connect(func(): show_stage(stv))
		stage_tabs[stv] = b
	stage_row.visible = sts.size() > 1
	_rebuild(page_nodes(_all, page))
	_style_tabs()

func _style_tabs() -> void:
	for st in stage_tabs:
		(stage_tabs[st] as Button).set_pressed_no_signal(int(st) == page)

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
	var mine: bool = col != null              # lane space2: no colony of mine = the tree is there to read, nothing to press
	var tech = _tech()
	var restyled := false
	var open_n := 0                      # cards the player can start now (the bright ones)
	var done_n := 0
	var all: Array = tech.nodes()        # lane v021-J4 / v0.2.4 LV-D: jobs and levels nodes come with their systems
	if all.size() != _nodes_key:
		_nodes_key = all.size()
		_set_all(all)
	var sl := stage_line(tech, page)
	if stage_note.text != sl:
		stage_note.text = sl
	stage_note.visible = sl != ""
	var on := Charter.citizens_world(col)
	if on != _cit_on or _tips_dirty:     # lane th-text: citizens on/off for this sim changed (or new cards): the card tooltips
		_cit_on = on
		_tips_dirty = false
		for id in cards:
			(cards[id] as Button).tooltip_text = Charter.tech_desc(id, String(_node(id).desc), on)
	for id in cards:
		var st := node_state(tech, id) if mine else State.LOCKED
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
	if not mine:
		line = Contract.NO_COLONY
	elif cur != "":
		line = "Researching: %s  %d / %d pts" % [tech.name_of(cur), tech.progress(cur), tech.cost(cur)]
	elif open_n > 0:                     # QA sb2560 05: only point at cards that can actually be started
		line = "Researching: nothing. Click a bright card to start (%d open)." % open_n
	elif done_n == cards.size():
		line = done_line(tech, _all, page)
	elif closed_line(tech, page_nodes(_all, page), page) != "":   # v0.2.4 LV-D: a later stage's page (the note says when it opens)
		line = "Researching: nothing. " + closed_line(tech, page_nodes(_all, page), page)
	else:
		line = "Researching: nothing. Pick a card to see what it unlocks."
	if not tech.queue.is_empty():
		line += "     " + next_text(tech)
	status.text = line
	var tip := full_queue_text(tech)
	if status.tooltip_text != tip:
		status.tooltip_text = tip
	var show := hovered if hovered != "" else cur
	detail.text = describe(tech, show, _cit_on) if show != "" else "Pick a card to see what it unlocks. Research huts turn planks into points. Cloth makes it faster."
	stop_btn.disabled = cur == ""
	clear_btn.disabled = tech.queue.is_empty()
	var all_done: bool = done_n == cards.size()   # polish-1210b: nothing left to research or queue: no Stop / Clear
	stop_btn.visible = mine and (not all_done or cur != "")
	clear_btn.visible = mine and (not all_done or not tech.queue.is_empty())
	if _hint.visible != mine:
		_hint.visible = mine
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
	_fit_width(vp)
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
	var news: float = _news.height()     # comes off the tree alone: the panel keeps its height and no word moves
	var other := panel.get_combined_minimum_size().y - tree_scroll.custom_minimum_size.y - _pad.custom_minimum_size.y - news
	var key := "%s|%d|%d|%d" % [vp, int(want), int(other), int(news)]
	if key == _fit_key:
		return
	_fit_key = key
	root.offset_bottom = -reserve
	var avail := vp.y - reserve - 2.0 * FIT_MARGIN * k - other
	var h := floorf(clampf(avail, minf(want, MIN_TREE * k), want))
	var pad := 0.0
	h = maxf(0.0, h - news)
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

## My colony's research, or with no colony of mine the empty tree (made once).
func _tech():
	var col = Contract.colony(_sim)
	if col != null:
		return col.tech
	if _blank == null:
		_blank = Tech.new()
		_blank.levels_switch_on()        # as every colony has (its cards are part of the tree)
	return _blank

## nits-3: a window narrower than VIEW_COLS cards (1024x768 is 512 art px across) shows fewer columns: the tree already
## scrolls sideways. The stage note wraps there. A stub window (tests) counts as wide.
func _fit_width(vp: Vector2) -> void:
	var k := float(GameTheme.ui_scale)
	var sb := panel.get_theme_stylebox(&"panel")
	var frame := (sb.get_minimum_size().x if sb != null else 0.0) / k
	var room := floorf(vp.x / float(GameTheme.scale_for(vp)) - 2.0 * FIT_MARGIN - frame - Inventory.SCROLLBAR_W - BAR_ROOM)
	var most := VIEW_COLS * CARD.x + (VIEW_COLS - 1) * GAP.x
	var now := room if vp.x >= 320.0 and room < most else INF
	if now != _view_art:
		_view_art = now
		stage_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if now < INF else TextServer.AUTOWRAP_OFF
		_rescale()
	_fit_rows((now + Inventory.SCROLLBAR_W + BAR_ROOM) * k if now < INF else INF, k)

## nits-3: the title, stage and hint rows go on to a second line where `room` (px) is too narrow for one. A row that fits
## stays as it is.
func _fit_rows(room: float, k: float) -> void:
	for row: HBoxContainer in [_top_row, stage_row, _bottom_row]:
		if room == INF or k != _view_k:
			if EconPhone.touched(row):
				EconPhone.restore(row)
		if room < INF and (EconPhone.touched(row) or row.get_combined_minimum_size().x > room):
			EconPhone.settle(row, room)
	_view_k = k

## A click on a card (shift from the keyboard state); tests call it with an explicit shift.
func click_node(id: String, shift: bool) -> void:
	if not Contract.has_colony(_sim):
		return
	var cmd := click_command(Contract.colony(_sim).tech, int(_sim.tick), id, shift)
	if not cmd.is_empty():
		command.emit(cmd)

func stop_research() -> void:
	if Contract.has_colony(_sim) and Contract.colony(_sim).tech.current != "":
		command.emit(Commands.research_set(int(_sim.tick), ""))

func clear_queue() -> void:
	if Contract.has_colony(_sim) and not Contract.colony(_sim).tech.queue.is_empty():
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

## A card with no hover box: the same words stand under the tree, and one long line lay over the other cards.
class Card extends Button:
	func _get_tooltip(_at: Vector2) -> String:
		return ""

func _make_card(id: String) -> Button:
	var n: Dictionary = _node(id)
	var b := Card.new()
	b.name = "Card_" + id
	b.theme_type_variation = &"GameButton"
	b.toggle_mode = true
	b.action_mode = BaseButton.ACTION_MODE_BUTTON_RELEASE
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = n.desc
	GameTheme.set_min(b, card)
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
	var name_l := _light(box, name_lines(String(n.name), card.x - PAD.x * 2 - 4))
	if name_l.text.contains("\n"):
		name_l.clip_text = false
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
	var sz := Vector2(grid_size.x * card.x + (grid_size.x - 1) * GAP.x, grid_size.y * card.y + (grid_size.y - 1) * GAP.y)
	# QA sb2560 05: room for the scrollbar right of the last card column, so it never sits over a card
	tree.custom_minimum_size = Vector2(sz.x + Inventory.SCROLLBAR_W + BAR_ROOM, sz.y) * k
	_cards_h = ceilf(sz.y * k)           # _fit adds the sideways bar's room under the last row
	wires.size = sz * k
	grid.size = sz * k
	# v0.2.1: the view is VIEW_COLS columns wide at most; the rest of the tree scrolls sideways under a themed bar
	var shown := minf(minf(sz.x, VIEW_COLS * CARD.x + (VIEW_COLS - 1) * GAP.x), _view_art)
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
	var tech = _tech() if _sim != null else null
	for n in _nodes:
		var to: Vector2i = layout[n.id]
		for r in n.req:
			if not layout.has(r):
				continue                 # v0.2.4 LV-D: a prereq on another stage page (named in the hover text)
			var fr: Vector2i = layout[r]
			var a := _cell_pos(fr, k) + Vector2(card.x, card.y * 0.5) * k
			var b := _cell_pos(to, k) + Vector2(0, card.y * 0.5) * k
			var mx := b.x - GAP.x * 0.5 * k
			var pts := PackedVector2Array([a, Vector2(mx, a.y), Vector2(mx, b.y), b])
			var lit: bool = tech != null and tech.unlocked(r)
			wires.draw_polyline(pts, P.INK, 4.0 * k)
			wires.draw_polyline(pts, P.BRASS[3] if lit else P.UI_WOOD[3], 2.0 * k)
	# brass ring round the current project
	if tech != null and tech.current != "" and layout.has(tech.current):
		var p := _cell_pos(layout[tech.current], k)
		wires.draw_rect(Rect2(p - Vector2(2, 2) * k, (card + Vector2(4, 4)) * k), P.BRASS[3], false, 2.0 * k)

func _cell_pos(c: Vector2i, k: float) -> Vector2:
	return Vector2(c.x * (card.x + GAP.x), c.y * (card.y + GAP.y)) * k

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

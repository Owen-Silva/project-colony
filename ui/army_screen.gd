extends CanvasLayer
## Lane army-ui-screen (v0.2.0): the Army screen (bar slot 8). Six tabs: Recruit, Squads, Supply, Raids,
## Relations, Defences. Read-only on the sim: every change goes out through `command` (main enqueues it), and the
## build pieces through `place` (main enters build mode). Refreshes on a REFRESH_HZ timer only while open and
## rebuilds the tab's rows only when a cheap integer signature of what it shows changes; closed = not processing.

signal command(cmd: Dictionary)
signal place(kind: String)          # "barracks" or a Defs.BUILDINGS_ARMY piece kind; the screen closes after
signal select_squads(ids: Array)    # main selects those squads; the screen closes after
signal show_town(sid: int)          # war-l6: main opens the card of a town that was taken; the screen closes after
signal make_peace(cid: int)         # main opens the letter to that civilization with a peace offer; the screen closes

const NoColony = preload("res://ui/no_colony.gd")   # lane space2: the one line for a player with no colony
const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Commands = preload("res://sim/commands.gd")
const Contract = preload("res://ui/contract.gd")
const CommandsArmy = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const B = preload("res://sim/army/barracks.gd")
const CA = preload("res://sim/colony_army.gd")
const Raids = preload("res://sim/army/raids.gd")
const Supply = preload("res://sim/army/supply.gd")
const Tech = preload("res://sim/tech.gd")
const MeView = preload("res://game/me_view.gd")
const CivHosts = preload("res://game/civ_hosts.gd")           # war-l2: a civ's soldiers coming for a player (read only)
const CivWar = preload("res://sim/civs/civ_war.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const SquadChips = preload("res://ui/squad_chips.gd")
const Inventory = preload("res://ui/inventory.gd")
const Arms = preload("res://sim/army/arms.gd")
const Industry = preload("res://sim/industry.gd")
const Walls = preload("res://sim/army/walls.gd")
const Outposts = preload("res://sim/outposts.gd")            # navy-n8: a claim port's outpost (its store feeds the ship)
const Air = preload("res://sim/army/air.gd")                 # navy-n9: planes based at an airport (its berths)
const ART = preload("res://game/art/army_art.gd")
const Cmd = preload("res://ui/army_cmds.gd")
const Marks = preload("res://ui/arms_marks.gd")
const MarketPanel = preload("res://ui/arms_market_panel.gd")

const HEADING := Color("#5e3424")
const DIM := GameTheme.TEXT_MUTED     # look-lk5 #13: was #7d5c47 (~4.3:1 on the cream, washed out)
const WARN := Color("#9c2f22")
const GOOD := Color("#3d6b2c")
const PANEL_W := 600                 # art px (the canvas is 640 wide)
const FIT_MARGIN := 4
const SCROLL_MAX := 250              # art px: the tab body never grows past this (it scrolls)
const REFRESH_HZ := 3.0
const SOLDIER_ROWS := 12             # soldier lines shown per squad (the rest is a "+N more" line)
const TRAIN_ROWS := 10                # most entries the Training list shows (2 rows of 5; "+N more" takes the last)
const TABS := ["Recruit", "Squads", "Supply", "Raids", "Relations", "Defences", "Arms"]
enum { T_RECRUIT, T_SQUADS, T_SUPPLY, T_RAIDS, T_RELATIONS, T_DEFENCES, T_ARMS }
const ERA_TITLES := ["Hand-made", "Gunpowder", "Modern"]
const GRADE_NAMES := ["Standard", "Fine", "Superior"]
const ICON_ART := 18                 # art px: class icon height on a button (look-lk5 #12: was 14, read too small)
const ROW_GAP := 4                   # art px between the tab body's rows (look-lk5 #12: was 2, cramped)
const BTN_GAP := 3                   # art px between the buttons of a row, both ways (flows; see GameTheme._sep)
const HEAD_GAP := 1                  # art px from a section's heading to its button row (look-lk5 army: was ROW_GAP)
const TRAIN_W := 104                 # art px per trainee in the Training list (5 columns a row, not one per line)
const TAKES_GAP := 8                 # art px from the Recruit button to the "Recruiting takes ..." line beside it
const QUEUE_ROWS := 16               # == Arms.QUEUE_CAP
const FAMILY_CLOTH := [Color("#b5452f"), Color("#3f6f9a"), Color("#5f8a3a"), Color("#8a4f9a"), Color("#c07a2a"), Color("#2f7f7a")]
const STANCE_NAMES := ["Hold fire", "Defensive", "Aggressive"]
## Lane v021-simp-build: one plain line per stance (sim/army/army.gd _think: target pick and leash by stance).
const STANCE_HELP := [
	"Hold fire: starts no fights and stays put. It only attacks a target you order it to.",
	"Defensive: fights enemies that come into reach and chases only a short way. New squads start here.",
	"Aggressive: goes after any enemy it can see and chases a long way.",
]
const ARMS_HOWTO := "How to: add an order below. Your arms workshops make it into the armoury, and new recruits take their kit from there."
const ARMS_SHOP_KINDS := ["arms_factory", "arsenal", "smithy"]   # newest first: Place arms workshop offers the best unlocked one
const EconPhone = preload("res://ui/econ/econ_phone.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")                    # the gov / people screens' card and note look
const NewsRoom = preload("res://ui/news_room.gd")   # phone-hud: room for news on the open page
const SHIELD_NAMES := ["", "grace period", "offline shield", "just back"]
const WOUND_NAMES := ["", "wounded", "badly wounded"]

var me := 0
var root: Control
var sim
var panel: PanelContainer
var scroll: ScrollContainer
var body: VBoxContainer              # the current tab's rows (rebuilt on a signature change)
var tab_buttons: Array = []
var tab := T_RECRUIT
var refreshes := 0                   # tests: _refresh runs
var builds := 0                      # tests: row rebuilds

var _open := false
var _acc := 0.0
var _sig := -1
var _fit_key := ""
var _narrow := Vector2.ZERO          # nits-3: the narrow layout in use (page art px, ui scale); x = 0: desktop
var _tap := false                    # small-6: the arrows of the class are a finger wide: narrow, or a phone held sideways
var _tabs_row: HBoxContainer
var _list_pad: MarginContainer       # round the list: holds the scroll bar's room in the narrow layout
var _small: Array = []               # buttons drawn compact (static ones)
var _styles := {}                    # compact styleboxes at the current scale
var _selected := PackedInt32Array()  # squad ids main has selected
var _bar := -1                       # chosen barracks id (-1 = first)
var _port := -1                      # navy-n8: chosen dock / harbour building id for a ship class (-1 = first)
var _rec_snap: Array = []            # navy-n8: sim.events when Recruit was pressed (finds the sim's refusal after it)
var _rec_why := ""                   # navy-n8: the sim's last "Can't recruit: ..." event for my press ("" = none)
var _rec_pressed := false            # navy-n8: Recruit pressed, watching sim.events for its refusal
var _cls := 0                        # B.CLASSES index
var _n := 1                          # recruits per click
var _confirm := -1                   # squad id waiting for a discharge confirm
var _pick := -1                      # Squads tab: B.CLASSES index for loadout add / retrain (-1 = first foot class)
var _ord_item := -1                  # Arms tab: item for a new public order (-1 = first the workshops can make)
var _ord_n := 10                     # Arms tab: count for a new order
var _ord_keep := 0                   # Arms tab: "keep N in stock" for a new order
var market_slot: VBoxContainer       # Arms tab: L20's ArmsMarketPanel goes in here (kept across rebuilds)
var market                           # ui/arms_market_panel.gd inside market_slot (keeps its request form)
static var _icons := {}              # "unit|pid" -> Texture2D (class icons, baked once)

func _init() -> void:
	layer = 11
	root = Control.new()
	root.name = "ArmyRoot"
	var scaler = GameTheme.apply(root)
	scaler.connect("rescaled", _restyle)
	scaler.connect("rescaled", func(_s): _fit())
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(root)
	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.03, 0.06, 0.45)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(center)
	panel = PanelContainer.new()
	panel.theme_type_variation = &"GamePanel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	GameTheme.set_min(panel, Vector2(PANEL_W, 0))
	center.add_child(panel)
	var col := VBoxContainer.new()
	GameTheme.set_sep(col, 4)
	panel.add_child(col)
	var title := Label.new()
	title.text = "Army"
	title.theme_type_variation = &"PanelTitle"
	GameTheme.set_font(title, 2)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(title)
	var tabs := HBoxContainer.new()
	tabs.name = "Tabs"
	_tabs_row = tabs
	GameTheme.set_sep(tabs, 2)
	col.add_child(tabs)
	var grp := ButtonGroup.new()
	for i in TABS.size():
		var b := _small_button(tabs, TABS[i], Vector2.ZERO, true)
		b.name = "Tab_%s" % TABS[i]
		b.toggle_mode = true
		b.button_group = grp
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(show_tab.bind(i))
		tab_buttons.append(b)
	tab_buttons[0].set_pressed_no_signal(true)
	var card := PanelContainer.new()
	card.theme_type_variation = &"ResourceBar"
	col.add_child(card)
	scroll = ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	card.add_child(scroll)
	body = VBoxContainer.new()
	body.name = "Body"
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_sep(body, ROW_GAP)
	_list_pad = MarginContainer.new()
	_list_pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_list_pad)
	_list_pad.add_child(body)
	market_slot = VBoxContainer.new()
	market_slot.name = "ArmsMarketPanel"   # L20 hosts ui/arms_market_panel.gd here; empty until then
	market_slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_sep(market_slot, 2)
	market = MarketPanel.new()
	market.command.connect(func(x): command.emit(x))
	market_slot.add_child(market)
	var foot := Label.new()
	foot.text = "Esc to close"
	GameTheme.set_font(foot, 1)
	foot.add_theme_color_override(&"font_color", DIM)
	col.add_child(foot)
	NewsRoom.add(panel, card, [scroll])
	root.visible = false
	set_process(false)
	_restyle(GameTheme.ui_scale)

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and is_instance_valid(market_slot) and market_slot.get_parent() == null:
		market_slot.free()           # off-tab the market host has no parent to free it

func _ready() -> void:
	get_viewport().size_changed.connect(_fit)
	set_process(_open)
	_fit()

## Root stops above the menu bar; the tab body gets the height the rest of the panel leaves (capped at
## SCROLL_MAX art px), the same for every tab so switching tabs never jumps the panel.
func _fit() -> void:
	if root == null or not root.is_inside_tree():
		return
	fit_to(root.get_viewport().get_visible_rect().size)

## _fit for a given window size (tests lay the screen out at each target size this way).
func fit_to(vp: Vector2) -> void:
	var k := float(GameTheme.scale_for(vp))
	_fit_width(vp)
	var reserve := GameMenuBar.reserve_px(vp)
	var other := panel.get_combined_minimum_size().y - scroll.custom_minimum_size.y
	var key := "%s|%d" % [vp, int(other)]
	if key == _fit_key:
		return
	_fit_key = key
	root.offset_bottom = -reserve
	scroll.get_v_scroll_bar().custom_minimum_size.x = Inventory.SCROLLBAR_W * k
	var avail := vp.y - reserve - 2.0 * FIT_MARGIN * k - other
	scroll.custom_minimum_size = Vector2(0, floorf(clampf(avail, 40.0 * k, SCROLL_MAX * k)))

## nits-3: a window narrower than the page (1024x768 is 512 art px across): the page takes its width, and the tabs and
## the rows that are too long go on to a second line. Wide windows keep the desktop page.
func _fit_width(vp: Vector2) -> void:
	var w := EconPhone.narrow(vp, PANEL_W, FIT_MARGIN)
	var now := Vector2(w, GameTheme.ui_scale if w > 0.0 else 0)
	if now != _narrow:
		if _narrow.x > 0.0:
			EconPhone.restore(_tabs_row)
			EconPhone.restore(body)
			if market_slot.get_parent() == null:
				EconPhone.restore(market_slot)
		_narrow = now
		GameTheme.set_min(panel, Vector2(w if w > 0.0 else float(PANEL_W), 0))
		_list_pad.add_theme_constant_override(&"margin_right", (Inventory.SCROLLBAR_W + 1) * GameTheme.ui_scale if w > 0.0 else 0)
		_show_gaps(w <= 0.0)
		_fit_key = ""
	_tap = w > 0.0 or (vp.x >= 320.0 and GameTheme.scale_for(vp) == 1)      # at scale 1 a "<" of 12 art px is 12 px
	var picks := body.find_child("PickRow", false, false) as Control if _tap else null
	if picks != null:
		EconPhone.fingers(EconPhone.parts(picks))
	if w <= 0.0:
		return
	_show_gaps(false)
	var sb := panel.get_theme_stylebox(&"panel")
	var room := w * GameTheme.ui_scale - (sb.get_minimum_size().x if sb != null else 0.0)
	EconPhone.settle(_tabs_row, room)
	sb = (scroll.get_parent().get_parent() as Control).get_theme_stylebox(&"panel")
	EconPhone.settle(body, room - (sb.get_minimum_size().x if sb != null else 0.0) - (Inventory.SCROLLBAR_W + 1) * GameTheme.ui_scale)

## The rows' own room for the bar (_scroll_gap) goes on to the next line where a row wraps: the narrow list has a margin instead.
func _show_gaps(on: bool) -> void:
	for g: Control in body.find_children("ScrollGap*", "Control", true, false):
		g.visible = on

# --- Public API --------------------------------------------------------------------------------

func open(p_sim = null) -> void:
	if p_sim != null:
		sim = p_sim
	_open = true
	root.visible = true
	_confirm = -1
	_acc = 0.0
	set_process(true)
	_refresh(true)
	_fit()

func close() -> void:
	_open = false
	root.visible = false
	_confirm = -1
	set_process(false)

func is_open() -> bool:
	return _open

func menu_unlocked() -> bool:
	return true

func menu_hint() -> String:
	return "Recruit soldiers, command squads, watch supply and raids"

## Main tells the screen which squads are selected (they are marked in the Squads tab).
func set_selected(ids: Array) -> void:
	var p := PackedInt32Array()
	for v in ids:
		p.append(int(v))
	if p == _selected:
		return
	_selected = p
	if _open:
		_refresh(false)      # part of the signature; a squad lost meanwhile must not take a held button

func show_tab(i: int) -> void:
	tab = clampi(i, 0, TABS.size() - 1)
	for k in tab_buttons.size():   # set_pressed_no_signal does not release the rest of a ButtonGroup
		(tab_buttons[k] as Button).set_pressed_no_signal(k == tab)
	_confirm = -1
	if _open:
		_refresh(true)

func _process(dt: float) -> void:
	if not _open:
		set_process(false)
		return
	_acc += dt
	if _acc < 1.0 / REFRESH_HZ:
		return
	_acc = 0.0
	_refresh(false)

# --- Refresh ------------------------------------------------------------------------------------

func _refresh(force: bool) -> void:
	if not _open or sim == null:
		return
	refreshes += 1
	if NoColony.cover(panel.get_child(0) as Container, _colony() == null and _my_squads().is_empty(), 1, panel):
		return                          # (soldiers who came down from orbit are his, town or no town)
	if _rec_pressed:
		var why := recruit_refusal()
		if why != "":
			_rec_why = why
	_sync_tabs()
	var sig := _signature()
	if not force and (sig == _sig or EUI.held(body)):      # a held button keeps its list; the next look asks again
		if tab == T_RAIDS:
			_tick_raids()
		_sync_market(false)
		if _tap:
			_fit()
		return
	_sig = sig
	_rebuild()
	_sync_market(force)
	if _tap:
		_fit()                       # the arms market's own rows

## Lane v021-simp-build: Supply shows once I have a squad or a turret; Relations once another player is in the world.
## A hidden tab that was open falls back to Recruit. Without a town here (soldiers from orbit) there is nobody to recruit and
## nothing to build: his squads come first.
func _sync_tabs() -> void:
	var town := _colony() != null
	var show := {T_SUPPLY: _supply_has_rows(), T_RELATIONS: _relations_has_rows(), T_RECRUIT: town, T_RAIDS: town,
		T_DEFENCES: town, T_ARMS: town}
	for i in show:
		var b := tab_buttons[i] as Button
		if b.visible != bool(show[i]):
			b.visible = bool(show[i])
		if not show[i] and tab == i:
			tab = T_RECRUIT if town else T_SQUADS
			for k in tab_buttons.size():
				(tab_buttons[k] as Button).set_pressed_no_signal(k == tab)
			_sig = -1

func _supply_has_rows() -> bool:
	if not _my_squads().is_empty():
		return true
	var a = _army()
	var sup = a.get("supply") if a != null else null
	if sup != null:
		for key in sup._tu_keys:
			if sup.row_pid(key) == me:
				return true
	return false

func _relations_has_rows() -> bool:
	return sim != null and sim.get("relations") != null and sim.players.size() > 1

## A help block in the econ kit's card (the parchment well the gov / people screens group with), muted lines.
func _help_card(lines: Array, node_name: String) -> VBoxContainer:
	var v := EUI.card(body)
	v.get_parent().name = node_name
	for t in lines:
		var l := _wrap(v, String(t), DIM)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return v

## The arms workshop "Place arms workshop" offers: the newest unlocked of ARMS_SHOP_KINDS, else the Smithy.
func _arms_shop_kind() -> String:
	for k in ARMS_SHOP_KINDS:
		if _locked(String(Defs.bdef(k).get("tech", ""))) == "":
			return k
	return "smithy"

## The arms market panel keeps its own signature (offers, requests, bids, deals, its form): cheap when unchanged.
func _sync_market(force: bool) -> void:
	if tab != T_ARMS or market == null or sim == null or _colony() == null:
		return
	if market.styles != _styles:
		market.styles = _styles
		force = true
	market.sync(sim, me, _makeable(), force)

static func _mix(h: int, v: int) -> int:
	return (h * 31 + v) & 0x3fffffffffff

func _colony():
	return MeView.colony(sim, me)

func _army():
	return sim.get("army")

func _mine(s: int) -> bool:
	var a = _army()
	return a != null and a.squads.is_live(s) and int(a.squads.faction[s]) == AD.player_faction(me)

## A cheap integer over what the open tab shows; no Dictionaries, no strings.
func _signature() -> int:
	var h := _mix(tab + 1, _confirm + 7)
	h = _mix(h, _cls * 1000 + _n)
	h = _mix(h, _bar)
	for v in _selected:
		h = _mix(h, v)
	var c = _colony()
	var a = _army()
	var t: int = sim.tick
	match tab:
		T_RECRUIT:
			for bd in c.buildings:
				if String(bd.get("kind", "")) == B.KIND:
					h = _mix(h, int(bd.id) * 2 + int(bool(bd.get("done", false))))
			h = _mix(h, CA.labour(c))
			h = _mix(h, CA.population(c))
			h = _mix(h, _open_mask(c))
			h = _mix(h, _port)                     # navy-n8: the port picker, its fuel and the sim's refusal
			for pt in ports():
				h = _mix(h, int(pt.bid) * 31 + int(pt.fuel))
				h = _mix(h, int(pt.get("taken", 0)) * 7 + int(pt.get("pid", 0)))   # navy-n9: airport berths
			h = _mix(h, _rec_why.hash())
			if c.mil != null:
				for u in c.mil.sol:
					h = _mix(h, u * 1009 + CA.train_permille(c, u, t) / 10)
		T_SQUADS, T_SUPPLY:
			h = _mix(h, int(c != null))
			if a != null:
				var sq = a.squads
				var sup = a.get("supply")
				for s in sq.n:
					if not _mine(s):
						continue
					h = _mix(h, s)
					h = _mix(h, int(sq.op[s]) * 100 + int(sq.form[s]) * 10 + int(sq.stance[s]))
					for u in (sq.members[s] as PackedInt32Array):
						h = _mix(h, u)
						if tab == T_SQUADS:
							h = _mix(h, int(a.hp[u]) / 1000 + int(a.morale[u]) / 500 * 7 + int(a.rank[u]) * 3 + int(a.state[u]))
						else:
							h = _mix(h, int(a.ammo[u]))
					if tab == T_SUPPLY and sup != null:
						h = _mix(h, sup.days_left(s, t) / 10 + (1000000 if sup.is_out(s, t) else 0))
				if tab == T_SUPPLY and sup != null:
					for key in sup._tu_keys:
						if sup.row_pid(key) == me:
							h = _mix(h, key)
							h = _mix(h, sup.turret_amount(key, "ammo"))
		T_RAIDS:
			var rd = sim.get("raids")
			if rd != null:
				for r in rd.raid_count():       # (the times tick by themselves: _tick_raids)
					var q: int = r * Raids.R_N
					h = _mix(h, int(rd.raids[q + Raids.R_ID]) * 4 + int(rd.raids[q + Raids.R_STATE]))
				h = _mix(h, _camps_alive(rd))
			h = _mix(h, CivHosts.sig(sim, me))
			for e: Dictionary in town_rows(sim, me):   # war-l6
				h = _mix(h, hash(e.text) * 2 + int(e.warn))
			if sim.civ_war != null:
				for cid in sim.civ_war.rows:
					h = _mix(h, int(cid) * 2 + int(CivHosts.is_met(sim, me, cid)))
		T_RELATIONS:
			var rel = sim.get("relations")
			h = _mix(h, sim.players.size())
			if rel != null:
				h = _mix(h, int(rel.pvp_on()) + 2 * int(rel.war(t)))
				h = _mix(h, t / (AD.TPS * 10))
				for p in sim.players.size():
					h = _mix(h, int(rel.live(p)) + 2 * rel.shield_state(p, t) + 64 * int(rel.has_town(p)))
					h = _mix(h, rel.pact_of(me, p) + 4 * int(rel.pact_left(me, p, t) > 0) + 8 * int(rel.may_deal(me, p)))
		T_DEFENCES:
			for row in defence_rows():
				h = _mix(h, int(_locked(String(row.get("tech", ""))) != ""))
			var ar = CA.arms_of(c)
			h = _mix(h, ar.total(Arms.Arms.LANDMINE) if ar != null else -1)
		T_ARMS:
			h = _mix(h, _ord_item * 7919 + _ord_n * 31 + _ord_keep)
			for k in ARMS_SHOP_KINDS:            # Place arms workshop: its lock / kind follow research
				h = _mix(h, int(_locked(String(Defs.bdef(k).get("tech", ""))) != ""))
			var ar = CA.arms_of(c)
			if ar != null:
				for v in ar.stock:
					h = _mix(h, v)
				for i in ar.queue_size():
					for v in ar.queue_row(i):
						h = _mix(h, v)
			for bd in c.buildings:
				if bool(Defs.bdef(String(bd.get("kind", ""))).get("arms_shop", false)):
					h = _mix(h, int(bd.id) * 4 + int(bd.get("own", 0)) * 2 + int(bool(bd.get("done", false))))
					h = _mix(h, int(bd.get("need", -2)) + 7 * int(bd.get("workers", 0)))
			var mk = c.get("arms_market")
			if mk != null:
				for v in mk.want_list():
					h = _mix(h, v)
			h = _mix(h, market_slot.get_child_count())
	if tab == T_SQUADS and c != null and c.mil != null:
		h = _mix(h, _pick)
		for s in c.mil.lo:
			h = _mix(h, int(s))
			for ci in c.mil.lo[s]:
				h = _mix(h, int(ci))
		var ar2 = CA.arms_of(c)
		if ar2 != null:
			for v in ar2.stock:
				h = _mix(h, v)
	elif tab == T_SQUADS:
		h = _mix(h, _pick)
	if tab == T_RECRUIT:
		var ar3 = CA.arms_of(c)
		if ar3 != null:
			for item in B.kit_of_cls(clampi(_cls, 0, B.CLASSES.size() - 1)):
				h = _mix(h, ar3.total(int(item)))
	return h

func _rebuild() -> void:
	builds += 1
	for ch in body.get_children():
		body.remove_child(ch)
		if ch != market_slot:      # the market host survives a rebuild (L20's panel keeps its own state)
			ch.queue_free()
	match tab:
		T_RECRUIT: _build_recruit()
		T_SQUADS: _build_squads()
		T_SUPPLY: _build_supply()
		T_RAIDS: _build_raids()
		T_RELATIONS: _build_relations()
		T_DEFENCES: _build_defences()
		T_ARMS: _build_arms()
	_fit()

# --- Recruit ------------------------------------------------------------------------------------

## My finished barracks, id order; under construction ones go to `building`.
func _barracks(building: Array = []) -> Array:
	var out: Array = []
	for bd in _colony().buildings:
		if String(bd.get("kind", "")) != B.KIND:
			continue
		if B.is_barracks(bd):
			out.append(int(bd.id))
		else:
			building.append(int(bd.id))
	return out

func _build_recruit() -> void:
	var c = _colony()
	var pending: Array = []
	var bars := _barracks(pending)
	var pts := ports()
	if bars.is_empty():
		_head(body, "Build a Barracks")
		if pending.is_empty():
			_wrap(body, "Soldiers train at a Barracks. Place one in your colony, then recruit colonists here.", DIM)
		else:
			_wrap(body, "Your Barracks is still being built. Recruiting opens when it is finished.", DIM)
		var row := _hbox(body)
		var cost := _cost_text(Defs.bdef(B.KIND).get("cost", {}))
		_label(row, cost, DIM)
		var pb := _small_button(row, "Place Barracks", Vector2.ZERO)
		pb.name = "PlaceBarracks"
		pb.pressed.connect(_on_place.bind(B.KIND))
		if pts.is_empty():
			return
		_bar = -1                                  # navy-n8: ships train at a port, no barracks needed
	elif not bars.has(_bar):
		_bar = int(bars[0])
	if bars.size() > 1:
		var br := _hbox(body)
		_label(br, "Barracks:", HEADING)
		var g := ButtonGroup.new()
		for i in bars.size():
			var b := _small_button(br, "#%d" % (i + 1), Vector2.ZERO)
			b.name = "Bar_%d" % int(bars[i])
			b.toggle_mode = true
			b.button_group = g
			b.set_pressed_no_signal(int(bars[i]) == _bar)
			b.pressed.connect(_on_bar.bind(int(bars[i])))
	_cls = clampi(_cls, 0, B.CLASSES.size() - 1)
	var era_now := Tech.era_of(c)
	var ar = CA.arms_of(c)
	var cls_bad := not (ship_open(_cls, pts) or plane_open(_cls, pts)) if B.is_port_cls(_cls) \
		else (bars.is_empty() or cls_state(_cls, era_now, _kit_in(ar, _cls)) != CLS_OPEN)
	if cls_bad:                                    # navy-n8: a ship class stays picked while a port stands
		_cls = 0 if not bars.is_empty() else _first_ship(pts)   # militia: no kit, always open
	var cg := ButtonGroup.new()
	for era in ERA_TITLES.size():
		if bars.is_empty():
			break                                  # navy-n8: no barracks: only the Ships section
		var cr: HFlowContainer = null
		for i in B.CLASSES.size():
			if B.era_of_cls(i) != era or B.is_depot_cls(i):
				continue
			var st := cls_state(i, era_now, _kit_in(ar, i))
			if st == CLS_HIDDEN:
				continue
			if cr == null:
				cr = _section("Class: %s" % ERA_TITLES[era] if era <= era_now else "Next: %s (%s)" %
					[ERA_TITLES[era], era_lock(era).to_lower()], "Era_%d" % era)
			_cls_button(cr, cg, i, st)
	var vr: HFlowContainer = null
	for i in B.CLASSES.size():
		if B.is_depot_cls(i) and not B.is_port_cls(i) and not bars.is_empty():   # navy-n8: ships / planes are not vehicles
			var st := cls_state(i, era_now, _kit_in(ar, i))
			if st == CLS_HIDDEN:
				continue
			if vr == null:
				vr = _section("Vehicles (built at a Vehicle depot)", "Vehicles")
			_cls_button(vr, cg, i, st)
	_build_ships(cg, pts)
	_build_planes(cg, pts)
	var kt := _kit_text(_cls)
	if kt != "":
		# look-lk5 army: the kit sits on the heading line of the picked class's row (was its own line).
		var sb := body.find_child("Cls_%s" % B.CLASSES[_cls].id, true, false)
		var hh := (sb.get_parent().get_parent().get_node_or_null("Head") if sb != null else null) as Control
		if hh != null:
			_gap(hh, TAKES_GAP)
			_label(hh, kt, DIM).name = "KitText"
		else:
			_wrap(body, kt, DIM).name = "KitText"
	var pop: int = CA.population(c)
	var lab: int = CA.labour(c)
	var floor_: int = B.work_floor(pop)
	var room := maxi(0, lab - floor_)
	var nr := _hbox(body)
	_label(nr, "How many:", HEADING)
	var minus := _small_button(nr, "-", Vector2(14, 0))
	minus.name = "Minus"
	minus.pressed.connect(_on_n.bind(-1))
	var nl := _label(nr, str(_n))
	nl.name = "Count"
	var plus := _small_button(nr, "+", Vector2(14, 0))
	plus.name = "Plus"
	plus.pressed.connect(_on_n.bind(1))
	var go := _small_button(nr, "Recruit", Vector2.ZERO)
	go.name = "Recruit"
	var port_why := port_refusal(_cls, _port_row(rows_for(_cls, pts)), _n) if B.is_port_cls(_cls) else ""
	go.disabled = _n > room or (B.is_depot_cls(_cls) and not B.is_port_cls(_cls) and _depot() < 0) or port_why != "" \
		or (not B.is_port_cls(_cls) and _bar < 0)
	if B.is_depot_cls(_cls) and not B.is_port_cls(_cls) and _depot() < 0:
		go.tooltip_text = "Build a Vehicle depot first"
	go.pressed.connect(_on_recruit)
	var heads := _n * B.crew_of_cls(_cls)
	_gap(nr, TAKES_GAP)
	var tk := _wrap(nr, "Recruiting takes %d colonist%s off their jobs." % [heads, "" if heads == 1 else "s"])
	tk.name = "TakesText"                          # look-lk5 army: beside the button it explains (was its own line)
	tk.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if _n > room:
		tk.add_theme_color_override(&"font_color", WARN)
	if B.is_port_cls(_cls):
		_build_port_fuel(rows_for(_cls, pts), port_why)
	if _rec_why != "":
		var rw := _wrap(body, _rec_why, WARN)
		rw.name = "RecruitRefusal"
	_wrap(body, "Workers %d -> %d   Population %d (soldiers still count)   Keeps at least %d workers" %
		[lab, lab - mini(_n, room) if _n <= room else lab, pop, floor_], DIM if _n <= room else WARN)
	if _n > room:
		_wrap(body, "Not enough free workers: %d can be recruited now." % room, WARN)
	var ids: PackedInt32Array = CA.soldiers(c)
	var training: Array = []
	for u in ids:
		var pm: int = CA.train_permille(c, u, sim.tick)
		if pm < 1000:
			training.append([u, pm])
	# look-lk5 army: the Training heading carries how long training takes (was its own line above it); trainees
	# flow TRAIN_W columns wide, 5 a row, and a long list keeps to 2 rows ("+N more" takes the last slot).
	var th := _hbox(body)
	th.name = "TrainingHead"
	_head(th, "Training (%d)   Soldiers %d" % [training.size(), ids.size()])
	_gap(th, TAKES_GAP)
	# v030-clicks 11: what training really does (aim and nerve; a recruit is not half as strong), the long form on hover
	var takes := _label(th, "Training takes %s. Recruits can fight now, trained ones fight better." % _fmt_ticks(B.TRAIN_TICKS), DIM)
	takes.name = "TrainTakes"
	takes.mouse_filter = Control.MOUSE_FILTER_PASS
	takes.tooltip_text = "Recruits can fight at once.\nTrained soldiers hit more often and hold their nerve better."
	if training.is_empty():
		_label(body, "Nobody in training.", DIM)
		return
	for tr in training:
		if B.is_crewed(int(c.mil.sol[int(tr[0])][0])):
			_label(body, "Crews of guns, vehicles, ships and planes train %s." % _fmt_ticks(B.CREW_TICKS), DIM).name = "CrewTakes"
			break
	var tf := HFlowContainer.new()
	tf.name = "Trainees"
	GameTheme.set_sep(tf, BTN_GAP)
	body.add_child(tf)
	var a = _army()
	var shown := training.size() if training.size() <= TRAIN_ROWS else TRAIN_ROWS - 1
	for i in shown:
		var u: int = training[i][0]
		var l := _label(tf, "%s  %d%%" % [_unit_name(a, u, c), int(training[i][1]) / 10])
		l.name = "Train_%d" % u
		GameTheme.set_min(l, Vector2(TRAIN_W, 0))
	if training.size() > shown:
		_label(tf, "+%d more" % (training.size() - shown), DIM)

## A class id as a title: "machine_gunner" -> "Machine Gunner", "apc" -> "APC", "sp_artillery" -> "SP Artillery".
static func cls_title(id: String) -> String:
	var out := PackedStringArray()
	for w in id.split("_", false):
		out.append(w.to_upper() if w in ["apc", "sp", "at", "mg"] else w.capitalize())
	return " ".join(out)

func _cls_button(parent: Control, grp: ButtonGroup, i: int, st := CLS_OPEN) -> void:
	var row: Dictionary = B.CLASSES[i]
	var b := _icon_button(parent, cls_title(String(row.id)), String(row.unit))
	b.name = "Cls_%s" % row.id
	b.toggle_mode = true
	b.button_group = grp
	var lock := _locked(String(row.get("tech", "")))
	if lock == "" and st == CLS_GREY:
		lock = era_lock(B.era_of_cls(i))
	b.disabled = lock != ""
	b.tooltip_text = lock if lock != "" else _unit_tip(String(row.unit))
	b.set_pressed_no_signal(i == _cls)
	b.pressed.connect(_on_cls.bind(i))

## simp-a 12: the Recruit list shows what the colony can field now and the next step, not every unit up to tanks.
## A class is open when its era (from the techs, sim/tech.gd era()) is reached or its kit is already in the armoury
## (bought on the market); the next era's classes show greyed with what to research; later eras stay hidden.
const CLS_HIDDEN := 0
const CLS_GREY := 1
const CLS_OPEN := 2

static func cls_state(ci: int, era_now: int, kit_in: bool) -> int:
	var e := B.era_of_cls(ci)
	if e <= era_now or kit_in:
		return CLS_OPEN
	return CLS_GREY if e == era_now + 1 else CLS_HIDDEN

## "Research Firearms first" for era 1 (the tech names of Tech.ERA_<n>_NODES, "or" between them).
static func era_lock(era: int) -> String:
	var ids: Array = Tech.ERA_1_NODES if era == 1 else Tech.ERA_2_NODES
	var names := PackedStringArray()
	for id in ids:
		names.append(Contract.tech_name(String(id)))
	return "Research %s first" % " or ".join(names)

## One of each kit item for class ci is in the armoury `ar` (false for a class with no kit).
static func _kit_in(ar, ci: int) -> bool:
	var kit: Array = B.kit_of_cls(ci)
	if kit.is_empty() or ar == null:
		return false
	for item in kit:
		if int(ar.total(int(item))) < 1:
			return false
	return true

## The open / greyed state of every class packed in one int (the signature: a new tech or kit rebuilds the list).
func _open_mask(c) -> int:
	var era_now := Tech.era_of(c)
	var ar = CA.arms_of(c)
	var h := era_now
	for i in B.CLASSES.size():
		h = h * 3 + cls_state(i, era_now, _kit_in(ar, i))
		h &= 0x3fffffffffff
	return h

## My first finished vehicle depot id, -1 none (vehicle classes recruit there).
func _depot() -> int:
	for bd in _colony().buildings:
		if B.is_depot(bd):
			return int(bd.id)
	return -1

func _on_bar(id: int) -> void:
	_bar = id
	_refresh(true)

func _on_cls(i: int) -> void:
	_cls = i
	_rec_why = ""
	_refresh(true)

func _on_n(d: int) -> void:
	_n = clampi(_n + d, 1, B.RECRUIT_MAX_PER_CMD)
	_refresh(true)

func _on_recruit() -> void:
	if sim == null:
		return
	var at := _bar
	if B.is_port_cls(_cls):
		var pr := _port_row(rows_for(_cls, ports()))
		at = int(pr.bid) if not pr.is_empty() else -1
	elif B.is_depot_cls(_cls):
		at = _depot()
	if at < 0:
		return
	_rec_snap = (sim.events as Array).duplicate()
	_rec_why = ""
	_rec_pressed = true
	command.emit(Commands.recruit(sim.tick, at, String(B.CLASSES[_cls].id), _n))

# --- navy-n8: warships at a dock / harbour (home or outpost claim) -------------------------------------------------

## My finished docks and harbours (home and outposts), building order: [{bid, kind, name, ob, fuel}]. name = the
## transport registry's port name ("Dock 1", "Harbour 2", the Boat lines window's names) plus where it stands ("home"
## or "outpost N", N = the outpost's place in Outposts.claims_of); fuel = FUEL goods it can hand out now
## (CA._port_fuel: the outpost's store, or the colony's free stock), the same number the sim's recruit checks.
func ports() -> Array:
	var out: Array = []
	if sim == null:
		return out
	var c = _colony()
	if c == null:
		return out
	var tr = sim.get("transport")
	var claims: Array = Outposts.claims_of(c) if "buildings" in c else []
	var counts := {}
	for bd in c.buildings:
		var kind := String(bd.get("kind", ""))
		if kind != "dock" and kind != "harbour" and kind != "airport":   # navy-n9: airports train planes
			continue
		counts[kind] = int(counts.get(kind, 0)) + 1
		if not bool(bd.get("done", false)):
			continue
		var ob := 0
		var nm := ""
		var pid: int = tr.port_of_building(int(bd.id)) if tr != null else 0
		if pid != 0:
			ob = int(tr.ports[pid].get("ob", 0))
			nm = String(tr.port_name(pid))
		else:
			ob = CA._claim_ob(c, bd)
		if nm == "":
			nm = "%s %d" % [kind.capitalize(), int(counts[kind])]
		var where := "home"
		if ob > 0:
			where = "outpost"
			for i in claims.size():
				if int(claims[i].bid) == ob:
					where = "outpost %d" % (i + 1)
		var row := {"bid": int(bd.id), "kind": kind, "name": "%s (%s)" % [nm, where], "ob": ob,
			"fuel": CA._port_fuel(c, ob)}
		if kind == "airport":                      # navy-n9: berths (DT.PORT_BERTHS) and what holds them now
			row["pid"] = pid
			row["berths"] = int(tr.ports[pid].get("berths", 0)) if pid != 0 else 0
			# navy-n13: freight vessels AND planes share an airport's berths: the sim's own count (Air.berth_refusal)
			row["taken"] = int(tr.berths_taken(sim, pid)) if pid != 0 else 0
		out.append(row)
	return out

## The chosen port row ({} = none); an unknown _port falls back to the first port.
func _port_row(pts: Array) -> Dictionary:
	for pt in pts:
		if int(pt.bid) == _port:
			return pt
	return pts[0] if not pts.is_empty() else {}

## A ship class is shown (and pickable) when I have a finished dock or harbour; planes never (they need an airport).
static func ship_open(ci: int, pts: Array) -> bool:
	return B.is_port_cls(ci) and B.is_ship_cls(ci) and not B.is_air_cls(ci) and not rows_for(ci, pts).is_empty()

## navy-n9: a plane class is shown (and pickable) when I have a finished airport (home or outpost claim).
static func plane_open(ci: int, pts: Array) -> bool:
	return B.is_port_cls(ci) and B.is_air_cls(ci) and not rows_for(ci, pts).is_empty()

## navy-n9: the port rows class ci can be picked at: airports for a plane, docks and harbours for a ship (the dock row
## of a harbour-only ship stays, so the sim's own "that is not a harbour of yours" shows on it).
static func rows_for(ci: int, pts: Array) -> Array:
	var air := B.is_air_cls(ci)
	var out: Array = []
	for pt in pts:
		if (String(pt.kind) == "airport") == air:
			out.append(pt)
	return out

func _first_ship(pts: Array) -> int:
	for i in B.CLASSES.size():
		if (ship_open(i, pts) or plane_open(i, pts)) and _locked(String(B.CLASSES[i].get("tech", ""))) == "":
			return i
	return 0

## FUEL goods n ships of class ci take from their port's store (barracks.gd fuel_goods_of_cls, the sim's sum).
static func ship_fuel(ci: int, n: int) -> int:
	return n * B.fuel_goods_of_cls(ci, Supply.FUEL_PER_GOOD)

## Why the sim would refuse n of port class ci at port row pt, in the sim's own words ("" = it would go): the
## building rule (B.depot_refusal: "that is not a harbour of yours") then the fuel (B.E_FUEL), in recruit's order.
## navy-n9: a plane then checks the airport is registered (B.E_PORT_OPEN) and its berths (Air.berth_refusal's rule
## and text, B.E_PORT_FULL: "that airport has no free berth (3 of 3 taken)") before the fuel, as ColonyArmy.recruit.
static func port_refusal(ci: int, pt: Dictionary, n: int) -> String:
	if pt.is_empty():
		return B.E_PORT % " or ".join(PackedStringArray(B.depot_kinds(ci)))
	var e := B.depot_refusal(ci, {"kind": String(pt.kind), "done": true})
	if e != "":
		return e
	if B.is_air_cls(ci):
		if int(pt.get("pid", 0)) == 0:
			return B.E_PORT_OPEN % "airport"
		var taken := int(pt.get("taken", 0))
		var cap := int(pt.get("berths", 0))
		if taken + n > cap:
			return B.E_PORT_FULL % ["airport", taken, cap]
	var need := ship_fuel(ci, n)
	if int(pt.fuel) < need:
		return B.E_FUEL % [need, int(pt.fuel)]
	return ""

## The Ships section: patrol boat, landing craft, destroyer (never a plane), once a dock or harbour is finished.
func _build_ships(cg: ButtonGroup, pts: Array) -> void:
	if pts.is_empty():
		return
	var sr: HFlowContainer = null
	for i in B.CLASSES.size():
		if not ship_open(i, pts):
			continue
		if sr == null:
			sr = _section("Ships (built at a Dock or Harbour)", "Ships")
		_cls_button(sr, cg, i, CLS_OPEN)

## navy-n9: the Planes section: scout plane, fighter, bomber, air transport, once an airport is finished.
func _build_planes(cg: ButtonGroup, pts: Array) -> void:
	var pr: HFlowContainer = null
	for i in B.CLASSES.size():
		if not plane_open(i, pts):
			continue
		if pr == null:
			pr = _section("Planes (built at an Airport)", "Planes")
		_cls_button(pr, cg, i, CLS_OPEN)

## The port picker and what the ships take from that port's store (shown while a ship class is picked); a plane gets
## the airport picker and its berths line ("Berths: 1 of 3 taken.") above the fuel line.
func _build_port_fuel(pts: Array, why: String) -> void:
	var pr := _port_row(pts)
	if not pr.is_empty():
		_port = int(pr.bid)
	var row := HFlowContainer.new()
	row.name = "Ports"
	GameTheme.set_sep(row, BTN_GAP)
	body.add_child(row)
	var air := B.is_air_cls(_cls)
	_label(row, "Airport:" if air else "Port:", HEADING)
	var g := ButtonGroup.new()
	for pt in pts:
		var b := _small_button(row, String(pt.name), Vector2.ZERO)
		b.name = "Port_%d" % int(pt.bid)
		b.toggle_mode = true
		b.button_group = g
		b.set_pressed_no_signal(int(pt.bid) == _port)
		b.tooltip_text = "%d fuel in this port's store" % int(pt.fuel) if not air else \
			"%d fuel in this airport's store, %d of %d berths taken" % [int(pt.fuel), int(pt.get("taken", 0)),
			int(pt.get("berths", 0))]
		b.pressed.connect(_on_port.bind(int(pt.bid)))
	if pr.is_empty():
		return
	if air:
		var full := int(pr.get("taken", 0)) + _n > int(pr.get("berths", 0))
		var bl := _wrap(body, "Berths: %d of %d taken." % [int(pr.get("taken", 0)), int(pr.get("berths", 0))],
			WARN if full else DIM)
		bl.name = "PortBerths"
	var need := ship_fuel(_cls, _n)
	var fl := _wrap(body, "Fuel: takes %d from %s's store (%d there)." % [need, String(pr.name).get_slice(" (", 0),
		int(pr.fuel)], DIM if why == "" else WARN)
	fl.name = "PortFuel"
	if why != "":
		var wl := _wrap(body, why, WARN)
		wl.name = "PortWhy"

func _on_port(bid: int) -> void:
	_port = bid
	_rec_why = ""
	_refresh(true)

## The sim's refusal for my last Recruit press: the newest "Can't recruit: ..." event to me (or everyone) posted
## after it (sim.gd "recruit": event("Can't recruit: %s." % e, _acting)). "" = none yet. sim.events drops its oldest
## entries (max 20), so the press-time copy is lined up by its longest tail that starts the list now.
func recruit_refusal() -> String:
	if sim == null or not _rec_pressed:
		return ""
	var ev: Array = sim.events
	var to = sim.get("event_to")
	var n := _rec_snap.size()
	var from := ev.size()
	for d in n + 1:
		var k := n - d
		if k <= ev.size() and _rec_snap.slice(d) == ev.slice(0, k):
			from = k
			break
	for i in range(ev.size() - 1, from - 1, -1):
		var m := String(ev[i])
		var tgt := int(to[i]) if to is Array and i < (to as Array).size() else -1
		if m.begins_with("Can't recruit: ") and (tgt == -1 or tgt == me):
			return m
	return ""

func _on_place(kind: String) -> void:
	place.emit(kind)
	close()

# --- Squads ---------------------------------------------------------------------------------------

func _my_squads() -> Array:
	var out: Array = []
	var a = _army()
	if a == null:
		return out
	for s in a.squads.n:
		if _mine(s):
			out.append(s)
	return out

func _build_squads() -> void:
	var a = _army()
	var sqs := _my_squads()
	if sqs.is_empty():
		_head(body, "No squads")
		_wrap(body, "Recruit at a Barracks: squads are melee, ranged or medic.", DIM)
		return
	var top := _hbox(body)
	_label(top, "%d squad%s" % [sqs.size(), "" if sqs.size() == 1 else "s"], HEADING)
	var all := _small_button(top, "Select all", Vector2.ZERO)
	all.name = "SelectAll"
	all.pressed.connect(_on_select.bind(sqs.duplicate()))
	_help_card(STANCE_HELP, "StanceHelp")
	var c = _colony()                    # null: they came down from orbit, and what needs a town is left out
	if c != null:
		_build_pick_row()
	var sq = a.squads
	for s in sqs:
		var mem: PackedInt32Array = sq.members[s]
		var mor := 0
		for u in mem:
			mor += int(a.morale[u])
		mor = mor / maxi(1, mem.size()) * 100 / AD.MORALE_MAX
		var op := int(sq.op[s])
		var order: String = SquadChips.op_word(op)
		var sel := _selected.has(s)
		var hl := _label(body, "%sSquad %d   %d men   morale %d%%   %s%s" % ["> " if sel else "", s + 1, mem.size(), mor,
			order, "   (hungry)" if int(sq.hungry[s]) != 0 else ""], HEADING if not sel else GOOD)
		hl.name = "Squad_%d" % s
		var pr := HFlowContainer.new()
		GameTheme.set_sep(pr, BTN_GAP)
		body.add_child(pr)
		var fg := ButtonGroup.new()
		for f in AD.FORMS.size():
			var b := _small_button(pr, String(AD.FORMS[f].id).capitalize(), Vector2.ZERO)
			b.name = "Form_%d_%d" % [s, f]
			b.toggle_mode = true
			b.button_group = fg
			b.set_pressed_no_signal(int(sq.form[s]) == f)
			b.pressed.connect(_on_set.bind(s, "formation", f))
		_gap(pr, 4)
		var stg := ButtonGroup.new()
		for k in STANCE_NAMES.size():
			var b := _small_button(pr, STANCE_NAMES[k], Vector2.ZERO)
			b.name = "Stance_%d_%d" % [s, k]
			b.toggle_mode = true
			b.button_group = stg
			b.set_pressed_no_signal(int(sq.stance[s]) == k)
			b.tooltip_text = STANCE_HELP[k]
			b.pressed.connect(_on_set.bind(s, "stance", k))
		_gap(pr, 4)
		var sb := _small_button(pr, "Select", Vector2.ZERO)
		sb.name = "Select_%d" % s
		sb.pressed.connect(_on_select.bind([s]))
		if c == null:
			pass
		elif _confirm == s:
			var y := _small_button(pr, "Discharge %d?" % mem.size(), Vector2.ZERO)
			y.name = "Confirm_%d" % s
			y.add_theme_color_override(&"font_color", WARN)
			y.pressed.connect(_on_discharge.bind(s))
			var no := _small_button(pr, "Keep", Vector2.ZERO)
			no.name = "Cancel_%d" % s
			no.pressed.connect(_on_confirm.bind(-1))
		else:
			var d := _small_button(pr, "Discharge", Vector2.ZERO)
			d.name = "Discharge_%d" % s
			d.tooltip_text = "Send these soldiers back to work (they lose rank and experience)"
			d.pressed.connect(_on_confirm.bind(s))
		if c != null:
			_build_kit_row(s)
		for i in mini(mem.size(), SOLDIER_ROWS):
			var u: int = mem[i]
			var bits := PackedStringArray([_unit_name(a, u, c), String(B.RANK_NAMES[clampi(int(a.rank[u]), 0, 3)]).capitalize(),
				"%d/%d hp" % [int(a.hp[u]) / 1000, int(a.hpmax[u]) / 1000]])
			var w: int = a.wound(u)
			if w > 0 and w < WOUND_NAMES.size():
				bits.append(WOUND_NAMES[w])
			if c != null and c.mil != null and c.mil.sol.has(u):
				var pm: int = CA.train_permille(c, u, sim.tick)
				bits.append("trained" if pm >= 1000 else "training %d%%" % (pm / 10))
			if int(a.state[u]) == AD.St.DOWNED:
				bits.append("down")
			elif int(a.state[u]) == AD.St.ROUT:
				bits.append("fleeing")
			var l := _label(body, "    " + "   ".join(bits), WARN if w > 0 else null)
			l.name = "Soldier_%d" % u
		if mem.size() > SOLDIER_ROWS:
			_label(body, "    +%d more" % (mem.size() - SOLDIER_ROWS), DIM)

func _on_set(s: int, key: String, value: int) -> void:
	if sim == null:
		return
	command.emit(CommandsArmy.squad_set(sim.tick, s, key, value))

func _on_select(ids: Array) -> void:
	select_squads.emit(ids)
	close()

func _on_confirm(s: int) -> void:
	_confirm = s
	_refresh(true)

func _on_discharge(s: int) -> void:
	_confirm = -1
	var a = _army()
	if sim == null or a == null or not a.squads.is_live(s):
		_refresh(true)
		return
	var ids: Array = []
	for u in (a.squads.members[s] as PackedInt32Array):
		ids.append(u)
	command.emit(Commands.discharge(sim.tick, ids, s))
	_refresh(true)

# --- Supply ---------------------------------------------------------------------------------------

func _build_supply() -> void:
	var a = _army()
	var sup = a.get("supply") if a != null else null
	var t: int = sim.tick
	_head(body, "Squads")
	var sqs := _my_squads()
	if sqs.is_empty():
		_label(body, "No squads.", DIM)
	for s in sqs:
		var mem: PackedInt32Array = a.squads.members[s]
		var am := 0
		var amx := 0
		for u in mem:
			am += int(a.ammo[u])
			amx += int(a.ammomax[u])
		var bits := PackedStringArray(["Squad %d" % (s + 1)])
		var out := false
		if sup != null:
			var dl: int = sup.days_left(s, t)
			bits.append("food %d.%d days" % [dl / 100, dl % 100 / 10])
			out = sup.is_out(s, t)
			bits.append("OUT OF SUPPLY" if out else ("in the field" if sup.is_away(s) else "at home"))
		bits.append("ammo %d/%d" % [am, amx] if amx > 0 else "no ranged ammo needed")
		var l := _label(body, "   ".join(bits), WARN if out else null)
		l.name = "Supply_%d" % s
	if _colony() == null:
		return
	_head(body, "Turrets")
	var n := 0
	if sup != null:
		for key in sup._tu_keys:
			if sup.row_pid(key) != me:
				continue
			n += 1
			var tl: Vector2i = sup.row_tile(key)
			var amt: int = sup.turret_amount(key, "ammo")
			var ok: bool = sup.can_fire(key)
			var l := _label(body, "Turret at %d, %d   ammo %d/%d%s" % [tl.x, tl.y, amt, Supply.TURRET_AMMO_CAP,
				"" if ok else "   cannot fire"], null if ok else WARN)
			l.name = "Turret_%d" % key
	if n == 0:
		_label(body, "No turrets. Gun turrets need ammo carried from your stores.", DIM)

# --- Raids ----------------------------------------------------------------------------------------

var _raid_times: Array = []      # [time label, raid id or -1, civ id or -1]: ticks once a second, no rebuild
var _raid_sec := -1

func _build_raids() -> void:
	var rd = sim.get("raids")
	var n := 0
	_raid_times = []
	_raid_sec = sim.tick / AD.TPS
	_head(body, "Raids on your colony")
	for info: Dictionary in CivHosts.trips(sim, me):
		n += 1
		_host_row(info)
	if rd != null:
		for r in rd.raid_count():
			var q: int = r * Raids.R_N
			if int(rd.raids[q + Raids.R_PID]) != me:
				continue
			var info: Dictionary = rd.raid_info(int(rd.raids[q + Raids.R_ID]))
			if info.is_empty():
				continue
			if int(info.state) == Raids.RS_LEAVING:
				continue
			n += 1
			var kinds := PackedStringArray()
			for k in info.kinds:
				if int(info.kinds[k]) > 0:
					kinds.append("%d %s" % [int(info.kinds[k]), String(k).trim_prefix("bandit_")])
			var l := _label(body, _raid_text(info), WARN)
			l.name = "Raid_%d" % int(info.id)
			_raid_times.append([l, int(info.id), -1])
			if not kinds.is_empty():
				_label(body, "    " + ", ".join(kinds), DIM)
	if n == 0:
		_label(body, "No raids coming.", GOOD)
	_build_towns()
	if rd != null:
		var camps := _camps_alive(rd)
		_head(body, "Bandit camps")
		_label(body, "%d camp%s in the world. Raids grow with your wealth; soldiers scare them off." %
			[camps, "" if camps == 1 else "s"], DIM)

## war-l6: the towns I took: a choice that is still mine, and every town I keep, the ones that need more soldiers in red.
static func town_rows(sim, me: int) -> Array:
	var out: Array = []
	var h = sim.get("held_towns")
	if h == null or not h.has_state():
		return out
	for sid in h.asks_of(me):
		out.append({"sid": sid, "warn": true, "text": "%s: loot it or keep it? You have to choose." % sim.civs.sets[sid].name})
	var men: Dictionary = h.guards(sim)   # one look at the army for all of them
	for sid in h.towns_of(me):
		var f: Dictionary = h.info(sim, sid, men)
		var short: bool = int(f.men) < int(f.need)
		var say := "%s: %s. %d soldier%s there, %d needed." % [f.town, f.word, f.men, "" if int(f.men) == 1 else "s", f.need]
		if f.rise:
			say = "%s: its people are fighting you!" % f.town
		elif short:
			say += " Send %d more." % (int(f.need) - int(f.men))
		if f.warn and not f.rise:
			say += " They rise again in less than a quarter of a day!" if f.again else " They rise in less than a day!"
		out.append({"sid": sid, "warn": short or bool(f.warn) or bool(f.rise), "text": say})
	return out

func _build_towns() -> void:
	var rows := town_rows(sim, me)
	if rows.is_empty():
		return
	_head(body, "Towns you took")
	for e: Dictionary in rows:
		var row := _hbox(body)
		row.name = "Town_%d" % int(e.sid)
		_wrap(row, e.text, WARN if e.warn else null).name = "TownLine"
		var id := int(e.sid)
		var b := _small_button(row, "Show", Vector2.ZERO)
		b.name = "TownShow"
		b.pressed.connect(func():
			close()
			show_town.emit(id))

static func _camps_alive(rd) -> int:
	var camps := 0
	for c in rd.camp_count():
		if rd.camp_alive(c):
			camps += 1
	return camps

func _raid_text(info: Dictionary) -> String:
	var st := int(info.state)
	var when := "arrives in %s" % Contract.game_span(int(info.arrive) - sim.tick) if st == Raids.RS_MARCH else (
		"at the edge of your colony" if st == Raids.RS_ARRIVED else "attacking now")
	return "%d bandits from the %s   %s" % [int(info.units), _compass(info["from"], info["target"]), when]

## The times on the Raids tab, once a second.
func _tick_raids() -> void:
	if _raid_times.is_empty() or sim.tick / AD.TPS == _raid_sec:
		return
	_raid_sec = sim.tick / AD.TPS
	for e: Array in _raid_times:
		var info: Dictionary = sim.raids.raid_info(e[1]) if e[1] >= 0 else sim.civ_war.host_info(e[2])
		if not info.is_empty():
			e[0].text = _raid_text(info) if e[1] >= 0 else host_when(info, sim.tick)

## war-l2: a civ's soldiers coming for me: who, how many, from where, when, which kinds, what they are after.
## The bar on the left is the civ's own colour, as on its towns, its tents and its flag.
func _host_row(info: Dictionary) -> void:
	var cid := int(info.civ)
	var st := int(info.state)
	var row := HBoxContainer.new()
	row.name = "Host_%d" % cid
	GameTheme.set_sep(row, 5)
	body.add_child(row)
	var bar := ColorRect.new()
	bar.color = CivHosts.color(sim, cid)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(bar, Vector2(3, 0))
	row.add_child(bar)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_sep(col, 1)
	row.add_child(col)
	var coming := st <= CivWar.St.HERE
	var who := _wrap(col, "%s: %d soldier%s, from their town %d tiles %s" % [Contract.civ_title(sim, cid, MeView.trade(sim, me)), int(info.soldiers),
		"" if int(info.soldiers) == 1 else "s", host_tiles(info), _compass(info["from"], info["target"])], WARN if coming else null)
	who.name = "Who"
	var when := _wrap(col, host_when(info, sim.tick), WARN if coming else null)
	when.name = "When"
	_raid_times.append([when, -1, cid])
	var kinds := PackedStringArray()
	for k in info.kinds:
		if int(info.kinds[k]) > 0:
			kinds.append(kind_count(int(info.kinds[k]), String(k)))
	if not kinds.is_empty():
		_wrap(col, ", ".join(kinds), DIM).name = "Kinds"
	_wrap(col, host_want(info, sim), DIM).name = "Want"
	if coming and CivHosts.is_met(sim, me, cid):       # nobody can write to a civilization they have not met
		var pb := _small_button(row, "Make peace", Vector2(64, 16))
		pb.name = "MakePeace"
		pb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		pb.pressed.connect(func(): make_peace.emit(cid))

## "1 swordsman", "27 swordsmen", "9 riders", "20 militia".
static func kind_count(n: int, id: String) -> String:
	var nm := id.replace("_", " ")
	if n != 1 and nm != "militia":
		nm = nm.trim_suffix("man") + "men" if nm.ends_with("man") else nm + "s"
	return "%d %s" % [n, nm]

static func host_tiles(info: Dictionary) -> int:
	return maxi(absi(Defs.wrap_dx(int(info["from"][0]), int(info["target"][0]))), absi(int(info["from"][1]) - int(info["target"][1])))

## The same clock and words as their letter and the label on the map (CivWar._march_time).
static func host_when(info: Dictionary, t: int) -> String:
	var sea := info.has("sea")             # war-l7
	match int(info.state):
		CivWar.St.MUSTER:
			if int(info.launch) > t:
				return ("Arming, comes by sea in %s" if sea else "Arming, marches in %s") % CivWar._march_time(int(info.launch) - t)
			return "Armed and ready to march"
		CivWar.St.MARCH: return ("Coming by sea, arrives in %s" if sea else "On the march, arrives in %s") % CivWar._march_time(int(info.arrive) - t)
		CivWar.St.HERE: return "Landing craft off your coast" if sea and int(info.sea.phase) == CivWar.Landing.Ph.IN else "Attacking now"
		CivWar.St.LEAVE when int(info.aim) == CivWar.Aim.RETAKE: return "Leaving the town"
		CivWar.St.LEAVE: return "Leaving your outpost" if int(info.aim) == CivWar.Aim.OUTPOST else "Leaving your colony"
	return "On the way home, back in %s" % CivWar._march_time(int(info.arrive) - t)

static func host_want(info: Dictionary, sim = null) -> String:
	var st := int(info.state)
	if st == CivWar.St.LEAVE or st == CivWar.St.HOME:
		var got := PackedStringArray()
		for r in info.loot:
			var i := int(r) if r is int else Defs.RES_IDS.find(r)
			if int(info.loot[r]) > 0:
				got.append("%d %s" % [int(info.loot[r]), Defs.RES_NAMES[i] if i >= 0 and i < Defs.RES_NAMES.size() else str(r)])
		return "They carry off %s." % ", ".join(got) if not got.is_empty() else "They carry nothing off."
	var want := CivWar.CivSiege.want(int(info.aim))
	if int(info.aim) == CivWar.Aim.RETAKE and sim != null:   # (which of his towns)
		want = CivWar.CivSiege.want(int(info.aim), sim.held_towns.target_town({"cid": int(info.civ), "pid": int(info.pid), "tx": int(info.target[0]), "ty": int(info.target[1])}))
	if want != "":
		return want + " Make peace with them and they turn back."
	if int(info.aim) == CivWar.Aim.DEMAND:
		return "They want a deal. Make peace with them and nobody marches."
	return "They want what is in your stores. Make peace with them and they turn back."

## 8-point compass word for where `from` lies seen from `to` (tiles; x wraps).
static func _compass(from: Array, to: Array) -> String:
	var dx := posmod(int(from[0]) - int(to[0]) + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2
	var dy := int(from[1]) - int(to[1])
	if dx == 0 and dy == 0:
		return "north"
	var names := ["east", "south-east", "south", "south-west", "west", "north-west", "north", "north-east"]
	var k := posmod(int(roundf(atan2(float(dy), float(dx)) / (PI / 4.0))), 8)
	return names[k]

# --- Relations ------------------------------------------------------------------------------------

func _build_relations() -> void:
	var rel = sim.get("relations")
	var t: int = sim.tick
	var np: int = sim.players.size()
	if rel == null:
		_label(body, "No other players.", DIM)
		return
	var on: bool = rel.pvp_on()
	var pl := _label(body, "PvP: %s" % ("ON - players can attack each other" if on else "OFF - players cannot harm each other"),
		WARN if on else GOOD)
	pl.name = "PvP"
	if on and not rel.war(t) and rel.notice_left(t) > 0:
		_label(body, "War starts in %s." % _fmt_ticks(rel.notice_left(t)), WARN)
	var mine: int = rel.protected_left(me, t)
	var ml := _label(body, "Your protection: %s" % (_fmt_ticks(mine) + " left" if mine > 0 else "none"), GOOD if mine > 0 else DIM)
	ml.name = "MyProtection"
	_head(body, "Players")
	var n := 0
	for p in np:
		if p == me:
			continue
		n += 1
		var bits := PackedStringArray([MeView.label(sim, p)])
		if not rel.has_town(p) and not rel.may_deal(me, p):
			bits.append("gone")
		else:
			if not rel.live(p):
				bits.append("no town here")
			var pact: int = rel.pact_of(me, p)     # 0 none, 1 peace, 2 alliance
			if pact > 0:
				bits.append("Allies" if pact == 2 else "Peace")
				if rel.pact_left(me, p, t) > 0:
					bits.append("ends in %s" % _fmt_ticks(rel.pact_left(me, p, t)))
			elif rel.live(p) or rel.came_pair(me, p):      # (soldiers from orbit fight without a town)
				bits.append("HOSTILE" if rel.hostile(AD.player_faction(me), AD.player_faction(p), t) else "at peace")
			var pt: int = rel.protected_left(p, t)
			if pt > 0:
				bits.append("protected %s" % _fmt_ticks(pt))
			var ss: int = rel.shield_state(p, t)
			if ss > 0 and ss < SHIELD_NAMES.size():
				bits.append(SHIELD_NAMES[ss])
			if not MeView.present(sim, p):
				bits.append("offline")
		var l := _label(body, "   ".join(bits), WARN if bits.has("HOSTILE") else null)
		l.name = "Rel_%d" % p
	if n == 0:
		_label(body, "You are alone in this world.", DIM)

# --- Defences -------------------------------------------------------------------------------------

## The rows of the Defences tab: the same defences the Build menu lists (Contract.catalog_defence, landmine apart).
static func defence_rows() -> Array:
	return Defs.catalog_army() + Contract.catalog_navy_defences()

func _build_defences() -> void:
	for row in defence_rows():
		var id := String(row.id)
		var r := _hbox(body)
		var v := VBoxContainer.new()
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		GameTheme.set_sep(v, 0)
		r.add_child(v)
		_label(v, "%s   %s" % [String(row.name), _cost_text(row.get("cost", {}))], HEADING)
		var lock := _locked(String(row.get("tech", "")))
		_wrap(v, lock if lock != "" else String(row.get("desc", "")), WARN if lock != "" else DIM)
		var b := _small_button(r, "Place", Vector2.ZERO)
		b.name = "Place_%s" % id
		b.disabled = lock != ""
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		b.pressed.connect(_on_place.bind(id))
		_scroll_gap(r)
	_build_mine_row()

## v0.2.1 L16: landmines come from the armoury (a Smithy-line item), so they are not a catalog piece with a cost.
func _build_mine_row() -> void:
	var ar = CA.arms_of(_colony())
	var n: int = ar.total(Arms.Arms.LANDMINE) if ar != null else 0
	var r := _hbox(body)
	r.name = "MineRow"
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_sep(v, 0)
	r.add_child(v)
	_label(v, "Landmine   %d in the armoury" % n, HEADING)
	_wrap(v, "Hidden from enemies until it goes off. One mine per tile, taken from the armoury." if n > 0 else
		"Order landmines in the Arms tab first.", DIM if n > 0 else WARN)
	var b := _small_button(r, "Place", Vector2.ZERO)
	b.name = "Place_landmine"
	b.disabled = n <= 0
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.pressed.connect(_on_place.bind("landmine"))
	_scroll_gap(r)

## Room at the end of a row: keeps its last button clear of the scroll bar, which is drawn over the list.
func _scroll_gap(r: Control) -> void:
	var gap := Control.new()
	gap.name = "ScrollGap"
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(gap, Vector2(10, 0))
	r.add_child(gap)

# --- Arms (v0.2.1 L16) -----------------------------------------------------------------------------

## Arms ids the colony's public workshops can make now (any built arms shop kind with the recipe's tech), id order.
func _makeable() -> Array:
	var c = _colony()
	var seen := {}
	for kind in Defs.BUILDINGS_MODERN:
		var d: Dictionary = Defs.BUILDINGS_MODERN[kind]
		if not bool(d.get("arms_shop", false)):
			continue
		if c.tech != null and not c.tech.kind_unlocked(String(kind)):
			continue
		for row in d.get("crafts", []):
			if not bool(row.get("arms", false)):
				continue
			if _locked(String(row.get("tech", ""))) != "":
				continue
			seen[int(row.out)] = true
	var out: Array = seen.keys()
	out.sort()
	return out

## The colony's arms workshops, id order: [building, public?].
func _arms_shops() -> Array:
	var out: Array = []
	for bd in _colony().buildings:
		if bool(Defs.bdef(String(bd.get("kind", ""))).get("arms_shop", false)):
			out.append(bd)
	return out

static func _item_title(item: int) -> String:
	return String(Industry.ARMS_NAMES[item]).capitalize() if item >= 0 and item < Industry.ARMS_NAMES.size() else "?"

func _build_arms() -> void:
	var c = _colony()
	var ar = CA.arms_of(c)
	_help_card([ARMS_HOWTO], "ArmsHowTo")
	# Armoury: stock by grade.
	_head(body, "Armoury")
	var any := false
	if ar != null:
		var g := GridContainer.new()
		g.name = "Stock"
		g.columns = 8
		GameTheme.set_sep(g, 2)
		body.add_child(g)
		for half in 2:
			_label(g, "Item", DIM)
			for k in Arms.GRADES:
				_label(g, GRADE_NAMES[k], DIM)
		for item in Arms.ARMS_COUNT:
			if ar.total(item) <= 0:
				continue
			any = true
			var nl := _label(g, _item_title(item))
			nl.name = "Stock_%d" % item
			GameTheme.set_min(nl, Vector2(78, 0))
			for k in Arms.GRADES:
				var v: int = ar.count(item, k)
				var gl := _label(g, "-" if Arms.is_ammo(item) and k > 0 else str(v), DIM if v == 0 else null)
				GameTheme.set_min(gl, Vector2(56, 0))   # "Standard" is ~46 art px: room for a gap before "Fine"
		if any and g.get_child_count() % 8 != 0:
			for _i in 8 - g.get_child_count() % 8:
				_label(g, "")
	if not any:
		_wrap(body, "The armoury is empty. Workshops fill it from the public order queue below.", DIM)
	# Want list: squads' loadouts still missing kit.
	var mk = c.get("arms_market")
	if mk != null:
		var want: PackedInt32Array = mk.want_list()
		var parts := PackedStringArray()
		for item in mini(want.size(), Arms.ARMS_COUNT):
			if want[item] > 0:
				parts.append("%d %s" % [want[item], B.arms_word(item, want[item])])
		if not parts.is_empty():
			var wl := _wrap(body, "Squads still need " + ", ".join(parts) + ".", WARN)
			wl.name = "WantList"
	# Public order queue.
	var qn: int = ar.queue_size() if ar != null else 0
	_head(body, "Public orders (%d/%d)" % [qn, Arms.QUEUE_CAP])
	if qn == 0:
		_label(body, "No orders: public workshops stay idle.", DIM)
	for i in mini(qn, QUEUE_ROWS):
		var row: PackedInt32Array = ar.queue_row(i)
		var r := _hbox(body)
		r.name = "Order_%d" % i
		var txt := "%d. %s" % [i + 1, _item_title(row[0])]
		var bits := PackedStringArray()
		if row[1] > 0:
			bits.append("make %d" % row[1])
		if row[2] > 0:
			bits.append("keep %d in stock (%d now)" % [row[2], ar.total(row[0])])
		var l := _label(r, "%s   %s" % [txt, ", ".join(bits)])
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var up := _small_button(r, "Up", Vector2.ZERO)
		up.name = "Up_%d" % i
		up.disabled = i == 0
		up.pressed.connect(_on_arms.bind(Cmd.OP_REORDER, i, i - 1))
		var dn := _small_button(r, "Down", Vector2.ZERO)
		dn.name = "Down_%d" % i
		dn.disabled = i == qn - 1
		dn.pressed.connect(_on_arms.bind(Cmd.OP_REORDER, i, i + 1))
		var km := _small_button(r, "Keep -", Vector2.ZERO)
		km.name = "KeepMinus_%d" % i
		km.disabled = row[2] <= 0
		km.pressed.connect(_on_arms.bind(Cmd.OP_KEEP, i, maxi(0, row[2] - 5)))
		var kp := _small_button(r, "Keep +", Vector2.ZERO)
		kp.name = "KeepPlus_%d" % i
		kp.pressed.connect(_on_arms.bind(Cmd.OP_KEEP, i, row[2] + 5))
		var x := _small_button(r, "Remove", Vector2.ZERO)
		x.name = "Remove_%d" % i
		x.pressed.connect(_on_arms.bind(Cmd.OP_REMOVE, i, 0))
		_scroll_gap(r)
	var can := _makeable()
	if can.is_empty():
		_wrap(body, "Research the Armoury and build a Smithy to make arms.", DIM)
	else:
		if not can.has(_ord_item):
			_ord_item = int(can[0])
		var ad := HFlowContainer.new()
		ad.name = "AddOrder"
		GameTheme.set_sep(ad, BTN_GAP)
		body.add_child(ad)
		_label(ad, "New order:", HEADING)
		var pv := _small_button(ad, "<", Vector2(12, 0))
		pv.name = "ItemPrev"
		pv.pressed.connect(_on_ord_item.bind(-1))
		var il := _label(ad, _item_title(_ord_item))
		il.name = "ItemName"
		GameTheme.set_min(il, Vector2(70, 0))
		il.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var nx := _small_button(ad, ">", Vector2(12, 0))
		nx.name = "ItemNext"
		nx.pressed.connect(_on_ord_item.bind(1))
		_gap(ad, 4)
		var m := _small_button(ad, "-", Vector2(12, 0))
		m.name = "OrdMinus"
		m.pressed.connect(_on_ord_n.bind(-5))
		var cl := _label(ad, "make %d" % _ord_n)
		cl.name = "OrdCount"
		var p := _small_button(ad, "+", Vector2(12, 0))
		p.name = "OrdPlus"
		p.pressed.connect(_on_ord_n.bind(5))
		_gap(ad, 4)
		var km2 := _small_button(ad, "-", Vector2(12, 0))
		km2.name = "OrdKeepMinus"
		km2.pressed.connect(_on_ord_keep.bind(-5))
		var kl := _label(ad, "keep %d" % _ord_keep)
		kl.name = "OrdKeep"
		var kp2 := _small_button(ad, "+", Vector2(12, 0))
		kp2.name = "OrdKeepPlus"
		kp2.pressed.connect(_on_ord_keep.bind(5))
		var go := _small_button(ad, "Add order", Vector2.ZERO)
		go.name = "AddOrderGo"
		go.disabled = qn >= Arms.QUEUE_CAP or (_ord_n == 0 and _ord_keep == 0)
		go.pressed.connect(_on_arms_add)
	# Workshops and what they wait for.
	var shops := _arms_shops()
	_head(body, "Workshops (%d)" % shops.size())
	if shops.is_empty():
		var row := _hbox(body)
		row.name = "NoShops"
		_label(row, "No arms workshops yet.", DIM)
		var kind := _arms_shop_kind()
		var lock := _locked(String(Defs.bdef(kind).get("tech", "")))
		_label(row, lock if lock != "" else "%s  %s" % [String(Defs.bdef(kind).get("name", kind)), _cost_text(Defs.bdef(kind).get("cost", {}))], WARN if lock != "" else DIM)
		var pb := _small_button(row, "Place arms workshop", Vector2.ZERO)
		pb.name = "PlaceArmsShop"
		pb.disabled = lock != ""
		pb.pressed.connect(_on_place.bind(kind))
	for bd in shops:
		var r := _hbox(body)
		r.name = "Shop_%d" % int(bd.id)
		var own := int(bd.get("own", 0))
		r.add_child(Marks.new(Marks.PUBLIC if own == 0 else Marks.FAMILY, FAMILY_CLOTH[absi(own) % FAMILY_CLOTH.size()]))
		var st := _shop_status(c, bd)
		var name_ := Levels.name_of(bd)
		var l := _label(r, "%s   %s   %s" % [name_, "public" if own == 0 else "family shop", st[0]], st[1])
		l.name = "ShopText_%d" % int(bd.id)
	# Arms market (L20 builds the panel; the slot is here so its node path is fixed).
	_head(body, "Market")
	if market_slot.get_child_count() == 0:
		var ml := _label(body, "Family offers and requests appear here.", DIM)
		ml.name = "MarketPending"
	body.add_child(market_slot)

## [text, colour] for a workshop row: unfinished / no workers / waiting for X / no orders / at work.
func _shop_status(c, bd: Dictionary) -> Array:
	if not bool(bd.get("done", true)):
		return ["being built", DIM]
	var w := Industry.waiting_text(bd)
	if int(bd.get("workers", 0)) <= 0:
		return ["no workers", DIM]
	if w == "no orders":
		return [w, DIM]
	if w != "":
		return [w, WARN]
	var st := Industry.status(c, bd)
	return [st if st != "" else "at work", GOOD if st == "" else WARN]

func _on_ord_item(d: int) -> void:
	var can := _makeable()
	if can.is_empty():
		return
	var i := can.find(_ord_item)
	_ord_item = int(can[posmod(i + d, can.size())])
	_refresh(true)

func _on_ord_n(d: int) -> void:
	_ord_n = clampi(_ord_n + d, 0, 500)
	_refresh(true)

func _on_ord_keep(d: int) -> void:
	_ord_keep = clampi(_ord_keep + d, 0, 500)
	_refresh(true)

func _on_arms_add() -> void:
	if sim == null or _ord_item < 0:
		return
	command.emit(Cmd.arms_add(sim.tick, _ord_item, _ord_n, _ord_keep))

## Queue row ops: reorder (a = row, b = to), keep (a = row, b = keep N), remove (a = row).
func _on_arms(op: String, a: int, b: int) -> void:
	if sim == null:
		return
	match op:
		Cmd.OP_REORDER: command.emit(Cmd.arms_reorder(sim.tick, a, b))
		Cmd.OP_KEEP: command.emit(Cmd.arms_keep(sim.tick, a, b))
		Cmd.OP_REMOVE: command.emit(Cmd.arms_remove(sim.tick, a))

# --- Class art (v0.2.1 L16) ------------------------------------------------------------------------

## Class icon: the unit's idle frame in team colour, cropped; h_px > 0 = scaled (nearest, whole steps) to about
## h_px tall. ui-left 17: every soldier is drawn at ONE scale, feet on the bottom of one box (each sprite used to pick
## its own step, so at 1920x1080 a short soldier stood 3x next to a tall one at 2x); the vehicles likewise.
## Buttons draw it unscaled (expand_icon off: an expanded icon adds nothing to a Button's minimum size, so beside text it got
## no room and vanished).
static func unit_icon(unit: String, pid: int, h_px: int = 0) -> Texture2D:
	var key := "%s|%d|%d" % [unit, pid, h_px]
	if _icons.has(key):
		return _icons[key]
	var tex: Texture2D = null
	var k := ART.sprite_index(unit)
	if k >= 0:
		var img: Image = ART.composite_rect(ART.frame_rect(k, ART.Anim.IDLE, 0, 1), ART.team_tint(pid))
		var u := img.get_used_rect()
		if u.size.x > 0 and u.size.y > 0:
			img = img.get_region(u)
			if h_px > 0:
				var most: Vector2i = _icon_group(k)
				var f := icon_step(k, h_px)
				img.resize(u.size.x * f, u.size.y * f, Image.INTERPOLATE_NEAREST)
				var box := Image.create(most.x * f, most.y * f, false, Image.FORMAT_RGBA8)
				@warning_ignore("integer_division")
				box.blit_rect(img, Rect2i(Vector2i.ZERO, img.get_size()),
					Vector2i((most.x - u.size.x) / 2 * f, (most.y - u.size.y) * f))
				img = box
			tex = ImageTexture.create_from_image(img)
	_icons[key] = tex
	return tex

## The whole-number scale a class icon is drawn at, so the tallest one is at most h_px: the same for every
## soldier, the same for every vehicle.
static func icon_step(k: int, h_px: int) -> int:
	@warning_ignore("integer_division")
	return maxi(1, h_px / maxi(_icon_group(k).y, 1))

## The widest and tallest idle sprite (px) of the recruit list's soldiers, or of its vehicles when sprite k is one.
static var _groups := {}
static func _icon_group(k: int) -> Vector2i:
	var size := ART.frame_rect(k, ART.Anim.IDLE, 0, 1).size
	if not _groups.has(size):
		var m := Vector2i.ONE
		var im: Image = ART.image()
		for row: Dictionary in B.CLASSES:
			var i := ART.sprite_index(String(row.unit))
			if i < 0:
				continue
			var r := Rect2i(ART.frame_rect(i, ART.Anim.IDLE, 0, 1))
			if Vector2(r.size) != size:
				continue
			# drawn part + the team colour's mask beside it (ART.composite_rect), without building the picture
			var a := im.get_region(r).get_used_rect()
			var b := im.get_region(Rect2i(r.position + Vector2i(ART.HW, 0), r.size)).get_used_rect()
			var u := a if not b.has_area() else (b if not a.has_area() else a.merge(b))
			m = m.max(u.size)
		_groups[size] = m
	return _groups[size]

func _icon_button(parent: Control, text: String, unit: String) -> Button:
	var b := _small_button(parent, text, Vector2.ZERO)
	var t := unit_icon(unit, me, int(ICON_ART * GameTheme.ui_scale))
	if t != null:
		b.icon = t
		b.expand_icon = false
	return b

## "1 rifle, 1 pistol (armoury: 4, 0)" for class ci's kit, or "" for none.
func _kit_text(ci: int) -> String:
	var kit: Array = B.kit_of_cls(ci)
	if kit.is_empty():
		return ""
	var ar = CA.arms_of(_colony())
	var have := PackedStringArray()
	var words := PackedStringArray()
	for item in kit:
		words.append("1 " + B.arms_word(int(item)))
		have.append(str(ar.total(int(item)) if ar != null else 0))
	return "Kit: %s   (in the armoury: %s)" % [", ".join(words), ", ".join(have)]

# --- Loadout and retrain (v0.2.1 L16) ---------------------------------------------------------------

## Foot classes a loadout / retrain can name (not crewed, not a depot vehicle), CLASSES order.
static func foot_classes() -> Array:
	var out: Array = []
	for i in B.CLASSES.size():
		if not B.is_crewed(i) and not B.is_depot_cls(i):
			out.append(i)
	return out

## "" when soldier class oc may retrain into ci, else the reason (the sim's rule, mirrored for the button).
static func retrain_why(oc: int, ci: int) -> String:
	if ci < 0 or oc < 0:
		return "pick a class"
	if oc == ci:
		return "already that class"
	if B.is_crewed(ci) or B.is_crewed(oc):
		return "crews retrain at a depot"
	if B.group_of(oc) != B.group_of(ci) and B.era_of_cls(ci) <= B.era_of_cls(oc):
		return "only within the same arm or to a later era"
	return ""

## Squad s's soldiers that can retrain into ci (ids), plus the first refusal seen.
func _retrain_ids(s: int, ci: int) -> Array:
	var a = _army()
	var c = _colony()
	var ids: Array = []
	var why := ""
	if a == null or c.mil == null:
		return [ids, "no soldiers"]
	for u in (a.squads.members[s] as PackedInt32Array):
		if not c.mil.sol.has(u):
			continue
		var w := retrain_why(int(c.mil.sol[u][0]), ci)
		if w == "":
			w = CA.retrain_block(a, u, ci)   # on a ship, or in a tower for a kind that cannot climb
		if w == "":
			ids.append(u)
		elif why == "":
			why = w
	return [ids, why]

func _loadout_ids(s: int) -> Array:
	var out: Array = []
	var c = _colony()
	if c.mil != null and c.mil.lo.has(s):
		for ci in c.mil.lo[s]:
			out.append(String(B.CLASSES[int(ci)].id))
	return out

func _build_kit_row(s: int) -> void:
	var c = _colony()
	var lr := HFlowContainer.new()
	lr.name = "Loadout_%d" % s
	GameTheme.set_sep(lr, BTN_GAP)
	body.add_child(lr)
	_label(lr, "Loadout:", HEADING)
	var view: Array = CA.loadout_view(c, _army(), s)
	if view.is_empty():
		_label(lr, "none", DIM)
	for k in view.size():
		var v: Array = view[k]
		var ci := B.cls_index(String(v[0]))
		var b := _icon_button(lr, cls_title(String(v[0])), String(B.CLASSES[ci].unit) if ci >= 0 else "")
		b.name = "Slot_%d_%d" % [s, k]
		var filled := int(v[1]) >= 0
		var need := String(v[2])
		b.add_theme_color_override(&"font_color", GOOD if filled else (WARN if need != "" else DIM))
		b.tooltip_text = ("filled" if filled else (need if need != "" else "empty: the next recruit of this class joins")) + "\nClick to remove this slot"
		b.pressed.connect(_on_slot_remove.bind(s, k))
	var add := _small_button(lr, "+ %s" % cls_title(String(B.CLASSES[_pick].id)), Vector2.ZERO)
	add.name = "SlotAdd_%d" % s
	add.disabled = view.size() >= B.LOADOUT_MAX or _locked(String(B.CLASSES[_pick].get("tech", ""))) != ""
	add.pressed.connect(_on_slot_add.bind(s))
	if not view.is_empty():
		var clr := _small_button(lr, "Clear", Vector2.ZERO)
		clr.name = "SlotClear_%d" % s
		clr.pressed.connect(_on_slot_clear.bind(s))
	_gap(lr, 4)
	var rt: Array = _retrain_ids(s, _pick)
	var rb := _small_button(lr, "Retrain %d to %s" % [(rt[0] as Array).size(), cls_title(String(B.CLASSES[_pick].id))], Vector2.ZERO)
	rb.name = "Retrain_%d" % s
	var lock := _locked(String(B.CLASSES[_pick].get("tech", "")))
	rb.disabled = (rt[0] as Array).is_empty() or lock != ""
	rb.tooltip_text = lock if lock != "" else (String(rt[1]) if (rt[0] as Array).is_empty() else
		"Takes %s; the old kit goes back to the armoury" % _fmt_ticks(B.RETRAIN_TICKS))
	rb.pressed.connect(_on_retrain.bind(s))
	for v in view:
		if int(v[1]) < 0 and String(v[2]) != "":
			_label(body, "    %s slot %s" % [cls_title(String(v[0])), String(v[2])], WARN)
			break

func _build_pick_row() -> void:
	var foot := foot_classes()
	if foot.is_empty():
		return
	if not foot.has(_pick):
		_pick = int(foot[0])
	var pr := _hbox(body)
	pr.name = "PickRow"
	_label(pr, "Class for loadouts and retraining:", HEADING)
	var pv := _small_button(pr, "<", Vector2(12, 0))
	pv.name = "PickPrev"
	pv.pressed.connect(_on_pick.bind(-1))
	var b := _icon_button(pr, cls_title(String(B.CLASSES[_pick].id)), String(B.CLASSES[_pick].unit))
	b.name = "PickName"
	b.disabled = true
	var nx := _small_button(pr, ">", Vector2(12, 0))
	nx.name = "PickNext"
	nx.pressed.connect(_on_pick.bind(1))
	var lock := _locked(String(B.CLASSES[_pick].get("tech", "")))
	if lock != "":
		_label(pr, lock, WARN)

func _on_pick(d: int) -> void:
	var foot := foot_classes()
	var i := foot.find(_pick)
	_pick = int(foot[posmod(i + d, foot.size())])
	_refresh(true)

func _on_slot_add(s: int) -> void:
	if sim == null:
		return
	var ids := _loadout_ids(s)
	if ids.size() >= B.LOADOUT_MAX:
		return
	ids.append(String(B.CLASSES[_pick].id))
	command.emit(Cmd.loadout(sim.tick, s, ids))

func _on_slot_remove(s: int, k: int) -> void:
	if sim == null:
		return
	var ids := _loadout_ids(s)
	if k >= 0 and k < ids.size():
		ids.remove_at(k)
	command.emit(Cmd.loadout(sim.tick, s, ids))

func _on_slot_clear(s: int) -> void:
	if sim != null:
		command.emit(Cmd.loadout(sim.tick, s, []))

func _on_retrain(s: int) -> void:
	if sim == null:
		return
	var rt: Array = _retrain_ids(s, _pick)
	if not (rt[0] as Array).is_empty():
		command.emit(Cmd.retrain(sim.tick, rt[0], String(B.CLASSES[_pick].id)))

# --- Helpers --------------------------------------------------------------------------------------

## "" when the tech is known (or none is needed), else "Research <name> first".
func _locked(tech: String) -> String:
	if tech == "" or sim == null:
		return ""
	var c = _colony()
	if c.tech != null and c.tech.unlocked(tech):
		return ""
	return "Research %s first" % Contract.tech_name(tech)

func _unit_name(a, u: int, c) -> String:
	if c != null and c.mil != null and c.mil.sol.has(u):
		var ci := int(c.mil.sol[u][0])
		if ci >= 0 and ci < B.CLASSES.size():
			return String(B.CLASSES[ci].id).capitalize()
	if a != null:
		var k := int(a.kind[u])
		if k >= 0 and k < AD.UNITS.size():
			return String(AD.UNITS[k].id).capitalize()
	return "Soldier"

func _unit_tip(unit: String) -> String:
	for row in AD.UNITS:
		if String(row.id) == unit:
			return "%s: %d hp, armour %d, damage %d" % [unit.capitalize(), int(row.hp), int(row.arm), int(row.dmg)]
	return unit.capitalize()

## A cost as text; `cost` is a Defs row's per-resource Array or a catalog {res id: n} Dictionary.
static func _cost_text(cost) -> String:
	var parts := PackedStringArray()
	if cost is Array:
		for i in mini((cost as Array).size(), Defs.RES_NAMES.size()):
			if int(cost[i]) > 0:
				parts.append(Contract.amount(int(cost[i]), i))
	elif cost is Dictionary:
		for r in cost:
			var i := Defs.RES_IDS.find(r)
			parts.append(Contract.amount(int(cost[r]), i) if i >= 0 else "%d %s" % [int(cost[r]), str(r)])
	return ", ".join(parts) if not parts.is_empty() else "free"

## Real time at 1x: "1h 05m", "3:07".
static func _fmt_ticks(ticks: int) -> String:
	var s := ticks / AD.TPS
	if s >= 3600:
		return "%dh %02dm" % [s / 3600, s % 3600 / 60]
	return "%d:%02d" % [s / 60, s % 60]

func _head(parent: Control, text: String) -> Label:
	return _label(parent, text, HEADING)

## A heading line and its button row, held together (HEAD_GAP) inside the body's wider ROW_GAP rhythm.
func _section(title: String, flow_name: String) -> HFlowContainer:
	var sec := VBoxContainer.new()
	sec.name = "Sec_" + flow_name
	GameTheme.set_sep(sec, HEAD_GAP)
	body.add_child(sec)
	var hh := _hbox(sec)
	hh.name = "Head"                  # the heading line (the picked class's kit joins it)
	_head(hh, title)
	var f := HFlowContainer.new()
	f.name = flow_name
	GameTheme.set_sep(f, BTN_GAP)
	sec.add_child(f)
	return f

func _hbox(parent: Control) -> HBoxContainer:
	var h := HBoxContainer.new()
	GameTheme.set_sep(h, 3)
	parent.add_child(h)
	return h

func _gap(parent: Control, art: int) -> void:
	var g := Control.new()
	GameTheme.set_min(g, Vector2(art, 1))
	parent.add_child(g)

func _small_button(parent: Control, text: String, art_min: Vector2, keep := false) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = &"GameButton"
	b.focus_mode = Control.FOCUS_NONE
	GameTheme.set_font(b, 1)
	if art_min != Vector2.ZERO:
		GameTheme.set_min(b, art_min)
	for st in _styles:
		b.add_theme_stylebox_override(st, _styles[st])
	parent.add_child(b)
	if keep:
		_small.append(b)
	return b

func _label(parent: Control, text: String, color = null) -> Label:
	var l := Label.new()
	l.text = text
	GameTheme.set_font(l, 1)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if color != null:
		l.add_theme_color_override(&"font_color", color)
	parent.add_child(l)
	return l

func _wrap(parent: Control, text: String, color = null) -> Label:
	var l := _label(parent, text, color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l

## Compact button styleboxes at the current scale (as the trade screen's), for the tabs and every row button.
func _restyle(scale: int = -1) -> void:
	if scale < 1:
		scale = GameTheme.ui_scale
	var th: Theme = root.theme
	if th == null:
		return
	_styles = {}
	for st in [&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled"]:
		var type := &"GameButton" if th.has_stylebox(st, &"GameButton") else &"Button"
		if not th.has_stylebox(st, type):
			continue
		var sb: StyleBox = th.get_stylebox(st, type).duplicate()
		sb.set_content_margin(SIDE_LEFT, 2 * scale)
		sb.set_content_margin(SIDE_RIGHT, 2 * scale)
		sb.set_content_margin(SIDE_TOP, maxf(0.0, sb.get_content_margin(SIDE_TOP) - scale))
		sb.set_content_margin(SIDE_BOTTOM, maxf(0.0, sb.get_content_margin(SIDE_BOTTOM) - 3 * scale))
		_styles[st] = sb
	for b in _small:
		for st in _styles:
			(b as Button).add_theme_stylebox_override(st, _styles[st])
	if _open:
		_refresh(true)

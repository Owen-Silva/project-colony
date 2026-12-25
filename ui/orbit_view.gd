extends CanvasLayer
## Ships in orbit over one planet, and what mine shall do: my ships on the left, the sky with the ships and the planet in
## the middle, the other player's ships and what is known of his guns on the right, the orders and one line of words below.
## Opened from the space map (a planet or a ship) and from the alarm card (Alarm, below).
##
## Looks only: everything comes from Universe.orbit_view() / orbit_why() and goes out as a command (`command`). Another
## player's ship shows its kind, name, health and task: never who or what is aboard. The shots between two rounds are
## only a picture; the ships are drawn by ui/orbit_art.gd, function by function, with a plain stand-in for one it lacks.

const GT = preload("res://ui/game_theme.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const Map = preload("res://ui/space_map.gd")
const Picker = preload("res://ui/landing_picker.gd")
const Art = preload("res://ui/space_map_art.gd")
const Inventory = preload("res://ui/inventory.gd")
const DealWords = preload("res://ui/diplo/deal_words.gd")
const MeView = preload("res://game/me_view.gd")
const Commands = preload("res://sim/commands.gd")
const Ships = preload("res://sim/space/ship.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const Drops = preload("res://sim/space/drops.gd")
const Flights = preload("res://sim/space/flights.gd")
const Routes = preload("res://sim/space/routes.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Walls = preload("res://sim/army/walls.gd")
const Defs = preload("res://sim/defs.gd")
const P = preload("res://game/art/palette.gd")

signal command(cmd: Dictionary)
signal ask_wanted(title: String, body: String, yes: String, on_yes: Callable)
## The ground opens to pick a tile: `check` (x, y) -> "" or why not, `done` takes the tile.
signal spot_wanted(what: Dictionary, check: Callable, done: Callable)
signal up_wanted(ship: int, go: Callable)      # a ship on the ground shall go up: `go` sends it
signal turn_pressed(ship: int)          # a blocked ship shall fly back
signal back_pressed                     # to where he came from
signal close_pressed                    # all space screens go

const ART := "res://ui/orbit_art.gd"
const SHOT_SHIP := 0                     # kinds of shot: 0 ship at ship, 1 ship at the ground, 2 ground launcher at a ship
const HOME := 0
const TICKS_S := 30
const CARD_W := 150
const WIDE := 480                       # art px: from here on the sky is between the two cards, below that above them
const PLANET_R := 64
const DMG := [0, 42, 84]                # a second, by kind (the plan's numbers; only for the words on running through)
const WRECK_S := 1.5
const SAY_S := 5.0
const WRECK_HP := 1500                  # a ship that is gone and had less than this was shot down, it did not land
const PROBE := Vector2i(0, 60)          # a tile to ask with before one is picked
const KINDS := ["Transport", "Fighter", "Platform"]
const DOES := ["standing by", "attacking", "blocking"]
const GOOD := Color("#5f9a3c")
const LOW := Color("#c8452f")
const BUTTONS := [["OrbitStand", "Stand by"], ["OrbitAttack", "Attack"], ["OrbitBlock", "Block"],
	["OrbitDrop", "Drop soldiers"], ["OrbitFire", "Fire at ground"], ["OrbitLift", "Pick up"], ["OrbitLand", "Land"],
	["OrbitSend", "Send to another planet"]]
const POINT := "Point at a button to see what it does."
const TAP := "Tap a button to give an order."      # a finger does not point
## The cost of a lost ship: a hero aboard always gets home (Orbit), everything else is gone.
const LOSS := "If you lose a ship, its soldiers and goods are gone. Your hero always comes home."

var root: Control
var sky: Control
var foe_box: VBoxContainer              # the other player's name and ships
var status: Label
var hint: Label
var title: Label
var sub: Label
var _top: PanelContainer
var body := -1
var uni = null
var me := 0
var why_fn := Callable()                # (cmd) -> why not, "" = yes. Not set = the sim's own word
var block_fn := Callable()              # (raw fleet row) -> do another player's ships stand in its way

var _open := false
var _col: VBoxContainer
var _tall: Control
var _mid: HBoxContainer
var _gap: Control
var _help: PanelContainer
var _left: PanelContainer
var _right: PanelContainer
var _my_list: VBoxContainer
var _extra_list: VBoxContainer
var _aim_box: VBoxContainer
var _aims: Array[Button] = []
var _my_ground: Label
var _tabs: HFlowContainer
var _foe_name: Label
var _foe_list: VBoxContainer
var _foe_none: Label
var _ground_box: VBoxContainer
var _ground: Label
var _news: Label
var _btn_row: HFlowContainer
var _btns := {}                         # node name -> Button
var _v := {}                            # Universe.orbit_view() of the last refresh
var _foe := -1
var _off := {}                          # my ships without a tick
var _aim := 0
var _plans := {}                        # button name -> {cmd, ship, why, tip}
var _tips := {}                         # button name -> the sentence below
var _over := ""                         # the button under the mouse
var _said := ""
var _said_t := 0.0
var _rows := {}                         # list -> [ids it was built for, its rows' controls]
var _t := 0.0
var _at := {}                           # ship id -> where it was drawn last, art px
var _seen := {}                         # ship id -> its row at the last refresh
var _lines: Array[String] = []          # news, newest last
var _was := ""                          # what the fight was at the last refresh
var _wrecks: Array = []                 # {kind, at, dir, t}
var _guns := {}                         # what the ground was looked at for -> the words

static var _made: Script = null
static var _has := {}
static var _looked := false

# ---------------------------------------------------------------- words

## Ticks as a clock: "2:41".
static func mmss(ticks: int) -> String:
	var sec := ceili(maxi(0, ticks) / float(TICKS_S))
	return "%d:%02d" % [sec / 60, sec % 60]

## "2,520"
static func num(n: int) -> String:
	var t := str(absi(n))
	var out := ""
	while t.length() > 3:
		out = "," + t.right(3) + out
		t = t.left(t.length() - 3)
	return ("-" if n < 0 else "") + t + out

## "3-minute warning": the sim's own time from the order to the first shot.
static func warning() -> String:
	return "%d-minute warning" % (Orbit.WARN / (60 * TICKS_S))

static func help() -> Array[String]:
	return ["Tick the ships that shall do something. Then press a button below.",
		"Attack: the other player gets a %s. Then the ships shoot at each other, for %d minutes at most." % [warning(), Orbit.ATTACK_MAX / (60 * TICKS_S)],
		"Block: his ships can't land here while yours are in the way. He gets the same warning first.",
		"Attack or Block: You need at least one fighter for that. Other ships can only help.",
		"Drop soldiers: once the shooting has started, a transport can send its soldiers down. You can order them on the ground like at home.",
		"Fire at ground: a fighter shoots at one place near your soldiers. It has %d shots." % Ships.SHOTS[Ships.Kind.FIGHTER],
		"Pick up: call your soldiers back to the place where they landed, then take them aboard again.",
		LOSS,
		"Nobody can attack a player who is not in the game. If he leaves during a fight, all shooting stops."]

static func count(n: int, one: String) -> String:
	return "%d %s%s" % [n, one, "" if n == 1 else "s"]

## What a row of Orbit.rows is now: "rest", "off", "warn", "fight", "block" or "" (nothing goes on).
static func phase_of(row: Dictionary, tick: int) -> String:
	if row.is_empty():
		return ""
	if int(row.rest) > 0:
		return "rest" if int(row.rest) > tick else ""
	if int(row.off) > 0:
		return "off"
	if int(row.warn) > 0:
		return "warn"
	if int(row.end) == 0:
		return "block"
	return "fight" if int(row.end) > tick else ""

## The line under the sky. `foe_name` = the other one of the two.
static func status_text(row: Dictionary, pid: int, foe_name: String, tick: int) -> String:
	var by_me := not row.is_empty() and int(row.by) == pid
	match phase_of(row, tick):
		"rest":
			if by_me:
				return "You can attack again in %s." % mmss(int(row.rest) - tick)
		"off":
			return "%s left the game. All shooting has stopped." % foe_name
		"warn":
			return "Shooting starts in %s.%s" % [mmss(int(row.warn)), " %s has been warned." % foe_name if by_me else ""]
		"block":
			return "Your ships block the way for %s's ships." % foe_name if by_me else "%s's ships block your way." % foe_name
		"fight":
			return "Fighting. Ends in %s at the latest." % mmss(int(row.end) - tick)
	return "Quiet up here."

## The alarm card's line for a row that is aimed at me; "" = no alarm.
static func alarm_text(row: Dictionary, who: String, planet: String, tick: int) -> String:
	match phase_of(row, tick):
		"warn":
			if int(row.end) == 0:
				return "%s's ships block the way over %s in %s." % [who, planet, mmss(int(row.warn))]
			return "%s's ships attack over %s in %s." % [who, planet, mmss(int(row.warn))]
		"block":
			return "%s's ships block the way over %s." % [who, planet]
		"fight":
			return "%s's ships attack over %s now." % [who, planet]
	return ""

## What running past a blockade costs.
static func run_text(fighters: int, platforms: int, hp: int) -> String:
	var who: Array = []
	if fighters > 0 or platforms == 0:
		who.append(count(fighters, "fighter"))
	if platforms > 0:
		who.append(count(platforms, "platform"))
	var hurt: int = (fighters * DMG[1] + platforms * DMG[2]) * Orbit.RUN_THROUGH / TICKS_S
	return "%s will shoot at you for %d seconds. That is about %s of your %s health.%s" % [" and ".join(who),
		Orbit.RUN_THROUGH / TICKS_S, num(hurt), num(hp), " Your ship will not make it." if hurt >= hp else ""]

# ---------------------------------------------------------------- the screen

func _init() -> void:
	layer = 8                                   # with the full screens: under the ground picker (9), over the travel map
	name = "OrbitView"
	root = Control.new()
	root.name = "OrbitRoot"
	GT.apply(root).rescaled.connect(func(_s: int) -> void: _fit())
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	root.visible = false
	add_child(root)
	sky = Control.new()
	sky.name = "OrbitSky"
	sky.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	sky.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sky.clip_contents = true
	sky.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sky.draw.connect(_draw_sky)
	root.add_child(sky)
	_col = VBoxContainer.new()
	_col.name = "OrbitCol"
	_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_col.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	GT.set_sep(_col, 3)
	root.add_child(_col)
	_make_head()
	_tall = _room(_col)
	_tall.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_mid = HBoxContainer.new()
	_mid.name = "OrbitMid"
	_mid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	GT.set_sep(_mid, 3)
	_col.add_child(_mid)
	_make_left()
	_gap = _room(_mid)
	_gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_make_right()
	_make_help()
	_make_foot()
	set_process(false)

func _ready() -> void:
	get_viewport().size_changed.connect(_fit)
	_fit()

func _exit_tree() -> void:
	Art.settle()

func _room(box: Control) -> Control:
	var c := Control.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(c)
	return c

func _panel(box: Control, n: String) -> PanelContainer:
	var p := PanelContainer.new()
	p.name = n
	p.theme_type_variation = &"GamePanel"
	box.add_child(p)
	return p

func _label(box: Control, n: String, text := "", wrap := false) -> Label:
	var l := Label.new()
	l.name = n
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GT.set_font(l, 1)
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(l)
	return l

func _heading(box: Control, n: String, text: String) -> Label:
	var l := _label(box, n, text)
	l.add_theme_color_override("font_color", Inventory.HEADING)
	return l

func _button(box: Control, n: String, text: String, on: Callable) -> Button:
	var b := Button.new()
	b.name = n
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = &"GameButton"
	GT.set_font(b, 1)
	b.pressed.connect(on)
	box.add_child(b)
	_size(b)
	return b

const TICK := [".......##", "......###", "#....###.", "##..###..", ".#####...", "..###....", "...#....."]

## The box of a ship that listens (on) or not; the engine's own never grows with the window's scale.
static func tick_box(on: bool) -> ImageTexture:
	var im := Image.create_empty(11, 11, false, Image.FORMAT_RGBA8)
	im.fill(P.INK)
	im.fill_rect(Rect2i(1, 1, 9, 9), P.PARCHMENT[3])
	if on:
		for y in TICK.size():
			for x in 9:
				if TICK[y][x] == "#":
					im.set_pixel(x + 1, y + 2, P.INK)
	var k := maxi(GT.ui_scale, 2)
	im.resize(11 * k, 11 * k, Image.INTERPOLATE_NEAREST)
	return ImageTexture.create_from_image(im)

## 17 art px high; in a phone's window big enough for a finger.
func _size(b: BaseButton) -> void:
	if b is CheckBox:
		b.add_theme_icon_override(&"checked", tick_box(true))
		b.add_theme_icon_override(&"unchecked", tick_box(false))
	var t := Picker.thumb(root)
	var least := 0 if b is CheckBox else 17
	GT.set_min(b, Vector2(maxi(t, 17 if b.name == &"OrbitClose" else 0), maxi(t, least)))

## This button's sentence shows in the lowest line while the mouse is on it.
func _tells(b: Button) -> void:
	var n := String(b.name)
	b.mouse_entered.connect(func():
		_over = n
		_said_t = 0.0
		_hint())
	b.mouse_exited.connect(func():
		if _over == n:
			_over = ""
			_hint())

func _make_head() -> void:
	var p := _panel(_col, "OrbitTop")
	_top = p
	var h := HBoxContainer.new()
	GT.set_sep(h, 6)
	p.add_child(h)
	_button(h, "OrbitBack", "< Back", func(): back_pressed.emit())
	title = _label(h, "OrbitTitle")
	title.theme_type_variation = &"PanelTitle"
	GT.set_font(title, 2)
	sub = _label(h, "OrbitSub")
	sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	sub.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_button(h, "OrbitHelp", "Help", func(): _show_help(not _help.visible))
	_button(h, "OrbitClose", "X", func(): close_pressed.emit())

func _scroll(box: Control) -> VBoxContainer:
	var s := ScrollContainer.new()
	s.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	s.size_flags_vertical = Control.SIZE_EXPAND_FILL
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(s)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GT.set_sep(v, 4)
	s.add_child(v)
	return v

func _list(box: Control, n: String, sep := 4) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.name = n
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GT.set_sep(v, sep)
	box.add_child(v)
	return v

func _make_left() -> void:
	_left = _panel(_mid, "OrbitLeft")
	var v := _list(_left, "OrbitLeftCol", 3)
	_heading(v, "OrbitMineHead", "Your ships")
	var s := _scroll(v)
	_my_list = _list(s, "OrbitMine")
	_extra_list = _list(s, "OrbitExtras")
	_my_ground = _label(s, "OrbitMyGround", "", true)
	_aim_box = _list(v, "OrbitAim", 2)
	_heading(_aim_box, "OrbitAimHead", "They shoot at")
	for i in 2:
		var b := _button(_aim_box, ["AimFighters", "AimTransports"][i], ["Fighters first", "Transports first"][i], _set_aim.bind(i))
		b.toggle_mode = true
		_aims.append(b)
		_tells(b)
	_tips["AimFighters"] = "Your ships shoot at ships that can shoot back first."
	_tips["AimTransports"] = "Your ships shoot at ships that carry people first."

func _make_right() -> void:
	_right = _panel(_mid, "OrbitRight")
	var v := _scroll(_right)
	_tabs = HFlowContainer.new()
	_tabs.name = "OrbitFoes"
	GT.set_sep(_tabs, 2)
	v.add_child(_tabs)
	foe_box = _list(v, "OrbitFoeBox", 3)
	_foe_name = _heading(foe_box, "OrbitFoeHead", "")
	_foe_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_foe_list = _list(foe_box, "OrbitFoeShips")
	_foe_none = _label(foe_box, "OrbitFoeNone", "No ships up here.", true)
	_ground_box = _list(v, "OrbitGroundBox", 2)
	_heading(_ground_box, "OrbitGroundHead", "On the ground")
	_ground = _label(_ground_box, "OrbitGround", "", true)
	var n := _list(v, "OrbitNewsBox", 2)
	_heading(n, "OrbitNewsHead", "News")
	_news = _label(n, "OrbitNews", "", true)

func _make_help() -> void:
	_help = _panel(_col, "OrbitHelpCard")
	_help.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_help.visible = false
	var v := _scroll(_help)
	var lines := help()
	for i in lines.size():
		_label(v, "HelpLine%d" % (i + 1), lines[i], true)

func _make_foot() -> void:
	var p := _panel(_col, "OrbitFoot")
	var v := _list(p, "OrbitFootCol", 3)
	status = _heading(v, "OrbitStatus", "")
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_btn_row = HFlowContainer.new()
	_btn_row.name = "OrbitButtons"
	GT.set_sep(_btn_row, 3)
	v.add_child(_btn_row)
	for d in BUTTONS:
		var b := _button(_btn_row, d[0], d[1], _do.bind(d[0]))
		_btns[d[0]] = b
		_tells(b)
	hint = _label(v, "OrbitHint", "", true)

func _wide() -> bool:
	return root.get_viewport().get_visible_rect().size.x / GT.ui_scale >= WIDE

func _fit() -> void:
	if root == null or not root.is_inside_tree():
		return
	var k := float(GT.ui_scale)
	root.offset_bottom = -GameMenuBar.reserve_px(root.get_viewport().get_visible_rect().size)
	_col.offset_left = 4 * k
	_col.offset_top = 4 * k
	_col.offset_right = -4 * k
	_col.offset_bottom = -4 * k
	var wide := _wide()
	_tall.visible = not wide and not _help.visible
	_gap.visible = wide
	sub.visible = wide
	title.size_flags_horizontal = Control.SIZE_FILL if wide else Control.SIZE_EXPAND_FILL
	for p in [_left, _right]:
		GT.set_min(p, Vector2(CARD_W, 0))
		p.size_flags_horizontal = Control.SIZE_FILL if wide else Control.SIZE_EXPAND_FILL
	for b in root.find_children("*", "BaseButton", true, false):
		_size(b)
	_head(root.get_viewport().get_visible_rect().size.x)
	sky.queue_redraw()

## The planet's name in large letters, or in small ones where they would push the X out of a window `px` wide.
func _head(px: float) -> void:
	var rest := _top.get_combined_minimum_size().x - title.get_combined_minimum_size().x + 8.0 * GT.ui_scale
	var large := title.get_theme_font(&"font").get_string_size(title.text, HORIZONTAL_ALIGNMENT_LEFT, -1, GT.PixelFont.size_for(GT.ui_scale, 2)).x
	var k := 2 if rest + large <= px else 1
	if int(title.get_meta(&"gt_fs")) != k:
		GT.set_font(title, k)
		title.update_minimum_size()          # or the head keeps the old width until the next drawing

func _show_help(on: bool) -> void:
	_help.visible = on
	_mid.visible = not on
	_fit()

func is_open() -> bool:
	return _open

func open(p_uni, pid: int, p_body: int) -> void:
	uni = p_uni
	me = pid
	if body != p_body or not _open:
		_foe = -1
		_off = {}
		_at = {}
		_seen = {}
		_lines = []
		_wrecks = []
		_was = ""
		_said_t = 0.0
		_over = ""
	body = p_body
	_open = true
	root.visible = true
	_show_help(false)
	set_process(true)
	_start_aim()
	refresh()

func close() -> void:
	_open = false
	set_process(false)
	root.visible = false

## Another game: nothing of the old one stays.
func reset() -> void:
	close()
	uni = null
	body = -1
	_v = {}
	_guns = {}

func _process(delta: float) -> void:
	_t += delta
	if _said_t > 0.0:
		_said_t -= delta
		if _said_t <= 0.0:
			_hint()
	for w in _wrecks:
		w.t += delta
	_wrecks = _wrecks.filter(func(w): return w.t < WRECK_S)
	sky.queue_redraw()

# ---------------------------------------------------------------- what is there

func _name(pid: int) -> String:
	return DealWords.sim_name(uni.home, pid)

func _why(cmd: Dictionary) -> String:
	return String(why_fn.call(cmd)) if why_fn.is_valid() else String(uni.orbit_why(me, cmd))

func blocks(raw: Dictionary) -> bool:
	if raw.is_empty():
		return false
	return bool(block_fn.call(raw)) if block_fn.is_valid() else Orbit.blocked(uni, raw)

## The ships that stand in the way of ship `id`: {} = none, else {who, line, cost, run_why, turn_why}.
func blockade(id: int) -> Dictionary:
	if uni == null:
		return {}
	var raw: Dictionary = uni.fleet.ship(id)
	if not blocks(raw):
		return {}
	var n := [0, 0, 0]
	var who := ""
	for r: Dictionary in uni.orbit_view(me, int(raw.to)).foes:
		if int(r.task) == Orbit.Task.BLOCK and int(uni.fleet.ship(int(r.id)).get("foe", -1)) == int(raw.pid):
			n[int(r.kind)] += 1
			who = _name(int(r.owner)) if who == "" else who
	var hp := int(uni.ship(id).hp)
	return {"who": who, "line": "%s's ships block the way." % (who if who != "" else "Another player"), "cost": run_text(n[1], n[2], hp),
		"run_why": _why(Commands.orbit_task(uni.tick, [id], Orbit.Task.RUN)),
		"turn_why": String(uni.why_launch(me, -id, uni.target() if int(raw.to) == HOME else HOME))}

## Everybody I could have to do with here: he has ships up here, a fight with me, or a town below.
func _foes() -> Array:
	var out: Array = []
	for pid in uni.home.players.size():
		if pid == me or uni.home.players[pid] == null:
			continue
		if _v.foes.any(func(r): return int(r.owner) == pid) or _v.rows.any(func(r): return pid in [int(r.by), int(r.foe)]) \
				or body in uni.planets_of(pid):
			out.append(pid)
	return out

func _row_with(pid: int) -> Dictionary:
	var best := {}
	var most := 0
	for r: Dictionary in _v.rows:
		if pid in [int(r.by), int(r.foe)]:
			var n: int = {"": 1, "rest": 2, "block": 3, "off": 4, "warn": 5, "fight": 6}[phase_of(r, uni.tick)]
			if n > most:
				most = n
				best = r
	return best

func _pick_foe(all: Array) -> void:
	if _foe in all:
		return
	_foe = -1
	var most := -1
	for pid: int in all:
		var n: int = 3 if not _row_with(pid).is_empty() else (2 if _v.foes.any(func(r): return int(r.owner) == pid) else 1)
		if n > most:
			most = n
			_foe = pid

func _ticked() -> Array:
	var out: Array = _v.ships.filter(func(r): return not _off.has(int(r.id)))
	if out.is_empty():                          # the ticked ones are gone
		_off = {}
		return _v.ships
	return out

func _ids() -> Array:
	return _ticked().map(func(r): return int(r.id))

func _start_aim() -> void:
	_aim = 0
	for r: Dictionary in uni.orbit_view(me, body).ships:
		if int(r.task) in [Orbit.Task.ATTACK, Orbit.Task.BLOCK]:
			_aim = clampi(int(uni.fleet.ship(int(r.id)).get("aim", 0)), 0, 1)
			return

# ---------------------------------------------------------------- filling it in

func refresh() -> void:
	if not _open or uni == null:
		return
	_v = uni.orbit_view(me, body)
	var foes := _foes()
	_pick_foe(foes)
	_look_back()
	_write(title, "Over %s" % uni.body_name(body))
	var row := _row_with(_foe) if _foe >= 0 else {}
	if row.is_empty() and not _v.rows.is_empty():
		row = _v.rows[0]
	var other := -1 if row.is_empty() else (int(row.foe) if int(row.by) == me else int(row.by))
	_write(status, status_text(row, me, _name(other) if other >= 0 else "", uni.tick))
	_write(sub, _sub_text(row, _name(other) if other >= 0 else ""))
	_head(root.get_viewport().get_visible_rect().size.x)
	_fill_mine()
	_fill_extras()
	_fill_tabs(foes)
	_fill_foe()
	_fill_news()
	_fill_buttons()
	_hint()

func _write(l: Label, t: String) -> void:
	if l.text != t:
		l.text = t

func _sub_text(row: Dictionary, who: String) -> String:
	var by_me := not row.is_empty() and int(row.by) == me
	match phase_of(row, uni.tick):
		"warn", "fight", "off":
			if int(row.end) == 0:
				return "Blocking %s" % who if by_me else "%s blocks you" % who
			return "Attack on %s" % who if by_me else "%s attacks you" % who
		"block":
			return "Blocking %s" % who if by_me else "%s blocks you" % who
	return ""

## The rows of `box` for `keys`: built again only when the keys change (a button may be held down). `make` (i) -> controls.
func _rows_of(box: Control, keys: Array, make: Callable) -> Array:
	var was: Array = _rows.get(box, [null, []])
	if was[0] != null and was[0] == keys:
		return was[1]
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	var made: Array = []
	for i in keys.size():
		made.append(make.call(i))
	_rows[box] = [keys.duplicate(), made]
	return made

func _kind(r: Dictionary) -> String:
	return KINDS[clampi(int(r.kind), 0, 2)]

func _does(r: Dictionary) -> String:
	return DOES[int(r.task)] if int(r.task) >= 0 and int(r.task) < DOES.size() else ""

func _my_line(r: Dictionary) -> String:
	var parts: Array = [_kind(r)]
	if bool(r.hero):
		parts.append("you are aboard")
	if int(r.people) > 0:
		parts.append(count(int(r.people), "citizen"))
	if int(r.soldiers) > 0:
		parts.append(count(int(r.soldiers), "soldier"))
	if int(r.kind) == Ships.Kind.FIGHTER:
		parts.append(count(int(r.shots), "shot") + " left")
	if _v.ground.any(func(g): return g.has("ship") and int(g.ship) == int(r.id)):
		parts.append("soldiers going down")
	else:
		parts.append(_does(r))
	return ", ".join(parts)

func _health(r: Dictionary) -> String:
	return "%s of %s" % [num(int(r.hp)), num(int(r.hp_max))]

func _fill_mine() -> void:
	var list: Array = _v.ships
	var rows := _rows_of(_my_list, list.map(func(r): return int(r.id)), func(i: int) -> Dictionary:
		var v := _list(_my_list, "OrbitShip%d" % (i + 1), 1)
		var c := CheckBox.new()
		c.name = "OrbitTick%d" % (i + 1)
		c.focus_mode = Control.FOCUS_NONE
		GT.set_font(c, 1)
		c.pressed.connect(_tick_ship.bind(int(list[i].id)))
		v.add_child(c)
		_size(c)
		_tells(c)
		var bar := Bar.new()
		v.add_child(bar)
		return {"tick": c, "bar": bar, "line": _label(v, "Line", "", true)})
	for i in list.size():
		var r: Dictionary = list[i]
		var c: CheckBox = rows[i].tick
		if c.text != String(r.name):
			c.text = String(r.name)
		c.set_pressed_no_signal(not _off.has(int(r.id)))
		_tips[String(c.name)] = "%s has %s health. A ship with a tick does what you press below." % [r.name, _health(r)]
		rows[i].bar.show_part(int(r.hp), int(r.hp_max))
		_write(rows[i].line, _my_line(r))
	_aim_box.visible = list.any(func(r): return int(r.kind) != Ships.Kind.TRANSPORT)
	for i in 2:
		_aims[i].set_pressed_no_signal(i == _aim)
	var guns := _guns_of(me, true) if body in uni.planets_of(me) else ""
	_write(_my_ground, "Your guns on the ground: %s." % guns if guns != "" else "")
	_my_ground.visible = _my_ground.text != ""

## My other ships of this planet: on the way up, leaving, on the ground, or waiting behind a blockade.
func _fill_extras() -> void:
	var list: Array = []                        # [key, words, buttons: [node, text, why, tip, what it does]]
	for r: Dictionary in uni.ships(me):
		var id := int(r.id)
		var raw: Dictionary = uni.fleet.ship(id)
		if int(r.phase) == Ships.Ph.WAY and raw.has("exit") and int(r["from"]) == body and int(raw.exit) > uni.tick:
			list.append(["leave%d" % id, "%s leaves in %s." % [r.name, mmss(int(raw.exit) - uni.tick)], []])
		elif int(r.phase) == Ships.Ph.WAY and int(r["from"]) == body and int(r.to) == body:
			list.append(["up%d" % id, "%s is going up: %s." % [r.name, mmss(int(r.end) - uni.tick)], []])
		elif int(r.phase) == Ships.Ph.LOADING and int(r["from"]) == body:
			var up := Commands.orbit_up(uni.tick, int(r.pad) if int(r.pad) > 0 else -id, body)
			if body != HOME:
				up["body"] = body            # its pad stands here, not in my home town
			list.append(["down%d" % id, "%s stands on the ground." % r.name, [["OrbitUp%d" % id, "Send up", _why(up),
				"%s goes up into orbit over %s. That takes 10 seconds." % [r.name, uni.body_name(body)], func(): up_wanted.emit(id, order.bind(up))]]])
		elif int(r.phase) == Ships.Ph.WAITING and int(r.to) == body and blocks(raw):
			var b := blockade(id)
			var back: int = uni.target() if body == HOME else HOME
			list.append(["wait%d" % id, "%s waits. %s" % [r.name, b.line], [
				["OrbitTurn%d" % id, "Turn back", b.turn_why,
					"%s flies back to %s." % [r.name, uni.body_name(back)], func(): turn_pressed.emit(id)],
				["OrbitRun%d" % id, "Run through", b.run_why, b.cost, run.bind(id)]]])
		elif int(r.held) > 0 and int(r.to) == body:
			list.append(["held%d" % id, "%s lands in %s. Until then it can be shot at." % [r.name, mmss(int(r.held))], []])
	var rows := _rows_of(_extra_list, list.map(func(e): return e[0]), func(i: int) -> Dictionary:
		var v := _list(_extra_list, "OrbitExtra%d" % (i + 1), 2)
		var l := _label(v, "Line", "", true)
		var h := HFlowContainer.new()
		GT.set_sep(h, 3)
		v.add_child(h)
		var made: Array = []
		for k in list[i][2].size():
			var b := _button(h, list[i][2][k][0], list[i][2][k][1], _extra.bind(String(list[i][2][k][0])))
			_tells(b)
			made.append(b)
		return {"line": l, "buttons": made})
	_extra_do = {}
	for i in list.size():
		_write(rows[i].line, list[i][1])
		for k in list[i][2].size():
			var e: Array = list[i][2][k]
			rows[i].buttons[k].disabled = e[2] != ""
			_tips[e[0]] = e[2] if e[2] != "" else e[3]
			_extra_do[e[0]] = e[4]

var _extra_do := {}                     # button name of a ship that is not in orbit -> what it does

func _extra(n: String) -> void:
	if _extra_do.has(n):
		(_extra_do[n] as Callable).call()

func _fill_tabs(foes: Array) -> void:
	_tabs.visible = foes.size() > 1
	var rows := _rows_of(_tabs, foes if foes.size() > 1 else [], func(i: int) -> Button:
		var pid := int(foes[i])
		var b := _button(_tabs, "OrbitFoe%d" % pid, _name(pid), func():
			_foe = pid
			refresh())
		b.toggle_mode = true
		return b)
	for i in rows.size():
		rows[i].set_pressed_no_signal(int(foes[i]) == _foe)

func _fill_foe() -> void:
	_write(_foe_name, "%s's ships" % _name(_foe) if _foe >= 0 else "Other players")
	var list: Array = _v.foes.filter(func(r): return int(r.owner) == _foe)
	var rows := _rows_of(_foe_list, list.map(func(r): return int(r.id)), func(i: int) -> Dictionary:
		var v := _list(_foe_list, "FoeShip%d" % (i + 1), 1)
		var n := _label(v, "Name", "", true)
		var bar := Bar.new()
		v.add_child(bar)
		return {"name": n, "bar": bar, "line": _label(v, "Line", "", true)})
	for i in list.size():
		var r: Dictionary = list[i]
		_write(rows[i].name, String(r.name))
		rows[i].bar.show_part(int(r.hp), int(r.hp_max))
		_write(rows[i].line, "%s, %s, %s" % [_kind(r), _health(r), _does(r)])
	_foe_list.visible = not list.is_empty()
	_foe_none.visible = list.is_empty()
	_ground_box.visible = _foe >= 0 and body in uni.planets_of(_foe)
	if _ground_box.visible:
		var guns := _guns_of(_foe, false)
		_write(_ground, guns if guns != "" else "No guns against ships seen yet.")

## "2 sky launchers, 1 AA gun": his guns against what is in the air, on ground I have seen (mine: all). They stand in
## the walls layer of his own town.
func _guns_of(pid: int, all: bool) -> String:
	var key := [body, pid, uni.tick / TICKS_S]
	if _guns.has(pid) and _guns[pid][0] == key:
		return _guns[pid][1]
	var out: Array = []
	var s = uni.bodies.get(body)
	var p = s.player(pid) if s != null else null
	if p != null and p.colony != null and p.colony.walls != null:
		var w = p.colony.walls
		var ex = null if all else MeView.explore(s, me)
		for d in [["sky_launcher", "sky launcher"], ["aa_gun", "AA gun"], ["radar_post", "radar post"]]:
			var kind: int = Walls.kind_id(d[0])
			var n := 0
			for i in (w.n if kind >= 0 else 0):
				if w.kind[i] == kind and (all or (ex != null and ex.is_explored(w.key[i] % Defs.WORLD_W, w.key[i] / Defs.WORLD_W))):
					n += 1
			if n > 0:
				out.append(count(n, d[1]))
	var text := ", ".join(out)
	_guns[pid] = [key, text]
	return text

func _tell(t: String) -> void:
	_lines.append(t)
	if _lines.size() > 4:
		_lines.pop_front()

## What changed since I last looked: a ship shot down, one that came, the shooting that starts and ends.
func _look_back() -> void:
	var now := {}
	for r: Dictionary in _v.ships + _v.foes:
		now[int(r.id)] = r
		if not _seen.is_empty() and not _seen.has(int(r.id)) and int(r.owner) != me:
			_tell("%s's ship %s is here." % [_name(int(r.owner)), r.name])
	for id: int in _seen:
		var r: Dictionary = _seen[id]
		if now.has(id) or int(r.hp) > WRECK_HP or not uni.fleet.ship(id).is_empty():
			continue
		_tell("Your ship %s was shot down." % r.name if int(r.owner) == me else "%s's ship %s was shot down." % [_name(int(r.owner)), r.name])
		if _at.has(id):
			_wrecks.append({"kind": int(r.kind), "at": _at[id], "t": 0.0})
	_seen = now
	var is_now := ""
	for r: Dictionary in _v.rows:
		var p := phase_of(r, uni.tick)
		if p == "fight" or (p != "" and is_now != "fight"):
			is_now = p
	if _was == "warn" and is_now == "fight":
		_tell("The shooting has started.")
	elif _was == "fight" and is_now in ["rest", ""]:
		_tell("The fight is over.")
	_was = is_now

func _fill_news() -> void:
	var out: Array = []
	for g: Dictionary in _v.ground:
		var left := mmss(int(g.t) - uni.tick)
		if g.has("ship"):
			out.append("Soldiers land in %s." % left)
		else:
			out.append("A shot hits the ground in %s." % left)
	out = out.slice(0, 3)
	for i in range(_lines.size() - 1, -1, -1):
		out.append(_lines[i])
	_write(_news, "\n".join(out) if not out.is_empty() else "Nothing new.")

# ---------------------------------------------------------------- the orders

static func _const(script: Script, n: String) -> String:
	return String(script.get_script_constant_map().get(n, ""))

## Is this refusal about the tile I asked with, so that another tile may do?
static func about_spot(no: String) -> bool:
	if no in [_const(Orbit, "E_TOO_FAR"), _const(Orbit, "E_TWICE")]:
		return no != ""
	var all := (Drops as Script).get_script_constant_map()
	for n: String in all:
		if n.begins_with("E_") and typeof(all[n]) == TYPE_STRING:
			var t := String(all[n])
			if no == t or (t.contains("%") and no.begins_with(t.get_slice("%", 0))):
				return true
	return false

## The first ticked ship that may do it; when none may, what the first one that is of the right kind is told.
## `more` (ship row) -> a reason the order itself does not know.
func _one(make: Callable, tip: String, spot := false, more := Callable()) -> Dictionary:
	var no := {}
	var wrong := _const(Orbit, "E_WRONG")
	for r: Dictionary in _ticked():
		var cmd: Dictionary = make.call(int(r.id))
		var w := _why(cmd)
		if spot and about_spot(w):
			w = ""
		if w == "" and more.is_valid():
			w = more.call(r)
		var p := {"cmd": cmd, "ship": r, "why": w, "tip": tip % r.name if tip.contains("%s") else tip}
		if w == "":
			return p
		if no.is_empty() or (wrong != "" and no.why == wrong and w != wrong):
			no = p
	return no

func _task(task: int, tip: String) -> Dictionary:
	var stand := task == Orbit.Task.STAND
	var cmd := Commands.orbit_task(uni.tick, _ids(), task, -1 if stand else _foe, 0 if stand else _aim)
	return {"cmd": cmd, "why": _why(cmd), "tip": tip}

func _plan(n: String) -> Dictionary:
	var now: int = uni.tick
	var who := _name(_foe) if _foe >= 0 else "a player"
	var planet: String = uni.body_name(body)
	match n:
		"OrbitStand":
			return _task(Orbit.Task.STAND, "Your ships wait here. They only shoot back at ships that attack you.")
		"OrbitAttack":
			return _task(Orbit.Task.ATTACK, "Fight %s's ships here. The shooting starts after a %s." % [who, warning()])
		"OrbitBlock":
			return _task(Orbit.Task.BLOCK, "Stand in the way of %s's ships, so that they can't land here." % who)
		"OrbitDrop":
			return _one(func(id): return Commands.orbit_drop(now, id, PROBE.x, PROBE.y),
				"The soldiers of %s go down to " + planet + ". You pick the place.", true)
		"OrbitFire":
			return _one(func(id): return Commands.orbit_fire(now, id, PROBE.x, PROBE.y),
				"%s shoots at one place near your soldiers. You pick the place.", true)
		"OrbitLift":
			var at := _drop_place()
			return _with_lost(_one(func(id): return Commands.orbit_lift(now, id, at.x, at.y), "Your soldiers on the ground come back aboard %s."))
		"OrbitLand":
			return _one(func(id): return Commands.orbit_task(now, [id], Orbit.Task.STAND), "%s lands on " + planet + ". You pick the place.", false, _no_landing)
	var to: int = uni.target() if body == HOME else HOME
	return _one(func(id): return Commands.orbit_go(now, id, to), "%s flies to " + String(uni.body_name(to)) + " and stays in orbit there.")

## Why this ship can't land here wherever I point: a platform stays up, and a load that can't start or join a town there.
## Told on the button; the ground would refuse every tile. An empty ship is asked about as its order is (Flights.place_on).
func _no_landing(r: Dictionary) -> String:
	if int(r.kind) == Ships.Kind.PLATFORM:
		return Orbit.E_STAYS
	var s = uni.bodies.get(body)
	if s == null or Manifest.pad_at(s, me).x >= 0:      # asleep: the ground tells; my own pad takes every ship
		return ""
	var load_: Dictionary = uni.fleet.ship(int(r.id)).get("load", {})
	var no: String = Manifest.put_error(s, me, Routes.BARE if load_.is_empty() else load_, PROBE, Manifest.SURE | Manifest.ROOM)
	return Flights.for_kind(int(r.kind), no)

## The pick-up `p`, with how much of what they robbed the ship has no room for.
func _with_lost(p: Dictionary) -> Dictionary:
	var s = uni.bodies.get(body)
	if p.get("why", "-") == "" and s != null and s.get("drops") != null:
		var at := _drop_place()
		var n := Drops.left_behind(s, me, Drops.row_at(s, me, at.x, at.y), uni.fleet.ship(int(p.ship.id)).get("load", {}))
		if n > 0:
			p.tip += " " + Drops.LEAVES % n
	return p

## Where my soldiers on this planet came down; (0, 0) = none are there, and the order says so.
func _drop_place() -> Vector2i:
	var s = uni.bodies.get(body)
	var d = s.get("drops") if s != null else null
	if d != null:
		for i in d.rows.size():
			if int(d.rows[i].pid) == me:
				return Vector2i(int(d.rows[i].x), int(d.rows[i].y))
	return Vector2i.ZERO

func _fill_buttons() -> void:
	_btn_row.visible = not _v.ships.is_empty()
	_plans = {}
	if not _btn_row.visible:
		return
	for d in BUTTONS:
		var p := _plan(d[0])
		_plans[d[0]] = p
		_btns[d[0]].disabled = p.why != ""
		_tips[d[0]] = p.why if p.why != "" else p.tip

func _hint() -> void:
	var t := TAP if Picker.thumb(root) > 0 else POINT
	if _said_t > 0.0:
		t = _said
	elif _over != "" and _tips.has(_over):
		t = _tips[_over]
	elif uni != null and _v.get("ships", []).is_empty():
		t = "You have no ships over %s." % uni.body_name(body)
	_write(hint, t)

func _say(t: String) -> void:
	_said = t
	_said_t = SAY_S
	_hint()

## One order goes out, or the line below says why not.
func order(cmd: Dictionary) -> void:
	var no := _why(cmd)
	if no != "":
		_say(no)
		return
	command.emit(cmd)

## Past the ships that block the way of ship `id`.
func run(id: int) -> void:
	order(Commands.orbit_task(uni.tick, [id], Orbit.Task.RUN))

func _tick_ship(id: int) -> void:
	if _off.has(id):
		_off.erase(id)
	elif _ticked().size() > 1:
		_off[id] = true
	else:
		_say("At least one ship needs a tick.")
	refresh()

func _set_aim(i: int) -> void:
	var was := _aim
	_aim = i
	var busy: Array = _ticked().filter(func(r): return int(r.task) in [Orbit.Task.ATTACK, Orbit.Task.BLOCK])
	if not busy.is_empty() and i != was:        # they are at it: told at once
		var raw: Dictionary = uni.fleet.ship(int(busy[0].id))
		var same: Array = busy.filter(func(r): return int(r.task) == int(busy[0].task)).map(func(r): return int(r.id))
		var cmd := Commands.orbit_task(uni.tick, same, int(busy[0].task), int(raw.get("foe", -1)), i)
		if _why(cmd) != "":
			_aim = was
		order(cmd)
	refresh()

func _do(n: String) -> void:
	refresh()
	var p: Dictionary = _plans.get(n, {})
	if p.is_empty():
		return
	if p.why != "":
		_say(p.why)
		return
	var planet: String = uni.body_name(body)
	match n:
		"OrbitAttack", "OrbitBlock":
			_ask(n == "OrbitAttack", p.cmd)
		"OrbitDrop":
			_spot({"title": "Where shall the soldiers land?", "ok": "Drop soldiers", "good": "Your soldiers can land here."},
				int(p.ship.id), Commands.orbit_drop)
		"OrbitFire":
			_spot({"fire": true, "title": "Where shall the shot hit?", "ok": "Fire", "good": "The shot hits here 3 seconds after you press Fire."},
				int(p.ship.id), Commands.orbit_fire)
		"OrbitLand":
			var ship := int(p.ship.id)
			spot_wanted.emit({"to": body, "ship": ship, "land": true, "title": "Pick a place to land on %s" % planet, "ok": "Land here"},
				func(x: int, y: int) -> String: return uni.landing(body, x, y, ship),
				func(at: Vector2i): command.emit(Commands.space_land(uni.tick, ship, at.x, at.y)))
		_:
			command.emit(p.cmd)

func _spot(what: Dictionary, ship: int, make: Callable) -> void:
	what.merge({"to": body, "ship": ship})
	spot_wanted.emit(what,
		func(x: int, y: int) -> String: return _why(make.call(uni.tick, ship, x, y)),
		func(at: Vector2i): command.emit(make.call(uni.tick, ship, at.x, at.y)))

func _ask(attack: bool, cmd: Dictionary) -> void:
	var who := _name(int(cmd.foe))
	var on := false
	for r: Dictionary in _v.rows:
		if int(r.by) == me and int(r.foe) == int(cmd.foe) and phase_of(r, uni.tick) in ["warn", "fight", "block"] and (int(r.end) > 0) == attack:
			on = true
	var text := "%s gets a %s. " % [who, warning()]
	if on:
		text = "Your ships do that already: these ships join them. "
	elif not attack:
		text = "%s's ships can't land here while yours are in the way. %s gets a %s. " % [who, who, warning()]
	var word := "Attack" if attack else "Block"
	ask_wanted.emit("%s %s over %s?" % [word, who, uni.body_name(body)], text + LOSS, word,
		func(): order(cmd))

# ---------------------------------------------------------------- the sky

static func _rnd(i: int, k: int) -> float:
	return float(hash(i * 7919 + k * 104729) & 0xffff) / 65536.0

## Where the cards leave room, art px.
func _free_sky() -> Rect2:
	var c: Control = _gap if _gap.is_visible_in_tree() else _tall
	if not c.is_visible_in_tree():
		return Rect2()
	return Rect2((c.global_position - sky.global_position) / GT.ui_scale, c.size / GT.ui_scale)

## Ship i of n on one side (-1 left, 1 right).
static func place_of(side: int, i: int, n: int, area: Rect2) -> Vector2:
	var cols := 1 if n <= 3 else (2 if n <= 8 else 3)
	var rows := ceili(n / float(cols))
	var step := minf(40.0, area.size.y / rows)
	var c := i / rows
	var half := area.size.x * 0.5
	var x := half * 0.52 + (c - (cols - 1) * 0.5) * minf(40.0, half / (cols + 0.3))
	var y := area.position.y + area.size.y * 0.5 + (i % rows - (rows - 1) * 0.5) * step + (6.0 if c % 2 == 1 else 0.0)
	return Vector2(area.position.x + half + side * (half - x), y).round()

func _draw_sky() -> void:
	var k := float(GT.ui_scale)
	sky.draw_rect(Rect2(Vector2.ZERO, sky.size), Map.SPACE)
	if uni == null or body < 0:
		return
	sky.draw_set_transform(Vector2.ZERO, 0.0, Vector2(k, k))
	var w := sky.size.x / k
	var h := sky.size.y / k
	for i in 130:
		var c: Color = [Map.ORBIT, Map.TEXT_DIM, Map.TEXT][i % 3]
		if i % 3 == 2 and int(_t * 0.7 + _rnd(i, 3) * 9.0) % 9 == 0:
			c = Map.TEXT_DIM
		sky.draw_rect(Rect2(floorf(_rnd(i, 1) * w), floorf(_rnd(i, 2) * h), 1, 1), c)
	var area := _free_sky()
	if not area.has_area():
		return
	var mid := Vector2(area.get_center().x, area.end.y + PLANET_R * 0.35).round()
	var b: Dictionary = uni.gal().body(body)
	if Art.ahead(b, PLANET_R):
		var tex := Art.planet(b, PLANET_R)
		sky.draw_texture(tex, (mid - tex.get_size() * 0.5).round())
	else:
		sky.draw_circle(mid, PLANET_R, Map.DISC[2])
	sky.draw_rect(Rect2(0, h - 4, w, 4), Map.SPACE)      # no strip of the planet under the lowest card
	var top := mid.y - PLANET_R
	_draw_ships(Rect2(area.position + Vector2(4, 12), Vector2(area.size.x - 8, maxf(20.0, top - 12.0 - area.position.y - 12.0))))
	_draw_ground(mid)

func _ground_at(mid: Vector2, x: int) -> Vector2:
	var dx := (posmod(x, Defs.WORLD_W) / float(Defs.WORLD_W) - 0.5) * PLANET_R * 1.1
	return (mid + Vector2(dx, -sqrt(PLANET_R * PLANET_R - dx * dx) + 5.0)).round()

func _draw_ships(area: Rect2) -> void:
	var sides := [_v.get("ships", []), _v.get("foes", [])]
	for s in 2:
		for i in sides[s].size():
			var r: Dictionary = sides[s][i]
			_at[int(r.id)] = place_of(-1 if s == 0 else 1, i, sides[s].size(), area) + Vector2(0, roundf(sin(_t * 1.2 + int(r.id)) * 1.5))
	for s in 2:
		for r: Dictionary in sides[s]:
			var dir := 1 if s == 0 else -1
			art("glow", [sky, int(r.kind), _at[int(r.id)], dir, _t])
			art("ship", [sky, int(r.kind), _at[int(r.id)], dir, _t, int(r.task)])
	_draw_fire(sides)
	for s in 2:
		for r: Dictionary in sides[s]:
			var at: Vector2 = _at[int(r.id)] + Vector2(-11, 15)
			sky.draw_rect(Rect2(at, Vector2(22, 4)), GT.INK)
			var part := clampf(int(r.hp) / float(maxi(1, int(r.hp_max))), 0.0, 1.0)
			sky.draw_rect(Rect2(at + Vector2.ONE, Vector2(maxf(1.0, roundf(20.0 * part)), 2)), Bar.paint(part))
	for x in _wrecks:
		art("wreck", [sky, x.kind, x.at, x.t / WRECK_S])

## The shots of a fight between ships.
func _draw_fire(sides: Array) -> void:
	if _v.get("rows", []).any(func(r): return phase_of(r, uni.tick) == "fight"):
		for s in 2:
			if sides[1 - s].is_empty():
				continue
			for i in sides[s].size():
				var r: Dictionary = sides[s][i]
				if DMG[int(r.kind)] == 0:
					continue
				var beat := _t * 0.9 + _rnd(int(r.id), 5)
				var p := beat - floorf(beat)
				var to: Dictionary = sides[1 - s][(int(beat) + i) % sides[1 - s].size()]
				var end: Vector2 = _at[int(to.id)]
				if p < 0.7:
					art("shot", [sky, _at[int(r.id)] + Vector2(12 if s == 0 else -12, 0), end, SHOT_SHIP, p / 0.7])
				else:
					art("hit", [sky, end, (p - 0.7) / 0.3])

func _draw_ground(mid: Vector2) -> void:
	var launchers := 0
	for pid in _guns:
		if String(_guns[pid][1]).contains("sky launcher"):
			launchers += int(String(_guns[pid][1]).get_slice(" ", 0))
	for i in mini(launchers, 5):
		art("launcher", [sky, _ground_at(mid, int(Defs.WORLD_W * (0.2 + 0.15 * i))), _t])
	for g: Dictionary in _v.get("ground", []):
		var at := _ground_at(mid, int(g.x))
		if g.has("ship"):
			var from: Vector2 = _at.get(int(g.ship), at - Vector2(0, 90))
			var p := clampf(1.0 - (int(g.t) - uni.tick) / float(Orbit.FALL), 0.0, 1.0)
			art("pod", [sky, from.lerp(at, p).round(), p])
		else:
			art("mark", [sky, at, clampf(1.0 - (int(g.t) - uni.tick) / float(Orbit.MARK), 0.0, 1.0)])

# ---------------------------------------------------------------- pictures: ui/orbit_art.gd, or a plain stand-in

func art(what: String, args: Array) -> void:
	if not _looked:
		_looked = true
		if ResourceLoader.exists(ART):
			_made = load(ART)
			for m in _made.get_script_method_list():
				_has[String(m.name)] = true
	if _has.has(what):
		_made.callv(what, args)
	else:
		callv("_ph_" + what, args)

func _ph_ship(ci: CanvasItem, kind: int, at: Vector2, dir: int, _tt: float, _todo: int) -> void:
	var size: Vector2 = [Vector2(20, 12), Vector2(18, 8), Vector2(32, 16)][kind]
	ci.draw_rect(Rect2(at - size * 0.5 - Vector2.ONE, size + Vector2.ONE * 2.0), GT.INK)
	ci.draw_rect(Rect2(at - size * 0.5, size), [Color("#c9b48a"), Color("#8aa3b8"), Color("#9a93a6")][kind])
	ci.draw_rect(Rect2(at + Vector2(dir * size.x * 0.25 - 2, -2), Vector2(4, 3)), Color("#2f4a6d"))

func _ph_glow(ci: CanvasItem, kind: int, at: Vector2, dir: int, t: float) -> void:
	if kind != Ships.Kind.PLATFORM:
		var n := 4 + int(t * 8.0) % 3
		ci.draw_rect(Rect2(at + Vector2(-dir * 11 - (n if dir > 0 else 0), -2), Vector2(n, 4)), GT.AMBER)

func _ph_shot(ci: CanvasItem, from: Vector2, to: Vector2, _kind_: int, p: float) -> void:
	var a := from.lerp(to, p).round()
	ci.draw_line(a, a + (to - from).normalized() * 6.0, GT.AMBER, 1.0)

func _ph_hit(ci: CanvasItem, at: Vector2, p: float) -> void:
	ci.draw_circle(at, 2.0 + 4.0 * p, Color(1.0, 0.85, 0.5, 1.0 - p))

func _ph_wreck(ci: CanvasItem, _kind_: int, at: Vector2, p: float) -> void:
	for i in 8:
		var d := Vector2.from_angle(i * TAU / 8.0) * (4.0 + 18.0 * p)
		ci.draw_rect(Rect2((at + d).round(), Vector2(3, 3)), Color(GT.AMBER, 1.0 - p))

func _ph_launcher(ci: CanvasItem, at: Vector2, _tt: float) -> void:
	ci.draw_rect(Rect2(at + Vector2(-3, -5), Vector2(6, 5)), GT.INK)
	ci.draw_rect(Rect2(at + Vector2(-1, -8), Vector2(2, 4)), Color("#c9b48a"))

func _ph_pod(ci: CanvasItem, at: Vector2, _p: float) -> void:
	ci.draw_rect(Rect2(at - Vector2(3, 3), Vector2(6, 6)), GT.INK)
	ci.draw_rect(Rect2(at - Vector2(2, 2), Vector2(4, 4)), GT.PAPER)

func _ph_mark(ci: CanvasItem, at: Vector2, p: float) -> void:
	ci.draw_arc(at, 3.0 + 6.0 * (1.0 - p), 0.0, TAU, 16, LOW, 1.0)

# ---------------------------------------------------------------- small parts

## A health bar.
class Bar extends Control:
	const Theme_ = preload("res://ui/game_theme.gd")
	var part := 1.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		Theme_.set_min(self, Vector2(0, 6))

	func show_part(hp: int, most: int) -> void:
		var p := clampf(hp / float(maxi(1, most)), 0.0, 1.0)
		if p != part:
			part = p
			queue_redraw()

	static func paint(p: float) -> Color:
		return Color("#5f9a3c") if p > 0.5 else (Color("#d9a03a") if p > 0.25 else Color("#c8452f"))

	func _draw() -> void:
		var k := float(Theme_.ui_scale)
		draw_rect(Rect2(Vector2.ZERO, size), Theme_.INK)
		draw_rect(Rect2(Vector2(k, k), size - Vector2(k, k) * 2.0), Color("#6b5a50"))
		draw_rect(Rect2(Vector2(k, k), Vector2(roundf((size.x - 2.0 * k) * part), size.y - 2.0 * k)), paint(part))

## The alarm card, wherever I am: "Mara's ships attack over Verdane in 3:00." and a button that opens the orbit there.
## Beside the army's card (ui/army_banner.gd), and like it hidden under full screens.
class Alarm extends PanelContainer:
	signal show_orbit(body: int)
	signal rang

	const Theme_ = preload("res://ui/game_theme.gd")
	const Picker_ = preload("res://ui/landing_picker.gd")
	const MOST := 3
	var hud = null
	var map_fn := Callable()            # () -> the minimap's Control or null: the HUD does not know where it is
	var col: VBoxContainer
	var _said: Array = []               # [[body, who, text]] as drawn
	var _tight := false                 # it has no free place in one line: it stands between the goal cards and the map
	var _key: Array = []                # what that was found out for
	var _room := INF                    # and the width it has there

	func _init() -> void:
		name = "OrbitAlarm"
		theme_type_variation = &"GameTooltip"
		mouse_filter = Control.MOUSE_FILTER_STOP
		visible = false
		col = VBoxContainer.new()
		col.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(col)

	func _process(_delta: float) -> void:
		if not _said.is_empty():
			_place()

	func tell(all: Array) -> void:
		var now := all.slice(0, MOST)
		if now != _said:
			var ids := func(list: Array) -> Array: return list.map(func(r): return [r[0], r[1]])
			var before: Array = ids.call(_said)
			var after: Array = ids.call(now)
			var fresh := after.any(func(r): return not r in before)
			_said = now
			if before == after:                  # only the clock moved: the button stays (it may be held down)
				for i in now.size():
					(col.get_child(i).get_node("Words") as Label).text = String(now[i][2])
			else:
				for c in col.get_children():
					col.remove_child(c)
					c.queue_free()
				for i in now.size():
					_row(i)
			if fresh:
				rang.emit()
		if _said.is_empty():
			visible = false
		else:
			_place()

	func _row(i: int) -> void:
		var row := HBoxContainer.new()
		row.name = "Alarm%d" % (i + 1)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		Theme_.set_sep(row, 5)
		col.add_child(row)
		var bar := ColorRect.new()
		bar.color = Color("#c8452f")
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		Theme_.set_min(bar, Vector2(3, 0))
		row.add_child(bar)
		var l := Label.new()
		l.name = "Words"
		l.text = String(_said[i][2])
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		Theme_.set_font(l, 1)
		row.add_child(l)
		var b := Button.new()
		b.name = "ShowOrbit"
		b.text = "Show orbit"
		b.theme_type_variation = &"GameButton"
		b.focus_mode = Control.FOCUS_NONE
		Theme_.set_font(b, 1)
		b.pressed.connect(show_orbit.emit.bind(int(_said[i][0])))
		row.add_child(b)

	## Where the HUD keeps such cards; under the army's card when both are up. A line too long for the window is broken.
	## The HUD lays a card that fits nowhere over the goal cards: then it goes beside them, in two lines.
	func _place() -> void:
		if hud == null:
			visible = true
			return
		var k := float(Theme_.ui_scale)
		var win := get_viewport_rect().size
		var goals: Rect2 = hud._goal_cards_rect()
		var key := [goals, win, _others(), k, _said.map(func(r): return [r[0], r[1]])]
		if key != _key:
			_key = key
			_tight = false
		var strip := _strip(goals, win, k)
		_room = strip.y - strip.x if _tight else INF
		hud.place_banner(self)                # it asks fit() for the width
		if not visible:
			return
		size = get_combined_minimum_size()
		if not _tight and goals.has_area() and goals.intersects(get_global_rect()) and strip.y - strip.x > 160.0 * k:
			_tight = true
			_room = strip.y - strip.x
			_break(_room)
			size = get_combined_minimum_size()
		if _tight:
			position = Vector2(roundf((strip.x + strip.y - size.x) / 2.0), maxf(hud._bars().x, 0.0) + 4.0 * k)
		var army: Rect2 = hud.army_banner_rect()
		if army.has_area() and army.intersects(get_global_rect()):
			position.y += army.end.y + 3.0 * k - get_global_rect().position.y
		if hud.toast_box != null and hud.toast_box.visible:     # short news stands in the same place for some seconds: under it
			var news: Rect2 = hud.toast_box.get_global_rect()
			if news.intersects(get_global_rect()):
				position.y += news.end.y + 3.0 * k - get_global_rect().position.y

	func _others() -> Array:
		var map = map_fn.call() if map_fn.is_valid() else null
		return hud.map_panel_rects() + [hud._clock_card_rect(), map.get_global_rect() if map is Control and map.is_visible_in_tree() else Rect2()]

	## Left and right end of the free strip between the goal cards and what stands on the right of them.
	func _strip(goals: Rect2, win: Vector2, k: float) -> Vector2:
		var right := win.x
		for r: Rect2 in _others():
			if r.has_area() and r.position.x > goals.end.x:
				right = minf(right, r.position.x)
		return Vector2(goals.end.x + 4.0 * k, right - 4.0 * k)

	## The HUD's word (place_banner): the widest the card may be, `w` px.
	func fit(w: float) -> void:
		_break(minf(w - 20.0 * Theme_.ui_scale, _room))

	func _break(room: float) -> void:
		for r in col.get_children():
			var tall := Vector2(0, maxi(16, Picker_.thumb(self)))
			if r.get_node("ShowOrbit").get_meta(&"gt_min", Vector2.ZERO) != tall:
				Theme_.set_min(r.get_node("ShowOrbit"), tall)
			var l: Label = r.get_node("Words")
			var full := l.get_theme_font(&"font").get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x
			var most := room - (r.get_node("ShowOrbit") as Control).get_combined_minimum_size().x - 24.0 * Theme_.ui_scale
			var broken := full > most
			var mode := TextServer.AUTOWRAP_WORD_SMART if broken else TextServer.AUTOWRAP_OFF
			if l.autowrap_mode != mode or (broken and l.custom_minimum_size.x != floorf(most)):
				l.autowrap_mode = mode
				l.custom_minimum_size.x = floorf(most) if broken else 0.0
				if broken:
					l.size = Vector2(floorf(most), l.size.y)
				l.update_minimum_size()

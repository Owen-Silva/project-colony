extends CanvasLayer
## v0.2.3 lane v023-j1: the Boat lines window (smallfix: titled by what it shows, see title_for). Opened from a finished port's building panel ("Lines" in the Port row,
## see Row below and ui/colony_hud.gd). Visual only: it reads the sim and sends Commands.line / Commands.line_del
## through `command` (main._enqueue_ui_command); the sim decides.
##   From / To      two of my ports (names: kind + number among my ports of that kind, sorted by port id)
##   Vessel         the vessel kinds the From port can base (DT.VESSELS "ports")
##   Goods          all goods (or all light goods for planes) or one resource
##   Way            both ways, there only, back only (dir 2 / 0 / 1)
##   preview        water: the real WaterRoute planner, a.berth -> b.berth, run a slice a frame, then the check of
##                  Lines.check_route the sim runs, a slice a frame too; air: AirRoute.route.
##                  "Route N tiles, about half an hour each way" (the
##                  sim's line len and Vessel.leg_ticks = len x tpt), or the sim's own refusal text
##                  ("%s." % Lines.reason_text(code, v), the very event the sim posts), checked in the sim's order
##   Open line      Commands.line(tick, a, b, v, res, dir, pts) with the planned waypoints
##   Your lines     each line: ports, vessels (sailing / docked), the last shipment (freight log) or why it stopped,
##                  and [Add boat] / [Add plane] (Commands.vessel: one more on this line, its cost and why not under
##                  it) and [Delete] (Commands.line_del)
## Fits a 320 px wide screen (scale 1) and 393 x 852 (scale 2, 196 art px): the width is min(WIDE, room).

signal command(cmd: Dictionary)
signal closed

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Contract = preload("res://ui/contract.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const EconUi = preload("res://ui/econ/econ_ui.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const AirRoute = preload("res://sim/transport/air_route.gd")
const Cargo = preload("res://sim/transport/cargo.gd")
const TradeWay = preload("res://ui/transport/trade_way.gd")
const WATER_ROUTE := "res://sim/transport/water_route.gd"

const WIDE := 230                    # art px on a wide screen
const MARGIN := 10                   # art px kept free left and right on a narrow one
const PLAN_USEC := 3000              # planner budget a frame
const CHECK_AGAIN := 3               # _check_through
const PENDING_TICKS := 60
const RED := Color(0.62, 0.12, 0.1)
const DIRS := [2, 0, 1]              # Way picker index -> dir

var root: Control
var panel: PanelContainer
var title: Label
var close_btn: Button
var grid: GridContainer
var from_pick: OptionButton
var to_pick: OptionButton
var v_pick: OptionButton
var res_pick: OptionButton
var dir_pick: OptionButton
var preview: Label
var cost_label: Label
var send_btn: Button
var list_head: Label
var list_scroll: ScrollContainer
var list_box: VBoxContainer

var sim = null
var pid := 0
var ports: Array = []                # my port records (sorted by id)
var vkinds: Array = []               # v_pick index -> vessel kind
var goods: Array = []                # res_pick index -> res id (-1 = all)
var code := -1                       # preview: -1 planning / no pick, else a Lines.R_* code
var route_pts: Array = []            # planned waypoints (Vector2i)
var route_len := 0
var eta := 0
var _plan = null
var _plan_key := ""
var _check = null                    # TradeWay.CheckJob: the planned way being followed, a piece a frame
var _check_of = null                 # the plan it belongs to
var _check_ver: Array = []           # ... and the water (TradeWay._ver_of) its answer is for
var _check_done := false
var _check_vk := 0                  # ... the vessel kind it is for
var _check_again := 0               # ... and how often it began again because the water changed under it
var _sent_until := -1
var _sent_lines := 0
var _add_sent := {}                  # line id -> [tick the wait ends, vessels it had, word]: "Add/Remove boat" pressed, not yet done
var _ports_ver := -1        # transport.version when the pickers were last compared with my ports
var _list_key := ""
var _list_cap := 150                 # art px: the list scrolls past this
var _list_h := -1
var _w := WIDE

func _init() -> void:
	layer = 12
	root = Control.new()
	root.name = "LinesPanel"
	GameTheme.apply(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(root)
	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.03, 0.06, 0.35)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(center)
	panel = PanelContainer.new()
	panel.name = "LinesBox"
	panel.theme_type_variation = &"GamePanel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	center.add_child(panel)
	var col := VBoxContainer.new()
	GameTheme.set_sep(col, 3)
	panel.add_child(col)
	var top := HBoxContainer.new()
	GameTheme.set_sep(top, 3)
	col.add_child(top)
	title = _label(top, "Boat lines", 2)
	title.theme_type_variation = &"PanelTitle"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	close_btn = _button(top, "x")
	close_btn.name = "CloseLines"
	close_btn.tooltip_text = "Close (Esc)"
	close_btn.pressed.connect(close)
	grid = GridContainer.new()
	grid.columns = 2
	GameTheme.set_sep(grid, 2)
	col.add_child(grid)
	from_pick = _pick("From", "FromPick")
	to_pick = _pick("To", "ToPick")
	v_pick = _pick("Vessel", "VesselPick")
	res_pick = _pick("Goods", "GoodsPick")
	dir_pick = _pick("Way", "WayPick")
	from_pick.item_selected.connect(func(_i): _ports_changed(true))
	to_pick.item_selected.connect(func(_i): _ports_changed(false))
	v_pick.item_selected.connect(func(_i): _vessel_changed())
	res_pick.item_selected.connect(func(_i): _restate())
	dir_pick.item_selected.connect(func(_i): _restate())
	preview = _label(col, "", 1)
	preview.name = "RoutePreview"
	preview.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	cost_label = _label(col, "", 1)
	cost_label.name = "LineCost"
	cost_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	cost_label.modulate = Color(1, 1, 1, 0.8)
	send_btn = _button(col, "Open line")
	send_btn.name = "SendLine"
	send_btn.pressed.connect(send)
	col.add_child(HSeparator.new())
	list_head = _label(col, "Your lines", 1)
	list_head.name = "LinesHead"
	list_scroll = ScrollContainer.new()
	list_scroll.name = "LinesScroll"
	list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(list_scroll)
	list_box = VBoxContainer.new()
	list_box.name = "LinesList"
	GameTheme.set_sep(list_box, 3)
	list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_scroll.add_child(list_box)
	root.resized.connect(_fit)
	visible = false

func _label(parent: Node, text: String, k: int) -> Label:
	var l := Label.new()
	l.text = text
	GameTheme.set_font(l, k)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _button(parent: Node, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = &"GameButton"
	GameTheme.set_font(b, 1)
	parent.add_child(b)
	return b

func _pick(text: String, nm: String) -> OptionButton:
	_label(grid, text, 1)
	var o := OptionButton.new()
	o.name = nm
	o.focus_mode = Control.FOCUS_NONE
	o.clip_text = true               # a long name never widens the window past a phone screen
	o.fit_to_longest_item = false
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_font(o, 1)
	grid.add_child(o)
	return o

# --- names --------------------------------------------------------------------------------------------------------

## "Dock 2": the sim's own port name (Transport.port_name, lane v023-wire), so the UI and the sim's events name a port
## the same way. "(gone)" for a removed port, "?" before the first port exists.
static func port_label(s, port_id: int) -> String:
	if s == null or s.transport == null:
		return "?"
	var nm: String = s.transport.port_name(port_id)
	return nm if nm != "" else "(gone)"

static func vessel_name(vk: int) -> String:
	return String(DT.vdef(vk).get("name", "Boat"))

## v023-wording: how a line's vessels are counted, by kind: planes are "flying" / "parked", boats "sailing" / "docked"
## (as sim/trade.gd words a caravan "flying" or "sailing" by mode).
static func motion_words(vk: int) -> Array:
	return ["flying", "parked"] if bool(DT.vdef(vk).get("air", false)) else ["sailing", "docked"]

## "1 cargo plane (0 flying, 1 parked)" / "2 river barges (1 sailing, 1 docked)".
static func fleet_text(vk: int, moving: int, still: int) -> String:
	var n := moving + still
	var w := motion_words(vk)
	return "%d %s%s (%d %s, %d %s)" % [n, vessel_name(vk).to_lower(), "" if n == 1 else "s", moving, w[0], still, w[1]]

static func res_name(r: int) -> String:
	var s := String(Defs.RES_NAMES[r]) if r >= 0 and r < Defs.RES_NAMES.size() else "?"
	return s.capitalize() if s.length() > 0 else s

## lane simp-c (review "boat ETA ticks"): a boat time in the HUD clock's game hours and days ("about half an hour",
## "about 3 hours", "about 1 day 4 hours"), the same clock the top bar shows (Defs.DAY_TICKS = 24 game hours). The
## clock runs day and night at different speeds, so this is the day's average hour: always said with "about".
static func eta_text(ticks: int) -> String:
	var h := maxf(0.0, float(ticks)) * 24.0 / float(Defs.DAY_TICKS)
	if h < 0.4:
		return "under half an hour"
	if h < 0.75:
		return "about half an hour"
	if h < 1.5:
		return "about an hour"
	if h < 23.5:
		return "about %d hours" % roundi(h)
	var d := int(floor((h + 0.5) / 24.0))
	var rest := roundi(h - d * 24.0)
	if d >= 3 or rest <= 0:
		var dd := maxi(1, roundi(h / 24.0))
		return "about %d day%s" % [dd, "" if dd == 1 else "s"]
	return "about %d day%s %d hour%s" % [d, "" if d == 1 else "s", rest, "" if rest == 1 else "s"]

## The sim's refusal line for `rc` (sim._transport_cmd posts exactly this as the event).
static func refusal(rc: int, vk: int) -> String:
	return "%s." % Lines.reason_text(rc, vk)

# --- open / close -------------------------------------------------------------------------------------------------

## Open on port `from_port` (0 = my first port).
func open(s, from_port: int = 0) -> void:
	sim = s
	pid = Contract.me(s)
	visible = true
	_fit()
	_load_ports(from_port)
	_list_key = ""
	_refresh_list()

func close() -> void:
	if not visible:
		return
	visible = false
	_plan = null
	_plan_key = ""
	_check = null
	_check_of = null
	closed.emit()

func _input(ev: InputEvent) -> void:
	if visible and ev is InputEventKey and ev.pressed and not ev.echo and ev.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()

func _fit() -> void:
	var k := maxf(1.0, GameTheme.ui_scale)
	var room := int(root.size.x / k) - 2 * MARGIN - 8
	_w = clampi(room, 120, WIDE)
	for l in [preview, cost_label, list_head]:
		GameTheme.set_min(l, Vector2(_w, 0))
	GameTheme.set_min(grid, Vector2(_w, 0))
	var h := int(root.size.y / k)
	_list_cap = clampi(h - 230, 40, 150)
	_list_h = -1
	_list_key = ""

## A port built, taken down or taken over while the window is open: the pickers follow, and what was picked stays
## picked where it can.
func _ports_moved() -> void:
	var ver = sim.transport.get("version") if sim.transport != null else null
	if ver == null or int(ver) == _ports_ver:
		return
	_ports_ver = int(ver)
	var ids := func(a: Array) -> Array: return a.map(func(q): return int(q.id))
	if ids.call(sim.transport.ports_of(pid)) == ids.call(ports):
		return
	_plan = null
	_plan_key = ""
	_load_ports(int(_port_at(from_pick).get("id", 0)), int(_port_at(to_pick).get("id", 0)))
	_list_key = ""

func _load_ports(from_port: int, to_port: int = 0) -> void:
	ports = []
	if sim != null and sim.transport != null:
		ports = (sim.transport.ports_of(pid) as Array).duplicate()
	from_pick.clear()
	to_pick.clear()
	var at := -1
	var to := -1
	for i in ports.size():
		var nm := port_label(sim, int(ports[i].id))
		from_pick.add_item(nm, i)
		to_pick.add_item(nm, i)
		if int(ports[i].id) == from_port:
			at = i
		elif int(ports[i].id) == to_port:
			to = i
	if ports.size() > 0:
		if at < 0:
			at = 1 if to == 0 and ports.size() > 1 else 0
		if to < 0:
			to = 1 if at == 0 and ports.size() > 1 else 0
		from_pick.select(at)
		to_pick.select(to)
	_ports_changed(true)

func _port_at(o: OptionButton) -> Dictionary:
	var i := o.selected
	return ports[i] if i >= 0 and i < ports.size() else {}

func _ports_changed(from_changed: bool) -> void:
	var pa := _port_at(from_pick)
	var pb := _port_at(to_pick)
	if from_changed or vkinds.is_empty():
		var keep := int(vkinds[v_pick.selected]) if v_pick.selected >= 0 and v_pick.selected < vkinds.size() else 0
		vkinds = []
		v_pick.clear()
		if not pa.is_empty():
			for vk in DT.VESSELS:
				if (DT.VESSELS[vk].ports as Array).has(int(pa.kind)):
					vkinds.append(int(vk))
					v_pick.add_item(vessel_name(int(vk)), vkinds.size() - 1)
		var at := vkinds.find(keep)
		if vkinds.size() > 0:
			v_pick.select(maxi(at, 0))
		_vessel_changed()
		_retitle()
	var a_n := port_label(sim, int(pa.get("id", 0))) if not pa.is_empty() else "A"
	var b_n := port_label(sim, int(pb.get("id", 0))) if not pb.is_empty() else "B"
	var sel := maxi(dir_pick.selected, 0)
	dir_pick.clear()
	dir_pick.add_item("Both ways", 0)
	dir_pick.add_item("%s to %s" % [a_n, b_n], 1)
	dir_pick.add_item("%s to %s" % [b_n, a_n], 2)
	dir_pick.select(sel)
	_restate()

## smallfix: the window's title for the vessel kinds it shows (the listed lines' and the From port's): all planes
## "Flight routes", all boats "Boat lines", both "Transport lines" (none yet: "Boat lines", the old title).
static func title_for(kinds: Array) -> String:
	var air := 0
	var water := 0
	for vk in kinds:
		if bool(DT.vdef(int(vk)).get("air", false)):
			air += 1
		else:
			water += 1
	if air > 0 and water > 0:
		return "Transport lines"
	return "Flight routes" if air > 0 else "Boat lines"

func _retitle() -> void:
	var kinds: Array = vkinds.duplicate()
	if sim != null and sim.transport != null:
		for l in sim.transport.lines_of(pid):
			kinds.append(int(l.v))
	title.text = title_for(kinds)

func _vessel_changed() -> void:
	var vk := vkind()
	var vd := DT.vdef(vk)
	var keep := int(goods[res_pick.selected]) if res_pick.selected >= 0 and res_pick.selected < goods.size() else -1
	goods = []
	res_pick.clear()
	if int(vd.get("cap", 0)) <= 0:
		goods.append(-1)
		res_pick.add_item("People only", 0)
	else:
		var light := bool(vd.get("light_only", false))
		goods.append(-1)
		res_pick.add_item("All light goods" if light else "All goods", 0)
		for r in Defs.RES_COUNT:
			if light and not DT.is_light(r):
				continue
			goods.append(r)
			res_pick.add_item(res_name(r), goods.size() - 1)
	res_pick.select(maxi(goods.find(keep), 0))
	_restate()

func vkind() -> int:
	return int(vkinds[v_pick.selected]) if v_pick.selected >= 0 and v_pick.selected < vkinds.size() else 0

func res_filter() -> Array:
	var r := int(goods[res_pick.selected]) if res_pick.selected >= 0 and res_pick.selected < goods.size() else -1
	return [] if r < 0 else [r]

func dir() -> int:
	return int(DIRS[dir_pick.selected]) if dir_pick.selected >= 0 and dir_pick.selected < DIRS.size() else 2

# --- the preview: the sim's own checks, in its order (transport._apply_line) ----------------------------------------

func _restate() -> void:
	code = -1
	route_pts = []
	route_len = 0
	eta = 0
	var pa := _port_at(from_pick)
	var pb := _port_at(to_pick)
	var vk := vkind()
	var vd := DT.vdef(vk)
	cost_label.text = ""
	if sim == null or sim.transport == null or ports.size() < 2:
		_plan = null
		_plan_key = ""
		preview.text = "Build a second port to open a line."
		preview.remove_theme_color_override("font_color")
		_send_state()
		return
	if not vd.is_empty():
		var parts: Array = []
		for e in vd.get("cost", []):
			parts.append(Contract.amount(int(e[1]), int(e[0])))
		cost_label.text = "Builds a %s: %s" % [vessel_name(vk).to_lower(), ", ".join(parts)]
	var rc := _precheck(pa, pb, vk, vd)
	if rc == Lines.R_OK:
		if bool(vd.get("air", false)):
			_plan = null
			_plan_key = ""
			route_pts = AirRoute.route(pa.berth, pb.berth)
			rc = Lines.check_route(sim.world, sim.transport.water, vk, route_pts)
		else:
			var key := "%d:%d:%d" % [int(pa.id), int(pb.id), vk]
			if key != _plan_key or _plan == null:
				_plan_key = key
				_plan = load(WATER_ROUTE).new(sim.world, pa.berth, pb.berth, bool(vd.get("deep", false)), int(vd.get("range", 0)))
			if not _plan.done:
				preview.text = "Planning the water route..."
				preview.remove_theme_color_override("font_color")
				_send_state()
				return
			if int(_plan.reason) != 0:
				rc = int(_plan.reason)           # water_route R_* 1..5 are the same numbers as Lines.R_*
			else:
				route_pts = (_plan.result as Array).duplicate()
				rc = _followed(vk)
				if rc == TradeWay.UNKNOWN:
					route_pts = []
					preview.text = "Planning the water route..."
					preview.remove_theme_color_override("font_color")
					_send_state()
					return
		if rc == Lines.R_OK and not _affords(vd):
			rc = Lines.R_COST
	else:
		_plan = null
		_plan_key = ""
	code = rc
	if rc == Lines.R_OK:
		route_len = Vessel.route_len(route_pts)
		eta = route_len * int(vd.get("tpt", 10))
		preview.text = "Route %d tiles, %s each way." % [route_len, eta_text(eta)]   # simp-c: game hours (the HUD clock), no ticks
		preview.remove_theme_color_override("font_color")
	else:
		preview.text = refusal(rc, vk)
		preview.add_theme_color_override("font_color", RED)
	_send_state()

## Lines.check_route for the planned way without following all of it in one frame: UNKNOWN until _process is through.
## The answer is kept for this plan while the water stays as it is.
func _followed(vk: int) -> int:
	if sim.transport.water != load(WATER_ROUTE):
		return Lines.check_route(sim.world, sim.transport.water, vk, route_pts)
	if _check == null or _check_of != _plan or (_check_done and _check_ver != TradeWay._ver_of(sim.world)):
		_check_again = 0
		_check_vk = vk
		_begin_check(route_pts)
	return int(_check.rc) if _check_done else TradeWay.UNKNOWN

func _begin_check(pts: Array) -> void:
	_check = TradeWay.CheckJob.new(sim.world, pts, _check_vk)
	_check_of = _plan
	_check_ver = TradeWay._ver_of(sim.world)
	_check_done = false

## The check is through. Water that changed meanwhile may have closed a stretch it had already passed: it begins again, and
## after CHECK_AGAIN times (water that never rests) the whole way is asked once, so the answer is always for the water of now.
func _check_through() -> void:
	if _check_ver != TradeWay._ver_of(sim.world):
		if _check_again < CHECK_AGAIN:
			_check_again += 1
			_begin_check(_check.pts)          # route_pts is empty until the answer is there
			return
		_check.rc = Lines.check_route(sim.world, sim.transport.water, _check_vk, _check.pts)
		_check_ver = TradeWay._ver_of(sim.world)
	_check_done = true
	_restate()

func _precheck(pa: Dictionary, pb: Dictionary, vk: int, vd: Dictionary) -> int:
	if pa.is_empty() or pb.is_empty():
		return Lines.R_NO_PORT
	if int(pa.pid) != pid or int(pb.pid) != pid:
		return Lines.R_NOT_YOURS
	if int(pa.id) == int(pb.id):
		return Lines.R_SAME
	if vd.is_empty():
		return Lines.R_KIND
	var pk: Array = vd.get("ports", [])
	if not pk.has(int(pa.kind)) or not pk.has(int(pb.kind)):
		return Lines.R_KIND
	if sim.transport.lines_of(pid).size() >= DT.MAX_LINES:
		return Lines.R_LINES
	var home: Dictionary = pb if dir() == 1 else pa
	# navy-n13: the sim's own count (transport.berths_taken): freight vessels based here plus, at an airport, the
	# military planes based there (they share the berths; apply_line refuses on the same sum)
	if int(sim.transport.berths_taken(sim, int(home.id))) + 1 > int(home.berths):
		return Lines.R_BERTHS
	return Lines.R_OK

## The payment's own check: goods the families own are not the town's to spend.
func _affords(vd: Dictionary) -> bool:
	return Cargo.can_pay(sim, pid, vd.get("cost", []), 1)

func _send_state() -> void:
	var pending: bool = sim != null and _sent_until >= 0 and int(sim.tick) < _sent_until
	send_btn.disabled = code != Lines.R_OK or pending
	send_btn.text = "Opening..." if pending else "Open line"

## The command Open line sends now ({} when the preview refuses).
func build_cmd() -> Dictionary:
	var pa := _port_at(from_pick)
	var pb := _port_at(to_pick)
	if pa.is_empty() or pb.is_empty() or sim == null:
		return {}
	var pts: Array = []
	if not bool(DT.vdef(vkind()).get("air", false)):
		for t in route_pts:
			pts.append([int(t.x), int(t.y)])
	return Commands.line(int(sim.tick), int(pa.id), int(pb.id), vkind(), res_filter(), dir(), pts)

func send() -> void:
	if code != Lines.R_OK or send_btn.disabled:
		return
	var cmd := build_cmd()
	if cmd.is_empty():
		return
	_sent_lines = sim.transport.lines_of(pid).size()
	_sent_until = int(sim.tick) + PENDING_TICKS
	command.emit(cmd)
	_send_state()

func delete_line(id: int) -> void:
	if sim == null:
		return
	command.emit(Commands.line_del(int(sim.tick), id))

# --- one more vessel on a line -------------------------------------------------------------------------------------

func _line(id: int) -> Dictionary:
	if sim != null and sim.transport != null:
		for l in sim.transport.lines_of(pid):
			if int(l.id) == id:
				return l
	return {}

func vessels_on(id: int) -> int:
	var n := 0
	for v in sim.transport.vessels_of(pid):
		if sim.transport.works_on(v, id):
			n += 1
	return n

## Why the sim would refuse one more vessel on `l` now: the checks of transport._apply_vessel in its order (the sim has
## no limit per line and asks for no fuel: a berth at the line's home port and the vessel's price are all it needs).
func add_code(l: Dictionary) -> int:
	if l.is_empty():
		return Lines.R_NO_LINE
	var home: Dictionary = sim.transport.port(int(sim.transport._home_of(l)))
	if home.is_empty():
		return Lines.R_NO_PORT
	if int(sim.transport.berths_taken(sim, int(home.id))) + 1 > int(home.berths):
		return Lines.R_BERTHS
	return Lines.R_OK if _affords(DT.vdef(int(l.v))) else Lines.R_COST

static func add_word(vk: int) -> String:
	return "plane" if bool(DT.vdef(vk).get("air", false)) else "boat"

static func cost_words(vk: int) -> String:
	var parts: Array = []
	for e in DT.vdef(vk).get("cost", []):
		parts.append(Contract.amount(int(e[1]), int(e[0])))
	return ", ".join(parts)

func _add_pending(id: int) -> bool:
	if not _add_sent.has(id):
		return false
	if int(sim.tick) < int(_add_sent[id][0]) and vessels_on(id) == int(_add_sent[id][1]):
		return true
	_add_sent.erase(id)
	return false

func add_vessel(id: int) -> void:
	if sim == null or _add_pending(id) or add_code(_line(id)) != Lines.R_OK:
		return
	_add_sent[id] = [int(sim.tick) + PENDING_TICKS, vessels_on(id), "Adding..."]
	command.emit(Commands.vessel(int(sim.tick), id))
	_list_key = ""                       # the row says "Adding..." at once

## reach-3: one vessel off the line (the sim picks which). Same wait as Add: one press at a time on a line.
func remove_vessel(id: int) -> void:
	if sim == null or _add_pending(id) or int(sim.transport.vessel_del_code(pid, id)) != Lines.R_OK:
		return
	_add_sent[id] = [int(sim.tick) + PENDING_TICKS, vessels_on(id), "Removing..."]
	command.emit(Commands.vessel_del(int(sim.tick), id))
	_list_key = ""

func _state_add(row: Control, l: Dictionary) -> void:
	var vk := int(l.v)
	var rc := add_code(l)
	var wait := _add_pending(int(l.id))
	var b: Button = row.get_node("Buttons/Add")
	var doing := String(_add_sent[int(l.id)][2]) if wait else ""
	b.text = doing if doing == "Adding..." else "Add %s" % add_word(vk)
	b.disabled = wait or rc != Lines.R_OK
	var rm: Button = row.get_node("Buttons/Remove")
	var rmc: int = sim.transport.vessel_del_code(pid, int(l.id))
	rm.text = doing if doing == "Removing..." else "Remove %s" % add_word(vk)
	rm.disabled = wait or rmc != Lines.R_OK
	var rn: Label = row.get_node("RemoveNote")
	rn.visible = rmc != Lines.R_OK and not wait
	rn.text = refusal(rmc, vk) if rn.visible else ""
	GameTheme.set_min(rn, Vector2(_w - 8, 0))
	var note: Label = row.get_node("AddNote")
	note.text = "One more %s costs %s." % [vessel_name(vk).to_lower(), cost_words(vk)]
	if rc != Lines.R_OK and not wait:
		note.text += "\n" + refusal(rc, vk)
	GameTheme.set_min(note, Vector2(_w - 8, 0))

# --- the list -----------------------------------------------------------------------------------------------------

func _process(_dt: float) -> void:
	if not visible or sim == null:
		return
	_ports_moved()
	if _plan != null and not _plan.done:
		_plan.step(PLAN_USEC)
		if _plan.done:
			_restate()
	elif _plan != null and _check != null and _check_of == _plan and not _check_done and _check.step(TradeWay.CHECK_US):
		_check_through()
	if _sent_until >= 0 and (int(sim.tick) >= _sent_until or sim.transport.lines_of(pid).size() != _sent_lines):
		_sent_until = -1
		_restate()                        # berths, line count and stock moved
	var was := _list_key
	_refresh_list()
	if _list_key != was:
		_open_moved()
	_size_list()

## Cross-fix c3: one more vessel on a line takes a berth and its price: the "Open line" half follows (looked at when the
## list is drawn anew, not every frame; the planned route is kept).
func _open_moved() -> void:
	if not [Lines.R_OK, Lines.R_BERTHS, Lines.R_COST].has(code):
		return
	var vd := DT.vdef(vkind())
	var rc := _precheck(_port_at(from_pick), _port_at(to_pick), vkind(), vd)
	if rc == Lines.R_OK and not _affords(vd):
		rc = Lines.R_COST
	if rc != code:
		_restate()

## The list is as tall as its rows up to _list_cap, so one line does not leave a tall empty window.
func _size_list() -> void:
	if not list_scroll.visible:
		return
	var k := maxf(0.01, GameTheme.ui_scale)       # set_min multiplies by ui_scale as is
	var hh := mini(_list_cap, ceili(list_box.get_combined_minimum_size().y / k) + 2)
	if hh != _list_h:
		_list_h = hh
		GameTheme.set_min(list_scroll, Vector2(_w, hh))

func line_text(l: Dictionary) -> String:
	var a := port_label(sim, int(l.a))
	var b := port_label(sim, int(l.b))
	var arrow := " <> " if int(l.dir) == 2 else (" > " if int(l.dir) == 0 else " < ")
	var vk := int(l.v)
	var sail := 0
	var dock := 0
	for v in sim.transport.vessels_of(pid):
		if not sim.transport.works_on(v, int(l.id)):
			continue
		if int(v.st) == Vessel.ST_SAILING:
			sail += 1
		else:
			dock += 1
	var what := "all goods"
	if (l.res as Array).size() > 0:
		var names: Array = []
		for r in l.res:
			names.append(String(Defs.RES_NAMES[int(r)]))
		what = ", ".join(names)
	elif int(DT.vdef(vk).get("cap", 0)) <= 0:
		what = "people"
	var t := "%s%s%s\n%s, %s. %d tiles." % [a, arrow, b, fleet_text(vk, sail, dock), what, int(l.len)]
	if int(l.state) != Lines.ST_OK:
		t += "\nStopped: " + refusal(int(l.reason), vk)
	else:
		for v in sim.transport.vessels_of(pid):   # v023-freight4: a vessel short of crew says so ("Waiting for crew: 1 of 3")
			if sim.transport.works_on(v, int(l.id)) and sim.transport.has_method("wait_text"):
				var wt: String = sim.transport.wait_text(sim, v)
				if wt != "":
					t += "\n%s at %s: %s." % [vessel_name(vk), port_label(sim, int(v.at)), wt]
		var last: Dictionary = sim.transport.freight_last(int(l.id))   # perf-late: the log keeps one entry per line
		if last.is_empty():
			t += "\nNo shipment yet."
		else:
			t += "\nLast shipment: %d goods, %s ago." % [int(last.units), eta_text(maxi(0, int(sim.tick) - int(last.tick)))]
	return t

func _refresh_list() -> void:
	if sim == null or sim.transport == null:
		return
	var key := "%d:%d:%d:%d" % [int(sim.transport.version), int(sim.transport.fseq), _w, int(sim.tick) / Defs.TICK_RATE]
	if key == _list_key or (_list_key != "" and EconUi.held(list_box)):      # a held button keeps its line
		return
	_list_key = key
	var lines: Array = sim.transport.lines_of(pid)
	list_head.text = "Your lines (%d)" % lines.size() if lines.size() > 0 else "Your lines: none yet"
	var want := lines.size()
	while list_box.get_child_count() > want:
		var ch := list_box.get_child(list_box.get_child_count() - 1)
		list_box.remove_child(ch)
		ch.queue_free()
	while list_box.get_child_count() < want:
		var row := VBoxContainer.new()
		GameTheme.set_sep(row, 1)
		var l := _label(row, "", 1)
		l.name = "Text"
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		var bs := HFlowContainer.new()       # the buttons wrap on a narrow phone
		bs.name = "Buttons"
		GameTheme.set_sep(bs, 3)
		row.add_child(bs)
		var add := _button(bs, "Add boat")
		add.name = "Add"
		var rem := _button(bs, "Remove boat")
		rem.name = "Remove"
		var del := _button(bs, "Delete line")
		del.name = "Delete"
		var note := _label(row, "", 1)
		note.name = "AddNote"
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		note.modulate = Color(1, 1, 1, 0.8)
		var rnote := _label(row, "", 1)
		rnote.name = "RemoveNote"
		rnote.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		rnote.modulate = Color(1, 1, 1, 0.8)
		var r := row
		rem.pressed.connect(func(): remove_vessel(int(r.get_meta(&"line", 0))))
		add.pressed.connect(func(): add_vessel(int(r.get_meta(&"line", 0))))
		del.pressed.connect(func(): delete_line(int(r.get_meta(&"line", 0))))
		list_box.add_child(row)
	for i in want:
		var row: VBoxContainer = list_box.get_child(i)
		var l: Dictionary = lines[i]
		row.name = "Line_%d" % int(l.id)
		row.set_meta(&"line", int(l.id))
		var lab: Label = row.get_node("Text")
		lab.text = line_text(l)
		GameTheme.set_min(lab, Vector2(_w - 8, 0))
		if int(l.state) != Lines.ST_OK:
			lab.add_theme_color_override("font_color", RED)
		else:
			lab.remove_theme_color_override("font_color")
		_state_add(row, l)
	list_scroll.visible = want > 0
	_retitle()

# --- the hook in the building panel ---------------------------------------------------------------------------------

## ui/colony_hud.gd: `ports_row = LinesPanel.hook(self, v)` in _build_panel, `ports_row.show_building(sim, id)` in
## show_building. A finished port of mine shows "Dock 1: 2 lines" and [Lines] [Board]; other buildings hide it.
static func hook(hud: Node, parent: Node) -> Row:
	var r := Row.new()
	r.hud = hud
	parent.add_child(r)
	r.command.connect(func(cmd: Dictionary): hud.command.emit(cmd))
	return r

class Row extends VBoxContainer:
	signal command(cmd: Dictionary)
	const GT = preload("res://ui/game_theme.gd")
	const DTP = preload("res://sim/transport/defs_transport.gd")
	const C = preload("res://ui/contract.gd")
	const LINES_PATH := "res://ui/transport/lines_panel.gd"      # loaded at run time: no preload cycle
	const BOARD_PATH := "res://ui/transport/board_panel.gd"
	# lane simp-c item 5 (review: "Lines" and "Board" said nothing): one line each, and both wait for a 2nd dock
	# (a line runs between two of your docks; Board rides one of those lines, so with one dock neither can do anything)
	const LINES_TIP := "Lines: a boat carries goods (or people) back and forth between two of your docks."
	const BOARD_TIP := "Your hero rides a boat on one of your lines from this dock to another."
	const ONE_DOCK_HINT := "Build a second dock to run boats between them."
	const LINES_TIP_AIR := "Lines: a plane carries goods (or people) back and forth between two of your airports."
	const BOARD_TIP_AIR := "Your hero rides a plane on one of your lines from this airport to another."
	const ONE_DOCK_HINT_AIR := "Build a second airport to fly planes between them."
	var hud: Node
	var info: Label
	var lines_btn: Button
	var board_btn: Button
	var btn_row: HBoxContainer       # lane simp-c item 5: Lines + Board, shown once the player has two docks
	var hint: Label                  # ... and before that, one line saying what a second dock is for
	var lines_win = null
	var board_win = null
	var building_id := -1
	var port_id := 0
	var _sim = null

	func _init() -> void:
		name = "PortRow"
		GT.set_sep(self, 2)
		info = Label.new()
		info.name = "PortInfo"
		GT.set_font(info, 1)
		info.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(info)
		var h := HBoxContainer.new()
		h.name = "PortButtons"
		GT.set_sep(h, 3)
		add_child(h)
		btn_row = h
		lines_btn = _btn(h, "Lines", "OpenLines")
		lines_btn.tooltip_text = LINES_TIP
		lines_btn.pressed.connect(open_lines)
		board_btn = _btn(h, "Board", "OpenBoard")
		board_btn.tooltip_text = BOARD_TIP
		board_btn.pressed.connect(open_board)
		hint = Label.new()
		hint.name = "PortHint"
		hint.text = ONE_DOCK_HINT
		GT.set_font(hint, 1)
		hint.modulate = Color(1, 1, 1, 0.75)
		hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hint.visible = false
		add_child(hint)
		visible = false

	func _btn(parent: Node, text: String, nm: String) -> Button:
		var b := Button.new()
		b.name = nm
		b.text = text
		b.focus_mode = Control.FOCUS_NONE
		b.theme_type_variation = &"GameButton"
		GT.set_font(b, 1)
		parent.add_child(b)
		return b

	func show_building(s, id: int) -> void:
		_sim = s
		building_id = id
		port_id = 0
		if s != null and s.transport != null:
			port_id = int(s.transport.port_of_building(id))
		var me: int = C.me(s) if s != null else 0
		var p: Dictionary = s.transport.port(port_id) if port_id > 0 else {}
		if p.is_empty() or int(p.pid) != me:
			visible = false
			port_id = 0
			return
		visible = true
		var n := 0
		for l in s.transport.lines_of(me):
			if int(l.a) == port_id or int(l.b) == port_id:
				n += 1
		var t := "%s: %d line%s" % [load(LINES_PATH).port_label(s, port_id), n, "" if n == 1 else "s"]
		if info.text != t:
			info.text = t
		var two := pair_ready(s, me, port_id)
		var air := int(p.kind) == DTP.P_AIRPORT
		lines_btn.tooltip_text = LINES_TIP_AIR if air else LINES_TIP
		board_btn.tooltip_text = BOARD_TIP_AIR if air else BOARD_TIP
		var ht := ONE_DOCK_HINT_AIR if air else ONE_DOCK_HINT
		if hint.text != ht:
			hint.text = ht
		if btn_row.visible != two:
			btn_row.visible = two
		if hint.visible == two:
			hint.visible = not two

	## Lines and Board show once player `me` has another port a line from `port_id` can reach: water to water
	## (dock, harbour), airport to airport (sim/transport/lines.gd "A plane needs an airport at both ends").
	static func pair_ready(s, me: int, port_id: int) -> bool:
		var here: Dictionary = s.transport.port(port_id)
		if here.is_empty():
			return false
		var air := int(here.kind) == DTP.P_AIRPORT
		for q in s.transport.ports_of(me):
			if int(q.id) != port_id and (int(q.kind) == DTP.P_AIRPORT) == air:
				return true
		return false

	func _win_parent() -> Node:
		return hud if hud != null else self

	func open_lines() -> void:
		if port_id <= 0:
			return
		if lines_win == null:
			lines_win = load(LINES_PATH).new()
			lines_win.name = "LinesWindow"
			_win_parent().add_child(lines_win)
			lines_win.command.connect(func(cmd: Dictionary): command.emit(cmd))
		lines_win.open(_sim, port_id)

	func open_board() -> void:
		if port_id <= 0:
			return
		if board_win == null:
			board_win = load(BOARD_PATH).new()
			board_win.name = "BoardWindow"
			_win_parent().add_child(board_win)
			board_win.command.connect(func(cmd: Dictionary): command.emit(cmd))
		board_win.open(_sim, port_id)
		board_win.avoid(dock_panel())     # look-lk5b #1: the box stands beside the open Dock panel, never on it
	## The building panel this row sits in (its nearest PanelContainer): the Board box keeps off it.
	func dock_panel() -> Control:
		var p := get_parent()
		while p != null and not (p is PanelContainer):
			p = p.get_parent()
		return p as Control

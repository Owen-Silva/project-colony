extends CanvasLayer
## Letters (lane letters-ui): the write dialog. "To" (another colony, prefilled from the Players panel row or a
## Reply), the letter (plain text, x/280), an optional gift (one GIFTABLE resource, 1..min(GIFT_CAP, free public
## stock)), how long the courier takes ("about N min") and Send. Every reason the letter can't go shows inline
## (LettersView.check) and greys Send out. Send is on when the cleaned text is non-empty OR a gift is picked (C3).
## Send first finds the courier's road (C5): a CourierRoute.Job from my colony's home to theirs, stepped once per
## frame (STEP_US) from _process, which runs ONLY while a Job does ("Finding a road to X's colony...", Send off).
## No road = the inline error "No land route to X's colony."; a road = Commands.letter (text through Letters.clean)
## with route = CourierRoute.encode(keys), handed to `enq` (main._enq: the PLAYER command gets `by = me`). send()
## -> _send_now() is the ONLY Commands.letter call. Closing the dialog (and detach, via close) drops the Job.
## Built in the waypoint dialog's look (GamePanel, dim behind). Rebuilt only on open / an edit, never per frame.
## v0.2.3 lane j2, "Send by": On foot / Barge / Ship / Plane (DT.M_*). A mode is on only when I own one of its ports
## (DT.mode_ports; a greyed one's tooltip is the sim's Letters.no_port_text). Barge / ship plan the berth-to-berth
## water route as soon as the mode is picked (a WaterRoute stepped STEP_US a frame from _process, "Finding a water
## route to X...", Send off; dropped on close / detach / another pick), then Transport.ship_letter_ok pre-checks it and
## the travel time comes from Transport.letter_ticks. A plane flies AirRoute.route(berth, berth) and shows
## "Fuel: N (you have M)" (Letters.plane_fuel). A recipient with no port of the kind: the letter goes on foot (the
## sim's their_port_text, then the courier road as on foot). Every refusal is LettersView.vessel_check: the sim's order
## and the sim's own words (Letters.*_text). The gift amount is capped by Letters.gift_cap of the mode it really goes by.

signal closed
signal set_off(text: String)   # lane fs-int (item i): the road was found and the letter left; the real road time

const Letters = preload("res://sim/letters.gd")
const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const CourierRoute = preload("res://sim/courier_route.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const AirRoute = preload("res://sim/transport/air_route.gd")
const Transport = preload("res://sim/transport/transport.gd")
const WATER_ROUTE := "res://sim/transport/water_route.gd"
const MODES := [DT.M_FOOT, DT.M_BARGE, DT.M_SHIP, DT.M_PLANE]
const MODE_NAMES := ["On foot", "Barge", "Ship", "Plane"]

const STEP_US := 2000         # one Job.step budget per frame (2 ms)

const BODY_ART := Vector2(286, 74)

var root: Control
var panel: PanelContainer
var title_label: Label
var to_pick: OptionButton
var to_swatch: Panel
var mode_pick: OptionButton
var how_label: Label
var fuel_label: Label
var body: TextEdit
var counter: Label
var gift_pick: OptionButton
var amount_row: HBoxContainer
var gift_line: HBoxContainer      # second gift row: holds amount_row when the panel is too narrow for one row
var minus_btn: Button
var plus_btn: Button
var amount_label: Label
var amount_max_label: Label
var travel_label: Label
var reason_label: Label
var send_btn: Button
var cancel_btn: Button

var sim = null
var me := -1
var roster := {}              # pid -> players_info() row (names / colours as the Players panel shows them)
var enq: Callable             # main._enq
var to := -1
var res := ""                 # GIFTABLE id, "" = no gift
var amount := 0
var last_set_off := ""        # tests: the last set_off text
var sends := 0                # tests: letters handed to enq
var _pids: Array = []         # to_pick index -> pid
var _gifts: Array = []        # gift_pick index - 1 -> [id, name, free]
var _open := false
var job = null                # the running CourierRoute.Job (or a test / shot stand-in with step(), done, keys)
var job_fn: Callable          # tests / shots: func(world, from: Vector2i, to: Vector2i) -> a Job-like object
var job_to := -1              # who the running Job routes to
var route_error := ""         # "No land route to X's colony." until the recipient changes or the dialog reopens
var pend := {}                # lane fs-fix-ui: the letter whose road is being found with the dialog closed (to, text,
                              # res, amount, mode, pts as at Send); {} = none
var jobs := 0                 # tests: road searches started
var mode: int = DT.M_FOOT     # "Send by" (DT.M_*); foot on every open
var plan = null               # the running water planner (WaterRoute, or a test stand-in: step(), done, reason, result)
var plan_fn: Callable         # tests / QA: func(world, from, to, deep_ok, max_len) -> a planner-like object
var plan_key := ""            # "mode:to:berth:berth" the plan (running or finished) is for
var plan_pts: Array = []      # the finished water route (Vector2i, my berth .. their berth); [] = none
var plan_rc := 0              # the finished plan's reason (WaterRoute R_* 1..5 = Lines.R_*), 0 = found
var plans := 0                # tests: water plans started
var _rc_key := ""             # vessel_state: the ship_letter_ok result cached for this key
var _rc_val := 0

func _init() -> void:
	layer = 12
	root = Control.new()
	root.name = "LetterWrite"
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
	panel.theme_type_variation = &"GamePanel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_to_group(&"banner_dodge")   # lane fs-fix-ui (R5): the STORAGE FULL banner moves beside the open letter, not under it
	center.add_child(panel)
	var col := EUI.vbox(panel, 5)

	var top := EUI.hbox(col, 4)
	title_label = EUI.label(top, "Write a letter", 2)
	title_label.name = "Title"
	title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART    # phones: wraps, never pushes the panel wider
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	EUI.label(top, "Esc cancel", 1).modulate = Color(1, 1, 1, 0.6)

	var to_row := EUI.hbox(col, 4)
	EUI.cell(to_row, "To", 34)
	to_swatch = PlayersPanel.swatch(Color.WHITE)
	to_row.add_child(to_swatch)
	to_pick = OptionButton.new()
	to_pick.name = "To"
	to_pick.focus_mode = Control.FOCUS_NONE
	to_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	to_pick.clip_text = true            # its width follows the panel, not the longest item
	to_pick.fit_to_longest_item = false
	GameTheme.set_font(to_pick, 1)
	GameTheme.set_min(to_pick, Vector2(0, 15))
	to_pick.item_selected.connect(func(i): pick_to(int(_pids[i]) if i >= 0 and i < _pids.size() else -1))
	to_row.add_child(to_pick)

	var by_row := EUI.hbox(col, 4)
	EUI.cell(by_row, "By", 34)
	mode_pick = OptionButton.new()
	mode_pick.name = "SendBy"
	mode_pick.focus_mode = Control.FOCUS_NONE
	mode_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mode_pick.clip_text = true            # its width follows the panel, not the longest item
	mode_pick.fit_to_longest_item = false
	GameTheme.set_font(mode_pick, 1)
	GameTheme.set_min(mode_pick, Vector2(0, 15))
	for i in MODES.size():
		mode_pick.add_item(MODE_NAMES[i], MODES[i])
	mode_pick.item_selected.connect(func(i): pick_mode(int(MODES[i]) if i >= 0 and i < MODES.size() else DT.M_FOOT))
	by_row.add_child(mode_pick)

	body = TextEdit.new()
	body.name = "Body"
	body.placeholder_text = "Write your letter..."
	body.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	body.scroll_fit_content_height = false
	GameTheme.set_font(body, 1)
	GameTheme.set_min(body, BODY_ART)
	body.text_changed.connect(_on_text)
	body.gui_input.connect(_on_body_input)
	col.add_child(body)
	var crow := EUI.hbox(col, 4)
	how_label = EUI.note(crow, "Plain text. A courier walks it over.")
	how_label.name = "How"
	how_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	how_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	counter = EUI.label(crow, "0/%d" % Letters.MAX_TEXT)
	counter.name = "Counter"

	var gift_row := EUI.hbox(col, 4)
	EUI.cell(gift_row, "Gift", 34)
	gift_pick = OptionButton.new()
	gift_pick.name = "Gift"
	gift_pick.focus_mode = Control.FOCUS_NONE
	gift_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gift_pick.clip_text = true            # its width follows the panel, not the longest item
	gift_pick.fit_to_longest_item = false
	GameTheme.set_font(gift_pick, 1)
	GameTheme.set_min(gift_pick, Vector2(0, 15))
	gift_pick.item_selected.connect(func(i): pick_gift(String(_gifts[i - 1][0]) if i >= 1 and i <= _gifts.size() else ""))
	gift_row.add_child(gift_pick)
	amount_row = EUI.hbox(gift_row, 2)
	amount_row.name = "Amount"
	minus_btn = EUI.button(amount_row, "-")
	minus_btn.name = "Less"
	GameTheme.set_min(minus_btn, Vector2(15, 15))
	minus_btn.pressed.connect(func(): set_amount(amount - 1))
	amount_label = EUI.cell(amount_row, "0", 20)
	amount_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	plus_btn = EUI.button(amount_row, "+")
	plus_btn.name = "More"
	GameTheme.set_min(plus_btn, Vector2(15, 15))
	plus_btn.pressed.connect(func(): set_amount(amount + 1))
	amount_max_label = EUI.note(amount_row, "")
	gift_line = EUI.hbox(col, 4)
	gift_line.name = "GiftLine"
	EUI.cell(gift_line, "", 34)
	gift_line.visible = false

	travel_label = EUI.note(col, "")
	travel_label.name = "Travel"
	travel_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_min(travel_label, Vector2(BODY_ART.x, 0))
	fuel_label = EUI.note(col, "")
	fuel_label.name = "Fuel"
	reason_label = EUI.label(col, "")
	reason_label.name = "Reason"
	reason_label.add_theme_color_override(&"font_color", EUI.BAD)
	reason_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_min(reason_label, Vector2(BODY_ART.x, 0))

	var btns := EUI.hbox(col, 4)
	EUI.spacer(btns)
	cancel_btn = EUI.button(btns, "Cancel", 17)
	cancel_btn.name = "Cancel"
	GameTheme.set_min(cancel_btn, Vector2(50, 17))
	cancel_btn.pressed.connect(close)
	send_btn = EUI.button(btns, "Send", 17)
	send_btn.name = "Send"
	GameTheme.set_min(send_btn, Vector2(50, 17))
	send_btn.pressed.connect(send)
	root.visible = false
	root.resized.connect(_fit_width)
	set_process(false)

## Godot turns processing on at READY for any script with _process: off again until a Job runs (zero idle cost).
func _ready() -> void:
	set_process(job != null or plan != null)

# --- Public API ------------------------------------------------------------------------

## Open to `p_to` (-1 = the first other colony). `p_roster` = players_info() rows by pid; `p_enq` = main._enq.
func open(p_sim, p_me: int, p_to: int, p_roster: Dictionary, p_enq: Callable) -> void:
	sim = p_sim
	me = p_me
	roster = p_roster
	enq = p_enq
	_open = true
	if pend.is_empty():
		_drop_job()
	_drop_plan()
	route_error = ""
	body.text = ""
	res = ""
	amount = 0
	mode = DT.M_FOOT
	_fit_width()
	_fill_to(p_to)
	_fill_gifts()
	_refresh()
	root.visible = true
	if body.is_inside_tree():
		body.grab_focus()

func close() -> void:
	if not _open:
		return           # lane fs-fix-ui: a letter whose road is found with the dialog closed keeps going (cancel() drops it)
	_drop_job()
	_drop_plan()
	_hide()

## The session ended: drop a letter still being routed, then close.
func cancel() -> void:
	pend = {}
	_drop_job()
	_drop_plan()
	close()

## Closed on screen (a background road search, if any, keeps running).
func _hide() -> void:
	if not _open:
		return
	_open = false
	root.visible = false
	var f: Control = root.get_viewport().gui_get_focus_owner() if root.is_inside_tree() else null
	if f != null and root.is_ancestor_of(f):
		f.release_focus()
	closed.emit()

func is_open() -> bool:
	return _open

func pick_to(pid: int) -> void:
	if pid != to:
		if pend.is_empty():   # (a letter being routed in the background is not this one)
			_drop_job()
		route_error = ""
	to = pid
	_refresh()

## "Send by" (DT.M_*). Picking a mode the sim would refuse still shows why (the item is greyed with the same why).
## A gift over the new mode's cap is kept (the sim's cap text says so; "-" brings it down), never cut silently.
func pick_mode(m: int) -> void:
	if m != mode:
		if pend.is_empty():
			_drop_job()
		route_error = ""
	mode = m
	_refresh()

func pick_gift(id: String) -> void:
	res = id
	var mx := gift_max()
	amount = mini(maxi(amount, 1), mx) if res != "" else 0
	_refresh()

func set_amount(n: int) -> void:
	if res == "":
		return
	amount = clampi(n, 1, maxi(1, gift_max()))
	_refresh()

## The most of the picked gift this letter can carry: the cap of the mode it really goes by (on foot when they have
## no port of the kind) and the free public stock.
func gift_max() -> int:
	if res == "":
		return 0
	return mini(Letters.gift_cap(_eff_mode()), LettersView.free_stock(_colony(), Defs.res_index(res)))

## The inline reason the letter can't go ("" = it can). On foot: LettersView.check (unchanged); by vessel:
## LettersView.vessel_check, the sim's order and words; while the water route is planned it is checked as if found.
func reason() -> String:
	if mode == DT.M_FOOT:
		return LettersView.check(sim, me, to, body.text, res, amount)
	var vs := vessel_state()
	return LettersView.vessel_check(sim, me, to, mode, body.text, res, _gift_n(), int(vs.rc), vs.pts)

## The vessel letter as the sim would see it now: {rc: Transport.ship_letter_ok, pts: the polyline it would take
## (plane: AirRoute.route; water: the planned route), pending: the water route is still being found}.
func vessel_state(fresh := false) -> Dictionary:
	var out := {"rc": Lines.R_OK, "pts": [], "pending": false}
	if mode == DT.M_FOOT or sim == null:
		return out
	var tr = sim.get("transport")
	if tr == null:
		out.rc = Lines.R_NO_PORT
		return out
	var pp := _port_pair()
	var pts: Array = []
	if pp[0] != 0 and pp[1] != 0:
		if mode == DT.M_PLANE:
			pts = AirRoute.route(tr.port(pp[0]).berth, tr.port(pp[1]).berth)
		elif plan == null and plan_key == _key_for(pp) and plan_rc == Lines.R_OK:
			pts = plan_pts
	# ship_letter_ok validates the whole water route: once per (letter, ports, route), not on every keystroke
	var ck := "%d|%d|%d|%d|%d|%s|%d" % [me, to, mode, _gift_n(), int(tr.version), plan_key, pts.size()]
	if ck != _rc_key or fresh:
		_rc_key = ck
		_rc_val = int(tr.ship_letter_ok(sim, me, to, mode, _gift_n(), pts))
	var rc := _rc_val
	if rc == Lines.R_TAMPERED and mode != DT.M_PLANE and pts.is_empty():
		if plan != null or plan_key != _key_for(pp):
			out.pending = true
			rc = Lines.R_OK
		elif plan_rc != Lines.R_OK:
			rc = plan_rc
	out.rc = rc
	out.pts = pts
	return out

func is_planning() -> bool:
	return plan != null

func is_routing() -> bool:
	return job != null

## Send: find the courier's road first (a Job stepped per frame); when it is found, _send_now hands the cleaned
## text, the gift and the encoded route to the sim as one PLAYER command and the dialog closes.
func send() -> void:
	if not _open or job != null or route_error != "" or reason() != "":
		_refresh()
		return
	if mode != DT.M_FOOT:
		var vs := vessel_state(true)
		if bool(vs.pending):
			_refresh()
			return
		if int(vs.rc) != Lines.R_THEIR_PORT:    # by vessel: no road to find (their side has a port)
			_send_now("")
			return
	var a := _home_of(me)
	var b := _home_of(to)
	job_to = to
	jobs += 1
	if job_fn.is_valid():
		job = job_fn.call(sim.get("world"), a, b)
	else:
		job = CourierRoute.Job.new(sim.get("world"), a, b)
	set_process(job != null)
	if job == null:
		_refresh()
		return
	# lane fs-fix-ui (play-1216b R5): the road search took ~21 s with Send greyed. The dialog closes now, the toast
	# says the colonist is on the way, and the road is found in the background (the letter as written is kept in
	# `pend`; a failed road re-opens the dialog with the letter and the red why).
	var pts: Array = []
	if mode == DT.M_BARGE or mode == DT.M_SHIP:
		pts = vessel_state(true).pts
	pend = {"to": to, "text": body.text, "res": res, "amount": amount, "mode": mode, "pts": pts}
	last_set_off = LettersView.finding_text(LettersView.name_of(sim, to, roster),
		LettersView.travel_secs(LettersView.home_dist(sim, me, to)))
	_hide()
	set_off.emit(last_set_off)

## One Job step per frame while a road search or a water plan runs (processing is off otherwise).
func _process(_dt: float) -> void:
	if plan != null:
		if bool(plan.step(STEP_US)):
			plan_rc = int(plan.reason)
			plan_pts = (plan.result as Array).duplicate() if plan_rc == Lines.R_OK else []
			if plan_rc == Lines.R_OK and plan_pts.size() < 2:
				plan_rc = Lines.R_NO_WATER
			plan = null
			set_process(job != null)
			_refresh()
	if job == null:
		set_process(plan != null)
		return
	var fin: bool = bool(job.step(STEP_US))
	if not fin:
		return
	var keys: PackedInt32Array = job.keys
	var why: int = int(job.get("reason")) if job.get("reason") != null else CourierRoute.R_NONE
	var tgt := job_to
	_drop_job()
	var p := pend
	pend = {}
	if p.is_empty():
		if _open:
			_refresh()
		return
	var pmode := int(p.mode)
	var route: String = CourierRoute.encode(keys) if keys.size() >= 2 else ""
	if route == "":
		var err := LettersView.no_route_text(LettersView.name_of(sim, tgt, roster), why if why != CourierRoute.R_OK else CourierRoute.R_NONE)
		if pmode != DT.M_FOOT:    # their side has no port: the sim says that first, then why the road failed
			err = Letters.their_port_text(Letters.who(sim.players[tgt]), pmode) + " " + Letters.no_land_text(Letters.who(sim.players[tgt]))
		_reopen(p, err)
		return
	var why_not := LettersView.check(sim, me, tgt, String(p.text), String(p.res), int(p.amount)) if pmode == DT.M_FOOT \
		else LettersView.vessel_check(sim, me, tgt, pmode, String(p.text), String(p.res),
			int(p.amount) if String(p.res) != "" else 0, Lines.R_THEIR_PORT, p.pts)
	if why_not != "":        # the gift was spent or the colony went while the road was found
		_reopen(p, why_not)
		return
	var who := LettersView.name_of(sim, tgt, roster)
	var cmd: Dictionary = Commands.letter(int(sim.tick), tgt, Letters.clean(String(p.text)), String(p.res),
		int(p.amount) if String(p.res) != "" else 0, route, pmode, p.pts)
	sends += 1
	if enq.is_valid():
		enq.call(cmd)
	if pmode == DT.M_FOOT or (p.pts as Array).is_empty():
		last_set_off = LettersView.set_off_text(who, LettersView.route_secs(sim.get("world"), keys))   # the found road's time
	if _open:
		_refresh()

## The road search failed (or the letter can no longer go): the dialog comes back with the letter as written and
## the red why. Left alone when another letter is being written now (that one keeps its text; a toast says why).
func _reopen(p: Dictionary, err: String) -> void:
	if _open:
		set_off.emit(err)
		_refresh()
		return
	open(sim, me, int(p.to), roster, enq)
	body.text = String(p.text)
	mode = int(p.mode)
	res = String(p.res)
	amount = int(p.amount)
	route_error = err
	_on_text()
	_refresh()

## The ONLY Commands.letter call: the checks again (the player may have edited while the road was found), then send.
func _send_now(route: String) -> void:
	if not _open or reason() != "":
		_refresh()
		return
	var gift_n := _gift_n()
	var pts: Array = []
	if mode == DT.M_BARGE or mode == DT.M_SHIP:
		var vs := vessel_state(true)
		if bool(vs.pending):
			_refresh()
			return
		pts = vs.pts            # [] when their side has no port (it walks: the route above)
	# v0.2.3: mode and the water polyline (planes: none, the sim flies berth to berth); a foot letter is the old dict.
	var cmd: Dictionary = Commands.letter(int(sim.tick), to, Letters.clean(body.text), res, gift_n, route, mode, pts)
	sends += 1
	if enq.is_valid():
		enq.call(cmd)
	close()

func _drop_job() -> void:
	job = null
	job_to = -1
	set_process(plan != null)

func _drop_plan() -> void:
	plan = null
	plan_key = ""
	plan_pts = []
	plan_rc = Lines.R_OK
	set_process(job != null)

func _gift_n() -> int:
	return amount if res != "" else 0

## The mode the letter really goes by: foot when their side has no port of the kind (the sim walks it).
func _eff_mode() -> int:
	if mode == DT.M_FOOT or sim == null or sim.get("transport") == null:
		return mode
	var pp := _port_pair()
	return DT.M_FOOT if pp[0] != 0 and pp[1] == 0 else mode

## [my port id, their port id] for the mode (Transport._first_port, the port the sim picks; 0 = none).
func _port_pair() -> Array:
	var tr = sim.get("transport") if sim != null else null
	if tr == null or mode == DT.M_FOOT:
		return [0, 0]
	var kinds := DT.mode_ports(mode)
	return [int(tr._first_port(me, kinds)), int(tr._first_port(to, kinds)) if to >= 0 else 0]

func _key_for(pp: Array) -> String:
	if pp[0] == 0 or pp[1] == 0:
		return ""
	var tr = sim.transport
	return "%d:%d:%s:%s" % [mode, to, tr.port(pp[0]).berth, tr.port(pp[1]).berth]

## Start (or keep) the water plan for the picked barge / ship letter; drop it for any other state.
func _sync_plan() -> void:
	if not _open or (mode != DT.M_BARGE and mode != DT.M_SHIP):
		if plan_key != "":
			_drop_plan()
		return
	var pp := _port_pair()
	var key := _key_for(pp)
	if key == plan_key:
		return
	_drop_plan()
	if key == "":
		return
	plan_key = key
	var a: Vector2i = sim.transport.port(pp[0]).berth
	var b: Vector2i = sim.transport.port(pp[1]).berth
	var vd := DT.vdef(int(DT.MODE_VESSEL[mode]))
	plans += 1
	if plan_fn.is_valid():
		plan = plan_fn.call(sim.world, a, b, bool(vd.get("deep", false)), int(vd.get("range", 0)))
	else:
		plan = load(WATER_ROUTE).new(sim.world, a, b, bool(vd.get("deep", false)), int(vd.get("range", 0)))
	set_process(true)

## Greys out each mode whose port I don't own (tooltip: the sim's words) and keeps the picker on `mode`.
func _fill_modes() -> void:
	var tr = sim.get("transport") if sim != null else null
	for i in MODES.size():
		var m: int = MODES[i]
		var has := m == DT.M_FOOT or (tr != null and int(tr._first_port(me, DT.mode_ports(m))) != 0)
		mode_pick.set_item_disabled(i, not has)
		mode_pick.set_item_tooltip(i, "" if has else Letters.no_port_text(m))
	var mi := MODES.find(mode)
	if mode_pick.selected != mi:
		mode_pick.select(mi)

func _home_of(pid: int) -> Vector2i:
	if not LettersView.player_ok(sim, pid) or sim.players[pid].colony == null:
		return Vector2i.ZERO
	var h: Vector2i = sim.players[pid].colony.home
	return h

## The body / travel / reason width in art px: BODY_ART.x, or less when the viewport is narrower than that at the
## current scale (a 393x852 phone is scale 2: 196 art px across). Desktop and 320x568 keep BODY_ART.x.
func _fit_width() -> void:
	if not root.is_inside_tree():
		return
	var vp := root.get_viewport().get_visible_rect().size
	var sc := GameTheme.scale_for(vp)
	var sb := panel.get_theme_stylebox(&"panel")
	var edge := (sb.get_minimum_size().x if sb != null else 0.0) + 8.0 * sc
	var w := clampf(floorf((vp.x - edge) / sc), 120.0, BODY_ART.x)
	GameTheme.set_min(body, Vector2(w, BODY_ART.y))
	GameTheme.set_min(travel_label, Vector2(w, 0))
	GameTheme.set_min(reason_label, Vector2(w, 0))
	# Narrower than BODY_ART (a 393x852 phone): the amount buttons go on their own line so the gift name stays readable.
	var narrow := w < BODY_ART.x
	if narrow and amount_row.get_parent() != gift_line:
		amount_row.reparent(gift_line, false)
	elif not narrow and amount_row.get_parent() == gift_line:
		amount_row.reparent(gift_pick.get_parent(), false)
	gift_line.visible = narrow

## Keys main forwards while the dialog is up and the body box is not focused: everything is swallowed.
func key(_k: Key) -> bool:
	return true

# --- Internals -------------------------------------------------------------------------

func _colony():
	return sim.players[me].colony if LettersView.player_ok(sim, me) else null

func _fill_to(p_to: int) -> void:
	to_pick.clear()
	_pids = LettersView.recipients(sim, me)
	for pid in _pids:
		to_pick.add_item(LettersView.name_of(sim, pid, roster))
	to = p_to if p_to in _pids else (int(_pids[0]) if not _pids.is_empty() else -1)
	if to >= 0:
		to_pick.select(_pids.find(to))

func _fill_gifts() -> void:
	gift_pick.clear()
	_gifts = LettersView.gift_choices(_colony())
	gift_pick.add_item("No gift")
	for g in _gifts:
		gift_pick.add_item("%s (%d free)" % [String(g[1]).capitalize(), int(g[2])])
	gift_pick.select(0)

func _refresh() -> void:
	_sync_plan()
	_fill_modes()
	var n := body.text.length()
	counter.text = "%d/%d" % [n, Letters.MAX_TEXT]
	counter.add_theme_color_override(&"font_color", EUI.BAD if n >= Letters.MAX_TEXT else EUI.MUTED)
	to_swatch.visible = to >= 0
	if to >= 0:
		(to_swatch.get_theme_stylebox(&"panel") as StyleBoxFlat).bg_color = LettersView.color_of(sim, to, roster)
		to_swatch.queue_redraw()
	var gifting := res != ""
	var gi := 0                      # keep the dropdown on the picked gift (pick_gift from code doesn't go through it)
	for i in _gifts.size():
		if String(_gifts[i][0]) == res:
			gi = i + 1
	if gift_pick.selected != gi and gi < gift_pick.item_count:
		gift_pick.select(gi)
	minus_btn.disabled = not gifting or amount <= 1
	var mx := gift_max()
	plus_btn.disabled = not gifting or amount >= mx
	amount_row.modulate.a = 1.0 if gifting else 0.45
	amount_label.text = str(amount) if gifting else "-"
	amount_max_label.text = "of %d" % mx if gifting else ""
	var vs := vessel_state()
	var rc := int(vs.rc)
	var walks := mode == DT.M_FOOT or rc == Lines.R_THEIR_PORT
	how_label.text = "Plain text. A courier walks it over." if walks else "Plain text. A courier takes it by %s." % Letters.mode_word(mode)
	# no road / no port / no water route: the red why says it all; never promise an arrival time
	travel_label.visible = route_error == "" and not bool(vs.pending) and (rc == Lines.R_OK or rc == Lines.R_GIFT or rc == Lines.R_THEIR_PORT)
	var who := LettersView.name_of(sim, to, roster)
	if to < 0:
		travel_label.text = "No other colony to write to yet."
	elif walks:
		var d := LettersView.home_dist(sim, me, to)
		travel_label.text = LettersView.foot_eta_text(who, LettersView.travel_secs(d))
		if rc == Lines.R_THEIR_PORT:   # the sim's words: it goes on foot (and it may still go)
			travel_label.text = Letters.their_port_text(Letters.who(sim.players[to]), mode) + " " + travel_label.text
	else:
		var pts: Array = vs.pts
		travel_label.text = LettersView.vessel_travel_text(mode, who, Transport.letter_ticks(mode, pts)) if pts.size() >= 2 else ""
	var flying := mode == DT.M_PLANE and rc != Lines.R_THEIR_PORT and (vs.pts as Array).size() >= 2
	fuel_label.visible = flying
	if flying:
		var need := Letters.fuel_for(mode, vs.pts)
		var have := Letters.fuel_have(_colony())
		fuel_label.text = "Fuel: %d (you have %d)" % [need, have]
		fuel_label.add_theme_color_override(&"font_color", EUI.BAD if have < need else EUI.MUTED)
	var why := reason()
	# the normal starting state: say it quietly, not in red
	var quiet := why == "Write something first." or why.ends_with(Letters.empty_text())
	if bool(vs.pending) and (why == "" or quiet):
		why = water_finding_text(who)
		quiet = true
	elif why == "" and job != null:
		why = LettersView.finding_text(LettersView.name_of(sim, job_to, roster),
			LettersView.travel_secs(LettersView.home_dist(sim, me, job_to)))
		quiet = true
		travel_label.visible = false      # simp-a: the walking line carries the time; no second "reaches in" line
	elif why == "" and route_error != "":
		why = route_error
	reason_label.text = why
	reason_label.add_theme_color_override(&"font_color", EUI.MUTED if quiet else EUI.BAD)
	send_btn.disabled = why != ""
	send_btn.tooltip_text = why

## Shown while the barge / ship route is planned (Send off).
static func water_finding_text(who: String) -> String:
	return "Finding a water route to %s..." % who

func _on_text() -> void:
	if body.text.length() > Letters.MAX_TEXT:
		var line := body.get_caret_line()
		var c := body.get_caret_column()
		body.text = body.text.substr(0, Letters.MAX_TEXT)
		body.set_caret_line(mini(line, body.get_line_count() - 1))
		body.set_caret_column(c)
	_refresh()

func _on_body_input(ev: InputEvent) -> void:
	var k := ev as InputEventKey
	if k != null and k.pressed and k.physical_keycode == KEY_ESCAPE:
		body.accept_event()
		close()

func _input(ev: InputEvent) -> void:
	if not _open:
		return
	var k := ev as InputEventKey
	if k != null and k.pressed and not k.echo and k.physical_keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()

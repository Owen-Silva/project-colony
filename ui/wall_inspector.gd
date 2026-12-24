extends CanvasLayer
## Wall inspector (v0.2.1 lane L16): a parchment card for one of MY walls pieces, opened by a left click on it in
## the map / world (ui/map_overlays.gd owns it). Shows the piece's name and health; a bunker's garrison slots
## (defences.garrison_slots_at); a gun's rounds against its cap (defences.gun_cap); and the upgrade in place
## (walls.upgrade_to / upgrade_cost / upgrade_pending_at): an Upgrade button with the cost, or "waiting for the
## crew" with a Cancel. Every action is a command (ui/army_cmds.gd), never a write to the sim.
## info() is static and reads only, so tests check the card's facts without a scene.
## v030-clicks: "Take down" (walls, gates, towers, guns, and my spike traps and landmines, which open the card too),
## "Lock" / "Unlock" on a gate, "Put soldiers in" / "Bring them out" on a watchtower or bunker.

signal command(cmd: Dictionary)

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const MeView = preload("res://game/me_view.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Cmd = preload("res://ui/army_cmds.gd")
const Defences = preload("res://sim/army/defences.gd")
const Contract = preload("res://ui/contract.gd")
const Commands = preload("res://sim/commands.gd")
const CommandsArmy = preload("res://sim/army/commands_army.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")

const REFRESH_S := 0.2
const WARN := Color(1.0, 0.62, 0.5)
const DIM := Color(1, 1, 1, 0.75)
const SURE_MS := 3000   # "Take down" asks for a second press within this time
const FAR := 1 << 24     # men_for's sort key
const LINE_W := 140     # widest line of the two cost lists, art px: as wide as the gate's own lines (a phone-narrow screen is 393)
const FOOT := AD.CLIMBERS   # who climbs into a tower (the sim asks the same list)
const NICE := {"mg_nest": "MG nest", "at_gun": "AT gun", "gun_turret": "Gun turret",
	"aa_gun": "AA gun", "coastal_gun": "Coastal gun", "radar_post": "Radar post",
	"sky_launcher": "Sky launcher"}   # navy-n8: the N1 defences

var sim = null
var me := 0
var tile := Vector2i(-1, -1)
var root: Control
var card: PanelContainer
var title: Label
var lines: Label
var why: Label
var up_button: Button
var cancel_button: Button
var close_button: Button
var men_why: Label          # why no soldier can go in now
var men_row: HBoxContainer
var in_button: Button
var out_button: Button
var lock_button: Button
var down_button: Button
var squads_of := Callable()   # () -> the picked squads' ids (ui/map_overlays.gd)
var clear_of := Callable()    # () -> screen rects the card keeps off: the squad strip, the hero's bars, the menu bar (ui/map_overlays.gd)
var _placed := 0              # hash of the rects the card was last placed by
var _sure_until := 0          # Time.get_ticks_msec() up to which the next press takes it down
var _next := 0.0
var _last := ""

func _init() -> void:
	layer = 5   # with the selection card: above the map overlays (4), under the HUD (10)
	name = "WallInspector"
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	var scaler := GameTheme.apply(root)
	if scaler != null and scaler.has_signal("rescaled"):
		scaler.rescaled.connect(func(_s): _layout())
	card = PanelContainer.new()
	card.name = "WallCard"
	card.theme_type_variation = &"GamePanel"
	card.mouse_filter = Control.MOUSE_FILTER_STOP   # clicks on the card never reach the world
	root.add_child(card)
	var col := VBoxContainer.new()
	GameTheme.set_sep(col, 2)
	card.add_child(col)
	title = _label(col, "WallTitle")
	title.theme_type_variation = &"PanelTitle"
	lines = _label(col, "WallLines")
	why = _label(col, "WallWhy")
	why.modulate = WARN
	var row := HBoxContainer.new()
	GameTheme.set_sep(row, 3)
	col.add_child(row)
	up_button = _button(row, "Upgrade", "WallUpgrade")
	up_button.pressed.connect(_on_upgrade)
	cancel_button = _button(row, "Cancel upgrade", "WallUpgradeCancel")
	cancel_button.pressed.connect(_on_cancel)
	close_button = _button(row, "Close", "WallClose")
	close_button.pressed.connect(close)
	men_why = _label(col, "WallMenWhy")
	men_why.modulate = WARN
	men_row = HBoxContainer.new()
	GameTheme.set_sep(men_row, 3)
	col.add_child(men_row)
	in_button = _button(men_row, "Put soldiers in", "WallMenIn")
	in_button.pressed.connect(_on_men_in)
	out_button = _button(men_row, "Bring them out", "WallMenOut")
	out_button.pressed.connect(_on_men_out)
	var last := HBoxContainer.new()
	GameTheme.set_sep(last, 3)
	col.add_child(last)
	lock_button = _button(last, "Lock", "WallLock")
	lock_button.pressed.connect(_on_lock)
	down_button = _button(last, "Take down", "WallDown")
	down_button.pressed.connect(_on_down)
	card.visible = false

func _label(parent: Node, nm: String) -> Label:
	var l := Label.new()
	l.name = nm
	GameTheme.set_font(l, 1)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _button(parent: Node, text: String, nm: String) -> Button:
	var b := Button.new()
	b.name = nm
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = &"GameButton"
	GameTheme.set_font(b, 1)
	parent.add_child(b)
	return b

func _layout() -> void:
	if card == null:
		return
	var k := GameTheme.ui_scale
	card.reset_size()
	# Bottom-left like the selection card (ui/selection_panel.gd): clear of the HUD's Goals panel and banners, and
	# short lines (the cost has its own line) keep it left of the hotbar and the health bar at 720p.
	card.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 6 * k)
	if not card.is_inside_tree():
		return
	# Lane own-levers: the squad strip (a layer above this one) lay over the card's last lines at 1280x720, and on a
	# narrow window the menu bar did too. The card goes above whatever it would lie under.
	var over := _blocks()
	_placed = over.hash()
	var view := card.get_viewport_rect().size
	var sz := card.get_combined_minimum_size()
	var at := Vector2(6 * k, view.y - 6 * k - sz.y)
	var y := maxf(0.0, GameMenuBar.lift_over(at, sz, over, 3.0 * k))
	if y != at.y:
		card.offset_top = y - view.y
		card.offset_bottom = y + sz.y - view.y

func _blocks() -> Array:
	return clear_of.call() if clear_of.is_valid() else []

## Open on MY piece at (tx, ty). False (and closed) when there is no piece of mine there.
func open(p_sim, p_me: int, tx: int, ty: int) -> bool:
	sim = p_sim
	me = p_me
	tile = Vector2i(posmod(tx, Defs.WORLD_W), ty)
	_last = ""
	_sure_until = 0
	if not _refresh():
		close()
		return false
	card.visible = true
	_layout()
	return true

func close() -> void:
	tile = Vector2i(-1, -1)
	_last = ""
	_sure_until = 0
	if card != null:
		card.visible = false

func is_open() -> bool:
	return card != null and card.visible

func _process(delta: float) -> void:
	if not is_open():
		return
	_next -= delta
	if _next > 0.0:
		return
	_next = REFRESH_S
	if not _refresh():
		close()
	elif _blocks().hash() != _placed:   # a squad was picked or let go: the strip grew or went
		_layout()

## Rebuild the card's text when its facts changed. False = the piece is gone (or not mine any more).
func _refresh() -> bool:
	var f := info(sim, me, tile.x, tile.y)
	if f.is_empty():
		return false
	var txt := card_text(f)
	var men := {"ids": [], "why": ""}
	if int(f.slots) > 0:
		men = men_for(sim, me, tile.x, tile.y, _picked())
	var sure := Time.get_ticks_msec() < _sure_until
	var key := "%s|%s|%d|%d|%s|%s" % [txt, f.why, int(f.up_to), int(f.pending), men.why, sure]
	if key == _last:
		return true
	_last = key
	title.text = String(f.name)
	lines.text = txt
	why.text = String(f.why)
	why.visible = String(f.why) != ""
	up_button.visible = int(f.up_to) >= 0 and int(f.pending) < 0
	up_button.text = "Upgrade to %s" % pretty(Walls.kind_name(int(f.up_to))) if int(f.up_to) >= 0 else "Upgrade"
	up_button.disabled = String(f.why) != ""
	up_button.tooltip_text = String(f.why) if String(f.why) != "" else "Pay now; your builders rebuild it in place."
	cancel_button.visible = int(f.pending) >= 0
	cancel_button.tooltip_text = "Stop the upgrade; the paid difference comes back in full."
	men_row.visible = int(f.slots) > 0
	men_why.text = String(men.why)
	men_why.visible = String(men.why) != ""
	in_button.disabled = String(men.why) != ""
	in_button.tooltip_text = String(men.why) if String(men.why) != "" else "Your nearest soldiers climb in. They shoot farther from up there."
	out_button.disabled = int(f.garrison) <= 0
	out_button.tooltip_text = "Nobody is in it." if int(f.garrison) <= 0 else "Everyone in it climbs down."
	lock_button.visible = bool(f.gate)
	lock_button.text = "Unlock" if bool(f.locked) else "Lock"
	down_button.text = "Press again to take down" if sure else "Take down"
	card.reset_size()
	_layout()
	return true

## The card's body lines from info().
static func card_text(f: Dictionary) -> String:
	var out := PackedStringArray()
	if int(f.get("trap", -1)) >= 0:
		out.append("Armed" if bool(f.armed) else "It went off. Your people need\n1 %s to set it again." % ("landmine" if int(f.trap) == Defences.TRAP_MINE else "iron"))
		out.append(_back_line(f))
		return "\n".join(out)
	out.append("Health %d/%d" % [int(f.hp), int(f.hp_max)])
	if int(f.slots) > 0:
		out.append("Garrison %d/%d slots" % [int(f.garrison), int(f.slots)])
	if int(f.gun_cap) > 0:
		out.append("Rounds %d/%d" % [int(f.ammo), int(f.gun_cap)])
	if String(f.get("note", "")) != "":
		out.append(String(f.note))
	if int(f.pending) >= 0:
		out.append("Upgrading to %s" % pretty(Walls.kind_name(int(f.pending))))
		out.append("waiting for the crew")
	elif int(f.up_to) >= 0:
		out.append(_wrap_list("Upgrade costs:", String(f.get("cost", "")), ""))
	else:
		out.append("No upgrade for this piece")
	if bool(f.get("gate", false)):
		out.append("Locked: nobody gets through,\nnot even your own people." if bool(f.locked)
			else "Your people walk through it.\nLock it and nobody can.")
	out.append(_back_line(f))
	return "\n".join(out)

## "If taken down: 2 logs back", on more lines when the list is long.
static func _back_line(f: Dictionary) -> String:
	var b := String(f.get("back", ""))
	if b == "":
		return "If taken down: nothing back"
	return _wrap_list("If taken down:", b, " back")

## "head a, b, c tail", broken after the head or a comma so that no line is wider than LINE_W.
static func _wrap_list(head: String, list: String, tail: String) -> String:
	var out := ""
	var line := head
	var items := (list + tail).split(", ")
	for i in items.size():
		var it := items[i] + ("," if i < items.size() - 1 else "")
		if PixelFont.text_width(line + " " + it) > LINE_W:
			out += line + "\n"
			line = it
		else:
			line += " " + it
	return out + line

## Facts of MY piece at (tx, ty); {} = no piece of mine there. Keys: kind, name, hp, hp_max (whole hp), slots,
## garrison, gun_cap, ammo, up_to (kind id, -1 none), cost (text), pending (kind id, -1 none), why ("" = can upgrade),
## trap (Defences.TRAP_*, -1 a walls piece; a trap has kind -1), armed, gate, locked, back (what taking it down gives, "" = nothing),
## note (only when there is one: what the piece still needs to work).
static func info(s, pid: int, tx: int, ty: int) -> Dictionary:
	if s == null or tx < 0 or ty < 0 or ty >= Defs.WORLD_H:
		return {}
	var col = MeView.colony(s, pid)
	if col == null or col.get("walls") == null:
		return {}
	var w = col.walls
	var kd: int = w.kind_at(tx, ty)
	var d = s.get("defences")
	if kd < 0:
		return _trap_info(d, pid, tx, ty)
	if int(w.pid_at(tx, ty)) != pid:
		return {}
	var f := {"kind": kd, "name": pretty(Walls.kind_name(kd)), "hp": int(w.hp_at(tx, ty)) / AD.MILLI,
		"hp_max": int(w.hpmax_at(tx, ty)) / AD.MILLI, "slots": 0, "garrison": 0, "gun_cap": 0, "ammo": 0,
		"up_to": Walls.upgrade_to(kd), "cost": "", "pending": int(w.upgrade_pending_at(tx, ty)), "why": "",
		"trap": -1, "armed": false, "gate": Walls.kind_name(kd) in Walls.GATES, "locked": bool(w.is_locked(tx, ty)),
		"back": _list_text(w.refund_of(tx, ty))}
	# Slots and gun cap from the piece kind (the Defences rules): the Sim binds defences.walls only when a walls
	# command rebuilds its view, so a piece placed any other way (a load, QA, tests) would read 0 slots / a turret cap.
	f.slots = Defences.BUNKER_SLOTS if kd == Walls.BUNKER else (Defences.GARRISON_SLOTS if kd == Walls.TOWER else 0)
	var gk := Defences.gun_of_kind(kd)
	if gk >= 0 and gk < Defences.G_CAP.size():
		f.gun_cap = int(Defences.G_CAP[gk])
	if d != null and d.get("walls") != null:
		f.slots = int(d.garrison_slots_at(tx, ty))
		if Walls.is_gun(kd):
			f.gun_cap = int(d.gun_cap(tx, ty))
	if d != null:
		if int(f.slots) > 0:
			f.garrison = int(d.garrison_count(tx, ty))
		if Walls.is_gun(kd):
			f.ammo = maxi(0, int(d.turret_ammo(tx, ty)))   # -1 = no gun row yet
		if kd == Walls.SKY_LAUNCHER and d.get("walls") != null and not d.radar_near(ty * Defs.WORLD_W + tx, pid):
			f["note"] = "Needs a radar post close by"
	if int(f.up_to) >= 0:
		f.cost = _cost_text(w.upgrade_cost(tx, ty))
		if int(f.pending) < 0:
			f.why = String(w.can_upgrade(tx, ty, int(f.up_to), pid))
			if f.why == "" and col.get("tech") != null and col.tech.has_method("kind_unlocked"):
				var tn := Walls.kind_name(int(f.up_to))
				if tn in Walls.KINDS_V021 and not col.tech.kind_unlocked(tn):
					f.why = "needs its research first"
	return f

static func _trap_info(d, pid: int, tx: int, ty: int) -> Dictionary:
	if d == null or not d.has_trap(tx, ty) or int(d.trap_pid(tx, ty)) != pid:
		return {}
	var tk: int = d.trap_kind(tx, ty)
	return {"kind": -1, "name": "Landmine" if tk == Defences.TRAP_MINE else "Spike trap", "hp": 0, "hp_max": 0, "slots": 0,
		"garrison": 0, "gun_cap": 0, "ammo": 0, "up_to": -1, "cost": "", "pending": -1, "why": "", "trap": tk,
		"armed": bool(d.trap_armed(tx, ty)), "gate": false, "locked": false, "back": _list_text(d.trap_refund(tx, ty))}

## The soldiers "Put soldiers in" sends into MY tower at (tx, ty): {ids, why}, why = "" when it can. `picked` = the
## squads the player picked; none picked = the squad of the nearest free soldier. The sim's rules are
## CommandsArmy.garrison_in: mine, on foot here, not down or running, not swimming, in no tower yet, within
## GARRISON_REACH tiles, and a free place. Nearest first, then the lower id.
static func men_for(s, pid: int, tx: int, ty: int, picked) -> Dictionary:
	var army = s.get("army")
	var d = s.get("defences")
	var col = MeView.colony(s, pid)
	if army == null or d == null or col == null:
		return {"ids": [], "why": "You have no free soldiers."}
	var kd: int = col.walls.kind_at(tx, ty)
	var room: int = (Defences.BUNKER_SLOTS if kd == Walls.BUNKER else Defences.GARRISON_SLOTS) - int(d.garrison_count(tx, ty))
	if room <= 0:
		return {"ids": [], "why": "No free place left."}
	var fac := AD.player_faction(pid)
	var rows := PackedInt64Array()   # distance * FAR + id, so a sort gives the nearest first, then the lower id
	for u in int(army.n):
		if int(army.faction[u]) != fac or not (int(army.cls[u]) in FOOT) or int(army.wet[u]) != 0:
			continue
		var st: int = army.state[u]
		if (st != AD.St.IDLE and st != AD.St.MOVE and st != AD.St.FIGHT) or int(d.garrison_tower(u)) >= 0:
			continue
		if not picked.is_empty() and not picked.has(int(army.squad[u])):
			continue
		var dx: int = posmod(int(army.x[u]) / Defs.SUB - tx + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2
		rows.append(maxi(absi(dx), absi(int(army.y[u]) / Defs.SUB - ty)) * FAR + u)
	if rows.is_empty():
		return {"ids": [], "why": "You have no free soldiers." if picked.is_empty() else "Nobody in the picked squad\ncan climb in."}
	rows.sort()
	if rows[0] / FAR > CommandsArmy.GARRISON_REACH:
		return {"ids": [], "why": "Your soldiers are too far away.\nBring them within %d tiles." % CommandsArmy.GARRISON_REACH}
	var sq: int = army.squad[rows[0] % FAR]
	var ids: Array = []
	for r in rows:
		if ids.size() >= room or r / FAR > CommandsArmy.GARRISON_REACH:
			break
		if picked.is_empty() and int(army.squad[r % FAR]) != sq:
			continue
		ids.append(r % FAR)
	return {"ids": ids, "why": ""}

func _picked():
	return squads_of.call() if squads_of.is_valid() else PackedInt32Array()

static func _cost_text(cost) -> String:
	var t := _list_text(cost)
	return t if t != "" else "free"

## "2 logs, 1 cut stone" from a per resource Array, "" when all are 0.
static func _list_text(cost) -> String:
	var parts := PackedStringArray()
	if cost is Array:
		for i in mini((cost as Array).size(), Defs.RES_NAMES.size()):
			if int(cost[i]) > 0:
				parts.append(Contract.amount(int(cost[i]), i))
	return ", ".join(parts)

## "concrete_wall" -> "Concrete wall"; "mg_nest" -> "MG nest".
static func pretty(kn: String) -> String:
	if NICE.has(kn):
		return NICE[kn]
	var s := kn.replace("_", " ")
	return s.substr(0, 1).to_upper() + s.substr(1) if s != "" else "?"

func _tick() -> int:
	return int(sim.tick) if sim != null else 0

func _on_upgrade() -> void:
	var f := info(sim, me, tile.x, tile.y)
	if f.is_empty() or int(f.up_to) < 0 or String(f.why) != "":
		return
	command.emit(Cmd.wall_upgrade(_tick(), tile.x, tile.y, Walls.kind_name(int(f.up_to))))
	_last = ""

func _on_cancel() -> void:
	var f := info(sim, me, tile.x, tile.y)
	if f.is_empty() or int(f.pending) < 0:
		return
	command.emit(Cmd.wall_upgrade_cancel(_tick(), tile.x, tile.y))
	_last = ""

func _on_men_in() -> void:
	var f := info(sim, me, tile.x, tile.y)
	if f.is_empty() or int(f.slots) <= 0:
		return
	var men := men_for(sim, me, tile.x, tile.y, _picked())
	if String(men.why) == "":
		command.emit(Commands.garrison(_tick(), tile.x, tile.y, men.ids))
	_last = ""

func _on_men_out() -> void:
	var f := info(sim, me, tile.x, tile.y)
	if f.is_empty() or int(f.garrison) <= 0:
		return
	command.emit(Commands.ungarrison(_tick(), Array(sim.defences.garrison_units(tile.x, tile.y))))
	_last = ""

func _on_lock() -> void:
	var f := info(sim, me, tile.x, tile.y)
	if f.is_empty() or not bool(f.gate):
		return
	command.emit(Commands.gate_lock(_tick(), tile.x, tile.y, not bool(f.locked)))
	_last = ""

## The first press only asks; the second within SURE_MS sends it.
func _on_down() -> void:
	var f := info(sim, me, tile.x, tile.y)
	if f.is_empty():
		return
	if Time.get_ticks_msec() >= _sure_until:
		_sure_until = Time.get_ticks_msec() + SURE_MS
		_refresh()
		return
	_sure_until = 0
	if int(f.trap) >= 0:
		command.emit(Commands.trap_remove(_tick(), tile.x, tile.y))
	else:
		command.emit(Commands.wall_remove(_tick(), tile.x, tile.y))
	_last = ""

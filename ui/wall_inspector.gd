extends CanvasLayer
## Wall inspector (v0.2.1 lane L16): a parchment card for one of MY walls pieces, opened by a left click on it in
## the map / world (ui/map_overlays.gd owns it). Shows the piece's name and health; a bunker's garrison slots
## (defences.garrison_slots_at); a gun's rounds against its cap (defences.gun_cap); and the upgrade in place
## (walls.upgrade_to / upgrade_cost / upgrade_pending_at): an Upgrade button with the cost, or "waiting for the
## crew" with a Cancel. Every action is a command (ui/army_cmds.gd), never a write to the sim.
## info() is static and reads only, so tests check the card's facts without a scene.

signal command(cmd: Dictionary)

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const MeView = preload("res://game/me_view.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Cmd = preload("res://ui/army_cmds.gd")
const Defences = preload("res://sim/army/defences.gd")
const Contract = preload("res://ui/contract.gd")

const REFRESH_S := 0.2
const WARN := Color(1.0, 0.62, 0.5)
const DIM := Color(1, 1, 1, 0.75)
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

## Open on MY piece at (tx, ty). False (and closed) when there is no piece of mine there.
func open(p_sim, p_me: int, tx: int, ty: int) -> bool:
	sim = p_sim
	me = p_me
	tile = Vector2i(posmod(tx, Defs.WORLD_W), ty)
	_last = ""
	if not _refresh():
		close()
		return false
	card.visible = true
	_layout()
	return true

func close() -> void:
	tile = Vector2i(-1, -1)
	_last = ""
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

## Rebuild the card's text when its facts changed. False = the piece is gone (or not mine any more).
func _refresh() -> bool:
	var f := info(sim, me, tile.x, tile.y)
	if f.is_empty():
		return false
	var txt := card_text(f)
	var key := "%s|%s|%d|%d" % [txt, f.why, int(f.up_to), int(f.pending)]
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
	card.reset_size()
	_layout()
	return true

## The card's body lines from info().
static func card_text(f: Dictionary) -> String:
	var out := PackedStringArray()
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
		out.append("Cost: %s" % String(f.get("cost", "")))
	else:
		out.append("No upgrade for this piece")
	return "\n".join(out)

## Facts of MY piece at (tx, ty); {} = no piece of mine there. Keys: kind, name, hp, hp_max (whole hp), slots,
## garrison, gun_cap, ammo, up_to (kind id, -1 none), cost (text), pending (kind id, -1 none), why ("" = can upgrade),
## note (only when there is one: what the piece still needs to work).
static func info(s, pid: int, tx: int, ty: int) -> Dictionary:
	if s == null or tx < 0 or ty < 0 or ty >= Defs.WORLD_H:
		return {}
	var col = MeView.colony(s, pid)
	if col == null or col.get("walls") == null:
		return {}
	var w = col.walls
	var kd: int = w.kind_at(tx, ty)
	if kd < 0 or int(w.pid_at(tx, ty)) != pid:
		return {}
	var d = s.get("defences")
	var f := {"kind": kd, "name": pretty(Walls.kind_name(kd)), "hp": int(w.hp_at(tx, ty)) / AD.MILLI,
		"hp_max": int(w.hpmax_at(tx, ty)) / AD.MILLI, "slots": 0, "garrison": 0, "gun_cap": 0, "ammo": 0,
		"up_to": Walls.upgrade_to(kd), "cost": "", "pending": int(w.upgrade_pending_at(tx, ty)), "why": ""}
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

static func _cost_text(cost) -> String:
	var parts := PackedStringArray()
	if cost is Array:
		for i in mini((cost as Array).size(), Defs.RES_NAMES.size()):
			if int(cost[i]) > 0:
				parts.append(Contract.amount(int(cost[i]), i))
	return ", ".join(parts) if not parts.is_empty() else "free"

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

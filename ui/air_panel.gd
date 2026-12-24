extends Control
## navy-n9: the air panel on the M map, shown while a squad of mine with based planes is selected (one airport's
## planes are one squad: a wing). The same code-drawn wooden frame, ink outlines and plank buttons as the ARMY and
## Navy panels (ui/army_map_panel.gd, ui/navy_panel.gd). Per plane: kind, hp, a fuel bar with its bingo tick (the
## fuel the sim keeps to get home from where it is: leg home + Air.RESERVE), ammo, and "shaken: grounded" when its
## morale is under AD.WAVER (the sim then refuses every sortie but base and home); then where the wing is based and
## what its lead is doing. The six air orders (Go, Strike, Scout, Patrol, Home, Base): Home is sent at once, the rest
## arm a map cursor with the wing's range ring (fuel there and back; one way for Base). Left-click sends, right-click
## or Esc drops it (Owen's one click rule). A point the sim would refuse shows the sim's own reason and is not sent.
## A ground army order given to a plane squad (right-click, a hotkey) is refused by the sim (OrdersArmy.E_PLANES);
## the panel shows that line. Reads the sim only; orders go out as real air_order commands (ov.command).

const NavyPanel = preload("res://ui/navy_panel.gd")
const AMP = preload("res://ui/army_map_panel.gd")
const SquadChips = preload("res://ui/squad_chips.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Air = preload("res://sim/army/air.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const Vehicles = preload("res://sim/army/vehicles.gd")
const CommandsArmy = preload("res://sim/army/commands_army.gd")

const W_ART := 160
const PAD := 4
const HEAD := 15
const ROW := 12
const BTN := 14
const MAX_PLANES := 4
const TOP_ART := 26
const ORDERS := [["go", "Go"], ["strike", "Strike"], ["scout", "Scout"], ["patrol", "Patrol"], ["home", "Home"],
	["base", "Base"]]
const SORTIES := ["go", "strike", "scout", "patrol"]
const EVT := "Can't order that: "
const WATCH_S := 6.0               # seconds the panel waits for the sim's refusal after a send
const NOTE_S := 5.0                # a disabled button's reason stays this long
const RAYS := 72                   # range ring: directions searched
const GREEN := Color(0.45, 0.85, 0.45)
const NEWS_S := 0.25               # the air news poll (runs with the panel hidden too)
const OP_NAME := {Air.OP_GO: "go", Air.OP_STRIKE: "strike", Air.OP_SCOUT: "scout", Air.OP_HOME: "home",
	Air.OP_PATROL: "patrol"}

var ov = null                      # ui/map_overlays.gd
var sq := -1                       # the plane squad shown
var mode := ""                     # the armed order ("" none): go, strike, scout, patrol, base
var hover := Vector2i(-1, -1)      # tile under the cursor while armed
var why := ""                      # the sim's reason the hover point would be refused ("" = it would fly)
var note := ""                     # a refused button press: the sim's reason (shown NOTE_S)
var refusal := ""                  # the sim's "Can't order that: ..." line after my last send
var sent := ""                     # the last order sent ("" none; "ground" = an army order to a plane squad)
var title := ""
var rows: Array = []               # per plane: [name, hp, hpmax, fuel, fuelmax, bingo, ammo, ammomax, shaken, riders]
var more := 0
var based_txt := ""
var doing_txt := ""
var ring: PackedVector2Array = PackedVector2Array()   # the range ring (tile coords, unwrapped round the lead)
var label_rect := Rect2()          # the cursor label last drawn, root coords (qa)
var lines := PackedStringArray()   # the status line, wrapped
var status_col := AMP.PAPER
var _hits: Array = []              # [Rect2 (local), id]
var _rows_y: Array = []            # per shown plane: [top, height]
var _t := 0.0
var _note_t := 0.0
var _watch := 0.0
var _wt := 0.0
var _snap: Array = []
var _font: Font
var _k := 2.0
var _rkey := ""
var news_last: Array = []          # step 4: the lines the last poll posted (tests)
var _nsim = null                   # the sim the news poll last read (a new one re-primes silently)
var _ntick := -1                   # army log entries up to this tick are read
var _nplane := {}                  # my plane squads at the last poll: sq -> kind name
var _nride := {}                   # my squads riding a plane at the last poll: sq -> true
var _nt := 0.0

func _init(p_ov = null) -> void:
	name = "AirPanel"
	add_to_group(&"banner_dodge")
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	if p_ov != null:
		ov = p_ov
		p_ov.add_child(self)
		p_ov.root.draw.connect(_draw_map)
		p_ov.command.connect(_on_command)

# --- Read ---------------------------------------------------------------------------------------------------

## Any live member of squads `ids` is a based plane (the sim then refuses ground army orders: OrdersArmy E_PLANES).
static func has_planes(army, ids) -> bool:
	if army == null:
		return false
	for s in ids:
		if s < 0 or s >= army.squads.n or not army.squads.is_live(s):
			continue
		for u in army.squads.members[s]:
			if army.is_live(u) and Air.based(army, u):
				return true
	return false

## The first selected squad of mine with a based plane; -1 none.
func plane_squad() -> int:
	var army = ov._army() if ov != null else null
	if army == null or ov.chips == null:
		return -1
	var fac := AD.player_faction(ov.me)
	for s in ov.chips.selected:
		if s >= 0 and s < army.squads.n and army.squads.is_live(s) and army.squads.faction[s] == fac \
				and has_planes(army, [s]):
			return s
	return -1

## The air panel is up: the M map open, the HUD shown and a plane squad of mine selected.
func on() -> bool:
	return ov != null and ov.sim != null and ov.main != null and ov._in_map() and ov.chips != null \
		and ov.chips.shown and plane_squad() >= 0

## The planes Air.order flies for squad s: based, not falling, not free (ascending row).
static func members(army, s: int) -> PackedInt32Array:
	var mem := PackedInt32Array()
	if army == null or s < 0 or s >= army.squads.n or not army.squads.is_live(s):
		return mem
	for u in army.squads.members[s]:
		if Air.based(army, u) and army.state[u] != AD.St.DOWNED and army.state[u] != AD.St.FREE:
			mem.append(u)
	mem.sort()
	return mem

func _pid(army, s: int) -> int:
	return AD.faction_pid(army.squads.faction[s])

## Air's own port lookups read army.sim (null between ticks in the game): bound to the overlay's sim for the call.
func _bind(army):
	var old = army.sim
	army.sim = ov.sim
	return old

## Airport record of id if it is a live airport of player pid ({} none): the sim's own Air._own_airport.
func airport(army, id: int, pid: int) -> Dictionary:
	var old = _bind(army)
	var p: Dictionary = Air._own_airport(army, id, pid)
	army.sim = old
	return p

## The fuel plane u keeps to get home from where it is now (the sim's bingo: Air._check turns it home at this); -1 =
## its home airport is gone.
func bingo(army, u: int) -> int:
	var p := airport(army, army.base[u], AD.faction_pid(army.faction[u]))
	if p.is_empty():
		return -1
	return (Vessel.leg_len(Air._tile(army, u), p.berth) + Air.RESERVE) * Vehicles.BURN_AIR

## Per plane of squad s: [name, hp, hpmax, fuel, fuelmax, bingo, ammo, ammomax, shaken, riders] (the sim's columns).
func plane_rows(s: int) -> Array:
	var out: Array = []
	var army = ov._army()
	for u in members(army, s):
		var nm := Air._kname(army, u)
		nm = nm.substr(0, 1).to_upper() + nm.substr(1)
		var rid := 0
		var sh = army.get("ships")
		if sh != null and sh.cargo.has(u):
			var cg: PackedInt32Array = sh.cargo[u]
			rid = cg.size()
		out.append([nm, int(army.hp[u]) / 1000, int(army.hpmax[u]) / 1000, int(army.fuel[u]), int(army.fuelmax[u]),
			bingo(army, u), int(army.ammo[u]), int(army.ammomax[u]), int(army.morale[u]) < AD.WAVER, rid])
	return out

## "Based: Airport 2 (outpost)" for the wing's lead.
func based_text(s: int) -> String:
	var army = ov._army()
	var mem := members(army, s)
	if mem.is_empty():
		return ""
	var u: int = mem[0]
	var pid := _pid(army, s)
	var p := airport(army, army.base[u], pid)
	if p.is_empty():
		return "Based: its home airport is gone"
	var tr = ov.sim.get("transport")
	var nm: String = tr.port_name(int(p.id)) if tr != null else "airport"
	return "Based: %s%s" % [nm, " (outpost)" if int(p.get("ob", 0)) != 0 else ""]

## "Doing: ..." from the wing lead's mission word (the sim's vwp: op | phase << 4, 0 = parked).
func doing_text(s: int) -> String:
	var army = ov._army()
	var mem := members(army, s)
	if mem.is_empty():
		return ""
	var m: int = army.vwp[mem[0]]
	if m == 0:
		return "Doing: parked"
	var op := m & 15
	var phs := m >> 4
	var nm := String(OP_NAME.get(op, "flying"))
	if op == Air.OP_HOME:
		return "Doing: flying home"
	if phs == Air.PH_BACK:
		return "Doing: %s, flying home" % nm
	match phs:
		Air.PH_OUT:
			return "Doing: %s, flying out" % nm
		Air.PH_STATION:
			return "Doing: %s, %s" % [nm, "striking" if op == Air.OP_STRIKE else "on station"]
		Air.PH_LEG:
			return "Doing: patrol, leg over home"
	return "Doing: " + nm

## The sim's refusal for pressing order `op` before any point is picked ("" = it can be armed): Air.order's checks
## that do not need a point, in its order (E_NONE, E_ARMS, then per plane E_SHAKEN and E_HOMELESS).
func button_refusal(op: String) -> String:
	var army = ov._army() if ov != null else null
	var mem := members(army, sq)
	if mem.is_empty():
		return Air.E_NONE
	if op == "home" or op == "base":
		return ""
	if op == "strike":
		var armed := false
		for u in mem:
			armed = armed or army.dmg[u] > 0
		if not armed:
			return Air.E_ARMS
	var pid := _pid(army, sq)
	for u in mem:
		if army.morale[u] < AD.WAVER:
			return Air.E_SHAKEN % Air._kname(army, u)
		if airport(army, army.base[u], pid).is_empty():
			return Air.E_HOMELESS
	return ""

## The sim's refusal for order `op` to tile t ("" = it flies): Air.order's checks, all or nothing, without acting.
func check(op: String, t: Vector2i) -> String:
	var army = ov._army() if ov != null else null
	var mem := members(army, sq)
	if mem.is_empty():
		return Air.E_NONE
	if op != "home" and (t.y < 0 or t.y >= Defs.WORLD_H):
		return Air.E_POINT
	var pt := Vector2i(posmod(t.x, Defs.WORLD_W), t.y)
	var pid := _pid(army, sq)
	var old = _bind(army)
	var r := _check(army, mem, pid, op, pt)
	army.sim = old
	if r == "" and op == "strike":   # lane pacts: no strike on a partner's town
		r = ov.sim.relations.pact_refusal(ov.sim, pid, CommandsArmy.air_order(int(ov.sim.tick), sq, op, pt.x, pt.y))
	return r

func _check(army, mem: PackedInt32Array, pid: int, op: String, pt: Vector2i) -> String:
	var nb := 0
	if op == "base":
		nb = Air._airport_at(army, pid, pt)
		if nb == 0:
			return Air.E_NOBASE
		var inc := 0
		for u in mem:
			inc += 1 if army.base[u] != nb else 0
		var ef := Air.berth_refusal(army, Air._own_airport(army, nb, pid), inc) if inc > 0 else ""
		if ef != "":
			return ef
	if op == "strike":
		var armed := false
		for u in mem:
			armed = armed or army.dmg[u] > 0
		if not armed:
			return Air.E_ARMS
	for u in mem:
		var here := Air._tile(army, u)
		if op == "home":
			continue
		if op == "base":
			var nbp := Air._own_airport(army, nb, pid)
			if (Vessel.leg_len(here, nbp.berth) + Air.RESERVE) * Vehicles.BURN_AIR > army.fuel[u]:
				return Air.E_FUEL_BASE % Air._kname(army, u)
			continue
		if army.morale[u] < AD.WAVER:
			return Air.E_SHAKEN % Air._kname(army, u)
		var hp := Air._own_airport(army, army.base[u], pid)
		if hp.is_empty():
			return Air.E_HOMELESS
		var need := (Vessel.leg_len(here, pt) + Vessel.leg_len(pt, hp.berth) + Air.RESERVE) * Vehicles.BURN_AIR
		if need > army.fuel[u]:
			return Air.E_FUEL % Air._kname(army, u)
	return ""

## Tile t is within every plane's fuel for the armed order (there and back home; one way + RESERVE for base).
func _in_range(army, mem: PackedInt32Array, pid: int, t: Vector2i) -> bool:
	for u in mem:
		var here := Air._tile(army, u)
		if mode == "base":
			if (Vessel.leg_len(here, t) + Air.RESERVE) * Vehicles.BURN_AIR > army.fuel[u]:
				return false
			continue
		var hp := Air._own_airport(army, army.base[u], pid)
		if hp.is_empty():
			return false
		if (Vessel.leg_len(here, t) + Vessel.leg_len(t, hp.berth) + Air.RESERVE) * Vehicles.BURN_AIR > army.fuel[u]:
			return false
	return true

## The range ring for the armed order: per direction from the lead, the farthest tile every plane can fly to (and
## back): a binary search on the sim's own fuel rule (Chebyshev legs, so the ring is squarish, as the sim flies).
func calc_ring() -> void:
	ring = PackedVector2Array()
	var army = ov._army()
	var mem := members(army, sq)
	if mode == "" or mode == "home" or mem.is_empty():
		return
	var pid := _pid(army, sq)
	var c := Air._tile(army, mem[0])
	var reach := 0
	for u in mem:
		reach = maxi(reach, int(army.fuel[u]) / maxi(1, Vehicles.BURN_AIR))
	var old = _bind(army)
	for i in RAYS:
		var ang := TAU * float(i) / float(RAYS)
		var dir := Vector2(cos(ang), sin(ang))
		var lo := 0
		var hi := reach
		while lo < hi:
			var mid := (lo + hi + 1) / 2
			var p := Vector2(c) + dir * float(mid)
			var t := Vector2i(posmod(roundi(p.x), Defs.WORLD_W), clampi(roundi(p.y), 0, Defs.WORLD_H - 1))
			if _in_range(army, mem, pid, t):
				lo = mid
			else:
				hi = mid - 1
		ring.append(Vector2(c) + Vector2(0.5, 0.5) + dir * float(lo))
	army.sim = old

# --- Orders -------------------------------------------------------------------------------------------------

## Arm order `op` (the same button again drops it); Home is sent at once.
func start(op: String) -> void:
	sq = plane_squad()
	if sq < 0:
		return
	var r := button_refusal(op)
	if r != "":
		note = r
		_note_t = NOTE_S
		return
	note = ""
	if op == "home":
		cancel()
		send("home", Vector2i(-1, -1))
		return
	if mode == op:
		cancel()
		return
	if ov._tool != "":
		ov.cancel_tool()
	mode = op
	hover = Vector2i(-1, -1)
	why = ""
	refusal = ""
	sent = ""
	_watch = 0.0
	calc_ring()

func cancel() -> void:
	mode = ""
	hover = Vector2i(-1, -1)
	why = ""
	ring = PackedVector2Array()

## A left-click on tile t while armed: sends when the sim would take it, else shows the sim's reason (stays armed).
func pick(t: Vector2i) -> bool:
	if mode == "":
		return false
	hover = t
	why = check(mode, t)
	if why != "":
		return false
	send(mode, t)
	return true

func send(op: String, t: Vector2i) -> void:
	var cmd := CommandsArmy.air_order(int(ov.sim.tick), sq, op, t.x, t.y)
	_arm_watch(op)
	cancel()
	ov.command.emit(cmd)

func _arm_watch(what: String) -> void:
	_snap = _msgs()
	_watch = WATCH_S
	refusal = ""
	sent = what

## Any command the overlay sends: a ground army order naming a selected plane squad starts the refusal watch.
func _on_command(cmd: Dictionary) -> void:
	if String(cmd.get("type", "")) != "army_order":
		return
	var ids: Array = Array(cmd.get("squads", []))
	if has_planes(ov._army(), ids):
		_arm_watch("ground")

## My message lines, oldest first: the "?" helper's ring (main feeds it every frame, then clears sim.events), else the
## sim's own list (tests and harnesses without the helper).
func _msgs() -> Array:
	var out: Array = []
	var m = ov.main if ov != null else null
	var h = m.get("helper") if m is Object else null
	var ev = h.get("events") if h is Object else null
	if ev is Object and ev.has_method(&"items"):
		for it in ev.items():
			out.append(String(it[2]))
		return out
	if ov != null and ov.sim != null:
		var to = ov.sim.get("event_to")
		for i in ov.sim.events.size():
			var tgt := int(to[i]) if to is Array and i < (to as Array).size() else -1
			if tgt == -1 or tgt == ov.me:
				out.append(String(ov.sim.events[i]))
	return out

## The newest "Can't order that: ..." line added since the send ("" none). The lists keep their newest lines only, so
## the send-time copy is lined up with the current one by its longest matching tail (game/navy_route_view.gd).
func check_refusal() -> String:
	var ev := _msgs()
	var n := _snap.size()
	var from := ev.size()
	for d in n + 1:
		var k := n - d
		if k <= ev.size() and _snap.slice(d) == ev.slice(0, k):
			from = k
			break
	for i in range(ev.size() - 1, from - 1, -1):
		if String(ev[i]).begins_with(EVT):
			return String(ev[i])
	return ""

func _process(delta: float) -> void:
	_nt -= delta
	if _nt <= 0.0:
		_nt = NEWS_S
		poll_news()
	if mode != "" and (not on() or plane_squad() != sq):
		cancel()
	if _note_t > 0.0:
		_note_t -= delta
		if _note_t <= 0.0:
			note = ""
	if _watch > 0.0:
		_watch -= delta
		_wt -= delta
		if _wt <= 0.0:
			_wt = 0.2
			var r := check_refusal()
			if r != "":
				refusal = r
				_watch = 0.0
	_t -= delta
	if _t > 0.0 and mode == "":
		return
	_t = 0.2
	refresh()

# --- News (step 4) -------------------------------------------------------------------------------------------

## The sim tells me when a plane breaks off, turns for home on fuel, crashes dry or loses its airport (air.gd _news);
## it has no line for a plane shot down or for riders lost with a plane over the sea. Those two are read here from the
## army's death log (Combat.log_why: "a <kind> died (<cause>)" per squad) and posted on the same news path (sim.event:
## view only, never hashed or saved): one line per kind per poll, so a dogfight is never a burst of toasts.
func poll_news() -> void:
	news_last = []
	var army = ov._army() if ov != null else null
	if army == null:
		_nsim = null
		return
	var lw: Array = army.log_why
	var fresh: bool = _nsim != ov.sim
	if fresh:
		_nsim = ov.sim
		_ntick = -1
		for e in lw:
			_ntick = maxi(_ntick, int(e.get("tick", -1)))
	var down := {}       # kind -> count
	var lost := 0
	var top := _ntick
	for e in lw:
		var tk := int(e.get("tick", -1))
		if tk <= _ntick or String(e.get("cause", "")) != "dead":
			continue
		top = maxi(top, tk)
		var sq_e := int(e.get("sq", -1))
		var ev := String(e.get("evidence", ""))
		if _nplane.has(sq_e) and ev.ends_with("(shot down)"):
			var kn := ev.trim_prefix("a ").get_slice(" died", 0).replace("_", " ")
			down[kn] = int(down.get(kn, 0)) + 1
		elif _nride.has(sq_e) and ev.ends_with("(drowned)"):
			lost += 1
	_ntick = top
	if not fresh:
		for kn in down:
			var n: int = down[kn]
			_post("A %s was shot down." % kn if n == 1 else "%d %ss were shot down." % [n, kn])
		if lost > 0:
			_post("A rider was lost at sea when the plane went down." if lost == 1 else
				"%d riders were lost at sea when the plane went down." % lost)
	_track(army)

func _post(msg: String) -> void:
	news_last.append(msg)
	ov.sim.event(msg, ov.me)

## My plane squads and the squads riding my planes now (the next poll's log entries are matched against these).
func _track(army) -> void:
	_nplane = {}
	_nride = {}
	var fac := AD.player_faction(ov.me)
	for s in army.squads.n:
		if not army.squads.is_live(s) or army.squads.faction[s] != fac:
			continue
		for u in army.squads.members[s]:
			if army.is_live(u) and Air.based(army, u):
				_nplane[s] = true
				break
	var sh = army.get("ships")
	if sh == null:
		return
	for c in sh.cargo:
		if c < 0 or c >= army.n or not army.is_live(c) or not Air.based(army, c) or army.faction[c] != fac:
			continue
		var cg: PackedInt32Array = sh.cargo[c]
		for v in cg:
			if v >= 0 and v < army.n and army.squad[v] >= 0:
				_nride[int(army.squad[v])] = true

# --- Input (ui/map_overlays.gd hooks) -----------------------------------------------------------------------

## Map mouse while armed: motion = the hover point (not eaten), left = send there, right = drop the order.
func input(e: InputEvent) -> bool:
	if mode == "" or ov == null or not ov._in_map():
		return false
	if e is InputEventMouseMotion:
		var h: Vector2i = ov._tile_of(ov.to_tile(e.position))
		if h != hover:
			hover = h
			why = check(mode, h)
		return false
	if e is InputEventMouseButton and (e.button_index == MOUSE_BUTTON_LEFT or e.button_index == MOUSE_BUTTON_RIGHT):
		if e.pressed:
			if e.button_index == MOUSE_BUTTON_RIGHT:
				cancel()
			else:
				pick(ov._tile_of(ov.to_tile(e.position)))
			refresh()
		return true
	return false

func escape() -> bool:
	if mode == "":
		return false
	cancel()
	refresh()
	return true

# --- Panel --------------------------------------------------------------------------------------------------

func refresh() -> void:
	var up := on()
	if visible != up:
		visible = up
	if not up:
		_dodge_keys(false)
		return
	var s := plane_squad()
	if s != sq:
		cancel()
		sq = s
	var army = ov._army()
	title = "AIR  " + SquadChips.kind_name(army, sq)
	rows = plane_rows(sq)
	based_txt = based_text(sq)
	doing_txt = doing_text(sq)
	if mode != "":
		NavyPanel.drop_stale(ov.main, EVT + why + "." if why != "" else "")   # step 5: a stale refusal toast goes
	if mode != "" and Engine.get_process_frames() % 30 == 0:
		calc_ring()     # the planes fly on and burn fuel: the ring follows them
	_layout()
	_dodge_keys(true)
	queue_redraw()
	if ov.root != null:
		ov.root.queue_redraw()

## The map's key card (game/map_view.gd, bottom right) or null.
func _key_card() -> Control:
	var mv = ov.main.get("map_view") if ov != null and ov.main != null else null
	return mv.get("_keys_panel") as Control if mv != null else null

## The panel is taller than the Navy one (two lines per plane) and at 1280x720 / 1920x1080 it reached down over the
## map's key card, whose army keys (G/F/E/B/R/H/X) are not a plane wing's orders anyway: the card hides while the
## panel would sit on it and comes back when the panel goes (or no longer reaches it).
var _hid_keys := false

func _dodge_keys(up: bool) -> void:
	var kc := _key_card()
	if kc == null:
		return
	var over := up and get_global_rect().intersects(kc.get_global_rect())
	if over and kc.visible:
		kc.visible = false
		_hid_keys = true
	elif not over and _hid_keys:
		kc.visible = true
		_hid_keys = false

## The armed order's hint (UI guidance; refusals are always the sim's own words).
func hint_text() -> String:
	match mode:
		"go":
			return "Click a point to hold over (fighters take on planes within %d tiles)." % Air.COVER_R
		"strike":
			return "Click a point to strike soldiers and vehicles within %d tiles." % Air.STRIKE_R
		"scout":
			return "Click a point to fly over and look, then home."
		"patrol":
			return "Click the far end of a beat flown out and back over home."
		"base":
			return "Click one of your airports to move the planes there (riders fly with them)."
	return ""

## The status line: [text, colour].
func status() -> Array:
	if note != "":
		return [EVT + note + ".", AMP.RED.lightened(0.35)]
	if refusal != "":
		return [refusal, AMP.RED.lightened(0.35)]
	if mode != "":
		if why != "" and hover.x >= 0:
			return [EVT + why + ".", AMP.RED.lightened(0.35)]   # worded as the sim would refuse it
		return [hint_text() + " Right-click or Esc cancels.", AMP.PAPER]
	if sent != "" and _watch > 0.0:
		return ["Order sent.", GREEN]
	return ["Pick an order.", AMP.DIM]

func _layout() -> void:
	_k = float(GameTheme.ui_scale)
	var k := _k
	if _font == null:
		_font = PixelFont.get_font_outlined()
	var fs := PixelFont.size_for(GameTheme.ui_scale)
	var vp := get_viewport_rect().size if is_inside_tree() else Vector2(1280, 720)
	var w := W_ART * k
	var lh := float(fs) + 2.0 * k
	_hits.clear()
	_rows_y.clear()
	var y := (PAD + HEAD) * k
	var shown := mini(rows.size(), MAX_PLANES)
	more = rows.size() - shown
	for i in shown:
		var row: Array = rows[i]
		var h := 2 * ROW * k + (ROW * k if bool(row[8]) or int(row[9]) > 0 else 0.0)
		_rows_y.append([y, h])
		y += h
	if more > 0:
		y += ROW * k
	y += 2 * k
	y += 2 * lh      # Based / Doing
	y += 2 * k
	var bw := (w - 2 * PAD * k - 2 * 2 * k) / 3.0
	for i in ORDERS.size():
		var c := i % 3
		var r := i / 3
		_hits.append([Rect2(PAD * k + c * (bw + 2 * k), y + r * (BTN + 2) * k, bw, BTN * k), String(ORDERS[i][0])])
	y += 2 * (BTN + 2) * k
	if mode != "":
		_hits.append([Rect2(PAD * k, y, w - 2 * PAD * k, BTN * k), "cancel"])
		y += (BTN + 2) * k
	var st := status()
	lines = ov.wrap_text(_font, String(st[0]), fs, w - 2 * PAD * k - 2 * k)
	status_col = st[1]
	y += 2 * k + lines.size() * lh
	size = Vector2(w, y + PAD * k)
	# under the Navy panel when it is up, else under the ARMY panel (right-aligned with it), else top-right
	var above: Control = null
	var nav = ov.get("navy")
	if nav != null and nav.panel is Control and (nav.panel as Control).visible and (nav.panel as Control).size.y > 0.0:
		above = nav.panel
	elif ov.panel is Control and (ov.panel as Control).visible and (ov.panel as Control).size.y > 0.0:
		above = ov.panel
	if above != null:
		position = Vector2(above.position.x + above.size.x - w, above.position.y + above.size.y + 4.0 * k)
	else:
		position = AMP.corner(ov.main, w, size.y, vp, k) - Vector2(w, 0)

func hit_at(p: Vector2) -> String:
	for h in _hits:
		if (h[0] as Rect2).has_point(p):
			return h[1]
	return ""

func hit_rect(id: String) -> Rect2:
	for h in _hits:
		if h[1] == id:
			return h[0]
	return Rect2()

## The button `id` can act now (a refused order still takes the press: it shows the sim's reason).
func enabled(id: String) -> bool:
	if id == "cancel":
		return mode != ""
	return button_refusal(id) == ""

func _gui_input(e: InputEvent) -> void:
	if not (e is InputEventMouseButton) or not e.pressed or e.button_index != MOUSE_BUTTON_LEFT:
		if e is InputEventMouseButton and (e.button_index == MOUSE_BUTTON_LEFT or e.button_index == MOUSE_BUTTON_RIGHT):
			accept_event()   # a click on the panel never reaches the map under it
		return
	click(hit_at(e.position))
	accept_event()

## A press on button `id` (tests and airqa call it, and the real mouse through _gui_input).
func click(id: String) -> void:
	if ov == null or id == "":
		return
	if id == "cancel":
		cancel()
	else:
		start(id)
	refresh()

# --- Draw: the panel ----------------------------------------------------------------------------------------

func _draw() -> void:
	if ov == null or not visible:
		return
	if _font == null:
		_font = PixelFont.get_font_outlined()
	var k := _k
	var fs := PixelFont.size_for(GameTheme.ui_scale)
	var lh := float(fs) + 2.0 * k
	var r := Rect2(Vector2.ZERO, size)
	draw_rect(r, AMP.INK)
	draw_rect(r.grow(-k), AMP.WOOD)
	draw_rect(Rect2(k, k, size.x - 2 * k, k), AMP.WOOD_HI)
	draw_rect(Rect2(k, size.y - 2 * k, size.x - 2 * k, k), AMP.WOOD_DK)
	draw_string(_font, Vector2(PAD * k + k, PAD * k + 9 * k), _fit(title, size.x - 2 * PAD * k, fs),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AMP.PAPER)
	var y0 := (PAD + HEAD) * k
	var yend := y0
	for ry in _rows_y:
		yend = float(ry[0]) + float(ry[1])
	if more > 0:
		yend += ROW * k
	draw_rect(Rect2(PAD * k - k, y0 - k, size.x - 2 * PAD * k + 2 * k, yend - y0 + 2 * k), AMP.INSET)
	var bar_w := 56.0 * k
	for i in _rows_y.size():
		var row: Array = rows[i]
		var top := float(_rows_y[i][0])
		var x0 := PAD * k + 2 * k
		draw_string(_font, Vector2(x0, top + 10 * k), _fit(String(row[0]), size.x - 2 * PAD * k - bar_w - 8 * k, fs),
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AMP.PAPER)
		_fuel_bar(Rect2(size.x - PAD * k - 2 * k - bar_w, top + 2 * k, bar_w, ROW * k - 4 * k), row, fs)
		var am := "ammo %d/%d" % [int(row[6]), int(row[7])] if int(row[7]) > 0 else "no guns"
		draw_string(_font, Vector2(x0, top + ROW * k + 10 * k), "hp %d/%d  %s" % [int(row[1]), int(row[2]), am],
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AMP.PAPER if int(row[1]) * 2 > int(row[2]) else AMP.RED.lightened(0.35))
		var bits: Array = []
		if bool(row[8]):
			bits.append(["shaken: grounded", AMP.RED.lightened(0.35)])
		if int(row[9]) > 0:
			bits.append(["%d aboard" % int(row[9]), AMP.PAPER])
		var bx := x0
		for b in bits:
			draw_string(_font, Vector2(bx, top + 2 * ROW * k + 10 * k), String(b[0]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
				b[1])
			bx += _font.get_string_size(String(b[0]) + "  ", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	if more > 0:
		draw_string(_font, Vector2(PAD * k + 2 * k, yend - ROW * k + 10 * k), "+%d more" % more,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AMP.DIM)
	var y := yend + 2 * k + 2 * k
	for t in [based_txt, doing_txt]:
		y += lh
		draw_string(_font, Vector2(PAD * k + k, y - 2 * k), _fit(String(t), size.x - 2 * PAD * k, fs),
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AMP.PAPER)
	for o in ORDERS:
		_label_button(String(o[0]), String(o[1]), mode == String(o[0]))
	if mode != "":
		_label_button("cancel", "Cancel (Esc)", false)
	var yb := hit_rect("base").end.y + 2 * k
	if mode != "":
		yb = hit_rect("cancel").end.y + 2 * k
	for ln in lines:
		yb += lh
		draw_string(_font, Vector2(PAD * k + k, yb - 2 * k), ln, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, status_col)

## A fuel bar (amber; red at or under bingo) with the bingo tick: the fuel it needs to get home from where it is.
func _fuel_bar(br: Rect2, row: Array, fs: int) -> void:
	var k := _k
	var fmax: int = row[4]
	var f: int = row[3]
	var bg: int = row[5]
	var share := clampf(float(f) / float(fmax), 0.0, 1.0) if fmax > 0 else 1.0
	draw_rect(br, AMP.INK)
	draw_rect(br.grow(-k), AMP.WOOD_DK)
	var inner := br.size.x - 2 * k
	var fill := Rect2(br.position + Vector2(k, k), Vector2(inner * share, br.size.y - 2 * k))
	var low := bg >= 0 and f <= bg
	var col := AMP.RED if low else AMP.AMBER
	draw_rect(fill, col)
	draw_rect(Rect2(fill.position, Vector2(fill.size.x, k)), col.lightened(0.3))
	if bg >= 0 and fmax > 0:
		var bx := br.position.x + k + inner * clampf(float(bg) / float(fmax), 0.0, 1.0)
		draw_rect(Rect2(bx - k * 0.5, br.position.y, k, br.size.y), AMP.PAPER)
	var txt := "%d%%" % roundi(share * 100.0) if fmax > 0 else "-"
	var tw := _font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_string(_font, Vector2(br.position.x + (br.size.x - tw) * 0.5, br.position.y + 8 * k), txt,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AMP.PAPER)

func _label_button(id: String, label: String, armed: bool) -> void:
	var k := _k
	var fs := PixelFont.size_for(GameTheme.ui_scale)
	var br := hit_rect(id)
	var can := enabled(id)
	_button(br, armed, can)
	var lw := _font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_string(_font, Vector2(br.position.x + maxf(2 * k, (br.size.x - lw) * 0.5), br.position.y + 10.5 * k), label,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AMP.PAPER if can else AMP.DIM)

func _button(r: Rect2, armed: bool, can: bool) -> void:
	var k := _k
	draw_rect(r, AMP.INK)
	var face := AMP.AMBER if armed else (AMP.WOOD_HI if can else AMP.WOOD_DK)
	draw_rect(r.grow(-k), face)
	draw_rect(Rect2(r.position + Vector2(k, k), Vector2(r.size.x - 2 * k, k)), face.lightened(0.25))
	draw_rect(Rect2(r.position + Vector2(k, r.size.y - 2 * k), Vector2(r.size.x - 2 * k, k)), face.darkened(0.3))

func _fit(s: String, maxw: float, fs: int) -> String:
	if _font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x <= maxw:
		return s
	while s.length() > 1 and _font.get_string_size(s + ".", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > maxw:
		s = s.substr(0, s.length() - 1)
	return s + "."

# --- Draw: the map cursor (on the overlay's root) -----------------------------------------------------------

func _draw_map() -> void:
	if mode == "" or not on():
		return
	var ci: Control = ov.root
	var k := float(GameTheme.ui_scale)
	if ring.size() > 2:
		var pts := PackedVector2Array()
		for p in ring:
			pts.append(ov.to_screen(p.x, p.y))
		pts.append(pts[0])
		ci.draw_polyline(pts, ov.SHADOW, 3.0 * k)
		ci.draw_polyline(pts, ov.RING, 1.5 * k)
	var army = ov._army()
	if mode == "base":
		var tr = ov.sim.get("transport")
		if tr != null:
			for p in tr.ports_of(_pid(army, sq)):
				if int(p.kind) != DT.P_AIRPORT:
					continue
				var b: Vector2i = p.berth
				var good := check("base", b) == ""
				var c: Vector2 = ov.to_screen(b.x + 0.5, b.y + 0.5)
				var rr := _px(Air.PORT_R + 0.5)
				ci.draw_arc(c, rr, 0.0, TAU, 28, ov.SHADOW, 3.0 * k)
				ci.draw_arc(c, rr, 0.0, TAU, 28, ov.OK_LINE if good else ov.BAD_LINE, 1.5 * k)
	if hover.x >= 0:
		var h: Vector2 = ov.to_screen(hover.x + 0.5, hover.y + 0.5)
		var good := why == ""
		var mem := members(army, sq)
		if not mem.is_empty():
			var lt := Air._tile(army, mem[0])
			var a: Vector2 = ov.to_screen(lt.x + 0.5, lt.y + 0.5)
			ci.draw_line(a, h, ov.SHADOW, 3.0 * k)
			ci.draw_line(a, h, ov.OK_LINE if good else ov.BAD_LINE, 1.5 * k)
		var rad := 0.0
		if mode == "strike":
			rad = _px(Air.STRIKE_R + 0.5)
		elif mode == "go":
			rad = _px(Air.COVER_R + 0.5)
		if rad > 0.0:
			ci.draw_circle(h, rad, ov.OK_FILL if good else ov.BAD_FILL)
			ci.draw_arc(h, rad, 0.0, TAU, 32, ov.SHADOW, 3.0 * k)
			ci.draw_arc(h, rad, 0.0, TAU, 32, ov.OK_LINE if good else ov.BAD_LINE, 1.5 * k)
		ci.draw_circle(h, 3.5 * k, ov.SHADOW)
		ci.draw_circle(h, 2.2 * k, ov.OK_LINE if good else ov.BAD_LINE)
	var ttl := String(mode).capitalize() + ": " + ("pick an airport" if mode == "base" else "pick a point")
	_label(ttl, why if why != "" and hover.x >= 0 else hint_text(), ov.BAD_TEXT if why != "" and hover.x >= 0 else ov.TEXT)

## Screen px of `tiles` tiles on the view that is up.
func _px(tiles: float) -> float:
	var a: Vector2 = ov.to_screen(0.0, 0.0)
	var b: Vector2 = ov.to_screen(tiles, 0.0)
	return absf(b.x - a.x)

## The cursor label (game/navy_route_view.gd _label: wrap, edges, waypoint names) keeping off the Air, Navy and ARMY
## panels and the HUD's status boxes.
func _label(label: String, hint: String, col: Color) -> void:
	if ov._font == null:
		ov._font = PixelFont.get_font_outlined()
	if ov.hint_fixed():   # reach-3: a narrow window
		ov._label_block(label, hint, col)
		label_rect = ov.hint_rect
		return
	var f: Font = ov._font
	var root: Control = ov.root
	var k := float(GameTheme.ui_scale)
	var fs := PixelFont.size_for(GameTheme.ui_scale)
	var edge := 12.0 * k
	var maxw := minf(220.0 * k, maxf(40.0 * k, root.size.x - 4.0 * k - edge))
	var top: PackedStringArray = ov.wrap_text(f, label, fs, maxw)
	var lns := top.duplicate()
	if hint != "":
		lns.append_array(ov.wrap_text(f, hint, fs, maxw))
	var w := 0.0
	for ln in lns:
		w = maxf(w, f.get_string_size(ln, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	var lh := float(fs) + 2.0 * k
	var h := lh * lns.size()
	var asc := f.get_ascent(fs)
	var m: Vector2 = ov._mouse
	var at := m + Vector2(10.0, 18.0) * k
	at.x = clampf(at.x, 4.0 * k, maxf(4.0 * k, root.size.x - w - edge))
	if at.y - asc + h > root.size.y - 4.0 * k:
		at.y = maxf(4.0 * k + asc, m.y - 6.0 * k - h + asc)
	var boxes: Array[Rect2] = []
	var nav = ov.get("navy")
	for c in [self, nav.panel if nav != null else null, ov.panel]:
		if c is Control and (c as Control).is_visible_in_tree() and (c as Control).size.x > 0.0:
			var r: Rect2 = (c as Control).get_global_rect()
			boxes.append(Rect2(r.position - root.global_position, r.size))
	for b in boxes:
		if b.grow(2.0 * k).intersects(Rect2(at.x, at.y - asc, w, h)):
			at.x = maxf(4.0 * k, m.x - 10.0 * k - w)
			break
	at = ov._off_wp_labels(at, w, fs, k, h)
	boxes.append_array(ov._hud_boxes())
	at = ov.label_clear_of(at, w, asc, h, boxes, Vector2.ZERO, 2.0 * k)
	at = ov.off_keys(at, w, asc, h, k, boxes)
	label_rect = Rect2(at.x, at.y - asc, w, h)
	for i in lns.size():
		root.draw_string(f, at + Vector2(0.0, lh * i), lns[i], HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
			col if i < top.size() else ov.HINT_TEXT)

extends RefCounted
## Lane look-pure: "a player with every panel open". look() calls the reads the screens in ui/, game/ and net/ make on
## the sim, for one player, with subjects (building, person, household, squad, tile) that move on every call, so a few
## hundred looks ask about everything. Used by tests/test_look_pure.gd and tools/look_pure_long.gd, which call it between
## every two steps of one copy of a world and compare that copy with one nobody looks at.
## A screen that starts to call something new in sim/: add the call here.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Automation = preload("res://sim/automation.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const ViewApi = preload("res://sim/citizens/view_api.gd")
const Weather = preload("res://sim/weather.gd")
const Levels = preload("res://sim/levels.gd")
const WorldSnapshot = preload("res://ui/helper/world_snapshot.gd")
const Overview = preload("res://ui/overview.gd")
const LevelsPanel = preload("res://ui/levels_panel.gd")
const PowerOverlay = preload("res://ui/power_overlay.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const CivWords = preload("res://ui/diplo/civ_words.gd")
const CivHosts = preload("res://game/civ_hosts.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const DISTRICTS := "res://game/district_layer.gd"     # loaded when it is there: this file also runs on the old base

const GROUPS := ["_town", "_buildings", "_staff", "_people", "_screens", "_econ", "_map", "_hero", "_army", "_market",
	"_others", "_war", "_held", "_words"]

var calls := {}        # read name -> times called
var missing := {}      # read name -> true: no such method (the sim renamed it, so this list is out of date)
var refused := {}      # read name -> why it could not be made: wrong number or type of arguments
var _args := {}        # script -> name -> [least arguments, the parameters]
var started := {}      # group -> times begun
var ended := {}        # group -> times finished (fewer than begun = a script error inside it)
var usec := 0
var _districts = load(DISTRICTS) if ResourceLoader.exists(DISTRICTS) else null

## Everything, as player `pid`, turn `n`.
func look(s, pid: int, n: int) -> void:
	var t0 := Time.get_ticks_usec()
	for g in GROUPS:
		started[g] = int(started.get(g, 0)) + 1
		call(g, s, pid, n)
		ended[g] = int(ended.get(g, 0)) + 1
	usec += Time.get_ticks_usec() - t0

## What stopped reads from being made at all, "" = every one was made and finished. The callers fail on it.
func problems() -> String:
	var out := PackedStringArray()
	for m in missing:
		out.append("%s no longer exists" % m)
	for m in refused:
		out.append("%s was never called: %s" % [m, refused[m]])
	for g in started:
		if started[g] != int(ended.get(g, 0)):
			out.append("%s broke off (%d of %d finished)" % [g, int(ended.get(g, 0)), started[g]])
	return "; ".join(out)

## Why `o.name(args)` cannot be called ("" = it can). callv only prints an engine error then and answers null, so a
## read with a wrong argument would look like one that was made. Types must match exactly, no quiet conversion.
func _why_not(o, name: String, args: Array) -> String:
	var sc = o if o is Script else o.get_script()
	if sc == null:
		return "no script to check it against"
	if not _args.has(sc):
		var all := {}
		for m in sc.get_script_method_list():
			if not all.has(String(m.name)):    # the script's own comes before its parents'
				all[String(m.name)] = [m.args.size() - m.default_args.size(), m.args]
		_args[sc] = all
	if not _args[sc].has(name):
		return "not a function of the script"
	var want: Array = _args[sc][name]
	if args.size() < want[0] or args.size() > want[1].size():
		return "%d arguments, it takes %d to %d" % [args.size(), want[0], want[1].size()]
	for i in args.size():
		var ty: int = want[1][i].type
		if ty == TYPE_NIL or ty == typeof(args[i]) or (ty == TYPE_OBJECT and args[i] == null):
			continue
		return "argument %d (%s) is %s, it takes %s" % [i + 1, want[1][i].name, type_string(typeof(args[i])), type_string(ty)]
	return ""

## Calls `o.name(args)` when it is there and can be called, and counts it.
func _r(o, name: String, args: Array = []):
	if o == null:
		return null
	if not o.has_method(name):
		missing[name] = true
		return null
	var why := _why_not(o, name, args)
	if why != "":
		refused[name] = why
		return null
	calls[name] = int(calls.get(name, 0)) + 1
	return o.callv(name, args)

func _pick(a, n: int):
	return null if a == null or a.is_empty() else a[posmod(n, a.size())]

func _town(s, pid: int, _n: int) -> void:
	var c = s.players[pid].colony
	for m in ["population", "capacity", "stock_total", "storage_free", "productivity", "housing_capacity",
			"sheltered_count", "idle_count", "downed_count", "food_stored", "food_room", "shelter_capacity",
			"campfire_tiles", "idle_blds"]:
		_r(c, m)
	for r in Defs.RES_COUNT:
		_r(c, "room_for", [r])
		_r(c, "econ_room", [r])
	_r(Overview, "building_counts", [c])

func _buildings(s, pid: int, n: int) -> void:
	var c = s.players[pid].colony
	for b in c.buildings:                      # ui/bldg_crew.gd asks this one for the card on show: here, every card
		if bool(b.done):
			_r(Automation, "target_reached", [c, b])
	var b = _pick(c.buildings, n)
	if b == null:
		return
	var id := int(b.id)
	_r(c, "building", [id])
	_r(c, "building_status", [b])
	_r(c, "deposit_left", [id])
	_r(c, "_slots_used", [id])
	_r(c, "econ_building_at", [Defs.tkey(int(b.x), int(b.y))])
	_r(c, "_cut_off", [int(b.x), int(b.y), Defs.bdef(String(b.kind)).size])
	_r(Levels, "can_upgrade", [c, b, int(b.get("lv", 1)) + 1])
	_r(Levels, "can_upgrade", [c, b, 7])
	_r(Levels, "crew_max", [b])
	_r(c, "capacity_of", [b])
	_levels(s, c, b, pid)
	_r(c.power, "net_of", [id])
	_r(c.power, "output_of", [b])
	_r(c.power, "wind_pct", [c])
	var o = c.orders
	_r(o, "area_at", [int(b.x), int(b.y)])
	_r(o, "areas_touching", [int(b.x), int(b.y), 2, 2])
	_r(o, "workers_by_area", [c])

## The levels section of a building's panel, the tower districts on the map and the power view.
func _levels(s, c, b: Dictionary, pid: int) -> void:
	var kind := String(b.kind)
	if Levels.has_levels(kind):
		var to := int(b.get("lv", 1)) + 1
		_r(LevelsPanel, "state", [c, b])
		if to <= Levels.max_level(kind):
			_r(LevelsPanel, "checklist", [c, b, to])
			_r(LevelsPanel, "cost_line", [c, kind, to])
			_r(LevelsPanel, "power_warning", [c, b, to])
	_r(Levels, "needs_district", [kind, 7])
	_r(Levels, "in_district", [c, int(b.x), int(b.y), int(b.get("w", 1)), int(b.get("h", 1))])
	_r(_districts, "open_for", [c])
	_r(_districts, "tiles_of", [c])
	_r(PowerOverlay, "flags", [s, pid])
	_r(PowerOverlay, "summary", [s, pid])

func _staff(s, pid: int, n: int) -> void:
	var c = s.players[pid].colony
	var h = c.cit_host
	if h == null:
		return
	_r(h, "pub_staff_rows")
	_r(h, "cit_idle_adults")
	_r(h, "newcomer_beds")
	# The per-tick answers themselves (sim/look.gd), whatever the shown card happens to ask: the worst looker there is.
	for r in Defs.RES_COUNT:
		_r(h, "_site_need", [0, r])
	var up = _pick(c._upg, n)
	var ub = null if up == null else c.building(int(up))
	if ub != null:                             # what a level up's site and card ask (panel-1222)
		for r in Defs.RES_COUNT:
			_r(h, "avail_up", [ub, r])
	for m in ["bank_places", "pub_staff_jobs", "pub_food_short", "hand_food_room"]:
		_r(h, m)
	var b = _pick(c.buildings, n)
	if b != null:
		_r(h, "pub_stocked", [b, 4])
		_r(h, "pub_stocked", [b, 3])
		_r(h, "makers_need", [Defs.Res.STONE])
		_r(h, "firm_rests", [b])
		_r(h, "firm_why", [b])
		if c.cit.sk != null:
			_r(h, "_eng_at", [int(b.id)])
	var a = _pick(c.agents, n)
	if a != null:
		_r(h, "pin_of", [int(a.id)])
		_r(h, "works_late", [a])
		_r(h, "cit_post_ok", [int(a.id), "woodcutter" if b == null else String(b.kind)])
	var cit = c.cit
	for m in ["crew_places", "crew_money", "crew_ids", "stats", "household_ids", "check_ledger"]:
		_r(cit, m)
	for r in Defs.RES_COUNT:
		_r(cit, "public_stock", [r])
	if a != null:
		_r(cit, "jobs_qualifies", [int(a.id), "school"])

## The People screen (its API reads player 0's colony, as the screens call it).
func _people(s, pid: int, n: int) -> void:
	var c = s.players[pid].colony
	if c.cit == null:
		return
	for m in ["laws", "crew", "pub_staff", "public_sites", "public_buildings", "family_ids", "petitions",
			"petitions_answerable", "bounties_on", "bounty_rows", "approval", "stock_rows", "shortage", "people",
			"crew_rows", "jobs_on", "people_parts", "houses_listed", "stores_listed", "storage_line", "jobs_summary"]:
		_r(UiApi, m, [s])
	_r(UiApi, "town_log", [s, 20])
	var a = _pick(c.agents, n)
	if a != null:
		var w = _r(UiApi, "where", [s, a])
		if w is Dictionary and not w.is_empty():
			_r(UiApi, "where_text", [w])
		_r(UiApi, "member_jobs", [s, a])
		_r(UiApi, "post_options", [s, int(a.id)])
		_r(UiApi, "staff_tail", [s, int(a.id), "clinic"])
		_r(ViewApi, "crest_of", [s, a])
		_r(ViewApi, "crew_where", [s, a])
	var b = _pick(c.buildings, n)
	if b != null:
		for m in ["house_text", "store_text", "hires_of"]:
			_r(UiApi, m, [s, int(b.id)])
		_r(UiApi, "opening_text", [s, int(b.id), String(b.kind)])
		_r(UiApi, "school_text", [s, int(b.id), String(b.kind)])
		_r(UiApi, "needs_text", [String(b.kind)])
		_r(ViewApi, "store_rent_line", [s, int(b.id)])

func _screens(s, pid: int, n: int) -> void:
	var c = s.players[pid].colony
	if c.cit == null:
		return
	for m in ["on", "crew_count", "plans", "petitions", "market", "market_key", "has_bounties", "stores_for_rent"]:
		_r(ViewApi, m, [s])
	var hid = _pick(c.cit.household_ids(), n)
	if hid == null:
		return
	for m in ["family", "family_work", "home_tenure", "houses_note"]:
		_r(UiApi, m, [s, int(hid)])
	for m in ["crest", "plan_of", "petition_of", "last_reason", "members", "home_of"]:
		_r(ViewApi, m, [s, int(hid)])

func _econ(s, pid: int, n: int) -> void:
	var c = s.players[pid].colony
	_r(c, "econ_charter_input")
	var e = c.econ
	if e == null:
		return
	_r(e, "chartered")
	_r(e, "snapshot")
	_r(e, "why", [n % 64])
	_r(e, "lever_owner", [{"type": "econ_set_tax", "which": "income", "cls": -1, "bp": 1000}])
	var b = _pick(c.buildings, n)
	if b != null:
		_r(e, "firm_of_building", [int(b.id)])
		var fid := int(b.get("eo", 0)) - DE.ACC_FIRM      # its company's sign (game/ownership_view.gd)
		if fid >= 0 and fid < e.firms.cell.size():
			_r(c, "econ_building_at", [_r(e.firms, "site", [fid])])

func _map(s, pid: int, n: int) -> void:
	var c = s.players[pid].colony
	var h: Vector2i = c.home
	var x := posmod(h.x + (n * 7) % 61 - 30, Defs.WORLD_W)
	var y: int = h.y + (n * 11) % 47 - 23
	for kind in ["house", "storage", "woodcutter", "farm"]:   # the ghost under the mouse
		_r(s, "placement_error_for", [kind, x, y, pid, -1])
	_r(c, "placement_error", ["house", x, y])
	_r(s, "owner_at", [x, y])
	_r(s, "_wall_tile_why", [c, x, y])
	_r(s, "local_time_at", [x])
	_r(s, "is_night_at", [x])
	var w = s.world
	_r(w, "tile", [x, y])
	_r(w, "passable", [x, y])
	_r(w, "get_chunk", [x >> 5, y >> 5])
	_r(w, "biome_chunk", [x >> 5, y >> 5])
	if n % 8 == 0:
		_r(w, "deposits_in_rect", [x - 32, y - 32, 64, 64])
	_r(Weather, "table", [s])
	_r(Weather, "live", [s])
	_r(Weather, "cell_at", [s, x, y])

func _hero(s, pid: int, n: int) -> void:
	for m in ["is_night", "hero_tile", "hero_work_frac", "hero_near_shelter", "pack_total", "pack_limit", "shelter_call",
			"storm_warning"]:
		_r(s, m)
	var p = _r(s, "hero_tile_for", [pid])
	_r(s, "hero_work_frac_for", [pid])
	_r(s, "pack_limit_for", [pid])
	if p != null:
		var q: Vector2i = p + Vector2i(n % 3 - 1, (n / 3) % 3 - 1)
		for dig in [false, true]:
			_r(s, "can_hero_gather", [q, dig])
			_r(s, "can_hero_gather_for", [q, pid, dig])
			_r(s, "hero_step_for", [q, pid, dig])
	_r(s, "player_state", [pid, true])
	if n % 16 == 0:
		_r(s, "state_hash")

func _army(s, pid: int, n: int) -> void:
	var a = s.army
	if a == null:
		return
	_r(a, "snapshot")
	var h: Vector2i = s.players[pid].colony.home
	_r(a.los, "tile", [posmod(h.x + n % 41 - 20, Defs.WORLD_W), h.y + (n * 3) % 37 - 18])
	_r(a, "held_places", [n % 32])
	if a.squads.n > 0:
		var sq: int = n % int(a.squads.n)
		if _r(a.squads, "is_live", [sq]):
			_r(a, "why", [sq])
			_r(a.orders, "head_kind", [sq])
			var was = a.sim                    # as ui/army/navy_route_view.gd does
			a.sim = s
			_r(a, "navy_base", [sq])
			_r(a, "_navy_lead", [sq, true])
			a.sim = was
	var rd = s.raids
	if rd != null:
		_r(rd, "raid_count")
		_r(rd, "raid_info", [n % 4])
		_r(rd, "party_squads", [n % 4])
		var camps = _r(rd, "camp_count")
		if camps != null and int(camps) > 0:
			_r(rd, "camp_xy", [n % int(camps)])
			_r(rd, "camp_alive", [n % int(camps)])
	var rel = s.relations
	if rel != null:
		_r(rel, "war", [s.tick])
		_r(rel, "live", [pid])
		_r(rel, "bld_damage", [pid, n % 64])
		_r(rel, "pact_refusal", [s, pid, {"type": "army_order", "op": "move", "squads": [], "x": h.x, "y": h.y}])

func _market(s, pid: int, n: int) -> void:
	var c = s.players[pid].colony
	var m = c.get("arms_market")
	if m != null:
		_r(m, "want_list")
		_r(m, "offers_view")
		_r(m, "requests_view")
		_r(m, "demand_vp", ["smithy"])
		_r(m, "demand_vp", ["arsenal"])
		var b = _pick(c.buildings, n)
		if b != null:
			_r(m, "quote", [int(b.id), n % 8])
	var t = c.tech
	if t == null:
		return
	var nodes = _r(t, "nodes")
	var nd = _pick(nodes, n)
	if nd != null:
		for f in ["name_of", "unlocked", "available", "progress", "cost", "node_stage"]:
			_r(t, f, [String(nd.id)])
	_r(t, "kind_unlocked", ["mine"])
	_r(t, "rule_unlocked", ["work_orders"])
	_r(t, "stage_open", [3])
	_r(t, "open_stage", ["electronics"])
	_r(t, "node_open", ["electronics"])

func _others(s, pid: int, n: int) -> void:
	var cv = s.civs
	if cv != null:
		var ids = _r(cv, "civ_ids")
		_r(cv, "news", [10])
		var cid = _pick(ids, n)
		if cid != null:
			_r(cv, "civ_name", [int(cid)])
			var tr = s.players[pid].trade
			if tr != null:
				_r(tr, "is_met", [int(cid)])
				_r(tr, "met_ids")
				if n % 8 == 0:
					_r(tr, "offers", [s, int(cid)])
		var h: Vector2i = s.players[pid].colony.home
		_r(cv, "owner_at", [h.x + n % 97 - 48, h.y])
		if n % 8 == 0:
			for st in _r(cv, "settlements_in_rect", [h.x - 300, h.y - 300, 600, 600]):
				var sid := int(st.get("id", st.get("sid", -1))) if st is Dictionary else int(st)
				_r(cv, "settlement", [sid, s.tick])
				_r(cv, "layout", [sid, s.tick])
				break
	_r(s.letters, "marks", [pid])
	_r(s.letters, "visible_to", [pid])
	for f in ["list_for", "incoming", "outgoing"]:
		_r(s.deals, f, [pid])
	var tp = s.transport
	if tp != null:
		_r(tp, "ports_of", [pid])
		_r(tp, "lines_of", [pid])
		_r(tp, "vessels_of", [pid])
		_r(tp, "hero_aboard", [pid])
		_r(tp, "crew_rows", [s, pid])
		_r(tp, "port_of_building", [n % 64])

## Civs at war: the desk, their soldiers on the map, the sea, the outposts they hold and a fight in one of their towns.
func _war(s, pid: int, n: int) -> void:
	_r(CivHosts, "any", [s])
	_r(CivHosts, "trips", [s, pid])
	_r(CivHosts, "sig", [s, pid])
	_r(CivWords, "waiting", [s, pid])
	var cid = _pick(s.civs.civ_ids(), n) if s.civs != null else null
	var known = _pick(_r(CivWords, "met", [s, pid]), n)      # the desk only ever shows civs the player has met
	if known != null:
		cid = known
		for f in ["row_line", "price_line", "war_text", "declare_text", "barred_why"]:
			_r(CivWords, f, [s, pid, int(cid)])
		_r(CivHosts, "strength_line", [s, pid, int(cid)])
		_r(Diplo, "declare_refusal", [s, pid, int(cid)])
		_r(Diplo, "declare_cost", [s, pid, int(cid)])
	var dp = s.diplo
	if dp != null and cid != null:
		for d in _r(dp, "papers_of", [pid]):
			_r(dp, "terms_text", [s, d])
			_r(dp, "break_cost", [s, d])
		_r(dp, "summary", [s, int(cid), pid])
		for f in ["standing", "barred", "duty_of", "price_pct", "at_peace"]:
			_r(dp, f, [int(cid), pid])
	var cw = s.civ_war
	if cw != null and cid != null:
		_r(cw, "hosts_for", [pid])
		var h = _r(cw, "host_info", [int(cid)])
		_r(cw, "strength_of", [int(cid)])
		_r(cw, "demand_of", [s, int(cid), pid])
		_r(cw, "toll", [int(cid), pid])
		_r(cw, "busy_with", [int(cid), pid])
		if h is Dictionary and not h.is_empty():
			_r(cw.siege, "want", [int(h.aim)])
			if h.has("sea"):
				_r(cw.sea, "where", [int(cid), Vector2i(int(h.target[0]), int(h.target[1]))])
		var b = _pick(s.players[pid].colony.buildings, n)
		if b != null:
			_r(cw.siege, "back_seconds", [pid, int(b.id)])
	var tf = s.town_fight
	if tf != null and s.civs != null:
		for sid in tf.rows.keys():
			_r(tf, "fighting", [int(sid)])
			_r(tf, "seconds_left", [int(sid)])
			_r(tf, "holder", [s, int(sid)])

## The towns he keeps, and the paper about one that just fell (war-l6). Only ever asked about towns that are there.
func _held(s, pid: int, n: int) -> void:
	_r(ArmyScreen, "town_rows", [s, pid])
	var h = s.held_towns
	if h == null or s.civs == null:
		return
	var men = _r(h, "guards", [s])
	_r(h, "towns_of", [pid])
	_r(h, "asks_of", [pid])
	var sid = _pick(s.civs.sets.keys(), n)
	if sid != null:
		var cid := int(s.civs.sets[sid].civ)
		_r(h, "holder", [int(sid)])
		_r(h, "keep_refusal", [s, pid, int(sid)])
		_r(h, "can_give", [pid, cid, int(sid)])
		_r(h, "word_cost", [s, pid, cid, -30])
	for a in h.asks.keys():
		_r(h, "preview", [int(a)])
	for r in h.rows.keys():
		_r(h, "info", [s, int(r)])
		_r(h, "info", [s, int(r), men])

## The helper's own picture of the world.
func _words(s, pid: int, n: int) -> void:
	if n % 4 != 0:
		return
	var ws = WorldSnapshot.new()
	_r(ws, "build_ctx", [{"sim": s, "me": pid, "mode": "solo", "events": null}])

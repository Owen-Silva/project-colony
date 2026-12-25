extends RefCounted
## Lane orders-hard S1 (v0.3.1): no order the game itself makes may be refused by CmdCheck. Every command builder is
## called here with its normal values, and so is every order a screen writes by hand; each must pass as made, as the host
## reads it from the wire, and as every machine reads it from the bundle (JSON turns 5 into 5.0).
## A new builder needs a row in _rows, a new hand-written order one in _screens: the tests say which is missing.

const Commands = preload("res://sim/commands.gd")
const CommandsArmy = preload("res://sim/army/commands_army.gd")
const OrdersArmy = preload("res://sim/army/orders_army.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Orders = preload("res://sim/orders.gd")
const Cmd = preload("res://ui/army_cmds.gd")
const Trade = preload("res://sim/trade.gd")
const CmdCheck = preload("res://sim/cmd_check.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Overlays = preload("res://ui/map_overlays.gd")
const Contract = preload("res://ui/contract.gd")
const Session = preload("res://net/session.gd")

# A water way as its screen hands it to the builder. Letters, deals and ships: tiles, which the builder writes as pairs.
# The lines panel (build_cmd) writes the pairs itself, and Commands.line passes them on as they are.
const WAY := [Vector2i(5, 90), Vector2i(40, 91), Vector2i(4000, 3)]
const LINE_WAY := [[5, 90], [40, 91], [4000, 3]]
const TERMS := [{"k": "peace", "s": 0, "n": 0}]
const SUPPLY := {"kind": "supply", "budget": 50000, "good": "planks", "qty": 10, "days": 3}
const POST := {"item": 1, "count": 2, "due_day": 9, "max_price": 0, "auto": true}

## Not builders though they return a dictionary: they read an order or make a piece of one.
const NOT := ["normalize", "_deal_way"]

const ARMS_ORDER := [[7, "add", {"item": 1, "n": 5, "keep": 0}], [7, "add", {"item": "RIFLE", "n": 5}], [7, "remove", {"row": 0}],
	[7, "reorder", {"row": 1, "to": 0}], [7, "keep", {"row": 0, "keep": 20}]]
const ARMS_REQUEST := [[7, "post", POST], [7, "cancel", {"id": 1}], [7, "pick", {"id": 1, "row": 0}], [7, "pick", {"id": 1, "row": -1}],
	[7, "auto", {"id": 1, "on": false}]]
const ARMY_ORDER := [[7, [0, 1], "move", 50, 90], [7, [0], "move", 50, 90, true, 0, 60, 90], [7, [0], "attack", -1, -1, false, 0, -1, -1, 12],
	[7, [0], "hold"], [7, [0], "scout", 50, 90, false, 24], [7, [0], "blockade", 50, 90, false, 0, 60, 90]]
const BOX := [[7, 50, 90], [7, -3, 90, 60, 90]]

static func _rows() -> Dictionary:
	var ids := range(0, 200)
	return {
		Commands: {
			"move": [[7, 1, 0], [7, -1, 0, "run"]], "set_paused": [[7, true]], "set_speed": [[7, 3]],
			"place": [[7, "shelter", 50, 90], [7, "shelter", 50, 90, 1]], "upgrade": [[7, 12, 2], [7, 12, 2, 1]],
			"upgrade_cancel": [[7, 12]], "cancel": [[7, 12]], "set_workers": [[7, 12, 3]], "gather": [[7, 50, 90], [7, 50, 90, true]],
			"set_difficulty": [[7, 2]], "attack": [[7, true], [7, false, 5]], "deconstruct": [[7, 12]],
			"pack_deposit": [[7, 12], [7, 12, "logs", 5]], "pack_withdraw": [[7, 12, "logs", 5]],
			"cheat": [[7, "give", ["logs", 50]], [7, "tp", [10, 20], 1], [7, "reveal"]],
			"research_set": [[7, "masonry"], [7, ""]], "goal_pick": [[7, "g1"]], "goal_op": [[7, "clear"]],
			"research_queue": [[7, "masonry"], [7, "masonry", "remove"]], "set_target": [[7, 12, 40], [7, 12, -1]],
			"set_restock": [[7, 12, 5]], "set_priority": [[7, 12, 2]], "auto_assign": [[7, true]], "road": BOX, "road_remove": BOX,
			"bridge": [[7, 50, 90, 60, 90, "bridge_wood"]], "bridge_upgrade": [[7, 12], [7, 12, "bridge_stone"]],
			"line": [[7, 1, 2, 2], [7, 1, 2, 2, [0, 5], 1, LINE_WAY], [7, 1, 2, 2, [0, 5], 1, LINE_WAY, 2, 1]], "line_del": [[7, 1]], "vessel": [[7, 1]], "vessel_del": [[7, 1]], "board": [[7, 1, 2]],
			"waypoint_add": [[7, 50, 90, "The old mine", 2]], "waypoint_edit": [[7, 1, "Home", 2], [7, 1, "Home", 2, Vector2i(50, 90)]],
			"waypoint_ko_auto": [[7, false]], "waypoint_hide": [[7, 1, true]], "waypoint_delete": [[7, 1]],
			"order": [[7, "move", ids, 50, 90], [7, "target", ids, 50, 90], [7, "stop", [1, 2]]],
			"letter": [[7, 1, "Hello there"], [7, 1, "For you", "logs", 5, "0123"], [7, 1, "By sea", "logs", 5, "", 1, WAY],
				[7, 1, "By air", "logs", 5, "", 3, []]],
			"letter_read": [[7, [1, 2, 3]]],
			"deal_offer": [[7, 1, "logs", 5, "stone", 5, 0, 0, "0123"], [7, 1, "logs", 5, "", 0, 0, 1, "", 1, WAY]],
			"deal_counter": [[7, 4, "logs", 5, "stone", 5, 0, 0, "0123"], [7, 4, "logs", 5, "", 0, 0, 1, "", 1, WAY]],
			"deal_accept": [[7, 4], [7, 4, "0123"], [7, 4, "", 1, WAY]],
			"deal_decline": [[7, 4]], "deal_withdraw": [[7, 4]],
			"diplo_offer": [[7, 0, TERMS], [7, 0, TERMS, 3, 1]], "diplo_counter": [[7, 4, TERMS, 3]], "diplo_accept": [[7, 4]],
			"diplo_decline": [[7, 4]], "diplo_break": [[7, 4], [7, 4, 0]], "diplo_war": [[7, 0]],
			"player_join": [[7, 1, "Guest", "Eastmarch", 2]], "player_online": [[7, 1]], "player_offline": [[7, 1]], "player_banned": [[7, 1]],
			"world_opened": [[7, 0], [7, -1]],
			"player_names": [[7, 1, "Guest", "Eastmarch", 2]],
			"army_order": ARMY_ORDER, "wall": [[7, 50, 90, 250, 90, "palisade"], [7, 50, 90, 50, 90, 0]], "wall_remove": BOX,
			"gate_lock": [[7, 50, 90, true]], "trap": BOX, "trap_remove": BOX,
			"garrison": [[7, 50, 90, [1, 2]]], "ungarrison": [[7, [1, 2]]], "arms_order": ARMS_ORDER,
			"arms_offer": [[7, 3, "accept"], [7, 3, "decline"]], "arms_request": ARMS_REQUEST, "arms_deal": [[7, 3]],
			"retrain": [[7, [1, 2], "archer"]], "wall_upgrade": [[7, 50, 90, "stone_wall"], [7, 50, 90, 2]],
			"wall_upgrade_cancel": [[7, 50, 90]], "mine": [[7, 50, 90]], "ship_order": [[7, 2, WAY]],
			"unload_at": [[7, 2, 50, 90], [7, 2, 50, 90, WAY]], "ship_board": [[7, 2]], "return_to_base": [[7, 2], [7, 2, WAY]],
			"recruit": [[7, 12, "militia", 5]], "discharge": [[7, [1, 2]], [7, [], 2]], "pvp": [[7, true]],
			"pact": [[7, 1, "offer", "peace"], [7, 1, "break", "ally"]],
			"held_town": [[7, "keep", 5], [7, "tax", 5, 2], [7, "back", 5]], "towns_home": [[7, 1]],
			"space_rocket": [[7, 12, true], [7, 12, false, 1], [7, 12, true, 0, 2]],   # SPACE: the pad and the ships
			"space_load": [[7, 12, {"hero": true, "people": [3, 4], "squads": [0], "goods": [[1, 5]]}], [7, 12, {}]], "space_unload": [[7, 12], [7, 12, {"goods": [[1, 5]]}]],
			"space_launch": [[7, 12, 3], [7, 12, 3, 50, 90]], "space_land": [[7, 2, 50, 90]], "space_name": [[7, 2, "Star of the East"]],
			"orbit_go": [[7, 2, 3]], "orbit_up": [[7, 12, 0], [7, -2, 0]], "orbit_task": [[7, [2, 5], 1, 1, 1], [7, [2], 0]],   # ORBIT
			"orbit_drop": [[7, 2, 50, 90]], "orbit_fire": [[7, 2, 50, 90]], "orbit_lift": [[7, 2, 50, 90]],
			"space_route": [[7, 0, 12, {"a": 12, "b": 0, "out": [[1, 40, 10]], "back": [[2, 5, 0]], "days": 0, "on": 1}], [7, 2, 0, {}]],
		},
		CommandsArmy: {
			"army_order": [[7, [0, 1], "move", 50, 90], [7, [0], "attack", -1, -1, -1, -1, 12]], "army_focus": [[7, [[50, 90], [60, 90]]], [7, []]],
			"squad_set": [[7, 0, "formation", 1], [7, 0, "stance", 2], [7, 0, "rally", [50, 90]], [7, 0, "rally", [-1, -1]]],
			"army_spawn": [[7, "militia", 1, 50, 90], [7, "militia", 0, 50, 90, 5, -1]],
			"ship_order": [[7, 2, WAY]], "unload_at": [[7, 2, 50, 90], [7, 2, 50, 90, WAY]], "ship_board": [[7, 2]],
			"return_to_base": [[7, 2], [7, 2, WAY]], "air_order": [[7, 2, "go", 50, 90], [7, 2, "home"], [7, 2, "strike", 50, 90]],
			"arms_order": ARMS_ORDER, "arms_offer": [[7, 3, "accept"]], "arms_request": ARMS_REQUEST, "arms_deal": [[7, 3]],
			"retrain": [[7, [1, 2], "archer"]], "wall_upgrade": [[7, 50, 90, "stone_wall"]], "wall_upgrade_cancel": [[7, 50, 90]],
			"mine": [[7, 50, 90]],
		},
		OrdersArmy: {"order": ARMY_ORDER},
		Cmd: {
			"arms_add": [[7, 1, 12, 4], [7, 1, 12]], "arms_remove": [[7, 2]], "arms_reorder": [[7, 2, 1]], "arms_keep": [[7, 0, 5]],
			"retrain": [[7, [3, 4], "rifleman"]], "loadout": [[7, 1, ["archer", "militia"]], [7, 1, []]],
			"wall_upgrade": [[7, 50, 90, "bunker"]], "wall_upgrade_cancel": [[7, 50, 90]], "mine": [[7, 50, 90]],
		},
		CE: {
			"charter": [[7]], "set_tax": [[7, "income", 0, 1050], [7, "income", -1, 1550], [7, "sales", -1, 550]], "set_rate": [[7, 425]],
			"set_rate_auto": [[7, false]], "set_benefit": [[7, 5300]], "set_min_wage": [[7, 500]], "set_pub_wage": [[7, 1, 22100]],
			"set_jobs": [[7, 12, 4]], "zone_paint": [[7, 50, 90, 60, 95, 1]], "district_paint": [[7, 50, 90, 60, 95, true]],
			"approve_project": [[7, 3, true]],
			"post_contract": [[7, SUPPLY], [7, {"kind": "build", "budget": 50000, "bkind": String(DE.SECTORS[0].kind), "cell": -1, "days": 30}]],
			"award": [[7, 3, 5]], "auto_award": [[7, true], [7, true, "best_value"]], "cancel_contract": [[7, 3]], "privatize": [[7, 12]],
			"privatize_firm": [[7, 5]], "nationalize": [[7, 5]], "set_state_firm": [[7, 5, "jobs", 4], [7, 5, "pay", 10000]],
			"buy_shares": [[7, 5, 200]], "sell_shares": [[7, 5, 100]],
			"set_directive": [[7, 5, {"kind": "payout", "arg": 4500}], [7, 5, {"kind": "expand", "arg": 0}]],
			"set_reserve": [[7, "planks", 30]], "set_reserve_auto": [[7, "planks"]], "set_subsidy": [[7, "bread", 250]], "hire_official": [[7, "works", 3]],
			"fire_official": [[7, "finance"]], "investigate": [[7, "governor"]], "set_school": [[7, "study_grant", 1]],
			"hand_back": [[7, "finance", "tax:income:0"]], "gov_borrow": [[7, 10000 * DE.MILLS]], "gov_repay": [[7, 25000 * DE.MILLS]],
			"set_freight_cap": [[7, 2000]], "freight_cover": [[7, true]], "freight_nationalize": [[7, 0]], "freight_privatize": [[7, 3]],
		},
		Orders: {
			"cmd_area": [[7, "chop", 50, 90, 60, 95], [7, "chop", 50, 90, 60, 95, ids, 2]],
			"cmd_edit": [[7, "area_remove", 1], [7, "area_pause", 1, 1], [7, "area_kind", 1, "mine"], [7, "area_prio", 1, 2],
				[7, "area_assign", 1, 0, ids]],
		},
	}

## Orders the screens write themselves (and Trade, whose other functions return dictionaries that are no orders).
static func _screens() -> Array:
	return [
		{"type": "cit_staff", "tick": 7, "id": 12, "n": 3}, {"type": "cit_crew", "tick": 7, "slots": 4, "pay": 3},
		{"type": "cit_post", "tick": 7, "aid": 5, "bid": 12}, {"type": "cit_post", "aid": 5, "bid": 0},
		{"type": "cit_post", "aid": 5, "bid": 0, "any": true}, {"type": "cit_store", "tick": 7, "id": 12, "on": true},
		{"type": "set_immigration_policy", "policy": "limited", "tick": 7}, {"type": "cit_law", "name": "levy", "value": 10},
		{"type": "cit_law", "name": "night_work", "value": true}, {"type": "cit_petition", "hid": 2, "answer": "grant"},
		{"type": "cit_bounty", "op": "cancel", "id": 1}, {"type": "cit_bounty", "op": "post", "res": 1, "units": 10, "reward": 5},
		Contract.pack_deposit(7, 12, "logs", 5), Contract.pack_withdraw(7, 12, "logs", 5), Contract.deconstruct(7, 12),
		Contract.cheat(7, "give", ["logs", 50]), Session.pvp_cmd(true),
		Trade.cmd_policy(1, 10, true, false), Trade.cmd_policy(1), Trade.cmd_reset(), Trade.cmd_route(0, 1, 9001, WAY),
		Trade.cmd_route(0, 0), Trade.cmd_route(0, 2, 9001, [], true),
		Overlays.scout_cmd(7, [0], Vector2i(50, 90), 24, false), Overlays.blockade_cmd(7, [0], Vector2i(50, 90), Vector2i(-1, -1), false),
		Overlays.blockade_cmd(7, [0], Vector2i(50, 90), Vector2i(60, 90), true),
	] + Overlays.patrol_cmds(7, [0, 1], [Vector2i(50, 90), Vector2i(60, 90)], false)

## Taken as made, off the wire, and out of the bundle?
static func _taken(t, what: String, cmd: Dictionary) -> void:
	var now := cmd
	for stage in ["as made", "off the wire", "out of the bundle"]:
		t.check(CmdCheck.refusal(now) == "" and not Lockstep._malformed(now), "%s %s: %s %s" % [what, stage, CmdCheck.refusal(now), now])
		now = JSON.parse_string(JSON.stringify(now))

func test_every_builder_is_taken(t) -> void:
	var rows := _rows()
	var n := 0
	for script: Script in rows:
		var there := {}
		var file := script.resource_path.get_file()
		for m in script.get_script_method_list():
			if (int(m.flags) & METHOD_FLAG_STATIC) == 0 or int(m["return"].type) != TYPE_DICTIONARY or NOT.has(m.name):
				continue
			# Files with a list of builders only: every static function that returns a dictionary is one.
			if script in [Commands, CommandsArmy, CE, Cmd]:
				t.check(rows[script].has(m.name), "%s: %s has a row here" % [file, m.name])
			there[m.name] = true
		t.check(not there.is_empty(), "%s: its builders are found" % file)
		for f in rows[script]:
			t.check(there.has(f), "%s: %s is still there" % [file, f])
			if not there.has(f):
				continue
			for args in rows[script][f]:
				var cmd = script.callv(f, args)
				t.check(cmd is Dictionary and cmd.has("type"), "%s %s makes an order" % [f, args])
				if cmd is Dictionary:
					_taken(t, f, cmd)
					n += 1
	print("  [v031-builders] %d orders from the builders" % n)
	t.check(n > 150, "%d orders tried" % n)

static func _sources(dir: String, out: Array) -> void:
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		_sources(dir.path_join(d), out)

## Every {"type": "..."} written in a screen has an example above or a builder that makes the same type.
func test_every_order_of_a_screen_is_taken(t) -> void:
	var known := {}
	for cmd in _screens():
		_taken(t, "screen", cmd)
		known[cmd.type] = true
	var rows := _rows()
	for script: Script in rows:
		for f in rows[script]:
			known[script.callv(f, rows[script][f][0]).type] = true
	var files: Array = []
	for d in ["res://ui", "res://game", "res://net"]:
		_sources(d, files)
	var re := RegEx.create_from_string("\\{\"type\": *\"([a-z_]+)\"")
	var found := {}
	for f in files:
		for m in re.search_all(FileAccess.get_file_as_string(f)):
			found[m.get_string(1)] = f
	t.check(found.size() > 20, "orders written in the screens: %d types" % found.size())
	for ty in found:
		t.check(known.has(ty), "%s (%s) has an example here" % [ty, found[ty]])
		t.check(CmdCheck.FIELDS.has(ty), "%s has a row in FIELDS" % ty)

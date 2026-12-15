extends RefCounted
## Controls lane, UI screens: console parsing/history/completion, storage screen commands (with and
## without the stage-2 pack API), the Build picker's pick contract + recent row, overview numbers.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Contract = preload("res://ui/contract.gd")
const Console = preload("res://ui/console.gd")
const Inventory = preload("res://ui/inventory.gd")
const StorageScreen = preload("res://ui/storage_screen.gd")
const Overview = preload("res://ui/overview.gd")

## Stands in for a stage-2 Sim: NOT a sim.gd subclass. Real colony, a pack Dict and the two pack methods.
class PackSim extends RefCounted:
	var tick := 0
	var seed := 0
	var colony
	var pack := {}
	var limit := 40
	func pack_total() -> int:
		var n := 0
		for k in pack:
			n += int(pack[k])
		return n
	func pack_limit() -> int:
		return limit

## A stage-1 sim shape: no pack at all.
class NoPackSim extends RefCounted:
	var tick := 0
	var seed := 0
	var colony

## Strict deep equality: types must match too (1 != 1.0, "1" != 1).
static func same(a, b) -> bool:
	if typeof(a) != typeof(b):
		return false
	if a is Dictionary:
		if a.size() != b.size():
			return false
		for k in a:
			if not b.has(k) or not same(a[k], b[k]):
				return false
		return true
	if a is Array:
		if a.size() != b.size():
			return false
		for i in a.size():
			if not same(a[i], b[i]):
				return false
		return true
	return a == b

static func _cheat(tick: int, name: String, args: Array) -> Dictionary:
	return {"type": "cheat", "tick": tick, "name": name, "args": args}

static func _crate_id(colony) -> int:
	for b in colony.buildings:
		if String(b.kind) == "crate":
			return int(b.id)
	return 0

# --- Console -----------------------------------------------------------------------------------

func test_console_parse_every_command(t) -> void:
	var cases := [
		["/time set day", _cheat(7, "time_set", ["day"])],
		["/time set night", _cheat(7, "time_set", ["night"])],
		["/time set 1234", _cheat(7, "time_set", [1234])],
		["/time set 0", _cheat(7, "time_set", [0])],
		["/weather clear", _cheat(7, "weather", ["clear"])],
		["/weather storm", _cheat(7, "weather", ["storm"])],
		["/give logs 25", _cheat(7, "give", ["logs", 25])],
		["/give planks 9999", _cheat(7, "give", ["planks", 9999])],
		["/give Food 1", _cheat(7, "give", ["food", 1])],
		["/give cut_stone 5", _cheat(7, "give", ["cut_stone", 5])],
		["/give cut stone 5", _cheat(7, "give", ["cut_stone", 5])],
		["/give Cut Stone", _cheat(7, "give", ["cut_stone", 1])],
		["/give wool", _cheat(7, "give", ["wool", 1])],
		["/tp 100 -40", _cheat(7, "tp", [100, -40])],
		["/tp -5 0", _cheat(7, "tp", [-5, 0])],
		["/spawn grazer", _cheat(7, "spawn", ["grazer", 1])],
		["/spawn STALKER 20", _cheat(7, "spawn", ["stalker", 20])],
		["/difficulty peaceful", _cheat(7, "difficulty", ["peaceful"])],
		["/difficulty Chill", _cheat(7, "difficulty", ["chill"])],
		["/difficulty hard", _cheat(7, "difficulty", ["hard"])],
		["/speed 1", _cheat(7, "speed", [1])],
		["/speed 3", _cheat(7, "speed", [3])],
		["  /TIME   Set   DAY  ", _cheat(7, "time_set", ["day"])],
		["time set night", _cheat(7, "time_set", ["night"])],
		["give stone 3", _cheat(7, "give", ["stone", 3])],
	]
	for c in cases:
		var r: Dictionary = Console.parse(c[0], 7, 99)
		t.check(r.cmd is Dictionary and same(r.cmd, c[1]), "parse '%s' -> %s (got %s)" % [c[0], c[1], r.cmd])
		t.check(not bool(r.error), "parse '%s' is not an error" % c[0])
	# polish2: a cheat's reply comes before the sim runs it, so it never claims the result (the sim's event does):
	# /give gives only what fits, /tp lands on the nearest free tile, /spawn places only where there is room.
	for c2 in [["/give iron 7", "Asked to give 7 iron"], ["/tp 10 20", "Teleporting to 10, 20"], ["/spawn grazer 3", "Asked to spawn 3 grazer"],
			["/instant on", "Turning instant build on"]]:
		var r2: Dictionary = Console.parse(c2[0], 7, 99)
		t.check(String(r2.reply) == c2[1], "'%s' replies '%s' (got '%s')" % [c2[0], c2[1], r2.reply])
		t.check(not String(r2.reply).begins_with("Gave") and not String(r2.reply).begins_with("Spawned")
			and not String(r2.reply).begins_with("Teleported"), "'%s' reply claims no result" % c2[0])
	# the Contract builder makes the very same shape
	t.check(same(Console.parse("/speed 2", 3, 0).cmd, Contract.cheat(3, "speed", [2])), "parse matches Contract.cheat")

func test_console_seed_and_help(t) -> void:
	var r: Dictionary = Console.parse("/seed", 5, 424242)
	t.check(r.cmd == null and r.reply == "Seed: 424242" and not r.error, "/seed reply: %s" % r.reply)
	r = Console.parse("seed", 5, 17)
	t.check(r.cmd == null and r.reply == "Seed: 17", "seed without slash")
	r = Console.parse("/help", 5, 1)
	t.check(r.cmd == null and not r.error, "/help is not an error")
	for c in Console.COMMANDS:
		t.check(String(r.reply).contains("/" + c), "/help lists /%s" % c)

func test_console_bad_args_and_unknown(t) -> void:
	var bad := ["/time", "/time day", "/time set noon", "/time set -5", "/time set day extra",
		"/weather", "/weather rain", "/give", "/give gold 5", "/give logs 0", "/give logs 10000", "/give logs x",
		"/tp", "/tp 5", "/tp a b", "/tp 1 2 3", "/spawn", "/spawn dragon", "/spawn grazer 0", "/spawn grazer 21",
		"/difficulty", "/difficulty insane", "/speed", "/speed 0", "/speed 4", "/speed fast", "/seed 5", "/", ""]
	for line in bad:
		var r: Dictionary = Console.parse(line, 1, 1)
		t.check(r.cmd == null and bool(r.error) and String(r.reply) != "" and not String(r.reply).contains("\n"),
			"bad '%s' -> one-line error (got %s / %s)" % [line, r.cmd, r.reply])
	var u: Dictionary = Console.parse("/fly away", 1, 1)
	t.check(u.cmd == null and u.error and u.reply == "Unknown command 'fly'. Try /help", "unknown: %s" % u.reply)

func test_console_tab_complete(t) -> void:
	var cases := [["/we", "/weather "], ["/t", "/t"], ["/ti", "/time "], ["/sp", "/sp"], ["/spa", "/spawn "],
		["/d", "/difficulty "], ["/se", "/seed "], ["he", "help "], ["/xyz", "/xyz"],
		["/give lo", "/give logs "], ["/give cu", "/give cut_stone "], ["/spawn st", "/spawn stalker "], ["/time set n", "/time set night "],
		["/weather s", "/weather storm "], ["/difficulty P", "/difficulty peaceful "], ["/tp 1", "/tp 1"]]
	for c in cases:
		var got: String = Console.complete(c[0])
		t.check(got == c[1], "complete '%s' -> '%s' (got '%s')" % [c[0], c[1], got])
	t.check(Console.complete("/s") == "/s", "ambiguous /s (spawn/speed/seed) stays")

func test_console_history_and_submit(t) -> void:
	var c = Console.new()
	var got: Array = []
	c.command.connect(func(cmd: Dictionary): got.append(cmd))
	c.seed_value = 31
	c.open("/")
	t.check(c.is_open() and c.edit.text == "/", "open('/') prefills the slash")
	c.submit("/give logs 5")
	t.check(not c.is_open(), "Enter closes the console")
	t.check(got.size() == 1 and same(got[0], _cheat(0, "give", ["logs", 5])), "submit emits the give command: %s" % [got])
	c.open()
	c.submit("/seed")
	t.check(got.size() == 1, "/seed emits nothing")
	t.check(String(c.lines[-1][0]) == "Seed: 31", "/seed prints the seed: %s" % [c.lines[-1]])
	c.open()
	c.submit("/bogus")
	t.check(bool(c.lines[-1][1]), "an error line is flagged red")
	t.check(same(c.history, ["/give logs 5", "/seed", "/bogus"]), "history: %s" % [c.history])
	c.open()
	c.edit.text = "/we"
	t.check(c.history_prev() == "/bogus", "up 1")
	t.check(c.history_prev() == "/seed", "up 2")
	t.check(c.history_prev() == "/give logs 5", "up 3")
	t.check(c.history_prev() == "/give logs 5", "up stops at the oldest")
	t.check(c.history_next() == "/seed", "down 1")
	t.check(c.history_next() == "/bogus", "down 2")
	t.check(c.history_next() == "/we", "down past the newest gives the draft back")
	t.check(c.tab_complete() == "/weather " and c.edit.caret_column == 9, "tab completes in the line edit")
	for i in 12:
		c.print_line("line %d" % i)
	t.check(c.lines.size() == Console.MAX_LINES, "log keeps the last %d lines" % Console.MAX_LINES)
	c.free()

# --- Storage screen ----------------------------------------------------------------------------

func _pack_sim() -> PackSim:
	var s = Sim.new()
	s.new_game(424242)
	var f := PackSim.new()
	f.tick = 120
	f.seed = 424242
	f.colony = s.colony
	f.pack = {"logs": 6, "stone": 2}
	return f

func test_storage_emits_exact_pack_commands(t) -> void:
	var f := _pack_sim()
	var id := _crate_id(f.colony)
	t.check(id > 0, "real colony has a crate")
	var scr = StorageScreen.new()
	var got: Array = []
	scr.command.connect(func(cmd: Dictionary): got.append(cmd))
	scr.open(f, id)
	t.check(scr.is_open() and scr.storage_id == id, "open sets storage_id")
	t.check(scr.title.text == "Supply crate", "title = building name: %s" % scr.title.text)
	t.check(scr.pack_head.text == "Pack  8/40", "pack header: %s" % scr.pack_head.text)
	(scr.dep1[Defs.Res.LOGS] as Button).pressed.emit()
	(scr.dep_all[Defs.Res.LOGS] as Button).pressed.emit()
	scr.deposit_all_btn.pressed.emit()
	(scr.take1[Defs.Res.FOOD] as Button).pressed.emit()
	(scr.take10[Defs.Res.LOGS] as Button).pressed.emit()
	var want := [
		{"type": "pack_deposit", "tick": 120, "storage_id": id, "res": "logs", "n": 1},
		{"type": "pack_deposit", "tick": 120, "storage_id": id, "res": "logs", "n": -1},
		{"type": "pack_deposit", "tick": 120, "storage_id": id, "res": "", "n": -1},
		{"type": "pack_withdraw", "tick": 120, "storage_id": id, "res": "food", "n": 1},
		{"type": "pack_withdraw", "tick": 120, "storage_id": id, "res": "logs", "n": 10},
	]
	t.check(same(got, want), "storage commands exact:\n  got  %s\n  want %s" % [got, want])
	t.check((scr.dep1[Defs.Res.FOOD] as Button).disabled, "nothing of food in the pack -> its deposit is disabled")
	t.check(not (scr.dep1[Defs.Res.STONE] as Button).disabled, "stone in the pack -> deposit enabled")
	t.check(not (scr.row_cells[Defs.Res.WHEAT][0] as Control).visible, "no wheat anywhere -> its row is hidden")
	f.pack = {"cut_stone": 3}
	scr.refresh(f)
	got.clear()
	(scr.dep1[Defs.Res.CUT_STONE] as Button).pressed.emit()
	t.check((scr.row_cells[Defs.Res.CUT_STONE][0] as Control).visible, "cut stone in the pack -> its row shows")
	t.check(same(got, [Contract.pack_deposit(120, id, "cut_stone", 1)]), "deposit sends the RES_IDS id: %s" % [got])
	# take is clamped to the pack's free room
	f.pack = {"logs": 35}
	scr.refresh(f)
	got.clear()
	scr.take("stone", 10)
	t.check(got.size() == 1 and int(got[0].n) == 5, "take 10 with room 5 -> n 5: %s" % [got])
	f.pack = {"logs": 40}
	scr.refresh(f)
	got.clear()
	scr.take("food", 10)
	t.check(got.is_empty(), "full pack -> no withdraw")
	t.check((scr.take1[Defs.Res.FOOD] as Button).disabled and (scr.take10[Defs.Res.FOOD] as Button).disabled, "full pack -> take disabled")
	f.pack = {}
	scr.refresh(f)
	t.check(scr.deposit_all_btn.disabled, "empty pack -> Deposit all disabled")
	scr.free()

func test_storage_without_pack_api(t) -> void:
	var s = Sim.new()
	s.new_game(424242)
	var f := NoPackSim.new()
	f.colony = s.colony
	var scr = StorageScreen.new()
	var got: Array = []
	scr.command.connect(func(cmd: Dictionary): got.append(cmd))
	scr.open(f, _crate_id(f.colony))
	t.check(scr.note.visible, "no pack -> the stage-2 note shows")
	var all_off: bool = scr.deposit_all_btn.disabled
	for arr in [scr.dep1, scr.dep_all, scr.take1, scr.take10]:
		for b in arr:
			all_off = all_off and (b as Button).disabled
	t.check(all_off, "no pack -> every button disabled")
	t.check((scr.store_count[Defs.Res.LOGS] as Label).text == str(s.colony.stock[Defs.Res.LOGS]), "stock still shown")
	scr.deposit("logs", 1)
	scr.take("logs", 1)
	scr.deposit_everything()
	t.check(got.is_empty(), "no pack -> no commands")
	scr.free()

# --- Inventory ---------------------------------------------------------------------------------

func test_inventory_picker_contract(t) -> void:
	var inv = Inventory.new()
	var got: Array = []
	inv.picked.connect(func(id: String): got.append(id))
	for e in Contract.catalog():
		t.check(inv.tiles.has(String(e.id)), "catalog tile for %s" % e.id)
	# pick(id): unlocked catalog ids emit picked; unknown / empty ids emit nothing.
	inv.pick("sawmill")
	t.check(same(got, ["sawmill"]), "pick(sawmill) -> picked: %s" % [got])
	got.clear()
	inv.pick("not_a_building")
	inv.pick("")
	t.check(got.is_empty(), "an unknown id was picked: %s" % [got])
	# A left click on a catalog tile = pick.
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	inv._on_tile_input(click, "farm")
	t.check(same(got, ["farm"]), "tile click -> picked: %s" % [got])
	got.clear()
	# The bottom row shows main's recent strip (newest first; "" slots hidden); a click on a recent slot = pick.
	inv.recent = ["storage", "shelter"]
	t.check(inv.recent.size() == 9 and inv.recent[0] == "storage" and inv.recent[1] == "shelter" and inv.recent[2] == "", "recent not padded to 9: %s" % [inv.recent])
	t.check(inv.slots[0].visible and inv.slots[1].visible and not inv.slots[2].visible, "recent row does not show inv.recent")
	t.check(inv._slot_icons[0].texture != null and inv._slot_icons[2].texture == null, "recent row icons do not follow inv.recent")
	inv._on_slot_input(click, 1)
	t.check(same(got, ["shelter"]), "recent slot click -> picked: %s" % [got])
	got.clear()
	inv._on_slot_input(click, 5)
	t.check(got.is_empty(), "an empty recent slot was picked: %s" % [got])
	var mine: Array = ["farm", "", "", "", "", "", "", "", ""]
	inv.recent = mine
	inv.recent = ["sawmill"]
	t.check(mine[0] == "farm", "the screen never writes main's own recent array")
	t.check(Inventory.cost_text([15, 8, 0, 0]) == "15 logs, 8 stone", "cost text (Array)")
	t.check(Inventory.cost_text({"cut_stone": 4}) == "4 cut stone", "cost text (catalog Dict): %s" % Inventory.cost_text({"cut_stone": 4}))
	inv.free()

# --- Overview ----------------------------------------------------------------------------------

func test_overview_numbers(t) -> void:
	var s = Sim.new()
	s.new_game(424242)
	var ov = Overview.new()
	ov.open(s)
	t.check(ov.is_open(), "overview opens")
	t.check(ov.values["Colonists"].text == str(s.colony.population()), "colonists: %s" % ov.values["Colonists"].text)
	t.check(ov.values["Stored"].text == "%d / %d" % [s.colony.stock_total(), s.colony.capacity()], "stored vs capacity")
	t.check(ov.values["Difficulty"].text == "Chill", "difficulty: %s" % ov.values["Difficulty"].text)
	var counts: Dictionary = Overview.building_counts(s.colony)
	t.check(same(counts.get("crate"), [1, 0, 0, 0]), "crate counted: %s" % [counts])
	ov.close()
	t.check(not ov.is_open(), "overview closes")
	ov.free()

# --- Scene: in the tree, keys and focus ---------------------------------------------------------

func _key(code: Key) -> InputEventKey:
	var k := InputEventKey.new()
	k.keycode = code
	k.pressed = true
	return k

func scene_test_console_keys(t) -> void:
	var c = Console.new()
	t.root.add_child(c)
	var closed := [0]
	c.closed.connect(func(): closed[0] += 1)
	c.history = ["/seed", "/speed 2"]
	c.open("/")
	t.check(c.edit.has_focus(), "open grabs focus")
	t.check(c.edit.caret_column == 1, "caret at the end")
	t.check(c.box.mouse_filter == Control.MOUSE_FILTER_STOP, "open console stops clicks")
	c._open_frame = -1                     # the opening key's frame has passed
	c.edit.gui_input.emit(_key(KEY_UP))
	t.check(c.edit.text == "/speed 2", "Up walks history: %s" % c.edit.text)
	c.edit.gui_input.emit(_key(KEY_DOWN))
	t.check(c.edit.text == "/", "Down back to the draft")
	c.edit.text = "/wea"
	c.edit.gui_input.emit(_key(KEY_TAB))
	t.check(c.edit.text == "/weather " and c.edit.has_focus(), "Tab completes and keeps focus")
	c.edit.gui_input.emit(_key(KEY_ESCAPE))
	t.check(not c.is_open() and closed[0] == 1, "Esc closes")
	t.check(c.box.mouse_filter == Control.MOUSE_FILTER_IGNORE, "closed console lets clicks through")
	c.queue_free()

func scene_test_screens_in_tree(t) -> void:
	var s = Sim.new()
	s.new_game(424242)
	var inv = Inventory.new()
	t.root.add_child(inv)
	inv.open(s)
	t.check(inv.panel.mouse_filter == Control.MOUSE_FILTER_STOP and inv.root.mouse_filter == Control.MOUSE_FILTER_STOP, "inventory stops clicks")
	t.check(not inv._pack_box.visible or Contract.has_pack(s), "pack box only with the pack API")
	t.check(inv._focus_in_screen() == null, "inventory: nothing focused on open (no stray highlight)")
	inv._input(_key(KEY_RIGHT))
	t.check(inv._focus_in_screen() == inv._first_tile(), "inventory: first arrow key puts the cursor on the first tile")
	inv.close()
	inv.queue_free()
	var f := _pack_sim()
	var scr = StorageScreen.new()
	t.root.add_child(scr)
	scr.open(f, _crate_id(f.colony))
	t.check(scr.deposit_all_btn.has_focus(), "storage: Deposit all has keyboard focus")
	scr.close()
	t.check(not scr.is_open() and not scr.root.visible, "storage closes")
	var np := NoPackSim.new()
	np.colony = f.colony
	scr.open(np, _crate_id(f.colony))
	var fo: Control = scr.root.get_viewport().gui_get_focus_owner()
	t.check(fo == null or not scr.root.is_ancestor_of(fo), "no pack: no disabled button takes focus")
	scr.close()
	scr.queue_free()
	var ov = Overview.new()
	t.root.add_child(ov)
	ov.open(s)
	t.check(ov.panel.mouse_filter == Control.MOUSE_FILTER_STOP, "overview stops clicks")
	ov.queue_free()

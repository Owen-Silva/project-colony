extends RefCounted
## Lane MP-CORE (multiplayer stage 2, net/MP_CONTRACT.md section 10): the proof that N player colonies work in one Sim.
## Pure tests, no nodes. Written against the contract; a missing API fails the test that needs it with a plain
## message (never a crash of the whole file). Sim objects are untyped on purpose.
##
## 1. scope coverage: every command type Sim._apply (and its helpers) handles, and every command a constructor
##    builds, has a Commands.scope_of;
## 2. sim.acting is 0 after new_game, after step() and after every command apply (refused / early-returning ones
##    included), with 1 and with 2 players; `sim.acting = 3` is refused;
## 3. single player is untouched: 1 player, not mp_world(), no "players" save key, identical runs hash equal;
## 4. two colonies, 60 game minutes headless: both grow, ids are world-unique, owners agree, acting stays 0;
## 5. another player's buildings, waypoints, colonists and squads: commands on them are no-ops (and the owner's own
##    command does change them, so the test cannot pass vacuously);
## 6. a mid-run save/load (2 players) hashes equal to the live run at three checkpoints and at the end;
## 7. presence: an offline hero ignores moves and stays put; online puts it back at home; explore.hero_on follows;
## 8. events: a colony-1 message goes to pid 1, a weather message to everyone (-1);
## 9. scope enforcement: pause / speed / difficulty with by = 0 do nothing, with by = -1 or no by they apply.
## Tests 4 and 6 share one run (built lazily by whichever runs first): 60 minutes on the original, plus the second
## half again on the loaded copy.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const CA = preload("res://sim/army/commands_army.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Player = preload("res://sim/player.gd")

const SEED := 424242
const SEED_B := 9917
const RUN_MIN := 60                                  # test 4: game minutes
## COLONY_MP_CORE_MIN=N shortens (or lengthens) the long run, e.g. for a quick local look; the proof is 60.
var RUN_TICKS: int = (int(OS.get_environment("COLONY_MP_CORE_MIN")) if OS.get_environment("COLONY_MP_CORE_MIN") != "" else RUN_MIN) * 60 * Defs.TICK_RATE

# --- Shared helpers --------------------------------------------------------------------------------------------------

## Fails the test (one message per missing name) unless `obj` has every method and property listed.
static func _api(t, obj, what: String, methods: Array, props: Array = []) -> bool:
	if obj == null:
		t.check(false, "%s is null" % what)
		return false
	var ok := true
	for m in methods:
		if not obj.has_method(m):
			t.check(false, "missing API: %s.%s()" % [what, m])
			ok = false
	for p in props:
		if not (p in obj):
			t.check(false, "missing API: %s.%s" % [what, p])
			ok = false
	return ok

static func _sim_ok(t, s) -> bool:
	return _api(t, s, "Sim", ["add_player", "building_owner", "agent_owner", "owner_at", "land_owner", "mp_world",
		"player_state", "set_present", "state_hash", "to_dict", "apply_due", "enqueue", "placement_error"],
		["players", "acting", "event_to"])

static func _by(cmd: Dictionary, by) -> Dictionary:
	if by != null:
		cmd["by"] = int(by)
	return cmd

## Stamps every command with the current tick, queues it and applies it now (no step).
static func _apply_now(s, cmds: Array) -> void:
	for c in cmds:
		c["tick"] = s.tick
		s.enqueue(c)
	s.apply_due()

static func _wrap_dist(a: Vector2i, b: Vector2i) -> int:
	var dx := absi(a.x - b.x)
	dx = mini(dx, Defs.WORLD_W - dx)
	return maxi(dx, absi(a.y - b.y))

## A fresh 2-player world: player 0 from new_game, player 1 = add_player("Sam", "Free Folk", 1). When add_player
## (pick_landing) gives nothing, lands Sam explicitly ~400 tiles east along x (find_landing there). [] on failure.
static func _duo(t, seed: int) -> Array:
	var s = Sim.new()
	s.new_game(seed)
	if not _sim_ok(t, s):
		return []
	var p = s.add_player("Sam", "Free Folk", 1)
	var fallback := false
	if p == null:
		fallback = true
		var h: Vector2i = s.players[0].colony.home
		var at: Vector2i = s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y)
		p = s.add_player("Sam", "Free Folk", 1, at)
	t.check(p != null, "add_player returned null (pick_landing and the explicit fallback both)")
	t.check(s.players.size() == 2, "players after add_player: %d (want 2)" % s.players.size())
	if p == null or s.players.size() != 2:
		return []
	t.check(int(p.pid) == 1 and s.players[1] == p, "add_player: pid %d, not players[1]" % int(p.pid))
	t.check(p.colony != null and p.explore != null and p.hero != null, "player 1 missing colony / explore / hero")
	t.check(p.colony != null and int(p.colony.pid) == 1, "player 1's colony.pid != 1")
	t.check(bool(p.present), "a new player is not present")
	t.check(s.acting == 0, "acting %d after add_player" % s.acting)
	t.check(s.mp_world(), "mp_world() false with 2 players")
	var h0: Vector2i = s.players[0].colony.home
	var h1: Vector2i = p.colony.home
	t.check(_wrap_dist(h0, h1) > 2 * Defs.COLONY_RADIUS, "the two homes are only %d tiles apart (%s, %s)" % [_wrap_dist(h0, h1), h0, h1])
	return [s, fallback]

## A tile round `near` where `kind` passes placement_error for `pid` ((-1, -1) none).
static func _spot(s, kind: String, near: Vector2i, salt: int, pid: int) -> Vector2i:
	for r in range(3, 18):
		for i in 16:
			var a := (i + salt) % 16
			var p := near + Vector2i(r * [1, 1, 0, -1, -1, -1, 0, 1][a % 8] + (a / 8), r * [0, 1, 1, 1, 0, -1, -1, -1][a % 8])
			if s.placement_error_for(kind, posmod(p.x, Defs.WORLD_W), p.y, pid) == "":
				return Vector2i(posmod(p.x, Defs.WORLD_W), p.y)
	return Vector2i(-1, -1)

static func _done_count(c) -> int:
	var n := 0
	for b in c.buildings:
		if bool(b.get("done", false)):
			n += 1
	return n

static func _ids(arr: Array) -> Dictionary:
	var d := {}
	for e in arr:
		d[int(e.id)] = true
	return d

## A scripted player for one pid: auto-assign on, a gift every game minute (WORLD cheat from the host's list), the
## next building near its own home every 45 s, staff an unstaffed finished building every 30 s. Returns the commands
## (tick and by set by the caller, except the gift's by = -1).
class Bot extends RefCounted:
	const KINDS := ["campfire", "shelter", "woodcutter", "storage", "forager", "house", "farm", "quarry", "woodcutter", "sawmill", "house"]
	var pid := 0
	var placed := 0
	func _init(p: int) -> void:
		pid = p
	func act(s) -> Array:
		var out: Array = []
		if s.tick % Defs.TICK_RATE != 0:
			return out
		var k: int = s.tick / Defs.TICK_RATE + pid * 7
		var c = s.players[pid].colony
		if k == 1 + pid * 7:
			out.append([Commands.auto_assign(0, true), pid])
		if k % 60 == 5:
			out.append([Commands.cheat(0, "give", ["logs", 60], pid), -1])
			out.append([Commands.cheat(0, "give", ["stone", 30], pid), -1])
			out.append([Commands.cheat(0, "give", ["food", 30], pid), -1])
		if k % 45 == 20:
			var kind: String = KINDS[placed % KINDS.size()]
			var spot := _spot_of(s, kind, c.home, placed * 3 + pid * 5)
			if spot.x >= 0:
				out.append([Commands.place(0, kind, spot.x, spot.y), pid])
			placed += 1
		if k % 30 == 10:
			for b in c.buildings:
				if bool(b.get("done", false)) and int(Defs.BUILDINGS.get(String(b.kind), {}).get("cap", 0)) > 0 and int(b.get("workers", 0)) == 0:
					out.append([Commands.set_workers(0, int(b.id), 2), pid])
					break
		return out
	func _spot_of(s, kind: String, near: Vector2i, salt: int) -> Vector2i:
		for r in range(3, 18):
			for i in 16:
				var a := (i + salt) % 16
				var p := near + Vector2i(r * [1, 1, 0, -1, -1, -1, 0, 1][a % 8] + (a / 8), r * [0, 1, 1, 1, 0, -1, -1, -1][a % 8])
				var x := posmod(p.x, Defs.WORLD_W)
				if s.placement_error_for(kind, x, p.y, pid) == "":
					return Vector2i(x, p.y)
		return Vector2i(-1, -1)

## Queues `cmds` ([cmd, by] pairs from Bot.act) into every sim in `sims` (an independent copy each).
static func _send(sims: Array, cmds: Array) -> void:
	for pair in cmds:
		for s in sims:
			var c: Dictionary = (pair[0] as Dictionary).duplicate(true)
			c["tick"] = s.tick
			c["by"] = int(pair[1])
			s.enqueue(c)

## The save text without its wall-clock stamp ("saved_at" is the only non-sim field that differs between two saves).
static func _save_text(s) -> String:
	var d = JSON.parse_string(SaveSystem.to_json(s, 1))
	if typeof(d) != TYPE_DICTIONARY:
		return "<unparsable save>"
	d.erase("saved_at")
	return JSON.stringify(d, "", true)

# --- 1. Scope coverage ---------------------------------------------------------------------------------------------

## Every type Sim._apply (and the Sim functions it hands `cmd` to, and any `_apply*` function) matches on: arms of a
## `match` on the type variable, `ty == "x"` comparisons and `ty in [...]` lists. Prefixes (cit_, econ_) are not
## types and are covered by scope_of itself.
static func _sim_types(src: String) -> Dictionary:
	var lines := src.split("\n")
	var re_func := RegEx.create_from_string("^(?:static\\s+)?func\\s+(\\w+)\\s*\\(")
	var bodies := {}
	var cur := ""
	for ln in lines:
		var m := re_func.search(ln)
		if m != null:
			cur = m.get_string(1)
			bodies[cur] = [ln]
			continue
		if cur != "" and ln.strip_edges() != "" and not ln.begins_with("\t") and not ln.begins_with(" ") and not ln.begins_with("#"):
			cur = ""
		if cur != "":
			bodies[cur].append(ln)
	# Which functions: _apply, every _apply*, and every Sim function called with `cmd` as an argument from those.
	var todo: Array = []
	for f in bodies:
		if String(f).begins_with("_apply") and String(f) != "_apply_due":
			todo.append(f)
	var re_call := RegEx.create_from_string("(?<![\\.\\w])(\\w+)\\s*\\(([^()]*\\bcmd\\b[^()]*)\\)")
	var seen := {}
	while not todo.is_empty():
		var f: String = todo.pop_back()
		if seen.has(f) or not bodies.has(f):
			continue
		seen[f] = true
		for ln in bodies[f]:
			for m in re_call.search_all(ln):
				var callee := m.get_string(1)
				if bodies.has(callee) and not seen.has(callee):
					todo.append(callee)
	# `var ty := String(cmd.get("type", ""))`, `var ty = cmd.type`, ...: the whole right side is the type read.
	var re_tvar := RegEx.create_from_string("^\\s*var\\s+(\\w+)\\s*(?::\\s*\\w+)?\\s*:?=\\s*(?:String\\(\\s*)?cmd(?:\\.get\\(\\s*\"type\"[^)]*\\)|\\.type\\b|\\[\"type\"\\])\\s*\\)?\\s*(?:#.*)?$")
	var re_match := RegEx.create_from_string("^(\\t*)match\\s+(.+?)\\s*:\\s*(?:#.*)?$")
	var re_arm := RegEx.create_from_string("^\\t*((?:\"\\w+\"\\s*,\\s*)*\"\\w+\")\\s*,?\\s*:")
	var re_str := RegEx.create_from_string("\"(\\w+)\"")
	var out := {}
	for f in seen:
		var tvars := {"ty": true, "type": true}
		for ln in bodies[f]:
			var m := re_tvar.search(ln)
			if m != null:
				tvars[m.get_string(1)] = true
		var stack: Array = []   # [indent, is_type_match]
		for ln in bodies[f]:
			if ln.strip_edges() == "" or ln.strip_edges().begins_with("#"):
				continue
			var ind := 0
			while ind < ln.length() and ln[ind] == "\t":
				ind += 1
			while not stack.is_empty() and ind <= int(stack[-1][0]):
				stack.pop_back()
			if not stack.is_empty() and ind == int(stack[-1][0]) + 1 and bool(stack[-1][1]):
				var am := re_arm.search(ln)
				if am != null:
					for sm in re_str.search_all(am.get_string(1)):
						out[sm.get_string(1)] = f
			var mm := re_match.search(ln)
			if mm != null:
				var subj := mm.get_string(2).strip_edges()
				var is_t := tvars.has(subj) or subj.contains("\"type\"") or subj.contains(".type")
				if not is_t:
					var inner := RegEx.create_from_string("^String\\((\\w+)\\)$").search(subj)
					is_t = inner != null and tvars.has(inner.get_string(1))
				stack.append([mm.get_string(1).length(), is_t])
			for v in tvars:
				for cm in RegEx.create_from_string("\\b%s\\s*==\\s*\"(\\w+)\"" % v).search_all(ln):
					out[cm.get_string(1)] = f
				for cm in RegEx.create_from_string("\"(\\w+)\"\\s*==\\s*%s\\b" % v).search_all(ln):
					out[cm.get_string(1)] = f
				var lm := RegEx.create_from_string("\\b%s\\s+in\\s+\\[([^\\]]*)\\]" % v).search(ln)
				if lm != null:
					for sm in re_str.search_all(lm.get_string(1)):
						out[sm.get_string(1)] = f
	return out

## Every {"type": "x", ..., "tick": ...} literal in the game's code (command constructors and UI-built commands).
static func _built_types(dir: String, out: Dictionary) -> void:
	var re := RegEx.create_from_string("\"type\"\\s*:\\s*\"(\\w+)\"")
	for f in DirAccess.get_files_at(dir):
		if not f.ends_with(".gd"):
			continue
		var path := dir.path_join(f)
		for ln in FileAccess.get_file_as_string(path).split("\n"):
			if not ln.contains("\"tick\""):
				continue
			for m in re.search_all(ln):
				out[m.get_string(1)] = path
	for d in DirAccess.get_directories_at(dir):
		if not d.begins_with("."):
			_built_types(dir.path_join(d), out)

const RETIRED_TYPES := ["sleep_ready"]   # lane sun-l2: retired commands (no scope on purpose)

func test_scope_coverage(t) -> void:
	var src := FileAccess.get_file_as_string("res://sim/sim.gd")
	t.check(src != "", "could not read res://sim/sim.gd")
	var handled := _sim_types(src)
	t.check(handled.size() >= 25, "the sim.gd parser found only %d command types (%s): did _apply's shape change?" % [handled.size(), handled.keys()])
	for must in ["move", "place", "waypoint", "cheat", "army_order", "pause"]:
		t.check(handled.has(must), "the parser did not find \"%s\" in Sim._apply (parser out of date?)" % must)
	for sys_t in ["player_join", "player_online", "player_offline", "player_names"]:
		t.check(handled.has(sys_t), "SYS command \"%s\" is not handled by Sim._apply or its helpers" % sys_t)
	# lane sun-l2: "sleep_ready" (the retired MP sleep vote, PROTO 8) has no scope on purpose, so the host drops it; sim.gd's
	# no-op handler and sim/sleep_vote.gd stay until the sun-l1/sun-l2 merge deletes them (merge cleanup), then drop this.
	for ty in RETIRED_TYPES:
		t.check(Commands.scope_of(ty) == "", "retired command \"%s\" must have no scope (the host drops it)" % ty)
		handled.erase(ty)
	for ty in handled:
		t.check(Commands.scope_of(ty) != "", "Sim handles \"%s\" (in %s) but Commands.scope_of gives no scope" % [ty, handled[ty]])
	var built := {}
	for d in ["res://sim", "res://net", "res://ui", "res://game"]:
		if DirAccess.dir_exists_absolute(d):
			_built_types(d, built)
	for ty in CA.TYPES:
		built[ty] = "CA.TYPES"
	for ty in RETIRED_TYPES:
		built.erase(ty)
	t.check(built.size() >= 30, "found only %d constructed command types" % built.size())
	for ty in built:
		t.check(Commands.scope_of(ty) != "", "command \"%s\" (built in %s) has no scope" % [ty, built[ty]])
	# The scopes are the three Strings and the prefixes resolve.
	for ty in Commands.SCOPE:
		t.check(Commands.SCOPE[ty] in [Commands.PLAYER, Commands.WORLD, Commands.SYS], "bad scope for %s" % ty)
	t.check(Commands.scope_of("cit_set_tax") == Commands.PLAYER and Commands.scope_of("econ_set_tax") == Commands.PLAYER, "prefix scopes")
	t.check(Commands.scope_of("no_such_command") == "", "an unknown type must have no scope")

# --- 2. The acting guard ---------------------------------------------------------------------------------------------

## A batch of valid, invalid, refused and early-returning commands (by values for a world of `n` players).
static func _guard_batch(s, n: int) -> Array:
	var h: Vector2i = s.players[0].colony.home
	return [
		Commands.move(0, 1, 0),                                            # valid, no by
		_by(Commands.move(0, 0, 1), 0),                                    # valid PLAYER from pid 0
		{"type": "no_such_command", "tick": 0},                            # unknown type
		_by({"type": "no_such_command", "tick": 0}, 0),
		Commands.research_set(0, "no_such_node"),                          # refused inside the colony
		_by(Commands.research_set(0, "no_such_node"), n - 1),
		Commands.deconstruct(0, 987654),                                   # missing id
		_by(Commands.deconstruct(0, 987654), n - 1),
		_by(Commands.cancel(0, 987654), 0),
		_by(Commands.move(0, 1, 1), n),                                    # PLAYER, by out of range
		_by(Commands.move(0, 1, 1), 99),
		_by(Commands.place(0, "campfire", h.x + 4, h.y + 4), -1),          # PLAYER from the system list
		_by(Commands.set_speed(0, 3), n - 1),                              # WORLD from a player
		_by(Commands.set_speed(0, 2), 1),
		_by(Commands.cheat(0, "give", ["logs", 5], 9), -1),                # cheat on a pid that doesn't exist
		Commands.cheat(0, "give", ["logs", 5], 9),
		_by(Commands.cheat(0, "nonsense", []), -1),
		_by(Commands.player_join(0, n + 3, "Wrong", "Pid", 2), -1),        # join with the wrong pid
		_by(Commands.player_join(0, n, "Late", "Folk", 2), 0),             # SYS from a player
		_by(Commands.player_online(0, 7), -1),                             # SYS on a pid that doesn't exist
		_by(Commands.player_offline(0, -3), -1),
		_by(Commands.player_names(0, 8, "X", "Y", 1), -1),
		_by(CA.army_order(0, [12345], "move", h.x, h.y), 0),               # army: no such squad
		_by(CA.squad_set(0, 999, "stance", 1), n - 1),
		_by(Commands.waypoint_delete(0, 424242), n - 1),                   # waypoint not found
		_by(Commands.order(0, "target", [987654], h.x, h.y), n - 1),       # order on unknown colonists
		_by({"type": "cit_no_such", "tick": 0}, 0),                        # prefixed, unknown
		_by({"type": "econ_no_such", "tick": 0}, n - 1),
		{"type": "", "tick": 0},
		_by({"type": "move", "tick": 0}, -7),                              # by below -1
	]

static func _guard_world(t, s, n: int, tag: String) -> void:
	t.check(s.acting == 0, "%s: acting %d before the batch" % [tag, s.acting])
	_apply_now(s, _guard_batch(s, n))
	t.check(s.acting == 0, "%s: acting %d after the command batch" % [tag, s.acting])
	t.check(s.pending_count() == 0, "%s: %d commands still queued after apply_due" % [tag, s.pending_count()])
	t.check(s.players.size() == n, "%s: the batch changed the player count to %d" % [tag, s.players.size()])
	for i in 3:
		s.step()
		t.check(s.acting == 0, "%s: acting %d after step %d" % [tag, s.acting, i])
	# The same batch again, mid-step queue (tick in the future, applied by step's own apply_due).
	for c in _guard_batch(s, n):
		c["tick"] = s.tick + 1
		s.enqueue(c)
	s.step()
	s.step()
	t.check(s.acting == 0, "%s: acting %d after steps that applied the batch" % [tag, s.acting])

func test_acting_guard(t) -> void:
	var s = Sim.new()
	if not _api(t, s, "Sim", ["new_game", "step", "apply_due", "pending_count"], ["acting", "players"]):
		return
	t.check(s.acting == 0, "acting %d on a fresh Sim" % s.acting)
	s.new_game(SEED_B)
	t.check(s.acting == 0, "acting %d after new_game" % s.acting)
	s.step()
	t.check(s.acting == 0, "acting %d after step" % s.acting)
	_guard_world(t, s, 1, "1 player")
	var r := _duo(t, SEED_B)
	if r.is_empty():
		return
	_guard_world(t, r[0], 2, "2 players")

## Kept apart: a setter that errors instead of refusing quietly fails only this test.
func test_acting_read_only(t) -> void:
	var s = Sim.new()
	s.new_game(SEED_B)
	if not _api(t, s, "Sim", [], ["acting"]):
		return
	s.acting = 3
	t.check(s.acting == 0, "sim.acting = 3 was accepted (now %d)" % s.acting)
	s.set("acting", 1)
	t.check(s.acting == 0, "sim.set(\"acting\", 1) was accepted (now %d)" % s.acting)
	s.step()
	t.check(s.acting == 0, "acting %d after a step following the refused write" % s.acting)

# --- 3. Single player untouched ----------------------------------------------------------------------------------

static func _sp_run(seed: int, ticks: int) -> Array:
	var s = Sim.new()
	s.new_game(seed)
	var h: Vector2i = s.colony.home
	s.enqueue(Commands.auto_assign(0, true))
	s.enqueue(Commands.cheat(5, "give", ["logs", 80]))
	s.enqueue(Commands.move(30, 1, 0, "sprint"))
	s.enqueue(Commands.move(120, 0, 0))
	s.enqueue(Commands.waypoint_add(40, h.x + 3, h.y - 3, "mark", 1))
	var placed := 0
	for i in ticks:
		if i % 150 == 60:
			var kind: String = ["campfire", "shelter", "woodcutter", "storage", "forager"][placed % 5]
			var p := Vector2i(-1, -1)
			for r in range(3, 14):      # placement_error with three arguments: today's single-player call
				if p.x >= 0:
					break
				for d in [Vector2i(r, 0), Vector2i(0, r), Vector2i(-r, 0), Vector2i(0, -r), Vector2i(r, r)]:
					if s.placement_error(kind, h.x + d.x, h.y + d.y) == "":
						p = h + d
						break
			if p.x >= 0:
				s.enqueue(Commands.place(s.tick, kind, p.x, p.y))
			placed += 1
		s.step()
	return [s.state_hash(), _save_text(s), s]

func test_single_player_untouched(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	if not _api(t, s, "Sim", ["mp_world"], ["players"]):
		return
	t.check(s.players.size() == 1, "single player: %d players (want 1)" % s.players.size())
	t.check(not s.mp_world(), "single player: mp_world() is true")
	t.check(String(s.players[0].name) == "", "single player: player 0 has a name")
	t.check(bool(s.players[0].present), "single player: player 0 not present")
	t.check(s.players[0].colony == s.colony, "players[0].colony is not sim.colony")
	t.check(not s.to_dict().has("players"), "single player save has a \"players\" key")
	var a := _sp_run(SEED, 1500)
	var b := _sp_run(SEED, 1500)
	t.check(int(a[0]) == int(b[0]), "two identical single-player runs hash differently")
	t.check(String(a[1]) == String(b[1]), "two identical single-player runs save differently")
	t.check(not a[2].to_dict().has("players"), "single player save has a \"players\" key after a run")
	t.check(a[2].players.size() == 1 and not a[2].mp_world(), "single player became multiplayer during a run")
	t.check(a[2].acting == 0, "acting %d after a single-player run" % a[2].acting)

# --- 4 + 6. Two colonies, 60 game minutes, with a mid-run save/load ----------------------------------------------------

var _run := {}         # filled once by _ensure_run (tests 4 and 6)

func _ensure_run(t) -> Dictionary:
	if not _run.is_empty():
		return _run
	_run = {"ok": false}
	var r := _duo(t, SEED)
	if r.is_empty():
		_run["why"] = "no 2-player world"
		return _run
	var s = r[0]
	_run["fallback"] = r[1]
	var bots := [Bot.new(0), Bot.new(1)]
	var start := []
	for pid in 2:
		var c = s.players[pid].colony
		start.append({"pop": int(c.population()), "done": _done_count(c), "n": c.buildings.size()})
	_run["start"] = start
	var half: int = RUN_TICKS / 2
	var marks := [half + RUN_TICKS / 8, half + RUN_TICKS / 4, half + 3 * RUN_TICKS / 8, RUN_TICKS]
	var copy = null
	var acting_bad := 0
	var hashes := []        # [tick, live, copy]
	var t0 := Time.get_ticks_msec()
	for i in RUN_TICKS:
		if i == half:
			_run["save_text"] = SaveSystem.to_json(s, 1)
			copy = Sim.new()
			_run["load_err"] = SaveSystem.from_json(String(_run.save_text), copy)
			_run["save_equal"] = _save_text(copy) == _save_text(s)
			_run["copy_hash_equal"] = copy.state_hash() == s.state_hash()
		var sims := [s] if copy == null else [s, copy]
		for b in bots:
			_send(sims, b.act(s))
		for x in sims:
			x.step()
			if x.acting != 0:
				acting_bad += 1
		if copy != null and marks.has(s.tick):
			hashes.append([s.tick, s.state_hash(), copy.state_hash()])
		if i % 3000 == 0 and t.has_method("_beat"):
			t._beat()     # keep the suite lock's heartbeat fresh through the long run
	_run["ms"] = Time.get_ticks_msec() - t0
	_run["sim"] = s
	_run["copy"] = copy
	_run["acting_bad"] = acting_bad
	_run["hashes"] = hashes
	_run["placed"] = [bots[0].placed, bots[1].placed]
	_run["ok"] = true
	print("MP-CORE run: %d ticks (%d min) in %d ms, landing fallback %s" % [RUN_TICKS, RUN_TICKS / 60 / Defs.TICK_RATE, _run.ms, _run.fallback])
	return _run

func test_two_colonies_60min(t) -> void:
	var run := _ensure_run(t)
	if not bool(run.get("ok", false)):
		t.check(false, "no run: %s" % run.get("why", "?"))
		return
	var s = run.sim
	t.check(int(s.tick) == RUN_TICKS, "ran to tick %d (want %d)" % [s.tick, RUN_TICKS])
	t.check(int(run.acting_bad) == 0, "acting != 0 after %d step(s)" % run.acting_bad)
	t.check(s.acting == 0, "acting %d at the end" % s.acting)
	if bool(run.fallback):
		print("MP-CORE note: pick_landing gave no site; player 1 landed by the explicit fallback")
	var all_b := {}
	var all_a := {}
	for pid in 2:
		var p = s.players[pid]
		var c = p.colony
		var st: Dictionary = run.start[pid]
		var pop: int = c.population()
		var done := _done_count(c)
		print("MP-CORE colony %d: population %d -> %d, finished buildings %d -> %d, buildings %d, placed %d" % [pid,
			st.pop, pop, st.done, done, c.buildings.size(), run.placed[pid]])
		t.check(pop > int(st.pop) or done > int(st.done), "colony %d did not grow (population %d -> %d, finished %d -> %d)" % [pid, st.pop, pop, st.done, done])
		t.check(int(c.pid) == pid, "colony %d has pid %d" % [pid, c.pid])
		t.check(not bool(p.defeated), "player %d defeated" % pid)
		var bids := _ids(c.buildings)
		var aids := _ids(c.agents)
		for id in bids:
			t.check(not all_b.has(id) and not all_a.has(id), "building id %d of colony %d is used elsewhere" % [id, pid])
			t.check(s.building_owner(id) == pid, "building_owner(%d) = %d, want %d" % [id, s.building_owner(id), pid])
		for id in aids:
			t.check(not all_a.has(id) and not all_b.has(id) and not bids.has(id), "agent id %d of colony %d is used elsewhere" % [id, pid])
			t.check(s.agent_owner(id) == pid, "agent_owner(%d) = %d, want %d" % [id, s.agent_owner(id), pid])
		all_b.merge(bids)
		all_a.merge(aids)
		for b in c.buildings:
			if b.has("x") and b.has("y"):
				t.check(s.owner_at(int(b.x), int(b.y)) == pid, "owner_at(%d, %d) (building %d) = %d, want %d" % [b.x, b.y, b.id, s.owner_at(int(b.x), int(b.y)), pid])
		t.check(s.land_owner(c.home.x, c.home.y) == pid, "land_owner(home of %d) = %d" % [pid, s.land_owner(c.home.x, c.home.y)])
		var ps = s.player_state(pid)
		t.check(typeof(ps) == TYPE_ARRAY and not (ps as Array).is_empty(), "player_state(%d) empty" % pid)
	t.check(s.building_owner(987654321) == -1 and s.agent_owner(987654321) == -1, "an unknown id has an owner")
	t.check(s.event_to.size() == s.events.size(), "event_to has %d entries, events %d" % [s.event_to.size(), s.events.size()])

func test_save_load_mid_run(t) -> void:
	var run := _ensure_run(t)
	if not bool(run.get("ok", false)):
		t.check(false, "no run: %s" % run.get("why", "?"))
		return
	t.check(String(run.get("load_err", "?")) == "", "mid-run save did not load: %s" % run.get("load_err", "?"))
	t.check(bool(run.get("save_equal", false)), "to_json(copy) != to_json(original) right after the load")
	t.check(bool(run.get("copy_hash_equal", false)), "state_hash differs right after the load")
	var hashes: Array = run.hashes
	t.check(hashes.size() == 4, "%d hash checkpoints after the load (want 3 + the end)" % hashes.size())
	for h in hashes:
		t.check(int(h[1]) == int(h[2]), "live and loaded runs differ at tick %d" % h[0])
	t.check(run.copy != null and _save_text(run.copy) == _save_text(run.sim), "live and loaded runs save differently at the end")
	t.check(run.copy != null and run.copy.acting == 0, "loaded sim: acting != 0 at the end")
	# The save's players key: pid 0 identity only, pid 1 in full.
	var d = JSON.parse_string(String(run.get("save_text", "")))
	t.check(typeof(d) == TYPE_DICTIONARY and d.has("sim"), "mid-run save is not a save")
	if typeof(d) != TYPE_DICTIONARY or not d.has("sim"):
		return
	var sd: Dictionary = d.sim
	t.check(sd.has("players"), "a 2-player save has no \"players\" key")
	if not sd.has("players"):
		return
	var pl: Array = sd.players
	t.check(pl.size() == 2, "save players: %d entries" % pl.size())
	if pl.size() < 2:
		return
	for k in ["pid", "name", "civ", "color", "joined", "present"]:
		t.check(pl[0].has(k) and pl[1].has(k), "save players entry missing \"%s\"" % k)
	for k in ["colony", "explore", "hero", "orders"]:
		t.check(not pl[0].has(k), "save players[0] carries \"%s\" (identity only)" % k)
		t.check(pl[1].has(k), "save players[1] lacks \"%s\"" % k)
	t.check(int(pl[1].pid) == 1 and String(pl[1].name) == "Sam" and String(pl[1].civ) == "Free Folk" and int(pl[1].color) == 1,
		"save players[1] identity: %s" % [[pl[1].get("pid"), pl[1].get("name"), pl[1].get("civ"), pl[1].get("color")]])

# --- 5. Cross-player commands are no-ops -------------------------------------------------------------------------------

static func _snap0(s) -> Array:
	var p = s.players[0]
	return [p.colony.canonical(), p.explore.canonical(), p.orders.canonical(), s.army.canonical() if s.army != null else null]

const SNAP_NAMES := ["colony", "explore", "orders", "army"]

func test_cross_player_noops(t) -> void:
	var r := _duo(t, SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	var p0 = s.players[0]
	var c0 = p0.colony
	var h: Vector2i = c0.home
	c0.tech.unlock_all()               # so the automation rules are open (a refusal would make the no-op vacuous)
	s.players[1].colony.tech.unlock_all()
	# Player 0's things: a finished woodcutter A, a site B, three waypoints, its colonists, a faction-0 squad.
	var a_id := 0
	var b_id := 0
	for kind in ["woodcutter", "forager", "quarry"]:
		var p := _spot(s, kind, h, 0, 0)
		if p.x >= 0:
			var before := _ids(c0.buildings)
			_apply_now(s, [_by(Commands.place(0, kind, p.x, p.y), 0)])
			for b in c0.buildings:
				if not before.has(int(b.id)):
					a_id = int(b.id)
			if a_id != 0:
				break
	t.check(a_id != 0, "could not place a gatherer for player 0")
	if a_id != 0:
		c0.debug_complete(a_id)
	for kind in ["storage", "shelter", "campfire"]:
		var p := _spot(s, kind, h + Vector2i(0, 6), 3, 0)
		if p.x >= 0:
			var before := _ids(c0.buildings)
			_apply_now(s, [_by(Commands.place(0, kind, p.x, p.y), 0)])
			for b in c0.buildings:
				if not before.has(int(b.id)):
					b_id = int(b.id)
			if b_id != 0:
				break
	t.check(b_id != 0, "could not place a site for player 0")
	var wp_id := -1
	for i in 8:
		_apply_now(s, [_by(Commands.waypoint_add(0, h.x + 2 + i, h.y - 3, "p0 mark %d" % i, 1), 0)])
		wp_id = -1
		for w in p0.explore.waypoints:
			if String(w.get("auto", "")) == "":
				wp_id = maxi(wp_id, int(w.id))
		var theirs := false
		for w in s.players[1].explore.waypoints:
			theirs = theirs or int(w.id) == wp_id
		if wp_id >= 0 and not theirs and i >= 2:
			break
	var wp1 := false
	for w in s.players[1].explore.waypoints:
		wp1 = wp1 or int(w.id) == wp_id
	t.check(wp_id >= 0 and not wp1, "no waypoint id that only player 0 has (%d)" % wp_id)
	var cids: Array = []
	for a in c0.agents:
		cids.append(int(a.id))
	t.check(not cids.is_empty(), "player 0 has no colonists")
	var sq := -1
	if s.army != null:
		_apply_now(s, [CA.army_spawn(0, "militia", 0, h.x + 6, h.y + 6, 3)])   # WORLD, no by
		for i in s.army.squads.n:
			if s.army.squads.is_live(i) and int(s.army.squads.faction[i]) == Player.faction_of(0):
				sq = i
	t.check(sq >= 0, "no faction-0 squad after army_spawn")
	var stance: int = int(s.army.squads.stance[sq]) if sq >= 0 else 0
	var cross := [
		Commands.cancel(0, b_id), Commands.set_workers(0, a_id, 2), Commands.deconstruct(0, a_id),
		Commands.set_target(0, a_id, 15), Commands.set_priority(0, a_id, 2), Commands.set_restock(0, a_id, 4),
		Commands.waypoint_edit(0, wp_id, "renamed", 3), Commands.waypoint_hide(0, wp_id, true), Commands.waypoint_delete(0, wp_id),
		Commands.order(0, "target", cids, h.x + 3, h.y + 3), Commands.order(0, "area", cids, h.x - 4, h.y - 4, h.x + 4, h.y + 4),
		CA.squad_set(0, maxi(sq, 0), "stance", (stance + 1) % 3), CA.army_order(0, [maxi(sq, 0)], "move", h.x + 20, h.y + 2),
	]
	# From player 1: nothing of player 0's changes (one command at a time, so the message names the culprit).
	for c in cross:
		var before := _snap0(s)
		_apply_now(s, [_by((c as Dictionary).duplicate(true), 1)])
		var after := _snap0(s)
		for k in 4:
			t.check(before[k] == after[k], "player 1's %s changed player 0's %s" % [c.type, SNAP_NAMES[k]])
		t.check(s.acting == 0, "acting %d after player 1's %s" % [s.acting, c.type])
	# Same commands from player 0 do change its state (so the no-op checks are not vacuous).
	var own := [
		[Commands.set_target(0, a_id, 15), 0], [Commands.set_priority(0, a_id, 2), 0], [Commands.set_workers(0, a_id, 1), 0],
		[Commands.waypoint_edit(0, wp_id, "renamed", 3), 1], [Commands.waypoint_hide(0, wp_id, true), 1],
		[Commands.waypoint_delete(0, wp_id), 1],
		[Commands.order(0, "target", cids, h.x + 3, h.y + 3), 2],
		[CA.squad_set(0, maxi(sq, 0), "stance", (stance + 1) % 3), 3], [CA.army_order(0, [maxi(sq, 0)], "move", h.x + 20, h.y + 2), 3],
		[Commands.cancel(0, b_id), 0], [Commands.deconstruct(0, a_id), 0],
	]
	for pair in own:
		var before := _snap0(s)
		_apply_now(s, [_by((pair[0] as Dictionary).duplicate(true), 0)])
		var k: int = pair[1]
		t.check(before[k] != _snap0(s)[k], "control: player 0's own %s did not change its %s" % [pair[0].type, SNAP_NAMES[k]])
	t.check(s.acting == 0, "acting %d at the end" % s.acting)

# --- 7. Presence ------------------------------------------------------------------------------------------------------

func test_presence(t) -> void:
	var r := _duo(t, SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	var p = s.players[1]
	if not _api(t, p.explore, "Explore", [], ["hero_on"]):
		return
	for i in 30:
		s.step()
	t.check(bool(p.explore.hero_on), "a present hero: explore.hero_on false")
	_apply_now(s, [_by(Commands.player_offline(0, 1), -1)])
	t.check(not bool(p.present), "player_offline (by -1) left the player present")
	t.check(s.acting == 0, "acting %d after player_offline" % s.acting)
	var x0: int = p.hero.x
	var y0: int = p.hero.y
	_apply_now(s, [_by(Commands.move(0, 1, 0, "sprint"), 1)])
	t.check(int(p.hero.move_dx) == 0, "an offline player's move set its intent (move_dx %d)" % p.hero.move_dx)
	for i in 300:
		s.step()
	t.check(int(p.hero.x) == x0 and int(p.hero.y) == y0, "the offline hero moved (%d,%d) -> (%d,%d)" % [x0, y0, p.hero.x, p.hero.y])
	t.check(not bool(p.explore.hero_on), "an offline hero: explore.hero_on still true")
	t.check(bool(s.players[0].present), "player 0 went offline too")
	_apply_now(s, [_by(Commands.player_online(0, 1), -1)])
	t.check(bool(p.present), "player_online (by -1) left the player offline")
	var ht: Vector2i = p.hero.tile()
	t.check(_wrap_dist(ht, p.home()) <= 8, "back online the hero is at %s, home %s" % [ht, p.home()])
	s.step()
	t.check(bool(p.explore.hero_on), "back online: explore.hero_on false")
	var x1: int = p.hero.x
	var y1: int = p.hero.y
	_apply_now(s, [_by(Commands.move(0, 1, 0), 1)])
	t.check(int(p.hero.move_dx) == 1, "back online: player 1's move was ignored")
	for i in 90:
		s.step()
	t.check(int(p.hero.x) != x1 or int(p.hero.y) != y1, "back online: the hero did not move in 3 s")
	# A player's own offline/online command (by >= 0) is SYS: ignored.
	_apply_now(s, [_by(Commands.player_offline(0, 1), 1), _by(Commands.player_offline(0, 1), 0)])
	t.check(bool(p.present), "player_offline from a player (by >= 0) was applied")
	t.check(s.acting == 0, "acting %d at the end" % s.acting)

# --- 8. Events ----------------------------------------------------------------------------------------------------

func test_event_recipients(t) -> void:
	var r := _duo(t, SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	var c1 = s.players[1].colony
	var p := _spot(s, "shelter", c1.home, 1, 1)
	t.check(p.x >= 0, "no shelter spot for player 1")
	if p.x < 0:
		return
	var before := _ids(c1.buildings)
	_apply_now(s, [_by(Commands.place(0, "shelter", p.x, p.y), 1)])
	var id := 0
	for b in c1.buildings:
		if not before.has(int(b.id)):
			id = int(b.id)
	t.check(id != 0, "player 1's place made no building")
	# A plain cancel of an empty site is silent (single player too); deconstructing an unfinished site always
	# says "Construction cancelled: materials returned." (colony.deconstruct), so that is the message to route.
	_apply_now(s, [_by(Commands.deconstruct(0, id), 1)])
	t.check(s.event_to.size() == s.events.size(), "event_to %d entries, events %d" % [s.event_to.size(), s.events.size()])
	var at := -1
	for i in s.events.size():
		if String(s.events[i]).begins_with("Construction cancelled"):
			at = i
	t.check(at >= 0, "colony 1's deconstruct left no \"Construction cancelled\" message")
	if at >= 0 and at < s.event_to.size():
		t.check(int(s.event_to[at]) == 1, "colony 1's message went to %d (want 1)" % s.event_to[at])
	s.debug_storm(2)
	for i in 4:
		s.step()
	t.check(s.event_to.size() == s.events.size(), "event_to %d entries, events %d after the storm" % [s.event_to.size(), s.events.size()])
	var w := -1
	for i in s.events.size():
		if String(s.events[i]).begins_with("The storm has passed"):
			w = i
	t.check(w >= 0, "no weather message")
	if w >= 0 and w < s.event_to.size():
		t.check(int(s.event_to[w]) == -1, "the weather message went to %d (want -1)" % s.event_to[w])
	for i in s.event_to.size():
		t.check(int(s.event_to[i]) in [-1, 0, 1], "event_to[%d] = %d (not -1 or a pid)" % [i, s.event_to[i]])

# --- 9. Scope enforcement ----------------------------------------------------------------------------------------

func test_world_scope(t) -> void:
	var r := _duo(t, SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	var d0: int = s.difficulty
	var d1: int = (d0 + 1) % Defs.DIFFICULTY_NAMES.size()
	for by in [0, 1]:
		_apply_now(s, [_by(Commands.set_paused(0, true), by), _by(Commands.set_speed(0, 3), by), _by(Commands.set_difficulty(0, d1), by)])
		t.check(not bool(s.paused), "pause from player %d applied" % by)
		t.check(int(s.speed) == 1, "speed from player %d applied" % by)
		t.check(int(s.difficulty) == d0, "difficulty from player %d applied" % by)
	_apply_now(s, [_by(Commands.set_paused(0, true), -1), _by(Commands.set_speed(0, 3), -1), _by(Commands.set_difficulty(0, d1), -1)])
	t.check(bool(s.paused), "pause from the system list (by -1) ignored")
	t.check(int(s.speed) == 3, "speed from the system list (by -1) ignored")
	t.check(int(s.difficulty) == d1, "difficulty from the system list (by -1) ignored")
	t.check(s.acting == 0, "acting %d after the world commands" % s.acting)
	# Single player, no by: every scope applies (today's behaviour).
	var sp = Sim.new()
	sp.new_game(SEED_B)
	var e0: int = sp.difficulty
	var e1: int = (e0 + 1) % Defs.DIFFICULTY_NAMES.size()
	_apply_now(sp, [Commands.set_paused(0, true), Commands.set_speed(0, 2), Commands.set_difficulty(0, e1)])
	t.check(bool(sp.paused) and int(sp.speed) == 2 and int(sp.difficulty) == e1, "single player (no by): pause / speed / difficulty not applied")
	t.check(int(sp.colony.difficulty) == e1, "single player: colony difficulty not applied")
	t.check(sp.acting == 0, "single player: acting %d" % sp.acting)

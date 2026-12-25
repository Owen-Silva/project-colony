extends RefCounted
## Lane late-fast: sim/colony.gd keeps answers (capacity, campfire_tiles, idle_blds) until Colony._bld_changed() is
## called. A new line of code that writes a building's done / kind / lv / prio / x / y or the building list and forgets
## the call would split multiplayer worlds, so every such write in the game's code is listed here and a new one fails.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Bridges = preload("res://sim/bridges.gd")
const Automation = preload("res://sim/automation.gd")
const TB = preload("res://tests/test_bridges.gd")

const DIRS := ["res://sim", "res://game", "res://net", "res://ui"]

## Writes to a colony's own buildings, how many per file. Each is followed by _bld_changed() (or comes before
## _add_building(), which calls it). A level is written by Colony.set_lv() only.
const BUILDING := {
	"sim/colony.gd buildings.append(": 1,      # _add_building
	"sim/colony.gd buildings.erase(": 1,       # _remove_building
	"sim/colony.gd buildings=": 1,             # from_dict
	"sim/colony.gd b[\"done\"]=": 1,           # land: before _add_building
	"sim/colony.gd b.done=": 2,                # complete, econ_place
	"sim/colony.gd b.kind=": 1,                # _econ_level
	"sim/colony.gd b.lv=": 1,                  # set_lv
	"sim/colony.gd b.erase(\"lv\")": 1,        # set_lv
	"sim/levels.gd b.kind=": 1,                # finish_upgrade
	"sim/levels.gd b.x=": 2,                   # _grow, _shrink
	"sim/levels.gd b.y=": 2,
	"sim/bridges.gd b.kind=": 2,               # upgrade, cancel_upgrade
	"sim/bridges.gd b.done=": 2,
	"sim/automation.gd b[rule]=": 1,           # set_rule: the priority
	"sim/automation.gd b.erase(rule)": 1,
}

## The same words written on things that are not a colony's buildings: any number of them.
const OTHER := [
	"sim/colony.gd row[\"lv\"]=", "sim/levels.gd d[\"lv\"]=", "sim/commands.gd c[\"lv\"]=", "sim/dev_city.gd cmd[\"kind\"]=",
	"sim/colony_army.gd b.x=", "sim/colony_army.gd b.y=",
	"sim/orders.gd ar.prio=", "sim/orders.gd ar.kind=", "sim/orders.gd ar[\"kind\"]=", "sim/orders.gd ar[\"prio\"]=",
	"sim/orders.gd o[\"done\"]=",
	"sim/commands.gd cmd[\"kind\"]=", "game/space_ui.gd f[\"kind\"]=", "game/art/biome_bake.gd p.done=",   # a ship order, its panel, a baked picture
	"sim/citizens/gov.gd b.done=", "sim/citizens/host_stub.gd b[\"done\"]=",
	"sim/citizens/ui_api.gd out.buildings.append(", "sim/citizens/ui_api.gd out.buildings.sort_custom(",
	"sim/econ/construction.gd p[\"lv\"]=", "sim/econ/host_stub.gd colony.buildings.append(",
	"game/break_fx.gd w.kind=", "game/break_fx.gd f.kind=", "game/caravan_layer.gd r.kind=", "game/caravan_layer.gd w.kind=",
	"game/citizen_view.gd rec.kind=", "game/vessel_layer.gd c.kind=", "game/art/recipes/biomes_dry.gd b.y+=",
	"ui/automation_panel.gd _pending[\"prio\"]=", "ui/automation_panel.gd _pending.erase(rule)", "ui/gov_screen.gd _sig[\"prio\"]=", "ui/landing_laws.gd emblem.kind=",
	"ui/weather_chip.gd st.kind=", "ui/home/designs/night_camp/design.gd l.kind=",
]

const PATTERNS := [
	"\\b\\w+(?:\\.\\w+)*(?:\\.(?:done|kind|lv|prio)|\\[\"(?:done|kind|lv|prio)\"\\])[ \\t]*[-+*/|]?=(?!=)",
	"\\b\\w+\\.erase\\((?:\"(?:done|kind|lv|prio)\"|rule)\\)",
	"\\b(?:b|bld|building)(?:\\.(?:x|y)|\\[\"(?:x|y)\"\\]|\\[rule\\])[ \\t]*[-+*/]?=(?!=)",
	"\\b(?:\\w+\\.)*buildings(?:\\.(?:append|append_array|erase|remove_at|insert|clear|assign|push_back|push_front|pop_back|pop_front|pop_at|resize|sort|sort_custom|reverse|shuffle)\\(|[ \\t]+=(?!=))",
]

static func _rx() -> Array:
	var out: Array = []
	for p in PATTERNS:
		var r := RegEx.new()
		r.compile(p)
		out.append(r)
	return out

## Adds every write in `text` to `hits`: "<name> <the write without spaces>" -> its line numbers.
static func _scan(rx: Array, name: String, text: String, hits: Dictionary) -> void:
	for r in rx:
		for m in r.search_all(text):
			var at: int = m.get_start()
			var from: int = text.rfind("\n", at) + 1
			if text.substr(from, at - from).contains("#"):
				continue
			var key: String = name + " " + m.get_string().replace(" ", "").replace("\t", "")
			if not hits.has(key):
				hits[key] = []
			hits[key].append(text.count("\n", 0, at) + 1 if at > 0 else 1)

static func _files(dir: String, out: Array) -> void:
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			out.append(dir + "/" + f)
	for d in DirAccess.get_directories_at(dir):
		_files(dir + "/" + d, out)

func test_kept_writers_all_known(t) -> void:
	var files: Array = []
	for d in DIRS:
		_files(d, files)
	t.check(files.size() > 200, "only %d files read" % files.size())
	var rx := _rx()
	var hits := {}
	for f in files:
		_scan(rx, String(f).trim_prefix("res://"), FileAccess.get_file_as_string(f), hits)
	for k in hits:
		if OTHER.has(k):
			continue
		t.check(int(BUILDING.get(k, 0)) == hits[k].size(),
			"%s at lines %s: %d here, %d known. Write a level with Colony.set_lv(); after any other write to a building call Colony._bld_changed(), then list it in this test" % [
			k, hits[k], hits[k].size(), int(BUILDING.get(k, 0))])
	for k in BUILDING:
		t.check(hits.has(k), "%s is gone: take it off the list" % k)

## Each of those writes has the call after it, in the same function: a call before the last write, or one that only
## another writer makes, is not enough.
func test_kept_writers_call_after(t) -> void:
	var rx := _rx()
	var n := 0
	for f in ["sim/colony.gd", "sim/levels.gd", "sim/bridges.gd", "sim/automation.gd"]:
		var text := FileAccess.get_file_as_string("res://" + f)
		var hits := {}
		_scan(rx, f, text, hits)
		for k in hits:
			if BUILDING.has(k):
				for line in hits[k]:
					n += 1
					t.check(_called_after(text, line), "%s line %d: no _bld_changed() after it in its function" % [k, line])
	var known := 0
	for k in BUILDING:
		known += int(BUILDING[k])
	t.check(n == known, "%d writes looked at, %d known" % [n, known])
	var bad := "func a():\n\t_bld_changed()\n\tb.done = true   # _bld_changed()\n\nfunc b():\n\t_bld_changed()\n"
	t.check(not _called_after(bad, 3), "a call before it, in a comment or in the next function does not count")
	t.check(_called_after("func a():\n\tb.done = true\n\tc._bld_changed()\n", 2), "a call after it counts")

static func _called_after(text: String, line: int) -> bool:
	var rows := text.split("\n")
	for i in range(line, rows.size()):       # rows[line] is the row after it
		var row := rows[i]
		if row.begins_with("func ") or row.begins_with("static func "):
			return false
		row = row.get_slice("#", 0)
		if row.contains("_bld_changed(") or row.contains("set_lv(") or row.contains("_add_building("):
			return true
	return false

var _keep: Array = []
var _seen := {}

func _town() -> Array:
	var a := TB.arena()
	_keep.append(a[0])
	a[1].tech.unlock_all()
	return a

## _bver went up by `least` or more since `from`: the answer alone can be right because the size of the list moved, or
## because nobody had asked before.
func _rose(t, c, from: int, least: int, what: String, keys: Array) -> int:
	t.check(c._bver - from >= least, "%s: _bver %d -> %d, should go up by %d" % [what, from, c._bver, least])
	for k in keys:
		t.check(BUILDING.has(k), "%s is not a known write" % k)
		_seen[k] = true
	return c._bver

## Every write of BUILDING is done once here and raises the version.
func test_kept_writers_raise_the_version(t) -> void:
	_seen.clear()
	var a := _town()
	var c = a[1]
	var h: Vector2i = a[2]
	_rose(t, c, 0, 1, "the landing", ["sim/colony.gd b[\"done\"]="])
	var v: int = c._bver
	var id: int = c.place("house", h.x + 12, h.y + 12)
	t.check(id > 0, "a house site")
	v = _rose(t, c, v, 1, "a site is placed", ["sim/colony.gd buildings.append("])
	c.debug_complete(id)
	v = _rose(t, c, v, 1, "a site is finished", ["sim/colony.gd b.done="])
	var b: Dictionary = c.building(id)
	# up a level: the lot grows, shrinks back, grows again, and the house becomes another kind
	var e: String = Levels.apply_upgrade(c, {"id": id, "to": 2})
	t.check(e == "" and int(b.w) == 3, "the house grows: '%s', %d wide" % [e, int(b.w)])
	v = _rose(t, c, v, 1, "a lot grows", ["sim/levels.gd b.x=", "sim/levels.gd b.y="])
	Levels.cancel_upgrade(c, b)
	t.check(int(b.w) == 2, "it shrinks back (%d wide)" % int(b.w))
	v = _rose(t, c, v, 1, "a lot shrinks", [])
	Levels.apply_upgrade(c, {"id": id, "to": 2})
	v = c._bver
	Levels.finish_upgrade(c, b)
	t.check(String(b.kind) == "stone_house", "it is a %s now" % b.kind)
	v = _rose(t, c, v, 1, "an upgrade to another kind", ["sim/levels.gd b.kind=", "sim/colony.gd b.erase(\"lv\")"])
	c._remove_building(b)
	v = _rose(t, c, v, 1, "a building is lost", ["sim/colony.gd buildings.erase("])
	# a level that is a number
	id = c.place("sawmill", h.x + 12, h.y + 12)
	c.debug_complete(id)
	b = c.building(id)
	e = Levels.apply_upgrade(c, {"id": id, "to": 2})
	v = c._bver
	Levels.finish_upgrade(c, b)
	t.check(e == "" and int(b.get("lv", -1)) == 2, "the sawmill is level 2: '%s', %s" % [e, b.get("lv")])
	v = _rose(t, c, v, 1, "an upgrade to a level", ["sim/colony.gd b.lv="])
	# priority
	t.check(Automation.set_rule(c, id, "prio", 2) == "" and c.building(id).has("prio"), "high priority")
	v = _rose(t, c, v, 1, "a priority", ["sim/automation.gd b[rule]="])
	t.check(Automation.set_rule(c, id, "prio", 1) == "" and not c.building(id).has("prio"), "normal priority")
	v = _rose(t, c, v, 1, "the normal priority again", ["sim/automation.gd b.erase(rule)"])
	# a bridge
	id = Bridges.place(c, "bridge_wood", h.x + 19, h.y, h.x + 28, h.y)
	c.debug_complete(id)
	v = c._bver
	e = Bridges.upgrade(c, id, "bridge_stone")
	t.check(e == "", "a stone bridge: '%s'" % e)
	v = _rose(t, c, v, 1, "a bridge upgrade", ["sim/bridges.gd b.kind=", "sim/bridges.gd b.done="])
	t.check(c.cancel(id), "the bridge upgrade is cancelled")
	v = _rose(t, c, v, 1, "a bridge upgrade cancelled", [])
	# the economy: placed is one, finished another; then a level with another kind
	var o := _town()
	var c2 = o[1]
	h = o[2]
	v = c2._bver
	id = c2.econ_place("house", Defs.tkey(posmod(h.x + 13, Defs.WORLD_W), h.y - 14), 1)
	t.check(id > 0, "the economy puts up a house")
	v = _rose(t, c2, v, 2, "an instant building", [])
	b = c2.building(id) if id > 0 else {}
	t.check(id > 0 and c2._econ_level(b, 2) and String(b.kind) == "stone_house", "the economy makes it a stone house (%s)" % b.get("kind"))
	v = _rose(t, c2, v, 2, "an economy level", ["sim/colony.gd b.kind="])
	# a load over it
	v = c._bver
	c.from_dict(JSON.parse_string(JSON.stringify(c2.to_dict())))
	_rose(t, c, v, 1, "a load", ["sim/colony.gd buildings="])
	for k in BUILDING:
		t.check(_seen.has(k), "%s: no step here does it, add one" % k)

## The scan itself: it sees each kind of write and leaves reads, comments and new dictionaries alone.
func test_kept_writers_scan_sees_them(t) -> void:
	var hits := {}
	var rx := _rx()
	_scan(rx, "f", "\n".join(["\tb.lv = 7", "\tc.home.done = true", "\tx[\"kind\"] = k", "\tb.erase(\"lv\")", "\tb.x += 1",
		"\tc.buildings.append(b)", "\tbuildings = []", "\tb[rule] = v"]), hits)
	t.check(hits.size() == 8, "8 writes, seen: %s" % [hits])
	t.check(hits.get("f b.x+=", []) == [5], "the line is told: %s" % [hits])
	hits.clear()
	_scan(rx, "f", "\n".join(["\tif b.lv == 7:", "\t# b.lv = 7", "\tvar d := {\"kind\": k, \"done\": true}", "\tvar kind := b.kind",
		"\tif b.done != x and b.x <= 3:", "\tprint(\"buildings=%d\")", "\tfor b in c.buildings:"]), hits)
	t.check(hits.is_empty(), "no write here: %s" % [hits])

extends RefCounted
## Lane late-fast: sim/colony.gd keeps answers (capacity, campfire_tiles, idle_blds) until Colony._bld_changed() is
## called. A new line of code that writes a building's done / kind / lv / prio / x / y or the building list and forgets
## the call would split multiplayer worlds, so every such write in the game's code is listed here and a new one fails.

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

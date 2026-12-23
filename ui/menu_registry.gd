extends RefCounted
## Menu registry (lane menubar, 2026-12-05): the 9 slots of the HUD menu bar (keys 1-9) and the screens behind
## them. Owen 12-05: "for the bar thing that's 1-9, I don't want it to just be building things, I want it to be
## all the menus and navigation to different things". He picked a FIXED bar (ORDER below).
## Every slot exists from day 1: a slot whose screen is missing or not unlocked yet stays on the bar with a lock
## and a hint that says what unlocks it; it never opens.
##
## Entry (Dictionary; only id and name are required):
##   id, name            "build", "Build"
##   icon                MenuIcons id (default: id)
##   open: Callable()    opens the screen (an "action" entry has no is_open: open() just runs it)
##   close: Callable()   closes it
##   is_open: Callable() -> bool
##   unlocked: Callable() -> bool   default: true when open is set
##   hint: String, or Callable() -> String: what unlocks it (shown while locked)
## A new screen registers itself instead of editing the bar: `main.menus.register("trade", {...})`.
##
## Adapter for screens from lanes that may not be merged yet (command mode, economy, trade, army):
## `member_entry(owner, "econ_screen", hint, arg_getter)` reads `owner.<member>` at CALL time. While it is null or
## missing (the lane isn't merged) the slot is locked with `hint`; once present it opens with toggle() or
## open([arg]) / enter([arg]), closes with close() / exit(), and reports is_open() / is_active() (or a bool
## property `active`). `arg_getter` (optional) gives the one argument open() takes (e.g. the sim). An object can
## also add `menu_unlocked() -> bool` and `menu_hint() -> String` to stay locked after it exists.
## Digits while a screen is open: main sends 1-9 to the bar; a screen that wants digits for itself (command
## mode's 1-4 toolbar) takes them in its own _unhandled_input and marks them handled (children see input before main).

signal changed                       # an entry was registered/replaced (the bar re-reads icons and names)

const SLOTS := 9
## The fixed bar (Owen 12-05). Slot i = key i + 1.
const ORDER := ["build", "command", "map", "people", "tech", "economy", "trade", "army", "more"]
const NAMES := {"build": "Build", "command": "Command mode", "map": "Map", "people": "People", "tech": "Tech",
	"economy": "Economy", "trade": "Trade", "army": "Army", "more": "More"}
## v021-simp-names: slot 6's name in a citizens world (ui/cit_ui.gd registers it there; Y opens the Economy window).
const NAME_ECONOMY_CIT := "Government"
## Hints for the slots that start locked (Owen-facing text).
const HINT_COMING := "Coming soon"
const HINT_TRADE := "Meet another civilization to trade"
const HINT_ARMY := "Build a barracks to raise soldiers"   # army-ui: shown only if the Army screen is missing
const HINT_ECONOMY := "Research Civics, build the Town Hall, then sign the town charter there"   # lane charter: the real path

var entries: Array = []              # one Dictionary per slot, ORDER order
## Lane sandbox: () -> bool, true in a sandbox world. Then every slot is unlocked: a slot with a screen opens it
## whatever its own unlock rule says; a slot whose screen isn't built yet shows HINT_BUILDING, never a padlock.
var sandbox: Callable = Callable()
var no_colony := ""                  # lane space2: why my colony's slots stay locked for a player with no colony ("" = has one)
const HINT_BUILDING := "Arrives in a later update"   # QA 12-10: reads as planned, not unfinished ("Army: Arrives in a later update")

func _init() -> void:
	for id in ORDER:
		entries.append({"id": id, "name": NAMES[id], "icon": id})

## Register (or replace) the screen behind the slot with this id. Returns its slot (-1 = not on the bar).
func register(id: String, e: Dictionary) -> int:
	var i := slot_of(id)
	if i < 0:
		return -1
	var d := e.duplicate()
	d["id"] = id
	if not d.has("name"):
		d["name"] = NAMES.get(id, id)
	if not d.has("icon"):
		d["icon"] = id
	entries[i] = d
	changed.emit()
	return i

func slot_of(id: String) -> int:
	return ORDER.find(id)

func entry(i: int) -> Dictionary:
	return entries[i] if i >= 0 and i < entries.size() else {}

func is_unlocked(i: int) -> bool:
	if sandbox_on():
		return true                       # lane sandbox: nothing is locked
	var e := entry(i)
	if not _has_screen(e):
		return false
	var u = e.get("unlocked")
	return bool(u.call()) if u is Callable and u.is_valid() else true

## What unlocks slot i ("" when it is unlocked).
func hint(i: int) -> String:
	if sandbox_on() and not _has_screen(entry(i)):
		return HINT_BUILDING
	if is_unlocked(i):
		return ""
	if no_colony != "" and String(entry(i).get("id", "")) in ["economy", "trade"]:
		return no_colony
	var h = entry(i).get("hint", HINT_COMING)
	var s := String(h.call()) if h is Callable and h.is_valid() else String(h)
	return s if s != "" else HINT_COMING

func sandbox_on() -> bool:
	return sandbox.is_valid() and bool(sandbox.call())

static func _has_screen(e: Dictionary) -> bool:
	return e.get("open") is Callable and (e.open as Callable).is_valid()

func is_open(i: int) -> bool:
	var f = entry(i).get("is_open")
	return f is Callable and f.is_valid() and bool(f.call())

## The open slot (-1 = none). Cheap: up to 9 bool callables, no allocation.
func open_slot() -> int:
	for i in entries.size():
		if is_open(i):
			return i
	return -1

## Key i + 1 or a click on slot i. Returns "locked", "closed" (it was open), "opened" or "ran" (an action).
## Opening one menu closes any other open menu first (one at a time, like tabs).
func press(i: int) -> String:
	if i < 0 or i >= entries.size():
		return ""
	if not is_unlocked(i):
		return "locked"
	if not _has_screen(entry(i)):
		return "building"                 # lane sandbox: unlocked, but its screen isn't in the game yet (hint() says so)
	if is_open(i):
		close(i)
		return "closed"
	close_all()
	(entry(i).open as Callable).call()
	return "opened" if entry(i).get("is_open") is Callable else "ran"

func close(i: int) -> void:
	var f = entry(i).get("close")
	if f is Callable and f.is_valid():
		f.call()

## Closes every open menu. True if one was open.
func close_all() -> bool:
	var any := false
	for i in entries.size():
		if is_open(i):
			close(i)
			any = true
	return any

# --- Adapter ------------------------------------------------------------------------------------------

## An entry backed by `owner.<member>`, looked up at call time (see the header). `hint` shows while it is missing.
static func member_entry(owner: Object, member: String, hint: String, arg_getter: Callable = Callable()) -> Dictionary:
	if not (is_instance_valid(owner) and member in owner):
		return {"hint": hint}            # no such member (script vars are fixed): locked, no per-call lookups
	var get_obj := func(): return owner.get(member) if is_instance_valid(owner) else null
	return {
		"open": func(): _obj_open(get_obj.call(), arg_getter),
		"close": func(): _obj_call(get_obj.call(), ["close", "exit"]),
		"is_open": func(): return _obj_is_open(get_obj.call()),
		"unlocked": func(): return _obj_unlocked(get_obj.call()),
		"hint": func(): return _obj_hint(get_obj.call(), hint),
	}

static func _obj_unlocked(o) -> bool:
	if not (o is Object) or not is_instance_valid(o):
		return false
	if not (o.has_method("toggle") or o.has_method("open") or o.has_method("enter")):
		return false
	return bool(o.menu_unlocked()) if o.has_method("menu_unlocked") else true

static func _obj_hint(o, fallback: String) -> String:
	if o is Object and is_instance_valid(o) and o.has_method("menu_hint"):
		return String(o.menu_hint())
	return fallback

static func _obj_is_open(o) -> bool:
	if not (o is Object) or not is_instance_valid(o):
		return false
	if o.has_method("is_open"):
		return bool(o.is_open())
	if o.has_method("is_active"):
		return bool(o.is_active())
	return bool(o.get("active")) if "active" in o else false

static func _obj_open(o, arg_getter: Callable) -> void:
	if not (o is Object) or not is_instance_valid(o):
		return
	for m in ["open", "enter", "toggle"]:
		if o.has_method(m):
			if o.get_method_argument_count(m) >= 1 and arg_getter.is_valid():
				o.call(m, arg_getter.call())
			else:
				o.call(m)
			return

static func _obj_call(o, methods: Array) -> void:
	if not (o is Object) or not is_instance_valid(o):
		return
	for m in methods:
		if o.has_method(m):
			o.call(m)
			return

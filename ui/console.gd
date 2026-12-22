extends CanvasLayer
## Chat/command console (T opens it empty, "/" opens it with "/" typed). Bottom-left ConsoleBox: the last
## few log lines plus a LineEdit. Enter submits and closes (like Minecraft); Esc closes; Up/Down walk the
## history; Tab completes command names (and a few argument words). The log stays readable for a few
## seconds after closing, then fades out. Never touches the sim: a parsed command is emitted as a
## Dictionary (`command`) and main enqueues it.

signal command(cmd: Dictionary)
signal closed

const Defs = preload("res://sim/defs.gd")
const Contract = preload("res://ui/contract.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")   # lane sun-l6: /time says what the clock card says
const DefsCit = preload("res://sim/citizens/defs_cit.gd")   # lane cit-sbx: /law names
const GameTheme = preload("res://ui/game_theme.gd")

const MAX_LINES := 8
const FADE_DELAY := 5.0      # seconds the log stays after closing / the last line
const FADE_TIME := 1.0
const HISTORY_MAX := 50
const COMMANDS := ["time", "weather", "give", "tp", "spawn", "difficulty", "speed", "sandbox", "instant", "unlockall",
	"charter", "gift", "law", "citizens", "jobs", "sun", "seed", "help"]
const USAGE := {
	"time": "/time set day|night|<tick>",
	"weather": "/weather clear|storm",
	"give": "/give <resource> <1-9999> (public stockpile)",
	"tp": "/tp <x> <y>",
	"spawn": "/spawn <grazer|stalker> [1-20]",
	"difficulty": "/difficulty peaceful|chill|hard",
	"speed": "/speed <1-3>",
	"sandbox": "/sandbox on|off",            # lane sandbox (sim/sandbox.gd)
	"instant": "/instant on|off",
	"unlockall": "/unlockall",
	"charter": "/charter",
	"gift": "/gift <resource> [1-99999] (families' own stocks; sandbox citizens worlds)",   # lane sbx-cit
	"law": "/law <name> <value>",            # lane cit-sbx: a government law (citizens worlds)
	"citizens": "/citizens on|off",          # citizens phase 1: families for new worlds
	"jobs": "/jobs on|off",                  # lane v021-J2: wage jobs for new worlds and loads
	"sun": "/sun on (one way: the real sun from the next dawn)",   # lane sun-a: the sim's "sun" cheat (lane sun-l1)
	"seed": "/seed",
	"help": "/help",
}
## Lane sun-l6: the lines a world with the real sun / live weather gets instead (USAGE stays as it was without them).
## WX_KINDS = the words the sim's cheat takes (sim.gd _wx_cheat; test_sun_hud compares them with its own usage text).
const WX_KINDS := ["rain", "storm", "snow", "fog", "gale", "heat", "clear"]
const TIME_SUN := "/time (the time where you stand) or /time set day|night|<tick>"
const ERROR_COLOR := Color(1.0, 0.55, 0.45)
const HOST_ONLY := "Only the host can use cheats in multiplayer."
const OPEN_TO_ALL := ["seed", "help"]   # read-only lines anyone may use (everything else is a cheat)
const INFO_COLOR := Color(1.0, 0.96, 0.88)

var seed_value := 0
var history: Array = []          # submitted lines, oldest first
var lines: Array = []            # [text, error] pairs, oldest first

var box: PanelContainer
var edit: LineEdit
var _log: VBoxContainer
var _open := false
var _hist_i := 0                 # history index while walking (history.size() = the draft)
var _draft := ""
var _fade := 0.0                 # seconds left before the log starts fading (closed only)
var _open_frame := -1

func _init() -> void:
	layer = 9
	box = PanelContainer.new()
	box.name = "ConsoleBox"
	GameTheme.apply(box)
	box.theme_type_variation = &"ConsoleBox"
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.anchor_left = 0.0
	box.anchor_right = 0.0
	box.anchor_top = 1.0
	box.anchor_bottom = 1.0
	box.offset_left = 12
	box.offset_right = 12 + 600
	box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_place()
	add_child(box)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 4)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(col)
	_log = VBoxContainer.new()
	_log.add_theme_constant_override("separation", 1)
	_log.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(_log)
	edit = LineEdit.new()
	edit.name = "ConsoleLine"
	edit.placeholder_text = "Type a command: /help"
	edit.add_theme_font_size_override("font_size", 17)
	edit.custom_minimum_size = Vector2(0, 34)
	edit.context_menu_enabled = false
	edit.caret_blink = true
	edit.gui_input.connect(_on_edit_input)
	edit.text_submitted.connect(func(s: String): submit(s))
	col.add_child(edit)
	edit.visible = false
	box.visible = false

func _ready() -> void:
	get_viewport().size_changed.connect(_place)
	_place()

## Bottom edge above the health bar / pack box row (QA run 1 V-6: the fixed 132 px put the input line over the
## health bar at 1280x720 and 1366x768). That row's top is BOTTOM_ART art px up (survival_hud / colony_hud
## _layout: 4 + 24 + 10 + 20 + 18), at the HUD's scale for this viewport.
const BOTTOM_ART := 4 + 24 + 10 + 20 + 18 + 4
func _place() -> void:
	var k := GameTheme.scale_for(get_viewport().get_visible_rect().size) if is_inside_tree() else GameTheme.ui_scale
	box.offset_bottom = -BOTTOM_ART * k
	box.offset_top = box.offset_bottom

func _process(delta: float) -> void:
	if _open:
		box.modulate.a = 1.0
		return
	if lines.is_empty():
		box.visible = false
		return
	_fade -= delta
	box.modulate.a = clampf((_fade + FADE_TIME) / FADE_TIME, 0.0, 1.0) if _fade < 0.0 else 1.0
	# The fading log (layer 9) drew over the full screens (layer 8: People, Tech, Build, storage...; QA run 1
	# V-7): it hides while one is open and comes back for the rest of its time when it closes.
	box.visible = _fade > -FADE_TIME and not _screen_open()

## A full screen is open: a sibling CanvasLayer at layer >= 8 (the screens' layer) with is_open() true.
func _screen_open() -> bool:
	var p := get_parent()
	if p == null:
		return false
	for c in p.get_children():
		if c != self and c is CanvasLayer and c.layer >= 8 and c.has_method("is_open") and c.is_open():
			return true
	return false

# --- Public API --------------------------------------------------------------------------------

func open(prefix: String = "") -> void:
	_open = true
	_open_frame = Engine.get_process_frames()
	_place()
	box.visible = true
	box.modulate.a = 1.0
	box.mouse_filter = Control.MOUSE_FILTER_STOP
	edit.visible = true
	edit.text = prefix
	_hist_i = history.size()
	_draft = prefix
	if edit.is_inside_tree():
		edit.grab_focus()
		if edit.has_method("edit"):
			edit.call("edit")
	edit.caret_column = edit.text.length()

func close() -> void:
	if not _open:
		return
	_open = false
	edit.text = ""
	edit.visible = false
	if edit.has_focus():
		edit.release_focus()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade = FADE_DELAY
	closed.emit()

func is_open() -> bool:
	return _open

func print_line(text: String, error: bool = false) -> void:
	for part in text.split("\n"):
		lines.append([part, error])
	while lines.size() > MAX_LINES:
		lines.pop_front()
	_rebuild_log()
	if not _open:
		_fade = FADE_DELAY
		box.visible = true
		box.modulate.a = 1.0

## Runs a line as if typed and Enter pressed: history, parse, reply, emit, close.
func submit(text: String) -> void:
	var line := text.strip_edges()
	if line != "":
		if history.is_empty() or String(history[-1]) != line:
			history.append(line)
			while history.size() > HISTORY_MAX:
				history.pop_front()
		var r := parse(line, _tick(), seed_value, _is_host(), _sim())
		if String(r.reply) != "":
			print_line(String(r.reply), bool(r.error))
		if r.cmd is Dictionary:
			command.emit(r.cmd)
	close()

## Up arrow: the previous history line (stays on the oldest). Returns the new text.
func history_prev() -> String:
	if history.is_empty():
		return edit.text
	if _hist_i >= history.size():
		_draft = edit.text
	_hist_i = maxi(0, _hist_i - 1)
	_set_text(String(history[_hist_i]))
	return edit.text

## Down arrow: the next history line; past the newest gives back what was being typed.
func history_next() -> String:
	if _hist_i >= history.size():
		return edit.text
	_hist_i += 1
	_set_text(_draft if _hist_i >= history.size() else String(history[_hist_i]))
	return edit.text

func tab_complete() -> String:
	_set_text(complete(edit.text, _sim()))
	return edit.text

# --- Parsing -----------------------------------------------------------------------------------

## line -> {"cmd": Dictionary or null, "reply": String, "error": bool}. The leading "/" is optional and
## command words are case-insensitive; numbers become ints, words lowercase Strings.
## `host` false = a multiplayer client: cheats are refused (seed and help still answer). Single player passes true.
## polish2: a cheat's reply is written before the sim runs it, so it never claims a result the sim may not reach
## ("Asked to give 7 iron", "Teleporting to x, y"); the sim's own event line says what really happened.
static func parse(line: String, tick: int, seed: int, host := true, sim = null) -> Dictionary:
	var s := line.strip_edges()
	if s.begins_with("/"):
		s = s.substr(1).strip_edges()
	var w := s.split(" ", false)
	if w.is_empty():
		return _err("Type a command. Try /help")
	var name := String(w[0]).to_lower()
	if not host and COMMANDS.has(name) and not OPEN_TO_ALL.has(name):
		return _err(HOST_ONLY)
	var a: Array = []
	for i in range(1, w.size()):
		a.append(String(w[i]))
	match name:
		"time":
			if a.is_empty() and sim != null and sim.sun_on:   # lane sun-l6: the clock card's own words, where my hero stands
				var hx: int = Contract.hero_tile(sim).x
				return {"cmd": null, "reply": "Local time here: %s, %s" % [SurvivalHud.clock_at(sim, hx), SurvivalHud.part_at(sim.local_time_at(hx))], "error": false}
			if a.size() != 2 or a[0].to_lower() != "set":
				return _usage(name, sim)
			var v: String = a[1].to_lower()
			if v == "day" or v == "night":
				return _ok(Contract.cheat(tick, "time_set", [v]), "Time set to %s" % v)
			if v.is_valid_int() and v.to_int() >= 0:
				return _ok(Contract.cheat(tick, "time_set", [v.to_int()]), "Setting the time to %d" % v.to_int())   # polish2: the sim wraps it to the day and says so
			return _usage(name, sim)
		"weather":
			if a.size() == 1 and a[0].to_lower() == "on":     # lane sun-l6: one way, like "/sun on"; the sim replies when it runs
				return _ok(Contract.cheat(tick, "weather", ["on"]), "Asking for live weather")
			if sim != null and sim.weather_on:
				var n: int = a[1].to_int() if a.size() == 2 and String(a[1]).is_valid_int() else 0
				if a.is_empty() or a.size() > 2 or not WX_KINDS.has(a[0].to_lower()) or (a.size() == 2 and (n < 1 or n > Defs.CHEAT_STORM_MAX_S)):
					return _usage(name, sim)
				var k: String = a[0].to_lower()
				return _ok(Contract.cheat(tick, "weather", [k, n] if n > 0 else [k]), "Weather here set to %s%s" % [k, " for %d s" % n if n > 0 else ""])
			if a.size() != 1 or not ["clear", "storm"].has(a[0].to_lower()):
				return _usage(name)
			var v: String = a[0].to_lower()
			return _ok(Contract.cheat(tick, "weather", [v]), "Weather set to %s" % v)
		"give":
			# "cut stone" may arrive as two words: join them when that names a resource.
			if a.size() >= 2 and not a[0].is_valid_int() and Defs.res_index(a[0] + " " + a[1]) >= 0:
				a = [a[0] + " " + a[1]] + a.slice(2)
			if a.size() < 1 or a.size() > 2:
				return _usage(name)
			var r := Defs.res_index(String(a[0]))
			if r < 0:
				return _err("Unknown resource '%s'. Try %s" % [a[0], ", ".join(Defs.RES_IDS)])
			var n := 1
			if a.size() == 2:
				if not _int_in(a[1], 1, 9999):
					return _usage(name)
				n = a[1].to_int()
			var res: String = Defs.RES_IDS[r]
			return _ok(Contract.cheat(tick, "give", [res, n]), "Asked to give %d %s" % [n, Defs.RES_NAMES[r]])   # polish2: the sim says what fit ("Gave 7 iron.")
		"tp":
			if a.size() != 2 or not a[0].is_valid_int() or not a[1].is_valid_int():
				return _usage(name)
			var x: int = a[0].to_int()
			var y: int = a[1].to_int()
			return _ok(Contract.cheat(tick, "tp", [x, y]), "Teleporting to %d, %d" % [x, y])   # polish2: the sim lands on the nearest free tile and says where
		"spawn":
			if a.size() < 1 or a.size() > 2:
				return _usage(name)
			var kind: String = a[0].to_lower()
			if not creature_kinds().has(kind):
				return _err("Unknown creature '%s'. Use %s" % [a[0], "|".join(creature_kinds())])
			var n := 1
			if a.size() == 2:
				if not _int_in(a[1], 1, 20):
					return _usage(name)
				n = a[1].to_int()
			return _ok(Contract.cheat(tick, "spawn", [kind, n]), "Asked to spawn %d %s" % [n, kind])   # polish2: the sim says how many found room
		"difficulty":
			if a.size() != 1 or not difficulty_names().has(a[0].to_lower()):
				return _usage(name)
			var v: String = a[0].to_lower()
			return _ok(Contract.cheat(tick, "difficulty", [v]), "Difficulty set to %s" % v)
		"speed":
			if a.size() != 1 or not _int_in(a[0], 1, 3):
				return _usage(name)
			var n: int = a[0].to_int()
			return _ok(Contract.cheat(tick, "speed", [n]), "Speed set to %dx" % n)
		"sandbox", "instant":                  # lane sandbox: through the sim command queue like every cheat
			if a.size() != 1 or not ["on", "off"].has(a[0].to_lower()):
				return _usage(name)
			var v: String = a[0].to_lower()
			return _ok(Contract.cheat(tick, name, [v]), "Turning %s %s" % ["sandbox" if name == "sandbox" else "instant build", v])   # polish2: the sim may refuse (instant needs sandbox)
		"unlockall", "charter":
			if not a.is_empty():
				return _usage(name)
			return _ok(Contract.cheat(tick, name, []), "Unlocking everything" if name == "unlockall" else "Chartering the town")
		"gift":                               # lane sbx-cit: the sim refuses it outside a sandbox citizens world
			if a.size() >= 2 and not a[0].is_valid_int() and Defs.res_index(a[0] + " " + a[1]) >= 0:
				a = [a[0] + " " + a[1]] + a.slice(2)
			if a.size() < 1 or a.size() > 2:
				return _usage(name)
			var r := Defs.res_index(String(a[0]))
			if r < 0:
				return _err("Unknown resource '%s'. Try %s" % [a[0], ", ".join(Defs.RES_IDS)])
			if a.size() == 2 and not _int_in(a[1], 1, 99999):
				return _usage(name)
			var n: int = String(a[1]).to_int() if a.size() == 2 else 100
			return _ok(Contract.cheat(tick, "gift", [Defs.RES_IDS[r], n]), "Gifting %d %s to the families" % [n, Defs.RES_NAMES[r]])
		"law":                                # lane cit-sbx: the sim validates the value (gov.gd) and replies
			if a.is_empty() or not DefsCit.LAW_NAMES.has(a[0].to_lower()):
				return _err(("Unknown law '%s'. Laws: %s" % [a[0], ", ".join(DefsCit.LAW_NAMES)]) if not a.is_empty()
					else "Usage: /law <name> <value>. Laws: %s" % ", ".join(DefsCit.LAW_NAMES))
			if a.size() != 2:
				return _err("Usage: /law %s <value>" % a[0].to_lower())
			return _ok(Contract.cheat(tick, "law", [a[0].to_lower(), a[1].to_lower()]), "Setting %s to %s" % [a[0].to_lower(), a[1].to_lower()])
		"citizens":
			if a.size() != 1 or not ["on", "off"].has(a[0].to_lower()):
				return _usage(name)
			return _ok(Contract.cheat(tick, name, [a[0].to_lower()]), "Citizens %s for new worlds" % a[0].to_lower())
		"jobs":                               # lane v021-J2: a saved setting (main keeps it out of the sim)
			if a.size() != 1 or not ["on", "off"].has(a[0].to_lower()):
				return _usage(name)
			return _ok(Contract.cheat(tick, name, [a[0].to_lower()]), "Wage jobs %s for new worlds" % a[0].to_lower())
		"sun":                                # lane sun-a: one way, so only "on"; the sim replies when it runs (host only in MP)
			if a.size() != 1 or a[0].to_lower() != "on":
				return _usage(name)
			return _ok(Contract.cheat(tick, "sun", ["on"]), "Asking for the real sun")
		"seed":
			if not a.is_empty():
				return _usage(name)
			return {"cmd": null, "reply": "Seed: %d" % seed, "error": false}
		"help":
			return {"cmd": null, "reply": help_text(sim), "error": false}
	return _err("Unknown command '%s'. Try /help" % String(w[0]))

static func help_text(sim = null) -> String:
	var parts: Array = []
	for c in COMMANDS:
		parts.append(usage_of(c, sim))
	return "Commands: " + ", ".join(parts)

static func creature_kinds() -> Array:
	var out: Array = []
	for k in Defs.Creature.keys():
		out.append(String(k).to_lower())
	return out

static func difficulty_names() -> Array:
	var out: Array = []
	for d in Defs.DIFFICULTY_NAMES:
		out.append(String(d).to_lower())
	return out

## Tab completion. The command word first ("/we" -> "/weather "); after it, the argument words of
## time/weather/give/spawn/difficulty. Ambiguous -> the longest common prefix; no match -> unchanged.
static func complete(text: String, sim = null) -> String:
	var slash := text.begins_with("/")
	var body := text.substr(1) if slash else text
	var w := body.split(" ", true)
	var options: Array = []
	if w.size() <= 1:
		options = COMMANDS
	else:
		var cmd := String(w[0]).to_lower()
		var pos := w.size() - 2            # index of the argument being typed
		match cmd:
			"time": options = ["set"] if pos == 0 else (["day", "night"] if pos == 1 else [])
			"weather": options = (WX_KINDS if sim != null and sim.weather_on else ["clear", "storm"]) if pos == 0 else []
			"give": options = Defs.RES_IDS if pos == 0 else []
			"spawn": options = creature_kinds() if pos == 0 else []
			"difficulty": options = difficulty_names() if pos == 0 else []
			"sandbox", "instant", "citizens", "jobs": options = ["on", "off"] if pos == 0 else []
			"gift": options = Defs.RES_IDS if pos == 0 else []
			"law": options = DefsCit.LAW_NAMES if pos == 0 else []
	var word := String(w[w.size() - 1]).to_lower()
	var hits: Array = []
	for o in options:
		if String(o).begins_with(word):
			hits.append(String(o))
	if hits.is_empty():
		return text
	var head := ("/" if slash else "") + " ".join(w.slice(0, w.size() - 1))
	if w.size() > 1:
		head += " "
	if hits.size() == 1:
		return head + String(hits[0]) + " "
	var p := _common_prefix(hits)
	return head + p if p.length() > word.length() else text

static func _common_prefix(words: Array) -> String:
	var p := String(words[0])
	for x in words:
		var s := String(x)
		while not s.begins_with(p):
			p = p.substr(0, p.length() - 1)
	return p

static func _int_in(s: String, lo: int, hi: int) -> bool:
	return s.is_valid_int() and s.to_int() >= lo and s.to_int() <= hi

static func _ok(cmd: Dictionary, reply: String) -> Dictionary:
	return {"cmd": cmd, "reply": reply, "error": false}

static func _err(reply: String) -> Dictionary:
	return {"cmd": null, "reply": reply, "error": true}

static func _usage(name: String, sim = null) -> Dictionary:
	return _err("Usage: " + usage_of(name, sim))

static func usage_of(name: String, sim = null) -> String:
	if name == "time" and sim != null and sim.sun_on:
		return TIME_SUN
	if name == "weather" and sim != null and sim.weather_on:
		return "/weather %s [seconds 1-%d]" % ["|".join(WX_KINDS), Defs.CHEAT_STORM_MAX_S]
	return String(USAGE[name])

# --- Internals ---------------------------------------------------------------------------------

## Main's sim (null without one): the replies that depend on this world's sun and weather read it.
func _sim():
	var p := get_parent()
	return p.sim if p != null and "sim" in p else null

func _tick() -> int:
	# main enqueues at the current sim tick; the console doesn't hold the sim, so main may restamp.
	var p := get_parent()
	if p != null and "sim" in p and p.sim != null:
		return int(p.sim.tick)
	return 0

## False only for a multiplayer client (single player and the host may cheat). Reads the bound session through
## Contract, else main's `net` (the same lookup as the Players panel).
func _is_host() -> bool:
	var s = PlayersPanel.live_session(self)
	return s == null or String(s.get("role")) != "client"

func _set_text(s: String) -> void:
	edit.text = s
	edit.caret_column = s.length()

func _on_edit_input(ev: InputEvent) -> void:
	var k := ev as InputEventKey
	if k == null or not k.pressed:
		return
	if Engine.get_process_frames() == _open_frame and not k.echo:
		# The key that opened the console (T or /) must not also type itself.
		edit.accept_event()
		return
	match k.keycode:
		KEY_TAB:
			tab_complete()
			edit.accept_event()
		KEY_UP:
			history_prev()
			edit.accept_event()
		KEY_DOWN:
			history_next()
			edit.accept_event()
		KEY_ESCAPE:
			edit.accept_event()
			close()

func _rebuild_log() -> void:
	for c in _log.get_children():
		_log.remove_child(c)
		c.queue_free()
	for l in lines:
		var lab := Label.new()
		lab.text = String(l[0])
		lab.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lab.custom_minimum_size = Vector2(560, 0)
		lab.add_theme_font_size_override("font_size", 16)
		lab.add_theme_color_override("font_color", ERROR_COLOR if bool(l[1]) else INFO_COLOR)
		lab.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_log.add_child(lab)

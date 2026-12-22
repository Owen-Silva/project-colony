extends HBoxContainer
## Lane sun-l6: the weather chip on the clock card (ui/survival_hud.gd), only in a world with weather_on: a kind icon and
## one line, "Rain in 40 s, from the west" / "Snow, 25 s left"; hover for its level, the season and what it does at
## your difficulty. View only. Every number and rule comes from the sim (sim/weather.gd helpers, or its balance
## table sim/weather_defs.gd where a rule has no helper), so a balance change can't leave this text wrong.
## Seconds are real ones at the current game speed (90 ticks = 3 s at 1x, 1 s at 3x).

const Defs = preload("res://sim/defs.gd")
const Weather = preload("res://sim/weather.gd")
const WD = preload("res://sim/weather_defs.gd")
const GameTheme = preload("res://ui/game_theme.gd")

const NONE := 0
const COMING := 1
const HERE := 2
const LONG := -1                 # `ticks` of weather that stays longer than the warn window
const LEVEL_NAMES := ["", "light", "heavy", "severe"]   # by Weather level
const ALERT := Color(0.66, 0.12, 0.08)                  # the clock card's warning red: a storm

var icon: Control
var label: Label
var state := {"mode": NONE}
var _kind := 0
var _left_key := Vector4i(-1, -1, -1, -1)   # (table tick, cell column, cell row, kind) of _left_end
var _left_end := 0               # the tick that weather ends here (LONG: past the window)
var _tab_t := -1
var _tip_key := Vector4i(-1, -1, -1, -1)

func _init() -> void:
	name = "WeatherChip"
	mouse_filter = Control.MOUSE_FILTER_PASS     # hover = the tooltip; clicks still go through the card
	visible = false
	GameTheme.set_sep(self, 3)
	icon = Control.new()
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	GameTheme.set_min(icon, Vector2(ICON_PX, ICON_PX + 1))   # leave a pixel below like the text
	icon.draw.connect(_draw_icon)
	add_child(icon)
	label = Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(label)

# --- What the sky does at a tile (pure reads) --------------------------------------------------------------------------

## {"mode": NONE | COMING | HERE, "kind", "level", "b" (the env byte), "ticks" (to its arrival / its end, LONG),
## "storm": a storm (Weather.stormy)}. Weather that is here wins over weather on its way, except that a storm on its way
## is shown over milder weather already here.
static func look(sim, x: int, y: int) -> Dictionary:
	if not Weather.on(sim):
		return {"mode": NONE}
	var b := Weather.cell_at(sim, x, y)
	var here := (b & 7) != Weather.CLEAR
	var inc := Weather.incoming(sim, x, y, here)
	if inc.x > 0 and not (here and Weather.stormy(b)):
		var ib := inc.y | (inc.z << 3) | (inc.w << 5)
		return {"mode": COMING, "kind": inc.y, "level": inc.z, "b": ib, "ticks": inc.x, "storm": Weather.stormy(ib)}
	if here:
		return {"mode": HERE, "kind": b & 7, "level": (b >> 3) & 3, "b": b, "ticks": LONG, "storm": Weather.stormy(b)}
	return {"mode": NONE}

## The tick this kind of weather stops covering the tile's cell, or LONG if it is still there WD.WARN after the table's
## tick. Same steps and the same cell test as the sim's own eta (Weather.incoming), run on the systems alive now
## (Weather.live). A system not born yet is unknown, so the time can grow, never lie about what is in the sky.
static func ends_at(sim, x: int, y: int, kind: int) -> int:
	var a := Weather.table_tick(sim)
	var v := Weather.live(sim)
	var ci := posmod(x, Defs.WORLD_W) >> WD.TAB_CELL_SHIFT
	var cj := clampi(y, 0, Defs.WORLD_H - 1) >> WD.TAB_CELL_SHIFT
	var till := 0                    # covered up to (not including) this many ticks after `a`
	var moved := true
	while moved and till <= WD.WARN:   # another system of the kind may take over where one ends
		moved = false
		var o := 0
		while o < v.size():
			if v[o + Weather.V_KIND] == kind:
				var t := till
				while t <= WD.WARN and _covers(v, o, a + t, t, ci, cj):
					t += WD.ETA_STEP
				if t > till:
					till = t
					moved = true
			o += Weather.V_N
	return LONG if till > WD.WARN else a + till

static func _covers(v: PackedInt32Array, o: int, at: int, dt: int, ci: int, cj: int) -> bool:
	if v[o + Weather.V_DIE] <= at:
		return false
	var cx := posmod(v[o + Weather.V_X] + v[o + Weather.V_VX] * dt, Defs.WORLD_W_SUB) >> 8
	var cy := clampi(v[o + Weather.V_Y] + v[o + Weather.V_VY] * dt, 0, Defs.WORLD_H_SUB - 1) >> 8
	return Weather._touches(cx, cy, v[o + Weather.V_R], ci, cj)

# --- Words -------------------------------------------------------------------------------------------------------------

## Whole real seconds for `ticks` at game speed `speed` (1..3), rounded up: never 0 before it happens.
static func secs(ticks: int, speed: int) -> int:
	return ceili(float(ticks) / float(Defs.TICK_RATE * maxi(1, speed)))

## The side the weather comes from (the env byte's direction is where it moves to).
static func from_word(b: int) -> String:
	return Weather.DIR_NAMES[(((b >> 5) & 7) + 4) & 7]

## "Rain", "Snow"... and "Storm" for a storm of rain (the word the old warning and "/weather storm" use).
static func kind_word(st: Dictionary) -> String:
	if int(st.kind) == Weather.RAIN and bool(st.get("storm", false)):
		return "Storm"
	return String(WD.KIND_NAMES[int(st.kind)]).capitalize()

## The chip's one line ("" = nothing to say).
static func line(st: Dictionary, speed: int) -> String:
	match int(st.mode):
		COMING:
			return "%s in %d s, from the %s" % [kind_word(st), secs(int(st.ticks), speed), from_word(int(st.b))]
		HERE:
			if int(st.ticks) == LONG:
				return "%s, over %d s left" % [kind_word(st), secs(WD.WARN, speed)]
			return "%s, %d s left" % [kind_word(st), secs(int(st.ticks), speed)]
	return ""

## A colony as the sim's colony helpers read it, with other weather overhead: "what would they answer under b".
class Under:
	extends RefCounted
	var wx_on := true
	var wx_cell := 0
	var wx_season := 0
	var difficulty := 0
	var drought_days := 0
	var rain_s := 0
	var storm_now := false

static func under(sim, c, b: int) -> Under:
	var u := Under.new()
	u.wx_cell = b
	u.wx_season = Weather.season(sim, int(c.home.y))
	u.difficulty = int(c.difficulty)
	u.drought_days = int(c.drought_days)
	u.rain_s = int(c.rain_s)
	u.storm_now = Weather.stormy(b)
	return u

## What weather b does at the colony's difficulty, one short line each (empty: nothing).
static func effects(sim, c, b: int) -> PackedStringArray:
	var out := PackedStringArray()
	var d := int(c.difficulty)
	var u := under(sim, c, b)
	var k := b & 7
	var storm := Weather.stormy(b)
	var move := Weather.move_pct_b(b)
	if move != 100:
		out.append("Everyone walks at %d%% speed" % move)
	var bolt := Weather.bolt_pct(u)
	if bolt > 0:
		out.append("Lightning can start fires" + (" (%d%% odds, drought)" % bolt if bolt != 100 else ""))
	if storm and WD.SHELTER[d]:
		out.append("Colonists take shelter")
	if storm and int(Defs.STORM_DMG[d]) > 0:
		out.append("Hurts you outside shelter")
	if k == Weather.SNOW and WD.SNOW_COLD[d]:
		out.append("As cold as the night")
	var sight := Weather.sight_pct_b(b, d)
	if sight != 100:
		out.append("Soldiers see %d%% as far" % sight)
	var miss := Weather.hit_bp_b(b, d)
	if miss > 0:
		out.append("Shots miss %d%% more" % (miss / 100))
	var wind := Weather.wind_pct(sim, u)
	if wind != 100:
		out.append("Wind power at %d%%" % wind)
	var spread := Weather.spread_pct(u)
	if spread != 100:
		out.append("Fire spreads downwind at %d%%" % spread)
	if k == Weather.HEAT and int(c.drought_days) < WD.DROUGHT_ONSET_DAYS:
		var now := Weather.crop_pct(u)
		u.drought_days = WD.DROUGHT_ONSET_DAYS
		if Weather.crop_pct(u) != now:
			out.append("If it stays: drought, crops at %d%%" % Weather.crop_pct(u))
	return out

## The hover text: level and kind, the season here, the effects at your difficulty, then the drought if there is one.
static func tip(sim, c, st: Dictionary, y: int) -> String:
	if int(st.mode) == NONE:
		return ""
	var l := PackedStringArray()
	l.append(_first_up(("%s %s" % [LEVEL_NAMES[int(st.level)], WD.KIND_NAMES[int(st.kind)]]).strip_edges()))
	l.append("Season: " + String(WD.SEASON_NAMES[Weather.season(sim, y)]))
	var e := effects(sim, c, int(st.b))
	var dn := String(Defs.DIFFICULTY_NAMES[int(c.difficulty)])
	if e.is_empty():
		l.append("On %s: no effect" % dn)
	else:
		l.append("On %s:" % dn)
		for s in e:
			l.append("- " + s)
	var dr := drought_line(c)
	if dr != "":
		l.append(dr)
	return "\n".join(l)

static func _first_up(s: String) -> String:
	return s.left(1).to_upper() + s.substr(1)

## "Drought, day 2: crops at 80%" while colony c is in a drought; "" otherwise (and always with the weather off).
static func drought_line(c) -> String:
	if c == null or not c.wx_on or int(c.drought_days) < WD.DROUGHT_ONSET_DAYS:
		return ""
	return "Drought, day %d: crops at %d%%" % [int(c.drought_days), Weather.crop_pct(c)]

# --- The control -------------------------------------------------------------------------------------------------------

## Shows the weather at the tile (my hero's). Labels are touched only when what they say changes.
func refresh(sim, c, tile: Vector2i) -> void:
	if not Weather.on(sim):
		if visible:
			visible = false
			state = {"mode": NONE}
		return
	var st := look(sim, tile.x, tile.y)
	var tab := Weather.table_tick(sim)
	if int(st.mode) == NONE and int(state.mode) == COMING and tab == _tab_t and Weather.incoming(sim, tile.x, tile.y).x == 0:
		return                       # it arrives with the next table (under a second): keep the last line till then
	_tab_t = tab
	if int(st.mode) == HERE:
		var key := Vector4i(tab, posmod(tile.x, Defs.WORLD_W) >> WD.TAB_CELL_SHIFT, tile.y >> WD.TAB_CELL_SHIFT, int(st.kind))
		if key != _left_key:
			_left_key = key
			_left_end = ends_at(sim, tile.x, tile.y, int(st.kind))
		if _left_end != LONG:
			st.ticks = maxi(1, _left_end - int(sim.tick))
	state = st
	var t := line(st, int(sim.speed))
	if visible != (t != ""):
		visible = t != ""
	if t == "":
		return
	if label.text != t:
		label.text = t
	if _kind != int(st.kind):
		_kind = int(st.kind)
		icon.queue_redraw()
	var red: bool = st.storm
	if red != label.has_theme_color_override("font_color"):
		if red:
			label.add_theme_color_override("font_color", ALERT)
		else:
			label.remove_theme_color_override("font_color")
	var tk := Vector4i(tab, int(st.b), int(c.drought_days), int(c.difficulty))   # what the hover text reads: once a second at most
	if tk != _tip_key or tooltip_text == "":
		_tip_key = tk
		var tt := tip(sim, c, st, tile.y)
		if tooltip_text != tt:
			tooltip_text = tt

## A storm is here or on its way (the clock's orange outline).
func storm() -> bool:
	return visible and bool(state.get("storm", false))

## The width of the longest line the chip can ever show, icon included: the card keeps it while the weather is on, so
## nothing moves as the seconds count down or the wind turns.
func reserve_width() -> float:
	var f := label.get_theme_font(&"font")
	if f == null:
		return 0.0
	var fs := label.get_theme_font_size(&"font_size")
	var w := 0.0
	var wide := int("8".repeat(str(secs(WD.WARN, 1)).length())) * Defs.TICK_RATE   # as many digits as the longest wait, all 8s
	for k in range(1, WD.KIND_NAMES.size() + 1):                 # one past the end: a storm
		var st := {"mode": COMING, "kind": k, "ticks": wide, "storm": false}
		if k == WD.KIND_NAMES.size():
			st.kind = Weather.RAIN
			st.storm = true
		for dir in Weather.DIR_NAMES.size():
			st.b = dir << 5
			w = maxf(w, f.get_string_size(line(st, 1), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
		st.mode = HERE
		w = maxf(w, f.get_string_size(line(st, 1).replace(", ", ", over "), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	return ceilf(w) + GameTheme.px(ICON_PX + 3)

# --- Icons -------------------------------------------------------------------------------------------------------------

const ICON_PX := 11
## One letter per art pixel: k ink, c cloud, b water, w snow, y sun, s sand.
const ICONS := {
	Weather.RAIN: ["...kkkk....", "..kcccckk..", ".kcccccccck", "kccccccccck", ".kkkkkkkkk.", "...........", ".b..b..b...", "b..b..b....", "...........", "..b..b..b..", ".b..b..b..."],
	Weather.SNOW: ["...kkkk....", "..kcccckk..", ".kcccccccck", "kccccccccck", ".kkkkkkkkk.", "...........", ".k...k...k.", "kwk.kwk.kwk", ".k...k...k.", "...k...k...", "..kwk.kwk.."],
	Weather.FOG: ["...........", "..kkkkkk...", "...........", "kkkkkkkkk..", "...........", "..kkkkkkkkk", "...........", "kkkkkkkk...", "...........", "...kkkkkk..", "..........."],
	Weather.GALE: ["......kk...", ".....k..k..", "........k..", "kkkkkkkk...", "...........", "kkkkkkkkkk.", "..........k", ".......k..k", "kkkkk...kk.", ".....k.....", "...kk......"],
	Weather.HEAT: [".....k.....", ".k...k...k.", "..k.....k..", "....kkk....", "...kyyyk...", "kk.kyyyk.kk", "...kyyyk...", "....kkk....", "..k.....k..", ".k...k...k.", ".....k....."],
	Weather.SAND: ["......kk...", ".....k..k..", "........k..", "kkkkkkkk...", "..s..s..s..", "s..s..s..s.", "kkkkkkkk...", "........k..", ".s.s.k..k..", "s.s...kk...", "..s.s......"],
}

static func _ink(ch: String) -> Color:
	match ch:
		"c": return Color(0.80, 0.84, 0.90)
		"b": return Color(0.16, 0.38, 0.72)
		"w": return Color(1, 1, 1)
		"y": return Color(1.0, 0.78, 0.20)
		"s": return Color(0.72, 0.48, 0.16)
	return GameTheme.INK

func _draw_icon() -> void:
	if not ICONS.has(_kind):
		return
	var k := GameTheme.px(1)
	var rows: Array = ICONS[_kind]
	for y in rows.size():
		var r := String(rows[y])
		for x in r.length():
			if r[x] != ".":
				icon.draw_rect(Rect2(x * k, y * k, k, k), _ink(r[x]))

extends VBoxContainer
## v0.2.4 LV-D: the building panel's levels section (research/building-levels.md 3.2-3.6, 3.11; Owen's 9 defaults:
## no downgrade button, a building keeps working while it upgrades). Lives inside ui/colony_hud.gd's panel.
##   public, can go up:   "Level 2 of 7" + what the next level gives + its goods and work + "What it needs" (one line), then
##                        [Upgrade to level 3]; greyed with the sim's own reason (Levels.can_upgrade) as a red line
##   private (a family):  who decides, how good the spot is for the next level and what holds it back
##   upgrading:           goods delivered / needed, work done in %, [Cancel upgrade] (public upgrades only)
##   top level:           "Top level" and nothing to press
## Every number comes from sim/levels.gd (the same functions the sim runs), so the panel says what the sim does.
## Commands go out through `command` (Commands.upgrade / upgrade_cancel), the same lockstep path as every panel button.
## The level badge ("L2", a chip at the start of the panel's title row, `badge`) folds and unfolds the section. Homes
## and storage start unfolded; every other family (works, farms, mines, power...) starts folded because those panels
## are already full at 1280x720 (recipe, workers, automation). The choice holds per family while the game runs. Folded during an upgrade
## the badge reads "L1 40%".
## Hidden for kinds without levels and for construction sites. Wiring: levels = LevelsPanel.new(); vbox.add_child;
## levels.command.connect(...); levels.show_building(sim, id) on open; levels.refresh(sim) while open.

signal command(cmd: Dictionary)
signal paint_district(id: int)      # lane tower2: "Paint a tower district" was pressed on this building (main shuts the panel and picks the tool)

const GameTheme = preload("res://ui/game_theme.gd")
const Contract = preload("res://ui/contract.gd")
const OwnershipView = preload("res://game/ownership_view.gd")
const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Growth = preload("res://sim/levels_growth.gd")
const Commands = preload("res://sim/commands.gd")
const DistrictLayer = preload("res://game/district_layer.gd")

const WRAP := 150                    # art px: the building panel's wrap width
const PENDING_TICKS := 45            # "Starting..." at most this long (commands land at the next tick boundary)
const WHY_RED := Color(0.62, 0.12, 0.08)   # dark red: reads on the parchment panel

## Desirability blocks (levels_growth._block) in plain words.
const BLOCK_WORDS := {
	"locked": "the next level is not researched yet",
	"burning": "it is on fire",
	"abandoned": "nobody lives or works there",
	"no_district": Levels.NO_DISTRICT,
	"no_road": "it needs a road next to it",
	"no_power": "it needs full power",
}

## What holds back the next level, in words: "" = nothing. Services are named ("it needs a clinic nearby").
static func held_text(c, b: Dictionary, d: Dictionary) -> String:
	var block := String(d.get("block", ""))
	if block == "few_services":
		return "it " + Growth.services_text(Growth.services_missing(c, b), Levels.lv(b) + 1)
	if block == "beds_ahead":
		var bl := Growth.beds_look(c, b, Levels.lv(b) + 1)
		return "level %d adds beds for %s people; a city of %s takes %s at a time" % [Levels.lv(b) + 1, _thousands(int(bl.add)),
			_thousands(int(bl.people)), _thousands(int(bl.allow))]
	if block == "low_power" or block == "no_power":
		var look := Growth.power_look(c, b, Levels.lv(b) + 1)
		if not bool(look.grid):
			return "no power pole reaches it"
		if block == "low_power":
			return "it needs %d more power, its grid has %d to spare" % [int(look.add), maxi(0, int(look.spare))]
	return String(BLOCK_WORDS.get(block, block))

## What a company sells, in the words of "the town has enough ..." (the services' own names do not fit there).
const SELLS := {"shelter": "homes", "constr": "building work", "retail": "shops", "leisure": "taverns"}

## Lane firm-grow: why the company in b does not grow now and what would help, by the rule that refuses it
## (sim/econ/entry.gd why_not). "" = nothing holds it back.
static func company_wait(c, b: Dictionary, d: Dictionary) -> String:
	var econ = c.get("econ")
	var fid: int = Growth.company_of(econ, b)
	if fid < 0:
		return ""
	var kind := String(b.kind)
	var g: int = econ.firms.out_good(fid)      # the company's own good: a mine's kind does not say which ore it digs
	var gid: String = Growth.DE.GOOD_IDS[g] if g >= 0 else ""
	var good: String = SELLS.get(gid, String(Growth.DE.GOOD_NAMES[g]).to_lower() if g >= 0 else "what it makes")
	var homes := gid == "shelter"
	# (no "a shortage would help" under a line that says it is short of it already)
	var short: bool = d.get("parts", []).any(func(p): return String(p[0]) == "short_output")
	var earn := "" if homes else " " + Growth.help_text(Growth.HELP_SUBSIDY if short else Growth.HELP_SHORTAGE | Growth.HELP_SUBSIDY, good)
	var sells := "" if homes or short else " " + Growth.help_text(Growth.HELP_SHORTAGE, good)   # an owner plans on the price alone
	match String(econ.entry.why_not(econ, fid, c)):
		"young":
			return "it is new. A company waits a few days before it grows"
		"unused":
			return "it is not busy enough. It uses %d%% of what it could make and needs %d%%" % [
				int(econ.firms.util_ema[fid]) / 100, econ.entry.EXP_UTIL_BP / 100]
		"no_profit":
			return "it makes no profit" + ("." + earn if earn != "" else "")
		"no_demand":
			return "the town has enough homes for the people here" if homes else "the town has enough %s" % good + ("." + sells if sells != "" else "")
		"low_return":
			return "a bigger building would not earn enough" + ("." + sells if sells != "" else "")
		"beds_free":
			return "it still has free beds. It grows when every bed is taken"
		"no_money":
			return "it does not have the money, and the bank will not lend it enough"
		"low_land_value":
			var hp := Growth.help_text(Growth.help_mask(kind, d.parts), good)
			return "its land value is too low." + ((" " + hp) if hp != "" else "")
		"no_room":
			return "there is no room around it for a bigger building"
	return ""

## 12345 -> "12,345".
static func _thousands(n: int) -> String:
	var t := str(absi(n))
	var i := t.length() - 3
	while i > 0:
		t = t.insert(i, ",")
		i -= 3
	return "-" + t if n < 0 else t

var building_id := -1
var badge: Button                    # the title row's "L2" chip: colony_hud puts it in its title row
var unfold := {}                     # family -> bool, set by pressing the badge
var head: Label
var info: Label
var why: Label
var warn: Label                      # the step may start, but the grid cannot carry it yet (the button stays on)
var paint_btn: Button                # lane tower2: under "Held back: ... tower district"
var up_btn: Button
var cancel_btn: Button
var acts: VBoxContainer               # why, warn and the two buttons: colony_hud puts it below its scrolling middle part
var _sent_until := -1
var _sim

func _init() -> void:
	name = "LevelsPanel"
	GameTheme.set_sep(self, 2)
	head = _label("")
	head.name = "LevelHead"
	head.theme_type_variation = &"PanelTitle"
	head.remove_theme_font_size_override(&"font_size")
	GameTheme.set_font(head, 1)
	info = _label("")
	info.name = "LevelInfo"
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_min(info, Vector2(WRAP, 0))
	paint_btn = _button("Paint a tower district")
	paint_btn.name = "LevelPaint"
	paint_btn.tooltip_text = "Opens Command mode with the tower district tool: drag over the ground this building stands on"
	paint_btn.visible = false
	paint_btn.pressed.connect(func(): paint_district.emit(building_id))
	acts = VBoxContainer.new()
	acts.name = "LevelActs"
	GameTheme.set_sep(acts, 2)
	add_child(acts)
	why = _label("", acts)
	why.name = "LevelWhy"
	why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	why.add_theme_color_override("font_color", WHY_RED)
	GameTheme.set_min(why, Vector2(WRAP, 0))
	warn = _label("", acts)
	warn.name = "LevelWarn"
	warn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	warn.add_theme_color_override("font_color", WHY_RED)
	GameTheme.set_min(warn, Vector2(WRAP, 0))
	up_btn = _button("Upgrade", acts)
	up_btn.name = "LevelUpgrade"
	up_btn.pressed.connect(press_upgrade)
	cancel_btn = _button("Cancel upgrade", acts)
	cancel_btn.name = "LevelCancel"
	cancel_btn.pressed.connect(press_cancel)
	badge = Button.new()
	badge.name = "LevelBadge"
	badge.focus_mode = Control.FOCUS_NONE
	badge.visible = false
	badge.tooltip_text = "Show or hide the level details"
	badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	GameTheme.set_font(badge, 1)          # smaller than the title: the row keeps its height (s3b: 2 px mattered)
	var chip := StyleBoxFlat.new()       # no top/bottom margin: the chip is no taller than the title it sits by
	chip.bg_color = Color(0.36, 0.25, 0.13)
	chip.set_corner_radius_all(int(GameTheme.px(1)))
	chip.content_margin_left = GameTheme.px(2)
	chip.content_margin_right = GameTheme.px(2)
	var hot: StyleBoxFlat = chip.duplicate()
	hot.bg_color = Color(0.48, 0.34, 0.17)
	for st in ["normal", "focus", "disabled"]:
		badge.add_theme_stylebox_override(st, chip)
	for st in ["hover", "pressed", "hover_pressed"]:
		badge.add_theme_stylebox_override(st, hot)
	for fc in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		badge.add_theme_color_override(fc, Color(0.97, 0.91, 0.76))
	badge.pressed.connect(press_badge)
	visible = false

## Starts unfolded for homes and storage, folded for the rest.
func is_open(kind: String) -> bool:
	var fam := Levels.family(kind)
	return bool(unfold.get(fam, fam == "homes" or fam == "storage"))

func press_badge() -> void:
	if _sim == null:
		return
	var b = Contract.colony(_sim).building(building_id)
	if b == null:
		return
	unfold[Levels.family(String(b.kind))] = not is_open(String(b.kind))
	refresh(_sim)

func _label(text: String, into: Control = self) -> Label:
	var l := Label.new()
	l.text = text
	GameTheme.set_font(l, 1)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	into.add_child(l)
	return l

func _button(text: String, into: Control = self) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = &"GameButton"
	GameTheme.set_font(b, 1)
	into.add_child(b)
	return b

## A fresh open (another building, or the panel reopened): forgets a press still in flight.
func show_building(sim, id: int) -> void:
	building_id = id
	_sent_until = -1
	refresh(sim)

func press_upgrade() -> void:
	if _sim == null or up_btn.disabled:
		return
	var b = Contract.colony(_sim).building(building_id)
	if b == null:
		return
	_sent_until = int(_sim.tick) + PENDING_TICKS
	command.emit(Commands.upgrade(int(_sim.tick), building_id, Levels.lv(b) + 1))
	refresh(_sim)

func press_cancel() -> void:
	if _sim == null or cancel_btn.disabled:
		return
	_sent_until = int(_sim.tick) + PENDING_TICKS
	command.emit(Commands.upgrade_cancel(int(_sim.tick), building_id))
	refresh(_sim)

## Cheap; the building panel calls it 4x a second while open.
func refresh(sim) -> void:
	_sim = sim
	var c = Contract.colony(sim)
	var b = c.building(building_id) if c != null else null
	var on: bool = b != null and bool(b.get("done", false)) and Levels.has_levels(String(b.kind))
	if badge.visible != on:
		badge.visible = on
	var open: bool = on and is_open(String(b.kind))
	if visible != open:
		visible = open
	if not open:
		acts.visible = false
	if not on:
		return
	_put_text(badge, badge_text(b, not open))
	if not open:
		return
	var st := state(c, b)
	var pending: bool = _sent_until >= 0 and int(sim.tick) <= _sent_until
	if pending and String(st.mode) != String(_last_mode):
		pending = false                           # the sim answered: the mode changed (upgrading / back / done)
	if not pending:
		_sent_until = -1
	_last_mode = String(st.mode)
	_put_text(head, String(st.head))
	_put_text(info, "\n".join(st.lines))
	if paint_btn.visible != bool(st.paint):
		paint_btn.visible = bool(st.paint)
	_put_text(why, String(st.why))
	why.visible = String(st.why) != ""
	_put_text(warn, String(st.warn))
	warn.visible = String(st.warn) != ""
	up_btn.visible = String(st.button) != ""
	if up_btn.visible:
		_put_text(up_btn, "Starting..." if pending else String(st.button))
		up_btn.disabled = pending or String(st.why) != ""
	cancel_btn.visible = bool(st.cancel)
	if cancel_btn.visible:
		_put_text(cancel_btn, "Cancelling..." if pending else "Cancel upgrade (goods come back)")
		cancel_btn.disabled = pending
	acts.visible = why.visible or warn.visible or up_btn.visible or cancel_btn.visible

var _last_mode := ""

func _put_text(n, t: String) -> void:
	if n.text != t:
		n.text = t

# --- Text (static, tested headless by tests/test_levels_view.gd) ---------------------------------------------------

## The panel title for a kind with levels: the level's own name ("Brick townhouse" at L3); "" otherwise.
static func level_title(b: Dictionary) -> String:
	var kind := String(b.get("kind", ""))
	if not Levels.has_levels(kind):
		return ""
	return Levels.level_name(kind, Levels.lv(b))

## The title row's level badge, before the name: "L2" ("" for kinds without levels); folded during an upgrade
## "L2 40%" (the work done, as the unfolded section shows it).
static func badge_text(b: Dictionary, folded: bool = false) -> String:
	if not Levels.has_levels(String(b.get("kind", ""))):
		return ""
	var t := "L%d" % Levels.lv(b)
	if folded and b.has("up"):
		t += " %d%%" % work_pct(b)
	return t

## What one level gives, as short "name value" pairs (only the stats this family has). `firm`: a company's building; its
## farm sells by the books (output x2 a level) and its people do not work the fields.
static func stats(kind: String, level: int, firm := false) -> Dictionary:
	var out := {}
	var fam := Levels.family(kind)
	if fam == "homes":
		out["Beds"] = str(Levels.beds(kind, level))
	elif fam == "storage":
		out["Storage"] = str(Levels.store(kind, level))
	else:
		var w := Levels.workers(kind, level)
		if w > 0:
			out["Workers"] = str(w)
		if fam == "farm" and not firm:   # lane farm-levels: what the level's fields or its indoor beds can give
			var indoor := level >= Levels.FARM_INDOOR
			out["Fields"] = "none, it grows indoors" if indoor else "up to %d" % Levels.farm_fields(level)
			var tk: int = Levels.FARM_GROW_TICKS * 100 / int(Levels.FARM_SPEED[level]) if indoor \
				else Defs.CROP_GROW_TICKS * int(Levels.FARM_GROW_PCT[level]) / 100
			out["Ripe in"] = "%d s" % (tk / Defs.TICK_RATE)
			out["Most food a day"] = str(Levels.farm_day(level))
		elif fam != "power" and fam != "wind":
			out["Output"] = "x%d" % Levels.out_mult(kind, level)
	var g := Levels.power_gen(kind, level)
	if g > 0:
		out["Makes power"] = str(g)
	var u := Levels.power_use(kind, level)
	if u > 0:
		out["Uses power"] = str(u)
	return out

## "Beds 12 -> 24" lines from level `at` to `to`: only what changes ("Workers 4 -> 4" says nothing).
static func stat_lines(kind: String, at: int, to: int, firm := false) -> Array:
	var a := stats(kind, at, firm)
	var n := stats(kind, to, firm)
	var out: Array = []
	var keys: Array = n.keys()
	for k in a:
		if not keys.has(k):
			keys.append(k)
	for k in keys:
		if String(a.get(k, "0")) != String(n.get(k, "0")):
			out.append("%s %s -> %s" % [k, String(a.get(k, "0")), String(n.get(k, "0"))])
	return out

static func _have(c, r: int) -> int:
	var cit = c.get("cit") if c != null else null
	if cit != null and cit.has_method("public_stock"):
		return int(cit.public_stock(r))
	return int(c.stock[r]) if c != null and r < c.stock.size() else 0

## "40 bricks (have 12)" for each good of the step.
static func goods_line(c, cost: Array) -> String:
	var parts: Array = []
	for r in mini(cost.size(), Defs.RES_COUNT):
		if int(cost[r]) > 0:
			parts.append("%s (have %d)" % [Contract.amount(int(cost[r]), r), _have(c, r)])
	return "free" if parts.is_empty() else ", ".join(parts)

## "35 more steel, 28 more bricks": what the town is still short of for the step; "" = every good is in storage.
static func missing_line(c, cost: Array) -> String:
	var parts: Array = []
	for r in mini(cost.size(), Defs.RES_COUNT):
		var gap: int = int(cost[r]) - _have(c, r)
		if gap > 0:
			parts.append("%d more %s" % [gap, Defs.RES_NAMES[r]])
	return ", ".join(parts)

## "12/40 bricks" for each good of a step under way.
static func delivered_line(b: Dictionary) -> String:
	var need := Levels.step_cost(String(b.kind), int(b.up))
	var dl: Array = b.get("up_dl", [])
	var parts: Array = []
	for r in mini(need.size(), Defs.RES_COUNT):
		if int(need[r]) > 0:
			parts.append("%d/%d %s" % [int(dl[r]) if r < dl.size() else 0, int(need[r]), Defs.RES_NAMES[r]])
	return ", ".join(parts)

## Work done on the step, 0..100 (up_prog is x100 of step_work).
static func work_pct(b: Dictionary) -> int:
	var w := Levels.step_work(String(b.kind), int(b.up))
	if w <= 0:
		return 100
	return clampi(int(b.get("up_prog", 0)) / w, 0, 100)

## The checklist for the step to `to`: [text, met] rows (research, stage, kind unlocked, room to grow).
static func checklist(c, b: Dictionary, to: int) -> Array:
	var kind := String(b.kind)
	var out: Array = []
	var tech = c.get("tech") if c != null else null
	for g in Levels.gate_techs(kind, to):
		var nm: String = tech.name_of(g) if tech != null else String(g)
		if tech != null and not tech.stage_open(tech.node_stage(g)):
			out.append(["Stage %d open (%s)" % [tech.node_stage(g), stage_word(tech.node_stage(g))], false])
		out.append(["%s researched" % nm, tech != null and tech.unlocked(g)])
	var fk := Levels._family_kind(Levels.family(kind), to)
	if fk != "" and fk != kind and tech != null:
		out.append(["%s unlocked" % String(Defs.bdef(fk).get("name", fk)), bool(tech.kind_unlocked(fk))])
	var s := Levels.size(kind, to)
	if s.x != int(b.w) or s.y != int(b.h):
		out.append(["Room to grow to %dx%d" % [s.x, s.y], Levels.grow_anchor(c, b, to).x >= 0])
	if Levels.needs_district(kind, to):
		out.append([IN_DISTRICT, Levels.in_district(c, int(b.x), int(b.y), int(b.w), int(b.h))])
	return out

## Lane v024-simp: "40 stone (have 12), 600 work". No "about N days": the step's pace is the builders' work
## rate (sim/levels.gd work_upgrade), which depends on who is free to build, so the sim has no fixed number of days.
static func cost_line(c, kind: String, to: int) -> String:
	var g := goods_line(c, Levels.step_cost(kind, to))
	var wk := "%d work" % Levels.step_work(kind, to)
	return wk if g == "free" else g + ", " + wk

const IN_DISTRICT := "Inside a tower district"
const TICK := "\u2713"     # drawn by ui/theme/pixel_font.gd EXTRA
const CROSS := "\u2717"

## The checklist folded into one line: "What it needs: ✓ all ready" when every row is met, else every row with a tick
## or a cross ("What it needs: ✓ Stone house unlocked, ✗ Room to grow to 3x3"); "" with no rows. `more` = a need that is
## not met is said elsewhere, so it is never "all ready".
static func needs_line(rows: Array, more := false) -> String:
	if rows.is_empty():
		return ""
	var met := not more
	var parts: Array = []
	for row in rows:
		met = met and bool(row[1])
		parts.append((TICK if bool(row[1]) else CROSS) + " " + String(row[0]))
	return "What it needs: " + (TICK + " all ready" if met else ", ".join(parts))

## How a stage opens, in plain words.
static func stage_word(stage: int) -> String:
	if stage == 4:
		return "sign the town charter"
	return "not in the game yet"

## The whole section for one building: {mode, head, lines, why, button, cancel, paint}.
## Desirability parts (levels_growth cause ids) in plain words.
const PART_WORDS := {"land": "land", "road": "road", "no_road": "no road", "services": "services", "few_services": "few services",
	"centre": "near the centre", "far": "far out", "industry_near": "industry next door", "crowded": "crowded", "roomy": "roomy",
	"short_output": "short of output", "busy": "busy", "idle": "idle", "grant": "grant", "subsidy": "subsidy",
	"land_tax": "land tax", "no_power": "no power", "low_power": "low power", "beds_ahead": "too many beds at once",
	"district": "tower district"}

## "land +45, road +10" from desirability parts ([cause, points], sorted by the sim); "" when there is only one part.
static func parts_line(parts: Array) -> String:
	if parts.size() < 2:
		return ""
	var out: Array = []
	for p in parts:
		out.append("%s %+d" % [String(PART_WORDS.get(String(p[0]), String(p[0]).replace("_", " "))), int(p[1])])
	return ", ".join(out)

## The highest level this building can really get here (Contract.top_here).
static func top_here(c, kind: String, at: int) -> int:
	return Contract.top_here(c, kind, at)

## mode: "top" | "upgrading" | "private" | "public".
static func state(c, b: Dictionary) -> Dictionary:
	var kind := String(b.kind)
	var at := Levels.lv(b)
	var top := top_here(c, kind, at)
	var out := {"mode": "public", "head": "Level %d of %d" % [at, top], "lines": [], "why": "", "warn": "", "button": "",
		"cancel": false, "paint": false}
	var lines: Array = out.lines
	if b.has("up"):
		var to := int(b.up)
		out.mode = "upgrading"
		out.head = "Upgrading to L%d %s" % [to, Levels.level_name(kind, to)]
		lines.append("Goods: " + delivered_line(b))
		lines.append("Work done: %d%%" % work_pct(b))
		lines.append("It keeps working at level %d until then." % at)
		if int(b.get("up_by", 0)) == 0:
			out.cancel = true
		else:
			lines.append("A family is paying for this upgrade.")
		return out
	if at >= top:
		out.mode = "top"
		lines.append("Top level: it can't go higher.")
		return out
	var to := at + 1
	var books := Growth.company_of(Growth._econ(c), b) >= 0
	var own := int(b.get("own", 0))
	if own > 0:
		out.mode = "private"
		lines.append("Family-owned. Next: L%d %s" % [to, Levels.level_name(kind, to)])
		lines.append_array(stat_lines(kind, at, to, books))
		lines.append("The owners upgrade it when it pays.")
		var d := Growth.desirability(c, b)
		lines.append("Land value %d of %d" % [int(d.score), int(d.need)])
		var pl := parts_line(d.parts)
		if pl != "":
			lines.append("Made of: " + pl)
		var hold := held_text(c, b, d) if String(d.block) != "" else company_wait(c, b, d)   # most companies stand in a family's building
		if hold != "":
			lines.append("Held back: " + hold)
		out.paint = String(d.block) == "no_district" and DistrictLayer.open_for(c)
		return out
	var who := OwnershipView.owner_kind(b)
	var firm := who == OwnershipView.COMPANY     # a company's building: it also grows on its own (a closed one's doesn't)
	lines.append("%s. Next: L%d %s" % ["Company-owned" if firm else ("Closed company" if who == OwnershipView.COMPANY_CLOSED else "Public"), to, Levels.level_name(kind, to)])
	lines.append_array(stat_lines(kind, at, to, books))
	var s := Levels.size(kind, to)
	if s.x != int(b.w) or s.y != int(b.h):
		lines.append("Size %dx%d -> %dx%d" % [int(b.w), int(b.h), s.x, s.y])
	lines.append("Costs: " + cost_line(c, kind, to))
	var rows := checklist(c, b, to)
	var short := missing_line(c, Levels.step_cost(kind, to))
	if short != "":
		rows.append([short, false])   # panel-1222: never "all ready" beside "35 steel (have 0)"
	var e := Levels.can_upgrade(c, b, to, 0)
	var warn := power_warning(c, b, to)
	if warn != "":
		rows.append(["Power (%d more)" % int(Growth.power_look(c, b, to).add), false])   # nor beside the power warning
	if e == Levels.NO_DISTRICT:      # said once: the red line below says it, with the paint button
		rows = rows.filter(func(q) -> bool: return String(q[0]) != IN_DISTRICT)
	var needs := "" if firm else needs_line(rows, e == Levels.NO_DISTRICT)   # rel-fix-net 3: the company sees to its own
	if needs != "":
		lines.append(needs)
	if firm:
		var fd := Growth.desirability(c, b)
		lines.append("The company upgrades it when it pays. Land value %d of %d" % [int(fd.score), int(fd.need)])
		var wait := held_text(c, b, fd) if String(fd.block) != "" else company_wait(c, b, fd)
		if wait != "":
			lines.append("Held back: " + wait)
		out.paint = String(fd.block) == "no_district" and DistrictLayer.open_for(c)
	out.button = "Upgrade to level %d" % to
	if e != "":
		out.why = "Can't upgrade: " + e
		if e == Levels.NO_DISTRICT:
			out.paint = DistrictLayer.open_for(c)
	else:
		out.warn = warn
		if short != "":
			lines.append("You can start now. The work waits for the missing goods.")
	return out

## The Upgrade button's warning, "" = the grid covers the step: "Power: level 4 needs 5 more, the grid has 2 to spare."
static func power_warning(c, b: Dictionary, to: int) -> String:
	var look := Growth.power_look(c, b, to)
	if bool(look.ok):
		return ""
	if not bool(look.grid):
		return "Power: level %d needs %d more, and no power pole reaches it." % [to, int(look.add)]
	return "Power: level %d needs %d more, the grid has %d to spare. Everything on it would slow down." % [to, int(look.add),
		maxi(0, int(look.spare))]

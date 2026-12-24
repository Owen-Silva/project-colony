extends Node
## Done alerts (lane qol-alerts; DESIGN "Done alerts": "if a research thing finishes something should come up...
## maybe even a sound too"). A toast (the HUD's) plus a short recorded chime (game/audio/chimes.gd, UI bus) when:
##   research  a tech is researched
##   building  a construction site is finished
##   milestone a locked menu opens (town charter -> Economy, first civ met -> Trade) or the
##             population passes a mark (10, 25, 50, ...)
##   trade     a caravan swap is done
## View-only: a Timer polls sim state 4x a second and diffs it against a baseline (no per-frame work, no sim
## edits; Sim.events is cleared by main before any child could read it, so state diffs are the source). The
## baseline is primed silently whenever the sim object changes (new game, load), so nothing fires on load.
## A burst (several sites finishing in one poll) = one toast, one chime. Per-kind switches + SFX volume live in
## ui/settings.gd (Options). Research and trade toasts repeat the sim's own event text, so the toast that main
## already showed does not flicker to a new wording when the chime arrives.

const Chimes = preload("res://game/audio/chimes.gd")
const AudioExit = preload("res://game/audio/audio_exit.gd")
const Settings = preload("res://ui/settings.gd")
const Defs = preload("res://sim/defs.gd")
const MeView = preload("res://game/me_view.gd")
const Contract = preload("res://ui/contract.gd")   # lane ui-words: civ_title (a civ I have not met has no name yet)
const WorldSnapshot = preload("res://ui/helper/world_snapshot.gd")   # _stage(): the one stage rule (helper, HUD)
const EconDefs = preload("res://sim/econ/defs_econ.gd")
const Tech = preload("res://sim/tech.gd")
const Goals = preload("res://sim/goals.gd")   # lane goal-cards
const Levels = preload("res://sim/levels.gd")
const Raids = preload("res://sim/army/raids.gd")

const POLL_S := 0.25
const SOUND_GAP_MS := 1200                    # at most one chime per 1.2 s (later news still toasts)
const POP_MARKS := [10, 25, 50, 100, 250, 500, 1000, 2500, 5000, 10000]
const PRIORITY := ["milestone", "research", "trade", "building"]   # which chime a mixed burst plays
const MENU_TEXT := {
	"economy": "Town chartered: the Economy menu is open (6)",
	"trade": "Trade is open: press 7",
}

var main                                      # game/main.gd: sim, hud, settings, menus, title, playing
var me := 0                                   # MP-VIEW: my pid (main._push_me); alerts are about MY colony only
var player: AudioStreamPlayer
var timer: Timer
var auto_poll := true                         # tests poll by hand
# Read by tests.
var last_toast := ""
var last_kind := ""                           # the chime played last
var fired := 0                                # toasts raised
var sounds := 0                               # chimes played

var _sim = null                               # the sim the baseline belongs to
var _sandbox := false
var _me_seen := 0                             # MP-VIEW: the pid the baseline belongs to (a change re-primes)
var _tech_n := 0
var _tech_seen := {}                          # tech id -> true
var _sites := {}                              # building id -> poll generation it was last seen unfinished
var _gen := 0
var _trades := 0
var _menu_open: Array[bool] = []
var _pop_best := 0
var _last_sound_ms := -1000000
var _warm_task := -1                          # WorkerThreadPool task loading the chimes
## qa-1210 stage-up: the HUD's notice card ("Stage 3 reached" + what it opened), from the game's own unlock data
## (menus, stage 3 building kinds, research now open, econ roles of that stage): never a hand-typed list. It is not
## a toast: `last_toast` / `fired` stay the done alerts'; the milestone chime only when this poll played none.
var stage := 0                                # the highest stage my colony had since the last prime (WorldSnapshot._stage)
var stage_ups := 0                            # stage-up notices raised
var last_stage_text := ""                     # "Stage N reached: <what's new>"
var last_stage_line := ""                     # the what's-new line alone
var goal_ui = null                            # lane goal-cards: ui/goal_cards.gd, attached on the first real poll
var _goals_done := 0                          # my finished goal count at the last poll
var _burning := {}                            # lane first-hour: building ids on fire at the last poll
var _robbed := {}                             # raid ids whose robbery of my colony is told
var _unl := {}                                # unlock snapshot at the last stage: "menu:id" / "kind:id" / "tech:id" -> name

func _exit_tree() -> void:
	chimes_ready(true)
	AudioExit.stop_and_flush([player])   # a chime still sounding at quit: let the audio thread drop it first

func _ready() -> void:
	name = "Alerts"
	_warm_task = WorkerThreadPool.add_task(Chimes.warm, false, "alert chimes")
	player = AudioStreamPlayer.new()
	player.name = "AlertPlayer"
	Settings.sfx_bus_index()                  # makes the bus if the layout lacks it
	player.bus = StringName(Settings.SFX_BUS)
	player.max_polyphony = 2
	add_child(player)
	if auto_poll:
		timer = Timer.new()
		timer.wait_time = POLL_S
		timer.autostart = true
		timer.timeout.connect(poll)
		add_child(timer)

func _settings():
	return main.settings if main != null and "settings" in main else null

## One poll: prime on a new sim, else diff and raise at most one toast + one chime.
func poll() -> void:
	if main == null or main.sim == null or main.sim.colony == null:
		return
	if ("playing" in main and not main.playing) or _over(main.sim):
		return
	if main.title != null and main.title.visible:
		return
	var s = main.sim
	var c = _col(s)
	if goal_ui == null and main is Node and main.has_method("_modal") and main.is_inside_tree():
		goal_ui = load("res://ui/goal_cards.gd").attach(main)   # lane goal-cards: the card strip + checklist
	if s != _sim or bool(c.sandbox) != _sandbox or (me != _me_seen and MeView.is_mp(s)):
		prime()
		return
	var items: Array = []                    # [kind, text]
	_research(c, items)
	_buildings(c, items)
	_trade(s, items)
	_milestones(c, items)
	_goals(s, items)
	var up := _stage_check(c)
	var s0 := sounds
	_deliver(items)
	if up > 0:
		_stage_notice(up, sounds == s0)
	var hot := _new_fires(c)
	var lost := _new_robberies(s)
	if main.hud == null or not main.hud.has_method("notice"):
		return
	if lost > 0:
		main.hud.notice("Bandits robbed your stores!", "They took %d goods. Soldiers near home can stop the next raid." % lost)
	if hot != "":                             # last: the fire is the one to act on now
		main.hud.notice(hot, "Free people run to put it out. A well close by helps.")

func _deliver(items: Array) -> void:
	if items.is_empty():
		return
	var st = _settings()
	var keep: Array = []
	for it: Array in items:
		if st == null or st.alert_on(it[0]):
			keep.append(it)
	if keep.is_empty():
		return
	_raise(keep)

## Take the current state as seen (no alerts).
func prime() -> void:
	var s = main.sim
	var c = _col(s)
	_me_seen = me
	_sim = s
	_sandbox = bool(c.sandbox)
	_tech_seen = c.tech.done.duplicate()
	_tech_n = _tech_seen.size()
	_sites.clear()
	_gen = 0
	for b: Dictionary in c.buildings:
		if not b.done:
			_sites[int(b.id)] = 0
	var tr = _tr(s)
	_trades = int(tr.trades) if tr != null else 0
	_menu_open.clear()
	if "menus" in main and main.menus != null:
		for i in main.menus.ORDER.size():
			_menu_open.append(main.menus.is_unlocked(i))
	_pop_best = c.population()
	_goals_done = MeView.player(s, me).goals.done.size()
	stage = WorldSnapshot._stage(c)
	_unl = _unlocks(c)
	_burning.clear()
	_robbed.clear()
	_new_fires(c)                             # what burns or was robbed before is not news
	_new_robberies(s)

# --- Danger (lane first-hour) ----------------------------------------------------------------------------------------
# A house on fire and a robbery each get the HUD's card: the toast alone was gone before anybody read it. Read from the
# state, as the rest here: the sim's news list is emptied before a poll sees it.

## "" or the card's title for buildings of mine that caught fire since the last poll.
func _new_fires(c) -> String:
	var now := {}
	var fresh: Dictionary = {}
	for b: Dictionary in c.buildings:
		if int(b.get("fire", 0)) > 0:
			now[int(b.id)] = true
			if not _burning.has(int(b.id)):
				fresh = b
	_burning = now
	if fresh.is_empty():
		return ""
	return "The %s is on fire!" % Levels.name_of(fresh).to_lower() if now.size() == 1 else "%d buildings are on fire!" % now.size()

## Goods and arms bandits carried off from my colony since the last poll (a party walks home with them for a while).
func _new_robberies(s) -> int:
	var rs = s.get("raids")
	if rs == null:
		return 0
	var n := 0
	for rid: int in rs.party_raids():
		if _robbed.has(rid) or rs.raid_state(rid) != Raids.RS_LEAVING or int(rs.raid_info(rid).get("pid", -1)) != me:
			continue
		_robbed[rid] = true
		n += rs.raid_loot(rid)
	return n

# --- Stage-up (qa-1210) ----------------------------------------------------------------------------------------------

## The new stage (0 = none). Sandbox has no stages to reach. A drop (the last home burns, the last soldier falls) keeps
## the highest stage, so getting back to it does not tell it twice.
func _stage_check(c) -> int:
	if _sandbox:
		return 0
	var n: int = WorldSnapshot._stage(c)
	if n <= stage:
		return 0
	stage = n
	var now := _unlocks(c)
	last_stage_text = "Stage %d reached" % n
	last_stage_line = whats_new(_unl, now, n)
	if last_stage_line != "":
		last_stage_text += ": " + last_stage_line
	_unl = now
	return n

func _stage_notice(n: int, chime: bool) -> void:
	var st = _settings()
	if st != null and not st.alert_on("milestone"):
		return
	stage_ups += 1
	if main.hud != null and main.hud.has_method("notice"):
		main.hud.notice("Stage %d reached" % n, last_stage_line)
	if chime:
		play("milestone")

## Everything open now: menus, stage 3 building kinds, research that can be started. Called on prime and stage-up
## only (a few hundred dictionary reads).
func _unlocks(c) -> Dictionary:
	var out := {}
	if "menus" in main and main.menus != null:
		var order: Array = main.menus.ORDER
		for i in order.size():
			if main.menus.is_unlocked(i):
				var id := String(order[i])
				out["menu:" + id] = "%s menu (%d)" % [String(main.menus.NAMES.get(id, id)), i + 1]
	var tech = c.get("tech") if c != null else null
	if tech == null:
		return out
	for kind: String in Defs.BUILD_ORDER_S3:
		if tech.kind_unlocked(kind):
			out["kind:" + kind] = String(Defs.bdef(kind).get("name", kind))
	for nd: Dictionary in Tech.NODES:
		var tid := String(nd.id)
		if tech.available(tid):
			out["tech:" + tid] = tech.name_of(tid)
	return out

## "New: Economy menu (6), Town Hall, 6 official roles. Research: Masonry, Wells" (what opened since the last
## stage, at most MAX names a group plus "+N more"); nothing new = what to research next; "" = nothing at all.
const NEW_MAX := 3
static func whats_new(before: Dictionary, now: Dictionary, n: int) -> String:
	var opened: Array = []
	var research: Array = []
	var open_now: Array = []
	for key: String in now:
		if key.begins_with("tech:"):
			open_now.append(now[key])
		if before.has(key):
			continue
		if key.begins_with("tech:"):
			research.append(now[key])
		else:
			opened.append(now[key])
	var roles := 0
	for r: Dictionary in EconDefs.ROLES:
		if int(r.get("stage", 0)) == n:
			roles += 1
	if roles > 0:
		opened.append("%d official role%s" % [roles, "" if roles == 1 else "s"])
	var out: Array = []
	if not opened.is_empty():
		out.append("New: " + _names(opened))
	if not research.is_empty():
		out.append("Research: " + _names(research))
	if out.is_empty() and not open_now.is_empty():
		out.append("Next: research " + _names(open_now))
	return ". ".join(out)

static func _names(a: Array) -> String:
	if a.size() <= NEW_MAX:
		return ", ".join(a)
	return ", ".join(a.slice(0, NEW_MAX)) + " (+%d more)" % (a.size() - NEW_MAX)

func _research(c, items: Array) -> void:
	var done: Dictionary = c.tech.done
	if done.size() == _tech_n:
		return
	var fresh: Array = []
	for id in done:
		if not _tech_seen.has(id):
			_tech_seen[id] = true
			fresh.append(id)
	_tech_n = done.size()
	if done.size() < _tech_seen.size():      # something was un-researched (never in play): resync
		_tech_seen = done.duplicate()
	if fresh.size() == 1:
		items.append(["research", "Research complete: %s." % c.tech.name_of(String(fresh[0]))])
	elif fresh.size() > 1:
		items.append(["research", "%d research projects complete" % fresh.size()])

func _buildings(c, items: Array) -> void:
	_gen += 1
	var kinds: Array = []
	for b: Dictionary in c.buildings:
		var id := int(b.id)
		if not b.done:
			_sites[id] = _gen
		elif _sites.has(id):
			_sites.erase(id)
			kinds.append(String(b.kind))
	if _sites.size() > 0:
		for id in _sites.keys():                 # cancelled / removed sites
			if int(_sites[id]) != _gen:
				_sites.erase(id)
	if kinds.is_empty() or (c.sandbox and c.instant_build):
		return
	var nm := _bname(kinds[0])
	var same := true
	for k in kinds:
		if k != kinds[0]:
			same = false
			break
	if kinds.size() == 1:
		items.append(["building", "%s finished" % nm])
	elif same:
		items.append(["building", "%s finished (x%d)" % [nm, kinds.size()]])
	else:
		items.append(["building", "%d buildings finished" % kinds.size()])

static func _bname(kind: String) -> String:
	var d: Dictionary = Defs.bdef(kind) if Defs.has_kind(kind) else {}   # v0.2.2: every table ("Wooden footbridge finished")
	return String(d.get("name", kind.capitalize()))

## MP-VIEW: MY colony / trade / defeat in a shared world; single player reads the sim's own fields as before.
func _col(s):
	return MeView.colony(s, me) if MeView.is_mp(s) else s.colony

func _tr(s):
	return MeView.trade(s, me) if MeView.is_mp(s) else s.trade

func _over(s) -> bool:
	return bool(MeView.player(s, me).defeated) if MeView.is_mp(s) else bool(s.game_over)

func _trade(s, items: Array) -> void:
	var tr = _tr(s)
	if tr == null:
		return
	var n := int(tr.trades)
	if n == _trades:
		return
	var d := n - _trades
	_trades = n
	if d <= 0:
		return
	var deals: Array = tr.deals
	if d == 1 and not deals.is_empty():
		var last: Dictionary = deals[deals.size() - 1]
		items.append(["trade", "Caravan from %s: %s." % [Contract.civ_title(s, int(last.civ), tr), Defs.one_words(tr.deal_text(last))]])
	else:
		items.append(["trade", "%d trade deals done" % d])

## Lane goal-cards: my goal just finished (the done count grew) -> the milestone toast + chime.
func _goals(s, items: Array) -> void:
	var g = MeView.player(s, me).goals
	var n: int = g.done.size()
	if n == _goals_done:
		return
	var up := n > _goals_done
	_goals_done = n
	if up:
		items.append(["milestone", "Goal complete: %s. Choose your next goal." % Goals.name_of(String(g.done.back()))])

func _milestones(c, items: Array) -> void:
	if "menus" in main and main.menus != null:
		var order: Array = main.menus.ORDER
		if _menu_open.size() != order.size():
			_menu_open.resize(order.size())
		for i in order.size():
			var u: bool = main.menus.is_unlocked(i)
			if u and not _menu_open[i]:
				var id := String(order[i])
				var txt: String = MENU_TEXT.get(id, "%s unlocked (%d)" % [String(main.menus.NAMES.get(id, id)), i + 1])
				items.append(["milestone", txt])
			_menu_open[i] = u
	var pop: int = c.population()
	if pop > _pop_best:
		var mark := pop_mark(_pop_best, pop)
		_pop_best = pop
		if mark > 0:
			items.append(["milestone", "Population %d: the colony is growing" % mark])

## The highest population mark passed going from best to pop (0 = none).
static func pop_mark(best: int, pop: int) -> int:
	var mark := 0
	for m: int in POP_MARKS:
		if m > best and m <= pop:
			mark = m
	return mark

## One toast for the whole burst; one chime (the most important kind) unless one just played.
func _raise(items: Array) -> void:
	var text := String(items[0][1])
	if items.size() == 2:
		text += "   |   " + String(items[1][1])
	elif items.size() > 2:
		text += "   (+%d more)" % (items.size() - 1)
	last_toast = text
	fired += 1
	if main.hud != null:
		if main.hud.has_method("news"):
			main.hud.news(text)                    # lane news-said: it waits its turn behind what is being said
		else:
			main.hud.toast(text)
	var kind := ""
	for k: String in PRIORITY:
		for it: Array in items:
			if it[0] == k:
				kind = k
				break
		if kind != "":
			break
	play(kind)

## Are the chimes loaded? wait = block until they are (exit, tests).
func chimes_ready(wait := false) -> bool:
	if _warm_task < 0:
		return true
	if not wait and not WorkerThreadPool.is_task_completed(_warm_task):
		return false
	WorkerThreadPool.wait_for_task_completion(_warm_task)
	_warm_task = -1
	return true

## The chime for a kind on the UI bus (skipped while the Interface group is silent or one played < SOUND_GAP_MS ago).
func play(kind: String) -> bool:
	var now := Time.get_ticks_msec()
	if now - _last_sound_ms < SOUND_GAP_MS:
		return false
	var st = _settings()
	if st != null and not st.group_audible("ui"):      # lane sfx: Interface group (master + its mute + volume)
		return false
	if not chimes_ready():
		return false                          # still loading (the first moment after start): toast only
	var chime: AudioStream = Chimes.stream(kind)
	if chime == null:
		return false                          # no file for it: toast only
	_last_sound_ms = now
	player.stream = chime
	player.volume_db = Chimes.db_of(kind)
	player.play()
	last_kind = kind
	sounds += 1
	return true

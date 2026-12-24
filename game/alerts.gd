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
const Diplo = preload("res://sim/civs/diplo.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const CivHosts = preload("res://game/civ_hosts.gd")
const Relations = preload("res://sim/army/relations.gd")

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
var _feud := {}                               # lane news-said: civ id -> [tick it warned me or 0, at war 0/1, I declared it]
var _march := {}                              # civ ids whose soldiers are on the road to me
var _taken := {}                              # outposts of mine a civ holds (civ_siege.posts keys)
var _calm := {}                               # signed peace and alliance papers of mine: id -> is it an alliance
var _notice := {}                             # players who broke their pact with me: it still holds for a day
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
	if main == null or main.sim == null:
		return
	if ("playing" in main and not main.playing) or _over(main.sim):
		return
	if main.title != null and main.title.visible:
		return
	var s = main.sim
	var c = _col(s)
	if c == null:                            # lane space2: no colony of mine: nothing of mine to tell; prime when I get one
		_sim = null
		return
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
	var war := _new_war(s)
	if main.hud == null or not main.hud.has_method("notice"):
		return
	if hot != "":                             # first: the fire is the one to act on now
		main.hud.notice(hot, "Free people run to put it out. A well helps.")
	if lost > 0:
		var line := "They took %d goods. Soldiers near home can stop the next raid." % lost
		if hot != "" and main.hud.has_method("card"):
			main.hud.card("Bandits robbed your stores!", line)      # after the fire's
		elif hot == "":
			main.hud.notice("Bandits robbed your stores!", line)
	if main.hud.has_method("card"):
		main.hud.refresh_card()
		for w: Array in war:
			main.hud.callv("card", w)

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
	_feud.clear()
	_march.clear()
	_taken.clear()
	_calm.clear()
	_notice.clear()
	_new_war(s)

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

# --- War (lane news-said) --------------------------------------------------------------------------------------------
# What a civ or another player does to ME is a card with a button, once: the short message was gone behind "the offer ran
# out". From the state again. A line that counts down is a Callable: a card that waited says what is true when it is up,
# and one that is no longer true never comes.

## The new cards since the last poll: [title, line, button, act] each (hud.card).
func _new_war(s) -> Array:
	var out: Array = []
	_feuds(s, out)
	_papers(s, out)
	_marches(s, out)
	_outposts(s, out)
	_pacts(s, out)
	return out

func _name(s, cid: int) -> String:
	return Contract.civ_title(s, cid, _tr(s))      # a civ I have not met keeps its name to itself

func _desk(cid: int) -> Callable:
	return func(): main.open_diplomacy(cid)

func _feuds(s, out: Array) -> void:
	var d = s.diplo
	if d == null:
		_feud.clear()
		return
	for key: int in d.rows:
		if key % 8 != me:
			continue
		var cid: int = key / 8
		var w: Array = d.rows[key]
		var now := [int(w[Diplo.WARN]), int(w[Diplo.WAR]), d.decl.has(key)]
		var old: Array = _feud.get(cid, [0, 0, false])
		if now == old:
			continue
		_feud[cid] = now
		var nm := _name(s, cid)
		if now[1] == 1 and old[1] == 0:
			if not old[2]:                    # (the war I declared myself is no news to me)
				out.append(["%s declared war on you!" % nm, _while_war(d, key, "Their soldiers may march on your town. Get yours ready, or offer peace."),
					"Diplomacy", _desk(cid)])
		elif old[1] == 1 and now[1] == 0:
			out.append(_war_over(s, d, key, nm))
		elif now[0] > 0 and old[0] == 0:
			out.append(["%s warns you!" % nm, _until_war(s, d, key), "Diplomacy", _desk(cid)])
		elif old[0] > 0 and now[0] == 0:
			out.append(["Peace with %s" % nm if d.at_peace(cid, me) else "%s took back its warning" % nm, "There will be no war."])

func _until_war(s, d, key: int) -> Callable:
	return func() -> String:
		var from := int(d.rows[key][Diplo.WARN])
		return "Sign peace within %s, or it is war." % Contract.game_span(from + Defs.DAY_TICKS - s.tick) if from > 0 else ""

func _while_war(d, key: int, line: String) -> Callable:
	return func() -> String: return line if int(d.rows[key][Diplo.WAR]) == 1 else ""

func _war_over(s, d, key: int, nm: String) -> Array:
	var cid: int = key / 8
	if not s.civs.life.alive(cid):
		return ["The war with %s is over" % nm, "Their nation has fallen."]
	var left := int(d.truce.get(key, 0)) - int(s.tick)
	return ["The war with %s is over" % nm, "You signed peace. Neither side can start a new war for %s." % Contract.game_span(left) if left > 0
		else "They have calmed down. Sign peace to keep it that way.", "Diplomacy", _desk(cid)]

## A peace or an alliance the other side ended: it did not renew it, or it cancelled it in anger.
func _papers(s, out: Array) -> void:
	var now := {}
	if s.diplo != null:
		for p: Dictionary in s.diplo.papers:
			if int(p.pid) != me:
				continue
			var id := int(p.id)
			var state := String(p.state)
			if state == "signed":
				var kinds: Array = p.terms.map(func(q): return int(q[0]))
				if Diplo.PEACE in kinds or Diplo.ALLY in kinds:
					now[id] = Diplo.ALLY in kinds
			elif _calm.has(id) and (state == "ended" and not String(p.why) in ["over", "gone"] or state == "broken" and String(p.why) == "anger"):
				out.append(["%s ended your %s" % [_name(s, int(p.civ)), "alliance" if _calm[id] else "peace"],
					"Nothing holds them back now. You can offer a new one.", "Diplomacy", _desk(int(p.civ))])
	_calm = now

func _marches(s, out: Array) -> void:
	var now := {}
	var cw = s.civ_war
	if cw != null:
		for cid: int in cw.rows:
			var r: Dictionary = cw.rows[cid]
			if int(r.pid) == me and int(r.state) == CivWar.St.MARCH:
				now[cid] = true
				if not _march.has(cid):
					out.append(["%s's army is coming!" % _name(s, cid), _on_the_road(s, cid), "Show", _show_army.bind(s, cid)])
	_march = now

func _on_the_road(s, cid: int) -> Callable:
	return func() -> String:
		var h: Dictionary = s.civ_war.host_info(cid)
		if h.is_empty() or int(h.state) != CivWar.St.MARCH or int(h.pid) != me:
			return ""                         # there (the army card tells it), or gone home
		var n := CivHosts.rough(int(h.soldiers))
		return "%s soldier%s reach%s your %s in %s.%s" % [str(n) if n <= 3 else "About %d" % n, "" if n == 1 else "s", "es" if n == 1 else "",
			"outpost" if int(h.aim) == CivWar.Aim.OUTPOST else "town", Contract.game_span(int(h.arrive) - s.tick), " They come by sea." if h.has("sea") else ""]

func _show_army(s, cid: int) -> void:
	var h: Dictionary = s.civ_war.host_info(cid)
	if not h.is_empty():
		var at := CivHosts.column_at(h, float(s.tick))
		main.show_on_map(at.x + 0.5, at.y + 0.5)

func _outposts(s, out: Array) -> void:
	var now := {}
	if s.civ_war != null and s.civ_war.siege != null:
		for key: int in s.civ_war.siege.posts:
			var p: Array = s.civ_war.siege.posts[key]
			if key % 8 == me and int(p[1]) == 1:
				now[key] = true
				if not _taken.has(key):
					for b: Dictionary in _col(s).buildings:
						if int(b.id) == key / 8:
							out.append(["%s took your outpost!" % _name(s, int(p[0])), "Keep your soldiers there for 60 seconds to win it back.",
								"Show", main.show_on_map.bind(b.x + b.w * 0.5, b.y + b.h * 0.5)])
	_taken = now

## Another player broke the peace or alliance with me.
func _pacts(s, out: Array) -> void:
	var now := {}
	var r = s.relations
	if r != null and r.has_pacts():
		for pl in s.players:
			var pid := int(pl.pid)
			if pid != me and r.pact_left(me, pid, s.tick) > 0 and r.pact_breaker(me, pid) == pid:
				now[pid] = true
				if not _notice.has(pid):
					out.append(["%s broke your %s" % [Relations._pname(s, pid), "alliance" if r.pact_of(me, pid) == Relations.PACT_ALLY else "peace"],
						_pact_ends(s, pid), "Diplomacy", _pact_desk(pid)])
	_notice = now

func _pact_ends(s, pid: int) -> Callable:
	return func() -> String:
		var left: int = s.relations.pact_left(me, pid, s.tick)
		return "It ends in %s." % Contract.game_span(left) if left > 0 else ""

func _pact_desk(pid: int) -> Callable:
	return func(): main.open_diplomacy(-1, pid)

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
	if main.hud != null and main.hud.has_method("card"):
		main.hud.card("Stage %d reached" % n, last_stage_line)      # in line with the war and robbery cards
	elif main.hud != null and main.hud.has_method("notice"):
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
		items.append(["trade", "%s from %s: %s." % [tr._first_up(tr.trip_word_of(int(last.civ))), Contract.civ_title(s, int(last.civ), tr), Defs.one_words(tr.deal_text(last))]])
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

extends Node
## Lane sfx: turns what the view can already see into sounds (game/audio/sfx.gd). VIEW-ONLY: it reads sim fields
## and never writes them, never calls the global RNG (its own RandomNumberGenerator for the rare grazer call), and
## never touches sim/ or net/. main.gd adds one as its child "SfxEvents" right after the Sfx node.
##  - break_fx.sound (work hits, tree fall, rock break, building collapse, creature_down, colonist_down): positional
##    through Sfx.play_at; the hero's own work on its id's group (Actions), a colonist's on Citizens.
##  - every BaseButton in the tree (node_added + one walk at start): ui_click on press, ui_toggle on a toggle.
##  - the hero, from diffs of sim's hero fields: footsteps by terrain (step_*), swing, hero_hurt, hero_knockout,
##    hero_respawn, pickup / deposit (pack total up / down).
##  - creatures, from diffs of creatures.list: stalker_howl (a stalker appears at night), stalker_growl (a bite),
##    grazer_flee (a grazer starts fleeing), hit_flesh (a creature's hit flash restarts), now and then grazer_call.
##  - citizens at work, from diffs of the colony's buildings every CIT_EVERY polls: cit_hammer (a site's progress
##    moves), cit_saw (a sawmill's output), cit_anvil (a smelter's / machine shop's output).
## Cost: one Timer at POLL_S (20 Hz), not per frame; a poll is a few int reads plus a walk of the creatures list
## (and the buildings at 2 Hz). A group whose bus is silent (muted / 0 / master off) is skipped whole, and an id
## with no sound file is skipped before any work (Sfx.can_play).

const Defs = preload("res://sim/defs.gd")
const MeView = preload("res://game/me_view.gd")
const T = Defs.Terrain
const C = Defs.Creature
const SUB := Defs.SUB
const SUB_PER_PX := Defs.SUB / Defs.TILE_PX

const POLL_S := 0.05
const STEP_SUB := SUB * 2                # one footstep per 2 tiles walked (~3.75 steps/s at walking speed)
const JUMP_SUB := SUB * 8                # moved further than this in one poll = a teleport (respawn, load): no step
const HURT_MIN := 3                      # hp lost in one poll to say hero_hurt (the cold's 1 hp nibbles stay quiet)
const CIT_EVERY := 10                    # buildings are diffed every 10th poll (2 Hz)
const GRAZER_CALL_CHANCE := 0.004        # per poll while grazers are around: about one call every 12 s
## Terrain (Defs.Terrain index) -> footstep id.
const STEP_BY_TERRAIN := ["step_grass", "step_grass", "step_rock", "step_sand", "step_water", "step_rock",
	"step_snow", "step_grass", "step_rock", "step_grass", "step_grass", "step_rock", "step_grass", "step_grass",
	"step_grass", "step_grass"]
const CREATURE_IDS := ["stalker_howl", "stalker_growl", "hit_flesh", "grazer_flee", "grazer_call"]
const CIT_IDS := ["cit_hammer", "cit_saw", "cit_anvil"]
const CIT_OUTPUT := {"sawmill": "cit_saw", "smelter": "cit_anvil", "machine_shop": "cit_anvil"}

var main                                  # game/main.gd
var me := 0                               # MP-VIEW: my pid (main._push_me); hero / pack sounds are MY hero's
var polls := 0                            # tests / bench
var heard := 0                            # sounds this node asked for that started (tests)
var buttons := 0                          # buttons hooked (tests)

var _timer: Timer
var _rng := RandomNumberGenerator.new()
var _sim = null                           # the sim the baselines below belong to (a load swaps it)
var _tick := -1
var _x := 0
var _y := 0
var _walk := 0
var _cd_end := 0
var _hp := 0
var _down := 0
var _pack := 0
var _pid := 0                             # MP-VIEW: whose hero the baselines above belong to
var _cr := {}                             # creature id -> [state, hit, bite end tick, generation]
var _cr_gen := 0
var _cr_fresh := true                     # the next creature walk only records (no sounds)
var _bd := {}                             # building id -> progress (site) or output total (done)
var _bd_fresh := true

func _ready() -> void:
	name = "SfxEvents"
	_rng.seed = Time.get_ticks_usec()
	if main != null and main.break_fx != null and not main.break_fx.sound.is_connected(_on_break_sound):
		main.break_fx.sound.connect(_on_break_sound)
	get_tree().node_added.connect(_on_node_added)
	_hook_tree(get_tree().root)
	_timer = Timer.new()
	_timer.wait_time = POLL_S
	_timer.timeout.connect(poll)
	add_child(_timer)
	_timer.start()

func _sfx() -> Node:
	return main.sfx if main != null else null

# --- break_fx -----------------------------------------------------------------------------------------

func _on_break_sound(id: String, wx: float, wy: float, hero: bool) -> void:
	var s := _sfx()
	if s != null and s.play_at(id, main.break_fx._local(wx, wy), "" if hero else "citizens"):
		heard += 1

# --- buttons ------------------------------------------------------------------------------------------

func _hook_tree(n: Node) -> void:
	_on_node_added(n)
	for c in n.get_children():
		_hook_tree(c)

func _on_node_added(n: Node) -> void:
	if not (n is BaseButton):
		return
	var b := n as BaseButton
	if b.toggle_mode:
		if not b.toggled.is_connected(_on_toggled):
			b.toggled.connect(_on_toggled)
			buttons += 1
	elif not b.pressed.is_connected(_on_pressed):
		b.pressed.connect(_on_pressed)
		buttons += 1

func _on_pressed() -> void:
	var s := _sfx()
	if s != null and s.play("ui_click"):
		heard += 1

func _on_toggled(_on: bool) -> void:
	var s := _sfx()
	if s != null and s.play("ui_toggle"):
		heard += 1

# --- the poll -----------------------------------------------------------------------------------------

## One look at the sim (the Timer calls it; tests call it directly). Never writes anything outside this node.
func poll() -> void:
	polls += 1
	var s := _sfx()
	var sim = main.sim if main != null else null
	if s == null or sim == null or not s.enabled or not main.playing or main.title.visible:
		_sim = null
		return
	if sim != _sim or sim.tick < _tick or sim.tick - _tick > 30 * 10 or _my_pid(sim) != _pid:
		_baseline(sim)
		return
	if sim.tick == _tick:
		return                                  # paused / no new tick: nothing can have changed
	_tick = sim.tick
	if MeView.away():
		_hero_off = true                         # SPACE: he is on another planet: his body here says nothing
	elif _hero_off:
		_baseline(sim)
		return
	else:
		_hero(s, sim)
	if _any(s, CREATURE_IDS):
		_creatures(s, sim)
	else:
		_cr_fresh = true                        # muted, or no creature sound file: no walk at all
	if polls % CIT_EVERY == 0:
		if _any(s, CIT_IDS):
			_citizens(s, sim)
		else:
			_bd_fresh = true

## Some id of the group can sound (bus not silent, a sound file exists). Ids with nothing cost nothing.
static func _any(s: Node, ids: Array) -> bool:
	for id: String in ids:
		if s.can_play(id):
			return true
	return false

var _hero_off := false

## A new sim (start, load, a long gap): remember where everything is, play nothing.
func _baseline(sim) -> void:
	_sim = sim
	_hero_off = MeView.away()
	_tick = sim.tick
	_x = sim.hero_x
	_y = sim.hero_y
	_walk = 0
	_cd_end = sim.tick + sim.hero_cd
	_hp = sim.hero_hp
	_down = sim.hero_down
	_pid = _my_pid(sim)
	if _pid != 0:   # MP-VIEW: my hero (pid 0 reads the compat fields above, as at N=1)
		var h = sim.players[_pid].hero
		_x = int(h.x)
		_y = int(h.y)
		_cd_end = sim.tick + int(h.cd)
		_hp = int(h.hp)
		_down = int(h.down)
	_pack = _pack_total(sim, _pid)
	_cr.clear()
	_cr_fresh = true
	_bd.clear()
	_bd_fresh = true

## MP-VIEW: my pid in a shared world, else 0 (a stray `me` at N=1 never indexes past players[0]).
func _my_pid(sim) -> int:
	return me if MeView.is_mp(sim) and me < sim.players.size() else 0

static func _pack_total(sim, pid := 0) -> int:
	var n := 0
	for v in MeView.pack(sim, pid).values():
		n += int(v)
	return n

func _say(s: Node, id: String) -> void:
	if s.play(id):
		heard += 1

func _say_at(s: Node, id: String, xsub: int, ysub: int) -> void:
	if s.play_at(id, main.break_fx._local(float(xsub) / SUB_PER_PX, float(ysub) / SUB_PER_PX)):
		heard += 1

# --- the hero -----------------------------------------------------------------------------------------

func _hero(s: Node, sim) -> void:
	var down: int = sim.hero_down
	var hp: int = sim.hero_hp
	var cd: int = sim.hero_cd
	var hx: int = sim.hero_x
	var hy: int = sim.hero_y
	if _pid != 0:   # MP-VIEW: my hero, read once per poll (_pid == _my_pid: a change re-baselines first)
		var h = sim.players[_pid].hero
		down = int(h.down)
		hp = int(h.hp)
		cd = int(h.cd)
		hx = int(h.x)
		hy = int(h.y)
	if down > 0 and _down == 0:
		_say(s, "hero_knockout")
	elif down == 0 and _down > 0:
		_say(s, "hero_respawn")
	elif hp <= _hp - HURT_MIN and down == 0:
		_say(s, "hero_hurt")
	_down = down
	_hp = hp
	var end: int = sim.tick + cd
	if cd > 0 and end > _cd_end:
		_say(s, "swing")
	_cd_end = maxi(_cd_end, end) if cd > 0 else sim.tick
	var pk := _pack_total(sim, _pid)
	if pk > _pack:
		_say(s, "pickup")
	elif pk < _pack:
		_say(s, "deposit")
	_pack = pk
	# footsteps: distance walked since the last poll
	var dx: int = absi(Defs.wrap_delta_sub(hx, _x))
	var dy: int = absi(hy - _y)
	_x = hx
	_y = hy
	if down > 0 or dx + dy > JUMP_SUB:
		_walk = 0
		return
	_walk += dx + dy
	if _walk >= STEP_SUB:
		_walk %= STEP_SUB
		if not s.group_silent("actions"):
			_say(s, step_id(sim, floori(float(hx) / SUB), floori(float(hy) / SUB)))

## The footstep for a tile: a road sounds like rock; otherwise by terrain.
static func step_id(sim, tx: int, ty: int) -> String:
	if sim.colony != null and sim.colony.is_road(posmod(tx, Defs.WORLD_W), ty):
		return "step_rock"
	if MeView.is_mp(sim):   # MP-VIEW: a road of any colony sounds like rock
		for pid in range(1, sim.players.size()):
			var c = sim.players[pid].colony
			if c != null and c.is_road(posmod(tx, Defs.WORLD_W), ty):
				return "step_rock"
	var t: int = sim.world.tile(tx, ty) if sim.world != null else T.GRASS
	return STEP_BY_TERRAIN[t] if t >= 0 and t < STEP_BY_TERRAIN.size() else "step_grass"

# --- creatures ----------------------------------------------------------------------------------------

func _creatures(s: Node, sim) -> void:
	if sim.creatures == null:
		return
	_cr_gen += 1
	var quiet := _cr_fresh
	_cr_fresh = false
	var grazers := 0
	for c: Dictionary in sim.creatures.list:
		var id: int = c.id
		var st := String(c.s)
		var hit: int = c.get("hit", 0)
		var bite: int = sim.tick + int(c.get("cd", 0))
		var k: int = c.k
		var was = _cr.get(id)
		if was == null:
			_cr[id] = [st, hit, bite, _cr_gen]
			if not quiet and k == C.STALKER and sim.is_night_at(floori(float(c.x) / SUB)):   # night where it stands
				_say_at(s, "stalker_howl", c.x, c.y)
			continue
		if not quiet:
			if hit > int(was[1]):
				_say_at(s, "hit_flesh", c.x, c.y)
			if k == C.STALKER:
				if int(c.get("cd", 0)) > 0 and bite > int(was[2]):
					_say_at(s, "stalker_growl", c.x, c.y)
			elif st == "flee" and was[0] != "flee":
				_say_at(s, "grazer_flee", c.x, c.y)
		if k == C.GRAZER:
			grazers += 1
		was[0] = st
		was[1] = hit
		was[2] = bite if int(c.get("cd", 0)) > 0 else sim.tick
		was[3] = _cr_gen
	if _cr.size() > sim.creatures.list.size():
		for id in _cr.keys():
			if int(_cr[id][3]) != _cr_gen:
				_cr.erase(id)
	if not quiet and grazers > 0 and _rng.randf() < GRAZER_CALL_CHANCE * minf(float(grazers), 4.0):
		var pick := _rng.randi_range(0, grazers - 1)
		for c: Dictionary in sim.creatures.list:
			if int(c.k) == C.GRAZER:
				if pick == 0:
					if String(c.s) != "flee":
						_say_at(s, "grazer_call", c.x, c.y)
					break
				pick -= 1

# --- citizens at work -----------------------------------------------------------------------------------

func _citizens(s: Node, sim) -> void:
	var col = sim.colony
	if col == null and not MeView.is_mp(sim):
		return
	var quiet := _bd_fresh
	_bd_fresh = false
	if not MeView.is_mp(sim):
		if _bd.size() > col.buildings.size() + 64:
			_bd.clear()                         # demolished ones: start over (records only this pass)
			quiet = true
		_citizens_of(s, col, quiet, null)
		return
	var nb := 0
	for pid in sim.players.size():              # MP-VIEW: every colony's builders are heard (positional)
		var pc = sim.players[pid].colony
		if pc != null:
			nb += pc.buildings.size()
	if _bd.size() > nb + 64:
		_bd.clear()
		quiet = true
	# PvP fog: a rival's hammer / workshop only inside my live vision (its workers are hidden outside it); mine always.
	var my := _my_pid(sim)
	var ex = MeView.explore(sim, my)
	for pid in sim.players.size():
		var oc = sim.players[pid].colony
		if oc != null:
			_citizens_of(s, oc, quiet, null if pid == my else ex)

## One colony's sites and workshops: a sound where progress or output went up since the last pass.
## `ex` (MP, a rival colony): my explore; the sound plays only if the building's centre is in my live vision.
func _citizens_of(s: Node, col, quiet: bool, ex) -> void:
	for b: Dictionary in col.buildings:
		var id: int = b.id
		var v := -1
		var snd := ""
		if not bool(b.done):
			v = int(b.progress)
			snd = "cit_hammer"
		elif CIT_OUTPUT.has(b.kind):
			v = 0
			for n in b.out:
				v += int(n)
			snd = CIT_OUTPUT[b.kind]
		else:
			continue
		var was: int = _bd.get(id, -1)
		_bd[id] = v
		if quiet or was < 0 or v <= was:
			continue
		var w: Vector2i = Vector2i(int(b.get("w", 1)), int(b.get("h", 1)))
		if ex != null and not MeView.sees_live(ex, int(b.x) + w.x / 2, int(b.y) + w.y / 2):
			continue                            # recorded above: no burst when it comes into view
		_say_at(s, snd, int(b.x) * SUB + w.x * SUB / 2, int(b.y) * SUB + w.y * SUB / 2)

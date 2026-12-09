extends Node
## Sound effects (lane sfx). main.gd adds one as its child "Sfx" (the title screen lives in main too); anything
## else reaches it through the static `current` / `ui(id)` (no autoload: tests run main without autoloads).
## Presentation only: it never reads or writes sim state, and its
## variation uses its own RandomNumberGenerator (never the sim's or the global one), so no hash can move.
##
## Groups = buses under Master (default_bus_layout.tres; volumes + mutes in ui/settings.gd, Options > Sound):
## ui, actions, ambience, creatures, citizens. Every id below has a group, a base level and a pitch spread.
##   Sfx.play(id)                 not positional (UI, the hero's own sounds)
##   Sfx.play_at(id, local, grp)  positional under the world node (attach_world): pan + falloff from the camera,
##                                culled when off screen or too far. grp overrides the id's group ("citizens").
## Streams: a picked recording (PICKED[id] -> res:// path) or the synth placeholder (game/audio/sfx_synth.gd);
## an id with neither is silent and costs nothing (play returns false before touching a player).
## Voices: each group has a small pool and a cap; ui steals its oldest voice, world groups drop the new sound.
## The same id never starts twice within MIN_GAP_MS and never sounds more than PER_ID_MAX times at once.
## Idle cost: no _process, no timers; a play is a dictionary lookup + one player.

const Settings = preload("res://ui/settings.gd")
const AudioExit = preload("res://game/audio/audio_exit.gd")
const SYNTH_PATH := "res://game/audio/sfx_synth.gd"

const CAPS := {"ui": 4, "actions": 6, "ambience": 6, "creatures": 8, "citizens": 6}
const MIN_GAP_MS := 40
const PER_ID_MAX := 3
const CULL_MARGIN := 1.25            # play_at: beyond the view's half size x this = not played
const FALLOFF := 1.6                 # max_distance = view half diagonal x this

## id -> group, base dB, pitch spread (+-), and "src" when it reuses another id's sound.
const SOUNDS := {
	# UI (synth)
	"ui_click": {"g": "ui", "db": -4.0, "p": 0.03},
	"ui_open": {"g": "ui", "db": -4.0, "p": 0.0},
	"ui_close": {"g": "ui", "db": -4.0, "p": 0.0},
	"ui_toggle": {"g": "ui", "db": -5.0, "p": 0.02},
	"ui_tab": {"g": "ui", "db": -5.0, "p": 0.02},
	"ui_deny": {"g": "ui", "db": -3.0, "p": 0.0},
	"ui_place": {"g": "ui", "db": -2.0, "p": 0.04},
	"ui_cancel": {"g": "ui", "db": -3.0, "p": 0.03},
	"ui_road": {"g": "ui", "db": -4.0, "p": 0.05},
	"ui_pause": {"g": "ui", "db": -3.0, "p": 0.0},
	"ui_speed": {"g": "ui", "db": -4.0, "p": 0.0},
	"ui_waypoint": {"g": "ui", "db": -3.0, "p": 0.0},
	# hero actions + work impacts (recordings; colonists play the same ids on the citizens group)
	"chop": {"g": "actions", "db": -3.0, "p": 0.08},
	"mine_rock": {"g": "actions", "db": -3.0, "p": 0.08},
	"pick_bush": {"g": "actions", "db": -4.0, "p": 0.1},
	"harvest_crop": {"g": "actions", "db": -4.0, "p": 0.1},
	"tree_fall": {"g": "actions", "db": 0.0, "p": 0.05},
	"rock_break": {"g": "actions", "db": -1.0, "p": 0.06},
	"building_collapse": {"g": "actions", "db": 0.0, "p": 0.04},
	"swing": {"g": "actions", "db": -6.0, "p": 0.1},
	"step_grass": {"g": "actions", "db": -14.0, "p": 0.12},
	"step_sand": {"g": "actions", "db": -14.0, "p": 0.12},
	"step_rock": {"g": "actions", "db": -14.0, "p": 0.12},
	"step_snow": {"g": "actions", "db": -14.0, "p": 0.12},
	"step_water": {"g": "actions", "db": -12.0, "p": 0.12},
	"pickup": {"g": "actions", "db": -6.0, "p": 0.05},
	"deposit": {"g": "actions", "db": -5.0, "p": 0.03},
	# ambience one-shots (the loops are game/audio/ambience.gd's own players)
	"amb_birds": {"g": "ambience", "db": -8.0, "p": 0.06},
	"amb_owl": {"g": "ambience", "db": -8.0, "p": 0.04},
	"amb_thunder": {"g": "ambience", "db": -2.0, "p": 0.08},
	# ambience loops (game/audio/ambience.gd plays these on its own looping players; "loop" = never via play())
	"amb_day": {"g": "ambience", "db": -10.0, "p": 0.0, "loop": true},
	"amb_night": {"g": "ambience", "db": -10.0, "p": 0.0, "loop": true},
	"amb_temperate": {"g": "ambience", "db": -12.0, "p": 0.0, "loop": true},
	"amb_rain": {"g": "ambience", "db": -6.0, "p": 0.0, "loop": true},
	"amb_wind": {"g": "ambience", "db": -9.0, "p": 0.0, "loop": true},
	"amb_water": {"g": "ambience", "db": -9.0, "p": 0.0, "loop": true},
	"amb_fire": {"g": "ambience", "db": -8.0, "p": 0.0, "loop": true},
	"amb_burn": {"g": "ambience", "db": -4.0, "p": 0.0, "loop": true},
	# creatures + combat
	"grazer_call": {"g": "creatures", "db": -6.0, "p": 0.1},
	"grazer_flee": {"g": "creatures", "db": -5.0, "p": 0.08},
	"stalker_growl": {"g": "creatures", "db": -4.0, "p": 0.08},
	"stalker_howl": {"g": "creatures", "db": -6.0, "p": 0.05},
	"hit_flesh": {"g": "creatures", "db": -4.0, "p": 0.1},
	"creature_down": {"g": "creatures", "db": -3.0, "p": 0.06},
	"hero_hurt": {"g": "creatures", "db": -3.0, "p": 0.06},
	"sword_clash": {"g": "creatures", "db": -5.0, "p": 0.1},
	"arrow_shot": {"g": "creatures", "db": -6.0, "p": 0.1},
	"rifle_shot": {"g": "creatures", "db": -4.0, "p": 0.06},
	"bandit_shout": {"g": "creatures", "db": -5.0, "p": 0.08},
	"hero_knockout": {"g": "creatures", "db": -2.0, "p": 0.0},
	"hero_respawn": {"g": "creatures", "db": -4.0, "p": 0.0},
	"colonist_down": {"g": "citizens", "db": -4.0, "p": 0.06, "src": "hero_knockout"},
	# citizens at work
	"cit_hammer": {"g": "citizens", "db": -6.0, "p": 0.08},
	"cit_saw": {"g": "citizens", "db": -8.0, "p": 0.06},
	"cit_hoe": {"g": "citizens", "db": -8.0, "p": 0.08},
	"cit_anvil": {"g": "citizens", "db": -7.0, "p": 0.06},
}

## Owen's picks land here (id -> res:// path of an .ogg); empty until he picks. A pick wins over the synth.
const PICKED := {}

var played := 0                    # sounds started (tests)
var dropped := 0                   # refused: a cap, the per-id limit, or too soon after the same id
var culled := 0                    # play_at outside the view / too far
var last_id := ""
var last_group := ""
var enabled := true                # tests and the bench can switch every sound off

static var current: Node            # the live one (null when none: every static call is then a no-op)

var _rng := RandomNumberGenerator.new()
var _streams := {}                 # id -> AudioStream, or false = silent (cached either way)
var _last_ms := {}                 # id -> Time.get_ticks_msec() of its last start
var _flat := {}                    # group -> Array[AudioStreamPlayer]
var _pos := {}                     # group -> Array[AudioStreamPlayer2D]
var _ids := {}                     # player instance id -> sound id it is playing
var _started := {}                 # player instance id -> start msec (ui steals the oldest)
var _bus := {}                     # group -> StringName
var _bus_idx := {}                 # group -> int
var _world: Node2D                 # play_at parent (main's world_root); null = play_at plays flat
var _synth = null
var _synth_checked := false
var _warm_task := -1

## A UI sound from anywhere (options panel, HUD): no-op when no Sfx node is up.
static func ui(id: String) -> void:
	if current != null and is_instance_valid(current):
		current.play(id)

func _enter_tree() -> void:
	current = self

func _ready() -> void:
	name = "Sfx"
	process_mode = Node.PROCESS_MODE_ALWAYS   # UI clicks in the pause menu still sound
	_rng.seed = Time.get_ticks_usec()
	for g: String in Settings.GROUPS:
		_bus[g] = StringName(Settings.GROUP_BUS[g])
		_bus_idx[g] = Settings.group_bus_index(g)
		_flat[g] = []
		_pos[g] = []
	var sy = _synth_script()
	if sy != null:
		_warm_task = WorkerThreadPool.add_task(func(): sy.warm(), false, "sfx synth")

func _exit_tree() -> void:
	if current == self:
		current = null
	if _warm_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_warm_task)
		_warm_task = -1
	AudioExit.stop_and_flush(all_players())

## main.gd: positional sounds become children of this node (its local space = break_fx / colony_view local).
func attach_world(node: Node2D) -> void:
	if _world == node:
		return
	for g: String in _pos:
		for p in _pos[g]:
			if is_instance_valid(p):
				p.stop()
				p.queue_free()
		_pos[g] = []
	_world = node

func all_players() -> Array:
	var out: Array = []
	for g: String in _flat:
		out.append_array(_flat[g])
	for g: String in _pos:
		for p in _pos[g]:
			if is_instance_valid(p):
				out.append(p)
	return out

func has_id(id: String) -> bool:
	return SOUNDS.has(id)

func base_db(id: String) -> float:
	return float(SOUNDS[id].get("db", 0.0)) if SOUNDS.has(id) else 0.0

func group_of(id: String) -> String:
	return String(SOUNDS[id].g) if SOUNDS.has(id) else ""

func bus_of(group: String) -> StringName:
	return _bus.get(group, &"Master")

## Is the group's bus silent (its switch off, volume 0 or the master off)? Settings.apply_audio sets the bus mutes.
func group_silent(group: String) -> bool:
	var bi: int = _bus_idx.get(group, -1)
	return bi < 0 or AudioServer.is_bus_mute(bi)

## The stream an id plays (a pick, else its synth placeholder); null = silent for now.
func stream(id: String) -> AudioStream:
	var s = _streams.get(id)
	if s == null:
		s = _load(id)
		_streams[id] = s
	return s if s is AudioStream else null

func _load(id: String):
	var src := String(SOUNDS[id].get("src", id)) if SOUNDS.has(id) else id
	var path := String(PICKED.get(src, ""))
	if path != "" and ResourceLoader.exists(path):
		var r = load(path)
		if r is AudioStream:
			return r
	var sy = _synth_script()
	if sy != null and sy.has(src):
		var w = sy.stream(src, 0)
		if w != null:
			return w
	return false

func _synth_script():
	if not _synth_checked:
		_synth_checked = true
		if ResourceLoader.exists(SYNTH_PATH):
			_synth = load(SYNTH_PATH)
	return _synth

## Would `id` make a sound now (known, has a stream, its group's bus not silent)? Callers skip their work when not.
func can_play(id: String, group := "") -> bool:
	if not enabled or not SOUNDS.has(id):
		return false
	return not group_silent(group if group != "" else String(SOUNDS[id].g)) and stream(id) != null

## Test hook: drop every cached stream (after PICKED / synth changes).
func clear_cache() -> void:
	_streams.clear()

## A non-positional sound (UI, the hero's own). Returns true if it started.
func play(id: String, group := "") -> bool:
	return _start(id, group, false, Vector2.ZERO, 0.0)

## A positional sound at `local` (the attached world node's local space). Culled when off screen or too far.
func play_at(id: String, local: Vector2, group := "") -> bool:
	if _world == null or not is_instance_valid(_world):
		return _start(id, group, false, Vector2.ZERO, 0.0)
	var cam: Camera2D = _world.get_viewport().get_camera_2d() if _world.is_inside_tree() else null
	var reach := 0.0
	if cam != null:
		var half: Vector2 = _world.get_viewport().get_visible_rect().size * 0.5 / cam.zoom
		var d := local - cam.position
		if absf(d.x) > half.x * CULL_MARGIN or absf(d.y) > half.y * CULL_MARGIN:
			culled += 1
			return false
		reach = half.length() * FALLOFF
	return _start(id, group, true, local, reach)

func _start(id: String, group: String, positional: bool, local: Vector2, reach: float) -> bool:
	if not enabled or not SOUNDS.has(id):
		return false
	var info: Dictionary = SOUNDS[id]
	if info.get("loop", false):
		return false                          # loops belong to ambience.gd's own players
	var g := group if group != "" else String(info.g)
	if group_silent(g):
		return false
	var st := stream(id)
	if st == null:
		return false
	var now := Time.get_ticks_msec()
	if now - int(_last_ms.get(id, -100000)) < MIN_GAP_MS:
		dropped += 1
		return false
	var pool: Array = _pos[g] if positional else _flat[g]
	var playing := 0
	var same := 0
	var free_p = null
	var oldest = null
	var oldest_ms := 0
	for p in pool:
		if p.playing:
			playing += 1
			var pid: int = p.get_instance_id()
			if _ids.get(pid, "") == id:
				same += 1
			var ms: int = _started.get(pid, 0)
			if oldest == null or ms < oldest_ms:
				oldest = p
				oldest_ms = ms
		elif free_p == null:
			free_p = p
	if same >= PER_ID_MAX:
		dropped += 1
		return false
	var cap: int = CAPS.get(g, 4)
	if playing >= cap:
		if g != "ui" or oldest == null:
			dropped += 1
			return false
		free_p = oldest                       # ui: the newest click wins
	if free_p == null:
		if pool.size() >= cap:
			dropped += 1
			return false
		free_p = _new_player(g, positional)
		pool.append(free_p)
	var p = free_p
	p.stream = st
	p.volume_db = float(info.get("db", 0.0)) + _rng.randf_range(-1.0, 0.0)
	var spread := float(info.get("p", 0.0))
	p.pitch_scale = 1.0 + (_rng.randf_range(-spread, spread) if spread > 0.0 else 0.0)
	if positional:
		p.position = local
		p.max_distance = maxf(reach, 64.0)
	p.play()
	var pid: int = p.get_instance_id()
	_ids[pid] = id
	_started[pid] = now
	_last_ms[id] = now
	played += 1
	last_id = id
	last_group = g
	return true

func _new_player(g: String, positional: bool) -> Node:
	var p
	if positional:
		p = AudioStreamPlayer2D.new()
		p.attenuation = 1.0
		p.panning_strength = 0.8
		p.name = "Sfx2D_" + g
		_world.add_child(p)
	else:
		p = AudioStreamPlayer.new()
		p.name = "Sfx_" + g
		add_child(p)
	p.bus = _bus[g]
	return p

## Voices playing now in a group (flat + positional). Tests and the HUD meter.
func voices(group: String) -> int:
	var n := 0
	for p in _flat.get(group, []):
		if p.playing:
			n += 1
	for p in _pos.get(group, []):
		if is_instance_valid(p) and p.playing:
			n += 1
	return n

## Pool size per group (flat + positional): never above CAPS per kind.
func pool_size(group: String) -> int:
	return _flat.get(group, []).size() + _pos.get(group, []).size()

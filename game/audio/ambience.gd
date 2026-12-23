extends Node
## Lane sfx: world ambience on the Ambience bus. VIEW-ONLY: reads sim fields (day_time / is_night, storm_t, the
## world's tiles, the colony's campfires and burning buildings) and never writes them; its random one-shots use
## its own RandomNumberGenerator. main.gd adds one as its child "Ambience" after the Sfx node.
## Beds (looping, faded): amb_day / amb_night (crossfade at dusk and dawn), the biome bed (biome_bed(): ONE hook
## point, temperate only for now, because biomes are being reworked in another lane), amb_rain + amb_wind in a
## storm, amb_water near water, amb_fire near a lit campfire, amb_burn near a burning building.
## One-shots: amb_birds (temperate day), amb_owl (night), amb_thunder (storm), via Sfx.play.
## Cost: a Timer at TICK_S (4 Hz), started only when at least one ambience id has a sound file (refresh()); with
## none the timer never runs and nothing here costs a thing. The water look runs only when the listener's tile
## changes; the fire list is rebuilt every FIRE_EVERY ticks. Beds are recorded OGG loops (loop=true in their
## .import; _loop forces it again on the stream).

const Defs = preload("res://sim/defs.gd")
const MeView = preload("res://game/me_view.gd")
const AudioExit = preload("res://game/audio/audio_exit.gd")
const WeatherView = preload("res://game/weather_view.gd")   # lane sun-l5: the weather where you listen
const Weather = preload("res://sim/weather.gd")
const T = Defs.Terrain

const TICK_S := 0.25
const FADE_S := 2.0
const WATER_R := 7                       # tiles: water this close is heard (louder when nearer)
const FIRE_R := 8                        # tiles: a campfire / burning building this close is heard
const FIRE_EVERY := 4                    # ticks between fire-list rebuilds (1 Hz)
const BED_DAY_STORM := 0.35              # day / night beds under a storm
const BIRDS_CHANCE := 0.02               # per tick, temperate daytime, no storm: about one call per 12 s
const OWL_CHANCE := 0.008                # per tick at night: about one per 30 s
const THUNDER_CHANCE := 0.03             # per tick in a storm: about one per 8 s
const LOOPS := ["amb_day", "amb_night", "amb_temperate", "amb_rain", "amb_wind", "amb_water", "amb_fire", "amb_burn"]
const SHOTS := ["amb_birds", "amb_owl", "amb_thunder"]

var main                                  # game/main.gd
var me := 0                               # MP-VIEW: my pid (main._push_me); a rival's fires are heard only where I have explored
var active := false                       # some ambience id has a stream (the timer runs)
var ticks := 0                            # tests / bench
var want := {}                            # loop id -> 0..1 target level (last tick; tests read it)

var _timer: Timer
var _rng := RandomNumberGenerator.new()
var _players := {}                        # loop id -> AudioStreamPlayer (made on first need)
var _level := {}                          # loop id -> level its fade is heading to
var _fades := {}                          # loop id -> its running fade Tween
var _tile := Vector2i(-1073741824, 0)        # listener tile of the last water look
var _water := 0.0
var _fires: Array = []                    # Vector2i campfire tiles (lit = done)
var _burning: Array = []                  # Vector2i centres of buildings on fire

func _ready() -> void:
	name = "Ambience"
	_rng.seed = Time.get_ticks_usec()
	_timer = Timer.new()
	_timer.wait_time = TICK_S
	_timer.timeout.connect(tick)
	add_child(_timer)
	refresh()

## Quit: the beds loop forever, so two are always playing when the game quits (the day or night bed + the biome
## bed). Stop them and let the audio thread drop their playbacks (game/audio/audio_exit.gd), or each bed's .ogg and
## its packet sequence outlive the resource check: v0.1.8 dry run "4 resources still in use at exit".
func _exit_tree() -> void:
	for id in _fades:
		var tw: Tween = _fades[id]
		if tw != null and tw.is_valid():
			tw.kill()
	_fades.clear()
	AudioExit.stop_and_flush(_players.values())

## Start the timer if any ambience id can sound, else stop it and every bed (after a test injects streams).
## Sfx.has_sound never loads a file, so this costs nothing at startup (the takes are still loading then).
func refresh() -> void:
	var s = _sfx()
	active = false
	if s != null:
		for id: String in LOOPS + SHOTS:
			if s.has_sound(id):
				active = true
				break
	if active:
		if _timer.is_stopped():
			_timer.start()
	else:
		_timer.stop()
		_silence()

func _sfx() -> Node:
	return main.sfx if main != null else null

## Where the ear is: the camera's world tile (the free camera / build mode included).
func listener_tile() -> Vector2i:
	var p: Vector2 = main.camera.position + Vector2(main.chunks.origin_x, main.chunks.origin_y)
	return Vector2i(posmod(floori(p.x / Defs.TILE_PX), Defs.WORLD_W), floori(p.y / Defs.TILE_PX))

## THE biome hook: which bed plays for the listener's ground. Temperate only for now (another lane is reworking
## biomes): grass, forest, bushes and farmland are temperate; anything else has no biome bed.
static func biome_bed(terrain: int) -> String:
	match terrain:
		T.GRASS, T.FOREST, T.BUSH, T.BUSH_PICKED, T.STUMP, T.FARMLAND, T.CROP, T.RIPE, T.DIRT:
			return "amb_temperate"
	return ""

## One look (the Timer calls it; tests call it directly).
func tick() -> void:
	ticks += 1
	var s = _sfx()
	var sim = main.sim if main != null else null
	for id: String in LOOPS:
		want[id] = 0.0
	if s == null or sim == null or not s.enabled or not main.playing or main.title.visible or s.group_silent("ambience"):
		_apply(s)
		return
	var ear := listener_tile()
	# lane sun-l5: the listener's local night and weather (sun off: the one clock; weather off: today's storm, which
	# WeatherView.here reports as severe rain, so rain + wind + thunder exactly as before).
	var night: bool = sim.is_night_at(ear.x)
	var wx: Vector2i = WeatherView.here(sim, ear.x, ear.y)
	var storm: bool = wx.x == Weather.RAIN or wx.x == Weather.GALE
	var ground: int = sim.world.tile(ear.x, ear.y) if sim.world != null else T.GRASS
	var bed := biome_bed(ground)
	var beds := BED_DAY_STORM if storm else (0.5 if wx.x == Weather.SNOW else (0.7 if wx.x == Weather.FOG else 1.0))
	want["amb_night" if night else "amb_day"] = beds
	if bed != "":
		want[bed] = beds * (0.5 if night else 1.0)
	if storm:
		want["amb_rain"] = 1.0 if wx.x == Weather.RAIN else 0.6
	if storm or wx.x == Weather.SNOW:
		want["amb_wind"] = 1.0 if wx.x != Weather.SNOW else 0.6
	if ear != _tile:
		_tile = ear
		_water = _near_water(sim, ear)
	want["amb_water"] = _water
	if ticks % FIRE_EVERY == 1 or FIRE_EVERY <= 1:
		_find_fires(sim)
	want["amb_fire"] = _closeness(_fires, ear)
	want["amb_burn"] = _closeness(_burning, ear)
	_apply(s)
	# one-shots
	if storm:
		if wx.x == Weather.RAIN and wx.y >= 2 and _rng.randf() < THUNDER_CHANCE:
			s.play("amb_thunder")
	elif night:
		if _rng.randf() < OWL_CHANCE:
			s.play("amb_owl")
	elif bed == "amb_temperate" and _rng.randf() < BIRDS_CHANCE:
		s.play("amb_birds")

## 0..1: how close the nearest water tile is (a ring walk, every other tile; at most (2R+1)^2 / 4 looks).
func _near_water(sim, ear: Vector2i) -> float:
	if sim.world == null:
		return 0.0
	var best := WATER_R + 1
	for dy in range(-WATER_R, WATER_R + 1, 2):
		for dx in range(-WATER_R, WATER_R + 1, 2):
			if sim.world.tile(ear.x + dx, ear.y + dy) == T.WATER:
				best = mini(best, maxi(absi(dx), absi(dy)))
	return 0.0 if best > WATER_R else 1.0 - float(best) / float(WATER_R + 1)

func _find_fires(sim) -> void:
	_fires.clear()
	_burning.clear()
	if not MeView.is_mp(sim):
		if sim.colony != null:
			_fires_of(sim.colony, null)
		return
	# MP-VIEW: a fire is heard by distance from the ear, so every colony's counts (1 Hz). PvP fog: a rival's
	# campfire or burning building only where I have explored (MeView.sees_built, as its sprite); mine always.
	var my := me if me >= 0 and me < sim.players.size() else 0
	var ex = MeView.explore(sim, my)
	for pid in sim.players.size():
		if sim.players[pid].colony != null:
			_fires_of(sim.players[pid].colony, null if pid == my else ex)

## `ex` (MP, a rival colony): my explore; null = every fire (mine, or N=1).
func _fires_of(col, ex) -> void:
	for b: Dictionary in col.buildings:
		var burn := int(b.get("fire", 0)) > 0
		if not burn and not (b.kind == "campfire" and bool(b.done)):
			continue
		var c := Vector2i(int(b.x) + int(b.get("w", 1)) / 2, int(b.y) + int(b.get("h", 1)) / 2)
		if ex != null and not MeView.sees_built(ex, c.x, c.y):
			continue
		if burn:
			_burning.append(c)
		else:
			_fires.append(c)

static func _closeness(at: Array, ear: Vector2i) -> float:
	var best := FIRE_R + 1
	for p: Vector2i in at:
		var d := maxi(absi(Defs.wrap_dx(p.x, ear.x)), absi(p.y - ear.y))
		best = mini(best, d)
	return 0.0 if best > FIRE_R else 1.0 - float(best) / float(FIRE_R + 1)

## Fade every bed toward want[]; a bed going to 0 stops at the end of its fade. Players are made on first need,
## and only for ids that have a stream.
func _apply(s) -> void:
	for id: String in LOOPS:
		var w: float = want.get(id, 0.0)
		if absf(w - float(_level.get(id, 0.0))) < 0.04:
			continue
		var p: AudioStreamPlayer = _players.get(id)
		if p == null:
			if w <= 0.0:
				continue
			p = _make(s, id)
			if p == null:
				continue                          # no stream for this bed: silent, retried next tick (a dict lookup)
		_level[id] = w
		var to := float(s.base_db(id)) + linear_to_db(maxf(w, 0.001)) if s != null else -60.0
		if w > 0.0 and not p.playing:
			p.volume_db = -60.0
			p.play()
		var old: Tween = _fades.get(id)
		if old != null and old.is_valid():
			old.kill()
		var tw := p.create_tween()
		_fades[id] = tw
		tw.tween_property(p, "volume_db", to if w > 0.0 else -60.0, FADE_S)
		if w <= 0.0:
			tw.tween_callback(p.stop)

func _make(s, id: String) -> AudioStreamPlayer:
	if s == null:
		return null
	var st: AudioStream = s.stream(id)
	if st == null:
		return null
	_loop(st)
	var p := AudioStreamPlayer.new()
	p.name = "Amb_" + id
	p.stream = st
	p.bus = s.bus_of("ambience")
	add_child(p)
	_players[id] = p
	return p

static func _loop(st: AudioStream) -> void:
	if "loop" in st:                           # AudioStreamOggVorbis
		st.set("loop", true)

func _silence() -> void:
	for id in _fades:
		var tw: Tween = _fades[id]
		if tw != null and tw.is_valid():
			tw.kill()
	_fades.clear()
	for id in _players:
		var p: AudioStreamPlayer = _players[id]
		if is_instance_valid(p):
			p.stop()
	_level.clear()

## Beds playing now (tests).
func playing_beds() -> Array:
	var out: Array = []
	for id in _players:
		var p: AudioStreamPlayer = _players[id]
		if is_instance_valid(p) and p.playing:
			out.append(id)
	return out

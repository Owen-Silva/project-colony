extends RefCounted
## Done-alert sounds (lane qol-alerts; DESIGN "Done alerts"). Recorded since lane sfx-final (Owen 12-09: no
## code-made sound anywhere; every sound the same recorded style): one short OGG per alert kind,
## game/audio/sfx/alert_<kind>.ogg, found through the generated game/audio/sfx_index.gd (FILES["alert_<kind>"];
## tools/sfx_import.js). Each is loaded once and cached for the whole run; game/alerts.gd runs warm() on a
## WorkerThreadPool task at startup, so neither a frame nor the first alert waits for a file.

const SfxIndex = preload("res://game/audio/sfx_index.gd")
const KINDS := ["research", "building", "milestone", "trade"]
## Each kind's level in dB (the sound picks' final.json "db"; the files sit at the alerts target, -20 LUFS):
## milestone 1 dB over the rest, the rarest and biggest news.
const DB := {"research": -1.0, "building": -1.0, "milestone": 0.0, "trade": -1.0}

static var _cache := {}               # kind -> AudioStream, or false = no file (guarded by _lock: warm() runs on a worker thread)
static var _lock := Mutex.new()

## The res:// file a kind plays ("" = none). Alerts never vary: a kind with several takes uses its first.
static func file_of(kind: String) -> String:
	var files: Array = SfxIndex.FILES.get("alert_" + kind, [])
	return String(files[0]) if not files.is_empty() else ""

## The cached sound for a kind (loaded on first use; unknown kinds get the building sound); null = no file.
static func stream(kind: String) -> AudioStream:
	if not KINDS.has(kind):
		kind = "building"
	_lock.lock()
	var s = _cache.get(kind)
	_lock.unlock()
	if s == null:
		var p := file_of(kind)
		var r = load(p) if p != "" and ResourceLoader.exists(p) else null
		s = r if r is AudioStream else false
		_lock.lock()
		if _cache.has(kind):
			s = _cache[kind]                  # another thread finished first: one stream per kind
		else:
			_cache[kind] = s
		_lock.unlock()
	return s if s is AudioStream else null

## Loads every kind's sound: game/alerts.gd runs this on a WorkerThreadPool task at startup.
## A kind's level in dB (unknown kinds play the building sound, so they get its level).
static func db_of(kind: String) -> float:
	return float(DB.get(kind if KINDS.has(kind) else "building", 0.0))

static func warm() -> void:
	for k in KINDS:
		stream(k)

static func is_cached(kind: String) -> bool:
	_lock.lock()
	var has := _cache.has(kind)
	_lock.unlock()
	return has

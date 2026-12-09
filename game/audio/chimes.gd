extends RefCounted
## Done-alert chimes (lane qol-alerts; DESIGN "Done alerts"): soft, short bell tones synthesized here from PCM
## (no audio files; made by us). One AudioStreamWAV per alert kind, built once and cached for the whole run.
## A note = fundamental + two quieter overtones from a one-cycle wavetable, 6 ms attack, exponential decay
## (multiplicative recurrence: no exp()/sin() per sample), the last 30 ms faded to silence. Peak -10 dBFS.

const RATE := 22050
const TABLE := 512                    # one cycle of the note's waveform
const PEAK := 0.32                    # -10 dBFS: soft beside the music
const KINDS := ["research", "building", "milestone", "trade"]

## kind -> [length s, decay tau s, [[start s, Hz, gain], ...]]
const SPEC := {
	# a rising open fifth then the octave: "figured it out"
	"research": [0.95, 0.30, [[0.0, 440.0, 0.8], [0.08, 659.25, 0.8], [0.16, 880.0, 1.0]]],
	# a low, warm two-note "done" (G4 -> C5)
	"building": [0.75, 0.22, [[0.0, 392.0, 0.9], [0.09, 523.25, 1.0]]],
	# a slow major arpeggio up to the octave, longer tail
	"milestone": [1.25, 0.40, [[0.0, 523.25, 0.7], [0.10, 659.25, 0.7], [0.20, 783.99, 0.8], [0.30, 1046.5, 1.0]]],
	# two quick high notes: a coin-like clink
	"trade": [0.55, 0.15, [[0.0, 987.77, 0.8], [0.06, 1318.51, 1.0]]],
}

static var _cache := {}               # kind -> AudioStreamWAV (guarded by _lock: game/alerts.gd warms it on a worker thread)
static var _table := PackedFloat32Array()
static var _lock := Mutex.new()

## The cached chime for a kind (built on first use; unknown kinds get the building chime).
static func stream(kind: String) -> AudioStreamWAV:
	if not SPEC.has(kind):
		kind = "building"
	_lock.lock()
	var w: AudioStreamWAV = _cache.get(kind)
	_lock.unlock()
	if w == null:
		w = build(kind)
		_lock.lock()
		if _cache.has(kind):
			w = _cache[kind]                  # another thread finished first: one stream per kind
		else:
			_cache[kind] = w
		_lock.unlock()
	return w

## Builds every chime (~0.4 s of GDScript in a debug build): game/alerts.gd runs this on a WorkerThreadPool task
## at startup, so neither a frame nor the first alert pays for it.
static func warm() -> void:
	for k in KINDS:
		stream(k)

static func is_cached(kind: String) -> bool:
	_lock.lock()
	var has := _cache.has(kind)
	_lock.unlock()
	return has

static func _wavetable() -> PackedFloat32Array:
	_lock.lock()
	if _table.is_empty():
		var tab := PackedFloat32Array()
		tab.resize(TABLE)
		for i in TABLE:
			var ph := TAU * float(i) / float(TABLE)
			tab[i] = sin(ph) + 0.22 * sin(2.0 * ph) + 0.06 * sin(3.0 * ph)
		_table = tab
	var out := _table
	_lock.unlock()
	return out

static func build(kind: String) -> AudioStreamWAV:
	var spec: Array = SPEC[kind]
	var n := int(float(spec[0]) * RATE)
	var tau: float = spec[1]
	var buf := PackedFloat32Array()
	buf.resize(n)
	var tab := _wavetable()
	var k := exp(-1.0 / (tau * RATE))                 # per-sample decay
	var attack := int(0.006 * RATE)
	for note: Array in spec[2]:
		var start := int(float(note[0]) * RATE)
		var inc := float(note[1]) * TABLE / RATE
		var env: float = note[2]
		var ph := 0.0
		for i in range(start, n):
			var a := env
			var j := i - start
			if j < attack:
				a *= float(j) / attack
			buf[i] += tab[int(ph) & (TABLE - 1)] * a
			ph += inc
			if ph >= TABLE:
				ph -= TABLE
			env *= k
	# fade out the tail, normalise to PEAK, write 16-bit little-endian PCM
	var fade := int(0.03 * RATE)
	var peak := 0.0001
	for i in n:
		if i >= n - fade:
			buf[i] *= float(n - i) / fade
		peak = maxf(peak, absf(buf[i]))
	var g := PEAK / peak * 32767.0
	var bytes := PackedByteArray()
	bytes.resize(n * 2)
	for i in n:
		bytes.encode_s16(i * 2, int(buf[i] * g))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.loop_mode = AudioStreamWAV.LOOP_DISABLED
	w.data = bytes
	return w

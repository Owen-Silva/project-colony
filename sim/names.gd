extends RefCounted
## Deterministic planet names. Pure: no nodes, no Input, no wall clock, no Godot hash() (its output may
## change between engine versions; ours is a fixed integer hash).
## planet_name(seed, variant): variant = reroll index (Create New World's Reroll button adds 1).
## Names are built from syllable rules: one word ("Veyra", "Tessarin") or two ("Tal Oren", "Kesh Andor"),
## 4-12 letters (spaces not counted), every word capitalised, no run of 3 consonants or 3 vowels.
## Offensive substrings (BLOCKLIST) and a few real places (REAL_PLACES, whole words) are rejected by rerolling.

const FALLBACK := "Veyra"
const MIN_LETTERS := 4
const MAX_LETTERS := 12

# Weighted by repetition. "y" counts as a vowel in the pronounceability rule.
const ONSETS := ["b", "d", "f", "g", "h", "k", "k", "l", "l", "m", "n", "n", "p", "r", "r", "s", "s", "t", "t", "v", "v",
	"z", "th", "sh", "kr", "dr", "tr", "br", "vr", "st", "sk", "kh"]
const OPEN_ONSETS := ["", "", ""]          # extra chance a medial syllable starts with its vowel (Oren, Andor)
const VOWELS := ["a", "a", "a", "e", "e", "e", "i", "i", "o", "o", "u"]
const DIPHTHONGS := ["ey", "ai", "ae", "ei", "au"]   # first syllable only (Veyra, Kaitos)
const MID_CODAS := ["", "", "", "", "", "n", "r", "l", "n", "r", "s"]
const END_CODAS := ["", "", "", "n", "n", "r", "r", "l", "s", "th", "sh", "k", "m", "x", "nd", "rn", "ld", "st"]
const END_VOWELS := ["a", "a", "e", "i", "o", "is", "ia", "or", "en", "ar", "us", "ix"]   # optional open endings

const BLOCKLIST := ["fuck", "fuk", "shit", "cunt", "nigg", "nigr", "niga", "fag", "dick", "cock", "piss", "slut", "whor",
	"rape", "porn", "anal", "anus", "penis", "vagin", "tit", "twat", "wank", "bitch", "bastard", "nazi", "hitler",
	"kkk", "jizz", "cum", "ass", "arse", "sex", "semen", "spunk", "dildo", "homo", "retard", "spic", "kike", "chink",
	"gook", "coon", "tranny", "turd", "butt", "boob", "puss", "fart", "sperm", "poop", "pee", "crap", "damn", "hell",
	"kill", "die", "dead", "satan", "jew", "isis", "kys", "nip", "dyke", "wog", "paki", "gay", "lesb", "pedo", "nonce",
	"slag", "tard", "skank", "hore", "tits", "kunt", "phuk", "shat", "shyt", "nads", "bum", "knob", "prick", "fanny"]

const REAL_PLACES := ["paris", "rome", "oslo", "lima", "cuba", "peru", "chad", "mali", "iran", "iraq", "togo", "nepal",
	"india", "china", "japan", "texas", "kenya", "yemen", "oman", "qatar", "malta", "tonga", "samoa", "fiji", "laos",
	"niger", "benin", "gabon", "sudan", "congo", "ghana", "egypt", "syria", "italy", "spain", "wales", "berlin",
	"london", "milan", "tokyo", "delhi", "dubai", "cairo", "lagos", "kabul", "seoul", "riga", "baku", "doha", "kiev",
	"minsk", "rabat", "tunis", "accra", "dakar", "quito", "aden", "lyon", "nice", "bonn", "tula", "ohio", "utah",
	"iowa", "idaho", "maine", "asia", "europa", "mars", "venus", "terra", "earth", "luna", "sol", "titan", "vega",
	"sirius", "kansas", "dallas", "boston", "denver", "vienna", "sofia", "malmo", "bern", "basel", "turin", "pisa",
	"siena", "genoa", "kyoto", "osaka", "nara", "kobe", "lhasa", "sana", "hanoi", "dili", "male", "tirana", "skopje",
	"zagreb", "split", "derby", "leeds", "york", "bath", "kent", "essex", "devon", "perth", "darwin", "hobart"]

## Our own 32-bit integer hash (lowbias-style; multipliers kept small so 64-bit ints never overflow).
static func hash32(x: int) -> int:
	x &= 0xffffffff
	x = ((x >> 16) ^ x) * 0x45d9f3b & 0xffffffff
	x = ((x >> 16) ^ x) * 0x45d9f3b & 0xffffffff
	x = (x >> 16) ^ x
	return x & 0xffffffff

## Tiny deterministic stream: st[0] is the state.
static func _next(st: Array, n: int) -> int:
	st[0] = hash32(int(st[0]) + 0x9e3779b)
	return int(st[0]) % n

static func _pick(st: Array, arr: Array) -> String:
	return arr[_next(st, arr.size())]

static func planet_name(seed: int, variant: int = 0) -> String:
	var st := [hash32(hash32(seed & 0xffffffff) ^ hash32((variant & 0xffff) * 0x2c1b3c6d + 0x51ed27))]
	for attempt in 64:
		var n := _build(st)
		if _length_ok(n) and is_pronounceable(n) and is_clean(n):
			return n
	return FALLBACK

static func _build(st: Array) -> String:
	var form := _next(st, 100)
	if form < 25:
		# Two words: a short clipped first word (Tal, Kesh) + a 2-syllable second word (Oren, Andor).
		var a := _word(st, 1, true, false)
		var b := _word(st, 2, false, true)
		return a.capitalize() + " " + b.capitalize()
	var syl := 2 if form < 78 else 3
	return _word(st, syl, false, false).capitalize()

## A word of `syl` syllables. clipped: one closed syllable (Tal, Kesh, Vorn).
static func _word(st: Array, syl: int, clipped: bool, open_start: bool) -> String:
	var w := ""
	for i in syl:
		var onset := _pick(st, ONSETS)
		if i > 0 or open_start:
			# A vowel-initial syllable only after a consonant (no "aa"/"oa" hiatus), or word-initially.
			var after_cons := i > 0 and not _is_vowel(w[w.length() - 1])
			if (after_cons and _next(st, 4) == 0) or (open_start and i == 0 and _next(st, 2) == 0):
				onset = ""
		# Medial: avoid a consonant cluster after a coda (keeps max two consonants in a row).
		if i > 0 and w != "" and not _is_vowel(w[w.length() - 1]) and onset.length() > 1:
			onset = onset.substr(1) if onset.length() > 1 and onset[1] != "h" else onset[0]
		var v := _pick(st, VOWELS)
		if i == 0 and _next(st, 5) == 0:
			v = _pick(st, DIPHTHONGS)
		var last := i == syl - 1
		var coda := ""
		if clipped:
			coda = _pick(st, ["n", "l", "r", "sh", "th", "k", "m", "s", "rn", "x"])
		elif last:
			if _next(st, 3) == 0:
				v = _pick(st, END_VOWELS)
			else:
				coda = _pick(st, END_CODAS)
		else:
			coda = _pick(st, MID_CODAS)
		# Smoothing: no coda after a diphthong mid-word (Dreyrkur), no r..r in one syllable (Brorn),
		# no coda doubling the next sound (Stairron is avoided by the check at the next onset).
		if v.length() > 1 and not last:
			coda = ""
		if onset.contains("r") and coda.contains("r"):
			coda = coda.replace("r", "")
		if i > 0 and onset != "" and w != "" and w[w.length() - 1] == onset[0]:
			onset = onset.substr(1)
		w += onset + v + coda
	return w

static func _is_vowel(c: String) -> bool:
	return "aeiouy".contains(c.to_lower())

static func _length_ok(n: String) -> bool:
	var letters := n.replace(" ", "").length()
	if letters < MIN_LETTERS or letters > MAX_LETTERS:
		return false
	for w in n.split(" "):
		if w.length() < 3:
			return false
	return true

## The pronounceability rule the tests check: letters and single spaces only, each word capitalised,
## has a vowel, no 3 consonants or 3 vowels in a row, no letter tripled.
static func is_pronounceable(n: String) -> bool:
	if n == "" or n.begins_with(" ") or n.ends_with(" ") or n.contains("  "):
		return false
	for w in n.split(" "):
		if w == "" or w[0] != w[0].to_upper():
			return false
		var lw := w.to_lower()
		var has_v := false
		var cons := 0
		var vows := 0
		for i in lw.length():
			var c := lw[i]
			if c < "a" or c > "z":
				return false
			if _is_vowel(c):
				has_v = true
				vows += 1
				cons = 0
			else:
				cons += 1
				vows = 0
			if cons >= 3 or vows >= 3:
				return false
			if i >= 2 and lw[i - 1] == c and lw[i - 2] == c:
				return false
		if not has_v:
			return false
	return true

## Case-insensitive: no BLOCKLIST substring anywhere (spaces ignored), no word (or the whole name) a real place.
static func is_clean(name: String) -> bool:
	var low := name.to_lower()
	var joined := low.replace(" ", "")
	for b in BLOCKLIST:
		if joined.contains(b):
			return false
	if REAL_PLACES.has(joined):
		return false
	for w in low.split(" ", false):
		if REAL_PLACES.has(w):
			return false
	return true

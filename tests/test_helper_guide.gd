extends RefCounted
## Lane helper: the in-game helper's game guide (tools/helper_guide_text.gd, written by tools/gen_helper_guide.gd).
## Pure and fast: builds the text in memory, never writes files.

const GuideText = preload("res://tools/helper_guide_text.gd")
const Defs = preload("res://sim/defs.gd")
const Contract = preload("res://ui/contract.gd")
const Tech = preload("res://sim/tech.gd")

const REGEN := " (run: <console exe> --headless --path . -s tools/gen_helper_guide.gd, then commit both files)"

var _text := ""

func _guide() -> String:
	if _text == "":
		_text = GuideText.build()
	return _text

func test_helper_guide_committed_files_are_current(t) -> void:
	var text := _guide()
	t.check(GuideText.read_file(GuideText.MD_PATH) == text, "server/helper/guide/GUIDE.md is stale" + REGEN)
	t.check(GuideText.read_file(GuideText.JS_PATH) == GuideText.js_module(text), "server/helper/src/guide.js is stale" + REGEN)

func test_helper_guide_is_deterministic_and_clean(t) -> void:
	var text := _guide()
	t.check(GuideText.build() == text, "two builds of the guide differ (sort anything with unfixed order)")
	t.check(not text.contains("\r"), "the guide has CR characters (LF only)")
	t.check(text.length() > 15000, "the guide is suspiciously short: %d chars" % text.length())
	var bad: Array = []
	for i in text.length():
		var c := text.unicode_at(i)
		if c > 126 or (c < 32 and c != 10):
			bad.append(i)
			break
	t.check(bad.is_empty(), "the guide has a non-ASCII or control character at %s" % str(bad))

func test_helper_guide_names_every_building_tech_resource_difficulty(t) -> void:
	var text := _guide()
	var missing: Array = []
	for e in Contract.catalog_all():
		if not text.contains(String(e.name)):
			missing.append("building " + String(e.name))
	for n in Tech.NODES:
		if not text.contains(String(n.name)):
			missing.append("tech " + String(n.name))
	for r in Defs.RES_NAMES:
		if not text.contains(String(r)):
			missing.append("resource " + String(r))
	for d in Defs.DIFFICULTY_NAMES:
		if not text.contains(String(d)):
			missing.append("difficulty " + String(d))
	t.check(missing.is_empty(), "missing from the guide: %s" % ", ".join(missing))

func test_helper_guide_tells_of_cargo_routes(t) -> void:
	var trip := _guide().get_slice("## Your first trip", 1).get_slice("\n## ", 0)
	for words: String in ["\"Cargo route\"", "\"Start the route\"", "\"Stop the route\"", "\"Keep in town\"", "up to %d kinds" % GuideText.Routes.KINDS,
			"at most %d in all each way" % GuideText.Manifest.MAX_GOODS, "(up to %d)" % GuideText.Routes.DAYS_MAX]:
		t.check(trip.contains(words), "the space part says: %s" % words)

func test_helper_guide_tells_who_stays_behind(t) -> void:
	var trip := _guide().get_slice("## Your first trip", 1).get_slice("\n## ", 0)
	for words: String in ["your last ship with fuel there", "without your hero, the game asks first", "Another rocket then has to come and get your hero"]:
		t.check(trip.contains(words), "the space part says: %s" % words)

func test_helper_guide_js_module_parses(t) -> void:
	var text := _guide()
	var js := GuideText.js_module(text)
	var lines := js.split("\n")
	var version_line := ""
	var guide_line := ""
	for l in lines:
		if l.begins_with("export const GUIDE_VERSION = "):
			version_line = l
		elif l.begins_with("export const GUIDE = "):
			guide_line = l
	t.check(version_line == "export const GUIDE_VERSION = \"%s\";" % GuideText.version(text), "GUIDE_VERSION line: " + version_line)
	t.check(GuideText.version(text).length() == 12, "version is 12 hex chars")
	t.check(guide_line.ends_with(";"), "GUIDE line ends with ;")
	var lit := guide_line.trim_prefix("export const GUIDE = ").trim_suffix(";")
	var back = JSON.parse_string(lit)
	t.check(back is String and String(back) == text, "the GUIDE string literal does not round-trip to the guide text")
	t.check(js.ends_with("\n") and not js.contains("\r"), "guide.js ends with LF and has no CR")

extends SceneTree
## Writes the in-game helper's game guide from the game's real data (tools/helper_guide_text.gd builds the text):
##   server/helper/guide/GUIDE.md   the guide (markdown, LF, UTF-8)
##   server/helper/src/guide.js     the same text as a JS module for the Cloudflare Worker (GUIDE_VERSION + GUIDE)
## Usage (from the project folder):
##   <console exe> --headless --path . -s tools/gen_helper_guide.gd             write both files
##   <console exe> --headless --path . -s tools/gen_helper_guide.gd -- --check  compare only; exit 1 if either differs
## Prints one line: "GUIDE written: N chars, ~M tokens (chars/3.5), version <hash>" (or "GUIDE check: ...").
## tests/test_helper_guide.gd fails when the committed files are stale: rerun this after changing game data.

const GuideText = preload("res://tools/helper_guide_text.gd")

func _init() -> void:
	var check := OS.get_cmdline_user_args().has("--check")
	var text: String = GuideText.build()
	var js: String = GuideText.js_module(text)
	var version: String = GuideText.version(text)
	var tokens := int(round(text.length() / 3.5))
	if check:
		var stale: Array = []
		if GuideText.read_file(GuideText.MD_PATH) != text:
			stale.append(GuideText.MD_PATH)
		if GuideText.read_file(GuideText.JS_PATH) != js:
			stale.append(GuideText.JS_PATH)
		if stale.is_empty():
			print("GUIDE check: up to date, %d chars, ~%d tokens (chars/3.5), version %s" % [text.length(), tokens, version])
			quit(0)
		else:
			print("GUIDE check: STALE %s; run tools/gen_helper_guide.gd" % ", ".join(stale))
			quit(1)
		return
	var err := GuideText.write_file(GuideText.MD_PATH, text)
	if err == "":
		err = GuideText.write_file(GuideText.JS_PATH, js)
	if err != "":
		print("GUIDE write failed: " + err)
		quit(1)
		return
	print("GUIDE written: %d chars, ~%d tokens (chars/3.5), version %s" % [text.length(), tokens, version])
	quit(0)

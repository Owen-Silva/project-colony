extends RefCounted
## lane dev-channel: the "Project Colony Dev" build (game/dev_build.gd): version stamp parsing, the DEV badge text,
## the multiplayer channel words, the dev updater channel (game/updater.gd: releases/tags/dev, build-sha compare) and
## that the release channel still ignores the dev prerelease. The real exports/user dirs are
## tools/cloud_export_smoke_dev_win.sh; the badge screenshots tools/cloud_dev_shots.sh.

const DevBuild = preload("res://game/dev_build.gd")
const Updater = preload("res://game/updater.gd")
const DevBadge = preload("res://ui/dev_badge.gd")
const Session = preload("res://net/session.gd")
const GameVersion = preload("res://ui/home/game_version.gd")

func _dev_json(extra := {}) -> String:
	var d := {
		"tag_name": "dev", "draft": false, "prerelease": true,
		"name": "Project Colony Dev 0.1.10-dev.abc1234",
		"body": "Latest reviewed code.\n\nBuild: 0.1.10-dev.abc1234 (2026-12-10)",
		"html_url": "https://github.com/Owen-Silva/project-colony/releases/tag/dev",
		"assets": [
			{"name": "ProjectColony-dev.exe", "browser_download_url": "https://x/ProjectColony-dev.exe"},
			{"name": "ProjectColony-dev.exe.sha256", "browser_download_url": "https://x/ProjectColony-dev.exe.sha256"},
		],
	}
	d.merge(extra, true)
	return JSON.stringify(d)

func test_dev_build_version_parts(t) -> void:
	t.check(not DevBuild.is_dev(), "the suite runs without the dev feature")
	t.check(DevBuild.sha_of("0.1.10-dev.abc1234") == "abc1234", "sha from stamp")
	t.check(DevBuild.sha_of("0.1.10-dev.ABC1234def") == "abc1234def", "sha lowercased, longer ok")
	for v in ["0.1.10", "0.1.10-dev", "0.1.10-dev.", "0.1.10-dev.abc12", "0.1.10-dev.xyz1234", ""]:
		t.check(DevBuild.sha_of(v) == "", "no sha in '%s'" % v)
	t.check(DevBuild.is_dev_version("0.1.10-dev.abc1234") and DevBuild.is_dev_version("0.1.10-dev"), "dev versions")
	t.check(not DevBuild.is_dev_version("0.1.10"), "release version is not dev")
	t.check(DevBuild.channel_version("0.1.10", false) == "0.1.10", "release keeps its version")
	t.check(DevBuild.channel_version("0.1.10", true) == "0.1.10-dev", "unstamped dev gets -dev")
	t.check(DevBuild.channel_version("0.1.10-dev.abc1234", true) == "0.1.10-dev.abc1234", "stamped dev unchanged")
	t.check(Session.game_version() == DevBuild.channel_version(
		String(ProjectSettings.get_setting("application/config/version", "0")), false), "session version from source = release")

func test_dev_build_badge_text(t) -> void:
	t.check(DevBuild.badge_text("0.1.10-dev.abc1234", "2026-12-10") == "DEV abc1234 2026-12-10", "full badge")
	t.check(DevBuild.badge_text("0.1.10-dev.abc1234", "") == "DEV abc1234", "no date")
	t.check(DevBuild.badge_text("0.1.10", " ") == "DEV unstamped", "unstamped")
	t.check(DevBuild.current_badge_text().begins_with("DEV "), "current badge: %s" % DevBuild.current_badge_text())
	t.check(not DevBadge.wanted(), "no badge in a source run without --dev-badge")

## lane space-test: the space test build has its own name, its own words and no updates; the others keep theirs.
func test_dev_build_space_test_words(t) -> void:
	var ver := "space-test-dev.abc1234"
	t.check(not DevBuild.is_space_test() and GameVersion.text().begins_with("v"), "a source run is not the space test: %s" % GameVersion.text())
	DevBuild.force_space_test = true
	var badge := DevBuild.badge_text(ver, "2026-12-24")
	var line := GameVersion.text()
	var dev := DevBuild.is_dev()
	var wanted := DevBadge.wanted()
	DevBuild.force_space_test = false
	t.check(badge == "SPACE TEST abc1234 2026-12-24", "badge: %s" % badge)
	t.check(dev and wanted, "a space test is a dev build and shows the badge")
	t.check(line.begins_with("Space test build") and not line.contains(String(ProjectSettings.get_setting("application/config/version"))),
		"the title line names no released version: %s" % line)
	t.check(DevBuild.space_test_text(ver) == "Space test build abc1234", "with the stamp: %s" % DevBuild.space_test_text(ver))
	t.check(DevBuild.is_dev_version(ver) and DevBuild.sha_of(ver) == "abc1234", "the stamp still reads as a dev version")
	var w := DevBuild.channel_mismatch_text(ver, "0.3.2")
	t.check(w.begins_with("This is a dev build (space-test-dev.abc1234)"), "a released host refuses it: %s" % w)
	t.check(DevBuild.channel_mismatch_text("0.3.2", ver).begins_with("The host runs a dev build"), "and it refuses a released game")

func test_dev_build_space_test_folder(t) -> void:
	var names := {}
	for key in ["application/config/name", "application/config/name.dev", "application/config/name.spacetest"]:
		names[String(ProjectSettings.get_setting(key, ""))] = true
	t.check(names.size() == 3 and not names.has(""), "three builds, three names, so three save folders: %s" % [names.keys()])
	for key in ["application/config/use_custom_user_dir", "application/config/use_custom_user_dir.spacetest"]:
		t.check(not bool(ProjectSettings.get_setting(key, false)), "no shared folder: %s" % key)
	var cfg := ConfigFile.new()
	if cfg.load("res://export_presets.cfg") != OK:
		t.check(false, "export_presets.cfg reads")
		return
	var seen := 0
	for sec in cfg.get_sections():
		if String(cfg.get_value(sec, "name", "")) != "Windows Space Test":
			continue
		seen += 1
		t.check(cfg.get_value(sec, "custom_features", "") == DevBuild.SPACE_FEATURE, "the preset carries only the space test tag")
		t.check(cfg.get_value(sec + ".options", "application/product_name", "") == "Project Colony Space Test", "product name")
	t.check(seen == 1, "one space test preset")

func scene_test_dev_build_space_test_never_updates(t) -> void:
	DevBuild.force_space_test = true
	var u = Updater.new()
	t.root.add_child(u)
	DevBuild.force_space_test = false
	t.check(not u.active and u.ui == null, "the space test never looks for an update")
	u.queue_free()

func test_dev_build_mp_words(t) -> void:
	var a := DevBuild.channel_mismatch_text("0.1.10-dev.abc1234", "0.1.10")
	t.check(a.begins_with("This is a dev build") and a.contains("v0.1.10"), "dev client, release host: %s" % a)
	var b := DevBuild.channel_mismatch_text("0.1.10", "0.1.10-dev.abc1234")
	t.check(b.begins_with("The host runs a dev build") and b.contains("Release builds cannot join"), "release client, dev host: %s" % b)
	var c := DevBuild.channel_mismatch_text("0.1.10-dev.abc1234", "0.1.10-dev.def5678")
	t.check(c.begins_with("Dev build mismatch") and c.contains("abc1234") and c.contains("def5678"), "two dev shas: %s" % c)
	var d := DevBuild.channel_mismatch_text("0.1.9", "0.1.10")
	t.check(d == "Version mismatch: you have 0.1.9, the host has 0.1.10. You need to update the game to 0.1.10.", "older joiner (numeric 0.1.9 < 0.1.10): %s" % d)

## v0.2.2: a newer joiner is not told to update; the host is. An older host's old line is re-worded on the joiner.
func test_dev_build_mp_newer_joiner(t) -> void:
	var e := DevBuild.channel_mismatch_text("0.2.1", "0.2.0")
	t.check(e == "Version mismatch: you have 0.2.1, the host has 0.2.0. The host needs to update the game to 0.2.1.",
		"newer joiner: the host updates: %s" % e)
	var f := DevBuild.channel_mismatch_text("0.1.10", "0.1.9")
	t.check(f.ends_with("The host needs to update the game to 0.1.10."), "numeric compare (0.1.10 > 0.1.9): %s" % f)
	t.check(DevBuild.channel_mismatch_text("0.2.1", "0.2.1") == DevBuild.same_version_text("0.2.1"), "same version (proto differs): its own words")
	t.check(DevBuild.channel_mismatch_text("?", "0.2.1").ends_with("Update the game first."), "unreadable joiner version: old words")
	# joiner side: an older host's refusal names both versions
	var old_line := "Version mismatch: you have 0.2.1, the host has 0.2.0. Update the game first."
	t.check(DevBuild.joiner_refusal_text(old_line) == e, "joiner re-words an older host's line: %s" % DevBuild.joiner_refusal_text(old_line))
	var older := "Version mismatch: you have 0.2.0, the host has 0.2.1. Update the game first."
	var older_new := "Version mismatch: you have 0.2.0, the host has 0.2.1. You need to update the game to 0.2.1."
	t.check(DevBuild.joiner_refusal_text(older) == older_new, "an older host's line to an older joiner names who updates: %s" % DevBuild.joiner_refusal_text(older))
	t.check(DevBuild.joiner_refusal_text(older_new) == older_new, "the new line passes through unchanged")
	t.check(DevBuild.joiner_refusal_text("Wrong invite code.") == "Wrong invite code.", "other refusals unchanged")
	t.check(Session.close_why(4001, old_line, false, false) == e, "close frame reason re-worded too")

## v0.2.3: the host's refusal says who must update, both ways; the rule itself (exact version + protocol) is unchanged.
func test_dev_build_mp_who_updates(t) -> void:
	var older := DevBuild.channel_mismatch_text("0.2.2", "0.2.3")
	t.check(older == "Version mismatch: you have 0.2.2, the host has 0.2.3. You need to update the game to 0.2.3.", "older joiner: you update: %s" % older)
	var newer := DevBuild.channel_mismatch_text("0.2.3", "0.2.2")
	t.check(newer == "Version mismatch: you have 0.2.3, the host has 0.2.2. The host needs to update the game to 0.2.3.", "newer joiner: the host updates: %s" % newer)
	t.check(DevBuild.channel_mismatch_text("0.9.9", "0.10.0").ends_with("You need to update the game to 0.10.0."), "numeric, not text, compare")
	t.check(DevBuild.channel_mismatch_text("v0.2.2", "0.2.3").contains("You need to update"), "a leading v still parses")
	t.check(not DevBuild.channel_mismatch_text("0.2.3", "0.2.3").contains("needs to update"), "same version (protocol differs): neither side is named the old one")
	t.check(DevBuild.channel_mismatch_text("0.2.x", "0.2.3").ends_with("Update the game first."), "unreadable: neutral words")
	t.check(Session.PROTO == 25, "protocol 25 since the space version took in the version after v0.3.3 (23 and 24 are the two apart)")
	t.check(Session.close_why(4001, older, false, false) == older, "close frame: the new line is shown as is")

## v0.2.5 (lane updater-dl): a joiner from before the slow-link updater fix is told to download once, by a link that
## survives the 120-character close reason an old client may show instead of the "refuse" message.
func test_dev_build_mp_download_once(t) -> void:
	for old in ["0.2.0", "0.2.1", "0.2.3", "0.2.4"]:
		for host in [DevBuild.UPDATER_FIXED_IN, "0.2.10", "0.10.0", "1.0.0"]:
			var w := DevBuild.channel_mismatch_text(old, host)
			t.check(w == "Version mismatch: download %s once from %s (your %s can't update itself)." % [host, DevBuild.DOWNLOAD_PAGE, old],
				"%s -> %s: %s" % [old, host, w])
			var cut := w.left(120)
			t.check(cut.contains(DevBuild.DOWNLOAD_PAGE) and cut.contains("download " + host),
				"link inside the 120-char close reason (%d chars to its end): %s" % [w.find(DevBuild.DOWNLOAD_PAGE) + DevBuild.DOWNLOAD_PAGE.length(), cut])
			t.check(DevBuild.joiner_refusal_text(w) == w and DevBuild.joiner_refusal_text(cut) == cut, "joiners show it as is")
			t.check(Session.close_why(4001, cut, false, false) == cut, "new joiner side: close reason shown as is")
	t.check(DevBuild.DOWNLOAD_PAGE == "github.com/Owen-Silva/project-colony/releases/latest", "the releases page")
	t.check(DevBuild.channel_mismatch_text(DevBuild.UPDATER_FIXED_IN, "0.2.6").contains("You need to update the game to 0.2.6"),
		"a joiner that has the fix updates itself: the normal line")
	t.check(DevBuild.channel_mismatch_text("0.2.6", "0.2.4").contains("The host needs to update"), "newer joiner: unchanged")
	t.check(DevBuild.channel_mismatch_text("0.2.4", "0.2.4") == DevBuild.same_version_text("0.2.4"), "same version: no download line")
	t.check(DevBuild.channel_mismatch_text("0.2.3", "0.2.4") == "Version mismatch: you have 0.2.3, the host has 0.2.4. You need to update the game to 0.2.4.",
		"both before the fix: the v0.2.3 line")
	t.check(DevBuild.channel_mismatch_text("0.2.4-dev.abc1234", "0.2.5").begins_with("This is a dev build"), "dev joiner: dev words")

## Only the protocol differs: both games show the same version, so the line says they are different builds of it.
func test_dev_build_mp_same_version(t) -> void:
	var w := DevBuild.channel_mismatch_text("0.2.9", "0.2.9")
	t.check(w == "Version mismatch: you and the host have different builds of 0.2.9. You both need to update to the newest build.", "same version words: %s" % w)
	t.check(DevBuild.channel_mismatch_text("0.10.10", "0.10.10").length() <= 120, "fits the websocket close reason (120)")
	# an older host sends the old line for this case; a new joiner re-words it
	var old_line := "Version mismatch: you have 0.2.9, the host has 0.2.9. Update the game first."
	t.check(DevBuild.joiner_refusal_text(old_line) == w, "older host, new joiner: %s" % DevBuild.joiner_refusal_text(old_line))
	t.check(DevBuild.joiner_refusal_text(w) == w, "the new line reaches the joiner unchanged")
	# an older joiner only re-words the old line (this is its pattern), so it shows the new one as sent
	var old_pattern := RegEx.create_from_string("^Version mismatch: you have (\\S+), the host has (\\S+)\\. Update the game first\\.$")
	t.check(old_pattern.search(w) == null and old_pattern.search(old_line) != null, "older joiner: shown as sent")
	# two dev copies with one sha but another protocol
	var d := "0.2.9-dev.abc1234"
	t.check(DevBuild.channel_mismatch_text(d, d) == DevBuild.same_version_text(d), "same dev version: %s" % DevBuild.channel_mismatch_text(d, d))

func test_dev_build_updater_parse(t) -> void:
	var r: Dictionary = Updater.parse_dev_release(_dev_json())
	t.check(r.get("tag") == "dev" and r.get("version") == "0.1.10-dev.abc1234", "dev release: %s" % r.get("version"))
	t.check(r.get("sha") == "abc1234", "sha: %s" % r.get("sha"))
	t.check(r.get("exe_url") == "https://x/ProjectColony-dev.exe", "dev exe url: %s" % r.get("exe_url"))
	t.check(r.get("sha_url") == "https://x/ProjectColony-dev.exe.sha256", "dev sha url: %s" % r.get("sha_url"))
	t.check(Updater.asset_urls(r, "windows") == ["https://x/ProjectColony-dev.exe", "https://x/ProjectColony-dev.exe.sha256"],
		"windows swap downloads the dev exe + sha")
	var body_only: Dictionary = Updater.parse_dev_release(_dev_json({"name": "Dev"}))
	t.check(body_only.get("sha") == "abc1234", "version found in the body when the name has none")
	t.check(Updater.parse_dev_release(_dev_json({"name": "x", "body": "no stamp"})).is_empty(), "no stamp -> {}")
	t.check(Updater.parse_dev_release(_dev_json({"tag_name": "v0.1.10"})).is_empty(), "other tag -> {}")
	t.check(Updater.parse_dev_release(_dev_json({"draft": true})).is_empty(), "draft -> {}")
	t.check(Updater.parse_dev_release("not json {").is_empty(), "bad JSON -> {}")
	t.check(Updater.parse_dev_release("{\"message\": \"Not Found\"}").is_empty(), "404 body (no dev release yet) -> {}")
	t.check(Updater.dev_version_in("build v0.1.10-dev.ABC1234 ok") == "0.1.10-dev.abc1234", "dev_version_in v-prefix, case")
	t.check(Updater.dev_version_in("0.1.10-dev.abc1234z") == "", "no partial hex match")
	t.check(Updater.dev_version_in("0.1.10") == "", "release version is no dev stamp")

func test_dev_build_updater_compare(t) -> void:
	t.check(Updater.dev_is_newer("def5678", "0.1.10-dev.abc1234"), "other sha = update")
	t.check(not Updater.dev_is_newer("abc1234", "0.1.10-dev.abc1234"), "same sha = up to date")
	t.check(not Updater.dev_is_newer("abc1234def0", "0.1.10-dev.abc1234"), "longer same sha = up to date")
	t.check(not Updater.dev_is_newer("ABC1234", "0.1.10-dev.abc1234"), "case-insensitive")
	t.check(Updater.dev_is_newer("abc1234", "0.1.10-dev"), "unstamped dev takes any stamped release")
	t.check(not Updater.dev_is_newer("", "0.1.10-dev.abc1234") and not Updater.dev_is_newer("abc", "0.1.10-dev"), "no sha never offers")

func test_dev_build_release_channel_ignores_dev(t) -> void:
	t.check(Updater.parse_release(_dev_json()).is_empty(), "release channel: the dev prerelease is ignored")
	t.check(Updater.parse_release(_dev_json({"prerelease": false})).is_empty(), "even marked final, tag 'dev' is no version")
	t.check(Updater.DEV_URL.ends_with("/releases/tags/dev"), "dev channel URL: %s" % Updater.DEV_URL)
	t.check(Updater.LATEST_URL.ends_with("/releases/latest") and Updater.DEV_URL != Updater.LATEST_URL, "release channel stays releases/latest")

func scene_test_dev_build_updater_dev_check(t) -> void:
	var u = Updater.new()            # not in the tree: no _ready, no network; drive the dev check handler directly
	u.dev = true
	u.current_version = "0.1.10-dev.abc1234"
	u._handle_dev_check(_dev_json().to_utf8_buffer())
	t.check(u.latest.is_empty() and u.state == Updater.State.IDLE, "same sha: nothing offered")
	u._handle_dev_check(_dev_json({"name": "0.1.10-dev.def5678", "body": ""}).to_utf8_buffer())
	t.check(u.latest.get("sha") == "def5678" and u.state == Updater.State.AVAILABLE, "new sha: offered (state %s)" % u.state)
	u.free()

class BadgeHost extends Node:
	var title := Control.new()

func scene_test_dev_build_badge(t) -> void:
	var host := BadgeHost.new()
	t.root.add_child(host)
	host.add_child(host.title)
	var b = DevBadge.new()
	host.add_child(b)
	t.check(b.layer == 99 and b.label != null, "badge layer + label")
	t.check(b.label.text.begins_with("DEV "), "label: %s" % b.label.text)
	t.check(b.label.mouse_filter == Control.MOUSE_FILTER_IGNORE, "never takes input")
	t.check(b.label.theme_type_variation == &"HudLabel", "HudLabel look")
	t.check(b.label.modulate.a < 1.0, "quiet on the title")
	host.title.hide()
	b._layout()
	t.check(b.label.modulate.a == 1.0, "full strength outline over the map")
	host.queue_free()

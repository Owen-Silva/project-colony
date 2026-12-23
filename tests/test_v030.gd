extends RefCounted
## v0.3.0 (lane rel-030): the first new middle number since players have the updater. Every place that compares versions
## reads 0.3.0 as newer than 0.2.11 (and 0.2.11 never as newer, though 11 > 0), and v0.2.11 and v0.3.0 refuse each
## other's worlds with a line that says who has to update.

const Updater = preload("res://game/updater.gd")
const DevBuild = preload("res://game/dev_build.gd")
const Session = preload("res://net/session.gd")

func test_v030_this_build(t) -> void:
	var ver := String(ProjectSettings.get_setting("application/config/version", ""))
	t.check(Updater.compare_versions(ver, "0.2.11") == 1, "this build (%s) is newer than 0.2.11" % ver)
	t.check(Session.game_version().begins_with(ver), "multiplayer says the same version: %s" % Session.game_version())

func test_v030_updater_offers_it(t) -> void:
	for old in ["0.2.5", "0.2.9", "0.2.10", "0.2.11"]:
		t.check(Updater.compare_versions("0.3.0", old) == 1 and Updater.compare_versions(old, "0.3.0") == -1, "0.3.0 > %s" % old)
		t.check(Updater.is_newer("v0.3.0", old), "a v0.3.0 release is offered to %s" % old)
		t.check(not Updater.is_newer("v" + old, "0.3.0"), "0.3.0 is never offered %s" % old)
	t.check(not Updater.is_newer("v0.3.0", "0.3.0"), "0.3.0 is not offered itself")
	var rel := Updater.parse_release(JSON.stringify({"tag_name": "v0.3.0", "draft": false, "prerelease": false,
		"html_url": "https://example.com/r", "assets": []}))
	t.check(rel.get("version", "") == "0.3.0", "the release JSON parses: %s" % rel.get("version", "?"))

func test_v030_mismatch_lines(t) -> void:
	t.check(DevBuild.release_cmp("0.2.11", "0.3.0") == -1 and DevBuild.release_cmp("0.3.0", "0.2.11") == 1, "release_cmp, both ways")
	var joiner := DevBuild.channel_mismatch_text("0.2.11", "0.3.0")
	t.check(joiner == "Version mismatch: you have 0.2.11, the host has 0.3.0. You need to update the game to 0.3.0.", "0.2.11 joins a 0.3.0 host: %s" % joiner)
	t.check(DevBuild.joiner_refusal_text(joiner) == joiner and Session.close_why(4001, joiner, false, false) == joiner, "the joiner sees it as is")
	var host := DevBuild.channel_mismatch_text("0.3.0", "0.2.11")
	t.check(host == "Version mismatch: you have 0.3.0, the host has 0.2.11. The host needs to update the game to 0.3.0.", "0.3.0 joins a 0.2.11 host: %s" % host)
	t.check(DevBuild.channel_mismatch_text("0.2.4", "0.3.0").contains("download 0.3.0 once from"), "0.2.4: download once")

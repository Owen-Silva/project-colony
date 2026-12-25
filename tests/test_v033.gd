extends RefCounted
## v0.3.3 (lane rel-033): players on v0.3.2 are offered the update, and v0.3.2 and v0.3.3 refuse each other's worlds with
## a line that says who has to update (as tests/test_v032.gd).

const Updater = preload("res://game/updater.gd")
const DevBuild = preload("res://game/dev_build.gd")
const Session = preload("res://net/session.gd")

func test_v0330_this_build(t) -> void:
	var ver := String(ProjectSettings.get_setting("application/config/version", ""))
	t.check(Updater.compare_versions(ver, "0.3.2") == 1, "this build (%s) is newer than 0.3.2" % ver)
	t.check(Session.game_version().begins_with(ver), "multiplayer says the same version: %s" % Session.game_version())

func test_v0330_updater_offers_it(t) -> void:
	for old in ["0.2.5", "0.2.11", "0.3.0", "0.3.1", "0.3.2"]:
		t.check(Updater.compare_versions("0.3.3", old) == 1 and Updater.compare_versions(old, "0.3.3") == -1, "0.3.3 > %s" % old)
		t.check(Updater.is_newer("v0.3.3", old), "a v0.3.3 release is offered to %s" % old)
		t.check(not Updater.is_newer("v" + old, "0.3.3"), "0.3.3 is never offered %s" % old)
	t.check(not Updater.is_newer("v0.3.3", "0.3.3"), "0.3.3 is not offered itself")
	var rel := Updater.parse_release(JSON.stringify({"tag_name": "v0.3.3", "draft": false, "prerelease": false,
		"html_url": "https://example.com/r", "assets": []}))
	t.check(rel.get("version", "") == "0.3.3", "the release JSON parses: %s" % rel.get("version", "?"))

func test_v0330_mismatch_lines(t) -> void:
	t.check(DevBuild.release_cmp("0.3.2", "0.3.3") == -1 and DevBuild.release_cmp("0.3.3", "0.3.2") == 1, "release_cmp, both ways")
	var joiner := DevBuild.channel_mismatch_text("0.3.2", "0.3.3")
	t.check(joiner == "Version mismatch: you have 0.3.2, the host has 0.3.3. You need to update the game to 0.3.3.", "0.3.2 joins a 0.3.3 host: %s" % joiner)
	t.check(DevBuild.joiner_refusal_text(joiner) == joiner and Session.close_why(4001, joiner, false, false) == joiner, "the joiner sees it as is")
	var host := DevBuild.channel_mismatch_text("0.3.3", "0.3.2")
	t.check(host == "Version mismatch: you have 0.3.3, the host has 0.3.2. The host needs to update the game to 0.3.3.", "0.3.3 joins a 0.3.2 host: %s" % host)
	t.check(DevBuild.channel_mismatch_text("0.2.4", "0.3.3").contains("download 0.3.3 once from"), "0.2.4: download once")

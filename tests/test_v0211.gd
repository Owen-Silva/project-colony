extends RefCounted
## v0.2.11 (lane rel-0211): players on v0.2.10 are offered the update, and v0.2.10 and v0.2.11 refuse each other's worlds
## with a line that says who has to update.

const Updater = preload("res://game/updater.gd")
const DevBuild = preload("res://game/dev_build.gd")
const Session = preload("res://net/session.gd")

func test_v0211_updater_offers_it(t) -> void:
	for old in ["0.2.5", "0.2.9", "0.2.10"]:
		t.check(Updater.compare_versions("0.2.11", old) == 1, "0.2.11 > %s" % old)
		t.check(Updater.is_newer("v0.2.11", old), "a v0.2.11 release is offered to %s" % old)
		t.check(not Updater.is_newer("v" + old, "0.2.11"), "0.2.11 is never offered %s" % old)
	t.check(not Updater.is_newer("v0.2.11", "0.2.11"), "0.2.11 is not offered itself")
	var rel := Updater.parse_release(JSON.stringify({"tag_name": "v0.2.11", "draft": false, "prerelease": false,
		"html_url": "https://example.com/r", "assets": []}))
	t.check(rel.get("version", "") == "0.2.11", "the release JSON parses: %s" % rel.get("version", "?"))

func test_v0211_mismatch_lines(t) -> void:
	t.check(DevBuild.release_cmp("0.2.10", "0.2.11") == -1 and DevBuild.release_cmp("0.2.11", "0.2.10") == 1, "release_cmp, both ways")
	var joiner := DevBuild.channel_mismatch_text("0.2.10", "0.2.11")
	t.check(joiner == "Version mismatch: you have 0.2.10, the host has 0.2.11. You need to update the game to 0.2.11.", "0.2.10 joins a 0.2.11 host: %s" % joiner)
	t.check(DevBuild.joiner_refusal_text(joiner) == joiner and Session.close_why(4001, joiner, false, false) == joiner, "the joiner sees it as is")
	var host := DevBuild.channel_mismatch_text("0.2.11", "0.2.10")
	t.check(host == "Version mismatch: you have 0.2.11, the host has 0.2.10. The host needs to update the game to 0.2.11.", "0.2.11 joins a 0.2.10 host: %s" % host)
	t.check(DevBuild.channel_mismatch_text("0.2.4", "0.2.11").contains("download 0.2.11 once from"), "0.2.4: download once")

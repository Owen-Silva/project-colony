extends RefCounted
## v0.2.10 (lane hot-navy): the first patch number with two digits. Every place that compares versions must read it as
## newer than 0.2.9 (as text it sorts before). game/updater.gd is the same file in v0.2.5 to v0.2.10, so these checks
## hold for the copies players run.

const Updater = preload("res://game/updater.gd")
const DevBuild = preload("res://game/dev_build.gd")
const Session = preload("res://net/session.gd")

func test_v0210_updater_offers_it(t) -> void:
	for old in ["0.2.5", "0.2.6", "0.2.7", "0.2.8", "0.2.9"]:
		t.check(Updater.compare_versions("0.2.10", old) == 1, "0.2.10 > %s" % old)
		t.check(Updater.is_newer("v0.2.10", old), "a v0.2.10 release is offered to %s" % old)
		t.check(not Updater.is_newer("v" + old, "0.2.10"), "0.2.10 is never offered %s" % old)
	var rel := Updater.parse_release(JSON.stringify({"tag_name": "v0.2.10", "draft": false, "prerelease": false,
		"html_url": "https://example.com/r", "assets": []}))
	t.check(rel.get("version", "") == "0.2.10", "the release JSON parses: %s" % rel.get("version", "?"))

func test_v0210_mismatch_lines(t) -> void:
	t.check(DevBuild.release_cmp("0.2.9", "0.2.10") == -1 and DevBuild.release_cmp("0.2.10", "0.2.9") == 1, "release_cmp, both ways")
	var joiner := DevBuild.channel_mismatch_text("0.2.9", "0.2.10")
	t.check(joiner == "Version mismatch: you have 0.2.9, the host has 0.2.10. You need to update the game to 0.2.10.", "0.2.9 joins a 0.2.10 host: %s" % joiner)
	t.check(DevBuild.joiner_refusal_text(joiner) == joiner and Session.close_why(4001, joiner, false, false) == joiner, "the joiner sees it as is")
	var host := DevBuild.channel_mismatch_text("0.2.10", "0.2.9")
	t.check(host == "Version mismatch: you have 0.2.10, the host has 0.2.9. The host needs to update the game to 0.2.10.", "0.2.10 joins a 0.2.9 host: %s" % host)
	t.check(DevBuild.channel_mismatch_text("0.2.4", "0.2.10").contains("download 0.2.10 once from"), "0.2.4: download once")

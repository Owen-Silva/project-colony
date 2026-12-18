extends RefCounted
## lane updater: game/updater.gd pure helpers (version compare, release JSON, sha256, relaunch args) and that a source
## run never checks (no template feature, no --update-url), lane mac: asset choice per OS, the macOS bundle paths and the
## manual-download decision. The end-to-end swaps are tools/cloud_updater_e2e_win.sh and tools/cloud_updater_e2e_mac.sh.
## lane updater-dl: the slow-link download (stall watchdog, retry waits, Range resume, plain-words failures, the card's
## texts). The slow-link release gate (a throttled server, a dropped connection) is tools/cloud_updater_slow.sh.

const Updater = preload("res://game/updater.gd")
const UpdaterUI = preload("res://game/updater_ui.gd")

func test_updater_parse_version(t) -> void:
	t.check(Updater.parse_version("0.1.0") == [0, 1, 0], "0.1.0")
	t.check(Updater.parse_version("v1.2.3") == [1, 2, 3], "v1.2.3")
	t.check(Updater.parse_version("1.2") == [1, 2, 0], "1.2 pads")
	t.check(Updater.parse_version("1.2.3-beta.1") == [1, 2, 3], "suffix ignored")
	for bad in ["", "v", "abc", "1..2", "1.2.3.4", "1.x.0", "-1.0.0"]:
		t.check(Updater.parse_version(bad).is_empty(), "not a version: '%s'" % bad)

func test_updater_compare_versions(t) -> void:
	t.check(Updater.compare_versions("0.2.0", "0.1.0") == 1, "0.2.0 > 0.1.0")
	t.check(Updater.compare_versions("0.1.0", "0.2.0") == -1, "0.1.0 < 0.2.0")
	t.check(Updater.compare_versions("v0.1.0", "0.1.0") == 0, "v prefix equal")
	t.check(Updater.compare_versions("0.10.0", "0.9.9") == 1, "numeric, not text: 0.10.0 > 0.9.9")
	t.check(Updater.compare_versions("1.0.0", "0.99.99") == 1, "major wins")
	t.check(Updater.compare_versions("0.0.2", "0.0.10") == -1, "patch numeric")
	t.check(Updater.is_newer("0.0.2", "0.0.1"), "is_newer 0.0.2 vs 0.0.1")
	t.check(not Updater.is_newer("0.0.1", "0.0.1"), "same version is not newer")
	t.check(not Updater.is_newer("0.0.1", "0.0.2"), "older is not newer")
	t.check(not Updater.is_newer("0.2.0", ""), "no current version (dev build): never offers")
	t.check(not Updater.is_newer("garbage", "0.1.0"), "bad remote tag: never offers")

func _release_json(tag: String, extra := {}) -> String:
	var d := {
		"tag_name": tag, "draft": false, "prerelease": false,
		"html_url": "https://github.com/Owen-Silva/project-colony/releases/tag/" + tag,
		"assets": [
			{"name": "ProjectColony-%s-windows.zip" % tag, "browser_download_url": "https://x/zip"},
			{"name": "ProjectColony.exe", "browser_download_url": "https://x/ProjectColony.exe"},
			{"name": "ProjectColony.exe.sha256", "browser_download_url": "https://x/ProjectColony.exe.sha256"},
			{"name": "ProjectColony-%s-macos.zip" % tag, "browser_download_url": "https://x/tagged-macos.zip"},
			{"name": "ProjectColony-macos.zip", "browser_download_url": "https://x/ProjectColony-macos.zip"},
			{"name": "ProjectColony-macos.zip.sha256", "browser_download_url": "https://x/ProjectColony-macos.zip.sha256"},
		],
	}
	d.merge(extra, true)
	return JSON.stringify(d)

func test_updater_parse_release(t) -> void:
	var r: Dictionary = Updater.parse_release(_release_json("v0.2.0"))
	t.check(r.get("version") == "0.2.0", "version from tag: %s" % r.get("version"))
	t.check(r.get("tag") == "v0.2.0", "tag kept")
	t.check(r.get("exe_url") == "https://x/ProjectColony.exe", "exe asset url: %s" % r.get("exe_url"))
	t.check(r.get("sha_url") == "https://x/ProjectColony.exe.sha256", "sha asset url: %s" % r.get("sha_url"))
	t.check(String(r.get("html_url")).ends_with("/tag/v0.2.0"), "html_url kept")
	t.check(Updater.parse_release(_release_json("v0.2.0", {"prerelease": true})).is_empty(), "pre-release ignored")
	t.check(Updater.parse_release(_release_json("v0.2.0", {"draft": true})).is_empty(), "draft ignored")
	t.check(Updater.parse_release(_release_json("nightly")).is_empty(), "non-version tag ignored")
	t.check(Updater.parse_release("not json {").is_empty(), "bad JSON -> {}")
	t.check(Updater.parse_release("[1,2]").is_empty(), "JSON array -> {}")
	t.check(Updater.parse_release("{\"message\": \"Not Found\"}").is_empty(), "GitHub 404 body -> {}")
	var bare: Dictionary = Updater.parse_release(JSON.stringify({"tag_name": "v0.3.0", "assets": "x"}))
	t.check(bare.get("version") == "0.3.0" and bare.get("exe_url") == "" and bare.get("sha_url") == "",
		"release without the exe assets still parses (Update now opens the download page)")

func test_updater_sha256(t) -> void:
	var abc := "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
	t.check(Updater.parse_sha256_text(abc) == abc, "bare hex")
	t.check(Updater.parse_sha256_text(abc.to_upper() + "  ProjectColony.exe\n") == abc, "sha256sum format, upper -> lower")
	t.check(Updater.parse_sha256_text(abc + "\tProjectColony.exe") == abc, "tab separated")
	t.check(Updater.parse_sha256_text("") == "", "empty")
	t.check(Updater.parse_sha256_text(abc.substr(1)) == "", "63 chars")
	t.check(Updater.parse_sha256_text("z" + abc.substr(1)) == "", "non-hex")
	DirAccess.make_dir_recursive_absolute(t.tmp_dir)
	var p: String = t.tmp_dir.path_join("upd_sha.bin")
	var f := FileAccess.open(p, FileAccess.WRITE)
	f.store_string("abc")
	f.close()
	t.check(Updater.file_sha256(p) == abc, "file sha256 of 'abc': %s" % Updater.file_sha256(p))
	# A file larger than one 1 MiB read chunk hashes the same as the whole buffer at once.
	var big := PackedByteArray()
	big.resize((1 << 20) + 12345)
	for i in big.size():
		big[i] = (i * 31 + 7) & 0xff
	f = FileAccess.open(p, FileAccess.WRITE)
	f.store_buffer(big)
	f.close()
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(big)
	t.check(Updater.file_sha256(p) == ctx.finish().hex_encode(), "chunked file hash == one-shot hash (1 MiB + 12345 B)")
	t.check(Updater.file_sha256(t.tmp_dir.path_join("missing.bin")) == "", "missing file -> ''")
	DirAccess.remove_absolute(p)

func test_updater_paths_and_args(t) -> void:
	t.check(Updater.old_exe_path("C:/Games/Colony/ProjectColony.exe") == "C:/Games/Colony/ProjectColony.old.exe", "old exe path")
	t.check(Updater.tmp_exe_path("C:/Games/Colony/ProjectColony.exe") == "C:/Games/Colony/ProjectColony.download.tmp", "tmp path")
	var args := PackedStringArray(["--headless", "--log-file", "C:/x.log", "--update-url=http://127.0.0.1:1/latest.json",
		"--update-auto", "--update-shot=a.png", "--update-exit-after-check", "--log-file=y.log", "--quit-after", "900"])
	var out: PackedStringArray = Updater.relaunch_args(args)
	t.check(out == PackedStringArray(["--headless", "--update-url=http://127.0.0.1:1/latest.json", "--quit-after", "900"]),
		"relaunch drops --update-auto, --update-shot, --update-exit-after-check and --log-file: %s" % [out])

func test_updater_no_check_from_source(t) -> void:
	t.check(not Updater.should_check(false, ""), "source run, no override: no check")
	t.check(Updater.should_check(true, ""), "exported build: checks")
	t.check(Updater.should_check(false, "http://127.0.0.1:8000/latest.json"), "test override enables a source run")

## The autoload as it runs in this (source, non-template) suite: inactive, no HTTPRequest, no UI.
func scene_test_updater_autoload_idle(t) -> void:
	var u = t.root.get_node_or_null("Updater")
	var made := false
	if u == null:            # runner without autoloads: build one the same way
		u = Updater.new()
		t.root.add_child(u)
		made = true
	t.check(not OS.has_feature("template"), "the suite runs from source")
	t.check(u.active == false, "updater inactive from source")
	var https := 0
	for c in u.get_children():
		if c is HTTPRequest:
			https += 1
	t.check(https == 0 and u.ui == null, "no HTTPRequest / UI made (no network call): %d" % https)
	t.check(u.state == Updater.State.IDLE, "state idle")
	if made:
		u.queue_free()

## The button UI for each state: visible, inside a 1280x720 and a 1920x1080 view (a SubViewport: headless root is 64x64), right texts.
func scene_test_updater_ui_states(t) -> void:
	var u = Updater.new()           # not in the tree: no _ready, so no network
	u.current_version = "0.1.0"
	u.latest = {"version": "0.2.0", "tag": "v0.2.0", "html_url": "", "exe_url": "x", "sha_url": "y"}
	var ui = UpdaterUI.new()
	ui.updater = u
	var sv := SubViewport.new()
	sv.size = Vector2i(1280, 720)
	t.root.add_child(sv)
	sv.add_child(ui)
	t.check(not ui.panel.visible, "idle: hidden")
	t.check(ui._menu_bar != null, "found ui/menu_bar.gd reserve_px (in-game button sits above the bar)")
	u.state = Updater.State.AVAILABLE
	u.changed.emit()
	t.check(ui.panel.visible, "available: shown")
	t.check(ui._label.text == "Update available: v0.2.0" and ui._btn_update.visible and ui._btn_update.text == "Update now",
		"title texts: '%s' / '%s'" % [ui._label.text, ui._btn_update.text])
	var view: Rect2 = ui.get_viewport().get_visible_rect()
	var r: Rect2 = ui.panel.get_global_rect()
	t.check(view.encloses(r), "title card inside the view: %s in %s" % [r, view])
	ui._title_mode = false
	ui._refresh()
	t.check(not ui._label.visible and ui._btn_update.text == "Update to v0.2.0", "in game: one compact button")
	r = ui.panel.get_global_rect()
	t.check(view.encloses(r) and r.position.x < view.size.x * 0.25, "game button bottom-left, inside the view: %s" % r)
	sv.size = Vector2i(1920, 1080)
	ui._layout()
	view = ui.get_viewport().get_visible_rect()
	r = ui.panel.get_global_rect()
	t.check(view.size == Vector2(1920, 1080) and view.encloses(r) and r.position.x < view.size.x * 0.25,
		"1920x1080: game button bottom-left, inside the view: %s in %s" % [r, view])
	u.state = Updater.State.DOWNLOADING
	u.progress = 0.42
	u.changed.emit()
	t.check(ui._label.text.contains("42%") and ui._bar.visible and not ui._btn_update.visible, "downloading: %s" % ui._label.text)
	u.state = Updater.State.FAILED
	u.error_text = "Download failed (http 404)"
	u.changed.emit()
	t.check(ui._label.text.contains("http 404") and ui._btn_retry.visible and ui._btn_page.visible, "failed: retry + download page")
	u.state = Updater.State.DOWNLOADING
	u.total_bytes = 132360808
	u.downloaded_bytes = 47185920
	u.progress = 0.356
	u.speed_bps = 604344.0
	u.changed.emit()
	t.check(ui._label.text.contains("35%") and ui._label.text.contains("45.0 of 126.2 MB") and ui._label.text.contains("590 KB/s"),
		"downloading with size + speed: %s" % ui._label.text)
	t.check(view.encloses(ui.panel.get_global_rect()), "downloading card inside the view: %s" % ui.panel.get_global_rect())
	u.retry_note = "the download stalled (no data for 45 s)"
	u.retry_in = 3.2
	u.changed.emit()
	t.check(ui._label.text.contains("stalled") and ui._label.text.contains("Trying again in 4 s") and ui._bar.visible,
		"retry wait: %s" % ui._label.text)
	u.retry_in = -1.0
	u.retry_note = ""
	u.state = Updater.State.FAILED
	u.error_text = Updater.GAVE_UP_TEXT % Updater.plain_reason(-1, 0, "stalled")
	u.changed.emit()
	# in a world the wide card wraps by width and flows its sentences (no hard break after "connection")
	t.check(ui._label.text.begins_with("The download stopped: the connection was too slow or dropped")
		and ui._label.text.contains("download page") and not ui._label.text.contains("Update failed: The")
		and not ui._label.text.contains("network error"), "gave up: plain words: %s" % ui._label.text.c_escape())
	t.check(ui._btn_retry.visible and ui._btn_page.visible and ui._btn_retry.text == "Retry"
		and ui._btn_page.text == "Open download page", "gave up: Retry + Open download page shown")
	t.check(view.encloses(ui.panel.get_global_rect()), "failed card inside the view: %s" % ui.panel.get_global_rect())
	# the longest reason, in a world, at both sizes: the card stays left of the health bar (~0.34 of the width)
	u.error_text = Updater.GAVE_UP_TEXT % "the download server had a problem (http 503)"
	u.changed.emit()
	for sz in [Vector2i(1920, 1080), Vector2i(1280, 720)]:
		sv.size = sz
		ui._layout()
		view = ui.get_viewport().get_visible_rect()
		r = ui.panel.get_global_rect()
		t.check(view.encloses(r) and r.end.x <= view.size.x * 0.32 and ui._label.autowrap_mode != TextServer.AUTOWRAP_OFF,
			"%s: failed card wraps and stays left of the health bar: %s" % [sz, r])
		t.check(ui._label.text.contains("the connection was too slow or dropped (the download server")
			and ui._label.text.contains(").\nRetry goes on where it stopped, or get"),
			"%s: wrapped card flows its sentences (no one-word lines): %s" % [sz, ui._label.text.c_escape()])
	ui._title_mode = true
	ui._refresh()
	t.check(ui._label.autowrap_mode == TextServer.AUTOWRAP_OFF and ui._label.text.contains("connection\nwas too slow"),
		"title card: no wrap, its short lines kept (bottom-right, nothing under it)")
	t.check(UpdaterUI.flow_text("Downloading 0.2.5  40%\n52 of 131 MB  300 KB/s") == "Downloading 0.2.5  40%\n52 of 131 MB  300 KB/s"
		and UpdaterUI.flow_text("Paused: stalled.\nTrying again") == "Paused: stalled.\nTrying again"
		and UpdaterUI.flow_text("to your Applications\nfolder and\n(x)") == "to your Applications folder and (x)",
		"flow_text joins only mid-sentence breaks")
	sv.free()
	u.free()

func test_updater_assets_per_os(t) -> void:
	t.check(Updater.platform_of("Windows") == "windows" and Updater.platform_of("macOS") == "macos", "Windows / macOS")
	for other in ["Linux", "FreeBSD", "Android", "iOS", "Web", ""]:
		t.check(Updater.platform_of(other) == "", "no self-update on '%s'" % other)
	var r: Dictionary = Updater.parse_release(_release_json("v0.2.0"))
	t.check(Updater.asset_urls(r, "windows") == ["https://x/ProjectColony.exe", "https://x/ProjectColony.exe.sha256"],
		"windows: exe + exe.sha256: %s" % [Updater.asset_urls(r, "windows")])
	t.check(Updater.asset_urls(r, "windows") == [r["exe_url"], r["sha_url"]], "windows pair == exe_url / sha_url (unchanged)")
	t.check(Updater.asset_urls(r, "macos") == ["https://x/ProjectColony-macos.zip", "https://x/ProjectColony-macos.zip.sha256"],
		"macos: the untagged zip + its .sha256 (not the tagged zip): %s" % [Updater.asset_urls(r, "macos")])
	t.check(Updater.asset_urls(r, "") == ["", ""], "other systems: no asset")
	t.check(Updater.asset_names("macos") == ["ProjectColony-macos.zip", "ProjectColony-macos.zip.sha256"], "mac asset names")
	# v0.1.0 had no Mac files: a Mac copy finds nothing to install (Update -> failed + download page), Windows still does.
	var win_only := {"tag_name": "v0.1.0", "assets": [
		{"name": "ProjectColony.exe", "browser_download_url": "https://x/e"},
		{"name": "ProjectColony.exe.sha256", "browser_download_url": "https://x/s"}]}
	var w: Dictionary = Updater.parse_release(JSON.stringify(win_only))
	t.check(Updater.asset_urls(w, "macos") == ["", ""] and Updater.asset_urls(w, "windows") == ["https://x/e", "https://x/s"],
		"windows-only release: mac gets no urls, windows does")
	var bare: Dictionary = Updater.parse_release(JSON.stringify({"tag_name": "v0.3.0", "assets": "x"}))
	t.check(Updater.asset_urls(bare, "macos") == ["", ""] and Updater.asset_urls({}, "macos") == ["", ""], "no assets: ''")

func test_updater_mac_sha_file(t) -> void:
	var h := "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"
	t.check(Updater.parse_sha256_text(h) == h, "release .sha256: 64 lowercase hex, no newline")
	t.check(Updater.parse_sha256_text(h + "  ProjectColony-macos.zip\n") == h, "shasum -a 256 format")
	t.check(Updater.parse_sha256_text(h.to_upper() + "\r\n") == h, "upper case + CRLF")
	t.check(Updater.parse_sha256_text("SHA256 (ProjectColony-macos.zip) = " + h) == "", "BSD tag format is not accepted")

func test_updater_mac_paths(t) -> void:
	var exe := "/Applications/Project Colony.app/Contents/MacOS/Project Colony"
	t.check(Updater.mac_app_path(exe) == "/Applications/Project Colony.app", "bundle from exe: %s" % Updater.mac_app_path(exe))
	t.check(Updater.mac_app_path("/Users/a/Games/Project Colony 2.app/Contents/MacOS/Project Colony")
		== "/Users/a/Games/Project Colony 2.app", "renamed bundle kept")
	t.check(Updater.mac_app_path("/Users/a/bin/Project Colony") == "", "a bare binary is not a bundle")
	t.check(Updater.mac_app_path("/x/A.app/Contents/MacOS/sub/bin") == "", "only Contents/MacOS/<exe>")
	var app := "/Applications/Project Colony.app"
	t.check(Updater.old_app_path(app) == "/Applications/Project Colony.old.app", "old app: %s" % Updater.old_app_path(app))
	t.check(Updater.mac_stage_dir(app) == "/Applications/.Project Colony.update", "stage: %s" % Updater.mac_stage_dir(app))
	var args := PackedStringArray(["--no-title", "--update-url=http://127.0.0.1:1/l.json"])
	t.check(Updater.mac_open_args(app, args) == PackedStringArray(["-n", app, "--args", "--no-title",
		"--update-url=http://127.0.0.1:1/l.json"]), "open -n <app> --args ...: %s" % [Updater.mac_open_args(app, args)])
	t.check(Updater.mac_open_args(app, PackedStringArray(["-psn_0_12345"])) == PackedStringArray(["-n", app, "--args"]),
		"-psn_ dropped")

func test_updater_mac_manual_decision(t) -> void:
	var app := "/Applications/Project Colony.app"
	t.check(Updater.mac_manual_reason(app, true) == "", "writable /Applications: self-update")
	t.check(Updater.mac_manual_reason("/Users/a/Downloads/Project Colony.app", true) == "", "moved-by-hand copy in Downloads: self-update")
	var trans := "/private/var/folders/xy/abc/T/AppTranslocation/1A2B-3C4D/d/Project Colony.app"
	t.check(Updater.mac_manual_reason(trans, true) == "translocated", "App Translocation path: manual even if writable")
	t.check(Updater.mac_manual_reason(trans, false) == "translocated", "translocation wins over not-writable")
	t.check(Updater.mac_manual_reason(app, false) == "not_writable", "folder not writable: manual")
	t.check(Updater.mac_manual_reason("", true) == "not_app", "not in a bundle: manual")
	# Recursive deletes only ever hit the updater's own sidecars.
	t.check(Updater.safe_to_remove("/Applications/Project Colony.old.app"), "old app may be deleted")
	t.check(Updater.safe_to_remove("/Applications/.Project Colony.update"), "stage folder may be deleted")
	for bad in ["/Applications/Project Colony.app", "/Applications", "/", "", "Project Colony.old.app",
			"/Applications/.old.app", "/Applications/.update", "/Users/a/../b.old.app", "/Users/a/x.old.app/",
			"/a/./x.old.app", "/Users//x.old.app", "/Users/a/Project Colony.update", "/x.old.app"]:
		t.check(not Updater.safe_to_remove(bad), "never delete '%s'" % bad)

## macOS manual-download mode: no Update now, the text says to move the game, [Open download page] shows.
func scene_test_updater_ui_manual(t) -> void:
	var u = Updater.new()           # not in the tree: no _ready, so no network
	u.current_version = "0.1.0"
	u.latest = {"version": "0.2.0", "tag": "v0.2.0", "html_url": "", "exe_url": "", "sha_url": "", "assets": {}}
	u.manual_reason = "translocated"
	var ui = UpdaterUI.new()
	ui.updater = u
	var sv := SubViewport.new()
	sv.size = Vector2i(1280, 720)
	t.root.add_child(sv)
	sv.add_child(ui)
	u.state = Updater.State.AVAILABLE
	u.changed.emit()
	t.check(ui.panel.visible and not ui._btn_update.visible and ui._btn_page.visible, "manual: download page button only")
	t.check(ui._label.text.begins_with("Update available: v0.2.0") and ui._label.text.contains("Applications"),
		"title text: '%s'" % ui._label.text)
	var view: Rect2 = ui.get_viewport().get_visible_rect()
	t.check(view.encloses(ui.panel.get_global_rect()), "title card inside the view: %s" % ui.panel.get_global_rect())
	ui._title_mode = false
	ui._refresh()
	t.check(ui._label.visible and ui._label.text.begins_with("Update v0.2.0 is out.") and ui._btn_page.visible
		and not ui._btn_update.visible, "in game: '%s'" % ui._label.text)
	t.check(view.encloses(ui.panel.get_global_rect()), "game card inside the view: %s" % ui.panel.get_global_rect())
	u.manual_reason = ""
	u.changed.emit()
	t.check(ui._btn_update.visible and not ui._btn_page.visible, "writable again: Update button back")
	sv.free()
	u.free()

func test_updater_tls_retry_mode(t) -> void:
	var tls := HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR
	t.check(Updater.tls_retry_mode(tls, ["system"], true) == "bundled", "system TLS fail -> bundled roots")
	t.check(Updater.tls_retry_mode(tls, ["system", "bundled"], true) == "", "both tried -> give up")
	t.check(Updater.tls_retry_mode(tls, ["bundled"], true) == "system", "remembered bundled fails -> system once")
	t.check(Updater.tls_retry_mode(tls, ["system"], false) == "", "no usable bundle -> no retry")
	t.check(Updater.tls_retry_mode(HTTPRequest.RESULT_SUCCESS, ["system"], true) == "", "success: no retry")
	t.check(Updater.tls_retry_mode(HTTPRequest.RESULT_CANT_CONNECT, ["system"], true) == "", "non-TLS failure: no retry")
	t.check(Updater.tls_retry_mode(HTTPRequest.RESULT_CANT_RESOLVE, ["system"], true) == "", "DNS failure: no retry")

func test_updater_tls_bundle(t) -> void:
	t.check(FileAccess.file_exists(Updater.CA_BUNDLE), "bundled CA file exists at " + Updater.CA_BUNDLE)
	var text := FileAccess.get_file_as_string(Updater.CA_BUNDLE)
	var n := Updater.ca_bundle_count(text)
	t.check(n >= 100, "bundle has >= 100 roots (got %d)" % n)
	var cert := X509Certificate.new()
	t.check(cert.load_from_string(text) == OK, "bundle parses as X509")
	t.check(TLSOptions.client(cert) != null, "TLSOptions.client(bundle) builds")
	var src := FileAccess.get_file_as_string("res://game/updater.gd")
	t.check(not src.contains("client_unsafe"), "updater never bypasses TLS verification")

func test_updater_stall_verdict(t) -> void:
	t.check(Updater.stall_verdict(5.0, 5.0, 0) == "", "no byte yet, 5 s: wait")
	t.check(Updater.stall_verdict(Updater.FIRST_BYTE_S, 0.0, 0) == "no_reply", "no byte for FIRST_BYTE_S: no_reply")
	t.check(Updater.stall_verdict(600.0, 10.0, 1) == "", "bytes flowing on a long download: never cut (no total cap)")
	t.check(Updater.stall_verdict(600.0, Updater.STALL_S - 0.1, 5000) == "", "just under STALL_S: wait")
	t.check(Updater.stall_verdict(600.0, Updater.STALL_S, 5000) == "stalled", "no growth for STALL_S: stalled")
	t.check(Updater.FIRST_BYTE_S < 60.0 and Updater.STALL_S < 60.0 and Updater.MAX_TRIES >= 3, "limits sane")

func test_updater_retry_rules(t) -> void:
	t.check(Updater.retry_wait_s(0) == 2.0 and Updater.retry_wait_s(1) == 4.0, "short first waits")
	t.check(Updater.retry_wait_s(99) == 15.0 and Updater.retry_wait_s(-3) == 2.0, "clamped")
	var total := 0.0
	for i in Updater.MAX_TRIES:
		total += Updater.retry_wait_s(i)
	t.check(total <= 90.0, "all waits before giving up <= 90 s (got %.0f)" % total)
	t.check(Updater.retryable(HTTPRequest.RESULT_TIMEOUT, 0), "timeout (old 'network error 13') -> retry")
	t.check(Updater.retryable(HTTPRequest.RESULT_CONNECTION_ERROR, 0) and Updater.retryable(HTTPRequest.RESULT_CANT_CONNECT, 0)
		and Updater.retryable(HTTPRequest.RESULT_NO_RESPONSE, 0) and Updater.retryable(HTTPRequest.RESULT_CHUNKED_BODY_SIZE_MISMATCH, 0),
		"dropped / no reply / short body -> retry")
	t.check(Updater.retryable(HTTPRequest.RESULT_SUCCESS, 503) and Updater.retryable(HTTPRequest.RESULT_SUCCESS, 429)
		and Updater.retryable(HTTPRequest.RESULT_SUCCESS, 408), "5xx / 429 / 408 -> retry")
	t.check(not Updater.retryable(HTTPRequest.RESULT_SUCCESS, 404) and not Updater.retryable(HTTPRequest.RESULT_SUCCESS, 403),
		"404 / 403 -> no retry")
	t.check(not Updater.retryable(HTTPRequest.RESULT_DOWNLOAD_FILE_WRITE_ERROR, 0)
		and not Updater.retryable(HTTPRequest.RESULT_DOWNLOAD_FILE_CANT_OPEN, 0), "disk errors -> no retry")

func test_updater_check_retry(t) -> void:
	var timeout := HTTPRequest.RESULT_TIMEOUT
	t.check(Updater.check_wait_s(timeout, 0, 1) == 60.0 and Updater.check_wait_s(timeout, 0, 2) == 120.0
		and Updater.check_wait_s(timeout, 0, 3) == 300.0 and Updater.check_wait_s(timeout, 0, 99) == 600.0,
		"no answer: 1, 2, 5, then 10 min (not the full 30)")
	t.check(Updater.check_wait_s(HTTPRequest.RESULT_CANT_CONNECT, 0, 1) == 60.0
		and Updater.check_wait_s(HTTPRequest.RESULT_SUCCESS, 502, 1) == 60.0, "can't connect / 5xx: soon")
	t.check(Updater.check_wait_s(HTTPRequest.RESULT_SUCCESS, 403, 1) == Updater.CHECK_INTERVAL_S
		and Updater.check_wait_s(HTTPRequest.RESULT_SUCCESS, 429, 3) == Updater.CHECK_INTERVAL_S
		and Updater.check_wait_s(HTTPRequest.RESULT_SUCCESS, 404, 1) == Updater.CHECK_INTERVAL_S,
		"a rate limit / 404 keeps the 30 min interval")
	var u := Updater.new()
	u._check_t = 0.0
	u._handle_check(timeout, 0, PackedByteArray())
	t.check(u._check_fails == 1 and is_equal_approx(Updater.CHECK_INTERVAL_S - u._check_t, 60.0),
		"a timed-out check is tried again in 60 s (fails %d, t %.0f)" % [u._check_fails, u._check_t])
	u._check_t = 0.0
	u._handle_check(timeout, 0, PackedByteArray())
	t.check(u._check_fails == 2 and is_equal_approx(Updater.CHECK_INTERVAL_S - u._check_t, 120.0), "second in a row: 120 s")
	u._check_t = 0.0
	u._handle_check(HTTPRequest.RESULT_SUCCESS, 200, "{}".to_utf8_buffer())
	t.check(u._check_fails == 0 and u._check_t == 0.0, "an answer resets the count and keeps the 30 min interval")
	u.free()

func test_updater_plain_reasons(t) -> void:
	var seen := {}
	for r in range(0, 14):
		for c in [0, 200, 404, 503]:
			var w := Updater.plain_reason(r, c)
			seen[w] = true
			t.check(w != "" and not w.contains("network error") and not w.contains("error %d" % r) and not w.contains("result"),
				"result %d code %d in words: '%s'" % [r, c, w])
	t.check(seen.size() >= 6, "distinct reasons (%d)" % seen.size())
	t.check(Updater.plain_reason(HTTPRequest.RESULT_TIMEOUT, 0) == "the server took too long", "13 = took too long")
	t.check(Updater.plain_reason(-1, 0, "stalled").contains("stalled") and Updater.plain_reason(-1, 0, "no_reply").contains("did not answer"),
		"watchdog verdicts")
	t.check(Updater.plain_reason(HTTPRequest.RESULT_SUCCESS, 404).contains("http 404"), "404 keeps its http code")
	var gave := Updater.GAVE_UP_TEXT % Updater.plain_reason(HTTPRequest.RESULT_TIMEOUT, 0)
	t.check(gave.begins_with("The download stopped: the connection\nwas too slow or dropped") and gave.contains("download page")
		and not gave.contains("network error"), "gave-up text: " + gave.replace("\n", " | "))

## The release JSON's asset sizes reach the card (so it shows "of N MB" before the first piece is in).
func test_updater_asset_sizes(t) -> void:
	var j := JSON.stringify({"tag_name": "v0.2.5", "assets": [
		{"name": "ProjectColony.exe", "size": 132360808, "browser_download_url": "https://x/ProjectColony.exe"},
		{"name": "ProjectColony.exe.sha256", "browser_download_url": "https://x/ProjectColony.exe.sha256"},
		{"name": "ProjectColony-macos.zip", "size": 90000000, "browser_download_url": "https://x/m.zip"}]})
	var r: Dictionary = Updater.parse_release(j)
	t.check(Updater.asset_size(r, "windows") == 132360808, "windows size: %d" % Updater.asset_size(r, "windows"))
	t.check(Updater.json_size({"size": "12"}) == -1 and Updater.json_size({}) == -1 and Updater.json_size({"size": 0}) == -1,
		"a size that is not a number > 0 is unknown")
	var bare: Dictionary = Updater.parse_release(JSON.stringify({"tag_name": "v0.3.0", "assets": "x"}))
	t.check(Updater.asset_size(bare, "windows") == -1 and Updater.asset_size(bare, "macos") == -1, "no sizes: -1")

## The piece loop as Godot really behaves: a request that breaks mid-body leaves NO file (HTTPRequest deletes its
## download_file), so only whole pieces count. Before this, a drop or a stall threw away everything (lane updater-dl:
## the cloud run 50236339849 re-sent both broken files from byte 0).
func scene_test_updater_pieces_survive_a_drop(t) -> void:
	var u = Updater.new()
	t.root.add_child(u)                  # from source: inactive, no network of its own
	u._http_exe = u._new_http(true)
	u._http_sha = u._new_http()
	var h: HTTPRequest = u._http_exe
	var dir := "user://test_updater_pieces"
	DirAccess.make_dir_recursive_absolute(dir)
	u._tmp_path = dir + "/ProjectColony.exe.download.tmp"
	u._bin_url = "http://127.0.0.1:9/ProjectColony.exe"    # never answers; every reply below is handed in by hand
	u._part_url = ""
	u.total_bytes = -1
	u._seg = 8
	u.state = Updater.State.DOWNLOADING
	u._start_bin()
	t.check(u._tls_req[h]["extra"] == PackedStringArray(["Range: bytes=0-7"]), "first piece asked: %s" % [u._tls_req[h]["extra"]])
	h.cancel_request()
	var f := FileAccess.open(u._tmp_path, FileAccess.WRITE)
	f.store_buffer("01234567".to_utf8_buffer())
	f.close()
	u._att_body = 8
	u._on_exe_done(HTTPRequest.RESULT_SUCCESS, 206, PackedStringArray(["Content-Range: bytes 0-7/20"]), PackedByteArray())
	t.check(u._have == 8 and u.total_bytes == 20 and u.tries == 0 and u.retry_in < 0.0, "piece 1 kept, size from Content-Range")
	t.check(u._tls_req[h]["extra"] == PackedStringArray(["Range: bytes=8-15"]), "next piece asked at once: %s" % [u._tls_req[h]["extra"]])
	h.cancel_request()                   # the link drops mid-piece: Godot deletes the piece file, nothing to append
	u._on_exe_done(HTTPRequest.RESULT_CONNECTION_ERROR, 206, PackedStringArray(["Content-Range: bytes 8-15/20"]), PackedByteArray())
	t.check(u._have == 8 and Updater.file_len(u._tmp_path) == 8, "the drop keeps the whole piece before it: %d" % u._have)
	t.check(u.tries == 1 and u.retry_in > 0.0 and u.state == Updater.State.DOWNLOADING, "a wait, then a retry")
	t.check(u._seg == Updater.SEG_MIN, "a piece that broke: the next is smaller (%d)" % u._seg)
	u._retry_now()
	t.check(u._tls_req[h]["extra"] == PackedStringArray(["Range: bytes=8-19"]), "retry resumes at byte 8: %s" % [u._tls_req[h]["extra"]])
	h.cancel_request()
	f = FileAccess.open(Updater.seg_path(u._tmp_path), FileAccess.WRITE)
	f.store_buffer("89abcdefghij".to_utf8_buffer())
	f.close()
	u._att_body = 12
	t.check(u._bank(206, 8) and u._have == 20, "last piece appended")
	t.check(FileAccess.get_file_as_string(u._tmp_path) == "0123456789abcdefghij", "the file is whole, in order")
	t.check(not FileAccess.file_exists(Updater.seg_path(u._tmp_path)), "piece file cleaned up")
	u._att_active = false
	h.cancel_request()
	DirAccess.remove_absolute(u._tmp_path)
	DirAccess.remove_absolute(dir)
	t.root.remove_child(u)
	u.free()

func test_updater_range_resume(t) -> void:
	t.check(Updater.range_header(0) == "Range: bytes=0-" and Updater.range_header(36000000) == "Range: bytes=36000000-", "Range header")
	t.check(Updater.range_header(0, 8388607) == "Range: bytes=0-8388607", "Range header for one piece")
	t.check(Updater.seg_end(0, 8, 20) == 7 and Updater.seg_end(16, 8, 20) == 19 and Updater.seg_end(8, 8, -1) == 15,
		"piece ends: a whole piece, the short last one, size unknown")
	t.check(Updater.SEG_BYTES >= Updater.SEG_MIN and Updater.SEG_MIN > 0, "piece sizes")
	t.check(Updater.content_range(PackedStringArray(["Content-Length: 5", "Content-Range: bytes 100-199/200"])) == [100, 200], "parsed")
	t.check(Updater.content_range(PackedStringArray(["content-range: bytes 7-9/*"])) == [7, -1], "unknown total")
	t.check(Updater.content_range(PackedStringArray(["Content-Range: bytes */200"])) == [-1, 200], "416 form")
	t.check(Updater.content_range(PackedStringArray(["Content-Length: 5"])) == [-1, -1], "missing")
	t.check(Updater.resume_action(0, 1000, 200, -1, 1000) == "replace", "fresh start writes the file")
	t.check(Updater.resume_action(400, 1000, 206, 400, 600) == "append", "206 at have: append")
	t.check(Updater.resume_action(400, 1000, 206, 300, 700) == "drop", "206 elsewhere: drop")
	t.check(Updater.resume_action(400, 1000, 200, -1, 1000) == "replace", "Range ignored (200): replace")
	t.check(Updater.resume_action(400, 1000, 500, -1, 10) == "drop", "error body: drop")
	t.check(Updater.resume_action(400, 1000, 0, -1, 600) == "append", "stalled 206 (body = total - have): append")
	t.check(Updater.resume_action(400, 1000, 0, -1, 1000) == "replace", "stalled 200 (body = total): replace")
	t.check(Updater.resume_action(400, -1, 0, -1, 600) == "drop", "stalled, size unknown: drop")
	var dir := "user://test_updater_dl"
	DirAccess.make_dir_recursive_absolute(dir)
	var tmp := dir + "/ProjectColony.exe.download"
	var seg := Updater.seg_path(tmp)
	t.check(seg == tmp + ".part" and seg != tmp, "segment file next to the download")
	var a := FileAccess.open(tmp, FileAccess.WRITE)
	a.store_buffer("hello ".to_utf8_buffer())
	a.close()
	var b := FileAccess.open(seg, FileAccess.WRITE)
	b.store_buffer("world".to_utf8_buffer())
	b.close()
	t.check(Updater.file_len(tmp) == 6 and Updater.file_len(dir + "/missing") == 0, "file_len")
	t.check(Updater.append_file(tmp, seg) == 5, "append_file returns the bytes added")
	t.check(FileAccess.get_file_as_string(tmp) == "hello world", "appended in order")
	t.check(Updater.append_file(tmp, dir + "/missing") == -1, "missing source: -1")
	DirAccess.remove_absolute(tmp)
	DirAccess.remove_absolute(seg)
	DirAccess.remove_absolute(dir)

func test_updater_card_texts(t) -> void:
	var d := UpdaterUI.download_text("v0.2.5", 0.5, 66180404, 132360808, 300.0 * 1024.0, "", -1.0)
	t.check(d.contains("50%") and d.contains("63.1 of 126.2 MB") and d.contains("300 KB/s"), "slow link in KB/s: " + d)
	d = UpdaterUI.download_text("v0.2.5", -1.0, 3145728, -1, 0.0, "", -1.0)
	t.check(d.contains("3.0 MB") and not d.contains("of") and not d.contains("%"), "size unknown: " + d)
	d = UpdaterUI.download_text("v0.2.5", 0.3, 3145728, 10485760, 0.0, "the connection dropped", 7.4)
	t.check(d.contains("the connection dropped") and d.contains("Trying again in 8 s") and d.contains("keeps the 3.0 MB"), "waiting: " + d)
	d = UpdaterUI.download_text("v0.2.5", 0.3, 3145728, 10485760, 0.0, "the connection dropped", -1.0)
	t.check(d.contains("reconnecting"), "reconnecting: " + d)
	t.check(UpdaterUI.failed_text("The download failed:\nthe file is not on the server (http 404)", 0).ends_with(
		"Retry, or get the game from the download page."), "hard failure: no 'Update failed: The'")
	t.check(UpdaterUI.failed_text("Could not unpack the download", 5242880).contains("Retry goes on from 5.0 MB"), "keeps bytes")
	# A narrow card: every failed line fits 40 characters (the 1080p HUD shot had a 70-character line covering the health bar).
	var longest := 0
	for r in [HTTPRequest.RESULT_SUCCESS, HTTPRequest.RESULT_CANT_CONNECT, HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR,
			HTTPRequest.RESULT_TIMEOUT, HTTPRequest.RESULT_DOWNLOAD_FILE_WRITE_ERROR, HTTPRequest.RESULT_CONNECTION_ERROR]:
		for txt in [Updater.GAVE_UP_TEXT % Updater.plain_reason(r, 503), UpdaterUI.failed_text("The download failed:\n" + Updater.plain_reason(r, 503), 5242880)]:
			for line in String(txt).split("\n"):
				longest = maxi(longest, line.length())
	for v in ["stalled", "no_reply"]:
		for line in String(Updater.GAVE_UP_TEXT % Updater.plain_reason(-1, 0, v)).split("\n"):
			longest = maxi(longest, line.length())
	t.check(longest <= 47, "failed card lines <= 47 characters (longest %d)" % longest)

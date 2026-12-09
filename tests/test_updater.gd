extends RefCounted
## lane updater: game/updater.gd pure helpers (version compare, release JSON, sha256, relaunch args) and that a source
## run never checks (no template feature, no --update-url), lane mac: asset choice per OS, the macOS bundle paths and the
## manual-download decision. The end-to-end swaps are tools/cloud_updater_e2e_win.sh and tools/cloud_updater_e2e_mac.sh.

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

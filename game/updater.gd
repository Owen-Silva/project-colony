extends Node
## In-game updater (autoload "Updater"). Exported builds only (OS.has_feature("template")): when Owen plays from
## source nothing shows and no network call is made.
##
## Release contract (lane export): project.godot application/config/version "X.Y.Z"; normal GitHub releases on
## Owen-Silva/project-colony tagged vX.Y.Z with the assets ProjectColony.exe (single exe, pck embedded) and
## ProjectColony.exe.sha256 (lowercase hex sha256 of the exe).
##
## Flow: check the latest release on start and every CHECK_INTERVAL_S (never blocks; failures stay silent and are
## retried at the next check). A newer version puts a small "Update now" button up (ui: game/updater_ui.gd) that stays
## until the player updates. Update now: download ProjectColony.exe + .sha256 (progress shown), verify the sha256,
## save the running world through main.save_world() (abort if that fails), rename the running exe to
## <name>.old.exe, move the new exe to the original path, start it, quit. Any failure restores the old exe and offers
## "Open download page" (the release html_url). The next start deletes the leftover .old.exe.
##
## Test-only args (never a token): --update-url=<releases/latest JSON url> (also enables the updater in a source run),
## --update-auto (start the update as soon as a newer version is found), --update-shot=<png> (save a screenshot once
## the button shows, then quit), --update-exit-after-check (quit once a check is answered: a clean exit flushes the log).

const UpdaterUI = preload("res://game/updater_ui.gd")

const LATEST_URL := "https://api.github.com/repos/Owen-Silva/project-colony/releases/latest"
const EXE_ASSET := "ProjectColony.exe"
const SHA_ASSET := "ProjectColony.exe.sha256"
const CHECK_INTERVAL_S := 1800.0
const USER_AGENT := "ProjectColony-Updater"

enum State { IDLE, AVAILABLE, DOWNLOADING, INSTALLING, FAILED }

signal changed   # state, progress or release info moved (the UI redraws)

var active := false               # this run checks for updates at all
var current_version := ""
var state := State.IDLE
var latest := {}                  # parse_release() of the newest release seen that is newer than us
var progress := 0.0               # 0..1 while downloading (-1 = size unknown)
var downloaded_bytes := 0
var error_text := ""

var _check_url := LATEST_URL
var _auto := false
var _exit_after_check := false
var _shot_path := ""
var _shot_t := -1.0
var _check_t := 0.0
var _checking := false
var _http_check: HTTPRequest
var _http_sha: HTTPRequest
var _http_exe: HTTPRequest
var _expected_sha := ""
var _tmp_path := ""
var _cleanup_left_s := 0.0        # > 0: still retrying to delete a leftover .old.exe
var _cleanup_wait := 0.0
var ui: CanvasLayer

# --- Pure helpers (unit-tested in tests/test_updater.gd) -------------------------------------------------------------

## Should this run check for updates? Exported builds always; a source run only with the test-only --update-url.
static func should_check(is_template: bool, url_override: String) -> bool:
	return is_template or url_override != ""

## "v1.2.3" / "1.2.3" / "1.2" / "1.2.3-beta" -> [1, 2, 3] (missing parts 0, suffix ignored); [] when not a version.
static func parse_version(s: String) -> Array:
	var v := s.strip_edges()
	if v.begins_with("v") or v.begins_with("V"):
		v = v.substr(1)
	for sep in ["-", "+"]:
		var i := v.find(sep)
		if i >= 0:
			v = v.substr(0, i)
	var parts := v.split(".")
	if parts.is_empty() or parts.size() > 3:
		return []
	var out: Array = []
	for p in parts:
		if p == "" or not p.is_valid_int() or p.to_int() < 0:
			return []
		out.append(p.to_int())
	while out.size() < 3:
		out.append(0)
	return out

## -1 / 0 / 1 like a <=> b, numerically per part ("0.10.0" > "0.9.9"). An unparsable side counts as lowest.
static func compare_versions(a: String, b: String) -> int:
	var va := parse_version(a)
	var vb := parse_version(b)
	if va.is_empty() or vb.is_empty():
		return 0 if va.is_empty() == vb.is_empty() else (-1 if va.is_empty() else 1)
	for i in 3:
		if va[i] != vb[i]:
			return -1 if va[i] < vb[i] else 1
	return 0

## A newer release than `current`? (An unknown current version never offers updates: no version line = dev build.)
static func is_newer(remote: String, current: String) -> bool:
	if parse_version(remote).is_empty() or parse_version(current).is_empty():
		return false
	return compare_versions(remote, current) > 0

## GitHub releases/latest JSON -> {version, tag, html_url, exe_url, sha_url} ({} when unusable: bad JSON, draft,
## pre-release, no valid tag). exe_url / sha_url are "" when the release lacks those assets.
static func parse_release(text: String) -> Dictionary:
	var j := JSON.new()                 # an instance: a bad body is a return code, not a logged engine error
	if j.parse(text) != OK:
		return {}
	var d = j.data
	if not (d is Dictionary):
		return {}
	if d.get("draft", false) == true or d.get("prerelease", false) == true:
		return {}
	var tag = d.get("tag_name", "")
	if not (tag is String) or parse_version(tag).is_empty():
		return {}
	var out := {
		"tag": tag,
		"version": tag.substr(1) if tag.begins_with("v") or tag.begins_with("V") else tag,
		"html_url": String(d.get("html_url", "")) if d.get("html_url", "") is String else "",
		"exe_url": "",
		"sha_url": "",
	}
	var assets = d.get("assets", [])
	if assets is Array:
		for a in assets:
			if not (a is Dictionary):
				continue
			var url = a.get("browser_download_url", "")
			if not (url is String):
				continue
			match a.get("name", ""):
				EXE_ASSET:
					out["exe_url"] = url
				SHA_ASSET:
					out["sha_url"] = url
	return out

## ".sha256" file text ("<hex>" or "<hex>  ProjectColony.exe") -> lowercase hex, or "" when it holds no sha256.
static func parse_sha256_text(text: String) -> String:
	var tok := text.strip_edges().replace("\t", " ").split(" ", false)
	if tok.is_empty():
		return ""
	var h := tok[0].strip_edges().to_lower()
	if h.length() != 64:
		return ""
	for c in h:
		if not ("0123456789abcdef".contains(c)):
			return ""
	return h

## Lowercase hex sha256 of a file, read in 1 MiB chunks ("" when it cannot be read).
static func file_sha256(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	while f.get_position() < f.get_length():
		ctx.update(f.get_buffer(1 << 20))
	f.close()
	return ctx.finish().hex_encode()

## Sidecar paths next to the exe: <dir>/<name>.old.exe and <dir>/<name>.download.tmp.
static func old_exe_path(exe: String) -> String:
	return exe.get_base_dir().path_join(exe.get_file().get_basename() + ".old.exe")

static func tmp_exe_path(exe: String) -> String:
	return exe.get_base_dir().path_join(exe.get_file().get_basename() + ".download.tmp")

## The args the new exe is started with: ours minus the one-shot --update-auto / --update-shot and --log-file
## (the old process still holds that file open while the new one starts).
static func relaunch_args(args: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	var skip_next := false
	for a in args:
		if skip_next:
			skip_next = false
			continue
		if a == "--log-file":
			skip_next = true
			continue
		if a.begins_with("--log-file=") or a == "--update-auto" or a.begins_with("--update-shot") \
				or a == "--update-exit-after-check":
			continue
		out.append(a)
	return out

static func _arg(name: String) -> String:
	for a in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		if a == "--" + name:
			return "1"
		if a.begins_with("--" + name + "="):
			return a.substr(name.length() + 3)
	return ""

# --- Lifecycle -------------------------------------------------------------------------------------------------------

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	current_version = String(ProjectSettings.get_setting("application/config/version", ""))
	var override := _arg("update-url")
	active = should_check(OS.has_feature("template"), override)
	if not active:
		set_process(false)
		return
	print("UPDATER: running v%s" % current_version)
	if override != "":
		_check_url = override
	_auto = _arg("update-auto") != ""
	_exit_after_check = _arg("update-exit-after-check") != ""
	_shot_path = _arg("update-shot")
	if OS.has_feature("template"):
		_cleanup_left_s = 30.0
		_cleanup_leftovers()
	_http_check = _new_http()
	_http_check.request_completed.connect(_on_check_done)
	_http_sha = _new_http()
	_http_sha.request_completed.connect(_on_sha_done)
	_http_exe = _new_http()
	_http_exe.request_completed.connect(_on_exe_done)
	ui = UpdaterUI.new()
	ui.updater = self
	add_child(ui)
	check_now.call_deferred()

func _new_http() -> HTTPRequest:
	var h := HTTPRequest.new()
	h.max_redirects = 10
	h.timeout = 60.0
	add_child(h)
	return h

func _process(delta: float) -> void:
	if _cleanup_left_s > 0.0:
		_cleanup_left_s -= delta
		_cleanup_wait -= delta
		if _cleanup_wait <= 0.0:
			_cleanup_wait = 0.5
			_cleanup_leftovers()
	if state != State.DOWNLOADING and state != State.INSTALLING:
		_check_t += delta
		if _check_t >= CHECK_INTERVAL_S:
			check_now()
	if state == State.DOWNLOADING and _http_exe.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		downloaded_bytes = _http_exe.get_downloaded_bytes()
		var total := _http_exe.get_body_size()
		progress = clampf(float(downloaded_bytes) / float(total), 0.0, 1.0) if total > 0 else -1.0
		changed.emit()
	if _shot_path != "" and state == State.AVAILABLE and Engine.get_process_frames() > 30:
		_shot_t = maxf(_shot_t, 0.0) + delta
		if _shot_t >= 3.0:
			_take_shot()

## Delete a .old.exe / .download.tmp left by an update. The old process may still be exiting: retry for ~30 s.
func _cleanup_leftovers() -> void:
	var exe := OS.get_executable_path()
	var old := old_exe_path(exe)
	var tmp := tmp_exe_path(exe)
	if FileAccess.file_exists(tmp) and state != State.DOWNLOADING:
		DirAccess.remove_absolute(tmp)
	if not FileAccess.file_exists(old):
		_cleanup_left_s = 0.0
		return
	if DirAccess.remove_absolute(old) == OK:
		print("UPDATER: removed old exe " + old.get_file())
		_cleanup_left_s = 0.0

func _take_shot() -> void:
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(_shot_path)
	print("UPDATER: shot %s (%s) %dx%d" % [_shot_path, error_string(err), img.get_width(), img.get_height()])
	_shot_path = ""
	get_tree().quit()

# --- Check -----------------------------------------------------------------------------------------------------------

func check_now() -> void:
	_check_t = 0.0
	if _checking or state == State.DOWNLOADING or state == State.INSTALLING:
		return
	var err := _http_check.request(_check_url, _headers(true))
	_checking = err == OK
	if err != OK:
		print("UPDATER: check not sent (%s)" % error_string(err))

func _headers(api: bool) -> PackedStringArray:
	var h := PackedStringArray(["User-Agent: " + USER_AGENT])
	if api:
		h.append("Accept: application/vnd.github+json")
	return h

func _on_check_done(result: int, code: int, _headers_in: PackedStringArray, body: PackedByteArray) -> void:
	_checking = false
	_handle_check(result, code, body)
	if _exit_after_check and state != State.DOWNLOADING and state != State.INSTALLING:
		get_tree().quit()

func _handle_check(result: int, code: int, body: PackedByteArray) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		print("UPDATER: check failed (result %d, http %d); retry later" % [result, code])
		return
	var rel := parse_release(body.get_string_from_utf8())
	if rel.is_empty():
		print("UPDATER: check: no usable release")
		return
	if not is_newer(rel["version"], current_version):
		print("UPDATER: up to date (latest v%s)" % rel["version"])
		return
	if not latest.is_empty() and compare_versions(rel["version"], latest["version"]) < 0:
		return                       # never step the offer back
	latest = rel
	print("UPDATER: update available v%s" % rel["version"])
	if state == State.IDLE:
		state = State.AVAILABLE
	changed.emit()
	if _auto and state == State.AVAILABLE:
		start_update()

# --- Update ----------------------------------------------------------------------------------------------------------

func start_update() -> void:
	if latest.is_empty() or state == State.DOWNLOADING or state == State.INSTALLING:
		return
	error_text = ""
	if latest["exe_url"] == "" or latest["sha_url"] == "":
		_fail("This release has no installer file")
		return
	if not OS.has_feature("template"):
		_fail("Updating needs the exported game")
		return
	var exe := OS.get_executable_path()
	_tmp_path = tmp_exe_path(exe)
	state = State.DOWNLOADING
	progress = 0.0
	downloaded_bytes = 0
	changed.emit()
	print("UPDATER: downloading v%s" % latest["version"])
	var err := _http_sha.request(latest["sha_url"], _headers(false))
	if err != OK:
		_fail("Could not start the download")

func _on_sha_done(result: int, code: int, _h: PackedStringArray, body: PackedByteArray) -> void:
	if state != State.DOWNLOADING:
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_fail("Download failed (checksum: %s)" % _net_reason(result, code))
		return
	_expected_sha = parse_sha256_text(body.get_string_from_utf8())
	if _expected_sha == "":
		_fail("Download failed (bad checksum file)")
		return
	if FileAccess.file_exists(_tmp_path):
		DirAccess.remove_absolute(_tmp_path)
	_http_exe.download_file = _tmp_path
	var err := _http_exe.request(latest["exe_url"], _headers(false))
	if err != OK:
		_fail("Could not start the download")

func _on_exe_done(result: int, code: int, _h: PackedStringArray, _body: PackedByteArray) -> void:
	if state != State.DOWNLOADING:
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_fail("Download failed (%s)" % _net_reason(result, code))
		return
	progress = 1.0
	state = State.INSTALLING
	changed.emit()
	var got := file_sha256(_tmp_path)
	if got != _expected_sha:
		print("UPDATER: sha256 mismatch: got %s want %s" % [got, _expected_sha])
		_fail("Download was damaged (checksum mismatch)")
		return
	print("UPDATER: sha256 ok " + got)
	_install.call_deferred()      # let the "Installing" label draw first

func _net_reason(result: int, code: int) -> String:
	return "http %d" % code if result == HTTPRequest.RESULT_SUCCESS else "network error %d" % result

## Save the world, swap the exe files, start the new exe, quit. Every failure leaves the old exe in place.
func _install() -> void:
	var save_err := save_running_game()
	if save_err != "":
		_fail("Save failed, update cancelled: " + save_err)
		return
	var exe := OS.get_executable_path()
	var old := old_exe_path(exe)
	if FileAccess.file_exists(old) and DirAccess.remove_absolute(old) != OK:
		_fail("Could not clear the old backup file")
		return
	var err := DirAccess.rename_absolute(exe, old)
	if err != OK:
		_fail("Could not move the running game aside (%s)" % error_string(err))
		return
	err = DirAccess.rename_absolute(_tmp_path, exe)
	if err != OK:
		DirAccess.rename_absolute(old, exe)
		_fail("Could not put the new version in place (%s)" % error_string(err))
		return
	var pid := OS.create_process(exe, relaunch_args(OS.get_cmdline_args()))
	if pid <= 0:
		DirAccess.remove_absolute(exe)
		DirAccess.rename_absolute(old, exe)
		_fail("Could not start the new version")
		return
	print("UPDATER: installed v%s, launched pid %d" % [latest["version"], pid])
	get_tree().quit()

## Save the running world through main.gd's own save (the same conditions as its quit autosave). "" = ok or nothing
## to save (title screen, game over, bench); otherwise the save error, and the update is cancelled.
func save_running_game() -> String:
	var main := get_tree().current_scene
	if main == null or not ("playing" in main) or not main.playing:
		return ""
	if ("bench_on" in main and main.bench_on) or not ("sim" in main) or main.sim == null or main.sim.game_over:
		return ""
	if not main.has_method("save_world"):
		return "no save function"
	var err = main.save_world()
	print("UPDATER: saved world before update (%s)" % ("ok" if String(err) == "" else String(err)))
	return String(err)

func _fail(msg: String) -> void:
	print("UPDATER: FAILED: " + msg)
	_http_sha.cancel_request()
	_http_exe.cancel_request()
	if _tmp_path != "" and FileAccess.file_exists(_tmp_path):
		DirAccess.remove_absolute(_tmp_path)
	error_text = msg
	state = State.FAILED
	changed.emit()

func open_download_page() -> void:
	var url: String = latest.get("html_url", "")
	if url == "":
		url = "https://github.com/Owen-Silva/project-colony/releases/latest"
	OS.shell_open(url)

## Is the game showing its title screen (vs a running world)? Read-only look at main.gd.
func on_title() -> bool:
	if not is_inside_tree():
		return true
	var main := get_tree().current_scene
	if main == null or not ("title" in main) or main.title == null:
		return true
	return main.title.visible

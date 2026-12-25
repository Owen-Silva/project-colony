extends Node
## In-game updater (autoload "Updater"). Exported builds only (OS.has_feature("template")): when Owen plays from
## source nothing shows and no network call is made.
##
## Release contract (lane export, lane mac): project.godot application/config/version "X.Y.Z"; normal GitHub releases on
## Owen-Silva/project-colony tagged vX.Y.Z with the assets ProjectColony.exe (single exe, pck embedded) and
## ProjectColony.exe.sha256 (lowercase hex sha256 of the exe) for Windows, ProjectColony-macos.zip ("Project Colony.app"
## + README.txt, made with ditto) and ProjectColony-macos.zip.sha256 for macOS. Other systems never self-update.
##
## Flow: check the latest release on start and every CHECK_INTERVAL_S (never blocks; failures stay silent and are
## retried at the next check). A newer version puts a small "Update now" button up (ui: game/updater_ui.gd) that stays
## until the player updates. Update now: download ProjectColony.exe + .sha256 (progress shown), verify the sha256,
## save the running world through main.save_world() (abort if that fails), rename the running exe to
## <name>.old.exe, move the new exe to the original path, start it, quit. Any failure restores the old exe and offers
## "Open download page" (the release html_url). The next start deletes the leftover .old.exe.
## TLS: every request (check, .sha256, exe, and their redirects) first trusts the system root store (Godot reads it as
## it is right now). A handshake failure retries once with the bundled Mozilla roots (CA_BUNDLE): a fresh Windows PC
## fills its root store lazily, so it can lack GitHub's roots (v0.1.4 on a new laptop: "TLS handshake error: -9984").
## Whichever store worked is tried first for the rest of the session. Verification is never turned off.
## Timeouts (lane updater-dl): the API check and the .sha256 keep a total cap (SMALL_TIMEOUT_S). The big download (exe,
## macOS zip, dev exe) has NO total cap: HTTPRequest.timeout ends the WHOLE request, so v0.2.0-v0.2.4's 60 s cap failed
## every connection under ~2.2 MB/s on the 131 MB exe ("network error 13", forever). Instead a stall watchdog cancels it
## when no body byte arrives within FIRST_BYTE_S of sending, or the byte count stops growing for STALL_S, and a network
## failure or stall retries by itself (RETRY_WAIT_S) until MAX_TRIES attempts in a row added nothing; then FAILED.
## Resume: a retry keeps the bytes it has and asks for the rest ("Range: bytes=<have>-") into a segment file
## (<tmp>.part, HTTPRequest truncates its download_file), appended on a 206 from <have>; a 200 (Range ignored) replaces
## the file when it got further. The sha256 is checked on the finished file, so a bad resume can never install (a
## mismatch deletes it: the next try starts from 0). A manual Retry resumes too (same file url, same session).
## macOS: download ProjectColony-macos.zip + .sha256 into a hidden "<dir>/.<App name>.update" folder next to the app,
## verify, unpack it there with ditto, save the world, rename the running "<App name>.app" to "<App name>.old.app", move
## the new bundle into its place, start it with `open -n` and quit; the next start deletes the .old.app. A copy that
## cannot replace itself (run from an App Translocation path, i.e. straight out of Downloads before it was moved, or from a
## folder it cannot write to) never tries: its button says to move the game to Applications (or download it again) and
## opens the download page.
##
## Test-only args (never a token): --update-url=<releases/latest JSON url> (also enables the updater in a source run),
## --update-auto (start the update as soon as a newer version is found), --update-shot=<png> (save a screenshot once
## the button shows, then quit), --update-exit-after-check (quit once a check is answered: a clean exit flushes the log).
## lane updater-dl: --update-shot-state=downloading|failed (take that --update-shot once the card is in that state
## instead: downloading after 6 s with bytes in, failed after 2 s), --update-download-only=<path> (download and verify
## into <path>, print "UPDATER: download-only ok <bytes> bytes in <s> s" and quit; no install; works in a source run,
## which then takes the Windows asset pair: the slow-link gate tools/cloud_updater_slow.sh).
##
## Dev channel (lane dev-channel, game/dev_build.gd): a dev build (feature tag "dev", the "Windows Dev" preset) never
## reads releases/latest. It checks the rolling GitHub prerelease tagged "dev" (DEV_URL; tools/publish_dev.sh keeps it
## current) with the assets ProjectColony-dev.exe + ProjectColony-dev.exe.sha256, and offers it whenever that release's
## build sha (the "<version>-dev.<sha>" line in its name or notes) differs from its own: a rolling channel has no
## version order. Release builds keep releases/latest, which never returns a prerelease, and parse_release() refuses
## prereleases and the non-version "dev" tag anyway. The test args above work the same in both (--update-url points a
## dev build at a fake dev-release JSON).

const UpdaterUI = preload("res://game/updater_ui.gd")

const LATEST_URL := "https://api.github.com/repos/Owen-Silva/project-colony/releases/latest"
const EXE_ASSET := "ProjectColony.exe"
const SHA_ASSET := "ProjectColony.exe.sha256"
const MAC_ZIP_ASSET := "ProjectColony-macos.zip"
const MAC_SHA_ASSET := "ProjectColony-macos.zip.sha256"
const DevBuild = preload("res://game/dev_build.gd")
const DEV_TAG := "dev"
const DEV_URL := "https://api.github.com/repos/Owen-Silva/project-colony/releases/tags/dev"
const DEV_EXE_ASSET := "ProjectColony-dev.exe"
const DEV_SHA_ASSET := "ProjectColony-dev.exe.sha256"
const CHECK_INTERVAL_S := 1800.0
const USER_AGENT := "ProjectColony-Updater"
const CA_BUNDLE := "res://game/certs/ca-bundle.crt"   # Mozilla roots, see game/certs/README.txt (exported via include_filter)
const TLS_MODES := ["system", "bundled"]
const SMALL_TIMEOUT_S := 60.0     # API JSON and .sha256 (a few KB): a total cap only trips on a dead link
const FIRST_BYTE_S := 30.0        # big download: no body byte this long after the request went out = stalled
const STALL_S := 45.0             # big download: the byte count has not grown for this long = stalled
const MAX_TRIES := 6              # big download: failed attempts in a row that added no byte before the card says FAILED
const CHECK_RETRY_S := [60.0, 120.0, 300.0, 600.0]   # a check that got no answer: try again sooner than CHECK_INTERVAL_S
const RETRY_WAIT_S := [2.0, 4.0, 8.0, 15.0, 15.0, 15.0]   # wait before retry n (by failed attempts in a row)
const DL_CHUNK := 1 << 20         # bytes HTTPRequest may read per frame (its 64 KiB default caps ~3.8 MB/s at 60 fps)
## Godot's HTTPRequest DELETES its download_file when a request ends before the whole body came (a dropped link, or a
## stall the watchdog cancels), so bytes only survive in requests that finish. The big file therefore comes in Range
## pieces of at most SEG_BYTES, each its own finished request: a break costs at most the piece in flight. After a
## piece that kept nothing the next one is half as big (down to SEG_MIN), so a link that drops every few MB still moves.
const SEG_BYTES := 8 << 20
const SEG_MIN := 1 << 20
## What a download that gave up on the network says (never a bare error code; lane updater-dl, Addendum C).
## Short lines (<= 47 characters with the longest reason) keep the card narrow: a wide one covered the 1080p HUD.
const GAVE_UP_TEXT := "The download stopped: the connection\nwas too slow or dropped\n(%s).\nRetry goes on where it stopped,\nor get the game from the download page."

enum State { IDLE, AVAILABLE, DOWNLOADING, INSTALLING, FAILED }

signal changed   # state, progress or release info moved (the UI redraws)

var active := false               # this run checks for updates at all
var current_version := ""
var dev := false                  # a dev build: follows the "dev" prerelease by build sha (see the header)
var state := State.IDLE
var latest := {}                  # parse_release() of the newest release seen that is newer than us
var progress := 0.0               # 0..1 while downloading (-1 = size unknown)
var downloaded_bytes := 0
var error_text := ""
var platform := ""                # platform_of(OS.get_name()): "windows" / "macos" / "" (no self-update)
var manual_reason := ""           # macOS: why this copy cannot replace itself ("" = it can); see mac_manual_reason()
var total_bytes := -1             # size of the file being downloaded (-1 = not known yet)
var speed_bps := 0.0              # smoothed download speed, bytes per second
var retry_note := ""              # why the download is retrying ("" = it is not); cleared once bytes flow again
var retry_in := -1.0              # >= 0: seconds until the next attempt (DOWNLOADING, waiting after a failure)
var tries := 0                    # failed attempts in a row that added no byte (FAILED at MAX_TRIES)

var _check_url := LATEST_URL
var _auto := false
var _exit_after_check := false
var _shot_path := ""
var _shot_t := -1.0
var _shot_state := State.AVAILABLE
var _dl_only := ""                # --update-download-only path ("" = a normal update)
var _dl_t0 := 0
var _check_t := 0.0
var _check_fails := 0             # checks in a row that got no answer
var _checking := false
var _http_check: HTTPRequest
var _http_sha: HTTPRequest
var _http_exe: HTTPRequest
var _expected_sha := ""
var _tmp_path := ""
var _bin_url := ""                # the release asset being downloaded (exe on Windows, zip on macOS) and its .sha256
var _sha_url := ""
var _app_path := ""               # macOS: the running .app bundle ("" elsewhere / not in a bundle)
var _cleanup_left_s := 0.0        # > 0: still retrying to delete a leftover .old.exe
var _cleanup_wait := 0.0
var ui: CanvasLayer
var tls_mode := "system"          # TLS_MODES entry each request tries first: the one that last worked
var _tls_bundled: TLSOptions      # client options over CA_BUNDLE, loaded on the first handshake failure (null = unusable)
var _tls_loaded := false
var _tls_req := {}                # HTTPRequest -> {url, api, extra, tried: [modes tried for its current request]}
var _clock := 0.0                 # seconds of _process time while DOWNLOADING (watchdog and speed clock)
var _att_active := false          # the big download request is in flight (the watchdog watches it)
var _att_sent_t := 0.0            # _clock when it was (re)sent
var _att_grow_t := 0.0            # _clock when its byte count last grew
var _att_got := 0                 # its body bytes at the last look
var _retry_step := ""             # "sha" / "bin": what the next attempt sends
var _spd_t := 0.0                 # speed sample start (_clock, downloaded_bytes)
var _spd_b := 0
var _have := 0                    # bytes in _tmp_path from earlier attempts (the resume offset)
var _part_url := ""               # the url those bytes came from ("" = none)
var _att_from := 0                # _have when the attempt in flight was sent (0 = it writes _tmp_path from byte 0)
var _att_body := -1               # its body size once its headers came (-1 = not yet / unknown)
var _att_len := -1                # the bytes its Range asked for (a body of another size = the server ignored the Range)
var _seg := SEG_BYTES             # the size of the next piece to ask for

# --- Pure helpers (unit-tested in tests/test_updater.gd) -------------------------------------------------------------

## Should this run check for updates? Exported builds always; a source run only with the test-only --update-url.
static func should_check(is_template: bool, url_override: String) -> bool:
	return is_template or url_override != ""

## The TLS mode to retry a request with after it ended with `result`, having tried `tried` ("" = do not retry). Only a
## handshake failure (a certificate the roots in use cannot verify) retries, once per mode; "bundled" only if it loaded.
static func tls_retry_mode(result: int, tried: Array, bundle_ok: bool) -> String:
	if result != HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR:
		return ""
	for m in TLS_MODES:
		if not tried.has(m) and (m != "bundled" or bundle_ok):
			return m
	return ""

## Big-download watchdog: "" = keep waiting, "no_reply" = no body byte `since_send_s` after sending (FIRST_BYTE_S),
## "stalled" = `got` > 0 bytes but none new for `since_grow_s` (STALL_S). A slow link that keeps moving never trips it.
static func stall_verdict(since_send_s: float, since_grow_s: float, got: int) -> String:
	if got <= 0:
		return "no_reply" if since_send_s >= FIRST_BYTE_S else ""
	return "stalled" if since_grow_s >= STALL_S else ""

## The request header that asks for bytes `first`..`last` (inclusive) of a file; `last` < 0 = to the end.
static func range_header(first: int, last := -1) -> String:
	return "Range: bytes=%d-%d" % [first, last] if last >= 0 else "Range: bytes=%d-" % first

## The last byte of the next piece: `seg` bytes from `have`, but not past the end when the size `total` is known.
static func seg_end(have: int, seg: int, total: int) -> int:
	var to := have + maxi(seg, 1) - 1
	return mini(to, total - 1) if total > 0 else to

## A Content-Range response header ("Content-Range: bytes 100-199/200") -> [start, total]; -1 for each part that is
## missing or unknown ("*").
static func content_range(headers: PackedStringArray) -> Array:
	for line in headers:
		var l := String(line).strip_edges()
		if not l.to_lower().begins_with("content-range:"):
			continue
		var v := l.substr(14).strip_edges()
		if not v.to_lower().begins_with("bytes "):
			return [-1, -1]
		v = v.substr(6).strip_edges()
		var slash := v.find("/")
		var dash := v.find("-")
		var start := v.substr(0, dash) if dash > 0 else ""
		var tot := v.substr(slash + 1) if slash >= 0 else ""
		return [start.to_int() if start.is_valid_int() else -1, tot.to_int() if tot.is_valid_int() else -1]
	return [-1, -1]

## What to do with the bytes an attempt sent with range_header(`have`) wrote to the segment file: "append" (the server
## went on at `have`: a 206 whose Content-Range starts there, or, mid-flight, a body of total - have bytes), "replace"
## (it ignored the Range and sent the file from byte 0: a 200, or a body of `total` bytes) or "drop" (anything else).
## `code` 0 = not known (a stalled or dropped attempt: `body_size` decides); `total` / `body_size` -1 = unknown.
static func resume_action(have: int, total: int, code: int, cr_start: int, body_size: int) -> String:
	if have <= 0:
		return "replace"
	if code == 206:
		return "append" if cr_start == have else "drop"
	if code == 200:
		return "replace"
	if code != 0:
		return "drop"
	if total > 0 and body_size == total - have:
		return "append"
	if total > 0 and body_size == total:
		return "replace"
	return "drop"

## Append the whole of `src` to the end of `dst` (which must exist). The bytes appended, -1 on any error.
static func append_file(dst: String, src: String) -> int:
	var s := FileAccess.open(src, FileAccess.READ)
	if s == null:
		return -1
	var d := FileAccess.open(dst, FileAccess.READ_WRITE)
	if d == null:
		return -1
	d.seek_end()
	var n := 0
	while s.get_position() < s.get_length():
		var b := s.get_buffer(1 << 20)
		d.store_buffer(b)
		n += b.size()
	var bad := d.get_error() != OK
	d.close()
	return -1 if bad else n

## Size of a file in bytes (0 when it is missing).
static func file_len(path: String) -> int:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_length() if f != null else 0

## Seconds to wait before the next attempt after `fails` failed attempts in a row that added nothing (0 = it moved).
static func retry_wait_s(fails: int) -> float:
	return RETRY_WAIT_S[clampi(fails, 0, RETRY_WAIT_S.size() - 1)]

## Seconds until the next check after one that ended with (`result`, `code`), the `fails`-th no-answer in a row. No
## answer (a timeout, a dropped link) or a server error: 1, 2, 5, then 10 min. Before, every failure waited the full
## 30 min, so a game whose first check hit a bad moment never saw the update that session. An answer, or a 4xx (a
## GitHub rate limit is 403/429), keeps the normal interval.
static func check_wait_s(result: int, code: int, fails: int) -> float:
	if result == HTTPRequest.RESULT_SUCCESS and code < 500:
		return CHECK_INTERVAL_S
	return CHECK_RETRY_S[clampi(fails - 1, 0, CHECK_RETRY_S.size() - 1)]

## Should a request that ended with (`result`, `code`) be tried again by itself? Network trouble and server errors
## (5xx, 429) yes; a 4xx (asset gone) or a disk error never gets better by retrying.
static func retryable(result: int, code: int) -> bool:
	if result == HTTPRequest.RESULT_DOWNLOAD_FILE_CANT_OPEN or result == HTTPRequest.RESULT_DOWNLOAD_FILE_WRITE_ERROR:
		return false
	if result != HTTPRequest.RESULT_SUCCESS:
		return true
	return code >= 500 or code == 429 or code == 408

## A player-readable reason for a failed request or watchdog verdict (the log keeps the codes).
static func plain_reason(result: int, code: int, verdict := "") -> String:
	match verdict:
		"stalled":
			return "the download stalled (no data for %d s)" % int(STALL_S)
		"no_reply":
			return "the download server did not answer"
	match result:
		HTTPRequest.RESULT_SUCCESS:
			return "the download server had a problem (http %d)" % code if code >= 500 or code == 429 \
				else "the file is not on the server (http %d)" % code
		HTTPRequest.RESULT_CANT_CONNECT, HTTPRequest.RESULT_CANT_RESOLVE:
			return "could not reach the download server"
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR:
			return "a secure connection could not be made"
		HTTPRequest.RESULT_TIMEOUT:
			return "the server took too long"
		HTTPRequest.RESULT_DOWNLOAD_FILE_CANT_OPEN, HTTPRequest.RESULT_DOWNLOAD_FILE_WRITE_ERROR:
			return "could not write the file (is the disk full?)"
	return "the connection dropped"

## Number of PEM certificates in a CA bundle's text.
static func ca_bundle_count(text: String) -> int:
	return text.count("-----BEGIN CERTIFICATE-----")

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

## GitHub releases/latest JSON -> {version, tag, html_url, exe_url, sha_url, assets} ({} when unusable: bad JSON, draft,
## pre-release, no valid tag). exe_url / sha_url (the Windows pair) are "" when the release lacks those assets; assets
## maps every asset name to its download url (asset_urls() picks this system's pair).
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
		"exe_size": -1,                 # the exe's size in bytes from the JSON (-1 = not given)
		"assets": {},                   # every asset: name -> browser_download_url
		"sizes": {},                    # every asset that gives one: name -> size in bytes
	}
	var assets = d.get("assets", [])
	if assets is Array:
		for a in assets:
			if not (a is Dictionary):
				continue
			var url = a.get("browser_download_url", "")
			if not (url is String):
				continue
			if a.get("name", "") is String and a["name"] != "":
				out["assets"][a["name"]] = url
				if json_size(a) > 0:
					out["sizes"][a["name"]] = json_size(a)
			match a.get("name", ""):
				EXE_ASSET:
					out["exe_url"] = url
					out["exe_size"] = json_size(a)
				SHA_ASSET:
					out["sha_url"] = url
	return out

## Dev channel: the "dev" prerelease's JSON (releases/tags/dev) -> {tag, version, sha, html_url, exe_url, sha_url,
## assets}; {} when unusable (bad JSON, a draft, another tag, no "<x.y.z>-dev.<sha>" line in its name or notes).
## exe_url / sha_url are the ProjectColony-dev.exe pair ("" when missing: Update now opens the download page).
static func parse_dev_release(text: String) -> Dictionary:
	var j := JSON.new()
	if j.parse(text) != OK:
		return {}
	var d = j.data
	if not (d is Dictionary):
		return {}
	if d.get("draft", false) == true or d.get("tag_name", "") != DEV_TAG:
		return {}
	var version := ""
	for field in ["name", "body"]:
		var f = d.get(field, "")
		if version == "" and f is String:
			version = dev_version_in(f)
	if version == "":
		return {}
	var out := {
		"tag": DEV_TAG,
		"version": version,
		"sha": DevBuild.sha_of(version),
		"html_url": String(d.get("html_url", "")) if d.get("html_url", "") is String else "",
		"exe_url": "",
		"sha_url": "",
		"exe_size": -1,
		"assets": {},
		"sizes": {},
	}
	var assets = d.get("assets", [])
	if assets is Array:
		for a in assets:
			if not (a is Dictionary) or not (a.get("browser_download_url", "") is String):
				continue
			var url: String = a["browser_download_url"]
			if a.get("name", "") is String and a["name"] != "":
				out["assets"][a["name"]] = url
				if json_size(a) > 0:
					out["sizes"][a["name"]] = json_size(a)
			match a.get("name", ""):
				DEV_EXE_ASSET:
					out["exe_url"] = url
					out["exe_size"] = json_size(a)
				DEV_SHA_ASSET:
					out["sha_url"] = url
	return out

## An asset's "size" from release JSON (a number > 0), else -1.
static func json_size(a: Dictionary) -> int:
	var v = a.get("size", -1)
	return int(v) if (v is float or v is int) and v > 0 else -1

## The size of this system's download from parse_release / parse_dev_release (-1 = not given).
static func asset_size(rel: Dictionary, plat: String) -> int:
	if plat == "windows":
		return int(rel.get("exe_size", -1))
	var names := asset_names(plat)
	var sizes = rel.get("sizes", {})
	if names.is_empty() or not (sizes is Dictionary):
		return -1
	return int(sizes.get(names[0], -1))

## The first "<x.y.z>-dev.<hex sha>" in a text ("" when none), e.g. "build 0.1.10-dev.c2755ac (2026-12-10)".
static func dev_version_in(text: String) -> String:
	var re := RegEx.create_from_string("v?(\\d+\\.\\d+(?:\\.\\d+)?-dev\\.[0-9a-fA-F]{7,40})(?![0-9a-zA-Z])")
	var m := re.search(text)
	return m.get_string(1).to_lower() if m != null else ""

## Dev channel: offer the dev release with build sha `remote_sha` to a dev build running `current` (a stamped
## "<x.y.z>-dev.<sha>")? Any other sha is an update (the channel rolls; there is no order). Shas of different lengths
## match on the shorter one. An unstamped current build takes any stamped dev release; no remote sha never offers.
static func dev_is_newer(remote_sha: String, current: String) -> bool:
	var r := remote_sha.strip_edges().to_lower()
	if r.length() < 7:
		return false
	var c := DevBuild.sha_of(current)
	if c == "":
		return true
	return not (r.begins_with(c) or c.begins_with(r))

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

## Where a resumed attempt writes (appended to the temp file afterwards).
static func seg_path(tmp: String) -> String:
	return tmp + ".part"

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

## OS.get_name() -> "windows" / "macos" / "" (any other system never self-updates; its Update opens the download page).
static func platform_of(os_name: String) -> String:
	match os_name:
		"Windows":
			return "windows"
		"macOS":
			return "macos"
	return ""

## The release asset pair a platform updates from: [binary, its .sha256] ([] = none).
static func asset_names(plat: String) -> Array:
	match plat:
		"windows":
			return [EXE_ASSET, SHA_ASSET]
		"macos":
			return [MAC_ZIP_ASSET, MAC_SHA_ASSET]
	return []

## [binary url, sha256 url] of a parse_release() result for a platform ("" for each one the release lacks).
static func asset_urls(rel: Dictionary, plat: String) -> Array:
	var names := asset_names(plat)
	if names.is_empty():
		return ["", ""]
	if plat == "windows":
		return [String(rel.get("exe_url", "")), String(rel.get("sha_url", ""))]
	var assets = rel.get("assets", {})
	if not (assets is Dictionary):
		return ["", ""]
	return [String(assets.get(names[0], "")), String(assets.get(names[1], ""))]

## macOS: the .app bundle holding an executable (".../Project Colony.app/Contents/MacOS/Project Colony" ->
## ".../Project Colony.app"); "" when the executable is not inside a bundle.
static func mac_app_path(exe: String) -> String:
	var i := exe.rfind(".app/Contents/MacOS/")
	if i <= 0 or exe.get_base_dir().get_file() != "MacOS":
		return ""
	return exe.substr(0, i + 4)

## macOS sidecars next to the bundle: "<dir>/<App name>.old.app" (the previous version, deleted on the next start) and
## the hidden "<dir>/.<App name>.update" folder the zip is downloaded and unpacked in (same volume: the swap is a rename).
static func old_app_path(app: String) -> String:
	return app.get_base_dir().path_join(app.get_file().get_basename() + ".old.app")

static func mac_stage_dir(app: String) -> String:
	return app.get_base_dir().path_join("." + app.get_file().get_basename() + ".update")

## Why this macOS copy cannot replace itself, "" when it can: "not_app" (not inside a .app bundle), "translocated"
## (macOS runs a downloaded app that was never moved from a read-only App Translocation copy), "not_writable" (no
## write access to the folder the app is in, e.g. /Applications for a standard user).
static func mac_manual_reason(app: String, folder_writable: bool) -> String:
	if app == "":
		return "not_app"
	if app.contains("/AppTranslocation/"):
		return "translocated"
	if not folder_writable:
		return "not_writable"
	return ""

## The `open` args that start the new bundle as a new instance with our relaunch args (old-macOS -psn_ args dropped).
static func mac_open_args(app: String, args: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray(["-n", app, "--args"])
	for a in args:
		if not a.begins_with("-psn_"):
			out.append(a)
	return out

## Only the updater's own macOS sidecars may be deleted recursively: an absolute path at least two levels deep whose
## last part is "<name>.old.app" or ".<name>.update".
static func safe_to_remove(path: String) -> bool:
	if not path.begins_with("/") or path.count("/") < 2 or path.ends_with("/") or path.contains("/../") \
			or path.contains("/./") or path.contains("//") or path.ends_with("/..") or path.ends_with("/."):
		return false
	var f := path.get_file()
	if f.ends_with(".old.app"):
		return f.length() > ".old.app".length()
	return f.begins_with(".") and f.ends_with(".update") and f.length() > ".update".length() + 1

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
	dev = DevBuild.is_dev()
	var override := _arg("update-url")
	active = should_check(OS.has_feature("template"), override) and (override != "" or not DevBuild.is_space_test())
	if not active:
		set_process(false)      # (the space test never checks: the published dev build would take the space out again)
		return
	if dev:
		_check_url = DEV_URL       # lane dev-channel: the rolling "dev" prerelease, never releases/latest
	print("UPDATER: running v%s%s" % [current_version, " (dev channel)" if dev else ""])
	if override != "":
		_check_url = override
	_auto = _arg("update-auto") != ""
	_exit_after_check = _arg("update-exit-after-check") != ""
	_shot_path = _arg("update-shot")
	match _arg("update-shot-state"):
		"downloading":
			_shot_state = State.DOWNLOADING
		"failed":
			_shot_state = State.FAILED
	_dl_only = _arg("update-download-only")
	platform = platform_of(OS.get_name())
	if platform == "macos" and OS.has_feature("template"):
		_mac_check_writable()
	if OS.has_feature("template"):
		_cleanup_left_s = 30.0
		_cleanup_leftovers()
	_http_check = _new_http()
	_http_check.request_completed.connect(_on_check_done)
	_http_sha = _new_http()
	_http_sha.request_completed.connect(_on_sha_done)
	_http_exe = _new_http(true)
	_http_exe.request_completed.connect(_on_exe_done)
	ui = UpdaterUI.new()
	ui.updater = self
	add_child(ui)
	check_now.call_deferred()

## `big` = the exe/zip download: no total timeout (the stall watchdog in _watch() instead) and a bigger read chunk.
func _new_http(big := false) -> HTTPRequest:
	var h := HTTPRequest.new()
	h.max_redirects = 10
	h.timeout = 0.0 if big else SMALL_TIMEOUT_S
	if big:
		h.download_chunk_size = DL_CHUNK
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
	if state == State.DOWNLOADING:
		_clock += delta
		if retry_in >= 0.0:
			retry_in -= delta
			if retry_in < 0.0:
				_retry_now()
			changed.emit()
		elif _att_active:
			_watch()
	if _shot_path != "" and state == _shot_state and Engine.get_process_frames() > 30 \
			and (state != State.DOWNLOADING or downloaded_bytes > 0):
		_shot_t = maxf(_shot_t, 0.0) + delta
		if _shot_t >= {State.AVAILABLE: 3.0, State.DOWNLOADING: 6.0, State.FAILED: 2.0}.get(state, 3.0):
			_take_shot()

## Delete a .old.exe / .download.tmp left by an update. The old process may still be exiting: retry for ~30 s.
func _cleanup_leftovers() -> void:
	if platform == "macos":
		_cleanup_mac()
		return
	var exe := OS.get_executable_path()
	var old := old_exe_path(exe)
	var tmp := tmp_exe_path(exe)
	if FileAccess.file_exists(tmp) and state != State.DOWNLOADING:
		DirAccess.remove_absolute(tmp)
	if FileAccess.file_exists(seg_path(tmp)) and state != State.DOWNLOADING:
		DirAccess.remove_absolute(seg_path(tmp))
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
	var err := _send(_http_check, _check_url, true)
	_checking = err == OK
	if err != OK:
		print("UPDATER: check not sent (%s)" % error_string(err))

func _headers(api: bool, extra := PackedStringArray()) -> PackedStringArray:
	var h := PackedStringArray(["User-Agent: " + USER_AGENT])
	if api:
		h.append("Accept: application/vnd.github+json")
	h.append_array(extra)
	return h

## Start `url` on `h` with the TLS roots of `mode` ("" = a new request: tls_mode first). `extra` headers (a Range) are
## kept for the TLS retry of the same request.
func _send(h: HTTPRequest, url: String, api: bool, mode := "", extra := PackedStringArray()) -> Error:
	if mode == "":
		mode = tls_mode
		_tls_req[h] = {"url": url, "api": api, "extra": extra, "tried": []}
	_tls_req[h]["tried"].append(mode)
	h.set_tls_options(_bundled_tls() if mode == "bundled" else TLSOptions.client())
	return h.request(url, _headers(api, _tls_req[h].get("extra", PackedStringArray())))

## Bundled-roots client options, loaded once; null when the bundle is missing or does not parse.
func _bundled_tls() -> TLSOptions:
	if _tls_loaded:
		return _tls_bundled
	_tls_loaded = true
	var text := FileAccess.get_file_as_string(CA_BUNDLE)
	var cert := X509Certificate.new()
	if ca_bundle_count(text) == 0 or cert.load_from_string(text) != OK:
		print("UPDATER: TLS fallback: bundled roots unusable (%s)" % CA_BUNDLE)
		return null
	_tls_bundled = TLSOptions.client(cert)
	print("UPDATER: TLS fallback: bundled roots (%d certs)" % ca_bundle_count(text))
	return _tls_bundled

## Called first by every request_completed handler: true = the request was re-sent with other roots (wait again).
## A success makes the roots it used the session's first try.
func _tls_after(h: HTTPRequest, result: int) -> bool:
	var r: Dictionary = _tls_req.get(h, {"tried": []})
	if result == HTTPRequest.RESULT_SUCCESS and not r["tried"].is_empty():
		if tls_mode != r["tried"][-1]:
			tls_mode = r["tried"][-1]
			print("UPDATER: TLS: %s roots work, using them from now on" % tls_mode)
		return false
	if result != HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR or r["tried"].is_empty():
		return false
	var next := tls_retry_mode(result, r["tried"], _bundled_tls() != null)
	if next == "":
		return false
	print("UPDATER: TLS handshake failed with %s roots; retrying with %s roots" % [r["tried"][-1], next])
	return _send(h, r["url"], r["api"], next) == OK

## "tls system+bundled": the roots the last request on `h` tried (for failure lines).
func _tls_tried(h: HTTPRequest) -> String:
	var r: Dictionary = _tls_req.get(h, {})
	return "tls " + ("+".join(PackedStringArray(r["tried"])) if r.has("tried") else tls_mode)

func _on_check_done(result: int, code: int, _headers_in: PackedStringArray, body: PackedByteArray) -> void:
	if _tls_after(_http_check, result):
		return
	_checking = false
	_handle_check(result, code, body)
	if _exit_after_check and state != State.DOWNLOADING and state != State.INSTALLING:
		get_tree().quit()

func _handle_check(result: int, code: int, body: PackedByteArray) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_check_fails += 1
		var wait := check_wait_s(result, code, _check_fails)
		_check_t = CHECK_INTERVAL_S - wait
		print("UPDATER: check failed (result %d, http %d, %s); retry in %d s" % [result, code, _tls_tried(_http_check), int(wait)])
		return
	_check_fails = 0
	if dev:
		_handle_dev_check(body)
		return
	var rel := parse_release(body.get_string_from_utf8())
	if rel.is_empty():
		print("UPDATER: check: no usable release")
		return
	if not is_newer(rel["version"], current_version):
		print("UPDATER: up to date (latest v%s)" % rel["version"])
		if _dl_only != "":
			print("UPDATER: download-only: nothing newer to download")
			get_tree().quit(1)          # a test run fails in seconds instead of sitting until its timeout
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

## Dev channel: the "dev" prerelease replaces the offer whenever its build sha is not ours (no version order).
func _handle_dev_check(body: PackedByteArray) -> void:
	var rel := parse_dev_release(body.get_string_from_utf8())
	if rel.is_empty():
		print("UPDATER: check: no usable dev release")
		return
	if not dev_is_newer(rel["sha"], current_version):
		print("UPDATER: up to date (dev build %s)" % rel["sha"])
		return
	if not latest.is_empty() and latest.get("sha", "") == rel["sha"]:
		return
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
	var plat := "windows" if platform == "" and _dl_only != "" else platform
	var urls := asset_urls(latest, plat)
	if urls[0] == "" or urls[1] == "":
		_fail("This release has no installer file")
		return
	if not OS.has_feature("template") and _dl_only == "":
		_fail("Updating needs the exported game")
		return
	if urls[0] != _part_url:
		total_bytes = asset_size(latest, plat)   # another file: nothing to resume (-1 until a piece tells)
	_seg = SEG_BYTES
	if _dl_only != "":
		_tmp_path = _dl_only
		_dl_t0 = Time.get_ticks_msec()
	elif platform == "macos":
		if not _mac_prepare(urls[0] == _part_url):
			return
	else:
		var exe := OS.get_executable_path()
		_tmp_path = tmp_exe_path(exe)
	_bin_url = urls[0]
	_sha_url = urls[1]
	state = State.DOWNLOADING
	progress = 0.0
	downloaded_bytes = 0
	speed_bps = 0.0
	retry_note = ""
	retry_in = -1.0
	tries = 0
	_att_active = false
	changed.emit()
	print("UPDATER: downloading v%s" % latest["version"])
	_send_sha()

func _send_sha() -> void:
	if _send(_http_sha, _sha_url, false) != OK:
		_fail("Could not start the download")

func _on_sha_done(result: int, code: int, _h: PackedStringArray, body: PackedByteArray) -> void:
	if state != State.DOWNLOADING or _tls_after(_http_sha, result):
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		print("UPDATER: checksum request failed (%s)" % _net_reason(result, code, _http_sha))
		if retryable(result, code):
			_retry_later("sha", plain_reason(result, code), false)
		else:
			_fail("The download failed:\n" + plain_reason(result, code))
		return
	_expected_sha = parse_sha256_text(body.get_string_from_utf8())
	if _expected_sha == "":
		_fail("Download failed (bad checksum file)")
		return
	_start_bin()

## (Re)start the big download and its watchdog: from byte 0, or from the bytes already in _tmp_path for this url.
func _start_bin() -> void:
	_have = file_len(_tmp_path) if _part_url == _bin_url else 0
	if total_bytes > 0 and _have == total_bytes:
		_finish_bin()                   # it stalled after the last byte: all here
		return
	if total_bytes > 0 and _have > total_bytes:
		_have = 0
	_part_url = _bin_url
	var target := _tmp_path if _have == 0 else seg_path(_tmp_path)
	if FileAccess.file_exists(target):
		DirAccess.remove_absolute(target)
	_http_exe.download_file = target
	_att_from = _have
	_att_body = -1
	var to := seg_end(_have, _seg, total_bytes)
	_att_len = to - _have + 1
	_watch_reset()
	var extra := PackedStringArray([range_header(_have, to)])
	if _have > 0:
		print("UPDATER: resuming at %d of %d bytes" % [_have, total_bytes])
	if _send(_http_exe, _bin_url, false, "", extra) != OK:
		_att_active = false
		_fail("Could not start the download")

## After an attempt ends (done, failed or stalled): keep what it got. `code` / `cr_start` = its status and
## Content-Range start (0 / -1 when not known). true = the file got further.
func _bank(code: int, cr_start: int) -> bool:
	var before := _have
	if code != 0 and code != 200 and code != 206:
		# an error page (a 503's text), not file bytes: keep only what earlier attempts had
		var bad := _tmp_path if _att_from == 0 else seg_path(_tmp_path)
		if FileAccess.file_exists(bad):
			DirAccess.remove_absolute(bad)
		print("UPDATER: dropped an http %d answer (not part of the file)" % code)
		return false
	if _att_from == 0:
		_have = file_len(_tmp_path)
		if code == 206 and cr_start > 0:
			print("UPDATER: dropped a piece that started at byte %d, not 0" % cr_start)
			DirAccess.remove_absolute(_tmp_path)
			_have = 0
		return _have > 0
	var seg := seg_path(_tmp_path)
	var n := file_len(seg)
	var act := resume_action(_att_from, total_bytes, code, cr_start, _att_body)
	if act == "append" and n > 0:
		var added := append_file(_tmp_path, seg)
		if added == n:
			_have += n
		else:
			print("UPDATER: could not append the resumed part (%d of %d bytes); starting over" % [added, n])
			DirAccess.remove_absolute(_tmp_path)
			_have = 0
	elif act == "replace" and n > _have:
		DirAccess.remove_absolute(_tmp_path)
		if DirAccess.rename_absolute(seg, _tmp_path) == OK:
			_have = n
		else:
			_have = 0
	print("UPDATER: kept %d bytes (%s %d bytes from %d, http %d)" % [_have, act, n, _att_from, code])
	if FileAccess.file_exists(seg):
		DirAccess.remove_absolute(seg)
	return _have > before

func _watch_reset() -> void:
	_att_active = true
	_att_sent_t = _clock
	_att_grow_t = _clock
	_att_got = 0

## Every frame while the big download is in flight: progress, speed, and the stall watchdog.
func _watch() -> void:
	var got := _http_exe.get_downloaded_bytes()
	if got != _att_got:
		_att_got = got
		_att_grow_t = _clock
		retry_note = ""
	var body := _http_exe.get_body_size()
	if body > 0:
		_att_body = body
		if _att_from == 0 and body != _att_len:
			total_bytes = body          # not the piece asked for: the whole file (a 200, or a file smaller than a piece)
	var replacing := _att_from > 0 and resume_action(_att_from, total_bytes, 0, -1, _att_body) == "replace"
	downloaded_bytes = got if replacing else _att_from + got
	progress = clampf(float(downloaded_bytes) / float(total_bytes), 0.0, 1.0) if total_bytes > 0 else -1.0
	_speed_sample()
	changed.emit()
	var verdict := stall_verdict(_clock - _att_sent_t, _clock - _att_grow_t, got)
	if verdict == "":
		return
	print("UPDATER: download %s at %d of %d bytes (%s)" % [verdict, downloaded_bytes, total_bytes, _tls_tried(_http_exe)])
	_http_exe.cancel_request()          # no request_completed after a cancel; the file is closed
	_att_active = false
	_retry_later("bin", plain_reason(-1, 0, verdict), _bank(0, -1))

## Smoothed bytes per second over ~1 s samples of downloaded_bytes (a restart from 0 resets it).
func _speed_sample() -> void:
	if downloaded_bytes < _spd_b:
		_spd_b = downloaded_bytes
		_spd_t = _clock
	var dt := _clock - _spd_t
	if dt < 1.0:
		return
	var inst := float(downloaded_bytes - _spd_b) / dt
	speed_bps = inst if speed_bps <= 0.0 else lerpf(speed_bps, inst, 0.4)
	_spd_t = _clock
	_spd_b = downloaded_bytes

## A failed attempt: wait and try `step` again, or FAILED after MAX_TRIES attempts in a row that added nothing.
func _retry_later(step: String, reason: String, moved: bool) -> void:
	tries = 0 if moved else tries + 1
	if step == "bin" and not moved:
		_seg = maxi(SEG_MIN, _seg >> 1)   # the piece broke before it was whole: ask for less next time
	if tries >= MAX_TRIES:
		_fail(GAVE_UP_TEXT % reason, true)
		return
	_retry_step = step
	retry_in = retry_wait_s(tries)
	retry_note = reason
	speed_bps = 0.0
	print("UPDATER: %s; retry in %.0f s (failed attempts in a row: %d of %d)" % [reason, retry_in, tries, MAX_TRIES])
	changed.emit()

func _retry_now() -> void:
	retry_in = -1.0
	if _retry_step == "sha":
		_send_sha()
	else:
		_start_bin()

func _on_exe_done(result: int, code: int, headers: PackedStringArray, _body: PackedByteArray) -> void:
	if state != State.DOWNLOADING or not _att_active:
		return
	if _tls_after(_http_exe, result):
		_watch_reset()
		return
	_att_active = false
	var cr := content_range(headers)
	if result == HTTPRequest.RESULT_SUCCESS and (code == 200 or code == 206):
		if code == 206 and cr[1] > 0:
			total_bytes = cr[1]
		var moved := _bank(code, cr[0])
		if code == 200 and _att_body > 0:
			total_bytes = _att_body
		if total_bytes <= 0 and (code == 200 or _att_body < _att_len):
			total_bytes = _have             # no length told: a finished 200 body, or a short last piece, ends the file
		if _have == total_bytes:
			_finish_bin()
		elif moved and code == 206:
			tries = 0
			_start_bin()                    # that piece is in: ask for the next
		else:
			print("UPDATER: download ended at %d of %d bytes (http %d)" % [_have, total_bytes, code])
			_retry_later("bin", "the download ended early", moved)
		return
	if result == HTTPRequest.RESULT_SUCCESS and code == 416 and _have > 0 and cr[1] == _have:
		total_bytes = _have                 # asked past the end of a file of unknown size: it is all here
		_finish_bin()
		return
	if result == HTTPRequest.RESULT_SUCCESS and code == 416:
		print("UPDATER: the server refused to resume at %d bytes (http 416); starting over" % _have)
		DirAccess.remove_absolute(_tmp_path)
		_have = 0
		_part_url = ""
		_retry_later("bin", "the server could not resume the download", false)
		return
	print("UPDATER: download attempt failed (%s)" % _net_reason(result, code, _http_exe))
	if retryable(result, code):
		_retry_later("bin", plain_reason(result, code), _bank(code, cr[0]))
	else:
		_fail("The download failed:\n" + plain_reason(result, code))

## Every byte is in _tmp_path: verify the sha256, then install.
func _finish_bin() -> void:
	retry_note = ""
	downloaded_bytes = _have
	progress = 1.0
	state = State.INSTALLING
	changed.emit()
	var got := file_sha256(_tmp_path)
	if got != _expected_sha:
		print("UPDATER: sha256 mismatch: got %s want %s" % [got, _expected_sha])
		_fail("Download was damaged (checksum mismatch)")
		return
	print("UPDATER: sha256 ok " + got)
	if _dl_only != "":
		print("UPDATER: download-only ok %d bytes in %.1f s" % [file_len(_tmp_path), (Time.get_ticks_msec() - _dl_t0) / 1000.0])
		get_tree().quit()
		return
	if platform == "macos":
		_install_mac.call_deferred()
	else:
		_install.call_deferred()      # let the "Installing" label draw first

## Bytes a Retry would keep (a partial download of the offered file; 0 = it starts over).
func resume_bytes() -> int:
	return _have if _part_url != "" and _part_url == asset_urls(latest, "windows" if platform == "" else platform)[0] \
		and _tmp_path != "" and FileAccess.file_exists(_tmp_path) else 0

func _net_reason(result: int, code: int, h: HTTPRequest) -> String:
	return "http %d" % code if result == HTTPRequest.RESULT_SUCCESS else "network error %d, %s" % [result, _tls_tried(h)]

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

# --- macOS -----------------------------------------------------------------------------------------------------------

## Can this copy replace itself? Sets _app_path and manual_reason (the UI shows the manual-download button when set).
func _mac_check_writable() -> void:
	_app_path = mac_app_path(OS.get_executable_path())
	var writable := false
	if _app_path != "" and not _app_path.contains("/AppTranslocation/"):
		var probe := _app_path.get_base_dir().path_join(".ProjectColony-write-test-%d" % OS.get_process_id())
		writable = DirAccess.make_dir_absolute(probe) == OK
		if writable:
			DirAccess.remove_absolute(probe)
	var was := manual_reason
	manual_reason = mac_manual_reason(_app_path, writable)
	if manual_reason != "" and manual_reason != was:
		print("UPDATER: this copy cannot update itself (%s): %s" % [manual_reason, _app_path])
	if manual_reason != was:
		changed.emit()

## Before a macOS download: re-check (the player may have moved the app since it started), then make an empty stage
## folder next to the app (kept as is when `resume` and it holds a partial zip). false = no download (manual-download
## mode, or the folder failed).
func _mac_prepare(resume := false) -> bool:
	_mac_check_writable()
	if manual_reason != "":
		print("UPDATER: update needs a manual download (%s)" % manual_reason)
		if not _auto:
			open_download_page()
		return false
	var stage := mac_stage_dir(_app_path)
	_tmp_path = stage.path_join(MAC_ZIP_ASSET)
	if resume and FileAccess.file_exists(_tmp_path):
		return true
	if DirAccess.dir_exists_absolute(stage) and not _remove_tree(stage):
		_fail("Could not clear the old update folder")
		return false
	if DirAccess.make_dir_recursive_absolute(stage) != OK:
		_fail("Could not make the update folder next to the game")
		return false
	_tmp_path = stage.path_join(MAC_ZIP_ASSET)
	return true

## Next start after an update: delete "<App name>.old.app"; also a stage folder left by a crash mid-update.
func _cleanup_mac() -> void:
	_cleanup_left_s = 0.0             # one try: deleting a bundle of an exited (or exiting) process works at once
	if _app_path == "" or _app_path.contains("/AppTranslocation/"):
		return
	var stage := mac_stage_dir(_app_path)
	if state != State.DOWNLOADING and state != State.INSTALLING and DirAccess.dir_exists_absolute(stage):
		_remove_tree(stage)
	var old := old_app_path(_app_path)
	if DirAccess.dir_exists_absolute(old):
		if _remove_tree(old):
			print("UPDATER: removed old app " + old.get_file())
		else:
			print("UPDATER: could not remove old app " + old)

## rm -rf for the updater's own sidecars only (safe_to_remove); true when the path is gone.
func _remove_tree(path: String) -> bool:
	if not safe_to_remove(path):
		print("UPDATER: refusing to delete " + path)
		return false
	OS.execute("/bin/rm", ["-rf", path])
	return not DirAccess.dir_exists_absolute(path) and not FileAccess.file_exists(path)

## The one .app bundle directly inside a folder ("" when there is none).
static func _find_app(dir: String) -> String:
	var d := DirAccess.open(dir)
	if d == null:
		return ""
	for n in d.get_directories():
		if n.ends_with(".app") and FileAccess.file_exists(dir.path_join(n).path_join("Contents/Info.plist")):
			return dir.path_join(n)
	return ""

## Unpack the verified zip next to the app, save the world, swap the bundles, start the new one with `open -n`, quit.
## Every failure before the launch leaves the old app in place (and _fail deletes the stage folder).
func _install_mac() -> void:
	var stage := mac_stage_dir(_app_path)
	var unpacked := stage.path_join("unpacked")
	var out := []
	var code := OS.execute("/usr/bin/ditto", ["-x", "-k", _tmp_path, unpacked], out, true)
	var new_app := _find_app(unpacked)
	if code != 0 or new_app == "" or not DirAccess.dir_exists_absolute(new_app.path_join("Contents/MacOS")):
		print("UPDATER: unpack failed (ditto exit %d): %s" % [code, (String(out[0]) if out.size() > 0 else "").strip_edges().left(300)])
		_fail("Could not unpack the download")
		return
	print("UPDATER: unpacked " + new_app.get_file())
	var save_err := save_running_game()
	if save_err != "":
		_fail("Save failed, update cancelled: " + save_err)
		return
	var app := _app_path
	var old := old_app_path(app)
	if DirAccess.dir_exists_absolute(old) and not _remove_tree(old):
		_fail("Could not clear the old backup copy")
		return
	var err := DirAccess.rename_absolute(app, old)
	if err != OK:
		_fail("Could not move the running game aside (%s)" % error_string(err))
		return
	err = DirAccess.rename_absolute(new_app, app)
	if err != OK:
		DirAccess.rename_absolute(old, app)
		_fail("Could not put the new version in place (%s)" % error_string(err))
		return
	var pid := OS.create_process("/usr/bin/open", mac_open_args(app, relaunch_args(OS.get_cmdline_args())))
	if pid <= 0:
		DirAccess.rename_absolute(app, new_app)      # back into the stage folder, which _fail deletes
		DirAccess.rename_absolute(old, app)
		_fail("Could not start the new version")
		return
	_remove_tree(stage)
	print("UPDATER: installed v%s, launched pid %d" % [latest["version"], pid])
	get_tree().quit()

## Save the running world through main.gd's own save (the same conditions as its quit autosave). "" = ok or nothing
## to save (title screen, a lost world with nobody else in it, bench); otherwise the save error, and the update is
## cancelled. v030-clicks: a lost host whose friends still play is saved too (main.lost_alone). `main`: tests pass theirs.
func save_running_game(main: Node = null) -> String:
	if main == null:
		main = get_tree().current_scene
	if main == null or not ("playing" in main) or not main.playing:
		return ""
	if ("bench_on" in main and main.bench_on) or not ("sim" in main) or main.sim == null:
		return ""
	var lost: bool = main.lost_alone() if main.has_method("lost_alone") else main.sim.game_over
	if lost:
		return ""
	if not main.has_method("save_world"):
		return "no save function"
	var err = main.save_world()
	print("UPDATER: saved world before update (%s)" % ("ok" if String(err) == "" else String(err)))
	return String(err)

## `keep_partial`: a download that gave up on the network keeps its bytes, so Retry goes on from there.
func _fail(msg: String, keep_partial := false) -> void:
	print("UPDATER: FAILED: " + msg.replace("\n", " "))
	_http_sha.cancel_request()
	_http_exe.cancel_request()
	_att_active = false
	retry_in = -1.0
	retry_note = ""
	speed_bps = 0.0
	if _tmp_path != "" and FileAccess.file_exists(seg_path(_tmp_path)):
		DirAccess.remove_absolute(seg_path(_tmp_path))
	if not keep_partial:
		_part_url = ""
		_have = 0
	if not keep_partial and _tmp_path != "" and FileAccess.file_exists(_tmp_path):
		DirAccess.remove_absolute(_tmp_path)
	if not keep_partial and platform == "macos" and _app_path != "" and DirAccess.dir_exists_absolute(mac_stage_dir(_app_path)):
		_remove_tree(mac_stage_dir(_app_path))
	error_text = msg
	state = State.FAILED
	changed.emit()
	if _dl_only != "" and _shot_path == "":
		get_tree().quit(1)           # the download-only test run has no player to press Retry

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

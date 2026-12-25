extends RefCounted
## Dev channel (lane dev-channel): the "Project Colony Dev" build of the newest reviewed integration code. A dev build
## is the "Windows Dev" export preset (export_presets.cfg), which adds the custom feature tag "dev". Everything here
## is static and pure where it can be (tests pass the inputs in; OS.has_feature("dev") is false in a source run).
##
## What the tag changes (release builds are untouched):
##   - user data: project.godot application/config/name.dev = "Project Colony Dev", so saves, prefs and logs live in
##     .../Godot/app_userdata/Project Colony Dev (never the release folder);
##   - version: tools/cloud_export_dev.sh stamps "<config/version>-dev.<shortsha>" and colony/dev/build_date into the
##     RUNNER's project.godot only (nothing committed), e.g. "0.1.10-dev.c2755ac";
##   - updater (game/updater.gd): follows the rolling GitHub prerelease tagged "dev" (DEV_URL), compares build shas;
##   - multiplayer (net/session.gd game_version()): the stamped version must match exactly, so a dev build only joins a
##     dev host on the same sha; release and dev refuse each other with channel_mismatch_text();
##   - a small "DEV <sha> <date>" badge on the title screen and in a world (ui/dev_badge.gd);
##   - new worlds: nothing to flip. Every system lands on by default already (citizens via ui/ui_prefs.gd citizens =
##     true, and a dev build starts from a fresh prefs file in its own user folder); the console's cheats are ungated
##     in single player and for the host (ui/console.gd), so /unlockall, /sandbox, /charter, /instant just work.

##
## The space test (lane space-test): the "Windows Space Test" preset, feature tag "spacetest". It is a dev build in every
## point above except these: its own name and user folder ("Project Colony Space Test"), its own words ("Space test"
## instead of a version number), and it never looks for an update (the published "dev" build has no space in it).

const FEATURE := "dev"
const SPACE_FEATURE := "spacetest"
const DEV_MARK := "-dev."
const DATE_SETTING := "colony/dev/build_date"

## Lane exchange-start: tests and shot tools set this to see the dev-only world starts in a source run.
static var force_dev_starts := false

## Tests only: a source run that counts as the space test build.
static var force_space_test := false

## This run is the space test build (the "Windows Space Test" preset).
static func is_space_test() -> bool:
	return force_space_test or OS.has_feature(SPACE_FEATURE)

## This run is a dev build (the "Windows Dev" preset, or the space test).
static func is_dev() -> bool:
	return is_space_test() or OS.has_feature(FEATURE)

## Lane exchange-start: the dev-only world starts (Create New World > Start > Developed city) are offered.
static func dev_starts() -> bool:
	return force_dev_starts or is_dev()

## The short sha in a dev version ("0.1.10-dev.c2755ac" -> "c2755ac"); "" when the version is not a stamped dev one.
static func sha_of(version: String) -> String:
	var i := version.find(DEV_MARK)
	if i < 0:
		return ""
	var s := version.substr(i + DEV_MARK.length()).strip_edges().to_lower()
	if s.length() < 7 or s.length() > 40:
		return ""
	for c in s:
		if not "0123456789abcdef".contains(c):
			return ""
	return s

## A dev version string? ("0.1.10-dev.c2755ac" yes, "0.1.10" no, an unstamped "0.1.10-dev" yes.)
static func is_dev_version(version: String) -> bool:
	return version.contains("-dev")

## The version this run reports (multiplayer hello, title line). A dev build always carries "-dev" even when it was
## exported without the stamp, so it can never pass for a release.
static func channel_version(version: String, dev: bool) -> String:
	if dev and not is_dev_version(version):
		return version + "-dev"
	return version

## The badge text: "DEV c2755ac 2026-12-10" ("DEV" + whatever is known); the space test says "SPACE TEST" instead.
static func badge_text(version: String, date: String) -> String:
	var parts := ["SPACE TEST" if is_space_test() else "DEV"]
	var s := sha_of(version)
	parts.append(s if s != "" else "unstamped")
	if date.strip_edges() != "":
		parts.append(date.strip_edges())
	return " ".join(parts)

## This run's badge text (only meaningful when is_dev()).
static func current_badge_text() -> String:
	return badge_text(String(ProjectSettings.get_setting("application/config/version", "")),
		String(ProjectSettings.get_setting(DATE_SETTING, "")))

## The title's version line in the space test: no version number, because it is not one of the released versions.
static func space_test_text(version: String) -> String:
	var s := sha_of(version)
	return "Space test build" + (" " + s if s != "" else "")

## Multiplayer refusal line for a version mismatch (client `theirs`, host `ours`). Release <-> dev and dev <-> other dev
## sha get their own words; the same version on both sides (only the protocol differs) says so (same_version_text).
static func channel_mismatch_text(theirs: String, ours: String) -> String:
	var td := is_dev_version(theirs)
	var od := is_dev_version(ours)
	if td and not od:
		return "This is a dev build (%s). It can only join a dev host on the same build; the host runs release v%s." % [theirs, ours]
	if od and not td:
		return "The host runs a dev build (%s). Release builds cannot join it; you have v%s." % [ours, theirs]
	if td and od and theirs != ours:
		return "Dev build mismatch: you have %s, the host has %s. Both players need the same dev build." % [theirs, ours]
	return release_mismatch_text(theirs, ours)

## The first release whose updater finishes a big download on a slow link (lane updater-dl: before it, a 60 s total
## timeout cut every download under ~2.2 MB/s). An older copy cannot update itself and needs one download by hand.
const UPDATER_FIXED_IN := "0.2.5"
const DOWNLOAD_PAGE := "github.com/Owen-Silva/project-colony/releases/latest"

## v0.2.2: a release <-> release mismatch says who needs to update: a newer joiner is told the host needs this version;
## v0.2.3: an older joiner is told it needs the host's version. Unreadable versions keep the old line ("Update the game
## first."); the same version on both sides gets same_version_text. Words only: the join rule stays an exact version +
## protocol match.
## v0.2.5 (lane updater-dl): an older joiner from before UPDATER_FIXED_IN (when the host has it) is told to download
## the host's version once, with the link inside the first 120 characters: an old client shows either the "refuse"
## message whole or the websocket close reason, which is cut to 120 (net/session.gd _refuse), whichever lands first.
## Keeps the "Version mismatch" start that tools/qa/mp_real.gd checks for.
static func release_mismatch_text(theirs: String, ours: String) -> String:
	if theirs == ours:
		return same_version_text(ours)
	var c := release_cmp(theirs, ours)
	if c < 0 and release_cmp(theirs, UPDATER_FIXED_IN) < 0 and release_cmp(ours, UPDATER_FIXED_IN) >= 0:
		return "Version mismatch: download %s once from %s (your %s can't update itself)." \
			% [ours, DOWNLOAD_PAGE, theirs]
	if c > 0:
		return "Version mismatch: you have %s, the host has %s. The host needs to update the game to %s." % [theirs, ours, theirs]
	if c < 0:
		return "Version mismatch: you have %s, the host has %s. You need to update the game to %s." % [theirs, ours, ours]
	return "Version mismatch: you have %s, the host has %s. Update the game first." % [theirs, ours]

## Only the protocol differs: both games show the same version, so "you have X, the host has X" would make no sense.
## Under 120 characters for the versions we ship, so the websocket close reason carries it whole (net/session.gd _refuse).
static func same_version_text(ver: String) -> String:
	return "Version mismatch: you and the host have different builds of %s. You both need to update to the newest build." % ver

## Joiner side: an older host (before v0.2.2) refuses a newer joiner with "... Update the game first." too, and a host
## before same_version_text sends it when both versions are the same. The line names both versions, so the joiner
## re-words it; any other refusal comes back unchanged.
static func joiner_refusal_text(why: String) -> String:
	var r := RegEx.create_from_string("^Version mismatch: you have (\\S+), the host has (\\S+)\\. Update the game first\\.$")
	var m := r.search(why)
	if m == null:
		return why
	return release_mismatch_text(m.get_string(1), m.get_string(2))

## -1 / 0 / 1 like a <=> b for plain release versions ("0.10.0" > "0.9.9"); 0 when either side is not "N[.N[.N]]".
static func release_cmp(a: String, b: String) -> int:
	var va := _release_parts(a)
	var vb := _release_parts(b)
	if va.is_empty() or vb.is_empty():
		return 0
	for i in 3:
		if va[i] != vb[i]:
			return -1 if va[i] < vb[i] else 1
	return 0

static func _release_parts(v: String) -> Array:
	var parts := v.strip_edges().trim_prefix("v").split(".")
	if parts.size() < 1 or parts.size() > 3:
		return []
	var out: Array = []
	for p in parts:
		if p == "" or not p.is_valid_int() or p.to_int() < 0:
			return []
		out.append(p.to_int())
	while out.size() < 3:
		out.append(0)
	return out

extends RefCounted
## The version line the title screen shows: "v" + project.godot application/config/version (e.g. "v0.1.6"), the same
## version the updater compares against the latest release. A run with no version set shows "dev build".

static func text() -> String:
	var v := String(ProjectSettings.get_setting("application/config/version", "")).strip_edges()
	return "v" + v if v != "" else "dev build"

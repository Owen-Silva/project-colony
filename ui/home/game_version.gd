extends RefCounted
## The version line the title screen shows: "v" + project.godot application/config/version (e.g. "v0.1.6"), the same
## version the updater compares against the latest release. A run with no version set shows "dev build".
## The space test build shows "Space test build <sha>" (it is not one of the released versions).

const DevBuild = preload("res://game/dev_build.gd")

static func text() -> String:
	var v := String(ProjectSettings.get_setting("application/config/version", "")).strip_edges()
	if DevBuild.is_space_test():
		return DevBuild.space_test_text(v)
	return "v" + v if v != "" else "dev build"

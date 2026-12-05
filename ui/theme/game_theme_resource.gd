extends Theme
## The HUD skin as a Theme resource (ui/theme/game_theme.tres uses this script). It fills itself
## from ui/theme/game_theme.gd at ui_scale 2 when loaded, so the .tres never goes stale.
## For other scales use GameTheme.get_theme(scale) instead.

const GameTheme = preload("res://ui/theme/game_theme.gd")

func _init() -> void:
	GameTheme.populate(self, 2)

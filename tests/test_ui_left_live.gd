extends RefCounted
## The checks of test_ui_left.gd that need a storm or no storm, under the real sun and the weather (that file runs them
## under the old clock). A file of its own: the runner draws one frame per file, and both skies in one frame overflow
## the engine's message queue.
const Skies = preload("res://tests/sky.gd")
const Left = preload("res://tests/test_ui_left.gd")

func scene_test_ui_left_dock_clear_of_the_resource_box_live(t) -> void:
	var left = Left.new()
	Skies.under(true, func(_live): left._ui_left_dock_clear_of_the_resource_box(t))

func scene_test_ui_left_dock_rows_still_at_top_middle_end_live(t) -> void:
	var left = Left.new()
	Skies.under(true, func(_live): left._ui_left_dock_rows_still_at_top_middle_end(t))

func scene_test_ui_left_dock_waits_for_the_pointer_live(t) -> void:
	var left = Left.new()
	Skies.under(true, func(_live): left._ui_left_dock_waits_for_the_pointer(t))

func scene_test_open_desk_stays_when_the_banner_or_the_storm_goes_live(t) -> void:
	var left = Left.new()
	Skies.under(true, func(_live): left._open_desk_stays_when_the_banner_or_the_storm_goes(t))

func scene_test_ui_left_desk_clear_of_card_and_news_live(t) -> void:
	var left = Left.new()
	Skies.under(true, func(_live): left._ui_left_desk_clear_of_card_and_news(t))

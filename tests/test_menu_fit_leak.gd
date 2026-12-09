extends RefCounted
## GameMenuBar.fit_above leak (2026-12-08): it connected a size_changed lambda to the viewport for every root it fit
## and never disconnected it, so after a fitted menu was freed each resize logged "Lambda capture was freed" (one
## per leaked menu) and the connections piled up. Each case runs in its own SubViewport so only fit_above's hooks
## are on the signal; any engine error (the lambda error included) fails the test through the runner's counter.

const GameMenuBar = preload("res://ui/menu_bar.gd")

## A SubViewport holding one host Control. Menus go under the host: a Control parented straight to a viewport adds
## its own size_changed hook (Control._size_changed), which would muddy the count.
static func _new_vp(t) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = Vector2i(1280, 720)
	t.root.add_child(vp)
	vp.add_child(Control.new())
	return vp

static func _host(vp: SubViewport) -> Control:
	return vp.get_child(0) as Control

static func _want(vp: SubViewport) -> float:
	return -GameMenuBar.reserve_px(vp.get_visible_rect().size)

## Fitted while in the tree: re-fits on resize while alive; freeing it drops the hook; a later resize is silent.
func scene_test_fit_above_freed_menu_leaves_no_hook(t) -> void:
	var vp := _new_vp(t)
	var base := vp.size_changed.get_connections().size()
	var c := Control.new()
	_host(vp).add_child(c)
	GameMenuBar.fit_above(c)
	t.check(is_equal_approx(c.offset_bottom, _want(vp)), "fit on call: %s != %s" % [c.offset_bottom, _want(vp)])
	t.check(vp.size_changed.get_connections().size() == base + 1, "one resize hook while open")
	vp.size = Vector2i(1920, 1080)       # a real resize re-fits the live menu
	t.check(is_equal_approx(c.offset_bottom, _want(vp)), "re-fit on resize: %s != %s" % [c.offset_bottom, _want(vp)])
	c.offset_bottom = 0.0
	vp.size_changed.emit()
	t.check(is_equal_approx(c.offset_bottom, _want(vp)), "re-fit on size_changed")
	c.free()
	t.check(vp.size_changed.get_connections().size() == base, "hook dropped after free (got %d, base %d)" %
			[vp.size_changed.get_connections().size(), base])
	for _i in 3:                         # menus opened and closed many times: nothing piles up, nothing errors
		var d := Control.new()
		_host(vp).add_child(d)
		GameMenuBar.fit_above(d)
		d.free()
	t.check(vp.size_changed.get_connections().size() == base, "no pile-up after 3 more menus")
	vp.size = Vector2i(1280, 720)        # old code: "Lambda capture was freed" x4 here (runner counts the errors)
	vp.size_changed.emit()
	vp.free()

## Fitted before entering the tree: hooks on enter, unhooks on leave, re-hooks on re-enter, nothing after free.
func scene_test_fit_above_reenter_and_free(t) -> void:
	var vp := _new_vp(t)
	var base := vp.size_changed.get_connections().size()
	var c := Control.new()
	GameMenuBar.fit_above(c)
	t.check(vp.size_changed.get_connections().size() == base, "no hook before entering a tree")
	_host(vp).add_child(c)
	t.check(is_equal_approx(c.offset_bottom, _want(vp)), "fit on enter")
	t.check(vp.size_changed.get_connections().size() == base + 1, "hook on enter")
	_host(vp).remove_child(c)
	t.check(vp.size_changed.get_connections().size() == base, "unhooked on leave")
	vp.size = Vector2i(1920, 1080)
	_host(vp).add_child(c)
	t.check(vp.size_changed.get_connections().size() == base + 1, "re-hooked on re-enter (once)")
	t.check(is_equal_approx(c.offset_bottom, _want(vp)), "fit on re-enter at the new size")
	c.offset_bottom = 0.0
	vp.size = Vector2i(1280, 720)
	t.check(is_equal_approx(c.offset_bottom, _want(vp)), "re-fit on resize after re-enter")
	c.free()
	t.check(vp.size_changed.get_connections().size() == base, "hook dropped after free")
	vp.size_changed.emit()
	vp.free()

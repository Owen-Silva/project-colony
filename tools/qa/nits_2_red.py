import subprocess, sys
# nits-2c red proofs: undo named lines, run the named test files, put the lines back. RED lines name the group.
W = "game/waypoint_markers.gd"; H = "ui/hud.gd"; R = "ui/whole_rows.gd"; I = "ui/inventory.gd"; O = "ui/overview.gd"
D = "ui/build_dock.gd"; F = "ui/diplo/way_finder.gd"; TL = "tests/test_ui_left.gd"; TK = "tests/test_look_fix.gd"
G = {
 "A": (["test_ui_left", "test_look_fix", "test_build_mode", "test_uifix_screens", "test_s3b_menu", "test_diplo_screen"], [
  (W, "if not dry:", "if true:", 4),
  (H, "and desk.is_ancestor_of(_news_room)", "and false", 0),
  (H, "desk.is_ancestor_of(_news_room)", "false", 0),
  (R, "\tif row is PanelContainer:\n\t\tvar sb", "\tif false:\n\t\tvar sb", 1),
  (I, "var w := _tight_width(ws, _cap_width(ws, cap))", "var w := _cap_width(ws, cap)", 1),
  (F, " and not _gone_since(int(was[0]))", "", 1),
  (O, "if sig == _bld_sig and", "if false and", 1),
  (D, "\tscroll.gui_input.connect(_on_scroll_input)\n", "", 1),
  ("sim/levels.gd", 'load("res://sim/tech.gd").title_of(g)', 'g', 1),
  ("sim/colony_army.gd", "c.tech.name_of(tech)", "tech", 2)]),
 "B": (["test_ui_left", "test_look_fix", "test_build_mode"], [
  (W, "if not box.has_area() and b.position.y >= top:", "if not box.has_area():", 1),
  (TL, "\t\tdesk.close()", "\t\tpass", 0),
  (TK, "\t\tn.get_minimum_size()", "\t\tpass", 1),
  (D, "\tWholeRows.watch(list)", "\tpass", 1),
  (O, "if _fit_key == at + _phone_over(width):", "if false:", 1),
  (D, "\tscroll.scroll_ended.connect(_rest_near)", "\tpass", 1)]),
 "C": (["test_look_fix", "test_build_mode"], [
  (O, "if _stock_cols == cols:", "if _stock_grid.columns == cols:", 1),
  (O, "_cards.size_flags_horizontal = Control.SIZE_EXPAND_FILL if on", "_cards.size_flags_horizontal = Control.SIZE_FILL if on", 1),
  (D, "\t\tget_tree().process_frame.connect(_show_again, CONNECT_ONE_SHOT)", "\t\tpass", 1)]),
}
dry = "--check" in sys.argv
for g, (files, edits) in G.items():
    print("RED GROUP", g, flush=True)
    keep = {}
    for f, old, new, n in edits:
        s = open(f, encoding="utf-8", newline="").read()
        keep.setdefault(f, s)
        c = s.count(old)
        print("RED EDIT %s x%d %r" % (f, c, old[:70]), "" if n == 0 or c == n else "WRONG COUNT", flush=True)
        if not dry:
            open(f, "w", encoding="utf-8", newline="").write(s.replace(old, new))
    if not dry:
        subprocess.run(["bash", "tools/qa/cloud_nits_2_tests.sh"] + files)
        for f, s in keep.items():
            open(f, "w", encoding="utf-8", newline="").write(s)

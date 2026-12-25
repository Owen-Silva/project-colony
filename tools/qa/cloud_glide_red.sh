#!/usr/bin/env bash
# Lane build-smooth, cloud only: one line of the glide repair undone at a time, the test that guards it must fail.
# Judge by "GLIDE RED PROOFS red=N of N".
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . import.log || exit 1
red=0; n=0
one() { # file, sed line, test file, test name
	n=$((n + 1)); sed -i "$2" "$1"
	if git diff --quiet -- "$1"; then echo "NOT CHANGED: $2"; return; fi
	XDG_DATA_HOME="$PWD/home_$n" COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$3 timeout 600 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 5000000 > "red_g$n.log"
	git checkout -q -- "$1"
	if grep -qE "^FAIL [a-z0-9_.]*:$4( |\$)" "red_g$n.log" && ! grep -qE 'SCRIPT ERROR|Parse Error' "red_g$n.log"; then red=$((red + 1)); echo "RED   $2 -> $4"; else echo "GREEN $2 -> $4"; fi
	grep -E '^  \[|SCRIPT ERROR|Parse Error' "red_g$n.log" | cut -c1-220 | head -4
}
R=game/chunk_renderer.gd
one $R 's/^\tif goal < 0.0:$/\tif true:/' test_farzoom scene_test_farzoom_glide_draws_each_tile_once
one $R 's/^\t\t\t_far_behind()$/\t\t\t_far_drop()/' test_farzoom scene_test_farzoom_glide_between_far_zooms
one $R 's/^\t\t_far_back_done(vis)$/\t\tpass/' test_farzoom scene_test_farzoom_glide_between_far_zooms
one $R 's/and _far_covered(.*:$/and true:/' test_farzoom scene_test_farzoom_glide_between_far_zooms
one $R 's/^\t\tif _glide_n > 2: .*$/\t\tif false:/' test_farzoom scene_test_farzoom_glide_between_far_zooms
one $R 's/^const FAR_LAP := .*$/const FAR_LAP := 0.0/' test_farzoom scene_test_farzoom_glide_between_far_zooms
one $R 's/^\tif _tz != zoom or far_period_fixed .*$/\tif true:/' test_farzoom scene_test_farzoom_a_slow_machine_catches_up
one $R 's/^\t_far_first(frame, .*$/\tpass/' test_farzoom scene_test_farzoom_first_frame_has_both_kinds
one $R 's/_first = _ftiles\[mid\]$/_first = _ftiles.values()[_ftiles.size() \/ 2]/' test_farzoom scene_test_farzoom_first_frame_has_both_kinds
one $R 's/^\twhile over > 0 and .*$/\twhile _fback.size() > FAR_BACK_MAX:/' test_farzoom scene_test_farzoom_a_wide_screen_wheels_in
one $R 's/^\t\t\t\t_fnew\[k\] = 0$/\t\t\t\tpass/' test_farzoom scene_test_farzoom_changed_ground_is_drawn_next
one $R 's/^\t\t_fnew\[k\] = 1 .*$/\t\tpass/' test_farzoom scene_test_farzoom_changed_ground_is_drawn_next
one $R 's/return a\[0\] < b\[0\] or .*$/return a[1] < b[1])/' test_farzoom scene_test_farzoom_changed_ground_is_drawn_next
one $R 's/^\t_far_drop()  *# the earlier zoom.*$/\tpass/' test_farzoom scene_test_farzoom_a_new_world_shows_no_old_ground
one $R 's/^\t_far_trim(view)$/\tpass/' test_farzoom scene_test_farzoom_hidden_tiles_have_a_limit
one $R 's/^\tvar over := -one - .*$/\tvar over := -one \/ 2/' test_farzoom scene_test_farzoom_hidden_tiles_have_a_limit
one $R 's/^const FAR_LET_GO := .*$/const FAR_LET_GO := 1000/' test_farzoom scene_test_farzoom_hidden_tiles_have_a_limit
one $R 's/^\t\t\t_far_grid(_ftiles\[t\], 1)$/\t\t\tpass/' test_farzoom scene_test_farzoom_asks_only_the_tiles_under_it
one $R 's/^\t\t_far_grid(_fback\[0\], -1)$/\t\tpass/' test_farzoom scene_test_farzoom_asks_only_the_tiles_under_it
one $R 's/^\t\t\t_far_grid(_fback\[i\], -1)$/\t\t\tpass/' test_farzoom scene_test_farzoom_asks_only_the_tiles_under_it
one $R 's/^\t_fgrid.clear()$/\tpass/' test_farzoom scene_test_farzoom_asks_only_the_tiles_under_it
one $R 's/^\t\t\t\t\tall = false$/\t\t\t\t\tpass/' test_farzoom scene_test_farzoom_asks_only_the_tiles_under_it
one game/main.gd 's/^\tchunks.far_close()$/\tpass/' test_farzoom scene_test_farzoom_the_title_keeps_no_pictures
one game/command_mode.gd 's/_set_zoom(z1, _z_to)/_set_zoom(z1)/' test_command_view scene_test_opening_tells_the_glides_end
one game/command_mode.gd 's/_restore_zoom, e), _restore_zoom)/_restore_zoom, e))/' test_command_view scene_test_opening_tells_the_glides_end
echo "GLIDE RED PROOFS red=$red of $n"

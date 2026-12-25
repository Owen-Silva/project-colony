#!/usr/bin/env bash
# Lane small-4: red proof. The new tests/test_prewarm.gd with the warm-up of OLD must fail in the two "waits for" scenes.
set -u
. tools/qa/cloud_capped.sh
OLD=${OLD:?full sha}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git fetch -q --depth 1 https://github.com/Owen-Silva/project-colony.git "$OLD" || exit 1
git show FETCH_HEAD:game/prewarm.gd > .old_prewarm && sed 's/^const FAR_ZOOM/const MID_ZOOM := 1.0\nconst WAIT := 10\nconst LAND_HERO := 11\nconst FAR_ZOOM/' .old_prewarm > game/prewarm.gd; rm .old_prewarm
bash tools/godot_import.sh "$G" . || exit 1
COLONY_TEST_ONLY=test_prewarm capped t.log 900 "$G" --headless --path . -s tests/run_tests.gd
grep -aE '^FAIL|[0-9]+ passed|SCRIPT ERROR|Parse Error' t.log | cut -c1-260 | head -60
echo "RED PROOF DONE"

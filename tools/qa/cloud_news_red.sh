#!/usr/bin/env bash
# Lane small-4: red proof. The new tests/test_news_view.gd with the two page files of OLD must fail in both scenes.
set -u
. tools/qa/cloud_capped.sh
OLD=${OLD:?full sha}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git fetch -q --depth 1 https://github.com/Owen-Silva/project-colony.git "$OLD" || exit 1
git checkout FETCH_HEAD -- ui/news_room.gd ui/tech_screen.gd || exit 1
bash tools/godot_import.sh "$G" . || exit 1
COLONY_TEST_ONLY=test_news_view capped t.log 900 "$G" --headless --path . -s tests/run_tests.gd
grep -aE '^FAIL|^  \[|^SAY news-view .*: on the page|[0-9]+ passed|SCRIPT ERROR|Parse Error' t.log | cut -c1-260 | head -80
echo "RED PROOF DONE"

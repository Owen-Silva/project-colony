#!/usr/bin/env bash
# Lane small-6: every script parsed first, then tools/qa/small6_shots.gd at five sizes on this commit, then its desk and
# army parts on the game of before the repairs (OLD: only ui/ and sim/ are put back), which must fail on phones. The row of
# the army desk must stand in the same places before and after at 1280 and 1920. Cloud only (it changes the tree).
# Judge by "S6 GATE OK|BAD"; look at shots/sheets.
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only"; exit 1; }
OLD=${OLD:-b6bc7323e46c109ff085173adc6c3321499a241c}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
S=$PWD/shots
bad=0
mkdir -p "$S/new" "$S/old" "$S/sheets"
bash tools/qa/cloud_left_parse.sh all 2>&1 | tail -15 | tee "$S/parse_tail.txt"
grep -qE "PARSE CHECK files=[0-9]+ ok=[0-9]+ bad=0" "$S/parse_tail.txt" || { echo "S6 GATE BAD parse"; exit 1; }
one() { # <new|old> <size> <part>
	L=$S/$1-$2-$3.log
	timeout 300 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --resolution $2 --rendering-driver opengl3 \
		-s tools/qa/small6_shots.gd --no-title -- --out="$S/$1" --tag=$2 --part=$3 2>&1 | head -c 20000000 >"$L"
	echo "== $1 $2 $3: $(grep -E 'LETTERSQA SUMMARY' "$L" | tail -1)"
	grep -E "^S6|LETTERSQA FAIL|SCRIPT ERROR|Parse Error|Error calling" "$L" | cut -c1-420 | head -14
}
for RP in ${1:-$(for R in 320x568 393x852 844x390 1280x720 1920x1080; do echo $R:desk $R:army $R:news; done)}; do R=${RP%:*}; P=${RP#*:}
	one new $R $P
	grep -qE "LETTERSQA SUMMARY pass=[1-9][0-9]* fail=0 shots=[1-9][0-9]* errors=0" "$L" && grep -q "S6 DONE" "$L" && ! grep -qE "SCRIPT ERROR|Parse Error|Error calling" "$L" || { echo "S6 BAD $R $P"; bad=1; }
done
if [ -n "${1:-}" ]; then          # only the named pictures, e.g. "320x568:news 844x390:army"; the old tree is left out
	cp "$S"/new/*.png "$S/sheets/"
	[ $bad = 0 ] && echo "S6 PART GATE OK: $1" || echo "S6 PART GATE BAD"
	exit $bad
fi
git fetch -q --depth=1 origin "$OLD" 2>/dev/null
git checkout -q "$OLD" -- ui sim || { echo "S6 BAD no old tree"; bad=1; }
for R in 320x568 393x852 1280x720 1920x1080; do for P in desk army; do one old $R $P; done; done
git checkout -q HEAD -- ui sim
for R in 1280x720 1920x1080; do
	a=$(grep "^S6 $R army row" "$S/new-$R-army.log"); b=$(grep "^S6 $R army row" "$S/old-$R-army.log")
	[ -n "$a" ] && [ "$a" = "$b" ] && echo "S6 SAME army row at $R" || { echo "S6 BAD army row moved at $R"; bad=1; }
	# the desk covered the card's lower edge here too, so an open desk moves the card; with the desk shut nothing moves
	a=$(grep "^S6 $R desk shut again" "$S/new-$R-desk.log"); b=$(grep "^S6 $R desk shut again" "$S/old-$R-desk.log")
	[ -n "$a" ] && [ "$a" = "$b" ] && echo "S6 SAME card at $R, desk shut" || { echo "S6 BAD the card moved at $R, desk shut"; bad=1; }
done
for R in 320x568 393x852 1280x720 1920x1080; do
	grep -q "LETTERSQA FAIL card_not_behind" "$S/old-$R-desk.log" && echo "S6 OLD FAULT desk $R" || { echo "S6 BAD the old tree does not show the desk's fault at $R"; bad=1; }
	[ $R = 393x852 ] || continue      # at 320 the row is so narrow that the arrows had 20 already
	grep -q "LETTERSQA FAIL arrows_a_finger" "$S/old-$R-army.log" && echo "S6 OLD FAULT arrows $R" || { echo "S6 BAD the old tree does not show the arrows' fault at $R"; bad=1; }
done
for R in 320x568 393x852 844x390 1280x720 1920x1080; do
	H=620; case $R in 1*|844*) H=400 ;; esac
	montage "$S"/new/small6_desk_*_$R.png -geometry "x$H+6+6" -tile 3x -background '#444' "$S/sheets/desk_$R.png"
	montage "$S"/new/small6_army_*_$R.png "$S"/new/small6_news_$R.png -geometry "x$H+6+6" -tile 3x -background '#444' "$S/sheets/army_news_$R.png"
done
for R in 320x568 393x852; do montage "$S"/old/small6_desk_[01]*_$R.png "$S"/old/small6_army_0_$R.png -geometry "x620+6+6" -tile 3x -background '#444' "$S/sheets/old_$R.png"; done
command -v montage >/dev/null || cp "$S"/new/*.png "$S/sheets/"
ls "$S/sheets"
[ $bad = 0 ] && echo "S6 GATE OK" || echo "S6 GATE BAD"

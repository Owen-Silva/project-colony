#!/usr/bin/env bash
# Are the tests in tests/test_space_line3.gd worth anything? Puts each old line back, one at a time, each in a copy of the
# tree (nothing cut is ever committed): every cut must turn ITS OWN test RED, the tree as it is must be GREEN.
# Cloud only. Judge by the closing "LINE3 RED GATE OK|BAD".
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . || exit 1
ROOT=$PWD
mkdir -p shots/red
cat > line3_cut.py <<'P'
import io, sys
FL, RT, RS = "sim/space/flights.gd", "sim/space/routes.gd", "sim/space/rest.gd"
# name: (the test that must be red, file, new text's old text, exactly once in the file, what stands there instead)
CUTS = {
	"none": None,
	"outlives": ("the_crew_outlives_the_town", FL, "if b == null and int(r.get", "if b == null and c != null and int(r.get"),
	"words_goods": ("a_route_whose_ship_stands_there", RT, "if not l.is_empty() and u.population(pid, here) < 0:", "if false:"),
	"words_short": ("a_route_whose_ship_stands_there", RT, "\t\tif u.population(pid, here) < 0:", "\t\tif false:"),
	"calls": ("a_route_whose_ship_stands_there", RT, "not (r.load.is_empty() or u.population(pid, here) < 0):", "not r.load.is_empty():"),
	"stands": ("a_pad_another_ship_stands_on", RT, "if int(rt.b) > 0 and int(o.ph) == Ships.Ph.LOADING and", "if false and"),
	"mirror": ("switched_on_where_another_route_goes", RT, "if stands > 0 and", "if false and"),
	"diary": ("a_new_town_starts_its_own_books", RS, "if w.diary.drop(int(p.pid)):", "if false:"),
	"last": ("a_new_town_starts_its_own_books", RS, "if not Books._town_of(w.last, int(p.pid)).is_empty():", "if false:"),
	"ids": ("a_new_town_starts_its_own_books", "sim/sim.gd", 'maxi(1, int(d.get("ids", 1)))', "1"),
	"awake": ("a_ship_that_cant_land_keeps_nobody_awake", RS, "if left <= -SOON and Routes.on(r) and", "if false and"),
	"ground": ("an_empty_ship_and_no_town", FL, '\t\tif pad == 0 and (p == null or p.colony == null) and int(r.kind) == Ships.Kind.TRANSPORT and not r.has("down"):', "\t\tif false:"),
}
if sys.argv[1] == "names":
	print(" ".join(CUTS))
elif sys.argv[1] == "test":
	print("test_line3_" + CUTS[sys.argv[2]][0] if CUTS[sys.argv[2]] else "")
elif CUTS[sys.argv[2]]:
	_, f, old, new = CUTS[sys.argv[2]]
	s = io.open(f, encoding="utf-8", newline="").read()
	if s.count(old) != 1:
		sys.exit("%s: %d times in %s" % (sys.argv[2], s.count(old), f))
	io.open(f, "w", encoding="utf-8", newline="").write(s.replace(old, new))
P
one() {
	local k=$1 d=/tmp/red_$1 log=$ROOT/shots/red/$1.log own sum fails v=GREEN
	own=$(python3 "$ROOT/line3_cut.py" test "$k")
	rm -rf "$d"
	mkdir -p "$d/home" && cp -r "$ROOT/." "$d/tree" && cd "$d/tree" || exit 1
	python3 "$ROOT/line3_cut.py" cut "$k" || { echo "== $k: BAD (not cut)"; return; }
	XDG_DATA_HOME=$d/home COLONY_TEST_ONLY=test_space_line3 timeout 600 "$G" --headless --path . -s tests/run_tests.gd > "$log" 2>&1
	sum=$(grep -aE '^[0-9]+ passed' "$log" | tail -1)
	fails=$(grep -aE '^FAIL' "$log" | sed -E 's/.*:(test_[a-z0-9_]+).*/\1/' | sort -u | tr '\n' ' ')
	[ -n "${fails// /}" ] && v=RED
	if [ $v = RED ] && [ -n "$own" ]; then
		case " $fails " in *" $own "*) ;; *) v="WRONG (its own test stayed green)" ;; esac
	fi
	{ [ -z "$sum" ] || grep -aqE "Parse Error|Compile Error|SCRIPT ERROR" "$log"; } && v="BAD (did not run clean)"
	echo "== $k: $v | wants ${own:-nothing} | ${sum:-no summary} | $fails"
	cd "$ROOT" && rm -rf "$d"
}
export -f one
export G ROOT
NAMES=$(python3 line3_cut.py names) || exit 1
echo "$NAMES" | tr ' ' '\n' | xargs -P 3 -I{} bash -c 'one {}' | tee shots/red/result.txt
want=$(($(echo "$NAMES" | wc -w) - 1))
bad=0
grep -q '^== none: GREEN' shots/red/result.txt || bad=1
[ "$(grep -c ': RED' shots/red/result.txt)" = $want ] || bad=1
echo "red as they should be: $(grep -c ': RED' shots/red/result.txt) of $want"
echo "LINE3 RED GATE $([ $bad = 0 ] && echo OK || echo BAD)"

#!/usr/bin/env bash
# Are the cargo route tests worth anything? Takes each route hook out of sim/space/flights.gd, one at a time and then
# all together, each in a copy of the tree, and runs tests/test_space_routes.gd: every one must turn RED.
# The cost test does not count (copies run side by side). Cloud only. Judge by the closing "RED GATE OK|BAD".
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . || exit 1
ROOT=$PWD
mkdir -p shots/red
cat > red_cut.py <<'P'
import io, sys
CUTS = {
	"busy": ("if body >= 0 and Routes.on(", "if false and Routes.on("),
	"order": ("why = Routes.order(u, pid, cmd)", "pass"),
	"keeps": (" or Routes.keeps(u, r):", ":"),
	"launch_empty": ("((r.load as Dictionary).is_empty() and not Routes.on(r))", "(r.load as Dictionary).is_empty()"),
	"place_empty": ("\t\tload_ = Routes.BARE", "\t\tpass"),
	"news_launch": ("\tif not Routes.on(r):  ", "\tif true:  "),
	"step": ("Routes.step(u, r)", "pass"),
	"holds": (' and not (r.has("route") and Routes.holds(u, r)):', ":"),
	"near_town": ("out if not out.is_empty() else Routes.BARE", "out"),
	"land_empty": ("\telif out.is_empty():", "\telif false:"),
	"news_land": ("sure | (Manifest.QUIET if Routes.on(r) else 0)", "sure"),
	"land_hand": ("\tif Routes.on(r):\n\t\treturn Routes.E_BUSY", "\tpass"),
	"refused": ('(" Stop its route to pick a place." if Routes.on(r) else ', '(" Pick another place for your ship." if Routes.on(r) else '),
	"news_pad": ("\t\tif Routes.on(r):", "\t\tif false:"),
}
what, path = sys.argv[1:]
if what == "names":
	print("none " + " ".join(CUTS) + " all")
	sys.exit()
s = io.open(path, encoding="utf-8", newline="").read()
for k, (a, b) in CUTS.items():
	if what in (k, "all"):
		if s.count(a) != 1:
			sys.exit("CUT BAD %s: found %d times" % (k, s.count(a)))
		s = s.replace(a, b)
io.open(path, "w", encoding="utf-8", newline="").write(s)
P
one() {
	local k=$1 d=/tmp/red_$1 log=$ROOT/shots/red/$1.log
	mkdir -p "$d/home" && cp -r "$ROOT/." "$d/tree" && cd "$d/tree" || exit 1
	python3 "$ROOT/red_cut.py" "$k" sim/space/flights.gd || { echo "== $k: BAD (not cut)"; return; }
	XDG_DATA_HOME=$d/home COLONY_TEST_ONLY=test_space_routes timeout 900 "$G" --headless --path . -s tests/run_tests.gd > "$log" 2>&1
	local sum fails v
	sum=$(grep -aE '^[0-9]+ passed' "$log" | tail -1)
	fails=$(grep -aE '^FAIL' "$log" | grep -v test_routes_cost | sed -E 's/.*:(test_[a-z_]+).*/\1/' | tr '\n' ' ')
	v=GREEN
	[ -n "$fails" ] && v=RED
	{ [ -z "$sum" ] || grep -aq "Parse Error" "$log"; } && v="BAD (did not run)"
	echo "== $k: $v | ${sum:-no summary} | script errors $(grep -ac 'SCRIPT ERROR' "$log") | $fails"
	rm -rf "$d"
}
export -f one
export G ROOT
python3 red_cut.py names x | tr ' ' '\n' | xargs -P 3 -I{} bash -c 'one {}' | tee shots/red/result.txt
bad=0
grep -q "^== none: GREEN" shots/red/result.txt || bad=1
[ "$(grep -c ': RED' shots/red/result.txt)" = 15 ] || bad=1
echo "RED GATE $([ $bad = 0 ] && echo OK || echo BAD)"

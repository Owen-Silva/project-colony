#!/usr/bin/env bash
# Why did the number of the 200 trips (tests/test_space_routes.gd, DIGEST) change? The trips as they are, and with the
# rules in CUTS taken out again: with them out it must be the old number. Linux and Windows (Git Bash), cloud only.
#   cloud_space_trips_cut.sh <old number> [new number] [each]     (each: the player as he was before (c7,8), and the player of now with one rule out, too)
# Judge by "TRIPS CUT OK|BAD".
set -u
OLD=$1 NEW=${2:-[0-9]+}
mkdir -p ../dl ../w
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
case "$(uname -s)" in
	MINGW*|MSYS*|CYGWIN*) O=windows; Z=Godot_v4.7.2-stable_win64.exe.zip; B=Godot_v4.7.2-stable_win64_console.exe ;;
	*) O=linux; Z=Godot_v4.7.2-stable_linux.x86_64.zip; B=Godot_v4.7.2-stable_linux.x86_64 ;;
esac
PY=python3; $PY -c "" 2>/dev/null || PY=python
curl -sSL -o ../dl/t.zip "$REL/$Z" && $PY -m zipfile -e ../dl/t.zip ../dl || { echo "TRIPS CUT BAD $O (no engine)"; exit 1; }
G=$(cd ../dl && pwd)/$B; chmod +x "$G"
W=$(cd ../w && pwd)
cat > ../w/cut.py <<'P'
import io, sys
FL, RT = "sim/space/flights.gd", "sim/space/routes.gd"
CUTS = [
	# lane line2-fix. A planet asleep is called when the books are short.
	(RT, " + ([true] if s == null else [])", ""),
	# One pad, one route; a route without a chosen pad passes by those of the others.
	(RT, "if int(o.route.a) == int(rt.a):", "if false:"),
	(RT, "if int(rt.b) > 0 and int(o.route.b) == int(rt.b):", "if false:"),
	(RT, "Manifest.pad_at(s, pid, taken)", "Manifest.pad_at(s, pid)"),
	# A route switched on again forgets the place picked by hand.
	(RT, "\t\tr.at = []                        # a place picked", "\t\tpass                             # a place picked"),
	# An empty ship does not land on a building.
	(FL, "\t\t\twhy = Manifest.put_error(s, pid, Routes.BARE, at, Manifest.ROOM)", "\t\t\tpass"),
	# A ship over a town without ground asks again later and later.
	(RT, "\tvar g: Array = r.get(\"gnd\", [0, 0])\n", "\tif true:\n\t\treturn Manifest.near_town(s, int(r.pid), load_)\n\tvar g: Array = r.get(\"gnd\", [0, 0])\n"),
	# Not rules: the random player of the test does what a refusal says. He takes a pad no other route of his has chosen,
	# and he stops the other route when his ship stands on its pad.
	("tests/test_space_routes.gd", "\t\t\tpad = _free_pad(h, pid, id, pads, pad)\n", ""),
	("tests/test_space_routes.gd", "\t\t\tfirst = _stop_other(h, pid, id, cmd)\n", ""),
]
for path, a, b in CUTS if sys.argv[2] == "all" else [CUTS[int(i)] for i in sys.argv[2].split(",")]:
	p = sys.argv[1] + "/" + path
	s = io.open(p, encoding="utf-8").read()
	if s.count(a) != 1:
		sys.exit("not cut: %s found %d times" % (path, s.count(a)))
	io.open(p, "w", encoding="utf-8", newline="\n").write(s.replace(a, b))
P
bash tools/godot_import.sh "$G" . > ../w/import.log 2>&1 || { tail -5 ../w/import.log; echo "TRIPS CUT BAD $O (import)"; exit 1; }
cp -r . ../w/now && cp -r . ../w/cut || exit 1
$PY ../w/cut.py ../w/cut all || { echo "TRIPS CUT BAD $O (not cut)"; exit 1; }
one() {
	(cd "$W/$1" && COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_space_routes timeout 1500 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 20000000 > "$W/$1.log")
	echo "== $O $1: $(grep -a 'SPACEROUTES trips' "$W/$1.log" | tr -d '\r') | $(grep -aE '^[0-9]+ passed' "$W/$1.log" | tail -1 | tr -d '\r') | script errors $(grep -acE 'SCRIPT ERROR|Parse Error' "$W/$1.log")"
}
one now & one cut & wait
if [ "${3:-}" = each ]; then
	for i in 7,8 1 2 3 5; do
		cp -r . "$W/c$i" && $PY ../w/cut.py "$W/c$i" $i && one c$i &
		[ $i = 2 ] && wait
	done
	wait
	grep -aE 'SPACEROUTES (trips|seen|stands|pads)' "$W"/*.log | tr -d '\r' | sed 's|^.*/w/||' | cut -c1-1500
fi
if grep -aqE "SPACEROUTES trips.*digest=$NEW([^0-9]|$)" "$W/now.log" && grep -aqE "SPACEROUTES trips.*digest=$OLD([^0-9]|$)" "$W/cut.log"; then
	echo "TRIPS CUT OK $O"
else
	echo "TRIPS CUT BAD $O"
fi

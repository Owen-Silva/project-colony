#!/usr/bin/env bash
# Released Windows builds vs the REAL GitHub API (cloudtest --os windows, Git Bash). Downloads ProjectColony.exe of each
# tag in TAGS from the GitHub release, then runs it twice with no --update-url (so it asks
# api.github.com/repos/Owen-Silva/project-colony/releases/latest like a player's copy does):
#   1. --headless --update-exit-after-check: the UPDATER lines say whether it found the latest release;
#   2. windowed, --update-shot=build/shot_<tag>.png: a screenshot of the title screen once the update card shows.
# Prints one "REAL <tag> found=<yes|no> <last UPDATER line>" per tag, then "REAL OK <n>" (every tag found the latest)
# or "REAL BAD <missed>/<n>". Logs and shots: build/real_*.log, build/shot_*.png.
# cloudtest --committed --os windows --timeout 30 --artifacts "build/*.log,build/*.png,build/*.txt" -- "bash tools/cloud_updater_real_win.sh"
set -u
export MSYS_NO_PATHCONV=1
TAGS=${TAGS:-"v0.1.0 v0.1.1 v0.1.2 v0.1.3 v0.1.4 v0.1.5"}
REPO=https://github.com/Owen-Silva/project-colony
API=https://api.github.com/repos/Owen-Silva/project-colony/releases/latest
mkdir -p build
winpath() { cygpath -m "$PWD/$1"; }

ratelimit() {   # the runner IP's unauthenticated API budget (60/h): a 403 here would explain a "check failed"
	curl -sS -o /dev/null -D - -H "User-Agent: ProjectColony-Updater" "$API" | tr -d '\r' | grep -iE "^HTTP/|^x-ratelimit-(limit|remaining|reset)" | tr '\n' ' '
	echo
}
echo "API before: $(ratelimit)"
LATEST=$(curl -sS -H "User-Agent: ProjectColony-Updater" "$API" | grep -m1 '"tag_name"' | sed 's/.*"tag_name": *"\([^"]*\)".*/\1/')
echo "latest release per API: $LATEST"

N=0; MISS=0
for T in $TAGS; do
	N=$((N + 1))
	D="run_$T"; mkdir -p "$D"
	curl -sSL -o "$D/ProjectColony.exe" "$REPO/releases/download/$T/ProjectColony.exe"
	echo "== $T exe $(stat -c %s "$D/ProjectColony.exe" 2>/dev/null) bytes sha $(sha256sum "$D/ProjectColony.exe" | cut -d' ' -f1)"
	S=$(date +%s)
	timeout 90 "$D/ProjectColony.exe" --headless --update-exit-after-check --log-file "$(winpath "build/real_$T.log")" >"build/real_$T.out" 2>&1
	E=$?
	echo "   headless exit=$E after $(( $(date +%s) - S )) s"
	cat "build/real_$T.out" >>"build/real_$T.log"
	grep -h "UPDATER:" "build/real_$T.log" | sort -u | sed 's/^/   /'
	grep -iE "error|tls|ssl|certificate" "build/real_$T.log" | grep -v "UPDATER:" | sort -u | head -5 | sed 's/^/   ERR? /'
	LAST=$(grep -h "UPDATER:" "build/real_$T.log" | tail -1)
	if grep -q "UPDATER: update available v${LATEST#v}" "build/real_$T.log"; then F=yes; else F=no; MISS=$((MISS + 1)); fi
	echo "REAL $T found=$F $LAST"
	# Windowed: the title screen with the card (the shot quits the game; no card = runs to the timebox).
	S=$(date +%s)
	timeout 60 "$D/ProjectColony.exe" --update-shot="$(winpath "build/shot_$T.png")" --log-file "$(winpath "build/realwin_$T.log")" >"build/realwin_$T.out" 2>&1
	E=$?
	cat "build/realwin_$T.out" >>"build/realwin_$T.log"
	echo "   windowed exit=$E after $(( $(date +%s) - S )) s; $(grep -h "UPDATER: shot\|UPDATER: update available\|UPDATER: check failed" "build/realwin_$T.log" | tr '\n' ' ')"
	grep -iE "OpenGL|ANGLE|Vulkan|D3D12|video adapter" "build/realwin_$T.log" | head -2 | sed 's/^/   /'
done
echo "API after: $(ratelimit)"
ls -la build/*.png 2>/dev/null
if [ "$MISS" = "0" ]; then echo "REAL OK $N"; else echo "REAL BAD $MISS/$N"; exit 1; fi

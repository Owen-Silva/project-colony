# Shared by tools/cloud_updater_real_install_win.sh and tools/cloud_updater_world_win.sh (Git Bash on a cloud Windows
# runner; source it, never run it). Released exes only: nothing here exports, fakes or redirects a build, and no
# request ever carries a token.
# GitHub gives a runner's address 60 API calls an hour WITHOUT a token, shared with whoever had that address before us.
# A run that hits the limit says nothing about the updater: rate_limited prints one line and exits 75.
export MSYS_NO_PATHCONV=1
REPO=https://github.com/Owen-Silva/project-colony
API=https://api.github.com/repos/Owen-Silva/project-colony/releases/latest
N=0; BADN=0
check() {   # $1 = label, $2 = 0 when ok
	N=$((N + 1))
	if [ "$2" = "0" ]; then echo "CHECK ok   $1"; else echo "CHECK FAIL $1"; BADN=$((BADN + 1)); fi
}
haslog() { grep -aqF -- "$2" "$1"; echo $?; }
winpath() { cygpath -m "$PWD/$1"; }
sha() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
published_sha() { curl -sSfL "$REPO/releases/download/$1/ProjectColony.exe.sha256" | tr -d '\r' | awk '{print tolower($1); exit}'; }

rate_limited() {   # $1 = who was refused
	if [ "$BADN" != 0 ]; then echo "RATE LIMITED ($1), but $BADN check(s) had failed before that: BAD"; exit 1; fi
	echo "RATE LIMITED, not a verdict: $1"
	exit 75
}
latest_release() {   # sets LATEST; a rate-limit answer (429, or 403 that says so) ends the script with 75
	local code
	code=$(curl -sS -D build/api.hdr -o build/api.json -w '%{http_code}' -H "User-Agent: ProjectColony-Updater" "$API")
	if [ "$code" = 429 ] || { [ "$code" = 403 ] && { grep -qiE '^x-ratelimit-remaining: *0' build/api.hdr || grep -qi 'rate limit' build/api.json; }; }; then
		rate_limited "the script's first API request got http $code"
	fi
	LATEST=$(grep -m1 '"tag_name"' build/api.json | sed 's/.*"tag_name": *"\([^"]*\)".*/\1/')
	echo "latest release per API: ${LATEST:-none} (http $code)"
}
exe_rate_limited() {   # $1 = an exe's log, $2 = the line a good check prints. The exe never got an answer but 403/429?
	grep -aqF -- "$2" "$1" && return 0
	grep -aqE 'UPDATER: check failed \(result 0, http (403|429),' "$1" || return 0
	grep -aE 'UPDATER: check failed' "$1" | sed 's/^/   /'
	rate_limited "the game's own update check ($1)"
}

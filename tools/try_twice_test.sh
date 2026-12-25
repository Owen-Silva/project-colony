#!/usr/bin/env bash
# Tests tools/try_twice.sh (no Godot needed; seconds). Last line: TRY TWICE OK <n> checks | TRY TWICE BAD
#   bash tools/try_twice_test.sh
set -u
cd "$(dirname "$0")/.." || exit 1
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
T="bash tools/try_twice.sh"
N=0; BAD=0
ok() { N=$(( N + 1 )); if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "BAD  $1: got '$2', wanted '$3'"; BAD=1; fi; }

$T 10 "a good one" -- true >"$D/o"; ok "good: exit" $? 0
ok "good: says nothing" "$(cat "$D/o")" ""

cat >"$D/second.sh" <<'IN'
echo x >>"$1/tries"; echo "own output"
[ "$(wc -l <"$1/tries" | tr -d ' ')" -ge 2 ] && { echo whole >"$1/out"; exit 0; }
echo half >"$1/out"; [ "$2" = hang ] && exec sleep 60
exit 7
IN
$T 10 "the thing" --clear "$D/out" --log "$D/log" -- bash "$D/second.sh" "$D" fail >"$D/o"; ok "fails once: exit" $? 0
ok "fails once: said" "$(cat "$D/o")" "RETRY: the thing failed (exit code 7). Trying it once more."
ok "fails once: file" "$(cat "$D/out")" whole
ok "fails once: both tries in the log file" "$(grep -c 'own output' "$D/log")" 2

rm -f "$D/tries" "$D/out"; S=$SECONDS
$T 3 "the thing" --clear "$D/out" -- bash "$D/second.sh" "$D" hang >"$D/o"; ok "hangs once: exit" $? 0
ok "hangs once: said" "$(grep RETRY "$D/o")" "RETRY: the thing was not done after 3 seconds and was stopped. Trying it once more."
ok "hangs once: not waited for" "$([ $(( SECONDS - S )) -lt 20 ] && echo yes)" yes

echo half >"$D/out"; S=$SECONDS
$T 2 "the thing" --clear "$D/out" -- sleep 60 >"$D/o"; ok "hangs twice: exit" $? 124
ok "hangs twice: said" "$(tail -1 "$D/o")" "STOPPED TRYING: the thing was not done after 2 seconds and was stopped, also the second time."
ok "hangs twice: half file gone" "$([ -e "$D/out" ] || echo gone)" gone
ok "hangs twice: not waited for" "$([ $(( SECONDS - S )) -lt 25 ] && echo yes)" yes

$T 5 "the thing" -- bash -c "exit 9" >"$D/o"; ok "fails twice: exit" $? 9
$T 2 "the thing" --once -- sleep 60 >"$D/o"; ok "once: exit" $? 124
ok "once: no second try" "$(grep -c RETRY "$D/o")" 0
if [ "$BAD" = 0 ]; then echo "TRY TWICE OK $N checks"; else echo "TRY TWICE BAD"; exit 1; fi

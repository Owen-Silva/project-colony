#!/usr/bin/env bash
# Lane econ-levels: why firms fail (tools/econ_fail_probe.gd, the econ gate's town) on this commit and on older ones.
# SEEDS="1 2 3 4" YEARS=3 SHAS="24cfad1b5 30204dad5" (older trees get this commit's probe copied in; empty = this tree
# only) ARGS="--quarters". PATCHES="name=file.patch ..." runs this tree with a patch too (measuring one change alone).
# Judge by FAILSUM (one per seed and tree), PROBE END and no SCRIPT ERROR. Full logs: fail_out/.
# cloudtest --committed --fetch-depth 0 --timeout 60 --setup "<SH recipe>" --artifacts "fail_out/**" -- "bash tools/cloud_econ_fail.sh"
set -eu
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
SEEDS=${SEEDS:-1 2 3 4}
mkdir -p fail_out
OUT=$PWD/fail_out
TREES="head=."
for s in ${SHAS:-}; do
	git worktree add -q "/tmp/t_$s" "$s"
	cp tools/econ_fail_probe.gd "/tmp/t_$s/tools/"
	TREES="$TREES $s=/tmp/t_$s"
done
for p in ${PATCHES:-}; do
	n=${p%%=*}
	git worktree add -q "/tmp/t_$n" HEAD
	git -C "/tmp/t_$n" apply "$PWD/${p#*=}"
	echo "PATCHED $n"
	TREES="$TREES $n=/tmp/t_$n"
done
for t in $TREES; do
	$G --headless --path "${t#*=}" --import >/dev/null 2>&1
done
bad=0
limit=$(nproc)
pids=()
for t in $TREES; do
	for s in $SEEDS; do
		if (( ${#pids[@]} >= limit )); then
			wait "${pids[0]}" || bad=1
			pids=("${pids[@]:1}")
		fi
		$G --headless --path "${t#*=}" -s tools/econ_fail_probe.gd -- --seeds="$s" --years="${YEARS:-3}" ${ARGS:-} >"$OUT/${t%%=*}_s$s.log" 2>&1 &
		pids+=("$!")
	done
done
for pid in "${pids[@]}"; do
	wait "$pid" || bad=1
done
results=0
for t in $TREES; do
	for s in $SEEDS; do
		log="$OUT/${t%%=*}_s$s.log"
		sed "s/^/${t%%=*} /" "$log" | grep -aE "^[^ ]+ (GROW|MKT|KINDS|FAILSUM)|SCRIPT ERROR|Parse Error" | cut -c1-700
		if grep -aq "^FAILSUM seed=$s years=" "$log" && grep -aq '^PROBE END ' "$log" && ! grep -aqE 'SCRIPT ERROR|Parse Error' "$log"; then
			results=1
		else
			echo "Failed or incomplete probe: $log" >&2
			bad=1
		fi
	done
done
(( results && !bad ))

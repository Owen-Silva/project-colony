#!/usr/bin/env bash
# Lane mirror-audit: tools/mirror_audit.gd over WORLDS ("name:every:ticks ..."), then every written save in a process
# of its own. Prints the MIRROR / MIRRORX lines sorted, then "script errors: N". Linux only.
# cloudtest --committed --timeout 60 --setup <godot 4.7.2 here> --artifacts "mirror_out/*.log" -- "bash tools/cloud_mirror.sh"
set -u
G=$(ls ./Godot_v4*linux.x86_64 | head -1)
JOBS=${JOBS:-4}
OUT=mirror_out
mkdir -p $OUT/files
bash tools/godot_import.sh "$G" . $OUT/import.log || { echo "import failed"; tail -20 $OUT/import.log; exit 1; }
WORLDS=${WORLDS:-"small:400:4000 families:1500:12000 families_duo:1500:9000 charter:1500:12000 live:1500:9000 dev:900:3600 dev_duo:900:2700 host:1500:9000 siege:700:7000 air:700:7000 deals:900:9000 letters_xplat:1500:20000 lockstep_xplat:9000:60000 lockstep_xplat_army:600:9000 lockstep_xplat_army_pvp:2500:57000 lockstep_xplat_cit_town:5000:70000 lockstep_xplat_town:3000:24000 lockstep_xplat_transport:3000:40000"}
one() { IFS=: read -r w e n <<<"$1"
	timeout "${LIMIT:-1500}" $2 --headless --path . -s tools/mirror_audit.gd -- --mode=host --world=$w --every=$e --ticks=$n --from=${FROM:-37} --out=mirror_out/files >mirror_out/host_$w.log 2>&1 || echo "MIRROR $w exit $?" >>mirror_out/host_$w.log; }
two() { b=$(basename "$1" .json); timeout 600 $2 --headless --path . -s tools/mirror_audit.gd -- --mode=join --file=$1 >mirror_out/join_$b.log 2>&1 || echo "MIRRORX $b exit $?" >>mirror_out/join_$b.log; }
export -f one two; export LIMIT FROM
printf '%s\n' $WORLDS | xargs -P $JOBS -I{} bash -c 'one {} '"$G"
ls $OUT/files/*.json | xargs -P $JOBS -I{} bash -c 'two {} '"$G"
echo "== hosts"; grep -hE '^MIRROR .*(END|exit|note|FAIL)' $OUT/host_*.log
echo "== parted"; grep -hE '^MIRROR .*PARTED' $OUT/host_*.log | cut -c1-700
echo "== other process"; echo "joined ok: $(grep -hE '^MIRRORX [^ ]+ ok' $OUT/join_*.log | wc -l)"; grep -hE '^MIRRORX .*(PARTED|FAIL|exit)' $OUT/join_*.log | cut -c1-500
echo "== statics (at the load, then at the end; one example each)"
grep -hE '^MIRRORX STATIC' $OUT/join_*.log | awk '{k=$3" "$4; n[k]++; if(n[k]==1) e[k]=$0} END{for(k in n) print n[k], e[k]}' | sort -k3 | cut -c1-260
echo "== vars"; grep -hE '^MIRROR .* VAR' $OUT/host_*.log | sed 's/^MIRROR \([^ ]*\) VAR \(.*\)$/\2 | \1/' | sort | awk -F' \\| ' '{if($1!=k){k=$1; print substr($0,1,330)} else print "    also " $NF " | " $2}'
echo "script errors: $(cat $OUT/host_*.log $OUT/join_*.log | grep -cE 'SCRIPT ERROR|Parse Error')"
grep -hE -A2 'SCRIPT ERROR|Parse Error' $OUT/host_*.log $OUT/join_*.log | sort | uniq -c | sort -rn | head -20

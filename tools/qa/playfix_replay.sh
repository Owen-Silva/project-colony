#!/usr/bin/env bash
# Lane playfix-1222: (1) the soldiers test with the combat.gd from before its fix (it must fail) and with this commit's
# (it passes); (2) the player versus player recordings on this commit, and for each checkpoint that differs whether the
# ONLY difference is the longer clock in Hero.guard (900 down instead of 180 down): with the old clock put back for the
# hash, it equals the recording ("PF OLDCLOCK same").
# cloudtest --committed --timeout 60 --artifacts "xplat_out/**" --setup "<SGL>" -- "bash tools/qa/playfix_replay.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OLD=${OLD:-28206429a503b3c5b81351b6d14ccb2d502c8cde}
$G --headless --path . --import >/dev/null 2>&1
unit() {
	echo "== $1"
	COLONY_TEST_ONLY=test_playfix_1222 timeout 900 $G --headless --path . -s tests/run_tests.gd 2>&1 | grep -E "second (3|10)|passed|script errors|SCRIPT ERROR|FAIL"
}
git fetch -q --depth=1 origin "$OLD" 2>/dev/null
cp sim/army/combat.gd /tmp/combat.gd
git show "$OLD:sim/army/combat.gd" > sim/army/combat.gd || echo "NO OLD FILE"
unit "old combat.gd"
cp /tmp/combat.gd sim/army/combat.gd
unit "this commit"
python3 - <<'P'
p = 'tools/army_pvp_replay.gd'
s = open(p).read()
a = "\t\t\tif rec.has(s.tick):\n"
assert s.count(a) == 1
s = s.replace(a, '''\t\t\tvar pf_g: Array = []
\t\t\ts._flush_hero()
\t\t\tfor pf_q in s.players:
\t\t\t\tpf_g.append(pf_q.hero.guard)
\t\t\t\tvar pf_h = pf_q.hero
\t\t\t\tif pf_h.guard > 0 or pf_h.down > 0:
\t\t\t\t\tprint("PF HERO tick=%d pid=%d hp=%d down=%d guard=%d at=%d,%d" % [s.tick, pf_q.pid, pf_h.hp, pf_h.down, pf_h.guard, pf_h.x, pf_h.y])
\t\t\t\tif pf_h.guard < 1 << 20:
\t\t\t\t\tpf_h.guard = maxi(0, pf_h.guard - 720)
\t\t\tvar pf_hg: int = s.hero_guard
\t\t\tif s.hero_guard < 1 << 20:
\t\t\t\ts.hero_guard = maxi(0, s.hero_guard - 720)
\t\t\tif rec.has(s.tick) and rec[s.tick] != hv:
\t\t\t\tprint("PF OLDCLOCK %s tick=%d" % ["same" if s.state_hash() == rec[s.tick] else "DIFF", s.tick])
\t\t\ts.hero_guard = pf_hg
\t\t\tfor pf_i in pf_g.size():
\t\t\t\ts.players[pf_i].hero.guard = pf_g[pf_i]
''' + a)
open(p, 'w').write(s)
P
XPLAT_GODOT=$G bash tools/cloud_army_pvp_xplat.sh | grep -E "DIFF|RESULT|XPLAT|script errors"
grep -hE "^PF |^SCRIPT ERROR" xplat_out/pvp_linux_on_run1.log | cut -c1-160 | tail -60
echo "REPLAY DONE"

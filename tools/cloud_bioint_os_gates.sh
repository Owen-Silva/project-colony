#!/usr/bin/env bash
# Lane bio-int: the per-OS determinism gates in one job (saves a cloud run per OS): the gen 2 cost + golden digests
# (tools/cloud_biomes_gencost.sh: "BIOGEN digest" lines must match across OSes), then the lockstep cross-platform
# replay of the committed fixtures (tools/cloud_lockstep_xplat.sh: "XPLAT [<name>] runs equal: yes",
# "XPLAT recorder_match ... diff=0", "XPLAT ok"). Both scripts fetch Godot into ../godot_dl themselves (shared here).
# Linux:   cloudtest --committed --timeout 70 --artifacts "xplat_out/**" -- "bash tools/cloud_bioint_os_gates.sh"
# Windows: cloudtest --committed --os windows --timeout 80 --artifacts "xplat_out/**" -- "bash tools/cloud_bioint_os_gates.sh"
# Judge by the BIOGEN digest lines (same on both OSes), "XPLAT ok" and "script errors: 0" from the xplat part.
set -u
echo "BIOINT gates part 1: gencost"
bash tools/cloud_biomes_gencost.sh
echo "BIOINT gates part 2: lockstep xplat"
bash tools/cloud_lockstep_xplat.sh

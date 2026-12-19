#!/usr/bin/env bash
# Lane look-lk8: the art names other lanes call (army and navy code) must survive a look pass. Static text check,
# no Godot. Reads the working tree, or any ref read-only through git show (nothing is checked out).
#   bash tools/look_frozen_names.sh [<ref>]
# Frozen:
#   army_art.gd   const (or static var) CELL PITCH FRAMES SPRITES UNIT_SLOTS VEH_SLOTS VEH_SIZE WALL_KINDS TEAM_COLORS
#   vessel_art.gd static func kinds facings textures hit_of stack_of is_air facing_of smoke_frames smoke_sprite
#                 pose_smoke; const FACINGS = 8; kinds() still lists the model keys V_BARGE V_SHIP V_CARGO_PLANE and
#                 the file its DT preload points at still defines them
# Lines: "FROZEN NAMES SKIP <file> (not on <ref>)" for an absent file, then "FROZEN NAMES OK (<ref>)" or
#        "FROZEN NAMES MISSING <file>:<name> ..." (exit 1).
set -u
REF=${1:-}
cd "$(git rev-parse --show-toplevel)" || exit 2
list() { if [ -n "$REF" ]; then git ls-tree -r --name-only "$REF"; else git ls-files; fi; }
cat_file() { if [ -n "$REF" ]; then git show "$REF:$1" 2>/dev/null; else cat "$1" 2>/dev/null; fi; }
find_one() {   # the tracked file with this base name (game/art/ first)
	list | grep -E "(^|/)$1\$" | sort | awk '/^game\/art\//{print; f=1; exit} {a[NR]=$0} END{if(!f && NR) print a[1]}'
}
miss=""
checked=0
ARMY=$(find_one army_art.gd)
if [ -z "$ARMY" ]; then
	echo "FROZEN NAMES SKIP army_art.gd (not on ${REF:-the working tree})"
else
	src=$(cat_file "$ARMY")
	for n in CELL PITCH FRAMES SPRITES UNIT_SLOTS VEH_SLOTS VEH_SIZE WALL_KINDS TEAM_COLORS; do
		grep -qE "^(const|static var) $n\b" <<<"$src" || miss="$miss $ARMY:$n"
	done
	checked=$((checked + 1))
fi
VESSEL=$(find_one vessel_art.gd)
if [ -z "$VESSEL" ]; then
	echo "FROZEN NAMES SKIP vessel_art.gd (not on ${REF:-the working tree})"
else
	src=$(cat_file "$VESSEL")
	for n in kinds facings textures hit_of stack_of is_air facing_of smoke_frames smoke_sprite pose_smoke; do
		grep -qE "^static func $n\(" <<<"$src" || miss="$miss $VESSEL:$n()"
	done
	grep -qE "^const FACINGS( *: *int *=| *:=| *=) *8\b" <<<"$src" || miss="$miss $VESSEL:FACINGS=8"
	kl=$(awk '/^static func kinds\(/{f=1; next} f && /^(static )?func /{exit} f' <<<"$src")
	dt=$(grep -oE '^const DT *= *preload\("res://[^"]+"\)' <<<"$src" | sed -E 's/.*res:\/\/([^"]+).*/\1/')
	dsrc=$([ -n "$dt" ] && cat_file "$dt")
	for n in V_BARGE V_SHIP V_CARGO_PLANE; do
		grep -qE "\bDT\.$n\b" <<<"$kl" || miss="$miss $VESSEL:kinds()->$n"
		grep -qE "^(const|static var) $n\b" <<<"$dsrc" || miss="$miss ${dt:-DT}:$n"
	done
	checked=$((checked + 1))
fi
if [ -n "$miss" ]; then
	echo "FROZEN NAMES MISSING$miss"
	exit 1
fi
echo "FROZEN NAMES OK (${REF:-working tree}, $checked file(s) checked)"

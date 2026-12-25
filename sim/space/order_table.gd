extends RefCounted
## SPACE: which orders a player can give to a planet his hero is not on. One line per command, nothing guessed: a type
## that is not here is refused from afar (tests/test_space_wire.gd fails on a PLAYER command missing here).
##   TOWN  the town does it: it works on every planet where he has a town, wherever his hero is
##   HERO  his hero does it with his own body, or takes a seat: the hero has to be there
## The world's and the host's own commands are not a player's orders and are not asked about here.

const TOWN := "town"
const HERO := "hero"

const TABLE := {
	"move": HERO, "gather": HERO, "attack": HERO, "pack_deposit": HERO, "pack_withdraw": HERO, "board": HERO,
	"place": TOWN, "cancel": TOWN, "workers": TOWN, "deconstruct": TOWN, "research_set": TOWN, "research_queue": TOWN,
	"set_target": TOWN, "set_restock": TOWN, "set_priority": TOWN, "auto_assign": TOWN, "road": TOWN, "road_remove": TOWN,
	"waypoint": TOWN, "order": TOWN, "trade": TOWN, "set_immigration_policy": TOWN, "goal": TOWN,
	"army_order": TOWN, "army_focus": TOWN, "squad_set": TOWN, "wall": TOWN, "wall_remove": TOWN, "gate_lock": TOWN,
	"recruit": TOWN, "discharge": TOWN, "trap": TOWN, "trap_remove": TOWN, "garrison": TOWN, "ungarrison": TOWN,
	"arms_order": TOWN, "arms_offer": TOWN, "arms_request": TOWN, "arms_deal": TOWN, "retrain": TOWN,
	"wall_upgrade": TOWN, "wall_upgrade_cancel": TOWN, "mine": TOWN,   # mine = soldiers lay a landmine from the armoury
	"letter": TOWN, "letter_read": TOWN, "deal": TOWN, "diplo": TOWN, "pact": TOWN,
	"bridge": TOWN, "bridge_upgrade": TOWN, "line": TOWN, "line_del": TOWN, "vessel": TOWN, "vessel_del": TOWN,
	"ship_order": TOWN, "unload_at": TOWN, "return_to_base": TOWN, "air_order": TOWN, "ship_board": TOWN,
	"upgrade": TOWN, "upgrade_cancel": TOWN, "held_town": TOWN,
	"space_rocket": TOWN, "space_load": TOWN, "space_unload": TOWN, "space_launch": TOWN, "space_land": TOWN, "space_name": TOWN, "space_route": TOWN,
	"orbit_go": TOWN, "orbit_task": TOWN, "orbit_drop": TOWN, "orbit_fire": TOWN, "orbit_lift": TOWN,
}

## TOWN / HERO, "" = not a player's order, or one nobody listed: refused from afar.
static func of(type: String) -> String:
	var s = TABLE.get(type)
	if s != null:
		return s
	return TOWN if type.begins_with("cit_") or type.begins_with("econ_") else ""

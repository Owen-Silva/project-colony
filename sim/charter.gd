extends RefCounted
## Lane charter (DESIGN "Stage 4 scope: Economy", L1b "the charter / Town Hall"): the Town Hall gate in front of the
## stage 4 economy. Pure helpers over the colony; no state of its own (the charter itself is the econ facade's, made
## by Sandbox.charter). The player signs in the Town Hall's building panel (ui/colony_hud.gd), which enqueues the
## existing `econ_charter` command; Sandbox.econ_command asks `refusal()` first, so a command without a finished
## Town Hall is refused. Console /charter, /unlockall and the sandbox "Developed town" skip this gate (cheats).

const Defs = preload("res://sim/defs.gd")

const KIND := "town_hall"
## DESIGN "People run themselves" (Owen 12-05, plan section 8): the charter can be signed any time once the Town Hall
## exists, with a warning under this many people.
const WARN_POP := 60

## The colony's Town Hall (finished or not), or null.
static func hall(c):
	if c == null:
		return null
	for b in c.buildings:
		if String(b.kind) == KIND:
			return b
	return null

## True once a Town Hall stands finished.
static func hall_done(c) -> bool:
	var b = hall(c)
	return b != null and bool(b.done)

static func chartered(c) -> bool:
	return c != null and c.econ != null and c.econ.chartered()

## Lane charter-handover: a self-running citizens world signs like any other (at a finished Town Hall); the handover
## (ECON_CONTRACT 3.1a, CITIZENS_CONTRACT 4.4) turns each family's workplace into its firm and pays the families for
## their goods. This is what the player is told it does (the hall's and Civics' text, the panel).
## Console /charter and the sandbox cheats call Sandbox.charter directly and skip refusal(), as before.
const CITIZENS_NOTE := "Signing the charter turns each family's workplace into its own business and pays the families for their stored goods in money; the economy then takes over rations, the levy and bounties."

static func citizens_world(c) -> bool:
	return c != null and c.get("cit") != null

## lane th-text: the Town Hall's text in a citizens world, in place of Defs' "Sign the town charter here ..." (what
## signing does to the families). Every other kind, and the hall in any other world, keeps its Defs text.
const CITIZENS_DESC := "The seat of the town. One per colony. " + CITIZENS_NOTE

## The description the player sees for `kind` (`base` = its Defs "desc"); `citizens` = a self-running citizens world
## (citizens_world(c), UiApi.on(sim)). The build dock's and E's picker's tooltips show this.
static func desc(kind: String, base: String, citizens: bool) -> String:
	return CITIZENS_DESC if citizens and kind == KIND else base

## lane th-text: the Civics tech's text in a citizens world, in place of Tech's "... where the camp can sign its town
## charter ...". Every other node, and Civics in any other world, keeps its Tech text.
const CIVICS := "civics"
const CIVICS_CITIZENS_DESC := "Plan a Town Hall, the seat of the town. " + CITIZENS_NOTE

## The description the player sees for tech node `id` (`base` = its Tech "desc"); `citizens` as in desc(). The tech
## screen's card tooltips and detail strip show this.
static func tech_desc(id: String, base: String, citizens: bool) -> String:
	return CIVICS_CITIZENS_DESC if citizens and id == CIVICS else base

## "" when an econ_charter command may go ahead now, else the reason the sim shows.
static func refusal(c) -> String:
	if chartered(c):
		return "The town already has a charter."
	if c != null and bool(c.get("sandbox")):
		return ""
	if hall(c) == null:
		return "Build the Town Hall first: the charter is signed there."
	if not hall_done(c):
		return "Finish the Town Hall first: the charter is signed there."
	return ""

## lane charter2: once the charter is signed the Town Hall it was signed in can't be taken down by the player
## (colony.deconstruct asks this; fire, breaking and collapse rules are untouched). Before the charter it is an
## ordinary building. True for that hall.
static func locked_in(c, b) -> bool:
	return b != null and String(b.kind) == KIND and bool(b.done) and chartered(c)

const LOCKED_REASON := "the town charter was signed here"

## The town's currency name and symbol once chartered, else "".
static func currency_name(c) -> String:
	return String(c.econ.currency.name()) if chartered(c) else ""

static func currency_symbol(c) -> String:
	return String(c.econ.currency.symbol()) if chartered(c) else ""

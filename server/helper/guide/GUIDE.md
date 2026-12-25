# Project Colony: game guide

This guide describes how the game works, generated from the game's own data. Times are at 1x speed (the simulation runs 30 ticks per second; 2x and 3x run it faster). Distances are in tiles; "within N tiles" means a square reach (Chebyshev distance) unless stated.

## What the game is

Project Colony is a colony-building game on a planet that wraps east to west (20480 x 10240 tiles, ice at both poles). You play a hero who lands with 5 colonists and a supply crate. The hero walks, gathers by hand, fights night creatures and places buildings; colonists build, work, haul, eat and shelter on their own. The world is generated from a seed and is fully there from the start, including 6 to 10 other civilizations.

The game talks about stages, but there is no stage counter in the game: each layer opens on its own rule.
- Survival, housing and food chains (stages 1-2): available from the start.
- Industry (stage 3): research in a Research hut unlocks the stage 3 buildings and bonuses. Fire and machine wear only start after the first technology is researched.
- Economy (stage 4): the Economy menu opens once the town is chartered: research Civics, build the Town Hall, then sign the charter there (see Economy).
- Trade: the Trade menu opens on first contact with another civilization.
- Army (stage 5): the Army menu is open from the start: build a Barracks, recruit soldiers, order their squads on the map, and build walls, gates, towers, turrets and traps against bandit raids (see Army).

## Difficulty levels

Each world has one difficulty: Peaceful, Chill, Hard (chosen at creation; Chill is the default; the console command /difficulty changes it). What differs, by level:
- Hunger: each missed meal per colonist lowers work speed by Peaceful 8, Chill 15, Hard 25 percent; work speed never drops below Peaceful 60, Chill 40, Hard 20 percent. Hunger never hurts or kills anyone.
- Cold at night: colonists out of the warmth start losing health after Peaceful 20 s, Chill 20 s, Hard 90 s; damage per second Peaceful 0, Chill 2, Hard 3 (Peaceful: cold only slows).
- Hero cold: loses Peaceful 0, Chill 1, Hard 1 hp every Peaceful 1, Chill 2, Hard 1 seconds after 10 s in the cold, never below Peaceful 100, Chill 25, Hard 0 hp from cold alone.
- Death: colonists at 0 hp are downed (they get up again) on Peaceful and Chill; on Hard they die. On Hard, when every colonist is dead and the hero is down, the colony is lost (alone the game is over; in a shared world your people land again a day later).
- Storms come on every difficulty; storm damage per second to anyone not sheltered: Peaceful 0, Chill 0, Hard 2.
- Night creatures (night stalkers) per zone: Peaceful 0, Chill 2, Hard 4; bite damage Peaceful 0, Chill 8, Hard 12; first one appears Peaceful 10 s, Chill 10 s, Hard 100 s after nightfall.
- Lightning fire chance per storm second, in tenths of a percent: Peaceful 0, Chill 5, Hard 10 (after Fire safety: Peaceful 0, Chill 2, Hard 4). Fire spread chance every 30 s: Peaceful 0, Chill 35, Hard 60 percent (after Fire safety: Peaceful 0, Chill 8, Hard 15).
- An unfought fire: on Chill it dies out after 4 min (goods inside the building are lost); on Hard the building burns down after 3 min. Peaceful has no fire.
- Bucket success chance: Peaceful 0, Chill 35, Hard 30 percent.
- Machine wear: 1% per Peaceful 0, Chill 18, Hard 9 running seconds (0 = no wear).
- New settler timer (with a food surplus): Peaceful 10 min, Chill 12 min 30 s, Hard 15 min.
Families, trade, civilizations and the economy are the same on every difficulty.

## Controls and menus

The controls card (More > Controls) shows (the card itself names slot 6 for the world: Economy, or with citizens on Government plus Y for the Economy window):
    MOVE
    WASD/arrows walk  Shift sneak
    Ctrl / double-tap W sprint
    Left click (hold): gather, attack
    Z sleep  P pause  - / = speed
    BUILD
    E pick a building  Q empty hand
    Left: place  Right: drop / open
    F / wheel: off-hand
    Del in Build mode: cancel a site
    MENUS
    1 Build  2 Command mode (V)
    U cut-away (Command mode)
    3 Map (M)  4 People  L Diplomacy
    Tab People, MP: hold = list
    (multiplayer: L Letters)
    5 Tech (R)  6 Economy (G)
    (citizens: 6 / G Government,
    Y the Economy window)
    7 Trade  8 Army  9 More
    T or / console  Esc menu
    F4 ask the helper  F1 hide HUD
    MAP
    N minimap  B waypoint  O owners
    C home  H you
    P on the map: power view
    1-9 squads, right click orders
    Ctrl+wheel or F5 zoom  F2 photo
Left-click places the held building and right-click or Esc drops it, in the main view, on the map, in Build mode and with the Army tools. In the main view, hold and drag to keep placing; in Build mode and on the map a drag moves the view instead (in Build mode a road is dragged to lay a run). In the main view and in Build mode, right-click on a road with the road tool held takes it up.
In the main view the plain mouse wheel swaps the hand and off-hand building; Ctrl+wheel zooms the camera.

The menu bar has 9 fixed slots (keys 1-9 or click). Every slot exists from the start; a locked slot shows what unlocks it and never opens:
- 1 Build: Build mode (also E for the full picker)
- 2 Command mode: also V
- 3 Map: also M
- 4 People: also Tab in single player only
- 5 Tech: also R
- 6 Economy: locked (hint "Research Civics, build the Town Hall, then sign the town charter there") until the town is chartered; key G is the same as 6. With citizens on, slot 6 and G open the Government screen instead, and Y (or the Government screen's "Economy (Y)" button) opens the Economy window
- 7 Trade: locked (hint "Meet another civilization to trade") until you meet another civilization
- 8 Army: the Army screen: Recruit, Squads, Supply, Raids, Relations, Defences and Arms tabs (see Army)
- 9 More: Options, Save, Controls, Ask the helper (F4), Console (T), Overview
More > Overview opens the colony overview. Press 4 in either mode, or Tab in single player only. With citizens off, this opens the colony overview. With citizens on, it opens People, where the "Colony overview" button takes you from the families list to the overview. The overview's footer says "4 or Esc to close" (with citizens on: "4 or Esc to close. 4 again opens People.").
In a sandbox world every slot opens (a slot whose screen does not exist yet says "Arrives in a later update").

Console (T opens it, / opens it with / typed; Enter runs, Esc closes, Up/Down history, Tab completes). These are cheat and debug commands, except /seed and /help. In multiplayer only the host can use the cheats:
- /time set day|night|<tick>
- /weather clear|storm
- /give <resource> <1-9999> (public stockpile)
- /tp <x> <y>
- /spawn <grazer|stalker> [1-20]
- /difficulty peaceful|chill|hard
- /speed <1-3>
- /sandbox on|off
- /instant on|off
- /unlockall
- /charter
- /gift <resource> [1-99999] (families' own stocks; sandbox citizens worlds)
- /law <name> <value>
- /citizens on|off
- /jobs on|off
- /sun on (one way: the real sun from the next dawn)
- /seed
- /help

## Sound and music

- Sound effects are recorded audio (56 sound ids, each with one or more takes); music has 4 tracks.
- More > Options > Sounds: Master (default 100), Music (default 70) and one slider per sound group: Interface (default 70), Hero actions (default 80), Ambience (default 60), Creatures (default 70), Citizens (default 50). Each is 0-100 with its own on/off; 0 mutes it.
- Done alerts: one on/off switch per kind (research, building, milestone, trade); the alert chimes play on the Interface group.

## Build mode, command mode, orders and the map

- Command mode (slot 2 or V): a zoomed-out live view; the hero stands still while the world runs. Pan with WASD/arrows, drag or screen edge; the wheel zooms. Area tools: Z Chop, X Mine, F Gather, K Clear all, C erases areas; drag to mark an area any free worker works on. Once level 6 is researched and the town has its charter, J paints a tower district (Sandbox worlds only for now): outside one, families and companies can take only homes to level 7. Once the town has its charter, the Zones button (no key) paints land for homes, shops, workshops or farms, or clears it: once you paint a kind, new companies of that kind only start on free 3x3 lots inside it, and none start when no lot is free. A kind you never paint can start anywhere. You cannot zone another player's land. Shift+drag selects colonists; right-click an area for its menu (remove, pause, change type, assign selected, priority; Del removes it). V or Esc leaves (Esc first closes an open area menu or drops the armed tool).
- Orders: select colonists (click or Shift+click; in Command mode hold Shift and drag a box, in the main view drag a box from open ground), then right-click: a construction site (they build it), a building (they take a job there if a slot is free), a tree, rock, bush or ripe crop (gather once), or ground (walk there). Right-drag marks a work area (up to 64x64 tiles) for them. Ordered colonists skip their building job until stopped: the Stop button, or Esc in the main view (in Command mode the first Esc only leaves Command mode); night, storms and injuries still come first. Children cannot be ordered. With citizens on, only the works crew can be selected and ordered; clicking anyone else shows their family.
- Map (slot 3 or M): explored land only. A card at the bottom right lists its keys. Wheel zooms, drag pans, C centres on the crate, H on the hero, P shows the power overlay. Left-click places the held building, or with an empty hand opens a building; right-click drops the held building, or with an empty hand makes a waypoint. Waypoints: B makes one at the hero from the main view or the map (up to 200, names up to 32 characters, colours). Army on the map: the Army panel (top right) lists your squads; click a soldier or drag a box to pick squads (Shift adds, Ctrl+A picks all). With squads picked the keys are tools: G move, F attack, E scout an area (they sweep it and reveal the land), B blockade (a manned line across a road that enemies cannot pass), R patrol (click points, right-click starts the loop), H hold, X back home; the same buttons are on the panel. With plane squads picked, the AIR panel (top right) replaces these keys: Go, Strike, Scout, Patrol, Home and Base; picking one shows the planes' range ring (fuel there and back; one way for Base), a left-click on the map sends them, and right-click or Esc cancels.
- Build mode (slot 1): free camera with a building picker; left-click places, right-click or Esc drops the held building, Del or Backspace cancels a site with a refund. E opens the full picker.

## Resources

There are 27 resources: logs, stone, food, planks, wheat, flour, bread, wool, cloth, meat, cut stone, coal, iron ore, iron, parts, saltpeter, steel, oil, fuel, gunpowder, explosive, engine, bricks, concrete, glass, electronics, space alloy.
Edible resources and the meals one unit feeds: food = 1 meal, bread = 3 meals, meat = 2 meals. Everything else is a building material or an input.
Colonists eat in this order: food -> meat -> bread (plain food first, so the foods worth more meals per storage slot keep).
A new colony lands with 5 colonists and a supply crate holding 45 logs, 10 stone, 30 food.

## Buildings

Every entry of the build menu (slot 1 / E), in menu order. Build work is the time one builder needs at full speed; more builders on one site add their work together. Placing a building marks a construction site: colonists carry its materials from storage (up to 5 per trip) and start building only once every material has arrived (while storage has no room, a Storage or Warehouse site also takes logs, stone, coal and iron ore straight from piles on the ground: see Gathering, carrying and storage). Stage 3 entries are listed in the menu from the start but stay locked until their tech is researched (the menu says "Research <tech> first"). Docks, harbours and airports are under Transport by water and air.

### Housing
- **Shelter** (Housing, 2x2 tiles): cost 45 logs; build work 20 s for one builder; 4 beds; wooden (can burn). Sleeps 4 colonists through cold nights and storms.
- **House** (Housing, 2x2 tiles): cost 45 logs, 30 planks; build work 30 s for one builder; 6 beds; wooden (can burn). Homes 6. Free beds and no hunger bring new settlers.
- **Stone house** (Housing, 3x3 tiles): cost 40 planks, 15 cloth, 60 cut stone; build work 50 s for one builder; 12 beds; fireproof. Homes 12 colonists. Needs cut stone and cloth.
- **Town Hall** (Housing, 3x3 tiles): cost 40 logs, 100 planks, 20 cloth, 80 cut stone; build work 60 s for one builder; needs tech Civics; fireproof. The seat of the town. One per colony. Sign the town charter here to start money, taxes and businesses.

### Storage
- **Storage** (Storage, 2x2 tiles): cost 40 logs; build work 20 s for one builder; stores 300 goods; wooden (can burn). Holds 300 more goods. Colonists and the hero drop goods off here.
- **Warehouse** (Storage, 3x3 tiles): cost 40 logs, 80 planks, 40 cut stone; build work 50 s for one builder; stores 800 goods; fireproof. Holds 800 more goods. Needs cut stone.

### Survival
- **Campfire** (Survival, 1x1 tiles): cost 10 logs, 8 stone; build work 10 s for one builder; fireproof. Warmth and light at night. Night creatures stay out of its light.
- **Well** (Survival, 1x1 tiles): cost 2 logs, 8 stone; build work 5 s for one builder; work radius 12 tiles; needs tech Fire safety; fireproof. Colonists fighting a fire nearby put it out much faster.

### Gathering
- **Woodcutter** (Gathering, 2x2 tiles): cost 30 logs; build work 20 s for one builder; 2 workers; work radius 10 tiles; wooden (can burn). Workers chop nearby trees into logs.
- **Quarry** (Gathering, 2x2 tiles): cost 40 logs; build work 25 s for one builder; 2 workers; work radius 12 tiles; wooden (can burn). Workers mine nearby rock and boulders for stone.

### Food
- **Forager** (Food, 2x2 tiles): cost 25 logs; build work 16.7 s for one builder; 2 workers; work radius 12 tiles; wooden (can burn). Workers pick berries from nearby bushes.
- **Farm** (Food, 2x2 tiles): cost 35 logs; build work 20 s for one builder; 2 workers; work radius 3 tiles; wooden (can burn). Workers till, plant and harvest 12 fields. Grows wheat while a mill is staffed and the colony is short of wheat.
- **Ranch** (Food, 3x3 tiles): cost 60 logs, 20 planks; build work 25 s for one builder; 2 workers; work radius 40 tiles; pen holds 12 sheep; wooden (can burn). A sheep pen. Workers bring in wild grazers, shear wool and butcher spare sheep for meat. Sheep breed slowly.
- **Mill** (Food, 2x2 tiles): cost 45 logs, 20 stone, 30 planks; build work 30 s for one builder; 2 workers; wooden (can burn). Grinds wheat into flour.
- **Bakery** (Food, 2x2 tiles): cost 20 stone, 40 planks, 6 cut stone; build work 30 s for one builder; 2 workers; fireproof. Bakes flour into bread: 3 meals a loaf. Needs cut stone.

### Industry
- **Sawmill** (Industry, 2x2 tiles): cost 90 logs, 30 stone; build work 30 s for one builder; 2 workers; wooden (can burn). Saws logs into planks (1 log = 2 planks).
- **Weaver** (Industry, 2x2 tiles): cost 40 logs, 35 planks; build work 25 s for one builder; 2 workers; wooden (can burn). Weaves wool into cloth (2 wool = 1 cloth).
- **Mason** (Industry, 2x2 tiles): cost 40 logs, 30 stone, 20 planks; build work 25 s for one builder; 2 workers; wooden (can burn). Cuts stone into building blocks (2 stone = 1 cut stone).
- **Research hut** (Industry, 2x2 tiles): cost 10 logs, 6 stone, 15 planks; build work 10 s for one builder; 2 workers; no tech needed; wooden (can burn). Workers turn planks into research points. Cloth makes it faster.
- **Mine** (Industry, 2x2 tiles): cost 12 logs, 8 planks; build work 12 s for one builder; 3 workers; must be placed on a deposit; needs tech Mining; wooden (can burn). Place on an iron or coal deposit. Workers dig ore or coal until the deposit runs out.
- **Smelter** (Industry, 2x2 tiles): cost 6 logs, 20 stone, 6 cut stone; build work 14 s for one builder; 2 workers; needs tech Smelting; fireproof. Smelts iron ore with coal into iron.
- **Machine shop** (Industry, 3x3 tiles): cost 20 planks, 10 cut stone, 10 iron; build work 20 s for one builder; 2 workers; uses 6 power; wears with use; needs tech Machining; fireproof. Makes parts from iron. Needs power.
- **Road** (Industry, laid tile by tile): cost 1 stone per tile; needs tech Roads. Paved tiles: everyone walks faster on them. 1 stone a tile (cut stone when out), refunded when removed. Everyone walks at 150% speed on a road.

### Power
- **Coal generator** (Power, 2x2 tiles): cost 15 stone, 6 planks, 8 iron; build work 14 s for one builder; 1 worker; makes 10 power; wears with use; needs tech Power; fireproof. A stoker burns coal for 10 power. Connect it with power poles.
- **Wind turbine** (Power, 1x1 tiles): cost 12 planks, 6 iron; build work 10 s for one builder; makes 4 power; wears with use; needs tech Wind power; fireproof. No fuel needed. Power follows the wind, doubled in storms.
- **Power pole** (Power, 1x1 tiles): cost 2 logs, 1 iron; build work 2 s for one builder; needs tech Power; wooden (can burn). Carries power between poles in range and to nearby generators and machines.

### Transport: bridges
Pick a bridge in the Build panel (the hammer, Transport group; the stock screen's building list leaves bridges out), then drag from dry land on one bank to dry land on the other in a straight row or column; the label says the length and price, or why not (too long, land in the middle, too far from the colony). It is public works: the government orders it, colonists haul the materials and build it from both banks. Walkers cross at road speed. Bridges are a choke point: with PvP on, enemy soldiers can break one; anyone on it steps off to the nearer bank and paths change at once. A broken bridge is rebuilt by placing it again. Right-click a finished bridge (with an empty hand) and press Upgrade in its panel to make it the next kind (the old deck stays open while the new one is built). Walls, traps and mines can't go on a deck.
- **Wooden footbridge**: spans up to 10 tiles of water; cost 3 logs, 2 planks per tile, build work 3 s per tile for one builder, health 40 per tile; no research needed. Planks on posts. People, your hero, foot soldiers and hand carts cross; wagons and vehicles can't.
- **Stone bridge**: spans up to 18 tiles of water; cost 4 stone, 2 cut stone per tile, build work 6 s per tile for one builder, health 150 per tile; needs tech Roads (stage 3 research). Arched stone. Carries carts, wagons and guns as well as people.
- **Steel road bridge**: spans up to 30 tiles of water; cost 2 cut stone, 2 steel per tile, build work 8 s per tile for one builder, health 300 per tile; needs tech Steelmaking (stage 3 research). A steel truss road deck. Everything crosses, trucks and armour too.

The Supply crate is not buildable: Your landing supplies. Holds 250 goods; can't be moved or removed.

## Building levels

- Many buildings can be upgraded in place: homes, Storage, farms, ranches, mines, gatherers, Research huts, Coal generators, Wind turbines and workshops (Sawmill, Mill, Bakery, Weaver, Mason, Smelter, Machine shop, Kiln and so on). Crates, campfires, wells, power poles, roads, the Town Hall and army buildings have no levels. In a Survival world the top is level 5. Levels 6 and 7 are only open in Sandbox worlds. Woodcutter and Quarry stop at 4, Forager and Wind turbine at 3.
- To upgrade: walk up to the building and right-click it, click its level badge (L1, L2...) if that part is folded, and press "Upgrade to level N". One level at a time. You pay the difference to the next level; colonists carry the goods and do the work, and the building keeps running at its old level meanwhile. "Cancel upgrade" gives the goods back. A Storage or Warehouse opens its goods screen first: press "Upgrade..." at the top of it to get to the building panel.
- Who upgrades: you upgrade public buildings only. A family upgrades its own home or workplace ("The owners upgrade it when it pays.") and a company upgrades its own ("The company upgrades it when it pays."). They look at how good the spot is: the land value must reach 30 for level 2, 40 for level 3, 55 for level 4 and 65 for level 5. A home also needs one service nearby for level 4 and two different ones for level 5 (well, school, clinic or Town Hall). The panel shows "Land value N of M" and "Held back:" with the reason.
- Research for levels: level 2 needs none. Level 3 needs Brickmaking (60 points, after Mining; also unlocks the Kiln). Level 4 needs Reinforced concrete (250, after Steelmaking and Cement); a farm also needs Glassmaking. A Wind turbine needs Steelmaking for its level 2 and Electronics (600, after Machining and Glassmaking) for its level 3. Level 5 needs High-rise construction (400, after Reinforced concrete and Glassmaking). Cement and Glassmaking are 150 each, after Brickmaking. All of these except Brickmaking also need the signed town charter.
- Materials for levels: level 2 takes mostly planks and cut stone, level 3 bricks and iron, level 4 concrete, steel and bricks, level 5 concrete, steel and glass. A Wind turbine takes steel, concrete and machine parts for its level 2. The panel lists the exact goods.
- Bricks: a Kiln (2x2 tiles, 10 logs, 30 stone, 10 cut stone, 2 workers) fires 2 stone and 1 coal into 2 bricks. Concrete: a Cement works turns 3 stone and 1 coal into 2 concrete. Glass: a Glassworks turns 2 stone and 1 coal into 1 glass. Those two are 2x2 tiles, cost 20 planks, 5 iron and 20 bricks each, have 2 workers and need power. All three are in the Industry group of the Build panel.
- Room: from level 2 a building needs a 3x3 lot (a Wind turbine stays 1x1). It grows into free land beside it; another building, water or cut-off land in the way gives "no room to grow to 3x3". Leave a free tile or two beside small buildings.
- Beds in a home by level: Shelter 4, House 6 (level 1), Stone house 12 (2), Brick townhouse 24 (3), Apartment block 48 (4), High-rise 100 (5). Goods in a store: Storage 300 (level 1), Warehouse 800 (2), Brick depot 2000 (3), Distribution centre 5000 (4), Automated warehouse 12000 (5).
- Workshops by level 1 to 5: 2, 3, 4, 6 and 8 workers, and 1, 2, 4, 8 and 16 times the output with a full crew, so they need that much more input too. Coal generator power: 10, 25, 60, 150 and 400. Buildings of level 2 and up never burn.
- Bigger levels need more power: workshops 5 more at level 3, 10 at level 4 and 20 at level 5; homes 5 at level 4 and 10 at level 5; a level 5 store 10.
- Why the Upgrade button is grey: the red line "Can't upgrade:" says it. A family or company owns the building, it is still being built, already upgrading or on fire, the research or the charter is missing, there is no room to grow, or it is at its top level.

## Transport by water and air

Ports are stage 3 buildings unlocked by research: Dock (Boatbuilding), Harbour (Seafaring) and Airport (Aviation) (see Tech tree). A line is a standing route between two of your own ports; its vessels carry goods back and forth on their own. Bridges are under Buildings.

### Ports
- **Dock** (2x3 tiles; cost 20 stone, 60 planks, 5 parts; build work 20 s; needs tech Boatbuilding): A landing on a river, lake or sea shore. Barges carry goods and people to other docks. Holds 400 goods waiting to sail. Bases up to 2 vessels; as an outpost it holds 400 goods. Placing: one whole side of it must touch water (else "needs shoreline").
- **Harbour** (4x4 tiles; cost 40 stone, 150 planks, 60 cut stone, 30 iron; build work 40 s; needs tech Seafaring): A deep-water port. Cargo ships carry big loads over the open sea. Also works as a dock for barges. Bases up to 4 vessels; as an outpost it holds 1500 goods. Placing: one whole side must touch water and at least 40 water tiles must lie within 6 tiles of the berth (else "needs open water nearby").
- **Airport** (3x12 tiles; cost 120 cut stone, 20 parts, 80 steel; build work 60 s; needs tech Aviation): Planes fly bread, wool, cloth and parts between your airports. They burn fuel. Bases up to 3 vessels; as an outpost it holds 300 goods. Placing: every tile must be flat open ground: grass, sand, dirt and gravel (else "needs a flat runway").
- Every port also follows the usual building rules, must keep clear of bridges ("too close to a bridge") and needs a walkable land tile beside it ("colonists can't reach it").
- A port with a finished crate, Storage or Warehouse within 16 tiles of its land side is joined to storage: its vessels load from stock and unload into stock. Any other port is an outpost with its own store (the sizes above); goods in it are not colony stock until a vessel takes them to a port joined to storage. Colonists carry a ground pile to an outpost instead of storage when the outpost is within 64 tiles, has room, a line loads that good there, and no storage is reachable or the nearest is more than 3 times as far. A port inside your outpost's claim always counts as an outpost port.
- When a port is removed, the goods in its store go to stock as far as they fit, its lines end, vessels at the far end unload there and are removed, and vessels docked at it or under way are lost.

### Vessels
- **River barge**: carries 120 goods, 12 seats; about 128 tiles a minute; water routes up to 400 tiles, rivers, lakes and coasts only (not the open sea); needs a dock or harbour at both ends; costs 40 planks, 5 parts each.
- **Cargo ship**: carries 400 goods, 40 seats; about 200 tiles a minute; water routes up to 3000 tiles, deep sea included; needs a harbour at both ends; costs 120 planks, 40 iron, 20 cloth each.
- **Cargo plane**: carries 40 goods, 2 seats; about 600 tiles a minute; flies straight, up to 1500 tiles; needs an airport at both ends; costs 40 steel, 15 parts, 2 engine each.
- **Passenger plane**: carries no goods, 12 seats; about 600 tiles a minute; flies straight, up to 1500 tiles; needs an airport at both ends; costs 40 steel, 15 parts, 2 engine, 10 cloth each.
- Planes carry light goods only (bread, wool, cloth and parts). A plane burns 1 fuel per 40 tiles of its flight (rounded up, at least 1), paid from stock at every takeoff in both directions; with no fuel it waits ("No fuel in the town store: a refinery makes it") and tries again every 10 s. Once the town has its charter, barges (1 fuel per 60 tiles) and cargo ships (1 per 30 tiles) burn fuel the same way.
- Loading or unloading takes 2 s per 20 goods (rounded up to whole 20s).

### Lines
- A line joins two of your ports with one vessel kind, a direction (one way either way, or both ways) and the goods it carries (a list, or all goods). Its vessels are paid from stock when it is made, and more can be added later; they are based at the home port (where a one-way line starts; the first port of a two-way line), which bases no more than its berths. A port's panel shows "Lines" (make, see and delete its lines) and "Board" once you have a second port a line can reach; until then it says "Build a second dock to run boats between them." (an airport: "Build a second airport to fly planes between them."). At most 32 lines per player.
- Loading takes from the port's own store first; at a port joined to storage it then takes from stock only the goods the line names, so an all-goods line never empties storage. Unloading at a port joined to storage puts goods into stock; when they don't fit the vessel waits ("Waiting to unload: storage is full"). At an outpost they go into its store ("Destination dock full" when it is full). The vessel tries again every 10 s.
- A docked vessel leaves when the hero is aboard, when it is at the far end of a one-way line (it goes home, loaded or not), when its hold is at least 50% full, when goods have been aboard for 60 s, or, on a two-way line, when it is empty and goods wait at the other end. Otherwise it waits; at a port joined to storage it looks at the stock again every 30 s.
- Routes are checked when the line is made, at every departure and every 20 s while a vessel is under way. A new block (such as a bridge built across the route) turns sailing vessels back to the port they left with their cargo; the line runs again once the block is gone.
- Removing a line: vessels in port unload there and are removed; vessels under way finish the trip, unload, then are removed. Vessel costs are not refunded.
- Why a line is refused or stops (the messages): "A barge needs a dock or harbour at both ends"; "A cargo ship needs a harbour at both ends"; "A plane needs an airport at both ends"; "Pick two different docks"; "That dock belongs to another player"; "Too many lines (limit 32): remove one first"; "No free berth at this dock"; "Planes carry light goods only (bread, wool, cloth, parts)"; "No water between these docks"; "Water route too long for a barge (limit 400): try a harbour or a land route"; "Water route too long for a cargo ship (limit 3000): try a closer harbour or a land route"; "Open sea needs a cargo ship: build a harbour"; "Water too shallow for a cargo ship here: use a barge or another route"; "Route blocked (a bridge crosses the river here)"; "Too far for a cargo plane (limit 1500 tiles): build a closer airport or send it by sea"; "Not enough materials to build the cargo ship".

### Freight crews and freight companies (chartered towns with citizens on)
- Once the town is chartered, each barge, cargo ship and cargo plane on a line needs crew: a barge 1, a cargo ship 3, a cargo plane 2. They are grown-ups with no other job, hired at the vessel's home port each time it tries to leave, and paid a daily wage by the line's owner (the treasury for your lines, the company for a company's). Short of crew a vessel waits at its berth ("Waiting for crew: 1 of 3") and tries again every 10 s; the goods in its hold count as unmet freight at that port. The Businesses page's Freight crew view lists these jobs ("1 of 3 hired"). With citizens off, crews are only a running cost, with no people.
- Families found freight companies: when goods have waited for crew at a port at 3 day closes in a row and the national freight price is at least 115% of the route's cost, the richest family that can pay for a vessel plus 30 days of its crew's wages and has no company at that port yet (else a new family from the town's owners) founds a shipping company or an airline there. It buys a vessel at national prices (goods the town store has are sold to it, the rest come from abroad), needs a free berth at the port, puts the vessel on the port's busiest waiting route, and the News says so ("The <name> family founded <company> at the dock."). At most one founding per port every 10 days and 6 per town. The Freight page shows each company's family.

### Boarding and migrants
- The hero boards at a port within 4 tiles of it, picking the port to go to: any docked vessel of your lines from this port to that one takes him, and it leaves as soon as it has loaded. He steps off at the other end. Refusals: "Walk to the dock first", "No boat at this dock is going there", "Already aboard".
- With a harbour, migrant groups that join the colony come by ship: they land at your first harbour 20 s after they are announced ("n people arrived by ship.") instead of walking in.

### Letters and gifts by barge, ship or plane (multiplayer)
- A letter can go on foot or by vessel. Gift limit per letter and what each needs: on foot 20 (a courier walks about 112 tiles a minute); by barge 40 (needs a dock or harbour at both ends; about 225 tiles a minute); by ship 80 (needs a harbour at both ends; about 300 tiles a minute); by plane 40 (needs an airport at both ends; about 900 tiles a minute).
- If the recipient lacks the port, the letter goes on foot and you are told ("<name> has no harbour, so the letter goes on foot."); with no port of your own: "You have no harbour to send a ship from." A plane gift must be a light good, so only wool and bread can fly.
- A plane letter burns fuel once, at sending: 1 per 40 tiles of its route (rounded up, at least 1), from your free stock; the trip home is free. Short of fuel: "Not enough fuel for the plane: needs n, have m."

## Production chains

Every recipe building, its recipe and the cycle time of one worker at full speed (more workers run more cycles):
- Sawmill: 1 logs -> 2 planks every 6 s per worker.
- Mill: 1 wheat -> 1 flour every 2 s per worker.
- Bakery: 1 flour -> 1 bread every 3 s per worker.
- Weaver: 2 wool -> 1 cloth every 4 s per worker.
- Mason: 2 stone -> 1 cut stone every 4 s per worker.
- Mine: digs 1 ore or coal (from the deposit) every 6 s per worker.
- Smelter: 1 iron ore + 1 coal -> 1 iron every 5 s per worker.
- Machine shop: 2 iron -> 1 parts every 8 s per worker.
- Coal generator: 1 coal -> 45 s of fuel every 2 s per worker.
- Research hut: 2 planks -> research points every 30 s per worker; see Tech tree.

The chains: logs -> planks (Sawmill); stone -> cut stone (Mason); wheat -> flour (Mill) -> bread (Bakery); wool -> cloth (Weaver); iron ore + coal -> iron (Smelter) -> parts (Machine shop); coal -> power (Coal generator, Power pole).
Recipe buildings get their inputs from storage: idle colonists carry them in (each building keeps a small input buffer, 8 by default). A building stops when 12 finished goods wait in it and storage has no room for them. Work speed is also scaled by hunger (see Difficulty), technology bonuses, power and wear; elders work at 70%.

## Food and eating

- Each colonist eats once every 2 min; children eat 50% of an adult's share. The hero never eats.
- Food is taken from storage (goods promised to a hauler excepted); when storage has none, colonists eat from the output baskets of finished food buildings.
- A meal nobody could eat counts as a missed meal (capped at 10 per colonist); every meal eaten clears one. Missed meals slow all work (see Difficulty) and stop population growth, births and migrant interest. They never damage health.
- Forager: workers pick berry bushes within its radius (2 food per bush, 3 s of work); picked bushes regrow after 2 min 30 s.
- Farm: workers till, plant and harvest 12 fields round it. A crop ripens 4 min after planting and gives 2 food, or 3 wheat when the farm grows wheat. A farm grows wheat while a staffed Mill exists and the colony holds less than 30 wheat; otherwise food (decided at each harvest; the in-game description also mentions the bakery, but only the mill is checked).
- Ranch: workers lead wild grazers into the pen while it holds fewer than 4 sheep (they must reach within 2 tiles of one). Each pair of sheep makes a lamb every 4 min (up to the pen size of 12). Each sheep grows a fleece every 2 min (up to 12 waiting); shearing gives 2 wool. At 8 sheep a worker butchers one for 4 meat.
- Hunting: the hero kills a grazer (20 hp, the hero hits for 10) and gets 2 meat in his pack; the meat reaches the colony when he deposits it at a storage building. A struck grazer and every grazer within 8 tiles flee for 4 s, slower than the hero's walk.
- Bread comes from the Bakery (flour from the Mill, wheat from farms).

## Gathering, carrying and storage

- What a tile gives: forest gives 3 logs and becomes stump (worker: 4 s); rock gives 2 stone and becomes gravel (worker: 5 s); boulder gives 3 stone and becomes grass (worker: 5 s); berry bush gives 2 food and becomes picked bush (worker: 3 s).
- Stumps regrow into trees after 10 min and picked bushes after 2 min 30 s; rock, boulders and gravel never come back. Placing a building clears the trees and bushes under it without giving anything.
- The hero gathers by holding left click on a tile within 5 tiles (2.5 s by hand). Logs, stone, coal and iron ore land on the ground first (a felled tree is a trunk that is cut into logs, then picked up); berries go straight into the pack.
- The hero's pack holds 40 items; a full pack stops hand gathering. He deposits or takes goods at a finished crate, Storage or Warehouse within 8 tiles. Knock-outs do not empty the pack. Heavy loads slow the hero.
- Gathering buildings (Woodcutter, Quarry, Forager) need at least 8 reachable tiles of their resource within their radius to be placed; when nothing is left in range they say they have run out.
- Colonists carry up to 5 units per trip. Woodcutter, Quarry and Mine workers leave their output on the ground and carry it in themselves once 12 units lie there; idle colonists also pick up piles within 64 tiles of the crate. One tile holds 15 units; extra spills onto the next free tile. Loads slow carriers by 1% per weight unit, at most 40% (weights: logs 3, stone 3, planks 2, cut stone 3, coal 2, iron ore 4, iron 4, parts 2, saltpeter 1, steel 1, oil 1, fuel 1, gunpowder 1, explosive 1, engine 1, bricks 3, concrete 3, glass 2, electronics 1, space alloy 2; other goods weigh nothing). The Hand carts tech lets a hauler take 300% of the normal load off the ground and feel only 35% of its weight.
- Idle colonists fight fires first and see to the army's supplies, then pick work in this order: supply construction sites, build supplied sites, deliver repair parts and serve high-priority buildings, high-priority work areas, then normal work areas or hauling, whichever is nearer (hauling: empty building outputs, food first, pick up ground piles, feed staffed production buildings, the remaining automation inputs), then low-priority work areas; otherwise they wander near the crate.
- Storage is one colony-wide pool: the crate (250), each Storage (300) and each Warehouse (800; +50% with Big storage); level 3 and up hold more (see Building levels). There are no per-building contents or priorities; goods go to the nearest storage building (before the town charter, a family's goods may go to its own or rented store instead: see Family storage and storage rent).
- Food room: storage keeps space for food that other goods may not fill: the larger of 20 slots and 10 per colonist, at most half the capacity. It applies to hauling, hero deposits and trade.
- When storage is full a red banner says "STORAGE FULL (n/cap): gathering and production have stopped. Build more storage." (n/cap = goods stored / capacity), with a Place storage button that puts a Storage in hand to place. Buildings stop once 12 goods wait in them. Because the last spaces are kept for food, other goods can stop before the store is full: the banner then reads "STORAGE FULL (n/cap, the last k kept for food): gathering and production of everything but food have stopped. Build more storage." and food still comes in. Deposit all is refused the same way.
- With no room in storage, piles of logs, stone, coal and iron ore still move when a Storage or Warehouse construction site needs them: colonists carry them straight to that site, so storage can be built even when nothing fits in stock. Other piles wait on the ground until there is room. Goods a colonist already holds go into storage as far as room allows; the rest go to a construction site or a staffed workshop that needs them; else logs, stone, coal and iron ore are set down on the ground and other goods stay in hand until there is room. A cargo vessel unloading at a port joined to storage waits too ("Waiting to unload: storage is full").
- Building rules: every tile of a building must be within 64 tiles of the crate, on passable ground, not on another civilization's land, and reachable on foot. The hero can place and open buildings within 8 tiles and break tiles or take buildings down within 5. Holding left click on your own building for 1.6 s takes it down and refunds 100% of its cost at the level it stands at, plus its stored goods (what fits in storage); a construction site is cancelled with a full refund of what was delivered. The crate cannot be removed. A building colonists cannot walk to is skipped and retried every 60 s.
- Up to 3 colonists build one site together, 6 on work to level 4 or higher. Housing with colonists sheltering in it cannot be taken down until they leave.
- When the town has no food left, or no logs, stone or planks while building sites wait for them, one line on the screen says so and what to do about it.

## Day, night, cold and shelter

- A day lasts 10 min: 7 min of daylight, then 3 min of night. A new game starts 60 s after sunrise, so the first night falls 6 min after landing.
- Dusk call: from 15 s before nightfall until sunrise, every colonist drops work and goes to shelter, so no work gets done at night. The same call runs from 10 s before a storm until it ends.
- Where they go: the housing they claimed, else the nearest home with a free bed (Shelter 4, House 6, Stone house 12 beds, more at higher levels); if none is free, the nearest campfire; with no campfire, the nearest storage building, where they are cold and exposed. Beds are claimed afresh each night. Someone who cannot reach a refuge huddles where they stand.
- Warm means inside housing, or within 5 tiles of a finished campfire. Cold only happens at night. A cold colonist moves at 70% speed; after the grace time cold starts to hurt (see Difficulty). Warmth or daylight lets the cold wear off.
- The hero cannot go inside; he is warm within 2 tiles of a housing building or 5 tiles of a campfire, and moves at 85% when cold.
- Health: colonists have 100 hp and heal 3 hp/s inside housing, 1 hp/s when warm elsewhere or by day (not in a second they took damage). A downed colonist crawls to housing at 40% speed and gets up at 60 hp.
- The hero has 100 hp and regenerates 1 hp every 0.5 s after 5 s without damage while not cold. At 0 hp he is knocked out for 5 s and respawns at full health beside a campfire, else housing, else the crate, safe from damage for 6 s; night stalkers near him walk away and leave him alone for 30 s, unless he hits one. A "Last knocked out" waypoint marks the spot (Options, Waypoint row; on by default).
- Warning: "Night falls in a minute" shows 60 s before the dusk call when there are more colonists than beds and no campfire.
- The real sun is an extra, off in a new world. The host turns it on for good with /sun on, and it can't be undone; it starts at the next dawn. Then every place has its own time of day, later the further east, so players far apart see different clocks. The clock shows the time where your hero stands, bare /time says it too, the map (M) shows the night moving across the world, and a colony sleeps and works by the time at its home.

## Storms, fire and wells

- The first storm never comes before 12 min 30 s; after a storm ends the next comes 10 min to 25 min later; a storm lasts 45 s to 90 s. The HUD warns 30 s ahead.
- In a storm everyone moves at 70%, colonists shelter, and on Hard anyone not inside housing loses health (a campfire does not protect). Wind turbines make double power.
- Live weather is an extra too, off in a new world. The host turns it on for good with /weather on, and it can't be undone; it starts within 4 min. Then storms no longer cover the whole world: rain, snow, fog, gales, heat and sand drift over the land on the wind, and the seasons turn every 3 days. The weather chip under the clock says what is here or what comes next, from which side and in how long (up to 90 s ahead); hover it for what it does to you. The map (M) shows all weather.
- With live weather only the heaviest rain, snow, gale or sand counts as a storm; colonists shelter from it, and it hurts outside, on Hard only. Rain and snow slow everyone (92%, 85% or 70% speed by strength). When heat lies over a colony as a new day starts, that is a drought: crops grow slower on Chill and Hard until the heat has moved on, and the overview says so.
- With live weather on, the host's /weather takes rain, storm, snow, fog, gale, heat, clear and seconds: /weather snow 60 puts snow where the hero stands for a minute.
- Fire and machine wear start only on Chill and Hard and only after the first technology has been researched. Lightning in a storm can set one finished wooden building alight.
- Fireproof: the Supply crate, Stone house, Warehouse, Campfire, Bakery, Smelter, Machine shop, Coal generator, Wind turbine, Well, Town Hall, University, Smithy, Saltpeter works, Powder mill, Arsenal, Steel mill, Oil pump, Refinery, Engine works, Arms factory, Vehicle factory, Vehicle depot. Wooden (can burn): Shelter, House, Storage, Woodcutter, Quarry, Forager, Farm, Ranch, Sawmill, Mill, Weaver, Mason, Research hut, Mine, Power pole, School, Clinic, Nitre bed. From level 2 up a building never burns. Fires never start on walls and gates, not even wooden ones.
- A fire may jump every 30 s to one wooden building at most 1 tile away. Up to 4 colonists (idle ones and workers) fight each fire with buckets: each bucket takes 3 s and puts it out with the chance listed under Difficulty, +40 points with a finished Well within 12 tiles. Colonists sheltering from a storm do not fight fires until it ends.
- After the Fire safety research (firebreaks and lightning rods): a fire jumps less often (chances under Difficulty), a building that caught fire from a neighbour never passes it on, so a fire stays at the building it started in and the ones touching it, and lightning strikes less often and never while a fire is burning.
- Losses: a fire that dies out on its own (Chill) destroys the goods inside the building; a building that burns down (Hard) is gone with its goods, no refund, its workers freed and any penned sheep released. The colony's storage pool is never touched by fire.

## Night creatures and grazers

- Night stalkers (40 hp) appear only at night and never on Peaceful. They spawn around the hero and, when he is more than 48 tiles from the crate, around the colony too; never within 16 tiles of the crate or in campfire light. A spawn is tried every 3 s.
- They never step into campfire light (6 tiles round a finished campfire) and drop a target who reaches it. They hunt the nearest hero or colonist within 18 tiles who is outside housing, not downed and not in light; they move at 3.5 tiles/s (the hero walks at 7.5) and bite every 1.5 s.
- The hero hits for 10 every 0.4 s within 1.5 tiles; each hit knocks a stalker back. Killing one gives nothing, and another may spawn. At dawn they run off and are gone within 6 s. Sneaking does not hide the hero.
- Grazers (20 hp) live in herds of 2-4 on grass, at most 16 in the world. A herd respawns near the crate when fewer than 2 are near it, and near the hero when he is far from the crate. Ranches capture them; the hero hunts them (see Food). Creatures more than 72 tiles from both the hero and the crate are removed.

## Population, families and migrants

- New settlers: while the colony has more beds (in finished housing) than people, nobody has a missed meal and the population is below 200, growth points build up. With citizens on there must also be a free bed in public housing: spare beds in a family's home are only for that family. With at least 10 stored meals per colonist a settler arrives after Peaceful 10 min, Chill 12 min 30 s, Hard 15 min; with less, it takes 1.6 times as long. Settlers appear at the crate.
- Stored meals count food, meat and bread in storage (by meal value), not goods in building baskets.
- Ages: everyone is a child, an adult or an elder. A game year is 12 game days (2 h at 1x). Children become working adults at 24 game days (4 h at 1x), adults become elders at 84 game days (14 h at 1x), and nobody lives past 144 game days (24 h at 1x). From the elder age on, the chance of dying of old age rises every day (0.25% per day for each day past it).
- Children cannot work, haul, build or take orders, play within 3 tiles of home and eat 50% of an adult's food. Elders work at 70% and walk at 75% of an adult's speed and have no children. Landing colonists arrive as adults of mixed ages.
- Births: two adults sharing a finished home can have a child when nobody is hungry, the colony (with births on the way) has fewer people than beds, and storage holds at least 10 meals per person. The daily chance is 4.2% per eligible adult, scaled by wellbeing (half at 10 meals per head, full at 20; halved for a parent below half health or cold). A pregnancy lasts 1 game day (10 min at 1x).
- Migrants come from other civilizations within 2600 tiles: refugees from civilizations in trouble (famine, crash, crowding, unrest, collapse), and groups of 3-8 young adults from healthy ones while your pull is above 50. They walk in from 28 tiles out.
- Pull (0-100, recomputed daily; the Families card shows it as "People want to move here: <word>": very low under 20, low under 40, moderate under 60, high under 80, very high from 80): free beds up to 30 points, stored food up to 30 (0 while anyone is hungry), open jobs up to 25, safety up to 15 (5 less for each death other than old age and 10 less for each raid or broken wall in the last 2 game days (20 min at 1x)). Anyone hungry divides the pull by 4.
- Immigration policy (Families card in Colony overview, 4 in either mode or Tab in single player only, with citizens on choose "Colony overview" in People or use Government's Laws tab): open (free beds plus 3 sleeping rough), limited (free beds only, at most 4 people a day) or closed (pull 0, nobody accepted). Adults are accepted first, then children, then elders.

## Citizens worlds: families, the government, crews and laws

- New survival worlds have a "Self-running citizens" On/Off switch on the new-world screen (on by default; not shown for sandbox worlds; the console's /citizens on|off sets the same saved setting). With citizens on, the colonists live in families who choose their own work; the player is the government.
- With citizens on, menu slot 6 is Government (key G); its tabs are: Laws, Works crew, Priorities, Petitions, Bounties, Stockpile, Economy. Its Economy tab, its title row's "Economy (Y)" button and the Y key open the Economy window after the town charter (before it, Y says what unlocks it). With citizens off, slot 6 is Economy as described under Controls.
- Landing laws: a new single-player citizens world shows a "Landing laws" card once, with three choices: Common camp (rations: everyone eats public food first; levy 40%; shelter grant on); Balanced (rations: public food if a family runs out; levy 15%; shelter grant on); Free families (rations: no public food; levy 5%; shelter grant off). Esc or closing keeps Balanced, which is the default. The same three are the Quick set row of the Laws tab.

Public and private:
- Everything the player places is public (the government's): the works crew build and work there. Families build their own private buildings; the government cannot use them or move their workers.
- Marks are always shown on buildings: public = a slate standard with a brass crossbar and border; private = the family's swallowtail pennant with its number. In Command mode (V) every footprint is framed: public = a solid brass frame, private = a dashed frame in the family's colour.

Crews (who works where):
- Works crew: Government > Works crew. A new citizens world already has 3 places, filled by volunteers. If the crew has been fired, "Hire a works crew of 3" starts it again. Places sets how many crew places you want; the town may add more when it can pay them (- / + / +5, at most 50; Fire all, clicked twice to confirm, ends it) and Pay sets the meals a day each crew member is paid (default 5), paid at sunrise from the public stock. After the town charter, with wage jobs on, the crew is paid money instead. Adults volunteer when the pay is worth more to their family than their best other work. The works crew build and run public works and take orders in Command mode.
- A public building's panel (citizens on) shows "Who works here": one row per person working there, each with a Move button. "Add crew" sends the nearest free works crew member (one you have not placed and given no order). If none is free, an idle grown-up joins the crew and goes; after the town charter one more is hired. If nobody can, or the building is full, the button greys out and says why.
- Move opens a picker with three groups: Public jobs, Public sites to build and Work areas. The person goes where it says and stays there (shown as "kept here").
- A private building's panel says "Private - run by Family N. The government can't set its work." and lists the family's own workers, with no Add crew or Move and no Automation panel: the government cannot move them or set its rules. A family's building site says which family is building it, and, before the town charter, what that family is saving up for when it has run out of a material.
- With citizens off there are no crews: a building's panel has the Workers - / + row instead, which assigns idle colonists up to the building's worker cap.

Laws (Government > Laws):
- Rations (public food for families who run out): Off: no public food; Hungry only: public food if a family runs out; Equal shares: everyone eats public food first.
- Shelter grant (public logs for a family's first shelter): Off: no help with shelters; On: public help with each first shelter.
- Work day (how hard everyone works): Short: 85% work output, families like it more (approval +5); Normal: 100% work output; Long: 115% work output, families like it less (approval -10).
- Night work (work in campfire light): Home at dusk: everyone stops work and shelters at nightfall; By the fires: workplaces near a campfire keep working at night; out of the light it is cold.
- Default laws: rations Hungry only, levy 15%, shelter grant On, work day Normal, night work Home at dusk.
- Night work "By the fires": at dusk a worker keeps working through the night when their workplace is a finished building within 5 tiles of a finished campfire. Never in a storm or its warning, and never children, downed colonists or anyone already sheltering. Anyone who walks out of the light meets the night cold.
- Levy: the share of what families deposit that goes to the public stock, 0% to 50% in steps of 5%. Above 30% it lowers approval (1 point of the approval target per 1% over); below 10% it raises the target by 5.
- Immigration on the Laws tab: Open / Limited / Closed (the same policy as described under Population).
- Approval (0-100, each family starts at 60) drifts toward a target: base 70; -25 while the family is hungry, -10 while it lives on rations; the levy and work day effects above; +10 when its shelter need is fully met; -5 while it has an open petition that has not been granted.

Petitions (Government > Petitions): a family asks for a public work only the government can provide. One open petition per family.
- Grant: the public work is ordered now (a building site, or the crew digs the stumps round the home) and approval rises by 5. If the need is not met within 2 game days, approval falls by 15 and the petition reopens.
- Any petition whose need is met gives +10 approval.
- Decline: approval falls by 10 and that family makes no new petition for 3 days.

Bounties (Government > Bounties): the player posts "N units of a good, R meals per 10 delivered".
- Goods: Food, Logs, Stone. N is 10 to 500 in steps of 10; R is 1 to 50. At most 3 bounties are open at once.
- Deliveries go to the public stock and are paid from public food to the delivering family as they arrive. Families decide whether to work a bounty; when a bounty closes (filled or cancelled) its takers choose again.

Priorities (Government > Priorities):
- "Public works waiting" lists public sites still to build ("not started" or "N% built"); the works crew and the hero build them.
- "Haul priority" sets Low / Normal / High per public building that makes or takes goods; haulers serve high-priority public buildings first. Locked until Work orders is researched.
- Government > Stockpile shows public, family and total amounts of each good and the last market day's shortages.

## Wage jobs, skills, schools and houses (only in worlds with "Wage jobs" on)

- Everything in this section exists ONLY in a citizens world whose "Wage jobs" setting is on. The new-world screen has a "Wage jobs" On/Off switch (default Off; it needs self-running citizens, so it greys out while citizens are off; the console's /jobs on|off sets the same saved setting). It applies to new worlds and to loading a saved citizens world: with it On, a loaded citizens world that never had jobs and has not signed its town charter switches them on (skills are seeded from the work people were doing). With Wage jobs off none of this is in the game: no skills, no hiring, no schools, no house market.
- With wage jobs on, families still choose their own work, but adults can also take a paid job at another family's business, everyone has skills that grow with work, some jobs need a qualification, and towns can build schools, a university and a clinic.

Skills:
- Every person has 6 skills, 0 to 100 each: Farming (farm, ranch, mill, bakery); Gathering (forager, woodcutter, quarry, mine, oil pump); Building (no building); Crafting (sawmill, weaver, mason, smelter, machine shop, smithy, arsenal, arms factory, vehicle factory, saltpeter works, powder mill, steel mill, refinery, engine works, electronics plant, alloy foundry, kiln, cement works, glassworks); Learning (research hut, school, university); Healing (clinic). The building's kind decides which skill its work uses and trains.
- Levels are named Novice 0-24, Trained 25-49, Skilled 50-74 and Expert 75-100.
- A worker's output is 80% + half their skill level in that job (80% at 0, 130% at 100). Skills grow by working: about 6 levels per day of work at level 0 (a day of work = 3150 ticks with hands on the job, about what a full-time worker puts in over one game day; walking, hauling and meals do not count), slower the higher the level. Working beside an Expert at the same building speeds learning by 25%; studying grows Learning 150% as fast.
- An unused skill rusts: after 6 days unused it drops 1 level every 2 days, but a skill that ever reached 50 never falls below 25.
- Starting skills: each person at the landing (and each newcomer) gets 1-2 skills at 20-40 and the rest at 0-10. Landing adults with the School certificate: Peaceful 3, Chill 2, Hard 1.

Qualifications (who may work where):
- Most jobs are open to anyone. These need a skill level and/or a credential: Mine: Gathering 40 or School; Smelter: Crafting 40 or School; Machine shop: Crafting 40 or School; Research hut: School; Smithy: Crafting 30 or School; Arsenal: Crafting 30 or School; Arms factory: Crafting 50 and School; Vehicle factory: Crafting 50 and School. "Or" means either one is enough; "and" means both. The same rule applies to family hands and hires, at public and private buildings alike.
- Exception: anyone you post to a School, University or Clinic counts; no skill or certificate is needed there. How many staff work there sets the seats and the clinic's care, whoever they are.
- Credentials: the School certificate (from a school) and three university degrees: Medicine, Science, Engineering. A new world starts with nobody holding a degree; a staffed university is the only way to earn one. A research hut needs a worker with the School certificate, so it stays empty until someone has one.
- An Arms factory or Vehicle factory needs one hand with the Engineering degree; without one it runs at 60%. An engineer on staff also adds 10 to the quality of what it makes (quality is the staff's skill level; arms of quality 75+ are the best grade, 50+ the middle one).
- Move refuses a worker who does not qualify, with a message such as "Mine needs Gathering 40 or School credentials." Add crew picks someone who qualifies first, but takes any free hand if nobody does.

Openings, hiring and wages:
- A family that owns a finished business posts an opening (one at a time per building) when a hired hand pays: the next hand's work is worth at least the wage plus 20%, and it holds 2 days of all its hires' wages in food. A family owns at most 2 businesses.
- Openings are posted at the town's going wage for that skill, in meals a day. The going wage starts at 5 (the works crew's default pay) and moves a quarter of the way toward each new hire's wage.
- Adults of other families apply to the best of the first 4 openings they qualify for, when it beats their current work by 30% (a jobless adult, or one on notice or unpaid, needs no margin). A hire stays at least 2 days before switching.
- The best applicant wins: 4 points per skill level, plus 1 per day at that skill (up to 20), plus 30 for holding the credential the job asks for; ties go to the lower id. A Skilled hand is paid 15% over the posted wage, an Expert hand 30% over.
- Pay day is sunrise: the employer pays the wage in meals from its own food. What the hire makes goes to the owning family, as for family work.

Quitting, no-shows and firing:
- 2 sunrises in a row not paid in full: the worker quits.
- 2 no-shows in a row (a day without working at the post): fired. Sick or hurt days are excused, up to 3.
- A hand whose work is worth less than the lowest wage for 2 days is laid off with 1 day's notice.
- After a 2-day probation, the worst hand can be replaced by an applicant who scores 80 points better.
- A business lets at most one person go every 2 days. A worker who loses a job is free again and their family chooses their next work.

Schools, university and clinic (public buildings, listed in the build menu only with wage jobs on):
- **School** (2x2 tiles): cost 20 logs, 10 stone, 20 planks; build work 30 s for one builder; 2 workers; needs tech writing; wooden (can burn). Teachers (Learning 40+, schooled) teach 8 children or 4 adults each. Graduates earn a school certificate.
- **University** (3x3 tiles): cost 30 stone, 30 planks, 20 cut stone; build work 60 s for one builder; 3 workers; needs tech higher_learning; fireproof. Lecturers (Learning 60+, a degree) teach 4 students each: Medicine, Science or Engineering degrees.
- **Clinic** (2x2 tiles): cost 10 logs, 10 stone, 20 planks; build work 30 s for one builder; 2 workers; needs tech medicine; wooden (can burn). Nurses (Healing 25+, schooled) heal the hurt faster and save some from dying. A doctor doubles it.
- School: each teacher takes 8 children or 4 adults. Children attend from 8 game days old when a school has a free seat (a seated child walks to the school and sits there through the working day); 8 days of attendance earn the School certificate. An adult earns it in 2 days of full-time study. A day of attendance = sitting at the school through one full working day, so a full-time pupil earns about one a game day.
- Graduating from school: every skill +10, and Learning +20 more.
- University: each lecturer takes 4 students. 4 days of study earn a degree (Medicine, Science, Engineering, by the student's best skill); the degree's skill rises +15.
- Families decide who studies (works crew members do not go to study): at most one adult of a family at a time, when the better wage it leads to (weighed over 20 days, 150% for a member with no job; a degree's job counted at the going wage +20%) is worth the days off work. Students are counted as "at school", not working.
- Clinic: its workers are nurses. A staffed clinic makes the hurt heal 20 more hp a day and saves 25% of deaths that are not old age (they go down instead). A doctor (a worker with the Medicine degree) doubles both. No nurse at work = no effect.
- Two school payments (study grant and skilled post bonus) are yours to set after the town charter, when wage jobs are on: Government (6), Laws, the - and + buttons, 0 to 10 public meals a day. A hired Education minister sets them for you; a press overrules the minister on that one, and Hand back gives it back.

Houses for sale and for rent:
- Families build houses to sell or let, not just to live in. A family may hold at most 3 spare houses (any house that is not its own home). A business that builds them is a housebuilder (it needs a member at Building 5 or more); it builds no new one while 2 stand empty on the market.
- Price = materials + labour (builders paid at the going Building wage) + 20%. Daily rent = price / 30. Prices and rent are paid in goods (food first, keeping the family's own food, then other goods), never coins.
- A family short of room buys a house when it holds the price and not the goods to build its own, or rents one when it holds 3 days' rent; a renter may buy the house it rents when the owner lists it for sale. An owner rich enough to hold the house's price waits for rent; a poorer one sells.
- A paying tenant cannot be evicted. A tenant who misses 2 days' rent gets a day's notice, then leaves. The owner family sets prices and listings; the government (the player) cannot.

Family storage and storage rent (before the town charter):
- A family's goods are kept, in this order, in its home pantry (a finished Shelter holds 10, a House 20, a Stone house 30), its own Storage or Warehouse buildings, then room it rents; the rest sit in the public stockpile, still its own. This is bookkeeping: goods are not moved between buildings for it. Haulers carrying a family's goods take them to that family's own or rented store when it is at most 16 tiles further than the nearest storage building.
- A family builds its own Storage when 150 or more of its goods have no room, it is fed, it holds the cost, no cheaper rented room in reach would hold them, and no other family is already building one.
- An owner family lists its store for rent once 20 or more of its room is free and takes the listing down under 10. A family with 20 or more goods without room rents the cheapest listed room within 40 tiles of home (not its own), in steps of 10, when it holds 3 days' rent; at most 3 leases per family. A lease shrinks once 30 of it stands unused.
- Rent is paid daily in goods (food first, keeping the family's own food), never coins. A new store's daily rent = its build price spread over its room and 30 days. A listed store at least 80% full raises its rent 10% a day; one listed with no renter for 3 days cuts it 10%; rent stays between half and 3 times that default. A renter who misses 2 days' rent gets a day's notice, then the lease ends and its goods go to the public stockpile, still its own.
- The player: a finished public Storage or Warehouse's panel has "Rent out spare space" (wage jobs on, before the charter); families rent its free room by the day and the rent goes to the public stockpile. "Stop renting out spare space" takes no new renters; running leases stay. A listed store with room free hangs a For rent sign. A family's store can only be listed by its owner. The People screen and the Families card show a storage rent line.
- Once the town charter is signed every good is the town's: leases end, listings come down and nothing more is rented out.

Where the player sees it (wage jobs on):
- A building's panel shows a badge under its title: "Private: owned by Family N / Government can't use it", "Public: open to every family" (school, university, clinic) or "Public: government-run". Its staff rows show each worker's skill in that job and level name, a hire's wage and "on notice"; an opening shows "1 opening: N meals/day" and what it needs ("Needs ...", or "No training needed" when it asks no skill level or credential). Schools, the university and the clinic list teachers, pupils and seats; a market house lists its owner, tenant, price and rent.
- The player cannot take down or cancel a living family's building: its panel has no remove hint and no Cancel, and trying says "A family owns that: the government can't remove it". Public buildings, a gone family's building and every building with wage jobs off can be removed as before.
- The HUD's people chip replaces the idle count: "N people: W working, S at school, L looking for work, H home/kids" (the chip separates them with dots). The People screen sums up hires, openings, who has School or a degree, houses for sale and for rent, and the going wage per skill. A family card's Work row lists each member's job, wage, best skill and credentials (a pupil shows the Learning skill they are studying, e.g. "at the school: day 3 of 8, Learning 21 Novice"), and its Home row says whether it owns or rents. The Overview's People card shows the same groups (Working, At school, Looking for work, Home/kids) in place of Idle and Resting.

## Tech tree (stage 3 research)

Research points come from the Research hut: each cycle takes 30 s and uses 2 planks; with 1 cloth added it yields 5 points, without cloth 3 points. Points go to the current project. Pick a project (or a queue of projects) in the Tech screen (slot 5 / R); queuing a project also queues its missing prerequisites first. Points banked on a project are kept when you switch away. Points made while no project is set are lost, and overflow past the last queued project is lost too. Once every card is researched the Tech screen says "Research complete: every card is done." and its Stop and Clear queue buttons are gone.

- **Mining** (20 points; needs nothing; unlocks Mine): Dig iron ore and coal from deposits with mines.
- **Fire safety** (25 points; needs nothing; unlocks Well): Firebreaks and lightning rods: a fire rarely spreads past the building it started in, and lightning strikes less often. Wells help colonists put out fires nearby.
- **Surveying** (15 points; needs nothing): Shows tile coordinates (yours and the cursor's) on the HUD and map; type X / Y into waypoints.
- **Work orders** (30 points; needs nothing): Set production targets and priorities for buildings.
- **Hand carts** (20 points; needs nothing): Haulers push hand carts and carry three times as much from the ground.
- **Smelting** (40 points; needs Mining; unlocks Smelter): Smelt iron ore with coal into iron.
- **Better tools** (40 points; needs Mining): Gathering is 25% faster.
- **Roads** (40 points; needs Mining): Build roads that everyone walks faster on.
- **Power** (60 points; needs Smelting; unlocks Coal generator, Power pole): Burn coal for power and carry it with poles.
- **Logistics** (50 points; needs Work orders): Haulers restock buildings. Unlocks a switch that gives free workers a job.
- **Civics** (100 points; needs Logistics; unlocks Town Hall): Plan a Town Hall, where the camp can sign its town charter: money, taxes, wages and businesses.
- **Machining** (80 points; needs Power; unlocks Machine shop): Machine shops turn iron into parts.
- **Wind power** (70 points; needs Power; unlocks Wind turbine): Wind turbines make power without fuel. It follows the wind.
- **Deep mining** (60 points; needs Better tools, Smelting): Mines dig 25% faster.
- **Blast furnace** (70 points; needs Smelting): Smelters work 25% faster.
- **Long wires** (50 points; needs Power): Power poles reach 50% farther.
- **Maintenance** (60 points; needs Machining): Machines wear out half as fast.
- **Big storage** (60 points; needs Logistics): Warehouses hold 50% more.
- **Armoury** (40 points; needs Smelting; unlocks Smithy): A smithy makes spears, swords, axes, shields and bows for the armoury. Axemen can be trained.
- **Crossbows** (50 points; needs Armoury): The smithy makes crossbows, and crossbowmen can be trained.
- **Saltpeter** (50 points; needs Mining; unlocks Saltpeter works, Nitre bed): Dig saltpeter from deposits with saltpeter works, or grow it slowly in a nitre bed.
- **Gunpowder** (80 points; needs Saltpeter, Smelting; unlocks Powder mill): A powder mill grinds saltpeter and coal into gunpowder.
- **Firearms** (100 points; needs Gunpowder, Machining; unlocks Arsenal): An arsenal makes muskets, pistols and grenades. Riflemen, dragoons and grenadiers can be trained. The gunpowder era begins.
- **Rifling** (160 points; needs Firearms): The arsenal makes rifles, and riflers can be trained.
- **Cannon** (160 points; needs Firearms, Blast furnace): The arsenal casts cannon and mortars.
- **Steelmaking** (200 points; needs Blast furnace, Power; unlocks Steel mill): A steel mill turns iron and coal into steel.
- **Oil** (160 points; needs Deep mining; unlocks Oil pump, Refinery): Pump oil from deposits and refine it into fuel.
- **Combustion** (240 points; needs Oil, Machining; unlocks Engine works): Engine works build engines from steel and parts.
- **Fortification** (180 points; needs Steelmaking; unlocks Concrete wall, Bunker, MG nest, AT gun): Concrete walls, bunkers, machine-gun nests and anti-tank guns. Stone walls can be upgraded to concrete.
- **Automatic weapons** (260 points; needs Rifling, Steelmaking; unlocks Arms factory): An arms factory makes assault rifles, machine guns and sniper rifles. Troopers, machine gunners and snipers can be trained. The modern era begins.
- **Explosives** (210 points; needs Cannon, Steelmaking; unlocks Landmine): Explosives for arms factory weapons and landmines.
- **Motor vehicles** (290 points; needs Combustion, Steelmaking; unlocks Vehicle factory, Vehicle depot): A vehicle factory builds armored cars and APCs, and a vehicle depot crews, fuels and repairs them. The modern era begins.
- **Armour** (260 points; needs Motor vehicles, Explosives): The vehicle factory builds light tanks and self-propelled artillery.
- **Heavy armour** (300 points; needs Armour): The vehicle factory builds heavy tanks.
- **Boatbuilding** (60 points; needs Hand carts, Logistics; unlocks Dock): Docks on any shore and river barges: carry goods and people dock to dock, and use the far bank.
- **Seafaring** (140 points; needs Boatbuilding, Smelting; unlocks Harbour): Harbours and cargo ships: big loads over the open sea, trade by sea, colonists arriving by ship.
- **Aviation** (300 points; needs Combustion, Machining; unlocks Airport): Planes fly bread, wool, cloth and parts between your airports. They burn fuel.

## Goal cards

With no goal chosen, the game offers up to 3 goal cards on the left of the screen; pick one and it becomes a checklist that stays on screen, with the next missing step marked. Goals are optional: close the cards with x (a Goals button brings them back) or drop a chosen goal with x at any time. When the cards have no room on the left (the Controls card or the STORAGE FULL banner is in the way), a small Goals button waits in their place; pressing it always shows the choice. After day 2 the cards fold into that button by themselves; press it to see them again. If the cards do not fit, the button puts the Controls card away and, if that is not enough, shows the cards without their descriptions, or as a panel in the middle of the screen (Esc or a click outside closes it). Cards come from your current stage first, then earlier stages: stage 1 until you have beds, stage 2 once you have beds, stage 3 once any tech is researched, stage 4 once the town charter is signed. Goals you have finished or already meet are not offered. When one of your first steps is left, that card is one small line. A step stays ticked once met. The goal is checked every 1 s of game time; when every step is ticked it counts as done, a toast and the Milestones alert chime play, and new cards appear. Goals give no reward. In a shared game each player has their own goal, and the Players list shows each player's goal and how many they have finished.

- **A roof overhead** (stage 1): Shelter, warmth and a place to keep things. Build shelter; Build campfire; Build storage.
- **Full bellies** (stage 1): Food from bushes and fields. Wheat needs a mill. Build forager; Build farm; Make 20 wheat.
- **Lumber yard** (stage 1): Logs in, planks out. Build woodcutter; Build sawmill; Make 20 planks.
- **Proper homes** (stage 2): Wooden houses with room to grow. Build 2 houses; Have 16 beds.
- **Daily bread** (stage 2): Wheat to flour to bread. Build mill; Build bakery; Make 10 bread.
- **Warm cloth** (stage 2): Sheep, wool and a weaver. Build ranch; Build weaver; Make 10 cloth.
- **Stonework** (stage 2): Cut stone and a bigger store. Build quarry; Build mason; Build warehouse.
- **Open the lab** (stage 2): Build a research hut and learn something new. Build research hut; Research any tech.
- **Iron age** (stage 3): Dig ore and smelt iron. Research Smelting; Build mine; Build smelter; Make 10 iron.
- **Power up** (stage 3): Research Power and Machining, then make parts. Build coal generator; Build power pole; Build machine shop; Make 5 parts.
- **Safe town** (stage 3): Wells for fires and wind for power. Research Fire safety; Build well; Research Wind power; Build wind turbine.
- **Found a town** (stage 3): Civics, a town hall and stone houses. Research Civics; Build town hall; Build 2 stone houses.
- **Town charter** (stage 3): Sign it for money, taxes and companies. Sign the charter at the Town Hall.
- **First company** (stage 3): Sell a town workplace, or wait until someone opens one. Have a company in town.
- **Faster research** (stage 4): More huts and a Laboratory learn quicker. Research Brickmaking; Build 3 research huts; Upgrade a research hut to a laboratory.

## Industry, power, wear and automation

- Deposits: iron and coal deposits sit under the terrain (at most one per 16x16-tile cell). A Mine must be placed on one; iron deposits hold 900-1200 units and coal 1100-1500. A used-up deposit stops its mine (its status says "deposit used up - build a new mine on another ore or coal deposit"), and a mine cannot be placed on one.
- Power: the Machine shop uses power (6), and so do a Cement works, a Glassworks and many buildings from level 3 up (see Building levels); a Coal generator makes 10 and a Wind turbine 4. Buildings join a network through finished power poles: two poles link within 8 tiles, and a pole reaches a building within 5 tiles of its footprint (Long wires: 150%). A lone generator or machine without a pole gets nothing. Networks update every second.
- Short power: every machine on the network runs at supply/demand percent (no priorities). "no power" at 0, "low power" below 100%. Demand counts staffed machines that are not burning or at their target, plus homes from level 4 and stores from level 5.
- Coal generator: a stoker burns 1 coal every 2 s for 45 s of fuel and stops at 180 s stored. Fuel only burns in seconds when something on its network is working. No fuel = no power.
- Wind turbine: output rises and falls between 50% and 150% over 4 min, and is multiplied by 200% in a storm.
- Wear (Machine shop, Coal generator, Wind turbine): builds only while running (rates under Difficulty; Maintenance halves it). A worn machine slows linearly to 50% speed at 100% wear and never breaks. From 40% wear an idle colonist brings one unit of parts from storage; it is used at once and wear returns to 0. A machine waiting for one shows "worn".
- Building rules (in the building's panel: right-click a building within reach, or click it on the map): with Work orders, "Stop at" (workers stop while storage holds that many of its output; 0 = off, max 9999) and Priority (Low, Normal, High: High is served first by haulers and auto-assign and can take a worker from a Low building); with Logistics, "Keep" (haulers keep up to 60 of each input stocked in it) and "Auto-assign free workers" (On/Off; every 5 s it fills open jobs from free colonists, keeping 1 free per 8 colonists for hauling). Workers are set with the Workers -/+ buttons. A building at its target shows "target reached".
- Research huts do nothing until a project is chosen ("no research set").

## Economy (stage 4)

- The economy opens once the town is chartered (citizens on: Y or Government > Economy; citizens off: slot 6 or G). Its lock hint says "Research Civics, build the Town Hall, then sign the town charter there". The steps: research Civics, build the Town Hall (Housing, 3x3, one per colony), and once it is finished open its panel and press "Sign the town charter", then "Sign it" (or "Not yet"). Signing can't be undone. With fewer than 60 people it warns that businesses start slowly (60 or more is better), but you can still sign. Without a finished Town Hall the charter is refused ("Build the Town Hall first: the charter is signed there." or "Finish the Town Hall first: the charter is signed there."). After signing, the panel names the new money and points to the Economy menu (G); with citizens on, to the Economy window (Y, or Government > Economy).
- With citizens on (self-running families), signing hands the town to the economy: "Signing the charter turns each family's workplace into its own business and pays the families for their stored goods in money; the economy then takes over rations, the levy and bounties." Each family workplace keeps its workers as the family's business (the town shows one worker per 5 in the economy, up to the building's places); homes stay with their families; public buildings stay public. The Government screen's rations, levy, shelter grant and bounties are refused after that: use the Economy menu's benefits, taxes and subsidies. In a sandbox world with citizens off the charter needs no Town Hall, and a "Developed town" start comes already chartered. The console cheat /charter (and /unlockall) signs it at once.
- With citizens off, the charter costs nothing and changes nothing for the colonists: their food, health, work and buildings run exactly as before. The economy is a model of the town on top: each colonist counts as 5 citizens, and every worker becomes a public job (builders and haulers count as jobs at the crate). Wages, prices, taxes and unemployment do not affect colonists. The only link to colony storage is the state trading office (below), and once chartered, trade caravans can be paid in coin.
- Money: a currency with a generated name and 3-letter symbol, fixed at the charter. Opening money is created once at the charter (treasury, owners and each working class); after that, new money only comes from bank loans. Amounts show with 2 decimals.
- Time: one economy hour is 25 s, one economy day is a game day (10 min), a quarter is 3 days, a year 12 days.
- Taxes (all go to the treasury): income tax (default 15%, max 60%); profit tax (default 20%, max 50%); sales tax (default 5%, max 30%); land tax (default 0.5%, max 5%). Income tax is set per class (defaults: Labour 10%, Skilled 15%, Professional 25%, Owners 30%) or for all at once; it is charged on private and public wages and on dividends. Profit tax is charged each quarter on positive profit, sales tax on what households pay for goods, land tax yearly on firms' land and building value (never on households).
- Classes: Labour, Skilled and Professional work; Owners live on profits, dividends and interest. Employers (the government and firms) post jobs and wages; once a day some workers quit and the jobless are hired, more of them by better payers. Market wages rise when labour is short and fall slowly only above 8% unemployment. Unemployed workers get a benefit (on at the charter, 40% of the starting labour wage). A minimum wage (0 = off) applies to Labour only.
- Households buy needs in tiers (meals; then shelter and cloth; then household goods; then luxury and leisure), lower tiers first, and save part of their income. There is no happiness score; the screens show satisfaction and a confidence indicator. The town's economy gains people when they are well supplied or jobs are open. It loses people when they are badly supplied or unemployment is high.
- Firms: with citizens on, your families' workplaces become the first private firms. With citizens off, the town starts with none. More are founded automatically each quarter (from the second quarter on) in sectors where demand goes unmet, if the expected return beats the cost of money. Firms build, produce, pay wages and dividends, grow by upgrading their building one level at a time (a firm's level is its building's level, up to what research allows; a home grows when it is crowded and its spot is good enough), can be mothballed after long losses, and go bankrupt after 6 days unable to pay. Homes left empty are abandoned, then re-let or torn down.
- Prices: one national market with one price per good. Prices move once a day: up when goods sell out, down when unsold stock piles up, toward costs, within limits. Big moves are reported in the News with their cause.
- Bank: lends to firms and to the government (bonds), never to households; interest is charged daily. The policy rate starts at 4% a year and, while the automatic rule is on, is reviewed each quarter in steps of 0.25%. Setting it by hand turns the rule off. The government borrows from the bank to cover deficits; if it cannot pay, bills fall into arrears in a fixed order.
- State trading office: keeps colony storage at reserve targets (food reserves, set from the colony size at the charter), buying on the market or by tender when short and selling surplus above the reserve.
- Contracts: the state posts supply contracts (goods into colony storage) or build contracts with a budget and a deadline (default 6 days); firms bid; the player awards or turns on auto-award (cheapest or best value). Late work pays a fee and fails after 3 late days.
- Exchange: opens by itself once the economy is large (at least 2 years after the charter, 1500 citizens, 15 private firms, among other rules); qualifying firms list there and their shares can be bought and sold. Holding 50% or more of a firm unlocks directives.
- Exchange, other civilizations: once your exchange is open it has the tabs "Our companies", "Companies abroad" and "Currencies". There you buy and sell shares in the companies of civilizations you have met, and their money. Each buy or sale costs a 2% fee. Prices follow how that civilization's harvest and output really go; a share moves at most 1.5% a day and a currency 1%. The treasury can own at most a quarter of a company abroad. If a civilization falls, its money is worth nothing.
- Notable people: a list beside Families on the People screen, after the charter. A citizen gets on it by running one of the 5 biggest private companies for 6 days in a row (the town needs at least 10 companies, and the company at least 10 workers), by running a company listed on the exchange, or by being among the richest 1%. It is recognition only and gives no bonus.
- Officials: the player can hire officials for roles (3 candidates each, skill 20-95, paid daily; some are corrupt). While a role is filled, its levers are run by the official and the player's matching commands are refused until they are fired. A role that is not in this version cannot be hired: "The <role> arrives with the army update." or "The <role> arrives in a later update." There are no elections.
- What the player sets (Economy window pages: Overview, Taxes & levers, Contracts, Businesses, Exchange, Prices, Freight, Officials, News): taxes, the interest rate and its automatic rule, unemployment benefit, minimum wage, public wages, subsidies (up to 50%), food reserves, contracts, privatising public buildings or nationalising firms, shares and directives, officials. Everything else runs on its own.

## Other civilizations and trade

- The planet has 6 to 10 other civilizations, placed when the world is created; 35% of them are alien. Their tech levels: stone age, early farming, iron age, kingdom, early industry. Settlements grow from camp into village, town, city. No civilization or its land is within 250 tiles of your landing; nearby ones sit within about 800 tiles, others much farther.
- Civilizations live on their own: births, ageing, harvests by season, goods, trade with each other, hunger and unrest. One that drops below 6 people falls: its settlements become ruins and survivors leave. Hovering a settlement shows its name, people and mood (or when it fell). You cannot build on a civilization's land ("belongs to ..."), even after it fell, and colonists do not gather there. You can make agreements with them, and one you wrong badly enough can march on you (see Diplomacy with civilizations). While you are at war with one, your soldiers can attack its towns.
- Meeting a civilization: your explored land reaches one of its settlements, its traders reach your storage, or its migrants reach your colony. Unmet civilizations within 1000 tiles send scouting traders from day 2. Exploring: the hero sees 40 tiles, colonists 14, buildings 12 (campfire 16); the map shows only explored land, as last seen.
- The Trade menu (slot 7) opens at the first contact ("Meet another civilization to trade"). Trade is automatic: each met civilization whose capital is within 3000 tiles checks once a day and sends one caravan at a time when the deal is worth at least 1 coin. Caravans travel 1 s per tile on the long road and 0.8 s per tile for the last 48 tiles, swap at your nearest finished storage building, rest 20 s and go home. A pack animal carries 25 units, a cart 60 (human civilizations from iron age on use carts).
- All 27 resources can be traded. Base value in coin cents per unit: logs 20, stone 20, food 20, planks 50, wheat 15, flour 30, bread 60, wool 40, cloth 100, meat 40, cut stone 60, coal 40, iron ore 50, iron 150, parts 300, saltpeter 40, steel 120, oil 60, fuel 90, gunpowder 80, explosive 160, engine 600, bricks 45, concrete 55, glass 110, electronics 500, space alloy 700. A civilization offers goods of its tech level or lower and takes goods up to one level above; it offers only what it has spare and takes what it has room for.
- Price of a unit = base value x (their price % + your price %) / 200. Each side's price % is 100 at its target stock, up to 400% when empty and down to 40% when full; it is fixed when the caravan arrives. Barter is matched in value. Coin is used when the town is chartered and the civilization is at tech level 2 (iron age) or higher; otherwise it is barter.
- Per-good settings on the Trade screen: "keep at least" (you buy only below it and give only above it; defaults logs 40, stone 30, food 30, planks 20, wheat 20, flour 10, bread 10, wool 10, cloth 10, meat 10, cut stone 20, coal 20, iron ore 20, iron 10, parts 10, saltpeter 10, steel 10, oil 10, fuel 10, gunpowder 10, explosive 10, engine 0, bricks 20, concrete 20, glass 10, electronics 10, space alloy 0; food rises to 10 per colonist), Sell and Buy toggles (Buy on for all; Sell on for all except food). Incoming goods must fit in storage. Each swap shows a message like "Caravan from X: got 12 food for 40 logs."

## Diplomacy with civilizations

- Press L for the Diplomacy desk (in multiplayer pick its Civilizations tab; the other tabs are Players and Letters). "Agreements" on a civilization's card in the Trade screen opens it too. You must have met them.
- Standing runs from -100 to 100: hostile (-60 or lower), cold (-25 or lower), neutral, friendly (15 and up), close (45 and up). It moves up to 2 points a day. It rises with recent trade, with time and with agreements in force, and falls when you break your word.
- An agreement holds up to 6 terms. "Better prices": 5 to 25% better in trade. "Duty on goods": how much is charged on each other's goods, or nothing. "Stop trade": one side stops trading with a third civilization. "Map": a copy of the explored map, once or every day. "Peace". "Alliance": they also stop trading with a civilization that is at war with you. "Tribute": up to 40 units of a good a day.
- What they agree to depends on standing. No duty: -20 or better. A map: 0, or 15 for every day. Stop trade and tribute from them: 40. Peace: -30 (during a war they can sign at any standing). Alliance: 50. The form says what they think before you send.
- They answer in about a quarter of a day: they sign, say no, or write back with other terms. An offer stays open 3 days. Agreements last up to 10 days when standing is below 0, 30 days from 0, 60 days from 25, and with no end date from 50. Civilizations sometimes write first.
- Breaking an agreement costs standing at once (the screen shows how much before you press) and leaves a grudge just as big; other civilizations trust you a little less too. Alliance and peace cost most, map sharing least. Missing a tribute for two days in a row counts as breaking it. While you are offline (after five minutes) tribute rests: nothing is taken or paid, no day counts as missed, and the agreement lasts longer by the days you were away.
- A grudge fades by 1 a day. From 10 they charge a duty on your goods, from 25 they stop trading with you, from 40 they cancel agreements (peace stays). At 60, with standing -40 or lower, they send a warning, and a day later it is war. Only things you do cause a grudge.
- When a civilization marches on you: first News says it is arming its soldiers and that they march in one game day unless you make it right, and it sends a demand (peace and a tribute for 5 days). Sign it before they leave and they stay home. Otherwise News says how many set out and when they arrive. At your colony they take goods, up to 10 each, and go home. On Chill they take at most 10% of your stock; on Hard there is no such limit.
- How to make it stop: sign their demand, offer peace, press "Offer to surrender" (peace plus the smallest tribute they would take), or beat them with soldiers and defences. Peace costs more while they stand at your town and less as they lose. A tired civilization asks for peace itself, and a war also ends when the grudge falls below 25.
- You can declare war on a civilization from its page on the Diplomacy desk (not in a Peaceful world). It asks once more and shows what it costs you in standing with everyone you know. The war starts a day later. Their towns have a garrison that steps out when your soldiers come near. A town falls when your soldiers hold its plaza for a minute with no defender near; then they load up goods, and those are yours when the soldiers are home.
- A civilization across the water comes by sea in landing craft when it knows how to build them. News says where they mean to land. A town more than 240 tiles from the sea is safe from that.
- A civilization can take one of your outposts instead of goods, on Chill too, when the outpost lies in or beside its land. If its soldiers stand there for 60 s with none of yours close by, the outpost is theirs and the goods in it are lost. To win it back, keep your soldiers there for 60 s with none of theirs close by; it comes back empty. Its panel counts the seconds. Soldiers who come by sea never do this.
- On Hard, a civilization you have beaten back once can come to break your buildings: up to 5 in one trip, and the walls in its way. The crate is never broken, and they take no goods on that trip (soldiers who come by sea only take goods). A building stands as long as your soldiers are close to the attackers. A higher level building takes longer to break.
- Who never marches: any civilization in a Peaceful world, one with fewer than 40 people or short of food, one very far away, and one across the water that can't build landing craft or finds no beach near you. New colonies and players who are offline are left alone. At most 30 soldiers per army on Chill and 60 on Hard; two armies can come for one player at once.
- How soon can war be declared again? You and a civilization can't start a new war for 5 days after the last one ended.

## Army (stage 5)

- Bandit raids: bandit camps appear 80 to 140 tiles from each colony (one at first, up to 4 per colony as the days pass). From game day 3 on Chill (day 2 on Hard) a camp may send a raid; Peaceful worlds have no raids. A new colony is not raided during its first 2 game days, and a colony whose player has been offline for 5 real minutes (at 1x speed) is not raided while they stay away, nor for 2 minutes after they return.
- When a raid arrives, News says "Bandits are raiding your colony (<n> of them)." The bandits walk to the colony's home, take a share of its stock and walk back to their camp. On Chill they are thieves and take at most 10% of the stock per raid; on Hard there is no cap and they come to fight. The news of what they carried off says which side their camp lies on.
- The hero's attack only hits creatures; soldiers are what fight bandits (and other players, see Multiplayer).
- The Army screen (slot 8, key 8) has seven tabs: Recruit, Squads, Supply, Raids, Relations, Defences and Arms. While a civilization's soldiers are on their way, their row in Raids has "Make peace", which opens a letter with a peace offer for you to send. When they stand at your town, a card says whose army is here; Show takes you to it.
- Recruit: foot soldiers and guns train at a Barracks (3x3, costs 20 logs, 20 stone, 10 planks; "Place Barracks" on this tab): Militia, Guard, Swordsman, Archer, Rifleman, Rider, Medic, Axeman, Crossbowman, Rifler, Dragoon, Grenadier, Trooper, Machine gunner, Sniper, Rocket soldier, Engineer, Cannon, Mortar, Artillery. Vehicles are built at a finished Vehicle depot (needs Motor vehicles): Armored car, APC, Light tank, Heavy tank, SP artillery. Pick the building, a class and how many (1 to 50 per order), then "Recruit". Recruits are adults from your colony, free ones first; the colony always keeps at least 4 workers, so an order that would leave fewer is refused.
- Training: foot soldiers train for 3 game days, gun and vehicle crews for 2. Recruits can fight at once. Once trained they hit a little more often and hold their nerve better. Recruits form squads by arm (close fighters, shooters, medics and engineers, vehicles, ships, planes), up to 12 soldiers per squad.
- Warships: the Recruit tab lists a Ships section (patrol boat, landing craft, destroyer; patrol boat and landing craft need Naval yards, a destroyer needs Heavy shipbuilding) once you have a finished dock or harbour. They are built at a dock or harbour of your colony or of one of your outposts (a destroyer only at a harbour): pick the port in the Port row; the ships' fuel is taken from that port's store, and the tab says how much. Select a ship squad and open the map (M): the Navy panel shows each ship's fuel bar and three orders: Sail (left-click waypoints on water, then Send or Enter; a route the ships can't sail turns red with the reason), Unload (landing craft only: left-click a dry beach next to open water) and Return (back to your nearest dock or harbour, where the ships refuel). Right-click or Esc cancels.
- Planes: the Recruit tab lists a Planes section (scout plane, fighter, bomber, air transport; they need Radar and AA) once you have a finished airport. They are recruited at an airport of your colony or of one of your outposts: pick it in the Airport row. An airport bases 3 planes (its berths; the tab shows "Berths: n of 3 taken." and refuses an order that would not fit), and the planes' fuel is taken from that airport's store.
- Ship and plane parts: warships and planes are built from parts. Order them on the Arms tab like weapons: the Vehicle factory makes light and heavy hulls, marine engines, airframes and aero engines, the Arms factory naval guns and bomb racks; each ship or plane recruited takes its parts from the armoury. Landing craft carry troops and vehicles (12 places): with the landing craft's squad selected on the map, Load on the Navy panel takes aboard your idle squads within 2 tiles of it, for example at the dock where it was built (whole squads; heavy tanks and SP guns are too big), and the panel shows "Aboard: n of 12". Unload then lands them on a dry beach.
- Squads: every squad you own, with its formation (Line, Column, Tight, Loose), its stance (Hold fire, Defensive, Aggressive), Select, and Discharge (press again to confirm; the soldiers go back to being colonists). Supply shows each squad's food (days left, "OUT OF SUPPLY" in red) and ammunition and each gun turret's ammo, Raids shows raids on your colony and the bandit camps, Relations shows the other players.
- Defences: palisade, stone wall, gate, stone gate, watchtower, gun turret (needs Machining) and spike trap (needs Smelting), each with its cost; "Place" picks one. Palisades, stone walls and spike traps are laid in a line: press on the first tile and drag to the last. Gates, towers and turrets go one per click; the barracks goes once and the tool closes. Every tile shows green (can go) or red (cannot), with the reason under the cursor (for example "too far from your colony"). Right-click or Esc stops placing. Once researched, concrete walls, bunkers, machine gun nests, anti-tank guns, coastal guns, anti-air guns and radar posts are placed here too, and landmines made on the Arms tab.
- Ordering soldiers: click one of your soldiers (in the world or on the map), or its squad chip in the strip above the menu bar, to select its squad; Shift+click adds or removes a squad; double-click a chip to look at the squad. Then right-click the ground to move there, or an enemy to attack it. Shift+right-click queues the order after the current ones, Ctrl+right-click moves but fights on the way, and a right-drag draws a line the squad forms up along. Selected squads show a ring and their order path. The chip strip has Hold, Stop and Retreat for the selected squads. While the map is open, keys 1-9 pick squad chips (in the world view they stay the menu keys). Esc first closes the Army screen, then stops placing, then drops a drag, then drops the squad selection. Plane squads take their orders from the AIR panel on the map (see Map); a ground order (right-click) to a plane squad is refused.
- Swimming: you and your soldiers can swim across rivers and lakes (slowly, at 40% speed, and they can't fight, build or garrison while in water); wagons, guns and other wheeled units need a bridge and stop at the bank without one. Breath runs out after about 10 tiles of swimming: then the swimmer starts to drown, losing 10% of its health every second until it reaches land (a drowned soldier dies; the hero is knocked out and wakes at base). On land breath comes back in about 3 seconds. A move order that needs more than 8 tiles of open water in a row is refused, and a move never ends in water (soldiers stop on the nearest land). Colonists and animals never swim.

## Your first trip (space age)

- What you need: the Space flight research and a Launch pad (5x5, costs 60 steel, 120 concrete, 30 electronics). The way there: sign the town charter, then research Electronics, Space alloys, Aviation, Rocketry and Space flight. It is a lot of research, so build more Research huts and raise their level. Companies do not build Electronics plants or Alloy foundries: your town does, from the Industry group of the build menu once they are researched. While one of them or a launch pad stands, the town buys the goods it is short of (glass, concrete, steel, parts) from companies by itself, and the treasury pays. A sandbox has it all.
- **Electronics plant** (Industry, 2x2 tiles): cost 10 planks, 5 steel, 10 concrete, 5 glass; build work 20 s for one builder; 2 workers; uses 20 power; wears with use; fireproof. Makes electronics from parts and glass. Needs power. The glass comes from a Glassworks. It needs the electronics research, and turns 1 parts, 1 glass into 1 electronics.
- **Alloy foundry** (Industry, 2x2 tiles): cost 5 steel, 10 concrete, 5 electronics; build work 20 s for one builder; 2 workers; uses 40 power; wears with use; fireproof. Forges space alloy from steel and parts. Needs a lot of power. It needs the space_alloys research, and turns 2 steel, 1 parts into 1 space alloy.
- 1. Build the rocket: right-click the pad and press "Build a rocket". Workers of the pad put it together in this order: frame (40 steel), tanks (40 space alloy), engines (8 engine, 8 steel), controls (24 electronics), fuel (60 fuel). "Stop building" takes it down again; goods already built in are lost.
- 2. Load it: when the rocket is ready the pad shows "Load", "Where to" and "Launch". On Load you choose if your hero goes, how many settlers go (0 to 8), which squads of soldiers go (up to 12 soldiers, whole squads only) and which goods (up to 400 in all). "Pack for a new base" fills in a good first load in one press: 4 settlers, 80 logs, 20 stone, 30 planks and 100 food. A first base needs at least 1 grown settler, and nobody there has any goods yet. "Unload all" takes everyone and everything off the ship again.
- 3. Say where to: "Where to" opens the space map. A planet you can't fly to says "Not reachable yet". On the planet's map pick one of the suggested places or click a spot you like; a spot that won't do says why. A later ship to the same town must land within 64 tiles of its crate, or on a free launch pad.
- 4. Launch: a button that can't be pressed says why. The flight takes 2 to 4 minutes, longer to planets further out. Your towns go on meanwhile. With your hero aboard you see the flight; "Look after my towns" takes you back to them until you land. While a ship is on its way, "Change place" on the space map picks another place to land.
- 5. Land: the ship comes down on the place you picked, and the first landing starts a new town with a crate there. If the place is taken by then, the ship waits above the planet until you pick another one.
- Going home: the ship has fuel for one flight home. Right-click the ship to load it and launch it again. A click on the ship's name at the top of its panel gives it another name.
- Leaving your hero behind: if your hero is on another planet and your last ship with fuel there is about to fly home without your hero, the game asks first. Another rocket then has to come and get your hero.
- Cargo route: a ship can fly the same trip again and again by itself. Once you have a town on another planet, press "Cargo route" on the panel of your launch pad at home (it shows when a rocket stands there). Add up to 6 kinds of goods to take there and up to 6 to bring home, at most 400 in all each way. "Keep in town" is how much of a good always stays. Then press "Start the route".
- On a cargo route the ship loads, flies and unloads by itself. It leaves "when all goods are there", or every so many days (up to 30) with what is there. Nobody may be aboard, and each flight from home still needs a fuelled rocket. When it has to wait, the launch pad's panel says why, and after a whole day you get a message. To fly the ship yourself, press "Stop the route" first.
- Two planets: once you have two, a button with the planet's name stands by the minimap and changes which one you see. Your hero is on one planet at a time, so things only the hero can do say where the hero is.
- A town on a planet nobody is on or looks at goes to sleep. When it wakes, what it made and used up in that time is worked out at once. After 1 game day or more a card called "While you were away" lists it.

## Ships in orbit (worlds with other players)

- A launch pad builds three kinds of ship; its panel has a button for each.
- Transport ("Build a rocket"): Carries people, goods, soldiers and vehicles to other planets. It is put together in this order: frame (40 steel), tanks (40 space alloy), engines (8 engine, 8 steel), controls (24 electronics), fuel (60 fuel).
- Fighter ("Build a fighter"): Fights ships in orbit and can shoot at the ground. Carries only its pilot. It is put together in this order: frame (30 steel), tanks (24 space alloy), engines (8 engine, 8 steel), guns (32 electronics, 16 steel), fuel (40 fuel).
- Platform ("Build a platform"): The strongest guns. It goes up over this planet and stays there for good. It is put together in this order: frame (70 steel), tanks (70 space alloy), engines (8 engine, 8 steel), guns (60 electronics, 36 steel), fuel (60 fuel).
- One player can have at most 8 ships over one planet, and at most 1 platform.
- The orbit screen shows a planet with the ships over it: "Show orbit" on the space map opens it. What its buttons do:
- Attack: the other player gets a 3-minute warning. Then the ships shoot at each other, for 10 minutes at most.
- Block: his ships can't land here while yours are in the way. He gets the same warning first.
- Attack or Block: You need at least one fighter for that. Other ships can only help.
- Drop soldiers: once the shooting has started, a transport can send its soldiers down. You can order them on the ground like at home.
- Fire at ground: a fighter shoots at one place near your soldiers. It has 6 shots.
- Pick up: call your soldiers back to the place where they landed, then take them aboard again.
- If you lose a ship, its soldiers and goods are gone. Your hero always comes home.
- Nobody can attack a player who is not in the game. If he leaves during a fight, all shooting stops.
- After a fight nobody can start a new one against that player over that planet for 10 minutes.
- To defend a town: sky launcher (Rocketry research). Shoots only at enemy ships in orbit. Needs a radar post close by. Colonists bring shells.

## Common causes (why did this happen)

- Everyone stopped working: it is dusk or night (the dusk call), or a storm is coming or under way.
- No new settlers: no free bed in finished housing, someone has no bed or has missed a meal, or the population is at 200. With citizens on, the free bed must be in public housing. Slow growth: fewer than 10 stored meals per colonist.
- A construction site is not progressing: its materials have not all arrived (not in storage, or haulers busy), colonists cannot walk to it (retried every 60 s), or nobody is idle (workers in buildings do not build).
- A building is idle: no workers assigned, its inputs are missing, "target reached" (its Stop at target), storage is full, its workers have orders (they skip their job until stopped), or it is night.
- A gathering building says it has run out: no trees, rock or bushes left (or reachable) in its radius; stumps and picked bushes count again when they regrow.
- Machine shop "no power": no finished power pole within reach of it, the generator is not linked by poles, or the generator has no fuel (no coal or no stoker). "low power": demand is higher than supply. "worn": it waits for parts.
- Farms grow wheat instead of food: a staffed Mill exists and the colony holds less than 30 wheat.
- A building caught fire: lightning during a storm (Chill and Hard, after the first research), or fire spread from a burning neighbour.
- A colonist died: a soldier killed in battle (Chill and Hard), cold, storm or night stalker bites (Hard only), or old age on any difficulty.
- Everyone in the town is dead: new settlers land by themselves 10 min later, as many as a new colony gets. Nothing is removed: buildings and stores stay. It happens every time, except on Hard when the hero is down too: then the colony is lost. Alone you load a save. In a world shared with friends your people land again by themselves 10 min after the colony was lost, with what a new colony starts with: the old town, its stores and research are gone. If you are away it waits until you are back.
- Everyone in a town on another planet is dead: nobody comes by themselves there, only at home. The town stays as it is, empty, until you send people by ship. On Hard in a shared world, a hero who is knocked out there while all your towns are empty gets up at home as soon as new settlers have landed there.
- The hero was knocked out: night cold on Hard (on Chill, cold alone stops at 25 hp), storm damage (Hard), night stalker bites, enemy soldiers or drowning; he respawns after 5 s and keeps his pack.
- A building cannot be placed: messages include "too far from the colony" (over 64 tiles from the crate, and for gatherers, ports and roads not on your outpost land either), "blocked by terrain", "overlaps a building", "belongs to <civilization>", "no ... in range" or "only N ... in range (needs 8)" for gatherers, "no soil for fields here" and "colonists can't reach it"; stage 3 buildings also need their tech.
- The Upgrade button is grey or missing: read the red "Can't upgrade:" line. Most often a family or company owns the building (then they decide), the research is missing, or there is no room for a 3x3 lot (see Building levels).
- No bricks, concrete or glass: bricks need Brickmaking and a Kiln with stone and coal; concrete and glass need the town charter, their research, their works and power. With a town charter, companies build these first. If nobody sells your town bricks, concrete or glass for a day, it can build its own kiln, cement works or glassworks: one of each. If a company has one but sells you none, wait three days.
- A bigger building made the power low: levels 3 to 5 use more power. Add or upgrade a Coal generator, or add Wind turbines.
- A civilization stopped trading or sends soldiers: it holds a grudge, nearly always over a broken agreement. Sign its demand or offer peace (see Diplomacy with civilizations).
- How do I sleep? At night, press Z or the Sleep button. Every colonist must be inside and your hero must be by a shelter. Time then runs fast until sunrise. Any key wakes you, and so does getting hurt or a colonist stepping outside. It works in single player only, and in Command mode Z is Chop instead.
- How do I get rid of stumps? Dig them out: hold left click on one, order colonists to it, or mark a stumps work area. It gives 1 log, takes 2 s and the tree does not grow back. Woodcutters never dig stumps.
- Free beds but nobody moves in: with citizens on, the free beds must be in public housing, because a family's home only takes that family. A hungry colony, or one with 200 people, gets nobody either.
- What can a letter carry? Up to 20 of one of these: logs, stone, food, wheat, wool, meat, bread, coal, iron ore. Crafted goods can't be sent.
- My passenger plane never flies: it carries no goods, so it only leaves when your hero boards it (or to fly back empty at the end of a one-way line).
- No free airport berth: an airport has 3 berths, and military planes based there use them too.
- How do I staff a school or clinic? Open its panel and press "Add crew". Anyone you post there counts; no skill or certificate is needed.
- How do I update the game? When a new version is out, a card on the title screen says "Update available" with an Update now button. Inside a world it is a small Update button at the bottom left. Your worlds stay. A Mac copy that can't update itself must be moved to the Applications folder, or downloaded again. A version older than v0.2.5 needs one download by hand.
- Does my old world still work? Yes, worlds from older versions open in the new one.
- How do I get back into a friend's world? Open Multiplayer on the title screen and press Rejoin next to that world under Recent worlds. Your colony is still there. The world must be running.
- Why can't my friend join my world? Everyone needs the same game version and the right invite code, and the world must be running at the game's online address (see Multiplayer). A world you host inside your own game can't be reached by friends elsewhere. A claim code is something else: it moves your own colony to a new PC.

## Worlds, saving and sandbox

- The title screen lists worlds, most recently played first, with Create, Rename and Delete. Creating a world sets its name, type (Survival or Sandbox), difficulty and seed. The home page has a "Continue: <world name>" button at the bottom right that opens the last-played world in one click. On the title screen, Options included, Esc goes back one page (also while typing in a text box).
- The game autosaves every 180 real seconds (paused time counts) and when the window closes. Esc first closes the topmost open panel, menu or mode; with nothing open it opens the pause menu (Resume, Options, Save & Quit to Title); More > Save saves at once. Nothing is saved after a Hard game over. If a save fails, Save & Quit keeps you in the world; pressing it again within 20 s leaves without saving. The previous good save is kept as a backup.
- Speed: 1x, 2x or 3x (- and = keys, or /speed); P pauses. In single player the Esc menu also pauses; in multiplayer it does not (see Multiplayer).
- Sandbox worlds: every resource is topped up to 9999 each second and storage is effectively unlimited (costs are still paid), every technology is researched and every menu opens. People still eat, work, have children, and hazards still happen. Options at creation: start on empty land or in a developed town (36 colonists, finished staffed buildings, chartered economy with citizens off; with citizens on the town is run by families and not chartered), and instant build (on by default: sites finish at once). Console: /sandbox on|off, /instant on|off; turning sandbox off restores normal rules but keeps the stock and technologies.

## Multiplayer

- Multiplayer is in this version: up to 6 colonies share one world, one per player. Each player has their own hero, landing party, colonists, storage, research, trade and families. Multiplayer questions are about this game.
- The home screen has "Singleplayer" and "Multiplayer". The Multiplayer page has "Join a friend" (enter the host's "Invite code" and press "Join"), "Recent worlds" (one "Rejoin <world>  |  <host>" row per world and host, or "No recent worlds yet.") and "Host a world" (pick a world and press "Host" or "Host as a server", or start with "+ New world"), plus "Back". "Moving to a new PC, or adding one?" shows the optional "Claim code" box. A world marked "Running" offers "Join" and "Stop server".
- The first time you join or host a world you pick a Username and a Civilization name. They can't be changed in that world. Your colony is tied to this install's own secret key, so rejoining from the same install brings your colony and hero back where you left them.
- Friends join through the game's one online address; there is no address to type. A world hosted inside your own game can't be reached by friends elsewhere. When no world is running at the online address, joining fails with "Could not reach the host". Other refusals: "Wrong invite code.", a full world (6 colonies), or a different game version (the message says who needs to update: you, or the host when your version is newer). Multiplayer needs an internet connection. What is sent: your username, civilization name, a proof made with your install's key (the key itself stays on your PC) and your moves. The save file stays with the host.
- "Waiting for the server..." (or "the host") means the game is waiting to hear from it; the world goes on when it answers. After 20 seconds the game says the connection is lost: join again from Recent worlds.
- "Host as a server" runs the picked world in the background on this PC, with no window, then joins it. It keeps running while you are on the title screen, so the world goes on while you are away from it; this PC must stay on. Friends elsewhere still need the game's online address (see above). The world's own first colony is the server's admin: its Players panel has the host's buttons plus "Add another PC" on its own row and "Stop server" (press again on "Stop for everyone?"; it saves the world and disconnects everyone, who see "The server was stopped."). A world running as a server can't be opened from Select World: picking it says it is running as a server and offers "Join the Server". In the pause menu the admin can choose "Leave (server keeps running)" or "Stop server & Leave". If a server this game started is still running when you quit the game, choose "Stop it" or "Keep it running". Quitting never stops a server you only joined.
- Another player's hero and name show in their own colour only while that hero is in your sight. Every colony plants a flag in its owner's colour behind its landing crate; another colony's flag shows once you have explored that spot. The "<n>/6 online" chip on the HUD (click it) and the "Players" button (People screen and Colony overview) open the Players panel: one row per player with colour, name, "(you)", civilization, ping (bars and milliseconds: green under 100 ms, yellow under 250, red from 250; the host's row shows "Host" there, offline rows show none) and Online, Offline or Banned, all in line. Hold Tab for a quick player list: the world name, how many are online, each player's ping, a red "waiting" mark on a player the world is waiting for, and offline colonies dimmed. Notes pop up: "<name> joined", "<name> left", "<name> was removed by the host".
- What you can see of other colonies: their buildings, fields, roads and fires only on land you have explored, and their colonists and hero only while they are in your sight. Their storage, research and trade are their own.
- Land: you cannot build inside another player's colony land ("that land belongs to the <civilization>"). New players land 300 to 600 tiles from the nearest colony (never closer than 250 tiles to any colony, farther out if no spot fits), clear of the computer civilizations.
- Leaving or losing the connection: your hero leaves the world (keeping his pack) but your colony stays and keeps running: colonists work, eat and sleep while you are away. Back within 5 minutes, your hero stands where he left; after that he starts at home, beside your campfire or houses. After more than half a game day away, a card "While you were away" shows how many days passed, who was born, who died and of what, who moved in, what was built and researched, and the offers and letters that wait for you; Close or Esc puts it away. The town log on the People screen has a line for every death. The host's "Save & Quit to Title" saves and closes the world for everyone ("The host closed the world."). If others are online, the host confirms with "Save & Quit" or chooses "Cancel". A guest's "Leave" takes only that guest out. The host keeps the save. Creatures hunt only online players' heroes (an offline hero is out of the world), but they can attack colonists of any colony, an offline player's too. If the players' games ever fall out of step, the game reloads the host's world by itself.
- Time in a shared world: pause, speed and difficulty apply to everyone. The host (or a server's admin) changes them at once. When a guest pauses, speeds up or changes the difficulty, the host (on a server, its admin) gets a card "<name> asks to pause the world" (or set the speed, or the difficulty) with Allow and Deny; it waits 30 seconds. A guest's resume or slow-down happens at once. The Esc menu does not pause a shared world: it is titled "Menu" and says "The world keeps running in multiplayer." The night can't be skipped in a shared world: it runs at the world's speed, and Sleep (Z) there only says "Sleep is single player only: in a shared world the night can't be skipped." The host can type /sun on to give the world the real sun from the next dawn: from then each colony's day and night follow its own longitude, so the daylight sweeps around the planet once a day. It can't be undone. Cheat commands are host only ("Only the host can use cheats in multiplayer."); /help and /seed work for everyone.
- Kick and ban (host's Players panel): Kick removes an online player now; they see "You were kicked.", their colony stays and they can rejoin. Ban asks first ("Ban for good?": "Press again to ban <name> for good. Their colony stays."); the banned player sees "You were banned from this world.", can never join it again, and that world's Rejoin row is removed from their list. The panel also shows the invite code with Copy, and "New invite code": a new code stops the old one for new players; everyone with a colony there can still rejoin. Banning also makes a new invite code, so friends who have not joined yet need the new one.
- Moving a colony to a new PC: the host presses "Move to a new PC" on that player's row to get a one-time claim code (Copy, Cancel). The player types it in the Claim code box on the Multiplayer page and joins. It works once, for 24 hours; after that the old PC can't play that colony ("The host moved your colony to another PC."). A bad code says "Wrong claim code. Check it, or ask the host for a new one (each code works once)." or "That claim code has expired. Ask the host for a new one." The host's own colony can't be moved this way. "Add another PC" on a player's row makes a one-time link code instead: typed the same way, it adds the other PC, and after that both PCs can play the colony, but not at the same time (linked PCs are listed with Remove). On a server the admin can link its own colony this way too.
- Players list with ping: in multiplayer, hold Tab to see every player in the world: colour, name, civilization, signal bars and ping in ms, and "waiting" next to anyone the world is waiting for. It hides when you let go. To open People in multiplayer, press 4 or click People on the menu bar. In single player, Tab also toggles slot 4.
- There is no chat box: players talk by letters, and a letter has to be carried. The T console only runs commands (anything else is "Unknown command").
- Letters and couriers (multiplayer only): press L and pick Letters. Write up to 280 characters of plain text to another player's colony; you can add a gift of up to 20 of one of these from your storage: logs, stone, food, wheat, wool, meat, bread, coal, iron ore (the goods leave your storage when the courier sets off). One of your colonists becomes the courier and walks the letter there: about 53 s per 100 tiles, so a neighbour 250 to 300 tiles away gets it in about 2 to 3 minutes at normal speed, more on a winding route. You can have 3 couriers on the road at once, and a colony needs more than one colonist to send one. Letters reach a player who is offline too; they read it when they come back. Each player keeps their last 50 letters.
- A courier is easy to spot: a colonist in a courier's outfit with a letter satchel and a small pennant in the sending colony's colour, labelled "Courier" with the sending colony's name, and an envelope in that colour on the map and minimap. Everyone who sees a courier can see where it is from; only the sender and the recipient see where it is going. Other players' couriers show only while they are within your sight.
- Letter notes: "Your courier left for <name>'s colony" (" with 20 logs" when it carries a gift), "A letter from <name> arrived (L to read)", "<name> sent you 20 logs" (if your storage is full: "K fit in storage, M went back" or "none fit in storage, so it all went back"; what doesn't fit rides back home with the courier), "Your courier is back from <name>'s colony". Sending too fast says "Slow down: one letter every 10 seconds." (3 letters at once, then one every 10 seconds).
- With PvP on, another player's soldiers standing near a courier's road can stop it: the letter and any gift are lost (on Hard the courier dies; otherwise it is knocked out and walks home). The sender sees "Your courier to <name> never arrived." and the soldiers' owner sees "Your soldiers stopped a courier from <name>'s colony."
- The in-game helper only knows how many letters you have, who they are to or from, whether they arrived and what gift they carried; it never sees what a letter says, and never sees other players' letters.
- PvP (fighting other players): the "Host a world" column has a toggle for "PvP: On" (the default) or "PvP: Off". The choice is saved with the world, and "Host as a server" uses it too. With PvP on, soldiers can fight other players' soldiers and attack their colonies; New colonies are protected for their first 2 days. Peaceful worlds always have PvP off.
- Deals between players: press L, pick Players, choose a player and press "Offer a deal". Each side can give one kind of goods (logs, stone, food, wheat, wool, meat, bread, coal, iron ore), a copy of its map, or both. The map copy shows what is explored now, not what is explored later. The offer goes by courier and waits 3 game days (while the other player is offline its time stands still, so it waits until they are back); the other player accepts, declines or sends a counter-offer. Nothing leaves your storage until they say yes; then couriers carry both sides' goods, which can be lost on the road. You can have 3 open offers.
- Peace and alliance between players: in the Players panel press "Offer peace" (shown when there is a fight to end) or "Offer alliance". The other player must be online when you offer, and the offer stands for 1 day; if they leave, it waits until they are back. Peace: you can't harm each other, and gates stay shut. Alliance: the same, and gates open for each other's soldiers. "Break" ends it: it still holds for 1 more day and everyone is told.

## Running a server for friends (the host kit)

- The host kit is a folder named host with small .cmd files. It runs one world all the time on a Windows 10 or 11 PC that stays on, for up to 6 colonies. The PC needs the same game version as the players. "Host as a server" in the game also runs a world while your PC is on, but friends elsewhere can only reach either one through the tunnel and address below.
- Start: double-click Start Server.cmd. The first time it asks for the game file, the world and the address friends use. When it says "The server is up. Invite code: XXXX-XXXX", send friends the code and leave the window open. If the server crashes it starts again by itself.
- Stop: Stop Server.cmd saves the world and closes it. Always stop it this way; pulling the plug can lose the last 3 minutes. Status.cmd shows if it runs, the invite code and the backups. Change Game Or World.cmd changes the game file, world or address. Start With Windows.cmd starts it with the PC.
- Friends reach the PC through a free Cloudflare Tunnel that the host sets up once; HOST.md in the kit has the steps. "This server does not know the address you joined through" means the host must add that address with Change Game Or World.cmd. The game has no box for an address: friends start ProjectColony.exe with -- --mp-url=wss:// and the address, or they reach the game's own online address instead.
- Backups are made every 30 minutes while people play, on the same PC: the newest 12, plus the last one of each day for 2 weeks. To go back: stop the server, run Restore Backup.cmd, pick one and start again. The world from before the restore is kept too. A friend who first joined after that backup types the invite code again and starts new.
- To update: stop the server, update the game on that PC, start the server, then friends update. Never run the same world on two PCs.

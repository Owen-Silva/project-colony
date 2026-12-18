**New in v0.2.5: updates that finish on a slow connection**

**Get v0.2.5 by hand once**
- **Anyone on v0.2.4 or older: download v0.2.5 once from this page** (ProjectColony-windows.zip or ProjectColony-macos.zip below). The **Update** button in those versions gave up after 60 seconds, so on a slower connection it could never finish. From v0.2.5 on, the game updates itself.
- **Your saves carry over.** Everyone needs v0.2.5 to play together: v0.2.4 and v0.2.5 can't join each other's worlds.

**Updates that finish**
- **No more giving up after 60 seconds:** the update now comes in pieces of up to 8 MB. When the connection drops or stalls (no new data for 45 seconds), it keeps what already arrived and tries again by itself after a short wait. It only stops after 6 tries in a row that bring nothing new.
- **Retry goes on where it stopped:** if it does stop, the **Retry** button carries on from what it already has instead of starting over.
- The update card shows how far along it is (for example "45.1 of 126.2 MB") and the speed, and while it waits to try again it says so and how many MB it keeps.
- **A damaged download is never installed:** the whole file is still checked (checksum) before it is installed. If it doesn't match, it is thrown away and the game you have stays as it is. An error page from the download server is never saved as part of the game file.
- The failed message is short, in plain words, and wraps cleanly in a few lines instead of covering the health bar.
- If the check for a new version gets no answer, the game tries again in 1, 2, 5, then 10 minutes instead of waiting 30, so it still finds the update that session.

**Joining a friend**
- If your game is too old to update itself (v0.2.4 or older) and you join a friend on v0.2.5, the game tells you: "Version mismatch: download 0.2.5 once from github.com/Owen-Silva/project-colony/releases/latest (your 0.2.4 can't update itself)."

**Earlier**
- v0.2.4: one way to place buildings everywhere, outposts that unlock with Logistics, Add crew that takes anyone idle, survivable Chill nights, public builds that buy their own materials, a balanced tax start at the charter, and a frozen friend dropped after 10 seconds in multiplayer.
- v0.2.3: bridges, docks, harbours and airports with boat and plane lines, outposts on land away from home, freight companies (citizens worlds) and family storage.
- v0.2.2: your Storage can always be rebuilt, even after it burned down with the crate full and no logs left.
- v0.2.1: the modern army (16 research topics from gunpowder to heavy armour, new soldiers, vehicles and modern defences, an arms market), borrowing, officials and state companies, smoother multiplayer and skipping the night together.
- v0.2.0: the army (Barracks, squads, defences, bandit raids, PvP on multiplayer worlds), goal cards, letters, worlds of 8 to 14 biomes with oceans, swimming and fog.
- v0.1.10: multiplayer (your own colony in a shared world, Join a Friend and Rejoin on the Multiplayer page) and a backup of each world for its last 7 in-game days.
- v0.1.9: the helper (press **F4** to ask how the game works; up to 150 questions a day; needs an internet connection; answers come from an AI and can be wrong).
- v0.1.8: recorded sound effects for every action plus ambient sound (Options > Sound has a slider and switch per group), public and private buildings at a glance in citizens worlds, the Works crew list (**G** > Works crew), laws that work (work day, night work, petitions, bounties) and Who works here on public buildings.
- v0.1.7: updates fixed on PCs where the update check failed with a certificate error; the title screen shows the version.
- v0.1.6: self-running citizens (families who work, build their own homes and trade at a noon market while you run the government with **G** and **Tab**), a bigger landing party, the Town Hall and town charter, other civilizations on the map and a Trade News tab.
- v0.1.5: sleep through the night (**Z**), an off-hand slot for the building you held before (**F**), delete waypoints plus a Home marker back to your landing site, your coordinates after researching **Surveying**, and smoother mornings with no stutter at dawn.
- Music: calm songs play now and then while you build, with quiet gaps between them.

**Project Colony v0.2.5, early playtest build, for Windows and Mac.** Land on a frontier planet, keep your first settlers alive, and grow a camp into an industrial town: houses and families, farms and ranches, sawmills, smelters, power and machine shops, research, roads, trade with other civilizations, and an army, from spears to tanks, to defend it.

**How to play on Windows**
1. Download **ProjectColony-windows.zip** below and unzip it anywhere.
2. Double-click **ProjectColony.exe**. Nothing to install.
3. If Windows says "Windows protected your PC", click **More info**, then **Run anyway** (the game isn't signed with a paid certificate).

**How to play on Mac** (Apple Silicon with macOS 13 or newer, or Intel with macOS 11 or newer)
1. Download **ProjectColony-macos.zip** below. It unzips to **Project Colony.app**.
2. Move **Project Colony.app** to your **Applications** folder (in-game updates only work from there), then double-click it.
3. The first time, macOS says it can't verify the app (the game isn't checked by Apple). Click **Done**, then open **System Settings > Privacy & Security**, scroll down and click **Open Anyway** (and enter your Mac password). After that it opens normally.

**Updates:** when you're online the game checks this page for a newer version and shows an **Update** button. It installs the new version and keeps your saves. Players on v0.2.4 or older download this version once by hand from this page; after that, the game updates itself.

This is an early build: expect bugs and missing features. Not meant for children under 13.

Files: `ProjectColony-windows.zip` (the game for Windows, for people); `ProjectColony-v0.2.5-windows.zip` (the same zip with the version in its name); `ProjectColony.exe` and `ProjectColony.exe.sha256` (used by the in-game updater on Windows); `ProjectColony-macos.zip` (the game for Mac, for people); `ProjectColony-v0.2.5-macos.zip` (the same zip with the version in its name); `ProjectColony-macos.zip.sha256` (used by the in-game updater on Mac).

**Music credits** (thank you!): 'Solace' by Scott Buckley - released under CC-BY 4.0. www.scottbuckley.com.au; 'Meadow Thoughts' by écrivain (CC0, https://opengameart.org/content/meadow-thoughts); 'November Snow' by The Cynic Project (CC0, pixelsphere.org / cynicmusic.com); 'Underwater Theme' by Cleyton RX (CC0, https://opengameart.org/content/underwater-theme).

**Sound credits** (thank you!): every sound effect is a CC0 recording, from Kenney (kenney.nl) and Freesound and OpenGameArt authors; the full list is in game/audio/sfx/CREDITS.md on this repo.

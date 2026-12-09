# Project Colony sound list (final recorded set)

Every sound id the game plays, grouped by its volume group (bus). All 59 ids are now **recordings**: no sound is made in code any more (Owen: "the non code ones are good ... they all need to have like the same style"). Files: `_final/out/` (92 OGG Vorbis files, 3.50 MB). Machine-readable contract with per-id `db` / `p` and the reason for each: `_final/final.json`. Listen page: `final.html`.

What changed in this pass:

- The 16 synth ids (12 UI, pickup, deposit, hero_knockout, hero_respawn) and the 4 alert chimes now use recordings: Kenney RPG Audio (book, cloth, leather, metal latch), Kenney Impact Sounds (wood / plank taps) and Kenney Music Jingles (pizzicato strings for knockout, respawn and the alerts), so the UI and the alerts share one warm wood-paper-pluck palette.
- Every file went through one chain: mono 44.1 kHz (loops stereo), lead silence <= 5 ms, 40 Hz high-pass, a high shelf / low-pass only on bright outliers (noted per file in `orig`), gain to the group target, alimiter for at most ~3 dB (beyond that the file sits lower and `db` makes up the shortfall), tail trimmed at -60 dB re peak, then the same 20 ms linear fade-out, OGG Vorbis q4, re-measured after encoding (true peak <= -1.0 dBTP).
- Ids with several takes (`<id>_1..N.ogg`) have takes within 1 LU and similar brightness; the game picks one at random.
- Ambience beds are 22 s stereo loops with a 1.5 s equal-power crossfade; seams checked (no click above the file's own transients).
- colonist_down stays an alias of hero_knockout (same file, Citizens bus).

Metrics:

- One-shots: **M100** = the loudest 100 ms K-weighted window (BS.1770 momentary loudness at 100 ms), in LUFS.
- Loops: **integrated loudness** (BS.1770 gated), in LUFS. dBTP = 4x oversampled true peak. Centroid = power-weighted spectral centroid in Hz. Tail = time from the loudest point to -60 dB re peak.

Targets (before the per-id `db`):

- UI -24, Alerts -20, Hero actions -18, Creatures -18, Citizens -20, Ambience one-shots -22 (all M100).
- Ambience loops -30 integrated.

Music reference (game/audio/music, integrated / true peak): meadow_thoughts.ogg -18.0 LUFS / -2.4 dBTP, november_snow.ogg -18.0 LUFS / -1.1 dBTP, solace.ogg -18.0 LUFS / -4.5 dBTP, underwater_theme.ogg -18.0 LUFS / -6.1 dBTP. All four sit at -18.0 LUFS, so the targets need no offset.

## UI

| id | fires on | was on picks page | file(s) | source | licence | loud | dBTP | dur | centroid | tail |
|---|---|---|---|---|---|---|---|---|---|---|
| ui_cancel | a site cancelled or a deconstruct ordered | new (page had synth only) | ui_cancel.ogg | [cloth2.ogg (Kenney RPG Audio pack)](https://kenney.nl/assets/rpg-audio) by Kenney (kenney.nl) | CC0 1.0 | -24.1 | -8.3 | 0.35 s | 680 | 260 ms |
| ui_click | any menu button pressed | new (page had synth only) | ui_click.ogg | [impactWood_light_000.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl) | CC0 1.0 | -24.1 | -6.6 | 0.15 s | 385 | 90 ms |
| ui_close | a menu / panel closes (Esc, Done, Back) | new (page had synth only) | ui_close.ogg | [bookClose.ogg (Kenney RPG Audio pack)](https://kenney.nl/assets/rpg-audio) by Kenney (kenney.nl) | CC0 1.0 | -24.1 | -7.0 | 0.17 s | 595 | 150 ms |
| ui_deny | can't do it: can't afford, blocked placement, locked menu | new (page had synth only) | ui_deny.ogg | [impactWood_medium_002.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl) | CC0 1.0 | -24.0 | -7.7 | 0.26 s | 255 | 180 ms |
| ui_open | a menu / panel opens (Build, Research, Economy, Trade, Army, pause, Options) | new (page had synth only) | ui_open.ogg | [bookOpen.ogg (Kenney RPG Audio pack)](https://kenney.nl/assets/rpg-audio) by Kenney (kenney.nl) | CC0 1.0 | -24.1 | -6.7 | 0.17 s | 1223 | 140 ms |
| ui_pause | game paused / resumed | new (page had synth only) | ui_pause.ogg | [bookPlace1.ogg (Kenney RPG Audio pack)](https://kenney.nl/assets/rpg-audio) by Kenney (kenney.nl) | CC0 1.0 | -24.1 | -9.6 | 0.25 s | 877 | 170 ms |
| ui_place | a building site is laid out | new (page had synth only) | ui_place.ogg | [impactPlank_medium_000.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl) | CC0 1.0 | -24.0 | -8.4 | 0.40 s | 172 | 180 ms |
| ui_road | a road tile laid | new (page had synth only) | ui_road_1.ogg, ui_road_2.ogg, ui_road_3.ogg | [footstep01.ogg (Kenney RPG Audio pack)](https://kenney.nl/assets/rpg-audio) by Kenney (kenney.nl); [footstep05.ogg (Kenney RPG Audio pack)](https://kenney.nl/assets/rpg-audio) by Kenney (kenney.nl); [footstep06.ogg (Kenney RPG Audio pack)](https://kenney.nl/assets/rpg-audio) by Kenney (kenney.nl) | CC0 1.0 | -24.0 / -23.9 / -24.1 | -7.6 / -5.2 / -7.2 | 0.11 s / 0.13 s / 0.14 s | 373 / 386 / 376 | 100 ms / 120 ms / 130 ms |
| ui_speed | game speed changed (1x-3x) | new (page had synth only) | ui_speed.ogg | [metalClick.ogg (Kenney RPG Audio pack)](https://kenney.nl/assets/rpg-audio) by Kenney (kenney.nl) | CC0 1.0 | -23.9 | -7.5 | 0.20 s | 1791 | 120 ms |
| ui_tab | a tab or build category changed | new (page had synth only) | ui_tab_1.ogg, ui_tab_2.ogg, ui_tab_3.ogg | [bookFlip1.ogg (Kenney RPG Audio pack)](https://kenney.nl/assets/rpg-audio) by Kenney (kenney.nl); [bookFlip2.ogg (Kenney RPG Audio pack)](https://kenney.nl/assets/rpg-audio) by Kenney (kenney.nl); [bookFlip3.ogg (Kenney RPG Audio pack)](https://kenney.nl/assets/rpg-audio) by Kenney (kenney.nl) | CC0 1.0 | -24.1 / -24.6 / -24.1 | -5.1 / -2.3 / -2.3 | 0.18 s / 0.28 s / 0.22 s | 3764 / 3393 / 4215 | 120 ms / 240 ms / 190 ms |
| ui_toggle | a switch or checkbox flipped | new (page had synth only) | ui_toggle.ogg | [metalLatch.ogg (Kenney RPG Audio pack)](https://kenney.nl/assets/rpg-audio) by Kenney (kenney.nl) | CC0 1.0 | -23.9 | -7.3 | 0.24 s | 2864 | 140 ms |
| ui_waypoint | a waypoint placed | new (page had synth only) | ui_waypoint.ogg | [impactGeneric_light_000.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl) | CC0 1.0 | -24.1 | -6.5 | 0.16 s | 594 | 80 ms |

## Hero actions

| id | fires on | was on picks page | file(s) | source | licence | loud | dBTP | dur | centroid | tail |
|---|---|---|---|---|---|---|---|---|---|---|
| building_collapse | a building is torn down or burns down (wood crash + rubble) | r2 | building_collapse.ogg | [Bakers house collapse](https://freesound.org/people/DasWaff/sounds/721600/) by DasWaff | CC0 1.0 | -18.1 | -7.7 | 3.92 s | 702 | 2010 ms |
| chop | each axe hit on a tree (hero; citizens play it faintly) | r1+r3 | chop_1.ogg, chop_2.ogg, chop_3.ogg | [Wood - Chopping 1](https://freesound.org/people/ldezem/sounds/386223/) by ldezem; [chop.ogg (Kenney RPG Audio pack)](https://kenney.nl/assets/rpg-audio) by Kenney (kenney.nl) | CC0 1.0 | -19.9 / -20.1 / -19.9 | -2.6 / -2.4 / -6.3 | 0.32 s / 0.40 s / 0.22 s | 2481 / 1583 / 1691 | 300 ms / 350 ms / 170 ms |
| deposit | the pack emptied into a crate / storage | new (page had synth only) | deposit.ogg | [dropLeather.ogg (Kenney RPG Audio pack)](https://kenney.nl/assets/rpg-audio) by Kenney (kenney.nl) | CC0 1.0 | -18.0 | -2.1 | 0.34 s | 185 | 210 ms |
| harvest_crop | each cut at a ripe crop (sickle through stalks) | r2 | harvest_crop_1.ogg, harvest_crop_2.ogg, harvest_crop_3.ogg | [Harvest Sounds.wav](https://freesound.org/people/wobesound/sounds/488378/) by wobesound | CC0 1.0 | -18.9 / -19.0 / -19.1 | -1.4 / -1.7 / -2.1 | 0.66 s / 0.66 s / 0.71 s | 2906 / 3526 / 3757 | 610 ms / 490 ms / 670 ms |
| mine_rock | each pick hit on a boulder, rock tile or ore (hero; citizens faintly) | r1 (+ more takes from the same Kenney set) | mine_rock_1.ogg, mine_rock_2.ogg, mine_rock_3.ogg | [impactMining_000.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl); [impactMining_001.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl); [impactMining_003.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl) | CC0 1.0 | -18.0 / -18.0 / -18.1 | -5.2 / -4.7 / -3.1 | 0.81 s / 0.75 s / 0.78 s | 108 / 137 / 132 | 540 ms / 500 ms / 570 ms |
| pick_bush | each pull at a berry bush (leaf rustle) | r2 | pick_bush.ogg | [Game Rustle Leaves](https://freesound.org/people/Fupicat/sounds/538152/) by Fupicat | CC0 1.0 | -18.1 | -7.4 | 0.51 s | 2916 | 490 ms |
| pickup | an item picked up into the pack | new (page had synth only) | pickup.ogg | [handleSmallLeather.ogg (Kenney RPG Audio pack)](https://kenney.nl/assets/rpg-audio) by Kenney (kenney.nl) | CC0 1.0 | -19.4 | -1.6 | 0.29 s | 858 | 150 ms |
| rock_break | a boulder / rock splits into chunks | r1 | rock_break.ogg | [Rock destroy](https://freesound.org/people/Bertsz/sounds/524312/) by Bertsz | CC0 1.0 | -17.9 | -5.7 | 1.21 s | 837 | 940 ms |
| step_grass | hero footstep on grass, forest floor, dirt, farmland | r1 (+ more takes from the same Kenney set) | step_grass_1.ogg, step_grass_2.ogg, step_grass_3.ogg, step_grass_4.ogg | [footstep_grass_000.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl); [footstep_grass_001.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl); [footstep_grass_002.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl); [footstep_grass_004.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl) | CC0 1.0 | -20.0 / -20.0 / -20.0 / -20.1 | -3.0 / -4.9 / -2.9 / -1.9 | 0.17 s / 0.15 s / 0.18 s / 0.13 s | 473 / 739 / 692 / 530 | 120 ms / 140 ms / 140 ms / 110 ms |
| step_rock | hero footstep on rock, mountain, road | same Kenney set as page r1 | step_rock_1.ogg, step_rock_2.ogg, step_rock_3.ogg, step_rock_4.ogg | [footstep_concrete_001.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl); [footstep_concrete_002.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl); [footstep_concrete_003.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl); [footstep_concrete_004.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl) | CC0 1.0 | -21.1 / -21.2 / -21.2 / -21.2 | -2.5 / -1.7 / -2.9 / -2.8 | 0.08 s / 0.08 s / 0.07 s / 0.08 s | 326 / 335 / 230 / 240 | 70 ms / 70 ms / 50 ms / 50 ms |
| step_sand | hero footstep on sand / gravel | r3 | step_sand_1.ogg, step_sand_2.ogg, step_sand_3.ogg, step_sand_4.ogg | [Hiking Boot Footsteps on Gravel](https://freesound.org/people/Fission9/sounds/521588/) by Fission9 | CC0 1.0 | -19.8 / -19.8 / -19.9 / -19.8 | -4.3 / -2.2 / -4.4 / -4.4 | 0.37 s / 0.36 s / 0.33 s / 0.36 s | 897 / 1115 / 982 / 1427 | 300 ms / 290 ms / 290 ms / 310 ms |
| step_snow | hero footstep on ice / snow | same Kenney set as page r1 | step_snow_1.ogg, step_snow_2.ogg, step_snow_3.ogg, step_snow_4.ogg | [footstep_snow_001.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl); [footstep_snow_002.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl); [footstep_snow_003.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl); [footstep_snow_004.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl) | CC0 1.0 | -18.1 / -18.0 / -18.1 / -18.0 | -4.4 / -3.8 / -2.0 / -2.9 | 0.19 s / 0.19 s / 0.19 s / 0.19 s | 304 / 261 / 315 / 284 | 170 ms / 170 ms / 170 ms / 170 ms |
| step_water | hero footstep in shallow water (splash) | r3 | step_water_1.ogg, step_water_2.ogg, step_water_3.ogg, step_water_4.ogg | [Splashing Footsteps Shallow Water](https://freesound.org/people/ChristopherJngs/sounds/861369/) by ChristopherJngs | CC0 1.0 | -18.0 / -18.0 / -18.1 / -17.8 | -4.4 / -2.6 / -2.5 / -4.7 | 0.54 s / 0.57 s / 0.58 s / 0.54 s | 1704 / 1662 / 1773 / 1641 | 230 ms / 260 ms / 400 ms / 380 ms |
| swing | the hero swings a weapon (whoosh) | r1 | swing.ogg | [Whoosh](https://freesound.org/people/qubodup/sounds/60013/) by qubodup | CC0 1.0 | -18.0 | -8.4 | 0.43 s | 384 | 370 ms |
| tree_fall | a felled tree creaks and crashes down | r2 | tree_fall.ogg | [Big Tree Fall in Forest](https://freesound.org/people/Kinoton/sounds/494071/) by Kinoton | CC0 1.0 | -18.1 | -3.0 | 4.00 s | 977 | 1450 ms |

## Ambience

| id | fires on | was on picks page | file(s) | source | licence | loud | dBTP | dur | centroid | tail |
|---|---|---|---|---|---|---|---|---|---|---|
| amb_birds | daytime bird calls, now and then (more at dawn) | r1 | amb_birds.ogg | [bird chirps5.wav](https://freesound.org/people/keweldog/sounds/184870/) by keweldog | CC0 1.0 | -22.0 | -15.2 | 2.54 s | 2614 | 1850 ms |
| amb_burn | a building on fire, louder as the camera gets closer (ambience.gd) | r2 of old amb_fire card | amb_burn.ogg | [Fire Large Roar And Hiss With Crackles.mp3](https://freesound.org/people/theoneandtruelybitch/sounds/698209/) by theoneandtruelybitch | CC0 1.0 | -30.0 | -15.9 | 22.00 s | 220 | loop |
| amb_day | day bed (ambience.gd), crossfades with amb_night at dusk and dawn | r1 of old amb_wind card | amb_day.ogg | [Looping Gentle Wind Ambience on an Open Desert Plain.wav](https://freesound.org/people/dhallcomposer/sounds/697217/) by dhallcomposer | CC0 1.0 | -30.1 | -18.1 | 22.00 s | 677 | loop |
| amb_fire | crackle near a lit campfire, louder as the camera gets closer (ambience.gd) | r2 of old amb_campfire card | amb_fire.ogg | [Campfire 2_01.aif](https://freesound.org/people/bobv2/sounds/400900/) by bobv2 | CC0 1.0 | -31.1 | -1.6 | 22.00 s | 1738 | loop |
| amb_night | night bed, crickets (ambience.gd), crossfades with amb_day at dusk and dawn | r2 of old amb_crickets card | amb_night.ogg | [AMBIENCE NIGHT FIELD CRICKET 01.wav](https://freesound.org/people/sengjinn/sounds/175020/) by sengjinn | CC0 1.0 | -30.0 | -21.4 | 22.00 s | 6137 | loop |
| amb_owl | an owl now and then at night | r3 | amb_owl.ogg | [owl_hooting_000102_0145S3 002-070 000-002 068-074.wav](https://freesound.org/people/Gerent/sounds/558396/) by Gerent | CC0 1.0 | -21.9 | -16.6 | 3.51 s | 392 | 2300 ms |
| amb_rain | rain during a storm | r3 | amb_rain.ogg | [Rain_06.wav](https://freesound.org/people/Q.K./sounds/56311/) by Q.K. | CC0 1.0 | -30.0 | -18.3 | 22.00 s | 3018 | loop |
| amb_temperate | biome bed for temperate land (ambience.gd biome_bed(), the one biome hook today) | r3 of old amb_wind card | amb_temperate.ogg | [LateSummer quiet woods and Leaves and Wind SEPTEMBER 13 2022.WAV](https://freesound.org/people/kvgarlic/sounds/669113/) by kvgarlic | CC0 1.0 | -30.0 | -18.0 | 22.00 s | 1605 | loop |
| amb_thunder | thunder rolls during a storm | r2 | amb_thunder.ogg | [Distant Thunder 4](https://freesound.org/people/Fission9/sounds/581125/) by Fission9 | CC0 1.0 | -22.1 | -9.5 | 5.99 s | 300 | 5150 ms |
| amb_water | lapping water when the camera is near a lake / river | r3 | amb_water.ogg | [Water_Lapping_River.wav](https://freesound.org/people/ceich93/sounds/318064/) by ceich93 | CC0 1.0 | -30.0 | -8.0 | 22.00 s | 2127 | loop |
| amb_wind | storm wind, with amb_rain during a storm (ambience.gd) | r1 of old amb_storm_wind card | amb_wind.ogg | [Wind in the Trees, Storm 3](https://freesound.org/people/timsc/sounds/204239/) by timsc | CC0 1.0 | -30.0 | -19.7 | 22.00 s | 1846 | loop |

## Creatures

| id | fires on | was on picks page | file(s) | source | licence | loud | dBTP | dur | centroid | tail |
|---|---|---|---|---|---|---|---|---|---|---|
| arrow_shot | an archer looses an arrow (bow twang + whoosh) | r1 | arrow_shot.ogg | [Arrow  Loose.wav](https://freesound.org/people/saturdaysoundguy/sounds/394185/) by saturdaysoundguy | CC0 1.0 | -18.4 | -1.4 | 0.34 s | 2873 | 330 ms |
| bandit_shout | a bandit war party charges (distant war cry) | r1 | bandit_shout.ogg | [Middle Ages War Cry 3.wav](https://freesound.org/people/joelcarrsound/sounds/521831/) by joelcarrsound | CC0 1.0 | -18.1 | -7.9 | 1.99 s | 1125 | 1120 ms |
| creature_down | a creature or unit dies / goes down (body thud) | r3 | creature_down.ogg | [impactSoft_heavy_000.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl) | CC0 1.0 | -18.0 | -5.6 | 0.52 s | 96 | 340 ms |
| grazer_call | a grazer / sheep bleats now and then (wild herds and ranch pens) | r2 | grazer_call_1.ogg, grazer_call_2.ogg, grazer_call_3.ogg | [sheep bleat outdoors](https://freesound.org/people/Yuval/sounds/210511/) by Yuval | CC0 1.0 | -18.0 / -18.0 / -18.0 | -8.6 / -8.6 / -7.0 | 1.18 s / 1.14 s / 1.20 s | 1545 / 1425 / 1331 | 880 ms / 910 ms / 980 ms |
| grazer_flee | a herd bolts (hooves) when one is hit | r1 | grazer_flee.ogg | [Horses running final.wav](https://freesound.org/people/C-V/sounds/583261/) by C-V | CC0 1.0 | -17.9 | -2.5 | 2.00 s | 148 | 1180 ms |
| hero_hurt | the hero takes damage (grunt / impact) | r1 | hero_hurt.ogg | [Voice_AdultMale_PainGrunts_09.wav](https://freesound.org/people/MrFossy/sounds/547209/) by MrFossy | CC0 1.0 | -17.9 | -7.2 | 0.29 s | 1602 | 200 ms |
| hero_knockout | the hero is knocked out (low falling tone) | new (page had synth only) | hero_knockout.ogg | [Pizzicato jingles/jingles_PIZZI07.ogg (Kenney Music Jingles pack)](https://kenney.nl/assets/music-jingles) by Kenney (kenney.nl) | CC0 1.0 | -17.9 | -10.4 | 1.32 s | 365 | 610 ms |
| hero_respawn | the hero gets back up (soft rising tone) | new (page had synth only) | hero_respawn.ogg | [Pizzicato jingles/jingles_PIZZI10.ogg (Kenney Music Jingles pack)](https://kenney.nl/assets/music-jingles) by Kenney (kenney.nl) | CC0 1.0 | -17.9 | -9.2 | 0.78 s | 392 | 650 ms |
| hit_flesh | a creature or unit takes a hit | r1 (+ more takes from the same Kenney set) | hit_flesh_1.ogg, hit_flesh_2.ogg, hit_flesh_3.ogg | [impactPunch_medium_000.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl); [impactPunch_medium_001.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl); [impactPunch_medium_003.ogg (Kenney Impact Sounds pack)](https://kenney.nl/assets/impact-sounds) by Kenney (kenney.nl) | CC0 1.0 | -18.0 / -18.0 / -18.0 | -6.1 / -6.3 / -6.7 | 0.31 s / 0.31 s / 0.31 s | 251 / 270 / 265 | 210 ms / 210 ms / 220 ms |
| rifle_shot | a rifle unit fires (distant musket crack) | r1 | rifle_shot.ogg | [Musket Shot.wav](https://freesound.org/people/mlsulli/sounds/234869/) by mlsulli | CC0 1.0 | -17.9 | -5.4 | 1.52 s | 786 | 850 ms |
| stalker_growl | a night stalker hunting nearby growls | r2 | stalker_growl.ogg | [Dog Growling Snarling Grumbling](https://freesound.org/people/qubodup/sounds/122183/) by qubodup | CC0 1.0 | -18.0 | -7.6 | 0.79 s | 323 | 690 ms |
| stalker_howl | distant howl when the first stalkers come out at night | r1 | stalker_howl.ogg | [Wolf howl](https://freesound.org/people/NaturesTemper/sounds/398430/) by NaturesTemper | CC0 1.0 | -17.9 | -10.7 | 3.95 s | 455 | 2770 ms |
| sword_clash | melee units clash (metal on metal) | r2+r3 | sword_clash_1.ogg, sword_clash_2.ogg | [Sword Clash](https://freesound.org/people/loudernoises/sounds/334169/) by loudernoises; [Sword Clash.wav](https://freesound.org/people/Bird_man/sounds/275159/) by Bird_man | CC0 1.0 | -18.1 / -18.1 | -3.9 / -16.5 | 0.51 s / 0.55 s | 4242 / 2702 | 350 ms / 530 ms |

## Citizens

| id | fires on | was on picks page | file(s) | source | licence | loud | dBTP | dur | centroid | tail |
|---|---|---|---|---|---|---|---|---|---|---|
| cit_anvil | a smith / smelter striking metal | r2 | cit_anvil.ogg | [Bing1.wav](https://freesound.org/people/BMacZero/sounds/96132/) by BMacZero | CC0 1.0 | -20.0 | -17.6 | 0.69 s | 2417 | 560 ms |
| cit_hammer | a citizen hammering on a construction site | r3 | cit_hammer_1.ogg, cit_hammer_2.ogg, cit_hammer_3.ogg | [Outside Hammer](https://freesound.org/people/sgrowe/sounds/342542/) by sgrowe | CC0 1.0 | -20.0 / -20.0 / -20.0 | -3.0 / -3.4 / -2.5 | 0.36 s / 0.38 s / 0.41 s | 236 / 320 / 248 | 350 ms / 360 ms / 390 ms |
| cit_hoe | hoeing / digging farmland | r3 | cit_hoe_1.ogg, cit_hoe_2.ogg | [Flat Hoe.mp3](https://freesound.org/people/TheBoulder3400/sounds/636098/) by TheBoulder3400 | CC0 1.0 | -20.1 / -20.1 | -13.4 / -13.3 | 0.55 s / 0.51 s | 3672 / 4090 | 480 ms / 490 ms |
| cit_saw | sawing at a sawmill / woodcutter | r2 | cit_saw.ogg | [Sawing wood](https://freesound.org/people/JappeHallunken/sounds/501316/) by JappeHallunken | CC0 1.0 | -20.1 | -10.4 | 0.94 s | 2129 | 390 ms |
| colonist_down | a citizen is knocked out (break_fx, positional) | alias of hero_knockout | alias of hero_knockout (hero_knockout.ogg) | [Pizzicato jingles/jingles_PIZZI07.ogg (Kenney Music Jingles pack)](https://kenney.nl/assets/music-jingles) by Kenney (kenney.nl) | CC0 1.0 | -17.9 | -10.4 | 1.32 s | 365 | 610 ms |

## Alerts

| id | fires on | was on picks page | file(s) | source | licence | loud | dBTP | dur | centroid | tail |
|---|---|---|---|---|---|---|---|---|---|---|
| alert_building | a building finishes construction (alerts.gd) | new (not on the page) | alert_building.ogg | [Pizzicato jingles/jingles_PIZZI03.ogg (Kenney Music Jingles pack)](https://kenney.nl/assets/music-jingles) by Kenney (kenney.nl) | CC0 1.0 | -20.0 | -11.8 | 1.14 s | 308 | 650 ms |
| alert_milestone | a colony milestone, e.g. a population mark (alerts.gd) | new (not on the page) | alert_milestone.ogg | [Pizzicato jingles/jingles_PIZZI02.ogg (Kenney Music Jingles pack)](https://kenney.nl/assets/music-jingles) by Kenney (kenney.nl) | CC0 1.0 | -19.9 | -10.8 | 0.94 s | 395 | 790 ms |
| alert_research | a research project completes (alerts.gd "Research complete") | new (not on the page) | alert_research.ogg | [Pizzicato jingles/jingles_PIZZI15.ogg (Kenney Music Jingles pack)](https://kenney.nl/assets/music-jingles) by Kenney (kenney.nl) | CC0 1.0 | -19.9 | -10.9 | 0.79 s | 364 | 640 ms |
| alert_trade | a caravan / trade deal is done, or trade opens (alerts.gd) | new (not on the page) | alert_trade.ogg | [Pizzicato jingles/jingles_PIZZI00.ogg (Kenney Music Jingles pack)](https://kenney.nl/assets/music-jingles) by Kenney (kenney.nl) | CC0 1.0 | -19.9 | -12.4 | 0.49 s | 433 | 360 ms |

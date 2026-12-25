extends Node
## Multiplayer session (lane lockstep): WebSocket transport, the join handshake and the status line around
## net/lockstep.gd (the turn engine).
## Host: listens on 127.0.0.1:PORT only; a Cloudflare Tunnel forwards wss://<DEFAULT_URL host> to it, so friends
## never touch a router (research/multiplayer-tunnel.md). Client: connects to url_from_args() (DEFAULT_URL, or
## --mp-url=... / COLONY_MP_URL for local tests) and sends hello {code, name, key}. The host checks the invite code,
## the game version and the name lock (names are tied to each install's secret player key), then lists the player
## in the next turn; after that turn every machine reloads from JSON and the joiner gets the host's save text.
## Messages are JSON text frames ("t" = kind; a frame without "t" is a turn bundle); the save travels as
## zstd-compressed binary chunks.
## MP-NET handshake (plan section 3): hello {proto, ver, code, key} -> who {known, name, civ}. A known key (it owns a
## colony here) gets welcome {slot, pid, name} at once, without the invite code. A new key needs the code, then sends
## names {name, civ}; the host checks them live (names_refused {field, why}) and locks key -> new colony in mp.json
## (net/world_mp.gd) when the welcome goes out. Slot = this connection, pid = the colony. A colony that finds no place to
## land (JOINSPREAD) is dropped: its joiner is refused with T_NO_LAND and every pid after it moves down one (fix13 #3,
## _on_landing_failed; MP_CONTRACT "A landing that fails"); otherwise a pid is never reused. Leaving or
## dropping takes the hero out of the world (player_offline); rejoining brings it back home (player_online).
## Host admin: kick (they can rejoin), ban (refused at hello), new invite code (known players still rejoin).
## Move to a new PC (claims): the host makes a one-time claim code for one colony (new_claim(pid); 8 characters like the
## invite code, 24 h of real time, a new one replaces it, cancel_claim(pid)); it lives in mp.json only and is never sent
## to anyone. A hello carrying it, hello {proto, ver, code, key, claim}, rebinds that colony to the new key (no invite
## code needed: the claim code is the stronger, one-colony proof), the old key lets go (refused afterwards: "moved to
## another PC") and the welcome is the colony's own (its names; plus "code" = the invite code, for Rejoin). A wrong,
## used or expired claim code is refused and the connection closes (one guess per connection, like the invite code).
## The host's colony can't be claimed; a banned key can't claim. Ownership data only: the sim and its hash never change.
## Ping (lane ping-list, PROTO 4): outside the lockstep stream. Every PING_EVERY_MS the host sends each active peer
## ping {ms} (its own clock), the peer echoes pong {ms}, and the host keeps a smoothed round trip per peer (net/ping.gd);
## the host then broadcasts pings {p: {"<pid>": ms}, late: [pid]} to every active peer. A client pings the host the same
## way for its own row (my_ping). "wait" also carries "pids" (who the world waits for). players_info() rows gain
## "ping" (ms, -1 = none: offline, the host's row, not measured yet) and "late". Never in the sim or the hash.
## Server mode + Link another PC (lane server-mode; PROTO stays 4, normal hosting is unchanged on the wire):
## `server = true` before start_host runs the world on this process without playing a colony (my_pid -1; the host's
## lockstep slot 0 has pid -1 and empty input; every colony, 0 included, starts offline). Colony 0 is then played by a
## client: this install's key (_host_kh) or a key linked to colony 0 gets pid 0 like any known key; that client is the
## admin: welcome gains "server": true (every client of a server) and "admin": true (colony 0), the host sends it
## admin_info {code, claims, links, pcs, banned} on welcome and on every roster/admin change, and it asks for admin ops
## with admin {op, pid, id} -> admin_result {op, why} (kick, ban, rotate_code, new_claim, cancel_claim, new_link,
## cancel_link, unlink, stop). Anyone else asking gets "Only the host can do that.". With nobody joining or playing,
## a server holds still (idle(): no turns) until someone joins.
## Links: new_link(pid) makes a one-time link code (as claims: 8 characters, 24 h, one use, mp.json only) that ADDS the
## joining key to that colony (hello "claim" carries it; the host tries move codes first, then link codes). One
## connection per colony: a colony opened on another PC drops the old connection ("Opened on another PC").
## Normal hosting refuses keys of colony 0 other than its own ("The host's colony is played on the host's PC.").
## WORLD requests (lane sm2-net): a client's pause / speed / difficulty / cheat / army change reaches the host as
## ls.request (resume and slowing down run at once). Normal hosting: world_request(pid, cmd) on the host, which answers
## grant(cmd, pid) / deny(cmd, pid); nothing new on the wire. Server: colony 0's run at once (the admin); anyone else's
## go to the admin as world_ask {id, pid, cmd}, so world_request fires on the admin client with the same grant / deny;
## its answer is admin {op: "grant"|"deny", pid, id} -> world_done {id, op, why} (why "" = done, else world_note(why)).
## The server runs the cmd it holds, never the admin's copy. With no admin online the request is dropped (a log line).
## One request waits per colony per type (a newer one replaces it) for ASK_SECONDS; world_requests() lists them.
## Lobby settings (host only, kept in mp.json with the world, MP_CONTRACT "Lobby settings"): "pvp" (default on). The
## sim default is on, so the host grants {"type": "pvp", "on": false} once at start when the world's setting is off,
## and set_pvp(on) grants {"type": "pvp", "on": on} only when the value changes. Single player never sends it.

signal attached(sim, first: bool)   # show this sim (first = we just joined; false = re-attach after a join round trip)
signal ended(why: String)           # the session is over (refused, host gone, connection lost)
signal status(text: String)         # connecting / waiting / desync lines (the join page and the in-game line)
signal need_names                   # client: the host does not know this key; call send_names(name, civ)
signal names_refused(field: String, why: String)   # client: pick again ("name" / "civ"); unconnected = ended(why)
signal world_request(pid: int, cmd: Dictionary)   # host: a player asked for a WORLD change (grant: grant(cmd))
signal roster_changed               # host: someone joined, left, was kicked or banned (players_info changed)
signal pings_changed                # a ping table went out (host) or arrived (client), or who the world waits for changed
signal admin_note(op: String, why: String)   # admin client (server mode): the host's answer to an admin op ("" = done)
signal stop_requested               # host (server mode): the admin asked to stop the server (main saves, then quits)
signal world_note(why: String)      # admin client (server mode): the server could not apply a WORLD answer (world_done)
signal sys_line(line: Dictionary)   # lane letters-net: a system line arrived (sys_lines; shape in _sys_add)

const Lockstep = preload("res://net/lockstep.gd")
const WorldMp = preload("res://net/world_mp.gd")
const PlayerId = preload("res://net/player_id.gd")   # lane net-key: this player's key and proof
const SaveSystem = preload("res://sim/save_system.gd")
const Sim = preload("res://sim/sim.gd")
const Universe = preload("res://sim/space/universe.gd")
const Commands = preload("res://sim/commands.gd")
const DevBuild = preload("res://game/dev_build.gd")   # lane dev-channel: dev builds only meet the same dev build
const Ping = preload("res://net/ping.gd")
const Names = preload("res://sim/names.gd")
const WorldStore = preload("res://game/world_store.gd")   # lane v021-names: shown_planet / clean_text (static only)
const WORLD_NAME_MAX := 40          # lane v021-names: a welcome's "world" is cut to this (the title's planet field is shorter)
const Defs = preload("res://sim/defs.gd")

const PROTO := 25                   # 25: the space version took in the version after v0.3.3: everything 23 and 24 below name, together. A
									#    23 has none of 24's rules, a 24 no planets
									# 24: the version after v0.3.3: a town that was away counts its absence to the second and ages its people
									#    by it (lane small-7: saved key "rest_left" in families), a company's own builders go home while
									#    a site lacks goods and are asked back when they come (lane site-order), and boats and trading
									#    ships stop at a way that was closed (lane ships-1224). Planets and ships: not in it
									# 23: fights in orbit joined onto the space version: the orbit_* commands, "kind" on space_rocket, three
									#    kinds of ships, soldiers down from orbit in the pacts and wars of a planet (saved keys "orbit", "drops",
									#    "came"): 21 has none of it. 22 is the v0.3.3 line
									# 22: v0.3.3: only the last 16 cancelled contracts stay in the history, a block built behind a ship no
									#    longer turns it back, Allow on a player's request that has run out does nothing, and workers of a
									#    power station of level 6 or 7 no longer stop at a missing recipe (all lane small-rules): the same
									#    turns give other results on 20
									# 21: planets and ships joined onto v0.3.2: the space_* commands, "body" on orders for another planet, saved
									#    key "space" (MP_CONTRACT "Planets and ships"): 20 has none of it and would run on alone
									# 20: v0.3.2: before the charter the town store sells and lends families what their sites lack (lane
									#    store-sells: saved key "debt" in hh), with wage jobs off idle people take empty crew places every
									#    day after the charter (lane space-crew), and a soldier or letter carrier keeps his family after a
									#    load (lane hh-index); a new order, vessel_del, takes one boat or plane off a line (lane reach-3);
									#    after the charter people marry and a full family home grows, once a day (lane births): the
									#    same turns give other results on 17. 18 and 19 are the space and orbit
									#    test builds, never released
									# 17: v0.3.1: offers wait for who is offline, a lost or empty town gets people again after a day (lane
									#    v031-away: "until" below 0 in deals and pacts, saved keys "relief", "lost_at", "away"), tribute rests
									#    while a player is away, a town office buys goods 24 to 26 too, the first woodcutter's wood is kept
									#    (lane first-hour), a command with a missing or odd field is refused (lane orders-hard, sim/cmd_check.gd):
									#    the same turns give other results on 16
									# 16: a civ's host can come by sea (lane war-l7, saved key "sea" in civ_war), 30 calm seconds after
									#    a knock-out (lane playfix-1222), and war at a civ's town (lane war-l4: command diplo_war, saved
									#    keys "town_fight" and "decl" in diplo), and sieges and outposts a civ takes (lane war-l5: no new
									#    command, saved keys "siege" and "tolls" in civ_war, "held" on an outpost's row): the same turns
									#    give other results on 15
									# 15: tower districts (command econ_district_paint, saved key "district" in zoning) and a subsidy
									#    counts for growth at every level (lane join-5): the same turns give other results on 14
									# 14: joined business rules, storm tuning and sim fixes change lockstep results
									# 13: signed joins and the civ commands together (lane join-3): neither 11 nor 12 alone
									# 12: the PLAYER command "diplo" (civs-c1, MP_CONTRACT "Civ diplomacy")
									# 11: a player proves who they are with a signature (lane net-key, MP_CONTRACT "Who a player is"): hello
									#    carries a public key, then prove / proof
									# 10: the PLAYER command "deal" (civs-b1, MP_CONTRACT "Deals")
									# 9: the PLAYER command "pact" (pacts-a1, MP_CONTRACT "Pacts")
									# 8: the sleep_ready command is retired (lane sun-l2, MP_CONTRACT "Sun"): a PROTO 7
									#    peer is refused at hello
									# 7: ship_order / unload_at / return_to_base PLAYER commands, air_order reserved (lane
									#    navy-n5, MP_CONTRACT "Navy commands"): a PROTO 6 peer is refused at hello
									# 6: adaptive input delay: bundles may carry "dl" (lane v021-mp-lag, MP_CONTRACT "Input delay")
									# 3: bundles may carry "rs" (a desynced player reloads the host's world)
									# 4: ping / pong / pings messages and "wait".pids (lane ping-list; session layer only)
									# 5: sys / letter_no messages and the letter / letter_read PLAYER commands (lanes chat-gift,
									#    letters: courier-carried letters replace chat; MP_CONTRACT "Letters and couriers")
# orders-hard S2: this many pings of one player are answered in PING_EVERY_MS, the rest are dropped unanswered. A real game
# sends one; a line that stood still for as long as a line may (10 s) hands over five at once, so nobody's bars suffer.
const PINGS_MOST := 12
# orders-hard S3: one player's WORLD requests reach the host (or the admin) once in this time, so nobody can fill the
# screen with cards. What comes sooner waits (the newest of each type) and follows by itself; an Allow ends the wait.
const ASK_EVERY_MS := 10000
const PARTS_ASKED := 8              # orders-hard S4: this many "parts?" of one player can be open at once
const PING_EVERY_MS := 2000         # ping round + pings table broadcast interval
const MAX_COLONIES := 6
const NAMING_TIMEOUT_MS := 300000   # a new player picking names (MP-UI) may take its time
const PORT := 41730
const DEFAULT_URL := "wss://colony.atlasstudio.software"
const CHUNK := 32768
const MAX_WORLD := 1 << 28          # net-fix C5: client: no world is bigger than this (256 MB of text; _send_snapshot logs the real size)
const MAX_BUFFERED := 262144        # bytes queued in a socket before we hold further sends
const WS_BUFFER := 1 << 20
const WS_BUNDLES := 1 << 23         # net-fix B7: ... and for what the host sends: five friends' Lockstep.BYTES_BURST in one bundle
                                    # (2.5 MB; twice that at most once the host has written the numbers again) fit well
const HELLO_TIMEOUT_MS := 10000
const MAX_WAITING := 8              # net-fix A4: host: connections that are not players yet, or no more (_room_to_wait)
const WAIT_GRACE_MS := 3000         # ... and how long the longest-waiting one keeps its place when they are all taken
const HELLO_MAX_BYTES := 4096       # ... and the longest message one may send (a hello or a proof is about 700 bytes)
const KICK_AFTER_MS := 10000        # a connected player silent this long is dropped (the world must not freeze forever;
                                    # Owen 12-16: 10 s, was 20: a frozen friend held everyone up too long)
const LOAD_MS := 120000             # v021-drop: ...unless it is loading a world (peer_late): a slow PC may take this long
const SETTLE_FOR_MS := 30000        # v031-settle: ... or its last word came within this long of a load's end: a slow PC's
const SETTLE_KICK_MS := 30000       # ... first pictures of a world can take 11 to 14 s. Then it may be silent, or hold the
									# world up, for this long
const NO_INPUT_MS := 15000          # net-fix B2: a player the world has waited for this long, whatever else it sends, goes
const HELD_STEP_MS := 250           # ... counted in steps of at most this: a long frame of the host's is not theirs
const STALL_NOTICE_MS := 1000
const QUIET_NOTE_MS := 4000         # srv-fin: client: this long without a word from the host: the line says who is waited for
const QUIET_END_MS := 20000         # ... and this long: the connection is lost (20 s and not KICK_AFTER_MS: a host playing in
									# his own game can freeze for seconds while it saves, and must not lose everybody for it)
const JOINS_MAX := 6                # net-fix B4: one player's joins within JOINS_SPAN_MS: everyone waits at each one, so
const JOINS_SPAN_MS := 300000       # ... the next has to wait too (a bad line drops now and then, never this often)
const CODE_ALPHABET := "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
const KEY_PATH := "user://player_key.txt"   # the old secret key (before lane net-key): only read, to move its colonies
const ID_PATH := "user://player_id.key"
const BAD_KEY := "This server could not check your player key. Join again."
const WRONG_CODE := "Wrong invite code."
const WRONG_ADDRESS := "This server does not know the address you joined through. Ask the host to add it."
const OLD_KEY_OFF := "This server no longer takes old player keys. Ask the host for a claim code to get your colony back."
const NAME_PATH := "user://player_name.txt"
const NOT_ADMIN := "Only the host can do that."
const LOG_EVERY_MS := 5000          # net-fix: host: a line a player can cause at will is logged once per player in this long
const DESYNC_LOG_CHARS := 400       # ... and a desync report is cut to this (a real one is about 100 characters)
const ASK_SECONDS := 30               # a WORLD request waits this long for an answer
const ASK_GONE := "That request is gone (it was answered or it ran out of time)."

var ls = Lockstep.new()
var role := ""                      # "host" / "client"
var code := ""                      # host: the invite code
var my_name := ""
var alpha := 1.0
var drive := true                   # false: the owner calls tick(delta) (headless tools)
var key_override := ""              # tests/tools: a player of its own by this label (two instances on one machine)
var old_key_override := ""          # tests: the old key that player had
var no_input_ms := NO_INPUT_MS      # tests: a shorter wait
var world_id := ""                  # host: the world folder id (mp.json lives in user://worlds/<id>/)
var mp_path := ""                   # host, tests/tools: mp.json's path ("" = from world_id / players_path)
var players_path := ""              # host, before MP-NET: user://mp/players_<id>.json (gives the world id; moved in)
var wm = WorldMp.new()              # host: the world's mp.json (code, key -> pid, bans)
var my_civ := ""
var world_name := ""                # host, set before start_host: the world's meta planet_name (sent in every welcome as
									# "world"); client: the welcome's "world" ("" = an older host: world_title() falls back)
var my_pid := -1                    # client: my colony (from the welcome)
var claim := ""                     # client: a claim code to send in the hello (move my colony to this PC), or ""
var clock_override := -1            # tests: the host's unix time for claims (-1 = the real clock)
var line := ""                      # the current status line
var _arrive := false                # JOINSPREAD: client: the world runs but my colony is still on its way in
const T_ARRIVING := "Finding a place to land..."   # (ends "...": the title shows it as progress, not an error)
const T_NO_LAND := "No place to land: this world has no free spot for a new colony."   # fix13 #3
var _log_at := {}                   # host: "<kind>:<pid>" -> when that line was last logged (_log_due)
var log_tap := Callable()           # tests: also gets every log line
var log_lines := true               # print joins / leaves / desyncs
var my_ping := -1                   # client: my smoothed round trip to the host in ms (-1 = not measured yet)
var _pings := {}                    # pid -> smoothed round trip ms (host: its own measurements; client: the last table)
var _late: Array = []               # pids the world waits for right now (host: ls.missing(); client: "wait".pids)
var _ping_at := 0                   # next ping round (Time.get_ticks_msec)
var server := false                 # host, set before start_host: run the world as a server (this process plays no colony)
var _admin := false                 # client: the welcome said "admin" (I play colony 0 on a server)
var _srv := false                   # client: the welcome said "server"
var _admin_info := {}               # client (admin): the last admin_info from the host
var _unsent := false                # host: a roster/SYS command waits for the next bundle (idle(); _queued)
var _unsent_next := false           # host: one was queued while a bundle was being built: it waits for the bundle after
var _in_build := false              # host: ls.request fired, so a bundle is being built (bundle_out ends it)
var _asks := {}                     # WORLD requests waiting: "<pid>:<type>" -> {id, pid, cmd, until} (host; admin client)
var _ask_n := 0                     # host: the last request id
var ask_every_ms := ASK_EVERY_MS    # host: (tests make it shorter)
var _ask_at := {}                   # host: pid -> when that player's last request went on to who answers
var _ask_wait := {}                 # host: pid -> {type: cmd}: asked too soon after it, sent on later (_late_asks)

var _server: TCPServer
var _peers := {}                    # peer id -> {"ws", "slot", "state" (hello/proving/naming/joining/active/closing), "q", "t0",
									#   "seen", "name", "civ", "kh" (who it is: PlayerId's id, "" until proven), "pid", "rtt" (smoothed ms, -1 = none yet)}
var _next_peer := 1
var _polled_ms := 0                 # host: when _poll_host last ran
var _ticked_ms := 0                # (diagnostics) when tick() last ran: a slow frame is logged (SLOW_FRAME_MS)
var _slow_logged := 0
const SLOW_FRAME_MS := 1500
const SLOW_WAIT_MS := 250
const WAIT_LOG_MS := 60000
var _wait_log_at := 0              # host: next summary of waits and pauses
var _pause_count := 0
var _pause_max := 0
var _join_snapshot := false
var _next_slot := 1
var _host_kh := ""                  # this PC's own player id ("" = its key is still being made: nobody is let in yet)
var _me = null                      # lane net-key: PlayerId, from player_id()
var own_addresses: Array = []       # host: the addresses players reach this server by (PlayerId.address_of); [] = any
var _new_seats := {}                # host: pid -> [name, civ] of colonies made this session (until they land)
var _ws: WebSocketPeer              # client
var _hello_sent := false
var _proof_sent := false            # lane net-key: one proof per connection
var _url := ""                      # client: where to connect once this player's key is ready
var _join_at := 0                   # v021-mp-menu: client: when the connection was asked for (0 = not joining)
const CONNECT_MS := 10000           # ... no answer by then: "Timed out reaching the host."
var _snap := {}                     # client: the snapshot header being received
var _snap_buf := PackedByteArray()   # client: its chunks so far
var _coming = null                  # client: that world being loaded: {box, th, sim, ds, i, t0, frames}, null = none
var _host_wait: Array = []          # client: names the host says it waits for
var _quiet := 0                     # srv-fin: client in a world: ms without a word from the host (_watch_host)
var _quiet_at := -1                 # ... and when it was last counted (_ms(); -1 = not yet)
var _loaded_u := -1               # client: my world of this turn stands; the host hears it at my next frame (load_done)
var _host_loads := false            # ... the host re-loads its world at a round trip: LOAD_MS until its next word
var line_now := ""                  # what the line at the top of the screen says (kept without a window too)
var _loading_u := -1              # client: the last load I told the host I had begun (_say_loading)
var _waiting_sent: Array = []       # host: last "wait" broadcast
var _ended := false
var _label: Label
var _note := ""                     # a short line shown for NOTE_MS (a healed desync), then the usual line again
var _note_until := 0
var sys_lines: Array = []           # lane letters-net: the last SYS_KEEP system lines, oldest first (_sys_add)
var ms_override := -1               # tests: the line clock in ms (-1 = Time.get_ticks_msec())
var _send_failed := false            # net-fix B7: client: a message the host needs did not go out
var _join_log := {}                 # net-fix B4: host: key hash -> the times (ms) it came in lately
var _lost_said := {}                # letter id -> true: its sender already got the "lost" line (_letter_news)
const NOTE_MS := 5000

func _init() -> void:
	ls.spread = true
	ls.reloaded.connect(_reloaded)
	ls.bundle_out.connect(_broadcast_bundle)
	ls.to_host.connect(_send_client)
	ls.snapshot_out.connect(_send_snapshot)
	ls.desynced.connect(_on_desync)
	ls.want_parts.connect(_want_parts)
	ls.desync_part.connect(_on_desync_part)
	ls.resynced.connect(_on_resynced)
	ls.resync_refused.connect(_on_resync_refused)
	ls.request.connect(_on_request)
	ls.input_refused.connect(_on_input_refused)
	ls.letter_dropped.connect(_on_letter_dropped)
	ls.deal_bar = _pid_banned   # civs-b1
	ls.landing_failed.connect(_on_landing_failed)
	roster_changed.connect(_send_admin_info)   # (a no-op unless this is a server with its admin connected)

func _ready() -> void:
	process_priority = -10          # before main._process, which reads `alpha`
	if DisplayServer.get_name() != "headless":
		var layer := CanvasLayer.new()
		layer.layer = 18
		add_child(layer)
		_label = Label.new()
		_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
		_label.position = Vector2(-300, 6)
		_label.custom_minimum_size = Vector2(600, 0)
		_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_label.add_theme_font_size_override("font_size", 16)
		_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
		_label.add_theme_constant_override("outline_size", 5)
		_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		layer.add_child(_label)

## Lane mp-quit-polish-hud: the HUD puts the status line just under its resource bar (at y=6 it drew over the bar's
## first row) and sizes it to the UI scale: centred across the screen, top edge at `y` (screen px). Called on follow /
## resize / the bar changing height only, never per frame. Returns the line's height in px (0 = no line: headless).
## v0.2.3 polish3: with `chip_box` (the HUD's opaque parchment GameTooltip box, like its Letters / "N/6 online" chips), `ink`
## and `font` the line is drawn as one of the HUD's own chips (it read through the translucent strip over speech
## bubbles); `cx` >= 0 centres it there (the resource bar's middle) instead of the screen's. Returns the chip's height.
func place_line(y: float, font_px: int, outline_px: int, chip_box: StyleBox = null, ink := Color(0, 0, 0, 0),
		font: Font = null, cx := -1.0) -> float:
	if _label == null:
		return 0.0
	_label.custom_minimum_size = Vector2.ZERO
	# v021-fixup: as wide as its text, centred, on a dark chip: a full-width bare line ran its words through the
	# world's plan bubbles under it. The chip's box is part of the returned height, so the HUD's strip clears it.
	_label.anchor_left = 0.5
	_label.anchor_right = 0.5
	_label.anchor_top = 0.0
	_label.anchor_bottom = 0.0
	_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_label.offset_left = 0.0
	_label.offset_right = 0.0
	_label.offset_top = y
	_label.offset_bottom = y
	_label.add_theme_font_size_override("font_size", font_px)
	_label.add_theme_constant_override("outline_size", outline_px)
	var pad := maxf(2.0, font_px * 0.25)
	var chip: StyleBox
	if chip_box != null:
		chip = chip_box.duplicate()
		chip.content_margin_left = pad * 2.0
		chip.content_margin_right = pad * 2.0
		chip.content_margin_top = pad * 0.5
		chip.content_margin_bottom = pad * 0.5
		_label.add_theme_color_override("font_color", ink)
		_label.add_theme_constant_override("outline_size", 0)
		if font != null:
			_label.add_theme_font_override("font", font)
	else:
		var flat := StyleBoxFlat.new()
		flat.bg_color = Color(0.08, 0.06, 0.1, 0.62)
		flat.set_corner_radius_all(int(pad))
		flat.content_margin_left = pad * 2.0
		flat.content_margin_right = pad * 2.0
		flat.content_margin_top = pad * 0.5
		flat.content_margin_bottom = pad * 0.5
		chip = flat
	_label.add_theme_stylebox_override("normal", chip)
	if cx >= 0.0 and _label.is_inside_tree():   # still centred (grows both ways) as its words change: a fractional anchor
		var view_w := _label.get_viewport_rect().size.x
		if view_w > 0.0:
			_label.anchor_left = clampf(floorf(cx) / view_w, 0.0, 1.0)
			_label.anchor_right = _label.anchor_left
	_label.visible = _label.text != ""
	_label.reset_size()
	return float(_label.get_line_height()) + pad

var tick_us := 0                      # time spent in tick() since the start (tools/qa/frame_rec.gd)

func _process(delta: float) -> void:
	if drive:
		var t0 := Time.get_ticks_usec()
		tick(delta)
		tick_us += Time.get_ticks_usec() - t0

## (diagnostics, v021-drop) A round trip re-loaded this machine's world: the view follows; a slow one is logged.
func _reloaded(s) -> void:
	_host_loads = role == "client" and ls.buffered() == 0   # srv-fin: (a later turn is here: the host has loaded it)
	if role == "client":
		_say_loading(ls.turn)
	if _arrive:   # JOINSPREAD: no view yet (tick attaches it when my colony lands)
		return
	var t0 := Time.get_ticks_msec()
	attached.emit(s, false)
	_loaded_u = ls.turn
	var ms := Time.get_ticks_msec() - t0
	if ms >= 200:
		_log("re-attached the world at turn %d in %d ms" % [ls.turn, ms])

## Client: my game has the turn or the world that makes it load, and starts on the slow part now. Said once a load: from
## this word on the host gives me LOAD_MS (a line that is dead never says it, and keeps the deadline it had).
func _say_loading(u: int) -> void:
	if u > _loading_u:
		_loading_u = u
		_send_client({"t": "loading", "u": u})

## One frame: network in, turns, network out, status line.
func tick(delta: float) -> void:
	var now := Time.get_ticks_msec()
	if _ticked_ms > 0 and now - _ticked_ms > SLOW_FRAME_MS and _slow_logged < 40:
		_slow_logged += 1
		_log("slow frame: %d ms since my last network poll (turn %d, waiting for the host's world %s)" % [
			now - _ticked_ms, ls.turn, ls.awaiting_world()])
	_ticked_ms = now
	if role == "host":
		_poll_host()
	elif role == "client":
		if _loaded_u >= 0:   # the frame that built the view is over, its first picture too
			_send_client({"t": "loaded", "u": _loaded_u})
			_loaded_u = -1
		_poll_client()
		if _coming != null:
			_coming_run()
	if ls.sim != null and ls.stopped == "" and not idle():
		var was: bool = ls.loading()
		alpha = ls.advance(delta)
		if role == "host" and ls.loading() and not was:   # the turn that goes out now makes every machine load its world again
			for id in _peers:
				if _peers[id].state == "active":
					_load_told(_peers[id], ls.turn)
		if role == "client" and (ls.loading() or ls.awaiting_world()):
			_say_loading(ls.turn)
		if was and not ls.loading() and ls.hold_ms >= 200:
			_log("loaded the world again for a join in %d ms (turn %d)" % [ls.hold_ms, ls.turn])
	if _arrive and ls.sim != null and ls.sim.player(my_pid) != null:   # JOINSPREAD: my colony landed: show the world
		_arrive = false
		_say("")
		_log("my colony landed at turn %d" % ls.turn)
		attached.emit(ls.sim, true)
		_loaded_u = ls.turn
	if ls.sim != null:
		for id: int in ls.uni.ids:       # SPACE: letters stay on their planet; every awake one has its news
			var lt = ls.uni.bodies[id].get("letters")   # lane letters-net: null until the first letter (zero cost without letters)
			if lt != null and not (lt.news as Array).is_empty():
				_letter_news(lt, id)
	if ls.sim != null and role != "" and Time.get_ticks_msec() >= _ping_at:
		_ping_round(Time.get_ticks_msec())
	if role == "host":
		_late_asks(Time.get_ticks_msec())
		_flush_all()
	_update_line()

# --- Host ----------------------------------------------------------------------------------------------------------

## Open a running world to friends. Returns "" or an error.
func start_host(sim, name: String, port: int = PORT) -> String:
	var uni = sim                      # SPACE: a Universe or a lone Sim; from here on sim = its home planet
	sim = Universe.home_of(sim)
	_server = TCPServer.new()
	var err := _server.listen(port, "127.0.0.1")
	if err != OK:
		return "could not listen on port %d (%s)" % [port, error_string(err)]
	role = "host"
	if server:
		ls.step_ms = 60          # no screen to keep moving: the players' hold is what counts
	_polled_ms = 0
	_pause_count = 0
	_pause_max = 0
	_join_snapshot = false
	_wait_log_at = Time.get_ticks_msec() + WAIT_LOG_MS
	my_pid = -1 if server else 0
	_open_world(sim)
	var first: bool = not sim.mp_world()
	if not first and String(sim.players[0].name) != "":
		my_name = String(sim.players[0].name)   # the host's colony keeps its name
		my_civ = String(sim.players[0].civ)
	else:
		my_name = name
		if my_civ == "":
			my_civ = default_civ(name)
	code = wm.code if wm.code != "" else new_code()
	wm.set_code(code)
	_host_kh = ""
	_seat_host()
	if own_addresses.is_empty():
		own_addresses = addresses_from(OS.get_cmdline_user_args())
	if own_addresses.is_empty() and not server:   # (a server says it itself, game/server_main.gd)
		_log(NO_ADDRESS)
	ls.start_host(uni, "Server" if server else my_name, -1 if server else 0)   # (a server's slot 0 plays no colony)
	if String(sim.players[0].name) == "":   # the host's colony has no names yet (a single-player world opens to
		# friends, or an mp world from before names): it gets them
		_host_sys(Commands.player_names(0, 0, my_name, my_civ, int(sim.players[0].color)))
	for pl in sim.players:   # nobody else is here yet: their heroes leave the world until they rejoin
		if (int(pl.pid) != 0 or server) and ls.uni.online(int(pl.pid)):   # (a server: colony 0's player is not here either; SPACE: also one whose hero is on another planet or aboard)
			_host_sys(Commands.player_offline(0, int(pl.pid)))
		if int(pl.pid) != 0 and _pid_banned(int(pl.pid)):   # (a world from before v0.3.1 may keep offers to them)
			_host_sys(Commands.player_banned(0, int(pl.pid)))
	_host_sys(Commands.world_opened(0, my_pid))   # (they may have left hours ago: no five minutes to rob them in)
	if not pvp():   # the sim starts with PvP on: tell it once that this world has it off
		grant(pvp_cmd(false))
	_say(("Server running: players join with code %s" if server else "Hosting: friends join with code %s") % code)
	return ""

## Lane net-key: colony 0 is this PC's player's, as soon as its key is ready (_poll_host asks again until then).
func _seat_host() -> bool:
	var me = player_id()
	if not me.ready():
		return false
	if me.error == "":
		_host_kh = me.id
		wm.lock(_host_kh, 0)
	else:   # (it hosts all the same: only a join needs the key)
		_host_kh = "none"
		_log(me.error)
	return true

const NO_ADDRESS := "No --address is set: a player's proof for any address is taken here. Set it to the name friends join through."

## The host's own addresses from `--address=a[,b]` (after --), each as PlayerId writes it.
static func addresses_from(args: Array) -> Array:
	var out: Array = []
	for a in args:
		if String(a).begins_with("--address="):
			for one in String(a).substr(10).split(",", false):
				var ad := PlayerId.address_of(one)
				if ad != "" and not out.has(ad):
					out.append(ad)
	return out

## Lane server-mode: a server with nobody joining or playing holds the world still (no turns, no CPU spent on the sim)
## until someone joins. The last roster change (a player going offline) still runs first.
func idle() -> bool:
	if not server or role != "host":
		return false
	for p in _peers.values():
		if p.state == "joining" or p.state == "active":
			return false
	return not _unsent and not ls.loading()

## Host: every lockstep call that queues a roster/SYS command for the next bundle goes through these three, so idle()
## knows a bundle still has to go out without reading the lockstep's lists (the session sees each bundle: bundle_out).
func _host_sys(cmd: Dictionary) -> void:
	ls.host_sys(cmd)
	_queued()

func _host_add(slot: int, name: String, pid: int, civ: String) -> void:
	ls.host_add_player(slot, name, pid, civ)
	_queued()

func _host_remove(slot: int) -> void:
	ls.host_remove_player(slot)   # (it queues player_offline for a listed or waiting player: every caller's case)
	_queued()

func _queued() -> void:
	if _in_build:   # ls.request fired: the bundle being built is already sealed, this goes in the one after it
		_unsent_next = true
	else:
		_unsent = true

## Lane server-mode: "" when this PC can host on `port`, else a plain line saying why not (one host per port: another
## copy of the game, or a Colony server, already hosts here). The probe listens and lets go at once.
static func port_problem(port: int = PORT) -> String:
	var probe := TCPServer.new()
	var err := probe.listen(port, "127.0.0.1")
	probe.stop()
	if err == OK:
		return ""
	return "Port %d is busy: another Project Colony (or a Colony server) is already hosting on this PC. Close it, then host again." % port

## mp.json: mp_path, else user://worlds/<world_id>/mp.json (the id also comes from the old players_path). The old
## user://mp/players_<id>.json name locks move in for colonies whose names match.
func _open_world(sim) -> void:
	var p := mp_path
	var id := world_id
	if id == "" and players_path != "":
		id = WorldMp.world_id_from_legacy(players_path)
	if p == "" and id != "":
		p = WorldMp.path_for(id)
	var legacy := players_path if players_path != "" else (WorldMp.legacy_path_for(id) if id != "" else "")
	var names: Array = []
	for pl in sim.players:
		names.append(String(pl.name))
	wm = WorldMp.new()
	wm.open(p, legacy, names)

func _poll_host() -> void:
	if _host_kh == "" and not _seat_host():
		return   # (a connection waits in the socket meanwhile)
	while _server != null and _server.is_connection_available():
		var conn := _server.take_connection()
		if not _room_to_wait():
			conn.disconnect_from_host()
			continue
		var ws := WebSocketPeer.new()
		ws.inbound_buffer_size = WS_BUFFER
		ws.outbound_buffer_size = WS_BUNDLES
		ws.max_queued_packets = 8192
		ws.accept_stream(conn)
		_peers[_next_peer] = {"ws": ws, "slot": -1, "state": "hello", "q": [], "t0": Time.get_ticks_msec(),
			"seen": Time.get_ticks_msec(), "name": "", "civ": "", "kh": "", "pid": -1, "rtt": -1}
		_next_peer += 1
	var now := Time.get_ticks_msec()
	var gap: int = (now - _polled_ms) if _polled_ms > 0 else 0   # (diagnostics) this host's own frame gap
	_polled_ms = now
	_log_waits(now, gap)
	for id in _peers.keys():
		if not _peers.has(id):   # dropped while handling another peer (same key reconnected)
			continue
		var p: Dictionary = _peers[id]
		var ws: WebSocketPeer = p.ws
		ws.poll()
		var st := ws.get_ready_state()
		# v021-drop: read everything waiting BEFORE judging silence. What a peer sent while this host was busy (its own
		# join round trip, a long frame) is its word, not silence.
		while st == WebSocketPeer.STATE_OPEN and ws.get_available_packet_count() > 0:
			var pkt := ws.get_packet()
			if int(p.get("snap_ms", 0)) > 0 and not bool(p.get("heard", false)):
				p["heard"] = true
				_log("first word from %s %d ms after its world was sent (silent %d ms in all)" % [String(p.name),
					now - int(p.snap_ms), now - int(p.seen)])
			p.seen = now
			if p.state == "closing":   # net-fix A4: refused: nothing it says matters any more
				continue
			if p.state == "hello" or p.state == "proving" or p.state == "naming":   # ... and not in yet: three short messages are all it has to say
				if pkt.size() > HELLO_MAX_BYTES or not ws.was_string_packet():
					_not_a_player(id)
					break
			if not ws.was_string_packet():
				continue
			var m = JSON.parse_string(pkt.get_string_from_utf8())
			if (p.state == "hello" or p.state == "proving") and not (m is Dictionary
					and _str(m.get("t")) == ("hello" if p.state == "hello" else "proof")):
				_not_a_player(id)
				break
			if typeof(m) != TYPE_DICTIONARY:
				continue
			if _load_answered(p, m, ls.turn):   # (a fast player can be done before this host is)
				_load_ended(p, now)
				if ls.last_stall_ms > 0:
					p["loaded_during"] = ls.turn   # this wait includes loading
				_log("%s has loaded the world (turn %d, by its %s)" % [String(p.name), int(m.get("u", -1)), _str(m.get("t"))])
			_host_msg(id, m, pkt.size(), gap)
			if not _peers.has(id):   # dropped (kicked, refused names twice...): peer ids are never reused
				break
		if not _peers.has(id):
			continue
		st = ws.get_ready_state()
		# net-left: CLOSING for a player still in the world = its game said goodbye and our answer has no room to go out:
		# it left, nobody waits for it. A peer let go before ("closing") was logged then: its end is not news.
		var gone: bool = st == WebSocketPeer.STATE_CLOSED or (st == WebSocketPeer.STATE_CLOSING and p.state != "closing")
		if (gone or peer_late(p, now)) and p.state == "closing":
			_drop(id, "left")
		elif gone or peer_late(p, now):
			if int(p.pid) >= 0 or _log_due("drop"):   # orders-hard S-a: a connection that never became a player: one line at a time
				_log("drop %s (pid %d, %s): %s%s; heard %d ms ago, world sent %s, loading %s, my frame gap %d ms, close %d '%s'" % [
					String(p.name), int(p.pid), String(p.state), "closed" if gone else "silence timer",
					"" if gone else _limit_words(p),
					now - int(p.seen), ("%d ms ago" % (now - int(p.get("snap_ms", 0)))) if int(p.get("snap_ms", 0)) > 0 else "never",
					("since %d ms" % (now - int(p.get("load_ms", 0)))) if int(p.get("load_ms", 0)) > 0 else "no",
					gap, ws.get_close_code(), ws.get_close_reason()])
			if gone:
				_drop(id, "left")
			else:
				_time_out(id, now - int(p.seen))
	_watch_inputs(now, gap)

## net-fix A4: may one more connection wait for its hello? Every connection comes from the tunnel on this PC, so the
## limit goes by count, not by address: MAX_WAITING that are not players (their hello has not come, or they were refused
## and have not hung up). When it is full, the one that has waited longest makes room once it is past WAIT_GRACE_MS (a
## real game sends its hello the moment it is connected), so silent connections never keep a friend out for long.
func _room_to_wait() -> bool:
	var n := 0
	var oldest := -1
	for id in _peers:
		var p: Dictionary = _peers[id]
		if p.state == "hello" or p.state == "proving" or p.state == "closing":
			n += 1
			if oldest < 0 or int(p.t0) < int(_peers[oldest].t0):
				oldest = id
	if n < MAX_WAITING:
		return true
	if _log_due("waiting"):
		_log("%d connections are waiting without a hello: no room for more" % n)
	if Time.get_ticks_msec() - int(_peers[oldest].t0) < WAIT_GRACE_MS:
		return false
	_drop(oldest, "left")
	return true

## net-fix A4: this connection is not a game asking to join: hang up, no answer.
func _not_a_player(id: int) -> void:
	if _log_due("not_a_player"):
		_log("dropped a connection: that was no hello or proof")
	_drop(id, "left")

func _host_msg(id: int, m: Dictionary, bytes := 0, gap := 0) -> void:   # bytes: the message's size on the wire
	var p: Dictionary = _peers[id]
	match _str(m.get("t")):
		"hello":
			if p.state == "hello":
				_hello(id, m)
		"proof":
			if p.state == "proving":
				_proof(id, m)
		"names":
			if p.state == "naming":
				_names(id, m)
		"parts":
			# orders-hard S4: only what this host asked for (_want_parts), once: every record is compared and logged
			if p.state == "active" and m.get("p") is Array and p.get("parts_u", []).has(_num(m.get("u"))):
				p["parts_u"].erase(_num(m.get("u")))
				ls.host_parts(int(p.slot), _num(m.get("u")), m.p)
		"in":
			if int(p.slot) >= 0 and m.get("c") is Array:
				var u := _num(m.get("u"))
				if ls.last_stall_ms > 0 and u == ls.turn:
					# The input may have arrived just after the previous poll.
					_note_wait(p, _polled_ms - gap - int(ls.last_stall_ms))
				ls.host_input(int(p.slot), u, m.c, bytes)
		"hash":
			if p.state == "active":
				ls.host_hash(int(p.slot), _num(m.get("u")), _num(m.get("h"), 0), _num(m.get("tick"), 0))
		"loading":   # it has the turn or the world, and begins to load now: once for each load it was told of
			var lu := _num(m.get("u"))
			if p.get("loads", []).has(lu) and lu > int(p.get("load_at", 0)):
				p["load_at"] = lu
				_load_begins(p)
		"ping":   # a client measuring its own round trip: echo at once (queued, sent this frame)
			if p.state == "active" and _ping_ok(p, Time.get_ticks_msec()):
				_queue(id, JSON.stringify({"t": "pong", "ms": _num(m.get("ms"), 0)}))
		"pong":
			if p.state == "active" and (m.get("ms") is float or m.get("ms") is int):
				p.rtt = Ping.smooth(int(p.rtt), Time.get_ticks_msec() - _num(m.ms))
		"admin":
			_admin_msg(id, m)
		"desync_seen":
			if p.state != "active" or int(p.slot) < 0:   # net-fix A2: only a player in the world has a world to lose
				return
			var info = m.get("info", {})
			if _log_due("desync:%d" % int(p.pid)):
				_log("%s saw a desync: %s" % [String(p.name), JSON.stringify(info).left(DESYNC_LOG_CHARS)])
			ls.host_resync(int(p.slot), _num(info.get("turn", -1)) if info is Dictionary else -1)

## orders-hard S2: is this ping of `p` one of the first PINGS_MOST in its PING_EVERY_MS?
static func _ping_ok(p: Dictionary, now: int) -> bool:
	if now - int(p.get("ping_t", -PING_EVERY_MS)) >= PING_EVERY_MS:
		p["ping_t"] = now
		p["ping_n"] = 0
	p["ping_n"] = int(p.get("ping_n", 0)) + 1
	return int(p.ping_n) <= PINGS_MOST

## hello {proto, ver, code, pub[, claim]} -> prove {nonce} -> proof {addr, sig[, old]} -> who {known, name, civ}.
## The version comes first, before anything about the key is read. Nothing is looked up or worked on for a connection
## that has not proven who it is (lane net-key); hello and proof share one HELLO_TIMEOUT_MS from connecting.
func _hello(id: int, m: Dictionary) -> void:
	var p: Dictionary = _peers[id]
	var ver := _str(m.get("ver")).left(40).c_escape()   # net-fix C1: every field may be missing or of any type
	if _num(m.get("proto"), 0) != PROTO or ver != game_version():
		_refuse(id, DevBuild.channel_mismatch_text(ver if ver != "" else "?", game_version()), "version")
		return
	var pub := _str(m.get("pub"))
	if PlayerId.public_key(pub) == null:
		_refuse(id, BAD_KEY)
		return
	p["hello"] = {"nonce": PlayerId.new_nonce(), "pub": pub, "code": _str(m.get("code")), "claim": _str(m.get("claim"))}
	p.state = "proving"
	_queue(id, JSON.stringify({"t": "prove", "nonce": p.hello.nonce}))

func _proof(id: int, m: Dictionary) -> void:
	var p: Dictionary = _peers[id]
	var h: Dictionary = p.hello
	p.erase("hello")   # the nonce is used up, whatever comes of it
	var addr := _str(m.get("addr"))
	var old := _str(m.get("old"))
	if addr == "" or addr != PlayerId.address_of(addr) or (m.has("old") and not PlayerId.is_hex(old, 64)):
		_refuse(id, BAD_KEY)
		return
	var kh := PlayerId.id_of(h.pub)
	var text := PlayerId.prove_text(h.nonce, kh, addr)
	if not PlayerId.signed(h.pub, text, _str(m.get("sig"))):
		_refuse(id, BAD_KEY)
	elif not PlayerId.is_own(addr, own_addresses):   # a proof made for another server, passed on
		if _log_due("wrong_address"):
			_log("a player joined through %s, which is not one of this server's addresses" % addr.left(80))
		_refuse(id, WRONG_ADDRESS)
	else:
		_admit(id, kh, h, wm.old_entry(text, old) if old != "" else "")

## Player `kh` is who they say. One who owns a colony here comes back to it at once (no invite code needed: the code
## only lets new players in). A new one needs the code and a free colony, then names. A claim code (host: new_claim)
## moves its colony to this player instead; see the header and net/MP_CONTRACT.md. `old`: the entry of the old key
## they also proved ("" = none): its colony becomes theirs, once.
func _admit(id: int, kh: String, h: Dictionary, old: String) -> void:
	var p: Dictionary = _peers[id]
	var why := ""
	var pid := -1
	var claim_c := normalize_code(h.claim)
	var claimed := -1
	var linking := -1   # a link code: this key is ADDED to that colony
	var banned: bool = wm.is_banned(kh) or (old != "" and wm.is_banned(old))
	var carries: bool = not banned and wm.pid_of(kh) < 0 and wm.pid_of(old) >= 0 and (server or kh != _host_kh)
	if carries and not wm.old_off:
		wm.carry(old, kh)
		_log("colony %d's player moved from an old key to a new one" % wm.pid_of(kh))
	if banned:
		why = "You can't join this world"
	elif kh == _host_kh and not server:   # (a server plays no colony: its own key plays colony 0 from a client)
		why = "That is the host's own player key. To run a second copy on this PC, start it with --profile=2."
	elif claim_c != "":   # move a colony to this PC (a claim code), or add this PC to one (a link code)
		var cp := wm.claim_pid(claim_c, _now())
		var lp: int = wm.link_pid(claim_c, _now()) if cp == -1 else -1
		var mine := wm.pid_of(kh)
		if cp == -2:
			why = "That claim code has expired. Ask the host for a new one."
		elif lp == -2:
			why = "That link code has expired. Ask the host for a new one."
		elif lp >= 0:   # link this PC to colony lp
			if lp >= ls.host_next_pid():
				why = "Wrong claim code. Check it, or ask the host for a new one (each code works once)."
			elif lp == 0 and not server:
				why = "The host's colony is played on the host's PC."
			elif mine >= 0 and mine != lp and mine < ls.host_next_pid():
				why = "This PC already has a colony in this world, so it can't take another one."
			else:
				pid = lp
				if mine != lp:   # (already one of its PCs: in as itself, the code stays unused)
					linking = lp
		elif cp <= 0 or cp >= ls.host_next_pid():
			why = "Wrong claim code. Check it, or ask the host for a new one (each code works once)."
		elif mine >= 0 and mine != cp and mine < ls.host_next_pid():
			why = "This PC already has a colony in this world, so it can't take another one."
		else:
			claimed = cp
			pid = cp
	elif carries and wm.old_off:
		why = OLD_KEY_OFF
	elif wm.was_moved(kh) or (old != "" and wm.pid_of(kh) < 0 and wm.was_moved(old)):
		why = "The host moved your colony to another PC. Ask the host if that was a mistake."
	else:
		pid = wm.pid_of(kh)
		if pid == 0 and not server:   # a PC linked to colony 0 while the world ran as a server
			why = "The host's colony is played on the host's PC."
		if pid >= ls.host_next_pid():   # locked, but its colony never landed (the host closed first): start over
			wm.forget(kh)
			pid = -1
		if pid < 0:
			if normalize_code(h.code) != normalize_code(code):
				why = WRONG_CODE
			elif ls.host_next_pid() + _count("naming") >= MAX_COLONIES:
				why = "This world has %d colonies" % MAX_COLONIES
	if why == "":   # (the admin of a server too: everyone waits for his joins as well)
		why = _join_wait(kh, Time.get_ticks_msec())
	if why != "":
		_refuse(id, why)
		return
	for other in _peers.keys():   # the same player again (a crash, a new window): the old connection goes
		if other != id and String(_peers[other].kh) == kh:
			_drop(other, "reconnected")
	if claimed >= 0:
		for other in _peers.keys():   # the colony's old PC, if it is still here, goes (its key no longer owns it)
			if other != id and int(_peers[other].pid) == claimed and String(_peers[other].state) != "closing":
				var op: Dictionary = _peers[other]
				if int(op.slot) >= 0:            # as kick(): the slot goes now, the reason rides on a 4001 close
					_host_remove(int(op.slot))
					op.slot = -1
					_log("%s moved to a new PC" % String(op.name))
					_say("%s moved to a new PC" % String(op.name))
					roster_changed.emit()
				_refuse(other, "The host moved your colony to another PC.")
		wm.take_claim(claimed, kh)
		_log("colony %d moved to a new PC (claim code used)" % claimed)
	elif pid >= 0:
		for other in _peers.keys():   # one connection per colony: the colony's other PC, if it is here, goes
			if other != id and int(_peers[other].pid) == pid and String(_peers[other].state) != "closing":
				var op: Dictionary = _peers[other]
				if int(op.slot) >= 0:
					_host_remove(int(op.slot))
					op.slot = -1
					_log("%s opened the colony on another PC" % String(op.name))
					roster_changed.emit()
				_refuse(other, "Opened on another PC")
	if linking >= 0:
		wm.take_link(linking, kh, _now())
		_log("a PC was linked to colony %d (link code used)" % linking)
	p.kh = kh
	if pid >= 0:
		var nm := _seat(pid)
		_queue(id, JSON.stringify({"t": "who", "known": true, "name": nm[0], "civ": nm[1]}))
		_welcome(id, pid, nm[0], nm[1], code if claimed >= 0 or linking >= 0 else "")
	else:
		p.state = "naming"
		p.t0 = Time.get_ticks_msec()
		_queue(id, JSON.stringify({"t": "who", "known": false, "name": "", "civ": ""}))

## names {name, civ} from a new player: checked now (both lists, the AI civs); the colony is theirs from the welcome.
func _names(id: int, m: Dictionary) -> void:
	var name := _str(m.get("name")).strip_edges()
	var civ := _str(m.get("civ")).strip_edges()
	if civ == "":
		civ = default_civ(name)
	var bad := names_problem(name, civ)
	if not bad.is_empty():
		_queue(id, JSON.stringify({"t": "names_refused", "field": bad[0], "why": bad[1]}))
		return
	if ls.host_next_pid() >= MAX_COLONIES:
		_refuse(id, "This world has %d colonies" % MAX_COLONIES)
		return
	var pid := ls.host_next_pid()
	wm.lock(String(_peers[id].kh), pid)
	_new_seats[pid] = [name, civ]
	_welcome(id, pid, name, civ)

## [field, why] if these names cannot be used here, else []. Names are unique ignoring case across every colony's
## player and civ names (and the AI civs'), counting colonies promised but not yet landed.
func names_problem(name: String, civ: String) -> Array:
	var e := name_error(name)
	if e != "":
		return ["name", e]
	e = name_error(civ)
	if e != "":
		return ["civ", e.replace("A name", "A civ name")]
	if name.to_lower() == civ.to_lower():
		return ["civ", "Pick a civ name that is not your name."]
	var used := {}
	var s = ls.sim
	if s != null:
		for pl in s.players:
			used[String(pl.name).to_lower()] = true
			used[String(pl.civ).to_lower()] = true
		if s.civs != null:
			for cid in s.civs.civ_ids():
				used[String(s.civs.civ_name(cid)).to_lower()] = true
	for pid in _new_seats:
		used[String(_new_seats[pid][0]).to_lower()] = true
		used[String(_new_seats[pid][1]).to_lower()] = true
	if role == "host":   # the host's names may still be on their way into the world (first bundle)
		used[my_name.to_lower()] = true
		used[my_civ.to_lower()] = true
	used.erase("")
	if used.has(name.to_lower()):
		return ["name", "That name is taken in this world. Pick another."]
	if used.has(civ.to_lower()):
		return ["civ", "That civ name is taken in this world. Pick another."]
	return []

## net-fix B4: "" if this key may come in now, else how long to wait, in words. The world stops for everyone at each
## join (they re-load, the joiner loads), so JOINS_MAX within JOINS_SPAN_MS is the limit; joins older than that are free.
func _join_wait(kh: String, now: int) -> String:
	var recent: Array = _join_log.get(kh, []).filter(func(ms): return now - int(ms) < JOINS_SPAN_MS)
	if recent.size() < JOINS_MAX:
		return ""
	var secs := ceili((JOINS_SPAN_MS - (now - int(recent[recent.size() - JOINS_MAX]))) / 1000.0)
	return T_JOIN_WAIT % secs

const T_JOIN_WAIT := "You have come back many times in a few minutes, and everyone waits each time. Try again in %d seconds."

func _joined(kh: String, now: int) -> void:
	var times: Array = _join_log.get(kh, [])
	times.append(now)
	_join_log[kh] = times.slice(-JOINS_MAX)

func _welcome(id: int, pid: int, name: String, civ: String, invite := "") -> void:
	var p: Dictionary = _peers[id]
	_joined(String(p.kh), Time.get_ticks_msec())
	p.slot = _next_slot
	_next_slot += 1
	p.name = name
	p.civ = civ
	p.pid = pid
	p.state = "joining"
	_load_begins(p)   # v021-drop: silent until its world is loaded (peer_late)
	_host_add(int(p.slot), name, pid, civ)
	var w := {"t": "welcome", "slot": p.slot, "pid": pid, "name": name, "civ": civ}
	if invite != "":   # a claim or link: the joiner never typed the invite code (the title's Rejoin list keeps it)
		w["code"] = invite
	if world_name != "":   # lane v021-names: the host's world name (meta planet_name), so every guest shows the same one
		w["world"] = world_name
	if server:   # (normal hosting: neither field)
		w["server"] = true
		if pid == 0:
			w["admin"] = true
	_queue(id, JSON.stringify(w))
	_log("%s is joining (slot %d, colony %d)" % [name, p.slot, pid])
	roster_changed.emit()

## [name, civ] of colony pid (landed, or promised in this session).
func _seat(pid: int) -> Array:
	var s = ls.sim
	if s != null and pid < s.players.size():
		return [String(s.players[pid].name), String(s.players[pid].civ)]
	return _new_seats.get(pid, ["player %d" % pid, ""])

## `kind`: names the reason in the log's limit when `why` holds words the other end wrote (_log_at must not grow with them).
func _refuse(id: int, why: String, kind := "") -> void:
	var p: Dictionary = _peers[id]
	_queue(id, JSON.stringify({"t": "refuse", "why": why}))
	_flush(id)
	p.ws.close(4001, why.left(120))   # the reason rides on the close too
	p.state = "closing"
	p["closing_ms"] = Time.get_ticks_msec()   # net-fix A4: gone KICK_AFTER_MS from now, whatever it still sends
	if _log_due("refused:" + (kind if kind != "" else why)):   # orders-hard S-a: anybody can knock as often as he likes
		_log("refused a player: " + why)

## fix13 #3: colony `f` found no place to land; Lockstep already moved its roster (slot `slot` -> pid -1, every pid > f
## down one) the same way on every machine. Host: move its own pid-keyed records the same way and refuse that joiner
## with T_NO_LAND (its key forgets the colony: a rejoin is a new colony). Client: my colony moved down, or it is the one
## that failed (the host's refuse says the same; whichever comes first ends it).
func _on_landing_failed(f: int, slot: int) -> void:
	if role == "host":
		_ask_at.clear()   # (by pid, and those move)
		_ask_wait.clear()
		for k in wm.players.keys():
			var p := int(wm.players[k])
			if p == f:
				wm.players.erase(k)
			elif p > f:
				wm.players[k] = p - 1
		for d in [wm.claims, wm.links]:
			var moved := {}
			for k in d.keys():
				if int(k) != f:
					moved[int(k) - 1 if int(k) > f else int(k)] = d[k]
			d.clear()
			d.merge(moved)
		wm.save()
		var seats := {}
		for k in _new_seats:
			if int(k) != f:
				seats[int(k) - 1 if int(k) > f else int(k)] = _new_seats[k]
		_new_seats = seats
		var pings := {}
		for k in _pings:
			if int(k) != f:
				pings[int(k) - 1 if int(k) > f else int(k)] = _pings[k]
		_pings = pings
		var gone := -1
		for id in _peers:
			var p := int(_peers[id].get("pid", -1))
			if p == f and (slot < 0 or int(_peers[id].slot) == slot):
				gone = id
			elif p > f:
				_peers[id]["pid"] = p - 1
		if gone >= 0:
			var g: Dictionary = _peers[gone]
			g["pid"] = -1
			_log("%s: no place to land (colony %d dropped)" % [String(g.get("name", "?")), f])
			if int(g.slot) >= 0:
				_host_remove(int(g.slot))   # (pid -1 now: no player_offline goes out)
				g.slot = -1
			if g.state != "closing":
				_refuse(gone, T_NO_LAND)
		roster_changed.emit()
		return
	if role == "client" and not _ended:
		if slot >= 0 and slot == ls.me:
			_arrive = false
			my_pid = -1
			_end(T_NO_LAND)
			return
		var rp := ls.my_pid()
		if rp >= 0:
			my_pid = rp
		roster_changed.emit()

func _count(state: String) -> int:
	var n := 0
	for p in _peers.values():
		if p.state == state:
			n += 1
	return n

## v021-drop: the host's silence rule, one place (tests/test_mp_drop.gd). `p` is a _peers row; `now` in ms. Silence
## counts from the last packet the host has READ (_poll_host reads every waiting packet first). A peer sending its
## hello and proof gets HELLO_TIMEOUT_MS from connecting, a person picking names NAMING_TIMEOUT_MS; a refused peer ("closing")
## gets KICK_AFTER_MS from its refusal to take the close. A player loading a world may be silent for LOAD_MS from the
## later of its last word and the load's start: a joiner from its welcome on (it says nothing until its world is
## loaded and its view built), and every player at a join's or resync's round trip (every machine re-loads its world
## then) from its "loading" until it says "loaded" or the host has a checkpoint hash, of a turn at or after it
## (load_done). One whose last
## word came soon after its load (settling) gets SETTLE_KICK_MS. Otherwise KICK_AFTER_MS.
static func peer_late(p: Dictionary, now: int) -> bool:
	var seen := int(p.get("seen", 0))
	match String(p.get("state", "")):
		"hello", "proving":
			return now - int(p.get("t0", seen)) > HELLO_TIMEOUT_MS
		"naming":
			return now - int(p.get("t0", seen)) > NAMING_TIMEOUT_MS   # a person is typing: no silence rule
		"closing":
			return now - int(p.get("closing_ms", seen)) > KICK_AFTER_MS
	var load_ms := int(p.get("load_ms", 0))
	if String(p.get("state", "")) == "joining" or load_ms > 0:
		return now - maxi(seen, load_ms) > LOAD_MS
	return now - seen > (SETTLE_KICK_MS if settling(p) else KICK_AFTER_MS)

## v031-settle: has this player's game only just loaded a world, as far as its last word tells? "loaded" goes out after
## one frame, and a slow PC may then stand still again while it makes its first pictures of that world.
static func settling(p: Dictionary) -> bool:
	var at := int(p.get("settle_ms", 0))   # when its last load ended, 0 = it loads now, or never did
	return at > 0 and int(p.get("load_ms", 0)) == 0 and int(p.get("seen", 0)) - at <= SETTLE_FOR_MS

## (log) which of peer_late's limits a silent player ran into; "" = not in the world yet.
static func _limit_words(p: Dictionary) -> String:
	var state := String(p.get("state", ""))
	if state == "joining" or (state == "active" and int(p.get("load_ms", 0)) > 0):
		return " (%d s: loading the world)" % (LOAD_MS / 1000)
	if state != "active":
		return ""
	return (" (%d s: the silence limit after a load)" % (SETTLE_KICK_MS / 1000)) if settling(p) else " (%d s)" % (KICK_AFTER_MS / 1000)

## v021-drop: does this message show the peer is past the world load that began at turn `load_u`? Only its "loaded"
## (lane join-hitch: the first frame after its view was built) or a checkpoint hash (up to 6 s later; an older game says
## nothing else) of turn load_u or later does: inputs are sent `delay` turns ahead, so they can predate the load.
static func load_done(load_u: int, m: Dictionary) -> bool:
	return _str(m.get("t")) in ["loaded", "hash"] and (m.get("u") is float or m.get("u") is int) and _num(m.u) >= load_u

## Host: this player is told to load the world of turn `u`. `loads` holds the loads it has not answered yet: each takes
## one answer (_load_answered), and one that comes before this host is done itself counts from when it came.
func _load_told(p: Dictionary, u: int) -> void:
	if u > int(p.get("load_u", 0)):
		p["load_u"] = u
		p["loads"] = p.get("loads", []) + [u]

## Host: does `m` answer a load this player was told of? It is used up then (and any before it). Nothing answers a load
## nobody told it of, nor speaks for a turn this host has not reached. (A joiner whose colony was still on its way names
## a later turn than the load's: so not only the very same turn counts.) Cross-fix b3: false while the load this player is
## at now is still open (the answer was to an older one): its time goes on.
static func _load_answered(p: Dictionary, m: Dictionary, turn: int) -> bool:
	var loads: Array = p.get("loads", [])
	if loads.is_empty() or not load_done(int(loads[0]), m) or _num(m.u) > turn:
		return false
	p["loads"] = loads.filter(func(u): return not load_done(u, m))
	return not p.loads.has(int(p.get("load_at", 0)))

## Host: this player loads a world from now on: peer_late gives it LOAD_MS until its answer. A joiner's begins at its
## welcome, and again when its world goes out; every load of a player in the world when its game says "loading".
func _load_begins(p: Dictionary) -> void:
	p["load_ms"] = Time.get_ticks_msec()
	p["settle_ms"] = 0

## Host: this player's load is over: the settling time starts (v031-settle). The turn it kept waiting while it loaded is
## not held against it: its first input may be here a moment after its "loaded".
func _load_ended(p: Dictionary, now: int) -> void:
	p["load_ms"] = 0
	p["settle_ms"] = now
	p["held"] = 0
	p["settle_held"] = 0

# Check before host_input fills the slot. A second input for this turn cannot count.
func _note_wait(p: Dictionary, ms: int) -> void:
	if ms <= SLOW_WAIT_MS or p.state != "active" or int(p.get("load_ms", 0)) > 0:
		return
	if ls.sim == null or ls.sim.paused or ls.stopped != "" or int(p.get("loaded_during", -1)) == ls.turn:
		return
	if ls.missing().has(int(p.slot)):
		p["wait_count"] = int(p.get("wait_count", 0)) + 1
		p["wait_max"] = maxi(ms, int(p.get("wait_max", 0)))

func _log_waits(now: int, gap := 0) -> void:
	if gap > SLOW_WAIT_MS and not _join_snapshot and ls.sim != null and not ls.sim.paused and ls.stopped == "" and not idle():
		_pause_count += 1
		_pause_max = maxi(_pause_max, gap)
	_join_snapshot = false
	if now < _wait_log_at:
		return
	_wait_log_at = now + WAIT_LOG_MS
	var summary := ""
	for id in _peers:
		var p: Dictionary = _peers[id]
		var n := int(p.get("wait_count", 0))
		if n == 0 or p.state != "active":
			continue
		if summary != "":
			summary += ", "
		summary += "%s %d %s, longest %d ms" % [String(p.name), n, "time" if n == 1 else "times", int(p.wait_max)]
		p["wait_count"] = 0
		p["wait_max"] = 0
	if summary != "":
		summary = "waited for " + summary
	if _pause_count > 0:
		if summary != "":
			summary += "; "
		summary += "this PC paused %d %s, longest %d ms" % [_pause_count, "time" if _pause_count == 1 else "times", _pause_max]
		_pause_count = 0
		_pause_max = 0
	if summary != "":
		_log("net: last minute " + summary)

## net-fix B2: is this player out for holding the world up? `held` = how long the turn the world stands at has waited for
## its input (_watch_inputs). A ping proves a connection, not a game: only input moves the world, so this does not look
## at p.seen, but to tell whether a load has just ended (settling: SETTLE_KICK_MS). A player loading a world has LOAD_MS
## from the load's start, whatever it sends meanwhile.
static func input_late(p: Dictionary, now: int, limit := NO_INPUT_MS) -> bool:
	var load_ms := int(p.get("load_ms", 0))
	if load_ms > 0 and now - load_ms <= LOAD_MS:
		return false
	return int(p.get("held", 0)) > _held_limit(p, limit)

## How long this player may hold up one turn. The long wait after a load is there once: what it held up since then is added
## up over the turns (settle_held), and when that is SETTLE_KICK_MS the ordinary limit is back.
static func _held_limit(p: Dictionary, limit: int) -> int:
	return maxi(limit, SETTLE_KICK_MS) if settling(p) and int(p.get("settle_held", 0)) <= SETTLE_KICK_MS else limit

## net-fix B2: host, each poll (every waiting packet has been read): count how long each missing player has held up the
## turn the world stands at, and take out one past the limit. A turn that runs starts everyone at 0 again, so a slow
## player is never taken out here (the others see its name, and the admin can kick it).
func _watch_inputs(now: int, gap: int) -> void:
	if ls.sim == null or ls.stopped != "" or ls.stall_ms() <= 0:
		return
	var miss := ls.missing()
	for id in _peers.keys():
		var p: Dictionary = _peers[id]
		if int(p.slot) < 0:
			continue
		if int(p.get("held_u", -1)) != ls.turn or not miss.has(int(p.slot)):
			p["held_u"] = ls.turn
			p["held"] = 0
			continue
		p["held"] = int(p.get("held", 0)) + mini(gap, HELD_STEP_MS)
		if settling(p):
			p["settle_held"] = int(p.get("settle_held", 0)) + mini(gap, HELD_STEP_MS)
		if input_late(p, now, no_input_ms):
			var most := _held_limit(p, no_input_ms)
			_log("%s: no input for turn %d, last heard %d ms ago%s" % [String(p.name), ls.turn, now - int(p.seen),
				_limit_words(p) if int(p.get("load_ms", 0)) > 0 else " (%d s: the limit for holding the world up%s)" % [
				most / 1000, " after a load" if most > no_input_ms else ""]])
			_time_out(id, int(p.held), T_NO_INPUT_GUEST, T_NO_INPUT_HOST)

## v021-drop: words for a player the host stopped hearing from (peer_late). The guest's line rides on a 4001 close
## (close_why shows it), so a game that was only slow says why it is out, never a bare "Lost connection".
const T_TIMED_OUT_GUEST := "Timed out: the host heard nothing from your game for %d seconds. Join again to carry on."
const T_TIMED_OUT_HOST := "%s timed out (nothing heard from their game for %d s). They can join again."
const T_NO_INPUT_GUEST := "Timed out: the world waited %d seconds for your game to play on. Join again to carry on."
const T_NO_INPUT_HOST := "%s timed out (the world waited %d s for their game). They can join again."

## Host: a peer silent past peer_late, or holding the world up (input_late): out of the world (as _drop, its colony
## stays offline) and told why.
func _time_out(id: int, silent_ms: int, guest := T_TIMED_OUT_GUEST, host := T_TIMED_OUT_HOST) -> void:
	var p: Dictionary = _peers[id]
	var secs := maxi(1, silent_ms / 1000)
	if int(p.slot) >= 0:
		_host_remove(int(p.slot))
		p.slot = -1
		_log(host % [String(p.name), secs])
		_say(host % [String(p.name), secs])
		if p.state == "active" and int(p.pid) >= 0:
			_sys_out(int(p.pid), "leave", "timed out")
		roster_changed.emit()
	_refuse(id, guest % secs)

## The same player (key) joined again while this window was still in: what this window says.
const T_ELSEWHERE := "You joined this world from another window or computer, so it closed here."

func _drop(id: int, why: String) -> void:
	var p: Dictionary = _peers[id]
	if int(p.slot) >= 0:
		_host_remove(int(p.slot))
		p.slot = -1
		_log("%s %s" % [String(p.name), why])
		_say("%s %s" % [String(p.name), why])
		if p.state == "active" and why != "reconnected" and int(p.pid) >= 0:
			_sys_out(int(p.pid), "leave", why)
		roster_changed.emit()
	if p.ws.get_ready_state() != WebSocketPeer.STATE_CLOSED:
		if why == "reconnected":
			p.ws.close(4001, T_ELSEWHERE)   # (as _refuse: close_why shows it)
		else:
			p.ws.close()
	_peers.erase(id)

# --- Host admin (MP-UI's player list) ----------------------------------------------------------------------------

## Remove a player now: their colony stays (offline) and they can rejoin. Returns "" or why not.
func kick(pid: int, why := "Removed by the host") -> String:
	if role == "client":
		return _ask("kick", pid, "", "The host cannot remove themselves.")
	if role != "host" or pid == 0:
		return "The host cannot remove themselves."
	var id := _peer_of_pid(pid)
	if id < 0:
		return "That player is not here."
	var p: Dictionary = _peers[id]
	_say("%s was removed" % String(p.name))
	_log("%s was removed (%s)" % [String(p.name), why])
	if int(p.slot) >= 0:
		_host_remove(int(p.slot))
		p.slot = -1
	_refuse(id, why)
	roster_changed.emit()
	return ""

## Kick and never let this player's key back in (their colony stays, offline). net-fix B5: a key is a file they can
## delete, so every code they may know stops as well: the invite code is a new one (the admin's player list shows it),
## their colony's claim and link codes are gone, and someone still picking names came in on the old code: they need
## the new one. Everyone who has a colony comes back by key, without a code.
func ban(pid: int) -> String:
	if role == "client":
		return _ask("ban", pid, "", "The host cannot ban themselves.")
	if role != "host" or pid == 0:
		return "The host cannot ban themselves."
	var ks: Array = wm.keys_of(pid)   # every PC of the colony (its own key and the linked ones)
	if ks.is_empty():
		for p in _peers.values():
			if int(p.pid) == pid and String(p.kh) != "":
				ks = [String(p.kh)]
	if ks.is_empty():
		return "No player key is known for that colony."
	for kh in ks:
		wm.ban(kh)
	if ls != null:
		_host_sys(Commands.player_banned(0, pid))   # offers to them would wait for ever
	if _peer_of_pid(pid) >= 0:
		kick(pid, "You can't join this world")
	_host_sys(Commands.towns_home(0, pid))   # war-l6: he can't come back, so the towns he took go home (after a kick they stay his)
	wm.cancel_claim(pid)
	wm.cancel_link(pid)
	for id in _peers.keys():
		if String(_peers[id].state) == "naming":
			_refuse(id, "The invite code changed. Ask the host for the new one.")
	rotate_code()
	roster_changed.emit()
	return ""

## A new invite code: the old one stops working for new players; everyone who has a colony still rejoins.
func rotate_code() -> String:
	if role == "client":   # (an admin client: the new code arrives in admin_info)
		_ask("rotate_code")
		return ""
	code = new_code()
	wm.set_code(code)
	_say("New invite code: %s" % code)
	_send_admin_info()
	return code

## Move colony pid to a new PC: a new one-time claim code for it (any older one stops). Returns "" or why not;
## the code is claim_info(pid).code.
func new_claim(pid: int) -> String:
	if role == "client":
		return _ask("new_claim", pid, "", "Only the host can move a colony.")
	if role != "host":
		return "Only the host can move a colony."
	if pid == 0 or pid == my_pid:
		return "The host's own colony can't be moved."
	if pid < 0 or pid >= ls.host_next_pid():
		return "That colony has not joined yet."
	var c := new_code()
	while wm.code_taken(normalize_code(c)):   # never equal to the invite, another claim or a link code
		c = new_code()
	wm.set_claim(pid, c, _now())
	_log("made a claim code for colony %d" % pid)
	roster_changed.emit()
	return ""

## Host: colony pid's working claim {code, expires (unix seconds)}, or {}.
func claim_info(pid: int) -> Dictionary:
	if role == "client":   # an admin client: from the last admin_info
		return _admin_info.get("claims", {}).get(str(pid), {})
	return wm.claim_of(pid, _now()) if role == "host" else {}

## Host: stop colony pid's claim code. Returns "" or why not.
func cancel_claim(pid: int) -> String:
	if role == "client":
		return _ask("cancel_claim", pid, "", "Only the host can move a colony.")
	if role != "host":
		return "Only the host can move a colony."
	if wm.claim_of(pid, _now()).is_empty():
		return "That colony has no claim code."
	wm.cancel_claim(pid)
	roster_changed.emit()
	return ""

func _now() -> int:
	return clock_override if clock_override >= 0 else WorldMp.now()

# --- Server mode + Link another PC (lane server-mode) ----------------------------------------------------------------

## May this end run the host's admin (kick, ban, codes, links)? The host when it plays (normal hosting), or the client
## playing colony 0 on a server (its welcome said "admin").
func is_admin() -> bool:
	return (role == "host" and not server) or (role == "client" and _admin)

## The world runs as a server: this host, or the server this client joined (its welcome said "server").
func server_mode() -> bool:
	return (role == "host" and server) or (role == "client" and _srv)

## Client: ask the server for an admin op (the answer arrives as admin_note(op, why) + roster_changed).
func _ask(op: String, pid := -1, pc := "", why_not := NOT_ADMIN) -> String:
	if not _admin:   # a plain client keeps the message it always had (normal hosting unchanged)
		return why_not
	_send_client({"t": "admin", "op": op, "pid": pid, "id": pc})
	return ""

## Add another PC to colony pid: a new one-time link code for it (any older one stops). Returns "" or why not; the code
## is link_info(pid).code.
func new_link(pid: int) -> String:
	if role == "client":
		return _ask("new_link", pid)
	if role != "host":
		return NOT_ADMIN
	if pid == 0 and not server:
		return "The host's colony can be linked only when the world runs as a server."
	if pid < 0 or pid >= ls.host_next_pid():
		return "That colony has not joined yet."
	var c := new_code()
	while wm.code_taken(normalize_code(c)):   # never equal to the invite, a claim or another link code
		c = new_code()
	wm.set_link(pid, c, _now())
	_log("made a link code for colony %d" % pid)
	roster_changed.emit()
	return ""

## Colony pid's working link code {code, expires (unix seconds)}, or {} (host; an admin client: the last admin_info).
func link_info(pid: int) -> Dictionary:
	if role == "client":
		return _admin_info.get("links", {}).get(str(pid), {})
	return wm.link_of(pid, _now()) if role == "host" else {}

## Stop colony pid's link code. Returns "" or why not.
func cancel_link(pid: int) -> String:
	if role == "client":
		return _ask("cancel_link", pid)
	if role != "host":
		return NOT_ADMIN
	if wm.link_of(pid, _now()).is_empty():
		return "That colony has no link code."
	wm.cancel_link(pid)
	roster_changed.emit()
	return ""

## The PCs of colony pid: [{id (first 8 hex characters of the key HASH, never the key), added (unix seconds it was
## linked; 0 = the colony's own PC), linked (an added PC), online}] (the own PC first, then linked ones by time).
func linked_pcs(pid: int) -> Array:
	if role == "client":
		return _admin_info.get("pcs", {}).get(str(pid), [])
	if role != "host":
		return []
	var out: Array = []
	for kh in wm.keys_of(pid):
		var on: bool = kh == _host_kh and not server   # (a host plays its own colony on this PC)
		for p in _peers.values():
			if String(p.kh) == kh and int(p.slot) >= 0:
				on = true
		out.append({"id": _pc_id(kh), "added": int(wm.linked.get(kh, 0)), "linked": wm.is_linked(kh),
			"online": on})
	return out

static func _pc_id(kh: String) -> String:
	return kh.trim_prefix(PlayerId.ID_PREFIX).left(8)

## Lane net-key: {"on": old keys still work here, "pids": the colonies with a PC still on one} (host; an admin client:
## the last admin_info).
func old_keys() -> Dictionary:
	if role == "client":
		return _admin_info.get("old_keys", {"on": true, "pids": []})
	return {"on": not wm.old_off, "pids": wm.old_pids()}

## Take old keys here or not. Off: a colony still on one needs a claim code. Returns "" or why not.
func set_old_keys(on: bool) -> String:
	if role == "client":
		return _ask("old_keys", -1, "on" if on else "off")
	if role != "host":
		return NOT_ADMIN
	wm.set_old_off(not on)
	_log("old player keys are %s" % ("on" if on else "off"))
	roster_changed.emit()
	return ""

## Remove linked PC `pc` (an id from linked_pcs) from colony pid: its key is forgotten; if it is playing it leaves now.
## The colony's own PC can't be removed this way (Move to new PC replaces it). Returns "" or why not.
func unlink(pid: int, pc: String) -> String:
	if role == "client":
		return _ask("unlink", pid, pc)
	if role != "host":
		return NOT_ADMIN
	var kh := ""
	for k in wm.keys_of(pid):
		if pc != "" and _pc_id(k) == pc:
			kh = String(k)
	if kh == "":
		return "That PC is not linked to this colony."
	if not wm.is_linked(kh):
		return "Only a linked PC can be removed."
	for other in _peers.keys():
		var op: Dictionary = _peers[other]
		if String(op.kh) == kh and String(op.state) != "closing":
			if int(op.slot) >= 0:
				_host_remove(int(op.slot))
				op.slot = -1
				_say("%s left (PC unlinked)" % String(op.name))
			_refuse(other, "This PC was unlinked from its colony.")
	wm.unlink(kh)
	_log("a PC was unlinked from colony %d" % pid)
	roster_changed.emit()
	return ""

## Server: stop it (the admin's "stop"): every player is refused "The server was stopped." now, then stop_requested
## (main saves and quits; let a frame or two pass first so the closes go out). Returns "" or why not.
func stop_server() -> String:
	if role == "client":
		return _ask("stop")
	if role != "host" or not server:
		return "This world is not running as a server."
	for id in _peers.keys():
		if String(_peers[id].state) != "closing":
			_refuse(id, "The server was stopped.")
	_log("the server was stopped by its admin")
	stop_requested.emit()
	return ""

## Colony pid is banned: any of its keys is (ban bans them all).
func _pid_banned(pid: int) -> bool:
	for kh in wm.keys_of(pid):
		if wm.is_banned(kh):
			return true
	return false

## Host (server): admin {op, pid, id} from a client. Only the peer playing colony 0 may; anyone else gets NOT_ADMIN.
func _admin_msg(id: int, m: Dictionary) -> void:
	var p: Dictionary = _peers[id]
	if p.state != "joining" and p.state != "active":   # net-fix B6: not a player (yet): no answer, no work for the admin
		return
	var op := _str(m.get("op"))
	var pid := _num(m.get("pid"))
	if server and (op == "grant" or op == "deny"):   # the answer to a world_ask (normal hosting: admin_result as before)
		_world_answer(id, p, op, _str(m.get("id")))
		return
	var why := NOT_ADMIN
	if server and int(p.pid) == 0 and (p.state == "joining" or p.state == "active"):
		match op:
			"kick": why = kick(pid)
			"ban": why = ban(pid)
			"rotate_code":
				rotate_code()
				why = ""
			"new_claim": why = new_claim(pid)
			"cancel_claim": why = cancel_claim(pid)
			"new_link": why = new_link(pid)
			"cancel_link": why = cancel_link(pid)
			"unlink": why = unlink(pid, _str(m.get("id")))
			"old_keys": why = set_old_keys(_str(m.get("id")) == "on") if _str(m.get("id")) in ["on", "off"] else "Unknown request."
			"stop": why = stop_server()
			_: why = "Unknown request."
		_log("admin %s colony %d: %s" % [op, pid, why if why != "" else "done"])
	if _peers.has(id) and String(p.state) != "closing":
		_queue(id, JSON.stringify({"t": "admin_result", "op": op, "why": why}))
		if int(p.pid) == 0:   # net-fix B6: (nobody else's words changed anything the admin sees)
			_send_admin_info()

## Host (server): the admin's view {code, claims, links, pcs, banned, old_keys} to every peer playing colony 0.
func _send_admin_info() -> void:
	if role != "host" or not server or ls.sim == null:
		return
	var to: Array = []
	for id in _peers:
		var p: Dictionary = _peers[id]
		if int(p.pid) == 0 and (p.state == "joining" or p.state == "active"):
			to.append(id)
	if to.is_empty():
		return
	var t := _now()
	var claims := {}
	var links := {}
	var pcs := {}
	var bans: Array = []
	for pid in ls.host_next_pid():
		var c: Dictionary = wm.claim_of(pid, t)
		if not c.is_empty():
			claims[str(pid)] = c
		var l: Dictionary = wm.link_of(pid, t)
		if not l.is_empty():
			links[str(pid)] = l
		pcs[str(pid)] = linked_pcs(pid)
		if _pid_banned(pid):
			bans.append(pid)
	var msg := JSON.stringify({"t": "admin_info", "code": code, "claims": claims, "links": links, "pcs": pcs,
		"banned": bans, "old_keys": old_keys()})
	for id in to:
		_queue(id, msg)

## ls.request: a player's WORLD change. On a server colony 0's player is the admin: granted (next bundle); anyone
## else's goes to the admin (world_ask), or is dropped with a log line when no admin is online. Normal hosting:
## world_request (the host decides: grant(cmd, pid) / deny(cmd, pid)).
func _on_request(_slot: int, pid: int, cmd: Dictionary) -> void:
	_in_build = true   # (the lockstep asks while it builds a bundle: what we queue now goes in the next one)
	if server and role == "host" and pid == 0:
		_host_sys(cmd)
		return
	if String(cmd.get("type", "")) == "cheat":
		# v030-last: a cheat acts on the colony in its "pid" (none = colony 0) and the card names only who asks, so a
		# player's request is for his own colony, whatever his client wrote.
		cmd = cmd.duplicate()
		cmd["pid"] = pid
	if ask_every_ms > 0 and _ask_at.has(pid) and Time.get_ticks_msec() - int(_ask_at[pid]) < ask_every_ms:
		_ask_wait.get_or_add(pid, {})[String(cmd.get("type", ""))] = cmd
		return
	_pass_on(pid, cmd)

## Host: hand a player's request to whoever answers it, and start his ask_every_ms.
func _pass_on(pid: int, cmd: Dictionary) -> void:
	_ask_n += 1
	var ask_id := str(_ask_n)
	if server and _admin_peer() < 0:
		if _log_due("no_admin"):   # net-fix B8: a player may ask every turn
			_log("dropped colony %d's world request (%s): no admin online" % [pid, String(cmd.get("type", "?"))])
		return
	_ask_at[pid] = Time.get_ticks_msec()
	if not server:
		_hold(ask_id, pid, cmd)
		world_request.emit(pid, cmd)
		return
	_hold(ask_id, pid, cmd)
	_queue(_admin_peer(), JSON.stringify({"t": "world_ask", "id": ask_id, "pid": pid, "cmd": cmd}))

## Host: the requests that came too soon (ask_every_ms), one per player each time his wait is over.
func _late_asks(now: int) -> void:
	for pid: int in _ask_wait.keys():
		if _ask_at.has(pid) and now - int(_ask_at[pid]) < ask_every_ms:
			continue
		var waiting: Dictionary = _ask_wait[pid]
		if _peer_of_pid(pid) < 0:   # (he left)
			waiting.clear()
		while not waiting.is_empty():
			var ty: String = waiting.keys()[0]
			var cmd: Dictionary = waiting[ty]
			waiting.erase(ty)
			if not _is_held(pid, ty, cmd):
				_pass_on(pid, cmd)
				break
		if waiting.is_empty():
			_ask_wait.erase(pid)

## Is this very request (its tick aside) on the card already?
func _is_held(pid: int, ty: String, cmd: Dictionary) -> bool:
	_prune_asks()
	var a: Dictionary = _asks.get("%d:%s" % [pid, ty], {})
	if a.is_empty():
		return false
	var x: Dictionary = (a.cmd as Dictionary).duplicate()
	var y := cmd.duplicate()
	x.erase("tick")
	y.erase("tick")
	return x == y

## Host (server): the connection playing colony 0 (the admin), -1 = none online.
func _admin_peer() -> int:
	for id in _peers:
		var p: Dictionary = _peers[id]
		if int(p.pid) == 0 and (p.state == "joining" or p.state == "active"):
			return id
	return -1

## Keep a WORLD request for an answer: one per colony per type (a newer one replaces it), for ASK_SECONDS.
func _hold(ask_id: String, pid: int, cmd: Dictionary) -> void:
	_asks["%d:%s" % [pid, String(cmd.get("type", ""))]] = {"id": ask_id, "pid": pid, "cmd": cmd, "until": _now() + ASK_SECONDS}

func _prune_asks() -> void:
	var t := _now()
	for k in _asks.keys():
		if int(_asks[k].until) <= t:
			_asks.erase(k)

## The waiting request for exactly cmd from pid (-1 = anyone's, the oldest); "" = none.
func _ask_key(cmd: Dictionary, pid: int) -> String:
	_prune_asks()
	var best := ""
	for k in _asks:
		var a: Dictionary = _asks[k]
		if (pid < 0 or int(a.pid) == pid) and a.cmd == cmd and (best == "" or int(a.id) < int(_asks[best].id)):
			best = k
	return best

## The WORLD requests waiting for this end's answer, oldest first: [{id, pid, cmd}] (the host; a server's admin client
## gets them through world_ask; anyone else: []).
func world_requests() -> Array:
	_prune_asks()
	var out: Array = []
	for k in _asks:
		var a: Dictionary = _asks[k]
		out.append({"id": String(a.id), "pid": int(a.pid), "cmd": a.cmd})
	out.sort_custom(func(x, y): return int(x.id) < int(y.id))
	return out

## Host (server): the admin's answer to world_ask {id}: grant runs the cmd this host holds (next bundle), deny forgets
## it; the answer goes back as world_done {id, op, why} (not admin_result: the player list's notes stay for admin ops).
func _world_answer(id: int, p: Dictionary, op: String, ask_id: String) -> void:
	var why := NOT_ADMIN
	if int(p.pid) == 0 and (p.state == "joining" or p.state == "active"):
		_prune_asks()
		var hit := ""
		for k in _asks:
			if String(_asks[k].id) == ask_id:
				hit = k
		why = ASK_GONE
		if hit != "":
			var a: Dictionary = _asks[hit]
			_asks.erase(hit)
			if op == "grant":
				_ask_at.erase(int(a.pid))   # orders-hard S3: he was heard: the next one need not wait
				_host_sys(a.cmd)
			why = ""
			_log("admin %s colony %d's world request (%s)" % [op, int(a.pid), String(a.cmd.get("type", "?"))])
	if _peers.has(id) and String(p.state) != "closing":
		_queue(id, JSON.stringify({"t": "world_done", "id": ask_id, "op": op, "why": why}))

## Everyone with a colony here: [{pid, name, civ, color, online, host, me, banned, claim, ping, late}] (host and
## clients; claim = the host's working claim code for that colony, "" otherwise and always "" on clients; ping = ping_of;
## late = the world is waiting for this player now).
func players_info() -> Array:
	var out: Array = []
	var s = ls.sim
	if s == null:
		return out
	var on := {}
	for slot in ls.roster:
		on[int(ls.roster[slot].get("pid", slot))] = true
	var n: int = ls.host_next_pid() if role == "host" else s.players.size()
	for pid in n:
		var nm := _seat(pid)
		out.append({"pid": pid, "name": nm[0], "civ": nm[1],
			"color": int(s.players[pid].color) if pid < s.players.size() else pid % 6,
			"online": on.has(pid), "host": pid == 0, "me": pid == my_pid,
			"banned": _pid_banned(pid) if role == "host" else _admin_info.get("banned", []).has(pid),
			"claim": String(claim_info(pid).get("code", "")),
			"ping": ping_of(pid) if on.has(pid) else -1, "late": _late.has(pid),
			"landing": pid >= s.players.size()})   # JOINSPREAD: in, colony still finding a place to land (host's list)
	return out

## A player's round trip in ms, or -1 (the host's own colony: the list shows "Host"; not measured yet; offline).
## A client's own row is its own measurement; everyone else's comes from the host's table.
func ping_of(pid: int) -> int:
	if pid == 0 and not server_mode():
		return -1
	if role == "client" and pid == my_pid:
		return my_ping
	return int(_pings.get(pid, -1))

## The world's name for lists (the planet name, as the title's Rejoin list shows it), "" before a world is attached.
## Lane v021-names: the host's meta name (world_name; a guest's comes from the welcome), the seed's name only when none.
func world_title() -> String:
	return WorldStore.shown_planet(world_name, int(ls.sim.seed)) if ls.sim != null else ""

## Pids the world is waiting for right now (the host's "Waiting for ..." line).
func late_pids() -> Array:
	return _late.duplicate()

## Every PING_EVERY_MS. Host: broadcast the table measured so far, then ping every active peer. Client: ping the host.
func _ping_round(now: int) -> void:
	_ping_at = now + PING_EVERY_MS
	if role == "host":
		var table := {}
		for id in _peers:
			var p: Dictionary = _peers[id]
			if p.state == "active" and int(p.slot) >= 0 and int(p.pid) >= 0 and int(p.rtt) >= 0:
				table[int(p.pid)] = int(p.rtt)
		_pings = table
		var msg := JSON.stringify({"t": "pings", "p": Ping.to_wire(table), "late": _late})
		var ping := JSON.stringify({"t": "ping", "ms": now})
		for id in _peers:
			if _peers[id].state == "active":
				_queue(id, msg)
				_queue(id, ping)
		pings_changed.emit()
	elif role == "client":
		_send_client({"t": "ping", "ms": now})

## Answer a WORLD request (world_request / world_requests): grant runs cmd for everyone in the next bundle, deny drops
## it. pid = who asked (-1 = whoever asked for exactly this, the oldest). The host applies cmd (any cmd, as always); a
## server's admin client sends the answer for the request it holds (the server runs its own copy). "" or why not.
func grant(cmd: Dictionary, pid := -1) -> String:
	return _answer("grant", cmd, pid)

func deny(cmd: Dictionary, pid := -1) -> String:
	return _answer("deny", cmd, pid)

func _answer(op: String, cmd: Dictionary, pid: int) -> String:
	var k := _ask_key(cmd, pid)
	if role == "host":
		if k == "" and pid >= 0:   # a player's request that is no longer there (without a pid the host acts for himself)
			return ASK_GONE
		if k != "":
			if op == "grant":
				_ask_at.erase(int(_asks[k].pid))   # orders-hard S3: he was heard: the next one need not wait
			_asks.erase(k)
		if op == "grant":
			_host_sys(cmd)
		return ""
	if role != "client" or not _admin:
		return NOT_ADMIN
	if k == "":
		return ASK_GONE
	var a: Dictionary = _asks[k]
	_asks.erase(k)
	_send_client({"t": "admin", "op": op, "pid": int(a.pid), "id": String(a.id)})
	return ""

## The world's PvP lobby setting (default true; the host's mp.json, read before hosting too).
func pvp() -> bool:
	return bool(wm.setting("pvp"))

## Host: switch PvP for this world. Saved in mp.json; a change grants {"type": "pvp", "on": on} (runs for everyone
## in the next bundle); the same value grants nothing. Returns "" or why it was refused (not the host).
func set_pvp(on: bool) -> String:
	if role != "host":
		return "only the host can change PvP"
	if wm.set_setting("pvp", on):
		grant(pvp_cmd(on))
	return ""

## The WORLD command for the "pvp" lobby setting (the sim side: relations H9).
static func pvp_cmd(on: bool) -> Dictionary:
	return {"type": "pvp", "on": on}

func _peer_of_pid(pid: int) -> int:
	for id in _peers:
		if int(_peers[id].pid) == pid and int(_peers[id].slot) >= 0:
			return id
	return -1

func _peer_of_slot(slot: int) -> int:
	for id in _peers:
		if int(_peers[id].slot) == slot:
			return id
	return -1

func _broadcast_bundle(text: String) -> void:
	_unsent = _unsent_next   # (this bundle carries everything queued before it was built)
	_unsent_next = false
	_in_build = false
	for id in _peers:
		if _peers[id].state == "active":
			_queue(id, text)

func _send_snapshot(slots: Array, turn: int, text: String) -> void:
	var raw_n := 0
	var z: PackedByteArray
	if ls.packed.is_empty():
		var raw := text.to_utf8_buffer()
		raw_n = raw.size()
		z = raw.compress(FileAccess.COMPRESSION_ZSTD)
	else:
		raw_n = ls.packed[0]
		z = ls.packed[1]
	var parts := ceili(float(z.size()) / CHUNK)
	for id in _peers:
		var p: Dictionary = _peers[id]
		# A joiner, or an active player whose world fell out of step (a resync: it goes on from this world).
		if (p.state != "joining" and p.state != "active") or not slots.has(int(p.slot)):
			continue
		var again: bool = p.state == "active"
		if not again:
			_join_snapshot = true
		_queue(id, JSON.stringify({"t": "snap", "u": turn, "me": p.slot, "roster": ls.roster, "parts": parts,
			"raw": raw_n, "z": z.size()}))
		for i in parts:
			_queue(id, z.slice(i * CHUNK, mini((i + 1) * CHUNK, z.size())))
		p.state = "active"
		if not again and int(p.pid) >= 0:
			_sys_out(int(p.pid), "join", "joined")
		_log("sent the world to %s%s: %d KB (%d KB packed), turn %d, heard %d ms ago" % [p.name, " again (desync)" if again else "",
			raw_n / 1024, z.size() / 1024, turn, Time.get_ticks_msec() - int(p.seen)])
		p["snap_ms"] = Time.get_ticks_msec()
		p["heard"] = false
		if not again:
			_load_begins(p)   # v021-drop: a joiner may stay quiet until its world has come, is loaded and its view is built
	# Every machine loads its world again at this turn (Lockstep._round_trip). A player already in the world gets LOAD_MS
	# for it when its game says "loading"; until then the deadline it had stays (join-wait: never 120 s for a dead line).
	for id in _peers:
		if _peers[id].state == "active":
			_load_told(_peers[id], turn)

func _queue(id: int, pkt) -> void:
	_peers[id].q.append(pkt)

func _flush_all() -> void:
	for id in _peers:
		if not _flush(id) and _peers[id].state != "closing":
			_cut_off(id)

## Hands the socket what it has room for. false = net-fix B7: it does not take the next message even when empty, so that
## player would miss a turn for good (and everyone would wait for them): the caller lets them go. net-left: only while the
## socket is open. Their game closed or their line broke: the send fails first and the socket is closed after it. That is
## true here (nothing is owed any more), and the next poll finds it closed and takes them out as "left".
func _flush(id: int) -> bool:
	var p: Dictionary = _peers[id]
	var ws: WebSocketPeer = p.ws
	if ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return true
	var q: Array = p.q
	var sent := 0
	var ok := true
	while sent < q.size():
		var full := ws.get_current_outbound_buffered_amount()
		if full >= MAX_BUFFERED:
			break
		var pkt = q[sent]
		var most: int = pkt.length() * 4 if pkt is String else pkt.size()   # (4 bytes a letter at most)
		if full > 0 and full + most > WS_BUNDLES:
			break                       # a very big one waits until the socket is empty
		if most > WS_BUNDLES and (pkt.to_utf8_buffer().size() if pkt is String else pkt.size()) >= WS_BUNDLES:
			ok = false                  # it will never fit
			break
		var err: int = ws.send_text(pkt) if pkt is String else ws.send(pkt, WebSocketPeer.WRITE_MODE_BINARY)
		if err != OK:
			ok = full > 0 or ws.get_ready_state() != WebSocketPeer.STATE_OPEN   # no room just now: it stays first in line
			break
		sent += 1
	if sent > 0:
		p.q = q.slice(sent)
	return ok

const T_NO_SEND := "The host could not send you the world any more. Join again to carry on."
const T_NO_SEND_HOST := "%s was dropped: a message to them could not be sent."

func _cut_off(id: int) -> void:
	var p: Dictionary = _peers[id]
	_log("a message to %s could not be sent: dropped" % String(p.name))
	p.q = []
	if int(p.slot) >= 0:
		_note_for(T_NO_SEND_HOST % String(p.name))
		_host_remove(int(p.slot))
		p.slot = -1
	_refuse(id, T_NO_SEND)
	roster_changed.emit()

## A checkpoint differs. Nobody stops any more: the host reloads that player's world from its own at the next bundle
## (Lockstep.host_resync); a client tells the host (desync_seen, a second trigger) and shows "reloading" meanwhile.
func _on_desync(info: Dictionary) -> void:
	_log("DESYNC " + JSON.stringify(info))
	if role == "host":
		if bool(info.get("healing", false)):
			var who := String(ls.roster.get(int(info.get("who", -1)), {}).get("name", "A player"))
			_note_for("%s's world fell out of step: sending them yours." % who)
	else:
		_send_client({"t": "desync_seen", "info": info})

## The desync healed: this machine loaded the host's world (client), or sent it (host).
func _on_resynced(info: Dictionary) -> void:
	_log("RESYNC " + JSON.stringify(info))
	if role == "client":
		_note_for("Your world fell out of step with the host's: reloaded it. Carry on.")

## Host: a player desynced RESYNC_MAX times in a few minutes (a reload does not fix it): drop them; they can rejoin.
func _on_resync_refused(slot: int, why: String) -> void:
	var id := _peer_of_slot(slot)
	if id < 0:
		return
	var p: Dictionary = _peers[id]
	_log("%s keeps desyncing: dropped (%s)" % [String(p.name), why])
	_note_for("%s keeps falling out of step: they need to rejoin." % String(p.name))
	_host_remove(slot)
	p.slot = -1
	_refuse(id, why)
	roster_changed.emit()

func _note_for(t: String) -> void:
	_note = t
	_note_until = Time.get_ticks_msec() + NOTE_MS
	status.emit(t)

## Host: a window hash differed; ask that player for its per-part records to name the part (section 2 report).
func _want_parts(slot: int, u: int) -> void:
	var id := _peer_of_slot(slot)
	if id < 0:
		return
	var open: Array = _peers[id].get_or_add("parts_u", [])
	if not open.has(u):
		open.append(u)
		if open.size() > PARTS_ASKED:
			open.pop_front()
		_queue(id, JSON.stringify({"t": "parts?", "u": u}))

## Host: the part that differs is known (the desync is healing meanwhile); it goes in every log, for the bug report.
func _on_desync_part(text: String, info: Dictionary) -> void:
	_log("DESYNC PART %s %s" % [text, JSON.stringify(info)])
	for id in _peers:
		if _peers[id].state == "active":
			_queue(id, JSON.stringify({"t": "desync_part", "why": text, "info": info}))

# --- Client --------------------------------------------------------------------------------------------------------

## Join a world. name / civ are used if the host does not know this player key yet (a new colony): with nothing
## connected to need_names they are sent at once; MP-UI connects need_names and calls send_names itself. A player
## who already has a colony there comes back to it (its names are kept; the code may be blank or old).
func start_join(url: String, p_code: String, name: String, civ := "", p_claim := "") -> String:
	var why := name_error(name.strip_edges()) if name.strip_edges() != "" or need_names.get_connections().is_empty() else ""
	if why != "":
		return why
	var nc := normalize_code(p_code).length()
	if nc != 8 and nc != 0:
		return "An invite code has 8 letters and numbers."
	var cc := normalize_code(p_claim).length()
	if cc != 8 and cc != 0:
		return "A claim code has 8 letters and numbers."
	if PlayerId.address_of(url) == "":
		return "That is not a server's address."
	_url = url
	var ready: bool = player_id().ready()   # (else its key is being made: _poll_client connects after that)
	if ready:
		why = _dial()
		if why != "":
			return why
	role = "client"
	code = p_code
	claim = p_claim.strip_edges()
	my_name = name.strip_edges()
	my_civ = civ.strip_edges()
	_say("Connecting..." if ready else "Setting up your player key...")
	return ""

## Client: connect to _url. Returns "" or why not.
func _dial() -> String:
	if player_id().error != "":
		return player_id().error
	_ws = WebSocketPeer.new()
	_ws.inbound_buffer_size = WS_BUNDLES
	_ws.outbound_buffer_size = WS_BUFFER
	_ws.max_queued_packets = 8192
	var err := _ws.connect_to_url(_url)
	_join_at = Time.get_ticks_msec()
	return "" if err == OK else "Could not connect (%s)." % error_string(err)

## Client: the names for a new colony (after need_names or names_refused).
func send_names(name: String, civ := "") -> void:
	my_name = name.strip_edges()
	my_civ = civ.strip_edges() if civ.strip_edges() != "" else default_civ(my_name)
	_send_client({"t": "names", "name": my_name, "civ": my_civ})
	_say("Joining...")

func _poll_client() -> void:
	if _send_failed and not _ended:
		_ws.close()
		_end("Your game could not reach the host any more. Join again to carry on.")
		return
	if _ws == null:   # lane net-key: this player's key is still being made
		if _ended or not player_id().ready():
			return
		var why := _dial()
		if why != "":
			_end(why)
			return
		_say("Connecting...")
	_ws.poll()
	var st := _ws.get_ready_state()
	if st == WebSocketPeer.STATE_OPEN and not _hello_sent:
		_hello_sent = true
		var hello := {"t": "hello", "proto": PROTO, "ver": game_version(), "code": code, "pub": player_id().pub}
		if normalize_code(claim) != "":
			hello["claim"] = claim
		_send_client(hello)
		_say("Joining...")
	var heard := false
	while _ws.get_available_packet_count() > 0 and not _ended:   # (also after a close: a refusal arrives just before it)
		var pkt := _ws.get_packet()
		heard = true
		if not _ws.was_string_packet():
			_snap_chunk(pkt)
			continue
		var m = JSON.parse_string(pkt.get_string_from_utf8())
		if typeof(m) != TYPE_DICTIONARY:
			continue
		if not m.has("t"):
			ls.client_bundle(m)
			continue
		match String(m.t):
			"refuse":   # (v0.2.2: an older host's version line is re-worded when this joiner is the newer one)
				var no := DevBuild.joiner_refusal_text(String(m.get("why", "The host refused.")))
				_end(no + ("\n" + String(player_id().note) if no == WRONG_CODE and player_id().note != "" else ""))
				return
			"prove":   # lane net-key: sign the server's nonce, once, for the address this player dialled
				if not _proof_sent and PlayerId.is_hex(_str(m.get("nonce")), 64):
					_proof_sent = true
					_send_client(player_id().proof(m.nonce, PlayerId.address_of(_url)))
			"who":
				if bool(m.get("known", false)):
					my_name = String(m.get("name", my_name))
					my_civ = String(m.get("civ", my_civ))
				elif need_names.get_connections().is_empty():
					send_names(my_name, my_civ)
				else:
					_say("Pick your names")
					need_names.emit()
					if player_id().note != "":   # never a new player without a word about it
						_say(player_id().note)
			"names_refused":
				var why := String(m.get("why", "Pick other names."))
				if names_refused.get_connections().is_empty():
					_end(why)
					return
				_say(why)
				names_refused.emit(String(m.get("field", "name")), why)
			"welcome":
				my_name = String(m.get("name", my_name))
				my_civ = String(m.get("civ", my_civ))
				my_pid = int(m.get("pid", -1))
				if String(m.get("code", "")) != "":   # a claim or link: the invite code for the Rejoin list
					code = String(m.code)
				_srv = bool(m.get("server", false))
				_admin = bool(m.get("admin", false))
				world_name = WorldStore.clean_text(String(m.get("world", ""))).left(WORLD_NAME_MAX) if m.get("world") is String else ""
				_say("Downloading the world...")
			"admin_info":   # (server mode, the admin: what the host's player list shows)
				_admin_info = m.duplicate(true)
				_admin_info["banned"] = _int_list(m.get("banned", []))
				if String(m.get("code", "")) != "":
					code = String(m.code)
				roster_changed.emit()
			"sys":   # lane letters-net: a join / leave line from the host (name cleaned and worded here)
				var kind := String(m.get("kind", ""))
				if (m.get("pid") is float or m.get("pid") is int) and kind in ["join", "leave"]:
					var col = m.get("color", -1)
					_sys_who(int(m.pid), kind, String(m.get("why", "")), clean_name(String(m.get("name", ""))),
						int(col) if (col is float or col is int) else -1)
			"letter_no":   # lane letters-net: the host dropped my letter (Lockstep.letter_gate: rate limit / road)
				var why_no := String(m.get("why", ""))
				if why_no == "slow":
					_sys_add("slow", T_SLOW)
				elif why_no == "route":
					_sys_add("route", T_ROUTE)
				elif why_no == "banned":   # civs-b1
					_sys_add("route", T_DEAL_BANNED)
				elif why_no == "asleep":
					_sys_add("route", T_DEAL_ASLEEP)
				elif why_no == "bad":   # rel-fix-net 2
					_sys_add("bad", T_BAD_CMD)
				elif why_no == "many":   # orders-hard F3
					_sys_add("bad", T_MANY)
			"admin_result":
				admin_note.emit(String(m.get("op", "")), String(m.get("why", "")))
				roster_changed.emit()
			"world_ask":   # (server mode, the admin: a player's WORLD request waits for my grant / deny)
				if _admin and m.get("cmd") is Dictionary and (m.get("pid") is float or m.get("pid") is int):
					_hold(String(m.get("id", "")), int(m.pid), m.cmd)
					world_request.emit(int(m.pid), m.cmd)
			"world_done":   # (server mode, the admin: the server's answer to my grant / deny)
				if String(m.get("why", "")) != "":
					world_note.emit(String(m.why))
			"parts?":
				_send_client({"t": "parts", "u": int(m.get("u", -1)), "p": ls.window_recs(int(m.get("u", -1)))})
			"ping":   # the host measuring me: echo at once
				_send_client({"t": "pong", "ms": m.get("ms", 0)})
			"pong":
				if m.get("ms") is float or m.get("ms") is int:
					my_ping = Ping.smooth(my_ping, Time.get_ticks_msec() - int(m.ms))
			"pings":
				_pings = Ping.parse_table(m.get("p", {}))
				_late = _int_list(m.get("late", []))
				pings_changed.emit()
			"desync_part":
				_log("DESYNC PART %s %s" % [String(m.get("why", "")), JSON.stringify(m.get("info", {}))])
			"snap":
				if _coming != null:   # (never seen: a second world while the first is still loading) in order
					_coming_run(true)
					if _ended:
						return
				if not snap_ok(m):
					_ws.close()
					_end(T_BAD_SNAP)
					return
				_snap = m.duplicate()
				_snap_buf = PackedByteArray()
				if int(m.get("parts", 0)) == 0:
					_snap_chunk(PackedByteArray())
			"wait":
				_host_wait = m.get("who", [])
				var late := _int_list(m.get("pids", []))
				if late != _late:
					_late = late
					pings_changed.emit()
			"desync":
				if _coming != null:   # (the world it is about is in first)
					_coming_run(true)
					if _ended:
						return
				ls.stopped = String(m.get("why", "Desync"))   # (as Lockstep._stop: the run stops here)
				push_warning("Lockstep stopped: " + ls.stopped)
				_say(ls.stopped)
	if st == WebSocketPeer.STATE_CONNECTING and not _ended and _join_at > 0 and Time.get_ticks_msec() - _join_at > CONNECT_MS:
		_ws.close()   # v021-mp-menu: never wait on a silent address forever
		_end(TIMED_OUT)
		return
	if st == WebSocketPeer.STATE_CLOSED and not _ended:
		_log("connection closed: code %d '%s'" % [_ws.get_close_code(), _ws.get_close_reason()])
		_end(close_why(_ws.get_close_code(), _ws.get_close_reason(), ls.sim != null or _coming != null, _srv))
	if not _ended:
		_watch_host(heard)

## srv-fin: client, each poll (every waiting packet has been read): how long has the host said nothing? A host in a
## world always talks: a bundle every turn, paused or not, and a ping every PING_EVERY_MS. After QUIET_NOTE_MS the line
## says so (_update_line), after QUIET_END_MS the connection counts as lost: without this a dead line showed a world
## that stood still until the PC's own network gave up (47 s measured). Not counted before I am in the world (joining,
## naming, downloading) nor while I wait for the host's world again (out of step). While the host loads its own world
## at a round trip it gets LOAD_MS. A long frame of mine counts HELD_STEP_MS: my own freeze is not the host's silence.
func _watch_host(heard: bool) -> void:
	var now := _ms()
	var gap := now - _quiet_at if _quiet_at >= 0 else 0
	_quiet_at = now
	if heard:
		_host_loads = false
	if heard or ls.sim == null or ls.stopped != "" or ls.awaiting_world() or not _snap.is_empty():
		_quiet = 0
		return
	_quiet += clampi(gap, 0, HELD_STEP_MS)
	if _quiet >= (LOAD_MS if _host_loads else QUIET_END_MS):
		_log("nothing heard from the host for %d ms: the connection is lost" % _quiet)
		if _ws != null:
			_ws.close()
		_end(close_why(-1, "", true, _srv))

## v021-mp-menu: why the connection closed, in words (never a bare close code). 4001 = _refuse (its reason is the
## line); 1000/1001 = a clean close (the host or server closed the world); else the line dropped (in a world) or
## nobody answered (joining).
const TIMED_OUT := "Timed out reaching the host. Check your internet connection, then try again."
const UNREACHABLE := "Could not reach the host. Check that their game or server is open, then try again."
static func close_why(code: int, reason: String, in_world: bool, server: bool) -> String:
	if code == 4001 and reason != "":   # _refuse: the close frame can overtake the "refuse" message
		return DevBuild.joiner_refusal_text(reason)
	if not in_world:
		return UNREACHABLE
	if code == 1000 or code == 1001:
		return "The server closed." if server else "The host closed the world."
	return "Lost connection to the %s. It may have closed, or the network dropped." % ("server" if server else "host")

## net-fix C5: is this header of the host's world one we can go by? Its sizes are what we make room for.
static func snap_ok(m: Dictionary) -> bool:
	return m.get("roster") is Dictionary and _num(m.get("u")) >= 0 and _num(m.get("me")) >= 0 and _num(m.get("parts")) >= 0 \
		and _num(m.get("raw")) >= 0 and _num(m.get("raw")) <= MAX_WORLD and _num(m.get("z")) >= 0 and _num(m.get("z")) <= MAX_WORLD

const T_BAD_SNAP := "The host sent a world this game can not read."
const JOIN_STEP_MS := 30             # a joiner sees no world yet: its frames load more at a time (else ls.step_ms)

func _snap_chunk(pkt: PackedByteArray) -> void:
	if _snap.is_empty() or _coming != null:
		return
	_snap_buf.append_array(pkt)
	if _snap_buf.size() < int(_snap.z):
		return
	_coming_start()

# The host's world is loaded over several frames (lane join-hitch), as Lockstep's own round trip: a thread unpacks and
# reads the text, then each tick loads parts of it (Universe.load_step, the order from_dict has). `_snap` stays set until it
# is in, so for everything else here this is still the download: bundles wait in ls, the host's silence is not counted.
func _coming_start() -> void:
	_say_loading(int(_snap.u))
	var box := {"z": _snap_buf, "raw": int(_snap.raw)}
	_snap_buf = PackedByteArray()
	_coming = {"box": box, "sim": null, "ds": {}, "i": 0, "t0": Time.get_ticks_msec(), "frames": 0}
	if ls.spread:
		var th := Thread.new()
		if th.start(_coming_read.bind(box)) == OK:
			_coming["th"] = th
			return
	_coming_read(box)                            # in one frame, here
	_coming_run(true)

## On the thread: only `box` is touched.
static func _coming_read(box: Dictionary) -> void:
	var text: String = (box.z as PackedByteArray).decompress(int(box.raw), FileAccess.COMPRESSION_ZSTD).get_string_from_utf8()
	box.erase("z")
	box["kb"] = text.length() / 1024
	var j := JSON.new()                          # an instance: a broken world is told to the player (_coming_run), not an engine error
	box["parsed"] = j.data if j.parse(text) == OK else null

## One frame of it: at least one part. now: all that is left of it.
func _coming_run(now := false) -> void:
	var t0 := Time.get_ticks_msec()
	_coming.frames += 1
	if _coming.has("th"):
		if not now and _coming.th.is_alive():
			return
		_coming.th.wait_to_finish()
		_coming.erase("th")
	if _coming.sim == null:
		var got: Array = SaveSystem.unpack(_coming.box.get("parsed"))
		_coming.box.erase("parsed")
		if got[0] != "":
			_coming = null
			_end("The world did not load: " + String(got[0]))
			return
		_coming.ds = got[1]
		_coming.sim = Universe.new()
	var most: int = JOIN_STEP_MS if ls.sim == null else ls.step_ms
	while _coming.i >= 0:
		_coming.i = _coming.i + 1 if _coming.sim.load_step(_coming.ds, _coming.i) else -1
		if not now and (_coming.i < 0 or Time.get_ticks_msec() - t0 >= most):
			return                               # (the view gets a frame of its own)
	var c: Dictionary = _coming
	_coming = null
	_log("loaded the host's world in %d ms (%d KB, %d frames)" % [Time.get_ticks_msec() - int(c.t0), int(c.box.kb), int(c.frames)])
	_snap_in(c.sim)

func _coming_drop() -> void:
	if _coming != null and _coming.has("th"):
		_coming.th.wait_to_finish()
	_coming = null

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _coming != null and _coming.has("th"):
		_coming.th.wait_to_finish()              # freed without close(): never leave its thread behind

## The host's world (SPACE: the whole game) is loaded: into the game with it.
func _snap_in(w) -> void:
	var s = w.home
	if ls.sim != null:                 # a resync: the host's world replaces mine at my "rs" bundle (Lockstep.client_snap)
		var u := int(_snap.u)
		var roster: Dictionary = _snap.roster
		_snap = {}
		ls.client_snap(w, u, roster)
		return
	ls.start_client(w, int(_snap.me), int(_snap.u), _snap.roster)
	_snap = {}
	if ls.my_pid() >= 0:
		my_pid = ls.my_pid()   # fix13 #3: the roster is the truth (a failed landing ahead of me moved my pid down)
	if my_pid >= 0 and s.player(my_pid) == null and s.has_method("arriving") and s.arriving(my_pid):
		_arrive = true   # JOINSPREAD: my colony's landing search is still running: the world goes on, the view waits
		_say(T_ARRIVING)
		_log("my colony is on its way (finding a place to land)")
		return
	_say("")
	var t1 := Time.get_ticks_msec()
	attached.emit(s, true)
	_loaded_u = ls.turn
	_log("the world view was built in %d ms" % (Time.get_ticks_msec() - t1))

func _send_client(m: Dictionary) -> void:
	if _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		if _ws.send_text(JSON.stringify(m)) != OK and String(m.t) in ["in", "hello", "proof", "names"]:
			_send_failed = true   # net-fix B7: the host would wait for it for good (_poll_client ends the session)

# --- System lines and letters (lane letters-net, net/MP_CONTRACT.md "Letters and couriers") -----------------------
## There is no free-text chat. Players write letters (sim/letters.gd) that couriers carry; a letter travels as a PLAYER
## command in the lockstep stream (letter / letter_read), and the host's Lockstep.letter_gate drops malformed ones and
## enforces the rate limit BEFORE they enter a bundle. The session keeps the bottom-left SYSTEM lines: sys_lines (the
## last SYS_KEEP, oldest first) and the sys_line(line) signal for each new one.
##   line = {kind, text, pid, color, ms}: kind "join" | "leave" | "letter" | "gift" | "lost" | "stopped" | "slow" |
##   "route";
##   text = plain text already worded for THIS player; pid = the other player the line is about (-1 = nobody);
##   color = that player's colour index (Player.COLORS, -1 = none); ms = when it was added (_ms()).
## Wire (session layer only, never the sim): the host sends {"t": "sys", "kind": "join"|"leave", "pid", "name",
## "color", "why"} to every active player (named by the host's seat table; the client cleans the name and words the
## line), and {"t": "letter_no", "why": "slow" | "route"} to the sender of a letter it dropped: "slow" for the rate
## limit, "route" when the letter's road crosses water or a building on the host's map (CourierRoute.land_ok).
## Letter lines never come from the wire: every machine drains its own sim.letters.news (_letter_news; a server too,
## so the queue never grows) right after the sim advances, and words lines for its own player only.

const Letters = preload("res://sim/letters.gd")
const SYS_KEEP := 100               # lines kept
const NAME_CHARS := 40              # a relayed name is cut to this
const SLOW_NOTE_MS := 1000          # host: at most one "slow" note per colony per second
# The wording, in one place (the UI lane may change the mailbox key in T_ARRIVED).
const T_ARRIVED := "A letter from %s arrived (L to read)"
const T_READ_HINT := " (L to read)"   # v0.2.3: after a vessel letter's ready-made "line" (news "arrived")
const T_GIFT_ARRIVED := "A gift from %s arrived (L to read)"   # a gift-only letter (no text; the mailbox: "A gift from X")
const T_SENT := "Your courier left for %s's colony"
const T_WITH := " with %s"
const T_GIFT := "%s sent you %s"
const T_GIFT_PART := "%s sent you %s: %d fit in storage, %d went back"
const T_GIFT_NONE := "%s sent you %s: none fit in storage, so it all went back"
const T_HOME := "Your courier is back from %s's colony"
const T_HOME_LEFT := " with %s that didn't fit"
const T_HOME_LOST := "Your courier is back home."
const T_LOST := "Your courier to %s never arrived."
const T_STOPPED := "Your soldiers stopped a courier from %s's colony."
const T_SLOW := "Slow down: one letter every 10 seconds."   # == Lockstep.LETTER_EVERY (tests check)
const T_ROUTE := "That road crosses water or a building."   # the host's land check dropped my letter
const T_BAD_CMD := "The host could not read your order, so nothing happened."   # Lockstep._malformed dropped it
const T_MANY := "Too many orders at once. The last ones were not carried out."   # Lockstep.WAIT_TURNS
const T_DEAL_BANNED := "That player is banned, so you can't make a deal with them."   # civs-b1
const T_DEAL_ASLEEP := "That town is resting. Wake it before you answer the deal."
const T_JOINED := "%s joined"
const T_YOU_JOINED := "You joined"
const T_LEFT := "%s left"
const T_DROPPED := "%s lost connection"

var _slow_at := {}                  # host: pid -> _ms() of the last "slow" note sent
var _bad_at := {}                   # host: the same for "bad" (rel-fix-net 2)

func _ms() -> int:
	return ms_override if ms_override >= 0 else Time.get_ticks_msec()

func _color_of(pid: int) -> int:
	var s = ls.sim
	return int(s.players[pid].color) if s != null and pid >= 0 and pid < s.players.size() else -1

func _name_of(pid: int) -> String:
	var n := clean_name(String(_seat(pid)[0])) if pid >= 0 else ""
	return n if n != "" else "player %d" % pid

## A typed name as plain one-line text (Letters.clean), at most NAME_CHARS characters.
static func clean_name(s: String) -> String:
	return Letters.clean(s).left(NAME_CHARS).strip_edges()

## Add a line (shape in the section header) and tell the view.
func _sys_add(kind: String, text: String, pid := -1, color := -1) -> void:
	if pid >= 0 and color < 0:
		color = _color_of(pid)
	var ln := {"kind": kind, "text": text + _news_on, "pid": pid, "color": color, "ms": _ms()}
	sys_lines.append(ln)
	if sys_lines.size() > SYS_KEEP:
		sys_lines.pop_front()
	sys_line.emit(ln)

## Host: a join / leave line to every active player and to my own list (a host player sees it; a server keeps it).
func _sys_out(pid: int, kind: String, why: String) -> void:
	var name := _name_of(pid)
	var color := _color_of(pid)
	var pkt := JSON.stringify({"t": "sys", "kind": kind, "pid": pid, "name": name, "color": color, "why": why})
	for id in _peers:
		if _peers[id].state == "active":
			_queue(id, pkt)
	_sys_who(pid, kind, why, name, color)

## A join / leave line worded for me ("Sam joined", "You joined", "Sam left", "Sam lost connection").
func _sys_who(pid: int, kind: String, why: String, name: String, color: int) -> void:
	if name == "":
		name = _name_of(pid)
	var text: String
	if kind == "join":
		text = T_YOU_JOINED if pid == my_pid else T_JOINED % name
	else:
		text = T_LEFT % name if why == "left" else T_DROPPED % name
	_sys_add(kind, text, pid, color)

## Host: Lockstep.letter_gate dropped a letter from colony pid ("slow" or "route"): tell its player (me, or its
## connection). "slow" notes are throttled (SLOW_NOTE_MS); "route" drops already spent a letter credit, so the rate
## limit bounds them.
func _on_letter_dropped(pid: int, why: String) -> void:
	if not (why in ["slow", "route", "banned", "asleep", "bad", "many"]) or pid < 0:
		return
	if why in ["slow", "bad", "many"]:   # (each its own clock: a slow note never hides a bad one)
		var now := _ms()
		var at: Dictionary = _slow_at if why == "slow" else _bad_at
		if at.has(pid) and now - int(at[pid]) < SLOW_NOTE_MS:
			return
		at[pid] = now
	if pid == my_pid:
		if why == "slow":
			_sys_add("slow", T_SLOW)
		elif why == "bad":
			_sys_add("bad", T_BAD_CMD)
		elif why == "many":
			_sys_add("bad", T_MANY)
		else:
			_sys_add("route", T_DEAL_BANNED if why == "banned" else T_DEAL_ASLEEP if why == "asleep" else T_ROUTE)
		return
	for id in _peers:
		if _peers[id].state == "active" and int(_peers[id].pid) == pid:
			_queue(id, JSON.stringify({"t": "letter_no", "why": why}))

## What the sim's letters did since the last frame (sim.letters.news: view-only, not saved or hashed; every machine
## drains its own copy), worded for MY player only; third parties get nothing. Then the queue is cleared.
## v0.2.3: a vessel letter's "arrived" entry carries a ready-made "line" (Letters.arrival_text, "A ship from Owen arrived
## at the harbour"), shown instead of the letter / gift-arrived text; the gift line below is unchanged.
## News {kind, from, to, letter, res, n, kept[, by]}: "sent" / "home" / "lost" -> the sender; "arrived" -> the
## recipient (a letter line, or "A gift from X arrived" for a gift-only letter, plus a gift line when it carried
## goods: n sent, kept = what fit; only the text's emptiness is read, never the text); "stopped" -> the
## soldiers' owner (by) and, when no "lost" came for that letter, the sender.
## SPACE: on = the planet it happened on; the line names it when it isn't home.
func _letter_news(lt, on := 0) -> void:
	var me := my_pid
	_news_on = " (on %s)" % ls.uni.body_name(on) if on != 0 else ""
	for nw in lt.news:
		if me < 0 or not (nw is Dictionary):
			continue
		var kind := String(nw.get("kind", ""))
		var from := int(nw.get("from", -1))
		var to := int(nw.get("to", -1))
		var id := int(nw.get("letter", -1))
		var n := maxi(0, int(nw.get("n", 0)))
		var goods := _goods(nw.get("res", -1), n)
		match kind:
			"sent":
				if from == me:
					_sys_add("letter", T_SENT % _name_of(to) + (T_WITH % goods if goods != "" else ""), to)
			"arrived":
				if to == me:
					var who := _name_of(from)
					var al: Dictionary = lt.letter(id)
					var gift_only: bool = goods != "" and not al.is_empty() and String(al.get("text", "")) == ""
					var line := String(nw.get("line", "")) if nw.get("line") is String else ""
					if line != "":   # v0.2.3 vessel letter: "A ship from Owen arrived at the harbour" (Letters.arrival_text)
						_sys_add("letter", line + T_READ_HINT, from)
					else:
						_sys_add("letter", (T_GIFT_ARRIVED if gift_only else T_ARRIVED) % who, from)
					if goods != "":
						var kept := clampi(int(nw.get("kept", n)), 0, n)
						var text := T_GIFT % [who, goods]
						if kept == 0:
							text = T_GIFT_NONE % [who, goods]
						elif kept < n:
							text = T_GIFT_PART % [who, goods, kept, n - kept]
						_sys_add("gift", text, from)
			"home":
				if from == me:
					var l: Dictionary = lt.letter(id)
					if String(l.get("state", "")) == "lost":
						_sys_add("letter", T_HOME_LOST, to)
					else:
						_sys_add("letter", T_HOME % _name_of(to) + (T_HOME_LEFT % goods if goods != "" else ""), to)
			"lost", "stopped":
				var said = id if on == 0 else "%d/%d" % [on, id]
				if from == me and not (id >= 0 and _lost_said.has(said)):
					if id >= 0:
						if _lost_said.size() > 256:
							_lost_said.clear()
						_lost_said[said] = true
					_sys_add("lost", T_LOST % _name_of(to), to)
				if kind == "stopped" and int(nw.get("by", -1)) == me:
					_sys_add("stopped", T_STOPPED % _name_of(from), from)
	(lt.news as Array).clear()
	_news_on = ""

var _news_on := ""     # SPACE: " (on Mira)" while _letter_news writes the lines of another planet

## "20 logs" for a resource (index into Defs.RES_NAMES, or a Defs.RES_IDS name) and a count; "" when n is 0.
static func _goods(res, n: int) -> String:
	if n <= 0:
		return ""
	var i := -1
	if res is int or res is float:
		i = int(res)
	elif res is String:
		i = Defs.RES_IDS.find(res)
	return Defs.counted(n, i)

# --- Both ----------------------------------------------------------------------------------------------------------

func close() -> void:
	ls.stop()
	_coming_drop()
	if _server != null:
		_server.stop()
		_server = null
	for id in _peers:
		_peers[id].ws.close()
	_peers.clear()
	if _ws != null:
		_ws.close()
	if role == "client":   # lane v021-names: a guest forgets the host's world name (a host keeps what it was given)
		world_name = ""
	role = ""
	_pings.clear()
	_late = []
	my_ping = -1
	_quiet = 0
	_quiet_at = -1
	_loaded_u = -1
	_loading_u = -1
	_host_loads = false
	_admin = false
	_srv = false
	_admin_info = {}
	_unsent = false
	_unsent_next = false
	_in_build = false
	_asks.clear()
	_ask_at.clear()
	_ask_wait.clear()
	sys_lines.clear()
	_lost_said.clear()
	_slow_at.clear()
	_bad_at.clear()
	_join_log.clear()
	_send_failed = false

func _end(why: String) -> void:
	_ended = true
	_say(why)
	_log("session ended: " + why)
	ls.stop()
	_coming_drop()
	ended.emit(why)

## Host: tell the guests who the world waits for (their line, the player list), whatever this host's own line says.
func _tell_waits() -> void:
	var names: Array = []
	var pids: Array = []
	if ls.sim != null and ls.stall_ms() > STALL_NOTICE_MS:
		for s in ls.missing():
			names.append(String(ls.roster.get(s, {}).get("name", "player %d" % s)))
			pids.append(int(ls.roster.get(s, {}).get("pid", s)))
	if names == _waiting_sent:
		return
	_waiting_sent = names
	_late = pids
	pings_changed.emit()
	for id in _peers:
		if _peers[id].state == "active":
			_queue(id, JSON.stringify({"t": "wait", "who": names, "pids": pids}))

func _update_line() -> void:
	if role == "host" and ls.stopped == "":
		_tell_waits()
	var t := ""
	if ls.stopped != "":
		t = ls.stopped + " Leave and rejoin to continue."
	elif ls.out_of_step != "" or ls.awaiting_world():
		t = "Your world fell out of step with the host's. Reloading it..."
	elif _note != "" and Time.get_ticks_msec() < _note_until:
		t = _note
	elif ls.sim != null and (ls.stall_ms() > STALL_NOTICE_MS or _quiet >= QUIET_NOTE_MS):
		if role == "host":
			t = "Waiting for %s..." % ", ".join(_waiting_sent)
		else:
			# (a host gone quiet is who we wait for, whoever it was waiting for when it last spoke)
			t = "Waiting for %s..." % (", ".join(_host_wait) if not _host_wait.is_empty() and _quiet < QUIET_NOTE_MS
				else "the server" if _srv else "the host")
	elif role == "host":
		t = "Hosting: invite code %s  |  %d player%s" % [code, ls.roster.size(), "" if ls.roster.size() == 1 else "s"]
	elif ls.sim == null:
		t = line
	line_now = t
	if _label != null and _label.text != t:
		_label.text = t
		_label.visible = t != ""   # v021-fixup: the placed line has a chip behind it; no text = no empty chip

static func _int_list(raw) -> Array:
	var out: Array = []
	if raw is Array:
		for v in raw:
			if v is int or v is float:
				out.append(int(v))
	return out

func _say(t: String) -> void:
	line = t
	status.emit(t)

## net-fix: a number from the wire as an int, `d` if it is anything else (int("x") or int([]) is a script error, and a
## float past the int range has no int value).
static func _num(v, d := -1) -> int:
	if v is int:
		return v
	return int(v) if v is float and is_finite(v) and absf(v) < 9.0e18 else d

## net-fix: text from the wire, `d` if it is anything else (String([]) is a script error).
static func _str(v, d := "") -> String:
	return v if v is String else d

## net-fix: may the line `what` (kind and player) be logged now? True once per LOG_EVERY_MS.
func _log_due(what: String) -> bool:
	var now := Time.get_ticks_msec()
	if _log_at.has(what) and now - int(_log_at[what]) < LOG_EVERY_MS:
		return false
	_log_at[what] = now
	return true

## net-fix A3: the lockstep did not take (all of) a player's input.
func _on_input_refused(slot: int, why: String) -> void:
	var pid: int = ls.pid_of_slot(slot)
	if _log_due("input:%d" % pid):
		_log("colony %d's input was refused: %s" % [pid, why])

func _log(t: String) -> void:
	if log_tap.is_valid():
		log_tap.call(t)
	if log_lines:
		print("MP %s %.1fs: %s" % [role, Time.get_ticks_msec() / 1000.0, t])

# --- Helpers -------------------------------------------------------------------------------------------------------

static func new_code() -> String:
	var b := Crypto.new().generate_random_bytes(8)
	var s := ""
	for i in 8:
		s += CODE_ALPHABET[b[i] % CODE_ALPHABET.length()]
	return s.substr(0, 4) + "-" + s.substr(4)

static func normalize_code(c: String) -> String:
	var out := ""
	for ch in c.to_upper():
		if CODE_ALPHABET.contains(ch) or (ch >= "0" and ch <= "9") or (ch >= "A" and ch <= "Z"):
			out += ch
	return out

## Names: 3-16 characters, letters, numbers and spaces (DESIGN "Names").
static func name_error(n: String) -> String:
	if n.length() < 3 or n.length() > 16:
		return "A name has 3 to 16 characters."
	var re := RegEx.create_from_string("^[A-Za-z0-9 ]+$")
	if re.search(n) == null:
		return "A name uses only letters, numbers and spaces."
	return ""

## Lane dev-channel: a dev build's version carries "-dev.<sha>" (stamped at export), so the exact match above only lets
## the same dev build in; release and dev never meet (DevBuild.channel_mismatch_text says why).
static func game_version() -> String:
	return DevBuild.channel_version(String(ProjectSettings.get_setting("application/config/version", "0")), DevBuild.is_dev())

## A new colony's civ name when the player gave none: "House <name>" (16 characters at most).
static func default_civ(name: String) -> String:
	return ("House " + name.strip_edges()).left(16).strip_edges()

## This install's player (lane net-key: net/player_id.gd): the world ties your colony to it. Not ready() while its key
## is made for the first time.
func player_id():
	if _me == null:
		_me = PlayerId.labelled(key_override, old_key_override) if key_override != "" else own_player_id()
	return _me

static func own_player_id():
	return PlayerId.of(ID_PATH if profile() <= 1 else "user://player_id_%d.key" % profile(), key_path())

## --profile=N (N >= 2, before or after --): a second copy of the game on the same PC is another player, with its
## own key and name (user://player_id_N.key). Tests set profile_n directly (-1 = read the args).
static var profile_n := -1

static func profile() -> int:
	if profile_n < 0:
		profile_n = 1
		for a in OS.get_cmdline_user_args() + OS.get_cmdline_args():
			if String(a).begins_with("--profile=") and String(a).substr(10).is_valid_int():
				profile_n = maxi(1, int(String(a).substr(10)))
	return profile_n

static func key_path() -> String:
	return KEY_PATH if profile() <= 1 else "user://player_key_%d.txt" % profile()

static func name_path() -> String:
	return NAME_PATH if profile() <= 1 else "user://player_name_%d.txt" % profile()

## The player's name as typed last time on the Join page (user://player_name.txt).
static func saved_name(fallback: String) -> String:
	var np := name_path()
	if FileAccess.file_exists(np):
		var n := FileAccess.get_file_as_string(np).strip_edges()
		if name_error(n) == "":
			return n
	return fallback

static func save_name(n: String) -> void:
	var f := FileAccess.open(name_path(), FileAccess.WRITE)
	if f != null:
		f.store_string(n.strip_edges())

## Multiplayer shows in every build (v0.1.9, friends server): the title's Host / Join buttons and the Join page are
## there without any flag. --no-mp (before or after --) hides them again (a kill switch for a broken tunnel). Tests
## set mp_ui = 1 / 0 directly (-1 = read the args).
static var mp_ui := -1

static func mp_enabled() -> bool:
	if mp_ui < 0:
		mp_ui = 1
		for a in OS.get_cmdline_user_args() + OS.get_cmdline_args():
			if String(a) == "--no-mp":
				mp_ui = 0
	return mp_ui == 1

## The server to join: --mp-url=... (after --), COLONY_MP_URL, or DEFAULT_URL.
static func url_from_args() -> String:
	for a in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		if String(a).begins_with("--mp-url="):
			return String(a).substr(9)
	var e := OS.get_environment("COLONY_MP_URL")
	return e if e != "" else DEFAULT_URL

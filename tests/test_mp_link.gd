extends RefCounted
## Link another PC (net/MP_CONTRACT.md "Server mode + Link another PC"): mp.json (net/world_mp.gd) maps several keys
## to one colony; link codes add a key, unlink forgets it, Move to new PC (take_claim) drops every older key. Pure tests
## on mp.json files in t.tmp_dir (fixed test keys, never the player's), plus code uniqueness through a host Session.

const Sim = preload("res://sim/sim.gd")
const Session = preload("res://net/session.gd")
const WorldMp = preload("res://net/world_mp.gd")

const A_KEY := "link-a-key-0123456789abcdef"
const B_KEY := "link-b-key-0123456789abcdef"
const C_KEY := "link-c-key-0123456789abcdef"
const D_KEY := "link-d-key-0123456789abcdef"
const HOST_KEY := "link-host-key-0123456789abcdef"

## A free port from 41790 up (this file: 41790-41819; tests/test_server_mode.gd uses 41820 up).
static func _free_port(from: int) -> int:
	var p := from
	while Session.port_problem(p) != "" and p < from + 10:
		p += 1
	return p

static func _wm(path: String):
	var wm = WorldMp.new()
	wm.open(path, "", [])
	return wm

static func _file(path: String) -> Dictionary:
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	return d if typeof(d) == TYPE_DICTIONARY else {}

static func _h(key: String) -> String:
	return Session.PlayerId.labelled(key).id

# --- mp.json -------------------------------------------------------------------------------------------------------

## A link code adds a second key to colony 1: both map to it, the own key stays first, the code is used up, and it all
## survives a reload ("linked" saved, "links" gone once used).
func test_link_add(t) -> void:
	var path: String = t.tmp_dir + "link_add/mp.json"
	var wm = _wm(path)
	wm.lock(_h(A_KEY), 1)
	wm.set_link(1, "ABCD-EFGH", 1000)
	t.check(String(wm.link_of(1, 1000).get("code", "")) == "ABCD-EFGH", "link_of shows the working code")
	t.check(wm.link_pid("ABCDEFGH", 1000) == 1, "the link code names colony 1")
	t.check(_file(path).has("links"), "a pending link code is saved")
	wm.take_link(1, _h(B_KEY), 1500)
	t.check(wm.pid_of(_h(B_KEY)) == 1 and wm.pid_of(_h(A_KEY)) == 1, "both keys map to colony 1")
	t.check(wm.keys_of(1) == [_h(A_KEY), _h(B_KEY)], "keys_of: own key first, then the linked one")
	t.check(wm.pid_key(1) == _h(A_KEY), "pid_key is still the colony's own key")
	t.check(wm.is_linked(_h(B_KEY)) and not wm.is_linked(_h(A_KEY)), "only the added key is linked")
	t.check(wm.link_pid("ABCDEFGH", 1000) == -1, "the link code works once")
	var re = _wm(path)
	t.check(re.keys_of(1) == [_h(A_KEY), _h(B_KEY)] and int(re.linked.get(_h(B_KEY), 0)) == 1500,
		"reload keeps both keys and the link time")
	var d := _file(path)
	t.check(d.has("linked") and not d.has("links"), "saved: linked, no links left: %s" % str(d.keys()))

## Unlink forgets the added key (it is a stranger again); the colony's own key stays.
func test_link_unlink(t) -> void:
	var path: String = t.tmp_dir + "link_unlink/mp.json"
	var wm = _wm(path)
	wm.lock(_h(A_KEY), 2)
	wm.set_link(2, "WXYZ-2345", 1000)
	wm.take_link(2, _h(B_KEY), 1100)
	wm.unlink(_h(B_KEY))
	t.check(wm.pid_of(_h(B_KEY)) == -1 and not wm.is_linked(_h(B_KEY)), "the unlinked key is forgotten")
	t.check(wm.keys_of(2) == [_h(A_KEY)], "the colony keeps its own key")
	var d := _file(path)
	t.check(not d.has("linked") and not d.has("links"), "no links left: the old shape again: %s" % str(d.keys()))
	t.check(_wm(path).pid_of(_h(B_KEY)) == -1, "still forgotten after a reload")
	wm.forget(_h(A_KEY))
	t.check(wm.keys_of(2).is_empty(), "forget drops the own key too")

## Link codes last CLAIM_TTL (then -2), a new one replaces the old, cancel stops it, and each works once.
func test_link_code_expiry_and_one_use(t) -> void:
	var wm = _wm(t.tmp_dir + "link_ttl/mp.json")
	wm.lock(_h(A_KEY), 3)
	wm.set_link(3, "AAAA-BBBB", 1000)
	t.check(wm.link_pid("AAAABBBB", 1000 + WorldMp.CLAIM_TTL - 1) == 3, "works until it expires")
	t.check(wm.link_pid("AAAABBBB", 1000 + WorldMp.CLAIM_TTL) == -2, "expired: -2")
	t.check(wm.link_of(3, 1000 + WorldMp.CLAIM_TTL).is_empty(), "link_of hides an expired code")
	wm.set_link(3, "CCCC-DDDD", 2000)
	t.check(wm.link_pid("AAAABBBB", 2000) == -1 and wm.link_pid("CCCCDDDD", 2000) == 3, "a new code replaces the old")
	wm.cancel_link(3)
	t.check(wm.link_pid("CCCCDDDD", 2000) == -1, "a cancelled code is gone")
	wm.set_link(3, "EEEE-FFFF", 3000)
	wm.take_link(3, _h(B_KEY), 3001)
	t.check(wm.link_pid("EEEEFFFF", 3001) == -1, "a used code is gone")
	t.check(wm.link_pid("", 3001) == -1, "an empty code is never a link")

## Codes are unique across the invite, claims and links (code_taken), and a host never hands out a taken one.
func test_link_codes_unique(t) -> void:
	var wm = _wm(t.tmp_dir + "link_unique/mp.json")
	wm.set_code("INVT-CODE")
	wm.set_claim(1, "CLAM-CODE", 1000)
	wm.set_link(2, "LINK-CODE", 1000)
	t.check(wm.code_taken("INVTCODE") and wm.code_taken("CLAMCODE") and wm.code_taken("LINKCODE"),
		"the invite, a claim and a link code are taken")
	t.check(not wm.code_taken("FREECODE") and not wm.code_taken(""), "other codes are free")
	# Through a server Session (colony 0 can be linked there): every new link code differs from the invite.
	var s = Sim.new()
	s.new_game(515)
	var h = Session.new()
	h.log_lines = false
	h.key_override = HOST_KEY
	h.mp_path = t.tmp_dir + "link_unique_host/mp.json"
	h.server = true
	var port := _free_port(41790)
	var err: String = h.start_host(s, "Owen", port)
	t.check(err == "", "server listens on %d: %s" % [port, err])
	if err == "":
		var ok := true
		for _i in 25:
			ok = ok and h.new_link(0) == ""
			var c := String(h.link_info(0).get("code", ""))
			ok = ok and c != "" and Session.normalize_code(c) != Session.normalize_code(h.code)
			ok = ok and h.wm.link_pid(Session.normalize_code(c), h._now()) == 0
		t.check(ok, "25 link codes for colony 0, each working and never the invite code")
		t.check(h.wm.links.size() == 1, "one link code per colony (a new one replaces the old)")
	h.close()
	h.free()

## An mp.json from before links (one key per colony, no "linked"/"links") loads unchanged and saves back byte for byte.
func test_link_old_mp_json(t) -> void:
	var path: String = t.tmp_dir + "link_old/mp.json"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var players := {}
	players[_h(HOST_KEY)] = 0
	players[_h(A_KEY)] = 1
	players[_h(B_KEY)] = 2
	var old := {"code": "ABCD-EFGH", "players": players, "banned": [_h(C_KEY)], "created": 1700000000,
		"claims": {"2": {"code": "WXYZ-2345", "expires": 1700086400}}, "moved": [_h(D_KEY)]}
	var text := JSON.stringify(old, "\t")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()
	var wm = _wm(path)
	t.check(wm.pid_of(_h(A_KEY)) == 1 and wm.pid_of(_h(B_KEY)) == 2 and wm.pid_of(_h(HOST_KEY)) == 0,
		"old keys load")
	t.check(wm.keys_of(1) == [_h(A_KEY)] and wm.linked.is_empty() and wm.links.is_empty(), "nothing linked")
	t.check(wm.claim_pid("WXYZ2345", 1700000001) == 2 and wm.is_banned(_h(C_KEY)) and wm.was_moved(_h(D_KEY)),
		"claims, bans and moves load")
	wm.save()
	var back := FileAccess.get_file_as_string(path)
	t.check(back == text, "saved back unchanged (no new keys): %s" % str(_file(path).keys()))
	wm.lock(_h(A_KEY), 1)   # the usual rejoin lock changes nothing either
	t.check(FileAccess.get_file_as_string(path) == text, "a rejoin lock keeps the old shape")

## lock (a colony's own key changes) keeps the PCs linked to it.
func test_link_lock_keeps_linked(t) -> void:
	var wm = _wm(t.tmp_dir + "link_lock/mp.json")
	wm.lock(_h(A_KEY), 1)
	wm.set_link(1, "LINK-AAAA", 1000)
	wm.take_link(1, _h(B_KEY), 1200)
	wm.set_link(1, "LINK-BBBB", 1000)
	wm.take_link(1, _h(D_KEY), 1100)
	t.check(wm.keys_of(1) == [_h(A_KEY), _h(D_KEY), _h(B_KEY)], "own key first, then linked ones by time")
	wm.lock(_h(C_KEY), 1)
	t.check(wm.pid_of(_h(A_KEY)) == -1, "the old own key lets go")
	t.check(wm.keys_of(1) == [_h(C_KEY), _h(D_KEY), _h(B_KEY)], "the linked keys stay: %s" % str(wm.keys_of(1)))

## Move to new PC (take_claim) drops every older key of the colony, linked ones too; they count as moved.
func test_link_take_claim_drops_all(t) -> void:
	var path: String = t.tmp_dir + "link_claim/mp.json"
	var wm = _wm(path)
	wm.lock(_h(A_KEY), 1)
	wm.set_link(1, "LINK-AAAA", 1000)
	wm.take_link(1, _h(B_KEY), 1100)
	wm.set_link(1, "LINK-BBBB", 1000)
	wm.take_link(1, _h(C_KEY), 1200)
	wm.lock(_h(HOST_KEY), 0)
	wm.set_claim(1, "MOVE-CODE", 1000)
	wm.take_claim(1, _h(D_KEY))
	t.check(wm.keys_of(1) == [_h(D_KEY)], "only the new key owns the colony: %d keys" % wm.keys_of(1).size())
	t.check(wm.was_moved(_h(A_KEY)) and wm.was_moved(_h(B_KEY)) and wm.was_moved(_h(C_KEY)),
		"every older key counts as moved")
	t.check(wm.linked.is_empty() and not wm.is_linked(_h(D_KEY)), "nothing linked any more")
	t.check(wm.pid_of(_h(HOST_KEY)) == 0, "other colonies keep their keys")
	t.check(not _file(path).has("linked"), "saved without linked")

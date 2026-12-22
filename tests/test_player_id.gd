extends RefCounted
## Lane net-key: net/player_id.gd: the key file, the proof and how addresses are written. Every key is made here and
## removed with the test's folder.

const PlayerId = preload("res://net/player_id.gd")

## A PlayerId on `path` as a new start of the game would have it, once its key is there.
static func _fresh(path: String, old := ""):
	PlayerId._all.erase(path)
	var p = PlayerId.of(path, old)
	var t0 := Time.get_ticks_msec()
	while not p.ready() and Time.get_ticks_msec() - t0 < 20000:
		OS.delay_msec(5)
	return p

static func _write(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()

static func _files(dir: String) -> Array:
	return Array(DirAccess.get_files_at(dir))

func test_player_id_file(t) -> void:
	var dir: String = t.tmp_dir + "pid_file"
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir + "/player_id.key"
	PlayerId._all.erase(path)
	var a = PlayerId.of(path)
	t.check(not a.ready() or a.id != "", "never ready without an id")
	a = _fresh(path)
	t.check(a.ready() and a.error == "" and a.note == "" and a.id.begins_with("id1-") and a.id.length() == 68, "a key: '%s'" % a.error)
	t.check(_files(dir) == ["player_id.key"], "one file, nothing left over: %s" % [_files(dir)])
	if OS.get_name() == "Linux":
		t.check(FileAccess.get_unix_permissions(path) & 0x1ff == 0x180, "only this user may read it: %o" % FileAccess.get_unix_permissions(path))
	t.check(PlayerId.of(path) == a, "one object per file in a process")
	var bytes := FileAccess.get_file_as_bytes(path)
	var b = _fresh(path)
	t.check(b.id == a.id and b.pub == a.pub and b.note == "", "the next start is the same player")
	t.check(FileAccess.get_file_as_bytes(path) == bytes, "and leaves the file as it was")
	t.check(PlayerId.id_of(a.pub) == a.id and not a.pub.contains("PRIVATE"), "the public half is only that")

## A damaged file is kept under another name, the new player is told, and nothing is silent about it.
func test_player_id_damaged(t) -> void:
	var dir: String = t.tmp_dir + "pid_bad"
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir + "/player_id.key"
	var a = _fresh(path)
	var text := FileAccess.get_file_as_string(path)
	var n := 0
	for bad in [text.left(text.length() / 2), "", "junk", "\n".join(text.split("\n").slice(3)), a.pub]:
		for f in _files(dir):
			DirAccess.remove_absolute(dir + "/" + f)
		_write(path, bad)
		var b = _fresh(path)
		n += 1
		t.check(b.error == "" and b.id != "" and b.id != a.id, "damage %d: a new key: '%s'" % [n, b.error])
		t.check(b.note == PlayerId.BAD_NOTE, "damage %d: the player is told" % n)
		var kept := _files(dir).filter(func(f): return String(f).contains(".bad-"))
		t.check(kept.size() == 1 and FileAccess.get_file_as_string(dir + "/" + kept[0]) == bad, "damage %d: the bad one is kept: %s" % [n, kept])
		t.check(_fresh(path).note == PlayerId.BAD_NOTE, "damage %d: still told at the next start" % n)

func test_player_id_cannot_save(t) -> void:
	var p = _fresh(t.tmp_dir + "no_such_folder/player_id.key")
	t.check(p.error.begins_with("Your player key could not be saved"), "it says so: '%s'" % p.error)
	DirAccess.make_dir_recursive_absolute(t.tmp_dir + "no_such_folder")
	p = PlayerId.of(t.tmp_dir + "no_such_folder/player_id.key")
	while not p.ready():
		OS.delay_msec(5)
	t.check(p.error == "" and p.id != "", "and the next try works: '%s'" % p.error)

func test_player_id_proof(t) -> void:
	var a = PlayerId.labelled("pid-a", "old-secret-key-0123456789abcdef0123")
	var b = PlayerId.labelled("pid-b")
	var nonce: String = PlayerId.new_nonce()
	t.check(PlayerId.is_hex(nonce, 64) and nonce != PlayerId.new_nonce(), "a nonce is 32 new bytes")
	var m: Dictionary = a.proof(nonce, "play.example.org")
	var text: String = PlayerId.prove_text(nonce, a.id, "play.example.org")
	t.check(text == "colony-join-1\n%s\n%s\nplay.example.org" % [nonce, a.id], "the signed text")
	t.check(PlayerId.signed(a.pub, text, m.sig), "right")
	t.check(not PlayerId.signed(b.pub, text, m.sig), "another key")
	t.check(not PlayerId.signed(a.pub, text + "x", m.sig), "another text")
	t.check(not PlayerId.signed(a.pub, text, "0".repeat(512)) and not PlayerId.signed(a.pub, text, ""), "no signature")
	t.check(not PlayerId.signed(a.pub, text, String(m.sig).to_upper()), "one way to write it")
	t.check(m.old == PlayerId.old_proof("old-secret-key-0123456789abcdef0123".sha256_text(), text), "the old key's proof")
	t.check(not JSON.stringify(m).contains("old-secret") and not JSON.stringify(m).contains("old-secret-key-0123456789abcdef0123".sha256_text()),
		"neither the old key nor its hash is sent")
	t.check(not b.proof(nonce, "x").has("old"), "no old key, none claimed")
	for bad in ["", "x", a.pub + "\n", " " + a.pub, a.pub.replace("\n", "\r\n"), a.pub.left(450), a.key.save_to_string(false),
			a.pub.replace("IDAQAB", "IDAQAC"), "k".repeat(451)]:
		t.check(PlayerId.public_key(bad) == null, "no public key: %d characters" % String(bad).length())

func test_player_id_addresses(t) -> void:
	for e in [["wss://Play.Example.org/", "play.example.org"], ["wss://play.example.org:443", "play.example.org"],
			["play.example.org.", "play.example.org"], ["ws://127.0.0.1:47123", "127.0.0.1:47123"], [" ws://localhost:80/x?y ", "localhost"],
			["ws://[::1]:9000", "[::1]:9000"], ["ws://192.168.1.5:5000/", "192.168.1.5:5000"],
			["", ""], ["https://a.b", ""], ["a b", ""], ["user@host", ""], ["a..b", ""], ["host:99999999", ""], ["a\nb", ""], ["x".repeat(301), ""]]:
		t.check(PlayerId.address_of(e[0]) == e[1], "'%s' -> '%s'" % [String(e[0]).left(40), PlayerId.address_of(e[0])])
		t.check(e[1] == "" or PlayerId.address_of(e[1]) == e[1], "and stays so")
	var own := ["play.example.org"]
	for ok in ["play.example.org", "localhost:5", "127.0.0.1:47123", "127.0.0.1", "[::1]:9000"]:
		t.check(PlayerId.is_own(ok, own), "%s is the server's" % ok)
	for no in ["evil.example.org", "play.example.org.evil.org", "127.evil.org", "localhost.evil.org", "203.0.113.9", "play.example.org:81"]:
		t.check(not PlayerId.is_own(no, own), "%s is not" % no)
	t.check(PlayerId.is_own("evil.example.org", []), "no setting: any")

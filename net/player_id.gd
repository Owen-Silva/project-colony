extends RefCounted
## Lane net-key: who this player is to a server. An RSA-2048 key whose private half never leaves this PC
## (user://player_id.key, player_id_N.key with --profile=N). The server knows the player by `id`, and a join proves it
## with a signature over prove_text(): the server's one-time nonce, the id and the address the player dialled. So a
## server learns nothing it could use to be this player somewhere else. The rules are in net/MP_CONTRACT.md ("Who a
## player is"). Never log a key, a signature or an old key.
## Making a key takes 0.3 to 1.3 s (measured in exported builds), so a missing one is made on a worker thread:
## prepare() it early, ask ready(), and read the rest once that is true.

const BITS := 2048
const ID_PREFIX := "id1-"   # marks an id in mp.json; a hash without it is an old key's. An id is public, so it must never pass for one
const TEXT_TAG := "colony-join-1"
const SIG_HEX := 512
const BAD_NOTE_DAYS := 30
const BAD_NOTE := "Your player key on this PC was damaged, so it has a new one. If you had a colony here, ask the host for a claim code."

## The one form an RSA-2048 public key (exponent 65537) has as text: 451 characters, an odd 2048-bit number inside.
## Checked before the text is parsed, so nothing odd or huge from the wire is.
const PUB_FORM := "^-----BEGIN PUBLIC KEY-----\\nMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA[g-z0-9+/][A-Za-z0-9+/]{19}\\n([A-Za-z0-9+/]{64}\\n){5}[A-Za-z0-9+/][Qw]IDAQAB\\n-----END PUBLIC KEY-----\\n$"

var path := ""
var key: CryptoKey = null
var pub := ""      # the public half as text (PUB_FORM)
var id := ""       # ID_PREFIX + sha256 of pub
var old := ""      # this install's key from before (user://player_key.txt), "" = none: only ever used by old_proof()
var error := ""    # why this PC can't join a server, in the player's words
var note := ""     # the key was damaged lately: said when a server does not know this player
var _task := -1
var _made := ["", ""]   # from the worker: the key file's text, why it could not be made or kept

static var _all := {}      # path -> the one object of it in this process
static var _labels := {}   # tests: label -> object

# --- This player -----------------------------------------------------------------------------------------------------

## The player key at p_path (made if there is none yet: not ready() at first). p_old: the old key's file.
static func of(p_path: String, p_old := ""):
	var p = _all.get(p_path)
	if p == null or (p.error != "" and p.ready()):   # (an error may be over now: a full disk, a locked file)
		p = new()
		p.path = p_path
		_all[p_path] = p
		p._open(p_old)
	return p

## Tests and tools: a player of this process only, made at once and never written anywhere. The same label is the same
## player; p_old is the old key it had.
static func labelled(label: String, p_old := ""):
	var p = _labels.get(label)
	if p == null:
		p = new()
		p._take(Crypto.new().generate_rsa(BITS).save_to_string(false))
		_labels[label] = p
	p.old = p_old
	return p

func ready() -> bool:
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return false
		_collect()
	return true

func _open(p_old: String) -> void:
	if p_old != "" and FileAccess.file_exists(p_old):
		var o := FileAccess.get_file_as_string(p_old).strip_edges()
		if o.length() >= 32:
			old = o
	if FileAccess.file_exists(path):
		var f := FileAccess.open(path, FileAccess.READ)
		if f == null:   # (there, but not readable now: never a reason to become somebody else)
			error = "Your player key could not be read (%s). Close other copies of the game and try again." % error_string(FileAccess.get_open_error())
			return
		var text := f.get_buffer(mini(f.get_length(), 16384)).get_string_from_ascii()
		f.close()
		if _take(text):
			_note_if_damaged()
			return
		if DirAccess.rename_absolute(path, "%s.bad-%d" % [path, int(Time.get_unix_time_from_system())]) != OK:
			error = "Your player key is damaged and could not be replaced. Restart your PC and try again."
			return
	_note_if_damaged()
	_task = WorkerThreadPool.add_task(_make.bind(path), false, "player key")
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:   # the task is always collected, also when the game closes first
		tree.process_frame.connect(_look)
		if tree.root != null:
			tree.root.tree_exiting.connect(_collect)

func _look() -> void:
	ready()

func _collect() -> void:
	if _task < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	error = _made[1]
	if not _take(_made[0]) and error == "":
		error = "Your player key could not be made. Restart the game and try again."
	_made = ["", ""]
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		tree.process_frame.disconnect(_look)
		if tree.root != null:
			tree.root.tree_exiting.disconnect(_collect)

## Worker thread: a new key, written whole under another name first, then moved into place.
func _make(p: String) -> void:
	var k := Crypto.new().generate_rsa(BITS)
	if k == null:
		return
	var text := k.save_to_string(false)
	var tmp := "%s.tmp-%d" % [p, OS.get_process_id()]
	var why := ""
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		why = error_string(FileAccess.get_open_error())
	else:
		FileAccess.set_unix_permissions(tmp, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)   # (Windows: the folder is this user's)
		f.store_string(text)
		f.close()
		if FileAccess.get_file_as_string(tmp) != text:
			why = "the disk may be full"
		elif not FileAccess.file_exists(p):   # (another copy of the game may have made one meanwhile: then that is the key)
			var err := DirAccess.rename_absolute(tmp, p)
			if err != OK:
				why = error_string(err)
		if FileAccess.file_exists(tmp):
			DirAccess.remove_absolute(tmp)
	if why != "":
		_made = [text, "Your player key could not be saved (%s). Free some disk space and try again." % why]
	else:
		_made = [FileAccess.get_file_as_string(p), ""]

## Use this private key's text. False = damaged (it must also sign something its own public half accepts).
func _take(text: String) -> bool:
	var lines := text.strip_edges().split("\n")   # (whole, by its first and last line: the engine logs an error for a cut one)
	if not lines[0].begins_with("-----BEGIN ") or not lines[0].contains("PRIVATE KEY-----") \
			or not lines[-1].begins_with("-----END ") or not lines[-1].contains("PRIVATE KEY-----"):
		return false
	var k := CryptoKey.new()
	if k.load_from_string(text, false) != OK or k.is_public_only():
		return false
	var p := k.save_to_string(true)
	var h := TEXT_TAG.sha256_buffer()
	if public_key(p) == null or not Crypto.new().verify(HashingContext.HASH_SHA256, h, Crypto.new().sign(HashingContext.HASH_SHA256, h, k), k):
		return false
	key = k
	pub = p
	id = id_of(p)
	return true

func _note_if_damaged() -> void:
	if not DirAccess.dir_exists_absolute(path.get_base_dir()):
		return
	var from := int(Time.get_unix_time_from_system()) - BAD_NOTE_DAYS * 86400
	for n in DirAccess.get_files_at(path.get_base_dir()):
		if n.begins_with(path.get_file() + ".bad-") and n.get_slice(".bad-", 1).to_int() > from:
			note = BAD_NOTE

# --- The proof -------------------------------------------------------------------------------------------------------

static func id_of(p_pub: String) -> String:
	return ID_PREFIX + p_pub.sha256_text()

static func new_nonce() -> String:
	return Crypto.new().generate_random_bytes(32).hex_encode()

static func prove_text(nonce: String, p_id: String, address: String) -> String:
	return "\n".join([TEXT_TAG, nonce, p_id, address])

## The answer to a server's nonce, for the address this player dialled.
func proof(nonce: String, address: String) -> Dictionary:
	var text := prove_text(nonce, id, address)
	var m := {"t": "proof", "addr": address,
		"sig": Crypto.new().sign(HashingContext.HASH_SHA256, text.sha256_buffer(), key).hex_encode()}
	if old != "":
		m["old"] = old_proof(old.sha256_text(), text)
	return m

## Shows that the sender had the old key whose hash is `old_hash`, for this one text only.
static func old_proof(old_hash: String, text: String) -> String:
	return Crypto.new().hmac_digest(HashingContext.HASH_SHA256, old_hash.to_utf8_buffer(), text.to_utf8_buffer()).hex_encode()

## The key in a public key's text from the wire, or null.
static func public_key(p_pub: String) -> CryptoKey:
	if p_pub.length() != 451 or RegEx.create_from_string(PUB_FORM).search(p_pub) == null:
		return null
	var k := CryptoKey.new()
	return k if k.load_from_string(p_pub, true) == OK and k.save_to_string(true) == p_pub else null

static func signed(p_pub: String, text: String, sig: String) -> bool:
	var k := public_key(p_pub)
	return k != null and is_hex(sig, SIG_HEX) and Crypto.new().verify(HashingContext.HASH_SHA256, text.sha256_buffer(), sig.hex_decode(), k)

static func is_hex(s: String, n: int) -> bool:
	if s.length() != n:
		return false
	for c in s:
		if not "0123456789abcdef".contains(c):
			return false
	return true

# --- Addresses -------------------------------------------------------------------------------------------------------

## The one way an address is written in a proof and in a server's setting: lower case, no scheme, path or usual port
## ("wss://Play.Example.org/" -> "play.example.org"). "" = not an address.
static func address_of(url: String) -> String:
	var m := RegEx.create_from_string("^(?:wss?://)?(\\[[0-9a-f:.]+\\]|[a-z0-9_-]+(?:\\.[a-z0-9_-]+)*)\\.?(?::([0-9]{1,5}))?(?:[/?].*)?$").search(url.strip_edges().to_lower())
	if m == null or url.length() > 300:
		return ""
	var port := m.get_string(2)
	return m.get_string(1) + (":%d" % port.to_int() if port != "" and not port.to_int() in [80, 443] else "")

## Is `address` one of this server's: in its setting, or this PC itself? No setting = every address is.
## (Another PC's address in the home network is not: that PC could pass a proof on.)
static func is_own(address: String, own: Array) -> bool:
	if own.is_empty() or own.has(address):
		return true
	var host := address.get_slice("]", 0).trim_prefix("[") if address.begins_with("[") else address.get_slice(":", 0)
	if host == "localhost":
		return true
	if not host.is_valid_ip_address():
		return false
	return host == "::1" or (host.begins_with("127.") and not host.contains(":")) or IP.get_local_addresses().has(host)

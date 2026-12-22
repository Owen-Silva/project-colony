#!/usr/bin/env bash
# Lane net-key step 1: how long a player's RSA-2048 key takes on this machine, in an EXPORTED release build (a throwaway
# project made here, exported with the game's own Godot 4.7.2 release templates; Linux or Windows runner).
# Prints KEYBENCH lines and one "KEYBENCH OK" or "KEYBENCH BAD". Keys are made fresh, never printed, and die with the run.
# cloudtest --committed [--os windows] --timeout 30 -- "bash tools/cloud_keybench.sh"
set -u
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
W=$PWD/kb_out; rm -rf "$W"; mkdir -p "$W/gd" "$W/p"
case "$(uname -s)" in
MINGW*|MSYS*)
	TPL="$(cygpath "$APPDATA")/Godot/export_templates/4.7.2.stable"
	curl -sSL -o "$W/g.zip" "$REL/Godot_v4.7.2-stable_win64.exe.zip" && 7z x -y -o"$W/gd" "$W/g.zip" >/dev/null
	G=$W/gd/Godot_v4.7.2-stable_win64_console.exe; PLAT="Windows Desktop"; EXE=kb.exe; PART="*windows_release_x86_64*";;
*)
	TPL="$HOME/.local/share/godot/export_templates/4.7.2.stable"
	curl -sSL -o "$W/g.zip" "$REL/Godot_v4.7.2-stable_linux.x86_64.zip" && unzip -q "$W/g.zip" -d "$W/gd"
	G=$W/gd/Godot_v4.7.2-stable_linux.x86_64; PLAT="Linux"; EXE=kb.x86_64; PART="*linux_release.x86_64*";;
esac
mkdir -p "$TPL"
curl -sSL -o "$W/tpl.zip" "$REL/Godot_v4.7.2-stable_export_templates.tpz" || { echo "KEYBENCH BAD (templates)"; exit 1; }
if command -v 7z >/dev/null; then 7z e -y -o"$TPL" "$W/tpl.zip" -r "$PART" version.txt >/dev/null; else unzip -qjo "$W/tpl.zip" "templates/$PART" templates/version.txt -d "$TPL"; fi
cd "$W/p" || exit 1
printf 'config_version=5\n[application]\nconfig/name="kb"\nrun/main_scene="res://m.tscn"\n[rendering]\nrenderer/rendering_method="gl_compatibility"\n' >project.godot
printf '[gd_scene load_steps=2 format=3]\n[ext_resource type="Script" path="res://m.gd" id="1"]\n[node name="M" type="Node"]\nscript = ExtResource("1")\n' >m.tscn
printf '[preset.0]\nname="kb"\nplatform="%s"\nrunnable=true\nexport_filter="all_resources"\ninclude_filter=""\nexclude_filter=""\nexport_path=""\n[preset.0.options]\nbinary_format/embed_pck=true\nbinary_format/architecture="x86_64"\n' "$PLAT" >export_presets.cfg
cat >m.gd <<'GD'
extends Node
func stat(name: String, a: Array) -> void:
	a.sort()
	print("KEYBENCH %s n=%d median_us=%d worst_us=%d" % [name, a.size(), a[a.size() / 2], a[-1]])
func _ready() -> void:
	print("KEYBENCH build debug=%s os=%s cpu=%s cores=%d" % [OS.is_debug_build(), OS.get_name(), OS.get_processor_name(), OS.get_processor_count()])
	var c := Crypto.new()
	var bad := 0
	var gen := []; var sg := []; var vf := []; var ld := []; var pb := []
	var lens := {}; var plens := {}; var tails := {}; var slens := {}
	for i in 20:
		var t := Time.get_ticks_usec()
		var k := c.generate_rsa(2048)
		gen.append(Time.get_ticks_usec() - t)
		var pub := k.save_to_string(true)
		plens[pub.length()] = true
		lens[k.save_to_string(false).length()] = true
		tails[pub.replace("\n", "").replace("-----END PUBLIC KEY-----", "").right(4)] = true
		var f := FileAccess.open("user://k.pem", FileAccess.WRITE)
		f.store_string(k.save_to_string(false)); f.close()
		t = Time.get_ticks_usec()
		var k2 := CryptoKey.new()
		if k2.load_from_string(FileAccess.get_file_as_string("user://k.pem"), false) != OK or k2.save_to_string(true) != pub:
			bad += 1
		ld.append(Time.get_ticks_usec() - t)
		t = Time.get_ticks_usec()
		var p := CryptoKey.new()
		if p.load_from_string(pub, true) != OK or not p.is_public_only() or p.save_to_string(true) != pub:
			bad += 1
		pb.append(Time.get_ticks_usec() - t)
		for j in 10:
			var h := ("x%d" % j).sha256_buffer()
			t = Time.get_ticks_usec()
			var s := c.sign(HashingContext.HASH_SHA256, h, k2)
			sg.append(Time.get_ticks_usec() - t)
			slens[s.size()] = true
			t = Time.get_ticks_usec()
			if not c.verify(HashingContext.HASH_SHA256, h, s, p):
				bad += 1
			vf.append(Time.get_ticks_usec() - t)
			s[5] = s[5] ^ 1
			if c.verify(HashingContext.HASH_SHA256, h, s, p) or c.verify(HashingContext.HASH_SHA256, h, PackedByteArray([1, 2]), p):
				bad += 1
	stat("generate_rsa", gen); stat("load_private", ld); stat("load_public", pb); stat("sign", sg); stat("verify", vf)
	print("KEYBENCH pub_len=%s priv_len=%s tail=%s sig_len=%s" % [plens.keys(), lens.keys(), tails.keys(), slens.keys()])
	var half := FileAccess.get_file_as_string("user://k.pem").left(800)
	print("KEYBENCH half_file err=%d empty err=%d" % [CryptoKey.new().load_from_string(half, false), CryptoKey.new().load_from_string("", false)])
	var got := []   # off the main thread
	var id := WorkerThreadPool.add_task(func(): got.append(Crypto.new().generate_rsa(2048).save_to_string(true).length()))
	WorkerThreadPool.wait_for_task_completion(id)
	print("KEYBENCH thread %s perms=%s" % [got, FileAccess.set_unix_permissions("user://k.pem", 384)])
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://k.pem"))
	print("KEYBENCH OK" if bad == 0 and got.size() == 1 else "KEYBENCH BAD bad=%d" % bad)
	get_tree().quit()
GD
"$G" --headless --path . --import >"$W/import.log" 2>&1
"$G" --headless --path . --export-release kb "$W/$EXE" >"$W/export.log" 2>&1
[ -f "$W/$EXE" ] || { tail -20 "$W/export.log"; echo "KEYBENCH BAD (no export)"; exit 1; }
"$W/$EXE" --headless >"$W/run.log" 2>&1
grep -aE "KEYBENCH|ERROR" "$W/run.log" | head -40
grep -aq "KEYBENCH OK" "$W/run.log"

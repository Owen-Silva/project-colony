#!/usr/bin/env node
// Imports the picked sound effects into the game (lane sfx-final; Owen 12-09: every sound a recorded file).
//
//   node tools/sfx_import.js <final-dir>
//
// <final-dir> is the sound picks' _final folder: final.json, SOUNDS.md (there or in its parent folder) and out/*.ogg
// (out/<id>.ogg for one take,
// out/<id>_1.ogg .. out/<id>_N.ogg for several, out/alert_<kind>.ogg for the done-alert chimes).
// It checks everything first and writes nothing if anything is wrong; then it:
//   - copies the named out/*.ogg files into game/audio/sfx/ and writes each one's .ogg.import (loop=true for the
//     ambience loops; an existing .import keeps its uid);
//   - deletes .ogg / .ogg.import files in game/audio/sfx/ that final.json no longer names;
//   - writes game/audio/sfx_index.gd (FILES + CREDITS, sorted), game/audio/sfx/CREDITS.md and
//     game/audio/sfx/SOUNDS.md (a copy of the picks' SOUNDS.md).
// It fails loudly on a missing or extra id, a missing file, a file that is not Ogg Vorbis, a licence that is not
// CC0 or CC BY, a file name outside the contract above, a loop flag that disagrees with game/audio/sfx.gd, or a
// one-shot that is not mono (the contract: one-shots mono, loops stereo; a mono loop only warns).
// No dependencies; plain node.

'use strict';
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const ROOT = path.resolve(__dirname, '..');
const SFX_GD = path.join(ROOT, 'game/audio/sfx.gd');
const CHIMES_GD = path.join(ROOT, 'game/audio/chimes.gd');
const OUT_DIR = path.join(ROOT, 'game/audio/sfx');
const INDEX_GD = path.join(ROOT, 'game/audio/sfx_index.gd');
const RES_DIR = 'res://game/audio/sfx/';
const GROUPS = ['ui', 'actions', 'ambience', 'creatures', 'citizens', 'alerts'];

const errors = [];
const warnings = [];
const fail = (msg) => errors.push(msg);
const warn = (msg) => warnings.push(msg);

function die(msg) {
	console.error('sfx_import: ' + msg);
	process.exit(1);
}

// ---- what the game expects: game/audio/sfx.gd SOUNDS (ids, aliases, loops, groups) + game/audio/chimes.gd KINDS
function readGame() {
	const sfx = fs.readFileSync(SFX_GD, 'utf8').replace(/\r\n/g, '\n');
	const block = sfx.match(/^const SOUNDS := \{\n([\s\S]*?)^\}/m);
	if (!block) die('cannot find "const SOUNDS := {" in game/audio/sfx.gd');
	const sounds = new Map();     // id -> {loop, alias, group}
	for (const line of block[1].split('\n')) {
		const m = line.match(/^\s*"([a-z0-9_]+)":\s*\{(.*)\},?\s*(#.*)?$/);
		if (!m) continue;
		const body = m[2];
		const src = body.match(/"src":\s*"([a-z0-9_]+)"/);
		const g = body.match(/"g":\s*"([a-z_]+)"/);
		sounds.set(m[1], {loop: /"loop":\s*true/.test(body), alias: src ? src[1] : null, group: g ? g[1] : null});
	}
	if (sounds.size === 0) die('no ids parsed from SOUNDS in game/audio/sfx.gd');
	const chimes = fs.readFileSync(CHIMES_GD, 'utf8');
	const k = chimes.match(/^const KINDS := \[([^\]]*)\]/m);
	if (!k) die('cannot find "const KINDS := [...]" in game/audio/chimes.gd');
	const kinds = [...k[1].matchAll(/"([a-z0-9_]+)"/g)].map((x) => x[1]);
	if (kinds.length === 0) die('no alert kinds parsed from game/audio/chimes.gd');
	return {sounds, kinds};
}

// ---- licences: CC0 or CC BY (any version); anything NC / SA / ND / other is refused
function normLicense(raw) {
	const s = String(raw == null ? '' : raw).trim();
	const u = s.toUpperCase().replace(/[_-]/g, ' ').replace(/\s+/g, ' ');
	if (u === '') return null;
	if (/\bNC\b|\bSA\b|\bND\b|NON ?COMMERCIAL|SHARE ?ALIKE|NO ?DERIV|SAMPLING/.test(u)) return null;
	if (/^CC ?0\b|^CC ZERO\b|^CREATIVE COMMONS (0|ZERO)\b|PUBLICDOMAIN\/ZERO\//.test(u)) return 'CC0';
	let m = u.match(/^(?:CC BY|CREATIVE COMMONS ATTRIBUTION|ATTRIBUTION)(?: (\d(?:\.\d)?))?(?: INTERNATIONAL| UNPORTED| GENERIC)?$/)
		|| u.match(/CREATIVECOMMONS\.ORG\/LICENSES\/BY\/(\d(?:\.\d)?)\/?$/);
	if (m) return m[1] ? 'CC BY ' + (m[1].includes('.') ? m[1] : m[1] + '.0') : 'CC BY';
	return null;
}

// ---- Ogg Vorbis identification header: {ok, codec, channels, rate}
function oggInfo(file) {
	const fd = fs.openSync(file, 'r');
	const buf = Buffer.alloc(256);
	const n = fs.readSync(fd, buf, 0, 256, 0);
	fs.closeSync(fd);
	if (n < 58 || buf.toString('latin1', 0, 4) !== 'OggS') return {ok: false, codec: 'not an Ogg file'};
	const off = 27 + buf[26];
	if (buf.toString('latin1', off, off + 8) === 'OpusHead') return {ok: false, codec: 'Opus (Godot imports Vorbis only)'};
	if (buf[off] !== 1 || buf.toString('latin1', off + 1, off + 7) !== 'vorbis') return {ok: false, codec: 'not Vorbis'};
	return {ok: true, codec: 'vorbis', channels: buf[off + 11], rate: buf.readUInt32LE(off + 12)};
}

// ---- Godot resource uids: 63-bit id, base 34 ("a".."y" then "0".."8"), most significant digit first
function uidText(id) {
	const ALPHA = 'abcdefghijklmnopqrstuvwxy012345678';
	let s = '';
	let v = id;
	while (v > 0n) {
		s = ALPHA[Number(v % 34n)] + s;
		v /= 34n;
	}
	return 'uid://' + s;
}
function newUid(resPath) {                         // deterministic per path, so a rerun from scratch is identical
	const h = crypto.createHash('sha256').update('project-colony sfx ' + resPath).digest();
	let id = h.readBigUInt64BE(0) & 0x7fffffffffffffffn;
	if (id === 0n) id = 1n;
	return uidText(id);
}
function existingUid(importFile) {
	if (!fs.existsSync(importFile)) return null;
	const m = fs.readFileSync(importFile, 'utf8').match(/^uid="(uid:\/\/[a-y0-8]+)"/m);
	return m ? m[1] : null;
}

function importText(name, uid, loop) {
	const res = RES_DIR + name;
	const dest = 'res://.godot/imported/' + name + '-' + crypto.createHash('md5').update(res).digest('hex') + '.oggvorbisstr';
	return [
		'[remap]', '',
		'importer="oggvorbisstr"',
		'type="AudioStreamOggVorbis"',
		'uid="' + uid + '"',
		'path="' + dest + '"', '',
		'[deps]', '',
		'source_file="' + res + '"',
		'dest_files=["' + dest + '"]', '',
		'[params]', '',
		'loop=' + (loop ? 'true' : 'false'),
		'loop_offset=0',
		'bpm=0',
		'beat_count=0',
		'bar_beats=4', '',
	].join('\n');
}

// ---- SOUNDS.md: every table row whose first cell is a bare id (^[a-z_]+$); a header row (the line after it is
// the |---| separator, e.g. "| id | file |") is not a sound
function soundsMdIds(text) {
	const ids = [];
	const lines = text.split(/\r?\n/);
	for (let i = 0; i < lines.length; i++) {
		const line = lines[i];
		if (!line.trim().startsWith('|')) continue;
		if (/^\s*\|\s*:?-{3,}/.test(lines[i + 1] || '')) continue;
		const first = line.trim().replace(/^\|/, '').split('|')[0].trim();
		if (/^[a-z_]+$/.test(first)) ids.push(first);
	}
	return ids;
}

const gdStr = (s) => JSON.stringify(String(s));
const mdCell = (s) => String(s == null ? '' : s).replace(/\|/g, '\\|').replace(/\r?\n/g, ' ').trim();
const byStr = (a, b) => (a < b ? -1 : a > b ? 1 : 0);

function main() {
	const arg = process.argv[2];
	if (!arg || arg === '-h' || arg === '--help') {
		console.log('usage: node tools/sfx_import.js <final-dir>   (final.json, out/*.ogg; SOUNDS.md there or one folder up)');
		process.exit(arg ? 0 : 2);
	}
	const finalDir = path.resolve(arg);
	const jsonPath = path.join(finalDir, 'final.json');
	let mdPath = path.join(finalDir, 'SOUNDS.md');
	if (!fs.existsSync(mdPath) && fs.existsSync(path.join(finalDir, '..', 'SOUNDS.md'))) mdPath = path.join(finalDir, '..', 'SOUNDS.md');
	const srcDir = path.join(finalDir, 'out');
	for (const p of [jsonPath, mdPath, srcDir]) if (!fs.existsSync(p)) die('missing ' + p);

	const {sounds, kinds} = readGame();
	let fin;
	try {
		fin = JSON.parse(fs.readFileSync(jsonPath, 'utf8'));
	} catch (e) {
		die('final.json does not parse: ' + e.message);
	}
	if (fin.version !== 1) fail('final.json version ' + fin.version + ' (expected 1)');
	if (!Array.isArray(fin.ids)) die('final.json has no "ids" array');

	// the ids the game needs files for: every SOUNDS id that is not an alias, plus alert_<kind>
	const want = new Map();       // id -> {loop, group}
	for (const [id, s] of sounds) {
		if (s.alias) {
			if (!sounds.has(s.alias) || sounds.get(s.alias).alias) fail(`sfx.gd alias ${id} -> ${s.alias} is not a sound with files`);
			continue;
		}
		want.set(id, {loop: s.loop, group: s.group});
	}
	for (const k of kinds) want.set('alert_' + k, {loop: false, group: 'alerts'});

	const entries = new Map();    // id -> {loop, files: [{...file, name, license}]}
	const allNames = new Map();   // file name -> id
	for (const e of fin.ids) {
		const id = e && e.id;
		if (typeof id !== 'string' || !/^[a-z0-9_]+$/.test(id)) {
			fail('final.json id ' + JSON.stringify(id) + ' is not a valid id');
			continue;
		}
		if (entries.has(id)) fail('final.json lists ' + id + ' twice');
		if (!want.has(id)) {
			fail(sounds.has(id) ? `final.json gives files to ${id}, an alias in sfx.gd` : `final.json id ${id} is not in sfx.gd SOUNDS or chimes.gd KINDS`);
			continue;
		}
		const w = want.get(id);
		if (!GROUPS.includes(e.group)) fail(`${id}: group ${JSON.stringify(e.group)} is not one of ${GROUPS.join('|')}`);
		else if (w.group && e.group !== w.group) warn(`${id}: group ${e.group} in final.json, ${w.group} in the game`);
		if (e.loop !== true && e.loop !== false) fail(`${id}: "loop" must be true or false`);
		else if (e.loop !== w.loop) fail(`${id}: loop=${e.loop} in final.json but ${w.loop} in the game (the 8 ambience loops loop; nothing else)`);
		const files = Array.isArray(e.files) ? e.files : [];
		if (files.length === 0) fail(`${id}: no files`);
		const names = files.map((f) => f && f.name);
		const expect = files.length === 1 ? [id + '.ogg'] : files.map((_, i) => `${id}_${i + 1}.ogg`);
		const sorted = names.slice().sort((a, b) => {
			const na = Number((String(a).match(/_(\d+)\.ogg$/) || [])[1]);
			const nb = Number((String(b).match(/_(\d+)\.ogg$/) || [])[1]);
			return na - nb || byStr(String(a), String(b));
		});
		if (sorted.join(',') !== expect.join(',')) fail(`${id}: file names ${JSON.stringify(names)}; the contract says ${JSON.stringify(expect)}`);
		const out = [];
		for (const f of files) {
			const name = f && f.name;
			if (typeof name !== 'string') continue;
			if (allNames.has(name)) fail(`${name} is named by both ${allNames.get(name)} and ${id}`);
			allNames.set(name, id);
			const src = path.join(srcDir, name);
			if (!fs.existsSync(src)) {
				fail(`${id}: out/${name} is missing`);
			} else {
				const info = oggInfo(src);
				if (!info.ok) fail(`${id}: out/${name} is ${info.codec}`);
				else {
					if (!w.loop && info.channels !== 1) fail(`${id}: out/${name} has ${info.channels} channels; one-shots must be mono`);
					else if (w.loop && info.channels !== 2) warn(`${name}: ${info.channels} channel(s); the contract says stereo loops`);
					if (info.rate !== 44100) warn(`${name}: ${info.rate} Hz; the contract says 44100`);
				}
			}
			const lic = normLicense(f.license);
			if (!lic) fail(`${name}: licence ${JSON.stringify(f.license)} is not CC0 or CC BY`);
			if (!f.author || !String(f.author).trim()) fail(`${name}: no author`);
			if (lic && lic !== 'CC0' && (!f.title || !f.source_url)) fail(`${name}: ${lic} needs a title and a source URL for its credit`);
			if (!f.source_url) warn(`${name}: no source URL`);
			out.push(Object.assign({}, f, {name, license: lic || String(f.license), author: String(f.author || '').trim()}));
		}
		out.sort((a, b) => expect.indexOf(a.name) - expect.indexOf(b.name));
		entries.set(id, {loop: w.loop, group: e.group, files: out});
	}
	for (const id of want.keys()) if (!entries.has(id)) fail(`final.json has no entry for ${id}`);

	// SOUNDS.md must list exactly the game's ids: every SOUNDS id (aliases too) plus alert_<kind>
	const mdText = fs.readFileSync(mdPath, 'utf8').replace(/\r\n/g, '\n');
	const mdIds = soundsMdIds(mdText);
	const mdSet = new Set(mdIds);
	const gameIds = new Set([...sounds.keys(), ...kinds.map((k) => 'alert_' + k)]);
	for (const id of mdIds) if (mdIds.indexOf(id) !== mdIds.lastIndexOf(id)) fail(`SOUNDS.md lists ${id} twice`);
	for (const id of gameIds) if (!mdSet.has(id)) fail(`SOUNDS.md has no row for ${id}`);
	for (const id of mdSet) if (!gameIds.has(id)) fail(`SOUNDS.md row ${id} is not a game sound id`);

	// stale files: .ogg / .ogg.import in game/audio/sfx/ that final.json no longer names
	const stale = fs.existsSync(OUT_DIR)
		? fs.readdirSync(OUT_DIR).filter((f) => /\.ogg(\.import)?$/.test(f) && !allNames.has(f.replace(/\.import$/, '')))
		: [];

	if (errors.length) {
		const uniq = [...new Set(errors)];
		console.error(`sfx_import: FAILED with ${uniq.length} problem(s); nothing written:`);
		for (const e of uniq) console.error('  - ' + e);
		process.exit(1);
	}

	// ---- write
	fs.mkdirSync(OUT_DIR, {recursive: true});
	const ids = [...entries.keys()].sort(byStr);
	let copied = 0;
	for (const id of ids) {
		const en = entries.get(id);
		for (const f of en.files) {
			const dst = path.join(OUT_DIR, f.name);
			const src = path.join(srcDir, f.name);
			if (!fs.existsSync(dst) || !fs.readFileSync(dst).equals(fs.readFileSync(src))) {
				fs.copyFileSync(src, dst);
				copied++;
			}
			const imp = dst + '.import';
			const uid = existingUid(imp) || newUid(RES_DIR + f.name);
			fs.writeFileSync(imp, importText(f.name, uid, en.loop));
		}
	}
	for (const f of stale) fs.unlinkSync(path.join(OUT_DIR, f));

	// credits: one entry per author and licence, sorted; site = the host of the author's first source link
	// (www. dropped; "" without one), which the in-game line counts by ("N freesound.org creators")
	const siteOf = (u) => {
		try {
			return new URL(String(u)).host.toLowerCase().replace(/^www\./, '');
		} catch (e) {
			return '';
		}
	};
	const credits = new Map();
	for (const id of ids) for (const f of entries.get(id).files) {
		const key = f.author + '\u0000' + f.license;
		if (!credits.has(key)) credits.set(key, {author: f.author, license: f.license, site: siteOf(f.source_url)});
	}
	const creditList = [...credits.values()].sort((a, b) => byStr(a.author.toLowerCase(), b.author.toLowerCase()) || byStr(a.author, b.author) || byStr(a.license, b.license));

	const gd = [
		'extends RefCounted',
		'## GENERATED: do not edit; tools/sfx_import.js writes it from the sound picks (final.json). Lane sfx-final.',
		'## FILES: sound id -> its recorded takes in game/audio/sfx/ (one, or <id>_1 .. <id>_N; game/audio/sfx.gd picks',
		'## one per play with its own RNG). alert_<kind> = the done-alert chime of each game/audio/chimes.gd KINDS entry.',
		'## CREDITS: every author with their licence and site (ui/options_panel.gd sums them up and links the full list,',
		'## game/audio/sfx/CREDITS.md on the public repo).',
		'',
		'const FILES := {',
		...ids.map((id) => '\t' + gdStr(id) + ': [' + entries.get(id).files.map((f) => gdStr(RES_DIR + f.name)).join(', ') + '],'),
		'}',
		'',
		'const CREDITS := [',
		...creditList.map((c) => '\t{"author": ' + gdStr(c.author) + ', "license": ' + gdStr(c.license) + ', "site": ' + gdStr(c.site) + '},'),
		']',
		'',
	].join('\n');
	fs.writeFileSync(INDEX_GD, gd);

	const rows = [];
	for (const id of ids) for (const f of entries.get(id).files) {
		const src = f.source_url ? `[link](${String(f.source_url).replace(/\)/g, '%29')})` : '';
		rows.push(`| ${id} | ${f.name} | ${mdCell(f.title)} | ${mdCell(f.author)} | ${mdCell(f.pack)} | ${src} | ${f.license} |`);
	}
	const byLic = new Map();
	for (const c of creditList) byLic.set(c.license, [...(byLic.get(c.license) || []), c.author]);
	const md = [
		'# Sound effect credits',
		'',
		'Generated by tools/sfx_import.js from the sound picks; do not edit by hand. Every sound effect in this folder',
		'is a recorded file under CC0 or CC BY; the CC BY ones are credited here as their licence asks.',
		'',
		...[...byLic.keys()].sort(byStr).map((l) => `- ${l}: ${byLic.get(l).join(', ')}`),
		'',
		'| Sound | File | Title | Author | Pack | Source | Licence |',
		'|---|---|---|---|---|---|---|',
		...rows,
		'',
	].join('\n');
	fs.writeFileSync(path.join(OUT_DIR, 'CREDITS.md'), md);
	fs.writeFileSync(path.join(OUT_DIR, 'SOUNDS.md'), mdText.endsWith('\n') ? mdText : mdText + '\n');

	const nFiles = ids.reduce((n, id) => n + entries.get(id).files.length, 0);
	const multi = ids.filter((id) => entries.get(id).files.length > 1).length;
	console.log(`sfx_import: ${ids.length} ids, ${nFiles} files (${multi} ids with several takes); ${copied} copied, ${stale.length} stale file(s) deleted`);
	console.log('  credits: ' + [...byLic.keys()].sort(byStr).map((l) => `${l} x${byLic.get(l).length}`).join(', '));
	console.log('  wrote game/audio/sfx_index.gd, game/audio/sfx/CREDITS.md, game/audio/sfx/SOUNDS.md');
	for (const w of warnings) console.log('  warning: ' + w);
}

main();

"""tick-730: patch.py <tree> plain|wrap - a throwaway tree gets the per-tick clock (plain) and a timer round every function
of sim/ (wrap). World and biome files stay as they are: the map threads call them too."""
import os, re, shutil, sys
tree, mode = sys.argv[1], sys.argv[2]
here = os.path.dirname(os.path.abspath(__file__))
sim = os.path.join(tree, 'sim')
shutil.copy(os.path.join(here, 't730.gd'), os.path.join(sim, 't730.gd'))
shutil.copy(os.path.join(here, 'probe.gd'), os.path.join(tree, 'tools', 't730_probe.gd'))
p = os.path.join(sim, 'sim_clock.gd')
s = open(p, encoding='utf-8').read()
a = '\t\tvar t0 := Time.get_ticks_usec()'
b = '\t\tworst_step_usec = maxi(worst_step_usec, dt)'
assert s.count(a) == 1 and s.count(b) == 1
s = s.replace(a, '\t\t_T730.pre(steps_total)\n' + a)
s = s.replace(b, '\t\tif _T730.post(sim, steps_total, dt):\n\t\t\tEngine.get_main_loop().quit()\n' + b)
open(p, 'w', encoding='utf-8', newline='\n').write(s.rstrip('\n') + '\n\nconst _T730 = preload("res://sim/t730.gd")\n')
if mode != 'wrap':
    sys.exit(0)
SKIP = re.compile(r'(^|/)(world[^/]*|defs|t730|sim_clock|commands)\.gd$|/biomes/')

def split(ps):
    out, depth, cur = [], 0, ''
    for c in ps:
        if c in '([{': depth += 1
        if c in ')]}': depth -= 1
        if c == ',' and depth == 0:
            out.append(cur); cur = ''
        else:
            cur += c
    if cur.strip(): out.append(cur)
    return [re.match(r'\s*(\w+)', x).group(1) for x in out]

n = 0
for root, _, files in os.walk(sim):
    for f in files:
        path = os.path.join(root, f).replace('\\', '/')
        if not f.endswith('.gd') or SKIP.search(path): continue
        lines = open(path, encoding='utf-8').read().split('\n')
        stem = re.sub(r'\W', '_', f[:-3])
        out, i, hit = [], 0, 0
        while i < len(lines):
            L = lines[i]
            m = re.match(r'(static )?func (\w+)\(', L)
            if not m or m.group(2) in ('_init', '_notification'):
                out.append(L); i += 1; continue
            depth, j = 1, m.end()
            while j < len(L) and depth:
                depth += (L[j] in '([{') - (L[j] in ')]}'); j += 1
            h = re.match(r'\s*(?:->\s*([\w\.\[\], ]+?))?\s*:', L[j:]) if depth == 0 else None
            k = i + 1
            while k < len(lines) and (lines[k].startswith('\t') or lines[k].strip() == '' or lines[k].startswith('#')): k += 1
            body = '\n'.join([L[j:]] + lines[i + 1:k])
            if not h or 'await ' in body or 'super' in body:
                out.append(L); i += 1; continue
            st, name, ret = m.group(1) or '', m.group(2), h.group(1)
            void = ret == 'void' or (ret is None and not re.search(r'\breturn[ \t]+[^\s#]', body))
            call = '%s__o_%s(%s)' % (name, stem, ', '.join(split(L[m.end():j - 1])))
            T = '_T7_' + stem
            head = L[:j] + (' -> ' + ret if ret else '') + ':'
            out += [head, '\tif not %s.on:' % T]
            out += ['\t\t' + call, '\t\treturn'] if void else ['\t\treturn ' + call]
            out += ['\tvar _c7: int = %s.ch' % T, '\t%s.ch = 0' % T, '\tvar _t7 := Time.get_ticks_usec()',
                    '\t' + ('' if void else 'var _r7 = ') + call,
                    '\t%s.add("%s.%s", Time.get_ticks_usec() - _t7, _c7)' % (T, stem, name)]
            if not void: out.append('\treturn _r7')
            out += ['', L.replace('func %s(' % name, 'func %s__o_%s(' % (name, stem), 1)]
            hit += 1; i += 1
        if hit:
            out += ['', 'const _T7_%s = preload("res://sim/t730.gd")' % stem, '']
            open(path, 'w', encoding='utf-8', newline='\n').write('\n'.join(out))
            n += hit
print('T7 wrapped %d functions in %s' % (n, tree))

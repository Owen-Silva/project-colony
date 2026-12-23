#!/usr/bin/env python3
"""lane late-prof: wrap the top-level functions of sim/**/*.gd with late_prof_acc enter/leave. CLOUD CHECKOUT ONLY:
it rewrites game files in place; never commit its result. Writes tools/qa/late_prof_names.json (fid -> file:line name).
Skipped: _init and friends, coroutines, functions that call super, one-liners and bodies of 1-3 lines without a
loop (their time stays in the caller)."""
import json, os, re, sys

SKIP = {'_init', '_static_init', '_notification', '_get', '_set', '_to_string', '_get_property_list'}
HEAD = re.compile(r'^(static\s+)?func\s+([A-Za-z_]\w*)\s*\(')


def scan_header(lines, i):
    """(params text, return type text, header end line, inline body) of the func starting at line i."""
    text = '\n'.join(lines[i:i + 40])
    start = text.index('(')
    depth, k, q = 0, start, ''
    close = -1
    while k < len(text):
        ch = text[k]
        if q:
            if ch == '\\':
                k += 2
                continue
            if ch == q:
                q = ''
        elif ch in '"\'':
            q = ch
        elif ch == '#':
            while k < len(text) and text[k] != '\n':
                k += 1
            continue
        elif ch in '([{':
            depth += 1
        elif ch in ')]}':
            depth -= 1
            if depth == 0 and close < 0:
                close = k
        elif ch == ':' and depth == 0 and close >= 0:
            params = text[start + 1:close]
            ret = text[close + 1:k].strip()
            end = i + text[:k].count('\n')
            rest = text[k + 1:].split('\n', 1)[0].strip()
            if rest.startswith('#'):
                rest = ''
            return params, ret, end, rest
        k += 1
    raise ValueError('no header end at line %d' % (i + 1))


def split_params(p):
    out, depth, q, cur = [], 0, '', ''
    k = 0
    while k < len(p):
        ch = p[k]
        if q:
            cur += ch
            if ch == q:
                q = ''
        elif ch in '"\'':
            q = ch
            cur += ch
        elif ch == '#':
            while k < len(p) and p[k] != '\n':
                k += 1
            continue
        elif ch in '([{':
            depth += 1
            cur += ch
        elif ch in ')]}':
            depth -= 1
            cur += ch
        elif ch == ',' and depth == 0:
            out.append(cur)
            cur = ''
        else:
            cur += ch
        k += 1
    out.append(cur)
    return [' '.join(x.split()) for x in out if x.strip()]


def body_of(lines, end):
    out = []
    for ln in lines[end + 1:]:
        if ln.strip() == '' or ln.lstrip().startswith('#'):
            continue
        if ln[0] not in ' \t' and ln[0] not in ')]}':
            break
        out.append(ln)
    return out


def main(root):
    names = ['(calibration)']
    files = []
    for d, _, fs in os.walk(os.path.join(root, 'sim')):
        files += [os.path.join(d, f) for f in fs if f.endswith('.gd')]
    skipped = 0
    for fi, path in enumerate(sorted(files)):
        rel = os.path.relpath(path, root).replace(os.sep, '/')
        lines = open(path, encoding='utf-8').read().split('\n')
        acc = '_LPA%d' % fi
        inserts = {}
        renames = {}
        for i, ln in enumerate(lines):
            m = HEAD.match(ln)
            if not m:
                continue
            name = m.group(2)
            params, ret, end, inline = scan_header(lines, i)
            body = body_of(lines, end)
            code = [b.split('#')[0] for b in body]
            joined = '\n'.join(code)
            loop = re.search(r'^\s*(for|while)\s', joined, re.M)
            if name in SKIP or inline or re.search(r'\bawait\b|\bsuper\s*[.(]', joined) or (len(body) <= 3 and not loop):
                skipped += 1
                continue
            fid = len(names)
            names.append('%s:%d %s' % (rel, i + 1, name))
            ps = split_params(params)
            args = ', '.join(re.match(r'[A-Za-z_]\w*', p).group(0) for p in ps)
            static = 'static ' if m.group(1) else ''
            inner = '_lp%d_%s' % (fid, name)
            rtype = ret[2:].strip() if ret.startswith('->') else ''
            valued = (rtype != 'void') if rtype else bool(re.search(r'\breturn[ \t]+\S', joined))
            call = '%s(%s)' % (inner, args)
            w = ['%sfunc %s(%s)%s:' % (static, name, ', '.join(ps), (' -> ' + rtype) if rtype else ''),
                 '\t%s.enter(%d)' % (acc, fid)]
            if valued:
                w += ['\tvar _lpr = %s' % call, '\t%s.leave(%d)' % (acc, fid), '\treturn _lpr']
            else:
                w += ['\t%s' % call, '\t%s.leave(%d)' % (acc, fid)]
            inserts[i] = w
            renames[i] = (name, inner)
        if not inserts:
            continue
        out = []
        first = min(inserts)
        for i, ln in enumerate(lines):
            if i == first:
                # before any comment / annotation block that belongs to the first function
                j = len(out)
                while j > 0 and (out[j - 1].startswith('#') or out[j - 1].startswith('@')) and not out[j - 1].startswith('@tool'):
                    j -= 1
                out.insert(j, 'const %s = preload("res://tools/qa/late_prof_acc.gd")' % acc)
            if i in inserts:
                out += inserts[i] + ['']
                name, inner = renames[i]
                ln = re.sub(r'func\s+%s\s*\(' % name, 'func %s(' % inner, ln, count=1)
            out.append(ln)
        open(path, 'w', encoding='utf-8', newline='\n').write('\n'.join(out))
    json.dump(names, open(os.path.join(root, 'tools/qa/late_prof_names.json'), 'w', newline='\n'))
    print('late_prof_patch: wrapped %d functions, skipped %d, files %d' % (len(names) - 1, skipped, len(files)))


if __name__ == '__main__':
    main(sys.argv[1] if len(sys.argv) > 1 else '.')

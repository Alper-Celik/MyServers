#!/usr/bin/env python3
"""Generate the Tailcloakify dark-mode stylesheet from a theme jar.

Usage: python3 pkgs/tailcloakify-dark.gen.py path/to/tailcloakify.jar [version]

Called from tailcloakify-dark.nix at build time (output is not committed);
reading the jar directly keeps the generated CSS in lockstep with the pinned
upstream artifact.

Reads the theme's compiled Tailwind CSS (KcPage-*.css inside the jar), remaps
every literal color declaration to a dark-scheme equivalent, and adds manual
overrides for the PatternFly pieces the theme inherits from parent=keycloak
(form controls, inline alerts). Everything is wrapped in
@media (prefers-color-scheme: dark), so light mode is unaffected.
"""
import re
import sys
import zipfile

jar_path = sys.argv[1] if len(sys.argv) > 1 else None
if not jar_path:
    sys.exit(__doc__)
version = sys.argv[2] if len(sys.argv) > 2 else "1.3.2"

with zipfile.ZipFile(jar_path) as jar:
    candidates = [
        n
        for n in jar.namelist()
        if re.fullmatch(r"theme/Tailcloakify/login/resources/dist/assets/KcPage-[^/]+\.css", n)
    ]
    if len(candidates) != 1:
        sys.exit(f"expected one KcPage-*.css in jar, found: {candidates}")
    css = jar.read(candidates[0]).decode()

GRAY = {
    'text':   [(90.0, '#f4f4f5'), (60.0, '#d4d4d8'), (50.0, '#a1a1aa'), (40.0, '#d4d4d8'),
               (30.0, '#e4e4e7'), (0.0, '#fafafa')],
    'bg':     [(97.5, '#131316'), (96.0, '#09090b'), (90.0, '#3f3f46'), (78.0, '#3f3f46'),
               (62.0, '#3f3f46'), (50.0, '#3f3f46'), (38.0, '#27272a'), (0.0, '#18181b')],
    'border': [(97.5, '#52525b'), (90.0, '#52525b'), (78.0, '#52525b'), (62.0, '#71717a'),
               (50.0, '#a1a1aa'), (38.0, '#52525b'), (0.0, '#3f3f46')],
    'ring':   [(100.0, '#a1a1aa')],
    'outline':[(100.0, '#a1a1aa')],
}
BLUE = {
    'bg':     [(90.0, '#172554'), (52.0, '#2563eb'), (0.0, '#1d4ed8')],
    'text':   [(78.0, '#93c5fd'), (60.0, '#60a5fa'), (50.0, '#60a5fa'), (0.0, '#60a5fa')],
    'border': [(72.0, '#3b82f6'), (55.0, '#60a5fa'), (50.0, '#60a5fa'), (0.0, '#2563eb')],
    'ring':   [(100.0, '#3b82f6')],
    'outline':[(100.0, '#60a5fa')],
}
RED = {
    'bg':     [(90.0, '#450a0a'), (0.0, '#7f1d1d')],
    'text':   [(0.0, '#fca5a5')],
    'border': [(0.0, '#f87171')],
    'outline':[(0.0, '#f87171')],
    'ring':   [(100.0, '#f87171')],
}
ORANGE = {
    'bg':     [(90.0, '#2a1608'), (0.0, '#7c2d12')],
    'text':   [(0.0, '#fdba74')],
    'border': [(0.0, '#fb923c')],
    'ring':   [(100.0, '#fb923c')],
    'outline':[(100.0, '#fdba74')],
}

def lookup(tbl, kind, L):
    rows = tbl.get(kind) or tbl.get('text') or tbl.get('bg')
    for th, val in rows:
        if L >= th: return val
    return rows[-1][1]

def kind_of(prop):
    if prop == 'color' or prop == 'fill' or prop == 'stroke': return 'text'
    if prop in ('background-color','background'): return 'bg'
    if 'border' in prop: return 'border'
    if prop == '--tw-ring-color' or prop == 'ring-color': return 'ring'
    if prop == 'outline-color': return 'outline'
    if prop == '--tw-ring-offset-color': return 'offset'
    return None

def map_value(prop, v):
    k = kind_of(prop)
    if k is None: return None
    v = v.strip()
    if v in ('inherit','currentcolor','currentColor','transparent','initial','unset','none','auto','') or v == '#0000': return None
    if v == 'oklch(100% 0 0)' or v == '#fff' or v == 'white' or v == 'var(--color-white)':
        if k == 'text': return None  # keep white text
        if k == 'offset': return '#18181b'
        if k == 'bg': return '#18181b'
        if k == 'border': return '#3f3f46'
        return None
    if v == '#000' or v == 'var(--color-black)' or v == 'black':
        return '#ffffff' if k == 'text' else None
    if v.startswith('rgb(229 231 235'):
        return '#3f3f46' if k in ('border',) else None
    m = re.match(r'oklch\(([0-9.]+)%\s+([0-9.]+)\s+([0-9.]+)', v)
    if m:
        L, C, H = float(m.group(1)), float(m.group(2)), float(m.group(3))
    else:
        m2 = re.match(r'oklab\(([0-9.]+)%', v)
        if m2:
            if k == 'bg': return '#17255480'  # tinted light surface -> dark tint
            return None
        mv = re.match(r'var\(--color-([a-z]+)(?:-(\d+))?\)', v)
        if not mv: return None
        name, num = mv.group(1), mv.group(2)
        if name in ('red','orange'):
            tbl = RED if name=='red' else ORANGE
            return lookup(tbl, k, 0.0 if k != 'bg' else (95.0 if name=='orange' else 97.0))
        return None
    if C >= 0.05 or (L >= 90 and C >= 0.01 and 245 <= H <= 262):
        if 240 <= H <= 270:
            return lookup(BLUE, k, L)
    if C < 0.06:
        return lookup(GRAY, k, L)
    if 10 <= H < 35 and C >= 0.08:
        return lookup(RED, k, L)
    if 35 <= H < 90 and C >= 0.04:
        return lookup(ORANGE, k, L)
    return None

out_rules = {}
for sel, body in re.findall(r'([^{}]+)\{([^{}]*)\}', css):
    sel = sel.strip()
    if not sel or sel.startswith('@'): continue
    decls = []
    for part in body.split(';'):
        if ':' not in part: continue
        prop, val = part.split(':', 1)
        prop = prop.strip(); val = val.strip()
        imp = ''
        if val.endswith('!important'):
            imp = ' !important'; val = val[:-len('!important')].strip()
        nv = map_value(prop, val)
        if nv:
            decls.append(f'{prop}:{nv}{imp}')
    if sel == 'body.kcBodyClass':
        decls = [d for d in decls if not d.startswith('background')]
    if decls:
        out_rules.setdefault(sel, [])
        out_rules[sel].extend([d for d in decls if d not in out_rules[sel]])

manual = """
html { color-scheme: dark; }
body, body.kcBodyClass { background-color: #09090b !important; color: #f4f4f5 !important; }
.kcFormCardClass { background-color: #18181b; border-color: #3f3f46; color: #f4f4f5; }
.separate:before, .separate:after { border-color: #3f3f46 !important; }
::placeholder { color: #a1a1aa !important; }
.kcLoginClass input:-webkit-autofill,
.kcLoginClass input:-webkit-autofill:hover,
.kcLoginClass input:-webkit-autofill:focus {
  -webkit-text-fill-color: #f4f4f5;
  -webkit-box-shadow: 0 0 0 1000px #18181b inset;
  caret-color: #f4f4f5;
}
.kcLoginClass img[alt="Logo"] { filter: none; }
/* PatternFly (parent=keycloak) form controls */
.pf-c-form-control {
  --pf-c-form-control--Color: #f4f4f5;
  --pf-c-form-control--BackgroundColor: #18181b;
  --pf-c-form-control--BorderTopColor: #3f3f46;
  --pf-c-form-control--BorderRightColor: #3f3f46;
  --pf-c-form-control--BorderBottomColor: #3f3f46;
  --pf-c-form-control--BorderLeftColor: #3f3f46;
}
.pf-c-form-control:disabled {
  --pf-c-form-control--disabled--BackgroundColor: #09090b;
  --pf-c-form-control--disabled--Color: #71717a;
  --pf-c-form-control--disabled--BorderColor: #3f3f46;
}
.pf-c-form__label-text { color: #e4e4e7; }
button.bg-secondary-100 { background-color: #27272a; }
button.bg-secondary-100:hover { background-color: #3f3f46; }
/* PatternFly inline alerts */
.alert-error { background-color: #2a1215; color: #fca5a5; border-color: #f87171; }
.alert-warning { background-color: #2a1f0a; color: #fcd34d; border-color: #fbbf24; }
.alert-info { background-color: #10233a; color: #93c5fd; border-color: #60a5fa; }
.alert-success { background-color: #0f2a1a; color: #86efac; border-color: #4ade80; }
.pf-c-alert.pf-m-inline.pf-m-danger {
  --pf-c-alert--m-inline--m-danger--BackgroundColor: #2a1215;
  --pf-c-alert--m-danger__title--Color: #fca5a5;
  --pf-c-alert--m-danger__icon--Color: #f87171;
}
.pf-c-alert.pf-m-inline.pf-m-warning {
  --pf-c-alert--m-inline--m-warning--BackgroundColor: #2a1f0a;
  --pf-c-alert--m-warning__title--Color: #fcd34d;
  --pf-c-alert--m-warning__icon--Color: #fbbf24;
}
.pf-c-alert.pf-m-inline.pf-m-info {
  --pf-c-alert--m-inline--m-info--BackgroundColor: #10233a;
  --pf-c-alert--m-info__title--Color: #93c5fd;
  --pf-c-alert--m-info__icon--Color: #60a5fa;
}
.pf-c-alert.pf-m-inline.pf-m-success {
  --pf-c-alert--m-inline--m-success--BackgroundColor: #0f2a1a;
  --pf-c-alert--m-success__title--Color: #86efac;
  --pf-c-alert--m-success__icon--Color: #4ade80;
}
"""

def indent(block):
    return '\n'.join(('  ' + ln) if ln.strip() else ln for ln in block.strip().splitlines())

lines = ['@media (prefers-color-scheme: dark) {', indent(manual)]
for sel, decls in out_rules.items():
    lines.append(f'  {sel} {{ {"; ".join(decls)}; }}')
lines.append('}')
sys.stdout.write(f'/* Tailcloakify {version} dark-mode overrides, generated from KcPage CSS */\n' + '\n'.join(lines) + '\n')

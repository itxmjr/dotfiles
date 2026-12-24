#!/usr/bin/env bash
# Keeps mjr-skills' setup and update in sync with each other and with the board config. Reads files only.
#   bash tests/run.sh
#   MJR_SKILL=/path/to/SKILL.md bash tests/run.sh   # check another copy (for example the base version)
set -uo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
SKILL="${MJR_SKILL:-$HERE/../SKILL.md}"
HOOKS="${MJR_HOOKS_DIR:-$HERE/../../mjr-coordinate/hooks}"   # where mjr_hooks.py (DEFAULTS) is

python3 -I -B - "$SKILL" "$HOOKS" <<'PYEOF'
import re, sys
skill, hooks = sys.argv[1], sys.argv[2]
sys.path.insert(0, hooks)
import mjr_hooks  # noqa: E402  (the board config's DEFAULTS: every setting a project can have)

text = open(skill, encoding='utf-8').read()
sections = {}
for part in re.split(r'(?m)^## ', text)[1:]:
    head, _, body = part.partition('\n')
    sections[head.strip()] = body

def find(pred):
    return next((b for h, b in sections.items() if pred(h)), None)

rnd = find(lambda h: 'settings round' in h.lower())
setup = find(lambda h: h.startswith('Setting a project up'))
update = find(lambda h: '/mjr-skills update' in h)
KEYS = set(mjr_hooks.DEFAULTS) | {'mode'}
NOT_ASKED = {'board', 'base', 'links', 'lead', 'notify', 'preflight'}  # derived or written by setup itself

def keys_in(body):
    """Config keys named in backticks, in order of first mention (`claims.bash_warn` -> claims)."""
    out = []
    for tok in re.findall(r'`([A-Za-z_][A-Za-z0-9_.]*)`', body or ''):
        top = tok.split('.')[0]
        if top in KEYS and top not in out:
            out.append(top)
    return out

results = []
def check(name, ok, detail=''):
    results.append((name, bool(ok), detail))

check('there is a "settings round" section', rnd is not None)
check('setup has a section', setup is not None)
check('update has a section', update is not None)
round_keys = keys_in(rnd)
missing = sorted((KEYS - NOT_ASKED) - set(round_keys))
check('every setting a user sets is in the round', not missing, f'missing: {missing}')
check('the approval mode comes first in the round', round_keys[:1] == ['mode'], f'first: {round_keys[:2]}')
check('auto_scope comes right after the mode', round_keys[1:2] == ['auto_scope'], f'order: {round_keys[:3]}')
extra = sorted(set(keys_in(setup)) - set(round_keys) - NOT_ASKED)
check('every setting setup names is in the round', not extra, f'not in the round: {extra}')
check('setup asks the settings round', setup is not None and 'settings round' in setup.lower())
up = (update or '').lower()
check('update asks the settings round', 'settings round' in up)
check('update shows each current value', 'current value' in up)
extra = sorted(set(keys_in(update)) - set(round_keys) - NOT_ASKED)
check('every setting update names is in the round', not extra, f'not in the round: {extra}')

fail = 0
for name, ok, detail in results:
    print(f'  {"ok  " if ok else "FAIL"} {name}' + ('' if ok or not detail else f'  ({detail})'))
    fail += not ok
print(f'\n{len(results) - fail} passed, {fail} failed')
sys.exit(1 if fail else 0)
PYEOF

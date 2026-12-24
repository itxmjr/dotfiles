#!/usr/bin/env python3
"""Board hooks for mjr-coordinate / mjr-worker. No dependencies.

  session-start  worker: its board row, brief, inbox, the lead's name and the last log lines.
                 lead: a checklist for after a start, resume or compaction, and every worker's status line.
                 (SessionStart)
  claims, claims-snapshot, claims-check
                 moved to mjr-claims (hooks/mjr_claims.py): this script runs it with the same input, arguments
                 and exit code, so settings written for this script keep working
  heavy, wait-heavy
                 moved to mjr-machine (hooks/mjr_machine.py): this script runs it with the same input, arguments
                 and exit code, so settings written for this script keep working
  notify         a desktop popup (notify-send) for each new worker line in log.md whose state needs the user:
                 READY-*, BLOCKED, DONE, PLANNING, UNDELIVERED (PostToolUse). It works while the lead is closed;
                 each line pops up once, whichever session's hook sees it first. "notify": false turns it off,
                 a list of states replaces the default.
  mode           run by hand in the lead's checkout: `mode` prints the approval mode, `mode ask|auto [who]` sets it
                 (writes <board>/mode.md and a log line). ask = the user approves plans and decisions (default);
                 auto = the lead approves them and logs why. Only the lead's checkout may set it, and the claims
                 hook blocks edits to mode.md from any other checkout.

  config         run by hand: `config` prints every setting with its default filled in, the problems found and the
                 launcher in effect; `config set <key>[.<part>] <json or word> [who]` (the lead's checkout only)
                 changes one and writes a CONFIG log line. A value that adds a problem is refused, and so is
                 an auto_scope item that always stays the user's (push, merge_without_green, secrets, mode, ...).
                 claims.bash_warn false turns claims-snapshot / claims-check off.

Config, first found: <worktree>/.claude/mjr.json, then <worktree>/.mjr/config.json (every key in DEFAULTS below):
  {"board": "<dir with board.md, claims.md, log.md, inbox/, status/>", "heavy": ["preflight.sh", "test-db.sh"],
   "machine": {"max_jobs": 2, "max_load": <default: CPU count>, "min_free_gb": 6},
   "lead": "<optional: absolute path of the lead's checkout; default: the main worktree>", ...}
  (the old flat keys heavy_max_jobs / heavy_max_load / heavy_min_free_gb are still read; machine.* wins)
No config: every hook does nothing. A hook never fails a tool call because of its own error.
"""
import fcntl
import json
import math
import os
import re
import subprocess
import sys
import time


def git_root(start):
    try:
        r = subprocess.run(['git', '-C', start, 'rev-parse', '--show-toplevel'], capture_output=True, text=True, timeout=5)
        return r.stdout.strip() or start
    except Exception:
        return start


CFG_FILES = ('.claude/mjr.json', '.mjr/config.json')


def cfg_path(root):
    """The config file the hooks read (the first that exists), or None."""
    for rel in CFG_FILES:
        p = os.path.join(root, rel)
        if os.path.isfile(p):
            return p
    return None


def load_cfg(root):
    p = cfg_path(root)
    if not p:
        return None
    try:
        with open(p, encoding='utf-8') as f:
            return json.load(f)
    except Exception:
        return None


def table(path):
    """Rows of the markdown tables in a file, header and separator rows dropped."""
    rows = []
    if not os.path.isfile(path):
        return rows
    with open(path, encoding='utf-8') as f:
        for line in f:
            s = line.strip()
            if not s.startswith('|') or set(s) <= set('|-: '):
                continue
            cells = [c.strip().strip('`') for c in s.strip('|').split('|')]
            if cells and cells[0].lower() in ('worker', 'path', 'path or glob'):
                continue
            rows.append(cells)
    return rows


def current_worker(board, root):
    me = os.path.realpath(root)
    for cells in table(os.path.join(board, 'board.md')):
        if len(cells) >= 2 and cells[1] and os.path.realpath(os.path.expanduser(cells[1])) == me:
            return cells[0], cells
    return None, None


def worker_rows(board):
    """The board's worker rows above a "## Finished" heading: finished work never counts against max_workers."""
    rows, path = [], os.path.join(board, 'board.md')
    if not os.path.isfile(path):
        return rows
    with open(path, encoding='utf-8') as f:
        for line in f:
            s = line.strip()
            if re.match(r'^#+\s*finished\b', s, re.I):
                break
            if not s.startswith('|') or set(s) <= set('|-: '):
                continue
            cells = [c.strip().strip('`') for c in s.strip('|').split('|')]
            if cells and cells[0] and cells[0].lower() not in ('worker', 'path', 'path or glob') and len(cells) >= 2:
                rows.append(cells)
    return rows


def worker_state(board, name):
    """The state word of a worker's status file ("[name] STOPPED ..." or "STOPPED ..."), or '' with no file."""
    line = first_line(os.path.join(board, 'status', f'{name}.md'), 200)
    line = re.sub(r'^\[[^\]]*\]\s*', '', line)
    return line.split(' ', 1)[0].upper() if line else ''


def worker_roots(cfg, root):
    """Real paths of the worktrees the board registers as workers."""
    b = cfg.get('board')
    if not isinstance(b, str):
        return set()
    return {os.path.realpath(os.path.expanduser(c[1])) for c in table(os.path.join(root, b, 'board.md'))
            if len(c) >= 2 and c[1]}


def is_lead(cfg, root):
    """The lead's checkout: the config's "lead" path, else the main worktree (not a linked one). A "lead" that
    names a registered worker's worktree is never trusted: a worker can write a config through its links."""
    lead = cfg.get('lead')
    if isinstance(lead, str) and lead.strip():
        lp = os.path.realpath(os.path.expanduser(lead))
        if lp not in worker_roots(cfg, root):
            return lp == os.path.realpath(root)
    try:
        r = subprocess.run(['git', '-C', root, 'rev-parse', '--git-dir', '--git-common-dir'],
                           capture_output=True, text=True, timeout=5)
        d = [os.path.realpath(os.path.join(root, x)) for x in r.stdout.split()]
        return len(d) == 2 and d[0] == d[1]
    except Exception:
        return False


def first_line(path, limit=300):
    try:
        with open(path, encoding='utf-8') as f:
            for line in f:
                if line.strip() and not line.startswith('#'):
                    return line.strip()[:limit]
    except Exception:
        pass
    return ''


MODES = ('ask', 'auto')
MODE_ALIASES = {'on': 'ask', 'off': 'auto', 'approvals-on': 'ask', 'approvals-off': 'auto'}


def approval_mode(board):
    """The board's approval mode: the first word of mode.md if it is a known mode, else 'ask'."""
    word = first_line(os.path.join(board, 'mode.md'), 40).split(' ')[0].lower()
    return word if word in MODES else 'ask'


def mode_line(mode, lead_name, scope=None):
    if mode == 'auto':
        what = ', '.join(scope) if scope is not None else 'plans, decisions and fixes'
        return (f'[mjr mode] auto: the lead ("{lead_name or "see lead.md"}") approves {what or "nothing"} and logs '
                'why (auto_scope); everything else goes to the user. Push, PR create, fetch, merge without green, '
                'production, secrets, deleting unmerged work, new scope and the mode itself always stay the user\'s.')
    return '[mjr mode] ask: the user approves every plan and decision; the lead recommends.'


# The board config: every key optional. `config` prints the effective values, `config set` (the lead's checkout
# only) changes one and logs it. The skill texts read most keys; the hooks read board, lead, heavy, machine,
# notify, claims, auto_scope (printed at session start), max_workers and launcher.
AUTO_KINDS = ('plans', 'commit_plans', 'review_fixes', 'ab_questions', 'claim_loans', 'model_switches', 'launches',
              'merged_cleanup')
NEVER_AUTO = ('push', 'pr_create', 'fetch', 'merge_without_green', 'secrets', 'production', 'delete_unmerged',
              'new_scope', 'mode')
LAUNCHERS = ('auto', 'orca', 'claude-cli', 'manual')
DEFAULTS = {
    'board': None, 'base': 'main', 'links': [], 'lead': None,
    'heavy': [], 'machine': {'max_jobs': 2, 'max_load': None, 'min_free_gb': 6},
    'auto_scope': ['plans', 'commit_plans', 'review_fixes', 'ab_questions', 'claim_loans', 'model_switches'],
    'launcher': 'auto',
    'models': {'lead': 'strong/medium', 'plan_risky': 'strong/medium', 'build': 'mid/medium',
               'review': 'strong/medium', 'mechanical': 'mid/low'},
    'max_workers': 6, 'merge_on_push': False,
    'review': {'passes': 1, 're_passes': 1, 'model': 'review'},
    'private_words': [], 'signing_reminder': True, 'user_name': 'the user',
    'notify': None,  # None: the default states (NOTIFY_STATES); false: off; a list: those states
    'preflight': {}, 'claims': {'bash_warn': True, 'file': None},
}
LEGACY_KEYS = ('heavy_max_jobs', 'heavy_max_load', 'heavy_min_free_gb')  # still read; machine.* wins


def _is_num(v):
    """A finite number: NaN and Infinity are refused (a NaN limit used to crash the heavy guard into allowing)."""
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


def _str_list(v):
    return isinstance(v, list) and all(isinstance(x, str) for x in v)


def config_problems(cfg):
    """What is wrong with a config: unknown keys, wrong types, values out of range. [] when it is fine."""
    out = []
    for k, v in cfg.items():
        if k not in DEFAULTS and k not in LEGACY_KEYS:
            out.append(f'unknown key "{k}"')
            continue
        bad = False
        if k in ('board', 'base', 'lead', 'user_name'):
            bad = v is not None and not isinstance(v, str)
        elif k in ('links', 'heavy', 'private_words'):
            bad = not _str_list(v)
        elif k in ('merge_on_push', 'signing_reminder'):
            bad = not isinstance(v, bool)
        elif k == 'max_workers':
            bad = not (isinstance(v, int) and not isinstance(v, bool) and v >= 1)
        elif k == 'launcher':
            bad = v not in LAUNCHERS
            if bad:
                out.append(f'launcher "{v}": use one of {", ".join(LAUNCHERS)}')
                continue
        elif k == 'auto_scope':
            if not _str_list(v):
                bad = True
            else:
                for x in v:
                    if x in NEVER_AUTO:
                        out.append(f'auto_scope "{x}": never in auto, it stays the user\'s (ignored)')
                    elif x not in AUTO_KINDS:
                        out.append(f'auto_scope "{x}": unknown; use some of {", ".join(AUTO_KINDS)} (ignored)')
        elif k == 'notify':
            bad = not (v is None or v is False or _str_list(v))
        elif k in ('machine', 'models', 'review', 'preflight', 'claims'):
            if not isinstance(v, dict):
                bad = True
            elif k == 'machine':
                for kk, vv in v.items():
                    if kk not in DEFAULTS['machine']:
                        out.append(f'unknown key "machine.{kk}"')
                    elif not (_is_num(vv) or (kk == 'max_load' and vv is None)) or (_is_num(vv) and vv < 0
                                                                                    and kk != 'max_load'):
                        out.append(f'machine.{kk}: {json.dumps(vv)} is not a number')
            elif k == 'claims':
                for kk, vv in v.items():
                    if kk not in DEFAULTS['claims']:
                        out.append(f'unknown key "claims.{kk}"')
                    elif kk == 'bash_warn' and not isinstance(vv, bool):
                        out.append('claims.bash_warn: true or false')
                    elif kk == 'file' and not (vv is None or isinstance(vv, str)):
                        out.append('claims.file: a path from the repo root')
        elif k in LEGACY_KEYS:
            bad = not _is_num(v)
        if bad:
            out.append(f'{k}: {json.dumps(v)} is not a valid value')
    return out


def effective(cfg):
    """The config with every default filled in (one level deep for the grouped keys); auto_scope keeps only the
    kinds that may be in auto, whatever was written."""
    eff = {}
    for k, d in DEFAULTS.items():
        v = cfg.get(k, d)
        if isinstance(d, dict) and isinstance(v, dict):
            v = {**d, **v}
        eff[k] = v
    if 'machine' not in cfg or not isinstance(cfg.get('machine'), dict):
        eff['machine'] = dict(DEFAULTS['machine'])
    m = eff['machine']
    for old, new in zip(LEGACY_KEYS, ('max_jobs', 'max_load', 'min_free_gb')):
        if old in cfg and new not in (cfg.get('machine') or {}):
            m[new] = cfg[old]
    scope = eff['auto_scope'] if _str_list(eff['auto_scope']) else DEFAULTS['auto_scope']
    eff['auto_scope'] = [x for x in scope if x in AUTO_KINDS]
    return eff


def launcher_in_effect(eff):
    """auto: orca when it is installed, else the plain CLI (to be tested), else manual."""
    import shutil
    want = eff.get('launcher') or 'auto'
    if want != 'auto':
        return want
    if shutil.which('orca'):
        return 'orca'
    if shutil.which('claude'):
        return 'claude-cli (to be tested)'
    return 'manual'


def config_set(cfg_file, key, raw):
    """(new config, old value, new value) for `config set key raw`; raises ValueError with the reason."""
    with open(cfg_file, encoding='utf-8') as f:
        cfg = json.load(f)
    before = set(config_problems(cfg))
    try:
        val = json.loads(raw)
    except ValueError:
        val = raw  # a bare word: config set launcher orca
    parts = key.split('.')
    if parts[0] not in DEFAULTS or len(parts) > 2:
        raise ValueError(f'unknown key "{key}"')
    old = effective(cfg)[parts[0]]
    if len(parts) == 2:
        if not isinstance(DEFAULTS[parts[0]], dict):
            raise ValueError(f'"{parts[0]}" has no parts')
        old = (old or {}).get(parts[1]) if isinstance(old, dict) else None
        group = cfg.get(parts[0]) if isinstance(cfg.get(parts[0]), dict) else {}
        cfg[parts[0]] = {**group, parts[1]: val}
    else:
        cfg[key] = val
    if key == 'auto_scope' and _str_list(val):
        never = [x for x in val if x in NEVER_AUTO]
        if never:
            raise ValueError(f'never in auto, it stays the user\'s: {", ".join(never)}')
    new = [p for p in config_problems(cfg) if p not in before]  # only what this change breaks
    if new:
        raise ValueError('; '.join(new))
    return cfg, old, val


NOTIFY_STATES = ['READY-TO-COMMIT', 'READY-TO-PUSH', 'BLOCKED', 'DONE', 'PLANNING', 'UNDELIVERED']
LOG_LINE = re.compile(r'^-\s.*?\s([\w.-]+):\s+(UNDELIVERED\s+)?([A-Z][A-Z-]+)\b\s*(.*)$')


def notify_new_lines(cfg, board):
    states = cfg.get('notify')
    if states is None:
        states = NOTIFY_STATES
    if states is False or not shutil_which('notify-send'):
        return
    log = os.path.join(board, 'log.md')
    if not os.path.isfile(log):
        return
    with open(os.path.join(board, '.notify-offset'), 'a+', encoding='utf-8') as st:
        fcntl.flock(st, fcntl.LOCK_EX)  # one session reads and advances the offset at a time
        st.seek(0)
        raw = st.read().strip()
        size = os.path.getsize(log)
        offset = int(raw) if raw.isdigit() else size  # first run: start at the end, never replay history
        if offset > size:
            offset = 0  # the log was rewritten or truncated
        if offset < size:
            with open(log, 'rb') as f:
                f.seek(offset)
                chunk = f.read()
            end = chunk.rfind(b'\n') + 1  # only whole lines; a half-written one waits for the next call
            for line in chunk[:end].decode('utf-8', 'replace').splitlines():
                m = LOG_LINE.match(line.strip())
                if not m or m.group(1) == 'lead':
                    continue
                who, undelivered, state, rest = m.group(1), bool(m.group(2)), m.group(3), m.group(4)
                if not undelivered and state not in states:
                    continue
                if undelivered and 'UNDELIVERED' not in states:
                    continue
                title = f'mjr: {who} {state}' + (' (lead offline: open the lead)' if undelivered else '')
                try:
                    subprocess.run(['notify-send', '-a', 'mjr', '-u', 'critical' if undelivered or state == 'BLOCKED'
                                    else 'normal', title, rest[:200]], stdin=subprocess.DEVNULL,
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=3)
                except Exception:
                    pass
            offset += end
        st.seek(0)
        st.truncate()
        st.write(str(offset))


def shutil_which(cmd):
    import shutil
    return shutil.which(cmd)


MOVED = {'heavy': ('mjr-machine', 'mjr_machine.py', 'heavy'), 'wait-heavy': ('mjr-machine', 'mjr_machine.py', 'wait-heavy'),
         'claims': ('mjr-claims', 'mjr_claims.py', 'claims'), 'claims-snapshot': ('mjr-claims', 'mjr_claims.py', 'snapshot'),
         'claims-check': ('mjr-claims', 'mjr_claims.py', 'check')}


def forward(mode):
    """heavy/wait-heavy moved to mjr-machine, claims/claims-snapshot/claims-check to mjr-claims: run the new hook
    with the same input, arguments and exit code, so projects whose settings still call this script keep their
    guards."""
    skill, script, new_mode = MOVED[mode]
    here = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    real = os.path.dirname(os.path.dirname(os.path.dirname(os.path.realpath(__file__))))
    target = next((t for t in (os.path.join(d, skill, 'hooks', script) for d in (here, real)) if os.path.isfile(t)),
                  None)
    if not target:
        sys.stderr.write(f'[mjr] {skill} is not installed: its guard is off.\n')
        return 0
    stdin = None if mode == 'wait-heavy' else sys.stdin.buffer.read()
    r = subprocess.run([sys.executable, '-I', '-B', target, new_mode] + sys.argv[2:], input=stdin,
                       stdin=None if stdin is not None else subprocess.DEVNULL)
    return r.returncode


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else ''
    if mode in MOVED:
        sys.exit(forward(mode))
    data = {}
    if mode not in ('mode', 'config'):
        try:
            data = json.load(sys.stdin)
        except Exception:
            data = {}
    root = git_root(data.get('cwd') or os.getcwd())
    cfg = load_cfg(root)
    if not cfg or not cfg.get('board'):
        return
    board = os.path.join(root, cfg['board'])
    if not os.path.isdir(board):
        return
    name, row = current_worker(board, root)

    if mode == 'config':
        if len(sys.argv) < 3:
            print(json.dumps(effective(cfg), indent=2))
            probs = config_problems(cfg)
            if probs:
                print('problems in ' + os.path.relpath(cfg_path(root), root) + ':\n  ' + '\n  '.join(probs))
            print(f'launcher in effect: {launcher_in_effect(effective(cfg))}')
            return
        if sys.argv[2] != 'set' or len(sys.argv) < 5:
            sys.stderr.write('[mjr config] use: config | config set <key> <json value> [who]\n')
            sys.exit(2)
        if not is_lead(cfg, root):
            sys.stderr.write('[mjr config] only the lead\'s checkout may change the board config.\n')
            sys.exit(2)
        key, raw, who = sys.argv[3], sys.argv[4], ' '.join(sys.argv[5:]) or 'the user'
        try:
            new_cfg, old, val = config_set(cfg_path(root), key, raw)
        except (ValueError, OSError) as e:
            sys.stderr.write(f'[mjr config] not changed: {e}\n')
            sys.exit(2)
        p = cfg_path(root)
        with open(p + '.tmp', 'w', encoding='utf-8') as f:
            json.dump(new_cfg, f, indent=2)
            f.write('\n')
        os.replace(p + '.tmp', p)
        stamp = time.strftime('%Y-%m-%d %H:%M')
        with open(os.path.join(board, 'log.md'), 'a', encoding='utf-8') as f:
            f.write(f'- {stamp} lead: CONFIG {key} {json.dumps(old)} → {json.dumps(val)} ({who})\n')
        print(f'{key}: {json.dumps(old)} → {json.dumps(val)}')
        return

    if mode == 'mode':
        current = approval_mode(board)
        if len(sys.argv) < 3:
            print(f'{current}\n' + mode_line(current, first_line(os.path.join(board, 'lead.md')), effective(cfg)['auto_scope']))
            return
        want = MODE_ALIASES.get(sys.argv[2].lower(), sys.argv[2].lower())
        if want not in MODES:
            sys.stderr.write(f'[mjr mode] unknown mode "{sys.argv[2]}"; use one of: {", ".join(MODES)}\n')
            sys.exit(2)
        if not is_lead(cfg, root):
            sys.stderr.write('[mjr mode] only the lead\'s checkout may change the approval mode.\n')
            sys.exit(2)
        who = ' '.join(sys.argv[3:]) or 'the user'
        stamp = time.strftime('%Y-%m-%d %H:%M')
        with open(os.path.join(board, 'mode.md'), 'w', encoding='utf-8') as f:
            f.write(f'{want}\n\nSet {stamp} by {who} (was {current}). Change it only with '
                    f'`mjr_hooks.py mode ask|auto <who>` from the lead\'s checkout, on the user\'s word.\n')
        with open(os.path.join(board, 'log.md'), 'a', encoding='utf-8') as f:
            f.write(f'- {stamp} lead: MODE {current} → {want} ({who})\n')
        print(f'{want} (was {current})\n' + mode_line(want, first_line(os.path.join(board, 'lead.md')), effective(cfg)['auto_scope']))
        return

    if mode == 'session-start':
        out = []
        source = data.get('source') or 'startup'
        lead_file = os.path.join(board, 'lead.md')
        lead_name = first_line(lead_file)
        if name:
            out.append(f'[mjr board] You are worker "{name}". Your row: | ' + ' | '.join(row) + ' |')
            brief = os.path.join(board, 'briefs', f'{name}.md')
            if os.path.isfile(brief):
                out.append(f'Your brief: {os.path.relpath(brief, root)} (read it before working).')
            inbox = os.path.join(board, 'inbox', f'{name}.md')
            if os.path.isfile(inbox) and os.path.getsize(inbox) > 0:
                with open(inbox, encoding='utf-8') as f:
                    out.append('Inbox (messages from the lead you may have missed):\n' + f.read().strip()[-2000:])
            out.append(f'The lead: send to "{lead_name}" (from lead.md; read it again before each send).'
                       if lead_name else 'The lead: lead.md is empty; find the lead with ListAgents.')
            out.append(f'Report = write status/{name}.md and a log line first, then SendMessage (mjr-worker).')
        elif is_lead(cfg, root):
            out.append(f'[mjr board] You are the LEAD ({source}). Before anything else:\n'
                       '  1. ListAgents; write your own session name as the first line of lead.md if it changed\n'
                       '     (an unnamed session: ask the user to /rename it once, see mjr-coordinate).\n'
                       '  2. Read every worker\'s status file (below) and the log since your last lead line; check and\n'
                       '     report anything READY/BLOCKED/UNDELIVERED to the user.\n'
                       '  3. If your name changed, tell each live worker your name (a status message, no instruction).')
            if lead_name:
                out.append(f'lead.md says: "{lead_name}"')
            rows = [c for c in table(os.path.join(board, 'board.md')) if len(c) >= 2 and c[0]]
            lines = []
            for c in rows:
                st = os.path.join(board, 'status', f'{c[0]}.md')
                if os.path.isfile(st):
                    age = int((time.time() - os.path.getmtime(st)) / 60)
                    lines.append(f'  {c[0]}: {first_line(st, 200)}  ({age} min ago)')
            if lines:
                out.append('Worker status files:\n' + '\n'.join(lines))
            eff = effective(cfg)
            states = [worker_state(board, c[0]) for c in worker_rows(board)]
            active = sum(1 for st in states if st not in ('STOPPED', 'DONE'))
            stopped = sum(1 for st in states if st == 'STOPPED')
            out.append(f'Workers on the board: {active} active of {eff["max_workers"]} ({stopped} stopped); '
                       f'launcher: {launcher_in_effect(eff)} (`mjr_hooks.py config` shows every setting).')
        else:
            out.append('[mjr board] This checkout is not a registered worker and not the lead\'s checkout.')
        out.append(mode_line(approval_mode(board), lead_name, effective(cfg)['auto_scope']))
        log = os.path.join(board, 'log.md')
        if os.path.isfile(log):
            with open(log, encoding='utf-8') as f:
                lines = [l.rstrip() for l in f if l.strip().startswith('-')]
            if lines:
                out.append('Last log lines:\n' + '\n'.join(lines[-5:]))
        print('\n'.join(out))
        return

    if mode == 'notify':
        notify_new_lines(cfg, board)
        return


if __name__ == '__main__':
    try:
        main()
    except SystemExit:
        raise
    except Exception:
        pass

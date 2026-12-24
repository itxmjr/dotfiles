#!/usr/bin/env python3
"""mjr-chief: one chief session over every project's lead. No dependencies besides mjr-coordinate's hooks.

Config ~/.mjr/chief.json (MJR_CHIEF_CONFIG overrides, tests only):
  {"board": "<abs dir of the chief board>", "home": "<abs dir the chief session runs in>",
   "user_name": "<how approvals name the user; default: the user>"}
The board (a private git repo):
  chief.md              first line: the chief session's name
  projects.md, goals.md human tables (goals: | # | track | next step | who | date |)
  leads.md              | project | path | lead session | since |   (written by enroll / leave)
  inbox/<project>.md    chief -> lead, newest section on top: "## #<n> <date> <title>", then an
                        "approved: ..." or "info: ..." line, then the body
  status/<project>.md   lead -> chief, overwritten; first line "<STATE> <date time>"
  campaigns/<id>.md     | repo | lead | state | PR | date |
  log.md                append-only "- <date time> <who>: <event>"; "<p>-lead: PICKED-UP #<n>" marks an
                        inbox item as read
A project's key {"name", "path", "private_words", "created", "excluded"} lives in its untracked .mjr/chief.json.

Hooks (a hook never fails a session because of its own error):
  chief-start   SessionStart in the chief's home: statuses, unpicked inbox items, goals due, open campaign rows
  lead-start    SessionStart in an enrolled project: its unpicked inbox items and the chief's name (lead only)
Commands: enroll, leave, send, ack, status, report, check (see SKILL.md).
"""
import argparse
import contextlib
import datetime
import fcntl
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.realpath(__file__))
COORD = os.environ.get('MJR_COORD_HOOKS') or os.path.join(os.path.dirname(os.path.dirname(HERE)),
                                                          'mjr-coordinate', 'hooks')
CONFIG = os.path.expanduser(os.environ.get('MJR_CHIEF_CONFIG') or '~/.mjr/chief.json')
KEY_FILE = '.mjr/chief.json'
SETTINGS = '.claude/settings.local.json'
MARK = 'mjr-chief/hooks/mjr_chief.py'
HOOK_CMD = 'python3 -I "$HOME/.claude/skills/mjr-chief/hooks/mjr_chief.py" '
STATES = ('PLANNING', 'WORKING', 'READY', 'BLOCKED', 'DONE', 'IDLE')
NAME = re.compile(r'^[a-z0-9][a-z0-9-]{0,39}$')
SECRET = re.compile(r'github_pat_[A-Za-z0-9_]{20,}|gh[pousr]_[A-Za-z0-9]{30,}|AIza[0-9A-Za-z_-]{30,}'
                    r'|sk-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----')
EMAIL = re.compile(r'[\w.+-]+@[\w-]+\.[\w.-]+')
IPV4 = re.compile(r'\b(?:\d{1,3}\.){3}\d{1,3}\b')
# No "/" in the class: paths are allowed on the board, and a long path with a digit is not a key.
BLOB = re.compile(r'(?=[A-Za-z0-9+=_-]*\d)(?=[A-Za-z0-9+=_-]*[A-Za-z])[A-Za-z0-9+=_-]{32,}')
SECTION = re.compile(r'^## #(\d+) ')
PICKED = re.compile(r'^- \S+ \S+ ([a-z0-9-]+)-lead: PICKED-UP #(\d+)\b')
DUE_DAYS = 3

sys.dont_write_bytecode = True
sys.path.insert(0, COORD)
try:
    import mjr_hooks as mh  # git_root, load_cfg, is_lead, first_line, table
except Exception:
    mh = None


class Refused(Exception):
    pass


# ---------- small helpers ----------

def now(fmt='%Y-%m-%d %H:%M'):
    return datetime.datetime.now().strftime(fmt)


def read_json(path):
    with open(path, encoding='utf-8') as f:
        return json.load(f)


def write_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + '.tmp'
    with open(tmp, 'w', encoding='utf-8') as f:
        json.dump(data, f, indent=2)
        f.write('\n')
    os.replace(tmp, path)


def git(root, *args):
    try:
        return subprocess.run(['git', '-C', root, *args], capture_output=True, text=True, timeout=5)
    except Exception:
        return None


def config():
    try:
        cfg = read_json(CONFIG)
    except Exception:
        return None
    if not isinstance(cfg, dict) or not cfg.get('board') or not os.path.isdir(cfg['board']):
        return None
    return cfg


def user_name():
    """How approvals and messages name the user: the chief config's "user_name", else "the user"."""
    name = (config() or {}).get('user_name')
    return name.strip() if isinstance(name, str) and name.strip() else 'the user'


def board(*parts):
    cfg = config()
    if not cfg:
        raise Refused(f'no chief board: write {CONFIG} as {{"board": "<dir>", "home": "<dir>"}} first.')
    return os.path.join(cfg['board'], *parts)


@contextlib.contextmanager
def locked():
    with open(board('.lock'), 'a') as lk:
        fcntl.flock(lk, fcntl.LOCK_EX)
        yield


def log(who, event):
    with open(board('log.md'), 'a', encoding='utf-8') as f:
        f.write(f'- {now()} {who}: {event}\n')


def chief_name():
    return mh.first_line(board('chief.md')) or 'chief'


def problems(text, words=()):
    """Why this text may not go on the chief board (empty list = fine). Paths are allowed: the board is private."""
    out = []
    if EMAIL.search(text):
        out.append('contains an email address')
    if IPV4.search(text):
        out.append('contains an IP address')
    if SECRET.search(text):
        out.append('contains a secret-looking token')
    elif BLOB.search(text):
        out.append('contains a long key-like string')
    if any(w and w.lower() in text.lower() for w in words):
        out.append('contains a private word of this project')
    return out


def must_pass(text, what, words=()):
    p = problems(text, words)
    if p:
        raise Refused(f'{what} refused: it ' + '; it '.join(p) + '.')


def one_line(text, what):
    if not text.strip() or '\n' in text or '|' in text:
        raise Refused(f'{what}: one non-empty line without "|".')


# ---------- leads.md ----------

def leads():
    out = {}
    for c in mh.table(board('leads.md')):
        if len(c) >= 4 and c[0] and c[0] != 'project':
            out[c[0]] = {'path': c[1], 'lead': c[2], 'since': c[3]}
    return out


def write_leads(rows):
    lines = ['# Enrolled projects (written by mjr-chief enroll / leave)', '',
             '| project | path | lead session | since |', '|---|---|---|---|']
    lines += [f"| {n} | {r['path']} | {r['lead']} | {r['since']} |" for n, r in sorted(rows.items())]
    with open(board('leads.md'), 'w', encoding='utf-8') as f:
        f.write('\n'.join(lines) + '\n')


# ---------- inbox ----------

def sections(project):
    """[(n, text)] of inbox/<project>.md, in file order (newest first)."""
    p = board('inbox', f'{project}.md')
    if not os.path.isfile(p):
        return []
    out, cur, buf = [], None, []
    with open(p, encoding='utf-8') as f:
        for line in f:
            m = SECTION.match(line)
            if m:
                if cur is not None:
                    out.append((cur, ''.join(buf).rstrip()))
                cur, buf = int(m.group(1)), [line]
            elif cur is not None:
                buf.append(line)
    if cur is not None:
        out.append((cur, ''.join(buf).rstrip()))
    return out


def picked(project):
    done = set()
    try:
        with open(board('log.md'), encoding='utf-8') as f:
            for line in f:
                m = PICKED.match(line)
                if m and m.group(1) == project:
                    done.add(int(m.group(2)))
    except Exception:
        pass
    return done


def unpicked(project):
    done = picked(project)
    return [(n, t) for n, t in sections(project) if n not in done]


# ---------- project side ----------

def find_key(root):
    try:
        key = read_json(os.path.join(root, KEY_FILE))
        return key if isinstance(key, dict) and key.get('name') else None
    except Exception:
        return None


def is_project_lead(root, key):
    """The enrolled checkout only (never a worktree); with a board, only its lead checkout."""
    if os.path.realpath(key.get('path') or '') != os.path.realpath(root):
        return False
    cfg = mh.load_cfg(root) or {}
    if cfg.get('board') and os.path.isdir(os.path.join(root, cfg['board'])):
        return mh.is_lead(cfg, root)
    return True


def exclude(root, rel):
    r = git(root, 'check-ignore', '-q', '--no-index', rel)
    if r is not None and r.returncode == 0:
        return False
    r = git(root, 'rev-parse', '--git-path', 'info/exclude')
    if r is None or r.returncode != 0:
        return False
    path = os.path.join(root, r.stdout.strip())
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'a+', encoding='utf-8') as f:
        f.seek(0)
        text = f.read()
        if rel in text.splitlines():
            return False
        if text and not text.endswith('\n'):
            f.write('\n')
        f.write(rel + '\n')
    return True


def unexclude(root, rels):
    r = git(root, 'rev-parse', '--git-path', 'info/exclude')
    if r is None or r.returncode != 0:
        return
    path = os.path.join(root, r.stdout.strip())
    try:
        with open(path, encoding='utf-8') as f:
            lines = f.read().splitlines()
        with open(path, 'w', encoding='utf-8') as f:
            f.write(''.join(l + '\n' for l in lines if l not in rels))
    except Exception:
        pass


def set_hook(settings_path, arg, on):
    """Add (on) or remove our SessionStart hook; other hooks are kept. Returns the remaining settings dict."""
    data = read_json(settings_path) if os.path.isfile(settings_path) else {}
    hooks = data.setdefault('hooks', {})
    groups = []
    for g in hooks.get('SessionStart', []):
        kept = [h for h in g.get('hooks', []) if MARK not in (h.get('command') or '')]
        if kept:
            groups.append(dict(g, hooks=kept))
    if on:
        groups.append({'hooks': [{'type': 'command', 'command': HOOK_CMD + arg}]})
    if groups:
        hooks['SessionStart'] = groups
    else:
        hooks.pop('SessionStart', None)
    if not hooks:
        data.pop('hooks')
    write_json(settings_path, data)
    return data


# ---------- hooks ----------

def lead_start(data):
    root = mh.git_root(data.get('cwd') or os.getcwd())
    key = find_key(root)
    if not key or not is_project_lead(root, key) or not config():
        return
    me = key['name']
    items = unpicked(me)
    out = [f'[mjr chief] This project is enrolled as "{me}"; the chief session is "{chief_name()}" '
           f'(SendMessage). Report each state change with: python3 -I "{os.path.realpath(__file__)}" status ...']
    if items:
        who = user_name()
        yes = "the user's yes" if who == 'the user' else f"{who}'s yes"
        out.append(f'[mjr chief] {len(items)} inbox item(s) from chief not picked up yet (newest first). An '
                   f'"approved:" item is a task {who} approved: plan it without asking again; every commit, push '
                   f'and merge still needs {yes} in this session. An "info:" item is information only.')
        out += [text for _, text in items]
        out.append(f'After reading each: python3 -I "{os.path.realpath(__file__)}" ack <n>')
    print('\n\n'.join(out))


def report_lines(today=None):
    today = today or datetime.date.today()
    rows = leads()
    out = [f'[mjr chief] chief board {board()}; chief name in chief.md: "{chief_name()}" (compare with ListAgents).']
    names = set(rows)
    if os.path.isdir(board('status')):
        names |= {f[:-3] for f in os.listdir(board('status')) if f.endswith('.md')}
    if names:
        out.append('Projects (state | inbox not picked up | lead):')
        for n in sorted(names):
            st = mh.first_line(board('status', f'{n}.md')) or 'no status yet'
            lead = rows.get(n, {}).get('lead', 'not enrolled')
            out.append(f'  {n:<16} {st} | {len(unpicked(n))} | {lead}')
    due = []
    for c in mh.table(board('goals.md')):
        if len(c) >= 5 and re.fullmatch(r'\d{4}-\d{2}-\d{2}', c[-1]):
            d = datetime.date.fromisoformat(c[-1])
            if (d - today).days <= DUE_DAYS:
                due.append(f'  {c[-1]} {"OVERDUE " if d < today else ""}#{c[0]} {c[1]}: {c[2]} ({c[3]})')
    if due:
        out.append(f'Goals due within {DUE_DAYS} days:')
        out += sorted(due)
    camp = []
    if os.path.isdir(board('campaigns')):
        for fn in sorted(os.listdir(board('campaigns'))):
            if fn.endswith('.md'):
                for c in mh.table(board('campaigns', fn)):
                    if len(c) >= 3 and c[0] != 'repo' and c[2].upper() != 'DONE':
                        camp.append(f'  {fn[:-3]}: {c[0]} ({c[1]}) {c[2]}')
    if camp:
        out.append('Open campaign rows:')
        out += camp
    return out


def chief_start(data):
    cfg = config()
    if not cfg:
        return
    cwd = os.path.realpath(data.get('cwd') or os.getcwd())
    if cwd not in (os.path.realpath(cfg.get('home') or cfg['board']), os.path.realpath(cfg['board'])):
        return
    print('\n'.join(report_lines()))


# ---------- commands ----------

def csv(s):
    return [x.strip() for x in (s or '').split(',') if x.strip()]


def cmd_enroll(a, root):
    if not NAME.match(a.name):
        raise Refused('name: lowercase letters, digits and "-", at most 40 characters.')
    one_line(a.lead, 'lead')
    if not os.path.exists(os.path.join(root, '.git')):
        raise Refused('run enroll in the root of the project\'s main checkout (a git repo).')
    if not is_project_lead(root, {'path': root}):
        raise Refused('this is not the lead\'s checkout of the project; enroll from the lead\'s session.')
    old = find_key(root)
    if old and old['name'] != a.name:
        raise Refused(f'this project is already enrolled as "{old["name"]}"; leave first.')
    with locked():
        rows = leads()
        if a.name in rows and os.path.realpath(rows[a.name]['path']) != os.path.realpath(root):
            raise Refused(f'"{a.name}" is enrolled from another path ({rows[a.name]["path"]}).')
        since = rows.get(a.name, {}).get('since') or now('%Y-%m-%d')
        rows[a.name] = {'path': os.path.realpath(root), 'lead': a.lead, 'since': since}
        write_leads(rows)
        os.makedirs(board('inbox'), exist_ok=True)
        os.makedirs(board('status'), exist_ok=True)
        log(f'{a.name}-lead', f'ENROLLED {a.name} (lead {a.lead})')
    created = list((old or {}).get('created', []))
    excluded = list((old or {}).get('excluded', []))
    sp = os.path.join(root, SETTINGS)
    if not os.path.isfile(sp) and SETTINGS not in created:
        created.append(SETTINGS)
    for rel in (KEY_FILE, SETTINGS):
        if rel not in excluded and exclude(root, rel):
            excluded.append(rel)
    write_json(os.path.join(root, KEY_FILE), {'name': a.name, 'path': os.path.realpath(root),
                                              'private_words': csv(a.private_words), 'created': created,
                                              'excluded': excluded})
    set_hook(sp, 'lead-start', True)
    print(f'[mjr chief] enrolled "{a.name}" (lead {a.lead}); key {KEY_FILE}; hook in {SETTINGS}; '
          f'board {board()}')


def cmd_leave(a, root):
    key = find_key(root)
    if not key:
        raise Refused('this project is not enrolled.')
    me = key['name']
    with locked():
        rows = leads()
        rows.pop(me, None)
        write_leads(rows)
        log(f'{me}-lead', f'LEFT {me}; its inbox and status files stay')
    sp = os.path.join(root, SETTINGS)
    if os.path.isfile(sp):
        rest = set_hook(sp, 'lead-start', False)
        if SETTINGS in key.get('created', []) and not rest:
            os.remove(sp)
    os.remove(os.path.join(root, KEY_FILE))
    unexclude(root, [r for r in key.get('excluded', []) if not os.path.exists(os.path.join(root, r))])
    print(f'[mjr chief] "{me}" left: hook and key removed; inbox/{me}.md and status/{me}.md stay on the board.')


def cmd_send(a, root):
    if not NAME.match(a.to):
        raise Refused('--to: a project name.')
    one_line(a.title, 'title')
    if bool(a.approved) == bool(a.info):
        raise Refused(f'give exactly one of --approved "{user_name()}, <date>, proposals/<n>.md" or --info.')
    if a.approved:
        one_line(a.approved, 'approved')
    body = sys.stdin.read().strip()
    if not body:
        raise Refused('the body (stdin) is empty.')
    for text, what in ((a.title, 'title'), (a.approved or '', 'approved'), (body, 'body')):
        must_pass(text, what)
    with locked():
        p = board('inbox', f'{a.to}.md')
        os.makedirs(os.path.dirname(p), exist_ok=True)
        old = ''
        if os.path.isfile(p):
            with open(p, encoding='utf-8') as f:
                old = f.read()
        n = max([0] + [s[0] for s in sections(a.to)]) + 1
        head = f'# Inbox for {a.to} (from chief, newest on top)\n\n'
        rest = old[len(head):] if old.startswith(head) else old
        tag = f'approved: {a.approved}' if a.approved else 'info: information only, not a task'
        sec = f'## #{n} {now("%Y-%m-%d")} {a.title}\n{tag}\n\n{body}\n\n'
        with open(p, 'w', encoding='utf-8') as f:
            f.write(head + sec + rest)
        log('chief', f'INBOX {a.to} #{n} {a.title}')
    lead = leads().get(a.to, {}).get('lead')
    print(f'[mjr chief] inbox/{a.to}.md #{n} written.' +
          (f' Tell the lead: SendMessage to "{lead}": "[chief] inbox #{n} for {a.to}: {a.title} '
           f'(read inbox/{a.to}.md on the chief board)".' if lead else ' Project not enrolled: no lead to tell.'))


def my_key(root):
    key = find_key(root)
    if not key:
        raise Refused('this project is not enrolled (mjr-chief enroll).')
    return key


def cmd_ack(a, root):
    me = my_key(root)['name']
    if a.n not in [s[0] for s in sections(me)]:
        raise Refused(f'no inbox item #{a.n} for {me}.')
    with locked():
        if a.n not in picked(me):
            log(f'{me}-lead', f'PICKED-UP #{a.n}')
    print(f'[mjr chief] {me}: inbox #{a.n} picked up.')


def cmd_status(a, root):
    key = my_key(root)
    me = key['name']
    words = key.get('private_words') or []
    fields = (('done', a.done), ('next', a.next), ('need', a.need))
    for what, text in fields:
        one_line(text, what)
        must_pass(text, what, words)
    with locked():
        os.makedirs(board('status'), exist_ok=True)
        with open(board('status', f'{me}.md'), 'w', encoding='utf-8') as f:
            f.write(f'{a.state} {now()}\n' + ''.join(f'{k}: {v}\n' for k, v in fields))
        log(f'{me}-lead', f'{a.state} {a.done}')
    print(f'[mjr chief] status/{me}.md written. Tell chief: SendMessage to "{chief_name()}": '
          f'"[{me}-lead] {a.state} | done: {a.done} | next: {a.next} | need: {a.need}"')


def cmd_report(a, root):
    print('\n'.join(report_lines()))


def cmd_check(a, root):
    key = find_key(root) or {}
    p = problems(a.text, key.get('private_words') or [])
    print('ok' if not p else 'refused: it ' + '; it '.join(p))
    if p:
        sys.exit(1)


def main():
    if len(sys.argv) > 1 and sys.argv[1] in ('chief-start', 'lead-start'):
        try:
            data = json.load(sys.stdin)
        except Exception:
            data = {}
        if mh is None:
            print(f'[mjr chief] warning: cannot load mjr_hooks.py from {COORD}; chief hook is off.')
            return
        try:
            (chief_start if sys.argv[1] == 'chief-start' else lead_start)(data if isinstance(data, dict) else {})
        except Exception:
            pass
        return

    ap = argparse.ArgumentParser(prog='mjr_chief.py')
    sub = ap.add_subparsers(dest='cmd', required=True)
    e = sub.add_parser('enroll')
    e.add_argument('--name', required=True)
    e.add_argument('--lead', required=True)
    e.add_argument('--private-words', default='')
    sub.add_parser('leave')
    s = sub.add_parser('send')
    s.add_argument('--to', required=True)
    s.add_argument('--title', required=True)
    s.add_argument('--approved', default='')
    s.add_argument('--info', action='store_true')
    k = sub.add_parser('ack')
    k.add_argument('n', type=int)
    t = sub.add_parser('status')
    t.add_argument('--state', required=True, choices=STATES)
    t.add_argument('--done', required=True)
    t.add_argument('--next', required=True)
    t.add_argument('--need', default='nothing')
    sub.add_parser('report')
    c = sub.add_parser('check')
    c.add_argument('text')
    a = ap.parse_args()
    if mh is None:
        print(f'[mjr chief] cannot load mjr_hooks.py from {COORD}; is mjr-coordinate installed?', file=sys.stderr)
        sys.exit(1)
    root = mh.git_root(os.getcwd())
    try:
        {'enroll': cmd_enroll, 'leave': cmd_leave, 'send': cmd_send, 'ack': cmd_ack, 'status': cmd_status,
         'report': cmd_report, 'check': cmd_check}[a.cmd](a, root)
    except Refused as err:
        print(f'[mjr chief] {err}', file=sys.stderr)
        sys.exit(1)


if __name__ == '__main__':
    main()

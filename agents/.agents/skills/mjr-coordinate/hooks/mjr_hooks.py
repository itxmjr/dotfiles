#!/usr/bin/env python3
"""Board hooks for mjr-coordinate / mjr-worker. No dependencies.

  session-start  worker: its board row, brief, inbox, the lead's name and the last log lines.
                 lead: a checklist for after a start, resume or compaction, and every worker's status line.
                 (SessionStart)
  claims         block Edit/Write on a file another worker has claimed (PreToolUse)
  heavy          block a heavy job (preflight, DB tests) while another one runs (PreToolUse on Bash)
  wait-heavy     run by hand, not as a hook: wait until no heavy job runs, then exit 0
                 (`python3 -I .../mjr_hooks.py wait-heavy [max_seconds] && ./scripts/preflight.sh`).
                 It never counts itself or the shell that started it.

Config, first found: <worktree>/.claude/mjr.json, then <worktree>/.mjr/config.json:
  {"board": "<dir with board.md, claims.md, log.md, inbox/, status/>", "heavy": ["preflight.sh", "test-db.sh"],
   "lead": "<optional: absolute path of the lead's checkout; default: the main worktree>"}
No config: every hook does nothing. A hook never fails a tool call because of its own error.
"""
import fnmatch
import json
import os
import random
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


def load_cfg(root):
    for rel in ('.claude/mjr.json', '.mjr/config.json'):
        p = os.path.join(root, rel)
        if os.path.isfile(p):
            try:
                with open(p, encoding='utf-8') as f:
                    return json.load(f)
            except Exception:
                return None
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


def block(msg):
    sys.stderr.write(msg + '\n')
    sys.exit(2)


def is_lead(cfg, root):
    """The lead's checkout: the config's "lead" path, else the main worktree (not a linked one)."""
    if cfg.get('lead'):
        return os.path.realpath(os.path.expanduser(cfg['lead'])) == os.path.realpath(root)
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


def ancestors():
    """This process and every parent up to init, so wait-heavy never counts the shell that started it."""
    pids, pid = set(), os.getpid()
    while pid and pid not in pids:
        pids.add(pid)
        try:
            with open(f'/proc/{pid}/stat', encoding='utf-8') as f:
                pid = int(f.read().rsplit(')', 1)[1].split()[1])
        except Exception:
            break
    return pids


def heavy_running(cfg, names=None, skip=()):
    """Lines of `ps` for heavy jobs now running (names: which heavy entries to look for)."""
    try:
        ps = subprocess.run(['ps', '-eo', 'pid,args'], capture_output=True, text=True, timeout=5).stdout.splitlines()[1:]
    except Exception:
        return []
    found = []
    for p in names if names is not None else [x for x in cfg.get('heavy', []) if x]:
        rx = re.compile(r'(^|[\s/])' + re.escape(p) + r'(\s|$)')
        for l in ps:
            parts = l.split(None, 1)
            if len(parts) < 2 or not parts[0].isdigit() or int(parts[0]) in skip:
                continue
            if rx.search(parts[1]) and 'pgrep' not in parts[1] and 'mjr_hooks.py' not in parts[1]:
                found.append(l.strip()[:200])
    return found


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else ''
    data = {}
    if mode != 'wait-heavy':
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

    if mode == 'wait-heavy':
        limit = float(sys.argv[2]) if len(sys.argv) > 2 else 7200
        start, skip, quiet = time.time(), ancestors(), 0
        while True:
            running = heavy_running(cfg, skip=skip)
            quiet = 0 if running else quiet + 1
            if quiet >= 2:  # free on two checks in a row, a few seconds apart (two waiters rarely start together)
                print('[mjr wait-heavy] no heavy job running; go.')
                return
            if time.time() - start > limit:
                sys.stderr.write('[mjr wait-heavy] still busy after %ds:\n  %s\n' % (limit, '\n  '.join(running)))
                sys.exit(3)
            time.sleep(random.uniform(2, 5) if not running else 15)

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
                       '  1. ListAgents; write your own session name as the first line of lead.md if it changed.\n'
                       '  2. Arm the board watch (Monitor on log.md, see mjr-coordinate) and re-arm it on every expiry.\n'
                       '  3. Read every worker\'s status file and the log since your last lead line; check and report\n'
                       '     anything READY/BLOCKED/UNDELIVERED to the user.\n'
                       '  4. If your name changed, tell each live worker your name (a status message, no instruction).')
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
        else:
            out.append('[mjr board] This checkout is not a registered worker and not the lead\'s checkout.')
        log = os.path.join(board, 'log.md')
        if os.path.isfile(log):
            with open(log, encoding='utf-8') as f:
                lines = [l.rstrip() for l in f if l.strip().startswith('-')]
            if lines:
                out.append('Last log lines:\n' + '\n'.join(lines[-5:]))
        print('\n'.join(out))
        return

    if mode == 'claims':
        ti = data.get('tool_input') or {}
        path = ti.get('file_path') or ti.get('notebook_path')
        if not path:
            return
        real = os.path.realpath(path)
        rel = os.path.relpath(real, os.path.realpath(root))
        if rel.startswith('..') or real.startswith(os.path.realpath(board) + os.sep):
            return
        rows = [c for c in table(os.path.join(board, 'claims.md')) if len(c) >= 2 and c[0]]
        # A row naming this exact file wins over folder/glob rows, so the lead can lend one file.
        exact = [c[1] for c in rows if rel == c[0].rstrip('/')]
        owners = exact or [c[1] for c in rows
                           if fnmatch.fnmatch(rel, c[0]) or rel.startswith(c[0].rstrip('/') + '/')]
        for owner in owners:
            if owner != name:
                block(f'[mjr claims] {rel} is claimed by worker "{owner}" ({cfg["board"]}/claims.md). '
                      f'Do not edit it from here: tell the lead (SendMessage) what you need changed.')
        return

    if mode == 'heavy':
        cmd = (data.get('tool_input') or {}).get('command') or ''
        wanted = [p for p in cfg.get('heavy', []) if p and p in cmd]
        if not wanted or 'pgrep' in cmd or 'wait-heavy' in cmd:
            return
        running = heavy_running(cfg, names=wanted)
        if running:
            hook = os.path.abspath(__file__)
            block(f'[mjr heavy] already running on this machine (one at a time):\n  ' + running[0] +
                  f'\nQueue behind it instead of a hand-made wait loop:\n'
                  f'  python3 -I "{hook}" wait-heavy && <your command>')
        return


if __name__ == '__main__':
    try:
        main()
    except SystemExit:
        raise
    except Exception:
        pass

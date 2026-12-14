#!/usr/bin/env python3
"""Board hooks for mjr-coordinate / mjr-worker. No dependencies.

  session-start  print this session's board row, its inbox and the last log lines (SessionStart)
  claims         block Edit/Write on a file another worker has claimed (PreToolUse)
  heavy          block a heavy job (preflight, DB tests) while another one runs (PreToolUse on Bash)

Config, first found: <worktree>/.claude/mjr.json, then <worktree>/.mjr/config.json:
  {"board": "<dir with board.md, claims.md, log.md, inbox/>", "heavy": ["preflight.sh", "test-db.sh"]}
No config: every hook does nothing. A hook never fails a tool call because of its own error.
"""
import fnmatch
import json
import os
import re
import subprocess
import sys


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


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else ''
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

    if mode == 'session-start':
        out = []
        if name:
            out.append(f'[mjr board] You are worker "{name}". Your row: | ' + ' | '.join(row) + ' |')
            brief = os.path.join(board, 'briefs', f'{name}.md')
            if os.path.isfile(brief):
                out.append(f'Your brief: {os.path.relpath(brief, root)} (read it before working).')
            inbox = os.path.join(board, 'inbox', f'{name}.md')
            if os.path.isfile(inbox) and os.path.getsize(inbox) > 0:
                with open(inbox, encoding='utf-8') as f:
                    out.append('Inbox (messages from the lead you may have missed):\n' + f.read().strip()[-2000:])
        else:
            out.append('[mjr board] This checkout is not a registered worker (the lead, or an unregistered session).')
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
        if not wanted or 'pgrep' in cmd:
            return
        try:
            ps = subprocess.run(['ps', '-eo', 'pid,args'], capture_output=True, text=True, timeout=5).stdout.splitlines()
        except Exception:
            return
        for p in wanted:
            rx = re.compile(r'(^|[\s/])' + re.escape(p) + r'(\s|$)')
            running = [l.strip() for l in ps if rx.search(l) and 'pgrep' not in l and 'mjr_hooks.py' not in l]
            if running:
                block(f'[mjr heavy] {p} is already running on this machine (one at a time):\n  ' + running[0][:200] +
                      '\nWait for it to finish (a ps-count wait loop), then run yours.')
        return


if __name__ == '__main__':
    try:
        main()
    except SystemExit:
        raise
    except Exception:
        pass

#!/usr/bin/env python3
"""mjr-claims: the file ownership guard. No dependencies; works with a board (parallel sessions) or without one.

  claims    PreToolUse on Edit|Write|MultiEdit|NotebookEdit: block an edit to a path claimed by another worker,
            to a locked path, or to an ambiguous one (two equally specific rows, two owners); and, from any
            checkout but the lead's, an edit to the board's mode.md or to the config file.
  snapshot  PreToolUse on Bash: note every path `git status` lists, with its mtime and size, in the worktree's
            git dir (never in the work tree).
  check     PostToolUse on Bash: compare; warn (a Bash command cannot be undone by a hook, so this is exit 2 with
            the reason, after the fact) when the command changed, created, deleted or restored a path claimed by
            another worker or locked, or changed mode.md / the config from a non-lead checkout; with a board, also
            a CLAIMS-WARN line in its log. ("claims-snapshot" / "claims-check" are the same modes.)

Claims are the rows `| path or glob | owner | since |` of the claims table: <board>/claims.md, or the file the
config names in "claims": {"file": "<path from the repo root>"}. Owner = a worker name from <board>/board.md (the
row whose worktree is this checkout), or "locked": nobody edits it, the lead included. The most specific row wins:
an exact file, then the longest literal part before the first * or ?, then the longest pattern. Patterns are
literal but for * (which crosses /) and ?, so app/[orgId]/ and (group)/ match as written.

Config, first found: <repo>/.claude/mjr.json, then <repo>/.mjr/config.json:
  {"board": ".mjr", "lead": "<optional abs path; default: the main worktree>",
   "claims": {"file": "<optional>", "bash_warn": true}}
"bash_warn": false turns snapshot and check off (they cost two git calls per Bash command).
No config, or no claims table and no board: every mode does nothing. A hook never fails a tool call because of
its own error.
"""
import json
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



def guarded_files(board, root):
    """The lead's files no other checkout may change: the approval mode (with a board) and the config."""
    out = {'mode.md': os.path.realpath(os.path.join(board, 'mode.md'))} if board else {}
    p = cfg_path(root)
    if p:
        out[os.path.basename(p)] = os.path.realpath(p)
    return out


def _sig(path):
    try:
        st = os.stat(path)
        return [st.st_mtime_ns, st.st_size]
    except OSError:
        return None


def changed_paths(root):
    """{repo-relative path: [mtime_ns, size] or None} for every path `git status` lists (changed, staged, untracked,
    deleted), so two snapshots show what a command in between changed. GIT_OPTIONAL_LOCKS=0: never takes the
    index lock, so the hook never collides with the session's own git commands."""
    try:
        r = subprocess.run(['git', '-C', root, 'status', '--porcelain', '-z', '--untracked-files=all'],
                           capture_output=True, text=True, timeout=20, env={**os.environ, 'GIT_OPTIONAL_LOCKS': '0'})
    except Exception:
        return None
    if r.returncode != 0:
        return None
    out, parts, i = {}, r.stdout.split('\0'), 0
    while i < len(parts):
        e = parts[i]
        i += 1
        if len(e) < 4:
            continue
        path = e[3:]
        out[path] = _sig(os.path.join(root, path))
        if e[0] in 'RC' and i < len(parts):  # a rename or copy: the next entry is its old path
            out[parts[i]] = None
            i += 1
    return out


def snapshot_file(root, data):
    try:
        gd = subprocess.run(['git', '-C', root, 'rev-parse', '--absolute-git-dir'], capture_output=True, text=True,
                            timeout=5).stdout.strip()
    except Exception:
        return None
    if not gd:
        return None
    sid = re.sub(r'[^A-Za-z0-9_-]', '', str(data.get('session_id') or 'session'))[:64] or 'session'
    return os.path.join(gd, f'mjr-claims-snapshot-{sid}.json')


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


LOCKED = 'locked'  # a claims row owned by "locked": nobody edits that path, the lead included


def _claim_regex(pat):
    """A claims pattern as a regex: `*` and `?` are wildcards (`*` also crosses `/`, as fnmatch did); everything
    else is literal, so Next.js paths like app/[orgId]/ or (group)/ match as written."""
    return re.compile(''.join('.*' if ch == '*' else '.' if ch == '?' else re.escape(ch) for ch in pat) + r'\Z',
                      re.S)


def claim_owners(rows, rel):
    """The owners of the most specific claims rows that cover rel: one owner normally, several on a tie.

    Specificity: a row naming the file exactly beats everything (that is how the lead lends one file); then the
    longest literal part before the first wildcard (a folder row `dir/`: its whole length), then the longest
    pattern. So a worker's specific row inside another worker's folder wins for that worker, and the reverse.
    """
    best, owners = None, set()
    for c in rows:
        pat, owner = c[0].strip(), c[1].strip()
        p = pat.rstrip('/')
        wild = any(ch in pat for ch in '*?')
        if rel == p:
            rank = (2, len(p), len(p))
        elif not wild and rel.startswith(p + '/'):
            rank = (1, len(p) + 1, len(p) + 1)
        elif wild and _claim_regex(pat).match(rel):
            lit = min(pat.index(ch) for ch in '*?' if ch in pat)
            rank = (1, lit, len(pat))
        else:
            continue
        if best is None or rank > best:
            best, owners = rank, {owner}
        elif rank == best:
            owners.add(owner)
    return owners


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



def claims_table(cfg, root, board):
    """(path of the claims table, its label for messages), or (None, None)."""
    c = cfg.get('claims') if isinstance(cfg.get('claims'), dict) else {}
    if c.get('file'):
        return os.path.join(root, c['file']), c['file']
    if board:
        return os.path.join(board, 'claims.md'), os.path.join(cfg['board'], 'claims.md')
    return None, None


def verdict(owners, name):
    """Why an edit to a path with these owners is not this checkout's, or None."""
    if not owners:
        return None
    if len(owners) > 1:
        return f'claims tie: {", ".join(sorted(owners))}'
    owner = next(iter(owners))
    if owner == LOCKED:
        return 'locked'
    if owner != name:
        return f'claimed by "{owner}"'
    return None


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else ''
    mode = {'claims-snapshot': 'snapshot', 'claims-check': 'check'}.get(mode, mode)
    try:
        data = json.load(sys.stdin)
    except Exception:
        data = {}
    root = git_root(data.get('cwd') or os.getcwd())
    cfg = load_cfg(root)
    if not cfg:
        return
    board = os.path.join(root, cfg['board']) if isinstance(cfg.get('board'), str) else None
    if board and not os.path.isdir(board):
        board = None
    table_file, label = claims_table(cfg, root, board)
    if not table_file:
        return
    name = current_worker(board, root)[0] if board else None
    lead = is_lead(cfg, root)
    ask = 'tell the lead (SendMessage) what you need changed' if board else 'ask the user first'

    if mode == 'claims':
        ti = data.get('tool_input') or {}
        path = ti.get('file_path') or ti.get('notebook_path')
        if not path:
            return
        real = os.path.realpath(path)
        rel = os.path.relpath(real, os.path.realpath(root))
        guarded = guarded_files(board, root)
        if real == guarded.get('mode.md') and not lead:
            block('[mjr claims] the approval mode (mode.md) is the user\'s; only the lead changes it, on the user\'s '
                  'word, with `mjr_hooks.py mode`.')
        if real in guarded.values() and not lead:
            block(f'[mjr claims] the board config ({os.path.basename(real)}) is the lead\'s; only the lead changes '
                  f'it, on the user\'s word. Do not edit it from here: {ask}.')
        if rel.startswith('..') or (board and real.startswith(os.path.realpath(board) + os.sep)):
            return
        rows = [c for c in table(table_file) if len(c) >= 2 and c[0]]
        owners = claim_owners(rows, rel)
        why = verdict(owners, name)
        if not why:
            return
        if why.startswith('claims tie'):
            block(f'[mjr claims] {rel} has equally specific claims by {", ".join(sorted(owners))} ({label}): '
                  f'ambiguous. Do not edit it; ask the lead to fix the claims.')
        if why == 'locked':
            block(f'[mjr claims] {rel} is locked ({label}): nobody edits it. '
                  + ('Ask the lead (or the user) first.' if board else 'Ask the user first.'))
        block(f'[mjr claims] {rel} is claimed by worker "{next(iter(owners))}" ({label}). '
              f'Do not edit it from here: {ask}.')

    if mode in ('snapshot', 'check') and (cfg.get('claims') or {}).get('bash_warn') is False:
        return  # claims.bash_warn: false turns the Bash-change warning off (it costs two git calls per command)

    if mode == 'snapshot':  # PreToolUse Bash: what git sees before the command runs
        snap = snapshot_file(root, data)
        paths = changed_paths(root)
        if not snap or paths is None:
            return
        state = {'paths': paths, 'guarded': {k: _sig(p) for k, p in guarded_files(board, root).items()}}
        with open(snap, 'w', encoding='utf-8') as f:
            json.dump(state, f)
        return

    if mode == 'check':  # PostToolUse Bash: warn (cannot block) when the command changed others' files
        snap = snapshot_file(root, data)
        if not snap or not os.path.isfile(snap):
            return
        try:
            with open(snap, encoding='utf-8') as f:
                before = json.load(f)
            os.remove(snap)
        except Exception:
            return
        after = changed_paths(root)
        if after is None:
            return
        old = before.get('paths') or {}
        touched = sorted(p for p in set(old) | set(after) if old.get(p, 'absent') != after.get(p, 'absent'))
        rows = [c for c in table(table_file) if len(c) >= 2 and c[0]]
        hits = [f'{rel} ({why})' for rel in touched for why in [verdict(claim_owners(rows, rel), name)] if why]
        if not lead:
            for k, p in guarded_files(board, root).items():
                if (before.get('guarded') or {}).get(k) != _sig(p):
                    hits.append(f'{k} (the lead\'s board file)')
        if not hits:
            return
        if board:
            who = name or ('lead' if lead else os.path.basename(root))
            try:
                with open(os.path.join(board, 'log.md'), 'a', encoding='utf-8') as f:
                    f.write(f'- {time.strftime("%Y-%m-%d %H:%M")} {who}: CLAIMS-WARN {"; ".join(hits)[:400]} '
                            f'(by Bash)\n')
            except Exception:
                pass
        block('[mjr claims] this Bash command changed files that are not yours:\n  ' + '\n  '.join(hits) +
              f'\nPut them back as they were (only your own changes to them), then {ask}. '
              'Run formatters and scripts only on paths you own.')


if __name__ == '__main__':
    try:
        main()
    except SystemExit:
        raise
    except Exception:
        pass

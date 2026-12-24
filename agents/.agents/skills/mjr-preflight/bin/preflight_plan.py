#!/usr/bin/env python3
"""Which preflight jobs must run again, and which green results still hold. No dependencies.

  preflight_plan.py [--root DIR] [--head REV] [--base REF] [--runs DIR] [--json]
  (--base/--runs override the config; --head plans for another commit, e.g. to replay a case)

Reads the project's preflight config (the "preflight" key of .claude/mjr.json or .mjr/config.json):
  {"runs": "<dir of saved runs>", "base": "origin/<branch>", "jobs": {"<job>": ["<glob>", ...] | "*"},
   "tests": ["<globs of test files>"], "no_effect": ["<globs that no check reads>"],
   "order_sensitive": ["<globs whose new names must sort after the base's newest, e.g. migrations>"]}
"runs" defaults to <board>/results/preflight when the config names a board folder that exists (shared by every
worktree), else <git-dir>/preflight; the plan prints the folder it read ("saved runs: …"), and that is where
mjr-preflight saves new runs. A saved run is a folder under "runs" with record.json ({"sha", "dirty", "clean", "base", "jobs": {job: "pass"|"fail"},
"rows": {job: [table rows]}}). Older runs with only evidence.md are read from its header and rows.

For each job it finds the newest green run on an ancestor of HEAD and compares that run's commit with HEAD:
  - a file changed only in comments (full-line comments and blank lines; directive comments such as
    eslint-disable, @ts-ignore, deno-lint-ignore count as code) or matching "no_effect" does not make a job run;
    tests that name such a file (they may read its source) are listed to run on their own;
  - a file that came in only from the base (a merge of the base branch) and that this branch does not touch
    does not make a job run; it is listed;
  - any other changed file makes every job whose globs match it run (default: every job).
It also says whether the base moved since, which of this branch's files the base touched, and whether a new
order-sensitive name no longer sorts after the base's newest one.
It writes nothing. Exit 0 always; the decision is in the output (--json for scripts).
"""
import fnmatch
import json
import os
import re
import subprocess
import sys

DIRECTIVE = re.compile(r'eslint|@ts-|deno-lint|deno-fmt|prettier|noqa|type:\s*ignore|istanbul|c8 |biome-|'
                       r'sourceMappingURL|@vitest|@jest|jsx|pragma|# *(shellcheck|fmt:)|-\*- coding', re.I)
_C = ('//', '/*', '*', '*/')
COMMENT_START = {'.sql': ('--',), '.ts': _C, '.tsx': _C, '.js': _C, '.jsx': _C, '.mjs': _C, '.css': ('/*', '*', '*/'),
                 '.py': ('#',), '.sh': ('#',), '.toml': ('#',), '.yml': ('#',), '.yaml': ('#',)}
GENERIC = {'index.ts', 'index.tsx', 'mod.ts', 'main.ts', 'README.md', 'SKILL.md', 'types.ts', 'utils.ts', 'config.ts'}


def git(root, *args, ok=False):
    r = subprocess.run(['git', '-C', root, *args], capture_output=True, text=True)
    if r.returncode != 0 and not ok:
        raise RuntimeError(f'git {" ".join(args)}: {r.stderr.strip()[:200]}')
    return r.stdout if r.returncode == 0 else ''


def is_ancestor(root, a, b):
    return subprocess.run(['git', '-C', root, 'merge-base', '--is-ancestor', a, b]).returncode == 0


def match(path, globs):
    if globs == '*' or globs == ['*']:
        return True
    for g in globs or []:
        if fnmatch.fnmatch(path, g):
            return True
        if g.endswith('/**') and path.startswith(g[:-3] + '/'):
            return True
    return False


def load_full_cfg(root):
    for rel in ('.claude/mjr.json', '.mjr/config.json'):
        p = os.path.join(root, rel)
        if os.path.isfile(p):
            with open(p, encoding='utf-8') as f:
                return json.load(f)
    return {}


def load_cfg(root):
    return load_full_cfg(root).get('preflight') or {}


def runs_dir(root, cfg):
    """Where saved runs live: preflight.runs; else, with a board, <board>/results/preflight (shared by every
    worktree, and it outlives a removed one); else <git-dir>/preflight. Relative paths are from the repo root."""
    if cfg.get('runs'):
        return os.path.join(root, cfg['runs'])
    board = load_full_cfg(root).get('board')
    if isinstance(board, str) and os.path.isdir(os.path.join(root, board)):
        return os.path.join(root, board, 'results', 'preflight')
    return os.path.join(git(root, 'rev-parse', '--absolute-git-dir').strip(), 'preflight')


def legacy_record(d):
    """A run saved before record.json existed: read evidence.md's header line and rows."""
    p = os.path.join(d, 'evidence.md')
    if not os.path.isfile(p):
        return None
    with open(p, encoding='utf-8') as f:
        text = f.read()
    m = re.search(r'Checks on `([0-9a-f]{7,40})`(.*?)jobs: ([a-z ]+)\.', text)
    if not m:
        return None
    rows = [l for l in text.splitlines() if l.startswith('| ') and '| Check |' not in l and not l.startswith('|---')]
    failed = any('FAIL' in l for l in rows)
    return {'sha': m.group(1), 'dirty': 'uncommitted' in m.group(2), 'clean': 'skipped (--no-clean)' not in text,
            'jobs': {j: 'fail' if failed else 'pass' for j in m.group(3).split()}, 'rows': None, 'legacy': True}


def records(root, runs):
    out = []
    if not runs or not os.path.isdir(runs):
        return out
    for name in sorted(os.listdir(runs), reverse=True):  # folder names start with the UTC time: newest first
        d = os.path.join(runs, name)
        rec, p = None, os.path.join(d, 'record.json')
        if os.path.isfile(p):
            try:
                with open(p, encoding='utf-8') as f:
                    rec = json.load(f)
            except Exception:
                rec = None
        rec = rec or legacy_record(d)
        if not rec:
            continue
        full = git(root, 'rev-parse', '--verify', '-q', rec['sha'] + '^{commit}', ok=True).strip()
        if full:
            rec['sha'], rec['dir'] = full, d
            out.append(rec)
    return out


def code_lines(text, ext):
    starts = COMMENT_START.get(ext)
    if not starts:
        return None
    keep = []
    for line in text.splitlines():
        s = line.strip()
        if not s or (s.startswith(starts) and not DIRECTIVE.search(s)):
            continue
        keep.append(line.rstrip())
    return keep


def comment_only(root, old, new, path):
    ext = os.path.splitext(path)[1].lower()
    a = git(root, 'show', f'{old}:{path}', ok=True)
    b = git(root, 'show', f'{new}:{path}', ok=True)
    if not a or not b:
        return False  # added or deleted
    ca, cb = code_lines(a, ext), code_lines(b, ext)
    return ca is not None and ca == cb


def readers(root, rev, path, test_globs):
    """Test files (at rev) that name this file: they may read its source."""
    names, base = [path], os.path.basename(path)
    if base not in GENERIC and len(base) > 6:
        names.append(base)
        stem = os.path.splitext(base)[0]
        if len(stem) > 12:
            names.append(stem)
    args = ['grep', '-l', '-F']
    for n in names:
        args += ['-e', n]
    out = git(root, *args, rev, '--', *(test_globs or ['tests/**', '**/*_test.*', '**/*.test.*']), ok=True)
    return sorted({l.split(':', 1)[1] for l in out.split() if ':' in l} - {path})


def plan(root, over=None):
    cfg = dict(load_cfg(root), **(over or {}))
    jobs = cfg.get('jobs') or {'all': '*'}
    base = cfg.get('base') or 'origin/main'
    head = git(root, 'rev-parse', cfg.get('head') or 'HEAD').strip()
    dirty = not cfg.get('head') and bool(git(root, 'status', '--porcelain', '--untracked-files=no').strip())
    runs = runs_dir(root, cfg)
    recs = records(root, runs)
    mb = git(root, 'merge-base', head, base, ok=True).strip()
    branch_files = set(git(root, 'diff', '--name-only', mb, head).split()) if mb else None

    res = {'head': head[:8], 'dirty': dirty, 'base': base, 'runs': runs, 'jobs': {}, 'run_tests': [], 'notes': []}
    if dirty:
        res['notes'].append('uncommitted changes: only committed files are compared; commit first for evidence')

    for job, globs in jobs.items():
        cand = next((r for r in recs if not r.get('dirty') and r.get('clean', True) and r['jobs'].get(job) == 'pass'
                     and (r['sha'] == head or is_ancestor(root, r['sha'], head))), None)
        if not cand:
            res['jobs'][job] = {'do': 'run', 'why': 'no green run of this job on an ancestor of HEAD'}
            continue
        changed = git(root, 'diff', '--name-only', cand['sha'], head).split()
        effective, quiet, from_base, tests = [], [], [], set()
        for f in changed:
            if not match(f, globs):
                continue
            if branch_files is not None and f not in branch_files:
                from_base.append(f)
            elif match(f, cfg.get('no_effect')) or comment_only(root, cand['sha'], head, f):
                quiet.append(f)
                tests.update(t for t in readers(root, head, f, cfg.get('tests')) if match(t, globs))
            else:
                effective.append(f)
        e = {'from': cand['sha'][:8], 'run_dir': os.path.basename(cand['dir'])}
        if effective:
            e.update(do='run', why=f'{len(effective)} changed file(s) since {cand["sha"][:8]}', files=effective)
        else:
            e.update(do='reuse', why='same commit' if not changed else
                     f'since {cand["sha"][:8]}: only comment/no-effect changes' + (' and files from the base' if from_base else ''))
            if quiet:
                e['quiet'] = quiet
            if from_base:
                e['from_base'] = from_base
            if tests:
                e['run_tests'] = sorted(tests)
                res['run_tests'] += sorted(tests)
        res['jobs'][job] = e

    tip = git(root, 'rev-parse', '--verify', '-q', base, ok=True).strip()
    if tip and mb and tip != mb and branch_files is not None:
        moved = set(git(root, 'diff', '--name-only', mb, tip).split())
        overlap = sorted(moved & branch_files)
        clean = subprocess.run(['git', '-C', root, 'merge-tree', '--write-tree', tip, head],
                               capture_output=True, text=True).returncode == 0
        res['base_moved'] = {'tip': tip[:8], 'files': len(moved), 'overlap': overlap, 'merges_clean': clean}
        if overlap or not clean:
            res['notes'].append(f'the base moved since {mb[:8]} (now {tip[:8]}) and touches {len(overlap)} of this branch\'s files'
                                f'{"" if clean else ", with merge conflicts"}: merge it, then plan again')
        else:
            res['notes'].append(f'the base moved since {mb[:8]} (now {tip[:8]}, {len(moved)} files) but touches none of this branch\'s '
                                'files and merges clean: the results hold (say so in the body)')
    for g in cfg.get('order_sensitive', []):
        if not mb or not tip:
            break
        added = [f for f in git(root, 'diff', '--name-only', '--diff-filter=A', mb, head).split() if fnmatch.fnmatch(f, g)]
        on_base = [f for f in git(root, 'ls-tree', '-r', '--name-only', tip).split() if fnmatch.fnmatch(f, g)]
        newest = max((os.path.basename(f) for f in on_base), default='')
        late = [f for f in added if os.path.basename(f) <= newest]
        if late:
            res['notes'].append(f'ORDER: {", ".join(os.path.basename(f) for f in late)} no longer sorts after the '
                                f'base\'s newest {newest}: rename it, then run again')
            for e in res['jobs'].values():
                if e['do'] == 'reuse':
                    e.update(do='run', why='an order-sensitive name must change first')
    res['run_tests'] = sorted(set(res['run_tests']))
    return res


def text(res):
    out = [f'preflight plan for {res["head"]} (base {res["base"]}; saved runs: {res["runs"]})']
    for job, e in res['jobs'].items():
        line = f'  {job:<9} {e["do"].upper():<6} {e["why"]}'
        if e['do'] == 'reuse':
            line += f'  [run {e.get("run_dir", "?")}]'
        out.append(line)
        for k in ('files', 'quiet', 'from_base'):
            if e.get(k):
                out.append(f'            {k}: ' + ', '.join(e[k][:6]) + (f' (+{len(e[k]) - 6})' if len(e[k]) > 6 else ''))
    if res['run_tests']:
        out.append('  run on their own (they name a file changed only in comments): ' + ' '.join(res['run_tests']))
    for n in res['notes']:
        out.append('  note: ' + n)
    if res['jobs'] and all(e['do'] == 'reuse' for e in res['jobs'].values()):
        reused = ', '.join(f'{j} on `{e["from"]}`' for j, e in res['jobs'].items())
        quiet = sorted({q for e in res['jobs'].values() for q in e.get('quiet', [])})
        out.append('  body line: "Checks: ' + reused + '. Changed after them: '
                   + (', '.join(quiet) + ' (comments or no-effect files only)' if quiet else 'nothing of this branch')
                   + '; not run again' + (', except the tests that name them' if res['run_tests'] else '') + '."')
    return '\n'.join(out)


def main():
    args = sys.argv[1:]
    root = args[args.index('--root') + 1] if '--root' in args else os.getcwd()
    root = git(root, 'rev-parse', '--show-toplevel').strip()
    over = {k: args[args.index('--' + k) + 1] for k in ('base', 'runs', 'head') if '--' + k in args}
    if 'runs' in over:
        over['runs'] = os.path.abspath(over['runs'])
    res = plan(root, over)
    print(json.dumps(res, indent=1) if '--json' in args else text(res))


if __name__ == '__main__':
    main()

#!/usr/bin/env python3
"""mjr-machine: the heavy-job guard. No dependencies; needs no board, only a "heavy" list in the config.

  heavy       PreToolUse on Bash: block a heavy job (build, e2e, preflight) unless the machine has room for it.
              Alone it always runs; next to others only while fewer than machine.max_jobs run, the 1-minute load
              is at most machine.max_load and at least machine.min_free_gb memory is available. An entry matches
              the first words of a command (after cd x &&, VAR=1, time, npx, pnpm exec, sh -c, $(...)), never a
              word inside quotes, a file name or a log line. Running jobs are found in `ps` by the same rule.
  wait-heavy  run by hand: wait until a heavy job may start (same rule), then exit 0; exit 3 after max_seconds
              (`python3 -I .../mjr_machine.py wait-heavy [max_seconds] && ./scripts/preflight.sh`).
              It never counts itself or the shell that started it.
  status      run by hand: the heavy jobs running now (one per checkout), the machine's load and memory, and
              whether a heavy job may start.

Config, first found: <repo>/.claude/mjr.json, then <repo>/.mjr/config.json:
  {"heavy": ["pnpm test", "turbo", "./scripts/preflight.sh"],
   "machine": {"max_jobs": 2, "max_load": <default: CPU count>, "min_free_gb": 6}}
  (the old flat keys heavy_max_jobs / heavy_max_load / heavy_min_free_gb are still read; machine.* wins)
No config or no "heavy" list: every mode does nothing. A hook never fails a tool call because of its own error.
"""
import json
import os
import random
import re
import shlex
import subprocess
import sys
import time

CFG_FILES = ('.claude/mjr.json', '.mjr/config.json')
LIMITS = {'max_jobs': 2, 'max_load': None, 'min_free_gb': 6}
LEGACY = {'max_jobs': 'heavy_max_jobs', 'max_load': 'heavy_max_load', 'min_free_gb': 'heavy_min_free_gb'}


def git_root(start):
    try:
        r = subprocess.run(['git', '-C', start, 'rev-parse', '--show-toplevel'], capture_output=True, text=True, timeout=5)
        return r.stdout.strip() or start
    except Exception:
        return start


def load_cfg(root):
    for rel in CFG_FILES:
        p = os.path.join(root, rel)
        if os.path.isfile(p):
            try:
                with open(p, encoding='utf-8') as f:
                    return json.load(f)
            except Exception:
                return None
    return None


def machine_limits(cfg):
    """max_jobs, max_load, min_free_gb: config "machine" first, then the old flat keys, then the defaults."""
    m = cfg.get('machine') if isinstance(cfg.get('machine'), dict) else {}
    out = {}
    for k, d in LIMITS.items():
        if m.get(k) is not None:
            out[k] = m[k]
        elif cfg.get(LEGACY[k]) is not None:
            out[k] = cfg[LEGACY[k]]
        else:
            out[k] = d
    return out


def block(msg):
    sys.stderr.write(msg + '\n')
    sys.exit(2)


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


# A heavy entry ("pnpm test", "turbo", "preflight") is a command, not a word: it matches only the first words of a
# simple command (a segment of a shell line), after the prefixes that only start it (VAR=x, env, time, nice, ...)
# and the package runners that run a tool by name (npx turbo, pnpm exec playwright, pnpm turbo, pnpm run test).
# So a log line, a grep pattern or a file name that holds the word is not a heavy job.
PUNCT = '();<>|&\n'
WRAPPERS = {'env', 'time', 'nice', 'nohup', 'command', 'exec', 'sudo', 'timeout', 'stdbuf', 'ionice', 'chrt', 'taskset'}
WRAPPER_ARG_FLAGS = {'-n', '-u', '-g', '-k', '-s', '-c', '-p', '-o', '-e', '-i', '--signal', '--kill-after', '--user'}
SHELLS = {'bash', 'sh', 'zsh', 'dash', 'ksh'}
INTERPRETERS = re.compile(r'^(node|nodejs|bun|deno|python\d*(\.\d+)?|bash|sh|zsh|dash|ksh)$')
RUNNERS = {'pnpm', 'npm', 'yarn', 'bun', 'npx', 'bunx', 'pnpx'}
RUNNER_ARG_FLAGS = {'--filter', '-F', '-C', '--dir', '--prefix', '-w', '--workspace'}
SUBST = re.compile(r'\$\(([^()]*)\)|`([^`]*)`')


def _words_of(text):
    """The simple commands of a shell line, each a list of words (quotes removed); None if it cannot be parsed."""
    try:
        lx = shlex.shlex(text, posix=True, punctuation_chars=PUNCT)
        lx.whitespace = ' \t\r'
        lx.whitespace_split = True
        toks = list(lx)
    except ValueError:
        return None
    segs, cur, redirect = [], [], False
    for t in toks:
        if t and set(t) <= set(PUNCT):
            if set(t) <= set('<>&') and t not in ('&', '&&'):
                redirect = True  # >, 2>&, <<: the next word is its target, not a command word
                continue
            if cur:
                segs.append(cur)
            cur, redirect = [], False
            continue
        if redirect:
            redirect = False
            continue
        if t != '$':  # the "$" of "$(" stands alone; "(" then starts the inner command
            cur.append(t)
    if cur:
        segs.append(cur)
    return segs


def _strip_prefix(w):
    """A simple command's words without what only starts it: VAR=x, env/time/nice/... and their flags."""
    i = 0
    while i < len(w):
        if re.match(r'^[A-Za-z_][A-Za-z0-9_]*=', w[i]):
            i += 1
            continue
        if os.path.basename(w[i]) in WRAPPERS:
            tool = os.path.basename(w[i])
            i += 1
            while i < len(w) and (w[i].startswith('-') or re.match(r'^[A-Za-z_][A-Za-z0-9_]*=', w[i])):
                i += 2 if w[i] in WRAPPER_ARG_FLAGS else 1
            if tool == 'timeout' and i < len(w) and re.match(r'^\d+(\.\d+)?[smhd]?$', w[i]):
                i += 1  # timeout's duration
            continue
        break
    return w[i:]


def _runner_forms(w):
    """The command as written, plus what a package runner runs: `pnpm run test` -> `pnpm test`, and
    `npx turbo`, `pnpm exec turbo`, `pnpm turbo` -> `turbo`. Runner flags (--filter x, -r) are dropped."""
    forms = [w]
    if not w or os.path.basename(w[0]) not in RUNNERS:
        return forms
    rest, i = [], 1
    while i < len(w):
        if w[i].startswith('-'):
            i += 2 if w[i] in RUNNER_ARG_FLAGS else 1
            continue
        rest = w[i:]
        break
    if rest and rest[0] == 'run':
        rest = rest[1:]
    forms.append([os.path.basename(w[0])] + rest)
    if rest and rest[0] in ('exec', 'dlx', 'x'):
        rest = rest[1:]
    if rest:
        forms.append(rest)
    return forms


def _entry_matches(entry, w):
    """Does the heavy entry (words) start these command words? The first word is compared by basename, and a
    one-word entry also matches a script of that name with any extension (preflight -> ./scripts/preflight.sh)."""
    if not entry or len(w) < len(entry):
        return False
    first = os.path.basename(w[0])
    want = os.path.basename(entry[0])
    if first != want and not (len(entry) == 1 and os.path.splitext(first)[0] == want):
        return False
    return w[1:len(entry)] == entry[1:]


def _segments(cmd, depth=0):
    """Every simple command a shell line runs, prefixes stripped: its segments, `sh -c '...'` strings and
    $(...) / backtick substitutions, each searched again (a few levels deep)."""
    segs = _words_of(cmd)
    if segs is None:
        return None
    out = []
    for s in segs:
        s = _strip_prefix(s)
        if not s:
            continue
        out.append(s)
        if depth < 4 and os.path.basename(s[0]) in SHELLS:
            for j, a in enumerate(s[1:], 1):
                if re.match(r'^-[A-Za-z]*c[A-Za-z]*$', a) and j + 1 < len(s):
                    inner = _segments(s[j + 1], depth + 1)
                    out.extend(inner or [])
                    break
    if depth < 4:
        for m in SUBST.finditer(cmd):
            out.extend(_segments(m.group(1) or m.group(2) or '', depth + 1) or [])
    return out


def heavy_in_command(cfg, cmd):
    """The heavy entries this shell command starts. A command that cannot be parsed falls back to the old
    substring test, so a broken quote never lets a heavy job through."""
    entries = [p for p in cfg.get('heavy', []) if p]
    segs = _segments(cmd)
    if segs is None:
        return [p for p in entries if p in cmd]
    found = []
    for p in entries:
        try:
            e = shlex.split(p)
        except ValueError:
            e = p.split()
        if any(_entry_matches(e, f) for s in segs for f in _runner_forms(s)):
            found.append(p)
    return found


def _proc_words(args):
    """A process's argv (from ps) without its interpreter and the interpreter's flags."""
    w = args.split()
    if w and INTERPRETERS.match(os.path.basename(w[0])):
        w = w[1:]
        while w and w[0].startswith('-'):
            w = w[1:]
    return _strip_prefix(w)


def heavy_running(cfg, names=None, skip=()):
    """Lines of `ps` for heavy jobs now running (names: which heavy entries to look for)."""
    try:
        ps = subprocess.run(['ps', '-eo', 'pid,args'], capture_output=True, text=True, timeout=5).stdout.splitlines()[1:]
    except Exception:
        return []
    found = []
    for p in names if names is not None else [x for x in cfg.get('heavy', []) if x]:
        e = p.split()
        for l in ps:
            parts = l.split(None, 1)
            if len(parts) < 2 or not parts[0].isdigit() or int(parts[0]) in skip:
                continue
            if 'pgrep' in parts[1] or 'mjr_hooks.py' in parts[1] or 'mjr_machine.py' in parts[1]:
                continue
            if any(_entry_matches(e, f) for f in _runner_forms(_proc_words(parts[1]))):
                found.append(l.strip()[:200])
    return found


def _checkout_of(pid):
    """The git checkout a process runs in (its cwd, walked up to the folder holding `.git`)."""
    try:
        d = os.path.realpath(f'/proc/{pid}/cwd')
    except Exception:
        return f'pid {pid}'
    p = d
    while p and p != '/':
        if os.path.exists(os.path.join(p, '.git')):
            return p
        p = os.path.dirname(p)
    return d


def heavy_jobs(cfg, skip=()):
    """Heavy jobs now running, one per checkout: {checkout: first matching ps line}. Every heavy kind counts."""
    jobs = {}
    for line in heavy_running(cfg, skip=skip):
        pid = line.split(None, 1)[0]
        jobs.setdefault(_checkout_of(pid), line)
    return jobs


def machine_state():
    """(1-minute load, CPU count, available memory in GB)."""
    try:
        load = os.getloadavg()[0]
    except Exception:
        load = 0.0
    avail = None
    try:
        with open('/proc/meminfo', encoding='utf-8') as f:
            for line in f:
                if line.startswith('MemAvailable:'):
                    avail = int(line.split()[1]) / 1048576
                    break
    except Exception:
        pass
    return load, os.cpu_count() or 1, avail


def may_start_heavy(cfg, jobs):
    """(allowed, reason). Alone: always. Next to others: only with room on the machine.

    Limits (config "machine", optional): max_jobs (default 2 at once), max_load (default: the CPU count,
    1-minute load average), min_free_gb (default 6 GB available memory).
    """
    if not jobs:
        return True, 'no heavy job running'
    load, cpus, avail = machine_state()
    m = machine_limits(cfg)
    max_jobs = int(m['max_jobs'] if m.get('max_jobs') is not None else 2)
    max_load = float(m['max_load'] if m.get('max_load') is not None else cpus)
    min_free = float(m['min_free_gb'] if m.get('min_free_gb') is not None else 6)
    state = f'load {load:.1f} (limit {max_load:g}), free memory ' + (f'{avail:.1f} GB' if avail is not None else '?') + f' (needs {min_free:g} GB)'
    if len(jobs) >= max_jobs:
        return False, f'{len(jobs)} heavy job(s) running, the limit is {max_jobs}; {state}'
    if load > max_load:
        return False, f'machine busy: {state}'
    if avail is not None and avail < min_free:
        return False, f'low memory: {state}'
    return True, f'room for one more: {state}'



def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else ''
    data = {}
    if mode == 'heavy':
        try:
            data = json.load(sys.stdin)
        except Exception:
            data = {}
    root = git_root(data.get('cwd') or os.getcwd())
    cfg = load_cfg(root)
    if not cfg or not [p for p in cfg.get('heavy') or [] if p]:
        return

    if mode == 'wait-heavy':
        limit = float(sys.argv[2]) if len(sys.argv) > 2 else 7200
        start, skip, quiet = time.time(), ancestors(), 0
        while True:
            jobs = heavy_jobs(cfg, skip=skip)
            ok, why = may_start_heavy(cfg, jobs)
            quiet = quiet + 1 if ok else 0
            if quiet >= 2:  # allowed on two checks in a row, a few seconds apart (two waiters rarely start together)
                print(f'[mjr wait-heavy] {why}; go.')
                return
            if time.time() - start > limit:
                sys.stderr.write('[mjr wait-heavy] still waiting after %ds (%s):\n  %s\n' % (limit, why, '\n  '.join(jobs.values())))
                sys.exit(3)
            time.sleep(random.uniform(2, 5) if ok else 15)

    if mode == 'status':
        jobs = heavy_jobs(cfg, skip=ancestors())
        ok, why = may_start_heavy(cfg, jobs)
        print(f'[mjr machine] {"a heavy job may start" if ok else "a heavy job must wait"}: {why}')
        for where, line in jobs.items():
            print(f'  {where}: {line}')
        if not jobs:
            print('  no heavy job running')
        return

    if mode == 'heavy':
        cmd = (data.get('tool_input') or {}).get('command') or ''
        wanted = heavy_in_command(cfg, cmd)
        if not wanted or 'pgrep' in cmd or 'wait-heavy' in cmd:
            return
        jobs = heavy_jobs(cfg, skip=ancestors())
        ok, why = may_start_heavy(cfg, jobs)
        if not ok:
            hook = os.path.abspath(__file__)
            block(f'[mjr heavy] not now: {why}. Running:\n  ' + '\n  '.join(jobs.values()) +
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

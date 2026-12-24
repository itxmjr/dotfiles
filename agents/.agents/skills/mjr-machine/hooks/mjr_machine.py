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
import math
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
        if _finite(m.get(k)):
            out[k] = m[k]
        elif _finite(cfg.get(LEGACY[k])):
            out[k] = cfg[LEGACY[k]]
        else:
            out[k] = d  # missing, or not a finite number (a NaN must never switch the guard off)
    return out


def _finite(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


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
# simple command (a segment of a shell line), after the prefixes that only start it (VAR=x, env, time, nice, shell
# keywords such as `then` or `{`) and the package runners that run a tool by name (npx turbo, pnpm exec playwright,
# pnpm turbo, pnpm run test). So a log line, a grep pattern, a file name, a commit message or a heredoc body that
# holds the word is not a heavy job.
PUNCT = '();<>|&\n'
# Each wrapper and the flags of its own that take a value; POSITIONAL: words it takes before the command.
WRAPPER_FLAGS = {
    'env': {'-u', '--unset', '-C', '--chdir'},
    'time': {'-f', '--format', '-o', '--output'},
    'nice': {'-n', '--adjustment'},
    'nohup': set(), 'command': set(),
    'exec': {'-a'},
    'sudo': {'-u', '--user', '-g', '--group', '-h', '--host', '-p', '--prompt', '-C', '-D', '--chdir', '-r', '-t',
             '-U', '-T'},
    'timeout': {'-s', '--signal', '-k', '--kill-after'},
    'stdbuf': {'-i', '-o', '-e', '--input', '--output', '--error'},
    'ionice': {'-c', '--class', '-n', '--classdata', '-p', '--pid', '-P', '-u'},
    'chrt': set(), 'taskset': set(), 'xargs': {'-n', '-L', '-I', '-P', '-s', '-d', '-E', '-a'},
}
POSITIONAL = {'timeout': 1, 'chrt': 1, 'taskset': 1}
KEYWORDS = {'{', '}', '!', 'if', 'then', 'elif', 'else', 'fi', 'do', 'done', 'while', 'until', 'case', 'esac',
            'select', 'function', 'coproc', '[[', ']]'}
SHELLS = {'bash', 'sh', 'zsh', 'dash', 'ksh'}
SHELL_ARG_FLAGS = {'-o', '+o', '-O', '+O', '--rcfile', '--init-file'}
INTERPRETERS = re.compile(r'^(node|nodejs|bun|deno|python\d*(\.\d+)?|bash|sh|zsh|dash|ksh)$')
RUNNERS = {'pnpm', 'npm', 'yarn', 'bun', 'npx', 'bunx', 'pnpx'}
RUNNER_ARG_FLAGS = {'--filter', '-F', '-C', '--dir', '--prefix', '--workspace'}
SUBST = re.compile(r'\$\(([^()]*)\)|`([^`]*)`')
ASSIGN = re.compile(r'^[A-Za-z_][A-Za-z0-9_]*=')


def _heredoc_markers(line):
    """The heredoc markers a line opens, in order: [(delimiter, quoted, strip_tabs)]. Only `<<` outside quotes
    counts; `<<<` (a here-string) is not a heredoc."""
    out, i, n, q = [], 0, len(line), None
    while i < n:
        ch = line[i]
        if q:
            if ch == '\\' and q == '"':
                i += 2
                continue
            if ch == q:
                q = None
            i += 1
            continue
        if ch == '\\':
            i += 2
            continue
        if ch in '"\'':
            q = ch
            i += 1
            continue
        if line.startswith('<<', i) and not line.startswith('<<<', i) and (i == 0 or line[i - 1] != '<'):
            k = i + 2
            tabs = k < n and line[k] == '-'
            k += 1 if tabs else 0
            while k < n and line[k] in ' \t':
                k += 1
            word, quoted = '', False
            while k < n and line[k] not in ' \t;&|<>()':
                c = line[k]
                if c in '"\'':
                    end = line.find(c, k + 1)
                    end = n if end < 0 else end
                    word += line[k + 1:end]
                    quoted, k = True, end + 1
                    continue
                if c == '\\':
                    quoted = True
                    word += line[k + 1:k + 2]
                    k += 2
                    continue
                word += c
                k += 1
            if word:
                out.append((word, quoted, tabs))
            i = k
            continue
        i += 1
    return out


def _strip_heredocs(text):
    """The command line with its heredoc bodies taken out: a body is data (a commit message, a PR body), never a
    command. An unquoted body still runs its $(...) and backticks, so those are kept as commands of their own;
    a quoted marker ('EOF', "EOF", \\EOF) runs nothing. A heredoc whose end marker never comes is left as it is."""
    lines = text.split('\n')
    out, i = [], 0
    while i < len(lines):
        line = lines[i]
        out.append(line)
        i += 1
        for word, quoted, tabs in _heredoc_markers(line):
            end = next((k for k in range(i, len(lines))
                        if (lines[k].lstrip('\t') if tabs else lines[k]) == word), None)
            if end is None:
                return text  # no end marker: strip nothing, read every line as written
            if not quoted:
                for body in lines[i:end]:
                    out += [m.group(1) or m.group(2) or '' for m in SUBST.finditer(body)]
            i = end + 1
    return '\n'.join(out)


def _outside_single_quotes(text):
    """The text with single-quoted parts removed: `$(...)` or backticks inside single quotes never run."""
    out, i, n, dq = [], 0, len(text), False
    while i < n:
        ch = text[i]
        if ch == '\\' and i + 1 < n:
            out.append(text[i:i + 2])
            i += 2
            continue
        if ch == '"':
            dq = not dq
        elif ch == "'" and not dq:
            j = text.find("'", i + 1)
            i = n if j < 0 else j + 1
            continue
        out.append(ch)
        i += 1
    return ''.join(out)


def _words_of(text):
    """The simple commands of a shell line, each a list of words (quotes removed); None if it cannot be parsed.
    A word that starts with # starts a comment (to the end of the line); a # inside a word is part of it."""
    try:
        lx = shlex.shlex(text, posix=True, punctuation_chars=PUNCT)
        lx.whitespace = ' \t\r'
        lx.whitespace_split = True
        lx.commenters = ''
        toks = list(lx)
    except ValueError:
        return None
    segs, cur, redirect, comment = [], [], False, False
    for t in toks:
        if comment:
            if t == '\n' or (t and set(t) <= set(PUNCT) and '\n' in t):
                comment = False
            else:
                continue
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
        if t.startswith('#'):
            comment = True
            continue
        if t != '$':  # the "$" of "$(" stands alone; "(" then starts the inner command
            cur.append(t)
    if cur:
        segs.append(cur)
    return segs


def _strip_prefix(w):
    """A simple command's words without what only starts it: VAR=x, shell keywords, and wrappers (env, time,
    nice, sudo, timeout, ...) with their own flags and positional words."""
    i = 0
    while i < len(w):
        if ASSIGN.match(w[i]) or w[i] in KEYWORDS:
            i += 1
            continue
        tool = os.path.basename(w[i])
        if tool in WRAPPER_FLAGS:
            i += 1
            takes = WRAPPER_FLAGS[tool]
            while i < len(w) and (w[i].startswith('-') or (tool == 'env' and ASSIGN.match(w[i]))):
                if w[i] == '--':
                    i += 1
                    break
                if tool == 'env' and (w[i] in ('-S', '--split-string') or w[i].startswith('--split-string=')
                                      or (w[i].startswith('-S') and len(w[i]) > 2)):
                    if '=' in w[i] and w[i].startswith('--'):
                        val, used = w[i].split('=', 1)[1], 1
                    elif w[i] in ('-S', '--split-string'):
                        val, used = (w[i + 1] if i + 1 < len(w) else ''), 2
                    else:
                        val, used = w[i][2:], 1
                    try:
                        extra = shlex.split(val)
                    except ValueError:
                        extra = val.split()
                    w = w[:i] + extra + w[i + used:]  # env -S "pnpm test": the value is the command
                    break
                i += 2 if w[i] in takes else 1
            i += min(POSITIONAL.get(tool, 0), max(len(w) - i - 1, 0))
            continue
        break
    return w[i:]


def _runner_forms(w):
    """The command as written, plus what a package runner runs: `pnpm run test` -> `pnpm test`, and
    `npx turbo`, `pnpm exec turbo`, `pnpm turbo` -> `turbo`. Runner flags (--filter x, -r, -w) are dropped."""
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


def _shell_runs(s, depth):
    """What `bash|sh|zsh ...` runs: the `-c` string (parsed again), or a script with its arguments."""
    j = 1
    while j < len(s):
        a = s[j]
        if re.match(r'^-[A-Za-z]*c[A-Za-z]*$', a):
            return (_segments(s[j + 1], depth + 1) or []) if j + 1 < len(s) else []
        if a in SHELL_ARG_FLAGS:
            j += 2
            continue
        if a.startswith('-') or a.startswith('+'):
            j += 1
            continue
        return [s[j:]]  # a script: bash scripts/preflight.sh runs preflight.sh
    return []


def _segments(cmd, depth=0):
    """Every simple command a shell line runs, prefixes stripped: its segments, what `sh -c '...'` or `bash
    script` runs, and $(...) / backtick substitutions outside single quotes, each searched again (a few levels
    deep). Heredoc bodies are skipped."""
    cmd = _strip_heredocs(cmd)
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
            out.extend(_shell_runs(s, depth))
    if depth < 4:
        for m in SUBST.finditer(_outside_single_quotes(cmd)):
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
        try:
            limit = float(sys.argv[2]) if len(sys.argv) > 2 else 7200
            if not math.isfinite(limit) or limit < 0:
                raise ValueError
        except ValueError:
            sys.stderr.write(f'[mjr wait-heavy] max_seconds must be a number of seconds, not "{sys.argv[2]}"; '
                             'nothing was waited for.\n')
            sys.exit(2)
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

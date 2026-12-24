#!/usr/bin/env bash
# Tests for mjr-coordinate's board hooks (mjr_hooks.py). Touches nothing outside a temp dir: its own git config,
# throwaway repos and board, and fake `ps` / `notify-send` first on PATH. The real board is never read or written.
#   bash tests/run.sh                     # the copy next to this file
#   MJR_HOOK=/path/to/mjr_hooks.py bash tests/run.sh   # another copy (for example the base version)
set -uo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
S="${MJR_HOOK:-$HERE/../hooks/mjr_hooks.py}"
T="$(mktemp -d /tmp/mjr-su-test.XXXXXX)"
trap 'rm -rf "$T"' EXIT
export T GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
printf '[user]\n\tname = Test\n\temail = test@example.invalid\n[commit]\n\tgpgsign = false\n[init]\n\tdefaultBranch = main\n' >"$GIT_CONFIG_GLOBAL"

# Fake ps (prints $T/ps.txt as the process list) and notify-send (records its arguments).
mkdir -p "$T/bin"
printf '#!/bin/sh\necho "    PID COMMAND"\ncat "$T/ps.txt" 2>/dev/null\n' >"$T/bin/ps"
printf '#!/bin/sh\necho "$*" >>"$T/notify.log"\n' >"$T/bin/notify-send"
chmod +x "$T/bin/ps" "$T/bin/notify-send"
export PATH="$T/bin:$PATH"
: >"$T/ps.txt"

pass=0 fail=0
ok()    { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad()   { fail=$((fail + 1)); printf '  FAIL %s\n' "$1"; printf '       rc=%s out=%s err=%s\n' "$RC" "${OUT:0:300}" "${ERR:0:300}"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
group() { printf '\n%s\n' "$1"; }

# run <mode> <dir> [stdin json]: a hook call as the session makes it (cwd in the JSON). Sets OUT, ERR, RC.
run() {
  local mode="$1" dir="$2" json="${3-}"
  [ -n "$json" ] || json="{\"cwd\":\"$dir\"}"
  OUT="$(printf '%s' "$json" | python3 -I -B "$S" "$mode" 2>"$T/err")"; RC=$?; ERR="$(cat "$T/err")"
}
# cli <dir> <args...>: a command run by hand from <dir> (mode, wait-heavy). Sets OUT, ERR, RC.
cli() {
  local dir="$1"; shift
  OUT="$(cd "$dir" && python3 -I -B "$S" "$@" </dev/null 2>"$T/err")"; RC=$?; ERR="$(cat "$T/err")"
}
edit() { run claims "$1" "{\"cwd\":\"$1\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$2\"}}"; }
bash_cmd() { run heavy "$1" "$(python3 -c 'import json,sys; print(json.dumps({"cwd": sys.argv[1], "tool_name": "Bash", "tool_input": {"command": sys.argv[2]}}))' "$1" "$2")"; }
cfg() { printf '%s\n' "$1" >"$B/config.json"; }
BASECFG='{"board": ".mjr", "base": "main", "heavy": ["pnpm test", "preflight.sh"], "heavy_max_jobs": 2, "heavy_max_load": 1000, "heavy_min_free_gb": 0}'

# The repo: main checkout (the lead's) with the board, and linked worktrees a, b (workers) and c (not registered).
M="$T/main"; mkdir -p "$M" && git -C "$M" init -q && git -C "$M" commit -q --allow-empty -m init
printf '.mjr\n' >>"$M/.git/info/exclude"
for w in a b c; do git -C "$M" worktree add -q -b "w-$w" "$T/wt-$w" HEAD; ln -s "$M/.mjr" "$T/wt-$w/.mjr"; done
B="$M/.mjr"; mkdir -p "$B/briefs" "$B/inbox" "$B/status" "$B/proposals"
cfg "$BASECFG"
echo "lead-session" >"$B/lead.md"
cat >"$B/board.md" <<EOF
| worker | worktree | branch | base | state | waiting on |
|---|---|---|---|---|---|
| a | $T/wt-a | w-a | abc1234 | coding | nothing |
| b | $T/wt-b | w-b | abc1234 | planning | lead |
EOF
cat >"$B/claims.md" <<'EOF'
| path or glob | worker | since |
|---|---|---|
| src/a/ | a | 2026-12-24 |
| src/b/* | b | 2026-12-24 |
| docs/x.md | b | 2026-12-24 |
| src/a/lent.ts | b | 2026-12-24 |
EOF
echo "# Brief a" >"$B/briefs/a.md"
printf '## 2026-12-24\nplease rebase on abc1234\n' >"$B/inbox/a.md"
printf '[a] CODING w-a@abc1234 base abc1234\ndone: x\n' >"$B/status/a.md"
for i in 1 2 3 4 5 6 7; do echo "- 2026-12-24 09:0$i a: CODING step $i" >>"$B/log.md"; done

group "session-start"
run session-start "$T/wt-a" "{\"cwd\":\"$T/wt-a\",\"source\":\"startup\"}"
check 'worker sees its name and row'          '[[ $OUT == *"You are worker \"a\""* && $OUT == *"| a | $T/wt-a | w-a |"* ]]'
check 'worker sees its brief path'            '[[ $OUT == *"Your brief: .mjr/briefs/a.md"* ]]'
check 'worker sees its inbox'                 '[[ $OUT == *"Inbox"*"please rebase on abc1234"* ]]'
check 'worker sees the lead name'             '[[ $OUT == *"send to \"lead-session\""* ]]'
check 'worker sees the report rule'           '[[ $OUT == *"Report = write status/a.md"* ]]'
check 'mode line: ask by default'             '[[ $OUT == *"[mjr mode] ask:"* ]]'
check 'last 5 log lines only'                 '[[ $OUT == *"step 7"* && $OUT == *"step 3"* && $OUT != *"step 2"* ]]'
run session-start "$M" "{\"cwd\":\"$M\",\"source\":\"compact\"}"
check 'lead: checklist with the source'       '[[ $OUT == *"You are the LEAD (compact)"* && $OUT == *"ListAgents"* ]]'
check 'lead: lead.md name'                    '[[ $OUT == *"lead.md says: \"lead-session\""* ]]'
check 'lead: worker status lines with age'    '[[ $OUT == *"a: [a] CODING w-a@abc1234 base abc1234"*"min ago"* ]]'
run session-start "$T/wt-c"
check 'other checkout: not registered'        '[[ $OUT == *"not a registered worker"* ]]'
echo auto >"$B/mode.md"
run session-start "$T/wt-a"
check 'mode line: auto from mode.md'          '[[ $OUT == *"[mjr mode] auto:"*"lead-session"* ]]'
echo nonsense >"$B/mode.md"
run session-start "$T/wt-a"
check 'unknown mode word reads as ask'        '[[ $OUT == *"[mjr mode] ask:"* ]]'
rm -f "$B/mode.md"
N="$T/noconf"; mkdir -p "$N" && git -C "$N" init -q
run session-start "$N"
check 'no config: prints nothing'             '[[ -z $OUT && $RC == 0 ]]'
mkdir -p "$N/.mjr" && echo '{"board": "missing-dir"}' >"$N/.mjr/config.json"
run session-start "$N"
check 'board dir missing: prints nothing'     '[[ -z $OUT && $RC == 0 ]]'

group "mode"
cli "$M" mode
check 'prints the current mode (ask)'         '[[ $RC == 0 && ${OUT%%$'"'"'\n'"'"'*} == ask ]]'
cli "$M" mode auto Tester
check 'lead sets auto'                        '[[ $RC == 0 && $(head -1 "$B/mode.md") == auto ]]'
check 'mode.md names who and what it was'     'grep -q "by Tester (was ask)" "$B/mode.md"'
check 'MODE log line'                         'tail -1 "$B/log.md" | grep -q "lead: MODE ask → auto (Tester)"'
cli "$M" mode on
check 'alias on = ask'                        '[[ $(head -1 "$B/mode.md") == ask ]]'
cli "$M" mode off
check 'alias off = auto'                      '[[ $(head -1 "$B/mode.md") == auto ]]'
cli "$M" mode ask
check 'who defaults to "the user"'            'tail -1 "$B/log.md" | grep -q "(the user)"'
cli "$T/wt-a" mode auto
check 'worker may not set the mode'           '[[ $RC == 2 && $ERR == *"only the lead"* && $(head -1 "$B/mode.md") == ask ]]'
cli "$M" mode sideways
check 'unknown mode refused'                  '[[ $RC == 2 && $ERR == *"unknown mode"* ]]'
cfg "{\"board\": \".mjr\", \"lead\": \"$T/wt-b\"}"
cli "$T/wt-b" mode auto
check 'config "lead" path may set it'         '[[ $RC == 0 && $(head -1 "$B/mode.md") == auto ]]'
cli "$M" mode ask
check 'then the main checkout may not'        '[[ $RC == 2 ]]'
cfg "$BASECFG"; rm -f "$B/mode.md"

group "claims"
edit "$T/wt-a" "$T/wt-a/src/a/f.ts";   check 'own folder claim: allowed'          '[[ $RC == 0 ]]'
edit "$T/wt-a" "$T/wt-a/src/b/g.ts";   check 'other glob claim: blocked'          '[[ $RC == 2 && $ERR == *"claimed by worker \"b\""* ]]'
edit "$T/wt-a" "$T/wt-a/src/b/deep/h.ts"; check 'glob * crosses /: blocked'        '[[ $RC == 2 ]]'
edit "$T/wt-a" "$T/wt-a/docs/x.md";    check 'other exact claim: blocked'         '[[ $RC == 2 ]]'
edit "$T/wt-a" "$T/wt-a/src/a/lent.ts"; check 'exact loan beats own folder: blocked' '[[ $RC == 2 && $ERR == *"\"b\""* ]]'
edit "$T/wt-b" "$T/wt-b/src/a/lent.ts"; check 'exact loan: borrower allowed'      '[[ $RC == 0 ]]'
edit "$T/wt-b" "$T/wt-b/src/a/f.ts";   check 'other folder claim: blocked'        '[[ $RC == 2 && $ERR == *"\"a\""* ]]'
edit "$T/wt-a" "$T/wt-a/README.md";    check 'unclaimed: allowed'                 '[[ $RC == 0 ]]'
edit "$T/wt-c" "$T/wt-c/src/a/f.ts";   check 'unregistered checkout: blocked'     '[[ $RC == 2 ]]'
edit "$T/wt-a" "/tmp/elsewhere.txt";   check 'outside the repo: allowed'          '[[ $RC == 0 ]]'
edit "$T/wt-a" "$T/wt-a/.mjr/status/a.md"; check 'board file: allowed'            '[[ $RC == 0 ]]'
edit "$T/wt-a" "$T/wt-a/.mjr/mode.md"; check 'mode.md from a worker: blocked'     '[[ $RC == 2 && $ERR == *"approval mode"* ]]'
edit "$M" "$B/mode.md";                check 'mode.md from the lead: allowed'     '[[ $RC == 0 ]]'
run claims "$T/wt-a" "{\"cwd\":\"$T/wt-a\",\"tool_input\":{\"notebook_path\":\"$T/wt-a/docs/x.md\"}}"
check 'notebook_path is checked too'          '[[ $RC == 2 ]]'
run claims "$T/wt-a" "{\"cwd\":\"$T/wt-a\",\"tool_input\":{}}"
check 'no path: allowed'                      '[[ $RC == 0 ]]'
run claims "$T/wt-a" "not json"
check 'bad input never fails the call'        '[[ $RC == 0 ]]'

group "claims: the most specific row wins; patterns are literal but for * and ?"
cat >>"$B/claims.md" <<'EOF'
| pkg/ | b | 2026-12-24 |
| pkg/mine/* | a | 2026-12-24 |
| lib/ | a | 2026-12-24 |
| lib/core/*.ts | b | 2026-12-24 |
| web/app/[orgId]/* | b | 2026-12-24 |
| web/app/(group)/ | b | 2026-12-24 |
| set/[ab].ts | b | 2026-12-24 |
| tie/* | a | 2026-12-24 |
| tie/* | b | 2026-12-24 |
| gen/ | locked | 2026-12-24 |
EOF
edit "$T/wt-a" "$T/wt-a/pkg/mine/x.ts";   check 'my glob inside their folder: allowed'      '[[ $RC == 0 ]]'
edit "$T/wt-b" "$T/wt-b/pkg/mine/x.ts";   check 'their glob inside my folder: blocked'      '[[ $RC == 2 && $ERR == *"\"a\""* ]]'
edit "$T/wt-b" "$T/wt-b/pkg/other.ts";    check 'my folder outside their glob: allowed'     '[[ $RC == 0 ]]'
edit "$T/wt-a" "$T/wt-a/lib/core/y.ts";   check 'their *.ts glob in my folder: blocked'     '[[ $RC == 2 && $ERR == *"\"b\""* ]]'
edit "$T/wt-a" "$T/wt-a/lib/core/y.md";   check 'not matched by their glob: mine'           '[[ $RC == 0 ]]'
edit "$T/wt-b" "$T/wt-b/lib/core/y.ts";   check 'their glob: allowed for them'              '[[ $RC == 0 ]]'
edit "$T/wt-a" "$T/wt-a/web/app/[orgId]/page.tsx"; check '[orgId] glob matches literally'  '[[ $RC == 2 && $ERR == *"\"b\""* ]]'
edit "$T/wt-b" "$T/wt-b/web/app/[orgId]/page.tsx"; check '[orgId] glob: owner allowed'     '[[ $RC == 0 ]]'
edit "$T/wt-a" "$T/wt-a/web/app/(group)/layout.tsx"; check '(group) folder matches'        '[[ $RC == 2 ]]'
edit "$T/wt-a" "$T/wt-a/set/a.ts";        check '[ab] is not a character class'             '[[ $RC == 0 ]]'
edit "$T/wt-a" "$T/wt-a/set/[ab].ts";     check '[ab] matches itself'                       '[[ $RC == 2 ]]'
edit "$T/wt-a" "$T/wt-a/tie/z.ts";        check 'equal rows, two owners: blocked'           '[[ $RC == 2 && $ERR == *"ambiguous"* ]]'
edit "$T/wt-b" "$T/wt-b/tie/z.ts";        check 'equal rows: blocked for the other too'     '[[ $RC == 2 && $ERR == *"ambiguous"* ]]'
edit "$T/wt-a" "$T/wt-a/gen/out.ts";      check 'locked: blocked for a worker'              '[[ $RC == 2 && $ERR == *"locked"* ]]'
edit "$M" "$M/gen/out.ts";                check 'locked: blocked for the lead'              '[[ $RC == 2 && $ERR == *"locked"* ]]'
echo '| web/(app)/**/[orgId]/* | b | 2026-12-24 |' >>"$B/claims.md"
edit "$T/wt-a" "$T/wt-a/web/(app)/dash/[orgId]/page.tsx"; check '[orgId] under (app)/**: literal' '[[ $RC == 2 && $ERR == *"\"b\""* ]]'
edit "$T/wt-a" "$T/wt-a/web/(app)/dash/orgId/page.tsx";   check '...and not a character class'    '[[ $RC == 0 ]]'

group "claims: only the lead edits the board config"
edit "$T/wt-a" "$T/wt-a/.mjr/config.json"; check 'config.json from a worker: blocked'       '[[ $RC == 2 && $ERR == *"board config"* ]]'
edit "$M" "$B/config.json";                check 'config.json from the lead: allowed'       '[[ $RC == 0 ]]'
mkdir -p "$T/wt-c/.claude" && echo '{"board": ".mjr"}' >"$T/wt-c/.claude/mjr.json"
edit "$T/wt-c" "$T/wt-c/.claude/mjr.json"; check '.claude/mjr.json (the config read): blocked' '[[ $RC == 2 && $ERR == *"board config"* ]]'
rm -r "$T/wt-c/.claude"

group "claims: files changed by a Bash command"
mkdir -p "$T/wt-a/src/a" "$T/wt-a/src/b"
echo one >"$T/wt-a/src/a/f.ts"; echo one >"$T/wt-a/src/b/g.ts"; echo one >"$T/wt-a/src/b/h.ts"
git -C "$T/wt-a" add src && git -C "$T/wt-a" commit -q -m files
pre()  { run claims-snapshot "$T/wt-a" "{\"cwd\":\"$T/wt-a\",\"session_id\":\"s1\",\"tool_input\":{\"command\":\"x\"}}"; }
post() { run claims-check "$1" "{\"cwd\":\"$1\",\"session_id\":\"s1\",\"tool_input\":{\"command\":\"x\"}}"; }
pre; echo two >"$T/wt-a/src/b/g.ts"; post "$T/wt-a"
check "another worker's file changed: warned"   '[[ $RC == 2 && $ERR == *"src/b/g.ts (claimed by \"b\")"* ]]'
check '...and a CLAIMS-WARN log line'           'tail -1 "$B/log.md" | grep -q "a: CLAIMS-WARN src/b/g.ts"'
pre; echo two >"$T/wt-a/src/a/f.ts"; post "$T/wt-a"
check 'own file changed: silent'                '[[ $RC == 0 && -z $ERR ]]'
pre; post "$T/wt-a"
check 'already-dirty file left alone: silent'   '[[ $RC == 0 ]]'
pre; echo three >>"$T/wt-a/src/b/g.ts"; post "$T/wt-a"
check 'already-dirty file changed again: warned' '[[ $RC == 2 && $ERR == *"src/b/g.ts"* ]]'
pre; git -C "$T/wt-a" checkout -q -- src/b/g.ts; post "$T/wt-a"
check 'restored by git checkout: warned too'    '[[ $RC == 2 && $ERR == *"src/b/g.ts"* ]]'
pre; echo new >"$T/wt-a/src/b/new.ts"; post "$T/wt-a"
check 'new file in their folder: warned'        '[[ $RC == 2 && $ERR == *"src/b/new.ts"* ]]'
rm "$T/wt-a/src/b/new.ts"
pre; rm "$T/wt-a/src/b/h.ts"; post "$T/wt-a"
check 'their file deleted: warned'              '[[ $RC == 2 && $ERR == *"src/b/h.ts"* ]]'
git -C "$T/wt-a" checkout -q -- src/b/h.ts
pre; echo auto >"$B/mode.md"; post "$T/wt-a"
check 'mode.md changed from a worker: warned'   '[[ $RC == 2 && $ERR == *"mode.md"* ]]'
rm -f "$B/mode.md"
pre; cfg "$BASECFG"; post "$T/wt-a"
check 'config changed from a worker: warned'    '[[ $RC == 2 && $ERR == *"config.json"* ]]'
run claims-snapshot "$M" "{\"cwd\":\"$M\",\"session_id\":\"s2\"}"; cfg "$BASECFG"
run claims-check "$M" "{\"cwd\":\"$M\",\"session_id\":\"s2\"}"
check 'config changed from the lead: silent'    '[[ $RC == 0 ]]'
post "$T/wt-a"
check 'no snapshot: silent'                     '[[ $RC == 0 ]]'
check 'snapshot removed after the check'        '! ls "$(git -C "$T/wt-a" rev-parse --absolute-git-dir)"/mjr-claims-snapshot-* >/dev/null 2>&1'
git -C "$T/wt-a" checkout -q -- src/a/f.ts
check 'snapshot is not in the work tree'        '[[ -z $(git -C "$T/wt-a" status --porcelain) ]]'

group "heavy"
bash_cmd "$T/wt-a" "ls -la";           check 'not heavy: allowed'                 '[[ $RC == 0 ]]'
bash_cmd "$T/wt-a" "pnpm test";        check 'heavy, nothing running: allowed'    '[[ $RC == 0 ]]'
printf '99001 node /usr/bin/pnpm test\n' >"$T/ps.txt"
bash_cmd "$T/wt-a" "pnpm test";        check 'one running, room for one more'     '[[ $RC == 0 ]]'
printf '99001 node /usr/bin/pnpm test\n99002 bash ./scripts/preflight.sh\n' >"$T/ps.txt"
bash_cmd "$T/wt-a" "pnpm test"
check 'at the job limit: blocked'             '[[ $RC == 2 && $ERR == *"2 heavy job(s) running, the limit is 2"* ]]'
check 'block lists the running jobs'          '[[ $ERR == *"99001 node /usr/bin/pnpm test"* && $ERR == *"99002 bash ./scripts/preflight.sh"* ]]'
check 'block gives the wait-heavy command'    '[[ $ERR == *"wait-heavy && <your command>"* ]]'
bash_cmd "$T/wt-a" "./scripts/preflight.sh"; check 'other heavy entry: blocked'   '[[ $RC == 2 ]]'
bash_cmd "$T/wt-a" 'pgrep -f "pnpm test"';   check 'pgrep escape: allowed'        '[[ $RC == 0 ]]'
bash_cmd "$T/wt-a" "python3 -I -B $S wait-heavy && pnpm test"; check 'wait-heavy escape: allowed' '[[ $RC == 0 ]]'
printf '99001 node /usr/bin/pnpm test\n99003 python3 /x/mjr_hooks.py wait-heavy pnpm test\n99004 pgrep -f pnpm test\n' >"$T/ps.txt"
bash_cmd "$T/wt-a" "pnpm test";        check 'hook and pgrep processes not counted' '[[ $RC == 0 ]]'
printf '99001 node /usr/bin/pnpm test\n' >"$T/ps.txt"
cfg '{"board": ".mjr", "heavy": ["pnpm test"], "heavy_max_jobs": 5, "heavy_max_load": -1, "heavy_min_free_gb": 0}'
bash_cmd "$T/wt-a" "pnpm test";        check 'load over the limit: blocked'       '[[ $RC == 2 && $ERR == *"machine busy"* ]]'
cfg '{"board": ".mjr", "heavy": ["pnpm test"], "heavy_max_jobs": 5, "heavy_max_load": 1000, "heavy_min_free_gb": 1000000}'
bash_cmd "$T/wt-a" "pnpm test";        check 'low memory: blocked'                '[[ $RC == 2 && $ERR == *"low memory"* ]]'
cfg '{"board": ".mjr", "heavy": ["pnpm test"]}'
printf '99001 node /usr/bin/pnpm test\n99002 node /usr/bin/pnpm test\n' >"$T/ps.txt"
bash_cmd "$T/wt-a" "pnpm test";        check 'defaults: max 2 jobs'               '[[ $RC == 2 && $ERR == *"the limit is 2"* ]]'
cfg "$BASECFG"

group "heavy: a command, not a word anywhere"
# One job running and a limit of 1, so every command the hook takes for heavy is blocked.
cfg '{"board": ".mjr", "heavy": ["turbo", "pnpm test", "next build", "playwright", "preflight"], "heavy_max_jobs": 1, "heavy_max_load": 1000, "heavy_min_free_gb": 0}'
printf '99001 node /usr/bin/pnpm test\n' >"$T/ps.txt"
allowed() { bash_cmd "$T/wt-a" "$1"; check "not heavy: $1" '[[ $RC == 0 ]]'; }
blocked() { bash_cmd "$T/wt-a" "$1"; check "heavy: $1" '[[ $RC == 2 ]]'; }
allowed 'echo "pnpm test"'
allowed 'grep -n turbo log.md'
allowed 'cat playwright.config.ts'
allowed 'rg "next build" docs/'
allowed 'echo "- 2026-12-24 10:00 a: ran mjr-preflight, turbo cache" >>log.md'
allowed 'git commit -m "fix the turbo cache key"'
allowed 'ls preflight/ && wc -l turbo.json'
allowed 'python3 /x/bin/preflight_plan.py --json'
allowed 'echo hi >turbo'
blocked 'pnpm test'
blocked 'cd x && pnpm test'
blocked 'FOO=1 BAR=2 pnpm test -- --force'
blocked 'time turbo run build'
blocked 'nice -n 10 pnpm test'
blocked 'timeout 600 pnpm test'
blocked 'env -u X CI=1 turbo run lint'
blocked "bash -c 'turbo run build'"
blocked "sh -lc 'cd x && next build'"
blocked './scripts/preflight.sh'
blocked '/abs/path/scripts/preflight.sh --all'
blocked 'pnpm turbo run test'
blocked 'npx playwright test'
blocked 'pnpm exec playwright test'
blocked 'pnpm run test'
blocked 'pnpm --filter web test'
blocked 'echo $(pnpm test)'
blocked 'echo `turbo run build`'
blocked 'echo hi; next build'
blocked 'git diff | turbo run lint'
blocked '(cd x && turbo run build)'
blocked $'cd x\npnpm test'
blocked 'echo "unclosed quote && pnpm test'
group "heavy: running jobs are processes of a heavy command"
cfg '{"board": ".mjr", "heavy": ["turbo", "playwright", "preflight"], "heavy_max_jobs": 1, "heavy_max_load": 1000, "heavy_min_free_gb": 0}'
printf '99001 grep --color turbo\n99002 vim playwright.config.ts\n99003 tail -f /x/logs/turbo\n99004 less /x/preflight\n' >"$T/ps.txt"
bash_cmd "$T/wt-a" "turbo run build";  check 'grep/vim/tail/less of a heavy word: not jobs' '[[ $RC == 0 ]]'
printf '99001 node /r/node_modules/.bin/turbo run test\n' >"$T/ps.txt"
bash_cmd "$T/wt-a" "turbo run build";  check 'node .bin/turbo: a job'           '[[ $RC == 2 ]]'
printf '99001 bash ./scripts/preflight.sh\n' >"$T/ps.txt"
bash_cmd "$T/wt-a" "turbo run build";  check 'bash preflight.sh: a job'         '[[ $RC == 2 ]]'
printf '99001 node /usr/bin/pnpm exec playwright test\n' >"$T/ps.txt"
bash_cmd "$T/wt-a" "turbo run build";  check 'pnpm exec playwright: a job'      '[[ $RC == 2 ]]'
: >"$T/ps.txt"; cfg "$BASECFG"

group "wait-heavy"
: >"$T/ps.txt"
cli "$T/wt-a" wait-heavy 60;           check 'nothing running: go'                '[[ $RC == 0 && $OUT == *"go."* ]]'
printf '99001 node /usr/bin/pnpm test\n99002 bash ./scripts/preflight.sh\n' >"$T/ps.txt"
cli "$T/wt-a" wait-heavy 0;            check 'full, limit reached: exit 3'        '[[ $RC == 3 && $ERR == *"still waiting"* ]]'
: >"$T/ps.txt"

group "notify"
: >"$T/notify.log"; rm -f "$B/.notify-offset"
run notify "$T/wt-a"
check 'first run: no replay of history'       '[[ ! -s $T/notify.log && -s $B/.notify-offset ]]'
echo "- 2026-12-24 10:00 a: PLANNING plan in proposals/a-1.md" >>"$B/log.md"
run notify "$T/wt-a"
check 'worker PLANNING line pops up'          'grep -q -- "-a mjr -u normal mjr: a PLANNING plan in proposals/a-1.md" "$T/notify.log"'
run notify "$M"
check 'each line pops up once'                '[[ $(wc -l <"$T/notify.log") == 1 ]]'
echo "- 2026-12-24 10:01 lead: DONE something" >>"$B/log.md"
echo "- 2026-12-24 10:02 a: CODING step" >>"$B/log.md"
run notify "$T/wt-a"
check 'lead lines and other states: no popup' '[[ $(wc -l <"$T/notify.log") == 1 ]]'
echo "- 2026-12-24 10:03 b: BLOCKED signing timed out" >>"$B/log.md"
echo "- 2026-12-24 10:04 b: UNDELIVERED READY-TO-COMMIT plan" >>"$B/log.md"
run notify "$T/wt-b"
check 'BLOCKED is critical'                   'grep -q -- "-u critical mjr: b BLOCKED signing timed out" "$T/notify.log"'
check 'UNDELIVERED is critical, says offline' 'grep -q -- "-u critical mjr: b READY-TO-COMMIT (lead offline: open the lead)" "$T/notify.log"'
printf -- "- 2026-12-24 10:05 a: DONE half" >>"$B/log.md"
run notify "$T/wt-a"
check 'half-written line waits'               '! grep -q "DONE half" "$T/notify.log"'
printf ' line\n' >>"$B/log.md"
run notify "$T/wt-a"
check 'then pops up once complete'            'grep -q "mjr: a DONE half line" "$T/notify.log"'
cfg '{"board": ".mjr", "notify": ["DONE"]}'
echo "- 2026-12-24 10:06 a: PLANNING again" >>"$B/log.md"
echo "- 2026-12-24 10:07 a: DONE again" >>"$B/log.md"
run notify "$T/wt-a"
check 'a custom state list replaces the default' '! grep -q "PLANNING again" "$T/notify.log" && grep -q "a DONE again" "$T/notify.log"'
cfg '{"board": ".mjr", "notify": false}'
echo "- 2026-12-24 10:08 a: DONE off" >>"$B/log.md"
run notify "$T/wt-a"
check 'notify false: nothing'                 '! grep -q "DONE off" "$T/notify.log"'
cfg "$BASECFG"
: >"$T/notify.log"
printf -- "- 2026-12-24 11:00 a: DONE after rewrite\n" >"$B/log.md"
run notify "$T/wt-a"
check 'truncated log: read from the start'    'grep -q "DONE after rewrite" "$T/notify.log"'

group "config"
cfg '{"board": ".mjr", "heavy": ["pnpm test"]}'
cli "$M" config
check 'defaults filled in'                    '[[ $RC == 0 && $OUT == *"\"max_workers\": 6"* && $OUT == *"\"launcher\": \"auto\""* && $OUT == *"\"bash_warn\": true"* ]]'
check 'default auto_scope: 6 kinds, not launches' '[[ $OUT == *"\"model_switches\""* && $OUT != *"\"launches\""* && $OUT != *"\"merged_cleanup\""* ]]'
check 'no problems: none listed'              '[[ $OUT != *"problems in"* ]]'
check 'launcher in effect is printed'         '[[ $OUT == *"launcher in effect: "* ]]'
cfg '{"board": ".mjr", "colour": 1, "auto_scope": ["plans", "push", "teleport"], "launcher": "tmux"}'
cli "$M" config
check 'unknown key listed'                    '[[ $OUT == *"unknown key \"colour\""* ]]'
scope_of() { python3 -c 'import json,sys; t=sys.stdin.read(); print(json.loads(t[:t.index("\n}")+2])["auto_scope"])' <<<"$OUT"; }
check 'never-auto item listed and dropped'    '[[ $OUT == *"auto_scope \"push\": never in auto"* && $(scope_of) == "['"'"'plans'"'"']" ]]'
check 'unknown auto kind listed'              '[[ $OUT == *"auto_scope \"teleport\": unknown"* ]]'
check 'bad launcher listed'                   '[[ $OUT == *"launcher \"tmux\""* ]]'
cfg '{"board": ".mjr", "heavy": ["pnpm test"]}'
cli "$M" config set max_workers 4 Tester
check 'lead sets a number'                    '[[ $RC == 0 ]] && python3 -c "import json,sys; c=json.load(open(sys.argv[1])); sys.exit(c[\"max_workers\"] != 4 or c[\"heavy\"] != [\"pnpm test\"])" "$B/config.json"'
check 'CONFIG log line with old and new'      'tail -1 "$B/log.md" | grep -q "lead: CONFIG max_workers 6 → 4 (Tester)"'
cli "$M" config set launcher manual
check 'a bare word is a string'               'grep -q "\"launcher\": \"manual\"" "$B/config.json"'
cli "$M" config set claims.bash_warn false
check 'a dotted key sets one part'            'python3 -c "import json,sys; sys.exit(json.load(open(sys.argv[1]))[\"claims\"] != {\"bash_warn\": False})" "$B/config.json"'
cli "$M" config set auto_scope '["plans","merge_without_green"]'
check 'never-auto item refused'               '[[ $RC == 2 && $ERR == *"merge_without_green"* ]] && ! grep -q merge_without_green "$B/config.json"'
cli "$M" config set launcher tmux;      check 'bad value refused'          '[[ $RC == 2 && $ERR == *"launcher"* ]]'
cli "$M" config set max_workers 0;      check 'max_workers 0 refused'      '[[ $RC == 2 ]]'
cli "$M" config set teleport 1;         check 'unknown key refused'        '[[ $RC == 2 && $ERR == *"unknown key"* ]]'
cli "$T/wt-a" config set max_workers 9; check 'worker may not set config'  '[[ $RC == 2 && $ERR == *"only the lead"* ]] && grep -q "\"max_workers\": 4" "$B/config.json"'
cli "$T/wt-a" config;                   check 'worker may read config'     '[[ $RC == 0 && $OUT == *"\"max_workers\": 4"* ]]'
cfg '{"board": ".mjr", "auto_scope": ["plans"], "max_workers": 3}'
echo auto >"$B/mode.md"
run session-start "$T/wt-a"
check 'auto line names the scope'             '[[ $OUT == *"approves plans and logs why (auto_scope)"* && $OUT != *"commit_plans"* ]]'
printf '#!/bin/sh\nexit 0\n' >"$T/bin/orca"; chmod +x "$T/bin/orca"
run session-start "$M"
check 'lead sees workers and launcher'        '[[ $OUT == *"Workers on the board: 2 of max_workers 3; launcher: orca"* ]]'
rm -f "$T/bin/orca" "$B/mode.md"
cfg '{"board": ".mjr", "launcher": "manual"}'
run session-start "$M";                 check 'explicit launcher wins'     '[[ $OUT == *"launcher: manual"* ]]'
cfg '{"board": ".mjr", "claims": {"bash_warn": false}}'
echo one >"$T/wt-a/src/b/g.ts"
run claims-snapshot "$T/wt-a" "{\"cwd\":\"$T/wt-a\",\"session_id\":\"s3\"}"
check 'bash_warn false: no snapshot written'  '! ls "$(git -C "$T/wt-a" rev-parse --absolute-git-dir)"/mjr-claims-snapshot-* >/dev/null 2>&1'
echo changed >"$T/wt-a/src/b/g.ts"
run claims-check "$T/wt-a" "{\"cwd\":\"$T/wt-a\",\"session_id\":\"s3\"}"
check 'bash_warn false: no warning'           '[[ $RC == 0 && -z $ERR ]]'
git -C "$T/wt-a" checkout -q -- src/b/g.ts
cfg '{"board": ".mjr", "heavy": ["pnpm test"], "machine": {"max_jobs": 1, "max_load": 1000, "min_free_gb": 0}, "heavy_max_jobs": 5}'
printf '99001 node /usr/bin/pnpm test\n' >"$T/ps.txt"
bash_cmd "$T/wt-a" "pnpm test";         check 'machine.* wins over the old keys' '[[ $RC == 2 && $ERR == *"the limit is 1"* ]]'
cfg '{"board": ".mjr", "heavy": ["pnpm test"], "notify": null}'
: >"$T/notify.log"; echo "- 2026-12-24 12:00 a: DONE with null notify" >>"$B/log.md"
run notify "$T/wt-a";                   check 'notify null: the default states' 'grep -q "DONE with null notify" "$T/notify.log"'
: >"$T/ps.txt"; cfg "$BASECFG"

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]

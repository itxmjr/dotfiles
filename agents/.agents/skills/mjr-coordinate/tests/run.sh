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
cfg "{\"board\": \".mjr\", \"lead\": \"$T/wt-c\"}"
cli "$T/wt-c" mode auto
check 'config "lead" path may set it'         '[[ $RC == 0 && $(head -1 "$B/mode.md") == auto ]]'
cli "$M" mode ask
check 'then the main checkout may not'        '[[ $RC == 2 ]]'
cfg "$BASECFG"; rm -f "$B/mode.md"
# review #1, the exact attack: a worker writes a config read first, naming itself lead
mkdir -p "$T/wt-a/.claude"; printf '{"board": ".mjr", "lead": "%s"}\n' "$T/wt-a" >"$T/wt-a/.claude/mjr.json"
cli "$T/wt-a" mode auto
check 'a worker naming itself lead may not set the mode' '[[ $RC == 2 && $ERR == *"only the lead"* && ! -f "$B/mode.md" ]]'
cli "$T/wt-a" config set max_workers 9 x
check '...nor change the config'              '[[ $RC == 2 && $ERR == *"only the lead"* ]]'
cfg "{\"board\": \".mjr\", \"lead\": \"$T/wt-b\"}"
cli "$T/wt-b" mode auto
check 'a lead path naming a registered worker is not trusted' '[[ $RC == 2 && ! -f "$B/mode.md" ]]'
cli "$M" mode auto
check '...and the main checkout stays the lead' '[[ $RC == 0 ]]'
rm -r "$T/wt-a/.claude"; cfg "$BASECFG"; rm -f "$B/mode.md"

group "claims, claims-snapshot, claims-check forward to mjr-claims (the old settings paths)"
C_SUITE="$HERE/../../mjr-claims/tests/run.sh"
if [ -f "$C_SUITE" ]; then
  OUT="$(MJR_HOOK="$S" MJR_VIA_SHIM=1 bash "$C_SUITE" 2>&1)"; RC=$?; ERR=""
  check "mjr-claims' suite through this script: $(tail -1 <<<"$OUT")" '[[ $RC == 0 && $(tail -1 <<<"$OUT") == *" 0 failed" ]]'
else
  bad 'mjr-claims is not next to mjr-coordinate'
fi

group "heavy and wait-heavy forward to mjr-machine (the old settings paths)"
M_SUITE="$HERE/../../mjr-machine/tests/run.sh"
if [ -f "$M_SUITE" ]; then
  OUT="$(MJR_HOOK="$S" MJR_VIA_SHIM=1 bash "$M_SUITE" 2>&1)"; RC=$?; ERR=""
  check "mjr-machine's suite through this script: $(tail -1 <<<"$OUT")" '[[ $RC == 0 && $(tail -1 <<<"$OUT") == *" 0 failed" ]]'
else
  bad 'mjr-machine is not next to mjr-coordinate'
fi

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
cli "$M" config set machine.max_jobs NaN;      check 'NaN refused (review #9a)'      '[[ $RC == 2 ]] && ! grep -q NaN "$B/config.json"'
cli "$M" config set machine.max_load Infinity; check 'Infinity refused'              '[[ $RC == 2 ]] && ! grep -q Infinity "$B/config.json"'
cli "$T/wt-a" config set max_workers 9; check 'worker may not set config'  '[[ $RC == 2 && $ERR == *"only the lead"* ]] && grep -q "\"max_workers\": 4" "$B/config.json"'
cli "$T/wt-a" config;                   check 'worker may read config'     '[[ $RC == 0 && $OUT == *"\"max_workers\": 4"* ]]'
cfg '{"board": ".mjr", "auto_scope": ["plans"], "max_workers": 3}'
echo auto >"$B/mode.md"
run session-start "$T/wt-a"
check 'auto line names the scope'             '[[ $OUT == *"approves plans and logs why (auto_scope)"* && $OUT != *"commit_plans"* ]]'
printf '#!/bin/sh\nexit 0\n' >"$T/bin/orca"; chmod +x "$T/bin/orca"
run session-start "$M"
check 'lead sees workers and launcher'        '[[ $OUT == *"Workers on the board: 2 active of 3 (0 stopped); launcher: orca"* ]]'
rm -f "$T/bin/orca" "$B/mode.md"
# max_workers counts open work only: not STOPPED or DONE (either status form), not under "## Finished"
cp "$B/board.md" "$T/board.saved"; cp "$B/status/a.md" "$T/status-a.saved"
cat >>"$B/board.md" <<EOF
| c | $T/wt-c | w-c | abc1234 | done | nothing |
| d | $T/wt-d | w-d | abc1234 | new | nothing |

## Finished
| worker | worktree | branch | base | state | waiting on |
|---|---|---|---|---|---|
| e | $T/wt-e | w-e | abc1234 | merged | nothing |
EOF
printf '[b] STOPPED w-b@abc1234 base abc1234 (for today)\n' >"$B/status/b.md"
printf 'DONE all merged\n' >"$B/status/c.md"
run session-start "$M"
check 'active = not STOPPED, not DONE, not Finished; no status file = active' '[[ $OUT == *"Workers on the board: 2 active of 3 (1 stopped)"* ]]'
printf 'STOPPED for today (the user); w-a@abc1234\n' >"$B/status/a.md"
run session-start "$M"
check 'a bare "STOPPED ..." status line counts as stopped' '[[ $OUT == *"Workers on the board: 1 active of 3 (2 stopped)"* ]]'
cp "$T/board.saved" "$B/board.md"; cp "$T/status-a.saved" "$B/status/a.md"; rm -f "$B/status/b.md" "$B/status/c.md"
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
cfg '{"board": ".mjr", "heavy": ["pnpm test"], "notify": null}'
: >"$T/notify.log"; echo "- 2026-12-24 12:00 a: DONE with null notify" >>"$B/log.md"
run notify "$T/wt-a";                   check 'notify null: the default states' 'grep -q "DONE with null notify" "$T/notify.log"'
: >"$T/ps.txt"; cfg "$BASECFG"

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]

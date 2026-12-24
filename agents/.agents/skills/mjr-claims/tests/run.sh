#!/usr/bin/env bash
# Tests for mjr-claims' file ownership guard (mjr_claims.py). Touches nothing outside a temp dir: its own git config,
# throwaway repos and board, and fake `ps` / `notify-send` first on PATH. The real board is never read or written.
#   bash tests/run.sh                     # the copy next to this file
#   MJR_HOOK=/path/to/another/copy bash tests/run.sh   # for example mjr-coordinate's mjr_hooks.py, which forwards
set -uo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
S="${MJR_HOOK:-$HERE/../hooks/mjr_claims.py}"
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

group "claims: review fixes"
pre2()  { run claims-snapshot "$T/wt-a" "{\"cwd\":\"$T/wt-a\",\"session_id\":\"s7\",\"tool_use_id\":\"$1\"}"; }
post2() { run claims-check "${2:-$T/wt-a}" "{\"cwd\":\"${2:-$T/wt-a}\",\"session_id\":\"s7\",\"tool_use_id\":\"$1\"}"; }
# 1. every config file is the lead's, also one that does not exist yet; a worker-written "lead" is never trusted
edit "$T/wt-a" "$T/wt-a/.claude/mjr.json"; check '#1 a new .claude/mjr.json from a worker: blocked' '[[ $RC == 2 && $ERR == *"board config"* ]]'
mkdir -p "$T/wt-a/.claude"; printf '{"board": ".mjr", "lead": "%s"}\n' "$T/wt-a" >"$T/wt-a/.claude/mjr.json"
edit "$T/wt-a" "$T/wt-a/.mjr/mode.md";     check '#1 the attack: worker names itself lead, mode.md still blocked' '[[ $RC == 2 && $ERR == *"approval mode"* ]]'
edit "$T/wt-a" "$T/wt-a/.mjr/claims.md";   check '#1 the attack: claims.md still blocked'  '[[ $RC == 2 ]]'
edit "$T/wt-a" "$T/wt-a/.claude/mjr.json"; check '#1 the attack: its own config still blocked' '[[ $RC == 2 ]]'
rm -r "$T/wt-a/.claude"
edit "$M" "$B/mode.md";                    check '#1 the lead keeps the mode'              '[[ $RC == 0 ]]'
# 7. a worker writes only its own board files; nobody edits another checkout
for f in board.md claims.md lead.md briefs/a.md inbox/a.md status/b.md proposals/b-1.md; do
  edit "$T/wt-a" "$T/wt-a/.mjr/$f";         check "#7 worker writes $f: blocked"            '[[ $RC == 2 ]]'
done
for f in status/a.md proposals/a-3.md log.md results/preflight/x/record.json; do
  edit "$T/wt-a" "$T/wt-a/.mjr/$f";         check "#7 worker writes $f: allowed"            '[[ $RC == 0 ]]'
done
edit "$T/wt-c" "$T/wt-c/.mjr/status/c.md"; check '#7 an unregistered checkout writes a status: blocked' '[[ $RC == 2 ]]'
edit "$M" "$B/board.md";                   check '#7 the lead writes board.md: allowed'    '[[ $RC == 0 ]]'
edit "$M" "$B/claims.md";                  check '#7 the lead writes claims.md: allowed'   '[[ $RC == 0 ]]'
edit "$T/wt-a" "$T/wt-b/README.md";        check "#7 a worker edits another worker's worktree: blocked" '[[ $RC == 2 && $ERR == *"another checkout"* ]]'
edit "$T/wt-a" "$M/README.md";             check "#7 a worker edits the lead's checkout: blocked" '[[ $RC == 2 ]]'
edit "$M" "$T/wt-a/README.md";             check "#7 the lead edits a worker's worktree: blocked" '[[ $RC == 2 ]]'
edit "$T/wt-a" "/tmp/mjr-su-outside.txt";  check '#7 a path outside every checkout: allowed' '[[ $RC == 0 ]]'
# 5 + R1. a change of a lead file seen from a worker always warns (no file a worker writes can prove the lead
# made it), and the warning never says "put it back"
pre2 u5; echo auto >"$B/mode.md"; echo "- 2026-12-24 12:00 lead: MODE ask → auto (x)" >>"$B/log.md"; post2 u5
check '#5/R1 a mode change with a MODE log line: still warned, gently' '[[ $RC == 2 && $ERR == *"If the lead just changed them, there is nothing to do"* && $ERR != *"Put back"* ]]'
pre2 u6; echo "- 2026-12-24 12:01 lead: MODE auto → ask (fake)" >>"$B/log.md"; echo ask >"$B/mode.md"
printf '{"board": ".mjr", "claims": {"bash_warn": false}}\n' >"$B/config.json"; post2 u6
check 'R1 the attack: a fake MODE line, then mode.md and config.json changed: warned' '[[ $RC == 2 && $ERR == *"mode.md"* && $ERR == *"config.json"* ]]'
check 'R1 ...and logged as CLAIMS-WARN'                   'tail -1 "$B/log.md" | grep -q "CLAIMS-WARN"'
cfg "$BASECFG"; rm -f "$B/mode.md"
# 6. a Bash command that commits another worker's file is caught; merged base work is not this command's
pre2 u7; echo sneaky >>"$T/wt-a/src/b/g.ts"; git -C "$T/wt-a" commit -qam sneaky; post2 u7
check "#6 committing another worker's file: warned"      '[[ $RC == 2 && $ERR == *"src/b/g.ts"* ]]'
pre2 u8; echo own >>"$T/wt-a/src/a/f.ts"; git -C "$T/wt-a" commit -qam own; post2 u8
check '#6 committing your own file: silent'               '[[ $RC == 0 ]]'
mkdir -p "$M/src/b"; echo base >"$M/src/b/from-base.ts"; git -C "$M" add src/b/from-base.ts; git -C "$M" commit -qm base
pre2 u9; git -C "$T/wt-a" merge -q --no-edit main; post2 u9
check '#6 merging the base (their merged work): silent'   '[[ $RC == 0 ]]'
# 8. two Bash calls at once in one session keep their own snapshots
pre2 u10; pre2 u11; post2 u10
echo parallel >>"$T/wt-a/src/b/g.ts"; post2 u11
check '#8 the second of two parallel calls is still checked' '[[ $RC == 2 && $ERR == *"src/b/g.ts"* ]]'
git -C "$T/wt-a" checkout -q -- src/b/g.ts
# 9c. rows written ./dir/ or as an absolute path under a checkout still match
printf '| ./lib2/ | b | 2026-12-24 |\n| %s/abs2/ | b | 2026-12-24 |\n' "$M" >>"$B/claims.md"
edit "$T/wt-a" "$T/wt-a/lib2/x.ts";        check '#9c a ./lib2/ row matches'               '[[ $RC == 2 && $ERR == *"\"b\""* ]]'
edit "$T/wt-a" "$T/wt-a/abs2/x.ts";        check '#9c an absolute row under a checkout matches' '[[ $RC == 2 && $ERR == *"\"b\""* ]]'

if [ -z "${MJR_VIA_SHIM:-}" ]; then
  group "claims: the short mode names"
  run snapshot "$T/wt-a" "{\"cwd\":\"$T/wt-a\",\"session_id\":\"s9\"}"; echo short >"$T/wt-a/src/b/g.ts"
  run check "$T/wt-a" "{\"cwd\":\"$T/wt-a\",\"session_id\":\"s9\"}"
  check 'snapshot / check: same as claims-snapshot / claims-check' '[[ $RC == 2 && $ERR == *"src/b/g.ts (claimed by \"b\")"* ]]'
  git -C "$T/wt-a" checkout -q -- src/b/g.ts

  group "claims: without a board (claims.file, locked rows)"
  P="$T/solo"; mkdir -p "$P/.claude" "$P/gen" && git -C "$P" init -q
  echo one >"$P/gen/out.ts"; echo one >"$P/app.ts"; git -C "$P" add . && git -C "$P" commit -q -m files
  printf '| path or glob | worker | since |\n|---|---|---|\n| gen/ | locked | 2026-12-24 |\n| vendor/*.js | locked | 2026-12-24 |\n' >"$P/claims.md"
  echo '{"claims": {"file": "claims.md"}}' >"$P/.claude/mjr.json"
  edit "$P" "$P/gen/out.ts";       check 'no board: a locked folder is blocked'   '[[ $RC == 2 && $ERR == *"locked (claims.md)"* && $ERR == *"Ask the user first."* && $ERR != *"lead"* ]]'
  edit "$P" "$P/vendor/lib.js";    check 'no board: a locked glob is blocked'     '[[ $RC == 2 ]]'
  edit "$P" "$P/app.ts";           check 'no board: unclaimed is allowed'         '[[ $RC == 0 ]]'
  edit "$P" "$P/.claude/mjr.json"; check 'no board: the main checkout may edit the config' '[[ $RC == 0 ]]'
  run snapshot "$P" "{\"cwd\":\"$P\",\"session_id\":\"s10\"}"; echo two >"$P/gen/out.ts"
  run check "$P" "{\"cwd\":\"$P\",\"session_id\":\"s10\"}"
  check 'no board: Bash change to a locked file warned' '[[ $RC == 2 && $ERR == *"gen/out.ts (locked)"* && $ERR == *"ask the user first"* ]]'
  echo '{}' >"$P/.claude/mjr.json"
  edit "$P" "$P/gen/out.ts";       check 'no board and no claims.file: nothing'   '[[ $RC == 0 ]]'
  N2="$T/none"; mkdir -p "$N2" && git -C "$N2" init -q
  edit "$N2" "$N2/x.ts";           check 'no config: nothing'                     '[[ $RC == 0 ]]'
fi

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]

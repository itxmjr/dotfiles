#!/usr/bin/env bash
# Tests for mjr-machine's heavy-job guard (mjr_machine.py). Touches nothing outside a temp dir: its own git config,
# a throwaway repo with only a config (no board), and a fake `ps` first on PATH, so the real process list and the
# machine's load never decide a result (the limits are set through the config).
#   bash tests/run.sh
#   MJR_HOOK=/path/to/another/copy bash tests/run.sh   # for example mjr-coordinate's mjr_hooks.py, which forwards
set -uo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
S="${MJR_HOOK:-$HERE/../hooks/mjr_machine.py}"
T="$(mktemp -d /tmp/mjr-su-test.XXXXXX)"
trap 'rm -rf "$T"' EXIT
export T GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
printf '[user]\n\tname = Test\n\temail = test@example.invalid\n[commit]\n\tgpgsign = false\n[init]\n\tdefaultBranch = main\n' >"$GIT_CONFIG_GLOBAL"
mkdir -p "$T/bin"
printf '#!/bin/sh\necho "    PID COMMAND"\ncat "$T/ps.txt" 2>/dev/null\n' >"$T/bin/ps"
chmod +x "$T/bin/ps"
export PATH="$T/bin:$PATH"
: >"$T/ps.txt"

pass=0 fail=0
ok()    { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad()   { fail=$((fail + 1)); printf '  FAIL %s\n' "$1"; printf '       rc=%s out=%s err=%s\n' "$RC" "${OUT:0:300}" "${ERR:0:300}"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
group() { printf '\n%s\n' "$1"; }
run() {
  local mode="$1" dir="$2" json="${3-}"
  [ -n "$json" ] || json="{\"cwd\":\"$dir\"}"
  OUT="$(printf '%s' "$json" | python3 -I -B "$S" "$mode" 2>"$T/err")"; RC=$?; ERR="$(cat "$T/err")"
}
cli() {
  local dir="$1"; shift
  OUT="$(cd "$dir" && python3 -I -B "$S" "$@" </dev/null 2>"$T/err")"; RC=$?; ERR="$(cat "$T/err")"
}
bash_cmd() { run heavy "$1" "$(python3 -c 'import json,sys; print(json.dumps({"cwd": sys.argv[1], "tool_name": "Bash", "tool_input": {"command": sys.argv[2]}}))' "$1" "$2")"; }

# A repo with no board: only .claude/mjr.json (the first config the hook reads).
W="$T/repo"; mkdir -p "$W/.claude" && git -C "$W" init -q && git -C "$W" commit -q --allow-empty -m init
cfg() { printf '%s\n' "$1" >"$W/.claude/mjr.json"; }
BASECFG='{"heavy": ["pnpm test", "preflight.sh"], "heavy_max_jobs": 2, "heavy_max_load": 1000, "heavy_min_free_gb": 0}'
cfg "$BASECFG"

group "no config, no heavy list"
N="$T/plain"; mkdir -p "$N" && git -C "$N" init -q
printf '99001 node /usr/bin/pnpm test\n99002 node /usr/bin/pnpm test\n99003 node /usr/bin/pnpm test\n' >"$T/ps.txt"
bash_cmd "$N" "pnpm test";             check 'no config: allowed'                 '[[ $RC == 0 ]]'
mkdir -p "$N/.mjr" && echo '{"board": ".mjr"}' >"$N/.mjr/config.json"
bash_cmd "$N" "pnpm test";             check 'config without heavy: allowed'      '[[ $RC == 0 ]]'
echo '{"heavy": ["pnpm test"]}' >"$N/.mjr/config.json"
bash_cmd "$N" "pnpm test";             check '.mjr/config.json is read too'       '[[ $RC == 2 ]]'
: >"$T/ps.txt"

group "heavy"
bash_cmd "$W" "ls -la";           check 'not heavy: allowed'                 '[[ $RC == 0 ]]'
bash_cmd "$W" "pnpm test";        check 'heavy, nothing running: allowed'    '[[ $RC == 0 ]]'
printf '99001 node /usr/bin/pnpm test\n' >"$T/ps.txt"
bash_cmd "$W" "pnpm test";        check 'one running, room for one more'     '[[ $RC == 0 ]]'
printf '99001 node /usr/bin/pnpm test\n99002 bash ./scripts/preflight.sh\n' >"$T/ps.txt"
bash_cmd "$W" "pnpm test"
check 'at the job limit: blocked'             '[[ $RC == 2 && $ERR == *"2 heavy job(s) running, the limit is 2"* ]]'
check 'block lists the running jobs'          '[[ $ERR == *"99001 node /usr/bin/pnpm test"* && $ERR == *"99002 bash ./scripts/preflight.sh"* ]]'
check 'block gives the wait-heavy command'    '[[ $ERR == *"wait-heavy && <your command>"* ]]'
bash_cmd "$W" "./scripts/preflight.sh"; check 'other heavy entry: blocked'   '[[ $RC == 2 ]]'
bash_cmd "$W" 'pgrep -f "pnpm test"';   check 'pgrep escape: allowed'        '[[ $RC == 0 ]]'
bash_cmd "$W" "python3 -I -B $S wait-heavy && pnpm test"; check 'wait-heavy escape: allowed' '[[ $RC == 0 ]]'
printf '99001 node /usr/bin/pnpm test\n99003 python3 /x/mjr_hooks.py wait-heavy pnpm test\n99004 pgrep -f pnpm test\n' >"$T/ps.txt"
bash_cmd "$W" "pnpm test";        check 'hook and pgrep processes not counted' '[[ $RC == 0 ]]'
printf '99001 node /usr/bin/pnpm test\n' >"$T/ps.txt"
cfg '{"heavy": ["pnpm test"], "heavy_max_jobs": 5, "heavy_max_load": -1, "heavy_min_free_gb": 0}'
bash_cmd "$W" "pnpm test";        check 'load over the limit: blocked'       '[[ $RC == 2 && $ERR == *"machine busy"* ]]'
cfg '{"heavy": ["pnpm test"], "heavy_max_jobs": 5, "heavy_max_load": 1000, "heavy_min_free_gb": 1000000}'
bash_cmd "$W" "pnpm test";        check 'low memory: blocked'                '[[ $RC == 2 && $ERR == *"low memory"* ]]'
cfg '{"heavy": ["pnpm test"]}'
printf '99001 node /usr/bin/pnpm test\n99002 node /usr/bin/pnpm test\n' >"$T/ps.txt"
bash_cmd "$W" "pnpm test";        check 'defaults: max 2 jobs'               '[[ $RC == 2 && $ERR == *"the limit is 2"* ]]'
cfg "$BASECFG"

group "heavy: a command, not a word anywhere"
# One job running and a limit of 1, so every command the hook takes for heavy is blocked.
cfg '{"heavy": ["turbo", "pnpm test", "next build", "playwright", "preflight"], "heavy_max_jobs": 1, "heavy_max_load": 1000, "heavy_min_free_gb": 0}'
printf '99001 node /usr/bin/pnpm test\n' >"$T/ps.txt"
allowed() { bash_cmd "$W" "$1"; check "not heavy: $1" '[[ $RC == 0 ]]'; }
blocked() { bash_cmd "$W" "$1"; check "heavy: $1" '[[ $RC == 2 ]]'; }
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
group "heavy: review fixes (# in a word, shell forms, wrappers, quoted and heredoc text)"
blocked 'echo done#1 && turbo run build'
blocked 'curl -s http://localhost/#top >/dev/null; pnpm test'
blocked 'bash scripts/preflight.sh'
blocked 'sh ./scripts/preflight.sh --fast'
blocked 'bash -e -o pipefail scripts/preflight.sh'
blocked '{ pnpm test; }'
blocked 'if true; then pnpm test; fi'
blocked 'for p in a b; do pnpm test; done'
blocked 'while false; do :; done; ! pnpm test'
blocked 'time -p pnpm test'
blocked 'env -i pnpm test'
blocked 'env -u HOME CI=1 pnpm test'
blocked 'sudo -i pnpm test'
blocked 'sudo -u someone pnpm test'
blocked 'pnpm -w test'
blocked 'taskset 0x3 pnpm test'
blocked 'taskset -c 0,1 pnpm test'
blocked 'chrt -r 10 turbo run build'
blocked 'nice -n 5 -- pnpm test'
blocked 'echo "$(pnpm test)"'
blocked $'cat <<EOF >notes.txt\nhello\nEOF\npnpm test'
allowed "git commit -m 'run \`pnpm test\` first'"
allowed "echo '\$(turbo run build)'"
allowed $'git commit -m "$(cat <<\'EOF\'\nfix: speed up `pnpm test`\n\nturbo run build is faster\nEOF\n)"'
allowed $'git commit -F - <<EOF\nturbo cache now shared\npnpm test passes\nEOF'
allowed $'gh pr create --title x --body-file - <<EOF\n| preflight | pass |\n| pnpm test | 412 passed |\nEOF'
allowed $'cat <<-EOF\n\tpnpm test\n\tEOF'
allowed '# pnpm test'
allowed 'ls   # then pnpm test'
allowed 'git log --grep "#123 pnpm test"'
blocked $'echo "<<EOF"\npnpm test\nEOF'
blocked $'cat <<< hi\npnpm test'
blocked $'cat <<EOF\npnpm test'
blocked $'cat <<EOF\n$(pnpm test)\nEOF'
blocked $'cat <<EOF\nsee `turbo run build`\nEOF'
blocked $'cat <<EOF >a; cat <<END >b\nx\nEOF\n$(pnpm test)\nEND'
blocked 'env -S "pnpm test"'
blocked 'env --split-string="pnpm test --force"'
blocked 'env -S"pnpm test"'
allowed $'cat <<\'EOF\'\n$(pnpm test)\nEOF'
allowed $'cat <<"EOF"\n`turbo run build`\nEOF'
allowed $'cat <<\\EOF\n$(pnpm test)\nEOF'
allowed $'cat <<EOF\nplain pnpm test mention\nEOF'
allowed 'env -S "ls -la"'
group "heavy: running jobs are processes of a heavy command"
cfg '{"heavy": ["turbo", "playwright", "preflight"], "heavy_max_jobs": 1, "heavy_max_load": 1000, "heavy_min_free_gb": 0}'
printf '99001 grep --color turbo\n99002 vim playwright.config.ts\n99003 tail -f /x/logs/turbo\n99004 less /x/preflight\n' >"$T/ps.txt"
bash_cmd "$W" "turbo run build";  check 'grep/vim/tail/less of a heavy word: not jobs' '[[ $RC == 0 ]]'
printf '99001 node /r/node_modules/.bin/turbo run test\n' >"$T/ps.txt"
bash_cmd "$W" "turbo run build";  check 'node .bin/turbo: a job'           '[[ $RC == 2 ]]'
printf '99001 bash ./scripts/preflight.sh\n' >"$T/ps.txt"
bash_cmd "$W" "turbo run build";  check 'bash preflight.sh: a job'         '[[ $RC == 2 ]]'
printf '99001 node /usr/bin/pnpm exec playwright test\n' >"$T/ps.txt"
bash_cmd "$W" "turbo run build";  check 'pnpm exec playwright: a job'      '[[ $RC == 2 ]]'
: >"$T/ps.txt"; cfg "$BASECFG"

group "wait-heavy"
: >"$T/ps.txt"
cli "$W" wait-heavy 60;           check 'nothing running: go'                '[[ $RC == 0 && $OUT == *"go."* ]]'
printf '99001 node /usr/bin/pnpm test\n99002 bash ./scripts/preflight.sh\n' >"$T/ps.txt"
cli "$W" wait-heavy 0;            check 'full, limit reached: exit 3'        '[[ $RC == 3 && $ERR == *"still waiting"* ]]'
cli "$W" wait-heavy 5m;           check 'bad max_seconds: exit 2, no go'     '[[ $RC == 2 && $ERR == *"max_seconds"* && $OUT != *"go."* ]]'
OUT="$(cd "$W" && timeout 20 python3 -I -B "$S" wait-heavy nan </dev/null 2>&1)"; RC=$?; ERR="$OUT"
check 'nan max_seconds: exit 2 (it used to wait forever)' '[[ $RC == 2 ]]'
cfg '{"heavy": ["pnpm test", "preflight.sh"], "machine": {"max_jobs": NaN, "max_load": 1000, "min_free_gb": 0}}'
bash_cmd "$W" "pnpm test";        check 'max_jobs NaN: the default 2 holds'  '[[ $RC == 2 && $ERR == *"the limit is 2"* ]]'
cfg '{"heavy": ["pnpm test", "preflight.sh"], "machine": {"max_jobs": 2, "max_load": Infinity, "min_free_gb": -Infinity}}'
printf '99001 node /usr/bin/pnpm test\n' >"$T/ps.txt"
bash_cmd "$W" "pnpm test";        check 'Infinity limits: defaults, no crash' '[[ $RC == 0 || $ERR == *"heavy"* ]]'
cfg "$BASECFG"
: >"$T/ps.txt"

group "machine limits"
cfg '{"heavy": ["pnpm test"], "machine": {"max_jobs": 1, "max_load": 1000, "min_free_gb": 0}, "heavy_max_jobs": 5}'
printf '99001 node /usr/bin/pnpm test\n' >"$T/ps.txt"
bash_cmd "$W" "pnpm test";         check 'machine.* wins over the old keys' '[[ $RC == 2 && $ERR == *"the limit is 1"* ]]'
: >"$T/ps.txt"

group "machine limits: machine.* first, then the old keys"
cfg '{"heavy": ["pnpm test"], "machine": {"max_jobs": 3}, "heavy_max_jobs": 1, "heavy_max_load": 1000, "heavy_min_free_gb": 0}'
printf '99001 node /usr/bin/pnpm test\n99002 node /usr/bin/pnpm test\n' >"$T/ps.txt"
bash_cmd "$W" "pnpm test";             check 'machine.max_jobs 3 beats heavy_max_jobs 1' '[[ $RC == 0 ]]'
cfg '{"heavy": ["pnpm test"], "heavy_max_jobs": 1, "heavy_max_load": 1000, "heavy_min_free_gb": 0}'
bash_cmd "$W" "pnpm test";             check 'old key alone still read'           '[[ $RC == 2 && $ERR == *"the limit is 1"* ]]'
: >"$T/ps.txt"; cfg "$BASECFG"

if [ -z "${MJR_VIA_SHIM:-}" ]; then
  group "status"
  printf '99001 node /usr/bin/pnpm test\n' >"$T/ps.txt"
  cli "$W" status
  check 'status: may start, with the job'      '[[ $RC == 0 && $OUT == *"a heavy job may start"* && $OUT == *"99001 node /usr/bin/pnpm test"* ]]'
  printf '99001 node /usr/bin/pnpm test\n99002 bash ./scripts/preflight.sh\n' >"$T/ps.txt"
  cli "$W" status
  check 'status: must wait at the limit'       '[[ $OUT == *"a heavy job must wait"* && $OUT == *"the limit is 2"* ]]'
  : >"$T/ps.txt"
  cli "$W" status
  check 'status: nothing running'              '[[ $OUT == *"no heavy job running"* ]]'
  bash_cmd "$W" "pnpm test"
  printf '99001 node /usr/bin/pnpm test\n99002 bash ./scripts/preflight.sh\n' >"$T/ps.txt"
  bash_cmd "$W" "pnpm test"
  check 'block names this script for wait-heavy' '[[ $ERR == *"mjr_machine.py\" wait-heavy"* ]]'
  : >"$T/ps.txt"
fi

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]

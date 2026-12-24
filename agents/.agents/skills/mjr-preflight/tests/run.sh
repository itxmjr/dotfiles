#!/usr/bin/env bash
# Tests for the preflight planner's saved-runs folder (preflight_plan.py). Touches nothing outside a temp dir.
#   bash tests/run.sh
set -uo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
P="${MJR_PLANNER:-$HERE/../bin/preflight_plan.py}"
T="$(mktemp -d /tmp/mjr-su-test.XXXXXX)"
trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
printf '[user]\n\tname = Test\n\temail = test@example.invalid\n[commit]\n\tgpgsign = false\n[init]\n\tdefaultBranch = main\n' >"$GIT_CONFIG_GLOBAL"

pass=0 fail=0
ok()    { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad()   { fail=$((fail + 1)); printf '  FAIL %s\n' "$1"; printf '       out=%s\n' "${OUT:0:400}"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
plan()  { OUT="$(python3 -I -B "$P" --root "$1" --base main 2>&1)"; }

R="$T/repo"; mkdir -p "$R" && git -C "$R" init -q && echo x >"$R/a.txt" && git -C "$R" add a.txt && git -C "$R" commit -q -m init
GD="$(git -C "$R" rev-parse --absolute-git-dir)"
HEAD7="$(git -C "$R" rev-parse --short=8 HEAD)"
saved() {  # saved <runs dir>: a green run of job "all" on HEAD
  mkdir -p "$1/20261224T100000Z-$HEAD7"
  printf '{"sha": "%s", "dirty": false, "clean": true, "base": "main", "jobs": {"all": "pass"}, "rows": {"all": ["| All | x | pass |"]}}\n' \
    "$(git -C "$R" rev-parse HEAD)" >"$1/20261224T100000Z-$HEAD7/record.json"
}

printf '\nsaved-runs folder\n'
plan "$R"
check 'no config: <git-dir>/preflight, printed'      '[[ $OUT == *"saved runs: $GD/preflight)"* ]]'
saved "$GD/preflight"; plan "$R"
check 'no config: a run there is reused'            '[[ $OUT == *"REUSE"* ]]'
mkdir -p "$R/.mjr"; printf '.mjr\n' >>"$GD/info/exclude"; echo '{"board": ".mjr"}' >"$R/.mjr/config.json"
plan "$R"
check 'board: <board>/results/preflight'            '[[ $OUT == *"saved runs: $R/.mjr/results/preflight)"* && $OUT == *"RUN"* ]]'
saved "$R/.mjr/results/preflight"; plan "$R"
check 'board: a run there is reused'                '[[ $OUT == *"REUSE"* ]]'
echo '{"board": ".mjr", "preflight": {"runs": "elsewhere"}}' >"$R/.mjr/config.json"
plan "$R"
check 'preflight.runs wins, from the repo root'     '[[ $OUT == *"saved runs: $R/elsewhere)"* ]]'
echo '{"board": "no-such-dir"}' >"$R/.mjr/config.json"
plan "$R"
check 'board folder missing: <git-dir>/preflight'   '[[ $OUT == *"saved runs: $GD/preflight)"* ]]'
OUT="$(python3 -I -B "$P" --root "$R" --base main --runs "$T/given" 2>&1)"
check '--runs still overrides'                      '[[ $OUT == *"saved runs: $T/given)"* ]]'

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]

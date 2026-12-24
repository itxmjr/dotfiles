#!/usr/bin/env bash
# Scratch tests for mjr-chief. Touches nothing outside a temp dir: its own chief config (MJR_CHIEF_CONFIG),
# its own board and git config. The real board is never read or written.
#   bash tests/run.sh
set -uo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
S="$HERE/../hooks/mjr_chief.py"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export MJR_CHIEF_CONFIG="$T/chief.json" GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
printf '[user]\n\tname = Test\n\temail = test@example.invalid\n[commit]\n\tgpgsign = false\n[init]\n\tdefaultBranch = main\n' >"$GIT_CONFIG_GLOBAL"

pass=0 fail=0
ok()   { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad()  { fail=$((fail + 1)); printf '  FAIL %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
group() { printf '\n%s\n' "$1"; }
C()    { local d="$1"; shift; (cd "$d" && python3 -I "$S" "$@"); }
hook() { printf '{"cwd":"%s","hook_event_name":"SessionStart"}' "$1" | python3 -I "$S" "$2"; }
repo() { mkdir -p "$T/$1" && git -C "$T/$1" init -q && git -C "$T/$1" commit -q --allow-empty -m init; }
nhooks() { local n; n=$(grep -c 'mjr-chief/hooks/mjr_chief.py' "$1/.claude/settings.local.json" 2>/dev/null); echo "${n:-0}"; }

HOME_DIR="$T/home"; B="$T/board"
mkdir -p "$HOME_DIR" "$B/inbox" "$B/status" "$B/campaigns"
echo chief >"$B/chief.md"; : >"$B/log.md"
TODAY=$(date +%F); SOON=$(date -d '+2 days' +%F); LATE=$(date -d '-1 day' +%F); FAR=$(date -d '+30 days' +%F)
cat >"$B/goals.md" <<EOF
# Goals
| # | track | next step | who | date |
|---|---|---|---|---|
| 1 | quiz | do it | J | $SOON |
| 2 | old | overdue thing | J | $LATE |
| 3 | later | far away | C | $FAR |
| 4 | habit | daily | J | daily |
EOF
cat >"$B/campaigns/showcase.md" <<'EOF'
| repo | lead | state | PR | date |
|---|---|---|---|---|
| lazydot | none | WORKING | - | - |
| repovitae | none | DONE | #3 | - |
EOF

for r in alpha beta plain; do repo "$r"; done
A="$T/alpha" BE="$T/beta" P="$T/plain"
# alpha has its own local settings that must survive enroll and leave
mkdir -p "$A/.claude"
echo '{"permissions": {"allow": ["Bash(ls)"]}, "hooks": {"SessionStart": [{"hooks": [{"type": "command", "command": "echo other"}]}]}}' >"$A/.claude/settings.local.json"
echo '.claude/settings.local.json' >>"$A/.git/info/exclude"
# beta runs an mjr-coordinate board with one worker worktree that shares .mjr
mkdir -p "$BE/.mjr"
echo '{"board": ".mjr", "base": "main"}' >"$BE/.mjr/config.json"; : >"$BE/.mjr/board.md"
echo '.mjr/' >>"$BE/.git/info/exclude"
git -C "$BE" worktree add -q -b w1 "$T/beta-w1" >/dev/null 2>&1
ln -s "$BE/.mjr" "$T/beta-w1/.mjr"

group "0. no config: silent"
check "chief-start prints nothing" '[ -z "$(hook "$HOME_DIR" chief-start)" ]'
check "lead-start prints nothing" '[ -z "$(hook "$A" lead-start)" ]'
check "send refused" '! echo body | C "$A" send --to alpha --title t --info 2>/dev/null'
printf '{"board": "%s", "home": "%s"}\n' "$B" "$HOME_DIR" >"$MJR_CHIEF_CONFIG"

group "1. enroll"
check "bad name refused" '! C "$A" enroll --name Alpha --lead a-lead 2>/dev/null'
check "a non-repo is refused" '! C "$T/home" enroll --name home --lead x 2>/dev/null'
check "a worker worktree is refused" '! C "$T/beta-w1" enroll --name beta --lead beta-lead 2>/dev/null'
C "$A" enroll --name alpha --lead alpha-lead --private-words "secretco" >/dev/null
C "$BE" enroll --name beta --lead beta-lead >/dev/null
C "$P" enroll --name plain --lead plain-lead >/dev/null
check "key written" '[ "$(python3 -c "import json;print(json.load(open(\"$A/.mjr/chief.json\"))[\"name\"])")" = alpha ]'
check "hook added once, other hook kept" '[ "$(nhooks "$A")" = 1 ] && grep -q "echo other" "$A/.claude/settings.local.json"'
check "enroll twice keeps one hook" 'C "$A" enroll --name alpha --lead alpha-lead2 --private-words secretco >/dev/null && [ "$(nhooks "$A")" = 1 ]'
check "leads.md has 3 rows and the new lead name" '[ "$(grep -c "^| [a-z]* | /" "$B/leads.md")" = 3 ] && grep -q "| alpha-lead2 |" "$B/leads.md"'
check "key and settings git-ignored" '[ -z "$(git -C "$P" status --porcelain)" ]'
check "other name on an enrolled project refused" '! C "$A" enroll --name other --lead x 2>/dev/null'
check "log line" 'grep -q "alpha-lead: ENROLLED alpha" "$B/log.md"'

group "2. send"
check "needs --approved or --info" '! echo body | C "$HOME_DIR" send --to alpha --title t 2>/dev/null'
check "not both" '! echo body | C "$HOME_DIR" send --to alpha --title t --info --approved "Sam, x" 2>/dev/null'
check "empty body refused" '! echo "" | C "$HOME_DIR" send --to alpha --title t --info 2>/dev/null'
check "email refused" '! echo "write to a@b.co" | C "$HOME_DIR" send --to alpha --title t --info 2>/dev/null'
check "token refused" '! echo "key gh""p_$(printf %036d 7)" | C "$HOME_DIR" send --to alpha --title t --info 2>/dev/null'
check "pipe in title refused" '! echo b | C "$HOME_DIR" send --to alpha --title "a|b" --info 2>/dev/null'
check "long path with digits allowed" 'echo body | C "$HOME_DIR" send --to plain --title t --approved "Sam, 2026-12-21, proposals/4-engine-and-fyp-scope.md" >/dev/null'
check "long key-like string refused" '! echo "key $(printf "ab12%.0s" $(seq 9))" | C "$HOME_DIR" send --to alpha --title t --info 2>/dev/null'
check "paths allowed" 'echo "see /home/x/dev/hq/campaigns/showcase.md" | C "$HOME_DIR" send --to alpha --title "first task" --approved "Sam, 2026-12-21, proposals/4.md" >/dev/null'
echo "just so you know" | C "$HOME_DIR" send --to alpha --title "fyi" --info >/dev/null
check "newest on top, numbered" '[ "$(grep -m1 "^## #" "$B/inbox/alpha.md")" = "## #2 $TODAY fyi" ]'
check "one header" '[ "$(grep -c "^# Inbox" "$B/inbox/alpha.md")" = 1 ]'
check "approved line kept" 'grep -q "^approved: Sam, 2026-12-21, proposals/4.md" "$B/inbox/alpha.md"'
check "tells which lead to message" 'echo x | C "$HOME_DIR" send --to beta --title b1 --info | grep -q "SendMessage to \"beta-lead\""'

group "3. lead-start"
out=$(hook "$A" lead-start)
check "shows both alpha items" 'grep -q "## #1" <<<"$out" && grep -q "## #2" <<<"$out"'
check "says the yes rule (default: the user)" 'grep -q "a task the user approved" <<<"$out" && grep -q "still needs the user'"'"'s yes" <<<"$out"'
printf '{"board": "%s", "home": "%s", "user_name": "Sam"}\n' "$B" "$HOME_DIR" >"$MJR_CHIEF_CONFIG"
check "user_name names the user" 'hook "$A" lead-start | grep -q "a task Sam approved.*still needs Sam'"'"'s yes"'
hint=$(echo b | C "$HOME_DIR" send --to alpha --title t 2>&1)
check "user_name in the send hint" 'grep -q "approved \"Sam, <date>" <<<"$hint"'
printf '{"board": "%s", "home": "%s"}\n' "$B" "$HOME_DIR" >"$MJR_CHIEF_CONFIG"
check "names the chief" 'grep -q "chief session is \"chief\"" <<<"$out"'
check "beta lead sees its item" 'hook "$BE" lead-start | grep -q "b1"'
check "beta worker worktree is silent" '[ -z "$(hook "$T/beta-w1" lead-start)" ]'
git -C "$P" worktree add -q -b pw "$T/plain-w1" >/dev/null 2>&1 && ln -s "$P/.mjr" "$T/plain-w1/.mjr"
echo x | C "$HOME_DIR" send --to plain --title p1 --info >/dev/null
check "plain lead sees its item" 'hook "$P" lead-start | grep -q "p1"'
check "worktree of a project without a board is silent" '[ -z "$(hook "$T/plain-w1" lead-start)" ]'
check "subfolder of alpha still works" 'mkdir -p "$A/sub" && hook "$A/sub" lead-start | grep -q "## #1"'

group "4. ack"
check "unknown item refused" '! C "$A" ack 9 2>/dev/null'
C "$A" ack 1 >/dev/null; C "$A" ack 1 >/dev/null
check "one PICKED-UP line" '[ "$(grep -c "alpha-lead: PICKED-UP #1" "$B/log.md")" = 1 ]'
out=$(hook "$A" lead-start)
check "#1 no longer shown, #2 still" '! grep -q "## #1" <<<"$out" && grep -q "## #2" <<<"$out"'
C "$A" ack 2 >/dev/null
check "no items: only the enrolled line" '! hook "$A" lead-start | grep -q "inbox item"'

group "5. status"
check "private word refused" '! C "$A" status --state WORKING --done "talked to SecretCo" --next n 2>/dev/null'
check "pipe refused" '! C "$A" status --state WORKING --done "a|b" --next n 2>/dev/null'
check "bad state refused" '! C "$A" status --state MAYBE --done d --next n 2>/dev/null'
check "not enrolled refused" '! C "$T/home" status --state IDLE --done d --next n 2>/dev/null'
C "$A" status --state READY --done "PR 3 up" --next "merge" --need "yes to merge" >/dev/null
check "first line is the state" '[ "$(head -c5 "$B/status/alpha.md")" = READY ]'
check "log line" 'grep -q "alpha-lead: READY PR 3 up" "$B/log.md"'
check "prints the message for chief" 'C "$A" status --state READY --done "PR 3 up" --next merge | grep -q "SendMessage to \"chief\""'

group "6. chief-start and report"
out=$(hook "$HOME_DIR" chief-start)
check "statuses listed" 'grep -q "alpha .*READY" <<<"$out" && grep -q "beta .*no status yet | 1 | beta-lead" <<<"$out"'
check "goal due soon and overdue shown" 'grep -q "#1 quiz" <<<"$out" && grep -q "OVERDUE #2 old" <<<"$out"'
check "far and daily goals not shown" '! grep -q "#3 later" <<<"$out" && ! grep -q "habit" <<<"$out"'
check "open campaign row only" 'grep -q "showcase: lazydot" <<<"$out" && ! grep -q "repovitae" <<<"$out"'
check "also in the board dir" 'hook "$B" chief-start | grep -q "Projects"'
check "silent in a project" '[ -z "$(hook "$A" chief-start)" ]'
check "report command works anywhere" 'C "$P" report | grep -q "Goals due"'
check "check command" 'C "$P" check "fine text" | grep -q ok && ! C "$A" check "secretco deal" >/dev/null'

group "7. leave"
C "$A" leave >/dev/null
check "key removed" '[ ! -e "$A/.mjr/chief.json" ]'
check "our hook removed, other kept" '[ "$(nhooks "$A")" = 0 ] && grep -q "echo other" "$A/.claude/settings.local.json"'
check "row removed" '! grep -q "| alpha |" "$B/leads.md"'
check "inbox and status stay" '[ -f "$B/inbox/alpha.md" ] && [ -f "$B/status/alpha.md" ]'
C "$P" leave >/dev/null
check "settings we created are removed" '[ ! -e "$P/.claude/settings.local.json" ]'
check "repo clean after leave" '[ -z "$(git -C "$P" status --porcelain)" ]'
check "leave twice refused" '! C "$P" leave 2>/dev/null'
check "lead-start silent after leave" '[ -z "$(hook "$A" lead-start)" ]'

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" = 0 ]

#!/usr/bin/env bash
# Scratch-project tests for mjr-link. Touches nothing outside a temp dir: its own hub (MJR_HUB),
# its own git config, and a stub notify-send that logs popups instead of showing them.
#   bash tests/run.sh
set -uo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
S="$HERE/../hooks/mjr_link.py"
BOARD_HOOKS="$HERE/../../mjr-coordinate/hooks/mjr_hooks.py"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export MJR_HUB="$T/hub" GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
printf '[user]\n\tname = Test\n\temail = test@example.invalid\n[commit]\n\tgpgsign = false\n[init]\n\tdefaultBranch = main\n' >"$GIT_CONFIG_GLOBAL"
mkdir -p "$T/bin" "$T/empty"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/popups.log"\n' "$T" >"$T/bin/notify-send"
chmod +x "$T/bin/notify-send"
export PATH="$T/bin:$PATH"
: >"$T/popups.log"

pass=0 fail=0
ok()   { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad()  { fail=$((fail + 1)); printf '  FAIL %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
group() { printf '\n%s\n' "$1"; }
L()    { local d="$1"; shift; (cd "$d" && python3 -I "$S" "$@"); }
hook() { printf '{"cwd":"%s","hook_event_name":"%s"}' "$1" "$2" | python3 -I "$S" check-new "$3"; }
start() { hook "$1" SessionStart session-start; }
prompt() { hook "$1" UserPromptSubmit prompt; }
popups() { wc -l <"$T/popups.log"; }
hubsum() { (cd "$MJR_HUB" 2>/dev/null && find . -type f | sort | xargs -r sha256sum) | sha256sum; }
feedsum() { sha256sum <"$MJR_HUB/feed.md"; }
nhooks() { local n; n=$(grep -c 'mjr-link/hooks/mjr_link.py' "$1/.claude/settings.local.json" 2>/dev/null); echo "${n:-0}"; }
repo() { mkdir -p "$T/$1" && git -C "$T/$1" init -q && git -C "$T/$1" commit -q --allow-empty -m init; }

for r in alpha beta gamma delta plain boardonly; do repo "$r"; done
A="$T/alpha" B="$T/beta" G="$T/gamma" D="$T/delta" P="$T/plain" BO="$T/boardonly"

# alpha already has its own (untracked) local settings: they must survive join and leave
mkdir -p "$A/.claude"
cat >"$A/.claude/settings.local.json" <<'EOF'
{"permissions": {"allow": ["Bash(ls)"]}, "hooks": {"SessionStart": [{"hooks": [{"type": "command", "command": "echo other"}]}]}}
EOF
echo '.claude/settings.local.json' >>"$A/.git/info/exclude"

# gamma runs a board (lead + workers): config in .mjr/config.json, untracked
mkdir -p "$G/.mjr/briefs" "$G/.mjr/status"
echo '{"board": ".mjr", "base": "main"}' >"$G/.mjr/config.json"
printf '| worker | worktree | branch | base | state | waiting on |\n|---|---|---|---|---|---|\n' >"$G/.mjr/board.md"
: >"$G/.mjr/claims.md"; : >"$G/.mjr/log.md"; echo gamma-lead >"$G/.mjr/lead.md"
echo '.mjr/' >>"$G/.git/info/exclude"

# delta has a TRACKED .claude/mjr.json
mkdir -p "$D/.claude" && echo '{"heavy": []}' >"$D/.claude/mjr.json"
git -C "$D" add .claude/mjr.json && git -C "$D" commit -qm "tracked mjr config"

# boardonly: a board config with no link key
mkdir -p "$BO/.mjr" && echo '{"board": ".mjr"}' >"$BO/.mjr/config.json" && : >"$BO/.mjr/board.md"
echo '.mjr/' >>"$BO/.git/info/exclude"

group "1. join"
L "$A" join --name alpha --what "company website" --share lesson,fact,offer,request --topics "build tooling" \
  --hear beta --lead alpha-lead --company --private-words AcmeCorp >/dev/null
L "$B" join --name beta --what "personal portfolio" --share lesson --topics "frontend" --hear alpha,gamma \
  --lead beta-lead >/dev/null
check "hub files exist" '[[ -f $MJR_HUB/projects.md && -f $MJR_HUB/feed.md && -f $MJR_HUB/cards/alpha.md && -d $MJR_HUB/proposals ]]'
check "hub is private (700)" '[[ $(stat -c %a "$MJR_HUB") == 700 ]]'
check "projects.md has both rows" 'grep -q "^| alpha |" $MJR_HUB/projects.md && grep -q "^| beta |" $MJR_HUB/projects.md'
check "alpha marked company" 'grep -q "^| alpha | .* | company |" $MJR_HUB/projects.md'
check "link key in alpha .claude/mjr.json" 'python3 -c "import json,sys; assert json.load(open(sys.argv[1]))[\"link\"][\"name\"]==\"alpha\"" "$A/.claude/mjr.json"'
check "exactly two hook entries (alpha)" '[[ $(nhooks "$A") == 2 ]]'
check "alpha's own hook kept" 'grep -q "echo other" "$A/.claude/settings.local.json"'
check "git status clean in alpha" '[[ -z $(git -C "$A" status --porcelain) ]]'
check "git status clean in beta" '[[ -z $(git -C "$B" status --porcelain) ]]'
L "$B" join --name beta --what "personal portfolio" --share lesson --topics "frontend" --hear alpha,gamma \
  --lead beta-lead >/dev/null
check "second join adds no duplicates" '[[ $(nhooks "$B") == 2 ]]'
check "name taken by another path is refused" '! L "$P" join --name beta --what x 2>/dev/null'
L "$G" join --name gamma --what "side project" --share fact --hear beta --lead gamma-lead >/dev/null
check "board project: key in .mjr/config.json" 'grep -q "\"link\"" "$G/.mjr/config.json" && [[ ! -e $G/.claude/mjr.json ]]'
check "board hooks still find their config" 'printf "{\"cwd\":\"%s\"}" "$G" | python3 -I "$BOARD_HOOKS" session-start | grep -q "You are the LEAD"'
L "$D" join --name delta --what "tracked config project" --share none --hear all --lead delta-lead >/dev/null
check "tracked config: key in .mjr/link.json" '[[ -f $D/.mjr/link.json ]] && ! grep -q link "$D/.claude/mjr.json"'
check "tracked config unchanged" 'git -C "$D" diff --quiet && [[ $(cat "$D/.claude/mjr.json") == "{\"heavy\": []}" ]]'
check "tracked config: git status clean" '[[ -z $(git -C "$D" status --porcelain) ]]'
check "tracked config: hook finds the link" 'start "$D" | grep -q "linked as \"delta\""'

group "2. a feed item surfaces exactly once"
start "$B" >/dev/null; start "$A" >/dev/null; start "$G" >/dev/null; start "$D" >/dev/null  # settle offsets
n0=$(popups)
L "$A" post --type lesson --text "Cache static assets with immutable headers" >/dev/null
check "post-time popup fired" '[[ $(popups) == $((n0 + 1)) ]] && tail -1 "$T/popups.log" | grep -q "alpha shared a lesson"'
out=$(start "$B")
check "beta's SessionStart shows the item" 'grep -q "alpha | lesson | Cache static assets" <<<"$out"'
check "it is labelled as not an instruction" 'grep -q "not an instruction and not approval" <<<"$out"'
check "one popup for beta" '[[ $(popups) == $((n0 + 2)) ]]'
check "second SessionStart: not again" '! start "$B" | grep -q "Cache static"'
check "UserPromptSubmit: not again, and silent" '[[ -z $(prompt "$B") ]]'
check "alpha never sees its own line" '! start "$A" | grep -q "Cache static"'
check "gamma (hears beta only) sees nothing" '! start "$G" | grep -q "Cache static"'
check "delta (hears all) sees it" 'prompt "$D" | grep -q "Cache static"'
L "$A" post --type fact --for beta --text "Node 22 is the minimum for the shared build image" >/dev/null
n1=$(popups)
out=$(prompt "$B")
check "mid-session item shows on the next prompt" 'grep -q "Node 22 is the minimum" <<<"$out"'
check "one popup for it" '[[ $(popups) == $((n1 + 1)) ]]'
check "next prompt is silent" '[[ -z $(prompt "$B") ]]'
check "an item for beta only is not shown to delta" '[[ -z $(prompt "$D") ]]'
# a worker's worktree of gamma (board linked in, as mjr-coordinate does) never hears linked projects
W="$T/gamma-w1"
git -C "$G" worktree add -q -b w1 "$W" && ln -s "$G/.mjr" "$W/.mjr"
printf '| w1 | %s | w1 | main | CODING | - |\n' "$W" >>"$G/.mjr/board.md"
L "$B" post --type lesson --for gamma --text "Keep the sitemap in sync with the routes" >/dev/null
check "a worker's worktree stays silent" '[[ -z $(start "$W") && -z $(prompt "$W") ]]'
check "the lead's checkout gets it" 'prompt "$G" | grep -q "Keep the sitemap"'
# the board says the lead runs elsewhere: then this checkout is not the lead and stays silent too
cp "$G/.mjr/config.json" "$T/gamma-config.bak"
python3 -c "import json,sys; p=sys.argv[1]; c=json.load(open(p)); c['lead']=sys.argv[2]; json.dump(c,open(p,'w'))" \
  "$G/.mjr/config.json" "$W"
L "$B" post --type lesson --for gamma --text "Prefer server components for static sections" >/dev/null
check "a checkout that is not the board's lead stays silent" '[[ -z $(prompt "$G") ]]'
cp "$T/gamma-config.bak" "$G/.mjr/config.json"

group "3. a proposal"
line=$(grep "| alpha | lesson | Cache static" "$MJR_HUB/feed.md")
echo "Add immutable cache headers for the built assets in the next config. Why: repeat visits load faster." |
  L "$B" propose --from "$line" >/dev/null
check "body is in beta's project" '[[ -f $B/.mjr/link-proposals/1.md ]] && grep -q "immutable cache headers" "$B/.mjr/link-proposals/1.md"'
check "body is git-ignored in beta" '[[ -z $(git -C "$B" status --porcelain) ]]'
check "hub stub has no body text" '[[ -f $MJR_HUB/proposals/beta-1.md ]] && ! grep -q "immutable cache headers" "$MJR_HUB/proposals/beta-1.md"'
check "both carry the company-copy flag" 'grep -q "COMPANY CODE COPY" "$B/.mjr/link-proposals/1.md" && grep -q "COMPANY CODE COPY" "$MJR_HUB/proposals/beta-1.md"'
check "a made-up source line is refused" '! echo body | L "$B" propose --from "- 2026-01-01 | alpha | lesson | invented | for: all" 2>/dev/null'
L "$B" decide 1 yes >/dev/null
check "decide records the answer in both" 'grep -q "^state: yes" "$B/.mjr/link-proposals/1.md" && grep -q "^state: yes" "$MJR_HUB/proposals/beta-1.md"'

group "4. lead name refresh"
echo gamma-lead-2 >"$G/.mjr/lead.md"
check "SessionStart reports the new name" 'start "$G" | grep -q "lead name updated"'
check "projects.md has the new name" 'grep -q "^| gamma | .* | gamma-lead-2 |" "$MJR_HUB/projects.md"'
L "$B" lead beta-lead-2 >/dev/null
check "lead command updates the row" 'grep -q "^| beta | .* | beta-lead-2 |" "$MJR_HUB/projects.md"'
check "single session is told its recorded name" 'start "$B" | grep -q "recorded lead session name: \"beta-lead-2\""'

group "5. leave"
L "$A" leave >/dev/null
check "both hook entries gone" '[[ $(nhooks "$A") == 0 ]]'
check "alpha's other settings kept" 'grep -q "echo other" "$A/.claude/settings.local.json" && grep -q "Bash(ls)" "$A/.claude/settings.local.json"'
check "link key gone (the file join created is removed)" '[[ ! -e $A/.claude/mjr.json ]]'
check "alpha row and card gone" '! grep -q "^| alpha |" "$MJR_HUB/projects.md" && [[ ! -e $MJR_HUB/cards/alpha.md ]]'
check "old feed line kept" 'grep -q "| alpha | lesson | Cache static" "$MJR_HUB/feed.md"'
check "beta's status shows it (left)" 'L "$B" status | grep -q "Cache static.*(left)"'
check "alpha's hooks are now a no-op" '[[ -z $(start "$A") && -z $(prompt "$A") ]]'
check "git status clean in alpha" '[[ -z $(git -C "$A" status --porcelain) ]]'

group "6. no-op when unlinked"
before=$(hubsum)
for r in "$P" "$BO" "$A"; do
  check "$(basename "$r"): both hooks print nothing" '[[ -z $(start "$r") && -z $(prompt "$r") ]]'
  check "$(basename "$r"): exit 0" 'start "$r" >/dev/null && prompt "$r" >/dev/null'
done
check "hub unchanged (checksums)" '[[ $(hubsum) == "$before" ]]'
check "no hub created for an unlinked project" 'MJR_HUB=$T/nohub start "$P" >/dev/null; [[ ! -e $T/nohub ]]'

group "7. import failure"
check "linked repo prints the warning" 'MJR_COORD_HOOKS=$T/empty start "$B" | grep -q "warning: cannot load mjr_hooks.py"'
check "unlinked repo prints nothing" '[[ -z $(MJR_COORD_HOOKS=$T/empty start "$P") ]]'
check "exit 0 either way" 'MJR_COORD_HOOKS=$T/empty start "$B" >/dev/null && MJR_COORD_HOOKS=$T/empty start "$P" >/dev/null'

group "8. nothing private"
L "$G" join --name gamma --what "side project" --share fact,lesson --hear beta --lead gamma-lead-2 \
  --private-words AcmeCorp >/dev/null
f0=$(feedsum)
refuse() { txt="$2"; check "refused: $1" '! L "$G" post --type fact --text "$txt" 2>/dev/null && [[ $(feedsum) == "$f0" ]]'; }
refuse "a | separator" "use a | b"
refuse "a newline" $'first line\nsecond line'
refuse "a home path" "see /home/someone/notes.md"
refuse "this machine's home" "see $HOME/x"
refuse "a ~ path" "see ~/notes.md"
refuse "an email" "mail ops@example.com"
refuse "an IP" "server at 10.0.0.12"
refuse "a GitHub token" "gh""p_$(printf %036d 7)"
refuse "an API key" "sk""-$(printf %024d 7)"
refuse "a private word" "AcmeCorp wants dark mode"
check "a clean line is accepted" 'L "$G" post --type fact --text "Use the app router for new pages" >/dev/null'
leak=$(grep -rlE "$HOME|$T|github_pat_|gh[pousr]_[A-Za-z0-9]{30,}|sk-[A-Za-z0-9_-]{20,}|AKIA|PRIVATE KEY|@example|AcmeCorp" \
  "$MJR_HUB/feed.md" "$MJR_HUB/cards" "$MJR_HUB/proposals" 2>/dev/null)
check "feed, cards and proposal stubs hold no paths, secrets or private words" '[[ -z $leak ]]'
check "a body with a secret is refused" '! echo "token gh""p_$(printf %036d 7)" | L "$B" propose --from "$line" 2>/dev/null'

check "no __pycache__ left in the hooks folders (they live in a repo)" \
  '[[ ! -e $HERE/../hooks/__pycache__ && ! -e $(dirname "$BOARD_HOOKS")/__pycache__ ]]'

printf '\n%d passed, %d failed\n' "$pass" "$fail"
(( fail == 0 ))

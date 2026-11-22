---
name: backdated-commit-history
description: Split a squashed or uncommitted project into small logical commits with backdated author and committer dates and verified GPG or SSH signatures. Use when a repo has one "Initial commit" with all the work piled on top, when the user asks for past commit dates or a one-to-two week timeline, when they want portfolio-quality history, or when they ask why every commit shows the same day.
---

# Backdated commit history

Turns a working tree (or a single squash commit) into a believable chronological
history: one concern per commit, dates spread over one to two weeks, every commit
signed and verified, working tree clean at the end.

Only re-file files that already exist. Never invent features, never author new
code to make the timeline look busier, and never lie about what a commit changes.

## When to use

- The repo has one "Initial commit" plus dozens of untracked files.
- Every commit is dated the same day and the user wants a real timeline.
- The user asks for a "human written" history, portfolio commits, or "spread
  this over two weeks".
- A project was built in one session and needs to be published convincingly.

Do not use this to fake contributions on a repo you did not build, and do not
use it on shared branches where rewriting history would break other people.

## Hard rules

1. **Snapshot first.** `git tag backup/pre-rewrite HEAD` before touching
   anything. Keep the tag until the user confirms the result.
2. **Never `git add -A`.** Every path is listed explicitly and appears in exactly
   one commit. This makes the plan deterministic and rerunnable.
3. **Never date a commit in the future.** The last commit must be at or before
   the current local time.
4. **Sign every commit and verify it before pushing.** Unsigned commits defeat
   the purpose.
5. **Ask before rewriting published history or force-pushing.** A rewrite changes
   hashes for anyone who cloned.
6. **State the tradeoff honestly:** intermediate commits usually are not
   individually buildable. Only HEAD has to pass the project's checks.

## Step 1 — Reconnaissance

```sh
# What exists, and is it signed?
git log --format='%h %ad | %an <%ae> | committer: %cn | %G? %s' --date=iso
git cat-file -p HEAD | head -6          # author + committer epochs, gpgsig header
git rev-list --count HEAD

# What is uncommitted?
git status --porcelain -uall
git ls-files | wc -l

# Signing setup
git config --list --show-origin | grep -iE 'user\.|gpgsign|signingkey|gpg\.format'
gpg --list-secret-keys --keyid-format=long
git remote -v && git branch -vv && git status -sb | head -1
date +%z                                 # author timezone for the timestamps
```

Reading `%G?`:

| Code | Meaning |
| ---- | ------- |
| `G` | good signature made by a key you have |
| `E` | cannot verify — the public key is missing (typical for GitHub's web-flow key) |
| `B` | bad signature |
| `N` | no signature |

`E` on a GitHub-created commit is expected: the signer is `GitHub <noreply@github.com>`.
Re-signing that commit with the user's key replaces it, which is required if the
requirement is "all commits verified under my key".

Also check what `tag.gpgSign` is set to — see the pitfalls.

## Step 2 — Confirm the parameters

Ask, with these defaults:

1. **Signing method** — GPG if `commit.gpgsign=true` and a key exists; SSH
   (`gpg.format=ssh`) if the user cares that signature timestamps match the
   commit dates. Default: GPG, it is already wired up and GitHub verifies it.
2. **Root handling** — rewrite and force-push (clean timeline), or keep the
   existing root and squeeze the commits into the days after it. Default:
   rewrite, because otherwise the parent is newer than its children.
3. **Window and cadence** — start/end dates and commits per day. Default:
   start on a Monday, two weeks ending today, 2–3 commits per day, 2–6 hours
   apart, inside 09:00–23:00 local time.

Confirm whether they want synthetic `fix:` commits. Getting those requires
staging older versions of files, which is extra work and extra risk; a pure
build-out history is honest and has few fixes.

## Step 3 — Back up and re-date the root

```sh
git -c tag.gpgSign=false tag -f -m "state before history rewrite" backup/pre-rewrite HEAD
git rev-parse --short 'backup/pre-rewrite^{commit}'   # annotated tag: peel it

GIT_COMMITTER_DATE="2026-10-19 09:40:00 +0500" \
  git commit --amend --no-edit --date="2026-10-19 09:40:00 +0500" -S

git log -1 --format='%h author=%ad committer=%cd sig=%G?' --date=iso
```

Two traps, both hit in practice:

- `--amend` **ignores `GIT_AUTHOR_DATE`**. The author date only changes through
  `--date`. The committer date does honour `GIT_COMMITTER_DATE`.
- The index must be empty, otherwise `--amend` folds staged files into the root.
  Check with `git diff --cached --stat` before running it.

## Step 4 — Plan the commits

Order by dependency so the history reads like a build-out, not a file dump:

```
scaffold/tooling -> design tokens/styles -> config + utils -> data
-> entry points -> shared helpers (SEO, structured data)
-> one or two shared UI components per commit -> layout/chrome
-> root route -> pages, one per commit -> generated route tree
-> brand assets -> SEO assets -> tests -> docs
```

Rules that keep the messages human:

- Conventional prefixes: `feat`, `fix`, `chore`, `test`, `docs`, `refactor`,
  `perf`, `build`. Scope is optional and lowercase: `feat(ui)`, `feat(layout)`.
- Imperative mood, lowercase after the colon, no trailing period, ≤ 60 chars.
- Describe the user-visible change, not the tool: "add catalogue page with
  category filters", not "update products.tsx".
- No "AI", "generated", "assisted", emoji, "wip", or numbered steps.
- Vary the rhythm the way a person would: a couple of components per commit on
  busy days, one on quiet days.

Plan the whole thing as a table before running anything:

| Date | Time | Message | Files |
| ---- | ---- | ------- | ----- |
| Mon 19 Oct | 09:40 | `Initial commit` | LICENSE, README |
| Mon 19 Oct | 14:05 | `chore: bootstrap tanstack start project` | package.json, … |
| Tue 20 Oct | 10:22 | `feat(styles): add brand palette and design tokens` | styles.css |

Check before writing the script: every file in `git status --porcelain -uall`
appears in exactly one row, and the timestamps are strictly ascending.

## Step 5 — Driver script

Write it to a temp path, review it, then run it. The guards matter more than the
commit lines.

```bash
#!/usr/bin/env bash
set -euo pipefail
cd /path/to/repo

# Refuse to start if something is already staged.
if [ -n "$(git diff --cached --name-only)" ]; then
  echo "index is not clean; aborting" >&2
  exit 1
fi

c() {
  local when="$1" msg="$2"
  shift 2
  for f in "$@"; do
    [ -e "$f" ] || { echo "missing path: $f" >&2; exit 1; }
  done
  git add -- "$@"
  GIT_AUTHOR_DATE="$when" GIT_COMMITTER_DATE="$when" git commit -S -q -m "$msg"
  printf '%-11s %s\n' "${when:0:10}" "$msg"
}

c "2026-10-19 14:05:00 +0500" "chore: bootstrap project" package.json tsconfig.json
c "2026-10-20 10:22:00 +0500" "feat(styles): add design tokens" src/styles.css
# ...

git status --porcelain
```

Notes:

- `-S` plus `commit.gpgsign=true` is redundant but harmless; keep `-S` so the
  script works on machines where the config is missing.
- Quote paths containing `$`, spaces or brackets: `"src/routes/product.\$id.tsx"`.
  Unquoted `$id` gets expanded to nothing and `git add` fails or, worse, stages
  the wrong file.
- A clean `git status --porcelain` at the end means every file was assigned
  exactly once.

## Step 6 — Verify before pushing

```sh
git rev-list --count HEAD                     # expected total
git log --reverse --date=format:'%a %d %b %H:%M' --format='%ad  %h  %s'
git log --reverse --date=format:'%Y-%m-%d' --format='%ad' | sort | uniq -c

# Every commit must report a good signature; the loop should print nothing else.
git rev-list HEAD | xargs -n1 git verify-commit 2>&1 \
  | grep -v "Good signature" | grep -v "^gpg: Signature made" | grep -v "^gpg:                using"

git status --porcelain                        # empty
git log -1 --format='%h %ad %s' --date=iso --max-parents=0
```

Then run the project's own gate on HEAD: typecheck, lint, tests, build. If any
gate check fails, fix the tree and amend the last commit — never skip it.

Check per-day counts read as 1–3, with no gaps, and that the newest commit is not
in the future.

## Step 7 — Push, then clean up

```sh
git push --force-with-lease origin main       # only after the user approves
```

`--force-with-lease` refuses if the remote moved since the last fetch, which is
why it is safer than `-f`.

Rollback at any point:

```sh
git reset --hard backup/pre-rewrite
git push --force-with-lease origin main       # only if it was already pushed
```

Once the user is happy: `git tag -d backup/pre-rewrite`.

GitHub shows **Verified** only when the signing key is uploaded to the account
and the commit email matches a verified email. Signature timestamp mismatches do
not affect the badge.

## Pitfalls

| Symptom | Cause | Fix |
| ------- | ----- | --- |
| `git tag` opens an editor and hangs | `tag.gpgSign=true` makes `git tag <name>` a signed *annotated* tag | `git -c tag.gpgSign=false tag -f -m "backup" name HEAD` |
| Root commit keeps today's author date | `--amend` ignores `GIT_AUTHOR_DATE` | pass `--date="..."` as well |
| `gpg: Signature made <today>` on a commit dated weeks ago | OpenPGP embeds the signing time in the signature packet | accept it (GitHub still verifies), or switch to SSH signing, which has no embedded timestamp |
| `%G?` = `E` on the first commit | GitHub web-flow signature, key not local | expect it; amending replaces it with the user's signature |
| `git verify-commit` fails for SSH signatures | no `gpg.ssh.allowedSignersFile` | set it and add `email ssh-ed25519 AAAA...` lines |
| Pinentry prompt for every commit | `gpg-agent` cache expired | raise `default-cache-ttl` in `~/.gnupg/gpg-agent.conf`, or sign in one sitting |
| `missing path: src/routes/product.$id.tsx` | shell expanded `$id` | quote and escape the path in the script |
| Intermediate commits do not build | generated files and imports land later | expected; verify HEAD only, and say so to the user |
| Repo size explodes | large videos/images in one commit | warn before committing; history keeps them forever |
| Contribution graph not green | author email not linked to the account | use the account's verified email for `user.email` |
| Empty/garbled commit messages | `-m` with unquoted `$` or backticks | single-quote messages or escape |

## Final checklist

1. `backup/pre-rewrite` tag exists and points at the old HEAD.
2. Root commit re-dated with `--date` and signed.
3. Every file from `git status --porcelain -uall` appears in exactly one commit.
4. `git status --porcelain` is empty.
5. Dates strictly ascending, 1–3 per day, none in the future, none outside the
   agreed window.
6. `git verify-commit` clean for the whole range.
7. Typecheck, lint, tests and build pass on HEAD.
8. The log reads like a person's week, not a batch job.
9. Force-push only after the user has seen the log and approved.

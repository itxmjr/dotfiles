---
name: mjr-skills
description: Index of MJR's own skills (mjr-*) and a setup wizard for a project. Says which skill fits what the user is about to do, and on request sets a project up - asks how the project works and every board setting, writes a short "skills for this project" section into its CLAUDE.md, and, if the user runs parallel sessions, creates the git-ignored board, writes its config and installs the hooks (session start, claims guard, heavy-job guard). Also updates a project set up before the guards became their own skills. Use when the user types /mjr-skills, asks which skill to use, or starts work in a new project.
---

# mjr-skills

## The skills

| Skill | Use it when |
|---|---|
| `mjr-commit` | work is ready to commit: plan the seam commits, ask, then commit (signed); never pushes |
| `mjr-pr` | a branch is ready for a pull request: title, body from the diff, evidence, Not verified, claim check |
| `mjr-preflight` | before a commit or PR: run the repo's CI steps locally (forced, no cache) and get an evidence table |
| `mjr-review` | review a PR or branch adversarially; report only reproduced findings |
| `mjr-coordinate` | you lead several parallel sessions: board, briefs, worktrees, launching, messages, decisions, cleanup |
| `mjr-worker` | a session is one of those parallel workers |
| `mjr-claims` | file ownership: who may edit which paths, locked paths, warnings when Bash changed one (any project) |
| `mjr-machine` | heavy jobs on a shared machine: builds and e2e run alone or while there is room, `wait-heavy` queues (any project) |
| `mjr-readme` | write or fix a README in the template's style |
| `mjr-chief` | one session over every project: goals, campaigns, an inbox and a status per project's lead; a project joins with `chief enroll` in its lead session, on the user's ask |

A project's own skills come first where they overlap (for example a project PR skill over `mjr-pr`).

## When asked "which skill?"

Name one skill (or a short sequence, such as `mjr-preflight` → `mjr-commit` → `mjr-pr`) and one line why.

## Setting a project up (`/mjr-skills setup`)

Read first what the repo can tell you: CI config, test commands, existing `.claude/` skills, CLAUDE.md,
AGENTS.md, the slow scripts. Then ask, in one round, multiple choice with the default pre-selected, only what
the repo cannot tell you:

1. How changes land: pull requests to a base branch (which one, which remote or fork), or direct commits.
2. Who reviews, and whether there is a PR template or format to follow.
3. Whether commits are signed, who pushes (default: the user) and who merges: the user, or the lead after green
   checks and the user's yes.
4. Anything private: folders never committed, secrets files never opened.
5. Whether you will run parallel sessions here.

In the same round, ask **the settings round** (its own section below) with every default pre-selected. Every
answer goes into the config, and the user can change any of it later: in the lead's chat (the lead runs
`mjr_hooks.py config set …`), or with `/mjr-skills update`, which asks the same settings round again.

Then show what you will write, and write it only after a yes:

- **CLAUDE.md** (the project's own, or `.claude/CLAUDE.md` if the user keeps it private): a short section
  "Skills for this project" listing which `mjr-*` and project skills to use for commit, PR, checks and review,
  and the answers above (base branch, remote, who pushes, private folders).
- **The config**, `.mjr/config.json` with a board, else `.claude/mjr.json`: the answers as keys (`board`,
  `base`, `links`, `heavy`, `machine`, `auto_scope`, `launcher`, `max_workers`, `models`, `merge_on_push`,
  `review`, `private_words`, `signing_reminder`, `user_name`, `claims`), plus `"lead": "<abs path>"` only if the
  lead does not run in the main checkout. Check it with `python3 -I
  "$HOME/.claude/skills/mjr-coordinate/hooks/mjr_hooks.py" config`: no problems listed.
- **If parallel sessions** (lead and workers):
  - a board folder, git-ignored: `.mjr/` at the repo root, added to `.git/info/exclude` (never committed), with
    `board.md`, `claims.md`, `log.md`, `lead.md` and the folders `briefs/`, `proposals/`, `inbox/`, `status/`,
    `results/`; `mode.md` with the starting mode (`mjr_hooks.py mode <ask|auto> <user>` from the main checkout);
  - `links`: `[".mjr", ".claude", <private folders>]`. `.claude` is linked so every worktree shares the same
    `settings.local.json`; add `.claude` to `.git/info/exclude` too, unless the project commits files under it.
    A folder workers must never read (reference code under a clean-room rule, for example) is not linked: it
    gets a deny rule instead (below);
  - ask the user to name the lead session once (`/rename <project>-lead`) and write that name as the first line
    of `lead.md`.
- **Hooks**, in the project's `.claude/settings.local.json` (keep any hooks already there, add after them), with
  `C="$HOME/.claude/skills"`:
  - with a board: SessionStart → `python3 -I "$C/mjr-coordinate/hooks/mjr_hooks.py" session-start`, and
    PostToolUse `Bash|Edit|Write|MultiEdit` → `… mjr_hooks.py notify` (a desktop popup for each new worker
    READY/BLOCKED/DONE/PLANNING/UNDELIVERED log line; skip it when the machine has no `notify-send`);
  - claims (with a board, or a `claims.file` of locked paths): PreToolUse `Edit|Write|MultiEdit|NotebookEdit` →
    `python3 -I "$C/mjr-claims/hooks/mjr_claims.py" claims`; and unless `claims.bash_warn` is false, PreToolUse
    `Bash` → `… mjr_claims.py snapshot` and PostToolUse `Bash` → `… mjr_claims.py check`;
  - heavy jobs (when `heavy` is set): PreToolUse `Bash` → `python3 -I "$C/mjr-machine/hooks/mjr_machine.py" heavy`.
- **Permissions** in the same `.claude/settings.local.json` (keep any already there, add to them):
  - `"additionalDirectories": ["<abs path of the board folder>"]`. A worktree reaches the board through a link,
    so without this every worker asks before each write to its status file, the log or a proposal;
  - `"deny"`: `Bash(git push:*)`, `Bash(git fetch:*)`, `Bash(git pull:*)`, `Bash(gh pr create:*)` (`gh pr merge`
    stays open: the lead merges after green checks and the user's yes), plus `Read(//<abs path>/**)` and
    `Edit(//<abs path>/**)` for each folder no session may open. Leave a rule out only if the user said that
    command is allowed here;
  - tell the user these rules also bind the lead, that an open session may need a restart (or `/add-dir <board>`)
    to pick them up, and that hooks and deny rules are aids, not a sandbox.
- **Test before saying it is on:** run `bash "$C/mjr-claims/tests/run.sh"`, `bash "$C/mjr-machine/tests/run.sh"`
  and `bash "$C/mjr-coordinate/tests/run.sh"` (each ends with `0 failed`), then feed each installed hook one
  sample input from the project (an Edit of a claimed path, a heavy command) and show the result.

A project that keeps its private files elsewhere (for example `_x_private/plans`) points `board` there in
`.claude/mjr.json` instead of creating `.mjr/`. If `.claude/mjr.json` already exists, add the keys to it instead of
creating `.mjr/config.json`: the hooks read the first config they find.

## The settings round (setup and update ask the same)

One question per item, multiple choice. Setup pre-selects the default; update pre-selects the current value.
Without parallel sessions, skip items 1–4.

1. The approval mode `mode`: `ask` (default; the user approves every worker plan) or `auto` (the lead approves
   the kinds in the scope and logs why). Then `auto_scope`, which kinds the lead may approve in auto: default
   `plans`, `commit_plans`, `review_fixes`, `ab_questions`, `claim_loans`, `model_switches`; off by default
   `launches`, `merged_cleanup`. Push, PR create, fetch, merge without green, secrets, production, deleting
   unmerged work, new scope and the mode itself are never in it.
2. `launcher`: `auto` (default: orca when installed, else the plain CLI, still to be tested, else manual), or one
   of them; and `max_workers`, the cap on active workers (default 6; stopped and finished ones do not count).
3. `models` per role (`lead`, `plan_risky`, `build`, `review`, `mechanical`; defaults in `mjr-coordinate`
   references/models.md), and `review`: adversarial passes and re-passes (default 1 + 1).
4. `merge_on_push`: when the lead merges, whether the user's "pushed" counts as the merge yes (default false); and
   `signing_reminder`: the lead asks the user to unlock the signing key before a commit round (default true).
5. `private_words`: client, person and internal names that must never reach a commit, PR body or doc; and
   `user_name`: how approvals name the user (default "the user").
6. Heavy jobs (`mjr-machine`): `heavy`, the commands that are slow or memory-hungry (proposed from the repo:
   builds, e2e, local CI, database scripts), and the `machine` limits (`max_jobs` 2, `max_load` the CPU count,
   `min_free_gb` 6).
7. `claims.bash_warn`: the warning after a Bash command changed someone else's file (default true; it costs about
   80 ms per Bash command).

## Updating a project (`/mjr-skills update`)

Use it to change the settings of a project that is already set up, and to move a project set up before
mjr-claims and mjr-machine onto their hooks. Its settings may still call `mjr-coordinate/hooks/mjr_hooks.py claims`
and `… heavy`; that still works, because the script forwards to the new skills. Show the diff of
`.claude/settings.local.json` and what will change in the config, and after a yes:

1. replace `mjr_hooks.py claims` with `mjr-claims/hooks/mjr_claims.py claims`, and `mjr_hooks.py heavy` with
   `mjr-machine/hooks/mjr_machine.py heavy`;
2. add the Bash pair (`mjr_claims.py snapshot` before, `check` after) unless the user wants `claims.bash_warn`
   off;
3. ask **the settings round** in full, each question showing its current value (from `mjr_hooks.py config`;
   the mode from `mjr_hooks.py mode`) pre-selected. Write only what the user changed, from the lead's checkout:
   `mjr_hooks.py config set <key> <value> <user>` for the config, `mjr_hooks.py mode <ask|auto> <user>` for the
   mode;
4. run the three test suites and one sample input per hook, as in setup.

**Optional extra, off unless the user says yes:** enrolling this project with the chief (`mjr-chief`), so its
lead gets the chief's inbox items and reports its status. Mention it once at the end; if the user wants it, the
lead runs `chief enroll` in this project (see `mjr-chief`). Setup itself never enrolls anything.

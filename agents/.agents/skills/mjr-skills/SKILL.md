---
name: mjr-skills
description: Index of MJR's own skills (mjr-*) and a setup wizard for a project. Says which skill fits what the user is about to do, and on request sets a project up - asks how the project works, writes a short "skills for this project" section into its CLAUDE.md, and, if the user runs parallel sessions, creates the git-ignored board and installs the board hooks. Use when the user types /mjr-skills, asks which skill to use, or starts work in a new project.
---

# mjr-skills

## The skills

| Skill | Use it when |
|---|---|
| `mjr-commit` | work is ready to commit: plan the seam commits, ask, then commit (signed); never pushes |
| `mjr-pr` | a branch is ready for a pull request: title, body from the diff, evidence, Not verified, claim check |
| `mjr-preflight` | before a commit or PR: run the repo's CI steps locally and get an evidence table |
| `mjr-review` | review a PR or branch adversarially; report only reproduced findings |
| `mjr-coordinate` | you lead several parallel sessions: board, briefs, worktrees, messages, decisions, and the cleanup after each merge |
| `mjr-worker` | a session is one of those parallel workers |
| `mjr-readme` | write or fix a README in the template's style |
| `mjr-chief` | one session over every project: goals, campaigns, an inbox and a status per project's lead; a project joins with `chief enroll` in its lead session, on the user's ask |
A project's own skills come first where they overlap (for example a project PR skill over `mjr-pr`).

## When asked "which skill?"

Name one skill (or a short sequence, such as `mjr-preflight` → `mjr-commit` → `mjr-pr`) and one line why.

## Setting a project up (`/mjr-skills setup`)

Ask, in one round (multiple choice where possible), only what the repo cannot tell you:
1. How changes land: pull requests to a base branch (which one, which remote or fork), or direct commits.
2. Who reviews, and whether there is a PR template or format to follow.
3. Whether commits are signed and who pushes (default: the user pushes), and who merges: the user, or the lead
   after green checks and the user's yes. If the lead merges, whether "pushed" counts as that yes
   (merge-on-green, `mjr-coordinate`).
4. Whether you will run parallel sessions here, the starting approval mode (`ask`: the user approves every
   worker plan, the default; `auto`: the lead approves them and logs why; switchable later from the lead's chat,
   see `mjr-coordinate` "Approval modes"), and the models per role (lead, worker, reviewers; default:
   strong model for the lead and adversarial review, mid model for workers and audit agents; see `mjr-coordinate`
   "Models and token budget"). Set `model:` in project agent files to match.
5. Anything private: folders that must never be committed, secrets files never to open.

Read the rest yourself: CI config, test commands, existing `.claude/` skills, CLAUDE.md, AGENTS.md.

Then show what you will write, and write it only after a yes:

- **CLAUDE.md** (the project's own, or `.claude/CLAUDE.md` if the user keeps it private): a short section
  "Skills for this project" listing which `mjr-*` and project skills to use for commit, PR, checks and review,
  and the answers above (base branch, remote, who pushes, private folders).
- **If parallel sessions** (lead and workers):
  - a board folder, git-ignored: `.mjr/` at the repo root, added to `.git/info/exclude` (never committed),
    with `board.md`, `claims.md`, `log.md`, `lead.md` and the folders `briefs/`, `proposals/`, `inbox/`,
    `status/`;
  - `.mjr/config.json`: `{"board": ".mjr", "base": "<branch>", "heavy": [<slow scripts>], "links": [".mjr", ".claude", <private folders>]}`
    (add `"lead": "<abs path>"` only if the lead does not run in the main checkout). `.claude` is linked so
    every worktree shares the same `settings.local.json`; add `.claude` to `.git/info/exclude` too, unless the
    project commits files under it. A folder workers must never read (reference code under a clean-room rule,
    for example) is not linked: it gets a deny rule instead (below);
  - ask the user to name the lead session once (`/rename <project>-lead`) and write that name as the first
    line of `lead.md`: workers send to it, and it survives the lead's restarts;
  - the hooks in the project's `.claude/settings.local.json` (keep any hooks already there, add after them):
    - SessionStart → `python3 -I "$HOME/.claude/skills/mjr-coordinate/hooks/mjr_hooks.py" session-start`
    - PreToolUse `Edit|Write|MultiEdit|NotebookEdit` → `… mjr_hooks.py claims`
    - PreToolUse `Bash` → `… mjr_hooks.py heavy`
    - PostToolUse `Bash|Edit|Write|MultiEdit` → `… mjr_hooks.py notify` (a desktop popup with `notify-send` for
      each new worker READY/BLOCKED/DONE/PLANNING/UNDELIVERED log line, also while the lead is closed; skip it
      when the machine has no `notify-send`)
  - permissions in the same `.claude/settings.local.json` (keep any already there, add to them):
    - `"additionalDirectories": ["<abs path of the board folder>"]`. A worktree reaches the board through a
      link, so without this every worker asks the user before each write to its status file, the log or a
      proposal, even in auto-approve mode. The one entry covers everything inside the board;
    - `"deny"`: `Bash(git push:*)`, `Bash(git fetch:*)`, `Bash(git pull:*)`, `Bash(gh pr create:*)`
      (the remote is the user's; `gh` stays usable for reading, and `gh pr merge` stays open because the
      lead merges after green checks and the user's yes), plus
      `Read(//<abs path>/**)` and `Edit(//<abs path>/**)` for each folder no session may open. Leave a rule
      out only if the user said that command is allowed here.
    - tell the user these rules also bind the lead, that an open session may need a restart (or
      `/add-dir <board>`) to pick them up, and that hooks and deny rules are aids, not a sandbox: full-access
      mode is still not safe because of them;
  - test each hook with a sample input before saying it is on.

A project that keeps its private files elsewhere (for example `_x_private/plans`) points `board` there in
`.claude/mjr.json` instead of creating `.mjr/`. If `.claude/mjr.json` already exists (for example holding only
`heavy`), add the board keys to it instead of creating `.mjr/config.json`: the hooks read the
first config they find.

**Optional extra, off unless the user says yes:** enrolling this project with the chief (`mjr-chief`), so its
lead gets the chief's inbox items and reports its status. Mention it once at the end; if the user wants it, the
lead runs `chief enroll` in this project (see `mjr-chief`). Setup itself never enrolls anything.

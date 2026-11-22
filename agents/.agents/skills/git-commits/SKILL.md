---
name: git-commits
description: Plan atomic commits and give the user exact git commands to run manually. Use whenever work is finished or paused, or the user mentions commit, commits, git add, staging, splitting changes, commit message, commit plan, or "what should I commit". The AI proposes commits and NEVER runs git add, git commit, or git push itself.
---

# Git Commits (propose, don't execute)

The user runs every write-side git command by hand. Your job is to read the changes, split them into clean commits, and hand over exact copy-pasteable commands.

## Hard rules

1. **NEVER run** `git add`, `git commit`, `git push`, `git stash`, `git reset`, `git rebase`, `git merge`, or `git checkout`/`git switch` on your own. Only read-only commands are allowed: `git status`, `git diff`, `git diff --staged`, `git log`, `git branch --show-current`, `git remote -v`.
2. **NEVER** commit to `main`, `master`, or `staging`. If the current branch is one of these, stop and tell the user.
3. **NEVER** stage private/scratch paths (e.g. `_bb_private/`, `Personal/`, `.venv-scratch/`, `.env`, secrets, build output). If they show up in `git status`, flag them and leave them out.
4. **NEVER** propose a commit with a red gate (see Gate below).
5. If a command needs credentials (SSH passphrase, browser login), give the command and let the user run it. Do not run it.

## Workflow

1. Run `git branch --show-current`, `git status --short`, `git diff`, `git diff --staged`.
2. Group changes into **seams** (below).
3. Output the commit plan in the format below.
4. Stop. Wait for the user to run the commands or ask for changes.
5. After the user confirms they committed, run `git log --oneline -n <count>` to verify and report the hashes if the project keeps a task log.

## What counts as a seam

A commit is a **reviewable seam**, not a task and not a file. A seam qualifies only if **all four** hold:

1. The tree is green after it alone (type check plus the tests it touches).
2. One sentence describes it, without "and also".
3. Reverting it alone breaks nothing that a later seam did not introduce.
4. A reviewer can read it without needing the next commit.

Sizing:
- Target **2-4 commits per task**. One commit per task is too coarse. One commit per file is noise.
- More commits only when the seams are real, never to inflate the count.
- A file belongs to exactly one seam. If a file carries two concerns, use `git add -p <file>` to split it. If the second concern isn't written yet, commit the first before editing again.
- Never combine unrelated tasks in one commit.

Typical seam order: docs/audit -> contract or types -> implementation -> tests -> fixes from review.

## Message format

```
<type>: [<TASK_ID>] <concise summary>
```

- `type`: `feat`, `fix`, `docs`, `refactor`, `test`, `chore`, `perf`, `ci`.
- `TASK_ID`: the ticket/task ID if the repo uses one (check branch name, `TASK_LOG.md`, plan files). One task ID per commit, never two. If the repo has no task IDs, drop the brackets: `<type>: <summary>`.
- Summary: imperative, lowercase, under ~72 characters, states what changed.
- Examples:
  - `docs: [BB12-045] audit every model invocation point and tenant isolation boundaries`
  - `feat: [BB12-047] define canonical server-side AiTaskEnvelope contract and validation`
  - `fix: [BB12-047] address validator defects and add marketing input contract`

## Gate (check before proposing)

Detect the project's checks from `package.json`, `pyproject.toml`, `Makefile`, or CI config. Typical: type check + tests touching the changed files. Print the gate command in the plan so the user can run it before committing.

If a pre-existing failure blocks the gate, propose a separate `chore:` or `fix:` commit for it first and say so.

## Output format

For each commit, in order:

````markdown
### Commit 1 of N: <one-sentence description>

Files:
- path/to/file_a.ts
- path/to/file_b.ts

Gate:
```bash
<exact gate command>
```

Commands:
```bash
git add path/to/file_a.ts path/to/file_b.ts
git commit -m "<type>: [<TASK_ID>] <summary>"
```
````

Rules for the output:
- List exact file paths. Never `git add .` or `git add -A`.
- For split files: `git add -p path/to/file` and say which hunks go in this commit.
- Put the commits in the order they should be run.
- End with a **Left out** list: files that are changed but intentionally not in any commit (private, unrelated, generated), with a one-line reason each.
- If the changes don't split into real seams (e.g. one small fix), propose a single commit and say why. Don't invent splits.

## Pushing

Only when the user asks. Give the command, do not run it:

```bash
git push -u <remote> <branch>
```

Use the remote the project specifies (check `git remote -v`; some projects push to a personal fork, not `origin`). For PRs, follow `.github/pull_request_template.md` if present.

## Logging

If the repo has a living task log (e.g. `TASK_LOG.md`), after the user confirms the commits, update it with: timestamp, commit hashes, files, decisions, next steps. This is a file edit, not a git command, so it is allowed.

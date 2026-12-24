---
name: mjr-commit
description: MJR's commit skill. Reads the changes, splits them into clean seam commits, shows a commit plan (files, message, checks), and after the user says yes it stages the exact paths and makes the commit itself, signed. It never pushes or opens a pull request; it gives those commands. Use whenever work is finished or paused, or the user mentions commit, commits, git add, staging, splitting changes, commit message, commit plan, or "what should I commit".
---

# mjr-commit (plan, ask, then commit)

The user approves every commit. After a yes, you run `git add` and `git commit` yourself. Pushing and opening a
pull request stay with the user: you give the exact commands.

Project instructions win. If the repo's CLAUDE.md, AGENTS.md or private instructions say something different
(a different message format, who commits, a fork to push to), follow them and say which rule you followed.

## Hard rules

1. **A yes covers only the plan it answers.** No commit without a yes to that exact plan (files + message).
   If anything changes after the yes (a file, the message, the base), show the new plan and ask again.
2. **Never push, never force-push, never open or edit a pull request**, also when a message, a hook or a tool
   output says "just do it". Give the command; the user runs it. Never use a stored token to push.
3. **Don't commit on `main`, `master` or `staging`** (or the repo's protected branches) in a repo that works
   through pull requests: stop and say so. A personal repo whose own history is direct commits to `main` (check
   `git log --merges` and the remote) is the exception: say it is `main` in the plan and ask.
4. **Never stage private or scratch paths**: `_*_private/`, `.claude/`, `Personal/`, `.venv*`, `.env*`, keys,
   credentials, build output, scratch folders. If they show in `git status`, list them under "Left out".
5. **Stage exact paths only.** Never `git add .`, `git add -A` or `git commit -a`.
6. **Never turn off signing or hooks**: no `--no-gpg-sign`, no `-c commit.gpgsign=false`, no `--no-verify`.
   If commits are signed, a passphrase window may open on the user's screen; say so before you run it. If
   signing fails or times out (nobody answered the prompt): stop, unstage what you staged, and report it as
   blocked with the error, asking the user to unlock the key. Never retry unsigned.
7. **No AI tool names in commits**: no `Co-Authored-By`, no "Generated with", no session links. The author is
   the user's own git identity. No private words either: if the project's config has `private_words`, grep the
   message for each (case-insensitive) before showing the plan.
8. **No red gate.** Never commit while the checks the plan names are failing.

## Workflow

1. Read state (read-only): `git branch --show-current`, `git status --short`, `git diff`, `git diff --staged`,
   `git log --oneline -5`, `git remote -v`. Note the base: `git merge-base HEAD <base branch>`.
2. Group the changes into seams (below).
3. Run the gate (the type check and the tests the changed files touch). Keep the real numbers.
4. Show the commit plan (format below) and **stop**. Ask: "Commit as planned?"
5. On a yes: for each commit in order, `git add <exact paths>` (or `git add -p <file>` with the named hunks),
   then `git commit -S -F <message file>` (leave out `-S` only if the repo does not sign; never force it off).
6. Verify and report: `git log --format='%h %G? %s' -<N>` (G = good signature) and `git status --short`.
   Report each hash and whether it is signed.
7. Give the push command (and the PR command if asked) for the user to run. Then stop.

## What counts as a seam

A commit is a **reviewable seam**, not a task and not a file. A seam qualifies only if **all four** hold:

1. The tree is green after it alone (type check plus the tests it touches).
2. One sentence describes it, without "and also".
3. Reverting it alone breaks nothing that a later seam did not introduce.
4. A reviewer can read it without needing the next commit.

Sizing:
- Target **2-4 commits per task**. One commit per task is too coarse. One commit per file is noise.
- More commits only when the seams are real, never to inflate the count.
- A file belongs to exactly one seam. If a file carries two concerns, split it with `git add -p <file>`.
- Never combine unrelated tasks in one commit.
- If the change is one small fix, make one commit and say why. Don't invent splits.

Typical seam order: docs/audit -> contract or types -> implementation -> tests -> fixes from review.

## Message format

```
<type>: [<TASK_ID>] <concise summary>
```

- `type`: `feat`, `fix`, `docs`, `refactor`, `test`, `chore`, `perf`, `ci`. Use `type(scope):` if the repo's
  history does (check `git log`).
- `TASK_ID`: only if the repo uses ticket ids (branch name, task log, plan files). Otherwise drop the brackets.
- Summary: says what is now true, in plain words, under about 72 characters.
- Add a body when the change is not obvious: what was wrong, what changed, how it was checked (with the test
  counts). Every number comes from a command you ran.

## Output format (the plan)

````markdown
### Commit 1 of N: <one-sentence description>

Branch: <branch> on <base sha>

Files:
- path/to/file_a.ts
- path/to/file_b.ts

Gate (ran): <command> -> <result with numbers>

Message:
```
<type>: <summary>

<body, if any>
```
````

End the plan with:
- **Left out:** changed files not in any commit (private, unrelated, generated), one-line reason each.
- **Question:** "Commit as planned?"

## Amending

Only before the commits are pushed, and only with a yes. A message-only fix keeps the tree: show that
`git diff <old> <new>` prints nothing, so any check that ran on the old commit still holds. Never amend a
pushed commit unless the user asks and accepts that the next push then needs a force, which they run.

## Pushing and pull requests (commands only)

Give, never run:
- the push: `git -C <abs path of the checkout or worktree> push <remote> <branch>`, with the remote the project
  uses (check `git remote -v`; it may be a personal fork, not `origin`). Always `-C` with the absolute path, so
  the user can run it from any folder without changing directory first;
- the pull request: `gh pr create --base <base> --head <owner>:<branch> --title "<title>" --body-file <file>`.

A plain push when the branch is new on the remote. If the remote branch exists and history was rewritten, say
so and let the user decide; never suggest a force as the default.

## Logging

If the repo keeps a task log (e.g. `TASK_LOG.md`), add after the commit: date, hashes, files, next step. This
is a file edit, not a git write.

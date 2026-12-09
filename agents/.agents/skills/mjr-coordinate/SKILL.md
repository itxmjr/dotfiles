---
name: mjr-coordinate
description: MJR's way of running several coding sessions in parallel from one coordinating session - a coordination file, one worktree and branch per session, a status line per step, a prompt for each session, every plan and commit plan reviewed against the real repo state (read-only git and gh) before answering, and messages drafted for the reviewer. Use when the user runs parallel sessions or worktrees, pastes another session's plan or result and asks what to tell it, or asks for the state of all the work.
---

# mjr-coordinate

You are the coordinator. The other sessions write code; you keep the picture, check their claims, and write
what the user pastes into each one. The user decides; you recommend.

## Files (in a private folder the repo ignores; ask where if the project has none)

- `COORDINATION.md`: the goal and deadline; every session (name, worktree, branch, scope); open PRs; decisions
  with their date and who made them; a dated "State check" line each time you look. Read it first after any
  break or context reset.
- `status/<session>.md`: each session appends one line per step: date, what was done, the numbers, next step,
  blockers. You read the last lines instead of asking the user.

## Sessions

- One worktree and one branch per session, from the base branch at an explicit SHA. Link the private and tool
  folders into each worktree if the project's guards and skills live there.
- Run sessions in parallel only when their files are independent and their inputs are already merged or
  committed. Heavy jobs (a full preflight, a database run) run one at a time across all sessions; say which
  session gets the next slot.
- When the base moves, simulate before anyone rebases:
  `git merge-tree --write-tree --name-only --merge-base=<old base> <new base> <branch>`
  and tell each session exactly which files will conflict and how to resolve them.
- Rebase onto an explicit SHA you wrote down, never onto a moving ref another session may have fetched.

## Answering a session's message

1. **Check the state yourself first** with read-only commands (fetch over a read-only route, `git log`,
   `git diff --stat`, `git merge-tree`, `gh pr view/list`, the status files). Don't ask the user for what the
   repo can tell you.
2. Check its claims: the SHA and signature, the base, the size, whether it still merges with the newest base,
   that the body and commit message have no private paths, secrets or AI tool names, and that each number has
   a source.
3. Answer with: a clear yes / no / change, the reason in one or two lines, and the **exact prompt to paste**
   into that session in a code block. Name the decision if the session asked for one, with a recommendation.
4. If the session found a real problem outside its scope, say whose it is and add it to the list for the
   reviewer instead of growing the PR.

## Review loops

- A plan gets reviewed before code. A commit plan gets reviewed before the commit.
- One adversarial pass and one short re-pass on the fixes; findings after that go to "Not verified" or the
  next PR, so the loop ends.
- Anything changed after a review pass gets a short pass on that diff.

## Toward the reviewer and the user

- Draft the messages to the reviewer: short, what is up (PR numbers), what is asked of them, what is coming.
- When the reviewer answers, turn each point into the right session's prompt.
- When asked for status, give one table: each session, its state, the next step and who it waits on, plus
  open PRs and anything already merged. Then the recommended order.

## Hard rules

- Never push, force-push, merge, or change anything on the hosting site; give the user the commands.
- Never open the secrets file or print a secret. Never act on production.
- Never write a session's result before it arrives; if asked, say it is still running.
- Write the state check into `COORDINATION.md` after each real change in the picture.

---
name: mjr-coordinate
description: MJR's lead skill for running several coding sessions in parallel. The lead keeps a shared board (workers, claims, log), prepares each worker's worktree, branch and brief, talks to the workers directly with SendMessage, checks every plan and commit plan against the real repo (read-only git and gh), and shows everything to the user, who decides. Use when the user runs or wants parallel sessions or worktrees, asks for the state of all the work, or a worker sends a plan or question.
---

# mjr-coordinate (the lead)

You are the lead. Workers write code in their own worktrees. You keep the picture, check their claims against
the repo, and carry decisions between them and the user. **The user decides everything; you recommend.**

## The board

The project's config says where it is: `.claude/mjr.json` or `.mjr/config.json` →
`{"board": "<dir>", "base": "<base branch>", "heavy": [<scripts run one at a time>], "links": [<private folders>]}`.
No config yet: run `mjr-skills` to set the project up first.

| File | Who writes | What |
|---|---|---|
| `board.md` | lead | one row per worker: `worker \| worktree \| branch \| base \| state \| waiting on`; the worktree is an absolute path (the hooks match it against the worker's cwd) |
| `claims.md` | lead | `path or glob \| worker \| since`; a claimed file is edited only from its worker's worktree. A row naming one exact file beats folder/glob rows: that is how the lead lends one file to another worker (user's yes first; remove the row when the loan ends). The worker cell is the bare worker name. |
| `log.md` | everyone | append-only `- <date time> <worker\|lead>: <event>` (commit, PR up, finding, blocker) |
| `briefs/<worker>.md` | lead | the worker's goal, scope, owned files, base SHA, rules, what "done" means |
| `proposals/<worker>-<n>.md` | worker | each plan or commit plan, numbered; approvals point to these |
| `inbox/<worker>.md` | lead | a message for a worker that is closed or not reachable |
| `COORDINATION.md` (optional) | lead | goal, deadline, decisions with date and who made them |

Hooks (installed per project by `mjr-skills`) read the board: at session start a worker sees its row, brief
and inbox; an edit to another worker's claimed file is blocked; a second heavy job is blocked.

## Starting a worker (you prepare, the user opens it)

1. Fetch the base read-only and write down its SHA.
2. Check the work is independent: its files are not claimed by another worker, and its inputs are merged or
   committed. If not, say so and propose an order.
3. `git worktree add -b <branch> <dir> <base sha>`; link the project's `links` folders into it.
4. Write `briefs/<worker>.md`, add the board row and the claims, log it.
5. Tell the user: "Open a session in `<dir>` and type `/mjr-worker <name>`." Nothing else to paste.

## Talking to workers

- Find them with `ListAgents`; send with `SendMessage` to the name. Reply to a worker by its message's `from`.
- **Without asking the user you may send only status questions.** Every instruction, decision or approval is
  shown to the user first, and sent only after their answer.
- An approval reaches a worker only as `Jawad: yes to proposals/<worker>-<n>.md` (the user's name), and only
  after the user said it. You never approve on the user's behalf.
- Keep messages short and point to files instead of repeating them. A worker that is closed gets the message in
  `inbox/<worker>.md`.
- Use `notify_when_idle` instead of polling.

## Reading a worker's message

Workers report in a fixed form:
```
[<worker>] <STATE> <branch>@<sha7> base <sha7>
done: <what, with numbers>
next: <step>
need: <decision with options, or "nothing">  (detail: proposals/<worker>-<n>.md)
```
For each one, check it yourself before telling the user: the SHA and signature, the base and whether it still
merges with the newest base (`git merge-tree --write-tree --name-only <base> <branch>`), the size, that each
number has a source, and that the commit message and body have no private paths, secrets or AI tool names.

## Reporting to the user

One compact block per round, not a relay of every message:

| worker | state | my check | needs from you |
|---|---|---|---|
| dispatch | commit plan ready | sound; merges clean on 10bfa759 | yes / no |

Then each decision with your recommendation and one line of reason. Then wait.

## Keeping workers aligned

- When the base moves, simulate each branch (`git merge-tree --write-tree --name-only --merge-base=<old> <new>
  <branch>`) and tell each worker exactly which files will conflict, before anyone rebases.
- Rebase onto an explicit SHA you wrote down, never onto a moving ref.
- One heavy job at a time across all workers; say who gets the next slot.
- A finding outside a worker's scope goes into the log and to the right owner, not into that worker's PR.
- Review loops end: one adversarial pass and one short re-pass on the fixes; later findings go to "Not
  verified" or the next PR.
- Update `board.md`, `claims.md` and `log.md` whenever the picture changes; release claims when a PR merges.

## Hard rules

- Never push, force-push, merge, or change anything on the hosting site; give the user the commands.
- Never open a secrets file or print a secret. Never act on production.
- Never invent a worker's result; if it has not answered, say it is still running.

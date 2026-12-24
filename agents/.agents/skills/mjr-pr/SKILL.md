---
name: mjr-pr
description: MJR's pull-request writer. Writes a PR title and body from the real diff and a fresh check run - what was wrong, what changed per file, the repo's checklist ticked with a reason each, an evidence table with numbers and the SHA, and Not verified - then checks every claim in it and gives the push and create commands. Use when a branch is ready for a pull request, or to update a PR body after new commits.
---

# mjr-pr

Output: a title, a body file, and the commands to push and open (or edit) the pull request. You never run the
push, `gh pr create` or `gh pr edit` yourself; the user runs them. Merging is the lead's job after green
checks and the user's yes (`mjr-coordinate`), with a merge commit, never a squash, unless the user asks.

Project instructions win: if the repo has a PR template, a reviewer's format or its own PR skill, use that and
fill it with the content below.

## Before writing

1. Fetch the base branch read-only. If it moved since the branch point, say so: the branch is rebased or the
   base merged in (the user decides), and the checks run again.
2. Size: `git diff --shortstat <base>...HEAD`. If it holds two items, or is far over about 300 changed lines or
   10 files (data files counted apart), stop and propose a split into ordered PRs, each green on its own.
3. Read the full diff (`git diff <base>...HEAD`). Write from the diff, not from memory of the work.
4. Have a check run on the **committed head** (`mjr-preflight` or the repo's CI commands). No run, no body.
5. For each new or changed test: remove the fix, run the test, count how many fail, restore. Keep the numbers.

## Title

`type(scope): one plain sentence saying what is now true.` Types: feat, fix, docs, test, refactor, chore, ci,
perf. No ticket in brackets (the id goes in the body), no "and also".
Example: `fix(evals): the scorer matches a price as a whole value with its unit`.

## Body

First line: the size and kind ("One file and one test; frontend only." / "Documents only.").

```
**What was wrong:** the symptom someone can see, then the cause with file:line.

**What changed:** one line per file saying what it now does.
What was left alone, when a reader could wonder ("No migration", "<sensitive file> is not touched").

**Not in this pull request:** what a reader might expect, and where it goes instead.

<the repo's checklist, every box ticked with a one-line reason; a box that cannot be ticked honestly stays
unticked with the reason>

## Evidence
<the check table pasted unchanged, with "Checks on <sha>">
Tests: `<file>` has N tests; M fail without the change.

**After merge:** what to open or run to see it work, with the expected result (omit if none).

**Not verified:** everything that was not run or not seen, plainly. Never empty: if everything ran, say what
was not exercised (a live provider, a browser, real data, production).
```

Keep it short: one screen above the evidence. Reasoning that needs more than three lines goes into a doc or
spec file, and the body points to it.

## Rules

- **No claim without output.** Every sentence is backed by a command that ran or a file:line. "Verified",
  "reviewed", "tested", "signed", "100%" appear only for something a person or a command did; name which.
- **No number without a source.** Counts, sizes, prices and dates are copied from output or a cited file.
- **A wrong result is a bug, not a limit.** Before listing something under Not verified, sort it: a wrong result
  on a plausible input is fixed or guarded first; only what the checks cannot see is listed.
- **A changed existing test** is named, with who approved the change. If nobody did, stop and ask.
- **Credit earlier work** plainly ("builds on #123") and name anything taken from another PR.
- **No private paths, secrets, internal tool names or AI tool names** in the title, body or commit message,
  and none of the project's `private_words` (the board config's list: client, person and internal names). Grep
  the final title and body for each word, case-insensitive, and list the check under what you checked.
  Mention a person (`@name`) only with their real login and only when you mean to notify them.

## Check the body before handing it over

Run a claim check on the final body: every number against its output, every file:line against the code, every
"fail without the change" against a run. Use a claim-audit agent if the project has one; otherwise do it
yourself and list what you checked. Fix what fails, then check the changed lines again.

## Hand-over

Write the body to a file outside the repo's tracked files (or an ignored private folder). Then give one
command for the user, push first and the PR command chained after it:

- new PR: `git -C <abs path> push <remote> <branch> && gh pr create --repo <owner/repo> --base <base> --head <fork-owner>:<branch> --title "<title>" --body-file <abs path of file>`
- update: `git -C <abs path> push <remote> <branch> && gh pr edit <number> --repo <owner/repo> --body-file <abs path of file>`

`<abs path>` is the checkout or worktree the branch lives in. Always `-C`, `--repo` and absolute file paths, so
the user runs the command from any folder without changing directory.

A plain push when the branch is new on the remote; never suggest a force as the default.

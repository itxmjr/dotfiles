---
name: mjr-review
description: MJR's adversarial review of a pull request or branch. Checks it out in a separate worktree, runs the checks, tries to break its tests, validators and gates with wrong input and by removing the fixes, checks every claim in the body against the code, and reports only findings it reproduced, each with file:line and the command. Use when asked to review or sign off a PR, or on your own branch before opening one. Argument: a PR number or a branch.
---

# mjr-review <PR number | branch>

Output: a review file the user reads, edits and posts. You never comment, approve or request changes on the
hosting site yourself.

## 1. Get it, read-only

- PR: fetch its head into a local ref and add a detached worktree (`git worktree add --detach <dir> <ref>`).
  Save the title and body (`gh pr view <n> --json title,body,files,headRefOid`).
- Branch: a worktree on that branch, or the current checkout if it is clean.
- Read the whole diff yourself first: `git diff <base>...HEAD`. Then read what it says it implements (the issue,
  the spec, the acceptance lines) and list those lines one by one.

## 2. Run the checks

Run `mjr-preflight` (or the repo's CI commands) in the worktree. Compare its numbers with the numbers in the
body; any difference is a finding.

## 3. Attack it

Independent reviewers see more than one. If the environment has review agents (an adversary, a claim
auditor, a security or tenant-safety reviewer), start them in parallel, each with the worktree path, the diff
range and the saved body. Give them the code, not your suspicions. Without agents, do each pass yourself:

- **Adversary:** for each new test, validator, scorer or gate: remove the fix and see the test fail; feed it a
  wrong answer, a generic answer, a partial run, a hand-written file, an edge input. Run mutants on a scratch
  copy only, never in the worktree.
- **Claims:** every sentence and number in the body against the code and the command output that should back it.
- **Safety:** writes without an explicit flag, writes to the wrong environment or account, secrets in code or
  logs, money or quota side effects, cross-user or cross-tenant reads, edited migrations or guard tests.

## 4. Reproduce before reporting

Re-run each finding yourself. Keep it only if you saw it happen: a command and its output, or a file and line
that plainly shows it. What you could not reproduce goes under "Not confirmed". Judge severity by what a user
or their data would see, not by how the code looks.

A finding must hold against a correct answer worded another way: if a rule would also flag correct output,
report it as a question for the author, not as a failure.

## 5. Write the review

```markdown
**Verdict:** approve / needs more work, on <head sha>.

**What is right:** what you checked and found correct (short, specific).

**Findings** (most serious first):
1. What happens. The smallest input or command that shows it. `file:line`. What is required (the outcome,
   not the code).

**Acceptance lines:** each one met / not met / not checked, with the evidence.

**Checks:** the preflight table, and any number that differs from the body.

**Not confirmed:** findings that could not be reproduced.

**Not verified:** what this review did not run or could not see.
```

Plain sentences. No praise padding, no invented severity.

## 6. Clean up

Remove the worktree and the fetched ref. Leave no containers or scratch copies running.

## Re-review

After the author's fixes, review only the fix diff, once. Findings after that pass are listed for the author
to decide, so the loop ends.

---
name: mjr-preflight
description: MJR's local CI run. Reads the repo's CI config and runs the same steps locally, in the same order, then prints an evidence table (check, result, numbers, SHA) to paste into a pull request. Use before proposing a commit, before every pull request, and whenever someone asks whether a branch is green.
---

# mjr-preflight

Goal: know before pushing what CI will say, and have numbers a reviewer can trust.

If the repo already has its own preflight script or skill, use it and stop here.

## 1. Find what CI runs

Read the CI config (`.github/workflows/*.yml`, `.gitlab-ci.yml`, `azure-pipelines.yml`, `Makefile`,
`package.json` scripts, `pyproject.toml`, `deno.json`). List every job and step in order, with its exact
command, working directory, environment variables and service containers (a database, Redis). Show the list
before running anything heavy.

Steps you cannot run here (a cloud deploy, a secret-only step, a hosted service) are listed as "not run here",
never dropped.

## 2. Run it

- Start from a clean install the way CI does (`npm ci`, `uv sync --frozen`, `pip install -r …`), not from a
  stale `node_modules`.
- Run long jobs in the background and wait; independent jobs may run side by side, as CI runs them.
- **One heavy run per machine at a time** (a database job, a full suite): check first that no other run is
  going (`pgrep -f <script>` or the lock file the repo uses), and wait for it.
- Never edit a guard test, a baseline or a snapshot to get to green. Change the code, or report the failure.
- A failure is reported with the relevant lines of its log.

## 3. Evidence table

```markdown
Checks on <sha> (clean install, full run):

| Check | Command | Result |
|---|---|---|
| Type check | `npx tsc --noEmit` | 0 errors |
| Unit tests | `npx vitest run` | 412 passed, 1 skipped (58 files) |
| Lint | `npm run lint` | 0 errors, 3 warnings (base: 3) |
| DB tests | `scripts/test-db.sh` | 2,966 passed, 0 failed |
| Build | `npm run build` | pass |
| Deploy step | — | not run here (needs secrets) |
```

- Numbers are copied from the output, never rounded or retyped from memory.
- Say what kind of run it was: full or partial, clean install or not, committed head or uncommitted changes.
  **Only a full run on the committed head is pull-request evidence.** A partial run is for the inner loop.
- Save the table and the logs under a folder git ignores (for example `$(git rev-parse --git-dir)/preflight/
  <time>-<sha>/`), so they survive a reboot and never get committed.

## 4. When the base moves

If the base branch moved after the run, say so. When the new base touches files of this branch, the run must
be repeated after the rebase or merge; when it touches none, say that (with the file list) and the run holds.

## Inner loop

While working, run only what the change touches (the one test file, the one job). Run the full preflight
once, on the final committed head, before the commit plan or the pull request.

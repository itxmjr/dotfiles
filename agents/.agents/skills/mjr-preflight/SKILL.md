---
name: mjr-preflight
description: MJR's local CI run. Reads the repo's CI config and runs the same steps locally, in the same order, then prints an evidence table (check, result, numbers, SHA) to paste into a pull request. Use before proposing a commit, before every pull request, and whenever someone asks whether a branch is green.
---

# mjr-preflight

Goal: know before pushing what CI will say, and have numbers a reviewer can trust.

If the repo already has its own preflight script or skill, use it (with the planner below) and stop here.

## 0. Run only what can change (the planner)

A full run costs the user 20+ minutes. Before any run, ask the planner which jobs must run again:

```bash
python3 -I "$HOME/.claude/skills/mjr-preflight/bin/preflight_plan.py"          # text; --json for scripts
```

It compares HEAD with the newest green run of each job (saved runs, see "Evidence table") and says per job
RUN or REUSE, with the reason:
- **comment-only or no-effect changes** since a green run: REUSE; tests that name such a file still run on
  their own (they may read its source). Directive comments (`eslint-disable`, `@ts-ignore`, …) count as code.
- **files that came only from the base** (a merge) and that this branch does not touch: REUSE, listed.
- **anything else**: RUN the jobs whose files changed (by default every job: narrow it only with a job map).
- **notes**: the base moved and touches this branch's files (merge first), or an order-sensitive name such
  as a migration version no longer sorts after the base's newest (rename first).
- when everything is reused it prints the line for the pull-request body.

Config: the `"preflight"` key of `.claude/mjr.json` or `.mjr/config.json` (all optional):
`{"runs": "<saved runs dir; default: <board>/results/preflight with a board, else <git-dir>/preflight>", "base": "origin/<branch>", "jobs": {"<job>": "*" | ["<glob>"]},
"tests": ["<test globs that may read source>"], "no_effect": ["<globs no check reads>"],
"order_sensitive": ["supabase/migrations/*.sql"]}`. Leave `no_effect` empty unless you are sure nothing reads
those files (tests often read docs and baselines).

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
- **Always force:** a task runner's cache replays old results (and can hide skipped tests when its cache key
  ignores an environment variable). Run with its no-cache flag (`turbo run <task> --force`, `nx … --skip-nx-cache`,
  or the repo's equivalent); a cached result is never evidence.
- A first run may download tools or test servers (a database, a workflow test server): allow for it in the
  timeout, and say in the table when a step failed on a download rather than on the code.
- Run long jobs in the background and wait; independent jobs may run side by side, as CI runs them.
- **One heavy run per machine at a time** (a database job, a full suite). Queue behind a running one with
  `python3 -I "$HOME/.claude/skills/mjr-machine/hooks/mjr_machine.py" wait-heavy && <command>` (or the
  repo's lock file; see `mjr-machine`). Never a hand-made `pgrep -f`/`ps | grep` loop: it matches its own shell and waits forever.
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
- Save the table and the logs in the folder the planner prints as "saved runs" (`<board>/results/preflight/`
  with a board, so every worktree shares them and they outlive a removed worktree; else `<git-dir>/preflight/`),
  as `<UTC time>-<sha>/`, so they survive a reboot and never get committed. Save `record.json` beside them
  (`{"sha", "dirty", "clean", "base", "jobs": {job: "pass"|"fail"}, "rows": {job: [table rows]}}`): it is what
  the planner reuses.
- A reused row says so: `pass (reused from <sha>)`, and the header names the reused jobs. Reuse is evidence only
  when the planner said REUSE; the body says which SHA each check ran on and what changed after it.

## 4. When the base moves

If the base branch moved after the run, say so. When the new base touches files of this branch, the run must
be repeated after the rebase or merge; when it touches none, say that (with the file list) and the run holds.
The planner checks both, and also order-sensitive names (two branches can pick the same migration version
without any file conflict).

## Inner loop

While working, run only what the change touches (the one test file, the one job). Run the full preflight
once, on the final committed head, before the commit plan or the pull request.

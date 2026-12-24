---
name: mjr-machine
description: MJR's heavy-job guard for one machine shared by several sessions. A hook lets a heavy job (build, e2e, local CI, a test database) start at once when it runs alone, and next to others only while the machine has room (job count, load, free memory); otherwise it blocks the command and gives the queue command. Works in any project, with or without parallel sessions or a board. Use when a heavy command was blocked, before starting a long build or test run while other sessions work, to see what is running, or to set the guard up in a project.
---

# mjr-machine

Several sessions on one machine can each start a build or an e2e run, and together they make every run slow
or kill it for memory. This guard lets one heavy job run at a time freely, and a second only while there is
room.

## The rule

- A command is heavy when its first words match an entry of the config's `heavy` list (`"pnpm test"`,
  `"turbo"`, `"./scripts/preflight.sh"`). Matching works after `cd x &&`, `VAR=1`, `time` and `nice`, after
  package runners (`npx`, `pnpm exec`, `pnpm run`), and inside `sh -c '…'` and `$(…)`. A word inside quotes, a
  file name, a grep pattern or a log line is never a heavy job.
- Alone, a heavy job always starts. Next to others it starts only while fewer than `machine.max_jobs` run
  (default 2), the 1-minute load is at most `machine.max_load` (default: the CPU count), and at least
  `machine.min_free_gb` of memory is free (default 6). Running jobs are counted one per checkout.
- Otherwise the hook blocks the command and prints what is running.

## When a command is blocked

Queue behind the running job with the command the block message gives, in the background if the wait may be
long:

```
python3 -I "$HOME/.claude/skills/mjr-machine/hooks/mjr_machine.py" wait-heavy [max_seconds] && <your command>
```

It exits 0 when the machine has room (checked twice, a few seconds apart) and 3 after `max_seconds` (default
7200). Never write your own `pgrep -f` / `ps | grep` wait loop: it matches its own shell and waits forever.
To see what runs now: `… mjr_machine.py status`.

## Setting it up in a project

1. Config, first found: `.claude/mjr.json`, then `.mjr/config.json` (the board config, if the project has one):
   ```json
   {"heavy": ["pnpm test", "turbo", "./scripts/preflight.sh"],
    "machine": {"max_jobs": 2, "max_load": null, "min_free_gb": 6}}
   ```
   List the commands that are slow or memory-hungry: builds, e2e, local CI, scripts that start databases.
   `max_load: null` means the CPU count.
2. Hook, in the project's `.claude/settings.local.json` (keep the hooks already there): PreToolUse `Bash` →
   `python3 -I "$HOME/.claude/skills/mjr-machine/hooks/mjr_machine.py" heavy`.
3. Check it: `bash "$HOME/.claude/skills/mjr-machine/tests/run.sh"` (all pass), then `… mjr_machine.py status`
   in the project.

Projects set up before this skill existed call `mjr-coordinate/hooks/mjr_hooks.py heavy`; that script forwards
to this one, so they keep working unchanged.

No config, or no `heavy` list: the hook does nothing. A hook error never fails a tool call.

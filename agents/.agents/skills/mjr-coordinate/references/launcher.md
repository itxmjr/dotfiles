# Opening worker sessions (the launcher)

The board config's `launcher` says who opens a worker's session. `auto` (the default) means orca when it is
installed, else the plain CLI, else manual. `mjr_hooks.py config` prints the launcher in effect, and the lead's
session start shows it too. Before every launch: count the active workers against `max_workers` (default 6; the
session-start line: rows above "## Finished" whose status is not STOPPED or DONE), and if the count is
reached, finish or stop one first, or ask the user. In `auto` mode the lead may launch only when `launches` is
in `auto_scope`; otherwise each launch is the user's yes.

## orca

Launch, once per worker. Write each command out in full; in zsh a loop with `set -- $pair` does not split words:

```
orca agent launch --agent claude --worktree path:<abs worktree> --model <model id> --effort <level> \
  --prompt "/mjr-worker <name>" --json
```

- A plain `git worktree add` worktree works with `path:`. The model and effort come from the brief.
- **Permission mode:** the launch has no flag for it. A launched chat follows orca's default for new sessions, or
  (when that is "own") the project's `.claude/settings.local.json` `permissions.defaultMode`. With neither, every
  tool call waits for "Allow". Check this once per project before the first launch.
- **The lead never answers a permission prompt.** `orca agent read <id>` shows one as `[approval] Allow …?`; tell
  the user.
- **Names:** the worker's session name is generated (for example `phase1-data-cb`). SendMessage uses the name that
  `ListAgents` shows; orca's ids are separate. Write both into the board row's notes.
- **Nudge** a chat that stopped mid-turn: `orca agent send <id> "<text>"`.
- **Switch the model** (for example plan on the strong model, build on the mid one): `orca agent send <id> "/model
  <id>"`, sent only when `orca agent list` shows the worker done. Sent while it is busy, it is queued until that turn
  ends. Confirm it with "Set model" in `orca agent read <id>`. In `auto` this needs `model_switches` in `auto_scope`.
- **After a machine restart** the worker processes end but orca keeps the chats: `orca agent send <id> "<text>"`
  resumes one. SendMessage cannot reach a worker until it runs again.

## claude-cli (to be tested)

Not built or tested yet. The plan: open the worker with the plain CLI in its worktree (`claude` with the model,
the effort and the first prompt `/mjr-worker <name>`) in a new terminal or a detached multiplexer window. Until it
is tested, treat this launcher as manual, and tell the user it is the next one to try.

## manual

Tell the user: "Open a session in `<dir>`, set the model the brief names (`/model <name>`), and type
`/mjr-worker <name>`." Nothing else to paste. Match the worker by its board row when it appears in `ListAgents`.

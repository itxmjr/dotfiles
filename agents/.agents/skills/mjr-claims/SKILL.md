---
name: mjr-claims
description: MJR's file ownership guard. A claims table says which worker owns which paths (or that a path is locked); a hook blocks an Edit or Write to a path that is not yours, and warns when a Bash command (a formatter, a script, a git checkout) changed one. Works with parallel sessions on a board (mjr-coordinate) or in a single session that only locks generated or vendor files. Use when an edit was blocked or a CLAIMS-WARN appeared, when claiming, lending or locking paths, or to set the guard up in a project.
---

# mjr-claims

When several sessions work in one repo, each in its own worktree, nothing stops one of them from editing
another's files except this guard. It also lets a single session protect paths nobody should touch.

## The claims table

`<board>/claims.md` (with a board), or the file the config names in `"claims": {"file": "<path from the repo
root>"}`. Rows: `| path or glob | owner | since |`.

- **Owner** is a worker name from the board (the row whose worktree is this checkout) or `locked`: nobody edits
  it, the lead included.
- **The most specific row wins:** a row naming the exact file, then the longest literal part before the first
  `*` or `?`, then the longest pattern. So a worker's `src/a/*.ts` inside another worker's `src/` is theirs,
  and the lead lends one file with an exact row (the user's yes first; remove the row when the loan ends).
- Two equally specific rows with different owners are a conflict: the edit is blocked until the lead fixes them.
- Patterns are literal except `*` (which also crosses `/`) and `?`. `app/[orgId]/page.tsx` and `(group)/`
  match as written.
- From any checkout but the lead's, the board's `mode.md` and the config files (`.claude/mjr.json` and
  `.mjr/config.json`, also one that does not exist yet) cannot be edited at all, nor `board.md`, `claims.md`,
  `lead.md`, `briefs/` and `inbox/`. A worker writes only its own `status/<name>.md`, its `proposals/<name>-*.md`
  and the log. A config's `lead` naming a worker's worktree is never trusted.
- Nobody edits a file inside another checkout of the repo (another worker's worktree, or the lead's): edit only
  in your own worktree.

## When an edit is blocked or a CLAIMS-WARN appears

- Blocked edit: do not work around it (no Bash `sed`, no copy-and-move). Tell the lead what you need changed
  (SendMessage), or with no board ask the user.
- CLAIMS-WARN after a Bash command: the command already ran. Put back only your own changes to the named files
  (look at `git diff <path>` first; never discard someone else's work), then report it. Run formatters and
  scripts only on paths you own, never on the repo root.

## Setting it up in a project

1. The claims table (above). With a board, `mjr-coordinate` writes it; without one, set `claims.file` in
   `.claude/mjr.json` or `.mjr/config.json`.
2. Hooks, in the project's `.claude/settings.local.json` (keep the hooks already there), with
   `H="$HOME/.claude/skills/mjr-claims/hooks/mjr_claims.py"`:
   - PreToolUse `Edit|Write|MultiEdit|NotebookEdit` → `python3 -I "$H" claims`
   - PreToolUse `Bash` → `python3 -I "$H" snapshot`
   - PostToolUse `Bash` → `python3 -I "$H" check`
3. Check it: `bash "$HOME/.claude/skills/mjr-claims/tests/run.sh"` (all pass).

The Bash pair costs two `git status` calls per Bash command (about 80 ms in total on a 400-file repo);
`"claims": {"bash_warn": false}` turns it off and leaves the Edit/Write guard on.

Projects set up before this skill existed call `mjr-coordinate/hooks/mjr_hooks.py claims` (and
`claims-snapshot`, `claims-check`); that script forwards to this one, so they keep working unchanged.

No config, or no claims table and no board: the hooks do nothing. A hook error never fails a tool call.

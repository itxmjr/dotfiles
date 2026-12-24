# Stopping and resuming all workers

## Stop all (before a machine restart, the end of the day, or on the user's word)

1. Send each live worker one message: "stop: finish the step you are on, leave the tree clean (commit what has a
   yes, otherwise leave it uncommitted but intact), write your status file with the state STOPPED, append a log
   line, report, then stop." No new step after that. A STOPPED worker no longer counts against `max_workers`.
2. Wait for every report. A worker that does not answer: read its chat (`orca agent read <id>` with the orca
   launcher) or ask the user to look.
3. Check each worktree: `git -C <wt> status -s` and `git -C <wt> log -1 --format='%h %G? %s'`. Write the board's
   state column ("stopped: <what is next>") and a `- <time> lead: STOPPED all (<n> workers)` log line.
4. Tell the user what is stopped, what is uncommitted where, and the order to resume in.

## Resume

1. Start the lead first (its session-start checklist), then read every status file and the log since the stop.
2. Re-check each base SHA against the local refs. If the base moved (the user fetched), simulate each branch
   (`git merge-tree --write-tree --name-only <new base> <branch>`) before anyone rebases.
3. Wake each worker in the order agreed. orca keeps its chats across a restart, so use
   `orca agent send <id> "resume: read your status file and the inbox, then go on"`. Otherwise use the launcher
   in effect (references/launcher.md). Each worker re-reads its brief, status and inbox (mjr-worker "Start").
4. Log `- <time> lead: RESUMED <workers>`.

## Signing round

Several workers committing in one round share one signing key: its passphrase prompt opens on the user's screen
and times out if nobody answers. With `signing_reminder` (default true), before a round of two or more commits
ask the user to unlock the key, and suggest a longer cache (for gpg, `default-cache-ttl` in gpg-agent.conf). A
worker whose signing times out stops, unstages and reports BLOCKED; it never commits unsigned.

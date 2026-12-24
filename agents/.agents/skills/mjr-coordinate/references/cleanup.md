# Cleanup (the lead's, in one batch)

Do it whenever a worker's PR merges, and offer it when the user asks for the status. Show the list first (what,
why, the rollback), then act on one yes: the user's, or in `auto` the lead's own only when `merged_cleanup` is in
`auto_scope` (deleting **unmerged** work is never in scope). The project's own rules win (who merges, a
destructive-command hook).

1. **Board:** release the worker's claims; move its row to the "Finished" list (its PRs with their merge SHAs);
   add the project's task-log line if it keeps one. A follow-up found in review goes on the board's follow-up list.
2. **Branches and worktrees of merged work:** check each is clean (`git -C <wt> status -s` prints nothing) and its
   PR is merged (`gh pr view <n> --json state`). Write `<branch> <full sha>` into a deleted-branches file on the
   board, then `git worktree remove <wt>` (also the worker's gate and scratch worktrees) and `git branch -D
   <branch>` (a squash merge needs `-D`). A dirty worktree or an unmerged branch is never forced: ask.
3. **Next work gets a new worktree** from the fresh base, named for the item; a merged branch's worktree is
   removed, not reused. A detached worktree that is only checked out (a worker's next item starts elsewhere) is
   also removed.
4. **Main checkout:** after the user fetched, fast-forward only (`git merge --ff-only`) and only when clean.
5. **Files the user drops in the repo root** (results, handover notes): move them into the private folder, into a
   folder named for the work; never commit them.
6. **Now and then, listed with sizes first:** private-folder bulk that the base already holds (old run outputs,
   copies of merged docs), scratch folders in `/tmp`, Docker volumes and build cache. Never Docker images, never
   anything the user did not see in the list.

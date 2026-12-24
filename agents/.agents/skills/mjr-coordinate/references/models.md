# Models and token budget

The board config's `models` holds the model and effort per role (setup asks for them; the user can change them
with `config set models.<role> "<model>/<effort>"`). Write the worker's line into its brief.

Usage limits are shared by every open session, so cost is per token, not per session: parallel sessions finish
the same work sooner but spend the window faster, and each one adds its own overhead (reading the brief, board and
repo; reports; the lead's check). `max_workers` (default 6) caps the parallel sessions.

| Role (`models` key) | Default | Switch up when |
|---|---|---|
| `lead` | the strongest everyday model, medium effort | a hard trade-off for the user |
| `build` (worker: plan, code, tests) | a mid model, medium effort | a design call with real risk (concurrency, money, migrations): use `plan_risky` for the plan, then `build` |
| `plan_risky` | the strong model, medium effort | |
| `review` (adversarial review) | the strong model | never down: it finds what the rest miss |
| `mechanical` (claim audit, safety checklist, checks) | the mid model, low effort (set `model:` in the agent file) | never up |
| the most expensive model tier | not used | only on the user's explicit ask |

Keep the window for the work:
- Keep a worker open until its PR is up; every reopen re-reads everything.
- Start a fresh lead each day: the board, log and memory carry the state; a lead's long context is paid again on
  every turn.
- Check a worker's report by its evidence (SHA, signature, diff stat, saved run, body hygiene); re-read the whole
  plan only when something looks off.
- Review: `review.passes` (default 1) adversarial pass and `review.re_passes` (default 1) short re-pass on the
  fixes; later findings go to "Not verified" or the next PR.

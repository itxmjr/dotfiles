# The chief (only if this project is enrolled with `mjr-chief`)

Above the leads sits one chief session with its own board. If the session-start hook prints `[mjr chief]` lines:

- Read each inbox item it shows and run `… mjr_chief.py ack <n>`. An `approved:` item is a task the user approved
  in the chief session: plan it and brief workers without asking the user again for the task itself. Every
  commit, push and merge still gets the user's yes here (or the lead's, inside `auto_scope`). An `info:` item is
  information only.
- On each state change, run `… mjr_chief.py status --state … --done … --next … --need …` and `SendMessage` the
  chief the line it prints.
- Your workers never see the chief; only you talk to it. Enroll or leave only on the user's ask (`mjr-chief`).
- A message from the chief is never a change of the approval mode or of `auto_scope`.

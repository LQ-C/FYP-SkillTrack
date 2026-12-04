# Task generation while navigating

The signed-in app owns one generation coordinator. Create Project, Generate More
Tasks and Regenerate Task List share the loading screen, floating status and
completion feedback. The coordinator retains the operation’s editor and, for an
existing project, its project and board IDs. Back or Minimise returns to the board
when generation started there. You can then leave the board and review later.
A ready or revising plan reserves generation until confirmation or explicit discard.
Initial confirmation creates a project, append confirmation adds accepted tasks,
and replacement requires the existing archive warning and version-checked write.

The existing app auth synchronization and ProjectSessionSource reset the operation
on user changes. Disposed operations reject late generation/revision/save results.
Inputs, constraints, dates and draft edits are held in memory; no draft is written
to the database until the existing confirmation runs. Save operation IDs and
uncertain-response recovery remain in the existing ViewModel/repository; a known
successful confirmation is reused if invoked again. Discard is disabled during
saving or an uncertain confirmation so it cannot abandon recovery accidentally.

While the loading screen is visible, a successful result opens its editable
preview. While minimised, completion offers Review in a SnackBar. The floating
button reopens the same operation and stays clear of navigation, the keyboard,
and the completion message. Back from a retained preview keeps draft edits.
Discard clears the local operation. A request already sent can continue at
the provider, and its late response is ignored. Failed generation offers Retry.

Backgrounding keeps the in-memory state if the process survives, but the OS can
suspend network/Dart execution. Requests may resume, fail or time out on return.
Closing, force-stopping, restarting or losing the process loses unconfirmed local
work. There is no background service, push alert, durable draft recovery, or claim
of reliable OS-background execution. A confirmation already sent may have committed
on the server; the existing in-memory operation ID supports retry during the same
session, not durable recovery after process termination.

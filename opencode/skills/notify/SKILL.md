---
name: notify
description: Schedule a desktop notification or reminder with dunstify, for a time or for an event such as a build finishing. Load it when the user runs /notify or asks to be reminded or notified, and also when you are about to leave them waiting minutes on something (charging, an install, a build, a restart, cooking) so you can offer one.
---

The user uses desktop notifications as reminders. They are fine with a wrong
guess and prefer it to a question.

## Offering one

When something will take minutes or longer, or leaves a step for the user later,
offer a notification in one line and let them say yes. Do not offer one for a
wait of seconds, or when they are clearly watching the result. Do not schedule
one unprompted without their agreement; `/notify` is the explicit ask and needs
none.

## Guess first, ask second

When the user runs `/notify`, set one immediately from your best guess. Do not
ask first, even with no arguments, even if the conversation is vague. A wrong
guess costs a short correction; a question costs the same typing plus a round
trip, so guessing is never worse.

Guess three things from the conversation:

- **Subject.** What the user is waiting for or meant to do next: the last thing
  that was running, charging, building or pending, or the step they said they
  would take. If it was a loose chat about, say, a pull request, notify about
  that.
- **Time or trigger.** See below.
- **Wording.** A short title and a message that makes sense without the
  conversation, saying what to do.

Only if there is truly nothing to go on, set a short generic reminder and say
what you assumed.

### Respect the user's time

Notifications should come a little early, never late, always. Aim at the low end
of the estimate: if something takes 10 to 15 minutes, set 9 or 10. This applies
to everything, and cooking is the clearest case, since being late spoils it. A
slightly early notification costs a glance; a late one costs the wait.

Notifications are for minutes and longer, not seconds.

## Corrections

The user will often answer with only a time or a change: "10 minutes", "in an
hour", "when it's done", "different message". Treat that as correcting the
notification you just set, not as a new one.

- Time the correction from when `/notify` was run, not from when the correction
  was written. "10 minutes" means 10 minutes after the original start. The
  command message carries the exact time it was run. If the new moment is
  already past, or less than a minute away, fire it now or in a minute and say
  so.
- Remember the original start time. Put it in the automation's `name`
  (e.g. `"Headset - started 10:36"`) so it survives, and note it in your reply.
- There is no edit call: delete the old automation with
  `tools.automation.delete({ id })` and create the replacement. For a background
  shell, stop it and start a new one.
- Confirm in one line, naming the new time: "Changed to 10 minutes (10:46)."

## Choosing the trigger

**Time-based.** Something takes a known time, or the user said "in 20 minutes".
Use a one-off `at` automation.

**Event-based.** "When the build finishes", "once the install is done", "when
the service is back". The user should not have to say when. Either:

- If the command is one you run, chain the notification onto it so it fires
  when it ends, and run it in the background:
  `make build; dunstify -u normal -t 0 'Build' 'Finished (exit '$?')'`.
- If it is already running or happens elsewhere, poll for the condition in a
  background shell and notify once it holds, always with an upper limit so it
  cannot run forever:
  `timeout 1h bash -c 'until <check>; do sleep 10; done' && dunstify ...`.
  Use a check that is cheap and has a clear true/false answer (a file exists, a
  process has ended, an endpoint answers, a log line appears).
- If you cannot find a reliable check, fall back to a time-based reminder, or
  poll yourself and notify when you see it happen, and say which.

On a timeout, notify too, saying it did not happen, so silence never looks like
success.

Every background command must contain `dunstify`. The TUI's notification
spinner finds pending notifications by looking for it.

## How

For time-based ones, use the `automation` tool through `execute` with a `shell`
action, so no model runs when it fires:

```js
tools.automation.create({
  name: "short label - started HH:MM",
  trigger: { type: "at", at: "in 9 minutes" },
  action: { type: "shell", command: "dunstify -u normal -t 0 'Title' 'What to do now'" }
})
```

- `dunstify` talks to the running `dunst`. `-t 0` keeps it on screen until
  dismissed, which suits a reminder; use `-u low -t 5000` for something minor.
- Quote the title and message with single quotes.
- If the user cancels one, remove it with `tools.automation.delete({ id })`, or
  stop the background shell.

## Reporting back

One line, in the user's time zone, with no recap of what you did:

- "Added a notification in 9 minutes (10:51): try the headset."
- "Will notify when the build finishes (gives up after 1 hour)."

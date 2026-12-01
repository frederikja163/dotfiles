---
description: Schedule a desktop notification. Everything is optional; the agent guesses the time, trigger and message from context, and a follow-up like "10 minutes" corrects it.
---

Set up a desktop notification for me now. Guess first, ask second: act on your
best guess immediately, even if it may not be what I want, and never ask before
setting one. I will correct it in my next message if it is wrong.

Take the subject, the time and the trigger from this conversation, however
vague. Anything in the line below is mine and wins over your guess.

$ARGUMENTS

I ran this command at !`date +"%H:%M:%S %Z"`. A correction such as "10 minutes"
counts from that moment.

Follow the `notify` skill. Load it now unless its instructions are already in
this conversation. Do not load it twice.

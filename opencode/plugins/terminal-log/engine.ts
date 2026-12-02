// When the commands the shell wrote down are sent to the agent, and to which
// session. Everything the outside world supplies is passed in, so
// tests/terminal_log/engine.test.ts can run it against a fake clock and a fake
// file: the questions here are all about timing, and a real one would make them
// slow and chancy.
//
// WHEN. A note is sent when there is something to send, nothing new has been typed
// for SETTLE_MS, the TUI is showing a session, and that session is not running.
//
// *Not running* is the one that matters. A synthetic message added while the agent
// is in the middle of a turn may be folded into that turn at the next step, or
// queued behind it, and which of the two is not something the plugin can see or
// choose. Waiting until the agent is idle makes it the same either way: the note
// is in the inbox before the next prompt, and goes to the model with it. The cost
// is that a command run while the agent works is told after, and the agent works
// from what it saw. It is also what is wanted: commands typed in the middle of a
// turn are the user's own business until they ask about them.
//
// *Settled* means the commands are said in a few notes and not a note a command:
// `git add`, `git status`, `git commit` typed a few seconds apart are one thing
// the user did.
//
// WHERE. To the session the TUI is showing when it is time. The commands are about
// what the user is doing now and this is the session they will type into next;
// they are not remembered for the session that happened to be open when they ran.
//
// WHAT WAS THERE. The file is read from where it ended when the plugin started, so
// a new TUI does not replay the day's commands, and from the start when it is
// found shorter than it was (zsh empties it past a megabyte).
import { note, parseChunk, type Entry, type Note } from "./format"

export type Deps = {
  // The bytes of the file from `offset`, cut at the last newline: `text` is the
  // whole lines in them and `consumed` how many bytes that was. `size` is the
  // file's length. Undefined when there is no file.
  read(offset: number): { size: number; consumed: number; text: string } | undefined
  size(): number | undefined
  now(): number
  enabled(): boolean
  // The session the TUI is showing, or undefined (home screen, a plugin page).
  session(): string | undefined
  running(sessionID: string): boolean
  send(sessionID: string, message: Note): Promise<void>
  home?: string
}

export type Options = {
  settleMs: number
  retryMs: number
  maxPending: number
}

export const defaults: Options = { settleMs: 1500, retryMs: 5000, maxPending: 200 }

export function engine(deps: Deps, options: Partial<Options> = {}) {
  const { settleMs, retryMs, maxPending } = { ...defaults, ...options }

  let offset = deps.size() ?? 0
  let pending: Entry[] = []
  let lastArrival = 0
  let retryAt = 0
  let busy = false

  function arrive() {
    let here = deps.read(offset)
    if (!here) {
      offset = 0
      return
    }
    if (here.size < offset) {
      offset = 0
      here = deps.read(0)
      if (!here) return
    }
    if (here.consumed === 0) return
    offset += here.consumed
    const { entries } = parseChunk("", here.text)
    if (!deps.enabled()) {
      pending = []
      return
    }
    if (entries.length === 0) return
    pending.push(...entries)
    if (pending.length > maxPending) pending = pending.slice(-maxPending)
    lastArrival = deps.now()
  }

  async function flush() {
    if (pending.length === 0 || !deps.enabled()) return
    const now = deps.now()
    if (now - lastArrival < settleMs || now < retryAt) return
    const session = deps.session()
    if (!session || deps.running(session)) return
    const taken = pending.length
    const message = note(pending.slice(0, taken), deps.home)
    if (!message) return
    try {
      await deps.send(session, message)
      pending = pending.slice(taken)
    } catch {
      retryAt = deps.now() + retryMs
    }
  }

  return {
    // One look at the file and one decision. Called every second or so; a call
    // that arrives while a send is still in flight does nothing, so a slow server
    // cannot be sent the same commands twice.
    async tick() {
      if (busy) return
      busy = true
      try {
        // Off means what was typed while it was off is never sent: whatever was
        // waiting is dropped the moment it is seen to be off, and not only when
        // something new arrives to be dropped with it.
        if (!deps.enabled()) pending = []
        arrive()
        await flush()
      } finally {
        busy = false
      }
    },
    pending: () => pending.length,
    offset: () => offset,
  }
}

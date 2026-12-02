// Tell the agent which commands were run in this desktop's quake terminal.
//
// zsh/terminal-log.zsh writes one line per command into a file named for the
// desktop's port (hypr/pairing.lua, `log_path`), and this reads that file. The
// port is the one the editor link uses, OPENCODE_EDITOR_SSE_PORT, which
// lib/opencode-paired puts in the environment of an opencode started on a desktop:
// the same variable that ties an nvim to this opencode ties the terminal's commands
// to it, and an opencode with no port (started by hand somewhere) has no file to
// read and does nothing at all.
//
// A note is added to the session as a *synthetic* message with `resume: false`,
// the way /aside keeps an answer (plugins/btw-keep). It shows in the transcript as
// one muted line, "Terminal: git status; make test", starts no turn, and reaches
// the model with the next prompt, which is when the commands are of any use.
// engine.ts says when, and why it waits for the agent to be idle.
//
// /terminal switches it off and on, and the choice is kept across restarts. It is
// on to begin with: nothing is read until a command has been typed in a terminal
// that was started for this desktop, and the line in the transcript is where the
// user sees what was sent. What the commands look like to the model is format.ts.
//
// Commands only, never output: see zsh/terminal-log.zsh for why, and for what is
// left out before it is ever written (a leading space, cd and ls, anything that
// mentions a secret).
//
// Polling, not a watcher, as plugins/notify-spinner does and for its reason: one
// stat a second of a local file is cheaper than being wrong about what a watcher
// does when a file is truncated or replaced, which this one is.
import { closeSync, fstatSync, openSync, readSync, statSync } from "node:fs"
import { Plugin } from "@opencode/plugin/tui"
import { engine } from "./engine"
import { logPath } from "./format"

const POLL_MS = 1000

// The whole lines in the file from `offset`, as text, and how many bytes they were.
// Cut at the last newline *byte*, so a character is never split between two reads.
function readLines(path: string, offset: number) {
  let fd: number | undefined
  try {
    fd = openSync(path, "r")
    const size = fstatSync(fd).size
    if (size <= offset) return { size, consumed: 0, text: "" }
    const buffer = Buffer.alloc(Math.min(size - offset, 1 << 20))
    const got = readSync(fd, buffer, 0, buffer.length, offset)
    const slice = buffer.subarray(0, got)
    const cut = slice.lastIndexOf(0x0a)
    if (cut === -1) return { size, consumed: 0, text: "" }
    return { size, consumed: cut + 1, text: slice.subarray(0, cut + 1).toString("utf8") }
  } catch {
    return undefined
  } finally {
    if (fd !== undefined) closeSync(fd)
  }
}

export default Plugin.define({
  id: "local.terminal-log",
  setup(context) {
    const { ui, keymap, client, data } = context
    const path = logPath(process.env)
    if (!path) return

    const [settings, update] = context.storage.store("terminal-log", { initial: { enabled: true } })
    const enabled = () => settings.enabled !== false

    const loop = engine({
      read: (offset) => readLines(path, offset),
      size: () => {
        try {
          return statSync(path).size
        } catch {
          return undefined
        }
      },
      now: () => Date.now(),
      enabled,
      session: () => {
        const route = ui.router.current() as { type?: string; sessionID?: string }
        return route?.type === "session" ? route.sessionID : undefined
      },
      running: (sessionID) => (data.session.status(sessionID) as string | undefined) === "running",
      async send(sessionID, message) {
        await client.session.synthetic({
          sessionID,
          text: message.text,
          description: message.description,
          resume: false,
        })
      },
      home: process.env.HOME,
    })

    const timer = setInterval(() => void loop.tick().catch(() => {}), POLL_MS)

    keymap.layer(() => ({
      mode: "global",
      commands: [
        {
          id: "local.terminal.toggle",
          title: "Share terminal commands with the agent",
          group: "Session",
          palette: true,
          slash: { name: "terminal" },
          async run() {
            const now = !enabled()
            await update((draft) => {
              draft.enabled = now
            })
            ui.toast.show({
              message: now
                ? "Terminal commands are shared with the agent"
                : "Terminal commands are not shared with the agent",
              variant: "info",
              duration: 2000,
            })
          },
        },
      ],
    }))

    return () => clearInterval(timer)
  },
})

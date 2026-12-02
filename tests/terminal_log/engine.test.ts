import { describe, expect, test } from "bun:test"
import { engine, type Deps } from "../../opencode/plugins/terminal-log/engine"
import type { Note } from "../../opencode/plugins/terminal-log/format"

// A file and a clock and a TUI, all fake. `append` is the shell writing a record.
function world(initial = "") {
  const w = {
    file: initial as string | undefined,
    clock: 100_000,
    on: true,
    route: "ses_1" as string | undefined,
    busy: new Set<string>(),
    sent: [] as { session: string; message: Note }[],
    failing: false,
    gate: undefined as Promise<void> | undefined,
    append(command: string, status = 0) {
      w.file = (w.file ?? "") + `1\t${status}\t5\t/d\t${command}\n`
    },
  }
  const deps: Deps = {
    size: () => (w.file === undefined ? undefined : Buffer.byteLength(w.file)),
    read(offset) {
      if (w.file === undefined) return undefined
      const bytes = Buffer.from(w.file)
      const size = bytes.length
      if (size <= offset) return { size, consumed: 0, text: "" }
      const slice = bytes.subarray(offset)
      const cut = slice.lastIndexOf(0x0a)
      if (cut === -1) return { size, consumed: 0, text: "" }
      return { size, consumed: cut + 1, text: slice.subarray(0, cut + 1).toString() }
    },
    now: () => w.clock,
    enabled: () => w.on,
    session: () => w.route,
    running: (id) => w.busy.has(id),
    async send(session, message) {
      if (w.gate) await w.gate
      if (w.failing) throw new Error("server down")
      w.sent.push({ session, message })
    },
    home: "/home/u",
  }
  return { w, deps }
}

const names = (w: ReturnType<typeof world>["w"]) => w.sent.map((s) => s.message.text.split("\n").slice(2).filter((l) => l.startsWith("$")).join("|"))

describe("when a note is sent", () => {
  test("not until nothing new has been typed for the settle time", async () => {
    const { w, deps } = world()
    const e = engine(deps)
    w.append("git status")
    await e.tick()
    expect(w.sent).toHaveLength(0)
    w.clock += 1000
    w.append("git add .")
    await e.tick()
    w.clock += 1000
    await e.tick()
    expect(w.sent).toHaveLength(0)
    w.clock += 600
    await e.tick()
    expect(w.sent).toHaveLength(1)
    expect(names(w)).toEqual(["$ git status|$ git add ."])
    expect(w.sent[0].session).toBe("ses_1")
  })

  test("once: the same commands are not sent again", async () => {
    const { w, deps } = world()
    const e = engine(deps)
    w.append("ls -la")
    await e.tick()
    w.clock += 2000
    await e.tick()
    await e.tick()
    w.clock += 5000
    await e.tick()
    expect(w.sent).toHaveLength(1)
    expect(e.pending()).toBe(0)
  })

  test("what is typed after goes in the next one", async () => {
    const { w, deps } = world()
    const e = engine(deps)
    w.append("one")
    await e.tick()
    w.clock += 2000
    await e.tick()
    w.append("two")
    await e.tick()
    w.clock += 2000
    await e.tick()
    expect(names(w)).toEqual(["$ one", "$ two"])
  })

  test("not while the agent is running: it waits, and sends the moment it is idle", async () => {
    const { w, deps } = world()
    const e = engine(deps)
    w.busy.add("ses_1")
    w.append("make")
    await e.tick()
    for (let i = 0; i < 5; i++) {
      w.clock += 30_000
      await e.tick()
    }
    expect(w.sent).toHaveLength(0)
    expect(e.pending()).toBe(1)
    w.busy.delete("ses_1")
    await e.tick()
    expect(names(w)).toEqual(["$ make"])
  })

  test("it asks about the session it is sending to, not another one", async () => {
    const { w, deps } = world()
    const e = engine(deps)
    w.busy.add("ses_other")
    w.append("ls /")
    await e.tick()
    w.clock += 2000
    await e.tick()
    expect(w.sent).toHaveLength(1)
  })

  test("not on the home screen: it waits for a session, and goes to the one that is then showing", async () => {
    const { w, deps } = world()
    const e = engine(deps)
    w.route = undefined
    w.append("make")
    await e.tick()
    w.clock += 60_000
    await e.tick()
    expect(w.sent).toHaveLength(0)
    w.route = "ses_2"
    await e.tick()
    expect(w.sent.map((s) => s.session)).toEqual(["ses_2"])
  })
})

describe("what is read", () => {
  test("not what was there when it started", async () => {
    const { w, deps } = world("1\t0\t5\t/d\told\n")
    const e = engine(deps)
    await e.tick()
    w.clock += 5000
    await e.tick()
    expect(w.sent).toHaveLength(0)
    w.append("new")
    await e.tick()
    w.clock += 2000
    await e.tick()
    expect(names(w)).toEqual(["$ new"])
  })

  test("a file that did not exist is read from its start when it appears", async () => {
    const { w, deps } = world()
    w.file = undefined
    const e = engine(deps)
    await e.tick()
    w.append("first")
    await e.tick()
    w.clock += 2000
    await e.tick()
    expect(names(w)).toEqual(["$ first"])
  })

  test("a half-written line waits for its newline", async () => {
    const { w, deps } = world()
    const e = engine(deps)
    w.file = "1\t0\t5\t/d\tha"
    await e.tick()
    w.clock += 2000
    await e.tick()
    expect(w.sent).toHaveLength(0)
    w.file += "lf\n"
    await e.tick()
    w.clock += 2000
    await e.tick()
    expect(names(w)).toEqual(["$ half"])
  })

  test("multibyte text is not split by a byte offset", async () => {
    const { w, deps } = world()
    const e = engine(deps)
    w.append("echo æøå 😀")
    await e.tick()
    w.append("echo ñ")
    await e.tick()
    w.clock += 2000
    await e.tick()
    expect(names(w)).toEqual(["$ echo æøå 😀|$ echo ñ"])
  })

  test("a file that was emptied and written again is read from its start", async () => {
    const { w, deps } = world()
    const e = engine(deps)
    w.append("a-long-command-that-makes-the-offset-large")
    await e.tick()
    w.clock += 2000
    await e.tick()
    w.file = ""
    w.append("b")
    await e.tick()
    w.clock += 2000
    await e.tick()
    expect(names(w)).toEqual(["$ a-long-command-that-makes-the-offset-large", "$ b"])
  })

  test("a file that disappears is not an error, and comes back clean", async () => {
    const { w, deps } = world()
    const e = engine(deps)
    w.append("one")
    await e.tick()
    w.clock += 2000
    await e.tick()
    w.file = undefined
    await e.tick()
    w.append("two")
    await e.tick()
    w.clock += 2000
    await e.tick()
    expect(names(w)).toEqual(["$ one", "$ two"])
  })
})

describe("the switch", () => {
  test("off: nothing is sent, and what was typed while it was off is never sent after", async () => {
    const { w, deps } = world()
    const e = engine(deps)
    w.on = false
    w.append("secret-ish")
    await e.tick()
    w.clock += 5000
    await e.tick()
    w.on = true
    await e.tick()
    w.clock += 5000
    await e.tick()
    expect(w.sent).toHaveLength(0)
    expect(e.pending()).toBe(0)
  })

  test("off with commands already waiting: they are dropped, not sent when it is turned on", async () => {
    const { w, deps } = world()
    const e = engine(deps)
    w.append("waiting")
    await e.tick()
    w.on = false
    w.clock += 5000
    await e.tick()
    w.on = true
    w.clock += 5000
    await e.tick()
    expect(w.sent).toHaveLength(0)
  })
})

describe("when sending fails", () => {
  test("the commands are kept and tried again after a pause, not every second", async () => {
    const { w, deps } = world()
    const e = engine(deps)
    w.failing = true
    w.append("make")
    await e.tick()
    w.clock += 2000
    await e.tick()
    expect(e.pending()).toBe(1)
    let calls = 0
    const real = deps.send
    deps.send = async (...args) => {
      calls++
      return real(...args)
    }
    w.clock += 1000
    await e.tick()
    w.clock += 1000
    await e.tick()
    expect(calls).toBe(0)
    w.failing = false
    w.clock += 5000
    await e.tick()
    expect(names(w)).toEqual(["$ make"])
    expect(e.pending()).toBe(0)
  })

  test("commands that arrive while a send is in flight are not lost or sent twice", async () => {
    const { w, deps } = world()
    const e = engine(deps)
    let release!: () => void
    w.gate = new Promise<void>((r) => (release = r))
    w.append("one")
    await e.tick()
    w.clock += 2000
    const first = e.tick()
    await Promise.resolve()
    w.append("two")
    w.clock += 2000
    await e.tick() // late enough to send, were a send not already on its way
    expect(w.sent).toHaveLength(0)
    release()
    await first
    expect(names(w)).toEqual(["$ one"])
    w.gate = undefined
    await e.tick()
    w.clock += 2000
    await e.tick()
    expect(names(w)).toEqual(["$ one", "$ two"])
  })
})

describe("a slow server", () => {
  test("a tick while a send is still in flight does not send the same commands again", async () => {
    const { w, deps } = world()
    const e = engine(deps)
    let release!: () => void
    w.gate = new Promise<void>((r) => (release = r))
    w.append("one")
    await e.tick()
    w.clock += 2000
    const first = e.tick()
    await Promise.resolve()
    const second = e.tick()
    release()
    await Promise.all([first, second])
    expect(names(w)).toEqual(["$ one"])
  })
})

describe("limits", () => {
  test("a flood keeps the newest, and the note says it cut", async () => {
    const { w, deps } = world()
    const e = engine(deps, { maxPending: 5 })
    for (let i = 0; i < 20; i++) w.append(`c${i}`)
    await e.tick()
    expect(e.pending()).toBe(5)
    w.clock += 2000
    await e.tick()
    expect(names(w)).toEqual(["$ c15|$ c16|$ c17|$ c18|$ c19"])
  })
})

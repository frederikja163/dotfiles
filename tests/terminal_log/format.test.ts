// Run with `BUN_BE_BUN=1 opencode test tests/terminal_log/` (tests/test_terminal_log_plugin.sh).
import { describe, expect, test } from "bun:test"
import {
  MAX_CHARS,
  MAX_ENTRIES,
  duration,
  line,
  logPath,
  note,
  parseChunk,
  parseLine,
  tidy,
  unescape,
  type Entry,
} from "../../opencode/plugins/terminal-log/format"

const entry = (command: string, over: Partial<Entry> = {}): Entry => ({
  time: 1,
  status: 0,
  ms: 10,
  cwd: "/home/u/proj",
  command,
  ...over,
})

describe("unescape", () => {
  test("undoes what the zsh hook does", () => {
    expect(unescape("a\\nb\\tc\\rd\\\\e")).toBe("a\nb\tc\rd\\e")
  })
  test("a backslash before n is a backslash and an n when it is doubled", () => {
    expect(unescape("C:\\\\new")).toBe("C:\\new")
  })
  test("an escape it does not know is left as it was", () => {
    expect(unescape("a\\qb")).toBe("a\\qb")
  })
})

describe("parseLine", () => {
  test("five fields", () => {
    expect(parseLine("1700000000\t2\t1500\t/home/u\tmake test")).toEqual({
      time: 1700000000,
      status: 2,
      ms: 1500,
      cwd: "/home/u",
      command: "make test",
    })
  })
  test("an escaped newline and tab come back", () => {
    expect(parseLine("1\t0\t5\t/d\techo a\\nb\\tc")?.command).toBe("echo a\nb\tc")
  })
  test("anything that is not a record is nothing", () => {
    for (const bad of ["", "garbage", "1\t0\t5\t/d", "1\t0\t5\t/d\tx\textra", "x\t0\t5\t/d\tls", "1\t0\t5\t/d\t   "]) {
      expect(parseLine(bad)).toBeUndefined()
    }
  })
})

describe("parseChunk", () => {
  const a = "1\t0\t5\t/d\tone\n"
  const b = "2\t1\t5\t/d\ttwo\n"
  test("whole lines", () => {
    const r = parseChunk("", a + b)
    expect(r.entries.map((e) => e.command)).toEqual(["one", "two"])
    expect(r.carry).toBe("")
  })
  test("a line with no newline yet waits", () => {
    const r = parseChunk("", a + "2\t1\t5\t/d\ttw")
    expect(r.entries.map((e) => e.command)).toEqual(["one"])
    expect(r.carry).toBe("2\t1\t5\t/d\ttw")
    const done = parseChunk(r.carry, "o\n")
    expect(done.entries.map((e) => e.command)).toEqual(["two"])
  })
  test("one byte at a time gives the same answer", () => {
    let carry = ""
    const got: string[] = []
    for (const ch of a + b) {
      const r = parseChunk(carry, ch)
      carry = r.carry
      got.push(...r.entries.map((e) => e.command))
    }
    expect(got).toEqual(["one", "two"])
  })
  test("a bad line is skipped and the rest are kept", () => {
    expect(parseChunk("", a + "junk\n" + b).entries).toHaveLength(2)
  })
})

describe("duration and directory", () => {
  test("quick is nothing", () => expect(duration(999)).toBe(""))
  test("seconds", () => {
    expect(duration(1000)).toBe("1.0s")
    expect(duration(4140)).toBe("4.1s")
    expect(duration(12500)).toBe("13s")
  })
  test("minutes", () => expect(duration(125000)).toBe("2m05s"))
  test("home is a tilde, and only as a whole directory name", () => {
    expect(tidy("/home/u", "/home/u")).toBe("~")
    expect(tidy("/home/u/x", "/home/u")).toBe("~/x")
    expect(tidy("/home/user2/x", "/home/u")).toBe("/home/user2/x")
    expect(tidy("/etc", undefined)).toBe("/etc")
  })
})

describe("line", () => {
  test("a plain success is just the command", () => expect(line(entry("ls -la"))).toBe("$ ls -la"))
  test("a failure says so", () => expect(line(entry("make", { status: 2 }))).toBe("$ make   (exit 2)"))
  test("a long run says how long, and so does a failure with it", () => {
    expect(line(entry("make", { ms: 4200 }))).toBe("$ make   (4.2s)")
    expect(line(entry("make", { status: 1, ms: 4200 }))).toBe("$ make   (exit 1, 4.2s)")
  })
  test("a command of several lines keeps them, indented", () => {
    expect(line(entry("echo a\necho b"))).toBe("$ echo a\n  echo b")
  })
})

describe("note", () => {
  test("nothing, no note", () => expect(note([])).toBeUndefined())

  test("says what it is, groups by directory, and is not a request", () => {
    const n = note(
      [entry("git status"), entry("make", { status: 2 }), entry("ls", { cwd: "/home/u/other" })],
      "/home/u",
    )!
    expect(n.text).toContain("context, not a request")
    expect(n.text.split("\n").slice(2)).toEqual([
      "in ~/proj:",
      "$ git status",
      "$ make   (exit 2)",
      "in ~/other:",
      "$ ls",
    ])
    expect(n.count).toBe(3)
    expect(n.omitted).toBe(0)
  })

  test("the transcript line names the commands", () => {
    expect(note([entry("git status"), entry("make")])!.description).toBe("Terminal: git status; make")
  })

  test("and is cut when there are many, on one line", () => {
    const d = note(Array.from({ length: 30 }, (_, i) => entry(`command-number-${i}`)))!.description
    expect(d.length).toBeLessThanOrEqual(160)
    expect(d.endsWith("…")).toBe(true)
    expect(d.includes("\n")).toBe(false)
  })

  test("only the newest are kept, and the rest are counted", () => {
    const many = Array.from({ length: MAX_ENTRIES + 7 }, (_, i) => entry(`c${i}`))
    const n = note(many)!
    expect(n.omitted).toBe(7)
    expect(n.text).toContain("(7 earlier commands not shown)")
    expect(n.text).not.toContain("$ c6\n")
    expect(n.text).toContain("$ c7")
    expect(n.text).toContain(`$ c${MAX_ENTRIES + 6}`)
  })

  test("one omitted is singular", () => {
    expect(note(Array.from({ length: MAX_ENTRIES + 1 }, (_, i) => entry(`c${i}`)))!.text).toContain("(1 earlier command not shown)")
  })

  test("a few very long commands are cut by size too, newest kept", () => {
    const big = "x".repeat(900)
    const n = note(Array.from({ length: 12 }, (_, i) => entry(`${i}${big}`)))!
    expect(n.text.length).toBeLessThan(MAX_CHARS + 600)
    expect(n.omitted).toBeGreaterThan(0)
    expect(n.text).toContain(`$ 11${big}`)
    expect(n.text).not.toContain(`$ 0${big}`)
  })

  test("one command bigger than the cap is still sent, and is not an endless loop", () => {
    const n = note([entry("y".repeat(MAX_CHARS * 2))])!
    expect(n.omitted).toBe(0)
    expect(n.text).toContain("y".repeat(100))
  })
})

describe("logPath", () => {
  test("is named for the port, in the runtime directory: the name hypr/pairing.lua makes", () => {
    expect(logPath({ OPENCODE_EDITOR_SSE_PORT: "27107", XDG_RUNTIME_DIR: "/run/user/42" })).toBe(
      "/run/user/42/dotfiles-terminal-27107.log",
    )
  })
  test("without a port, or with one that is not a number, or no runtime directory, there is none", () => {
    expect(logPath({ XDG_RUNTIME_DIR: "/run/user/42" })).toBeUndefined()
    expect(logPath({ OPENCODE_EDITOR_SSE_PORT: "", XDG_RUNTIME_DIR: "/run/user/42" })).toBeUndefined()
    expect(logPath({ OPENCODE_EDITOR_SSE_PORT: "27107x", XDG_RUNTIME_DIR: "/run/user/42" })).toBeUndefined()
    expect(logPath({ OPENCODE_EDITOR_SSE_PORT: "27107" })).toBeUndefined()
  })
})

// The pure half of the terminal-log plugin: reading the file zsh/terminal-log.zsh
// writes, and turning commands into the note the model is sent. Nothing here
// touches the TUI, the file system or the clock, so tests/terminal_log/format.test.ts
// can run it under Bun's own test runner and say exactly what a command line does.

export type Entry = {
  time: number
  status: number
  ms: number
  cwd: string
  command: string
}

// The note is capped so that a build that ran forty commands is a few lines and
// not a paragraph of the model's context. The newest are kept; the count of what
// was left out is said, since "these are all of them" would be a false statement.
export const MAX_CHARS = 4000
export const MAX_ENTRIES = 50

const UNESCAPE: Record<string, string> = { "\\": "\\", n: "\n", t: "\t", r: "\r" }

// The inverse of the escaping in the zsh hook: \\ \n \t \r. An escape it does not
// know is left as written rather than guessed at.
export function unescape(text: string): string {
  return text.replace(/\\(.)/g, (whole, ch: string) => UNESCAPE[ch] ?? whole)
}

// One line of the file, or undefined for one that is not a record (a torn write,
// a line from some other version): five tab-separated fields, three of them numbers.
export function parseLine(line: string): Entry | undefined {
  const fields = line.split("\t")
  if (fields.length !== 5) return undefined
  const [time, status, ms] = fields.slice(0, 3).map((f) => (/^-?\d+$/.test(f) ? Number(f) : NaN))
  if ([time, status, ms].some(Number.isNaN)) return undefined
  const command = unescape(fields[4])
  if (command.trim() === "") return undefined
  return { time, status, ms, cwd: unescape(fields[3]), command }
}

// What was read since last time. `carry` is the end of the last read that had no
// newline yet: the shell may be half way through a write, and a line is only a line
// once its newline is there.
export function parseChunk(carry: string, chunk: string): { entries: Entry[]; carry: string } {
  const text = carry + chunk
  const cut = text.lastIndexOf("\n")
  if (cut === -1) return { entries: [], carry: text }
  const entries: Entry[] = []
  for (const line of text.slice(0, cut).split("\n")) {
    const entry = parseLine(line)
    if (entry) entries.push(entry)
  }
  return { entries, carry: text.slice(cut + 1) }
}

export function duration(ms: number): string {
  if (ms < 1000) return ""
  const seconds = ms / 1000
  if (seconds < 60) return `${seconds.toFixed(seconds < 10 ? 1 : 0)}s`
  return `${Math.floor(seconds / 60)}m${String(Math.round(seconds % 60)).padStart(2, "0")}s`
}

export function tidy(cwd: string, home: string | undefined): string {
  if (home && (cwd === home || cwd.startsWith(home + "/"))) return "~" + cwd.slice(home.length)
  return cwd
}

// How a command is said: the line, then what is worth knowing in brackets. A
// status of 0 and a quick finish are what nearly every command has, and are left
// out; a failure and a long run are what the model can use.
export function line(entry: Entry): string {
  const facts = [entry.status !== 0 ? `exit ${entry.status}` : "", duration(entry.ms)].filter(Boolean)
  const first = entry.command
    .split("\n")
    .map((part, index) => (index === 0 ? part : "  " + part))
    .join("\n")
  return `$ ${first}${facts.length ? `   (${facts.join(", ")})` : ""}`
}

export type Note = { text: string; description: string; count: number; omitted: number }

export function note(entries: Entry[], home?: string): Note | undefined {
  if (entries.length === 0) return undefined

  let kept = entries.slice(-MAX_ENTRIES)
  const body = (list: Entry[]) => {
    const rows: string[] = []
    let where: string | undefined
    for (const entry of list) {
      const here = tidy(entry.cwd, home)
      if (here !== where) {
        rows.push(`in ${here}:`)
        where = here
      }
      rows.push(line(entry))
    }
    return rows.join("\n")
  }
  while (kept.length > 1 && body(kept).length > MAX_CHARS) kept = kept.slice(1)

  const omitted = entries.length - kept.length
  const intro =
    "The user ran these commands in the terminal on this desktop since the last message. " +
    "This is context, not a request: do not act on it unless asked."
  const parts = [intro, ""]
  if (omitted > 0) parts.push(`(${omitted} earlier command${omitted === 1 ? "" : "s"} not shown)`)
  parts.push(body(kept))
  const text = parts.join("\n")

  const names = kept.map((entry) => entry.command.split("\n")[0])
  let description = `Terminal: ${names.join("; ")}`
  if (description.length > 160) description = description.slice(0, 157) + "…"
  return { text, description, count: entries.length, omitted }
}

// The file zsh/terminal-log.zsh writes for this opencode: named for the port the
// editor link uses, in the runtime directory. hypr/pairing.lua (`log_path`) makes the
// same name for the shell, and tests/terminal_log/format.test.ts and
// tests/test_terminal_log_opencode.sh check the two agree.
export function logPath(env: Record<string, string | undefined>): string | undefined {
  const port = env.OPENCODE_EDITOR_SSE_PORT
  const runtime = env.XDG_RUNTIME_DIR
  if (!port || !/^\d+$/.test(port) || !runtime) return undefined
  return `${runtime}/dotfiles-terminal-${port}.log`
}

// A spinner in the prompt footer while a /notify notification is pending.
//
// /aside and /btw show "<spinner> /aside" there while their request runs, and
// this does the same for a notification that has been set and has not fired
// yet, so a reminder is visible without having to ask the agent about it. It
// reads as "<spinner> /notify", with a count when there is more than one.
//
// What counts as pending. The notify skill sets a reminder one of two ways: a
// one-off automation with a shell action, or a background shell that waits for
// a condition and then runs `dunstify`. So this counts automations that are
// still `active` and whose shell command contains `dunstify`, plus shells that
// are still `running` and whose command does. The `dunstify` match is the only
// thing tying the two together, and it is deliberate: other automations are
// none of this spinner's business (a cron job that rebuilds something is not a
// reminder), and a bare "any background shell" would light it for every dev
// server. skills/notify/SKILL.md tells the agent to keep `dunstify` in every
// command for this reason; if a reminder is ever written without it, it works
// but shows no spinner.
//
// Polling, not events. Nothing in the plugin API says when an automation is
// created or fires, and the TUI only has `shell.created` / `shell.exited` for
// shells, so one cheap local request every few seconds covers both and cannot
// miss a case. A reminder is minutes long, so a few seconds of lag in the
// spinner appearing or going is not noticeable.
//
// Scope. The automation list is per project, and is asked for the directory the
// TUI is in, so a reminder set from another project's session does not show
// here. Shells are listed for the same location.
//
// The count and frame live in `storage.memory`, as in plugins/btw-keep, so
// nothing here imports `solid-js`.
//
// Written against the docs and the server's schema and not yet run in a live
// TUI: the client call (`experimental.automation.list`, found in the binary,
// not in the docs) and the shape it returns are the parts to check first. Every
// call is wrapped, so a wrong guess leaves the spinner off rather than breaking
// the TUI.
import { Plugin } from "@opencode/plugin/tui"

const FRAMES = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]
const POLL_MS = 4000
const MARKER = "dunstify"

const isReminder = (command: unknown) => typeof command === "string" && command.includes(MARKER)

export default Plugin.define({
  id: "local.notify-spinner",
  setup(context) {
    const { theme, ui, client, data } = context

    const [state, setState] = context.storage.memory("notify-spinner", { initial: { pending: 0, frame: 0 } })
    let spinner: ReturnType<typeof setInterval> | undefined
    let poll: ReturnType<typeof setInterval> | undefined
    let stopped = false

    const show = (pending: number) => {
      setState((draft) => {
        draft.pending = pending
        if (pending === 0) draft.frame = 0
      })
      if (pending > 0 && !spinner) {
        spinner = setInterval(() => setState((draft) => void (draft.frame = (draft.frame + 1) % FRAMES.length)), 80)
      } else if (pending === 0 && spinner) {
        clearInterval(spinner)
        spinner = undefined
      }
    }

    const countAutomations = async (directory: string | undefined) => {
      const response: any = await (client as any).experimental.automation.list(directory ? { directory } : undefined)
      const items: any[] = Array.isArray(response) ? response : (response?.data ?? [])
      return items.filter(
        (item) => item?.status === "active" && item?.action?.type === "shell" && isReminder(item.action.command),
      ).length
    }

    const countShells = async (location: any) => {
      await data.shell.sync(location)
      const items: any[] = (data.shell.list(location) as any[] | undefined) ?? []
      return items.filter((item) => item?.status === "running" && isReminder(item.command)).length
    }

    const refresh = async () => {
      const location = context.location ?? data.location.default()
      const directory = location?.directory
      const [automations, shells] = await Promise.all([
        countAutomations(directory).catch(() => 0),
        countShells(location).catch(() => 0),
      ])
      if (!stopped) show(automations + shells)
    }

    refresh()
    poll = setInterval(refresh, POLL_MS)

    ui.slot({
      append: "prompt.footer.status",
      render: () =>
        state.pending > 0 ? (
          <box flexShrink={0}>
            <text fg={theme.hue.interactive[200]}>
              {FRAMES[state.frame]} /notify{state.pending > 1 ? ` ${state.pending}` : ""}
            </text>
          </box>
        ) : null,
    })

    return () => {
      stopped = true
      if (poll) clearInterval(poll)
      if (spinner) clearInterval(spinner)
    }
  },
})

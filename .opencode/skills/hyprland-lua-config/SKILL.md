---
name: hyprland-lua-config
description: Use when editing hypr/*.lua in this dotfiles repo - the Hyprland Lua config (hl.bind, hl.dsp, hl.on, hl.timer, hl.window_rule, hl.layout.register), keybinds, workspaces, window rules, or anything the compositor launches. Records API behaviour that is silent, undocumented, or actively misleading, and how to check the API rather than guess.
---

# Hyprland's Lua config

`hypr/hyprland.lua` is an entry point that requires one module per concern.
Hyprland puts the config directory on `package.path`, so `require("look")`
finds `hypr/look.lua`. The global `hl` is the whole API.

## Check, do not guess

The API is compiled in and barely documented. Dump it instead of guessing —
this runs the config without touching the running session:

```lua
-- /tmp/probe/hyprland.lua
local out = assert(io.open("/tmp/probe/api.txt", "w"))
local function dump(t, prefix, depth)
    if depth > 4 then return end
    for k, v in pairs(t) do
        out:write(("%s%s = %s\n"):format(prefix, k, type(v)))
        if type(v) == "table" then dump(v, prefix .. k .. ".", depth + 1) end
    end
end
dump(hl, "hl.", 1)
out:close()
```

```sh
Hyprland --verify-config -c /tmp/probe/hyprland.lua
```

The same command validates field names: invalid ones are reported as
`unknown field 'x'` under `======== Config parsing result:`. Note that `pcall`
does **not** catch these — validation errors are collected and printed at the
end, so a wrapped call reports success while the config is still rejected.

For behaviour rather than shape, use `tests/sandbox.sh` (see the
hyprland-testing skill).

## Things that fail silently

These cost hours each. All verified against Hyprland 0.56.2.

- **Timers are oneshot only.** `hl.timer(fn, { timeout = 300, type = "repeating" })`
  never fires, with no error. To poll, re-arm from inside the callback.
- **`hl.monitor()`'s `position` takes a `"WxH"`-formatted string** (`"640x480"`),
  not the legacy `x@y` token — `"640@480"` fails the field with
  `error applying field 'position'`. Positions are logical pixels (a screen's
  pixels divided by its scale); a rotated (transform 1/3) screen's dimensions
  swap. The `hl.get_monitors()` monitor object exposes `width`, `height`,
  `scale`, `x`, `y`, `id`, `name`, `transform`, `active_workspace` and
  `reserved` but no `wl`/`px_w` logical-size fields, and is
  empty at module load (see monitors.lua's tests for what the layout is built
  from). It is a `HL.Monitor`, not a table, so `pairs()` on it throws
  (`bad argument #1 to 'for iterator'`) — probe it by indexing names you
  guess, not by enumerating.
- **`monitor.reserved` is the layer-shell exclusive zone**, a real Lua table of
  `{ top, bottom, left, right }` in *logical* pixels — a 34px waybar with a 6px
  margin reads 40 on a scale-1.5 panel and on a scale-1.0 one alike, which is
  the same space `x`/`y` and `width / scale` are in. So anything that has to
  dodge a bar can read where the bar is instead of being told, and stays right
  when the bar moves or resizes. Not obvious from anywhere: `hyprctl monitors`
  shows `reserved` but calling `hyprctl` from inside the config deadlocks.
  Nothing in this repo needs it today — quake.lua deliberately overlaps the
  bar instead — but it is the way to dodge a panel without copying its height
  into the Lua. Note that **window rules cannot see it**: `monitor_h` in a
  `move`/`size` expression is the whole screen and there is no token for the
  reserved zone, so a floating panel that must dodge one has to be placed from
  Lua, with the rule only ever deciding the first frame.
- **There is no per-side border.** `border_size` is one number and the border
  is a ring drawn *outside* the window on all four sides. A one-sided border
  means putting the other three where they cannot be seen — off the monitor,
  or transparent via a `border_color` gradient. It works (built and measured
  on quake.lua, then removed as unwanted; the recipe is in the comment there),
  but every one of the points below is a way for it to fail silently.
- **A window rule's `border_color` sets only the *focused* colour.** An
  unfocused window falls back to `general:col.inactive_border` — verified in a
  nested instance, where a window carrying a red rule rendered (135,135,135)
  — and `inactive_border_color` is not a rule field. The per-window inactive
  colour is `hl.dsp.window.set_prop{ prop = "inactive_border_color", ... }`.
  `set_prop`'s prop names are the Lua spellings: `active_border_color`,
  `inactive_border_color`, `border_size`, `rounding` work, while hyprctl's
  `bordercolor`, `activebordercolor` and `bordersize` are "Invalid prop name".
- **`set_prop` takes a single colour, never a gradient.** Handed a
  `{ colors, angle }` table it silently uses the first stop; handed the
  `"rgba(..) rgba(..) 90deg"` string it draws a uniform ring. Both render
  without error, so only a screenshot shows the difference. A gradient border
  is therefore reachable *only* through a window rule, and so only for the
  focused state.
- **A gradient's `angle = 90` runs top to bottom** — first colour at the top,
  last at the bottom. Measured with an opaque red-to-blue ring: the left
  border read (251,25,29) at its top and (26,34,248) at its bottom.
- **Window rules apply at creation and are not re-applied on reload.** After
  `hyprctl reload` an existing window keeps the border, size and rounding it
  was born with; only new windows get the edited rule.
  `hl.exec_scheduled_prop_refresh_immediately()` does not change that.
- **A layer's level and its exclusive zone are independent.** Moving a bar from
  `layer: top` to `layer: bottom` puts it *under* windows — which is how a
  floating window can be made to cover it — while `reserved` stays exactly as
  it was, so tiled windows still keep out of the strip and nothing ordinary
  hides the bar. Verified against waybar: level went 2 -> 1 in
  `hyprctl layers`, `reserved [0, 40, 0, 0]` unchanged, tiled windows still
  placed at y=47.
- **`hl.dsp.workspace.toggle_special` takes a bare positional name**:
  `toggle_special("quake-1")`, no `special:` prefix. Passing a table —
  `{ workspace = ... }` or `{ name = ... }` — is accepted and ignored, and
  toggles Hyprland's default `special:special` instead.
- **Percentages in `size` window rules are ignored.** `size = "100% 40%"`
  leaves the window at its default size. Expressions work:
  `size = "monitor_w monitor_h*0.4"`, same syntax as `move`.
- **Named workspaces get negative ids.** Creating one with
  `focus({ workspace = "name:foo" })` gives it an id counting down from
  `-1337`, and those sort ahead of every ordinary desktop, silently
  reordering them. `name:` also *goes to* an existing workspace of that name
  rather than creating a second. Prefer creating by id and renaming.
- **A `size` window rule applies once, at creation.** A floating window keeps
  its pixels when it moves to another monitor, so anything meant to match the
  screen has to be re-applied when it gets there. Geometry dispatchers both
  take `{x =, y =}` — `window.resize{ window = "address:…", x = w, y = h }`
  sets an exact size and keeps the window centred, so `window.move{ window =
  …, x =, y = }` has to follow it. Both are in layout coordinates: the
  monitor's own pixels divided by its `scale`.
- **`hl.dsp.workspace.change_id` does not renumber a workspace.** It creates a
  new one under the target id and moves the windows across, leaving the
  original behind (empty, and still there if it was persistent). Anything
  keyed by the old id is orphaned -- in this repo a desktop's quake terminal
  lives in `special:quake-<desktop id>` and stays in the old one, where nothing
  will find it again. If a desktop needs to move within an ordering, reorder
  around it rather than renumbering it.
- **`hl.dsp.workspace.move` only moves the workspace you name if it is the
  active one.** Naming any other workspace reports `ok` and does nothing.
- **`hl.exec_cmd` does not run a shell.** Hyprland splits the arguments
  itself, quotes included, so `cmd 'a b'` arrives as one argument `a b` — but
  `>`, `&&` and `|` are not interpreted.
- **A window in a special workspace has no workspace `id`.** `win.workspace.id` is
  nil for a window in `special:teams` or in a quake terminal's workspace; only
  `name` (`"special:quake-4"`) and `special = true` say where it is, which is why
  `quake.desktop_of` exists and why anything that turns a window into a desktop
  has to ask it before it reads an id (`hypr/pairing.lua` does). Read back from the
  running compositor with `hyprctl repl`, not from the docs. Every window has a
  `pid`, which is how a program is matched to its window.
- **`hyprctl repl` prints what `tostring` gives, and Lua 5.5 spells a float with its
  `.0`:** `return 27100.0 + 4` answers `27104.0`. A number a shell is going to use
  has to be an integer first (`math.tointeger`), or the script has to be taught
  to read `.0`. A returned `nil` is printed as `nil` with status 0; an error is
  printed as `error: ...` with a non-zero status (7 was seen).
- **`hyprctl repl 'return require("x")...'` loads a module from the config
  directory with no reload.** `package.path` is that directory and `require` is
  lazy, so a compositor started before `hypr/pairing.lua` existed found it at the
  first call. A file that does nothing at load can be added and used that way; one
  that binds or hooks at load does it at that moment, at runtime, and a later reload
  forgets it. `hypr/pairing.lua` is written to do nothing at load for this reason, and
  its test fails if it creates a timer, bind or hook there.

## Creating a timer during config load segfaults

`config.reloaded` and `hyprland.start` fire while the config is loading.
Creating an `hl.timer` there takes the whole compositor down —
`Hyprland --verify-config` dumps core — and a segfault cannot be caught with
`pcall`. Handlers for those two events must do their work directly.

Everything else (binds, other events) runs at runtime, where timers are fine.

## Window rules

Valid fields include `float`, `size`, `move`, `border_size`, `rounding`,
`no_shadow`, `no_blur`, `no_anim`, `opaque`, `pin`, `workspace`,
`focus_on_activate`, `suppress_event`, `no_focus`. `no_border` and `shadow`
are **not** fields and fail validation; use `border_size = 0` and
`no_shadow = true`.

Border and shadow are drawn **outside** the window box, so a window as wide as
its monitor spills onto the monitor next door.

## Events that exist and carry an argument

Used and verified here: `window.open`, `window.close`, `window.title`,
`window.move_to_workspace` (each passed the window, with `class`, `title`,
`pid`, `address`, `workspace`), `workspace.created`, `workspace.removed`,
`workspace.active`, `workspace.move_to_monitor`, `monitor.added`,
`monitor.removed`, `monitor.focused`, `config.reloaded`, `hyprland.start`.

`window.move_to_workspace` is the only signal that a window changed desktop:
nothing opens or closes and focus does not necessarily follow, so anything
derived from what is *on* a desktop goes stale without it. It fires with the
window already on its new desktop.

That list is what this repo uses, not all there is. The binary knows more —
`window.active`, `window.fullscreen`, `window.pin`, `window.urgent`,
`window.destroy`, `window.open_early`, `window.update_rules`, `window.class`,
`workspace.special_active`, `monitor.layout_changed`, `hyprland.shutdown`,
`config.props_refreshed` — none of which have been tried. Grep the Hyprland
binary for the rest:

```sh
strings /usr/bin/Hyprland | grep -E '^(window|workspace|monitor|hyprland|config|layer)\.[a-z_]+$' | sort -u
```

A freshly created workspace is **not in `hl.get_workspaces()`** when
`workspace.created` fires; it appears a few milliseconds later.

## Layouts

A layout's `layout_msg` returns `true` for "handled" and a **string to report
an error to the user**. Ordinary situations — an empty desktop, no focused
window — must return `true`, not an explanation.

## Shelling out freezes the desktop

`io.popen` and `os.execute` run in Hyprland's own loop: nothing is drawn and
no key is answered until the program exits. Two things make that worse than it
sounds — a bare `fork`+`exec` costs 2-4ms on this machine (a security agent
inspects every one), and `pgrep`, or anything else that walks `/proc`, costs
**50ms** with 450 processes about.

That is how the desktop came to freeze for 0.8s every three seconds: a session
snapshot ran one `pgrep`-based helper per terminal window. Batch every pid into
one call, keep helpers free of `pgrep` and of per-item `exec`s (`/proc/<pid>/
task/*/children`, `$(<file)` and `cd -P` are all builtin), and prefer
`hl.exec_cmd`, which does not wait, whenever the output is not needed.

Time it from outside, which measures the stall exactly:

```sh
hyprctl repl 'return "ok"'                              # baseline, ~11ms
time hyprctl repl 'require("session").snapshot() return "x"'
```

## Programs the compositor starts

A program launched from a keybind does not get a shell profile, and two of its
inherited properties lie:

- **`PATH` comes from `hypr/environment.lua`**, not `.zshrc`. Anything a bind
  reaches for must be listed there.
- **It inherits the session's VT.** `stdin` is `/dev/tty2` and `/dev/tty`
  opens happily, so `[ -t 0 ]` and a `/dev/tty` probe both claim there is a
  terminal — and a TUI started on that assumption draws on a console nobody is
  looking at. **`stdout` is the honest signal**; require both ends.
- **It is not told which desktop it is on.** A program that has to know (an nvim, to
  meet the opencode of its own desktop) finds out by walking its parents through
  `/proc` until one is a window's pid, and asking the compositor about those
  (`lib/pairing-port`, then `hypr/pairing.lua` through `hyprctl repl`). `KITTY_PID` is
  the terminal's pid for kitty only; the walk works for anything that has a window,
  and an nvim under a shell under a terminal finds it in a few steps. The program
  that starts a terminal and then something in it (`SUPER+O`) asks for the answer
  with `--wait`: the window is not in the compositor's list yet.

## Talking to a Lua-configured Hyprland

`hyprctl dispatch` takes Lua, not the old string form:

```sh
hyprctl dispatch 'hl.dsp.exec_cmd("kitty")'
```

It is **only** for dispatchers, though: it wraps what it is given in
`hl.dispatch(...)`, so anything else fails with *"expected a dispatcher"* —
after having run, which makes `hyprctl dispatch 'f() or hl.dsp.exec_cmd("true")'`
a trap rather than a trick.

To call into the config, use `hyprctl repl`, which runs a string in the
config's own Lua state and **prints what it returns** — modules included, since
`package.loaded` is that state:

```sh
hyprctl repl 'return require("deskbinds").desktop_count()'   # 2
hyprctl repl 'return nil'                                    # nil
hyprctl repl 'require("quake").toggle()'                     # ok  (returned nothing)
hyprctl repl 'nosuch()'                                      # error: [string ...]
```

`hyprctl eval` runs the same way but always answers `ok`, so it says nothing
about what happened. `bin/title` is the worked example: a shell script driving
the config through `repl` and reading the answer back.

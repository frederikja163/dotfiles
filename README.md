# dotfiles

Arch, Hyprland, kitty, Neovim. `install.sh` installs the packages and symlinks
every config out of this repo into place, so editing a file here edits the live
system.

This is an index. The reasoning lives in the files themselves, at the top of
each one.

## Quick start

On a fresh EndeavourOS install, paste this into a terminal. It installs the
GitHub CLI, clones the repo, signs you in to GitHub, and installs everything:

```sh
bash <(curl -fsSL https://raw.githubusercontent.com/frederikja163/dotfiles/main/setup.sh)
```

To inspect the script first:

```sh
curl -fsSL https://raw.githubusercontent.com/frederikja163/dotfiles/main/setup.sh | less
```

## What is where

| In repo    | Links to                      | Contents                             |
| ---------- | ----------------------------- | ------------------------------------ |
| `neovim`   | `~/.config/nvim`              | `init.lua`, `lua/ide/` modules, pack lock |
| `hypr`     | `~/.config/hypr`              | Hyprland modules, hyprlock, hypridle |
| `waybar`   | `~/.config/waybar`            | `config.jsonc`, `style.css`          |
| `kitty`    | `~/.config/kitty`             | `kitty.conf`                         |
| `dunst`    | `~/.config/dunst`             | `dunstrc`                            |
| `fuzzel`   | `~/.config/fuzzel`            | `fuzzel.ini`                         |
| `yazi`     | `~/.config/yazi`              | `yazi.toml`, software video previewer |
| `zsh`      | `~/.zshenv`, `~/.config/zsh/` | oh-my-zsh setup, `PATH`, prompt, `title`, `issue` (`zsh/issue.zsh`: a worktree for an issue, then `cd` into it) |
| `git`      | `~/.config/git`               | identity and settings                |
| `opencode` | `~/.config/opencode`          | model, the `commit` agent, `/review`, `/commit`, `/makepr`, `/notify`, `/aside`; no credentials (see `AGENTS.md`) |
| `xdg`      | `~/.config/{mimeapps.list,xdg-desktop-portal,xdg-desktop-portal-termfilechooser}`, `~/.local/share/{applications,dbus-1}` | yazi as the file explorer and Brave's file dialogs, Brave as the default browser |
| `systemd`  | `~/.config/systemd/user/`     | drop-in that restarts hypridle and un-dims the screen when it crashes |
| `bin`      | — (on `PATH` in place)        | small scripts; not linked, see `install.sh` |
| `man`      | — (found beside `bin` on `PATH`) | manual pages for scripts in `bin/`; `man git-cleanup`, `man git-cleanup-worktrees`, `man git-cleanup-branches` |
| `system`   | `/etc`                        | system config (needs root)           |
| `packages` | —                             | `pacman.txt`, `aur.txt`              |
| `tests`    | —                             | `run.sh`, `sandbox.sh`, Lua tests, `test_nvim.sh` for the editor |

catppuccin-mocha and JetBrainsMono Nerd Font throughout.

## hypr/

`hyprland.lua` is only an entry point. One module per concern:

| Module            | Contains                                                  |
| ----------------- | --------------------------------------------------------- |
| `programs.lua`    | app names + the main modifier; the only module that returns a value |
| `monitors.lua`    | display layout                                            |
| `environment.lua` | env vars, permissions, and the `PATH` keybinds run with   |
| `look.lua`        | gaps, borders, decoration, animations                     |
| `input.lua`       | keyboard, mouse, touchpad, gestures                       |
| `windowrules.lua` | window, layer and workspace rules                         |
| `keybinds.lua`    | the letter keys: apps and one-shot window actions         |
| `deskbinds.lua`   | what the screen and desktop keys do; desktop naming       |
| `columns.lua`     | the column layout itself                                  |
| `modes.lua`       | every axis key, and the modes they work inside            |
| `quake.lua`       | the drop-down terminal, one per desktop                   |
| `desknames.lua`   | what a desktop is called: its title, its directory or its program |
| `pairing.lua`     | which port the nvim and the opencode on one desktop meet on |
| `autostart.lua`   | processes launched with the session                       |

Also `hyprlock.conf`, `hypridle.conf` and `hyprpaper.conf`, which Hyprland
does not read — the programs of those names do. `hyprpaper.conf` makes a
slideshow of `~/Pictures/backgrounds`, a per-machine folder `install.sh`
creates empty and never links.

## bin/

A `dotfiles-` prefix means the script knows about this repo: it reads its git
state, applies its configs, or writes a file only this repo's Lua parses. A
bare name means the opposite -- it would work unchanged in someone else's
dotfiles, and is named after whatever it drives instead.

| Script                   | Does                                                                |
| ------------------------ | ------------------------------------------------------------------- |
| `dotfiles-check-updates` | watches for commits to pull, from login on, every minute            |
| `dotfiles-update`        | pull, then re-run the install scripts if the commits need it        |
| `dotfiles-reload`        | apply the dotfiles live: hyprland, waybar, wallpaper, idling, dunst |
| `dotfiles-monitor-order` | pin which screen is monitor 1, 2, ...; set orientation              |
| `dotfiles-session-restore` | desktops and windows back after a crash, not after a boot; `--now`, `--off` |
| `github-notify`          | GitHub notifications as dunst ones, polled every minute; following one opens it |
| `git-cleanup`            | `git cleanup worktrees` (`wt`) and `git cleanup branches` (`br`): what has gone stale, reviewed in your git editor, then removed; worktrees after 14 days idle, local branches that are merged or pushed after a week; a line's first word is `clean`, `force`, `discard` (worktrees), `unlock`, `unlock-force` or `lock "reason"`; `-n` lists, `-y` cleans the idle ones, `--days N`; `git cleanup <thing> --help` is the manual |
| `hypr-keybinds`          | the `SUPER + /` cheatsheet, generated from `hyprctl binds`          |
| `ide`                    | `SUPER + SHIFT + I`: Rider if the directory holds a solution, else nvim |
| `power-menu`             | `SUPER + Escape`: lock, log out, reboot, shut down                  |
| `lines-changed`          | lines a change adds and removes, by kind; counts uncommitted work too, `--committed` leaves it out, `--require-clean` refuses it; also `git lines-changed`; for PR bodies |
| `proc-cwd`               | the working directory of each pid given                             |
| `screencast-region`      | `SUPER + Print`: drag an area or click a window and record it to `~/Videos/Screencasts`; `SUPER+SHIFT` the focused window (`--window`), `SUPER+CTRL` the whole screen (`--screen`); again to stop, with a red pill in the bar meanwhile |
| `screenshot-region`      | `Print`: drag an area or click a window, onto the clipboard and into `~/Pictures/Screenshots`; `SHIFT` the focused window (`--window`), `CTRL` the whole focused monitor (`--screen`); a window is its own surface, with nothing on top of it |
| `terminal-cwd`           | the working directory of each terminal's shell, given their pids    |
| `title`                  | `title comms`: name the desktop you are on; no argument clears it   |
| `unzip-here`             | extract zips into the current directory; what yazi's Enter runs     |
| `waybar-main`            | starts waybar on every monitor, full bar on the largest             |

`lib/` is not on `PATH`, and is for what nobody types: shared shell code, and
helpers that something else starts. See `lib/dotfiles-lib.sh`, sourced by
`dotfiles-check-updates` and `dotfiles-update`; `lib/dunst-follow`, which
`hypr/autostart.lua` runs on every focus change to carry the notifications on
screen to the focused monitor; `lib/pick-region`, the picker both capture
scripts start with (drag for an area, click for a window), and `lib/focused-window` and
`lib/focused-output`, which say what they capture in their `--window` and `--screen` modes; `lib/capture-saved`,
which they end with: a notice that opens the file in yazi, and the deleting of
captures over thirty days old; `lib/indicator`, which feeds the bar's camera,
microphone and Caps Lock pills; `lib/cleanup-worktrees`, which `git cleanup
worktrees` runs, and `lib/cleanup-branches`, both on `lib/cleanup-lib.sh`, the editor-driven
list they share; `lib/pairing-port`, which says which port the nvim and the
opencode of a desktop meet on and which nvim asks, and `lib/opencode-paired`,
which starts opencode on it, from `SUPER + O` and from the `opencode` function in
`zsh/.zshrc`; and `lib/lines-changed.csx`, the dotnet-script
that `bin/lines-changed` launches. That pair has nothing of this repo in it and
is meant to be copied out whole.

## Keys

Verbs and motions, the way vim has operators and motions. A **motion** says
where, and it is the same vocabulary used to navigate: `h j k l` inside the
desktop, `Tab` between the desktops on this screen, `1`..`0` between screens.
A **verb** enters a mode, and inside a mode the motions are bare.

| | |
| ------------------ | ------------------------------------------------- |
| `SUPER + motion`   | go there |
| `SUPER + M`        | move the window — then a motion |
| `SUPER+SHIFT + M`  | move its whole column |
| ⤷ `d` then `1`..`0` | …to a desktop by number, rather than a screen |
| `SUPER+CTRL + M`   | move the whole desktop: `h`/`l` along its row, `1`..`0` to a screen |
| `SUPER + S`        | size: `hjkl` to resize |
| `SUPER + P`        | promote the window through the widest column |
| `SUPER + D`        | desktop: `1`..`0` go to that desktop on this screen, `Tab` to step |
| `SUPER+SHIFT + D`  | display: `1`..`0` duplicate a screen, `o` re-pin the order, `h` send desktops home |

Teams starts at login in a hidden special workspace, so its messages notify
without a window in the way; `SUPER + T` shows and hides it.

Notifications are on `N`: `SUPER + N` follows the topmost one's action (or
opens dunst's context menu when it has none), `SUPER+SHIFT + N` closes the
topmost without following it, and `SUPER+CTRL + N` closes all of them.

Inside a mode the motions work **whether or not you keep SUPER held**, so
`SUPER+S` then `h`, and holding SUPER through `SUPER+S+h`, do the same thing.

All of these except `SUPER + S` are **one-shot**: the mode ends when the action
fires, like `dw`. `SUPER + S` is **sticky**, because resizing is a nudge you
repeat — `Escape` (with or without SUPER) leaves it, and Waybar shows which
mode is on. Any unbound key cancels a one-shot mode. `SUPER + /` lists the keys
from inside a mode as well.

So the modifiers carry almost nothing: **SHIFT** reverses a motion (`Tab`),
widens a verb's scope (`M`), or marks the harsher variant of a letter
(`SUPER+SHIFT+C` force-kills). **CTRL** appears once, on `M`. **ALT** is
unused.

**SUPER + /** lists every bind, read live from `hyprctl binds`, so it cannot
drift from the config — that is the reference rather than this file. It groups
by mode. Binds are declared in `modes.lua`, `keybinds.lua` and `quake.lua`; one
without a `description` will not appear in the list.

Apps open where the desktop is, meaning the directory of its quake terminal:
``SUPER + ` `` drops that terminal down, `SUPER + Q` opens another one beside it
`SUPER + I` opens nvim there, `SUPER + SHIFT + I` runs `bin/ide`, and `SUPER + O` opens opencode, which then
follows that desktop's nvim (below). The quake terminal is flush to the top edge and draws
*over* waybar, which is why the bar is on the `bottom` layer rather than `top`
— see `waybar/config.jsonc`. The bar still reserves its strip, so no tiled
window is ever placed under it.

### In the editor

The same grammar in nvim, with `Space` where Hyprland has SUPER. A **motion**
is a chord with no leader: `Ctrl + h j k l` goes to the window there. A
**verb** is `Space` and a letter, and either does one thing or enters a
**mode**: inside it the motions are bare, `Escape` leaves, it ends itself after
an idle spell, and the statusline says which one is on. A key a mode does not
own leaves it and does what it always does.

| | |
| ------------------- | ------------------------------------------------- |
| `Space ?`           | every key, read live; `Space Space` is the palette of commands, actions and modes |
| `Space s`           | size mode: `hjkl` resize, `=` equalise, `m` maximise |
| `Space m`           | move mode: `hjkl` swap with the neighbour, or go to the edge; `x` exchange, `r` rotate |
| `Space r`           | review mode: `jk` hunk, `Tab` file, `d` drop, `u` undo, `b` pick what to compare with, `q` stop |
| `Space D`           | debug mode: `j` step over, `l` into, `h` out, `c` continue or start, `b` breakpoint, `u` `d` the stack, `K` a value, `q` stop |
| `Space f…`          | find: `ff` files, `fb` buffers, `fo` recent, `fr` symbols (the r of `grr`) and `fd` diagnostics, with `fR` and `fD` for this buffer only, `fq` `fl` quickfix and location lists, `fp` sessions |
| `Space b…` `Space t…` | build, run (`bb` `br`; watch is `:Watch`); test all, nearest, file, last (`tt` `tn` `tf` `tl`) |
| `gd` `grr` `gri` `grt` `grb` `grc` `grC` | definition, usages, implementations, type, base types, callers, callees: one result jumps, several open a picker where `Tab` previews the highlighted one (and `Tab` again goes back to the list) and `Ctrl-d` drops entries and `Ctrl-q` or `Alt-q` sends what is left to the quickfix or location list. `gd` is only this where a language server is attached; elsewhere it is Vim's own |
| `]e` `[e`           | next and previous error |
| `Space d`           | the diagnostics under the cursor (Neovim's `Ctrl-w d` still works) |
| `Space r` in Visual mode | send those lines to opencode as a reference, `@file#12-20`, and leave Visual mode |

Commands for what has no key, all in the palette: `:Review [ref]` (`HEAD`,
`BASE`, `BASE:<branch>`, `BASE~2`, a branch, a tag or a commit), `:Build`,
`:Test [all|file|nearest|last]`, `:Run`, `:Watch`, `:Debug [profile]`,
`:DebugAttach`, `:Breakpoints`, `:Usings`, `:Toggle`, `:Share`, `:Fresh` and
`:Forget`. `ZR` restarts nvim and keeps the session.

### nvim and opencode

The opencode on a desktop is told what the nvim on the same desktop has open:
the file, and while Visual mode is on the lines selected. It goes to the agent
with your next prompt, once per change, and the footer of opencode's prompt shows
it (`Foo.cs#12-20`). Each desktop has a pair of its own and meets no other: a
desktop's port is `27100` plus its number (`hypr/pairing.lua`), and a quake
terminal belongs to the desktop it drops over.

Any nvim finds its own desktop (`lib/pairing-port`), however it was started, and
follows its window to another desktop when it is moved. opencode has to be told at
start, which `SUPER + O`, a typed `opencode` (a function in `zsh/.zshrc`) and a
session restore all do through `lib/opencode-paired`. Started before the nvim it
can take up to ten seconds to notice it; after, it is at once.

`:Toggle share off` stops it (`:Toggle share on` starts it again), and `:Share`
says why an nvim is not sharing. `Ctrl+P`, "Remove editor context" drops what
opencode already has for one prompt. An nvim started by opencode itself (its
`/editor`) never shares.

### Terminal commands

The commands typed in a desktop's **quake terminal** go to the opencode on that
desktop too: command line, exit status when it failed, how long when it took a
while, and the directory, never the output. They are added to the session as one
muted line (`Terminal: make test; git status`) that starts no turn, and reach the
agent with your next prompt. They wait for a running agent to finish, and for you
to stop typing for a second and a half, so a burst is one note.

Only the quake terminal, because it is the one that belongs to a desktop:
`hypr/quake.lua` starts it with `DOTFILES_TERMINAL_LOG` set to a file named for the
desktop's port, which is what makes `zsh/terminal-log.zsh` write anything at all.
Any other terminal writes nothing. A command typed with a **leading space** is left
out (as oh-my-zsh already keeps it out of history), as are `cd`, `ls` and `clear`
on their own, and anything that mentions a password, token, secret or api key; the
last is a net with holes, and the space is the sure way. `/terminal` in opencode
switches it off and on, and is remembered. Only a quake terminal started after this
was installed has it: a running one has to be closed and opened again.

`./tests/test_terminal_log.sh` (the shell side), `test_terminal_log_plugin.sh` (the
plugin's logic) and `test_terminal_log_opencode.sh` (the real TUI) are its tests.

This leans on part of opencode that its documentation does not mention, found in
the binary. `./tests/test_share_opencode.sh` runs the real TUI against the real
config and is what to run after opencode is updated. The reasoning is at the top of
`neovim/lua/ide/share.lua`, `neovim/lua/ide/wsserver.lua` and `hypr/pairing.lua`.

Two programs outside nvim are needed: `tree-sitter-cli` (pacman) builds the
parsers, and `netcoredbg-bin` (AUR) is the debugger. Both are in `packages/`,
and everything else that is a plugin is fetched by `vim.pack` on the first
start. `./tests/test_nvim.sh` is the editor's tests.

The reference is `Space ?`, not this table. Every key has a description and a
test fails for one that does not. The reasoning is at the top of each module in
`neovim/lua/ide/`: `modal.lua` is the engine the modes share, `keys.lua` says
which key does what, and `init.lua` lists the modules in their load order.

## Desktop model

A **desktop** is a row of **columns**, each a vertical stack of windows.
`columns.lua` is a custom Lua layout, so it places every window itself and the
columns add up to exactly the monitor width by construction, never by
correction.

- A new window joins the focused column at the bottom — unless the desktop has
  only one column, in which case it starts a second, since one column means it
  was never really split up.
- Splitting halves the column it came from, unless the columns were all equal,
  in which case they even out again. Resizing takes from the others in
  proportion, so deliberately uneven columns stay uneven.
- Moving a window past the last column gives it a column of its own; that is how
  a column is made. Swapping a column carries its width with it.
- Focus wraps inside the desktop and never crosses monitors, so the binds do not
  care how the screens are arranged. The number keys cross.
- Column state is in memory only: after a config reload a desktop's windows
  collapse into one column.

Each monitor has a number, `1`..`0`, in an order **pinned** by
`dotfiles-monitor-order` (script or a hand-edited `~/.local/share/hypr/monitor-order`)
rather than by Hyprland's connector ids, which reshuffle on redock. Monitors no
one has pinned yet follow in id order. A screen's line can also carry
`transform=1..3` — orientation for a panel mounted portrait — which
`monitors.lua` applies; the same script asks for it, and then for the row's
direction — monitor 1 on the left (the default `ltr`), on the right (`rtl`),
or the screens stacked top-to-bottom (`ttb`). A screen number acts on that
screen, and does nothing when it is the screen you are already on. Adding
`CTRL` makes the destination a **desktop that does not exist yet** on that
screen, and that reading answers the same wherever you are:

|                                 | acts on screen `n`                 |
| ------------------------------- | ---------------------------------- |
| `SUPER + n`                      | go there                           |
| `SUPER+CTRL + n`                 | go to a new desktop there, kept while empty |
| `SUPER+M` then `n`               | window there                       |
| `SUPER+M` then `CTRL+n`          | window to a new desktop there      |
| `SUPER+SHIFT+M` then `n`         | column there                       |
| `SUPER+SHIFT+M` then `CTRL+n`    | column to a new desktop there      |
| `SUPER+CTRL+M` then `n`          | this desktop there                 |
| `SUPER+SHIFT+D` then `n`         | duplicate/extend                   |

`CTRL` used to be unnecessary: a screen number meant "a new desktop" when it
named the screen you were already on. With `follow_mouse` that is wherever the
*cursor* rests rather than where you are looking, so the same chord changed
screen or minted a desktop depending on where the mouse had been left — and a
desktop could only ever be made on the screen already in front. Both readings
are their own key now.

Cycling desktops is the other axis, on `Tab`, so none of this depends on how
many desktops happen to exist: `SUPER+CTRL + n` always makes one, `SUPER + Tab`
always moves between the ones there are.

A number addresses a *screen*, so going to a particular **desktop** by number
has a verb of its own: `SUPER + D` then `2` is the second desktop on this
screen — the second button on the bar — whichever workspace id it happens to
hold. It does nothing if there is no such desktop; making one is
`SUPER+CTRL + n`, or `SUPER + D` then `n` for one on whichever screen is in
front.

The same split applies inside a move mode, where a number also means a screen.
Press `d` there and the numbers start counting desktops instead, so
`SUPER+M` `d` `3` sends the window to the third desktop on this screen and
`SUPER+SHIFT+M` `d` `3` sends its whole column. A number can only mean one
thing at a time, and the key you pressed to get there is what says which.

Desktops are **numbered, then named after the directory** their quake terminal
is sitting in, so the bar reads `2 dotfiles`. The number leads because it is a
key: it is what `SUPER + D` and `SUPER+M` `d` take, and it counts per screen.

A desktop whose terminal has not been taken anywhere is **named after the one
program on it** instead — `1 firefox`, `2 steam` — as long as every window
there is that same program. Terminals and the things that run in them are
excluded, along with the IDEs and the file manager: their desktop is about the
directory it is open on, which is the name it already has. `desknames.lua`
holds the list and the order the three sources are tried in. A name from the
program is not sticky: open a terminal beside the browser and the desktop goes
back to its number until that window closes.

`title comms` in any terminal **names the desktop in front** instead, and the
name then holds: `cd` no longer renames it. (In zsh that word is oh-my-zsh's
first — it has a `title` function of its own for the terminal's title, which
`zsh/.zshrc` keeps for the hooks that use it while sending a `title` typed at
the prompt to `bin/title`.) The number is not part of the
title and cannot be typed away — a titled desktop moved along its row or sent
to another screen is renumbered like any other. `title` with no argument goes
back to the directory. Naming a desktop also **keeps it open**, as `SUPER + n`
does, since a desktop whose only content is its terminal would otherwise be
swept up the moment you looked away, name and all. The title is written into
the session, so it survives the compositor going down and coming back, and it
goes when the desktop does.

Names have to stay unique across screens — waybar decides which button is
active by comparing names, with no monitor check — so an untouched desktop is
named `<desktop>.<screen>` internally and shown as the bare number, and the
rare case of two screens holding the same position *and* the same directory
falls back to `1 dotfiles (2)`.

The number leads in **both** forms because waybar orders its buttons by
workspace id unless told otherwise, and the id is not the order the desktops
are in — a desktop shuffled along its row keeps its id. `waybar/config.jsonc`
therefore sets `sort-by: name`, which only follows the row if the desktop's own
number comes first.

Hyprland removes an empty desktop as soon as you leave it, which is right for
one made in passing and wrong for one asked for outright: `SUPER + n` on the
screen you are already on therefore makes a desktop that **stays while empty**,
so it can be set up before there is anything on it. The ones minted on the way
somewhere — by a move verb aimed at the screen you are on — are not kept, since
they have a window on them and cannot lapse anyway. `SUPER + C` closes it — the same key that
closes a window, since an empty desktop is the one time it has no window to
close. Closing leaves you on the desktop **before** the one you closed, or the
one after it when there was nothing before; it never wraps. It declines on a
monitor's last desktop. A desktop kept this way does
not survive `dotfiles-reload`: see the reasoning in `deskbinds.lua`.

Closing a desktop **takes its quake terminal with it**, so the next desktop to
be given that id starts at `~` rather than inheriting a closed desktop's shell
and working directory. A desktop that merely lapses — left empty, so Hyprland
removes it — keeps its terminal, and does pass it on; `quake.lua` says why the
two differ.

`SUPER+CTRL+M` then `h` or `l` shuffles the desktop one place along its own
screen's row, swapping with the neighbour rather than renumbering anything, and
stopping at either end rather than wrapping.

A desktop **moved to another screen lands at the end** of that screen's row
rather than wherever its workspace id happens to fall. Desktops are ordered by
id, which is the order they were made in, so a desktop keeps its number when it
travels; `deskbinds.lua` remembers the position instead of renumbering the
workspace, because renumbering one moves its windows to a fresh workspace and
leaves its quake terminal orphaned.

They also remember which screen they belong to, recognised by monitor
*description* rather than connector name — `DP-4` came back as `DP-5` after a
redock — and go home when it is plugged back in.

## When the compositor goes down

`session.lua` writes the session down as it changes —
`~/.local/share/hypr/session`, machine-local, one tab-separated record per
line — and `dotfiles-session-restore`, started from `autostart.lua`, decides
whether to put it back.

**A fresh boot does not get it back.** Starting the machine is starting the
day, not resuming yesterday. What this is for is Hyprland going down and
coming back while the machine stays up — a crash, or a config change that took
it with it — where everything that was open a moment ago should still be open.
The two are told apart by a marker in `$XDG_RUNTIME_DIR`, which a reboot
clears. `dotfiles-session-restore --now` overrides either way.

What comes back: the desktops, on the right screens, each with the quake
terminal its name comes from, in the directory that shell was in; and one
window per process, so kitty reopens in the right directory and Rider on the
right solution.

What cannot: scrollback, whatever command was running, editor buffers, and the
column layout — the columns are rebuilt from the order the windows arrive in.
A program that keeps one process for several windows (Firefox) is started once
and left to restore its own windows.

There is no session protocol on Wayland, so this is a snapshot and a relaunch,
and a restore that relaunches a dozen programs says so in a notification.
`dotfiles-session-restore --off` stops it happening at all, `--on` again; the
session is still written either way, so `--now` can still ask for it.

## Day to day

```sh
./install.sh             # everything: packages, then symlinked configs (needs sudo)
./install.sh links       # just the symlinks; backs up anything it displaces

dotfiles-reload            # apply the dotfiles to the running session
                           # kitty: ctrl+shift+f5

./tests/run.sh             # Lua tests, then Hyprland --verify-config
./tests/sandbox.sh start   # a nested Hyprland, hidden, to try things in
./tests/test_share_opencode.sh   # opencode's real TUI against nvim; after updating opencode
```

`dotfiles-reload` runs the `hyprctl reload`, then restarts waybar and
re-reads hyprpaper's and hypridle's conf — both only at startup — and reloads
dunst. It runs detached, so it never holds the terminal, restarts a daemon only
if it is already running, refuses to act under `HYPR_SANDBOX=1`, and raises a
notification for a step that failed.
`hyprlock.conf` is picked up at the next lock, and a change to the `PATH`
exports in `environment.lua` needs a full session restart to be certain —
`dotfiles-reload` only re-exports them to processes started afterwards.

Both `setup.sh` and `dotfiles-update` end by running `install.sh` and then
`dotfiles-reload` — the shared sequence lives once in `lib/dotfiles-lib.sh` as
`dotfiles_apply`, so the two entry points cannot drift apart.

`install.sh` is safe to re-run and skips whatever is already done — it is one
script with two halves, `install.sh packages` and `install.sh links`.

## Notes

- **`$HOME` stays clean.** Config goes in `~/.config`, state in
  `~/.local/state`, caches in `~/.cache`. zsh is the awkward one: it reads
  `$HOME/.zshenv` before it knows about `ZDOTDIR`, so a one-line stub has to
  stay there. Setting `ZDOTDIR` in `/etc/zsh/zshenv` instead would remove even
  that, but needs root.
- **Suspend is disabled deliberately**, by every route — see
  `system/90-no-suspend.conf` for why and how to undo it.
- **The lock screen's first password attempt used to fail** after a long lock,
  because sssd hung up on it for being idle — see `system/90-sssd-pam-idle.conf`.
- **Brave is configured by policy.** `system/brave-policy.json` turns off its
  password manager, Rewards, Wallet, VPN, News and Leo, and force-installs
  Bitwarden; `install.sh` copies it to `/etc/brave/policies/managed`.
- **Rider is not installed by the script.** `jetbrains-toolbox` is, and Rider is
  installed from its GUI; Toolbox has no usable CLI. When Rider is missing,
  `install.sh` opens Toolbox at the end of the run so it is one click away.
- **Neovim** is managed by [bob](https://github.com/MordechaiHadad/bob) and
  pinned by `NVIM_VERSION` in `install.sh`.
- **Work-machine-only software** (GlobalProtect, Teams, FreeIPA) is left out on
  purpose.
- **Adding a config** is one `link <path-in-repo> <absolute-destination>` line
  at the bottom of `install.sh`. Either side may be a file or a directory.
- **Backups** taken by `install.sh` go to
  `~/.local/state/dotfiles/backups/<timestamp>/<original path>`. Delete them all
  with `rm -rf ~/.local/state/dotfiles/backups`.

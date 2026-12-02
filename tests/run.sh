#!/usr/bin/env bash
# Run the Hyprland config tests, then check that Hyprland itself accepts the
# config. Safe to run any time: nothing here touches the running compositor.
#
#   ./tests/run.sh
#
# The tests stub the `hl` API, so they check the logic in hypr/*.lua without a
# compositor. They cannot catch wrong API usage -- that needs a real Hyprland,
# see the note at the bottom.
#
# Among the shell tests is tests/test_nvim.sh, the Neovim config's, which takes a
# couple of minutes because it runs a real language server, dotnet and a debugger
# on projects it makes. It can be run alone, and by name:
#
#   ./tests/test_nvim.sh             all of them
#   ./tests/test_nvim.sh review      those with "review" in the name
#
# tests/test_share_opencode.sh is the other slow one, about half a minute: it runs
# opencode's real TUI against the real nvim config and reads what the TUI shows and
# what the model is sent. It is what to run after opencode is updated, and it works
# in a tree of its own -- nothing of the running session's opencode is reached.
#
# tests/test_terminal_log_opencode.sh is the same for the commands typed in a quake
# terminal: a real zsh, the real TUI with opencode/plugins/terminal-log, a fake model.
#
# A test that needs a program that is not installed (netcoredbg, dotnet, opencode)
# says SKIPPED and carries on; the others do not depend on anything installed.
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
export HYPR_DIR="${HYPR_DIR:-hypr}"

# deskbinds.lua reads the pinned monitor order from this when set; pointing it
# at a scratch file keeps the tests from depending on (or touching) the real,
# machine-local one.
export HYPR_MONITOR_ORDER="${TMPDIR:-/tmp}/hypr-monitor-order-test"

if ! command -v lua5.4 >/dev/null; then
  echo "lua5.4 not found (pacman -S lua)" >&2
  exit 1
fi

failed=0

for test in tests/test_*.lua; do
  echo "==> $test"
  if ! lua5.4 "$test"; then
    failed=1
  fi
  echo
done

# The shell ones, which stub the programs they drive rather than the hl API:
# bin/ scripts get to be wrong in their own ways.
for test in tests/test_*.sh; do
  [ -e "$test" ] || continue
  echo "==> $test"
  if ! "$test"; then
    failed=1
  fi
  echo
done

# Catches syntax errors and anything that breaks at config load, without
# applying the config to the running session.
if command -v Hyprland >/dev/null; then
  echo "==> Hyprland --verify-config"
  result="$(timeout 60 Hyprland --verify-config -c "$HYPR_DIR/hyprland.lua" 2>&1 | tail -1)"
  echo "    $result"
  [ "$result" = "config ok" ] || failed=1
fi

if [ "$failed" -ne 0 ]; then
  echo "FAILED"
  exit 1
fi

echo "all good"

# Note: a stubbed API happily accepts calls that Hyprland rejects. Bugs found
# only by running a nested instance so far: window.swap takes target= with an
# "address:" prefix (not window=), window.at/size are {x=,y=} tables rather than
# arrays, `consume` pulls from the next column instead of pushing to the
# previous one, creating an hl.timer during config load segfaults, timers are
# only ever oneshot (type="repeating" never fires), workspace.toggle_special
# takes a bare name as a positional argument and silently ignores a table, and
# percentages in a size rule are ignored where monitor_w/monitor_h work.
#
# Test behaviour changes against a nested Hyprland:
#
#   ./tests/sandbox.sh start
#   ./tests/sandbox.sh hyprctl clients -j
#   ./tests/sandbox.sh stop
#
# Lately: monitors are id-ordered from get_monitors(), and hl.monitor's
# position field is a "WxH" string ("640x480"), not the x@y token, with
# logical coordinates (pixels / scale).
#
# And: an empty desktop is kept only by a `persistent` workspace rule, whose
# selector is the id as a string and keeps matching after a rename. Issued at
# runtime it takes effect at once, but switching it off removes the desktop
# only while it is out of view, so the order (focus away, then drop the rule)
# is load-bearing -- the stub cannot see that either way round. `hyprctl
# reload` rebuilds the rule list, dropping every rule made since config load.
# A rule's `monitor` *binds* that id to a screen, and Hyprland reads the
# binding when a workspace with the id is created -- ahead of the focused
# screen, and whether or not the rule still asks for persistence, so a rule
# outliving its desktop sends the next one born with that id to the wrong
# screen. It cannot be unbound with `monitor = ""`, which is ignored and
# leaves the old screen winning; `monitor = "current"` is the way, naming
# whichever screen is in front, which is what an unbound id already gets.
# window.close does take window = "address:0x..." and closes that window rather
# than the focused one, which is how a desktop closes its own quake terminal.
#
# Seeing what a change actually looks like. The sandbox's own window never
# draws, so grim against it returns a flat clear colour -- but a *headless
# output created inside it* has its own frame clock and does render:
#
#   ./tests/sandbox.sh start
#   ./tests/sandbox.sh hyprctl output create headless
#   ./tests/sandbox.sh hyprctl dispatch 'hl.dsp.focus({ workspace = 2 })'
#   WAYLAND_DISPLAY=<the sandbox's> grim -o HEADLESS-1 shot.png
#
# The sandbox's WAYLAND_DISPLAY comes out of exec_raw'ing `printenv` to a
# file, the way the `keys` subcommand does it. That is how a bottom-only
# border on the quake terminal was checked pixel by pixel rather than by eye
# -- the only way to tell a gradient that rendered from one that silently
# collapsed to a single colour, which several spellings of it do. The border
# is gone, the technique is not. Note that the backdrop is Hyprland's default
# wallpaper, so set misc.force_default_wallpaper = 0 and disable_hyprland_logo
# when sampling anything translucent.
#
# And: focusing a workspace takes the focus to *its monitor*, which is the only
# way to make a desktop on a screen you are not on -- there is no dispatcher
# that creates one elsewhere, so deskbinds focuses the target screen and lets
# the next focus be born there. Verified with a second headless output in the
# sandbox (`hyprctl output create headless`). The stub had to be taught to
# follow focus for this: without it the sequence looks like it works while
# putting every desktop on the screen the test started on. Note the screen you
# left keeps no empty desktop behind -- it lapses as focus leaves it, so a
# screen with one empty desktop still has exactly one afterwards.
# Dispatcher tables are not field-validated, so --verify-config accepts any
# spelling here: only a running instance shows which one works.
#
# On the mouse binds, none of which a stub can model: window.drag reads press
# or release from the keybind that is running, so dispatching it from hyprctl
# *ends* a drag rather than starting one -- it can only be tested from a bind
# that a key or button actually fired. A bind fires on the press alone while
# its modifier is still held, and Hyprland ends any drag in progress at the
# start of the next input event, not from the bind: a Lua callback that
# declines to dispatch (keybinds.lua, over the quake terminal) therefore
# cannot leave a window stuck to the pointer. Every bind made in Lua is the
# `__lua` dispatcher, and hl.bind never reads opts.mouse at all, so wrapping
# one in a function changes nothing about how it is dispatched.
#
# For the session restore: `[workspace <id> silent] cmd` through exec_cmd works
# for an ordinary desktop and creates it if it is not there, while exec_raw
# ignores the prefix entirely and hands the whole string to a shell (its
# redirects are interpreted, its window never appears). exec_cmd itself runs no
# shell, so a relaunch that has to `cd` first goes through `sh -c "..."`, whose
# nested single quotes do survive the argument splitter. config.reloaded fires
# at the first load as well, immediately before hyprland.start -- session.lua
# relies on that order to tell a reload from a fresh start.
#
# And the one that cost a real file: the sandbox is started by the *host*
# compositor's exec dispatcher, so it inherits the host's environment and not
# the shell's. A nested instance therefore wrote its own two windows into the
# real ~/.local/share/hypr/session. sandbox.sh now passes HYPR_SESSION and
# session.lua refuses the default path when HYPR_SANDBOX=1.
#
# That parks it in a special workspace, which is outside the desktop model and
# so cannot be reached or shown by accident. It never draws while it is hidden,
# but it runs: use hyprctl and what the config writes out, not your eyes.
#
# Two limits of the sandbox, both found while testing the modes:
#
# `./tests/sandbox.sh keys` (wtype) does fire binds, which is the only way to
# test a key that enters or leaves a mode -- but only because input.lua turns
# on resolve_binds_by_sym under HYPR_SANDBOX. Without it Hyprland resolves the
# bind keysym through the config's layout, which does not match the keymap
# wtype invents, so keys reach clients and no bind ever fires.
#
# A hidden nested instance has no *active window*: nothing gives its surface
# keyboard focus, so `hyprctl activewindow` answers "Invalid" and
# hl.get_active_window() is nil. Binds still fire and the layout still places
# windows, but anything whose effect depends on the focused window does
# nothing in there. Assert those against the stubbed tests, where the world is
# written down, not against the sandbox.

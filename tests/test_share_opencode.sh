#!/usr/bin/env bash
# The whole of the nvim-to-opencode link, with the real programs on both ends:
# opencode's TUI, the real Neovim config with the real ide.share in it, and a fake
# model that writes down what it is sent. tests/share_opencode/run.py is the
# scenario; this is what lets it run, and says what it needs.
#
# WHY IT EXISTS. ide.share talks to a part of opencode that its documentation does
# not mention: a client for the protocol Claude Code's editor integrations speak,
# found in the binary and not in the docs. Everything else about the link can be
# tested with a client written here (tests/nvim/test_share.lua does), but whether
# opencode reads what it is sent -- the footer label, the note that reaches the
# model, the lines a reference stands for -- only opencode can say. This test asks
# it, so it is what to run after opencode is updated: if an update changes the
# protocol, this is where it shows, and the unit tests will still be green.
#
# It checks what the user sees and what the model is told: the TUI is read through
# a small terminal emulator (tests/share_opencode/vt.py; there is no pyte or
# pexpect here), and the model is a process that answers "ok" to everything and
# keeps every request.
#
# NOTHING OF THE USER'S IS REACHED. Both programs get a HOME and XDG directories of
# their own, under a temporary directory; the TUI is started with --standalone, so
# it has a server of its own and never the background service the session uses;
# its configuration is given in the environment; and its only way out is a proxy
# that refuses, so a run does not need the network and cannot use it. A run that
# touched the real service once already -- it started a second one beside it, from
# a launcher test that did not stub opencode out -- which is why every path here is
# spelled out and the processes are counted at the end.
#
# What it starts is ended by pid, and only what it started: the run lists the
# processes under the ones it made, ends them, and checks they are gone. The sweep
# after it is for a run that was killed in the middle, and takes only processes
# whose command line holds this run's temporary directory.
#
# Skipped, loudly, where something it needs is missing: opencode, python3, an nvim
# that starts under an XDG tree of its own, or the plugins the config loads. It
# takes about half a minute, most of it opencode waiting to be sure nobody is there.
#
# Python is told not to write bytecode (below): importing tests/share_opencode/vt.py
# would otherwise leave a __pycache__ in the repository after every run, which git
# then lists as untracked.
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
REPO="$PWD"

skip() { echo "SKIPPED: $1"; exit 0; }

command -v opencode >/dev/null || skip "opencode is not installed"
command -v python3 >/dev/null || skip "python3 is not installed"

data="${XDG_DATA_HOME:-$HOME/.local/share}"
[ -d "$data/nvim/site/pack/core/opt" ] || skip "the Neovim plugins are not installed ($data/nvim/site/pack/core/opt); start nvim once"

TMP="$(mktemp -d)"
trap 'sweep; rm -rf "$TMP"' EXIT

# Whatever is still running with this run's directory on its command line, by
# pid. Never a pattern that could match something of the user's.
sweep() {
    local pid
    for pid in $(pgrep -f -- "[/]${TMP#/}" 2>/dev/null); do
        [ "$pid" = "$$" ] && continue
        kill "$pid" 2>/dev/null
    done
}

# bob's nvim is a stand-in that looks for its own files under XDG_DATA_HOME, and
# this test moves that. It cannot start under a tree of its own, and the real
# binary beside it can. tests/test_nvim.sh has the same trouble, and NVIM is how
# to say which to use there as well.
runs_isolated() {
    XDG_DATA_HOME="$TMP/probe" XDG_CONFIG_HOME="$TMP/probe" XDG_STATE_HOME="$TMP/probe" XDG_CACHE_HOME="$TMP/probe" \
        timeout 20 "$1" --headless -u NONE -i NONE -c 'qa!' >/dev/null 2>&1
}

nvim_bin=""
for candidate in "${NVIM:-}" $(ls -d "$data"/bob/v*/bin/nvim 2>/dev/null | sort -rV) "$(command -v nvim || true)"; do
    [ -n "$candidate" ] && [ -x "$candidate" ] || continue
    if runs_isolated "$candidate"; then
        nvim_bin="$candidate"
        break
    fi
done
[ -n "$nvim_bin" ] || skip "no nvim that starts under an XDG tree of its own (set NVIM to one)"

echo "==> opencode $(opencode --version 2>/dev/null | head -1), nvim at $nvim_bin"
PYTHONDONTWRITEBYTECODE=1 E2E_ROOT="$TMP/world" E2E_REPO="$REPO" NVIM="$nvim_bin" \
    timeout 280 python3 tests/share_opencode/run.py
status=$?
[ "$status" -eq 124 ] && echo "  FAIL: timed out"
exit "$status"

#!/usr/bin/env bash
# The terminal-commands half of the link, with the real programs on both ends: a
# real interactive zsh with zsh/terminal-log.zsh, opencode's real TUI with
# opencode/plugins/terminal-log, and a fake model that writes down what it is sent.
# tests/share_opencode/terminal.py is the scenario; the rest of this is the same
# harness as tests/test_share_opencode.sh, whose header says why it exists, what it
# reaches (nothing of the user's: its own HOME, XDG tree and runtime directory, a
# server of its own, a proxy that refuses) and how it cleans up. Read that first.
#
# What this one is for: the plugin's API calls (the route, the session status, a
# synthetic message) are opencode's, and the unit tests fake them. This is the only
# thing that says that the commands really arrive, once, at the right time, and that
# an agent in the middle of a turn is left alone.
#
# It needs python3, zsh and opencode, and says SKIPPED where one is missing.
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
REPO="$PWD"

skip() { echo "SKIPPED: $1"; exit 0; }

command -v opencode >/dev/null || skip "opencode is not installed"
command -v zsh >/dev/null || skip "zsh is not installed"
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
    timeout 280 python3 tests/share_opencode/terminal.py
status=$?
[ "$status" -eq 124 ] && echo "  FAIL: timed out"
exit "$status"

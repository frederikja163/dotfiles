#!/usr/bin/env bash
# The terminal-log plugin's own logic, under the test runner that is inside opencode:
# tests/terminal_log/*.test.ts, which are Bun's. `BUN_BE_BUN=1 opencode` makes the
# opencode binary behave as Bun, so no runtime has to be installed beside it, and the
# version tested is the one the plugin runs under.
#
# format.test.ts is what the commands look like to the model; engine.test.ts is when
# they are sent, against a fake clock and a fake file. That the TUI really calls the
# plugin as the plugin expects is not here: it is tests/test_terminal_log_opencode.sh.
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

command -v opencode >/dev/null || { echo "SKIPPED: opencode is not installed"; exit 0; }

BUN_BE_BUN=1 timeout 120 opencode test tests/terminal_log/ 2>&1

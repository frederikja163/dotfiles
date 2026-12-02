#!/usr/bin/env bash
# Harness for zsh/terminal-log.zsh: what an interactive zsh writes down for the
# commands typed into it, and what it leaves out.
#
# Run in a real zsh, interactive, on a pty (expect), typing the way a person does:
# preexec and precmd only run for a line read at a prompt, and a leading space is
# only seen by preexec in that case. `zsh -c` would test nothing here. `-f` keeps
# the user's rc files out. A hook that runs `true` is put ahead of this one, to show
# that the status survives other precmd hooks, as oh-my-zsh has several.
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
REPO="$PWD"
HOOK="$REPO/zsh/terminal-log.zsh"

for tool in zsh expect; do
    command -v "$tool" >/dev/null || { echo "SKIPPED: $tool is not installed"; exit 0; }
done

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
check() {
    if [ "$2" = "$3" ]; then
        pass=$((pass + 1)); printf '  ok   %-62s %s\n' "$1" "$2"
    else
        fail=$((fail + 1)); printf '  FAIL %-62s got %s want %s\n' "$1" "$2" "$3"
    fi
}

# session LOG LINE...: an interactive zsh with the hook loaded, each LINE typed at
# its prompt in turn, then exit. LOG may be empty for "not set".
session() {
    local log="$1"; shift
    local script="$TMP/session.exp"
    {
        echo 'set timeout 20'
        echo 'log_user 0'
        echo 'spawn env -i HOME=$env(HOME) PATH=$env(PATH) TERM=dumb PS1=READY> zsh -f -i'
        echo 'expect "READY>"'
        # Setup is typed before the hook is loaded, so it is not itself recorded.
        local setup=("setopt hist_ignore_space" "_careless() { true }" "precmd_functions=(_careless)")
        [ -n "$log" ] && setup=("export DOTFILES_TERMINAL_LOG='$log'" "${setup[@]}")
        setup+=("source '$HOOK'")
        for line in "${setup[@]}"; do
            printf 'send -- %s\n' "$(printf '%s\r' "$line" | python3 -c 'import sys,json; print(json.dumps(sys.stdin.read()))')"
            echo 'expect "READY>"'
        done
        for line in "$@"; do
            printf 'send -- %s\n' "$(printf '%s\r' "$line" | python3 -c 'import sys,json; print(json.dumps(sys.stdin.read()))')"
            echo 'expect "READY>"'
        done
        echo 'send "exit\r"'
        echo 'expect eof'
    } > "$script"
    HOME="$TMP" expect "$script" > /dev/null 2>&1
}

# fields N: column N of every line, one per line.
col() { cut -f"$1" "$LOG" 2>/dev/null; }

echo "scenario: a command is written, with what the reader needs"
LOG="$TMP/a.log"; : > "$LOG"
cd "$TMP" && mkdir -p work && cd work
session "$LOG" 'echo hello' 'false' 'sleep 0.3'
cd "$OLDPWD" 2>/dev/null; cd "$(dirname "${BASH_SOURCE[0]}")/.." 2>/dev/null || cd /
check "one line for each command" "$(wc -l < "$LOG")" 3
check "the commands, in order" "$(col 5 | tr '\n' '|')" 'echo hello|false|sleep 0.3|'
check "the status of each: 0, then false's 1, even after another hook ran" "$(col 2 | tr '\n' ' ')" '0 1 0 '
check "a time in milliseconds, longer for the one that slept" \
    "$(awk -F'\t' 'NR==3 && $3>=250 && $3<2000 && $3>$1*0 {print "slept"}' "$LOG")" slept
check "a timestamp" "$(col 1 | head -1 | grep -c '^[0-9]\{10\}$')" 1
check "the directory it ran in" "$(col 4 | sort -u | head -1 | grep -c '^/')" 1

echo "scenario: what is left out"
LOG="$TMP/b.log"; : > "$LOG"
session "$LOG" ' echo spaced' 'echo kept' 'cd /tmp' 'ls' 'ls -la' 'clear' 'cd /tmp && echo chained' \
    'export API_KEY=abc' 'curl -H "Authorization: Bearer x" localhost' 'echo password' 'echo Token' '   ' 'ls | cat'
check "kept: the plain ones, and a cd that is part of a chain" "$(col 5 | tr '\n' '|')" \
    'echo kept|cd /tmp && echo chained|ls | cat|'
check "a leading space is never written" "$(grep -c 'spaced' "$LOG")" 0
check "cd, ls and clear on their own, with or without arguments, are not" "$(grep -cP '\t(cd /tmp|ls|ls -la|clear)$' "$LOG")" 0
check "nothing that mentions a secret, whatever the case" "$(grep -ciE 'api_key|authorization|password|token' "$LOG")" 0

echo "scenario: escaping keeps a record on one line"
LOG="$TMP/c.log"; : > "$LOG"
session "$LOG" 'echo "a\b"' $'echo one\\\ntwo' $'echo a\x16\tb'
check "one line each, however many the command had" "$(wc -l < "$LOG")" 3
check "a backslash is doubled" "$(col 5 | sed -n 1p)" 'echo "a\\b"'
check "a newline is \\n" "$(col 5 | sed -n 2p)" 'echo one\\\ntwo'
check "a tab is \\t, so it is never a field separator" "$(col 5 | sed -n 3p)" 'echo a\tb'
check "and the fields are still five" "$(awk -F'\t' '{print NF}' "$LOG" | sort -u)" 5

echo "scenario: long commands and a long file"
LOG="$TMP/d.log"; : > "$LOG"
long="$(printf 'x%.0s' $(seq 1 700))"
session "$LOG" "echo $long"
check "a command is cut at 500 characters and says so" "$(col 5 | awk '{print length($0)}')" 501
check "ending in an ellipsis" "$(col 5 | grep -c '…$')" 1
LOG="$TMP/e.log"; yes 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' | head -c 1100000 > "$LOG"
session "$LOG" 'echo after'
check "past a megabyte the file is started again" "$(wc -l < "$LOG")" 1
check "with the command that did it" "$(col 5)" 'echo after'

echo "scenario: not set"
LOG="$TMP/f.log"
session "" 'echo one'
check "nothing is written, and no file made, when DOTFILES_TERMINAL_LOG is not set" "$([ -e "$LOG" ] && echo exists || echo none)" none
check "and the hook is not even installed" \
    "$(env -i HOME="$TMP" zsh -f -c "source '$HOOK'; print \${+functions[_terminal_log_precmd]}")" 0
check "non-interactive shells are left alone too" \
    "$(env -i HOME="$TMP" DOTFILES_TERMINAL_LOG="$TMP/g.log" zsh -f -c "source '$HOOK'; print \${+functions[_terminal_log_precmd]}")" 0

echo "scenario: zsh/.zshrc loads it, found through the link it is reached by"
# The real .zshrc, in a HOME of its own, through a symlink as ~/.config/zsh/.zshrc is.
# oh-my-zsh is an empty stand-in: it is not what is being looked at.
mkdir -p "$TMP/home/.config/zsh" "$TMP/home/.local/share/oh-my-zsh"
: > "$TMP/home/.local/share/oh-my-zsh/oh-my-zsh.sh"   # a missing file would end the .zshrc there
ln -s "$REPO/zsh/.zshrc" "$TMP/home/.config/zsh/.zshrc"
rc_run() {
    env -i HOME="$TMP/home" PATH="$PATH" TERM=dumb "$@" \
        zsh -f -i -c "source '$TMP/home/.config/zsh/.zshrc' >/dev/null 2>&1; print \${+functions[_terminal_log_precmd]}" 2>/dev/null | tail -1
}
check "with the variable set the hook is there" "$(rc_run DOTFILES_TERMINAL_LOG="$TMP/h.log")" 1
check "without it, in an ordinary terminal, it is not" "$(rc_run)" 0

echo "scenario: an unwritable file is not the shell's problem"
session "/nonexistent/dir/x.log" 'echo fine'
check "the shell still ran (no hang, no crash)" "$?" 0

echo
printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]

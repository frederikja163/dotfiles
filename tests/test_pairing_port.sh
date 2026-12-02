#!/usr/bin/env bash
# Harness for lib/pairing-port and lib/opencode-paired: the question put to the
# compositor, and the launcher that turns its answer into an environment variable.
#
# hyprctl is stubbed, and answers from a file in the shape `hyprctl repl` has: a
# number, `nil`, or an error text, one answer per call, the last one repeating.
# What is asserted is what the script does with each -- a port is printed, and
# everything else is silence and a status -- and what it asked: the chain of
# ancestors, nearest first, which is the one thing the Lua side cannot check about
# the shell. That the Lua answers correctly is tests/test_pairing.lua; that the
# real compositor answers at all was checked by running this against it.
#
# The launcher is copied beside a stub pairing-port, because it finds its sibling
# by its own path, and opencode is a stub that writes down what it was given. The
# environment of every run is built from nothing: this suite is often run from a
# Hyprland session, whose HYPRLAND_INSTANCE_SIGNATURE would otherwise decide
# the result, and from a terminal that may have OPENCODE_EDITOR_SSE_PORT set.
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
SCRIPT="$PWD/lib/pairing-port"
LAUNCHER="$PWD/lib/opencode-paired"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/empty" "$TMP/lib"

pass=0; fail=0
check() {
    if [ "$2" = "$3" ]; then
        pass=$((pass + 1)); printf '  ok   %-62s %s\n' "$1" "$2"
    else
        fail=$((fail + 1)); printf '  FAIL %-62s got %s want %s\n' "$1" "$2" "$3"
    fi
}

cat > "$TMP/bin/hyprctl" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/calls"
n="$(wc -l < "$STUB_DIR/calls")"
total="$(wc -l < "$STUB_DIR/answers")"
[ "$n" -gt "$total" ] && n="$total"
sed -n "${n}p" "$STUB_DIR/answers"
exit 0
EOF
chmod +x "$TMP/bin/hyprctl"

# answer LINE...: what each successive call prints, the last one for every call after.
answer() {
    rm -f "$TMP/calls"
    printf '%s\n' "$@" > "$TMP/answers"
}
calls() { [ -e "$TMP/calls" ] && wc -l < "$TMP/calls" || echo 0; }

# The script, in an environment of its own: a compositor, and the stub for it.
run() {
    env -i PATH="$TMP/bin:/usr/bin:/bin" HOME="$TMP" STUB_DIR="$TMP" \
        HYPRLAND_INSTANCE_SIGNATURE=test \
        PAIRING_PORT_TRIES=3 PAIRING_PORT_INTERVAL=0.01 \
        "$SCRIPT" "$@"
}

echo "scenario: a port is printed"
answer 27104
check "the answer, and nothing else" "$(run $$)" "27104"
run $$ > /dev/null; check "status 0" "$?" 0

echo "scenario: what is asked is the chain of ancestors, nearest first"
answer 27104
run $$ > /dev/null
asked="$(sed -n 's/.*port_for_pids({\([0-9,]*\)}).*/\1/p' "$TMP/calls")"
IFS=, read -r first second _ <<< "$asked"
check "it names the module and the function" "$(grep -c "require('pairing').port_for_pids(" "$TMP/calls")" 1
check "the pid asked about comes first" "$first" "$$"
check "then its parent" "$second" "$PPID"
case ",$asked," in
    *,1,*) check "the walk stops before init" "went past" "stopped" ;;
    *)     check "the walk stops before init" "stopped" "stopped" ;;
esac

echo "scenario: with no pid it is the caller's own chain"
answer 27104
out="$(run)"
asked="$(sed -n 's/.*port_for_pids({\([0-9,]*\)}).*/\1/p' "$TMP/calls")"
check "a port comes back" "$out" "27104"
case ",$asked," in
    *",$$,"*) check "and the chain includes the shell that ran it" "yes" "yes" ;;
    *)        check "and the chain includes the shell that ran it" "no: $asked" "yes" ;;
esac

echo "scenario: a very long chain is cut short"
# Every ancestor is a number on a command line, and a loop in /proc (which cannot
# happen, and which a bug here would make) must not be able to run for ever.
nest() { if [ "$1" -gt 0 ]; then ( nest $(($1 - 1)) ); else run; fi; }
answer 27104
nest 70 > /dev/null
asked="$(sed -n 's/.*port_for_pids({\([0-9,]*\)}).*/\1/p' "$TMP/calls")"
check "no more than 64 are asked about" "$(tr ',' '\n' <<< "$asked" | wc -l)" 64

echo "scenario: a name with spaces and brackets in it does not lose the parent"
# /proc/<pid>/stat is "pid (comm) state ppid ..." and comm is whatever the
# program is called, parentheses and spaces included. Counting fields from the
# front would take the parent from the wrong one.
cp /usr/bin/sleep "$TMP/a) b (c"
"$TMP/a) b (c" 30 &
odd=$!
answer 27104
run "$odd" > /dev/null
asked="$(sed -n 's/.*port_for_pids({\([0-9,]*\)}).*/\1/p' "$TMP/calls")"
IFS=, read -r first second _ <<< "$asked"
check "it starts from the odd process" "$first" "$odd"
check "and goes on to its real parent, this shell" "$second" "$$"
kill "$odd" 2>/dev/null; wait "$odd" 2>/dev/null

echo "scenario: nothing to pair with is silence and a status"
answer nil
check "nil: nothing printed" "$(run $$)" ""
run $$ > /dev/null; check "nil: status 1" "$?" 1
answer 'error: [string "return"]:1: module not found'
check "an error text: nothing printed" "$(run $$)" ""
run $$ > /dev/null; check "an error text: status 1" "$?" 1
answer '27104.0'
check "a float, which an integer was promised to be: refused" "$(run $$)" ""
answer '27104 and more'
check "a number with trailing words: refused" "$(run $$)" ""
answer ''
check "silence from the compositor: nothing" "$(run $$)" ""
run $$ > /dev/null; check "silence: status 1" "$?" 1

echo "scenario: no compositor to ask"
answer 27104
env -i PATH="$TMP/bin:/usr/bin:/bin" STUB_DIR="$TMP" "$SCRIPT" $$ > "$TMP/out" 2>&1
check "no session signature: nothing printed" "$(cat "$TMP/out")" ""
check "and hyprctl was not even run" "$(calls)" 0
env -i PATH="$TMP/empty" HYPRLAND_INSTANCE_SIGNATURE=test "$BASH" "$SCRIPT" $$ > "$TMP/out" 2>&1
check "no hyprctl on the path: nothing printed" "$(cat "$TMP/out")" ""

echo "scenario: arguments"
run abc > "$TMP/out" 2>&1; status=$?
check "something that is not a pid is a usage error" "$status" 2
check "and says so" "$(cat "$TMP/out")" "pairing-port: not a pid: abc"
check "--help prints the first lines of the header" "$(run --help | head -1)" \
    "Print the port the nvim and the opencode of a desktop meet on, for the desktop"

echo "scenario: --wait is for a window that is not there yet"
answer nil nil 27104
check "it asks again until there is one" "$(run --wait $$)" "27104"
check "after three questions" "$(calls)" 3
answer nil
check "it gives up, and prints nothing" "$(run --wait $$)" ""
run --wait $$ > /dev/null; check "with status 1" "$?" 1
check "after the tries it was allowed" "$(calls)" 6
answer nil 27104
run $$ > /dev/null
check "without --wait the first nil is the answer" "$(calls)" 1
answer 'error: boom' 27104
run --wait $$ > /dev/null
check "--wait does not wait out an error: it will not change" "$(calls)" 1

echo
echo "scenario: the launcher"
cp "$LAUNCHER" "$TMP/lib/opencode-paired"
cat > "$TMP/lib/pairing-port" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/pairing-calls"
[ -e "$STUB_DIR/no-port" ] && exit 1
echo 27104
EOF
cat > "$TMP/bin/opencode" <<'EOF'
#!/usr/bin/env bash
{
    if [ -z "${OPENCODE_EDITOR_SSE_PORT+set}" ]; then echo "port: unset"; else echo "port: [$OPENCODE_EDITOR_SSE_PORT]"; fi
    echo "args: $*"
} > "$STUB_DIR/opencode-ran"
EOF
cat > "$TMP/bin/notify-send" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/notified"
EOF
chmod +x "$TMP/lib/"* "$TMP/bin/"*

# launch KEY=VALUE...: the launcher in a terminal, with the environment given.
launch() {
    rm -f "$TMP/opencode-ran" "$TMP/pairing-calls" "$TMP/notified"
    env -i PATH="$TMP/bin:/usr/bin:/bin" HOME="$TMP" STUB_DIR="$TMP" "$@" \
        script -qec "$TMP/lib/opencode-paired --some flag" /dev/null < /dev/null > /dev/null
}
ran() { cat "$TMP/opencode-ran" 2>/dev/null | tr '\n' ' ' | sed 's/ $//'; }

rm -f "$TMP/no-port"
launch HYPRLAND_INSTANCE_SIGNATURE=test
check "in a terminal, opencode gets the port, and its arguments" "$(ran)" "port: [27104] args: --some flag"
check "which was asked for with --wait" "$(cat "$TMP/pairing-calls")" "--wait"

launch HYPRLAND_INSTANCE_SIGNATURE=test OPENCODE_EDITOR_SSE_PORT=31000
check "a port already set is kept" "$(ran)" "port: [31000] args: --some flag"
check "and nothing is asked" "$(cat "$TMP/pairing-calls" 2>/dev/null)" ""

launch HYPRLAND_INSTANCE_SIGNATURE=test OPENCODE_EDITOR_SSE_PORT=
check "an empty one is kept too: it is how this is turned off for a run" "$(ran)" "port: [] args: --some flag"
check "and nothing is asked for that either" "$(cat "$TMP/pairing-calls" 2>/dev/null)" ""

env -i PATH="$TMP/bin:/usr/bin:/bin" HOME="$TMP" STUB_DIR="$TMP" HYPRLAND_INSTANCE_SIGNATURE=test \
    "$TMP/lib/opencode-paired" --not --a terminal < /dev/null > /dev/null 2>&1
check "with no terminal on the ends (a pipe, a script) no port is set" "$(ran)" "port: unset args: --not --a terminal"

# Both ends have to be a terminal, and neither alone is the test: a program the
# compositor starts has the session's VT on its stdin (bin/ide has the story),
# and a pipe has a terminal on one end and a reader on the other.
rm -f "$TMP/opencode-ran" "$TMP/pairing-calls"
env -i PATH="$TMP/bin:/usr/bin:/bin" HOME="$TMP" STUB_DIR="$TMP" HYPRLAND_INSTANCE_SIGNATURE=test \
    script -qec "$TMP/lib/opencode-paired --a --pipe > /dev/null" /dev/null < /dev/null > /dev/null
check "a terminal for stdin and a pipe for stdout: no port" "$(ran)" "port: unset args: --a --pipe"
rm -f "$TMP/opencode-ran" "$TMP/pairing-calls"
env -i PATH="$TMP/bin:/usr/bin:/bin" HOME="$TMP" STUB_DIR="$TMP" HYPRLAND_INSTANCE_SIGNATURE=test \
    script -qec "$TMP/lib/opencode-paired --from --a --file < /dev/null" /dev/null < /dev/null > /dev/null
check "a terminal for stdout and a file for stdin: no port" "$(ran)" "port: unset args: --from --a --file"
check "and neither asked the compositor" "$(cat "$TMP/pairing-calls" 2>/dev/null)" ""

touch "$TMP/no-port"
launch HYPRLAND_INSTANCE_SIGNATURE=test
check "no port to be had: opencode still starts, without one" "$(ran)" "port: unset args: --some flag"
check "and says so" "$(cat "$TMP/notified")" \
    "--urgency=low opencode Could not tell which desktop this is, so it is not following an nvim."

launch
check "outside a compositor opencode starts without one" "$(ran)" "port: unset args: --some flag"
check "and there is nothing to notify about" "$(cat "$TMP/notified" 2>/dev/null)" ""
rm -f "$TMP/no-port"

# A path with dirname and nothing else. /usr/bin is where the real opencode is, and
# a launcher test that can reach it is one run away from starting the real thing:
# an earlier version of this scenario did, and it tried to start a second
# background service beside the one the session was using.
rm "$TMP/bin/opencode"
mkdir -p "$TMP/minimal"
ln -sf "$(command -v dirname)" "$TMP/minimal/dirname"
env -i PATH="$TMP/minimal" HOME="$TMP" STUB_DIR="$TMP" "$BASH" "$TMP/lib/opencode-paired" > "$TMP/out" 2>&1
status=$?
check "no opencode: status 127" "$status" 127
check "and a message" "$(cat "$TMP/out")" "opencode-paired: opencode is not on PATH"

echo
printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]

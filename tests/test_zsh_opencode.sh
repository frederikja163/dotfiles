#!/usr/bin/env bash
# Harness for the `opencode` function in zsh/.zshrc: typing the command runs
# lib/opencode-paired, with the arguments intact, and falls back to the plain
# program when that script is not there.
#
# The function is cut out of the file itself and run in a bare zsh (`zsh -f`, no
# rc files), because the whole .zshrc sources oh-my-zsh and a test of a copy of
# the function would pass whatever the file said. Both programs it can start are
# stubs that write down what they were given, in a HOME of their own, so the real
# opencode is never started: an earlier test of the launcher did start it, and it
# tried to bring up a second background service beside the one in use.
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

if ! command -v zsh >/dev/null; then
    echo "SKIPPED: zsh is not installed"
    exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home/dotfiles/lib" "$TMP/bin"

pass=0; fail=0
check() {
    if [ "$2" = "$3" ]; then
        pass=$((pass + 1)); printf '  ok   %-62s %s\n' "$1" "$2"
    else
        fail=$((fail + 1)); printf '  FAIL %-62s got %s want %s\n' "$1" "$2" "$3"
    fi
}

count="$(grep -c '^opencode() {$' zsh/.zshrc)"
check "zsh/.zshrc defines the function once" "$count" 1

sed -n '/^opencode() {$/,/^}$/p' zsh/.zshrc > "$TMP/function.zsh"
check "and it was cut out whole" "$(tail -1 "$TMP/function.zsh")" "}"

cat > "$TMP/home/dotfiles/lib/opencode-paired" <<'EOF'
#!/usr/bin/env bash
printf 'paired:' > "$STUB_DIR/ran"
for arg in "$@"; do printf ' [%s]' "$arg" >> "$STUB_DIR/ran"; done
exit "${STUB_STATUS:-0}"
EOF
cat > "$TMP/bin/opencode" <<'EOF'
#!/usr/bin/env bash
printf 'plain:' > "$STUB_DIR/ran"
for arg in "$@"; do printf ' [%s]' "$arg" >> "$STUB_DIR/ran"; done
exit "${STUB_STATUS:-0}"
EOF
chmod +x "$TMP/home/dotfiles/lib/opencode-paired" "$TMP/bin/opencode"

# typed LINE: what the stubs saw when a shell was handed this line.
typed() {
    rm -f "$TMP/ran"
    env -i HOME="$TMP/home" PATH="$TMP/bin:/usr/bin:/bin" STUB_DIR="$TMP" STUB_STATUS="${STUB_STATUS:-0}" \
        zsh -f -c "source '$TMP/function.zsh'; $1"
    local status=$?
    printf '%s\n' "$(cat "$TMP/ran" 2>/dev/null)"
    return $status
}

echo "scenario: the script is there"
check "typing opencode runs the launcher" "$(typed 'opencode')" "paired:"
check "with its arguments, spaces and all" "$(typed "opencode run 'two words' --flag")" "paired: [run] [two words] [--flag]"
check "and an empty argument is still an argument" "$(typed "opencode ''")" "paired: []"
check "command opencode skips the function, for the plain program" "$(typed 'command opencode --version')" "plain: [--version]"
STUB_STATUS=3 typed 'opencode' > /dev/null; check "the launcher's exit status is the command's" "$?" 3

echo "scenario: the script is not there"
mv "$TMP/home/dotfiles/lib/opencode-paired" "$TMP/home/dotfiles/lib/opencode-paired.gone"
check "the plain program runs instead, so a moved clone does not lose the tool" "$(typed 'opencode a b')" "plain: [a] [b]"
STUB_STATUS=4 typed 'opencode' > /dev/null; check "and its exit status is the command's" "$?" 4
mv "$TMP/home/dotfiles/lib/opencode-paired.gone" "$TMP/home/dotfiles/lib/opencode-paired"

echo "scenario: the script is there and cannot be run"
chmod -x "$TMP/home/dotfiles/lib/opencode-paired"
check "that is the same as not being there" "$(typed 'opencode x')" "plain: [x]"
chmod +x "$TMP/home/dotfiles/lib/opencode-paired"

echo "scenario: a directory with a space in HOME"
mkdir -p "$TMP/my home/dotfiles/lib"
cp "$TMP/home/dotfiles/lib/opencode-paired" "$TMP/my home/dotfiles/lib/"
rm -f "$TMP/ran"
env -i HOME="$TMP/my home" PATH="$TMP/bin:/usr/bin:/bin" STUB_DIR="$TMP" \
    zsh -f -c "source '$TMP/function.zsh'; opencode ok"
check "the path is quoted, so it still runs" "$(cat "$TMP/ran" 2>/dev/null)" "paired: [ok]"

echo
printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]

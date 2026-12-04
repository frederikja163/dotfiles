#!/usr/bin/env bash
# Harness for `issue` in zsh/issue.zsh: it makes a worktree for an issue next to
# the ones that are there, on a branch of the same name, and leaves the shell in it.
#
# Real git, in repositories made in a scratch directory; a stub gh that answers
# from a table and writes down what it was asked, so GitHub is never reached; and
# a bare zsh (`zsh -f`) that sources the file itself, since the function has to be
# shown to change the directory of the shell that ran it. The shell prints its
# working directory as its last act, which is how a test reads where it ended up.
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
REPO="$PWD"

if ! command -v zsh >/dev/null; then
    echo "SKIPPED: zsh is not installed"
    exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/home"

pass=0; fail=0
check() {
    if [ "$2" = "$3" ]; then
        pass=$((pass + 1)); printf '  ok   %-62s %s\n' "$1" "$2"
    else
        fail=$((fail + 1)); printf '  FAIL %-62s got %s want %s\n' "$1" "$2" "$3"
    fi
}

cat > "$TMP/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/gh.log"
case "$*" in
    "issue view --json title --jq .title -- 2372") echo "Stuck in restarting: the runner's state!" ;;
    "issue view --json title --jq .title -- https://github.com/o/r/issues/77") echo "Log events" ;;
    *) exit 1 ;;
esac
EOF
chmod +x "$TMP/bin/gh"

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

# A project laid out the way the runner repository is: the main checkout is one
# folder among its worktrees, in a parent of its own.
make_project() {
    local parent="$1"
    mkdir -p "$parent"
    git init -q -b main "$parent/main"
    git -C "$parent/main" commit -q --allow-empty -m first
}

# run DIR LINE...: run LINE in a shell that starts in DIR; print what it printed,
# then the directory it ended in. gh is the stub, and HOME is a scratch one.
run() {
    local dir="$1"; shift
    env -i HOME="$TMP/home" PATH="$TMP/bin:/usr/bin:/bin" STUB_DIR="$TMP" XDG_DATA_HOME="$TMP/home/.local/share" \
        zsh -f -c "source '$REPO/zsh/issue.zsh'; cd '$dir' && $* ; print -r -- \"pwd=\$PWD\"" 2>&1
}
where() { printf '%s\n' "$1" | sed -n 's/^pwd=//p'; }

echo "scenario: a title from GitHub, in a project with its worktrees side by side"
make_project "$TMP/proj"
git -C "$TMP/proj/main" worktree add -q -b 2371-log-events "$TMP/proj/2371-log-events"
out="$(run "$TMP/proj/2371-log-events" issue 2372)"
check "the shell ends in a sibling named <number>-<title>" "$(where "$out")" "$TMP/proj/2372-stuck-in-restarting-the-runner"
check "the branch has the same name" "$(git -C "$TMP/proj/main" branch --list '2372-*' --format='%(refname:short)')" "2372-stuck-in-restarting-the-runner"
check "and the worktree is on it" "$(git -C "$TMP/proj/2372-stuck-in-restarting-the-runner" branch --show-current)" "2372-stuck-in-restarting-the-runner"
check "gh was asked for the title" "$(grep -c 'issue view' "$TMP/gh.log")" 1

echo "scenario: typed again, from the new worktree"
: > "$TMP/gh.log"
out="$(run "$TMP/proj/2372-stuck-in-restarting-the-runner" issue 2372)"
check "it goes there and makes nothing new" "$(where "$out")" "$TMP/proj/2372-stuck-in-restarting-the-runner"
check "there are still three worktrees" "$(git -C "$TMP/proj/main" worktree list | wc -l)" 3
check "and GitHub was not asked" "$(wc -l < "$TMP/gh.log")" 0

echo "scenario: an issue url"
out="$(run "$TMP/proj/main" issue https://github.com/o/r/issues/77)"
check "the number in it is used" "$(where "$out")" "$TMP/proj/77-log-events"

echo "scenario: a #number"
out="$(run "$TMP/proj/main" issue '\#78' words for it)"
check "is accepted, and the given words name it" "$(where "$out")" "$TMP/proj/78-words-for-it"

echo "scenario: words given"
: > "$TMP/gh.log"
out="$(run "$TMP/proj/main" issue 90 Fix: the Thing, now please quickly)"
check "they are slugged, five at most" "$(where "$out")" "$TMP/proj/90-fix-the-thing-now-please"
check "and GitHub is not asked" "$(wc -l < "$TMP/gh.log")" 0

echo "scenario: a branch left behind by a removed worktree"
git -C "$TMP/proj/main" worktree remove "$TMP/proj/90-fix-the-thing-now-please"
out="$(run "$TMP/proj/main" issue 90 Fix the thing now please)"
check "the branch is reused" "$(where "$out")" "$TMP/proj/90-fix-the-thing-now-please"

echo "scenario: a project with no linked worktrees yet"
make_project "$TMP/solo"
out="$(run "$TMP/solo/main" issue 5 first one)"
check "goes beside the main checkout" "$(where "$out")" "$TMP/solo/5-first-one"

echo "scenario: opencode's own worktrees are not where new ones go"
make_project "$TMP/oc"
mkdir -p "$TMP/home/.local/share/opencode/worktree/abc"
git -C "$TMP/oc/main" worktree add -q -b scratch "$TMP/home/.local/share/opencode/worktree/abc/scratch"
out="$(run "$TMP/oc/main" issue 6 something)"
check "ignored when finding the parent" "$(where "$out")" "$TMP/oc/6-something"

echo "scenario: new worktrees start from the main checkout's HEAD"
git -C "$TMP/proj/main" commit -q --allow-empty -m second
out="$(run "$TMP/proj/2371-log-events" issue 91 from main)"
check "not from the worktree it was typed in" \
    "$(git -C "$TMP/proj/91-from-main" rev-parse HEAD)" "$(git -C "$TMP/proj/main" rev-parse HEAD)"

echo "scenario: things that should stop it"
mkdir -p "$TMP/plain"
out="$(run "$TMP/plain" issue 5 x)"
check "outside a repository it refuses and stays put" "$(where "$out")" "$TMP/plain"
case "$out" in *"not in a git repository"*) r=yes ;; *) r=no ;; esac
check "and says why" "$r" yes

out="$(run "$TMP/proj/main" issue banana)"
check "a non-number does nothing" "$(where "$out")" "$TMP/proj/main"

out="$(run "$TMP/proj/main" issue 4040)"
check "a title that cannot be read makes no worktree" "$(where "$out")" "$TMP/proj/main"
check "and none is made" "$(ls -d "$TMP"/proj/4040-* 2>/dev/null | wc -l)" 0
case "$out" in *"give the words"*) r=yes ;; *) r=no ;; esac
check "and the message says to give the words" "$r" yes

out="$(run "$TMP/proj/main" issue 92 '!!!')"
check "words with nothing usable in them make none either" "$(where "$out")" "$TMP/proj/main"

out="$(run "$TMP/proj/main" issue)"
case "$out" in *usage*) r=yes ;; *) r=no ;; esac
check "no argument prints the usage" "$r" yes

echo "scenario: PATH survives"
out="$(run "$TMP/proj/main" 'issue 93 path check; command -v git')"
case "$out" in */git*) r=yes ;; *) r=no ;; esac
check "the function does not empty the search path" "$r" yes

echo
printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]

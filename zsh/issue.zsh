# issue: open a worktree for a GitHub issue and cd into it.
#
#   issue 2372                  worktree for issue 2372, named from its title
#   issue 2372 stuck restarting named from the words given, without asking GitHub
#   issue <issue url>           the same as the number in it
#
# Sourced from .zshrc. It is a function and not a script in bin/ because it ends
# by changing the directory of the shell it was typed in, which nothing started
# as a child can do. That is also all there is to making a quake terminal "follow"
# the new worktree: hypr/quake.lua already renames the desktop after wherever the
# terminal's shell is, so the `cd` here is the whole of it, and nothing has to be
# told about opencode, the desktop or the terminal. An opencode is started in the
# new directory by typing `opencode` there.
#
# An opencode /issue command was asked for first, to move the session and the quake
# terminal together. It was dropped because the session can be moved and the
# terminal cannot: nothing here may type into a shell from outside (kitty's remote
# control is left off on purpose, see terminal-log.zsh), and starting the terminal
# again in the new directory kills whatever is running in it, which can be the
# opencode itself. Asked from inside the shell, the problem does not exist.
#
# WHERE IT GOES follows the layout opencode/worktrees.md describes: next to the
# worktrees that are already there, as a folder named <number>-<short-kebab-title>,
# on a branch of the same name. The parent is read from `git worktree list`, never
# assumed: the directory the linked worktrees share, or the one the main checkout
# is in when there are none yet. Worktrees opencode made under ~/.local/share/opencode
# are not counted, because that is exactly where new ones are not meant to go.
#
# It branches from the main checkout's HEAD and fetches nothing. Whether the
# remote's updates reach the working copy is a decision of the one typing, and a
# command that quietly did it would have made it for them.
#
# The title is read with `gh issue view`, which only reads. It is the one thing
# here that touches the network, and the words after the number replace it, which
# is the way round a missing gh, no sign-in, or an issue in some other repository.
# With neither a title nor words it stops, rather than make a worktree called
# "2372": a name with no words in it is what the layout is there to avoid.
#
# An issue that already has a worktree (a folder starting with its number, at the
# place new ones go) is not made again; the shell goes there. So it is safe to
# type twice, and to type from inside any of the project's worktrees.
issue() {
  emulate -L zsh
  setopt extended_glob

  local ref=$1
  if [[ -z $ref || $ref == -h || $ref == --help ]]; then
    print -u2 "usage: issue <number|issue url> [title words...]"
    [[ -z $ref ]] && return 2
    return 0
  fi
  shift

  local number=${ref##*/}
  number=${number#\#}
  if [[ $number != <-> ]]; then
    print -u2 "issue: not an issue number or url: $ref"
    return 2
  fi

  local porcelain
  porcelain=$(git worktree list --porcelain 2>/dev/null) || {
    print -u2 "issue: not in a git repository"
    return 1
  }

  # The first entry is always the main checkout, and the rest are linked ones.
  local -a paths
  local line
  for line in ${(f)porcelain}; do
    [[ $line == "worktree "* ]] && paths+=(${line#worktree })
  done
  local main=$paths[1]

  local parent=${main:h}
  # Not `path`, which zsh ties to PATH: making it local empties the search path.
  local tree
  for tree in ${paths[2,-1]}; do
    [[ $tree == $XDG_DATA_HOME/opencode/worktree/* || $tree == ~/.local/share/opencode/worktree/* ]] && continue
    parent=${tree:h}
    break
  done

  for tree in $parent/$number-*(N/); do
    print -r -- "issue: $tree:t already has a worktree"
    cd -- $tree
    return
  done

  local title
  if (( $# )); then
    title=$*
  else
    if ! (( $+commands[gh] )); then
      print -u2 "issue: gh is not installed; give the title words: issue $number <words>"
      return 1
    fi
    title=$(cd -- $main && gh issue view --json title --jq .title -- $ref 2>/dev/null)
    if [[ -z $title ]]; then
      print -u2 "issue: could not read the title of $ref from GitHub; give the words: issue $number <words>"
      return 1
    fi
  fi

  # Lower case, anything that is not a letter or digit becomes a hyphen, and the
  # first five words are kept: a title is a sentence and a folder name is not.
  local slug=${title:l}
  slug=${slug//[^a-z0-9]##/-}
  slug=${slug##-##}
  slug=${slug%%-##}
  local -a words=(${(s:-:)slug})
  slug=${(j:-:)words[1,5]}
  if [[ -z $slug ]]; then
    print -u2 "issue: nothing usable in the title \"$title\"; give the words: issue $number <words>"
    return 1
  fi

  local name=$number-$slug
  local target=$parent/$name

  # A branch left over from an earlier worktree is reused, not an error: the
  # worktree may have been removed with `git cleanup worktrees` and the branch
  # kept, which is the usual way to come back to an issue.
  if git -C $main show-ref --verify --quiet refs/heads/$name; then
    git -C $main worktree add -- $target $name || return
  else
    git -C $main worktree add -b $name -- $target || return
  fi

  cd -- $target
}

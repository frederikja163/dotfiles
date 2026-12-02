# Write down the commands typed in a quake terminal, for the opencode on that
# desktop to read (opencode/plugins/terminal-log).
#
# Sourced from .zshrc and does nothing unless DOTFILES_TERMINAL_LOG names a file.
# Only hypr/quake.lua sets that, for the terminal it starts, so an ordinary
# terminal, an ssh session or a shell inside nvim writes nothing. A quake terminal
# is the one that belongs to a desktop and never moves, which is why it is the one
# worth sharing: its desktop, and so the opencode it should tell, is known when it
# is started. Any other terminal would need the answer asked of the compositor on
# every command, and says nothing about which desktop's agent should hear.
#
# One line per command, tab separated, written when the command is over:
#
#   <epoch seconds> <exit status> <milliseconds> <directory> <command>
#
# with backslash, newline, tab and carriage return in the last two written \\ \n
# \t \r, so a record is always one line and the reader can undo it. Commands only,
# no output. Capturing output means kitty's remote control, which lets any program
# in the terminal type into every other one; that is a larger decision than this.
#
# WHAT IS NOT WRITTEN, because it goes to a model provider and into the session:
#
#   - a command typed with a leading space. oh-my-zsh already has hist_ignore_space
#     on, so a space already means "keep this out of my history"; it means the same
#     here, and preexec is handed the line with the space still on it.
#   - the commands that say nothing: cd, ls and the rest of IGNORED, when they are
#     the whole line. `cd foo && make` is a command and is kept.
#   - anything that mentions a password, a token, a secret, an api key, an
#     authorization header or a bearer. This is a net with large holes -- a secret
#     in a variable that has some other name goes straight through -- and it errs
#     towards leaving a command out. The leading space is the real way.
#
# A command is cut at 500 characters. The file is emptied when it passes a
# megabyte, and the reader notices the file got shorter and starts again.
#
# $? needs no care here. It was assumed that a precmd hook ahead of this one could
# replace it, and the hook was put at the front of precmd_functions to be safe; zsh
# hands every hook the status of the last command, as tests/test_terminal_log.sh
# shows with a hook that runs `true` first, so the reordering was removed.
[[ -n $DOTFILES_TERMINAL_LOG && -o interactive ]] || return 0
zmodload zsh/datetime zsh/stat 2>/dev/null || return 0

typeset -g _terminal_log_cmd _terminal_log_start
typeset -ga _terminal_log_ignored
_terminal_log_ignored=(cd ls ll la l clear cls pwd exit logout history fg bg jobs title)

_terminal_log_escape() {
  local text=$1
  text=${text//\\/\\\\}
  text=${text//$'\n'/\\n}
  text=${text//$'\t'/\\t}
  text=${text//$'\r'/\\r}
  REPLY=$text
}

# extended_glob locally, because the `#` quantifiers below mean nothing without it
# and a shell that does not have it set is the ordinary case: a pattern that
# silently never matches is how the secrets filter first did nothing at all. And
# ${${(z)line}[1]} is the first *character* of a scalar -- the words have to be
# put in an array before one can be picked.
_terminal_log_preexec() {
  setopt local_options extended_glob
  _terminal_log_cmd=
  local line=$1
  [[ $line == [[:space:]]* ]] && return
  line=${line%%[[:space:]]#}
  [[ -n $line ]] || return

  if [[ $line != *[\;\&\|]* ]]; then
    local -a words
    words=(${(z)line})
    (( ${_terminal_log_ignored[(Ie)${words[1]}]} )) && return
  fi
  [[ ${line:l} == *(password|passwd|secret|token|api[_-]#key|authorization|bearer)* ]] && return

  (( ${#line} > 500 )) && line="${line[1,500]}…"
  _terminal_log_cmd=$line
  _terminal_log_start=$EPOCHREALTIME
}

_terminal_log_precmd() {
  local code=$?
  [[ -n $_terminal_log_cmd ]] || return $code

  local -a size
  zstat -A size +size -- $DOTFILES_TERMINAL_LOG 2>/dev/null
  (( ${size[1]:-0} > 1048576 )) && : >| $DOTFILES_TERMINAL_LOG

  local took=$(( (EPOCHREALTIME - _terminal_log_start) * 1000 ))
  _terminal_log_escape $PWD;  local where=$REPLY
  _terminal_log_escape $_terminal_log_cmd; local what=$REPLY
  print -r -- "${EPOCHSECONDS}"$'\t'"${code}"$'\t'"${took%.*}"$'\t'"${where}"$'\t'"${what}" \
    >> $DOTFILES_TERMINAL_LOG 2>/dev/null
  _terminal_log_cmd=
  return $code
}

autoload -Uz add-zsh-hook
add-zsh-hook preexec _terminal_log_preexec
add-zsh-hook precmd _terminal_log_precmd

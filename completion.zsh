# zsh completion for `ws` and the wsc / wsa / wsd / wsp shorthands.
# Source this from your zshrc, after compinit:
#
#   source ~/src/git_workspaces/completion.zsh
#
# Nothing here goes stale: the subcommands, workspace names and repo names are
# all asked of the `ws` binary next to this file when TAB is pressed.

_ws_cli_bin="${${(%):-%x}:A:h}/bin/ws"

# The subcommands (name:description), fetched once per shell, on first use.
_ws_cli_load_commands() {
  (( ${#_ws_cli_commands} )) && return
  _ws_cli_commands=(${(f)"$(command "$_ws_cli_bin" __complete commands 2>/dev/null)"})
}
typeset -ga _ws_cli_commands

# Candidates come from the binary at TAB time, so they are never stale. Names
# already on the line are left out, so `ws delete a <TAB>` doesn't offer a again.
_ws_cli_candidates() {
  local -a names
  names=(${(f)"$(command "$_ws_cli_bin" __complete "$1" 2>/dev/null)"})
  names=(${names:|words})
  compadd -a names
}
_ws_cli_workspaces() { _ws_cli_candidates workspaces }
_ws_cli_repos()      { _ws_cli_candidates repos }
_ws_cli_addable()    { _ws_cli_candidates addable }
_ws_cli_snapshot_args() {
  (( CURRENT == 2 )) && compadd status rm
  _ws_cli_candidates repos
}

# The arguments of one subcommand; $words is that subcommand's own line.
_ws_cli_args() {
  case "$1" in
    create)
      _arguments -s \
        '--bg[do not switch to the new workspace]' \
        '--no-window[run no pre-create / created hooks]' \
        '--repo=[repo to create from (default: the one you are in)]:repo:_ws_cli_repos' \
        ':branch: ' ;;
    add)
      _arguments -s \
        '--in=[workspace to add to (default: the one you are in)]:workspace:_ws_cli_workspaces' \
        '*:repo:_ws_cli_addable' ;;
    delete)
      _arguments -s \
        '(-f --force)'{-f,--force}'[skip the pre-delete hook]' \
        '(-i --interactive)'{-i,--interactive}'[pick which to delete from a checklist]' \
        '*:workspace:_ws_cli_workspaces' ;;
    list)
      _arguments -s \
        '(-l --long)'{-l,--long}'[also show the repos and branch of each workspace]' \
        '(-d --dirty)'{-d,--dirty}'[--long, marking repos with uncommitted changes (slower)]' ;;
    purge)
      _arguments -s \
        '(-y --yes)'{-y,--yes}'[do not ask for confirmation]' \
        '(-f --force)'{-f,--force}'[include dirty and hook-refused workspaces]' ;;
    repos)
      _arguments -s \
        '--in=[workspace to look at (default: the one you are in)]:workspace:_ws_cli_workspaces' ;;
    switch)
      _arguments ':workspace:_ws_cli_workspaces' ;;
    snapshot)
      _arguments -s \
        '--all[every repo whose .ws-init defines a build]' \
        '--force[rebuild even if up to date]' \
        '*:repo:_ws_cli_snapshot_args' ;;
    pick)
      _arguments ':what:(repos)' ;;
    completion)
      _arguments ':shell:(zsh)' ;;
    help)
      _ws_cli_load_commands
      _arguments ':command:(${_ws_cli_commands%%\:*})' ;;
  esac
}

_ws_cli() {
  if (( CURRENT == 2 )); then
    _ws_cli_load_commands
    _describe -t commands 'ws command' _ws_cli_commands
    return
  fi
  local cmd=${words[2]}
  shift words; (( CURRENT-- ))
  _ws_cli_args "$cmd"
}
_ws_cli_wsc() { _ws_cli_args create }
_ws_cli_wsa() { _ws_cli_args add }
_ws_cli_wsd() { _ws_cli_args delete }
_ws_cli_wsp() { _ws_cli_args purge }

if (( $+functions[compdef] )); then
  compdef _ws_cli ws
  compdef _ws_cli_wsc wsc
  compdef _ws_cli_wsa wsa
  compdef _ws_cli_wsd wsd
  compdef _ws_cli_wsp wsp
else
  print -u2 "ws completion: compdef not found — source completion.zsh after compinit."
fi

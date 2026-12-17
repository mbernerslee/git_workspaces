#!/usr/bin/env zsh
# Compat shim: `ws-repos.sh [list]` is `ws repos`, `ws-repos.sh add <repo>...`
# is `ws add <repo>...`. Kept because other tooling calls this path.
ws="${0:A:h}/ws"
case "${1:-list}" in
  list|ls) exec "$ws" repos ;;
  add)     shift; exec "$ws" add "$@" ;;
  *)       print -u2 "Unknown command: '$1' (use 'list' or 'add <repo>')."; exit 1 ;;
esac

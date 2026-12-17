#!/usr/bin/env zsh
# Compat shim: `ws-snapshot.sh …` is `ws snapshot …`. Kept because other
# tooling calls this path.
exec "${0:A:h}/ws" snapshot "$@"

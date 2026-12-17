# `ws` as a single binary with subcommands

## Intent

Workspace commands are scattered across shell functions (`wsc`, `wsa`, `wsd`,
`wsp`, `ws`, `wt`) and nine `bin/*.sh` scripts, so they are hard to discover:
there was no way to list workspaces, and no one place to look. Replace them
with one standard CLI, `ws <command>`, that is a real executable.

## Goals

- `bin/ws` is the one entry point for people, scripts, agents and tv.
- Bare `ws`, `ws help` and `ws <command> --help` say what exists.
- `wsc` and `wsd` stay as shorthands for `ws create` and `ws delete`.

## Non-goals

- No change to what create / add / delete / purge / snapshot actually do, to
  the hooks, or to the `.ws-init` protocol.
- No change to the `_ws_*` library functions: `dev_setup`
  (`routines-spawn.sh`, `ploy/zshrc`) sources `git_workspaces.zsh` and calls
  them directly.
- No edits to `dev_setup` in this change (follow-ups listed below).

## Approaches

1. **Pure binary (picked).** `bin/ws` is a zsh executable that sources the
   library and dispatches. Simplest, one code path. Cost: it cannot change the
   caller's directory, so three conveniences go — `wsa` dropping you into the
   added repo, and `wsd` / `wsp` stepping out of a workspace being deleted (and
   back on refusal). Matt accepted that cost.
2. **Shell-function `ws` plus a binary for scripts.** Keeps the `cd`
   conveniences, but two entry points and the function shadows the binary.
3. **Binary plus wrapper functions for the `cd` cases.** Then `wsd` is not
   really `ws delete`, which is the opposite of what was asked.

## Design

### Commands

| Command | Does | Replaces |
|---|---|---|
| `ws create [--bg] [--no-window] [--repo <repo\|path>] [<branch>]` | create a workspace; repo defaults to the one the cwd is in; prompts for the branch if missing and on a tty | `wsc`, `ws-create.sh` |
| `ws add [--in <workspace>] <repo>...` | add repos to a workspace (default: the one the cwd is in) | `wsa`, `wt-add.sh`, `ws-repos.sh add` |
| `ws delete [-f\|--force] [name\|path ...]` | delete workspaces; none given = the one the cwd is in | `wsd`, `ws-delete.sh` |
| `ws purge [--yes] [--force]` | delete every workspace the `active` hook doesn't list | `wsp` |
| `ws list` | one line per workspace: name, repos, branch | `wsl`, `ws-list.sh` |
| `ws repos [--in <workspace>]` | repos in this workspace and what is addable | `ws-repos.sh list` |
| `ws switch <workspace-dir\|repo-dir>` | run the `switch` hook for a workspace or one of its repos | `ws-switch.sh`, `wt-switch.sh` |
| `ws snapshot ...` | same arguments as `ws-snapshot.sh` today | `ws-snapshot.sh` |
| `ws pick [repos]` | the tv picker over workspaces; `repos` = over the current workspace's repos | `ws`, `wt` functions |
| `ws completion [zsh]` | print the zsh completion script for `ws` and the shorthands | the `compdef` lines in `git_workspaces.zsh` |
| `ws help`, bare `ws`, `-h` / `--help` | usage | — |

Unknown commands print the usage and exit 2.

### Completion

`ws completion` (or `ws completion zsh`; any other shell is an error) prints a
zsh completion script on stdout. It goes in the zshrc, after `compinit`:

    source <(ws completion)

What it completes:

- `ws <TAB>` — the subcommands, each with its one-line description.
- `ws delete <TAB>`, `ws switch <TAB>`, `--in <TAB>` — existing workspace
  names, any number of them for `delete`.
- `ws add <TAB>` — repos under `$WS_SRC_ROOT` that are not already in the
  current workspace, any number of them.
- `ws create --repo <TAB>` — repos under `$WS_SRC_ROOT`.
- `ws snapshot <TAB>` — `status`, `rm`, `--all`, and repo names.
- `ws pick <TAB>` — `repos`.
- Each command's flags after `-`.
- `wsc`, `wsd`, `wsa`, `wsp` complete as their `ws` commands do.

The workspace and repo candidates are fetched at TAB time by calling hidden
`ws` plumbing subcommands, so the script never goes stale and honours
`$WS_ROOT` / `$WS_SRC_ROOT`. The subcommand list and descriptions in the script
are generated from the same table that drives dispatch and `ws help`, so a new
subcommand cannot be missing from completion.

`git_workspaces.zsh` no longer registers any completion itself: the generated
script is the only source. Until the `source <(ws completion)` line is added to
the zshrc, the `wsa` / `wsd` completion that works today stops working.

### What stays in the sourced file

`git_workspaces.zsh` is still sourced from the zshrc. It keeps the library
(`_ws_*`), the `chpwd` hook that exports `WS_NAME`, and the shorthands. It no longer defines `ws`, `wt`, `wsl`, or bodies for the others.

### Shorthands (builder's call, flagged)

`wsc`, `wsd`, `wsa`, `wsp` are one-line functions — `wsc() { ws create "$@" }`
— not literal `alias` lines. Behaviour is identical for a person, but an alias
defined by `source` is not expanded later in the same `zsh -c '…'` string,
and that is exactly how agents are told to call `wsc` today. `wt` is dropped.

### Scripts in `bin/`

- Removed: `ws-create.sh`, `ws-delete.sh`, `ws-list.sh`, `ws-switch.sh`,
  `wt-add.sh`, `wt-switch.sh`, `wt-list.sh`, `src-repos-list.sh`.
- Kept as one-line shims that `exec ws …`: `ws-repos.sh` (`list` → `ws repos`,
  `add` → `ws add`) and `ws-snapshot.sh`, because `dev_setup` calls both by
  path.
- The tv channel files keep their names (they are symlinked into
  `~/.config/television/cable/`) and call `ws …`. The two list sources tv
  needs become hidden plumbing subcommands.

### Behaviour changes

- `ws add` leaves you where you were.
- `ws delete` / `ws purge` from inside a doomed workspace leave the shell in a
  removed directory (the `deleted` hook normally kills that window anyway).

### Tests

Existing tests keep passing, driving the binary where they drove `wsc` / `wsd`.
The two `wsd` tests that assert step-out / step-back are replaced by ones
asserting the new behaviour. New tests cover dispatch, help, unknown command,
`ws list`, `ws repos`, the two shims, and completion (the script loads under
`zsh -f` with `compinit`, and the plumbing subcommands return the right
candidates).

## Left to the builder

Internal layout of `bin/ws`, names of the hidden plumbing subcommands, help
wording, completion details.

## Follow-ups outside this repo (not done here)

`dev_setup` keeps working unchanged, but its docs should move to the new
spelling: `claude/common.md` ("`wsc`/`wsa` are zsh functions, not on PATH"),
`ploy/server/ws-init` (`ws-repos.sh list|add`), and `shared/zshrc_dev`, which
also needs the `source <(ws completion)` line.

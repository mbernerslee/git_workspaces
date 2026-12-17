#!/usr/bin/env bash
# Tests for the `ws` binary's own layer: dispatch, help, argument parsing, the
# shorthands, the compat shims, and completion. (What the commands do
# underneath is covered by the other test files.)
# Run: tests/ws_cli_test.sh   (exit 1 on any failure)
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WSZSH="$here/../git_workspaces.zsh"
WS="$here/../bin/ws"

# pwd -P: macOS $TMPDIR is a /var → /private/var symlink with a trailing slash.
T="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/ws-cli-test.XXXXXX")" && pwd -P)"
trap 'rm -rf "$T"' EXIT
export WS_ROOT="$T/workspaces" WS_SRC_ROOT="$T/src" WS_HOOKS_DIR="$T/hooks" WS_STATE="$T/tv-ws"
export HOOK_LOG="$T/hooks.log"
unset WS_NAME TMUX TMUX_PANE WS_SNAPSHOT_MAX_AGE WS_FRESH
export WS_SNAPSHOT_ROOT="$T/snapshots"
mkdir -p "$WS_ROOT" "$WS_SRC_ROOT" "$WS_HOOKS_DIR" "$T/bin" "$T/elsewhere"
export PATH="$T/bin:$PATH"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
printf '#!/usr/bin/env bash\nexit 0\n' >"$T/bin/direnv"; chmod +x "$T/bin/direnv"

pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "  ok   $1"; }
bad() { fail=$((fail + 1)); echo "  FAIL $1"; [ -n "${2:-}" ] && echo "       $2"; }
assert_eq()       { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected: [$3] got: [$2]"; fi; }
assert_contains() { if grep -qF -- "$3" <<<"$2"; then ok "$1"; else bad "$1" "missing [$3] in: $2"; fi; }
assert_not_contains() { if grep -qF -- "$3" <<<"$2"; then bad "$1" "unexpected [$3] in: $2"; else ok "$1"; fi; }
assert_dir()      { if [ -d "$2" ]; then ok "$1"; else bad "$1" "no dir $2"; fi; }
assert_no_dir()   { if [ ! -e "$2" ]; then ok "$1"; else bad "$1" "$2 exists"; fi; }
# ws <args> — run the binary from $T/elsewhere. stdout+stderr in $OUT, rc in $RC.
ws()    { OUT="$(cd "$T/elsewhere" && "$WS" "$@" 2>&1 </dev/null)"; RC=$?; }
# ws_in <dir> <args> — the same, from <dir>.
ws_in() { local d="$1"; shift; OUT="$(cd "$d" && "$WS" "$@" 2>&1 </dev/null)"; RC=$?; }

mkrepo() {  # a main clone with an origin
  git init -q --bare -b master "$T/origin/$1.git"
  git clone -q "$T/origin/$1.git" "$WS_SRC_ROOT/$1" 2>/dev/null
  ( cd "$WS_SRC_ROOT/$1" && echo hi >README && git add README && git commit -qm init && git push -q origin master \
    && git remote set-head origin master )
}
mkrepo repo; mkrepo other; mkrepo third

echo "== help and dispatch"
ws; assert_eq "bare ws: rc 0" "$RC" 0
assert_contains "…lists the commands" "$OUT" "create "
for c in create add delete purge list repos switch snapshot pick completion help; do
  assert_contains "help lists $c" "$OUT" "  $c "
done
bare="$OUT"
ws help;   assert_eq "ws help = bare ws" "$OUT" "$bare"
ws --help; assert_eq "ws --help = bare ws" "$OUT" "$bare"
ws delete --help
assert_eq "ws <command> --help: rc 0" "$RC" 0
assert_contains "…shows that command's arguments" "$OUT" "Usage: ws delete [-f|--force]"
ws help add; assert_contains "ws help <command> does the same" "$OUT" "Usage: ws add [--in <workspace>] <repo>..."
ws nope
assert_eq "unknown command: rc 2" "$RC" 2
assert_contains "…named" "$OUT" "Unknown command: nope"
assert_contains "…with the usage" "$OUT" "Usage: ws <command>"
ws delete --bogus; assert_eq "unknown option: rc 2" "$RC" 2
assert_contains "…with the command's usage" "$OUT" "Usage: ws delete"

echo "== create"
ws create feat
assert_eq "outside a repo, no --repo: rc 1" "$RC" 1
assert_contains "…says how to fix it" "$OUT" "--repo"
ws create --repo repo
assert_eq "no branch, no tty: rc 2" "$RC" 2
ws create --repo repo --no-window feat
assert_eq "create --repo <name>: rc 0" "$RC" 0
assert_dir "workspace made" "$WS_ROOT/feat/repo"
ws_in "$WS_ROOT/feat/repo" create --no-window second
assert_eq "create from inside a worktree: rc 0" "$RC" 0
assert_eq "…made from the main clone, on the new branch" "$(git -C "$WS_ROOT/second/repo" branch --show-current)" "second"
ws_in "$WS_SRC_ROOT/other" create --repo="$WS_SRC_ROOT/repo" --no-window third
assert_dir "--repo=<path> wins over the cwd's repo" "$WS_ROOT/third/repo"

echo "== add"
ws add other
assert_eq "outside a workspace, no --in: rc 1" "$RC" 1
ws_in "$WS_ROOT/feat/repo" add
assert_eq "no repo: rc 2" "$RC" 2
ws_in "$WS_ROOT/feat/repo" add other
assert_dir "add to the workspace you are in" "$WS_ROOT/feat/other"
ws add --in second other third
assert_dir "add --in <name>, several repos (1)" "$WS_ROOT/second/other"
assert_dir "add --in <name>, several repos (2)" "$WS_ROOT/second/third"
ws add --in nosuch other; assert_eq "--in a missing workspace: rc 1" "$RC" 1
echo "$WS_ROOT/third" >"$WS_STATE"
ws add --picked "$WS_SRC_ROOT/other"
assert_dir "add --picked uses the tv picker's workspace" "$WS_ROOT/third/other"
rm -f "$WS_STATE"

echo "== repos"
ws repos; assert_eq "outside a workspace: rc 1" "$RC" 1
ws_in "$WS_ROOT/feat/repo" repos
assert_contains "names the workspace" "$OUT" "Workspace: feat  (branch: feat)"
assert_contains "lists what is in it" "$OUT" "  - other"
assert_contains "lists what could be added" "$OUT" "  - third"
assert_eq "…each repo once (in it OR addable)" "$(grep -c -- '- other$' <<<"$OUT")" "1"
ws repos --in third; assert_contains "repos --in <name>" "$OUT" "Workspace: third"

echo "== switch"
cat >"$WS_HOOKS_DIR/switch" <<'EOF2'
#!/usr/bin/env bash
echo "switch WS_NAME=$WS_NAME WS_DIR=$WS_DIR" >>"$HOOK_LOG"
EOF2
chmod +x "$WS_HOOKS_DIR/switch"
ws switch feat
assert_contains "a workspace name lands at its root" "$(tail -1 "$HOOK_LOG")" "switch WS_NAME=feat WS_DIR=$WS_ROOT/feat"
ws switch "$WS_ROOT/feat/other"
assert_contains "a repo dir lands in that worktree" "$(tail -1 "$HOOK_LOG")" "switch WS_NAME=feat WS_DIR=$WS_ROOT/feat/other"
ws switch nosuch; assert_eq "missing workspace: rc 1" "$RC" 1
ws switch "$T/elsewhere"; assert_eq "a dir outside \$WS_ROOT: rc 1" "$RC" 1
ws switch; assert_eq "no argument: rc 2" "$RC" 2

echo "== delete"
ws delete; assert_eq "outside a workspace, no name: rc 2" "$RC" 2
ws delete third
assert_eq "delete by name: rc 0" "$RC" 0
assert_no_dir "…gone" "$WS_ROOT/third"
ws_in "$WS_ROOT/second/other" delete
assert_eq "delete the workspace you are in: rc 0" "$RC" 0
assert_no_dir "…gone" "$WS_ROOT/second"
ws delete nosuch; assert_eq "missing workspace: rc 1" "$RC" 1

echo "== delete - (workspaces from stdin)"
for w in p1 p2 keep1; do ws create --repo repo --no-window "$w"; done
OUT="$(cd "$T/elsewhere" && "$WS" list | grep '^p[0-9]$' | "$WS" delete - 2>&1)"; RC=$?
assert_eq "ws list | grep | ws delete -: rc 0" "$RC" 0
assert_no_dir "p1 gone" "$WS_ROOT/p1"
assert_no_dir "p2 gone" "$WS_ROOT/p2"
assert_dir "what the filter left out is kept" "$WS_ROOT/keep1/repo"
assert_dir "…and so is everything else" "$WS_ROOT/feat/repo"
ws create --repo repo --no-window p3
OUT="$(cd "$T/elsewhere" && "$WS" list --long | grep '^p3 ' | "$WS" delete - 2>&1)"
assert_no_dir "ws list --long works as input too" "$WS_ROOT/p3"
OUT="$(cd "$T/elsewhere" && "$WS" list | grep '^keep1$' | xargs "$WS" delete 2>&1)"
assert_no_dir "…and through xargs" "$WS_ROOT/keep1"
OUT="$(cd "$WS_ROOT/feat/repo" && printf '' | "$WS" delete - 2>&1)"; RC=$?
assert_eq "empty stdin: rc 0" "$RC" 0
assert_contains "…says nothing was deleted" "$OUT" "Nothing to delete"
assert_dir "…and never falls back to the workspace you are in" "$WS_ROOT/feat/repo"
OUT="$(cd "$T/elsewhere" && echo feat | "$WS" delete 2>&1)"; RC=$?
assert_eq "stdin is ignored without -: rc 2" "$RC" 2
assert_contains "…and the error points at the missing -" "$OUT" "did you mean: ws delete -"
assert_dir "…nothing deleted" "$WS_ROOT/feat/repo"

echo "== delete: several at once run in parallel"
cat >"$WS_HOOKS_DIR/pre-delete" <<'EOF2'
#!/usr/bin/env bash
sleep 1
[ "$WS_NAME" = par3 ] && { echo "open PRs on par3" >&2; exit 1; }
exit 0
EOF2
cat >"$WS_HOOKS_DIR/deleted" <<'EOF2'
#!/usr/bin/env bash
echo "deleted $WS_NAME" >>"$HOOK_LOG"
EOF2
chmod +x "$WS_HOOKS_DIR/pre-delete" "$WS_HOOKS_DIR/deleted"
for i in 1 2 3 4 5 6; do ws create --repo repo --no-window "par$i"; done
: >"$HOOK_LOG"
start=$SECONDS
ws_in "$WS_ROOT/par2/repo" delete par1 par2 par3 par4 par5 par6
took=$((SECONDS - start))
# Six 1s hooks: 6s+ in series. In parallel: 1s for the five others, then 1s
# for par2 (the one we stand in), plus the deletes themselves.
if [ "$took" -le 4 ]; then ok "six deletes with a 1s hook each took ${took}s, not 6s+"; else bad "not parallel: took ${took}s"; fi
assert_eq "rc is the refused one's" "$RC" 1
assert_contains "refusal summarised" "$OUT" "1 of 6 workspace(s) not deleted: par3"
for i in 1 2 4 5 6; do assert_no_dir "par$i gone" "$WS_ROOT/par$i"; done
assert_dir "par3 (refused) kept" "$WS_ROOT/par3/repo"
assert_eq "the workspace you stand in is deleted last" "$(tail -1 "$HOOK_LOG")" "deleted par2"
assert_eq "each one's output is a whole block, in the order given" \
  "$(grep -o "workspace 'par[0-9]' deleted\|Refusing to delete workspace par[0-9]" <<<"$OUT" | grep -o 'par[0-9]' | tr '\n' ' ')" "par1 par3 par4 par5 par6 par2 "
assert_eq "no worktree left registered in the main clone" "$(git -C "$WS_SRC_ROOT/repo" worktree list | grep -c '/par[12456]/')" "0"
rm -f "$WS_HOOKS_DIR/pre-delete"
ws delete par3
for i in 1 2 3; do ws create --repo repo --no-window "ser$i"; done
: >"$HOOK_LOG"
OUT="$(cd "$T/elsewhere" && WS_DELETE_JOBS=1 "$WS" delete ser1 ser2 ser3 2>&1)"; RC=$?
assert_eq "WS_DELETE_JOBS=1: rc 0" "$RC" 0
assert_eq "…one at a time, in order" "$(tr '\n' ' ' <"$HOOK_LOG")" "deleted ser1 deleted ser2 deleted ser3 "
rm -f "$WS_HOOKS_DIR/deleted"

echo "== delete: live display (forced on; normally only on a terminal)"
cat >"$WS_HOOKS_DIR/pre-delete" <<'EOF2'
#!/usr/bin/env bash
[ "$WS_NAME" = lv2 ] && { echo "open PRs on lv2" >&2; exit 1; }
exit 0
EOF2
chmod +x "$WS_HOOKS_DIR/pre-delete"
for i in 1 2 3 4; do ws create --repo repo --no-window "lv$i"; done
OUT="$(cd "$T/elsewhere" && WS_PROGRESS=1 WS_DELETE_JOBS=2 COLUMNS=100 "$WS" delete lv1 lv2 lv3 lv4 2>&1)"; RC=$?
assert_eq "rc is the refused one's" "$RC" 1
for i in 1 3 4; do
  assert_contains "lv$i ends as deleted" "$OUT" "✅ lv$i  deleted"
  assert_no_dir "…and is gone" "$WS_ROOT/lv$i"
done
assert_contains "the refused one ends as refused" "$OUT" "⛔ lv2  refused by the pre-delete hook"
assert_dir "…and is kept" "$WS_ROOT/lv2/repo"
assert_contains "a line shows what a running delete is doing" "$OUT" "lv1  starting"
assert_contains "a totals line while running" "$OUT" "/4 done"
assert_contains "a final summary" "$OUT" "3 deleted · 1 refused"
assert_contains "the refused one's full output follows, with the reason" "$OUT" "open PRs on lv2"
assert_not_contains "clean deletes don't dump their output" "$OUT" "workspace 'lv1' deleted"
assert_contains "the cursor is hidden while drawing…" "$OUT" $'\e[?25l'
assert_eq "…and always shown again at the end" "$(grep -o $'\e\[?25[lh]' <<<"$OUT" | tail -1)" $'\e[?25h'
OUT="$(cd "$T/elsewhere" && "$WS" delete lv2 nosuch1 2>&1)"
assert_not_contains "not a terminal: no live display" "$OUT" $'\e[?25l'
ws delete -f lv2
rm -f "$WS_HOOKS_DIR/pre-delete"

echo "== delete -i (checklist; keys fed from a file in place of the terminal)"
keys() { printf "$1" >"$T/keys"; }
for i in 1 2 3 4; do ws create --repo repo --no-window "ia$i"; done
ws create --repo repo --no-window ib1
keys ' j \n'       # mark the 1st, skip the 2nd, mark the 3rd, enter
OUT="$(cd "$T/elsewhere" && WS_TTY="$T/keys" "$WS" delete -i ia1 ia2 ia3 ia4 2>&1 </dev/null)"; RC=$?
assert_eq "named candidates, two marked: rc 0" "$RC" 0
assert_no_dir "marked: gone (1)" "$WS_ROOT/ia1"
assert_no_dir "marked: gone (2)" "$WS_ROOT/ia3"
assert_dir "unmarked: kept (1)" "$WS_ROOT/ia2/repo"
assert_dir "unmarked: kept (2)" "$WS_ROOT/ia4/repo"
keys 'a\n'
OUT="$(cd "$T/elsewhere" && "$WS" list | grep '^ia' | WS_TTY="$T/keys" "$WS" delete -i 2>&1)"
assert_no_dir "candidates from a pipe (no - needed), a = all (1)" "$WS_ROOT/ia2"
assert_no_dir "candidates from a pipe (no - needed), a = all (2)" "$WS_ROOT/ia4"
assert_dir "…and only the piped ones were candidates" "$WS_ROOT/ib1/repo"
keys 'aq'
OUT="$(cd "$T/elsewhere" && WS_TTY="$T/keys" "$WS" delete -i ib1 2>&1 </dev/null)"; RC=$?
assert_eq "q cancels: rc 1" "$RC" 1
assert_contains "…and says so" "$OUT" "Cancelled"
assert_dir "…nothing deleted" "$WS_ROOT/ib1/repo"
keys 'a\033'
OUT="$(cd "$T/elsewhere" && WS_TTY="$T/keys" "$WS" delete -i ib1 2>&1 </dev/null)"; RC=$?
assert_eq "esc cancels: rc 1" "$RC" 1
assert_dir "…nothing deleted" "$WS_ROOT/ib1/repo"
keys 'an\n'
OUT="$(cd "$T/elsewhere" && WS_TTY="$T/keys" "$WS" delete -i ib1 2>&1 </dev/null)"; RC=$?
assert_eq "enter with nothing marked: rc 0" "$RC" 0
assert_contains "…says nothing was deleted" "$OUT" "Nothing marked"
assert_dir "…and nothing was" "$WS_ROOT/ib1/repo"
ws create --repo repo --no-window ic1; ws create --repo repo --no-window ic2
keys '\033[B \033[A \n'    # down, mark 2nd (moves on, stays at end), up, mark 1st
OUT="$(cd "$T/elsewhere" && WS_TTY="$T/keys" "$WS" delete -i ic1 ic2 2>&1 </dev/null)"
assert_no_dir "arrow keys move (1)" "$WS_ROOT/ic1"
assert_no_dir "arrow keys move (2)" "$WS_ROOT/ic2"
ws delete -f ib1 >/dev/null 2>&1

# Many worktrees of ONE main clone removed at the same moment.
for round in 1 2 3; do
  # A fresh name each round: branches outlive their workspace, and creating
  # onto an existing one asks first.
  names=(); for i in 1 2 3 4 5 6 7 8; do names+=("st${round}x$i"); ws create --repo repo --no-window "st${round}x$i"; done
  made="$(ls "$WS_ROOT" | grep -c '^st')"
  ws delete "${names[@]}"
  left="$(ls "$WS_ROOT" | grep -c '^st')"; reg="$(git -C "$WS_SRC_ROOT/repo" worktree list | grep -c '/st[0-9]x[0-9]/')"
  assert_eq "round $round: 8 made, deleted at once, rc 0, all gone, none left registered" "$made $RC $left $reg" "8 0 0 0"
done
git -C "$WS_SRC_ROOT/repo" fsck --no-progress >/dev/null 2>&1; assert_eq "main clone still healthy" "$?" "0"

echo "== shorthands (functions from the sourced file, calling the binary)"
zws() { OUT="$(cd "$T/elsewhere" && zsh -c "source '$WSZSH' >/dev/null 2>&1; $1" 2>&1 </dev/null)"; RC=$?; }
zws "cd '$WS_SRC_ROOT/repo' && wsc --no-window short"
assert_dir "wsc = ws create" "$WS_ROOT/short/repo"
zws "cd '$WS_ROOT/short/repo' && wsa other"
assert_dir "wsa = ws add" "$WS_ROOT/short/other"
zws "wsd short"
assert_no_dir "wsd = ws delete" "$WS_ROOT/short"
zws "wsp --bogus"; assert_contains "wsp = ws purge" "$OUT" "Usage: ws purge"
zws "ws() { echo old-function; }; source '$WSZSH'; whence -w ws"
assert_not_contains "sourcing drops a stale ws function that would shadow the binary" "$OUT" "function"

echo "== compat shims"
OUT="$(cd "$WS_ROOT/feat/repo" && "$here/../bin/ws-repos.sh" list 2>&1)"
assert_contains "ws-repos.sh list = ws repos" "$OUT" "Workspace: feat"
OUT="$(cd "$WS_ROOT/feat/repo" && "$here/../bin/ws-repos.sh" 2>&1)"
assert_contains "ws-repos.sh (no args) = ws repos" "$OUT" "Workspace: feat"
OUT="$(cd "$WS_ROOT/feat/repo" && "$here/../bin/ws-repos.sh" add third 2>&1)"
assert_dir "ws-repos.sh add = ws add" "$WS_ROOT/feat/third"
OUT="$("$here/../bin/ws-snapshot.sh" status 2>&1)"; RC=$?
assert_eq "ws-snapshot.sh = ws snapshot: rc 0" "$RC" 0
assert_contains "…same output" "$OUT" "No repos opted in"
ws snapshot status; assert_contains "ws snapshot status" "$OUT" "No repos opted in"
ws snapshot --bogus; assert_eq "snapshot: unknown option rc 1" "$RC" 1

echo "== plumbing: completion candidates and tv sources"
ws __complete workspaces; assert_eq "workspaces" "$OUT" "feat"
ws __complete repos; assert_eq "repos" "$OUT" "other
repo
third"
ws_in "$WS_ROOT/feat/repo" __complete addable
assert_eq "addable: none left once all are in the workspace" "$OUT" ""
ws_in "$WS_SRC_ROOT/repo" create --no-window solo
ws_in "$WS_ROOT/solo/repo" __complete addable
assert_eq "addable: src repos not already in this workspace" "$OUT" "other
third"
ws __tv src-repos "$WS_ROOT/solo"; assert_eq "tv src-repos: full paths, minus the workspace's" "$OUT" "$WS_SRC_ROOT/other
$WS_SRC_ROOT/third"
echo "$WS_ROOT/solo" >"$WS_STATE"
ws __tv worktrees; assert_eq "tv worktrees: the picked workspace's repos" "$OUT" "$WS_ROOT/solo/repo"
rm -f "$WS_STATE"

echo "== completion"
COMP="$here/../completion.zsh"
ws completion; assert_eq "ws completion: rc 0" "$RC" 0
assert_eq "…prints the line that sources completion.zsh, by absolute path" "$OUT" "source $(cd "$here/.." && pwd -P)/completion.zsh"
ws completion zsh; assert_eq "ws completion zsh is the same" "$RC" 0
ws completion fish; assert_eq "another shell: rc 2" "$RC" 2
ws __complete commands
for c in create add delete purge list repos switch snapshot pick completion help; do
  assert_contains "the binary offers the '$c' subcommand to completion" "$OUT" "$c:"
done
# Load it the way a zshrc would, both ways, and check what got registered.
zcomp() { OUT="$(zsh -f -c "autoload -Uz compinit && compinit -u -d '$T/zcompdump'; source '$COMP'; $1" 2>&1)"; RC=$?; }
zcomp 'print -r -- "$_comps[ws] $_comps[wsc] $_comps[wsa] $_comps[wsd] $_comps[wsp]"'
assert_eq "sourcing the file after compinit registers ws and the shorthands" "$OUT" "_ws_cli _ws_cli_wsc _ws_cli_wsa _ws_cli_wsd _ws_cli_wsp"
OUT="$(zsh -f -c "autoload -Uz compinit && compinit -u -d '$T/zcompdump'; source <('$WS' completion); print -r -- \$_comps[ws]" 2>&1)"
assert_eq "source <(ws completion) does the same" "$OUT" "_ws_cli"
zcomp 'print -r -- "${#_ws_cli_commands}"; _ws_cli_load_commands; print -r -- "${(j: :)${_ws_cli_commands[@]%%:*}}"'
assert_eq "subcommands come from the binary, on first use" "$OUT" "0
create add delete purge list repos switch snapshot pick completion help"
# The candidate functions, with compadd stubbed to print what it is given.
zcomp 'compadd() { print -r -- "${(P)@[-1]}"; }; words=(ws delete); _ws_cli_workspaces'
assert_eq "workspace candidates come from the binary" "$OUT" "feat solo"
zcomp 'compadd() { print -r -- "${(P)@[-1]}"; }; words=(ws delete feat); _ws_cli_workspaces'
assert_eq "…minus the ones already on the line" "$OUT" "solo"
OUT="$(zsh -f -c "source '$COMP'" 2>&1)"
assert_contains "without compinit it says what is wrong" "$OUT" "after compinit"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]

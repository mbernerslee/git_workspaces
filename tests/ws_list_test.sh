#!/usr/bin/env bash
# Tests for the workspace listing (`ws list`).
# Run: tests/ws_list_test.sh   (exit 1 on any failure)
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WS="$here/../bin/ws"

# pwd -P: macOS $TMPDIR is a /var → /private/var symlink with a trailing slash.
T="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/ws-list-test.XXXXXX")" && pwd -P)"
trap 'rm -rf "$T"' EXIT
export WS_ROOT="$T/workspaces" WS_SRC_ROOT="$T/src" WS_HOOKS_DIR="$T/hooks" WS_STATE="$T/tv-ws"
unset WS_NAME
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
mkdir -p "$WS_ROOT" "$WS_SRC_ROOT"

pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "  ok   $1"; }
bad() { fail=$((fail + 1)); echo "  FAIL $1"; [ -n "${2:-}" ] && echo "       $2"; }
assert_eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected: [$3] got: [$2]"; fi; }

# A member repo: only its branch and dirtiness matter to the listing.
mkmember() {  # mkmember <workspace> <repo> <branch>
  git init -q -b "$3" "$WS_ROOT/$1/$2"
  ( cd "$WS_ROOT/$1/$2" && echo x >f && git add f && git commit -qm init )
}

echo "no workspaces"
OUT="$("$WS" list 2>/dev/null)"; RC=$?
assert_eq "nothing on stdout" "$OUT" ""
assert_eq "exits 0" "$RC" "0"

mkmember alpha api feat/alpha
mkmember alpha web feat/alpha
mkmember longer-name api other
mkdir -p "$WS_ROOT/empty"
echo dirty >>"$WS_ROOT/alpha/web/f"

echo "listing"
OUT="$(cd "$T" && "$WS" list 2>&1)"
assert_eq "just the names, one per line" "$OUT" "alpha
empty
longer-name"

echo "--long"
OUT="$(cd "$T" && "$WS" list --long 2>&1)"
assert_eq "name, repos, branch; columns aligned; no dirty check" "$OUT" \
"alpha        api web     feat/alpha
empty        (no repos)  -
longer-name  api         other"

echo "--dirty"
OUT="$(cd "$T" && "$WS" list --dirty 2>&1)"
assert_eq "the long form, with uncommitted repos starred" "$OUT" \
"alpha        api web*    feat/alpha
empty        (no repos)  -
longer-name  api         other"
OUT="$(cd "$T" && "$WS" list -d 2>&1 | head -1)"
assert_eq "-d is the same" "$OUT" "alpha        api web*    feat/alpha"

echo "branch is read without git, for real worktrees too"
git -C "$WS_ROOT/alpha/api" worktree add -q -b wt/branch "$WS_ROOT/wt/api" 2>/dev/null
OUT="$(cd "$T" && "$WS" list -l 2>&1 | grep '^wt ')"
assert_eq "worktree branch" "$OUT" "wt           api         wt/branch"
git -C "$WS_ROOT/wt/api" checkout -q --detach
OUT="$(cd "$T" && "$WS" list -l 2>&1 | grep '^wt ')"
assert_eq "detached HEAD shows no branch" "$OUT" "wt           api         -"
git -C "$WS_ROOT/alpha/api" worktree remove --force "$WS_ROOT/wt/api"; rm -rf "$WS_ROOT/wt"

echo "pipable"
OUT="$(cd "$WS_ROOT/alpha/api" && "$WS" list --long 2>&1 | awk '{print $1}' | tr '\n' ' ')"
assert_eq "--long: the name is the first field of every line, wherever you stand" "$OUT" "alpha empty longer-name "

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]

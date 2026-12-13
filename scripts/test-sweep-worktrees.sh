#!/usr/bin/env bash
# Isolated fake-dependency tests for scripts/sweep-worktrees.sh.
# No network, no Orca: orca is a fake outside PATH named by ISS_ORCA (the one
# Orca replacement variable) answering repo list, worktree list, worker-list,
# worker-show, worktree ps (--json --limit <n>, through the library's
# orca_worktree_ps), terminal list and terminal close from fixture files, and
# really removing git worktrees on worktree rm; claim.sh is a fake on PATH
# answering status from a fixture, and gh is a fake answering `issue view <n>
# --json state` (the Landed cleanup exit's one gh read, 票 #282). The orca on
# PATH refuses every call.

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT=$ROOT/scripts/sweep-worktrees.sh
# ~/orca/<name> is a directory link to the checkout, a junction on Windows
# (Git Bash's `ln -s` deep-copies a directory there); the platform library
# decides (票 #112).
# shellcheck source=lib-platform.sh
. "$ROOT/scripts/lib-platform.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/sweep-test.XXXXXX")
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
WORK=$(cd "$WORK" && pwd -P)
BIN=$WORK/bin
ORCA_BIN=$WORK/orca-bin
REPO=$WORK/repo
# the bare origin is named test/repo.git: the Launch state is test__repo.json,
# and the checkout fallback (~/orca/<name>) only accepts a checkout whose
# origin is that owner/name
ORIGIN=$WORK/test/repo.git
RUNS=$WORK/runs
LAUNCH=$WORK/launch-state
FIXTURE=$WORK/fixture
ORCA_LOG=$WORK/orca.log
QUERY_LOG=$WORK/orca-query.log
CLAIM_LOG=$WORK/claim.log
GUARD_LOG=$WORK/orca-guard.log
GH_LOG=$WORK/gh.log
PASSED=0
FAILED=0
RUN_EXIT=
OUT=

ok() { PASSED=$((PASSED + 1)); printf 'PASS %s\n' "$1"; }
bad() { FAILED=$((FAILED + 1)); printf 'FAIL %s: %s\n' "$1" "$2"; }

expect_exit() {
  expected=$1
  name=$2
  if [ "$RUN_EXIT" -eq "$expected" ]; then
    ok "$name"
  else
    bad "$name" "exit=$RUN_EXIT, expected=$expected"
  fi
}

expect_has() { # text name file
  if grep -Fq -- "$1" "$3" 2>/dev/null; then
    ok "$2"
  else
    bad "$2" "missing [$1]; $(tail -n 5 "$3" 2>/dev/null)"
  fi
}

expect_without() { # text name file
  if grep -Fq -- "$1" "$3" 2>/dev/null; then
    bad "$2" "unexpected [$1]"
  else
    ok "$2"
  fi
}

# The `path:` selector value the sweep hands orca: orca_path (lib-orca.sh, ADR
# 0005) converts it into the spelling a native orca.exe reads, so the fake
# orca's log carries that spelling and every rm assertion must ask for it (票
# #302 平台 CI fix r1). Off Windows this is the path unchanged.
rm_selector() { # worktree path
  printf '%s' "$(platform_native_path "$1")"
}

expect_line() { # action path name: one output line with that action for that path
  if awk -F'\t' -v a="$1" -v p="$2" '$2 == a && $3 == p { found = 1 } END { exit found ? 0 : 1 }' "$OUT" 2>/dev/null; then
    ok "$3"
  else
    bad "$3" "no [$1] line for [$2]; $(grep -F -- "$2" "$OUT" 2>/dev/null | head -n 3)"
  fi
}

expect_no_action() { # action name: no output line carries that action
  if awk -F'\t' -v a="$1" '$2 == a { found = 1 } END { exit found ? 0 : 1 }' "$OUT" 2>/dev/null; then
    bad "$2" "unexpected [$1] line: $(awk -F'\t' -v a="$1" '$2 == a' "$OUT" | head -n 2)"
  else
    ok "$2"
  fi
}

expect_dir() {
  if [ -d "$1" ]; then ok "$2"; else bad "$2" "missing directory [$1]"; fi
}

expect_no_dir() {
  if [ -d "$1" ]; then bad "$2" "unexpected directory [$1]"; else ok "$2"; fi
}

expect_before() { # first-text second-text name file: the first line of each, ordered
  local a b
  a=$(grep -nF -- "$1" "$4" 2>/dev/null | head -n1 | cut -d: -f1)
  b=$(grep -nF -- "$2" "$4" 2>/dev/null | head -n1 | cut -d: -f1)
  if [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]; then
    ok "$3"
  else
    bad "$3" "[$1]@${a:-none} not before [$2]@${b:-none}"
  fi
}

mkdir -p "$BIN" "$ORCA_BIN" "$RUNS" "$LAUNCH" "$FIXTURE" "$REPO" 2>/dev/null || exit 1

# --- the repository: a main checkout with a bare origin ------------------------

git init --quiet --initial-branch=main "$REPO"
git -C "$REPO" config user.name 'Sweep Test'
git -C "$REPO" config user.email 'sweep@example.invalid'
git -C "$REPO" config commit.gpgsign false
printf '%s\n' 'test repository' > "$REPO/README.md"
git -C "$REPO" add README.md
git -C "$REPO" commit --quiet -m 'initial commit'
mkdir -p "$WORK/test"
git init --quiet --bare --initial-branch=main "$ORIGIN"
git -C "$REPO" remote add origin "$ORIGIN"
git -C "$REPO" push --quiet origin main
git -C "$REPO" fetch --quiet origin
git -C "$REPO" remote set-head origin -a
REPO=$(cd "$REPO" && pwd -P)

# add_wt var branch [base]: a worktree of the repository on a new branch
add_wt() {
  local dir=$WORK/wt-$(printf '%s' "$2" | tr '/' '_')
  git -C "$REPO" worktree add --quiet -b "$2" "$dir" "${3:-origin/main}"
  printf -v "$1" '%s' "$(cd "$dir" && pwd -P)"
}

add_wt WT_19 spec-19
add_wt WT_20 spec-20
add_wt WT_21 spec-21
add_wt WT_22 spec-22
add_wt WT_22T3 spec-22-t3 spec-22
add_wt WT_23T4 spec-23-t4
add_wt WT_24T5 spec-24-t5
add_wt WT_25 spec-25
add_wt WT_FEAT feature-x
printf '%s\n' 'untracked' > "$WT_23T4/untracked.txt"
printf '%s\n' 'ticket work' > "$WT_24T5/ticket.txt"
git -C "$WT_24T5" add ticket.txt
git -C "$WT_24T5" commit --quiet -m 'ticket 5 work'
STALE=$WORK/wt-spec-26

# --- fakes -------------------------------------------------------------------

cat > "$BIN/claim.sh" <<'EOF'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >> "$CLAIM_LOG"
[ -f "$FIXTURE/claim-fail" ] && exit 1
spec=${2:-}
line=$(awk -F'\t' -v n="$spec" '$1 == n { line = $2 " " $3 } END { if (line) print line }' "$FIXTURE/claims.txt" 2>/dev/null)
if [ -n "$line" ]; then printf '%s\n' "$line"; else printf 'free\n'; fi
EOF

# The fake Orca. repo list answers with $FIXTURE/orca-repos.json; worktree list
# with $FIXTURE/orca-worktrees.json (or fails when orca-worktree-list-fail
# exists); worker-list walks the pages $FIXTURE/workers.json and
# workers-<cursor>.json (or fails when orca-worker-list-fail exists);
# worker-show answers with $FIXTURE/worker-show-<dispatch>.json; worktree ps
# with $FIXTURE/ps.json whatever --limit it was asked for (or fails when
# orca-ps-fail exists, and when there is no ps.json: every ps case names its
# fixture); worktree rm really removes the git worktree and its branch from
# $REPO_PATH, as Orca does.
cat > "$ORCA_BIN/orca" <<'EOF'
#!/usr/bin/env bash
set -u
case "${1:-} ${2:-}" in
  "repo list")
    printf '%s\n' "$*" >> "$QUERY_LOG"
    cat "$FIXTURE/orca-repos.json"
    exit 0
    ;;
  "worktree list")
    printf '%s\n' "$*" >> "$QUERY_LOG"
    if [ -f "$FIXTURE/orca-worktree-list-fail" ]; then
      printf '%s\n' 'orca offline' >&2
      exit 1
    fi
    cat "$FIXTURE/orca-worktrees.json"
    exit 0
    ;;
  "terminal list")
    printf '%s\n' "$*" >> "$QUERY_LOG"
    if [ -f "$FIXTURE/orca-terminal-list-fail" ]; then
      printf '%s\n' 'orca offline' >&2
      exit 1
    fi
    if [ -f "$FIXTURE/terminals.json" ]; then
      cat "$FIXTURE/terminals.json"
    else
      printf '%s\n' '{"ok":true,"result":{"terminals":[]}}'
    fi
    exit 0
    ;;
  "terminal close")
    printf '%s\n' "$*" >> "$ORCA_LOG"
    handle=
    while [ $# -gt 0 ]; do
      [ "$1" = --terminal ] && handle=${2:-}
      shift
    done
    if [ -f "$FIXTURE/orca-terminal-close-fail" ] ||
       { [ -n "$handle" ] && [ -f "$FIXTURE/orca-terminal-close-fail-$handle" ]; }; then
      printf 'fake orca: terminal close failed\n' >&2
      exit 1
    fi
    exit 0
    ;;
  "worktree ps")
    printf '%s\n' "$*" >> "$QUERY_LOG"
    if [ -f "$FIXTURE/orca-ps-fail" ]; then
      printf '%s\n' 'orca offline' >&2
      exit 1
    fi
    if [ -f "$FIXTURE/ps.json" ]; then
      cat "$FIXTURE/ps.json"
      exit 0
    fi
    printf 'fake orca: no ps.json fixture\n' >&2
    exit 1
    ;;
  "orchestration worker-list")
    printf '%s\n' "$*" >> "$QUERY_LOG"
    if [ -f "$FIXTURE/orca-worker-list-fail" ]; then
      printf '%s\n' 'orca offline' >&2
      exit 1
    fi
    cursor=
    while [ $# -gt 0 ]; do
      [ "$1" = --cursor ] && cursor=${2:-}
      shift
    done
    if [ -z "$cursor" ]; then
      cat "$FIXTURE/workers.json"
    elif [ -f "$FIXTURE/workers-$cursor.json" ]; then
      cat "$FIXTURE/workers-$cursor.json"
    else
      printf 'fake orca: no workers-%s.json fixture\n' "$cursor" >&2
      exit 1
    fi
    exit 0
    ;;
  "orchestration worker-show")
    printf '%s\n' "$*" >> "$QUERY_LOG"
    dispatch=
    while [ $# -gt 0 ]; do
      [ "$1" = --dispatch ] && dispatch=${2:-}
      shift
    done
    if [ -f "$FIXTURE/worker-show-$dispatch.json" ]; then
      cat "$FIXTURE/worker-show-$dispatch.json"
    else
      printf 'fake orca: no worker-show fixture for %s\n' "${dispatch:-<none>}" >&2
      exit 1
    fi
    exit 0
    ;;
  "worktree rm")
    printf '%s\n' "$*" >> "$ORCA_LOG"
    path=
    while [ $# -gt 0 ]; do
      [ "$1" = --worktree ] && path=${2#path:}
      shift
    done
    # A failure fixture named by the worktree's basename (orca-rm-fail-<base>)
    # fails only that removal, so a Ticket rm and the Spec rm fail apart; the
    # unqualified fixture fails every removal.
    base=${path##*/}
    if [ -f "$FIXTURE/orca-rm-fail" ] || { [ -n "$base" ] && [ -f "$FIXTURE/orca-rm-fail-$base" ]; }; then
      printf 'fake orca: worktree rm failed\n' >&2
      exit 1
    fi
    branch=
    if [ -d "$path" ]; then branch=$(git -C "$path" symbolic-ref --quiet --short HEAD 2>/dev/null || true); fi
    git -C "$REPO_PATH" worktree remove --force "$path" 2>/dev/null || true
    [ -z "$branch" ] || git -C "$REPO_PATH" branch -D "$branch" >/dev/null 2>&1 || true
    printf '%s\n' '{"ok":true,"result":{"removed":true}}'
    exit 0
    ;;
esac
printf 'fake orca: unexpected arguments: %s\n' "$*" >&2
exit 2
EOF

cat > "$BIN/orca" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$ORCA_GUARD_LOG"
printf 'test-sweep-worktrees: orca on PATH was called instead of ISS_ORCA\n' >&2
exit 99
EOF

# The fake gh: the one read the Landed cleanup exit makes -- a Spec issue's
# state, as `gh issue view <n> --repo <owner/name> --json state` answers it
# ({"state":"CLOSED"}). A missing fixture, or gh-fail-<n>, makes the call fail
# so the sweep has to keep the worktree. Every call is one line in GH_LOG.
cat > "$BIN/gh" <<'EOF'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >> "${GH_LOG:-/dev/null}"
if [ "${1:-}" = issue ] && [ "${2:-}" = view ]; then
  n=${3:-}
  if [ -f "$FIXTURE/gh-fail-$n" ]; then
    printf 'fake gh: issue read failed\n' >&2
    # gh-fail-rc picks the exit code (gh answers 1, 4 or 127 in the field);
    # without it, the plain 1.
    rc=1
    [ -f "$FIXTURE/gh-fail-rc" ] && rc=$(cat "$FIXTURE/gh-fail-rc")
    exit "$rc"
  fi
  if [ -f "$FIXTURE/issue-$n.state" ]; then
    printf '{"state":"%s"}\n' "$(cat "$FIXTURE/issue-$n.state")"
    exit 0
  fi
  printf 'fake gh: no issue-%s.state fixture\n' "$n" >&2
  exit 1
fi
printf 'fake gh: unexpected arguments: %s\n' "$*" >&2
exit 1
EOF
chmod +x "$BIN/claim.sh" "$BIN/orca" "$BIN/gh" "$ORCA_BIN/orca"

# --- fixtures ----------------------------------------------------------------
# worktrees: the Orca list of this repository: the orphan Ticket (its parent
# gone: parentWorktreeId null), a Spec worktree with a parent, and a Spec
# worktree whose directory no longer exists (a left-over registration).
# workers: one page; a live worker in spec-21, one Orca cannot vouch for in
# spec-25; claims: spec-19 is held by a live session; runs: spec-20 parked.
write_orca_worktrees() {
  node -e '
    const fs = require("fs");
    const [file, main, orphan, spec22, stale, staleEntry] = process.argv.slice(1);
    // every entry sits on this machine, the host Orca names "local" (the ps
    // fixture covers the same host)
    const entry = (path, branch, extra) => Object.assign(
      {id: "repo-1::" + path, repoId: "repo-1", hostId: "local", identity: {executionHostId: "local"},
       path, branch, isMainWorktree: false, parentWorktreeId: "wt_main", childWorktreeIds: []}, extra);
    const worktrees = [
      entry(main, "refs/heads/main", {isMainWorktree: true, parentWorktreeId: null}),
      entry(orphan, "refs/heads/spec-22-t3", {parentWorktreeId: null}),
      entry(spec22, "refs/heads/spec-22", {})];
    if (staleEntry) worktrees.push(entry(stale, "refs/heads/spec-26", {parentWorktreeId: null}));
    fs.writeFileSync(file, JSON.stringify({ok: true, result: {worktrees, hostScope: {hostIds: ["local"], omittedHostIds: []}}}));
  ' "$FIXTURE/orca-worktrees.json" "$(platform_native_path "$REPO")" \
    "$(platform_native_path "$WT_22T3")" "$(platform_native_path "$WT_22")" \
    "$(platform_native_path "$STALE")" "${1:-1}"
}

write_workers() {
  # Workspace paths go to node in the native spelling the real orca.exe prints
  # (票 #291): node's fs (lib-fs realPath) reads them there, while an MSYS
  # spelling would resolve against the current drive and never join with git's
  # own native rows.
  node -e '
    const fs = require("fs");
    const [file, live, unsure, scope] = process.argv.slice(1);
    fs.writeFileSync(file, JSON.stringify({ok: true, result: {scope: {source: scope || "all"}, nextCursor: null, workers: [
      {dispatchId: "ctx_live", taskId: "task_live", state: "running", liveness: "live", terminal: "term_live",
       terminalState: "active", workspace: "repo-1::" + live},
      {dispatchId: "ctx_unsure", taskId: "task_unsure", state: "ready", liveness: "unverifiable", terminal: "term_unsure",
       terminalState: "retained", workspace: "repo-1::" + unsure}]}}));
  ' "$1" "$(platform_native_path "$2")" "$(platform_native_path "$3")" "${4:-}"
}

write_worker_show() { # dispatch liveness
  node -e '
    const fs = require("fs");
    const [file, dispatch, liveness] = process.argv.slice(1);
    fs.writeFileSync(file, JSON.stringify({ok: true, result: {dispatchId: dispatch, state: liveness === "live" ? "running" : "ready",
      stage: liveness === "live" ? "working" : "ready", liveness, terminal: "term_" + dispatch, terminalState: "retained"}}));
  ' "$@"
}

# The answer of `orca worktree ps --json`, in the shape Orca 1.4.274 gives
# (verified against the real command): a worktrees list where each row carries
# path, hostId, liveTerminalCount, hasAttachedPty and its agents' state (JSON
# "done" is the idle agent at its prompt; the human-readable output prints it
# "idle"), a hostScope naming the hosts the page covered, and truncated. Orca
# keeps a done row after the terminal closed (liveTerminalCount 0,
# hasAttachedPty false, agent address null).
# write_ps [covered hosts] <path>|<states>[|<live>:<pty>]...
#   lists one worktree per argument on host local with one claude agent per
#   state (comma-separated; none = no agent open). The third field sets the
#   worktree's liveTerminalCount and hasAttachedPty ("1:true": a live terminal;
#   "0:false": the terminal closed, and the agents get no address, as Orca
#   gives them); left out, the row has neither field.
write_ps() {
  node -e '
    const fs = require("fs");
    const [file, hosts, ...rows] = process.argv.slice(1);
    const worktrees = rows.map((row) => {
      const [path, states, live] = row.split("|");
      const [count, pty] = (live || "").split(":");
      const closed = live && Number(count) === 0;
      const agents = (states || "").split(",").filter(Boolean).map((state, i) => ({
        state, agentType: "claude", hasLivePty: closed ? null : true,
        address: state === "exited" || closed ? null : "term_ps" + i + "_" + path.length}));
      const liveness = live ? {liveTerminalCount: Number(count), hasAttachedPty: pty === "true"} : {};
      return Object.assign({worktreeId: "repo-1::" + path, repoId: "repo-1", hostId: "local", path, branch: "refs/heads/spec-x", agents}, liveness);
    });
    const hostIds = hosts ? hosts.split(",") : [];
    fs.writeFileSync(file, JSON.stringify({ok: true, id: "ps-1", result: {
      worktrees, hostScope: {hostIds, omittedHostIds: []}, totalCount: worktrees.length, truncated: false}}));
  ' "$@"
}

# `orca terminal list --json`: one terminal per argument, written as
#   write_terminals <file> <handle>|<worktreePath>|<agentIdentity or empty>[|<flags>]...
# A terminal with no agentIdentity is a plain shell. One with an agentIdentity
# is a live agent's unless the fourth field says otherwise: `orphaned` (its
# worktree is gone) or `disconnected` -- the real fields Orca reports (checked
# against `orca terminal list --json` on a real machine), read through the
# shared isLiveAgentTerminal predicate. A live agent's terminal keeps the Spec;
# every other terminal is idle and is closed.
write_terminals() {
  # worktreePath (the second |-separated field) goes to node in the native
  # spelling the real orca.exe prints (票 #291); terminal_index realPaths it
  # and hands the row back to the shell in the MSYS spelling.
  local native_rows=() row head tail
  for row in "$@"; do
    head=${row%%|*}
    tail=${row#*|}
    case "$tail" in
      *\|*) native_rows+=("$head|$(platform_native_path "${tail%%|*}")|${tail#*|}") ;;
      *) native_rows+=("$head|$(platform_native_path "$tail")") ;;
    esac
  done
  node -e '
    const fs = require("fs");
    const [file, ...rows] = process.argv.slice(1);
    const terminals = rows.map((row) => {
      const [handle, path, agent, flags] = row.split("|");
      const terminal = {handle, tabId: "tab-" + handle, leafId: "leaf-" + handle,
        worktreePath: path, title: handle, connected: flags !== "disconnected",
        orphaned: flags === "orphaned"};
      if (agent) terminal.agentIdentity = agent;
      return terminal;
    });
    fs.writeFileSync(file, JSON.stringify({ok: true, result: {terminals}}));
  ' "$1" "${native_rows[@]+"${native_rows[@]}"}"
}

# A worker-list scoped to the calling terminal's Run (scope.source bound): the
# case GitHub #100 is about, where ps is the witness once it answers.
bound_fixture() {
  new_fixture
  write_workers "$FIXTURE/workers.json" "$WT_21" "$WT_25" bound
}

new_fixture() {
  rm -rf "$FIXTURE"
  # the worktrees a real run removed, back where they were (same paths: the
  # Orca fixtures name them; spec-25 goes too once the ps path judges it
  # abandoned instead of unverifiable)
  [ -d "$WT_22" ] || git -C "$REPO" worktree add --quiet -b spec-22 "$WT_22" origin/main
  [ -d "$WT_22T3" ] || git -C "$REPO" worktree add --quiet -b spec-22-t3 "$WT_22T3" spec-22
  [ -d "$WT_25" ] || git -C "$REPO" worktree add --quiet -b spec-25 "$WT_25" origin/main
  mkdir -p "$FIXTURE"
  : > "$ORCA_LOG"
  : > "$QUERY_LOG"
  : > "$CLAIM_LOG"
  : > "$GH_LOG"
  rm -rf "$RUNS" "$LAUNCH"
  mkdir -p "$RUNS/repo-20-20260101-0000" "$LAUNCH"
  printf '{"phase":"parked","updated":"2026-11-28T00:00:00+0800"}\n' > "$RUNS/repo-20-20260101-0000/run.json"
  printf '%s\n' '{"workers": 4, "specs": 2, "apart": [], "auto_land": true, "updated": "2026-11-28T00:00:00Z"}' > "$LAUNCH/test__repo.json"
  # The registered path carries the native spelling the real orca.exe prints
  # (票 #291); the sweep's existence judgment reads both spellings either way.
  printf '%s\n' '{"ok": true, "result": {"repos": [{"id": "repo-1", "path": "'"$(platform_native_path "$REPO")"'", "gitRemoteIdentity": {"canonicalKey": "github.com/test/repo"}}]}}' > "$FIXTURE/orca-repos.json"
  write_orca_worktrees
  write_workers "$FIXTURE/workers.json" "$WT_21" "$WT_25"
  write_worker_show "$FIXTURE/worker-show-ctx_live.json" ctx_live live
  write_worker_show "$FIXTURE/worker-show-ctx_unsure.json" ctx_unsure unverifiable
  printf '19\tactive\t{"spec":19}\n' > "$FIXTURE/claims.txt"
}

run_sweep() { # OUT [arguments]: runs in $PWD, or in RUN_CWD when set
  OUT=$1
  shift
  (
    cd "${RUN_CWD:-$PWD}" || exit 1
    env HOME="$WORK/home" FIXTURE="$FIXTURE" FIXTURE_DIR="$FIXTURE" ORCA_LOG="$ORCA_LOG" QUERY_LOG="$QUERY_LOG" \
        CLAIM_LOG="$CLAIM_LOG" ORCA_GUARD_LOG="$GUARD_LOG" GH_LOG="$GH_LOG" REPO_PATH="$REPO" \
        SWEEP_CLAIM="$BIN/claim.sh" SWEEP_LAUNCH_STATE_DIR="$LAUNCH" SWEEP_RUNS_DIR="$RUNS" SWEEP_GH="$BIN/gh" \
        ISS_ORCA="$ORCA_BIN/orca" PATH="$BIN:$PATH" \
        bash "$SCRIPT" "$@" > "$OUT" 2> "$OUT.err"
  )
  RUN_EXIT=$?
}

# --- the Landed cleanup exit (规格 #281 票 #282) --------------------------------
# A Spec worktree left behind by a landing: its issue is closed, its branch is
# an ancestor of origin/main, its tree is clean, no agent runs in it, and the
# claim reads interrupted (the branch is still there, its pid is gone). Only
# then does the sweep remove it, Ticket worktrees first. Every case below
# overrides exactly one condition to prove that a single failure keeps the
# whole Spec.

# Put a worktree on its branch back at origin/main and clear untracked files;
# recreate it (worktree and, if needed, branch) when a prior case removed it.
landed_worktree() { # var branch
  local dir=$WORK/wt-$2
  if [ ! -d "$dir" ]; then
    if git -C "$REPO" show-ref --verify --quiet "refs/heads/$2"; then
      git -C "$REPO" worktree add --quiet "$dir" "$2"
    else
      git -C "$REPO" worktree add --quiet -b "$2" "$dir" origin/main
    fi
  else
    git -C "$dir" reset --hard --quiet origin/main
    git -C "$dir" clean -fdq
  fi
  printf -v "$1" '%s' "$(cd "$dir" && pwd -P)"
}

landed_fixture() {
  new_fixture
  landed_worktree WT_27 spec-27
  landed_worktree WT_27T1 spec-27-t1
  # A remote integration branch: the sweep removes the local one, never the
  # remote (its whole "remote branch is never deleted" contract).
  git -C "$WT_27" push --quiet origin spec-27
  printf '27\tinterrupted\t{"spec":27}\n' >> "$FIXTURE/claims.txt"
  printf 'CLOSED\n' > "$FIXTURE/issue-27.state"
  mkdir -p "$RUNS/repo-27-20260101-0000"
  printf '{"phase":"active"}\n' > "$RUNS/repo-27-20260101-0000/run.json"
  write_terminals "$FIXTURE/terminals.json"
}

# A live worker in a worktree, asked of worker-show like the fixtures above.
add_live_worker() { # worktree
  node -e '
    const fs = require("fs");
    const [file, path] = process.argv.slice(1);
    const value = JSON.parse(fs.readFileSync(file, "utf8"));
    value.result.workers.push({dispatchId: "ctx_landed_live", taskId: "task_landed", state: "running",
      liveness: "live", terminal: "term_landed", terminalState: "active", workspace: "repo-1::" + path});
    fs.writeFileSync(file, JSON.stringify(value));
  ' "$FIXTURE/workers.json" "$1"
  write_worker_show "$FIXTURE/worker-show-ctx_landed_live.json" ctx_landed_live live
}

# A worker Orca cannot vouch for in a worktree (liveness unverifiable): the
# witness keeps the worktree, and the reason must say unverifiable, not live.
add_unverifiable_worker() { # worktree
  node -e '
    const fs = require("fs");
    const [file, path] = process.argv.slice(1);
    const value = JSON.parse(fs.readFileSync(file, "utf8"));
    value.result.workers.push({dispatchId: "ctx_landed_unsure", taskId: "task_landed", state: "ready",
      liveness: "unverifiable", terminal: "term_landed", terminalState: "retained", workspace: "repo-1::" + path});
    fs.writeFileSync(file, JSON.stringify(value));
  ' "$FIXTURE/workers.json" "$1"
  write_worker_show "$FIXTURE/worker-show-ctx_landed_unsure.json" ctx_landed_unsure unverifiable
}

# A settled external-terminal worker (票 #289): Orca keeps its accounting row
# after worker-release + terminal close -- state 终态, stage settled,
# liveness unverifiable, terminalState retained, and the handle it names. The
# terminal argument is separate from the dispatch so a case can prove the
# verdict looks the handle up in the whole terminal list, not only in the
# worker's own worktree. The stage argument exists for the one case that must
# stay unverifiable.
add_settled_retained_worker() { # worktree [dispatch] [terminal] [stage]
  local path=$1 dispatch=${2:-ctx_landed_retained} terminal=${3:-term_landed_retained} stage=${4:-settled}
  node -e '
    const fs = require("fs");
    const [file, path, dispatch, terminal] = process.argv.slice(1);
    const value = JSON.parse(fs.readFileSync(file, "utf8"));
    value.result.workers.push({dispatchId: dispatch, taskId: "task_landed", state: "succeeded",
      liveness: "unverifiable", terminal, terminalState: "retained", workspace: "repo-1::" + path});
    fs.writeFileSync(file, JSON.stringify(value));
  ' "$FIXTURE/workers.json" "$path" "$dispatch" "$terminal"
  node -e '
    const fs = require("fs");
    const [file, dispatch, terminal, stage] = process.argv.slice(1);
    fs.writeFileSync(file, JSON.stringify({ok: true, result: {dispatchId: dispatch, state: "succeeded",
      stage, liveness: "unverifiable", terminal, terminalState: "retained"}}));
  ' "$FIXTURE/worker-show-$dispatch.json" "$dispatch" "$terminal" "$stage"
}

# --- usage --------------------------------------------------------------------
new_fixture
run_sweep "$WORK/bogus.out" --bogus
expect_exit 64 "unknown argument exits 64"
run_sweep "$WORK/help.out" --help
expect_exit 0 "--help exits 0"
expect_has 'usage:' "--help prints usage" "$WORK/help.out"

# --- --dry-run lists and removes nothing --------------------------------------
new_fixture
run_sweep "$WORK/dry.out" --dry-run
expect_exit 0 "--dry-run exits 0"
expect_line would-remove "$WT_22" "--dry-run would remove an abandoned Spec worktree"
expect_line would-remove "$WT_22T3" "--dry-run would remove an orphan Ticket worktree"
expect_line would-remove "$STALE" "--dry-run would remove a registration whose directory is gone"
expect_has "parentWorktreeId" "--dry-run marks the orphan as one" "$OUT"
expect_line keep "$REPO" "the main worktree is never removed"
expect_line keep "$WT_19" "a claimed Spec worktree is kept"
expect_has '认领' "the claimed one says why" "$OUT"
expect_line keep "$WT_20" "a parked Spec worktree is kept"
expect_has '停车' "the parked one says why" "$OUT"
expect_line keep "$WT_21" "a Spec worktree with a live worker is kept"
expect_has 'ctx_live' "the live worker names its dispatch" "$OUT"
expect_line keep "$WT_23T4" "a Ticket worktree with uncommitted changes is kept"
expect_line keep "$WT_24T5" "a Ticket worktree with unmerged work is kept"
expect_line skip "$WT_FEAT" "a worktree on another branch is skipped"
expect_has 'summary' "--dry-run prints a summary" "$OUT"
expect_without 'worktree rm' "--dry-run removes nothing" "$ORCA_LOG"
expect_dir "$WT_22" "--dry-run keeps the abandoned Spec worktree"
expect_dir "$WT_22T3" "--dry-run keeps the orphan Ticket worktree"
if [ -s "$GUARD_LOG" ]; then
  bad "--dry-run never calls the orca on PATH" "$(cat "$GUARD_LOG")"
else
  ok "--dry-run never calls the orca on PATH"
fi

# --- a real run removes exactly what --dry-run listed -------------------------
new_fixture
run_sweep "$WORK/real.out"
expect_exit 0 "a real run exits 0"
expect_line removed "$WT_22" "the abandoned Spec worktree is removed"
expect_line removed "$WT_22T3" "the orphan Ticket worktree is removed"
expect_line removed "$STALE" "the registration whose directory is gone is removed"
expect_has "worktree rm --worktree path:$(rm_selector "$WT_22") --force --delete-branch" "removal goes through orca with the branch" "$ORCA_LOG"
expect_has "worktree rm --worktree path:$(rm_selector "$WT_22T3") --force --delete-branch" "the Ticket worktree too" "$ORCA_LOG"
expect_has "worktree rm --worktree path:$(rm_selector "$STALE") --force --delete-branch" "the stale registration too" "$ORCA_LOG"
if [ "$(grep -Fc 'worktree rm' "$ORCA_LOG")" -eq 3 ]; then
  ok "nothing else is removed"
else
  bad "nothing else is removed" "$(grep -F 'worktree rm' "$ORCA_LOG")"
fi
expect_no_dir "$WT_22" "the abandoned Spec worktree is gone"
expect_no_dir "$WT_22T3" "the orphan Ticket worktree is gone"
if git -C "$REPO" show-ref --verify --quiet refs/heads/spec-22; then
  bad "the removed Spec branch is gone" "branch spec-22 still exists"
else
  ok "the removed Spec branch is gone"
fi
if git -C "$REPO" show-ref --verify --quiet refs/heads/spec-22-t3; then
  bad "the removed Ticket branch is gone" "branch spec-22-t3 still exists"
else
  ok "the removed Ticket branch is gone"
fi
expect_dir "$REPO" "the main worktree still exists"
expect_dir "$WT_19" "the claimed Spec worktree still exists"
expect_dir "$WT_20" "the parked Spec worktree still exists"
expect_dir "$WT_21" "the Spec worktree with the live worker still exists"
expect_dir "$WT_23T4" "the dirty Ticket worktree still exists"
expect_dir "$WT_24T5" "the unmerged Ticket worktree still exists"
expect_dir "$WT_FEAT" "the worktree on another branch still exists"
expect_line keep "$WT_25" "a worktree whose worker Orca cannot vouch for is kept"
expect_has 'ctx_unsure' "the unverifiable worker names its dispatch" "$OUT"
if [ -s "$GUARD_LOG" ]; then
  bad "the orca on PATH is never called" "$(cat "$GUARD_LOG")"
else
  ok "the orca on PATH is never called"
fi

# Every worker of a worktree exited (two dispatches, as a re-brief leaves
# them): that is "no live worker", and the worktree is judged like one with
# none (a regression: the exited verdict once came back padded and was read as
# unverifiable).
new_fixture
node -e '
  const fs = require("fs");
  const [file, live, unsure, gone] = process.argv.slice(1);
  const base = JSON.parse(fs.readFileSync(file, "utf8"));
  base.result.workers.push(
    {dispatchId: "ctx_gone1", state: "failed", liveness: "exited", terminal: "term_gone1", terminalState: "released", workspace: "repo-1::" + gone},
    {dispatchId: "ctx_gone2", state: "succeeded", liveness: "exited", terminal: "term_gone2", terminalState: "released", workspace: "repo-1::" + gone});
  fs.writeFileSync(file, JSON.stringify(base));
' "$FIXTURE/workers.json" "$WT_21" "$WT_25" "$WT_22"
write_worker_show "$FIXTURE/worker-show-ctx_gone1.json" ctx_gone1 exited
write_worker_show "$FIXTURE/worker-show-ctx_gone2.json" ctx_gone2 exited
run_sweep "$WORK/all-exited.out" --dry-run
expect_exit 0 "a worktree whose workers all exited exits 0"
expect_line would-remove "$WT_22" "a worktree whose workers all exited is abandoned"
expect_has 'orchestration worker-show --dispatch ctx_gone1 --json' "each exited worker is asked of worker-show" "$QUERY_LOG"
expect_has 'orchestration worker-show --dispatch ctx_gone2 --json' "the other exited worker too" "$QUERY_LOG"
expect_has '无法确认' "the unverifiable one is still kept" "$OUT"
expect_without "无法确认 worker 状态（exited" "an exited verdict is never read as unverifiable" "$OUT"

# --- scope=bound + ps 失败 → 保守 keep，exit 1 ---------------------------------
# worker-list scoped to the calling terminal's Run says nothing about the other
# Runs, and "no live worker" is a claim about every worker: without a second
# witness nothing is removed and the exit code says the round could not judge.
# The bound list alone used to keep everything (the blind spot GitHub #100 is
# about); now it has a second witness, and only when ps cannot answer either
# does the round fall back to that. Here the fake has no ps.json, so ps fails
# too; the next case fails it with Orca's own error.
bound_fixture
run_sweep "$WORK/bound.out" --dry-run

expect_exit 1 "bound + ps 失败 → 保守 keep，exit 1"
expect_line keep "$WT_22" "bound + ps failing keeps the abandoned worktree"
expect_has '无法确认' "bound + ps failing says it could not confirm" "$OUT"
expect_has 'scope.source=bound' "the reason names the scoped list" "$OUT"
expect_has 'orca worktree ps 失败' "the reason names the ps that failed" "$OUT"
expect_has 'worktree ps --json --limit 1000' "ps is asked as JSON with a row cap no machine reaches" "$QUERY_LOG"
expect_without 'worktree rm' "bound + ps failing removes nothing" "$ORCA_LOG"
expect_dir "$WT_22" "bound + ps failing leaves the worktree"

bound_fixture
write_ps "$FIXTURE/ps.json" local
touch "$FIXTURE/orca-ps-fail"
run_sweep "$WORK/bound-ps-fail.out" --dry-run
expect_exit 1 "a scoped list with a failing ps exits 1"
expect_line keep "$WT_22" "a failing ps keeps the abandoned worktree"
expect_has 'orca worktree ps 失败：orca offline' "a failing ps names Orca's error" "$OUT"
expect_line keep "$WT_25" "a failing ps keeps the worktree worker-list could not vouch for"
expect_has '无法确认' "a failing ps keeps it as unverifiable, not as live" "$OUT"
expect_without 'worktree rm' "a failing ps removes nothing" "$ORCA_LOG"

# --- scope=bound: orca worktree ps is the second witness (GitHub #100) --------
# worker-list covers only the Run bound to the calling terminal, so from an
# interactive session it says nothing about the workers of a Spec's own Run;
# `orca worktree ps` is bound to no Run and lists every worktree with its open
# agents. A candidate ps lists with a live agent is kept; one ps does not list
# is judged on the remaining conditions like a worktree worker-list listed
# nobody for; ps showing nothing for a worktree worker-list had an
# unverifiable worker for (spec-25) is evidence too -- the ps is complete.
bound_fixture
write_ps "$FIXTURE/ps.json" local "$REPO|" "$WT_21|working" "$WT_19|working"
run_sweep "$WORK/bound-ps.out" --dry-run

expect_exit 0 "a scoped list with a ps that answers exits 0"
expect_has 'worktree ps --json' "the scoped list asks ps, as JSON" "$QUERY_LOG"
expect_without 'worker-show' "the ps path does not ask worker-show" "$QUERY_LOG"
expect_line keep "$WT_21" "a worktree ps shows working is kept"
expect_has "有活跃 worker（orca worktree ps）：claude working (term_ps0_" "the kept one says it is ps's evidence and names the agent" "$OUT"
expect_line keep "$WT_19" "a claimed worktree ps shows working is kept all the same"
expect_line would-remove "$WT_22" "a clean merged worktree ps does not list would be removed"
expect_line would-remove "$WT_22T3" "an orphan ticket worktree ps does not list would be removed"
expect_line would-remove "$STALE" "a registration ps does not list would be removed"
expect_line would-remove "$WT_25" "a worktree ps does not list is not held by worker-list's unverifiable worker"
expect_line keep "$WT_20" "a parked worktree is kept on the ps path too"
expect_line keep "$WT_23T4" "a dirty ticket worktree is kept on the ps path too"
expect_line keep "$WT_24T5" "an unmerged ticket worktree is kept on the ps path too"
expect_line keep "$REPO" "the main worktree is kept on the ps path too"
expect_has 'summary' "the ps path prints a summary" "$OUT"
expect_without '无法确认' "nothing is unverifiable once ps answered" "$OUT"
expect_without 'worktree rm' "--dry-run on the ps path removes nothing" "$ORCA_LOG"
expect_dir "$WT_22" "--dry-run on the ps path leaves the worktree"
if [ "$(awk -F'\t' '$2 == "would-remove"' "$OUT" | wc -l | tr -d ' ')" -eq 4 ]; then
  ok "the ps path would remove exactly the four abandoned ones"
else
  bad "the ps path would remove exactly the four abandoned ones" "$(awk -F'\t' '$2 == "would-remove"' "$OUT")"
fi

# --- scope=bound + ps 正常 + 无活跃 worker → 进 would-remove --------------------
# The acceptance box of #100: from an interactive session the bound list alone
# kept every worktree; with ps answering and listing no live agent, each
# candidate goes through to the remaining conditions and the abandoned ones
# are removed. The bound list's own live worker (spec-21) is not asked of
# worker-show: once ps answers, it is the witness and the list is not.
bound_fixture
write_ps "$FIXTURE/ps.json" local "$REPO|"
run_sweep "$WORK/bound-ps-quiet.out" --dry-run

expect_exit 0 "bound + ps 正常 + 无活跃 worker exits 0"
expect_line would-remove "$WT_22" "bound + no live agent: the abandoned Spec worktree would be removed"
expect_line would-remove "$WT_22T3" "bound + no live agent: the orphan Ticket worktree would be removed"
expect_line would-remove "$STALE" "bound + no live agent: the registration would be removed"
expect_line would-remove "$WT_21" "bound + no live agent: the bound list's live worker does not keep its worktree"
expect_line would-remove "$WT_25" "bound + no live agent: the unverifiable worker does not keep its worktree"
expect_line keep "$WT_19" "bound + no live agent: the claimed worktree is still kept"
expect_line keep "$WT_20" "bound + no live agent: the parked worktree is still kept"
expect_line keep "$WT_23T4" "bound + no live agent: the dirty ticket worktree is still kept"
expect_line keep "$WT_24T5" "bound + no live agent: the unmerged ticket worktree is still kept"
expect_without 'worker-show' "bound + no live agent: worker-show is never asked" "$QUERY_LOG"
expect_without '无法确认' "bound + no live agent: nothing is unverifiable" "$OUT"
expect_without 'worktree rm' "bound + no live agent: --dry-run removes nothing" "$ORCA_LOG"
if [ "$(awk -F'\t' '$2 == "would-remove"' "$OUT" | wc -l | tr -d ' ')" -eq 5 ]; then
  ok "bound + no live agent would remove exactly the five abandoned ones"
else
  bad "bound + no live agent would remove exactly the five abandoned ones" "$(awk -F'\t' '$2 == "would-remove"' "$OUT")"
fi

# --- which done agents are live (GitHub #100 review, P6) -----------------------
# idle counts as in while its worktree has a live terminal (an agent at its
# prompt is a live session: JSON "done", liveTerminalCount 1, hasAttachedPty
# true); exited does not (that is the one state the brief lets through).
bound_fixture
write_ps "$FIXTURE/ps.json" local "$WT_22|done|1:true" "$WT_22T3|exited,done|2:true" "$STALE|exited"
run_sweep "$WORK/bound-ps-idle.out" --dry-run
expect_exit 0 "a ps with idle and exited agents exits 0"
expect_line keep "$WT_22" "a worktree whose only agent is idle (done) with a live terminal is kept"
expect_has "有活跃 worker（orca worktree ps）：claude done (term_ps0_" "the idle agent is named with its state" "$OUT"
expect_line keep "$WT_22T3" "an exited agent next to an idle one still keeps the worktree"
expect_line would-remove "$STALE" "a worktree whose only agent exited is judged on the rest"

# A done row whose worktree has no live terminal any more is not a live worker:
# Orca 1.4.274 keeps the row after the terminal closed (liveTerminalCount 0,
# hasAttachedPty false, agent address null), and that agent is gone. The
# worktree is judged on the rest like one ps listed nobody for.
bound_fixture
write_ps "$FIXTURE/ps.json" local "$WT_22|done|0:false" "$WT_22T3|exited,done|0:false" "$WT_19|done|0:false"
run_sweep "$WORK/bound-ps-done-closed.out" --dry-run
expect_exit 0 "a ps with done agents whose terminals closed exits 0"
expect_line would-remove "$WT_22" "a worktree whose only agent is done with its terminal closed would be removed"
expect_line would-remove "$WT_22T3" "an exited agent next to a closed done one does not keep the worktree"
expect_line keep "$WT_19" "a claimed worktree is kept regardless of its closed done agent"
expect_has '有认领（claim.sh status #19：active）' "and it is the claim that keeps it" "$OUT"
expect_without '有活跃 worker' "no done agent of a closed terminal is named as live" "$OUT"

# A done row whose worktree does not say whether it has a live terminal (either
# field missing) is read as live -- the conservative side; the real command
# gives both fields today. Next to it, a done agent on a row that does say the
# terminal closed is judged on the rest.
bound_fixture
write_ps "$FIXTURE/ps.json" local "$WT_22|done" "$WT_22T3|done|0:false"
run_sweep "$WORK/bound-ps-done-unknown.out" --dry-run
expect_exit 0 "a ps with a done agent on a row without the terminal fields exits 0"
expect_line keep "$WT_22" "a done agent on a row without liveTerminalCount is kept as live"
expect_has "有活跃 worker（orca worktree ps）：claude done (term_ps0_" "the done agent is named with its state" "$OUT"
expect_line would-remove "$WT_22T3" "a done agent on a row that says the terminal closed is judged on the rest"

# --- which exited agents are live (GitHub #100 r3 review) ----------------------
# The terminal check comes before the agent's state, for every state: an agent
# whose process exited while its worktree still has a live terminal (a human's
# shell left open: liveTerminalCount 1, hasAttachedPty true) is not a gone
# worker, and the worktree is kept -- the r2 predicate tested "exited" first
# and let this candidate through to would-remove and rm --force. Either field
# alone says the terminal is live (0:true: no counted terminal, a pty
# attached); an exited agent on a worktree that says its terminal closed is
# judged on the rest, as before.
bound_fixture
write_ps "$FIXTURE/ps.json" local "$WT_22|exited|1:true" "$WT_22T3|exited|0:true" "$STALE|exited|0:false"
run_sweep "$WORK/bound-ps-exited-live.out" --dry-run
expect_exit 0 "a ps with exited agents on live terminals exits 0"
expect_line keep "$WT_22" "an exited agent whose worktree has a live terminal keeps it"
expect_has "有活跃 worker（orca worktree ps）：claude exited" "the kept one names the exited state, not a live one" "$OUT"
expect_line keep "$WT_22T3" "hasAttachedPty true with no counted terminal keeps it too"
expect_line would-remove "$STALE" "an exited agent on a worktree whose terminal closed is judged on the rest"
expect_without 'worktree rm' "--dry-run with an exited agent on a live terminal removes nothing" "$ORCA_LOG"

# The same in a real run: the worktree with the human's shell is never handed
# to `orca worktree rm --force`; the abandoned ones around it go as usual
# (spec-21 is listed as working so that it stays for the cases after, which
# new_fixture does not bring back).
bound_fixture
write_ps "$FIXTURE/ps.json" local "$WT_22|exited|1:true" "$WT_21|working"
run_sweep "$WORK/bound-ps-exited-live-real.out"
expect_exit 0 "a real run with an exited agent on a live terminal exits 0"
expect_line keep "$WT_22" "the real run keeps the worktree of the exited agent"
expect_dir "$WT_22" "the worktree with the human's shell is still there"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_22") " "the real run never asks Orca to remove it" "$ORCA_LOG"
expect_line removed "$WT_22T3" "the orphan Ticket worktree around it is removed as usual"

# a real run on the ps path removes what the dry-run listed, nothing else
bound_fixture
write_ps "$FIXTURE/ps.json" local "$WT_21|working" "$WT_19|working"
run_sweep "$WORK/bound-ps-real.out"
expect_exit 0 "a real run on the ps path exits 0"
expect_line removed "$WT_22" "the ps path removes the abandoned Spec worktree"
expect_line removed "$WT_22T3" "the ps path removes the orphan Ticket worktree"
expect_line removed "$STALE" "the ps path removes the stale registration"
expect_has "worktree rm --worktree path:$(rm_selector "$WT_22") --force --delete-branch" "the ps path removes through orca with the branch" "$ORCA_LOG"
if [ "$(grep -Fc 'worktree rm' "$ORCA_LOG")" -eq 4 ]; then
  ok "the ps path removes nothing else"
else
  bad "the ps path removes nothing else" "$(grep -F 'worktree rm' "$ORCA_LOG")"
fi
expect_no_dir "$WT_22" "the ps path removed the abandoned Spec worktree"
expect_dir "$WT_21" "the ps path left the working worktree alone"
expect_line removed "$WT_25" "the ps path removed the worktree only worker-list doubted"
expect_no_dir "$WT_25" "the ps path removed the worktree only worker-list doubted (dir)"

# ps output that cannot be read as ps JSON, or a page cut short at its row
# limit, is no evidence: nothing is removed and the round says so.
bound_fixture
printf '%s\n' 'not json at all' > "$FIXTURE/ps.json"
run_sweep "$WORK/bound-ps-garbage.out" --dry-run
expect_exit 1 "a ps that is not JSON exits 1"
expect_line keep "$WT_22" "a ps that is not JSON keeps the abandoned worktree"
expect_has 'orca worktree ps 的输出无法解析' "a ps that is not JSON says so" "$OUT"
expect_without 'worktree rm' "a ps that is not JSON removes nothing" "$ORCA_LOG"

# A ps that names no host scope (hostScope absent, or without a hostIds list)
# is a schema gap of its own, not unparseable output: the whole repository is
# kept the same way, with a reason that says what is missing, and the round
# exits 1 as for an uncovered host.
bound_fixture
printf '%s\n' '{"ok": true, "result": {"worktrees": []}}' > "$FIXTURE/ps.json"
run_sweep "$WORK/bound-ps-noscope.out" --dry-run
expect_exit 1 "a ps without hostScope exits 1"
expect_has 'ps 输出缺 hostScope 字段，无法确认覆盖范围，整仓不删（worker-list 只覆盖本终端绑定的 Run（scope.source=bound））' "a ps without hostScope says so, as its own sentence with the scoped list after it" "$OUT"
expect_without '无法确认 worker 状态（worker-list 只覆盖本终端绑定的 Run（scope.source=bound）；ps 输出缺 hostScope' "a ps without hostScope is not dressed up as a ps that could not be read" "$OUT"
expect_without '输出无法解析' "a ps without hostScope is not disguised as unparseable" "$OUT"
expect_line keep "$WT_22" "a ps without hostScope keeps the abandoned worktree"
expect_line keep "$WT_25" "a ps without hostScope keeps every other candidate too"
expect_without 'worktree rm' "a ps without hostScope removes nothing" "$ORCA_LOG"

bound_fixture
printf '%s\n' '{"ok": true, "result": {"worktrees": [], "hostScope": {}}}' > "$FIXTURE/ps.json"
run_sweep "$WORK/bound-ps-nohostids.out" --dry-run
expect_exit 1 "a ps whose hostScope has no hostIds list exits 1"
expect_has 'ps 输出缺 hostScope 字段，无法确认覆盖范围，整仓不删' "a hostScope without hostIds is reported as missing" "$OUT"

# The page is asked for 1000 rows (orca_worktree_ps), so a machine has to have
# more worktrees than that for the row cap to cut it; a cut page (truncated)
# is still kept as the fallback, since a worktree missing from it proves
# nothing, and the reason says the coverage cannot be trusted.
bound_fixture
write_ps "$FIXTURE/ps.json" local "$WT_21|working"
node -e '
  const fs = require("fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  value.result.truncated = true;
  fs.writeFileSync(process.argv[1], JSON.stringify(value));
' "$FIXTURE/ps.json"
run_sweep "$WORK/bound-ps-truncated.out" --dry-run
expect_exit 1 "a ps cut short at its row limit exits 1"
expect_line keep "$WT_22" "a truncated ps keeps the worktree it did not list"
expect_has 'orca worktree ps 输出被截断（truncated），覆盖范围不可信' "a truncated ps says so" "$OUT"
expect_line keep "$WT_21" "a truncated ps still keeps the worktree it listed as working"
expect_without 'worktree rm' "a truncated ps removes nothing" "$ORCA_LOG"

# --- ps and hosts: a host the page left out is not evidence --------------------
# Each ps row carries its host and the trailing scope names the hosts the page
# covered (`orca worktree ps --help`: the scope line names every host the page
# covers plus the ones it does not, a host under "not covered" may still have
# workspaces, and a paired server or SSH target is reached only through
# --environment / --pairing-code, which the library never passes). A candidate
# on a host the page did not cover is kept, the host and the page's coverage
# are named, whether the host is read off Orca's worktree list entry (spec-22
# here) or, for a git worktree Orca never registered, off the repository's
# checkout (spec-25); a host that cannot be named at all is kept the same
# way. A single-host machine (hostIds covers local) is not affected: see the
# ps cases above.
bound_fixture
write_ps "$FIXTURE/ps.json" local "$REPO|"
node -e '
  const fs = require("fs");
  const [file, spec22] = process.argv.slice(1);
  const value = JSON.parse(fs.readFileSync(file, "utf8"));
  for (const item of value.result.worktrees) if (item.path === spec22) item.hostId = "runtime:other-host";
  fs.writeFileSync(file, JSON.stringify(value));
' "$FIXTURE/orca-worktrees.json" "$WT_22"
run_sweep "$WORK/bound-ps-host.out" --dry-run
expect_exit 1 "a candidate on a host ps did not cover exits 1"
expect_line keep "$WT_22" "a candidate on a host ps did not cover is kept"
expect_has 'ps 未覆盖 runtime:other-host（覆盖范围：local），无法确认 worker 状态，不删' "the uncovered host is named with the page's coverage" "$OUT"
expect_line would-remove "$WT_22T3" "a covered candidate is still judged when another host is left out"
expect_line would-remove "$WT_25" "a git worktree on the checkout's covered host is judged all the same"
expect_without 'worktree rm' "an uncovered host removes nothing in dry-run" "$ORCA_LOG"

# A page that covers several hosts but not the candidate's: the covered hosts
# are listed comma-separated, and only the candidate on the left-out host is
# kept for that reason -- the candidates on the covered hosts are judged by
# the workers ps lists for them.
bound_fixture
write_ps "$FIXTURE/ps.json" local,runtime:second "$REPO|" "$WT_22T3|working"
node -e '
  const fs = require("fs");
  const [file, spec22, spec25] = process.argv.slice(1);
  const value = JSON.parse(fs.readFileSync(file, "utf8"));
  for (const item of value.result.worktrees) if (item.path === spec22) item.hostId = "runtime:third";
  value.result.worktrees.push({id: "repo-1::" + spec25, repoId: "repo-1", hostId: "runtime:second", identity: {executionHostId: "runtime:second"},
    path: spec25, branch: "refs/heads/spec-25", isMainWorktree: false, parentWorktreeId: "wt_main", childWorktreeIds: []});
  fs.writeFileSync(file, JSON.stringify(value));
' "$FIXTURE/orca-worktrees.json" "$WT_22" "$WT_25"
run_sweep "$WORK/bound-ps-multihost.out" --dry-run
expect_exit 1 "a candidate on a host a multi-host page left out exits 1"
expect_line keep "$WT_22" "the candidate on the left-out host is kept"
expect_has 'ps 未覆盖 runtime:third（覆盖范围：local,runtime:second），无法确认 worker 状态，不删' "the reason lists every host the page covered" "$OUT"
expect_line keep "$WT_22T3" "a candidate on a covered host is judged by its ps agents: working keeps it"
expect_line would-remove "$WT_25" "a candidate on the other covered host is judged: nothing listed, so removed"
expect_without 'ps 未覆盖 runtime:second' "a covered host is never reported as uncovered" "$OUT"
expect_without 'worktree rm' "a multi-host page removes nothing in dry-run" "$ORCA_LOG"

# Exit code: an uncovered host makes the round exit 1 only when that is why a
# candidate was kept. A candidate a claim or a parking keeps first never gets
# to ps, so the coverage gap decides nothing and the round exits 0.
bound_fixture
write_ps "$FIXTURE/ps.json" local "$REPO|"
node -e '
  const fs = require("fs");
  const [file, claimed, parked] = process.argv.slice(1);
  const value = JSON.parse(fs.readFileSync(file, "utf8"));
  const entry = (path, branch, host) => ({id: "repo-1::" + path, repoId: "repo-1", hostId: host, identity: {executionHostId: host},
    path, branch, isMainWorktree: false, parentWorktreeId: "wt_main", childWorktreeIds: []});
  value.result.worktrees.push(entry(claimed, "refs/heads/spec-19", "runtime:other-host"), entry(parked, "refs/heads/spec-20", "runtime:parked-host"));
  fs.writeFileSync(file, JSON.stringify(value));
' "$FIXTURE/orca-worktrees.json" "$WT_19" "$WT_20"
run_sweep "$WORK/bound-ps-uncovered-claimed.out" --dry-run
expect_exit 0 "an uncovered host whose candidates are kept by claim and parking first exits 0"
expect_line keep "$WT_19" "the claimed candidate on an uncovered host is kept"
expect_has '有认领（claim.sh status #19：active）' "by its claim, not by the coverage" "$OUT"
expect_line keep "$WT_20" "the parked candidate on an uncovered host is kept"
expect_has '停车规格（run.json phase=parked）' "by its parking, not by the coverage" "$OUT"
expect_without 'ps 未覆盖' "an uncovered host is not reported when a claim or parking decided first" "$OUT"
expect_line would-remove "$WT_22" "the covered candidates are judged as usual"

bound_fixture
write_ps "$FIXTURE/ps.json" local "$WT_21|working"
node -e '
  const fs = require("fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  for (const item of value.result.worktrees) { delete item.hostId; delete item.identity; }
  fs.writeFileSync(process.argv[1], JSON.stringify(value));
' "$FIXTURE/orca-worktrees.json"
run_sweep "$WORK/bound-ps-nohost.out" --dry-run
expect_exit 1 "a candidate whose host cannot be named exits 1"
expect_line keep "$WT_25" "a git worktree with no Orca entry and no checkout host is kept"
expect_has 'ps 未覆盖 本机（Orca 的工作区列表里没有该仓库的 checkout，无法得知它的 host；覆盖范围：local），无法确认 worker 状态，不删' "the unnamed host is reported as this machine, with the coverage" "$OUT"
expect_line keep "$WT_22" "an Orca entry with no host is kept too"

# --- scope=all never asks ps: that path is unchanged --------------------------
new_fixture
write_ps "$FIXTURE/ps.json" local "$WT_22|working"
run_sweep "$WORK/all-no-ps.out" --dry-run
expect_exit 0 "scope=all exits 0"
expect_line would-remove "$WT_22" "scope=all still judges on worker-list alone"
expect_has 'orchestration worker-list --json' "scope=all asks worker-list" "$QUERY_LOG"
expect_without 'worktree ps' "scope=all never asks ps" "$QUERY_LOG"
expect_has 'ctx_live' "scope=all still names the worker-show dispatch" "$OUT"

new_fixture
touch "$FIXTURE/orca-worker-list-fail"
run_sweep "$WORK/list-fail.out"
expect_exit 1 "a failing worker-list exits 1"
expect_line keep "$WT_22" "a failing worker-list keeps the abandoned worktree"
expect_without 'worktree rm' "a failing worker-list removes nothing" "$ORCA_LOG"
expect_dir "$WT_22" "a failing worker-list leaves the worktree"

new_fixture
touch "$FIXTURE/claim-fail"
run_sweep "$WORK/claim-fail.out"
expect_exit 1 "a claim.sh that cannot answer exits 1"
expect_line keep "$WT_22" "an unreadable claim keeps the abandoned worktree"
expect_without 'worktree rm' "an unreadable claim removes nothing" "$ORCA_LOG"

# An interrupted claim is still a claim: kept, and said so. A word the state
# model does not know is not free either: kept, and the run fails instead of
# reading it as nobody's claim (票 #243).
new_fixture
printf '19\tinterrupted\t{"spec":19}\n' > "$FIXTURE/claims.txt"
run_sweep "$WORK/claim-interrupted.out" --dry-run
expect_exit 0 "an interrupted claim exits 0"
expect_line keep "$WT_19" "an interrupted claim keeps the worktree"
expect_has '有认领（claim.sh status #19：interrupted）' "and the reason names the state" "$OUT"

new_fixture
printf '19\tgarbage\t{"spec":19}\n' > "$FIXTURE/claims.txt"
run_sweep "$WORK/claim-unknown.out" --dry-run
expect_exit 1 "an unknown claim state exits 1"
expect_line keep "$WT_19" "an unknown claim state is kept, never read as free"

# --- the Orca worktree list is an addition, not a requirement -----------------
# Without it the git worktrees are still judged; only the stale registration
# (which git does not know) is out of reach.
new_fixture
touch "$FIXTURE/orca-worktree-list-fail"
run_sweep "$WORK/wt-list-fail.out" --dry-run
expect_exit 0 "a failing worktree list still exits 0"
expect_line would-remove "$WT_22" "a failing worktree list still judges the git worktrees"
expect_without "$STALE" "a failing worktree list cannot see the stale registration" "$OUT"

# --- --repo and auto_land -----------------------------------------------------
new_fixture
run_sweep "$WORK/other.out" --repo other/repo --dry-run
expect_exit 0 "--repo for an unregistered repository exits 0"
expect_has 'summary' "--repo for an unregistered repository still prints a summary" "$OUT"
expect_no_action would-remove "--repo for an unregistered repository lists nothing"

new_fixture
printf '%s\n' '{"workers": 4, "specs": 2, "apart": [], "auto_land": false, "updated": "2026-11-28T00:00:00Z"}' > "$LAUNCH/test__repo.json"
run_sweep "$WORK/no-auto-land.out"
expect_exit 0 "auto_land=false exits 0"
expect_has 'auto_land=false' "auto_land=false is reported" "$OUT"
expect_without 'worktree rm' "auto_land=false removes nothing" "$ORCA_LOG"
expect_dir "$WT_22" "auto_land=false leaves the worktree"

# Unreadable or non-boolean auto_land keeps the default of sweeping the
# repository: only the literal boolean false withholds it (票 #244).
new_fixture
printf '%s\n' 'not json {' > "$LAUNCH/test__repo.json"
run_sweep "$WORK/invalid-json.out" --dry-run
expect_exit 0 "invalid JSON state exits 0"
expect_without 'auto_land=false' "invalid JSON state is not skipped as auto_land=false" "$OUT"
expect_line would-remove "$WT_22" "invalid JSON state still sweeps the repository"

new_fixture
printf '%s\n' '{"workers": 4, "specs": 2, "apart": [], "auto_land": "false", "updated": "2026-11-28T00:00:00Z"}' > "$LAUNCH/test__repo.json"
run_sweep "$WORK/string-false.out" --dry-run
expect_exit 0 "string false auto_land exits 0"
expect_without 'auto_land=false' "string false auto_land is not skipped" "$OUT"
expect_line would-remove "$WT_22" "string false auto_land still sweeps the repository"

# --- the worktree the sweep runs in is never removed --------------------------
new_fixture
RUN_CWD=$WT_22
run_sweep "$WORK/here.out" --dry-run
RUN_CWD=
expect_exit 0 "run from inside a worktree exits 0"
expect_line keep "$WT_22" "the worktree the sweep runs in is kept"
expect_has '清扫命令所在' "and says so" "$OUT"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_22") " "run from inside a worktree removes nothing" "$ORCA_LOG"

# --- an empty branch column keeps its place ------------------------------------
# A detached worktree has no branch line in git's porcelain, so its branch
# column is empty (Orca lists it the same way). The unit separator keeps the
# flags behind it in their columns; a tab collapsed them, the main worktree's
# isMain flag read as its branch and it was reported as a skip.
new_fixture
node -e '
  const fs = require("fs");
  const [file, main] = process.argv.slice(1);
  const value = JSON.parse(fs.readFileSync(file, "utf8"));
  for (const item of value.result.worktrees) if (item.path === main) item.branch = "";
  fs.writeFileSync(file, JSON.stringify(value));
' "$FIXTURE/orca-worktrees.json" "$REPO"
git -C "$REPO" checkout --quiet --detach
run_sweep "$WORK/detached.out" --dry-run
git -C "$REPO" checkout --quiet main
expect_exit 0 "a detached main worktree exits 0"
expect_line keep "$REPO" "a detached main worktree is kept as the main one"
expect_has '主工作区' "and says so" "$OUT"

# --- without the repository's Orca id -------------------------------------------
# Orca's repo list does not know the repository (its checkout is found through
# ~/orca/<name>), so the worktree list cannot be filtered by repo id: it is
# every repository's, and an entry counts only when git already lists its
# path. The clean spec worktree of another repository -- on a branch this
# repository does not have, so branch_merged reads it as merged -- is not a
# candidate and is not removed; the git worktrees are judged all the same; a
# registration only Orca knows is out of reach.
new_fixture
mkdir -p "$WORK/home/orca"
platform_link_dir "$REPO" "$WORK/home/orca/repo"
OTHER=$WORK/other-repo
OTHER_WT=$WORK/other-spec-99
git init --quiet --initial-branch=main "$OTHER"
git -C "$OTHER" config user.name 'Sweep Test'
git -C "$OTHER" config user.email 'sweep@example.invalid'
git -C "$OTHER" config commit.gpgsign false
printf '%s\n' 'other repository' > "$OTHER/README.md"
git -C "$OTHER" add README.md
git -C "$OTHER" commit --quiet -m 'initial commit'
git -C "$OTHER" worktree add --quiet -b spec-99 "$OTHER_WT" main
printf '%s\n' '{"ok": true, "result": {"repos": [{"id": "repo-2", "path": "'"$OTHER"'", "gitRemoteIdentity": {"canonicalKey": "github.com/other/repo"}}]}}' > "$FIXTURE/orca-repos.json"
node -e '
  const fs = require("fs");
  const [file, other, otherWt] = process.argv.slice(1);
  const value = JSON.parse(fs.readFileSync(file, "utf8"));
  const entry = (path, branch, extra) => Object.assign(
    {id: "repo-2::" + path, repoId: "repo-2", path, branch, isMainWorktree: false, parentWorktreeId: "repo-2::" + other, childWorktreeIds: []}, extra);
  value.result.worktrees.push(
    entry(other, "refs/heads/main", {isMainWorktree: true, parentWorktreeId: null}),
    entry(otherWt, "refs/heads/spec-99", {}));
  fs.writeFileSync(file, JSON.stringify(value));
' "$FIXTURE/orca-worktrees.json" "$OTHER" "$OTHER_WT"
run_sweep "$WORK/no-id.out"
expect_exit 0 "a repository Orca's repo list does not know exits 0"
expect_line removed "$WT_22" "without the Orca id the git worktrees are judged all the same"
expect_line removed "$WT_22T3" "without the Orca id an Orca entry git lists still counts as an orphan"
expect_without "$STALE" "without the Orca id a registration only Orca knows is out of reach" "$OUT"
expect_without "$OTHER" "another repository's main worktree is not a candidate" "$OUT"
expect_without "$OTHER_WT" "another repository's spec worktree is not a candidate" "$OUT"
expect_without "worktree rm --worktree path:$(rm_selector "$OTHER") " "another repository's main worktree is not removed" "$ORCA_LOG"
expect_without "worktree rm --worktree path:$(rm_selector "$OTHER_WT") " "another repository's spec worktree is not removed" "$ORCA_LOG"
expect_dir "$OTHER_WT" "another repository's spec worktree still exists"
if git -C "$OTHER" show-ref --verify --quiet refs/heads/spec-99; then
  ok "another repository's spec branch still exists"
else
  bad "another repository's spec branch still exists" "branch spec-99 is gone"
fi

# --- the Landed cleanup exit (规格 #281 票 #282) --------------------------------
# The exit that lets an interrupted claim through, Ticket worktrees first, and
# only while every one of the five conditions holds. It sits here, after the
# cases it grew from, on the same harness (its own git worktrees, claim,
# launch state, runs and fakes) -- no second fixture set.

# A live agent's terminal in the Spec worktree keeps the whole Spec, whatever
# the witness: an attended session is never killed after its Run landed
# (规格 #281 US9/US10, 取舍 1 B). The predicate is connected && !orphaned &&
# agentIdentity, read through lib-state.js.
landed_fixture
write_terminals "$FIXTURE/terminals.json" "term_agent|$WT_27|claude"
run_sweep "$WORK/landed-live-terminal.out"
expect_exit 0 "landed: a live-agent terminal exits 0"
expect_line keep "$WT_27" "landed: a live-agent terminal keeps the Spec worktree"
expect_has 'agent-live' "landed: a live-agent terminal names the reason" "$OUT"
expect_has 'landed_cleanup=kept spec=27 reason=agent-live' "landed: the log records the live-agent keep" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_dir "$WT_27" "landed: a live-agent terminal leaves the Spec worktree"
expect_dir "$WT_27T1" "landed: a live-agent terminal leaves the Ticket worktree"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27") " "landed: a live-agent terminal removes nothing" "$ORCA_LOG"
expect_without 'terminal close' "landed: a live-agent terminal closes nothing" "$ORCA_LOG"

# A live agent's terminal in a Ticket worktree keeps the whole Spec too.
landed_fixture
write_terminals "$FIXTURE/terminals.json" "term_agent|$WT_27T1|claude"
run_sweep "$WORK/landed-ticket-live-terminal.out"
expect_exit 0 "landed: a live-agent terminal in a Ticket worktree exits 0"
expect_line keep "$WT_27" "landed: a live-agent terminal in a Ticket worktree keeps the whole Spec"
expect_has 'ticket-agent-live' "landed: the Ticket live-agent reason is named" "$OUT"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27T1") " "landed: the live Ticket worktree is not removed" "$ORCA_LOG"
expect_dir "$WT_27T1" "landed: the live Ticket worktree stays"

# Running the sweep by hand from inside a Ticket worktree must not remove that
# worktree (rule 3), even though every other Landed cleanup condition holds: the
# whole Spec is kept and the reason names the worktree this command runs in
# (审查 r3 Standards 2).
landed_fixture
RUN_CWD=$WT_27T1
run_sweep "$WORK/landed-here.out"
RUN_CWD=
expect_exit 0 "landed: running from a Ticket worktree exits 0"
expect_line keep "$WT_27" "landed: running from a Ticket worktree keeps the whole Spec"
expect_has 'ticket-worktree-here' "landed: running from a Ticket worktree names the rule-3 reason" "$OUT"
expect_has 'landed_cleanup=kept spec=27 reason=ticket-worktree-here' "landed: the log records the rule-3 keep" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_dir "$WT_27" "landed: running from a Ticket worktree leaves the Spec worktree"
expect_dir "$WT_27T1" "landed: running from a Ticket worktree leaves the Ticket worktree"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27") " "landed: running from a Ticket worktree removes nothing" "$ORCA_LOG"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27T1") " "landed: running from a Ticket worktree removes no Ticket worktree" "$ORCA_LOG"

# The same guard when git's toplevel spelling is not node's realpath spelling
# (Git Bash: `/c/...` against `C:\...`): a symlinked alias stands in for the
# other spelling. The guard must normalize the worktree this sweep runs in and
# still keep the whole Spec instead of removing the Ticket worktree it runs
# from (审查 r4 Standards 1). SWEEP_GIT is the seam the script already reads.
landed_fixture
cat >"$WORK/fake-git-here" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = rev-parse ] && [ "${2:-}" = --show-toplevel ]; then
  printf '%s\n' "$FAKE_TOPLEVEL"
  exit 0
fi
exec "$REAL_GIT" "$@"
EOF
chmod +x "$WORK/fake-git-here"
ln -s "$WT_27T1" "$WORK/here-alias"
REAL_GIT=$(command -v git)
FAKE_TOPLEVEL=$WORK/here-alias
# MSYS `ln -s` copies instead of linking, so on Windows the alias is a second
# directory and the rule-3 guard would rightly not match it. There the
# spelling difference the guard has to normalize is the real one Git Bash
# produces: git prints the native form while the sweep's realpath works in the
# MSYS form, so the fake toplevel names the native spelling (票 #302 平台 CI
# fix r1). Off Windows the symlink stands in for the other spelling as before.
if [ "$(cd "$WORK/here-alias" 2>/dev/null && pwd -P)" != "$(cd "$WT_27T1" && pwd -P)" ]; then
  FAKE_TOPLEVEL=$(platform_native_path "$WT_27T1")
fi
SWEEP_GIT=$WORK/fake-git-here
export REAL_GIT FAKE_TOPLEVEL SWEEP_GIT
RUN_CWD=$WT_27T1
run_sweep "$WORK/landed-here-alias.out"
RUN_CWD=
unset REAL_GIT FAKE_TOPLEVEL SWEEP_GIT
expect_exit 0 "landed: a differently spelled toplevel exits 0"
expect_line keep "$WT_27" "landed: a differently spelled toplevel keeps the whole Spec"
expect_has 'ticket-worktree-here' "landed: a differently spelled toplevel is matched by realpath" "$OUT"
expect_dir "$WT_27" "landed: a differently spelled toplevel leaves the Spec worktree"
expect_dir "$WT_27T1" "landed: a differently spelled toplevel leaves the Ticket worktree"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27") " "landed: a differently spelled toplevel removes nothing" "$ORCA_LOG"

# With no live-agent terminal, the whole condition set holds: the Spec worktree
# is removed, its Ticket worktree first, its idle terminals closed (a shell,
# and a terminal whose agent already exited -- orphaned -- both), and the Run's
# close-self.log carries every step.
landed_fixture
write_terminals "$FIXTURE/terminals.json" \
  "term_idle|$WT_27|" \
  "term_dead|$WT_27|claude|orphaned" \
  "term_disc|$WT_27|claude|disconnected" \
  "term_ticket|$WT_27T1|" \
  "term_other|$WT_22|"
run_sweep "$WORK/landed-real.out"
expect_exit 0 "landed: the whole condition set removes the Spec"
expect_line removed "$WT_27" "landed: the Spec worktree is removed"
expect_has 'Landed cleanup' "landed: the removal says it is a Landed cleanup" "$OUT"
expect_no_dir "$WT_27" "landed: the Spec worktree directory is gone"
expect_no_dir "$WT_27T1" "landed: the Ticket worktree directory is gone"
if git -C "$REPO" show-ref --verify --quiet refs/heads/spec-27; then
  bad "landed: the Spec branch is gone" "branch spec-27 still exists"
else
  ok "landed: the Spec branch is gone"
fi
if git -C "$REPO" show-ref --verify --quiet refs/heads/spec-27-t1; then
  bad "landed: the Ticket branch is gone" "branch spec-27-t1 still exists"
else
  ok "landed: the Ticket branch is gone"
fi
# The remote branch survives: the sweep removes only the local one.
if git -C "$ORIGIN" show-ref --verify --quiet refs/heads/spec-27; then
  ok "landed: the remote Spec branch is not deleted"
else
  bad "landed: the remote Spec branch is not deleted" "origin lost refs/heads/spec-27"
fi
expect_has "worktree rm --worktree path:$(rm_selector "$WT_27T1") --force --delete-branch" "landed: the Ticket worktree goes through orca first" "$ORCA_LOG"
expect_has "worktree rm --worktree path:$(rm_selector "$WT_27") --force --delete-branch" "landed: the Spec worktree goes through orca" "$ORCA_LOG"
expect_has 'terminal close --terminal term_idle --tab' "landed: the idle shell terminal is closed" "$ORCA_LOG"
expect_has 'terminal close --terminal term_dead --tab' "landed: a terminal whose agent exited (orphaned) is closed" "$ORCA_LOG"
expect_has 'terminal close --terminal term_disc --tab' "landed: a disconnected agent terminal is idle and closed" "$ORCA_LOG"
expect_without 'terminal close --terminal term_ticket' "landed: a Ticket worktree's terminal is not closed" "$ORCA_LOG"
expect_without 'terminal close --terminal term_other' "landed: another worktree's terminal is not closed" "$ORCA_LOG"
expect_before "worktree rm --worktree path:$(rm_selector "$WT_27T1")" 'terminal close --terminal term_idle' \
  "landed: the Ticket worktree is removed before terminals are closed" "$ORCA_LOG"
expect_before 'terminal close --terminal term_idle' "worktree rm --worktree path:$(rm_selector "$WT_27") " \
  "landed: terminals are closed before the Spec worktree is removed" "$ORCA_LOG"
if [ "$(grep -Fc -- "worktree rm --worktree path:$(rm_selector "$WT_27T1") --force --delete-branch" "$ORCA_LOG")" -eq 1 ]; then
  ok "landed: the Ticket worktree is removed exactly once"
else
  bad "landed: the Ticket worktree is removed exactly once" "$(grep -F 'worktree rm' "$ORCA_LOG")"
fi
# The Ticket worktree's removal is its own `removed` line (取舍 3 A), so the
# sweep log and the keeper log see it like any other removal; the summary counts
# it: the Landed cleanup's Spec + Ticket, plus the general sweep's spec-22 and
# its orphan Ticket spec-22-t3 (removed=4).
expect_line removed "$WT_27T1" "landed: the Ticket worktree removal is reported as removed"
expect_has '随规格工作区' "landed: the Ticket removal says it went with the Spec" "$OUT"
expect_has "$(printf 'test/repo\tsummary\t-\tremoved=4 would-remove=0')" \
  "landed: the summary counts the Ticket worktree" "$OUT"
expect_has 'landed_cleanup=removed spec=27' "landed: close-self.log records the removal" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_has 'landed_cleanup=removed spec=27 rc=0' "landed: the removal records its rc=0" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_has 'landed_cleanup=ticket_removed spec=27' "landed: close-self.log records the Ticket removal first" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_has "landed_cleanup=ticket_removed spec=27 path=$WT_27T1 rc=0" "landed: the Ticket removal records its rc=0" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_has 'landed_cleanup=terminal_closed spec=27 handle=term_idle' "landed: close-self.log records the terminal close" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_has 'landed_cleanup=terminal_closed spec=27 handle=term_idle rc=0' "landed: the terminal close records its rc=0" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_has 'landed_cleanup=check spec=27 step=issue_state state=closed rc=0' "landed: the passing issue check is recorded" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_has 'landed_cleanup=check spec=27 step=worktree clean=1 rc=0' "landed: the passing clean check is recorded" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_has 'landed_cleanup=check spec=27 step=branch merged=1' "landed: the passing merged check is recorded" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_has 'landed_cleanup=check spec=27 step=agents verdict=none' "landed: the passing agent check is recorded" "$RUNS/repo-27-20260101-0000/close-self.log"
# Every line the sweep appends starts with a timestamp.
if awk '/landed_cleanup=/ && $0 !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z landed_cleanup=/ { bad = 1 } END { exit bad ? 1 : 0 }' \
    "$RUNS/repo-27-20260101-0000/close-self.log"; then
  ok "landed: sweep log lines carry a timestamp"
else
  bad "landed: sweep log lines carry a timestamp" "a landed_cleanup line has no timestamp"
fi
expect_before 'landed_cleanup=ticket_removed spec=27' 'landed_cleanup=terminal_closed spec=27' \
  "landed: the log keeps the removal order" "$RUNS/repo-27-20260101-0000/close-self.log"

# --dry-run lists the would-be removal and its reason and touches nothing: no
# worktree rm, no terminal list/close, no close-self.log line.
landed_fixture
write_terminals "$FIXTURE/terminals.json" "term_idle|$WT_27|"
run_sweep "$WORK/landed-dry.out" --dry-run
expect_exit 0 "landed --dry-run exits 0"
expect_line would-remove "$WT_27" "landed --dry-run lists the Spec worktree"
expect_line would-remove "$WT_27T1" "landed --dry-run lists the Ticket worktree it would remove too"
if awk -F'\t' -v p="$WT_27T1" '$2 == "keep" && $3 == p { found = 1 } END { exit found ? 0 : 1 }' "$OUT"; then
  bad "landed --dry-run does not also keep the Ticket worktree" "$(grep -F -- "$WT_27T1" "$OUT")"
else
  ok "landed --dry-run does not also keep the Ticket worktree"
fi
expect_has 'Landed cleanup' "landed --dry-run prints the Landed cleanup reason" "$OUT"
expect_without 'worktree rm' "landed --dry-run removes nothing" "$ORCA_LOG"
expect_without 'terminal close' "landed --dry-run closes no terminal" "$ORCA_LOG"
# The terminal list is read (read-only) so the preview sees a live agent and
# matches what the real run would do; nothing is closed or registered.
expect_has 'terminal list' "landed --dry-run reads the terminal list read-only" "$QUERY_LOG"
expect_without 'landed_cleanup=' "landed --dry-run writes no close-self.log line" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_dir "$WT_27" "landed --dry-run keeps the Spec worktree"
expect_dir "$WT_27T1" "landed --dry-run keeps the Ticket worktree"

# --dry-run sees a live-agent terminal too: it reports the keep, not a removal
# the real round would never make (US16 preview).
landed_fixture
write_terminals "$FIXTURE/terminals.json" "term_agent|$WT_27|claude"
run_sweep "$WORK/landed-live-terminal-dry.out" --dry-run
expect_exit 0 "landed --dry-run with a live agent exits 0"
expect_line keep "$WT_27" "landed --dry-run with a live agent keeps the Spec worktree"
expect_has 'agent-live' "landed --dry-run with a live agent names the reason" "$OUT"
if awk -F'\t' -v p="$WT_27T1" '$2 == "would-remove" && $3 == p { found = 1 } END { exit found ? 0 : 1 }' "$OUT"; then
  bad "landed --dry-run with a live agent lists no Ticket removal" "$(grep -F -- "$WT_27T1" "$OUT")"
else
  ok "landed --dry-run with a live agent lists no Ticket removal"
fi

# Every single condition, violated on its own, keeps the whole Spec.
landed_fixture
printf 'OPEN\n' > "$FIXTURE/issue-27.state"
run_sweep "$WORK/landed-issue-open.out"
expect_exit 0 "landed: an open Spec issue exits 0"
expect_line keep "$WT_27" "landed: an open Spec issue keeps the worktree"
expect_has 'issue-open' "landed: an open Spec issue names the reason" "$OUT"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27") " "landed: an open Spec issue removes nothing" "$ORCA_LOG"
expect_has 'landed_cleanup=kept spec=27 reason=issue-open' "landed: close-self.log records why it was kept" "$RUNS/repo-27-20260101-0000/close-self.log"

landed_fixture
printf 'dirty\n' > "$WT_27/dirty.txt"
run_sweep "$WORK/landed-dirty.out"
expect_exit 0 "landed: a dirty Spec worktree exits 0"
expect_line keep "$WT_27" "landed: a dirty Spec worktree is kept"
expect_has 'worktree-dirty' "landed: a dirty Spec worktree names the reason" "$OUT"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27") " "landed: a dirty Spec worktree removes nothing" "$ORCA_LOG"

landed_fixture
printf 'unlanded\n' > "$WT_27/unlanded.txt"
git -C "$WT_27" add unlanded.txt
git -C "$WT_27" commit --quiet -m 'unlanded work'
run_sweep "$WORK/landed-unmerged.out"
expect_exit 0 "landed: an unmerged Spec branch exits 0"
expect_line keep "$WT_27" "landed: an unmerged Spec branch is kept"
expect_has 'branch-unmerged' "landed: an unmerged Spec branch names the reason" "$OUT"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27") " "landed: an unmerged Spec branch removes nothing" "$ORCA_LOG"

landed_fixture
printf 'dirty ticket\n' > "$WT_27T1/dirty.txt"
run_sweep "$WORK/landed-ticket-dirty.out"
expect_exit 0 "landed: a dirty Ticket worktree exits 0"
expect_line keep "$WT_27" "landed: a dirty Ticket worktree keeps the whole Spec"
expect_has 'ticket-dirty' "landed: a dirty Ticket worktree names the reason" "$OUT"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27") " "landed: a dirty Ticket worktree removes nothing" "$ORCA_LOG"
expect_dir "$WT_27T1" "landed: the dirty Ticket worktree stays"

landed_fixture
add_live_worker "$WT_27"
run_sweep "$WORK/landed-agent.out"
expect_exit 0 "landed: a live agent exits 0"
expect_line keep "$WT_27" "landed: a live agent keeps the Spec worktree"
expect_has 'agent-live' "landed: a live agent names the reason" "$OUT"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27") " "landed: a live agent removes nothing" "$ORCA_LOG"
expect_without 'terminal close' "landed: a live agent closes no terminal" "$ORCA_LOG"

# A live agent in a Ticket worktree keeps the whole Spec too: each Ticket passes
# the same witness before removal (取舍 2 A / Spec 7).
landed_fixture
add_live_worker "$WT_27T1"
run_sweep "$WORK/landed-ticket-agent.out"
expect_exit 0 "landed: a live agent in a Ticket worktree exits 0"
expect_line keep "$WT_27" "landed: a live agent in a Ticket worktree keeps the whole Spec"
expect_has 'ticket-agent-live' "landed: the Ticket agent reason is named" "$OUT"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27T1") " "landed: the live Ticket worktree is not removed" "$ORCA_LOG"
expect_dir "$WT_27T1" "landed: the live Ticket worktree stays"

# A worker Orca cannot vouch for keeps the Spec, and the reason is truthful
# (unverifiable), never folded into agent-live (Spec 9 / 取舍 3 A).
landed_fixture
add_unverifiable_worker "$WT_27"
run_sweep "$WORK/landed-unverifiable.out"
expect_exit 0 "landed: an unverifiable worker exits 0"
expect_line keep "$WT_27" "landed: an unverifiable worker keeps the Spec worktree"
expect_has 'unverifiable' "landed: the reason names unverifiable" "$OUT"
expect_without 'agent-live' "landed: an unverifiable worker is not called a live agent" "$OUT"
expect_has 'landed_cleanup=kept spec=27 reason=unverifiable' "landed: the log records unverifiable" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27") " "landed: an unverifiable worker removes nothing" "$ORCA_LOG"

# A settled external-terminal worker whose handle is gone is an exited worker,
# not an unverifiable one: the terminal list is the second witness, read once
# for the worker verdict and reused by the terminal check that follows it.
landed_fixture
add_settled_retained_worker "$WT_27"
run_sweep "$WORK/landed-retained-gone.out" --dry-run
expect_exit 0 "landed: a settled retained worker whose terminal is gone exits 0"
expect_line would-remove "$WT_27" "landed: a settled retained worker whose terminal is gone is removed"
expect_line would-remove "$WT_27T1" "landed: its Ticket worktree goes with it"
expect_has 'Landed cleanup' "landed: the removal is a Landed cleanup removal" "$OUT"
expect_has 'terminal list' "landed: the settled retained worker is judged with the terminal list" "$QUERY_LOG"
if [ "$(grep -Fc 'terminal list --json' "$QUERY_LOG")" -eq 1 ]; then
  ok "landed: the terminal list is read once and reused"
else
  bad "landed: the terminal list is read once and reused" "$(grep -F 'terminal list' "$QUERY_LOG")"
fi
expect_without 'worktree rm' "landed: a settled retained worker whose terminal is gone removes nothing in dry-run" "$ORCA_LOG"
expect_without 'terminal close' "landed: a settled retained worker whose terminal is gone closes nothing in dry-run" "$ORCA_LOG"

# The handle is looked up in the whole terminal list, so a live agent terminal
# in another worktree keeps the Spec even though the worker's own worktree has
# no terminal row.
landed_fixture
add_settled_retained_worker "$WT_27"
write_terminals "$FIXTURE/terminals.json" "term_landed_retained|$WT_22|claude"
run_sweep "$WORK/landed-retained-live.out" --dry-run
expect_exit 0 "landed: a settled retained worker whose terminal is live exits 0"
expect_line keep "$WT_27" "landed: a settled retained worker whose terminal is live keeps the Spec"
expect_has 'agent-live' "landed: a live settled retained terminal names the reason" "$OUT"
expect_without 'terminal close' "landed: a live settled retained terminal closes nothing" "$ORCA_LOG"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27") " "landed: a live settled retained terminal removes nothing" "$ORCA_LOG"

# A terminal list that cannot answer is no evidence: the worker stays
# unverifiable, and the round never reaches the terminal-list-failed reason.
landed_fixture
add_settled_retained_worker "$WT_27"
touch "$FIXTURE/orca-terminal-list-fail"
run_sweep "$WORK/landed-retained-terminal-fail.out" --dry-run
expect_exit 0 "landed: a settled retained worker with a failing terminal list exits 0"
expect_line keep "$WT_27" "landed: a settled retained worker with a failing terminal list keeps the Spec"
expect_has 'unverifiable' "landed: a failing terminal list is named unverifiable" "$OUT"
expect_without 'agent-live' "landed: a failing terminal list is not called a live agent" "$OUT"
expect_has 'terminal list' "landed: the settled retained worker still asks for the terminal list" "$QUERY_LOG"
if [ "$(grep -Fc 'terminal list --json' "$QUERY_LOG")" -eq 1 ]; then
  ok "landed: a failing terminal list is asked once and its failure is cached"
else
  bad "landed: a failing terminal list is asked once and its failure is cached" "$(grep -F 'terminal list' "$QUERY_LOG")"
fi
expect_without 'worktree rm' "landed: a failing terminal list removes nothing" "$ORCA_LOG"

# Only settled rows take the terminal-list path: an unverifiable worker whose
# stage is not settled is still exactly what Orca said, unverifiable.
landed_fixture
add_settled_retained_worker "$WT_27" ctx_landed_unsettled term_landed_unsettled process_stopped
run_sweep "$WORK/landed-retained-unsettled.out" --dry-run
expect_exit 0 "landed: an unsettled retained worker exits 0"
expect_line keep "$WT_27" "landed: an unsettled retained worker keeps the Spec"
expect_has 'unverifiable' "landed: an unsettled retained worker is named unverifiable" "$OUT"
expect_without 'terminal list' "landed: an unsettled retained worker is not judged with the terminal list" "$QUERY_LOG"
expect_without 'agent-live' "landed: an unsettled retained worker is not called a live agent" "$OUT"

# The same recognition lets a Ticket worktree's settled external-terminal
# worker go with the Spec: its handle is absent, so the Ticket verdict is
# exited and the whole Spec is previewed for removal.
landed_fixture
add_settled_retained_worker "$WT_27T1" ctx_ticket_retained term_ticket_retained
run_sweep "$WORK/landed-ticket-retained-gone.out" --dry-run
expect_exit 0 "landed: a Ticket's settled retained worker whose terminal is gone exits 0"
expect_line would-remove "$WT_27" "landed: a Ticket's settled retained worker lets the Spec go"
expect_line would-remove "$WT_27T1" "landed: the Ticket worktree goes with the Spec"
expect_has 'terminal list' "landed: a Ticket's settled retained worker is judged with the terminal list" "$QUERY_LOG"
if [ "$(grep -Fc 'terminal list --json' "$QUERY_LOG")" -eq 1 ]; then
  ok "landed: a Ticket's terminal list is read once and reused"
else
  bad "landed: a Ticket's terminal list is read once and reused" "$(grep -F 'terminal list' "$QUERY_LOG")"
fi
expect_without 'worktree rm' "landed: a Ticket's settled retained worker removes nothing in dry-run" "$ORCA_LOG"
expect_without 'terminal close' "landed: a Ticket's settled retained worker closes nothing in dry-run" "$ORCA_LOG"

# A host the ps page left out keeps the Spec with reason uncovered, and (as on
# the general path) fails the round: the evidence could not be told.
landed_fixture
write_workers "$FIXTURE/workers.json" "$WT_21" "$WT_25" bound
write_ps "$FIXTURE/ps.json" runtime:other "$REPO|"
run_sweep "$WORK/landed-uncovered.out"
expect_exit 1 "landed: an uncovered host fails the round"
expect_line keep "$WT_27" "landed: an uncovered host keeps the Spec worktree"
expect_has 'Landed cleanup 未放行（uncovered）' "landed: the reason names uncovered" "$OUT"
expect_without 'reason=agent-live' "landed: an uncovered host is not called a live agent" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_has 'landed_cleanup=kept spec=27 reason=uncovered' "landed: the log records uncovered" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27") " "landed: an uncovered host removes nothing" "$ORCA_LOG"

# A Ticket worktree is judged by its own host, never the Spec worktree's
# (发现 6): here the Spec sits on the covered host and the Ticket on one the ps
# page left out, so the whole Spec is kept as ticket-uncovered instead of the
# Ticket borrowing the Spec's covered host and letting its removal through.
landed_fixture
write_workers "$FIXTURE/workers.json" "$WT_21" "$WT_25" bound
write_ps "$FIXTURE/ps.json" local "$REPO|"
node -e '
  const fs = require("fs");
  const [file, ticket] = process.argv.slice(1);
  const value = JSON.parse(fs.readFileSync(file, "utf8"));
  value.result.worktrees.push({id: "repo-1::" + ticket, repoId: "repo-1", hostId: "runtime:ticket-host",
    identity: {executionHostId: "runtime:ticket-host"}, path: ticket, branch: "refs/heads/spec-27-t1",
    isMainWorktree: false, parentWorktreeId: "wt_main", childWorktreeIds: []});
  fs.writeFileSync(file, JSON.stringify(value));
' "$FIXTURE/orca-worktrees.json" "$WT_27T1"
run_sweep "$WORK/landed-ticket-host.out"
expect_exit 1 "landed: a Ticket worktree on an uncovered host fails the round"
expect_line keep "$WT_27" "landed: a Ticket worktree on an uncovered host keeps the whole Spec"
expect_has 'ticket-uncovered' "landed: the reason names the Ticket's uncovered host" "$OUT"
expect_has 'ps 未覆盖 runtime:ticket-host' "landed: the log carries the Ticket's own host" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27T1") " "landed: the uncovered Ticket worktree is not removed" "$ORCA_LOG"

# A parked Spec with an interrupted claim takes the general parked keep: the
# exit is never asked, so no gh call and no close-self.log line (Spec 10).
landed_fixture
printf '{"phase":"parked"}\n' > "$RUNS/repo-27-20260101-0000/run.json"
run_sweep "$WORK/landed-parked.out"
expect_exit 0 "landed: a parked Spec (interrupted claim) exits 0"
expect_line keep "$WT_27" "landed: a parked Spec worktree is kept"
expect_has '停车规格' "landed: a parked Spec names parking" "$OUT"
expect_without 'issue view 27' "landed: a parked Spec is never put to gh" "$GH_LOG"
if [ -f "$RUNS/repo-27-20260101-0000/close-self.log" ] &&
   grep -Fq 'landed_cleanup=' "$RUNS/repo-27-20260101-0000/close-self.log"; then
  bad "landed: a parked Spec writes no close-self.log line" "$(grep -F 'landed_cleanup=' "$RUNS/repo-27-20260101-0000/close-self.log")"
else
  ok "landed: a parked Spec writes no close-self.log line"
fi

# A round that keeps the Spec again for the same reason does not append the same
# kept line twice, and a kept round writes only that line: the buffered check
# lines stay out, so the log does not grow a line per round and its last line
# stays the decision (审查 r2 发现 2, Spec 10).
landed_fixture
printf 'OPEN\n' > "$FIXTURE/issue-27.state"
LOG27=$RUNS/repo-27-20260101-0000/close-self.log
run_sweep "$WORK/landed-open-1.out"
ROUND1=$(cat "$LOG27" 2>/dev/null)
run_sweep "$WORK/landed-open-2.out"
ROUND2=$(cat "$LOG27" 2>/dev/null)
ROUND1_LINES=$(printf '%s\n' "$ROUND1" | grep -c 'landed_cleanup=')
ROUND2_LINES=$(printf '%s\n' "$ROUND2" | grep -c 'landed_cleanup=')
expect_exit 0 "landed: an open issue over two rounds exits 0"
expect_line keep "$WT_27" "landed: an open issue keeps the Spec worktree"
if [ "$(grep -Fc 'landed_cleanup=kept spec=27 reason=issue-open' "$LOG27")" -eq 1 ]; then
  ok "landed: the same kept reason is not appended twice"
else
  bad "landed: the same kept reason is not appended twice" "$(grep -F 'landed_cleanup=kept' "$LOG27")"
fi
if [ "$ROUND1_LINES" = "$ROUND2_LINES" ]; then
  ok "landed: a kept round does not grow the log"
else
  bad "landed: a kept round does not grow the log" "round 1: $ROUND1_LINES lines, round 2: $ROUND2_LINES lines"
fi
if [ "$(tail -n 1 "$LOG27")" = "$(printf '%s\n' "$ROUND2" | tail -n 1)" ] &&
   printf '%s' "$(tail -n 1 "$LOG27")" | grep -Fq 'landed_cleanup=kept spec=27 reason=issue-open'; then
  ok "landed: the last line stays the kept decision"
else
  bad "landed: the last line stays the kept decision" "$(tail -n 1 "$LOG27")"
fi
expect_without 'landed_cleanup=check' "landed: a kept round writes no check line" "$LOG27"

landed_fixture
printf '19\tactive\t{"spec":19}\n27\tactive\t{"spec":27}\n' > "$FIXTURE/claims.txt"
run_sweep "$WORK/landed-active.out"
expect_exit 0 "landed: an active claim exits 0"
expect_line keep "$WT_27" "landed: an active claim keeps the Spec worktree"
expect_has '有认领（claim.sh status #27：active）' "landed: an active claim is named as the reason" "$OUT"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27") " "landed: an active claim removes nothing" "$ORCA_LOG"
expect_without 'issue view 27' "landed: an active claim is never put to gh" "$GH_LOG"

landed_fixture
touch "$FIXTURE/gh-fail-27"
printf '4\n' > "$FIXTURE/gh-fail-rc"
run_sweep "$WORK/landed-gh-fail.out"
expect_exit 0 "landed: a failing gh exits 0"
expect_line keep "$WT_27" "landed: a failing gh keeps the Spec worktree"
expect_has 'issue-state-unreadable' "landed: a failing gh names the reason" "$OUT"
expect_has 'landed_cleanup=kept spec=27 reason=issue-state-unreadable rc=4' "landed: the kept line carries the command's real rc" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27") " "landed: a failing gh removes nothing" "$ORCA_LOG"

landed_fixture
touch "$FIXTURE/orca-worker-list-fail"
run_sweep "$WORK/landed-orca-fail.out"
expect_exit 1 "landed: a failing Orca exits 1"
expect_line keep "$WT_27" "landed: a failing Orca keeps the Spec worktree"
expect_has '无法确认' "landed: a failing Orca says it could not confirm" "$OUT"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27") " "landed: a failing Orca removes nothing" "$ORCA_LOG"

landed_fixture
touch "$FIXTURE/orca-terminal-list-fail"
run_sweep "$WORK/landed-terminal-fail.out"
expect_exit 0 "landed: a failing terminal list exits 0"
expect_line keep "$WT_27" "landed: a failing terminal list keeps the Spec worktree"
expect_has 'terminal-list-failed' "landed: a failing terminal list names the reason" "$OUT"
expect_has 'landed_cleanup=kept spec=27 reason=terminal-list-failed rc=1' "landed: the terminal-list kept line carries its real rc" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27") " "landed: a failing terminal list removes nothing" "$ORCA_LOG"
expect_dir "$WT_27T1" "landed: a failing terminal list keeps the Ticket worktree too"

# A list that answers but cannot be parsed is the same no-evidence case (审查
# 3 硬违规 1 regression): node exits 2 on the unparseable JSON, the index must
# keep that code instead of swallowing it as an empty list, and the round keeps
# the whole Spec. The missing result.terminals shape hits the same exit 2.
landed_fixture
printf 'not json at all\n' > "$FIXTURE/terminals.json"
run_sweep "$WORK/landed-terminal-unparseable.out"
expect_exit 0 "landed: an unparseable terminal list exits 0"
expect_line keep "$WT_27" "landed: an unparseable terminal list keeps the Spec worktree"
expect_has 'terminal-list-failed' "landed: an unparseable terminal list names the reason" "$OUT"
expect_has 'landed_cleanup=kept spec=27 reason=terminal-list-failed rc=2' "landed: the unparseable list kept line carries node's rc=2" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27") " "landed: an unparseable terminal list removes nothing" "$ORCA_LOG"
expect_dir "$WT_27T1" "landed: an unparseable terminal list keeps the Ticket worktree too"

landed_fixture
printf '{"ok":true,"result":{"terminals":"no array here"}}\n' > "$FIXTURE/terminals.json"
run_sweep "$WORK/landed-terminal-no-array.out"
expect_exit 0 "landed: a terminal list without result.terminals exits 0"
expect_line keep "$WT_27" "landed: a terminal list without result.terminals keeps the Spec worktree"
expect_has 'landed_cleanup=kept spec=27 reason=terminal-list-failed rc=2' "landed: the missing-array kept line carries node's rc=2" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27") " "landed: a terminal list without result.terminals removes nothing" "$ORCA_LOG"

# A removal step that fails emits `failed`, records the step and its rc in the
# Run's close-self.log, stops that Spec and is retried next round (Spec 8).
# Each failure is produced by a fixture named for the worktree or handle, and
# removed before the retry so the same harness proves the round gets through.
landed_fixture
touch "$FIXTURE/orca-rm-fail-wt-spec-27-t1"
run_sweep "$WORK/landed-ticket-rm-fail.out"
expect_exit 1 "landed: a failing Ticket rm fails the round"
expect_line failed "$WT_27" "landed: a failing Ticket rm is reported as failed"
expect_has "Landed cleanup：票工作区 $WT_27T1 删除失败（rc=1）" "landed: the failed line carries the Ticket rm's rc" "$OUT"
expect_has 'landed_cleanup=ticket_failed spec=27' "landed: the log records the Ticket rm failure" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_has "landed_cleanup=ticket_failed spec=27 path=$WT_27T1 rc=1" "landed: the Ticket rm failure records path and rc" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_dir "$WT_27" "landed: a failing Ticket rm keeps the Spec worktree"
expect_dir "$WT_27T1" "landed: the Ticket worktree that failed to remove stays"
rm -f "$FIXTURE/orca-rm-fail-wt-spec-27-t1"
run_sweep "$WORK/landed-ticket-rm-retry.out"
expect_exit 0 "landed: the next round retries the Ticket rm and succeeds"
expect_line removed "$WT_27" "landed: the retry removes the Spec"
expect_no_dir "$WT_27T1" "landed: the retried Ticket worktree is gone"

landed_fixture
write_terminals "$FIXTURE/terminals.json" "term_idle|$WT_27|"
touch "$FIXTURE/orca-terminal-close-fail"
run_sweep "$WORK/landed-terminal-close-fail.out"
expect_exit 1 "landed: a failing terminal close fails the round"
expect_line failed "$WT_27" "landed: a failing terminal close is reported as failed"
expect_has '关闭空闲终端 term_idle 失败（rc=1）' "landed: the failed line carries the terminal close's rc" "$OUT"
expect_has 'landed_cleanup=terminal_failed spec=27 handle=term_idle rc=1' "landed: the log records the terminal close failure with rc" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_dir "$WT_27" "landed: a failing terminal close keeps the Spec worktree"
expect_no_dir "$WT_27T1" "landed: the Ticket worktree went before the terminal close failed"
rm -f "$FIXTURE/orca-terminal-close-fail"
run_sweep "$WORK/landed-terminal-close-retry.out"
expect_exit 0 "landed: the next round retries the terminal close and succeeds"
expect_no_dir "$WT_27" "landed: the retry removes the Spec worktree"

landed_fixture
touch "$FIXTURE/orca-rm-fail-wt-spec-27"
run_sweep "$WORK/landed-rm-fail.out"
expect_exit 1 "landed: a failing Spec rm fails the round"
expect_line failed "$WT_27" "landed: a failing Spec rm is reported as failed"
expect_has 'Landed cleanup：orca worktree rm 失败（rc=1）' "landed: the failed line carries the Spec rm's rc" "$OUT"
expect_has 'landed_cleanup=rm_failed spec=27 rc=1' "landed: the log records the Spec rm failure with rc" "$RUNS/repo-27-20260101-0000/close-self.log"
expect_dir "$WT_27" "landed: a failing Spec rm keeps the worktree"
expect_no_dir "$WT_27T1" "landed: the Ticket worktree was already removed"
rm -f "$FIXTURE/orca-rm-fail-wt-spec-27"
run_sweep "$WORK/landed-rm-retry.out"
expect_exit 0 "landed: the next round retries the Spec rm and succeeds"
expect_no_dir "$WT_27" "landed: the retried Spec worktree is gone"

# A squash landing: the content is on the default branch, but the Spec's commit
# is not an ancestor of it, so nothing unlanded is removed. Last, because it
# pushes the squashed commit to the test origin.
landed_fixture
printf 'squash content\n' > "$WT_27/squash.txt"
git -C "$WT_27" add squash.txt
git -C "$WT_27" commit --quiet -m 'Spec work'
cp "$WT_27/squash.txt" "$REPO/squash.txt"
git -C "$REPO" add squash.txt
git -C "$REPO" commit --quiet -m 'squash landed'
git -C "$REPO" push --quiet origin main
git -C "$REPO" fetch --quiet origin
run_sweep "$WORK/landed-squash.out"
expect_exit 0 "landed: a squash landing exits 0"
expect_line keep "$WT_27" "landed: a squash landing keeps the Spec worktree"
expect_has 'branch-unmerged' "landed: a squash landing names the reason" "$OUT"
expect_without "worktree rm --worktree path:$(rm_selector "$WT_27") " "landed: a squash landing removes nothing" "$ORCA_LOG"

printf '\n%d passed, %d failed\n' "$PASSED" "$FAILED"
printf 'SWEEP_WORKTREES_COUNT=%d\n' "$PASSED"
[ "$FAILED" -eq 0 ] || printf 'SWEEP_WORKTREES_FAILED=%d\n' "$FAILED"
[ "$FAILED" -eq 0 ]

#!/usr/bin/env bash
# Tests for scripts/close-self.sh (fake orca and temporary git repositories).
# close-self.sh reaches the fake orca only through ISS_ORCA, the one Orca
# replacement variable (scripts/lib-orca.sh); the fake sits outside PATH and
# the orca on PATH refuses every call, so a close-self.sh that stops going
# through the library fails here instead of reaching the real Orca.

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT=$ROOT/scripts/close-self.sh
# A `path:` selector handed to Orca is the native form a non-MSYS program reads
# (Rule 3, lib-platform.sh), so expect that same form; on macOS it is the
# physical POSIX path the test builds.
# shellcheck source=lib-platform.sh
source "$ROOT/scripts/lib-platform.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/close-self-test.XXXXXX")
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
# The physical path, without the // that a TMPDIR ending in a slash leaves:
# the scripts hand run directory paths through node, which normalises them.
WORK=$(cd "$WORK" && pwd -P)
BIN=$WORK/bin
ORCA_BIN=$WORK/orca-bin
MAIN=$WORK/main
ORIGIN=$WORK/origin.git
WT_CLEAN=$WORK/wt-clean
WT_DIRTY=$WORK/wt-dirty
WT_UNMERGED=$WORK/wt-unmerged
WT_MISMATCH=$WORK/wt-mismatch
# The shared fake Orca (#255) writes one line per call, the full argv separated
# by the unit separator, to $FAKE_ORCA_RUN_DIR/calls.log. ORCA_CALLS names that
# unified log of the last run; CALLS_VIEW is the same calls with the separator
# shown as a space, which is the shape the assertions below read (same facts,
# same order, same counts as the old space-joined line).
ORCA_CALLS=
CALLS_VIEW=$WORK/orca-calls.view
GUARD_LOG=$WORK/orca-guard.log
SHOW_DIR=$WORK/show
# The shared scenario root (addresses under it are built once below) and the
# files whose content a case rewrites, so a fresh run directory per case always
# answers with that case's data.
ORCA_FIXTURES=$WORK/orca-fixtures
ORCA_DATA=$WORK/orca-data
ORCA_RUN_N=0
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
SCENARIO_WORKERS=
SCENARIO_LIST_FAIL=0
SCENARIO_WORKERS_FAIL=0
SCENARIO_RELEASE=released
# The worktree rm variant a case asks for. It is scene data, not an env var
# handed to close-self.sh: run_close writes the matching before hook (and, for a
# signal, the signal name) into the scenario root. default removes the git
# worktree and branch; fail answers an error and removes nothing; break-log makes
# the close-self log unwritable before answering; signal-HUP / signal-KILL signal
# the caller instead of removing.
RM_VARIANT=default
# The remote-branch cleanup (票 #264) reads the Spec body and its execution
# tickets' comments through gh; the fake gh sits on PATH (so the real one is
# never reached) and answers from GH_FIXTURE when a test sets it up.
GH_LOG=$WORK/gh.log
GH_FIXTURE=$WORK/gh-fixture
PASSED=0
FAILED=0
RUN_EXIT=
TAB_ID=tab-1
PANE=tab-1:leaf-1
HANDLE=
ORCA_EXE=$ORCA_BIN/orca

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

expect_has() {
  text=$1
  name=$2
  file=$3
  if grep -Fq -- "$text" "$file" 2>/dev/null; then
    ok "$name"
  else
    bad "$name" "missing [$text]; $(tail -n 5 "$file" 2>/dev/null)"
  fi
}

expect_without() {
  text=$1
  name=$2
  file=$3
  if grep -Fq -- "$text" "$file" 2>/dev/null; then
    bad "$name" "unexpected [$text]"
  else
    ok "$name"
  fi
}

expect_dir() {
  if [ -d "$1" ]; then ok "$2"; else bad "$2" "missing directory [$1]"; fi
}

expect_no_dir() {
  if [ -d "$1" ]; then bad "$2" "unexpected directory [$1]"; else ok "$2"; fi
}

expect_file() {
  if [ -f "$1" ]; then ok "$2"; else bad "$2" "missing file [$1]"; fi
}

expect_no_file() {
  if [ -f "$1" ]; then bad "$2" "unexpected file [$1]"; else ok "$2"; fi
}

expect_before() { # text1 text2 name file: the first line with text1 comes before the first with text2
  first=$(grep -nF -- "$1" "$4" 2>/dev/null | head -n 1 | cut -d: -f1)
  second=$(grep -nF -- "$2" "$4" 2>/dev/null | head -n 1 | cut -d: -f1)
  if [ -n "$first" ] && [ -n "$second" ] && [ "$first" -lt "$second" ]; then
    ok "$3"
  else
    bad "$3" "[$1] at line [$first], [$2] at line [$second]"
  fi
}

write_orca_fixture() { # file worktreePath [tabId] [leafId]
  node -e '
    const fs = require("fs");
    const [file, worktreePath, tabId, leafId] = process.argv.slice(1);
    const value = {ok: true, result: {terminals: [
      {handle: "term_self", tabId: tabId || "tab-1", leafId: leafId || "leaf-1",
       worktreePath, title: "/implement-spec-split 7"},
      {handle: "term_other", tabId: "tab-2", leafId: "leaf-2",
       worktreePath: "/elsewhere/other-repo", title: "#119 task"}
    ]}};
    fs.writeFileSync(file, JSON.stringify(value));
  ' "$@"
}

write_show_fixture() { # worktreePath [handle]: terminal show --terminal <handle> --json
  node -e '
    const fs = require("fs");
    const [showDir, worktreePath, handle] = process.argv.slice(1);
    const value = {ok: true, result: {terminal: {
      handle: handle || "term_self", tabId: "tab-1", leafId: "leaf-1", worktreePath,
      title: "/implement-spec-split 7", connected: true, orphaned: false}}};
    fs.writeFileSync(showDir + "/" + (handle || "term_self") + ".json", JSON.stringify(value));
  ' "$@"
}

write_progress_fixture() { # file worktreePath
  node -e '
    const fs = require("fs");
    const [file, worktreePath] = process.argv.slice(1);
    const value = {ok: true, result: {terminals: [
      {handle: "term_self", tabId: "tab-1", leafId: "leaf-1",
       worktreeId: "wt-self", worktreePath, title: "/implement-spec-split 7"},
      {handle: "term_prog", tabId: "tab-2", worktreeId: "wt-self", title: "spec-7 t3"},
      {handle: "term_other_wt", tabId: "tab-3", worktreeId: "wt-other", title: "spec-7 t9"}
    ]}};
    fs.writeFileSync(file, JSON.stringify(value));
  ' "$@"
}

write_sidecar() { # runDir name ticket specN ticketWorktree dispatch [released]
  # A sidecar as stage-dispatch.sh wait leaves it: the dispatch recorded, its
  # worker_done with a report that is on disk, in the dispatch dir (outside
  # the worktree).
  node -e '
    const fs = require("fs"), path = require("path");
    const [runDir, name, ticket, specN, ticketWorktree, dispatch, released] = process.argv.slice(1);
    const dir = path.join(runDir, name);
    fs.mkdirSync(dir, {recursive: true});
    const report = path.join(dir, "report.md");
    fs.writeFileSync(report, "# report of " + name + "\n");
    const value = {version: 1, stage: "implementation", role: "implement", ticket: Number(ticket), attempt: 1,
      run_id: "run_spec", run_dir: runDir, form: "interactive", dispatch_dir: dir,
      route: {profile: "claude-glm", model: "glm-5.4", effort: "high"}, started_at: "2026-11-28T00:00:00+0800",
      launcher: "claude-glm", bare: true, bare_note: "lean", brief: path.join(dir, "brief.md"),
      repo: process.env.REPO_PATH, parent_worktree: process.env.SPEC_WORKTREE,
      base_branch: "spec-" + specN, worktree: ticketWorktree, worktree_created: true,
      branch: "spec-" + specN + "-t" + ticket, report_path: report, spec_file: path.join(dir, "spec.md"),
      launch_command: "claude-glm", terminal: "term_" + dispatch, dispatch_id: dispatch, task_id: "task_" + dispatch,
      worker_done: {outcome: "succeeded", report_path: report, message_id: "msg_" + dispatch, received_at: "2026-11-28T01:00:00Z"}};
    if (released) value.released_at = "2026-11-28T02:00:00+0800";
    fs.writeFileSync(path.join(runDir, "dispatch-" + name + ".json"), JSON.stringify(value, null, 2) + "\n");
  ' "$@"
}

write_workers_fixture() { # file [terminal dispatch terminalState]...
  # One page of worker-list --json: a worker per triple, the list covering
  # every Run (scope.source all), no next page.
  node -e '
    const fs = require("fs");
    const [file, ...rest] = process.argv.slice(1);
    const workers = [];
    for (let i = 0; i + 2 < rest.length; i += 3) {
      workers.push({dispatchId: rest[i + 1], taskId: "task_" + rest[i + 1], state: "succeeded",
        liveness: "exited", terminal: rest[i], terminalState: rest[i + 2], workspace: "repo::/elsewhere"});
    }
    fs.writeFileSync(file, JSON.stringify({ok: true, result: {workers, scope: {source: "all"}, nextCursor: null}}));
  ' "$@"
}

write_dispatch_show() { # dispatch state stage
  node -e '
    const fs = require("fs");
    const [showDir, dispatch, state, stage] = process.argv.slice(1);
    fs.writeFileSync(showDir + "/dispatch-" + dispatch + ".json", JSON.stringify({ok: true, result: {
      dispatchId: dispatch, state, stage, liveness: stage === "settled" ? "exited" : "live",
      terminal: "term_" + dispatch, terminalState: "retained"}}));
  ' "$SHOW_DIR" "$@"
}

run_close() { # OUT [arguments]
  out=$1
  shift
  ORCA_RUN_N=$((ORCA_RUN_N + 1))
  ORCA_RUN=$WORK/orca-run-$ORCA_RUN_N
  mkdir -p "$ORCA_RUN" || exit 1
  # Materialise this case's answers. Every run directory is new, so each
  # selector table starts at its first entry; these files pick the variant the
  # case asked for without the fake knowing any suite.
  cp "$SCENARIO_TERMINAL_LIST" "$ORCA_DATA/terminal-list.json"
  if [ "${SCENARIO_LIST_FAIL:-0}" = 1 ]; then
    printf '1\n' > "$ORCA_FIXTURES/terminal/list/default/exit"
    printf '%s\n' 'orca offline' > "$ORCA_FIXTURES/terminal/list/default/stderr"
  else
    printf '0\n' > "$ORCA_FIXTURES/terminal/list/default/exit"
    : > "$ORCA_FIXTURES/terminal/list/default/stderr"
  fi
  if [ -n "${SCENARIO_WORKERS:-}" ]; then
    cp "$SCENARIO_WORKERS" "$ORCA_DATA/workers.json"
    printf '%s\n' "$ORCA_DATA/workers.json" > "$ORCA_FIXTURES/orchestration/worker-list/default/ref"
  else
    printf '%s\n' "$ROOT/scripts/testing/orca-fixtures/worker-list-empty.json" > "$ORCA_FIXTURES/orchestration/worker-list/default/ref"
  fi
  if [ "${SCENARIO_WORKERS_FAIL:-0}" = 1 ]; then
    printf '1\n' > "$ORCA_FIXTURES/orchestration/worker-list/default/exit"
    printf '%s\n' 'orca offline' > "$ORCA_FIXTURES/orchestration/worker-list/default/stderr"
  else
    printf '0\n' > "$ORCA_FIXTURES/orchestration/worker-list/default/exit"
    : > "$ORCA_FIXTURES/orchestration/worker-list/default/stderr"
  fi
  case "${SCENARIO_RELEASE:-released}" in
    refused)
      : > "$ORCA_DATA/release.json"
      printf '%s\n' 'fake orca: dispatch is not settled' > "$ORCA_FIXTURES/orchestration/worker-release/entries/1/stderr"
      printf '1\n' > "$ORCA_FIXTURES/orchestration/worker-release/entries/1/exit"
      ;;
    retained)
      printf '%s\n' '{"ok":true,"result":{"state":"retained","reason":"external_terminal"}}' > "$ORCA_DATA/release.json"
      : > "$ORCA_FIXTURES/orchestration/worker-release/entries/1/stderr"
      printf '0\n' > "$ORCA_FIXTURES/orchestration/worker-release/entries/1/exit"
      ;;
    *)
      printf '%s\n' '{"ok":true,"result":{"state":"released","processAction":"closed_agent_terminal"}}' > "$ORCA_DATA/release.json"
      : > "$ORCA_FIXTURES/orchestration/worker-release/entries/1/stderr"
      printf '0\n' > "$ORCA_FIXTURES/orchestration/worker-release/entries/1/exit"
      ;;
  esac
  # worktree rm: the answer and the before hook both come from scene data this
  # case asks for. A failure entry carries the error and no hook, so nothing is
  # removed; the other variants write the hook (and, for a signal, the signal
  # name) the scenario root reads below.
  if [ "${RM_VARIANT:-default}" = fail ]; then
    : > "$ORCA_DATA/rm.stdout"
    printf '%s\n' 'fake orca: worktree rm failed' > "$ORCA_FIXTURES/worktree/rm/default/stderr"
    printf '1\n' > "$ORCA_FIXTURES/worktree/rm/default/exit"
    rm -f "$ORCA_FIXTURES/worktree/rm/default/before"
  else
    printf '%s\n' '{"ok":true,"result":{"removed":true}}' > "$ORCA_DATA/rm.stdout"
    : > "$ORCA_FIXTURES/worktree/rm/default/stderr"
    printf '0\n' > "$ORCA_FIXTURES/worktree/rm/default/exit"
    case "${RM_VARIANT:-default}" in
      break-log) printf '%s\n' "$WORK/hooks/worktree-rm-break-log.sh" > "$ORCA_FIXTURES/worktree/rm/default/before" ;;
      signal-HUP|signal-KILL)
        printf '%s\n' "${RM_VARIANT#signal-}" > "$ORCA_FIXTURES/rm-signal"
        printf '%s\n' "$WORK/hooks/worktree-rm-signal.sh" > "$ORCA_FIXTURES/worktree/rm/default/before"
        ;;
      *) printf '%s\n' "$WORK/hooks/worktree-rm.sh" > "$ORCA_FIXTURES/worktree/rm/default/before" ;;
    esac
  fi
  env ORCA_TAB_ID="$TAB_ID" ORCA_AGENT_PANE="$PANE" ORCA_TERMINAL_HANDLE="$HANDLE" \
      REPO_PATH="$MAIN" \
      ORCA_CLOSE_LOG="${ORCA_CLOSE_LOG:-}" ORCA_ORDER_LOG="${ORCA_ORDER_LOG:-}" \
      CLOSE_SELF_STAGE_DISPATCH="${CLOSE_SELF_STAGE_DISPATCH:-}" \
      FAKE_ORCA_FIXTURE_DIR="$ORCA_FIXTURES" \
      FAKE_ORCA_RUN_DIR="$ORCA_RUN" \
      FAKE_ORCA_GUARD_LOG="$GUARD_LOG" \
      GH_LOG="$GH_LOG" GH_FIXTURE_DIR="${GH_FIXTURE_DIR:-$GH_FIXTURE}" \
      GH_SUBSUES_FAIL="${GH_SUBSUES_FAIL:-0}" \
      ISS_ORCA="$ORCA_EXE" \
      PATH="$BIN:$PATH" \
      bash "$SCRIPT" "$@" > "$out" 2> "$out.err"
  RUN_EXIT=$?
  ORCA_CALLS=$ORCA_RUN/calls.log
  if [ -f "$ORCA_CALLS" ]; then
    tr '\037' ' ' < "$ORCA_CALLS" > "$CALLS_VIEW"
  else
    rm -f "$CALLS_VIEW"
  fi
}

mkdir -p "$BIN" "$ORCA_BIN" "$SHOW_DIR" "$MAIN" "$ORCA_FIXTURES" "$ORCA_DATA" "$WORK/hooks" "$GH_FIXTURE" || exit 1

# The shared fake Orca (#255) sits outside PATH and is reached only through
# ISS_ORCA; the shared guard is what PATH gets. Both are copied, never edited:
# the answer depends on the argv, the protocol variables and the scenario data
# under $ORCA_FIXTURES, never on which suite is asking.
cp "$ROOT/scripts/testing/fake-orca.sh" "$ORCA_BIN/orca"
chmod +x "$ORCA_BIN/orca"
cp "$ROOT/scripts/testing/guard-orca.sh" "$BIN/orca"
chmod +x "$BIN/orca"

# The scenario root: one address per Orca command close-self.sh and
# stage-dispatch.sh use. Responses that vary per case point at files under
# $ORCA_DATA, rewritten by run_close before each case; a new run directory per
# case restarts every selector queue, so the first entry always answers.
mkdir -p "$ORCA_FIXTURES/terminal/list/default" \
  "$ORCA_FIXTURES/terminal/show/entries/1" "$ORCA_FIXTURES/terminal/show/default" \
  "$ORCA_FIXTURES/terminal/close/default" \
  "$ORCA_FIXTURES/terminal/read/default" \
  "$ORCA_FIXTURES/orchestration/worker-list/default" \
  "$ORCA_FIXTURES/orchestration/worker-show/default" \
  "$ORCA_FIXTURES/orchestration/worker-release/entries/1" \
  "$ORCA_FIXTURES/orchestration/worker-release/default" \
  "$ORCA_FIXTURES/worktree/rm/default"

# The worktree rm hook sources the platform library (platform_ppid, not a
# hand-rolled `ps -o`); the suite writes its path into the scenario root so a
# quoted heredoc hook can still find it.
printf '%s\n' "$ROOT/scripts/lib-platform.sh" > "$ORCA_FIXTURES/platform-lib"

# terminal list: the receipt comes from a ref; a case that wants Orca to fail
# writes a nonzero exit and its stderr into the same entry's files.
printf '%s\n' "$ORCA_DATA/terminal-list.json" > "$ORCA_FIXTURES/terminal/list/default/ref"
printf '0\n' > "$ORCA_FIXTURES/terminal/list/default/exit"
: > "$ORCA_FIXTURES/terminal/list/default/stderr"

# terminal show: picked by --terminal. term_self answers from the show fixture;
# any other handle falls to the default, which is Orca not having it.
printf '%s\n' '--terminal' > "$ORCA_FIXTURES/terminal/show/keys"
printf '%s\n' 'term_self' > "$ORCA_FIXTURES/terminal/show/entries/1/expect-terminal"
printf '%s\n' "$SHOW_DIR/term_self.json" > "$ORCA_FIXTURES/terminal/show/entries/1/ref"
printf '1\n' > "$ORCA_FIXTURES/terminal/show/default/exit"
printf '%s\n' 'fake orca: no such terminal' > "$ORCA_FIXTURES/terminal/show/default/stderr"

# worker list: the page and its failure share one default entry.
printf '%s\n' "$ORCA_DATA/workers.json" > "$ORCA_FIXTURES/orchestration/worker-list/default/ref"
printf '0\n' > "$ORCA_FIXTURES/orchestration/worker-list/default/exit"
: > "$ORCA_FIXTURES/orchestration/worker-list/default/stderr"

# worker show: picked by --dispatch. Two entries per dispatch, because
# stage-dispatch.sh asks once for the settled check and once with --full for the
# model reading; both answer from the same receipt. An unknown dispatch is the
# default, Orca not having it.
printf '%s\n' '--dispatch' > "$ORCA_FIXTURES/orchestration/worker-show/keys"
n=0
for dispatch in ctx_self ctx_t7 ctx_t8 ctx_t9 ctx_t10 ctx_t11 ctx_t12 ctx_t14 ctx_t15 ctx_t20; do
  n=$((n + 1))
  mkdir -p "$ORCA_FIXTURES/orchestration/worker-show/entries/$n"
  printf '%s\n' "$dispatch" > "$ORCA_FIXTURES/orchestration/worker-show/entries/$n/expect-dispatch"
  printf '%s\n' "$SHOW_DIR/dispatch-$dispatch.json" > "$ORCA_FIXTURES/orchestration/worker-show/entries/$n/ref"
  n=$((n + 1))
  mkdir -p "$ORCA_FIXTURES/orchestration/worker-show/entries/$n"
  printf '%s\n' "$dispatch" > "$ORCA_FIXTURES/orchestration/worker-show/entries/$n/expect-dispatch"
  printf '%s\n' "$SHOW_DIR/dispatch-$dispatch.json" > "$ORCA_FIXTURES/orchestration/worker-show/entries/$n/ref"
done
printf '1\n' > "$ORCA_FIXTURES/orchestration/worker-show/default/exit"
printf '%s\n' 'fake orca: no such dispatch' > "$ORCA_FIXTURES/orchestration/worker-show/default/stderr"

# worker release: ctx_self from the mutable release files (released, retained
# or refused); every other dispatch, the Ticket releases, answers released.
printf '%s\n' '--dispatch' > "$ORCA_FIXTURES/orchestration/worker-release/keys"
printf '%s\n' 'ctx_self' > "$ORCA_FIXTURES/orchestration/worker-release/entries/1/expect-dispatch"
printf '%s\n' "$ORCA_DATA/release.json" > "$ORCA_FIXTURES/orchestration/worker-release/entries/1/ref"
printf '0\n' > "$ORCA_FIXTURES/orchestration/worker-release/entries/1/exit"
: > "$ORCA_FIXTURES/orchestration/worker-release/entries/1/stderr"
printf '%s\n' '{"ok":true,"result":{"state":"released","processAction":"closed_agent_terminal"}}' > "$ORCA_DATA/release-ok.json"
printf '%s\n' "$ORCA_DATA/release-ok.json" > "$ORCA_FIXTURES/orchestration/worker-release/default/ref"

# terminal close and worktree rm: the default entry answers; its before hook is
# ticket #190's order check (and, for rm, the git side effect the real Orca
# would make). terminal read has no model in its screen, so stale or absent
# answers are never read as a model.
printf '%s\n' '{"ok":true,"result":{"terminal":{"tail":[]}}}' > "$ORCA_FIXTURES/terminal/read/default/stdout"
printf '%s\n' "$WORK/hooks/terminal-close.sh" > "$ORCA_FIXTURES/terminal/close/default/before"
printf '%s\n' "$ORCA_DATA/rm.stdout" > "$ORCA_FIXTURES/worktree/rm/default/ref"
printf '0\n' > "$ORCA_FIXTURES/worktree/rm/default/exit"
: > "$ORCA_FIXTURES/worktree/rm/default/stderr"
printf '%s\n' "$WORK/hooks/worktree-rm.sh" > "$ORCA_FIXTURES/worktree/rm/default/before"
printf '%s\n' "$WORK/hooks/worker-release.sh" > "$ORCA_FIXTURES/orchestration/worker-release/entries/1/before"
printf '%s\n' "$WORK/hooks/worker-release.sh" > "$ORCA_FIXTURES/orchestration/worker-release/default/before"

# The before hooks. check_close_log is ticket #190's pre-answer check, so
# ORCA_ORDER_LOG keeps the same evidence: it is written before the answer.
cat > "$WORK/hooks/check-close-log.sh" <<'EOF'
check_close_log() { # label required-text
  [ -n "${ORCA_ORDER_LOG:-}" ] || return 0
  if [ -n "${ORCA_CLOSE_LOG:-}" ] && [ -f "$ORCA_CLOSE_LOG" ] &&
     grep -Fq -- "$2" "$ORCA_CLOSE_LOG"; then
    printf '%s log=has\n' "$1" >> "$ORCA_ORDER_LOG"
  else
    printf '%s log=missing\n' "$1" >> "$ORCA_ORDER_LOG"
  fi
}
EOF

cat > "$WORK/hooks/worker-release.sh" <<'EOF'
#!/usr/bin/env bash
set -u
. "$(dirname "$0")/check-close-log.sh"
dispatch=
previous=
for argument in "$@"; do
  [ "$previous" = --dispatch ] && dispatch=$argument
  previous=$argument
done
check_close_log worker-release "close method=worker-release dispatch=$dispatch"
EOF

cat > "$WORK/hooks/terminal-close.sh" <<'EOF'
#!/usr/bin/env bash
set -u
. "$(dirname "$0")/check-close-log.sh"
check_close_log terminal-close "close method=terminal-close"
EOF

# The side effect a successful `worktree rm` makes that the shared fake has
# none of: ticket #190's order check, then deleting the git worktree and its
# branch. Sourced by the default and break-log hooks; worktree-path is argv $4.
cat > "$WORK/hooks/worktree-rm-common.sh" <<'EOF'
rm_side_effects() { # worktree-path
  local path=$1 branch=
  check_close_log worktree-rm "reason=about to run orca worktree rm"
  if [ -d "$path" ]; then branch=$(git -C "$path" symbolic-ref --quiet --short HEAD 2>/dev/null || true); fi
  git -C "$REPO_PATH" worktree remove --force "$path" 2>/dev/null || true
  [ -z "$branch" ] || git -C "$REPO_PATH" branch -D "$branch" >/dev/null 2>&1 || true
}
EOF

cat > "$WORK/hooks/worktree-rm.sh" <<'EOF'
#!/usr/bin/env bash
# Before hook of `worktree rm` (default variant): the order check and the git
# side effect the real Orca would make.
set -u
. "$(dirname "$0")/check-close-log.sh"
. "$(dirname "$0")/worktree-rm-common.sh"
rm_side_effects "${4#path:}"
EOF

cat > "$WORK/hooks/worktree-rm-break-log.sh" <<'EOF'
#!/usr/bin/env bash
# Before hook of `worktree rm` (break-log variant): make the close-self log
# unwritable, then answer with the default side effects.
set -u
. "$(dirname "$0")/check-close-log.sh"
. "$(dirname "$0")/worktree-rm-common.sh"
[ -n "${ORCA_CLOSE_LOG:-}" ] && chmod 444 "$ORCA_CLOSE_LOG" 2>/dev/null || true
rm_side_effects "${4#path:}"
EOF

cat > "$WORK/hooks/worktree-rm-signal.sh" <<'EOF'
#!/usr/bin/env bash
# Before hook of `worktree rm` (signal variant): signal the caller and remove
# nothing; the signal name comes from the scenario root. The fake is this hook's
# parent; its parent is the close-self.sh that made the call. The platform
# library's platform_ppid reads the one process table both walkers use (ps -o is
# not available on Git Bash); the suite writes the library path into the scenario
# root so this quoted heredoc stays unexpanded.
set -u
. "$(cat "$FAKE_ORCA_FIXTURE_DIR/platform-lib")"
signal=$(cat "$FAKE_ORCA_FIXTURE_DIR/rm-signal")
if caller=$(platform_ppid "$PPID") && [ -n "$caller" ]; then
  if kill -s "$signal" "$caller" 2>/dev/null; then
    : > "$FAKE_ORCA_RUN_DIR/signal-sent"
  fi
fi
exit 0
EOF
chmod +x "$WORK/hooks/worker-release.sh" "$WORK/hooks/terminal-close.sh" \
  "$WORK/hooks/worktree-rm.sh" "$WORK/hooks/worktree-rm-break-log.sh" \
  "$WORK/hooks/worktree-rm-signal.sh"

# The fake gh: the reads close-self.sh makes — a Spec's body, its sub-issues and
# a Ticket's comments — answered from GH_FIXTURE_DIR. A missing sub-<n> fixture
# answers "no sub-issues" (exit 0, empty); GH_SUBSUES_FAIL=1 simulates the
# sub-issues read failing. Anything else exits 1 so the real gh is never
# reached. Every call is one line in GH_LOG.
cat > "$BIN/gh" <<'EOF'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >> "${GH_LOG:-/dev/null}"
dir=${GH_FIXTURE_DIR:-}
if [ "${1:-}" = api ]; then
  case "$*" in
    *'/sub_issues'*)
      if [ "${GH_SUBSUES_FAIL:-0}" = 1 ]; then
        printf 'fake gh: sub-issues read failed\n' >&2
        exit 1
      fi
      n=$(printf '%s\n' "$*" | sed -n 's#.*/issues/\([0-9][0-9]*\)/sub_issues.*#\1#p')
      [ -n "$dir" ] && [ -f "$dir/sub-$n" ] && cat "$dir/sub-$n"
      exit 0
      ;;
  esac
  exit 1
fi
if [ "${1:-}" = issue ] && [ "${2:-}" = view ]; then
  n=${3:-}
  case "$*" in
    *comments*)
      [ -n "$dir" ] && [ -f "$dir/issue-$n.comments" ] && cat "$dir/issue-$n.comments"
      exit 0
      ;;
    *body*)
      [ -n "$dir" ] && [ -f "$dir/issue-$n.body" ] || exit 1
      cat "$dir/issue-$n.body"
      exit 0
      ;;
  esac
fi
exit 1
EOF
chmod +x "$BIN/gh"

# A repository with a bare origin, so origin/HEAD and origin/main both exist.
git init --quiet --initial-branch=main "$MAIN"
git -C "$MAIN" config user.name 'Close Self Test'
git -C "$MAIN" config user.email 'close-self@example.invalid'
git -C "$MAIN" config commit.gpgsign false
printf '%s\n' 'test repository' > "$MAIN/README.md"
git -C "$MAIN" add README.md
git -C "$MAIN" commit --quiet -m 'initial commit'
git init --quiet --bare --initial-branch=main "$ORIGIN"
git -C "$MAIN" remote add origin "$ORIGIN"
git -C "$MAIN" push --quiet origin main
git -C "$MAIN" fetch --quiet origin
git -C "$MAIN" remote set-head origin -a

# new_spec_worktree n var: a Spec worktree spec-<n> off origin/main, its
# physical path stored in the named variable
new_spec_worktree() {
  local dir=$WORK/wt-spec-$1
  git -C "$MAIN" worktree add --quiet -b "spec-$1" "$dir" origin/main
  printf -v "$2" '%s' "$(cd "$dir" && pwd -P)"
}

# new_ticket_worktree n m var: a Ticket worktree spec-<n>-t<m> off spec-<n>
new_ticket_worktree() {
  local dir=$WORK/wt-spec-$1-t$2
  git -C "$MAIN" worktree add --quiet -b "spec-$1-t$2" "$dir" "spec-$1"
  printf -v "$3" '%s' "$(cd "$dir" && pwd -P)"
}

# macOS gives /var/... while the scripts compare physical paths: every worktree
# path the scripts compare is the physical one.
new_spec_worktree 101 WT_CLEAN
new_spec_worktree 102 WT_DIRTY
new_spec_worktree 103 WT_UNMERGED
new_spec_worktree 104 WT_MISMATCH
printf '%s\n' 'untracked' > "$WT_DIRTY/untracked.txt"
printf '%s\n' 'feature' > "$WT_UNMERGED/feature.txt"
git -C "$WT_UNMERGED" add feature.txt
git -C "$WT_UNMERGED" commit --quiet -m 'unmerged work'

write_orca_fixture "$WORK/orca-clean.json" "$WT_CLEAN"
write_orca_fixture "$WORK/orca-dirty.json" "$WT_DIRTY"
write_orca_fixture "$WORK/orca-unmerged.json" "$WT_UNMERGED"
write_orca_fixture "$WORK/orca-main.json" "$MAIN"
write_orca_fixture "$WORK/orca-other-tab.json" "$WT_CLEAN" tab-9 leaf-9
write_show_fixture "$SHOW_DIR" "$WT_CLEAN"

# --- usage --------------------------------------------------------------------
run_close "$WORK/no-args.out" --bogus
expect_exit 64 "unknown argument exits 64"
run_close "$WORK/help.out" --help
expect_exit 0 "--help exits 0"
expect_has 'usage:' "--help prints usage" "$WORK/help.out"

# --- outside Orca -------------------------------------------------------------
rm -f "$CALLS_VIEW"
TAB_ID= PANE= HANDLE=
run_close "$WORK/skip.out"
TAB_ID=tab-1 PANE=tab-1:leaf-1
expect_exit 0 "outside Orca exits 0"
expect_has 'skip: not in Orca' "outside Orca prints skip" "$WORK/skip.out"
if [ -e "$CALLS_VIEW" ]; then
  bad "outside Orca calls no orca" "$(cat "$CALLS_VIEW")"
else
  ok "outside Orca calls no orca"
fi
rm -f "$CALLS_VIEW"

# --- ISS_ORCA is the only way to reach orca -----------------------------------
# An `orca` on PATH must not be used when ISS_ORCA names a program that does
# not exist: then this is not an Orca session and nothing is closed.
ORCA_EXE=$WORK/no-such-orca
run_close "$WORK/no-orca.out"
ORCA_EXE=$ORCA_BIN/orca
expect_exit 0 "a missing ISS_ORCA program exits 0"
expect_has 'skip: not in Orca' "a missing ISS_ORCA program prints skip" "$WORK/no-orca.out"
if [ -e "$GUARD_LOG" ]; then
  bad "a missing ISS_ORCA program never falls back to the orca on PATH" "$(cat "$GUARD_LOG")"
else
  ok "a missing ISS_ORCA program never falls back to the orca on PATH"
fi

# --- terminal not found -------------------------------------------------------
SCENARIO_TERMINAL_LIST=$WORK/orca-other-tab.json
run_close "$WORK/notfound.out"
expect_exit 1 "a missing terminal exits 1"
expect_has 'no Orca terminal matches' "a missing terminal warns" "$WORK/notfound.out.err"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json

# Only ORCA_TAB_ID, no ORCA_AGENT_PANE and no inherited handle: a tab id alone
# does not name a pane, nothing can be looked up, and a session that says it is
# in Orca exits 1 instead of skipping.
TAB_ID=tab-1 PANE= HANDLE=
rm -f "$CALLS_VIEW"
run_close "$WORK/tab-only.out"
TAB_ID=tab-1 PANE=tab-1:leaf-1
expect_exit 1 "only ORCA_TAB_ID set exits 1"
expect_has "ORCA_TAB_ID and ORCA_AGENT_PANE do not name a pane, got tab 'tab-1' pane ''" "only ORCA_TAB_ID set says what it got" "$WORK/tab-only.out.err"
expect_without 'terminal close' "only ORCA_TAB_ID set closes nothing" "$CALLS_VIEW"
expect_without 'skip: not in Orca' "only ORCA_TAB_ID set is not read as a session outside Orca" "$WORK/tab-only.out"

# Orca itself failing is said as such, and nothing is closed.
rm -f "$CALLS_VIEW"
SCENARIO_LIST_FAIL=1
run_close "$WORK/orca-down.out"
SCENARIO_LIST_FAIL=0
expect_exit 1 "an Orca that cannot answer exits 1"
expect_has 'orca terminal list failed' "an Orca that cannot answer is reported as such" "$WORK/orca-down.out.err"
expect_has 'orca offline' "an Orca that cannot answer: its message is passed through" "$WORK/orca-down.out.err"
expect_without 'terminal close' "an Orca that cannot answer closes nothing" "$CALLS_VIEW"

# --- default: close only this tab ---------------------------------------------
rm -f "$CALLS_VIEW"
run_close "$WORK/default.out"
expect_exit 0 "default run exits 0"
expect_has 'terminal close --terminal term_self --tab' "default run closes its own tab" "$CALLS_VIEW"
expect_without 'worktree rm' "default run does not remove a worktree" "$CALLS_VIEW"
expect_without '--all' "default run never uses --all" "$CALLS_VIEW"
expect_dir "$WT_CLEAN" "default run keeps the worktree"

# --- the adopted form: no tab variables, the inherited handle (规格 #26) -------
# A session Orca dispatched or adopted may carry neither ORCA_TAB_ID nor
# ORCA_AGENT_PANE. The handle every Orca terminal inherits,
# ORCA_TERMINAL_HANDLE, is asked of Orca with terminal show instead.
rm -f "$CALLS_VIEW"
TAB_ID= PANE= HANDLE=term_self
run_close "$WORK/handle.out"
TAB_ID=tab-1 PANE=tab-1:leaf-1 HANDLE=
expect_exit 0 "with only the inherited handle exits 0"
expect_has 'terminal show --terminal term_self --json' "asks Orca about the inherited handle" "$CALLS_VIEW"
expect_without 'terminal list' "does not list terminals for a handle it already has" "$CALLS_VIEW"
expect_has 'terminal close --terminal term_self --tab' "with only the inherited handle closes its own tab" "$CALLS_VIEW"

rm -f "$CALLS_VIEW"
TAB_ID= PANE= HANDLE=term_self
run_close "$WORK/handle-dry.out" --remove-worktree "$WT_CLEAN" --dry-run
TAB_ID=tab-1 PANE=tab-1:leaf-1 HANDLE=
expect_exit 0 "with only the inherited handle, --remove-worktree --dry-run exits 0"
expect_has "dry-run: orca worktree rm --worktree path:$(platform_native_path "$WT_CLEAN") --force --delete-branch" \
  "the worktree path comes from terminal show" "$WORK/handle-dry.out"

# A tab that Orca no longer lists, with the inherited handle present: the
# handle still resolves, and the session is closed through it.
rm -f "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-other-tab.json
HANDLE=term_self
run_close "$WORK/handle-fallback.out"
HANDLE=
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "a stale pane with a live handle exits 0"
expect_has 'no Orca terminal matches' "a stale pane with a live handle warns about the pane" "$WORK/handle-fallback.out.err"
expect_has 'terminal show --terminal term_self --json' "a stale pane with a live handle asks Orca about the handle" "$CALLS_VIEW"
expect_has 'terminal close --terminal term_self --tab' "a stale pane with a live handle closes its own tab" "$CALLS_VIEW"

# A handle Orca does not have: the session says it is in Orca, so this is an
# error, not a skip.
rm -f "$CALLS_VIEW"
TAB_ID= PANE= HANDLE=term_gone
run_close "$WORK/handle-gone.out"
TAB_ID=tab-1 PANE=tab-1:leaf-1
expect_exit 1 "an inherited handle Orca does not have exits 1"
expect_has 'inherited handle term_gone' "an inherited handle Orca does not have warns" "$WORK/handle-gone.out.err"
expect_without 'skip: not in Orca' "a session that names a terminal is never said to be outside Orca" "$WORK/handle-gone.out"
expect_without 'terminal close' "nothing is closed for a handle Orca does not have" "$CALLS_VIEW"

# --- a session that is an Orca dispatch ends with worker-release (规格 #26) ----
# When the terminal is the agent terminal of a dispatch (worker-list names a
# worker whose terminal is this handle), the session is a worker and is
# released: Orca closes the terminal and archives the transcript. Any other
# case closes the terminal with terminal close --tab.
write_workers_fixture "$WORK/workers-self.json" term_self ctx_self retained
write_dispatch_show ctx_self succeeded settled
rm -f "$CALLS_VIEW"
SCENARIO_WORKERS=$WORK/workers-self.json
run_close "$WORK/dispatch.out"
SCENARIO_WORKERS=
expect_exit 0 "a settled dispatch of this terminal exits 0"
expect_has 'orchestration worker-list --json' "asks Orca for the workers" "$CALLS_VIEW"
expect_has 'orchestration worker-show --dispatch ctx_self --json' "asks Orca whether the dispatch is settled" "$CALLS_VIEW"
expect_has 'orchestration worker-release --dispatch ctx_self --json' "a settled dispatch is released" "$CALLS_VIEW"
expect_without 'terminal close' "a released dispatch needs no terminal close" "$CALLS_VIEW"

rm -f "$CALLS_VIEW"
SCENARIO_WORKERS=$WORK/workers-self.json
run_close "$WORK/dispatch-dry.out" --dry-run
SCENARIO_WORKERS=
expect_exit 0 "a settled dispatch in --dry-run exits 0"
expect_has 'dry-run: orca orchestration worker-release --dispatch ctx_self --json' \
  "--dry-run prints the release" "$WORK/dispatch-dry.out"
expect_without 'worker-release' "--dry-run releases nothing" "$CALLS_VIEW"
expect_without 'terminal close' "--dry-run closes nothing" "$CALLS_VIEW"

# A dispatch that is not settled (no worker_done yet): Orca refuses a release,
# so the terminal is closed and Orca releases the dispatch once it is gone.
write_dispatch_show ctx_self running working
rm -f "$CALLS_VIEW"
SCENARIO_WORKERS=$WORK/workers-self.json
run_close "$WORK/dispatch-running.out"
SCENARIO_WORKERS=
expect_exit 0 "a running dispatch of this terminal exits 0"
expect_has 'orchestration worker-show --dispatch ctx_self --json' "asks Orca whether the dispatch is settled" "$CALLS_VIEW"
expect_without 'worker-release' "a running dispatch is not released" "$CALLS_VIEW"
expect_has 'not settled' "a running dispatch is said to be not settled" "$WORK/dispatch-running.out.err"
expect_has 'terminal close --terminal term_self --tab' "a running dispatch closes its terminal instead" "$CALLS_VIEW"

# A release Orca refuses, or one that retains the terminal (a terminal the
# caller opened itself): the terminal is closed all the same.
write_dispatch_show ctx_self succeeded settled
rm -f "$CALLS_VIEW"
SCENARIO_WORKERS=$WORK/workers-self.json SCENARIO_RELEASE=refused
run_close "$WORK/dispatch-refused.out"
SCENARIO_WORKERS= SCENARIO_RELEASE=released
expect_exit 0 "a refused release exits 0"
expect_has 'orchestration worker-release --dispatch ctx_self --json' "the release was tried" "$CALLS_VIEW"
expect_has 'did not release' "the refused release is reported" "$WORK/dispatch-refused.out.err"
expect_has 'terminal close --terminal term_self --tab' "a refused release closes the terminal instead" "$CALLS_VIEW"

rm -f "$CALLS_VIEW"
SCENARIO_WORKERS=$WORK/workers-self.json SCENARIO_RELEASE=retained
run_close "$WORK/dispatch-retained.out"
SCENARIO_WORKERS= SCENARIO_RELEASE=released
expect_exit 0 "a retained terminal exits 0"
expect_has 'orchestration worker-release --dispatch ctx_self --json' "the release was tried" "$CALLS_VIEW"
expect_has 'terminal close --terminal term_self --tab' "a terminal Orca retained is closed here" "$CALLS_VIEW"

# A worker-list Orca cannot answer, a worker whose terminal is another's, or a
# worker Orca already released: none of them is this session, which is closed
# as a plain terminal.
rm -f "$CALLS_VIEW"
SCENARIO_WORKERS_FAIL=1
run_close "$WORK/dispatch-orca-down.out"
SCENARIO_WORKERS_FAIL=0
expect_exit 0 "a failing worker-list exits 0"
expect_has 'worker-list failed' "a failing worker-list is reported" "$WORK/dispatch-orca-down.out.err"
expect_has 'terminal close --terminal term_self --tab' "a failing worker-list still closes the terminal" "$CALLS_VIEW"

write_workers_fixture "$WORK/workers-others.json" term_other ctx_other retained term_self ctx_old released
rm -f "$CALLS_VIEW"
SCENARIO_WORKERS=$WORK/workers-others.json
run_close "$WORK/dispatch-others.out"
SCENARIO_WORKERS=
expect_exit 0 "other workers in the list exit 0"
expect_without 'worker-release' "another terminal's worker is not released" "$CALLS_VIEW"
expect_without 'worker-show' "a released worker of this terminal is not this session" "$CALLS_VIEW"
expect_has 'terminal close --terminal term_self --tab' "only this terminal is closed" "$CALLS_VIEW"

# --- --remove-worktree matches, dirty -----------------------------------------
rm -f "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-dirty.json
run_close "$WORK/dirty.out" --remove-worktree "$WT_DIRTY"
expect_exit 0 "dirty worktree exits 0"
expect_has 'terminal close --terminal term_self --tab' "dirty worktree only closes the tab" "$CALLS_VIEW"
expect_without 'worktree rm' "dirty worktree is not removed" "$CALLS_VIEW"
expect_has 'uncommitted' "dirty worktree explains why" "$WORK/dirty.out.err"
expect_dir "$WT_DIRTY" "dirty worktree still exists"

# --- --remove-worktree matches, unmerged --------------------------------------
rm -f "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-unmerged.json
run_close "$WORK/unmerged.out" --remove-worktree "$WT_UNMERGED"
expect_exit 0 "unmerged worktree exits 0"
expect_has 'terminal close --terminal term_self --tab' "unmerged worktree only closes the tab" "$CALLS_VIEW"
expect_without 'worktree rm' "unmerged worktree is not removed" "$CALLS_VIEW"
expect_has 'not merged' "unmerged worktree explains why" "$WORK/unmerged.out.err"
expect_dir "$WT_UNMERGED" "unmerged worktree still exists"

# --- --remove-worktree pointing at the main worktree --------------------------
rm -f "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-main.json
run_close "$WORK/keep-main.out" --remove-worktree "$MAIN"
expect_exit 0 "pointing at the main worktree exits 0"
expect_has 'main worktree' "pointing at the main worktree warns" "$WORK/keep-main.out.err"
expect_has 'terminal close --terminal term_self --tab' "pointing at the main worktree still closes its own tab" "$CALLS_VIEW"
expect_without 'worktree rm' "pointing at the main worktree removes nothing" "$CALLS_VIEW"
expect_dir "$MAIN" "the main worktree still exists"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json

# --- --dry-run ----------------------------------------------------------------
rm -f "$CALLS_VIEW"
run_close "$WORK/dry.out" --remove-worktree "$WT_CLEAN" --dry-run
expect_exit 0 "--dry-run exits 0"
expect_has "dry-run: orca worktree rm --worktree path:$(platform_native_path "$WT_CLEAN") --force --delete-branch" \
  "--dry-run prints the worktree removal" "$WORK/dry.out"
expect_without 'worktree rm --worktree' "--dry-run executes no worktree removal" "$CALLS_VIEW"
expect_without 'terminal close' "--dry-run executes no terminal close" "$CALLS_VIEW"
expect_dir "$WT_CLEAN" "--dry-run keeps the worktree"

rm -f "$CALLS_VIEW"
run_close "$WORK/dry-default.out" --dry-run
expect_exit 0 "--dry-run without --remove-worktree exits 0"
expect_has 'dry-run: orca terminal close --terminal term_self --tab' \
  "--dry-run prints the terminal close" "$WORK/dry-default.out"
expect_without 'terminal close --terminal' "--dry-run executes no terminal close by default" "$CALLS_VIEW"

# --- progress tabs are no longer close-self's business (规格 #26) --------------
# progress-tab.sh is retired by 规格 #26: close-self.sh neither runs it nor
# closes any progress tab, not even the ones of this very worktree. Only this
# session's own tab is closed.
write_progress_fixture "$WORK/orca-progress.json" "$WT_CLEAN"
rm -f "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-progress.json
run_close "$WORK/progress.out"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "with progress tabs in the worktree exits 0"
expect_has 'terminal close --terminal term_self --tab' "closes its own tab" "$CALLS_VIEW"
expect_without 'terminal close --terminal term_prog --tab' "does not close the worktree's progress tab" "$CALLS_VIEW"
expect_without 'terminal close --terminal term_other_wt --tab' "does not close another worktree's progress tab" "$CALLS_VIEW"

rm -f "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-progress.json
run_close "$WORK/progress-dry.out" --dry-run
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "with progress tabs in --dry-run exits 0"
expect_has 'dry-run: orca terminal close --terminal term_self --tab' \
  "--dry-run still prints its own close" "$WORK/progress-dry.out"
expect_without 'term_prog' "--dry-run prints no progress tab close" "$WORK/progress-dry.out"
expect_without 'terminal close --terminal' "--dry-run executes no close" "$CALLS_VIEW"

# --- Tickets before the Spec (规格 #26, US20) -----------------------------------
# The sidecars of the Spec's run directory name the Ticket worktrees that are
# left; each goes through stage-dispatch.sh release (worker-release, terminal
# close, worktree rm --delete-branch) before the Spec worktree itself, so that
# removing the parent orphans nothing.

new_spec_worktree 105 WT_A
new_ticket_worktree 105 7 WT_TA
write_orca_fixture "$WORK/orca-a.json" "$WT_A"
write_show_fixture "$SHOW_DIR" "$WT_A"
write_sidecar "$WORK/run-a" implement-7 7 105 "$WT_TA" ctx_t7
write_dispatch_show ctx_t7 succeeded settled
rm -f "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-a.json
SPEC_WORKTREE=$WT_A run_close "$WORK/tickets.out" --run-dir "$WORK/run-a" --remove-worktree "$WT_A"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "a Spec with one merged, settled Ticket exits 0"
expect_has 'orchestration worker-release --dispatch ctx_t7 --json' "the Ticket's worker is released" "$CALLS_VIEW"
expect_has 'terminal close --terminal term_ctx_t7 --tab' "the Ticket's terminal is closed" "$CALLS_VIEW"
expect_has "worktree rm --worktree path:$(platform_native_path "$WT_TA") --force --delete-branch" "the Ticket worktree is removed with its branch" "$CALLS_VIEW"
expect_has "worktree rm --worktree path:$(platform_native_path "$WT_A") --force --delete-branch" "the Spec worktree is removed with its branch" "$CALLS_VIEW"
expect_before "worktree rm --worktree path:$(platform_native_path "$WT_TA") --force --delete-branch" \
  "worktree rm --worktree path:$(platform_native_path "$WT_A") --force --delete-branch" "the Ticket worktree goes before the Spec worktree" "$CALLS_VIEW"
expect_no_dir "$WT_TA" "the Ticket worktree is gone"
if git -C "$MAIN" show-ref --verify --quiet refs/heads/spec-105-t7; then
  bad "the Ticket branch is gone" "branch spec-105-t7 still exists"
else
  ok "the Ticket branch is gone"
fi
expect_no_dir "$WT_A" "the Spec worktree is gone"
if git -C "$MAIN" show-ref --verify --quiet refs/heads/spec-105; then
  bad "the Spec branch is gone" "branch spec-105 still exists"
else
  ok "the Spec branch is gone"
fi
expect_has 'released_at' "the sidecar records the release" "$WORK/run-a/dispatch-implement-7.json"
expect_has 'released ctx_t7' "the release is reported on stdout" "$WORK/tickets.out"

# The same in --dry-run: every step printed, nothing done.
new_spec_worktree 106 WT_B
new_ticket_worktree 106 8 WT_TB
write_orca_fixture "$WORK/orca-b.json" "$WT_B"
write_show_fixture "$SHOW_DIR" "$WT_B"
write_sidecar "$WORK/run-b" implement-8 8 106 "$WT_TB" ctx_t8
write_dispatch_show ctx_t8 succeeded settled
rm -f "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-b.json
run_close "$WORK/tickets-dry.out" --run-dir "$WORK/run-b" --remove-worktree "$WT_B" --dry-run
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "Tickets first in --dry-run exits 0"
expect_has "dry-run: stage-dispatch.sh release --sidecar $(platform_win_path "$WORK/run-b/dispatch-implement-8.json")" \
  "--dry-run prints the Ticket release" "$WORK/tickets-dry.out"
expect_has "path:$(platform_native_path "$WT_TB") --force --delete-branch" "--dry-run names the Ticket worktree and its branch" "$WORK/tickets-dry.out"
expect_has "dry-run: orca worktree rm --worktree path:$(platform_native_path "$WT_B") --force --delete-branch" \
  "--dry-run prints the Spec worktree removal after it" "$WORK/tickets-dry.out"
expect_without 'worktree rm --worktree' "--dry-run removes no Ticket worktree" "$CALLS_VIEW"
expect_without 'worker-release' "--dry-run releases no worker" "$CALLS_VIEW"
expect_dir "$WT_TB" "--dry-run keeps the Ticket worktree"
expect_dir "$WT_B" "--dry-run keeps the Spec worktree"
expect_without 'released_at' "--dry-run leaves the sidecar alone" "$WORK/run-b/dispatch-implement-8.json"

# A Ticket whose worker is not done is not released, and the Spec worktree it
# hangs under stays too (removing the parent would orphan it).
new_spec_worktree 107 WT_C
new_ticket_worktree 107 9 WT_TC
write_orca_fixture "$WORK/orca-c.json" "$WT_C"
write_show_fixture "$SHOW_DIR" "$WT_C"
write_sidecar "$WORK/run-c" implement-9 9 107 "$WT_TC" ctx_t9
write_dispatch_show ctx_t9 running working
rm -f "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-c.json
run_close "$WORK/ticket-running.out" --run-dir "$WORK/run-c" --remove-worktree "$WT_C"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "a Spec with a running Ticket worker exits 0"
expect_has 'orchestration worker-show --dispatch ctx_t9 --json' "the Ticket's worker is asked about" "$CALLS_VIEW"
expect_without 'worker-release' "a running Ticket worker is not released" "$CALLS_VIEW"
expect_without 'worktree rm' "nothing is removed while a Ticket worker runs" "$CALLS_VIEW"
expect_has 'release refused' "the refused release is reported" "$WORK/ticket-running.out.err"
expect_has 'not merged, or a worker not done' "the Spec worktree is said to be kept for the Ticket" "$WORK/ticket-running.out.err"
expect_has 'terminal close --terminal term_self --tab' "the session still closes its own tab" "$CALLS_VIEW"
expect_dir "$WT_TC" "the Ticket worktree stays"
expect_dir "$WT_C" "the Spec worktree stays"

# A Ticket branch with unmerged work is kept without asking Orca at all.
new_spec_worktree 108 WT_D
new_ticket_worktree 108 10 WT_TD
printf '%s\n' 'ticket work' > "$WT_TD/ticket.txt"
git -C "$WT_TD" add ticket.txt
git -C "$WT_TD" commit --quiet -m 'ticket 10 work'
write_orca_fixture "$WORK/orca-d.json" "$WT_D"
write_show_fixture "$SHOW_DIR" "$WT_D"
write_sidecar "$WORK/run-d" implement-10 10 108 "$WT_TD" ctx_t10
write_dispatch_show ctx_t10 succeeded settled
rm -f "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-d.json
run_close "$WORK/ticket-unmerged.out" --run-dir "$WORK/run-d" --remove-worktree "$WT_D"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "a Spec with an unmerged Ticket exits 0"
expect_without 'worker-show' "an unmerged Ticket is not asked of Orca" "$CALLS_VIEW"
expect_without 'worktree rm' "an unmerged Ticket worktree is not removed" "$CALLS_VIEW"
expect_has 'keeping Ticket worktree' "the unmerged Ticket is said to be kept" "$WORK/ticket-unmerged.out.err"
expect_has 'spec-108-t10 is not merged into spec-108' "the reason names the branch" "$WORK/ticket-unmerged.out.err"
expect_dir "$WT_TD" "the unmerged Ticket worktree stays"
expect_dir "$WT_D" "the Spec worktree stays with it"

# A dirty Ticket worktree is kept the same way.
new_spec_worktree 110 WT_F
new_ticket_worktree 110 12 WT_TF
printf '%s\n' 'untracked' > "$WT_TF/untracked.txt"
write_orca_fixture "$WORK/orca-f.json" "$WT_F"
write_show_fixture "$SHOW_DIR" "$WT_F"
write_sidecar "$WORK/run-f" implement-12 12 110 "$WT_TF" ctx_t12
write_dispatch_show ctx_t12 succeeded settled
rm -f "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-f.json
run_close "$WORK/ticket-dirty.out" --run-dir "$WORK/run-f" --remove-worktree "$WT_F"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "a Spec with a dirty Ticket exits 0"
expect_without 'worktree rm' "a dirty Ticket worktree is not removed" "$CALLS_VIEW"
expect_has 'uncommitted or untracked changes' "the dirty Ticket is said to be kept" "$WORK/ticket-dirty.out.err"
expect_dir "$WT_TF" "the dirty Ticket worktree stays"
expect_dir "$WT_F" "the Spec worktree stays with it"

# A sidecar whose base_branch is empty (an older dispatch, or one that never
# recorded it): the base is taken from the branch and the Ticket is released as
# usual. The sidecar's row is split on the unit separator, so the empty column
# keeps its place.
new_spec_worktree 111 WT_G
new_ticket_worktree 111 14 WT_TG
write_orca_fixture "$WORK/orca-g.json" "$WT_G"
write_show_fixture "$SHOW_DIR" "$WT_G"
write_sidecar "$WORK/run-h" implement-14 14 111 "$WT_TG" ctx_t14
write_dispatch_show ctx_t14 succeeded settled
node -e '
  const fs = require("fs");
  const [file] = process.argv.slice(1);
  const value = JSON.parse(fs.readFileSync(file, "utf8"));
  value.base_branch = "";
  fs.writeFileSync(file, JSON.stringify(value, null, 2) + "\n");
' "$WORK/run-h/dispatch-implement-14.json"
rm -f "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-g.json
run_close "$WORK/ticket-no-base.out" --run-dir "$WORK/run-h" --remove-worktree "$WT_G"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "a sidecar without base_branch exits 0"
expect_has "worktree rm --worktree path:$(platform_native_path "$WT_TG") --force --delete-branch" "a Ticket without base_branch is released, the base taken from its branch" "$CALLS_VIEW"
expect_no_dir "$WT_TG" "the Ticket worktree without base_branch is gone"
expect_has "worktree rm --worktree path:$(platform_native_path "$WT_G") --force --delete-branch" "the Spec worktree goes after it" "$CALLS_VIEW"

# A sidecar whose branch is empty cannot be checked for a merge: the Ticket is
# kept. (With a tab between the columns, read folded the empty one away, base
# slid into branch's place and the check became base against itself: the Ticket
# was released unchecked.)
new_spec_worktree 112 WT_H
new_ticket_worktree 112 15 WT_TH
write_orca_fixture "$WORK/orca-h.json" "$WT_H"
write_show_fixture "$SHOW_DIR" "$WT_H"
write_sidecar "$WORK/run-i" implement-15 15 112 "$WT_TH" ctx_t15
write_dispatch_show ctx_t15 succeeded settled
node -e '
  const fs = require("fs");
  const [file] = process.argv.slice(1);
  const value = JSON.parse(fs.readFileSync(file, "utf8"));
  value.branch = "";
  fs.writeFileSync(file, JSON.stringify(value, null, 2) + "\n");
' "$WORK/run-i/dispatch-implement-15.json"
rm -f "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-h.json
run_close "$WORK/ticket-no-branch.out" --run-dir "$WORK/run-i" --remove-worktree "$WT_H"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "a sidecar without a branch exits 0"
expect_without "worktree rm --worktree path:$(platform_native_path "$WT_TH")" "a Ticket without a branch is not released unchecked" "$CALLS_VIEW"
expect_has 'not merged into spec-112' "the reason names the base it could not check against" "$WORK/ticket-no-branch.out.err"
expect_dir "$WT_TH" "the Ticket worktree without a branch stays"
expect_dir "$WT_H" "the Spec worktree stays with it"

# After parking the caller passes no --remove-worktree: the Spec worktree
# keeps the unlanded work, while a merged, settled Ticket is still released.
new_spec_worktree 109 WT_E
new_ticket_worktree 109 11 WT_TE
write_orca_fixture "$WORK/orca-e.json" "$WT_E"
write_show_fixture "$SHOW_DIR" "$WT_E"
write_sidecar "$WORK/run-e" implement-11 11 109 "$WT_TE" ctx_t11
write_dispatch_show ctx_t11 succeeded settled
rm -f "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-e.json
run_close "$WORK/parking.out" --run-dir "$WORK/run-e"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "after parking exits 0"
expect_has "worktree rm --worktree path:$(platform_native_path "$WT_TE") --force --delete-branch" "a merged Ticket is released after parking too" "$CALLS_VIEW"
expect_without "worktree rm --worktree path:$(platform_native_path "$WT_E") --force" "the Spec worktree is not removed after parking" "$CALLS_VIEW"
expect_has 'terminal close --terminal term_self --tab' "after parking the session closes its own tab" "$CALLS_VIEW"
expect_dir "$WT_E" "the Spec worktree stays after parking"

# A sidecar already released is left alone.
rm -f "$CALLS_VIEW"
SPEC_WORKTREE=$WT_CLEAN write_sidecar "$WORK/run-g" implement-13 13 101 "$WORK/wt-spec-101-t13" ctx_t13 released
run_close "$WORK/ticket-released.out" --run-dir "$WORK/run-g"
expect_exit 0 "a released Ticket sidecar exits 0"
expect_without 'worker-show' "a released Ticket is not asked of Orca" "$CALLS_VIEW"
expect_without 'worktree rm' "a released Ticket removes nothing" "$CALLS_VIEW"
expect_has 'terminal close --terminal term_self --tab' "still closes its own tab" "$CALLS_VIEW"

# A Ticket worktree of the Spec that no sidecar names still counts: the Spec
# worktree is kept, since removing it would orphan that child.
new_ticket_worktree 101 99 WT_T99
rm -f "$CALLS_VIEW"
run_close "$WORK/ticket-unknown.out" --run-dir "$WORK/run-g" --remove-worktree "$WT_CLEAN" --dry-run
expect_exit 0 "a Spec with an unrecorded Ticket worktree exits 0"
expect_without "dry-run: orca worktree rm --worktree path:$(platform_native_path "$WT_CLEAN")" \
  "the Spec worktree is not even printed for removal while a Ticket worktree is left" "$WORK/ticket-unknown.out"
expect_has "$(platform_native_path "$WT_T99")" "the left Ticket worktree is named" "$WORK/ticket-unknown.out.err"
expect_has 'not merged, or a worker not done' "the Spec worktree is said to be kept for it" "$WORK/ticket-unknown.out.err"
git -C "$MAIN" worktree remove --force "$WT_T99"
git -C "$MAIN" branch -D spec-101-t99 >/dev/null 2>&1

# A run directory that does not exist releases nothing and says so.
rm -f "$CALLS_VIEW"
run_close "$WORK/run-dir-missing.out" --run-dir "$WORK/no-such-run-dir" --remove-worktree "$WT_CLEAN" --dry-run
expect_exit 0 "a missing run directory exits 0"
expect_has 'run directory' "a missing run directory is reported" "$WORK/run-dir-missing.out.err"
expect_has "dry-run: orca worktree rm --worktree path:$(platform_native_path "$WT_CLEAN") --force --delete-branch" \
  "a missing run directory does not stop the Spec worktree removal" "$WORK/run-dir-missing.out"

# --- what close-self leaves in its log (票 #190; 规格 #189) --------------------
# close-self.sh appends one record per exit branch to
# <Spec Run root>/close-self.log before it closes the terminal: mode, exit key,
# reason, path, the orca_wt it got from Orca (the worktreePath, verbatim) and
# the normalised path_norm, plus rc when a command ran. Nothing is logged with
# --dry-run or without --run-dir; a log it cannot write only warns. The records
# are diagnosis: no delete decision reads them.

RUN_LOG=$WORK/run-log
mkdir -p "$RUN_LOG"
RUN_LOG2=$WORK/run-log-2
mkdir -p "$RUN_LOG2"

# A parked close: mode=park, exit=park, with the close method logged before the
# terminal is closed.
rm -f "$RUN_LOG/close-self.log"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
run_close "$WORK/log-park.out" --run-dir "$RUN_LOG"
expect_exit 0 "logging: a parked close exits 0"
expect_has 'mode=park exit=park' "logging: a parked close records mode=park exit=park" "$RUN_LOG/close-self.log"
expect_has 'close method=terminal-close dispatch=none' "logging: a parked close records the close method" "$RUN_LOG/close-self.log"

# Append, never truncate: a second close adds a second record.
run_close "$WORK/log-park2.out" --run-dir "$RUN_LOG"
count=$(grep -cF -- 'exit=park' "$RUN_LOG/close-self.log" 2>/dev/null || true)
[ "$count" -eq 2 ] && ok "logging: a second close appends instead of clearing the first" ||
  bad "logging: a second close appends instead of clearing the first" "exit=park count=$count"

# --dry-run writes no log, and a close without --run-dir neither writes nor warns.
rm -f "$RUN_LOG2/close-self.log"
run_close "$WORK/log-dry.out" --run-dir "$RUN_LOG2" --dry-run
expect_exit 0 "logging: --dry-run exits 0"
if [ -e "$RUN_LOG2/close-self.log" ]; then
  bad "logging: --dry-run writes no log" "log file exists"
else
  ok "logging: --dry-run writes no log"
fi
run_close "$WORK/log-none.out"
expect_exit 0 "logging: a close without --run-dir exits 0"
expect_without 'close-self log' "logging: a close without --run-dir writes no log and does not warn" "$WORK/log-none.out.err"

# A Spec Run root that is missing: one warn on stderr, the same exit code, and
# the terminal still closed.
rm -f "$CALLS_VIEW"
run_close "$WORK/log-missing-root.out" --run-dir "$WORK/no-such-root"
expect_exit 0 "logging: a missing run root keeps the exit code"
expect_has 'could not write the close-self log' "logging: a missing run root warns on stderr" "$WORK/log-missing-root.out.err"
expect_has 'terminal close --terminal term_self --tab' "logging: a missing run root still closes the terminal" "$CALLS_VIEW"

# The exit-key closed set, one record each ------------------------------------

# cannot_compare: Orca's worktreePath is empty, so orca_wt is empty while
# path_norm still names the normalised --remove-worktree path (assumption (i)).
new_spec_worktree 120 WT_LOG_CC
write_orca_fixture "$WORK/orca-empty-wt.json" ""
rm -f "$RUN_LOG/close-self.log" "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-empty-wt.json
run_close "$WORK/log-cannot.out" --run-dir "$RUN_LOG" --remove-worktree "$WT_LOG_CC"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "logging: an empty worktreePath exits 0"
expect_has 'mode=landing exit=cannot_compare' "logging: cannot_compare records its branch" "$RUN_LOG/close-self.log"
expect_has "orca_wt= path_norm=$WT_LOG_CC" "logging: cannot_compare keeps an empty orca_wt and the normalised path" "$RUN_LOG/close-self.log"
expect_dir "$WT_LOG_CC" "logging: cannot_compare removes nothing"

# main_checkout_guard: the path is the main worktree.
rm -f "$RUN_LOG/close-self.log" "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-main.json
run_close "$WORK/log-main.out" --run-dir "$RUN_LOG" --remove-worktree "$MAIN"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "logging: the main worktree exits 0"
expect_has 'mode=landing exit=main_checkout_guard' "logging: the main worktree guard is recorded" "$RUN_LOG/close-self.log"

# dirty and not_merged: the worktree is kept, only the terminal closes.
rm -f "$RUN_LOG/close-self.log"
SCENARIO_TERMINAL_LIST=$WORK/orca-dirty.json
run_close "$WORK/log-dirty.out" --run-dir "$RUN_LOG" --remove-worktree "$WT_DIRTY"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_has 'mode=landing exit=dirty' "logging: a dirty worktree is recorded as dirty" "$RUN_LOG/close-self.log"
expect_has 'uncommitted or untracked changes' "logging: the dirty reason is recorded" "$RUN_LOG/close-self.log"

rm -f "$RUN_LOG/close-self.log"
SCENARIO_TERMINAL_LIST=$WORK/orca-unmerged.json
run_close "$WORK/log-unmerged.out" --run-dir "$RUN_LOG" --remove-worktree "$WT_UNMERGED"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_has 'mode=landing exit=not_merged' "logging: an unmerged worktree is recorded as not_merged" "$RUN_LOG/close-self.log"

# ticket_warn and ticket_worktree_left from the earlier Ticket runs: a kept
# dirty/unmerged Ticket is a ticket_warn record, and the kept Spec worktree a
# ticket_worktree_left one.
expect_has 'exit=ticket_warn' "logging: a dirty Ticket is recorded as ticket_warn" "$WORK/run-f/close-self.log"
expect_has 'exit=ticket_warn' "logging: an unmerged Ticket is recorded as ticket_warn" "$WORK/run-d/close-self.log"
expect_has 'exit=ticket_worktree_left' "logging: the Spec worktree kept for it is recorded" "$WORK/run-f/close-self.log"

# A stage-dispatch.sh release that fails: ticket_warn with rc, then the Spec
# worktree kept as ticket_worktree_left.
new_spec_worktree 127 WT_LOG_TW
new_ticket_worktree 127 20 WT_LOG_TW_T
write_orca_fixture "$WORK/orca-log-tw.json" "$WT_LOG_TW"
write_show_fixture "$SHOW_DIR" "$WT_LOG_TW"
write_sidecar "$WORK/run-tw" implement-20 20 127 "$WT_LOG_TW_T" ctx_t20
write_dispatch_show ctx_t20 succeeded settled
cat > "$WORK/stage-release-fail.sh" <<'EOS'
#!/usr/bin/env bash
exit 1
EOS
chmod +x "$WORK/stage-release-fail.sh"
rm -f "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-log-tw.json
CLOSE_SELF_STAGE_DISPATCH=$WORK/stage-release-fail.sh
run_close "$WORK/log-ticket-release-fail.out" --run-dir "$WORK/run-tw" --remove-worktree "$WT_LOG_TW"
CLOSE_SELF_STAGE_DISPATCH=
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "logging: a failed Ticket release exits 0"
expect_has 'exit=ticket_warn reason=stage-dispatch.sh release exited 1' \
  "logging: a failed Ticket release is a ticket_warn record with rc" "$WORK/run-tw/close-self.log"
expect_has 'exit=ticket_worktree_left' "logging: the Spec worktree kept for it is recorded" "$WORK/run-tw/close-self.log"
expect_dir "$WT_LOG_TW_T" "logging: a failed Ticket release keeps the Ticket worktree"

# plain_git_remove: a path that is not this terminal's worktree.
new_spec_worktree 128 WT_LOG_PG
rm -f "$RUN_LOG/close-self.log" "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
run_close "$WORK/log-plain.out" --run-dir "$RUN_LOG" --remove-worktree "$WT_LOG_PG"
expect_exit 0 "logging: a plain git removal exits 0"
expect_has 'mode=landing exit=plain_git_remove' "logging: a plain git removal is recorded" "$RUN_LOG/close-self.log"
expect_no_dir "$WT_LOG_PG" "logging: the plain git removal removed the worktree"

# plain_git_remove records the real exit codes of both git commands, not 0/1: a
# dirty worktree makes `git worktree remove` fail with 128, and the branch it
# still holds makes `git branch -d` fail with 1; each real code reaches the log.
new_spec_worktree 140 WT_LOG_PGFAIL
printf '%s\n' 'untracked' > "$WT_LOG_PGFAIL/untracked.txt"
rm -f "$RUN_LOG/close-self.log" "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
run_close "$WORK/log-plainfail.out" --run-dir "$RUN_LOG" --remove-worktree "$WT_LOG_PGFAIL"
expect_exit 0 "logging: a failed plain git removal exits 0"
expect_has 'mode=landing exit=plain_git_remove' "logging: a failed plain git removal is recorded" "$RUN_LOG/close-self.log"
expect_has 'rc=128' "logging: the failed git worktree remove records its real exit code" "$RUN_LOG/close-self.log"
expect_has 'branch -d rc=1' "logging: the failed git branch -d records its real exit code" "$RUN_LOG/close-self.log"
expect_dir "$WT_LOG_PGFAIL" "logging: a failed plain git removal leaves the worktree"

# no_terminal: a session that names a terminal Orca does not list, and one run
# where Orca itself is not installed.
rm -f "$RUN_LOG/close-self.log" "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-other-tab.json
run_close "$WORK/log-noterm.out" --run-dir "$RUN_LOG"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 1 "logging: a named but missing terminal exits 1"
expect_has 'mode=park exit=no_terminal' "logging: a missing terminal is recorded as no_terminal" "$RUN_LOG/close-self.log"

rm -f "$RUN_LOG/close-self.log"
ORCA_EXE=$WORK/no-such-orca
run_close "$WORK/log-no-orca.out" --run-dir "$RUN_LOG"
ORCA_EXE=$ORCA_BIN/orca
expect_exit 0 "logging: a missing Orca exits 0"
expect_has 'exit=no_terminal' "logging: a missing Orca is recorded as no_terminal" "$RUN_LOG/close-self.log"

# A session outside Orca (no inherited handle, no terminal found) that names
# --remove-worktree is still an exit: it writes no_terminal after the land check,
# so that landing record is never read as the last exit and misnamed.
new_spec_worktree 133 WT_LOG_OUTSIDE
TAB_ID= PANE= HANDLE=
rm -f "$RUN_LOG/close-self.log" "$CALLS_VIEW"
run_close "$WORK/log-outside.out" --run-dir "$RUN_LOG" --remove-worktree "$WT_LOG_OUTSIDE"
TAB_ID=tab-1 PANE=tab-1:leaf-1
expect_exit 0 "logging: the outside-Orca early exit keeps exit 0"
expect_has 'mode=landing land=' "logging: the outside-Orca early exit still writes the land check first" "$RUN_LOG/close-self.log"
expect_has 'mode=landing exit=no_terminal' "logging: the outside-Orca early exit is recorded as no_terminal" "$RUN_LOG/close-self.log"
last_exit=$(grep ' exit=' "$RUN_LOG/close-self.log" 2>/dev/null | tail -n 1)
case "$last_exit" in
  *'exit=no_terminal'*) ok "logging: the land line is not mistaken for the last exit" ;;
  *) bad "logging: the land line is not mistaken for the last exit" "$last_exit" ;;
esac

# bad_path_arg: a --remove-worktree path that cannot be resolved.
mkdir -p "$WORK/noread-dir"
chmod 000 "$WORK/noread-dir"
rm -f "$RUN_LOG/close-self.log"
run_close "$WORK/log-badpath.out" --run-dir "$RUN_LOG" --remove-worktree "$WORK/noread-dir"
chmod u+rwx "$WORK/noread-dir"
expect_exit 1 "logging: an unresolvable --remove-worktree path exits 1"
expect_has 'mode=landing exit=bad_path_arg' "logging: an unresolvable path is recorded as bad_path_arg" "$RUN_LOG/close-self.log"

# The rm branch: the about-to-rm record (path and dispatch id) is written before
# orca worktree rm runs, its output and exit code follow.
new_spec_worktree 121 WT_LOG_RM
write_orca_fixture "$WORK/orca-log-rm.json" "$WT_LOG_RM"
rm -f "$RUN_LOG/close-self.log" "$WORK/order-rm.log" "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-log-rm.json
ORCA_ORDER_LOG=$WORK/order-rm.log ORCA_CLOSE_LOG=$RUN_LOG/close-self.log
run_close "$WORK/log-rm.out" --run-dir "$RUN_LOG" --remove-worktree "$WT_LOG_RM"
ORCA_ORDER_LOG= ORCA_CLOSE_LOG=
expect_exit 0 "logging: a clean merged rm exits 0"
expect_has 'mode=landing exit=rm' "logging: the rm branch is recorded" "$RUN_LOG/close-self.log"
expect_has 'reason=about to run orca worktree rm (dispatch none)' \
  "logging: the about-to-rm record names the dispatch (none here)" "$RUN_LOG/close-self.log"
expect_has "path=$WT_LOG_RM" "logging: the about-to-rm record names the path" "$RUN_LOG/close-self.log"
expect_has 'rc=0' "logging: the rm branch records the exit code" "$RUN_LOG/close-self.log"
expect_has 'worktree-rm log=has' "logging: the log already holds the about-to-rm record when orca worktree rm is called" "$WORK/order-rm.log"
expect_has 'terminal-close log=has' "logging: the log already holds the close method when terminal close is called" "$WORK/order-rm.log"
expect_no_dir "$WT_LOG_RM" "logging: the rm branch removes the worktree"

# A failing orca worktree rm: its exit code and stderr (prefixed) reach the log,
# and the exit code is passed through unchanged.
new_spec_worktree 122 WT_LOG_RMFAIL
write_orca_fixture "$WORK/orca-log-rmfail.json" "$WT_LOG_RMFAIL"
rm -f "$RUN_LOG/close-self.log" "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-log-rmfail.json
RM_VARIANT=fail
run_close "$WORK/log-rmfail.out" --run-dir "$RUN_LOG" --remove-worktree "$WT_LOG_RMFAIL"
RM_VARIANT=default
expect_exit 1 "logging: a failed rm passes its exit code through"
expect_has 'rc=1' "logging: the failed rm records its exit code" "$RUN_LOG/close-self.log"
expect_has 'stderr: fake orca: worktree rm failed' "logging: the failed rm's stderr is recorded with a prefix" "$RUN_LOG/close-self.log"
expect_has 'terminal close --terminal term_self --tab' "logging: a failed rm still closes the terminal" "$CALLS_VIEW"
expect_dir "$WT_LOG_RMFAIL" "logging: a failed rm leaves the worktree"

# A log that stops being writable while orca worktree rm runs: the stream
# sub-shells write without warning, so the failure is reported exactly once,
# the exit code is unchanged, and the terminal still closes.
new_spec_worktree 134 WT_LOG_BREAK
write_orca_fixture "$WORK/orca-log-break.json" "$WT_LOG_BREAK"
rm -f "$RUN_LOG/close-self.log" "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-log-break.json
ORCA_CLOSE_LOG=$RUN_LOG/close-self.log RM_VARIANT=break-log
run_close "$WORK/log-break.out" --run-dir "$RUN_LOG" --remove-worktree "$WT_LOG_BREAK"
ORCA_CLOSE_LOG= RM_VARIANT=default
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "logging: an unwritable log does not change the exit code"
expect_has 'terminal close --terminal term_self --tab' "logging: an unwritable log still closes the terminal" "$CALLS_VIEW"
warn_count=$(grep -cF 'could not write the close-self log' "$WORK/log-break.out.err" 2>/dev/null || true)
[ "$warn_count" = 1 ] && ok "logging: an unwritable log warns exactly once" ||
  bad "logging: an unwritable log warns exactly once" "count=${warn_count:-none}"

# A HUP during the removal: ignored, so the script survives and writes rc; a
# SIGKILL cannot be caught, but the about-to-rm record is already on disk.
new_spec_worktree 123 WT_LOG_HUP
write_orca_fixture "$WORK/orca-log-hup.json" "$WT_LOG_HUP"
rm -f "$RUN_LOG/close-self.log"
SCENARIO_TERMINAL_LIST=$WORK/orca-log-hup.json
RM_VARIANT=signal-HUP
run_close "$WORK/log-rm-hup.out" --run-dir "$RUN_LOG" --remove-worktree "$WT_LOG_HUP"
RM_VARIANT=default
expect_exit 0 "logging: a HUP during the removal is survived"
expect_file "$ORCA_RUN/signal-sent" "logging: the HUP was actually sent to the caller"
expect_has 'reason=about to run orca worktree rm (dispatch none)' "logging: the about-to-rm record survives a HUP" "$RUN_LOG/close-self.log"
expect_has 'rc=0' "logging: after a HUP the rm exit code is written" "$RUN_LOG/close-self.log"

new_spec_worktree 124 WT_LOG_KILL
write_orca_fixture "$WORK/orca-log-kill.json" "$WT_LOG_KILL"
rm -f "$RUN_LOG/close-self.log"
SCENARIO_TERMINAL_LIST=$WORK/orca-log-kill.json
RM_VARIANT=signal-KILL
run_close "$WORK/log-rm-kill.out" --run-dir "$RUN_LOG" --remove-worktree "$WT_LOG_KILL"
RM_VARIANT=default
expect_file "$ORCA_RUN/signal-sent" "logging: the SIGKILL was actually sent to the caller"
expect_has 'reason=about to run orca worktree rm (dispatch none)' \
  "logging: the about-to-rm record is on disk after a SIGKILL" "$RUN_LOG/close-self.log"

# The close method (worker-release, with the dispatch and whether it is
# settled) is recorded before Orca is asked to release it.
RUN_REL=$WORK/run-log-release
mkdir -p "$RUN_REL"
rm -f "$WORK/order-release.log"
SCENARIO_WORKERS=$WORK/workers-self.json
write_dispatch_show ctx_self succeeded settled
ORCA_ORDER_LOG=$WORK/order-release.log ORCA_CLOSE_LOG=$RUN_REL/close-self.log
run_close "$WORK/log-release.out" --run-dir "$RUN_REL"
ORCA_ORDER_LOG= ORCA_CLOSE_LOG= SCENARIO_WORKERS=
expect_exit 0 "logging: a settled dispatch close exits 0"
expect_has 'close method=worker-release dispatch=ctx_self settled=1' \
  "logging: the worker-release close method is recorded" "$RUN_REL/close-self.log"
expect_has 'worker-release log=has' \
  "logging: the close method is already in the log when Orca is asked to release" "$WORK/order-release.log"

# --- --remove-worktree does not match this terminal ---------------------------
rm -f "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-main.json
run_close "$WORK/mismatch.out" --remove-worktree "$WT_MISMATCH"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "mismatching path exits 0"
expect_has 'terminal close --terminal term_self --tab' "mismatching path closes only its own tab" "$CALLS_VIEW"
expect_without 'worktree rm' "mismatching path does not call orca worktree rm" "$CALLS_VIEW"
expect_without '--all' "mismatching path never uses --all" "$CALLS_VIEW"
expect_no_dir "$WT_MISMATCH" "mismatching path removes the worktree with git"
if git -C "$MAIN" show-ref --verify --quiet refs/heads/spec-104; then
  bad "mismatching path deletes the merged branch" "branch spec-104 still exists"
else
  ok "mismatching path deletes the merged branch"
fi

# --- --remove-worktree matches, clean and merged ------------------------------
rm -f "$CALLS_VIEW"
run_close "$WORK/removed.out" --remove-worktree "$WT_CLEAN"
expect_exit 0 "matching clean merged worktree exits 0"
expect_has "worktree rm --worktree path:$(platform_native_path "$WT_CLEAN") --force --delete-branch" \
  "matching clean merged worktree is removed through orca" "$CALLS_VIEW"
expect_without '--all' "worktree removal never uses --all" "$CALLS_VIEW"
expect_no_dir "$WT_CLEAN" "matching clean merged worktree is gone"
if git -C "$MAIN" show-ref --verify --quiet refs/heads/spec-101; then
  bad "matching clean merged worktree takes its branch along" "branch spec-101 still exists"
else
  ok "matching clean merged worktree takes its branch along"
fi
# Orca ends the session with the removal; were the terminal still there
# afterwards (the fake Orca closes nothing), the only thing that may follow is
# this session's own close.
rm=$(grep -nF 'worktree rm' "$CALLS_VIEW" | head -n 1 | cut -d: -f1)
last=$(wc -l < "$CALLS_VIEW" | tr -d ' ')
if [ "$last" -eq "$((rm + 1))" ] && tail -n 1 "$CALLS_VIEW" | grep -Fq -- 'terminal close --terminal term_self --tab'; then
  ok "nothing but this session's own close follows the worktree removal"
else
  bad "nothing but this session's own close follows the worktree removal" "rm at $rm of $last lines: $(tail -n 2 "$CALLS_VIEW")"
fi

# --- the temporary landing worktree is checked, never deleted (票 #191; 规格 #189)
# A close with --remove-worktree (mode=landing) is a Run that went through steps
# 9.2/9.3, which land in <repo parent>/<repo>-wt/land-<n> and remove it in 9.3.
# close-self looks once whether that worktree is still there and records the
# result in the same log: land=leftover|removed|unknown, land_path=<path>,
# land_n=<n>. It only looks: the leftover worktree stays. A parked close (no
# --remove-worktree) never went through 9.3 and records no land line.

RUN_LAND=$WORK/run-log-land
RUN_PARK=$WORK/run-log-park
mkdir -p "$RUN_LAND" "$RUN_PARK"
LAND_PARENT=$WORK/main-wt

# A leftover land worktree: the detached worktree 9.2 creates is still there
# when the close runs. It is recorded with its path and left exactly as it is.
new_spec_worktree 130 WT_LOG_LAND
git -C "$MAIN" worktree add --quiet --detach "$LAND_PARENT/land-130" origin/main
write_orca_fixture "$WORK/orca-land-left.json" "$WT_LOG_LAND"
rm -f "$RUN_LAND/close-self.log" "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-land-left.json
run_close "$WORK/log-land-left.out" --run-dir "$RUN_LAND" --remove-worktree "$WT_LOG_LAND"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "land: a landing close with land-130 left exits 0"
expect_has "mode=landing land=leftover land_path=$(platform_native_path "$LAND_PARENT/land-130") land_n=130" \
  "land: a leftover land-<n> is recorded with its path" "$RUN_LAND/close-self.log"
expect_dir "$LAND_PARENT/land-130" "land: the leftover land-<n> worktree is left untouched"
expect_without "worktree rm --worktree path:$(platform_native_path "$LAND_PARENT/land-130")" \
  "land: the leftover land-<n> worktree is never removed" "$CALLS_VIEW"
expect_no_dir "$WT_LOG_LAND" "land: the Spec worktree itself is still removed"

# A land worktree 9.3 already removed: recorded as removed, still naming where
# it would have been.
new_spec_worktree 131 WT_LOG_LAND_GONE
write_orca_fixture "$WORK/orca-land-gone.json" "$WT_LOG_LAND_GONE"
rm -f "$RUN_LAND/close-self.log" "$CALLS_VIEW"
SCENARIO_TERMINAL_LIST=$WORK/orca-land-gone.json
run_close "$WORK/log-land-gone.out" --run-dir "$RUN_LAND" --remove-worktree "$WT_LOG_LAND_GONE"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "land: a landing close after 9.3 removed land-131 exits 0"
expect_has "land=removed land_path=$(platform_native_path "$LAND_PARENT/land-131") land_n=131" \
  "land: a land-<n> already gone is recorded as removed" "$RUN_LAND/close-self.log"

# <n> cannot be had: the --remove-worktree path is a detached worktree, so no
# spec-<n> branch names it. The close records land=unknown instead of skipping.
git -C "$MAIN" worktree add --quiet --detach "$WORK/wt-land-detached" origin/main
write_orca_fixture "$WORK/orca-land-detached.json" "$WORK/wt-land-detached"
rm -f "$RUN_LAND/close-self.log"
SCENARIO_TERMINAL_LIST=$WORK/orca-land-detached.json
run_close "$WORK/log-land-nobranch.out" --run-dir "$RUN_LAND" --remove-worktree "$WORK/wt-land-detached"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "land: a detached --remove-worktree path exits 0"
expect_has 'land=unknown' "land: a path with no spec-<n> branch records land=unknown" "$RUN_LAND/close-self.log"
expect_has 'is not spec-<n>' "land: the unknown record says why <n> could not be had" "$RUN_LAND/close-self.log"

# The main worktree path cannot be had either: the --remove-worktree path is
# not a git worktree at all. Still a record, still land=unknown.
mkdir -p "$WORK/plain-land-dir"
rm -f "$RUN_LAND/close-self.log"
run_close "$WORK/log-land-nomain.out" --run-dir "$RUN_LAND" --remove-worktree "$WORK/plain-land-dir"
expect_exit 0 "land: a non-git --remove-worktree path exits 0"
expect_has 'land=unknown' "land: a path without a main worktree records land=unknown" "$RUN_LAND/close-self.log"
expect_has 'could not read the main worktree' "land: the unknown record says the main worktree could not be read" "$RUN_LAND/close-self.log"

# A parked close (no --remove-worktree) never went through 9.3: no land line.
rm -f "$RUN_PARK/close-self.log"
run_close "$WORK/log-land-park.out" --run-dir "$RUN_PARK"
expect_exit 0 "land: a parked close exits 0"
expect_without 'land=' "land: a parked close records no land-<n> line" "$RUN_PARK/close-self.log"

# --- the remote integration branch at landing (规格 #252, 票 #264) -------------
# A landing close deletes origin/spec-<n> only when this mechanism pushed it —
# an evidence comment on one of the Spec's execution tickets — and its commits
# are already in origin/main, with a non-force `git push origin --delete`. A
# historical remote branch without an evidence comment and a branch not yet in
# main are left alone; a failed delete is reported and changes nothing else.
RUN_RM=$WORK/run-log-remote
mkdir -p "$RUN_RM"

# 1. Evidenced and in main: deleted.
new_spec_worktree 201 WT_RMC
git -C "$WT_RMC" push --quiet origin spec-201
printf '规格 #201\n\n实现票：#501\n' > "$GH_FIXTURE/issue-201.body"
printf '## 平台 CI 证据（执行票 #501）\n- 三态结论：green（退出码 0）\n' > "$GH_FIXTURE/issue-501.comments"
write_orca_fixture "$WORK/orca-rmc.json" "$WT_RMC"
rm -f "$GH_LOG" "$RUN_RM/close-self.log"
SCENARIO_TERMINAL_LIST=$WORK/orca-rmc.json
run_close "$WORK/rm-evidence.out" --run-dir "$RUN_RM" --remove-worktree "$WT_RMC"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "remote: a landing close with an evidenced remote branch exits 0"
if git -C "$ORIGIN" rev-parse --verify --quiet refs/heads/spec-201 >/dev/null; then
  bad "remote: the evidenced remote branch already in main is deleted" "refs/heads/spec-201 still exists"
else
  ok "remote: the evidenced remote branch already in main is deleted"
fi
expect_has 'remote_branch=deleted spec=201' "remote: the delete is recorded in the close log" "$RUN_RM/close-self.log"
expect_has 'issue view 201 --json body' "remote: the spec body is read to find its execution tickets" "$GH_LOG"
expect_has 'issue view 501 --json comments' "remote: the execution ticket's comments are read" "$GH_LOG"

# 2. No evidence comment: a historical leftover remote branch is not touched.
new_spec_worktree 202 WT_RMK
git -C "$WT_RMK" push --quiet origin spec-202
printf '规格 #202\n\n实现票：#502\n' > "$GH_FIXTURE/issue-202.body"
printf '普通评论，没有平台 CI 证据\n' > "$GH_FIXTURE/issue-502.comments"
write_orca_fixture "$WORK/orca-rmk.json" "$WT_RMK"
rm -f "$RUN_RM/close-self.log"
SCENARIO_TERMINAL_LIST=$WORK/orca-rmk.json
run_close "$WORK/rm-noevidence.out" --run-dir "$RUN_RM" --remove-worktree "$WT_RMK"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "remote: a historical branch without evidence lands cleanly"
if git -C "$ORIGIN" rev-parse --verify --quiet refs/heads/spec-202 >/dev/null; then
  ok "remote: a historical remote branch without evidence is not touched"
else
  bad "remote: a historical remote branch without evidence is not touched" "refs/heads/spec-202 was deleted"
fi
expect_has 'remote_branch=kept spec=202' "remote: the untouched branch is recorded" "$RUN_RM/close-self.log"
expect_has 'no-evidence-comment' "remote: the record says the evidence comment is missing" "$RUN_RM/close-self.log"

# 3. Evidenced but not yet in main: kept.
new_spec_worktree 203 WT_RMNC
git -C "$WT_RMNC" push --quiet origin spec-203
printf '规格 #203\n\n实现票：#503\n' > "$GH_FIXTURE/issue-203.body"
printf '## 平台 CI 证据（执行票 #503）\n' > "$GH_FIXTURE/issue-503.comments"
OTHER=$WORK/rm-other
git clone --quiet "$ORIGIN" "$OTHER" 2>/dev/null
git -C "$OTHER" config user.name other
git -C "$OTHER" config user.email other@example.invalid
( cd "$OTHER" && git checkout --quiet spec-203 && printf 'unlanded\n' > unlanded.txt &&
  git add unlanded.txt && git commit --quiet -m unlanded && git push --quiet origin spec-203 )
write_orca_fixture "$WORK/orca-rmnc.json" "$WT_RMNC"
rm -f "$RUN_RM/close-self.log"
SCENARIO_TERMINAL_LIST=$WORK/orca-rmnc.json
run_close "$WORK/rm-notinmain.out" --run-dir "$RUN_RM" --remove-worktree "$WT_RMNC"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "remote: an evidenced branch not in main lands cleanly"
if git -C "$ORIGIN" rev-parse --verify --quiet refs/heads/spec-203 >/dev/null; then
  ok "remote: a remote branch not yet in main is kept"
else
  bad "remote: a remote branch not yet in main is kept" "refs/heads/spec-203 was deleted"
fi
expect_has 'remote_branch=kept spec=203' "remote: the not-in-main keep is recorded" "$RUN_RM/close-self.log"
expect_has 'not-in-main' "remote: the record says the branch is not in main" "$RUN_RM/close-self.log"

# 4. --dry-run prints the non-force delete and runs it nowhere.
new_spec_worktree 205 WT_RMD
git -C "$WT_RMD" push --quiet origin spec-205
printf '规格 #205\n\n实现票：#505\n' > "$GH_FIXTURE/issue-205.body"
printf '## 平台 CI 证据（执行票 #505）\n' > "$GH_FIXTURE/issue-505.comments"
write_orca_fixture "$WORK/orca-rmd.json" "$WT_RMD"
SCENARIO_TERMINAL_LIST=$WORK/orca-rmd.json
run_close "$WORK/rm-dry.out" --remove-worktree "$WT_RMD" --dry-run
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "remote: --dry-run exits 0"
expect_has "dry-run: git -C $WT_RMD push origin --delete spec-205" \
  "remote: --dry-run prints the non-force delete" "$WORK/rm-dry.out"
if git -C "$ORIGIN" rev-parse --verify --quiet refs/heads/spec-205 >/dev/null; then
  ok "remote: --dry-run deletes nothing"
else
  bad "remote: --dry-run deletes nothing" "refs/heads/spec-205 was deleted"
fi

# 5. A failed delete is reported, not swallowed, and the landing still exits 0.
new_spec_worktree 204 WT_RMF
git -C "$WT_RMF" push --quiet origin spec-204
printf '规格 #204\n\n实现票：#504\n' > "$GH_FIXTURE/issue-204.body"
printf '## 平台 CI 证据（执行票 #504）\n' > "$GH_FIXTURE/issue-504.comments"
cat > "$ORIGIN/hooks/pre-receive" <<'EOF'
#!/bin/sh
# The delete-failure case: reject every ref update.
exit 1
EOF
chmod +x "$ORIGIN/hooks/pre-receive"
write_orca_fixture "$WORK/orca-rmf.json" "$WT_RMF"
rm -f "$RUN_RM/close-self.log"
SCENARIO_TERMINAL_LIST=$WORK/orca-rmf.json
run_close "$WORK/rm-fail.out" --run-dir "$RUN_RM" --remove-worktree "$WT_RMF"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
rm -f "$ORIGIN/hooks/pre-receive"
expect_exit 0 "remote: a failed delete still lands (exit 0)"
expect_has 'could not delete origin/spec-204' "remote: the failed delete is reported" "$WORK/rm-fail.out.err"
if git -C "$ORIGIN" rev-parse --verify --quiet refs/heads/spec-204 >/dev/null; then
  ok "remote: a failed delete leaves the remote branch"
else
  bad "remote: a failed delete leaves the remote branch" "refs/heads/spec-204 is gone"
fi
expect_has 'remote_branch=failed spec=204' "remote: the failed delete is recorded in the close log" "$RUN_RM/close-self.log"

# 6. A Spec whose execution tickets are native sub-issues (no `实现票：` line): a
# sub-issue with an evidence comment is found and the branch deleted.
new_spec_worktree 206 WT_RMS1
git -C "$WT_RMS1" push --quiet origin spec-206
printf '规格 #206\n' > "$GH_FIXTURE/issue-206.body"
printf '560\n' > "$GH_FIXTURE/sub-206"
printf '## 平台 CI 证据（执行票 #560）\n' > "$GH_FIXTURE/issue-560.comments"
write_orca_fixture "$WORK/orca-rms1.json" "$WT_RMS1"
rm -f "$GH_LOG" "$RUN_RM/close-self.log"
SCENARIO_TERMINAL_LIST=$WORK/orca-rms1.json
run_close "$WORK/rm-sub-evidence.out" --run-dir "$RUN_RM" --remove-worktree "$WT_RMS1"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "remote: a sub-issue-only spec lands cleanly"
if git -C "$ORIGIN" rev-parse --verify --quiet refs/heads/spec-206 >/dev/null; then
  bad "remote: a sub-issue with evidence deletes the branch" "refs/heads/spec-206 still exists"
else
  ok "remote: a sub-issue with evidence deletes the branch"
fi
expect_has 'remote_branch=deleted spec=206' "remote: the sub-issue delete is recorded" "$RUN_RM/close-self.log"
expect_has 'sub_issues' "remote: the spec's sub-issues are read" "$GH_LOG"
expect_has 'issue view 560 --json comments' "remote: the sub-issue's comments are read" "$GH_LOG"

# 7. A sub-issue without an evidence comment: the branch is kept.
new_spec_worktree 207 WT_RMS2
git -C "$WT_RMS2" push --quiet origin spec-207
printf '规格 #207\n' > "$GH_FIXTURE/issue-207.body"
printf '570\n' > "$GH_FIXTURE/sub-207"
printf '普通评论，没有平台 CI 证据\n' > "$GH_FIXTURE/issue-570.comments"
write_orca_fixture "$WORK/orca-rms2.json" "$WT_RMS2"
rm -f "$RUN_RM/close-self.log"
SCENARIO_TERMINAL_LIST=$WORK/orca-rms2.json
run_close "$WORK/rm-sub-noevidence.out" --run-dir "$RUN_RM" --remove-worktree "$WT_RMS2"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "remote: a sub-issue without evidence lands cleanly"
if git -C "$ORIGIN" rev-parse --verify --quiet refs/heads/spec-207 >/dev/null; then
  ok "remote: a sub-issue without evidence keeps the branch"
else
  bad "remote: a sub-issue without evidence keeps the branch" "refs/heads/spec-207 was deleted"
fi
expect_has 'remote_branch=kept spec=207' "remote: the sub-issue keep is recorded" "$RUN_RM/close-self.log"
expect_has 'no-evidence-comment' "remote: the sub-issue keep says the evidence comment is missing" "$RUN_RM/close-self.log"

# 8. The sub-issues read failing keeps the branch, records the reason, and does
# not abort the close.
new_spec_worktree 208 WT_RMS3
git -C "$WT_RMS3" push --quiet origin spec-208
printf '规格 #208\n' > "$GH_FIXTURE/issue-208.body"
write_orca_fixture "$WORK/orca-rms3.json" "$WT_RMS3"
rm -f "$RUN_RM/close-self.log"
SCENARIO_TERMINAL_LIST=$WORK/orca-rms3.json
GH_SUBSUES_FAIL=1 run_close "$WORK/rm-sub-fail.out" --run-dir "$RUN_RM" --remove-worktree "$WT_RMS3"
SCENARIO_TERMINAL_LIST=$WORK/orca-clean.json
expect_exit 0 "remote: an unreadable sub-issue list still lands (exit 0)"
if git -C "$ORIGIN" rev-parse --verify --quiet refs/heads/spec-208 >/dev/null; then
  ok "remote: an unreadable sub-issue list keeps the branch"
else
  bad "remote: an unreadable sub-issue list keeps the branch" "refs/heads/spec-208 was deleted"
fi
expect_has 'remote_branch=kept spec=208' "remote: the unreadable sub-issue keep is recorded" "$RUN_RM/close-self.log"
expect_has 'subissues-unreadable' "remote: the record says the sub-issues could not be read" "$RUN_RM/close-self.log"

# --- the orca on PATH was never used ------------------------------------------
if [ -s "$GUARD_LOG" ]; then
  bad "orca on PATH is never called" "$(cat "$GUARD_LOG")"
else
  ok "orca on PATH is never called"
fi

printf '\n%d passed, %d failed\n' "$PASSED" "$FAILED"
printf 'CLOSE_SELF_COUNT=%d\n' "$PASSED"
[ "$FAILED" -eq 0 ] || printf 'CLOSE_SELF_FAILED=%d\n' "$FAILED"
[ "$FAILED" -eq 0 ]

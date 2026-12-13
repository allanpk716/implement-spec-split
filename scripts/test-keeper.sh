#!/usr/bin/env bash
# Isolated fake-dependency tests for scripts/keeper.sh.
# No network, no Orca, no launchd: gh, claim.sh, launch-wave.sh and lock.sh are
# fakes injected through PATH and KEEPER_* environment variables. Orca is the
# shared fake (scripts/testing/fake-orca.sh) outside PATH, named by ISS_ORCA
# (the one Orca replacement variable). What it answers -- repo list, the
# worker-list pages (`--cursor` picks the page), worker-show (`--dispatch`
# picks the receipt) and the one action, terminal close -- is scenario data
# under a per-case scenario root. Every call lands in the fake's one call log;
# the assertions below filter that log by its leading command rather than
# reading a query log and an action log apart. The shared guard `orca` on the
# tests' PATH refuses every call and logs any it gets, so a keeper.sh that stops
# going through ISS_ORCA fails here instead of quietly reading the real Orca.

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT=$ROOT/scripts/keeper.sh
# shellcheck source=lib-platform.sh
source "$ROOT/scripts/lib-platform.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/keeper-test.XXXXXX")
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT

BIN=$WORK/bin
# The shared fake orca lives outside PATH on purpose: keeper.sh must reach Orca
# only through ISS_ORCA, never through an `orca` that happens to be on PATH.
ORCA_BIN=$WORK/orca-bin
# The guard's own log; `orca` on the tests' PATH is the shared refusing guard,
# and every case asserts at the end that it was never called.
ORCA_GUARD_LOG=$WORK/orca-guard.log
# The unified call log rendered for the assertions: one line per call, its argv
# words space-joined, plus the two filtered views the old query/action
# assertions read (lines whose leading command is orchestration / terminal).
ORCA_VIEW=$WORK/orca-calls.txt
ORCA_ACTIONS=$WORK/orca-actions.txt
ORCA_QUERIES=$WORK/orca-queries.txt
REPO_PATH=$WORK/repo
WT=$WORK/wt/spec-19
# Paths handed to keeper's node code (the Orca registry, claims, worker
# workspaces) are native; off Windows that is the path unchanged.
REPO_PATH_NATIVE=$(platform_native_path "$REPO_PATH")
WT_NATIVE=$(platform_native_path "$WT")
# The actions.log a --state run_keeper round writes beside $WORK/home (the
# keeper's default log directory): the failure-loudness cases read it.
ACTIONS_LOG=$WORK/home/.local/state/implement-spec-split/actions.log
PASSED=0
FAILED=0
RUN_EXIT=

record() {
  status=$1
  name=$2
  detail=${3:-}
  if [ "$status" = PASS ]; then
    printf 'PASS %s\n' "$name"
    PASSED=$((PASSED + 1))
  else
    printf 'FAIL %s%s\n' "$name" "${detail:+: $detail}"
    FAILED=$((FAILED + 1))
  fi
}

expect_exit() {
  expected=$1
  name=$2
  if [ "$RUN_EXIT" -eq "$expected" ]; then
    record PASS "$name"
  else
    record FAIL "$name" "exit=$RUN_EXIT, expected=$expected"
  fi
}

expect_has() { # text name file
  if grep -Fq -- "$1" "$3" 2>/dev/null; then
    record PASS "$2"
  else
    record FAIL "$2" "missing [$1]; $(tail -n 5 "$3" 2>/dev/null)"
  fi
}

expect_without() { # text name file
  if grep -Fq -- "$1" "$3" 2>/dev/null; then
    record FAIL "$2" "unexpected [$1]"
  else
    record PASS "$2"
  fi
}

expect_count() { # pattern expected name file
  actual=$(grep -Fc -- "$1" "$4" 2>/dev/null || true)
  if [ "$actual" -eq "$2" ]; then
    record PASS "$3"
  else
    record FAIL "$3" "count=$actual, expected=$2"
  fi
}

expect_same() { # expected actual name
  if [ "$1" = "$2" ]; then
    record PASS "$3"
  else
    record FAIL "$3" "got [$2], expected [$1]"
  fi
}

expect_file() {
  if [ -e "$1" ]; then record PASS "$2"; else record FAIL "$2" "missing [$1]"; fi
}

expect_no_file() {
  if [ -e "$1" ]; then record FAIL "$2" "unexpected [$1]"; else record PASS "$2"; fi
}

epoch_iso() { # offset seconds -> ISO 8601 with Z
  OFFSET=$1 node -e 'process.stdout.write(new Date(Date.now() + Number(process.env.OFFSET) * 1000).toISOString())'
}

epoch_at() { # offset seconds -> epoch seconds
  OFFSET=$1 node -e 'process.stdout.write(String(Math.floor(Date.now() / 1000) + Number(process.env.OFFSET)))'
}

set_mtime() { # path epoch-seconds
  MTIME_FILE=$1 MTIME_EPOCH=$2 node -e '
    const fs = require("fs");
    const when = Number(process.env.MTIME_EPOCH);
    fs.utimesSync(process.env.MTIME_FILE, when, when);
  '
}

encoded_path() { # same encoding keeper.sh uses for ~/.claude/projects
  printf '%s' "$1" | sed 's#[^A-Za-z0-9]#-#g'
}

mkdir -p "$BIN" "$ORCA_BIN" "$WORK/home" "$WORK/projects" "$WORK/runs" "$WORK/codex-runs" \
  "$WORK/launch-state" "$WT" 2>/dev/null || exit 1

git init -q "$REPO_PATH" 2>/dev/null || exit 1
git -C "$REPO_PATH" -c user.email=keeper@test -c user.name=keeper \
  commit -q --allow-empty -m init 2>/dev/null || exit 1

# --- fakes -------------------------------------------------------------------

cat >"$BIN/gh" <<'EOF'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >>"$GH_LOG"
case "${1:-}" in
  issue)
    cat "$FIXTURE_DIR/issues.json"
    exit 0
    ;;
  api)
    if [ -f "$FIXTURE_DIR/gh-fail" ]; then
      printf 'gh: rate limited\n' >&2
      exit 1
    fi
    n=$(printf '%s' "$2" | sed -E 's#.*/issues/([0-9]+)/comments#\1#')
    file="$FIXTURE_DIR/comments-$n.json"
    if [ -f "$file" ]; then cat "$file"; else printf '[]'; fi
    exit 0
    ;;
esac
printf 'fake gh: unexpected arguments: %s\n' "$*" >&2
exit 2
EOF

# The shared fake orca (#255): one file every workflow suite installs outside
# PATH and names through ISS_ORCA. Its answers come only from the case's
# scenario root (FAKE_ORCA_FIXTURE_DIR) and its one call log and queue live in
# the case's run directory (FAKE_ORCA_RUN_DIR), both replaced by new_fixture.
cp "$ROOT/scripts/testing/fake-orca.sh" "$ORCA_BIN/orca"

cat >"$BIN/claim.sh" <<'EOF'
#!/usr/bin/env bash
set -u
command=${1:-}
spec=${2:-}
case "$command" in
  status)
    line=$(awk -F'\t' -v n="$spec" '$1 == n { line = $2 " " $3 } END { if (line) print line }' "$FIXTURE_DIR/claims.txt" 2>/dev/null)
    if [ -n "$line" ]; then printf '%s\n' "$line"; else printf 'free\n'; fi
    exit 0
    ;;
  release)
    printf '%s\n' "$*" >>"$CLAIM_LOG"
    exit 0
    ;;
  reserve)
    # 票 #317's e2e case: the Handoff reservation the real launch-wave writes
    # through the claim. A fixture file opts the fake in and names the worktree
    # a --resume reserve answers with; the record it writes carries a null pid,
    # and the session's claim take -- the fake Orca worker-start hook -- is
    # what turns it into a started claim. Without the file the fake stays as
    # strict as before, which is what every other case relies on.
    if [ ! -f "$FIXTURE_DIR/claim-reserve-worktree" ]; then
      printf 'fake claim: unexpected arguments: %s\n' "$*" >&2
      exit 2
    fi
    printf '%s\n' "$*" >>"$CLAIM_LOG"
    if [ "${3:-}" = --resume ]; then
      printf '%s\n' "$(cat "$FIXTURE_DIR/claim-reserve-worktree")"
    fi
    printf '%s\tactive\t{"spec":%s,"branch":"spec-%s","worktree":"%s","pid":null,"handoff":"fresh","handoff_until_epoch":%s}\n' \
      "$spec" "$spec" "$spec" "$(cat "$FIXTURE_DIR/claim-reserve-worktree")" "$(( $(date +%s) + 600 ))" \
      >>"$FIXTURE_DIR/claims.txt"
    exit 0
    ;;
esac
printf 'fake claim: unexpected arguments: %s\n' "$*" >&2
exit 2
EOF

cat >"$BIN/launch-wave.sh" <<'EOF'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >>"$LAUNCH_LOG"
# The terminal identity this launch ran with (票 #317): both test entries strip
# ORCA_*, so the value is empty unless a case set one on purpose -- the line
# makes a leak observable instead of silent.
printf 'terminal-identity=[%s]\n' "${ORCA_TERMINAL_HANDLE:-}" >>"$LAUNCH_LOG"
launched_spec=$(printf '%s' "$*" | sed -E 's#.*--only ([0-9]+).*#\1#')
if [ -f "$FIXTURE_DIR/launch-fail" ]; then
  # A failed wave (票 #317): the specific line carries the cause, the summary
  # comes last, the exit is nonzero. A keeper that reports the last line would
  # name the summary, not the cause.
  printf '#%s 启动失败：worker-start 失败：orca offline\n' "$launched_spec"
  printf '已启动 0 份，跳过 0 份，失败 1 份。\n'
  exit 1
fi
if [ -f "$FIXTURE_DIR/launch-die" ]; then
  # A wave that died before anything was dispatched (票 #317): the cause on
  # stderr first, then the unified cleanup's close warning -- the last line is
  # the warning, not the cause.
  printf 'launch-wave: could not create the Orca Run for this wave: no_active_sender_terminal: Orca refused the run-create\n' >&2
  printf 'launch-wave: warning: closing the coordination terminal term_coord failed; it may be left open\n' >&2
  exit 1
fi
if [ -f "$FIXTURE_DIR/launch-park" ]; then
  # A wave that parked the Spec (票 #317): the park line carries the reason and
  # the Run, the summary comes last; parked Specs count as failures (exit 1).
  printf '#%s 停车：判断不了（终端 screen/running：无内容）；Run run_x，dispatch ctx_9。\n' "$launched_spec"
  printf '已启动 0 份，跳过 0 份，失败 1 份。\n'
  exit 1
fi
if [ -f "$FIXTURE_DIR/launch-skip" ]; then
  # launch-wave exits 0 even when --only names a Spec it cannot start (no
  # startable ticket yet): the claim stays as it was.
  printf '#%s 已不可启动，跳过\n' "$launched_spec"
  exit 0
fi
printf '#launched\n'
# a real launch reserves the claim, so status becomes active
printf '%s\tactive\t{"spec":%s,"handoff":"fresh"}\n' "$launched_spec" "$launched_spec" >>"$FIXTURE_DIR/claims.txt"
exit 0
EOF

# The frontier keeper asks before resuming a partial landing (规格 #281 US3,
# 审查 r3 取舍 1 A): records its arguments and answers with the frontier shape
# frontier.sh prints -- an empty frontier (only the sections) by default, a
# startable ticket when the fixture has frontier-startable, or a failure when it
# has frontier-fail.
cat >"$BIN/frontier.sh" <<'EOF'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >>"${FRONTIER_LOG:-/dev/null}"
if [ -f "$FIXTURE_DIR/frontier-fail" ]; then
  printf 'fake frontier: pipeline-status failed\n' >&2
  exit 1
fi
if [ -f "$FIXTURE_DIR/frontier-startable" ]; then
  printf '#42\n# blocked\n# human\n# decision\n# shelved\n# source\n'
  exit 0
fi
printf '# blocked\n# human\n# decision\n# shelved\n# source\n'
exit 0
EOF

cat >"$BIN/lock.sh" <<'EOF'
#!/usr/bin/env bash
set -u
case "${1:-}" in
  acquire)
    [ -f "$FIXTURE_DIR/lock-held" ] && exit 2
    exit 0
    ;;
  release)
    exit 0
    ;;
esac
printf 'fake lock: unexpected arguments: %s\n' "$*" >&2
exit 2
EOF

# The sweep keeper calls once a round (规格 #26): records its arguments and
# answers with the lines sweep-worktrees.sh prints -- a kept worktree and a
# summary, plus a removal when the fixture has sweep-remove and a would-be
# removal when it has sweep-would -- or fails when asked to (sweep-fail).
cat >"$BIN/sweep-worktrees.sh" <<'EOF'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >> "$SWEEP_LOG"
# What keeper passes the sweep: MAINTAINING 第 86 条 requires SWEEP_GH="$GH" so
# the sweep reads the same gh the keeper does. A separate log makes that seam
# observable (the fixture environment could not otherwise be read).
printf 'SWEEP_GH=%s\n' "${SWEEP_GH:-}" >> "${SWEEP_ENV_LOG:-/dev/null}"
if [ -f "$FIXTURE_DIR/sweep-fail" ]; then
  printf 'fake sweep: orca offline\n' >&2
  exit 1
fi
printf 'test/repo\tkeep\t/w/repo\t主工作区，绝不删\n'
if [ -f "$FIXTURE_DIR/sweep-remove" ]; then
  printf 'test/repo\tremoved\t/w/wt-spec-22\t遗弃工作区：无 worker、无认领、未停车、干净且已并入 origin/main\n'
fi
if [ -f "$FIXTURE_DIR/sweep-would" ]; then
  printf 'test/repo\twould-remove\t/w/wt-spec-22\t遗弃工作区：无 worker、无认领、未停车、干净且已并入 origin/main\n'
fi
printf 'test/repo\tsummary\t-\tremoved=1 would-remove=0 keep=1 skip=0 failed=0\n'
exit 0
EOF

chmod +x "$BIN/gh" "$ORCA_BIN/orca" "$BIN/claim.sh" "$BIN/launch-wave.sh" "$BIN/frontier.sh" "$BIN/lock.sh" "$BIN/sweep-worktrees.sh"

# Guard rail: this machine has a real `orca` on PATH. The shared guard on the
# tests' PATH refuses every call and logs any it gets to its own log, so a
# keeper.sh that stops going through ISS_ORCA fails here instead of quietly
# reading the real Orca.
cp "$ROOT/scripts/testing/guard-orca.sh" "$BIN/orca"
chmod +x "$BIN/orca"
: >"$ORCA_GUARD_LOG"

# --- fixtures ----------------------------------------------------------------

FIXTURE=$WORK/fixture
STATE=$WORK/state.json
NOTIFY_LOG=$WORK/notify.log
SWEEP_LOG=$WORK/sweep.log
SWEEP_ENV_LOG=$WORK/sweep-env.log
FRONTIER_LOG=$WORK/frontier.log
SWEEP_SCRIPT=$BIN/sweep-worktrees.sh

new_fixture() {
  FIXTURE=$WORK/fx-$1
  rm -rf "$FIXTURE"
  mkdir -p "$FIXTURE"
  : >"$WORK/gh.log"
  : >"$WORK/claim.log"
  : >"$WORK/launch.log"
  : >"$NOTIFY_LOG"
  : >"$SWEEP_LOG"
  : >"$SWEEP_ENV_LOG"
  : >"$FRONTIER_LOG"
  SWEEP_SCRIPT=$BIN/sweep-worktrees.sh
  rm -f "$STATE" "$(dirname -- "$STATE")/paused"
  rm -rf "$WORK/projects" "$WORK/runs" "$WORK/codex-runs" "$WORK/launch-state"
  mkdir -p "$WORK/projects" "$WORK/runs" "$WORK/codex-runs" "$WORK/launch-state"
  cat >"$WORK/launch-state/test__repo.json" <<'JSON'
{"workers": 4, "specs": 2, "apart": [], "auto_land": true, "updated": "2026-11-26T00:00:00Z"}
JSON
  cat >"$FIXTURE/orca-repos.json" <<JSON
{"ok": true, "result": {"repos": [
  {"path": "$REPO_PATH_NATIVE", "gitRemoteIdentity": {"canonicalKey": "github.com/test/repo"}}
]}}
JSON
  cat >"$FIXTURE/issues.json" <<'JSON'
[
  {"number": 19, "title": "Spec nineteen", "state": "OPEN", "body": "## Problem Statement\n nineteen"},
  {"number": 20, "title": "Spec twenty", "state": "OPEN", "body": "## Problem Statement\n twenty"},
  {"number": 21, "title": "Not a spec", "state": "OPEN", "body": "plain issue"}
]
JSON
  : >"$FIXTURE/claims.txt"
  printf '[]' >"$FIXTURE/comments-20.json"
  # The shared fake's two protocol roots, fresh for every case: the run
  # directory holds the one call log and the queue state (a new root resets
  # both), the scenario root holds this case's answers.
  ORCA_RUNTIME=$FIXTURE/orca-run
  ORCA_SCENARIO=$FIXTURE/orca-scenario
  ORCA_CALLS=$ORCA_RUNTIME/calls.log
  mkdir -p "$ORCA_RUNTIME" "$ORCA_SCENARIO"
  FAKE_ORCA_RUN_DIR=$ORCA_RUNTIME
  FAKE_ORCA_FIXTURE_DIR=$ORCA_SCENARIO
  export FAKE_ORCA_RUN_DIR FAKE_ORCA_FIXTURE_DIR
  WORKER_SHOW_ENTRY_N=0
  WORKER_LIST_ENTRY_N=0
  # repo list answers the registry this case wrote; the answer is a default, so
  # every round of the case is answered without being consumed.
  mkdir -p "$ORCA_SCENARIO/repo/list/default"
  printf '%s\n' "$FIXTURE/orca-repos.json" >"$ORCA_SCENARIO/repo/list/default/ref"
  # worker-list is addressed by --cursor: the first page comes from the unkeyed
  # default (workers.json, rewritten by write_workers), later pages from the
  # expect-cursor entries write_workers_page adds. An empty first page is the
  # base so that a case which never writes one still gets "no worker".
  mkdir -p "$ORCA_SCENARIO/orchestration/worker-list/default"
  printf '%s\n' '--cursor' >"$ORCA_SCENARIO/orchestration/worker-list/keys"
  printf '%s\n' "$FIXTURE/workers.json" >"$ORCA_SCENARIO/orchestration/worker-list/default/ref"
  write_workers ''
  # worker-show is addressed by --dispatch: write_worker_show declares the
  # receipt entries, fail_worker_show a failing one.
  mkdir -p "$ORCA_SCENARIO/orchestration/worker-show"
  printf '%s\n' '--dispatch' >"$ORCA_SCENARIO/orchestration/worker-show/keys"
  # terminal close is the one action; its default answers exit 0 with no output.
  mkdir -p "$ORCA_SCENARIO/terminal/close/default"
}

# The unified call log, rendered for the assertions: one line per call, its
# argv words space-joined. The filtered views select lines by their leading
# command, which is how the old separate query and action logs are replaced
# without narrowing any assertion.
render_orca_calls() {
  if [ -f "$ORCA_CALLS" ]; then
    tr $'\x1f' ' ' <"$ORCA_CALLS" >"$ORCA_VIEW"
  else
    : >"$ORCA_VIEW"
  fi
  grep -E '^orchestration ' "$ORCA_VIEW" >"$ORCA_QUERIES" || true
  grep -E '^terminal ' "$ORCA_VIEW" >"$ORCA_ACTIONS" || true
}

# The unit separator the shared fake writes between an argument and the next,
# and one raw call line built from argv words the way the fake logs them (the
# exact-call assertions read the raw log through it so argument boundaries
# survive; the space-joined view cannot carry a title with spaces). Mirrors
# test-launch-wave.sh's call_line.
US=$'\x1f'
call_line() { # <arg>...
  local line= separator= argument
  for argument in "$@"; do
    line=${line}${separator}${argument}
    separator=$US
  done
  printf '%s' "$line"
}

# The -u arguments that strip every ORCA_* variable this shell carries (票
# #317): this suite runs inside Orca terminals too, and a keeper round must
# simulate the launchd wake, which carries no terminal identity -- the resume
# path branches on it, and a leak would silently take the has-identity branch.
# Both test entries call this before env.
set_orca_env_strips() {
  ORCA_STRIPS=()
  local name
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    ORCA_STRIPS+=(-u "$name")
  done < <(env | sed -n 's/^\(ORCA_[A-Za-z0-9_]*\)=.*/\1/p')
}

# run_keeper <out> [keeper arguments]: one keeper round against the fakes. The
# ORCA_* namespace is stripped first (票 #317), so a suite run inside an Orca
# terminal hands the round no terminal identity. KEEPER_TEST_LAUNCH_WAVE, when
# a case sets it, is what KEEPER_LAUNCH_WAVE names instead of the fake (the
# e2e case's seam). KEEPER_EXTRA_ENV, when a case sets it, adds space-separated
# VAR=value assignments (values without spaces) for the seam stubs a case's
# real launch-wave reads.
run_keeper() { # out [keeper arguments]
  out=$1
  shift
  set_orca_env_strips
  env ${ORCA_STRIPS[@]+"${ORCA_STRIPS[@]}"} \
      HOME="$WORK/home" \
      FIXTURE_DIR="$FIXTURE" GH_LOG="$WORK/gh.log" \
      FAKE_ORCA_FIXTURE_DIR="$ORCA_SCENARIO" FAKE_ORCA_RUN_DIR="$ORCA_RUNTIME" \
      FAKE_ORCA_GUARD_LOG="$ORCA_GUARD_LOG" \
      CLAIM_LOG="$WORK/claim.log" LAUNCH_LOG="$WORK/launch.log" \
      NOTIFY_LOG="$NOTIFY_LOG" SWEEP_LOG="$SWEEP_LOG" SWEEP_ENV_LOG="$SWEEP_ENV_LOG" FRONTIER_LOG="$FRONTIER_LOG" \
      KEEPER_SWEEP="$SWEEP_SCRIPT" \
      KEEPER_CLAUDE_PROJECTS="$WORK/projects" \
      KEEPER_RUNS_DIR="$WORK/runs" \
      KEEPER_CODEX_RUNS="$WORK/codex-runs" \
      KEEPER_LAUNCH_STATE_DIR="$WORK/launch-state" \
      KEEPER_CLAIM="$BIN/claim.sh" \
      KEEPER_LAUNCH_WAVE="${KEEPER_TEST_LAUNCH_WAVE:-$BIN/launch-wave.sh}" \
      KEEPER_FRONTIER="$BIN/frontier.sh" \
      KEEPER_LOCK="$BIN/lock.sh" \
      ISS_ORCA="$ORCA_BIN/orca" \
      KEEPER_GH="$BIN/gh" \
      KEEPER_NOTIFY_CMD='printf "%s\n" "$KEEPER_NOTIFY_MESSAGE" >>"$NOTIFY_LOG"' \
      KEEPER_STALL_MIN="${STALL_MIN:-45}" \
      KEEPER_WORKER_PAGES="${WORKER_PAGES:-10}" \
      ${KEEPER_EXTRA_ENV:-} \
      PATH="$BIN:$PATH" \
      bash "$SCRIPT" --once --state "$STATE" "$@" >"$out" 2>&1
  RUN_EXIT=$?
  render_orca_calls
}

# run_keeper_at <home> <out> [keeper arguments]: run_keeper without --state, so
# keeper falls back to its default state and log directories under <home>.
# KEEPER_EXTRA_ENV, when a case sets it, adds space-separated VAR=value
# assignments (values without spaces) for the KEEPER_STATE / KEEPER_LOG
# overrides. KEEPER_TEST_LAUNCH_WAVE, when a case sets it, is what
# KEEPER_LAUNCH_WAVE names instead of the fake (the e2e case's seam). ORCA_* is
# stripped here too, exactly as run_keeper strips it.
run_keeper_at() {
  local home=$1 out=$2
  shift 2
  set_orca_env_strips
  env ${ORCA_STRIPS[@]+"${ORCA_STRIPS[@]}"} \
      HOME="$home" \
      FIXTURE_DIR="$FIXTURE" GH_LOG="$WORK/gh.log" \
      FAKE_ORCA_FIXTURE_DIR="$ORCA_SCENARIO" FAKE_ORCA_RUN_DIR="$ORCA_RUNTIME" \
      FAKE_ORCA_GUARD_LOG="$ORCA_GUARD_LOG" \
      CLAIM_LOG="$WORK/claim.log" LAUNCH_LOG="$WORK/launch.log" \
      NOTIFY_LOG="$NOTIFY_LOG" SWEEP_LOG="$SWEEP_LOG" SWEEP_ENV_LOG="$SWEEP_ENV_LOG" FRONTIER_LOG="$FRONTIER_LOG" \
      KEEPER_SWEEP="$SWEEP_SCRIPT" \
      KEEPER_CLAUDE_PROJECTS="$WORK/projects" \
      KEEPER_RUNS_DIR="$WORK/runs" \
      KEEPER_CODEX_RUNS="$WORK/codex-runs" \
      KEEPER_LAUNCH_STATE_DIR="$WORK/launch-state" \
      KEEPER_CLAIM="$BIN/claim.sh" \
      KEEPER_LAUNCH_WAVE="${KEEPER_TEST_LAUNCH_WAVE:-$BIN/launch-wave.sh}" \
      KEEPER_FRONTIER="$BIN/frontier.sh" \
      KEEPER_LOCK="$BIN/lock.sh" \
      ISS_ORCA="$ORCA_BIN/orca" \
      KEEPER_GH="$BIN/gh" \
      KEEPER_NOTIFY_CMD='printf "%s\n" "$KEEPER_NOTIFY_MESSAGE" >>"$NOTIFY_LOG"' \
      KEEPER_STALL_MIN="${STALL_MIN:-45}" \
      KEEPER_WORKER_PAGES="${WORKER_PAGES:-10}" \
      ${KEEPER_EXTRA_ENV:-} \
      PATH="$BIN:$PATH" \
      bash "$SCRIPT" --once "$@" >"$out" 2>&1
  RUN_EXIT=$?
  render_orca_calls
}

write_transcript() { # mtime-epoch
  local dir=$WORK/projects/$(encoded_path "$WT_NATIVE")
  mkdir -p "$dir"
  printf '{"type":"x"}\n' >"$dir/session.jsonl"
  set_mtime "$dir/session.jsonl" "$1"
}

write_run() { # phase mtime-epoch
  local dir=$WORK/runs/repo-19-20260101-0000
  mkdir -p "$dir"
  printf '{"phase":"%s","updated":"2026-11-25T00:00:00+0800"}\n' "$1" >"$dir/run.json"
  set_mtime "$dir/run.json" "$2"
}

write_parking() { # body [created_at]
  cat >"$FIXTURE/comments-19.json" <<JSON
[{"id": 9001, "created_at": "${2:-$(epoch_iso 0)}", "html_url": "https://example.test/issues/19#comment-9001", "body": $(printf '%s' "$1" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>process.stdout.write(JSON.stringify(s)))')}]
JSON
}

write_landing() { # body [created_at]: the Spec's last report is a landing report
  cat >"$FIXTURE/comments-19.json" <<JSON
[{"id": 9002, "created_at": "${2:-$(epoch_iso 0)}", "html_url": "https://example.test/issues/19#comment-9002", "body": $(printf '%s' "$1" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>process.stdout.write(JSON.stringify(s)))')}]
JSON
}

stall_spec_19() { # an active claim whose transcript and Run directory went silent two hours ago
  printf '19\tactive\t{"spec":19,"branch":"spec-19","worktree":"%s","pid":1}\n' "$WT_NATIVE" >>"$FIXTURE/claims.txt"
  write_run implement "$(epoch_at -7200)"
  write_transcript "$(epoch_at -7200)"
}

# --- Orca worker scenario data: what the shared fake answers about the worker --
# A worker-list page holds worker_record objects and names the page after it in
# nextCursor (workers-<cursor>.json; empty for the last page; the first page is
# workers.json, answered by the unkeyed default). worker_show is the worker-show
# receipt of one dispatch; keeper acts on its liveness, terminal and
# terminalState. The workspace is <repo-id>::<path>, the path as Orca writes it.

worker_record() { # dispatchId liveness [terminal] [terminalState] [workspace]
  printf '{"dispatchId": "%s", "taskId": "task_x", "state": "running", "liveness": "%s", "terminal": "%s", "terminalState": "%s", "workspace": "%s"}' \
    "$1" "$2" "${3:-term_$1}" "${4:-active}" "${5:-repo_test::$WT_NATIVE}"
}

worker_show() { # dispatchId liveness [terminal] [terminalState] -> a worker-show receipt
  # A terminal left out is given a name; an empty one ('') stays empty, as Orca
  # reports a terminal it has already released.
  printf '{"ok": true, "result": {"dispatchId": "%s", "taskId": "task_x", "runId": "run_x", "state": "running", "stage": "running", "liveness": "%s", "terminal": "%s", "terminalState": "%s", "workspace": "repo_test::%s", "waitingOnHuman": "unknown"}}\n' \
    "$1" "$2" "${3-term_$1}" "${4-active}" "$WT_NATIVE"
}

write_worker_show() { # dispatchId liveness [terminal] [terminalState]
  worker_show "$@" >"$FIXTURE/worker-show-$1.json"
  add_worker_show_entry "$1" "$FIXTURE/worker-show-$1.json"
}

# The worker-show answers are scenario entries addressed by --dispatch. Each ask
# consumes one entry; two are declared so that a case which runs a second round
# is answered too. An entry left over stays declared, harmless.
add_worker_show_entry() { # dispatchId receipt-file
  local n entry
  for n in 1 2; do
    WORKER_SHOW_ENTRY_N=$((WORKER_SHOW_ENTRY_N + 1))
    entry=$ORCA_SCENARIO/orchestration/worker-show/entries/$WORKER_SHOW_ENTRY_N
    mkdir -p "$entry"
    printf '%s\n' "$1" >"$entry/expect-dispatch"
    printf '%s\n' "$2" >"$entry/ref"
  done
}

fail_worker_show() { # dispatchId [times]: worker-show answers this dispatch by failing
  local dispatch=$1 times=${2:-1} entry
  while [ "$times" -gt 0 ]; do
    WORKER_SHOW_ENTRY_N=$((WORKER_SHOW_ENTRY_N + 1))
    entry=$ORCA_SCENARIO/orchestration/worker-show/entries/$WORKER_SHOW_ENTRY_N
    mkdir -p "$entry"
    printf '%s\n' "$dispatch" >"$entry/expect-dispatch"
    printf 'orca offline\n' >"$entry/stderr"
    printf '1\n' >"$entry/exit"
    times=$((times - 1))
  done
}

write_workers_page() { # file nextCursor worker records... (nextCursor empty: last page)
  local file=$1 next=$2 sep=
  shift 2
  {
    printf '{"ok": true, "result": {"workers": ['
    for record in "$@"; do printf '%s%s' "$sep" "$record"; sep=,; done
    printf '], "scope": {"source": "all"}, "nextCursor": '
    if [ -n "$next" ]; then printf '"%s"' "$next"; else printf 'null'; fi
    printf '}}\n'
  } >"$file"
  # A later page is scenario data addressed by its --cursor: workers-<c>.json
  # declares the entry answering worker-list --cursor <c>.
  case ${file##*/} in
    workers-*.json) add_worker_list_page_entry "${file##*/workers-}" "$file" ;;
  esac
}

add_worker_list_page_entry() { # cursor file -> two worker-list entries for that cursor
  local cursor=${1%.json} entry n
  # Two answers per cursor: a case that runs a second round asks the same
  # cursor again, and the second ask must not fall back to the first page.
  for n in 1 2; do
    WORKER_LIST_ENTRY_N=$((WORKER_LIST_ENTRY_N + 1))
    entry=$ORCA_SCENARIO/orchestration/worker-list/entries/$WORKER_LIST_ENTRY_N
    mkdir -p "$entry"
    printf '%s\n' "$cursor" >"$entry/expect-cursor"
    printf '%s\n' "$2" >"$entry/ref"
  done
}

fail_worker_list() { # worker-list answers every unkeyed call by failing
  local entry=$ORCA_SCENARIO/orchestration/worker-list/default
  # The failure is the default answer, not a consumed entry (close-self's
  # run_close does the same): an "Orca is down" case stays down for every
  # round instead of turning into an empty first page once the queue runs out.
  mkdir -p "$entry"
  printf 'orca offline\n' >"$entry/stderr"
  printf '1\n' >"$entry/exit"
}

write_workers() { # nextCursor worker records... -> the first page worker-list answers
  write_workers_page "$FIXTURE/workers.json" "$@"
}

# --- quota parking, not yet recoverable --------------------------------------

new_fixture quota-wait
write_parking '## 停车报告

停车类别：quota
可恢复时间：'"$(epoch_iso 7200)"'

### 需要你决定
1. 等额度重置。'
run_keeper "$WORK/quota-wait.out"
expect_exit 0 "quota not due: exits 0"
expect_has "WAIT" "quota not due: reports a wait" "$WORK/quota-wait.out"
expect_without $'\tRESUME\t' "quota not due: does not resume" "$WORK/quota-wait.out"
expect_without "launched" "quota not due: launch-wave not called" "$WORK/launch.log"
expect_count "" 0 "quota not due: no notification" "$NOTIFY_LOG"
expect_no_file "$STATE" "quota not due: writes no state"

# --- quota parking, recoverable ----------------------------------------------

new_fixture quota-due
write_parking '## 停车报告

**停车类别：quota**
**可恢复时间：** '"$(epoch_iso -60)"'

### 需要你决定
1. 等额度重置。'
run_keeper "$WORK/quota-due.out"
expect_exit 0 "quota due: exits 0"
expect_has $'\tRESUME\t' "quota due: resumes" "$WORK/quota-due.out"
expect_has "--repo test/repo --only 19 --apply" "quota due: launch-wave resumes spec 19" "$WORK/launch.log"
expect_count "" 0 "quota due: no notification for a quota resume" "$NOTIFY_LOG"
expect_file "$STATE" "quota due: records the resume"

# --- the host terminal identity never reaches a round (票 #317) ----------------
# This suite runs inside Orca terminals too: with ORCA_* in the environment a
# keeper round would stop simulating the launchd wake, and the resume path
# branches on exactly that identity. Both entries strip the namespace; the
# fake launch-wave logs what it saw, so an empty value here is the proof.

new_fixture host-identity
write_parking '## 停车报告

停车类别：quota
可恢复时间：'"$(epoch_iso -60)"'

### 需要你决定
1. 等额度重置。'
ORCA_TERMINAL_HANDLE=term_host ORCA_TAB_ID=tab_host ORCA_AGENT_PANE=pane_host \
  run_keeper "$WORK/host-identity.out"
expect_exit 0 "host identity: exits 0"
expect_has 'terminal-identity=[]' "host identity: run_keeper strips ORCA_*" "$WORK/launch.log"
expect_without 'term_host' "host identity: no handle value reaches the launch" "$WORK/launch.log"
expect_has $'\tRESUME\t' "host identity: still resumes" "$WORK/host-identity.out"

new_fixture host-identity-at
write_parking '## 停车报告

停车类别：quota
可恢复时间：'"$(epoch_iso -60)"'

### 需要你决定
1. 等额度重置。'
mkdir -p "$WORK/home-host"
ORCA_TERMINAL_HANDLE=term_host ORCA_TAB_ID=tab_host \
  run_keeper_at "$WORK/home-host" "$WORK/host-identity-at.out"
expect_exit 0 "host identity, default state: exits 0"
expect_has 'terminal-identity=[]' "host identity: run_keeper_at strips ORCA_*" "$WORK/launch.log"
expect_without 'term_host' "host identity, default state: no handle value reaches the launch" "$WORK/launch.log"
expect_has $'\tRESUME\t' "host identity, default state: still resumes" "$WORK/host-identity-at.out"

# --- 失败响亮: the ERROR reason is the specific failure line (票 #317) ---------
# launch-wave names the cause on its own lines: `#<spec> 启动失败：…`,
# `#<spec> 停车：…`, and `launch-wave: …` (a die, or the unified cleanup's
# close warning). The LAST line of a failed wave is the 「已启动 0 份…」
# summary or that warning -- naming neither. The keeper's ERROR reason is the
# first specific line, and falls back to the last line only when launch-wave
# printed none. A failure counts no resume and notifies nobody: no desktop
# notification, and no notification dedup key in the state.

new_fixture launch-fail
write_parking '## 停车报告

停车类别：quota
可恢复时间：'"$(epoch_iso -60)"'

### 需要你决定
1. 等额度重置。'
touch "$FIXTURE/launch-fail"
run_keeper "$WORK/launch-fail.out"
expect_exit 0 "launch fail: exits 0"
expect_has $'\tERROR\tlaunch-wave 退出码 1：#19 启动失败：worker-start 失败：orca offline' \
  "launch fail: the error carries the 启动失败 line" "$WORK/launch-fail.out"
expect_has $'\tERROR\tlaunch-wave 退出码 1：#19 启动失败：worker-start 失败：orca offline' \
  "launch fail: actions.log carries the cause" "$ACTIONS_LOG"
expect_without '已启动 0 份' "launch fail: the summary is not the reason" "$ACTIONS_LOG"
expect_count "" 0 "launch fail: no notification" "$NOTIFY_LOG"
expect_no_file "$STATE" "launch fail: the failure writes no state (no resume counted, no notification key)"

new_fixture launch-park
write_parking '## 停车报告

停车类别：quota
可恢复时间：'"$(epoch_iso -60)"'

### 需要你决定
1. 等额度重置。'
touch "$FIXTURE/launch-park"
run_keeper "$WORK/launch-park.out"
expect_exit 0 "launch park: exits 0"
expect_has $'\tERROR\tlaunch-wave 退出码 1：#19 停车：判断不了（终端 screen/running：无内容）；Run run_x，dispatch ctx_9。' \
  "launch park: the error carries the 停车 line" "$WORK/launch-park.out"
expect_has $'\tERROR\tlaunch-wave 退出码 1：#19 停车：判断不了（终端 screen/running：无内容）；Run run_x，dispatch ctx_9。' \
  "launch park: actions.log carries the park reason" "$ACTIONS_LOG"
expect_without '已启动 0 份' "launch park: the summary is not the reason" "$ACTIONS_LOG"
expect_count "" 0 "launch park: no notification" "$NOTIFY_LOG"

new_fixture launch-die
write_parking '## 停车报告

停车类别：quota
可恢复时间：'"$(epoch_iso -60)"'

### 需要你决定
1. 等额度重置。'
touch "$FIXTURE/launch-die"
run_keeper "$WORK/launch-die.out"
expect_exit 0 "launch die: exits 0"
expect_has $'\tERROR\tlaunch-wave 退出码 1：launch-wave: could not create the Orca Run for this wave: no_active_sender_terminal: Orca refused the run-create' \
  "launch die: the error carries the launch-wave line" "$WORK/launch-die.out"
expect_has $'\tERROR\tlaunch-wave 退出码 1：launch-wave: could not create the Orca Run for this wave: no_active_sender_terminal: Orca refused the run-create' \
  "launch die: actions.log carries the cause" "$ACTIONS_LOG"
expect_without 'warning: closing the coordination terminal' "launch die: the cleanup warning is not the reason" "$ACTIONS_LOG"
expect_count "" 0 "launch die: no notification" "$NOTIFY_LOG"

# No specific line anywhere: the old last-line fallback stays. The skipped
# wave exits 0 having started nothing, so the claim is still free and the
# ERROR names what launch-wave said last.
new_fixture launch-skip-fallback
write_parking '## 停车报告

停车类别：quota
可恢复时间：'"$(epoch_iso -60)"'

### 需要你决定
1. 等额度重置。'
touch "$FIXTURE/launch-skip"
run_keeper "$WORK/launch-skip-fallback.out"
expect_exit 0 "launch skip: exits 0"
expect_has $'\tERROR\tlaunch-wave 没有启动 #19（claim=free）：#19 已不可启动，跳过' \
  "launch skip: the fallback is still the last line" "$WORK/launch-skip-fallback.out"
expect_has $'\tERROR\tlaunch-wave 没有启动 #19（claim=free）：#19 已不可启动，跳过' \
  "launch skip: actions.log carries the fallback" "$ACTIONS_LOG"
expect_count "" 0 "launch skip: no notification" "$NOTIFY_LOG"

# --- 端到端: one keeper round, no terminal identity, the real launch-wave (票 #317)
# The one case that runs find-next/scripts/launch-wave.sh behind the keeper: a
# parked Spec whose recoverable time has passed, one keeper round with no
# ORCA_* in the environment (both entries strip it), and the shared fake Orca
# answering the wave's calls. launch-wave opens its own coordination terminal
# (title launch-wave <repo>, an idle sleep in a background tab), creates the
# wave Run through it with --from, dispatches the session through it, sees the
# session claim (the worker-start hook plays the claim take) and closes the
# terminal again on the unified cleanup exit. Its fixture is this case's own:
# a local repository with an origin, the seam stubs launch-wave reads, a fake
# claim that supports reserve, and the fake Orca scenarios. Every other case
# keeps the fake launch-wave.

new_fixture e2e
E2E_REPO=$WORK/repo-e2e
E2E_ORIGIN=$WORK/test/repo.git
E2E_WT_ROOT=$WORK/wt-e2e
mkdir -p "$WORK/test" "$E2E_WT_ROOT" || exit 1
git init --quiet --bare --initial-branch=master "$E2E_ORIGIN" 2>/dev/null || exit 1
git init --quiet --initial-branch=master "$E2E_REPO" 2>/dev/null || exit 1
git -C "$E2E_REPO" -c user.email=keeper@test -c user.name=keeper \
  commit --quiet --allow-empty -m init 2>/dev/null || exit 1
git -C "$E2E_REPO" remote add origin "$E2E_ORIGIN" 2>/dev/null || exit 1
git -C "$E2E_REPO" push --quiet origin master 2>/dev/null || exit 1
git -C "$E2E_REPO" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/master 2>/dev/null || exit 1
git -C "$E2E_REPO" worktree add --quiet "$E2E_WT_ROOT/spec-19" -b spec-19 >/dev/null 2>&1 || exit 1
# The paths as git spells them: launch-wave reads the same porcelain, and the
# fake Orca answers the worktree list with them.
E2E_MAIN=$(git -C "$E2E_REPO" worktree list --porcelain | sed -n 's/^worktree //p' | sed -n '1p')
E2E_WT19=$(git -C "$E2E_REPO" worktree list --porcelain | sed -n 's/^worktree //p' | sed -n '2p')

# The registry keeper reads names this checkout (new_fixture wrote the shared
# repository's entry; this case's own repository takes its place).
node - "$(platform_native_path "$E2E_MAIN")" >"$FIXTURE/orca-repos.json" <<'NODE'
process.stdout.write(JSON.stringify({
  ok: true,
  result: {repos: [{path: process.argv[2], gitRemoteIdentity: {canonicalKey: 'github.com/test/repo'}}]},
}) + '\n');
NODE

write_parking '## 停车报告

停车类别：quota
可恢复时间：'"$(epoch_iso -60)"'

### 需要你决定
1. 等额度重置。'

# The seam stubs launch-wave reads, all through KEEPER_EXTRA_ENV: the fake
# pipeline answers the plan, the same fake claim answers keeper and
# launch-wave, the max-workers seam is a no-op that lands on the shared call
# log, the lock is a no-op (the real lock could spend its wait on a stale lock
# directory), the stage route is the real script over this test's own empty
# table (the 编排 route stays on its claude-flash default), and the launch
# state directory is keeper's own, so both read the same repository state.
E2E_HOOKS=$WORK/orca-hooks-e2e
E2E_PIPELINE_LOG=$WORK/e2e-pipeline.log
mkdir -p "$E2E_HOOKS" || exit 1
: >"$E2E_PIPELINE_LOG"
cat >"$E2E_HOOKS/claim-take.sh" <<'HOOK'
#!/usr/bin/env bash
# worker-start's before hook (票 #317 e2e): the dispatched session claims its
# Spec -- the one claim take the fake never ran -- and the Handoff
# reservation's null pid becomes a real one, which is what both launch-wave's
# wait loop and the keeper's own post-check read as started.
set -u
node -e '
  const fs = require("fs");
  const file = process.argv[1];
  let text = "";
  try { text = fs.readFileSync(file, "utf8"); } catch (_) { process.exit(0); }
  fs.writeFileSync(file, text.replace(/"pid":null/g, "\"pid\":4242"));
' "$FIXTURE_DIR/claims.txt"
HOOK
chmod +x "$E2E_HOOKS/claim-take.sh"

cat >"$BIN/max-workers-e2e.sh" <<'EOF'
#!/usr/bin/env bash
# The e2e case's max-workers seam (票 #317): a no-op whose one call lands on
# the shared call log, so "max-workers before the Run" is one order on one log.
# The one argument is a worker count, so the raw form needs no escaping.
set -u
[ -n "${FAKE_ORCA_RUN_DIR:-}" ] || exit 0
printf 'max-workers\x1f%s\n' "${1:-}" >>"$FAKE_ORCA_RUN_DIR/calls.log"
EOF
chmod +x "$BIN/max-workers-e2e.sh"

cat >"$BIN/lock-e2e.sh" <<'EOF'
#!/usr/bin/env bash
# The e2e case's launch-wave lock (票 #317): a no-op, so the fixture cannot
# spend the real lock's wait on a stale lock directory.
exit 0
EOF
chmod +x "$BIN/lock-e2e.sh"

cat >"$BIN/pipeline-e2e.sh" <<'EOF'
#!/usr/bin/env bash
# The e2e case's pipeline-status: records the order request and answers the
# case's plan (a resume entry for the parked Spec).
set -u
printf '%s\n' "$*" >>"$E2E_PIPELINE_LOG"
cat "$FIXTURE_DIR/plan.json"
EOF
chmod +x "$BIN/pipeline-e2e.sh"

: >"$WORK/stage-route-e2e"

node - "$E2E_WT19" >"$FIXTURE/plan.json" <<'NODE'
const worktree = process.argv[2];
const command = (n) => `/implement-spec-split ${n} --auto-land --parallel 2`;
process.stdout.write(JSON.stringify({
  parallel_specs: 2,
  workers: 4,
  per_spec_parallel: 2,
  resume: [{spec: 19, title: 'Spec nineteen', branch: 'spec-19', worktree, command: command(19)}],
  active: [],
  wave1: [],
  later: [],
  cycles: [],
  standalone: [],
}, null, 2) + '\n');
NODE

printf '%s\n' "$E2E_WT19" >"$FIXTURE/claim-reserve-worktree"

# The fake Orca scenarios the wave's calls need (terminal close/default is the
# shared new_fixture one).
mkdir -p "$ORCA_SCENARIO/status/default" \
         "$ORCA_SCENARIO/worktree/list/default" \
         "$ORCA_SCENARIO/terminal/create/default" \
         "$ORCA_SCENARIO/orchestration/run-create/default" \
         "$ORCA_SCENARIO/orchestration/worker-start/default" || exit 1
printf '%s\n' '{"result":{"ok":true}}' >"$ORCA_SCENARIO/status/default/stdout"
node - "$E2E_WT19" "$E2E_MAIN" >"$FIXTURE/orca-worktrees.json" <<'NODE'
const [spec, main] = process.argv.slice(2);
process.stdout.write(JSON.stringify({result: {worktrees: [{path: spec}, {path: main}]}}) + '\n');
NODE
printf '%s\n' "$FIXTURE/orca-worktrees.json" >"$ORCA_SCENARIO/worktree/list/default/ref"
printf '%s\n' '{"result":{"terminal":{"handle":"term_coord","tabId":"tab_coord"}}}' \
  >"$ORCA_SCENARIO/terminal/create/default/stdout"
printf '%s\n' '{"result":{"runId":"run_e2e","objective":"wave"}}' \
  >"$ORCA_SCENARIO/orchestration/run-create/default/stdout"
printf '%s\n' "$E2E_HOOKS/claim-take.sh" >"$ORCA_SCENARIO/orchestration/worker-start/default/before"
printf '%s\n' '{"result":{"dispatchId":"ctx_19","taskId":"task_19","runId":"run_e2e","state":"ready","agent":"openclaude","mode":"terminal","terminal":"term_19"}}' \
  >"$ORCA_SCENARIO/orchestration/worker-start/default/stdout"

KEEPER_EXTRA_ENV="E2E_PIPELINE_LOG=$E2E_PIPELINE_LOG ISS_PIPELINE_STATUS=$BIN/pipeline-e2e.sh ISS_CLAIM=$BIN/claim.sh ISS_CLAIM_POLL=0 ISS_CLAIM_WAIT=0 ISS_MAX_WORKERS_CMD=$BIN/max-workers-e2e.sh ISS_LOCK=$BIN/lock-e2e.sh ISS_LAUNCH_STATE_DIR=$WORK/launch-state ISS_STATE_DIR=$WORK ISS_STAGE_ROUTE_FILE=$WORK/stage-route-e2e LAUNCH_WAVE_STAGE_ROUTE=$ROOT/scripts/stage-route.sh" \
KEEPER_TEST_LAUNCH_WAVE=$ROOT/find-next/scripts/launch-wave.sh \
  run_keeper "$WORK/e2e.out"
KEEPER_EXTRA_ENV=
KEEPER_TEST_LAUNCH_WAVE=
expect_exit 0 "e2e: exits 0"
expect_without $'\tERROR\t' "e2e: the round logs no error" "$WORK/e2e.out"
expect_has $'\tRESUME\tquota 停车，已过可恢复时间' "e2e: the round logs the resume" "$WORK/e2e.out"
expect_has $'\tRESUME\tquota 停车，已过可恢复时间' "e2e: actions.log records the successful resume" "$ACTIONS_LOG"
expect_has '#19 已启动' "e2e: the wave reports the session started" "$WORK/e2e.out"
expect_has '已启动 1 份，跳过 0 份，失败 0 份。' "e2e: the wave's summary counts one start" "$WORK/e2e.out"
expect_file "$STATE" "e2e: the resume is recorded in the state"
expect_has '"test/repo#19"' "e2e: the state keys the resume on the repository and Spec" "$STATE"
expect_has 'reserve 19 --resume' "e2e: launch-wave reserves the resume through the claim" "$WORK/claim.log"
expect_has '--order --repo test/repo' "e2e: launch-wave reads the plan through pipeline-status" "$E2E_PIPELINE_LOG"
expect_count "" 0 "e2e: no notification" "$NOTIFY_LOG"

# The one wave in one call sequence: keeper's registry read, launch-wave's
# status and worktree list, the max-workers seam, the coordination terminal in
# the main worktree, the Run created and the session dispatched through its
# handle, and the terminal closed again by the unified cleanup (票 #316). The
# dispatch directory's name changes from run to run, so the spec-file path is
# folded.
E2E_CALLS=$WORK/e2e-calls-normalized.txt
awk -F "$US" '$1 ~ /^(status|repo|worktree|terminal|orchestration|max-workers)$/' "$ORCA_CALLS" 2>/dev/null |
  sed -E 's#[^[:cntrl:]]*/launch-wave-dispatch\.[^/]+/#<dispatch>/#g' >"$E2E_CALLS"
expected_calls=$(printf '%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n' \
  "$(call_line repo list --json)" \
  "$(call_line status --json)" \
  "$(call_line worktree list --json)" \
  "$(call_line max-workers 4)" \
  "$(call_line terminal create --worktree "path:$(platform_native_path "$E2E_MAIN")" --title 'launch-wave test/repo' --command 'sleep 86400' --json)" \
  "$(call_line orchestration run-create --objective 'Spec sessions of the development wave for test/repo' --json --from term_coord)" \
  "$(call_line orchestration worker-start --run run_e2e --worktree "path:$(platform_native_path "$E2E_WT19")" --agent openclaude --spec-file '<dispatch>/spec-19.md' --json --timeout-ms 900000 --from term_coord)" \
  "$(call_line terminal close --terminal term_coord --tab)")
expect_same "$expected_calls" "$(cat "$E2E_CALLS")" \
  "e2e: the Orca calls are exactly the coordination-terminal wave"
expect_has "terminal close --terminal term_coord --tab" "e2e: the coordination terminal is closed" "$ORCA_VIEW"
expect_without 'worker-stop' "e2e: a fresh dispatch stops nothing" "$ORCA_VIEW"

# --- auth parking notifies once, never resumes (票 #70, 规格 #58) ------------
# The category table is down to quota / transient / auth / error. auth means a
# human must act first (log in, pay, enter a code), so keeper only notifies, once
# per report, and never resumes — not even when the report names a recoverable
# time that has passed: the resumed Run would stop on the same missing identity.
# The second round's SKIP line names the category it read, which is what tells
# the machine-readable auth from the legacy fallback below.

new_fixture auth
write_parking '## 停车报告

停车类别：auth
可恢复时间：无

### 需要你决定
1. 需要你本人登录授权后才能继续。'
run_keeper "$WORK/auth-1.out"
expect_exit 0 "auth: exits 0"
expect_has "停车待你决定" "auth: notifies with the report url" "$NOTIFY_LOG"
expect_has "https://example.test/issues/19#comment-9001" "auth: notification carries the url" "$NOTIFY_LOG"
expect_without "launched" "auth: never resumes" "$WORK/launch.log"
run_keeper "$WORK/auth-2.out"
expect_exit 0 "auth second round: exits 0"
expect_count "" 1 "auth: notifies only once" "$NOTIFY_LOG"
expect_has "已通知过（auth）" "auth: is read as the machine-readable category auth" "$WORK/auth-2.out"

new_fixture auth-time
write_parking '## 停车报告

停车类别：auth
可恢复时间：'"$(epoch_iso -60)"
run_keeper "$WORK/auth-time.out"
expect_exit 0 "auth with a passed time: exits 0"
expect_without "launched" "auth with a passed time: a recoverable time never resumes an auth park" "$WORK/launch.log"
expect_count "" 1 "auth with a passed time: notifies" "$NOTIFY_LOG"

# --- a retired category name: notified once, never resumed --------------------

# decision and other left the category table (票 #70). A report whose category
# line still names either is read as error — notified once, never resumed,
# exactly as it was under its old name — and never takes the keyword fallback:
# a decision someone has to make must not resume by itself because the body
# happens to mention 额度 or a reset time.

new_fixture retired-decision
write_parking '## 停车报告

停车类别：decision
可恢复时间：无

### 需要你决定
1. 保留还是撤回？'
run_keeper "$WORK/retired-decision-1.out"
expect_exit 0 "retired decision: exits 0"
expect_has "停车待你决定" "retired decision: notifies with the report url" "$NOTIFY_LOG"
expect_has "https://example.test/issues/19#comment-9001" "retired decision: notification carries the url" "$NOTIFY_LOG"
expect_without "launched" "retired decision: never resumes" "$WORK/launch.log"
run_keeper "$WORK/retired-decision-2.out"
expect_exit 0 "retired decision second round: exits 0"
expect_count "" 1 "retired decision: notifies only once" "$NOTIFY_LOG"
expect_has "已通知过（error）" "retired decision: falls back to error" "$WORK/retired-decision-2.out"

new_fixture retired-other
write_parking '## 停车报告

停车类别：other
可恢复时间：无

### 需要你决定
1. 其他情况。'
run_keeper "$WORK/retired-other-1.out"
run_keeper "$WORK/retired-other-2.out"
expect_exit 0 "retired other second round: exits 0"
expect_count "" 1 "retired other: notifies only once" "$NOTIFY_LOG"
expect_has "已通知过（error）" "retired other: falls back to error" "$WORK/retired-other-2.out"

# The same with a body that reads like a quota park. Until the third review fix
# of 规格 #58 a retired category line counted as no category, so this report
# took the keyword fallback — 额度 and a reset time that has passed — and was
# resumed as quota by the first round, against the behaviour registered for it.

new_fixture retired-decision-quota-word
write_parking '## 停车报告

停车类别：decision
可恢复时间：无

### 需要你决定
1. GLM 额度用尽，等重置还是换方案由你定。

### 现状
重置时间 2026-11-25T00:00:00+0800'
run_keeper "$WORK/retired-decision-quota-word-1.out"
expect_exit 0 "retired decision with a quota word: exits 0"
expect_has "停车待你决定" "retired decision with a quota word: notifies with the report url" "$NOTIFY_LOG"
expect_has "https://example.test/issues/19#comment-9001" "retired decision with a quota word: notification carries the url" "$NOTIFY_LOG"
expect_count "" 0 "retired decision with a quota word: never resumes, whatever the body says" "$WORK/launch.log"
expect_without $'\tRESUME\t' "retired decision with a quota word: logs no resume" "$WORK/retired-decision-quota-word-1.out"
run_keeper "$WORK/retired-decision-quota-word-2.out"
expect_exit 0 "retired decision with a quota word second round: exits 0"
expect_count "" 1 "retired decision with a quota word: notifies only once" "$NOTIFY_LOG"
expect_has "已通知过（error）" "retired decision with a quota word: is error, not quota" "$WORK/retired-decision-quota-word-2.out"

# --- fourth resume in 24h turns into a notification --------------------------

new_fixture limit
write_parking '## 停车报告

停车类别：quota
可恢复时间：'"$(epoch_iso -60)"'

### 需要你决定
1. 等额度重置。'
node -e '
  const fs = require("fs");
  const now = Math.floor(Date.now() / 1000);
  fs.writeFileSync(process.argv[1], JSON.stringify({
    version: 1,
    resumes: {"test/repo#19": [now - 3600, now - 3600, now - 3600]},
    notified: {}
  }, null, 2));
' "$STATE"
run_keeper "$WORK/limit.out"
expect_exit 0 "limit: exits 0"
expect_has "今日自动恢复已达 3 次" "limit: notifies instead of resuming" "$NOTIFY_LOG"
expect_without "launched" "limit: does not launch" "$WORK/launch.log"
run_keeper "$WORK/limit-2.out"
expect_count "" 1 "limit: notifies only once" "$NOTIFY_LOG"

# --- interrupted claim: Orca's liveness is asked first (规格 #26, 取舍 2) -------
# An interrupted claim only says the claiming pid is gone: a Spec parked with
# its reservation kept is found so once the reservation lapses, while its
# session still works in the worktree. Before any resume -- into that same
# worktree -- Orca is asked, by the rule of stall_check: a live worker is left
# alone and reported once per Spec; every worker exited, or none at all for
# the worktree, confirms the death and the Spec is resumed (its claim record
# kept: launch-wave resumes through it); anything else is reported once per
# Spec and evidence and left alone.

interrupt_spec_19() { # an interrupted claim whose record names the Spec worktree
  printf '[]' >"$FIXTURE/comments-19.json"
  printf '19\tinterrupted\t{"spec":19,"branch":"spec-19","worktree":"%s"}\n' "$WT_NATIVE" >>"$FIXTURE/claims.txt"
}

# No worker for the worktree at all: nothing is alive there, resumed as before.
new_fixture interrupted
interrupt_spec_19
run_keeper "$WORK/interrupted.out"
expect_exit 0 "interrupted, no worker: exits 0"
expect_has $'\tEXITED\t' "interrupted, no worker: logs the conclusion" "$WORK/interrupted.out"
expect_has "没有 workspace 为 $WT_NATIVE 的 worker" "interrupted, no worker: the log line carries the evidence" "$WORK/interrupted.out"
expect_has $'\tRESUME\t' "interrupted, no worker: resumes" "$WORK/interrupted.out"
expect_has "--only 19 --apply" "interrupted, no worker: launch-wave resumes spec 19" "$WORK/launch.log"
expect_count "release 19 --force" 0 "interrupted, no worker: keeps the claim record launch-wave resumes through" "$WORK/claim.log"
expect_count "" 0 "interrupted, no worker: closes nothing" "$ORCA_ACTIONS"
expect_count "" 0 "interrupted, no worker: no notification" "$NOTIFY_LOG"
expect_has "orchestration worker-list --json" "interrupted, no worker: asks Orca first" "$ORCA_QUERIES"

# A session still working in the worktree: not resumed (launch-wave would start
# a second one in the same worktree), reported once per Spec.
new_fixture interrupted-live
interrupt_spec_19
write_workers '' "$(worker_record ctx_19 live)"
write_worker_show ctx_19 live
run_keeper "$WORK/interrupted-live-1.out"
expect_exit 0 "interrupted, live: exits 0"
expect_has $'\tLIVE\t' "interrupted, live: logs the conclusion" "$WORK/interrupted-live-1.out"
expect_has "claim interrupted，Orca 报告会话仍在运行（liveness=live dispatch=ctx_19），不自动恢复" "interrupted, live: the log line carries the evidence" "$WORK/interrupted-live-1.out"
expect_has "认领已断（claim interrupted）：Orca 报告会话仍在运行（liveness=live dispatch=ctx_19），未自动恢复" "interrupted, live: notifies with the evidence" "$NOTIFY_LOG"
expect_count "" 1 "interrupted, live: notifies once" "$NOTIFY_LOG"
expect_without "launched" "interrupted, live: launches nothing" "$WORK/launch.log"
expect_count "release 19 --force" 0 "interrupted, live: releases nothing" "$WORK/claim.log"
expect_count "" 0 "interrupted, live: closes nothing" "$ORCA_ACTIONS"
expect_file "$STATE" "interrupted, live: records the notification"
expect_has '"interrupted-live:test/repo#19"' "interrupted, live: the record is keyed on the Spec" "$STATE"
run_keeper "$WORK/interrupted-live-2.out"
expect_exit 0 "interrupted, live second round: exits 0"
expect_count "" 1 "interrupted, live: notifies only once" "$NOTIFY_LOG"
expect_has $'\tSKIP\tclaim interrupted，' "interrupted, live second round: says it already told" "$WORK/interrupted-live-2.out"
expect_without "launched" "interrupted, live second round: still launches nothing" "$WORK/launch.log"
expect_count "" 0 "interrupted, live second round: still closes nothing" "$ORCA_ACTIONS"

# exited is the one conclusion keeper acts on: the terminal Orca has not
# released is closed and the Spec resumed, the claim record left for
# launch-wave's `reserve --resume` (a released claim reads free, and a resume
# of a free claim is refused).
new_fixture interrupted-exited
interrupt_spec_19
write_workers '' "$(worker_record ctx_19 exited term_19 active)"
write_worker_show ctx_19 exited term_19 active
run_keeper "$WORK/interrupted-exited.out"
expect_exit 0 "interrupted, exited: exits 0"
expect_has $'\tEXITED\tclaim interrupted，会话已死（liveness=exited dispatch=ctx_19）' "interrupted, exited: logs the conclusion with the evidence" "$WORK/interrupted-exited.out"
expect_has "terminal close --terminal term_19 --tab" "interrupted, exited: closes the terminal Orca still lists" "$ORCA_ACTIONS"
expect_count "terminal close" 1 "interrupted, exited: closes it once" "$ORCA_ACTIONS"
expect_count "release 19 --force" 0 "interrupted, exited: keeps the claim record launch-wave resumes through" "$WORK/claim.log"
expect_has "--repo test/repo --only 19 --apply" "interrupted, exited: launch-wave resumes the spec" "$WORK/launch.log"
expect_has $'\tRESUME\t会话已死（claim interrupted，liveness=exited dispatch=ctx_19），没有新的报告' "interrupted, exited: the resume says why, with the evidence" "$WORK/interrupted-exited.out"
expect_file "$STATE" "interrupted, exited: records the resume"
expect_count "" 0 "interrupted, exited: no notification" "$NOTIFY_LOG"

new_fixture interrupted-exited-released
interrupt_spec_19
write_workers '' "$(worker_record ctx_19 exited term_19 released)"
write_worker_show ctx_19 exited term_19 released
run_keeper "$WORK/interrupted-exited-released.out"
expect_exit 0 "interrupted, exited, terminal released: exits 0"
expect_has $'\tEXITED\t' "interrupted, exited, terminal released: logs the conclusion" "$WORK/interrupted-exited-released.out"
expect_count "" 0 "interrupted, exited, terminal released: closes nothing" "$ORCA_ACTIONS"
expect_has "--only 19 --apply" "interrupted, exited, terminal released: resumes the spec" "$WORK/launch.log"

# unverifiable: Orca's own rule is that nothing is stopped, retried or released
# on it. The human is told once, with the evidence, and keeper stays out.
new_fixture interrupted-unverifiable
interrupt_spec_19
write_workers '' "$(worker_record ctx_19 unverifiable)"
write_worker_show ctx_19 unverifiable term_19 active
run_keeper "$WORK/interrupted-unverifiable-1.out"
expect_exit 0 "interrupted, unverifiable: exits 0"
expect_has $'\tUNVERIFIABLE\t' "interrupted, unverifiable: logs the conclusion" "$WORK/interrupted-unverifiable-1.out"
expect_has "claim interrupted，Orca 无法确认会话是否已退出（liveness=unverifiable dispatch=ctx_19），不自动恢复" "interrupted, unverifiable: the log line carries the evidence" "$WORK/interrupted-unverifiable-1.out"
expect_has "认领已断（claim interrupted）：Orca 无法确认会话是否已退出（liveness=unverifiable dispatch=ctx_19），未自动恢复" "interrupted, unverifiable: notifies with the evidence" "$NOTIFY_LOG"
expect_count "" 1 "interrupted, unverifiable: notifies once" "$NOTIFY_LOG"
expect_count "release 19 --force" 0 "interrupted, unverifiable: releases nothing" "$WORK/claim.log"
expect_without "launched" "interrupted, unverifiable: launches nothing" "$WORK/launch.log"
expect_count "" 0 "interrupted, unverifiable: closes nothing" "$ORCA_ACTIONS"
expect_file "$STATE" "interrupted, unverifiable: records the notification"
expect_has '"interrupted-unverifiable:test/repo#19:ctx_19"' "interrupted, unverifiable: the record is keyed on the Spec and the evidence" "$STATE"
run_keeper "$WORK/interrupted-unverifiable-2.out"
expect_exit 0 "interrupted, unverifiable second round: exits 0"
expect_count "" 1 "interrupted, unverifiable: notifies only once" "$NOTIFY_LOG"
expect_has $'\tSKIP\tclaim interrupted，' "interrupted, unverifiable second round: says it already told" "$WORK/interrupted-unverifiable-2.out"
expect_count "release 19 --force" 0 "interrupted, unverifiable second round: still releases nothing" "$WORK/claim.log"
expect_without "launched" "interrupted, unverifiable second round: still launches nothing" "$WORK/launch.log"

# An Orca that cannot answer is not a confirmed death: reported once, not resumed.
new_fixture interrupted-orca-down
interrupt_spec_19
fail_worker_list
run_keeper "$WORK/interrupted-orca-down.out"
expect_exit 0 "interrupted, Orca down: exits 0"
expect_has $'\tUNVERIFIABLE\t' "interrupted, Orca down: is unverifiable, not resumed" "$WORK/interrupted-orca-down.out"
expect_has "orca worker-list 失败：orca offline" "interrupted, Orca down: carries Orca's message" "$WORK/interrupted-orca-down.out"
expect_has "orca worker-list 失败：orca offline" "interrupted, Orca down: the notification carries Orca's message" "$NOTIFY_LOG"
expect_count "" 1 "interrupted, Orca down: notifies once" "$NOTIFY_LOG"
expect_without "launched" "interrupted, Orca down: resumes nothing" "$WORK/launch.log"
expect_without "worker-show" "interrupted, Orca down: asks about no dispatch" "$ORCA_QUERIES"
expect_count "" 0 "interrupted, Orca down: closes nothing" "$ORCA_ACTIONS"

# "No worker" out of a list cut short before its end is not "no worker": the
# Spec's may sit behind the pages walked. Reported, not resumed.
new_fixture interrupted-truncated-list
interrupt_spec_19
write_workers c2 "$(worker_record ctx_new live '' active "repo_test::$WORK/elsewhere")"
WORKER_PAGES=1 run_keeper "$WORK/interrupted-truncated.out"
expect_exit 0 "interrupted, list cut short: exits 0"
expect_has $'\tUNVERIFIABLE\t' "interrupted, list cut short: is unverifiable, not resumed" "$WORK/interrupted-truncated.out"
expect_has "只查了前 1 页" "interrupted, list cut short: the evidence says how far it looked" "$WORK/interrupted-truncated.out"
expect_count "" 1 "interrupted, list cut short: notifies once" "$NOTIFY_LOG"
expect_without "launched" "interrupted, list cut short: resumes nothing" "$WORK/launch.log"

# The Spec worktree holds more than the session: a live fix worker in it means
# the worktree is in use, whatever became of the session's own dispatch.
new_fixture interrupted-mixed-live
interrupt_spec_19
write_workers '' "$(worker_record ctx_19 exited term_19 released)" "$(worker_record ctx_fix live term_fix retained)"
write_worker_show ctx_19 exited term_19 released
write_worker_show ctx_fix live term_fix retained
run_keeper "$WORK/interrupted-mixed-live.out"
expect_has $'\tLIVE\t' "interrupted, exited session with a live fix worker: the worktree is live" "$WORK/interrupted-mixed-live.out"
expect_has "liveness=exited dispatch=ctx_19; liveness=live dispatch=ctx_fix" "interrupted, exited session with a live fix worker: the evidence names both" "$WORK/interrupted-mixed-live.out"
expect_without "launched" "interrupted, exited session with a live fix worker: launches nothing" "$WORK/launch.log"
expect_count "" 0 "interrupted, exited session with a live fix worker: closes nothing" "$ORCA_ACTIONS"

# No worktree to ask about: nothing can be live in it, resumed without a query.
new_fixture interrupted-no-worktree
printf '[]' >"$FIXTURE/comments-19.json"
printf '19\tinterrupted\t{"spec":19,"branch":"spec-19"}\n' >>"$FIXTURE/claims.txt"
run_keeper "$WORK/interrupted-no-worktree.out"
expect_exit 0 "interrupted, no worktree: exits 0"
expect_has $'\tRESUME\t会话已死（claim interrupted，找不到 spec-19 的 worktree），没有新的报告' "interrupted, no worktree: resumes, and says why" "$WORK/interrupted-no-worktree.out"
expect_has "--only 19 --apply" "interrupted, no worktree: launch-wave is called" "$WORK/launch.log"
expect_count "" 0 "interrupted, no worktree: asks Orca about nothing" "$ORCA_QUERIES"

# A partial landing left only the branch and worktree, with no claim record and
# a landing report last. Nothing is alive there, and the resume is a retry that
# must find a startable Ticket first (规格 #281 US3, 审查 r3 取舍 1 A): the
# keeper asks frontier.sh and, when the frontier names nothing, records a wait
# -- never a dead session, an ERROR, or a launch-wave round that starts nothing.
new_fixture partial-landing
PARTIAL_WT=$WORK/wt-partial/spec-19
mkdir -p "$WORK/wt-partial"
git -C "$REPO_PATH" worktree add --quiet "$PARTIAL_WT" -b spec-19 >/dev/null 2>&1
printf '19\tinterrupted\tnone\n' >>"$FIXTURE/claims.txt"
write_landing '## 落地报告

规格 19 部分落地：剩余票等 #20。'
run_keeper "$WORK/partial-landing-1.out"
expect_exit 0 "partial landing: exits 0"
expect_without $'\tEXITED\t' "partial landing: is not called a dead session" "$WORK/partial-landing-1.out"
expect_without $'\tERROR\t' "partial landing: is not an error" "$WORK/partial-landing-1.out"
expect_has $'\tWAIT\t部分落地残留：frontier 没有可启动的票' "partial landing: waits because frontier names no startable ticket" "$WORK/partial-landing-1.out"
expect_without $'\tRESUME\t' "partial landing: is not resumed" "$WORK/partial-landing-1.out"
expect_has "--repo test/repo --spec 19" "partial landing: asks frontier about the Spec" "$FRONTIER_LOG"
expect_without "--only 19" "partial landing: launch-wave is not tried when nothing is startable" "$WORK/launch.log"
run_keeper "$WORK/partial-landing-2.out"
expect_exit 0 "partial landing second round: exits 0"
expect_without $'\tEXITED\t' "partial landing second round: still not a dead session" "$WORK/partial-landing-2.out"
expect_without $'\tERROR\t' "partial landing second round: still no error" "$WORK/partial-landing-2.out"
expect_has $'\tWAIT\t部分落地残留' "partial landing second round: waits again" "$WORK/partial-landing-2.out"
git -C "$REPO_PATH" worktree remove --force "$PARTIAL_WT" >/dev/null 2>&1
git -C "$REPO_PATH" branch -D spec-19 >/dev/null 2>&1

# A startable ticket: frontier names one, so the keeper tries launch-wave, the
# fake reserves the claim, and the Spec is resumed.
new_fixture partial-landing-startable
PARTIAL_WT=$WORK/wt-partial-startable/spec-19
mkdir -p "$WORK/wt-partial-startable"
git -C "$REPO_PATH" worktree add --quiet "$PARTIAL_WT" -b spec-19 >/dev/null 2>&1
printf '19\tinterrupted\tnone\n' >>"$FIXTURE/claims.txt"
write_landing '## 落地报告

规格 19 部分落地：剩余票等 #20。'
touch "$FIXTURE/frontier-startable"
run_keeper "$WORK/partial-landing-startable.out"
expect_exit 0 "partial landing, startable: exits 0"
expect_has $'\tRESUME\t' "partial landing, startable: resumes the Spec" "$WORK/partial-landing-startable.out"
expect_has "--repo test/repo --only 19 --apply" "partial landing, startable: launch-wave is called" "$WORK/launch.log"
git -C "$REPO_PATH" worktree remove --force "$PARTIAL_WT" >/dev/null 2>&1
git -C "$REPO_PATH" branch -D spec-19 >/dev/null 2>&1

# A frontier that cannot answer: nothing is judged or resumed this round.
new_fixture partial-landing-frontier-fail
PARTIAL_WT=$WORK/wt-partial-frontier-fail/spec-19
mkdir -p "$WORK/wt-partial-frontier-fail"
git -C "$REPO_PATH" worktree add --quiet "$PARTIAL_WT" -b spec-19 >/dev/null 2>&1
printf '19\tinterrupted\tnone\n' >>"$FIXTURE/claims.txt"
write_landing '## 落地报告

规格 19 部分落地：剩余票等 #20。'
touch "$FIXTURE/frontier-fail"
run_keeper "$WORK/partial-landing-frontier-fail.out"
expect_exit 0 "partial landing, frontier fails: exits 0"
expect_without $'\tERROR\t' "partial landing, frontier fails: is not an error" "$WORK/partial-landing-frontier-fail.out"
expect_has $'\tWAIT\t部分落地残留：frontier.sh 失败' "partial landing, frontier fails: waits, naming the frontier failure" "$WORK/partial-landing-frontier-fail.out"
expect_without $'\tRESUME\t' "partial landing, frontier fails: is not resumed" "$WORK/partial-landing-frontier-fail.out"
expect_without "--only 19" "partial landing, frontier fails: launch-wave is not tried" "$WORK/launch.log"
git -C "$REPO_PATH" worktree remove --force "$PARTIAL_WT" >/dev/null 2>&1
git -C "$REPO_PATH" branch -D spec-19 >/dev/null 2>&1

# frontier says a ticket is startable, but launch-wave exits 0 having started
# nothing (the fake leaves the claim as it was): the round is a wait naming
# launch-wave, not a resume and not an ERROR (规格 #281 US3, 审查 r4 Standards 8:
# the launch-skip knob and this branch get their own case).
new_fixture partial-landing-launch-skip
PARTIAL_WT=$WORK/wt-partial-launch-skip/spec-19
mkdir -p "$WORK/wt-partial-launch-skip"
git -C "$REPO_PATH" worktree add --quiet "$PARTIAL_WT" -b spec-19 >/dev/null 2>&1
printf '19\tinterrupted\tnone\n' >>"$FIXTURE/claims.txt"
write_landing '## 落地报告

规格 19 部分落地：剩余票等 #20。'
touch "$FIXTURE/frontier-startable" "$FIXTURE/launch-skip"
run_keeper "$WORK/partial-landing-launch-skip.out"
expect_exit 0 "partial landing, launch skipped: exits 0"
expect_without $'\tERROR\t' "partial landing, launch skipped: is not an error" "$WORK/partial-landing-launch-skip.out"
expect_has $'\tWAIT\t部分落地残留：launch-wave 没有可启动的票' "partial landing, launch skipped: waits, naming launch-wave" "$WORK/partial-landing-launch-skip.out"
expect_without $'\tRESUME\t' "partial landing, launch skipped: is not resumed" "$WORK/partial-landing-launch-skip.out"
expect_has "--repo test/repo --only 19 --apply" "partial landing, launch skipped: launch-wave was tried" "$WORK/launch.log"
git -C "$REPO_PATH" worktree remove --force "$PARTIAL_WT" >/dev/null 2>&1
git -C "$REPO_PATH" branch -D spec-19 >/dev/null 2>&1

# --dry-run of a partial landing asks frontier too and reaches what the real run
# would: no startable ticket is a wait (not the bare WOULD_RESUME it used to
# print), a startable one is the resume it predicts (规格 #281 US3,
# 审查 r4 Standards 9).
new_fixture partial-landing-dry-run
PARTIAL_WT=$WORK/wt-partial-dry-run/spec-19
mkdir -p "$WORK/wt-partial-dry-run"
git -C "$REPO_PATH" worktree add --quiet "$PARTIAL_WT" -b spec-19 >/dev/null 2>&1
printf '19\tinterrupted\tnone\n' >>"$FIXTURE/claims.txt"
write_landing '## 落地报告

规格 19 部分落地：剩余票等 #20。'
run_keeper "$WORK/partial-landing-dry-run-wait.out" --dry-run
expect_exit 0 "partial landing dry-run, none startable: exits 0"
expect_has $'\tWAIT\t部分落地残留（预判）：frontier 没有可启动的票' "partial landing dry-run, none startable: predicts the same wait" "$WORK/partial-landing-dry-run-wait.out"
expect_without $'\tWOULD_RESUME\t' "partial landing dry-run, none startable: does not over-report a resume" "$WORK/partial-landing-dry-run-wait.out"
expect_has "--repo test/repo --spec 19" "partial landing dry-run: asks frontier about the Spec" "$FRONTIER_LOG"
expect_without "--only 19" "partial landing dry-run: launches nothing" "$WORK/launch.log"
touch "$FIXTURE/frontier-startable"
run_keeper "$WORK/partial-landing-dry-run-startable.out" --dry-run
expect_exit 0 "partial landing dry-run, startable: exits 0"
expect_has $'\tWOULD_RESUME\t部分落地残留（预判）' "partial landing dry-run, startable: predicts the resume" "$WORK/partial-landing-dry-run-startable.out"
expect_without "--only 19" "partial landing dry-run, startable: still launches nothing" "$WORK/launch.log"
git -C "$REPO_PATH" worktree remove --force "$PARTIAL_WT" >/dev/null 2>&1
git -C "$REPO_PATH" branch -D spec-19 >/dev/null 2>&1

# --dry-run reaches the same conclusions from the same queries and only prints
# what it would do.
new_fixture interrupted-live-dry-run
interrupt_spec_19
write_workers '' "$(worker_record ctx_19 live)"
write_worker_show ctx_19 live
run_keeper "$WORK/interrupted-live-dry.out" --dry-run
expect_exit 0 "interrupted, live dry-run: exits 0"
expect_has $'\tLIVE\t' "interrupted, live dry-run: reaches the conclusion" "$WORK/interrupted-live-dry.out"
expect_has $'\tWOULD_NOTIFY\t' "interrupted, live dry-run: would notify" "$WORK/interrupted-live-dry.out"
expect_has "liveness=live dispatch=ctx_19" "interrupted, live dry-run: the notification it would send carries the evidence" "$WORK/interrupted-live-dry.out"
expect_count "" 0 "interrupted, live dry-run: sends no notification" "$NOTIFY_LOG"
expect_without "launched" "interrupted, live dry-run: launches nothing" "$WORK/launch.log"
expect_no_file "$STATE" "interrupted, live dry-run: writes no state"

new_fixture interrupted-exited-dry-run
interrupt_spec_19
write_workers '' "$(worker_record ctx_19 exited term_19)"
write_worker_show ctx_19 exited term_19
run_keeper "$WORK/interrupted-exited-dry.out" --dry-run
expect_exit 0 "interrupted, exited dry-run: exits 0"
expect_has $'\tEXITED\t' "interrupted, exited dry-run: reaches the conclusion" "$WORK/interrupted-exited-dry.out"
expect_has $'\tWOULD_CLOSE_TERMINAL\tterm_19' "interrupted, exited dry-run: would close the terminal" "$WORK/interrupted-exited-dry.out"
expect_has $'\tWOULD_RESUME\t会话已死（claim interrupted，liveness=exited dispatch=ctx_19），没有新的报告' "interrupted, exited dry-run: would resume, and says why" "$WORK/interrupted-exited-dry.out"
expect_count "" 0 "interrupted, exited dry-run: closes nothing" "$ORCA_ACTIONS"
expect_count "release 19 --force" 0 "interrupted, exited dry-run: releases nothing" "$WORK/claim.log"
expect_without "launched" "interrupted, exited dry-run: launches nothing" "$WORK/launch.log"
expect_no_file "$STATE" "interrupted, exited dry-run: writes no state"

new_fixture interrupted-unverifiable-dry-run
interrupt_spec_19
write_workers '' "$(worker_record ctx_19 unverifiable)"
write_worker_show ctx_19 unverifiable
run_keeper "$WORK/interrupted-unverifiable-dry.out" --dry-run
expect_exit 0 "interrupted, unverifiable dry-run: exits 0"
expect_has $'\tUNVERIFIABLE\t' "interrupted, unverifiable dry-run: reaches the conclusion" "$WORK/interrupted-unverifiable-dry.out"
expect_has $'\tWOULD_NOTIFY\t' "interrupted, unverifiable dry-run: would notify" "$WORK/interrupted-unverifiable-dry.out"
expect_has "liveness=unverifiable dispatch=ctx_19" "interrupted, unverifiable dry-run: the notification it would send carries the evidence" "$WORK/interrupted-unverifiable-dry.out"
expect_count "" 0 "interrupted, unverifiable dry-run: sends no notification" "$NOTIFY_LOG"
expect_without "launched" "interrupted, unverifiable dry-run: launches nothing" "$WORK/launch.log"
expect_no_file "$STATE" "interrupted, unverifiable dry-run: writes no state"

# Over the resume limit, an exited worker is still not touched: there is no
# point closing a terminal for a resume that will not happen.
new_fixture interrupted-exited-over-limit
interrupt_spec_19
write_workers '' "$(worker_record ctx_19 exited)"
write_worker_show ctx_19 exited
node -e '
  const fs = require("fs");
  const now = Math.floor(Date.now() / 1000);
  fs.writeFileSync(process.argv[1], JSON.stringify({
    version: 1,
    resumes: {"test/repo#19": [now - 3600, now - 3600, now - 3600]},
    notified: {}
  }, null, 2));
' "$STATE"
run_keeper "$WORK/interrupted-exited-over-limit.out"
expect_exit 0 "interrupted, exited over the limit: exits 0"
expect_has $'\tEXITED\t' "interrupted, exited over the limit: still reaches the conclusion" "$WORK/interrupted-exited-over-limit.out"
expect_has "今日自动恢复已达 3 次" "interrupted, exited over the limit: notifies instead" "$NOTIFY_LOG"
expect_count "" 0 "interrupted, exited over the limit: closes nothing" "$ORCA_ACTIONS"
expect_without "launched" "interrupted, exited over the limit: launches nothing" "$WORK/launch.log"

# --- stalled session: Orca's liveness decides (ticket #43) ---------------------
# The second evidence (no write for KEEPER_STALL_MIN) only starts the question;
# the first evidence, the liveness Orca reports for the worker in the Spec
# worktree, decides: live is left alone, exited is a confirmed failure and
# unverifiable (or no worker at all) is reported once and left alone too.

new_fixture stalled-live
stall_spec_19
write_workers '' "$(worker_record ctx_19 live)"
write_worker_show ctx_19 live
STALL_MIN=0 run_keeper "$WORK/live.out"
expect_exit 0 "live: exits 0"
expect_has $'\tLIVE\t' "live: logs the conclusion" "$WORK/live.out"
expect_has "liveness=live dispatch=ctx_19" "live: the log line carries the evidence" "$WORK/live.out"
expect_count "" 0 "live: sends 继续 to nothing" "$ORCA_ACTIONS"
expect_count "" 0 "live: closes nothing" "$ORCA_ACTIONS"
expect_count "release 19 --force" 0 "live: releases nothing" "$WORK/claim.log"
expect_without "launched" "live: launches nothing" "$WORK/launch.log"
expect_count "" 0 "live: no notification" "$NOTIFY_LOG"
expect_no_file "$STATE" "live: writes no state"
expect_has "orchestration worker-list --json" "live: asks Orca for the worker list" "$ORCA_QUERIES"
expect_has "orchestration worker-show --dispatch ctx_19 --json" "live: asks Orca about that dispatch" "$ORCA_QUERIES"

# exited is the one conclusion keeper acts on: the terminal Orca has not
# released is closed, the claim released, the Spec resumed — at once, with no
# 「继续」 first, since there is nothing left to read it.
new_fixture stalled-exited
stall_spec_19
write_workers '' "$(worker_record ctx_19 exited)"
write_worker_show ctx_19 exited term_19 active
STALL_MIN=0 run_keeper "$WORK/exited.out"
expect_exit 0 "exited: exits 0"
expect_has $'\tEXITED\t' "exited: logs the conclusion" "$WORK/exited.out"
expect_has "liveness=exited dispatch=ctx_19" "exited: the log line carries the evidence" "$WORK/exited.out"
expect_has "terminal close --terminal term_19 --tab" "exited: closes the terminal Orca still lists" "$ORCA_ACTIONS"
expect_count "terminal close" 1 "exited: closes it once" "$ORCA_ACTIONS"
expect_count "terminal send" 0 "exited: sends 继续 to nothing" "$ORCA_ACTIONS"
expect_count "release 19 --force" 1 "exited: releases the claim once" "$WORK/claim.log"
expect_has "--repo test/repo --only 19 --apply" "exited: launch-wave resumes the spec" "$WORK/launch.log"
expect_has $'\tRESUME\tOrca 报告会话已退出（liveness=exited dispatch=ctx_19）' "exited: the resume says why, with the evidence" "$WORK/exited.out"
expect_file "$STATE" "exited: records the resume"
expect_count "" 0 "exited: no notification" "$NOTIFY_LOG"

# A terminal Orca released itself is gone: nothing is closed, the rest is the same.
new_fixture stalled-exited-released
stall_spec_19
write_workers '' "$(worker_record ctx_19 exited term_19 released)"
write_worker_show ctx_19 exited term_19 released
STALL_MIN=0 run_keeper "$WORK/exited-released.out"
expect_exit 0 "exited, terminal released: exits 0"
expect_has $'\tEXITED\t' "exited, terminal released: logs the conclusion" "$WORK/exited-released.out"
expect_count "" 0 "exited, terminal released: closes nothing" "$ORCA_ACTIONS"
expect_count "release 19 --force" 1 "exited, terminal released: releases the claim" "$WORK/claim.log"
expect_has "--only 19 --apply" "exited, terminal released: resumes the spec" "$WORK/launch.log"

# The same receipt with no terminal at all: Orca leaves the field empty for a
# terminal it released. The empty column must stay where it is (the receipt's
# columns are split on the unit separator; a tab would let read fold it into
# its neighbour and hand `released` around as a handle): nothing is closed,
# so nothing fails, and the rest is as above.
new_fixture stalled-exited-terminal-empty
stall_spec_19
write_workers '' "$(worker_record ctx_19 exited '' released)"
write_worker_show ctx_19 exited '' released
STALL_MIN=0 run_keeper "$WORK/exited-terminal-empty.out"
expect_exit 0 "exited, terminal empty: exits 0"
expect_has $'\tEXITED\t' "exited, terminal empty: logs the conclusion" "$WORK/exited-terminal-empty.out"
expect_has 'liveness=exited dispatch=ctx_19' "exited, terminal empty: the log line carries the evidence" "$WORK/exited-terminal-empty.out"
expect_count "" 0 "exited, terminal empty: closes nothing, released being a state and not a handle" "$ORCA_ACTIONS"
expect_without $'\tCLOSE_TERMINAL\t' "exited, terminal empty: no close is logged" "$WORK/exited-terminal-empty.out"
expect_without $'\tERROR\t' "exited, terminal empty: no failed close, so no error" "$WORK/exited-terminal-empty.out"
expect_count "release 19 --force" 1 "exited, terminal empty: releases the claim" "$WORK/claim.log"
expect_has "--only 19 --apply" "exited, terminal empty: resumes the spec" "$WORK/launch.log"
new_fixture stalled-exited-terminal-empty-dry-run
stall_spec_19
write_workers '' "$(worker_record ctx_19 exited '' released)"
write_worker_show ctx_19 exited '' released
STALL_MIN=0 run_keeper "$WORK/exited-terminal-empty-dry.out" --dry-run
expect_exit 0 "exited, terminal empty, dry-run: exits 0"
expect_has $'\tEXITED\t' "exited, terminal empty, dry-run: reaches the conclusion" "$WORK/exited-terminal-empty-dry.out"
expect_without 'WOULD_CLOSE_TERMINAL' "exited, terminal empty, dry-run: would close nothing, not even on a handle called released" "$WORK/exited-terminal-empty-dry.out"

# unverifiable: Orca's own rule is that nothing is stopped, retried or released
# on it. The human is told once, with the evidence, and keeper stays out.
new_fixture stalled-unverifiable
stall_spec_19
write_workers '' "$(worker_record ctx_19 unverifiable)"
write_worker_show ctx_19 unverifiable term_19 active
STALL_MIN=0 run_keeper "$WORK/unverifiable-1.out"
expect_exit 0 "unverifiable: exits 0"
expect_has $'\tUNVERIFIABLE\t' "unverifiable: logs the conclusion" "$WORK/unverifiable-1.out"
expect_has "liveness=unverifiable dispatch=ctx_19" "unverifiable: the log line carries the evidence" "$WORK/unverifiable-1.out"
expect_has "无法确认会话是否已退出，未自动恢复" "unverifiable: notifies" "$NOTIFY_LOG"
expect_has "liveness=unverifiable dispatch=ctx_19" "unverifiable: the notification carries the evidence" "$NOTIFY_LOG"
expect_count "release 19 --force" 0 "unverifiable: releases nothing" "$WORK/claim.log"
expect_without "launched" "unverifiable: launches nothing" "$WORK/launch.log"
expect_count "" 0 "unverifiable: closes nothing" "$ORCA_ACTIONS"
expect_file "$STATE" "unverifiable: records the notification"
STALL_MIN=0 run_keeper "$WORK/unverifiable-2.out"
expect_exit 0 "unverifiable second round: exits 0"
expect_count "" 1 "unverifiable: notifies only once" "$NOTIFY_LOG"
expect_has $'\tSKIP\t无法确认会话状态，已通知过' "unverifiable second round: says it already told" "$WORK/unverifiable-2.out"
expect_count "release 19 --force" 0 "unverifiable second round: still releases nothing" "$WORK/claim.log"
expect_without "launched" "unverifiable second round: still launches nothing" "$WORK/launch.log"

# A liveness keeper has never heard of is not a confirmation of anything.
new_fixture stalled-unknown-liveness
stall_spec_19
write_workers '' "$(worker_record ctx_19 starting)"
write_worker_show ctx_19 starting
STALL_MIN=0 run_keeper "$WORK/unknown-liveness.out"
expect_exit 0 "unknown liveness: exits 0"
expect_has $'\tUNVERIFIABLE\t' "unknown liveness: is unverifiable" "$WORK/unknown-liveness.out"
expect_has "liveness=starting dispatch=ctx_19" "unknown liveness: the evidence names the value Orca gave" "$WORK/unknown-liveness.out"
expect_count "release 19 --force" 0 "unknown liveness: releases nothing" "$WORK/claim.log"
expect_without "launched" "unknown liveness: launches nothing" "$WORK/launch.log"
expect_count "" 1 "unknown liveness: notifies once" "$NOTIFY_LOG"

# No worker for the Spec worktree at all (a session Orca does not manage, or
# one whose dispatch is gone): the same restraint, said in so many words.
new_fixture stalled-no-worker
stall_spec_19
write_workers '' "$(worker_record ctx_other live '' active "repo_test::$WORK/elsewhere")"
STALL_MIN=0 run_keeper "$WORK/no-worker-1.out"
expect_exit 0 "no worker: exits 0"
expect_has $'\tUNVERIFIABLE\t' "no worker: logs the conclusion" "$WORK/no-worker-1.out"
expect_has "没有 workspace 为 $WT_NATIVE 的 worker" "no worker: the evidence names the worktree it looked for" "$WORK/no-worker-1.out"
expect_has "没有 workspace 为 $WT_NATIVE 的 worker" "no worker: the notification carries the evidence" "$NOTIFY_LOG"
expect_without "（）" "no worker: no empty note where the page count would go" "$WORK/no-worker-1.out"
expect_without "worker-show" "no worker: asks Orca about no dispatch" "$ORCA_QUERIES"
expect_count "release 19 --force" 0 "no worker: releases nothing" "$WORK/claim.log"
expect_without "launched" "no worker: launches nothing" "$WORK/launch.log"
STALL_MIN=0 run_keeper "$WORK/no-worker-2.out"
expect_count "" 1 "no worker: notifies only once" "$NOTIFY_LOG"

new_fixture stalled-empty-list
stall_spec_19
write_workers ''
STALL_MIN=0 run_keeper "$WORK/empty-list.out"
expect_has $'\tUNVERIFIABLE\t' "empty worker list: is unverifiable" "$WORK/empty-list.out"
expect_count "release 19 --force" 0 "empty worker list: releases nothing" "$WORK/claim.log"
expect_without "launched" "empty worker list: launches nothing" "$WORK/launch.log"

# Orca writes the canonical path in workspace (macOS /var is /private/var);
# git may have given keeper the other one. Both name the same worktree.
new_fixture stalled-canonical-path
stall_spec_19
write_workers '' "$(worker_record ctx_19 live '' active "repo_test::$WT_NATIVE")"
write_worker_show ctx_19 live
STALL_MIN=0 run_keeper "$WORK/canonical.out"
expect_has $'\tLIVE\t' "canonical workspace path: matches the worktree git named" "$WORK/canonical.out"
expect_has "liveness=live dispatch=ctx_19" "canonical workspace path: asks Orca about that dispatch" "$WORK/canonical.out"

# An Orca that cannot answer is not a closed terminal (the #55 rule, kept):
# it is one more thing keeper cannot conclude from, reported once like the rest.
new_fixture orca-worker-list-down
stall_spec_19
fail_worker_list
STALL_MIN=0 run_keeper "$WORK/list-down-1.out"
expect_exit 0 "orca worker-list down: exits 0"
expect_has $'\tUNVERIFIABLE\t' "orca worker-list down: is unverifiable, not exited" "$WORK/list-down-1.out"
expect_has "orca worker-list 失败：orca offline" "orca worker-list down: carries Orca's message" "$WORK/list-down-1.out"
expect_has "orca worker-list 失败：orca offline" "orca worker-list down: the notification carries Orca's message" "$NOTIFY_LOG"
expect_count "release 19 --force" 0 "orca worker-list down: releases nothing" "$WORK/claim.log"
expect_without "launched" "orca worker-list down: resumes nothing" "$WORK/launch.log"
expect_count "" 0 "orca worker-list down: closes nothing" "$ORCA_ACTIONS"
STALL_MIN=0 run_keeper "$WORK/list-down-2.out"
expect_count "" 1 "orca worker-list down: notifies only once" "$NOTIFY_LOG"

new_fixture orca-worker-show-down
stall_spec_19
write_workers '' "$(worker_record ctx_19 live)"
fail_worker_show ctx_19
STALL_MIN=0 run_keeper "$WORK/show-down.out"
expect_exit 0 "orca worker-show down: exits 0"
expect_has $'\tUNVERIFIABLE\t' "orca worker-show down: is unverifiable, not live and not exited" "$WORK/show-down.out"
expect_has "worker-show 失败：orca offline" "orca worker-show down: carries Orca's message" "$WORK/show-down.out"
expect_count "release 19 --force" 0 "orca worker-show down: releases nothing" "$WORK/claim.log"
expect_without "launched" "orca worker-show down: resumes nothing" "$WORK/launch.log"
expect_count "" 1 "orca worker-show down: notifies once" "$NOTIFY_LOG"
expect_count "orchestration worker-list" 1 "orca worker-show down: asks the list once" "$ORCA_QUERIES"
expect_count "" 0 "orca worker-show down: closes nothing" "$ORCA_ACTIONS"

new_fixture orca-worker-list-garbage
stall_spec_19
printf 'not json\n' >"$FIXTURE/workers.json"
STALL_MIN=0 run_keeper "$WORK/list-garbage.out"
expect_has $'\tUNVERIFIABLE\t' "worker-list not JSON: is unverifiable" "$WORK/list-garbage.out"
expect_has "无法解析" "worker-list not JSON: says the page could not be read" "$WORK/list-garbage.out"
expect_without "worker-show" "worker-list not JSON: asks about no dispatch" "$ORCA_QUERIES"
expect_count "release 19 --force" 0 "worker-list not JSON: releases nothing" "$WORK/claim.log"

# The Spec worktree holds more than the session: fix and merge roles open their
# terminals in it too (stage-dispatch.sh). Any live worker there means the
# worktree is in use; only when every one exited is the failure confirmed; one
# Orca cannot vouch for keeps it from being confirmed.
new_fixture stalled-mixed-live
stall_spec_19
write_workers '' "$(worker_record ctx_19 exited term_19 released)" "$(worker_record ctx_fix live term_fix retained)"
write_worker_show ctx_19 exited term_19 released
write_worker_show ctx_fix live term_fix retained
STALL_MIN=0 run_keeper "$WORK/mixed-live.out"
expect_has $'\tLIVE\t' "exited session, live fix worker: the worktree is live" "$WORK/mixed-live.out"
expect_has "liveness=exited dispatch=ctx_19; liveness=live dispatch=ctx_fix" "exited session, live fix worker: the evidence names both" "$WORK/mixed-live.out"
expect_count "release 19 --force" 0 "exited session, live fix worker: releases nothing" "$WORK/claim.log"
expect_without "launched" "exited session, live fix worker: launches nothing" "$WORK/launch.log"
expect_count "" 0 "exited session, live fix worker: closes nothing" "$ORCA_ACTIONS"

new_fixture stalled-all-exited
stall_spec_19
write_workers '' "$(worker_record ctx_19 exited term_19 released)" "$(worker_record ctx_fix exited term_fix retained)"
write_worker_show ctx_19 exited term_19 released
write_worker_show ctx_fix exited term_fix retained
STALL_MIN=0 run_keeper "$WORK/all-exited.out"
expect_has $'\tEXITED\t' "all exited: the failure is confirmed" "$WORK/all-exited.out"
expect_has "liveness=exited dispatch=ctx_19; liveness=exited dispatch=ctx_fix" "all exited: the evidence names both" "$WORK/all-exited.out"
expect_has "terminal close --terminal term_fix --tab" "all exited: closes the terminal Orca kept" "$ORCA_ACTIONS"
expect_without "terminal close --terminal term_19 --tab" "all exited: does not close the terminal Orca already released" "$ORCA_ACTIONS"
expect_count "release 19 --force" 1 "all exited: releases once" "$WORK/claim.log"
expect_count "only 19 --apply" 1 "all exited: resumes once" "$WORK/launch.log"

new_fixture stalled-mixed-unsure
stall_spec_19
write_workers '' "$(worker_record ctx_19 exited)" "$(worker_record ctx_fix unverifiable)"
write_worker_show ctx_19 exited
write_worker_show ctx_fix unverifiable
STALL_MIN=0 run_keeper "$WORK/mixed-unsure.out"
expect_has $'\tUNVERIFIABLE\t' "exited and unverifiable: not confirmed" "$WORK/mixed-unsure.out"
expect_count "release 19 --force" 0 "exited and unverifiable: releases nothing" "$WORK/claim.log"
expect_without "launched" "exited and unverifiable: launches nothing" "$WORK/launch.log"

# worker-list has no worktree filter and pages of 100: the Spec's worker may
# sit behind newer dispatches. The list is walked until it turns up.
new_fixture stalled-second-page
stall_spec_19
write_workers c2 "$(worker_record ctx_new live '' active "repo_test::$WORK/elsewhere")"
write_workers_page "$FIXTURE/workers-c2.json" '' "$(worker_record ctx_19 live)"
write_worker_show ctx_19 live
STALL_MIN=0 run_keeper "$WORK/second-page.out"
expect_has $'\tLIVE\t' "worker on the second page: found" "$WORK/second-page.out"
expect_has "liveness=live dispatch=ctx_19" "worker on the second page: asked about that dispatch" "$WORK/second-page.out"
expect_same "orchestration worker-list --json
orchestration worker-list --json --cursor c2
orchestration worker-show --dispatch ctx_19 --json" "$(cat "$ORCA_QUERIES")" \
  "worker on the second page: the walk is list, list --cursor, then the one worker-show"

# A list that never ends (Orca keeps a nextCursor) cannot loop the round: the
# walk stops after KEEPER_WORKER_PAGES pages and says so.
new_fixture stalled-endless-list
stall_spec_19
write_workers c2 "$(worker_record ctx_new live '' active "repo_test::$WORK/elsewhere")"
write_workers_page "$FIXTURE/workers-c2.json" c2 "$(worker_record ctx_new live '' active "repo_test::$WORK/elsewhere")"
WORKER_PAGES=2 STALL_MIN=0 run_keeper "$WORK/endless-list.out"
expect_has $'\tUNVERIFIABLE\t' "endless list: is unverifiable" "$WORK/endless-list.out"
expect_has "（只查了前 2 页）" "endless list: the evidence says how far it looked" "$WORK/endless-list.out"
expect_count "orchestration worker-list" 2 "endless list: two pages, no more" "$ORCA_QUERIES"
expect_count "release 19 --force" 0 "endless list: releases nothing" "$WORK/claim.log"

# "Every worker exited" is a claim about the whole worktree: a list cut short
# before its end cannot support it, even when the worker seen did exit.
new_fixture stalled-exited-but-truncated
stall_spec_19
write_workers c2 "$(worker_record ctx_19 exited)"
write_worker_show ctx_19 exited
WORKER_PAGES=1 STALL_MIN=0 run_keeper "$WORK/exited-truncated.out"
expect_has $'\tUNVERIFIABLE\t' "exited on a truncated list: is unverifiable" "$WORK/exited-truncated.out"
expect_has "liveness=exited dispatch=ctx_19; 只查了前 1 页" "exited on a truncated list: the evidence says both" "$WORK/exited-truncated.out"
expect_count "release 19 --force" 0 "exited on a truncated list: releases nothing" "$WORK/claim.log"
expect_without "launched" "exited on a truncated list: launches nothing" "$WORK/launch.log"

# --dry-run reaches the same conclusion from the same queries and only prints
# what it would do; whatever the conclusion, nothing is written.
new_fixture stalled-live-dry-run
stall_spec_19
write_workers '' "$(worker_record ctx_19 live)"
write_worker_show ctx_19 live
STALL_MIN=0 run_keeper "$WORK/live-dry.out" --dry-run
expect_exit 0 "live dry-run: exits 0"
expect_has $'\tLIVE\t' "live dry-run: reaches the conclusion" "$WORK/live-dry.out"
expect_without "WOULD_" "live dry-run: would do nothing" "$WORK/live-dry.out"
expect_count "orchestration" 2 "live dry-run: Orca is still asked (list, then show)" "$ORCA_QUERIES"
expect_no_file "$STATE" "live dry-run: writes no state"

new_fixture stalled-exited-dry-run
stall_spec_19
write_workers '' "$(worker_record ctx_19 exited)"
write_worker_show ctx_19 exited term_19
STALL_MIN=0 run_keeper "$WORK/exited-dry.out" --dry-run
expect_exit 0 "exited dry-run: exits 0"
expect_has $'\tEXITED\t' "exited dry-run: reaches the conclusion" "$WORK/exited-dry.out"
expect_has $'\tWOULD_CLOSE_TERMINAL\tterm_19' "exited dry-run: would close the terminal" "$WORK/exited-dry.out"
expect_has $'\tWOULD_RELEASE_CLAIM\t' "exited dry-run: would release the claim" "$WORK/exited-dry.out"
expect_has $'\tWOULD_RESUME\tOrca 报告会话已退出（liveness=exited dispatch=ctx_19）' "exited dry-run: would resume, and says why" "$WORK/exited-dry.out"
expect_count "" 0 "exited dry-run: closes nothing" "$ORCA_ACTIONS"
expect_count "release 19 --force" 0 "exited dry-run: releases nothing" "$WORK/claim.log"
expect_without "launched" "exited dry-run: launches nothing" "$WORK/launch.log"
expect_no_file "$STATE" "exited dry-run: writes no state"

new_fixture stalled-unverifiable-dry-run
stall_spec_19
write_workers '' "$(worker_record ctx_19 unverifiable)"
write_worker_show ctx_19 unverifiable
STALL_MIN=0 run_keeper "$WORK/unverifiable-dry.out" --dry-run
expect_exit 0 "unverifiable dry-run: exits 0"
expect_has $'\tUNVERIFIABLE\t' "unverifiable dry-run: reaches the conclusion" "$WORK/unverifiable-dry.out"
expect_has $'\tWOULD_NOTIFY\t' "unverifiable dry-run: would notify" "$WORK/unverifiable-dry.out"
expect_has "liveness=unverifiable dispatch=ctx_19" "unverifiable dry-run: the notification it would send carries the evidence" "$WORK/unverifiable-dry.out"
expect_count "" 0 "unverifiable dry-run: sends no notification" "$NOTIFY_LOG"
expect_no_file "$STATE" "unverifiable dry-run: writes no state"

# Over the resume limit, an exited worker is still not touched: there is no
# point closing a terminal for a resume that will not happen.
new_fixture stalled-exited-over-limit
stall_spec_19
write_workers '' "$(worker_record ctx_19 exited)"
write_worker_show ctx_19 exited
node -e '
  const fs = require("fs");
  const now = Math.floor(Date.now() / 1000);
  fs.writeFileSync(process.argv[1], JSON.stringify({
    version: 1,
    resumes: {"test/repo#19": [now - 3600, now - 3600, now - 3600]},
    notified: {}
  }, null, 2));
' "$STATE"
STALL_MIN=0 run_keeper "$WORK/exited-over-limit.out"
expect_exit 0 "exited over the limit: exits 0"
expect_has $'\tEXITED\t' "exited over the limit: still reaches the conclusion" "$WORK/exited-over-limit.out"
expect_has "今日自动恢复已达 3 次" "exited over the limit: notifies instead" "$NOTIFY_LOG"
expect_count "" 0 "exited over the limit: closes nothing" "$ORCA_ACTIONS"
expect_count "release 19 --force" 0 "exited over the limit: releases nothing" "$WORK/claim.log"
expect_without "launched" "exited over the limit: launches nothing" "$WORK/launch.log"

# A state file written by the keeper that still nudged carries a nudges map
# and no harm: it is read like any other, and nothing is nudged.
new_fixture legacy-nudge-state
stall_spec_19
write_workers '' "$(worker_record ctx_19 live)"
write_worker_show ctx_19 live
node -e '
  const fs = require("fs");
  fs.writeFileSync(process.argv[1], JSON.stringify({
    version: 1, resumes: {}, notified: {},
    nudges: {"test/repo#19": {at: Math.floor(Date.now() / 1000) - 3600, tabId: "tab1", leafId: "leaf1"}}
  }, null, 2));
' "$STATE"
STALL_MIN=0 run_keeper "$WORK/legacy-nudge.out"
expect_exit 0 "legacy nudge state: exits 0"
expect_has $'\tLIVE\t' "legacy nudge state: judged on Orca alone" "$WORK/legacy-nudge.out"
expect_without $'\tERROR\t' "legacy nudge state: nothing is sent to the old pane (the fake orca refuses a send)" "$WORK/legacy-nudge.out"

# --- fresh writes: no action -------------------------------------------------

new_fixture fresh
printf '19\tactive\t{"spec":19,"branch":"spec-19","worktree":"%s","pid":1}\n' "$WT_NATIVE" >>"$FIXTURE/claims.txt"
write_run implement "$(epoch_at 0)"
write_transcript "$(epoch_at 0)"
run_keeper "$WORK/fresh.out"
expect_exit 0 "fresh: exits 0"
expect_without $'\tNUDGE\t' "fresh: no nudge" "$WORK/fresh.out"
expect_without "WOULD_" "fresh: no action" "$WORK/fresh.out"
expect_count "" 0 "fresh: orca send not called" "$ORCA_ACTIONS"
expect_count "" 0 "fresh: Orca is not asked about any worker (the file times already say all is well)" "$ORCA_QUERIES"
expect_without "launched" "fresh: launch-wave not called" "$WORK/launch.log"

# --- handoff reservation: live waits, expired is judged as usual --------------
# The reservation a launch writes has a null pid; its handoff_until_epoch is
# what the state model compares against the time keeper passes in (票 #243).
new_fixture handoff-live
printf '19\tactive\t{"spec":19,"branch":"spec-19","worktree":"%s","pid":null,"handoff":"fresh","handoff_until_epoch":%s}\n' \
  "$WT_NATIVE" "$(( $(date +%s) + 600 ))" >>"$FIXTURE/claims.txt"
run_keeper "$WORK/handoff-live.out"
expect_exit 0 "a live handoff reservation exits 0"
expect_has $'\tSKIP\tclaim 处于交接预留期，等待会话接管' "a live reservation is waited for" "$WORK/handoff-live.out"
expect_without "launched" "a live reservation launches nothing" "$WORK/launch.log"

new_fixture handoff-expired
printf '19\tactive\t{"spec":19,"branch":"spec-19","worktree":"%s","pid":null,"handoff":"fresh","handoff_until_epoch":%s}\n' \
  "$WT_NATIVE" "$(( $(date +%s) - 60 ))" >>"$FIXTURE/claims.txt"
run_keeper "$WORK/handoff-expired.out"
expect_exit 0 "an expired handoff reservation exits 0"
expect_without '交接预留期' "an expired reservation is no longer waited for" "$WORK/handoff-expired.out"

# --- legacy reports: keyword fallback ----------------------------------------
# These were written before the two lines existed and carry no category line at
# all. A report that has a category line naming a retired word does not come
# here: it is error without the fallback (the retired blocks above).

new_fixture legacy-am
write_parking '## 停车报告

### 需要你决定
1. GLM 额度用尽（resets 1am Asia/Shanghai），等重置。' "2020-01-01T23:23:00+08:00"
run_keeper "$WORK/legacy-am.out"
expect_exit 0 "legacy am: exits 0"
expect_has $'\tRESUME\t' "legacy am: 1am resolves to the reset that already passed" "$WORK/legacy-am.out"

new_fixture legacy-quota
write_parking '## 停车报告

### 需要你决定
1. GLM 额度用尽，等待重置。

### 现状
重置时间 2026-11-25T00:00:00+0800'
run_keeper "$WORK/legacy-quota.out"
expect_exit 0 "legacy quota: exits 0"
expect_has $'\tRESUME\t' "legacy quota: classifies as quota and resumes" "$WORK/legacy-quota.out"
expect_count "" 0 "legacy quota: no decision notification" "$NOTIFY_LOG"
expect_has "--only 19 --apply" "legacy quota: launch-wave resumes" "$WORK/launch.log"

new_fixture legacy-error
write_parking '## 停车报告

### 需要你决定
1. 这里的取舍需要你拍板。

### 现状
分支 spec-19 已合并三张票。'
run_keeper "$WORK/legacy-error-1.out"
expect_exit 0 "legacy error: exits 0"
expect_has "停车待你决定" "legacy error: notifies once" "$NOTIFY_LOG"
expect_without "launched" "legacy error: never resumes" "$WORK/launch.log"
run_keeper "$WORK/legacy-error-2.out"
expect_exit 0 "legacy error second round: exits 0"
expect_count "" 1 "legacy error: notifies only once" "$NOTIFY_LOG"
# Without a quota keyword the fallback is error, the category keeper only
# notifies (票 #70: it was decision before the table narrowed).
expect_has "已通知过（error）" "legacy error: the non-quota fallback is error" "$WORK/legacy-error-2.out"

# --- dry-run writes nothing --------------------------------------------------

new_fixture dry-run
write_parking '## 停车报告

停车类别：transient
可恢复时间：无'
run_keeper "$WORK/dry-run.out" --dry-run
expect_exit 0 "dry-run: exits 0"
expect_has $'\tWOULD_RESUME\t' "dry-run: prints the resume it would do" "$WORK/dry-run.out"
expect_no_file "$STATE" "dry-run: writes no state"
expect_count "" 0 "dry-run: sends no notification" "$NOTIFY_LOG"
expect_without "launched" "dry-run: calls no launch-wave" "$WORK/launch.log"
expect_count "" 0 "dry-run: writes no orca action" "$ORCA_ACTIONS"

# --- non-auto_land repository ------------------------------------------------

new_fixture no-auto-land
cat >"$WORK/launch-state/test__repo.json" <<'JSON'
{"workers": 4, "specs": 2, "apart": [], "auto_land": false, "updated": "2026-11-26T00:00:00Z"}
JSON
run_keeper "$WORK/no-auto-land.out"
expect_exit 0 "auto_land false: exits 0"
expect_has "auto_land=false" "auto_land false: logs the skip" "$WORK/no-auto-land.out"
expect_count "" 0 "auto_land false: gh is not called" "$WORK/gh.log"
expect_without "launched" "auto_land false: launches nothing" "$WORK/launch.log"

# Unreadable or non-boolean auto_land keeps the default of processing the
# repository: only the literal boolean false withholds it (票 #244).
new_fixture invalid-auto-land
printf '%s\n' 'not json {' >"$WORK/launch-state/test__repo.json"
run_keeper "$WORK/invalid-auto-land.out"
expect_exit 0 "invalid JSON state: exits 0"
expect_without "auto_land=false" "invalid JSON state: not skipped as auto_land=false" "$WORK/invalid-auto-land.out"
expect_count "issue list" 1 "invalid JSON state: the repository is processed" "$WORK/gh.log"

new_fixture string-false-auto-land
printf '%s\n' '{"workers": 4, "specs": 2, "apart": [], "auto_land": "false", "updated": "2026-11-26T00:00:00Z"}' >"$WORK/launch-state/test__repo.json"
run_keeper "$WORK/string-false-auto-land.out"
expect_exit 0 "string false auto_land: exits 0"
expect_without "auto_land=false" "string false auto_land: not skipped" "$WORK/string-false-auto-land.out"
expect_count "issue list" 1 "string false auto_land: the repository is processed" "$WORK/gh.log"

# --- lock conflict -----------------------------------------------------------

new_fixture lock
touch "$FIXTURE/lock-held"
run_keeper "$WORK/lock.out"
expect_exit 0 "lock conflict: exits 0"
expect_has "LOCK" "lock conflict: logs the lock" "$WORK/lock.out"
expect_count "" 0 "lock conflict: gh is not called" "$WORK/gh.log"

# --- gh failure is reported, not fatal ---------------------------------------

new_fixture gh-error
touch "$FIXTURE/gh-fail"
run_keeper "$WORK/gh-error.out"
expect_exit 0 "gh error: exits 0"
expect_has "ERROR" "gh error: logs the failure" "$WORK/gh-error.out"
expect_has "gh: rate limited" "gh error: carries the gh message" "$WORK/gh-error.out"
expect_without "launched" "gh error: launches nothing" "$WORK/launch.log"

# --- pause flag --------------------------------------------------------------

new_fixture paused
touch "$(dirname "$STATE")/paused"
run_keeper "$WORK/paused.out"
expect_exit 0 "paused: exits 0"
expect_has "PAUSED" "paused: logs the pause" "$WORK/paused.out"
expect_count "" 0 "paused: gh is not called" "$WORK/gh.log"
expect_count "" 0 "paused: the sweep is not called" "$SWEEP_LOG"

# --- the sweep of abandoned worktrees (规格 #26) ------------------------------
# Once a round, after the repositories, in keeper's own mode: a real round
# logs every removal, --dry-run passes --dry-run on and logs what would go,
# --repo is passed through, and a sweep that fails is reported, never fatal.

new_fixture sweep
touch "$FIXTURE/sweep-remove"
run_keeper "$WORK/sweep.out"
expect_exit 0 "sweep: exits 0"
expect_count "" 1 "sweep: called once, with no argument" "$SWEEP_LOG"
expect_same "" "$(cat "$SWEEP_LOG")" "sweep: a plain round passes no argument"
expect_has "SWEEP_GH=$BIN/gh" "sweep: the gh seam (SWEEP_GH) is passed through" "$SWEEP_ENV_LOG"
expect_has $'\tSWEEP\t' "sweep: the summary is logged" "$WORK/sweep.out"
expect_has "removed=1" "sweep: the summary carries the counts" "$WORK/sweep.out"
expect_has $'\tREMOVE_WORKTREE\t' "sweep: a removal is logged" "$WORK/sweep.out"
expect_has "/w/wt-spec-22" "sweep: the removal names the worktree" "$WORK/sweep.out"
expect_without "/w/repo" "sweep: a kept worktree is not logged one by one" "$WORK/sweep.out"
expect_count "" 0 "sweep: the round asks no orca action for it" "$ORCA_ACTIONS"

new_fixture sweep-dry
touch "$FIXTURE/sweep-would"
run_keeper "$WORK/sweep-dry.out" --dry-run
expect_exit 0 "sweep --dry-run: exits 0"
expect_same "--dry-run" "$(cat "$SWEEP_LOG")" "sweep --dry-run: --dry-run is passed on"
expect_has $'\tWOULD_REMOVE_WORKTREE\t' "sweep --dry-run: logs what would go" "$WORK/sweep-dry.out"
expect_without $'\tREMOVE_WORKTREE\t' "sweep --dry-run: logs no removal" "$WORK/sweep-dry.out"

new_fixture sweep-repo
run_keeper "$WORK/sweep-repo.out" --repo test/repo
expect_exit 0 "sweep --repo: exits 0"
expect_has "--repo test/repo" "sweep --repo: --repo is passed on" "$SWEEP_LOG"

new_fixture sweep-fail
touch "$FIXTURE/sweep-fail"
run_keeper "$WORK/sweep-fail.out"
expect_exit 0 "sweep failure: exits 0"
expect_has "sweep-worktrees.sh" "sweep failure: is reported with the script's name" "$WORK/sweep-fail.out"
expect_has "orca offline" "sweep failure: carries the sweep's message" "$WORK/sweep-fail.out"
expect_has $'\tERROR\t' "sweep failure: is logged as an error" "$WORK/sweep-fail.out"
expect_has $'\tROUND\tend' "sweep failure: the round still ends" "$WORK/sweep-fail.out"

new_fixture sweep-missing
SWEEP_SCRIPT=$BIN/no-such-sweep.sh
run_keeper "$WORK/sweep-missing.out"
SWEEP_SCRIPT=$BIN/sweep-worktrees.sh
expect_exit 0 "sweep missing: exits 0"
expect_has "sweep-worktrees.sh" "sweep missing: is reported" "$WORK/sweep-missing.out"
expect_has $'\tSKIP\t' "sweep missing: is a skip" "$WORK/sweep-missing.out"

# --- default state and log directories (规格 #104 票 #111) -------------------
# Without --state, keeper writes its state to
# ~/.local/state/implement-spec-split/state.json and its action log beside it
# (actions.log) -- never ~/ops. KEEPER_STATE / KEEPER_LOG still win over the
# default, and --state still wins over KEEPER_STATE. The old default is gone
# from the usage text too.

new_fixture default-state
DEFAULT_HOME=$WORK/home-default
rm -rf "$DEFAULT_HOME"
mkdir -p "$DEFAULT_HOME"
write_parking '## 停车报告

停车类别：quota
可恢复时间：2026-11-25T00:00:00+0800'
run_keeper_at "$DEFAULT_HOME" "$WORK/default-state.out"
expect_exit 0 "default state: exits 0"
expect_has $'\tRESUME\t' "default state: a due quota park is resumed" "$WORK/default-state.out"
expect_file "$DEFAULT_HOME/.local/state/implement-spec-split/state.json" "default state file lands in ~/.local/state/implement-spec-split/state.json"
expect_file "$DEFAULT_HOME/.local/state/implement-spec-split/actions.log" "default log lands in ~/.local/state/implement-spec-split/actions.log"
expect_has $'\tRESUME\t' "default log: the resumed action is in actions.log" "$DEFAULT_HOME/.local/state/implement-spec-split/actions.log"
expect_no_file "$DEFAULT_HOME/ops/state/spec-keeper/state.json" "default state: nothing is written under ~/ops"
expect_no_file "$DEFAULT_HOME/ops/var/log/spec-keeper.actions.log" "default log: nothing is written under ~/ops"
expect_no_file "$DEFAULT_HOME/.cache/implement-spec-split/keeper-state.json" "default state: the old fallback location is not used"

# The environment overrides still win over the default.
new_fixture default-override
OVERRIDE_HOME=$WORK/home-override
rm -rf "$OVERRIDE_HOME" "$WORK/override"
mkdir -p "$OVERRIDE_HOME"
write_parking '## 停车报告

停车类别：quota
可恢复时间：2026-11-25T00:00:00+0800'
KEEPER_EXTRA_ENV="KEEPER_STATE=$WORK/override/state.json KEEPER_LOG=$WORK/override/actions.log" \
  run_keeper_at "$OVERRIDE_HOME" "$WORK/default-override.out"
KEEPER_EXTRA_ENV=
expect_exit 0 "KEEPER_STATE / KEEPER_LOG: exits 0"
expect_file "$WORK/override/state.json" "KEEPER_STATE still overrides the default state file"
expect_file "$WORK/override/actions.log" "KEEPER_LOG still overrides the default action log"
expect_no_file "$OVERRIDE_HOME/.local/state/implement-spec-split/state.json" "KEEPER_STATE: nothing lands in the default directory"

# --state wins over KEEPER_STATE.
new_fixture default-precedence
PRECEDENCE_HOME=$WORK/home-precedence
rm -rf "$PRECEDENCE_HOME" "$WORK/explicit" "$WORK/override"
mkdir -p "$PRECEDENCE_HOME"
write_parking '## 停车报告

停车类别：quota
可恢复时间：2026-11-25T00:00:00+0800'
KEEPER_EXTRA_ENV="KEEPER_STATE=$WORK/override/wrong.json" \
  run_keeper_at "$PRECEDENCE_HOME" "$WORK/default-precedence.out" --state "$WORK/explicit/state.json"
KEEPER_EXTRA_ENV=
expect_exit 0 "--state over KEEPER_STATE: exits 0"
expect_file "$WORK/explicit/state.json" "--state still wins over KEEPER_STATE"
expect_no_file "$WORK/override/wrong.json" "--state over KEEPER_STATE: the override path is not written"

# The usage text names the new default and no longer the old ~/ops one.
bash "$SCRIPT" --help > "$WORK/help.out" 2>&1
expect_has "~/.local/state/implement-spec-split/state.json" "usage: the default state file is the new directory" "$WORK/help.out"
expect_without "~/ops" "usage: the old ~/ops default is gone" "$WORK/help.out"

# --- the shared guard on PATH was never called --------------------------------
# Every case runs keeper.sh with the shared refusing guard as `orca` on PATH;
# the fake is reached only through ISS_ORCA. A nonempty guard log means some
# round started Orca by bare name instead.
expect_same "" "$(cat "$ORCA_GUARD_LOG" 2>/dev/null)" \
  "no run calls the orca on PATH instead of ISS_ORCA (the shared guard was never called)"

printf '\n%s\n' "passed=$PASSED failed=$FAILED"
printf 'KEEPER_COUNT=%d\n' "$PASSED"
[ "$FAILED" -eq 0 ] || printf 'KEEPER_FAILED=%d\n' "$FAILED"
[ "$FAILED" -eq 0 ]

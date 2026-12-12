#!/usr/bin/env bash
# Isolated shared-fake-Orca tests for scripts/stage-dispatch.sh, the Stage
# dispatch module (issue #41). Orca is the shared fake
# (scripts/testing/fake-orca.sh, #255) outside PATH, named by ISS_ORCA; what it
# answers -- worktree create/rm, terminal create/close/read, worker-start
# /show/release, check -- is scenario data addressed by command family/
# subcommand under a per-case scenario root, its ordered entries the same-address
# queue (agent_unconfigured's first-n refusals are n failure entries ahead of the
# success entry). The side effects the product depends on are scenario hooks:
# worktree create makes the child directory it reports and worker-start records
# the Task file it was given. Answers come only from the entry (stdout, or ref);
# a hook owns its side effect and writes no answer content to stdout/stderr.
# Every call lands in the fake's one call log, which
# the assertions read rendered rather than through the old inline ARG-line log.
# The shared guard `orca` on the tests' PATH refuses every call and logs any it
# gets, so a wrapper that stops going through ISS_ORCA fails here instead of
# reaching the real Orca. The launchers the route names are fakes on PATH that
# record a start and fail: the module may only look them up, Orca's terminal
# starts them. The Stage route table is the real scripts/stage-route.sh reading
# a table of this test's own (ISS_STAGE_ROUTE_FILE). The headless executors are
# fakes swapped in through the module's test hooks. No real Orca, no launcher,
# no network.

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT=$ROOT/scripts/stage-dispatch.sh
# A `path:` selector handed to Orca is the native form a non-MSYS program reads
# (Rule 3, lib-platform.sh), so expect that same form; on macOS it is the
# physical POSIX path the test builds.
# shellcheck source=lib-platform.sh
source "$ROOT/scripts/lib-platform.sh"
# The original receipt files a case can reference unchanged, so a receipt the
# suite uses as-is is not copied a second time.
RECEIPTS=$ROOT/scripts/testing/orca-fixtures
WORK=$(mktemp -d "${TMPDIR:-/tmp}/stage-dispatch-test.XXXXXX")
# macOS /var is a symlink to /private/var: the module hands Orca physical
# paths (a path: selector must be canonical), so the test compares those.
WORK=$(cd "$WORK" && pwd -P)
BIN=$WORK/bin
ORCA_BIN=$WORK/orca-bin
# A Windows-flavoured PATH prefix: Git Bash's uname -s and a fake cygpath. Only
# a case that sets EXTRA_PATH_PREFIX puts them ahead of BIN, so every other
# case reads the host's real platform.
WIN_BIN=$WORK/win-bin
# The rendered call log the assertions read (one line per call, its argv words
# space-joined) and the guard log (FAKE_ORCA_GUARD_LOG).
ORCA_LOG=$WORK/orca.log
GUARD_LOG=$WORK/guard.log
LAUNCHER_LOG=$WORK/launcher.log
FAKE_LOG=$WORK/fake.log
CLAUDE_LOG=$WORK/claude.log
SPEC_LOG=$WORK/spec.md
# The unit separator the fake's raw call log uses between argv words, and the
# current run's raw log, scenario root and run directory (replaced by every
# run_module: a fresh run directory resets the queue and the call log together).
US=$'\x1f'
ORCA_CALLS=
ORCA_SCENARIO=
ORCA_RUNTIME=
ORCA_CASE_N=0
STAGE_ROUTE_FILE=$WORK/stage-route
RUN_DIR=$WORK/runs/implement-spec-split-26-20261128-0900
REPO=$WORK/repo
SPEC_WT=$WORK/wt/spec-26
TICKET_WT=$WORK/wt/spec-26-t41
PASSED=0
FAILED=0
RUN_EXIT=
RUN_STDOUT=$WORK/stdout.txt
RUN_STDERR=$WORK/stderr.txt

# The table and HOME of this test alone: the module and stage-route.sh never
# look at the user's real ~/.claude/state.
: > "$STAGE_ROUTE_FILE"
mkdir -p "$WORK/home"
export ISS_STAGE_ROUTE_FILE=$STAGE_ROUTE_FILE
export HOME=$WORK/home

record() {
  status=$1
  name=$2
  detail=${3:-}
  if [ "$status" = PASS ]; then
    printf 'PASS %s\n' "$name"
    PASSED=$((PASSED + 1))
  elif [ "$status" = SKIP ]; then
    printf 'SKIP %s: %s\n' "$name" "$detail"
  else
    printf 'FAIL %s%s\n' "$name" "${detail:+: $detail}"
    FAILED=$((FAILED + 1))
  fi
}

# Cross-platform fault injection (ticket #270), shared with the other suites:
# the deny_*/grant_* helpers live in scripts/testing/deny-grant.sh, which
# documents the probe contract and the #212 assertion-level SKIP it enables.
# shellcheck source=testing/deny-grant.sh
. "$ROOT/scripts/testing/deny-grant.sh"

expect_exit() {
  expected=$1
  name=$2
  if [ "$RUN_EXIT" -eq "$expected" ]; then
    record PASS "$name"
  else
    record FAIL "$name" "exit=$RUN_EXIT, expected=$expected; stderr=$(head -c 300 "$RUN_STDERR")"
  fi
}

expect_file_has() {
  text=$1
  name=$2
  file=$3
  if grep -Fq -- "$text" "$file" 2>/dev/null; then
    record PASS "$name"
  else
    record FAIL "$name" "missing [$text] in $(basename "$file")"
  fi
}

expect_file_without() {
  text=$1
  name=$2
  file=$3
  if grep -Fq -- "$text" "$file" 2>/dev/null; then
    record FAIL "$name" "unexpected [$text] in $(basename "$file")"
  else
    record PASS "$name"
  fi
}

expect_stdout() { # expected name
  actual=$(cat "$RUN_STDOUT" 2>/dev/null)
  if [ "$actual" = "$1" ]; then
    record PASS "$2"
  else
    record FAIL "$2" "stdout=[$actual], expected [$1]"
  fi
}

expect_count() { # text expected name file
  actual=$(grep -Fc -- "$1" "$4" 2>/dev/null || true)
  if [ "$actual" -eq "$2" ]; then
    record PASS "$3"
  else
    record FAIL "$3" "count=$actual, expected=$2"
  fi
}

# The Orca subcommands the unified call log holds, in order, space separated
# (each call's second argv word: create, worker-start, check, read, close, rm).
orca_sequence() {
  awk 'NF >= 2 { print $2 }' "$ORCA_LOG" 2>/dev/null | tr '\n' ' '
}

# Whether some call's first two argv words are exactly <address> (`worktree
# create`, `orchestration worker-start`, `terminal read`, ...).
orca_called() { # address
  grep -q -E -- "^$1( |\$)" "$ORCA_LOG" 2>/dev/null
}

# Whether some call carries <word> as one whole argument. Read from the raw
# call log's fields, so `--run` is not satisfied by a longer flag spelling like
# `--run-id` and a word inside a space-carrying value cannot answer it.
expect_log_arg() { # word name
  if awk -F "$US" -v want="$1" '{ for (i = 1; i <= NF; i++) if ($i == want) { found = 1; exit } } END { exit found ? 0 : 1 }' "$ORCA_CALLS" 2>/dev/null; then
    record PASS "$2"
  else
    record FAIL "$2" "no [$1] argument in $(basename "$ORCA_CALLS")"
  fi
}

# The argv word after the n-th occurrence of a flag in the current run's raw
# call log, or nothing. The raw log separates arguments with the unit
# separator, so a value that itself contains spaces (the terminal command)
# survives; the rendered view could not tell those words apart.
value_after() { # flag n
  [ -f "$ORCA_CALLS" ] || return 0
  awk -F "$US" -v flag="$1" -v want="${2:-1}" '{
    for (i = 1; i < NF; i++) if ($i == flag) { seen++; if (seen == want) { print $(i + 1); exit } }
  }' "$ORCA_CALLS"
}

# The command the fake orca was last told to run in a terminal.
terminal_command() { value_after --command 1; }

# The launch.sh path that command names (`bash "<path>"`), or nothing. Since
# ADR 0005 the terminal command is one bash invocation of the generated script.
launch_script() {
  local command
  command=$(terminal_command)
  case "$command" in
    'bash "'*'"') command=${command#bash \"}; printf '%s' "${command%\"}" ;;
    *) printf '' ;;
  esac
}

# The terminal command is `bash "<launch.sh>"` and that file exists.
expect_terminal_bash() { # name
  local command script
  command=$(terminal_command)
  script=$(launch_script)
  if [ -n "$script" ] && [ "$command" = "bash \"$script\"" ] && [ -f "$script" ]; then
    record PASS "$1"
  else
    record FAIL "$1" "command=[$command]"
  fi
}

# The generated launch.sh contains <text> (the launcher line, quoted for bash).
expect_launch_script() { # text name
  local script
  script=$(launch_script)
  if [ -n "$script" ] && grep -Fq -- "$1" "$script" 2>/dev/null; then
    record PASS "$2"
  else
    record FAIL "$2" "launch script [${script:-none}] has no [$1]"
  fi
}

# The generated launch.sh records the exit code beside itself, in the dispatch
# directory the module reads it from. On Windows the terminal command names
# launch.sh in the native spelling while the script records the shell's, so
# compare the two directories physicalised (or, if a spelling cannot be
# entered, their last segment) instead of matching the spelling literally.
expect_launch_exit_code() { # name
  local script recorded script_dir recorded_dir
  script=$(launch_script)
  recorded=$(sed -n 's/^.*echo \$? > //p' "$script" 2>/dev/null | tail -n 1)
  if [ -z "$script" ] || [ -z "$recorded" ] || [ "${recorded##*/}" != exit-code ]; then
    record FAIL "$1" "launch script [${script:-none}]"
    return
  fi
  script_dir=$(cd "${script%/*}" 2>/dev/null && pwd -P) || script_dir=
  recorded_dir=$(cd "${recorded%/*}" 2>/dev/null && pwd -P) || recorded_dir=
  if [ -z "$script_dir" ] || [ -z "$recorded_dir" ]; then
    script_dir=${script%/*}
    script_dir=${script_dir##*/}
    recorded_dir=${recorded%/*}
    recorded_dir=${recorded_dir##*/}
  fi
  if [ "$script_dir" = "$recorded_dir" ]; then
    record PASS "$1"
  else
    record FAIL "$1" "launch script [${script:-none}]"
  fi
}

# One field of a JSON file, or nothing when the file has no such field.
json_field() { # file dotted.path
  node -e '
    const fs = require("fs");
    let root;
    try { root = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); } catch { process.exit(1); }
    let value = root;
    for (const key of process.argv[2].split(".")) {
      if (value === null || value === undefined) break;
      value = value[key];
    }
    if (value === undefined || value === null) process.exit(1);
    process.stdout.write(typeof value === "string" ? value : JSON.stringify(value));
  ' "$@"
}

expect_json() { # expected name file dotted.path
  actual=$(json_field "$3" "$4")
  if [ "$actual" = "$1" ]; then
    record PASS "$2"
  else
    record FAIL "$2" "got [$actual], expected [$1]"
  fi
}

# Sets a route through the real table script, the way /grill-router does.
set_route() { # <stage>=<profile>/<model>/<effort>
  "$ROOT/scripts/stage-route.sh" use "$1" >/dev/null 2>&1
}

# The repository the module dispatches in: a main checkout with the Spec
# worktree on the Integration branch beside it, as Orca's worktree create
# leaves them.
git init --quiet --initial-branch=main "$REPO" || exit 1
git -C "$REPO" config user.name test
git -C "$REPO" config user.email test@example.com
git -C "$REPO" config commit.gpgsign false
printf 'test repository\n' > "$REPO/README.md"
git -C "$REPO" add README.md
git -C "$REPO" commit --quiet -m 'initial commit'
git -C "$REPO" worktree add --quiet -b spec-26 "$SPEC_WT" main || exit 1
mkdir -p "$RUN_DIR" "$BIN" "$ORCA_BIN" "$WIN_BIN" || exit 1
# Git Bash reports MINGW; the fake cygpath -m turns an absolute POSIX path into
# the C:/ form a native program reads, and is idempotent like the real one: an
# already-native path (git worktree list on Windows prints C:/...) goes out
# unchanged (run 48895905840, #270: doubling the prefix broke the repo path:
# assertion).
cat > "$WIN_BIN/uname" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "-s" ]; then printf 'MINGW64_NT-10.0-19045\n'; exit 0; fi
printf 'MINGW64_NT-10.0-19045\n'
EOF
cat > "$WIN_BIN/cygpath" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "-m" ]; then
  case "${2:-}" in
    [A-Za-z]:/*) printf '%s\n' "${2:-}" ;;
    *) printf 'C:%s\n' "${2:-}" ;;
  esac
  exit 0
fi
printf '%s\n' "${2:-}"
EOF
chmod +x "$WIN_BIN/uname" "$WIN_BIN/cygpath"
printf '# Ticket 41\n\nImplement the Stage dispatch module.\n' > "$WORK/brief-41.md"

# The shared fake Orca (#255) answers only from the current run's scenario root
# (FAKE_ORCA_FIXTURE_DIR) and keeps its one call log and queue state in the run
# directory (FAKE_ORCA_RUN_DIR); a new run directory resets both together. It
# lives outside PATH, named only through ISS_ORCA.
mkdir -p "$ORCA_BIN"
cp "$ROOT/scripts/testing/fake-orca.sh" "$ORCA_BIN/orca"
chmod +x "$ORCA_BIN/orca"

# Anything on PATH that reaches an orca bypassed the library: the shared guard,
# which refuses every call, logs any it gets, and exits 99.
cp "$ROOT/scripts/testing/guard-orca.sh" "$BIN/orca"
chmod +x "$BIN/orca"
: > "$GUARD_LOG"

# The hooks a scenario entry runs before or after answering; the fake itself
# owns no suite-specific side effect. These carry the two the product depends
# on: the child directory worktree create reports, and the Task file
# worker-start is given.
ORCA_HOOKS=$WORK/orca-hooks
mkdir -p "$ORCA_HOOKS"

cat > "$ORCA_HOOKS/create-worktree.sh" <<'EOF'
#!/usr/bin/env bash
# worktree create makes the child directory it reports, under the create root
# the scenario names, titled by --name, as Orca leaves a new worktree on disk.
# The answer is written to the entry's ref file (never to stdout): the fake owns
# the answer, the hook owns the side effect.
set -u
name=
previous=
for argument in "$@"; do
  if [ "$previous" = --name ]; then name=$argument; fi
  previous=$argument
done
root=$(cat "$FAKE_ORCA_FIXTURE_DIR/create-root")
mkdir -p "$root/$name"
answer=$FAKE_ORCA_FIXTURE_DIR/create-answer.json
tmp=$(mktemp "$FAKE_ORCA_FIXTURE_DIR/.create-answer.XXXXXX")
printf '{"ok":true,"result":{"worktree":{"path":"%s"}}}\n' "$root/$name" > "$tmp"
mv -f "$tmp" "$answer"
EOF

cat > "$ORCA_HOOKS/capture-spec.sh" <<'EOF'
#!/usr/bin/env bash
# worker-start's --spec-file is the Task the module wrote; recording it keeps
# the Task assertions reading the file the module actually delivered.
set -u
previous=
for argument in "$@"; do
  if [ "$previous" = --spec-file ]; then
    cp "$argument" "$(cat "$FAKE_ORCA_FIXTURE_DIR/spec-log")"
  fi
  previous=$argument
done
EOF
chmod +x "$ORCA_HOOKS"/*.sh

# One response entry under <scenario>/<address>/<entry>.
orca_entry() { # address entry-subdir
  mkdir -p "$ORCA_SCENARIO/$1/$2"
  printf '%s\n' "$ORCA_SCENARIO/$1/$2"
}

# A failing answer at <entry>: stderr names the address the way the old inline
# fake did ("fake orca: <family> <sub> failed") and the exit is 70, so the
# product's own message and the passthrough read as before.
fail_answer() { # entry address
  printf 'fake orca: %s failed\n' "$2" > "$1/stderr"
  printf '70\n' > "$1/exit"
}

# worker-start: the agent_unconfigured queue is the first n refusals as n
# failure entries ahead of the success entry (same terminal, same Task, the
# retry heals it); a non-agent_unconfigured failure is the one answer.
build_worker_start() {
  local entry n i start
  if [ "$CASE_START_NO_DISPATCH" = 1 ]; then
    start='{"ok":true,"result":{"state":"ready"}}'
  else
    start='{"ok":true,"result":{"dispatchId":"'"$CASE_DISPATCH_ID"'","taskId":"task_impl","runId":"run_spec26","state":"ready","mode":"terminal","terminal":"term_impl"}}'
  fi
  if [ "$CASE_FAIL" = 'orchestration worker-start' ]; then
    entry=$(orca_entry orchestration/worker-start default)
    fail_answer "$entry" 'orchestration worker-start'
    return 0
  fi
  n=${CASE_START_UNCONFIGURED:-0}
  i=1
  while [ "$i" -le "$n" ]; do
    entry=$(orca_entry orchestration/worker-start entries/$i)
    printf 'error: agent_unconfigured: Terminal term_impl is not running a recognized agent.\n' > "$entry/stderr"
    printf '70\n' > "$entry/exit"
    i=$((i + 1))
  done
  entry=$(orca_entry orchestration/worker-start entries/$((n + 1)))
  printf '%s\n' "$ORCA_HOOKS/capture-spec.sh" > "$entry/before"
  printf '%s\n' "$start" > "$entry/stdout"
  entry=$(orca_entry orchestration/worker-start default)
  printf '%s\n' "$ORCA_HOOKS/capture-spec.sh" > "$entry/before"
  printf '%s\n' "$start" > "$entry/stdout"
}

# worker-show: the concise receipt (unkeyed, empty when a case sets none, so
# release/verify fall back to the sidecar handle) and the full record. The full
# record is keyed on --full, whose selector value is the --json that always
# follows it: the protocol has no "present means selected" key, so a boolean flag
# borrows the next word. If the argument order ever changed, the keyed table would
# miss and the call would fall silently to the address-level default (the concise
# receipt), and the read-model cases would go red.
build_worker_show() {
  local entry n
  mkdir -p "$ORCA_SCENARIO/orchestration/worker-show"
  printf '%s\n' '--full' > "$ORCA_SCENARIO/orchestration/worker-show/keys"
  # Two full-record answers, like close-self's two entries per dispatch: a run
  # that asks worker-show --full twice must not fall to the unkeyed default
  # (which carries the concise receipt) on the second look.
  for n in 1 2; do
    entry=$(orca_entry orchestration/worker-show entries/$n)
    printf '%s\n' '--json' > "$entry/expect-full"
    if [ "$CASE_FAIL" = 'orchestration worker-show' ]; then
      fail_answer "$entry" 'orchestration worker-show'
    elif [ -n "$CASE_SHOW_FULL_JSON" ]; then
      printf '%s\n' "$CASE_SHOW_FULL_JSON" > "$entry/ref"
    else
      printf '%s\n' '{"ok":true,"result":{"worker":{"state":"succeeded","stage":"settled"},"projection":{"provider":null}}}' > "$entry/stdout"
    fi
  done
  entry=$(orca_entry orchestration/worker-show entries/3)
  if [ "$CASE_FAIL" = 'orchestration worker-show' ]; then
    fail_answer "$entry" 'orchestration worker-show'
  elif [ -n "$CASE_SHOW_JSON" ]; then
    printf '%s\n' "$CASE_SHOW_JSON" > "$entry/ref"
  fi
  entry=$(orca_entry orchestration/worker-show default)
  if [ "$CASE_FAIL" = 'orchestration worker-show' ]; then
    fail_answer "$entry" 'orchestration worker-show'
  elif [ -n "$CASE_SHOW_JSON" ]; then
    printf '%s\n' "$CASE_SHOW_JSON" > "$entry/ref"
  fi
}

# One run's scenario: a fresh scenario root and run directory, so its queue and
# call log start empty, built from the CASE_* knobs the case sets.
build_orca_case() {
  local entry
  ORCA_CASE_N=$((ORCA_CASE_N + 1))
  ORCA_SCENARIO=$WORK/orca/case-$ORCA_CASE_N/scenario
  ORCA_RUNTIME=$WORK/orca/case-$ORCA_CASE_N/run
  ORCA_CALLS=$ORCA_RUNTIME/calls.log
  mkdir -p "$ORCA_SCENARIO" "$ORCA_RUNTIME"
  printf '%s\n' "$CASE_CREATE_ROOT" > "$ORCA_SCENARIO/create-root"
  printf '%s\n' "$SPEC_LOG" > "$ORCA_SCENARIO/spec-log"
  # worktree create: the hook makes the child directory and writes the answer to
  # the ref file the entry names; rm always answers.
  entry=$(orca_entry worktree/create default)
  if [ "$CASE_FAIL" = 'worktree create' ]; then
    fail_answer "$entry" 'worktree create'
  else
    printf '%s\n' "$ORCA_SCENARIO/create-answer.json" > "$entry/ref"
    printf '%s\n' "$ORCA_HOOKS/create-worktree.sh" > "$entry/before"
  fi
  entry=$(orca_entry worktree/rm default)
  if [ "$CASE_FAIL" = 'worktree rm' ]; then
    fail_answer "$entry" 'worktree rm'
  else
    printf '%s\n' '{"ok":true,"result":{"removed":true}}' > "$entry/stdout"
  fi
  # terminal create: the handle Orca returns (or none), one per dispatch.
  entry=$(orca_entry terminal/create default)
  if [ "$CASE_FAIL" = 'terminal create' ]; then
    fail_answer "$entry" 'terminal create'
  elif [ "$CASE_CREATE_NO_HANDLE" = 1 ]; then
    printf '%s\n' '{"ok":true,"result":{"terminal":{"tabId":"tab_impl"}}}' > "$entry/stdout"
  else
    printf '%s\n' '{"ok":true,"result":{"terminal":{"handle":"term_impl","tabId":"tab_impl"}}}' > "$entry/stdout"
  fi
  entry=$(orca_entry terminal/close default)
  if [ "$CASE_FAIL" = 'terminal close' ]; then
    fail_answer "$entry" 'terminal close'
  else
    printf '%s\n' '{"ok":true,"result":{"ptyKilled":true}}' > "$entry/stdout"
  fi
  # terminal read: the rendered screen a case sets, or a screen without a
  # status line.
  entry=$(orca_entry terminal/read default)
  if [ "$CASE_FAIL" = 'terminal read' ]; then
    fail_answer "$entry" 'terminal read'
  elif [ -n "$CASE_READ_JSON" ]; then
    printf '%s\n' "$CASE_READ_JSON" > "$entry/ref"
  else
    printf '%s\n' '{"ok":true,"result":{"terminal":{"handle":"term_impl","status":"running","source":"screen","tail":[]}}}' > "$entry/stdout"
  fi
  build_worker_start
  build_worker_show
  # worker-release: always answers.
  entry=$(orca_entry orchestration/worker-release default)
  if [ "$CASE_FAIL" = 'orchestration worker-release' ]; then
    fail_answer "$entry" 'orchestration worker-release'
  else
    printf '%s\n' '{"ok":true,"result":{"state":"released","processAction":"closed_agent_terminal"}}' > "$entry/stdout"
  fi
  # check: the batch the wait takes (empty when a case sets none).
  entry=$(orca_entry orchestration/check default)
  if [ "$CASE_FAIL" = 'orchestration check' ]; then
    fail_answer "$entry" 'orchestration check'
  elif [ -n "$CASE_CHECK_JSON" ]; then
    printf '%s\n' "$CASE_CHECK_JSON" > "$entry/ref"
  fi
}

# The unified call log rendered for the assertions: one line per call, its argv
# words space-joined (a value that carries a space is read off the raw log
# through value_after, never this view).
render_orca_calls() {
  if [ -f "$ORCA_CALLS" ]; then
    tr "$US" ' ' < "$ORCA_CALLS" > "$ORCA_LOG"
  else
    : > "$ORCA_LOG"
  fi
}

# The launchers a route can name: looked up, never started by the module.
for launcher in claude claude-glm claude-flash claude-deepseek codex; do
  cat > "$BIN/$launcher" <<'EOF'
#!/usr/bin/env bash
printf '%s %s\n' "${0##*/}" "$*" >> "$LAUNCHER_LOG"
echo "fake launcher must only be started by Orca's terminal, never by the module" >&2
exit 99
EOF
  chmod +x "$BIN/$launcher"
done

# The headless executors, swapped in through the module's test hooks: they
# record what they were given, write the report where they were told, and exit
# with FAKE_TEST_EXIT.
cat > "$BIN/fake-codex-worker" <<'EOF'
#!/usr/bin/env bash
printf 'codex-worker' > "$FAKE_LOG"
for argument in "$@"; do printf 'ARG %s\n' "$argument" >> "$FAKE_LOG"; done
run_dir=
previous=
for argument in "$@"; do
  if [ "$previous" = --run-dir ]; then run_dir=$argument; fi
  previous=$argument
done
if [ "${FAKE_TEST_EXIT:-0}" = 0 ] && [ -n "$run_dir" ]; then
  printf 'research result\n' > "$run_dir/result.md"
  printf '%s\n' "{\"result_file\":\"$run_dir/result.md\",\"model\":\"glm-5.4\"}" > "$run_dir/status.json"
fi
exit "${FAKE_TEST_EXIT:-0}"
EOF
cat > "$BIN/fake-opus-review" <<'EOF'
#!/usr/bin/env bash
printf 'opus-review' > "$FAKE_LOG"
for argument in "$@"; do printf 'ARG %s\n' "$argument" >> "$FAKE_LOG"; done
out=
previous=
for argument in "$@"; do
  if [ "$previous" = --out ]; then out=$argument; fi
  previous=$argument
done
if [ "${FAKE_TEST_EXIT:-0}" = 0 ] && [ -n "$out" ]; then
  printf 'review findings\n' > "$out"
fi
exit "${FAKE_TEST_EXIT:-0}"
EOF
chmod +x "$BIN/fake-codex-worker" "$BIN/fake-opus-review"

# Stands in for stage-route.sh where the real table cannot produce the fault.
cat > "$WORK/fake-stage-route.sh" <<'EOF'
#!/usr/bin/env bash
if [ "${DISPATCH_TEST_FAKE_ROUTE_EXIT:-0}" != 0 ]; then
  echo "fake stage-route: cannot read the route" >&2
  exit "$DISPATCH_TEST_FAKE_ROUTE_EXIT"
fi
case "$1" in
  --launch) printf '%s\n' "${DISPATCH_TEST_FAKE_LAUNCHER:-claude}" --model opus --effort high ;;
  --print)
    case "$3" in
      profile) printf 'claude\n' ;;
      model) printf 'opus\n' ;;
      effort) printf 'high\n' ;;
    esac
    ;;
esac
EOF
chmod +x "$WORK/fake-stage-route.sh"

# A claude-type research route: what both stage-dispatch and the real
# codex-worker must read so the same route reaches the worker (票 #204). The
# real table refuses research=claude-glm/glm-5.3, so the test supplies this
# table through both STAGE_DISPATCH_STAGE_ROUTE and CODEX_WORKER_STAGE_ROUTE.
cat > "$WORK/fake-claude-route.sh" <<'EOF'
#!/usr/bin/env bash
if [ "${DISPATCH_TEST_FAKE_ROUTE_EXIT:-0}" != 0 ]; then
  echo "fake claude stage-route: cannot read the route" >&2
  exit "$DISPATCH_TEST_FAKE_ROUTE_EXIT"
fi
case "$1" in
  --launch) printf '%s\n' claude-glm -p --model 'glm-5.3[1m]' --effort high ;;
  --print)
    case "$3" in
      profile) printf 'claude-glm\n' ;;
      model) printf 'glm-5.3\n' ;;
      effort) printf 'high\n' ;;
      until) printf '\n' ;;
    esac
    ;;
esac
EOF
chmod +x "$WORK/fake-claude-route.sh"

# The claude launcher the real worker starts on the claude path: records the
# argv it was given and answers with a minimal stream-json run (init, one
# assistant message, a successful result), which the worker normalizes.
mkdir -p "$WORK/claude-bin"
cat > "$WORK/claude-bin/claude-glm" <<'EOF'
#!/usr/bin/env bash
printf 'claude-glm\n' > "$CLAUDE_LOG"
for argument in "$@"; do printf 'ARG %s\n' "$argument" >> "$CLAUDE_LOG"; done
# The prompt arrives on stdin, never argv (规格 #198): record what stdin held so the case
# can prove it was delivered.
prompt=$(cat)
printf 'PROMPT %s\n' "$prompt" >> "$CLAUDE_LOG"
printf '%s\n' '{"type":"system","subtype":"init","session_id":"sess_claude_research"}'
printf '%s\n' '{"type":"assistant","message":{"id":"msg_1","content":[{"type":"text","text":"调研完成。"}]}}'
printf '%s\n' '{"type":"result","subtype":"success","is_error":false,"result":"调研完成。","usage":{"input_tokens":12,"output_tokens":4}}'
exit 0
EOF
chmod +x "$WORK/claude-bin/claude-glm"

# run <module arguments...>
#   Runs the module against a fresh scenario built from the CASE_* knobs a case
#   sets (fresh_case puts them all back), stdout in RUN_STDOUT and stderr in
#   RUN_STDERR, then renders the unified call log for the assertions.
run_module() {
  build_orca_case
  env HOME="$WORK/home" ISS_STAGE_ROUTE_FILE="$STAGE_ROUTE_FILE" \
      ISS_ORCA="$ORCA_BIN/orca" \
      FAKE_ORCA_FIXTURE_DIR="$ORCA_SCENARIO" FAKE_ORCA_RUN_DIR="$ORCA_RUNTIME" \
      FAKE_ORCA_GUARD_LOG="$GUARD_LOG" \
      LAUNCHER_LOG="$LAUNCHER_LOG" FAKE_LOG="$FAKE_LOG" SPEC_LOG="$SPEC_LOG" \
      FAKE_TEST_EXIT="$FAKE_TEST_EXIT" \
      DISPATCH_TEST_FAKE_ROUTE_EXIT="$DISPATCH_TEST_FAKE_ROUTE_EXIT" \
      DISPATCH_TEST_FAKE_LAUNCHER="$DISPATCH_TEST_FAKE_LAUNCHER" \
      ISS_DISPATCH_BARE="$ISS_DISPATCH_BARE" ISS_DISPATCH_LEAN_RULES="$ISS_DISPATCH_LEAN_RULES" \
      ISS_DISPATCH_RETRY_PAUSE_MS="$ISS_DISPATCH_RETRY_PAUSE_MS" \
      STAGE_DISPATCH_CODEX_WORKER="$STAGE_DISPATCH_CODEX_WORKER" \
      STAGE_DISPATCH_OPUS_REVIEW="$STAGE_DISPATCH_OPUS_REVIEW" \
      STAGE_DISPATCH_STAGE_ROUTE="$STAGE_DISPATCH_STAGE_ROUTE" \
      CODEX_WORKER_STAGE_ROUTE="$CODEX_WORKER_STAGE_ROUTE" \
      WORKER_ALLOW_FLASH="$WORKER_ALLOW_FLASH" ISS_WORKER_SLOTS="$ISS_WORKER_SLOTS" \
      CLAUDE_LOG="$CLAUDE_LOG" \
      PATH="${EXTRA_PATH_PREFIX:+$EXTRA_PATH_PREFIX:}$BIN:$PATH" \
      bash "$SCRIPT" "$@" >"$RUN_STDOUT" 2>"$RUN_STDERR" </dev/null
  RUN_EXIT=$?
  render_orca_calls
}

# write_screen <file> <model as the status line shows it> | '' — the rendered
# screen `terminal read --screen --json` returns for a worker's TUI, in the
# shape of a real one (Claude Code's status line `[<model>] │ <dir> git:(…)`
# above the Context and permission lines, docs/orca-smoke-2026-11-27.md 2.1);
# with no model the screen has no status line, as one whose TUI already left.
write_screen() {
  {
    printf '%s\n' '{"ok":true,"result":{"terminal":{"handle":"term_impl","status":"running","source":"screen","truncated":false,"tail":['
    printf '%s\n' '  "  ⏺ Done.",' '  "",'
    [ -z "$2" ] || printf '%s\n' '  "  ['"$2"'] │ spec-26-t41 git:(spec-26-t41)",'
    printf '%s\n' '  "  Context ░░░░ 0%",' '  "  ⏵⏵ bypass permissions on (shift+tab to cycle)"' ']}}}'
  } > "$1"
}

# write_provider <file> <model> | '' — the full worker-show record with that
# model in projection.provider (what Orca read off the TUI), or none.
write_provider() {
  local provider=null
  [ -z "$2" ] || provider='{"id":"claude","model":"'"$2"'"}'
  printf '%s\n' '{"ok":true,"result":{"worker":{"state":"succeeded","stage":"settled"},"projection":{"provider":'"$provider"'}}}' > "$1"
}

# Starts a case clean: empty logs, a fresh run dir and child worktree path
# (nothing is deleted; each case gets its own), the default routes and every
# knob back. The lean start is on by default, so a case that does not care
# about it names a rules file that does not exist: its start is then a normal
# one whether or not #39 has landed templates/lean-rules.md. The worker's
# screen shows the default route's model in its status line, as a live one
# does; a case that needs another model, or none, writes its own screen.
CASE_N=0
fresh_case() {
  CASE_N=$((CASE_N + 1))
  : > "$ORCA_LOG"
  : > "$LAUNCHER_LOG"
  : > "$FAKE_LOG"
  : > "$CLAUDE_LOG"
  : > "$SPEC_LOG"
  RUN_DIR=$WORK/runs/case-$CASE_N
  mkdir -p "$RUN_DIR"
  TICKET_WT=$WORK/wt/case-$CASE_N/spec-26-t41
  set_route implementation=claude-glm/glm-5.3/high
  set_route research=codex-glm/glm-5.3/high
  set_route review=claude/opus/high
  set_route diagnosis=claude/opus/high
  CASE_CREATE_ROOT=$WORK/wt/case-$CASE_N
  EXTRA_PATH_PREFIX=
  CASE_FAIL=
  CASE_CREATE_NO_HANDLE=0
  CASE_START_NO_DISPATCH=0
  CASE_START_UNCONFIGURED=0
  CASE_DISPATCH_ID=ctx_impl
  CASE_SHOW_JSON=
  CASE_CHECK_JSON=
  write_screen "$WORK/screen-$CASE_N.json" 'glm-5.3[1m]'
  CASE_READ_JSON=$WORK/screen-$CASE_N.json
  CASE_SHOW_FULL_JSON=
  FAKE_TEST_EXIT=0
  DISPATCH_TEST_FAKE_ROUTE_EXIT=0
  DISPATCH_TEST_FAKE_LAUNCHER=claude
  ISS_DISPATCH_BARE=
  ISS_DISPATCH_LEAN_RULES=$WORK/no-such-rules.md
  ISS_DISPATCH_RETRY_PAUSE_MS=
  STAGE_DISPATCH_CODEX_WORKER=$BIN/fake-codex-worker
  STAGE_DISPATCH_OPUS_REVIEW=$BIN/fake-opus-review
  STAGE_DISPATCH_STAGE_ROUTE=$ROOT/scripts/stage-route.sh
  CODEX_WORKER_STAGE_ROUTE=
  WORKER_ALLOW_FLASH=
  # Real codex-worker runs in the claude-type research case; skip its worker
  # slot so the test needs no queue. The fake worker never reads it.
  ISS_WORKER_SLOTS=0
}

fresh_case

# --- usage -----------------------------------------------------------------------

fresh_case
run_module
expect_exit 64 'no subcommand exits 64'
bash "$SCRIPT" --help > "$WORK/help.out" 2>&1
if [ $? -eq 0 ] && grep -q 'Usage: stage-dispatch.sh' "$WORK/help.out"; then
  record PASS '--help prints the usage and exits 0'
else
  record FAIL '--help prints the usage and exits 0'
fi
run_module frobnicate
expect_exit 64 'an unknown subcommand exits 64'
run_module dispatch --stage painting --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
expect_exit 64 'an unknown stage exits 64'
run_module dispatch --stage implementation --role merger --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
expect_exit 64 'an unknown role exits 64'
expect_file_without 'worktree' 'a usage error calls no Orca' "$ORCA_LOG"

fresh_case
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
expect_exit 64 'an interactive dispatch without --run exits 64'
expect_file_has '--run' 'the missing Run is named' "$RUN_STDERR"
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26
expect_exit 64 'an implement dispatch without --ticket exits 64'
run_module dispatch --stage implementation \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
expect_exit 64 'a dispatch without --brief exits 64'
run_module dispatch --stage implementation --brief "$WORK/no-such-brief.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
expect_exit 64 'a dispatch whose Brief file does not exist exits 64'
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --base-branch spec-26 --ticket 41
expect_exit 64 'an implement dispatch without --parent-worktree exits 64'
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$WORK/no-such-worktree" --base-branch spec-26 --ticket 41
expect_exit 64 'an implement dispatch whose parent worktree does not exist exits 64'
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch main --ticket 41
expect_exit 64 'an implement dispatch whose base branch is not spec-<n> exits 64'
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket x
expect_exit 64 'a ticket that is not a number exits 64'
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
expect_exit 64 'a dispatch without --run-dir exits 64'
expect_file_without 'worktree' 'none of the missing arguments calls Orca' "$ORCA_LOG"
expect_file_without 'fake launcher' 'a usage error starts no launcher' "$LAUNCHER_LOG"

# --- the run directory must be outside the Spec worktree --------------------------
# Everything a dispatch writes goes to the run directory so that it outlives the
# worktree, which release removes (User Story 22): a run directory inside the
# Spec worktree is a usage error, judged on physical paths, so a directory not
# created yet and a relative path are caught too. A sibling whose name merely
# starts the same is fine, and a headless stage, which removes no worktree, is
# not checked.

fresh_case
: > "$ORCA_LOG"
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$SPEC_WT" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
expect_exit 64 'a run directory that is the Spec worktree itself exits 64'
expect_file_has 'outside the Spec worktree' 'the refusal says where the run directory has to be' "$RUN_STDERR"
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$SPEC_WT/runs/not-yet" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 42
expect_exit 64 'a run directory under the Spec worktree that does not exist yet exits 64'
if [ -e "$SPEC_WT/runs" ]; then
  record FAIL 'a refused run directory is not created' "$SPEC_WT/runs"
else
  record PASS 'a refused run directory is not created'
fi
(cd "$SPEC_WT" || exit 99
  run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
    --run run_spec26 --run-dir runs/relative --parent-worktree . --base-branch spec-26 --ticket 43
  exit "$RUN_EXIT")
RUN_EXIT=$?
expect_exit 64 'a relative run directory inside the Spec worktree exits 64'
expect_file_has 'inside'" $SPEC_WT" 'the refusal names the worktree the run directory is inside' "$RUN_STDERR"
expect_file_without 'worktree' 'a refused run directory calls no Orca' "$ORCA_LOG"
SIBLING=$WORK/wt/spec-26-sibling
mkdir -p "$SIBLING/runs"
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$SIBLING/runs" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 44
expect_exit 0 'a run directory in a sibling whose name merely starts the same is accepted'
expect_stdout "$SIBLING/runs/dispatch-implement-44.json" 'that dispatch completes as usual'
run_module dispatch --stage research --brief "$WORK/brief-41.md" --run-dir "$SPEC_WT/research-run" --ticket 45 --cwd "$SPEC_WT"
expect_exit 0 'a headless dispatch, which removes no worktree, may keep its run directory anywhere'

# --- the route cannot be read, or its launcher is missing -------------------------

fresh_case
STAGE_DISPATCH_STAGE_ROUTE=$WORK/fake-stage-route.sh
DISPATCH_TEST_FAKE_ROUTE_EXIT=66
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
expect_exit 64 'an unreadable implementation route exits 64'
expect_file_has 'implementation route' 'the unreadable route names its stage' "$RUN_STDERR"
expect_file_without 'worktree' 'an unreadable route calls no Orca' "$ORCA_LOG"

fresh_case
STAGE_DISPATCH_STAGE_ROUTE=$WORK/fake-stage-route.sh
DISPATCH_TEST_FAKE_LAUNCHER=iss-missing-launcher
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
expect_exit 6 'a route whose launcher is not installed exits 6'
expect_file_has 'iss-missing-launcher' 'the missing launcher is named' "$RUN_STDERR"
expect_file_has 'claude / opus / high' 'the missing launcher is reported against its route' "$RUN_STDERR"
expect_file_without 'worktree' 'a missing launcher calls Orca not at all' "$ORCA_LOG"
# The refusal created nothing, so it leaves no sidecar: once the launcher is
# there the same name dispatches again, with no --attempt 2 and no clean-up.
if [ -e "$RUN_DIR/dispatch-implement-41.json" ]; then
  record FAIL 'a missing launcher leaves no sidecar behind' "$RUN_DIR/dispatch-implement-41.json"
else
  record PASS 'a missing launcher leaves no sidecar behind'
fi
DISPATCH_TEST_FAKE_LAUNCHER=claude
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
expect_exit 0 'the same ticket dispatches again once its launcher is there'
expect_stdout "$RUN_DIR/dispatch-implement-41.json" 'the retry takes the name the refused dispatch would have had'

# --- a missing prerequisite is exit 6, not a usage error -----------------------------
# node, and a run directory or a dispatch directory that cannot be created,
# are no misuse of the command line: like a missing launcher, they exit 6 and
# nothing starts (spec #26, review round 3). node is the one prerequisite the
# module checks before any subcommand, and the commands it needs to reach that
# check are bash (env's argv) and dirname (the self-location at the top). On
# macOS and Linux a PATH of this test's own holding symlinks to those two is
# what makes node missing; on Windows a directory of copied msys binaries
# cannot even be executed (run 48895905840, #270: the copy fails to load its
# DLLs, exit 127 before the check), so there the PATH is the real /usr/bin,
# which runs them and holds no node. The probes below must hold either way --
# node invisible, bash and dirname found -- or the fixture cannot be built on
# this platform and the assertions are skipped (#212: the fault is real on the
# other platforms).

fresh_case
if platform_is_windows; then
  NO_NODE_BIN=$(dirname -- "$(command -v dirname)")
else
  NO_NODE_BIN=$WORK/no-node-bin
  mkdir -p "$NO_NODE_BIN"
  ln -s "$(command -v bash)" "$NO_NODE_BIN/bash"
  ln -s "$(command -v dirname)" "$NO_NODE_BIN/dirname"
fi
if [ -n "$NO_NODE_BIN" ] \
   && env PATH="$NO_NODE_BIN" bash -c 'command -v dirname >/dev/null 2>&1' \
   && ! env PATH="$NO_NODE_BIN" bash -c 'command -v node >/dev/null 2>&1'
then
  env PATH="$NO_NODE_BIN" HOME="$WORK/home" bash "$SCRIPT" dispatch --stage implementation \
    --brief "$WORK/brief-41.md" --run run_spec26 --run-dir "$RUN_DIR" \
    --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41 > "$RUN_STDOUT" 2> "$RUN_STDERR" </dev/null
  RUN_EXIT=$?
  expect_exit 6 'a missing node exits 6'
  expect_file_has 'node is required' 'the missing prerequisite is named' "$RUN_STDERR"
  expect_file_without 'Usage:' 'a missing node is not a usage error' "$RUN_STDERR"
else
  record SKIP 'a missing node exits 6' 'this platform cannot build a PATH that hides node and still runs the module (the restricted-PATH probe failed); the fault is real on the other platforms'
  record SKIP 'the missing prerequisite is named' 'this platform cannot build a PATH that hides node and still runs the module (the restricted-PATH probe failed); the fault is real on the other platforms'
  record SKIP 'a missing node is not a usage error' 'this platform cannot build a PATH that hides node and still runs the module (the restricted-PATH probe failed); the fault is real on the other platforms'
fi
printf 'not a directory\n' > "$WORK/not-a-dir"
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$WORK/not-a-dir/runs" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
expect_exit 6 'a run directory that cannot be created exits 6'
expect_file_has 'could not create the run directory' 'the failure is reported' "$RUN_STDERR"
expect_file_without 'Usage:' 'a run directory that cannot be created is not a usage error' "$RUN_STDERR"
expect_file_without 'worktree' 'nothing starts without a run directory' "$ORCA_LOG"
printf 'not a directory\n' > "$RUN_DIR/implement-42"
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 42
expect_exit 6 'a dispatch directory that cannot be created exits 6'
expect_file_has 'could not create the dispatch directory' 'the failure is reported' "$RUN_STDERR"
expect_file_without 'Usage:' 'a dispatch directory that cannot be created is not a usage error' "$RUN_STDERR"
expect_file_without 'worktree' 'nothing starts without a dispatch directory' "$ORCA_LOG"
if [ -e "$RUN_DIR/dispatch-implement-42.json" ]; then
  record FAIL 'no sidecar is written for a dispatch directory that could not be created'
else
  record PASS 'no sidecar is written for a dispatch directory that could not be created'
fi

# --- the default implementation route: child worktree, terminal, adoption --------

fresh_case
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
expect_exit 0 'an implement dispatch on the default route exits 0'
SIDECAR=$RUN_DIR/dispatch-implement-41.json
expect_stdout "$SIDECAR" 'dispatch prints the sidecar path'
SEQUENCE=$(orca_sequence)
if [ "$SEQUENCE" = 'create create worker-start ' ]; then
  record PASS 'Orca is called once each, in order: worktree create, terminal create, worker-start'
else
  record FAIL 'Orca is called once each, in order: worktree create, terminal create, worker-start' "sequence=[$SEQUENCE]"
fi
expect_log_arg '--parent-worktree' 'the child worktree hangs under the Spec worktree'
expect_file_has "path:$(platform_native_path "$SPEC_WT")" 'the parent is the Spec worktree, by path' "$ORCA_LOG"
expect_file_has '--name' 'the child worktree gets the Ticket name' "$ORCA_LOG"
expect_file_has 'spec-26-t41' 'the worktree, the branch and the title all name spec-<n>-t<m>' "$ORCA_LOG"
expect_log_arg '--branch' 'the child gets its own branch'
expect_file_has '--base-branch' 'the child is based on the Integration branch' "$ORCA_LOG"
expect_file_has 'spec-26' 'the base branch is spec-<n>' "$ORCA_LOG"
expect_file_has '--issue' 'the child worktree is filed under the ticket' "$ORCA_LOG"
expect_log_arg 41 'the issue is the ticket number'
if [ "$(value_after --repo 1)" = "path:$(platform_native_path "$REPO")" ]; then
  record PASS 'the repository is the main checkout the Spec worktree belongs to'
else
  record FAIL 'the repository is the main checkout the Spec worktree belongs to' "repo=[$(value_after --repo 1)]"
fi
expect_file_without '--agent' 'no agent is started by worktree create' "$ORCA_LOG"
expect_file_without '--prompt' 'no prompt is passed to worktree create' "$ORCA_LOG"
expect_file_without '--no-parent' 'the child is not created parentless' "$ORCA_LOG"
if [ "$(value_after --worktree 1)" = "path:$(platform_native_path "$TICKET_WT")" ]; then
  record PASS 'the terminal opens in the child worktree Orca created'
else
  record FAIL 'the terminal opens in the child worktree Orca created' "worktree=[$(value_after --worktree 1)]"
fi
expect_file_has 'spec-26 t41' 'the terminal title is spec-<n> t<m>' "$ORCA_LOG"
expect_file_without '--focus' 'the worker terminal opens in the background' "$ORCA_LOG"
expect_terminal_bash 'the terminal command is one bash invocation of launch.sh'
expect_launch_script 'claude-glm --dangerously-skip-permissions --model glm-5.3\[1m\] --effort high; echo $? > ' \
  'the launch script runs the default route: claude-glm, its model in the [1m] form, and the effort, then records the exit code'
expect_launch_exit_code 'the launch script records the exit code where the dispatch reads it'
expect_file_without 'claude-glm' 'the terminal command is no longer the launcher line itself' "$ORCA_LOG"
expect_file_without '--bare' 'with no rules file the default start is a normal one' "$ORCA_LOG"
expect_log_arg '--run' 'worker-start names its Run'
expect_file_has 'run_spec26' 'worker-start targets the given Run' "$ORCA_LOG"
expect_file_has '--terminal' 'worker-start adopts the terminal' "$ORCA_LOG"
expect_file_has 'term_impl' 'worker-start adopts the handle terminal create returned' "$ORCA_LOG"
expect_file_has '--spec-file' 'worker-start reads the Task from a file' "$ORCA_LOG"
expect_file_has '--json' 'worker-start emits JSON' "$ORCA_LOG"
expect_file_has '--timeout-ms' 'worker-start bounds the wait for the worker to take the Task' "$ORCA_LOG"
expect_file_has 'Implement the Stage dispatch module.' 'the Task carries the Brief' "$SPEC_LOG"
expect_file_has 'worker_done' 'the Task tells the worker to report worker_done' "$SPEC_LOG"
expect_file_has '--task-id' 'the Task tells the worker to carry the Task id' "$SPEC_LOG"
expect_file_has "$RUN_DIR/implement-41/report.md" 'the Task names a report path outside the worktree' "$SPEC_LOG"
expect_file_has "$TICKET_WT" 'the Task names the worktree it works in' "$SPEC_LOG"
if [ -s "$LAUNCHER_LOG" ]; then
  record FAIL 'the module never starts the launcher itself' "log=$(cat "$LAUNCHER_LOG")"
else
  record PASS 'the module never starts the launcher itself'
fi
if [ -s "$GUARD_LOG" ]; then
  record FAIL 'the module reaches Orca only through the library' "log=$(cat "$GUARD_LOG")"
else
  record PASS 'the module reaches Orca only through the library'
fi
# The sidecar: what a report needs, outside the worktree.
expect_json implementation 'sidecar names the stage' "$SIDECAR" stage
expect_json implement 'sidecar names the role' "$SIDECAR" role
expect_json 41 'sidecar names the ticket' "$SIDECAR" ticket
expect_json run_spec26 'sidecar names the Run' "$SIDECAR" run_id
expect_json interactive 'sidecar names the form' "$SIDECAR" form
expect_json claude-glm 'sidecar names the route profile' "$SIDECAR" route.profile
expect_json glm-5.3 'sidecar names the route model' "$SIDECAR" route.model
expect_json high 'sidecar names the route effort' "$SIDECAR" route.effort
expect_json claude-glm 'sidecar names the launcher' "$SIDECAR" launcher
expect_json "$(platform_native_path "$SPEC_WT")" 'sidecar names the parent worktree' "$SIDECAR" parent_worktree
expect_json spec-26 'sidecar names the base branch' "$SIDECAR" base_branch
expect_json spec-26-t41 'sidecar names the branch' "$SIDECAR" branch
expect_json "$(platform_native_path "$TICKET_WT")" 'sidecar names the worktree path' "$SIDECAR" worktree
expect_json term_impl 'sidecar names the terminal handle' "$SIDECAR" terminal
expect_json ctx_impl 'sidecar names the dispatch id' "$SIDECAR" dispatch_id
expect_json task_impl 'sidecar names the task id' "$SIDECAR" task_id
expect_json "$(platform_native_path "$RUN_DIR/implement-41/report.md")" 'sidecar names the report path it told the worker' "$SIDECAR" report_path
expect_json false 'sidecar says the start was not a lean one' "$SIDECAR" bare
expect_file_has 'was not found' 'the sidecar bare_note says why: the rules file is missing' "$SIDECAR"
expect_json 1 'sidecar names the attempt' "$SIDECAR" attempt
expect_file_has '本次派发路由：实现（implementation）：claude-glm / glm-5.3 / high' 'the route is reported on stderr' "$RUN_STDERR"

# --- a route change reaches the next dispatch only ---------------------------------
# The verified catalog lists one claude profile for the implementation stage,
# so the real table changes model and effort together and the next dispatch
# follows; the launcher change is covered below through the fake table, as
# test-design-session.sh does for faults the real table cannot produce.

fresh_case
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
BEFORE=$RUN_DIR/dispatch-implement-41.json
cp "$BEFORE" "$WORK/before-sidecar.json"
set_route implementation=claude-glm/glm-5.4/medium
: > "$ORCA_LOG"
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 42
expect_exit 0 'a dispatch after a route change exits 0'
AFTER=$RUN_DIR/dispatch-implement-42.json
expect_json medium 'the next dispatch uses the new route effort' "$AFTER" route.effort
expect_launch_script 'claude-glm --dangerously-skip-permissions --model glm-5.4\[1m\] --effort medium; echo $? > ' \
  'the next dispatch runs the launcher with the new effort'
expect_file_without '--effort high' 'the next dispatch no longer runs the old effort' "$ORCA_LOG"
expect_file_has '本次派发路由：实现（implementation）：claude-glm / glm-5.4 / medium' \
  'the new route is reported on stderr' "$RUN_STDERR"
if cmp -s "$WORK/before-sidecar.json" "$BEFORE"; then
  record PASS 'the sidecar of the earlier dispatch is unchanged'
else
  record FAIL 'the sidecar of the earlier dispatch is unchanged' "$(cat "$BEFORE")"
fi
expect_json high 'the earlier sidecar keeps its route effort' "$BEFORE" route.effort

# The official claude profile (through the fake table): the same command shape,
# with its model unadorned.
set_route implementation=claude-glm/glm-5.4/high
STAGE_DISPATCH_STAGE_ROUTE=$WORK/fake-stage-route.sh
: > "$ORCA_LOG"
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 43
expect_exit 0 'an implementation dispatch on the official claude profile exits 0'
expect_launch_script 'claude --dangerously-skip-permissions --model opus --effort high; echo $? > ' \
  'the official claude route runs claude with --model opus; an unattended worker skips permission prompts'
expect_file_without '\[1m\]' 'the official claude profile passes its model without the [1m] suffix' "$ORCA_LOG"
STAGE_DISPATCH_STAGE_ROUTE=$ROOT/scripts/stage-route.sh

# A codex-glm implementation route cannot open an interactive worker.
set_route implementation=codex-glm/glm-5.4/high
: > "$ORCA_LOG"
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 44
expect_exit 64 'a codex-glm implementation route exits 64'
expect_file_has 'codex-glm / glm-5.4 / high' 'the unusable route is named' "$RUN_STDERR"
expect_file_has 'cannot run an interactive worker' 'the reason is given' "$RUN_STDERR"
expect_file_without 'worktree' 'an unusable route calls Orca not at all' "$ORCA_LOG"
# That refusal created nothing and left no sidecar, so once the route is put
# back the same ticket dispatches again under the same name: no --attempt 2,
# no clean-up (SKILL.md's "fix the route, then dispatch again" holds).
if [ -e "$RUN_DIR/dispatch-implement-44.json" ]; then
  record FAIL 'a refused route leaves no sidecar behind' "$RUN_DIR/dispatch-implement-44.json"
else
  record PASS 'a refused route leaves no sidecar behind'
fi
set_route implementation=claude-glm/glm-5.4/high
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 44
expect_exit 0 'the same ticket dispatches again once the route is put back'
expect_stdout "$RUN_DIR/dispatch-implement-44.json" 'the retry takes the name the refused dispatch would have had'
expect_json 1 'the retry is a first attempt, not a re-brief' "$RUN_DIR/dispatch-implement-44.json" attempt

# The same dispatch name twice: the second is refused; --attempt gives it a
# fresh name, and the first sidecar stays.
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
expect_exit 64 'a second dispatch of the same name exits 64'
expect_file_has 'already has a sidecar' 'the refusal names the existing sidecar' "$RUN_STDERR"
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41 --attempt 2
expect_exit 0 'the same ticket with --attempt 2 exits 0'
expect_stdout "$RUN_DIR/dispatch-implement-41-2.json" 'the second attempt gets its own sidecar name'
expect_json 2 'the second attempt records its attempt number' "$RUN_DIR/dispatch-implement-41-2.json" attempt
if cmp -s "$WORK/before-sidecar.json" "$BEFORE"; then
  record PASS 'a re-brief leaves the first attempt sidecar as it was'
else
  record FAIL 'a re-brief leaves the first attempt sidecar as it was'
fi
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41 --attempt 0
expect_exit 64 '--attempt 0 exits 64'

# --- the lean start: on by default, ISS_DISPATCH_BARE is the opt-out -----------------

# The default rules file is templates/lean-rules.md (landed by #39): whether
# or not it is there, that is the path the sidecar talks about.
fresh_case
ISS_DISPATCH_LEAN_RULES=
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 40
expect_exit 0 'a dispatch with the rules file left to its default exits 0'
expect_file_has 'templates/lean-rules.md' 'the default rules file is templates/lean-rules.md' \
  "$RUN_DIR/dispatch-implement-40.json"

# On (the default: the switch unset), with a rules file: the implementation
# stage starts bare.
fresh_case
printf '%s\n' '# lean rules' 'Commit your work; no hooks here.' > "$WORK/lean-rules.md"
printf '%s\n' '{"mcpServers":{"ssh-manager":{"command":"sshmgr"}}}' > "$WORK/mcp.json"
ISS_DISPATCH_LEAN_RULES=$WORK/lean-rules.md
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41 \
  --mcp-config "$WORK/mcp.json"
expect_exit 0 'a dispatch with the lean start on by default exits 0'
expect_launch_script "claude-glm --dangerously-skip-permissions --model glm-5.3\[1m\] --effort high --bare --append-system-prompt-file $WORK/lean-rules.md --mcp-config $WORK/mcp.json; echo \$? > " \
  'the lean start adds --bare, the rules file and the MCP config after the route arguments'
expect_json true 'the sidecar says the start was a lean one' "$RUN_DIR/dispatch-implement-41.json" bare
expect_file_has "$WORK/lean-rules.md" 'the sidecar bare_note names the rules file' "$RUN_DIR/dispatch-implement-41.json"

# On without a rules file: a normal start, and the sidecar says why.
: > "$ORCA_LOG"
ISS_DISPATCH_LEAN_RULES=$WORK/no-such-rules.md
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 42
expect_exit 0 'a dispatch with the lean start on but no rules file exits 0'
expect_launch_script 'claude-glm --dangerously-skip-permissions --model glm-5.3\[1m\] --effort high; echo $? > ' \
  'no rules file means a normal start'
expect_file_without '--bare' 'no rules file means no --bare' "$ORCA_LOG"
expect_json false 'the sidecar says the start was not a lean one' "$RUN_DIR/dispatch-implement-42.json" bare
expect_file_has 'was not found' 'the sidecar bare_note says the rules file is missing' "$RUN_DIR/dispatch-implement-42.json"
expect_file_has "$WORK/no-such-rules.md" 'the sidecar bare_note names the rules file it looked for' \
  "$RUN_DIR/dispatch-implement-42.json"

# Explicitly off, with a rules file that is there: a normal start, and the
# sidecar says the switch did it. 0, off, no and false all turn it off.
ISS_DISPATCH_BARE=0
ISS_DISPATCH_LEAN_RULES=$WORK/lean-rules.md
: > "$ORCA_LOG"
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 43
expect_exit 0 'a dispatch with ISS_DISPATCH_BARE=0 exits 0'
expect_file_without '--bare' 'ISS_DISPATCH_BARE=0 means no --bare, rules file or not' "$ORCA_LOG"
expect_json false 'the sidecar says ISS_DISPATCH_BARE=0 made the start a normal one' "$RUN_DIR/dispatch-implement-43.json" bare
expect_file_has 'ISS_DISPATCH_BARE=0 turns the lean start off' 'the sidecar bare_note names the switch and its value' \
  "$RUN_DIR/dispatch-implement-43.json"
off_ticket=46
for off in off no false OFF; do
  ISS_DISPATCH_BARE=$off
  : > "$ORCA_LOG"
  run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
    --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket "$off_ticket"
  OFF_SIDECAR=$RUN_DIR/dispatch-implement-$off_ticket.json
  if [ "$RUN_EXIT" -eq 0 ] && [ "$(json_field "$OFF_SIDECAR" bare)" = false ] &&
     ! grep -Fq '--bare' "$ORCA_LOG" && ! grep -Fq '--append-system-prompt-file' "$ORCA_LOG"; then
    record PASS "ISS_DISPATCH_BARE=$off turns the lean start off too"
  else
    record FAIL "ISS_DISPATCH_BARE=$off turns the lean start off too" "exit=$RUN_EXIT, log=$(grep -F '--bare' "$ORCA_LOG")"
  fi
  off_ticket=$((off_ticket + 1))
done

# Any other value is on, 1 included: the switch only ever turns the lean start off.
ISS_DISPATCH_BARE=1
: > "$ORCA_LOG"
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 45
expect_exit 0 'a dispatch with ISS_DISPATCH_BARE=1 exits 0'
expect_launch_script "claude-glm --dangerously-skip-permissions --model glm-5.3\[1m\] --effort high --bare --append-system-prompt-file $WORK/lean-rules.md; echo \$? > " \
  'ISS_DISPATCH_BARE=1 is on, like the default'
expect_json true 'ISS_DISPATCH_BARE=1 records a lean start' "$RUN_DIR/dispatch-implement-45.json" bare

# A fix role gets the lean arguments too, on the same route.
: > "$ORCA_LOG"
run_module dispatch --stage implementation --role fix --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26
expect_exit 0 'a fix dispatch with the lean start on exits 0'
expect_launch_script "claude-glm --dangerously-skip-permissions --model glm-5.3\[1m\] --effort high --bare --append-system-prompt-file $WORK/lean-rules.md; echo \$? > " \
  'a fix role gets the lean arguments as well'

# The merge role never starts lean, whatever the switch and the rules file
# (spec #26, review round 3, trade-off 1 B): it resolves conflicts on the
# Integration branch, where CLAUDE.md and the hooks must stay loaded. The
# sidecar names the role as the reason, and --mcp-config is passed all the
# same, as on any normal start.
: > "$ORCA_LOG"
run_module dispatch --stage implementation --role merge --brief "$WORK/brief-41.md" --ticket 41 \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 \
  --mcp-config "$WORK/mcp.json"
expect_exit 0 'a merge dispatch with the lean start on and a rules file exits 0'
expect_launch_script "claude-glm --dangerously-skip-permissions --model glm-5.3\[1m\] --effort high --mcp-config $WORK/mcp.json; echo \$? > " \
  'the merge role starts normally: no --bare and no rules file, the MCP config still passed'
expect_file_without '--bare' 'the merge dispatch carries no --bare' "$ORCA_LOG"
expect_file_without '--append-system-prompt-file' 'the merge dispatch carries no rules file' "$ORCA_LOG"
expect_json false 'the merge sidecar says the start was not a lean one' "$RUN_DIR/dispatch-merge-41.json" bare
expect_file_has 'the merge role starts normally' 'the merge sidecar bare_note names the role as the reason' \
  "$RUN_DIR/dispatch-merge-41.json"
expect_file_without 'was not found' 'the merge bare_note does not blame the rules file, which is there' \
  "$RUN_DIR/dispatch-merge-41.json"
ISS_DISPATCH_BARE=0
: > "$ORCA_LOG"
run_module dispatch --stage implementation --role merge --brief "$WORK/brief-41.md" --ticket 42 \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26
expect_exit 0 'a merge dispatch with ISS_DISPATCH_BARE=0 exits 0'
expect_file_without '--bare' 'still no --bare with the switch off' "$ORCA_LOG"
expect_file_has 'the merge role starts normally' 'the merge bare_note still names the role, not the switch' \
  "$RUN_DIR/dispatch-merge-42.json"
ISS_DISPATCH_BARE=1

# --- fix and merge roles: in the Spec worktree, no child -----------------------------

fresh_case
run_module dispatch --stage implementation --role fix --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26
expect_exit 0 'a fix dispatch exits 0'
expect_stdout "$RUN_DIR/dispatch-fix.json" 'a fix dispatch without a ticket is named fix'
SEQUENCE=$(orca_sequence)
if [ "$SEQUENCE" = 'create worker-start ' ]; then
  record PASS 'a fix dispatch creates no worktree: only the terminal and the adoption'
else
  record FAIL 'a fix dispatch creates no worktree: only the terminal and the adoption' "sequence=[$SEQUENCE]"
fi
if [ "$(value_after --worktree 1)" = "path:$(platform_native_path "$SPEC_WT")" ]; then
  record PASS 'the fix terminal opens in the Spec worktree'
else
  record FAIL 'the fix terminal opens in the Spec worktree' "worktree=[$(value_after --worktree 1)]"
fi
expect_file_has 'spec-26 fix' 'the fix terminal title is spec-<n> fix' "$ORCA_LOG"
expect_json fix 'the fix sidecar names the role' "$RUN_DIR/dispatch-fix.json" role
expect_json "$(platform_native_path "$SPEC_WT")" 'the fix sidecar names the Spec worktree' "$RUN_DIR/dispatch-fix.json" worktree
expect_json false 'the fix sidecar says no worktree was created' "$RUN_DIR/dispatch-fix.json" worktree_created
expect_json spec-26 'the fix sidecar names the Integration branch' "$RUN_DIR/dispatch-fix.json" branch
expect_json implementation 'the fix sidecar names the implementation stage' "$RUN_DIR/dispatch-fix.json" stage
run_module dispatch --stage implementation --role fix --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
expect_exit 0 'a fix dispatch with a ticket exits 0'
expect_stdout "$RUN_DIR/dispatch-fix-41.json" 'a fix dispatch with a ticket is named fix-<m>'
run_module dispatch --stage implementation --role merge --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
expect_exit 0 'a merge dispatch exits 0'
expect_file_has 'spec-26 merge t41' 'the merge terminal title is spec-<n> merge t<m>' "$ORCA_LOG"
expect_json "$(platform_native_path "$SPEC_WT")" 'the merge sidecar names the Spec worktree' "$RUN_DIR/dispatch-merge-41.json" worktree
run_module dispatch --stage implementation --role merge --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26
expect_exit 64 'a merge dispatch without --ticket exits 64'

# --- Orca failures: each step stops there --------------------------------------------

fresh_case
CASE_FAIL='worktree create'
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
expect_exit 6 'a failing worktree create exits 6'
expect_file_has 'orca worktree create failed' 'the worktree create failure is surfaced' "$RUN_STDERR"
expect_file_has 'fake orca: worktree create failed' "Orca's own error is passed through" "$RUN_STDERR"
if orca_called 'worktree create' && ! orca_called 'terminal create'; then
  record PASS 'a failed worktree create opens no terminal'
else
  record FAIL 'a failed worktree create opens no terminal' "log=$(cat "$ORCA_LOG")"
fi
if json_field "$RUN_DIR/dispatch-implement-41.json" dispatch_id >/dev/null; then
  record FAIL 'an incomplete sidecar carries no dispatch id'
else
  record PASS 'an incomplete sidecar carries no dispatch id'
fi

CASE_FAIL='terminal create'
: > "$ORCA_LOG"
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 42
expect_exit 6 'a failing terminal create exits 6'
expect_file_has 'orca terminal create failed' 'the terminal create failure is surfaced' "$RUN_STDERR"
if orca_called 'orchestration worker-start'; then
  record FAIL 'a failed terminal create adopts nothing'
else
  record PASS 'a failed terminal create adopts nothing'
fi

CASE_FAIL=
CASE_CREATE_NO_HANDLE=1
: > "$ORCA_LOG"
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 43
expect_exit 6 'a terminal create without a handle exits 6'
expect_file_has 'no terminal handle' 'the missing handle is reported' "$RUN_STDERR"
if orca_called 'orchestration worker-start'; then
  record FAIL 'a terminal without a handle is not adopted'
else
  record PASS 'a terminal without a handle is not adopted'
fi

CASE_CREATE_NO_HANDLE=0
CASE_FAIL='orchestration worker-start'
: > "$ORCA_LOG"
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 44
expect_exit 6 'a failing worker-start exits 6'
expect_file_has 'orca orchestration worker-start failed' 'the worker-start failure is surfaced' "$RUN_STDERR"
expect_file_has 'term_impl' 'a failed worker-start names the terminal it left open' "$RUN_STDERR"
expect_json term_impl 'the incomplete sidecar still names the terminal, for a clean-up' "$RUN_DIR/dispatch-implement-44.json" terminal
expect_count 'worker-start' 1 'a worker-start that is not agent_unconfigured is not retried' "$ORCA_LOG"

CASE_FAIL=
CASE_START_NO_DISPATCH=1
: > "$ORCA_LOG"
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 45
expect_exit 6 'a worker-start receipt without a dispatch id exits 6'
expect_file_has 'no dispatch id' 'the missing dispatch id is reported' "$RUN_STDERR"

# --- agent_unconfigured: retried within the start budget, then given up -------------

# Orca's adoption pre-check is a one-shot reading, so a terminal that has just
# opened often reads as no agent at all and the refusal heals within a second.
# That one category is retried, in the same terminal and on the same Task,
# within the start budget; every other failure is not.

fresh_case
ISS_DISPATCH_RETRY_PAUSE_MS=0
CASE_START_UNCONFIGURED=1
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
expect_exit 0 'a worker-start refused once for agent_unconfigured is retried and succeeds'
expect_stdout "$RUN_DIR/dispatch-implement-41.json" 'the retried dispatch completes as usual'
expect_json ctx_impl 'the retried sidecar carries the dispatch id' "$RUN_DIR/dispatch-implement-41.json" dispatch_id
expect_count 'worker-start' 2 'the retry makes exactly two worker-start calls' "$ORCA_LOG"
expect_file_without 'dispatch-refused' 'a successful retry records no refusal' "$RUN_STDERR"

# Two refusals consume the queue's first two failure entries; the third attempt
# takes the success entry after them, so the retry heals on the last budget.
fresh_case
ISS_DISPATCH_RETRY_PAUSE_MS=0
CASE_START_UNCONFIGURED=2
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
expect_exit 0 'a worker-start refused twice for agent_unconfigured is retried and succeeds'
expect_json ctx_impl 'the twice-retried sidecar carries the dispatch id' "$RUN_DIR/dispatch-implement-41.json" dispatch_id
expect_count 'worker-start' 3 'two refusals then success make exactly three worker-start calls' "$ORCA_LOG"
expect_file_without 'dispatch-refused' 'a successful third attempt records no refusal' "$RUN_STDERR"

fresh_case
ISS_DISPATCH_RETRY_PAUSE_MS=0
CASE_START_UNCONFIGURED=3
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41
expect_exit 6 'three agent_unconfigured refusals in a row exit 6'
expect_file_has 'dispatch-refused: agent_unconfigured x3' 'the refusal category is on stderr' "$RUN_STDERR"
expect_file_has 'dispatch-refused: agent_unconfigured x3' 'the refusal category is in the sidecar' \
  "$RUN_DIR/dispatch-implement-41.json"
expect_count 'worker-start' 3 'the refused dispatch makes exactly three worker-start calls' "$ORCA_LOG"
if json_field "$RUN_DIR/dispatch-implement-41.json" dispatch_id >/dev/null; then
  record FAIL 'a refused sidecar carries no dispatch id'
else
  record PASS 'a refused sidecar carries no dispatch id'
fi

# A budget too small even for the first attempt (the clock alone can spend 1ms)
# did not refuse anything: exit 6 says so, and nothing is recorded as refused.
fresh_case
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41 \
  --start-timeout-ms 1
expect_exit 6 'a start budget spent before the first attempt exits 6'
expect_file_has 'spent before the first worker-start attempt' 'the budget-exhausted start says what happened' "$RUN_STDERR"
expect_file_without 'dispatch-refused' 'a start that made no attempt reports no refusal' "$RUN_STDERR"
expect_file_without 'dispatch_refused' 'a start that made no attempt records no refusal' \
  "$RUN_DIR/dispatch-implement-41.json"
expect_count 'worker-start' 0 'a start budget spent before the first attempt calls no worker-start' "$ORCA_LOG"

# The pause is not worth sleeping when the remainder cannot hold it: the
# dispatch gives up at once instead of waiting the last ~1s out for nothing.
fresh_case
CASE_START_UNCONFIGURED=3
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41 \
  --start-timeout-ms 500
expect_exit 6 'a remainder too small for the next pause exits 6 after the first refusal'
expect_file_has 'dispatch-refused: agent_unconfigured x1' 'the refusal before an unaffordable pause is recorded' \
  "$RUN_STDERR"
expect_count 'worker-start' 1 'no attempt is made after an unaffordable pause' "$ORCA_LOG"

# --- --repo names the repository Orca files the worktree under -----------------------

fresh_case
mkdir -p "$WORK/another-checkout"
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41 \
  --repo "$WORK/another-checkout"
expect_exit 0 'a dispatch with --repo exits 0'
if [ "$(value_after --repo 1)" = "path:$(platform_native_path "$WORK/another-checkout")" ]; then
  record PASS '--repo is passed to Orca as the repository'
else
  record FAIL '--repo is passed to Orca as the repository' "repo=[$(value_after --repo 1)]"
fi
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 46 \
  --repo "$WORK/no-such-checkout"
expect_exit 64 'a --repo that is not a directory exits 64'

# The base branch must exist, and a fix or merge role must find the Spec
# worktree on it: that is where its work belongs.
: > "$ORCA_LOG"
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-99 --ticket 47
expect_exit 64 'an implement dispatch whose base branch does not exist exits 64'
expect_file_has 'spec-99' 'the missing base branch is named' "$RUN_STDERR"
if [ -s "$ORCA_LOG" ]; then
  record FAIL 'a missing base branch calls Orca not at all' "log=$(cat "$ORCA_LOG")"
else
  record PASS 'a missing base branch calls Orca not at all'
fi
OTHER_WT=$WORK/wt/other-branch
git -C "$REPO" worktree add --quiet -b other-branch "$OTHER_WT" main
run_module dispatch --stage implementation --role fix --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$OTHER_WT" --base-branch spec-26
expect_exit 64 'a fix dispatch into a worktree not on the Integration branch exits 64'
expect_file_has 'other-branch' 'the branch the worktree is on is named' "$RUN_STDERR"
expect_file_has 'spec-26' 'the expected Integration branch is named' "$RUN_STDERR"

# --- wait: one blocking check, no polling -------------------------------------------

# dispatch_ticket <m> [extra dispatch arguments]: the usual implement dispatch.
dispatch_ticket() {
  local m=$1
  shift
  run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
    --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket "$m" "$@"
}
# write_check <file> <dispatch id> <report path>: a check batch holding that
# one worker_done.
write_check() {
  printf '%s\n' '{"ok":true,"result":{"messages":[{"id":"msg_'"$(basename "$1" .json)"'","type":"worker_done","payload":{"taskId":"task_impl","dispatchId":"'"$2"'","outcome":"succeeded","reportPath":"'"$3"'"}}]}}' > "$1"
}

fresh_case
dispatch_ticket 41
SIDECAR=$RUN_DIR/dispatch-implement-41.json
DISPATCH_DIR=$RUN_DIR/implement-41
printf '%s\n' 'worker report' > "$DISPATCH_DIR/report.md"
run_module wait
expect_exit 64 'wait without --sidecar exits 64'
run_module wait --sidecar "$WORK/no-such-sidecar.json"
expect_exit 64 'wait with a missing sidecar exits 64'
printf '%s\n' 'not json' > "$WORK/not-json.json"
run_module wait --sidecar "$WORK/not-json.json"
expect_exit 64 'wait with a sidecar that is not JSON exits 64'
run_module wait --sidecar "$SIDECAR" --timeout 0
expect_exit 64 'wait with --timeout 0 exits 64'
run_module wait --sidecar "$SIDECAR" --timeout soon
expect_exit 64 'wait with a word for --timeout exits 64'
expect_file_without 'check' 'none of the bad waits asks Orca' "$ORCA_LOG"

# Received: one consuming check that waits, bounded by the timeout.
write_check "$WORK/check-done.json" ctx_impl "$DISPATCH_DIR/report.md"
CASE_CHECK_JSON=$WORK/check-done.json
: > "$ORCA_LOG"
run_module wait --sidecar "$SIDECAR" --timeout 1
expect_exit 0 'wait exits 0 when the worker_done arrives'
expect_stdout "$DISPATCH_DIR/report.md" 'wait prints the report path the worker_done named'
SEQUENCE=$(orca_sequence)
if [ "$SEQUENCE" = 'check ' ]; then
  record PASS 'wait makes exactly one Orca call: check'
else
  record FAIL 'wait makes exactly one Orca call: check' "sequence=[$SEQUENCE]"
fi
CHECK_CALLS=$(grep -c '^orchestration check ' "$ORCA_LOG")
if [ "$CHECK_CALLS" = 1 ]; then
  record PASS 'check is called once, not in a loop'
else
  record FAIL 'check is called once, not in a loop' "calls=$CHECK_CALLS"
fi
expect_log_arg '--run' 'the check names the Run'
expect_file_has 'run_spec26' 'the check targets the dispatch Run' "$ORCA_LOG"
expect_file_has '--types' 'the check wakes on the message type it waits for' "$ORCA_LOG"
expect_file_has 'worker_done' 'the check waits for worker_done alone' "$ORCA_LOG"
expect_file_has '--wait' 'the check is a blocking wait' "$ORCA_LOG"
expect_file_has '--timeout-ms' 'the wait has a timeout' "$ORCA_LOG"
expect_log_arg 1000 'the timeout is converted to milliseconds'
expect_file_without '--peek' 'the coordinator takes rather than peeks' "$ORCA_LOG"
expect_json succeeded 'the sidecar records the outcome' "$SIDECAR" worker_done.outcome
expect_json "$DISPATCH_DIR/report.md" 'the sidecar records the report path' "$SIDECAR" worker_done.report_path
expect_json msg_check-done 'the sidecar records the message id' "$SIDECAR" worker_done.message_id
if [ -s "$DISPATCH_DIR/wait.json" ]; then
  record PASS 'the taken batch is kept in the dispatch dir'
else
  record FAIL 'the taken batch is kept in the dispatch dir'
fi

# A dispatch whose worker_done is already recorded returns at once.
: > "$ORCA_LOG"
run_module wait --sidecar "$SIDECAR" --timeout 1
expect_exit 0 'wait on an already recorded worker_done exits 0'
expect_stdout "$DISPATCH_DIR/report.md" 'wait on an already recorded worker_done still prints the report path'
if [ -s "$ORCA_LOG" ]; then
  record FAIL 'wait on an already recorded worker_done asks Orca nothing' "log=$(cat "$ORCA_LOG")"
else
  record PASS 'wait on an already recorded worker_done asks Orca nothing'
fi

# Timed out: exit 5, one check, and the sidecar has no worker_done.
CASE_CHECK_JSON=$RECEIPTS/check-timed-out.json
CASE_DISPATCH_ID=ctx_42
dispatch_ticket 42
SIDECAR_42=$RUN_DIR/dispatch-implement-42.json
: > "$ORCA_LOG"
run_module wait --sidecar "$SIDECAR_42" --timeout 1
expect_exit 5 'a wait that times out exits 5'
expect_file_has '超时' 'the timeout is reported' "$RUN_STDERR"
expect_file_has 'ctx_42' 'the timeout names the dispatch' "$RUN_STDERR"
expect_file_without 'the check took mail' 'an empty batch (the timeout) is not mistaken for mail taken' "$RUN_STDERR"
CHECK_CALLS=$(grep -c '^orchestration check ' "$ORCA_LOG")
if [ "$CHECK_CALLS" = 1 ]; then
  record PASS 'a timed-out wait made one check and did not retry'
else
  record FAIL 'a timed-out wait made one check and did not retry' "calls=$CHECK_CALLS"
fi
if json_field "$SIDECAR_42" worker_done >/dev/null; then
  record FAIL 'a timed-out wait records no worker_done'
else
  record PASS 'a timed-out wait records no worker_done'
fi

# A check receipt with no result shell is no timeout: the fixed point read it
# as "not timed out" and the wait went on to exit 7; it must not become exit 6
# (审查 Spec 3, trade-off 1 B).
printf '%s\n' '{"ok":true}' > "$WORK/check-no-result.json"
CASE_CHECK_JSON=$WORK/check-no-result.json
: > "$ORCA_LOG"
run_module wait --sidecar "$SIDECAR_42" --timeout 1
expect_exit 7 'a receipt with no result shell is no timeout: exit 7, not 6'

# A primitive receipt root (a JSON string here) is no timeout either: the
# fixed-point expression read it as "not timed out" too; only a null receipt
# is unreadable (审查第 3 轮取舍 2-A, Spec 2).
printf '%s\n' '"not a receipt"' > "$WORK/check-primitive-root.json"
CASE_CHECK_JSON=$WORK/check-primitive-root.json
: > "$ORCA_LOG"
run_module wait --sidecar "$SIDECAR_42" --timeout 1
expect_exit 7 'a primitive receipt root is no timeout: exit 7, not 6'

# Woken by another dispatch's worker_done: that one is recorded, this wait
# returns 7, and the other wait then returns at once.
CASE_DISPATCH_ID=ctx_43
dispatch_ticket 43
SIDECAR_43=$RUN_DIR/dispatch-implement-43.json
CASE_DISPATCH_ID=ctx_44
dispatch_ticket 44
SIDECAR_44=$RUN_DIR/dispatch-implement-44.json
printf '%s\n' 'worker 44 report' > "$RUN_DIR/implement-44/report.md"
write_check "$WORK/check-44.json" ctx_44 "$RUN_DIR/implement-44/report.md"
CASE_CHECK_JSON=$WORK/check-44.json
: > "$ORCA_LOG"
run_module wait --sidecar "$SIDECAR_43" --timeout 1
expect_exit 7 'a wait woken by another dispatch worker_done exits 7'
expect_file_has 'ctx_44' 'the other dispatch is named' "$RUN_STDERR"
expect_json "$RUN_DIR/implement-44/report.md" "the other dispatch's sidecar records its worker_done" "$SIDECAR_44" worker_done.report_path
if json_field "$SIDECAR_43" worker_done >/dev/null; then
  record FAIL "the waiting dispatch's sidecar records nothing"
else
  record PASS "the waiting dispatch's sidecar records nothing"
fi
: > "$ORCA_LOG"
run_module wait --sidecar "$SIDECAR_44" --timeout 1
expect_exit 0 'a wait on the dispatch whose worker_done was recorded already exits 0'
expect_stdout "$RUN_DIR/implement-44/report.md" 'it prints that report path'
if [ -s "$ORCA_LOG" ]; then
  record FAIL 'it asks Orca nothing' "log=$(cat "$ORCA_LOG")"
else
  record PASS 'it asks Orca nothing'
fi

# Woken by mail that is no worker_done (another Ticket's worker asking its
# Spec session, in the same Run; spec #26, review round 3, trade-off 2 B).
# --types narrows what wakes the wait, not what the batch holds, and the
# check took the mail, so it is in no mailbox now but wait.json: it is
# printed on stdout, one line of JSON each, and the wait exits 8 before
# reporting anything else. The caller handles it and waits again.
CASE_DISPATCH_ID=ctx_60
dispatch_ticket 60
SIDECAR_60=$RUN_DIR/dispatch-implement-60.json
printf '%s\n' '{"ok":true,"result":{"messages":[{"id":"msg_ask_1","type":"ask","payload":{"taskId":"task_impl","dispatchId":"ctx_other","subject":"which file?","body":"The Brief names two."}}]}}' \
  > "$WORK/check-ask.json"
CASE_CHECK_JSON=$WORK/check-ask.json
: > "$ORCA_LOG"
run_module wait --sidecar "$SIDECAR_60" --timeout 1
expect_exit 8 'a wait that took mail that is no worker_done exits 8'
expect_stdout '{"id":"msg_ask_1","type":"ask","payload":{"taskId":"task_impl","dispatchId":"ctx_other","subject":"which file?","body":"The Brief names two."}}' \
  'each taken message is printed on stdout as one line of JSON, as Orca gave it'
expect_file_has 'no worker_done' 'stderr says what was taken' "$RUN_STDERR"
expect_file_has 'wait again' 'stderr tells the caller to wait again' "$RUN_STDERR"
if json_field "$SIDECAR_60" worker_done >/dev/null; then
  record FAIL 'a wait that took other mail records no worker_done of its own'
else
  record PASS 'a wait that took other mail records no worker_done of its own'
fi
if grep -Fq '"msg_ask_1"' "$RUN_DIR/implement-60/wait.json" 2>/dev/null; then
  record PASS 'the taken batch is kept in wait.json'
else
  record FAIL 'the taken batch is kept in wait.json'
fi
CHECK_CALLS=$(grep -c '^orchestration check ' "$ORCA_LOG")
if [ "$CHECK_CALLS" = 1 ]; then
  record PASS 'one check, not a loop, took the mail'
else
  record FAIL 'one check, not a loop, took the mail' "calls=$CHECK_CALLS"
fi

# The same batch carrying this dispatch's own worker_done too: the worker_done
# is recorded all the same, but the exit is still 8 (the mail must not hide
# behind a report path), and the next wait returns the report at once.
CASE_DISPATCH_ID=ctx_61
dispatch_ticket 61
SIDECAR_61=$RUN_DIR/dispatch-implement-61.json
printf '%s\n' 'worker 61 report' > "$RUN_DIR/implement-61/report.md"
printf '%s\n' '{"ok":true,"result":{"messages":[{"id":"msg_done_61","type":"worker_done","payload":{"taskId":"task_impl","dispatchId":"ctx_61","outcome":"succeeded","reportPath":"'"$RUN_DIR"'/implement-61/report.md"}},{"id":"msg_ask_2","type":"ask","payload":{"dispatchId":"ctx_other","subject":"and this one?"}}]}}' \
  > "$WORK/check-done-ask.json"
CASE_CHECK_JSON=$WORK/check-done-ask.json
: > "$ORCA_LOG"
run_module wait --sidecar "$SIDECAR_61" --timeout 1
expect_exit 8 'a batch with the own worker_done and other mail still exits 8'
expect_stdout '{"id":"msg_ask_2","type":"ask","payload":{"dispatchId":"ctx_other","subject":"and this one?"}}' \
  'only the mail that is no worker_done is printed'
expect_json "$RUN_DIR/implement-61/report.md" 'the own worker_done in the same batch is recorded all the same' \
  "$SIDECAR_61" worker_done.report_path
: > "$ORCA_LOG"
run_module wait --sidecar "$SIDECAR_61" --timeout 1
expect_exit 0 'the next wait, the mail handled, returns at once'
expect_stdout "$RUN_DIR/implement-61/report.md" 'it prints the report path'
if [ -s "$ORCA_LOG" ]; then
  record FAIL 'it asks Orca nothing' "log=$(cat "$ORCA_LOG")"
else
  record PASS 'it asks Orca nothing'
fi

# Another dispatch's worker_done in the same batch as other mail: recorded,
# and the exit is 8, not 7, since the mail is what the caller must act on
# first; this dispatch's own worker_done is still to come.
CASE_DISPATCH_ID=ctx_62
dispatch_ticket 62
SIDECAR_62=$RUN_DIR/dispatch-implement-62.json
CASE_DISPATCH_ID=ctx_63
dispatch_ticket 63
SIDECAR_63=$RUN_DIR/dispatch-implement-63.json
printf '%s\n' 'worker 63 report' > "$RUN_DIR/implement-63/report.md"
printf '%s\n' '{"ok":true,"result":{"messages":[{"id":"msg_done_63","type":"worker_done","payload":{"dispatchId":"ctx_63","outcome":"succeeded","reportPath":"'"$RUN_DIR"'/implement-63/report.md"}},{"id":"msg_ask_3","type":"ask","payload":{"dispatchId":"ctx_other","subject":"the third"}}]}}' \
  > "$WORK/check-63-ask.json"
CASE_CHECK_JSON=$WORK/check-63-ask.json
: > "$ORCA_LOG"
run_module wait --sidecar "$SIDECAR_62" --timeout 1
expect_exit 8 'a batch with another dispatch worker_done and other mail exits 8, not 7'
expect_stdout '{"id":"msg_ask_3","type":"ask","payload":{"dispatchId":"ctx_other","subject":"the third"}}' \
  'the mail is printed'
expect_json "$RUN_DIR/implement-63/report.md" "the other dispatch's worker_done is recorded all the same" \
  "$SIDECAR_63" worker_done.report_path
if json_field "$SIDECAR_62" worker_done >/dev/null; then
  record FAIL 'the waiting dispatch still records nothing'
else
  record PASS 'the waiting dispatch still records nothing'
fi

# A worker_done whose report is not on disk is an error, not a path to nowhere.
CASE_DISPATCH_ID=ctx_45
dispatch_ticket 45
SIDECAR_45=$RUN_DIR/dispatch-implement-45.json
write_check "$WORK/check-45.json" ctx_45 "$RUN_DIR/implement-45/report.md"
CASE_CHECK_JSON=$WORK/check-45.json
run_module wait --sidecar "$SIDECAR_45" --timeout 1
expect_exit 6 'a worker_done that names a report not on disk exits 6'
expect_file_has 'not on disk' 'the missing report is reported' "$RUN_STDERR"

# A worker that reports its path relative to its worktree (as the smoke test's
# worker did) is understood: wait resolves it against the worktree. What that
# means for release, which removes the worktree, is under release below.
CASE_DISPATCH_ID=ctx_48a
dispatch_ticket 48
SIDECAR_48=$RUN_DIR/dispatch-implement-48.json
printf '%s\n' 'relative report' > "$WORK/wt/case-$CASE_N/spec-26-t48/report.md"
write_check "$WORK/check-48.json" ctx_48a report.md
CASE_CHECK_JSON=$WORK/check-48.json
run_module wait --sidecar "$SIDECAR_48" --timeout 1
expect_exit 0 'a worker_done with a relative report path exits 0'
expect_stdout "$(platform_win_path "$WORK/wt/case-$CASE_N/spec-26-t48/report.md")" 'the relative path is resolved against the worktree'
expect_json "$(platform_win_path "$WORK/wt/case-$CASE_N/spec-26-t48/report.md")" 'the sidecar records the resolved path' "$SIDECAR_48" worker_done.report_path

# The other mouth of stage-dispatch's worker_done contract (票 #247): no type,
# but a dispatchId and an outcome. It is recorded exactly as a typed
# worker_done is.
CASE_DISPATCH_ID=ctx_56
dispatch_ticket 56
SIDECAR_56=$RUN_DIR/dispatch-implement-56.json
printf '%s\n' 'worker 56 report' > "$RUN_DIR/implement-56/report.md"
printf '%s\n' '{"ok":true,"result":{"messages":[{"id":"msg_untyped_56","payload":{"dispatchId":"ctx_56","outcome":"succeeded","reportPath":"'"$RUN_DIR"'/implement-56/report.md"}}]}}' \
  > "$WORK/check-56.json"
CASE_CHECK_JSON=$WORK/check-56.json
run_module wait --sidecar "$SIDECAR_56" --timeout 1
expect_exit 0 'a worker_done with no type but a dispatchId and an outcome exits 0'
expect_stdout "$RUN_DIR/implement-56/report.md" 'it prints the report path the untyped worker_done named'
expect_json succeeded 'the sidecar records the untyped outcome' "$SIDECAR_56" worker_done.outcome
expect_json "$RUN_DIR/implement-56/report.md" 'the sidecar records the untyped report path' "$SIDECAR_56" worker_done.report_path
expect_json msg_untyped_56 'the sidecar records the untyped message id' "$SIDECAR_56" worker_done.message_id

# The fallback is for messages without a type alone: a typed message that also
# carries a dispatchId and an outcome is still mail to handle (exit 8).
CASE_DISPATCH_ID=ctx_57
dispatch_ticket 57
SIDECAR_57=$RUN_DIR/dispatch-implement-57.json
printf '%s\n' '{"ok":true,"result":{"messages":[{"id":"msg_ask_57","type":"ask","payload":{"dispatchId":"ctx_57","outcome":"succeeded"}}]}}' \
  > "$WORK/check-57.json"
CASE_CHECK_JSON=$WORK/check-57.json
run_module wait --sidecar "$SIDECAR_57" --timeout 1
expect_exit 8 'a typed message with a dispatchId and an outcome is still no worker_done'
if json_field "$SIDECAR_57" worker_done >/dev/null; then
  record FAIL 'the typed message records no worker_done'
else
  record PASS 'the typed message records no worker_done'
fi

# The untyped fallback wants the dispatchId in the payload; a dispatchId at
# the message's top level does not back it (the fixed-point criterion). Such a
# message is mail to handle: exit 8, and the sidecar records no worker_done.
CASE_DISPATCH_ID=ctx_58
dispatch_ticket 58
SIDECAR_58=$RUN_DIR/dispatch-implement-58.json
printf '%s\n' '{"ok":true,"result":{"messages":[{"id":"msg_top_58","dispatchId":"ctx_58","payload":{"outcome":"succeeded","reportPath":"'"$RUN_DIR"'/implement-58/report.md"}}]}}' \
  > "$WORK/check-58.json"
CASE_CHECK_JSON=$WORK/check-58.json
run_module wait --sidecar "$SIDECAR_58" --timeout 1
expect_exit 8 'a dispatchId only at the message top level is mail, not a worker_done'
if json_field "$SIDECAR_58" worker_done >/dev/null; then
  record FAIL 'the top-level dispatchId records no worker_done'
else
  record PASS 'the top-level dispatchId records no worker_done'
fi

# Orca failing, and sidecars wait cannot use.
CASE_FAIL='orchestration check'
CASE_DISPATCH_ID=ctx_46
dispatch_ticket 46
run_module wait --sidecar "$RUN_DIR/dispatch-implement-46.json" --timeout 1
expect_exit 6 'a failing check exits 6'
expect_file_has 'orca orchestration check failed' 'the check failure is surfaced' "$RUN_STDERR"
CASE_FAIL=
CASE_START_NO_DISPATCH=1
dispatch_ticket 47
CASE_START_NO_DISPATCH=0
run_module wait --sidecar "$RUN_DIR/dispatch-implement-47.json" --timeout 1
expect_exit 64 'wait on a dispatch that did not complete exits 64'
expect_file_has 'no dispatch_id' 'the incomplete sidecar is named' "$RUN_STDERR"

# --- release -------------------------------------------------------------------------
# finished_ticket <m> [extra dispatch arguments]: an implement dispatch whose
# worker_done was received and whose report is on disk, ready to release.
finished_ticket() {
  local m=$1 report=$RUN_DIR/implement-$1/report.md
  shift
  CASE_DISPATCH_ID=ctx_$m
  dispatch_ticket "$m" "$@"
  printf '%s\n' "worker $m report" > "$report"
  write_check "$WORK/check-$m.json" "ctx_$m" "$report"
  CASE_CHECK_JSON=$WORK/check-$m.json
  run_module wait --sidecar "$RUN_DIR/dispatch-implement-$m.json" --timeout 1
}
# write_show <file> <state> <stage> [terminal] [terminalState]: a worker-show
# receipt. With a terminal, the handle Orca names for the dispatch now and
# that terminal's state, the two fields the real receipt carries and
# keeper.sh reads; without one, a receipt that names no terminal.
write_show() {
  local terminal=
  [ -z "${4:-}" ] || terminal=',"terminal":"'"$4"'","terminalState":"'"${5:-retained}"'"'
  printf '%s\n' '{"ok":true,"result":{"dispatchId":"ctx_x","state":"'"$2"'","stage":"'"$3"'","liveness":"exited"'"$terminal"'}}' > "$1"
}

fresh_case
dispatch_ticket 41
SIDECAR=$RUN_DIR/dispatch-implement-41.json
run_module release
expect_exit 64 'release without --sidecar exits 64'
run_module release --sidecar "$WORK/no-such-sidecar.json"
expect_exit 64 'release with a missing sidecar exits 64'
run_module release --sidecar "$WORK/not-json.json"
expect_exit 64 'release with a sidecar that is not JSON exits 64'
: > "$ORCA_LOG"
run_module release --sidecar "$SIDECAR"
expect_exit 2 'release without a recorded worker_done exits 2'
expect_file_has 'release refused' 'the refusal says so' "$RUN_STDERR"
expect_file_has 'no worker_done' 'the refusal names the missing worker_done' "$RUN_STDERR"
if [ -s "$ORCA_LOG" ]; then
  record FAIL 'a refusal calls Orca not at all' "log=$(cat "$ORCA_LOG")"
else
  record PASS 'a refusal calls Orca not at all'
fi

# Done, report on disk, worker settled: release, close, remove.
write_show "$WORK/show-settled.json" succeeded settled
CASE_SHOW_JSON=$WORK/show-settled.json
CASE_DISPATCH_ID=ctx_50
finished_ticket 50
SIDECAR_50=$RUN_DIR/dispatch-implement-50.json
: > "$ORCA_LOG"
run_module release --sidecar "$SIDECAR_50"
expect_exit 0 'release exits 0 once the worker is done'
SEQUENCE=$(orca_sequence)
if [ "$SEQUENCE" = 'worker-show read worker-release close rm ' ]; then
  record PASS 'Orca is called once each, in order: worker-show, worker-release, terminal close, worktree rm'
else
  record FAIL 'Orca is called once each, in order: worker-show, worker-release, terminal close, worktree rm' "sequence=[$SEQUENCE]"
fi
expect_log_arg '--dispatch' 'worker-show and worker-release name the dispatch'
expect_count 'ctx_50' 2 'both address the sidecar dispatch id' "$ORCA_LOG"
expect_file_has '--terminal' 'the terminal this module opened is closed explicitly' "$ORCA_LOG"
expect_file_has 'term_impl' 'a receipt that names no terminal: the sidecar handle is the one closed' "$ORCA_LOG"
expect_file_has '--tab' 'the whole tab goes' "$ORCA_LOG"
if [ "$(value_after --worktree 1)" = "path:$(platform_native_path "$WORK/wt/case-$CASE_N/spec-26-t50")" ]; then
  record PASS 'the child worktree is removed'
else
  record FAIL 'the child worktree is removed' "worktree=[$(value_after --worktree 1)]"
fi
expect_file_has '--delete-branch' 'the child worktree branch is deleted with it' "$ORCA_LOG"
expect_stdout "released ctx_50 ($(platform_native_path "$WORK/wt/case-$CASE_N/spec-26-t50") removed)" 'release names the dispatch and the worktree it removed'
if [ -n "$(json_field "$SIDECAR_50" released_at)" ]; then
  record PASS 'the sidecar records the release time'
else
  record FAIL 'the sidecar records the release time'
fi

# A report the worker wrote inside the child worktree (it reported a relative
# path, which wait resolved against the worktree; the smoke test's worker did
# just that) would go with the worktree release removes: the report is copied
# into the dispatch dir first and the sidecar points at the copy, before
# anything is released. The Orca order is as ever: the copy is no Orca call.
CASE_DISPATCH_ID=ctx_51
dispatch_ticket 51
SIDECAR_51=$RUN_DIR/dispatch-implement-51.json
TICKET_WT_51=$WORK/wt/case-$CASE_N/spec-26-t51
printf '%s\n' 'report written inside the worktree' > "$TICKET_WT_51/report.md"
write_check "$WORK/check-51.json" ctx_51 report.md
CASE_CHECK_JSON=$WORK/check-51.json
run_module wait --sidecar "$SIDECAR_51" --timeout 1
expect_json "$(platform_win_path "$TICKET_WT_51/report.md")" 'wait recorded the report where the worker put it: inside the worktree' \
  "$SIDECAR_51" worker_done.report_path
: > "$ORCA_LOG"
run_module release --sidecar "$SIDECAR_51"
expect_exit 0 'release of a report inside the child worktree exits 0'
SEQUENCE=$(orca_sequence)
if [ "$SEQUENCE" = 'worker-show read worker-release close rm ' ]; then
  record PASS 'the copy is no Orca call: still worker-show, worker-release, terminal close, worktree rm'
else
  record FAIL 'the copy is no Orca call: still worker-show, worker-release, terminal close, worktree rm' "sequence=[$SEQUENCE]"
fi
expect_json "$(platform_native_path "$RUN_DIR/implement-51/report-from-worktree.md")" 'the sidecar points at the copy in the dispatch dir' \
  "$SIDECAR_51" worker_done.report_path
if [ "$(cat "$RUN_DIR/implement-51/report-from-worktree.md" 2>/dev/null)" = 'report written inside the worktree' ]; then
  record PASS 'the report is in the dispatch dir, out of the worktree release removes'
else
  record FAIL 'the report is in the dispatch dir, out of the worktree release removes' \
    "copy=[$(cat "$RUN_DIR/implement-51/report-from-worktree.md" 2>/dev/null)]"
fi
expect_json "$(platform_native_path "$RUN_DIR/implement-51/report.md")" 'the report path the worker was told stays as told' "$SIDECAR_51" report_path
expect_stdout "released ctx_51 ($(platform_native_path "$TICKET_WT_51") removed)" 'the worktree is removed all the same'
run_module wait --sidecar "$SIDECAR_51" --timeout 1
expect_stdout "$(platform_native_path "$RUN_DIR/implement-51/report-from-worktree.md")" 'a later wait prints the copy, outside the worktree'

# The copy stands between the report and the worktree rm: when it cannot be
# made, release refuses before releasing anything (exit 6), the sidecar keeps
# naming the file in the worktree, and a release tried again, once the copy
# can be made, goes through.
CASE_DISPATCH_ID=ctx_52
dispatch_ticket 52
SIDECAR_52=$RUN_DIR/dispatch-implement-52.json
TICKET_WT_52=$WORK/wt/case-$CASE_N/spec-26-t52
printf '%s\n' 'report to rescue' > "$TICKET_WT_52/report.md"
write_check "$WORK/check-52.json" ctx_52 report.md
CASE_CHECK_JSON=$WORK/check-52.json
run_module wait --sidecar "$SIDECAR_52" --timeout 1
mkdir "$RUN_DIR/implement-52/report-from-worktree.md"
if deny_dir_write "$RUN_DIR/implement-52/report-from-worktree.md"; then
  : > "$ORCA_LOG"
  run_module release --sidecar "$SIDECAR_52"
  COPY_EXIT=$RUN_EXIT
  grant_dir_write "$RUN_DIR/implement-52/report-from-worktree.md"
  RUN_EXIT=$COPY_EXIT
  expect_exit 6 'a report inside the worktree that cannot be copied out exits 6'
  expect_file_has 'could not be copied' 'the failure says the report could not be copied' "$RUN_STDERR"
  expect_file_has 'nothing was released' 'the refusal says nothing was released' "$RUN_STDERR"
  SEQUENCE=$(orca_sequence)
  if [ "$SEQUENCE" = 'worker-show ' ]; then
    record PASS 'only worker-show was asked: nothing released, closed or removed'
  else
    record FAIL 'only worker-show was asked: nothing released, closed or removed' "sequence=[$SEQUENCE]"
  fi
  expect_json "$TICKET_WT_52/report.md" 'the sidecar still names the report in the worktree' "$SIDECAR_52" worker_done.report_path
  expect_json '' 'the sidecar records no release' "$SIDECAR_52" released_at
  if [ -e "$RUN_DIR/implement-52/report-from-worktree.md/report.md" ]; then
    record FAIL 'nothing half-copied is left behind' 'a copy landed despite the refusal'
  else
    record PASS 'nothing half-copied is left behind'
  fi
else
  record SKIP 'a report inside the worktree that cannot be copied out exits 6' 'this platform cannot make a directory resist writing (chmod and ACL injection both fail their probe); the fault is real on the other platforms'
  record SKIP 'the failure says the report could not be copied' 'this platform cannot make a directory resist writing (chmod and ACL injection both fail their probe); the fault is real on the other platforms'
  record SKIP 'the refusal says nothing was released' 'this platform cannot make a directory resist writing (chmod and ACL injection both fail their probe); the fault is real on the other platforms'
  record SKIP 'only worker-show was asked: nothing released, closed or removed' 'this platform cannot make a directory resist writing (chmod and ACL injection both fail their probe); the fault is real on the other platforms'
  record SKIP 'the sidecar still names the report in the worktree' 'this platform cannot make a directory resist writing (chmod and ACL injection both fail their probe); the fault is real on the other platforms'
  record SKIP 'the sidecar records no release' 'this platform cannot make a directory resist writing (chmod and ACL injection both fail their probe); the fault is real on the other platforms'
  record SKIP 'nothing half-copied is left behind' 'this platform cannot make a directory resist writing (chmod and ACL injection both fail their probe); the fault is real on the other platforms'
fi
rmdir "$RUN_DIR/implement-52/report-from-worktree.md"
: > "$ORCA_LOG"
run_module release --sidecar "$SIDECAR_52"
expect_exit 0 'a release tried again, with the copy possible, goes through'
# The recorded copy is dispatch_dir (as the sidecar carries it) plus the file
# name: the native form on Windows (run 48875689838, #270), like its case-51
# sibling above.
expect_json "$(platform_native_path "$RUN_DIR/implement-52/report-from-worktree.md")" 'the sidecar now points at the copy' "$SIDECAR_52" worker_done.report_path
if [ "$(cat "$RUN_DIR/implement-52/report-from-worktree.md" 2>/dev/null)" = 'report to rescue' ]; then
  record PASS 'the retried release copied the report out'
else
  record FAIL 'the retried release copied the report out' "copy=[$(cat "$RUN_DIR/implement-52/report-from-worktree.md" 2>/dev/null)]"
fi

# Recorded, but the report is gone: refused before Orca is asked anything.
CASE_DISPATCH_ID=ctx_42
finished_ticket 42
rm -f "$RUN_DIR/implement-42/report.md"
: > "$ORCA_LOG"
run_module release --sidecar "$RUN_DIR/dispatch-implement-42.json"
expect_exit 2 'release with a recorded worker_done but no report on disk exits 2'
expect_file_has 'not on disk' 'the missing report is named' "$RUN_STDERR"
if [ -s "$ORCA_LOG" ]; then
  record FAIL 'a missing report calls Orca not at all' "log=$(cat "$ORCA_LOG")"
else
  record PASS 'a missing report calls Orca not at all'
fi

# The worker is not settled: refused after the one look, before any release.
write_show "$WORK/show-live.json" ready working
CASE_SHOW_JSON=$WORK/show-live.json
CASE_DISPATCH_ID=ctx_43
finished_ticket 43
: > "$ORCA_LOG"
run_module release --sidecar "$RUN_DIR/dispatch-implement-43.json"
expect_exit 2 'release of a worker that is not settled exits 2'
expect_file_has 'not ended' 'the refusal says the worker is not ended' "$RUN_STDERR"
expect_file_has 'state=ready' 'the refusal names the state Orca reported' "$RUN_STDERR"
SEQUENCE=$(orca_sequence)
if [ "$SEQUENCE" = 'worker-show ' ]; then
  record PASS 'only worker-show was asked; nothing released, closed or removed'
else
  record FAIL 'only worker-show was asked; nothing released, closed or removed' "sequence=[$SEQUENCE]"
fi

# Each Orca failure stops the sequence there.
write_show "$WORK/show-settled.json" succeeded settled
CASE_SHOW_JSON=$WORK/show-settled.json
CASE_FAIL='orchestration worker-show'
CASE_DISPATCH_ID=ctx_44
finished_ticket 44
: > "$ORCA_LOG"
run_module release --sidecar "$RUN_DIR/dispatch-implement-44.json"
expect_exit 6 'a failing worker-show exits 6'
expect_file_has 'orca orchestration worker-show failed' 'the worker-show failure is surfaced' "$RUN_STDERR"
CASE_FAIL='orchestration worker-release'
CASE_DISPATCH_ID=ctx_45
finished_ticket 45
: > "$ORCA_LOG"
run_module release --sidecar "$RUN_DIR/dispatch-implement-45.json"
expect_exit 6 'a failing worker-release exits 6'
expect_file_has 'orca orchestration worker-release failed' 'the worker-release failure is surfaced' "$RUN_STDERR"
SEQUENCE=$(orca_sequence)
if [ "$SEQUENCE" = 'worker-show read worker-release ' ]; then
  record PASS 'a failed release closes no terminal and removes no worktree'
else
  record FAIL 'a failed release closes no terminal and removes no worktree' "sequence=[$SEQUENCE]"
fi
CASE_FAIL='terminal close'
CASE_DISPATCH_ID=ctx_46
finished_ticket 46
: > "$ORCA_LOG"
run_module release --sidecar "$RUN_DIR/dispatch-implement-46.json"
expect_exit 0 'a failing terminal close is a warning, not a failure'
expect_file_has 'could not close terminal term_impl' 'the terminal left open is named' "$RUN_STDERR"
SEQUENCE=$(orca_sequence)
if [ "$SEQUENCE" = 'worker-show read worker-release close rm ' ]; then
  record PASS 'the worktree is still removed after a failed close'
else
  record FAIL 'the worktree is still removed after a failed close' "sequence=[$SEQUENCE]"
fi
CASE_FAIL='worktree rm'
CASE_DISPATCH_ID=ctx_47
finished_ticket 47
run_module release --sidecar "$RUN_DIR/dispatch-implement-47.json"
expect_exit 6 'a failing worktree rm exits 6'
expect_file_has 'orca worktree rm failed' 'the worktree rm failure is surfaced' "$RUN_STDERR"
CASE_FAIL=

# A fix role ran in the Spec worktree: released, but the worktree stays.
CASE_DISPATCH_ID=ctx_48
run_module dispatch --stage implementation --role fix --brief "$WORK/brief-41.md" --ticket 48 \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26
printf '%s\n' 'fix report' > "$RUN_DIR/fix-48/report.md"
write_check "$WORK/check-48.json" ctx_48 "$RUN_DIR/fix-48/report.md"
CASE_CHECK_JSON=$WORK/check-48.json
run_module wait --sidecar "$RUN_DIR/dispatch-fix-48.json" --timeout 1
: > "$ORCA_LOG"
run_module release --sidecar "$RUN_DIR/dispatch-fix-48.json"
expect_exit 0 'release of a fix role exits 0'
SEQUENCE=$(orca_sequence)
if [ "$SEQUENCE" = 'worker-show read worker-release close ' ]; then
  record PASS 'a fix role is released and closed, and the Spec worktree is left alone'
else
  record FAIL 'a fix role is released and closed, and the Spec worktree is left alone' "sequence=[$SEQUENCE]"
fi
expect_stdout 'released ctx_48 (worktree kept)' 'release says the worktree was kept'
if grep -Fq "path:$(platform_native_path "$SPEC_WT")" "$ORCA_LOG"; then
  record FAIL 'the Spec worktree is never removed'
else
  record PASS 'the Spec worktree is never removed'
fi

# A fix role's report inside the Spec worktree stays where it is: release does
# not remove that worktree, so there is nothing to copy out of.
CASE_DISPATCH_ID=ctx_53
run_module dispatch --stage implementation --role fix --brief "$WORK/brief-41.md" --ticket 53 \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26
mkdir -p "$SPEC_WT/.reports"
printf '%s\n' 'fix report inside the Spec worktree' > "$SPEC_WT/.reports/fix-53.md"
write_check "$WORK/check-53.json" ctx_53 .reports/fix-53.md
CASE_CHECK_JSON=$WORK/check-53.json
run_module wait --sidecar "$RUN_DIR/dispatch-fix-53.json" --timeout 1
expect_json "$(platform_win_path "$SPEC_WT/.reports/fix-53.md")" 'wait resolved the relative path against the Spec worktree' \
  "$RUN_DIR/dispatch-fix-53.json" worker_done.report_path
: > "$ORCA_LOG"
run_module release --sidecar "$RUN_DIR/dispatch-fix-53.json"
expect_exit 0 'release of a fix role whose report is in the Spec worktree exits 0'
expect_json "$(platform_win_path "$SPEC_WT/.reports/fix-53.md")" 'the sidecar still names the report in the Spec worktree, which is not removed' \
  "$RUN_DIR/dispatch-fix-53.json" worker_done.report_path
if [ -e "$RUN_DIR/fix-53/report-from-worktree.md" ]; then
  record FAIL 'a report in a worktree that stays is not copied' "$RUN_DIR/fix-53/report-from-worktree.md"
else
  record PASS 'a report in a worktree that stays is not copied'
fi

# An incomplete sidecar has nothing to release.
CASE_START_NO_DISPATCH=1
dispatch_ticket 49
CASE_START_NO_DISPATCH=0
run_module release --sidecar "$RUN_DIR/dispatch-implement-49.json"
expect_exit 64 'release of a dispatch that did not complete exits 64'
expect_file_has 'no dispatch_id' 'the incomplete sidecar is named' "$RUN_STDERR"

# --- verify: the route table, and the model each worker actually ran on ----------
# (票 #47) Orca records no model for an adopted terminal (launch.effective.model
# is null), so the module reads the model off the worker's TUI: the status line
# of `terminal read --screen` first, then projection.provider of `worker-show
# --full`; the reading is compared with the sidecar's route and recorded in the
# sidecar as actual_model, which is what the reports read. A mismatch is a
# warning on the line and on stderr, never a non-zero exit: it does not block
# the landing. The route table is the real stage-route.sh reading this test's
# own table, printed by its display command (the six stages).

fresh_case
set_route review=claude-glm/glm-5.4/medium
run_module verify
expect_exit 64 'verify without --run-dir exits 64'
run_module verify --run-dir "$WORK/no-such-run-dir"
expect_exit 64 'verify with a run directory that is not there exits 64'
run_module verify --run-dir "$RUN_DIR" --sidecar "$WORK/not-json.json"
expect_exit 64 'verify with an unknown argument exits 64'
expect_file_without 'read' 'a usage error reads no screen' "$ORCA_LOG"

# A worker still holding its terminal, its status line naming the route's
# model (the [1m] form the GLM launchers pass): read once, recorded, 一致.
CASE_DISPATCH_ID=ctx_41
dispatch_ticket 41
: > "$ORCA_LOG"
run_module verify --run-dir "$RUN_DIR"
expect_exit 0 'verify exits 0 on a match'
for text in '路由表（当前值）：' \
  '编排（orchestration）：claude-flash / glm-5.3-flash / 启动器默认（锁定，不可改）' \
  '讨论（design）：claude / opus / high（默认）' \
  '调研起草（research）：codex-glm / glm-5.3 / high（默认）' \
  '实现（implementation）：claude-glm / glm-5.3 / high（默认）' \
  '审查（review）：claude-glm / glm-5.4 / medium，不会自动切回；切回用 /grill-router use review=claude/opus/high' \
  '诊断（diagnosis）：claude / opus / high（默认）' \
  '核对（派发 → 路由模型 / 实际模型 / 结论）：' \
  '实现 #41 → glm-5.3 / glm-5.3[1m] / 一致'; do
  expect_file_has "$text" "verify prints [$text]" "$RUN_STDOUT"
done
SEQUENCE=$(orca_sequence)
if [ "$SEQUENCE" = 'worker-show read ' ]; then
  record PASS 'a status line on the screen is enough: the worker-show of the round, then one screen read'
else
  record FAIL 'a status line on the screen is enough: the worker-show of the round, then one screen read' "sequence=[$SEQUENCE]"
fi
expect_log_arg '--screen' 'the screen, not the accumulated stream, is what is read'
expect_file_has 'term_impl' 'the screen read is on a terminal Orca was asked about first' "$ORCA_LOG"
expect_json 'glm-5.3[1m]' 'the reading is recorded in the sidecar as the model the status line showed' \
  "$RUN_DIR/dispatch-implement-41.json" actual_model.model
expect_json status-line 'the sidecar names where the reading came from' "$RUN_DIR/dispatch-implement-41.json" actual_model.source
if [ -n "$(json_field "$RUN_DIR/dispatch-implement-41.json" actual_model.checked_at)" ]; then
  record PASS 'the sidecar records when the reading was taken'
else
  record FAIL 'the sidecar records when the reading was taken'
fi
expect_file_without '不符' 'a match warns of nothing' "$RUN_STDERR"

# A worker whose TUI runs another model than its route: 警告 on the line and on
# stderr, the reading recorded all the same, and exit 0: it never blocks.
CASE_DISPATCH_ID=ctx_42
dispatch_ticket 42
write_screen "$WORK/screen-opus.json" 'opus'
CASE_READ_JSON=$WORK/screen-opus.json
: > "$ORCA_LOG"
run_module verify --run-dir "$RUN_DIR"
expect_exit 0 'verify exits 0 on a mismatch'
expect_file_has '实现 #42 → glm-5.3 / opus / 警告：实际模型 opus 与路由 glm-5.3 不符' \
  'a mismatch is a warning naming both models' "$RUN_STDOUT"
expect_file_has '实现 #41 → glm-5.3 / glm-5.3[1m] / 一致' 'the earlier dispatch keeps its recorded reading' "$RUN_STDOUT"
expect_file_has '实际模型 opus 与路由 glm-5.3 不符' 'the mismatch is warned on stderr too' "$RUN_STDERR"
expect_file_has '不拦落地' 'the stderr warning says it blocks nothing' "$RUN_STDERR"
expect_json opus 'the mismatching model is recorded as read' "$RUN_DIR/dispatch-implement-42.json" actual_model.model
READ_CALLS=$(grep -c '^terminal read ' "$ORCA_LOG")
if [ "$READ_CALLS" = 1 ]; then
  record PASS 'the first dispatch is not read again: its record stands'
else
  record FAIL 'the first dispatch is not read again: its record stands' "reads=$READ_CALLS"
fi

# No status line on the screen (the TUI already left, say) and Orca's full
# record names the provider: that is the reading, and the verdict is 一致.
CASE_DISPATCH_ID=ctx_43
dispatch_ticket 43
write_screen "$WORK/screen-none.json" ''
CASE_READ_JSON=$WORK/screen-none.json
write_provider "$WORK/provider-glm.json" 'glm-5.3'
CASE_SHOW_FULL_JSON=$WORK/provider-glm.json
: > "$ORCA_LOG"
run_module verify --run-dir "$RUN_DIR"
expect_exit 0 'verify exits 0 when the reading comes from the provider'
expect_file_has '实现 #43 → glm-5.3 / glm-5.3 / 一致' 'a provider naming the route model reads as 一致' "$RUN_STDOUT"
SEQUENCE=$(orca_sequence)
if [ "$SEQUENCE" = 'worker-show read worker-show ' ]; then
  record PASS 'the terminal is asked for first, the screen read second, the full record third'
else
  record FAIL 'the terminal is asked for first, the screen read second, the full record third' "sequence=[$SEQUENCE]"
fi
expect_log_arg '--full' 'the second look is the full worker-show record'
expect_json glm-5.3 'the provider model is recorded' "$RUN_DIR/dispatch-implement-43.json" actual_model.model
expect_json provider 'the sidecar says the reading came from the provider' "$RUN_DIR/dispatch-implement-43.json" actual_model.source

# Neither names a model: 无法核对 with the reason, exit 0, the note recorded.
CASE_DISPATCH_ID=ctx_44
dispatch_ticket 44
CASE_SHOW_FULL_JSON=
: > "$ORCA_LOG"
run_module verify --run-dir "$RUN_DIR"
expect_exit 0 'verify exits 0 when no model can be read'
expect_file_has '实现 #44 → glm-5.3 / ? / 无法核对：没读到终端状态行，worker-show --full 也没有 provider' \
  'a worker whose model cannot be read is 无法核对, with the reason' "$RUN_STDOUT"
expect_file_without '实现 #44 → glm-5.3 / ? / 无法核对：派发没完成' 'a dispatch that completed is not called incomplete' "$RUN_STDOUT"
if json_field "$RUN_DIR/dispatch-implement-44.json" actual_model.model >/dev/null; then
  record FAIL 'no model is recorded for a worker whose model could not be read'
else
  record PASS 'no model is recorded for a worker whose model could not be read'
fi
expect_file_has '没读到终端状态行' 'the sidecar keeps the reason' "$RUN_DIR/dispatch-implement-44.json"

# An Orca that cannot read the screen at all is the same verdict, not a failure.
CASE_DISPATCH_ID=ctx_45
dispatch_ticket 45
CASE_FAIL='terminal read'
: > "$ORCA_LOG"
run_module verify --run-dir "$RUN_DIR"
expect_exit 0 'verify exits 0 when the screen read fails'
expect_file_has '实现 #45 → glm-5.3 / ? / 无法核对' 'a failed screen read is 无法核对' "$RUN_STDOUT"
expect_file_has 'could not read the screen of terminal term_impl: fake orca: terminal read failed' \
  "Orca's own error is passed through on stderr" "$RUN_STDERR"
CASE_FAIL=

# A model on the screen with a quote and a backslash in it: the reading is
# stored as the string it is, so the sidecar stays JSON, the line is printed
# and verify still exits 0 (a model hand-spliced into @json: broke the sidecar
# and exited 6 here).
CASE_DISPATCH_ID=ctx_46
dispatch_ticket 46
node -e '
  const fs = require("fs");
  const [file, model] = process.argv.slice(1);
  const tail = ["  ⏺ Done.", "", `  [${model}] │ spec-26-t41 git:(spec-26-t41)`, "  Context ░░░░ 0%"];
  fs.writeFileSync(file, JSON.stringify({ok: true, result: {terminal: {handle: "term_impl", status: "running", source: "screen", truncated: false, tail}}}));
' "$WORK/screen-quote.json" 'glm"5\.4'
CASE_READ_JSON=$WORK/screen-quote.json
run_module verify --run-dir "$RUN_DIR"
expect_exit 0 'verify exits 0 when the model on the screen has a quote and a backslash in it'
expect_json 'glm"5\.4' 'a model with a quote and a backslash is recorded as read, the sidecar still JSON' \
  "$RUN_DIR/dispatch-implement-46.json" actual_model.model
expect_file_has '实现 #46 → glm-5.3 / glm"5\.4 / 警告：实际模型 glm"5\.4 与路由 glm-5.3 不符' \
  'the check line names the model as read' "$RUN_STDOUT"
if node -e 'JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))' "$RUN_DIR/dispatch-implement-46.json" 2>/dev/null; then
  record PASS 'the sidecar with the quoted model parses as JSON'
else
  record FAIL 'the sidecar with the quoted model parses as JSON'
fi

# A sidecar without started_at keeps its empty column instead of having the
# path read as its start time: it sorts first and is checked like the rest.
CASE_DISPATCH_ID=ctx_47
dispatch_ticket 47
write_screen "$WORK/screen-glm.json" 'glm-5.3[1m]'
CASE_READ_JSON=$WORK/screen-glm.json
node -e '
  const fs = require("fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  delete value.started_at;
  fs.writeFileSync(process.argv[1], JSON.stringify(value, null, 2) + "\n");
' "$RUN_DIR/dispatch-implement-47.json"
run_module verify --run-dir "$RUN_DIR"
expect_exit 0 'verify exits 0 with a sidecar that has no started_at'
expect_file_has '实现 #47 → glm-5.3 / glm-5.3[1m] / 一致' 'a sidecar without started_at is still checked' "$RUN_STDOUT"
if awk '/^实现 #47 / { a = NR } /^实现 #41 / { b = NR } END { exit (a && b && a < b) ? 0 : 1 }' "$RUN_STDOUT"; then
  record PASS 'a sidecar without started_at is listed first'
else
  record FAIL 'a sidecar without started_at is listed first'
fi
CASE_READ_JSON=$WORK/screen-none.json

# --- release takes the reading before the terminal goes ------------------------------
# The evidence lives only while the terminal does, so release reads the model
# before worker-release and the terminal close, records it, and goes on
# whatever it read. A later verify then reads the record and asks Orca nothing.
# A run directory of its own, so that what verify asks Orca is about these
# dispatches alone.
RUN_DIR=$WORK/runs/release-$CASE_N
mkdir -p "$RUN_DIR"

write_show "$WORK/show-settled.json" succeeded settled
CASE_SHOW_JSON=$WORK/show-settled.json
CASE_READ_JSON=$WORK/screen-$CASE_N.json
CASE_SHOW_FULL_JSON=
CASE_DISPATCH_ID=ctx_50
finished_ticket 50
SIDECAR_50=$RUN_DIR/dispatch-implement-50.json
: > "$ORCA_LOG"
run_module release --sidecar "$SIDECAR_50"
expect_exit 0 'release of a worker whose TUI named the route model exits 0'
SEQUENCE=$(orca_sequence)
if [ "$SEQUENCE" = 'worker-show read worker-release close rm ' ]; then
  record PASS 'the reading is taken after the settled check and before anything is released'
else
  record FAIL 'the reading is taken after the settled check and before anything is released' "sequence=[$SEQUENCE]"
fi
expect_json 'glm-5.3[1m]' 'release records the model the status line showed' "$SIDECAR_50" actual_model.model
expect_json status-line 'release records where the reading came from' "$SIDECAR_50" actual_model.source
: > "$ORCA_LOG"
run_module verify --run-dir "$RUN_DIR"
expect_exit 0 'verify after the release exits 0'
expect_file_has '实现 #50 → glm-5.3 / glm-5.3[1m] / 一致' 'a released dispatch reads as its record says' "$RUN_STDOUT"
READ_CALLS=$(grep -c '^terminal read ' "$ORCA_LOG")
SHOW_FULL_CALLS=$(grep -c -- '--full' "$ORCA_LOG")
if [ "$READ_CALLS" -eq 0 ] && [ "$SHOW_FULL_CALLS" -eq 0 ]; then
  record PASS 'a released dispatch is not read again: verify asks Orca nothing for it'
else
  record FAIL 'a released dispatch is not read again: verify asks Orca nothing for it' "reads=$READ_CALLS full=$SHOW_FULL_CALLS"
fi

# The TUI already left and the screen has no status line: the full record's
# provider is the reading, and release still goes on to the end.
CASE_DISPATCH_ID=ctx_51
finished_ticket 51
SIDECAR_51=$RUN_DIR/dispatch-implement-51.json
CASE_READ_JSON=$WORK/screen-none.json
write_provider "$WORK/provider-glm-51.json" 'glm-5.3'
CASE_SHOW_FULL_JSON=$WORK/provider-glm-51.json
: > "$ORCA_LOG"
run_module release --sidecar "$SIDECAR_51"
expect_exit 0 'release of a worker read through the provider exits 0'
SEQUENCE=$(orca_sequence)
if [ "$SEQUENCE" = 'worker-show read worker-show worker-release close rm ' ]; then
  record PASS 'a screen without a status line is followed by the full record, before the release'
else
  record FAIL 'a screen without a status line is followed by the full record, before the release' "sequence=[$SEQUENCE]"
fi
expect_json glm-5.3 'release records the provider model' "$SIDECAR_51" actual_model.model
expect_json provider 'release records that it came from the provider' "$SIDECAR_51" actual_model.source
expect_stdout "released ctx_51 ($(platform_native_path "$WORK/wt/case-$CASE_N/spec-26-t51") removed)" 'the release itself is unchanged'

# Neither names a model: release records why and releases all the same.
CASE_DISPATCH_ID=ctx_52
finished_ticket 52
SIDECAR_52=$RUN_DIR/dispatch-implement-52.json
CASE_SHOW_FULL_JSON=
: > "$ORCA_LOG"
run_module release --sidecar "$SIDECAR_52"
expect_exit 0 'release of a worker whose model cannot be read exits 0'
expect_stdout "released ctx_52 ($(platform_native_path "$WORK/wt/case-$CASE_N/spec-26-t52") removed)" 'a worker nobody could read the model of is released all the same'
expect_file_has '没读到终端状态行' 'the sidecar keeps the reason no model was read' "$SIDECAR_52"
: > "$ORCA_LOG"
run_module verify --run-dir "$RUN_DIR"
expect_exit 0 'verify exits 0 for a released dispatch without a reading'
expect_file_has '实现 #52 → glm-5.3 / ? / 无法核对：没读到终端状态行，worker-show --full 也没有 provider' \
  'a released dispatch without a reading is 无法核对, with the recorded reason' "$RUN_STDOUT"
if [ -s "$ORCA_LOG" ]; then
  record FAIL 'a released dispatch without a reading is not read from a terminal that is gone' "log=$(cat "$ORCA_LOG")"
else
  record PASS 'a released dispatch without a reading is not read from a terminal that is gone'
fi

# A worker that ran the wrong model is released too: the mismatch is a
# warning the report carries, never a refusal.
CASE_DISPATCH_ID=ctx_53
finished_ticket 53
SIDECAR_53=$RUN_DIR/dispatch-implement-53.json
CASE_READ_JSON=$WORK/screen-opus.json
: > "$ORCA_LOG"
run_module release --sidecar "$SIDECAR_53"
expect_exit 0 'release of a worker that ran the wrong model exits 0'
expect_stdout "released ctx_53 ($(platform_native_path "$WORK/wt/case-$CASE_N/spec-26-t53") removed)" 'the mismatching worker is released'
expect_json opus 'the mismatching model is recorded at release' "$SIDECAR_53" actual_model.model
run_module verify --run-dir "$RUN_DIR"
expect_exit 0 'verify exits 0 with a released mismatch in the Run'
expect_file_has '实现 #53 → glm-5.3 / opus / 警告：实际模型 opus 与路由 glm-5.3 不符' 'the released mismatch is a warning' "$RUN_STDOUT"
expect_file_without '实现 #53 → glm-5.3 / ? / 无法核对' 'a mismatch is not 无法核对' "$RUN_STDOUT"
CASE_READ_JSON=$WORK/screen-$CASE_N.json

# A dispatch that did not complete has no worker to read.
CASE_START_NO_DISPATCH=1
dispatch_ticket 54
CASE_START_NO_DISPATCH=0
: > "$ORCA_LOG"
run_module verify --run-dir "$RUN_DIR"
expect_exit 0 'verify exits 0 with an incomplete dispatch in the Run'
expect_file_has '实现 #54 → glm-5.3 / ? / 无法核对：派发没完成' 'an incomplete dispatch is 无法核对, and says so' "$RUN_STDOUT"
if grep -q '^terminal read ' "$ORCA_LOG"; then
  record FAIL 'an incomplete dispatch reads no screen'
else
  record PASS 'an incomplete dispatch reads no screen'
fi

# A second attempt is told apart on its line; a headless dispatch has no line.
CASE_DISPATCH_ID=ctx_41b
dispatch_ticket 41 --attempt 2
: > "$ORCA_LOG"
run_module verify --run-dir "$RUN_DIR"
expect_exit 0 'verify exits 0 with a second attempt in the Run'
expect_file_has '实现 #41（第 2 次） → glm-5.3 / glm-5.3[1m] / 一致' 'a second attempt names its attempt' "$RUN_STDOUT"
run_module dispatch --stage research --brief "$WORK/brief-41.md" --run-dir "$RUN_DIR" --ticket 55 --cwd "$SPEC_WT"
expect_exit 0 'a headless dispatch into the same run dir exits 0'
run_module verify --run-dir "$RUN_DIR"
expect_exit 0 'verify exits 0 with a headless dispatch in the Run'
expect_file_without '调研起草 #55' 'a headless dispatch gets no check line: its route is on its own result' "$RUN_STDOUT"
expect_file_without 'dispatch-research' 'no sidecar name leaks into the check lines' "$RUN_STDOUT"

# A route table that cannot be read is one line, not the end of the check.
STAGE_DISPATCH_STAGE_ROUTE=$WORK/fake-stage-route.sh
DISPATCH_TEST_FAKE_ROUTE_EXIT=66
run_module verify --run-dir "$RUN_DIR"
expect_exit 0 'verify exits 0 when the route table cannot be read'
expect_file_has '路由表（当前值）：' 'the route table section is there all the same' "$RUN_STDOUT"
expect_file_has '（读取失败：fake stage-route: cannot read the route）' 'the unreadable table is one line with its error' "$RUN_STDOUT"
expect_file_has '实现 #50 → glm-5.3 / glm-5.3[1m] / 一致' 'the check lines follow an unreadable table' "$RUN_STDOUT"
DISPATCH_TEST_FAKE_ROUTE_EXIT=0
STAGE_DISPATCH_STAGE_ROUTE=$ROOT/scripts/stage-route.sh

# A run directory with no dispatch at all still prints both sections.
EMPTY_RUN=$WORK/runs/empty-$CASE_N
mkdir -p "$EMPTY_RUN"
run_module verify --run-dir "$EMPTY_RUN"
expect_exit 0 'verify exits 0 on an empty run directory'
expect_file_has '（本次 Run 没有派发 Orca worker）' 'an empty run directory says so under the check heading' "$RUN_STDOUT"
expect_file_has '实现（implementation）：claude-glm / glm-5.3 / high（默认）' 'an empty run directory still prints the table' "$RUN_STDOUT"

# --- the terminal handle is the receipt's, never the sidecar's straight ----------------
# (lib-orca.sh Rule 3; spec #26 final review, hard violation 1.) The sidecar
# keeps the handle terminal create returned; by release that handle may have
# drifted to another terminal, so the reading and the close take the handle
# this round's worker-show receipt names (result.terminal), the sidecar's only
# when the receipt names none, and a terminal Orca has already released
# (terminalState released, the auto-release after a settled worker) is neither
# read nor closed. A run directory of its own, so that what is asked of Orca
# is about these dispatches alone.
RUN_DIR=$WORK/runs/handle-$CASE_N
mkdir -p "$RUN_DIR"
CASE_SHOW_FULL_JSON=

# verify: the receipt names another handle than the sidecar does.
CASE_DISPATCH_ID=ctx_60
dispatch_ticket 60
SIDECAR_60=$RUN_DIR/dispatch-implement-60.json
expect_json term_impl 'the sidecar keeps the handle the dispatch opened' "$SIDECAR_60" terminal
write_show "$WORK/show-term-now.json" succeeded settled term_now retained
CASE_SHOW_JSON=$WORK/show-term-now.json
CASE_READ_JSON=$WORK/screen-glm.json
: > "$ORCA_LOG"
run_module verify --run-dir "$RUN_DIR"
expect_exit 0 'verify exits 0 when the receipt names another terminal than the sidecar does'
SEQUENCE=$(orca_sequence)
if [ "$SEQUENCE" = 'worker-show read ' ]; then
  record PASS 'verify asks worker-show first, then reads the screen of the terminal the receipt names'
else
  record FAIL 'verify asks worker-show first, then reads the screen of the terminal the receipt names' "sequence=[$SEQUENCE]"
fi
if [ "$(value_after --terminal 1)" = term_now ]; then
  record PASS 'the screen read is on the handle of the receipt, not the sidecar'
else
  record FAIL 'the screen read is on the handle of the receipt, not the sidecar' "handle=[$(value_after --terminal 1)]"
fi
expect_count 'term_impl' 0 'the sidecar handle is not reused while the receipt names one' "$ORCA_LOG"
expect_json 'glm-5.3[1m]' 'the reading comes off the screen of that terminal' "$SIDECAR_60" actual_model.model

# verify: a terminal Orca has already released is not read; the full record's
# provider is the reading.
CASE_DISPATCH_ID=ctx_61
dispatch_ticket 61
SIDECAR_61=$RUN_DIR/dispatch-implement-61.json
write_show "$WORK/show-released.json" succeeded settled term_impl released
CASE_SHOW_JSON=$WORK/show-released.json
write_provider "$WORK/provider-glm-61.json" 'glm-5.3'
CASE_SHOW_FULL_JSON=$WORK/provider-glm-61.json
: > "$ORCA_LOG"
run_module verify --run-dir "$RUN_DIR"
expect_exit 0 'verify exits 0 for a worker whose terminal Orca has released'
SEQUENCE=$(orca_sequence)
if [ "$SEQUENCE" = 'worker-show worker-show ' ]; then
  record PASS 'a released terminal is not read: the receipt, then the full record'
else
  record FAIL 'a released terminal is not read: the receipt, then the full record' "sequence=[$SEQUENCE]"
fi
expect_json glm-5.3 'the provider of the full record is the reading' "$SIDECAR_61" actual_model.model

# verify: an Orca that cannot give the receipt names no terminal, so no handle
# the sidecar kept alone is read; the verdict is 无法核对 and the exit 0.
CASE_DISPATCH_ID=ctx_62
dispatch_ticket 62
CASE_SHOW_JSON=
CASE_SHOW_FULL_JSON=
CASE_FAIL='orchestration worker-show'
: > "$ORCA_LOG"
run_module verify --run-dir "$RUN_DIR"
expect_exit 0 'verify exits 0 when worker-show fails'
expect_file_has '实现 #62 → glm-5.3 / ? / 无法核对' 'a dispatch Orca cannot name a terminal for is 无法核对' "$RUN_STDOUT"
expect_file_has 'orca orchestration worker-show failed for ctx_62' "Orca's own error is passed through on stderr" "$RUN_STDERR"
if grep -q '^terminal read ' "$ORCA_LOG"; then
  record FAIL 'no screen is read on a handle only the sidecar knows'
else
  record PASS 'no screen is read on a handle only the sidecar knows'
fi
CASE_FAIL=

# release: the receipt names another handle than the sidecar does: that one
# is read and closed, the sidecar's never, and the order is as ever.
write_show "$WORK/show-term-63.json" succeeded settled term_now retained
CASE_SHOW_JSON=$WORK/show-term-63.json
CASE_READ_JSON=$WORK/screen-$CASE_N.json
CASE_SHOW_FULL_JSON=
CASE_DISPATCH_ID=ctx_63
finished_ticket 63
SIDECAR_63=$RUN_DIR/dispatch-implement-63.json
: > "$ORCA_LOG"
run_module release --sidecar "$SIDECAR_63"
expect_exit 0 'release exits 0 when the receipt names another terminal than the sidecar does'
SEQUENCE=$(orca_sequence)
if [ "$SEQUENCE" = 'worker-show read worker-release close rm ' ]; then
  record PASS 'the settled receipt is reused: worker-show, read, worker-release, close, rm'
else
  record FAIL 'the settled receipt is reused: worker-show, read, worker-release, close, rm' "sequence=[$SEQUENCE]"
fi
if [ "$(value_after --terminal 1)" = term_now ] && [ "$(value_after --terminal 2)" = term_now ]; then
  record PASS 'both the reading and the close take the handle of the receipt'
else
  record FAIL 'both the reading and the close take the handle of the receipt' \
    "handles=[$(value_after --terminal 1)] [$(value_after --terminal 2)]"
fi
expect_count 'term_impl' 0 'the sidecar handle, which may have drifted to another terminal, is never addressed' "$ORCA_LOG"
expect_json 'glm-5.3[1m]' 'the reading was taken off the receipt terminal screen' "$SIDECAR_63" actual_model.model
expect_stdout "released ctx_63 ($(platform_native_path "$WORK/wt/case-$CASE_N/spec-26-t63") removed)" 'the release itself is as ever'

# release: a terminal Orca has already released is not closed (its handle may
# be another terminal's by now), and the release goes on to the end.
CASE_DISPATCH_ID=ctx_64
finished_ticket 64
SIDECAR_64=$RUN_DIR/dispatch-implement-64.json
write_show "$WORK/show-released-64.json" succeeded settled term_impl released
CASE_SHOW_JSON=$WORK/show-released-64.json
: > "$ORCA_LOG"
run_module release --sidecar "$SIDECAR_64"
expect_exit 0 'release exits 0 for a worker whose terminal Orca has already released'
SEQUENCE=$(orca_sequence)
if [ "$SEQUENCE" = 'worker-show worker-show worker-release rm ' ]; then
  record PASS 'a released terminal is neither read nor closed: receipt, full record, worker-release, rm'
else
  record FAIL 'a released terminal is neither read nor closed: receipt, full record, worker-release, rm' "sequence=[$SEQUENCE]"
fi
CLOSE_CALLS=$(grep -c '^terminal close ' "$ORCA_LOG")
READ_CALLS=$(grep -c '^terminal read ' "$ORCA_LOG")
if [ "$CLOSE_CALLS" -eq 0 ] && [ "$READ_CALLS" -eq 0 ]; then
  record PASS 'zero terminal close calls, and no read, for a released terminal'
else
  record FAIL 'zero terminal close calls, and no read, for a released terminal' "close=$CLOSE_CALLS read=$READ_CALLS"
fi
expect_count '--terminal' 0 'no terminal is addressed at all' "$ORCA_LOG"
expect_stdout "released ctx_64 ($(platform_native_path "$WORK/wt/case-$CASE_N/spec-26-t64") removed)" 'the worktree is removed all the same'
expect_file_has '已由 Orca 释放：未读屏' 'the sidecar keeps why no model was read' "$SIDECAR_64"
if [ -n "$(json_field "$SIDECAR_64" released_at)" ]; then
  record PASS 'the sidecar records the release'
else
  record FAIL 'the sidecar records the release'
fi
: > "$ORCA_LOG"
run_module verify --run-dir "$RUN_DIR"
expect_exit 0 'verify after these releases exits 0'
expect_file_has '实现 #63 → glm-5.3 / glm-5.3[1m] / 一致' 'the receipt terminal reading reads as its record says' "$RUN_STDOUT"
expect_file_has '实现 #64 → glm-5.3 / ? / 无法核对：终端没有 Orca 当前给出的句柄，或已由 Orca 释放：未读屏' \
  'a released dispatch that was never read says so, from its record' "$RUN_STDOUT"
if grep -Eq '^terminal (read|close) ' "$ORCA_LOG"; then
  record FAIL 'a released dispatch is neither read nor closed by a later verify' "log=$(cat "$ORCA_LOG")"
else
  record PASS 'a released dispatch is neither read nor closed by a later verify'
fi

# --- headless stages: handed to the executors that read the table -------------------

# research: codex-worker.sh with --read-only, in the cwd given, run dir of its own.
fresh_case
run_module dispatch --stage research --brief "$WORK/brief-41.md" --run-dir "$RUN_DIR" --ticket 41 --cwd "$SPEC_WT"
expect_exit 0 'a research dispatch exits 0'
expect_file_has 'codex-worker' 'research is handed to codex-worker.sh' "$FAKE_LOG"
expect_file_has "ARG --cwd" 'codex-worker gets the cwd' "$FAKE_LOG"
expect_file_has "ARG $SPEC_WT" 'codex-worker runs in the cwd the caller gave' "$FAKE_LOG"
expect_file_has "ARG $WORK/brief-41.md" 'codex-worker gets the Brief' "$FAKE_LOG"
expect_file_has "ARG $RUN_DIR/research-41" 'codex-worker gets the dispatch dir as its run dir' "$FAKE_LOG"
expect_file_has 'ARG --read-only' 'research runs read-only, which is what makes it the research route' "$FAKE_LOG"
expect_file_without 'ARG --model' 'the module passes no model: the executor reads the table itself' "$FAKE_LOG"
expect_stdout "$RUN_DIR/research-41/result.md" "the report path is codex-worker's result file"
RESEARCH=$RUN_DIR/dispatch-research-41.json
expect_json headless 'the research sidecar names the headless form' "$RESEARCH" form
expect_json research 'the research sidecar names the stage' "$RESEARCH" stage
expect_json codex-glm 'the research sidecar names the research route profile' "$RESEARCH" route.profile
expect_json glm-5.3 'the research sidecar names the research route model' "$RESEARCH" route.model
expect_json high 'the research sidecar names the research route effort' "$RESEARCH" route.effort
expect_json "$(platform_native_path "$BIN/fake-codex-worker")" 'the research sidecar names the executor' "$RESEARCH" script
expect_json 0 'the research sidecar records the exit code' "$RESEARCH" exit_code
expect_json "$(platform_native_path "$RUN_DIR/research-41/result.md")" 'the research sidecar records the report path' "$RESEARCH" report_path
# The fake worker's status.json has no harness key, so stage-dispatch must not invent one
# (the module records the harness only when the worker's status.json carries it).
expect_file_without '"harness"' 'a sidecar omits harness when the worker did not record one' "$RESEARCH"
expect_file_has '本次派发路由：调研起草（research）：codex-glm / glm-5.3 / high' 'the research route is reported on stderr' "$RUN_STDERR"
if [ -s "$ORCA_LOG" ]; then
  record FAIL 'a headless dispatch calls no Orca' "log=$(cat "$ORCA_LOG")"
else
  record PASS 'a headless dispatch calls no Orca'
fi

# The executor's exit code passes through, and with it no report is claimed.
FAKE_TEST_EXIT=4
run_module dispatch --stage research --brief "$WORK/brief-41.md" --run-dir "$RUN_DIR" --ticket 42 --cwd "$SPEC_WT"
expect_exit 4 "codex-worker's exit code passes through"
expect_stdout '' 'a failed research dispatch prints no report path'
expect_json 4 'the sidecar records the failed exit code' "$RUN_DIR/dispatch-research-42.json" exit_code
expect_json '' 'the sidecar has no report path for a failed run' "$RUN_DIR/dispatch-research-42.json" report_path
FAKE_TEST_EXIT=0

# --mcp reaches codex-worker; --attempt names a second run of the same ticket.
run_module dispatch --stage research --brief "$WORK/brief-41.md" --run-dir "$RUN_DIR" --ticket 41 --cwd "$SPEC_WT" \
  --mcp ssh-manager --mcp all --attempt 2
expect_exit 0 'a research dispatch with --mcp and --attempt exits 0'
expect_file_has 'ARG --mcp' 'codex-worker gets the MCP selection' "$FAKE_LOG"
expect_file_has 'ARG ssh-manager' 'the named MCP servers pass through' "$FAKE_LOG"
expect_file_has 'ARG all' 'a second --mcp passes through' "$FAKE_LOG"
expect_json 2 'the second research attempt records its attempt number' "$RUN_DIR/dispatch-research-41-2.json" attempt

# Only the research route is read: switching it moves the sidecar, not the executor.
set_route research=codex-glm/glm-5.3/xhigh
run_module dispatch --stage research --brief "$WORK/brief-41.md" --run-dir "$RUN_DIR" --cwd "$SPEC_WT"
expect_exit 0 'a research dispatch without a ticket exits 0'
expect_json glm-5.3 'the research sidecar follows a switched research route model' "$RUN_DIR/dispatch-research.json" route.model
expect_json xhigh 'the research sidecar follows a switched research route effort' "$RUN_DIR/dispatch-research.json" route.effort
set_route research=codex-glm/glm-5.3/high

# research on a claude-type route: stage-dispatch still hands it to the real
# codex-worker.sh, which routes it to the claude headless path inside the worker
# (票 #204). The case does not swap the worker; stage-dispatch and the worker
# read the same fake table, and PATH's fake claude-glm records the argv it was
# started with and answers with a minimal stream-json run.
fresh_case
STAGE_DISPATCH_CODEX_WORKER=
STAGE_DISPATCH_STAGE_ROUTE=$WORK/fake-claude-route.sh
CODEX_WORKER_STAGE_ROUTE=$WORK/fake-claude-route.sh
WORKER_ALLOW_FLASH=1
EXTRA_PATH_PREFIX=$WORK/claude-bin
run_module dispatch --stage research --brief "$WORK/brief-41.md" --run-dir "$RUN_DIR" --ticket 41 --cwd "$SPEC_WT"
expect_exit 0 'a claude-type research dispatch exits 0 through the real codex-worker'
if [ -s "$FAKE_LOG" ]; then
  record FAIL 'the claude research case drives the real codex-worker, not the fake' "log=$(cat "$FAKE_LOG")"
else
  record PASS 'the claude research case drives the real codex-worker, not the fake'
fi
expect_file_has 'claude-glm' 'the real worker starts the claude launcher' "$CLAUDE_LOG"
expect_file_has 'ARG -p' 'the claude path runs headless (-p)' "$CLAUDE_LOG"
expect_file_has 'ARG --model' 'the claude path names a model' "$CLAUDE_LOG"
expect_file_has 'ARG glm-5.3[1m]' "the model is the routed one with the launcher's [1m] suffix" "$CLAUDE_LOG"
expect_file_has 'ARG --effort' 'the claude path names a reasoning effort' "$CLAUDE_LOG"
expect_file_has 'ARG high' 'the effort is the routed one' "$CLAUDE_LOG"
expect_file_has 'ARG stream-json' 'the claude path asks for the stream-json it normalizes' "$CLAUDE_LOG"
expect_file_has 'PROMPT 本任务只读' 'the claude path delivers the prompt on stdin' "$CLAUDE_LOG"
expect_file_without 'ARG 本任务只读' 'the claude path puts no prompt in argv' "$CLAUDE_LOG"
RESEARCH_CLAUDE=$RUN_DIR/dispatch-research-41.json
RESEARCH_CLAUDE_RUN=$RUN_DIR/research-41
expect_json claude-glm 'the claude research sidecar names the routed profile' "$RESEARCH_CLAUDE" route.profile
expect_json glm-5.3 'the claude research sidecar names the routed model' "$RESEARCH_CLAUDE" route.model
expect_json high 'the claude research sidecar names the routed effort' "$RESEARCH_CLAUDE" route.effort
expect_json claude 'the claude research sidecar records the harness the worker ran' "$RESEARCH_CLAUDE" harness
expect_json "$(platform_native_path "$ROOT/scripts/codex-worker.sh")" 'the claude research sidecar names the real worker' "$RESEARCH_CLAUDE" script
# The result file is the worker's own record (status.json's result_file, built
# from RUN_DIR in the native form a node argv carries: run 48895905840, #270),
# so expect that same form; on macOS and Linux it is the POSIX path.
expect_json "$(platform_native_path "$RESEARCH_CLAUDE_RUN/result.md")" 'the claude research sidecar records the worker result file' "$RESEARCH_CLAUDE" report_path
expect_json claude 'the worker status.json records the claude harness' "$RESEARCH_CLAUDE_RUN/status.json" harness
expect_json claude-glm 'the worker status.json records the routed profile' "$RESEARCH_CLAUDE_RUN/status.json" profile
expect_json glm-5.3 'the worker status.json records the routed model' "$RESEARCH_CLAUDE_RUN/status.json" model
expect_json high 'the worker status.json records the routed effort' "$RESEARCH_CLAUDE_RUN/status.json" thinking
expect_json ok 'the worker reports a completed run' "$RESEARCH_CLAUDE_RUN/status.json" status
# Back to the case's own table and fakes for the stages that follow.
STAGE_DISPATCH_STAGE_ROUTE=$ROOT/scripts/stage-route.sh
CODEX_WORKER_STAGE_ROUTE=
WORKER_ALLOW_FLASH=
EXTRA_PATH_PREFIX=

# review: opus-review.sh --kind code on the review route, findings where --out says.
run_module dispatch --stage review --input HEAD~1 --run-dir "$RUN_DIR" --ticket 41 --cwd "$SPEC_WT" --timeout 900
expect_exit 0 'a code review dispatch exits 0'
expect_file_has 'opus-review' 'review is handed to opus-review.sh' "$FAKE_LOG"
expect_file_has 'ARG --kind' 'opus-review gets its kind' "$FAKE_LOG"
expect_file_has 'ARG code' 'a review dispatch is a code review by default' "$FAKE_LOG"
expect_file_has 'ARG --input' 'opus-review gets the input' "$FAKE_LOG"
expect_file_has 'ARG HEAD~1' 'the fixed point passes through' "$FAKE_LOG"
expect_file_has "ARG $RUN_DIR/review-41/findings.md" 'the findings file defaults into the dispatch dir' "$FAKE_LOG"
expect_file_has "ARG $SPEC_WT" 'opus-review runs in the cwd the caller gave' "$FAKE_LOG"
expect_file_has 'ARG --timeout' 'the timeout passes through' "$FAKE_LOG"
expect_file_has 'ARG 900' 'the timeout value passes through' "$FAKE_LOG"
expect_stdout "$RUN_DIR/review-41/findings.md" 'the findings path is printed'
REVIEW=$RUN_DIR/dispatch-review-41.json
expect_json headless 'the review sidecar names the headless form' "$REVIEW" form
expect_json review 'the review sidecar names the stage' "$REVIEW" stage
expect_json claude 'the review sidecar names the review route profile' "$REVIEW" route.profile
expect_json opus 'the review sidecar names the review route model' "$REVIEW" route.model
expect_json "$(platform_native_path "$BIN/fake-opus-review")" 'the review sidecar names the executor' "$REVIEW" script
expect_json "$(platform_native_path "$RUN_DIR/review-41/findings.md")" 'the review sidecar records the findings path' "$REVIEW" report_path

# A draft review takes a file; --out names the findings file; the exit code
# passes through.
printf '%s\n' '# draft' 'A draft spec.' > "$WORK/draft.md"
run_module dispatch --stage review --kind draft --input "$WORK/draft.md" --run-dir "$RUN_DIR" --out "$WORK/draft-findings.md"
expect_exit 0 'a draft review dispatch exits 0'
expect_file_has 'ARG draft' 'the draft kind passes through' "$FAKE_LOG"
expect_file_has "ARG $WORK/draft.md" 'the draft file passes through' "$FAKE_LOG"
expect_stdout "$WORK/draft-findings.md" 'the findings path is the --out the caller gave'
FAKE_TEST_EXIT=7
run_module dispatch --stage review --input HEAD~1 --run-dir "$RUN_DIR" --ticket 42
expect_exit 7 "opus-review's exit code passes through"
expect_json 7 'the review sidecar records the failed exit code' "$RUN_DIR/dispatch-review-42.json" exit_code
expect_stdout '' 'a failed review dispatch prints no findings path'
FAKE_TEST_EXIT=0

# diagnosis: opus-review.sh --kind diagnose on the diagnosis route, which can
# differ from the review route.
printf '%s\n' '# failure record' 'Two failures.' > "$WORK/failure.md"
set_route diagnosis=claude-glm/glm-5.4/medium
run_module dispatch --stage diagnosis --input "$WORK/failure.md" --run-dir "$RUN_DIR"
expect_exit 0 'a diagnosis dispatch exits 0'
expect_file_has 'ARG diagnose' 'diagnosis is the diagnose kind' "$FAKE_LOG"
expect_file_has "ARG $WORK/failure.md" 'the failure record passes through' "$FAKE_LOG"
expect_stdout "$RUN_DIR/diagnosis/findings.md" 'the findings path is printed'
expect_json diagnosis 'the diagnosis sidecar names the stage' "$RUN_DIR/dispatch-diagnosis.json" stage
expect_json claude-glm 'the diagnosis sidecar names the diagnosis route profile' "$RUN_DIR/dispatch-diagnosis.json" route.profile
expect_json medium 'the diagnosis sidecar names the diagnosis route effort' "$RUN_DIR/dispatch-diagnosis.json" route.effort
expect_file_has '本次派发路由：诊断（diagnosis）：claude-glm / glm-5.4 / medium' 'the diagnosis route is reported on stderr' "$RUN_STDERR"
set_route diagnosis=claude/opus/high

# An executor that is not there is exit 6.
STAGE_DISPATCH_CODEX_WORKER=$WORK/no-such-codex-worker
run_module dispatch --stage research --brief "$WORK/brief-41.md" --run-dir "$RUN_DIR" --ticket 43
expect_exit 6 'a missing research executor exits 6'
expect_file_has 'research executor was not found' 'the missing executor is named' "$RUN_STDERR"
STAGE_DISPATCH_CODEX_WORKER=$BIN/fake-codex-worker
STAGE_DISPATCH_OPUS_REVIEW=$WORK/no-such-opus-review
run_module dispatch --stage review --input HEAD~1 --run-dir "$RUN_DIR" --ticket 44
expect_exit 6 'a missing review executor exits 6'
STAGE_DISPATCH_OPUS_REVIEW=$BIN/fake-opus-review

# Usage of the headless stages.
run_module dispatch --stage review --run-dir "$RUN_DIR"
expect_exit 64 'a review dispatch without --input exits 64'
run_module dispatch --stage diagnosis --input "$WORK/failure.md" --kind draft --run-dir "$RUN_DIR"
expect_exit 64 'a diagnosis dispatch with --kind exits 64'
run_module dispatch --stage research --input "$WORK/draft.md" --run-dir "$RUN_DIR"
expect_exit 64 'a research dispatch without --brief exits 64'
run_module dispatch --stage review --kind draft --input "$WORK/no-such-draft.md" --run-dir "$RUN_DIR"
expect_exit 64 'a draft review whose draft file is missing exits 64'
run_module dispatch --stage review --input HEAD~1 --cwd "$WORK/no-such-dir" --run-dir "$RUN_DIR"
expect_exit 64 'a dispatch whose --cwd is missing exits 64'
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" --run run_spec26 --run-dir "$RUN_DIR" \
  --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 41 --mcp ssh-manager
expect_exit 64 'an implementation dispatch with --mcp exits 64'
run_module dispatch --stage research --brief "$WORK/brief-41.md" --run-dir "$RUN_DIR" --mcp-config "$WORK/mcp.json"
expect_exit 64 'a research dispatch with --mcp-config exits 64'

# wait and release have nothing to do for a headless dispatch.
: > "$ORCA_LOG"
run_module release --sidecar "$REVIEW"
expect_exit 0 'release of a headless dispatch exits 0'
expect_file_has 'nothing to release' 'release says why' "$RUN_STDERR"
if [ -s "$ORCA_LOG" ]; then
  record FAIL 'release of a headless dispatch calls no Orca' "log=$(cat "$ORCA_LOG")"
else
  record PASS 'release of a headless dispatch calls no Orca'
fi
run_module wait --sidecar "$REVIEW" --timeout 1
expect_exit 64 'wait on a headless dispatch exits 64'
expect_file_has 'nothing to wait for' 'wait says why' "$RUN_STDERR"

# Relative paths are resolved against the caller's directory before they travel
# into another one: the executor runs in --cwd, the terminal in the worktree.
cd "$WORK"
run_module dispatch --stage research --brief brief-41.md --run-dir "$RUN_DIR" --ticket 45 --cwd "$SPEC_WT"
expect_exit 0 'a research dispatch with a relative Brief exits 0'
expect_file_has "ARG $WORK/brief-41.md" 'the Brief reaches codex-worker as an absolute path' "$FAKE_LOG"
run_module dispatch --stage review --input draft.md --run-dir "$RUN_DIR" --ticket 46 --out relative-findings.md
expect_exit 0 'a review dispatch with a relative --out exits 0'
expect_stdout "$WORK/relative-findings.md" 'a relative --out is resolved against the caller directory'
run_module dispatch --stage implementation --brief brief-41.md \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 45 \
  --mcp-config wt/../mcp.json
expect_exit 0 'an implement dispatch with a relative --mcp-config exits 0'
expect_launch_script "--mcp-config $WORK/mcp.json; echo" 'the MCP config reaches the launch script as a physical absolute path'
cd "$ROOT"

# A claude-deepseek implementation route opens an interactive worker like the other
# claude profiles (issue #102); its launcher is the profile's own.
set_route implementation=claude-deepseek/deepseek-flash/medium
: > "$ORCA_LOG"
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 56
expect_exit 0 'a claude-deepseek implementation route exits 0'
expect_launch_script 'claude-deepseek --dangerously-skip-permissions --model deepseek-flash --effort medium; echo $? > ' \
  'the claude-deepseek route runs its launcher with --model and --effort'
set_route implementation=claude-glm/glm-5.3/high

# --- Windows (Git Bash): the launch path and every path: go through cygpath -m ---
# `uname -s` says MINGW and cygpath -m turns /… into C:/…, the form Orca's own
# program reads. The launch script itself stays on disk at the MSYS path bash
# executes; only the path handed to Orca is converted, and so is every `path:`
# argument (--repo, --worktree, --parent-worktree).
fresh_case
EXTRA_PATH_PREFIX=$WIN_BIN
run_module dispatch --stage implementation --brief "$WORK/brief-41.md" \
  --run run_spec26 --run-dir "$RUN_DIR" --parent-worktree "$SPEC_WT" --base-branch spec-26 --ticket 57
expect_exit 0 'a MINGW dispatch exits 0'
if [ "$(terminal_command)" = "bash \"C:$RUN_DIR/implement-57/launch.sh\"" ]; then
  record PASS 'the terminal command names launch.sh in the C:/ form cygpath -m gives'
else
  record FAIL 'the terminal command names launch.sh in the C:/ form cygpath -m gives' "command=[$(terminal_command)]"
fi
expect_file_has 'claude-glm --dangerously-skip-permissions --model glm-5.3\[1m\] --effort high; echo $? > ' \
  'the launch script is written where bash will run it: the MSYS path, with the route line' \
  "$RUN_DIR/implement-57/launch.sh"
expect_file_has "$RUN_DIR/implement-57/exit-code" \
  'the launch script records the exit code at the MSYS path the dispatch reads' \
  "$RUN_DIR/implement-57/launch.sh"
# On Windows the repo path reaches the module already in the native form git
# prints (git worktree list says C:/...), and the conversion leaves an
# already-native path alone; off Windows the case simulates that conversion
# with the fake cygpath's C: prefix on the POSIX path (run 48895905840, #270).
if platform_is_windows; then
  REPO_ARG=path:$(platform_native_path "$REPO")
else
  REPO_ARG=path:C:$REPO
fi
if [ "$(value_after --repo 1)" = "$REPO_ARG" ]; then
  record PASS 'the repository path: argument is converted to the C:/ form'
else
  record FAIL 'the repository path: argument is converted to the C:/ form' "repo=[$(value_after --repo 1)], expected [$REPO_ARG]"
fi
expect_file_has "path:C:$SPEC_WT" 'the parent worktree path: argument is converted to the C:/ form' "$ORCA_LOG"
expect_file_has "path:C:$CASE_CREATE_ROOT/spec-26-t57" \
  'the terminal worktree path: argument is converted to the C:/ form' "$ORCA_LOG"
expect_file_without 'path:/' 'no path: argument is left in the MSYS form' "$ORCA_LOG"
EXTRA_PATH_PREFIX=

# --- the header, the docs and the library rules --------------------------------------

# The header is the module's contract: usage, exit codes, sidecar fields.
HEADER=$WORK/header.txt
sed -n '1,/^set -u$/p' "$SCRIPT" > "$HEADER"
for text in 'Usage:' 'stage-dispatch.sh dispatch --stage implementation' \
  'stage-dispatch.sh wait --sidecar <file>' 'stage-dispatch.sh release --sidecar <file>' \
  'stage-dispatch.sh verify --run-dir <dir>' \
  'Exit codes:' '2  release refused' '5  the wait timed out' '6  a prerequisite is missing' \
  '7  the wait returned on another dispatch' '8  the wait took mail' '64 bad usage' \
  'Sidecar fields:' 'dispatch_id' 'terminal' 'worktree' 'route' 'bare_note' 'actual_model' \
  'ISS_DISPATCH_BARE is the' '--append-system-prompt-file' '--mcp-config' \
  'merge role never starts lean' 'exits 8 before reporting anything else' \
  'report-from-worktree.md' 'worker_done' '--delete-branch' 'Test hooks:' \
  'verify, for the reports' 'terminal read --screen' 'projection.provider' \
  'release takes the reading before' 'verify exits 0 whatever' 'The effort is not verified' \
  'worker-show receipt names (result.terminal' 'lib-orca.sh' 'Rule 3' \
  'terminalState is released' 'so that one is not closed' \
  'verify asks worker-show before terminal' 'for the current one, Rule 3'; do
  expect_file_has "$text" "header documents [$text]" "$HEADER"
done
run_module --help
expect_exit 0 '--help exits 0'
expect_file_has 'Usage: stage-dispatch.sh' '--help prints the usage' "$RUN_STDOUT"
expect_file_has 'warns, never fails' 'the usage says verify never fails on a verdict' "$RUN_STDOUT"
expect_file_has 'unwritable sidecar excepted' 'the usage names the two ways verify does exit non-zero' "$RUN_STDOUT"

# The module leaves the Orca executable to the library and keeps none of its own.
if grep -Fq 'ISS_ORCA' "$SCRIPT"; then
  record FAIL 'stage-dispatch.sh leaves ISS_ORCA to the library'
else
  record PASS 'stage-dispatch.sh leaves ISS_ORCA to the library'
fi
if grep -Eq '"\$ORCA"|\$\{ORCA\}|\$ORCA ' "$SCRIPT"; then
  record FAIL 'stage-dispatch.sh keeps no Orca executable of its own'
else
  record PASS 'stage-dispatch.sh keeps no Orca executable of its own'
fi
# Every Orca call is a library call: no `orca` in command position in the
# module (error messages may name the command that failed).
if grep -vE '^\s*#' "$SCRIPT" | grep -Eq '(^|[;&|])\s*orca |\$\(\s*orca |exec\s+orca '; then
  record FAIL 'stage-dispatch.sh starts no orca command itself'
else
  record PASS 'stage-dispatch.sh starts no orca command itself'
fi
# Every script that loads the receipt decoder hands native node the script
# directory through platform_native_path: under a Windows .cmd shim
# (MSYS_NO_PATHCONV=1) a bare POSIX positional path is not translated for a
# non-MSYS program, and require would look under C:\c\... (Rule 3,
# lib-platform.sh; docs/orca-smoke-2026-12-06-windows.md:99-100).
for name in stage-dispatch.sh design-session.sh close-self.sh keeper.sh sweep-worktrees.sh; do
  if grep -Eq "^[[:space:]]*' .*\"\\\$(HERE|SCRIPT_DIR)\"" "$ROOT/scripts/$name"; then
    record FAIL "$name loads the receipt decoder through platform_native_path" \
      "a node positional argument takes a bare script directory"
  elif ! grep -Eq 'platform_native_path "\$(HERE|SCRIPT_DIR)"' "$ROOT/scripts/$name"; then
    record FAIL "$name loads the receipt decoder through platform_native_path" \
      "no platform_native_path wrapper for the script directory"
  else
    record PASS "$name loads the receipt decoder through platform_native_path"
  fi
done
expect_file_has 'bash scripts/test-stage-dispatch.sh' 'MAINTAINING registers the new test' "$ROOT/MAINTAINING.md"
expect_file_has 'worker-show' 'MAINTAINING library entry names the new worker-show test' "$ROOT/MAINTAINING.md"
expect_file_has 'worktree create` 带 `--parent-worktree' 'MAINTAINING library entry names the new child worktree form' "$ROOT/MAINTAINING.md"

# The guard `orca` on PATH was never reached: every case went through ISS_ORCA
# and the shared fake. (The per-dispatch check keeps this early; this one covers
# the whole suite.)
if [ -s "$GUARD_LOG" ]; then
  record FAIL 'no case ever reached the guard orca on PATH' "log=$(cat "$GUARD_LOG")"
else
  record PASS 'no case ever reached the guard orca on PATH'
fi

if [ "$FAILED" -gt 0 ]; then
  printf 'Artifacts: %s\n' "$WORK"
fi
printf 'Summary: %d passed, %d failed\n' "$PASSED" "$FAILED"
printf 'STAGE_DISPATCH_COUNT=%d\n' "$PASSED"
[ "$FAILED" -eq 0 ] || printf 'STAGE_DISPATCH_FAILED=%d\n' "$FAILED"
[ "$FAILED" -eq 0 ]
[ "$FAILED" -eq 0 ]

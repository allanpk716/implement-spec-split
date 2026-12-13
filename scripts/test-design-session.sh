#!/usr/bin/env bash
# Isolated fake-Orca tests for scripts/design-session.sh.
# Orca is the shared fake (scripts/testing/fake-orca.sh) outside PATH, named by
# ISS_ORCA (the one Orca replacement variable). What it answers -- run-create,
# worker-start, check, terminal create/wait/close/switch -- is scenario data
# addressed by command family/subcommand under a per-case scenario root; check's
# multi-turn answers (an unrelated message before the handoff, a wrong report
# path before a timeout) are that address's ordered queue. The side effects the
# product depends on are scenario hooks: worker-start records the Task file,
# check writes the handoff and its answer, terminal create schedules the exit
# code. Every call lands in the fake's one call log, which the assertions read
# rendered rather than through the old inline ARG-line log. The shared guard
# `orca` on the tests' PATH refuses every call and logs any it gets, so a
# wrapper that stops going through ISS_ORCA fails here instead of reaching the
# real Orca.
# The Stage route table is the real scripts/stage-route.sh reading a table of
# this test's own (ISS_STAGE_ROUTE_FILE), so the user's real table is never read
# and the first run's migration never reaches the real ~/.claude/state.

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT=$ROOT/scripts/design-session.sh
# A `path:` selector handed to Orca is the native form a non-MSYS program reads
# (Rule 3, lib-platform.sh), so a whole-value expectation is that same form; on
# macOS it is the physical POSIX path the test builds.
# shellcheck source=lib-platform.sh
source "$ROOT/scripts/lib-platform.sh"
# The original receipt files the scenario answers reference, so a receipt the
# suite uses unchanged is not copied a second time.
RECEIPTS=$ROOT/scripts/testing/orca-fixtures
WORK=$(mktemp -d "${TMPDIR:-/tmp}/design-session-test.XXXXXX")
WORK=$(cd "$WORK" && pwd)
BIN=$WORK/bin
# A Windows-flavoured PATH prefix for the one MINGW case: Git Bash's uname -s
# and a fake cygpath. DESIGN_EXTRA_PATH puts it ahead of BIN for that case only.
WIN_BIN=$WORK/win-bin
# The shared fake Orca lives outside PATH and is named only through ISS_ORCA;
# the `orca` on the tests' PATH is the shared guard, which refuses every call
# and logs any it gets (asserted empty at the end).
ORCA_BIN=$WORK/orca-bin
ORCA_GUARD_LOG=$WORK/orca-guard.log
US=$'\x1f'
# The unified call log rendered for the assertions: one line per call, its argv
# words space-joined. CHECK_LOG keeps the check calls only; ORCA_CALLS is the
# raw log of the current case, whose argument boundaries are the unit separator.
ORCA_LOG=$WORK/orca.log
CHECK_LOG=$WORK/check.log
ORCA_CALLS=
# The current case's scenario root and run directory (the fake's two protocol
# roots), replaced by every run_design_session.
ORCA_SCENARIO=
ORCA_RUNTIME=
CASE_N=0
PROMPT_LOG=$WORK/prompt.txt
REPORT=$WORK/reported-handoff.md
REPORT_LOG=$WORK/reported-path.txt
TOPIC_FILE=$WORK/topic-with-shell-characters.md
EMPTY_TOPIC_FILE=$WORK/empty-topic.md
STAGE_ROUTE_FILE=$WORK/stage-route
FAKE_STAGE_ROUTE=$WORK/fake-stage-route.sh
PASSED=0
FAILED=0
RUN_EXIT=
RUN_STDOUT=$WORK/stdout.txt
RUN_STDERR=$WORK/stderr.txt

# The table and HOME of this test alone: design-session.sh and stage-route.sh
# never look at the user's real ~/.claude/state.
: > "$STAGE_ROUTE_FILE"
mkdir -p "$WORK/home"
export ISS_STAGE_ROUTE_FILE=$STAGE_ROUTE_FILE
export HOME=$WORK/home
# The wrapper reads the machine's Claude Code config dir for the upstream
# skills the prompt has the session Read (CLAUDE_CONFIG_DIR, else ~/.claude):
# the test HOME gets a fake install of mattpocock-skills, recorded the way the
# installer records one, so the wrapper resolves real paths without touching
# the machine's plugins. (The upstream layout: a category folder per skill.)
unset CLAUDE_CONFIG_DIR
PLUGIN_DIR=$WORK/home/.claude/plugins/cache/mattpocock/mattpocock-skills/1.3.1
for skill in engineering/wayfinder engineering/to-spec engineering/to-tickets; do
  mkdir -p "$PLUGIN_DIR/skills/$skill"
  printf -- '---\nname: %s\n---\nfake %s body\n' "$(basename "$skill")" "$(basename "$skill")" \
    > "$PLUGIN_DIR/skills/$skill/SKILL.md"
done
mkdir -p "$WORK/home/.claude/plugins"
printf '%s\n' '{"version":2,"plugins":{"mattpocock-skills@mattpocock":[{"scope":"user","installPath":"'"$PLUGIN_DIR"'","version":"1.3.1"}]}}' \
  > "$WORK/home/.claude/plugins/installed_plugins.json"
WAYFINDER_FILE=$PLUGIN_DIR/skills/engineering/wayfinder/SKILL.md
TO_SPEC_FILE=$PLUGIN_DIR/skills/engineering/to-spec/SKILL.md
TO_TICKETS_FILE=$PLUGIN_DIR/skills/engineering/to-tickets/SKILL.md

cleanup() {
  rc=$?
  trap - EXIT HUP INT TERM
  if [ "$rc" -eq 0 ] && [ "$FAILED" -eq 0 ]; then
    # Keep mktemp scratch in place; the tests must not recursively delete it.
    :
  fi
  exit "$rc"
}
trap cleanup EXIT HUP INT TERM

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

expect_same_file() {
  expected=$1
  name=$2
  actual=$3
  if [ -f "$actual" ] && cmp -s "$expected" "$actual"; then
    record PASS "$name"
  else
    record FAIL "$name" "actual=$actual"
  fi
}

# The argv word after the first occurrence of a flag in the current case's raw
# call log, or nothing. The raw log separates arguments with the unit
# separator, so a value that itself contains spaces (the terminal command)
# survives; the rendered view could not tell those words apart.
call_value_after() { # flag
  [ -f "$ORCA_CALLS" ] || return 0
  awk -F "$US" -v flag="$1" '{
    for (i = 1; i < NF; i++) if ($i == flag) { print $(i + 1); exit }
  }' "$ORCA_CALLS"
}

# The command the fake orca was last told to run in a terminal.
terminal_command() { call_value_after --command; }

# The launch.sh path that command names (`bash "<path>"`), or nothing. Since
# ADR 0005 the terminal command is one bash invocation of the generated script.
launch_script() {
  command=$(terminal_command)
  case "$command" in
    'bash "'*'"') command=${command#bash \"}; printf '%s' "${command%\"}" ;;
    *) printf '' ;;
  esac
}

# The terminal command is `bash "<launch.sh>"` and that file exists.
expect_terminal_bash() { # name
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
  script=$(launch_script)
  if [ -n "$script" ] && grep -Fq -- "$1" "$script" 2>/dev/null; then
    record PASS "$2"
  else
    record FAIL "$2" "launch script [${script:-none}] has no [$1]"
  fi
}

# The generated launch.sh records the exit code beside itself, in the run
# directory the wrapper reads it from. On Windows the terminal command names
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

# Two spellings of the handoff path name one file: the session prints the path
# the receipt parser matched, which on Windows is the native C:/ form MSYS
# rewrote the wrapper's spelling into (票 #297), while the test's own literals
# and the hook's report log carry the MSYS spelling. The directories compare
# physicalised, the file names literally.
same_report_path() { # <a> <b>
  local a_dir b_dir
  a_dir=$(cd "${1%/*}" 2>/dev/null && pwd -P) || return 1
  b_dir=$(cd "${2%/*}" 2>/dev/null && pwd -P) || return 1
  [ "$a_dir" = "$b_dir" ] && [ "${1##*/}" = "${2##*/}" ]
}

# Prints the Orca subcommands the unified call log holds, in order, space
# separated (each call's second argv word: run-create, create, worker-start,
# wait, check, switch, close).
orca_sequence() {
  awk 'NF >= 2 { print $2 }' "$ORCA_LOG" | tr '\n' ' '
}

# The synchronous chain, the background terminal wait excluded: the wrapper
# launches the wait before the check loop, but the two background children's
# execution order on the call log is a spawn race under MSYS -- the T1 run's
# attempt logs flip [wait check] and [check wait] (票 #297) -- so the wait's
# position is not asserted, only that it ran, exactly once.
sync_orca_sequence() {
  awk 'NF >= 2 && $2 != "wait" { print $2 }' "$ORCA_LOG" | tr '\n' ' '
}

terminal_wait_count() {
  grep -c '^terminal wait ' "$ORCA_LOG" 2>/dev/null || true
}

# Whether some call's first two argv words are exactly <address> (`terminal
# close`, `orchestration worker-start`, ...).
orca_called() { # address
  grep -q -E -- "^$1( |\$)" "$ORCA_LOG" 2>/dev/null
}

expect_orca_called() { # address name
  if orca_called "$1"; then
    record PASS "$2"
  else
    record FAIL "$2" "no $1 call; log=$(cat "$ORCA_LOG" 2>/dev/null)"
  fi
}

# Whether some call carries <flag> as one whole argv field of the raw call log,
# so `--run` is not satisfied by a longer flag such as `--run-id`.
expect_call_arg() { # flag name
  if [ -f "$ORCA_CALLS" ] &&
     awk -F "$US" -v want="$1" '{ for (i = 1; i <= NF; i++) if ($i == want) { found = 1; exit } } END { exit found ? 0 : 1 }' "$ORCA_CALLS"; then
    record PASS "$2"
  else
    record FAIL "$2" "no [$1] argument in $(basename "${ORCA_CALLS:-none}")"
  fi
}

# Sets the design route through the real table script, the way /grill-router does.
set_design_route() { # <profile>/<model>/<effort>
  "$ROOT/scripts/stage-route.sh" use "design=$1" >/dev/null 2>&1
}

mkdir -p "$BIN" "$WIN_BIN" || exit 1
cat > "$WIN_BIN/uname" <<'EOF'
#!/usr/bin/env bash
printf 'MINGW64_NT-10.0-19045\n'
EOF
# The design session loads the receipt decoder by the script directory, which
# production converts for a native node (Rule 3, lib-platform.sh). The node in
# this simulation is the POSIX one, so the repository's scripts directory stays
# in MSYS form and node can read it; every other path converts as on Windows.
# `-u` is the reverse of `-m` (native -> MSYS), so a hook that turns a native
# path back into the shell's spelling goes through the same conversion. It
# appends every `-u` call to $WORK/cygpath-u.log so the MINGW case can tell a
# hook that went through platform_msys_path from one that hand-stripped the
# drive letter: the two produce the same MSYS path here, and only the call
# log tells them apart.
cat > "$WIN_BIN/cygpath" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = "-m" ] && [ "\${2:-}" != "$ROOT/scripts" ]; then
  printf 'C:%s\n' "\${2:-}"; exit 0
fi
if [ "\${1:-}" = "-u" ]; then
  printf -- '-u %s\n' "\${2:-}" >> "$WORK/cygpath-u.log"
  printf '%s\n' "\${2#C:}"; exit 0
fi
printf '%s\n' "\${2:-}"
EOF
chmod +x "$WIN_BIN/uname" "$WIN_BIN/cygpath"
printf '%s\n' 'Spec #15, tickets #18.' > "$REPORT"

# The shared fake Orca (#255) answers only from the current case's scenario
# root (FAKE_ORCA_FIXTURE_DIR) and keeps its one call log and queue state in
# the case's run directory (FAKE_ORCA_RUN_DIR); a new run directory resets the
# queue and the call log together. It lives outside PATH, named only through
# ISS_ORCA.
mkdir -p "$ORCA_BIN"
cp "$ROOT/scripts/testing/fake-orca.sh" "$ORCA_BIN/orca"
chmod +x "$ORCA_BIN/orca"

# The hooks a scenario entry runs before or after answering. The fake itself
# owns no suite-specific side effect; these carry the three the product depends
# on: the Task file worker-start is given, the handoff and answer a check
# takes, and the exit code the launcher would leave behind.
HOOKS=$WORK/orca-hooks
mkdir -p "$HOOKS"

cat > "$HOOKS/capture-prompt.sh" <<'EOF'
#!/usr/bin/env bash
# worker-start's --spec-file is the Task the wrapper wrote; recording it keeps
# the prompt assertions reading the file the wrapper actually delivered.
set -u
previous=
for argument in "$@"; do
  if [ "$previous" = --spec-file ]; then
    cat "$argument" > "$(cat "$FAKE_ORCA_FIXTURE_DIR/prompt-log-path")"
  fi
  previous=$argument
done
EOF

cat > "$HOOKS/check-answer.sh" <<'EOF'
#!/usr/bin/env bash
# The check answer names the run directory's handoff.md, and the file is
# written first, as the old inline branch did. check-report-path overrides the
# path, handoff-source the content, check-handoff=missing leaves the report
# file absent, and check-batch=with-noise adds other mail to the batch.
set -u
fixture=$FAKE_ORCA_FIXTURE_DIR
delay=$(cat "$fixture/check-sleep" 2>/dev/null || true)
[ -n "$delay" ] || delay=0
sleep "$delay"
# A hold that outlives its case is harmless on purpose: the prompt log and the
# report log this hook reads and writes are the case's own files (see
# new_orca_case), so a late wake-up reads and writes the case it belongs to,
# never the case that happens to be running (票 #297). The hook must not try
# to detect its caller's death: the backgrounded check is a subshell wrapper,
# whose kill does not reach the fake and its in-flight hook, so $PPID here
# outlives the wrapper no matter what it watches.
if [ -f "$fixture/check-report-path" ]; then
  report=$(cat "$fixture/check-report-path")
else
  prompt_log=$(cat "$fixture/prompt-log-path")
  report_dir=$(sed -n 's/^运行目录：//p' "$prompt_log" | head -1)
  report="$report_dir/handoff.md"
fi
printf '%s\n' "$report" > "$(cat "$fixture/report-log-path")"
# The receipt names the report path in the spelling the session's receipt
# parser will compare. The parser receives this wait's RUN_DIR/handoff.md as
# node's argv, and a native (win32) node is handed that path already converted
# by the MSYS runtime at exec -- so the receipt side must go through the same
# argv boundary, not through cygpath: the two conversions can disagree on the
# spelling (cygpath answers long names where the argv conversion may answer
# RUNNER~1, and the MINGW case's fake cygpath answers a drive-strip the argv
# conversion never produces), and the comparison is a strict equality (票
# #267 的拼写口径; run 49049680745: the fake-cygpath receipt never matched and
# the wait died on the second, exhausted check). The form still follows the
# node that runs (win32), never the uname a case fakes: a POSIX node passes
# argv through unchanged, so the simulated MINGW case keeps comparing the MSYS
# spelling (票 #297). The file itself is still written and logged at the
# shell's own spelling below.
receipt_report=$report
case "$(node -p 'process.platform' 2>/dev/null)" in
  win32)
    receipt_report=$(node -p 'process.argv[1]' "$report" 2>/dev/null) || receipt_report=$report
    ;;
esac
if [ "$(cat "$fixture/check-handoff" 2>/dev/null)" = missing ]; then
  :
elif [ -f "$fixture/handoff-source" ]; then
  cp "$(cat "$fixture/handoff-source")" "$report"
else
  printf 'Spec #15, tickets #18.\n' > "$report"
fi
if [ "$(cat "$fixture/check-batch" 2>/dev/null)" = with-noise ]; then
  printf '{"ok":true,"result":{"messages":[{"id":"msg-1","payload":{"reportPath":"%s"}},{"id":"noise","payload":{"body":"not a handoff"}}]}}\n' "$receipt_report" > "$fixture/check-answer.json"
else
  printf '{"ok":true,"result":{"messages":[{"id":"msg-1","payload":{"reportPath":"%s"}}]}}\n' "$receipt_report" > "$fixture/check-answer.json"
fi
EOF

cat > "$HOOKS/late-exit-code.sh" <<'EOF'
#!/usr/bin/env bash
# Orca's terminal outlives what was typed into it, so terminal create schedules
# the exit code the typed command would write and never reports the exit
# itself. The command is one bash invocation of <run dir>/launch.sh (ADR 0005);
# on a MINGW case the path is the C:/ form cygpath -m gave, so the platform
# library's platform_msys_path (cygpath -u) turns it back into the MSYS path
# beside the real run directory. The fake cygpath's `-u` is itself a drive
# strip, so the resulting path alone cannot show the hook went through the
# platform library; the suite reads the fake's `-u` call log for that, which a
# hand-written `${rest#C:}` would leave empty.
set -u
. "$(cat "$FAKE_ORCA_FIXTURE_DIR/platform-lib")"
run_dir=
previous=
for argument in "$@"; do
  if [ "$previous" = --command ]; then
    rest=$(dirname "${argument#bash }" | tr -d '"')
    run_dir=$(platform_msys_path "$rest")
  fi
  previous=$argument
done
delay=$(cat "$FAKE_ORCA_FIXTURE_DIR/create-delay" 2>/dev/null || true)
[ -n "$delay" ] || delay=30
(
  sleep "$delay"
  printf '0\n' > "$run_dir/exit-code"
) >/dev/null 2>&1 &
EOF

cat > "$HOOKS/wait-delay.sh" <<'EOF'
#!/usr/bin/env bash
# The one terminal wait is held for as long as the scenario says; the wrapper
# cuts it short when the handoff arrives first.
set -u
delay=$(cat "$FAKE_ORCA_FIXTURE_DIR/wait-delay" 2>/dev/null || true)
[ -n "$delay" ] || delay=6
sleep "$delay"
EOF
chmod +x "$HOOKS"/*.sh

# One case's response table under <scenario>/<address>/<entry>. Each case gets
# a fresh scenario root and run directory, so its queue and call log start
# empty; the ordered entries are the protocol's same-address queue.
orca_entry() { # address entry-subdir
  mkdir -p "$ORCA_SCENARIO/$1/$2"
  printf '%s\n' "$ORCA_SCENARIO/$1/$2"
}

# How many ordered check answers the queue has consumed: one answered call per
# `orchestration check` line in the unified call log (CHECK_LOG is that view of
# it, rendered with the rest of the assertions). The fake's private queue layout
# stays out of the suite.
check_answers_consumed() {
  grep -c '^orchestration check ' "$CHECK_LOG" 2>/dev/null || true
}

expect_check_answers() { # expected name
  actual=$(check_answers_consumed)
  if [ "$actual" -eq "$1" ]; then
    record PASS "$2"
  else
    record FAIL "$2" "answers consumed=$actual, expected=$1"
  fi
}

# The check address's ordered answers: the handoff (the default), a batch that
# names the handoff plus other mail, a handoff whose report file is missing,
# one unrelated message before the handoff, a wrong report path before a
# timeout, a plain timeout, a malformed payload, or a failing call.
build_check_scenario() {
  case "${CASE_CHECK:-handoff}" in
    fail)
      entry=$(orca_entry orchestration/check entries/1)
      printf 'fake orca check failed\n' > "$entry/stderr"
      printf '70\n' > "$entry/exit"
      ;;
    timeout)
      entry=$(orca_entry orchestration/check entries/1)
      printf '%s\n' "$RECEIPTS/check-timed-out.json" > "$entry/ref"
      ;;
    malformed)
      entry=$(orca_entry orchestration/check entries/1)
      printf '%s\n' "$RECEIPTS/check-design-malformed-payload.json" > "$entry/ref"
      ;;
    noise_then_handoff)
      entry=$(orca_entry orchestration/check entries/1)
      printf '%s\n' '{"ok":true,"result":{"messages":[{"id":"noise","payload":{"body":"not a handoff"}}]}}' > "$entry/stdout"
      entry=$(orca_entry orchestration/check entries/2)
      printf '%s\n' "$HOOKS/check-answer.sh" > "$entry/before"
      printf '%s\n' "$ORCA_SCENARIO/check-answer.json" > "$entry/ref"
      ;;
    wrong_report_then_timeout)
      entry=$(orca_entry orchestration/check entries/1)
      printf '{"ok":true,"result":{"messages":[{"id":"wrong","payload":{"reportPath":"%s"}}]}}\n' \
        "$WORK/wrong-handoff.md" > "$entry/stdout"
      entry=$(orca_entry orchestration/check entries/2)
      printf '%s\n' "$RECEIPTS/check-timed-out.json" > "$entry/ref"
      ;;
    handoff_with_noise)
      printf 'with-noise\n' > "$ORCA_SCENARIO/check-batch"
      entry=$(orca_entry orchestration/check entries/1)
      printf '%s\n' "$HOOKS/check-answer.sh" > "$entry/before"
      printf '%s\n' "$ORCA_SCENARIO/check-answer.json" > "$entry/ref"
      ;;
    missing_handoff)
      printf 'missing\n' > "$ORCA_SCENARIO/check-handoff"
      entry=$(orca_entry orchestration/check entries/1)
      printf '%s\n' "$HOOKS/check-answer.sh" > "$entry/before"
      printf '%s\n' "$ORCA_SCENARIO/check-answer.json" > "$entry/ref"
      ;;
    *)
      entry=$(orca_entry orchestration/check entries/1)
      printf '%s\n' "$HOOKS/check-answer.sh" > "$entry/before"
      printf '%s\n' "$ORCA_SCENARIO/check-answer.json" > "$entry/ref"
      ;;
  esac
}

build_orca_scenario() {
  printf '%s\n' "$PROMPT_LOG" > "$ORCA_SCENARIO/prompt-log-path"
  printf '%s\n' "$REPORT_LOG" > "$ORCA_SCENARIO/report-log-path"
  # The late-exit-code hook sources the platform library; the suite writes its
  # path into the scenario root so the quoted heredoc hook can still find it.
  printf '%s\n' "$ROOT/scripts/lib-platform.sh" > "$ORCA_SCENARIO/platform-lib"
  [ -z "${CASE_REPORT_PATH:-}" ] ||
    printf '%s\n' "$CASE_REPORT_PATH" > "$ORCA_SCENARIO/check-report-path"
  [ -z "${CASE_HANDOFF_SOURCE:-}" ] ||
    printf '%s\n' "$CASE_HANDOFF_SOURCE" > "$ORCA_SCENARIO/handoff-source"
  printf '%s\n' "${CASE_CHECK_SLEEP:-0}" > "$ORCA_SCENARIO/check-sleep"
  # The scheduled exit lands long after every check chain can answer: MSYS
  # spawns each hook process slowly, and a timer that beats the check turns
  # every waiting case into exit 7 before the receipt arrives (票 #297). Cases
  # that need the session to end early set CASE_CREATE_DELAY themselves.
  printf '%s\n' "${CASE_CREATE_DELAY:-30}" > "$ORCA_SCENARIO/create-delay"
  # run-create: one answer per run, success or a loud failure.
  entry=$(orca_entry orchestration/run-create default)
  if [ "${CASE_RUN_CREATE_FAIL:-0}" = 1 ]; then
    printf 'fake orca run-create failed\n' > "$entry/stderr"
    printf '70\n' > "$entry/exit"
  else
    printf '%s\n' '{"ok":true,"result":{"id":"run_test_design"}}' > "$entry/stdout"
  fi
  # worker-start: the Task file is recorded before answering.
  entry=$(orca_entry orchestration/worker-start default)
  printf '%s\n' "$HOOKS/capture-prompt.sh" > "$entry/before"
  if [ "${CASE_START_FAIL:-0}" = 1 ]; then
    printf 'orca orchestration worker-start failed\n' > "$entry/stderr"
    printf '70\n' > "$entry/exit"
  else
    printf '%s\n' '{"ok":true,"result":{"dispatchId":"ctx_test_design","taskId":"task_test_design","runId":"run_test_design","state":"ready","mode":"terminal","terminal":"term_glm"}}' > "$entry/stdout"
  fi
  build_check_scenario
  # terminal create: the exit code is scheduled after answering; the terminal
  # keeps running regardless.
  entry=$(orca_entry terminal/create default)
  if [ "${CASE_CREATE_FAIL:-0}" = 1 ]; then
    printf 'fake orca terminal create failed\n' > "$entry/stderr"
    printf '70\n' > "$entry/exit"
  elif [ "${CASE_CREATE_NO_HANDLE:-0}" = 1 ]; then
    printf '%s\n' "$HOOKS/late-exit-code.sh" > "$entry/after"
    printf '%s\n' '{"ok":true,"result":{"terminal":{"tabId":"tab_glm"}}}' > "$entry/stdout"
  else
    printf '%s\n' "$HOOKS/late-exit-code.sh" > "$entry/after"
    printf '%s\n' '{"ok":true,"result":{"terminal":{"handle":"term_glm","tabId":"tab_glm","worktreeId":"wt-test"}}}' > "$entry/stdout"
  fi
  # terminal wait: the session outlives every test; the wrapper cuts a timeout
  # wait short. A case that ends through the wait gets an immediate exit.
  entry=$(orca_entry terminal/wait default)
  printf '%s\n' "$HOOKS/wait-delay.sh" > "$entry/before"
  if [ "${CASE_WAIT_EXIT:-0}" = 1 ]; then
    # The wait child ends long after a check chain has answered, so the two
    # MSYS spawn races settle in one direction: the handoff wins while the
    # terminal is still "running" (票 #297). The exit-7 cases hold the check
    # back further still (CASE_CHECK_SLEEP above the wait delay).
    printf '3\n' > "$ORCA_SCENARIO/wait-delay"
    printf '%s\n' '{"ok":true,"result":{"exited":true}}' > "$entry/stdout"
  else
    printf '6\n' > "$ORCA_SCENARIO/wait-delay"
    printf '%s\n' '{"ok":false,"error":{"code":"timeout","message":"timeout"}}' > "$entry/stdout"
    printf '1\n' > "$entry/exit"
  fi
  # terminal close/switch: the two actions always answer ok; a failed close is
  # a case knob, because the worker-start failure path closes its terminal too.
  entry=$(orca_entry terminal/close default)
  if [ "${CASE_CLOSE_FAIL:-0}" = 1 ]; then
    printf 'fake orca terminal close failed\n' > "$entry/stderr"
    printf '70\n' > "$entry/exit"
  else
    printf '%s\n' '{"ok":true}' > "$entry/stdout"
  fi
  entry=$(orca_entry terminal/switch default)
  printf '%s\n' '{"ok":true}' > "$entry/stdout"
}

new_orca_case() {
  CASE_N=$((CASE_N + 1))
  CASE_ROOT=$WORK/orca/case-$CASE_N
  ORCA_SCENARIO=$CASE_ROOT/scenario
  ORCA_RUNTIME=$CASE_ROOT/run
  ORCA_CALLS=$ORCA_RUNTIME/calls.log
  # The captured prompt and the reported handoff path are the case's own files,
  # not suite-wide ones: a check answer held past its case's end (the wrapper
  # kills the backgrounded check, whose subshell wrapper is what dies -- the
  # fake and its in-flight hook keep running) wakes up late, and with shared
  # files it would parse the NEXT case's prompt and plant a handoff in that
  # case's run directory, which its session_ended then accepts without its own
  # chain ever delivering it (票 #297). A late write into the case's own
  # finished run directory is harmless.
  PROMPT_LOG=$CASE_ROOT/prompt.log
  REPORT_LOG=$CASE_ROOT/reported.log
  mkdir -p "$ORCA_SCENARIO" "$ORCA_RUNTIME"
  build_orca_scenario
}

# The unified call log, rendered for the assertions: one line per call, argv
# words space-joined. CHECK_LOG selects the check calls, which the old separate
# check-argument log carried.
render_orca_calls() {
  if [ -f "$ORCA_CALLS" ]; then
    tr "$US" ' ' < "$ORCA_CALLS" > "$ORCA_LOG"
    grep -E '^orchestration check ' "$ORCA_LOG" > "$CHECK_LOG" || true
  else
    : > "$ORCA_LOG"
    : > "$CHECK_LOG"
  fi
}

# Started only by the (fake) Orca terminal, never by the wrapper under test.
# Every launcher the design routes name is a stand-in here: the wrapper checks
# `command -v <launcher>` before it opens anything, so a real claude or
# claude-flash on the machine would otherwise decide whether these cases run
# (the CI runners install neither).
for launcher in claude claude-glm claude-flash; do
  cat > "$BIN/$launcher" <<FAKE
#!/usr/bin/env bash
echo "fake $launcher must only be started by Orca, never by the wrapper" >&2
exit 99
FAKE
  chmod +x "$BIN/$launcher"
done

# The shared guard `orca` on the tests' PATH: it refuses every call and logs
# any it gets, so a wrapper that stops going through ISS_ORCA fails here
# instead of quietly reaching the real Orca. The suite asserts the log stays
# empty at the end.
cp "$ROOT/scripts/testing/guard-orca.sh" "$BIN/orca"
chmod +x "$BIN/orca"
: > "$ORCA_GUARD_LOG"

# Stands in for stage-route.sh where the real table cannot produce the fault:
# --launch names a launcher that is not installed, or the read itself fails.
cat > "$FAKE_STAGE_ROUTE" <<'FAKE'
#!/usr/bin/env bash
set -u
if [ "${DESIGN_TEST_FAKE_ROUTE_EXIT:-0}" != 0 ]; then
  echo "fake stage-route: cannot read the design route" >&2
  exit "$DESIGN_TEST_FAKE_ROUTE_EXIT"
fi
case "$1" in
  --launch) printf '%s\n' "${DESIGN_TEST_FAKE_LAUNCHER:-claude}" --model opus --effort high ;;
  --print)
    case "$3" in
      profile) printf 'claude-glm\n' ;;
      model) printf 'glm-5.4\n' ;;
      effort) printf 'high\n' ;;
    esac
    ;;
esac
FAKE
chmod +x "$FAKE_STAGE_ROUTE"

run_design_session() {
  output=$1
  shift
  new_orca_case
  # DESIGN_TEST_SESSION_ROOT moves a case to a session root of its own: the
  # shared $WORK/runs carries un-handed fixtures from earlier cases, and only
  # a root of its own can show what one run's reminder behaviour is (票 #319).
  env DESIGN_SESSION_ROOT=${DESIGN_TEST_SESSION_ROOT:-$WORK/runs} \
      ISS_ORCA=$ORCA_BIN/orca \
      ISS_DESIGN_SESSION_POLL=0.01 \
      "PATH=${DESIGN_EXTRA_PATH:+$DESIGN_EXTRA_PATH:}$BIN:$PATH" \
      DESIGN_SESSION_STAGE_ROUTE=${DESIGN_SESSION_STAGE_ROUTE:-$ROOT/scripts/stage-route.sh} \
      FAKE_ORCA_FIXTURE_DIR=$ORCA_SCENARIO \
      FAKE_ORCA_RUN_DIR=$ORCA_RUNTIME \
      FAKE_ORCA_GUARD_LOG=$ORCA_GUARD_LOG \
      DESIGN_TEST_FAKE_ROUTE_EXIT=${DESIGN_TEST_FAKE_ROUTE_EXIT:-0} \
      DESIGN_TEST_FAKE_LAUNCHER=${DESIGN_TEST_FAKE_LAUNCHER:-claude} \
      ISS_DESIGN_CLOSE_DELAY=0 \
      ORCA_TERMINAL_HANDLE=term_orchestrator \
      ISS_DESIGN_KEEP_SESSION=${ISS_DESIGN_KEEP_SESSION:-} \
      bash "$SCRIPT" "$@" > "$output" 2> "$RUN_STDERR"
  RUN_EXIT=$?
  render_orca_calls
}

# --- the default route: a terminal running claude, adopted by worker-start ------

: > "$ORCA_LOG"
: > "$CHECK_LOG"
run_design_session "$RUN_STDOUT" feature 'Add export button' --timeout 5
expect_exit 0 'feature design session succeeds'
if same_report_path "$(cat "$RUN_STDOUT")" "$(cat "$REPORT_LOG")"; then
  record PASS 'successful run prints the handoff path'
else
  record FAIL 'successful run prints the handoff path' "stdout=$(cat "$RUN_STDOUT" 2>/dev/null) reported=$(cat "$REPORT_LOG" 2>/dev/null)"
fi
SEQUENCE=$(sync_orca_sequence)
WAITS=$(terminal_wait_count)
if [ "$SEQUENCE" = 'run-create create worker-start check switch close ' ] && [ "$WAITS" -eq 1 ]; then
  record PASS 'Orca is called once each, in order: run-create, create, worker-start, check, switch, close; wait runs exactly once, its position not pinned'
else
  record FAIL 'Orca is called once each, in order: run-create, create, worker-start, check, switch, close; wait runs exactly once, its position not pinned' \
    "sequence=[$SEQUENCE] waits=$WAITS"
fi
expect_call_arg '--objective' 'Run creation has an objective'
CALL_VALUE=$(call_value_after --objective)
if [ "$CALL_VALUE" = 'Design session handoff for implement-spec-split' ]; then
  record PASS 'Run creation names the repository'
else
  record FAIL 'Run creation names the repository' "objective=[$CALL_VALUE]"
fi
expect_call_arg '--json' 'Run creation emits JSON'
CALL_VALUE=$(call_value_after --worktree)
if [ "$CALL_VALUE" = "path:$(platform_native_path "$ROOT")" ]; then
  record PASS 'the terminal is opened in the repository checkout'
else
  record FAIL 'the terminal is opened in the repository checkout' "worktree=[$CALL_VALUE]"
fi
expect_call_arg '--title' 'the Design session terminal gets a title'
CALL_VALUE=$(call_value_after --title)
if [ "$CALL_VALUE" = 'Design session feature' ]; then
  record PASS 'the title names the kind'
else
  record FAIL 'the title names the kind' "title=[$CALL_VALUE]"
fi
expect_call_arg '--focus' 'the Design session tab is focused'
# The official claude profile skips permission prompts like every other
# profile (MAINTAINING entry 69), so the session never falls into auto mode.
expect_terminal_bash 'the terminal command is one bash invocation of launch.sh'
expect_launch_script 'claude --dangerously-skip-permissions --model opus --effort high; echo $? > ' \
  'launch.sh runs the default route: claude with --dangerously-skip-permissions, --model opus and --effort high'
expect_launch_exit_code 'launch.sh records the launcher exit code in the run directory'
expect_file_without 'claude --dangerously-skip-permissions' \
  'the terminal command is no longer the launcher line itself' "$ORCA_LOG"
expect_call_arg '--terminal' 'worker-start names the terminal'
expect_call_arg 'term_glm' 'worker-start adopts the handle terminal create returned'
expect_call_arg '--run' 'worker-start names its Run'
expect_call_arg 'run_test_design' 'worker-start targets the created Run id'
expect_call_arg '--spec-file' 'worker-start reads the Task from a file'
expect_file_has '/prompt.txt' 'the Task file is the run directory prompt' "$ORCA_LOG"
expect_call_arg '--timeout-ms' 'worker-start has a timeout'
if orca_called 'agent launch' || orca_called 'agent show' || orca_called 'terminal show'; then
  record FAIL 'agent launch and agent show are no longer called'
else
  record PASS 'agent launch and agent show are no longer called'
fi
# grill-with-docs carries disable-model-invocation and the Skill tool refuses
# it, so the prompt names the two skills it consists of instead, and has the
# session Read to-spec and to-tickets from their installed SKILL.md.
expect_file_without 'Skill 工具加载上游技能 mattpocock-skills:grill-with-docs' \
  'feature prompt no longer asks the Skill tool for grill-with-docs, which it refuses' "$PROMPT_LOG"
expect_file_without 'mattpocock-skills:grill-with-docs' \
  'feature prompt never names grill-with-docs as a skill to load' "$PROMPT_LOG"
expect_file_has 'Skill 工具依次加载 mattpocock-skills:grilling、mattpocock-skills:domain-modeling' \
  'feature prompt names grilling and domain-modeling for the Skill tool' "$PROMPT_LOG"
expect_file_has 'disable-model-invocation' \
  'feature prompt says why grill-with-docs itself is not loaded' "$PROMPT_LOG"
expect_file_has 'Add export button' 'feature prompt carries the user topic' "$PROMPT_LOG"
expect_file_has 'to-spec' 'prompt continues to to-spec' "$PROMPT_LOG"
expect_file_has 'to-tickets' 'prompt continues to to-tickets' "$PROMPT_LOG"
expect_file_has "Read 它们的正文照做——to-spec：$TO_SPEC_FILE" \
  'handoff item 1 has the session Read the installed to-spec SKILL.md' "$PROMPT_LOG"
expect_file_has "to-tickets：$TO_TICKETS_FILE" \
  'handoff item 1 has the session Read the installed to-tickets SKILL.md' "$PROMPT_LOG"
expect_file_has 'Skill 工具加载会被拒，也不要让用户手敲' \
  'handoff item 1 says to-spec and to-tickets neither load by Skill tool nor by a typed slash command' "$PROMPT_LOG"
expect_file_has '确认拆分' 'to-tickets still asks for confirmation' "$PROMPT_LOG"
expect_file_has '另开 Design session' 'prompt handles oversized context' "$PROMPT_LOG"
expect_file_has 'commit 并 push' 'prompt commits and pushes document changes' "$PROMPT_LOG"
expect_file_has 'handoff.md' 'prompt names the handoff file' "$PROMPT_LOG"
expect_file_has '30 行' 'prompt limits handoff length' "$PROMPT_LOG"
expect_file_has 'worker_done' 'prompt reports the handoff as worker_done' "$PROMPT_LOG"
expect_file_has '--task-id' 'worker_done carries the Task id' "$PROMPT_LOG"
expect_file_has '--report-path' 'worker_done carries the report path' "$PROMPT_LOG"
expect_file_has '--outcome succeeded（没完成就 failed）' \
  'worker_done tells the session to report failure truthfully' "$PROMPT_LOG"
expect_file_has 'brief-mock.md' 'feature prompt includes the mock brief' "$PROMPT_LOG"
expect_file_has '交给 codex-worker.sh 出页面并自检' \
  'on the claude profile mock pages still go to a worker' "$PROMPT_LOG"
expect_file_without 'send --subject' 'prompt no longer reports with the old send command' "$PROMPT_LOG"
# The first line is the whole point: it must lead with the two skills the
# Skill tool can load, and never with a slash command the CLI would not expand.
PROMPT_FIRST_LINE=$(head -n 1 "$PROMPT_LOG")
case "$PROMPT_FIRST_LINE" in
  '请先用 Skill 工具依次加载 mattpocock-skills:grilling、mattpocock-skills:domain-modeling（'*'，再把下面的话题和交接约定当作它们的输入；不要让用户手敲斜杠命令。')
    record PASS 'feature prompt leads with the two skills the Skill tool can load' ;;
  *)
    record FAIL 'feature prompt leads with the two skills the Skill tool can load' \
      "first line=[$PROMPT_FIRST_LINE]" ;;
esac
case "$PROMPT_FIRST_LINE" in
  /*)
    record FAIL 'prompt no longer leads with a slash command the CLI would not expand' \
      "first line=[$PROMPT_FIRST_LINE]" ;;
  *)
    record PASS 'prompt no longer leads with a slash command the CLI would not expand' ;;
esac
expect_file_has '--run' 'handoff wait targets the created Run' "$CHECK_LOG"
expect_file_has 'run_test_design' 'handoff wait names the created Run id' "$CHECK_LOG"
expect_file_has '--wait' 'handoff wait uses Orca wait' "$CHECK_LOG"
expect_file_has '--timeout-ms' 'handoff wait has a timeout' "$CHECK_LOG"
# --timeout 5 (the raised bound leaves the slowest startup clear of the
# deadline, 票 #297) reaches the check as milliseconds.
expect_file_has '5000' 'timeout is converted to milliseconds' "$CHECK_LOG"
expect_file_without '--peek' 'the coordinator takes rather than peeks' "$CHECK_LOG"
expect_file_has 'design-session: 本次讨论路由：讨论（design）：claude / opus / high' \
  'the design route is reported on stderr' "$RUN_STDERR"
expect_file_has '由 opus 经 claude 执行' 'the route line says which model runs the session' "$RUN_STDERR"
expect_file_without '全局判断模型开关' 'the old judgment-model line is gone' "$RUN_STDERR"

RUN_DIR_FOUND=
for directory in "$WORK"/runs/implement-spec-split-*-feature; do
  if [ -d "$directory" ]; then
    RUN_DIR_FOUND=$directory
    break
  fi
done
if [ -n "$RUN_DIR_FOUND" ]; then
  record PASS 'feature run creates a stamped run directory'
  expect_file_has "$RUN_DIR_FOUND" 'feature prompt carries the run directory' "$PROMPT_LOG"
  printf 'Add export button' > "$WORK/expected-feature-topic.md"
  expect_same_file "$WORK/expected-feature-topic.md" \
    'feature run persists the inline topic verbatim' \
    "$RUN_DIR_FOUND/topic.md"
  for file in run-create.json launch.json worker-start.json prompt.txt; do
    if [ -s "$RUN_DIR_FOUND/$file" ]; then
      record PASS "run directory keeps $file"
    else
      record FAIL "run directory keeps $file"
    fi
  done
  expect_same_file "$RUN_DIR_FOUND/prompt.txt" 'the Task file is the prompt itself' "$PROMPT_LOG"
else
  record FAIL 'feature run creates a stamped run directory' 'no matching directory'
fi

# --- --attach ------------------------------------------------------------------

make_attach_run() { # dir [handle]
  attach_dir=$1
  mkdir -p "$attach_dir"
  printf '%s\n' '{"ok":true,"result":{"id":"run_test_design"}}' \
    > "$attach_dir/run-create.json"
  printf '%s\n' "{\"ok\":true,\"result\":{\"terminal\":{\"handle\":\"${2:-term_glm}\",\"tabId\":\"tab_glm\",\"worktreeId\":\"wt-test\"}}}" \
    > "$attach_dir/launch.json"
}

ATTACH_RUN=$WORK/attach-run
make_attach_run "$ATTACH_RUN"
printf 'Previous attach topic' > "$ATTACH_RUN/topic.md"
printf 'Previous attach topic' > "$WORK/expected-attach-topic.md"
: > "$ORCA_LOG"
: > "$CHECK_LOG"
CASE_REPORT_PATH=$ATTACH_RUN/handoff.md
run_design_session "$WORK/attach.out" --attach "$ATTACH_RUN" --timeout 5
expect_exit 0 'attach succeeds when check receives the handoff'
if same_report_path "$(cat "$WORK/attach.out")" "$ATTACH_RUN/handoff.md"; then
  record PASS 'attach prints the received handoff path'
else
  record FAIL 'attach prints the received handoff path' "stdout=$(cat "$WORK/attach.out")"
fi
SEQUENCE=$(sync_orca_sequence)
WAITS=$(terminal_wait_count)
if [ "$SEQUENCE" = 'check switch close ' ] && [ "$WAITS" -eq 1 ]; then
  record PASS 'attach waits on the saved terminal once, checks once, switches and closes'
else
  record FAIL 'attach waits on the saved terminal once, checks once, switches and closes' \
    "sequence=[$SEQUENCE] waits=$WAITS"
fi
expect_call_arg 'term_glm' 'attach waits on and closes the saved terminal handle'
expect_file_has 'run_test_design' 'attach waits on the saved Run id' "$CHECK_LOG"
expect_same_file "$WORK/expected-attach-topic.md" 'attach does not rewrite topic.md' \
  "$ATTACH_RUN/topic.md"
expect_file_without '本次讨论路由' 'attach reads no route' "$RUN_STDERR"
# --attach never builds the prompt, so it never needs the upstream SKILL.md
# paths; a later edit that reads one there must not die of set -u.
expect_file_without 'unbound variable' 'attach mode never meets an unbound variable' "$RUN_STDERR"
unset CASE_REPORT_PATH

ATTACH_EXISTING_RUN=$WORK/attach-existing-run
make_attach_run "$ATTACH_EXISTING_RUN"
printf '%s\n' 'Spec #15, tickets #18.' > "$ATTACH_EXISTING_RUN/handoff.md"
: > "$ORCA_LOG"
: > "$CHECK_LOG"
run_design_session "$WORK/attach-existing.out" --attach "$ATTACH_EXISTING_RUN" --timeout 1
expect_exit 0 'attach accepts an already delivered handoff file'
if [ "$(cat "$WORK/attach-existing.out")" = "$ATTACH_EXISTING_RUN/handoff.md" ]; then
  record PASS 'existing handoff attach prints its path'
else
  record FAIL 'existing handoff attach prints its path' "stdout=$(cat "$WORK/attach-existing.out")"
fi
expect_check_answers 0 'existing handoff attach avoids consuming another message'
expect_orca_called 'terminal close' 'existing handoff attach closes the session'

# A session started before routes has an agent launch receipt (result.outcome);
# --attach still finds its terminal handle in it.
ATTACH_LEGACY_RUN=$WORK/attach-legacy-run
mkdir -p "$ATTACH_LEGACY_RUN"
printf '%s\n' '{"ok":true,"result":{"id":"run_test_design"}}' \
  > "$ATTACH_LEGACY_RUN/run-create.json"
printf '%s\n' \
  '{"ok":true,"result":{"outcome":{"kind":"structured","sessionId":"orca_session_id:test-design","handle":"term_legacy"},"worktreeId":"wt-test"}}' \
  > "$ATTACH_LEGACY_RUN/launch.json"
: > "$ORCA_LOG"
: > "$CHECK_LOG"
CASE_REPORT_PATH=$ATTACH_LEGACY_RUN/handoff.md
run_design_session "$WORK/attach-legacy.out" --attach "$ATTACH_LEGACY_RUN" --timeout 5
expect_exit 0 'attaching to a session started before routes succeeds'
expect_call_arg 'term_legacy' 'attach finds the terminal handle in an agent launch receipt'
expect_orca_called 'terminal close' 'attach closes a pre-routes session too'
unset CASE_REPORT_PATH

ATTACH_MISSING_RUN=$WORK/attach-missing-run
make_attach_run "$ATTACH_MISSING_RUN"
rm -f "$ATTACH_MISSING_RUN/launch.json"
run_design_session "$WORK/attach-missing.out" --attach "$ATTACH_MISSING_RUN" --timeout 1
expect_exit 64 'attach with missing metadata returns exit code sixty-four'
expect_file_has 'missing launch.json' 'attach missing metadata names the file' "$RUN_STDERR"

ATTACH_MISSING_CREATE_RUN=$WORK/attach-missing-create-run
make_attach_run "$ATTACH_MISSING_CREATE_RUN"
rm -f "$ATTACH_MISSING_CREATE_RUN/run-create.json"
run_design_session "$WORK/attach-missing-create.out" --attach "$ATTACH_MISSING_CREATE_RUN" --timeout 1
expect_exit 64 'attach without run-create metadata returns exit code sixty-four'
expect_file_has 'missing run-create.json' 'attach missing Run metadata names the file' "$RUN_STDERR"

# A run marked failed had its start fail: --attach refuses it with exit 6 and
# not one Orca call. The check precedes the handoff short-circuit, so even a
# failed run carrying a handoff.md is not accepted.
ATTACH_FAILED_RUN=$WORK/attach-failed-run
make_attach_run "$ATTACH_FAILED_RUN"
: > "$ATTACH_FAILED_RUN/failed"
printf '%s\n' 'Spec #15, tickets #18.' > "$ATTACH_FAILED_RUN/handoff.md"
: > "$ORCA_LOG"
: > "$CHECK_LOG"
run_design_session "$WORK/attach-failed.out" --attach "$ATTACH_FAILED_RUN" --timeout 1
expect_exit 6 'attach to a failed run returns exit code six'
expect_file_has 'marked failed' 'attach to a failed run names the failure' "$RUN_STDERR"
expect_file_without 'Usage:' 'attach to a failed run prints no usage' "$RUN_STDERR"
if [ -s "$ORCA_LOG" ]; then
  record FAIL 'attach to a failed run makes no Orca call' "log=$(cat "$ORCA_LOG")"
else
  record PASS 'attach to a failed run makes no Orca call'
fi
if [ -s "$WORK/attach-failed.out" ]; then
  record FAIL 'attach to a failed run accepts no handoff' "stdout=$(cat "$WORK/attach-failed.out")"
else
  record PASS 'attach to a failed run accepts no handoff'
fi

# The failed check runs before the metadata checks: a failed directory without
# run-create.json answers the failed-run 6, not the missing-metadata 64.
ATTACH_FAILED_BARE_RUN=$WORK/attach-failed-bare-run
mkdir -p "$ATTACH_FAILED_BARE_RUN"
: > "$ATTACH_FAILED_BARE_RUN/failed"
run_design_session "$WORK/attach-failed-bare.out" --attach "$ATTACH_FAILED_BARE_RUN" --timeout 1
expect_exit 6 'the failed check precedes the metadata checks'
expect_file_has 'marked failed' 'the bare failed run names the failure' "$RUN_STDERR"

run_design_session "$WORK/attach-not-found.out" --attach "$WORK/attach-not-found" --timeout 1
expect_exit 64 'attach with a missing run directory returns exit code sixty-four'
expect_file_has 'run directory does not exist' 'attach missing run names the directory' "$RUN_STDERR"

ATTACH_TIMEOUT_RUN=$WORK/attach-timeout-run
make_attach_run "$ATTACH_TIMEOUT_RUN"
CASE_CHECK=timeout
run_design_session "$WORK/attach-timeout.out" --attach "$ATTACH_TIMEOUT_RUN" --timeout 1
expect_exit 5 'attach timeout returns exit code five'
if grep -Fq "design-session.sh --attach $ATTACH_TIMEOUT_RUN --timeout 1" "$RUN_STDERR"; then
  record PASS 'attach timeout prints the resume command'
else
  record FAIL 'attach timeout prints the resume command' "stderr=$(cat "$RUN_STDERR")"
fi
TIMEOUT_ATTACH_DIR=$(sed -n 's/^bash .*design-session\.sh --attach \(.*\) --timeout 1$/\1/p' "$RUN_STDERR")
if [ -n "$TIMEOUT_ATTACH_DIR" ] && [ -d "$TIMEOUT_ATTACH_DIR" ]; then
  record PASS 'timeout stderr includes a usable attach command'
else
  record FAIL 'timeout stderr includes a usable attach command' "stderr=$(cat "$RUN_STDERR")"
fi
unset CASE_CHECK

# --- topic files ----------------------------------------------------------------

cat > "$TOPIC_FILE" <<'TOPIC'
Topic with "quotes", `backticks`, and $(pwd)
second line
TOPIC
: > "$ORCA_LOG"
: > "$PROMPT_LOG"
run_design_session "$WORK/topic-file.out" feature --topic-file "$TOPIC_FILE" \
  --timeout 5
expect_exit 0 'topic file design session succeeds'
expect_file_has 'Topic with "quotes", `backticks`, and $(pwd)' \
  'topic file preserves shell characters' "$PROMPT_LOG"
expect_file_has 'second line' 'topic file preserves newlines' "$PROMPT_LOG"
TOPIC_FILE_RUN_DIR=$(dirname "$(cat "$REPORT_LOG")")
expect_same_file "$TOPIC_FILE" 'topic file run preserves the topic verbatim' \
  "$TOPIC_FILE_RUN_DIR/topic.md"

# --- pending session reminder ---------------------------------------------------

# A recent un-handed session for this repository warns before a new launch.
RECENT_DATE=$(date +%Y%m%d)
RECENT_DISPLAY="${RECENT_DATE:0:4}-${RECENT_DATE:4:2}-${RECENT_DATE:6:2}"
PENDING_DIR=$WORK/runs/implement-spec-split-$RECENT_DATE-0901-feature
mkdir -p "$PENDING_DIR"
printf '%s\n' 'Old feature topic' > "$PENDING_DIR/topic.md"
run_design_session "$WORK/pending-reminder.out" feature 'Fresh feature' --timeout 5
expect_exit 0 'pending session reminder still launches successfully'
if same_report_path "$(cat "$WORK/pending-reminder.out")" "$(cat "$REPORT_LOG")"; then
  record PASS 'pending session reminder run still prints the handoff path'
else
  record FAIL 'pending session reminder run still prints the handoff path' \
    "stdout=$(cat "$WORK/pending-reminder.out")"
fi
expect_file_has '提醒：本仓库还有 1 个 Design session 没交接：' \
  'pending session reminder header is printed' "$RUN_STDERR"
expect_file_has "- $RECENT_DISPLAY 09:01 feature Old feature topic" \
  'pending session reminder lists the session' "$RUN_STDERR"
expect_file_has "续等：design-session.sh --attach $PENDING_DIR" \
  'pending session reminder shows the attach command' "$RUN_STDERR"
# Mark this scratch session handled so later launches stay quiet.
printf '%s\n' 'Spec #15, tickets #18.' > "$PENDING_DIR/handoff.md"

# Old, already-handed and other-repository sessions do not warn.
OLD_DATE=$(date -v-8d +%Y%m%d 2>/dev/null || date -d '8 days ago' +%Y%m%d)
OLD_DIR=$WORK/runs/implement-spec-split-$OLD_DATE-0902-feature
mkdir -p "$OLD_DIR"
printf '%s\n' 'Ancient topic' > "$OLD_DIR/topic.md"
OTHER_REPO_DIR=$WORK/runs/spec-999-$RECENT_DATE-0903-map
mkdir -p "$OTHER_REPO_DIR"
printf '%s\n' 'Other repo topic' > "$OTHER_REPO_DIR/topic.md"
run_design_session "$WORK/no-reminder.out" feature 'Clean feature' --timeout 5
expect_exit 0 'quiet launch succeeds'
if grep -Fq '提醒：' "$RUN_STDERR"; then
  record FAIL 'old, handed-over and other-repo sessions do not remind' \
    "stderr=$(cat "$RUN_STDERR")"
else
  record PASS 'old, handed-over and other-repo sessions do not remind'
fi

# --- usage ----------------------------------------------------------------------

run_design_session "$WORK/missing-topic-file-value.out" feature --topic-file \
  --timeout 1
expect_exit 64 'missing topic-file value is a usage error'
expect_file_has '--topic-file needs a value' \
  'missing topic-file value names the option' "$RUN_STDERR"

: > "$EMPTY_TOPIC_FILE"
run_design_session "$WORK/empty-topic-file.out" feature \
  --topic-file "$EMPTY_TOPIC_FILE" --timeout 1
expect_exit 64 'empty topic file is a usage error'

bash "$SCRIPT" --help > "$WORK/help.out" 2> "$WORK/help.err"
RUN_EXIT=$?
expect_exit 0 'help succeeds without a kind and topic'
expect_file_has 'Usage: design-session.sh' 'help prints the usage' "$WORK/help.out"
expect_file_has '--topic-file <path>' 'help documents topic files' "$WORK/help.out"
expect_file_has '--attach <run-dir>' 'help documents attach mode' "$WORK/help.out"

new_orca_case
env DESIGN_SESSION_ROOT=$WORK/runs ISS_ORCA=$ORCA_BIN/orca \
  ISS_DESIGN_SESSION_POLL=0.01 \
  FAKE_ORCA_FIXTURE_DIR=$ORCA_SCENARIO FAKE_ORCA_RUN_DIR=$ORCA_RUNTIME \
  FAKE_ORCA_GUARD_LOG=$ORCA_GUARD_LOG \
  "PATH=$BIN:$PATH" \
  bash "$SCRIPT" feature x --timeout > "$WORK/missing-timeout-value.out" \
  2> "$RUN_STDERR" &
BOUNDED_PID=$!
BOUNDED_EXITED=0
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  if ! kill -0 "$BOUNDED_PID" 2>/dev/null; then
    BOUNDED_EXITED=1
    break
  fi
  sleep 0.05
done
if [ "$BOUNDED_EXITED" = 1 ]; then
  wait "$BOUNDED_PID"
  RUN_EXIT=$?
else
  kill "$BOUNDED_PID" 2>/dev/null || true
  wait "$BOUNDED_PID" 2>/dev/null || true
  RUN_EXIT=124
fi
render_orca_calls
expect_exit 64 'missing timeout value is a usage error'
expect_file_has '--timeout needs a value' \
  'missing timeout value names the option' "$RUN_STDERR"

# --- map ------------------------------------------------------------------------

: > "$ORCA_LOG"
: > "$PROMPT_LOG"
: > "$CHECK_LOG"
run_design_session "$WORK/map.out" map 'Refactor authentication module' --timeout 5
expect_exit 0 'map design session succeeds'
# wayfinder carries disable-model-invocation and has no stand-in the Skill tool
# accepts, so the prompt leads with a Read of its installed SKILL.md.
expect_file_without 'Skill 工具加载上游技能 mattpocock-skills:wayfinder' \
  'map prompt no longer asks the Skill tool for wayfinder, which it refuses' "$PROMPT_LOG"
MAP_FIRST_LINE=$(head -n 1 "$PROMPT_LOG")
case "$MAP_FIRST_LINE" in
  '请先 Read '*'/wayfinder/SKILL.md（上游技能 mattpocock-skills:wayfinder 的正文；'*'，按它推进下面这张地图，再把下面的话题和交接约定当作它的输入；不要让用户手敲斜杠命令。')
    record PASS 'map prompt leads with a Read of the installed wayfinder SKILL.md' ;;
  *)
    record FAIL 'map prompt leads with a Read of the installed wayfinder SKILL.md' \
      "first line=[$MAP_FIRST_LINE]" ;;
esac
case "$MAP_FIRST_LINE" in
  /*) record FAIL 'map prompt no longer leads with a slash command the CLI would not expand' \
         "first line=[$MAP_FIRST_LINE]" ;;
  *) record PASS 'map prompt no longer leads with a slash command the CLI would not expand' ;;
esac
expect_file_has "Read ${WAYFINDER_FILE}（" \
  'map prompt names the wayfinder SKILL.md the installer recorded' "$PROMPT_LOG"
expect_file_has 'mattpocock-skills:wayfinder' 'map prompt still names wayfinder' "$PROMPT_LOG"
expect_file_has "to-spec：$TO_SPEC_FILE" \
  'map handoff item 1 has the session Read the installed to-spec SKILL.md' "$PROMPT_LOG"
expect_file_has "to-tickets：$TO_TICKETS_FILE" \
  'map handoff item 1 has the session Read the installed to-tickets SKILL.md' "$PROMPT_LOG"
CALL_VALUE=$(call_value_after --title)
if [ "$CALL_VALUE" = 'Design session map' ]; then
  record PASS 'the map terminal title names the kind'
else
  record FAIL 'the map terminal title names the kind' "title=[$CALL_VALUE]"
fi
expect_file_has 'Refactor authentication module' 'map prompt carries the user topic' "$PROMPT_LOG"
expect_file_has '先到这' 'map prompt allows an early handoff' "$PROMPT_LOG"
expect_file_has '地图状态和下一步' 'early handoff describes map state' "$PROMPT_LOG"
expect_file_has '首行必须原样写「提前交接：先到这」' \
  'map prompt makes an early handoff open with the marker' "$PROMPT_LOG"
if grep -Fq 'mattpocock-skills:grill-with-docs' "$PROMPT_LOG"; then
  record FAIL 'map prompt does not use the feature skill'
else
  record PASS 'map prompt does not use the feature skill'
fi
if grep -Fq '提前交接' "$RUN_STDERR"; then
  record FAIL 'a complete map handoff is not reported as early' \
    "stderr=$(cat "$RUN_STDERR")"
else
  record PASS 'a complete map handoff is not reported as early'
fi

# An early map handoff (the user said 先到这) opens with a fixed marker line;
# the wrapper reports it on stderr so /grill-map can leave find-next alone.
EARLY_HANDOFF_FILE=$WORK/early-handoff.md
printf '%s\n' '提前交接：先到这' '地图状态：地图 #12 的前沿还剩 3 张决策票。' \
  '下一步：继续 /grill-map 12。' > "$EARLY_HANDOFF_FILE"
CASE_HANDOFF_SOURCE=$EARLY_HANDOFF_FILE
run_design_session "$WORK/map-early.out" map 'Early map' --timeout 5
expect_exit 0 'early map handoff succeeds'
if same_report_path "$(cat "$WORK/map-early.out")" "$(cat "$REPORT_LOG")"; then
  record PASS 'early map handoff still prints the handoff path'
else
  record FAIL 'early map handoff still prints the handoff path' \
    "stdout=$(cat "$WORK/map-early.out")"
fi
expect_file_has 'design-session: 提前交接：handoff.md 首行是「提前交接：先到这」' \
  'early map handoff is reported on stderr' "$RUN_STDERR"
unset CASE_HANDOFF_SOURCE

# A heading marker, a half-width colon or a closing period must not hide the
# marker: a missed early handoff would start find-next against the user's wish.
DECORATED_HANDOFF_FILE=$WORK/decorated-handoff.md
printf '%s\n' '### 提前交接:先到这。' '地图状态：刚画完 Destination。' \
  '下一步：继续讨论 Map frontier。' > "$DECORATED_HANDOFF_FILE"
CASE_HANDOFF_SOURCE=$DECORATED_HANDOFF_FILE
run_design_session "$WORK/map-decorated.out" map 'Decorated early map' --timeout 5
expect_exit 0 'decorated early map handoff succeeds'
expect_file_has 'design-session: 提前交接：' \
  'a decorated marker line still counts as an early handoff' "$RUN_STDERR"
unset CASE_HANDOFF_SOURCE

# Only the first line counts: a marker further down leaves the call to the
# Orchestrator, which then has to say it cannot tell.
SECOND_LINE_FILE=$WORK/second-line-handoff.md
printf '%s\n' '规格：#15' '提前交接：先到这' > "$SECOND_LINE_FILE"
CASE_HANDOFF_SOURCE=$SECOND_LINE_FILE
run_design_session "$WORK/map-second-line.out" map 'Second line map' --timeout 5
expect_exit 0 'a handoff with the marker on its second line succeeds'
if grep -Fq '提前交接' "$RUN_STDERR"; then
  record FAIL 'the marker counts only on the first line' \
    "stderr=$(cat "$RUN_STDERR")"
else
  record PASS 'the marker counts only on the first line'
fi
unset CASE_HANDOFF_SOURCE

# --attach reads a handoff that was already delivered; it reports the same.
ATTACH_EARLY_RUN=$WORK/attach-early-run
make_attach_run "$ATTACH_EARLY_RUN"
cp "$EARLY_HANDOFF_FILE" "$ATTACH_EARLY_RUN/handoff.md"
run_design_session "$WORK/attach-early.out" --attach "$ATTACH_EARLY_RUN" --timeout 1
expect_exit 0 'attaching to an early handoff succeeds'
expect_file_has 'design-session: 提前交接：' \
  'attaching reports the early handoff too' "$RUN_STDERR"
expect_check_answers 0 'attaching to an early handoff consumes no message'

# --- the wait -------------------------------------------------------------------

: > "$ORCA_LOG"
: > "$CHECK_LOG"
CASE_CHECK=noise_then_handoff
run_design_session "$WORK/unrelated-message.out" feature 'Noisy feature' --timeout 5
expect_exit 8 'mail that is no worker_done exits 8'
expect_file_has '{"id":"noise","payload":{"body":"not a handoff"}}' \
  'each taken message is printed on stdout as one line of JSON' "$WORK/unrelated-message.out"
expect_file_has '续等' 'stderr tells the caller to attach again after handling the mail' "$RUN_STDERR"
if orca_called 'terminal close'; then
  record FAIL 'exit 8 keeps the Design session terminal open' "log=$(cat "$ORCA_LOG")"
else
  record PASS 'exit 8 keeps the Design session terminal open'
fi
expect_check_answers 1 'exit 8 does not start a second check'
UNRELATED_RUN_DIR=$(sed -n 's/^运行目录：//p' "$PROMPT_LOG" | head -1)
expect_file_has '"noise"' 'the taken batch is kept in check.json' "$UNRELATED_RUN_DIR/check.json"
unset CASE_CHECK

# A string payload that will not parse names no report path: the decoder reports
# the malformed payload the way the caller's old normalization did, so the
# message is mail to print as Orca gave it, with exit 8.
: > "$ORCA_LOG"
: > "$CHECK_LOG"
CASE_CHECK=malformed
run_design_session "$WORK/malformed-payload.out" feature 'Bad payload' --timeout 5
expect_exit 8 'a message whose string payload will not parse exits 8'
MALFORMED_ID=$(sed -n 's/.*"id": "\([^"]*\)".*/\1/p' "$RECEIPTS/check-design-malformed-payload.json" | head -1)
expect_file_has "{\"id\":\"$MALFORMED_ID\",\"payload\":\"not json\"}" \
  'that message is printed as Orca gave it' "$WORK/malformed-payload.out"
unset CASE_CHECK

# A batch that carries the handoff but also other mail: the handoff is already
# on disk, yet the mail must not hide behind it, so the wait still exits 8.
: > "$ORCA_LOG"
: > "$CHECK_LOG"
CASE_CHECK=handoff_with_noise
run_design_session "$WORK/handoff-with-noise.out" feature 'Noisy handoff' --timeout 5
expect_exit 8 'a batch with the handoff and other mail still exits 8'
expect_file_has '{"id":"noise","payload":{"body":"not a handoff"}}' \
  'only the mail that is no worker_done is printed' "$WORK/handoff-with-noise.out"
if grep -Fq '"reportPath"' "$WORK/handoff-with-noise.out"; then
  record FAIL 'the handoff message itself is not printed on stdout'
else
  record PASS 'the handoff message itself is not printed on stdout'
fi
HANDOFF_WITH_NOISE_RUN_DIR=$(sed -n 's/^运行目录：//p' "$PROMPT_LOG" | head -1)
if [ -f "$HANDOFF_WITH_NOISE_RUN_DIR/handoff.md" ]; then
  record PASS 'the handoff is on disk in the run directory'
else
  record FAIL 'the handoff is on disk in the run directory' "dir=$HANDOFF_WITH_NOISE_RUN_DIR"
fi
if orca_called 'terminal close'; then
  record FAIL 'a batch with the handoff and other mail keeps the terminal open' \
    "log=$(cat "$ORCA_LOG")"
else
  record PASS 'a batch with the handoff and other mail keeps the terminal open'
fi
expect_check_answers 1 'a batch with the handoff and other mail does not start a second check'
unset CASE_CHECK
: > "$ORCA_LOG"
: > "$CHECK_LOG"
run_design_session "$WORK/handoff-with-noise-attach.out" --attach "$HANDOFF_WITH_NOISE_RUN_DIR" --timeout 5
expect_exit 0 'attaching after exit 8 accepts the handoff already on disk'
if [ "$(cat "$WORK/handoff-with-noise-attach.out")" = "$HANDOFF_WITH_NOISE_RUN_DIR/handoff.md" ]; then
  record PASS 'that attach prints the handoff path'
else
  record FAIL 'that attach prints the handoff path' "stdout=$(cat "$WORK/handoff-with-noise-attach.out")"
fi
expect_check_answers 0 'that attach consumes no message'

CASE_CHECK=wrong_report_then_timeout
run_design_session "$WORK/wrong-report-timeout.out" feature 'Wrong report' --timeout 5
expect_exit 5 'wrong reportPath waits until timeout'
if grep -Fq '超时' "$RUN_STDERR"; then
  record PASS 'wrong reportPath timeout is reported as timeout'
else
  record FAIL 'wrong reportPath timeout is reported as timeout' "stderr=$(cat "$RUN_STDERR")"
fi
unset CASE_CHECK

CASE_CHECK=timeout
run_design_session "$WORK/timeout.out" feature 'Slow feature' --timeout 1
expect_exit 5 'wait timeout returns exit code five'
if grep -Fq '超时' "$RUN_STDERR"; then
  record PASS 'timeout message is reported'
else
  record FAIL 'timeout message is reported' "stderr=$(cat "$RUN_STDERR")"
fi
INITIAL_TIMEOUT_ATTACH_DIR=$(sed -n 's/^bash .*design-session\.sh --attach \(.*\) --timeout 1$/\1/p' "$RUN_STDERR")
if [ -n "$INITIAL_TIMEOUT_ATTACH_DIR" ] && [ -d "$INITIAL_TIMEOUT_ATTACH_DIR" ]; then
  record PASS 'initial timeout stderr includes a usable attach command'
else
  record FAIL 'initial timeout stderr includes a usable attach command' "stderr=$(cat "$RUN_STDERR")"
fi
unset CASE_CHECK

# The typed command's exit code is how an ended session is noticed: the create
# hook writes it after 0.3s, and the check is held back past that.
CASE_CHECK_SLEEP=2
CASE_CREATE_DELAY=0.3
: > "$ORCA_LOG"
run_design_session "$WORK/session-exit.out" feature 'Closed session' --timeout 10
expect_exit 7 'session exit returns exit code seven'
expect_file_has '启动命令已退出，退出码 0' 'the launcher exit code is reported' "$RUN_STDERR"
if grep -Fq 'Design session 已结束' "$RUN_STDERR"; then
  record PASS 'session exit message is reported'
else
  record FAIL 'session exit message is reported' "stderr=$(cat "$RUN_STDERR")"
fi
if orca_called 'agent show' || orca_called 'terminal show'; then
  record FAIL 'a session exit is not watched through agent show' "log=$(cat "$ORCA_LOG")"
else
  record PASS 'a session exit is not watched through agent show'
fi
unset CASE_CHECK_SLEEP CASE_CREATE_DELAY

# So is the one terminal wait, when the launcher leaves no exit code behind.
# The check is held back past the wait so that no handoff arrives first: the
# wait child ends at 3s, the check chain at 4s, and under MSYS spawn latency
# both stay a second clear of each other in the same order every run (票 #297).
CASE_WAIT_EXIT=1
CASE_CHECK_SLEEP=4
run_design_session "$WORK/terminal-exit.out" feature 'Exited terminal' --timeout 10
expect_exit 7 'a session whose terminal exits without a handoff returns exit code seven'
if grep -Fq 'Design session 已结束' "$RUN_STDERR"; then
  record PASS 'terminal exit message is reported'
else
  record FAIL 'terminal exit message is reported' "stderr=$(cat "$RUN_STDERR")"
fi
if grep -Fq '启动命令已退出' "$RUN_STDERR"; then
  record FAIL 'a terminal exit without an exit code file does not claim one'
else
  record PASS 'a terminal exit without an exit code file does not claim one'
fi
unset CASE_CHECK_SLEEP

# The handoff wins when the session closes right after sending it.
run_design_session "$WORK/closed-after-handoff.out" feature 'Closed after report' --timeout 10
expect_exit 0 'handoff wins when the session closes immediately after sending'
if same_report_path "$(cat "$WORK/closed-after-handoff.out")" "$(cat "$REPORT_LOG")"; then
  record PASS 'closed-after-handoff run still prints the report path'
else
  record FAIL 'closed-after-handoff run still prints the report path' \
    "stdout=$(cat "$WORK/closed-after-handoff.out")"
fi
unset CASE_WAIT_EXIT

# Keep the session alive across several polls: the monitor must not mistake
# anything for an exit while the launcher is still running.
CASE_CHECK_SLEEP=0.5
: > "$ORCA_LOG"
run_design_session "$WORK/terminal.out" feature 'Terminal session' --timeout 10
expect_exit 0 'design session succeeds while the launcher keeps running'
expect_orca_called 'terminal close' 'handoff closes the Design session terminal'
expect_file_has 'term_orchestrator' 'handoff switches back to the Orchestrator terminal' "$ORCA_LOG"
: > "$ORCA_LOG"
ISS_DESIGN_KEEP_SESSION=1
run_design_session "$WORK/terminal-keep.out" feature 'Keep session' --timeout 10
expect_exit 0 'design session with keep succeeds'
if orca_called 'terminal close'; then
  record FAIL 'ISS_DESIGN_KEEP_SESSION=1 leaves the Design session open' "log=$(cat "$ORCA_LOG")"
else
  record PASS 'ISS_DESIGN_KEEP_SESSION=1 leaves the Design session open'
fi
unset ISS_DESIGN_KEEP_SESSION
unset CASE_CHECK_SLEEP

# --- Orca failures --------------------------------------------------------------

CASE_RUN_CREATE_FAIL=1
: > "$ORCA_LOG"
run_design_session "$WORK/run-create-fail.out" feature x --timeout 1
expect_exit 6 'run-create failure returns exit code six'
if grep -Fq 'fake orca run-create failed' "$RUN_STDERR"; then
  record PASS 'run-create failure is surfaced'
else
  record FAIL 'run-create failure is surfaced' "stderr=$(cat "$RUN_STDERR")"
fi
if orca_called 'terminal create'; then
  record FAIL 'a failed run-create opens no terminal'
else
  record PASS 'a failed run-create opens no terminal'
fi
unset CASE_RUN_CREATE_FAIL

CASE_CREATE_FAIL=1
: > "$ORCA_LOG"
run_design_session "$WORK/create-fail.out" feature x --timeout 1
expect_exit 6 'terminal create failure returns exit code six'
if grep -Fq 'orca terminal create failed' "$RUN_STDERR"; then
  record PASS 'terminal create failure is surfaced'
else
  record FAIL 'terminal create failure is surfaced' "stderr=$(cat "$RUN_STDERR")"
fi
if orca_called 'orchestration worker-start'; then
  record FAIL 'a failed terminal create adopts nothing'
else
  record PASS 'a failed terminal create adopts nothing'
fi
unset CASE_CREATE_FAIL

CASE_CREATE_NO_HANDLE=1
: > "$ORCA_LOG"
run_design_session "$WORK/create-no-handle.out" feature x --timeout 1
expect_exit 6 'terminal create without a handle returns exit code six'
expect_file_has 'no terminal handle' 'the missing terminal handle is reported' "$RUN_STDERR"
if orca_called 'orchestration worker-start'; then
  record FAIL 'a terminal without a handle is not adopted'
else
  record PASS 'a terminal without a handle is not adopted'
fi
unset CASE_CREATE_NO_HANDLE

CASE_START_FAIL=1
# An isolated session root for this group: the shared $WORK/runs carries
# un-handed fixtures from earlier cases that would remind regardless, so only
# a root of its own can show one failed run's silence on the next launch.
DESIGN_TEST_SESSION_ROOT=$WORK/failed-start-runs
: > "$ORCA_LOG"
run_design_session "$WORK/start-fail.out" feature x --timeout 1
expect_exit 6 'worker-start failure returns exit code six'
if grep -Fq 'orca orchestration worker-start failed' "$RUN_STDERR"; then
  record PASS 'worker-start failure is surfaced'
else
  record FAIL 'worker-start failure is surfaced' "stderr=$(cat "$RUN_STDERR")"
fi
expect_file_has 'term_glm' 'a failed worker-start names the terminal it closed' "$RUN_STDERR"
expect_file_without 'close it by hand' 'a closed launcher is not left to the user' "$RUN_STDERR"
expect_orca_called 'terminal close' 'a failed worker-start closes the launcher terminal'
START_FAIL_RUN_DIR=$(dirname "$(call_value_after --spec-file)")
if [ -n "$START_FAIL_RUN_DIR" ] && [ -f "$START_FAIL_RUN_DIR/failed" ]; then
  record PASS 'a failed worker-start writes the failed marker'
else
  record FAIL 'a failed worker-start writes the failed marker' "dir=$START_FAIL_RUN_DIR"
fi
if [ -n "$START_FAIL_RUN_DIR" ] && [ -s "$START_FAIL_RUN_DIR/worker-start.err" ]; then
  record PASS 'a failed worker-start keeps worker-start.err'
else
  record FAIL 'a failed worker-start keeps worker-start.err' "dir=$START_FAIL_RUN_DIR"
fi
expect_file_has '{"ok":true}' 'a failed worker-start records the close output' \
  "$START_FAIL_RUN_DIR/close.out"

# The failed run does not remind on the next launch into the same root.
run_design_session "$WORK/start-fail-again.out" feature x --timeout 1
expect_exit 6 'the launch after a failed run still fails loudly'
expect_file_has 'orca orchestration worker-start failed' \
  'the launch after a failed run still surfaces its own failure' "$RUN_STDERR"
expect_file_without '提醒：' 'a failed run does not remind on the next launch' "$RUN_STDERR"
unset DESIGN_TEST_SESSION_ROOT

# ISS_DESIGN_KEEP_SESSION=1 keeps a session that handed off; a failed start is
# closed even with it set.
ISS_DESIGN_KEEP_SESSION=1
: > "$ORCA_LOG"
run_design_session "$WORK/start-fail-keep.out" feature x --timeout 1
expect_exit 6 'worker-start failure with keep returns exit code six'
if orca_called 'terminal close'; then
  record PASS 'ISS_DESIGN_KEEP_SESSION=1 does not keep a failed launcher open'
else
  record FAIL 'ISS_DESIGN_KEEP_SESSION=1 does not keep a failed launcher open' \
    "log=$(cat "$ORCA_LOG")"
fi
unset ISS_DESIGN_KEEP_SESSION
unset CASE_START_FAIL

# When even the close fails, the downgrade changes nothing else: the failed
# marker is still written, the manual close is asked for, and the exit is 6.
CASE_START_FAIL=1
CASE_CLOSE_FAIL=1
: > "$ORCA_LOG"
run_design_session "$WORK/start-fail-close-fail.out" feature x --timeout 1
expect_exit 6 'a failed close still exits six'
expect_orca_called 'terminal close' 'the failed close was attempted'
CLOSE_FAIL_RUN_DIR=$(dirname "$(call_value_after --spec-file)")
if [ -n "$CLOSE_FAIL_RUN_DIR" ] && [ -f "$CLOSE_FAIL_RUN_DIR/failed" ]; then
  record PASS 'a failed close still writes the failed marker'
else
  record FAIL 'a failed close still writes the failed marker' "dir=$CLOSE_FAIL_RUN_DIR"
fi
expect_file_has '请手动关闭' 'a failed close asks for a manual close' "$RUN_STDERR"
expect_file_has 'orca orchestration worker-start failed' \
  'a failed close still surfaces the worker-start failure' "$RUN_STDERR"
unset CASE_CLOSE_FAIL
unset CASE_START_FAIL

CASE_CHECK=fail
run_design_session "$WORK/check-fail.out" feature x --timeout 1
expect_exit 6 'check failure returns exit code six'
if grep -Fq 'fake orca check failed' "$RUN_STDERR"; then
  record PASS 'check failure is surfaced'
else
  record FAIL 'check failure is surfaced' "stderr=$(cat "$RUN_STDERR")"
fi
unset CASE_CHECK

CASE_CHECK=missing_handoff
run_design_session "$WORK/missing-handoff.out" feature x --timeout 1
expect_exit 6 'missing handoff returns exit code six'
if grep -Fq 'handoff report is missing' "$RUN_STDERR"; then
  record PASS 'missing handoff names the report'
else
  record FAIL 'missing handoff names the report' "stderr=$(cat "$RUN_STDERR")"
fi
unset CASE_CHECK

# --- the design route ------------------------------------------------------------

# Switched to claude-glm / glm-5.4 / high, the terminal runs that launcher with
# that model (in the GLM launchers' own [1m] form) and effort, and the session
# makes mock pages itself.
set_design_route claude-glm/glm-5.4/high
: > "$ORCA_LOG"
: > "$PROMPT_LOG"
run_design_session "$WORK/switch-on.out" map 'Switched map' --timeout 10
expect_exit 0 'a claude-glm design route opens a Design session'
expect_launch_script 'claude-glm --dangerously-skip-permissions --model glm-5.4\[1m\] --effort high; echo $? > ' \
  'launch.sh runs the switched launcher with --dangerously-skip-permissions, its model, quoted for bash, and effort'
expect_file_has 'design-session: 本次讨论路由：讨论（design）：claude-glm / glm-5.4 / high' \
  'the switched route is reported on stderr' "$RUN_STDERR"
expect_file_has '由 glm-5.4 经 claude-glm 执行' 'the route line names the switched model and launcher' "$RUN_STDERR"
expect_file_has 'mattpocock-skills:wayfinder' 'switched prompt names wayfinder' "$PROMPT_LOG"
expect_file_has 'mockit_submit' 'switched prompt still submits mocks' "$PROMPT_LOG"
expect_file_has '自己做候选页面和自检脚本' \
  'a non-claude profile has the session make mock pages itself' "$PROMPT_LOG"
expect_file_has '/mock/check.mjs' \
  'a non-claude prompt names its self-check script' "$PROMPT_LOG"
if grep -Fq 'codex-worker.sh' "$PROMPT_LOG"; then
  record FAIL 'a non-claude profile does not hand mock pages to a worker'
else
  record PASS 'a non-claude profile does not hand mock pages to a worker'
fi
expect_file_has 'term_orchestrator' 'a switched handoff switches back to the Orchestrator' "$ORCA_LOG"
SWITCHED_RUN_DIR=$(dirname "$(call_value_after --spec-file)")
if same_report_path "$(cat "$WORK/switch-on.out")" "$SWITCHED_RUN_DIR/handoff.md"; then
  record PASS 'a switched route prints the handoff path'
else
  record FAIL 'a switched route prints the handoff path' "stdout=$(cat "$WORK/switch-on.out")"
fi

# Any effort travels the same way.
set_design_route claude-flash/glm-5.4/medium
: > "$ORCA_LOG"
run_design_session "$WORK/switch-flash.out" feature 'Flash session' --timeout 5
expect_exit 0 'a claude-flash design route opens a Design session'
expect_launch_script 'claude-flash --dangerously-skip-permissions --model glm-5.4\[1m\] --effort medium; echo $? > ' \
  'the switched launcher, model and effort are all in launch.sh'
expect_file_has '本次讨论路由：讨论（design）：claude-flash / glm-5.4 / medium' \
  'the claude-flash route is reported on stderr' "$RUN_STDERR"
expect_file_has '自己做候选页面和自检脚本' \
  'claude-flash, like every non-claude profile, makes mock pages itself' "$PROMPT_LOG"

# Back on the default, so is the typed command, the flag kept.
set_design_route claude/opus/high
: > "$ORCA_LOG"
run_design_session "$WORK/switch-back.out" feature 'Back on opus' --timeout 5
expect_exit 0 'the default design route opens a Design session again'
expect_launch_script 'claude --dangerously-skip-permissions --model opus --effort high; echo $? > ' \
  'switching back restores claude with --dangerously-skip-permissions, --model opus and --effort high'
expect_file_has '交给 codex-worker.sh 出页面并自检' \
  'the claude profile hands mock pages to a worker again' "$PROMPT_LOG"

# Only the design stage is consulted: a switched review leaves the Design
# session on its own route.
"$ROOT/scripts/stage-route.sh" use review=claude-glm/glm-5.4/high >/dev/null 2>&1
: > "$ORCA_LOG"
run_design_session "$WORK/switch-review-only.out" feature 'Review only' --timeout 5
expect_exit 0 'a switched review alone launches a Design session'
expect_launch_script 'claude --dangerously-skip-permissions --model opus --effort high; echo $? > ' \
  'a switched review alone leaves the design route alone'
"$ROOT/scripts/stage-route.sh" use review=claude/opus/high >/dev/null 2>&1

# --- Windows (Git Bash): launch.sh and path: arguments use cygpath -m -----------
# The terminal command names launch.sh in the C:/ form a native program reads;
# the file itself stays at the MSYS path bash executes, and the repository path:
# is converted the same way.
DESIGN_EXTRA_PATH=$WIN_BIN
set_design_route claude/opus/high
: > "$ORCA_LOG"
: > "$WORK/cygpath-u.log"
# The exit-code wait loop below is bounded, so this case keeps its own create
# delay -- but late enough that the scheduled exit always loses the race to the
# check chain, whose Windows spawns are slow enough to need more than the
# monitor's first poll (run 49034134001: a 0.5s exit beat the first check on
# the real runner and every wait turned into exit 7). The default is raised
# precisely so the timer cannot outrun a slow check chain elsewhere
# (票 #297); like every deadline here it is a safety margin, so the product's
# --timeout gets the same slack.
CASE_CREATE_DELAY=12
run_design_session "$WORK/mingw.out" feature 'MINGW session' --timeout 30
expect_exit 0 'a MINGW design session opens'
CALL_VALUE=$(call_value_after --worktree)
case "$CALL_VALUE" in
  'path:C:'*) record PASS 'the terminal worktree is handed to Orca in the C:/ form' ;;
  *) record FAIL 'the terminal worktree is handed to Orca in the C:/ form' "worktree=[$CALL_VALUE]" ;;
esac
expect_file_without 'path:/' 'no path: argument stays in the MSYS form' "$ORCA_LOG"
MINGW_COMMAND=$(terminal_command)
case "$MINGW_COMMAND" in
  'bash "C:'*'/launch.sh"') record PASS 'the terminal command names launch.sh in the C:/ form' ;;
  *) record FAIL 'the terminal command names launch.sh in the C:/ form' "command=[$MINGW_COMMAND]" ;;
esac
MINGW_RUN_DIR=$(dirname "$(call_value_after --spec-file)")
expect_file_has 'claude --dangerously-skip-permissions --model opus --effort high; echo $? > ' \
  'launch.sh is written at the MSYS path bash runs, with the route line' "$MINGW_RUN_DIR/launch.sh"
expect_file_has "$MINGW_RUN_DIR/exit-code" \
  'launch.sh records the exit code at the MSYS path the wrapper reads' "$MINGW_RUN_DIR/launch.sh"
# The late-exit-code hook ran under the same PATH, so it turned the C:/ command
# path back through the platform library's cygpath -u; the fake's `-u` is a
# drive strip too, so the MSYS file landing here proves only that some strip
# ran. The `-u` call log below is what tells platform_msys_path apart from a
# hand-written `${rest#C:}`.
# The scheduled exit lands create-delay (12s) after terminal create; the handoff
# ends the product before that on every platform, so this window only has to
# reach from the product's exit across the remainder of the delay -- 30s of
# half-second steps, also enough for a slow MSYS chain (票 #297 的同型安全边界).
left=60
while [ "$left" -gt 0 ]; do
  [ -s "$MINGW_RUN_DIR/exit-code" ] && break
  sleep 0.5
  left=$((left - 1))
done
expect_file_has '0' 'the exit-code hook writes at the MSYS run directory' "$MINGW_RUN_DIR/exit-code"
if grep -Fqx -- "-u C:$MINGW_RUN_DIR" "$WORK/cygpath-u.log" 2>/dev/null; then
  record PASS 'the late-exit-code hook turns the path back through cygpath -u'
else
  record FAIL 'the late-exit-code hook turns the path back through cygpath -u' \
    "log=$(tr '\n' ' ' < "$WORK/cygpath-u.log" 2>/dev/null)"
fi
DESIGN_EXTRA_PATH=
unset CASE_CREATE_DELAY

# A route change reaches the next new session only: --attach keeps waiting for
# the session it was given and reads no route.
CASE_CHECK=timeout
run_design_session "$WORK/before-switch.out" feature 'Before switch' --timeout 1
expect_exit 5 'the session before a route change times out first'
BEFORE_SWITCH_DIR=$(sed -n 's/^bash .*design-session\.sh --attach \(.*\) --timeout 1$/\1/p' "$RUN_STDERR")
unset CASE_CHECK
if [ -n "$BEFORE_SWITCH_DIR" ] && [ -d "$BEFORE_SWITCH_DIR" ]; then
  rm -f "$BEFORE_SWITCH_DIR/exit-code"
  set_design_route claude-glm/glm-5.4/high
  : > "$ORCA_LOG"
  # The attach's check receipt must name the saved run's handoff: the prompt
  # log is this case's own file and an attach captures no prompt, so the path
  # is spelled out here (票 #297).
  CASE_REPORT_PATH=$BEFORE_SWITCH_DIR/handoff.md
  run_design_session "$WORK/after-switch-attach.out" --attach "$BEFORE_SWITCH_DIR" --timeout 5
  expect_exit 0 'attaching after a route change succeeds'
  unset CASE_REPORT_PATH
  SEQUENCE=$(sync_orca_sequence)
  WAITS=$(terminal_wait_count)
  if [ "$SEQUENCE" = 'check switch close ' ] && [ "$WAITS" -eq 1 ]; then
    record PASS 'attaching after a route change launches nothing on the new route'
  else
    record FAIL 'attaching after a route change launches nothing on the new route' "sequence=[$SEQUENCE] waits=$WAITS"
  fi
  expect_call_arg 'term_glm' 'attaching after a route change follows the session it was given'
  expect_file_without '本次讨论路由' 'attaching after a route change reports no route' "$RUN_STDERR"
else
  record FAIL 'the timed-out run before a route change is found' "stderr=$(cat "$RUN_STDERR")"
fi
set_design_route claude/opus/high

# The route's launcher is not installed: nothing opens, exit 6.
: > "$ORCA_LOG"
DESIGN_SESSION_STAGE_ROUTE=$FAKE_STAGE_ROUTE
DESIGN_TEST_FAKE_LAUNCHER=iss-missing-launcher
run_design_session "$WORK/switch-no-launcher.out" feature x --timeout 3
expect_exit 6 'a route whose launcher is not installed returns exit code six'
expect_file_has 'iss-missing-launcher' 'the missing launcher is named' "$RUN_STDERR"
expect_file_has 'claude-glm / glm-5.4 / high' 'the missing launcher is reported against its route' "$RUN_STDERR"
unset DESIGN_TEST_FAKE_LAUNCHER
if [ -s "$ORCA_LOG" ]; then
  record FAIL 'a missing launcher calls Orca not at all' "log=$(cat "$ORCA_LOG")"
else
  record PASS 'a missing launcher calls Orca not at all'
fi

# The route cannot be read: a usage error, and no session starts with an empty
# model.
DESIGN_TEST_FAKE_ROUTE_EXIT=66
run_design_session "$WORK/route-unreadable.out" feature x --timeout 3
expect_exit 64 'an unreadable design route is a usage error'
expect_file_has 'design route' 'the unreadable route is named' "$RUN_STDERR"
if [ -s "$ORCA_LOG" ]; then
  record FAIL 'an unreadable route calls Orca not at all' "log=$(cat "$ORCA_LOG")"
else
  record PASS 'an unreadable route calls Orca not at all'
fi
unset DESIGN_TEST_FAKE_ROUTE_EXIT DESIGN_SESSION_STAGE_ROUTE

# --- upstream skill files --------------------------------------------------------

# The SKILL.md paths in the prompt come from the first of three places that has
# the file: the installer's record, the plugin cache, a hand-installed skills/
# folder. Each case gets a CLAUDE_CONFIG_DIR of its own, so the fake install
# under the test HOME stays what the cases above resolved, and the wrapper
# proves it honours the variable as Claude Code does.
make_skill_file() { # <skill dir> <name> <body>
  mkdir -p "$1"
  printf -- '---\nname: %s\n---\n%s\n' "$2" "$3" > "$1/SKILL.md"
}

# A record that names an install without the skill: the cache is searched,
# whatever the marketplace and the category folder; another plugin's record
# with a same-named skill is not followed.
CACHE_DIR=$WORK/config-cache-only
make_skill_file "$CACHE_DIR/plugins/cache/mattpocock/mattpocock-skills/9.9.9/skills/productivity/wayfinder" \
  wayfinder 'cache 9.9.9'
make_skill_file "$CACHE_DIR/plugins/cache/mattpocock/mattpocock-skills/9.9.9/skills/engineering/to-spec" \
  to-spec 'cache 9.9.9'
make_skill_file "$CACHE_DIR/plugins/cache/mattpocock/mattpocock-skills/9.9.9/skills/engineering/to-tickets" \
  to-tickets 'cache 9.9.9'
make_skill_file "$WORK/other-plugin/skills/engineering/to-spec" to-spec 'another plugin'
mkdir -p "$CACHE_DIR/plugins"
printf '%s\n' '{"version":2,"plugins":{"mattpocock-skills@mattpocock":[{"installPath":"'"$WORK"'/nowhere"}],"other-plugin@marketplace":[{"installPath":"'"$WORK"'/other-plugin"}]}}' \
  > "$CACHE_DIR/plugins/installed_plugins.json"
: > "$ORCA_LOG"
: > "$PROMPT_LOG"
CLAUDE_CONFIG_DIR=$CACHE_DIR run_design_session "$WORK/skills-cache.out" map 'Cache only' --timeout 1
expect_exit 0 'a skill missing from the recorded install is found in the plugin cache'
expect_file_has "请先 Read $CACHE_DIR/plugins/cache/mattpocock/mattpocock-skills/9.9.9/skills/productivity/wayfinder/SKILL.md（" \
  'the cache path leads the map prompt, whatever the category folder' "$PROMPT_LOG"
expect_file_has "to-spec：$CACHE_DIR/plugins/cache/mattpocock/mattpocock-skills/9.9.9/skills/engineering/to-spec/SKILL.md" \
  'the cache path of to-spec is written into the prompt' "$PROMPT_LOG"
expect_file_without 'other-plugin' "another plugin's record is not followed" "$PROMPT_LOG"

# A record that cannot be parsed: the cache again.
UNREADABLE_DIR=$WORK/config-record-unreadable
make_skill_file "$UNREADABLE_DIR/plugins/cache/mattpocock/mattpocock-skills/2.0.0/skills/engineering/wayfinder" \
  wayfinder 'cache 2.0.0'
make_skill_file "$UNREADABLE_DIR/plugins/cache/mattpocock/mattpocock-skills/2.0.0/skills/engineering/to-spec" \
  to-spec 'cache 2.0.0'
make_skill_file "$UNREADABLE_DIR/plugins/cache/mattpocock/mattpocock-skills/2.0.0/skills/engineering/to-tickets" \
  to-tickets 'cache 2.0.0'
printf 'not json\n' > "$UNREADABLE_DIR/plugins/installed_plugins.json"
: > "$ORCA_LOG"
: > "$PROMPT_LOG"
CLAUDE_CONFIG_DIR=$UNREADABLE_DIR run_design_session "$WORK/skills-record-unreadable.out" feature 'Unreadable record' --timeout 1
expect_exit 0 'an unparseable installer record falls through to the plugin cache'
expect_file_has "to-tickets：$UNREADABLE_DIR/plugins/cache/mattpocock/mattpocock-skills/2.0.0/skills/engineering/to-tickets/SKILL.md" \
  'the cache path of to-tickets is written into the feature prompt' "$PROMPT_LOG"

# Nothing recorded and no cache: a hand-installed skills/ folder is the last
# place looked.
HAND_DIR=$WORK/config-hand-installed
make_skill_file "$HAND_DIR/skills/wayfinder" wayfinder 'hand installed'
make_skill_file "$HAND_DIR/skills/to-spec" to-spec 'hand installed'
make_skill_file "$HAND_DIR/skills/to-tickets" to-tickets 'hand installed'
: > "$ORCA_LOG"
: > "$PROMPT_LOG"
CLAUDE_CONFIG_DIR=$HAND_DIR run_design_session "$WORK/skills-hand.out" map 'Hand installed' --timeout 1
expect_exit 0 'a hand-installed skill folder is the last place looked'
expect_file_has "请先 Read $HAND_DIR/skills/wayfinder/SKILL.md（" \
  'the hand-installed wayfinder path leads the map prompt' "$PROMPT_LOG"
expect_file_has "to-spec：$HAND_DIR/skills/to-spec/SKILL.md" \
  'the hand-installed to-spec path is written into the prompt' "$PROMPT_LOG"

# Not installed at all: a usage error before Orca is called, naming the skill
# and the directory searched.
EMPTY_DIR=$WORK/config-empty
mkdir -p "$EMPTY_DIR"
: > "$ORCA_LOG"
CLAUDE_CONFIG_DIR=$EMPTY_DIR run_design_session "$WORK/skills-missing.out" feature x --timeout 1
expect_exit 64 'a missing upstream skill is a usage error'
expect_file_has 'to-spec skill is not installed' 'the missing skill is named' "$RUN_STDERR"
expect_file_has "under $EMPTY_DIR" 'the directory searched is named' "$RUN_STDERR"
if [ -s "$ORCA_LOG" ]; then
  record FAIL 'a missing upstream skill calls Orca not at all' "log=$(cat "$ORCA_LOG")"
else
  record PASS 'a missing upstream skill calls Orca not at all'
fi

# Only map starts from wayfinder: with to-spec and to-tickets alone, feature
# starts and map is a usage error naming wayfinder.
NO_WAYFINDER_DIR=$WORK/config-no-wayfinder
make_skill_file "$NO_WAYFINDER_DIR/skills/to-spec" to-spec 'hand installed'
make_skill_file "$NO_WAYFINDER_DIR/skills/to-tickets" to-tickets 'hand installed'
: > "$ORCA_LOG"
CLAUDE_CONFIG_DIR=$NO_WAYFINDER_DIR run_design_session "$WORK/skills-no-wayfinder-map.out" map x --timeout 1
expect_exit 64 'map without wayfinder installed is a usage error'
expect_file_has 'wayfinder skill is not installed' 'the missing wayfinder is named' "$RUN_STDERR"
if [ -s "$ORCA_LOG" ]; then
  record FAIL 'map without wayfinder calls Orca not at all' "log=$(cat "$ORCA_LOG")"
else
  record PASS 'map without wayfinder calls Orca not at all'
fi
: > "$ORCA_LOG"
: > "$PROMPT_LOG"
CLAUDE_CONFIG_DIR=$NO_WAYFINDER_DIR run_design_session "$WORK/skills-no-wayfinder-feature.out" feature 'No wayfinder' --timeout 1
expect_exit 0 'feature does not need wayfinder'
expect_file_has "to-spec：$NO_WAYFINDER_DIR/skills/to-spec/SKILL.md" \
  'the feature prompt reads to-spec from where it is' "$PROMPT_LOG"
expect_file_without 'wayfinder/SKILL.md' 'the feature prompt names no wayfinder file' "$PROMPT_LOG"

# --- the two thin skills and the docs --------------------------------------------

FEATURE_SKILL=$ROOT/grill-feature/SKILL.md
MAP_SKILL=$ROOT/grill-map/SKILL.md
expect_file_has 'name: grill-feature' 'feature skill has its name' "$FEATURE_SKILL"
expect_file_has '小功能' 'feature description mentions small features' "$FEATURE_SKILL"
expect_file_has 'grill 一下这个功能' 'feature description carries its trigger phrase' "$FEATURE_SKILL"
expect_file_has 'design-session.sh feature' 'feature skill calls the feature wrapper' "$FEATURE_SKILL"
expect_file_has 'Use the Write tool' 'feature skill writes topic files safely' "$FEATURE_SKILL"
expect_file_has '--topic-file' 'feature skill passes topic files' "$FEATURE_SKILL"
expect_file_has 'run_in_background: true' 'feature skill waits in the background' "$FEATURE_SKILL"
expect_file_has 'timeout: 3300000ms' 'feature skill keeps the 3000-second wait plus slack' "$FEATURE_SKILL"
expect_file_has '--timeout 3000' 'feature skill waits at the session idle cap' "$FEATURE_SKILL"
expect_file_has '--attach' 'feature skill can resume a timed-out wait' "$FEATURE_SKILL"
expect_file_has 'completion notification' 'feature skill waits for completion notification' "$FEATURE_SKILL"
expect_file_has 'handoff.md' 'feature skill returns through the handoff' "$FEATURE_SKILL"
expect_file_has '提醒：本仓库还有' \
  'feature skill relays pending session reminders' "$FEATURE_SKILL"
expect_file_has 'invoke the `find-next` skill' 'feature skill hands over to find-next' "$FEATURE_SKILL"
expect_file_has '推进模式' 'feature skill hands over in find-next advance mode' "$FEATURE_SKILL"
expect_file_has 'find-next-supervise' 'feature skill keeps the supervise lock rule' "$FEATURE_SKILL"
if grep -Fq 'Orchestrator todo items in this session' "$FEATURE_SKILL" ||
   grep -Fq 'launch-wave.sh --repo' "$FEATURE_SKILL"; then
  record FAIL 'feature skill no longer runs the handoff todos or launch-wave itself'
else
  record PASS 'feature skill no longer runs the handoff todos or launch-wave itself'
fi
expect_file_has 'name: grill-map' 'map skill has its name' "$MAP_SKILL"
expect_file_has '大模块' 'map description mentions large modules' "$MAP_SKILL"
expect_file_has 'wayfinder' 'map description carries wayfinder trigger' "$MAP_SKILL"
expect_file_has '先到这' 'map description carries its early-stop trigger' "$MAP_SKILL"
expect_file_has 'design-session.sh map' 'map skill calls the map wrapper' "$MAP_SKILL"
expect_file_has 'Use the Write tool' 'map skill writes topic files safely' "$MAP_SKILL"
expect_file_has '--topic-file' 'map skill passes topic files' "$MAP_SKILL"
expect_file_has 'run_in_background: true' 'map skill waits in the background' "$MAP_SKILL"
expect_file_has 'timeout: 3300000ms' 'map skill keeps the 3000-second wait plus slack' "$MAP_SKILL"
expect_file_has '--timeout 3000' 'map skill waits at the session idle cap' "$MAP_SKILL"
expect_file_has '--attach' 'map skill can resume a timed-out wait' "$MAP_SKILL"
expect_file_has 'completion notification' 'map skill waits for completion notification' "$MAP_SKILL"
expect_file_has 'handoff.md' 'map skill returns through the handoff' "$MAP_SKILL"
expect_file_has '提醒：本仓库还有' \
  'map skill relays pending session reminders' "$MAP_SKILL"
expect_file_has 'invoke the `find-next` skill' 'map skill hands over to find-next' "$MAP_SKILL"
expect_file_has '推进模式' 'map skill hands over in find-next advance mode' "$MAP_SKILL"
expect_file_has 'find-next-supervise' 'map skill keeps the supervise lock rule' "$MAP_SKILL"
if grep -Fq 'Orchestrator todo items in this session' "$MAP_SKILL" ||
   grep -Fq 'launch-wave.sh --repo' "$MAP_SKILL"; then
  record FAIL 'map skill no longer runs the handoff todos or launch-wave itself'
else
  record PASS 'map skill no longer runs the handoff todos or launch-wave itself'
fi
expect_file_has '提前交接' 'map skill recognises the reported early handoff' "$MAP_SKILL"
expect_file_has 'Do not hand off to find-next' \
  'map skill does not hand off after an early handoff' "$MAP_SKILL"
expect_file_has 'map state and next step' \
  'map skill relays map state and next step on an early handoff' "$MAP_SKILL"
expect_file_has 'you cannot tell' \
  'map skill treats an undecidable handoff as early' "$MAP_SKILL"

# Step 4 relays the design route line; step 7 routes through /grill-router.
for skill in "$FEATURE_SKILL" "$MAP_SKILL"; do
  label=$(basename "$(dirname "$skill")")
  expect_file_has '本次讨论路由：' "$label step 4 watches for the route line" "$skill"
  expect_file_has 'say so, once' "$label step 4 relays the route once" "$skill"
  if grep -Fq '全局判断模型开关' "$skill"; then
    record FAIL "$label no longer watches the judgment-model switch"
  else
    record PASS "$label no longer watches the judgment-model switch"
  fi
  if grep -Fq '官方订阅上的 Design session' "$skill"; then
    record FAIL "$label description no longer promises an official-subscription session"
  else
    record PASS "$label description no longer promises an official-subscription session"
  fi
  expect_file_has '/grill-router use design=claude-glm/glm-5.4/high' \
    "$label step 7 offers the /grill-router way on" "$skill"
  if grep -Fq '/judgment-model' "$skill" || grep -Fq 'judgment-model.sh' "$skill"; then
    record FAIL "$label no longer names the judgment-model switch"
  else
    record PASS "$label no longer names the judgment-model switch"
  fi
done

expect_file_has 'grill-feature' 'README documents the feature skill symlink' "$ROOT/README.md"
expect_file_has 'grill-map' 'README documents the map skill symlink' "$ROOT/README.md"
expect_file_has 'grill-feature' 'setup documents the feature skill symlink' "$ROOT/docs/setup.md"
expect_file_has 'grill-map' 'setup documents the map skill symlink' "$ROOT/docs/setup.md"
expect_file_has 'bash scripts/test-design-session.sh' 'MAINTAINING registers the new test' "$ROOT/MAINTAINING.md"
if grep -Fq 'bash scripts/test-judgment-model.sh' "$ROOT/MAINTAINING.md"; then
  record FAIL 'MAINTAINING no longer registers the deleted switch test'
else
  record PASS 'MAINTAINING no longer registers the deleted switch test'
fi
expect_file_has 'grill-feature / grill-map 收到 handoff 后自动接 find-next 推进模式' \
  'MAINTAINING records the find-next hand-over decision' "$ROOT/MAINTAINING.md"
expect_file_has 'scripts/stage-route.sh' 'README documents the Stage route table' "$ROOT/README.md"
expect_file_has 'opens a Design session' 'README uses the Design session term' "$ROOT/README.md"
if grep -RInE 'official-Opus session|Opus session' \
  "$ROOT/README.md" "$ROOT/grill-feature/SKILL.md" "$ROOT/grill-map/SKILL.md" \
  "$ROOT/scripts/design-session.sh"; then
  record FAIL 'Design session docs avoid the Opus session term'
else
  record PASS 'Design session docs avoid the Opus session term'
fi
# MAINTAINING's self-test entry describes the launch as it now happens.
MAINTAINING_DESIGN_LINE=$(grep -F -- '- **Design session**：' "$ROOT/MAINTAINING.md")
if [ -n "$MAINTAINING_DESIGN_LINE" ]; then
  record PASS 'MAINTAINING has a Design session self-test entry'
  expect_file_has 'worker-start' 'MAINTAINING self-test entry names the adoption' "$ROOT/MAINTAINING.md"
  if grep -Fq -- '--agent claude' <<< "$MAINTAINING_DESIGN_LINE"; then
    record FAIL 'MAINTAINING self-test entry no longer names --agent claude'
  else
    record PASS 'MAINTAINING self-test entry no longer names --agent claude'
  fi
  if grep -Fq 'ISS_JUDGMENT_MODEL_FILE' <<< "$MAINTAINING_DESIGN_LINE"; then
    record FAIL 'MAINTAINING self-test entry no longer names the old switch file'
  else
    record PASS 'MAINTAINING self-test entry no longer names the old switch file'
  fi
else
  record FAIL 'MAINTAINING has a Design session self-test entry'
fi
# The script leaves the Orca executable to the library and keeps none of its own.
if grep -Fq 'ISS_ORCA' "$ROOT/scripts/design-session.sh"; then
  record FAIL 'design-session.sh leaves ISS_ORCA to the library'
else
  record PASS 'design-session.sh leaves ISS_ORCA to the library'
fi
if grep -Eq '"\$ORCA"|\$\{ORCA\}|\$ORCA ' "$ROOT/scripts/design-session.sh"; then
  record FAIL 'design-session.sh keeps no Orca executable of its own'
else
  record PASS 'design-session.sh keeps no Orca executable of its own'
fi
if grep -Fq 'ISS_JUDGMENT_MODEL_FILE' "$ROOT/scripts/design-session.sh" ||
   grep -Fq 'ISS_GLM_LAUNCHER' "$ROOT/scripts/design-session.sh" ||
   grep -Fq 'judgment-model.sh' "$ROOT/scripts/design-session.sh"; then
  record FAIL 'design-session.sh no longer reads the old judgment-model switch'
else
  record PASS 'design-session.sh no longer reads the old judgment-model switch'
fi
# The upstream SKILL.md paths the prompt names (TO_SPEC_FILE, TO_TICKETS_FILE,
# WAYFINDER_FILE) are declared empty before the first launch block and resolved
# inside it, so set -u cannot meet one of them unset should a later edit read it
# outside launch (#88 brought them in; the prompt that names them is built
# under launch only).
LAUNCH_BLOCK_LINE=$(grep -n '^if \[ "\$MODE" = launch \]; then$' "$SCRIPT" | head -n 1 | cut -d: -f1)
UPSTREAM_DECLARED_BEFORE_LAUNCH=1
for upstream_name in TO_SPEC_FILE TO_TICKETS_FILE WAYFINDER_FILE; do
  UPSTREAM_DECLARED_LINE=$(grep -n "^${upstream_name}=\$" "$SCRIPT" | head -n 1 | cut -d: -f1)
  if [ -z "$UPSTREAM_DECLARED_LINE" ] || [ -z "$LAUNCH_BLOCK_LINE" ] ||
     [ "$UPSTREAM_DECLARED_LINE" -ge "$LAUNCH_BLOCK_LINE" ]; then
    UPSTREAM_DECLARED_BEFORE_LAUNCH=0
  fi
done
if [ "$UPSTREAM_DECLARED_BEFORE_LAUNCH" -eq 1 ]; then
  record PASS 'design-session.sh declares the upstream SKILL.md paths before the launch block'
else
  record FAIL 'design-session.sh declares the upstream SKILL.md paths before the launch block' \
    "TO_SPEC_FILE / TO_TICKETS_FILE / WAYFINDER_FILE not all declared empty before line ${LAUNCH_BLOCK_LINE:-?}"
fi

# Mail classification goes through the one decoder module (票 #248): the wait
# reads the decoder's normalized fields instead of walking the check payload's
# report path itself.
if grep -Fq 'lib-orca-receipt.js' "$ROOT/scripts/design-session.sh"; then
  record PASS 'design-session.sh classifies mail through the Orca receipt decoder'
else
  record FAIL 'design-session.sh classifies mail through the Orca receipt decoder'
fi

# The runtime guard this suite did not have before the migration: the `orca`
# on the tests' PATH is the shared refusing guard, and every Orca call must
# have gone through ISS_ORCA to the shared fake. Any guard line means a call
# reached PATH instead.
if [ -s "$ORCA_GUARD_LOG" ]; then
  record FAIL 'every Orca call goes through ISS_ORCA (the guard on PATH was never called)' \
    "guard calls=$(cat "$ORCA_GUARD_LOG")"
else
  record PASS 'every Orca call goes through ISS_ORCA (the guard on PATH was never called)'
fi

if [ "$FAILED" -gt 0 ]; then
  printf 'Artifacts: %s\n' "$WORK"
fi
printf 'Summary: %d passed, %d failed\n' "$PASSED" "$FAILED"
printf 'DESIGN_SESSION_COUNT=%d\n' "$PASSED"
[ "$FAILED" -eq 0 ] || printf 'DESIGN_SESSION_FAILED=%d\n' "$FAILED"
[ "$FAILED" -eq 0 ]

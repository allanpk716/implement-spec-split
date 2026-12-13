#!/usr/bin/env bash
# Isolated fake-dependency tests for find-next/scripts/launch-wave.sh.
# Orca is the shared fake (scripts/testing/fake-orca.sh) outside PATH, named by
# ISS_ORCA (the one Orca replacement variable, read by scripts/lib-orca.sh);
# the `orca` on the tests' PATH is the shared guard, which refuses every call.
# What the fake answers -- status, the worktree list/create/rm, agent launch,
# run-create, worker-start/worker-stop and terminal read/show -- is scenario
# data under a per-suite scenario root; the derived ids (ctx_<n>/term_<n> and
# the _r retry suffix), the spec-file copy, the claim mark and the worktree
# branch are before hooks and selector keys, not per-suite branches in the fake.
# Every call lands in the fake's one call log; the order and count assertions
# below read that unified log (the claim and max-workers fakes append to the
# same log) rather than a per-command sequence log. The Stage route table is
# the real scripts/stage-route.sh reading a table of this test's own
# (ISS_STAGE_ROUTE_FILE), so the user's real table is never read; where the
# real table cannot produce a fault, a fake stands in
# (LAUNCH_WAVE_STAGE_ROUTE).

set -u

# A flash orchestrator session exports FLASH_ORCHESTRATOR=1, which has
# launch-wave.sh record that a flash orchestrator launched the batch. Only the
# flash block below sets the variable; every other case runs as an ordinary
# session, whatever session started this test.
unset FLASH_ORCHESTRATOR

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
# The platform library answers whether this is Windows and how a path at
# Orca's native boundary is spelled (cygpath -m, C:/...). The assertions below
# use it so a path the script hands to Orca compares in the form Orca's own
# program reads (票 #112).
# shellcheck source=../../scripts/lib-platform.sh
. "$ROOT/scripts/lib-platform.sh"
SCRIPT=$ROOT/find-next/scripts/launch-wave.sh
WORK=$(mktemp -d "${TMPDIR:-/tmp}/launch-wave-test.XXXXXX")
# $WORK in the native form: on Windows the C:/... spelling a path takes when it
# crosses Orca's native boundary; elsewhere the same as $WORK.
NATIVE_WORK=$(platform_native_path "$WORK")
OLD_SCRIPT=$WORK/old-launch-wave.sh
BIN=$WORK/bin
ORCA_BIN=$WORK/orca-bin
REPO=$WORK/git-repo
ORIGIN=$WORK/test/repo.git  # path ends in the --repo slug the script checks
WT222=$WORK/spec-222
WT224=$WORK/'spec-224 with spaces'
MAIN_WORKTREE_PATH=$REPO
PLAN=$WORK/plan.json
PLAN_TEXT=$WORK/plan.txt
EMPTY_PLAN=$WORK/empty-plan.json
EMPTY_PLAN_TEXT=$WORK/empty-plan.txt
SHELVED_ONLY_PLAN=$WORK/shelved-only-plan.json
SHELVED_ONLY_PLAN_TEXT=$WORK/shelved-only-plan.txt
ONLY_INVISIBLE_PLAN=$WORK/only-invisible-plan.json
ONLY_INVISIBLE_PLAN_TEXT=$WORK/only-invisible-plan.txt
FLASH_ONLY_INVISIBLE_PLAN=$WORK/flash-only-invisible-plan.json
FLASH_ONLY_INVISIBLE_PLAN_TEXT=$WORK/flash-only-invisible-plan.txt
CYCLE_PLAN=$WORK/cycle-plan.json
CYCLE_PLAN_TEXT=$WORK/cycle-plan.txt
RESUME_ONLY_PLAN=$WORK/resume-only-plan.json
RESUME_ONLY_PLAN_TEXT=$WORK/resume-only-plan.txt
ORCA_LIST=$WORK/orca-list.json
ORCA_LIST_NO_MAIN=$WORK/orca-list-no-main.json
ORCA_LIST_LARGE=$WORK/orca-list-large.json
# The shared fake Orca (#255) writes one line per call, the full argv separated
# by the unit separator, to $FAKE_ORCA_RUN_DIR/calls.log. The claim and
# max-workers fakes append their own calls there too, so a cross-fake order
# (max-workers before run-create, reserve before dispatch, dispatch before
# release) is one order on one log. Every run gets a fresh run directory, which
# resets the call log and the selector queues together.
ORCA_RUN_N=0
ORCA_RUN=
ORCA_CALLS=
# CALLS_VIEW is the unified log with the separator shown as a space (every
# call, claim and max-workers included); ORCA_VIEW is the same lines filtered
# to the Orca command families, which is what the Orca-only assertions read.
CALLS_VIEW=$WORK/orca-calls.view
ORCA_VIEW=$WORK/orca-calls.orca
# The unit separator the shared fake writes between an argument and the next
# (the raw log's field separator, 0x1f). The exact-call assertions read the
# raw log through it so argument boundaries survive.
US=$'\x1f'
WAVE_OBJECTIVE='Spec sessions of the development wave for test/repo'
# The scenario root the fake answers from (addresses under it are built once
# below) and the data files a case rewrites, so a fresh run directory per case
# always answers with that case's data.
ORCA_SCENARIO=$WORK/orca-scenario
ORCA_DATA=$WORK/orca-data
ORCA_HOOKS=$WORK/orca-hooks
ORCA_GUARD_LOG=$WORK/orca-guard.log
CLAIM_LOG=$WORK/claim.log
MAX_LOG=$WORK/max-workers.log
PIPELINE_LOG=$WORK/pipeline.log
# The new Spec's child worktree: named by the fake's worktree-create hook and
# handed back to launch-wave, which dispatches #237 into it.
CREATED_237=$REPO/created/spec-237
WORKER_STATE_DIR=$WORK/worker-state
LAUNCH_STATE_DIR=$WORK/launch-state
LAUNCH_STATE_FILE=$LAUNCH_STATE_DIR/test__repo.json
LOCK_DIR=$REPO/.git/implement-spec-split/locks/launch-wave.lock
STAGE_ROUTE_FILE=$WORK/stage-route
FAKE_STAGE_ROUTE=$WORK/fake-stage-route.sh
CLAIM_MARK_DIR=$WORK/claim-marks
SPEC_COPY_DIR=$WORK/spec-copies
SCREEN_WORKING=$WORK/screen-working.json
SCREEN_SPINNER_ONLY=$WORK/screen-spinner-only.json
SCREEN_EXITED=$WORK/screen-exited.json
SHOW_EXITED=$WORK/show-exited.json
SCREEN_IDLE=$WORK/screen-idle.json
SCREEN_IDLE_SPARK=$WORK/screen-idle-spark.json
SCREEN_SUBMITTED=$WORK/screen-submitted.json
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

# A path-sensitive expected text names a path in this test's own spelling. On
# Windows a value that crossed Orca's native boundary carries the
# platform_native_path form (C:/...) instead. Every path this test compares
# ($REPO, CREATED_237, WT222, WT224, MAIN_WORKTREE_PATH) is under $WORK, so one
# substitution covers them. Off Windows NATIVE_WORK equals WORK and the text is
# used as written.
native_text() { # text
  printf '%s' "${1//"$WORK"/"$NATIVE_WORK"}"
}

# The --worktree value the dispatch carries, in the same form accept_native_form
# compares: the native spelling only on Windows, the path as written elsewhere
# (native_text on its own would quote a path under bash 3.2 even when the two
# spellings are equal).
worktree_key() { # <path>
  if [ "$NATIVE_WORK" != "$WORK" ]; then
    native_text "$1"
  else
    printf '%s' "$1"
  fi
}

# accept_native_form <file> <text> <check> [extra...]: run <check> against
# <file> with the text in the form this platform's Orca boundary takes -- the
# native spelling on Windows, the text as written elsewhere. Only that one form
# is accepted: a launch-wave that handed Orca an MSYS path must fail here, not
# pass on a fallback (票 #112). expect_arg_after uses it for the dispatch argv,
# which is the one place a path crosses to Orca in this suite's files (票 #297:
# expect_has must not -- the product's stdout, the claim log and the call log
# spell paths the way this shell does, because the fakes answer in the test's
# own spelling and launch-wave echoes it; blanket-converting every needle made
# every stdout assertion look for a C:/ form the product never prints).
accept_native_form() { # <file> <text> <check> [extra...]
  local file=$1 text=$2 check=$3
  shift 3
  if [ "$NATIVE_WORK" != "$WORK" ]; then
    text=$(native_text "$text")
  fi
  "$check" "$file" "$text" "$@"
}

# expect_plan_has <file> <text> <name>: expect_has for a needle that quotes a
# worktree path from the plan. The plan JSON is written by this fixture's own
# node call, and node is a native program: MSYS converts the fixture's
# POSIX-looking argv, so on Windows the plan -- and with it the product's
# stdout, which echoes the plan's worktree column -- spells the path the
# native way, not the way this shell does (run 49034134001: the four
# resume-manual assertions missed for exactly this). The needle gets the
# accept_native_form treatment; off Windows it is the text as written.
expect_plan_has() { # <file> <text> <name>
  local file=$1 text=$2 name=$3
  if [ "$NATIVE_WORK" != "$WORK" ]; then
    text=$(native_text "$text")
  fi
  expect_has "$text" "$name" "$file"
}

grep_has() { # <file> <text>
  local file=$1 text=$2
  grep -Fq -- "$text" "$file" 2>/dev/null
}

expect_has() {
  text=$1
  name=$2
  file=$3
  if grep_has "$file" "$text"; then
    record PASS "$name"
  else
    record FAIL "$name" "missing [$text]; $(tail -n 5 "$file" 2>/dev/null)"
  fi
}

expect_without() {
  text=$1
  name=$2
  file=$3
  if grep -Fq -- "$text" "$file" 2>/dev/null; then
    record FAIL "$name" "unexpected [$text]"
  else
    record PASS "$name"
  fi
}

expect_file() {
  file=$1
  name=$2
  if [ -e "$file" ]; then
    record PASS "$name"
  else
    record FAIL "$name" "missing [$file]"
  fi
}

expect_count() {
  pattern=$1
  expected=$2
  name=$3
  file=$4
  actual=$(grep -Fc -- "$pattern" "$file" 2>/dev/null || true)
  if [ "$actual" -eq "$expected" ]; then
    record PASS "$name"
  else
    record FAIL "$name" "count=$actual, expected=$expected"
  fi
}

# The raw unified log filtered to Orca calls, with the run's temporary dispatch
# directory (where the spec files live) folded to <dispatch>, since that
# directory's name changes from run to run. One line per call, argv fields
# still separated by the unit separator: the old one-word-per-line log with its
# bounds intact. Prints the normalized file's path.
orca_calls_normalized() {
  local normalized=$WORK/orca.normalized.calls
  awk -F "$US" '$1 ~ /^(status|agent|repo|worktree|terminal|orchestration)$/' "$ORCA_CALLS" 2>/dev/null |
    sed -E 's#[^[:cntrl:]]*/launch-wave-dispatch\.[^/]+/#<dispatch>/#g' > "$normalized"
  printf '%s' "$normalized"
}

# One raw call line: the argv joined by the unit separator.
call_line() { # <arg>...
  local line= separator= argument
  for argument in "$@"; do
    line=${line}${separator}${argument}
    separator=$US
  done
  printf '%s' "$line"
}

# <text> is the field right after <marker> in one raw call line: exactly one
# argument, so a path with spaces that got split would no longer match.
grep_arg_after() { # <file> <text> <marker>
  local file=$1 text=$2 marker=$3
  awk -F "$US" -v marker="$marker" -v value="$text" '
    { for (i = 1; i < NF; i++) if ($i == marker && $(i + 1) == value) { found = 1; exit } }
    END { exit(found ? 0 : 1) }
  ' "$file" 2>/dev/null
}

# The argument follows its marker inside one call line, as an exact whole
# field of the raw log (not a run of words in the space-joined view).
expect_arg_after() {
  marker=$1
  value=$2
  name=$3
  file=$4
  if accept_native_form "$(orca_calls_normalized)" "$value" grep_arg_after "$marker"; then
    record PASS "$name"
  else
    record FAIL "$name" "missing [$marker $value]"
  fi
}

# The whole Orca call log is exactly these calls, one per line with the raw
# argument boundaries: the old whole-log compare, restored from the raw log.
expect_calls() { # <expected-text> <name>
  expected=$1
  name=$2
  normalized=$(orca_calls_normalized)
  if [ "$(cat "$normalized" 2>/dev/null)" = "$expected" ]; then
    record PASS "$name"
  else
    record FAIL "$name" "$(diff <(printf '%s\n' "$expected") "$normalized" 2>/dev/null | tail -n 6 | tr '\n' ' ')"
  fi
}

# The first call line carrying <first> comes before the first carrying <second>
# in the unified log view. One order for Orca and the claim/max-workers fakes
# that append to the same log.
expect_before() { # <first> <second> <name> <file>
  first=$1
  second=$2
  name=$3
  file=$4
  first_line=$(grep -Fn -- "$first" "$file" 2>/dev/null | head -1 | cut -d: -f1)
  second_line=$(grep -Fn -- "$second" "$file" 2>/dev/null | head -1 | cut -d: -f1)
  if [ -n "$first_line" ] && [ -n "$second_line" ] &&
     [ "$first_line" -lt "$second_line" ]; then
    record PASS "$name"
  else
    record FAIL "$name" "lines=${first_line:-none},${second_line:-none}"
  fi
}

# Count of first dispatches (worker-start without --retry-of): the retry is a
# worker-start too, so a plain "orchestration worker-start" count would mix the
# two, exactly as the old ORCA_DISPATCH/ORCA_RETRY tags kept them apart.
expect_dispatch_count() { # <expected> <name>
  actual=$(grep -F 'orchestration worker-start' "$ORCA_VIEW" 2>/dev/null | grep -Fv -- '--retry-of' | wc -l | tr -d '[:space:]')
  if [ "${actual:-0}" -eq "$1" ]; then
    record PASS "$2"
  else
    record FAIL "$2" "count=$actual, expected=$1"
  fi
}

expect_retry_count() { # <expected> <name>
  actual=$(grep -F 'orchestration worker-start' "$ORCA_VIEW" 2>/dev/null | grep -Fc -- '--retry-of' || true)
  if [ "${actual:-0}" -eq "$1" ]; then
    record PASS "$2"
  else
    record FAIL "$2" "count=$actual, expected=$1"
  fi
}

mkdir -p "$BIN" "$ORCA_BIN" "$REPO" "$WORKER_STATE_DIR" "$LAUNCH_STATE_DIR" "$CLAIM_MARK_DIR" \
  "$SPEC_COPY_DIR" "$ORCA_DATA" "$ORCA_HOOKS" "$ORCA_SCENARIO/config" || exit 1
# The scenario knobs (replacing the old LAUNCH_ORCA_* variables): a screen /
# show file to answer with, whether a terminal read marks the claim, whether a
# worktree create makes a branch. Each case's helper sets them; an empty or
# absent file means the default answer.
: > "$ORCA_SCENARIO/config/screen"
: > "$ORCA_SCENARIO/config/retry-screen"
: > "$ORCA_SCENARIO/config/show"
printf '0\n' > "$ORCA_SCENARIO/config/marks-claim"
printf '0\n' > "$ORCA_SCENARIO/config/create-branch"
git show pre-flash-orchestrator:find-next/scripts/launch-wave.sh > "$OLD_SCRIPT"
chmod +x "$OLD_SCRIPT"
# The Stage route table of this test alone, empty: every stage on its default,
# so the 编排 route is claude-flash, Orca's openclaude slot.
: > "$STAGE_ROUTE_FILE"
cat > "$BIN/date" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = -u ] && [ "${2:-}" = +%Y-%m-%dT%H:%M:%SZ ]; then
  printf '%s\n' '2026-11-21T00:00:00Z'
else
  /bin/date "$@"
fi
EOF
chmod +x "$BIN/date"
mkdir -p "$WORK/test" && git init --quiet --bare --initial-branch=master "$ORIGIN"
git -C "$REPO" init --quiet --initial-branch=master
git -C "$REPO" config user.name 'Launch Wave Test'
git -C "$REPO" config user.email 'launch-wave-test@example.invalid'
git -C "$REPO" config commit.gpgsign false
printf '%s\n' 'launch wave fixture' > "$REPO/README.md"
git -C "$REPO" add README.md
git -C "$REPO" commit --quiet -m 'initial commit'
git -C "$REPO" remote add origin "$ORIGIN"
git -C "$REPO" push --quiet origin master
git -C "$REPO" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/master
git -C "$REPO" fetch --quiet origin
git -C "$REPO" worktree add --quiet "$WT222" -b spec-222
git -C "$REPO" worktree add --quiet "$WT224" -b spec-224
MAIN_WORKTREE_PATH=$(git -C "$REPO" worktree list --porcelain |
  sed -n 's/^worktree //p' | sed -n '1p')

# The plan pipeline-status would print: every command ends with --auto-land and
# names no implementation backend (that is the route table's business now).
node - "$WT222" "$WT224" > "$PLAN" <<'NODE'
const [visible, invisible] = process.argv.slice(2);
const command = (n) => `/implement-spec-split ${n} --auto-land --parallel 2`;
process.stdout.write(JSON.stringify({
  parallel_specs: 2,
  workers: 4,
  per_spec_parallel: 2,
  resume: [
    {spec: 222, title: 'Visible resume', branch: 'spec-222', worktree: visible, command: command(222)},
    {spec: 224, title: 'Invisible resume', branch: 'spec-224', worktree: invisible, command: command(224)},
    {spec: 238, title: 'Missing resume', branch: 'spec-238', worktree: null, command: command(238)},
  ],
  active: [],
  wave1: [
    {spec: 237, title: 'New spec', command: command(237), note: ''},
  ],
  later: [{index: 2, spec: 239, title: 'Later spec', note: '等 #237'}],
  cycles: [],
  standalone: [],
}, null, 2) + '\n');
NODE

cat > "$PLAN_TEXT" <<EOF
开发顺序（同时 2 份，共 4 个 worker）
先恢复：#222 #224 #238
第 1 波：
 1. #237 New spec → /implement-spec-split 237 --auto-land --parallel 2
之后：
 2. #239 Later spec（等 #237）
EOF

printf '%s\n' '{"parallel_specs":2,"workers":4,"per_spec_parallel":2,"resume":[],"active":[],"wave1":[],"later":[],"cycles":[],"standalone":[]}' \
  > "$EMPTY_PLAN"
printf '%s\n' '开发顺序：没有可以实现的规格' > "$EMPTY_PLAN_TEXT"

# #240 is a fixture for a Spec whose only open execution ticket is shelved;
# pipeline-status must omit it from every ordered entry before launch-wave sees it.
printf '%s\n' '{"parallel_specs":1,"workers":4,"per_spec_parallel":4,"resume":[],"active":[],"wave1":[{"spec":237,"title":"New spec","command":"/implement-spec-split 237 --auto-land --parallel 4","note":""}],"later":[],"cycles":[],"standalone":[]}' \
  > "$SHELVED_ONLY_PLAN"
cat > "$SHELVED_ONLY_PLAN_TEXT" <<'EOF'
开发顺序（同时 1 份，共 4 个 worker）
第 1 波：
 1. #237 New spec → /implement-spec-split 237 --auto-land --parallel 4
EOF

node - "$WT224" > "$ONLY_INVISIBLE_PLAN" <<'NODE'
const worktree = process.argv[2];
process.stdout.write(JSON.stringify({
  parallel_specs: 1,
  workers: 4,
  per_spec_parallel: 2,
  resume: [{
    spec: 224,
    title: 'Invisible resume',
    branch: 'spec-224',
    worktree,
    command: '/implement-spec-split 224 --auto-land --parallel 2',
  }],
  active: [],
  wave1: [],
  later: [],
  cycles: [],
  standalone: [],
}, null, 2) + '\n');
NODE
cat > "$ONLY_INVISIBLE_PLAN_TEXT" <<'EOF'
开发顺序（同时 1 份，共 4 个 worker）
先恢复：#224
EOF

cp "$ONLY_INVISIBLE_PLAN" "$FLASH_ONLY_INVISIBLE_PLAN"
cp "$ONLY_INVISIBLE_PLAN_TEXT" "$FLASH_ONLY_INVISIBLE_PLAN_TEXT"

printf '%s\n' '{"parallel_specs":2,"workers":4,"per_spec_parallel":2,"resume":[],"active":[],"wave1":[{"spec":237,"title":"New spec","command":"/implement-spec-split 237 --auto-land --parallel 2","note":""}],"later":[],"cycles":[222,237],"standalone":[]}' \
  > "$CYCLE_PLAN"
cat > "$CYCLE_PLAN_TEXT" <<'EOF'
开发顺序（同时 2 份，共 4 个 worker）
循环依赖：#222 #237，需要人工决定
EOF

printf '%s\n' '{"parallel_specs":1,"workers":4,"per_spec_parallel":4,"resume":[{"spec":222,"title":"Visible resume","branch":"spec-222","worktree":"'"$WT222"'","command":"/implement-spec-split 222 --auto-land --parallel 4"}],"active":[],"wave1":[],"later":[],"cycles":[],"standalone":[]}' \
  > "$RESUME_ONLY_PLAN"
cat > "$RESUME_ONLY_PLAN_TEXT" <<'EOF'
开发顺序（同时 1 份，共 4 个 worker）
先恢复：#222
第 1 波：（无，先恢复上面的规格）
EOF

node - "$WT222" "$MAIN_WORKTREE_PATH" > "$ORCA_LIST" <<'NODE'
const [visible, main] = process.argv.slice(2);
process.stdout.write(JSON.stringify({
  result: {worktrees: [{path: visible}, {path: main}]},
}) + '\n');
NODE

node - "$WT222" > "$ORCA_LIST_NO_MAIN" <<'NODE'
const visible = process.argv[2];
process.stdout.write(JSON.stringify({
  result: {worktrees: [{path: visible}]},
}) + '\n');
NODE

LARGE_TMPDIR=$WORK/launch-wave-tmp
mkdir -p "$LARGE_TMPDIR"
node - "$WT222" "$MAIN_WORKTREE_PATH" > "$ORCA_LIST_LARGE" <<'NODE'
const [visible, main] = process.argv.slice(2);
const filler = 'x'.repeat(900);
const worktrees = [{path: visible}, {path: main}];
for (let index = 0; index < 2000; index += 1) {
  worktrees.push({
    path: `/definitely/not/an/orca/worktree/${String(index).padStart(4, '0')}/${filler}`,
  });
}
process.stdout.write(JSON.stringify({result: {worktrees}}, null, 2) + '\n');
NODE

# What a terminal shows. The rendered screen of a session at work carries the
# assistant's bullets; one that exited leaves the read empty and only the
# preview of terminal show; a TUI that never got the spec typed shows its empty
# input box; a submitted prompt without any answer yet shows the spec and
# nothing else. The idle TUI's welcome box may carry a ✳ (the spinner glyph)
# without the session doing anything: that alone is not work.
printf '%s\n' '{"result":{"terminal":{"status":"running","source":"screen","tail":["❯ /implement-spec-split 237 --auto-land --parallel 2","⏺ Skill(implement-spec-split)","  ⎿  Successfully loaded skill","✳ Reading SKILL.md…"]}}}' \
  > "$SCREEN_WORKING"
printf '%s\n' '{"result":{"terminal":{"status":"running","source":"screen","tail":["❯ /implement-spec-split 237 --auto-land --parallel 2","✳ Loading…"]}}}' \
  > "$SCREEN_SPINNER_ONLY"
printf '%s\n' '{"result":{"terminal":{"status":"exited","source":"screen","tail":[]}}}' > "$SCREEN_EXITED"
printf '%s\n' '{"result":{"terminal":{"status":"exited","preview":"Claude Code v2.1.309\nInvalid API key · please run /login\nallan716@mini6 spec-237 %"}}}' \
  > "$SHOW_EXITED"
printf '%s\n' '{"result":{"terminal":{"status":"running","source":"screen","tail":["▐▛████▛█   Claude Code v2.1.309","▝▜██████─  glm-5.3-flash[1m] · API Usage Billing","╭──────────────────────────────╮","│ >                            │","╰──────────────────────────────╯"]}}}' \
  > "$SCREEN_IDLE"
printf '%s\n' '{"result":{"terminal":{"status":"running","source":"screen","tail":["▐▛████▛█   Claude Code v2.1.309","╭──────────────────────────────╮","▝▜██████─  glm-5.3-flash[1m] · API Usage Billing","✳ Welcome back","│ >                            │","╰──────────────────────────────╯"]}}}' \
  > "$SCREEN_IDLE_SPARK"
printf '%s\n' '{"result":{"terminal":{"status":"running","source":"screen","tail":["▐▛████▛█   Claude Code v2.1.309","> === TASK ===","> /implement-spec-split 237 --auto-land --parallel 2","╭──────────────────────────────╮","│ >                            │","╰──────────────────────────────╯"]}}}' \
  > "$SCREEN_SUBMITTED"

cat > "$BIN/fake-pipeline" <<'EOF'
#!/usr/bin/env bash
set -u
printf '%s\n' 'pipeline' >> "$LAUNCH_PIPELINE_LOG"
for arg in "$@"; do printf '%s\n' "$arg" >> "$LAUNCH_PIPELINE_LOG"; done
json=0
for arg in "$@"; do [ "$arg" = --json ] && json=1; done
if [ "$json" -eq 1 ]; then cat "$LAUNCH_PLAN_FILE"; else cat "$LAUNCH_PLAN_TEXT_FILE"; fi
EOF
chmod +x "$BIN/fake-pipeline"

cat > "$BIN/fake-pipeline-dynamic" <<'EOF'
#!/usr/bin/env bash
# Builds the plan from the received flags, the way pipeline-status --order does,
# so tests can verify which command suffix launch-wave.sh hands over.
set -u
printf '%s\n' 'pipeline' >> "$LAUNCH_PIPELINE_LOG"
for arg in "$@"; do printf '%s\n' "$arg" >> "$LAUNCH_PIPELINE_LOG"; done
cmd_suffix='--auto-land'
parallel=2
workers=4
json=0
previous=
for arg in "$@"; do
  case "$previous" in
    --cmd-suffix) cmd_suffix=$arg ;;
    --parallel) parallel=$arg ;;
    --workers) workers=$arg ;;
  esac
  [ "$arg" = --json ] && json=1
  previous=$arg
done
CMD_SUFFIX=$cmd_suffix PARALLEL=$parallel WORKERS=$workers \
RESUME_PATH="${LAUNCH_RESUME_DEFAULT:-}" JSON_MODE=$json node <<'NODE'
const suffix = process.env.CMD_SUFFIX;
const parallel = Number(process.env.PARALLEL);
const workers = Number(process.env.WORKERS);
const per = Math.max(1, Math.floor(workers / parallel));
const command = (n) => `/implement-spec-split ${n}${suffix === '' ? '' : ` ${suffix}`} --parallel ${per}`;
const plan = {
  parallel_specs: parallel,
  workers,
  per_spec_parallel: per,
  resume: [{
    spec: 222,
    title: 'Visible resume',
    branch: 'spec-222',
    worktree: process.env.RESUME_PATH,
    command: command(222),
  }],
  active: [],
  wave1: [{spec: 237, title: 'New spec', command: command(237), note: ''}],
  later: [],
  cycles: [],
  standalone: [],
};
if (process.env.JSON_MODE === '1') {
  process.stdout.write(JSON.stringify(plan, null, 2) + '\n');
} else {
  process.stdout.write([
    `开发顺序（同时 ${parallel} 份，共 ${workers} 个 worker）`,
    '先恢复：#222',
    '第 1 波：',
    ` 1. #237 New spec → ${command(237)}`,
  ].join('\n') + '\n');
}
NODE
EOF
chmod +x "$BIN/fake-pipeline-dynamic"

cat > "$BIN/fake-max-workers" <<'EOF'
#!/usr/bin/env bash
# Append to the fake orca's one call log (the unit-separator, one-line format),
# so "max-workers before run-create" is one order on one log. Each call writes
# exactly once.
emit_call() { # argv...
  # Escaping rule: copied in scripts/testing/fake-orca.sh, scripts/testing/guard-orca.sh and fake-claim below — change all copies together.
  local literal_us=$'\x1f' value line= separator=
  for value in "$@"; do
    value=${value//\\/\\\\}
    value=${value//$'\n'/\\n}
    value=${value//$'\r'/\\r}
    value=${value//"$literal_us"/\\x1f}
    line=${line}${separator}${value}
    separator=$literal_us
  done
  [ -n "${FAKE_ORCA_RUN_DIR:-}" ] || return 0
  printf '%s\n' "$line" >> "$FAKE_ORCA_RUN_DIR/calls.log"
}
printf '%s\n' 'max-workers' >> "$LAUNCH_MAX_LOG"
printf '%s\n' "$1" >> "$LAUNCH_MAX_LOG"
emit_call max-workers "$1"
EOF
chmod +x "$BIN/fake-max-workers"

# claim.sh: reserve and release as before; status answers what a Spec's claim
# record holds. A record carries a pid once the session ran claim.sh take; by
# default every reserved Spec is claimed at once. LAUNCH_CLAIM_UNCLAIMED lists
# Specs whose session never claims; a mark file $LAUNCH_CLAIM_MARK_DIR/spec-<n>
# claims that Spec from then on (the shared fake's terminal-read hook writes one
# when the case sets marks-claim, so a test can make the claim land after
# launch-wave looked at the terminal). LAUNCH_CLAIM_HANDOFF_LEFT is how far
# the reservation's expiry is (seconds). Every call also lands on the shared
# call log so a claim/dispatch order is one order on one log.
cat > "$BIN/fake-claim" <<'EOF'
#!/usr/bin/env bash
set -u
emit_call() { # argv...
  # Escaping rule: copied in scripts/testing/fake-orca.sh, scripts/testing/guard-orca.sh and fake-max-workers above — change all copies together.
  local literal_us=$'\x1f' value line= separator=
  for value in "$@"; do
    value=${value//\\/\\\\}
    value=${value//$'\n'/\\n}
    value=${value//$'\r'/\\r}
    value=${value//"$literal_us"/\\x1f}
    line=${line}${separator}${value}
    separator=$literal_us
  done
  [ -n "${FAKE_ORCA_RUN_DIR:-}" ] || return 0
  printf '%s\n' "$line" >> "$FAKE_ORCA_RUN_DIR/calls.log"
}
# One write per call: reserves of different Specs run at the same time, and
# their lines must not interleave in the log.
record=$(printf '%s\n' claim "$PWD" "$@")
printf '%s\n' "$record" >> "$LAUNCH_CLAIM_LOG"
emit_call claim "$@"
case "${1:-}" in
  status)
    spec=$2
    pid=null
    case " ${LAUNCH_CLAIM_UNCLAIMED:-} " in
      *" $spec "*) ;;
      *) pid=4242 ;;
    esac
    [ -e "${LAUNCH_CLAIM_MARK_DIR:-/nonexistent}/spec-$spec" ] && pid=4242
    # A recorded holder named here has died: the branch and pid remain, the
    # record does not read as alive, and status says interrupted.
    state=active
    case " ${LAUNCH_CLAIM_INTERRUPTED:-} " in
      *" $spec "*) state=interrupted ;;
    esac
    until=$(( $(date +%s) + ${LAUNCH_CLAIM_HANDOFF_LEFT:-1800} ))
    printf '%s {"spec":%s,"branch":"spec-%s","worktree":null,"pid":%s,"pid_start":"","claimed_at":"2026-11-21T00:00:00+0000","handoff":"fresh","handoff_until_epoch":%s}\n' \
      "$state" "$spec" "$spec" "$pid" "$until"
    exit 0
    ;;
  reserve)
    spec=$2
    resume=0
    [ "${3:-}" = --resume ] && resume=1
    if [ "$resume" -eq 1 ]; then
      if [ "$spec" = "${LAUNCH_CLAIM_FAIL_RESUME:-}" ]; then
        printf '%s\n' "interrupted spec-$spec changed state"
        exit 3
      fi
      # The branch's worktree, as claim.sh finds it: #224's is the one with
      # spaces, every other Spec's the default.
      case "$spec" in
        224) printf '%s\n' "${LAUNCH_RESUME_224:-$LAUNCH_RESUME_DEFAULT}" ;;
        *) printf '%s\n' "${LAUNCH_RESUME_PATH:-$LAUNCH_RESUME_DEFAULT}" ;;
      esac
      exit 0
    fi
    if [ "$spec" = "${LAUNCH_CLAIM_FAIL_FRESH:-}" ]; then
      printf '%s\n' "active spec-$spec held elsewhere"
      exit 3
    fi
    exit 0
    ;;
esac
exit 0
EOF
chmod +x "$BIN/fake-claim"

# The shared fake Orca (#255) sits outside PATH and is reached only through
# ISS_ORCA; the shared guard is what PATH gets. Both are copied, never edited:
# the answer depends on the argv, the protocol variables and the scenario data
# under $ORCA_SCENARIO, never on which suite is asking.
cp "$ROOT/scripts/testing/fake-orca.sh" "$ORCA_BIN/orca"
chmod +x "$ORCA_BIN/orca"
cp "$ROOT/scripts/testing/guard-orca.sh" "$BIN/orca"
chmod +x "$BIN/orca"
: > "$ORCA_GUARD_LOG"

# --- the scenario: one address per Orca command launch-wave.sh uses ------------
# What the old inline fake answered from LAUNCH_ORCA_* switches is now scenario
# data: the worktree list a case picks, the run id, the screens a terminal read
# and show answer with, and the presence files the before hooks read. The
# derived ids (ctx_<n>/term_<n> and the _r retry suffix) are selected by
# --worktree / --retry-of; the spec-file copy, the claim mark, the worktree
# branch and the .fake-orca-last-created marker are before hooks.

# The before hooks. Each runs with FAKE_ORCA_FIXTURE_DIR and FAKE_ORCA_RUN_DIR
# from the fake plus the inherited scenario paths below.
cat > "$ORCA_HOOKS/create.sh" <<'HOOK'
#!/usr/bin/env bash
# worktree create: name the last-created branch, make it when the case asks
# (create-branch), and answer the child worktree's path. The branch exists even
# when the create then fails, so the abandon path has one to delete.
set -u
name=
previous=
for argument in "$@"; do
  [ "$previous" = --name ] && name=$argument
  previous=$argument
done
repo=$LAUNCH_GIT_REPO
printf '%s\n' "$name" > "$repo/.fake-orca-last-created"
if [ "$(cat "$FAKE_ORCA_FIXTURE_DIR/config/create-branch" 2>/dev/null)" = 1 ]; then
  git -C "$repo" branch "$name" >/dev/null 2>&1 || true
fi
# Write the answer beside the shared file and rename it into place, so a
# concurrent call's reader never sees a truncated file. The file itself is
# shared by every call, so under concurrency a reader can see whichever call
# wrote last. Today each run creates one worktree, so this never fires; giving
# terminals different answers under concurrency would need one file per
# --terminal (worker-start already answers per terminal).
answer=$FAKE_ORCA_FIXTURE_DIR/worktree-create-answer.json
tmp=$(mktemp "$FAKE_ORCA_FIXTURE_DIR/.worktree-create-answer.XXXXXX")
printf '{"result":{"worktree":{"path":"%s"}}}\n' "$repo/created/$name" > "$tmp"
mv -f "$tmp" "$answer"
HOOK

cat > "$ORCA_HOOKS/rm.sh" <<'HOOK'
#!/usr/bin/env bash
# worktree rm: the git side effect the real Orca would make (delete the branch
# the create hook recorded), which the shared fake has none of.
set -u
repo=$LAUNCH_GIT_REPO
branch=$(cat "$repo/.fake-orca-last-created" 2>/dev/null || true)
[ -z "$branch" ] || git -C "$repo" branch -D "$branch" >/dev/null 2>&1 || true
HOOK

cat > "$ORCA_HOOKS/copy-spec.sh" <<'HOOK'
#!/usr/bin/env bash
# worker-start: copy the spec file launch-wave wrote, since the real one is
# deleted when the run ends. Every first-dispatch entry carries this hook; the
# per-Spec copies are distinct files, so concurrent dispatches do not collide.
set -u
spec_file=
previous=
for argument in "$@"; do
  [ "$previous" = --spec-file ] && spec_file=$argument
  previous=$argument
done
[ -n "$spec_file" ] || exit 0
cp "$spec_file" "$LAUNCH_SPEC_COPY_DIR/${spec_file##*/}"
HOOK

cat > "$ORCA_HOOKS/read.sh" <<'HOOK'
#!/usr/bin/env bash
# terminal read: answer with the case's screen (a retry's terminal has its own,
# falling back to the first screen), and mark the claim when the case asks.
set -u
terminal=
previous=
for argument in "$@"; do
  [ "$previous" = --terminal ] && terminal=$argument
  previous=$argument
done
spec=${terminal#term_}
retry=0
case "$terminal" in
  *_r) retry=1; spec=${spec%_r} ;;
esac
screen=
if [ "$retry" -eq 1 ]; then
  screen=$(cat "$FAKE_ORCA_FIXTURE_DIR/config/retry-screen" 2>/dev/null || true)
fi
[ -n "$screen" ] || screen=$(cat "$FAKE_ORCA_FIXTURE_DIR/config/screen" 2>/dev/null || true)
# Write the answer beside the shared file and rename it into place, so a
# concurrent call's reader never sees a truncated file. The file itself is
# shared by every call, so under concurrency a reader can see whichever call
# wrote last. Today the terminals in one wave read the same screen, so this never
# fires; giving terminals different screens under concurrency would need one file
# per --terminal (worker-start already answers per terminal).
answer=$FAKE_ORCA_FIXTURE_DIR/terminal-read.json
tmp=$(mktemp "$FAKE_ORCA_FIXTURE_DIR/.terminal-read.XXXXXX")
if [ -n "$screen" ] && [ -f "$screen" ]; then
  cat "$screen" > "$tmp"
else
  printf '%s\n' '{"result":{"terminal":{"status":"running","source":"screen","tail":[]}}}' > "$tmp"
fi
mv -f "$tmp" "$answer"
if [ "$(cat "$FAKE_ORCA_FIXTURE_DIR/config/marks-claim" 2>/dev/null)" = 1 ]; then
  : > "$LAUNCH_CLAIM_MARK_DIR/spec-$spec"
fi
HOOK

cat > "$ORCA_HOOKS/show.sh" <<'HOOK'
#!/usr/bin/env bash
# terminal show: answer with the case's preview file, or the empty running one.
set -u
show=$(cat "$FAKE_ORCA_FIXTURE_DIR/config/show" 2>/dev/null || true)
# Write the answer beside the shared file and rename it into place, so a
# concurrent call's reader never sees a truncated file. The file itself is
# shared by every call, so under concurrency a reader can see whichever call
# wrote last. Today the terminals in one wave show the same preview, so this
# never fires; giving terminals different shows under concurrency would need one
# file per --terminal (worker-start already answers per terminal).
answer=$FAKE_ORCA_FIXTURE_DIR/terminal-show.json
tmp=$(mktemp "$FAKE_ORCA_FIXTURE_DIR/.terminal-show.XXXXXX")
if [ -n "$show" ] && [ -f "$show" ]; then
  cat "$show" > "$tmp"
else
  printf '%s\n' '{"result":{"terminal":{"status":"running","preview":""}}}' > "$tmp"
fi
mv -f "$tmp" "$answer"
HOOK
chmod +x "$ORCA_HOOKS/create.sh" "$ORCA_HOOKS/rm.sh" "$ORCA_HOOKS/copy-spec.sh" \
  "$ORCA_HOOKS/read.sh" "$ORCA_HOOKS/show.sh"

# status: the default answers "up"; offline rewrites exit/stderr.
mkdir -p "$ORCA_SCENARIO/status/default"
printf '%s\n' '{"result":{"ok":true}}' > "$ORCA_SCENARIO/status/default/stdout"
printf '0\n' > "$ORCA_SCENARIO/status/default/exit"
: > "$ORCA_SCENARIO/status/default/stderr"

# worktree list: the response is a data file, swapped by orca_list per case.
mkdir -p "$ORCA_SCENARIO/worktree/list/default"
printf '%s\n' "$ORCA_DATA/orca-list.json" > "$ORCA_SCENARIO/worktree/list/default/ref"
cp "$ORCA_LIST" "$ORCA_DATA/orca-list.json"
printf '0\n' > "$ORCA_SCENARIO/worktree/list/default/exit"
: > "$ORCA_SCENARIO/worktree/list/default/stderr"

# worktree create: the hook names the branch and answers the path.
mkdir -p "$ORCA_SCENARIO/worktree/create/default"
printf '%s\n' "$ORCA_SCENARIO/worktree-create-answer.json" > "$ORCA_SCENARIO/worktree/create/default/ref"
printf '%s\n' "$ORCA_HOOKS/create.sh" > "$ORCA_SCENARIO/worktree/create/default/before"
printf '0\n' > "$ORCA_SCENARIO/worktree/create/default/exit"
: > "$ORCA_SCENARIO/worktree/create/default/stderr"

# worktree rm: the hook deletes the last-created branch.
mkdir -p "$ORCA_SCENARIO/worktree/rm/default"
printf '%s\n' '{"result":{"removed":true}}' > "$ORCA_SCENARIO/worktree/rm/default/stdout"
printf '%s\n' "$ORCA_HOOKS/rm.sh" > "$ORCA_SCENARIO/worktree/rm/default/before"
printf '0\n' > "$ORCA_SCENARIO/worktree/rm/default/exit"

# agent launch: only the pre-flash script (compared below) still uses it.
mkdir -p "$ORCA_SCENARIO/agent/launch/default"
printf '%s\n' '{"result":{"agent":{"id":"fake"}}}' > "$ORCA_SCENARIO/agent/launch/default/stdout"
printf '0\n' > "$ORCA_SCENARIO/agent/launch/default/exit"

# run-create: the run id is a data file, rewritten by orca_run_id.
mkdir -p "$ORCA_SCENARIO/orchestration/run-create/default"
printf '%s\n' "$ORCA_DATA/run-create.json" > "$ORCA_SCENARIO/orchestration/run-create/default/ref"
printf '0\n' > "$ORCA_SCENARIO/orchestration/run-create/default/exit"
: > "$ORCA_SCENARIO/orchestration/run-create/default/stderr"

# worker-start: a first dispatch is picked by --worktree, a retry by --retry-of
# (declared first), so ctx_<n>/term_<n> and the _r retry are distinct tables
# without a per-suite branch. Each answer is a static per-Spec receipt; the
# copy-spec hook does the side effect. Concurrent dispatches of different Specs
# read distinct entries, so no shared answer file races.
mkdir -p "$ORCA_SCENARIO/orchestration/worker-start"
printf -- '--retry-of\n--worktree\n' > "$ORCA_SCENARIO/orchestration/worker-start/keys"
worker_start_receipt() { # file spec suffix
  printf '{"result":{"dispatchId":"ctx_%s%s","taskId":"task_%s","runId":"run_wave","state":"ready","agent":"openclaude","mode":"terminal","terminal":"term_%s%s"}}\n' \
    "$2" "$3" "$2" "$2" "$3" > "$1"
}
worker_start_receipt "$ORCA_DATA/worker-start-222.json" 222 ''
worker_start_receipt "$ORCA_DATA/worker-start-224.json" 224 ''
worker_start_receipt "$ORCA_DATA/worker-start-237.json" 237 ''
worker_start_receipt "$ORCA_DATA/worker-start-237r.json" 237 '_r'
mkdir -p "$ORCA_SCENARIO/orchestration/worker-start/entries/1" \
  "$ORCA_SCENARIO/orchestration/worker-start/entries/2" \
  "$ORCA_SCENARIO/orchestration/worker-start/entries/3" \
  "$ORCA_SCENARIO/orchestration/worker-start/entries/4"
WS_ENTRY_222=$ORCA_SCENARIO/orchestration/worker-start/entries/1
WS_ENTRY_224=$ORCA_SCENARIO/orchestration/worker-start/entries/2
WS_ENTRY_237=$ORCA_SCENARIO/orchestration/worker-start/entries/3
WS_ENTRY_237R=$ORCA_SCENARIO/orchestration/worker-start/entries/4
printf '%s\n' "$(worktree_key "path:$WT222")" > "$WS_ENTRY_222/expect-worktree"
printf '%s\n' "$ORCA_DATA/worker-start-222.json" > "$WS_ENTRY_222/ref"
printf '%s\n' "$ORCA_HOOKS/copy-spec.sh" > "$WS_ENTRY_222/before"
printf '%s\n' "$(worktree_key "path:$WT224")" > "$WS_ENTRY_224/expect-worktree"
printf '%s\n' "$ORCA_DATA/worker-start-224.json" > "$WS_ENTRY_224/ref"
printf '%s\n' "$ORCA_HOOKS/copy-spec.sh" > "$WS_ENTRY_224/before"
printf '%s\n' "$(worktree_key "path:$CREATED_237")" > "$WS_ENTRY_237/expect-worktree"
printf '%s\n' "$ORCA_DATA/worker-start-237.json" > "$WS_ENTRY_237/ref"
printf '%s\n' "$ORCA_HOOKS/copy-spec.sh" > "$WS_ENTRY_237/before"
printf '%s\n' 'ctx_237' > "$WS_ENTRY_237R/expect-retry-of"
printf '%s\n' "$ORCA_DATA/worker-start-237r.json" > "$WS_ENTRY_237R/ref"
for entry in "$WS_ENTRY_222" "$WS_ENTRY_224" "$WS_ENTRY_237" "$WS_ENTRY_237R"; do
  printf '0\n' > "$entry/exit"
  : > "$entry/stderr"
done

# worker-stop: a first dispatch (any --dispatch) comes from the default; the
# retry's dispatch has its own entry so only that stop can be refused.
mkdir -p "$ORCA_SCENARIO/orchestration/worker-stop/default" \
  "$ORCA_SCENARIO/orchestration/worker-stop/entries/1"
printf '%s\n' '--dispatch' > "$ORCA_SCENARIO/orchestration/worker-stop/keys"
STOP_ENTRY_237R=$ORCA_SCENARIO/orchestration/worker-stop/entries/1
printf '%s\n' 'ctx_237_r' > "$STOP_ENTRY_237R/expect-dispatch"
printf '%s\n' '{"result":{"state":"stopped","processAction":"closed_agent_terminal"}}' \
  > "$ORCA_SCENARIO/orchestration/worker-stop/default/stdout"
printf '0\n' > "$ORCA_SCENARIO/orchestration/worker-stop/default/exit"
printf '%s\n' '{"result":{"state":"stopped","processAction":"closed_agent_terminal"}}' \
  > "$STOP_ENTRY_237R/stdout"
printf '0\n' > "$STOP_ENTRY_237R/exit"

# terminal create / close (票 #316): the coordination terminal the no-identity
# path opens and the unified cleanup exit closes. The handle is the fixed
# term_coord; the close answers exit 0 with no output (the real close carries
# no --json), and a case can refuse it with orca_close_fail_on.
mkdir -p "$ORCA_SCENARIO/terminal/create/default" "$ORCA_SCENARIO/terminal/close/default"
printf '%s\n' '{"result":{"terminal":{"handle":"term_coord","tabId":"tab_coord"}}}' \
  > "$ORCA_SCENARIO/terminal/create/default/stdout"
printf '0\n' > "$ORCA_SCENARIO/terminal/create/default/exit"
: > "$ORCA_SCENARIO/terminal/create/default/stderr"
: > "$ORCA_SCENARIO/terminal/close/default/stdout"
printf '0\n' > "$ORCA_SCENARIO/terminal/close/default/exit"
: > "$ORCA_SCENARIO/terminal/close/default/stderr"

# terminal read / show: the before hooks answer from the config files.
mkdir -p "$ORCA_SCENARIO/terminal/read/default" "$ORCA_SCENARIO/terminal/show/default"
printf '%s\n' "$ORCA_SCENARIO/terminal-read.json" > "$ORCA_SCENARIO/terminal/read/default/ref"
printf '%s\n' "$ORCA_HOOKS/read.sh" > "$ORCA_SCENARIO/terminal/read/default/before"
printf '0\n' > "$ORCA_SCENARIO/terminal/read/default/exit"
: > "$ORCA_SCENARIO/terminal/read/default/stderr"
printf '%s\n' "$ORCA_SCENARIO/terminal-show.json" > "$ORCA_SCENARIO/terminal/show/default/ref"
printf '%s\n' "$ORCA_HOOKS/show.sh" > "$ORCA_SCENARIO/terminal/show/default/before"
printf '0\n' > "$ORCA_SCENARIO/terminal/show/default/exit"

# --- scenario setters (replace the LAUNCH_ORCA_* switches) --------------------
orca_status_online() {
  printf '0\n' > "$ORCA_SCENARIO/status/default/exit"
  : > "$ORCA_SCENARIO/status/default/stderr"
}

orca_status_offline() {
  printf '1\n' > "$ORCA_SCENARIO/status/default/exit"
  printf 'orca offline\n' > "$ORCA_SCENARIO/status/default/stderr"
}

orca_list() { # <file>: answer worktree list with this fixture
  cp "$1" "$ORCA_DATA/orca-list.json"
}

orca_run_id() { # <id>: the run-create answer names this Run
  printf '{"result":{"runId":"%s","objective":"wave"}}\n' "$1" > "$ORCA_DATA/run-create.json"
}
orca_run_id run_wave

orca_run_create_fail_on() {
  printf '1\n' > "$ORCA_SCENARIO/orchestration/run-create/default/exit"
  printf 'orca run-create failed\n' > "$ORCA_SCENARIO/orchestration/run-create/default/stderr"
}

orca_run_create_fail_off() {
  printf '0\n' > "$ORCA_SCENARIO/orchestration/run-create/default/exit"
  : > "$ORCA_SCENARIO/orchestration/run-create/default/stderr"
}

orca_run_id_missing() { # run-create answers, but without a Run id in it
  printf '%s\n' '{"result":{}}' > "$ORCA_DATA/run-create.json"
}

orca_dispatch_fail_on() {
  for entry in "$WS_ENTRY_222" "$WS_ENTRY_224" "$WS_ENTRY_237"; do
    printf '1\n' > "$entry/exit"
    printf 'orca worker-start failed\n' > "$entry/stderr"
  done
}

orca_dispatch_fail_off() {
  for entry in "$WS_ENTRY_222" "$WS_ENTRY_224" "$WS_ENTRY_237"; do
    printf '0\n' > "$entry/exit"
    : > "$entry/stderr"
  done
}

orca_retry_fail_on() {
  printf '1\n' > "$WS_ENTRY_237R/exit"
  printf 'orca retry failed\n' > "$WS_ENTRY_237R/stderr"
}

orca_retry_fail_off() {
  printf '0\n' > "$WS_ENTRY_237R/exit"
  : > "$WS_ENTRY_237R/stderr"
}

orca_create_fail_on() {
  printf '1\n' > "$ORCA_SCENARIO/worktree/create/default/exit"
  printf 'orca create failed\n' > "$ORCA_SCENARIO/worktree/create/default/stderr"
}

orca_create_fail_off() {
  printf '0\n' > "$ORCA_SCENARIO/worktree/create/default/exit"
  : > "$ORCA_SCENARIO/worktree/create/default/stderr"
}

orca_create_branch_on() {
  printf '1\n' > "$ORCA_SCENARIO/config/create-branch"
}

orca_create_branch_off() {
  printf '0\n' > "$ORCA_SCENARIO/config/create-branch"
}

orca_stop_fail_on() { # every stop refused (stop_unknown)
  printf '%s\n' '{"ok":false,"error":{"code":"stop_unknown","message":"cannot prove the agent stopped"}}' \
    > "$ORCA_SCENARIO/orchestration/worker-stop/default/stdout"
  printf '1\n' > "$ORCA_SCENARIO/orchestration/worker-stop/default/exit"
}

orca_stop_fail_off() {
  printf '%s\n' '{"result":{"state":"stopped","processAction":"closed_agent_terminal"}}' \
    > "$ORCA_SCENARIO/orchestration/worker-stop/default/stdout"
  printf '0\n' > "$ORCA_SCENARIO/orchestration/worker-stop/default/exit"
}

orca_stop_fail_retry_on() { # only the retry's dispatch (ctx_237_r) refused
  printf '%s\n' '{"ok":false,"error":{"code":"stop_unknown","message":"cannot prove the agent stopped"}}' \
    > "$STOP_ENTRY_237R/stdout"
  printf '1\n' > "$STOP_ENTRY_237R/exit"
}

orca_stop_fail_retry_off() {
  printf '%s\n' '{"result":{"state":"stopped","processAction":"closed_agent_terminal"}}' \
    > "$STOP_ENTRY_237R/stdout"
  printf '0\n' > "$STOP_ENTRY_237R/exit"
}

orca_close_fail_on() { # the coordination terminal's close is refused
  printf '1\n' > "$ORCA_SCENARIO/terminal/close/default/exit"
  printf 'fake orca terminal close failed\n' > "$ORCA_SCENARIO/terminal/close/default/stderr"
}

orca_close_fail_off() {
  printf '0\n' > "$ORCA_SCENARIO/terminal/close/default/exit"
  : > "$ORCA_SCENARIO/terminal/close/default/stderr"
}

orca_read_fail_on() {
  printf '1\n' > "$ORCA_SCENARIO/terminal/read/default/exit"
  printf 'orca terminal read failed\n' > "$ORCA_SCENARIO/terminal/read/default/stderr"
}

orca_read_fail_off() {
  printf '0\n' > "$ORCA_SCENARIO/terminal/read/default/exit"
  : > "$ORCA_SCENARIO/terminal/read/default/stderr"
}

orca_screen() { # <file>: the first dispatch's terminal read answers this screen
  printf '%s\n' "$1" > "$ORCA_SCENARIO/config/screen"
}

orca_screen_clear() {
  : > "$ORCA_SCENARIO/config/screen"
}

orca_retry_screen() { # <file>: the retry's terminal read answers this screen
  printf '%s\n' "$1" > "$ORCA_SCENARIO/config/retry-screen"
}

orca_retry_screen_clear() {
  : > "$ORCA_SCENARIO/config/retry-screen"
}

orca_show() { # <file>: terminal show answers this preview
  printf '%s\n' "$1" > "$ORCA_SCENARIO/config/show"
}

orca_show_clear() {
  : > "$ORCA_SCENARIO/config/show"
}

orca_marks_claim_on() {
  printf '1\n' > "$ORCA_SCENARIO/config/marks-claim"
}

orca_marks_claim_off() {
  printf '0\n' > "$ORCA_SCENARIO/config/marks-claim"
}

# Every run waits no time at all for a claim: the claim is read once and, when
# it is not there, the terminal is read at once. A test that wants a wait sets
# ISS_CLAIM_WAIT_OVERRIDE.
#
# The terminal identity is explicit (票 #316): every existing case runs with a
# fake ORCA_TERMINAL_HANDLE -- the "has an identity" semantics the exact
# call-sequence assertions below were written under -- and a case that wants
# the keeper's no-identity path exports LAUNCH_NO_TERMINAL_IDENTITY=1, which
# strips the variable instead. The other ORCA_* variables a host terminal may
# carry are always stripped, so neither environment depends on the terminal
# this suite runs in (a CI runner has none; an Orca terminal has one).
# LAUNCH_BACKGROUND=1 starts the run with exec, hands its pid back in
# LAUNCH_BG_PID and does not wait: the signal case needs to kill the run
# mid-loop, and render_orca_calls is that caller's to run after reaping.
run_launch() {
  output=$1
  shift
  if [ "${LAUNCH_OMIT_WORKERS:-0}" != 1 ]; then
    set -- --workers 4 "$@"
  fi
  # A claim the fake orca marked during an earlier run does not carry over, and
  # neither does the order of an earlier run's Orca calls: a fresh run directory
  # resets the one call log and every selector queue together.
  rm -f "$CLAIM_MARK_DIR"/spec-*
  ORCA_RUN_N=$((ORCA_RUN_N + 1))
  ORCA_RUN=$WORK/orca-run/$ORCA_RUN_N
  mkdir -p "$ORCA_RUN" || exit 1
  if [ "${LAUNCH_NO_TERMINAL_IDENTITY:-0}" = 1 ]; then
    IDENTITY_ENV=(-u ORCA_TERMINAL_HANDLE)
  else
    IDENTITY_ENV=(ORCA_TERMINAL_HANDLE=term_self)
  fi
  ENV_SPEC=(
    LAUNCH_PLAN_FILE="${LAUNCH_PLAN_FILE_OVERRIDE:-$PLAN}"
    LAUNCH_PLAN_TEXT_FILE="${LAUNCH_PLAN_TEXT_FILE_OVERRIDE:-$PLAN_TEXT}"
    TMPDIR="${LAUNCH_TMPDIR_OVERRIDE:-${TMPDIR:-/tmp}}"
    LAUNCH_RESUME_DEFAULT="$WT222"
    LAUNCH_RESUME_224="$WT224"
    LAUNCH_CLAIM_MARK_DIR="$CLAIM_MARK_DIR"
    LAUNCH_PIPELINE_LOG="$PIPELINE_LOG" LAUNCH_CLAIM_LOG="$CLAIM_LOG"
    LAUNCH_MAX_LOG="$MAX_LOG"
    LAUNCH_CLAIM_UNCLAIMED="${LAUNCH_CLAIM_UNCLAIMED:-}"
    LAUNCH_CLAIM_INTERRUPTED="${LAUNCH_CLAIM_INTERRUPTED:-}"
    LAUNCH_CLAIM_HANDOFF_LEFT="${LAUNCH_CLAIM_HANDOFF_LEFT:-}"
    LAUNCH_CLAIM_FAIL_FRESH="${LAUNCH_CLAIM_FAIL_FRESH:-}"
    LAUNCH_CLAIM_FAIL_RESUME="${LAUNCH_CLAIM_FAIL_RESUME:-}"
    FAKE_ORCA_FIXTURE_DIR="$ORCA_SCENARIO"
    FAKE_ORCA_RUN_DIR="$ORCA_RUN"
    FAKE_ORCA_GUARD_LOG="$ORCA_GUARD_LOG"
    LAUNCH_GIT_REPO="$REPO"
    LAUNCH_SPEC_COPY_DIR="$SPEC_COPY_DIR"
    ISS_STAGE_ROUTE_FILE="$STAGE_ROUTE_FILE"
    ISS_CLAIM_WAIT="${ISS_CLAIM_WAIT_OVERRIDE:-0}"
    ISS_CLAIM_POLL="${ISS_CLAIM_POLL_OVERRIDE:-0}"
    ISS_PIPELINE_STATUS="${ISS_PIPELINE_STATUS_OVERRIDE:-$BIN/fake-pipeline}"
    ISS_CLAIM="$BIN/fake-claim"
    ISS_MAX_WORKERS_CMD="$BIN/fake-max-workers"
    ISS_ORCA="${ISS_ORCA_OVERRIDE:-$ORCA_BIN/orca}"
    ISS_LOCK="$ROOT/scripts/lock.sh"
    ISS_LAUNCH_STATE_DIR="${LAUNCH_STATE_DIR_OVERRIDE:-$LAUNCH_STATE_DIR}"
    ISS_STATE_DIR="${LAUNCH_WORKER_STATE_DIR_OVERRIDE:-$WORKER_STATE_DIR}"
    ISS_LAUNCH_WAVE_LOCK_WAIT="${ISS_LAUNCH_WAVE_LOCK_WAIT_OVERRIDE:-0}"
    LAUNCH_WAVE_STAGE_ROUTE="${LAUNCH_WAVE_STAGE_ROUTE_OVERRIDE:-$ROOT/scripts/stage-route.sh}"
    PATH="$BIN:$PATH"
  )
  if [ "${LAUNCH_BACKGROUND:-0}" = 1 ]; then
    (
      cd "$REPO" || exit 125
      # exec: $! is the launch-wave process itself, so a signal lands on the
      # bash whose cleanup trap closes the coordination terminal.
      exec env -u ORCA_TAB_ID -u ORCA_AGENT_PANE \
        "${IDENTITY_ENV[@]}" \
        "${ENV_SPEC[@]}" \
        bash "${LAUNCH_SCRIPT_OVERRIDE:-$SCRIPT}" --repo "${LAUNCH_REPO_OVERRIDE:-test/repo}" "$@"
    ) > "$output" 2> "${output}.err" &
    LAUNCH_BG_PID=$!
    return 0
  fi
  (
    cd "$REPO" || exit 125
    env -u ORCA_TAB_ID -u ORCA_AGENT_PANE \
      "${IDENTITY_ENV[@]}" \
      "${ENV_SPEC[@]}" \
      bash "${LAUNCH_SCRIPT_OVERRIDE:-$SCRIPT}" --repo "${LAUNCH_REPO_OVERRIDE:-test/repo}" "$@"
  ) > "$output" 2> "${output}.err"
  RUN_EXIT=$?
  render_orca_calls
}

# wait_for_call <needle> <max-seconds>: polls the current run's raw call log
# until a line carries <needle> (a substring with the unit separator in place),
# for the background cases that must act while the run is still going.
wait_for_call() { # <needle> <max-seconds>
  local needle=$1 deadline=$(( $(date +%s) + $2 ))
  while [ "$(date +%s)" -lt "$deadline" ]; do
    if [ -f "$ORCA_RUN/calls.log" ] && grep -Fq -- "$needle" "$ORCA_RUN/calls.log" 2>/dev/null; then
      return 0
    fi
    sleep 0.2
  done
  return 1
}

# Render the run's one call log for the assertions: the unified view (every
# call, its argv words space-joined) and the Orca-only view (the lines whose
# leading command is an Orca family). A new run directory per run means the
# views always describe the run just finished.
render_orca_calls() {
  ORCA_CALLS=$ORCA_RUN/calls.log
  if [ -f "$ORCA_CALLS" ]; then
    tr '\037' ' ' < "$ORCA_CALLS" > "$CALLS_VIEW"
  else
    : > "$CALLS_VIEW"
  fi
  grep -E '^(status|agent|repo|worktree|terminal|orchestration)( |$)' \
    "$CALLS_VIEW" > "$ORCA_VIEW" 2>/dev/null || true
}

: > "$PIPELINE_LOG"; : > "$CLAIM_LOG"; : > "$MAX_LOG"
run_launch "$WORK/dry.out"
expect_exit 0 "dry run succeeds"
expect_has '开发顺序（同时 2 份，共 4 个 worker）' 'dry run shows pipeline text' "$WORK/dry.out"
expect_has '现在启动吗？会在 Orca 里自动运行：' 'dry run uses Orca heading' "$WORK/dry.out"
expect_has " #222（恢复，原 worktree）→ /implement-spec-split 222 --auto-land --parallel 2" \
  'visible resume is automatic' "$WORK/dry.out"
expect_has " #224（恢复，Orca 列表外的 worktree）→ /implement-spec-split 224 --auto-land --parallel 2" \
  'invisible resume is dispatched into its worktree like any other' "$WORK/dry.out"
expect_has ' #238（恢复，找不到 worktree，需手动）' 'missing resume has no command' "$WORK/dry.out"
expect_has ' #237（新 worktree）→ /implement-spec-split 237 --auto-land --parallel 2' \
  'new spec gets a worktree command' "$WORK/dry.out"
expect_has '--cmd-suffix' 'dry run passes the command suffix' "$PIPELINE_LOG"
expect_has '--auto-land' 'dry run suffix authorizes unattended landing' "$PIPELINE_LOG"
expect_without '--impl' 'dry run suffix names no backend' "$PIPELINE_LOG"
expect_has --workers 'pipeline receives worker total' "$PIPELINE_LOG"
expect_has --json 'dry run asks pipeline for JSON' "$PIPELINE_LOG"
expect_without 'reserve' 'dry run makes no claim' "$CLAIM_LOG"
expect_without 'create' 'dry run creates no Orca worktree' "$ORCA_VIEW"
expect_without 'run-create' 'dry run creates no Orca Run' "$ORCA_VIEW"
expect_calls "$(printf '%s\n' "$(call_line status --json)" "$(call_line worktree list --json)")" 'dry run asks Orca for its status and the worktree list, nothing else'
cat > "$WORK/dry.expected" <<EOF
开发顺序（同时 2 份，共 4 个 worker）
先恢复：#222 #224 #238
第 1 波：
 1. #237 New spec → /implement-spec-split 237 --auto-land --parallel 2
之后：
 2. #239 Later spec（等 #237）

现在启动吗？会在 Orca 里自动运行：
 #222（恢复，原 worktree）→ /implement-spec-split 222 --auto-land --parallel 2
 #224（恢复，Orca 列表外的 worktree）→ /implement-spec-split 224 --auto-land --parallel 2
 #238（恢复，找不到 worktree，需手动）
 #237（新 worktree）→ /implement-spec-split 237 --auto-land --parallel 2
EOF
if cmp -s "$WORK/dry.out" "$WORK/dry.expected"; then
  record PASS 'dry run output is exactly the order and the commands'
else
  record FAIL 'dry run output is exactly the order and the commands' \
    "$(diff -u "$WORK/dry.expected" "$WORK/dry.out" | tail -n 5)"
fi

# --- ISS_ORCA is the only way to reach orca -----------------------------------
# An `orca` on PATH must not be used when ISS_ORCA names a program that does
# not exist: then this is not an Orca session and the run is manual.
: > "$ORCA_GUARD_LOG"
ISS_ORCA_OVERRIDE=$WORK/no-such-orca run_launch "$WORK/no-orca.out"
unset ISS_ORCA_OVERRIDE
expect_exit 0 "a missing ISS_ORCA program exits 0 in a dry run"
expect_has '不在 Orca 里，请在各 worktree 手动运行：' \
  "a missing ISS_ORCA program prints the manual heading" "$WORK/no-orca.out"
if [ -s "$ORCA_GUARD_LOG" ]; then
  record FAIL 'a missing ISS_ORCA program never falls back to the orca on PATH' \
    "$(cat "$ORCA_GUARD_LOG")"
else
  record PASS 'a missing ISS_ORCA program never falls back to the orca on PATH'
fi

LARGE_ORCA_LIST_BYTES=$(wc -c < "$ORCA_LIST_LARGE" | tr -d '[:space:]')
if [ "$LARGE_ORCA_LIST_BYTES" -ge 1500000 ]; then
  record PASS 'large Orca list fixture exceeds argument limits'
else
  record FAIL 'large Orca list fixture exceeds argument limits' "bytes=$LARGE_ORCA_LIST_BYTES, expected>=1500000"
fi
orca_list "$ORCA_LIST_LARGE"
LAUNCH_TMPDIR_OVERRIDE=$LARGE_TMPDIR
export LAUNCH_TMPDIR_OVERRIDE

run_launch "$WORK/large-orca-list-dry.out"
expect_exit 0 'dry run with a large Orca list succeeds'
expect_has '现在启动吗？会在 Orca 里自动运行：' \
  'large Orca list keeps Orca detection' "$WORK/large-orca-list-dry.out"
expect_has " #222（恢复，原 worktree）→ /implement-spec-split 222 --auto-land --parallel 2" \
  'large Orca list still matches the resume worktree' "$WORK/large-orca-list-dry.out"
ORCA_TEMP_RESIDUE=$(find "$LARGE_TMPDIR" -maxdepth 1 -type f -name 'launch-wave-orca.*' -print)
if [ -z "$ORCA_TEMP_RESIDUE" ]; then
  record PASS 'large Orca list temp file is cleaned up'
else
  record FAIL 'large Orca list temp file is cleaned up' "$ORCA_TEMP_RESIDUE"
fi
orca_list "$ORCA_LIST"
unset LAUNCH_TMPDIR_OVERRIDE

LAUNCH_PLAN_FILE_OVERRIDE=$EMPTY_PLAN
LAUNCH_PLAN_TEXT_FILE_OVERRIDE=$EMPTY_PLAN_TEXT
export LAUNCH_PLAN_FILE_OVERRIDE LAUNCH_PLAN_TEXT_FILE_OVERRIDE
: > "$PIPELINE_LOG"
run_launch "$WORK/empty-dry.out"
expect_exit 0 "empty dry run succeeds"
expect_has '没有可以启动的规格。' 'empty dry run says no specs' "$WORK/empty-dry.out"
expect_without '现在启动吗' 'empty dry run has no launch heading' "$WORK/empty-dry.out"
unset LAUNCH_PLAN_FILE_OVERRIDE LAUNCH_PLAN_TEXT_FILE_OVERRIDE

LAUNCH_PLAN_FILE_OVERRIDE=$SHELVED_ONLY_PLAN
LAUNCH_PLAN_TEXT_FILE_OVERRIDE=$SHELVED_ONLY_PLAN_TEXT
export LAUNCH_PLAN_FILE_OVERRIDE LAUNCH_PLAN_TEXT_FILE_OVERRIDE
: > "$PIPELINE_LOG"; : > "$CLAIM_LOG"; : > "$MAX_LOG"

run_launch "$WORK/shelved-only-dry.out"
expect_exit 0 "shelved-only dry run succeeds"
expect_has ' #237（新 worktree）→ /implement-spec-split 237 --auto-land --parallel 4' \
  'normal spec remains in wave after shelved-only exclusion' "$WORK/shelved-only-dry.out"
expect_without '#240' 'shelved-only spec is not in wave output' "$WORK/shelved-only-dry.out"

run_launch "$WORK/shelved-only-apply.out" --apply --only 237,240
expect_exit 0 "shelved-only apply succeeds"
expect_has '#237 已启动' 'normal spec in filtered apply still launches' "$WORK/shelved-only-apply.out"
expect_has '#240 已不可启动，跳过' 'shelved-only spec is unavailable to launch-wave' "$WORK/shelved-only-apply.out"
expect_without '#240 已启动' 'shelved-only spec is not launched' "$WORK/shelved-only-apply.out"
expect_without '240' 'apply does not claim shelved-only spec' "$CLAIM_LOG"
expect_without 'spec-240' 'apply creates no worktree for shelved-only spec' "$ORCA_VIEW"
unset LAUNCH_PLAN_FILE_OVERRIDE LAUNCH_PLAN_TEXT_FILE_OVERRIDE

orca_status_offline
: > "$MAX_LOG"
run_launch "$WORK/offline-dry.out"
expect_exit 0 "offline dry run succeeds"
expect_has '不在 Orca 里，请在各 worktree 手动运行：' 'offline dry run uses manual heading' "$WORK/offline-dry.out"
expect_plan_has "$WORK/offline-dry.out" " #222（恢复，需手动）→ cd $WT222 后运行 /implement-spec-split 222 --auto-land --parallel 2" \
  'offline visible resume is manual'
expect_plan_has "$WORK/offline-dry.out" " #224（恢复，需手动）→ cd $WT224 后运行 /implement-spec-split 224 --auto-land --parallel 2" \
  'offline invisible resume remains manual'
expect_has ' #237 → /implement-spec-split 237 --auto-land --parallel 2' \
  'offline new spec is direct' "$WORK/offline-dry.out"
expect_without '（新 worktree）' 'offline dry run omits Orca label' "$WORK/offline-dry.out"
expect_without 'max-workers' 'offline dry run does not set worker limit' "$MAX_LOG"

: > "$MAX_LOG"
run_launch "$WORK/offline-apply.out" --apply
expect_exit 2 "offline apply exits two"
expect_has '不在 Orca 里，无法自动启动。' 'offline apply explains failure' "$WORK/offline-apply.out.err"
expect_without 'max-workers' 'offline apply does not set worker limit' "$MAX_LOG"
orca_status_online

# --- --apply: every Spec is handed to Orca orchestration ----------------------
# A resumed Spec is dispatched into its existing worktree, a new Spec into a
# child worktree of the main one; both go through the public library with the
# wave's Run and the 编排 route's agent slot, and are reported started only
# once their claim carries a pid.
: > "$PIPELINE_LOG"; : > "$CLAIM_LOG"; : > "$MAX_LOG"

run_launch "$WORK/apply.out" --apply --apart 237:239 --only 222,237,999
expect_exit 0 "filtered apply succeeds"
expect_has '#999 已不可启动，跳过' 'unavailable only spec is skipped' "$WORK/apply.out"
expect_has '#222 已启动' 'visible resume is launched' "$WORK/apply.out"
expect_has "#237 已启动：${CREATED_237}（Run run_wave，dispatch ctx_237）" \
  'new spec is launched and the line names worktree, Run and dispatch' "$WORK/apply.out"
expect_has '已启动 2 份，跳过 1 份，失败 0 份。' 'apply summary is complete' "$WORK/apply.out"
expect_has 'Orca Run：run_wave' 'apply prints the wave Run' "$WORK/apply.out"
expect_has 'orca orchestration run-use --id run_wave' 'apply tells how to take the Run over' "$WORK/apply.out"
expect_has '4' 'max-workers receives worker total' "$MAX_LOG"
# The claim records name their cwd in the claim process's own spelling, which
# on Windows is the /c/ form git's native worktree report turns into -- one
# directory, three spellings (this test built /tmp/..., git reports C:/..., the
# claim answers /c/...). Every recorded claim cwd is therefore compared with
# the main worktree by file identity, not by spelling (票 #297).
claim_cwds=$(awk '/^claim$/{ getline; print; }' "$CLAIM_LOG" 2>/dev/null)
# The loop runs in this shell (the heredoc only redirects stdin, it does not
# isolate a subshell), so a mismatch sets a flag instead of exiting: a failed
# comparison must be recorded FAIL and the suite must go on to its summary
# (MAINTAINING 自测：每断言 record PASS/FAIL，套件跑完打印汇总).
claim_cwd_ok=1
[ -n "$claim_cwds" ] || claim_cwd_ok=0
while IFS= read -r recorded_cwd; do
  [ -d "$recorded_cwd" ] && [ "$recorded_cwd" -ef "$REPO" ] || { claim_cwd_ok=0; break; }
done <<CLAIM_CWDS
$claim_cwds
CLAIM_CWDS
if [ "$claim_cwd_ok" -eq 1 ]; then
  record PASS 'claim commands run in the main worktree'
else
  record FAIL 'claim commands run in the main worktree' "log=$(cat "$CLAIM_LOG" 2>/dev/null)"
fi
expect_before 'max-workers' 'orchestration run-create' 'max-workers runs before the wave Run is created' "$CALLS_VIEW"
expect_before 'orchestration run-create' 'worktree create' 'the wave Run exists before the first worktree is created' "$ORCA_VIEW"
expect_before 'orchestration run-create' 'orchestration worker-start' 'the wave Run exists before the first dispatch' "$ORCA_VIEW"
expect_dispatch_count 2 'both Specs are dispatched'
expect_arg_after '--parent-worktree' "path:$MAIN_WORKTREE_PATH" \
  'apply hangs the Spec worktree under the main worktree' "$ORCA_VIEW"
expect_arg_after '--worktree' "path:$WT222" 'the resumed Spec is dispatched into its own worktree' "$ORCA_VIEW"
expect_arg_after '--worktree' "path:$CREATED_237" 'the new Spec is dispatched into the worktree just created' "$ORCA_VIEW"
expect_arg_after '--agent' openclaude 'every dispatch names the 编排 route'"'"'s agent slot' "$ORCA_VIEW"
expect_arg_after '--run' run_wave 'every dispatch names the wave Run' "$ORCA_VIEW"
expect_without '--no-parent' 'apply never detaches the Spec worktree from its parent' "$ORCA_VIEW"
expect_without '--prompt' 'apply passes no prompt: the spec is a file' "$ORCA_VIEW"
expect_without 'agent launch' 'apply no longer starts sessions with agent launch' "$ORCA_VIEW"
expect_without '--model' 'the agent slot gets no model' "$ORCA_VIEW"
expect_without 'worktree rm' 'nothing is removed when every launch succeeds' "$ORCA_VIEW"
if [ "$(cat "$SPEC_COPY_DIR/spec-237.md" 2>/dev/null)" = '/implement-spec-split 237 --auto-land --parallel 2' ]; then
  record PASS 'the spec file is exactly the generated command, /implement-spec-split first'
else
  record FAIL 'the spec file is exactly the generated command, /implement-spec-split first' \
    "got [$(cat "$SPEC_COPY_DIR/spec-237.md" 2>/dev/null)]"
fi
if [ "$(cat "$SPEC_COPY_DIR/spec-222.md" 2>/dev/null)" = '/implement-spec-split 222 --auto-land --parallel 2' ]; then
  record PASS 'the resumed Spec gets the same kind of spec'
else
  record FAIL 'the resumed Spec gets the same kind of spec' "got [$(cat "$SPEC_COPY_DIR/spec-222.md" 2>/dev/null)]"
fi

if [ ! -e "$LOCK_DIR" ]; then
  record PASS 'apply releases the launch-wave repository lock'
else
  record FAIL 'apply releases the launch-wave repository lock'
fi
if node -e '
  const fs = require("fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  if (value.workers !== 4 || value.specs !== 2 || !Array.isArray(value.apart) ||
      value.apart.length !== 1 || value.apart[0] !== "237:239" ||
      value.run !== "run_wave" ||
      !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/.test(value.updated)) process.exit(1);
' "$LAUNCH_STATE_FILE"; then
  record PASS 'apply writes launch state with the wave Run'
else
  record FAIL 'apply writes launch state with the wave Run' "$(cat "$LAUNCH_STATE_FILE")"
fi

# Unattended landing is on by default (a), and the state knows no backend.
expect_has '--cmd-suffix' 'default apply passes a command suffix' "$PIPELINE_LOG"
expect_has '--auto-land' 'default apply suffix authorizes unattended landing' "$PIPELINE_LOG"
expect_without '--impl' 'default apply suffix names no backend' "$PIPELINE_LOG"
expect_without '"impl"' 'default apply state has no backend field' "$LAUNCH_STATE_FILE"
expect_without '"agent_model"' 'default apply state has no model field' "$LAUNCH_STATE_FILE"
cp "$LAUNCH_STATE_FILE" "$WORK/current-default-state.json"
OLD_LAUNCH_STATE_DIR=$WORK/old-launch-state
OLD_WORKER_STATE_DIR=$WORK/old-worker-state
mkdir -p "$OLD_LAUNCH_STATE_DIR" "$OLD_WORKER_STATE_DIR"
LAUNCH_SCRIPT_OVERRIDE=$OLD_SCRIPT
LAUNCH_STATE_DIR_OVERRIDE=$OLD_LAUNCH_STATE_DIR
LAUNCH_WORKER_STATE_DIR_OVERRIDE=$OLD_WORKER_STATE_DIR
export LAUNCH_SCRIPT_OVERRIDE LAUNCH_STATE_DIR_OVERRIDE LAUNCH_WORKER_STATE_DIR_OVERRIDE
run_launch "$WORK/old-default-apply.out" --apply --apart 237:239 \
  --only 222,237,999
unset LAUNCH_SCRIPT_OVERRIDE LAUNCH_STATE_DIR_OVERRIDE LAUNCH_WORKER_STATE_DIR_OVERRIDE
expect_exit 0 "pre-flash launch apply succeeds"
if node -e '
  const fs = require("fs");
  const read = (file) => {
    const value = JSON.parse(fs.readFileSync(file, "utf8"));
    delete value.auto_land;
    delete value.run;
    return JSON.stringify(value);
  };
  process.exit(
    read(process.argv[1]) === read(process.argv[2]) ? 0 : 1
  );
' "$WORK/current-default-state.json" "$OLD_LAUNCH_STATE_DIR/test__repo.json"; then
  record PASS 'default apply state matches pre-flash apart from auto_land and the Run'
else
  record FAIL 'default apply state matches pre-flash apart from auto_land and the Run' \
    "$(diff -u "$OLD_LAUNCH_STATE_DIR/test__repo.json" "$WORK/current-default-state.json" | tail -n 8)"
fi
expect_without '"flash"' 'default apply state omits flash fields' "$LAUNCH_STATE_FILE"
expect_without '"launch_agent"' 'default apply state omits session agent field' "$LAUNCH_STATE_FILE"

# The five Orca calls of a single-Spec apply, in order and with their
# arguments, on the unified call log: status, the worktree list, the wave Run,
# the child worktree, then the one dispatch with the spec file and Orca's wait.
rm -f "$LAUNCH_STATE_FILE"

run_launch "$WORK/apply-237.out" --apply --only 237
expect_exit 0 "single-spec apply succeeds"
expect_before 'status --json' 'worktree list --json' \
  'a single-Spec apply asks status before the worktree list' "$ORCA_VIEW"
expect_before 'worktree list --json' 'orchestration run-create' \
  'a single-Spec apply reads the list before it creates the Run' "$ORCA_VIEW"
expect_before 'orchestration run-create' 'worktree create --repo' \
  'a single-Spec apply creates the Run before the child worktree' "$ORCA_VIEW"
expect_before 'worktree create --repo' 'orchestration worker-start' \
  'a single-Spec apply creates the child worktree before the dispatch' "$ORCA_VIEW"
expect_count '' 5 'a single-Spec apply makes exactly these Orca calls' "$ORCA_VIEW"
expect_calls "$(printf '%s\n' \
  "$(call_line status --json)" \
  "$(call_line worktree list --json)" \
  "$(call_line orchestration run-create --objective "$WAVE_OBJECTIVE" --json)" \
  "$(call_line worktree create --repo "path:$MAIN_WORKTREE_PATH" --name spec-237 --branch spec-237 --base-branch origin/master --issue 237 --parent-worktree "path:$MAIN_WORKTREE_PATH" --json)" \
  "$(call_line orchestration worker-start --run run_wave --worktree "path:$(worktree_key "$CREATED_237")" --agent openclaude --spec-file "<dispatch>/spec-237.md" --json --timeout-ms 900000)")" \
  'a single-Spec apply makes exactly these Orca calls with these arguments'
expect_without 'terminal create' 'an apply with its own terminal identity opens no coordination terminal' "$ORCA_VIEW"
expect_without '--from' 'an apply with its own terminal identity passes no --from' "$ORCA_VIEW"

rm -f "$LAUNCH_STATE_FILE"
: > "$PIPELINE_LOG"
ISS_PIPELINE_STATUS_OVERRIDE=$BIN/fake-pipeline-dynamic
export ISS_PIPELINE_STATUS_OVERRIDE
run_launch "$WORK/default-dry.out"
expect_exit 0 "default dry run succeeds"
expect_has '--auto-land' \
  'default dry run authorizes unattended landing' "$PIPELINE_LOG"
expect_has " #222（恢复，原 worktree）→ /implement-spec-split 222 --auto-land --parallel 2" \
  'default dry run shows an authorized resume command' "$WORK/default-dry.out"
expect_has ' #237（新 worktree）→ /implement-spec-split 237 --auto-land --parallel 2' \
  'default dry run shows an authorized wave command' "$WORK/default-dry.out"

# The backend flags are gone: how a Spec is implemented is the route table's.
run_launch "$WORK/impl-rejected.out" --apply --impl agent --only 237
expect_exit 1 "--impl is refused"
expect_has '--impl was removed' '--impl refusal names the flag and the reason' \
  "$WORK/impl-rejected.out.err"
run_launch "$WORK/impl-codex-rejected.out" --impl codex
expect_exit 1 "--impl codex is refused too"
expect_has '--impl was removed' '--impl codex refusal names the flag' "$WORK/impl-codex-rejected.out.err"
run_launch "$WORK/agent-model-rejected.out" --apply --agent-model opus --only 237
expect_exit 1 "--agent-model is refused"
expect_has '--agent-model was removed' '--agent-model refusal names the flag and the reason' \
  "$WORK/agent-model-rejected.out.err"

# A state file from before 规格 #26 that names a backend is followed on
# everything else; its impl and agent_model are ignored, and --apply drops them.
rm -f "$LAUNCH_STATE_FILE"
cat > "$LAUNCH_STATE_FILE" <<'EOF'
{"workers":4,"specs":2,"apart":[],"impl":"agent","agent_model":"opus","auto_land":true,"updated":"2000-01-01T00:00:00Z"}
EOF
: > "$PIPELINE_LOG"; : > "$CLAIM_LOG"
LAUNCH_OMIT_WORKERS=1
export LAUNCH_OMIT_WORKERS
run_launch "$WORK/legacy-backend-next-wave.out" --next-wave --apply --only 237
expect_exit 0 "next wave from a state with impl and agent_model succeeds"
expect_has '#237 已启动' 'next wave from an old state launches the spec' "$WORK/legacy-backend-next-wave.out"
expect_has '--auto-land' 'old backend fields do not reach the command suffix' "$PIPELINE_LOG"
expect_without '--impl' 'old backend fields do not put a backend in the suffix' "$PIPELINE_LOG"
expect_without 'agent-model' 'old model field does not put a model in the suffix' "$PIPELINE_LOG"
expect_arg_after '--agent' openclaude 'old backend fields do not pick the agent: the 编排 route does' "$ORCA_VIEW"
if node -e '
  const fs = require("fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  if ("impl" in value || "agent_model" in value || value.auto_land !== true) process.exit(1);
' "$LAUNCH_STATE_FILE"; then
  record PASS 'apply rewrites the state without the old backend fields'
else
  record FAIL 'apply rewrites the state without the old backend fields' "$(cat "$LAUNCH_STATE_FILE")"
fi
unset LAUNCH_OMIT_WORKERS

# FLASH_ORCHESTRATOR records that a flash orchestrator launched the batch; the
# session it starts is the same openclaude worker the 编排 route names.
rm -f "$LAUNCH_STATE_FILE"
: > "$PIPELINE_LOG"
FLASH_ORCHESTRATOR=1
export FLASH_ORCHESTRATOR
run_launch "$WORK/flash-apply.out" --apply --only 237
expect_exit 0 "flash apply succeeds"
expect_arg_after '--agent' openclaude 'flash apply uses OpenClaude' "$ORCA_VIEW"
expect_has '#237 已启动' 'flash apply launches the spec' "$WORK/flash-apply.out"
expect_before 'status --json' 'orchestration run-create' \
  'flash apply asks status before the Run' "$ORCA_VIEW"
expect_before 'orchestration run-create' 'worktree create --repo' \
  'flash apply creates the Run before the child worktree' "$ORCA_VIEW"
expect_before 'worktree create --repo' 'orchestration worker-start' \
  'flash apply creates the child worktree before the dispatch' "$ORCA_VIEW"
expect_count '' 5 'flash apply makes exactly these Orca calls' "$ORCA_VIEW"
expect_calls "$(printf '%s\n' \
  "$(call_line status --json)" \
  "$(call_line worktree list --json)" \
  "$(call_line orchestration run-create --objective "$WAVE_OBJECTIVE" --json)" \
  "$(call_line worktree create --repo "path:$MAIN_WORKTREE_PATH" --name spec-237 --branch spec-237 --base-branch origin/master --issue 237 --parent-worktree "path:$MAIN_WORKTREE_PATH" --json)" \
  "$(call_line orchestration worker-start --run run_wave --worktree "path:$(worktree_key "$CREATED_237")" --agent openclaude --spec-file "<dispatch>/spec-237.md" --json --timeout-ms 900000)")" \
  'flash apply makes exactly these Orca calls with these arguments'
if node -e '
  const fs = require("fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  if (value.flash !== true || value.launch_agent !== "openclaude" ||
      "impl" in value || "agent_model" in value ||
      value.auto_land !== true || value.run !== "run_wave") process.exit(1);
' "$LAUNCH_STATE_FILE"; then
  record PASS 'flash apply records the session choice and the Run, no backend'
else
  record FAIL 'flash apply records the session choice and the Run, no backend' "$(cat "$LAUNCH_STATE_FILE")"
fi

: > "$CLAIM_LOG"
run_launch "$WORK/flash-resume.out" --apply --only 222
expect_exit 0 "flash resume succeeds"
expect_arg_after '--agent' openclaude 'flash resume uses OpenClaude' "$ORCA_VIEW"
expect_has "#222 已启动：${WT222}（Run run_wave，dispatch ctx_222）" \
  'flash resume dispatches into the reserve stdout path' "$WORK/flash-resume.out"
expect_before 'status --json' 'orchestration run-create' \
  'flash resume asks status before the Run' "$ORCA_VIEW"
expect_before 'orchestration run-create' 'orchestration worker-start' \
  'flash resume creates the Run before the dispatch' "$ORCA_VIEW"
expect_count '' 4 'flash resume makes exactly these Orca calls' "$ORCA_VIEW"
expect_calls "$(printf '%s\n' \
  "$(call_line status --json)" \
  "$(call_line worktree list --json)" \
  "$(call_line orchestration run-create --objective "$WAVE_OBJECTIVE" --json)" \
  "$(call_line orchestration worker-start --run run_wave --worktree "path:$(worktree_key "$WT222")" --agent openclaude --spec-file "<dispatch>/spec-222.md" --json --timeout-ms 900000)")" \
  'flash resume makes exactly these Orca calls with these arguments'

# A resumed Spec whose worktree Orca does not list is dispatched into it the
# same way: no terminal tab in the main worktree, no claude-flash command line.
: > "$CLAIM_LOG"
LAUNCH_PLAN_FILE_OVERRIDE=$FLASH_ONLY_INVISIBLE_PLAN
LAUNCH_PLAN_TEXT_FILE_OVERRIDE=$FLASH_ONLY_INVISIBLE_PLAN_TEXT
ISS_PIPELINE_STATUS_OVERRIDE=$BIN/fake-pipeline
export LAUNCH_PLAN_FILE_OVERRIDE LAUNCH_PLAN_TEXT_FILE_OVERRIDE
export ISS_PIPELINE_STATUS_OVERRIDE
run_launch "$WORK/flash-terminal.out" --apply --only 224
expect_exit 0 "flash invisible resume succeeds"
expect_has "#224 已启动：${WT224}（Run run_wave，dispatch ctx_224）" \
  'invisible resume is dispatched into its own worktree' "$WORK/flash-terminal.out"
expect_arg_after "--worktree" "path:$WT224" 'invisible resume names its worktree' "$ORCA_VIEW"
expect_arg_after '--agent' openclaude 'invisible resume uses OpenClaude' "$ORCA_VIEW"
expect_without 'terminal' 'invisible resume opens no terminal' "$ORCA_VIEW"
expect_without 'claude-flash' 'invisible resume builds no launcher command' "$ORCA_VIEW"
unset LAUNCH_PLAN_FILE_OVERRIDE LAUNCH_PLAN_TEXT_FILE_OVERRIDE
ISS_PIPELINE_STATUS_OVERRIDE=$BIN/fake-pipeline-dynamic
export ISS_PIPELINE_STATUS_OVERRIDE

# A non-flash session continues a flash batch from the recorded launch state.
unset FLASH_ORCHESTRATOR
: > "$PIPELINE_LOG"; : > "$CLAIM_LOG"
LAUNCH_OMIT_WORKERS=1
export LAUNCH_OMIT_WORKERS
run_launch "$WORK/flash-next-wave.out" --next-wave --apply --only 237
expect_exit 0 "flash next wave succeeds"
expect_has '#237 已启动' 'flash next wave starts a free spec' "$WORK/flash-next-wave.out"
expect_arg_after '--agent' openclaude 'flash next wave uses OpenClaude' "$ORCA_VIEW"
if node -e '
  const fs = require("fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  if (value.flash !== true || value.launch_agent !== "openclaude") process.exit(1);
' "$LAUNCH_STATE_FILE"; then
  record PASS 'flash next wave preserves the session choice'
else
  record FAIL 'flash next wave preserves the session choice' "$(cat "$LAUNCH_STATE_FILE")"
fi
unset LAUNCH_OMIT_WORKERS

# The 编排 route is read where the real table can be made to fail: no table
# script at all, a script that cannot answer, and a profile with no Orca slot
# are usage errors, and nothing is reserved or dispatched.
: > "$CLAIM_LOG"; : > "$MAX_LOG"
LAUNCH_WAVE_STAGE_ROUTE_OVERRIDE=$WORK/no-such-stage-route
export LAUNCH_WAVE_STAGE_ROUTE_OVERRIDE
run_launch "$WORK/route-missing.out" --apply --only 237
expect_exit 64 "a missing Stage route script exits 64"
expect_has 'could not read the 编排 route' 'a missing route script names the route' "$WORK/route-missing.out.err"
expect_without 'reserve' 'a missing route script claims nothing' "$CLAIM_LOG"
expect_without 'run-create' 'a missing route script creates no Run' "$ORCA_VIEW"
expect_without 'max-workers' 'a missing route script changes no worker limit' "$MAX_LOG"

cat > "$FAKE_STAGE_ROUTE" <<'EOF'
#!/usr/bin/env bash
case "${LAUNCH_FAKE_ROUTE_MODE:-}" in
  fail) echo "fake stage-route: cannot read the table" >&2; exit 65 ;;
  *) printf '%s\n' "${LAUNCH_FAKE_ROUTE_PROFILE:-claude-flash}" ;;
esac
EOF
chmod +x "$FAKE_STAGE_ROUTE"
LAUNCH_WAVE_STAGE_ROUTE_OVERRIDE=$FAKE_STAGE_ROUTE
LAUNCH_FAKE_ROUTE_MODE=fail
export LAUNCH_WAVE_STAGE_ROUTE_OVERRIDE LAUNCH_FAKE_ROUTE_MODE
run_launch "$WORK/route-fail.out" --apply --only 237
expect_exit 64 "a route table that cannot be read exits 64"
expect_has 'could not read the 编排 route' 'an unreadable table names the route' "$WORK/route-fail.out.err"
expect_has 'fake stage-route: cannot read the table' 'an unreadable table passes the table'"'"'s own message' \
  "$WORK/route-fail.out.err"
expect_without 'reserve' 'an unreadable table claims nothing' "$CLAIM_LOG"
expect_without 'worker-start' 'an unreadable table dispatches nothing' "$ORCA_VIEW"

unset LAUNCH_FAKE_ROUTE_MODE
LAUNCH_FAKE_ROUTE_PROFILE=codex-glm
export LAUNCH_FAKE_ROUTE_PROFILE
run_launch "$WORK/route-no-slot.out" --apply --only 237
expect_exit 64 "a route profile without an Orca agent slot exits 64"
expect_has 'codex-glm' 'a profile without a slot is named' "$WORK/route-no-slot.out.err"
expect_has 'no Orca agent slot' 'a profile without a slot says what is missing' "$WORK/route-no-slot.out.err"
expect_without 'reserve' 'a profile without a slot claims nothing' "$CLAIM_LOG"
expect_without 'worker-start' 'a profile without a slot dispatches nothing' "$ORCA_VIEW"

# The slot the launch state records is the one the route named, not a constant:
# with the fake table answering the claude profile, a flash batch continued by
# --next-wave (the state file still carries flash: true from the flash block
# above) records launch_agent "claude" and dispatches with --agent claude.
LAUNCH_FAKE_ROUTE_PROFILE=claude
export LAUNCH_FAKE_ROUTE_PROFILE

run_launch "$WORK/route-claude-slot.out" --next-wave --apply --only 237
expect_exit 0 "a 编排 route on the claude profile dispatches with the claude slot"
expect_arg_after '--agent' claude 'the dispatch carries the slot the route named' "$ORCA_VIEW"
if node -e '
  const fs = require("fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  if (value.flash !== true || value.launch_agent !== "claude") process.exit(1);
' "$LAUNCH_STATE_FILE"; then
  record PASS 'the launch state records the slot the route named, not a constant'
else
  record FAIL 'the launch state records the slot the route named, not a constant' "$(cat "$LAUNCH_STATE_FILE")"
fi

# With the real table (empty, so every stage on its default) the slot is
# openclaude: the 编排 route is locked to claude-flash.
unset LAUNCH_FAKE_ROUTE_PROFILE LAUNCH_WAVE_STAGE_ROUTE_OVERRIDE
orca_run_id run_route

run_launch "$WORK/route-real.out" --apply --only 237
expect_exit 0 "apply reads the real table's 编排 route"
expect_arg_after '--agent' openclaude "the real table's default 编排 route is openclaude" "$ORCA_VIEW"
expect_has 'Orca Run：run_route' 'the Run id comes from run-create' "$WORK/route-real.out"
orca_run_id run_wave

# A --apply that finds nothing to launch (the keeper asking for a Spec that is
# not launchable) creates no empty Run and keeps the recorded one.
: > "$CLAIM_LOG"
run_launch "$WORK/only-nothing.out" --apply --only 999
expect_exit 0 "apply with nothing to launch succeeds"
expect_has '#999 已不可启动，跳过' 'the unavailable Spec is reported' "$WORK/only-nothing.out"
expect_has '已启动 0 份，跳过 1 份，失败 0 份。' 'nothing launched is summarised' "$WORK/only-nothing.out"
expect_without 'Orca Run：' 'no Run is announced for nothing' "$WORK/only-nothing.out"
expect_without 'run-create' 'no Run is created for nothing' "$ORCA_VIEW"
expect_without 'reserve' 'nothing is reserved for nothing' "$CLAIM_LOG"
expect_has '"run": "run_route"' 'the recorded Run is kept' "$LAUNCH_STATE_FILE"

# Without the wave Run nothing is dispatched.
orca_run_create_fail_on
: > "$CLAIM_LOG"
run_launch "$WORK/run-create-failure.out" --apply --only 237
expect_exit 1 "a failing run-create exits one"
expect_has 'could not create the Orca Run' 'a failing run-create names the problem' \
  "$WORK/run-create-failure.out.err"
expect_has 'orca run-create failed' 'a failing run-create surfaces Orca'"'"'s message' \
  "$WORK/run-create-failure.out.err"
expect_without 'reserve' 'a failing run-create claims nothing' "$CLAIM_LOG"
expect_without 'worker-start' 'a failing run-create dispatches nothing' "$ORCA_VIEW"
orca_run_create_fail_off

# --auto-land is accepted as the default; --no-auto-land opts out (c).
rm -f "$LAUNCH_STATE_FILE"
: > "$PIPELINE_LOG"; : > "$CLAIM_LOG"
run_launch "$WORK/auto-land-apply.out" --apply --auto-land --only 237
expect_exit 0 "auto-land apply succeeds"
expect_has '#237 已启动' 'auto-land apply starts the spec' \
  "$WORK/auto-land-apply.out"
expect_has '--auto-land' 'auto-land apply passes the suffix' \
  "$PIPELINE_LOG"
if [ "$(cat "$SPEC_COPY_DIR/spec-237.md" 2>/dev/null)" = '/implement-spec-split 237 --auto-land --parallel 2' ]; then
  record PASS 'auto-land apply launches an authorized command'
else
  record FAIL 'auto-land apply launches an authorized command' "got [$(cat "$SPEC_COPY_DIR/spec-237.md" 2>/dev/null)]"
fi
if node -e '
  const fs = require("fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  if (value.auto_land !== true) process.exit(1);
' "$LAUNCH_STATE_FILE"; then
  record PASS 'auto-land apply records authorization'
else
  record FAIL 'auto-land apply records authorization'
fi

: > "$PIPELINE_LOG"; : > "$CLAIM_LOG"
LAUNCH_OMIT_WORKERS=1
export LAUNCH_OMIT_WORKERS
run_launch "$WORK/auto-land-next-wave.out" --next-wave --apply --only 237
expect_exit 0 "authorized next wave succeeds"
expect_has '#237 已启动' 'authorized next wave starts a free spec' \
  "$WORK/auto-land-next-wave.out"
expect_has '--auto-land' \
  'authorized next wave reuses the auto-land suffix' "$PIPELINE_LOG"
unset LAUNCH_OMIT_WORKERS

# The default --apply (no flag) also lands unattended.
: > "$PIPELINE_LOG"; : > "$CLAIM_LOG"
run_launch "$WORK/auto-land-default-apply.out" --apply --only 237
expect_exit 0 "default apply succeeds"
expect_has '#237 已启动' 'default apply starts the spec' \
  "$WORK/auto-land-default-apply.out"
expect_has '--auto-land' 'default apply passes the auto-land suffix' \
  "$PIPELINE_LOG"
if node -e '
  const fs = require("fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  if (value.auto_land !== true) process.exit(1);
' "$LAUNCH_STATE_FILE"; then
  record PASS 'default apply records authorization'
else
  record FAIL 'default apply records authorization'
fi

# --no-auto-land opts this batch out, and the state records false.
: > "$PIPELINE_LOG"; : > "$CLAIM_LOG"
run_launch "$WORK/no-auto-land-apply.out" --apply --no-auto-land --only 237
expect_exit 0 "no-auto-land apply succeeds"
expect_has '#237 已启动' 'no-auto-land apply starts the spec' \
  "$WORK/no-auto-land-apply.out"
expect_has '--cmd-suffix' 'no-auto-land apply still passes a suffix' "$PIPELINE_LOG"
expect_without '--auto-land' 'no-auto-land suffix omits auto-land' \
  "$PIPELINE_LOG"
if [ "$(cat "$SPEC_COPY_DIR/spec-237.md" 2>/dev/null)" = '/implement-spec-split 237 --parallel 2' ]; then
  record PASS 'no-auto-land apply launches a plain command'
else
  record FAIL 'no-auto-land apply launches a plain command' "got [$(cat "$SPEC_COPY_DIR/spec-237.md" 2>/dev/null)]"
fi
if node -e '
  const fs = require("fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  if (value.auto_land !== false) process.exit(1);
' "$LAUNCH_STATE_FILE"; then
  record PASS 'no-auto-land apply records false'
else
  record FAIL 'no-auto-land apply records false'
fi

: > "$PIPELINE_LOG"; : > "$CLAIM_LOG"
LAUNCH_OMIT_WORKERS=1
export LAUNCH_OMIT_WORKERS
run_launch "$WORK/no-auto-land-next-wave.out" --next-wave --apply --only 237
expect_exit 0 "no-auto-land next wave succeeds"
expect_without '--auto-land' 'no-auto-land next wave omits auto-land' "$PIPELINE_LOG"
if [ "$(cat "$SPEC_COPY_DIR/spec-237.md" 2>/dev/null)" = '/implement-spec-split 237 --parallel 2' ]; then
  record PASS 'no-auto-land next wave keeps the plain command'
else
  record FAIL 'no-auto-land next wave keeps the plain command' "got [$(cat "$SPEC_COPY_DIR/spec-237.md" 2>/dev/null)]"
fi
if node -e '
  const fs = require("fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  if (value.auto_land !== false) process.exit(1);
' "$LAUNCH_STATE_FILE"; then
  record PASS 'no-auto-land next wave keeps false'
else
  record FAIL 'no-auto-land next wave keeps false'
fi
unset LAUNCH_OMIT_WORKERS
unset ISS_PIPELINE_STATUS_OVERRIDE

# Old state files without the auto_land field are treated as authorized (d).
rm -f "$LAUNCH_STATE_FILE"
cat > "$LAUNCH_STATE_FILE" <<'EOF'
{"workers":4,"specs":2,"apart":[],"updated":"2000-01-01T00:00:00Z"}
EOF
: > "$PIPELINE_LOG"
LAUNCH_OMIT_WORKERS=1
export LAUNCH_OMIT_WORKERS
run_launch "$WORK/legacy-next-wave.out" --next-wave --apply
expect_exit 0 "legacy next wave succeeds"
expect_has '--auto-land' \
  'legacy state defaults to unattended landing' "$PIPELINE_LOG"
expect_has '#237 已启动' 'legacy state launches a spec' "$WORK/legacy-next-wave.out"
if node -e '
  const fs = require("fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  if (value.auto_land !== true) process.exit(1);
' "$LAUNCH_STATE_FILE"; then
  record PASS 'legacy next wave records authorization'
else
  record FAIL 'legacy next wave records authorization'
fi
unset LAUNCH_OMIT_WORKERS

# Invalid JSON state is unreadable, so it defaults to authorized (d): only a
# literal boolean false withholds unattended landing.
printf '%s\n' 'not json {' > "$LAUNCH_STATE_FILE"
: > "$PIPELINE_LOG"; : > "$CLAIM_LOG"
run_launch "$WORK/invalid-json-next-wave.out" --next-wave --apply --only 237
expect_exit 0 "invalid JSON state still runs the next wave"
expect_has '--auto-land' 'invalid JSON state defaults to unattended landing' \
  "$PIPELINE_LOG"

# A non-boolean auto_land does not withhold landing either.
cat > "$LAUNCH_STATE_FILE" <<'EOF'
{"workers":4,"specs":2,"apart":[],"auto_land":"false","updated":"2000-01-01T00:00:00Z"}
EOF
: > "$PIPELINE_LOG"; : > "$CLAIM_LOG"
run_launch "$WORK/string-false-next-wave.out" --next-wave --apply --only 237
expect_exit 0 "string false auto_land still runs the next wave"
expect_has '--auto-land' 'string "false" defaults to unattended landing' \
  "$PIPELINE_LOG"

# Numeric zero is not the literal boolean false, so it too allows landing.
cat > "$LAUNCH_STATE_FILE" <<'EOF'
{"workers":4,"specs":2,"apart":[],"auto_land":0,"updated":"2000-01-01T00:00:00Z"}
EOF
: > "$PIPELINE_LOG"; : > "$CLAIM_LOG"
run_launch "$WORK/zero-auto-land-next-wave.out" --next-wave --apply --only 237
expect_exit 0 "zero auto_land still runs the next wave"
expect_has '--auto-land' 'numeric zero defaults to unattended landing' \
  "$PIPELINE_LOG"

# Invalid flags are rejected (e).
run_launch "$WORK/next-wave-auto-land-conflict.out" --next-wave --auto-land
expect_exit 1 "next-wave auto-land flag is rejected"
expect_has '--auto-land and --no-auto-land are not valid with --next-wave' \
  'next-wave auto-land conflict explains the authorization path' \
  "$WORK/next-wave-auto-land-conflict.out.err"

run_launch "$WORK/next-wave-no-auto-land-conflict.out" --next-wave --no-auto-land
expect_exit 1 "next-wave no-auto-land flag is rejected"
expect_has '--auto-land and --no-auto-land are not valid with --next-wave' \
  'next-wave no-auto-land conflict explains the authorization path' \
  "$WORK/next-wave-no-auto-land-conflict.out.err"

ISS_CLAIM_WAIT_OVERRIDE=soon
export ISS_CLAIM_WAIT_OVERRIDE
run_launch "$WORK/claim-wait-word.out" --apply --only 237
expect_exit 1 "a word for ISS_CLAIM_WAIT is rejected"
expect_has 'ISS_CLAIM_WAIT must be a non-negative integer' 'a bad wait names the variable' \
  "$WORK/claim-wait-word.out.err"
unset ISS_CLAIM_WAIT_OVERRIDE

rm -f "$LAUNCH_STATE_FILE"
cat > "$LAUNCH_STATE_FILE" <<'EOF'
{"workers":7,"specs":3,"apart":["237:239"],"updated":"2000-01-01T00:00:00Z"}
EOF
: > "$PIPELINE_LOG"; : > "$CLAIM_LOG"; : > "$MAX_LOG"

LAUNCH_OMIT_WORKERS=1
export LAUNCH_OMIT_WORKERS
run_launch "$WORK/next-wave-state.out" --next-wave --apply
expect_exit 0 "next wave reads launch state successfully"
expect_has ' #222（中断，先恢复；--next-wave 不自动恢复）' \
  'next wave hints an interrupted spec' "$WORK/next-wave-state.out"
expect_has '#237 已启动' 'next wave starts a free first-wave spec' "$WORK/next-wave-state.out"
expect_has '已启动 1 份，跳过 0 份，失败 0 份。' \
  'next wave ignores interrupted specs in its summary' "$WORK/next-wave-state.out"
expect_without '--resume' 'next wave does not reserve interrupted specs' "$CLAIM_LOG"
expect_has '7' 'next wave uses workers from launch state' "$PIPELINE_LOG"
expect_has '3' 'next wave uses spec count from launch state' "$PIPELINE_LOG"
expect_has '237:239' 'next wave uses apart pairs from launch state' "$PIPELINE_LOG"
expect_has '7' 'next wave writes workers from launch state to max-workers' "$MAX_LOG"
if node -e '
  const fs = require("fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  if (value.workers !== 7 || value.specs !== 3 || value.apart[0] !== "237:239" ||
      value.updated === "2000-01-01T00:00:00Z") process.exit(1);
' "$LAUNCH_STATE_FILE"; then
  record PASS 'next wave refreshes launch state timestamp'
else
  record FAIL 'next wave refreshes launch state timestamp'
fi
unset LAUNCH_OMIT_WORKERS

rm -f "$LAUNCH_STATE_FILE" "$WORKER_STATE_DIR/max-workers"
printf '%s\n' 6 > "$WORKER_STATE_DIR/max-workers"
: > "$PIPELINE_LOG"; : > "$MAX_LOG"
LAUNCH_OMIT_WORKERS=1
export LAUNCH_OMIT_WORKERS
run_launch "$WORK/next-wave-max-workers.out" --next-wave --apply --only 237
expect_exit 0 "next wave falls back to the max-workers file"
expect_has '6' 'max-workers fallback is passed to pipeline' "$PIPELINE_LOG"
expect_has '6' 'max-workers fallback is persisted globally' "$MAX_LOG"
expect_has '"workers": 6' 'max-workers fallback is written to launch state' "$LAUNCH_STATE_FILE"
expect_has '--auto-land' \
  'missing state file defaults to unattended landing' "$PIPELINE_LOG"
unset LAUNCH_OMIT_WORKERS
rm -f "$WORKER_STATE_DIR/max-workers"

EMPTY_LAUNCH_STATE=$WORK/empty-launch-state
EMPTY_WORKER_STATE=$WORK/empty-worker-state
mkdir -p "$EMPTY_LAUNCH_STATE" "$EMPTY_WORKER_STATE"
LAUNCH_STATE_DIR_OVERRIDE=$EMPTY_LAUNCH_STATE
LAUNCH_WORKER_STATE_DIR_OVERRIDE=$EMPTY_WORKER_STATE
export LAUNCH_STATE_DIR_OVERRIDE LAUNCH_WORKER_STATE_DIR_OVERRIDE
LAUNCH_OMIT_WORKERS=1
export LAUNCH_OMIT_WORKERS
run_launch "$WORK/next-wave-no-workers.out" --next-wave --apply
expect_exit 1 "next wave without worker configuration fails"
expect_has 'no launch state or max-workers file' \
  'missing worker configuration asks for --workers' "$WORK/next-wave-no-workers.out.err"
unset LAUNCH_STATE_DIR_OVERRIDE LAUNCH_WORKER_STATE_DIR_OVERRIDE LAUNCH_OMIT_WORKERS

LAUNCH_PLAN_FILE_OVERRIDE=$RESUME_ONLY_PLAN
LAUNCH_PLAN_TEXT_FILE_OVERRIDE=$RESUME_ONLY_PLAN_TEXT
export LAUNCH_PLAN_FILE_OVERRIDE LAUNCH_PLAN_TEXT_FILE_OVERRIDE
cat > "$LAUNCH_STATE_FILE" <<'EOF'
{"workers":7,"specs":1,"apart":[],"updated":"2000-01-01T00:00:00Z"}
EOF
: > "$PIPELINE_LOG"; : > "$CLAIM_LOG"; : > "$MAX_LOG"
LAUNCH_OMIT_WORKERS=1
export LAUNCH_OMIT_WORKERS
run_launch "$WORK/next-wave-empty.out" --next-wave --apply
expect_exit 0 "next wave with nothing free exits zero"
expect_has '无可启动' 'next wave with nothing free says so' "$WORK/next-wave-empty.out"
expect_has ' #222（中断，先恢复；--next-wave 不自动恢复）' \
  'next wave with nothing free only hints interrupted work' "$WORK/next-wave-empty.out"
expect_without 'reserve' 'next wave with nothing free claims nothing' "$CLAIM_LOG"
expect_count '' 0 'next wave with nothing free launches nothing' "$ORCA_VIEW"
expect_without 'max-workers' 'next wave with nothing free does not set worker limit' "$MAX_LOG"
unset LAUNCH_OMIT_WORKERS

LAUNCH_PLAN_FILE_OVERRIDE=$CYCLE_PLAN
LAUNCH_PLAN_TEXT_FILE_OVERRIDE=$CYCLE_PLAN_TEXT
export LAUNCH_PLAN_FILE_OVERRIDE LAUNCH_PLAN_TEXT_FILE_OVERRIDE
: > "$PIPELINE_LOG"; : > "$CLAIM_LOG"; : > "$MAX_LOG"
run_launch "$WORK/next-wave-cycle.out" --next-wave --apply
expect_exit 2 "next wave refuses a dependency cycle"
expect_has '循环依赖：#222、#237，不自动启动。请运行 /find-next。' \
  'next wave cycle report names specs and next action' "$WORK/next-wave-cycle.out"
expect_without 'reserve' 'next wave cycle claims nothing' "$CLAIM_LOG"
expect_count '' 0 'next wave cycle launches nothing' "$ORCA_VIEW"
expect_without 'max-workers' 'next wave cycle does not set worker limit' "$MAX_LOG"
unset LAUNCH_PLAN_FILE_OVERRIDE LAUNCH_PLAN_TEXT_FILE_OVERRIDE

LOCK_READY=$WORK/occupied-lock.ready
(
  cd "$REPO" || exit 125
  bash "$ROOT/scripts/lock.sh" acquire launch-wave --scope repo --wait 0 --owner-pid "$$" &&
    : > "$LOCK_READY"
  while [ -e "$LOCK_DIR" ]; do sleep 1; done
) &
LOCK_HOLDER=$!
LOCK_WAIT_ROUNDS=0
while [ ! -e "$LOCK_READY" ] && [ "$LOCK_WAIT_ROUNDS" -lt 50 ]; do
  sleep 0.1
  LOCK_WAIT_ROUNDS=$((LOCK_WAIT_ROUNDS + 1))
done
[ -e "$LOCK_READY" ] || {
  printf '%s\n' 'could not occupy launch-wave lock' >&2
  exit 125
}
: > "$PIPELINE_LOG"; : > "$CLAIM_LOG"
run_launch "$WORK/occupied-launch.out" --apply --only 237
expect_exit 1 "occupied launch-wave lock fails"
expect_has 'could not acquire the launch-wave repository lock' \
  'occupied lock failure names launch-wave lock' "$WORK/occupied-launch.out.err"
expect_without '--json' 'occupied lock never calculates an order' "$PIPELINE_LOG"
expect_without 'reserve' 'occupied lock claims nothing' "$CLAIM_LOG"
expect_count '' 0 'occupied lock reaches no Orca' "$ORCA_VIEW"
(
  cd "$REPO" && bash "$ROOT/scripts/lock.sh" release launch-wave --scope repo --force
) >/dev/null 2>&1 || record FAIL 'test releases occupied launch-wave lock'
kill "$LOCK_HOLDER" >/dev/null 2>&1 || true
wait "$LOCK_HOLDER" 2>/dev/null || true
if [ ! -e "$LOCK_DIR" ]; then
  record PASS 'occupied lock test leaves no lock behind'
else
  record FAIL 'occupied lock test leaves no lock behind'
fi

: > "$CLAIM_LOG"
run_launch "$WORK/only-invisible.out" --apply --only 224
expect_exit 0 "apply with only an invisible resume succeeds"
expect_without '#224 已不可启动，跳过' \
  'invisible only resume is available with main worktree' "$WORK/only-invisible.out"
expect_has "#224 已启动：${WT224}（Run run_wave，dispatch ctx_224）" \
  'invisible resume is dispatched into its worktree' "$WORK/only-invisible.out"
expect_has '已启动 1 份，跳过 0 份，失败 0 份。' \
  'invisible only resume summary counts launch' "$WORK/only-invisible.out"
expect_has 'reserve' 'invisible resume is reserved' "$CLAIM_LOG"
expect_has '--resume' 'invisible resume reservation is resumed' "$CLAIM_LOG"
expect_arg_after "--worktree" "path:$WT224" 'the worktree path with spaces is one argument' "$ORCA_VIEW"
expect_before '--resume' 'orchestration worker-start' 'invisible resume claim runs before the dispatch' "$CALLS_VIEW"

# A dispatch Orca refuses is a failed launch: the reservation goes and the
# worktree this run created goes with its branch, so --only can be run again.
orca_dispatch_fail_on
: > "$CLAIM_LOG"
run_launch "$WORK/dispatch-failure.out" --apply --only 237
expect_exit 1 "Orca dispatch failure exits one"
expect_has '#237 启动失败：orca worker-start failed' \
  'dispatch failure surfaces first error line' "$WORK/dispatch-failure.out"
expect_has '已启动 0 份，跳过 0 份，失败 1 份。' \
  'dispatch failure summary counts failure' "$WORK/dispatch-failure.out"
expect_has 'release' 'dispatch failure releases claim' "$CLAIM_LOG"
expect_has '--force' 'dispatch failure forces claim release' "$CLAIM_LOG"
expect_arg_after '--worktree' "path:$CREATED_237" 'dispatch failure removes the worktree it created' \
  "$ORCA_VIEW"
expect_count 'worktree rm' 1 'dispatch failure removes the worktree it created' "$ORCA_VIEW"
expect_before 'orchestration worker-start' 'claim release' \
  'dispatch failure releases the claim after the refusal' "$CALLS_VIEW"
orca_dispatch_fail_off

# The same for a resumed Spec, except that its worktree holds earlier work
# and stays.
orca_dispatch_fail_on
: > "$CLAIM_LOG"
run_launch "$WORK/resume-dispatch-failure.out" --apply --only 222
expect_exit 1 "Orca dispatch failure on a resume exits one"
expect_has '#222 启动失败：orca worker-start failed' \
  'resume dispatch failure surfaces first error line' "$WORK/resume-dispatch-failure.out"
expect_has 'release' 'resume dispatch failure releases claim' "$CLAIM_LOG"
expect_without 'worktree rm' 'resume dispatch failure keeps the worktree' "$ORCA_VIEW"
orca_dispatch_fail_off

orca_list "$ORCA_LIST_NO_MAIN"
: > "$CLAIM_LOG"
LAUNCH_PLAN_FILE_OVERRIDE=$ONLY_INVISIBLE_PLAN
LAUNCH_PLAN_TEXT_FILE_OVERRIDE=$ONLY_INVISIBLE_PLAN_TEXT
export LAUNCH_PLAN_FILE_OVERRIDE LAUNCH_PLAN_TEXT_FILE_OVERRIDE
: > "$CLAIM_LOG"
run_launch "$WORK/invisible-without-main-dry.out"
expect_exit 0 "invisible resume without main worktree dry run succeeds"
expect_plan_has "$WORK/invisible-without-main-dry.out" " #224（恢复，worktree 不在 Orca 列表里，需手动）→ cd $WT224 后运行 /implement-spec-split 224 --auto-land --parallel 2" \
  'invisible resume without main worktree dry run stays manual'
expect_without 'reserve' 'dry run without main worktree makes no claim' "$CLAIM_LOG"
expect_without 'worker-start' 'dry run without main worktree dispatches nothing' "$ORCA_VIEW"

: > "$CLAIM_LOG"
run_launch "$WORK/invisible-without-main.out" --apply
expect_exit 0 "invisible resume without main worktree remains manual"
expect_plan_has "$WORK/invisible-without-main.out" " #224（恢复，worktree 不在 Orca 列表里，需手动）→ cd $WT224 后运行 /implement-spec-split 224 --auto-land --parallel 2" \
  'invisible resume without main worktree stays manual'
expect_has '已启动 0 份，跳过 1 份，失败 0 份。' \
  'manual invisible resume summary counts skip' "$WORK/invisible-without-main.out"
expect_without 'reserve' 'manual invisible resume is not claimed' "$CLAIM_LOG"
expect_without 'worker-start' 'manual invisible resume is not dispatched' "$ORCA_VIEW"
unset LAUNCH_PLAN_FILE_OVERRIDE LAUNCH_PLAN_TEXT_FILE_OVERRIDE

: > "$CLAIM_LOG"
run_launch "$WORK/only-invisible.out" --apply --only 224
expect_exit 0 "invisible resume without main worktree succeeds as a skip"
expect_count '#224 已不可启动，跳过' 1 \
  'invisible resume without main worktree is reported once' "$WORK/only-invisible.out"
expect_has '已启动 0 份，跳过 1 份，失败 0 份。' \
  'invisible resume without main worktree is skipped once' "$WORK/only-invisible.out"
expect_without 'reserve' 'invisible resume without main worktree is not claimed' "$CLAIM_LOG"
expect_without 'worker-start' 'invisible resume without main worktree is not dispatched' "$ORCA_VIEW"
orca_list "$ORCA_LIST"

LAUNCH_CLAIM_FAIL_FRESH=237
export LAUNCH_CLAIM_FAIL_FRESH
: > "$CLAIM_LOG"
run_launch "$WORK/reserve-conflict.out" --apply --only 237
expect_exit 0 "reserve conflict skips without failure"
expect_has '#237 已被其他会话领取：active spec-237 held elsewhere' \
  'reserve conflict prints claim status' "$WORK/reserve-conflict.out"
expect_has '已启动 0 份，跳过 1 份，失败 0 份。' \
  'reserve conflict summary counts skip' "$WORK/reserve-conflict.out"
expect_without 'worker-start' 'reserve conflict does not dispatch' "$ORCA_VIEW"
unset LAUNCH_CLAIM_FAIL_FRESH

orca_create_fail_on
orca_create_branch_on
: > "$CLAIM_LOG"
run_launch "$WORK/create-failure.out" --apply --only 237
expect_exit 1 "Orca create failure exits one"
expect_has '#237 启动失败：orca create failed' 'create failure surfaces first error line' "$WORK/create-failure.out"
expect_has '已启动 0 份，跳过 0 份，失败 1 份。' 'create failure summary counts failure' "$WORK/create-failure.out"
expect_has 'release' 'create failure releases claim' "$CLAIM_LOG"
expect_without 'worker-start' 'create failure dispatches nothing' "$ORCA_VIEW"
if git -C "$REPO" show-ref --verify --quiet refs/heads/spec-237; then
  record FAIL 'unused empty branch is deleted'
else
  record PASS 'unused empty branch is deleted'
fi
orca_create_fail_off
orca_create_branch_off

LAUNCH_CLAIM_FAIL_RESUME=222
export LAUNCH_CLAIM_FAIL_RESUME
: > "$CLAIM_LOG"
run_launch "$WORK/resume-conflict.out" --apply --only 222
expect_exit 0 "resume conflict skips without failure"
expect_has '#222 恢复领取失败：interrupted spec-222 changed state' \
  'resume conflict explains claim status' "$WORK/resume-conflict.out"
expect_has '已启动 0 份，跳过 1 份，失败 0 份。' \
  'resume conflict summary counts skip' "$WORK/resume-conflict.out"
expect_without 'worker-start' 'resume conflict does not dispatch' "$ORCA_VIEW"
unset LAUNCH_CLAIM_FAIL_RESUME


LAUNCH_REPO_OVERRIDE=other/repo run_launch "$WORK/mismatch.out" --apply
expect_exit 1 "repo that is not this checkout's origin is refused"
expect_has 'does not match' 'mismatch names the problem' "$WORK/mismatch.out.err"
expect_count '' 0 'mismatch never calls Orca' "$ORCA_VIEW"
unset LAUNCH_REPO_OVERRIDE

# --- waiting for the claim ------------------------------------------------------
# The reservation launch-wave writes is not a claim: a Spec is 已启动 only once
# its claim record carries a pid. With none, the wait runs out and the terminal
# decides. Here the terminal says nothing (running, empty screen and preview),
# which cannot be read as "not started": the Spec parks, nothing is stopped or
# redispatched, the reservation is left to expire, and the line says how to
# restart.
LAUNCH_CLAIM_UNCLAIMED=237
export LAUNCH_CLAIM_UNCLAIMED
: > "$CLAIM_LOG"
run_launch "$WORK/unclaimed-parks.out" --apply --only 237
expect_exit 1 "an unclaimed Spec whose terminal says nothing parks"
expect_without '#237 已启动' 'a Spec with only a reservation is not reported started' "$WORK/unclaimed-parks.out"
expect_has '#237 停车：判断不了（终端 screen/running：无内容）；Run run_wave，dispatch ctx_237。' \
  'the park line carries the verdict, the Run and the dispatch' "$WORK/unclaimed-parks.out"
expect_has "重新启动：确认该终端已停后 cd $CREATED_237 运行 claude-flash '/implement-spec-split 237 --auto-land --parallel 2'，或等预留到期后运行 launch-wave.sh --repo test/repo --only 237 --apply" \
  'the park tells how to restart, with the command' "$WORK/unclaimed-parks.out"
expect_has '已启动 0 份，跳过 0 份，失败 1 份。' 'a parked Spec counts as failed' "$WORK/unclaimed-parks.out"
expect_before 'orchestration worker-start' 'terminal read' 'the terminal is read only after the dispatch, when the wait runs out' "$ORCA_VIEW"
expect_before 'terminal read' 'terminal show' 'an empty screen is followed by the preview' "$ORCA_VIEW"
expect_without 'worker-stop' '判断不了 does not stop the session' "$ORCA_VIEW"
expect_without '--retry-of' '判断不了 does not redispatch' "$ORCA_VIEW"
expect_without 'release' '判断不了 leaves the reservation to expire' "$CLAIM_LOG"
expect_has 'status' 'the claim is read while waiting' "$CLAIM_LOG"

# The restart line names the launcher of the 编排 route's profile, not a
# constant: with the fake table answering claude, it is claude that is named,
# and the dispatch went to the claude slot.
LAUNCH_WAVE_STAGE_ROUTE_OVERRIDE=$FAKE_STAGE_ROUTE
LAUNCH_FAKE_ROUTE_PROFILE=claude
export LAUNCH_WAVE_STAGE_ROUTE_OVERRIDE LAUNCH_FAKE_ROUTE_PROFILE
: > "$CLAIM_LOG"
run_launch "$WORK/unclaimed-parks-claude.out" --apply --only 237
expect_exit 1 "an unclaimed Spec whose terminal says nothing parks on the claude profile too"
expect_has "重新启动：确认该终端已停后 cd $CREATED_237 运行 claude '/implement-spec-split 237 --auto-land --parallel 2'，或等预留到期后运行 launch-wave.sh --repo test/repo --only 237 --apply" \
  'the park names the route profile launcher, not a constant' "$WORK/unclaimed-parks-claude.out"
expect_arg_after '--agent' claude 'the dispatch went to the slot the route named' "$ORCA_VIEW"
unset LAUNCH_WAVE_STAGE_ROUTE_OVERRIDE LAUNCH_FAKE_ROUTE_PROFILE

# The claim appearing during the wait (pid non-empty) is what reports 已启动.
ISS_CLAIM_WAIT_OVERRIDE=1
export ISS_CLAIM_WAIT_OVERRIDE
LAUNCH_CLAIM_UNCLAIMED='237'
orca_marks_claim_on
orca_screen "$SCREEN_WORKING"
export LAUNCH_CLAIM_UNCLAIMED
: > "$CLAIM_LOG"
run_launch "$WORK/claim-later.out" --apply --only 237
expect_exit 0 "a Spec that claims during the extended wait starts"
expect_has '#237 尚未认领但终端在动' 'a working terminal extends the wait' "$WORK/claim-later.out"
expect_has "#237 已启动：${CREATED_237}（Run run_wave，dispatch ctx_237）" \
  'the Spec is started once its pid is there' "$WORK/claim-later.out"
expect_has '已启动 1 份，跳过 0 份，失败 0 份。' 'a late claim counts as started' "$WORK/claim-later.out"
expect_without 'worker-stop' 'a working session is not stopped' "$ORCA_VIEW"
expect_without '--retry-of' 'a working session is not redispatched' "$ORCA_VIEW"
unset ISS_CLAIM_WAIT_OVERRIDE
orca_marks_claim_off
orca_screen_clear

# An interrupted record that still carries a positive pid did claim: a session
# that claimed and then died reads started, exactly as before the state model
# (票 #243).
LAUNCH_CLAIM_UNCLAIMED=
LAUNCH_CLAIM_INTERRUPTED=237
export LAUNCH_CLAIM_UNCLAIMED LAUNCH_CLAIM_INTERRUPTED
: > "$CLAIM_LOG"
run_launch "$WORK/interrupted-started.out" --apply --only 237
expect_exit 0 "an interrupted claim with a pid starts"
expect_has "#237 已启动：${CREATED_237}（Run run_wave，dispatch ctx_237）" \
  'the interrupted record with a pid reads started' "$WORK/interrupted-started.out"
expect_has '已启动 1 份，跳过 0 份，失败 0 份。' 'the interrupted claim counts as started' "$WORK/interrupted-started.out"
expect_without 'worker-stop' 'an interrupted claim is not stopped' "$ORCA_VIEW"
unset LAUNCH_CLAIM_INTERRUPTED
LAUNCH_CLAIM_UNCLAIMED=237
export LAUNCH_CLAIM_UNCLAIMED

# --- the wait runs out: not started -> stop, retry once -------------------------
# The process exited (the read is empty and only the preview is left): the
# dispatch is stopped and retried with --task and --retry-of into the same
# worktree; when the retry claims, the Spec is started.
orca_screen "$SCREEN_EXITED"
orca_show "$SHOW_EXITED"
orca_marks_claim_on
: > "$CLAIM_LOG"
run_launch "$WORK/not-started-retry.out" --apply --only 237
expect_exit 0 "a session that exited is stopped and retried"
expect_has '#237 没开始（preview/exited：Claude Code v2.1.309 / Invalid API key · please run /login / allan716@mini6 spec-237 %），已停掉并重派一次（dispatch ctx_237_r）。' \
  'the retry line carries what the terminal showed and the new dispatch' "$WORK/not-started-retry.out"
expect_has "#237 已启动：${CREATED_237}（Run run_wave，dispatch ctx_237_r）" \
  'the retry claiming starts the Spec under the new dispatch' "$WORK/not-started-retry.out"
expect_has '已启动 1 份，跳过 0 份，失败 0 份。' 'a successful retry counts as started' "$WORK/not-started-retry.out"
expect_before 'orchestration worker-start' 'orchestration worker-stop' 'the first dispatch is stopped before the retry' "$ORCA_VIEW"
expect_before 'orchestration worker-stop' '--retry-of' 'the retry follows the stop' "$ORCA_VIEW"
expect_arg_after '--dispatch' ctx_237 'the stop names the first dispatch' "$ORCA_VIEW"
expect_count '' 9 'a retry makes exactly these Orca calls' "$ORCA_VIEW"
expect_calls "$(printf '%s\n' \
  "$(call_line status --json)" \
  "$(call_line worktree list --json)" \
  "$(call_line orchestration run-create --objective "$WAVE_OBJECTIVE" --json)" \
  "$(call_line worktree create --repo "path:$MAIN_WORKTREE_PATH" --name spec-237 --branch spec-237 --base-branch origin/master --issue 237 --parent-worktree "path:$MAIN_WORKTREE_PATH" --json)" \
  "$(call_line orchestration worker-start --run run_wave --worktree "path:$(worktree_key "$CREATED_237")" --agent openclaude --spec-file "<dispatch>/spec-237.md" --json --timeout-ms 900000)" \
  "$(call_line terminal read --terminal term_237 --screen --json)" \
  "$(call_line terminal show --terminal term_237 --json)" \
  "$(call_line orchestration worker-stop --dispatch ctx_237 --json)" \
  "$(call_line orchestration worker-start --run run_wave --worktree "path:$(worktree_key "$CREATED_237")" --agent openclaude --task task_237 --retry-of ctx_237 --json --timeout-ms 900000)")" \
  'a retry makes exactly these Orca calls with these arguments'
expect_without 'release' 'a retry keeps the reservation' "$CLAIM_LOG"
orca_screen_clear
orca_show_clear
orca_marks_claim_off

# A TUI that is up without the spec typed into it is "not started" too: stop,
# then retry.
orca_screen "$SCREEN_IDLE"
orca_marks_claim_on

run_launch "$WORK/idle-retry.out" --apply --only 237
expect_exit 0 "an idle TUI without the spec is stopped and retried"
expect_has '#237 没开始（screen/running' 'the retry line says the screen was read' "$WORK/idle-retry.out"
expect_has '#237 已启动' 'the retry claims and starts' "$WORK/idle-retry.out"
expect_before 'orchestration worker-stop' '--retry-of' 'the idle session is stopped before the retry' "$ORCA_VIEW"
orca_screen_clear
orca_marks_claim_off

# The welcome box of an idle TUI carries a ✳ of its own: that is still a TUI
# without the spec, so "not started" (stop, retry), never "working" (wait).
orca_screen "$SCREEN_IDLE_SPARK"
orca_marks_claim_on

run_launch "$WORK/idle-spark-retry.out" --apply --only 237
expect_exit 0 "an idle TUI whose welcome box shows a ✳ is stopped and retried, not waited for"
expect_has '#237 没开始（screen/running：' 'the ✳ welcome box is read as not started' "$WORK/idle-spark-retry.out"
expect_has '✳ Welcome back' 'the retry line names the welcome box that was read' "$WORK/idle-spark-retry.out"
expect_has "#237 已启动：${CREATED_237}（Run run_wave，dispatch ctx_237_r）" \
  'the retry of the ✳ welcome box claims and starts' "$WORK/idle-spark-retry.out"
expect_before 'orchestration worker-stop' '--retry-of' 'the ✳ welcome box session is stopped before the retry' "$ORCA_VIEW"
expect_count 'orchestration worker-stop' 1 'a ✳ alone never extends the wait: one stop, one retry' "$ORCA_VIEW"
expect_has '已启动 1 份，跳过 0 份，失败 0 份。' 'a ✳ welcome box ends as started, not skipped' "$WORK/idle-spark-retry.out"
expect_without '终端在动' 'a ✳ alone is not reported as work' "$WORK/idle-spark-retry.out"
orca_screen_clear
orca_marks_claim_off

# Stopping is only done when Orca can prove the agent stopped: a stop that
# cannot (stop_unknown) parks instead of retrying.
orca_screen "$SCREEN_IDLE"
orca_stop_fail_on
: > "$CLAIM_LOG"
run_launch "$WORK/stop-unknown.out" --apply --only 237
expect_exit 1 "a stop Orca cannot confirm parks"
expect_has '#237 停车：要重派但无法确认原会话已停（worker-stop：stop_unknown: cannot prove the agent stopped；终端 screen/running' \
  'the park line carries the stop failure with Orca'"'"'s error code' "$WORK/stop-unknown.out"
expect_without '--retry-of' 'no retry without a confirmed stop' "$ORCA_VIEW"
expect_without 'release' 'the reservation is left alone' "$CLAIM_LOG"
orca_screen_clear
orca_stop_fail_off

# The retry failing to dispatch at all parks too: the first session was
# stopped, so the reservation is released and --only can be run again at once.
orca_screen "$SCREEN_IDLE"
orca_retry_fail_on
: > "$CLAIM_LOG"
run_launch "$WORK/retry-fails.out" --apply --only 237
expect_exit 1 "a retry Orca refuses parks"
expect_has '#237 停车：确认没开始（终端 screen/running' 'the park line says what was seen' "$WORK/retry-fails.out"
expect_has '停掉后重派失败：orca retry failed' 'the park line carries the retry failure' "$WORK/retry-fails.out"
expect_has '重新启动：launch-wave.sh --repo test/repo --only 237 --apply' \
  'a parked retry failure says to run --only again' "$WORK/retry-fails.out"
expect_has 'release' 'a parked retry failure releases the reservation' "$CLAIM_LOG"
expect_before 'orchestration worker-stop' '--retry-of' 'the retry came after the stop' "$ORCA_VIEW"
expect_has '已启动 0 份，跳过 0 份，失败 1 份。' 'the retry failure counts as failed' "$WORK/retry-fails.out"
orca_screen_clear
orca_retry_fail_off

# --- the retry does not claim either -> parked -----------------------------------
orca_screen "$SCREEN_EXITED"
orca_show "$SHOW_EXITED"
: > "$CLAIM_LOG"
run_launch "$WORK/retry-unclaimed.out" --apply --only 237
expect_exit 1 "a retry that does not claim parks"
expect_has '#237 停车：重派后仍未认领（终端 preview/exited：Claude Code v2.1.309 / Invalid API key · please run /login / allan716@mini6 spec-237 %）；Run run_wave，dispatch ctx_237_r。' \
  'the park line names the retry dispatch and what it showed' "$WORK/retry-unclaimed.out"
expect_has '重新启动：launch-wave.sh --repo test/repo --only 237 --apply' \
  'a parked exited retry says to run --only again' "$WORK/retry-unclaimed.out"
expect_has 'release' 'a parked exited retry releases the reservation' "$CLAIM_LOG"
expect_retry_count 1 'the retry happens once only'
expect_count 'orchestration worker-stop' 1 'only the first dispatch is stopped' "$ORCA_VIEW"
expect_has '已启动 0 份，跳过 0 份，失败 1 份。' 'the parked retry counts as failed' "$WORK/retry-unclaimed.out"
orca_screen_clear
orca_show_clear

# A retry that sits idle too (a TUI up without the spec) gets what the first
# dispatch got, on the same evidence: stopped, then parked, the reservation
# released so that --only runs again at once and no idle TUI is left behind.
orca_screen "$SCREEN_IDLE"
orca_retry_screen "$SCREEN_IDLE"
: > "$CLAIM_LOG"
run_launch "$WORK/retry-idle-stopped.out" --apply --only 237
expect_exit 1 "a retry that sits idle is stopped and parked"
expect_has '#237 没开始（screen/running' 'the first dispatch was read as not started and retried' "$WORK/retry-idle-stopped.out"
expect_has '#237 停车：重派后仍没开始，已停掉（终端 screen/running：' \
  'the park line says the idle retry was stopped' "$WORK/retry-idle-stopped.out"
expect_has '；Run run_wave，dispatch ctx_237_r。' 'the park line names the retry dispatch' "$WORK/retry-idle-stopped.out"
expect_has '重新启动：launch-wave.sh --repo test/repo --only 237 --apply' \
  'a stopped idle retry says to run --only again' "$WORK/retry-idle-stopped.out"
expect_has 'release' 'a stopped idle retry releases the reservation' "$CLAIM_LOG"
expect_retry_count 1 'there is still only one retry'
expect_count 'orchestration worker-stop' 2 'the retry is stopped after the first dispatch was' "$ORCA_VIEW"
expect_arg_after '--dispatch' ctx_237_r 'the second stop names the retry dispatch' "$ORCA_VIEW"
expect_arg_after '--terminal' term_237_r 'the retry terminal is what was read the second time' "$ORCA_VIEW"
expect_has '已启动 0 份，跳过 0 份，失败 1 份。' 'the stopped idle retry counts as failed' "$WORK/retry-idle-stopped.out"
orca_screen_clear
orca_retry_screen_clear

# Orca refusing that stop (stop_unknown) leaves the retry's session and the
# reservation as they are, like any park that cannot prove a stop: the restart
# line asks for the terminal to be stopped by hand first.
orca_screen "$SCREEN_IDLE"
orca_retry_screen "$SCREEN_IDLE"
orca_stop_fail_retry_on
: > "$CLAIM_LOG"
run_launch "$WORK/retry-idle-stop-refused.out" --apply --only 237
expect_exit 1 "a retry that sits idle and cannot be stopped is parked"
expect_has '#237 停车：重派后仍没开始，要停掉但无法确认原会话已停（worker-stop：stop_unknown: cannot prove the agent stopped；终端 screen/running' \
  'the park line carries the refused stop with Orca'"'"'s error code' "$WORK/retry-idle-stop-refused.out"
expect_has "重新启动：确认该终端已停后 cd $CREATED_237 运行 claude-flash '/implement-spec-split 237 --auto-land --parallel 2'，或等预留到期后运行 launch-wave.sh --repo test/repo --only 237 --apply" \
  'an unstopped idle retry asks for the terminal to be stopped by hand first' "$WORK/retry-idle-stop-refused.out"
expect_without 'release' 'an unstopped idle retry keeps the reservation' "$CLAIM_LOG"
expect_retry_count 1 'there is still only one retry'
expect_count 'orchestration worker-stop' 2 'the retry was tried to be stopped once' "$ORCA_VIEW"
expect_has '已启动 0 份，跳过 0 份，失败 1 份。' 'the unstopped idle retry counts as failed' "$WORK/retry-idle-stop-refused.out"
orca_screen_clear
orca_retry_screen_clear
orca_stop_fail_retry_off

# --- the retry's terminal is working -> the same extended wait, the same report ---
# "Still not claimed after the retry" parks only a retry that did not start
# either. A retry whose terminal shows work is waited for like the first
# dispatch was, and at the reservation's cap it is reported and counted as
# skipped: never parked, never stopped a second time, its reservation kept.
LAUNCH_CLAIM_HANDOFF_LEFT=0
orca_screen "$SCREEN_EXITED"
orca_show "$SHOW_EXITED"
orca_retry_screen "$SCREEN_WORKING"
export LAUNCH_CLAIM_HANDOFF_LEFT
: > "$CLAIM_LOG"
run_launch "$WORK/retry-working.out" --apply --only 237
expect_exit 0 "a retry whose terminal is working is reported at the cap, not parked"
expect_has '#237 没开始（preview/exited' 'the first dispatch was read as not started and retried' "$WORK/retry-working.out"
expect_has '#237 仍未认领（终端在动，已等到预留到期）：screen/running：' \
  'the retry is reported the way a working first dispatch is' "$WORK/retry-working.out"
expect_has '；Run run_wave，dispatch ctx_237_r。不重派。' 'the report names the retry dispatch and says 不重派' "$WORK/retry-working.out"
expect_has '已启动 0 份，跳过 1 份，失败 0 份。' 'a working retry counts as skipped, not failed' "$WORK/retry-working.out"
expect_without '#237 停车' 'a working retry is not parked' "$WORK/retry-working.out"
expect_without '重新启动' 'a working retry prints no restart command' "$WORK/retry-working.out"
expect_count 'orchestration worker-stop' 1 'the working retry is not stopped a second time' "$ORCA_VIEW"
expect_retry_count 1 'there is still only one retry'
expect_before 'orchestration worker-stop' '--retry-of' 'the stop came before the retry' "$ORCA_VIEW"
expect_arg_after '--terminal' term_237_r 'the retry terminal is what was read the second time' "$ORCA_VIEW"
expect_without 'release' 'a working retry keeps the reservation' "$CLAIM_LOG"
unset LAUNCH_CLAIM_HANDOFF_LEFT
orca_screen_clear
orca_show_clear
orca_retry_screen_clear

# --- the wait runs out: working -> extend, never redispatch ---------------------
# A working terminal whose reservation has already expired is at the cap: the
# Spec is reported, not redispatched, and the run does not fail on it.
LAUNCH_CLAIM_HANDOFF_LEFT=0
orca_screen "$SCREEN_WORKING"
export LAUNCH_CLAIM_HANDOFF_LEFT
: > "$CLAIM_LOG"
run_launch "$WORK/moving-at-cap.out" --apply --only 237
expect_exit 0 "a working terminal at the reservation's cap is reported, not failed"
expect_has '#237 仍未认领（终端在动，已等到预留到期）：screen/running：⏺ Skill(implement-spec-split) / ⎿  Successfully loaded skill / ✳ Reading SKILL.md…；Run run_wave，dispatch ctx_237。不重派。' \
  'the report carries what the terminal showed and says 不重派' "$WORK/moving-at-cap.out"
expect_has '已启动 0 份，跳过 1 份，失败 0 份。' 'a Spec still starting at the cap counts as skipped' "$WORK/moving-at-cap.out"
expect_without '#237 已启动' 'a working but unclaimed Spec is not 已启动' "$WORK/moving-at-cap.out"
expect_without 'worker-stop' 'a working session is not stopped' "$ORCA_VIEW"
expect_without '--retry-of' 'a working session is not redispatched' "$ORCA_VIEW"
expect_without 'release' 'a working session keeps its reservation' "$CLAIM_LOG"
unset LAUNCH_CLAIM_HANDOFF_LEFT
orca_screen_clear

# A submitted prompt without any answer yet is neither working nor provably
# not started: it parks.
orca_screen "$SCREEN_SUBMITTED"

run_launch "$WORK/submitted-parks.out" --apply --only 237
expect_exit 1 "a submitted prompt without output parks"
expect_has '#237 停车：判断不了（终端 screen/running' 'the park line says it could not tell' "$WORK/submitted-parks.out"
expect_without 'worker-stop' 'an unanswered prompt is not stopped' "$ORCA_VIEW"
orca_screen_clear

# A spec that was typed with nothing but a spinner since: the spinner is not
# work (an idle TUI's welcome box shows one too), and the spec on screen rules
# out "not started", so this is "cannot tell" and parks, leaving the session
# alone.
orca_screen "$SCREEN_SPINNER_ONLY"
: > "$CLAIM_LOG"
run_launch "$WORK/spinner-only-parks.out" --apply --only 237
expect_exit 1 "a typed spec with only a spinner parks as cannot tell"
expect_has '#237 停车：判断不了（终端 screen/running：❯ /implement-spec-split 237 --auto-land --parallel 2 / ✳ Loading…）' \
  'the park line carries the spinner that was read' "$WORK/spinner-only-parks.out"
expect_without 'worker-stop' 'a spinner-only session is not stopped' "$ORCA_VIEW"
expect_without '--retry-of' 'a spinner-only session is not redispatched' "$ORCA_VIEW"
expect_without 'release' 'a spinner-only session keeps its reservation' "$CLAIM_LOG"
expect_without '终端在动' 'a spinner alone is not called work' "$WORK/spinner-only-parks.out"
orca_screen_clear

# A terminal Orca cannot read is not read as "not started" either.
orca_read_fail_on

run_launch "$WORK/read-fails.out" --apply --only 237
expect_exit 1 "a terminal Orca cannot read parks"
expect_has '#237 停车：判断不了（终端 screen/running：无内容）' 'the park line says what it could read' "$WORK/read-fails.out"
expect_without 'worker-stop' 'an unreadable terminal is not stopped' "$ORCA_VIEW"
orca_read_fail_off
unset LAUNCH_CLAIM_UNCLAIMED

# --- one Spec's wait does not hold up another -----------------------------------
# #222 never claims; #237 is dispatched all the same, claims, and is started,
# while #222 parks. Both dispatches come before the first terminal read.
LAUNCH_CLAIM_UNCLAIMED=222
export LAUNCH_CLAIM_UNCLAIMED
: > "$CLAIM_LOG"
run_launch "$WORK/nonblocking.out" --apply --only 222,237
expect_exit 1 "one parked Spec does not stop the other from starting"
expect_has "#237 已启动：${CREATED_237}（Run run_wave，dispatch ctx_237）" \
  'the claiming Spec is started while the other waits' "$WORK/nonblocking.out"
expect_has '#222 停车：判断不了' 'the unclaimed Spec parks in the same run' "$WORK/nonblocking.out"
expect_has '已启动 1 份，跳过 0 份，失败 1 份。' 'each Spec is counted on its own' "$WORK/nonblocking.out"
expect_dispatch_count 2 'both Specs are dispatched'
first_read_line=$(grep -Fn 'terminal read' "$ORCA_VIEW" | head -1 | cut -d: -f1)
second_dispatch_line=$(grep -Fn 'orchestration worker-start' "$ORCA_VIEW" | sed -n '2p' | cut -d: -f1)
if [ -n "$first_read_line" ] && [ -n "$second_dispatch_line" ] && [ "$second_dispatch_line" -lt "$first_read_line" ]; then
  record PASS 'every dispatch happens before any claim wait runs out'
else
  record FAIL 'every dispatch happens before any claim wait runs out' "dispatch=${second_dispatch_line:-none}, read=${first_read_line:-none}"
fi
unset LAUNCH_CLAIM_UNCLAIMED

# --- a caller without a terminal identity (规格 #313, 票 #316) -------------------
# The keeper launchd wakes carries no ORCA_TERMINAL_HANDLE: LAUNCH_NO_TERMINAL_
# IDENTITY=1 strips the fake one. The run then opens its own coordination
# terminal (term_coord, an idle sleep in a background tab of the main
# worktree), creates the wave Run and dispatches every session through its
# handle (--from), and closes the terminal from the unified cleanup exit --
# on success, on every failure the run reports, and on a signal. A run with
# nothing to dispatch opens none, exactly as it creates no empty Run.
# worker-stop stays without --from: it is addressed by its dispatch id alone.

LAUNCH_NO_TERMINAL_IDENTITY=1
export LAUNCH_NO_TERMINAL_IDENTITY
: > "$CLAIM_LOG"
run_launch "$WORK/no-identity.out" --apply --only 237
expect_exit 0 "a no-identity apply succeeds"
expect_has "#237 已启动：${CREATED_237}（Run run_wave，dispatch ctx_237）" \
  'a no-identity apply launches the spec' "$WORK/no-identity.out"
expect_count '' 7 'a no-identity apply makes exactly these Orca calls' "$ORCA_VIEW"
expect_calls "$(printf '%s\n' \
  "$(call_line status --json)" \
  "$(call_line worktree list --json)" \
  "$(call_line terminal create --worktree "path:$MAIN_WORKTREE_PATH" --title "launch-wave test/repo" --command "sleep 86400" --json)" \
  "$(call_line orchestration run-create --objective "$WAVE_OBJECTIVE" --json --from term_coord)" \
  "$(call_line worktree create --repo "path:$MAIN_WORKTREE_PATH" --name spec-237 --branch spec-237 --base-branch origin/master --issue 237 --parent-worktree "path:$MAIN_WORKTREE_PATH" --json)" \
  "$(call_line orchestration worker-start --run run_wave --worktree "path:$(worktree_key "$CREATED_237")" --agent openclaude --spec-file "<dispatch>/spec-237.md" --json --timeout-ms 900000 --from term_coord)" \
  "$(call_line terminal close --terminal term_coord --tab)")" \
  'a no-identity apply makes exactly these Orca calls with these arguments'
expect_arg_after '--from' term_coord 'every Run-creating and dispatching call carries the coordination handle' "$ORCA_VIEW"
expect_before 'terminal create' 'orchestration run-create' \
  'the coordination terminal exists before the Run is created' "$ORCA_VIEW"
expect_before 'orchestration run-create' 'terminal close --terminal term_coord' \
  'the coordination terminal is closed only after the wave settles' "$ORCA_VIEW"

# A run-create Orca refuses is an early exit through die: the EXIT trap still
# closes the coordination terminal this run opened.
orca_run_create_fail_on
: > "$CLAIM_LOG"
run_launch "$WORK/no-identity-run-create-fails.out" --apply --only 237
expect_exit 1 "a no-identity run-create failure exits one"
expect_has 'could not create the Orca Run' 'the run-create failure is named' "$WORK/no-identity-run-create-fails.out.err"
expect_without 'worker-start' 'a failed Run dispatches nothing' "$ORCA_VIEW"
expect_count 'terminal create' 1 'the failed run opened the coordination terminal' "$ORCA_VIEW"
expect_count 'terminal close --terminal term_coord' 1 \
  'a failed run-create still closes the coordination terminal' "$ORCA_VIEW"
orca_run_create_fail_off

# A run-create answer without a Run id dies the same way, through the EXIT trap.
orca_run_id_missing
: > "$CLAIM_LOG"
run_launch "$WORK/no-identity-run-id-missing.out" --apply --only 237
expect_exit 1 "a run-create without a Run id exits one"
expect_has 'could not read the Orca Run id' 'the missing Run id is named' "$WORK/no-identity-run-id-missing.out.err"
expect_without 'worker-start' 'a Run without an id dispatches nothing' "$ORCA_VIEW"
expect_count 'terminal close --terminal term_coord' 1 \
  'the missing Run id still closes the coordination terminal' "$ORCA_VIEW"
orca_run_id run_wave

# A dispatch Orca refuses: the launch fails and the cleanup still closes the
# coordination terminal the refused dispatch was addressed through.
orca_dispatch_fail_on
: > "$CLAIM_LOG"
run_launch "$WORK/no-identity-dispatch-fails.out" --apply --only 237
expect_exit 1 "a no-identity dispatch failure exits one"
expect_has '#237 启动失败：orca worker-start failed' 'the dispatch failure is reported' "$WORK/no-identity-dispatch-fails.out"
expect_count 'terminal close --terminal term_coord' 1 \
  'a failed launch closes the coordination terminal' "$ORCA_VIEW"
expect_arg_after '--from' term_coord 'the refused dispatch still carried the coordination handle' "$ORCA_VIEW"
orca_dispatch_fail_off

# Nothing to dispatch: no coordination terminal, no empty Run, nothing closed.
: > "$CLAIM_LOG"
run_launch "$WORK/no-identity-nothing.out" --apply --only 999
expect_exit 0 "a no-identity run with nothing to launch succeeds"
expect_count '' 2 'nothing to launch makes only the status and the list calls' "$ORCA_VIEW"
expect_without 'terminal create' 'nothing to launch opens no coordination terminal' "$ORCA_VIEW"
expect_without 'run-create' 'nothing to launch creates no Run' "$ORCA_VIEW"
expect_without 'terminal close' 'nothing to launch closes nothing' "$ORCA_VIEW"

# The wait runs out and the session had exited: the stop is addressed by its
# dispatch id alone, the retry goes through the coordination terminal like the
# first dispatch did, and the terminal is closed only when the loop is over.
LAUNCH_CLAIM_UNCLAIMED=237
export LAUNCH_CLAIM_UNCLAIMED
orca_screen "$SCREEN_EXITED"
orca_show "$SHOW_EXITED"
orca_marks_claim_on
: > "$CLAIM_LOG"
run_launch "$WORK/no-identity-retry.out" --apply --only 237
expect_exit 0 "a no-identity retry succeeds"
expect_has "#237 已启动：${CREATED_237}（Run run_wave，dispatch ctx_237_r）" \
  'the no-identity retry claims and starts' "$WORK/no-identity-retry.out"
expect_count '' 11 'a no-identity retry makes exactly these Orca calls' "$ORCA_VIEW"
expect_calls "$(printf '%s\n' \
  "$(call_line status --json)" \
  "$(call_line worktree list --json)" \
  "$(call_line terminal create --worktree "path:$MAIN_WORKTREE_PATH" --title "launch-wave test/repo" --command "sleep 86400" --json)" \
  "$(call_line orchestration run-create --objective "$WAVE_OBJECTIVE" --json --from term_coord)" \
  "$(call_line worktree create --repo "path:$MAIN_WORKTREE_PATH" --name spec-237 --branch spec-237 --base-branch origin/master --issue 237 --parent-worktree "path:$MAIN_WORKTREE_PATH" --json)" \
  "$(call_line orchestration worker-start --run run_wave --worktree "path:$(worktree_key "$CREATED_237")" --agent openclaude --spec-file "<dispatch>/spec-237.md" --json --timeout-ms 900000 --from term_coord)" \
  "$(call_line terminal read --terminal term_237 --screen --json)" \
  "$(call_line terminal show --terminal term_237 --json)" \
  "$(call_line orchestration worker-stop --dispatch ctx_237 --json)" \
  "$(call_line orchestration worker-start --run run_wave --worktree "path:$(worktree_key "$CREATED_237")" --agent openclaude --task task_237 --retry-of ctx_237 --json --timeout-ms 900000 --from term_coord)" \
  "$(call_line terminal close --terminal term_coord --tab)")" \
  'a no-identity retry makes exactly these Orca calls with these arguments'
expect_arg_after '--retry-of' ctx_237 'the retry names the dispatch it retries' "$ORCA_VIEW"
expect_without 'worker-stop --dispatch ctx_237 --from' \
  'the stop carries no --from: it is addressed by its dispatch' "$ORCA_VIEW"
orca_screen_clear
orca_show_clear
orca_marks_claim_off
unset LAUNCH_CLAIM_UNCLAIMED

# A TERM during the wait loop is the signal path: the run ends and the trap
# closes the coordination terminal it opened, mid-loop.
LAUNCH_CLAIM_UNCLAIMED=237
ISS_CLAIM_WAIT_OVERRIDE=60
ISS_CLAIM_POLL_OVERRIDE=2
LAUNCH_BACKGROUND=1
export LAUNCH_CLAIM_UNCLAIMED ISS_CLAIM_WAIT_OVERRIDE ISS_CLAIM_POLL_OVERRIDE LAUNCH_BACKGROUND
: > "$CLAIM_LOG"
run_launch "$WORK/no-identity-signal.out" --apply --only 237
if wait_for_call "$(printf 'claim\037status')" 30; then
  record PASS 'the signal case reaches the wait loop'
else
  record FAIL 'the signal case reaches the wait loop' \
    "no claim status within 30s; log: $(head -3 "$ORCA_RUN/calls.log" 2>/dev/null | tr '\037' ' ')"
fi
( sleep 30; kill -KILL "$LAUNCH_BG_PID" 2>/dev/null ) &
SIGNAL_WATCHDOG=$!
if kill -TERM "$LAUNCH_BG_PID" 2>/dev/null; then
  record PASS 'a TERM during the wait reaches the run'
else
  record FAIL 'a TERM during the wait reaches the run' "pid $LAUNCH_BG_PID gone"
fi
wait "$LAUNCH_BG_PID" 2>/dev/null; RUN_EXIT=$?
kill "$SIGNAL_WATCHDOG" 2>/dev/null || true
wait "$SIGNAL_WATCHDOG" 2>/dev/null || true
render_orca_calls
expect_without '#237 已启动' 'the TERM ended the run before the claim was waited out' "$WORK/no-identity-signal.out"
expect_count 'terminal create' 1 'the signal case opened the coordination terminal' "$ORCA_VIEW"
expect_count 'terminal close --terminal term_coord' 1 \
  'a TERM during the wait closes the coordination terminal' "$ORCA_VIEW"
expect_arg_after '--from' term_coord 'the signal case dispatched through the coordination handle' "$ORCA_VIEW"
unset LAUNCH_CLAIM_UNCLAIMED ISS_CLAIM_WAIT_OVERRIDE ISS_CLAIM_POLL_OVERRIDE LAUNCH_BACKGROUND

# A close Orca refuses is not silent, and it does not change the run's own
# verdict either: the warning names the terminal, the launch still succeeds.
LAUNCH_NO_TERMINAL_IDENTITY=1
export LAUNCH_NO_TERMINAL_IDENTITY
orca_close_fail_on
: > "$CLAIM_LOG"
run_launch "$WORK/no-identity-close-fails.out" --apply --only 237
expect_exit 0 "a failed coordination close keeps the run's own verdict"
expect_has '#237 已启动' 'the launch itself still succeeds' "$WORK/no-identity-close-fails.out"
expect_count 'terminal close' 1 'the close was attempted once' "$ORCA_VIEW"
expect_has 'closing the coordination terminal term_coord failed' \
  'a failed close names the terminal instead of staying silent' "$WORK/no-identity-close-fails.out.err"
orca_close_fail_off
unset LAUNCH_NO_TERMINAL_IDENTITY

# --- naming landing leftovers at both trigger points (票 #192; 规格 #189) -------
# A landing close (mode=landing) that leaves its spec-<n> worktree or a land-<n>
# worktree behind is named at both places a person checks: a --next-wave run
# and the read-only --list-leftovers switch. A parked Run (the last record in
# close-self.log has mode=park), a Run with no log, and a spec with nothing
# left are not named. Neither trigger takes the launch lock, claims, launches,
# or writes the launch state.

LEFTOVER_STATE=$WORK/leftover-state
LEFTOVER_LAUNCH_STATE=$WORK/leftover-launch-state
LEFTOVER_RUNS=$LEFTOVER_STATE/runs
LAND_ROOT=$WORK/git-repo-wt
# `git worktree list` reports real paths (/private/var on macOS), and on
# Windows spells them in the native C:/ form, so the spec worktree part of the
# naming lines below is compared in the native form (票 #112, #266). The land
# part is different: it comes from close-self's own log lines, which the shell
# writes in its own spelling, so it is compared as written (票 #297).
WORK_REAL=$(cd "$WORK" && pwd -P)
WORK_REAL_NATIVE=$(platform_native_path "$WORK_REAL")
mkdir -p "$LEFTOVER_RUNS" "$LEFTOVER_LAUNCH_STATE" "$LAND_ROOT/land-905" "$LAND_ROOT/land-908"

write_leftover_log() { # <n> <stamp>; the close-self.log lines on stdin
  local dir="$LEFTOVER_RUNS/git-repo-$1-$2"
  mkdir -p "$dir"
  cat > "$dir/close-self.log"
}

# The worktrees: #900 leaves a spec worktree behind after a dirty landing;
# #902 parked; #903 parked, then landed; #904 has no Run log; #907 has an older
# parked Run and a newer landing Run; #905 leaves only its land-<n> worktree;
# #908 leaves both its spec worktree and a land-<n> behind (spec-175's shape);
# #909's rm output lines land after the rc line, the real bash 3.2 order.
git -C "$REPO" worktree add --quiet "$WORK/wt-spec-900" -b spec-900
git -C "$REPO" worktree add --quiet "$WORK/wt-spec-902" -b spec-902
git -C "$REPO" worktree add --quiet "$WORK/wt-spec-903" -b spec-903
git -C "$REPO" worktree add --quiet "$WORK/wt-spec-904" -b spec-904
git -C "$REPO" worktree add --quiet "$WORK/wt-spec-907" -b spec-907
git -C "$REPO" worktree add --quiet "$WORK/wt-spec-908" -b spec-908
git -C "$REPO" worktree add --quiet "$WORK/wt-spec-909" -b spec-909
git -C "$REPO" worktree add --quiet "$WORK/wt-spec-910" -b spec-910
git -C "$REPO" worktree add --quiet "$WORK/wt-spec-911" -b spec-911
git -C "$REPO" worktree add --quiet "$WORK/wt-spec-912" -b spec-912
git -C "$REPO" worktree add --quiet "$WORK/wt-spec-913" -b spec-913
git -C "$REPO" worktree add --quiet "$WORK/wt-spec-914" -b spec-914
git -C "$REPO" worktree add --quiet "$WORK/wt-spec-1" -b spec-1

write_leftover_log 900 20261201-1000 <<EOF
2026-12-01T10:00:00Z mode=landing land=removed land_path=$LAND_ROOT/land-900 land_n=900
2026-12-01T10:00:01Z mode=landing exit=dirty reason=worktree $WORK/wt-spec-900 has uncommitted or untracked changes path=$WORK/wt-spec-900 orca_wt= path_norm=$WORK/wt-spec-900 rc=0
2026-12-01T10:00:02Z close method=terminal-close dispatch=none settled=na
EOF

write_leftover_log 902 20261202-1100 <<EOF
2026-12-02T11:00:00Z mode=park exit=park reason=no --remove-worktree (parked) path= orca_wt= path_norm= rc=0
2026-12-02T11:00:01Z close method=terminal-close dispatch=none settled=na
EOF

write_leftover_log 903 20261203-0900 <<EOF
2026-12-03T09:00:00Z mode=park exit=park reason=no --remove-worktree (parked) path= orca_wt= path_norm= rc=0
2026-12-03T09:00:01Z close method=terminal-close dispatch=none settled=na
2026-12-03T12:00:00Z mode=landing land=removed land_path=$LAND_ROOT/land-903 land_n=903
2026-12-03T12:00:01Z mode=landing exit=not_merged reason=branch of $WORK/wt-spec-903 is not merged into origin's default branch path=$WORK/wt-spec-903 orca_wt= path_norm=$WORK/wt-spec-903 rc=0
2026-12-03T12:00:02Z close method=terminal-close dispatch=none settled=na
EOF

write_leftover_log 905 20261202-1000 <<EOF
2026-12-02T10:00:00Z mode=landing land=leftover land_path=$LAND_ROOT/land-905 land_n=905
2026-12-02T10:00:01Z mode=landing exit=rm reason=orca worktree rm finished path=/tmp/none/spec-905 orca_wt= path_norm=/tmp/none/spec-905 rc=0
2026-12-02T10:00:02Z close method=terminal-close dispatch=none settled=na
EOF

# #906 landed and left nothing behind: the spec worktree is gone and there is
# no land-<n>, so even with a landing record it is not named.
write_leftover_log 906 20261202-1200 <<EOF
2026-12-02T12:00:00Z mode=landing land=removed land_path=$LAND_ROOT/land-906 land_n=906
2026-12-02T12:00:01Z mode=landing exit=rm reason=orca worktree rm finished path=/tmp/none/spec-906 orca_wt= path_norm=/tmp/none/spec-906 rc=0
2026-12-02T12:00:02Z close method=terminal-close dispatch=none settled=na
EOF

write_leftover_log 907 20261201-0900 <<EOF
2026-12-01T09:00:00Z mode=park exit=park reason=no --remove-worktree (parked) path= orca_wt= path_norm= rc=0
2026-12-01T09:00:01Z close method=terminal-close dispatch=none settled=na
EOF
write_leftover_log 907 20261205-0900 <<EOF
2026-12-05T09:00:00Z mode=landing land=removed land_path=$LAND_ROOT/land-907 land_n=907
2026-12-05T09:00:01Z mode=landing exit=dirty reason=worktree $WORK/wt-spec-907 has uncommitted or untracked changes path=$WORK/wt-spec-907 orca_wt= path_norm=$WORK/wt-spec-907 rc=0
2026-12-05T09:00:02Z close method=terminal-close dispatch=none settled=na
EOF

# #908 left its spec worktree and a land-<n> behind, the one shape whose two
# paths the naming joins with a full-width separator.
write_leftover_log 908 20261202-1300 <<EOF
2026-12-02T13:00:00Z mode=landing land=leftover land_path=$LAND_ROOT/land-908 land_n=908
2026-12-02T13:00:01Z mode=landing exit=dirty reason=worktree $WORK/wt-spec-908 has uncommitted or untracked changes path=$WORK/wt-spec-908 orca_wt= path_norm=$WORK/wt-spec-908 rc=0
2026-12-02T13:00:02Z close method=terminal-close dispatch=none settled=na
EOF

# #909's rm finished rc= line is written before its prefixed stdout/stderr
# lines, the order bash 3.2's `wait` not covering the process substitution
# produces. The naming must pick the reason-bearing line, not the stream line.
# A sweep round then kept it (`landed_cleanup=kept … reason=worktree-dirty`):
# an older rc=1 record the sweep kept still names the keep reason after the
# close-self exit (审查 r3 取舍 2 A).
write_leftover_log 909 20261202-1400 <<EOF
2026-12-02T14:00:00Z mode=landing land=removed land_path=$LAND_ROOT/land-909 land_n=909
2026-12-02T14:00:01Z mode=landing exit=rm reason=about to run orca worktree rm (dispatch none) path=$WORK/wt-spec-909 orca_wt= path_norm=$WORK/wt-spec-909 rc=pending
2026-12-02T14:00:02Z mode=landing exit=rm reason=orca worktree rm finished path=$WORK/wt-spec-909 orca_wt= path_norm=$WORK/wt-spec-909 rc=1
2026-12-02T14:00:03Z mode=landing exit=rm stdout: removing $WORK/wt-spec-909
2026-12-02T14:00:04Z mode=landing exit=rm stderr: fake orca: worktree rm failed
2026-12-02T14:00:05Z close method=terminal-close dispatch=none settled=na
2026-12-03T06:00:00Z landed_cleanup=kept spec=909 reason=worktree-dirty
EOF

# #910 is the real close-self order from a dispatch that is not settled: the
# rm rc= line is written before its prefixed stream lines (bash 3.2's `wait`
# not covering the process substitution), and every exit record is followed by
# the close-method record `close method=terminal-close ... reason=dispatch not
# settled`. That close-method line carries ` reason=` but no ` exit=`; the
# naming must still pick the last exit record, not this trailing line. A sweep
# round then failed to remove it (`landed_cleanup=rm_failed … rc=1`): the
# failure is named after the close-self exit, and the sweep line still does not
# move the exit anchor (审查 r3 取舍 2 A).
write_leftover_log 910 20261202-1500 <<EOF
2026-12-02T15:00:00Z mode=landing land=removed land_path=$LAND_ROOT/land-910 land_n=910
2026-12-02T15:00:01Z mode=landing exit=rm reason=about to run orca worktree rm (dispatch none) path=$WORK/wt-spec-910 orca_wt= path_norm=$WORK/wt-spec-910 rc=pending
2026-12-02T15:00:02Z mode=landing exit=rm reason=orca worktree rm finished path=$WORK/wt-spec-910 orca_wt= path_norm=$WORK/wt-spec-910 rc=1
2026-12-02T15:00:03Z mode=landing exit=rm stdout: removing $WORK/wt-spec-910
2026-12-02T15:00:04Z mode=landing exit=rm stderr: fake orca: worktree rm failed
2026-12-02T15:00:05Z close method=terminal-close dispatch=disp_910 settled=0 reason=dispatch not settled
2026-12-03T06:30:00Z landed_cleanup=rm_failed spec=910 rc=1 stderr=fake orca: worktree rm failed
EOF

# #911's close deferred its own worktree to the keeper's Landed cleanup
# (`exit=deferred_to_landed_cleanup`, 规格 #281 票 #283); no sweep record has
# come after it, so the naming says the worktree waits for the keeper.
write_leftover_log 911 20261202-1600 <<EOF
2026-12-02T16:00:00Z mode=landing land=removed land_path=$LAND_ROOT/land-911 land_n=911
2026-12-02T16:00:01Z mode=landing exit=deferred_to_landed_cleanup reason=left for Landed cleanup (the keeper sweep removes it from outside) path=$WORK/wt-spec-911 orca_wt= path_norm=$WORK/wt-spec-911 rc=0
2026-12-02T16:00:02Z close method=terminal-close dispatch=none settled=na
EOF

# #912 deferred too, and a sweep round then kept it (`landed_cleanup=kept …
# reason=worktree-dirty`, 规格 #281 票 #282). A later round appended a `check`
# line after the decision (the log shape before r2 buffered them); the read
# must still take the kept line's reason, not the check line, and the sweep
# line does not move the exit anchor: the naming still reads the deferral, not
# a `close-self:` exit (审查 r2 发现 2).
write_leftover_log 912 20261202-1700 <<EOF
2026-12-02T17:00:00Z mode=landing land=removed land_path=$LAND_ROOT/land-912 land_n=912
2026-12-02T17:00:01Z mode=landing exit=deferred_to_landed_cleanup reason=left for Landed cleanup (the keeper sweep removes it from outside) path=$WORK/wt-spec-912 orca_wt= path_norm=$WORK/wt-spec-912 rc=0
2026-12-02T17:00:02Z close method=terminal-close dispatch=none settled=na
2026-12-03T03:00:00Z landed_cleanup=check spec=912 step=issue_state
2026-12-03T03:00:01Z landed_cleanup=kept spec=912 reason=worktree-dirty
2026-12-03T03:10:00Z landed_cleanup=check spec=912 step=issue_state
EOF

# #913 deferred too, and a sweep round then failed to remove a Ticket worktree
# (`landed_cleanup=ticket_failed … rc=1`): the naming must show the failed step
# and its rc, not dress a real failure up as a wait (规格 #281 票 #282, US3).
write_leftover_log 913 20261202-1800 <<EOF
2026-12-02T18:00:00Z mode=landing exit=deferred_to_landed_cleanup reason=left for Landed cleanup (the keeper sweep removes it from outside) path=$WORK/wt-spec-913 orca_wt= path_norm=$WORK/wt-spec-913 rc=0
2026-12-02T18:00:02Z close method=terminal-close dispatch=none settled=na
2026-12-03T04:00:00Z landed_cleanup=check spec=913 step=issue_state
2026-12-03T04:00:01Z landed_cleanup=ticket_failed spec=913 path=$WORK/wt-spec-913-t1 rc=1 stderr=fake orca: worktree rm failed
EOF

# #914 deferred too, and the sweep kept it because the Spec is still open (a
# partial landing): the naming says so and no longer calls it waiting for the
# keeper to clean up (审查 r2 取舍 2 B).
write_leftover_log 914 20261202-1900 <<EOF
2026-12-02T19:00:00Z mode=landing exit=deferred_to_landed_cleanup reason=left for Landed cleanup (the keeper sweep removes it from outside) path=$WORK/wt-spec-914 orca_wt= path_norm=$WORK/wt-spec-914 rc=0
2026-12-02T19:00:02Z close method=terminal-close dispatch=none settled=na
2026-12-03T05:00:00Z landed_cleanup=kept spec=914 reason=issue-open state=open
EOF

# #1's Run root shares a prefix with another repository's: on one machine a repo
# `git-repo` and its sibling `git-repo-1` both exist, and `git-repo`'s spec 1
# used to match `git-repo-1-8-<ts>` (another repo, another spec). The Run root
# glob must fix the timestamp's width, so `git-repo-1-8-<ts>` is not read and the
# real `git-repo-1-<ts>` landing record names #1.
write_leftover_log 1 20261201-1000 <<EOF
2026-12-01T10:00:00Z mode=landing land=removed land_path=$LAND_ROOT/land-1 land_n=1
2026-12-01T10:00:01Z mode=landing exit=dirty reason=worktree $WORK/wt-spec-1 has uncommitted or untracked changes path=$WORK/wt-spec-1 orca_wt= path_norm=$WORK/wt-spec-1 rc=0
2026-12-01T10:00:02Z close method=terminal-close dispatch=none settled=na
EOF
mkdir -p "$LEFTOVER_RUNS/git-repo-1-8-20261231-2359"
cat > "$LEFTOVER_RUNS/git-repo-1-8-20261231-2359/close-self.log" <<EOF
2026-12-31T23:59:00Z mode=park exit=park reason=no --remove-worktree (parked) path= orca_wt= path_norm= rc=0
EOF

# The read-only switch: the same lines --next-wave prints, without a lock, a
# claim, a launch, or a launch-state write, and without needing --workers.
: > "$CLAIM_LOG"
LOCK_BEFORE=0; [ -d "$LOCK_DIR" ] && LOCK_BEFORE=1
LAUNCH_WORKER_STATE_DIR_OVERRIDE=$LEFTOVER_STATE
LAUNCH_STATE_DIR_OVERRIDE=$LEFTOVER_LAUNCH_STATE
LAUNCH_PLAN_FILE_OVERRIDE=$EMPTY_PLAN
LAUNCH_PLAN_TEXT_FILE_OVERRIDE=$EMPTY_PLAN_TEXT
LAUNCH_OMIT_WORKERS=1
export LAUNCH_WORKER_STATE_DIR_OVERRIDE LAUNCH_STATE_DIR_OVERRIDE \
  LAUNCH_PLAN_FILE_OVERRIDE LAUNCH_PLAN_TEXT_FILE_OVERRIDE LAUNCH_OMIT_WORKERS
run_launch "$WORK/leftover-readonly.out" --list-leftovers
LOCK_AFTER=0; [ -d "$LOCK_DIR" ] && LOCK_AFTER=1
expect_exit 0 "the read-only switch exits zero without worker configuration"
expect_has " #900（残留工作区：$WORK_REAL_NATIVE/wt-spec-900；close-self：dirty/" \
  'the read-only switch names a leftover spec worktree with its exit' "$WORK/leftover-readonly.out"
expect_has " #905（残留工作区：$LAND_ROOT/land-905；close-self：rm/" \
  'the read-only switch names a leftover land worktree' "$WORK/leftover-readonly.out"
expect_has " #903（残留工作区：$WORK_REAL_NATIVE/wt-spec-903；close-self：not_merged/" \
  'a park-then-land spec is named by its last landing record' "$WORK/leftover-readonly.out"
expect_has " #907（残留工作区：$WORK_REAL_NATIVE/wt-spec-907；close-self：dirty/" \
  'the newest Run root decides, not an older parked one' "$WORK/leftover-readonly.out"
expect_has " #908（残留工作区：$WORK_REAL_NATIVE/wt-spec-908、$LAND_ROOT/land-908；close-self：dirty/" \
  'a spec that left both a spec and a land worktree names both' "$WORK/leftover-readonly.out"
expect_has " #909（残留工作区：$WORK_REAL_NATIVE/wt-spec-909；close-self：rm/orca worktree rm finished；sweep 保留理由：worktree-dirty）" \
  'the reason-bearing rc line wins over later stdout/stderr lines, and the sweep keep reason follows' "$WORK/leftover-readonly.out"
expect_has " #910（残留工作区：$WORK_REAL_NATIVE/wt-spec-910；close-self：rm/orca worktree rm finished；sweep 删除失败：rm_failed rc=1）" \
  'the last exit record wins over a trailing line, and the sweep failure follows' "$WORK/leftover-readonly.out"
expect_has " #1（残留工作区：$WORK_REAL_NATIVE/wt-spec-1；close-self：dirty/" \
  'the Run root glob keeps a sibling repository out of this repository name' "$WORK/leftover-readonly.out"
expect_has " #911（残留工作区：$WORK_REAL_NATIVE/wt-spec-911；等待 keeper 清理）" \
  'the read-only switch names a deferred close as waiting for the keeper' "$WORK/leftover-readonly.out"
expect_has " #912（残留工作区：$WORK_REAL_NATIVE/wt-spec-912；等待 keeper 清理；sweep 保留理由：worktree-dirty）" \
  'the read-only switch names the sweep keep reason after a round' "$WORK/leftover-readonly.out"
expect_has " #913（残留工作区：$WORK_REAL_NATIVE/wt-spec-913；等待 keeper 清理；sweep 删除失败：ticket_failed rc=1）" \
  'the read-only switch names a failed sweep step and its rc' "$WORK/leftover-readonly.out"
expect_has " #914（残留工作区：$WORK_REAL_NATIVE/wt-spec-914；规格未关闭（部分落地残留）；sweep 保留理由：issue-open）" \
  'the read-only switch names an open Spec as a partial-landing leftover' "$WORK/leftover-readonly.out"
expect_without " #914（残留工作区：$WORK_REAL_NATIVE/wt-spec-914；等待 keeper 清理" \
  'an open Spec is no longer called waiting for the keeper' "$WORK/leftover-readonly.out"
expect_without " #911（残留工作区：$WORK_REAL_NATIVE/wt-spec-911；close-self：" \
  'a deferred close is not named as a close-self exit' "$WORK/leftover-readonly.out"
expect_without ' #902（残留工作区' 'a parked Run is not named' "$WORK/leftover-readonly.out"
expect_without ' #904（残留工作区' 'a Run with no close-self log is not named' "$WORK/leftover-readonly.out"
expect_without ' #906（残留工作区' 'a spec with nothing left behind is not named' "$WORK/leftover-readonly.out"
expect_without '无可启动' 'the read-only switch prints no launch verdict' "$WORK/leftover-readonly.out"
expect_without 'reserve' 'the read-only switch claims nothing' "$CLAIM_LOG"
expect_without 'worker-start' 'the read-only switch dispatches nothing' "$ORCA_VIEW"
if [ "$LOCK_BEFORE" = "$LOCK_AFTER" ]; then
  record PASS 'the read-only switch takes no launch lock'
else
  record FAIL 'the read-only switch takes no launch lock' "lock before=$LOCK_BEFORE after=$LOCK_AFTER"
fi
if [ ! -s "$ORCA_VIEW" ]; then
  record PASS 'the read-only switch makes no Orca call'
else
  record FAIL 'the read-only switch makes no Orca call' "$(cat "$ORCA_VIEW")"
fi
if [ ! -s "$CALLS_VIEW" ]; then
  record PASS 'the read-only switch makes no claim or max-workers call either'
else
  record FAIL 'the read-only switch makes no claim or max-workers call either' "$(cat "$CALLS_VIEW")"
fi
if [ ! -e "$LEFTOVER_LAUNCH_STATE/test__repo.json" ]; then
  record PASS 'the read-only switch writes no launch state'
else
  record FAIL 'the read-only switch writes no launch state' "$(cat "$LEFTOVER_LAUNCH_STATE/test__repo.json")"
fi
expect_file "$WORK/wt-spec-900" 'the read-only switch deletes no leftover spec worktree'
expect_file "$LAND_ROOT/land-905" 'the read-only switch deletes no leftover land worktree'

# The next-wave trigger names the same leftovers, even when it has nothing to
# launch, and still exits zero.
: > "$CLAIM_LOG"
unset LAUNCH_OMIT_WORKERS
run_launch "$WORK/leftover-next-wave.out" --next-wave
expect_exit 0 "next wave with nothing to launch still exits zero"
expect_has '无可启动' 'next wave with nothing to launch says so' "$WORK/leftover-next-wave.out"
expect_has " #900（残留工作区：$WORK_REAL_NATIVE/wt-spec-900；close-self：dirty/" \
  'next wave names a leftover spec worktree' "$WORK/leftover-next-wave.out"
expect_has " #905（残留工作区：$LAND_ROOT/land-905；close-self：rm/" \
  'next wave names a leftover land worktree' "$WORK/leftover-next-wave.out"
expect_has " #908（残留工作区：$WORK_REAL_NATIVE/wt-spec-908、$LAND_ROOT/land-908；close-self：dirty/" \
  'next wave names both worktrees a spec left behind' "$WORK/leftover-next-wave.out"
expect_has " #909（残留工作区：$WORK_REAL_NATIVE/wt-spec-909；close-self：rm/orca worktree rm finished；sweep 保留理由：worktree-dirty）" \
  'next wave picks the reason-bearing rc line and the sweep keep reason' "$WORK/leftover-next-wave.out"
expect_has " #910（残留工作区：$WORK_REAL_NATIVE/wt-spec-910；close-self：rm/orca worktree rm finished；sweep 删除失败：rm_failed rc=1）" \
  'next wave picks the last exit record and the sweep failure' "$WORK/leftover-next-wave.out"
expect_has " #1（残留工作区：$WORK_REAL_NATIVE/wt-spec-1；close-self：dirty/" \
  'next wave keeps a sibling repository out of this repository name' "$WORK/leftover-next-wave.out"
expect_has " #911（残留工作区：$WORK_REAL_NATIVE/wt-spec-911；等待 keeper 清理）" \
  'next wave names a deferred close as waiting for the keeper' "$WORK/leftover-next-wave.out"
expect_has " #912（残留工作区：$WORK_REAL_NATIVE/wt-spec-912；等待 keeper 清理；sweep 保留理由：worktree-dirty）" \
  'next wave names the sweep keep reason after a round' "$WORK/leftover-next-wave.out"
expect_has " #913（残留工作区：$WORK_REAL_NATIVE/wt-spec-913；等待 keeper 清理；sweep 删除失败：ticket_failed rc=1）" \
  'next wave names a failed sweep step and its rc' "$WORK/leftover-next-wave.out"
expect_has " #914（残留工作区：$WORK_REAL_NATIVE/wt-spec-914；规格未关闭（部分落地残留）；sweep 保留理由：issue-open）" \
  'next wave names an open Spec as a partial-landing leftover' "$WORK/leftover-next-wave.out"
expect_without ' #902（残留工作区' 'next wave does not name a parked Run' "$WORK/leftover-next-wave.out"
expect_without ' #904（残留工作区' 'next wave does not name a Run with no log' "$WORK/leftover-next-wave.out"

# The read-only switch and --next-wave print exactly the same naming lines.
grep -F '残留工作区' "$WORK/leftover-readonly.out" | LC_ALL=C sort > "$WORK/leftover-readonly.lines"
grep -F '残留工作区' "$WORK/leftover-next-wave.out" | LC_ALL=C sort > "$WORK/leftover-next-wave.lines"
if [ -s "$WORK/leftover-readonly.lines" ] &&
   cmp -s "$WORK/leftover-readonly.lines" "$WORK/leftover-next-wave.lines"; then
  record PASS 'the read-only switch names exactly what next wave names'
else
  record FAIL 'the read-only switch names exactly what next wave names' \
    "$(diff -u "$WORK/leftover-next-wave.lines" "$WORK/leftover-readonly.lines" | tail -n 8 | tr '\n' ' ')"
fi
unset LAUNCH_WORKER_STATE_DIR_OVERRIDE LAUNCH_STATE_DIR_OVERRIDE \
  LAUNCH_PLAN_FILE_OVERRIDE LAUNCH_PLAN_TEXT_FILE_OVERRIDE

# Every run above put the refusing `orca` on PATH; none may have reached it.
if [ -s "$ORCA_GUARD_LOG" ]; then
  record FAIL 'no run calls the orca on PATH instead of ISS_ORCA' "$(cat "$ORCA_GUARD_LOG")"
else
  record PASS 'no run calls the orca on PATH instead of ISS_ORCA'
fi

if [ "$FAILED" -eq 0 ]; then
  printf 'Summary: %d passed, 0 failed\n' "$PASSED"
else
  printf 'Summary: %d passed, %d failed\n' "$PASSED" "$FAILED"
fi
printf 'LAUNCH_WAVE_COUNT=%d\n' "$PASSED"
[ "$FAILED" -eq 0 ] || printf 'LAUNCH_WAVE_FAILED=%d\n' "$FAILED"
exit "$FAILED"

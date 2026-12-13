#!/usr/bin/env bash
# Tests the unified entry point scripts/test-all.sh (票 #112): --print-tests
# prints the commands in order, a run prints PASS / FAIL per entry (every SKIP
# line with its reason), a failure makes the exit code nonzero, an all-pass run
# exits zero, DELEGATE_GUARD_DISABLE is dropped, an empty list is an error, and
# TEST_ALL_LIST_FILE swaps in a small list so this test never runs the real
# suite (which would run it too). The list carries the five tests that used to
# sit outside it, and a `python3` entry runs as `python` where that is the only
# name. The one entry test-all.sh reruns on failure is exercised against a
# scratch copy with a flaky stub, never the real suite. 票 #261 adds the
# per-suite result index: the same small-list seam runs under
# TEST_ALL_EVIDENCE_DIR and pins the synthetic and the three real failure
# signatures, the deterministic normalization, both attempts of a rerun, the
# failing-only log copies and the run record's completed/cancelled states, plus
# that the terminal output is unchanged by the evidence directory.
#
# Its own self-report line is TEST_ALL_TEST_COUNT, not the name MAINTAINING 第
# 550 行 derives from the script name (TEST_ALL_COUNT): that line is already
# scripts/test-all.sh's own count, so this test's count takes the longer name to
# stay distinct from the script it tests (票 #112).

set -u

# A TEST_ALL_LIST_FILE exported by the caller would swap the built-in list these
# assertions read; drop it here (a run that wants one passes it explicitly) (票
# #112). Same for the evidence dir: only the runs below that name one write
# evidence (票 #261).
unset TEST_ALL_LIST_FILE
unset TEST_ALL_EVIDENCE_DIR

ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
# shellcheck source=lib-platform.sh
source "$ROOT/scripts/lib-platform.sh"
# The shared normalize_failure_line for this file's own unit assertions below.
# shellcheck source=lib-failure-signature.sh
source "$ROOT/scripts/lib-failure-signature.sh"
ALL=$ROOT/scripts/test-all.sh
WORK=$(mktemp -d "${TMPDIR:-/tmp}/test-all-test.XXXXXX")
PASSED=0
FAILED=0
RUN_EXIT=

record() {
  local status=$1 name=$2 detail=${3:-}
  if [ "$status" = PASS ]; then
    printf 'PASS %s\n' "$name"
    PASSED=$((PASSED + 1))
  else
    printf 'FAIL %s%s\n' "$name" "${detail:+: $detail}"
    FAILED=$((FAILED + 1))
  fi
}

expect_exit() { # expected name
  if [ "$RUN_EXIT" -eq "$1" ]; then
    record PASS "$2"
  else
    record FAIL "$2" "exit=$RUN_EXIT, expected=$1"
  fi
}

expect_has() { # text name file
  if grep -Fq -- "$1" "$3" 2>/dev/null; then
    record PASS "$2"
  else
    record FAIL "$2" "missing [$1] in $(basename "$3")"
  fi
}

expect_not_has() { # text name file
  if grep -Fq -- "$1" "$3" 2>/dev/null; then
    record FAIL "$2" "unexpected [$1] in $(basename "$3")"
  else
    record PASS "$2"
  fi
}

run_all() { # outfile errfile [extra args...]
  local out=$1 err=$2
  shift 2
  TEST_ALL_LIST_FILE="${TEST_ALL_LIST_FILE:-}" bash "$ALL" "$@" > "$out" 2> "$err"
  RUN_EXIT=$?
}

# Three stand-ins: one passes, one prints a platform SKIP with its reason, one
# fails with a distinctive tail. The wrapper runs them instead of the real list.
cat > "$WORK/pass.sh" <<'EOF'
#!/usr/bin/env bash
[ -z "${DELEGATE_GUARD_DISABLE:-}" ] || { echo "leaked DELEGATE_GUARD_DISABLE"; exit 9; }
echo "passing fixture"
exit 0
EOF
cat > "$WORK/skip.sh" <<'EOF'
#!/usr/bin/env bash
echo "SKIP permission check (Windows chmod semantics)"
exit 0
EOF
cat > "$WORK/fail.sh" <<'EOF'
#!/usr/bin/env bash
echo "about to fail"
echo "failure marker: boom"
exit 3
EOF
chmod +x "$WORK/pass.sh" "$WORK/skip.sh" "$WORK/fail.sh"

printf 'bash %s/pass.sh\nbash %s/skip.sh\nbash %s/fail.sh\n' "$WORK" "$WORK" "$WORK" > "$WORK/mixed.list"

# A mixed run: two pass, one fails; the SKIP reason is shown, the failure's own
# tail is shown, the message names the failing command, and the exit is nonzero.
TEST_ALL_LIST_FILE=$WORK/mixed.list run_all "$WORK/mixed.out" "$WORK/mixed.err"
expect_exit 1 'a run with a failing entry exits nonzero'
expect_has "PASS  bash $WORK/pass.sh" 'a passing entry is printed as PASS' "$WORK/mixed.out"
expect_has "FAIL  bash $WORK/fail.sh（退出码 3）" 'a failing entry is printed with its exit code' "$WORK/mixed.out"
expect_has 'SKIP permission check (Windows chmod semantics)' 'a SKIP line is surfaced with its reason' "$WORK/mixed.out"
expect_has 'failure marker: boom' "the failing entry's own tail is shown" "$WORK/mixed.out"
expect_has "自测 3 项：2 项通过，1 项失败" 'the summary counts the entries' "$WORK/mixed.out"
expect_has 'TEST_ALL_COUNT=2' 'the machine-readable count line counts the passes' "$WORK/mixed.out"
expect_has 'TEST_ALL_FAILED=1' 'the machine-readable failure line counts the failure' "$WORK/mixed.out"
expect_has "bash $WORK/fail.sh" 'the failure line names the failing entry' "$WORK/mixed.out"

# The same fixture run with DELEGATE_GUARD_DISABLE exported: the wrapper drops
# it before each entry (its fixture exits 9 if it sees it).
DELEGATE_GUARD_DISABLE=1 TEST_ALL_LIST_FILE=$WORK/mixed.list run_all "$WORK/drop.out" "$WORK/drop.err"
expect_not_has 'leaked DELEGATE_GUARD_DISABLE' 'the wrapper drops DELEGATE_GUARD_DISABLE for the entries' "$WORK/drop.out"

# An all-pass run: exit zero and the summary says every entry passed.
printf 'bash %s/pass.sh\nbash %s/skip.sh\n' "$WORK" "$WORK" > "$WORK/pass.list"
TEST_ALL_LIST_FILE=$WORK/pass.list run_all "$WORK/pass.out" "$WORK/pass.err"
expect_exit 0 'an all-pass run exits zero'
expect_has '自测 2 项全部通过' 'an all-pass run says every entry passed' "$WORK/pass.out"
expect_has 'TEST_ALL_COUNT=2' 'the all-pass count line counts both entries' "$WORK/pass.out"
expect_not_has 'TEST_ALL_FAILED=' 'an all-pass run prints no failure line' "$WORK/pass.out"
expect_has 'SKIP permission check (Windows chmod semantics)' 'the all-pass run still shows the SKIP reason' "$WORK/pass.out"

# --print-tests prints the commands of the list it was given, one per line, in
# order — the same list release.sh reads.
TEST_ALL_LIST_FILE=$WORK/mixed.list bash "$ALL" --print-tests > "$WORK/print-override.out" 2>/dev/null
RUN_EXIT=$?
expect_exit 0 '--print-tests exits zero'
if [ "$(cat "$WORK/print-override.out")" = "$(cat "$WORK/mixed.list")" ]; then
  record PASS '--print-tests prints the given commands one per line, in order'
else
  record FAIL '--print-tests prints the given commands one per line, in order' "$(cat "$WORK/print-override.out")"
fi

# The built-in list: the order's anchors survive and nothing outside the 自测
# list crept in.
bash "$ALL" --print-tests > "$WORK/print.out" 2>/dev/null
RUN_EXIT=$?
expect_exit 0 'the built-in --print-tests exits zero'
expect_has 'bash scripts/selftest-codex.sh --only V1' 'the codex self-test runs at V1 only' "$WORK/print.out"
expect_has 'bash find-next/scripts/test-launch-wave.sh' 'the list carries the launch-wave test' "$WORK/print.out"
expect_has 'bash scripts/test-release.sh' 'the list carries the release test' "$WORK/print.out"
expect_has 'bash scripts/test-test-all.sh' 'the list carries this test itself' "$WORK/print.out"
expect_has 'bash scripts/test-platform-ci-evidence.sh' 'the list carries the platform-ci-evidence test' "$WORK/print.out"
# The five tests that used to sit outside the 自测 list are in it now (票 #112).
expect_has 'bash find-next/scripts/test-run-state.sh' 'the list carries the run-state test' "$WORK/print.out"
expect_has 'bash find-next/scripts/test-watch-specs.sh' 'the list carries the watch-specs test' "$WORK/print.out"
expect_has 'python3 find-next/scripts/test_scan.py' 'the list carries the scan test' "$WORK/print.out"
expect_has 'node hooks/test-ask-sanitize.js' 'the list carries the ask-sanitize test' "$WORK/print.out"
expect_has 'bash scripts/test-launchers.sh' 'the list carries the launchers test' "$WORK/print.out"
# The first entry is the section's first, the last is this test's.
if [ "$(head -n 1 "$WORK/print.out")" = 'bash find-next/scripts/test-publish-batch.sh' ]; then
  record PASS 'the built-in list starts with the section'"'"'s first command'
else
  record FAIL 'the built-in list starts with the section'"'"'s first command' "$(head -n 1 "$WORK/print.out")"
fi

# An empty list is an error in both modes, never a silent pass (票 #112): the
# release gate reads this list.
: > "$WORK/empty.list"
TEST_ALL_LIST_FILE=$WORK/empty.list run_all "$WORK/empty.out" "$WORK/empty.err"
expect_exit 1 'an empty list makes a run exit nonzero'
expect_has '自测清单为空' 'an empty run names the empty list' "$WORK/empty.err"
expect_not_has '全部通过' 'an empty list never reports an all-pass run' "$WORK/empty.out"
TEST_ALL_LIST_FILE=$WORK/empty.list bash "$ALL" --print-tests > "$WORK/empty-print.out" 2> "$WORK/empty-print.err"
RUN_EXIT=$?
expect_exit 1 'an empty list makes --print-tests exit nonzero'
expect_has '自测清单为空' '--print-tests names the empty list' "$WORK/empty-print.err"

# A list file that cannot be read is named as unreadable, not reported as an
# empty list with the wrong cause (票 #112).
TEST_ALL_LIST_FILE=$WORK/no-such.list run_all "$WORK/missing.out" "$WORK/missing.err"
expect_exit 1 'a missing list file makes a run exit nonzero'
expect_has '清单文件读不到' 'a missing list file is named as unreadable' "$WORK/missing.err"
expect_not_has '自测清单为空' 'a missing list file is not reported as an empty list' "$WORK/missing.err"

# A flash session skips the V1 entry with its reason: codex-worker.sh refuses
# there, so running it would fail every check (票 #112).
printf 'bash scripts/selftest-codex.sh --only V1\n' > "$WORK/v1.list"
FLASH_EV=$WORK/flash-evidence
FLASH_ORCHESTRATOR=1 TEST_ALL_EVIDENCE_DIR=$FLASH_EV \
  TEST_ALL_LIST_FILE=$WORK/v1.list run_all "$WORK/flash.out" "$WORK/flash.err"
expect_exit 0 'a flash session skips the V1 entry and exits zero'
expect_has 'SKIP  bash scripts/selftest-codex.sh --only V1' 'the flash skip names the V1 entry' "$WORK/flash.out"
expect_has 'TEST_ALL_SKIPPED=1' 'the flash skip is counted as skipped, not passed' "$WORK/flash.out"
expect_not_has 'PASS  bash scripts/selftest-codex.sh --only V1' 'the skipped V1 entry is not reported as a pass' "$WORK/flash.out"
# The skipped entry's own index row comes from the production write_skip_record
# (票 #261): SKIP with no exit code and no log, the terminal's skip reason, and
# the run record counting it as skipped (票 #264 审查 Spec (a)2).
expect_has '"result":"SKIP"' 'the flash skip writes its SKIP index row' "$FLASH_EV/results.jsonl"
expect_has '"exit_code":null' 'the SKIP row carries a null exit code' "$FLASH_EV/results.jsonl"
expect_has '"log":null' 'the SKIP row carries a null log' "$FLASH_EV/results.jsonl"
expect_has '"skip_reason":"flash 会话' 'the SKIP row carries the skip reason' "$FLASH_EV/results.jsonl"
expect_has '"skipped":1' 'the run record counts the skip' "$FLASH_EV/run.json"

# A `python3` entry runs as `python` where that is the only name (Git Bash on
# Windows runners); the list keeps one spelling. Tested on the helper, so the
# case needs no machine without python3.
mkdir -p "$WORK/pybin"
printf '#!/usr/bin/env bash\nexit 0\n' > "$WORK/pybin/python"
chmod +x "$WORK/pybin/python"
got=$(PATH="$WORK/pybin" platform_python_command 'python3 find-next/scripts/test_scan.py')
if [ "$got" = 'python find-next/scripts/test_scan.py' ]; then
  record PASS 'a python3 entry falls back to python where python3 is absent'
else
  record FAIL 'a python3 entry falls back to python where python3 is absent' "got [$got]"
fi
got=$(PATH="$WORK/pybin:$PATH" platform_python_command 'bash scripts/test-launchers.sh')
if [ "$got" = 'bash scripts/test-launchers.sh' ]; then
  record PASS 'other commands are left unchanged'
else
  record FAIL 'other commands are left unchanged' "got [$got]"
fi

# --help prints usage and exits zero.
bash "$ALL" --help > "$WORK/help.out" 2>/dev/null
RUN_EXIT=$?
expect_exit 0 '--help exits zero'
expect_has 'Usage: test-all.sh' '--help prints usage' "$WORK/help.out"

# An unknown option is a usage error (exit 64).
bash "$ALL" --bogus > "$WORK/bogus.out" 2> "$WORK/bogus.err"
RUN_EXIT=$?
expect_exit 64 'an unknown option exits 64'

# A non-flaky failing entry is not rerun: only test-design-session.sh is. The
# mixed list's failing stand-in is an ordinary command (票 #112).
expect_not_has '原样重跑' 'only the recorded flaky suite is rerun' "$WORK/mixed.out"

# The rerun exception itself, exercised against a scratch copy of the entry
# point with a flaky stub at the one path it reruns (so the real design-session
# suite never runs here). First run fails, rerun passes → the entry passes and
# both results are shown. Explicitly run under both -j 1 (the one-at-a-time
# path) and -j 2 (the serial group after a parallel phase), so the result does
# not depend on the machine's default parallelism (票 #112, 票 #193 审查 Spec
# (a)).
MINI=$WORK/mini
mkdir -p "$MINI/scripts"
cp "$ALL" "$MINI/scripts/test-all.sh"
cp "$ROOT/scripts/lib-platform.sh" "$MINI/scripts/lib-platform.sh"
cp "$ROOT/scripts/lib-failure-signature.sh" "$MINI/scripts/lib-failure-signature.sh"
cat > "$MINI/scripts/test-design-session.sh" <<'EOF'
#!/usr/bin/env bash
if [ "${STUB_FAIL:-}" = 1 ]; then echo "stub: always failing"; exit 1; fi
if [ ! -e "${STUB_ONCE_MARKER:?}" ]; then
  : > "$STUB_ONCE_MARKER"
  echo "stub: first-run failure"
  exit 1
fi
echo "stub: rerun pass"
exit 0
EOF
chmod +x "$MINI/scripts/test-design-session.sh"
printf 'bash scripts/test-design-session.sh\n' > "$WORK/flaky.list"
for flaky_jobs in 1 2; do
  STUB_ONCE_MARKER=$WORK/flaky-j$flaky_jobs.marker TEST_ALL_LIST_FILE=$WORK/flaky.list \
    bash "$MINI/scripts/test-all.sh" -j "$flaky_jobs" > "$WORK/flaky-j$flaky_jobs.out" 2> "$WORK/flaky-j$flaky_jobs.err"
  RUN_EXIT=$?
  expect_exit 0 "a flaky suite that passes on its rerun exits zero (-j $flaky_jobs)"
  expect_has '第一次失败（退出码 1）：bash scripts/test-design-session.sh' "the first failure is shown (-j $flaky_jobs)" "$WORK/flaky-j$flaky_jobs.out"
  expect_has 'stub: first-run failure' "the first run's output tail is shown (-j $flaky_jobs)" "$WORK/flaky-j$flaky_jobs.out"
  expect_has '重跑通过  bash scripts/test-design-session.sh' "the rerun result is shown (-j $flaky_jobs)" "$WORK/flaky-j$flaky_jobs.out"
  expect_has 'stub: rerun pass' "the rerun's output tail is shown (-j $flaky_jobs)" "$WORK/flaky-j$flaky_jobs.out"
  expect_has 'TEST_ALL_COUNT=1' "the rerun-passing entry counts as one pass (-j $flaky_jobs)" "$WORK/flaky-j$flaky_jobs.out"
  rerun_count=$(grep -c '重跑：bash scripts/test-design-session.sh' "$WORK/flaky-j$flaky_jobs.err" 2>/dev/null || true)
  if [ "$rerun_count" = 1 ]; then
    record PASS "the flaky suite is rerun exactly once (-j $flaky_jobs)"
  else
    record FAIL "the flaky suite is rerun exactly once (-j $flaky_jobs)" "rerun lines=$rerun_count"
  fi
done

# The same suite fails twice → the entry fails like any other, both results are
# shown and the exit code is nonzero, under both run paths (票 #112, 票 #193 审查
# Spec (a)).
for flaky_jobs in 1 2; do
  STUB_FAIL=1 TEST_ALL_LIST_FILE=$WORK/flaky.list \
    bash "$MINI/scripts/test-all.sh" -j "$flaky_jobs" > "$WORK/flaky2-j$flaky_jobs.out" 2> "$WORK/flaky2-j$flaky_jobs.err"
  RUN_EXIT=$?
  expect_exit 1 "a flaky suite that fails twice exits nonzero (-j $flaky_jobs)"
  expect_has '第一次失败（退出码 1）：bash scripts/test-design-session.sh' "the first failure is shown on a second failure too (-j $flaky_jobs)" "$WORK/flaky2-j$flaky_jobs.out"
  expect_has '重跑仍失败  bash scripts/test-design-session.sh（退出码 1）' "the second failure is shown (-j $flaky_jobs)" "$WORK/flaky2-j$flaky_jobs.out"
  expect_has 'FAIL  bash scripts/test-design-session.sh（退出码 1）' "the entry is reported as FAIL after the second failure (-j $flaky_jobs)" "$WORK/flaky2-j$flaky_jobs.out"
  expect_has 'TEST_ALL_FAILED=1' "the twice-failing entry counts as one failure (-j $flaky_jobs)" "$WORK/flaky2-j$flaky_jobs.out"
done

# --- 票 #194: -j parallelism, the serial group and ordered output ------------

# An invalid -j value is a usage error (exit 64), never a silent default.
for bad_j in 0 -1 abc; do
  bash "$ALL" -j "$bad_j" > "$WORK/badj.out" 2> "$WORK/badj.err"
  RUN_EXIT=$?
  if [ "$RUN_EXIT" -eq 64 ]; then
    record PASS "an invalid -j value exits 64: $bad_j"
  else
    record FAIL "an invalid -j value exits 64: $bad_j" "exit=$RUN_EXIT"
  fi
done

# A negative value is a value, not another option: the error says the value must
# be a positive integer instead of falling through as an unknown option (票 #193
# 审查 Standards 3).
bash "$ALL" -j -1 > "$WORK/badj-neg.out" 2> "$WORK/badj-neg.err"
RUN_EXIT=$?
expect_exit 64 '-j -1 exits 64'
expect_has 'test-all.sh: -j 的取值必须是正整数：-1' '-j -1 says the value must be a positive integer' "$WORK/badj-neg.err"
expect_not_has 'unknown option' '-j -1 is not reported as an unknown option' "$WORK/badj-neg.err"

# The default parallelism is half the CPU count, at least 1. The CPU count is
# pinned here so the case does not depend on the machine: four CPUs give a
# default of two and the parallel header says so (User Story 10; 票 #193 审查
# Spec (c)1).
NUMBER_OF_PROCESSORS=4 TEST_ALL_LIST_FILE=$WORK/pass.list run_all "$WORK/jdefault.out" "$WORK/jdefault.err"
expect_exit 0 'a run with no -j uses the default parallelism'
if grep -Fq '并行度 2' "$WORK/jdefault.out"; then
  record PASS 'the default parallelism is half of four CPUs'
else
  record FAIL 'the default parallelism is half of four CPUs' "$(grep -o '并行度 [0-9]*' "$WORK/jdefault.out")"
fi

# Three CPUs give a default of one, which takes the serial branch: the header
# says the run goes one at a time and never prints a 并行度 line (票 #193 审查
# Spec (c)1).
NUMBER_OF_PROCESSORS=3 TEST_ALL_LIST_FILE=$WORK/pass.list run_all "$WORK/jserial.out" "$WORK/jserial.err"
expect_exit 0 'a run with no -j on three CPUs still passes'
if grep -Fq '逐项串行跑' "$WORK/jserial.out" && ! grep -Fq '并行度' "$WORK/jserial.out"; then
  record PASS 'three CPUs take the serial header without a parallelism line'
else
  record FAIL 'three CPUs take the serial header without a parallelism line' "$(grep -o '并行度 [0-9]*' "$WORK/jserial.out")"
fi

# -j N is honored, the failure tail survives, and the results stay in list order.
TEST_ALL_LIST_FILE=$WORK/mixed.list run_all "$WORK/j3.out" "$WORK/j3.err" -j 3
expect_exit 1 'a -j run with a failing entry exits nonzero'
expect_has '并行度 3' 'the -j value is reported in the run header' "$WORK/j3.out"
expect_has 'failure marker: boom' 'a -j run still shows the failing tail' "$WORK/j3.out"
expect_has 'TEST_ALL_FAILED=1' 'a -j run still reports the failure count' "$WORK/j3.out"
grep -E '^\[[0-9]+/[0-9]+\] (PASS|FAIL)  ' "$WORK/j3.out" |
  sed -E -e 's/^\[[0-9]+\/[0-9]+\] (PASS|FAIL)  //' -e 's/（退出码 [0-9]+）$//' > "$WORK/j3.order"
if cmp -s "$WORK/j3.order" "$WORK/mixed.list"; then
  record PASS 'a -j run prints its results in list order'
else
  record FAIL 'a -j run prints its results in list order' "$(tr '\n' '|' < "$WORK/j3.order")"
fi

# Two failing suites run together would interleave if their output were
# streamed; captured per suite and printed in list order, each tail is one
# contiguous block (票 #194).
cat > "$WORK/noisy-a.sh" <<'EOF'
#!/usr/bin/env bash
for i in 1 2 3; do echo "AAA$i"; sleep 0.05; done
echo "noisy-a marker: a-boom"
exit 4
EOF
cat > "$WORK/noisy-b.sh" <<'EOF'
#!/usr/bin/env bash
for i in 1 2 3; do echo "BBB$i"; sleep 0.05; done
echo "noisy-b marker: b-boom"
exit 5
EOF
chmod +x "$WORK/noisy-a.sh" "$WORK/noisy-b.sh"
printf 'bash %s/noisy-a.sh\nbash %s/noisy-b.sh\n' "$WORK" "$WORK" > "$WORK/noisy.list"
TEST_ALL_LIST_FILE=$WORK/noisy.list run_all "$WORK/noisy.out" "$WORK/noisy.err" -j 2
expect_exit 1 'two failing parallel suites exit nonzero'
expect_has 'noisy-a marker: a-boom' "the first suite's tail is shown" "$WORK/noisy.out"
expect_has 'noisy-b marker: b-boom' "the second suite's tail is shown" "$WORK/noisy.out"
got_order=$(grep -E 'AAA[0-9]|BBB[0-9]' "$WORK/noisy.out" | sed 's/^ *//' | tr '\n' ' ')
if [ "$got_order" = 'AAA1 AAA2 AAA3 BBB1 BBB2 BBB3 ' ]; then
  record PASS 'parallel suite output does not interleave: each tail is contiguous and in list order'
else
  record FAIL 'parallel suite output does not interleave: each tail is contiguous and in list order' "$got_order"
fi

# -j 1 is the previous one-at-a-time run, byte for byte apart from timing: every
# entry in list order, the old header line and the old stderr progress lines.
# The expected stdout below is the pre-#194 shape; only the log directory is
# normalized, and timing is never compared (票 #193 审查 取舍 1 选 A).
TEST_ALL_LIST_FILE=$WORK/mixed.list run_all "$WORK/j1.out" "$WORK/j1.err" -j 1
expect_exit 1 'a -j 1 run with a failing entry exits nonzero'
sed -E -e 's#（日志在 [^；]+；#（日志在 <LOG>；#' -e 's#^Scratch retained: .*#Scratch retained: <LOG>#' \
  "$WORK/j1.out" > "$WORK/j1.norm"
cat > "$WORK/j1.expected" <<EOF
test-all.sh: 自测 3 项（日志在 <LOG>；逐项串行跑，全量要跑十几分钟）
[1/3] PASS  bash $WORK/pass.sh
[2/3] PASS  bash $WORK/skip.sh
        SKIP permission check (Windows chmod semantics)
[3/3] FAIL  bash $WORK/fail.sh（退出码 3）
        about to fail
        failure marker: boom
test-all.sh: 自测 3 项：2 项通过，1 项失败（bash $WORK/fail.sh）
TEST_ALL_COUNT=2
TEST_ALL_FAILED=1
Scratch retained: <LOG>
EOF
if diff -u "$WORK/j1.expected" "$WORK/j1.norm" > "$WORK/j1.diff" 2>&1; then
  record PASS '-j 1 stdout matches the previous one-at-a-time output'
else
  record FAIL '-j 1 stdout matches the previous one-at-a-time output' "$(head -n 5 "$WORK/j1.diff" | tr '\n' '|')"
fi
cat > "$WORK/j1.err.expected" <<EOF
test-all.sh: 自测 1/3：bash $WORK/pass.sh
test-all.sh: 自测 2/3：bash $WORK/skip.sh
test-all.sh: 自测 3/3：bash $WORK/fail.sh
EOF
if diff -u "$WORK/j1.err.expected" "$WORK/j1.err" > "$WORK/j1.err.diff" 2>&1; then
  record PASS '-j 1 stderr keeps the previous progress lines in list order'
else
  record FAIL '-j 1 stderr keeps the previous progress lines in list order' "$(head -n 5 "$WORK/j1.err.diff" | tr '\n' '|')"
fi

# With stdout and stderr on one stream (`2>&1`, a terminal or CI log), every
# result line still follows its own progress line: the old one-at-a-time order,
# not "all progress first, all results after" (票 #193 审查 Spec (c)2, 取舍 2
# 选 A).
TEST_ALL_LIST_FILE=$WORK/mixed.list bash "$ALL" -j 1 > "$WORK/j1-merged.log" 2>&1
RUN_EXIT=$?
expect_exit 1 '-j 1 on a merged stream still exits nonzero'
grep -E '^test-all.sh: 自测 [0-9]+/[0-9]+：|^\[[0-9]+/[0-9]+\] ' \
  "$WORK/j1-merged.log" > "$WORK/j1-merged.order"
cat > "$WORK/j1-merged.expected" <<EOF
test-all.sh: 自测 1/3：bash $WORK/pass.sh
[1/3] PASS  bash $WORK/pass.sh
test-all.sh: 自测 2/3：bash $WORK/skip.sh
[2/3] PASS  bash $WORK/skip.sh
test-all.sh: 自测 3/3：bash $WORK/fail.sh
[3/3] FAIL  bash $WORK/fail.sh（退出码 3）
EOF
if diff -u "$WORK/j1-merged.expected" "$WORK/j1-merged.order" > "$WORK/j1-merged.diff" 2>&1; then
  record PASS '-j 1 merged stdout+stderr keeps progress then result per entry'
else
  record FAIL '-j 1 merged stdout+stderr keeps progress then result per entry' "$(head -n 8 "$WORK/j1-merged.diff" | tr '\n' '|')"
fi

# A flaky entry that fails once and passes its rerun keeps the pre-#194 order
# on a merged stdout+stderr too: the first-failure block and tail, then the
# rerun line, then the rerun result and tail. Only the log directory is
# normalized; timing is never compared (票 #193 审查 Spec (c)1).
cat > "$MINI/scripts/test-design-session.sh" <<'EOF'
#!/usr/bin/env bash
if [ ! -e "${STUB_ONCE_MARKER:?}" ]; then
  : > "$STUB_ONCE_MARKER"
  echo "stub: first-run failure"
  exit 1
fi
echo "stub: rerun pass"
exit 0
EOF
chmod +x "$MINI/scripts/test-design-session.sh"
STUB_ONCE_MARKER=$WORK/j1-flaky.marker TEST_ALL_LIST_FILE=$WORK/flaky.list \
  bash "$MINI/scripts/test-all.sh" -j 1 > "$WORK/j1-flaky.log" 2>&1
RUN_EXIT=$?
expect_exit 0 '-j 1 with a flaky suite that passes on its rerun exits zero'
sed -E -e 's#（日志在 [^；]+；#（日志在 <LOG>；#' -e 's#^Scratch retained: .*#Scratch retained: <LOG>#' \
  "$WORK/j1-flaky.log" > "$WORK/j1-flaky.norm"
cat > "$WORK/j1-flaky.expected" <<EOF
test-all.sh: 自测 1 项（日志在 <LOG>；逐项串行跑，全量要跑十几分钟）
test-all.sh: 自测 1/1：bash scripts/test-design-session.sh
[1/1] 第一次失败（退出码 1）：bash scripts/test-design-session.sh，输出末尾：
        stub: first-run failure
test-all.sh: 自测 1/1 重跑：bash scripts/test-design-session.sh（第 62 条记过抖动的套件，原样重跑一次）
[1/1] 重跑通过  bash scripts/test-design-session.sh
        stub: rerun pass
[1/1] PASS  bash scripts/test-design-session.sh
test-all.sh: 自测 1 项全部通过
TEST_ALL_COUNT=1
Scratch retained: <LOG>
EOF
if diff -u "$WORK/j1-flaky.expected" "$WORK/j1-flaky.norm" > "$WORK/j1-flaky.diff" 2>&1; then
  record PASS '-j 1 rerun output matches the previous one-at-a-time order'
else
  record FAIL '-j 1 rerun output matches the previous one-at-a-time order' "$(head -n 8 "$WORK/j1-flaky.diff" | tr '\n' '|')"
fi

# -j 1 does not move the serial group behind a parallel phase: the serial
# command comes first here, so a two-phase run would announce entry 2 before
# entry 1 (票 #193 审查 Spec (c)1).
cat > "$MINI/scripts/test-design-session.sh" <<'EOF'
#!/usr/bin/env bash
echo "serial stub in -j 1"
exit 0
EOF
chmod +x "$MINI/scripts/test-design-session.sh"
printf 'bash scripts/test-design-session.sh\nbash %s/pass.sh\n' "$WORK" > "$WORK/j1-serial.list"
TEST_ALL_LIST_FILE=$WORK/j1-serial.list bash "$MINI/scripts/test-all.sh" -j 1 \
  > "$WORK/j1-serial.out" 2> "$WORK/j1-serial.err"
RUN_EXIT=$?
expect_exit 0 '-j 1 runs the serial group in list order and exits zero'
cat > "$WORK/j1-serial.err.expected" <<EOF
test-all.sh: 自测 1/2：bash scripts/test-design-session.sh
test-all.sh: 自测 2/2：bash $WORK/pass.sh
EOF
if diff -u "$WORK/j1-serial.err.expected" "$WORK/j1-serial.err" > "$WORK/j1-serial.err.diff" 2>&1; then
  record PASS '-j 1 keeps the serial group in list order'
else
  record FAIL '-j 1 keeps the serial group in list order' "$(head -n 5 "$WORK/j1-serial.err.diff" | tr '\n' '|')"
fi

# A list whose parallel segment is empty (only serial entries) or whose serial
# segment is empty (only parallel entries) must not run an empty extra entry:
# the loop's command substitution leaves one blank line, which used to read as
# index 0 and print a bogus `自测 0/N：` progress line (and run `env` with no
# command, writing the whole environment into a retained log) (票 #193 审查
# Standards 1).
printf 'bash scripts/test-design-session.sh\n' > "$WORK/serial-only.list"
TEST_ALL_LIST_FILE=$WORK/serial-only.list bash "$MINI/scripts/test-all.sh" -j 2 \
  > "$WORK/serial-only.out" 2> "$WORK/serial-only.err"
RUN_EXIT=$?
expect_exit 0 'a list of only serial entries runs and exits zero'
expect_not_has '自测 0/' 'an empty parallel segment never prints a zero-index progress line' "$WORK/serial-only.err"
printf 'bash %s/pass.sh\n' "$WORK" > "$WORK/parallel-only.list"
TEST_ALL_LIST_FILE=$WORK/parallel-only.list bash "$MINI/scripts/test-all.sh" -j 2 \
  > "$WORK/parallel-only.out" 2> "$WORK/parallel-only.err"
RUN_EXIT=$?
expect_exit 0 'a list of only parallel entries runs and exits zero'
expect_not_has '自测 0/' 'an empty serial segment never prints a zero-index progress line' "$WORK/parallel-only.err"

# An empty list is still an error under -j (票 #194).
TEST_ALL_LIST_FILE=$WORK/empty.list run_all "$WORK/empty-j.out" "$WORK/empty-j.err" -j 2
expect_exit 1 'an empty list with -j still exits nonzero'
expect_has '自测清单为空' 'an empty list with -j names the empty list' "$WORK/empty-j.err"

# The serial group starts only after every parallel entry has finished. The
# serial entry (the exact design-session command, recognized as serial) fails
# unless the slow parallel stand-in has already dropped its marker, so a run
# that started the serial group alongside parallelism turns red (票 #194).
SERIAL_MARKER=$WORK/serial.marker
cat > "$WORK/slow-parallel.sh" <<'EOF'
#!/usr/bin/env bash
sleep 0.3
: > "${SERIAL_MARKER:?}"
echo "slow parallel finished"
exit 0
EOF
chmod +x "$WORK/slow-parallel.sh"
cat > "$MINI/scripts/test-design-session.sh" <<'EOF'
#!/usr/bin/env bash
if [ ! -e "${SERIAL_MARKER:?}" ]; then
  echo "serial entry started before the parallel entry finished"
  exit 1
fi
echo "serial entry started after the parallel entry finished"
exit 0
EOF
chmod +x "$MINI/scripts/test-design-session.sh"
printf 'bash scripts/test-design-session.sh\nbash %s/slow-parallel.sh\n' "$WORK" > "$WORK/serial.list"
SERIAL_MARKER=$SERIAL_MARKER TEST_ALL_LIST_FILE=$WORK/serial.list \
  bash "$MINI/scripts/test-all.sh" -j 2 > "$WORK/serial.out" 2> "$WORK/serial.err"
RUN_EXIT=$?
expect_exit 0 'the serial group starts after every parallel entry finished'
expect_has 'PASS  bash scripts/test-design-session.sh' 'the serial entry passes once the parallel entry is done' "$WORK/serial.out"
expect_not_has 'serial entry started before' 'the serial entry never starts before the parallel entry ends' "$WORK/serial.out"

# --- 票 #261: 逐套件结果索引、失败断言标识与证据目录 -----------------------

# A run leaves a machine-readable index and a run record in the evidence
# directory TEST_ALL_EVIDENCE_DIR names: command, result, exit code, SKIP
# reason, log location and failure signature per suite, plus the run's own
# start/end/status/counts. An unrecognisable failure still gets a signature
# (the synthetic `<suite>:no-failure-line:exit=<rc>`), so no FAIL can vanish
# from a diff (规格 #252 结果索引 / 失败断言标识).
EV=$WORK/evidence-mixed
TEST_ALL_EVIDENCE_DIR=$EV TEST_ALL_LIST_FILE=$WORK/mixed.list run_all \
  "$WORK/evidence.out" "$WORK/evidence.err" -j 1
expect_exit 1 'a run with an evidence dir still exits nonzero on a failure'
if [ -f "$EV/results.jsonl" ]; then
  record PASS 'the run writes results.jsonl into the evidence dir'
else
  record FAIL 'the run writes results.jsonl into the evidence dir' "missing $EV/results.jsonl"
fi
expect_has '"status":"completed"' 'the run record says the run completed' "$EV/run.json"
expect_has '"incomplete":false' 'a completed run is not marked incomplete' "$EV/run.json"
expect_has '"total":3' 'the run record carries the entry count' "$EV/run.json"
expect_has '"passed":2' 'the run record counts the passes' "$EV/run.json"
expect_has '"failed":1' 'the run record counts the failures' "$EV/run.json"
expect_has '"command":"bash '"$WORK"'/pass.sh"' 'the index records each command' "$EV/results.jsonl"
expect_has '"result":"PASS"' 'the index records a pass' "$EV/results.jsonl"
expect_has '"result":"FAIL"' 'the index records a failure' "$EV/results.jsonl"
expect_has '"exit_code":3' 'the index records the failing exit code' "$EV/results.jsonl"
expect_has 'no-failure-line:exit=3' 'an unrecognisable failure gets the synthetic signature' "$EV/results.jsonl"
expect_has '"failure_signatures":["bash '"$WORK"'/fail.sh:no-failure-line:exit=3"]' \
  'the synthetic signature also enters the failure_signatures list' "$EV/results.jsonl"
no_sig=$(grep -F '"result":"FAIL"' "$EV/results.jsonl" | grep -Fvc '"failure_signature":"' || true)
if [ "${no_sig:-0}" = 0 ]; then
  record PASS 'every FAIL suite carries at least one failure signature'
else
  record FAIL 'every FAIL suite carries at least one failure signature' "$no_sig without one"
fi
expect_has '"skip_reason":"permission check (Windows chmod semantics)"' 'the index carries a SKIP reason' "$EV/results.jsonl"

# A SKIP line can carry a tab or a CR (a CRLF suite log). The index row must
# still be valid JSON: the escape turns them into \t / \r rather than embedding
# raw control bytes (票 #264 审查 Spec (c)1).
cat > "$WORK/skip-ctrl.sh" <<'EOF'
#!/usr/bin/env bash
printf 'SKIP reason with\ttab and CR\r\n'
exit 0
EOF
chmod +x "$WORK/skip-ctrl.sh"
printf 'bash %s/skip-ctrl.sh\n' "$WORK" > "$WORK/skip-ctrl.list"
EVSC=$WORK/evidence-skip-ctrl
TEST_ALL_EVIDENCE_DIR=$EVSC TEST_ALL_LIST_FILE=$WORK/skip-ctrl.list run_all \
  "$WORK/skip-ctrl.out" "$WORK/skip-ctrl.err" -j 1
expect_exit 0 'a SKIP line with control characters still passes'
if node -e '
  const fs = require("fs");
  for (const line of fs.readFileSync(process.argv[1], "utf8").split("\n")) {
    if (line.trim()) JSON.parse(line);
  }
' "$EVSC/results.jsonl"; then
  record PASS 'a SKIP line with control characters keeps the index row valid JSON'
else
  record FAIL 'a SKIP line with control characters keeps the index row valid JSON' "invalid results.jsonl"
fi
expect_has 'with\ttab' 'the index escapes the tab in the SKIP line' "$EVSC/results.jsonl"
# The CR escape moved from an end-to-end needle to a direct call on the
# shipped escaper. On the Windows runner the row is strict JSON with the tab
# escaped and no CR anywhere (runs 49034134001 and 49049680745, both failing
# this needle): between the suite log and json_escape the SKIP line is read
# by grep, command substitution, a heredoc and `read`, and one of those MSYS
# readers normalizes a CRLF line's CR away -- the byte never reaches the
# escaper, so an end-to-end needle can only ever match where every reader is
# byte-true (the POSIX side), not on the platform whose log plumbing is not.
# The escaper's CR duty is real on every platform, so it is pinned here the
# way the LF block below pins the LF duty: the function exactly as
# test-all.sh ships it, verbatim-extracted and invoked with an embedded CR.
sed -n '/^json_escape() {/,/^}/p' "$ALL" > "$WORK/json-escape-cr.sh"
cat >> "$WORK/json-escape-cr.sh" <<'EOF'
json_escape "$(printf 'reason with CR\r')"
EOF
cr_escaped=$(bash "$WORK/json-escape-cr.sh")
if [ "$cr_escaped" = "$(printf 'reason with CR\\r')" ]; then
  record PASS 'json_escape turns an embedded CR into \\r instead of deleting it'
else
  record FAIL 'json_escape turns an embedded CR into \\r instead of deleting it' "got $(printf '%q' "$cr_escaped")"
fi

# The LF byte itself must become \n, not vanish: #299 promised standard CR/LF
# escaping and the control class used to delete it instead (审查 3 取舍 1 A).
# No suite path feeds json_escape a multi-line value today -- a SKIP line ends
# at the LF -- so this is a unit call on the function exactly as test-all.sh
# ships it: lifted verbatim into a scratch script and invoked with an embedded
# LF.
sed -n '/^json_escape() {/,/^}/p' "$ALL" > "$WORK/json-escape-lf.sh"
cat >> "$WORK/json-escape-lf.sh" <<'EOF'
json_escape "$(printf 'line one\nline two')"
EOF
lf_escaped=$(bash "$WORK/json-escape-lf.sh")
if [ "$lf_escaped" = "$(printf 'line one\\nline two')" ]; then
  record PASS 'json_escape turns an embedded LF into \\n instead of deleting it'
else
  record FAIL 'json_escape turns an embedded LF into \\n instead of deleting it' "got $(printf '%q' "$lf_escaped")"
fi
if [ -f "$EV/logs/03.log" ]; then
  record PASS "a failing suite's full log is copied into the evidence dir"
else
  record FAIL "a failing suite's full log is copied into the evidence dir" 'missing logs/03.log'
fi
if [ -e "$EV/logs/01.log" ] || [ -e "$EV/logs/02.log" ]; then
  record FAIL "passing suites' full logs are not copied" 'a passing suite log is present'
else
  record PASS "passing suites' full logs are not copied"
fi
# The evidence dir adds files, never terminal output: the same -j 1 run reads
# exactly like the one without it (normalized only for the log directory).
sed -E -e 's#（日志在 [^；]+；#（日志在 <LOG>；#' -e 's#^Scratch retained: .*#Scratch retained: <LOG>#' \
  "$WORK/evidence.out" > "$WORK/evidence.norm"
if diff -u "$WORK/j1.norm" "$WORK/evidence.norm" > "$WORK/evidence.diff" 2>&1; then
  record PASS 'the evidence dir adds no terminal output'
else
  record FAIL 'the evidence dir adds no terminal output' "$(head -n 5 "$WORK/evidence.diff" | tr '\n' '|')"
fi

# The three failure-line families the spec names, each pinned directly: a shell
# `FAIL ` line, a python unittest `FAIL:` / `ERROR:` line and a node assertion
# failure line. The first recognised line in the log is the one the signature
# carries.
cat > "$WORK/shell-fail.sh" <<'EOF'
#!/usr/bin/env bash
echo "detail before the assertion"
echo "FAIL board case: literal-only bodies publish successfully"
exit 1
EOF
cat > "$WORK/py-fail.sh" <<'EOF'
#!/usr/bin/env bash
echo "Traceback (most recent call last):"
echo "ERROR: test_scan (test_scan.ScanTests)"
echo "UnicodeEncodeError: could not encode"
exit 1
EOF
cat > "$WORK/node-fail.sh" <<'EOF'
#!/usr/bin/env bash
echo "AssertionError [ERR_ASSERTION]: expected exit 0, got 1"
echo "    at Object.<anonymous> (/tmp/hook-run/hooks/test-land-push-guard.js:665:3)"
exit 1
EOF
chmod +x "$WORK/shell-fail.sh" "$WORK/py-fail.sh" "$WORK/node-fail.sh"
printf 'bash %s/shell-fail.sh\nbash %s/py-fail.sh\nbash %s/node-fail.sh\n' \
  "$WORK" "$WORK" "$WORK" > "$WORK/families.list"
EV=$WORK/evidence-families
TEST_ALL_EVIDENCE_DIR=$EV TEST_ALL_LIST_FILE=$WORK/families.list run_all \
  "$WORK/families.out" "$WORK/families.err" -j 1
expect_exit 1 'the three failing families exit nonzero'
expect_has '"failure_signature":"bash '"$WORK"'/shell-fail.sh:FAIL board case: literal-only bodies publish successfully"' \
  'a shell FAIL line becomes the failure signature' "$EV/results.jsonl"
expect_has '"failure_signature":"bash '"$WORK"'/py-fail.sh:ERROR: test_scan (test_scan.ScanTests)"' \
  'a python unittest ERROR line becomes the failure signature' "$EV/results.jsonl"
expect_has '"failure_signature":"bash '"$WORK"'/node-fail.sh:AssertionError [ERR_ASSERTION]: expected exit 0, got 1"' \
  'a node assertion failure line becomes the failure signature' "$EV/results.jsonl"

# The per-suite signature and failure-line caps are generous enough not to blind
# the diff: a suite with 12 distinct failures keeps the 12th (the old cap was
# 10), so a failure added later in a busy suite is still compared against the
# baseline (票 #264 取舍 5A).
cat > "$WORK/many-fail.sh" <<'EOF'
#!/usr/bin/env bash
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do echo "FAIL many case $i"; done
exit 1
EOF
chmod +x "$WORK/many-fail.sh"
printf 'bash %s/many-fail.sh\n' "$WORK" > "$WORK/many.list"
EVMF=$WORK/evidence-many
TEST_ALL_EVIDENCE_DIR=$EVMF TEST_ALL_LIST_FILE=$WORK/many.list run_all \
  "$WORK/many.out" "$WORK/many.err" -j 1
expect_exit 1 'a suite with many failures still exits nonzero'
expect_has 'many case 12' 'the twelfth failure signature is kept (upper bound is above ten)' "$EVMF/results.jsonl"

# Normalizing strips timestamps, ANSI, CRLF, whitespace runs and temp paths, so
# the same assertion on the same platform gives the same signature on every run
# (规格 #252 失败断言标识).
cat > "$WORK/norm-fail.sh" <<'EOF'
#!/usr/bin/env bash
printf 'FAIL normalize case: at %s in /tmp/norm-%s/x at /home/runner/work/repo/repo/hooks/a.js%s\n' "${NORM_TS:?}" "${NORM_SALT:?}" "${NORM_CR:-}"
printf '\033[31mFAIL normalize ansi: at %s\033[0m\n' "$NORM_TS"
printf '  spaced     out    tail   \n'
printf 'FAIL drive backslash path C:\\Users\\runner\\AppData\\Local\\Temp\\norm-%s\\x\\a.js\n' "$NORM_SALT"
printf 'FAIL drive forward path C:/Users/runner/AppData/Local/Temp/norm-%s/x/a.js\n' "$NORM_SALT"
exit 1
EOF
chmod +x "$WORK/norm-fail.sh"
printf 'bash %s/norm-fail.sh\n' "$WORK" > "$WORK/norm.list"
NORM_TS=2026-12-08T10:00:00Z NORM_SALT=aaa TEST_ALL_EVIDENCE_DIR=$WORK/evidence-norm1 \
  TEST_ALL_LIST_FILE=$WORK/norm.list run_all "$WORK/norm1.out" "$WORK/norm1.err" -j 1
expect_exit 1 'the normalize fixture fails the first run'
norm_cr=$(printf '\r')
NORM_TS=2026-12-09T11:22:33Z NORM_SALT=bbb NORM_CR="$norm_cr" TEST_ALL_EVIDENCE_DIR=$WORK/evidence-norm2 \
  TEST_ALL_LIST_FILE=$WORK/norm.list run_all "$WORK/norm2.out" "$WORK/norm2.err" -j 1
expect_exit 1 'the normalize fixture fails the second run too'
sig1=$(sed -n 's/.*"failure_signature":"\([^"]*\)".*/\1/p' "$WORK/evidence-norm1/results.jsonl")
sig2=$(sed -n 's/.*"failure_signature":"\([^"]*\)".*/\1/p' "$WORK/evidence-norm2/results.jsonl")
if [ -n "$sig1" ] && [ "$sig1" = "$sig2" ]; then
  record PASS 'the same assertion twice gets the same failure signature'
else
  record FAIL 'the same assertion twice gets the same failure signature' "[$sig1] vs [$sig2]"
fi
if [ "$sig1" = "bash $WORK/norm-fail.sh:FAIL normalize case: at <TS> in <TMP>/x at <REPO>" ]; then
  record PASS 'the signature drops the timestamp, ANSI, CRLF and temp path'
else
  record FAIL 'the signature drops the timestamp, ANSI, CRLF and temp path' "[$sig1]"
fi
# A Windows temp path carries one random directory under `…\Temp` (both slash
# styles) and must normalize to `<TMP>` plus that layer removed, so two runs with
# different random salts keep the same identity (票 #264 审查 Spec (c)2).
norm_sigs() { # <results.jsonl> -- one failure signature per line
  node -e '
    const fs = require("fs");
    for (const l of fs.readFileSync(process.argv[1], "utf8").split("\n")) {
      if (!l.trim()) continue;
      const o = JSON.parse(l);
      if (o.type === "suite") for (const s of (o.failure_signatures || [])) process.stdout.write(s + "\n");
    }
  ' "$1"
}
list1=$(norm_sigs "$WORK/evidence-norm1/results.jsonl")
list2=$(norm_sigs "$WORK/evidence-norm2/results.jsonl")
if [ -n "$list1" ] && [ "$list1" = "$list2" ]; then
  record PASS 'the whole signature list is identical across runs (drive-letter temp dirs normalized)'
else
  record FAIL 'the whole signature list is identical across runs (drive-letter temp dirs normalized)' "$(printf '%s\n---\n%s' "$list1" "$list2" | tr '\n' '|')"
fi
if printf '%s\n' "$list1" | grep -Fq 'FAIL drive backslash path <TMP>\x\a.js' &&
   printf '%s\n' "$list1" | grep -Fq 'FAIL drive forward path <TMP>/x/a.js'; then
  record PASS 'a drive-letter temp path absorbs its random directory beside <TMP>'
else
  record FAIL 'a drive-letter temp path absorbs its random directory beside <TMP>' "$(printf '%s' "$list1" | tr '\n' '|')"
fi
if printf '%s\n' "$list1" | grep -Fq 'norm-aaa'; then
  record FAIL 'the Windows temp random salt never reaches the signature' "$(printf '%s' "$list1" | tr '\n' '|')"
else
  record PASS 'the Windows temp random salt never reaches the signature'
fi

# 拍板 A（规格 #253）：`ls -l` 的日期（`Dec  8 20:58` 双空格、`Dec 9 04:51` 单空格）
# 与时间戳目录名（`install-YYYYMMDD-HHMMSS` 的 6 位 HHMMSS，以及 Run 目录用的
# `-YYYYMMDD-HHMM` 4 位 HHMM）也归一成 `<TS>`，normalize 幂等且
# 不误伤普通数字。直接对共享库的 normalize_failure_line 做单元断言：日期规则必须
# 自己容下 `[[:space:]]+`，因为只在 subs 尾部才做空格归并，单/双空格两种形态都要
# 命中。
norm_case() { # <name> <input> <expected>
  local got
  got=$(normalize_failure_line "$ROOT" "$2")
  if [ "$got" = "$3" ]; then
    record PASS "$1"
  else
    record FAIL "$1" "[$got] != [$3]"
  fi
}
norm_case 'an ls -l date with a one-digit single-spaced day normalizes to <TS>' \
  'FAIL ls date: Dec 9 04:51 tail' 'FAIL ls date: <TS> tail'
norm_case 'an ls -l date with a one-digit double-spaced day normalizes to <TS>' \
  'FAIL ls date: Dec  8 20:58 tail' 'FAIL ls date: <TS> tail'
norm_case 'an ls -l date with a two-digit day normalizes to <TS>' \
  'FAIL ls date: Nov 12 03:07 tail' 'FAIL ls date: <TS> tail'
norm_case 'a timestamp scratch-directory name normalizes to install-<TS>' \
  'FAIL ts dir: install-20261209-045239/x' 'FAIL ts dir: install-<TS>/x'
norm_case 'a four-digit HHMM Run directory name normalizes to <TS>' \
  'FAIL run dir: implement-spec-split-20261209-0941-feature/x' \
  'FAIL run dir: implement-spec-split-<TS>-feature/x'
norm_case 'a five-digit tail also normalizes to <TS>' \
  'FAIL run dir: implement-spec-split-20261209-09412-feature/x' \
  'FAIL run dir: implement-spec-split-<TS>-feature/x'
norm_case 'a three-digit tail is not a timestamp directory name' \
  'FAIL run dir: implement-spec-split-20261209-094-feature/x' \
  'FAIL run dir: implement-spec-split-20261209-094-feature/x'
norm_case 'plain version numbers and counts are not touched' \
  'FAIL plain: version 1.2.3 count 12345' 'FAIL plain: version 1.2.3 count 12345'
# 幂等：一行已含 <REPO>/<TMP> 与残留 ls 日期，再归一一次结果不变——证据命令靠
# 这一点把冻结的旧基线签名重新归一（拍板 A 的实现理由）。
old_sig='FAIL old: at Dec  8 20:58 in <TMP>/x and <REPO> install-20261209-045239'
once=$(normalize_failure_line "$ROOT" "$old_sig")
twice=$(normalize_failure_line "$ROOT" "$once")
if [ "$once" = "$twice" ]; then
  record PASS 'normalize is idempotent on an already-normalized line'
else
  record FAIL 'normalize is idempotent on an already-normalized line' "[$once] vs [$twice]"
fi
norm_case 'a pass over an old-form signature strips the date and keeps the placeholders' \
  "$once" 'FAIL old: at <TS> in <TMP>/x and <REPO> install-<TS>'

# A flaky suite's index keeps both attempts: the first failure and the rerun,
# each with its own exit code and log (规格 #252 结果索引).
cat > "$MINI/scripts/test-design-session.sh" <<'EOF'
#!/usr/bin/env bash
if [ ! -e "${STUB_ONCE_MARKER:?}" ]; then
  : > "$STUB_ONCE_MARKER"
  echo "stub: first-run failure"
  exit 1
fi
echo "stub: rerun pass"
exit 0
EOF
chmod +x "$MINI/scripts/test-design-session.sh"
EV=$WORK/evidence-flaky
STUB_ONCE_MARKER=$WORK/evidence-flaky.marker TEST_ALL_EVIDENCE_DIR=$EV \
  TEST_ALL_LIST_FILE=$WORK/flaky.list bash "$MINI/scripts/test-all.sh" -j 1 \
  > "$WORK/evidence-flaky.out" 2> "$WORK/evidence-flaky.err"
RUN_EXIT=$?
expect_exit 0 'a flaky suite that passes its rerun exits zero with an evidence dir'
expect_has '"attempt":1,"exit_code":1' 'the index keeps the first failed attempt' "$EV/results.jsonl"
expect_has '"attempt":2,"exit_code":0' 'the index keeps the rerun result' "$EV/results.jsonl"
expect_has '"result":"PASS"' 'the rerun pass is the suite result' "$EV/results.jsonl"

# A suite that still fails after its rerun uploads both full logs, and its
# first failure and retry each carry a signature.
cat > "$MINI/scripts/test-design-session.sh" <<'EOF'
#!/usr/bin/env bash
echo "stub: always failing"
exit 1
EOF
chmod +x "$MINI/scripts/test-design-session.sh"
EV=$WORK/evidence-flaky-fail
TEST_ALL_EVIDENCE_DIR=$EV TEST_ALL_LIST_FILE=$WORK/flaky.list \
  bash "$MINI/scripts/test-all.sh" -j 2 > "$WORK/evidence-flaky-fail.out" 2> "$WORK/evidence-flaky-fail.err"
RUN_EXIT=$?
expect_exit 1 'a flaky suite that fails twice still exits nonzero with an evidence dir'
expect_has '"failure_signature":"bash scripts/test-design-session.sh:no-failure-line:exit=1"' \
  'the twice-failing suite gets the synthetic signature' "$EV/results.jsonl"
if [ -f "$EV/logs/01.first.log" ] && [ -f "$EV/logs/01.retry.log" ]; then
  record PASS 'both the first failure and the retry logs are uploaded'
else
  record FAIL 'both the first failure and the retry logs are uploaded' 'missing first/retry log'
fi

# A TERM (Ctrl-C or a CI timeout kill) must reap a still-running background
# suite, not leave it as an orphan (票 #193 审查 Standards 4). The index is
# created at startup and the run record says the run was cancelled (票 #261).
cat > "$WORK/sleeper.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s' "$$" > "${SLEEPER_PID_FILE:?}"
sleep 30
EOF
chmod +x "$WORK/sleeper.sh"
printf 'bash %s/sleeper.sh\n' "$WORK" > "$WORK/slow.list"
SLEEPER_PID_FILE=$WORK/sleeper.pid TEST_ALL_EVIDENCE_DIR=$WORK/trap-evidence \
  TEST_ALL_LIST_FILE=$WORK/slow.list \
  bash "$ALL" -j 2 > "$WORK/trap.out" 2> "$WORK/trap.err" &
trap_wrapper=$!
i=0
while [ "$i" -lt 200 ] && [ ! -s "$WORK/sleeper.pid" ]; do sleep 0.05; i=$((i + 1)); done
sleeper_pid=$(cat "$WORK/sleeper.pid" 2>/dev/null || true)
kill -TERM "$trap_wrapper" 2>/dev/null || true
wait "$trap_wrapper"
RUN_EXIT=$?
expect_exit 143 'a TERM interrupt exits 143'
i=0
while [ "$i" -lt 200 ] && kill -0 "$sleeper_pid" 2>/dev/null; do sleep 0.05; i=$((i + 1)); done
if [ -n "$sleeper_pid" ] && ! kill -0 "$sleeper_pid" 2>/dev/null; then
  record PASS 'the trap reaps a background suite on TERM'
else
  record FAIL 'the trap reaps a background suite on TERM' "pid=${sleeper_pid:-unset} still running"
  [ -z "$sleeper_pid" ] || kill "$sleeper_pid" 2>/dev/null || true
fi
if [ -f "$WORK/trap-evidence/results.jsonl" ]; then
  record PASS 'the index file exists from the start of a cancelled run'
else
  record FAIL 'the index file exists from the start of a cancelled run' 'missing results.jsonl'
fi
expect_has '"status":"cancelled"' 'a TERM leaves the run record cancelled' "$WORK/trap-evidence/run.json"
expect_has '"incomplete":true' 'a cancelled run is marked incomplete' "$WORK/trap-evidence/run.json"

printf 'Summary: %d passed, %d failed\n' "$PASSED" "$FAILED"
printf 'TEST_ALL_TEST_COUNT=%d\n' "$PASSED"
[ "$FAILED" -eq 0 ] || printf 'TEST_ALL_TEST_FAILED=%d\n' "$FAILED"
printf 'Scratch retained: %s\n' "$WORK"
[ "$FAILED" -eq 0 ]

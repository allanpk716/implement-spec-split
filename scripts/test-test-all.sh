#!/usr/bin/env bash
# Tests the unified entry point scripts/test-all.sh (票 #112): --print-tests
# prints the commands in order, a run prints PASS / FAIL per entry (every SKIP
# line with its reason), a failure makes the exit code nonzero, an all-pass run
# exits zero, DELEGATE_GUARD_DISABLE is dropped, an empty list is an error, and
# TEST_ALL_LIST_FILE swaps in a small list so this test never runs the real
# suite (which would run it too). The list carries the five tests that used to
# sit outside it, and a `python3` entry runs as `python` where that is the only
# name. The one entry test-all.sh reruns on failure is exercised against a
# scratch copy with a flaky stub, never the real suite.
#
# Its own self-report line is TEST_ALL_TEST_COUNT, not the name MAINTAINING 第
# 550 行 derives from the script name (TEST_ALL_COUNT): that line is already
# scripts/test-all.sh's own count, so this test's count takes the longer name to
# stay distinct from the script it tests (票 #112).

set -u

# A TEST_ALL_LIST_FILE exported by the caller would swap the built-in list these
# assertions read; drop it here (a run that wants one passes it explicitly) (票
# #112).
unset TEST_ALL_LIST_FILE

ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
# shellcheck source=lib-platform.sh
source "$ROOT/scripts/lib-platform.sh"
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

run_all() { # outfile errfile
  TEST_ALL_LIST_FILE="${TEST_ALL_LIST_FILE:-}" bash "$ALL" > "$1" 2> "$2"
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
FLASH_ORCHESTRATOR=1 TEST_ALL_LIST_FILE=$WORK/v1.list run_all "$WORK/flash.out" "$WORK/flash.err"
expect_exit 0 'a flash session skips the V1 entry and exits zero'
expect_has 'SKIP  bash scripts/selftest-codex.sh --only V1' 'the flash skip names the V1 entry' "$WORK/flash.out"
expect_has 'TEST_ALL_SKIPPED=1' 'the flash skip is counted as skipped, not passed' "$WORK/flash.out"
expect_not_has 'PASS  bash scripts/selftest-codex.sh --only V1' 'the skipped V1 entry is not reported as a pass' "$WORK/flash.out"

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
# both results are shown (票 #112).
MINI=$WORK/mini
mkdir -p "$MINI/scripts"
cp "$ALL" "$MINI/scripts/test-all.sh"
cp "$ROOT/scripts/lib-platform.sh" "$MINI/scripts/lib-platform.sh"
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
STUB_ONCE_MARKER=$WORK/flaky.marker TEST_ALL_LIST_FILE=$WORK/flaky.list \
  bash "$MINI/scripts/test-all.sh" > "$WORK/flaky.out" 2> "$WORK/flaky.err"
RUN_EXIT=$?
expect_exit 0 'a flaky suite that passes on its rerun exits zero'
expect_has '第一次失败（退出码 1）：bash scripts/test-design-session.sh' 'the first failure is shown' "$WORK/flaky.out"
expect_has 'stub: first-run failure' "the first run's output tail is shown" "$WORK/flaky.out"
expect_has '重跑通过  bash scripts/test-design-session.sh' 'the rerun result is shown' "$WORK/flaky.out"
expect_has 'stub: rerun pass' "the rerun's output tail is shown" "$WORK/flaky.out"
expect_has 'TEST_ALL_COUNT=1' 'the rerun-passing entry counts as one pass' "$WORK/flaky.out"

# The same suite fails twice → the entry fails like any other, both results are
# shown and the exit code is nonzero (票 #112).
STUB_FAIL=1 TEST_ALL_LIST_FILE=$WORK/flaky.list \
  bash "$MINI/scripts/test-all.sh" > "$WORK/flaky2.out" 2> "$WORK/flaky2.err"
RUN_EXIT=$?
expect_exit 1 'a flaky suite that fails twice exits nonzero'
expect_has '第一次失败（退出码 1）：bash scripts/test-design-session.sh' 'the first failure is shown on a second failure too' "$WORK/flaky2.out"
expect_has '重跑仍失败  bash scripts/test-design-session.sh（退出码 1）' 'the second failure is shown' "$WORK/flaky2.out"
expect_has 'FAIL  bash scripts/test-design-session.sh（退出码 1）' 'the entry is reported as FAIL after the second failure' "$WORK/flaky2.out"
expect_has 'TEST_ALL_FAILED=1' 'the twice-failing entry counts as one failure' "$WORK/flaky2.out"

printf 'Summary: %d passed, %d failed\n' "$PASSED" "$FAILED"
printf 'TEST_ALL_TEST_COUNT=%d\n' "$PASSED"
[ "$FAILED" -eq 0 ] || printf 'TEST_ALL_TEST_FAILED=%d\n' "$FAILED"
printf 'Scratch retained: %s\n' "$WORK"
[ "$FAILED" -eq 0 ]

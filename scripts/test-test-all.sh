#!/usr/bin/env bash
# Tests the unified entry point scripts/test-all.sh (票 #112): --print-tests
# prints the commands in order, a run prints PASS / FAIL per entry (every SKIP
# line with its reason), a failure makes the exit code nonzero, an all-pass run
# exits zero, DELEGATE_GUARD_DISABLE is dropped, and TEST_ALL_LIST_FILE swaps in
# a small list so this test never runs the real suite (which would run it too).

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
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
expect_not_has 'test-run-state.sh' 'the list mirrors the 自测 list, nothing more' "$WORK/print.out"
# The first entry is the section's first, the last is this test's.
if [ "$(head -n 1 "$WORK/print.out")" = 'bash find-next/scripts/test-publish-batch.sh' ]; then
  record PASS 'the built-in list starts with the section'"'"'s first command'
else
  record FAIL 'the built-in list starts with the section'"'"'s first command' "$(head -n 1 "$WORK/print.out")"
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

printf 'Summary: %d passed, %d failed\n' "$PASSED" "$FAILED"
printf 'TEST_ALL_TEST_COUNT=%d\n' "$PASSED"
[ "$FAILED" -eq 0 ] || printf 'TEST_ALL_TEST_FAILED=%d\n' "$FAILED"
printf 'Scratch retained: %s\n' "$WORK"
[ "$FAILED" -eq 0 ]

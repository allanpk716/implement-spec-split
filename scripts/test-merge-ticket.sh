#!/usr/bin/env bash
# Tests for scripts/merge-ticket.sh (temporary git repositories; no Orca).
# The test command is passed as an argument the way a Spec session passes it;
# the fake it names records its working directory and arguments, and fails
# while the file TEST_FAIL names exists. Shared counters (a numbered directory,
# a version file) have their own gate: when both sides added the same number
# of a numbered directory, or left a version file with the same content, the
# script exits 6 and merges nothing, so the second half of the file builds a
# branch group with docs/adr, VERSION, CHANGELOG.md and pyproject.toml; its
# last part runs the step 9.1 shape too, --ticket origin/main with
# --no-ticket-worktree. Its last section covers --close-ticket: the merger
# closes the Tickets it was given on its exit 0 and calls gh on no other exit,
# tries a close that failed once more after a pause, goes on to the next Ticket
# when one stays unclosed, and the fake gh records every call it makes.

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT=$ROOT/scripts/merge-ticket.sh
# The gate names the worktree path it read from `git worktree list` (the
# native form a non-MSYS program carries), so expect that same form (Rule 3,
# lib-platform.sh); off Windows that is the physical POSIX path.
# shellcheck source=lib-platform.sh
source "$ROOT/scripts/lib-platform.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/merge-ticket-test.XXXXXX")
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
BIN=$WORK/bin
MAIN=$WORK/main
ORIGIN=$WORK/origin.git
INTEGRATION=$WORK/integration
TICKET=$WORK/ticket
TEST_LOG=$WORK/test.log
TEST_FAIL=$WORK/test-fail
GH_LOG=$WORK/gh.log
PASSED=0
FAILED=0
RUN_EXIT=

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

expect_head() { # sha name — the Integration branch's HEAD is <sha>
  head=$(git -C "$INTEGRATION" rev-parse HEAD 2>/dev/null)
  if [ "$head" = "$1" ]; then
    ok "$2"
  else
    bad "$2" "HEAD is ${head:-unknown}, expected $1"
  fi
}

expect_merged() { # sha name — the Integration branch's HEAD contains <sha>
  if git -C "$INTEGRATION" merge-base --is-ancestor "$1" HEAD 2>/dev/null; then
    ok "$2"
  else
    bad "$2" "HEAD $(git -C "$INTEGRATION" rev-parse --short HEAD 2>/dev/null) does not contain $1"
  fi
}

expect_parents() { # first second name — the Integration branch's HEAD is a merge commit of <first> and <second>
  parents=$(git -C "$INTEGRATION" log -1 --format='%P' HEAD)
  if [ "$parents" = "$1 $2" ]; then
    ok "$3"
  else
    bad "$3" "parents=[$parents], expected $1 $2"
  fi
}

expect_clean() { # name — no changes and no merge in progress in the Integration worktree
  out=$(git -C "$INTEGRATION" status --porcelain 2>/dev/null)
  if [ -n "$out" ]; then
    bad "$1" "status: $out"
  elif git -C "$INTEGRATION" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1; then
    bad "$1" "MERGE_HEAD still exists"
  else
    ok "$1"
  fi
}

expect_test_ran() { # name
  if [ -s "$TEST_LOG" ]; then
    ok "$1"
  else
    bad "$1" "the test command did not run"
  fi
}

expect_test_not_run() { # name
  if [ -s "$TEST_LOG" ]; then
    bad "$1" "$(cat "$TEST_LOG")"
  else
    ok "$1"
  fi
}

run_merge() { # OUT [arguments]
  out=$1
  shift
  env TEST_LOG="$TEST_LOG" TEST_FAIL="$TEST_FAIL" GH_LOG="$GH_LOG" GH_FAIL_CLOSE="${GH_FAIL_CLOSE:-}" \
      GH_FAIL_CLOSE_ONCE="${GH_FAIL_CLOSE_ONCE:-}" GH_SPEC_BODY_DIR="${GH_SPEC_BODY_DIR:-}" \
      GH_FAIL_VIEW="${GH_FAIL_VIEW:-}" \
      PATH="$BIN:$PATH" bash "$SCRIPT" "$@" > "$out" 2> "$out.err"
  RUN_EXIT=$?
}

mkdir -p "$BIN" "$MAIN" || exit 1

cat > "$BIN/fake-test" <<'EOF'
#!/usr/bin/env bash
set -u
printf 'cwd=%s\n' "$PWD" >> "$TEST_LOG"
printf 'args=%s\n' "$*" >> "$TEST_LOG"
printf 'sample=%s\n' "${SAMPLE:-}" >> "$TEST_LOG"
if [ -e "$TEST_FAIL" ]; then
  printf '%s\n' 'FAIL sample-test: expected 1, got 2'
  exit 1
fi
printf '%s\n' 'ok sample-test'
EOF
chmod +x "$BIN/fake-test"

# The fake gh. The merger calls it on its exit 0 path as
# `gh issue close <n> --comment <body> --reason completed`, and — for an enabled
# Spec check (票 #263) — as `gh issue view <n> --json body --jq .body`. The close
# calls are recorded on one line of GH_LOG each (the view calls are not, so the
# counts below stay about closes); it fails closes for the numbers GH_FAIL_CLOSE
# names and the first close only for each number GH_FAIL_CLOSE_ONCE names. A view
# prints GH_SPEC_BODY_DIR/<n>.body when that file exists, else a stub with no
# enable line; GH_FAIL_VIEW names a number whose view fails (an unreadable body).
: > "$GH_LOG"
cat > "$BIN/gh" <<'EOF'
#!/usr/bin/env bash
set -u
case "$1 $2" in
  'issue view')
    number=$3
    for failed in ${GH_FAIL_VIEW:-}; do
      if [ "$number" = "$failed" ]; then
        printf 'fake gh: cannot read #%s\n' "$number" >&2
        exit 1
      fi
    done
    if [ -n "${GH_SPEC_BODY_DIR:-}" ] && [ -f "$GH_SPEC_BODY_DIR/$number.body" ]; then
      cat "$GH_SPEC_BODY_DIR/$number.body"
    else
      printf '%s\n' 'fake gh: spec body stub'
    fi
    exit 0
    ;;
  'issue close')
    printf '%s\n' "$*" >> "$GH_LOG"
    number=$3
    ;;
  *)
    printf 'fake gh: unexpected arguments: %s\n' "$*" >&2
    exit 2
    ;;
esac
case "$*" in
  'issue close '*' --reason completed') ;;
  *) printf 'fake gh: unexpected close arguments: %s\n' "$*" >&2; exit 2 ;;
esac
for failed in ${GH_FAIL_CLOSE:-}; do
  if [ "$number" = "$failed" ]; then
    printf 'fake gh: could not close #%s\n' "$number" >&2
    exit 1
  fi
done
for failed in ${GH_FAIL_CLOSE_ONCE:-}; do
  if [ "$number" = "$failed" ] && [ ! -e "$GH_LOG.failed-once-$number" ]; then
    : > "$GH_LOG.failed-once-$number"
    printf 'fake gh: could not close #%s\n' "$number" >&2
    exit 1
  fi
done
exit 0
EOF
chmod +x "$BIN/gh"

# The fake sleep: before the merger tries a failed close once more it pauses
# 5 seconds. The fake records the pause it was asked for instead of taking it.
cat > "$BIN/sleep" <<'EOF'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >> "${GH_LOG:?}.sleep"
EOF
chmod +x "$BIN/sleep"

# A repository with a bare origin (the test-close-self.sh layout), then the
# Integration branch spec-101 in its own worktree and the Ticket branch
# spec-101-t7 in another, with one commit on top of it.
git init --quiet --initial-branch=main "$MAIN"
git -C "$MAIN" config user.name 'Merge Ticket Test'
git -C "$MAIN" config user.email 'merge-ticket@example.invalid'
git -C "$MAIN" config commit.gpgsign false
printf '%s\n' 'test repository' > "$MAIN/README.md"
git -C "$MAIN" add README.md
git -C "$MAIN" commit --quiet -m 'initial commit'
git init --quiet --bare --initial-branch=main "$ORIGIN"
git -C "$MAIN" remote add origin "$ORIGIN"
git -C "$MAIN" push --quiet origin main
git -C "$MAIN" fetch --quiet origin
git -C "$MAIN" remote set-head origin -a

git -C "$MAIN" worktree add --quiet -b spec-101 "$INTEGRATION" main
git -C "$MAIN" worktree add --quiet -b spec-101-t7 "$TICKET" spec-101
# macOS gives /var/... while the script compares physical paths.
INTEGRATION=$(cd "$INTEGRATION" && pwd -P)
TICKET=$(cd "$TICKET" && pwd -P)
printf '%s\n' 'ticket seven' > "$TICKET/feature7.txt"
git -C "$TICKET" add feature7.txt
git -C "$TICKET" commit --quiet -m 'ticket 7 work'
TIP7=$(git -C "$TICKET" rev-parse HEAD)

# --- clean merge: merge commit, tests in the Integration worktree ------------
BEFORE=$(git -C "$INTEGRATION" rev-parse HEAD)
: > "$TEST_LOG"
run_merge "$WORK/clean.out" --worktree "$INTEGRATION" --integration spec-101 \
  --ticket spec-101-t7 --test 'fake-test unit'
expect_exit 0 "clean merge with passing tests exits 0"
expect_has 'merge-ticket: merged spec-101-t7 into spec-101' "clean merge reports the merge" "$WORK/clean.out"
expect_merged "$TIP7" "clean merge lands the ticket commit on the integration branch"
expect_parents "$BEFORE" "$TIP7" "clean merge is a merge commit of the previous tip and the ticket"
expect_has "cwd=$INTEGRATION" "tests run in the integration worktree" "$TEST_LOG"
expect_has 'args=unit' "tests get the command as given" "$TEST_LOG"
expect_has 'ok sample-test' "test output is passed through" "$WORK/clean.out"
expect_clean "clean merge leaves a clean worktree"
HEAD_AFTER_CLEAN=$(git -C "$INTEGRATION" rev-parse HEAD)

# --- usage --------------------------------------------------------------------
: > "$TEST_LOG"
run_merge "$WORK/no-args.out"
expect_exit 64 "no arguments exits 64"
expect_has 'usage:' "no arguments prints usage" "$WORK/no-args.out.err"
run_merge "$WORK/bogus.out" --bogus
expect_exit 64 "unknown argument exits 64"
run_merge "$WORK/help.out" --help
expect_exit 0 "--help exits 0"
expect_has 'usage:' "--help prints usage" "$WORK/help.out"
run_merge "$WORK/no-test.out" --worktree "$INTEGRATION" --integration spec-101 --ticket spec-101-t7
expect_exit 64 "a missing --test exits 64"
expect_has '--test is required' "a missing --test names the argument" "$WORK/no-test.out.err"
run_merge "$WORK/empty-test.out" --worktree "$INTEGRATION" --integration spec-101 --ticket spec-101-t7 --test ''
expect_exit 64 "an empty --test exits 64"
run_merge "$WORK/twice.out" --worktree "$INTEGRATION" --integration spec-101 --integration spec-101 \
  --ticket spec-101-t7 --test 'fake-test'
expect_exit 64 "an option given twice exits 64"
expect_test_not_run "usage errors run no tests"
expect_head "$HEAD_AFTER_CLEAN" "usage errors merge nothing"

# --- gate: no new commits -------------------------------------------------------
# A Ticket branch already part of the Integration branch (a Recovery run of
# step 5 finds the ticket landed) is not a gate failure: exit 5, apart from 2,
# so the caller releases the Ticket worktree and goes on instead of
# dispatching the ticket again.
: > "$TEST_LOG"
run_merge "$WORK/already.out" --worktree "$INTEGRATION" --integration spec-101 \
  --ticket spec-101-t7 --test 'fake-test'
expect_exit 5 "an already merged ticket exits 5"
expect_has 'ticket branch spec-101-t7 is already part of spec-101 (behind a merge commit): the ticket has landed, nothing to merge' "an already merged ticket says why" "$WORK/already.out.err"
expect_has 'do not dispatch the ticket again' "an already merged ticket tells the caller to go on" "$WORK/already.out.err"
expect_without 'gate not met' "an already merged ticket is not a gate failure" "$WORK/already.out.err"
expect_without 'has no commits' "an already merged ticket is not read as a ticket that is not done" "$WORK/already.out.err"
expect_test_not_run "an already merged ticket runs no tests"
expect_head "$HEAD_AFTER_CLEAN" "an already merged ticket changes nothing"

TICKET8=$WORK/ticket8
git -C "$MAIN" worktree add --quiet -b spec-101-t8 "$TICKET8" spec-101
TICKET8=$(cd "$TICKET8" && pwd -P)
: > "$TEST_LOG"
run_merge "$WORK/empty.out" --worktree "$INTEGRATION" --integration spec-101 \
  --ticket spec-101-t8 --test 'fake-test'
expect_exit 2 "a ticket branch without commits exits 2"
expect_has 'has no commits' "a ticket branch without commits says why" "$WORK/empty.out.err"
expect_test_not_run "a ticket branch without commits runs no tests"
expect_head "$HEAD_AFTER_CLEAN" "a ticket branch without commits changes nothing"
# From here on spec-101-t8 has a commit, so the gate gets past the commit count.
printf '%s\n' 'ticket eight' > "$TICKET8/feature8.txt"
git -C "$TICKET8" add feature8.txt
git -C "$TICKET8" commit --quiet -m 'ticket 8 work'

# --- gate: ticket worktree not clean ------------------------------------------
printf '%s\n' 'untracked' > "$TICKET8/untracked.txt"
: > "$TEST_LOG"
run_merge "$WORK/dirty-untracked.out" --worktree "$INTEGRATION" --integration spec-101 \
  --ticket spec-101-t8 --test 'fake-test'
expect_exit 2 "an untracked file in the ticket worktree exits 2"
expect_has "ticket worktree $(platform_native_path "$TICKET8") has uncommitted or untracked changes" \
  "an untracked file in the ticket worktree names the worktree" "$WORK/dirty-untracked.out.err"
expect_test_not_run "an untracked file in the ticket worktree runs no tests"
expect_head "$HEAD_AFTER_CLEAN" "an untracked file in the ticket worktree changes nothing"
rm -f "$TICKET8/untracked.txt"

printf '%s\n' 'work in progress' > "$TICKET8/README.md"
: > "$TEST_LOG"
run_merge "$WORK/dirty-modified.out" --worktree "$INTEGRATION" --integration spec-101 \
  --ticket spec-101-t8 --test 'fake-test'
expect_exit 2 "a modified file in the ticket worktree exits 2"
expect_has 'uncommitted or untracked changes' "a modified file in the ticket worktree says why" "$WORK/dirty-modified.out.err"
expect_head "$HEAD_AFTER_CLEAN" "a modified file in the ticket worktree changes nothing"
git -C "$TICKET8" checkout --quiet -- README.md

# --- gate: ticket branch unknown or without a worktree -------------------------
: > "$TEST_LOG"
run_merge "$WORK/no-branch.out" --worktree "$INTEGRATION" --integration spec-101 \
  --ticket spec-101-t999 --test 'fake-test'
expect_exit 2 "a missing ticket branch exits 2"
expect_has 'ticket branch spec-101-t999 does not exist' "a missing ticket branch says which" "$WORK/no-branch.out.err"
expect_test_not_run "a missing ticket branch runs no tests"
expect_head "$HEAD_AFTER_CLEAN" "a missing ticket branch changes nothing"

TICKET9=$WORK/ticket9
git -C "$MAIN" worktree add --quiet -b spec-101-t9 "$TICKET9" spec-101
printf '%s\n' 'ticket nine' > "$TICKET9/feature9.txt"
git -C "$TICKET9" add feature9.txt
git -C "$TICKET9" commit --quiet -m 'ticket 9 work'
git -C "$MAIN" worktree remove "$TICKET9"
: > "$TEST_LOG"
run_merge "$WORK/no-ticket-worktree.out" --worktree "$INTEGRATION" --integration spec-101 \
  --ticket spec-101-t9 --test 'fake-test'
expect_exit 2 "a ticket branch without a worktree exits 2"
expect_has 'no worktree has the ticket branch spec-101-t9 checked out' \
  "a ticket branch without a worktree says which" "$WORK/no-ticket-worktree.out.err"
expect_test_not_run "a ticket branch without a worktree runs no tests"
expect_head "$HEAD_AFTER_CLEAN" "a ticket branch without a worktree changes nothing"

# --- gate: integration worktree not clean --------------------------------------
printf '%s\n' 'untracked' > "$INTEGRATION/untracked.txt"
: > "$TEST_LOG"
run_merge "$WORK/dirty-integration.out" --worktree "$INTEGRATION" --integration spec-101 \
  --ticket spec-101-t8 --test 'fake-test'
expect_exit 2 "an untracked file in the integration worktree exits 2"
expect_has "integration worktree $(platform_native_path "$INTEGRATION") has uncommitted or untracked changes" \
  "an untracked file in the integration worktree names the worktree" "$WORK/dirty-integration.out.err"
expect_test_not_run "an untracked file in the integration worktree runs no tests"
expect_head "$HEAD_AFTER_CLEAN" "an untracked file in the integration worktree changes nothing"
rm -f "$INTEGRATION/untracked.txt"

# --- gate: worktree is not on the integration branch ---------------------------
: > "$TEST_LOG"
run_merge "$WORK/other-branch.out" --worktree "$MAIN" --integration spec-101 \
  --ticket spec-101-t8 --test 'fake-test'
expect_exit 2 "a worktree on another branch exits 2"
expect_has "is on branch 'main', not the integration branch spec-101" \
  "a worktree on another branch names both branches" "$WORK/other-branch.out.err"
git -C "$MAIN" checkout --quiet --detach
run_merge "$WORK/detached.out" --worktree "$MAIN" --integration main --ticket spec-101-t8 --test 'fake-test'
expect_exit 2 "a detached HEAD exits 2"
expect_has 'detached HEAD' "a detached HEAD says why" "$WORK/detached.out.err"
expect_test_not_run "a wrong integration branch runs no tests"
git -C "$MAIN" checkout --quiet main
run_merge "$WORK/no-dir.out" --worktree "$WORK/no-such-dir" --integration spec-101 \
  --ticket spec-101-t8 --test 'fake-test'
expect_exit 2 "a missing worktree path exits 2"
expect_has 'does not exist' "a missing worktree path says why" "$WORK/no-dir.out.err"
expect_head "$HEAD_AFTER_CLEAN" "a missing worktree path changes nothing"
run_merge "$WORK/not-git.out" --worktree "$WORK" --integration spec-101 \
  --ticket spec-101-t8 --test 'fake-test'
expect_exit 2 "a directory outside any git worktree exits 2"
expect_has 'is not a git worktree' "a directory outside any git worktree says why" "$WORK/not-git.out.err"
mkdir -p "$INTEGRATION/sub"
run_merge "$WORK/subdir.out" --worktree "$INTEGRATION/sub" --integration spec-101 \
  --ticket spec-101-t8 --test 'fake-test'
expect_exit 2 "a subdirectory of the worktree exits 2"
expect_has 'is not the top level of its git worktree' "a subdirectory of the worktree says why" "$WORK/subdir.out.err"
expect_test_not_run "a subdirectory of the worktree runs no tests"
rm -rf "$INTEGRATION/sub"
expect_head "$HEAD_AFTER_CLEAN" "a subdirectory of the worktree changes nothing"

# --- conflict ------------------------------------------------------------------
TICKET10=$WORK/ticket10
git -C "$MAIN" worktree add --quiet -b spec-101-t10 "$TICKET10" spec-101
TICKET10=$(cd "$TICKET10" && pwd -P)
printf '%s\n' 'ticket ten readme' > "$TICKET10/README.md"
git -C "$TICKET10" add README.md
git -C "$TICKET10" commit --quiet -m 'ticket 10 edits the readme'
TIP10=$(git -C "$TICKET10" rev-parse HEAD)
# The Integration branch moves to touch the same line.
printf '%s\n' 'integration readme' > "$INTEGRATION/README.md"
git -C "$INTEGRATION" add README.md
git -C "$INTEGRATION" commit --quiet -m 'integration edits the readme'
INTEG_MOVED=$(git -C "$INTEGRATION" rev-parse HEAD)

: > "$TEST_LOG"
run_merge "$WORK/conflict.out" --worktree "$INTEGRATION" --integration spec-101 \
  --ticket spec-101-t10 --test 'fake-test'
expect_exit 3 "a conflict exits 3"
expect_has 'conflict merging spec-101-t10 into spec-101' "a conflict names both branches" "$WORK/conflict.out.err"
expect_has 'conflicted files:' "a conflict announces the file list" "$WORK/conflict.out.err"
expect_has 'README.md' "a conflict lists the conflicted file" "$WORK/conflict.out.err"
expect_has 'back to the state before the merge' "a conflict reports the restore" "$WORK/conflict.out.err"
expect_without 'merge-ticket: merged' "a conflict reports no merge" "$WORK/conflict.out"
expect_head "$INTEG_MOVED" "a conflict leaves the Integration branch where it was"
expect_clean "a conflict leaves no half-merged state"
expect_without '<<<<<<<' "a conflict leaves no conflict markers" "$INTEGRATION/README.md"
expect_has 'integration readme' "a conflict restores the file's content" "$INTEGRATION/README.md"
expect_test_not_run "a conflict runs no tests"

# --- tests fail after the merge: the merge commit stays ------------------------
TICKET11=$WORK/ticket11
git -C "$MAIN" worktree add --quiet -b spec-101-t11 "$TICKET11" spec-101
printf '%s\n' 'ticket eleven' > "$TICKET11/feature11.txt"
git -C "$TICKET11" add feature11.txt
git -C "$TICKET11" commit --quiet -m 'ticket 11 work'
TIP11=$(git -C "$TICKET11" rev-parse HEAD)

: > "$TEST_FAIL"
: > "$TEST_LOG"
run_merge "$WORK/test-fail.out" --worktree "$INTEGRATION" --integration spec-101 \
  --ticket spec-101-t11 --test 'fake-test all'
expect_exit 4 "failing tests exit 4"
expect_has 'merge-ticket: merged spec-101-t11 into spec-101' "failing tests come after the merge" "$WORK/test-fail.out"
expect_has 'FAIL sample-test: expected 1, got 2' "failing tests leave their output on stdout" "$WORK/test-fail.out"
expect_has 'tests failed (exit 1)' "failing tests say so on stderr" "$WORK/test-fail.out.err"
expect_has 'merge commit' "failing tests name the commit that stays" "$WORK/test-fail.out.err"
expect_merged "$TIP11" "failing tests keep the merge commit on the Integration branch"
expect_test_ran "failing tests did run in the integration worktree"
expect_has "cwd=$INTEGRATION" "failing tests ran in the integration worktree" "$TEST_LOG"
expect_clean "failing tests leave a clean worktree"
rm -f "$TEST_FAIL"
HEAD_AFTER_T11=$(git -C "$INTEGRATION" rev-parse HEAD)

# --- the Integration branch moved since the Ticket branched: still a merge ----
# spec-101-t12 branched from INTEG_MOVED; spec-101 has moved on by t11 since.
TICKET12=$WORK/ticket12
git -C "$MAIN" worktree add --quiet -b spec-101-t12 "$TICKET12" "$INTEG_MOVED"
printf '%s\n' 'ticket twelve' > "$TICKET12/feature12.txt"
git -C "$TICKET12" add feature12.txt
git -C "$TICKET12" commit --quiet -m 'ticket 12 work'
TIP12=$(git -C "$TICKET12" rev-parse HEAD)

: > "$TEST_LOG"
run_merge "$WORK/moved.out" --worktree "$INTEGRATION" --integration spec-101 \
  --ticket spec-101-t12 --test 'SAMPLE=1 fake-test a && fake-test b'
expect_exit 0 "a merge onto a moved Integration branch exits 0"
expect_parents "$HEAD_AFTER_T11" "$TIP12" "a moved Integration branch is the first parent of the merge commit"
expect_merged "$TIP11" "a moved Integration branch keeps the earlier ticket"
expect_merged "$TIP12" "a moved Integration branch gets the new ticket"
expect_has 'args=a' "a compound test command runs its first part" "$TEST_LOG"
expect_has 'args=b' "a compound test command runs its second part" "$TEST_LOG"
expect_has 'sample=1' "an environment prefix reaches the test command" "$TEST_LOG"
expect_has 'tests passed' "a passing test command is reported" "$WORK/moved.out"
expect_clean "a merge onto a moved Integration branch leaves a clean worktree"

# --- the test command itself cannot run ----------------------------------------
TICKET13=$WORK/ticket13
git -C "$MAIN" worktree add --quiet -b spec-101-t13 "$TICKET13" spec-101
printf '%s\n' 'ticket thirteen' > "$TICKET13/feature13.txt"
git -C "$TICKET13" add feature13.txt
git -C "$TICKET13" commit --quiet -m 'ticket 13 work'
TIP13=$(git -C "$TICKET13" rev-parse HEAD)

: > "$TEST_LOG"
run_merge "$WORK/no-runner.out" --worktree "$INTEGRATION" --integration spec-101 \
  --ticket spec-101-t13 --test 'no-such-test-runner'
expect_exit 4 "a test command that cannot run exits 4"
expect_has 'no-such-test-runner' "a test command that cannot run shows bash's message" "$WORK/no-runner.out.err"
expect_has 'tests failed (exit 127)' "a test command that cannot run reports bash's exit code" "$WORK/no-runner.out.err"
expect_merged "$TIP13" "a test command that cannot run keeps the merge commit"

# --- no new commit: landed behind a merge is 5, a fresh branch is 2 -------------
# t11 landed by a --no-ff merge and the Integration branch has moved on since:
# its tip is behind a merge commit, on no first-parent line of spec-101.
: > "$TEST_LOG"
run_merge "$WORK/landed-moved.out" --worktree "$INTEGRATION" --integration spec-101 \
  --ticket spec-101-t11 --test 'fake-test'
expect_exit 5 "a landed ticket behind later merges exits 5"
expect_has 'already part of spec-101 (behind a merge commit)' "a landed ticket behind later merges says why" "$WORK/landed-moved.out.err"
expect_without 'gate not met' "a landed ticket behind later merges is not a gate failure" "$WORK/landed-moved.out.err"
expect_test_not_run "a landed ticket behind later merges runs no tests"
# A branch created off an older commit of the Integration branch with nothing
# of its own: its tip sits on the first-parent line, so it is not "landed".
HEAD_AFTER_T13=$(git -C "$INTEGRATION" rev-parse HEAD)
TICKET14=$WORK/ticket14
git -C "$MAIN" worktree add --quiet -b spec-101-t14 "$TICKET14" "$HEAD_AFTER_T11"
run_merge "$WORK/fresh-old.out" --worktree "$INTEGRATION" --integration spec-101 \
  --ticket spec-101-t14 --test 'fake-test'
expect_exit 2 "a fresh branch off an older Integration commit exits 2"
expect_has 'has no commits' "a fresh branch off an older Integration commit says why" "$WORK/fresh-old.out.err"
expect_without 'already part of' "a fresh branch off an older Integration commit is not read as landed" "$WORK/fresh-old.out.err"
expect_test_not_run "a fresh branch off an older Integration commit runs no tests"
expect_head "$HEAD_AFTER_T13" "a fresh branch off an older Integration commit changes nothing"

# --- shared counters ------------------------------------------------------------
# A new branch group off main (spec-102) so the assertions above keep their
# Integration branch: a numbered directory docs/adr with two entries already, a
# VERSION file, a CHANGELOG and a pyproject.toml. From here on the expect_*
# helpers read INTEGRATION, so it points at the new group.

expect_quiet() { # file name — the file is empty (a run's stdout or stderr)
  if [ -s "$1" ]; then
    bad "$2" "$(cat "$1")"
  else
    ok "$2"
  fi
}

expect_untouched() { # worktree sha name — the worktree's HEAD is <sha> and it is clean
  head=$(git -C "$1" rev-parse HEAD 2>/dev/null)
  out=$(git -C "$1" status --porcelain 2>/dev/null)
  if [ "$head" != "$2" ]; then
    bad "$3" "HEAD is ${head:-unknown}, expected $2"
  elif [ -n "$out" ]; then
    bad "$3" "status: $out"
  else
    ok "$3"
  fi
}

expect_content() { # worktree path content name — HEAD:<path> in the worktree holds exactly <content>
  got=$(git -C "$1" show "HEAD:$2" 2>/dev/null)
  if [ "$got" = "$3" ]; then
    ok "$4"
  else
    bad "$4" "content is [${got}], expected [$3]"
  fi
}

expect_absent() { # worktree path name — HEAD:<path> does not exist in the worktree
  if git -C "$1" cat-file -e "HEAD:$2" 2>/dev/null; then
    bad "$3" "$2 exists at HEAD"
  else
    ok "$3"
  fi
}

commit_in() { # worktree message — stage everything and commit
  git -C "$1" add -A
  git -C "$1" commit --quiet -m "$2"
}

new_ticket() { # m base — a Ticket worktree spec-102-t<m> off <base>, its physical path in T
  T=$WORK/spec-102-t$1
  git -C "$MAIN" worktree add --quiet -b "spec-102-t$1" "$T" "$2"
  T=$(cd "$T" && pwd -P)
}

SPEC102=$WORK/spec-102
git -C "$MAIN" worktree add --quiet -b spec-102 "$SPEC102" main
INTEGRATION=$(cd "$SPEC102" && pwd -P)
mkdir -p "$INTEGRATION/docs/adr"
printf '%s\n' 'adr one' > "$INTEGRATION/docs/adr/0001-one.md"
printf '%s\n' 'adr two' > "$INTEGRATION/docs/adr/0002-two.md"
printf '%s\n' '1.0.0' > "$INTEGRATION/VERSION"
printf '%s\n' '# changelog' '' '- base' > "$INTEGRATION/CHANGELOG.md"
printf '%s\n' '[project]' 'version = "1.0.0"' '' '[tool.x]' 'key = 1' > "$INTEGRATION/pyproject.toml"
commit_in "$INTEGRATION" 'spec 102 base: two ADRs, VERSION 1.0.0'
BASE102=$(git -C "$INTEGRATION" rev-parse HEAD)
HEAD_AFTER_USAGE=$BASE102

# The two --counter usage errors: an empty path, and the option without one.
# (--counter repeating is exercised further down; --no-ticket-worktree has its
# own cases in the step 9.1 shape below.)
: > "$TEST_LOG"
run_merge "$WORK/counter-empty.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-101-t7 --test 'fake-test' --counter ''
expect_exit 64 "an empty --counter exits 64"
run_merge "$WORK/counter-lone.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-101-t7 --test 'fake-test' --counter
expect_exit 64 "a --counter without a path exits 64"
expect_test_not_run "usage errors of the counter options run no tests"
expect_head "$HEAD_AFTER_USAGE" "usage errors of the counter options change nothing"

# --- both classes collide: t1 landed first, t2 merged the Integration branch back ---
# t1 adds ADR 0005-a and bumps VERSION to 1.1.0; nothing on the Integration
# side has changed since the base, so the gate has nothing to compare against.
new_ticket 1 "$BASE102"
T1=$T
printf '%s\n' 'adr five a' > "$T1/docs/adr/0005-a.md"
printf '%s\n' '1.1.0' > "$T1/VERSION"
commit_in "$T1" 'ticket one adds ADR 0005-a and bumps VERSION to 1.1.0'
TIP1=$(git -C "$T1" rev-parse HEAD)
SHORT1=$(git -C "$T1" rev-parse --short HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-t1.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t1 --test 'fake-test'
expect_exit 0 "a ticket adding a numbered entry against an unmoved Integration branch merges"
expect_quiet "$WORK/counter-t1.out.err" "a gate with nothing to compare prints nothing"
expect_merged "$TIP1" "the first ticket lands"
expect_test_ran "the first ticket's merge runs the tests"
HEAD_AFTER_T1=$(git -C "$INTEGRATION" rev-parse HEAD)

# t2 branched from the same base, adds ADR 0005-b and also bumps VERSION to
# 1.1.0, then merges the Integration branch back before reporting: the
# merge-base has moved to the Integration tip, so only the first-parent base
# still finds t1's additions.
new_ticket 2 "$BASE102"
T2=$T
printf '%s\n' 'adr five b' > "$T2/docs/adr/0005-b.md"
printf '%s\n' '1.1.0' > "$T2/VERSION"
commit_in "$T2" 'ticket two adds ADR 0005-b and bumps VERSION to 1.1.0'
SHORT2=$(git -C "$T2" rev-parse --short HEAD)
git -C "$T2" merge --quiet --no-edit spec-102
TIP2=$(git -C "$T2" rev-parse HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-both.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t2 --test 'fake-test'
expect_exit 6 "both sides adding ADR 0005 and VERSION 1.1.0 exits 6"
expect_has 'numbered-dir docs/adr 0005' "the collision names the numbered directory and its prefix" "$WORK/counter-both.out.err"
expect_has 'version VERSION' "the collision names the version file" "$WORK/counter-both.out.err"
expect_has 'docs/adr/0005-a.md' "the collision names the Integration side's entry" "$WORK/counter-both.out.err"
expect_has 'docs/adr/0005-b.md' "the collision names the ticket side's entry" "$WORK/counter-both.out.err"
expect_has $'integration\t'"$SHORT1" "the collision cites the Integration side's commit" "$WORK/counter-both.out.err"
expect_has $'ticket\t'"$SHORT2" "the collision cites the ticket side's commit" "$WORK/counter-both.out.err"
expect_has 'nothing merged' "the collision says nothing was merged" "$WORK/counter-both.out.err"
expect_has 're-bump them on the ticket side (spec-102-t2), then run again' \
  "the collision names the ticket side as the side to re-bump" "$WORK/counter-both.out.err"
expect_head "$HEAD_AFTER_T1" "a counter collision leaves the Integration branch where it was"
expect_clean "a counter collision leaves no half-merged state"
expect_test_not_run "a counter collision runs no tests"
expect_untouched "$T2" "$TIP2" "a counter collision leaves the ticket branch and worktree alone"
expect_without 'gate not met' "a counter collision is not a gate failure" "$WORK/counter-both.out.err"
expect_quiet "$WORK/counter-both.out" "a counter collision prints nothing on stdout"

# Re-bump on the ticket side only: 0005-b renamed to 0006-b, VERSION 1.1.1, no
# merge-back. The ticket side's net additions no longer collide and its VERSION
# differs from the Integration tip, so the rerun merges.
git -C "$T2" mv docs/adr/0005-b.md docs/adr/0006-b.md
printf '%s\n' '1.1.1' > "$T2/VERSION"
commit_in "$T2" 'ticket two re-bumps: ADR 0006-b, VERSION 1.1.1'
TIP2=$(git -C "$T2" rev-parse HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-rebump.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t2 --test 'fake-test'
expect_exit 0 "after the re-bump the rerun merges"
expect_quiet "$WORK/counter-rebump.out.err" "a cleared collision prints nothing"
expect_merged "$TIP2" "the re-bumped ticket lands"
expect_content "$INTEGRATION" VERSION '1.1.1' "the merge brings the re-bumped VERSION"
expect_absent "$INTEGRATION" docs/adr/0005-b.md "the merge brings no entry 0005 from the ticket"
expect_content "$INTEGRATION" docs/adr/0006-b.md 'adr five b' "the merge brings the renumbered entry"
expect_content "$INTEGRATION" docs/adr/0005-a.md 'adr five a' "the merge keeps the Integration side's entry 0005"
expect_test_ran "the rerun runs the tests"

# --- numbered directory alone, VERSION already past: only one class is listed ---
# t3 lands ADR 0007-a and VERSION 1.2.0. t4 branched from the tip before that,
# adds ADR 0007-b, merges the Integration branch back, then moves VERSION on
# to 1.3.0: the numbered directory collides, the version file does not.
HEAD_BEFORE_T3=$(git -C "$INTEGRATION" rev-parse HEAD)
new_ticket 3 "$HEAD_BEFORE_T3"
T3=$T
printf '%s\n' 'adr seven a' > "$T3/docs/adr/0007-a.md"
printf '%s\n' '1.2.0' > "$T3/VERSION"
commit_in "$T3" 'ticket three adds ADR 0007-a and bumps VERSION to 1.2.0'
TIP3=$(git -C "$T3" rev-parse HEAD)
SHORT3=$(git -C "$T3" rev-parse --short HEAD)
run_merge "$WORK/counter-t3.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t3 --test 'fake-test'
expect_exit 0 "the third ticket lands"
HEAD_AFTER_T3=$(git -C "$INTEGRATION" rev-parse HEAD)

new_ticket 4 "$HEAD_BEFORE_T3"
T4=$T
printf '%s\n' 'adr seven b' > "$T4/docs/adr/0007-b.md"
commit_in "$T4" 'ticket four adds ADR 0007-b'
SHORT4=$(git -C "$T4" rev-parse --short HEAD)
git -C "$T4" merge --quiet --no-edit spec-102
printf '%s\n' '1.3.0' > "$T4/VERSION"
commit_in "$T4" 'ticket four moves VERSION on to 1.3.0'
TIP4=$(git -C "$T4" rev-parse HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-adr-only.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t4 --test 'fake-test'
expect_exit 6 "a colliding ADR with VERSION already past exits 6"
expect_has 'numbered-dir docs/adr 0007' "the collision names ADR 0007" "$WORK/counter-adr-only.out.err"
expect_without 'version VERSION' "a VERSION that moved past is not listed" "$WORK/counter-adr-only.out.err"
expect_without 'numbered-dir docs/adr 0005' "an ADR number the ticket did not add is not listed" "$WORK/counter-adr-only.out.err"
expect_has $'integration\t'"$SHORT3" "the collision cites the Integration side's commit" "$WORK/counter-adr-only.out.err"
expect_has $'ticket\t'"$SHORT4" "the collision cites the ticket side's commit" "$WORK/counter-adr-only.out.err"
expect_head "$HEAD_AFTER_T3" "an ADR-only collision leaves the Integration branch where it was"
expect_clean "an ADR-only collision leaves no half-merged state"
expect_test_not_run "an ADR-only collision runs no tests"
expect_untouched "$T4" "$TIP4" "an ADR-only collision leaves the ticket branch and worktree alone"

git -C "$T4" mv docs/adr/0007-b.md docs/adr/0008-b.md
commit_in "$T4" 'ticket four re-bumps: ADR 0008-b'
TIP4=$(git -C "$T4" rev-parse HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-adr-rebump.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t4 --test 'fake-test'
expect_exit 0 "after the ADR re-bump the rerun merges"
expect_quiet "$WORK/counter-adr-rebump.out.err" "a cleared ADR collision prints nothing"
expect_merged "$TIP4" "the renumbered ticket lands"
expect_content "$INTEGRATION" docs/adr/0008-b.md 'adr seven b' "the merge brings the renumbered entry 0008"
expect_absent "$INTEGRATION" docs/adr/0007-b.md "the merge brings no entry 0007 from the ticket"
expect_content "$INTEGRATION" VERSION '1.3.0' "the merge brings the ticket's VERSION"
expect_test_ran "the ADR rerun runs the tests"

# --- no merge-back: still a collision; a different number is not ---
# t5 lands ADR 0010-a and VERSION 1.4.0. t6 branched from the tip before that
# adds ADR 0010-b and also sets VERSION to 1.4.0, without merging anything
# back: both collide (and git alone would have merged the ADRs silently).
HEAD_BEFORE_T5=$(git -C "$INTEGRATION" rev-parse HEAD)
new_ticket 5 "$HEAD_BEFORE_T5"
T5=$T
printf '%s\n' 'adr ten a' > "$T5/docs/adr/0010-a.md"
printf '%s\n' '1.4.0' > "$T5/VERSION"
commit_in "$T5" 'ticket five adds ADR 0010-a and bumps VERSION to 1.4.0'
TIP5=$(git -C "$T5" rev-parse HEAD)
SHORT5=$(git -C "$T5" rev-parse --short HEAD)
run_merge "$WORK/counter-t5.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t5 --test 'fake-test'
expect_exit 0 "the fifth ticket lands"
HEAD_AFTER_T5=$(git -C "$INTEGRATION" rev-parse HEAD)

new_ticket 6 "$HEAD_BEFORE_T5"
T6=$T
printf '%s\n' 'adr ten b' > "$T6/docs/adr/0010-b.md"
printf '%s\n' '1.4.0' > "$T6/VERSION"
commit_in "$T6" 'ticket six adds ADR 0010-b and bumps VERSION to 1.4.0'
TIP6=$(git -C "$T6" rev-parse HEAD)
SHORT6=$(git -C "$T6" rev-parse --short HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-nomergeback.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t6 --test 'fake-test'
expect_exit 6 "a collision without a merge-back exits 6"
expect_has 'numbered-dir docs/adr 0010' "the collision without a merge-back names ADR 0010" "$WORK/counter-nomergeback.out.err"
expect_has 'version VERSION' "the collision without a merge-back names VERSION" "$WORK/counter-nomergeback.out.err"
expect_has $'integration\t'"$SHORT5" "the collision without a merge-back cites the Integration side's commit" "$WORK/counter-nomergeback.out.err"
expect_has $'ticket\t'"$SHORT6" "the collision without a merge-back cites the ticket side's commit" "$WORK/counter-nomergeback.out.err"
expect_head "$HEAD_AFTER_T5" "a collision without a merge-back leaves the Integration branch where it was"
expect_clean "a collision without a merge-back leaves no half-merged state"
expect_test_not_run "a collision without a merge-back runs no tests"
expect_untouched "$T6" "$TIP6" "a collision without a merge-back leaves the ticket branch and worktree alone"

# t7 from the same tip adds ADR 0011-b: a different number from the Integration
# side's 0010-a, so it merges (VERSION untouched).
new_ticket 7 "$HEAD_BEFORE_T5"
T7=$T
printf '%s\n' 'adr eleven b' > "$T7/docs/adr/0011-b.md"
commit_in "$T7" 'ticket seven adds ADR 0011-b'
TIP7=$(git -C "$T7" rev-parse HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-other-number.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t7 --test 'fake-test'
expect_exit 0 "a different ADR number is not a collision"
expect_quiet "$WORK/counter-other-number.out.err" "a different ADR number prints nothing"
expect_merged "$TIP7" "the ticket with the other number lands"
expect_content "$INTEGRATION" docs/adr/0010-a.md 'adr ten a' "the Integration side's entry 0010 stays"
expect_content "$INTEGRATION" docs/adr/0011-b.md 'adr eleven b' "the merge brings the ticket's entry 0011"

# --- VERSION alone: merged back without touching it, or moved on after --------
# t8 adds an unrelated file and merges the Integration branch back: its VERSION
# equals the Integration tip (it came from there) and its own commits never
# touched the file, so nothing is listed.
new_ticket 8 "$HEAD_BEFORE_T5"
T8=$T
printf '%s\n' 'feature eight' > "$T8/feature8.txt"
commit_in "$T8" 'ticket eight adds a feature'
git -C "$T8" merge --quiet --no-edit spec-102
TIP8=$(git -C "$T8" rev-parse HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-version-untouched.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t8 --test 'fake-test'
expect_exit 0 "a ticket that merged back without touching VERSION merges"
expect_quiet "$WORK/counter-version-untouched.out.err" "an untouched VERSION prints nothing"
expect_merged "$TIP8" "the ticket that did not touch VERSION lands"
HEAD_AFTER_T8=$(git -C "$INTEGRATION" rev-parse HEAD)

# t9 set VERSION to the Integration tip's value, merged the Integration branch
# back, then moved VERSION on: touched by its own commits, but the tips differ.
new_ticket 9 "$HEAD_BEFORE_T5"
T9=$T
printf '%s\n' '1.4.0' > "$T9/VERSION"
commit_in "$T9" 'ticket nine bumps VERSION to 1.4.0'
git -C "$T9" merge --quiet --no-edit spec-102
printf '%s\n' '1.5.0' > "$T9/VERSION"
commit_in "$T9" 'ticket nine moves VERSION on to 1.5.0'
TIP9=$(git -C "$T9" rev-parse HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-version-moved.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t9 --test 'fake-test'
expect_exit 0 "a ticket that moved VERSION on after merging back merges"
expect_quiet "$WORK/counter-version-moved.out.err" "a VERSION that moved on prints nothing"
expect_merged "$TIP9" "the ticket that moved VERSION on lands"
expect_content "$INTEGRATION" VERSION '1.5.0' "the merge brings the ticket's VERSION 1.5.0"
expect_content "$INTEGRATION" feature8.txt 'feature eight' "the merge keeps the earlier ticket's file"

# --- not built in: CHANGELOG and pyproject.toml; --counter names them ---------
# t10 appends a line to the CHANGELOG and lands. t11 from the tip before that
# appends the same line: identical changes merge cleanly and the CHANGELOG is
# not a built-in counter, so nothing is listed.
HEAD_BEFORE_T10=$(git -C "$INTEGRATION" rev-parse HEAD)
new_ticket 10 "$HEAD_BEFORE_T10"
T10=$T
printf '%s\n' '- change ten' >> "$T10/CHANGELOG.md"
commit_in "$T10" 'ticket ten appends to the CHANGELOG'
TIP10=$(git -C "$T10" rev-parse HEAD)
run_merge "$WORK/counter-t10.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t10 --test 'fake-test'
expect_exit 0 "the tenth ticket lands"
HEAD_AFTER_T10=$(git -C "$INTEGRATION" rev-parse HEAD)

new_ticket 11 "$HEAD_BEFORE_T10"
T11=$T
printf '%s\n' '- change ten' >> "$T11/CHANGELOG.md"
commit_in "$T11" 'ticket eleven appends the same CHANGELOG line'
TIP11=$(git -C "$T11" rev-parse HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-changelog.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t11 --test 'fake-test'
expect_exit 0 "the CHANGELOG is not a built-in counter"
expect_quiet "$WORK/counter-changelog.out.err" "identical CHANGELOG changes print nothing"
expect_merged "$TIP11" "the ticket with the same CHANGELOG change lands"
HEAD_AFTER_T11=$(git -C "$INTEGRATION" rev-parse HEAD)

# pyproject.toml: t12 sets version = "2.0.0" and lands; t13 from the tip
# before that makes the identical change and merges unlisted; t14 from the
# same tip makes it again, and now --counter names the file (twice, to show
# the option repeats and takes the union with the built-ins: the CHANGELOG
# is named too but is not in the Integration side's diff since the base).
HEAD_BEFORE_T12=$HEAD_AFTER_T11
new_ticket 12 "$HEAD_BEFORE_T12"
T12=$T
printf '%s\n' '[project]' 'version = "2.0.0"' '' '[tool.x]' 'key = 1' > "$T12/pyproject.toml"
commit_in "$T12" 'ticket twelve sets the pyproject version to 2.0.0'
TIP12=$(git -C "$T12" rev-parse HEAD)
SHORT12=$(git -C "$T12" rev-parse --short HEAD)
run_merge "$WORK/counter-t12.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t12 --test 'fake-test'
expect_exit 0 "the twelfth ticket lands"
HEAD_AFTER_T12=$(git -C "$INTEGRATION" rev-parse HEAD)

new_ticket 13 "$HEAD_BEFORE_T12"
T13B=$T
printf '%s\n' '[project]' 'version = "2.0.0"' '' '[tool.x]' 'key = 1' > "$T13B/pyproject.toml"
commit_in "$T13B" 'ticket thirteen sets the same pyproject version'
TIP13B=$(git -C "$T13B" rev-parse HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-pyproject.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t13 --test 'fake-test'
expect_exit 0 "pyproject.toml is not a built-in counter"
expect_quiet "$WORK/counter-pyproject.out.err" "identical pyproject.toml changes print nothing"
expect_merged "$TIP13B" "the ticket with the same pyproject.toml change lands"
HEAD_AFTER_T13B=$(git -C "$INTEGRATION" rev-parse HEAD)

new_ticket 14 "$HEAD_BEFORE_T12"
T14=$T
printf '%s\n' '[project]' 'version = "2.0.0"' '' '[tool.x]' 'key = 1' > "$T14/pyproject.toml"
commit_in "$T14" 'ticket fourteen sets the same pyproject version'
TIP14=$(git -C "$T14" rev-parse HEAD)
SHORT14=$(git -C "$T14" rev-parse --short HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-named.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t14 --test 'fake-test' --counter pyproject.toml --counter CHANGELOG.md
expect_exit 6 "a named counter both sides set to the same content exits 6"
expect_has 'version pyproject.toml' "the collision names the counter the caller passed" "$WORK/counter-named.out.err"
expect_without 'version CHANGELOG.md' "a named counter outside the Integration side's diff is not listed" "$WORK/counter-named.out.err"
expect_has $'integration\t'"$SHORT12" "the named collision cites the Integration side's commit" "$WORK/counter-named.out.err"
expect_has $'ticket\t'"$SHORT14" "the named collision cites the ticket side's commit" "$WORK/counter-named.out.err"
expect_head "$HEAD_AFTER_T13B" "a named collision leaves the Integration branch where it was"
expect_clean "a named collision leaves no half-merged state"
expect_test_not_run "a named collision runs no tests"
expect_untouched "$T14" "$TIP14" "a named collision leaves the ticket branch and worktree alone"

# --- step 9.1 shape: main into the Integration branch, checked out nowhere ------
# --ticket names a remote-tracking ref with --no-ticket-worktree. origin/main is
# still the commit spec-102 branched from: nothing to merge is exit 5, not the
# gate failure a fresh Ticket branch would be.
git -C "$INTEGRATION" fetch --quiet origin
HEAD_BEFORE_91=$(git -C "$INTEGRATION" rev-parse HEAD)
: > "$TEST_LOG"
run_merge "$WORK/step91-uptodate.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket origin/main --no-ticket-worktree --test 'fake-test'
expect_exit 5 "an origin/main already in the Integration branch exits 5"
expect_has 'ticket ref origin/main is already part of spec-102: nothing to merge' "an origin/main with nothing to merge says so" "$WORK/step91-uptodate.out.err"
expect_without 'gate not met' "an origin/main with nothing to merge is not a gate failure" "$WORK/step91-uptodate.out.err"
expect_test_not_run "an origin/main with nothing to merge runs no tests"
expect_head "$HEAD_BEFORE_91" "an origin/main with nothing to merge changes nothing"

# spec-102 adds ADR 0005-d and main adds 0020-c (another Spec landed there): no
# number in common, so the merge happens as a merge commit of the previous tip
# and origin/main.
mkdir -p "$MAIN/docs/adr"
printf '%s\n' 'adr twenty c' > "$MAIN/docs/adr/0020-c.md"
commit_in "$MAIN" 'main adds ADR 0020-c'
git -C "$MAIN" push --quiet origin main
printf '%s\n' 'adr five d' > "$INTEGRATION/docs/adr/0005-d.md"
commit_in "$INTEGRATION" 'spec 102 adds ADR 0005-d'
git -C "$INTEGRATION" fetch --quiet origin
ORIGIN_MAIN=$(git -C "$INTEGRATION" rev-parse origin/main)
HEAD_91=$(git -C "$INTEGRATION" rev-parse HEAD)
: > "$TEST_LOG"
run_merge "$WORK/step91-clean.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket origin/main --no-ticket-worktree --test 'fake-test unit'
expect_exit 0 "step 9.1 with a different ADR number merges"
expect_quiet "$WORK/step91-clean.out.err" "a clean step 9.1 prints nothing"
expect_has 'merge-ticket: merged origin/main into spec-102' "a clean step 9.1 reports the merge" "$WORK/step91-clean.out"
expect_parents "$HEAD_91" "$ORIGIN_MAIN" "a clean step 9.1 is a merge commit of the previous tip and origin/main"
expect_content "$INTEGRATION" docs/adr/0020-c.md 'adr twenty c' "a clean step 9.1 brings main's entry"
expect_test_ran "a clean step 9.1 runs the tests"
expect_clean "a clean step 9.1 leaves a clean worktree"
HEAD_AFTER_91=$(git -C "$INTEGRATION" rev-parse HEAD)

# origin/main now sits behind that merge: still exit 5, still no tests.
: > "$TEST_LOG"
run_merge "$WORK/step91-landed.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket origin/main --no-ticket-worktree --test 'fake-test unit'
expect_exit 5 "an origin/main behind a merge commit exits 5"
expect_has 'nothing to merge' "an origin/main behind a merge commit says so" "$WORK/step91-landed.out.err"
expect_without 'gate not met' "an origin/main behind a merge commit is not a gate failure" "$WORK/step91-landed.out.err"
expect_test_not_run "an origin/main behind a merge commit runs no tests"
expect_head "$HEAD_AFTER_91" "an origin/main behind a merge commit changes nothing"

# main adds ADR 0005-c (another Spec landed there): the same number spec-102
# holds as 0005-a and 0005-d, and main is never merged back.
printf '%s\n' 'adr five c' > "$MAIN/docs/adr/0005-c.md"
commit_in "$MAIN" 'main adds ADR 0005-c'
git -C "$MAIN" push --quiet origin main
SHORT_MAIN_91=$(git -C "$MAIN" rev-parse --short HEAD)
git -C "$INTEGRATION" fetch --quiet origin
HEAD_91=$(git -C "$INTEGRATION" rev-parse HEAD)
: > "$TEST_LOG"
run_merge "$WORK/step91-collide.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket origin/main --no-ticket-worktree --test 'fake-test unit'
expect_exit 6 "step 9.1 with ADR 0005 added on both sides exits 6"
expect_has 'numbered-dir docs/adr 0005' "the step 9.1 collision names ADR 0005" "$WORK/step91-collide.out.err"
expect_has 'docs/adr/0005-c.md' "the step 9.1 collision names main's entry" "$WORK/step91-collide.out.err"
expect_has 'docs/adr/0005-d.md' "the step 9.1 collision names the Integration side's entry" "$WORK/step91-collide.out.err"
expect_has $'ticket\t'"$SHORT_MAIN_91" "the step 9.1 collision cites main's commit" "$WORK/step91-collide.out.err"
# The ref is read only in this shape, so the first line sends the re-bump to
# the integration branch, not to main; the detail lines keep their labels.
expect_has 're-bump them on the integration branch (spec-102; the ref origin/main is read only), then run again' \
  "the step 9.1 collision names the integration branch as the side to re-bump" "$WORK/step91-collide.out.err"
expect_without 're-bump them on the ticket side' \
  "the step 9.1 collision does not send the re-bump to main" "$WORK/step91-collide.out.err"
expect_head "$HEAD_91" "the step 9.1 collision leaves the Integration branch where it was"
expect_clean "the step 9.1 collision leaves no half-merged state"
expect_test_not_run "the step 9.1 collision runs no tests"
# The re-bump of step 9.1 is on the integration branch, the side this Spec can
# change: spec-102 moves its own 0005-a and 0005-d to two free numbers, 0021
# and 0022 -- one per entry, so the re-bump leaves no duplicate of its own --
# and commits, and the rerun of the same command merges main. The merged result
# holds number 0005 once (main's 0005-c) and no number at all twice, the
# fixture's own earlier pair 0005-a / 0005-d included, as a merge commit of the
# re-bumped tip and origin/main.
git -C "$INTEGRATION" mv docs/adr/0005-a.md docs/adr/0021-a.md
git -C "$INTEGRATION" mv docs/adr/0005-d.md docs/adr/0022-d.md
commit_in "$INTEGRATION" 'spec 102 re-bumps: ADR 0021-a, ADR 0022-d'
HEAD_91_REBUMP=$(git -C "$INTEGRATION" rev-parse HEAD)
ORIGIN_MAIN_91=$(git -C "$INTEGRATION" rev-parse origin/main)
: > "$TEST_LOG"
run_merge "$WORK/step91-rebump.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket origin/main --no-ticket-worktree --test 'fake-test unit'
expect_exit 0 "step 9.1 merges after the integration side's re-bump"
expect_quiet "$WORK/step91-rebump.out.err" "a cleared step 9.1 collision prints nothing"
expect_parents "$HEAD_91_REBUMP" "$ORIGIN_MAIN_91" "the step 9.1 rerun is a merge commit of the re-bumped tip and origin/main"
entries0005=$(git -C "$INTEGRATION" ls-tree --name-only HEAD docs/adr/ | grep -c '/0005-')
if [ "$entries0005" = 1 ]; then
  ok "the merged result holds number 0005 once"
else
  bad "the merged result holds number 0005 once" "entries: $(git -C "$INTEGRATION" ls-tree --name-only HEAD docs/adr/ | grep '/0005-' | tr '\n' ' ')"
fi
twice=$(git -C "$INTEGRATION" ls-tree --name-only HEAD docs/adr/ | sed 's|.*/||' | grep -o '^[0-9]*' | sort | uniq -d | tr '\n' ' ')
if [ -z "$twice" ]; then
  ok "the merged result holds no number twice under docs/adr"
else
  bad "the merged result holds no number twice under docs/adr" "doubled: $twice"
fi
expect_content "$INTEGRATION" docs/adr/0005-c.md 'adr five c' "the step 9.1 rerun brings main's entry 0005"
expect_absent "$INTEGRATION" docs/adr/0005-a.md "the step 9.1 rerun brings no entry 0005 from the integration side's old number"
expect_content "$INTEGRATION" docs/adr/0021-a.md 'adr five a' "the step 9.1 rerun keeps the renumbered entry 0021-a"
expect_content "$INTEGRATION" docs/adr/0022-d.md 'adr five d' "the step 9.1 rerun keeps the renumbered entry 0022-d"
expect_test_ran "the step 9.1 rerun runs the tests"
expect_clean "the step 9.1 rerun leaves a clean worktree"
# Without the switch the default gate is unchanged: origin/main is not a local
# branch, so it does not exist as far as --ticket is concerned.
run_merge "$WORK/step91-default.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket origin/main --test 'fake-test unit'
expect_exit 2 "origin/main without --no-ticket-worktree exits 2"
expect_has 'ticket branch origin/main does not exist' "origin/main without the switch is not a ticket branch" "$WORK/step91-default.out.err"
expect_without 'numbered-dir' "the default gate stops before the counters" "$WORK/step91-default.out.err"

# The switch is about the check, not the kind of ref: a local Ticket branch
# with no worktree (spec-101-t9 above) passes with it and merges.
: > "$TEST_LOG"
run_merge "$WORK/no-worktree-switch.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-101-t9 --no-ticket-worktree --test 'fake-test'
expect_exit 0 "a ticket branch without a worktree merges with --no-ticket-worktree"
expect_merged "$(git -C "$MAIN" rev-parse spec-101-t9)" "the ticket branch without a worktree lands"
expect_test_ran "the ticket branch without a worktree runs the tests"

# The switch only skips the Ticket worktree checks; a local branch that has a
# clean worktree merges with it as without it.
new_ticket 21 "$(git -C "$INTEGRATION" rev-parse HEAD)"
T21=$T
printf '%s\n' 'feature twenty-one' > "$T21/feature21.txt"
commit_in "$T21" 'ticket twenty-one adds a feature'
TIP21=$(git -C "$T21" rev-parse HEAD)
: > "$TEST_LOG"
run_merge "$WORK/switch-checked-out.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t21 --no-ticket-worktree --test 'fake-test'
expect_exit 0 "a checked-out, clean local branch merges with --no-ticket-worktree"
expect_quiet "$WORK/switch-checked-out.out.err" "a checked-out local branch with the switch prints nothing"
expect_merged "$TIP21" "the checked-out local branch lands with the switch"
expect_test_ran "a checked-out local branch with the switch runs the tests"
expect_untouched "$T21" "$TIP21" "the switch leaves the ticket worktree alone"

# --- one directory per number (migrations) -------------------------------------
# A file under a numbered entry counts as that number. spec-102 adds
# migrations/0001-init/up.sql and migrations/0002-next/up.sql, so migrations is
# a numbered directory; t15 adds migrations/0003-index/up.sql and lands; t16
# from the tip before that adds migrations/0003-unique/up.sql. The files are
# different paths, so git alone would merge them; the gate goes by the parent
# entries' number.
mkdir -p "$INTEGRATION/migrations/0001-init" "$INTEGRATION/migrations/0002-next"
printf '%s\n' 'create table users' > "$INTEGRATION/migrations/0001-init/up.sql"
printf '%s\n' 'add column email' > "$INTEGRATION/migrations/0002-next/up.sql"
commit_in "$INTEGRATION" 'spec 102 adds two migrations'
HEAD_MIG_BASE=$(git -C "$INTEGRATION" rev-parse HEAD)
new_ticket 15 "$HEAD_MIG_BASE"
T15=$T
mkdir -p "$T15/migrations/0003-index"
printf '%s\n' 'create index users_email' > "$T15/migrations/0003-index/up.sql"
commit_in "$T15" 'ticket fifteen adds migration 0003-index'
TIP15=$(git -C "$T15" rev-parse HEAD)
SHORT15=$(git -C "$T15" rev-parse --short HEAD)
run_merge "$WORK/counter-t15.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t15 --test 'fake-test'
expect_exit 0 "a migration under a new number merges"
HEAD_AFTER_T15=$(git -C "$INTEGRATION" rev-parse HEAD)

new_ticket 16 "$HEAD_MIG_BASE"
T16=$T
mkdir -p "$T16/migrations/0003-unique"
printf '%s\n' 'create unique index users_email' > "$T16/migrations/0003-unique/up.sql"
commit_in "$T16" 'ticket sixteen adds migration 0003-unique'
TIP16=$(git -C "$T16" rev-parse HEAD)
SHORT16=$(git -C "$T16" rev-parse --short HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-migration.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t16 --test 'fake-test'
expect_exit 6 "two migrations under the same number, one directory each, exit 6"
expect_has 'numbered-dir migrations 0003' "the migration collision names the directory and the number" "$WORK/counter-migration.out.err"
expect_has 'migrations/0003-index/up.sql' "the migration collision names the Integration side's file" "$WORK/counter-migration.out.err"
expect_has 'migrations/0003-unique/up.sql' "the migration collision names the ticket side's file" "$WORK/counter-migration.out.err"
expect_has $'integration\t'"$SHORT15" "the migration collision cites the Integration side's commit" "$WORK/counter-migration.out.err"
expect_has $'ticket\t'"$SHORT16" "the migration collision cites the ticket side's commit" "$WORK/counter-migration.out.err"
expect_head "$HEAD_AFTER_T15" "a migration collision leaves the Integration branch where it was"
expect_clean "a migration collision leaves no half-merged state"
expect_test_not_run "a migration collision runs no tests"
expect_untouched "$T16" "$TIP16" "a migration collision leaves the ticket branch and worktree alone"

git -C "$T16" mv migrations/0003-unique migrations/0004-unique
commit_in "$T16" 'ticket sixteen re-bumps: migration 0004-unique'
TIP16=$(git -C "$T16" rev-parse HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-migration-rebump.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t16 --test 'fake-test'
expect_exit 0 "after the migration re-bump the rerun merges"
expect_quiet "$WORK/counter-migration-rebump.out.err" "a cleared migration collision prints nothing"
expect_content "$INTEGRATION" migrations/0004-unique/up.sql 'create unique index users_email' "the merge brings the renumbered migration"
expect_absent "$INTEGRATION" migrations/0003-unique/up.sql "the merge brings no migration 0003 from the ticket"
expect_content "$INTEGRATION" migrations/0003-index/up.sql 'create index users_email' "the merge keeps the Integration side's migration 0003"
expect_test_ran "the migration rerun runs the tests"

# --- the separator may be an underscore, the digits may be long -----------------
# spec-102 adds db/migrate/20260725000000_create_users.rb and
# 20260726000000_add_email.rb, so db/migrate is a numbered directory. t17 adds
# 20260727000000_create_index.rb and lands; t18 from the tip before that adds
# 20260727000000_add_unique_index.rb: the same timestamp, so they collide.
mkdir -p "$INTEGRATION/db/migrate"
printf '%s\n' 'create_table :users' > "$INTEGRATION/db/migrate/20260725000000_create_users.rb"
printf '%s\n' 'add_column :users, :email, :string' > "$INTEGRATION/db/migrate/20260726000000_add_email.rb"
commit_in "$INTEGRATION" 'spec 102 adds two timestamped migrations'
HEAD_BEFORE_T17=$(git -C "$INTEGRATION" rev-parse HEAD)
new_ticket 17 "$HEAD_BEFORE_T17"
T17=$T
printf '%s\n' 'add_index :users, :email' > "$T17/db/migrate/20260727000000_create_index.rb"
commit_in "$T17" 'ticket seventeen adds the 20260727 migration'
TIP17=$(git -C "$T17" rev-parse HEAD)
SHORT17=$(git -C "$T17" rev-parse --short HEAD)
run_merge "$WORK/counter-t17.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t17 --test 'fake-test'
expect_exit 0 "a timestamped migration under a new timestamp merges"
HEAD_AFTER_T17=$(git -C "$INTEGRATION" rev-parse HEAD)

new_ticket 18 "$HEAD_BEFORE_T17"
T18=$T
printf '%s\n' 'add_index :users, :email, unique: true' > "$T18/db/migrate/20260727000000_add_unique_index.rb"
commit_in "$T18" 'ticket eighteen adds a migration with the same timestamp'
TIP18=$(git -C "$T18" rev-parse HEAD)
SHORT18=$(git -C "$T18" rev-parse --short HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-underscore.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t18 --test 'fake-test'
expect_exit 6 "two migrations with the same timestamp and an underscore exit 6"
expect_has 'numbered-dir db/migrate 20260727000000' "the timestamp collision names the digits without the underscore" "$WORK/counter-underscore.out.err"
expect_has 'db/migrate/20260727000000_create_index.rb' "the timestamp collision names the Integration side's entry" "$WORK/counter-underscore.out.err"
expect_has 'db/migrate/20260727000000_add_unique_index.rb' "the timestamp collision names the ticket side's entry" "$WORK/counter-underscore.out.err"
expect_has $'integration\t'"$SHORT17" "the timestamp collision cites the Integration side's commit" "$WORK/counter-underscore.out.err"
expect_has $'ticket\t'"$SHORT18" "the timestamp collision cites the ticket side's commit" "$WORK/counter-underscore.out.err"
expect_head "$HEAD_AFTER_T17" "a timestamp collision leaves the Integration branch where it was"
expect_test_not_run "a timestamp collision runs no tests"
expect_untouched "$T18" "$TIP18" "a timestamp collision leaves the ticket branch and worktree alone"

# --- VERSION alone -------------------------------------------------------------
# t19 bumps VERSION to 1.6.0 and lands. t25 from the tip before that sets it to
# 1.6.0 too and merges nothing back, the Brief's form (SKILL.md step 5): the
# gate lists VERSION, and after the re-bump the gate clears but the rerun is
# the textual conflict of that line, exit 3 -- the usual outcome without a
# merge-back. t20 from the same tip sets it to 1.6.0 too and merges the
# Integration branch back (as t2 does, so that its later re-bump merges
# without a textual conflict): only the version file collides, and moving that
# one file on lets the rerun merge.
HEAD_BEFORE_T19=$(git -C "$INTEGRATION" rev-parse HEAD)
new_ticket 19 "$HEAD_BEFORE_T19"
T19=$T
printf '%s\n' '1.6.0' > "$T19/VERSION"
commit_in "$T19" 'ticket nineteen bumps VERSION to 1.6.0'
TIP19=$(git -C "$T19" rev-parse HEAD)
SHORT19=$(git -C "$T19" rev-parse --short HEAD)
run_merge "$WORK/counter-t19.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t19 --test 'fake-test'
expect_exit 0 "the nineteenth ticket lands"
HEAD_AFTER_T19=$(git -C "$INTEGRATION" rev-parse HEAD)

new_ticket 25 "$HEAD_BEFORE_T19"
T25=$T
printf '%s\n' '1.6.0' > "$T25/VERSION"
commit_in "$T25" 'ticket twenty-five sets VERSION to 1.6.0 as well'
TIP25=$(git -C "$T25" rev-parse HEAD)
SHORT25=$(git -C "$T25" rev-parse --short HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-version-nomergeback.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t25 --test 'fake-test'
expect_exit 6 "VERSION set to the same value without a merge-back exits 6"
expect_has 'version VERSION' "a VERSION-only collision without a merge-back names the version file" "$WORK/counter-version-nomergeback.out.err"
expect_has $'ticket\t'"$SHORT25" "a VERSION-only collision without a merge-back cites the ticket side's commit" "$WORK/counter-version-nomergeback.out.err"
expect_head "$HEAD_AFTER_T19" "a VERSION-only collision without a merge-back leaves the Integration branch where it was"
expect_test_not_run "a VERSION-only collision without a merge-back runs no tests"
printf '%s\n' '1.7.0' > "$T25/VERSION"
commit_in "$T25" 'ticket twenty-five re-bumps VERSION to 1.7.0 without merging back'
TIP25=$(git -C "$T25" rev-parse HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-version-nomergeback-rebump.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t25 --test 'fake-test'
expect_exit 3 "after a re-bump of VERSION alone without a merge-back the rerun is a conflict"
expect_has 'conflict merging spec-102-t25 into spec-102' "the rerun after the re-bump goes to the conflict path" "$WORK/counter-version-nomergeback-rebump.out.err"
expect_has 'VERSION' "the rerun after the re-bump names VERSION as the conflicted file" "$WORK/counter-version-nomergeback-rebump.out.err"
expect_without 'version VERSION' "the rerun after the re-bump no longer lists VERSION as a collision" "$WORK/counter-version-nomergeback-rebump.out.err"
expect_head "$HEAD_AFTER_T19" "the rerun after the re-bump leaves the Integration branch where it was"
expect_clean "the rerun after the re-bump leaves no half-merged state"
expect_test_not_run "the rerun after the re-bump runs no tests"
expect_untouched "$T25" "$TIP25" "the rerun after the re-bump leaves the ticket branch and worktree alone"

new_ticket 20 "$HEAD_BEFORE_T19"
T20=$T
printf '%s\n' '1.6.0' > "$T20/VERSION"
commit_in "$T20" 'ticket twenty sets VERSION to 1.6.0 as well'
SHORT20=$(git -C "$T20" rev-parse --short HEAD)
git -C "$T20" merge --quiet --no-edit spec-102
TIP20=$(git -C "$T20" rev-parse HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-version-only.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t20 --test 'fake-test'
expect_exit 6 "VERSION set to the same value by both sides, nothing else, exits 6"
expect_has 'version VERSION' "a VERSION-only collision names the version file" "$WORK/counter-version-only.out.err"
expect_without 'numbered-dir' "a VERSION-only collision lists no numbered directory" "$WORK/counter-version-only.out.err"
expect_has $'integration\t'"$SHORT19" "a VERSION-only collision cites the Integration side's commit" "$WORK/counter-version-only.out.err"
expect_has $'ticket\t'"$SHORT20" "a VERSION-only collision cites the ticket side's commit" "$WORK/counter-version-only.out.err"
expect_head "$HEAD_AFTER_T19" "a VERSION-only collision leaves the Integration branch where it was"
expect_clean "a VERSION-only collision leaves no half-merged state"
expect_test_not_run "a VERSION-only collision runs no tests"
expect_untouched "$T20" "$TIP20" "a VERSION-only collision leaves the ticket branch and worktree alone"

printf '%s\n' '1.7.0' > "$T20/VERSION"
commit_in "$T20" 'ticket twenty re-bumps VERSION to 1.7.0'
TIP20=$(git -C "$T20" rev-parse HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-version-only-rebump.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t20 --test 'fake-test'
expect_exit 0 "after a re-bump of VERSION alone the rerun merges"
expect_quiet "$WORK/counter-version-only-rebump.out.err" "a cleared VERSION-only collision prints nothing"
expect_merged "$TIP20" "the re-bumped VERSION-only ticket lands"
expect_content "$INTEGRATION" VERSION '1.7.0' "the merge brings the re-bumped VERSION"
expect_test_ran "the VERSION-only rerun runs the tests"

# --- a tab in a cited subject keeps the line at four fields ---------------------
# t22 adds ADR 0030-a with a tab in its subject and lands; t23 from the tip
# before that adds ADR 0030-b. The collision cites t22's commit on the
# integration side, and the tab in that subject must come out as a space, not
# as a fifth field.
HEAD_BEFORE_T22=$(git -C "$INTEGRATION" rev-parse HEAD)
new_ticket 22 "$HEAD_BEFORE_T22"
T22=$T
printf '%s\n' 'adr thirty a' > "$T22/docs/adr/0030-a.md"
git -C "$T22" add -A
git -C "$T22" commit --quiet -m "ticket twenty-two adds ADR 0030-a"$'\t'"with a tab"
SHORT22=$(git -C "$T22" rev-parse --short HEAD)
run_merge "$WORK/counter-t22.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t22 --test 'fake-test'
expect_exit 0 "a ticket whose subject holds a tab lands"
HEAD_AFTER_T22=$(git -C "$INTEGRATION" rev-parse HEAD)

new_ticket 23 "$HEAD_BEFORE_T22"
T23=$T
printf '%s\n' 'adr thirty b' > "$T23/docs/adr/0030-b.md"
commit_in "$T23" 'ticket twenty-three adds ADR 0030-b'
SHORT23=$(git -C "$T23" rev-parse --short HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-tab.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t23 --test 'fake-test'
expect_exit 6 "a collision cited from a subject with a tab exits 6"
expect_has $'numbered-dir docs/adr 0030\tintegration\t'"$SHORT22 ticket twenty-two adds ADR 0030-a with a tab"$'\t'"docs/adr/0030-a.md" \
  "a tab in a cited subject comes out as a space, in the same field" "$WORK/counter-tab.out.err"
fields=$(awk -F'\t' '$1 == "numbered-dir docs/adr 0030" { print NF }' "$WORK/counter-tab.out.err" | sort -u | tr '\n' ' ')
if [ "$fields" = "4 " ]; then
  ok "both collision lines keep four fields with a tab in a subject"
else
  bad "both collision lines keep four fields with a tab in a subject" "fields per line: [$fields]"
fi
expect_head "$HEAD_AFTER_T22" "a collision cited from a subject with a tab merges nothing"
expect_test_not_run "a collision cited from a subject with a tab runs no tests"

# --- an entry both sides modified is a conflict, not a collision ----------------
# The gate judges additions only (--diff-filter=A): t24 from the tip before an
# edit of the existing docs/adr/0001-one.md makes a different edit to the same
# file. Nothing was added on either side, so the gate lists nothing and the
# merge is git's own textual conflict, exit 3.
new_ticket 24 "$HEAD_AFTER_T22"
T24=$T
printf '%s\n' 'adr one, ticket edit' > "$T24/docs/adr/0001-one.md"
commit_in "$T24" 'ticket twenty-four edits ADR 0001'
printf '%s\n' 'adr one, integration edit' > "$INTEGRATION/docs/adr/0001-one.md"
commit_in "$INTEGRATION" 'spec 102 edits ADR 0001'
HEAD_AFTER_EDIT=$(git -C "$INTEGRATION" rev-parse HEAD)
: > "$TEST_LOG"
run_merge "$WORK/counter-modified.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t24 --test 'fake-test'
expect_exit 3 "an entry both sides modified is a conflict, not a collision"
expect_has 'conflict merging spec-102-t24 into spec-102' "a modified entry goes to git's conflict path" "$WORK/counter-modified.out.err"
expect_has 'docs/adr/0001-one.md' "a modified entry names the conflicted file" "$WORK/counter-modified.out.err"
expect_without 'numbered-dir' "a modified entry is not listed as a numbered-dir collision" "$WORK/counter-modified.out.err"
expect_head "$HEAD_AFTER_EDIT" "a modified entry leaves the Integration branch where it was"
expect_clean "a modified entry leaves no half-merged state"
expect_test_not_run "a modified entry runs no tests"

# --- --close-ticket: only the exit 0 path touches an issue ------------------------
# The fake gh records every call on a line of GH_LOG. No run above passed
# --close-ticket, so the log is still empty; from here each case empties the log
# before its run and reads it back.
expect_gh_none() { # name — the fake gh recorded no call since the log was last emptied
  if [ -s "$GH_LOG" ]; then
    bad "$1" "gh was called: $(cat "$GH_LOG")"
  else
    ok "$1"
  fi
}

expect_gh_call() { # text name — a recorded gh call holds <text>
  if grep -Fq -- "$1" "$GH_LOG" 2>/dev/null; then
    ok "$2"
  else
    bad "$2" "no gh call holds [$1]; $(cat "$GH_LOG" 2>/dev/null)"
  fi
}

expect_gh_calls() { # count name — exactly <count> gh calls since the log was last emptied
  got=$(wc -l < "$GH_LOG" 2>/dev/null | tr -d ' ')
  if [ "${got:-0}" = "$1" ]; then
    ok "$2"
  else
    bad "$2" "calls=${got:-0}, expected $1; $(cat "$GH_LOG" 2>/dev/null)"
  fi
}

expect_gh_none "no run without --close-ticket calls gh"
HEAD_BEFORE_CLOSE=$(git -C "$INTEGRATION" rev-parse HEAD)

# The option takes an issue number, and a usage error is over before the gate:
# nothing merged, nothing closed.
run_merge "$WORK/close-lone.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t21 --test 'fake-test' --close-ticket
expect_exit 64 "a --close-ticket without a number exits 64"
expect_has '--close-ticket requires an issue number' "a --close-ticket without a number says so" "$WORK/close-lone.out.err"
run_merge "$WORK/close-empty.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t21 --test 'fake-test' --close-ticket ''
expect_exit 64 "an empty --close-ticket exits 64"
run_merge "$WORK/close-zero.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t21 --test 'fake-test' --close-ticket 0
expect_exit 64 "a --close-ticket of zero exits 64"
run_merge "$WORK/close-text.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t21 --test 'fake-test' --close-ticket t21
expect_exit 64 "a --close-ticket that is not an issue number exits 64"
expect_has '--close-ticket requires an issue number' "a --close-ticket that is not an issue number names the option" "$WORK/close-text.out.err"
expect_without 'integer expression expected' "a --close-ticket that is not an issue number is rejected before any numeric test" "$WORK/close-text.out.err"
run_merge "$WORK/close-hash.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t21 --test 'fake-test' --close-ticket '#31'
expect_exit 64 "a --close-ticket written as #31 exits 64"
expect_gh_none "usage errors of --close-ticket call gh"
expect_head "$HEAD_BEFORE_CLOSE" "usage errors of --close-ticket change nothing"

# Exit 0: the Ticket is closed with one comment that names the merger, the
# Ticket branch, the integration branch and the merge commit.
new_ticket 31 "$HEAD_BEFORE_CLOSE"
T31=$T
printf '%s\n' 'feature thirty-one' > "$T31/feature31.txt"
commit_in "$T31" 'ticket thirty-one adds a feature'
TIP31=$(git -C "$T31" rev-parse HEAD)
: > "$GH_LOG"
run_merge "$WORK/close-ok.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t31 --test 'fake-test' --close-ticket 31
expect_exit 0 "a merge with --close-ticket exits 0"
expect_merged "$TIP31" "a merge with --close-ticket lands the ticket"
expect_test_ran "a merge with --close-ticket runs the tests"
expect_gh_calls 1 "a passing merge makes one gh call"
expect_gh_call 'issue close 31 --comment ' "a passing merge closes the Ticket it was given"
expect_gh_call '--reason completed' "the Ticket is closed as completed"
expect_gh_call 'scripts/merge-ticket.sh' "the closing comment names the merger"
expect_gh_call 'spec-102-t31' "the closing comment names the ticket branch"
expect_gh_call 'spec-102' "the closing comment names the integration branch"
MERGE31=$(git -C "$INTEGRATION" rev-parse --short=7 HEAD)
expect_gh_call "（${MERGE31}）" "the closing comment names the merge commit"
expect_has 'merge-ticket: closed #31' "the merger reports the Ticket it closed" "$WORK/close-ok.out"
if awk '/^merge-ticket: tests passed$/ { t = NR } /^merge-ticket: closed #31$/ { c = NR } END { exit !(t && c && t < c) }' "$WORK/close-ok.out"; then
  ok "the Ticket is closed after the tests passed"
else
  bad "the Ticket is closed after the tests passed" "$(cat "$WORK/close-ok.out")"
fi

# The option repeats: one merge, two Tickets, one call each, in the order
# given; a number given twice, with or without leading zeros, is one Ticket.
new_ticket 32 "$(git -C "$INTEGRATION" rev-parse HEAD)"
T32=$T
printf '%s\n' 'feature thirty-two' > "$T32/feature32.txt"
commit_in "$T32" 'ticket thirty-two adds a feature'
TIP32=$(git -C "$T32" rev-parse HEAD)
: > "$GH_LOG"
run_merge "$WORK/close-twice.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t32 --test 'fake-test' --close-ticket 32 --close-ticket 032 --close-ticket 31
expect_exit 0 "a merge closing two Tickets exits 0"
expect_merged "$TIP32" "a merge closing two Tickets lands the ticket"
expect_gh_calls 2 "each Ticket named is one gh call, a number given twice is one Ticket"
if head -n 1 "$GH_LOG" | grep -q '^issue close 32 --comment '; then
  ok "the Tickets are closed in the order given"
else
  bad "the Tickets are closed in the order given" "$(cat "$GH_LOG")"
fi
expect_gh_call 'issue close 31 --comment ' "the second Ticket named is closed"
expect_without 'issue close 032' "a number with leading zeros is closed by its number" "$GH_LOG"
expect_has 'merge-ticket: closed #32' "the merger reports the first Ticket" "$WORK/close-twice.out"
expect_has 'merge-ticket: closed #31' "the merger reports the second Ticket" "$WORK/close-twice.out"

# gh fails for one Ticket every time: the merge and the test run did pass, so
# the exit stays 0, the Ticket is named on stderr with the hand action, and the
# merger does not report it as closed. It was tried twice: once more after the
# first failure, then given up.
new_ticket 33 "$(git -C "$INTEGRATION" rev-parse HEAD)"
T33=$T
printf '%s\n' 'feature thirty-three' > "$T33/feature33.txt"
commit_in "$T33" 'ticket thirty-three adds a feature'
TIP33=$(git -C "$T33" rev-parse HEAD)
: > "$GH_LOG"
: > "$GH_LOG.sleep"
GH_FAIL_CLOSE=33 run_merge "$WORK/close-fails.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t33 --test 'fake-test' --close-ticket 33
expect_exit 0 "a Ticket gh could not close does not fail the merge"
expect_merged "$TIP33" "a Ticket gh could not close keeps the merge"
expect_has 'fake gh: could not close #33' "gh's own message is passed through" "$WORK/close-fails.out.err"
expect_has 'could not close #33 on the first try; trying once more after 5 seconds' \
  "a Ticket gh could not close is tried once more" "$WORK/close-fails.out.err"
expect_has 'could not close #33: close it by hand (gh issue close 33)' "a Ticket gh could not close is named on stderr" "$WORK/close-fails.out.err"
expect_has 'the merge' "a Ticket gh could not close names the merge that stands" "$WORK/close-fails.out.err"
expect_without 'merge-ticket: closed #33' "a Ticket gh could not close is not reported as closed" "$WORK/close-fails.out"
expect_gh_calls 2 "a Ticket gh never closes is tried twice, no more"
if [ "$(grep -c 'fake gh: could not close #33' "$WORK/close-fails.out.err")" = 2 ] && [ "$(cat "$GH_LOG.sleep")" = 5 ]; then
  ok "each failed try passes gh's message through, with one 5-second pause between them"
else
  bad "each failed try passes gh's message through, with one 5-second pause between them" \
    "messages=$(grep -c 'fake gh: could not close #33' "$WORK/close-fails.out.err"), pause=[$(cat "$GH_LOG.sleep")]"
fi

# gh fails once and then works (a dropped connection, a 5xx): the merger
# tries the close once more after the pause, reports the Ticket as closed and
# exits 0, and the transient failure leaves nothing for the session to do.
new_ticket 39 "$(git -C "$INTEGRATION" rev-parse HEAD)"
T39=$T
printf '%s\n' 'feature thirty-nine' > "$T39/feature39.txt"
commit_in "$T39" 'ticket thirty-nine adds a feature'
TIP39=$(git -C "$T39" rev-parse HEAD)
: > "$GH_LOG"
: > "$GH_LOG.sleep"
rm -f "$GH_LOG.failed-once-39"
GH_FAIL_CLOSE_ONCE=39 run_merge "$WORK/close-retry.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t39 --test 'fake-test' --close-ticket 39
expect_exit 0 "a close that fails once does not fail the merge"
expect_merged "$TIP39" "a close that fails once lands the ticket"
expect_gh_calls 2 "a close that fails once is tried twice"
if [ "$(grep -c '^issue close 39 --comment ' "$GH_LOG")" = 2 ]; then
  ok "the retry is the same close, with its comment"
else
  bad "the retry is the same close, with its comment" "$(cat "$GH_LOG")"
fi
expect_has 'merge-ticket: closed #39 (on the second try)' "a Ticket closed on the retry is reported as closed" "$WORK/close-retry.out"
expect_has 'could not close #39 on the first try; trying once more after 5 seconds' "the retry is announced on stderr" "$WORK/close-retry.out.err"
expect_without 'close it by hand' "a Ticket closed on the retry is not named as left open" "$WORK/close-retry.out.err"
if [ "$(grep -c 'fake gh: could not close #39' "$WORK/close-retry.out.err")" = 1 ] && [ "$(cat "$GH_LOG.sleep")" = 5 ]; then
  ok "gh's one failure is passed through, and the merger pauses 5 seconds before the retry"
else
  bad "gh's one failure is passed through, and the merger pauses 5 seconds before the retry" \
    "messages=$(grep -c 'fake gh: could not close #39' "$WORK/close-retry.out.err"), pause=[$(cat "$GH_LOG.sleep")]"
fi

# A Ticket gh never closes does not stop the Tickets after it: one merge
# closing two, the first of which gh refuses every time. Both of its tries are
# made, then the second Ticket is closed as usual, and the exit stays 0.
new_ticket 42 "$(git -C "$INTEGRATION" rev-parse HEAD)"
T42=$T
printf '%s\n' 'feature forty-two' > "$T42/feature42.txt"
commit_in "$T42" 'ticket forty-two adds a feature'
TIP42=$(git -C "$T42" rev-parse HEAD)
: > "$GH_LOG"
: > "$GH_LOG.sleep"
GH_FAIL_CLOSE=41 run_merge "$WORK/close-next.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t42 --test 'fake-test' --close-ticket 41 --close-ticket 42
expect_exit 0 "a Ticket gh could not close does not stop the Tickets after it"
expect_merged "$TIP42" "a Ticket gh could not close keeps the merge of the next one"
expect_gh_calls 3 "a Ticket gh never closes is tried twice and the Ticket after it is still closed"
expect_has 'merge-ticket: closed #42' "the Ticket after one gh could not close is reported as closed" "$WORK/close-next.out"
expect_has 'could not close #41: close it by hand (gh issue close 41)' \
  "a Ticket gh could not close is still named on stderr when Tickets follow it" "$WORK/close-next.out.err"
if [ "$(awk '{print $3}' "$GH_LOG" | tr '\n' ' ')" = '41 41 42 ' ]; then
  ok "the Ticket after one gh could not close is closed after both tries of the failed one"
else
  bad "the Ticket after one gh could not close is closed after both tries of the failed one" "$(cat "$GH_LOG")"
fi

# Every other exit leaves the issue alone and does not call gh: a gate miss
# (2), a conflict (3), failing tests (4), a Ticket already landed (5) and a
# shared counter collision (6).
new_ticket 34 "$(git -C "$INTEGRATION" rev-parse HEAD)"
: > "$GH_LOG"
run_merge "$WORK/close-gate.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t34 --test 'fake-test' --close-ticket 34
expect_exit 2 "a gate miss with --close-ticket exits 2"
expect_gh_none "a gate miss closes nothing"

new_ticket 35 "$(git -C "$INTEGRATION" rev-parse HEAD)"
T35=$T
printf '%s\n' 'ticket readme' > "$T35/README.md"
commit_in "$T35" 'ticket thirty-five edits the readme'
printf '%s\n' 'integration readme' > "$INTEGRATION/README.md"
commit_in "$INTEGRATION" 'spec 102 edits the readme'
: > "$GH_LOG"
run_merge "$WORK/close-conflict.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t35 --test 'fake-test' --close-ticket 35
expect_exit 3 "a conflict with --close-ticket exits 3"
expect_gh_none "a conflict closes nothing"

new_ticket 36 "$(git -C "$INTEGRATION" rev-parse HEAD)"
T36=$T
printf '%s\n' 'feature thirty-six' > "$T36/feature36.txt"
commit_in "$T36" 'ticket thirty-six adds a feature'
TIP36=$(git -C "$T36" rev-parse HEAD)
: > "$TEST_FAIL"
: > "$GH_LOG"
run_merge "$WORK/close-tests-fail.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t36 --test 'fake-test' --close-ticket 36
expect_exit 4 "failing tests with --close-ticket exit 4"
expect_merged "$TIP36" "failing tests with --close-ticket keep the merge"
expect_gh_none "failing tests close nothing"
rm -f "$TEST_FAIL"

: > "$GH_LOG"
run_merge "$WORK/close-landed.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t31 --test 'fake-test' --close-ticket 31
expect_exit 5 "a Ticket already landed with --close-ticket exits 5"
expect_gh_none "a Ticket already landed is not closed again"

HEAD_BEFORE_T37=$(git -C "$INTEGRATION" rev-parse HEAD)
new_ticket 37 "$HEAD_BEFORE_T37"
T37=$T
printf '%s\n' 'adr forty a' > "$T37/docs/adr/0040-a.md"
commit_in "$T37" 'ticket thirty-seven adds ADR 0040-a'
: > "$GH_LOG"
run_merge "$WORK/close-t37.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t37 --test 'fake-test'
expect_exit 0 "the thirty-seventh ticket lands"
expect_gh_none "a landing without --close-ticket closes nothing"
new_ticket 38 "$HEAD_BEFORE_T37"
T38=$T
printf '%s\n' 'adr forty b' > "$T38/docs/adr/0040-b.md"
commit_in "$T38" 'ticket thirty-eight adds ADR 0040-b'
: > "$GH_LOG"
run_merge "$WORK/close-collision.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t38 --test 'fake-test' --close-ticket 38
expect_exit 6 "a counter collision with --close-ticket exits 6"
expect_gh_none "a counter collision closes nothing"
expect_clean "the --close-ticket cases leave a clean worktree"

# --- the report's item 6 decides whether a Ticket is closed (票 #157) -------------
# The worker report's fixed item 6 (待主人做的验收) is the only trigger: when it is
# anything but 无, the merger has merged and run the tests, closes no
# --close-ticket issue at all, says how to go on on both stderr and stdout, and
# exits 0. Item 5 (未执行的放宽项) never triggers, a five-item report without
# item 6 counts as 无, and no --report / --sidecar at all keeps every case above
# exactly as it was. Everything runs off the same repo and fake gh as above.

# A HITL case's Ticket: spec-102-t<n> off the Integration tip, one
# feature<n>.txt committed, and its tip in HITL_TIP. The case merges the
# branch it names itself.
new_hitl_ticket() { # n
  new_ticket "$1" "$(git -C "$INTEGRATION" rev-parse HEAD)"
  printf '%s\n' "feature $1" > "$T/feature$1.txt"
  commit_in "$T" "ticket $1 adds a feature"
  HITL_TIP=$(git -C "$T" rev-parse HEAD)
}

# Item 6 = 无: the Ticket is closed as usual.
new_hitl_ticket 51
cat > "$WORK/report-51.md" <<'EOF'
1. **改动摘要**：改了 feature51.txt。

2. **验收证据**：无。

3. **未完成或偏离 Brief 之处**：无。

4. **范围外发现 / 设计级疑问**：无。

5. **未执行的放宽项**：无。

6. **待主人做的验收**：无。
EOF
: > "$GH_LOG"
run_merge "$WORK/hitl-none.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t51 --test 'fake-test' --close-ticket 51 --report "$WORK/report-51.md"
expect_exit 0 "a report with item 6 无 closes the Ticket"
expect_merged "$HITL_TIP" "a report with item 6 无 lands the ticket"
expect_gh_calls 1 "a report with item 6 无 makes one gh call"
expect_gh_call 'issue close 51 --comment ' "a report with item 6 无 closes the Ticket with a comment"
expect_gh_call '--reason completed' "a report with item 6 无 closes as completed"
expect_has 'merge-ticket: closed #51' "a report with item 6 无 reports the close" "$WORK/hitl-none.out"

# Item 6 = 「无」 (the quoted form, with a sentence mark): closed as usual too.
new_hitl_ticket 52
cat > "$WORK/report-52.md" <<'EOF'
5. **未执行的放宽项**：无。

6. **待主人做的验收**：「无」。
EOF
: > "$GH_LOG"
run_merge "$WORK/hitl-quoted.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t52 --test 'fake-test' --close-ticket 52 --report "$WORK/report-52.md"
expect_exit 0 "a report with item 6 「无」 closes the Ticket"
expect_merged "$HITL_TIP" "a report with item 6 「无」 lands the ticket"
expect_gh_calls 1 "a report with item 6 「无」 makes one gh call"
expect_has 'merge-ticket: closed #52' "a report with item 6 「无」 reports the close" "$WORK/hitl-quoted.out"

# Item 6 = “无” (the other 中文引号 pair): closed as usual too.
new_hitl_ticket 61
cat > "$WORK/report-61.md" <<'EOF'
5. **未执行的放宽项**：无。

6. **待主人做的验收**：“无”
EOF
: > "$GH_LOG"
run_merge "$WORK/hitl-curl-quoted.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t61 --test 'fake-test' --close-ticket 61 --report "$WORK/report-61.md"
expect_exit 0 "a report with item 6 “无” closes the Ticket"
expect_merged "$HITL_TIP" "a report with item 6 “无” lands the ticket"
expect_gh_calls 1 "a report with item 6 “无” makes one gh call"
expect_has 'merge-ticket: closed #61' "a report with item 6 “无” reports the close" "$WORK/hitl-curl-quoted.out"

# Item 6 = 「无。」 (the 句号 inside the quotes): the quote pair goes before the
# trailing mark is stripped, so nothing used to strip that mark and 「无。」 was
# read as acceptance; it closes as usual now (票 #151 审查修复 r2).
new_hitl_ticket 63
cat > "$WORK/report-63.md" <<'EOF'
5. **未执行的放宽项**：无。

6. **待主人做的验收**：「无。」
EOF
: > "$GH_LOG"
run_merge "$WORK/hitl-quoted-period.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t63 --test 'fake-test' --close-ticket 63 --report "$WORK/report-63.md"
expect_exit 0 "a report with item 6 「无。」 closes the Ticket"
expect_merged "$HITL_TIP" "a report with item 6 「无。」 lands the ticket"
expect_gh_calls 1 "a report with item 6 「无。」 makes one gh call"
expect_has 'merge-ticket: closed #63' "a report with item 6 「无。」 reports the close" "$WORK/hitl-quoted-period.out"

# Item 6 = “无。” (the same, with the other 中文引号 pair): closes as usual too.
new_hitl_ticket 64
cat > "$WORK/report-64.md" <<'EOF'
5. **未执行的放宽项**：无。

6. **待主人做的验收**：“无。”
EOF
: > "$GH_LOG"
run_merge "$WORK/hitl-curl-quoted-period.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t64 --test 'fake-test' --close-ticket 64 --report "$WORK/report-64.md"
expect_exit 0 "a report with item 6 “无。” closes the Ticket"
expect_merged "$HITL_TIP" "a report with item 6 “无。” lands the ticket"
expect_gh_calls 1 "a report with item 6 “无。” makes one gh call"
expect_has 'merge-ticket: closed #64' "a report with item 6 “无。” reports the close" "$WORK/hitl-curl-quoted-period.out"

# Item 6 lists owner actions: merge, tests, exit 0, no gh call, one line on each
# of stderr and stdout, and no "closed #" on stdout.
new_hitl_ticket 53
cat > "$WORK/report-53.md" <<'EOF'
1. **改动摘要**：改了 feature53.txt。

5. **未执行的放宽项**：无。

6. **待主人做的验收**：
   - 动作：在手机上登录并回传截图。
   - 入口：设置 → 账户。
   - 需要回传的结果：登录成功的截图。
EOF
: > "$GH_LOG"
run_merge "$WORK/hitl-yes.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t53 --test 'fake-test' --close-ticket 53 --report "$WORK/report-53.md"
expect_exit 0 "a report with item 6 not 无 exits 0"
expect_merged "$HITL_TIP" "a report with item 6 not 无 lands the ticket"
expect_test_ran "a report with item 6 not 无 runs the tests"
expect_gh_none "a report with item 6 not 无 closes nothing"
expect_has '开 ready-for-human 跟进票后由会话关原票' \
  "a report with item 6 not 无 says how to go on on stderr" "$WORK/hitl-yes.out.err"
expect_has '开 ready-for-human 跟进票后由会话关原票' \
  "a report with item 6 not 无 says how to go on on stdout too" "$WORK/hitl-yes.out"
expect_without 'merge-ticket: closed #' "a report with item 6 not 无 reports no close" "$WORK/hitl-yes.out"

# The same, reached through --sidecar: the reader takes worker_done.report_path
# and not the top-level report_path (which here points at a 无 report, so a
# reader that took it would close).
new_hitl_ticket 54
cat > "$WORK/report-54.md" <<'EOF'
6. **待主人做的验收**：
   - 动作：在真机上扫码登录。
EOF
cat > "$WORK/decoy-54.md" <<'EOF'
6. **待主人做的验收**：无。
EOF
cat > "$WORK/dispatch-54.json" <<EOF
{
  "version": "1",
  "stage": "implement",
  "report_path": "$WORK/decoy-54.md",
  "worker_done": {
    "outcome": "succeeded",
    "report_path": "$WORK/report-54.md",
    "message_id": "msg54",
    "received_at": "2026-11-30T00:00:00Z"
  }
}
EOF
: > "$GH_LOG"
run_merge "$WORK/hitl-sidecar.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t54 --test 'fake-test' --close-ticket 54 --sidecar "$WORK/dispatch-54.json"
expect_exit 0 "--sidecar with item 6 not 无 exits 0"
expect_merged "$HITL_TIP" "--sidecar with item 6 not 无 lands the ticket"
expect_test_ran "--sidecar with item 6 not 无 runs the tests"
expect_gh_none "--sidecar with item 6 not 无 closes nothing"
expect_has '开 ready-for-human 跟进票后由会话关原票' \
  "--sidecar with item 6 not 无 says how to go on on stderr" "$WORK/hitl-sidecar.out.err"
expect_has '开 ready-for-human 跟进票后由会话关原票' \
  "--sidecar with item 6 not 无 says how to go on on stdout too" "$WORK/hitl-sidecar.out"
expect_without 'merge-ticket: closed #' "--sidecar with item 6 not 无 reports no close" "$WORK/hitl-sidecar.out"

# A hit skips every Ticket of that merge, not just the first.
new_hitl_ticket 55
: > "$GH_LOG"
run_merge "$WORK/hitl-many.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t55 --test 'fake-test' --close-ticket 55 --close-ticket 56 --report "$WORK/report-53.md"
expect_exit 0 "a hit with two --close-ticket exits 0"
expect_merged "$HITL_TIP" "a hit with two --close-ticket lands the ticket"
expect_gh_none "a hit closes neither of the Tickets it was given"

# With no --close-ticket there is no close to skip, but item 6 is the owner's
# whichever way the flag went: the same report lands the ticket, calls no gh,
# and still prints the HITL note on both stderr and stdout (票 #151 审查修复 r2).
new_hitl_ticket 62
: > "$GH_LOG"
run_merge "$WORK/hitl-noclose.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t62 --test 'fake-test' --report "$WORK/report-53.md"
expect_exit 0 "a hit with no --close-ticket exits 0"
expect_merged "$HITL_TIP" "a hit with no --close-ticket lands the ticket"
expect_gh_none "a hit with no --close-ticket calls gh on nothing"
expect_has '开 ready-for-human 跟进票后由会话关原票' \
  "a hit with no --close-ticket prints the note on stdout" "$WORK/hitl-noclose.out"
expect_has '开 ready-for-human 跟进票后由会话关原票' \
  "a hit with no --close-ticket prints the note on stderr" "$WORK/hitl-noclose.out.err"

# Item 6 present but empty: still no close, and the line names the report.
new_hitl_ticket 57
cat > "$WORK/report-57.md" <<'EOF'
5. **未执行的放宽项**：无。

6. **待主人做的验收**：

## 完成后（worker_done）
EOF
: > "$GH_LOG"
run_merge "$WORK/hitl-empty.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t57 --test 'fake-test' --close-ticket 57 --report "$WORK/report-57.md"
expect_exit 0 "an empty item 6 exits 0"
expect_merged "$HITL_TIP" "an empty item 6 lands the ticket"
expect_gh_none "an empty item 6 closes nothing"
expect_has "worker 未填第 6 项，见报告 $WORK/report-57.md" \
  "an empty item 6 names the empty item and the report on stderr" "$WORK/hitl-empty.out.err"
expect_has "worker 未填第 6 项，见报告 $WORK/report-57.md" \
  "an empty item 6 names the empty item and the report on stdout too" "$WORK/hitl-empty.out"

# An older five-item report (no item 6): counts as 无 and closes as usual.
new_hitl_ticket 58
cat > "$WORK/report-58.md" <<'EOF'
1. **改动摘要**：改了 feature58.txt。

2. **验收证据**：无。

3. **未完成或偏离 Brief 之处**：无。

4. **范围外发现 / 设计级疑问**：无。

5. **未执行的放宽项**：无。
EOF
: > "$GH_LOG"
run_merge "$WORK/hitl-five.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t58 --test 'fake-test' --close-ticket 58 --report "$WORK/report-58.md"
expect_exit 0 "a five-item report exits 0"
expect_merged "$HITL_TIP" "a five-item report lands the ticket"
expect_gh_calls 1 "a five-item report closes the Ticket as usual"
expect_has 'merge-ticket: closed #58' "a five-item report reports the close" "$WORK/hitl-five.out"

# Item 5 not 无 but item 6 无: the loosening never triggers, the Ticket closes.
new_hitl_ticket 59
cat > "$WORK/report-59.md" <<'EOF'
5. **未执行的放宽项**：跳过了需要放宽权限的 smoke 步骤。

6. **待主人做的验收**：无。
EOF
: > "$GH_LOG"
run_merge "$WORK/hitl-loosening.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t59 --test 'fake-test' --close-ticket 59 --report "$WORK/report-59.md"
expect_exit 0 "a loosening with item 6 无 exits 0"
expect_merged "$HITL_TIP" "a loosening with item 6 无 lands the ticket"
expect_gh_calls 1 "a loosening with item 6 无 closes the Ticket as usual"
expect_has 'merge-ticket: closed #59' "a loosening with item 6 无 reports the close" "$WORK/hitl-loosening.out"

# Bad usage of the report entry, caught before the gate: nothing merged, no gh.
new_hitl_ticket 60
HEAD_BEFORE_REPORT_USAGE=$(git -C "$INTEGRATION" rev-parse HEAD)
cat > "$WORK/dispatch-noworker.json" <<'EOF'
{
  "version": "1",
  "stage": "implement"
}
EOF
: > "$GH_LOG"
run_merge "$WORK/hitl-report-lone.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t60 --test 'fake-test' --report
expect_exit 64 "a --report without a path exits 64"
expect_has '--report requires a path' "a --report without a path says so" "$WORK/hitl-report-lone.out.err"
run_merge "$WORK/hitl-report-empty.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t60 --test 'fake-test' --report ''
expect_exit 64 "an empty --report exits 64"
run_merge "$WORK/hitl-sidecar-lone.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t60 --test 'fake-test' --sidecar
expect_exit 64 "a --sidecar without a path exits 64"
run_merge "$WORK/hitl-both.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t60 --test 'fake-test' --report "$WORK/report-51.md" --sidecar "$WORK/dispatch-54.json"
expect_exit 64 "giving both --report and --sidecar exits 64"
expect_has 'may not be given together' "giving both --report and --sidecar says so" "$WORK/hitl-both.out.err"
run_merge "$WORK/hitl-sidecar-nodone.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t60 --test 'fake-test' --sidecar "$WORK/dispatch-noworker.json"
expect_exit 64 "a --sidecar without worker_done exits 64"
expect_has 'worker_done' "a --sidecar without worker_done names the missing key" "$WORK/hitl-sidecar-nodone.out.err"
run_merge "$WORK/hitl-report-missing.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t60 --test 'fake-test' --report "$WORK/no-such-report.md"
expect_exit 64 "a --report naming a missing file exits 64"
expect_gh_none "bad report usage calls gh"
expect_head "$HEAD_BEFORE_REPORT_USAGE" "bad report usage merges nothing"
expect_clean "the item 6 cases leave a clean worktree"

# --- platform CI deferral (票 #263; 规格 #252) ---------------------------------
# The merger reads the Spec body itself after the tests pass: a standalone line
# `平台 CI：Windows` defers every close, and so does a body it cannot read or an
# --integration that is not spec-<n>; any other readable body keeps the existing
# "close once merged" behaviour. The fake gh serves the body from
# GH_SPEC_BODY_DIR/<n>.body (default: a stub with no enable line), and GH_FAIL_VIEW
# names a Spec whose view fails.
SPEC_BODIES=$WORK/spec-bodies
mkdir -p "$SPEC_BODIES"

# A branch that is not spec-<n>: the spec number cannot be parsed, so a close
# defers with reason=no-spec-number. Built on its own worktree so the merger's
# --worktree gate passes.
NONSPEC=$WORK/non-spec
git -C "$MAIN" worktree add --quiet -b feature-x "$NONSPEC" main
NONSPEC=$(cd "$NONSPEC" && pwd -P)
NSTICKET=$WORK/non-spec-ticket
git -C "$MAIN" worktree add --quiet -b feature-x-t1 "$NSTICKET" feature-x
printf '%s\n' 'non-spec work' > "$NSTICKET/ns.txt"
git -C "$NSTICKET" add ns.txt
git -C "$NSTICKET" commit --quiet -m 'non-spec ticket work'
: > "$GH_LOG"
run_merge "$WORK/defer-nospec.out" --worktree "$NONSPEC" --integration feature-x \
  --ticket feature-x-t1 --test 'fake-test' --close-ticket 900
expect_exit 0 "a non-spec integration branch defers the close"
expect_gh_none "a non-spec integration branch calls no close"
expect_has 'merge-ticket: platform_ci=deferred ticket=900 reason=no-spec-number' \
  "a non-spec integration branch prints the no-spec-number reason" "$WORK/defer-nospec.out"

# Exact enable line: merged and tests pass, but no `gh issue close`, one
# machine-readable deferred line per --close-ticket, exit 0.
new_hitl_ticket 70
cat > "$SPEC_BODIES/102.body" <<'EOF'
## Problem Statement
Some spec text.

平台 CI：Windows
EOF
: > "$GH_LOG"
: > "$TEST_LOG"
GH_SPEC_BODY_DIR="$SPEC_BODIES" run_merge "$WORK/defer-enabled.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t70 --test 'fake-test' --close-ticket 70
expect_exit 0 "an enabled spec defers the close and exits 0"
expect_merged "$HITL_TIP" "an enabled spec still merges the ticket"
expect_test_ran "an enabled spec still runs the tests"
expect_gh_none "an enabled spec calls no gh issue close"
expect_has 'merge-ticket: platform_ci=deferred spec=102 ticket=70 reason=enabled' \
  "an enabled spec prints the deferred status line" "$WORK/defer-enabled.out"
expect_without 'merge-ticket: closed #70' "an enabled spec reports no close" "$WORK/defer-enabled.out"

# Similar wording is not the enable line: closes as usual.
new_hitl_ticket 71
cat > "$SPEC_BODIES/102.body" <<'EOF'
## 平台 CI：Windows
平台 CI: Windows
`平台 CI：Windows`
平台CI：Windows
平台 CI：Windows（仅 Windows）
EOF
: > "$GH_LOG"
GH_SPEC_BODY_DIR="$SPEC_BODIES" run_merge "$WORK/defer-similar.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t71 --test 'fake-test' --close-ticket 71
expect_exit 0 "similar wording does not enable deferral"
expect_gh_calls 1 "similar wording closes the ticket as usual"
expect_has 'merge-ticket: closed #71' "similar wording reports the close" "$WORK/defer-similar.out"
expect_without 'platform_ci=deferred' "similar wording prints no deferred status" "$WORK/defer-similar.out"

# A body the merger cannot read defers with a reason: never close on a guess.
new_hitl_ticket 72
: > "$GH_LOG"
GH_FAIL_VIEW=102 run_merge "$WORK/defer-unreadable.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t72 --test 'fake-test' --close-ticket 72
expect_exit 0 "an unreadable spec body defers and exits 0"
expect_merged "$HITL_TIP" "an unreadable spec body still merges the ticket"
expect_gh_none "an unreadable spec body calls no gh issue close"
expect_has 'merge-ticket: platform_ci=deferred spec=102 ticket=72 reason=body-unreadable' \
  "an unreadable spec body prints the deferred reason" "$WORK/defer-unreadable.out"

# Not enabled and readable: the existing close behaviour is unchanged.
new_hitl_ticket 73
rm -f "$SPEC_BODIES/102.body"
: > "$GH_LOG"
GH_SPEC_BODY_DIR="$SPEC_BODIES" run_merge "$WORK/defer-not-enabled.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t73 --test 'fake-test' --close-ticket 73
expect_exit 0 "a readable, not-enabled spec closes as usual"
expect_gh_calls 1 "a readable, not-enabled spec makes one gh close call"
expect_has 'merge-ticket: closed #73' "a readable, not-enabled spec reports the close" "$WORK/defer-not-enabled.out"
expect_without 'platform_ci=deferred' "a readable, not-enabled spec prints no deferred status" "$WORK/defer-not-enabled.out"

# --- --close-only: the shared closing path after evidence (票 #263) ------------
# Once the platform CI evidence command is green the session closes the Ticket
# through --close-only: it merges and tests nothing, verifies the Ticket's merge
# is on the integration branch, then closes through the same comment/retry/guard
# path. Each case merges its Ticket without --close-ticket first so it is open.
new_hitl_ticket 74
: > "$TEST_LOG"
run_merge "$WORK/pre-74.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t74 --test 'fake-test'
expect_exit 0 "ticket 74 merges and stays open for --close-only"
cat > "$WORK/report-74.md" <<'EOF'
5. **未执行的放宽项**：无。

6. **待主人做的验收**：无。
EOF
: > "$GH_LOG"
: > "$TEST_LOG"
EVIDENCE74=$(git -C "$INTEGRATION" rev-parse HEAD)
run_merge "$WORK/close-only-ok.out" --close-only --worktree "$INTEGRATION" --integration spec-102 \
  --close-ticket 74 --evidence-sha "$EVIDENCE74" --report "$WORK/report-74.md"
expect_exit 0 "--close-only closes a merged ticket and exits 0"
expect_test_not_run "--close-only runs no tests"
expect_gh_calls 1 "--close-only makes one gh close call"
expect_gh_call 'issue close 74 --comment ' "--close-only closes the ticket with a comment"
expect_gh_call 'spec-102-t74' "--close-only comment names the ticket branch"
expect_gh_call '--reason completed' "--close-only closes as completed"
expect_has 'merge-ticket: closed #74' "--close-only reports the close" "$WORK/close-only-ok.out"

# Item 6 not 无: nothing closes, the ready-for-human note is printed on both
# streams, and the session still opens the follow-up Ticket.
new_hitl_ticket 75
run_merge "$WORK/pre-75.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t75 --test 'fake-test'
: > "$GH_LOG"
EVIDENCE75=$(git -C "$INTEGRATION" rev-parse HEAD)
run_merge "$WORK/close-only-hitl.out" --close-only --worktree "$INTEGRATION" --integration spec-102 \
  --close-ticket 75 --evidence-sha "$EVIDENCE75" --report "$WORK/report-53.md"
expect_exit 0 "--close-only with item 6 not 无 exits 0"
expect_gh_none "--close-only with item 6 not 无 closes nothing"
expect_has '开 ready-for-human 跟进票后由会话关原票' \
  "--close-only with item 6 not 无 prints the note on stderr" "$WORK/close-only-hitl.out.err"
expect_has '开 ready-for-human 跟进票后由会话关原票' \
  "--close-only with item 6 not 无 prints the note on stdout" "$WORK/close-only-hitl.out"
expect_without 'merge-ticket: closed #' \
  "--close-only with item 6 not 无 reports no close" "$WORK/close-only-hitl.out"

# A close that fails once is retried, the same as on the merge path.
new_hitl_ticket 76
run_merge "$WORK/pre-76.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t76 --test 'fake-test'
: > "$GH_LOG"
: > "$GH_LOG.sleep"
rm -f "$GH_LOG.failed-once-76"
EVIDENCE76=$(git -C "$INTEGRATION" rev-parse HEAD)
GH_FAIL_CLOSE_ONCE=76 run_merge "$WORK/close-only-retry.out" --close-only --worktree "$INTEGRATION" --integration spec-102 \
  --close-ticket 76 --evidence-sha "$EVIDENCE76" --report "$WORK/report-74.md"
expect_exit 0 "--close-only retries a failed close and exits 0"
expect_gh_calls 2 "--close-only retries a failed close once"
expect_has 'merge-ticket: closed #76 (on the second try)' \
  "--close-only reports the ticket closed on the retry" "$WORK/close-only-retry.out"

# --sidecar supplies the report the item 6 guard reads, as on the merge path.
new_hitl_ticket 77
run_merge "$WORK/pre-77.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t77 --test 'fake-test'
cat > "$WORK/dispatch-77.json" <<EOF
{
  "version": "1",
  "stage": "implement",
  "worker_done": {
    "outcome": "succeeded",
    "report_path": "$WORK/report-74.md",
    "message_id": "msg77",
    "received_at": "2026-12-08T00:00:00Z"
  }
}
EOF
: > "$GH_LOG"
EVIDENCE77=$(git -C "$INTEGRATION" rev-parse HEAD)
run_merge "$WORK/close-only-sidecar.out" --close-only --worktree "$INTEGRATION" --integration spec-102 \
  --close-ticket 77 --evidence-sha "$EVIDENCE77" --sidecar "$WORK/dispatch-77.json"
expect_exit 0 "--close-only --sidecar exits 0"
expect_gh_calls 1 "--close-only --sidecar closes the ticket through the sidecar's report"
expect_has 'merge-ticket: closed #77' "--close-only --sidecar reports the close" "$WORK/close-only-sidecar.out"

# --evidence-sha pins the evidence commit: the Ticket's merge must be inside it.
new_hitl_ticket 78
run_merge "$WORK/pre-78.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t78 --test 'fake-test'
EVIDENCE78=$(git -C "$INTEGRATION" rev-parse HEAD)
: > "$GH_LOG"
run_merge "$WORK/close-only-evidence.out" --close-only --worktree "$INTEGRATION" --integration spec-102 \
  --close-ticket 78 --evidence-sha "$EVIDENCE78" --report "$WORK/report-74.md"
expect_exit 0 "--close-only with --evidence-sha closes a ticket inside the evidence commit"
expect_gh_calls 1 "--close-only with --evidence-sha makes one gh close call"
expect_has 'merge-ticket: closed #78' "--close-only with --evidence-sha reports the close" "$WORK/close-only-evidence.out"

# A stale evidence commit (the branch moved before the Ticket merged) refuses:
# the merge is not inside it.
new_hitl_ticket 79
EVIDENCE79=$(git -C "$INTEGRATION" rev-parse HEAD)
run_merge "$WORK/pre-79.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t79 --test 'fake-test'
: > "$GH_LOG"
run_merge "$WORK/close-only-stale.out" --close-only --worktree "$INTEGRATION" --integration spec-102 \
  --close-ticket 79 --evidence-sha "$EVIDENCE79" --report "$WORK/report-74.md"
expect_exit 1 "--close-only refuses a stale evidence commit"
expect_has 'is not in the evidence commit' \
  "--close-only names the stale evidence commit" "$WORK/close-only-stale.out.err"
expect_gh_none "--close-only closes nothing on a stale evidence commit"

# A Ticket not on the integration branch: refuse the whole call, close nothing.
: > "$GH_LOG"
EVIDENCE999=$(git -C "$INTEGRATION" rev-parse HEAD)
run_merge "$WORK/close-only-unmerged.out" --close-only --worktree "$INTEGRATION" --integration spec-102 \
  --close-ticket 999 --evidence-sha "$EVIDENCE999" --report "$WORK/report-74.md"
expect_exit 1 "--close-only refuses a ticket not merged on the integration branch"
expect_has 'is not in the first-parent merge history of spec-102' \
  "--close-only names the ticket that is not merged" "$WORK/close-only-unmerged.out.err"
expect_gh_none "--close-only closes nothing when the ticket is not merged"

# Bad usage: --close-only needs a --close-ticket and a --evidence-sha, and it
# does not silently ignore the merge-path flags (the two directions are both
# usage errors; 票 #263 审查 Spec (a)5 / #264 审查 次要).
run_merge "$WORK/close-only-no-ticket.out" --close-only --worktree "$INTEGRATION" --integration spec-102
expect_exit 64 "--close-only without --close-ticket exits 64"
expect_has '--close-only requires --close-ticket' "--close-only without --close-ticket says so" "$WORK/close-only-no-ticket.out.err"

: > "$GH_LOG"
run_merge "$WORK/close-only-no-evidence.out" --close-only --worktree "$INTEGRATION" --integration spec-102 \
  --close-ticket 74
expect_exit 64 "--close-only without --evidence-sha exits 64"
expect_has '--close-only requires --evidence-sha' "--close-only without --evidence-sha says so" "$WORK/close-only-no-evidence.out.err"
expect_gh_none "--close-only without --evidence-sha closes nothing"

run_merge "$WORK/close-only-ticket-flag.out" --close-only --worktree "$INTEGRATION" --integration spec-102 \
  --close-ticket 74 --evidence-sha "$EVIDENCE74" --ticket spec-102-t74
expect_exit 64 "--close-only with --ticket exits 64"
expect_has '--ticket is not used with --close-only' "--close-only with --ticket says the flag is not used" "$WORK/close-only-ticket-flag.out.err"
expect_gh_none "--close-only with --ticket closes nothing"

# The "已合入" match is anchored on the ticket number's boundary: branch
# spec-102-t261 must not count as ticket 26 (票 #264 审查 Spec (c)5).
new_hitl_ticket 261
run_merge "$WORK/pre-261.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t261 --test 'fake-test'
expect_exit 0 "ticket 261 merges and stays open"
EVIDENCE261=$(git -C "$INTEGRATION" rev-parse HEAD)
: > "$GH_LOG"
run_merge "$WORK/close-only-prefix.out" --close-only --worktree "$INTEGRATION" --integration spec-102 \
  --close-ticket 26 --evidence-sha "$EVIDENCE261" --report "$WORK/report-74.md"
expect_exit 1 "--close-only does not treat spec-102-t261 as ticket 26"
expect_has 'is not in the first-parent merge history of spec-102' \
  "--close-only names ticket 26 as not merged beside its prefix 261" "$WORK/close-only-prefix.out.err"
expect_gh_none "--close-only closes nothing for the prefix-numbered ticket"

# A Ticket branch (spec-<n>-t<m>) is not an integration branch: branchIdentity
# classifies it as a ticket, so the helper yields nothing and --close-only
# refuses at its usage gate instead of reading the bare number n.
: > "$GH_LOG"
run_merge "$WORK/close-only-ticket-branch.out" --close-only --worktree "$WORK/spec-102-t74" \
  --integration spec-102-t74 --close-ticket 74 --evidence-sha "$EVIDENCE74"
expect_exit 64 "--close-only with --integration on a ticket branch exits 64"
expect_has '--close-only needs --integration to be spec-<n>: spec-102-t74' \
  "branchIdentity reads spec-102-t74 as no integration branch" "$WORK/close-only-ticket-branch.out.err"
expect_gh_none "--close-only on a ticket branch closes nothing"

# --- branch number through lib-state.js (票 #252 冲突复审收编) -----------------
# merge-ticket reads a branch's Spec number from lib-state.js's branchIdentity
# (票 #245; 规格 #241), not from a local sed copy. The helper keeps the old
# sed's exact-match behaviour: `spec-<n>` yields n, and nothing else yields
# anything. These cases pin both ends of that rule and the failure direction.

# spec-252 -> 252, end to end: an enabled Spec's deferred line carries the
# number the helper read, so a wrong parse would show up as a different spec=.
SPEC252=$WORK/spec-252-wt
git -C "$MAIN" worktree add --quiet -b spec-252 "$SPEC252" main
SPEC252=$(cd "$SPEC252" && pwd -P)
T252=$WORK/spec-252-t1
git -C "$MAIN" worktree add --quiet -b spec-252-t1 "$T252" spec-252
printf '%s\n' 'spec 252 ticket work' > "$T252/t252.txt"
git -C "$T252" add t252.txt
git -C "$T252" commit --quiet -m 'ticket 1 for spec 252'
cat > "$SPEC_BODIES/252.body" <<'EOF'
## Problem Statement
Some spec text.

平台 CI：Windows
EOF
: > "$GH_LOG"
GH_SPEC_BODY_DIR="$SPEC_BODIES" run_merge "$WORK/spec-252-defer.out" --worktree "$SPEC252" --integration spec-252 \
  --ticket spec-252-t1 --test 'fake-test' --close-ticket 501
expect_exit 0 "a spec-252 integration branch merges and defers its enabled close"
expect_gh_none "a spec-252 integration branch calls no close"
expect_has 'merge-ticket: platform_ci=deferred spec=252 ticket=501 reason=enabled' \
  "branchIdentity reads spec-252 as spec 252" "$WORK/spec-252-defer.out"

# main -> empty, at the same usage gate the sed fed. (The platform-CI deferral
# path's reason=no-spec-number for a non-spec branch is covered above with
# feature-x; this pins the exact `main` name the brief calls out.)
run_merge "$WORK/close-only-main.out" --close-only --worktree "$MAIN" --integration main \
  --close-ticket 74 --evidence-sha "$(git -C "$INTEGRATION" rev-parse HEAD)"
expect_exit 64 "--close-only with --integration main exits 64"
expect_has '--close-only needs --integration to be spec-<n>: main' \
  "branchIdentity reads main as no Spec number" "$WORK/close-only-main.out.err"
expect_gh_none "--close-only on main closes nothing"

# An unreadable module (node missing, or lib-state.js failed to load) yields
# nothing, the way keeper and run-phase leave their node reads empty: the merge
# still happens and the close defers with reason=no-spec-number instead of
# guessing. A failing `node` on PATH stands in for the missing module.
new_hitl_ticket 81
cat > "$SPEC_BODIES/102.body" <<'EOF'
## Problem Statement
Some spec text.

平台 CI：Windows
EOF
cat > "$BIN/node" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$BIN/node"
: > "$GH_LOG"
GH_SPEC_BODY_DIR="$SPEC_BODIES" run_merge "$WORK/defer-nonode.out" --worktree "$INTEGRATION" --integration spec-102 \
  --ticket spec-102-t81 --test 'fake-test' --close-ticket 81
expect_exit 0 "an unloadable lib-state still merges and exits 0"
expect_gh_none "an unloadable lib-state calls no close"
expect_has 'merge-ticket: platform_ci=deferred ticket=81 reason=no-spec-number' \
  "an unloadable lib-state defers with no-spec-number instead of closing" "$WORK/defer-nonode.out"
expect_has 'node exited 1 reading the Spec number through lib-state.js' \
  "an unloadable lib-state names node's failure on stderr" "$WORK/defer-nonode.out.err"

# The same failure on the --close-only path: the usage gate still exits 64 and
# closes nothing, and stderr carries node's real cause before the usage message,
# so an environment failure is not mistaken for a non-spec branch name.
: > "$GH_LOG"
EVIDENCE_NONODE=$(git -C "$INTEGRATION" rev-parse HEAD)
run_merge "$WORK/close-only-nonode.out" --close-only --worktree "$INTEGRATION" --integration spec-102 \
  --close-ticket 81 --evidence-sha "$EVIDENCE_NONODE"
expect_exit 64 "--close-only with an unloadable lib-state exits 64"
expect_gh_none "--close-only with an unloadable lib-state closes nothing"
expect_has 'node exited 1 reading the Spec number through lib-state.js' \
  "--close-only names node's failure on stderr" "$WORK/close-only-nonode.out.err"
rm -f "$BIN/node"

expect_clean "the deferral and --close-only cases leave a clean worktree"

printf '\n%d passed, %d failed\n' "$PASSED" "$FAILED"
printf 'MERGE_TICKET_COUNT=%d\n' "$PASSED"
[ "$FAILED" -eq 0 ] || printf 'MERGE_TICKET_FAILED=%d\n' "$FAILED"
[ "$FAILED" -eq 0 ]

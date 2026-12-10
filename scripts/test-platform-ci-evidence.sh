#!/usr/bin/env bash
# Tests for scripts/platform-ci-evidence.sh (票 #262, 规格 #252): temporary git
# repositories with a local bare origin and the shared fake gh
# (scripts/testing/fake-gh.sh, its PCE_GH_DIR protocol). Nothing touches the
# network. The fake records every call's argv, so the exact branch/SHA/event
# query, the bounded wait, the artifact download and the issue reads/writes are
# proven by what the command asked for, and the ticket comment is read back.
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT=$ROOT/scripts/platform-ci-evidence.sh
WORK=$(mktemp -d "${TMPDIR:-/tmp}/platform-ci-evidence-test.XXXXXX")
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
BIN=$WORK/bin
mkdir -p "$BIN"
cp "$ROOT/scripts/testing/fake-gh.sh" "$BIN/gh"
chmod +x "$BIN/gh"
PASSED=0
FAILED=0
RUN_EXIT=
LAST_OUT=
LAST_ERR=
ORIGIN=
CLONE=
BRANCH=
SHA=
PCE=

ok() { PASSED=$((PASSED + 1)); printf 'PASS %s\n' "$1"; }
bad() { FAILED=$((FAILED + 1)); printf 'FAIL %s: %s\n' "$1" "$2"; }

expect_exit() { # <expected> <name>
  if [ "$RUN_EXIT" -eq "$1" ]; then ok "$2"; else bad "$2" "exit=$RUN_EXIT, expected=$1; stderr=$(tail -n 4 "$LAST_ERR" 2>/dev/null)"; fi
}
expect_has() { # <text> <name> <file>
  if grep -Fq -- "$1" "$3" 2>/dev/null; then ok "$2"; else bad "$2" "missing [$1]; $(tail -n 5 "$3" 2>/dev/null)"; fi
}
expect_without() { # <text> <name> <file>
  if grep -Fq -- "$1" "$3" 2>/dev/null; then bad "$2" "unexpected [$1]"; else ok "$2"; fi
}
expect_status() { # <status> <name>
  expect_has "status=$1" "$2" "$LAST_OUT"
}
expect_calls() { # <text> <name>
  expect_has "$1" "$2" "$PCE/calls.log"
}
expect_no_calls() { # <name>
  if [ -s "$PCE/calls.log" ]; then bad "$1" "gh was called: $(cat "$PCE/calls.log")"; else ok "$1"; fi
}
expect_remote_branch() { # <name>
  local got
  got=$(git -C "$ORIGIN" rev-parse --verify "refs/heads/$BRANCH" 2>/dev/null)
  if [ "$got" = "$SHA" ]; then ok "$1"; else bad "$1" "remote $BRANCH=${got:-absent}, expected $SHA"; fi
}
expect_remote_absent() { # <name>
  if git -C "$ORIGIN" rev-parse --verify "refs/heads/$BRANCH" >/dev/null 2>&1; then
    bad "$1" "remote $BRANCH exists: $(git -C "$ORIGIN" rev-parse "refs/heads/$BRANCH")"
  else ok "$1"; fi
}
expect_no_comment() { # <name> [ticket]
  local f=$PCE/comment-${2:-262}.md
  if [ -e "$f" ]; then bad "$1" "comment written: $(head -n 2 "$f")"; else ok "$1"; fi
}

# make_fixture <name> — a local bare origin with main, plus a work clone on
# branch spec-252 with one commit past main. Sets ORIGIN, CLONE, BRANCH, SHA.
make_fixture() {
  local name=$1
  ORIGIN=$WORK/repos/$name/origin.git
  CLONE=$WORK/repos/$name/work
  mkdir -p "$ORIGIN"
  git init -q --bare -b main "$ORIGIN"
  git clone -q "$ORIGIN" "$CLONE" 2>/dev/null
  git -C "$CLONE" config user.name test
  git -C "$CLONE" config user.email test@example.com
  printf 'seed\n' > "$CLONE/README.md"
  ( cd "$CLONE" && git add -A && git commit -q -m seed && git push -q origin main )
  ( cd "$CLONE" && git checkout -q -b spec-252 && printf 'work\n' > work.txt && git add -A && git commit -q -m 'integration work' )
  BRANCH=spec-252
  SHA=$(git -C "$CLONE" rev-parse HEAD)
}
push_branch() { git -C "$CLONE" push -q origin "$BRANCH"; }

new_pce() { # <name>
  PCE=$WORK/pce/$1
  mkdir -p "$PCE"
  : > "$PCE/calls.log"
}
run_ev() { # <out> <err> [args...] — EVID_TIMEOUT/EVID_POLL override the wait
  local out=$1 err=$2
  shift 2
  LAST_OUT=$out
  LAST_ERR=$err
  PCE_GH_DIR="$PCE" PCE_GH_CALL_LOG="$PCE/calls.log" \
    ISS_PLATFORM_CI_TIMEOUT_SECONDS="${EVID_TIMEOUT:-3}" \
    ISS_PLATFORM_CI_POLL_SECONDS="${EVID_POLL:-1}" \
    PATH="$BIN:$PATH" \
    bash "$SCRIPT" --repo "$CLONE" "$@" > "$out" 2> "$err"
  RUN_EXIT=$?
}

# --- fixtures for the fake gh's PCE protocol --------------------------------
write_spec_enabled() { printf '地图 #209\n\n平台 CI：Windows\n' > "$PCE/issue-252.body"; }
write_spec_disabled() { printf '地图 #209\n平台 CI:Windows\n平台CI：Windows\n' > "$PCE/issue-252.body"; }
write_ticket_body() { printf '%s\n' "$1" > "$PCE/issue-262.body"; }
write_exact_run() { # id status url sha branch
  printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" > "$PCE/exact-run"
}
write_jobs() { # windows_conclusion [linux_conclusion] [macos_conclusion]
  # The fourth column is the job's databaseId, the evidence comment's job link.
  printf 'self-tests (ubuntu-latest)\tcompleted\t%s\t9101\n' "${2:-success}" > "$PCE/jobs"
  printf 'self-tests (macos-latest)\tcompleted\t%s\t9102\n' "${3:-success}" >> "$PCE/jobs"
  printf 'self-tests (windows-latest)\tcompleted\t%s\t9103\n' "${1:-failure}" >> "$PCE/jobs"
}
view_generic() { # status conclusion sha
  printf '%s\n' "$1" > "$PCE/run-status"
  printf '%s\n' "$2" > "$PCE/run-conclusion"
  printf '%s\n' "$3" > "$PCE/head-sha"
}
write_baseline_line() { # id sha branch status conclusion url
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" "$6" >> "$PCE/baseline-list"
}
write_baseline_view() { # id sha windows_conclusion
  local d=$PCE/view-$1
  mkdir -p "$d"
  printf 'completed\n' > "$d/run-status"
  printf 'failure\n' > "$d/run-conclusion"
  printf '%s\n' "$2" > "$d/head-sha"
  printf 'self-tests (ubuntu-latest)\tcompleted\tsuccess\t9201\n' > "$d/jobs"
  printf 'self-tests (macos-latest)\tcompleted\tsuccess\t9202\n' >> "$d/jobs"
  printf 'self-tests (windows-latest)\tcompleted\t%s\t9203\n' "$3" >> "$d/jobs"
}
artifact_dir() { printf '%s/artifact-%s' "$PCE" "$1"; }
begin_artifact() { # id
  local d
  d=$(artifact_dir "$1")
  mkdir -p "$d/logs"
  printf '{"type":"run","status":"completed","incomplete":false,"total":1,"passed":1,"failed":0,"skipped":0}\n' > "$d/run.json"
  : > "$d/results.jsonl"
}
add_suite() { # id index result command signature [skip_reason]
  local d idx res cmd sig skip
  d=$(artifact_dir "$1"); idx=$2; res=$3; cmd=$4; sig=${5:-}; skip=${6:-}
  case "$res" in
    FAIL)
      printf '{"type":"suite","index":%s,"command":"%s","result":"FAIL","exit_code":1,"log":"/tmp/x/%s.log","skip_reason":"","skips":[],"failure_signature":"%s","failure_signatures":["%s"],"attempts":[],"evidence_logs":["logs/%s.log"],"finished_at":"2026-12-08T00:00:00Z"}\n' \
        "$idx" "$cmd" "$idx" "$sig" "$sig" "$idx" >> "$d/results.jsonl"
      printf 'FAIL %s\n' "$sig" > "$d/logs/$idx.log"
      ;;
    SKIP)
      printf '{"type":"suite","index":%s,"command":"%s","result":"SKIP","exit_code":null,"log":null,"skip_reason":"%s","skips":["SKIP %s"],"failure_signature":null,"failure_signatures":[],"attempts":[],"evidence_logs":[],"finished_at":"2026-12-08T00:00:00Z"}\n' \
        "$idx" "$cmd" "$skip" "$skip" >> "$d/results.jsonl"
      ;;
    *)
      printf '{"type":"suite","index":%s,"command":"%s","result":"PASS","exit_code":0,"log":"/tmp/x/%s.log","skip_reason":"","skips":[],"failure_signature":null,"failure_signatures":[],"attempts":[],"evidence_logs":[],"finished_at":"2026-12-08T00:00:00Z"}\n' \
        "$idx" "$cmd" "$idx" >> "$d/results.jsonl"
      ;;
  esac
}
# A FAIL suite with no recognisable failure line: the scalar carries the
# synthetic identity, the list is empty — the shape real Windows indexes give
# for e.g. `selftest-codex.sh --only V1` (票 #264 审查 Spec (c)1).
add_synthetic_fail_suite() { # id index command signature
  local d idx cmd sig
  d=$(artifact_dir "$1"); idx=$2; cmd=$3; sig=$4
  printf '{"type":"suite","index":%s,"command":"%s","result":"FAIL","exit_code":1,"log":"/tmp/x/%s.log","skip_reason":"","skips":[],"failure_signature":"%s","failure_signatures":[],"attempts":[],"evidence_logs":["logs/%s.log"],"finished_at":"2026-12-08T00:00:00Z"}\n' \
    "$idx" "$cmd" "$idx" "$sig" "$idx" >> "$d/results.jsonl"
  printf 'FAILED: suite had no parseable FAIL line\n' > "$d/logs/$idx.log"
}
# Make exactly one baseline candidate's `gh run view` fail (a gh error, not
# "this candidate does not qualify").
fail_baseline_view() { # id
  mkdir -p "$PCE/view-$1"
  : > "$PCE/view-$1/fail"
}

# A complete, green-shaped fixture: registered feature absent from the current
# index, current failures already in the baseline, Ubuntu/macOS green, Windows
# red from another known family. Returns the ids through GREEN_RUN/BASELINE.
GREEN_RUN=5001
BASE_RUN=4001
BASE_SHA=baseline0000
GREEN_URL=https://ci.example/runs/5001
BASE_URL=https://ci.example/runs/4001
setup_green() { # <pce-name>
  new_pce "$1"
  write_spec_enabled
  write_ticket_body '平台 CI 失败特征：bash scripts/known.sh:FAIL old'
  write_exact_run "$GREEN_RUN" completed "$GREEN_URL" "$SHA" "$BRANCH"
  view_generic completed success "$SHA"
  write_jobs failure
  begin_artifact "$GREEN_RUN"
  add_suite "$GREEN_RUN" 1 FAIL 'bash scripts/other.sh' 'bash scripts/other.sh:FAIL existing'
  add_suite "$GREEN_RUN" 2 PASS 'bash scripts/pass.sh'
  add_suite "$GREEN_RUN" 3 SKIP 'bash scripts/skip.sh' '' 'no windows-skip'
  write_baseline_line "$BASE_RUN" "$BASE_SHA" main completed failure "$BASE_URL"
  write_baseline_view "$BASE_RUN" "$BASE_SHA" failure
  begin_artifact "$BASE_RUN"
  add_suite "$BASE_RUN" 1 FAIL 'bash scripts/other.sh' 'bash scripts/other.sh:FAIL existing'
}

# ================================================================ usage errors
make_fixture usage
new_pce usage
write_spec_enabled
write_ticket_body '平台 CI 失败特征：x:y'
run_ev "$WORK/u0.out" "$WORK/u0.err"
expect_exit 64 'no arguments exits 64'
run_ev "$WORK/u1.out" "$WORK/u1.err" --branch spec-252
expect_exit 64 'a missing --ticket exits 64'
run_ev "$WORK/u2.out" "$WORK/u2.err" --branch spec-252 --ticket abc
expect_exit 64 'a non-numeric --ticket exits 64'
run_ev "$WORK/u3.out" "$WORK/u3.err" --branch spec-252 --ticket 0
expect_exit 64 'a --ticket of zero exits 64'
run_ev "$WORK/u4.out" "$WORK/u4.err" --branch spec-252 --ticket 262 --bogus
expect_exit 64 'an unknown option exits 64'
run_ev "$WORK/u5.out" "$WORK/u5.err" --branch spec-252 --ticket 262 --baseline 4001
expect_exit 64 '--baseline without --smoke exits 64'
run_ev "$WORK/u6.out" "$WORK/u6.err" --branch spec-252 --ticket 262 --repo "$WORK/not-a-repo"
expect_exit 64 'a --repo that is not a repository exits 64'
run_ev "$WORK/u7.out" "$WORK/u7.err" --help
expect_exit 0 '--help exits zero'
expect_has 'Usage: platform-ci-evidence.sh' '--help prints usage' "$WORK/u7.out"
expect_no_calls 'usage errors call gh'

# ============================================================== refusals (2)
make_fixture refusals
new_pce refusals
write_spec_enabled
write_ticket_body '平台 CI 失败特征：x:y'
run_ev "$WORK/r1.out" "$WORK/r1.err" --branch main --ticket 262
expect_exit 2 'a main branch is refused with exit 2'
expect_has 'main' 'the main refusal names main' "$WORK/r1.out"
expect_no_calls 'the main refusal calls no gh'
printf 'dirty\n' >> "$CLONE/README.md"
run_ev "$WORK/r2.out" "$WORK/r2.err" --branch spec-252 --ticket 262
expect_exit 2 'a dirty worktree is refused with exit 2'
expect_has '工作区不干净' 'the dirty refusal names the worktree' "$WORK/r2.out"
expect_without 'category=' 'the session-fixed dirty refusal carries no category' "$WORK/r2.out"
expect_no_calls 'the dirty refusal calls no gh'
expect_remote_absent 'the dirty refusal pushes nothing'
git -C "$CLONE" checkout -q -- README.md

# ===================================================== pre-push self-checks
make_fixture selfcheck
new_pce selfcheck
write_spec_disabled
write_ticket_body '平台 CI 失败特征：x:y'
run_ev "$WORK/s1.out" "$WORK/s1.err" --branch spec-252 --ticket 262
expect_exit 2 'a spec without the exact enable line exits 2'
expect_has '规格未启用' 'the disabled spec is named' "$WORK/s1.out"
expect_without 'category=' 'the manual-close 规格未启用 path carries no category' "$WORK/s1.out"
expect_remote_absent 'a disabled spec pushes nothing'
expect_without 'run list' 'a disabled spec queries no run' "$PCE/calls.log"

new_pce selfcheck2
write_spec_enabled
write_ticket_body '只有正文，没有失败特征行'
run_ev "$WORK/s2.out" "$WORK/s2.err" --branch spec-252 --ticket 262
expect_exit 2 'a ticket with no failure feature exits 2'
expect_has '未登记本族失败特征' 'the missing feature registration is named' "$WORK/s2.out"
expect_remote_absent 'a ticket with no features pushes nothing'

new_pce selfcheck2b
write_spec_enabled
write_ticket_body '平台 CI 失败特征：   '
run_ev "$WORK/s2b.out" "$WORK/s2b.err" --branch spec-252 --ticket 262
expect_exit 2 'a whitespace-only registered value exits 2'
expect_has '未登记本族失败特征' 'a whitespace-only registered value registers nothing' "$WORK/s2b.out"
expect_remote_absent 'a whitespace-only registration pushes nothing'

new_pce selfcheck3
write_spec_enabled
write_ticket_body '没有失败特征行'
run_ev "$WORK/s3.out" "$WORK/s3.err" --branch spec-252 --ticket 262 --smoke
# --smoke alone still needs a run; with no exact run it is unavailable, but it
# must get past the feature gate and try to push.
expect_has 'status=' 'smoke mode gets past the zero-registration gate' "$WORK/s3.out"

new_pce selfcheck4
write_spec_enabled
write_ticket_body '平台 CI 失败特征：x:y'
PCE_GH_ISSUE_VIEW_FAIL=1 run_ev "$WORK/s4.out" "$WORK/s4.err" --branch spec-252 --ticket 262
expect_exit 2 'an unreadable spec body exits 2'
expect_has '不可读' 'the unreadable spec is named' "$WORK/s4.out"
expect_has 'category=transient' 'the unreadable spec is a gh failure, transient' "$WORK/s4.out"

# ================================================================ push rules
make_fixture pushok
new_pce pushok
setup_green pushok
run_ev "$WORK/p1.out" "$WORK/p1.err" --branch spec-252 --ticket 262
expect_exit 0 'a fast-forward push and green run exits 0'
expect_remote_branch 'a fast-forward push creates the remote integration branch'

make_fixture pushrej
new_pce pushrej
setup_green pushrej
printf '#!/bin/sh\nexit 1\n' > "$ORIGIN/hooks/pre-receive"
chmod +x "$ORIGIN/hooks/pre-receive"
run_ev "$WORK/p2.out" "$WORK/p2.err" --branch spec-252 --ticket 262
expect_exit 2 'a rejected push exits 2'
expect_has '推送' 'the rejected push is named' "$WORK/p2.out"
expect_remote_absent 'a rejected push leaves the remote branch absent'

make_fixture pushff
new_pce pushff
setup_green pushff
push_branch
# Another writer advances the same remote branch past our tip.
OTHER=$WORK/repos/pushff/other
git clone -q "$ORIGIN" "$OTHER" 2>/dev/null
git -C "$OTHER" config user.name other
git -C "$OTHER" config user.email other@example.com
( cd "$OTHER" && git checkout -q spec-252 && printf 'theirs\n' > theirs.txt && git add -A && git commit -q -m theirs && git push -q origin spec-252 )
REMOTE_TIP=$(git -C "$ORIGIN" rev-parse refs/heads/spec-252)
run_ev "$WORK/p3.out" "$WORK/p3.err" --branch spec-252 --ticket 262
expect_exit 2 'a non-fast-forward push exits 2 instead of forcing'
expect_has '推送' 'the non-fast-forward refusal is named' "$WORK/p3.out"
if [ "$(git -C "$ORIGIN" rev-parse refs/heads/spec-252)" = "$REMOTE_TIP" ]; then
  ok 'the non-fast-forward refusal leaves the remote tip untouched (no force)'
else
  bad 'the non-fast-forward refusal leaves the remote tip untouched (no force)' 'remote tip moved'
fi

# ================================================================ waiting
make_fixture waiting
new_pce waiting
setup_green waiting
# Run reports in_progress on the first view, completed on the second.
printf 'in_progress\n' > "$PCE/run-status-1"
printf 'completed\n' > "$PCE/run-status-2"
EVID_TIMEOUT=6 run_ev "$WORK/w1.out" "$WORK/w1.err" --branch spec-252 --ticket 262
expect_exit 0 'a run that turns green within the wait exits 0'
expect_status green 'the run that completes is judged green'

new_pce waiting2
write_spec_enabled
write_ticket_body '平台 CI 失败特征：x:y'
write_exact_run "$GREEN_RUN" in_progress "$GREEN_URL" "$SHA" "$BRANCH"
view_generic in_progress '' "$SHA"
write_jobs failure
EVID_TIMEOUT=1 run_ev "$WORK/w2.out" "$WORK/w2.err" --branch spec-252 --ticket 262
expect_exit 2 'a run still in progress at the deadline exits 2'
expect_status waiting 'the in-progress run is reported waiting'
expect_without 'category=' 'a waiting run carries no parking category (it is re-hung, not parked)' "$WORK/w2.out"

new_pce waiting3
write_spec_enabled
write_ticket_body '平台 CI 失败特征：x:y'
EVID_TIMEOUT=1 run_ev "$WORK/w3.out" "$WORK/w3.err" --branch spec-252 --ticket 262
expect_exit 2 'a run never found within the window exits 2'
expect_has '找不到精确 run' 'the missing run is named' "$WORK/w3.out"
expect_has 'category=error' 'a window that ends without the exact run is an error' "$WORK/w3.out"

# The exact-run answer is checked again on its head SHA: a run the query
# returns but that was made from another commit is never taken as this
# branch's evidence (票 #264 审查 Spec (c)9).
new_pce w3sha
write_spec_enabled
write_ticket_body '平台 CI 失败特征：x:y'
write_exact_run "$GREEN_RUN" completed "$GREEN_URL" 1111111111111111111111111111111111111111 "$BRANCH"
EVID_TIMEOUT=1 run_ev "$WORK/w3sha.out" "$WORK/w3sha.err" --branch spec-252 --ticket 262
expect_exit 2 'a run from another commit exits 2'
expect_status unavailable 'a run from another commit is unavailable'
expect_has '找不到精确 run' 'the head-SHA mismatch is named as no exact run' "$WORK/w3sha.out"
expect_has 'category=error' 'the head-SHA mismatch parks with error' "$WORK/w3sha.out"
expect_no_comment 'a head-SHA mismatch writes no evidence comment'

# Same re-check on the head branch: a run of another branch is refused too.
new_pce w3branch
write_spec_enabled
write_ticket_body '平台 CI 失败特征：x:y'
write_exact_run "$GREEN_RUN" completed "$GREEN_URL" "$SHA" other-branch
EVID_TIMEOUT=1 run_ev "$WORK/w3branch.out" "$WORK/w3branch.err" --branch spec-252 --ticket 262
expect_exit 2 'a run from another branch exits 2'
expect_status unavailable 'a run from another branch is unavailable'
expect_has '找不到精确 run' 'the head-branch mismatch is named as no exact run' "$WORK/w3branch.out"
expect_has 'category=error' 'the head-branch mismatch parks with error' "$WORK/w3branch.out"
expect_no_comment 'a head-branch mismatch writes no evidence comment'

# An unknown run status (action_required needs a human to approve the run) is
# not re-hung forever: at the window's end it parks with error, not waiting.
new_pce waiting4
write_spec_enabled
write_ticket_body '平台 CI 失败特征：x:y'
write_exact_run "$GREEN_RUN" action_required "$GREEN_URL" "$SHA" "$BRANCH"
view_generic action_required '' "$SHA"
write_jobs failure
EVID_TIMEOUT=1 run_ev "$WORK/w4.out" "$WORK/w4.err" --branch spec-252 --ticket 262
expect_exit 2 'an unknown run status at the deadline exits 2'
expect_status unavailable 'an unknown run status is unavailable, not waiting'
expect_has 'category=error' 'an unknown run status parks with error, not an endless waiting' "$WORK/w4.out"
expect_without 'status=waiting' 'an unknown run status is never reported waiting' "$WORK/w4.out"

# ================================================================ gh errors
make_fixture gherr
new_pce gherr
setup_green gherr
: > "$PCE/calls.log"
PCE_GH_RUN_LIST_FAIL=1 run_ev "$WORK/g1.out" "$WORK/g1.err" --branch spec-252 --ticket 262
expect_exit 2 'a gh run list error exits 2'
expect_has 'gh 调用失败' 'the gh run list error is named' "$WORK/g1.out"
expect_has 'category=transient' 'a gh run list error is transient' "$WORK/g1.out"

new_pce gherr2
setup_green gherr2
: > "$PCE/calls.log"
PCE_GH_RUN_VIEW_FAIL=1 run_ev "$WORK/g2.out" "$WORK/g2.err" --branch spec-252 --ticket 262
expect_exit 2 'a gh run view error exits 2'
expect_has 'gh 调用失败' 'the gh run view error is named' "$WORK/g2.out"
expect_has 'category=transient' 'a gh run view error is transient' "$WORK/g2.out"

# ================================================================ judgement
# Green: registered feature absent, no new failure, Ubuntu/macOS success, and a
# red Windows job from another known family still green.
make_fixture green
new_pce green
setup_green green
run_ev "$WORK/j1.out" "$WORK/j1.err" --branch spec-252 --ticket 262
expect_exit 0 'a Windows red from another known family is green'
expect_status green 'the green run says so'
expect_has 'comment' 'the evidence is commented on the ticket' "$WORK/j1.out"
expect_has 'spec-252' 'the comment names the integration branch' "$PCE/comment-262.md"
expect_has "$SHA" 'the comment names the commit' "$PCE/comment-262.md"
expect_has "$GREEN_URL" 'the comment names the run URL' "$PCE/comment-262.md"
expect_has "$GREEN_URL/job/9103" 'the comment links the Windows job' "$PCE/comment-262.md"
expect_has "$GREEN_URL/job/9101" 'the comment links the Ubuntu job' "$PCE/comment-262.md"
expect_has "$GREEN_URL/job/9102" 'the comment links the macOS job' "$PCE/comment-262.md"
expect_has 'test-evidence-windows-latest' 'the comment names the artifact' "$PCE/comment-262.md"
expect_has "$BASE_RUN" 'the comment names the baseline run' "$PCE/comment-262.md"
expect_has '基线外新增 SKIP' 'the comment carries the new-SKIP section' "$PCE/comment-262.md"
expect_has '失败特征命中' 'the comment carries the feature-hit section' "$PCE/comment-262.md"
expect_has '三态结论' 'the comment carries the verdict' "$PCE/comment-262.md"
expect_has '证据时间' 'the comment carries the evidence time' "$PCE/comment-262.md"
expect_has 'no windows-skip' 'the comment carries the SKIP reason' "$PCE/comment-262.md"
# The exact query parameters and the artifact download are pinned by argv.
expect_calls "run list --workflow test.yml --branch spec-252 --commit $SHA --event push" 'the exact run query pins branch, commit and event'
expect_calls '--limit 1' 'the exact run query takes the latest one'
expect_calls "run view $GREEN_RUN" 'the run is viewed by its exact id'
expect_calls "actions/runs/$GREEN_RUN/artifacts" 'the run artifact list is checked before the download'
expect_calls "actions/runs/$BASE_RUN/artifacts" 'the baseline artifact list is checked before the download'
expect_calls "run download $GREEN_RUN -n test-evidence-windows-latest" 'the Windows artifact is downloaded by name'
expect_calls 'run list --workflow test.yml --branch main --event push' 'the baseline is queried on the default branch'
expect_calls 'issue view 252' 'the spec body is read'
expect_calls 'issue view 262' 'the ticket body is read'
expect_calls 'issue comment 262' 'the evidence is written to the ticket'
expect_has 'evidence_comments=1' 'the verdict line carries the evidence-comment count' "$WORK/j1.out"

# A resumed Run on the same run posts no second comment and keeps the count at
# one: the evidence comment count is the fix-round source, so a duplicate would
# burn a round (票 #264 取舍 3A).
cp "$PCE/comment-262.md" "$PCE/issue-262.comments"
: > "$PCE/calls.log"
run_ev "$WORK/j1b.out" "$WORK/j1b.err" --branch spec-252 --ticket 262
expect_exit 0 'a resumed run on the same run still exits 0'
expect_status green 'the resumed same-run run is still green'
expect_without 'issue comment 262' 'a resumed run on the same run posts no second comment' "$PCE/calls.log"
expect_has 'evidence_comments=1' 'the resumed same-run line keeps the count at one' "$WORK/j1b.out"

# A genuinely new run (a fix pushed a new commit) does post, and the count rises
# to two — one fix round used (轮数 = evidence_comments − 1).
NEW_RUN=5002
cp -R "$(artifact_dir "$GREEN_RUN")" "$(artifact_dir "$NEW_RUN")"
write_exact_run "$NEW_RUN" completed "$GREEN_URL" "$SHA" "$BRANCH"
: > "$PCE/calls.log"
run_ev "$WORK/j1c.out" "$WORK/j1c.err" --branch spec-252 --ticket 262
expect_exit 0 'a new run still exits 0'
expect_calls 'issue comment 262' 'a new run posts its evidence comment'
expect_has 'evidence_comments=2' 'the new-run line counts the second evidence comment' "$WORK/j1c.out"

# Red by a still-hit registered feature.
make_fixture redfeature
new_pce redfeature
write_spec_enabled
write_ticket_body '平台 CI 失败特征：bash scripts/other.sh:FAIL existing'
write_exact_run "$GREEN_RUN" completed "$GREEN_URL" "$SHA" "$BRANCH"
view_generic completed success "$SHA"
write_jobs failure
begin_artifact "$GREEN_RUN"
add_suite "$GREEN_RUN" 1 FAIL 'bash scripts/other.sh' 'bash scripts/other.sh:FAIL existing'
write_baseline_line "$BASE_RUN" "$BASE_SHA" main completed failure "$BASE_URL"
write_baseline_view "$BASE_RUN" "$BASE_SHA" failure
begin_artifact "$BASE_RUN"
add_suite "$BASE_RUN" 1 FAIL 'bash scripts/other.sh' 'bash scripts/other.sh:FAIL existing'
run_ev "$WORK/j2.out" "$WORK/j2.err" --branch spec-252 --ticket 262
expect_exit 1 'a still-hit registered feature exits 1'
expect_status red 'the registered-feature red says so'
expect_has 'red_reason' 'the red names a reason' "$WORK/j2.out"
expect_has 'bash scripts/other.sh:FAIL existing' 'the red names the hit feature' "$WORK/j2.out"

# Red by a new failure the baseline did not have.
make_fixture rednew
new_pce rednew
write_spec_enabled
write_ticket_body '平台 CI 失败特征：bash scripts/known.sh:FAIL old'
write_exact_run "$GREEN_RUN" completed "$GREEN_URL" "$SHA" "$BRANCH"
view_generic completed success "$SHA"
write_jobs failure
begin_artifact "$GREEN_RUN"
add_suite "$GREEN_RUN" 1 FAIL 'bash scripts/new.sh' 'bash scripts/new.sh:FAIL regression'
write_baseline_line "$BASE_RUN" "$BASE_SHA" main completed failure "$BASE_URL"
write_baseline_view "$BASE_RUN" "$BASE_SHA" failure
begin_artifact "$BASE_RUN"
add_suite "$BASE_RUN" 1 FAIL 'bash scripts/other.sh' 'bash scripts/other.sh:FAIL existing'
run_ev "$WORK/j3.out" "$WORK/j3.err" --branch spec-252 --ticket 262
expect_exit 1 'a failure new to the baseline exits 1'
expect_status red 'the new-failure red says so'
expect_has 'bash scripts/new.sh:FAIL regression' 'the red names the new failure' "$WORK/j3.out"

# 拍板 A（规格 #253）：基线 run 冻结的签名带着旧的 `ls -l` 日期和时间戳目录名，当前
# run 同一断言带着不同的日期/目录名。两侧都按当前 normalize 规则重采后就不再判为
# 基线外新增，票面保持绿。
make_fixture rednormalize
new_pce rednormalize
write_spec_enabled
write_ticket_body '平台 CI 失败特征：bash scripts/known.sh:FAIL old'
write_exact_run "$GREEN_RUN" completed "$GREEN_URL" "$SHA" "$BRANCH"
view_generic completed success "$SHA"
write_jobs failure
begin_artifact "$GREEN_RUN"
add_suite "$GREEN_RUN" 1 FAIL 'bash scripts/flaky.sh' 'bash scripts/flaky.sh:FAIL saw Dec 9 04:51'
add_suite "$GREEN_RUN" 2 FAIL 'bash scripts/scratch.sh' 'bash scripts/scratch.sh:FAIL under install-20261209-045239/x'
write_baseline_line "$BASE_RUN" "$BASE_SHA" main completed failure "$BASE_URL"
write_baseline_view "$BASE_RUN" "$BASE_SHA" failure
begin_artifact "$BASE_RUN"
add_suite "$BASE_RUN" 1 FAIL 'bash scripts/flaky.sh' 'bash scripts/flaky.sh:FAIL saw Dec  8 20:58'
add_suite "$BASE_RUN" 2 FAIL 'bash scripts/scratch.sh' 'bash scripts/scratch.sh:FAIL under install-20261208-235959/x'
run_ev "$WORK/j3b.out" "$WORK/j3b.err" --branch spec-252 --ticket 262
expect_exit 0 'a baseline frozen with an older date/dirname rule is not new after re-normalization'
expect_status green 'the re-normalized baseline keeps the ticket green'
expect_has '基线外新增失败断言：无' 'the comment lists no new failure after re-normalization' "$PCE/comment-262.md"
expect_without '基线外新增失败：' 'no new-failure red reason survives re-normalization' "$WORK/j3b.out"

# 审查 S1（规格 #253 拍板 A）：票面的登记行按 SKILL.md 从基线 `failure_signatures`
# 原样抄，若它抄的是旧规则字面（带原始 `Dec  8 20:58`），当前 run 同一条断言已是新
# 形态（`<TS>`），字面比对永不命中——从假红变假绿。比对前把登记行也按当前规则重归
# 一，二者才对得上：命中该登记特征、退出 1、列出「登记失败特征仍命中」；评论与
# red_reason 仍报票面原文（不报归一后的形态）。
make_fixture redfeatnorm
new_pce redfeatnorm
write_spec_enabled
write_ticket_body '平台 CI 失败特征：bash scripts/lsdate.sh:FAIL ls -l: -rw-r--r-- 1 runneradmin 197121 378 Dec  8 20:58 <TMP>/f'
write_exact_run "$GREEN_RUN" completed "$GREEN_URL" "$SHA" "$BRANCH"
view_generic completed success "$SHA"
write_jobs failure
begin_artifact "$GREEN_RUN"
add_suite "$GREEN_RUN" 1 FAIL 'bash scripts/lsdate.sh' 'bash scripts/lsdate.sh:FAIL ls -l: -rw-r--r-- 1 runneradmin 197121 378 <TS> <TMP>/f'
write_baseline_line "$BASE_RUN" "$BASE_SHA" main completed failure "$BASE_URL"
write_baseline_view "$BASE_RUN" "$BASE_SHA" failure
begin_artifact "$BASE_RUN"
add_suite "$BASE_RUN" 1 FAIL 'bash scripts/lsdate.sh' 'bash scripts/lsdate.sh:FAIL ls -l: -rw-r--r-- 1 runneradmin 197121 378 Dec  8 20:58 <TMP>/f'
run_ev "$WORK/j3c.out" "$WORK/j3c.err" --branch spec-252 --ticket 262
expect_exit 1 'a registered feature with an old date literal still hits after re-normalization'
expect_status red 'the re-normalized registered feature makes the ticket red'
expect_has '登记失败特征仍命中' 'the red names the still-hit registered feature' "$WORK/j3c.out"
expect_has 'Dec  8 20:58' 'the red reports the ticket line verbatim, not the normalized form' "$WORK/j3c.out"
expect_without '<TS>' 'the red does not leak the re-normalized ticket line' "$WORK/j3c.out"
expect_has 'Dec  8 20:58' 'the evidence comment reports the ticket line verbatim' "$PCE/comment-262.md"
expect_without '基线外新增失败：' 'the re-normalized registered feature is not also a new failure' "$WORK/j3c.out"

# Red by a failing Ubuntu job.
make_fixture redlinux
new_pce redlinux
setup_green redlinux
printf 'self-tests (ubuntu-latest)\tcompleted\tfailure\t9101\n' > "$PCE/jobs"
printf 'self-tests (macos-latest)\tcompleted\tsuccess\t9102\n' >> "$PCE/jobs"
printf 'self-tests (windows-latest)\tcompleted\tfailure\t9103\n' >> "$PCE/jobs"
run_ev "$WORK/j4.out" "$WORK/j4.err" --branch spec-252 --ticket 262
expect_exit 1 'a failing Ubuntu job exits 1'
expect_has 'ubuntu-latest' 'the Ubuntu red names the job' "$WORK/j4.out"

# Red by a cancelled macOS job.
make_fixture redmacos
new_pce redmacos
setup_green redmacos
printf 'self-tests (ubuntu-latest)\tcompleted\tsuccess\t9101\n' > "$PCE/jobs"
printf 'self-tests (macos-latest)\tcompleted\tcancelled\t9102\n' >> "$PCE/jobs"
printf 'self-tests (windows-latest)\tcompleted\tfailure\t9103\n' >> "$PCE/jobs"
run_ev "$WORK/j5.out" "$WORK/j5.err" --branch spec-252 --ticket 262
expect_exit 1 'a cancelled macOS job exits 1'
expect_has 'macos-latest' 'the macOS red names the job' "$WORK/j5.out"

# A missing Ubuntu/macOS job is evidence unavailable (exit 2, error), not the
# Ticket's red: the evidence cannot judge "not a success" and a fix role could
# change nothing about it.
make_fixture nomacos
new_pce nomacos
setup_green nomacos
printf 'self-tests (ubuntu-latest)\tcompleted\tsuccess\t9101\n' > "$PCE/jobs"
printf 'self-tests (windows-latest)\tcompleted\tfailure\t9103\n' >> "$PCE/jobs"
run_ev "$WORK/j5b.out" "$WORK/j5b.err" --branch spec-252 --ticket 262
expect_exit 2 'a missing macOS job exits 2'
expect_status unavailable 'a missing macOS job is unavailable, not red'
expect_has 'macos-latest' 'the missing macOS job is named' "$WORK/j5b.out"
expect_has 'category=error' 'a missing Ubuntu/macOS job is a parked error' "$WORK/j5b.out"

# Windows cancelled is unavailable, never red.
make_fixture wincancel
new_pce wincancel
setup_green wincancel
write_jobs cancelled
run_ev "$WORK/j6.out" "$WORK/j6.err" --branch spec-252 --ticket 262
expect_exit 2 'a cancelled Windows job exits 2'
expect_status unavailable 'the cancelled Windows job is unavailable, not red'
expect_has 'Windows job 取消' 'the Windows cancellation is named' "$WORK/j6.out"
expect_has 'category=error' 'a cancelled Windows job is a parked error' "$WORK/j6.out"

# ================================================================ artifacts
make_fixture noartifact
new_pce noartifact
setup_green noartifact
rm -rf "$(artifact_dir "$GREEN_RUN")"
run_ev "$WORK/a1.out" "$WORK/a1.err" --branch spec-252 --ticket 262
expect_exit 2 'a missing Windows artifact exits 2'
expect_has '产物' 'the missing artifact is named' "$WORK/a1.out"
expect_has 'category=error' 'a missing artifact is a parked error (产物缺失)' "$WORK/a1.out"

make_fixture noindex
new_pce noindex
setup_green noindex
rm -f "$(artifact_dir "$GREEN_RUN")/results.jsonl"
run_ev "$WORK/a2.out" "$WORK/a2.err" --branch spec-252 --ticket 262
expect_exit 2 'a missing result index exits 2'
expect_has '结果索引' 'the missing index is named' "$WORK/a2.out"

make_fixture nologs
new_pce nologs
setup_green nologs
rm -f "$(artifact_dir "$GREEN_RUN")/logs/1.log"
run_ev "$WORK/a3.out" "$WORK/a3.err" --branch spec-252 --ticket 262
expect_exit 2 'a missing failure log exits 2'
expect_has '失败日志' 'the missing failure log is named' "$WORK/a3.out"
expect_has 'category=error' 'a missing failure log is a parked error (产物缺失)' "$WORK/a3.out"

# The index is read fail-closed (票 #264 审查 Spec (c)1): a missing or unfinished
# run record, an unparsable line, an index with no suite row, and a FAIL suite
# with no signature are all evidence unavailable — never a silent zero-failure
# green.
make_fixture norunjson
new_pce norunjson
setup_green norunjson
rm -f "$(artifact_dir "$GREEN_RUN")/run.json"
run_ev "$WORK/a7.out" "$WORK/a7.err" --branch spec-252 --ticket 262
expect_exit 2 'a missing run.json exits 2'
expect_has 'run.json' 'the missing run record is named' "$WORK/a7.out"
expect_has 'category=error' 'a missing run.json is a parked error' "$WORK/a7.out"

make_fixture incomplete
new_pce incomplete
setup_green incomplete
printf '{"type":"run","status":"in_progress","incomplete":true}\n' > "$(artifact_dir "$GREEN_RUN")/run.json"
run_ev "$WORK/a8.out" "$WORK/a8.err" --branch spec-252 --ticket 262
expect_exit 2 'an unfinished run.json exits 2'
expect_has 'run.json' 'the unfinished run record is named' "$WORK/a8.out"
expect_has 'category=error' 'an unfinished run.json is a parked error' "$WORK/a8.out"

make_fixture badline
new_pce badline
setup_green badline
printf 'this is not json\n' >> "$(artifact_dir "$GREEN_RUN")/results.jsonl"
run_ev "$WORK/a9.out" "$WORK/a9.err" --branch spec-252 --ticket 262
expect_exit 2 'an unparsable index line exits 2'
expect_has '结果索引不完整' 'the unparsable index line is named' "$WORK/a9.out"
expect_has 'category=error' 'an unparsable index line is a parked error' "$WORK/a9.out"

make_fixture nosuites
new_pce nosuites
setup_green nosuites
: > "$(artifact_dir "$GREEN_RUN")/results.jsonl"
run_ev "$WORK/a10.out" "$WORK/a10.err" --branch spec-252 --ticket 262
expect_exit 2 'an index with no suite row exits 2'
expect_has '没有一条 suite 行' 'the empty index is named' "$WORK/a10.out"
expect_has 'category=error' 'an index with no suite row is a parked error' "$WORK/a10.out"

make_fixture failsig
new_pce failsig
setup_green failsig
printf '{"type":"suite","index":1,"command":"x","result":"FAIL","failure_signatures":[],"evidence_logs":[]}\n' > "$(artifact_dir "$GREEN_RUN")/results.jsonl"
run_ev "$WORK/a11.out" "$WORK/a11.err" --branch spec-252 --ticket 262
expect_exit 2 'a FAIL suite without a signature exits 2'
expect_has 'failure_signatures' 'the unsigned FAIL suite is named' "$WORK/a11.out"
expect_has 'category=error' 'an unsigned FAIL suite is a parked error' "$WORK/a11.out"

# A FAIL suite whose only signature is the synthetic scalar (the real Windows
# index shape with no recognisable failure line) is complete evidence: present in
# the baseline with the same value, it stays green (票 #264 审查 Spec (c)1).
make_fixture synthgreen
new_pce synthgreen
setup_green synthgreen
add_synthetic_fail_suite "$GREEN_RUN" 4 'bash scripts/selftest-codex.sh --only V1' \
  'bash scripts/selftest-codex.sh --only V1:no-failure-line:exit=1'
add_synthetic_fail_suite "$BASE_RUN" 4 'bash scripts/selftest-codex.sh --only V1' \
  'bash scripts/selftest-codex.sh --only V1:no-failure-line:exit=1'
run_ev "$WORK/syng.out" "$WORK/syng.err" --branch spec-252 --ticket 262
expect_exit 0 'a synthetic-only FAIL suite already in the baseline stays green'
expect_has '三态结论：green' 'the synthetic-only green run comments its verdict' "$PCE/comment-262.md"
expect_without 'no-failure-line' 'the synthetic-only baseline failure is not listed as new' "$WORK/syng.out"

# The same synthetic-only suite absent from the baseline is a new failure, red —
# the reader diffs the scalar it fell back to (票 #264 审查 Spec (c)1).
make_fixture synthred
new_pce synthred
setup_green synthred
add_synthetic_fail_suite "$GREEN_RUN" 4 'bash scripts/selftest-codex.sh --only V1' \
  'bash scripts/selftest-codex.sh --only V1:no-failure-line:exit=1'
run_ev "$WORK/synr.out" "$WORK/synr.err" --branch spec-252 --ticket 262
expect_exit 1 'a synthetic-only FAIL suite absent from the baseline is red'
expect_has '基线外新增失败' 'the new synthetic-only failure is named as new' "$WORK/synr.out"
expect_has 'no-failure-line:exit=1' 'the new synthetic-only failure carries its synthetic identity' "$WORK/synr.out"

# A ticket comment that merely quotes the evidence header inside its own text
# must not count as an evidence comment, or the fix-round count inflates (票
# #264 审查 次要).
make_fixture quotecount
new_pce quotecount
setup_green quotecount
printf '引用：## 平台 CI 证据（执行票 #262）\n' > "$PCE/issue-262.comments"
run_ev "$WORK/qc.out" "$WORK/qc.err" --branch spec-252 --ticket 262
expect_exit 0 'a quoting comment does not change the verdict'
expect_has 'evidence_comments=1' 'a header quoted inside a comment is not counted as an evidence comment' "$WORK/qc.out"

# The artifact list says the artifact exists but the download itself fails: a gh
# failure, so transient (the artifact-missing case above is the error one).
make_fixture dlfail
new_pce dlfail
setup_green dlfail
: > "$PCE/calls.log"
PCE_GH_DOWNLOAD_FAIL=1 run_ev "$WORK/a4.out" "$WORK/a4.err" --branch spec-252 --ticket 262
expect_exit 2 'a failed artifact download exits 2'
expect_has '下载失败' 'the failed download is named' "$WORK/a4.out"
expect_has 'category=transient' 'a failed artifact download is a gh failure, transient' "$WORK/a4.out"

# The artifact-list query itself failing is a gh failure (transient), told apart
# from a missing/expired artifact (error).
make_fixture listfail
new_pce listfail
setup_green listfail
: > "$PCE/calls.log"
PCE_GH_API_FAIL=1 run_ev "$WORK/a6.out" "$WORK/a6.err" --branch spec-252 --ticket 262
expect_exit 2 'a failed artifact-list query exits 2'
expect_has '产物列表' 'the failed artifact list is named' "$WORK/a6.out"
expect_has 'category=transient' 'a failed artifact-list query is a gh failure, transient' "$WORK/a6.out"

# A qualifying baseline whose artifact is gone (the state of main before the
# upload step landed): the baseline passes the selection rule, but its product
# is missing, so the evidence is unavailable and names the baseline run.
make_fixture baseartifact
new_pce baseartifact
setup_green baseartifact
rm -rf "$(artifact_dir "$BASE_RUN")"
run_ev "$WORK/a5.out" "$WORK/a5.err" --branch spec-252 --ticket 262
expect_exit 2 'a qualifying baseline without its artifact exits 2'
expect_status unavailable 'the missing baseline artifact leaves the evidence unavailable'
expect_has "基线 run $BASE_RUN" 'the missing baseline artifact names the baseline run' "$WORK/a5.out"
expect_has 'category=error' 'a missing baseline artifact is a parked error (产物缺失)' "$WORK/a5.out"
expect_without 'issue comment 262' 'a missing baseline artifact writes no evidence comment' "$PCE/calls.log"

# ================================================================ baseline
# Auto selection skips a tag run, an incomplete run and a cancelled-Windows run,
# and reuses the first qualifying main push run.
make_fixture baseline
new_pce baseline
write_spec_enabled
write_ticket_body '平台 CI 失败特征：bash scripts/known.sh:FAIL old'
write_exact_run "$GREEN_RUN" completed "$GREEN_URL" "$SHA" "$BRANCH"
view_generic completed success "$SHA"
write_jobs failure
begin_artifact "$GREEN_RUN"
add_suite "$GREEN_RUN" 1 FAIL 'bash scripts/other.sh' 'bash scripts/other.sh:FAIL existing'
write_baseline_line 4100 "$SHA" v0.38.0 completed failure https://ci.example/runs/4100
write_baseline_line 4101 deadbeef main in_progress '' https://ci.example/runs/4101
write_baseline_line 4102 cafebabe main completed failure https://ci.example/runs/4102
write_baseline_view 4102 cafebabe cancelled
write_baseline_line "$BASE_RUN" "$BASE_SHA" main completed failure "$BASE_URL"
write_baseline_view "$BASE_RUN" "$BASE_SHA" failure
begin_artifact "$BASE_RUN"
add_suite "$BASE_RUN" 1 FAIL 'bash scripts/other.sh' 'bash scripts/other.sh:FAIL existing'
run_ev "$WORK/b1.out" "$WORK/b1.err" --branch spec-252 --ticket 262
expect_exit 0 'the baseline selection still reaches a green run'
expect_has "基线 run：$BASE_RUN" 'the baseline skips tag, incomplete and cancelled-Windows runs' "$PCE/comment-262.md"
expect_without '4100' 'the tag run is not used as the baseline' "$PCE/comment-262.md"
expect_without '4101' 'the incomplete run is not used as the baseline' "$PCE/comment-262.md"
expect_without '4102' 'the cancelled-Windows run is not used as the baseline' "$PCE/comment-262.md"

# A later round reuses the baseline recorded on the Ticket's evidence comment,
# instead of re-picking the newest main run.
make_fixture reuse
new_pce reuse
write_spec_enabled
write_ticket_body '平台 CI 失败特征：bash scripts/known.sh:FAIL old'
write_exact_run "$GREEN_RUN" completed "$GREEN_URL" "$SHA" "$BRANCH"
view_generic completed success "$SHA"
write_jobs failure
begin_artifact "$GREEN_RUN"
add_suite "$GREEN_RUN" 1 FAIL 'bash scripts/other.sh' 'bash scripts/other.sh:FAIL existing'
printf '%s\n' '- 基线 run：4001（baseline0000）' > "$PCE/issue-262.comments"
write_baseline_view 4001 baseline0000 failure
begin_artifact 4001
add_suite 4001 1 FAIL 'bash scripts/other.sh' 'bash scripts/other.sh:FAIL existing'
write_baseline_line 4999 deadbeef main completed failure https://ci.example/runs/4999
write_baseline_view 4999 deadbeef failure
begin_artifact 4999
add_suite 4999 1 FAIL 'bash scripts/other.sh' 'bash scripts/other.sh:FAIL existing'
run_ev "$WORK/b3.out" "$WORK/b3.err" --branch spec-252 --ticket 262
expect_exit 0 'a reused baseline still reaches green'
expect_has '基线 run：4001' 'the recorded baseline is reused across rounds' "$PCE/comment-262.md"
expect_without '4999' 'a fresh main query does not replace a recorded baseline' "$PCE/comment-262.md"
expect_calls 'issue view 262 --json comments' 'the ticket comments are read for a recorded baseline'

make_fixture nobaseline
new_pce nobaseline
setup_green nobaseline
: > "$PCE/baseline-list"
run_ev "$WORK/b2.out" "$WORK/b2.err" --branch spec-252 --ticket 262
expect_exit 2 'no qualifying baseline exits 2'
expect_has '基线' 'the missing baseline is named' "$WORK/b2.out"
expect_has 'category=error' 'no qualifying baseline is an error' "$WORK/b2.out"

# A `gh run view` failure on the newest baseline candidate is a gh failure, not
# "this candidate does not qualify": it parks transient and names the candidate
# instead of silently falling back to an older baseline or reporting no
# qualifying baseline (规格 #252: gh 失败停 transient; 票 #264 审查 Spec (c)3).
make_fixture baseviewfail
new_pce baseviewfail
setup_green baseviewfail
: > "$PCE/baseline-list"
write_baseline_line 4200 deadbeef main completed failure https://ci.example/runs/4200
fail_baseline_view 4200
run_ev "$WORK/bv.out" "$WORK/bv.err" --branch spec-252 --ticket 262
expect_exit 2 'a gh failure on the first baseline candidate exits 2'
expect_has '4200' 'the failing baseline candidate is named' "$WORK/bv.out"
expect_has 'category=transient' 'a gh failure on a baseline candidate is transient' "$WORK/bv.out"
expect_without '找不到合格' 'a gh failure is not reported as no qualifying baseline' "$WORK/bv.out"

# Smoke mode: zero registrations allowed and the explicit baseline is honoured.
make_fixture smoke
new_pce smoke
write_spec_enabled
write_ticket_body '没有任何失败特征行'
write_exact_run "$GREEN_RUN" completed "$GREEN_URL" "$SHA" "$BRANCH"
view_generic completed success "$SHA"
write_jobs failure
begin_artifact "$GREEN_RUN"
add_suite "$GREEN_RUN" 1 FAIL 'bash scripts/other.sh' 'bash scripts/other.sh:FAIL existing'
write_baseline_view "$BASE_RUN" "$BASE_SHA" failure
begin_artifact "$BASE_RUN"
add_suite "$BASE_RUN" 1 FAIL 'bash scripts/other.sh' 'bash scripts/other.sh:FAIL existing'
run_ev "$WORK/sm1.out" "$WORK/sm1.err" --branch spec-252 --ticket 262 --smoke --baseline "$BASE_RUN"
expect_exit 0 'smoke mode with zero registrations and an explicit baseline is green'
expect_has "基线 run：$BASE_RUN" 'smoke mode records the explicit baseline' "$PCE/comment-262.md"

# ================================================================ fill-back
make_fixture commentfail
new_pce commentfail
setup_green commentfail
PCE_GH_ISSUE_COMMENT_FAIL=1 run_ev "$WORK/c1.out" "$WORK/c1.err" --branch spec-252 --ticket 262
expect_exit 2 'a failed ticket comment exits 2'
expect_has '回填' 'the comment failure is named' "$WORK/c1.out"
expect_has 'category=transient' 'a failed ticket comment is a gh failure, transient' "$WORK/c1.out"

printf 'Summary: %d passed, %d failed\n' "$PASSED" "$FAILED"
printf 'PLATFORM_CI_EVIDENCE_TEST_COUNT=%d\n' "$PASSED"
[ "$FAILED" -eq 0 ] || printf 'PLATFORM_CI_EVIDENCE_TEST_FAILED=%d\n' "$FAILED"
printf 'Scratch retained: %s\n' "$WORK"
[ "$FAILED" -eq 0 ]

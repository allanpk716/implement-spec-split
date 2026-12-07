#!/usr/bin/env bash
# Release a repository by annotated tag once everything open is done (GitHub
# #82; MAINTAINING 第 66 条, authorised by the owner on 2026-11-28). The script
# is deterministic and would rather not release than release the wrong thing:
# every condition below has to hold, and each one that fails is named.
#
#   1. git, gh and node are on PATH; the repository resolves; `git fetch --tags
#      origin` succeeds (a failed fetch leaves the origin state unknown).
#   2. The checked-out branch is the default branch (origin/HEAD, else main or
#      master), the working tree is clean (`git status --porcelain` is empty,
#      untracked files included) and the local default branch equals
#      origin/<default branch>, neither behind nor ahead.
#   3. origin/<default branch> has commits past the latest tag reachable from
#      it. None means 「无可发布内容」 and exit 0; no tag at all blocks.
#   4. Nothing is open: no Spec is open (pipeline-status.sh --graph, the one
#      source of Spec and ticket relations), no open issue carries
#      `ready-for-agent` without a hold label (`needs-info`, `needs-triage`,
#      `wontfix` win, 票 #86; the list is read with --limit 1000, and a list
#      that came back full may be truncated, so it blocks), and no Spec has an
#      active claim — `claim.sh status <n>` says active for a live record or
#      an unexpired handoff reservation, exactly what completion-report.sh has
#      read since #81. Open issues that are `ready-for-human`, `needs-info`,
#      `needs-triage`, `wontfix` or unlabelled (pending) do not block; they
#      are listed.
#   5. The self-tests pass. In this skill's own repository — the one whose root
#      equals the directory above this script, symlinked paths such as
#      ~/.claude/skills/implement-spec-split included — the gate first looks for
#      a CI clearance (GLOSSARY, ADR 0006): `gh run list` for the latest
#      `test.yml` push run on the commit about to be tagged, then each required
#      job's conclusion read from `gh run view` — `self-tests (ubuntu-latest)`
#      and `self-tests (macos-latest)`. Both success clears the gate and skips
#      the local run, saying 「CI 放行：<run>」; Windows is a reference line only
#      and never blocks. A required job still queued or in progress is polled
#      (`ISS_RELEASE_CI_POLL_SECONDS`, default 30 seconds, up to
#      `ISS_RELEASE_CI_TIMEOUT_SECONDS`, default 1800 seconds); a failure, a
#      cancel, a missing job or run, a `gh` error or a timeout falls back to the
#      local run, saying why. `--local-tests` skips the CI query. The local run
#      is `bash scripts/test-all.sh -j` from the repository root (with
#      TEST_ALL_LIST_FILE dropped and DELEGATE_GUARD_DISABLE stripped), and its
#      exit code is the gate; a failure is reported with test-all.sh's FAIL
#      lines and first-failure tails plus the log path, and an unreadable or
#      empty `--print-tests` list blocks before either path (票 #112). V1 runs
#      at its token-free level and
#      test-design-session.sh is rerun once inside `test-all.sh`, not here
#      (MAINTAINING 第 66 条). `--print-tests` lists the local commands in
#      order. Any other managed repository runs the commands in `.release-tests`
#      at its root (one per line, `#` lines (leading whitespace allowed) and
#      blank lines skipped, split on whitespace without a shell, in file order,
#      the first failure stopping); a missing, unreadable or empty one blocks
#      before the self-tests and is named, and a managed repository never asks
#      CI.
#      The tests run without DELEGATE_GUARD_DISABLE: the claude-glm launcher
#      exports it, and with it delegate-guard allows every write, so its own
#      test would fail for the environment alone (scripts/test-doctor.sh drops
#      it too).
#   6. `completion-report.sh --next-version` names the version (its minor /
#      patch rule, the one the release advice uses), and no such tag exists.
#
# The self-tests (or the CI wait) take a while, so before the tag is written
# origin is fetched once more: a default branch that moved meanwhile (or a local
# one, or a tree that went dirty, or a tag of that name that appeared) blocks the
# release instead of tagging a commit that is no longer what was checked.
#
# Then it writes an annotated tag at origin/<default branch> — `vX.Y.Z：<one
# line>`, the Specs merged on the first-parent line since the previous tag
# with their issue titles — and pushes that one tag. No GitHub Release, no
# install.sh, no deployment. When the push fails the tag just written is
# deleted again and the exit is non-zero; nothing is retried. --dry-run goes
# through every check including the CI clearance or the self-tests, reports the
# version it would release and every reason that blocks — the version and the
# tag message also on a blocked path, when they can be computed — and tags
# nothing.
#
# Exit: 0 released, or nothing to release; 1 blocked or push failed; 64 usage.

set -u

HERE=$(cd "$(dirname "$0")" && pwd -P)
# This skill's own repository root: the directory one level above this script,
# resolved to its real path. release.sh tells its own repository (run the
# MAINTAINING「自测」list) from a managed one (run .release-tests at its root) by
# comparing this with REPO_ROOT, both real paths — see the branch below.
SKILL_ROOT=$(cd "$HERE/.." && pwd -P)
COMPLETION_REPORT=$HERE/completion-report.sh
PIPELINE_STATUS=$HERE/pipeline-status.sh
CLAIM_SH=$HERE/claim.sh
# shellcheck source=lib-git.sh
source "$HERE/lib-git.sh"
# shellcheck source=lib-labels.sh
source "$HERE/lib-labels.sh"
# shellcheck source=lib-platform.sh
source "$HERE/lib-platform.sh"

usage() {
  cat <<'USAGE'
Usage: release.sh [<repo dir>] [--dry-run] [--local-tests]
       release.sh [<repo dir>] --print-tests

Tag the repository's next release once nothing is open: no open Spec, no open
`ready-for-agent` issue without a hold label, no active claim; a clean checkout
on the default branch equal to origin; commits past the latest tag; the
self-tests green; the version by completion-report.sh's rule. In this skill's
own repository (the directory above this script, by real path — a symlinked
path counts) the self-test gate first trusts a CI clearance: when the required
`test.yml` jobs `self-tests (ubuntu-latest)` and `self-tests (macos-latest)`
succeeded on the commit about to be tagged the local run is skipped and the run
is named; a run still queued or in progress is polled
(ISS_RELEASE_CI_POLL_SECONDS, default 30; ISS_RELEASE_CI_TIMEOUT_SECONDS,
default 1800); a failed, cancelled or missing job, no run at all, a gh error or
a timeout falls back to the local run and says why. Windows is a reference line
only. The local run is `bash scripts/test-all.sh -j`. Any other managed
repository runs `.release-tests` at its root (one command per line, `#` lines
(leading whitespace allowed) and blank lines skipped, split on whitespace
without a shell, in file order, first failure stopping; missing or empty blocks
and is named) and never asks CI. Writes one annotated tag and pushes it — no
GitHub Release, no install, no deployment. A failed push deletes the local tag
again. --local-tests skips the CI query and runs locally. --dry-run reports the
version and every blocking reason (the version and tag message on a blocked
path too, when computable), including the CI clearance decision, and tags
nothing. --print-tests lists the local self-test commands this repository's run
would execute, one per line, in order (the skill's MAINTAINING「自测」list, or
the managed repository's `.release-tests`; with a missing or empty one it prints
nothing on stdout, says why on stderr and exits 1). Exit 0 released or nothing
to release, 1 blocked or push failed, 64 usage.
USAGE
}

warn() {
  printf 'release.sh: %s\n' "$1" >&2
}

usage_error() {
  printf 'release.sh: %s\n' "$1" >&2
  usage >&2
  exit 64
}

say() {
  printf '%s\n' "$1"
}

# The self-tests of MAINTAINING「自测」 live in scripts/test-all.sh (票 #112), the
# one list MAINTAINING carries; this script reads them from there for
# --print-tests and the empty-list check, and delegates the local run to that
# same script with `-j` (票 #196). The list is the branch for this skill's own
# repository only; a managed repository runs its .release-tests instead (see the
# branch after REPO_ROOT below). The flash skip and the design-session rerun now
# live in test-all.sh, not here.
TEST_ALL=$HERE/test-all.sh

# The skill's self-test commands, one per line, in order: the list
# scripts/test-all.sh owns. --print-tests and the empty-list check go through
# it. TEST_ALL_LIST_FILE is test-test-all.sh's seam; it is dropped here so a
# leftover value cannot swap the release gate's list for a smaller one (票
# #112). A list that cannot be read is not an empty list: the caller checks the
# exit code and blocks.
skill_tests() {
  ( cd "$REPO_ROOT" && unset TEST_ALL_LIST_FILE; bash "$TEST_ALL" --print-tests )
}

# CI clearance (票 #196): the required jobs on the commit about to be tagged.
# Named as test.yml's matrix spells them; Windows is reported but never required
# (ADR 0006). Both env overrides exist for tests to cover waiting and timing out
# in seconds rather than minutes.
REQUIRED_JOBS=('self-tests (ubuntu-latest)' 'self-tests (macos-latest)')
WINDOWS_JOB='self-tests (windows-latest)'
CI_POLL_SECONDS=${ISS_RELEASE_CI_POLL_SECONDS:-30}
case "$CI_POLL_SECONDS" in ''|*[!0-9]*) CI_POLL_SECONDS=30 ;; esac
[ "$CI_POLL_SECONDS" -ge 1 ] 2>/dev/null || CI_POLL_SECONDS=1
CI_TIMEOUT_SECONDS=${ISS_RELEASE_CI_TIMEOUT_SECONDS:-1800}
case "$CI_TIMEOUT_SECONDS" in ''|*[!0-9]*) CI_TIMEOUT_SECONDS=1800 ;; esac

DRY_RUN=false
PRINT_TESTS=false
LOCAL_TESTS=false
REPO_ARG=
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --dry-run)
      DRY_RUN=true
      shift
      ;;
    --local-tests)
      LOCAL_TESTS=true
      shift
      ;;
    --print-tests)
      PRINT_TESTS=true
      shift
      ;;
    -*)
      usage_error "unknown option: $1"
      ;;
    *)
      [ -z "$REPO_ARG" ] || usage_error "unknown extra argument: $1"
      REPO_ARG=$1
      shift
      ;;
  esac
done

command -v git >/dev/null 2>&1 || usage_error 'git is required but was not found on PATH'
REPO_ROOT=$(git -C "${REPO_ARG:-.}" rev-parse --show-toplevel 2>/dev/null) ||
  usage_error 'run this script from a git repository, or pass a repository directory'
REPO_ROOT=$(cd "$REPO_ROOT" && pwd -P)
ORIGIN_URL=$(git -C "$REPO_ROOT" remote get-url origin 2>/dev/null || true)
REPO_NAME=${ORIGIN_URL##*/}
REPO_NAME=${REPO_NAME%.git}
[ -n "$REPO_NAME" ] || REPO_NAME=$(basename "$REPO_ROOT")

# Two branches, by real path: this skill's own repository (its root equals the
# directory one level above this script, both resolved with pwd -P — a symlinked
# path such as ~/.claude/skills/implement-spec-split is the same repository) runs
# the self-tests of MAINTAINING「自测」; any other managed repository runs the
# commands in .release-tests at its root. The real-path comparison is deliberate:
# `git rev-parse --show-toplevel` gives a physical path while `pwd` keeps a
# symlink — or macOS's /var → /private/var — as written, so a literal comparison
# would miss this very repository through the installed symlink.
IS_SKILL_REPO=false
[ "$SKILL_ROOT" = "$REPO_ROOT" ] && IS_SKILL_REPO=true
NO_RELEASE_TESTS="仓库 ${REPO_NAME} 没有 .release-tests，release.sh 不知道发布前跑什么自测；在仓库根加该文件（每行一条命令）后重跑"
# A managed repository's list: one command per line, # lines (leading whitespace
# allowed) and blank lines skipped, split on whitespace (no shell) and run by
# the loop below in file order, stopping at the first failure. A missing,
# unreadable or (after the comment/blank filter) empty file is a blocking
# reason collected with the others below, so the self-tests never run and no
# tag is written.
MANAGED_TESTS=()
MANAGED_TESTS_MISSING=false
if [ "$IS_SKILL_REPO" = false ]; then
  RELEASE_TESTS_FILE=$REPO_ROOT/.release-tests
  if [ -f "$RELEASE_TESTS_FILE" ] && [ -r "$RELEASE_TESTS_FILE" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      line=${line%$'\r'}
      trimmed=${line#"${line%%[![:space:]]*}"}
      case "$trimmed" in
        ''|'#'*) continue ;;
      esac
      # Past that filter the line has a non-blank, non-comment character, so it
      # is stored as written (a line-end comment and all).
      MANAGED_TESTS+=("$line")
    done < "$RELEASE_TESTS_FILE"
  fi
  [ "${#MANAGED_TESTS[@]}" -gt 0 ] || MANAGED_TESTS_MISSING=true
fi

# --print-tests runs after the repository is resolved, because the list
# depends on the branch: the skill's own list prints and exits 0; a managed
# repository prints its .release-tests entries and exits 0, or — with a missing
# or empty file — prints nothing on stdout, says why on stderr and exits 1, the
# same wording as the blocking reason.
if [ "$PRINT_TESTS" = true ]; then
  if [ "$IS_SKILL_REPO" = true ]; then
    print_rc=0
    skill_tests || print_rc=$?
    exit "$print_rc"
  fi
  if [ "$MANAGED_TESTS_MISSING" = true ]; then
    printf '%s\n' "$NO_RELEASE_TESTS" >&2
    exit 1
  fi
  printf '%s\n' "${MANAGED_TESTS[@]}"
  exit 0
fi

REASONS=()   # every reason that blocks the release

block() {
  REASONS+=("$1")
}

join_by() { # separator items...
  local sep=$1 out= item
  shift
  for item in "$@"; do
    if [ -n "$out" ]; then out="$out$sep$item"; else out=$item; fi
  done
  printf '%s' "$out"
}

has_label() { # comma-separated labels, one label
  case ",$1," in
    *",$2,"*) return 0 ;;
  esac
  return 1
}

has_hold_label() { # comma-separated labels
  local label
  for label in ${HOLD_LABELS[@]+"${HOLD_LABELS[@]}"}; do
    has_label "$1" "$label" && return 0
  done
  return 1
}

in_list() { # needle items...
  local needle=$1 item
  shift
  for item in "$@"; do
    [ "$item" = "$needle" ] && return 0
  done
  return 1
}

# ------------------------------------------------------- CI clearance (票 #196)

# One field of a job line from `gh run view`: 2 = status, 3 = conclusion. The
# required jobs are read one by one on purpose (User Story 21): a run's overall
# conclusion turns red when Windows fails, but the clearance still holds.
ci_job_field() { # job-name field
  printf '%s\n' "$CI_JOBS_TSV" | awk -F'\t' -v name="$1" -v field="$2" '$1 == name { print $field; exit }'
}

ci_windows_reference() {
  local status conclusion
  status=$(ci_job_field "$WINDOWS_JOB" 2)
  conclusion=$(ci_job_field "$WINDOWS_JOB" 3)
  if [ -z "$status" ] && [ -z "$conclusion" ]; then
    printf '%s' 'Windows 参考：没有 self-tests (windows-latest) 这个 job（不挡发版）'
  else
    printf 'Windows 参考：%s / %s（不挡发版）' "${status:-?}" "${conclusion:-?}"
  fi
}

# Reads $CI_JOBS_TSV and $CI_RUN_STATUS and sets CI_JOBS_STATE
# (clear|waiting|failed) and CI_JOBS_REASON. A failed required job wins over a
# still-running one: the answer is a fallback either way, and the failure is the
# reason. A missing job is a fallback only once the run has completed; an
# unfinished run may not have expanded its matrix yet, so it is still waiting
# (票 #193 审查 Spec (c)2). Only `queued` / `in_progress` jobs wait; any other
# unfinished job status (waiting, pending, requested, …) falls back at once
# with its name, the closed set the Spec wrote (票 #193 审查 Spec 闭集, 取舍 3
# 选 A).
ci_evaluate_jobs() {
  local job status conclusion
  CI_JOBS_STATE=clear
  CI_JOBS_REASON=
  for job in "${REQUIRED_JOBS[@]}"; do
    status=$(ci_job_field "$job" 2)
    conclusion=$(ci_job_field "$job" 3)
    if [ -z "$status" ] && [ -z "$conclusion" ]; then
      # A run that has not completed may not have expanded its matrix yet, so a
      # missing required job is still waiting; only a completed run with a
      # missing job is a fallback (票 #193 审查 Spec (c)2).
      if [ "$CI_RUN_STATUS" != completed ]; then
        [ "$CI_JOBS_STATE" = failed ] || CI_JOBS_STATE=waiting
        continue
      fi
      CI_JOBS_STATE=failed
      CI_JOBS_REASON="必需 job 缺失：${job}"
      return 0
    fi
    case "$status" in
      completed)
        if [ "$conclusion" != success ]; then
          CI_JOBS_STATE=failed
          CI_JOBS_REASON="必需 job 未成功：${job}（${conclusion:-无结论}）"
          return 0
        fi
        ;;
      queued|in_progress)
        [ "$CI_JOBS_STATE" = failed ] || CI_JOBS_STATE=waiting
        ;;
      *)
        # Not the closed waiting set: stop polling and fall back, named.
        CI_JOBS_STATE=failed
        CI_JOBS_REASON="必需 job 处于非等待状态：${job}（${status}），只等 queued / in_progress"
        return 0
        ;;
    esac
  done
}

# Reads the run's status and jobs together, so the poll refreshes the run status
# too: a run that finished while its required job stayed missing must fall back
# for the missing job rather than wait out the timeout on a stale in_progress
# (票 #193 审查 Standards 1). The first output line is the run status; the rest
# are the jobs, name<TAB>status<TAB>conclusion.
ci_fetch_jobs() {
  local out
  out=$( cd "$REPO_ROOT" && gh run view "$CI_RUN_ID" --json status,jobs --jq '(.status), (.jobs[] | [.name, .status, .conclusion] | @tsv)' 2>/dev/null ) || return 1
  case "$out" in
    *$'\n'*)
      CI_RUN_STATUS=${out%%$'\n'*}
      CI_JOBS_TSV=${out#*$'\n'}
      ;;
    *)
      CI_RUN_STATUS=$out
      CI_JOBS_TSV=
      ;;
  esac
  return 0
}

# The whole judgement. Sets CI_DECISION to clear (both required jobs succeeded),
# fallback (with CI_FALLBACK_REASON) or local (--local-tests), and
# CI_WINDOWS_REFERENCE for the pass line. Only test.yml's push run on
# $RELEASE_SHA counts; the latest one is taken. `gh` is never asked with
# --exit-status: a failed or cancelled run still has its JSON to classify.
run_ci_clearance() {
  local run_line now deadline
  CI_DECISION=
  CI_FALLBACK_REASON=
  CI_WINDOWS_REFERENCE=
  CI_JOBS_STATE=
  CI_JOBS_REASON=
  CI_RUN_ID=
  CI_RUN_STATUS=
  CI_RUN_URL=
  if [ "$LOCAL_TESTS" = true ]; then
    CI_DECISION=local
    return 0
  fi
  if ! run_line=$( cd "$REPO_ROOT" && gh run list --workflow test.yml --branch "$DEFAULT_BRANCH" --commit "$RELEASE_SHA" --event push --limit 1 --json databaseId,status,url --jq 'if length == 0 then empty else .[0] | [.databaseId, .status, .url] | @tsv end' 2>/dev/null ); then
    CI_DECISION=fallback
    CI_FALLBACK_REASON='gh 调用失败（gh run list 出错）'
    return 0
  fi
  if [ -z "$run_line" ]; then
    CI_DECISION=fallback
    CI_FALLBACK_REASON="找不到 test.yml 在 ${RELEASE_SHA} 上的 push 运行"
    return 0
  fi
  # Fields are taken by position, not with `read` on a tab IFS: tab is an IFS
  # whitespace character and would collapse an empty field, shifting the rest
  # (票 #193 审查 Standards 1). The unused conclusion field is not fetched at
  # all (票 #193 审查 Standards 5).
  CI_RUN_ID=$(printf '%s\n' "$run_line" | awk -F'\t' '{ print $1 }')
  CI_RUN_STATUS=$(printf '%s\n' "$run_line" | awk -F'\t' '{ print $2 }')
  CI_RUN_URL=$(printf '%s\n' "$run_line" | awk -F'\t' '{ print $3 }')
  if [ -z "$CI_RUN_ID" ]; then
    CI_DECISION=fallback
    CI_FALLBACK_REASON="找不到 test.yml 在 ${RELEASE_SHA} 上的 push 运行"
    return 0
  fi
  deadline=$(( $(date +%s) + CI_TIMEOUT_SECONDS ))
  while :; do
    if ! ci_fetch_jobs; then
      CI_DECISION=fallback
      CI_FALLBACK_REASON="gh 调用失败（gh run view ${CI_RUN_ID} 出错）"
      return 0
    fi
    CI_WINDOWS_REFERENCE=$(ci_windows_reference)
    ci_evaluate_jobs
    case "$CI_JOBS_STATE" in
      clear)
        CI_DECISION=clear
        return 0
        ;;
      failed)
        CI_DECISION=fallback
        CI_FALLBACK_REASON=$CI_JOBS_REASON
        return 0
        ;;
    esac
    now=$(date +%s)
    if [ "$now" -ge "$deadline" ]; then
      CI_DECISION=fallback
      CI_FALLBACK_REASON="等待 CI 超时（${CI_TIMEOUT_SECONDS} 秒）"
      return 0
    fi
    printf 'release.sh: CI 还在跑（run %s 的必需 job），%s 秒后再查\n' "$CI_RUN_ID" "$CI_POLL_SECONDS" >&2
    sleep "$CI_POLL_SECONDS"
  done
}

# The failure context in test-all.sh's own output: its FAIL result lines, each
# "第一次失败" block with up to 15 lines of the captured tail that follows, and a
# "重跑仍失败" line with the rerun's tail — the second failure is the one that
# actually blocks the release, so its tail must be relayed too (票 #193 审查
# Standards 2, 取舍 2 选 A).
test_all_failure_summary() { # log-file
  awk '
    /^\[[0-9]+\/[0-9]+\] (FAIL  |第一次失败|重跑仍失败)/ { print; n = 0; capture = 1; next }
    capture {
      if ($0 ~ /^\[[0-9]+\/[0-9]+\] /) { capture = 0; next }
      if (n < 15) { print; n++ }
    }
  ' "$1"
}

# The fallback local run: test-all.sh -j, its exit code the gate. TEST_ALL_LIST_FILE
# is dropped (test-test-all.sh's seam) and DELEGATE_GUARD_DISABLE stripped (the
# claude-glm launcher exports it) exactly as the list check above does. A
# failure prints test-all.sh's own FAIL lines and first-failure tails plus the
# log path, so the local run's real failure is visible in the release output.
run_local_tests() {
  local log rc=0 summary skip_lines
  log=$(mktemp "${TMPDIR:-/tmp}/implement-spec-split-release-local.XXXXXX")
  printf 'release.sh: 本机自测：bash scripts/test-all.sh -j\n' >&2
  # Same call shape as skill_tests() above: the absolute $TEST_ALL, run from the
  # repository root, with TEST_ALL_LIST_FILE dropped and DELEGATE_GUARD_DISABLE
  # stripped.
  ( cd "$REPO_ROOT" && { unset TEST_ALL_LIST_FILE; env -u DELEGATE_GUARD_DISABLE bash "$TEST_ALL" -j; } ) > "$log" 2>&1 || rc=$?
  if [ "$rc" -ne 0 ]; then
    say "   本机自测失败（test-all.sh -j 退出码 ${rc}），test-all.sh 日志：${log}"
    summary=$(test_all_failure_summary "$log")
    if [ -n "$summary" ]; then
      printf '%s\n' "$summary" | sed 's/^/      /'
    else
      tail -n 15 "$log" | sed 's/^/      /'
    fi
    block "本机自测失败：scripts/test-all.sh -j（退出码 ${rc}）"
    print_reasons
    print_notes
    exit 1
  fi
  say '   本机自测通过（test-all.sh -j）'
  # A passing run still relays the flash-skip line and the platform SKIP lines
  # from the log: GLOSSARY's Release entry promises that a flash session says
  # why the codex V1 entry was skipped, and that visibility must not vanish just
  # because the run passed (票 #193 审查 Spec a1).
  skip_lines=$(grep -aE 'SKIP|项跳过' "$log" 2>/dev/null || true)
  if [ -n "$skip_lines" ]; then
    printf '%s\n' "$skip_lines" | sed 's/^/      /'
  fi
}

# ------------------------------------------------------------- git state

for tool in gh node; do
  command -v "$tool" >/dev/null 2>&1 || block "PATH 上没有 ${tool}，查不了开放的票、跑不了自测"
done
if ! git -C "$REPO_ROOT" fetch --tags origin >/dev/null 2>&1; then
  block 'git fetch --tags origin 失败，无法确认 origin 的状态'
fi

git_default_branch "$REPO_ROOT"
DEFAULT_BRANCH=$GIT_DEFAULT_BRANCH
[ -n "$DEFAULT_BRANCH" ] || block '认不出默认分支（origin/HEAD、origin/main、origin/master 都没有）'

REMOTE_SHA=
LOCAL_SHA=
if [ -n "$DEFAULT_BRANCH" ]; then
  CURRENT_BRANCH=$(git -C "$REPO_ROOT" symbolic-ref --quiet --short HEAD 2>/dev/null || true)
  [ "$CURRENT_BRANCH" = "$DEFAULT_BRANCH" ] ||
    block "当前在分支 ${CURRENT_BRANCH:-（游离 HEAD）}，不在 $DEFAULT_BRANCH"
  REMOTE_SHA=$(git -C "$REPO_ROOT" rev-parse -q --verify "refs/remotes/origin/$DEFAULT_BRANCH" 2>/dev/null || true)
  LOCAL_SHA=$(git -C "$REPO_ROOT" rev-parse -q --verify "refs/heads/$DEFAULT_BRANCH" 2>/dev/null || true)
  if [ -z "$REMOTE_SHA" ]; then
    block "origin 上没有 $DEFAULT_BRANCH 分支"
  elif [ -z "$LOCAL_SHA" ]; then
    block "本地没有 $DEFAULT_BRANCH 分支"
  elif [ "$LOCAL_SHA" != "$REMOTE_SHA" ]; then
    behind=$(git -C "$REPO_ROOT" rev-list --count "$LOCAL_SHA..$REMOTE_SHA" 2>/dev/null || echo 0)
    ahead=$(git -C "$REPO_ROOT" rev-list --count "$REMOTE_SHA..$LOCAL_SHA" 2>/dev/null || echo 0)
    [ "$behind" -gt 0 ] && block "本地 $DEFAULT_BRANCH 落后 origin/$DEFAULT_BRANCH $behind 个提交（先 git pull）"
    [ "$ahead" -gt 0 ] && block "本地 $DEFAULT_BRANCH 比 origin/$DEFAULT_BRANCH 多 $ahead 个没推送的提交"
  fi
fi
DIRTY=$(git -C "$REPO_ROOT" status --porcelain 2>/dev/null | wc -l | tr -d ' ')
[ "$DIRTY" -eq 0 ] || block "工作区不干净（$DIRTY 处改动或未跟踪文件，先提交或收走）"
# A managed repository must say what its own self-tests are before the release
# runs any of them; the skill's self-test list lives in this repository alone
# (its length comes from `scripts/test-all.sh --print-tests`, never hand-copied).
if [ "$IS_SKILL_REPO" = false ] && [ "$MANAGED_TESTS_MISSING" = true ]; then
  block "$NO_RELEASE_TESTS"
fi

# ------------------------------------------------------- release content

LATEST_TAG=
UNPUBLISHED=
if [ -n "$REMOTE_SHA" ]; then
  git_release_content "$REPO_ROOT" "$REMOTE_SHA"
  LATEST_TAG=$GIT_LATEST_TAG
  UNPUBLISHED=$GIT_UNPUBLISHED
fi
if [ -z "$LATEST_TAG" ]; then
  block "仓库还没有 tag，算不出版本号（completion-report.sh 的版本号规则要从语义化 tag 起算）"
fi
case "$UNPUBLISHED" in
  ''|*[!0-9]*) UNPUBLISHED= ;;
esac
if [ -n "$LATEST_TAG" ] && [ -n "$UNPUBLISHED" ] && [ "$UNPUBLISHED" -eq 0 ]; then
  say "👉 无可发布内容：$DEFAULT_BRANCH 与最新 tag $LATEST_TAG 之间没有新提交（release.sh 没有打 tag）"
  exit 0
fi
say "👉 ${REPO_NAME}：$DEFAULT_BRANCH 比 $LATEST_TAG 多 ${UNPUBLISHED:-?} 个提交，开始检查"

# ---------------------------------------------------------- open work

# The reason fragment for a failed graph sub-step: its stderr's first three
# lines, with tab/CR and the rest of the control characters dropped, each line
# cut to about 200 characters, joined into the one blocking reason (票 #233).
release_graph_stderr_summary() { # file → cleaned first three lines, 「；」-joined
  local file=$1 out= line clean n=0
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    [ "$n" -le 3 ] || break
    clean=$(printf '%s' "$line" | LC_ALL=C tr '\t' ' ' | LC_ALL=C tr -d '[:cntrl:]' |
      sed 's/^ *//; s/ *$//' | cut -c1-200)
    [ -n "$clean" ] || continue
    # Braces matter: bash 3.2 under `set -u` reads the multibyte «；» into the
    # variable name when it follows `$out` directly and aborts as unbound.
    if [ -n "$out" ]; then out="${out}；${clean}"; else out=$clean; fi
  done < "$file"
  printf '%s' "$out"
}

GRAPH_NODE='
const fs = require("fs");
let graph;
try {
  graph = JSON.parse(fs.readFileSync(0, "utf8"));
} catch (error) {
  console.error(error && error.message ? error.message : String(error));
  process.exit(1);
}
if (!graph || typeof graph !== "object") {
  console.error("graph JSON is not an object");
  process.exit(1);
}
const clean = (value) => String(value == null ? "" : value).replace(/[\r\n\t]+/g, " ").trim();
for (const spec of Array.isArray(graph.specs) ? graph.specs : []) {
  if (!spec) continue;
  process.stdout.write(["spec", Number(spec.number), spec.state === "open" ? "open" : "closed", clean(spec.title)].join("\t") + "\n");
}
'

GRAPH_FAILED=false
GRAPH_PARSE_FAILED=false
GRAPH_JSON=
GRAPH_STDERR_FILE=
GRAPH_STDERR_SUMMARY=
GRAPH_NODE_SUMMARY=
if [ -x "$PIPELINE_STATUS" ] && command -v node >/dev/null 2>&1; then
  # Both graph sub-steps share one temporary file for their stderr (票 #233).
  # release.sh has set -u but not set -e: an mktemp failure is checked here and
  # blocks, because an empty variable would otherwise let the graph step slip
  # through. The file is read into a variable and removed at once on every path.
  GRAPH_STDERR_FILE=$(mktemp "${TMPDIR:-/tmp}/implement-spec-split-release-graph-err.XXXXXX" 2>/dev/null) ||
    GRAPH_STDERR_FILE=
  if [ -z "$GRAPH_STDERR_FILE" ]; then
    GRAPH_FAILED=true
  elif ! GRAPH_JSON=$( (
    cd "$REPO_ROOT" && bash "$PIPELINE_STATUS" --graph
  ) 2>"$GRAPH_STDERR_FILE"); then
    GRAPH_JSON=
    GRAPH_FAILED=true
    GRAPH_STDERR_SUMMARY=$(release_graph_stderr_summary "$GRAPH_STDERR_FILE")
    rm -f "$GRAPH_STDERR_FILE"
    GRAPH_STDERR_FILE=
  fi
else
  GRAPH_FAILED=true
fi
GRAPH_TSV=
if [ "$GRAPH_FAILED" = false ]; then
  if ! GRAPH_TSV=$(printf '%s\n' "$GRAPH_JSON" | node -e "$GRAPH_NODE" 2>"$GRAPH_STDERR_FILE"); then
    GRAPH_TSV=
    GRAPH_FAILED=true
    GRAPH_PARSE_FAILED=true
    GRAPH_NODE_SUMMARY=$(release_graph_stderr_summary "$GRAPH_STDERR_FILE")
    rm -f "$GRAPH_STDERR_FILE"
    GRAPH_STDERR_FILE=
  fi
fi
# Every path removes the temporary file: failure paths just above, success here.
if [ -n "$GRAPH_STDERR_FILE" ]; then
  rm -f "$GRAPH_STDERR_FILE"
  GRAPH_STDERR_FILE=
fi
GRAPH_JSON=

SPEC_NUMBERS=()     # every Spec the graph knows, open or closed
OPEN_SPECS=()       # open Specs: "number<TAB>title"
if [ "$GRAPH_FAILED" = false ]; then
  while IFS=$'\t' read -r kind n state title; do
    [ "$kind" = spec ] || continue
    [ -n "$n" ] || continue
    SPEC_NUMBERS+=("$n")
    [ "$state" = open ] && OPEN_SPECS+=("$n"$'\t'"$title")
  done <<EOF
$GRAPH_TSV
EOF
elif [ "$GRAPH_PARSE_FAILED" = true ]; then
  block "规格与票的关系读不到：graph JSON 解析失败（pipeline-status.sh --graph 退出 0，但输出解析不了），确认不了有没有开放的规格${GRAPH_NODE_SUMMARY:+；node 报错前 3 行：$GRAPH_NODE_SUMMARY}"
elif [ -n "$GRAPH_STDERR_SUMMARY" ]; then
  block "规格与票的关系读不到（pipeline-status.sh --graph 失败），确认不了有没有开放的规格；stderr 前 3 行：$GRAPH_STDERR_SUMMARY"
else
  block '规格与票的关系读不到（pipeline-status.sh --graph 失败），确认不了有没有开放的规格'
fi

ISSUES_JQ='.[] | [.number, .title, ((.labels // []) | map(.name) | sort | join(","))] | @tsv'
ISSUES_FAILED=false
ISSUES_RAW=$( (
  cd "$REPO_ROOT" &&
    gh issue list --state open --json number,title,labels --limit 1000 --jq "$ISSUES_JQ"
) 2>/dev/null) || ISSUES_FAILED=true
if [ "$ISSUES_FAILED" = true ]; then
  ISSUES_RAW=
  block '开着的票读不到（gh issue list 失败），确认不了有没有开放的 ready-for-agent 票'
elif [ "$(printf '%s\n' "$ISSUES_RAW" | grep -c .)" -ge 1000 ]; then
  # --limit is 1000: a full page may be a truncated list, and a missed
  # ready-for-agent ticket would be a wrong release.
  block '开着的票不少于 1000 张，gh issue list --limit 1000 可能没列全，确认不了'
fi

BLOCKING_TICKETS=()      # open ready-for-agent issues without a hold label, Spec issues aside
NON_BLOCKING_TICKETS=()  # open issues that wait for a person and do not block
while IFS=$'\t' read -r n title labels; do
  [ -n "$n" ] || continue
  if in_list "$n" ${SPEC_NUMBERS[@]+"${SPEC_NUMBERS[@]}"}; then continue; fi
  if has_label "$labels" ready-for-agent && ! has_hold_label "$labels"; then
    BLOCKING_TICKETS+=("#$n $title")
  elif [ -n "$labels" ]; then
    NON_BLOCKING_TICKETS+=("#$n ${title}（${labels}）")
  else
    NON_BLOCKING_TICKETS+=("#$n ${title}（无标签，待分诊）")
  fi
done <<EOF
$ISSUES_RAW
EOF

# claim.sh status for every open Spec and every claim record on disk: an
# active claim (live record or unexpired handoff reservation) means the Spec
# is not done, whatever the graph or the issue says (the #81 reading).
git_claims_dir "$REPO_ROOT"
CLAIM_DIR=$GIT_CLAIMS_DIR
CLAIM_NUMBERS=()
CLAIM_STATES=()
claim_state() { # spec number → its claim state, or nothing when not read
  local n=$1 i=0
  while [ "$i" -lt "${#CLAIM_NUMBERS[@]}" ]; do
    if [ "${CLAIM_NUMBERS[$i]}" = "$n" ]; then
      printf '%s' "${CLAIM_STATES[$i]}"
      return 0
    fi
    i=$((i + 1))
  done
  return 1
}
claim_record_numbers=()
if [ -d "$CLAIM_DIR" ]; then
  for record in "$CLAIM_DIR"/spec-*.json; do
    [ -f "$record" ] || continue
    n=${record##*/spec-}
    n=${n%.json}
    [[ "$n" =~ ^[0-9]+$ ]] || continue
    claim_record_numbers+=("$n")
  done
fi
for row in ${OPEN_SPECS[@]+"${OPEN_SPECS[@]}"} ${claim_record_numbers[@]+"${claim_record_numbers[@]}"}; do
  n=${row%%$'\t'*}
  in_list "$n" ${CLAIM_NUMBERS[@]+"${CLAIM_NUMBERS[@]}"} && continue
  state=$( (
    cd "$REPO_ROOT" && bash "$CLAIM_SH" status "$n" 2>/dev/null
  ) 2>/dev/null | head -n 1)
  state=${state%% *}
  CLAIM_NUMBERS+=("$n")
  CLAIM_STATES+=("$state")
done
for n in ${CLAIM_NUMBERS[@]+"${CLAIM_NUMBERS[@]}"}; do
  case "$(claim_state "$n")" in
    active) block "规格 #$n 有活着的 claim（正在实现），算没做完" ;;
    free|interrupted) ;;
    *) block "规格 #$n 的 claim 状态读不到（claim.sh status 没给出 active / interrupted / free）" ;;
  esac
done

if [ "${#OPEN_SPECS[@]}" -gt 0 ]; then
  spec_parts=()
  for row in ${OPEN_SPECS[@]+"${OPEN_SPECS[@]}"}; do
    n=${row%%$'\t'*}
    title=${row#*$'\t'}
    state=$(claim_state "$n")
    spec_parts+=("#$n ${title}（claim：${state:-未知}）")
  done
  block "开放的规格（${#OPEN_SPECS[@]} 个）：$(join_by '；' ${spec_parts[@]+"${spec_parts[@]}"})"
fi
if [ "${#BLOCKING_TICKETS[@]}" -gt 0 ]; then
  block "开放的 ready-for-agent 票（${#BLOCKING_TICKETS[@]} 个）：$(join_by '；' ${BLOCKING_TICKETS[@]+"${BLOCKING_TICKETS[@]}"})"
fi

# ------------------------------------------------------------- version

# The commit that would be tagged: origin/<default branch> as read above. It
# is fetched again and compared after the self-tests, before the tag is written.
RELEASE_SHA=$REMOTE_SHA

NEXT_VERSION=
if [ -x "$COMPLETION_REPORT" ]; then
  if ! NEXT_VERSION=$(bash "$COMPLETION_REPORT" --next-version "$REPO_ROOT" 2>/dev/null); then
    NEXT_VERSION=
  fi
fi
if [ -z "$NEXT_VERSION" ]; then
  block '算不出版本号（completion-report.sh --next-version 没给出；最新 tag 不是 vX.Y.Z 或脚本不可用）'
elif git -C "$REPO_ROOT" rev-parse -q --verify "refs/tags/$NEXT_VERSION" >/dev/null 2>&1; then
  block "tag $NEXT_VERSION 已经存在，不发同名 tag"
fi

# The message the annotated tag would carry: `vX.Y.Z：<one line>`, the Specs
# merged on the first-parent line since the previous tag with their issue
# titles, or 零散提交. Sets MESSAGE, empty when it cannot be computed (no
# version, no tag to count from, no commit to tag). Computed here, before the
# self-tests, so that a blocked path — a --dry-run included — can report it.
compute_message() {
  local landed=() landed_parts=() n title summary
  MESSAGE=
  [ -n "$NEXT_VERSION" ] || return 0
  [ -n "$LATEST_TAG" ] && [ -n "$RELEASE_SHA" ] && [ -n "$DEFAULT_BRANCH" ] || return 0
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    landed+=("$n")
  done <<EOF
$(git -C "$REPO_ROOT" log --first-parent --format=%s "$LATEST_TAG..$RELEASE_SHA" 2>/dev/null |
  sed -nE -e "s/^Merge branch 'spec-([0-9]+)'.*/\1/p" -e 's/^Merge spec #([0-9]+).*/\1/p' |
  awk '!seen[$0]++')
EOF
  for n in ${landed[@]+"${landed[@]}"}; do
    title=$( (
      cd "$REPO_ROOT" && gh api "repos/{owner}/{repo}/issues/$n" --jq .title
    ) 2>/dev/null | tr '\t' ' ' | tr -d '\r\n' | sed 's/^ *//; s/ *$//' | cut -c1-80)
    if [ -n "$title" ]; then
      landed_parts+=("#$n $title")
    else
      landed_parts+=("#$n")
    fi
  done
  if [ "${#landed_parts[@]}" -gt 0 ]; then
    summary="规格 $(join_by '；' ${landed_parts[@]+"${landed_parts[@]}"}) 落地"
  else
    summary='零散提交'
  fi
  MESSAGE="${NEXT_VERSION}：${summary}（$DEFAULT_BRANCH 比 $LATEST_TAG 多 ${UNPUBLISHED:-?} 个提交）"
}

print_reasons() {
  say "⚠️ 不发布，挡住的原因（${#REASONS[@]} 条）："
  for reason in ${REASONS[@]+"${REASONS[@]}"}; do
    say "   - $reason"
  done
  # What it would have released, when that can be computed: the reason a
  # release is blocked may be all the reader wanted to know, the version is the
  # rest of the answer.
  if [ -n "$NEXT_VERSION" ]; then
    compute_message
    say "   会发布的版本：${NEXT_VERSION}（被挡住，没有打 tag）"
    if [ -n "$MESSAGE" ]; then
      say "   tag 说明：$MESSAGE"
    fi
  fi
}

print_notes() {
  if [ "${#NON_BLOCKING_TICKETS[@]}" -gt 0 ]; then
    say "   不挡发布的开票（${#NON_BLOCKING_TICKETS[@]} 个，等人做或等分诊）：$(join_by '；' ${NON_BLOCKING_TICKETS[@]+"${NON_BLOCKING_TICKETS[@]}"})"
  fi
}

if [ "${#REASONS[@]}" -gt 0 ]; then
  print_reasons
  print_notes
  say '   （已有挡住的原因，自测没有跑）'
  exit 1
fi

# ---------------------------------------------------------------- tests

# Other blockers are gone. In this skill's own repository the self-test list is
# checked first — an unreadable or empty list is a missing gate and blocks (票
# #112) — then the gate asks CI for a clearance. With a clearance the local run
# is skipped; otherwise it falls back to test-all.sh -j and says why. A managed
# repository keeps its .release-tests loop and never asks CI.
if [ "$IS_SKILL_REPO" = true ]; then
  ACTIVE_TESTS=()
  # Take the list and check how it went: a test-all.sh that errors, or prints
  # nothing, must block the release as a missing gate — an empty ACTIVE_TESTS
  # would otherwise be a gate that runs nothing (票 #112).
  skill_tests_out=
  skill_tests_rc=0
  skill_tests_out=$(skill_tests) || skill_tests_rc=$?
  if [ "$skill_tests_rc" -ne 0 ]; then
    block "自测清单取不到：scripts/test-all.sh --print-tests 退出码 ${skill_tests_rc}，发布门不运行空清单（票 #112）"
  else
    while IFS= read -r skill_test_line; do
      [ -n "$skill_test_line" ] || continue
      ACTIVE_TESTS+=("$skill_test_line")
    done <<< "$skill_tests_out"
    if [ "${#ACTIVE_TESTS[@]}" -eq 0 ]; then
      block "自测清单为空：scripts/test-all.sh --print-tests 没有列出任何测试，发布门不运行空清单（票 #112）"
    fi
  fi
  if [ "${#REASONS[@]}" -gt 0 ]; then
    print_reasons
    print_notes
    exit 1
  fi

  # The CI clearance decides whether the local list runs at all (票 #196).
  run_ci_clearance
  case "$CI_DECISION" in
    clear)
      say "   CI 放行：${CI_RUN_URL:-$CI_RUN_ID}"
      say "   ${CI_WINDOWS_REFERENCE}"
      ;;
    local)
      say '   本机自测：--local-tests 指定，不查 CI'
      run_local_tests
      ;;
    *)
      say "   退回本机自测：${CI_FALLBACK_REASON}"
      # Windows is a reference line on this path too: it never decides the
      # gate, but a reader should see its conclusion either way (票 #193 审查
      # Spec (c)3).
      [ -z "$CI_WINDOWS_REFERENCE" ] || say "   ${CI_WINDOWS_REFERENCE}"
      run_local_tests
      ;;
  esac
else
  # A managed repository's .release-tests: in file order, first failure stopping,
  # with neither the flash skip nor the design-session rerun — those belong to
  # the skill's own list and now live in test-all.sh. CI is never asked.
  ACTIVE_TESTS=(${MANAGED_TESTS[@]+"${MANAGED_TESTS[@]}"})
  TEST_SOURCE='仓库根的 .release-tests'
  # Created only now that the list is known: a run that stops because the list
  # could not be taken leaves no empty log directory behind (票 #112).
  TEST_LOG_DIR=$(mktemp -d "${TMPDIR:-/tmp}/implement-spec-split-release.XXXXXX")
  say "   自测 ${#ACTIVE_TESTS[@]} 项（${TEST_SOURCE}；日志在 ${TEST_LOG_DIR}；执行见 stderr）"
  # The claude-glm launcher exports DELEGATE_GUARD_DISABLE=1, with which
  # delegate-guard allows every write and its own test fails for that reason
  # alone (scripts/test-doctor.sh drops it the same way): off for the tests.
  run_test() { # log-file command... → the command's exit code, its output in the log
    local log=$1 rc=0
    shift
    ( cd "$REPO_ROOT" && env -u DELEGATE_GUARD_DISABLE "$@" ) > "$log" 2>&1 || rc=$?
    return "$rc"
  }
  test_index=0
  failed_test=
  failed_log=
  failed_rc=0
  for cmd in ${ACTIVE_TESTS[@]+"${ACTIVE_TESTS[@]}"}; do
    test_index=$((test_index + 1))
    log=$TEST_LOG_DIR/$(printf '%02d' "$test_index").log
    rc=0
    printf 'release.sh: 自测 %d/%d：%s\n' "$test_index" "${#ACTIVE_TESTS[@]}" "$cmd" >&2
    # `python3 …` runs as `python …` where that is the only name (Windows Git
    # Bash); the printed command keeps the list's spelling (票 #112).
    cmd_to_run=$(platform_python_command "$cmd")
    run_test "$log" $cmd_to_run || rc=$?
    if [ "$rc" -ne 0 ]; then
      failed_test=$cmd
      failed_log=$log
      failed_rc=$rc
      break
    fi
  done
  if [ -n "$failed_test" ]; then
    say "   自测失败：${failed_test}（退出码 ${failed_rc}；完整输出见 ${failed_log}），输出末尾："
    tail -n 15 "$failed_log" | sed 's/^/      /'
    block "自测失败：${failed_test}（退出码 ${failed_rc}）"
    print_reasons
    print_notes
    exit 1
  fi
  say "   自测 ${#ACTIVE_TESTS[@]} 项全部通过"
fi

# ----------------------------------------------------------------- tag

# The self-tests (or the CI wait) take a while: make sure origin/<default
# branch> is still the commit that was checked (and local still equals it)
# before tagging it.
if ! git -C "$REPO_ROOT" fetch --tags origin >/dev/null 2>&1; then
  block '自测之后 git fetch --tags origin 失败，无法确认 origin 的状态'
else
  now_remote=$(git -C "$REPO_ROOT" rev-parse -q --verify "refs/remotes/origin/$DEFAULT_BRANCH" 2>/dev/null || true)
  now_local=$(git -C "$REPO_ROOT" rev-parse -q --verify "refs/heads/$DEFAULT_BRANCH" 2>/dev/null || true)
  if [ "$now_remote" != "$RELEASE_SHA" ]; then
    block "检查期间 origin/$DEFAULT_BRANCH 又动了（$RELEASE_SHA → ${now_remote:-无}），没有发布，重跑一次"
  elif [ "$now_local" != "$RELEASE_SHA" ]; then
    block "检查期间本地 $DEFAULT_BRANCH 动了（$RELEASE_SHA → ${now_local:-无}），没有发布，重跑一次"
  elif [ "$(git -C "$REPO_ROOT" status --porcelain 2>/dev/null | wc -l | tr -d ' ')" -ne 0 ]; then
    block '检查期间工作区变脏了，没有发布，重跑一次'
  elif git -C "$REPO_ROOT" rev-parse -q --verify "refs/tags/$NEXT_VERSION" >/dev/null 2>&1; then
    block "检查期间有人推了 tag ${NEXT_VERSION}，不发同名 tag，重跑一次"
  fi
fi
if [ "${#REASONS[@]}" -gt 0 ]; then
  print_reasons
  print_notes
  exit 1
fi
compute_message
if [ -z "$MESSAGE" ]; then
  block 'tag 说明算不出来（版本号、上个 tag 或要打 tag 的提交缺了一项），没有发布'
  print_reasons
  print_notes
  exit 1
fi
say "   tag 说明：$MESSAGE"

if [ "$DRY_RUN" = true ]; then
  say "👉 会发布 ${NEXT_VERSION}（--dry-run：没有打 tag、没有推送）"
  print_notes
  exit 0
fi

if ! git -C "$REPO_ROOT" tag -a "$NEXT_VERSION" -m "$MESSAGE" "$RELEASE_SHA"; then
  say '⚠️ 不发布：打 tag 失败（见上一行 stderr），本地没有留下 tag'
  print_notes
  exit 1
fi
if ! push_out=$(git -C "$REPO_ROOT" push origin "refs/tags/$NEXT_VERSION" 2>&1); then
  git -C "$REPO_ROOT" tag -d "$NEXT_VERSION" >/dev/null 2>&1 || true
  say "⚠️ 不发布：推送 $NEXT_VERSION 失败，已删掉本地刚打的 tag，没有重试。推送输出："
  printf '%s\n' "$push_out" | sed 's/^/      /'
  exit 1
fi
say "✅ 已发布 ${NEXT_VERSION}：附注 tag 已推送到 origin（${MESSAGE}）"
print_notes
exit 0

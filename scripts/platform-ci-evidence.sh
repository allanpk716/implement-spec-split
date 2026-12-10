#!/usr/bin/env bash
# The pre-landing platform-CI evidence command (票 #262, 规格 #252).
#
# Given the current integration branch and the execution Ticket, it fast-forward
# pushes the integration branch (never main, never force, never a dirty tree),
# finds the push run for exactly this branch and commit, waits on it with a
# bounded poll (queued / in_progress / completed / cancelled), downloads the
# Windows result index and failing-suite logs, re-reads (or reuses) a main
# baseline, diffs it against the current index, and comments the full evidence
# on the Ticket. Both sides of the signature diff are re-normalized under the
# current rules before comparing, so a baseline frozen under an older rule set
# cannot read as a new failure. Each registered
# `平台 CI 失败特征：` line is re-normalized, only for the feature-hit
# comparison — it never enters the new-signature diff — so an old-rule
# literal still hits instead of reading as green (票 #253 拍板 A). It changes
# no code, pushes nothing but the integration branch, closes no Ticket and
# makes no release decision. Its verdict line carries
# `evidence_comments=<k>` (the Ticket's evidence-comment count) so the session
# reads the fix-round count as k − 1; a resumed Run that lands on the same run
# does not post its comment again, so the count never inflates (票 #264).
#
# Exit codes are the external contract:
#   0  evidence complete and the Ticket is green
#   1  evidence complete and the Ticket is red (reasons printed)
#   2  evidence unavailable — still queued/in_progress (status=waiting, re-run),
#      a missing artifact/index/log, a gh error, no exact run, a bad baseline,
#      a cancelled Windows job, or a rejected push
#   64 usage error (no repository side effects at all)
#
# The exit-2 line carries the parking category the session must act on
# (票 #264): `status=<...> category=transient|error reason=...`. The command
# decides it, so a flash session never matches Chinese reason text: a missing or
# expired artifact (a `gh api …/artifacts` pre-check before each download)
# and everything the Spec's closed category list calls `error` — a cancelled
# Windows job, a window that ended without the exact run, a bad/missing baseline,
# a missing result index or failure log — report `category=error`; a failed gh
# call (network/auth) reports `category=transient`. The three places where the
# session clears the state itself or a hand close is the way forward carry no
# category: `工作区不干净`, `不在该分支`, and `规格未启用` (the manual-close path).
# A still-running run reports `status=waiting` and no category: it is re-waited,
# not parked.
#
# A Ticket is red when, with complete evidence, any of: a declared
# `平台 CI 失败特征：<id>` line is still present in the current index; the
# current index carries a failure signature the baseline did not; or this run's
# Ubuntu or macOS job is not a success. Windows failing from another known
# family does not make the Ticket red — it only needs no registered feature hit,
# no new failure and green Ubuntu/macOS.
#
# Before pushing it reads the spec body itself: without a standalone line
# `平台 CI：Windows` it does not push and exits 2 (`规格未启用`); a Ticket with no
# `平台 CI 失败特征：` line exits 2 (`未登记本族失败特征`). The one exception is
# smoke mode (`--smoke`), which allows zero registrations and, only there, takes
# an explicit `--baseline <run-id>`; otherwise the baseline is the newest push
# run on the default branch whose Windows job completed and was not cancelled
# (tag runs, incomplete runs and cancelled Windows jobs are skipped).
#
# The bounded wait's real default matches CI's length (120 minutes, the
# workflow's Windows cap); a test shortens it through
# ISS_PLATFORM_CI_TIMEOUT_SECONDS / ISS_PLATFORM_CI_POLL_SECONDS, the same
# ISS_RELEASE_CI_* spelling release.sh uses. The index is read by inline node
# scripts (`index_records` / `check_run_record`); lib-json.sh's `json_get` reads
# a single JSON value and cannot read a line-by-line index.
set -u

HERE=$(cd "$(dirname "$0")" && pwd -P)
# shellcheck source=lib-git.sh
source "$HERE/lib-git.sh"
# The same normalize_failure_line test-all.sh writes with, so the frozen baseline
# signatures can be re-normalized under the current rules before the diff
# (票 #253 拍板 A). It takes the repository root as its first argument;
# renormalize_sigs passes REPO.
# shellcheck source=lib-failure-signature.sh
source "$HERE/lib-failure-signature.sh"

PROG=platform-ci-evidence.sh
EVIDENCE_ARTIFACT='test-evidence-windows-latest'
WINDOWS_JOB='self-tests (windows-latest)'
LINUX_JOB='self-tests (ubuntu-latest)'
MACOS_JOB='self-tests (macos-latest)'

usage() {
  cat <<'USAGE'
Usage: platform-ci-evidence.sh --branch <spec-branch> --ticket <n> [--repo <dir>] [--smoke] [--baseline <run-id>]

Pushes the integration branch fast-forward, waits on the test.yml push run for
exactly that branch and commit, downloads the Windows result index
(test-evidence-windows-latest), diffs it against a main baseline and comments
the evidence on the execution Ticket.

  --branch <name>    the current integration branch (spec-<n>); main is refused
  --ticket <n>       the execution Ticket to read features from and comment on
  --repo <dir>       the worktree to operate in (default: the current directory)
  --smoke            smoke mode: zero failure features allowed, and --baseline
                     may name an explicit baseline run
  --baseline <id>    smoke-only explicit baseline run id (default: re-query main)

Exit 0 evidence complete and green; 1 evidence complete and red; 2 evidence
unavailable — status=waiting when a run is still queued/in_progress, otherwise a
category=transient|error field names the parking category (the session-fixed
reasons and 规格未启用 carry none); 64 usage.
USAGE
}

usage_error() {
  printf '%s: %s\n' "$PROG" "$1" >&2
  usage >&2
  exit 64
}

info() { printf '%s: %s\n' "$PROG" "$1"; }

# unavailable <reason> [category] [status]: exit 2 with a machine-readable
# status line. category is transient|error (the Spec's parking category) and is
# left out where the session fixes the state itself or a hand close is the
# way forward; status is only `waiting` for a run still queued/in_progress at
# the deadline, and a waiting line carries no category.
unavailable() {
  local catg=${2:-} status=${3:-unavailable} fields
  fields="status=$status"
  [ -n "$catg" ] && fields="$fields category=$catg"
  printf '%s: %s reason=%s\n' "$PROG" "$fields" "$1"
  exit 2
}

utc_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# --- the per-suite result index reader --------------------------------------
# results.jsonl has one {"type":"suite",...} line per suite (票 #261). Emit a
# small TSV the shell can read:
#   S<TAB>index<TAB>result<TAB>command<TAB>skip_reason
#   F<TAB>command<TAB>failure-signature
#   K<TAB>command<TAB>skip-line
#   L<TAB>command<TAB>evidence-log-path (FAIL suites only)
#
# The index is read fail-closed (票 #264 审查 Spec (c)1): a line that does not
# parse, an index with no suite line at all, or a FAIL suite with neither a
# failure_signatures element nor a scalar failure_signature exits nonzero with a
# one-line diagnostic on stderr. A FAIL whose list is empty but whose scalar is
# set (a suite with no recognisable failure line) reads the scalar as the list's
# one element, so that real index shape is complete, never unavailable. The caller turns
# that into an unavailable `error`. Silently dropping such a line would let a
# suite — and its failure signature — vanish from the diff, so a red could read
# as green.
index_records() { # <results.jsonl> -> TSV; exits 3 bad line / 4 no suites / 5 FAIL without signature
  node - "$1" <<'NODE'
const fs = require('fs');
const file = process.argv[2];
let text;
try { text = fs.readFileSync(file, 'utf8'); } catch (e) {
  process.stderr.write('读不到 ' + file + '：' + e.message + '\n');
  process.exit(3);
}
const clean = (v) => String(v == null ? '' : v).replace(/[\t\r\n]+/g, ' ');
const out = [];
let suites = 0;
let lineno = 0;
for (const line of text.split('\n')) {
  lineno += 1;
  if (!line.trim()) continue;
  let o;
  try { o = JSON.parse(line); } catch (e) {
    process.stderr.write('第 ' + lineno + ' 行不是合法 JSON: ' + e.message + '\n');
    process.exit(3);
  }
  if (o.type !== 'suite') continue;
  suites += 1;
  let sigs = Array.isArray(o.failure_signatures) ? o.failure_signatures : [];
  if (o.result === 'FAIL' && sigs.length === 0) {
    // A suite whose log had no recognisable failure line keeps its synthetic
    // identity in the scalar `failure_signature` and leaves the list empty
    // (scripts/test-all.sh, "a failure can never drop"). Read that single value
    // as the list's one element so the FAIL still enters the diff instead of
    // making the whole index look incomplete (规格 #252 失败断言标识).
    const scalar = o.failure_signature;
    if (typeof scalar === 'string' && scalar.length > 0) {
      sigs = [scalar];
    } else {
      process.stderr.write('第 ' + lineno + ' 行 FAIL 套件没有 failure_signatures\n');
      process.exit(5);
    }
  }
  out.push(['S', o.index == null ? '' : o.index, o.result == null ? '' : o.result,
    clean(o.command), clean(o.skip_reason == null ? '' : o.skip_reason)].join('\t'));
  for (const sig of sigs) out.push(['F', clean(o.command), clean(sig)].join('\t'));
  for (const sk of (o.skips || [])) out.push(['K', clean(o.command), clean(sk)].join('\t'));
  if (o.result === 'FAIL') {
    for (const lp of (o.evidence_logs || [])) out.push(['L', clean(o.command), clean(lp)].join('\t'));
  }
}
if (suites === 0) {
  process.stderr.write('结果索引没有一条 suite 行\n');
  process.exit(4);
}
process.stdout.write(out.join('\n') + '\n');
NODE
}

# The run record must exist and say the run finished: status `completed` and
# `incomplete` false. A run that died after creating the index but before its
# first suite ended leaves a zero-row index with a running record; treating
# that as complete evidence would read as zero failures (票 #264 审查 Spec (c)1).
check_run_record() { # <run.json> <label>
  local f=$1 label=$2
  [ -f "$f" ] || unavailable "${label}缺少 run.json，证据不可得" error
  if ! node - "$f" <<'NODE'
const fs = require('fs');
let o;
try { o = JSON.parse(fs.readFileSync(process.argv[2], 'utf8')); } catch { process.exit(1); }
if (o.status !== 'completed' || o.incomplete !== false) process.exit(1);
NODE
  then
    unavailable "${label}的 run.json 未完成（status=completed、incomplete=false 才算完整），证据不可得" error
  fi
}

extract_index() { # <results> <sigs-out> <skips-out> <suites-out> <logs-out>
  local results=$1 sigs=$2 skips=$3 suites=$4 logsout=$5 kind a b c d raw rc
  raw=$(index_records "$results" 2>"$ART_ROOT/index.read.err")
  rc=$?
  if [ "$rc" -ne 0 ]; then
    unavailable "结果索引不完整：$(tr '\n' ' ' < "$ART_ROOT/index.read.err" | sed 's/[[:space:]]*$//')，证据不可得" error
  fi
  : > "$sigs"; : > "$skips"; : > "$suites"; : > "$logsout"
  while IFS=$'\t' read -r kind a b c d; do
    case "$kind" in
      S) printf '%s\t%s\t%s\t%s\n' "$a" "$b" "$c" "$d" >> "$suites" ;;
      F) printf '%s\n' "$b" >> "$sigs" ;;
      K) printf '%s\n' "$b" >> "$skips" ;;
      L) printf '%s\n' "$b" >> "$logsout" ;;
    esac
  done <<EOF
$raw
EOF
}

# Re-normalize a signature file with the current normalize_failure_line before
# the diff (票 #253 拍板 A). A baseline run froze its signatures under whatever
# rules ran then; without this, a rule change (an added `ls -l` date or timestamp
# directory-name rule) makes the same assertion's two sides disagree forever and
# read as a new failure. normalize_failure_line is idempotent, so applying it to
# the current side too is harmless and makes the comparison independent of which
# revision generated each index. Empty lines are dropped; the caller sorts and
# dedups.
renormalize_sigs() { # <sigs-file>
  local f=$1 line tmp=$1.renorm
  [ -f "$f" ] || return 0
  : > "$tmp"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    normalize_failure_line "$REPO" "$line"
    printf '\n'
  done < "$f" > "$tmp"
  mv "$tmp" "$f"
}

# --- arguments ---------------------------------------------------------------
BRANCH_ARG=
TICKET=
SMOKE=false
BASELINE_OVERRIDE=
REPO_ARG=.
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --branch) [ $# -ge 2 ] || usage_error "--branch requires a branch name"; BRANCH_ARG=$2; shift 2 ;;
    --ticket) [ $# -ge 2 ] || usage_error "--ticket requires an issue number"; TICKET=$2; shift 2 ;;
    --repo) [ $# -ge 2 ] || usage_error "--repo requires a directory"; REPO_ARG=$2; shift 2 ;;
    --smoke) SMOKE=true; shift ;;
    --baseline) [ $# -ge 2 ] || usage_error "--baseline requires a run id"; BASELINE_OVERRIDE=$2; shift 2 ;;
    -*) usage_error "unknown option: $1" ;;
    *) usage_error "unexpected argument: $1" ;;
  esac
done

[ -n "$BRANCH_ARG" ] || usage_error "--branch is required"
[ -n "$TICKET" ] || usage_error "--ticket is required"
case "$TICKET" in
  ''|*[!0-9]*) usage_error "--ticket must be an issue number: $TICKET" ;;
esac
[ "$TICKET" -gt 0 ] 2>/dev/null || usage_error "--ticket must be a positive issue number: $TICKET"
if [ -n "$BASELINE_OVERRIDE" ]; then
  [ "$SMOKE" = true ] || usage_error "--baseline is only valid with --smoke"
  case "$BASELINE_OVERRIDE" in
    *[!0-9]*) usage_error "--baseline must be a run id: $BASELINE_OVERRIDE" ;;
  esac
fi

REPO=$(git -C "$REPO_ARG" rev-parse --show-toplevel 2>/dev/null) ||
  usage_error "not a git repository: $REPO_ARG"

git_default_branch "$REPO"
DEFAULT_BRANCH=${GIT_DEFAULT_BRANCH:-main}

# --- push safety: never main, only a spec-<n> integration branch -------------
if [ "$BRANCH_ARG" = "$DEFAULT_BRANCH" ] || [ "$BRANCH_ARG" = main ] || [ "$BRANCH_ARG" = master ]; then
  unavailable "拒绝推送 ${BRANCH_ARG}：只能推 spec-<n> 集成分支" error
fi
if ! printf '%s' "$BRANCH_ARG" | grep -Eq '^spec-[1-9][0-9]*$'; then
  usage_error "--branch must be a spec-<n> integration branch: $BRANCH_ARG"
fi
SPEC_NUMBER=${BRANCH_ARG#spec-}

CURRENT_BRANCH=$(git -C "$REPO" symbolic-ref --quiet --short HEAD 2>/dev/null || true)
[ "$CURRENT_BRANCH" = "$BRANCH_ARG" ] ||
  unavailable "当前工作区在 ${CURRENT_BRANCH:-游离 HEAD}，不在 $BRANCH_ARG"

DIRTY=$(git -C "$REPO" status --porcelain 2>/dev/null | wc -l | tr -d ' ')
[ "$DIRTY" = 0 ] || unavailable "工作区不干净，拒绝推送"

command -v node >/dev/null 2>&1 || unavailable "node 不可用，读不了结果索引" error

SHA=$(git -C "$REPO" rev-parse HEAD 2>/dev/null) || unavailable "取不到当前提交" error

# --- pre-push self-checks (read the spec body and the Ticket body) -----------
spec_body=$( cd "$REPO" && gh issue view "$SPEC_NUMBER" --json body --jq .body 2>/dev/null ) ||
  unavailable "规格 #$SPEC_NUMBER 正文不可读，证据不可得" transient
if ! printf '%s\n' "$spec_body" | tr -d '\r' | grep -Fxq -- '平台 CI：Windows'; then
  unavailable "规格未启用：#$SPEC_NUMBER 正文没有独立一行 平台 CI：Windows"
fi

ticket_body=$( cd "$REPO" && gh issue view "$TICKET" --json body --jq .body 2>/dev/null ) ||
  unavailable "执行票 #$TICKET 正文不可读，证据不可得" transient
# One registered feature per line, each stripped of leading/trailing whitespace
# and blank lines dropped: a `平台 CI 失败特征：` line whose value is only
# whitespace registers nothing, so the zero-registration gate below still names
# it (instead of a value that no failure line could ever match, 票 #264 审查
# Spec (c)10).
FEATURES=$(printf '%s\n' "$ticket_body" | tr -d '\r' |
  sed -n 's/^平台 CI 失败特征：//p' |
  sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' |
  awk 'NF')
if [ -z "$FEATURES" ] && [ "$SMOKE" != true ]; then
  unavailable "未登记本族失败特征：执行票 #$TICKET 没有 平台 CI 失败特征： 行" error
fi

# --- fast-forward push (plain push, one ref, no retry elsewhere) -------------
if ! push_out=$( cd "$REPO" && git push origin "HEAD:refs/heads/$BRANCH_ARG" 2>&1 ); then
  unavailable "推送集成分支失败/被拒：$(printf '%s' "$push_out" | tail -n 1)" error
fi
info "pushed $BRANCH_ARG@$SHA"

# --- bounded wait for the exact run ------------------------------------------
TIMEOUT_SECONDS=${ISS_PLATFORM_CI_TIMEOUT_SECONDS:-7200}
case "$TIMEOUT_SECONDS" in ''|*[!0-9]*) TIMEOUT_SECONDS=7200 ;; esac
[ "$TIMEOUT_SECONDS" -ge 1 ] 2>/dev/null || TIMEOUT_SECONDS=1
POLL_SECONDS=${ISS_PLATFORM_CI_POLL_SECONDS:-30}
case "$POLL_SECONDS" in ''|*[!0-9]*) POLL_SECONDS=30 ;; esac
[ "$POLL_SECONDS" -ge 1 ] 2>/dev/null || POLL_SECONDS=1

# The one `gh run view` shape the command asks for: status, conclusion, head SHA,
# and the jobs as name<TAB>status<TAB>conclusion<TAB>databaseId lines. One jq
# program, one helper, so every view (current run, each baseline candidate, a
# reused baseline) asks the same question. The job id is the fourth field: the
# evidence comment links each job as `<run URL>/job/<id>` (规格 #252 US3).
RUN_VIEW_JQ='(.status), (.conclusion // ""), (.headSha // ""), (.jobs[] | [.name, .status, .conclusion, (.databaseId // 0)] | @tsv)'
run_view() { # <run-id> -> the view text; nonzero when gh fails
  ( cd "$REPO" && gh run view "$1" --json status,conclusion,headSha,jobs --jq "$RUN_VIEW_JQ" 2>/dev/null )
}

# The Windows job line of a view as `status<TAB>conclusion`, empty when absent.
windows_job_of() { # <view-text>
  printf '%s\n' "$1" | sed -n '4,$p' | awk -F'\t' -v n="$WINDOWS_JOB" '$1 == n { print $2 "\t" $3; exit }'
}

# Why a baseline view is not usable: empty output when it is (its Windows job is
# present, completed and not cancelled — a red Windows job is still a valid
# baseline), else the first failing check's reason. One function so the
# selection filter and the explicit/reused park check cannot drift.
baseline_problem() { # <view-text> -> reason text; nonzero when unusable
  local win ws wconc
  win=$(windows_job_of "$1")
  [ -n "$win" ] || { printf '没有 Windows job'; return 1; }
  ws=${win%%$'\t'*}; wconc=${win#*$'\t'}
  [ "$ws" = completed ] || { printf '的 Windows job 未完成：%s' "$ws"; return 1; }
  [ "$wconc" != cancelled ] || { printf '的 Windows job 取消'; return 1; }
  return 0
}

# The selection filter only needs a yes/no answer.
baseline_view_ok() { # <view-text>
  baseline_problem "$1" >/dev/null 2>&1
}

# The explicit and reused baseline paths cannot skip a bad baseline: they name
# it as evidence unavailable, with the first failing check's reason.
baseline_check_or_unavailable() { # <label> <view-text>
  local label=$1 reason
  if ! reason=$(baseline_problem "$2"); then
    unavailable "$label $reason" error
  fi
}

deadline=$(( $(date +%s) + TIMEOUT_SECONDS ))
RUN_ID=
RUN_URL=
RUN_STATUS=
while :; do
  if [ -z "$RUN_ID" ]; then
    if ! list=$( cd "$REPO" && gh run list --workflow test.yml --branch "$BRANCH_ARG" --commit "$SHA" --event push --limit 1 --json databaseId,status,url,headSha,headBranch --jq 'if length == 0 then empty else .[0] | [.databaseId, .status, .url, .headSha, .headBranch] | @tsv end' 2>/dev/null ); then
      unavailable "gh 调用失败（gh run list 出错），证据不可得" transient
    fi
    if [ -n "$list" ]; then
      rid=$(printf '%s\n' "$list" | awk -F'\t' '{ print $1 }')
      rstatus=$(printf '%s\n' "$list" | awk -F'\t' '{ print $2 }')
      rurl=$(printf '%s\n' "$list" | awk -F'\t' '{ print $3 }')
      rsha=$(printf '%s\n' "$list" | awk -F'\t' '{ print $4 }')
      rbranch=$(printf '%s\n' "$list" | awk -F'\t' '{ print $5 }')
      if [ -n "$rid" ] && [ "$rsha" = "$SHA" ] && [ "$rbranch" = "$BRANCH_ARG" ]; then
        RUN_ID=$rid; RUN_URL=$rurl; RUN_STATUS=$rstatus
      fi
    fi
  fi
  if [ -z "$RUN_ID" ]; then
    now=$(date +%s)
    [ "$now" -lt "$deadline" ] || unavailable "等待窗口内找不到精确 run（$BRANCH_ARG 上 $SHA 的 push run）" error
    sleep "$POLL_SECONDS"
    continue
  fi
  if ! view=$(run_view "$RUN_ID"); then
    unavailable "gh 调用失败（gh run view $RUN_ID 出错），证据不可得" transient
  fi
  RUN_STATUS=$(printf '%s\n' "$view" | sed -n '1p')
  JOBS_TSV=$(printf '%s\n' "$view" | sed -n '4,$p')
  case "$RUN_STATUS" in
    completed) break ;;
    queued|in_progress|waiting|requested|pending)
      now=$(date +%s)
      [ "$now" -lt "$deadline" ] || unavailable "run $RUN_ID 仍在 ${RUN_STATUS}（等待超时 ${TIMEOUT_SECONDS} 秒）" "" waiting
      sleep "$POLL_SECONDS"
      ;;
    *)
      # An unknown status (e.g. `action_required`, which needs a human to
      # approve the run) is not a normal wait: re-hanging forever would never
      # resolve it, so at the window's end it parks with `error` instead of
      # `waiting` (票 #264 取舍 6A).
      now=$(date +%s)
      [ "$now" -lt "$deadline" ] || unavailable "run $RUN_ID 处于非等待状态：${RUN_STATUS}（等待超时 ${TIMEOUT_SECONDS} 秒），证据不可得" error
      sleep "$POLL_SECONDS"
      ;;
  esac
done

job_field() { # <name> <field 2|3> -> status/conclusion, empty when missing
  local name=$1 field=$2
  printf '%s\n' "$JOBS_TSV" | awk -F'\t' -v n="$name" -v f="$field" '$1 == n { print $f; exit }'
}

# The Windows job: must be completed and not cancelled, or the evidence is
# unavailable (a cancelled Windows job is never red).
WIN_STATUS=$(job_field "$WINDOWS_JOB" 2)
WIN_CONCLUSION=$(job_field "$WINDOWS_JOB" 3)
[ -n "$WIN_STATUS" ] || unavailable "Windows job 缺失，证据不可得" error
[ "$WIN_STATUS" = completed ] || unavailable "Windows job 未完成：${WIN_STATUS}，证据不可得" error
[ "$WIN_CONCLUSION" != cancelled ] || unavailable "Windows job 取消，证据不可得" error

# Ubuntu / macOS: not a success (including cancelled) makes the Ticket red.
RED_REASONS=
add_red() { if [ -z "$RED_REASONS" ]; then RED_REASONS=$1; else RED_REASONS="$RED_REASONS
$1"; fi; }
for required in "$LINUX_JOB" "$MACOS_JOB"; do
  st=$(job_field "$required" 2)
  cc=$(job_field "$required" 3)
  if [ -z "$st" ]; then
    # A missing Ubuntu/macOS job cannot judge "not a success": it is evidence
    # unavailable (exit 2, error), like a missing Windows job, not the Ticket's
    # red — a fix role can change nothing about it (票 #264 取舍 4A).
    unavailable "$required 缺失，证据不可得" error
  elif [ "$st" != completed ] || [ "$cc" != success ]; then
    add_red "$required 非成功：${st}/${cc:-无结论}"
  fi
done

# --- download the Windows index and failing-suite logs -----------------------
ART_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/platform-ci-evidence.XXXXXX")
cleanup() { rm -rf "$ART_ROOT"; }
trap cleanup EXIT

# artifact_precheck <run-id> <missing-reason>: query the run's artifact list
# before downloading. A run whose artifact is absent or expired is the Spec's
# `error` (产物缺失); a failed gh call is `transient` — the two causes a failed
# `gh run download` alone cannot tell apart (票 #264).
#
# The list comes from the REST endpoint `repos/{owner}/{repo}/actions/runs/<id>/
# artifacts`, not `gh run view --json artifacts`: the real `gh` (2.103.0) has no
# `artifacts` field on `run view` and answers `Unknown JSON field`, so every real
# push used to park as `transient` before any verdict (票 #265 冒烟). The
# `{owner}/{repo}` placeholders are gh's supported form (the same shape
# completion-report.sh and release.sh use); gh resolves them from the repository
# it runs in, whose origin `git remote get-url origin` names.
artifact_precheck() {
  local names
  names=$( cd "$REPO" && gh api --paginate "repos/{owner}/{repo}/actions/runs/$1/artifacts" \
    --jq '.artifacts[] | select((.expired // false) | not) | .name' 2>/dev/null ) ||
    unavailable "gh 调用失败（gh api 产物列表 $1 出错），证据不可得" transient
  printf '%s\n' "$names" | grep -Fxq -- "$EVIDENCE_ARTIFACT" && return 0
  unavailable "$2" error
}

ARTIFACT=$ART_ROOT/windows
artifact_precheck "$RUN_ID" "Windows 产物缺失或已过期（${EVIDENCE_ARTIFACT}），证据不可得"
if ! ( cd "$REPO" && gh run download "$RUN_ID" -n "$EVIDENCE_ARTIFACT" -D "$ARTIFACT" >/dev/null 2>&1 ); then
  unavailable "Windows 产物下载失败（${EVIDENCE_ARTIFACT}），证据不可得" transient
fi
RESULTS=$ARTIFACT/results.jsonl
[ -f "$RESULTS" ] || unavailable "结果索引缺失（results.jsonl），证据不可得" error
check_run_record "$ARTIFACT/run.json" "结果索引"

CUR_SIGS=$ART_ROOT/current.sigs
CUR_SKIPS=$ART_ROOT/current.skips
CUR_SUITES=$ART_ROOT/current.suites
CUR_LOGS=$ART_ROOT/current.logs
extract_index "$RESULTS" "$CUR_SIGS" "$CUR_SKIPS" "$CUR_SUITES" "$CUR_LOGS"
while IFS= read -r lp; do
  [ -n "$lp" ] || continue
  case "$lp" in
    /*) [ -f "$lp" ] || unavailable "失败日志缺失：${lp}，证据不可得" error ;;
    *) [ -f "$ARTIFACT/$lp" ] || unavailable "失败日志缺失：${lp}，证据不可得" error ;;
  esac
done <<EOF
$(cat "$CUR_LOGS")
EOF

# --- baseline: re-query the newest qualifying main push run (or explicit) ----
BASELINE_ID=
BASELINE_SHA=
select_baseline() {
  if [ -n "$BASELINE_OVERRIDE" ]; then
    local id=$BASELINE_OVERRIDE bview hsha
    bview=$(run_view "$id") || unavailable "基线 run $id 不可读（gh 调用失败）" transient
    baseline_check_or_unavailable "基线 run $id" "$bview"
    hsha=$(printf '%s\n' "$bview" | sed -n '3p')
    BASELINE_ID=$id; BASELINE_SHA=$hsha
    return 0
  fi
  local list id sha branch status conclusion url bview reuse_info rid rsha rview
  # Reuse the baseline this Ticket already recorded on a prior evidence comment
  # (each run is stateless; the comment is where the run id and SHA persist). A
  # first round has none, so it re-queries main below.
  reuse_info=$(printf '%s\n' "$TICKET_COMMENTS" | awk -F'（' '/^- 基线 run：/ { id=$1; sub(/^- 基线 run：/, "", id); sha=$2; sub(/）.*/, "", sha); print id "\t" sha; exit }')
  if [ -n "$reuse_info" ]; then
    rid=${reuse_info%%$'\t'*}
    rsha=${reuse_info#*$'\t'}
    if [ -n "$rid" ]; then
      rview=$(run_view "$rid") || unavailable "复用的基线 run $rid 不可读（gh 调用失败）" transient
      baseline_check_or_unavailable "复用的基线 run $rid" "$rview"
      BASELINE_ID=$rid; BASELINE_SHA=$rsha
      return 0
    fi
  fi
  if ! list=$( cd "$REPO" && gh run list --workflow test.yml --branch "$DEFAULT_BRANCH" --event push --limit 20 --json databaseId,headSha,headBranch,status,conclusion,url --jq '.[] | [.databaseId, .headSha, .headBranch, .status, .conclusion, .url] | @tsv' 2>/dev/null ); then
    unavailable "gh 调用失败（gh run list 基线查询出错），证据不可得" transient
  fi
  while IFS=$'\t' read -r id sha branch status conclusion url; do
    [ -n "$id" ] || continue
    [ "$branch" = "$DEFAULT_BRANCH" ] || continue
    [ "$status" = completed ] || continue
    # A gh failure on a candidate is a gh failure, not "this candidate does not
    # qualify": skipping it would silently fall back to an older baseline (the
    # spec wants the newest) or misreport "no qualifying baseline" as error. Park
    # transient instead (规格 #252: gh 失败停 transient; 票 #264 审查 Spec (c)3).
    bview=$(run_view "$id") || unavailable "基线候选 run $id 不可读（gh 调用失败），证据不可得" transient
    baseline_view_ok "$bview" || continue
    BASELINE_ID=$id; BASELINE_SHA=$sha
    return 0
  done <<EOF
$list
EOF
  unavailable "找不到合格的 main 基线 run（Windows job 已完成的 push run），证据不可得" error
}

# The Ticket's comments, read once: the baseline this Ticket already recorded
# lives here, and so does the evidence comment count the session reads its fix
# rounds off (轮数 = evidence_comments − 1; the first red comment is not a
# round). A gh failure here is transient, like any other gh failure.
TICKET_COMMENTS=$( cd "$REPO" && gh issue view "$TICKET" --json comments --jq '.comments[].body' 2>/dev/null ) ||
  unavailable "执行票 #$TICKET 评论不可读（gh 调用失败），证据不可得" transient
select_baseline

BASE_ARTIFACT=$ART_ROOT/baseline
artifact_precheck "$BASELINE_ID" "基线结果索引缺失（基线 run $BASELINE_ID 无 Windows 产物或已过期），证据不可得"
if ! ( cd "$REPO" && gh run download "$BASELINE_ID" -n "$EVIDENCE_ARTIFACT" -D "$BASE_ARTIFACT" >/dev/null 2>&1 ); then
  unavailable "基线结果索引缺失（基线 run $BASELINE_ID 的产物下载失败），证据不可得" transient
fi
BASE_RESULTS=$BASE_ARTIFACT/results.jsonl
[ -f "$BASE_RESULTS" ] || unavailable "基线结果索引缺失（results.jsonl），证据不可得" error
check_run_record "$BASE_ARTIFACT/run.json" "基线结果索引"
BASE_SIGS=$ART_ROOT/baseline.sigs
BASE_SKIPS=$ART_ROOT/baseline.skips
BASE_SUITES=$ART_ROOT/baseline.suites
BASE_LOGS=$ART_ROOT/baseline.logs
extract_index "$BASE_RESULTS" "$BASE_SIGS" "$BASE_SKIPS" "$BASE_SUITES" "$BASE_LOGS"

# Bring both sides under the current normalization rules before the diff, so a
# baseline frozen with an older rule set cannot disagree with the current run on
# an assertion that never changed (票 #253 拍板 A). The frozen baseline run is
# not replaced: select_baseline reuses the run id that the --ticket's own
# evidence comment recorded (a first round has none, so it queries main), and
# re-normalizing both sides before comparing is equivalent to re-baselining for
# this new-failure diff. The known-failure set therefore stays at the baseline
# the ticket recorded — older than main, which has moved on — a known
# limitation, not a re-baseline.
renormalize_sigs "$BASE_SIGS"
renormalize_sigs "$CUR_SIGS"

# --- red judgement -----------------------------------------------------------
# A registered feature is copied verbatim from the baseline run's
# failure_signatures (SKILL.md), so a line registered under an older rule set can
# carry a raw `ls -l` date or timestamp directory name. Compare each one under
# the same current rules the current signatures were re-normalized with, or a
# still-failing assertion with a timestamp would never hit. The evidence comment
# and red_reason still report the ticket's original text, never the normalized
# form (票 #253 拍板 A / 审查 S1).
FEATURE_HITS=
if [ -n "$FEATURES" ]; then
  while IFS= read -r feat; do
    [ -n "$feat" ] || continue
    feat_norm=$(normalize_failure_line "$REPO" "$feat")
    if grep -Fxq -- "$feat_norm" "$CUR_SIGS"; then
      [ -n "$FEATURE_HITS" ] && FEATURE_HITS="$FEATURE_HITS
$feat" || FEATURE_HITS=$feat
      add_red "登记失败特征仍命中：$feat"
    fi
  done <<EOF
$FEATURES
EOF
fi

NEW_SIGS=$(comm -23 <(LC_ALL=C sort -u "$CUR_SIGS") <(LC_ALL=C sort -u "$BASE_SIGS") 2>/dev/null || true)
NEW_FAILURES=
if [ -n "$NEW_SIGS" ]; then
  while IFS= read -r sig; do
    [ -n "$sig" ] || continue
    [ -n "$NEW_FAILURES" ] && NEW_FAILURES="$NEW_FAILURES
$sig" || NEW_FAILURES=$sig
    add_red "基线外新增失败：$sig"
  done <<EOF
$NEW_SIGS
EOF
fi

NEW_SKIPS=$(comm -23 <(LC_ALL=C sort -u "$CUR_SKIPS") <(LC_ALL=C sort -u "$BASE_SKIPS") 2>/dev/null || true)

if [ -n "$RED_REASONS" ]; then
  VERDICT=red
  EXIT_CODE=1
else
  VERDICT=green
  EXIT_CODE=0
fi

# --- evidence comment on the execution Ticket --------------------------------
COMMENT_FILE=$ART_ROOT/comment.md
{
  printf '## 平台 CI 证据（执行票 #%s）\n\n' "$TICKET"
  printf -- '- 集成分支：%s\n' "$BRANCH_ARG"
  printf -- '- 提交：%s\n' "$SHA"
  printf -- '- run：%s（%s）\n' "$RUN_ID" "$RUN_URL"
  printf -- '- Windows job：%s / %s（%s/job/%s）\n' "$WIN_STATUS" "$WIN_CONCLUSION" "$RUN_URL" "$(job_field "$WINDOWS_JOB" 4)"
  printf -- '- Ubuntu job：%s / %s（%s/job/%s）\n' "$(job_field "$LINUX_JOB" 2)" "$(job_field "$LINUX_JOB" 3)" "$RUN_URL" "$(job_field "$LINUX_JOB" 4)"
  printf -- '- macOS job：%s / %s（%s/job/%s）\n' "$(job_field "$MACOS_JOB" 2)" "$(job_field "$MACOS_JOB" 3)" "$RUN_URL" "$(job_field "$MACOS_JOB" 4)"
  printf -- '- 三态结论：%s（退出码 %s）\n' "$VERDICT" "$EXIT_CODE"
  printf -- '- 证据时间：%s\n\n' "$(utc_now)"
  printf '### 基线\n'
  printf -- '- 基线 run：%s（%s）\n' "$BASELINE_ID" "${BASELINE_SHA:-未知}"
  if [ -n "$NEW_FAILURES" ]; then
    printf -- '- 基线外新增失败断言：\n'
    printf '%s\n' "$NEW_FAILURES" | while IFS= read -r s; do [ -n "$s" ] && printf '  - %s\n' "$s"; done
  else
    printf -- '- 基线外新增失败断言：无\n'
  fi
  if [ -n "$NEW_SKIPS" ]; then
    printf -- '- 基线外新增 SKIP：\n'
    printf '%s\n' "$NEW_SKIPS" | while IFS= read -r s; do [ -n "$s" ] && printf '  - %s\n' "$s"; done
  else
    printf -- '- 基线外新增 SKIP：无\n'
  fi
  printf '\n### 失败特征命中\n'
  if [ -n "$FEATURE_HITS" ]; then
    printf '%s\n' "$FEATURE_HITS" | while IFS= read -r s; do [ -n "$s" ] && printf -- '- %s\n' "$s"; done
  else
    printf -- '- 无\n'
  fi
  printf '\n### 逐套件结果\n'
  while IFS=$'\t' read -r idx res cmd skre; do
    [ -n "$idx" ] || continue
    if [ "$res" = SKIP ]; then
      printf '[%s] SKIP  %s（SKIP 理由：%s）\n' "$idx" "$cmd" "${skre:-无}"
    else
      printf '[%s] %s  %s\n' "$idx" "$res" "$cmd"
    fi
  done <<EOF
$(cat "$CUR_SUITES")
EOF
  printf '\n### 失败日志产物\n'
  printf -- '- 产物名：%s\n' "$EVIDENCE_ARTIFACT"
  printf -- '- 链接：%s\n' "$RUN_URL"
  printf '（完整失败日志在 CI 产物里，票面只链接不粘贴。）\n'
} > "$COMMENT_FILE"

# Comment idempotency (票 #264 取舍 3A): a resumed Run reruns the command for
# the same run, and re-posting the same evidence would inflate the fix-round
# count. Count the Ticket's evidence comments (its header line, one per
# comment) and skip the post when the latest one already names this run; the
# status line still carries evidence_comments so the session never counts by
# hand. A post makes the count one higher; a skip leaves it as read.
EVIDENCE_HEADER="## 平台 CI 证据（执行票 #${TICKET}）"
# Anchor each header to a whole line (`-Fxc`: fixed string, whole line): a
# comment that quotes the header inside its own text (e.g. a ticket that
# references an evidence comment) must not add a round (票 #264 审查 次要;
# `- run：` below is anchored the same way).
EVIDENCE_COMMENTS=$(printf '%s\n' "$TICKET_COMMENTS" | grep -Fxc -- "$EVIDENCE_HEADER" || true)
[ -n "$EVIDENCE_COMMENTS" ] || EVIDENCE_COMMENTS=0
LAST_EVIDENCE_RUN=$(printf '%s\n' "$TICKET_COMMENTS" | awk -F'：' '/^- run：/ { v=$2; sub(/（.*/, "", v); sub(/[[:space:]]+$/, "", v); last=v } END { print last }')
if [ "$LAST_EVIDENCE_RUN" = "$RUN_ID" ]; then
  info "same run $RUN_ID already commented, not posting again"
else
  if ! ( cd "$REPO" && gh issue comment "$TICKET" --body "$(cat "$COMMENT_FILE")" >/dev/null 2>&1 ); then
    unavailable "证据评论回填失败（gh issue comment #$TICKET 出错），证据不可得" transient
  fi
  EVIDENCE_COMMENTS=$((EVIDENCE_COMMENTS + 1))
  info "commented #$TICKET"
fi

# --- machine-readable verdict and exit --------------------------------------
if [ -n "$RED_REASONS" ]; then
  printf '%s\n' "$RED_REASONS" | while IFS= read -r r; do
    [ -n "$r" ] && info "red_reason=$r"
  done
fi
info "status=$VERDICT run=$RUN_ID sha=$SHA branch=$BRANCH_ARG ticket=$TICKET evidence_comments=$EVIDENCE_COMMENTS"
exit "$EXIT_CODE"

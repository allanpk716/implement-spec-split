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
#   5. The self-tests pass, run from the repository root (`--print-tests` lists
#      them, in order); the first failure is reported with the tail of its
#      output. Which list depends on the repository, by real path: this skill's
#      own repository — the one whose root equals the directory above this
#      script, symlinked paths such as ~/.claude/skills/implement-spec-split
#      included — runs the self-tests of MAINTAINING「自测」; any other managed
#      repository runs the commands in `.release-tests` at its root (one per
#      line, `#` lines (leading whitespace allowed) and blank lines skipped,
#      split on whitespace without a shell, in file order, the first failure
#      stopping). A managed repository whose file is missing, unreadable or
#      empty after that filter is blocked before the self-tests and named; the
#      release never guesses what to run.
#      In the skill's own list selftest-codex.sh runs its V1 level only: L1 and
#      V3 spend GLM tokens and V2 needs the codex binary. Two exceptions, both
#      said in the output and both for the skill's own list only: in a flash
#      session (FLASH_ORCHESTRATOR=1, the Supervisor's own) that V1 entry is
#      skipped — codex-worker.sh refuses to start a worker there without
#      WORKER_ALLOW_FLASH=1; the skip is kept as a regression guard (V1 stays
#      covered by the full self-test outside flash; MAINTAINING
#      第 66 条 (e)); test-design-session.sh, whose attach case is known to
#      flap under load (MAINTAINING 第 62 条), is rerun once as it stands when
#      it fails, both results printed, a second failure blocking like any other.
#      The tests run without DELEGATE_GUARD_DISABLE: the claude-glm launcher
#      exports it, and with it delegate-guard allows every write, so its own
#      test would fail for the environment alone (scripts/test-doctor.sh drops
#      it too).
#   6. `completion-report.sh --next-version` names the version (its minor /
#      patch rule, the one the release advice uses), and no such tag exists.
#
# The self-tests take a while, so before the tag is written origin is fetched
# once more: a default branch that moved meanwhile (or a local one, or a tree
# that went dirty, or a tag of that name that appeared) blocks the release
# instead of tagging a commit that is no longer what was checked.
#
# Then it writes an annotated tag at origin/<default branch> — `vX.Y.Z：<one
# line>`, the Specs merged on the first-parent line since the previous tag
# with their issue titles — and pushes that one tag. No GitHub Release, no
# install.sh, no deployment. When the push fails the tag just written is
# deleted again and the exit is non-zero; nothing is retried (the single rerun
# of test-design-session.sh above excepted). --dry-run goes through every check
# including the self-tests, reports the version it would release and every
# reason that blocks — the version and the tag message also on a blocked path,
# when they can be computed — and tags nothing.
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
Usage: release.sh [<repo dir>] [--dry-run]
       release.sh [<repo dir>] --print-tests

Tag the repository's next release once nothing is open: no open Spec, no open
`ready-for-agent` issue without a hold label, no active claim; a clean checkout
on the default branch equal to origin; commits past the latest tag; the
self-tests green; the version by completion-report.sh's rule. The self-tests
come from this skill's own repository (the directory above this script, by real
path — a symlinked path counts) as MAINTAINING「自测」, or from any other managed
repository as `.release-tests` at its root (one command per line, `#` lines
(leading whitespace allowed) and blank lines skipped, split on whitespace
without a shell, in file order, first failure stopping; missing or empty blocks
and is named). Writes one annotated tag and pushes it — no GitHub Release, no
install, no deployment. A failed push deletes the local tag again. Two self-test
exceptions, both for this skill's own list only and each said in the output: in
a flash session (FLASH_ORCHESTRATOR=1) the codex V1 entry is skipped and the
rest run; when test-design-session.sh fails it is rerun once, and only a second
failure blocks. --dry-run reports the
version and every blocking reason (the version and tag message on a blocked
path too, when computable) and tags nothing. --print-tests lists the self-test
commands this repository's run would execute, one per line, in order (the
skill's MAINTAINING「自测」list, or the managed repository's `.release-tests`;
with a missing or empty one it prints nothing on stdout, says why on stderr and
exits 1). Exit 0 released or nothing to release, 1 blocked or push failed,
64 usage.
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
# one list MAINTAINING carries; this script reads them from there and runs each
# itself, so the list is maintained in one place and scripts/test-release.sh
# still compares this script's --print-tests output with that section entry by
# entry. The list is the branch for this skill's own repository only; a managed
# repository runs its .release-tests instead (see the branch after REPO_ROOT
# below).
TEST_ALL=$HERE/test-all.sh
V1_TEST='bash scripts/selftest-codex.sh --only V1'
# MAINTAINING 第 62 条 records this suite's attach case flapping under load
# (four assertions) and passing on a rerun; below it alone is rerun once.
FLAKY_TEST='bash scripts/test-design-session.sh'

# The skill's self-test commands, one per line, in order: the list
# scripts/test-all.sh owns. --print-tests and the run below both go through it,
# so the two can never drift apart. TEST_ALL_LIST_FILE is test-test-all.sh's
# seam; it is dropped here so a leftover value cannot swap the release gate's
# list for a smaller one (票 #112). A list that cannot be read is not an empty
# list: the caller checks the exit code and blocks.
skill_tests() {
  ( unset TEST_ALL_LIST_FILE; bash "$TEST_ALL" --print-tests )
}

DRY_RUN=false
PRINT_TESTS=false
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
# runs any of them; the skill's 32-entry list lives in this repository alone.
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

GRAPH_NODE='
const fs = require("fs");
let graph;
try {
  graph = JSON.parse(fs.readFileSync(0, "utf8"));
} catch (error) {
  process.exit(1);
}
if (!graph || typeof graph !== "object") process.exit(1);
const clean = (value) => String(value == null ? "" : value).replace(/[\r\n\t]+/g, " ").trim();
for (const spec of Array.isArray(graph.specs) ? graph.specs : []) {
  if (!spec) continue;
  process.stdout.write(["spec", Number(spec.number), spec.state === "open" ? "open" : "closed", clean(spec.title)].join("\t") + "\n");
}
'

GRAPH_FAILED=false
GRAPH_JSON=
if [ -x "$PIPELINE_STATUS" ] && command -v node >/dev/null 2>&1; then
  if ! GRAPH_JSON=$( (
    cd "$REPO_ROOT" && bash "$PIPELINE_STATUS" --graph
  ) 2>/dev/null); then
    GRAPH_JSON=
    GRAPH_FAILED=true
  fi
else
  GRAPH_FAILED=true
fi
GRAPH_TSV=
if [ "$GRAPH_FAILED" = false ]; then
  if ! GRAPH_TSV=$(printf '%s\n' "$GRAPH_JSON" | node -e "$GRAPH_NODE" 2>/dev/null); then
    GRAPH_TSV=
    GRAPH_FAILED=true
  fi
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

# The list this run follows and where it comes from, said in the header line:
# the skill's MAINTAINING「自测」 entries (read from scripts/test-all.sh, which
# owns them), or a managed repository's .release-tests.
if [ "$IS_SKILL_REPO" = true ]; then
  ACTIVE_TESTS=()
  # Take the list and check how it went: a test-all.sh that errors, or prints
  # nothing, must block the release as a missing gate — an empty ACTIVE_TESTS
  # would otherwise run nothing and let the release through (票 #112).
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
  TEST_SOURCE='MAINTAINING「自测」（scripts/test-all.sh）'
  APPLY_EXCEPTIONS=true
else
  ACTIVE_TESTS=(${MANAGED_TESTS[@]+"${MANAGED_TESTS[@]}"})
  TEST_SOURCE='仓库根的 .release-tests'
  APPLY_EXCEPTIONS=false
fi
if [ "${#REASONS[@]}" -gt 0 ]; then
  print_reasons
  print_notes
  exit 1
fi
# Created only now that the list is known: a run that stops because the list
# could not be taken leaves no empty log directory behind (票 #112).
TEST_LOG_DIR=$(mktemp -d "${TMPDIR:-/tmp}/implement-spec-split-release.XXXXXX")
say "   自测 ${#ACTIVE_TESTS[@]} 项（${TEST_SOURCE}；日志在 ${TEST_LOG_DIR}；要跑十几分钟，进度见 stderr）"
# In a flash session (FLASH_ORCHESTRATOR=1, the Supervisor's own) codex-worker.sh
# refuses to start a worker without WORKER_ALLOW_FLASH=1 (scripts/codex-worker.sh),
# so V1 -- which drives the wrapper directly -- cannot run there. That one entry
# is skipped with a line saying so, and only that one (MAINTAINING 第 66 条 (e));
# CI and the non-flash full run cover V1. Selftest's V1 obeys the same guard and
# does not drop the variable. Letting V1 run here with WORKER_ALLOW_FLASH=1 would
# loosen that guardrail — recorded there as 未执行的放宽项, not taken.
FLASH_SESSION=false
[ "${FLASH_ORCHESTRATOR:-}" = 1 ] && FLASH_SESSION=true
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
failed_retry_shown=false
SKIPPED_TESTS=()
for cmd in ${ACTIVE_TESTS[@]+"${ACTIVE_TESTS[@]}"}; do
  test_index=$((test_index + 1))
  log=$TEST_LOG_DIR/$(printf '%02d' "$test_index").log
  rc=0
  printf 'release.sh: 自测 %d/%d：%s\n' "$test_index" "${#ACTIVE_TESTS[@]}" "$cmd" >&2
  # The two exceptions hold for this skill's own list only: a managed
  # repository's .release-tests runs in file order, first failure stopping, with
  # neither the flash skip nor the rerun.
  if [ "$APPLY_EXCEPTIONS" = true ] && [ "$FLASH_SESSION" = true ] && [ "$cmd" = "$V1_TEST" ]; then
    SKIPPED_TESTS+=("$cmd")
    say "   自测 ${test_index}/${#ACTIVE_TESTS[@]} 跳过：${cmd}——当前是 flash 会话（FLASH_ORCHESTRATOR=1），codex-worker.sh 在 flash 下不起 worker，守卫语义以它的拒跑为准，这条跳过保留为回归防护；V1 由 flash 之外的全量自测覆盖（MAINTAINING 第 66 条 (e)）"
    continue
  fi
  # `python3 …` runs as `python …` where that is the only name (Windows Git
  # Bash); the printed command keeps the list's spelling (票 #112).
  cmd_to_run=$(platform_python_command "$cmd")
  run_test "$log" $cmd_to_run || rc=$?
  if [ "$APPLY_EXCEPTIONS" = true ] && [ "$rc" -ne 0 ] && [ "$cmd" = "$FLAKY_TEST" ]; then
    # MAINTAINING 第 62 条: under load this suite's attach case flaps on four
    # assertions and passes on a rerun. It alone is rerun once, as it stands;
    # both results are printed and a second failure blocks like any other.
    say "   自测 ${test_index}/${#ACTIVE_TESTS[@]} 第一次失败（退出码 ${rc}）：${cmd}，输出末尾："
    tail -n 15 "$log" | sed 's/^/      /'
    say "   ${cmd} 是第 62 条记过抖动的套件，原样重跑一次"
    retry_log=$TEST_LOG_DIR/$(printf '%02d' "$test_index").retry.log
    printf 'release.sh: 自测 %d/%d 重跑：%s\n' "$test_index" "${#ACTIVE_TESTS[@]}" "$cmd" >&2
    rc=0
    run_test "$retry_log" $cmd_to_run || rc=$?
    if [ "$rc" -eq 0 ]; then
      say "   重跑通过：${cmd}（退出码 0），输出末尾："
    else
      say "   重跑仍失败：${cmd}（退出码 ${rc}），输出末尾："
    fi
    tail -n 15 "$retry_log" | sed 's/^/      /'
    log=$retry_log
    failed_retry_shown=true
  fi
  if [ "$rc" -ne 0 ]; then
    failed_test=$cmd
    failed_log=$log
    failed_rc=$rc
    break
  fi
done
if [ -n "$failed_test" ]; then
  if [ "$failed_retry_shown" = true ]; then
    say "   自测失败：${failed_test}（退出码 ${failed_rc}；两次运行的输出末尾见上，完整日志在 ${TEST_LOG_DIR}）"
  else
    say "   自测失败：${failed_test}（退出码 ${failed_rc}；完整输出见 ${failed_log}），输出末尾："
    tail -n 15 "$failed_log" | sed 's/^/      /'
  fi
  block "自测失败：${failed_test}（退出码 ${failed_rc}）"
  print_reasons
  print_notes
  exit 1
fi
if [ "${#SKIPPED_TESTS[@]}" -gt 0 ]; then
  say "   自测 ${#ACTIVE_TESTS[@]} 项：$(( ${#ACTIVE_TESTS[@]} - ${#SKIPPED_TESTS[@]} )) 项全部通过，${#SKIPPED_TESTS[@]} 项在 flash 会话里跳过（$(join_by '；' "${SKIPPED_TESTS[@]}")）"
else
  say "   自测 ${#ACTIVE_TESTS[@]} 项全部通过"
fi

# ----------------------------------------------------------------- tag

# The self-tests take a while: make sure origin/<default branch> is still the
# commit that was checked (and local still equals it) before tagging it.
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

#!/usr/bin/env bash
# Isolated fake-gh tests for scripts/release.sh (票 #82): a temporary git
# repository with an annotated tag and a local bare remote, a fake gh serving
# the issues, and a stub in place of every self-test release.sh runs (it lists
# them with --print-tests). FLASH_ORCHESTRATOR is pinned per run, so the result
# does not depend on the kind of session running this test. Nothing touches the
# network. Scratch directories are intentionally retained: this test never
# recursively deletes them.

set -u
# A flash session's FLASH_ORCHESTRATOR=1 must not decide every scenario: the
# inherited flag is dropped here, and only scenario 19 sets it again.
unset FLASH_ORCHESTRATOR

ROOT=$(cd "$(dirname "$0")/.." && pwd)
RELEASE=$ROOT/scripts/release.sh
WORK=$(mktemp -d "${TMPDIR:-/tmp}/release-test.XXXXXX")
WORK=$(cd "$WORK" && pwd)
BIN=$WORK/bin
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

expect_has() {
  text=$1
  name=$2
  file=$3
  if grep -Fq -- "$text" "$file" 2>/dev/null; then
    record PASS "$name"
  else
    record FAIL "$name" "missing [$text] in $(basename "$file")"
  fi
}

expect_not_has() {
  text=$1
  name=$2
  file=$3
  if grep -Fq -- "$text" "$file" 2>/dev/null; then
    record FAIL "$name" "unexpected [$text] in $(basename "$file")"
  else
    record PASS "$name"
  fi
}

expect_count() {
  expected=$1
  name=$2
  file=$3
  actual=$(wc -l < "$file" 2>/dev/null | tr -d ' ')
  if [ "$actual" = "$expected" ]; then
    record PASS "$name"
  else
    record FAIL "$name" "lines=$actual, expected=$expected"
  fi
}

expect_tag_absent() { # repo tag name
  if git -C "$1" rev-parse -q --verify "refs/tags/$2" >/dev/null 2>&1; then
    record FAIL "$3" "tag $2 exists"
  else
    record PASS "$3"
  fi
}

expect_tag_present() { # repo tag kind name
  local kind
  kind=$(git -C "$1" cat-file -t "$2" 2>/dev/null || true)
  if [ "$kind" = "$3" ]; then
    record PASS "$4"
  else
    record FAIL "$4" "tag $2 in $1 is ${kind:-missing}, expected $3"
  fi
}

mkdir -p "$BIN"

cat > "$BIN/gh" <<'FAKE_GH'
#!/usr/bin/env bash
set -u
: "${CR_GH_DATA:?CR_GH_DATA is required}"
issue_file() { printf '%s/issue-%s.env' "$CR_GH_DATA" "$1"; }
issue_var() {
  file=$(issue_file "$1")
  value=$(grep -m1 "^$2=" "$file" 2>/dev/null | cut -d= -f2-)
  printf '%s' "${value:-$3}"
}
issue_failed() { [ "$(issue_var "$1" FAIL 0)" = 1 ]; }
list_csv() { printf '%s' "$1" | tr ',' ' '; }
json_str() {
  local s=$1
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\t'/\\t}
  s=${s//$'\n'/\\n}
  printf '"%s"' "$s"
}
issue_json() {
  local n=$1 state title body labels closed_at subs sub total=0 completed=0
  local labels_json='[' first=true closed_json=null
  if [ ! -f "$(issue_file "$n")" ]; then
    printf '{"number":%s,"state":"open","title":"","labels":[],"body":""}' "$n"
    return 0
  fi
  state=$(issue_var "$n" STATE open)
  title=$(issue_var "$n" TITLE '')
  body=$(issue_var "$n" BODY '')
  body=${body//\\n/$'\n'}
  closed_at=$(issue_var "$n" CLOSED_AT '')
  subs=$(issue_var "$n" SUBS '')
  for sub in $(list_csv "$subs"); do
    [ -n "$sub" ] || continue
    total=$((total + 1))
    [ "$(issue_var "$sub" STATE open)" = closed ] && completed=$((completed + 1))
  done
  for labels in $(list_csv "$(issue_var "$n" LABELS '')"); do
    [ -n "$labels" ] || continue
    if [ "$first" = true ]; then first=false; else labels_json="$labels_json,"; fi
    labels_json="$labels_json{\"name\":\"$labels\"}"
  done
  labels_json="$labels_json]"
  [ -n "$closed_at" ] && closed_json=$(json_str "$closed_at")
  printf '{"number":%s,"title":%s,"state":"%s","body":%s,"labels":%s,"sub_issues_summary":{"total":%s,"completed":%s,"percent_completed":0},"issue_dependencies_summary":{"blocked_by":0,"total_blocked_by":0,"blocking":0,"total_blocking":0},"assignees":[],"updated_at":"2026-11-25T12:00:00Z","closed_at":%s}' \
    "$n" "$(json_str "$title")" "$state" "$(json_str "$body")" "$labels_json" \
    "$total" "$completed" "$closed_json"
}
json_array() {
  local out='[' first=true n
  for n in "$@"; do
    [ -n "$n" ] || continue
    if [ "$first" = true ]; then first=false; else out="$out,"; fi
    out="$out$(issue_json "$n")"
  done
  printf '%s]\n' "$out"
}
if [ "${1:-}" = repo ] && [ "${2:-}" = view ]; then
  if [ "${CR_GH_GRAPH_FAIL:-0}" = 1 ]; then
    printf 'fake gh: simulated graph failure\n' >&2
    exit 1
  fi
  printf 'release-demo/proxy-hub\n'
  exit 0
fi
if [ "${1:-}" = api ]; then
  path= jq_prog= number=
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --paginate) shift ;;
      --jq) jq_prog=$2; shift 2 ;;
      -*) shift ;;
      *) [ -z "$path" ] && path=$1; shift ;;
    esac
  done
  number=$(printf '%s' "$path" | sed -n 's#.*/issues/\([0-9][0-9]*\).*#\1#p')
  case "$path" in
    *'issues?state=all'*)
      if [ "${CR_GH_GRAPH_FAIL:-0}" = 1 ]; then
        printf 'fake gh: simulated graph failure\n' >&2
        exit 1
      fi
      out='['
      first=true
      for file in "$CR_GH_DATA"/issue-*.env; do
        [ -f "$file" ] || continue
        n=${file##*/issue-}
        n=${n%.env}
        if [ "$first" = true ]; then first=false; else out="$out,"; fi
        out="$out$(issue_json "$n")"
      done
      printf '%s]\n' "$out"
      exit 0
      ;;
    */sub_issues)
      if issue_failed "$number" || [ ! -f "$(issue_file "$number")" ]; then
        printf 'fake gh: issue %s failed\n' "$number" >&2
        exit 1
      fi
      subs=$(issue_var "$number" SUBS '')
      if [ -n "$jq_prog" ]; then
        for sub in $(list_csv "$subs"); do printf '%s\n' "$sub"; done
        exit 0
      fi
      json_array $(list_csv "$subs")
      exit 0
      ;;
    */dependencies/blocked_by)
      if issue_failed "$number" || [ ! -f "$(issue_file "$number")" ]; then
        printf 'fake gh: issue %s failed\n' "$number" >&2
        exit 1
      fi
      blocked=$(issue_var "$number" BLOCKED_BY '')
      if [ -n "$jq_prog" ]; then
        for blocker in $(list_csv "$blocked"); do
          [ "$(issue_var "$blocker" STATE open)" = open ] && printf '%s\n' "$blocker"
        done
        exit 0
      fi
      json_array $(list_csv "$blocked")
      exit 0
      ;;
  esac
  if issue_failed "$number" || [ ! -f "$(issue_file "$number")" ]; then
    printf 'fake gh: issue %s failed\n' "$number" >&2
    exit 1
  fi
  state=$(issue_var "$number" STATE open)
  title=$(issue_var "$number" TITLE '')
  closed_at=$(issue_var "$number" CLOSED_AT '')
  assignees=$(issue_var "$number" ASSIGNEES 0)
  completed=0
  total=0
  subs=$(issue_var "$number" SUBS '')
  IFS=',' read -ra sub_array <<<"$subs"
  for sub in ${sub_array[@]+"${sub_array[@]}"}; do
    total=$((total + 1))
    sub_state=$(issue_var "$sub" STATE open)
    [ "$sub_state" = closed ] && completed=$((completed + 1))
  done
  case "$jq_prog" in
    .title)
      printf '%s\n' "$title"
      ;;
    *closed_at*)
      printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$state" "$title" "$completed" "$total" "$closed_at" "$assignees"
      ;;
    *)
      printf '%s\t%s\t%s\t%s\n' "$state" "$title" "$completed" "$total"
      ;;
  esac
  exit 0
fi
if [ "${1:-}" = issue ] && [ "${2:-}" = list ]; then
  labels_mode=false
  for arg in "$@"; do
    [ "$arg" = number,title,labels ] && labels_mode=true
  done
  for file in "$CR_GH_DATA"/issue-*.env; do
    [ -f "$file" ] || continue
    n=${file##*/issue-}
    n=${n%.env}
    state=$(issue_var "$n" STATE open)
    [ "$state" = open ] || continue
    title=$(issue_var "$n" TITLE '')
    if [ "$labels_mode" = true ]; then
      # The real --jq sorts the label names; so does the fixture.
      labels=$(issue_var "$n" LABELS '')
      [ -n "$labels" ] && labels=$(printf '%s' "$labels" | tr ',' '\n' | sort | tr '\n' ',' | sed 's/,$//')
      printf '%s\t%s\t%s\n' "$n" "$title" "$labels"
    else
      printf '%s\t%s\n' "$n" "$title"
    fi
  done | sort -n
  exit 0
fi
printf 'fake gh: unsupported invocation: %s\n' "$*" >&2
exit 70
FAKE_GH
chmod +x "$BIN/gh"

commit_at() {
  date=$1
  message=$2
  GIT_AUTHOR_DATE="$date" GIT_COMMITTER_DATE="$date" \
    git commit -q --allow-empty -m "$message"
}

make_issue() { # data-dir n key=value...
  dir=$1
  n=$2
  shift 2
  mkdir -p "$dir"
  {
    for kv in "$@"; do printf '%s\n' "$kv"; done
  } > "$dir/issue-$n.env"
}

# ------------------------------------------------------------------ fixtures
# A self-test stub stands in for every command release.sh --print-tests names,
# committed into the fixture so its working tree stays clean. RELEASE_STUB_FAIL
# names the one that fails; RELEASE_STUB_FAIL_ONCE the bash one that fails on
# its first run only (RELEASE_STUB_ONCE_MARKER, a file, tells the runs apart);
# RELEASE_STUB_LOG, when set, records each run.
bash "$RELEASE" --print-tests "$ROOT" > "$WORK/tests.txt"
TEST_COUNT=$(wc -l < "$WORK/tests.txt" | tr -d ' ')

install_stubs() { # clone
  clone=$1
  local cmd path
  while IFS= read -r cmd; do
    path=$(printf '%s\n' "$cmd" | awk '{ for (i = 1; i <= NF; i++) if ($i ~ /^(scripts|hooks|find-next)\//) { print $i; exit } }')
    [ -n "$path" ] || { record FAIL 'every test command names a path' "$cmd"; continue; }
    mkdir -p "$clone/$(dirname "$path")"
    case "$cmd" in
      node\ *)
        printf '%s\n' "console.log('stub ${path}'); if (process.env.RELEASE_STUB_LOG) require('fs').appendFileSync(process.env.RELEASE_STUB_LOG, '${path}\n'); if (process.env.RELEASE_STUB_FAIL === '${path}') { console.log('stub: simulated failure in ${path}'); process.exit(1); }" > "$clone/$path"
        ;;
      *)
        cat > "$clone/$path" <<STUB
#!/usr/bin/env bash
echo "stub: $path"
[ -n "\${RELEASE_STUB_LOG:-}" ] && printf '%s\n' "$path" >> "\$RELEASE_STUB_LOG"
[ -n "\${RELEASE_STUB_ARG_LOG:-}" ] && printf '%s:%s\n' "$path" "\$*" >> "\$RELEASE_STUB_ARG_LOG"
if [ "\${RELEASE_STUB_FAIL:-}" = "$path" ]; then
  echo "stub: simulated failure in $path"
  echo "stub: second context line"
  exit 1
fi
if [ "\${RELEASE_STUB_FAIL_ONCE:-}" = "$path" ] && [ -n "\${RELEASE_STUB_ONCE_MARKER:-}" ] && [ ! -e "\$RELEASE_STUB_ONCE_MARKER" ]; then
  : > "\$RELEASE_STUB_ONCE_MARKER"
  echo "stub: simulated first-run failure in $path"
  exit 1
fi
if [ "\${RELEASE_STUB_PUSH:-}" = "$path" ]; then
  git commit -q --allow-empty -m 'meanwhile on main' && git push -q origin main
fi
exit 0
STUB
        ;;
    esac
  done < "$WORK/tests.txt"
}

# make_bare_clone <name> — the local bare origin and a clone of it, configured
# with a test identity; sets ORIGIN and CLONE. The fixture adds its own content,
# then commits the base with commit_base.
make_bare_clone() {
  local name=$1
  ORIGIN=$WORK/repos/$name/origin.git
  CLONE=$WORK/repos/$name/main
  mkdir -p "$ORIGIN"
  git init -q --bare -b main "$ORIGIN"
  git clone -q "$ORIGIN" "$CLONE" 2>/dev/null
  git -C "$CLONE" config user.name test
  git -C "$CLONE" config user.email test@example.com
}

# commit_base <message> — commit everything in CLONE at the fixture date, tag
# the annotated v0.4.0 and push both to the bare origin.
commit_base() {
  (
    cd "$CLONE"
    git add -A
    commit_at 2026-11-20T00:00:00Z "$1"
    git tag -a v0.4.0 -m 'v0.4.0：base'
    git push -q origin main
    git push -q origin v0.4.0
  )
}

# make_repo <name> [<release-tests file>] — a local bare origin and a clone
# whose base commit carries the stubs, the annotated tag v0.4.0 and, when a path
# is given, a .release-tests copied from it (by default the 32 stub commands, so
# the existing scenarios run the same stubs through the managed-repository
# branch); sets ORIGIN and CLONE. `none` is the sentinel make_repo_without_tests
# passes, not a mode other callers use.
make_repo() {
  local name=$1
  local release_tests=${2-default}
  make_bare_clone "$name"
  install_stubs "$CLONE"
  case "$release_tests" in
    none) ;;
    default) cp "$WORK/tests.txt" "$CLONE/.release-tests" ;;
    *) cp "$release_tests" "$CLONE/.release-tests" ;;
  esac
  commit_base 'base with test stubs'
}

# make_repo_without_tests <name> — a managed fixture with no .release-tests at
# all (the missing-file branch), so calls read as what they mean.
make_repo_without_tests() {
  make_repo "$1" none
}

# A skill-repository fixture for the branch that must behave as this skill's own
# repository: release.sh and its $HERE closure copied into the clone's scripts/
# (exec bits kept), the stubs installed on top, and — deliberately — no
# .release-tests, so a missing pwd -P would send it into the managed branch and
# the missing-list block (scenario 22 catches exactly that).
# This list is hand-copied. release.sh names six of the eleven directly — itself
# (the script under test), completion-report.sh, pipeline-status.sh, claim.sh,
# lib-git.sh and lib-labels.sh — and the other five arrive through them:
# completion-report.sh → grill-status.sh and claim.sh; pipeline-status.sh →
# pid-start.sh and lib-orca.sh (it sources lib-labels.sh too); claim.sh →
# lock.sh and lib-owner.sh; lock.sh → lib-owner.sh. Add every new source of any
# of these scripts here too, or scenarios 19–21 and 22 go red without saying
# why.
HERE_CLOSURE='release.sh completion-report.sh grill-status.sh pipeline-status.sh pid-start.sh lib-orca.sh claim.sh lock.sh lib-owner.sh lib-git.sh lib-labels.sh'

make_skill_repo() { # name → sets ORIGIN and CLONE
  local name=$1 path
  make_bare_clone "$name"
  mkdir -p "$CLONE/scripts"
  for path in $HERE_CLOSURE; do
    cp -p "$ROOT/scripts/$path" "$CLONE/scripts/$path"
  done
  install_stubs "$CLONE"
  commit_base 'base: release.sh closure and test stubs'
}

post_commits() { # clone messages...
  clone=$1
  shift
  (
    cd "$clone"
    for message in "$@"; do
      commit_at 2026-11-28T00:00:00Z "$message"
    done
    git push -q origin main
    git fetch -q origin
  )
}

run_release_as() { # script out stderr -- args...
  local script=$1 out=$2 err=$3
  shift 3
  (
    cd "$CLONE" &&
      PATH="$BIN:$PATH" \
      DESIGN_SESSION_ROOT="$DESIGN_ROOT" \
      CR_GH_DATA="$GH_DATA" \
      FLASH_ORCHESTRATOR="${FLASH_ORCHESTRATOR:-}" \
      RELEASE_STUB_LOG="${STUB_LOG:-}" \
      RELEASE_STUB_ARG_LOG="${STUB_ARG_LOG:-}" \
      RELEASE_STUB_FAIL="${STUB_FAIL:-}" \
      RELEASE_STUB_FAIL_ONCE="${STUB_FAIL_ONCE:-}" \
      RELEASE_STUB_ONCE_MARKER="${STUB_ONCE_MARKER:-}" \
      RELEASE_STUB_PUSH="${STUB_PUSH:-}" \
        bash "$script" "$@"
  ) > "$out" 2> "$err"
  RUN_EXIT=$?
}

run_release() { # out stderr -- args...
  run_release_as "$RELEASE" "$@"
}

PS='## Problem Statement'
DESIGN_ROOT=$WORK/design
mkdir -p "$DESIGN_ROOT"

# ---------------------------------------------------------------- fixture A
# Everything closed except one ready-for-human ticket; plain commits since the
# tag → patch release, listed as not blocking.

GH_A=$WORK/gh-a
mkdir -p "$GH_A"
make_issue "$GH_A" 19 STATE=closed TITLE='规格② hub 路由' BODY="$PS" SUBS=28,29 CLOSED_AT=2026-11-25T10:00:00Z LABELS=ready-for-agent
make_issue "$GH_A" 28 STATE=closed TITLE='hub 路由 票1'
make_issue "$GH_A" 29 STATE=closed TITLE='hub 路由 票2'
make_issue "$GH_A" 39 STATE=open TITLE='精简启动探针' LABELS=ready-for-human

make_repo a
post_commits "$CLONE" 'post one' 'post two'
GH_DATA=$GH_A
STUB_LOG=$WORK/stub-a.log
: > "$STUB_LOG"
STUB_FAIL=

# Scenario 1: all conditions hold → annotated tag pushed to the bare remote.
run_release "$WORK/s1.out" "$WORK/s1.err" "$CLONE"
expect_exit 0 'clean repository releases'
expect_has '✅ 已发布 v0.4.1' 'release names the version' "$WORK/s1.out"
expect_has 'v0.4.1：零散提交（main 比 v0.4.0 多 2 个提交）' 'tag summary names the commit count' "$WORK/s1.out"
expect_has '自测 '"$TEST_COUNT"' 项全部通过' 'every self-test ran and passed' "$WORK/s1.out"
expect_has '不挡发布的开票（1 个，等人做或等分诊）：#39 精简启动探针（ready-for-human）' \
  'a ready-for-human ticket is listed and does not block' "$WORK/s1.out"
expect_tag_present "$CLONE" v0.4.1 tag 'local tag is annotated' 
expect_tag_present "$ORIGIN" v0.4.1 tag 'bare remote received the annotated tag'
[ "$(git -C "$ORIGIN" rev-parse v0.4.1^{commit})" = "$(git -C "$CLONE" rev-parse origin/main)" ] &&
  record PASS 'the tag points at origin/main' || record FAIL 'the tag points at origin/main'
expect_has 'v0.4.1：零散提交（main 比 v0.4.0 多 2 个提交）' 'tag message is the summary line' \
  <(git -C "$CLONE" tag -l --format='%(contents:subject)' v0.4.1)
expect_count "$TEST_COUNT" 'every listed self-test ran' "$STUB_LOG"
awk '{ for (i = 1; i <= NF; i++) if ($i ~ /^(scripts|hooks|find-next)\//) { print $i; next } }' "$WORK/tests.txt" > "$WORK/expected-order.txt"
if cmp -s "$WORK/expected-order.txt" "$STUB_LOG"; then
  record PASS 'the self-tests ran in the listed order'
else
  record FAIL 'the self-tests ran in the listed order' "log $STUB_LOG vs $WORK/expected-order.txt"
fi
expect_has "scripts/test-release.sh" 'the release test itself is in the list it runs' "$STUB_LOG"
expect_not_has '挡住的原因' 'a clean repository has no blocking reason' "$WORK/s1.out"

# Scenario 1b: a Spec merge on the first-parent line → minor, and the tag
# summary names the Spec with its issue title.
make_repo a2
(
  cd "$CLONE"
  git checkout -q -b spec-19
  commit_at 2026-11-27T00:00:00Z 'work'
  git checkout -q main
  GIT_AUTHOR_DATE=2026-11-28T00:00:00Z GIT_COMMITTER_DATE=2026-11-28T00:00:00Z \
    git merge -q --no-ff spec-19 -m "Merge branch 'spec-19'：hub 路由（规格 #19，Closes #19）"
  git push -q origin main
  git fetch -q origin
)
STUB_LOG=
run_release "$WORK/s1b.out" "$WORK/s1b.err" "$CLONE"
expect_exit 0 'a Spec merge releases'
expect_has '✅ 已发布 v0.5.0' 'a Spec merge bumps the minor version' "$WORK/s1b.out"
expect_has '规格 #19 规格② hub 路由 落地（main 比 v0.4.0 多 2 个提交）' \
  'the tag summary names the landed Spec with its title' "$WORK/s1b.out"
expect_tag_present "$ORIGIN" v0.5.0 tag 'bare remote received the minor tag'

# Scenario 2: an open Spec blocks and is named with its claim state.
GH_B=$WORK/gh-b
mkdir -p "$GH_B"
make_issue "$GH_B" 19 STATE=open TITLE='规格② hub 路由' BODY="$PS" SUBS=28,29 LABELS=ready-for-agent
make_issue "$GH_B" 28 STATE=closed TITLE='hub 路由 票1'
make_issue "$GH_B" 29 STATE=open TITLE='hub 路由 票2' LABELS=ready-for-agent
make_repo b
post_commits "$CLONE" 'post one'
GH_DATA=$GH_B
run_release "$WORK/s2.out" "$WORK/s2.err" "$CLONE"
expect_exit 1 'an open Spec blocks the release'
expect_has '开放的规格（1 个）：#19 规格② hub 路由（claim：free）' 'the open Spec is named' "$WORK/s2.out"
expect_has '开放的 ready-for-agent 票（1 个）：#29 hub 路由 票2' 'its open ready ticket is named too' "$WORK/s2.out"
expect_has '（已有挡住的原因，自测没有跑）' 'an already blocked release skips the self-tests' "$WORK/s2.out"
expect_tag_absent "$CLONE" v0.4.1 'no tag for an open Spec'
expect_tag_absent "$ORIGIN" v0.4.1 'nothing pushed for an open Spec'

# Scenario 2b: --dry-run with the same blocker reports it — and the version
# and tag message it computed all the same (review r2, 取舍 6) — and tags nothing.
run_release "$WORK/s2b.out" "$WORK/s2b.err" "$CLONE" --dry-run
expect_exit 1 'a blocked dry-run exits 1'
expect_has '开放的规格（1 个）：#19 规格② hub 路由（claim：free）' 'a blocked dry-run names the reason' "$WORK/s2b.out"
expect_has '会发布的版本：v0.4.1（被挡住，没有打 tag）' 'a blocked dry-run names the version it computed' "$WORK/s2b.out"
expect_has 'tag 说明：v0.4.1：零散提交（main 比 v0.4.0 多 1 个提交）' 'a blocked dry-run names the tag message' "$WORK/s2b.out"
expect_tag_absent "$CLONE" v0.4.1 'a blocked dry-run tags nothing'

# Scenario 3: a loose ready-for-agent ticket blocks.
GH_C=$WORK/gh-c
mkdir -p "$GH_C"
make_issue "$GH_C" 19 STATE=closed TITLE='规格② hub 路由' BODY="$PS" SUBS=28,29 CLOSED_AT=2026-11-25T10:00:00Z LABELS=ready-for-agent
make_issue "$GH_C" 28 STATE=closed TITLE='hub 路由 票1'
make_issue "$GH_C" 29 STATE=closed TITLE='hub 路由 票2'
make_issue "$GH_C" 60 STATE=open TITLE='补 README 的安装步骤' LABELS=ready-for-agent
make_repo c
post_commits "$CLONE" 'post one'
GH_DATA=$GH_C
run_release "$WORK/s3.out" "$WORK/s3.err" "$CLONE"
expect_exit 1 'an open ready-for-agent ticket blocks the release'
expect_has '开放的 ready-for-agent 票（1 个）：#60 补 README 的安装步骤' 'the loose ticket is named' "$WORK/s3.out"
expect_tag_absent "$CLONE" v0.4.1 'no tag for an open ready-for-agent ticket'

# Scenario 3b: ready-for-agent beside needs-triage is a pending ticket (#86):
# it does not block, and is listed.
GH_C2=$WORK/gh-c2
mkdir -p "$GH_C2"
cp "$GH_C"/issue-19.env "$GH_C"/issue-28.env "$GH_C"/issue-29.env "$GH_C2/"
make_issue "$GH_C2" 60 STATE=open TITLE='补 README 的安装步骤' LABELS=ready-for-agent,needs-triage
make_repo c2
post_commits "$CLONE" 'post one'
GH_DATA=$GH_C2
run_release "$WORK/s3b.out" "$WORK/s3b.err" "$CLONE"
expect_exit 0 'a pending ticket beside ready-for-agent does not block'
expect_has '#60 补 README 的安装步骤（needs-triage,ready-for-agent）' 'the pending ticket is listed' "$WORK/s3b.out"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the release went through past a pending ticket'

# Scenario 3c: ready-for-agent beside needs-info or wontfix is a pending ticket
# (#86) and an unlabelled ticket is pending too — none blocks, all three are
# listed (review r2, 取舍 4: the other two hold labels and no label at all).
GH_C3=$WORK/gh-c3
mkdir -p "$GH_C3"
cp "$GH_C"/issue-19.env "$GH_C"/issue-28.env "$GH_C"/issue-29.env "$GH_C3/"
make_issue "$GH_C3" 61 STATE=open TITLE='补安装文档' LABELS=ready-for-agent,needs-info
make_issue "$GH_C3" 62 STATE=open TITLE='旧的安装截图' LABELS=ready-for-agent,wontfix
make_issue "$GH_C3" 63 STATE=open TITLE='没打标签的票'
make_repo c3
post_commits "$CLONE" 'post one'
GH_DATA=$GH_C3
run_release "$WORK/s3c.out" "$WORK/s3c.err" "$CLONE"
expect_exit 0 'needs-info, wontfix and unlabelled tickets do not block'
expect_has '#61 补安装文档（needs-info,ready-for-agent）' 'the needs-info ticket is listed' "$WORK/s3c.out"
expect_has '#62 旧的安装截图（ready-for-agent,wontfix）' 'the wontfix ticket is listed' "$WORK/s3c.out"
expect_has '#63 没打标签的票（无标签，待分诊）' 'the unlabelled ticket is listed' "$WORK/s3c.out"
expect_not_has '开放的 ready-for-agent 票' 'none of the three is named as blocking' "$WORK/s3c.out"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the release went through past three pending tickets'

# Scenario 3d: the gate stays the literal one (review r2, 取舍 4). A
# ready-for-agent ticket left under a closed Spec and a map's ready-for-agent
# ticket are open work that completion-report.sh leaves out of its 散票 — so
# the Supervisor's trigger fires — and both block here, named: a person clears
# them and the next run goes through. They are not Specs, so no 开放的规格.
GH_C4=$WORK/gh-c4
mkdir -p "$GH_C4"
cp "$GH_C"/issue-19.env "$GH_C"/issue-28.env "$GH_C4/"
make_issue "$GH_C4" 29 STATE=open TITLE='hub 路由 票2' LABELS=ready-for-agent
make_issue "$GH_C4" 50 STATE=open TITLE='地图：安装流程' LABELS=wayfinder:map
make_issue "$GH_C4" 61 STATE=open TITLE='画安装流程图' LABELS=ready-for-agent BODY='地图：#50'
make_repo c4
post_commits "$CLONE" 'post one'
GH_DATA=$GH_C4
run_release "$WORK/s3d.out" "$WORK/s3d.err" "$CLONE"
expect_exit 1 'a leftover ticket under a closed Spec and a map ticket block'
expect_has '开放的 ready-for-agent 票（2 个）：#29 hub 路由 票2；#61 画安装流程图' 'both are named as blocking' "$WORK/s3d.out"
expect_not_has '开放的规格' 'the closed Spec itself does not count as open' "$WORK/s3d.out"
expect_tag_absent "$ORIGIN" v0.4.1 'nothing pushed past a leftover or a map ticket'

# Scenario 4: an active claim (an unexpired handoff reservation) on a closed
# Spec still counts as unfinished — the #81 reading through claim.sh status.
make_repo d
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
mkdir -p "$CLONE/.git/implement-spec-split/claims"
printf '{"handoff":"fresh","handoff_until_epoch":4102444800,"branch":"spec-19"}' \
  > "$CLONE/.git/implement-spec-split/claims/spec-19.json"
run_release "$WORK/s4.out" "$WORK/s4.err" "$CLONE"
expect_exit 1 'an active claim blocks the release'
expect_has '规格 #19 有活着的 claim（正在实现），算没做完' 'the active claim is named' "$WORK/s4.out"
expect_tag_absent "$CLONE" v0.4.1 'no tag with an active claim'
rm -f "$CLONE/.git/implement-spec-split/claims/spec-19.json"

# Scenario 5: a dirty working tree blocks (an untracked file counts).
make_repo e
post_commits "$CLONE" 'post one'
: > "$CLONE/scratch.txt"
run_release "$WORK/s5.out" "$WORK/s5.err" "$CLONE"
expect_exit 1 'a dirty working tree blocks the release'
expect_has '工作区不干净（1 处改动或未跟踪文件' 'the dirty tree is named with its count' "$WORK/s5.out"
expect_tag_absent "$CLONE" v0.4.1 'no tag with a dirty tree'
rm -f "$CLONE/scratch.txt"

# Scenario 6: local main behind origin/main blocks.
make_repo f
post_commits "$CLONE" 'post one'
git -C "$CLONE" reset -q --hard HEAD~1
run_release "$WORK/s6.out" "$WORK/s6.err" "$CLONE"
expect_exit 1 'a local main behind origin blocks the release'
expect_has '本地 main 落后 origin/main 1 个提交（先 git pull）' 'being behind is named' "$WORK/s6.out"
expect_tag_absent "$ORIGIN" v0.4.1 'nothing pushed while behind'

# Scenario 6b: local main ahead of origin blocks the same way.
make_repo f2
post_commits "$CLONE" 'post one'
(cd "$CLONE" && commit_at 2026-11-28T01:00:00Z 'unpushed')
run_release "$WORK/s6b.out" "$WORK/s6b.err" "$CLONE"
expect_exit 1 'a local main ahead of origin blocks the release'
expect_has '本地 main 比 origin/main 多 1 个没推送的提交' 'being ahead is named' "$WORK/s6b.out"
expect_tag_absent "$CLONE" v0.4.1 'no tag while ahead'

# Scenario 7: a failing self-test blocks and its tail is shown; only
# test-design-session.sh is ever rerun (scenario 20), so this one ran once.
make_repo g
post_commits "$CLONE" 'post one'
STUB_FAIL=scripts/test-board.sh
STUB_LOG=$WORK/stub-g.log
: > "$STUB_LOG"
run_release "$WORK/s7.out" "$WORK/s7.err" "$CLONE"
expect_exit 1 'a failing self-test blocks the release'
expect_has '自测失败：bash scripts/test-board.sh（退出码 1' 'the failing test is named' "$WORK/s7.out"
expect_has 'stub: simulated failure in scripts/test-board.sh' "the failing test's output is shown" "$WORK/s7.out"
expect_has '自测失败：bash scripts/test-board.sh（退出码 1）' 'the failure is a blocking reason' "$WORK/s7.out"
expect_not_has '重跑' 'a suite other than the flaky one is not rerun' "$WORK/s7.out"
expect_count 8 'the failing suite ran once and nothing after it ran' "$STUB_LOG"
expect_has '会发布的版本：v0.4.1' 'a self-test failure still reports the version it computed' "$WORK/s7.out"
expect_tag_absent "$CLONE" v0.4.1 'no tag after a failing self-test'
STUB_FAIL=

# Scenario 8: nothing past the latest tag → nothing to release, exit 0.
make_repo h
run_release "$WORK/s8.out" "$WORK/s8.err" "$CLONE"
expect_exit 0 'nothing to release exits zero'
expect_has '👉 无可发布内容：main 与最新 tag v0.4.0 之间没有新提交' 'nothing to release is said' "$WORK/s8.out"
expect_not_has '自测' 'nothing to release runs no self-test' "$WORK/s8.out"
expect_tag_absent "$CLONE" v0.4.1 'nothing to release tags nothing'

# Scenario 9: the remote rejects the push → the local tag is deleted again.
make_repo i
post_commits "$CLONE" 'post one'
mkdir -p "$ORIGIN/hooks"
printf '%s\n' '#!/bin/sh' 'echo "rejected by test hook" >&2' 'exit 1' > "$ORIGIN/hooks/pre-receive"
chmod +x "$ORIGIN/hooks/pre-receive"
run_release "$WORK/s9.out" "$WORK/s9.err" "$CLONE"
expect_exit 1 'a rejected push exits 1'
expect_has '推送 v0.4.1 失败，已删掉本地刚打的 tag，没有重试' 'the rejected push is reported with the cleanup' "$WORK/s9.out"
expect_has 'rejected by test hook' "the push output is shown" "$WORK/s9.out"
expect_tag_absent "$CLONE" v0.4.1 'the local tag is deleted after a rejected push'
expect_tag_absent "$ORIGIN" v0.4.1 'the remote kept no tag'

# Scenario 10: --dry-run reports the version, runs the checks, tags nothing.
make_repo j
post_commits "$CLONE" 'post one'
run_release "$WORK/s10.out" "$WORK/s10.err" "$CLONE" --dry-run
expect_exit 0 'a dry-run exits zero when it would release'
expect_has '👉 会发布 v0.4.1（--dry-run：没有打 tag、没有推送）' 'the dry-run names the version' "$WORK/s10.out"
expect_has '自测 '"$TEST_COUNT"' 项全部通过' 'the dry-run runs the self-tests' "$WORK/s10.out"
expect_tag_absent "$CLONE" v0.4.1 'a dry-run tags nothing locally'
expect_tag_absent "$ORIGIN" v0.4.1 'a dry-run pushes nothing'

# Scenario 11: not on the default branch.
make_repo k
post_commits "$CLONE" 'post one'
git -C "$CLONE" checkout -q -b other
run_release "$WORK/s11.out" "$WORK/s11.err" "$CLONE"
expect_exit 1 'another branch blocks the release'
expect_has '当前在分支 other，不在 main' 'the branch is named' "$WORK/s11.out"
expect_tag_absent "$CLONE" v0.4.1 'no tag from another branch'

# Scenario 11b: origin/HEAD is gone — the bare remote's own HEAD names no
# branch, so `git fetch` cannot put it back (Git rebuilds origin/HEAD from the
# remote's HEAD since 2.56) — and the default branch falls back to origin/main,
# then, in a remote with only master, to origin/master. Both must release
# exactly as they do with origin/HEAD present (票 #121).
make_repo s11b
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
git -C "$ORIGIN" symbolic-ref HEAD refs/heads/nonexistent
if git -C "$CLONE" symbolic-ref --short refs/remotes/origin/HEAD >/dev/null 2>&1; then
  git -C "$CLONE" remote set-head origin -d
fi
if git -C "$CLONE" symbolic-ref --short refs/remotes/origin/HEAD >/dev/null 2>&1; then
  record FAIL 'origin/HEAD is gone before the main-fallback run' 'origin/HEAD still exists'
else
  record PASS 'origin/HEAD is gone before the main-fallback run'
fi
run_release "$WORK/s11b-main.out" "$WORK/s11b-main.err" "$CLONE"
expect_exit 0 'without origin/HEAD the release falls back to origin/main'
expect_has '：main 比 v0.4.0' 'the main fallback names the default branch' "$WORK/s11b-main.out"
expect_has '✅ 已发布 v0.4.1' 'the main fallback releases' "$WORK/s11b-main.out"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the main fallback pushed the tag to origin'
if git -C "$CLONE" symbolic-ref --short refs/remotes/origin/HEAD >/dev/null 2>&1; then
  record FAIL 'origin/HEAD stays gone after the main-fallback run' 'origin/HEAD was recreated'
else
  record PASS 'origin/HEAD stays gone after the main-fallback run'
fi

# The master-only remote, built by hand because make_repo's fixture is main.
ORIGIN=$WORK/repos/s11bm/origin.git
CLONE=$WORK/repos/s11bm/work
mkdir -p "$ORIGIN"
git init -q --bare -b master "$ORIGIN"
git clone -q "$ORIGIN" "$CLONE" 2>/dev/null
git -C "$CLONE" config user.name test
git -C "$CLONE" config user.email test@example.com
install_stubs "$CLONE"
cp "$WORK/tests.txt" "$CLONE/.release-tests"
(
  cd "$CLONE"
  git add -A
  commit_at 2026-11-20T00:00:00Z 'base with test stubs'
  git tag -a v0.4.0 -m 'v0.4.0：base'
  git push -q origin master
  git push -q origin v0.4.0
  commit_at 2026-11-28T00:00:00Z 'post one'
  git push -q origin master
)
git -C "$ORIGIN" symbolic-ref HEAD refs/heads/nonexistent
if git -C "$CLONE" symbolic-ref --short refs/remotes/origin/HEAD >/dev/null 2>&1; then
  git -C "$CLONE" remote set-head origin -d
fi
if git -C "$CLONE" symbolic-ref --short refs/remotes/origin/HEAD >/dev/null 2>&1; then
  record FAIL 'origin/HEAD is gone before the master-fallback run' 'origin/HEAD still exists'
else
  record PASS 'origin/HEAD is gone before the master-fallback run'
fi
run_release "$WORK/s11b-master.out" "$WORK/s11b-master.err" "$CLONE"
expect_exit 0 'without origin/HEAD or origin/main the release falls back to origin/master'
expect_has '：master 比 v0.4.0' 'the master fallback names the default branch' "$WORK/s11b-master.out"
expect_has '✅ 已发布 v0.4.1' 'the master fallback releases' "$WORK/s11b-master.out"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the master fallback pushed the tag to origin'

# Scenario 12: the computed version already exists as a tag (here on a side
# branch main never reached, so describe does not see it) → no same-named tag.
make_repo l
post_commits "$CLONE" 'post one'
(
  cd "$CLONE"
  git branch side v0.4.0
  git tag v0.4.1 side
)
run_release "$WORK/s12.out" "$WORK/s12.err" "$CLONE"
expect_exit 1 'an existing tag of the same name blocks'
expect_has 'tag v0.4.1 已经存在，不发同名 tag' 'the existing tag is named' "$WORK/s12.out"

# Scenario 13: the graph cannot be read → blocked, nothing tagged.
make_repo m
post_commits "$CLONE" 'post one'
export CR_GH_GRAPH_FAIL=1
run_release "$WORK/s13.out" "$WORK/s13.err" "$CLONE"
unset CR_GH_GRAPH_FAIL
expect_exit 1 'an unreadable graph blocks the release'
expect_has 'pipeline-status.sh --graph 失败' 'the graph failure is named' "$WORK/s13.out"
expect_tag_absent "$CLONE" v0.4.1 'no tag when the graph is unreadable'

# Scenario 14: origin/main moves while the self-tests run (one stub pushes a
# commit) → the commit that was checked is no longer origin/main: no tag.
make_repo n
post_commits "$CLONE" 'post one'
STUB_PUSH=scripts/test-board.sh
run_release "$WORK/s14.out" "$WORK/s14.err" "$CLONE"
expect_exit 1 'origin moving during the self-tests blocks the release'
expect_has '检查期间 origin/main 又动了' 'the moved default branch is named' "$WORK/s14.out"
expect_tag_absent "$CLONE" v0.4.1 'no tag after origin moved'
expect_tag_absent "$ORIGIN" v0.4.1 'nothing pushed after origin moved'
STUB_PUSH=
expect_has '自测 8/32：bash scripts/test-board.sh' 'test progress goes to stderr' "$WORK/s14.err"

# Scenario 15 (①): a managed repository with a .release-tests of its own —
# comments and blank lines skipped — runs those commands in file order, split on
# whitespace without a shell (a line-end comment reaches the command as
# arguments), and releases; the section header names the source, and
# --print-tests prints the same entries in the same order.
cat > "$WORK/custom1.release-tests" <<'EOF'
# managed repository self-tests
  # note
	# note

bash scripts/test-board.sh --flag # 尾注
bash scripts/test-pipeline-status.sh
EOF
make_repo t1 "$WORK/custom1.release-tests"
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=$WORK/stub-t1.log
: > "$STUB_LOG"
STUB_ARG_LOG=$WORK/args-t1.log
: > "$STUB_ARG_LOG"
run_release "$WORK/s15.out" "$WORK/s15.err" "$CLONE"
STUB_ARG_LOG=
expect_exit 0 'a managed repository runs its .release-tests and releases'
expect_has '✅ 已发布 v0.4.1' 'a managed repository release names the version' "$WORK/s15.out"
expect_has '自测 2 项（仓库根的 .release-tests' 'the header names .release-tests as the source' "$WORK/s15.out"
expect_has '自测 2 项全部通过' 'the managed summary counts its two entries' "$WORK/s15.out"
expect_count 2 'a managed repository ran its two listed commands' "$STUB_LOG"
printf 'scripts/test-board.sh\nscripts/test-pipeline-status.sh\n' > "$WORK/expected-t1.txt"
if cmp -s "$WORK/expected-t1.txt" "$STUB_LOG"; then
  record PASS 'a managed repository ran its commands in file order'
else
  record FAIL 'a managed repository ran its commands in file order' "log $STUB_LOG vs $WORK/expected-t1.txt"
fi
expect_has 'scripts/test-board.sh:--flag # 尾注' 'a line-end comment reaches the command as arguments, not a comment' "$WORK/args-t1.log"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the managed release tagged the remote'
run_release "$WORK/s15p.out" "$WORK/s15p.err" --print-tests "$CLONE"
expect_exit 0 '--print-tests on a managed repository exits zero'
expect_count 2 '--print-tests lists the managed entries' "$WORK/s15p.out"
printf 'bash scripts/test-board.sh --flag # 尾注\nbash scripts/test-pipeline-status.sh\n' > "$WORK/expected-t1-print.txt"
if cmp -s "$WORK/expected-t1-print.txt" "$WORK/s15p.out"; then
  record PASS '--print-tests prints the managed entries in order, comments and blanks skipped'
else
  record FAIL '--print-tests prints the managed entries in order, comments and blanks skipped' \
    "diff: $(diff "$WORK/expected-t1-print.txt" "$WORK/s15p.out" | head -n 6 | tr '\n' '|')"
fi
expect_not_has 'managed repository self-tests' '--print-tests skips comment lines' "$WORK/s15p.out"

# Scenario 16 (②): a managed entry that fails runs once only — the flash skip
# and the rerun are the skill's own list's exceptions and do not leak here — is
# named with its output tail, and nothing after it runs.
cat > "$WORK/custom2.release-tests" <<'EOF'
bash find-next/scripts/test-publish-batch.sh
bash scripts/test-design-session.sh
bash scripts/test-board.sh
EOF
make_repo t2 "$WORK/custom2.release-tests"
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=$WORK/stub-t2.log
: > "$STUB_LOG"
STUB_FAIL=scripts/test-design-session.sh
run_release "$WORK/s16.out" "$WORK/s16.err" "$CLONE"
STUB_FAIL=
expect_exit 1 'a failing managed self-test blocks the release'
expect_has '自测失败：bash scripts/test-design-session.sh（退出码 1' 'the failing managed test is named' "$WORK/s16.out"
expect_has 'stub: simulated failure in scripts/test-design-session.sh' "the failing managed test's output tail is shown" "$WORK/s16.out"
expect_not_has '重跑' 'a managed .release-tests entry is never rerun' "$WORK/s16.out"
expect_count 2 'the failing managed test ran once and nothing after it ran' "$STUB_LOG"
expect_tag_absent "$ORIGIN" v0.4.1 'nothing pushed after a managed failure'

# Scenario 17 (③): a managed repository with no .release-tests is blocked
# before any self-test runs, named among the reasons (with the version it would
# have released), by --dry-run too, and --print-tests prints nothing on stdout,
# says why on stderr and exits 1.
make_repo_without_tests t3
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=$WORK/stub-t3.log
: > "$STUB_LOG"
run_release "$WORK/s17.out" "$WORK/s17.err" "$CLONE"
expect_exit 1 'a managed repository with no .release-tests is blocked'
expect_has '仓库 origin 没有 .release-tests，release.sh 不知道发布前跑什么自测；在仓库根加该文件（每行一条命令）后重跑' 'the missing list is named as a blocking reason, with the repository name' "$WORK/s17.out"
expect_has '（已有挡住的原因，自测没有跑）' 'the blocked release skipped the self-tests' "$WORK/s17.out"
expect_has '会发布的版本：v0.4.1' 'the blocked path names the version it would release' "$WORK/s17.out"
expect_count 0 'no stub ran when the list is missing' "$STUB_LOG"
expect_tag_absent "$ORIGIN" v0.4.1 'nothing pushed when the list is missing'
run_release "$WORK/s17b.out" "$WORK/s17b.err" "$CLONE" --dry-run
expect_exit 1 'a dry-run with a missing list is blocked too'
expect_has '仓库 origin 没有 .release-tests，release.sh 不知道发布前跑什么自测；在仓库根加该文件（每行一条命令）后重跑' 'a blocked dry-run names the missing list' "$WORK/s17b.out"
expect_has '会发布的版本：v0.4.1（被挡住，没有打 tag）' 'a blocked dry-run names the version it would release' "$WORK/s17b.out"
expect_tag_absent "$CLONE" v0.4.1 'a dry-run with a missing list tags nothing'
run_release "$WORK/s17p.out" "$WORK/s17p.err" --print-tests "$CLONE"
expect_exit 1 '--print-tests with a missing list exits 1'
expect_count 0 '--print-tests prints nothing on stdout when the list is missing' "$WORK/s17p.out"
expect_has '仓库 origin 没有 .release-tests，release.sh 不知道发布前跑什么自测；在仓库根加该文件（每行一条命令）后重跑' '--print-tests says why on stderr, with the repository name' "$WORK/s17p.err"

# Scenario 18 (④): a .release-tests of only comments and blank lines is empty
# after the filter and blocks exactly like a missing one; --print-tests prints
# nothing on stdout, says why on stderr and exits 1, as for the missing one.
printf '# nothing to run\n\n   \n# still nothing\n  # note\n' > "$WORK/empty.release-tests"
make_repo t4 "$WORK/empty.release-tests"
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=$WORK/stub-t4.log
: > "$STUB_LOG"
run_release "$WORK/s18.out" "$WORK/s18.err" "$CLONE"
expect_exit 1 'a .release-tests with only comments and blanks is blocked like a missing one'
expect_has '没有 .release-tests，release.sh 不知道发布前跑什么自测' 'an effectively empty list is named as a blocking reason' "$WORK/s18.out"
expect_count 0 'no stub ran for an effectively empty list' "$STUB_LOG"
expect_tag_absent "$ORIGIN" v0.4.1 'nothing pushed for an effectively empty list'
run_release "$WORK/s18p.out" "$WORK/s18p.err" --print-tests "$CLONE"
expect_exit 1 '--print-tests for an effectively empty list exits 1'
expect_count 0 '--print-tests prints nothing on stdout for an effectively empty list' "$WORK/s18p.out"
expect_has '没有 .release-tests，release.sh 不知道发布前跑什么自测' '--print-tests says why on stderr for an effectively empty list' "$WORK/s18p.err"

# The skill's own repository, recognized by real path. These run only where a
# symlink is a symlink (macOS/Linux); on Git Bash `ln -s` deep-copies, so the
# program cannot be reached through a linked path there and they SKIP.
mkdir -p "$WORK/probe-src"
ln -s "$WORK/probe-src" "$WORK/probe-link" 2>/dev/null
if [ -L "$WORK/probe-link" ]; then
  # Scenario 19: in a flash session (FLASH_ORCHESTRATOR=1, the Supervisor's own)
  # the codex V1 entry is skipped with a line saying so — codex-worker.sh refuses
  # to start a worker there, V1 would fail wholesale — and the other entries run
  # in their order; the release goes through (review r2, 取舍 1 = B).
  make_skill_repo o
  post_commits "$CLONE" 'post one'
  GH_DATA=$GH_A
  STUB_LOG=$WORK/stub-o.log
  : > "$STUB_LOG"
  FLASH_ORCHESTRATOR=1
  run_release_as "$CLONE/scripts/release.sh" "$WORK/s19.out" "$WORK/s19.err" "$CLONE"
  FLASH_ORCHESTRATOR=
  expect_exit 0 'a flash session releases past the skipped V1 entry'
  expect_not_has 'scripts/selftest-codex.sh' 'the V1 entry did not run in a flash session' "$STUB_LOG"
  expect_count "$((TEST_COUNT - 1))" 'every other self-test ran in a flash session' "$STUB_LOG"
  grep -v '^scripts/selftest-codex.sh$' "$WORK/expected-order.txt" > "$WORK/expected-order-flash.txt"
  if cmp -s "$WORK/expected-order-flash.txt" "$STUB_LOG"; then
    record PASS 'the other self-tests kept their order in a flash session'
  else
    record FAIL 'the other self-tests kept their order in a flash session' "log $STUB_LOG vs $WORK/expected-order-flash.txt"
  fi
  expect_has '跳过：bash scripts/selftest-codex.sh --only V1' 'the skipped entry is named' "$WORK/s19.out"
  expect_has "自测 ${TEST_COUNT} 项：$((TEST_COUNT - 1)) 项全部通过，1 项在 flash 会话里跳过" 'the summary line counts the skip' "$WORK/s19.out"
  expect_not_has "自测 ${TEST_COUNT} 项全部通过" 'a flash session does not claim every entry ran' "$WORK/s19.out"
  expect_tag_present "$ORIGIN" v0.4.1 tag 'the release went through in a flash session'

  # Scenario 20: test-design-session.sh fails once — the flap MAINTAINING 第 62 条
  # records — and is rerun once as it stands; the rerun passes, both results are
  # shown and the release goes through (review r2, 取舍 2 = ii).
  make_skill_repo p
  post_commits "$CLONE" 'post one'
  STUB_LOG=$WORK/stub-p.log
  : > "$STUB_LOG"
  STUB_FAIL_ONCE=scripts/test-design-session.sh
  STUB_ONCE_MARKER=$WORK/once-p.marker
  run_release_as "$CLONE/scripts/release.sh" "$WORK/s20.out" "$WORK/s20.err" "$CLONE"
  STUB_FAIL_ONCE=
  expect_exit 0 'a flaky suite that passes on its rerun does not block'
  expect_has '第一次失败（退出码 1）：bash scripts/test-design-session.sh' 'the first failure is shown' "$WORK/s20.out"
  expect_has 'stub: simulated first-run failure in scripts/test-design-session.sh' "the first run's output tail is shown" "$WORK/s20.out"
  expect_has '原样重跑一次' 'the rerun names the record it relies on' "$WORK/s20.out"
  expect_has '重跑通过：bash scripts/test-design-session.sh（退出码 0）' 'the rerun result is shown' "$WORK/s20.out"
  expect_has 'stub: scripts/test-design-session.sh' "the rerun's output tail is shown" "$WORK/s20.out"
  expect_count "$((TEST_COUNT + 1))" 'the flaky suite ran twice, every other entry once' "$STUB_LOG"
  expect_has "自测 ${TEST_COUNT} 项全部通过" 'the summary still counts every entry once' "$WORK/s20.out"
  expect_has '✅ 已发布 v0.4.1' 'the release went through after the rerun passed' "$WORK/s20.out"
  expect_tag_present "$ORIGIN" v0.4.1 tag 'the tag reached the remote after the rerun passed'

  # Scenario 21: the same suite fails twice → blocked like any other failure,
  # both results shown, nothing after it run.
  make_skill_repo q
  post_commits "$CLONE" 'post one'
  STUB_LOG=$WORK/stub-q.log
  : > "$STUB_LOG"
  STUB_FAIL=scripts/test-design-session.sh
  run_release_as "$CLONE/scripts/release.sh" "$WORK/s21.out" "$WORK/s21.err" "$CLONE"
  STUB_FAIL=
  expect_exit 1 'a flaky suite that fails twice blocks the release'
  expect_has '第一次失败（退出码 1）：bash scripts/test-design-session.sh' 'the first failure is shown' "$WORK/s21.out"
  expect_has '重跑仍失败：bash scripts/test-design-session.sh（退出码 1）' 'the second failure is shown' "$WORK/s21.out"
  expect_has '自测失败：bash scripts/test-design-session.sh（退出码 1）' 'the second failure is the blocking reason' "$WORK/s21.out"
  expect_has '会发布的版本：v0.4.1' 'the blocked path still reports the version' "$WORK/s21.out"
  expect_count 19 'the suite ran twice and nothing after it ran' "$STUB_LOG"
  expect_tag_absent "$ORIGIN" v0.4.1 'nothing pushed after a second failure'
  expect_has '自测 18/32 重跑：bash scripts/test-design-session.sh' 'the rerun is announced on stderr' "$WORK/s21.err"

  # Scenario 22 (⑤): this skill's repository reached through a symlinked path,
  # with no .release-tests — the real-path comparison must still recognize it.
  # --print-tests lists 32 and exits 0; --dry-run releases and never names the
  # missing-list reason (a literal comparison would send it into the managed
  # branch and block).
  make_skill_repo r
  post_commits "$CLONE" 'post one'
  GH_DATA=$GH_A
  SKILL_LINK=$WORK/skill-link-r
  ln -s "$CLONE" "$SKILL_LINK"
  run_release_as "$SKILL_LINK/scripts/release.sh" "$WORK/s22p.out" "$WORK/s22p.err" --print-tests "$CLONE"
  expect_exit 0 '--print-tests through a symlinked path exits zero'
  expect_count "$TEST_COUNT" '--print-tests through a symlinked path lists every self-test' "$WORK/s22p.out"
  run_release_as "$SKILL_LINK/scripts/release.sh" "$WORK/s22.out" "$WORK/s22.err" --dry-run "$CLONE"
  expect_exit 0 'a symlinked dry-run of the skill repository is not blocked'
  expect_has '👉 会发布 v0.4.1' 'a symlinked dry-run names the version it would release' "$WORK/s22.out"
  expect_not_has '没有 .release-tests' 'a symlinked run is not sent to the managed branch' "$WORK/s22.out"
else
  printf 'SKIP skill-repository branch (ln -s is not a link here; Windows Git Bash deep-copies)\n'
fi

# Scenario 23 (⑥): --print-tests resolves the repository first, so in a
# non-git directory it is the usual usage error (exit 64) and prints no list.
mkdir -p "$WORK/not-a-repo"
(
  cd "$WORK/not-a-repo" && PATH="$BIN:$PATH" bash "$RELEASE" --print-tests
) > "$WORK/s23.out" 2> "$WORK/s23.err"
RUN_EXIT=$?
expect_exit 64 '--print-tests in a non-git directory exits 64'
expect_count 0 '--print-tests in a non-git directory prints no list' "$WORK/s23.out"
expect_has 'run this script from a git repository' '--print-tests in a non-git directory says so' "$WORK/s23.err"

# ---------------------------------------------------------------- --print-tests
# The list is MAINTAINING「自测」's, in that section's order (第 66 条 (e) names
# the section as the source; review r2, 取舍 5): every bullet's first command,
# entry by entry. The codex self-test's bullet names the script with its
# options — release.sh runs it at V1; the manual L3 bullet names no command.
bash "$RELEASE" --print-tests "$ROOT" > "$WORK/print.out"
RUN_EXIT=$?
expect_exit 0 '--print-tests exits zero'
expect_count "$TEST_COUNT" '--print-tests lists every self-test' "$WORK/print.out"
expect_has 'bash scripts/selftest-codex.sh --only V1' 'the codex self-test runs at V1 only' "$WORK/print.out"
expect_not_has 'test-run-state.sh' '--print-tests mirrors the 自测 list, nothing more' "$WORK/print.out"
awk '/^## 自测$/ { inside = 1; next } /^## / { inside = 0 } inside && /^- \*\*/ { print }' "$ROOT/MAINTAINING.md" |
  sed -nE 's/^- \*\*[^*]*\*\*：`([^`]*)`.*/\1/p' |
  sed -e 's|^scripts/selftest-codex.sh.*|bash scripts/selftest-codex.sh --only V1|' > "$WORK/maintaining-order.txt"
if cmp -s "$WORK/maintaining-order.txt" "$WORK/print.out"; then
  record PASS '--print-tests lists the 自测 commands in that section'"'"'s order'
else
  record FAIL '--print-tests lists the 自测 commands in that section'"'"'s order' \
    "diff (MAINTAINING vs --print-tests): $(diff "$WORK/maintaining-order.txt" "$WORK/print.out" | head -n 6 | tr '\n' '|')"
fi

# ---------------------------------------------------------------- usage errors
run_release "$WORK/u1.out" "$WORK/u1.err" "$CLONE" --bogus
expect_exit 64 'unknown option exits 64'
run_release "$WORK/u2.out" "$WORK/u2.err" "$CLONE" "$CLONE" extra
expect_exit 64 'extra positional exits 64'
run_release "$WORK/u3.out" "$WORK/u3.err" --help
expect_exit 0 'help exits zero'
expect_has 'Usage: release.sh' 'help prints usage' "$WORK/u3.out"
run_release "$WORK/u4.out" "$WORK/u4.err" "$WORK/no-such-repo"
expect_exit 64 'a directory that is no repository exits 64'

printf 'Summary: %d passed, %d failed\n' "$PASSED" "$FAILED"
printf 'RELEASE_COUNT=%d\n' "$PASSED"
[ "$FAILED" -eq 0 ] || printf 'RELEASE_FAILED=%d\n' "$FAILED"
printf 'Scratch retained: %s\n' "$WORK"
[ "$FAILED" -eq 0 ]

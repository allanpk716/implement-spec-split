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
# shellcheck source=lib-platform.sh
source "$ROOT/scripts/lib-platform.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/release-test.XXXXXX")
WORK=$(cd "$WORK" && pwd)
BIN=$WORK/bin

# probe_dir_link <target> <link> / probe_unlink_dir <link>: the platform's own
# directory-link primitive, called directly and never through release.sh's
# platform_link_dir. Scenario 22's capability probe: if this works, the platform
# can make a link and a product-side failure is the product's; if it does not,
# the scenario legitimately SKIPs with a reason (票 #212、#267). The `//J` escape
# is the raw cmd spelling Git Bash passes through unmangled, as in
# lib-platform.sh.
probe_dir_link() { # <target> <link>
  local target=$1 link=$2
  if platform_is_windows; then
    command -v cmd >/dev/null 2>&1 || return 1
    cmd //c mklink //J "$(platform_win_path "$link")" "$(platform_win_path "$target")" >/dev/null 2>&1
  else
    ln -s "$target" "$link" >/dev/null 2>&1
  fi
}

probe_unlink_dir() { # <link>
  local link=$1
  if platform_is_windows; then
    cmd //c rmdir "$(platform_win_path "$link")" >/dev/null 2>&1
  else
    rm -f "$link" 2>/dev/null
  fi
}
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

# Counts leftover graph stderr temporary files (票 #233) in a test-owned TMPDIR:
# the self-test logs kept by design carry other names, so the prefix tells them
# apart without scanning the whole disk.
expect_no_graph_err_files() { # dir name
  local dir=$1 name=$2 n
  n=$(find "$dir" -maxdepth 1 -name 'implement-spec-split-release-graph-err.*' 2>/dev/null |
    wc -l | tr -d ' ')
  if [ "$n" = 0 ]; then
    record PASS "$name"
  else
    record FAIL "$name" "$n leftover graph stderr file(s)"
  fi
}

mkdir -p "$BIN"

cp "$ROOT/scripts/testing/fake-gh.sh" "$BIN/gh"
chmod +x "$BIN/gh"

commit_at() {
  date=$1
  message=$2
  GIT_AUTHOR_DATE="$date" GIT_COMMITTER_DATE="$date" \
    git commit -q --allow-empty -m "$message"
}

# Records whether origin/HEAD is gone, under the caller's name.
origin_head_gone() { # clone name [failure message]
  if git -C "$1" symbolic-ref --short refs/remotes/origin/HEAD >/dev/null 2>&1; then
    record FAIL "$2" "${3:-origin/HEAD still exists}"
  else
    record PASS "$2"
  fi
}

# Takes origin/HEAD away: the bare remote's own HEAD names no branch, so a
# `git fetch` cannot put it back (Git rebuilds origin/HEAD from the remote's
# HEAD since 2.56), and the local remote-tracking ref is dropped. Records
# whether it is gone, under the caller's name.
remove_origin_head() { # origin clone name
  git -C "$1" symbolic-ref HEAD refs/heads/nonexistent
  if git -C "$2" symbolic-ref --short refs/remotes/origin/HEAD >/dev/null 2>&1; then
    git -C "$2" remote set-head origin -d
  fi
  origin_head_gone "$2" "$3"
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

# test-all.sh's two exceptions are literal command strings (V1_TEST, FLAKY_TEST):
# if the list ever respells either, the flash skip and the rerun would go quiet
# with nothing failing. Require both verbatim in the printed list (票 #112; the
# exceptions now live in test-all.sh, 票 #196).
for expected_exception in 'bash scripts/selftest-codex.sh --only V1' 'bash scripts/test-design-session.sh'; do
  if grep -Fxq -- "$expected_exception" "$WORK/tests.txt"; then
    record PASS "the list carries release.sh's exception verbatim: ${expected_exception}"
  else
    record FAIL "the list carries release.sh's exception verbatim: ${expected_exception}" 'not in --print-tests output'
  fi
done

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
      python*\ *)
        cat > "$clone/$path" <<PYSTUB
import os
import sys
print("stub: $path")
log = os.environ.get("RELEASE_STUB_LOG")
if log:
    # newline="\n" keeps the appended line at one byte: a text-mode open on
    # Windows writes the \n as \r\n, and the set comparison below sorts the
    # whole log against the LF-terminated expected list, so one \r line made
    # "every listed self-test ran exactly once" fail on Windows while the line
    # count still matched (run 49034134001). The bash and node stubs append LF.
    with open(log, "a", newline="\n") as handle:
        handle.write("$path\n")
if os.environ.get("RELEASE_STUB_FAIL") == "$path":
    print("stub: simulated failure in $path")
    print("stub: second context line")
    sys.exit(1)
sys.exit(0)
PYSTUB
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
# is given, a .release-tests copied from it (by default the 39 stub commands, so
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
# This list is hand-copied. release.sh names six of them directly — itself (the
# script under test), completion-report.sh, pipeline-status.sh, claim.sh,
# lib-git.sh and lib-labels.sh — and the other five arrive through them:
# completion-report.sh → grill-status.sh and claim.sh; pipeline-status.sh →
# pid-start.sh and lib-orca.sh (it sources lib-labels.sh too); claim.sh →
# lock.sh and lib-owner.sh; lock.sh → lib-owner.sh. lib-state.js arrives through
# pipeline-status.sh and completion-report.sh (the state model, 票 #224).
# lib-platform.sh is sourced by
# release.sh (the one place the Python interpreter name and the platform rules
# live, 票 #112), so the clone needs that copy too. test-all.sh is not copied:
# make_skill_repo installs a stub of it (below) so the skill branch's local
# fallback is observable without running the real list. Add every new source of
# any of these scripts here too, or the skill-repo scenarios go red without
# saying why.
HERE_CLOSURE='release.sh completion-report.sh grill-status.sh pipeline-status.sh pid-start.sh lib-orca.sh claim.sh lock.sh lib-owner.sh lib-git.sh lib-labels.sh lib-platform.sh lib-state.js'

make_skill_repo() { # name [broken-list|empty-list] → sets ORIGIN and CLONE
  local name=$1 path
  make_bare_clone "$name"
  mkdir -p "$CLONE/scripts"
  for path in $HERE_CLOSURE; do
    cp -p "$ROOT/scripts/$path" "$CLONE/scripts/$path"
  done
  write_test_all_stub
  # The release gate reads its list from test-all.sh. These two rewrites are for
  # the S1 scenarios: a list that errors, and one that exits clean with nothing
  # in it; neither may release (票 #112).
  case "${2:-}" in
    broken-list) printf '#!/usr/bin/env bash\nexit 1\n' > "$CLONE/scripts/test-all.sh" ;;
    empty-list) printf '#!/usr/bin/env bash\nexit 0\n' > "$CLONE/scripts/test-all.sh" ;;
  esac
  install_stubs "$CLONE"
  commit_base 'base: release.sh closure and test stubs'
}

# A test-all stub for the skill-repository fixtures: `--print-tests` prints the
# real 39-command list; any other invocation is the local fallback, recording its
# argv and whether TEST_ALL_LIST_FILE was unset (release.sh must drop it), then
# exiting RELEASE_TEST_ALL_EXIT. That makes "the fallback ran test-all.sh -j and
# its exit code is the gate" observable without running the real suites (票 #196).
write_test_all_stub() {
  cat > "$CLONE/scripts/test-all.sh" <<STUB
#!/usr/bin/env bash
if [ "\${1:-}" = --print-tests ]; then
  cat "$WORK/tests.txt"
  exit 0
fi
[ -n "\${RELEASE_TEST_ALL_ARG_LOG:-}" ] && printf 'test-all:%s\n' "\$*" >> "\$RELEASE_TEST_ALL_ARG_LOG"
[ -n "\${RELEASE_TEST_ALL_ENV_LOG:-}" ] && printf 'TEST_ALL_LIST_FILE=%s DELEGATE_GUARD_DISABLE=%s\n' "\${TEST_ALL_LIST_FILE:-unset}" "\${DELEGATE_GUARD_DISABLE:-unset}" >> "\$RELEASE_TEST_ALL_ENV_LOG"
if [ "\${RELEASE_TEST_ALL_RERUN:-0}" = 1 ]; then
  echo "[19/39] 第一次失败（退出码 1）：bash scripts/test-design-session.sh，输出末尾："
  echo "        first attempt: flap marker"
  echo "[19/39] 重跑仍失败  bash scripts/test-design-session.sh（退出码 1）"
  echo "        retry failure: still-broken marker"
fi
if [ "\${RELEASE_TEST_ALL_EXIT:-0}" -ne 0 ]; then
  echo "[3/39] FAIL  bash scripts/test-early.sh（退出码 \${RELEASE_TEST_ALL_EXIT}）"
  echo "        test-all stub: simulated failure"
  echo "        test-all stub: second context line"
  exit "\$RELEASE_TEST_ALL_EXIT"
fi
if [ "\${RELEASE_TEST_ALL_SKIP:-0}" = 1 ]; then
  echo "[26/39] SKIP  bash scripts/selftest-codex.sh --only V1（flash 会话：stub skip reason）"
  echo "test-all.sh: 自测 39 项：38 项通过，1 项跳过"
fi
echo "test-all stub: ok"
exit 0
STUB
  chmod +x "$CLONE/scripts/test-all.sh"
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
      CR_GH_REPO="release-demo/proxy-hub" \
      FLASH_ORCHESTRATOR="${FLASH_ORCHESTRATOR:-}" \
      RELEASE_STUB_LOG="${STUB_LOG:-}" \
      RELEASE_STUB_ARG_LOG="${STUB_ARG_LOG:-}" \
      RELEASE_STUB_FAIL="${STUB_FAIL:-}" \
      RELEASE_STUB_FAIL_ONCE="${STUB_FAIL_ONCE:-}" \
      RELEASE_STUB_ONCE_MARKER="${STUB_ONCE_MARKER:-}" \
      RELEASE_STUB_PUSH="${STUB_PUSH:-}" \
      FAKE_GH_CALL_LOG="${GH_CALL_LOG:-}" \
      FAKE_GH_RUN_LIST_FAIL="${GH_RUN_LIST_FAIL:-}" \
      FAKE_GH_RUN_MISSING="${GH_RUN_MISSING:-}" \
      FAKE_GH_RUN_VIEW_FAIL="${GH_RUN_VIEW_FAIL:-}" \
      FAKE_GH_AFTER_RUN_LIST="${GH_AFTER_RUN_LIST:-}" \
      FAKE_GH_CI_DIR="${GH_CI_DIR:-}" \
      FAKE_GH_RUN_ID="${GH_RUN_ID:-}" \
      FAKE_GH_RUN_URL="${GH_RUN_URL:-}" \
      FAKE_GH_RUN_STATUS="${GH_RUN_STATUS:-}" \
      RELEASE_TEST_ALL_EXIT="${TEST_ALL_EXIT:-0}" \
      RELEASE_TEST_ALL_RERUN="${TEST_ALL_RERUN:-0}" \
      RELEASE_TEST_ALL_SKIP="${TEST_ALL_SKIP:-0}" \
      RELEASE_TEST_ALL_ARG_LOG="${TEST_ALL_ARG_LOG:-}" \
      RELEASE_TEST_ALL_ENV_LOG="${TEST_ALL_ENV_LOG:-}" \
      ISS_RELEASE_CI_POLL_SECONDS="${CI_POLL_SECONDS:-}" \
      ISS_RELEASE_CI_TIMEOUT_SECONDS="${CI_TIMEOUT_SECONDS:-}" \
        bash "$script" "$@"
  ) > "$out" 2> "$err"
  RUN_EXIT=$?
}

run_release() { # out stderr -- args...
  run_release_as "$RELEASE" "$@"
}

# Runs a command with TMPDIR set to a test-owned directory (or a path mktemp
# cannot use), then restores the caller's value: the graph stderr temporary
# file and the self-test logs land where the test can count them (票 #233).
with_tmpdir() { # dir command...
  local dir=$1 saved=${TMPDIR-} had=${TMPDIR+x} rc
  shift
  TMPDIR=$dir
  export TMPDIR
  "$@"
  rc=$?
  if [ -n "$had" ]; then TMPDIR=$saved; export TMPDIR; else unset TMPDIR; fi
  return "$rc"
}

# A skill-repository fixture whose pipeline-status.sh --graph is a stub, so the
# graph step's producer or its JSON parser fails in a controlled way (票 #233).
# Sets ORIGIN and CLONE by hand instead of calling make_skill_repo: that helper
# ends with commit_base, but every mode below overwrites scripts/pipeline-status.sh
# with a stub that must be in the base commit. So the same pre-commit setup
# (make_bare_clone, HERE_CLOSURE copy, test-all stub, install_stubs) is repeated
# here, and the mode-specific overwrite lands before commit_base. mode:
#   truncated  exit 0 with invalid JSON → the parse sub-step fails
#   empty-fail exit 1 with no stderr → the reason must stay verbatim
#   noise-ok   exit 0 with valid JSON and a stderr line → the success path
#   many-fail  exit 1 with more than three stderr lines, one carrying a tab and
#              an ESC, one longer than 200 ASCII characters → the summary's
#              three-line, cleaned, cut shape (票 #233; 票 #231 审查 P1)
make_graph_stub_repo() { # name mode
  local name=$1 mode=$2 path
  make_bare_clone "$name"
  mkdir -p "$CLONE/scripts"
  for path in $HERE_CLOSURE; do
    cp -p "$ROOT/scripts/$path" "$CLONE/scripts/$path"
  done
  write_test_all_stub
  install_stubs "$CLONE"
  case "$mode" in
    truncated)
      cat > "$CLONE/scripts/pipeline-status.sh" <<'STUB'
#!/usr/bin/env bash
printf '{"specs":['
exit 0
STUB
      ;;
    empty-fail)
      cat > "$CLONE/scripts/pipeline-status.sh" <<'STUB'
#!/usr/bin/env bash
exit 1
STUB
      ;;
    noise-ok)
      cat > "$CLONE/scripts/pipeline-status.sh" <<'STUB'
#!/usr/bin/env bash
printf 'graph stub: noise on stderr\n' >&2
printf '{"specs":[]}\n'
exit 0
STUB
      ;;
    many-fail)
      cat > "$CLONE/scripts/pipeline-status.sh" <<'STUB'
#!/usr/bin/env bash
printf 'first line: alpha\n' >&2
printf 'second:\twith\ttabs \033[31mred\033[0m end\n' >&2
{
  printf 'long:'
  printf 'a%.0s' {1..250}
  printf '\n'
} >&2
printf 'fourth line must not enter\n' >&2
exit 1
STUB
      ;;
  esac
  chmod +x "$CLONE/scripts/pipeline-status.sh"
  commit_base 'base: stubbed graph producer'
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
# release 的本机自测走 test-all.sh -j：并行段按清单顺序派发，但同一批的启动
# 顺序与各 stub 对日志的追加顺序都不在承诺之内，Windows/MSYS 的进程生成慢，
# 落进日志的顺序与清单顺序整批漂移（票 #295：计数全对，只有顺序不对）。并行
# 调度语义承诺的是「每项各跑一次」，不是顺序，所以比较的是集合而不是序列；
# 重复跑或漏跑一个都会在这里红。
sort "$WORK/expected-order.txt" > "$WORK/expected-set.txt"
sort "$STUB_LOG" > "$WORK/stub-set.txt"
if cmp -s "$WORK/expected-set.txt" "$WORK/stub-set.txt"; then
  record PASS 'every listed self-test ran exactly once'
else
  record FAIL 'every listed self-test ran exactly once' "log $STUB_LOG vs $WORK/expected-set.txt (stub side: $WORK/stub-set.txt)"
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
expect_count 10 'the failing suite ran once and nothing after it ran' "$STUB_LOG"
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
remove_origin_head "$ORIGIN" "$CLONE" 'origin/HEAD is gone before the main-fallback run'
run_release "$WORK/s11b-main.out" "$WORK/s11b-main.err" "$CLONE"
expect_exit 0 'without origin/HEAD the release falls back to origin/main'
expect_has '：main 比 v0.4.0' 'the main fallback names the default branch' "$WORK/s11b-main.out"
expect_has '✅ 已发布 v0.4.1' 'the main fallback releases' "$WORK/s11b-main.out"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the main fallback pushed the tag to origin'
origin_head_gone "$CLONE" 'origin/HEAD stays gone after the main-fallback run' 'origin/HEAD was recreated'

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
remove_origin_head "$ORIGIN" "$CLONE" 'origin/HEAD is gone before the master-fallback run'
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

# Scenario 13: the graph producer fails → blocked, nothing tagged, and the
# producer's stderr first lines name the cause; no temporary stderr file is left
# behind (票 #233).
make_repo m
post_commits "$CLONE" 'post one'
GRAPH_TMP=$WORK/graph-tmp-s13
mkdir -p "$GRAPH_TMP"
export CR_GH_GRAPH_FAIL=1
with_tmpdir "$GRAPH_TMP" run_release "$WORK/s13.out" "$WORK/s13.err" "$CLONE"
unset CR_GH_GRAPH_FAIL
expect_exit 1 'an unreadable graph blocks the release'
expect_has 'pipeline-status.sh --graph 失败' 'the graph failure is named' "$WORK/s13.out"
expect_has 'fake gh: simulated graph failure' 'the producer stderr enters the blocking reason' "$WORK/s13.out"
# The producer writes one stderr line and pipeline-status's `die` writes
# another; the reason carries both, joined by 「；」 behind the prefix (票 #233;
# 票 #231 审查 P1).
expect_has 'stderr 前 3 行：fake gh: simulated graph failure；pipeline-status: could not detect the GitHub repository with gh repo view' \
  'the two stderr lines join with 「；」 behind the prefix' "$WORK/s13.out"
expect_has '（已有挡住的原因，自测没有跑）' 'an unreadable graph skips the self-tests' "$WORK/s13.out"
expect_tag_absent "$CLONE" v0.4.1 'no tag when the graph is unreadable'
expect_tag_absent "$ORIGIN" v0.4.1 'nothing pushed when the graph is unreadable'
expect_no_graph_err_files "$GRAPH_TMP" 'the graph stderr temp file is removed on the producer-failure path'

# Scenario 13b: the producer exits non-zero with no stderr → the blocking reason
# is the old one verbatim, nothing appended (票 #233).
make_graph_stub_repo g1 empty-fail
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
GRAPH_TMP=$WORK/graph-tmp-g1
mkdir -p "$GRAPH_TMP"
with_tmpdir "$GRAPH_TMP" run_release_as "$CLONE/scripts/release.sh" "$WORK/s13b.out" "$WORK/s13b.err" "$CLONE"
expect_exit 1 'a producer that fails with empty stderr still blocks'
if grep -Fxq -- '   - 规格与票的关系读不到（pipeline-status.sh --graph 失败），确认不了有没有开放的规格' "$WORK/s13b.out"; then
  record PASS 'empty producer stderr keeps the blocking reason verbatim'
else
  record FAIL 'empty producer stderr keeps the blocking reason verbatim'
fi
expect_tag_absent "$ORIGIN" v0.4.1 'nothing pushed when the producer fails with no stderr'
expect_no_graph_err_files "$GRAPH_TMP" 'the graph stderr temp file is removed when stderr is empty'

# Scenario 13c: the producer exits 0 but its output is not valid JSON → the
# reason names the parse failure and the node error's first lines (票 #233).
make_graph_stub_repo g2 truncated
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
GRAPH_TMP=$WORK/graph-tmp-g2
mkdir -p "$GRAPH_TMP"
with_tmpdir "$GRAPH_TMP" run_release_as "$CLONE/scripts/release.sh" "$WORK/s13c.out" "$WORK/s13c.err" "$CLONE"
expect_exit 1 'a graph that is not valid JSON blocks the release'
expect_has 'graph JSON 解析失败' 'the parse failure is named' "$WORK/s13c.out"
expect_has 'Unexpected end of JSON input' 'the node error enters the blocking reason' "$WORK/s13c.out"
expect_has '（已有挡住的原因，自测没有跑）' 'a parse failure skips the self-tests' "$WORK/s13c.out"
expect_tag_absent "$ORIGIN" v0.4.1 'nothing pushed when the graph JSON does not parse'
expect_no_graph_err_files "$GRAPH_TMP" 'the graph stderr temp file is removed on the parse-failure path'

# Scenario 13d: the graph producer writes non-empty stderr and exits 0 → the
# release succeeds and that stderr is not appended anywhere (票 #233).
make_graph_stub_repo g3 noise-ok
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
GRAPH_TMP=$WORK/graph-tmp-g3
mkdir -p "$GRAPH_TMP"
# Prove the stub really writes stderr before asserting the success output does
# not carry it.
( cd "$CLONE" && bash scripts/pipeline-status.sh --graph ) > "$WORK/g3-producer.out" 2> "$WORK/g3-producer.err"
expect_has 'graph stub: noise on stderr' 'the graph stub writes stderr in the success fixture' "$WORK/g3-producer.err"
with_tmpdir "$GRAPH_TMP" run_release_as "$CLONE/scripts/release.sh" "$WORK/s13d.out" "$WORK/s13d.err" "$CLONE" --local-tests
expect_exit 0 'a graph with harmless stderr still releases'
expect_not_has 'graph stub: noise on stderr' 'a successful graph does not append its stderr to the output' "$WORK/s13d.out"
expect_not_has 'graph stub: noise on stderr' 'a successful graph does not leak its stderr' "$WORK/s13d.err"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the successful graph released the tag'
expect_no_graph_err_files "$GRAPH_TMP" 'the graph stderr temp file is removed on the success path'

# Scenario 13e: the graph stderr temporary file cannot be created → the graph
# step blocks with the reason verbatim and releases nothing (票 #233).
make_repo m2
post_commits "$CLONE" 'post one'
GRAPH_TMP=$WORK/graph-tmp-missing
with_tmpdir "$GRAPH_TMP" run_release "$WORK/s13e.out" "$WORK/s13e.err" "$CLONE"
expect_exit 1 'a graph stderr temp file that cannot be created blocks the release'
if grep -Fxq -- '   - 规格与票的关系读不到（pipeline-status.sh --graph 失败），确认不了有没有开放的规格' "$WORK/s13e.out"; then
  record PASS 'the mktemp failure keeps the blocking reason verbatim'
else
  record FAIL 'the mktemp failure keeps the blocking reason verbatim'
fi
expect_has '（已有挡住的原因，自测没有跑）' 'a mktemp failure skips the self-tests' "$WORK/s13e.out"
expect_tag_absent "$ORIGIN" v0.4.1 'nothing pushed when the graph temp file cannot be created'

# Scenario 13f: the producer exits non-zero with more than three stderr lines,
# one carrying a tab and an ESC, one longer than 200 characters → the blocking
# reason carries the first three lines only, tab turned to a space and control
# characters dropped, each line cut to 200 characters, joined by 「；」 into the
# one reason line (票 #233; 票 #231 审查 P1). The long line is ASCII so `cut -c`
# counts the same under any locale (审查 S8).
make_graph_stub_repo g4 many-fail
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
GRAPH_TMP=$WORK/graph-tmp-g4
mkdir -p "$GRAPH_TMP"
with_tmpdir "$GRAPH_TMP" run_release_as "$CLONE/scripts/release.sh" "$WORK/s13f.out" "$WORK/s13f.err" "$CLONE"
expect_exit 1 'more than three stderr lines still block the release'
# 200 characters of the long line: "long:" plus 195 a's.
S13F_LONG200=$(printf 'long:'; printf 'a%.0s' {1..195})
S13F_REASON='   - 规格与票的关系读不到（pipeline-status.sh --graph 失败），确认不了有没有开放的规格；stderr 前 3 行：'
S13F_REASON="${S13F_REASON}first line: alpha；second: with tabs [31mred[0m end；${S13F_LONG200}"
if grep -Fxq -- "$S13F_REASON" "$WORK/s13f.out"; then
  record PASS 'stderr lines are cleaned, cut and joined with 「；」 into one reason line'
else
  record FAIL 'stderr lines are cleaned, cut and joined with 「；」 into one reason line'
fi
expect_not_has 'fourth line must not enter' 'a fourth stderr line stays out of the reason' "$WORK/s13f.out"
# The 201st character proves the cut: with no cut the full long line shows it.
S13F_LONG201=$(printf 'long:'; printf 'a%.0s' {1..196})
expect_not_has "$S13F_LONG201" 'a long stderr line is cut at 200 characters' "$WORK/s13f.out"
expect_no_graph_err_files "$GRAPH_TMP" 'the graph stderr temp file is removed when stderr is long'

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
expect_has "自测 10/${TEST_COUNT}：bash scripts/test-board.sh" 'test progress goes to stderr' "$WORK/s14.err"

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

# The skill's own repository, recognized by real path, first asks CI for a
# clearance (票 #196): required jobs self-tests (ubuntu-latest) and
# self-tests (macos-latest); Windows is reported beside them and never required.
# Without a clearance — a required job failed, was cancelled or is missing, no
# run was found, a gh call failed, or a wait timed out — the release falls back
# to `test-all.sh -j` and takes its exit code as the gate. The fake gh answers
# `gh run list` / `gh run view` from $GH_CI_DIR: its jobs-N file answers the
# N-th `run view`, so a queued run turning green is two rounds with
# CI_POLL_SECONDS=1. These scenarios use the clone directly, so they run on
# every platform, Windows included. Only scenario 22 needs a directory link,
# made with platform_link_dir; only it SKIPs, and only when that cannot make one.
U='self-tests (ubuntu-latest)'
M='self-tests (macos-latest)'
W='self-tests (windows-latest)'

reset_ci_env() {
  GH_CALL_LOG= GH_RUN_LIST_FAIL= GH_RUN_MISSING= GH_RUN_VIEW_FAIL= GH_AFTER_RUN_LIST=
  GH_CI_DIR= GH_RUN_ID= GH_RUN_URL= GH_RUN_STATUS=
  TEST_ALL_EXIT= TEST_ALL_RERUN= TEST_ALL_SKIP= TEST_ALL_ARG_LOG= TEST_ALL_ENV_LOG=
  CI_POLL_SECONDS= CI_TIMEOUT_SECONDS=
}

ci_reset() { # dir → point GH_CI_DIR at a fresh call counter
  GH_CI_DIR=$1
  mkdir -p "$GH_CI_DIR"
  : > "$GH_CI_DIR/calls"
}

ci_jobs() { # dir round triple("name|status|conclusion")...
  local dir=$1 round=$2 triple name rest status conclusion
  shift 2
  : > "$dir/jobs-$round"
  for triple in "$@"; do
    name=${triple%%|*}
    rest=${triple#*|}
    status=${rest%%|*}
    conclusion=${rest#*|}
    printf '%s\t%s\t%s\n' "$name" "$status" "$conclusion" >> "$dir/jobs-$round"
  done
}

# Scenario 19: both required jobs succeeded on the release commit → a clearance,
# the local list is not run, the run is named, Windows is a reference line only.
make_skill_repo o
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
GH_CALL_LOG=$WORK/calls-o.log; : > "$GH_CALL_LOG"
TEST_ALL_ARG_LOG=$WORK/testall-o.log; : > "$TEST_ALL_ARG_LOG"
ci_reset "$WORK/ci-o"
ci_jobs "$WORK/ci-o" 1 "$U|completed|success" "$M|completed|success" "$W|completed|success"
REL_SHA=$(git -C "$CLONE" rev-parse origin/main)
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19.out" "$WORK/s19.err" "$CLONE"
expect_exit 0 'a CI clearance releases the skill repository'
expect_has 'CI 放行：https://ci.example/runs/4242' 'the clearance names the run' "$WORK/s19.out"
expect_has 'Windows 参考：completed / success（不挡发版）' 'the Windows reference line is shown' "$WORK/s19.out"
expect_not_has '退回本机' 'a clearance does not fall back to the local run' "$WORK/s19.out"
expect_count 0 'a clearance runs no local test-all' "$TEST_ALL_ARG_LOG"
expect_has 'run list' 'the clearance asked gh run list' "$GH_CALL_LOG"
expect_has 'run view' 'the clearance read the run jobs' "$GH_CALL_LOG"
# The call log carries the whole argv, so the query itself is pinned: only
# test.yml's push run on the release commit counts (票 #193 审查 Spec (a)2).
expect_has '--workflow test.yml' 'the run query names the test.yml workflow' "$GH_CALL_LOG"
expect_has "--commit $REL_SHA" 'the run query names the release commit' "$GH_CALL_LOG"
expect_has '--event push' 'the run query asks for the push event' "$GH_CALL_LOG"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the clearance released the tag'
reset_ci_env

# Scenario 19b: a managed repository never asks CI — .release-tests is its gate.
make_repo o2
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
reset_ci_env
GH_CALL_LOG=$WORK/calls-o2.log; : > "$GH_CALL_LOG"
run_release "$WORK/s19b.out" "$WORK/s19b.err" "$CLONE"
expect_exit 0 'a managed repository still releases through .release-tests'
expect_count 0 'a managed repository never asks CI for a clearance' "$GH_CALL_LOG"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the managed release tagged the remote'
reset_ci_env

# Scenario 19c: --local-tests does not query CI; it runs test-all.sh -j with
# TEST_ALL_LIST_FILE unset and DELEGATE_GUARD_DISABLE dropped.
make_skill_repo o3
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
GH_CALL_LOG=$WORK/calls-o3.log; : > "$GH_CALL_LOG"
TEST_ALL_ARG_LOG=$WORK/testall-o3.log; : > "$TEST_ALL_ARG_LOG"
TEST_ALL_ENV_LOG=$WORK/testall-o3.env; : > "$TEST_ALL_ENV_LOG"
ci_reset "$WORK/ci-o3"
ci_jobs "$WORK/ci-o3" 1 "$U|completed|success" "$M|completed|success"
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19c.out" "$WORK/s19c.err" "$CLONE" --local-tests
expect_exit 0 '--local-tests releases without a clearance'
expect_count 0 '--local-tests does not call gh run list' "$GH_CALL_LOG"
expect_has '本机自测：--local-tests 指定，不查 CI' '--local-tests says it skipped CI' "$WORK/s19c.out"
expect_has 'test-all:-j' '--local-tests runs test-all.sh with -j' "$TEST_ALL_ARG_LOG"
expect_has 'TEST_ALL_LIST_FILE=unset DELEGATE_GUARD_DISABLE=unset' \
  'the local run drops TEST_ALL_LIST_FILE and DELEGATE_GUARD_DISABLE' "$TEST_ALL_ENV_LOG"
expect_has '本机自测通过（test-all.sh -j）' 'a passing local run is reported' "$WORK/s19c.out"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the local-tests release tagged the remote'
reset_ci_env

# Scenario 19d: --dry-run reports the clearance and tags nothing.
make_skill_repo o4
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
TEST_ALL_ARG_LOG=$WORK/testall-o4.log; : > "$TEST_ALL_ARG_LOG"
ci_reset "$WORK/ci-o4"
ci_jobs "$WORK/ci-o4" 1 "$U|completed|success" "$M|completed|success" "$W|completed|success"
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19d.out" "$WORK/s19d.err" "$CLONE" --dry-run
expect_exit 0 'a dry-run with a clearance exits zero'
expect_has 'CI 放行：https://ci.example/runs/4242' 'a dry-run reports the clearance' "$WORK/s19d.out"
expect_has '👉 会发布 v0.4.1（--dry-run' 'a dry-run names the version it would release' "$WORK/s19d.out"
expect_count 0 'a dry-run with a clearance runs no local test-all' "$TEST_ALL_ARG_LOG"
expect_tag_absent "$CLONE" v0.4.1 'a dry-run with a clearance tags nothing locally'
expect_tag_absent "$ORIGIN" v0.4.1 'a dry-run with a clearance pushes nothing'
reset_ci_env

# Scenario 19e: Windows failed but both required jobs succeeded → still clear,
# with the Windows result on its own reference line.
make_skill_repo o5
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
ci_reset "$WORK/ci-o5"
ci_jobs "$WORK/ci-o5" 1 "$U|completed|success" "$M|completed|success" "$W|completed|failure"
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19e.out" "$WORK/s19e.err" "$CLONE"
expect_exit 0 'a Windows failure does not block a clearance'
expect_has 'CI 放行：https://ci.example/runs/4242' 'the clearance is still reported' "$WORK/s19e.out"
expect_has 'Windows 参考：completed / failure（不挡发版）' 'the Windows failure is a reference line' "$WORK/s19e.out"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the tag went through past a Windows failure'
reset_ci_env

# Scenario 19f: the Windows job is missing → still clear, reference says so.
make_skill_repo o6
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
ci_reset "$WORK/ci-o6"
ci_jobs "$WORK/ci-o6" 1 "$U|completed|success" "$M|completed|success"
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19f.out" "$WORK/s19f.err" "$CLONE"
expect_exit 0 'a missing Windows job does not block a clearance'
expect_has 'Windows 参考：没有 self-tests (windows-latest) 这个 job（不挡发版）' \
  'a missing Windows job is a reference line' "$WORK/s19f.out"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the tag went through without a Windows job'
reset_ci_env

# Scenario 19g: macOS is in progress on the first look and succeeds on the
# second → the release polls and then clears.
make_skill_repo o7
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
TEST_ALL_ARG_LOG=$WORK/testall-o7.log; : > "$TEST_ALL_ARG_LOG"
ci_reset "$WORK/ci-o7"
ci_jobs "$WORK/ci-o7" 1 "$U|completed|success" "$M|in_progress|"
ci_jobs "$WORK/ci-o7" 2 "$U|completed|success" "$M|completed|success"
CI_POLL_SECONDS=1
CI_TIMEOUT_SECONDS=10
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19g.out" "$WORK/s19g.err" "$CLONE"
expect_exit 0 'a queued run that turns green releases'
expect_has 'CI 放行：https://ci.example/runs/4242' 'the polled clearance names the run' "$WORK/s19g.out"
expect_has 'CI 还在跑' 'the poll is announced on stderr' "$WORK/s19g.err"
expect_count 0 'a polled clearance runs no local test-all' "$TEST_ALL_ARG_LOG"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the polled clearance tagged the remote'
reset_ci_env

# Scenario 19h: the run stays in progress past the timeout → fall back to the
# local run, named as a timeout, which then releases.
make_skill_repo o8
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
TEST_ALL_ARG_LOG=$WORK/testall-o8.log; : > "$TEST_ALL_ARG_LOG"
ci_reset "$WORK/ci-o8"
ci_jobs "$WORK/ci-o8" 1 "$U|completed|success" "$M|in_progress|"
CI_POLL_SECONDS=1
CI_TIMEOUT_SECONDS=2
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19h.out" "$WORK/s19h.err" "$CLONE"
expect_exit 0 'a timed-out wait falls back and releases'
expect_has '退回本机自测：等待 CI 超时（2 秒）' 'the timeout fallback is named with its reason' "$WORK/s19h.out"
expect_has 'test-all:-j' 'the timeout fallback ran test-all.sh -j' "$TEST_ALL_ARG_LOG"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the fallback released after a timeout'
reset_ci_env

# Scenario 19i: a required job failed → fall back immediately, named.
make_skill_repo o9
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
TEST_ALL_ARG_LOG=$WORK/testall-o9.log; : > "$TEST_ALL_ARG_LOG"
ci_reset "$WORK/ci-o9"
ci_jobs "$WORK/ci-o9" 1 "$U|completed|failure" "$M|completed|success"
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19i.out" "$WORK/s19i.err" "$CLONE"
expect_exit 0 'a failed required job falls back and releases'
expect_has '退回本机自测：必需 job 未成功：self-tests (ubuntu-latest)（failure）' \
  'the failed required job is named' "$WORK/s19i.out"
expect_has 'Windows 参考：没有 self-tests (windows-latest) 这个 job（不挡发版）' \
  'the fallback still prints the Windows reference line' "$WORK/s19i.out"
expect_has 'test-all:-j' 'the failed-job fallback ran test-all.sh -j' "$TEST_ALL_ARG_LOG"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the failed-job fallback tagged the remote'
reset_ci_env

# Scenario 19j: a required job was cancelled → fall back immediately, named.
make_skill_repo o10
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
ci_reset "$WORK/ci-o10"
ci_jobs "$WORK/ci-o10" 1 "$U|completed|success" "$M|completed|cancelled"
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19j.out" "$WORK/s19j.err" "$CLONE"
expect_exit 0 'a cancelled required job falls back and releases'
expect_has '退回本机自测：必需 job 未成功：self-tests (macos-latest)（cancelled）' \
  'the cancelled required job is named' "$WORK/s19j.out"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the cancelled-job fallback tagged the remote'
reset_ci_env

# Scenario 19k: a required job is missing from the run → fall back, named.
make_skill_repo o11
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
ci_reset "$WORK/ci-o11"
ci_jobs "$WORK/ci-o11" 1 "$M|completed|success"
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19k.out" "$WORK/s19k.err" "$CLONE"
expect_exit 0 'a missing required job falls back and releases'
expect_has '退回本机自测：必需 job 缺失：self-tests (ubuntu-latest)' \
  'the missing required job is named' "$WORK/s19k.out"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the missing-job fallback tagged the remote'
reset_ci_env

# Scenario 19l: no run at all on the release commit → fall back, named.
make_skill_repo o12
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
GH_RUN_MISSING=1
TEST_ALL_ARG_LOG=$WORK/testall-o12.log; : > "$TEST_ALL_ARG_LOG"
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19l.out" "$WORK/s19l.err" "$CLONE"
expect_exit 0 'a missing CI run falls back and releases'
expect_has '退回本机自测：找不到 test.yml 在' 'the missing run is named' "$WORK/s19l.out"
expect_has 'test-all:-j' 'the missing-run fallback ran test-all.sh -j' "$TEST_ALL_ARG_LOG"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the missing-run fallback tagged the remote'
reset_ci_env

# Scenario 19m: gh run list errors → fall back, named as a gh error.
make_skill_repo o13
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
GH_RUN_LIST_FAIL=1
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19m.out" "$WORK/s19m.err" "$CLONE"
expect_exit 0 'a gh run list error falls back and releases'
expect_has '退回本机自测：gh 调用失败' 'the gh run list error is named' "$WORK/s19m.out"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the gh-error fallback tagged the remote'
reset_ci_env

# Scenario 19n: gh run view errors → fall back, named as a gh error.
make_skill_repo o14
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
GH_RUN_VIEW_FAIL=1
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19n.out" "$WORK/s19n.err" "$CLONE"
expect_exit 0 'a gh run view error falls back and releases'
expect_has '退回本机自测：gh 调用失败（gh run view' 'the gh run view error is named' "$WORK/s19n.out"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the view-error fallback tagged the remote'
reset_ci_env

# Scenario 19o: the fallback local run fails → its exit code blocks the release
# and its output tail is shown; no tag is written.
make_skill_repo o15
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
TEST_ALL_EXIT=1
ci_reset "$WORK/ci-o15"
ci_jobs "$WORK/ci-o15" 1 "$U|completed|failure" "$M|completed|success"
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19o.out" "$WORK/s19o.err" "$CLONE"
expect_exit 1 'a failing local fallback blocks the release'
expect_has '本机自测失败（test-all.sh -j 退出码 1）' 'the local failure is named with its exit code' "$WORK/s19o.out"
expect_has '[3/39] FAIL  bash scripts/test-early.sh（退出码 1）' \
  "test-all.sh's FAIL line is relayed" "$WORK/s19o.out"
expect_has 'test-all stub: simulated failure' "the failing entry's tail is shown" "$WORK/s19o.out"
expect_has 'test-all.sh 日志：' 'the fallback prints the test-all.sh log path' "$WORK/s19o.out"
local_log=$(sed -n 's/.*test-all.sh 日志：//p' "$WORK/s19o.out" | head -n 1)
if [ -n "$local_log" ] && [ -f "$local_log" ]; then
  record PASS 'the printed log path points at a real file'
else
  record FAIL 'the printed log path points at a real file' "path=[$local_log]"
fi
expect_has '本机自测失败：scripts/test-all.sh -j（退出码 1）' 'the local failure is a blocking reason' "$WORK/s19o.out"
expect_has '会发布的版本：v0.4.1' 'the blocked path still reports the version' "$WORK/s19o.out"
expect_tag_absent "$ORIGIN" v0.4.1 'nothing pushed after a failing local fallback'
reset_ci_env

# Scenario 19p: the run is still in progress and its matrix has not produced the
# required jobs yet → a missing job is "waiting", not a fallback. The second poll
# brings both jobs in as success, and the run URL (the field after the empty
# conclusion) must survive the tab parsing (票 #193 审查 Spec (c)2,
# Standards 1).
make_skill_repo o16
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
TEST_ALL_ARG_LOG=$WORK/testall-o16.log; : > "$TEST_ALL_ARG_LOG"
ci_reset "$WORK/ci-o16"
: > "$WORK/ci-o16/jobs-1"
ci_jobs "$WORK/ci-o16" 2 "$U|completed|success" "$M|completed|success"
GH_RUN_STATUS=in_progress
CI_POLL_SECONDS=1
CI_TIMEOUT_SECONDS=10
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19p.out" "$WORK/s19p.err" "$CLONE"
expect_exit 0 'a run without its required jobs yet is polled, then clears'
expect_has 'CI 还在跑' 'the missing-job poll is announced' "$WORK/s19p.err"
expect_has 'CI 放行：https://ci.example/runs/4242' \
  'the clearance keeps the run URL past the empty conclusion' "$WORK/s19p.out"
expect_not_has '退回本机' 'a not-yet-expanded run does not fall back' "$WORK/s19p.out"
expect_count 0 'a polled clearance runs no local test-all' "$TEST_ALL_ARG_LOG"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the polled clearance tagged the remote'
reset_ci_env

# Scenario 19q: the run finishes while a required job stays missing → fall back
# at once for the missing job, not wait out the timeout on a stale in_progress
# run status. The poll refreshes the run status along with the jobs (票 #193 审查
# Standards 1).
make_skill_repo o17
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
TEST_ALL_ARG_LOG=$WORK/testall-o17.log; : > "$TEST_ALL_ARG_LOG"
ci_reset "$WORK/ci-o17"
: > "$WORK/ci-o17/jobs-1"
printf 'in_progress\n' > "$WORK/ci-o17/status-1"
printf 'completed\n' > "$WORK/ci-o17/status-2"
ci_jobs "$WORK/ci-o17" 2 "$M|completed|success"
CI_POLL_SECONDS=1
CI_TIMEOUT_SECONDS=10
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19q.out" "$WORK/s19q.err" "$CLONE"
expect_exit 0 'a run that completes with a missing job falls back and releases'
expect_has '退回本机自测：必需 job 缺失：self-tests (ubuntu-latest)' \
  'the finished run falls back on the missing job' "$WORK/s19q.out"
expect_not_has '等待 CI 超时' 'the refreshed run status avoids a stale timeout wait' "$WORK/s19q.out"
expect_has 'test-all:-j' 'the missing-job fallback ran test-all.sh -j' "$TEST_ALL_ARG_LOG"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the missing-job fallback tagged the remote'
reset_ci_env

# Scenario 19r: test-all.sh's rerun still failing → its second failure tail is
# relayed too; that tail is what actually blocked the release (票 #193 审查
# Standards 2).
make_skill_repo o18
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
TEST_ALL_EXIT=1
TEST_ALL_RERUN=1
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19r.out" "$WORK/s19r.err" "$CLONE" --local-tests
expect_exit 1 'a local run whose rerun still fails blocks the release'
expect_has '重跑仍失败  bash scripts/test-design-session.sh（退出码 1）' \
  'the rerun failure line is relayed' "$WORK/s19r.out"
expect_has 'retry failure: still-broken marker' \
  'the rerun failure tail is relayed' "$WORK/s19r.out"
expect_tag_absent "$ORIGIN" v0.4.1 'nothing pushed after a rerun that still failed'
reset_ci_env

# Scenario 19s: a passing local run still relays the flash-skip line and the
# skip count from the log — the visibility GLOSSARY's Release entry promises
# (票 #193 审查 Spec a1).
make_skill_repo o19
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
TEST_ALL_SKIP=1
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19s.out" "$WORK/s19s.err" "$CLONE" --local-tests
expect_exit 0 'a passing local run with a skipped entry releases'
expect_has '本机自测通过（test-all.sh -j）' 'the passing local run is reported' "$WORK/s19s.out"
expect_has 'SKIP  bash scripts/selftest-codex.sh --only V1' \
  'a passing local run relays the flash skip line' "$WORK/s19s.out"
expect_has '1 项跳过' 'a passing local run relays the skip count' "$WORK/s19s.out"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the passing local run tagged the remote'
reset_ci_env

# Scenario 19t: --dry-run waits for CI and then takes the clearance; the same
# wait rules apply as on a real release, and nothing is tagged (票 #193 审查 Spec
# a2).
make_skill_repo o20
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
TEST_ALL_ARG_LOG=$WORK/testall-o20.log; : > "$TEST_ALL_ARG_LOG"
ci_reset "$WORK/ci-o20"
ci_jobs "$WORK/ci-o20" 1 "$U|completed|success" "$M|in_progress|"
ci_jobs "$WORK/ci-o20" 2 "$U|completed|success" "$M|completed|success"
CI_POLL_SECONDS=1
CI_TIMEOUT_SECONDS=10
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19t.out" "$WORK/s19t.err" "$CLONE" --dry-run
expect_exit 0 'a dry-run that waits for CI then clears exits zero'
expect_has 'CI 放行：https://ci.example/runs/4242' 'the dry-run polled into a clearance' "$WORK/s19t.out"
expect_has 'CI 还在跑' 'the dry-run announces the CI poll' "$WORK/s19t.err"
expect_has '👉 会发布 v0.4.1（--dry-run' 'the dry-run names the version it would release' "$WORK/s19t.out"
expect_count 0 'a dry-run clearance runs no local test-all' "$TEST_ALL_ARG_LOG"
expect_tag_absent "$CLONE" v0.4.1 'a dry-run clearance tags nothing locally'
expect_tag_absent "$ORIGIN" v0.4.1 'a dry-run clearance pushes nothing'
reset_ci_env

# Scenario 19u: --dry-run waits for CI, times out and falls back to the local
# run; when that passes the dry-run still tags nothing (票 #193 审查 Spec a2).
make_skill_repo o21
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
TEST_ALL_ARG_LOG=$WORK/testall-o21.log; : > "$TEST_ALL_ARG_LOG"
ci_reset "$WORK/ci-o21"
ci_jobs "$WORK/ci-o21" 1 "$U|completed|success" "$M|in_progress|"
CI_POLL_SECONDS=1
CI_TIMEOUT_SECONDS=2
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19u.out" "$WORK/s19u.err" "$CLONE" --dry-run
expect_exit 0 'a dry-run that times out and falls back exits zero when the local run passes'
expect_has '退回本机自测：等待 CI 超时（2 秒）' 'the dry-run names the timeout fallback' "$WORK/s19u.out"
expect_has 'test-all:-j' 'the dry-run timeout fallback ran test-all.sh -j' "$TEST_ALL_ARG_LOG"
expect_has '👉 会发布 v0.4.1（--dry-run' 'the dry-run names the version after its fallback' "$WORK/s19u.out"
expect_tag_absent "$CLONE" v0.4.1 'a dry-run fallback tags nothing locally'
expect_tag_absent "$ORIGIN" v0.4.1 'a dry-run fallback pushes nothing'
reset_ci_env

# Scenario 19v: a required job in a status outside the waiting set (waiting,
# pending, requested, …) falls back at once, named — the poll does not spin to
# the timeout (票 #193 审查 Spec 闭集, 取舍 3 选 A).
make_skill_repo o22
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
TEST_ALL_ARG_LOG=$WORK/testall-o22.log; : > "$TEST_ALL_ARG_LOG"
ci_reset "$WORK/ci-o22"
ci_jobs "$WORK/ci-o22" 1 "$U|waiting|" "$M|completed|success"
CI_POLL_SECONDS=1
CI_TIMEOUT_SECONDS=10
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19v.out" "$WORK/s19v.err" "$CLONE"
expect_exit 0 'a job outside the waiting set falls back and releases'
expect_has '退回本机自测：必需 job 处于非等待状态：self-tests (ubuntu-latest)（waiting）' \
  'the unexpected job status is named' "$WORK/s19v.out"
expect_not_has '等待 CI 超时' 'an unexpected job status does not spin to the timeout' "$WORK/s19v.out"
expect_has 'test-all:-j' 'the unexpected-status fallback ran test-all.sh -j' "$TEST_ALL_ARG_LOG"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the unexpected-status fallback tagged the remote'
reset_ci_env

# Scenario 19w: the clearance arrives, then origin/main moves before the tag
# section's fetch — the commit that was checked is no longer origin/main, so
# the release is blocked exactly as when the self-tests moved it (票 #193 审查
# Spec (d)4). The fake gh's after-run-list hook pushes from a second clone, so
# only the remote moves.
make_skill_repo o23
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=
reset_ci_env
ci_reset "$WORK/ci-o23"
ci_jobs "$WORK/ci-o23" 1 "$U|completed|success" "$M|completed|success"
git clone -q "$ORIGIN" "$WORK/push-after-clearance-o23" 2>/dev/null
git -C "$WORK/push-after-clearance-o23" config user.name test
git -C "$WORK/push-after-clearance-o23" config user.email test@example.com
cat > "$WORK/after-run-list-o23.sh" <<EOF
#!/usr/bin/env bash
cd "$WORK/push-after-clearance-o23" || exit 1
git commit -q --allow-empty -m 'meanwhile on main after the clearance'
git push -q origin main
EOF
chmod +x "$WORK/after-run-list-o23.sh"
GH_AFTER_RUN_LIST=$WORK/after-run-list-o23.sh
run_release_as "$CLONE/scripts/release.sh" "$WORK/s19w.out" "$WORK/s19w.err" "$CLONE"
expect_exit 1 'origin moving after a clearance blocks the release'
expect_has 'CI 放行：https://ci.example/runs/4242' 'the clearance was granted before the move' "$WORK/s19w.out"
expect_has '检查期间 origin/main 又动了' 'the moved default branch is named after the clearance' "$WORK/s19w.out"
expect_tag_absent "$CLONE" v0.4.1 'no local tag after the post-clearance move'
expect_tag_absent "$ORIGIN" v0.4.1 'nothing pushed after the post-clearance move'
reset_ci_env

  # Scenario 22 (⑤): this skill's repository reached through a directory link,
  # with no .release-tests — the real-path comparison must still recognize it.
  # --print-tests lists every self-test and exits 0; --dry-run releases and never
  # names the missing-list reason (a literal comparison would send it into the
  # managed branch and block). The capability probe runs first, with the
  # platform's own primitive; only when it cannot make a link does this one
  # scenario SKIP with the reason, and nothing else does (票 #112). A probe that
  # works but a platform_link_dir that does not is a product FAIL, not a SKIP
  # (票 #212、#267).
  make_skill_repo r
  post_commits "$CLONE" 'post one'
  GH_DATA=$GH_A
  STUB_LOG=
  reset_ci_env
  ci_reset "$WORK/ci-r"
  ci_jobs "$WORK/ci-r" 1 "$U|completed|success" "$M|completed|success" "$W|completed|success"
  SKILL_LINK=$WORK/skill-link-r
  s22_link=0
  if probe_dir_link "$CLONE" "$SKILL_LINK"; then
    probe_unlink_dir "$SKILL_LINK"
    if platform_link_dir "$CLONE" "$SKILL_LINK" 2>/dev/null; then
      s22_link=1
    else
      record FAIL 'scenario 22 can make the directory link the platform probe just made' 'platform_link_dir failed after the platform probe succeeded'
    fi
  else
    printf 'SKIP scenario 22 (this platform cannot make a directory link here)\n'
  fi
  if [ "$s22_link" -eq 1 ]; then
    run_release_as "$SKILL_LINK/scripts/release.sh" "$WORK/s22p.out" "$WORK/s22p.err" --print-tests "$CLONE"
    expect_exit 0 '--print-tests through a symlinked path exits zero'
    expect_count "$TEST_COUNT" '--print-tests through a symlinked path lists every self-test' "$WORK/s22p.out"
    run_release_as "$SKILL_LINK/scripts/release.sh" "$WORK/s22.out" "$WORK/s22.err" --dry-run "$CLONE"
    expect_exit 0 'a symlinked dry-run of the skill repository is not blocked'
    expect_has '👉 会发布 v0.4.1' 'a symlinked dry-run names the version it would release' "$WORK/s22.out"
    expect_not_has '没有 .release-tests' 'a symlinked run is not sent to the managed branch' "$WORK/s22.out"
  fi

# Scenario 24 (S1, 票 #112): the release gate is never empty. A test-all.sh whose
# --print-tests fails blocks the release and is named; one that exits 0 with no
# output is an empty list and blocks too. Neither runs a stub or tags anything.
make_skill_repo s broken-list
post_commits "$CLONE" 'post one'
GH_DATA=$GH_A
STUB_LOG=$WORK/stub-s.log
: > "$STUB_LOG"
reset_ci_env
run_release_as "$CLONE/scripts/release.sh" "$WORK/s24a.out" "$WORK/s24a.err" "$CLONE"
expect_exit 1 'a failing test-all --print-tests blocks the release'
expect_has '自测清单取不到' 'the failed list is named as the blocking reason' "$WORK/s24a.out"
expect_count 0 'no stub ran for a failed self-test list' "$STUB_LOG"
expect_tag_absent "$ORIGIN" v0.4.1 'nothing pushed when the list cannot be read'

make_skill_repo u empty-list
post_commits "$CLONE" 'post one'
STUB_LOG=$WORK/stub-u.log
: > "$STUB_LOG"
reset_ci_env
run_release_as "$CLONE/scripts/release.sh" "$WORK/s24b.out" "$WORK/s24b.err" "$CLONE"
expect_exit 1 'an empty test-all list blocks the release'
expect_has '自测清单为空' 'the empty list is named as the blocking reason' "$WORK/s24b.out"
expect_count 0 'no stub ran for an empty self-test list' "$STUB_LOG"
expect_tag_absent "$ORIGIN" v0.4.1 'nothing pushed for an empty list'

# Scenario 24c: TEST_ALL_LIST_FILE is test-test-all.sh's seam, not the release
# gate's: a leftover value must not swap the list. With the CI unavailable the
# release falls back to `test-all.sh -j`, and the call must carry the list
# unset (the local run drops the seam) and go through.
printf '# nothing here\n\n' > "$WORK/comment-only.list"
make_skill_repo v
post_commits "$CLONE" 'post one'
STUB_LOG=
reset_ci_env
GH_RUN_LIST_FAIL=1
TEST_ALL_ARG_LOG=$WORK/testall-v.log; : > "$TEST_ALL_ARG_LOG"
TEST_ALL_ENV_LOG=$WORK/testall-v.env; : > "$TEST_ALL_ENV_LOG"
export TEST_ALL_LIST_FILE=$WORK/comment-only.list
run_release_as "$CLONE/scripts/release.sh" "$WORK/s24c.out" "$WORK/s24c.err" "$CLONE"
unset TEST_ALL_LIST_FILE
expect_exit 0 'a leftover TEST_ALL_LIST_FILE does not block or shrink the release gate'
expect_has 'test-all:-j' 'the fallback still runs test-all.sh with -j past the leftover seam' "$TEST_ALL_ARG_LOG"
expect_has 'TEST_ALL_LIST_FILE=unset' 'the fallback drops the leftover TEST_ALL_LIST_FILE' "$TEST_ALL_ENV_LOG"
expect_tag_present "$ORIGIN" v0.4.1 tag 'the release went through with the leftover seam'
reset_ci_env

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
expect_has 'bash find-next/scripts/test-run-state.sh' '--print-tests carries the run-state test now in the 自测 list' "$WORK/print.out"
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

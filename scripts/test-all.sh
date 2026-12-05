#!/usr/bin/env bash
# The one test entry point: every self-test that needs no model, in the order
# MAINTAINING「自测」 lists them. scripts/release.sh takes this same list through
# `--print-tests`, so the commands live here only; scripts/test-release.sh
# compares this list with that section entry by entry (票 #112).
#
# `bash scripts/test-all.sh` runs each command from the repository root with
# DELEGATE_GUARD_DISABLE dropped (the claude-glm launcher exports it, and with
# it delegate-guard allows every write, so its own test would fail for the
# environment alone). Each entry's result is printed (PASS / FAIL), every SKIP
# line an entry prints is shown with its reason, a failure's output tail is
# shown, and the exit code is nonzero when any entry failed. A flash session
# (`FLASH_ORCHESTRATOR=1`, the Supervisor's own) skips the codex V1 entry with a
# line saying why: codex-worker.sh refuses to start a worker there (exit 64), so
# V1 cannot run; CI and the non-flash full run cover it (票 #112). The one suite
# the release gate reruns (test-design-session.sh, MAINTAINING 第 62 条's
# attach-case flap) is rerun here once on failure too, both results printed, so a
# CI run through this entry point is not reddened by that flap (票 #112,
# MAINTAINING 第 66 条). release.sh runs the same commands itself and keeps its
# own two exceptions, so its gate does not depend on this script's copy.
#
# `--print-tests` prints the commands, one per line, in order — the list
# release.sh follows. TEST_ALL_LIST_FILE names a file of commands to use
# instead of the built-in list (scripts/test-test-all.sh's seam); each line is
# one command split on whitespace, blank and `#` lines skipped. An empty list is
# an error in both modes, never a run of nothing that reports success.
#
# A list entry that starts with `python3` runs under `python` where this shell
# has no `python3` but has `python` (Git Bash on Windows runners spells it that
# way): platform_python_command in scripts/lib-platform.sh makes the call, so
# the list keeps one spelling on every platform (票 #112).

set -u

HERE=$(cd "$(dirname "$0")" && pwd -P)
ROOT=$(cd "$HERE/.." && pwd -P)
# shellcheck source=lib-platform.sh
source "$HERE/lib-platform.sh"

# The one entry a flash session skips (see the header). release.sh uses the same
# literal to keep its own skip, and scripts/test-release.sh requires it to appear
# verbatim in --print-tests (票 #112).
V1_TEST='bash scripts/selftest-codex.sh --only V1'
FLASH_SKIP_REASON='flash 会话：codex-worker.sh 在 FLASH_ORCHESTRATOR=1 下拒跑 worker（退出 64），V1 无法运行；由 CI 与非 flash 全量覆盖，与 release.sh 的做法一致'
# The one entry rerun once when it fails: MAINTAINING 第 62 条 records this
# suite's attach case flapping under load and passing on a rerun. release.sh
# keeps the same exception for its own gate; CI runs through this entry point,
# so the rerun lives here too and MAINTAINING 第 66 条 records both (票 #112).
FLAKY_TEST='bash scripts/test-design-session.sh'

# MAINTAINING「自测」, in that section's order, as run from the repository root
# (the forms that section lists: `bash …`, `node …`, `python3 …`; the codex
# self-test at its token-free V1 level). Keep it in step with that section —
# scripts/test-release.sh compares the two entry by entry.
TESTS=(
  'bash find-next/scripts/test-publish-batch.sh'
  'bash find-next/scripts/test-make-batch-briefs.sh'
  'bash scripts/test-pipeline-status.sh'
  'bash scripts/test-frontier.sh'
  'bash scripts/test-landing-check.sh'
  'node hooks/test-unattended-stop-guard.js'
  'bash scripts/test-keeper.sh'
  'bash scripts/test-board.sh'
  'bash scripts/test-run-phase.sh'
  'bash scripts/test-run-watchdog.sh'
  'node hooks/test-delegate-guard.js'
  'node hooks/test-subagent-guard.js'
  'node hooks/test-unattended-ask-guard.js'
  'node hooks/test-land-push-guard.js'
  'bash scripts/test-doctor.sh'
  'bash scripts/test-install.sh'
  'bash scripts/test-locks.sh'
  'bash scripts/test-design-session.sh'
  'bash scripts/test-lib-orca.sh'
  'bash scripts/test-close-self.sh'
  'bash scripts/test-sweep-worktrees.sh'
  'bash scripts/test-completion-report.sh'
  'bash scripts/test-release.sh'
  'bash scripts/test-grill-status.sh'
  'bash find-next/scripts/test-launch-wave.sh'
  'bash scripts/selftest-codex.sh --only V1'
  'bash scripts/test-setup-worker-home.sh'
  'bash scripts/test-opus-review.sh'
  'bash scripts/test-stage-route.sh'
  'bash scripts/test-skill-docs.sh'
  'bash scripts/test-merge-ticket.sh'
  'bash scripts/test-stage-dispatch.sh'
  'bash scripts/test-test-all.sh'
  'bash find-next/scripts/test-run-state.sh'
  'bash find-next/scripts/test-watch-specs.sh'
  'python3 find-next/scripts/test_scan.py'
  'node hooks/test-ask-sanitize.js'
  'bash scripts/test-launchers.sh'
)

usage() {
  cat <<'USAGE'
Usage: test-all.sh [--print-tests]

Run every self-test that needs no model, from the repository root, in the
order MAINTAINING「自测」 lists them; print each result (PASS / FAIL, every
SKIP line with its reason, a failure's output tail) and exit nonzero when any
failed. --print-tests prints the commands, one per line, in order.
USAGE
}

PRINT_TESTS=false
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --print-tests) PRINT_TESTS=true; shift ;;
    *) printf 'test-all.sh: unknown option: %s\n' "$1" >&2; usage >&2; exit 64 ;;
  esac
done

# The list this run follows: the built-in one, or TEST_ALL_LIST_FILE's lines
# (one command per line, blank and `#` lines skipped). It is read into an
# indexed array so both --print-tests and the run below see the same list.
ACTIVE_TESTS=()
if [ -n "${TEST_ALL_LIST_FILE:-}" ]; then
  # A path that cannot be read is not an empty list: say which file, so the
  # caller does not chase the wrong cause (票 #112).
  if [ ! -r "$TEST_ALL_LIST_FILE" ]; then
    printf 'test-all.sh: 清单文件读不到：%s\n' "$TEST_ALL_LIST_FILE" >&2
    exit 1
  fi
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    trimmed=${line#"${line%%[![:space:]]*}"}
    case "$trimmed" in ''|'#'*) continue ;; esac
    ACTIVE_TESTS+=("$line")
  done < "$TEST_ALL_LIST_FILE"
else
  ACTIVE_TESTS=("${TESTS[@]}")
fi

# An empty list is an error, never a silent pass: release.sh reads this list as
# its gate, and 「自测 0 项全部通过」 would open it. Both modes say why and exit
# nonzero (票 #112).
if [ "${#ACTIVE_TESTS[@]}" -eq 0 ]; then
  printf 'test-all.sh: 自测清单为空，没有可跑的测试（检查 TEST_ALL_LIST_FILE 或内置 TESTS）\n' >&2
  exit 1
fi

if [ "$PRINT_TESTS" = true ]; then
  printf '%s\n' ${ACTIVE_TESTS[@]+"${ACTIVE_TESTS[@]}"}
  exit 0
fi

LOG_DIR=$(mktemp -d "${TMPDIR:-/tmp}/test-all.XXXXXX")
total=${#ACTIVE_TESTS[@]}
printf 'test-all.sh: 自测 %d 项（日志在 %s；逐项串行跑，全量要跑十几分钟）\n' "$total" "$LOG_DIR"
index=0
passed=0
failed=0
skipped=0
failed_names=()
for cmd in ${ACTIVE_TESTS[@]+"${ACTIVE_TESTS[@]}"}; do
  index=$((index + 1))
  log=$LOG_DIR/$(printf '%02d' "$index").log
  rc=0
  tail_shown=false
  # A flash session skips V1, the one entry codex-worker.sh's guard makes
  # unrunnable there; the skip has its reason and does not count as a pass (票
  # #112, MAINTAINING 第 66 条 (e)).
  if [ "${FLASH_ORCHESTRATOR:-}" = 1 ] && [ "$cmd" = "$V1_TEST" ]; then
    skipped=$((skipped + 1))
    printf '[%d/%d] SKIP  %s（%s）\n' "$index" "$total" "$cmd" "$FLASH_SKIP_REASON"
    continue
  fi
  printf 'test-all.sh: 自测 %d/%d：%s\n' "$index" "$total" "$cmd" >&2
  cmd_to_run=$(platform_python_command "$cmd")
  ( cd "$ROOT" && env -u DELEGATE_GUARD_DISABLE $cmd_to_run ) > "$log" 2>&1 || rc=$?
  # MAINTAINING 第 62 条: under load the design-session suite's attach case
  # flaps on four assertions and passes on a rerun. It alone is rerun once, as
  # it stands; both results are printed and a second failure still counts (票
  # #112, the same exception release.sh keeps in its own gate).
  if [ "$rc" -ne 0 ] && [ "$cmd" = "$FLAKY_TEST" ]; then
    printf '[%d/%d] 第一次失败（退出码 %d）：%s，输出末尾：\n' "$index" "$total" "$rc" "$cmd"
    tail -n 15 "$log" | sed 's/^/        /'
    printf 'test-all.sh: 自测 %d/%d 重跑：%s（第 62 条记过抖动的套件，原样重跑一次）\n' "$index" "$total" "$cmd" >&2
    retry_log=$LOG_DIR/$(printf '%02d' "$index").retry.log
    rc=0
    ( cd "$ROOT" && env -u DELEGATE_GUARD_DISABLE $cmd_to_run ) > "$retry_log" 2>&1 || rc=$?
    log=$retry_log
    if [ "$rc" -eq 0 ]; then
      printf '[%d/%d] 重跑通过  %s\n' "$index" "$total" "$cmd"
    else
      printf '[%d/%d] 重跑仍失败  %s（退出码 %d）\n' "$index" "$total" "$cmd" "$rc"
    fi
    tail -n 15 "$retry_log" | sed 's/^/        /'
    tail_shown=true
  fi
  if [ "$rc" -eq 0 ]; then
    passed=$((passed + 1))
    printf '[%d/%d] PASS  %s\n' "$index" "$total" "$cmd"
  else
    failed=$((failed + 1))
    failed_names+=("$cmd")
    printf '[%d/%d] FAIL  %s（退出码 %d）\n' "$index" "$total" "$cmd" "$rc"
  fi
  # Every platform SKIP an entry printed, with its reason, kept in the open.
  grep -aE '^SKIP' "$log" 2>/dev/null | while IFS= read -r skip_line; do
    printf '        %s\n' "$skip_line"
  done
  if [ "$rc" -ne 0 ] && [ "$tail_shown" = false ]; then
    tail -n 15 "$log" | sed 's/^/        /'
  fi
done

if [ "$failed" -eq 0 ]; then
  if [ "$skipped" -eq 0 ]; then
    printf 'test-all.sh: 自测 %d 项全部通过\n' "$total"
  else
    printf 'test-all.sh: 自测 %d 项：%d 项通过，%d 项跳过\n' "$total" "$passed" "$skipped"
  fi
elif [ "$skipped" -eq 0 ]; then
  printf 'test-all.sh: 自测 %d 项：%d 项通过，%d 项失败（%s）\n' \
    "$total" "$passed" "$failed" "$(printf '%s；' "${failed_names[@]}" | sed 's/；$//')"
else
  printf 'test-all.sh: 自测 %d 项：%d 项通过，%d 项跳过，%d 项失败（%s）\n' \
    "$total" "$passed" "$skipped" "$failed" "$(printf '%s；' "${failed_names[@]}" | sed 's/；$//')"
fi
printf 'TEST_ALL_COUNT=%d\n' "$passed"
[ "$skipped" -eq 0 ] || printf 'TEST_ALL_SKIPPED=%d\n' "$skipped"
[ "$failed" -eq 0 ] || printf 'TEST_ALL_FAILED=%d\n' "$failed"
printf 'Scratch retained: %s\n' "$LOG_DIR"
[ "$failed" -eq 0 ]

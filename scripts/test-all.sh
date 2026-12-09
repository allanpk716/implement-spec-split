#!/usr/bin/env bash
# The one test entry point: every self-test that needs no model, in the order
# MAINTAINING「自测」 lists them. scripts/release.sh takes this same list through
# `--print-tests`, so the commands live here only; scripts/test-release.sh
# compares this list with that section entry by entry (票 #112).
#
# `bash scripts/test-all.sh` runs each command from the repository root with
# DELEGATE_GUARD_DISABLE dropped (the claude-glm launcher exports it, and with
# it delegate-guard allows every write, so its own test would fail for the
# environment alone). Entries run in parallel up to a limit: half the CPU count,
# at least 1, unless `-j N` names another — `-j` alone and no `-j` at all both
# take that default, and `-j 1` is the previous one-at-a-time run (票 #194). Each
# entry's output is captured to its own log (`$LOG_DIR/NN.log`) and shown only
# after the run, once, in list order: PASS / FAIL, every SKIP line with its
# reason, a failure's output tail. The exit code is nonzero when any entry
# failed, and an empty list is an error in both modes. A flash session
# (`FLASH_ORCHESTRATOR=1`, the Supervisor's own) skips the codex V1 entry with a
# line saying why: codex-worker.sh refuses to start a worker there (exit 64), so
# V1 cannot run; CI and the non-flash full run cover it (票 #112). The one suite
# the release gate reruns (test-design-session.sh, MAINTAINING 第 62 条's
# attach-case flap) is rerun here once on failure too, both results printed, so a
# CI run through this entry point is not reddened by that flap (票 #112,
# MAINTAINING 第 66 条). release.sh reads this same list and delegates its local
# run to this script (`-j`), so the list, the flash skip and the rerun live in
# one place (票 #196).
#
# Isolation audit (票 #194): each suite was checked for writes to a fixed path
# in the repository, a fixed path under the global HOME, a fixed port, or a
# fixed temp name. Every suite outside the serial group below is isolated — it
# uses mktemp / a scratch HOME / fake gh·orca·codex / a read-only repository.
# The rest are not, and form the serial group (SERIAL_TESTS) that runs one at a
# time after every parallel entry ends:
#   - `bash scripts/test-design-session.sh`: 规格 #193 requires it here; its
#     attach case flaps under load (MAINTAINING 第 62 条), and the rerun below
#     assumes it has the machine.
#   - `bash scripts/test-doctor.sh`: free_port() binds port 0, reads the port,
#     closes it and reuses it (scripts/test-doctor.sh:343-368), a TOCTOU window
#     under load.
#   - `bash scripts/selftest-codex.sh --only V1`: V1 closes and reuses a port
#     the same way (scripts/selftest-codex.sh:276-336).
#   - `python3 find-next/scripts/test_scan.py`: importing scan.py from its own
#     directory can write find-next/scripts/__pycache__/ — a fixed path in the
#     repository, .gitignore'd but still a fixed write.
# The serial group is matched by full command string, so it never changes what
# `--print-tests` prints; the flash skip, the design-session rerun, the
# DELEGATE_GUARD_DISABLE stripping and the `_COUNT=` self-report line all keep
# their meaning in both modes.
#
# `--print-tests` prints the commands, one per line, in order — the list
# release.sh follows. TEST_ALL_LIST_FILE names a file of commands to use
# instead of the built-in list (scripts/test-test-all.sh's seam); each line is
# one command split on whitespace, blank and `#` lines skipped. An empty list is
# an error in both modes, never a run of nothing that reports success.
#
# Every run also leaves a machine-readable result index beside its logs, with
# no change to what the terminal prints: one JSON line per suite in
# results.jsonl (command, PASS/FAIL/SKIP, exit code, SKIP reason, log location,
# failure signature, attempts with the first failure and the rerun when there
# was one) and one run record in run.json (start/end, cancelled/completed,
# counts). TEST_ALL_EVIDENCE_DIR moves both to a fixed directory and copies the
# failing suites' full logs there (first failure and retry when there was a
# rerun; a passing suite's log is not copied), so CI can upload the same paths
# every run. The index file exists from the start of the run, and a cancelled
# run keeps the rows it already wrote. The failure signature is
# `<command>:<normalized failure line>`: the first shell `FAIL `, python
# unittest `FAIL:`/`ERROR:` or node `AssertionError` line in the log, normalized
# so timestamps, ANSI, CRLF, whitespace runs and temp/runner paths do not change
# it; a FAIL suite with no recognised line gets
# `<command>:no-failure-line:exit=<rc>` (票 #261, 规格 #252 结果索引 /
# 失败断言标识).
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

# The one entry a flash session skips (see the header). scripts/test-release.sh
# requires it to appear verbatim in --print-tests (票 #112).
V1_TEST='bash scripts/selftest-codex.sh --only V1'
FLASH_SKIP_REASON='flash 会话：codex-worker.sh 在 FLASH_ORCHESTRATOR=1 下拒跑 worker（退出 64），V1 无法运行；由 CI 与非 flash 全量覆盖，与 release.sh 的做法一致'
# The one entry rerun once when it fails: MAINTAINING 第 62 条 records this
# suite's attach case flapping under load and passing on a rerun. CI and
# release.sh's local fallback both run through this entry point, so the rerun
# lives only here and MAINTAINING 第 66 条 records it once (票 #112, #196).
FLAKY_TEST='bash scripts/test-design-session.sh'

# MAINTAINING「自测」, in that section's order, as run from the repository root
# (the forms that section lists: `bash …`, `node …`, `python3 …`; the codex
# self-test at its token-free V1 level). Keep it in step with that section —
# scripts/test-release.sh compares the two entry by entry.
TESTS=(
  'bash find-next/scripts/test-publish-batch.sh'
  'bash find-next/scripts/test-make-batch-briefs.sh'
  'bash scripts/test-pipeline-status.sh'
  'node scripts/test-lib-state.js'
  'bash scripts/test-frontier.sh'
  'bash scripts/test-landing-check.sh'
  'node hooks/test-unattended-stop-guard.js'
  'bash scripts/test-keeper.sh'
  'bash scripts/test-fake-orca.sh'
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
  'bash scripts/test-platform-ci-evidence.sh'
  'bash scripts/test-stage-dispatch.sh'
  'bash scripts/test-test-all.sh'
  'bash find-next/scripts/test-run-state.sh'
  'bash find-next/scripts/test-watch-specs.sh'
  'python3 find-next/scripts/test_scan.py'
  'node hooks/test-ask-sanitize.js'
  'bash scripts/test-launchers.sh'
  'node scripts/test-lib-orca-receipt.js'
)

# The serial group: full command strings that may write shared state (see the
# isolation audit in the header). They run one at a time, after every parallel
# entry has finished, so parallel runs add no new flakiness. Matched by exact
# string against the active list, so a TEST_ALL_LIST_FILE entry with the same
# command is treated the same way and --print-tests is unchanged (票 #194).
SERIAL_TESTS=(
  "$FLAKY_TEST"
  'bash scripts/test-doctor.sh'
  "$V1_TEST"
  'python3 find-next/scripts/test_scan.py'
)

is_serial() { # <command>
  local serial
  for serial in ${SERIAL_TESTS[@]+"${SERIAL_TESTS[@]}"}; do
    [ "$serial" = "$1" ] && return 0
  done
  return 1
}

# A flash session skips V1, the one entry codex-worker.sh's guard makes
# unrunnable there (see the header). One definition keeps the run loops and the
# printing pass in step (票 #112, MAINTAINING 第 66 条 (e)).
is_flash_skipped() { # <command>
  [ "${FLASH_ORCHESTRATOR:-}" = 1 ] && [ "$1" = "$V1_TEST" ]
}

# CPU count for the default parallelism. Platforms spell it differently: Git
# Bash / Windows sets NUMBER_OF_PROCESSORS, Linux has nproc or getconf, macOS
# has sysctl. A missing or non-numeric answer counts as 1, so the default is
# always at least 1 (票 #194).
cpu_count() {
  local n=''
  if [ -n "${NUMBER_OF_PROCESSORS:-}" ]; then
    n=$NUMBER_OF_PROCESSORS
  elif command -v nproc >/dev/null 2>&1; then
    n=$(nproc 2>/dev/null || true)
  elif command -v getconf >/dev/null 2>&1; then
    n=$(getconf _NPROCESSORS_ONLN 2>/dev/null || true)
  elif command -v sysctl >/dev/null 2>&1; then
    n=$(sysctl -n hw.ncpu 2>/dev/null || true)
  fi
  case "$n" in ''|*[!0-9]*) n=1 ;; esac
  if [ "$n" -lt 1 ] 2>/dev/null; then n=1; fi
  printf '%s' "$n"
}

# The default parallelism: half the CPU count, at least 1 (User Story 10).
default_jobs() {
  local half
  half=$(( $(cpu_count) / 2 ))
  [ "$half" -ge 1 ] || half=1
  printf '%s' "$half"
}

# --- 票 #261: the per-suite result index ------------------------------------
# Every run leaves a machine-readable index next to its logs (or, when
# TEST_ALL_EVIDENCE_DIR names a directory, there instead, with the failing
# suites' full logs copied in): one JSON line per suite in results.jsonl and
# one run record in run.json. The terminal output is not affected — the index
# is a second reader of what the run already knows (规格 #252 结果索引).
#
# The terminal PASS/FAIL/SKIP judgement stays the only one: a suite exits 0 or
# it does not, and only a flash wrapper-level skip counts as SKIP. A suite that
# prints SKIP lines and exits 0 is a PASS with those lines recorded in the
# index too.
#
# The failure signature is `<command>:<normalized failure line>`: the command
# is the stable suite id (never the random scratch path), and the line is
# normalized so that the same assertion on the same platform gives the same
# signature on every run (no timestamp, ANSI, CRLF, whitespace-run or
# temp/runner-path difference). The failure line is the first one the log
# carries in any of the three forms the spec names — a shell line starting
# `FAIL `, a python unittest `FAIL:` / `ERROR:`, a node `AssertionError` — in
# file order, so a node suite's `FAIL <name>` line wins over the stack below
# it. A FAIL suite with no recognised line still gets one signature, the
# synthetic `<command>:no-failure-line:exit=<rc>`, so a failure can never drop
# out of a diff for lack of a parseable line (规格 #252 失败断言标识).
ESC_CHAR=$(printf '\033')
BEL_CHAR=$(printf '\007')
RUN_FINALISED=0

utc_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

json_escape() { # <text> -- escape for a JSON string body
  # Control characters are escaped or dropped so an index line is always valid
  # JSON: a SKIP line taken verbatim from a suite log may carry a tab or a CR
  # (a CRLF log), and JSON forbids raw control bytes inside a string. Tab and CR
  # become \t and \r; the other C0 controls (and DEL) are dropped.
  local tab=$'\t' cr=$'\r'
  printf '%s' "$1" \
    | tr -d '\000-\010\013\014\016-\037\177' \
    | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e "s/${tab}/\\\\t/g" -e "s/${cr}/\\\\r/g"
}
json_string() { # <text> -- a quoted JSON string (values are single lines)
  printf '"%s"' "$(json_escape "$1")"
}

sed_literal() { # <text> -- make text safe inside a sed |...| pattern
  printf '%s' "$1" | sed -e 's/[\\&|]/\\&/g'
}

# One failure line, normalized: ANSI/OSC and control characters out, CRLF
# unified, the repository and the known temp/runner roots replaced by stable
# placeholders, timestamps replaced by `<TS>`, whitespace runs collapsed and
# the ends trimmed. The same platform therefore keeps one identity for one
# assertion across runs (规格 #252 失败断言标识).
normalize_failure_line() { # <line>
  local line=$1 tmp_root=''
  local -a subs=()
  [ -n "${TMPDIR:-}" ] && tmp_root=${TMPDIR%/}
  subs+=(-e "s|$(sed_literal "$ROOT")|<REPO>|g")
  # `$TMPDIR`'s root absorbs the one random directory `mktemp -d` puts under it,
  # so a run's random salt never leaks into the signature (票 #264 审查 Spec
  # (c)2). The repo-root patterns below run after it and cannot match a path it
  # already replaced.
  [ -n "$tmp_root" ] && subs+=(-e "s|$(sed_literal "$tmp_root")(/[^/ ]+)?|<TMP>|g")
  subs+=(
    -e 's|/Users/[A-Za-z0-9._-]+/work/[^ ]*|<REPO>|g'
    -e 's|/home/[A-Za-z0-9._-]+/work/[^ ]*|<REPO>|g'
    # `${{ runner.temp }}` (D:\a\_temp) and the per-user Windows temp
    # (`…\AppData\Local\Temp`) absorb the one random directory that follows them;
    # without it the same assertion got a new identity every run (票 #264 审查
    # Spec (c)2). The `_temp` form must come before the generic `[A-Za-z]:\a\`
    # repo-root pattern, which would otherwise swallow the whole temp path.
    -e 's|[A-Za-z]:[/\\]a[/\\]_temp([/\\][^\\/ ]+)?|<TMP>|g'
    -e 's|[A-Za-z]:[/\\]Users[/\\][^ ]*[/\\]AppData[/\\]Local[/\\]Temp([/\\][^\\/ ]+)?|<TMP>|g'
    -e 's|[A-Za-z]:[/\\]a[/\\][^ ]*|<REPO>|g'
    -e 's|/[A-Za-z]/a/[^ ]*|<REPO>|g'
    -e 's|/c/Users/[^ ]*|<TMP>|g'
    -e 's|/(private/)?tmp/[A-Za-z0-9._-]+|<TMP>|g'
    -e 's|/var/folders/[A-Za-z0-9._/-]+|<TMP>|g'
    -e 's/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9](\.[0-9]+)?Z?/<TS>/g'
    -e 's/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9](\.[0-9]+)?/<TS>/g'
    -e 's/[0-9][0-9]:[0-9][0-9]:[0-9][0-9](\.[0-9]+)?/<TS>/g'
    -e 's/[[:space:]]+/ /g'
    -e 's/^ //'
    -e 's/ $//'
  )
  printf '%s' "$line" |
    sed -E -e "s/${ESC_CHAR}\][^${BEL_CHAR}]*${BEL_CHAR}//g" \
      -e "s/${ESC_CHAR}\[[0-9;?]*[A-Za-z]//g" |
    tr -d '\000-\010\013-\037\177' |
    sed -E "${subs[@]}"
}

# The lines of a failing log that look like a failure assertion, in file order,
# across the three families the spec names (规格 #252 失败断言标识).
failure_lines_from_log() { # <logfile>
  LC_ALL=C grep -aE '^(FAIL|ERROR): |^AssertionError|^FAIL ' "$1" 2>/dev/null |
    head -n 1000 || true
}

# The signatures of one failing log, one per line, deduplicated and bounded.
failure_signatures_for() { # <command> <logfile>
  local cmd=$1 log=$2 line norm
  failure_lines_from_log "$log" | while IFS= read -r line; do
    norm=$(normalize_failure_line "$line")
    [ -n "$norm" ] || continue
    printf '%s:%s\n' "$cmd" "$norm"
  done | awk '!seen[$0]++' | head -n 500
}

signature_json_list() { # <command> <logfile> -- comma-separated JSON strings
  local line out='' first=1
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    [ "$first" -eq 1 ] || out="$out,"
    out="$out$(json_string "$line")"
    first=0
  done <<EOF
$(failure_signatures_for "$1" "$2")
EOF
  printf '%s' "$out"
}

first_failure_signature() { # <command> <logfile>
  failure_signatures_for "$1" "$2" | head -n 1
}

attempt_json() { # <n> <exit code> <log> <command>
  local sigs=''
  if [ "$2" -ne 0 ]; then
    sigs=$(signature_json_list "$4" "$3")
    # A failure with no recognisable line still enters the list, the same
    # synthetic identity write_suite_record uses, so no FAIL can vanish from a
    # diff (规格 #252 失败断言标识).
    [ -n "$sigs" ] || sigs=$(json_string "$4:no-failure-line:exit=$2")
  fi
  printf '{"attempt":%d,"exit_code":%d,"log":%s,"failure_signatures":[%s]}' \
    "$1" "$2" "$(json_string "$3")" "$sigs"
}

# One suite's record, written as soon as the suite ends so a parallel or
# cancelled run keeps every result it already has. A failing suite also leaves
# its full log (first failure and retry when there was a rerun) in the evidence
# directory; a passing suite's log stays only in the scratch directory, which
# is what "full logs only when it failed" means (票 #261).
write_suite_record() { # <index> <command> <rc> <log> <base>
  local index=$1 cmd=$2 rc=$3 log=$4 base=$5
  local result=PASS sig_json='null' sigs='' attempts='' skips='' skip_reason=''
  local ev_logs='' ev_name skip_lines line first_rc='' first_log='' synthetic
  [ "$rc" -eq 0 ] || result=FAIL
  # Every SKIP line the entry printed, with its reason, enters the index (the
  # spec's SKIP rows go into the baseline diff too).
  skip_lines=$(grep -aE '^SKIP' "$log" 2>/dev/null | head -n 200 || true)
  if [ -n "$skip_lines" ]; then
    while IFS= read -r line; do
      skips="$skips${skips:+,}$(json_string "$line")"
    done <<EOF
$skip_lines
EOF
    skip_reason=$(printf '%s\n' "$skip_lines" | head -n 1)
    skip_reason=${skip_reason#SKIP}
    skip_reason=${skip_reason# }
  fi
  if [ "$result" = FAIL ]; then
    sigs=$(signature_json_list "$cmd" "$log")
    if [ -n "$sigs" ]; then
      sig_json=$(json_string "$(first_failure_signature "$cmd" "$log")")
    else
      # No recognisable failure line: record the synthetic identity both as the
      # single value and as the list's one element. The reader diffs the list,
      # so a FAIL with only the scalar used to be judged an incomplete index
      # (票 #264 审查 Spec (c)1).
      synthetic="$cmd:no-failure-line:exit=$rc"
      sig_json=$(json_string "$synthetic")
      sigs=$(json_string "$synthetic")
    fi
  fi
  if [ -f "$base.first.rc" ]; then
    first_rc=$(cat "$base.first.rc" 2>/dev/null || printf '1')
    first_log=$base.first.log
    attempts="$(attempt_json 1 "$first_rc" "$first_log" "$cmd"),$(attempt_json 2 "$rc" "$log" "$cmd")"
  else
    attempts="$(attempt_json 1 "$rc" "$log" "$cmd")"
  fi
  if [ -n "$EVIDENCE_DIR" ] && [ "$result" = FAIL ]; then
    ev_name=$(printf '%02d' "$index")
    if [ -n "$first_log" ]; then
      cp "$first_log" "$EVIDENCE_DIR/logs/$ev_name.first.log" 2>/dev/null || true
      cp "$log" "$EVIDENCE_DIR/logs/$ev_name.retry.log" 2>/dev/null || true
      ev_logs="$(json_string "logs/$ev_name.first.log"),$(json_string "logs/$ev_name.retry.log")"
    else
      cp "$log" "$EVIDENCE_DIR/logs/$ev_name.log" 2>/dev/null || true
      ev_logs=$(json_string "logs/$ev_name.log")
    fi
  fi
  printf '{"type":"suite","index":%d,"command":%s,"result":"%s","exit_code":%d,"log":%s,"skip_reason":%s,"skips":[%s],"failure_signature":%s,"failure_signatures":[%s],"attempts":[%s],"evidence_logs":[%s],"finished_at":%s}\n' \
    "$index" "$(json_string "$cmd")" "$result" "$rc" "$(json_string "$log")" \
    "$(json_string "$skip_reason")" "$skips" "$sig_json" "$sigs" "$attempts" "$ev_logs" \
    "$(json_string "$(utc_now)")" >> "$RESULTS_FILE"
}

# The one entry a flash session skips never runs; it still gets its SKIP row in
# the index, recorded where the terminal prints it (票 #261).
write_skip_record() { # <index> <command>
  printf '{"type":"suite","index":%d,"command":%s,"result":"SKIP","exit_code":null,"log":null,"skip_reason":%s,"skips":[%s],"failure_signature":null,"failure_signatures":[],"attempts":[],"evidence_logs":[],"finished_at":%s}\n' \
    "$1" "$(json_string "$2")" "$(json_string "$FLASH_SKIP_REASON")" \
    "$(json_string "$FLASH_SKIP_REASON")" "$(json_string "$(utc_now)")" >> "$RESULTS_FILE"
}

index_count() { # <result>
  local n
  n=$(grep -c "\"result\":\"$1\"" "$RESULTS_FILE" 2>/dev/null || true)
  [ -n "$n" ] || n=0
  printf '%s' "$n"
}

# The run record is rewritten whole (atomically: a temp file then mv), so a
# reader never sees half a record; the counts come from the index itself, one
# source for the terminal summary and this file (票 #261).
write_run_record() { # <status> <incomplete> [ended_at]
  local status=$1 incomplete=$2 ended=${3:-} tmp=$RUN_FILE.tmp ended_json='null' ev='null'
  [ -n "$ended" ] && ended_json=$(json_string "$ended")
  [ -n "$EVIDENCE_DIR" ] && ev=$(json_string "$EVIDENCE_DIR")
  {
    printf '{"type":"run","status":"%s","incomplete":%s,"started_at":%s,"ended_at":%s,"jobs":%d,"mode":"%s","total":%d,"passed":%d,"failed":%d,"skipped":%d,"results":%s,"evidence_dir":%s}\n' \
      "$status" "$incomplete" "$(json_string "$RUN_STARTED_AT")" "$ended_json" \
      "$JOBS" "$RUN_MODE" "$total" "$(index_count PASS)" "$(index_count FAIL)" \
      "$(index_count SKIP)" "$(json_string "$RESULTS_FILE")" "$ev"
  } > "$tmp" && mv "$tmp" "$RUN_FILE"
}

finalise_run() { # <status> <incomplete> -- once per run, whichever path got here
  [ "$RUN_FINALISED" -eq 1 ] && return 0
  RUN_FINALISED=1
  write_run_record "$1" "$2" "$(utc_now)"
}

usage() {
  cat <<'USAGE'
Usage: test-all.sh [-j [N]] [--print-tests]

Run every self-test that needs no model, from the repository root, in the
order MAINTAINING「自测」 lists them; print each result (PASS / FAIL, every
SKIP line with its reason, a failure's output tail) and exit nonzero when any
failed. Entries run in parallel up to half the CPU count (at least 1); -j N
runs up to N at once, a bare -j takes that default, and -j 1 is the previous
one-at-a-time run. Suites that write shared state run one at a time after every
parallel entry finishes. --print-tests prints the commands, one per line, in
order.
USAGE
}

# One usage error for every way `-j` can name a value that is not a positive
# integer (票 #193 审查 Standards 5): the three sites below only decide whether
# the next token is a value and whether it parses.
jobs_value_error() { # <value>
  printf 'test-all.sh: -j 的取值必须是正整数：%s\n' "$1" >&2
  usage >&2
  exit 64
}

PRINT_TESTS=false
JOBS=''
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --print-tests) PRINT_TESTS=true; shift ;;
    -j)
      shift
      # A value only when the next token does not look like another option. A
      # negative number (`-1`) is still a value, not another option: it names
      # the positive-integer rule instead of falling through as an unknown
      # option (票 #193 审查 Standards 3).
      if [ $# -gt 0 ]; then
        case "$1" in
          -[0-9]*)
            jobs_value_error "$1"
            ;;
          -*)
            : # another option, e.g. --print-tests: bare -j takes the default
            ;;
          *)
            case "$1" in
              ''|*[!0-9]*)
                jobs_value_error "$1" ;;
            esac
            if [ "$1" -ge 1 ] 2>/dev/null; then
              JOBS=$1
            else
              jobs_value_error "$1"
            fi
            shift
            ;;
        esac
      fi
      ;;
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

# The default parallelism when -j named none: half the CPU count, at least 1.
[ -n "$JOBS" ] || JOBS=$(default_jobs)

# One run of one entry into its own files. It never writes the shared result
# arrays, so it can run in a background subshell: the final rc and log path go
# into <base>.rc / <base>.logpath, and the design-session rerun's first attempt
# into <base>.first.rc / <base>.first.log. The printing pass below reads them in
# list order, so no two suites' output ever interleaves (票 #194).
run_suite() { # <index> <command>
  local index=$1 cmd=$2 base log rc rc2 cmd_to_run retry_log child
  base=$LOG_DIR/$(printf '%02d' "$index")
  log=$base.log
  cmd_to_run=$(platform_python_command "$cmd")
  rc=0
  # `exec` makes the subshell become the suite itself, so $! is the suite's own
  # bash: the exit trap below kills a still-running suite by that pid. It only
  # reaches the suite's own process — anything the suite started (a fake orca,
  # codex, …) can outlive an interrupt, which is the Git Bash limitation
  # MAINTAINING.md:49 records (票 #193 审查 Standards 3, 取舍 2 选 A). The pid
  # is also written to <base>.pid, which the trap reads for suites launched
  # from a subshell.
  ( cd "$ROOT" && exec env -u DELEGATE_GUARD_DISABLE $cmd_to_run ) > "$log" 2>&1 &
  child=$!
  printf '%d' "$child" > "$base.pid"
  wait "$child" || rc=$?
  rm -f "$base.pid"
  # MAINTAINING 第 62 条: under load the design-session suite's attach case
  # flaps on four assertions and passes on a rerun. It alone is rerun once, as
  # it stands; both results are kept and a second failure still counts (票
  # #112; the rerun lives only here, release.sh delegates to this entry point,
  # 票 #196).
  if [ "$rc" -ne 0 ] && [ "$cmd" = "$FLAKY_TEST" ]; then
    printf '%d' "$rc" > "$base.first.rc"
    cp "$log" "$base.first.log"
    # Under -j 1 the rerun line belongs between the first-failure block and the
    # rerun result, the old one-at-a-time order; run_suite cannot print it there
    # (print_result owns the first-failure block), so print_result does. In a
    # parallel run run_suite prints it here, in the entry's own progress stream
    # (票 #193 审查 Spec (c)1).
    if [ "$JOBS" -ne 1 ]; then
      printf 'test-all.sh: 自测 %d/%d 重跑：%s（第 62 条记过抖动的套件，原样重跑一次）\n' \
        "$index" "$total" "$cmd" >&2
    fi
    retry_log=$base.retry.log
    rc2=0
    ( cd "$ROOT" && exec env -u DELEGATE_GUARD_DISABLE $cmd_to_run ) > "$retry_log" 2>&1 &
    child=$!
    printf '%d' "$child" > "$base.pid"
    wait "$child" || rc2=$?
    rm -f "$base.pid"
    rc=$rc2
    log=$retry_log
  fi
  printf '%d' "$rc" > "$base.rc"
  printf '%s' "$log" > "$base.logpath"
  # The per-suite index row, written here, right where the rc and the log path
  # are known: a run that is interrupted later keeps every result so far
  # (票 #261).
  write_suite_record "$index" "$cmd" "$rc" "$log" "$base"
}

LOG_DIR=$(mktemp -d "${TMPDIR:-/tmp}/test-all.XXXXXX")
total=${#ACTIVE_TESTS[@]}
RUN_MODE=parallel
[ "$JOBS" -eq 1 ] && RUN_MODE=serial

# TEST_ALL_EVIDENCE_DIR pins the index (and the failing suites' full logs) to a
# stable directory for CI to upload; it changes no terminal output. Unset, the
# index lives with the scratch logs as before. The index file exists from the
# start, so even a run cancelled before its first suite finishes leaves one
# (票 #261).
EVIDENCE_DIR=''
RESULTS_FILE=$LOG_DIR/results.jsonl
RUN_FILE=$LOG_DIR/run.json
if [ -n "${TEST_ALL_EVIDENCE_DIR:-}" ]; then
  EVIDENCE_DIR=$TEST_ALL_EVIDENCE_DIR
  if ! mkdir -p "$EVIDENCE_DIR/logs"; then
    printf 'test-all.sh: 证据目录建不出来：%s\n' "$EVIDENCE_DIR" >&2
    exit 1
  fi
  RESULTS_FILE=$EVIDENCE_DIR/results.jsonl
  RUN_FILE=$EVIDENCE_DIR/run.json
fi
RUN_STARTED_AT=$(utc_now)
: > "$RESULTS_FILE"
write_run_record running false

# Ctrl-C or a CI timeout kill must not leave a background suite running as an
# orphan: kill every suite still running on exit or on INT / TERM (票 #193 审查
# Standards 4). CHILD_PIDS holds the background run_suite subshells; the
# <base>.pid files hold the suites themselves (run_suite execs into the suite),
# so both are reaped. Logs are kept either way (the run always says where).
CHILD_PIDS=()
cleanup_children() {
  local pid pid_file
  for pid in ${CHILD_PIDS[@]+"${CHILD_PIDS[@]}"}; do
    kill "$pid" 2>/dev/null || true
  done
  for pid_file in "$LOG_DIR"/*.pid; do
    [ -f "$pid_file" ] || continue
    pid=$(cat "$pid_file" 2>/dev/null || true)
    [ -n "$pid" ] && kill "$pid" 2>/dev/null || true
  done
}
# The run record is closed on every exit path: the normal end marks it
# completed before exiting; anything else — INT, TERM, an unexpected exit — is
# cancelled and incomplete, with the index rows already written left in place
# (票 #261).
cancel_run() {
  cleanup_children
  finalise_run cancelled true
}
trap 'cleanup_children; finalise_run cancelled true' EXIT
trap 'cancel_run; exit 130' INT
trap 'cancel_run; exit 143' TERM

# The per-entry printing, shared by both run paths (票 #193 审查 Spec (c)2,
# 取舍 2 选 A). Under -j 1 it is called right after each entry ends, restoring
# the old one-at-a-time order on a merged stdout+stderr; after a parallel run it
# is called in list order once, so no two suites' output ever interleaves (票
# #194). It reads the files the run left and counts the entry.
passed=0
failed=0
skipped=0
failed_names=()
print_result() { # <index> <command>
  local index=$1 cmd=$2 base rc log tail_shown=false first_rc skip_line
  # A flash session skips V1, the one entry codex-worker.sh's guard makes
  # unrunnable there; the skip has its reason and does not count as a pass (票
  # #112, MAINTAINING 第 66 条 (e)).
  if is_flash_skipped "$cmd"; then
    skipped=$((skipped + 1))
    write_skip_record "$index" "$cmd"
    printf '[%d/%d] SKIP  %s（%s）\n' "$index" "$total" "$cmd" "$FLASH_SKIP_REASON"
    return 0
  fi
  base=$LOG_DIR/$(printf '%02d' "$index")
  rc=$(cat "$base.rc" 2>/dev/null || printf '1')
  log=$(cat "$base.logpath" 2>/dev/null || printf '%s.log' "$base")
  if [ -f "$base.first.rc" ]; then
    first_rc=$(cat "$base.first.rc")
    printf '[%d/%d] 第一次失败（退出码 %d）：%s，输出末尾：\n' "$index" "$total" "$first_rc" "$cmd"
    tail -n 15 "$base.first.log" | sed 's/^/        /'
    # -j 1 restores the old interleaving: the first-failure block and its tail
    # first, then this stderr rerun line, then the rerun result (票 #193 审查
    # Spec (c)1). A parallel run printed it from run_suite already.
    if [ "$JOBS" -eq 1 ]; then
      printf 'test-all.sh: 自测 %d/%d 重跑：%s（第 62 条记过抖动的套件，原样重跑一次）\n' \
        "$index" "$total" "$cmd" >&2
    fi
    if [ "$rc" -eq 0 ]; then
      printf '[%d/%d] 重跑通过  %s\n' "$index" "$total" "$cmd"
    else
      printf '[%d/%d] 重跑仍失败  %s（退出码 %d）\n' "$index" "$total" "$cmd" "$rc"
    fi
    tail -n 15 "$log" | sed 's/^/        /'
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
}

# The progress line every run entry announces on stderr: one definition for
# both run paths and the parallel phases (票 #193 审查 坏味道).
progress_line() { # <index> <command>
  printf 'test-all.sh: 自测 %d/%d：%s\n' "$1" "$total" "$2" >&2
}

# The entries a run phase handles, in list order, as "<index><TAB><command>"
# plus a run/skip marker: every entry (`all`, skipped ones marked for their SKIP
# line), the parallel entries (`parallel`), or the serial ones (`serial`). One
# loop keeps index++, the flash skip and the filter in step across the three
# phases that used to spell them out separately (票 #193 审查 坏味道).
each_run_entry() { # all|parallel|serial
  local mode=$1 index=0 cmd
  for cmd in ${ACTIVE_TESTS[@]+"${ACTIVE_TESTS[@]}"}; do
    index=$((index + 1))
    if is_flash_skipped "$cmd"; then
      [ "$mode" = all ] && printf '%d\t%s\tskip\n' "$index" "$cmd"
      continue
    fi
    case "$mode" in
      parallel) is_serial "$cmd" && continue ;;
      serial) is_serial "$cmd" || continue ;;
    esac
    printf '%d\t%s\trun\n' "$index" "$cmd"
  done
}

if [ "$JOBS" -eq 1 ]; then
  # `-j 1` is the previous one-at-a-time run, byte for byte apart from timing:
  # no parallel/serial split, every entry in list order, the old header line and
  # the old stderr progress lines. Each result is printed as soon as its entry
  # ends, so a merged stdout+stderr keeps the old interleaving: progress line,
  # result, and — when the flaky suite fails once — the first-failure block and
  # tail, then the rerun line, then the rerun result (print_result prints the
  # rerun line on this path; run_suite leaves it to print_result under -j 1)
  # (票 #193 审查 Spec (c)1, (c)2, 取舍 2 选 A).
  printf 'test-all.sh: 自测 %d 项（日志在 %s；逐项串行跑，全量要跑十几分钟）\n' "$total" "$LOG_DIR"
  while IFS=$'\t' read -r index cmd action; do
    # An empty segment leaves one blank heredoc line; skip it instead of running
    # index 0 with no command (票 #193 审查 Standards 1).
    [ -n "$index" ] || continue
    if [ "$action" = skip ]; then
      print_result "$index" "$cmd"
      continue
    fi
    progress_line "$index" "$cmd"
    run_suite "$index" "$cmd"
    print_result "$index" "$cmd"
  done <<EOF
$(each_run_entry all)
EOF
else
  printf 'test-all.sh: 自测 %d 项（日志在 %s；并行度 %d，串行项在并行段之后逐个跑）\n' "$total" "$LOG_DIR" "$JOBS"

  # Phase one: every parallel entry, launched in list order, at most JOBS at a
  # time. A batch is waited for before the next starts (plain `wait`, not
  # `wait -n`, which macOS Bash 3.2 does not reliably have) (票 #194).
  launched=0
  while IFS=$'\t' read -r index cmd _; do
    [ -n "$index" ] || continue
    if [ "$launched" -ge "$JOBS" ]; then
      wait
      # The batch is reaped: drop its pids so the exit trap never runs `kill`
      # on a pid the system has since reused (票 #193 审查 Standards 2).
      CHILD_PIDS=()
      launched=0
    fi
    progress_line "$index" "$cmd"
    run_suite "$index" "$cmd" &
    CHILD_PIDS+=($!)
    launched=$((launched + 1))
  done <<EOF
$(each_run_entry parallel)
EOF
  wait
  CHILD_PIDS=()

  # Phase two: the serial group, in list order, one at a time, after every
  # parallel entry has finished (票 #194).
  while IFS=$'\t' read -r index cmd _; do
    [ -n "$index" ] || continue
    progress_line "$index" "$cmd"
    run_suite "$index" "$cmd"
  done <<EOF
$(each_run_entry serial)
EOF

  # The printing pass: every result as it belongs in list order, from the files
  # the runs left. This is the only place suite output and result lines reach
  # the terminal, so a parallel run reads exactly like the serial one (票
  # #194).
  index=0
  for cmd in ${ACTIVE_TESTS[@]+"${ACTIVE_TESTS[@]}"}; do
    index=$((index + 1))
    print_result "$index" "$cmd"
  done
fi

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
# The summary is printed; the run record closes as completed with every index
# row in place (票 #261). A failure is still a completed run.
finalise_run completed false
[ "$failed" -eq 0 ]

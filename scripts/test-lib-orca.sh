#!/usr/bin/env bash
# Isolated fake-Orca tests for scripts/lib-orca.sh, the Orca public library.
# Each test sources the library in a child shell, calls one library function
# and checks what the fake orca received: its command and every argument. The
# fake sits on PATH for this isolated suite; the migrated suites install the
# shared fake off PATH instead. A second fake off PATH is reachable only
# through ISS_ORCA. No real Orca, no network.

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
LIB=$ROOT/scripts/lib-orca.sh
WORK=$(mktemp -d "${TMPDIR:-/tmp}/lib-orca-test.XXXXXX")
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
BIN=$WORK/bin
OTHER=$WORK/other
ORCA_LOG=$WORK/orca.log
OTHER_LOG=$WORK/other.log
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

expect_has() { # text name file
  if grep -Fq -- "$1" "$3" 2>/dev/null; then
    ok "$2"
  else
    bad "$2" "missing [$1]; $(tail -n 5 "$3" 2>/dev/null)"
  fi
}

expect_without() { # text name file
  if grep -Fq -- "$1" "$3" 2>/dev/null; then
    bad "$2" "unexpected [$1]"
  else
    ok "$2"
  fi
}

expect_same() { # expected actual name
  if [ "$1" = "$2" ]; then
    ok "$3"
  else
    bad "$3" "got [$2], expected [$1]"
  fi
}

expect_empty_log() { # name file
  if [ -s "$2" ]; then
    bad "$1" "$(cat "$2")"
  else
    ok "$1"
  fi
}

expect_count() { # text expected name file
  actual=$(grep -Fc -- "$1" "$4" 2>/dev/null || true)
  if [ "$actual" -eq "$2" ]; then
    ok "$3"
  else
    bad "$3" "count=$actual, expected=$2"
  fi
}

# call OUT [NAME=value...] function [arguments...]
#   Runs one library function in a child shell that sources the library.
#   ISS_ORCA is unset unless a NAME=value names it.
call() {
  out=$1
  shift
  assigns=()
  while [ $# -gt 0 ] && [[ "$1" == *=* ]]; do
    assigns+=("$1")
    shift
  done
  env -u ISS_ORCA ${assigns[@]+"${assigns[@]}"} \
      ORCA_LOG="$ORCA_LOG" OTHER_LOG="$OTHER_LOG" PATH="$BIN:$PATH" \
      bash -c 'source "$1"; shift; "$@"' _ "$LIB" "$@" >"$out" 2>"$out.err" </dev/null
  RUN_EXIT=$?
}

# call_code OUT [NAME=value...] <bash code>
#   Sources the library in a child shell, then runs the code there, so several
#   library calls can be made in one process.
call_code() {
  out=$1
  shift
  assigns=()
  while [ $# -gt 0 ] && [[ "$1" == *=* ]]; do
    assigns+=("$1")
    shift
  done
  env -u ISS_ORCA ${assigns[@]+"${assigns[@]}"} \
      ORCA_LOG="$ORCA_LOG" OTHER_LOG="$OTHER_LOG" PATH="$BIN:$PATH" \
      bash -c 'source "$1"; eval "$2"' _ "$LIB" "$1" >"$out" 2>"$out.err" </dev/null
  RUN_EXIT=$?
}

reset_logs() { : >"$ORCA_LOG"; : >"$OTHER_LOG"; }

mkdir -p "$BIN" "$OTHER" || exit 1

# The platform library asks `uname -s` (does this shell look like Git Bash?)
# and, on Windows only, `cygpath -m`. The fake uname is a passthrough unless a
# case names a MINGW/MSYS answer; the fake cygpath turns /… into C:/….
REAL_UNAME=$(command -v uname)
cat > "$BIN/uname" <<EOF
#!/usr/bin/env bash
# A case that names a platform (ISS_TEST_UNAME_S) simulates Windows; every
# other case stays on the non-Windows spelling even when this test runs on a
# Git Bash host, so its exact POSIX expectations hold on every platform. The
# Windows-named cases above are the ones that assert the C:/ form.
if [ "\${1:-}" = "-s" ]; then
  if [ -n "\${ISS_TEST_UNAME_S:-}" ]; then
    printf '%s\n' "\$ISS_TEST_UNAME_S"
    exit 0
  fi
  case "$("$REAL_UNAME" -s)" in
    MINGW*|MSYS*) printf 'Linux\n' ;;
    *) "$REAL_UNAME" -s ;;
  esac
  exit 0
fi
exec "$REAL_UNAME" "\$@"
EOF
cat > "$BIN/cygpath" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "-m" ]; then printf 'C:%s\n' "${2:-}"; exit 0; fi
printf '%s\n' "${2:-}"
EOF
chmod +x "$BIN/uname" "$BIN/cygpath"

# The fake on PATH records every call. `terminal list` answers with the file
# ORCA_TERMINALS names, or with the n-th file of ORCA_LIST_SEQUENCE on the n-th
# call (the last one from then on), so a handle can drift between two calls.
cat > "$BIN/orca" <<'EOF'
#!/usr/bin/env bash
set -u
command=$1
shift
printf '%s\n' "$command" >> "$ORCA_LOG"
for argument in "$@"; do
  printf 'ARG %s\n' "$argument" >> "$ORCA_LOG"
done
if [ "$command" = terminal ] && [ "${1:-}" = list ]; then
  if [ "${ORCA_LIST_FAIL:-0}" = 1 ]; then
    printf '%s\n' 'orca offline' >&2
    exit 1
  fi
  if [ -n "${ORCA_LIST_SEQUENCE:-}" ]; then
    count=0
    [ -f "$ORCA_LIST_SEQUENCE/count" ] && count=$(cat "$ORCA_LIST_SEQUENCE/count")
    count=$((count + 1))
    printf '%s\n' "$count" > "$ORCA_LIST_SEQUENCE/count"
    file=$(sed -n "${count}p" "$ORCA_LIST_SEQUENCE/order")
    [ -n "$file" ] || file=$(tail -n 1 "$ORCA_LIST_SEQUENCE/order")
    cat "$ORCA_LIST_SEQUENCE/$file"
    exit 0
  fi
  if [ -n "${ORCA_TERMINALS:-}" ]; then
    cat "$ORCA_TERMINALS"
    exit 0
  fi
fi
if [ "$command" = terminal ] && [ "${1:-}" = show ]; then
  if [ "${ORCA_SHOW_FAIL:-0}" = 1 ]; then
    printf '%s\n' 'orca offline' >&2
    exit 1
  fi
  if [ -n "${ORCA_SHOW:-}" ]; then
    cat "$ORCA_SHOW"
    exit 0
  fi
fi
exit 0
EOF
chmod +x "$BIN/orca"

# A second fake, off PATH, reached only through ISS_ORCA.
cat > "$OTHER/orca" <<'EOF'
#!/usr/bin/env bash
set -u
command=$1
shift
printf '%s\n' "$command" >> "$OTHER_LOG"
for argument in "$@"; do
  printf 'ARG %s\n' "$argument" >> "$OTHER_LOG"
done
exit 0
EOF
chmod +x "$OTHER/orca"

write_terminals() { # file handle-of-tab-1
  node -e '
    const fs = require("fs");
    const [file, handle] = process.argv.slice(1);
    const value = {ok: true, result: {terminals: [
      {handle, tabId: "tab-1", leafId: "leaf-1", worktreePath: "/w/repo", title: "/repo 7"},
      {handle: "term_other", tabId: "tab-2", leafId: "leaf-2", worktreePath: "/elsewhere", title: "#9"}
    ]}};
    fs.writeFileSync(file, JSON.stringify(value));
  ' "$@"
}

# --- the one replacement variable ---------------------------------------------

reset_logs
call "$WORK/default.out" orca_terminal_list
expect_exit 0 "ISS_ORCA unset: exits 0"
expect_has 'terminal' "ISS_ORCA unset: reaches the orca on PATH" "$ORCA_LOG"
expect_has 'ARG list' "ISS_ORCA unset: passes the subcommand" "$ORCA_LOG"
expect_empty_log "ISS_ORCA unset: no other orca is involved" "$OTHER_LOG"

reset_logs
call "$WORK/replaced.out" ISS_ORCA="$OTHER/orca" orca_terminal_list
expect_exit 0 "ISS_ORCA set: exits 0"
expect_has 'ARG list' "ISS_ORCA set: reaches the program ISS_ORCA names" "$OTHER_LOG"
expect_empty_log "ISS_ORCA set: the orca on PATH is not called" "$ORCA_LOG"

exe=$(env -u ISS_ORCA PATH="$BIN:$PATH" bash -c 'source "$1"; orca_exe' _ "$LIB")
expect_same orca "$exe" "orca_exe: names orca when ISS_ORCA is unset"
exe=$(ISS_ORCA="$OTHER/orca" PATH="$BIN:$PATH" bash -c 'source "$1"; orca_exe' _ "$LIB")
expect_same "$OTHER/orca" "$exe" "orca_exe: names the program ISS_ORCA names"

# --- orchestration send: the Run is a required argument -------------------------

reset_logs
call "$WORK/send.out" orca_orchestration_send run_abc \
    --subject 'handoff ready' --to run:run_abc --report-path "$WORK/handoff.md"
expect_exit 0 "send: exits 0"
expect_has 'orchestration' "send: runs the orchestration command" "$ORCA_LOG"
expect_same "$(printf 'ARG send\nARG --run\nARG run_abc')" "$(sed -n '2,4p' "$ORCA_LOG")" \
  "send: --run <id> comes first, right after the subcommand"
expect_has 'ARG --subject' "send: passes --subject through" "$ORCA_LOG"
expect_has 'ARG handoff ready' "send: passes the subject through" "$ORCA_LOG"
expect_has 'ARG --to' "send: passes --to through" "$ORCA_LOG"
expect_has 'ARG run:run_abc' "send: passes the recipient through" "$ORCA_LOG"
expect_has 'ARG --report-path' "send: passes --report-path through" "$ORCA_LOG"

reset_logs
call "$WORK/send-empty.out" orca_orchestration_send '' --subject hi
expect_exit 64 "send with an empty Run id exits 64"
expect_has 'lib-orca' "send with an empty Run id names the library" "$WORK/send-empty.out.err"
expect_has 'Run id' "send with an empty Run id says what is missing" "$WORK/send-empty.out.err"
expect_empty_log "send with an empty Run id never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/send-option.out" orca_orchestration_send --subject hi
expect_exit 64 "send whose first argument is an option exits 64"
expect_empty_log "send whose first argument is an option never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/send-none.out" orca_orchestration_send
expect_exit 64 "send without arguments exits 64"
expect_empty_log "send without arguments never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/send-twice.out" orca_orchestration_send run_abc --run run_other --subject hi
expect_exit 64 "send with a second --run exits 64"
expect_empty_log "send with a second --run never starts Orca" "$ORCA_LOG"

# --- orchestration run-create: the Run a coordinator waits on --------------------

reset_logs
call "$WORK/run-create.out" orca_orchestration_run_create 'Design session handoff for repo'
expect_exit 0 "run-create: exits 0"
expect_same "$(printf 'orchestration\nARG run-create\nARG --objective\nARG Design session handoff for repo\nARG --json')" \
  "$(cat "$ORCA_LOG")" "run-create: creates a Run with that objective, as JSON"

reset_logs
call "$WORK/run-create-empty.out" orca_orchestration_run_create ''
expect_exit 64 "run-create without an objective exits 64"
expect_has 'objective' "run-create without an objective says what is missing" "$WORK/run-create-empty.out.err"
expect_empty_log "run-create without an objective never starts Orca" "$ORCA_LOG"

# --- orchestration run-create --from: the no-identity direct-dispatch form ------
# A keeper launchd woke has no Orca terminal identity: it opens its own
# coordination terminal and presents that handle with --from (ticket #315's
# probe: a no-identity run-create --from is accepted; a caller that already
# runs inside an Orca terminal keeps the bare form, since its own identity is
# attested and presenting another handle is refused, consumer_fenced).

reset_logs
call "$WORK/run-create-from.out" orca_orchestration_run_create 'Spec sessions of the wave' --from term_coord
expect_exit 0 "run-create --from: exits 0"
expect_same "$(printf 'orchestration\nARG run-create\nARG --objective\nARG Spec sessions of the wave\nARG --json\nARG --from\nARG term_coord')" \
  "$(cat "$ORCA_LOG")" "run-create --from: presents the coordination terminal the caller opened, as JSON"

reset_logs
call "$WORK/run-create-from-empty.out" orca_orchestration_run_create 'obj' --from ''
expect_exit 64 "run-create with an empty --from exits 64"
expect_empty_log "run-create with an empty --from never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/run-create-from-option.out" orca_orchestration_run_create 'obj' --from --json
expect_exit 64 "run-create with --from followed by an option exits 64"
expect_empty_log "run-create with --from followed by an option never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/run-create-unknown.out" orca_orchestration_run_create 'obj' --take
expect_exit 64 "run-create with an option it does not offer exits 64"
expect_has '--take' "run-create with an unknown option names it" "$WORK/run-create-unknown.out.err"
expect_empty_log "run-create with an unknown option never starts Orca" "$ORCA_LOG"

# --- orchestration check: look by default, take only on request -----------------

reset_logs
call "$WORK/check.out" orca_orchestration_check run_abc
expect_exit 0 "check: exits 0"
expect_same "$(printf 'orchestration\nARG check\nARG --run\nARG run_abc\nARG --json\nARG --peek')" \
  "$(cat "$ORCA_LOG")" "check: names the Run and peeks, nothing else"

reset_logs
call "$WORK/check-take.out" orca_orchestration_check run_abc --take
expect_exit 0 "check --take: exits 0"
expect_same "$(printf 'orchestration\nARG check\nARG --run\nARG run_abc\nARG --json')" \
  "$(cat "$ORCA_LOG")" "check --take: names the Run and takes, with no --peek"

reset_logs
call "$WORK/check-empty.out" orca_orchestration_check ''
expect_exit 64 "check with an empty Run id exits 64"
expect_has 'Run id' "check with an empty Run id says what is missing" "$WORK/check-empty.out.err"
expect_empty_log "check with an empty Run id never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/check-option.out" orca_orchestration_check --take
expect_exit 64 "check whose first argument is an option exits 64"
expect_empty_log "check whose first argument is an option never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/check-unknown.out" orca_orchestration_check run_abc --unread
expect_exit 64 "check with an option it does not offer exits 64"
expect_has '--unread' "check with an unknown option names it" "$WORK/check-unknown.out.err"
expect_empty_log "check with an unknown option never starts Orca" "$ORCA_LOG"

# --- orchestration check: one blocking wait, no polling -------------------------

reset_logs
call "$WORK/check-wait.out" orca_orchestration_check run_abc --timeout-ms 1500
expect_exit 0 "check --timeout-ms: exits 0"
expect_same "$(printf 'orchestration\nARG check\nARG --run\nARG run_abc\nARG --json\nARG --peek\nARG --wait\nARG --timeout-ms\nARG 1500')" \
  "$(cat "$ORCA_LOG")" "check --timeout-ms: one blocking call that still peeks"

reset_logs
call "$WORK/check-wait-take.out" orca_orchestration_check run_abc --timeout-ms 1500 --take
expect_exit 0 "check --timeout-ms --take: exits 0"
expect_same "$(printf 'orchestration\nARG check\nARG --run\nARG run_abc\nARG --json\nARG --wait\nARG --timeout-ms\nARG 1500')" \
  "$(cat "$ORCA_LOG")" "check --timeout-ms --take: one blocking call that takes"

reset_logs
call "$WORK/check-wait-flag.out" orca_orchestration_check run_abc --wait
expect_exit 64 "check --wait on its own exits 64: waiting always carries a timeout"
expect_empty_log "check --wait on its own never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/check-timeout-zero.out" orca_orchestration_check run_abc --timeout-ms 0
expect_exit 64 "check --timeout-ms 0 exits 64"
expect_empty_log "check --timeout-ms 0 never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/check-timeout-word.out" orca_orchestration_check run_abc --timeout-ms soon
expect_exit 64 "check --timeout-ms with a word exits 64"
expect_has 'soon' "check --timeout-ms with a word names it" "$WORK/check-timeout-word.out.err"
expect_empty_log "check --timeout-ms with a word never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/check-timeout-missing.out" orca_orchestration_check run_abc --timeout-ms
expect_exit 64 "check --timeout-ms without a value exits 64"
expect_empty_log "check --timeout-ms without a value never starts Orca" "$ORCA_LOG"

# --- orchestration worker-start: adopting a terminal the caller opened ------------

reset_logs
call "$WORK/start.out" orca_orchestration_worker_start run_abc --terminal term_glm \
    --spec-file "$WORK/prompt.txt" --timeout-ms 180000
expect_exit 0 "worker-start: exits 0"
expect_same "$(printf 'orchestration\nARG worker-start\nARG --run\nARG run_abc\nARG --terminal\nARG term_glm\nARG --spec-file\nARG %s\nARG --json\nARG --timeout-ms\nARG 180000' "$WORK/prompt.txt")" \
  "$(cat "$ORCA_LOG")" \
  "worker-start: names the Run, adopts the terminal and reads the spec from the file, as JSON"

reset_logs
call "$WORK/start-no-timeout.out" orca_orchestration_worker_start run_abc \
    --terminal term_glm --spec-file "$WORK/prompt.txt"
expect_exit 0 "worker-start without --timeout-ms: exits 0"
expect_same "$(printf 'orchestration\nARG worker-start\nARG --run\nARG run_abc\nARG --terminal\nARG term_glm\nARG --spec-file\nARG %s\nARG --json' "$WORK/prompt.txt")" \
  "$(cat "$ORCA_LOG")" "worker-start without --timeout-ms: no timeout argument at all"

reset_logs
call "$WORK/start-empty.out" orca_orchestration_worker_start '' --terminal term_glm \
    --spec-file "$WORK/prompt.txt"
expect_exit 64 "worker-start with an empty Run id exits 64"
expect_has 'Run id' "worker-start with an empty Run id says what is missing" "$WORK/start-empty.out.err"
expect_empty_log "worker-start with an empty Run id never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/start-twice.out" orca_orchestration_worker_start run_abc --run run_other \
    --terminal term_glm --spec-file "$WORK/prompt.txt"
expect_exit 64 "worker-start with a second --run exits 64"
expect_empty_log "worker-start with a second --run never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/start-no-terminal.out" orca_orchestration_worker_start run_abc --spec-file "$WORK/prompt.txt"
expect_exit 64 "worker-start without --terminal exits 64"
expect_has 'terminal' "worker-start without --terminal says what is missing" "$WORK/start-no-terminal.out.err"
expect_empty_log "worker-start without --terminal never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/start-no-spec.out" orca_orchestration_worker_start run_abc --terminal term_glm
expect_exit 64 "worker-start without --spec-file exits 64"
expect_has 'spec' "worker-start without --spec-file says what is missing" "$WORK/start-no-spec.out.err"
expect_empty_log "worker-start without --spec-file never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/start-unknown.out" orca_orchestration_worker_start run_abc --terminal term_glm \
    --spec-file "$WORK/prompt.txt" --model glm-5.4
expect_exit 64 "worker-start with --model exits 64: the launcher already got the model on its command line"
expect_has '--model' "worker-start with an option it does not offer names it" "$WORK/start-unknown.out.err"
expect_empty_log "worker-start with an option it does not offer never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/start-timeout-word.out" orca_orchestration_worker_start run_abc --terminal term_glm \
    --spec-file "$WORK/prompt.txt" --timeout-ms soon
expect_exit 64 "worker-start with a word for --timeout-ms exits 64"
expect_has 'soon' "worker-start with a word for a timeout names it" "$WORK/start-timeout-word.out.err"
expect_empty_log "worker-start with a word for a timeout never starts Orca" "$ORCA_LOG"

# --- terminal handle: resolved again on every call -----------------------------

write_terminals "$WORK/terminals-before.json" term_self
write_terminals "$WORK/terminals-after.json" term_self_moved

reset_logs
call "$WORK/pane.out" ORCA_TERMINALS="$WORK/terminals-before.json" \
    orca_terminal_by_pane tab-1 leaf-1
expect_exit 0 "by_pane: exits 0"
expect_same "$(printf 'term_self\t/w/repo')" "$(cat "$WORK/pane.out")" \
  "by_pane: prints the handle and the worktree path of that pane"
expect_has 'ARG list' "by_pane: asks Orca for the terminal list" "$ORCA_LOG"

# Two calls in one process while Orca's handle for the pane drifts in between.
mkdir -p "$WORK/drift"
printf '%s\n' before after > "$WORK/drift/order"
cp "$WORK/terminals-before.json" "$WORK/drift/before"
cp "$WORK/terminals-after.json" "$WORK/drift/after"
reset_logs
call_code "$WORK/pane-drift.out" ORCA_LIST_SEQUENCE="$WORK/drift" '
  orca_terminal_by_pane tab-1 leaf-1
  orca_terminal_by_pane tab-1 leaf-1
'
expect_exit 0 "by_pane twice: exits 0"
expect_same "$(printf 'term_self\t/w/repo\nterm_self_moved\t/w/repo')" "$(cat "$WORK/pane-drift.out")" \
  "by_pane twice: the second call sees the drifted handle"
expect_count 'ARG list' 2 "by_pane twice: Orca is asked twice, nothing is reused" "$ORCA_LOG"

reset_logs
call "$WORK/pane-missing.out" ORCA_TERMINALS="$WORK/terminals-before.json" \
    orca_terminal_by_pane tab-9 leaf-9
expect_exit 1 "by_pane: a pane Orca does not list exits 1"
expect_same '' "$(cat "$WORK/pane-missing.out")" "by_pane: prints nothing for an unknown pane"

printf '%s\n' 'not json' > "$WORK/terminals-broken.json"
reset_logs
call "$WORK/pane-broken.out" ORCA_TERMINALS="$WORK/terminals-broken.json" \
    orca_terminal_by_pane tab-1 leaf-1
expect_exit 2 "by_pane: output that is not JSON exits 2"

reset_logs
call "$WORK/pane-orca-down.out" ORCA_LIST_FAIL=1 \
    ORCA_TERMINALS="$WORK/terminals-before.json" orca_terminal_by_pane tab-1 leaf-1
expect_exit 3 "by_pane: a failing orca exits 3"
expect_has 'orca offline' "by_pane: passes Orca's stderr through" "$WORK/pane-orca-down.out.err"
expect_same '' "$(cat "$WORK/pane-orca-down.out")" "by_pane: prints nothing when Orca fails"

# --- terminal by handle: the lookup of an adopted terminal (规格 #26) ----------
# A session Orca dispatched or adopted may carry no ORCA_TAB_ID/ORCA_AGENT_PANE,
# only the handle every Orca terminal inherits; `terminal show --terminal` is
# how that handle becomes a worktree path. Same receipt as by_pane, same codes.

write_show() { # file handle -> a receipt whose worktreePath is /w/repo
  # The path is written inside the script, not passed as an argument: a bare
  # `/w/repo` argument is a drive path (`W:/repo`) to an MSYS native node.
  node -e '
    const fs = require("fs");
    const [file, handle] = process.argv.slice(1);
    fs.writeFileSync(file, JSON.stringify({ok: true, result: {terminal: {
      handle, tabId: "tab-1", leafId: "leaf-1", worktreePath: "/w/repo", title: "/repo 7"}}}));
  ' "$@"
}

reset_logs
write_show "$WORK/show-self.json" term_self
call "$WORK/by-handle.out" ORCA_SHOW="$WORK/show-self.json" orca_terminal_by_handle term_self
expect_exit 0 "by_handle: exits 0"
expect_same "$(printf 'terminal\nARG show\nARG --terminal\nARG term_self\nARG --json')" "$(cat "$ORCA_LOG")" \
  "by_handle: asks Orca about that one handle, as JSON"
expect_same "$(printf 'term_self\t/w/repo')" "$(cat "$WORK/by-handle.out")" \
  "by_handle: prints the handle and the worktree path of that terminal"

reset_logs
printf '%s\n' '{"ok":false,"error":{"code":"not_found","message":"no such terminal"}}' > "$WORK/show-missing.json"
call "$WORK/by-handle-missing.out" ORCA_SHOW="$WORK/show-missing.json" orca_terminal_by_handle term_gone
expect_exit 1 "by_handle: a terminal Orca does not have exits 1"
expect_same '' "$(cat "$WORK/by-handle-missing.out")" "by_handle: prints nothing for a terminal Orca does not have"

reset_logs
printf '%s\n' '{"ok":true,"result":{"terminal":{"handle":"term_x","tabId":"tab-1"}}}' > "$WORK/show-nopath.json"
call "$WORK/by-handle-nopath.out" ORCA_SHOW="$WORK/show-nopath.json" orca_terminal_by_handle term_x
expect_exit 0 "by_handle: a terminal without a worktree path still exits 0"
expect_same "$(printf 'term_x\t')" "$(cat "$WORK/by-handle-nopath.out")" \
  "by_handle: prints an empty path when Orca gives none"

reset_logs
printf '%s\n' 'not json' > "$WORK/show-broken.json"
call "$WORK/by-handle-broken.out" ORCA_SHOW="$WORK/show-broken.json" orca_terminal_by_handle term_self
expect_exit 2 "by_handle: output that is not JSON exits 2"

reset_logs
call "$WORK/by-handle-down.out" ORCA_SHOW_FAIL=1 orca_terminal_by_handle term_self
expect_exit 3 "by_handle: a failing orca exits 3"
expect_has 'orca offline' "by_handle: passes Orca's stderr through" "$WORK/by-handle-down.out.err"
expect_same '' "$(cat "$WORK/by-handle-down.out")" "by_handle: prints nothing when Orca fails"

reset_logs
call "$WORK/by-handle-empty.out" orca_terminal_by_handle ''
expect_exit 64 "by_handle without a handle exits 64"
expect_has 'handle' "by_handle without a handle says what is missing" "$WORK/by-handle-empty.out.err"
expect_empty_log "by_handle without a handle never starts Orca" "$ORCA_LOG"

# --- terminal and worktree: the calls close-self and keeper make ---------------

reset_logs
call "$WORK/close.out" orca_terminal_close term_self
expect_exit 0 "terminal close: exits 0"
expect_same "$(printf 'terminal\nARG close\nARG --terminal\nARG term_self\nARG --tab')" "$(cat "$ORCA_LOG")" \
  "terminal close: closes the whole tab of that one terminal"

reset_logs
call "$WORK/close-empty.out" orca_terminal_close ''
expect_exit 64 "terminal close without a handle exits 64"
expect_has 'handle' "terminal close without a handle says what is missing" "$WORK/close-empty.out.err"
expect_empty_log "terminal close without a handle never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/send-text.out" orca_terminal_send term_self '继续。'
expect_exit 0 "terminal send: exits 0"
expect_same "$(printf 'terminal\nARG send\nARG --terminal\nARG term_self\nARG --text\nARG 继续。\nARG --enter')" \
  "$(cat "$ORCA_LOG")" "terminal send: types the text into that terminal and presses Enter"

reset_logs
call "$WORK/send-text-empty.out" orca_terminal_send term_self ''
expect_exit 64 "terminal send without text exits 64"
expect_empty_log "terminal send without text never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/rm.out" orca_worktree_rm '/w/repo wt'
expect_exit 0 "worktree rm: exits 0"
expect_same "$(printf 'worktree\nARG rm\nARG --worktree\nARG path:/w/repo wt\nARG --force\nARG --delete-branch')" \
  "$(cat "$ORCA_LOG")" "worktree rm: removes that path, forced, together with its branch"

reset_logs
call "$WORK/rm-empty.out" orca_worktree_rm ''
expect_exit 64 "worktree rm without a path exits 64"
expect_empty_log "worktree rm without a path never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/repos.out" orca_repo_list
expect_exit 0 "repo list: exits 0"
expect_same "$(printf 'repo\nARG list\nARG --json')" "$(cat "$ORCA_LOG")" \
  "repo list: asks for the registry as JSON"

# --- status: the call launch-wave starts with -----------------------------------

reset_logs
call "$WORK/status.out" orca_status
expect_exit 0 "status: exits 0"
expect_same "$(printf 'status\nARG --json')" "$(cat "$ORCA_LOG")" \
  "status: asks whether Orca is up, as JSON"

# --- worktree list and create: the calls launch-wave makes ----------------------

reset_logs
call "$WORK/worktrees.out" orca_worktree_list
expect_exit 0 "worktree list: exits 0"
expect_same "$(printf 'worktree\nARG list\nARG --json')" "$(cat "$ORCA_LOG")" \
  "worktree list: asks for the worktrees as JSON"

# --- worktree ps: the page the sweep judges workers on (GitHub #100) -----------

reset_logs
call "$WORK/ps.out" orca_worktree_ps
expect_exit 0 "worktree ps: exits 0"
expect_same "$(printf 'worktree\nARG ps\nARG --json\nARG --limit\nARG 1000')" "$(cat "$ORCA_LOG")" \
  "worktree ps: asks for the page as JSON with a row cap no machine reaches"

reset_logs
call "$WORK/ps-limit.out" orca_worktree_ps --limit 50
expect_exit 0 "worktree ps with --limit: exits 0"
expect_same "$(printf 'worktree\nARG ps\nARG --json\nARG --limit\nARG 50')" "$(cat "$ORCA_LOG")" \
  "worktree ps with --limit: passes the row cap the caller named"

reset_logs
call "$WORK/ps-limit-bad.out" orca_worktree_ps --limit 0
expect_exit 64 "worktree ps with --limit 0 exits 64"
expect_has 'rows' "worktree ps with --limit 0 says what it needs" "$WORK/ps-limit-bad.out.err"
expect_empty_log "worktree ps with --limit 0 never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/ps-unknown.out" orca_worktree_ps --since 7d
expect_exit 64 "worktree ps with an option it does not offer exits 64"
expect_has '--since' "worktree ps with an option it does not offer names it" "$WORK/ps-unknown.out.err"
expect_empty_log "worktree ps with an option it does not offer never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/create.out" orca_worktree_create '/w/repo main' spec-7 spec-7 origin/master 7 claude \
    '/implement-spec-split 7 --parallel 2'
expect_exit 0 "worktree create: exits 0"
expect_same "$(printf 'worktree\nARG create\nARG --repo\nARG path:/w/repo main\nARG --name\nARG spec-7\nARG --branch\nARG spec-7\nARG --base-branch\nARG origin/master\nARG --issue\nARG 7\nARG --no-parent\nARG --agent\nARG claude\nARG --prompt\nARG /implement-spec-split 7 --parallel 2\nARG --json')" \
  "$(cat "$ORCA_LOG")" \
  "worktree create: creates the branch off the base and starts the agent in it, as JSON"

reset_logs
call "$WORK/create-empty.out" orca_worktree_create '/w/repo main' spec-7 spec-7 origin/master 7 claude ''
expect_exit 64 "worktree create without a prompt exits 64"
expect_has 'prompt' "worktree create without a prompt says what is missing" "$WORK/create-empty.out.err"
expect_empty_log "worktree create without a prompt never starts Orca" "$ORCA_LOG"

# --- agent launch and terminal create: how launch-wave resumes a Spec ----------

reset_logs
call "$WORK/launch.out" orca_agent_launch openclaude '/w/spec-7' '/implement-spec-split 7 --resume'
expect_exit 0 "agent launch: exits 0"
expect_same "$(printf 'agent\nARG launch\nARG --agent\nARG openclaude\nARG --worktree\nARG path:/w/spec-7\nARG --prompt\nARG /implement-spec-split 7 --resume\nARG --json')" \
  "$(cat "$ORCA_LOG")" "agent launch: starts that agent in the existing worktree with the prompt, as JSON"

reset_logs
call "$WORK/launch-empty.out" orca_agent_launch openclaude '' '/implement-spec-split 7'
expect_exit 64 "agent launch without a worktree exits 64"
expect_has 'worktree path' "agent launch without a worktree says what is missing" "$WORK/launch-empty.out.err"
expect_empty_log "agent launch without a worktree never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/terminal-create.out" orca_terminal_create '/w/repo main' spec-7 \
    "cd /w/spec-7 && claude /implement-spec-split 7"
expect_exit 0 "terminal create: exits 0"
expect_same "$(printf 'terminal\nARG create\nARG --worktree\nARG path:/w/repo main\nARG --title\nARG spec-7\nARG --command\nARG cd /w/spec-7 && claude /implement-spec-split 7\nARG --json')" \
  "$(cat "$ORCA_LOG")" \
  "terminal create: opens a titled terminal in that worktree running the command, as JSON"

reset_logs
call "$WORK/terminal-create-empty.out" orca_terminal_create '/w/repo main' '' 'claude'
expect_exit 64 "terminal create without a title exits 64"
expect_has 'title' "terminal create without a title says what is missing" "$WORK/terminal-create-empty.out.err"
expect_empty_log "terminal create without a title never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/terminal-create-focus.out" orca_terminal_create '/w/repo main' 'Design session feature' \
    'claude --dangerously-skip-permissions --model opus --effort high' --focus
expect_exit 0 "terminal create --focus: exits 0"
expect_same "$(printf 'terminal\nARG create\nARG --worktree\nARG path:/w/repo main\nARG --title\nARG Design session feature\nARG --command\nARG claude --dangerously-skip-permissions --model opus --effort high\nARG --focus\nARG --json')" \
  "$(cat "$ORCA_LOG")" \
  "terminal create --focus: opens the terminal and switches to it, as JSON"

reset_logs
call "$WORK/terminal-create-other.out" orca_terminal_create '/w/repo main' t 'claude' --keep-open
expect_exit 64 "terminal create with an option it does not offer exits 64"
expect_has '--keep-open' "terminal create with an unknown option names it" "$WORK/terminal-create-other.out.err"
expect_empty_log "terminal create with an unknown option never starts Orca" "$ORCA_LOG"

# --- terminal switch and wait: how design-session.sh follows a Design session ----

reset_logs
call "$WORK/switch.out" orca_terminal_switch term_orchestrator
expect_exit 0 "terminal switch: exits 0"
expect_same "$(printf 'terminal\nARG switch\nARG --terminal\nARG term_orchestrator')" "$(cat "$ORCA_LOG")" \
  "terminal switch: brings that terminal's tab to the front"

reset_logs
call "$WORK/switch-empty.out" orca_terminal_switch ''
expect_exit 64 "terminal switch without a handle exits 64"
expect_has 'handle' "terminal switch without a handle says what is missing" "$WORK/switch-empty.out.err"
expect_empty_log "terminal switch without a handle never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/wait.out" orca_terminal_wait term_glm exit 7200000
expect_exit 0 "terminal wait: exits 0"
expect_same "$(printf 'terminal\nARG wait\nARG --terminal\nARG term_glm\nARG --for\nARG exit\nARG --timeout-ms\nARG 7200000\nARG --json')" \
  "$(cat "$ORCA_LOG")" "terminal wait: one blocking wait for the condition, with its timeout, as JSON"

reset_logs
call "$WORK/wait-empty.out" orca_terminal_wait '' exit 1000
expect_exit 64 "terminal wait without a handle exits 64"
expect_has 'handle' "terminal wait without a handle says what is missing" "$WORK/wait-empty.out.err"
expect_empty_log "terminal wait without a handle never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/wait-condition.out" orca_terminal_wait term_glm idle 1000
expect_exit 64 "terminal wait with a condition it does not offer exits 64"
expect_has 'idle' "terminal wait with an unknown condition names it" "$WORK/wait-condition.out.err"
expect_empty_log "terminal wait with an unknown condition never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/wait-timeout-word.out" orca_terminal_wait term_glm exit soon
expect_exit 64 "terminal wait with a word for a timeout exits 64"
expect_has 'soon' "terminal wait with a word for a timeout names it" "$WORK/wait-timeout-word.out.err"
expect_empty_log "terminal wait with a word for a timeout never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/wait-timeout-none.out" orca_terminal_wait term_glm exit
expect_exit 64 "terminal wait without a timeout exits 64: a wait always carries one"
expect_empty_log "terminal wait without a timeout never starts Orca" "$ORCA_LOG"

# --- spec session dispatch: the calls launch-wave makes (#26, ticket #40) -------
# A Spec session is a child worktree of the main one (orca_worktree_create_child,
# tested with the Ticket form below), and Orca starts the agent in it: a worker
# is dispatched by worktree path and agent slot (never --terminal, never
# --model). A retry names the Task and the dispatch it retries. The terminal is
# read as a rendered screen; terminal show keeps a preview after the process
# has exited.

printf '%s\n' '/implement-spec-split 7 --auto-land --parallel 2' > "$WORK/spec-7.md"

reset_logs
call "$WORK/dispatch.out" orca_orchestration_worker_dispatch run_abc --worktree '/w/spec-7' \
    --agent openclaude --spec-file "$WORK/spec-7.md" --timeout-ms 900000
expect_exit 0 "worker dispatch: exits 0"
expect_same "$(printf 'orchestration\nARG worker-start\nARG --run\nARG run_abc\nARG --worktree\nARG path:/w/spec-7\nARG --agent\nARG openclaude\nARG --spec-file\nARG %s\nARG --json\nARG --timeout-ms\nARG 900000' "$WORK/spec-7.md")" \
  "$(cat "$ORCA_LOG")" \
  "worker dispatch: names the Run, places the worker by worktree path with the agent slot and reads the spec from the file, as JSON"

reset_logs
call "$WORK/dispatch-no-timeout.out" orca_orchestration_worker_dispatch run_abc --worktree '/w/spec-7' \
    --agent openclaude --spec-file "$WORK/spec-7.md"
expect_exit 0 "worker dispatch without --timeout-ms: exits 0"
expect_same "$(printf 'orchestration\nARG worker-start\nARG --run\nARG run_abc\nARG --worktree\nARG path:/w/spec-7\nARG --agent\nARG openclaude\nARG --spec-file\nARG %s\nARG --json' "$WORK/spec-7.md")" \
  "$(cat "$ORCA_LOG")" "worker dispatch without --timeout-ms: no timeout argument at all"

reset_logs
call "$WORK/dispatch-retry.out" orca_orchestration_worker_dispatch run_abc --worktree '/w/spec-7' \
    --agent openclaude --task task_7 --retry-of ctx_first --timeout-ms 1000
expect_exit 0 "worker dispatch retry: exits 0"
expect_same "$(printf 'orchestration\nARG worker-start\nARG --run\nARG run_abc\nARG --worktree\nARG path:/w/spec-7\nARG --agent\nARG openclaude\nARG --task\nARG task_7\nARG --retry-of\nARG ctx_first\nARG --json\nARG --timeout-ms\nARG 1000')" \
  "$(cat "$ORCA_LOG")" \
  "worker dispatch retry: names the Task and the dispatch it retries, repeating the placement and reading no spec file"

# The direct-dispatch form (ticket #315's probe): a keeper with no terminal
# identity presents the coordination terminal it opened with --from, on the
# first dispatch and on a retry alike; the Run it names was created the same
# way. worker-stop needs no identity (probe: bare worker-stop succeeds without
# any ORCA_* variable, and the CLI takes no --from there).

reset_logs
call "$WORK/dispatch-from.out" orca_orchestration_worker_dispatch run_abc --worktree '/w/spec-7' \
    --agent openclaude --spec-file "$WORK/spec-7.md" --timeout-ms 90000 --from term_coord
expect_exit 0 "worker dispatch --from: exits 0"
expect_same "$(printf 'orchestration\nARG worker-start\nARG --run\nARG run_abc\nARG --worktree\nARG path:/w/spec-7\nARG --agent\nARG openclaude\nARG --spec-file\nARG %s\nARG --json\nARG --timeout-ms\nARG 90000\nARG --from\nARG term_coord' "$WORK/spec-7.md")" \
  "$(cat "$ORCA_LOG")" \
  "worker dispatch --from: the first dispatch carries the coordination terminal, as JSON"

reset_logs
call "$WORK/dispatch-from-retry.out" orca_orchestration_worker_dispatch run_abc --worktree '/w/spec-7' \
    --agent openclaude --task task_7 --retry-of ctx_first --from term_coord
expect_exit 0 "worker dispatch retry --from: exits 0"
expect_same "$(printf 'orchestration\nARG worker-start\nARG --run\nARG run_abc\nARG --worktree\nARG path:/w/spec-7\nARG --agent\nARG openclaude\nARG --task\nARG task_7\nARG --retry-of\nARG ctx_first\nARG --json\nARG --from\nARG term_coord')" \
  "$(cat "$ORCA_LOG")" \
  "worker dispatch retry --from: the retry carries the coordination terminal too, as JSON"

reset_logs
call "$WORK/dispatch-from-empty.out" orca_orchestration_worker_dispatch run_abc --worktree '/w/spec-7' \
    --agent openclaude --spec-file "$WORK/spec-7.md" --from ''
expect_exit 64 "worker dispatch with an empty --from exits 64"
expect_empty_log "worker dispatch with an empty --from never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/dispatch-from-option.out" orca_orchestration_worker_dispatch run_abc --worktree '/w/spec-7' \
    --agent openclaude --spec-file "$WORK/spec-7.md" --from --json
expect_exit 64 "worker dispatch with --from followed by an option exits 64"
expect_empty_log "worker dispatch with --from followed by an option never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/dispatch-task.out" orca_orchestration_worker_dispatch run_abc --worktree '/w/spec-7' \
    --agent openclaude --task task_7
expect_exit 0 "worker dispatch by Task: exits 0"
expect_same "$(printf 'orchestration\nARG worker-start\nARG --run\nARG run_abc\nARG --worktree\nARG path:/w/spec-7\nARG --agent\nARG openclaude\nARG --task\nARG task_7\nARG --json')" \
  "$(cat "$ORCA_LOG")" "worker dispatch by Task: the Task carries the spec, so no spec file"

reset_logs
call "$WORK/dispatch-empty.out" orca_orchestration_worker_dispatch '' --worktree '/w/spec-7' \
    --agent openclaude --spec-file "$WORK/spec-7.md"
expect_exit 64 "worker dispatch with an empty Run id exits 64"
expect_has 'Run id' "worker dispatch with an empty Run id says what is missing" "$WORK/dispatch-empty.out.err"
expect_empty_log "worker dispatch with an empty Run id never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/dispatch-twice.out" orca_orchestration_worker_dispatch run_abc --run run_other \
    --worktree '/w/spec-7' --agent openclaude --spec-file "$WORK/spec-7.md"
expect_exit 64 "worker dispatch with a second --run exits 64"
expect_empty_log "worker dispatch with a second --run never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/dispatch-no-worktree.out" orca_orchestration_worker_dispatch run_abc \
    --agent openclaude --spec-file "$WORK/spec-7.md"
expect_exit 64 "worker dispatch without --worktree exits 64"
expect_has 'worktree' "worker dispatch without --worktree says what is missing" "$WORK/dispatch-no-worktree.out.err"
expect_empty_log "worker dispatch without --worktree never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/dispatch-no-agent.out" orca_orchestration_worker_dispatch run_abc \
    --worktree '/w/spec-7' --spec-file "$WORK/spec-7.md"
expect_exit 64 "worker dispatch without --agent exits 64"
expect_has 'agent' "worker dispatch without --agent says what is missing" "$WORK/dispatch-no-agent.out.err"
expect_empty_log "worker dispatch without --agent never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/dispatch-no-spec.out" orca_orchestration_worker_dispatch run_abc \
    --worktree '/w/spec-7' --agent openclaude
expect_exit 64 "worker dispatch without a spec file or a Task exits 64"
expect_has 'spec' "worker dispatch without a spec says what is missing" "$WORK/dispatch-no-spec.out.err"
expect_empty_log "worker dispatch without a spec never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/dispatch-both.out" orca_orchestration_worker_dispatch run_abc --worktree '/w/spec-7' \
    --agent openclaude --spec-file "$WORK/spec-7.md" --task task_7
expect_exit 64 "worker dispatch with both a spec file and a Task exits 64"
expect_has 'one' "worker dispatch with both a spec file and a Task says to give one" "$WORK/dispatch-both.out.err"
expect_empty_log "worker dispatch with both a spec file and a Task never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/dispatch-retry-no-task.out" orca_orchestration_worker_dispatch run_abc --worktree '/w/spec-7' \
    --agent openclaude --spec-file "$WORK/spec-7.md" --retry-of ctx_first
expect_exit 64 "worker dispatch with --retry-of but no Task exits 64"
expect_has '--task' "worker dispatch with --retry-of but no Task says the Task is needed" \
  "$WORK/dispatch-retry-no-task.out.err"
expect_empty_log "worker dispatch with --retry-of but no Task never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/dispatch-model.out" orca_orchestration_worker_dispatch run_abc --worktree '/w/spec-7' \
    --agent openclaude --spec-file "$WORK/spec-7.md" --model glm-5.3-flash
expect_exit 64 "worker dispatch with --model exits 64: the agent slot runs the model from its own config"
expect_has '--model' "worker dispatch with an option it does not offer names it" "$WORK/dispatch-model.out.err"
expect_empty_log "worker dispatch with an option it does not offer never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/dispatch-terminal.out" orca_orchestration_worker_dispatch run_abc --worktree '/w/spec-7' \
    --agent openclaude --spec-file "$WORK/spec-7.md" --terminal term_glm
expect_exit 64 "worker dispatch with --terminal exits 64: adopting a terminal is worker_start's form"
expect_has '--terminal' "worker dispatch told about --terminal names it" "$WORK/dispatch-terminal.out.err"
expect_empty_log "worker dispatch with --terminal never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/dispatch-timeout-word.out" orca_orchestration_worker_dispatch run_abc --worktree '/w/spec-7' \
    --agent openclaude --spec-file "$WORK/spec-7.md" --timeout-ms soon
expect_exit 64 "worker dispatch with a word for --timeout-ms exits 64"
expect_has 'soon' "worker dispatch with a word for a timeout names it" "$WORK/dispatch-timeout-word.out.err"
expect_empty_log "worker dispatch with a word for a timeout never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/dispatch-timeout-zero.out" orca_orchestration_worker_dispatch run_abc --worktree '/w/spec-7' \
    --agent openclaude --spec-file "$WORK/spec-7.md" --timeout-ms 0
expect_exit 64 "worker dispatch with --timeout-ms 0 exits 64"
expect_empty_log "worker dispatch with --timeout-ms 0 never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/stop.out" orca_orchestration_worker_stop ctx_first
expect_exit 0 "worker stop: exits 0"
expect_same "$(printf 'orchestration\nARG worker-stop\nARG --dispatch\nARG ctx_first\nARG --json')" "$(cat "$ORCA_LOG")" \
  "worker stop: stops that dispatch, as JSON"

reset_logs
call "$WORK/stop-empty.out" orca_orchestration_worker_stop ''
expect_exit 64 "worker stop without a dispatch exits 64"
expect_has 'dispatch' "worker stop without a dispatch says what is missing" "$WORK/stop-empty.out.err"
expect_empty_log "worker stop without a dispatch never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/read-screen.out" orca_terminal_read term_spec --screen
expect_exit 0 "terminal read --screen: exits 0"
expect_same "$(printf 'terminal\nARG read\nARG --terminal\nARG term_spec\nARG --screen\nARG --json')" "$(cat "$ORCA_LOG")" \
  "terminal read --screen: reads the rendered screen of that terminal, as JSON"

reset_logs
call "$WORK/read-screen-limit.out" orca_terminal_read term_spec --screen --limit 60
expect_exit 0 "terminal read --screen --limit: exits 0"
expect_same "$(printf 'terminal\nARG read\nARG --terminal\nARG term_spec\nARG --screen\nARG --limit\nARG 60\nARG --json')" \
  "$(cat "$ORCA_LOG")" "terminal read --screen --limit: the limit follows the screen flag"

reset_logs
call "$WORK/read-stream.out" orca_terminal_read term_spec
expect_exit 0 "terminal read without --screen: exits 0"
expect_same "$(printf 'terminal\nARG read\nARG --terminal\nARG term_spec\nARG --json')" "$(cat "$ORCA_LOG")" \
  "terminal read without --screen: the accumulated output, as JSON"

reset_logs
call "$WORK/read-empty.out" orca_terminal_read '' --screen
expect_exit 64 "terminal read without a handle exits 64"
expect_has 'handle' "terminal read without a handle says what is missing" "$WORK/read-empty.out.err"
expect_empty_log "terminal read without a handle never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/read-cursor.out" orca_terminal_read term_spec --screen --cursor 12
expect_exit 64 "terminal read with --cursor exits 64: the library reads the screen or the stream, never a window"
expect_has '--cursor' "terminal read with an option it does not offer names it" "$WORK/read-cursor.out.err"
expect_empty_log "terminal read with an option it does not offer never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/read-limit-word.out" orca_terminal_read term_spec --limit many
expect_exit 64 "terminal read with a word for --limit exits 64"
expect_has 'many' "terminal read with a word for a limit names it" "$WORK/read-limit-word.out.err"
expect_empty_log "terminal read with a word for a limit never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/terminal-show.out" orca_terminal_show term_spec
expect_exit 0 "terminal show: exits 0"
expect_same "$(printf 'terminal\nARG show\nARG --terminal\nARG term_spec\nARG --json')" "$(cat "$ORCA_LOG")" \
  "terminal show: asks for that terminal's metadata and preview, as JSON"

reset_logs
call "$WORK/terminal-show-empty.out" orca_terminal_show ''
expect_exit 64 "terminal show without a handle exits 64"
expect_has 'handle' "terminal show without a handle says what is missing" "$WORK/terminal-show-empty.out.err"
expect_empty_log "terminal show without a handle never starts Orca" "$ORCA_LOG"

# --- orchestration check --types: the wake condition of one blocking wait -----
# stage-dispatch.sh waits for a worker_done alone; --types narrows what wakes
# the wait and changes nothing else about the call.

reset_logs
call "$WORK/check-types.out" orca_orchestration_check run_abc --take --types worker_done --timeout-ms 1500
expect_exit 0 "check --types: exits 0"
expect_same "$(printf 'orchestration\nARG check\nARG --run\nARG run_abc\nARG --json\nARG --types\nARG worker_done\nARG --wait\nARG --timeout-ms\nARG 1500')" \
  "$(cat "$ORCA_LOG")" "check --types: names the types it wakes on, in one blocking call that takes"

reset_logs
call "$WORK/check-types-peek.out" orca_orchestration_check run_abc --types worker_done
expect_exit 0 "check --types without a wait: exits 0"
expect_same "$(printf 'orchestration\nARG check\nARG --run\nARG run_abc\nARG --json\nARG --types\nARG worker_done\nARG --peek')" \
  "$(cat "$ORCA_LOG")" "check --types without a wait: still peeks"

reset_logs
call "$WORK/check-types-empty.out" orca_orchestration_check run_abc --types ''
expect_exit 64 "check --types without a value exits 64"
expect_has 'types' "check --types without a value says what is missing" "$WORK/check-types-empty.out.err"
expect_empty_log "check --types without a value never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/check-types-option.out" orca_orchestration_check run_abc --types --take
expect_exit 64 "check --types followed by an option exits 64"
expect_empty_log "check --types followed by an option never starts Orca" "$ORCA_LOG"

# --- orchestration worker-show and worker-release: what stage-dispatch.sh ----
# --- checks before it releases, and the release itself -------------------------
# Both address one dispatch; there is no Run to name.

reset_logs
call "$WORK/show.out" orca_orchestration_worker_show ctx_abc
expect_exit 0 "worker-show: exits 0"
expect_same "$(printf 'orchestration\nARG worker-show\nARG --dispatch\nARG ctx_abc\nARG --json')" "$(cat "$ORCA_LOG")" \
  "worker-show: asks for that dispatch, as JSON"

reset_logs
call "$WORK/show-empty.out" orca_orchestration_worker_show ''
expect_exit 64 "worker-show without a dispatch id exits 64"
expect_has 'dispatch' "worker-show without a dispatch id says what is missing" "$WORK/show-empty.out.err"
expect_empty_log "worker-show without a dispatch id never starts Orca" "$ORCA_LOG"

# --full is the record stage-dispatch.sh verify reads the worker's model from
# (projection.provider, which Orca reads off the worker's TUI).
reset_logs
call "$WORK/show-full.out" orca_orchestration_worker_show ctx_abc --full
expect_exit 0 "worker-show --full: exits 0"
expect_same "$(printf 'orchestration\nARG worker-show\nARG --dispatch\nARG ctx_abc\nARG --full\nARG --json')" "$(cat "$ORCA_LOG")" \
  "worker-show --full: asks for the full record of that dispatch, as JSON"

reset_logs
call "$WORK/show-bogus.out" orca_orchestration_worker_show ctx_abc --verbose
expect_exit 64 "worker-show with an unknown option exits 64"
expect_has '--full' "worker-show with an unknown option names the one option it takes" "$WORK/show-bogus.out.err"
expect_empty_log "worker-show with an unknown option never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/release.out" orca_orchestration_worker_release ctx_abc
expect_exit 0 "worker-release: exits 0"
expect_same "$(printf 'orchestration\nARG worker-release\nARG --dispatch\nARG ctx_abc\nARG --json')" "$(cat "$ORCA_LOG")" \
  "worker-release: releases that dispatch, as JSON"

reset_logs
call "$WORK/release-empty.out" orca_orchestration_worker_release ''
expect_exit 64 "worker-release without a dispatch id exits 64"
expect_has 'dispatch' "worker-release without a dispatch id says what is missing" "$WORK/release-empty.out.err"
expect_empty_log "worker-release without a dispatch id never starts Orca" "$ORCA_LOG"

# --- orchestration worker-list: how keeper.sh finds the worker of a Spec worktree
# A query with no Run to name: the keeper has no Run of its own and must see
# every worker. One page per call; --cursor asks for the page after the one
# whose nextCursor it carries, and the caller walks the pages.

reset_logs
call "$WORK/list.out" orca_orchestration_worker_list
expect_exit 0 "worker-list: exits 0"
expect_same "$(printf 'orchestration\nARG worker-list\nARG --json')" "$(cat "$ORCA_LOG")" \
  "worker-list: asks for the workers as JSON, with no Run and no filter"

reset_logs
call "$WORK/list-cursor.out" orca_orchestration_worker_list --cursor c2
expect_exit 0 "worker-list --cursor: exits 0"
expect_same "$(printf 'orchestration\nARG worker-list\nARG --json\nARG --cursor\nARG c2')" "$(cat "$ORCA_LOG")" \
  "worker-list --cursor: asks for the page after that cursor"

reset_logs
call "$WORK/list-cursor-empty.out" orca_orchestration_worker_list --cursor ''
expect_exit 64 "worker-list --cursor without a value exits 64"
expect_has 'cursor' "worker-list --cursor without a value says what is missing" "$WORK/list-cursor-empty.out.err"
expect_empty_log "worker-list --cursor without a value never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/list-cursor-option.out" orca_orchestration_worker_list --cursor --take
expect_exit 64 "worker-list --cursor followed by an option exits 64"
expect_empty_log "worker-list --cursor followed by an option never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/list-run.out" orca_orchestration_worker_list --run run_abc
expect_exit 64 "worker-list with --run exits 64: the keeper must see every worker"
expect_has '--run' "worker-list with an option it does not offer names it" "$WORK/list-run.out.err"
expect_empty_log "worker-list with an option it does not offer never starts Orca" "$ORCA_LOG"

# --- worktree create with a parent: the child worktree of a Ticket ------------
# The Ticket worktree hangs under the Spec worktree, on its own branch off the
# Integration branch; no agent is started in it (stage-dispatch.sh opens the
# terminal itself).

reset_logs
call "$WORK/create-child.out" orca_worktree_create_child '/w/repo main' spec-26-t41 spec-26-t41 \
    spec-26 41 '/w/repo main/spec-26'
expect_exit 0 "worktree create with a parent: exits 0"
expect_same "$(printf 'worktree\nARG create\nARG --repo\nARG path:/w/repo main\nARG --name\nARG spec-26-t41\nARG --branch\nARG spec-26-t41\nARG --base-branch\nARG spec-26\nARG --issue\nARG 41\nARG --parent-worktree\nARG path:/w/repo main/spec-26\nARG --json')" \
  "$(cat "$ORCA_LOG")" \
  "worktree create with a parent: the child is filed under the parent, off the base branch, as JSON, with no agent or prompt"

reset_logs
call "$WORK/create-child-empty.out" orca_worktree_create_child '/w/repo main' spec-26-t41 spec-26-t41 \
    spec-26 41 ''
expect_exit 64 "worktree create with a parent, without the parent, exits 64"
expect_has 'parent' "worktree create without the parent says what is missing" "$WORK/create-child-empty.out.err"
expect_empty_log "worktree create without the parent never starts Orca" "$ORCA_LOG"

# --- Windows: every path: selector goes through cygpath -m first --------------
# The platform library asks `uname -s`; a MINGW/MSYS answer plus the fake
# cygpath -m turns the path into the C:/ form a native Orca reads. Every case
# above runs on the host's real uname, so a macOS/Linux run leaves paths as
# given -- the passthrough is what the older exact-match cases already assert.

reset_logs
call "$WORK/win-agent.out" ISS_TEST_UNAME_S=MINGW64_NT-10.0-19045 orca_agent_launch openclaude '/w/spec-7' 'go'
expect_exit 0 "agent launch on Windows: exits 0"
expect_same "$(printf 'agent\nARG launch\nARG --agent\nARG openclaude\nARG --worktree\nARG path:C:/w/spec-7\nARG --prompt\nARG go\nARG --json')" \
  "$(cat "$ORCA_LOG")" "agent launch on Windows: --worktree is in the C:/ form"

reset_logs
call "$WORK/win-create.out" ISS_TEST_UNAME_S=MINGW64_NT-10.0-19045 orca_worktree_create '/w/repo main' spec-7 spec-7 origin/master 7 claude 'go'
expect_exit 0 "worktree create on Windows: exits 0"
expect_same "$(printf 'worktree\nARG create\nARG --repo\nARG path:C:/w/repo main\nARG --name\nARG spec-7\nARG --branch\nARG spec-7\nARG --base-branch\nARG origin/master\nARG --issue\nARG 7\nARG --no-parent\nARG --agent\nARG claude\nARG --prompt\nARG go\nARG --json')" \
  "$(cat "$ORCA_LOG")" "worktree create on Windows: --repo is in the C:/ form"

reset_logs
call "$WORK/win-rm.out" ISS_TEST_UNAME_S=MSYS_NT-10.0-19045 orca_worktree_rm '/w/repo wt'
expect_exit 0 "worktree rm on Windows: exits 0"
expect_same "$(printf 'worktree\nARG rm\nARG --worktree\nARG path:C:/w/repo wt\nARG --force\nARG --delete-branch')" \
  "$(cat "$ORCA_LOG")" "worktree rm on Windows: --worktree is in the C:/ form"

reset_logs
call "$WORK/win-create-child.out" ISS_TEST_UNAME_S=MINGW64_NT-10.0-19045 orca_worktree_create_child \
    '/w/repo main' spec-26-t41 spec-26-t41 spec-26 41 '/w/repo main/spec-26'
expect_exit 0 "worktree create with a parent on Windows: exits 0"
expect_same "$(printf 'worktree\nARG create\nARG --repo\nARG path:C:/w/repo main\nARG --name\nARG spec-26-t41\nARG --branch\nARG spec-26-t41\nARG --base-branch\nARG spec-26\nARG --issue\nARG 41\nARG --parent-worktree\nARG path:C:/w/repo main/spec-26\nARG --json')" \
  "$(cat "$ORCA_LOG")" "worktree create with a parent on Windows: --repo and --parent-worktree are in the C:/ form"

reset_logs
call "$WORK/win-terminal.out" ISS_TEST_UNAME_S=MINGW64_NT-10.0-19045 orca_terminal_create \
    '/w/repo main' t 'bash "C:/run/launch.sh"'
expect_exit 0 "terminal create on Windows: exits 0"
expect_same "$(printf 'terminal\nARG create\nARG --worktree\nARG path:C:/w/repo main\nARG --title\nARG t\nARG --command\nARG bash "C:/run/launch.sh"\nARG --json')" \
  "$(cat "$ORCA_LOG")" "terminal create on Windows: --worktree is in the C:/ form; the command is passed through unchanged"

reset_logs
call "$WORK/win-dispatch.out" ISS_TEST_UNAME_S=MINGW64_NT-10.0-19045 orca_orchestration_worker_dispatch \
    run_abc --worktree '/w/spec-7' --agent openclaude --task task_7
expect_exit 0 "worker dispatch on Windows: exits 0"
expect_same "$(printf 'orchestration\nARG worker-start\nARG --run\nARG run_abc\nARG --worktree\nARG path:C:/w/spec-7\nARG --agent\nARG openclaude\nARG --task\nARG task_7\nARG --json')" \
  "$(cat "$ORCA_LOG")" "worker dispatch on Windows: --worktree is in the C:/ form"

# --- launch script: one bash invocation plus the exit record -----------------
LIBRUN=$WORK/launch
mkdir -p "$LIBRUN" || exit 1

reset_logs
call "$WORK/launch.out" orca_launch_script "$LIBRUN" claude --model opus
expect_exit 0 "launch script: exits 0"
expect_same "bash \"$LIBRUN/launch.sh\"" "$(cat "$WORK/launch.out")" \
  "launch script: prints one bash invocation of launch.sh"
expect_same "claude --model opus; echo \$? > $LIBRUN/exit-code" "$(cat "$LIBRUN/launch.sh")" \
  "launch script: writes the quoted command and records the exit status there"
expect_empty_log "launch script: never starts Orca" "$ORCA_LOG"

reset_logs
call "$WORK/launch-win.out" ISS_TEST_UNAME_S=MINGW64_NT-10.0-19045 \
  orca_launch_script "$LIBRUN" claude
expect_exit 0 "launch script on Windows: exits 0"
expect_same "bash \"C:$LIBRUN/launch.sh\"" "$(cat "$WORK/launch-win.out")" \
  "launch script on Windows: the launch.sh path is in the C:/ form"
expect_same "claude; echo \$? > $LIBRUN/exit-code" "$(cat "$LIBRUN/launch.sh")" \
  "launch script on Windows: writes the command at the MSYS path bash runs"

call "$WORK/launch-usage.out" orca_launch_script "$LIBRUN"
expect_exit 64 "launch script without a command exits 64"
expect_has 'command' "launch script without a command says what is missing" "$WORK/launch-usage.out.err"

printf '\n%d passed, %d failed\n' "$PASSED" "$FAILED"
printf 'LIB_ORCA_COUNT=%d\n' "$PASSED"
[ "$FAILED" -eq 0 ] || printf 'LIB_ORCA_FAILED=%d\n' "$FAILED"
[ "$FAILED" -eq 0 ]

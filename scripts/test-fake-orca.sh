#!/usr/bin/env bash
# Direct tests for the shared fake-Orca harness (票 #255): the fake
# scripts/testing/fake-orca.sh every workflow suite installs outside PATH and
# names through ISS_ORCA, and the refusing guard scripts/testing/guard-orca.sh
# every suite installs as `orca` on PATH. Nothing here starts Orca or touches
# the network: every case builds its own scenario root and run directory.
#
# The answer protocol is documented in scripts/testing/fake-orca.sh; the cases
# below pin it: address dispatch for every supported command, the loud failures
# for unsupported calls, selector keys with per-key order, exhaustion and its
# declared default, failure entries, inline and file responses, before/after
# hooks (including a failing hook), the one-line call log, the queue under
# concurrent calls, the entry claim against a non-mutex mkdir(1) stand-in (a
# fake mkdir on PATH that always exits 0, the ubuntu uutils shape), the guard,
# and the receipt references into scripts/testing/orca-fixtures/.
#
# The count line follows the 自测 convention: FAKE_ORCA_COUNT, plus
# FAKE_ORCA_FAILED when something failed.

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
FAKE=$ROOT/scripts/testing/fake-orca.sh
GUARD=$ROOT/scripts/testing/guard-orca.sh
RECEIPTS=$ROOT/scripts/testing/orca-fixtures
WORK=$(mktemp -d "${TMPDIR:-/tmp}/fake-orca-test.XXXXXX") || exit 125
US=$'\x1f'
PASSED=0
FAILED=0
RC=
CASE=
CASE_N=0
FIX=
RUN=
OUT=$WORK/out
ERR=$WORK/err

cleanup() {
  [ -z "${FAKE_ORCA_TEST_KEEP:-}" ] || return 0
  chmod -R u+w "$WORK" 2>/dev/null || true
  find "$WORK" -depth \( -type f -o -type l \) -delete 2>/dev/null || true
  find "$WORK" -depth -type d -empty -delete 2>/dev/null || true
}
trap cleanup EXIT

ok() { PASSED=$((PASSED + 1)); printf 'PASS %s\n' "$1"; }
bad() { FAILED=$((FAILED + 1)); printf 'FAIL %s: %s\n' "$1" "$2"; }

report() {
  printf '\n%d passed, %d failed\n' "$PASSED" "$FAILED"
  printf 'FAKE_ORCA_COUNT=%d\n' "$PASSED"
  [ "$FAILED" -eq 0 ] || printf 'FAKE_ORCA_FAILED=%d\n' "$FAILED"
}

if [ ! -f "$FAKE" ] || [ ! -f "$GUARD" ]; then
  printf 'test-fake-orca: missing %s or %s\n' "$FAKE" "$GUARD" >&2
  printf 'FAKE_ORCA_COUNT=0\n'
  printf 'FAKE_ORCA_FAILED=1\n'
  exit 1
fi

new_case() { # starts a fresh scenario root and run directory
  CASE_N=$((CASE_N + 1))
  CASE=$WORK/case-$CASE_N
  FIX=$CASE/fixture
  RUN=$CASE/run
  mkdir -p "$FIX" "$RUN"
}

fake() { # argv...: runs the fake against this case's scenario root and run dir
  env FAKE_ORCA_FIXTURE_DIR="$FIX" FAKE_ORCA_RUN_DIR="$RUN" \
    bash "$FAKE" "$@" > "$OUT" 2> "$ERR"
  RC=$?
}

expect_rc() { # expected name
  if [ "$RC" -eq "$1" ]; then
    ok "$2"
  else
    bad "$2" "exit=$RC, expected=$1; stderr=$(cat "$ERR")"
  fi
}

expect_out() { # expected name
  if [ "$(cat "$OUT")" = "$1" ]; then
    ok "$2"
  else
    bad "$2" "want [$1], got [$(cat "$OUT")]"
  fi
}

expect_out_empty() { # name
  if [ -s "$OUT" ]; then
    bad "$1" "stdout not empty: [$(cat "$OUT")]"
  else
    ok "$1"
  fi
}

expect_err_has() { # text name
  if grep -Fq -- "$1" "$ERR" 2>/dev/null; then
    ok "$2"
  else
    bad "$2" "missing [$1] in stderr [$(cat "$ERR" 2>/dev/null)]"
  fi
}

log_lines() {
  if [ -f "$RUN/calls.log" ]; then
    wc -l < "$RUN/calls.log" | tr -d ' '
  else
    printf '0'
  fi
}

log_line() { sed -n "${1}p" "$RUN/calls.log" 2>/dev/null; }

field_count() { # line: how many unit-separated fields it carries
  local line=$1 fields=()
  IFS=$US read -r -a fields <<< "$line" || true
  printf '%s' "${#fields[@]}"
}

field_of() { # line-number field-number: that field of a call-log line
  local line fields=()
  line=$(log_line "$1")
  IFS=$US read -r -a fields <<< "$line" || true
  printf '%s' "${fields[$(($2 - 1))]}"
}

guard() { # argv...: runs the shared guard with this case's guard log
  env FAKE_ORCA_GUARD_LOG="$CASE/guard.log" bash "$GUARD" "$@" > "$OUT" 2> "$ERR"
  RC=$?
}

# --- every supported command address dispatches ------------------------------

new_case
cat > "$CASE/addresses" <<'ADDR'
status|status --json
agent/launch|agent launch --agent impl --worktree path:/tmp/x --prompt go --json
repo/list|repo list --json
worktree/list|worktree list --json
worktree/create|worktree create --repo path:/tmp/r --name n --branch b --base-branch main --issue 1 --no-parent --agent impl --prompt go --json
worktree/rm|worktree rm --worktree path:/tmp/wt --force --delete-branch
terminal/list|terminal list --json
terminal/create|terminal create --worktree path:/tmp/wt --title t --command c --json
terminal/wait|terminal wait --terminal h1 --for exit --timeout-ms 1 --json
terminal/close|terminal close --terminal h1 --tab
terminal/switch|terminal switch --terminal h1
terminal/read|terminal read --terminal h1 --json
terminal/show|terminal show --terminal h1 --json
orchestration/run-create|orchestration run-create --objective o --json
orchestration/check|orchestration check --run r1 --json --peek
orchestration/worker-start|orchestration worker-start --run r1 --terminal h1 --spec-file spec.md --json
orchestration/worker-stop|orchestration worker-stop --dispatch d1 --json
orchestration/worker-show|orchestration worker-show --dispatch d1 --json
orchestration/worker-release|orchestration worker-release --dispatch d1 --json
orchestration/worker-list|orchestration worker-list --json
ADDR
while IFS='|' read -r addr callline; do
  mkdir -p "$FIX/$addr/default"
  printf 'answer:%s\n' "$addr" > "$FIX/$addr/default/stdout"
  # shellcheck disable=SC2086
  fake $callline
  if [ "$RC" -eq 0 ] && [ "$(cat "$OUT")" = "answer:$addr" ]; then
    ok "dispatches $addr"
  else
    bad "dispatches $addr" "exit=$RC, stdout=[$(cat "$OUT")], stderr=[$(cat "$ERR")]"
  fi
done < "$CASE/addresses"

# --- unsupported calls fail loudly, and are still logged ---------------------

new_case
fake worktree ps --json
expect_rc 70 'an unsupported subcommand exits 70'
expect_err_has 'worktree/ps' 'the unsupported subcommand is named on stderr'
fake orchestration send --run r1 --json
expect_rc 70 'an unsupported orchestration subcommand exits 70'
expect_err_has 'orchestration/send' 'the unsupported orchestration subcommand is named'
fake bogus
expect_rc 70 'an unknown command family exits 70'
if [ "$(log_lines)" -eq 3 ]; then
  ok 'unsupported calls are still logged, one line each'
else
  bad 'unsupported calls are still logged, one line each' "log lines=$(log_lines)"
fi

# --- a supported command without scenario data fails loudly ------------------

new_case
fake repo list --json
expect_rc 71 'a supported address without scenario data exits 71'
expect_err_has 'repo/list' 'the missing address is named on stderr'
expect_err_has "$FIX" 'the missing address message names the scenario root'

# --- inline, file, default and failure responses -----------------------------

new_case
mkdir -p "$FIX/repo/list/default"
printf 'inline body\n' > "$FIX/repo/list/default/stdout"
fake repo list --json
expect_rc 0 'an inline response answers with exit zero'
expect_out 'inline body' 'the inline response body is printed'

printf 'relative body\n' > "$FIX/payload.txt"
printf 'payload.txt\n' > "$FIX/repo/list/default/ref"
fake repo list --json
expect_rc 0 'a relative ref answers with exit zero'
expect_out 'relative body' 'a relative ref resolves under the scenario root'

printf '%s\n' "$RECEIPTS/worker-list-empty.json" > "$FIX/repo/list/default/ref"
fake repo list --json
if cmp -s "$OUT" "$RECEIPTS/worker-list-empty.json"; then
  ok 'an absolute ref answers with the referenced file byte for byte'
else
  bad 'an absolute ref answers with the referenced file byte for byte' "output differs from $RECEIPTS/worker-list-empty.json"
fi

printf 'stdout body\n' > "$FIX/repo/list/default/stdout"
printf '%s\n' "$RECEIPTS/worker-list-empty.json" > "$FIX/repo/list/default/ref"
fake repo list --json
if cmp -s "$OUT" "$RECEIPTS/worker-list-empty.json"; then
  ok 'ref wins over stdout when an entry declares both'
else
  bad 'ref wins over stdout when an entry declares both' "output is not the ref file"
fi

new_case
mkdir -p "$FIX/repo/list/default"
printf '%s\n' '/no/such/response.json' > "$FIX/repo/list/default/ref"
fake repo list --json
expect_rc 68 'a ref to a missing file exits 68'
expect_err_has '/no/such/response.json' 'the missing ref target is named on stderr'

new_case
mkdir -p "$FIX/repo/list/default"
printf '23\n' > "$FIX/repo/list/default/exit"
printf 'fake repo list: simulated failure\n' > "$FIX/repo/list/default/stderr"
fake repo list --json
expect_rc 23 'a failure entry returns its declared exit code'
expect_out_empty 'a failure entry prints no stdout'
expect_err_has 'simulated failure' 'a failure entry prints its declared stderr'

# --- selector keys: one ordered table per key and value ----------------------

new_case
WS=$FIX/orchestration/worker-show
mkdir -p "$WS/entries/1" "$WS/entries/2" "$WS/entries/3"
printf '%s\n' '--dispatch' > "$WS/keys"
printf '%s\n' 'ctx_a' > "$WS/entries/1/expect-dispatch"
printf 'answer-a1\n' > "$WS/entries/1/stdout"
printf '%s\n' 'ctx_b' > "$WS/entries/2/expect-dispatch"
printf 'answer-b1\n' > "$WS/entries/2/stdout"
printf '%s\n' 'ctx_a' > "$WS/entries/3/expect-dispatch"
printf 'answer-a2\n' > "$WS/entries/3/stdout"
fake orchestration worker-show --dispatch ctx_b --json
expect_out 'answer-b1' 'a selector key picks its own value table'
fake orchestration worker-show --dispatch ctx_a --json
expect_out 'answer-a1' 'the first entry of a value table is answered first'
fake orchestration worker-show --dispatch ctx_a --json
expect_out 'answer-a2' 'the next call of the same value table answers the next entry'
fake orchestration worker-show --dispatch ctx_a --json
expect_rc 66 'an exhausted value table without a default exits 66'
expect_err_has 'orchestration/worker-show' 'the exhausted address is named on stderr'
expect_err_has '--dispatch=ctx_a' 'the exhausted key and value are named on stderr'
expect_err_has 'after 2 answered call(s)' 'the exhaustion names how many calls were answered'

mkdir -p "$WS/default"
printf 'answer-default\n' > "$WS/default/stdout"
fake orchestration worker-show --dispatch ctx_a --json
expect_out 'answer-default' 'the declared default answers an exhausted table'
fake orchestration worker-show --dispatch ctx_a --json
expect_out 'answer-default' 'the default is not consumed by answering'

# A keyed table and the unkeyed list stay separate, and the declared key order
# decides which selector wins when a call carries two of them.
new_case
WC=$FIX/orchestration/worker-start
mkdir -p "$WC/entries/1" "$WC/entries/2"
printf -- '--cursor\n--terminal\n' > "$WC/keys"
printf 'cursor-value\n' > "$WC/entries/1/expect-cursor"
printf 'from-cursor\n' > "$WC/entries/1/stdout"
printf 'terminal-value\n' > "$WC/entries/2/expect-terminal"
printf 'from-terminal\n' > "$WC/entries/2/stdout"
fake orchestration worker-start --cursor cursor-value --terminal terminal-value --json
expect_out 'from-cursor' 'the first declared selector key wins when a call carries two'
fake orchestration worker-start --terminal terminal-value --run r1 --json
expect_out 'from-terminal' 'a call carrying the other declared key uses that table'
fake orchestration worker-start --run r1 --json
expect_rc 66 'an unkeyed call does not consume a keyed table or its default'

# A boolean flag can be a selector key by borrowing the word that always follows
# it: stage-dispatch declares --full on worker-show, whose value is the --json
# it always carries.
new_case
BF=$FIX/orchestration/worker-show
mkdir -p "$BF/entries/1"
printf '%s\n' '--full' > "$BF/keys"
printf '%s\n' '--json' > "$BF/entries/1/expect-full"
printf 'full-record\n' > "$BF/entries/1/stdout"
fake orchestration worker-show --full --json
expect_out 'full-record' 'a boolean flag declared as a selector key takes the word after it as its value'

# --- generic entries, defaults and exhaustion --------------------------------

new_case
RL=$FIX/repo/list
mkdir -p "$RL/entries/1"
printf 'first\n' > "$RL/entries/1/stdout"
fake repo list --json
expect_out 'first' 'an unkeyed address answers its first entry'
fake repo list --json
expect_rc 66 'an exhausted unkeyed address without a default exits 66'
expect_err_has 'after 1 answered call(s)' 'unkeyed exhaustion names the answered count'
mkdir -p "$RL/default"
printf 'fallback\n' > "$RL/default/stdout"
fake repo list --json
expect_out 'fallback' 'the default answers once the queue is exhausted'

# --- before and after hooks --------------------------------------------------

new_case
mkdir -p "$FIX/repo/list/default"
printf 'answered\n' > "$FIX/repo/list/default/stdout"
cat > "$CASE/hook-before.sh" <<'HOOK'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$FAKE_ORCA_RUN_DIR/hook-args"
printf '%s\n' "$FAKE_ORCA_FIXTURE_DIR" "$FAKE_ORCA_RUN_DIR" > "$FAKE_ORCA_RUN_DIR/hook-dirs"
HOOK
printf '%s\n' "$CASE/hook-before.sh" > "$FIX/repo/list/default/before"
fake repo list --json
expect_rc 0 'a before hook runs before a successful answer'
expect_out 'answered' 'the answer follows the before hook'
if [ "$(cat "$RUN/hook-args")" = 'repo
list
--json' ]; then
  ok 'the before hook receives the full call arguments'
else
  bad 'the before hook receives the full call arguments' "got [$(cat "$RUN/hook-args")]"
fi
if [ "$(cat "$RUN/hook-dirs")" = "$FIX
$RUN" ]; then
  ok 'the before hook receives the scenario root and the run directory'
else
  bad 'the before hook receives the scenario root and the run directory' "got [$(cat "$RUN/hook-dirs")]"
fi

new_case
cat > "$CASE/hook-after.sh" <<'HOOK'
#!/usr/bin/env bash
printf 'ran\n' > "$FAKE_ORCA_RUN_DIR/after-ran"
HOOK
mkdir -p "$FIX/repo/list/default"
printf 'answered\n' > "$FIX/repo/list/default/stdout"
printf '%s\n' "$CASE/hook-after.sh" > "$FIX/repo/list/default/after"
fake repo list --json
expect_rc 0 'an after hook runs after a successful answer'
expect_out 'answered' 'the answer is printed when an after hook is declared'
if [ "$(cat "$RUN/after-ran" 2>/dev/null)" = 'ran' ]; then
  ok 'the after hook ran'
else
  bad 'the after hook ran' 'marker file missing'
fi

new_case
cat > "$CASE/hook-fail.sh" <<'HOOK'
#!/usr/bin/env bash
exit 7
HOOK
mkdir -p "$FIX/repo/list/default"
printf 'never printed\n' > "$FIX/repo/list/default/stdout"
printf '%s\n' "$CASE/hook-fail.sh" > "$FIX/repo/list/default/before"
fake repo list --json
expect_rc 67 'a failing before hook ends the call loudly'
expect_out_empty 'a failing before hook answers nothing'
expect_err_has 'hook-fail.sh' 'the failing hook is named on stderr'

new_case
cat > "$CASE/hook-fail.sh" <<'HOOK'
#!/usr/bin/env bash
exit 7
HOOK
mkdir -p "$FIX/repo/list/default"
printf 'printed before the hook\n' > "$FIX/repo/list/default/stdout"
printf '%s\n' "$CASE/hook-fail.sh" > "$FIX/repo/list/default/after"
fake repo list --json
expect_rc 67 'a failing after hook ends the call loudly'
expect_err_has 'hook-fail.sh' 'the failing after hook is named on stderr'

# --- the unified call log ----------------------------------------------------

new_case
mkdir -p "$FIX/repo/list/default" "$FIX/terminal/create/default"
printf 'ok\n' > "$FIX/repo/list/default/stdout"
printf 'ok\n' > "$FIX/terminal/create/default/stdout"
fake repo list --json
if [ "$(log_lines)" -eq 1 ]; then
  ok 'one call writes exactly one log line'
else
  bad 'one call writes exactly one log line' "lines=$(log_lines)"
fi
if [ "$(log_line 1)" = "repo${US}list${US}--json" ]; then
  ok 'the log line is the full argv separated by the unit separator'
else
  bad 'the log line is the full argv separated by the unit separator' "got [$(log_line 1)]"
fi
if [ "$(field_count "$(log_line 1)")" = 3 ]; then
  ok 'plain arguments keep their boundaries in the log'
else
  bad 'plain arguments keep their boundaries in the log' "fields=$(field_count "$(log_line 1)")"
fi
fake terminal create --worktree 'path:/tmp/a b' --title 'hello world' --command 'echo hi' --json
if [ "$(field_of 2 4)" = 'path:/tmp/a b' ] && [ "$(field_of 2 6)" = 'hello world' ] && [ "$(field_of 2 8)" = 'echo hi' ]; then
  ok 'arguments with spaces survive the log as one field each'
else
  bad 'arguments with spaces survive the log as one field each' "line=[$(log_line 2)]"
fi
fake terminal create --worktree 'path:/tmp/a b' --title "$(printf 'line1\nline2')" --command 'back\slash' --json
if [ "$(log_lines)" -eq 3 ]; then
  ok 'an argument with a newline keeps the call to one log line'
else
  bad 'an argument with a newline keeps the call to one log line' "lines=$(log_lines)"
fi
if grep -Fq 'line1\nline2' "$RUN/calls.log" && grep -Fq 'back\\slash' "$RUN/calls.log"; then
  ok 'newlines and backslashes are escaped so the boundary is restorable'
else
  bad 'newlines and backslashes are escaped so the boundary is restorable' "log=[$(cat "$RUN/calls.log")]"
fi

# --- concurrent calls: the log never interleaves and the queue neither
# --- loses nor duplicates an entry -------------------------------------------
# Each call here is a short line (repo list --json), so this pins the boundary
# only for short lines: a line longer than the stdio buffer may be written in
# more than one write, and its atomicity under concurrency is not verified.

new_case
QL=$FIX/repo/list
mkdir -p "$QL/entries"
i=1
: > "$CASE/expected"
while [ "$i" -le 10 ]; do
  mkdir -p "$QL/entries/$i"
  printf 'answer-%s\n' "$i" > "$QL/entries/$i/stdout"
  printf 'answer-%s\n' "$i" >> "$CASE/expected"
  i=$((i + 1))
done
i=1
while [ "$i" -le 10 ]; do
  env FAKE_ORCA_FIXTURE_DIR="$FIX" FAKE_ORCA_RUN_DIR="$RUN" \
    bash "$FAKE" repo list --json > "$CASE/out-$i" 2> "$CASE/err-$i" &
  i=$((i + 1))
done
wait
if [ -z "$(cat "$CASE"/err-* 2>/dev/null)" ]; then
  ok 'concurrent calls all exit cleanly'
else
  bad 'concurrent calls all exit cleanly' "$(cat "$CASE"/err-* 2>/dev/null | head -n 3)"
fi
expected=$(sort "$CASE/expected" | tr '\n' ' ')
got=$(cat "$CASE"/out-* 2>/dev/null | sort | tr '\n' ' ')
if [ "$got" = "$expected" ]; then
  ok 'concurrent calls consume ten distinct entries without loss or duplication'
else
  bad 'concurrent calls consume ten distinct entries without loss or duplication' "got [$got]"
fi
if [ "$(log_lines)" -eq 10 ]; then
  ok 'ten concurrent calls write ten log lines'
else
  bad 'ten concurrent calls write ten log lines' "lines=$(log_lines)"
fi
torn=0
n=1
while [ "$n" -le 10 ]; do
  [ "$(field_count "$(log_line "$n")")" = 3 ] || torn=$((torn + 1))
  n=$((n + 1))
done
if [ "$torn" -eq 0 ]; then
  ok 'concurrent log lines do not interleave'
else
  bad 'concurrent log lines do not interleave' "$torn torn line(s)"
fi

# --- concurrent calls under a non-mutex mkdir(1): the claim must be a real ---
# --- mkdir(2), immune to the stub --------------------------------------------
# Ubuntu's uutils mkdir(1) lets concurrent callers of one path all succeed,
# which double-answered entries on the ubuntu CI (spec #312, runs 48210981884
# answer-4/answer-8, 48771921717 answer-5, 48777598262 answer-3; the full
# investigation is docs/fake-orca-concurrency-2026-12-13.md). A stub in front
# of PATH reproduces that behavior deterministically: it hands every argument
# to the real mkdir (so directories are really created and `mkdir -p` keeps
# working) and then always exits 0, so an existing claim directory cannot be
# detected. The fixture claimed entries with mkdir(1) and failed this case;
# it now claims through node's fs.mkdirSync, which the stub cannot reach.

new_case
STUBBIN=$CASE/bin
mkdir -p "$STUBBIN"
cat > "$STUBBIN/mkdir" <<'EOF'
#!/usr/bin/env bash
# Non-mutex mkdir(1) stub (ticket #314): really creates the directory by
# handing every argument to the real mkdir, then always exits 0 no matter
# what -- the observed ubuntu uutils behavior under which concurrent callers
# of one path all succeed.
/bin/mkdir "$@" >/dev/null 2>&1
exit 0
EOF
chmod +x "$STUBBIN/mkdir"
QL=$FIX/repo/list
mkdir -p "$QL/entries"
i=1
: > "$CASE/expected"
while [ "$i" -le 10 ]; do
  mkdir -p "$QL/entries/$i"
  printf 'answer-%s\n' "$i" > "$QL/entries/$i/stdout"
  printf 'answer-%s\n' "$i" >> "$CASE/expected"
  i=$((i + 1))
done
i=1
while [ "$i" -le 10 ]; do
  (
    env FAKE_ORCA_FIXTURE_DIR="$FIX" FAKE_ORCA_RUN_DIR="$RUN" PATH="$STUBBIN:$PATH" \
      bash "$FAKE" repo list --json > "$CASE/out-$i" 2> "$CASE/err-$i"
    printf '%s\n' "$?" > "$CASE/rc-$i"
  ) &
  i=$((i + 1))
done
wait
dirty=0
i=1
while [ "$i" -le 10 ]; do
  [ "$(cat "$CASE/rc-$i" 2>/dev/null)" = 0 ] || dirty=$((dirty + 1))
  [ -s "$CASE/err-$i" ] && dirty=$((dirty + 1))
  i=$((i + 1))
done
if [ "$dirty" -eq 0 ]; then
  ok 'stubbed-mkdir concurrent calls all exit 0 with empty stderr'
else
  bad 'stubbed-mkdir concurrent calls all exit 0 with empty stderr' "$dirty unclean call(s)"
fi
expected=$(sort "$CASE/expected" | tr '\n' ' ')
got=$(cat "$CASE"/out-* 2>/dev/null | sort | tr '\n' ' ')
if [ "$got" = "$expected" ]; then
  ok 'stubbed-mkdir concurrent calls consume ten distinct entries without loss or duplication'
else
  bad 'stubbed-mkdir concurrent calls consume ten distinct entries without loss or duplication' "got [$got]"
fi
if [ "$(log_lines)" -eq 10 ]; then
  ok 'ten stubbed-mkdir concurrent calls write ten log lines'
else
  bad 'ten stubbed-mkdir concurrent calls write ten log lines' "lines=$(log_lines)"
fi
torn=0
n=1
while [ "$n" -le 10 ]; do
  [ "$(field_count "$(log_line "$n")")" = 3 ] || torn=$((torn + 1))
  n=$((n + 1))
done
if [ "$torn" -eq 0 ]; then
  ok 'stubbed-mkdir concurrent log lines do not interleave'
else
  bad 'stubbed-mkdir concurrent log lines do not interleave' "$torn torn line(s)"
fi

# --- the guard refuses everything, logs, and exits nonzero -------------------

new_case
guard repo list --json
expect_rc 99 'the guard refuses a call with exit 99'
expect_err_has 'guard' 'the guard names itself on stderr'
if [ "$(wc -l < "$CASE/guard.log" | tr -d ' ')" = 1 ] && [ "$(sed -n 1p "$CASE/guard.log")" = "repo${US}list${US}--json" ]; then
  ok 'the guard logs the refused call in the one-line format'
else
  bad 'the guard logs the refused call in the one-line format' "log=[$(cat "$CASE/guard.log" 2>/dev/null)]"
fi
guard worktree rm --worktree 'path:/tmp/x y' --force
expect_rc 99 'the guard refuses a second call'
if [ "$(wc -l < "$CASE/guard.log" | tr -d ' ')" = 2 ]; then
  ok 'the guard appends one log line per refused call'
else
  bad 'the guard appends one log line per refused call' "lines=$(wc -l < "$CASE/guard.log")"
fi
env -u FAKE_ORCA_GUARD_LOG bash "$GUARD" status --json > "$OUT" 2> "$ERR"
RC=$?
expect_rc 99 'the guard refuses even without a guard log configured'
expect_err_has 'refused call was NOT recorded' \
  'the guard says a refused call was not recorded when no log is configured'

# --- receipt references into scripts/testing/orca-fixtures -------------------

new_case
receipt_case() { # address receipt-file
  mkdir -p "$FIX/$1/default"
  printf '%s\n' "$RECEIPTS/$2" > "$FIX/$1/default/ref"
}
receipt_case orchestration/check check-message-dispatch-id.json
fake orchestration check --run r1 --json --peek
expect_rc 0 'a check receipt reference is answered'
if cmp -s "$OUT" "$RECEIPTS/check-message-dispatch-id.json"; then
  ok 'the check answer is the referenced receipt file itself'
else
  bad 'the check answer is the referenced receipt file itself' 'output differs'
fi
receipt_case orchestration/worker-show worker-show-settled.json
fake orchestration worker-show --dispatch d1 --json
if cmp -s "$OUT" "$RECEIPTS/worker-show-settled.json"; then
  ok 'the worker-show answer is the referenced receipt file itself'
else
  bad 'the worker-show answer is the referenced receipt file itself' 'output differs'
fi
receipt_case orchestration/worker-list worker-list-last-page.json
fake orchestration worker-list --json
if cmp -s "$OUT" "$RECEIPTS/worker-list-last-page.json"; then
  ok 'the worker-list answer is the referenced receipt file itself'
else
  bad 'the worker-list answer is the referenced receipt file itself' 'output differs'
fi

# --- required protocol variables and usage -----------------------------------

new_case
env -u FAKE_ORCA_FIXTURE_DIR FAKE_ORCA_RUN_DIR="$RUN" \
  bash "$FAKE" status --json > "$OUT" 2> "$ERR"
RC=$?
expect_rc 64 'a call without FAKE_ORCA_FIXTURE_DIR exits 64'
expect_err_has 'FAKE_ORCA_FIXTURE_DIR' 'the missing scenario root is named on stderr'
env -u FAKE_ORCA_RUN_DIR FAKE_ORCA_FIXTURE_DIR="$FIX" \
  bash "$FAKE" status --json > "$OUT" 2> "$ERR"
RC=$?
expect_rc 64 'a call without FAKE_ORCA_RUN_DIR exits 64'
expect_err_has 'FAKE_ORCA_RUN_DIR' 'the missing run directory is named on stderr'
fake
expect_rc 64 'a call with no command exits 64'

# --- the fake carries no per-suite branch ------------------------------------

if grep -Eqi 'test-board|test-keeper|close-self|design-session|stage-dispatch|launch-wave|test-fake-orca' "$FAKE"; then
  bad 'the fake names no suite: behaviour comes only from argv, protocol variables and scenario data' \
    "$(grep -Ein 'test-board|test-keeper|close-self|design-session|stage-dispatch|launch-wave|test-fake-orca' "$FAKE" | head -n 3)"
else
  ok 'the fake names no suite: behaviour comes only from argv, protocol variables and scenario data'
fi

report
[ "$FAILED" -eq 0 ]

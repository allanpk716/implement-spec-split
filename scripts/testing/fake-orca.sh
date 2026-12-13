#!/usr/bin/env bash
# The shared fake Orca, following the fake-gh.sh precedent: one file under
# scripts/testing/ that every workflow suite copies into its own bin/ and names
# through ISS_ORCA (the one Orca replacement variable, read by lib-orca.sh).
# One file, no per-suite branches: the answer depends only on the call's argv,
# the protocol variables below and the scenario data under
# FAKE_ORCA_FIXTURE_DIR.
#
# Protocol variables (exactly three):
#   FAKE_ORCA_FIXTURE_DIR  the scenario root, addressed by "family/subcommand"
#                          (`status` is the one single-word address). Required.
#   FAKE_ORCA_RUN_DIR      the run directory: the call log and the per-call
#                          queue state live here. Required. A new run directory
#                          between cases resets both together.
#   FAKE_ORCA_GUARD_LOG    read by guard-orca.sh only; the fake ignores it.
#
# An address is the first one or two argv words: `repo/list`, `terminal/create`,
# `orchestration/worker-show`, or the bare `status`. The supported set is the
# one the workflow suites use today:
#
#   status
#   agent launch
#   repo list
#   worktree list | create | rm
#   terminal list | create | wait | close | switch | read | show
#   orchestration run-create | check | worker-start | worker-stop | worker-show
#                 | worker-release | worker-list
#
# Anything else fails loudly with exit 70 and the address on stderr. A supported
# address with no scenario directory fails with exit 71.
#
# Scenario layout:
#   $FAKE_ORCA_FIXTURE_DIR/<address>/
#     keys                        optional; declared selector keys, one per line
#     entries/<n>/                the ordered response table; <n> = 1, 2, 3 ...
#       expect-<key>              optional; the value this entry answers for that
#                                 selector key, named without its leading `--`
#                                 (`--dispatch` -> expect-dispatch); the entry
#                                 belongs to that key's table. An entry with no
#                                 expect-* file belongs to the unkeyed table.
#       stdout                    optional; the inline response body
#       ref                       optional; path to a response file, which wins
#                                 over stdout. A relative path resolves under
#                                 FAKE_ORCA_FIXTURE_DIR. Receipt answers point
#                                 here at scripts/testing/orca-fixtures/, so the
#                                 original receipt file is the only copy.
#       stderr                    optional; text written to stderr
#       exit                      optional; the answer's exit code (default 0);
#                                 with stderr this is how a failure is declared
#       before                    optional; a hook script run before answering
#       after                     optional; a hook script run after answering
#     default/                    optional entry (same files) used after a table
#                                 is exhausted; it is never consumed. Without it
#                                 an exhausted table fails loudly.
#
# Selector keys: a declared key is picked from the call's argv in declaration
# order (`--key value`); the first declared key present selects the call's
# table. A boolean flag can be a key too: declare it, and the word that always
# follows it is the value (`--full --json`: the flag borrows the --json word
# that always follows it).
# Entries of that key's table are consumed in numeric order, one per
# call. An unkeyed call consumes only entries with no expect-* file. Queue
# state is per run directory. The claim walk is serialized on a per-table
# mkdir lock (one consumer walks and writes its claim at a time, then
# releases; hooks and answers stay outside the lock), so concurrent calls
# consume distinct entries without loss or duplication; a claim itself is an
# atomic `mkdir`. A lock that never releases (a consumer killed while
# walking) fails the call loudly with 64 after a bounded wait, rather than
# hanging or double-answering.
#
# Loud failures (fixed codes, stderr names the address):
#   64  a required protocol variable is missing, no command was given, or the
#       run directory, calls.log or queue state cannot be written
#   66  the table is exhausted and no default/ is declared (stderr names the
#       address, the key=value and how many calls were answered)
#   67  a before/after hook exited nonzero (stderr names the hook and its code)
#   68  a ref points at a file that does not exist
#   70  unsupported command family/subcommand
#   71  supported address without scenario data
#
# Hooks are run as `bash <hook> <the call's full argv>` with
# FAKE_ORCA_FIXTURE_DIR and FAKE_ORCA_RUN_DIR in the environment. Write a hook
# path as an absolute path: a relative `before` / `after` path resolves against
# the calling process's cwd, unlike `ref` (which resolves under the scenario
# root). The fake itself runs no suite-specific side effect. An answer comes only
# from the entry (its stdout, or ref when present): a hook owns its side effect
# alone, so it must not write answer content to stdout or stderr, which would
# leak into or corrupt this call's output.
#
# The call log: every call appends exactly one line to
# $FAKE_ORCA_RUN_DIR/calls.log, written with a single append. The line is the
# full argv, each argument separated by the unit separator (0x1f, the
# repository's existing convention), so argument boundaries are restorable.
# Inside an argument a backslash becomes `\\`, a newline `\n`, a carriage
# return `\r` and the unit separator itself `\x1f`; the line therefore always
# stays one line even for an argument that carries a newline. The single append
# and the no-interleaving property are only tested on short lines: a line longer
# than the stdio buffer may take more than one write, so its atomicity under
# concurrent calls is neither verified nor promised.
set -u

US=$'\x1f'
EXIT_USAGE=64
EXIT_EXHAUSTED=66
EXIT_HOOK=67
EXIT_REF=68
EXIT_UNSUPPORTED=70
EXIT_NO_SCENARIO=71

SUPPORTED='status agent/launch repo/list worktree/list worktree/create worktree/rm terminal/list terminal/create terminal/wait terminal/close terminal/switch terminal/read terminal/show orchestration/run-create orchestration/check orchestration/worker-start orchestration/worker-stop orchestration/worker-show orchestration/worker-release orchestration/worker-list'

die() { # code message
  printf 'fake-orca: %s\n' "$2" >&2
  exit "$1"
}

# Escaping rule: copied in guard-orca.sh and find-next's fake-max-workers/fake-claim — change all copies together.
escape_arg() { # argument: one log field
  local value=$1 literal_us=$'\x1f'
  value=${value//\\/\\\\}
  value=${value//$'\n'/\\n}
  value=${value//$'\r'/\\r}
  value=${value//"$literal_us"/\\x1f}
  printf '%s' "$value"
}

checksum_id() { # text: a short filesystem-safe id
  printf '%s' "$1" | cksum | cut -d' ' -f1
}

entry_matches() { # entry key value: 0 when this entry's table answers the call
  local entry=$1 key=$2 value=$3 file
  if [ -n "$key" ]; then
    file=$entry/expect-${key#--}
    [ -f "$file" ] || return 1
    [ "$(cat "$file")" = "$value" ] || return 1
    return 0
  fi
  for file in "$entry"/expect-*; do
    [ -e "$file" ] && return 1
  done
  return 0
}

run_dir=${FAKE_ORCA_RUN_DIR:-}
[ -n "$run_dir" ] || die "$EXIT_USAGE" 'FAKE_ORCA_RUN_DIR is required (the run directory holds the call log and the queue state)'
mkdir -p "$run_dir" || die "$EXIT_USAGE" "cannot create the run directory: $run_dir"

# One line per call, one append. Logged before dispatch, so even an unsupported
# call is on the record of what the program under test asked for.
# Escaping rule: copied in guard-orca.sh and find-next's fake-max-workers/fake-claim — change all copies together.
line=
separator=
for argument in "$@"; do
  line=${line}${separator}$(escape_arg "$argument")
  separator=$US
done
printf '%s\n' "$line" >> "$run_dir/calls.log" || die "$EXIT_USAGE" "cannot append to $run_dir/calls.log"

fixture_dir=${FAKE_ORCA_FIXTURE_DIR:-}
[ -n "$fixture_dir" ] || die "$EXIT_USAGE" 'FAKE_ORCA_FIXTURE_DIR is required (the scenario root)'
[ $# -ge 1 ] || die "$EXIT_USAGE" 'no command was given'

if [ "$1" = status ]; then
  address=status
  skip=1
else
  [ $# -ge 2 ] || die "$EXIT_UNSUPPORTED" "unsupported command: $1 (the shared fake knows: $SUPPORTED)"
  address=$1/$2
  skip=2
fi
case " $SUPPORTED " in
  *" $address "*) ;;
  *) die "$EXIT_UNSUPPORTED" "unsupported command: $address (the shared fake knows: $SUPPORTED)" ;;
esac

addr_dir=$fixture_dir/$address
[ -d "$addr_dir" ] || die "$EXIT_NO_SCENARIO" "no scenario for $address under $fixture_dir"

# The call's table: the first declared selector key present in argv, and its
# value. No declared key present means the unkeyed table.
args=("$@")
sel_key=
sel_value=
if [ -f "$addr_dir/keys" ]; then
  while IFS= read -r declared || [ -n "$declared" ]; do
    [ -n "$declared" ] || continue
    i=$skip
    while [ "$i" -lt "${#args[@]}" ]; do
      if [ "${args[$i]}" = "$declared" ]; then
        sel_key=$declared
        j=$((i + 1))
        [ "$j" -lt "${#args[@]}" ] && sel_value=${args[$j]}
        break 2
      fi
      i=$((i + 1))
    done
  done < "$addr_dir/keys"
fi

table_dir=$run_dir/queues/$(checksum_id "$address")/$(checksum_id "${sel_key}${US}${sel_value}")
mkdir -p "$table_dir" || die "$EXIT_USAGE" "cannot create the queue state: $table_dir"
if [ -n "$sel_key" ]; then
  label="$address $sel_key $sel_value"
else
  label="$address"
fi
[ -f "$table_dir/label" ] || printf '%s\n' "$label" > "$table_dir/label" 2>/dev/null || true

# The claim walk is serialized: one consumer at a time takes the mkdir lock,
# walks the table, writes its claim and releases. The per-entry mkdir claim is
# atomic on its own, but the walk around it (which entry is free, which call
# gets it) was observed on the ubuntu CI to interleave badly enough that two
# concurrent calls answered the same entry while another went unanswered --
# with every call exiting cleanly (runs 49029424119 answer-7, 49049680745
# answer-9). Under the lock the walk sees the table exactly as the previous
# consumer left it, so the numeric order holds no matter how the processes
# are scheduled. The lock is held only for the walk; hooks and answers stay
# outside it.
claim_lock=$table_dir/claim-lock
tries=0
until mkdir "$claim_lock" 2>/dev/null; do
  tries=$((tries + 1))
  [ "$tries" -lt 200 ] || die "$EXIT_USAGE" "the queue lock never released: $claim_lock"
  sleep 0.05
done
release_claim_lock() {
  rmdir "$claim_lock" 2>/dev/null || true
}

entry=
n=1
while [ -d "$addr_dir/entries/$n" ]; do
  candidate=$addr_dir/entries/$n
  if entry_matches "$candidate" "$sel_key" "$sel_value" &&
    mkdir "$table_dir/$n" 2>/dev/null; then
    entry=$candidate
    break
  fi
  n=$((n + 1))
done
release_claim_lock

if [ -z "$entry" ]; then
  if [ -d "$addr_dir/default" ]; then
    entry=$addr_dir/default
  else
    answered=$(ls -1 "$table_dir" 2>/dev/null | grep -c '^[0-9][0-9]*$')
    if [ -n "$sel_key" ]; then
      die "$EXIT_EXHAUSTED" "$address (key $sel_key=$sel_value): no response left after $answered answered call(s); declare default/ or add entries"
    fi
    die "$EXIT_EXHAUSTED" "$address: no response left after $answered answered call(s); declare default/ or add entries"
  fi
fi

if [ -f "$entry/before" ]; then
  hook=$(cat "$entry/before")
  FAKE_ORCA_FIXTURE_DIR="$fixture_dir" FAKE_ORCA_RUN_DIR="$run_dir" bash "$hook" "${args[@]}"
  hook_rc=$?
  if [ "$hook_rc" -ne 0 ]; then
    die "$EXIT_HOOK" "$address: before hook $hook failed (exit $hook_rc)"
  fi
fi

if [ -f "$entry/ref" ]; then
  ref=$(cat "$entry/ref")
  case "$ref" in
    /*) ;;
    *) ref=$fixture_dir/$ref ;;
  esac
  [ -f "$ref" ] || die "$EXIT_REF" "$address: response file not found: $ref"
  cat "$ref"
elif [ -f "$entry/stdout" ]; then
  cat "$entry/stdout"
fi

if [ -f "$entry/stderr" ]; then
  cat "$entry/stderr" >&2
fi

if [ -f "$entry/after" ]; then
  hook=$(cat "$entry/after")
  FAKE_ORCA_FIXTURE_DIR="$fixture_dir" FAKE_ORCA_RUN_DIR="$run_dir" bash "$hook" "${args[@]}"
  hook_rc=$?
  if [ "$hook_rc" -ne 0 ]; then
    die "$EXIT_HOOK" "$address: after hook $hook failed (exit $hook_rc)"
  fi
fi

answer_code=0
[ -f "$entry/exit" ] && answer_code=$(cat "$entry/exit")
exit "$answer_code"

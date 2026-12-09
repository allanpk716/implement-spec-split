#!/usr/bin/env bash
# The shared guard `orca`: every workflow suite copies this file to `orca` on
# the tests' PATH, so a program under test that starts Orca by bare name fails
# here instead of quietly reaching the real one. It refuses every call, appends
# the call to FAKE_ORCA_GUARD_LOG (one line per call, same unit-separator format
# as fake-orca.sh's call log) and exits 99. A suite asserts the log stays empty;
# the guard never answers anything.
set -u

US=$'\x1f'

# Escaping rule: copied in fake-orca.sh and test-launch-wave.sh's fake-max-workers/fake-claim — change all copies together.
escape_arg() { # argument: one log field
  local value=$1 literal_us=$'\x1f'
  value=${value//\\/\\\\}
  value=${value//$'\n'/\\n}
  value=${value//$'\r'/\\r}
  value=${value//"$literal_us"/\\x1f}
  printf '%s' "$value"
}

line=
separator=
for argument in "$@"; do
  line=${line}${separator}$(escape_arg "$argument")
  separator=$US
done
guard_log=${FAKE_ORCA_GUARD_LOG:-}
# A refused call that could not be recorded is said out loud: the suites read
# this log to prove the guard never ran, and a missing log would otherwise leave
# that proof silently empty. The exit code below is unchanged.
if [ -z "$guard_log" ]; then
  printf 'guard-orca: refused call was NOT recorded (FAKE_ORCA_GUARD_LOG is not set)\n' >&2
elif ! printf '%s\n' "$line" >> "$guard_log" 2>/dev/null; then
  printf 'guard-orca: refused call was NOT recorded (cannot append to %s)\n' "$guard_log" >&2
fi
printf 'guard-orca: refusing to run Orca on PATH (Orca is reached through ISS_ORCA and the shared fake); called as: %s\n' "$*" >&2
exit 99

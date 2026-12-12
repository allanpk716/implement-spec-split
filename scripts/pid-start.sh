#!/usr/bin/env bash
# Print a stable process start identifier without failing on MSYS ps.

set -u

# The one platform judgment (Git Bash on Windows?) lives in the shared library
# (ADR 0005); this file sources its sibling copy instead of testing uname here.
PID_START_LIB_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib-platform.sh
. "$PID_START_LIB_DIR/lib-platform.sh"

pid="${1:-}"
[[ "$pid" =~ ^[0-9]+$ ]] || exit 0

output=$(ps -o lstart= -p "$pid" 2>/dev/null || true)
output=${output#"${output%%[![:space:]]*}"}
output=${output%"${output##*[![:space:]]}"}
if [ -n "$output" ]; then
  printf '%s\n' "$output"
  exit 0
fi

printed=0
stat_file="${ISS_PROC_ROOT:-/proc}/$pid/stat"
if [ -r "$stat_file" ]; then
  stat=$(cat "$stat_file" 2>/dev/null || true)
  rest=${stat##*) }
  read -r -a fields <<< "$rest"
  start=${fields[19]:-}
  if [[ "$start" =~ ^[0-9]+$ ]]; then
    printf 'proc:%s\n' "$start"
    printed=1
  fi
fi

# Git Bash (MSYS) ps has no -o lstart, and /proc is keyed by the MSYS pid while a
# native caller (node) passes the native Windows pid. ps's default output carries
# the native pid in the WINPID column (4) and the start time in STIME column (7);
# match our pid in either the MSYS pid (1) or WINPID column and use that row's
# start time as the identifier. The same helper records and re-checks this row, so
# the two sides stay consistent.
if [ "$printed" -eq 0 ]; then
  if platform_is_windows; then
    stime=$(ps 2>/dev/null | awk -v p="$pid" 'NF >= 7 && $1 ~ /^[0-9]+$/ && ($1 == p || $4 == p) { print $7; exit }')
    if [ -n "$stime" ]; then
      printf 'ps:%s:%s\n' "$pid" "$stime"
    fi
  fi
fi

exit 0

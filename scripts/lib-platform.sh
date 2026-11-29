#!/usr/bin/env bash
# Shared platform library: the one place that knows this repository may run on
# Windows through Git Bash (ADR 0005). Scripts under scripts/ and the top-level
# install.sh source it instead of testing `uname` themselves.
#
# Three things, each kept here so the answer is the same everywhere:
#   1. platform_is_windows: whether this shell is Git Bash on Windows. The
#      rule is the one install.sh and doctor.sh already used -- `uname -s`
#      starts with MINGW or MSYS -- and it lives here now, not in the callers.
#   2. platform_native_path: the form of a path handed to a program that is
#      not MSYS-aware (orca.exe, an installed native node, codex). On Windows
#      that is `cygpath -m` (C:/...); everywhere else the path is returned
#      unchanged. A caller passes every path a native program will read through
#      this, never a hand-built translation.
#   3. platform_ppid: pid -> ppid, for walking the process tree. Git Bash's ps
#      takes no -o, so the PPID is read from its default output's second
#      column; other platforms ask `ps -A -o pid=,ppid=`.
#
# The node side (hooks/) cannot source bash. It implements the same two answers
# by the same rule -- Windows when it runs under Git Bash, a path converted the
# same way, the process tree read the same way -- so both halves agree (#108).
# Keep the rule in one place per language and note the other here when it
# changes.
#
# Sourced, never run: no shebang behavior and no exit.

PLATFORM_LIB_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# platform_is_windows: true (0) on Git Bash for Windows, false (1) elsewhere.
platform_is_windows() {
  case "$(uname -s 2>/dev/null)" in
    MINGW*|MSYS*) return 0 ;;
    *) return 1 ;;
  esac
}

# platform_name: windows | macos | other, from the same rule as
# platform_is_windows. A display caller (doctor.sh) names the platform once.
platform_name() {
  if platform_is_windows; then
    printf 'windows'
    return 0
  fi
  case "$(uname -s 2>/dev/null)" in
    Darwin) printf 'macos' ;;
    *) printf 'other' ;;
  esac
}

# platform_native_path <path>: prints the path as a non-MSYS program reads it.
# On Windows, `cygpath -m` (C:/...); elsewhere, unchanged. Falls back to the
# path as given when cygpath is missing or fails, so a caller never loses it.
platform_native_path() { # <path>
  [ $# -gt 0 ] || return 0
  if platform_is_windows && command -v cygpath >/dev/null 2>&1; then
    cygpath -m "$1" 2>/dev/null || printf '%s' "$1"
  else
    printf '%s' "$1"
  fi
}

# platform_ppid <pid>: prints that process's parent pid, or nothing (exit 1)
# when the pid is not a positive integer or ps does not report it. Git Bash's
# ps has no -o/--format: its default output lists PID then PPID, so the second
# column is the parent. Other platforms name the two columns explicitly.
platform_ppid() { # <pid>
  local pid=${1:-} parent=
  [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
  if platform_is_windows; then
    parent=$(ps 2>/dev/null | awk -v pid="$pid" '$1 == pid { print $2; exit }')
  else
    parent=$(ps -A -o pid=,ppid= 2>/dev/null | awk -v pid="$pid" '$1 == pid { print $2; exit }')
  fi
  [ -n "$parent" ] || return 1
  printf '%s' "$parent"
}

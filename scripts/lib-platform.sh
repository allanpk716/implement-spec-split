#!/usr/bin/env bash
# Shared platform library: the one place that knows this repository may run on
# Windows through Git Bash (ADR 0005). Scripts under scripts/ and the top-level
# install.sh source it instead of testing `uname` themselves.
#
# The answers, each kept here so the same question gets the same answer
# everywhere:
#   1. platform_is_windows: whether this shell is Git Bash on Windows. The
#      rule is the one install.sh and doctor.sh already used -- `uname -s`
#      starts with MINGW or MSYS -- and it lives here now, not in the callers.
#   2. platform_name: windows | macos | other, for a caller that names the
#      platform once (doctor.sh).
#   3. platform_native_path: the form of a path handed to a program that is
#      not MSYS-aware (orca.exe, an installed native node, codex). On Windows
#      that is `cygpath -m` (C:/...); everywhere else the path is returned
#      unchanged. A caller passes every path a native program will read through
#      this, never a hand-built translation.
#   4. platform_msys_path: the other direction -- a Windows program's path (the
#      Target PowerShell reports for a junction) as this Git Bash shell spells
#      it (`cygpath -u`); unchanged when cygpath cannot translate it.
#   5. platform_ps_table: the process table with PID then PPID in its first two
#      columns, the one form both process-tree walkers read.
#   6. platform_ppid: pid -> ppid, the single step platform_ps_table makes
#      possible.
#
# The node side (hooks/) cannot source bash. It implements the same three
# answers by the same rule -- Windows when it runs under Git Bash, a path
# converted the same way, the process tree read the same way -- so both halves
# agree (#108).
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

# platform_msys_path <path>: prints the path as this Git Bash shell spells it
# (`cygpath -u`), so a Windows program's path -- a junction's Target -- compares
# with a path the shell built. Returns the path unchanged when cygpath is missing
# or cannot translate it, so a caller never loses it.
platform_msys_path() { # <path>
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -u "$1" 2>/dev/null || printf '%s' "$1"
  else
    printf '%s' "$1"
  fi
}

# platform_ps_table: prints the process table with the PID in the first column
# and its PPID in the second, and exits nonzero when ps cannot be read. Git Bash's
# ps has no -o/--format: its default output already lists PID then PPID. Other
# platforms ask `ps -A -o pid=,ppid=`. Both process-tree walkers (platform_ppid
# and opus-review.sh's tree_pids) read this one table, so the rule lives here.
platform_ps_table() {
  if platform_is_windows; then
    ps 2>/dev/null
  else
    ps -A -o pid=,ppid= 2>/dev/null
  fi
}

# platform_ppid <pid>: prints that process's parent pid, or nothing (exit 1)
# when the pid is not a positive integer, the table cannot be read, or ps does
# not report it.
platform_ppid() { # <pid>
  local pid=${1:-} parent= table
  [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
  table=$(platform_ps_table) || return 1
  parent=$(printf '%s\n' "$table" | awk -v pid="$pid" '$1 == pid { print $2; exit }')
  [ -n "$parent" ] || return 1
  printf '%s' "$parent"
}

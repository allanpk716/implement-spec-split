#!/usr/bin/env bash
# Cross-platform fault injection shared by the shell suites (票 #253 审查 4:
# one copy under scripts/testing/, following the fake-gh.sh / guard-orca.sh
# precedent, instead of a verbatim block per suite). Sourced, never run; it
# defines six functions and runs nothing else.
#
# Make a file unreadable (deny_file_read), a directory resist creating files
# (deny_dir_write), or a directory impossible to enter (deny_dir_enter, the
# fault close-self's bad_path_arg case needs: norm_path must still read the
# path as a directory while cd into it fails). POSIX enforces chmod's bits;
# MSYS/Git-Bash on Windows enforces neither read bits nor directory write
# bits, so there the fault is injected with an icacls deny ACE (Everyone =
# *S-1-1-0, so no localized group name is needed). Both paths probe the
# result: a deny_* helper returns 0 only when the fault is real (a read, a
# create or a cd actually fails). On probe failure the attempt is undone and
# 1 is returned, so the caller can skip the assertions (#212: the fixture
# cannot be constructed on this platform, while the other platforms still
# inject the real fault) instead of asserting against a fixture that applies
# no fault at all. Each deny_* has its grant_* undo; the grant probe re-checks
# and falls back to `icacls /reset` when removing the ACE did not restore
# access. Sourced by scripts/test-run-phase.sh, scripts/test-stage-dispatch.sh
# and scripts/test-stage-route.sh (ticket #270 introduced the three copies),
# by scripts/test-close-self.sh (the dir-enter pair arrived suite-private
# with 票 #293 and moved here at 审查 2 拍板 3A) and by scripts/test-install.sh
# (审查 3 判断 3).

deny_dir_write() { # DIR
  if command -v icacls >/dev/null 2>&1 && command -v cygpath >/dev/null 2>&1; then
    MSYS2_ARG_CONV_EXCL='*' icacls "$(cygpath -w "$1")" /deny '*S-1-1-0:(W)' >/dev/null 2>&1 || return 1
    if ( : > "$1/.deny-probe.$$" ) 2>/dev/null; then
      rm -f "$1/.deny-probe.$$" 2>/dev/null
      grant_dir_write "$1"
      return 1
    fi
    return 0
  fi
  chmod 555 "$1" 2>/dev/null || return 1
  if ( : > "$1/.deny-probe.$$" ) 2>/dev/null; then
    rm -f "$1/.deny-probe.$$" 2>/dev/null
    chmod 755 "$1" 2>/dev/null
    return 1
  fi
  return 0
}

grant_dir_write() { # DIR — undo deny_dir_write
  if command -v icacls >/dev/null 2>&1 && command -v cygpath >/dev/null 2>&1; then
    MSYS2_ARG_CONV_EXCL='*' icacls "$(cygpath -w "$1")" /remove:d '*S-1-1-0' >/dev/null 2>&1
    if ( : > "$1/.grant-probe.$$" ) 2>/dev/null; then
      rm -f "$1/.grant-probe.$$" 2>/dev/null
    else
      MSYS2_ARG_CONV_EXCL='*' icacls "$(cygpath -w "$1")" /reset >/dev/null 2>&1
      ( : > "$1/.grant-probe.$$" ) 2>/dev/null && rm -f "$1/.grant-probe.$$" 2>/dev/null
    fi
  fi
  chmod 755 "$1" 2>/dev/null
}

deny_file_read() { # FILE
  if command -v icacls >/dev/null 2>&1 && command -v cygpath >/dev/null 2>&1; then
    MSYS2_ARG_CONV_EXCL='*' icacls "$(cygpath -w "$1")" /deny '*S-1-1-0:(R)' >/dev/null 2>&1 || return 1
    if cat "$1" >/dev/null 2>&1; then
      grant_file_read "$1"
      return 1
    fi
    return 0
  fi
  chmod 000 "$1" 2>/dev/null || return 1
  if cat "$1" >/dev/null 2>&1; then
    chmod 644 "$1" 2>/dev/null
    return 1
  fi
  return 0
}

grant_file_read() { # FILE — undo deny_file_read
  if command -v icacls >/dev/null 2>&1 && command -v cygpath >/dev/null 2>&1; then
    MSYS2_ARG_CONV_EXCL='*' icacls "$(cygpath -w "$1")" /remove:d '*S-1-1-0' >/dev/null 2>&1
    if ! cat "$1" >/dev/null 2>&1; then
      MSYS2_ARG_CONV_EXCL='*' icacls "$(cygpath -w "$1")" /reset >/dev/null 2>&1
      cat "$1" >/dev/null 2>&1
    fi
  fi
  chmod 644 "$1" 2>/dev/null
}

# deny_dir_enter <dir> / grant_dir_enter <dir>: make a directory impossible to
# cd into, the fault the bad_path_arg case needs (close-self's norm_path fails
# there). The same contract as the pairs above: POSIX gets chmod 000, Windows
# an icacls deny ACE (Everyone, spelled *S-1-1-0 so no localized group name is
# needed), and the probe is exactly the behaviour norm_path must show -- the
# path still reads as a directory while cd into it fails. On probe failure the
# attempt is undone and 1 is returned, so the caller SKIPs the assertions
# instead of asserting against a fixture that applies no fault (票 #293).
deny_dir_enter() { # DIR
  if command -v icacls >/dev/null 2>&1 && command -v cygpath >/dev/null 2>&1; then
    MSYS2_ARG_CONV_EXCL='*' icacls "$(cygpath -w "$1")" /deny '*S-1-1-0:(RX)' >/dev/null 2>&1 || return 1
    if [ -d "$1" ] && ! ( cd "$1" 2>/dev/null ); then
      return 0
    fi
    grant_dir_enter "$1"
    return 1
  fi
  chmod 000 "$1" 2>/dev/null || return 1
  if [ -d "$1" ] && ! ( cd "$1" 2>/dev/null ); then
    return 0
  fi
  chmod u+rwx "$1" 2>/dev/null
  return 1
}

grant_dir_enter() { # DIR — undo deny_dir_enter
  if command -v icacls >/dev/null 2>&1 && command -v cygpath >/dev/null 2>&1; then
    MSYS2_ARG_CONV_EXCL='*' icacls "$(cygpath -w "$1")" /remove:d '*S-1-1-0' >/dev/null 2>&1
    if ! ( cd "$1" 2>/dev/null ); then
      MSYS2_ARG_CONV_EXCL='*' icacls "$(cygpath -w "$1")" /reset >/dev/null 2>&1
    fi
  fi
  chmod u+rwx "$1" 2>/dev/null
}

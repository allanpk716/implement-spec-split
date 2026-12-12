#!/usr/bin/env bash
# The failure-signature normalizer shared by scripts/test-all.sh (which writes
# each suite's `failure_signature` into results.jsonl) and
# scripts/platform-ci-evidence.sh (which re-normalizes the frozen baseline
# signatures with the same rules before diffing; 票 #253 拍板 A). One definition,
# so a rule change can never make the two sides disagree about what a signature
# is.
#
# normalize_failure_line takes the repository root as its first argument (the
# path replaced by `<REPO>`). TMPDIR is read from the environment; an unset
# TMPDIR just skips that substitution. Sourcing this file defines two
# functions -- `sig_sed_literal` (make text safe inside a sed |...| pattern,
# the escaping normalize_failure_line builds its substitutions with) and
# `normalize_failure_line` (the normalizer described below) -- and runs
# nothing else, so it never touches the caller's variables.
sig_sed_literal() { # <text> -- make text safe inside a sed |...| pattern
  printf '%s' "$1" | sed -e 's/[\\&|]/\\&/g'
}

# One failure line, normalized: ANSI/OSC and control characters out, CRLF
# unified, the repository and the known temp/runner roots replaced by stable
# placeholders, timestamps replaced by `<TS>`, whitespace runs collapsed and
# the ends trimmed. The same platform therefore keeps one identity for one
# assertion across runs (规格 #252 失败断言标识).
normalize_failure_line() { # <root> <line>
  local root=$1 line=$2 tmp_root='' esc bel
  local -a subs=()
  # Literal ESC and BEL, not command substitutions: sourcing this file must not
  # run a tool (the other lib-*.sh say the same).
  esc=$'\033'
  bel=$'\007'
  [ -n "${TMPDIR:-}" ] && tmp_root=${TMPDIR%/}
  subs+=(-e "s|$(sig_sed_literal "$root")|<REPO>|g")
  # `$TMPDIR`'s root absorbs the one random directory `mktemp -d` puts under it,
  # so a run's random salt never leaks into the signature (票 #264 审查 Spec
  # (c)2). The repo-root patterns below run after it and cannot match a path it
  # already replaced.
  [ -n "$tmp_root" ] && subs+=(-e "s|$(sig_sed_literal "$tmp_root")(/[^/ ]+)?|<TMP>|g")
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
    # `ls -l` prints a recent mtime as a C-locale `Dec  8 20:58`: a one-digit day
    # is right-aligned, so one or two spaces follow the month (`Dec  8` vs
    # `Nov 12`). The whitespace collapse below runs last, so this rule must
    # itself allow a run of spaces to hit both forms. 票 #253 拍板 A.
    -e 's/(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[[:space:]]+[0-9]{1,2}[[:space:]]+[0-9][0-9]:[0-9][0-9]/<TS>/g'
    # A directory named for its creation time (`install-20261209-045239`,
    # `implement-spec-split-20261209-0941-feature`; word chars + -YYYYMMDD-HHMM
    # or -HHMMSS) keeps the prefix and normalizes the numeric part, so
    # `<prefix>-<TS>`. The product's Run directory uses the 4-digit HHMM form
    # (design-session.sh / run-phase.sh / lib-state.js); the 6-digit HHMMSS form
    # is install.sh's backup directory. Only the 8-digit date followed by a 4- to
    # 6-digit tail is touched (the regex bound is `{4,6}`), never a version
    # (`1.2.3`) or a plain count. 票 #253 拍板 A；票 #267 校正注释与正则一致。
    -e 's/([[:alnum:]_]+-)[0-9]{8}-[0-9]{4,6}/\1<TS>/g'
    -e 's/[0-9][0-9]:[0-9][0-9]:[0-9][0-9](\.[0-9]+)?/<TS>/g'
    -e 's/[[:space:]]+/ /g'
    -e 's/^ //'
    -e 's/ $//'
  )
  printf '%s' "$line" |
    sed -E -e "s/${esc}\][^${bel}]*${bel}//g" \
      -e "s/${esc}\[[0-9;?]*[A-Za-z]//g" |
    tr -d '\000-\010\013-\037\177' |
    sed -E "${subs[@]}"
}

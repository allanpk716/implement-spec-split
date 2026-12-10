#!/usr/bin/env bash
# Shared platform library: the one place that knows this repository may run on
# Windows through Git Bash (ADR 0005), and the one place the git-layout
# questions live -- whether a directory is a linked worktree, which main
# checkout it belongs to, and whether install.sh may write from it (items 14-18
# below). Those questions are platform-independent but must answer the same way
# for install.sh's guard and doctor.sh's hint, so they share this file too.
# Scripts under scripts/ and the top-level install.sh source it instead of
# testing `uname` or re-deriving the layout themselves.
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
#   6. platform_python_command: the test command with a leading `python3`
#      spelled the way this shell has it (`python` on Git Bash for Windows
#      runners), so one test list runs on every platform (票 #112).
#   7. platform_ppid: pid -> ppid, the single step platform_ps_table makes
#      possible.
#   8. platform_win_path: the backslash form a native Windows tool (cmd,
#      PowerShell) reads, `cygpath -w`; unchanged elsewhere.
#   9. platform_link_dir: make a directory link -- a junction on Windows,
#      `ln -s` elsewhere -- so the installer and its tests agree on what a
#      junction is.
#  10. platform_link_target: where a directory link points, read with readlink
#      or PowerShell's Target, in this shell's spelling.
#  11. platform_is_dir_link: whether a path is a directory link (a junction on
#      Windows, which `[ -L ]` does not see).
#  12. platform_unlink_dir: remove a directory link without touching its
#      target (cmd's rmdir on Windows, never `rm -r`).
#  13. platform_powershell_quote: text as a PowerShell single-quoted string
#      body, a single quote doubled.
#  14. platform_is_linked_worktree: whether a directory is a linked worktree --
#      its physical git dir and physical git common dir differ. An independent
#      clone has one .git for both, and a detached HEAD changes neither, so
#      branch and HEAD are never consulted (票 #200).
#  15. platform_main_checkout: the main checkout <dir> belongs to. A linked
#      worktree's physical git common dir is `<main>/.git`, so its parent is the
#      checkout (checked to look like one: its install.sh is there). A directory
#      that is not a linked worktree is itself a checkout -- an independent
#      clone, a plain checkout, or a gitlink layout whose `.git` points at
#      another clone's `.git` -- so its physical toplevel is the answer, never
#      the repository `.git` happens to point at; that toplevel must look like a
#      checkout too (its install.sh is there), so a copy living as a plain
#      subdirectory of another git repository answers nothing rather than the
#      enclosing repository's root. Nothing for a linked worktree whose main
#      cannot be told -- a bare repository, --separate-git-dir, a common dir
#      without the `.git` suffix -- or a git failure (票 #200、#201、规格 #197
#      拍板 A、复审收尾).
#  16. platform_keeper_rerun_cmd: the keeper rerun command, built on item 15 --
#      `bash "<main>/install.sh" --keeper[ --uninstall]` when the main checkout
#      can be told, the literal `./install.sh --keeper[ --uninstall]` otherwise.
#      A caller passes item 15's answer (or the empty string when it cannot be
#      told) so the git question is asked once. install.sh's refusal and --check
#      hints and doctor.sh's keeper hints all print this one spelling (规格
#      #197). The `plain` action spells the ordinary install command the same
#      way (`bash "<main>/install.sh"` / `./install.sh`), item 17. An optional
#      third argument (item 18's reason) prefixed with `git -C "<main>" switch
#      main && ` for `non-main-branch` / `detached-head`, whose main checkout is
#      this checkout itself, still off main / detached (规格 #199 审查 round 1).
#  17. platform_install_rerun_cmd: the ordinary install command (no --keeper),
#      built on item 16's `plain` action, the way out install.sh prints when it
#      refuses a checkout it may not write from (规格 #199 票 #205). It passes
#      item 16's optional reason through (规格 #199 审查 round 1 取舍 1A).
#  18. platform_install_guard_reason: whether install.sh may treat a directory
#      as the main checkout it writes from. The three conditions settle in one
#      place and name the hit -- `linked-worktree` (item 14, unchanged),
#      `detached-head`, `non-main-branch` -- so the ordinary-install guard and
#      the --keeper guard ask the same question and disagree on nothing
#      (规格 #199 票 #205). Only `symbolic-ref`'s exit 1 is a detached HEAD; any
#      other git failure names no branch and falls back to "may write", like
#      item 14's git-cannot-answer fallback (规格 #199 审查 round 1 正确性 2).
#
# The node side (hooks/) cannot source bash. It implements the same two
# answers by the same rule -- Windows when it runs under Git Bash, the process
# tree read the same way -- so both halves agree (#108).
# Keep the rule in one place per language and note the other here when it
# changes.
# The JS side builds a Windows directory link as a junction too; see
# `fs.symlinkSync(..., 'junction')` in scripts/test-lib-state.js.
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

# platform_physicalize <base> <path>: <path> made physical (`.`/`..` and
# symlinks resolved), the form two paths compare equal only when they name the
# same place. A relative <path> (git prints `.git` for a plain checkout) is
# resolved against <base>; a Windows drive-letter path (`C:/…`, `C:\…`) is
# already absolute and left unjoined. Prints the physical path, or returns 1
# when it cannot be resolved. Both linked-worktree detection and main-checkout
# derivation settle their paths here, so the two never spell one path two ways
# (规格 #197).
platform_physicalize() { # <base> <path>
  local base=${1:-} path=${2:-}
  [ -n "$path" ] || return 1
  case "$path" in
    /*|[A-Za-z]:[\\/]*) ;;
    *) path=$base/$path ;;
  esac
  ( cd "$base" 2>/dev/null && cd "$path" 2>/dev/null && pwd -P )
}

# platform_is_linked_worktree <dir>: true (0) when <dir> is a linked worktree.
# The judgment is the git one: `--git-dir` and `--git-common-dir`, both made
# physical with `pwd -P`, are unequal. An independent clone has one .git for
# both, and a detached HEAD changes neither, so neither branch nor HEAD is
# consulted (票 #200). A directory git cannot answer for is not a linked
# worktree (1): install.sh has already proven it is a git checkout before it
# asks, so the answer only ever falls back to "not linked".
platform_is_linked_worktree() { # <dir>
  local dir=${1:-} git_dir git_common
  [ -n "$dir" ] || return 1
  git_dir=$(git -C "$dir" rev-parse --git-dir 2>/dev/null) || return 1
  git_common=$(git -C "$dir" rev-parse --git-common-dir 2>/dev/null) || return 1
  # rev-parse may print a path relative to <dir> (a plain checkout says `.git`),
  # so both are resolved from there, the way `git -C` reads them.
  git_dir=$(platform_physicalize "$dir" "$git_dir") || return 1
  git_common=$(platform_physicalize "$dir" "$git_common") || return 1
  [ "$git_dir" != "$git_common" ]
}

# platform_main_checkout <dir>: print the main checkout <dir> belongs to. A
# linked worktree's physical git common dir is <main>/.git, so its parent is the
# checkout; the parent must look like one (its install.sh is there) or nothing
# is printed. A directory that is not a linked worktree is itself a checkout --
# an independent clone, a plain checkout, or a gitlink layout whose .git points
# at another clone's .git -- so its physical toplevel is the answer, never the
# repository that .git happens to point at; that toplevel must look like a
# checkout too (its install.sh is there), so a copy living as a plain
# subdirectory of another git repository answers nothing rather than the
# enclosing repository's root. A linked worktree whose main cannot be told (a
# bare repository, --separate-git-dir's common dir, which does not end in `.git`
# at all, or a git failure) answers nothing (exit 1); so does a directory git
# cannot answer for. The caller then falls back to a literal "run it in the main
# checkout" instruction rather than a path that does not exist (票 #200、#201、
# 规格 #197 拍板 A、复审收尾).
platform_main_checkout() { # <dir>
  local dir=${1:-} common main top
  [ -n "$dir" ] || return 1
  if ! platform_is_linked_worktree "$dir"; then
    top=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || return 1
    top=$(platform_physicalize "$dir" "$top") || return 1
    [ -f "$top/install.sh" ] || return 1
    printf '%s' "$top"
    return 0
  fi
  common=$(git -C "$dir" rev-parse --git-common-dir 2>/dev/null) || return 1
  [ -n "$common" ] || return 1
  common=$(platform_physicalize "$dir" "$common") || return 1
  case "$common" in
    */.git) ;;
    *) return 1 ;;
  esac
  main=${common%/.git}
  [ -f "$main/install.sh" ] || return 1
  printf '%s' "$main"
}

# platform_keeper_rerun_cmd <main> <install|uninstall|plain> [reason]: the command
# that installs or removes the keeper, or the ordinary install (`plain`), built on
# platform_main_checkout's answer <main>, passed in by the caller so the git
# question is asked once (规格 #197 拍板修复 Standards 4). When <main> is
# non-empty the command is `bash "<main>/install.sh"[ --keeper[ --uninstall]]`
# -- the `bash` so it runs even when install.sh is not executable, the quotes so
# a path with a space still runs -- and the literal `./install.sh[ --keeper[
# --uninstall]]` otherwise (the main checkout cannot be told), to run in the main
# checkout. install.sh's linked-worktree refusal and its --check hints and
# doctor.sh's keeper hints all print this one spelling (规格 #197 审查三轮
# Standards 2、拍板修复 Standards 4、复审收尾 Standards 2); the `plain` action,
# added for the three-condition guard's way out, keeps the ordinary install
# command spelled in the same place (规格 #199 票 #205).
# The optional <reason> is platform_install_guard_reason's hit: for
# `non-main-branch` and `detached-head` item 15's answer is this checkout itself,
# still off `main` / detached, so running its install.sh there would be refused
# the same way -- the command is prefixed with `git -C "<main>" switch main && `
# so following it actually works (规格 #199 审查 round 1 取舍 1A). A linked
# worktree names another checkout, already the place to run, so its reason adds
# nothing. When <main> is empty there is no directory to switch, so the literal
# command stands.
platform_keeper_rerun_cmd() { # <main> <install|uninstall|plain> [reason]
  local main=${1-} action=${2:-} reason=${3-} sub= cmd
  case "$action" in
    install) sub=' --keeper' ;;
    uninstall) sub=' --keeper --uninstall' ;;
    plain) sub= ;;
    *) return 1 ;;
  esac
  if [ -n "$main" ]; then
    cmd="bash \"$main/install.sh\"$sub"
  else
    cmd="./install.sh$sub"
  fi
  case "$reason" in
    non-main-branch|detached-head)
      if [ -n "$main" ]; then
        printf 'git -C "%s" switch main && %s' "$main" "$cmd"
      else
        printf '%s' "$cmd"
      fi
      ;;
    *)
      printf '%s' "$cmd"
      ;;
  esac
}

# platform_install_rerun_cmd <main> [reason]: the ordinary install command (no
# --keeper), built on platform_keeper_rerun_cmd's `plain` action so the way out
# install.sh prints when it refuses a checkout uses the one spelling every other
# hint uses (规格 #199 票 #205). <main> is platform_main_checkout's answer, or
# empty when it cannot be told; <reason> is passed through so a non-main /
# detached checkout's way out first switches back to main (规格 #199 审查 round 1
# 取舍 1A).
platform_install_rerun_cmd() { # <main> [reason]
  platform_keeper_rerun_cmd "${1-}" plain "${2-}"
}

# platform_install_guard_reason <dir>: prints the one reason install.sh may not
# write while running from <dir> and returns 0 -- `linked-worktree` (the
# git-dir/git-common-dir judgment of item 14, reused unchanged: branch and HEAD
# are never consulted there), `detached-head` (git names no branch) or
# `non-main-branch` (the branch is not literally `main`, this repository's
# default) -- and prints nothing, returning 1, when it may. The three conditions
# settle here so the ordinary-install guard and the --keeper guard ask the same
# question and name the same hit (规格 #199 票 #205). `git symbolic-ref -q` exits
# 1 exactly when HEAD names no branch -- a detached HEAD; any other failure (a
# lock, dubious ownership, ...) exits 128 and says nothing about the branch, so,
# matching platform_is_linked_worktree's "git cannot answer -> fall back" rule
# (install.sh has already proven this is a git checkout), it falls back to "may
# write" rather than misreport a detached HEAD; no new refusal category is added
# (规格 #199 审查 round 1 正确性 2).
platform_install_guard_reason() { # <dir>
  local dir=${1:-} branch= status=0
  [ -n "$dir" ] || return 1
  if platform_is_linked_worktree "$dir"; then
    printf 'linked-worktree'
    return 0
  fi
  branch=$(git -C "$dir" symbolic-ref --short -q HEAD 2>/dev/null)
  status=$?
  if [ "$status" -eq 1 ]; then
    printf 'detached-head'
    return 0
  fi
  # 0 names a branch; anything else is a git failure that names none -- may write.
  [ "$status" -eq 0 ] || return 1
  if [ "$branch" != main ]; then
    printf 'non-main-branch'
    return 0
  fi
  return 1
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

# platform_python_command <command>: the test command to run on this machine.
# A list entry written `python3 …` runs as `python …` where this shell has no
# `python3` but has `python` (Git Bash on GitHub's Windows runners spells it
# that way), so the one list keeps one spelling and every platform can run it
# (票 #112). Anything else is returned unchanged.
platform_python_command() { # <command>
  case "${1-}" in
    'python3 '*)
      if ! command -v python3 >/dev/null 2>&1 && command -v python >/dev/null 2>&1; then
        printf 'python %s' "${1#python3 }"
        return 0
      fi
      ;;
  esac
  printf '%s' "${1-}"
}

# platform_win_path <path>: the backslash form a native Windows tool (cmd,
# PowerShell) reads, `cygpath -w`. On Windows only; elsewhere, and when cygpath
# is missing or fails, the path as given, so a caller never loses it.
platform_win_path() { # <path>
  [ $# -gt 0 ] || return 0
  if platform_is_windows && command -v cygpath >/dev/null 2>&1; then
    cygpath -w "$1" 2>/dev/null || printf '%s' "$1"
  else
    printf '%s' "$1"
  fi
}

# platform_link_dir <target> <link>: make <link> a directory link to <target>.
# Windows: a directory junction (`cmd //c mklink //J`), the link form install.sh
# makes and reads and the only one Git Bash's `ln -s` cannot stand in for
# (it deep-copies); elsewhere: `ln -s`. Returns nonzero when the link could not
# be made, e.g. a Windows junction to a target that does not exist. A caller
# that needs a dangling link keeps its own platform SKIP. Only stdout is
# discarded: the tool's error stays on stderr for a caller that redirects it
# (`2>"$FILE"`) to report why (票 #112).
#
# The switch is spelled `//J`, not `/J`: Git Bash turns an argument that starts
# with one `/` into a Windows path (it reads `/J` as `C:/Program Files/Git/J`),
# so cmd would receive a mangled command and answer `Invalid switch - "<link>"`
# (票 #267). Doubling the first slash is the same escape `cmd //c` uses; cmd
# itself still sees `/J`. The path arguments are already native (`C:\...`), so
# they pass through unchanged.
platform_link_dir() { # <target> <link>
  local target=${1:-} link=${2:-}
  [ -n "$target" ] && [ -n "$link" ] || return 1
  if platform_is_windows; then
    command -v cmd >/dev/null 2>&1 || return 1
    cmd //c mklink //J "$(platform_win_path "$link")" "$(platform_win_path "$target")" >/dev/null
  else
    ln -s "$target" "$link"
  fi
}

# platform_powershell_quote <text>: <text> as a PowerShell single-quoted string body.
# A single quote inside is doubled, PowerShell's own escape, so a path with a
# `'` in it cannot end the string early (票 #112).
platform_powershell_quote() { # <text>
  # The replacement goes through a variable: bash <= 4.2 (macOS's 3.2 included)
  # does not strip quotes from a literal replacement string, so the older
  # `"${text//\'/\'\'}"` spelling would emit `\'\'` there. With `q` it is the
  # same body on every bash (票 #112).
  local text=${1-} q="''"
  printf '%s' "${text//\'/$q}"
}

# platform_link_target <path>: the stored target of the directory link at
# <path>, as this shell spells it, or nothing when it is not a link. A symlink
# is read with readlink; a Windows junction with PowerShell's
# `(Get-Item -LiteralPath …).Target` (Git Bash's `[ -L ]` and readlink do not
# see it), turned back into this shell's spelling with `cygpath -u`. The path
# goes in as a PowerShell single-quoted literal with its quotes doubled, so a
# `'` in it cannot end the string early (票 #112).
platform_link_target() { # <path>
  local path=${1:-} target= winpath=
  [ -n "$path" ] || return 0
  if platform_is_windows; then
    command -v powershell.exe >/dev/null 2>&1 || return 0
    winpath=$(platform_powershell_quote "$(platform_win_path "$path")")
    target=$(powershell.exe -NoProfile -Command "(Get-Item -LiteralPath '$winpath').Target" 2>/dev/null) || target=
    [ -n "$target" ] || return 0
    platform_msys_path "$target"
  else
    readlink "$path" 2>/dev/null
  fi
}

# platform_is_dir_link <path>: true (0) when <path> is a directory link — a
# symlink elsewhere, a junction on Windows (the target read above is the test,
# since Git Bash's `[ -L ]` does not see a junction).
platform_is_dir_link() { # <path>
  local path=${1:-}
  [ -n "$path" ] || return 1
  if platform_is_windows; then
    [ -n "$(platform_link_target "$path")" ]
  else
    [ -L "$path" ]
  fi
}

# platform_unlink_dir <path>: remove the directory link at <path> without
# touching what it points at. Windows uses cmd's rmdir — never `rm -r`: a
# recursive remove of a junction can delete the contents of its target, the one
# thing this must never do. Elsewhere a plain `rm` of the symlink. Only stdout
# is discarded: a Windows rmdir error stays on stderr for a caller that
# redirects it to report why (票 #112).
platform_unlink_dir() { # <path>
  local path=${1:-}
  [ -n "$path" ] || return 1
  if platform_is_windows && platform_is_dir_link "$path"; then
    command -v cmd >/dev/null 2>&1 || return 1
    cmd //c rmdir "$(platform_win_path "$path")" >/dev/null
  else
    rm -f "$path"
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

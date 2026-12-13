#!/usr/bin/env bash
# Isolated integration tests for install.sh (规格 #58): the skill-symlink segment
# (票 #63) and the local-config segment (票 #64). Every run gets a scratch HOME,
# ISS_SKILLS_DIR and ISS_CLAUDE_SETTINGS, so the real ~/.claude is never read or
# written; most cases run a copy of install.sh from a scratch git checkout, so
# they control which skills exist and where. Only outside behaviour is checked:
# stdout, the exit code, the links and where they point, settings.json and the
# backups beside it.

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
INSTALL=$ROOT/install.sh
# The skill links this fixture builds are directory links: a symlink here, a
# junction on Windows (Git Bash's `ln -s` deep-copies a directory there), which
# is also what install.sh reads back through PowerShell. The platform library is
# the one place that decides (票 #112).
# shellcheck source=lib-platform.sh
. "$ROOT/scripts/lib-platform.sh"
# The cross-platform fault injection the #293 fixtures need (deny_dir_write for
# the backup case), shared with the lock/route/dispatch suites (票 #270).
# shellcheck source=testing/deny-grant.sh
. "$ROOT/scripts/testing/deny-grant.sh"
MAINTAINING=$ROOT/MAINTAINING.md
WORK=$(mktemp -d "${TMPDIR:-/tmp}/install-test.XXXXXX")
WORK=$(cd "$WORK" && pwd -P)
CASE_INDEX=0
PASSED=0
FAILED=0
RUN_EXIT=

cleanup() {
  rc=$?
  trap - EXIT HUP INT TERM
  if [ "$rc" -eq 0 ] && [ "$FAILED" -eq 0 ]; then
    rm -r "$WORK"
  else
    printf 'Artifacts: %s\n' "$WORK" >&2
  fi
  exit "$rc"
}
trap cleanup EXIT HUP INT TERM

record() {
  local status=$1 name=$2 detail=${3:-}
  if [ "$status" = PASS ]; then
    printf 'PASS %s\n' "$name"
    PASSED=$((PASSED + 1))
  else
    printf 'FAIL %s%s\n' "$name" "${detail:+: $detail}"
    FAILED=$((FAILED + 1))
  fi
}

# skip_case <name>: one assertion-level SKIP with the reason at the line start
# (#212), the shape test-close-self.sh's skip_case uses. record() has no SKIP
# branch, so a platform that cannot build the fixture prints the line as text
# instead of counting the assertions as failures.
skip_case() { # name
  printf 'SKIP %s (this platform cannot make a directory resist writing: chmod and ACL injection both fail their probe; the fault is real on the other platforms)\n' "$1"
}

# platform_powershell_quote doubles a single quote in a path, PowerShell's own
# escape, so a path with `'` cannot end the string early (票 #112). The body has
# to come out the same under bash 3.2, which does not strip quotes from the
# replacement string -- hence the fixture with a quote in it.
quoted=$(platform_powershell_quote "C:/Users/o'brien/implement-spec-split")
if [ "$quoted" = "C:/Users/o''brien/implement-spec-split" ]; then
  record PASS 'platform_powershell_quote doubles a single quote in a path'
else
  record FAIL 'platform_powershell_quote doubles a single quote in a path' "got [$quoted]"
fi

new_case() {
  CASE_INDEX=$((CASE_INDEX + 1))
  CASE_DIR=$WORK/case-$CASE_INDEX
  CASE_HOME=$CASE_DIR/home
  CASE_SKILLS=$CASE_DIR/skills
  CASE_BIN=$CASE_DIR/bin
  CASE_CLAUDE=$CASE_DIR/claude            # settings.json lives here, backups go beside it
  CASE_SETTINGS=$CASE_CLAUDE/settings.json
  CASE_LAUNCHER_DATA=$CASE_DIR/launcher-data
  CASE_PATH="$CASE_BIN:$PATH"
  EXTRA_ENV=
  mkdir -p "$CASE_HOME" "$CASE_BIN"
  # A PATH entry with the openclaude shim install.sh would install, so the
  # machine's own openclaude (or its absence) never decides what a case sees.
  cat > "$CASE_BIN/openclaude" <<'EOF'
#!/usr/bin/env bash
# installed by implement-spec-split: openclaude -> claude-flash
exec claude-flash "$@"
EOF
  chmod +x "$CASE_BIN/openclaude"
  # On Windows the bash shim alone is not a complete install: install.sh leaves an
  # openclaude.cmd beside it for cmd.exe and PowerShell, and treats a shim without
  # its .cmd (in the install directory) as a half-install it must finish, reporting
  # created/changed. A case that says "our openclaude is already in place" has to
  # carry that half too, or the product is right to install it (票 #267). These are
  # install.sh's own openclaude_cmd_text bytes; case 36, which tests that the .cmd
  # is generated, clears it first.
  if platform_is_windows; then
    printf '@echo off\r\nrem installed by implement-spec-split: openclaude -> claude-flash\r\nset "MSYS_NO_PATHCONV=1"\r\nset "MSYS2_ARG_CONV_EXCL=*"\r\n"%s" "%%~dp0claude-flash" %%*\r\n' "$(platform_win_path "$(command -v bash)")" > "$CASE_BIN/openclaude.cmd"
  fi
}

# A PATH with only the tools install.sh needs and nothing else (no launcher of
# the machine, no openclaude): node and git are linked into the case's tools
# directory. Sets CASE_PATH.
tiny_path() {
  local t path cmd_path
  mkdir -p "$CASE_DIR/tools"
  for t in bash sed grep tr cat cmp cp mv rm mkdir rmdir chmod ln readlink mktemp dirname basename head tail wc date pwd uname sort env; do
    # `type -P` asks for the executable file only: `command -v pwd` answers the
    # shell builtin's name, and `ln -s` to a name that is not a file fails under
    # Git Bash (票 #267).
    path=$(type -P "$t" 2>/dev/null) || continue
    ln -sf "$path" "$CASE_DIR/tools/$t"
  done
  ln -sf "$(command -v node)" "$CASE_DIR/tools/node"
  # git.exe is not a self-contained PE: it imports zlib1.dll, libiconv-2.dll,
  # libintl-8.dll, libpcre2-8-0.dll and libwinpthread-1.dll from the git
  # binary's own directory (mingw64/bin), and this reduced PATH does not carry
  # that directory. A copied git.exe therefore dies in the DLL loader before
  # git runs at all -- install.sh sees every git invocation fail and answers
  # "not a git checkout" (票 #292 残余: run 49034134001's two tiny_path cases
  # failed exactly there, before and after the native-path spelling fix,
  # because the spelling was never the operative problem). A bash script named
  # git is the one form this PATH provably runs on Windows (the fake-git
  # fixtures go through one and pass there), so this fixture provides git as a
  # wrapper that execs the real binary in its own home; elsewhere the link
  # stays a link.
  if platform_is_windows; then
    printf '#!/usr/bin/env bash\nexec "%s" "$@"\n' "$(command -v git)" > "$CASE_DIR/tools/git"
    chmod +x "$CASE_DIR/tools/git"
    # The skills segment makes its directory link through cmd's mklink
    # (lib-platform.sh); cmd.exe lives in the Windows system directories,
    # which this reduced PATH does not carry -- without it the junction row
    # degrades to a WARN manual step and an installing run exits 1 (run
    # 49049680745: `no openclaude anywhere` turned from the git exit=2 into
    # exit=1 the moment the git wrapper let install.sh reach the junction).
    # The wrapper execs the real cmd resolved while this shell still has the
    # machine's PATH.
    cmd_path=$(command -v cmd 2>/dev/null) || cmd_path=
    if [ -n "$cmd_path" ]; then
      printf '#!/usr/bin/env bash\nexec "%s" "$@"\n' "$cmd_path" > "$CASE_DIR/tools/cmd"
      chmod +x "$CASE_DIR/tools/cmd"
    fi
  else
    ln -sf "$(command -v git)" "$CASE_DIR/tools/git"
  fi
  CASE_PATH="$CASE_BIN:$CASE_DIR/tools:/usr/bin:/bin:/usr/sbin:/sbin"
}

write_skill() { # dir name
  mkdir -p "$1"
  printf -- '---\nname: %s\ndescription: test fixture\n---\n\n# %s\n' "$2" "$2" > "$1/SKILL.md"
}

# A scratch checkout: install.sh copied next to a root skill and one directory
# per named sub-skill, all tracked by git. Sets REPO to its physical path.
make_repo() { # dir [sub-skill...]
  local dir=$1 skill
  shift
  mkdir -p "$dir/scripts"
  cp "$INSTALL" "$dir/install.sh"
  # install.sh sources the shared platform library; the scratch checkout keeps
  # it in the layout the script expects.
  cp "$ROOT/scripts/lib-platform.sh" "$dir/scripts/lib-platform.sh"
  # The keeper segment only checks that scripts/keeper.sh exists, but the linked
  # worktree case links a branch off this checkout, so the scratch checkout has
  # to be a real one with a commit. The same commit lets a case clone it (票 #200).
  cp "$ROOT/scripts/keeper.sh" "$dir/scripts/keeper.sh"
  write_skill "$dir" implement-spec-split
  for skill in "$@"; do
    write_skill "$dir/$skill" "$skill"
  done
  git -c init.defaultBranch=main -C "$dir" init -q
  git -C "$dir" add -A
  # Explicit identity and signing/hook switches: never depend on the machine's
  # git config -- a global commit.gpgsign without an agent, or a core.hooksPath
  # running the user's hooks, would fail the commit and redden every case after.
  git -C "$dir" -c user.name='fixture' -c user.email='fixture@example.invalid' \
    -c commit.gpgsign=false -c core.hooksPath=/dev/null \
    commit -q -m 'fixture: initial checkout'
  REPO=$(cd "$dir" && pwd -P)
}

# make_launcher_repo <dir> [sub-skill...]: make_repo plus this repository's
# launchers/ and hooks/ trees, committed on top of the fixture's first commit.
# The launcher segment renders real files, so the launcher cases need them, and
# since 规格 #199 票 #205 they must run from a scratch main checkout (the real
# checkout is off main while a ticket is built) without giving up a real
# template. Sets REPO like make_repo.
make_launcher_repo() { # dir [sub-skill...]
  local dir=$1
  make_repo "$@"
  cp -R "$ROOT/launchers" "$dir/launchers"
  cp -R "$ROOT/hooks" "$dir/hooks"
  git -C "$dir" add -A
  git -C "$dir" -c user.name='fixture' -c user.email='fixture@example.invalid' \
    -c commit.gpgsign=false -c core.hooksPath=/dev/null \
    commit -q -m 'fixture: launchers and hooks'
}

# make_gitlink_checkout <main> <dir>: a full checkout of <main> whose `.git` is
# a symlink to <main>/.git. It is not a linked worktree (git-dir and
# git-common-dir name the same physical directory) yet platform_main_checkout
# names <main>, so the main checkout and REPO_ROOT differ -- the layout where
# the old code wrote the other checkout's keeper (规格 #197 审查三轮 Standards 1).
# The clone supplies a complete work tree; its own .git is moved aside so the
# symlink can take its place. Sets REPO to <dir>'s physical path.
make_gitlink_checkout() { # main dir
  local main=$1 dir=$2
  git -c core.hooksPath=/dev/null clone -q "$main" "$dir"
  mv "$dir/.git" "$dir/.git.own"
  ln -s "$main/.git" "$dir/.git"
  REPO=$(cd "$dir" && pwd -P)
}

# A fake uname on PATH answering -s with the given string, as Git Bash would.
fake_uname() { # string
  cat > "$CASE_BIN/uname" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = "-s" ]; then printf '%s\n' "$1"; exit 0; fi
/bin/uname "\$@"
EOF
  chmod +x "$CASE_BIN/uname"
}

# fake_git_symbolic_ref_error: a git on PATH that fails `symbolic-ref` with exit
# 128 (a lock, dubious ownership, ...) and delegates every other call to the real
# git. A git failure names no branch, so it must not be reported as a detached
# HEAD (规格 #199 审查 round 1 正确性 2). Create it after make_repo -- the fixture
# setup needs the real git, install.sh reads this one.
fake_git_symbolic_ref_error() {
  local real_git
  real_git=$(command -v git)
  cat > "$CASE_BIN/git" <<EOF
#!/usr/bin/env bash
for a in "\$@"; do
  if [ "\$a" = symbolic-ref ]; then
    printf 'fatal: cannot lock ref: simulated git failure\n' >&2
    exit 128
  fi
done
exec '$real_git' "\$@"
EOF
  chmod +x "$CASE_BIN/git"
}

# fake_junction_tools: the fake cmd.exe and powershell.exe the Windows cases
# put on PATH. Nothing on disk becomes a junction (a scratch test cannot make a
# real one); the two fakes keep them in $FAKE_STATE_DIR/junctions, one
# `link<TAB>target` line each. cmd's `mklink /J` adds that line and `rmdir`
# removes it; powershell answers `(Get-Item '<path>').Target` from the file and
# fails for anything else, as Get-Item does for a path that is not there. Every
# call is recorded: cmd in cmd.log, powershell in powershell.log. The case sets
# EXTRA_ENV so install.sh sees $FAKE_STATE_DIR.
fake_junction_tools() {
  cat > "$CASE_BIN/cmd" <<'EOF'
#!/usr/bin/env bash
# fake cmd.exe: //c (or /c) mklink /J <link> <target> | rmdir <link>
printf '%s\n' "$*" >> "$FAKE_STATE_DIR/cmd.log"
if [ "${FAKE_CMD_FAIL:-}" = 1 ]; then
  printf 'The system cannot find the path specified.\n' >&2
  exit 1
fi
case "${1:-}" in //c|/c) shift ;; esac
case "${1:-}" in
  mklink)
    shift
    case "${1:-}" in //J|/J) shift ;; esac
    mkdir -p "${1:-}" 2>/dev/null || true
    printf '%s\t%s\n' "${1:-}" "${2:-}" >> "$FAKE_STATE_DIR/junctions"
    ;;
  rmdir)
    link=${2:-}
    rmdir "$link" 2>/dev/null || true
    if [ -f "$FAKE_STATE_DIR/junctions" ]; then
      JUNCTION_LINK=$link awk -F'\t' '$1 != ENVIRON["JUNCTION_LINK"]' "$FAKE_STATE_DIR/junctions" > "$FAKE_STATE_DIR/junctions.next"
      mv "$FAKE_STATE_DIR/junctions.next" "$FAKE_STATE_DIR/junctions"
    fi
    ;;
esac
exit 0
EOF
  chmod +x "$CASE_BIN/cmd"
  cat > "$CASE_BIN/powershell.exe" <<'EOF'
#!/usr/bin/env bash
# fake powershell.exe: -NoProfile -Command "(Get-Item '<path>').Target"
printf '%s\n' "$*" >> "$FAKE_STATE_DIR/powershell.log"
path=
for arg in "$@"; do
  case "$arg" in
    *"(Get-Item"*)
      path=${arg#*\'}
      path=${path%%\'*}
      ;;
  esac
done
if [ -f "$FAKE_STATE_DIR/junctions" ]; then
  target=$(JUNCTION_LINK=$path awk -F'\t' '$1 == ENVIRON["JUNCTION_LINK"] { print $2; exit }' "$FAKE_STATE_DIR/junctions")
  if [ -n "$target" ]; then printf '%s\n' "$target"; exit 0; fi
fi
exit 1
EOF
  chmod +x "$CASE_BIN/powershell.exe"
}

# fake_launchctl: the fake launchctl the macOS keeper cases put on PATH. It
# records every call in launchctl.log, keeps the labels it was bootstrapped with
# in `loaded` (bootout drops one) and answers `print <domain>/<label>` from that
# file, the way launchctl tells a loaded job from an unloaded one. Nothing on
# the real machine is touched.
fake_launchctl() {
  cat > "$CASE_BIN/launchctl" <<'EOF'
#!/usr/bin/env bash
# fake launchctl: bootstrap <domain> <plist> | bootout <domain>/<label> | print <domain>/<label>
printf '%s\n' "$*" >> "$FAKE_STATE_DIR/launchctl.log"
touch "$FAKE_STATE_DIR/loaded"
case "${1:-}" in
  bootstrap)
    label=$(basename "${3:-}" .plist)
    printf '%s\n' "$label" >> "$FAKE_STATE_DIR/loaded"
    ;;
  bootout)
    label=${2:-}; label=${label##*/}
    grep -Fxv -- "$label" "$FAKE_STATE_DIR/loaded" > "$FAKE_STATE_DIR/loaded.next" 2>/dev/null || true
    mv "$FAKE_STATE_DIR/loaded.next" "$FAKE_STATE_DIR/loaded"
    ;;
  print)
    label=${2:-}; label=${label##*/}
    grep -Fxq -- "$label" "$FAKE_STATE_DIR/loaded" && exit 0
    printf 'Could not find service "%s" in domain\n' "$label" >&2
    exit 1
    ;;
esac
exit 0
EOF
  chmod +x "$CASE_BIN/launchctl"
}

# fake_schtasks: the fake schtasks the Windows keeper cases put on PATH. /Create
# stores the /TR value under <state>/tasks/<name>, /Delete removes it and
# /Query answers from it (exit 1 when there is no such task, as schtasks does),
# every call recorded in schtasks.log.
fake_schtasks() {
  cat > "$CASE_BIN/schtasks" <<'EOF'
#!/usr/bin/env bash
# fake schtasks: /Create /SC MINUTE /MO 10 /TN <name> /TR <command> /F | /Delete /TN <name> /F | /Query /TN <name> /XML
printf '%s\n' "$*" >> "$FAKE_STATE_DIR/schtasks.log"
action= name= tr=
while [ $# -gt 0 ]; do
  case "$1" in
    /Create|//Create) action=create ;;
    /Delete|//Delete) action=delete ;;
    /Query|//Query) action=query ;;
    /TN|//TN) name=${2:-}; shift ;;
    /TR|//TR) tr=${2:-}; shift ;;
  esac
  shift
done
[ -n "$name" ] || { printf 'fake schtasks: no /TN given\n' >&2; exit 1; }
mkdir -p "$FAKE_STATE_DIR/tasks"
file=$FAKE_STATE_DIR/tasks/$name
case "$action" in
  create)
    printf '%s\n' "$tr" > "$file"
    printf 'SUCCESS: The scheduled task "%s" has successfully been created.\n' "$name"
    ;;
  delete)
    if [ -f "$file" ]; then
      rm -f "$file"
      printf 'SUCCESS: The scheduled task "%s" was successfully deleted.\n' "$name"
    else
      printf 'ERROR: The system cannot find the file specified.\n' >&2
      exit 1
    fi
    ;;
  query)
    if [ -f "$file" ]; then cat "$file"; else
      printf 'ERROR: The system cannot find the file specified.\n' >&2
      exit 1
    fi
    ;;
  *)
    printf 'fake schtasks: unexpected arguments: %s\n' "$*" >&2
    exit 1
    ;;
esac
exit 0
EOF
  chmod +x "$CASE_BIN/schtasks"
}

# junctions: the `link<TAB>target` lines the fake cmd and powershell share.
junctions() {
  [ -f "$CASE_DIR/junctions" ] && cat "$CASE_DIR/junctions"
  return 0
}

# set_junction <link> <target> / drop_junction <link>: seed and clear the fake
# junctions the way cmd's mklink / rmdir would. The fake cmd stores the paths
# cmd was given, so these compare in the same native spelling (票 #267).
set_junction() {
  mkdir -p "$1"
  local link target
  link=$(platform_win_path "$1")
  target=$(platform_win_path "$2")
  { junctions | JUNCTION_LINK=$link awk -F'\t' '$1 != ENVIRON["JUNCTION_LINK"]'; printf '%s\t%s\n' "$link" "$target"; } > "$CASE_DIR/junctions.next"
  mv "$CASE_DIR/junctions.next" "$CASE_DIR/junctions"
}

drop_junction() {
  local link
  link=$(platform_win_path "$1")
  { junctions | JUNCTION_LINK=$link awk -F'\t' '$1 != ENVIRON["JUNCTION_LINK"]'; } > "$CASE_DIR/junctions.next"
  mv "$CASE_DIR/junctions.next" "$CASE_DIR/junctions"
}

# expect_junction <link> <target> <name>: the fake junctions hold exactly that
# link pointing at that target.
expect_junction() {
  local link target
  link=$(platform_win_path "$1")
  target=$(platform_win_path "$2")
  if junctions | JUNCTION_LINK=$link JUNCTION_TARGET=$target awk -F'\t' '$1 == ENVIRON["JUNCTION_LINK"] && $2 == ENVIRON["JUNCTION_TARGET"] { f = 1 } END { exit !f }'; then
    record PASS "$3"
  else
    record FAIL "$3" "$(junctions | tr '\n' '|' | head -c 400)"
  fi
}

# expect_no_junction <link> <name>: no fake junction is left at that link.
expect_no_junction() {
  local link
  link=$(platform_win_path "$1")
  if junctions | JUNCTION_LINK=$link awk -F'\t' '$1 == ENVIRON["JUNCTION_LINK"] { f = 1 } END { exit f ? 1 : 0 }'; then
    record PASS "$2"
  else
    record FAIL "$2" "$(junctions | tr '\n' '|' | head -c 400)"
  fi
}

# cmd_calls / expect_call_count <n> <text> <name>: how often the fake cmd.exe
# was called, and how often with a given argument text.
cmd_calls() {
  if [ -f "$CASE_DIR/cmd.log" ]; then wc -l < "$CASE_DIR/cmd.log" | tr -d ' '; else printf '0'; fi
}

expect_call_count() {
  local n
  n=$(grep -Fc -- "$2" "$CASE_DIR/cmd.log" 2>/dev/null) || n=0
  if [ "$n" -eq "$1" ]; then
    record PASS "$3"
  else
    record FAIL "$3" "expected $1 calls with [$2], got $n: $(tr '\n' '|' < "$CASE_DIR/cmd.log" 2>/dev/null | head -c 400)"
  fi
}

# expect_file_has <file> <text> <name>: the file exists and holds the text.
expect_file_has() {
  if grep -Fq -- "$2" "$1" 2>/dev/null; then
    record PASS "$3"
  else
    record FAIL "$3" "missing [$2] in $1: $(head -c 400 "$1" 2>&1 | tr '\n' '|')"
  fi
}

# scheduler_calls <tool>: how often the fake launchctl / schtasks was called.
scheduler_calls() { # launchctl|schtasks
  local log=$CASE_DIR/$1.log
  if [ -f "$log" ]; then wc -l < "$log" | tr -d ' '; else printf '0'; fi
}

# scheduler_count <tool> <text>: how often <text> appears in the calls.
scheduler_count() {
  local n
  n=$(grep -Fc -- "$2" "$CASE_DIR/$1.log" 2>/dev/null) || n=0
  printf '%s' "$n"
}

# expect_scheduler_call <tool> <n> <text> <name>: <text> appears in the calls
# exactly <n> times.
expect_scheduler_call() { # tool n text name
  local n
  n=$(grep -Fc -- "$3" "$CASE_DIR/$1.log" 2>/dev/null) || n=0
  if [ "$n" -eq "$2" ]; then
    record PASS "$4"
  else
    record FAIL "$4" "expected $2 calls with [$3], got $n: $(tr '\n' '|' < "$CASE_DIR/$1.log" 2>/dev/null | head -c 400)"
  fi
}

# expect_refused_run <prefix> <verb> <scheduler> <artifact> <noun>: a refused
# --keeper run writes nothing -- stdout is empty, no schedule file appears at
# <artifact> -- and calls <scheduler> not at all. <prefix> names the case, <verb>
# the action (install, install --json, uninstall ...) and <noun> the schedule
# file (plist / task).
expect_refused_run() { # prefix verb scheduler artifact noun
  local prefix=$1 verb=$2 scheduler=$3 artifact=$4 noun=$5 label
  label="$prefix: a refused $verb prints nothing on stdout"
  if [ -s "$CASE_DIR/install.out" ]; then
    record FAIL "$label" "$(head -c 200 "$CASE_DIR/install.out")"
  else
    record PASS "$label"
  fi
  label="$prefix: a refused $verb writes no $noun"
  if [ -e "$artifact" ]; then
    record FAIL "$label"
  else
    record PASS "$label"
  fi
  label="$prefix: a refused $verb calls $scheduler not at all"
  if [ "$(scheduler_calls "$scheduler")" -eq 0 ]; then
    record PASS "$label"
  else
    record FAIL "$label" "$(tr '\n' '|' < "$CASE_DIR/$scheduler.log" | head -c 300)"
  fi
}

# run_install <checkout> [args...]: runs <checkout>/install.sh with the scratch
# HOME, ISS_SKILLS_DIR and ISS_CLAUDE_SETTINGS, CLAUDE_CONFIG_DIR unset so that
# nothing can fall back to a real one; stdout in install.out, stderr in
# install.err, the status in RUN_EXIT. EXTRA_ENV, when a case sets it, adds
# space-separated VAR=value assignments (values without spaces): a fixture
# expectation list or a fault.
run_install() {
  local repo=$1
  shift
  env -u CLAUDE_CONFIG_DIR -u ISS_CONFIG_EXPECTATIONS_FILE -u ISS_INSTALL_FAULT -u ZHIPU_API_KEY -u DEEPSEEK_API_KEY -u XDG_DATA_HOME ${EXTRA_ENV:-} \
    HOME="$CASE_HOME" ISS_SKILLS_DIR="$CASE_SKILLS" ISS_CLAUDE_SETTINGS="$CASE_SETTINGS" \
    ISS_BIN_DIR="${CASE_BIN_DIR:-$CASE_BIN}" ISS_LAUNCHER_DATA_DIR="$CASE_LAUNCHER_DATA" PATH="$CASE_PATH" \
    bash "$repo/install.sh" "$@" > "$CASE_DIR/install.out" 2> "$CASE_DIR/install.err"
  RUN_EXIT=$?
}

# The same without ISS_SKILLS_DIR and ISS_CLAUDE_SETTINGS: both default to the
# HOME the process was given (the settings file to $CLAUDE_CONFIG_DIR instead
# when EXTRA_ENV sets it), as doctor.sh locates it.
run_install_default_location() { # checkout
  env -u ISS_SKILLS_DIR -u ISS_CLAUDE_SETTINGS -u CLAUDE_CONFIG_DIR -u ISS_CONFIG_EXPECTATIONS_FILE -u ISS_INSTALL_FAULT ${EXTRA_ENV:-} \
    HOME="$CASE_HOME" PATH="$CASE_BIN:$PATH" \
    bash "$1/install.sh" > "$CASE_DIR/install.out" 2> "$CASE_DIR/install.err"
  RUN_EXIT=$?
}

# write_settings <matcher> [indent] [file]: a settings.json with the
# delegate-guard PreToolUse hook registered under <matcher>, in the shape
# hooks/README.md shows, between two unrelated settings that must survive a fix.
# Two-space indent and the case's settings.json unless told otherwise.
write_settings() {
  local file=${3:-$CASE_SETTINGS}
  mkdir -p "$(dirname -- "$file")"
  MATCHER=$1 INDENT=${2:-'  '} node - > "$file" <<'NODE'
process.stdout.write(JSON.stringify({
  model: 'fixture-model',
  hooks: {
    PreToolUse: [{
      matcher: process.env.MATCHER,
      hooks: [{type: 'command', command: 'node "/fixture/hooks/delegate-guard.js"', timeout: 5}],
    }],
  },
  permissions: {allow: ['Bash(ls:*)']},
}, null, process.env.INDENT) + '\n');
NODE
}

# write_expectations <file>: a fixture expectation list -- the real list's item
# plus a loosen item (the matcher should no longer name NotebookEdit), which the
# installer must never apply. v1's own list has no loosen item.
write_expectations() {
  cat > "$1" <<'JSON'
[
  {
    "id": "delegate-guard-matcher",
    "direction": "tighten",
    "check": {"type": "preToolUseMatcher", "hook": "delegate-guard.js", "include": ["Edit", "Write", "Bash"]},
    "fix": "append-matcher-tools"
  },
  {
    "id": "delegate-guard-no-notebookedit",
    "direction": "loosen",
    "check": {"type": "preToolUseMatcher", "hook": "delegate-guard.js", "exclude": ["NotebookEdit"]}
  }
]
JSON
}

# One line per entry of the scratch skills directory (type, name, link target),
# empty while the directory does not exist: compare before and after --check.
snapshot() {
  local entry
  [ -d "$CASE_SKILLS" ] || return 0
  for entry in "$CASE_SKILLS"/* "$CASE_SKILLS"/.[!.]*; do
    [ -e "$entry" ] || platform_is_dir_link "$entry" || continue
    if platform_is_dir_link "$entry"; then
      printf 'L %s -> %s\n' "${entry##*/}" "$(platform_link_target "$entry")"
    elif [ -d "$entry" ]; then
      printf 'D %s\n' "${entry##*/}"
    else
      printf 'F %s\n' "${entry##*/}"
    fi
  done | sort
}

# snaptree <dir>: one line per entry under a directory (relative path, type and,
# for a file, its content), empty while the directory does not exist. The linked
# worktree guard cases use it on the launcher bin dir and the launcher data dir,
# which install.sh must not touch when it refuses a --keeper run.
snaptree() { # dir
  [ -d "$1" ] || return 0
  ( cd "$1" && find . -mindepth 1 -print | LC_ALL=C sort | while IFS= read -r p; do
      if [ -L "$p" ]; then
        printf 'L %s -> %s\n' "$p" "$(readlink "$p")"
      elif [ -d "$p" ]; then
        printf 'D %s\n' "$p"
      else
        printf 'F %s\n' "$p"
        sed 's/^/  /' "$p" 2>/dev/null || true
      fi
    done )
}

# snap_writes: everything install.sh can write without --keeper, which a refused
# --keeper run must leave untouched: the skill links, settings.json, the launcher
# bin dir and the launcher data dir (snapshot alone covers only the links).
snap_writes() {
  snapshot
  if [ -f "$CASE_SETTINGS" ]; then
    printf 'settings:\n'
    sed 's/^/  /' "$CASE_SETTINGS"
  else
    printf 'settings: <none>\n'
  fi
  printf 'bin:\n'
  snaptree "$CASE_BIN"
  printf 'launcher-data:\n'
  snaptree "$CASE_LAUNCHER_DATA"
}

# probe_dir_link <target> <link> / probe_unlink_dir <link>: the platform's own
# directory-link primitive, called directly and never through install.sh's
# platform_link_dir. It is the capability probe the #212 fixtures need: if this
# works, the platform can make a link and a product-side failure is the
# product's; if it does not, the fixture legitimately SKIPs with a reason (票
# #267). The same `//J` escape as lib-platform.sh is the raw cmd spelling Git
# Bash passes through unmangled.
probe_dir_link() { # <target> <link>
  local target=$1 link=$2
  if platform_is_windows; then
    command -v cmd >/dev/null 2>&1 || return 1
    cmd //c mklink //J "$(platform_win_path "$link")" "$(platform_win_path "$target")" >/dev/null 2>&1
  else
    ln -s "$target" "$link" >/dev/null 2>&1
  fi
}

probe_unlink_dir() { # <link>
  local link=$1
  if platform_is_windows; then
    cmd //c rmdir "$(platform_win_path "$link")" >/dev/null 2>&1
  else
    rm -f "$link" 2>/dev/null
  fi
}

# make_dangling_link <target> <link>: a directory link at <link> whose target
# does not exist — the dangling-link fixtures (6, 7, 8, 12). The capability
# probe runs first, with the platform's own primitive: a Windows junction
# usually accepts a missing target directly; where mklink refuses, the target
# is made, the link created and the target removed again. Only when the probe
# cannot do it either does the fixture SKIP with the line this prints (票 #212、
# #267). A probe that works proves the platform can make the link, so the
# product's platform_link_dir failing after it is a FAIL, never a SKIP.
make_dangling_link() { # <target> <link>
  local target=$1 link=$2 probe=0
  if probe_dir_link "$target" "$link"; then
    probe=1
  elif platform_is_windows && mkdir -p "$target" 2>/dev/null &&
       probe_dir_link "$target" "$link"; then
    probe_unlink_dir "$link"
    rmdir "$target" 2>/dev/null
    probe=1
  fi
  if [ "$probe" -eq 0 ]; then
    printf 'SKIP dangling-link fixtures (this platform cannot make a directory link to a missing target)\n'
    return 1
  fi
  probe_unlink_dir "$link"
  if platform_link_dir "$target" "$link" 2>/dev/null; then
    return 0
  fi
  record FAIL 'make_dangling_link can make the directory link the platform probe just made' 'platform_link_dir failed after the platform probe succeeded'
  return 1
}

# skip_on_windows <reason>: on Windows print the SKIP line and return 0; on every
# other platform return 1 so the caller runs its fixture. For the one fixture
# that needs a symlink `pwd -P` resolves (16): a Windows junction is not one (票
# #112). KEPT under #212's three criteria (票 #267 audit): the assertion depends
# on a platform-inequivalent semantic -- `pwd -P` resolves a POSIX symlink, and a
# Windows junction is not one -- so the SKIP is assertion-level and carries its
# reason; the fixture is not treated as a product failure.
skip_on_windows() { # <reason>
  platform_is_windows || return 1
  printf 'SKIP %s\n' "$1"
  return 0
}

# skip_mode_bits <name>: on Windows print the SKIP line and return 0; elsewhere
# return 1. Windows does not carry POSIX permission bits -- chmod/stat answer
# 666 -- so an assertion that a file kept its mode is platform-inequivalent
# (票 #212 判据一，票 #267 审核): the behaviour it checks has no equivalent on
# that platform, and the product still runs. The rest of each mode case (the
# install, the rewrite, the backup) keeps running on every platform.
skip_mode_bits() { # <name>
  platform_is_windows || return 1
  printf 'SKIP %s (Windows does not carry POSIX mode bits)\n' "$1"
  return 0
}

# fixture_link <target> <link> <what>: make the directory link a scenario's
# fixture needs. The capability probe runs first, with the platform's own
# primitive (票 #267). When even the probe cannot make one, say so instead of
# dropping the scenario's assertions in silence (MAINTAINING 第 66 条 2026-12-06
# 注): on Windows SKIP with a reason (cmd missing, an impossible parent); off
# Windows record FAIL, because ln -s must work there (票 #112). A probe that
# works but a platform_link_dir that does not is a product FAIL, never a SKIP.
fixture_link() { # <target> <link> <what>
  if probe_dir_link "$1" "$2"; then
    probe_unlink_dir "$2"
    if platform_link_dir "$1" "$2" 2>/dev/null; then
      return 0
    fi
    record FAIL "$3 fixture could make its directory link" 'platform_link_dir failed after the platform probe succeeded'
    return 1
  fi
  if platform_is_windows; then
    printf 'SKIP %s fixture (this platform cannot make a directory link here)\n' "$3"
  else
    record FAIL "$3 fixture could make its directory link" 'the platform cannot make a directory link off Windows'
  fi
  return 1
}

expect_exit() {
  local expected=$1 name=$2
  if [ "$RUN_EXIT" -eq "$expected" ]; then
    record PASS "$name"
  else
    record FAIL "$name" "exit=$RUN_EXIT, expected=$expected; $(tail -n 2 "$CASE_DIR/install.err" 2>/dev/null)"
  fi
}

expect_out_has() { # text name
  if grep -Fq -- "$1" "$CASE_DIR/install.out"; then
    record PASS "$2"
  else
    record FAIL "$2" "stdout lacks: $1"
  fi
}

expect_out_none() { # text name
  if grep -Fq -- "$1" "$CASE_DIR/install.out"; then
    record FAIL "$2" "stdout has: $1"
  else
    record PASS "$2"
  fi
}

expect_out_count() { # n text name
  local n
  n=$(grep -Fc -- "$2" "$CASE_DIR/install.out" || true)
  if [ "$n" -eq "$1" ]; then
    record PASS "$3"
  else
    record FAIL "$3" "expected $1 lines with $2, got $n: $(tr '\n' '|' < "$CASE_DIR/install.out" | head -c 400)"
  fi
}

expect_err_has() { # text name
  if grep -Fq -- "$1" "$CASE_DIR/install.err"; then
    record PASS "$2"
  else
    record FAIL "$2" "stderr lacks: $1"
  fi
}

# expect_err_lines <n> <name>: stderr is exactly <n> lines -- a refused run prints
# one line and nothing else, the invariant every refusal form must keep (规格
# #199 审查 round 1 测试空缺).
expect_err_lines() { # n name
  local n
  n=$(grep -c '' "$CASE_DIR/install.err" 2>/dev/null) || n=0
  if [ "$n" -eq "$1" ]; then
    record PASS "$2"
  else
    record FAIL "$2" "expected $1 line(s) on stderr, got $n: $(tr '\n' '|' < "$CASE_DIR/install.err" | head -c 400)"
  fi
}

json_brief() {
  OUT_FILE=$CASE_DIR/install.out node -e '
    const raw = require("fs").readFileSync(process.env.OUT_FILE, "utf8");
    try {
      const out = JSON.parse(raw);
      console.log("checks=" + out.checks.map(c => c.level + ":" + c.status + ":" + c.name).join(",")
        + " summary=" + JSON.stringify(out.summary));
    } catch { console.log("unparseable stdout: " + raw.slice(0, 300)); }'
}

# expect_json <name> <js predicate over the parsed stdout `out`>; CASE_DIR,
# CASE_SKILLS, CASE_SETTINGS and REPO are passed in the environment. REPO_WIN /
# REPO_MSYS are the same path in the other two spellings a native tool or
# cygpath may hand back on Windows, so a predicate can accept any of them (票
# #267): the checkout reaches install.sh as a POSIX path, but git- or
# cygpath-derived answers may come back native or short-named.
#
# p(path) canonicalizes a path before comparing it, the way an assertion compares
# a value install.sh wrote into its output (a POSIX `/c/...` path, from bash)
# with the same path passed back in through the environment. On Windows the two
# sides can be spelled differently -- Git Bash may hand a path-valued environment
# variable back as a native `C:/...` (or `C:\...`) while the row install.sh wrote
# into the JSON stays POSIX `/c/...` -- so a raw `===` between them would be a
# false red (票 #267). It maps both spellings onto the one POSIX form; off Windows
# the path is already POSIX and p() is the identity. TEST_WINDOWS is the host
# platform (uname -s) so a predicate that reports install.sh's own `windows` flag
# can compare it with the platform the fixture ran on.
expect_json() {
  local name=$1 js=$2
  if OUT_FILE=$CASE_DIR/install.out JS="$js" CASE_DIR="$CASE_DIR" CASE_SKILLS="$CASE_SKILLS" \
    CASE_SETTINGS="$CASE_SETTINGS" REPO="${REPO:-}" \
    REPO_WIN="${REPO:+$(platform_win_path "$REPO")}" \
    REPO_MSYS="${REPO:+$(platform_msys_path "$(platform_win_path "$REPO")")}" \
    TEST_WINDOWS="$(platform_is_windows && printf 1 || printf 0)" node -e '
    const out = JSON.parse(require("fs").readFileSync(process.env.OUT_FILE, "utf8"));
    const p = s => {
      let t = String(s == null ? "" : s).replace(/\\/g, "/");
      const m = /^([A-Za-z]):\/(.*)$/.exec(t);
      if (m) t = "/" + m[1].toLowerCase() + "/" + m[2];
      return t;
    };
    // ps(s): p() for a path embedded inside a longer string, such as a keeper
    // hint (`运行 bash "C:/…/install.sh" --keeper 安装`). On Windows the hint
    // spells the checkout the native way while the test holds it as a POSIX
    // `/c/…`; replacing every backslash and every boundary drive letter maps the
    // hint onto the same POSIX form so a plain `includes` compares like with like
    // (票 #267). Off Windows it is the identity.
    const ps = s => String(s == null ? "" : s)
      .replace(/\\/g, "/")
      .replace(/(^|[^A-Za-z0-9_])([A-Za-z]):\//g, (m, pre, d) => pre + "/" + d.toLowerCase() + "/");
    process.exit(new Function("out", "p", "ps", "return (" + process.env.JS + ")")(out, p, ps) ? 0 : 1);
  ' 2>/dev/null; then
    record PASS "$name"
  else
    record FAIL "$name" "$(json_brief)"
  fi
}

expect_lines() { # n name
  local n
  n=$(wc -l < "$CASE_DIR/install.out" | tr -d ' ')
  if [ "$n" -eq "$1" ]; then
    record PASS "$2"
  else
    record FAIL "$2" "expected $1 lines, got $n"
  fi
}

# link_points_at <link> <target>: the directory link at <link> points at
# <target>. Off Windows the stored text must be exactly <target> (as before);
# on Windows a junction's target comes back as a Windows path, so the two are
# compared in native form (cygpath -m), where two spellings of one directory
# agree.
link_points_at() { # link target
  local actual
  actual=$(platform_link_target "$1") || return 1
  [ -n "$actual" ] || return 1
  if platform_is_windows; then
    [ "$(platform_native_path "$actual")" = "$(platform_native_path "$2")" ]
  else
    [ "$actual" = "$2" ]
  fi
}

# A directory link whose target is <target> (a symlink's stored text here; a
# junction's target on Windows).
expect_link() { # link target name
  if link_points_at "$1" "$2"; then
    record PASS "$3"
  else
    record FAIL "$3" "$(ls -ld "$1" 2>&1 | head -c 200) target=$(platform_link_target "$1" 2>&1)"
  fi
}

# Nothing at the path: no link, dangling or not, no directory, no file.
expect_missing() { # path name
  if [ -e "$1" ] || platform_is_dir_link "$1"; then
    record FAIL "$2" "$(ls -ld "$1" 2>&1 | head -c 200)"
  else
    record PASS "$2"
  fi
}

expect_entries() { # n name
  local n
  n=$(ls -A "$CASE_SKILLS" 2>/dev/null | wc -l | tr -d ' ')
  if [ "$n" -eq "$1" ]; then
    record PASS "$2"
  else
    record FAIL "$2" "expected $1 entries, got $n: $(ls -A "$CASE_SKILLS" 2>&1 | tr '\n' ' ')"
  fi
}

# Byte for byte the same: settings.json before and after, or a backup and the
# original.
expect_same_file() { # a b name
  if cmp -s "$1" "$2"; then
    record PASS "$3"
  else
    record FAIL "$3" "$(head -c 200 "$1" | tr '\n' '|') vs $(head -c 200 "$2" | tr '\n' '|')"
  fi
}

# mode_of <file>: the rwx bits of the file's mode in octal (600, 644, ...), read
# the way install.sh reads them.
mode_of() {
  node -e 'process.stdout.write((require("fs").statSync(process.argv[1]).mode & 0o777).toString(8))' "$1"
}

# expect_mode <file> <octal rwx bits> <name>
expect_mode() {
  local mode
  mode=$(mode_of "$1" 2>/dev/null)
  if [ "$mode" = "$2" ]; then
    record PASS "$3"
  else
    record FAIL "$3" "mode is ${mode:-?}, expected $2: $(ls -l "$1" 2>&1 | head -c 200)"
  fi
}

# expect_settings_at <file> <name> <js body of a function (orig, now, deepEqual)>:
# the copy the case saved as settings.before (orig) and the settings file (now),
# both parsed, go through the body, which must return; deepEqual compares
# regardless of key order.
expect_settings_at() {
  local file=$1 name=$2 js=$3
  if ORIG="$CASE_DIR/settings.before" NOW="$file" JS="$js" node -e '
    const fs = require("fs");
    const deepEqual = (a, b) => {
      if (a === b) return true;
      if (Array.isArray(a) && Array.isArray(b)) return a.length === b.length && a.every((x, i) => deepEqual(x, b[i]));
      if (a && b && typeof a === "object" && typeof b === "object") {
        const keys = Object.keys(a);
        return keys.length === Object.keys(b).length && keys.every(k => Object.prototype.hasOwnProperty.call(b, k) && deepEqual(a[k], b[k]));
      }
      return false;
    };
    const orig = JSON.parse(fs.readFileSync(process.env.ORIG, "utf8"));
    const now = JSON.parse(fs.readFileSync(process.env.NOW, "utf8"));
    process.exit((0, eval("(function (orig, now, deepEqual) {" + process.env.JS + "})"))(orig, now, deepEqual) ? 0 : 1);
  ' 2>"$CASE_DIR/expect.err"; then
    record PASS "$name"
  else
    record FAIL "$name" "$(head -c 300 "$CASE_DIR/expect.err") $(head -c 300 "$file" | tr '\n' '|')"
  fi
}

expect_settings() { # name <js body of a function (orig, now, deepEqual)>
  expect_settings_at "$CASE_SETTINGS" "$1" "$2"
}

# expect_indent <n|tab> <name>: every line of settings.json starts with a whole
# number of <n> spaces (never a tab), or with tabs only.
expect_indent() {
  if FILE="$CASE_SETTINGS" UNIT="$1" node -e '
    const lines = require("fs").readFileSync(process.env.FILE, "utf8").split("\n").filter(Boolean);
    const n = Number(process.env.UNIT);
    const ok = process.env.UNIT === "tab"
      ? lines.every(l => /^(\t*)\S/.test(l))
      : lines.every(l => { const m = l.match(/^( *)/)[0].length; return m % n === 0 && !/^ *\t/.test(l); });
    process.exit(ok && lines.some(l => /^\s/.test(l)) ? 0 : 1);
  ' 2>/dev/null; then
    record PASS "$2"
  else
    record FAIL "$2" "$(head -c 200 "$CASE_SETTINGS" | cat -t | tr '\n' '|')"
  fi
}

# expect_backups <n> <name>: how many backup directories sit beside settings.json.
expect_backups() {
  local n
  n=$(ls -d "$CASE_CLAUDE"/backups/install-* 2>/dev/null | wc -l | tr -d ' ')
  if [ "$n" -eq "$1" ]; then
    record PASS "$2"
  else
    record FAIL "$2" "expected $1 backup directories, got $n"
  fi
}

expect_no_backups() {
  if [ -e "$CASE_CLAUDE/backups" ]; then
    record FAIL "$1" "$(ls -A "$CASE_CLAUDE/backups" | tr '\n' ' ')"
  else
    record PASS "$1"
  fi
}

# expect_backup_is <original> <name>: the one backup is a file named like
# settings.json, byte for byte the original, in a directory named
# install-<YYYYMMDD-HHMMSS>.
expect_backup_is() {
  local dir file
  dir=$(ls -d "$CASE_CLAUDE"/backups/install-* 2>/dev/null | head -n 1)
  file=$dir/settings.json
  if [ -z "$dir" ] || [ ! -f "$file" ]; then
    record FAIL "$2" "no backup file under $CASE_CLAUDE/backups"
    return
  fi
  case "${dir##*/}" in
    install-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]) ;;
    *) record FAIL "$2" "odd backup directory name: ${dir##*/}"; return ;;
  esac
  expect_same_file "$file" "$1" "$2"
}

# 1. Fresh install from a scratch main checkout (规格 #199 票 #205): every
# directory git tracks with a SKILL.md gets a link named after its frontmatter
# name, pointing into that checkout, and the launcher segment installs beside
# them. The checkout is a temporary one committed on main, carrying this
# repository's launchers/ and hooks/, because the ordinary install now refuses
# to run from the real checkout while it is on a ticket's branch. The expected
# set is read from the fixture the same way, so a skill added later is covered
# without editing this file; today's five skills are named.
new_case
make_launcher_repo "$CASE_DIR/repo" find-next grill-feature grill-map grill-router
run_install "$REPO"
expect_exit 0 "fresh install from a scratch main checkout exits 0"
EXPECTED=$(git -C "$REPO" ls-files | grep -E '(^|/)SKILL\.md$' | while IFS= read -r f; do
  if [ "$f" = SKILL.md ]; then d=.; else d=${f%/SKILL.md}; fi
  n=$(tr -d '\r' < "$REPO/$f" | sed -n 's/^name:[[:space:]]*//p' | head -n 1)
  printf '%s %s\n' "$n" "$d"
done)
while IFS=' ' read -r n d; do
  [ -n "$n" ] || continue
  if [ "$d" = . ]; then t=$REPO; else t=$REPO/$d; fi
  expect_link "$CASE_SKILLS/$n" "$t" "scratch main checkout: $n links to $d"
done <<< "$EXPECTED"
for n in implement-spec-split find-next grill-feature grill-map grill-router; do
  if printf '%s\n' "$EXPECTED" | cut -d ' ' -f1 | grep -Fxq -- "$n"; then
    record PASS "scratch main checkout has the skill $n"
  else
    record FAIL "scratch main checkout has the skill $n" "not tracked with a SKILL.md"
  fi
done
COUNT=$(printf '%s\n' "$EXPECTED" | grep -c .)
expect_out_count "$COUNT" '已建链' "fresh install prints one 已建链 line per skill"
# The launcher segment adds three profile rows, the PATH row and the
# openclaude row (three changes: the three profiles).
expect_out_has "PASS $((COUNT + 5)) / WARN 0 / FAIL 0 / 改动 $((COUNT + 3)) 处" "fresh install prints the summary line"
expect_entries "$COUNT" "fresh install leaves nothing but the links"
# The launcher segment (票 #109) installs beside the links: three launchers and
# their data, the PATH row and the openclaude shim (already in place, from the
# case's fixture).
for p in glm flash deepseek; do
  if [ -x "$CASE_BIN/claude-$p" ]; then record PASS "scratch main checkout: claude-$p is installed and executable"; else record FAIL "scratch main checkout: claude-$p is installed and executable" "$(ls -l "$CASE_BIN" 2>&1 | head -c 300)"; fi
  if [ -f "$CASE_LAUNCHER_DATA/$p.env" ]; then record PASS "scratch main checkout: the data for claude-$p is installed"; else record FAIL "scratch main checkout: the data for claude-$p is installed"; fi
done
expect_out_has '[PASS] claude-glm 已安装' "scratch main checkout: the install names the installed launchers"
expect_out_has '[PASS] 启动器目录' "scratch main checkout: the install reports the PATH state"
expect_out_has '[PASS] openclaude 已接到 claude-flash' "scratch main checkout: the installed openclaude counts as in place"

# 2. The --json shape follows doctor.sh: one object with a checks array (one
# row per skill) and a summary; every row is PASS/created and the links are on
# disk. With ISS_SKILLS_DIR set, nothing lands under the scratch HOME's .claude.
# No settings.json, so no config row; the settings file looked at and the (empty)
# list of unexecuted loosenings are in the object all the same.
new_case
make_repo "$CASE_DIR/repo" find-next grill-router
run_install "$REPO" --json
expect_exit 0 "fixture install with --json exits 0"
expect_lines 1 "--json prints exactly one line"
expect_json "the object has the top-level keys in a fixed order" 'Object.keys(out).join(",") === "mode,windows,mainCheckout,skillsDir,claudeSettings,checks,unexecutedLoosenings,summary"'
expect_json "the settings file looked at is reported, and no loosening is listed" 'out.claudeSettings === process.env.CASE_SETTINGS && Array.isArray(out.unexecutedLoosenings) && out.unexecutedLoosenings.length === 0'
expect_json "every check has the row keys in a fixed order" 'out.checks.every(c => Object.keys(c).join(",") === "group,level,status,changed,name,dir,link,target,message,hint")'
expect_json "the summary has its keys in a fixed order" 'Object.keys(out.summary).join(",") === "pass,warn,fail,info,changed,drift"'
expect_json "every row is PASS and created" 'out.checks.length === 3 && out.checks.every(c => c.group === "skills" && c.level === "PASS" && c.status === "created" && c.changed === true)'
expect_json "rows are named after the frontmatter name, root first" 'out.checks.map(c => c.name).join(",") === "implement-spec-split,find-next,grill-router"'
expect_json "each row carries its directory, link and target" 'out.checks.every(c => c.dir === (c.name === "implement-spec-split" ? "." : c.name) && p(c.link) === p(process.env.CASE_SKILLS + "/" + c.name) && p(c.target) === p(c.dir === "." ? process.env.REPO : process.env.REPO + "/" + c.dir))'
expect_json "summary counts pass, change and drift" 'JSON.stringify(out.summary) === JSON.stringify({pass:3,warn:0,fail:0,info:0,changed:3,drift:0})'
expect_json "mode, platform and both locations are reported" 'out.mode === "install" && out.windows === (process.env.TEST_WINDOWS === "1") && p(out.mainCheckout) === p(process.env.REPO) && p(out.skillsDir) === p(process.env.CASE_SKILLS)'
expect_link "$CASE_SKILLS/implement-spec-split" "$REPO" "fixture: the root skill links to the checkout"
expect_link "$CASE_SKILLS/find-next" "$REPO/find-next" "fixture: find-next links into the checkout"
expect_link "$CASE_SKILLS/grill-router" "$REPO/grill-router" "fixture: grill-router links into the checkout"
if [ -e "$CASE_HOME/.claude" ]; then
  record FAIL "ISS_SKILLS_DIR keeps the scratch HOME's .claude untouched" "$CASE_HOME/.claude was created"
else
  record PASS "ISS_SKILLS_DIR keeps the scratch HOME's .claude untouched"
fi

# 3. Idempotent: a second --json run changes nothing (every row ok), and a
# third human-mode run prints no modification line and leaves the links exactly
# as the first run made them.
LINKS_AFTER_FIRST=$(snapshot)
run_install "$REPO" --json
expect_exit 0 "second install exits 0"
expect_json "the second run changes nothing" 'out.checks.every(c => c.status === "ok" && c.changed === false) && out.summary.changed === 0 && out.summary.pass === 3'
run_install "$REPO"
expect_exit 0 "third install (human mode) exits 0"
expect_out_count 0 '已建链' "third install prints no 已建链 line"
expect_out_count 0 '已改指' "third install prints no 已改指 line"
expect_out_count 0 '已删除悬空链' "third install prints no 已删除悬空链 line"
expect_out_has "改动 0 处" "third install reports 改动 0 处"
if [ "$(snapshot)" = "$LINKS_AFTER_FIRST" ]; then
  record PASS "links are identical after repeated runs"
else
  record FAIL "links are identical after repeated runs" "$(snapshot)"
fi

# 4. A link made the way README.md documents it, through the skills directory's
# own entry for the root skill, resolves to the same directory and counts as in
# place: judged by where the link resolves, not by its text.
new_case
make_repo "$CASE_DIR/repo" find-next
mkdir -p "$CASE_SKILLS"
platform_link_dir "$REPO" "$CASE_SKILLS/implement-spec-split"
platform_link_dir "$CASE_SKILLS/implement-spec-split/find-next" "$CASE_SKILLS/find-next"
run_install "$REPO" --json
expect_exit 0 "a link made through the root skill's entry exits 0"
expect_json "a link made through the root skill's entry is already in place" 'out.checks.length === 2 && out.checks.every(c => c.status === "ok") && out.summary.changed === 0 && out.summary.drift === 0'
expect_link "$CASE_SKILLS/find-next" "$CASE_SKILLS/implement-spec-split/find-next" "an in-place link through another path is left as it is"

# 5. A link pointing into another checkout (wrong): --check reports it as FAIL
# and leaves it; the install re-points it and leaves the other checkout alone.
new_case
make_repo "$CASE_DIR/repo" find-next grill-router
mkdir -p "$CASE_DIR/other-clone/find-next" "$CASE_DIR/other-clone/grill-router"
printf 'x\n' > "$CASE_DIR/other-clone/find-next/SKILL.md"
mkdir -p "$CASE_SKILLS"
platform_link_dir "$CASE_DIR/other-clone/find-next" "$CASE_SKILLS/find-next"
platform_link_dir "$CASE_DIR/other-clone/grill-router" "$CASE_SKILLS/grill-router"
BEFORE=$(snapshot)
run_install "$REPO" --check
expect_exit 1 "--check on a wrong link exits 1"
expect_out_has '[FAIL] find-next 指向别处' "--check names the wrong link"
expect_out_count 0 '已改指' "--check prints no modification line"
if [ "$(snapshot)" = "$BEFORE" ]; then
  record PASS "--check leaves the wrong link alone"
else
  record FAIL "--check leaves the wrong link alone" "$(snapshot)"
fi
run_install "$REPO" --check --json
expect_json "--check reports the wrong links and the missing root link" 'JSON.stringify(out.checks.map(c => c.status + ":" + c.name)) === JSON.stringify(["missing:implement-spec-split","wrong:find-next","wrong:grill-router"]) && out.summary.drift === 3 && out.summary.changed === 0 && out.mode === "check"'
expect_json "a wrong link's row says where it points and where it should" 'out.checks[1].message.includes(p(process.env.CASE_DIR) + "/other-clone/find-next") && out.checks[1].message.includes(p(process.env.REPO) + "/find-next")'
run_install "$REPO"
expect_exit 0 "install re-points a wrong link and exits 0"
expect_link "$CASE_SKILLS/find-next" "$REPO/find-next" "wrong link is re-pointed into the checkout"
expect_link "$CASE_SKILLS/grill-router" "$REPO/grill-router" "second wrong link is re-pointed into the checkout"
if [ -f "$CASE_DIR/other-clone/find-next/SKILL.md" ]; then
  record PASS "the other checkout is left alone"
else
  record FAIL "the other checkout is left alone" "its file is gone"
fi
expect_out_count 2 '已改指' "install prints one 已改指 line per re-pointed link"
run_install "$REPO" --json
expect_json "after the install the state is clean" 'out.checks.every(c => c.status === "ok") && out.summary.drift === 0'

# 6. A dangling link at a current skill's name (the checkout moved):
# --check reports it as FAIL and leaves it; the install re-points it. The link is
# made with make_dangling_link: on Windows a junction is tried against the
# missing target directly, then with make-link-remove. Only a platform that can
# do neither SKIPs, and says so (票 #112).
new_case
make_repo "$CASE_DIR/repo" find-next
mkdir -p "$CASE_SKILLS"
if make_dangling_link "$CASE_DIR/old-place/find-next" "$CASE_SKILLS/find-next"; then
  run_install "$REPO" --check --json
  expect_exit 1 "--check on a dangling link exits 1"
  expect_json "--check reports the dangling link as FAIL" 'out.checks.some(c => c.status === "dangling" && c.level === "FAIL" && c.name === "find-next") && out.checks.some(c => c.status === "missing" && c.name === "implement-spec-split")'
  expect_link "$CASE_SKILLS/find-next" "$CASE_DIR/old-place/find-next" "--check leaves the dangling link alone"
  run_install "$REPO"
  expect_exit 0 "install re-points a dangling link"
  expect_link "$CASE_SKILLS/find-next" "$REPO/find-next" "dangling link is re-pointed into the checkout"
  expect_out_count 1 '已改指' "install prints one 已改指 line for the dangling link"
  expect_out_count 1 '已建链' "install prints one 已建链 line for the missing root link"
fi

# 7. Dangling links left behind by skills the checkout no longer has (the two
# old switches, linked the two ways README showed): --check reports them, the
# install deletes them, and nothing replaces them. Dangling links again, made the
# same way (see 6).
new_case
make_repo "$CASE_DIR/repo" find-next
run_install "$REPO" --json
expect_exit 0 "fixture install exits 0 before the stale links are added"
if make_dangling_link "$REPO/judgment-model" "$CASE_SKILLS/judgment-model" &&
   make_dangling_link "$CASE_SKILLS/implement-spec-split/worker-model" "$CASE_SKILLS/worker-model"; then
  run_install "$REPO" --check --json
  expect_exit 1 "--check on stale dangling links exits 1"
  expect_json "--check reports both stale links as dangling, the skills as ok" 'JSON.stringify(out.checks.map(c => c.status + ":" + c.name)) === JSON.stringify(["ok:implement-spec-split","ok:find-next","dangling:judgment-model","dangling:worker-model"]) && out.summary.drift === 2'
  expect_link "$CASE_SKILLS/judgment-model" "$REPO/judgment-model" "--check leaves the stale link alone"
  run_install "$REPO" --json
  expect_exit 0 "install removing stale links exits 0"
  expect_json "install reports both stale links as removed" 'out.checks.filter(c => c.status === "removed" && c.changed === true && c.level === "PASS").map(c => c.name).join(",") === "judgment-model,worker-model" && out.summary.changed === 2 && out.summary.drift === 0'
  expect_missing "$CASE_SKILLS/judgment-model" "install deletes the stale judgment-model link"
  expect_missing "$CASE_SKILLS/worker-model" "install deletes the stale worker-model link"
  expect_entries 2 "after removing the stale links only the two skill links remain"
fi

# 8. A dangling link that does not point into this checkout is somebody else's:
# neither reported nor touched (see 6).
new_case
make_repo "$CASE_DIR/repo" find-next
mkdir -p "$CASE_SKILLS"
if make_dangling_link "$CASE_DIR/elsewhere/some-skill" "$CASE_SKILLS/some-skill"; then
  run_install "$REPO" --json
  expect_exit 0 "a foreign dangling link is not drift"
  expect_json "a foreign dangling link is not reported" 'out.checks.length === 2 && out.checks.every(c => c.name !== "some-skill") && out.summary.drift === 0'
  expect_link "$CASE_SKILLS/some-skill" "$CASE_DIR/elsewhere/some-skill" "a foreign dangling link is left alone"
fi

# 9. A real directory of the root skill's name (another clone): never touched,
# one WARN line, exit code 1 because drift remains; the sub-skills are still
# linked. --check reports the same WARN and changes nothing.
new_case
make_repo "$CASE_DIR/repo" find-next
mkdir -p "$CASE_SKILLS/implement-spec-split/hooks"
printf 'keep\n' > "$CASE_SKILLS/implement-spec-split/hooks/keep"
run_install "$REPO"
expect_exit 1 "a real directory of another clone leaves the exit code at 1"
expect_out_count 1 '真实目录' "the real directory gets exactly one warning line"
expect_out_has '[WARN] implement-spec-split 是真实目录不是软链，未动' "the warning names the root skill"
expect_out_count 1 '[WARN]' "a real directory prints one WARN line and no more"
if [ -f "$CASE_SKILLS/implement-spec-split/hooks/keep" ] && [ ! -L "$CASE_SKILLS/implement-spec-split" ]; then
  record PASS "the real directory is left alone"
else
  record FAIL "the real directory is left alone" "$(ls -la "$CASE_SKILLS/implement-spec-split" 2>&1 | head -c 200)"
fi
expect_link "$CASE_SKILLS/find-next" "$REPO/find-next" "sub-skills are linked despite the real directory"
BEFORE=$(snapshot)
run_install "$REPO" --check
expect_exit 1 "--check on a real directory of another clone exits 1"
expect_out_has '[WARN] implement-spec-split 是真实目录不是软链，未动' "--check warns about the real directory"
if [ "$(snapshot)" = "$BEFORE" ]; then
  record PASS "--check leaves the real directory alone"
else
  record FAIL "--check leaves the real directory alone" "$(snapshot)"
fi
run_install "$REPO" --check --json
expect_json "--check --json reports the real directory as WARN and the rest as ok" 'JSON.stringify(out.checks.map(c => c.level + ":" + c.status + ":" + c.name)) === JSON.stringify(["WARN:real-dir:implement-spec-split","PASS:ok:find-next"]) && out.summary.drift === 1 && out.summary.warn === 1 && out.summary.fail === 0'

# 9b. The same at a sub-skill's name.
new_case
make_repo "$CASE_DIR/repo" find-next
mkdir -p "$CASE_SKILLS/find-next"
printf 'keep\n' > "$CASE_SKILLS/find-next/keep"
run_install "$REPO" --json
expect_exit 1 "a real directory at a sub-skill's name leaves the exit code at 1"
expect_json "a real directory at a sub-skill's name is WARN, the root skill is linked" 'JSON.stringify(out.checks.map(c => c.level + ":" + c.status + ":" + c.name)) === JSON.stringify(["PASS:created:implement-spec-split","WARN:real-dir:find-next"])'
if [ -f "$CASE_SKILLS/find-next/keep" ] && [ ! -L "$CASE_SKILLS/find-next" ]; then
  record PASS "the real directory at a sub-skill's name is left alone"
else
  record FAIL "the real directory at a sub-skill's name is left alone"
fi

# 10. README's clone-direct form: ~/.claude/skills/implement-spec-split is a
# real directory and is the checkout install.sh runs from. That satisfies the
# root skill without a warning; the sub-skill links go into the checkout.
new_case
make_repo "$CASE_SKILLS/implement-spec-split" find-next grill-router
run_install "$REPO" --json
expect_exit 0 "clone-direct form exits 0"
expect_json "the root skill's real directory is in place, the sub-skills get links" 'JSON.stringify(out.checks.map(c => c.status + ":" + c.name)) === JSON.stringify(["ok:implement-spec-split","created:find-next","created:grill-router"]) && out.checks[0].changed === false && out.checks[0].level === "PASS" && out.summary.drift === 0'
expect_link "$CASE_SKILLS/find-next" "$REPO/find-next" "clone-direct form: find-next links into the checkout"
expect_link "$CASE_SKILLS/grill-router" "$REPO/grill-router" "clone-direct form: grill-router links into the checkout"
if [ -d "$CASE_SKILLS/implement-spec-split" ] && [ ! -L "$CASE_SKILLS/implement-spec-split" ]; then
  record PASS "clone-direct form leaves the checkout directory as it is"
else
  record FAIL "clone-direct form leaves the checkout directory as it is"
fi
run_install "$REPO"
expect_exit 0 "clone-direct form exits 0 in human mode"
expect_out_none '[WARN]' "clone-direct form prints no warning"

# 11. --check on a machine where nothing is installed: every skill is FAIL
# missing, the exit code is 1, and not even the skills directory is created.
new_case
make_repo "$CASE_DIR/repo" find-next
run_install "$REPO" --check
expect_exit 1 "--check with nothing installed exits 1"
expect_out_count 2 '[FAIL]' "--check prints one FAIL line per missing skill"
expect_out_has '[FAIL] find-next 缺链' "--check names the missing link"
expect_out_has '只检查' "--check says it is only checking"
expect_out_has "PASS 0 / WARN 0 / FAIL 2 / 改动 0 处" "--check reports the summary"
if [ -e "$CASE_SKILLS" ]; then
  record FAIL "--check does not create the skills directory"
else
  record PASS "--check does not create the skills directory"
fi
run_install "$REPO" --check --json
expect_json "--check --json reports every skill missing" 'out.checks.length === 2 && out.checks.every(c => c.status === "missing" && c.level === "FAIL" && c.changed === false) && out.summary.drift === 2 && out.summary.changed === 0 && out.mode === "check"'
expect_json "--check --json still names the skills directory it looked in" 'out.skillsDir === process.env.CASE_SKILLS'
if [ -e "$CASE_SKILLS" ]; then
  record FAIL "--check --json does not create the skills directory"
else
  record PASS "--check --json does not create the skills directory"
fi

# 12a. A link pointing at a live directory that is not the checkout is a wrong
# link: --check reports it and changes nothing. This needs no missing target, so
# it runs on every platform — it is the wrong-link assertion split out of the
# mixed state below, which used to SKIP on Windows along with the dangling ones
# (票 #112).
new_case
make_repo "$CASE_DIR/repo" find-next grill-router
mkdir -p "$CASE_DIR/other/grill-router" "$CASE_SKILLS"
printf 'keep\n' > "$CASE_DIR/other/grill-router/SKILL.md"
if fixture_link "$CASE_DIR/other/grill-router" "$CASE_SKILLS/grill-router" wrong-link; then
  BEFORE=$(snapshot)
  run_install "$REPO" --check --json
  expect_exit 1 "--check on a wrong link exits 1"
  expect_json "a wrong link is reported as wrong, unchanged" 'out.checks.some(c => c.name === "grill-router" && c.status === "wrong" && c.level === "FAIL" && c.changed === false) && out.summary.changed === 0'
  if [ "$(snapshot)" = "$BEFORE" ]; then
    record PASS "--check leaves a wrong link as it was"
  else
    record FAIL "--check leaves a wrong link as it was" "$(snapshot)"
  fi
fi

# Prove fixture_link's failure branch is reachable, since 12a and 12b depend on
# it: a link under a parent that does not exist cannot be made on any platform,
# so the reporter must SKIP on Windows and record FAIL elsewhere (票 #112). The
# call runs in a command substitution so its deliberate FAIL does not count as
# this suite's own failure.
FORCED_OUT=$(fixture_link "$CASE_DIR/no-such/target" "$CASE_DIR/no-parent/link" forced-link 2>&1; printf '\nforced_rc=%d' "$?")
case "$FORCED_OUT" in
  *forced_rc=0*)
    record FAIL 'fixture_link reports a directory link it could not make' "$FORCED_OUT" ;;
  *)
    if platform_is_windows; then
      case "$FORCED_OUT" in
        *'SKIP forced-link fixture'*) record PASS 'fixture_link SKIPs with a reason on Windows when it cannot link' ;;
        *) record FAIL 'fixture_link SKIPs with a reason on Windows when it cannot link' "$FORCED_OUT" ;;
      esac
    else
      case "$FORCED_OUT" in
        *'FAIL forced-link fixture'*) record PASS 'fixture_link records FAIL off Windows when it cannot link' ;;
        *) record FAIL 'fixture_link records FAIL off Windows when it cannot link' "$FORCED_OUT" ;;
      esac
    fi ;;
esac

# 12b. --check over a mixed state (real directory, dangling, wrong, stale)
# reports every kind and changes nothing, in both output modes. The dangling
# links are made with make_dangling_link (see 6).
new_case
make_repo "$CASE_DIR/repo" find-next grill-router
mkdir -p "$CASE_SKILLS/implement-spec-split" "$CASE_DIR/other/grill-router"
printf 'keep\n' > "$CASE_SKILLS/implement-spec-split/keep"
printf 'keep\n' > "$CASE_DIR/other/grill-router/SKILL.md"
if fixture_link "$CASE_DIR/other/grill-router" "$CASE_SKILLS/grill-router" wrong-link &&
   make_dangling_link "$CASE_DIR/old/find-next" "$CASE_SKILLS/find-next" &&
   make_dangling_link "$REPO/judgment-model" "$CASE_SKILLS/judgment-model"; then
  BEFORE=$(snapshot)
  run_install "$REPO" --check
  expect_exit 1 "--check on a mixed state exits 1"
  if [ "$(snapshot)" = "$BEFORE" ]; then
    record PASS "--check (human mode) changes nothing in a mixed state"
  else
    record FAIL "--check (human mode) changes nothing in a mixed state" "$(snapshot)"
  fi
  expect_out_count 3 '[FAIL]' "--check prints one FAIL line per missing, wrong or dangling link"
  expect_out_count 1 '[WARN]' "--check prints one WARN line for the real directory"
  run_install "$REPO" --check --json
  if [ "$(snapshot)" = "$BEFORE" ]; then
    record PASS "--check (--json) changes nothing in a mixed state"
  else
    record FAIL "--check (--json) changes nothing in a mixed state" "$(snapshot)"
  fi
  expect_json "every kind of drift is reported in its own status" 'JSON.stringify(out.checks.map(c => c.status + ":" + c.name)) === JSON.stringify(["real-dir:implement-spec-split","dangling:find-next","wrong:grill-router","dangling:judgment-model"])'
  expect_json "the drift count matches the rows" 'out.summary.drift === 4 && out.summary.warn === 1 && out.summary.fail === 3 && out.summary.changed === 0'
  run_install "$REPO" --json
  expect_exit 1 "the install still exits 1 while the real directory remains"
  expect_json "the install reports what it did with each" 'JSON.stringify(out.checks.map(c => c.status + ":" + c.name + ":" + c.changed)) === JSON.stringify(["real-dir:implement-spec-split:false","relinked:find-next:true","relinked:grill-router:true","removed:judgment-model:true"])'
  expect_json "the install's summary counts three changes and the remaining drift" 'out.summary.changed === 3 && out.summary.drift === 1 && out.summary.warn === 1 && out.summary.fail === 0'
fi

# 13. --json parses with node -e and is stable between two runs on the same
# state: byte-identical output, keys that do not move.
new_case
make_repo "$CASE_DIR/repo" find-next
run_install "$REPO" --check --json
FIRST=$(cat "$CASE_DIR/install.out")
if node -e 'JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))' "$CASE_DIR/install.out" 2>"$CASE_DIR/parse.err"; then
  record PASS "--check --json parses with node -e"
else
  record FAIL "--check --json parses with node -e" "$(cat "$CASE_DIR/parse.err")"
fi
run_install "$REPO" --check --json
if [ "$(cat "$CASE_DIR/install.out")" = "$FIRST" ]; then
  record PASS "two --check --json runs print the same object"
else
  record FAIL "two --check --json runs print the same object"
fi
run_install "$REPO" --json
run_install "$REPO" --json
INSTALLED=$(cat "$CASE_DIR/install.out")
run_install "$REPO" --json
if [ "$(cat "$CASE_DIR/install.out")" = "$INSTALLED" ]; then
  record PASS "two install --json runs on an installed state print the same object"
else
  record FAIL "two install --json runs on an installed state print the same object" "first=$INSTALLED second=$(cat "$CASE_DIR/install.out")"
fi
expect_json "the keys are the same as in the other modes" 'Object.keys(out).join(",") === "mode,windows,mainCheckout,skillsDir,claudeSettings,checks,unexecutedLoosenings,summary" && Object.keys(out.summary).join(",") === "pass,warn,fail,info,changed,drift" && out.checks.every(c => Object.keys(c).join(",") === "group,level,status,changed,name,dir,link,target,message,hint")'
run_install "$REPO" --check --json
expect_exit 0 "--check --json on an installed state exits 0"
expect_json "no drift means exit 0 and an all-PASS summary" 'out.summary.drift === 0 && out.summary.fail === 0 && out.summary.warn === 0 && out.checks.every(c => c.level === "PASS")'

# 14. Windows (Git Bash: uname -s starting with MINGW or MSYS): the skills
# become directory junctions through cmd.exe (`cmd //c mklink /J`, no
# administrator rights); an existing junction is verified through PowerShell's
# `(Get-Item).Target`, re-pointed when it points elsewhere and removed when it
# points into the checkout at a skill the checkout no longer has. --check
# reports and changes nothing, a second install changes nothing, and a real
# directory at the name stays untouched with a WARN. A scratch test cannot make
# a real junction, so the two programs are fakes that record every call.
for FAKE in MINGW64_NT-10.0-19045 MSYS_NT-10.0-19045; do
  new_case
  fake_uname "$FAKE"
  fake_junction_tools
  EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
  make_repo "$CASE_DIR/repo" find-next

  # --check on an empty state: both skills missing, nothing made.
  run_install "$REPO" --check --json
  expect_exit 1 "$FAKE: --check with nothing in place exits 1"
  expect_json "$FAKE: --check reports both skills as missing, nothing changed" 'out.windows === true && out.checks.length === 2 && out.checks.every(c => c.status === "missing" && c.level === "FAIL" && c.changed === false) && out.summary.changed === 0 && out.summary.drift === 2'
  if [ -e "$CASE_SKILLS" ]; then
    record FAIL "$FAKE: --check creates no skills directory" "$(ls -A "$CASE_SKILLS" | tr '\n' ' ')"
  else
    record PASS "$FAKE: --check creates no skills directory"
  fi
  if [ "$(cmd_calls)" -eq 0 ]; then
    record PASS "$FAKE: --check runs no cmd"
  else
    record FAIL "$FAKE: --check runs no cmd" "$(tr '\n' '|' < "$CASE_DIR/cmd.log" | head -c 300)"
  fi
  run_install "$REPO" --check
  expect_exit 1 "$FAKE: human --check with nothing in place exits 1"
  expect_out_count 2 '[FAIL]' "$FAKE: human --check prints one FAIL per missing skill"
  expect_out_count 0 'mklink /J' "$FAKE: human --check prints no manual step"

  # install: the missing skills become junctions through cmd.
  run_install "$REPO" --json
  expect_exit 0 "$FAKE: install with nothing in place exits 0"
  expect_json "$FAKE: both skills are created junctions" 'JSON.stringify(out.checks.map(c => c.status + ":" + c.name + ":" + c.changed)) === JSON.stringify(["created:implement-spec-split:true","created:find-next:true"]) && out.summary.changed === 2 && out.summary.drift === 0'
  expect_junction "$CASE_SKILLS/implement-spec-split" "$REPO" "$FAKE: the root skill is a junction to the checkout"
  expect_junction "$CASE_SKILLS/find-next" "$REPO/find-next" "$FAKE: find-next is a junction to its directory"
  expect_call_count 1 "mklink //J $(platform_win_path "$CASE_SKILLS/find-next") $(platform_win_path "$REPO/find-next")" "$FAKE: mklink //J got the link and the target"
  expect_call_count 2 'mklink //J' "$FAKE: one mklink //J per skill"
  expect_call_count 0 'rmdir' "$FAKE: nothing was removed"

  # A second install changes nothing at all.
  run_install "$REPO" --json
  expect_exit 0 "$FAKE: a second install exits 0"
  expect_json "$FAKE: a second install changes nothing" 'out.checks.every(c => c.level === "PASS" && c.status === "ok" && c.changed === false) && out.summary.changed === 0 && out.summary.drift === 0'
  if [ "$(cmd_calls)" -eq 2 ]; then
    record PASS "$FAKE: a second install runs no cmd at all"
  else
    record FAIL "$FAKE: a second install runs no cmd at all" "$(tr '\n' '|' < "$CASE_DIR/cmd.log" | head -c 300)"
  fi
  run_install "$REPO" --check --json
  expect_exit 0 "$FAKE: --check on an installed state exits 0"
  expect_json "$FAKE: --check on an installed state is all PASS, nothing changed" 'out.checks.every(c => c.level === "PASS" && c.status === "ok" && c.changed === false) && out.summary.changed === 0'

  # A junction pointing somewhere else: --check reports it and changes
  # nothing, install re-points it with cmd (rmdir, then mklink /J).
  mkdir -p "$CASE_DIR/other"
  set_junction "$CASE_SKILLS/find-next" "$CASE_DIR/other"
  : > "$CASE_DIR/cmd.log"
  run_install "$REPO" --check --json
  expect_exit 1 "$FAKE: --check on a wrong junction exits 1"
  expect_json "$FAKE: --check reports the wrong junction, nothing changed" 'out.checks.some(c => c.name === "find-next" && c.status === "wrong" && c.level === "FAIL" && c.changed === false)'
  expect_junction "$CASE_SKILLS/find-next" "$CASE_DIR/other" "$FAKE: --check leaves the wrong junction as it was"
  if [ "$(cmd_calls)" -eq 0 ]; then
    record PASS "$FAKE: --check does not even ask cmd about a wrong junction"
  else
    record FAIL "$FAKE: --check does not even ask cmd about a wrong junction" "$(tr '\n' '|' < "$CASE_DIR/cmd.log" | head -c 300)"
  fi
  run_install "$REPO" --json
  expect_exit 0 "$FAKE: install re-points the wrong junction and exits 0"
  expect_json "$FAKE: the wrong junction is re-pointed" 'out.checks.some(c => c.name === "find-next" && c.status === "relinked" && c.changed === true) && out.checks.every(c => c.level === "PASS") && out.summary.drift === 0'
  expect_junction "$CASE_SKILLS/find-next" "$REPO/find-next" "$FAKE: the re-pointed junction names the checkout"
  expect_call_count 1 "rmdir $(platform_win_path "$CASE_SKILLS/find-next")" "$FAKE: the old junction is removed with cmd rmdir, never rm"
  expect_call_count 1 'mklink //J' "$FAKE: the new junction is made with mklink //J"

  # A junction of a known skill pointing into the checkout at a directory the
  # checkout no longer has: dangling, re-pointed like the real link.
  set_junction "$CASE_SKILLS/find-next" "$REPO/retired-skill"
  : > "$CASE_DIR/cmd.log"
  run_install "$REPO" --json
  expect_exit 0 "$FAKE: a dangling junction of a known skill is re-pointed"
  expect_json "$FAKE: the dangling junction of a known skill is a relink" 'out.checks.some(c => c.name === "find-next" && c.status === "relinked" && c.changed === true) && out.summary.drift === 0'
  expect_junction "$CASE_SKILLS/find-next" "$REPO/find-next" "$FAKE: the dangling junction now names the checkout"

  # A junction left at the name of a skill the checkout no longer has points
  # into the checkout at a directory that is gone: dangling, and removed.
  set_junction "$CASE_SKILLS/judgment-model" "$REPO/judgment-model"
  : > "$CASE_DIR/cmd.log"
  run_install "$REPO" --check --json
  expect_exit 1 "$FAKE: --check reports the retired skill's dangling junction"
  expect_json "$FAKE: the retired skill's junction is dangling in --check, nothing removed" 'out.checks.some(c => c.name === "judgment-model" && c.status === "dangling" && c.changed === false) && out.summary.changed === 0'
  expect_junction "$CASE_SKILLS/judgment-model" "$REPO/judgment-model" "$FAKE: --check removes no junction"
  run_install "$REPO" --json
  expect_exit 0 "$FAKE: install removes the retired skill's dangling junction"
  expect_json "$FAKE: the retired skill's junction is removed" 'out.checks.some(c => c.name === "judgment-model" && c.status === "removed" && c.changed === true) && out.summary.drift === 0'
  expect_no_junction "$CASE_SKILLS/judgment-model" "$FAKE: the retired skill's junction is gone"
  expect_call_count 1 "rmdir $(platform_win_path "$CASE_SKILLS/judgment-model")" "$FAKE: the dangling junction is removed with cmd rmdir"

  # A dangling junction pointing outside the checkout is somebody else's: left
  # alone, not even reported.
  set_junction "$CASE_SKILLS/gone-skill" "$CASE_DIR/vanished"
  : > "$CASE_DIR/cmd.log"
  run_install "$REPO" --json
  expect_exit 0 "$FAKE: a junction pointing outside the checkout is not drift"
  expect_json "$FAKE: a dangling junction outside the checkout is not reported" 'out.checks.every(c => c.name !== "gone-skill")'
  expect_junction "$CASE_SKILLS/gone-skill" "$CASE_DIR/vanished" "$FAKE: a dangling junction outside the checkout is left alone"
  expect_call_count 0 'rmdir' "$FAKE: nothing outside the checkout is removed"

  # A real directory at the name is never touched: one WARN.
  drop_junction "$CASE_SKILLS/find-next"
  mkdir -p "$CASE_SKILLS/find-next"
  printf 'x\n' > "$CASE_SKILLS/find-next/SKILL.md"
  : > "$CASE_DIR/cmd.log"
  run_install "$REPO" --json
  expect_exit 1 "$FAKE: the real directory stays drift"
  expect_json "$FAKE: the real directory is a WARN, unchanged, not a junction" 'out.checks.some(c => c.name === "find-next" && c.status === "real-dir" && c.level === "WARN" && c.changed === false) && out.summary.changed === 0'
  if [ -d "$CASE_SKILLS/find-next" ] && [ ! -L "$CASE_SKILLS/find-next" ]; then
    record PASS "$FAKE: the real directory stays a real directory"
  else
    record FAIL "$FAKE: the real directory stays a real directory"
  fi
  expect_call_count 0 'mklink //J' "$FAKE: the real directory is never made a junction"

  # The config segment is node only: it runs on Windows too.
  write_settings 'Edit|Write|NotebookEdit'
  cp "$CASE_SETTINGS" "$CASE_DIR/settings.before"
  run_install "$REPO" --json
  expect_json "$FAKE: the config segment tightens the matcher all the same" 'out.checks.some(c => c.group === "config" && c.status === "tightened" && c.changed === true) && out.windows === true'
  expect_settings "$FAKE: the matcher is fixed" 'return now.hooks.PreToolUse[0].matcher === "Edit|Write|NotebookEdit|Bash"'
  expect_backups 1 "$FAKE: the backup is beside settings.json"
done

# 14b. Windows, cmd cannot make the junction: that is the one case that still
# prints the manual step (README: mklink /J, or copy), as a WARN carrying both
# paths, and nothing is made.
new_case
fake_uname MINGW64_NT-10.0-19045
fake_junction_tools
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR FAKE_CMD_FAIL=1"
make_repo "$CASE_DIR/repo" find-next
run_install "$REPO" --json
expect_exit 1 "Windows: a failed mklink exits 1"
expect_json "Windows: a failed mklink is one WARN manual step per skill, with both paths" 'out.checks.length === 2 && out.checks.every(c => c.level === "WARN" && c.status === "manual" && c.changed === false && c.hint.includes("mklink /J") && ps(c.hint).includes(c.link) && ps(c.hint).includes(c.target)) && out.summary.changed === 0'
expect_no_junction "$CASE_SKILLS/find-next" "Windows: a failed mklink leaves no junction"
run_install "$REPO"
expect_out_count 2 'mklink /J' "Windows: the human output prints the manual step only when it failed"

# 15. Without ISS_SKILLS_DIR the links go to ~/.claude/skills of the HOME the
# process was given (the scratch HOME), and nowhere else.
new_case
make_repo "$CASE_DIR/repo" find-next
run_install_default_location "$REPO"
expect_exit 0 "default location exits 0"
expect_link "$CASE_HOME/.claude/skills/implement-spec-split" "$REPO" "default location is \$HOME/.claude/skills: root skill"
expect_link "$CASE_HOME/.claude/skills/find-next" "$REPO/find-next" "default location is \$HOME/.claude/skills: find-next"
if [ -e "$CASE_SKILLS" ]; then
  record FAIL "default location does not look at the scratch ISS_SKILLS_DIR path"
else
  record PASS "default location does not look at the scratch ISS_SKILLS_DIR path"
fi

# 16. install.sh reached through a symlink, as on a machine where
# ~/.claude/skills/implement-spec-split links to the checkout: the checkout is
# where the script really lives and the links carry that physical path. On
# Windows the link is a junction and `pwd -P` need not resolve it, so the
# physical-path comparison SKIPs there (the other cases still install through a
# real directory and read junctions back; 票 #112).
if ! skip_on_windows 'install through a directory link (a Windows junction is not a symlink to pwd -P)'; then
new_case
make_repo "$CASE_DIR/repo" find-next
mkdir -p "$CASE_DIR/linked"
platform_link_dir "$REPO" "$CASE_DIR/linked/implement-spec-split"
run_install "$CASE_DIR/linked/implement-spec-split" --json
expect_exit 0 "install through a symlinked skill path exits 0"
expect_json "the checkout is the script's physical location" 'out.mainCheckout === process.env.REPO'
expect_link "$CASE_SKILLS/find-next" "$REPO/find-next" "links carry the physical path, not the symlinked one"
expect_link "$CASE_SKILLS/implement-spec-split" "$REPO" "the root link carries the physical path"
fi

# 17. A skill added later is linked without touching install.sh, a nested
# directory is found, the link is named after the frontmatter name rather than
# the directory, and a directory with a non-ASCII name is found too (git
# quotes such paths unless asked not to); a file that is merely named like a
# skill file is not one.
new_case
make_repo "$CASE_DIR/repo" find-next
write_skill "$REPO/wrappers/feature" grill-feature
write_skill "$REPO/brand-new" brand-new
write_skill "$REPO/子技能" sub-skill
mkdir -p "$REPO/upstream"
printf -- '---\nname: not-a-skill\n---\n' > "$REPO/upstream/implement-spec.SKILL.md"
git -C "$REPO" add -A
run_install "$REPO" --json
expect_exit 0 "a checkout with a nested and a new skill exits 0"
expect_json "a nested, a new and a non-ASCII skill are linked by their frontmatter names" 'JSON.stringify(out.checks.map(c => c.name + "=" + c.dir)) === JSON.stringify(["implement-spec-split=.","brand-new=brand-new","find-next=find-next","grill-feature=wrappers/feature","sub-skill=子技能"])'
expect_link "$CASE_SKILLS/grill-feature" "$REPO/wrappers/feature" "nested skill links to its directory"
expect_link "$CASE_SKILLS/brand-new" "$REPO/brand-new" "new skill is linked without a script change"
expect_link "$CASE_SKILLS/sub-skill" "$REPO/子技能" "a non-ASCII directory is found and linked"
expect_missing "$CASE_SKILLS/not-a-skill" "a file not named SKILL.md is not a skill"

# 18. Usage: unknown argument 64; -h and --help print the usage and exit 0;
# neither creates anything.
new_case
make_repo "$CASE_DIR/repo" find-next
run_install "$REPO" --unknown
expect_exit 64 "unknown argument exits 64"
expect_err_has 'usage' "unknown argument prints a usage line on stderr"
run_install "$REPO" -h
expect_exit 0 "-h exits 0"
expect_out_has 'Usage:' "-h prints the usage"
run_install "$REPO" --help
expect_exit 0 "--help exits 0"
if [ -e "$CASE_SKILLS" ]; then
  record FAIL "usage and help create nothing"
else
  record PASS "usage and help create nothing"
fi

# 19. A SKILL.md without a frontmatter name is reported and skipped (the root
# skill in particular must not fall back to the directory name); a second
# directory claiming a name already linked is reported and skipped too.
new_case
make_repo "$CASE_DIR/repo" find-next
mkdir -p "$REPO/nameless"
printf -- '---\ndescription: no name here\n---\n' > "$REPO/nameless/SKILL.md"
write_skill "$REPO/twin" find-next
git -C "$REPO" add -A
run_install "$REPO" --json
expect_exit 1 "a nameless SKILL.md and a twin leave the exit code at 1"
expect_json "the nameless and the twin are FAIL rows and skipped, the rest linked" 'JSON.stringify(out.checks.map(c => c.status + ":" + c.name)) === JSON.stringify(["created:implement-spec-split","created:find-next","error:","error:find-next"]) && out.summary.fail === 2'
expect_link "$CASE_SKILLS/find-next" "$REPO/find-next" "the first directory claiming a name gets the link"
expect_missing "$CASE_SKILLS/nameless" "a nameless SKILL.md gets no link"
expect_missing "$CASE_SKILLS/twin" "a twin gets no link"

# 20. The config segment with the real expectation list (v1: the delegate-guard
# PreToolUse matcher must cover Edit, Write and Bash), against this machine's
# shape before #64: matcher Edit|Write|NotebookEdit. --check reports the missing
# Bash as FAIL and writes nothing; the install backs settings.json up beside it,
# appends Bash, keeps the indentation, changes nothing else in the file (compared
# after parsing), prints one modification line, and a second run changes nothing
# and makes no new backup.
new_case
make_repo "$CASE_DIR/repo" find-next
write_settings 'Edit|Write|NotebookEdit'
cp "$CASE_SETTINGS" "$CASE_DIR/settings.before"
run_install "$REPO" --check
expect_exit 1 "--check with the matcher lacking Bash exits 1"
expect_out_has '[FAIL] delegate-guard hook 的 PreToolUse matcher "Edit|Write|NotebookEdit" 缺 Bash' "--check names the missing tool"
expect_out_count 0 '已补为' "--check prints no modification line"
expect_same_file "$CASE_SETTINGS" "$CASE_DIR/settings.before" "--check leaves settings.json alone"
expect_no_backups "--check makes no backup"
run_install "$REPO"
expect_exit 0 "install with the matcher lacking Bash exits 0"
expect_out_count 1 '已补为' "install prints one modification line for the matcher"
expect_out_has '[PASS] delegate-guard hook 的 PreToolUse matcher "Edit|Write|NotebookEdit" 缺 Bash，已补为 "Edit|Write|NotebookEdit|Bash"' "the modification line names the old and the new matcher"
expect_out_has 'PASS 3 / WARN 0 / FAIL 0 / 改动 3 处' "the summary counts the fix as a change"
expect_settings "only the matcher differs from the original" 'orig.hooks.PreToolUse[0].matcher = "Edit|Write|NotebookEdit|Bash"; return deepEqual(orig, now)'
expect_indent 2 "the indentation is kept"
expect_backups 1 "one backup directory beside settings.json"
expect_backup_is "$CASE_DIR/settings.before" "the backup is the original file"
expect_out_has "原文件备份：$CASE_CLAUDE/backups/install-" "the modification line points at the backup"
cp "$CASE_SETTINGS" "$CASE_DIR/settings.after"
run_install "$REPO"
expect_exit 0 "a second install exits 0"
expect_same_file "$CASE_SETTINGS" "$CASE_DIR/settings.after" "a second install leaves settings.json as it is"
expect_backups 1 "a second install makes no new backup"
expect_out_count 0 '已补为' "a second install prints no modification line"
run_install "$REPO" --check --json
expect_exit 0 "--check after the fix exits 0"
expect_json "after the fix the config row is PASS ok" 'JSON.stringify(out.checks.map(c => c.group + ":" + c.status)) === JSON.stringify(["skills:ok","skills:ok","config:ok"]) && out.claudeSettings === process.env.CASE_SETTINGS && out.unexecutedLoosenings.length === 0'

# 21. Already satisfied: with Bash in the matcher (any position), a blank
# matcher (every tool, as doctor.sh reads it) or no matcher key at all,
# settings.json stays byte for byte, no backup appears, no modification line is
# printed and the config row is PASS ok.
new_case
make_repo "$CASE_DIR/repo" find-next
for MATCHER in 'Edit|Write|NotebookEdit|Bash' 'Bash|Edit|Write' ''; do
  write_settings "$MATCHER"
  cp "$CASE_SETTINGS" "$CASE_DIR/settings.before"
  run_install "$REPO" --json
  expect_exit 0 "matcher '$MATCHER' already covers Bash: exit 0"
  expect_json "matcher '$MATCHER': the config row is PASS ok and nothing changed" 'out.checks.filter(c => c.group === "config").length === 1 && out.checks.some(c => c.group === "config" && c.status === "ok" && c.level === "PASS" && c.changed === false && c.name === "delegate-guard-matcher") && out.checks.filter(c => c.group === "config").every(c => !c.changed) && out.summary.drift === 0'
  expect_same_file "$CASE_SETTINGS" "$CASE_DIR/settings.before" "matcher '$MATCHER': settings.json is byte for byte the same"
  expect_no_backups "matcher '$MATCHER': no backup"
done
write_settings 'Edit|Write|NotebookEdit|Bash'
node -e 'const fs = require("fs"); const o = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); delete o.hooks.PreToolUse[0].matcher; fs.writeFileSync(process.argv[1], JSON.stringify(o, null, 2) + "\n");' "$CASE_SETTINGS"
cp "$CASE_SETTINGS" "$CASE_DIR/settings.before"
run_install "$REPO"
expect_exit 0 "a registration without a matcher key: exit 0"
expect_out_count 0 '已补为' "a registration without a matcher key prints no modification line"
expect_same_file "$CASE_SETTINGS" "$CASE_DIR/settings.before" "a registration without a matcher key: settings.json is byte for byte the same"
expect_no_backups "a registration without a matcher key: no backup"

# 22. What gets appended: the missing tools in the list's order, at the end of
# the matcher; everything already there stays, NotebookEdit included.
new_case
make_repo "$CASE_DIR/repo" find-next
for PAIR in 'Edit|Write => Edit|Write|Bash' 'Bash|Edit => Bash|Edit|Write' 'Edit => Edit|Write|Bash' 'Edit|Write|NotebookEdit => Edit|Write|NotebookEdit|Bash'; do
  BEFORE=${PAIR%% => *}
  AFTER=${PAIR##* => }
  write_settings "$BEFORE"
  cp "$CASE_SETTINGS" "$CASE_DIR/settings.before"
  run_install "$REPO"
  expect_exit 0 "'$BEFORE': exit 0"
  expect_settings "'$BEFORE' becomes '$AFTER' and nothing else differs" "orig.hooks.PreToolUse[0].matcher = \"$AFTER\"; return deepEqual(orig, now)"
  expect_out_has "已补为 \"$AFTER\"" "'$BEFORE': the modification line names the new matcher"
done

# 23. The file's shape is followed: four spaces stay four spaces, tabs stay
# tabs, and a file without a trailing newline stays without one.
new_case
make_repo "$CASE_DIR/repo" find-next
write_settings 'Edit|Write' '    '
cp "$CASE_SETTINGS" "$CASE_DIR/settings.before"
run_install "$REPO"
expect_exit 0 "a file indented with four spaces exits 0"
expect_indent 4 "four-space indentation is kept"
expect_settings "four-space file: the matcher is fixed" 'return now.hooks.PreToolUse[0].matcher === "Edit|Write|Bash"'
write_settings 'Edit|Write' "$(printf '\t')"
run_install "$REPO"
expect_exit 0 "a file indented with tabs exits 0"
expect_indent tab "tab indentation is kept"
expect_settings "tab file: the matcher is fixed" 'return now.hooks.PreToolUse[0].matcher === "Edit|Write|Bash"'
write_settings 'Edit|Write' '    '
printf '%s' "$(cat "$CASE_SETTINGS")" > "$CASE_SETTINGS"
run_install "$REPO"
expect_exit 0 "a file without a trailing newline exits 0"
if [ -n "$(tail -c 1 "$CASE_SETTINGS")" ]; then
  record PASS "no trailing newline is added"
else
  record FAIL "no trailing newline is added" "the file ends with a newline"
fi
expect_settings "no-newline file: the matcher is fixed" 'return now.hooks.PreToolUse[0].matcher === "Edit|Write|Bash"'

# 23b. The permission bits of settings.json survive the rewrite (规格 #58 审查
# 做错 5). The fix writes a temporary file and renames it over the old one, so
# without care the file would end up with the umask's default mode: 0600 would
# become 0644, readable by everyone. The rewritten file, the backup and a
# restore from the backup all keep the mode the file had -- the backup and the
# restore go through cp -p, the rewrite sets the bits on the temporary file
# before the rename. Three modes are tried, so that at least one always differs
# from what the umask would give (022 makes new files 644, 077 makes them 600).
for MODE in 600 640 644; do
  new_case
  make_repo "$CASE_DIR/repo" find-next
  write_settings 'Edit|Write|NotebookEdit'
  chmod "$MODE" "$CASE_SETTINGS"
  cp "$CASE_SETTINGS" "$CASE_DIR/settings.before"
  skip_mode_bits "mode $MODE: the fixture starts with that mode" ||
    expect_mode "$CASE_SETTINGS" "$MODE" "mode $MODE: the fixture starts with that mode"
  run_install "$REPO"
  expect_exit 0 "mode $MODE: the install exits 0"
  expect_settings "mode $MODE: the matcher is fixed" 'return now.hooks.PreToolUse[0].matcher === "Edit|Write|NotebookEdit|Bash"'
  expect_out_count 1 '已补为' "mode $MODE: one modification line"
  skip_mode_bits "mode $MODE: the rewritten settings.json keeps its permission bits" ||
    expect_mode "$CASE_SETTINGS" "$MODE" "mode $MODE: the rewritten settings.json keeps its permission bits"
  expect_backups 1 "mode $MODE: one backup"
  skip_mode_bits "mode $MODE: the backup keeps the permission bits" ||
    expect_mode "$CASE_CLAUDE/backups/install-$(ls "$CASE_CLAUDE/backups" | sed -n 's/^install-//p' | head -n 1)/settings.json" "$MODE" "mode $MODE: the backup keeps the permission bits"
  # Nothing else was left beside settings.json: no temporary file of the fix.
  if [ "$(ls -A "$CASE_CLAUDE" | tr '\n' ' ')" = "backups settings.json " ]; then
    record PASS "mode $MODE: no temporary file is left beside settings.json"
  else
    record FAIL "mode $MODE: no temporary file is left beside settings.json" "$(ls -A "$CASE_CLAUDE" | tr '\n' ' ')"
  fi
done
# The restore path keeps them too: when the written file does not parse and
# the backup is put back, the file has the mode it started with.
new_case
make_repo "$CASE_DIR/repo" find-next
write_settings 'Edit|Write|NotebookEdit'
chmod 600 "$CASE_SETTINGS"
cp "$CASE_SETTINGS" "$CASE_DIR/settings.before"
EXTRA_ENV='ISS_INSTALL_FAULT=corrupt-settings'
run_install "$REPO"
expect_exit 1 "mode 600: a restore after an unparseable write exits 1"
expect_same_file "$CASE_SETTINGS" "$CASE_DIR/settings.before" "mode 600: the restored file is the original"
skip_mode_bits "mode 600: the restored settings.json keeps its permission bits" ||
  expect_mode "$CASE_SETTINGS" 600 "mode 600: the restored settings.json keeps its permission bits"
skip_mode_bits "mode 600: the backup of the restored file keeps the permission bits" ||
  expect_mode "$CASE_CLAUDE/backups/install-$(ls "$CASE_CLAUDE/backups" | sed -n 's/^install-//p' | head -n 1)/settings.json" 600 "mode 600: the backup of the restored file keeps the permission bits"

# 24. No delegate-guard registration: not drift, not handled, not reported --
# a settings.json with other hooks only, or a PreToolUse that is not an array.
# Both are left as they are and no backup is made.
new_case
make_repo "$CASE_DIR/repo" find-next
mkdir -p "$CASE_CLAUDE"
printf '{\n  "hooks": {\n    "PreToolUse": [\n      {"matcher": "Agent|Task", "hooks": [{"type": "command", "command": "node \\"/fixture/hooks/subagent-guard.js\\""}]}\n    ],\n    "Stop": []\n  }\n}\n' > "$CASE_SETTINGS"
cp "$CASE_SETTINGS" "$CASE_DIR/settings.before"
run_install "$REPO" --json
expect_exit 0 "other hooks only: exit 0"
expect_json "other hooks only: no config row" 'out.checks.every(c => c.group === "skills") && out.summary.drift === 0'
expect_same_file "$CASE_SETTINGS" "$CASE_DIR/settings.before" "other hooks only: settings.json is untouched"
expect_no_backups "other hooks only: no backup"
run_install "$REPO" --check
expect_exit 0 "other hooks only: --check exits 0"
expect_out_none 'delegate-guard' "other hooks only: --check prints nothing about delegate-guard"
printf '{"hooks": {"PreToolUse": {"matcher": "Bash"}}}\n' > "$CASE_SETTINGS"
cp "$CASE_SETTINGS" "$CASE_DIR/settings.before"
run_install "$REPO" --json
expect_json "PreToolUse not an array: no config row" 'out.checks.every(c => c.group === "skills")'
expect_same_file "$CASE_SETTINGS" "$CASE_DIR/settings.before" "PreToolUse not an array: settings.json is untouched"

# 24b. No settings.json at all: nothing is created (not the directory, not a
# backup), no config row, and the human output still names the file looked at.
new_case
make_repo "$CASE_DIR/repo" find-next
run_install "$REPO" --json
expect_exit 0 "no settings.json: exit 0"
expect_json "no settings.json: no config row, the path is still reported" 'out.checks.every(c => c.group === "skills") && out.claudeSettings === process.env.CASE_SETTINGS'
if [ -e "$CASE_CLAUDE" ]; then
  record FAIL "no settings.json: nothing is created" "$(ls -la "$CASE_CLAUDE" 2>&1 | head -c 200)"
else
  record PASS "no settings.json: nothing is created"
fi
run_install "$REPO" --check
expect_out_has "配置文件：$CASE_SETTINGS" "the human output names the settings file it looked in"

# 25. A loosen item (from a fixture: v1's list has none) is never applied. The
# machine still names NotebookEdit and the repo would rather it did not: the
# install changes nothing, makes no backup, lists the item under 未执行的放宽项
# in human mode and in --json (its own array, plus a WARN row that counts as
# drift), and exits 1. The tighten item in the same list is judged as usual; a
# loosen item the machine already satisfies is PASS and not listed.
new_case
make_repo "$CASE_DIR/repo" find-next
write_expectations "$CASE_DIR/expectations.json"
write_settings 'Edit|Write|NotebookEdit|Bash'
cp "$CASE_SETTINGS" "$CASE_DIR/settings.before"
EXTRA_ENV="ISS_CONFIG_EXPECTATIONS_FILE=$CASE_DIR/expectations.json"
run_install "$REPO"
expect_exit 1 "an unexecuted loosen item leaves the exit code at 1"
expect_same_file "$CASE_SETTINGS" "$CASE_DIR/settings.before" "a loosen item never modifies settings.json"
expect_no_backups "a loosen item makes no backup"
expect_out_has '未执行的放宽项' "human mode prints the 未执行的放宽项 section"
expect_out_has '- 放宽项未执行：delegate-guard hook 的 PreToolUse matcher 含 NotebookEdit（仓库期望不含）' "the section names the loosen item"
expect_out_has '[WARN] 放宽项未执行：delegate-guard hook 的 PreToolUse matcher' "the loosen item is one WARN line"
expect_out_count 1 '[WARN]' "nothing else is a WARN"
expect_out_has '[PASS] delegate-guard hook 的 PreToolUse matcher 已覆盖 Edit|Write|Bash' "the tighten item in the same list is judged as usual"
expect_out_has 'PASS 3 / WARN 1 / FAIL 0 / 改动 2 处' "the summary counts the loosen item as drift and no change"
run_install "$REPO" --json
expect_json "the loosen item is a WARN row in checks, after the skill rows" 'JSON.stringify(out.checks.map(c => c.group + ":" + c.level + ":" + c.status + ":" + c.name)) === JSON.stringify(["skills:PASS:ok:implement-spec-split","skills:PASS:ok:find-next","config:PASS:ok:delegate-guard-matcher","config:WARN:loosen:delegate-guard-no-notebookedit"])'
expect_json "the loosen item is in its own array, the same row" 'out.unexecutedLoosenings.length === 1 && out.unexecutedLoosenings[0].name === "delegate-guard-no-notebookedit" && out.unexecutedLoosenings[0].status === "loosen" && out.unexecutedLoosenings[0].level === "WARN" && out.unexecutedLoosenings[0].message.includes("NotebookEdit")'
expect_json "the loosen row counts as drift, nothing changed" 'out.summary.warn === 1 && out.summary.drift === 1 && out.summary.changed === 0 && out.summary.pass === 3'
expect_json "config rows have the same keys as skill rows and name the settings file" 'out.checks.filter(c => c.group === "config").every(c => Object.keys(c).join(",") === "group,level,status,changed,name,dir,link,target,message,hint" && p(c.link) === p(process.env.CASE_SETTINGS) && c.dir === "" && c.target === "" && c.changed === false)'
expect_lines 1 "--json prints the loosenings inside the object, not as a section"
write_settings 'Edit|Write|Bash'
run_install "$REPO" --json
expect_json "a satisfied loosen item is PASS ok and not listed" '!out.checks.some(c => c.status === "loosen") && out.checks.filter(c => c.group === "config").every(c => c.status === "ok" && c.level === "PASS") && out.unexecutedLoosenings.length === 0 && out.summary.drift === 0'
run_install "$REPO"
expect_exit 0 "a satisfied loosen item exits 0"
expect_out_none '未执行的放宽项' "no section when no loosening is unexecuted"

# 26. --check with a tighten item unmet and a loosen item unexecuted (fixture):
# both are reported -- FAIL unmet and WARN loosen -- in human mode with the
# section, and in --json; nothing is written and no backup is made. The install
# that follows fixes the tighten item only.
new_case
make_repo "$CASE_DIR/repo" find-next
write_expectations "$CASE_DIR/expectations.json"
write_settings 'Edit|Write|NotebookEdit'
cp "$CASE_SETTINGS" "$CASE_DIR/settings.before"
EXTRA_ENV="ISS_CONFIG_EXPECTATIONS_FILE=$CASE_DIR/expectations.json"
run_install "$REPO" --check
expect_exit 1 "--check with an unmet tighten item exits 1"
expect_out_has '[FAIL] delegate-guard hook 的 PreToolUse matcher "Edit|Write|NotebookEdit" 缺 Bash（期望覆盖 Edit|Write|Bash）' "--check reports the unmet tighten item"
expect_out_has '[WARN] 放宽项未执行：delegate-guard hook 的 PreToolUse matcher 含 NotebookEdit（仓库期望不含） -> 安装脚本不改放宽项' "--check reports the unexecuted loosen item"
expect_out_has '未执行的放宽项' "--check prints the 未执行的放宽项 section"
expect_out_has 'PASS 0 / WARN 1 / FAIL 3 / 改动 0 处' "--check's summary counts the two missing links and the unmet tighten item"
expect_same_file "$CASE_SETTINGS" "$CASE_DIR/settings.before" "--check leaves settings.json alone"
expect_no_backups "--check makes no backup"
run_install "$REPO" --check --json
expect_json "--check --json reports both items" 'JSON.stringify(out.checks.filter(c => c.group === "config").map(c => c.level + ":" + c.status + ":" + c.name)) === JSON.stringify(["FAIL:unmet:delegate-guard-matcher","WARN:loosen:delegate-guard-no-notebookedit"]) && out.unexecutedLoosenings.length === 1 && out.summary.changed === 0 && out.mode === "check"'
expect_json "the unmet tighten row's hint is to run the install" 'out.checks.find(c => c.status === "unmet").hint.includes(p(process.env.REPO) + "/install.sh")'
run_install "$REPO"
expect_exit 1 "the install fixes the tighten item and still exits 1 for the loosen item"
expect_settings "the tighten item is fixed" 'return now.hooks.PreToolUse[0].matcher === "Edit|Write|NotebookEdit|Bash"'
expect_out_count 1 '已补为' "the install prints one modification line for the tighten item"
expect_out_has '未执行的放宽项' "the install still lists the loosen item"
expect_backups 1 "one backup for the tighten item"

# 27. The written file does not parse (a fault the test switches on after the
# write): the backup is put back, the row is FAIL, the exit code 1, no
# modification line, and the backup itself stays for the record.
new_case
make_repo "$CASE_DIR/repo" find-next
write_settings 'Edit|Write|NotebookEdit'
cp "$CASE_SETTINGS" "$CASE_DIR/settings.before"
EXTRA_ENV='ISS_INSTALL_FAULT=corrupt-settings'
run_install "$REPO"
expect_exit 1 "a settings.json that does not parse after the write exits 1"
expect_out_has '[FAIL] delegate-guard hook 的 PreToolUse matcher "Edit|Write|NotebookEdit" 缺 Bash，改后的 settings.json 不是合法 JSON，已用备份还原' "the row says the backup was restored"
expect_out_count 0 '已补为' "no modification line is printed"
expect_out_count 0 '[PASS] delegate-guard' "the failed fix is not a PASS line"
expect_same_file "$CASE_SETTINGS" "$CASE_DIR/settings.before" "the original is back byte for byte"
expect_backups 1 "the backup stays"
expect_backup_is "$CASE_DIR/settings.before" "the backup is the original file"
run_install "$REPO" --check
expect_exit 1 "--check after the restored file reports the matcher still lacking Bash"
expect_out_count 1 '缺 Bash' "--check after the restore reports the unmet item once"

# 28. A settings.json that is not JSON to begin with: not modified (no backup
# either), one FAIL row in both modes, exit code 1 -- the items are not judged.
new_case
make_repo "$CASE_DIR/repo" find-next
mkdir -p "$CASE_CLAUDE"
printf '{"hooks": {\n' > "$CASE_SETTINGS"
cp "$CASE_SETTINGS" "$CASE_DIR/settings.before"
run_install "$REPO"
expect_exit 1 "a settings.json that is not JSON exits 1"
expect_out_has '[FAIL] settings.json 不是合法 JSON，未改' "the row says settings.json was left alone"
expect_out_count 1 '[FAIL]' "one FAIL row for the file, none for an item"
expect_same_file "$CASE_SETTINGS" "$CASE_DIR/settings.before" "an unparseable settings.json is not modified"
expect_no_backups "an unparseable settings.json gets no backup"
run_install "$REPO" --check --json
expect_exit 1 "--check on an unparseable settings.json exits 1"
expect_json "the unparseable file is one FAIL error row and nothing else from the config segment" 'JSON.stringify(out.checks.filter(c => c.group === "config").map(c => c.level + ":" + c.status)) === JSON.stringify(["FAIL:error"]) && out.summary.fail === 1 && out.summary.changed === 0'
expect_json "the row names the file and how to go on" 'p(out.checks.filter(c => c.group === "config")[0].link) === p(process.env.CASE_SETTINGS) && out.checks.filter(c => c.group === "config")[0].hint.includes("install.sh")'

# 29. Two delegate-guard registrations: judged by the first one, the one
# doctor.sh judges; the fix goes to that one and the second is left as it is.
new_case
make_repo "$CASE_DIR/repo" find-next
write_settings 'Edit|Write'
node -e 'const fs = require("fs"); const o = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); o.hooks.PreToolUse.push({matcher: "Bash", hooks: [{type: "command", command: "node \"/fixture/hooks/delegate-guard.js\"", timeout: 5}]}); fs.writeFileSync(process.argv[1], JSON.stringify(o, null, 2) + "\n");' "$CASE_SETTINGS"
cp "$CASE_SETTINGS" "$CASE_DIR/settings.before"
run_install "$REPO"
expect_exit 0 "two registrations: exit 0"
expect_settings "the first registration is fixed, the second kept" 'return now.hooks.PreToolUse[0].matcher === "Edit|Write|Bash" && now.hooks.PreToolUse[1].matcher === "Bash" && deepEqual({h: [orig.hooks.PreToolUse[1]]}, {h: [now.hooks.PreToolUse[1]]})'

# 30. Without ISS_CLAUDE_SETTINGS the settings file is
# ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json of the HOME the process was
# given (the file doctor.sh reads), and the backup goes beside it; nowhere else.
new_case
make_repo "$CASE_DIR/repo" find-next
write_settings 'Edit|Write|NotebookEdit' '  ' "$CASE_HOME/.claude/settings.json"
cp "$CASE_HOME/.claude/settings.json" "$CASE_DIR/settings.before"
run_install_default_location "$REPO"
expect_exit 0 "default settings location exits 0"
expect_out_has "配置文件：$CASE_HOME/.claude/settings.json" "the default settings location is \$HOME/.claude/settings.json"
expect_settings_at "$CASE_HOME/.claude/settings.json" "the default location is fixed" 'return now.hooks.PreToolUse[0].matcher === "Edit|Write|NotebookEdit|Bash"'
DEFAULT_BACKUP=$(ls -d "$CASE_HOME/.claude/backups"/install-* 2>/dev/null | head -n 1)
if [ -n "$DEFAULT_BACKUP" ] && cmp -s "$DEFAULT_BACKUP/settings.json" "$CASE_DIR/settings.before"; then
  record PASS "the backup goes beside the default settings file"
else
  record FAIL "the backup goes beside the default settings file" "$(ls -la "$CASE_HOME/.claude/backups" 2>&1 | head -c 200)"
fi
if [ -e "$CASE_CLAUDE" ]; then
  record FAIL "the default location does not look at the scratch ISS_CLAUDE_SETTINGS path" "$CASE_CLAUDE exists"
else
  record PASS "the default location does not look at the scratch ISS_CLAUDE_SETTINGS path"
fi
write_settings 'Edit|Write|NotebookEdit' '  ' "$CASE_DIR/cfg/settings.json"
cp "$CASE_DIR/cfg/settings.json" "$CASE_DIR/settings.before"
EXTRA_ENV="CLAUDE_CONFIG_DIR=$CASE_DIR/cfg"
run_install_default_location "$REPO"
expect_exit 0 "CLAUDE_CONFIG_DIR as the settings location exits 0"
expect_out_has "配置文件：$CASE_DIR/cfg/settings.json" "CLAUDE_CONFIG_DIR is honoured, as doctor.sh honours it"
expect_settings_at "$CASE_DIR/cfg/settings.json" "the settings file under CLAUDE_CONFIG_DIR is fixed" 'return now.hooks.PreToolUse[0].matcher === "Edit|Write|NotebookEdit|Bash"'

# 31. No backup, no change: when the backup directory cannot be made (the
# directory resists creating files), settings.json is left alone and the row is
# FAIL. The injection is scripts/testing/deny-grant.sh's deny_dir_write, so it
# is real on every platform: POSIX chmod enforces it, Windows gets an icacls
# deny ACE (chmod alone does not stop mkdir there, 票 #293); the probe inside
# denies nothing when the platform ignores the injection, and the case then
# SKIPs assertion-level with a reason (#212), like stage-route/stage-dispatch.
# Root writes anywhere, so the case is skipped there too.
new_case
make_repo "$CASE_DIR/repo" find-next
write_settings 'Edit|Write|NotebookEdit'
cp "$CASE_SETTINGS" "$CASE_DIR/settings.before"
if [ "$(id -u)" -eq 0 ]; then
  record PASS "a settings directory that cannot hold a backup exits 1" "(skipped: root writes anywhere)"
elif deny_dir_write "$CASE_CLAUDE"; then
  run_install "$REPO"
  expect_exit 1 "a settings directory that cannot hold a backup exits 1"
  expect_out_has '[FAIL] delegate-guard hook 的 PreToolUse matcher "Edit|Write|NotebookEdit" 缺 Bash，备份失败，未改' "the row says no backup could be made"
  expect_same_file "$CASE_SETTINGS" "$CASE_DIR/settings.before" "settings.json is left alone without a backup"
  grant_dir_write "$CASE_CLAUDE"
  expect_no_backups "nothing was made beside it"
else
  skip_case 'a settings directory that cannot hold a backup exits 1'
  skip_case 'the row says no backup could be made'
  skip_case 'settings.json is left alone without a backup'
  skip_case 'nothing was made beside it'
fi

# 32. Items the script cannot act on (fixture) each get a FAIL row saying why
# and do not stop the others: a wrong direction and an unknown check are
# errors, a tighten item without a known fix is unmet and left alone, and the
# well-formed item after them is still applied.
new_case
make_repo "$CASE_DIR/repo" find-next
cat > "$CASE_DIR/expectations.json" <<'JSON'
[
  {"id": "bad-direction", "direction": "both", "check": {"type": "preToolUseMatcher", "hook": "delegate-guard.js", "include": ["Bash"]}},
  {"id": "bad-check", "direction": "tighten", "check": {"type": "unknownCheck"}},
  {"id": "no-fix", "direction": "tighten", "check": {"type": "preToolUseMatcher", "hook": "delegate-guard.js", "include": ["Bash"]}, "fix": "remove-something"},
  {"id": "good", "direction": "tighten", "check": {"type": "preToolUseMatcher", "hook": "delegate-guard.js", "include": ["Bash"]}, "fix": "append-matcher-tools"}
]
JSON
write_settings 'Edit|Write'
cp "$CASE_SETTINGS" "$CASE_DIR/settings.before"
EXTRA_ENV="ISS_CONFIG_EXPECTATIONS_FILE=$CASE_DIR/expectations.json"
run_install "$REPO" --json
expect_exit 1 "unrecognised items leave the exit code at 1"
expect_json "each unrecognised item is its own FAIL row; the good one is applied" 'JSON.stringify(out.checks.filter(c => c.group === "config").map(c => c.level + ":" + c.status + ":" + c.name)) === JSON.stringify(["FAIL:error:bad-direction","FAIL:error:bad-check","FAIL:unmet:no-fix","PASS:tightened:good"])'
expect_json "the rows say why" 'out.checks[2].message.includes("无法识别：direction") && out.checks[3].message.includes("无法识别：未知的检查方式") && out.checks[4].message.includes("没有自动修正方法（未知的修正方式）") && out.checks[4].changed === false'
expect_settings "only the good item changed the file" 'orig.hooks.PreToolUse[0].matcher = "Edit|Write|Bash"; return deepEqual(orig, now)'
expect_backups 1 "one backup, for the one applied item"

# 33. An expectation list that cannot be read, or is not a JSON array, is a
# cannot-run condition: exit 2 before anything is made.
new_case
make_repo "$CASE_DIR/repo" find-next
EXTRA_ENV="ISS_CONFIG_EXPECTATIONS_FILE=$CASE_DIR/missing.json"
run_install "$REPO"
expect_exit 2 "an unreadable expectation list exits 2"
expect_err_has 'cannot read the expectation list' "an unreadable expectation list is named on stderr"
printf '{"id": "x"}\n' > "$CASE_DIR/expectations.json"
EXTRA_ENV="ISS_CONFIG_EXPECTATIONS_FILE=$CASE_DIR/expectations.json"
run_install "$REPO" --check
expect_exit 2 "an expectation list that is not an array exits 2"
expect_err_has 'not a JSON array' "an expectation list that is not an array is named on stderr"
if [ -e "$CASE_SKILLS" ] || [ -e "$CASE_CLAUDE" ]; then
  record FAIL "a bad expectation list makes nothing" "$(ls -la "$CASE_SKILLS" "$CASE_CLAUDE" 2>&1 | head -c 200)"
else
  record PASS "a bad expectation list makes nothing"
fi


# 34. The launcher segment (规格 #104 票 #109; 规格 #199 票 #205 moves it to a
# scratch main checkout): install, data, --check and a second install. The
# launchers land where ISS_BIN_DIR says, the data under ISS_LAUNCHER_DATA_DIR,
# and the flash settings carry the fixture checkout's hooks directory (the
# repository's copy has a placeholder instead).
new_case
make_launcher_repo "$CASE_DIR/repo"
run_install "$REPO" --json
expect_exit 0 "the launcher segment installs from a scratch main checkout"
for p in glm flash deepseek; do
  if [ -x "$CASE_BIN/claude-$p" ]; then record PASS "launcher segment: claude-$p is executable"; else record FAIL "launcher segment: claude-$p is executable" "$(ls -l "$CASE_BIN" 2>&1 | head -c 300)"; fi
done
for f in glm.env flash.env deepseek.env glm/settings.json glm/system-prompt.md flash/settings.json flash/system-prompt.md; do
  if [ -f "$CASE_LAUNCHER_DATA/$f" ]; then record PASS "launcher segment: $f is installed"; else record FAIL "launcher segment: $f is installed"; fi
done
if [ -e "$CASE_LAUNCHER_DATA/deepseek/settings.json" ]; then
  record FAIL "launcher segment: claude-deepseek injects no settings" "deepseek/settings.json exists"
else
  record PASS "launcher segment: claude-deepseek injects no settings"
fi
# The hook path inside the installed settings carries the spelling render_settings
# was handed: on Windows the environment value reaches node in a native form, so
# the check accepts the POSIX spelling this file holds alongside the two native
# ones (票 #267's three spellings; 票 #292).
HOOK_PATH_POSIX="$REPO/hooks/ask-sanitize.js"
HOOK_PATH_NATIVE="$(platform_native_path "$REPO")/hooks/ask-sanitize.js"
HOOK_PATH_WIN="$(platform_win_path "$REPO")/hooks/ask-sanitize.js"
if grep -Fq "$HOOK_PATH_POSIX" "$CASE_LAUNCHER_DATA/flash/settings.json" \
  || grep -Fq "$HOOK_PATH_NATIVE" "$CASE_LAUNCHER_DATA/flash/settings.json" \
  || grep -Fq "$HOOK_PATH_WIN" "$CASE_LAUNCHER_DATA/flash/settings.json"; then
  record PASS "launcher segment: the installed flash settings name this checkout's hook"
else
  record FAIL "launcher segment: the installed flash settings name this checkout's hook" "$(head -c 300 "$CASE_LAUNCHER_DATA/flash/settings.json")"
fi
if grep -Fq '@ISS_HOOKS_DIR@' "$CASE_LAUNCHER_DATA/flash/settings.json"; then
  record FAIL "launcher segment: no placeholder is left in the installed settings"
else
  record PASS "launcher segment: no placeholder is left in the installed settings"
fi
expect_json "launcher segment: one row per profile, then the PATH and openclaude rows" 'JSON.stringify(out.checks.filter(c => c.group === "launchers").map(c => c.status + ":" + c.name)) === JSON.stringify(["created:claude-glm","created:claude-flash","created:claude-deepseek","ok:launcher-path","ok:openclaude"])'
expect_json "launcher segment: its rows carry the bin and data directories" 'out.checks.filter(c => c.group === "launchers" && c.name.startsWith("claude-")).every(c => p(c.dir) === p(process.env.CASE_DIR + "/bin") && p(c.link) === p(process.env.CASE_DIR + "/bin/" + c.name) && p(c.target) === p(process.env.CASE_DIR + "/launcher-data/" + c.name.replace("claude-", "")))'
run_install "$REPO" --json
expect_exit 0 "a second install of the launchers exits 0"
expect_json "a second install of the launchers changes nothing" 'out.checks.filter(c => c.group === "launchers" && c.name.startsWith("claude-")).every(c => c.level === "PASS" && c.status === "ok" && c.changed === false) && out.summary.changed === 0'
run_install "$REPO" --check --json
expect_exit 0 "--check on the installed launchers exits 0"
expect_json "--check reports every launcher row as PASS ok" 'out.mode === "check" && out.checks.filter(c => c.group === "launchers").every(c => c.level === "PASS" && c.status === "ok") && out.summary.changed === 0 && out.summary.drift === 0'

# 35. --check with the launchers not installed writes nothing: the rows are
# FAIL missing and the bin and data directories do not appear.
new_case
make_launcher_repo "$CASE_DIR/repo"
rm -f "$CASE_BIN/openclaude"
tiny_path
run_install "$REPO" --check --json
expect_exit 1 "--check with the launchers missing exits 1"
expect_json "--check reports each missing launcher and the missing shim" 'JSON.stringify(out.checks.filter(c => c.group === "launchers").map(c => c.level + ":" + c.status + ":" + c.name)) === JSON.stringify(["FAIL:missing:claude-glm","FAIL:missing:claude-flash","FAIL:missing:claude-deepseek","PASS:ok:launcher-path","FAIL:missing:openclaude"])'
if [ -e "$CASE_BIN/claude-glm" ] || [ -e "$CASE_LAUNCHER_DATA" ]; then
  record FAIL "--check with the launchers missing creates nothing" "$(ls -la "$CASE_BIN" "$CASE_LAUNCHER_DATA" 2>&1 | head -c 300)"
else
  record PASS "--check with the launchers missing creates nothing"
fi

# 36. Windows (a fake uname): the launchers come with .cmd shims beside the bash
# files, and openclaude gets one too.
new_case
fake_uname MINGW64_NT-10.0-19045
make_launcher_repo "$CASE_DIR/repo"
# new_case seeds the openclaude .cmd on a Windows host (a complete prior install);
# this case tests that the installer writes it, so drop the seed and let it run.
rm -f "$CASE_BIN/openclaude.cmd"
run_install "$REPO" --json
expect_json "Windows: the launcher rows are created all the same" 'out.windows === true && out.checks.filter(c => c.group === "launchers" && c.name.startsWith("claude-")).every(c => c.status === "created" && c.changed === true)'
for p in glm flash deepseek; do
  if [ -f "$CASE_BIN/claude-$p.cmd" ]; then record PASS "Windows: claude-$p.cmd is generated"; else record FAIL "Windows: claude-$p.cmd is generated" "$(ls -l "$CASE_BIN" 2>&1 | head -c 300)"; fi
done
if [ -f "$CASE_BIN/openclaude.cmd" ]; then record PASS "Windows: openclaude.cmd is generated"; else record FAIL "Windows: openclaude.cmd is generated"; fi
# The shim calls the bash resolved at install time, as cmd.exe spells it, not a
# bare `bash` it would have to find on PATH. Mirrors install.sh's win_path: the
# machine's bash, cygpath -w on Windows, unchanged elsewhere.
EXPECTED_BASH=$(command -v bash)
# The shim's bash is spelled the way install.sh spells it, through the same
# platform helper (platform_win_path: cygpath -w on Windows, unchanged
# elsewhere), rather than a second cygpath rule here (票 #266).
EXPECTED_BASH=$(platform_win_path "$EXPECTED_BASH")
if grep -Fq "\"$EXPECTED_BASH\" \"%~dp0claude-glm\" %*" "$CASE_BIN/claude-glm.cmd" && grep -Fq "\"$EXPECTED_BASH\" \"%~dp0claude-flash\" %*" "$CASE_BIN/openclaude.cmd"; then
  record PASS "Windows: the .cmd shims call the resolved bash and the launcher beside them"
else
  record FAIL "Windows: the .cmd shims call the resolved bash and the launcher beside them" "$(cat "$CASE_BIN/claude-glm.cmd" "$CASE_BIN/openclaude.cmd" 2>&1 | head -c 300)"
fi
# MSYS2's bash rewrites arguments that look like POSIX paths ("/find-next" turns
# into a Git-install path). The shims turn that off before calling bash.
if grep -Fq 'set "MSYS_NO_PATHCONV=1"' "$CASE_BIN/claude-glm.cmd" \
  && grep -Fq 'set "MSYS2_ARG_CONV_EXCL=*"' "$CASE_BIN/claude-glm.cmd" \
  && grep -Fq 'set "MSYS_NO_PATHCONV=1"' "$CASE_BIN/openclaude.cmd" \
  && grep -Fq 'set "MSYS2_ARG_CONV_EXCL=*"' "$CASE_BIN/openclaude.cmd"; then
  record PASS "Windows: the .cmd shims disable MSYS path conversion"
else
  record FAIL "Windows: the .cmd shims disable MSYS path conversion" "$(cat "$CASE_BIN/claude-glm.cmd" "$CASE_BIN/openclaude.cmd" 2>&1 | head -c 300)"
fi

# 37. openclaude, three situations. Absent everywhere: the shim is installed,
# carrying the marker and pointing at claude-flash. Ours already: in place, no
# change. Somebody else's: never touched, WARN, and the way to fix it is Orca's
# command override.
new_case
make_launcher_repo "$CASE_DIR/repo"
rm -f "$CASE_BIN/openclaude"
tiny_path
run_install "$REPO" --json
expect_exit 0 "no openclaude anywhere: the install exits 0"
expect_json "no openclaude anywhere: the shim is created" 'out.checks.find(c => c.name === "openclaude").status === "created" && out.checks.find(c => c.name === "openclaude").level === "PASS"'
if grep -Fq 'installed by implement-spec-split' "$CASE_BIN/openclaude" && grep -Fq 'exec claude-flash "$@"' "$CASE_BIN/openclaude"; then
  record PASS "no openclaude anywhere: the shim carries the marker and runs claude-flash"
else
  record FAIL "no openclaude anywhere: the shim carries the marker and runs claude-flash" "$(cat "$CASE_BIN/openclaude" 2>&1 | head -c 300)"
fi

new_case
make_launcher_repo "$CASE_DIR/repo"
run_install "$REPO" --json
expect_exit 0 "our openclaude already in place: exit 0"
expect_json "our openclaude already in place: no change" 'out.checks.find(c => c.name === "openclaude").status === "ok" && out.checks.find(c => c.name === "openclaude").changed === false'

new_case
make_launcher_repo "$CASE_DIR/repo"
printf '#!/usr/bin/env bash\nexec somebody-elses-claude "$@"\n' > "$CASE_BIN/openclaude"
chmod +x "$CASE_BIN/openclaude"
cp "$CASE_BIN/openclaude" "$CASE_DIR/openclaude.before"
run_install "$REPO" --json
expect_exit 1 "somebody else's openclaude: exit 1"
expect_json "somebody else's openclaude: WARN conflict, nothing changed" 'out.checks.find(c => c.name === "openclaude").level === "WARN" && out.checks.find(c => c.name === "openclaude").status === "conflict" && out.checks.find(c => c.name === "openclaude").changed === false'
expect_out_has 'Orca 设置 → Agents → OpenClaude 的命令覆盖' "somebody else's openclaude: the hint gives Orca's command override"
if cmp -s "$CASE_BIN/openclaude" "$CASE_DIR/openclaude.before"; then
  record PASS "somebody else's openclaude: the file is left alone"
else
  record FAIL "somebody else's openclaude: the file is left alone" "$(cat "$CASE_BIN/openclaude")"
fi

# 38. A launcher that is not ours is never overwritten either: WARN, the file
# stays as it is, and a checkout with no launchers/ has no launcher rows at all.
new_case
make_repo "$CASE_DIR/repo" find-next
run_install "$REPO" --json
expect_json "a checkout without launchers/ has no launcher rows" 'out.checks.every(c => c.group === "skills") && !out.checks.some(c => c.group === "launchers")'

new_case
make_launcher_repo "$CASE_DIR/repo"
printf '#!/usr/bin/env bash\nexec my-own-glm "$@"\n' > "$CASE_BIN/claude-glm"
chmod +x "$CASE_BIN/claude-glm"
cp "$CASE_BIN/claude-glm" "$CASE_DIR/claude-glm.before"
run_install "$REPO" --json
expect_exit 1 "a foreign claude-glm: exit 1"
expect_json "a foreign claude-glm: WARN conflict, the other two still installed" 'JSON.stringify(out.checks.filter(c => c.group === "launchers").map(c => c.level + ":" + c.status + ":" + c.name)) === JSON.stringify(["WARN:conflict:claude-glm","PASS:created:claude-flash","PASS:created:claude-deepseek","PASS:ok:launcher-path","PASS:ok:openclaude"])'
if cmp -s "$CASE_BIN/claude-glm" "$CASE_DIR/claude-glm.before"; then
  record PASS "a foreign claude-glm is left alone"
else
  record FAIL "a foreign claude-glm is left alone" "$(cat "$CASE_BIN/claude-glm")"
fi

# 39. keeper (规格 #104 票 #111), macOS: ./install.sh --keeper leaves a per-user
# launchd plist under ~/Library/LaunchAgents whose Label carries no author name
# and whose command is this checkout's scripts/keeper.sh --once every 10
# minutes; launchctl bootstraps it. A second run changes nothing and does not
# call launchctl again (idempotent); --check only reports; --check on an absent
# plist is FAIL; --keeper --uninstall boots it out, removes the plist and is
# itself idempotent.
new_case
fake_uname Darwin
fake_launchctl
make_repo "$CASE_DIR/repo"
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
KEEPER_LABEL=io.github.implement-spec-split.keeper
KEEPER_PLIST=$CASE_HOME/Library/LaunchAgents/$KEEPER_LABEL.plist
run_install "$REPO" --keeper --json
expect_exit 0 "keeper (macOS): the install exits 0"
expect_json "keeper (macOS): one keeper row, created" 'out.checks.filter(c => c.group === "keeper").length === 1 && out.checks.find(c => c.group === "keeper").status === "created" && out.checks.find(c => c.group === "keeper").changed === true && out.checks.find(c => c.group === "keeper").level === "PASS"'
expect_json "keeper (macOS): the row names the plist and the keeper script" 'p(out.checks.find(c => c.group === "keeper").link) === p(process.env.CASE_DIR + "/home/Library/LaunchAgents/io.github.implement-spec-split.keeper.plist") && p(out.checks.find(c => c.group === "keeper").target) === p("'"$REPO"'/scripts/keeper.sh")'
if [ -f "$KEEPER_PLIST" ]; then record PASS "keeper (macOS): the plist is written"; else record FAIL "keeper (macOS): the plist is written"; fi
expect_file_has "$KEEPER_PLIST" "<string>$KEEPER_LABEL</string>" "keeper (macOS): the Label carries no author name"
expect_file_has "$KEEPER_PLIST" '<key>StartInterval</key>' "keeper (macOS): the plist sets StartInterval"
expect_file_has "$KEEPER_PLIST" '<integer>600</integer>' "keeper (macOS): the keeper runs every 10 minutes"
expect_file_has "$KEEPER_PLIST" "<string>$REPO/scripts/keeper.sh</string>" "keeper (macOS): the command points at this checkout's keeper"
expect_file_has "$KEEPER_PLIST" '<string>--once</string>' "keeper (macOS): the command runs one round with --once"
expect_file_has "$KEEPER_PLIST" '<key>RunAtLoad</key>' "keeper (macOS): the job runs at load"
expect_scheduler_call launchctl 1 "bootstrap gui/$(id -u) $KEEPER_PLIST" "keeper (macOS): launchctl bootstraps the plist"
KEEPER_CALLS=$(scheduler_calls launchctl)
run_install "$REPO" --keeper --json
skip_on_windows 'a repeat fake-Darwin install cannot be idempotent here: Git Bash ln -s copies a directory instead of symlinking it, so the copy reads back as a real directory (票 #212 判据一)' || expect_exit 0 "keeper (macOS): a second install exits 0"
expect_json "keeper (macOS): a second install changes nothing" 'out.checks.find(c => c.group === "keeper").status === "ok" && out.checks.find(c => c.group === "keeper").changed === false'
if [ "$(scheduler_calls launchctl)" = "$KEEPER_CALLS" ]; then
  record PASS "keeper (macOS): a second install calls launchctl not at all"
else
  record FAIL "keeper (macOS): a second install calls launchctl not at all" "$(tr '\n' '|' < "$CASE_DIR/launchctl.log" | head -c 400)"
fi
run_install "$REPO" --keeper --check --json
skip_on_windows 'a repeat fake-Darwin install cannot be idempotent here: Git Bash ln -s copies a directory instead of symlinking it, so the copy reads back as a real directory (票 #212 判据一)' || expect_exit 0 "keeper (macOS): --check on an installed keeper exits 0"
expect_json "keeper (macOS): --check reports the keeper as in place" 'out.mode === "check" && out.checks.find(c => c.group === "keeper").status === "ok" && out.checks.find(c => c.group === "keeper").changed === false'
run_install "$REPO" --keeper --uninstall --check --json
expect_exit 1 "keeper (macOS): --check --uninstall on an installed keeper exits 1"
expect_json "keeper (macOS): --check --uninstall only reports the installed keeper" 'out.checks.find(c => c.group === "keeper").status === "installed" && out.checks.find(c => c.group === "keeper").level === "FAIL" && out.checks.find(c => c.group === "keeper").changed === false'
if [ -f "$KEEPER_PLIST" ]; then record PASS "keeper (macOS): --check --uninstall leaves the plist alone"; else record FAIL "keeper (macOS): --check --uninstall leaves the plist alone"; fi
rm -f "$KEEPER_PLIST"
run_install "$REPO" --keeper --check --json
expect_exit 1 "keeper (macOS): --check with the plist removed exits 1"
expect_json "keeper (macOS): --check reports the missing plist as FAIL" 'out.checks.find(c => c.group === "keeper").status === "missing" && out.checks.find(c => c.group === "keeper").level === "FAIL" && out.checks.find(c => c.group === "keeper").changed === false'
if [ -e "$KEEPER_PLIST" ]; then record FAIL "keeper (macOS): --check writes no plist"; else record PASS "keeper (macOS): --check writes no plist"; fi
run_install "$REPO" --keeper
skip_on_windows 'a repeat fake-Darwin install cannot be idempotent here: Git Bash ln -s copies a directory instead of symlinking it, so the copy reads back as a real directory (票 #212 判据一)' || expect_exit 0 "keeper (macOS): the install puts the plist back"
expect_out_has '[PASS] keeper 已安装' "keeper (macOS): the human output names the installed keeper"
KEEPER_BOOTOUTS=$(scheduler_count launchctl "bootout gui/$(id -u)/$KEEPER_LABEL")
run_install "$REPO" --keeper --uninstall --json
skip_on_windows 'a repeat fake-Darwin install cannot be idempotent here: Git Bash ln -s copies a directory instead of symlinking it, so the copy reads back as a real directory (票 #212 判据一)' || expect_exit 0 "keeper (macOS): uninstall exits 0"
expect_json "keeper (macOS): uninstall removes the plist" 'out.checks.find(c => c.group === "keeper").status === "removed" && out.checks.find(c => c.group === "keeper").changed === true && out.checks.find(c => c.group === "keeper").level === "PASS"'
if [ -e "$KEEPER_PLIST" ]; then record FAIL "keeper (macOS): uninstall removes the plist file"; else record PASS "keeper (macOS): uninstall removes the plist file"; fi
if [ "$(scheduler_count launchctl "bootout gui/$(id -u)/$KEEPER_LABEL")" -eq $((KEEPER_BOOTOUTS + 1)) ]; then
  record PASS "keeper (macOS): uninstall boots the job out once more"
else
  record FAIL "keeper (macOS): uninstall boots the job out once more" "$(tr '\n' '|' < "$CASE_DIR/launchctl.log" | head -c 400)"
fi
KEEPER_CALLS=$(scheduler_calls launchctl)
run_install "$REPO" --keeper --uninstall --json
skip_on_windows 'a repeat fake-Darwin install cannot be idempotent here: Git Bash ln -s copies a directory instead of symlinking it, so the copy reads back as a real directory (票 #212 判据一)' || expect_exit 0 "keeper (macOS): a second uninstall exits 0"
expect_json "keeper (macOS): a second uninstall changes nothing" 'out.checks.find(c => c.group === "keeper").status === "ok" && out.checks.find(c => c.group === "keeper").changed === false'
if [ "$(scheduler_calls launchctl)" = "$KEEPER_CALLS" ]; then
  record PASS "keeper (macOS): a second uninstall calls launchctl not at all"
else
  record FAIL "keeper (macOS): a second uninstall calls launchctl not at all" "$(tr '\n' '|' < "$CASE_DIR/launchctl.log" | head -c 400)"
fi

# 40. keeper, Windows (a fake uname): a per-user scheduled task through
# schtasks, every 10 minutes, running this checkout's keeper through Git Bash.
# Install, idempotence and uninstall the same way.
new_case
fake_uname MINGW64_NT-10.0-19045
fake_junction_tools
fake_schtasks
make_repo "$CASE_DIR/repo"
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
KEEPER_LABEL=io.github.implement-spec-split.keeper
KEEPER_TASK=$CASE_DIR/tasks/$KEEPER_LABEL
run_install "$REPO" --keeper --json
expect_exit 0 "keeper (Windows): the install exits 0"
expect_json "keeper (Windows): one keeper row, created" 'out.windows === true && out.checks.filter(c => c.group === "keeper").length === 1 && out.checks.find(c => c.group === "keeper").status === "created" && out.checks.find(c => c.group === "keeper").changed === true'
expect_scheduler_call schtasks 1 "/Create /SC MINUTE /MO 10 /TN $KEEPER_LABEL" "keeper (Windows): schtasks creates a task every 10 minutes"
expect_scheduler_call schtasks 1 '/F' "keeper (Windows): creation overwrites an existing task with /F"
if [ -f "$KEEPER_TASK" ]; then record PASS "keeper (Windows): the task is recorded"; else record FAIL "keeper (Windows): the task is recorded"; fi
expect_file_has "$KEEPER_TASK" "$(platform_win_path "$REPO/scripts/keeper.sh")" "keeper (Windows): the task runs this checkout's keeper"
expect_file_has "$KEEPER_TASK" '--once' "keeper (Windows): the task runs one round with --once"
KEEPER_CREATES=$(scheduler_count schtasks '/Create')
run_install "$REPO" --keeper --json
expect_exit 0 "keeper (Windows): a second install exits 0"
expect_json "keeper (Windows): a second install changes nothing" 'out.checks.find(c => c.group === "keeper").status === "ok" && out.checks.find(c => c.group === "keeper").changed === false'
if [ "$(scheduler_count schtasks '/Create')" = "$KEEPER_CREATES" ]; then
  record PASS "keeper (Windows): a second install does not recreate the task"
else
  record FAIL "keeper (Windows): a second install does not recreate the task" "$(tr '\n' '|' < "$CASE_DIR/schtasks.log" | head -c 400)"
fi
run_install "$REPO" --keeper --check --json
expect_exit 0 "keeper (Windows): --check on an installed keeper exits 0"
expect_json "keeper (Windows): --check reports the keeper as in place" 'out.checks.find(c => c.group === "keeper").status === "ok"'
# Spec 2 (规格 #197 拍板修复): the Windows side gets the same --uninstall --check
# exemption the macOS case (39) has -- it only reports the installed task.
run_install "$REPO" --keeper --uninstall --check --json
expect_exit 1 "keeper (Windows): --check --uninstall on an installed keeper exits 1"
expect_json "keeper (Windows): --check --uninstall only reports the installed keeper" 'out.windows === true && out.mode === "check" && out.checks.find(c => c.group === "keeper").status === "installed" && out.checks.find(c => c.group === "keeper").level === "FAIL" && out.checks.find(c => c.group === "keeper").changed === false'
if [ -f "$KEEPER_TASK" ]; then
  record PASS "keeper (Windows): --check --uninstall leaves the task alone"
else
  record FAIL "keeper (Windows): --check --uninstall leaves the task alone"
fi
run_install "$REPO" --keeper --uninstall --json
expect_exit 0 "keeper (Windows): uninstall exits 0"
expect_json "keeper (Windows): uninstall removes the task" 'out.checks.find(c => c.group === "keeper").status === "removed" && out.checks.find(c => c.group === "keeper").changed === true'
expect_scheduler_call schtasks 1 "/Delete /TN $KEEPER_LABEL /F" "keeper (Windows): uninstall deletes the task with /F"
if [ -f "$KEEPER_TASK" ]; then record FAIL "keeper (Windows): uninstall removes the task file"; else record PASS "keeper (Windows): uninstall removes the task file"; fi
KEEPER_DELETES=$(scheduler_count schtasks '/Delete')
run_install "$REPO" --keeper --uninstall --json
expect_exit 0 "keeper (Windows): a second uninstall exits 0"
expect_json "keeper (Windows): a second uninstall changes nothing" 'out.checks.find(c => c.group === "keeper").status === "ok" && out.checks.find(c => c.group === "keeper").changed === false'
if [ "$(scheduler_count schtasks '/Delete')" = "$KEEPER_DELETES" ]; then
  record PASS "keeper (Windows): a second uninstall deletes nothing"
else
  record FAIL "keeper (Windows): a second uninstall deletes nothing" "$(tr '\n' '|' < "$CASE_DIR/schtasks.log" | head -c 400)"
fi

# 41. Without --keeper nothing changes: no keeper row, no plist, no launchctl
# call -- the install is the one it was before the ticket.
new_case
fake_uname Darwin
fake_launchctl
make_repo "$CASE_DIR/repo"
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
run_install "$REPO" --json
expect_exit 0 "without --keeper: the install exits 0"
expect_json "without --keeper: no keeper row at all" '!out.checks.some(c => c.group === "keeper")'
if [ -e "$CASE_HOME/Library/LaunchAgents/io.github.implement-spec-split.keeper.plist" ]; then
  record FAIL "without --keeper: no plist is written"
else
  record PASS "without --keeper: no plist is written"
fi
if [ "$(scheduler_calls launchctl)" -eq 0 ]; then
  record PASS "without --keeper: launchctl is not called"
else
  record FAIL "without --keeper: launchctl is not called" "$(tr '\n' '|' < "$CASE_DIR/launchctl.log" | head -c 300)"
fi

# 42. keeper on a platform the install cannot schedule (Linux): one WARN saying
# so, exit 1, nothing written; and --uninstall without --keeper is a usage
# error (64).
new_case
fake_uname Linux
make_repo "$CASE_DIR/repo"
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
run_install "$REPO" --keeper --json
expect_exit 1 "keeper on Linux: the install exits 1"
expect_json "keeper on Linux: one WARN row saying the platform has no schedule" 'out.checks.find(c => c.group === "keeper").level === "WARN" && out.checks.find(c => c.group === "keeper").changed === false && out.checks.find(c => c.group === "keeper").message.includes("macOS")'
run_install "$REPO" --uninstall
expect_exit 64 "keeper: --uninstall without --keeper exits 64"
expect_err_has 'usage' "keeper: --uninstall without --keeper prints a usage line"

# 43. install.sh --keeper on a linked worktree (规格 #197 票 #200): the schedule
# would point at a keeper script the worktree's removal deletes, so install and
# uninstall are both refused with exit 2 and sent to the main checkout, without
# writing a plist or calling launchctl. --json is not read-only and is refused
# too; the --check forms only report and are exempt.
new_case
fake_uname Darwin
fake_launchctl
make_repo "$CASE_DIR/repo"
LINKED=$CASE_DIR/linked
git -C "$REPO" -c core.hooksPath=/dev/null worktree add -q "$LINKED" -b keeper-linked
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
KEEPER_LABEL=io.github.implement-spec-split.keeper
KEEPER_PLIST=$CASE_HOME/Library/LaunchAgents/$KEEPER_LABEL.plist
BEFORE=$(snap_writes)
run_install "$LINKED" --keeper --json
expect_exit 2 "keeper (linked worktree): the install is refused with exit 2"
expect_err_lines 1 "keeper (linked worktree): the refusal is exactly one line on stderr"
expect_err_has '主 checkout' "keeper (linked worktree): the refusal names the main checkout"
expect_err_has "\"$REPO/install.sh\" --keeper" "keeper (linked worktree): the refusal gives the main-checkout install command"
expect_err_has '--allow-worktree 仅 owner 可传、代理不得传（--keeper 不认该旗标）' "keeper (linked worktree): the refusal says --keeper ignores the owner-only flag"
expect_refused_run "keeper (linked worktree)" "install --json" launchctl "$KEEPER_PLIST" plist
run_install "$LINKED" --keeper
expect_exit 2 "keeper (linked worktree): a plain --keeper is refused with exit 2"
expect_err_lines 1 "keeper (linked worktree): a plain --keeper's refusal is exactly one line"
expect_err_has '主 checkout' "keeper (linked worktree): a plain --keeper's refusal names the main checkout"
expect_err_has "\"$REPO/install.sh\" --keeper" "keeper (linked worktree): a plain --keeper's refusal gives the main-checkout install command"
expect_refused_run "keeper (linked worktree)" install launchctl "$KEEPER_PLIST" plist
run_install "$LINKED" --keeper --uninstall --json
expect_exit 2 "keeper (linked worktree): the uninstall is refused with exit 2"
expect_err_lines 1 "keeper (linked worktree): the uninstall refusal is exactly one line"
expect_err_has "\"$REPO/install.sh\" --keeper --uninstall" "keeper (linked worktree): the refusal gives the main-checkout uninstall command"
expect_refused_run "keeper (linked worktree)" "uninstall --json" launchctl "$KEEPER_PLIST" plist
run_install "$LINKED" --keeper --uninstall
expect_exit 2 "keeper (linked worktree): a plain --keeper --uninstall is refused with exit 2"
expect_err_lines 1 "keeper (linked worktree): a plain uninstall's refusal is exactly one line"
expect_err_has "\"$REPO/install.sh\" --keeper --uninstall" "keeper (linked worktree): a plain uninstall's refusal gives the main-checkout uninstall command"
expect_refused_run "keeper (linked worktree)" uninstall launchctl "$KEEPER_PLIST" plist
# The read-only forms are exempt: they report and write nothing.
run_install "$LINKED" --keeper --check --json
expect_exit 1 "keeper (linked worktree): --keeper --check --json only reports (exit 1, plist missing)"
expect_json "keeper (linked worktree): --keeper --check --json reports the missing keeper" 'out.mode === "check" && out.checks.find(c => c.group === "keeper").status === "missing" && out.checks.find(c => c.group === "keeper").changed === false'
run_install "$LINKED" --keeper --check
expect_exit 1 "keeper (linked worktree): --keeper --check only reports (exit 1, plist missing)"
expect_out_has 'keeper' "keeper (linked worktree): --keeper --check still prints the keeper row"
run_install "$LINKED" --keeper --uninstall --check --json
# Not refused (that would be 2): exit 1 is the other, still-uninstalled segments
# drifting on a bare scratch checkout, while the keeper row below is "ok".
expect_exit 1 "keeper (linked worktree): --keeper --uninstall --check --json only reports (not refused)"
expect_json "keeper (linked worktree): --keeper --uninstall --check --json reports not installed" 'out.mode === "check" && out.checks.find(c => c.group === "keeper").status === "ok"'
if [ "$(scheduler_calls launchctl)" -eq 0 ]; then
  record PASS "keeper (linked worktree): the refusal and the --check forms call launchctl not at all"
else
  record FAIL "keeper (linked worktree): the refusal and the --check forms call launchctl not at all" "$(tr '\n' '|' < "$CASE_DIR/launchctl.log" | head -c 300)"
fi
AFTER=$(snap_writes)
if [ "$AFTER" = "$BEFORE" ]; then
  record PASS "keeper (linked worktree): a refused run and the --check forms touch no skill link, settings or launcher"
else
  record FAIL "keeper (linked worktree): a refused run and the --check forms touch no skill link, settings or launcher" "$(printf '%s\n---\n%s\n' "$BEFORE" "$AFTER" | head -c 600 | tr '\n' '|')"
fi

# 43b. A detached HEAD is a third refusal condition (规格 #199 票 #205), read
# through real git: on the scratch main checkout `git checkout --detach` then
# --keeper, --keeper --uninstall and --keeper --json are refused with exit 2
# before anything is written (this reverses what 票 #200 asserted: a detached
# main checkout used to install); a checkout on a branch other than main is
# refused the same way; on a linked worktree the same detach still leaves
# --git-dir and --git-common-dir apart, so the linked-worktree wording answers
# first and --keeper stays refused.
new_case
fake_uname Darwin
fake_launchctl
make_repo "$CASE_DIR/repo"
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
KEEPER_LABEL=io.github.implement-spec-split.keeper
KEEPER_PLIST=$CASE_HOME/Library/LaunchAgents/$KEEPER_LABEL.plist
BEFORE=$(snap_writes)
git -C "$REPO" -c core.hooksPath=/dev/null checkout -q -b keeper-non-main
run_install "$REPO" --keeper --json
expect_exit 2 "keeper (non-main main checkout): the install is refused with exit 2"
expect_err_lines 1 "keeper (non-main main checkout): the refusal is exactly one line on stderr"
expect_err_has '不在 main 分支上' "keeper (non-main main checkout): the refusal names the reason"
expect_err_has "git -C \"$REPO\" switch main && bash \"$REPO/install.sh\" --keeper" "keeper (non-main main checkout): the refusal first switches back to main, then gives the install command"
expect_refused_run "keeper (non-main main checkout)" "install --json" launchctl "$KEEPER_PLIST" plist
run_install "$REPO" --keeper --uninstall
expect_exit 2 "keeper (non-main main checkout): the uninstall is refused with exit 2"
expect_err_lines 1 "keeper (non-main main checkout): the uninstall refusal is exactly one line"
expect_err_has "git -C \"$REPO\" switch main && bash \"$REPO/install.sh\" --keeper --uninstall" "keeper (non-main main checkout): the uninstall refusal first switches back to main, then gives the uninstall command"
git -C "$REPO" -c core.hooksPath=/dev/null checkout -q --detach
run_install "$REPO" --keeper --json
expect_exit 2 "keeper (detached main checkout): the install is refused with exit 2"
expect_err_lines 1 "keeper (detached main checkout): the refusal is exactly one line on stderr"
expect_err_has 'detached HEAD' "keeper (detached main checkout): the refusal names the reason"
expect_err_has "git -C \"$REPO\" switch main && bash \"$REPO/install.sh\" --keeper" "keeper (detached main checkout): the refusal first switches back to main, then gives the install command"
expect_refused_run "keeper (detached main checkout)" "install --json" launchctl "$KEEPER_PLIST" plist
run_install "$REPO" --keeper --uninstall --json
expect_exit 2 "keeper (detached main checkout): the uninstall is refused with exit 2"
expect_err_lines 1 "keeper (detached main checkout): the uninstall refusal is exactly one line"
expect_err_has "git -C \"$REPO\" switch main && bash \"$REPO/install.sh\" --keeper --uninstall" "keeper (detached main checkout): the uninstall refusal first switches back to main, then gives the uninstall command"
run_install "$REPO" --keeper
expect_exit 2 "keeper (detached main checkout): a plain --keeper is refused with exit 2"
expect_err_lines 1 "keeper (detached main checkout): a plain --keeper's refusal is exactly one line"
LINKED=$CASE_DIR/linked
git -C "$REPO" -c core.hooksPath=/dev/null worktree add -q "$LINKED" -b keeper-detached
git -C "$LINKED" -c core.hooksPath=/dev/null checkout -q --detach
run_install "$LINKED" --keeper
expect_exit 2 "keeper (detached linked worktree): the install is still refused"
expect_err_lines 1 "keeper (detached linked worktree): the refusal is exactly one line on stderr"
expect_err_has 'linked worktree' "keeper (detached linked worktree): the linked-worktree reason answers first"
expect_err_has "\"$REPO/install.sh\" --keeper" "keeper (detached linked worktree): the refusal gives the main-checkout install command"
AFTER=$(snap_writes)
if [ "$AFTER" = "$BEFORE" ]; then
  record PASS "keeper (non-main and detached main checkout): a refused run touches no skill link, settings or launcher"
else
  record FAIL "keeper (non-main and detached main checkout): a refused run touches no skill link, settings or launcher" "$(printf '%s\n---\n%s\n' "$BEFORE" "$AFTER" | head -c 600 | tr '\n' '|')"
fi

# 43c. The three-condition guard on the ordinary install (规格 #199 票 #205):
# a linked worktree, a checkout off main and a detached HEAD are refused with
# exit 2 before anything is written, for a plain run and for --json alone
# (--json is not read-only). The one-line stderr names the reason, the main
# checkout's install command and the owner-only escape hatch; stdout carries no
# JSON, no scheduler is called, and no skill link, settings file or launcher
# appears.
new_case
fake_launchctl
make_repo "$CASE_DIR/repo" find-next
LINKED=$CASE_DIR/linked
git -C "$REPO" -c core.hooksPath=/dev/null worktree add -q "$LINKED" -b guard-linked
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
BEFORE=$(snap_writes)
run_install "$LINKED" --json
expect_exit 2 "guard (linked worktree): --json alone is refused with exit 2"
expect_err_lines 1 "guard (linked worktree): the refusal is exactly one line on stderr"
expect_err_has 'linked worktree' "guard (linked worktree): stderr names the reason"
expect_err_has "\"$REPO/install.sh\"" "guard (linked worktree): stderr gives the main checkout's install command"
expect_err_has '--allow-worktree 仅 owner 可传、代理不得传' "guard (linked worktree): stderr gives the owner-only escape hatch"
expect_refused_run "guard (linked worktree)" "install --json" launchctl "$CASE_SKILLS" skills
run_install "$LINKED"
expect_exit 2 "guard (linked worktree): a plain install is refused with exit 2"
expect_err_lines 1 "guard (linked worktree): a plain install's refusal is exactly one line"
expect_err_has 'linked worktree' "guard (linked worktree): a plain install's stderr names the reason"
expect_refused_run "guard (linked worktree)" install launchctl "$CASE_SKILLS" skills
git -C "$REPO" -c core.hooksPath=/dev/null checkout -q -b guard-non-main
run_install "$REPO" --json
expect_exit 2 "guard (non-main main checkout): the install is refused with exit 2"
expect_err_lines 1 "guard (non-main main checkout): the refusal is exactly one line on stderr"
expect_err_has '不在 main 分支上' "guard (non-main main checkout): stderr names the reason"
expect_err_has "git -C \"$REPO\" switch main && bash \"$REPO/install.sh\"" "guard (non-main main checkout): stderr first switches back to main, then gives the install command"
expect_refused_run "guard (non-main main checkout)" "install --json" launchctl "$CASE_SKILLS" skills
run_install "$REPO"
expect_exit 2 "guard (non-main main checkout): a plain install is refused with exit 2"
expect_err_lines 1 "guard (non-main main checkout): a plain install's refusal is exactly one line"
git -C "$REPO" -c core.hooksPath=/dev/null checkout -q --detach
run_install "$REPO"
expect_exit 2 "guard (detached main checkout): the install is refused with exit 2"
expect_err_lines 1 "guard (detached main checkout): the refusal is exactly one line on stderr"
expect_err_has 'detached HEAD' "guard (detached main checkout): stderr names the reason"
expect_err_has "git -C \"$REPO\" switch main && bash \"$REPO/install.sh\"" "guard (detached main checkout): stderr first switches back to main, then gives the install command"
expect_refused_run "guard (detached main checkout)" install launchctl "$CASE_SKILLS" skills
run_install "$REPO" --json
expect_exit 2 "guard (detached main checkout): --json alone is refused with exit 2"
expect_err_lines 1 "guard (detached main checkout): a --json refusal is exactly one line"
AFTER=$(snap_writes)
if [ "$AFTER" = "$BEFORE" ]; then
  record PASS "guard: the refused runs touch no skill link, settings or launcher"
else
  record FAIL "guard: the refused runs touch no skill link, settings or launcher" "$(printf '%s\n---\n%s\n' "$BEFORE" "$AFTER" | head -c 600 | tr '\n' '|')"
fi

# 43d. --allow-worktree is the owner-only escape hatch of the ordinary install:
# from a linked worktree, from a checkout off main and from a detached HEAD the
# install goes through and every link points into that checkout. The keeper never
# reads the flag: --keeper --allow-worktree from any of the three is still
# refused with exit 2 and writes nothing (the linked-worktree refusal is checked
# against a full snap_writes snapshot -- skills, settings, launchers -- 规格 #199
# 审查 round 1 测试空缺).
new_case
fake_launchctl
make_repo "$CASE_DIR/repo" find-next
LINKED=$CASE_DIR/linked
git -C "$REPO" -c core.hooksPath=/dev/null worktree add -q "$LINKED" -b escape-linked
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
KEEPER_LABEL=io.github.implement-spec-split.keeper
KEEPER_PLIST=$CASE_HOME/Library/LaunchAgents/$KEEPER_LABEL.plist
run_install "$LINKED" --allow-worktree --json
expect_exit 0 "--allow-worktree: a linked-worktree install exits 0"
expect_json "--allow-worktree: the checkout the script runs from is reported as the linked worktree" 'p(out.mainCheckout) === p(process.env.CASE_DIR + "/linked") && out.checks.filter(c => c.group === "skills").every(c => p(c.target).startsWith(p(process.env.CASE_DIR + "/linked")))'
expect_link "$CASE_SKILLS/find-next" "$LINKED/find-next" "--allow-worktree: the find-next link points into the linked worktree"
expect_link "$CASE_SKILLS/implement-spec-split" "$LINKED" "--allow-worktree: the root link points into the linked worktree"
# The keeper still refuses the flag from the linked worktree; a full snapshot of
# every write surface stays identical.
BEFORE=$(snap_writes)
run_install "$LINKED" --keeper --allow-worktree
expect_exit 2 "--allow-worktree does not rescue --keeper from a linked worktree"
expect_err_lines 1 "--allow-worktree --keeper: the linked-worktree refusal is exactly one line"
expect_err_has 'linked worktree' "--allow-worktree --keeper: stderr names the linked worktree"
expect_err_has '--allow-worktree 仅 owner 可传、代理不得传（--keeper 不认该旗标）' "--allow-worktree --keeper: stderr says --keeper ignores the flag"
expect_refused_run "--allow-worktree --keeper" install launchctl "$KEEPER_PLIST" plist
AFTER=$(snap_writes)
if [ "$AFTER" = "$BEFORE" ]; then
  record PASS "--allow-worktree --keeper: a refused run touches no skill link, settings or launcher"
else
  record FAIL "--allow-worktree --keeper: a refused run touches no skill link, settings or launcher" "$(printf '%s\n---\n%s\n' "$BEFORE" "$AFTER" | head -c 600 | tr '\n' '|')"
fi
# The ordinary install also goes through off main and detached (unchanged), and
# the keeper still refuses the flag under both conditions.
git -C "$REPO" -c core.hooksPath=/dev/null checkout -q -b escape-non-main
run_install "$REPO" --allow-worktree --json
expect_exit 0 "--allow-worktree: a non-main checkout's install exits 0"
expect_link "$CASE_SKILLS/find-next" "$REPO/find-next" "--allow-worktree: the non-main install relinks into that checkout"
run_install "$REPO" --keeper --allow-worktree
expect_exit 2 "--allow-worktree does not rescue --keeper from a non-main checkout"
expect_err_lines 1 "--allow-worktree --keeper (non-main): the refusal is exactly one line"
expect_err_has '不在 main 分支上' "--allow-worktree --keeper (non-main): stderr names the reason"
expect_refused_run "--allow-worktree --keeper (non-main)" install launchctl "$KEEPER_PLIST" plist
git -C "$REPO" -c core.hooksPath=/dev/null checkout -q --detach
run_install "$REPO" --allow-worktree --json
expect_exit 0 "--allow-worktree: a detached checkout's install exits 0"
run_install "$REPO" --keeper --allow-worktree
expect_exit 2 "--allow-worktree does not rescue --keeper from a detached checkout"
expect_err_lines 1 "--allow-worktree --keeper (detached): the refusal is exactly one line"
expect_err_has 'detached HEAD' "--allow-worktree --keeper (detached): stderr names the reason"
expect_refused_run "--allow-worktree --keeper (detached)" install launchctl "$KEEPER_PLIST" plist

# 43e. --check and --check --json are read-only and exempt: from a linked
# worktree, a checkout off main and a detached HEAD they report normally and
# change nothing (no new links, no settings, no launcher).
new_case
make_repo "$CASE_DIR/repo" find-next
LINKED=$CASE_DIR/linked
git -C "$REPO" -c core.hooksPath=/dev/null worktree add -q "$LINKED" -b check-linked
BEFORE=$(snap_writes)
run_install "$LINKED" --check --json
expect_exit 1 "--check --json (linked worktree): reports instead of refusing"
expect_json "--check --json (linked worktree): the missing links are reported, nothing changed" 'out.mode === "check" && out.checks.length === 2 && out.summary.changed === 0 && out.checks.every(c => c.status === "missing")'
run_install "$LINKED" --check
expect_exit 1 "--check (linked worktree): reports instead of refusing"
expect_out_has '缺链' "--check (linked worktree): the report names a missing link"
git -C "$REPO" -c core.hooksPath=/dev/null checkout -q -b check-non-main
run_install "$REPO" --check --json
expect_exit 1 "--check --json (non-main main checkout): reports instead of refusing"
expect_json "--check --json (non-main main checkout): reports in check mode" 'out.mode === "check" && out.summary.changed === 0'
git -C "$REPO" -c core.hooksPath=/dev/null checkout -q --detach
run_install "$REPO" --check --json
expect_exit 1 "--check --json (detached main checkout): reports instead of refusing"
expect_json "--check --json (detached main checkout): reports in check mode" 'out.mode === "check" && out.summary.changed === 0'
if [ "$(snap_writes)" = "$BEFORE" ]; then
  record PASS "--check forms: the exempt reads touch no skill link, settings or launcher"
else
  record FAIL "--check forms: the exempt reads touch no skill link, settings or launcher" "$(printf '%s\n---\n%s\n' "$BEFORE" "$(snap_writes)" | head -c 600 | tr '\n' '|')"
fi

# 43f. Following the way-out the guard prints from a non-main checkout really
# works (规格 #199 审查 round 1 取舍 1A): switch that checkout back to main, then
# rerun the same install there. The refusal names `git -C "<dir>" switch main &&
# bash "<dir>/install.sh"` -- a command a person can run as printed -- and after
# the switch the rerun exits 0 and links into the checkout. The detached
# checkout's way-out is the same step.
new_case
fake_launchctl
make_repo "$CASE_DIR/repo" find-next
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
git -C "$REPO" -c core.hooksPath=/dev/null checkout -q -b follow-non-main
run_install "$REPO" --json
expect_exit 2 "follow the way-out (non-main): the install is first refused"
expect_err_has "git -C \"$REPO\" switch main && bash \"$REPO/install.sh\"" "follow the way-out (non-main): stderr prints the switch-then-install command"
git -C "$REPO" -c core.hooksPath=/dev/null switch -q main
run_install "$REPO" --json
expect_exit 0 "follow the way-out (non-main): after switching to main the install exits 0"
expect_link "$CASE_SKILLS/find-next" "$REPO/find-next" "follow the way-out (non-main): the install links into the checkout"
git -C "$REPO" -c core.hooksPath=/dev/null checkout -q --detach
run_install "$REPO" --json
expect_exit 2 "follow the way-out (detached): the install is first refused"
expect_err_has "git -C \"$REPO\" switch main && bash \"$REPO/install.sh\"" "follow the way-out (detached): stderr prints the switch-then-install command"
git -C "$REPO" -c core.hooksPath=/dev/null switch -q main
run_install "$REPO" --json
expect_exit 0 "follow the way-out (detached): after switching to main the install exits 0"

# 43g. A git failure that is not a detached HEAD (规格 #199 审查 round 1 正确性 2):
# platform_install_guard_reason used to report any `git symbolic-ref` failure as
# detached-head, mixing a detached HEAD (exit 1) with git errors (a lock, dubious
# ownership, exit 128). Only exit 1 is detached; any other failure names no branch
# and falls back to "may write". With a git whose symbolic-ref fails on a checkout
# that is otherwise on main, the install must go through (exit 0), not be refused
# as a detached HEAD.
new_case
fake_uname Darwin
fake_launchctl
make_repo "$CASE_DIR/repo" find-next
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
fake_git_symbolic_ref_error
run_install "$REPO" --json
expect_exit 0 "git symbolic-ref failure: the install is not refused (a git error is not a detached HEAD)"
if grep -Fq 'detached HEAD' "$CASE_DIR/install.err"; then
  record FAIL "git symbolic-ref failure: stderr does not report a detached HEAD" "$(tr '\n' '|' < "$CASE_DIR/install.err" | head -c 300)"
else
  record PASS "git symbolic-ref failure: stderr does not report a detached HEAD"
fi

# 44. The same guard on Windows (a fake uname): a linked worktree's --keeper and
# --keeper --uninstall are refused with exit 2 and never call schtasks; the
# --check form only reports (its one schtasks /Query is the read-only status
# probe, so no /Create or /Delete happens).
new_case
fake_uname MINGW64_NT-10.0-19045
fake_junction_tools
fake_schtasks
make_repo "$CASE_DIR/repo"
LINKED=$CASE_DIR/linked
git -C "$REPO" -c core.hooksPath=/dev/null worktree add -q "$LINKED" -b keeper-linked
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
KEEPER_LABEL=io.github.implement-spec-split.keeper
KEEPER_TASK=$CASE_DIR/tasks/$KEEPER_LABEL
BEFORE=$(snap_writes)
run_install "$LINKED" --keeper --json
expect_exit 2 "keeper (linked worktree, Windows): the install is refused with exit 2"
expect_err_has '主 checkout' "keeper (linked worktree, Windows): the refusal names the main checkout"
expect_err_has "\"$REPO/install.sh\" --keeper" "keeper (linked worktree, Windows): the refusal gives the main-checkout install command"
expect_refused_run "keeper (linked worktree, Windows)" "install --json" schtasks "$KEEPER_TASK" task
run_install "$LINKED" --keeper
expect_exit 2 "keeper (linked worktree, Windows): a plain --keeper is refused with exit 2"
expect_err_has "\"$REPO/install.sh\" --keeper" "keeper (linked worktree, Windows): a plain --keeper's refusal gives the main-checkout install command"
expect_refused_run "keeper (linked worktree, Windows)" install schtasks "$KEEPER_TASK" task
run_install "$LINKED" --keeper --uninstall --json
expect_exit 2 "keeper (linked worktree, Windows): the uninstall is refused with exit 2"
expect_err_has "\"$REPO/install.sh\" --keeper --uninstall" "keeper (linked worktree, Windows): the refusal gives the main-checkout uninstall command"
expect_refused_run "keeper (linked worktree, Windows)" "uninstall --json" schtasks "$KEEPER_TASK" task
run_install "$LINKED" --keeper --uninstall
expect_exit 2 "keeper (linked worktree, Windows): a plain --keeper --uninstall is refused with exit 2"
expect_err_has "\"$REPO/install.sh\" --keeper --uninstall" "keeper (linked worktree, Windows): a plain uninstall's refusal gives the main-checkout uninstall command"
expect_refused_run "keeper (linked worktree, Windows)" uninstall schtasks "$KEEPER_TASK" task
run_install "$LINKED" --keeper --check --json
expect_exit 1 "keeper (linked worktree, Windows): --keeper --check --json only reports (exit 1, task missing)"
expect_json "keeper (linked worktree, Windows): --keeper --check --json reports the missing keeper" 'out.windows === true && out.mode === "check" && out.checks.find(c => c.group === "keeper").status === "missing"'
# 「零调用」在 Windows 上按「不写任务」判定：--check 要报告任务现状，就必须调一次
# 只读的 `schtasks /Query`，所以这里断言的是没有 /Create、没有 /Delete 这两个写
# 调用（规格 #197 拍板修复 取舍 2A）。
if [ "$(scheduler_count schtasks '/Create')" -eq 0 ] && [ "$(scheduler_count schtasks '/Delete')" -eq 0 ]; then
  record PASS "keeper (linked worktree, Windows): the --check form creates and deletes nothing"
else
  record FAIL "keeper (linked worktree, Windows): the --check form creates and deletes nothing" "$(tr '\n' '|' < "$CASE_DIR/schtasks.log" | head -c 300)"
fi
AFTER=$(snap_writes)
if [ "$AFTER" = "$BEFORE" ]; then
  record PASS "keeper (linked worktree, Windows): a refused run and --check touch no skill link, settings or launcher"
else
  record FAIL "keeper (linked worktree, Windows): a refused run and --check touch no skill link, settings or launcher" "$(printf '%s\n---\n%s\n' "$BEFORE" "$AFTER" | head -c 600 | tr '\n' '|')"
fi

# 44b. macOS: a main checkout that already installed keeper. A --check from a
# linked worktree reports it in place (PASS, not stale) because the comparison
# uses the main checkout's scripts/keeper.sh; with the plist gone, the hint
# points at the main checkout, whose command the guard would accept (规格 #197
# 审查取舍项 5、6).
new_case
fake_uname Darwin
fake_launchctl
make_repo "$CASE_DIR/repo"
LINKED=$CASE_DIR/linked
git -C "$REPO" -c core.hooksPath=/dev/null worktree add -q "$LINKED" -b keeper-check-linked
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
KEEPER_LABEL=io.github.implement-spec-split.keeper
KEEPER_PLIST=$CASE_HOME/Library/LaunchAgents/$KEEPER_LABEL.plist
run_install "$REPO" --keeper --json
expect_exit 0 "keeper (linked --check, macOS): the main checkout installs the keeper"
run_install "$LINKED" --keeper --check --json
expect_exit 1 "keeper (linked --check, macOS): the check only reports (other rows drift)"
expect_json "keeper (linked --check, macOS): a main-checkout keeper is in place, not stale" 'out.mode === "check" && out.checks.find(c => c.group === "keeper").status === "ok" && out.checks.find(c => c.group === "keeper").level === "PASS"'
rm -f "$KEEPER_PLIST"
run_install "$LINKED" --keeper --check --json
expect_exit 1 "keeper (linked --check, macOS): a missing keeper is a FAIL exit"
expect_json "keeper (linked --check, macOS): the missing keeper's hint is the main checkout" 'out.checks.find(c => c.group === "keeper").status === "missing" && ps(out.checks.find(c => c.group === "keeper").hint).includes("\"" + ps(process.env.REPO + "/install.sh") + "\" --keeper") && !ps(out.checks.find(c => c.group === "keeper").hint).includes(ps(process.env.CASE_DIR + "/linked/install.sh"))'

# 44c. Windows: the same main-checkout comparison for the scheduled task
# (规格 #197 审查取舍项 5、6).
new_case
fake_uname MINGW64_NT-10.0-19045
fake_junction_tools
fake_schtasks
make_repo "$CASE_DIR/repo"
LINKED=$CASE_DIR/linked
git -C "$REPO" -c core.hooksPath=/dev/null worktree add -q "$LINKED" -b keeper-check-win
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
KEEPER_LABEL=io.github.implement-spec-split.keeper
KEEPER_TASK=$CASE_DIR/tasks/$KEEPER_LABEL
run_install "$REPO" --keeper --json
expect_exit 0 "keeper (linked --check, Windows): the main checkout installs the keeper"
run_install "$LINKED" --keeper --check --json
expect_exit 1 "keeper (linked --check, Windows): the check only reports (other rows drift)"
expect_json "keeper (linked --check, Windows): a main-checkout keeper is in place, not stale" 'out.windows === true && out.mode === "check" && out.checks.find(c => c.group === "keeper").status === "ok" && out.checks.find(c => c.group === "keeper").level === "PASS"'
rm -f "$KEEPER_TASK"
run_install "$LINKED" --keeper --check --json
expect_exit 1 "keeper (linked --check, Windows): a missing keeper is a FAIL exit"
expect_json "keeper (linked --check, Windows): the missing keeper's hint is the main checkout" 'out.checks.find(c => c.group === "keeper").status === "missing" && ps(out.checks.find(c => c.group === "keeper").hint).includes("\"" + ps(process.env.REPO + "/install.sh") + "\" --keeper") && !ps(out.checks.find(c => c.group === "keeper").hint).includes(ps(process.env.CASE_DIR + "/linked/install.sh"))'

# 45. An independent clone (a full .git of its own, not a linked worktree) is
# unaffected: --keeper installs and uninstalls there as before.
new_case
fake_uname Darwin
fake_launchctl
make_repo "$CASE_DIR/repo"
git -c core.hooksPath=/dev/null clone -q "$REPO" "$CASE_DIR/clone"
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
KEEPER_LABEL=io.github.implement-spec-split.keeper
KEEPER_PLIST=$CASE_HOME/Library/LaunchAgents/$KEEPER_LABEL.plist
run_install "$CASE_DIR/clone" --keeper --json
expect_exit 0 "keeper (independent clone): the install exits 0"
expect_json "keeper (independent clone): the keeper is created for the clone" 'out.checks.find(c => c.group === "keeper").status === "created" && p(out.checks.find(c => c.group === "keeper").target) === p(process.env.CASE_DIR + "/clone/scripts/keeper.sh")'
if [ -f "$KEEPER_PLIST" ]; then
  record PASS "keeper (independent clone): the plist is written"
else
  record FAIL "keeper (independent clone): the plist is written"
fi
expect_scheduler_call launchctl 1 "bootstrap gui/$(id -u) $KEEPER_PLIST" "keeper (independent clone): launchctl bootstraps the plist"
run_install "$CASE_DIR/clone" --keeper --uninstall --json
skip_on_windows 'a repeat fake-Darwin install cannot be idempotent here: Git Bash ln -s copies a directory instead of symlinking it, so the copy reads back as a real directory (票 #212 判据一)' || expect_exit 0 "keeper (independent clone): the uninstall exits 0"
expect_json "keeper (independent clone): the uninstall removes the plist" 'out.checks.find(c => c.group === "keeper").status === "removed"'
if [ -e "$KEEPER_PLIST" ]; then
  record FAIL "keeper (independent clone): the uninstall removes the plist file"
else
  record PASS "keeper (independent clone): the uninstall removes the plist file"
fi

# 47. A linked worktree of a bare repository: the main checkout cannot be
# derived, so the refusal falls back to the literal command and names no
# nonexistent `<bare>.git/install.sh` (规格 #197 审查取舍项 2).
new_case
fake_uname Darwin
fake_launchctl
make_repo "$CASE_DIR/repo"
git clone -q --bare "$REPO" "$CASE_DIR/bare.git"
git -C "$CASE_DIR/bare.git" branch keeper-bare main
git -C "$CASE_DIR/bare.git" -c core.hooksPath=/dev/null worktree add -q "$CASE_DIR/linked" keeper-bare
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
run_install "$CASE_DIR/linked" --keeper
expect_exit 2 "keeper (bare worktree): the install is refused with exit 2"
expect_err_has '在主 checkout 里运行 ./install.sh --keeper' "keeper (bare worktree): the refusal falls back to the literal command"
if grep -Fq "$CASE_DIR/bare.git/install.sh" "$CASE_DIR/install.err"; then
  record FAIL "keeper (bare worktree): the refusal names no nonexistent bare-repo path"
else
  record PASS "keeper (bare worktree): the refusal names no nonexistent bare-repo path"
fi

# 48. A main checkout with --separate-git-dir and a linked worktree: the common
# dir does not end in `.git`, so the refusal falls back to the literal command
# (规格 #197 审查取舍项 2).
new_case
fake_uname Darwin
fake_launchctl
make_repo "$CASE_DIR/repo"
git -c core.hooksPath=/dev/null clone -q --separate-git-dir "$CASE_DIR/gitdir" "$REPO" "$CASE_DIR/sep"
git -C "$CASE_DIR/sep" -c core.hooksPath=/dev/null worktree add -q "$CASE_DIR/linked" -b keeper-sep
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
run_install "$CASE_DIR/linked" --keeper
expect_exit 2 "keeper (separate git dir): the install is refused with exit 2"
expect_err_has '在主 checkout 里运行 ./install.sh --keeper' "keeper (separate git dir): the refusal falls back to the literal command"
if grep -Fq "$CASE_DIR/gitdir/install.sh" "$CASE_DIR/install.err"; then
  record FAIL "keeper (separate git dir): the refusal names no nonexistent git-dir path"
else
  record PASS "keeper (separate git dir): the refusal names no nonexistent git-dir path"
fi

# 49. A checkout that is not a linked worktree but whose .git is a symlink to
# another clone's .git. --keeper must write this checkout's keeper.sh, not the
# other checkout's, and a second run must see its own plist as in place; before
# 审查三轮 Standards 1 the plist pointed into the other clone and every run
# reported "updated" (规格 #197 审查三轮 Standards 1).
new_case
fake_uname Darwin
fake_launchctl
make_repo "$CASE_DIR/main"
MAIN_CHECKOUT=$REPO
make_gitlink_checkout "$MAIN_CHECKOUT" "$CASE_DIR/repo"
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
KEEPER_LABEL=io.github.implement-spec-split.keeper
KEEPER_PLIST=$CASE_HOME/Library/LaunchAgents/$KEEPER_LABEL.plist
run_install "$REPO" --keeper --json
expect_exit 0 "keeper (gitlink checkout, macOS): the install exits 0"
expect_json "keeper (gitlink checkout, macOS): the keeper names this checkout" 'out.checks.find(c => c.group === "keeper").status === "created" && p(out.checks.find(c => c.group === "keeper").target) === p(process.env.REPO + "/scripts/keeper.sh")'
expect_file_has "$KEEPER_PLIST" "<string>$REPO/scripts/keeper.sh</string>" "keeper (gitlink checkout, macOS): the plist runs this checkout's keeper"
if grep -Fq -- "$MAIN_CHECKOUT/scripts/keeper.sh" "$KEEPER_PLIST"; then
  record FAIL "keeper (gitlink checkout, macOS): the plist does not point into the other checkout"
else
  record PASS "keeper (gitlink checkout, macOS): the plist does not point into the other checkout"
fi
KEEPER_BOOTSTRAPS=$(scheduler_count launchctl bootstrap)
run_install "$REPO" --keeper --json
skip_on_windows 'a repeat fake-Darwin install cannot be idempotent here: Git Bash ln -s copies a directory instead of symlinking it, so the copy reads back as a real directory (票 #212 判据一)' || expect_exit 0 "keeper (gitlink checkout, macOS): a second install exits 0"
expect_json "keeper (gitlink checkout, macOS): a second install sees its own plist in place" 'out.checks.find(c => c.group === "keeper").status === "ok" && out.checks.find(c => c.group === "keeper").changed === false'
if [ "$(scheduler_count launchctl bootstrap)" = "$KEEPER_BOOTSTRAPS" ]; then
  record PASS "keeper (gitlink checkout, macOS): a second install does not bootstrap again"
else
  record FAIL "keeper (gitlink checkout, macOS): a second install does not bootstrap again" "$(tr '\n' '|' < "$CASE_DIR/launchctl.log" | head -c 400)"
fi
# 拍板 A（规格 #197 拍板修复）：gitlink checkout 上的 --check 必须把刚装好的
# keeper 报成 ok 并点名本 checkout，绝不能是软链指向的另一份 clone。这正是
# 拍板 A 之前会失败的断言：当时比较的是 $MAIN_CHECKOUT/scripts/keeper.sh，
# 于是报 stale，提示也把操作者引向另一份 checkout。
KEEPER_BOOTSTRAPS_CHECK=$(scheduler_count launchctl bootstrap)
run_install "$REPO" --keeper --check --json
skip_on_windows 'a repeat fake-Darwin install cannot be idempotent here: Git Bash ln -s copies a directory instead of symlinking it, so the copy reads back as a real directory (票 #212 判据一)' || expect_exit 0 "keeper (gitlink checkout, macOS): --check on the installed keeper exits 0"
expect_json "keeper (gitlink checkout, macOS): --check reports the keeper in place and names this checkout" 'out.mode === "check" && out.checks.find(c => c.group === "keeper").status === "ok" && out.checks.find(c => c.group === "keeper").level === "PASS" && p(out.checks.find(c => c.group === "keeper").target) === p(process.env.REPO + "/scripts/keeper.sh")'
if grep -Fq -- "$MAIN_CHECKOUT/scripts/keeper.sh" "$CASE_DIR/install.out"; then
  record FAIL "keeper (gitlink checkout, macOS): --check names no other checkout"
else
  record PASS "keeper (gitlink checkout, macOS): --check names no other checkout"
fi
if [ "$(scheduler_count launchctl bootstrap)" = "$KEEPER_BOOTSTRAPS_CHECK" ]; then
  record PASS "keeper (gitlink checkout, macOS): --check does not bootstrap"
else
  record FAIL "keeper (gitlink checkout, macOS): --check does not bootstrap" "$(tr '\n' '|' < "$CASE_DIR/launchctl.log" | head -c 400)"
fi

# 49b. The same gitlink layout, but with the keeper not installed: --check is
# the path that actually prints the hint (an ok row prints none), so here the
# hint must be `bash "<this checkout>/install.sh" --keeper` -- never the other
# clone's install.sh. This puts the "hint names no other checkout" assertion on
# a scenario that really prints a hint (规格 #197 复审 Spec 3).
new_case
fake_uname Darwin
fake_launchctl
make_repo "$CASE_DIR/main"
MAIN_CHECKOUT=$REPO
make_gitlink_checkout "$MAIN_CHECKOUT" "$CASE_DIR/repo"
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
KEEPER_LABEL=io.github.implement-spec-split.keeper
run_install "$REPO" --keeper --check --json
expect_exit 1 "keeper (gitlink checkout, macOS): --check on a missing keeper exits 1"
expect_json "keeper (gitlink checkout, macOS): the missing keeper is reported and its hint names this checkout" 'out.mode === "check" && out.checks.find(c => c.group === "keeper").status === "missing" && ps(out.checks.find(c => c.group === "keeper").hint).includes("bash \"" + ps(process.env.REPO + "/install.sh") + "\" --keeper")'
if grep -Fq -- "$MAIN_CHECKOUT/install.sh" "$CASE_DIR/install.out"; then
  record FAIL "keeper (gitlink checkout, macOS): the missing keeper's hint names no other checkout"
else
  record PASS "keeper (gitlink checkout, macOS): the missing keeper's hint names no other checkout"
fi

# 50. The same layout on Windows: the status probe compares this checkout's
# script, so an installed task is "ok" and is not re-created on every run (the
# old code compared the other checkout's path, saw "other" and ran /Create
# each time) (规格 #197 审查三轮 Standards 1).
new_case
fake_uname MINGW64_NT-10.0-19045
fake_junction_tools
fake_schtasks
make_repo "$CASE_DIR/main"
MAIN_CHECKOUT=$REPO
make_gitlink_checkout "$MAIN_CHECKOUT" "$CASE_DIR/repo"
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
KEEPER_LABEL=io.github.implement-spec-split.keeper
KEEPER_TASK=$CASE_DIR/tasks/$KEEPER_LABEL
run_install "$REPO" --keeper --json
expect_exit 0 "keeper (gitlink checkout, Windows): the install exits 0"
expect_json "keeper (gitlink checkout, Windows): the keeper names this checkout" 'out.checks.find(c => c.group === "keeper").status === "created" && [process.env.REPO, process.env.REPO_WIN, process.env.REPO_MSYS].map(r => p(r + "/scripts/keeper.sh")).includes(p(out.checks.find(c => c.group === "keeper").target))'
expect_file_has "$KEEPER_TASK" "$(platform_win_path "$REPO/scripts/keeper.sh")" "keeper (gitlink checkout, Windows): the task runs this checkout's keeper"
if grep -Fq -- "$MAIN_CHECKOUT/scripts/keeper.sh" "$KEEPER_TASK"; then
  record FAIL "keeper (gitlink checkout, Windows): the task does not point into the other checkout"
else
  record PASS "keeper (gitlink checkout, Windows): the task does not point into the other checkout"
fi
KEEPER_CREATES=$(scheduler_count schtasks '/Create')
run_install "$REPO" --keeper --json
expect_exit 0 "keeper (gitlink checkout, Windows): a second install exits 0"
expect_json "keeper (gitlink checkout, Windows): a second install sees its own task in place" 'out.checks.find(c => c.group === "keeper").status === "ok" && out.checks.find(c => c.group === "keeper").changed === false'
if [ "$(scheduler_count schtasks '/Create')" = "$KEEPER_CREATES" ]; then
  record PASS "keeper (gitlink checkout, Windows): a second install does not re-create the task"
else
  record FAIL "keeper (gitlink checkout, Windows): a second install does not re-create the task" "$(tr '\n' '|' < "$CASE_DIR/schtasks.log" | head -c 400)"
fi
# 拍板 A 的 Windows 侧（规格 #197 拍板修复）：--check 的状态探测同样比较本
# checkout 的脚本，于是计划任务报 ok 并点名本 checkout。
KEEPER_CREATES_CHECK=$(scheduler_count schtasks '/Create')
run_install "$REPO" --keeper --check --json
expect_exit 0 "keeper (gitlink checkout, Windows): --check on the installed task exits 0"
expect_json "keeper (gitlink checkout, Windows): --check reports the task in place and names this checkout" 'out.windows === true && out.mode === "check" && out.checks.find(c => c.group === "keeper").status === "ok" && out.checks.find(c => c.group === "keeper").level === "PASS" && [process.env.REPO, process.env.REPO_WIN, process.env.REPO_MSYS].map(r => p(r + "/scripts/keeper.sh")).includes(p(out.checks.find(c => c.group === "keeper").target))'
if grep -Fq -- "$MAIN_CHECKOUT/scripts/keeper.sh" "$CASE_DIR/install.out"; then
  record FAIL "keeper (gitlink checkout, Windows): --check names no other checkout"
else
  record PASS "keeper (gitlink checkout, Windows): --check names no other checkout"
fi
if [ "$(scheduler_count schtasks '/Create')" = "$KEEPER_CREATES_CHECK" ]; then
  record PASS "keeper (gitlink checkout, Windows): --check does not create the task"
else
  record FAIL "keeper (gitlink checkout, Windows): --check does not create the task" "$(tr '\n' '|' < "$CASE_DIR/schtasks.log" | head -c 400)"
fi

# 50b. The Windows side of the same missing-keeper check: the hint names this
# checkout's install.sh, never the other clone's (规格 #197 复审 Spec 3).
new_case
fake_uname MINGW64_NT-10.0-19045
fake_junction_tools
fake_schtasks
make_repo "$CASE_DIR/main"
MAIN_CHECKOUT=$REPO
make_gitlink_checkout "$MAIN_CHECKOUT" "$CASE_DIR/repo"
EXTRA_ENV="FAKE_STATE_DIR=$CASE_DIR"
KEEPER_LABEL=io.github.implement-spec-split.keeper
run_install "$REPO" --keeper --check --json
expect_exit 1 "keeper (gitlink checkout, Windows): --check on a missing task exits 1"
expect_json "keeper (gitlink checkout, Windows): the missing task is reported and its hint names this checkout" 'out.windows === true && out.mode === "check" && out.checks.find(c => c.group === "keeper").status === "missing" && ps(out.checks.find(c => c.group === "keeper").hint).includes("bash \"" + ps(process.env.REPO + "/install.sh") + "\" --keeper")'
if grep -Fq -- "$MAIN_CHECKOUT/install.sh" "$CASE_DIR/install.out"; then
  record FAIL "keeper (gitlink checkout, Windows): the missing task's hint names no other checkout"
else
  record PASS "keeper (gitlink checkout, Windows): the missing task's hint names no other checkout"
fi

# MAINTAINING registers the test in its self-test list.
if grep -Fq 'bash scripts/test-install.sh' "$MAINTAINING"; then
  record PASS 'MAINTAINING registers the test in its self-test list'
else
  record FAIL 'MAINTAINING registers the test in its self-test list'
fi

if [ "$FAILED" -eq 0 ]; then
  printf 'Summary: %d passed, 0 failed\n' "$PASSED"
else
  printf 'Summary: %d passed, %d failed\n' "$PASSED" "$FAILED"
fi
printf 'INSTALL_COUNT=%d\n' "$PASSED"
[ "$FAILED" -eq 0 ] || printf 'INSTALL_FAILED=%d\n' "$FAILED"
exit "$FAILED"

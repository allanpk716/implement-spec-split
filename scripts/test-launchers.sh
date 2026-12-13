#!/usr/bin/env bash
# Isolated tests for the repository's Launcher profiles (规格 #104 票 #109,
# ADR 0005): install.sh renders launchers/claude-launcher.sh into
# <ISS_BIN_DIR>/claude-<profile> with the profile's data, and the installed
# launcher is what these tests run.
#
# A fake `claude` on PATH records the argv and the environment every launcher
# hands it: the tests assert each profile's endpoint and model tier mapping, the
# key (environment variable before key file, neither = a non-zero exit with both
# ways to set it), management subcommands passing through, claude-flash adding
# --dangerously-skip-permissions exactly once, a claude beside the launcher
# being the real one (the Windows install shape), and a launcher installed under
# the name claude skipping its own directory instead of calling itself.
#
# Only outside behaviour is checked: stdout, stderr, the exit code, the files
# installed and what the fake claude received. Every run uses a scratch HOME,
# ISS_BIN_DIR and ISS_LAUNCHER_DATA_DIR.
#
# The suite isolates the parent session's environment: a flash orchestration
# session exports FLASH_ORCHESTRATOR=1 for every child, and the launchers pass
# what they inherit through to claude, so the assertions would otherwise depend
# on who ran the suite. scripts/release.sh runs its tests with `env -u
# DELEGATE_GUARD_DISABLE` against this leak for the same reason.

set -u

# The session marks the launchers must set themselves, and the profile inputs
# they read with a default (CLAUDE_CODE_MAX_CONTEXT_TOKENS, DEEPSEEK_MODEL):
# dropped from this shell so the tests get the profile's own values.
unset FLASH_ORCHESTRATOR DELEGATE_GUARD_DISABLE \
  CLAUDE_CODE_SUBAGENT_MODEL CLAUDE_CODE_SUBAGENT_MODEL_FORCE \
  CLAUDE_CODE_MAX_CONTEXT_TOKENS DEEPSEEK_MODEL

ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
# The "symlinked directory" of case 7 is a directory link, a junction on
# Windows (Git Bash's `ln -s` deep-copies a directory there). The platform
# library decides (票 #112).
# shellcheck source=lib-platform.sh
. "$ROOT/scripts/lib-platform.sh"
INSTALL=$ROOT/install.sh
BASH_BIN=$(command -v bash)
NODE_BIN=$(command -v node)
GIT_BIN=$(command -v git)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/launcher-test.XXXXXX")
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

# A PATH without the machine's own launchers or an openclaude: node and git are
# linked into the case's tools directory instead (install.sh needs them), so
# `command -v openclaude` finds nothing and install.sh installs the shim.
case_tools() {
  local t path cmd_path
  mkdir -p "$CASE_DIR/tools"
  # bash is not in the list: it enters tools only where a link is a link (the
  # line after the loop), because a Windows copy cannot be a drop-in bash.
  for t in node sed grep tr cat cmp cp mv rm mkdir rmdir chmod ln readlink mktemp dirname basename head tail wc date pwd uname sort env; do
    # `type -P` asks for the executable file only: `command -v pwd` answers the
    # shell builtin's name, and `ln -s` to a name that is not a file fails under
    # Git Bash (票 #267).
    path=$(type -P "$t" 2>/dev/null) || continue
    ln -sf "$path" "$CASE_DIR/tools/$t"
  done
  ln -sf "$NODE_BIN" "$CASE_DIR/tools/node"
  # git.exe is not a self-contained PE: an extension-less copy dies in the DLL
  # loader on this reduced PATH before git runs at all, and install.sh answers
  # "not a git checkout" (票 #292 的登记特征; the tiny_path diagnosis and fix
  # are 1c75d65). A bash script named git is the form that provably runs here,
  # so Windows gets the same one-line wrapper tiny_path uses; elsewhere the
  # link stays a link.
  if platform_is_windows; then
    printf '#!/usr/bin/env bash\nexec "%s" "$@"\n' "$GIT_BIN" > "$CASE_DIR/tools/git"
    chmod +x "$CASE_DIR/tools/git"
  else
    ln -sf "$GIT_BIN" "$CASE_DIR/tools/git"
  fi
  # The skills segment makes its directory link through cmd's mklink
  # (lib-platform.sh); cmd.exe lives in the Windows system directories, which
  # this reduced PATH does not carry -- without it every skill row degrades to
  # a WARN manual step and the install exits 1, the same class as the git
  # wrapper above. The wrapper execs the real cmd resolved while this shell
  # still has the machine's PATH.
  if platform_is_windows; then
    cmd_path=$(command -v cmd 2>/dev/null) || cmd_path=
    if [ -n "$cmd_path" ]; then
      printf '#!/usr/bin/env bash\nexec "%s" "$@"\n' "$cmd_path" > "$CASE_DIR/tools/cmd"
      chmod +x "$CASE_DIR/tools/cmd"
    fi
  fi
  # On Windows `ln -s` copies (票 #267), and a bash copy is worse than the
  # git.exe copy was (9ca8f4f): msys-2.0.dll sits in Git's /usr/bin, so the copy
  # dies in the DLL loader on any PATH without it -- and no wrapper shape works,
  # because a wrapper named bash resolves `env bash` back to itself. So Windows
  # does not shadow bash at all; the reduced-PATH launcher case below runs the
  # launcher with the real bash's own directory on PATH instead (run 49070462947:
  # tools/bash died there with exit=127 and took the same-directory case with it).
  if ! platform_is_windows; then
    ln -sf "$BASH_BIN" "$CASE_DIR/tools/bash"
  fi
  printf '%s:%s:%s:/usr/bin:/bin:/usr/sbin:/sbin' "$CASE_BIN" "$CASE_FAKE" "$CASE_DIR/tools"
}

new_case() {
  CASE_INDEX=$((CASE_INDEX + 1))
  CASE_DIR=$WORK/case-$CASE_INDEX
  CASE_HOME=$CASE_DIR/home
  CASE_BIN=$CASE_DIR/bin
  CASE_FAKE=$CASE_DIR/fake
  CASE_DATA=$CASE_DIR/data
  mkdir -p "$CASE_HOME" "$CASE_BIN" "$CASE_FAKE"
  # The fake claude the launchers are expected to find: it records what it got.
  cat > "$CASE_FAKE/claude" <<'EOF'
#!/usr/bin/env bash
{
  for arg in "$@"; do printf 'arg=<%s>\n' "$arg"; done
  printf 'env=BASE_URL=<%s>\n' "${ANTHROPIC_BASE_URL:-}"
  printf 'env=AUTH_TOKEN=<%s>\n' "${ANTHROPIC_AUTH_TOKEN:-}"
  printf 'env=API_KEY=<%s>\n' "${ANTHROPIC_API_KEY:-}"
  printf 'env=OPUS=<%s>\n' "${ANTHROPIC_DEFAULT_OPUS_MODEL:-}"
  printf 'env=SONNET=<%s>\n' "${ANTHROPIC_DEFAULT_SONNET_MODEL:-}"
  printf 'env=HAIKU=<%s>\n' "${ANTHROPIC_DEFAULT_HAIKU_MODEL:-}"
  printf 'env=SUBAGENT=<%s>\n' "${CLAUDE_CODE_SUBAGENT_MODEL:-}"
  printf 'env=SUBAGENT_FORCE=<%s>\n' "${CLAUDE_CODE_SUBAGENT_MODEL_FORCE:-}"
  printf 'env=CONTEXT=<%s>\n' "${CLAUDE_CODE_MAX_CONTEXT_TOKENS:-}"
  printf 'env=TIMEOUT=<%s>\n' "${API_TIMEOUT_MS:-}"
  printf 'env=CONNECTORS=<%s>\n' "${ENABLE_CLAUDEAI_MCP_SERVERS:-}"
  printf 'env=DELEGATE_GUARD_DISABLE=<%s>\n' "${DELEGATE_GUARD_DISABLE:-}"
  printf 'env=FLASH_ORCHESTRATOR=<%s>\n' "${FLASH_ORCHESTRATOR:-}"
} >> "$CLAUDE_LOG"
exit "${FAKE_CLAUDE_EXIT:-0}"
EOF
  chmod +x "$CASE_FAKE/claude"
  # A decoy beside the launchers: the real fake comes first on PATH, so only a
  # launcher that looked in its own directory first would run this one.
  cat > "$CASE_BIN/claude" <<'EOF'
#!/usr/bin/env bash
printf 'the launcher called the decoy beside itself\n' >> "$DECOY_LOG"
exit 99
EOF
  chmod +x "$CASE_BIN/claude"
  # The key file the tests can fill; nothing is there by default.
  CASE_KEYS=$CASE_HOME/.config/implement-spec-split/keys
  mkdir -p "$CASE_KEYS"
}

# The launcher cases exercise the launcher segment from this repository's real
# checkout, which is on a ticket's branch while the ticket is built. Since
# 规格 #199 票 #205 the ordinary install refuses a checkout that is not on main,
# so the flag is passed here on purpose: this suite tests the launchers, not the
# guard, and --allow-worktree is the owner's escape hatch for exactly this. The
# --check sub-case does not need it, but the flag does not change a read-only
# run.
install_launchers() {
  env -u CLAUDE_CONFIG_DIR -u ISS_CONFIG_EXPECTATIONS_FILE -u ISS_INSTALL_FAULT \
    -u ZHIPU_API_KEY -u DEEPSEEK_API_KEY -u XDG_CONFIG_HOME -u XDG_DATA_HOME \
    HOME="$CASE_HOME" ISS_SKILLS_DIR="$CASE_DIR/skills" ISS_CLAUDE_SETTINGS="$CASE_DIR/claude/settings.json" \
    ISS_BIN_DIR="$CASE_BIN" ISS_LAUNCHER_DATA_DIR="$CASE_DATA" PATH="$(case_tools)" \
    "$BASH_BIN" "$INSTALL" --json --allow-worktree "$@" > "$CASE_DIR/install.out" 2> "$CASE_DIR/install.err"
  RUN_EXIT=$?
}

# run_launcher <profile> [env assignments...] -- [arguments...]: runs the
# installed launcher with the fake claude in front of PATH, the decoy beside it,
# and the case's CLAUDE_LOG / DECOY_LOG set. The log file is per call.
run_launcher() {
  local profile=$1
  shift
  local assignments=
  while [ $# -gt 0 ] && [ "$1" != "--" ]; do assignments="$assignments $1"; shift; done
  [ "${1:-}" = "--" ] && shift
  LOG_FILE=$CASE_DIR/claude-$profile-$RANDOM.log
  DECOY_FILE=$CASE_DIR/decoy-$profile-$RANDOM.log
  : > "$LOG_FILE"
  # shellcheck disable=SC2086
  env -u ZHIPU_API_KEY -u DEEPSEEK_API_KEY -u XDG_CONFIG_HOME -u XDG_DATA_HOME HOME="$CASE_HOME" \
    $assignments CLAUDE_LOG="$LOG_FILE" DECOY_LOG="$DECOY_FILE" \
    PATH="$CASE_FAKE:$CASE_BIN:$PATH" "$CASE_BIN/claude-$profile" "$@" \
    > "$CASE_DIR/launcher.out" 2> "$CASE_DIR/launcher.err"
  RUN_EXIT=$?
}

expect_exit() {
  local expected=$1 name=$2
  if [ "$RUN_EXIT" -eq "$expected" ]; then record PASS "$name"; else record FAIL "$name" "exit=$RUN_EXIT, expected=$expected; $(tail -n 3 "$CASE_DIR/launcher.err" 2>/dev/null)"; fi
}

expect_log_has() { # logfile text name
  if grep -Fxq -- "$2" "$1" 2>/dev/null; then record PASS "$3"; else record FAIL "$3" "log lacks [$2]: $(tr '\n' '|' < "$1" 2>/dev/null | head -c 400)"; fi
}

expect_log_none() { # logfile text name
  if grep -Fq -- "$2" "$1" 2>/dev/null; then record FAIL "$3" "log has [$2]"; else record PASS "$3"; fi
}

expect_err_has() {
  if grep -Fq -- "$1" "$CASE_DIR/launcher.err"; then record PASS "$2"; else record FAIL "$2" "stderr lacks [$1]: $(head -c 300 "$CASE_DIR/launcher.err" | tr '\n' '|')"; fi
}

expect_file() {
  if [ -f "$1" ]; then record PASS "$2"; else record FAIL "$2" "missing $1"; fi
}

expect_executable() {
  if [ -x "$1" ]; then record PASS "$2"; else record FAIL "$2" "not executable: $1"; fi
}

expect_file_has() {
  if grep -Fq -- "$2" "$1" 2>/dev/null; then record PASS "$3"; else record FAIL "$3" "[$2] not in $1"; fi
}

# expected_data_arg <path>: the settings/system-prompt path as the child claude
# receives it. The launcher execs claude with POSIX-form data paths; on Windows
# the spawn layer rewrites path-looking argv into the native mixed form
# (C:/...) on the way to the child -- the target of the exec is a script, not an
# msys binary, so the runtime builds the command line in native form and the
# interpreter chain inherits it (run 49070462947: the fake claude logged
# arg=<C:/Users/...> where the assertion expected arg=</c/Users/...>; the same
# rewrite is registered in docs/orca-smoke-2026-12-06-windows.md observation 1).
# The product is right to pass POSIX spellings: the production claude on Windows
# is native and the same rewrite is what adapts the paths to it. So the
# assertion pins the path in the form the child receives -- platform_native_path
# is that conversion, and the identity everywhere else.
expected_data_arg() {
  platform_native_path "$1"
}

# --- 1. install puts the three launchers and their data in place -------------

new_case
install_launchers
expect_exit 0 "install of the launchers exits 0"
for p in glm flash deepseek; do
  expect_file "$CASE_BIN/claude-$p" "install creates claude-$p"
  expect_executable "$CASE_BIN/claude-$p" "claude-$p is executable"
  expect_file "$CASE_DATA/$p.env" "install puts the data for $p in place"
done
expect_file "$CASE_DATA/glm/settings.json" "claude-glm gets a settings file"
expect_file "$CASE_DATA/glm/system-prompt.md" "claude-glm gets a system prompt"
expect_file "$CASE_DATA/flash/settings.json" "claude-flash gets a settings file"
expect_file "$CASE_DATA/flash/system-prompt.md" "claude-flash gets a system prompt"
if [ -e "$CASE_DATA/deepseek/settings.json" ]; then
  record FAIL "claude-deepseek injects no settings (none is installed)" "settings.json exists"
else
  record PASS "claude-deepseek injects no settings (none is installed)"
fi
# The repository's files carry no machine path; the installed settings get the
# hook path of this checkout, since settings.json has no other way to name it.
if grep -rEn '/Users/|~/ops|opus-codex-split|/opt/homebrew' "$ROOT/launchers/" >/dev/null 2>&1; then
  record FAIL "the repository's launchers carry no machine path" "$(grep -rEn '/Users/|~/ops|opus-codex-split|/opt/homebrew' "$ROOT/launchers/" | head -n 3 | tr '\n' '|')"
else
  record PASS "the repository's launchers carry no machine path"
fi
# The hook path inside the installed settings carries whatever spelling the
# environment handed render_settings: on Windows a path-valued env var reaches
# node natively, so both sides of the comparison are normalized the way
# expect_json's ps() does it (票 #267; 票 #292). The parse stays part of the
# check: the installed file must still be valid JSON.
if SETTINGS_FILE="$CASE_DATA/flash/settings.json" HOOKS_DIR="$ROOT/hooks" node -e '
  const fs = require("fs");
  const ps = s => String(s).replace(/\\/g, "/")
    .replace(/(^|[^A-Za-z0-9_])([A-Za-z]):\//g, (m, pre, d) => pre + "/" + d.toLowerCase() + "/");
  const root = JSON.parse(fs.readFileSync(process.env.SETTINGS_FILE, "utf8"));
  const command = root.hooks.PreToolUse[0].hooks[0].command;
  process.exit(ps(command).includes(ps(process.env.HOOKS_DIR + "/ask-sanitize.js")) ? 0 : 1);
' 2>/dev/null; then
  record PASS "the installed flash settings name this checkout's ask-sanitize.js"
else
  record FAIL "the installed flash settings name this checkout's ask-sanitize.js" "$(head -c 300 "$CASE_DATA/flash/settings.json")"
fi
expect_file "$CASE_BIN/openclaude" "install creates the openclaude shim when PATH has none"
expect_file_has "$CASE_BIN/openclaude" 'installed by implement-spec-split' "the openclaude shim carries the marker"
expect_file_has "$CASE_BIN/openclaude" 'claude-flash' "the openclaude shim points at claude-flash"
# A second install changes nothing; a third prints the same object as the
# second (the first differs in the rows it created).
install_launchers
if OUT_FILE=$CASE_DIR/install.out node -e 'const o=JSON.parse(require("fs").readFileSync(process.env.OUT_FILE,"utf8"));process.exit(o.summary.changed===0&&o.summary.drift===0?0:1)' 2>/dev/null; then
  record PASS "a second install changes nothing"
else
  record FAIL "a second install changes nothing" "$(head -c 400 "$CASE_DIR/install.out")"
fi
SECOND=$(cat "$CASE_DIR/install.out")
install_launchers
if [ "$(cat "$CASE_DIR/install.out")" = "$SECOND" ]; then
  record PASS "a third install prints the same object as the second (idempotent)"
else
  record FAIL "a third install prints the same object as the second (idempotent)"
fi
# --check on the installed state changes nothing and exits 0.
install_launchers --check
if OUT_FILE=$CASE_DIR/install.out node -e 'const o=JSON.parse(require("fs").readFileSync(process.env.OUT_FILE,"utf8"));process.exit(o.mode==="check"&&o.summary.changed===0&&o.summary.drift===0?0:1)' 2>/dev/null; then
  record PASS "--check on the installed launchers exits 0 with no drift"
else
  record FAIL "--check on the installed launchers exits 0 with no drift" "$(head -c 400 "$CASE_DIR/install.out")"
fi

# --- 2. claude-glm: endpoint, tiers, marks, injection order -------------------

new_case
install_launchers
run_launcher glm ZHIPU_API_KEY=test-env-key -- --model opus explain
expect_exit 0 "claude-glm runs the fake claude and exits 0"
expect_log_has "$LOG_FILE" "arg=<--settings>" "claude-glm injects --settings"
expect_log_has "$LOG_FILE" "arg=<$(expected_data_arg "$CASE_DATA/glm/settings.json")>" "claude-glm injects its own settings file"
expect_log_has "$LOG_FILE" "arg=<--append-system-prompt-file>" "claude-glm injects a system prompt"
expect_log_has "$LOG_FILE" "arg=<$(expected_data_arg "$CASE_DATA/glm/system-prompt.md")>" "claude-glm injects its own system prompt"
expect_log_has "$LOG_FILE" "arg=<--model>" "claude-glm leaves the user's arguments after the injection"
expect_log_has "$LOG_FILE" "arg=<opus>" "claude-glm passes the user's model tier through"
expect_log_has "$LOG_FILE" "env=BASE_URL=<https://open.bigmodel.cn/api/anthropic>" "claude-glm sets the GLM endpoint"
expect_log_has "$LOG_FILE" "env=AUTH_TOKEN=<test-env-key>" "claude-glm hands the key to claude through the environment"
expect_log_has "$LOG_FILE" "env=API_KEY=<>" "claude-glm unsets ANTHROPIC_API_KEY"
expect_log_has "$LOG_FILE" "env=OPUS=<glm-5.3[1m]>" "claude-glm maps opus to glm-5.3[1m]"
expect_log_has "$LOG_FILE" "env=SONNET=<glm-5.3[1m]>" "claude-glm maps sonnet to glm-5.3[1m]"
expect_log_has "$LOG_FILE" "env=HAIKU=<glm-5.3-flash>" "claude-glm maps haiku to glm-5.3-flash"
expect_log_has "$LOG_FILE" "env=SUBAGENT=<>" "claude-glm leaves the subagent model to the tier mapping"
expect_log_has "$LOG_FILE" "env=TIMEOUT=<3000000>" "claude-glm widens the API timeout"
expect_log_has "$LOG_FILE" "env=CONNECTORS=<false>" "claude-glm disables the claude.ai connectors"
expect_log_has "$LOG_FILE" "env=DELEGATE_GUARD_DISABLE=<1>" "claude-glm sets DELEGATE_GUARD_DISABLE=1"
expect_log_has "$LOG_FILE" "env=FLASH_ORCHESTRATOR=<>" "claude-glm is not a flash session"
if [ -e "$DECOY_FILE" ]; then record FAIL "claude-glm does not call the claude beside it" "$(cat "$DECOY_FILE")"; else record PASS "claude-glm does not call the claude beside it"; fi

# --- 3. claude-flash: bypass once, flash marks, subagent model ---------------

new_case
install_launchers
run_launcher flash ZHIPU_API_KEY=test-env-key -- --model sonnet explain
expect_exit 0 "claude-flash runs and exits 0"
expect_log_has "$LOG_FILE" "arg=<--settings>" "claude-flash injects --settings"
expect_log_has "$LOG_FILE" "arg=<$(expected_data_arg "$CASE_DATA/flash/settings.json")>" "claude-flash injects its own settings file"
expect_log_has "$LOG_FILE" "arg=<--dangerously-skip-permissions>" "claude-flash adds --dangerously-skip-permissions"
BYPASS_COUNT=$(grep -Fxc 'arg=<--dangerously-skip-permissions>' "$LOG_FILE" || true)
if [ "$BYPASS_COUNT" -eq 1 ]; then record PASS "claude-flash adds the bypass flag exactly once"; else record FAIL "claude-flash adds the bypass flag exactly once" "count=$BYPASS_COUNT"; fi
expect_log_has "$LOG_FILE" "env=FLASH_ORCHESTRATOR=<1>" "claude-flash sets FLASH_ORCHESTRATOR=1"
expect_log_has "$LOG_FILE" "env=SUBAGENT=<glm-5.3[1m]>" "claude-flash forces the subagent model"
expect_log_has "$LOG_FILE" "env=SUBAGENT_FORCE=<1>" "claude-flash forces the subagent model flag"
expect_log_has "$LOG_FILE" "env=HAIKU=<glm-5.3-flash[1m]>" "claude-flash maps haiku to the 1M flash model"
run_launcher flash ZHIPU_API_KEY=test-env-key -- --dangerously-skip-permissions explain
expect_exit 0 "claude-flash with the flag already present exits 0"
BYPASS_COUNT=$(grep -Fxc 'arg=<--dangerously-skip-permissions>' "$LOG_FILE" || true)
if [ "$BYPASS_COUNT" -eq 1 ]; then record PASS "claude-flash does not add the bypass flag twice"; else record FAIL "claude-flash does not add the bypass flag twice" "count=$BYPASS_COUNT"; fi
if [ -e "$DECOY_FILE" ]; then record FAIL "claude-flash does not call the claude beside it" "$(cat "$DECOY_FILE")"; else record PASS "claude-flash does not call the claude beside it"; fi

# --- 4. claude-deepseek: endpoint, tiers, no injection -----------------------

new_case
install_launchers
run_launcher deepseek DEEPSEEK_API_KEY=test-deepseek-key -- --model opus explain
expect_exit 0 "claude-deepseek runs and exits 0"
expect_log_none "$LOG_FILE" "arg=<--settings>" "claude-deepseek injects no settings"
expect_log_none "$LOG_FILE" "arg=<--append-system-prompt-file>" "claude-deepseek injects no system prompt"
expect_log_has "$LOG_FILE" "env=BASE_URL=<https://api.deepseek.com/anthropic>" "claude-deepseek sets the DeepSeek endpoint"
expect_log_has "$LOG_FILE" "env=AUTH_TOKEN=<test-deepseek-key>" "claude-deepseek hands the key to claude"
expect_log_has "$LOG_FILE" "env=OPUS=<deepseek-flash>" "claude-deepseek maps opus to deepseek-flash"
expect_log_has "$LOG_FILE" "env=SONNET=<deepseek-flash>" "claude-deepseek maps sonnet to deepseek-flash"
expect_log_has "$LOG_FILE" "env=HAIKU=<deepseek-flash>" "claude-deepseek maps haiku to deepseek-flash"
expect_log_has "$LOG_FILE" "env=CONTEXT=<1000000>" "claude-deepseek widens the context window"
expect_log_has "$LOG_FILE" "env=DELEGATE_GUARD_DISABLE=<1>" "claude-deepseek sets DELEGATE_GUARD_DISABLE=1"
if [ -e "$DECOY_FILE" ]; then record FAIL "claude-deepseek does not call the claude beside it" "$(cat "$DECOY_FILE")"; else record PASS "claude-deepseek does not call the claude beside it"; fi

# --- 5. the key: environment before file, both missing exits non-zero --------

new_case
install_launchers
printf 'file-key\n' > "$CASE_KEYS/zhipu"
run_launcher glm ZHIPU_API_KEY=env-key -- task
expect_exit 0 "a key in both places still runs"
expect_log_has "$LOG_FILE" "env=AUTH_TOKEN=<env-key>" "the environment variable wins over the key file"
run_launcher glm -- task
expect_exit 0 "the key file alone runs the launcher"
expect_log_has "$LOG_FILE" "env=AUTH_TOKEN=<file-key>" "the key is read from the conventional file"
# Neither source: non-zero exit, both ways to set it, nothing runs.
printf 'file-key\n' > "$CASE_KEYS/deepseek"
run_launcher deepseek -- task
expect_exit 0 "the deepseek key file is read too"
expect_log_has "$LOG_FILE" "env=AUTH_TOKEN=<file-key>" "the deepseek key file is read"
run_launcher glm -- task
printf '' > "$CASE_KEYS/zhipu"
run_launcher glm -- task
expect_exit 1 "no key anywhere exits 1"
expect_err_has 'ZHIPU_API_KEY' "the missing-key message names the environment variable"
expect_err_has "$CASE_KEYS/zhipu" "the missing-key message names the key file"
expect_err_has 'export ZHIPU_API_KEY' "the missing-key message gives the environment-variable way"
expect_err_has '密钥文件' "the missing-key message gives the key-file way"
if [ -s "$LOG_FILE" ]; then record FAIL "no key: claude is not started" "$(cat "$LOG_FILE")"; else record PASS "no key: claude is not started"; fi

# A present key is never printed: stdout and stderr stay empty on a normal run.
new_case
install_launchers
SECRET=sk-very-secret-value-123
run_launcher glm ZHIPU_API_KEY=$SECRET -- task
expect_exit 0 "a session with a key exits 0"
if grep -Fq "$SECRET" "$CASE_DIR/launcher.out" "$CASE_DIR/launcher.err" 2>/dev/null; then
  record FAIL "the launcher never prints the key" "$(cat "$CASE_DIR/launcher.out" "$CASE_DIR/launcher.err")"
else
  record PASS "the launcher never prints the key"
fi

# --- 6. management subcommands pass through unchanged ------------------------

new_case
install_launchers
run_launcher glm ZHIPU_API_KEY=test-env-key -- update
expect_exit 0 "a management subcommand exits 0"
expect_log_has "$LOG_FILE" "arg=<update>" "a management subcommand reaches claude"
expect_log_none "$LOG_FILE" "arg=<--settings>" "a management subcommand gets no settings"
expect_log_none "$LOG_FILE" "arg=<--append-system-prompt-file>" "a management subcommand gets no system prompt"
expect_log_has "$LOG_FILE" "env=BASE_URL=<https://open.bigmodel.cn/api/anthropic>" "a management subcommand still sees the profile's account"
run_launcher flash ZHIPU_API_KEY=test-env-key -- mcp list
expect_log_has "$LOG_FILE" "arg=<mcp>" "claude-flash passes mcp through"
expect_log_none "$LOG_FILE" "arg=<--dangerously-skip-permissions>" "a management subcommand gets no bypass flag"

# --- 7. a launcher installed as claude still skips itself --------------------
# The directory skip exists for the self-reference: a launcher copied to the
# name `claude` beside itself. Reached through a symlinked directory, it must
# still find the real claude further down PATH instead of calling itself.

new_case
install_launchers
cp "$CASE_BIN/claude-glm" "$CASE_BIN/claude"
chmod +x "$CASE_BIN/claude"
mkdir -p "$CASE_DIR/linked"
platform_link_dir "$CASE_BIN" "$CASE_DIR/linked/bin"
LOG_FILE=$CASE_DIR/claude-via-link.log
: > "$LOG_FILE"
env -u ZHIPU_API_KEY -u DEEPSEEK_API_KEY -u XDG_CONFIG_HOME HOME="$CASE_HOME" \
  ZHIPU_API_KEY=test-env-key CLAUDE_LOG="$LOG_FILE" \
  PATH="$CASE_DIR/linked/bin:$CASE_FAKE:$PATH" "$CASE_DIR/linked/bin/claude-glm" task \
  > "$CASE_DIR/launcher.out" 2> "$CASE_DIR/launcher.err"
RUN_EXIT=$?
expect_exit 0 "a launcher reached through a symlinked directory runs"
expect_log_has "$LOG_FILE" "arg=<task>" "a symlinked launcher still finds the real claude"

# --- 8. a claude beside the launcher is the real one -------------------------
# Windows Claude Code (claude.exe) and the launchers share one directory, the
# only PATH entry that has a claude. The launcher must use it, not skip its own
# directory and fail.

new_case
install_launchers
cat > "$CASE_BIN/claude" <<'EOF'
#!/bin/sh
{
  for arg in "$@"; do printf 'arg=<%s>\n' "$arg"; done
  printf 'same-dir=1\n'
} >> "$CLAUDE_LOG"
exit 0
EOF
chmod +x "$CASE_BIN/claude"
rm -f "$CASE_FAKE/claude"
LOG_FILE=$CASE_DIR/claude-same-dir.log
: > "$LOG_FILE"
# PATH holds the launcher's own directory and the tools it needs, with no other
# claude anywhere: the old whole-directory exclusion has nothing left to find.
# The launcher's `#!/usr/bin/env bash` must resolve on this PATH too. On Windows
# tools carries no bash (a copy cannot run off Git's /usr/bin, case_tools), so
# the real bash's own directory stands in for the tools segment: it is where the
# interpreter and its DLLs live, and it ships no claude, so the case's invariant
# (no other claude anywhere) still holds.
if platform_is_windows; then
  CASE_LAUNCHER_PATH=$CASE_BIN:$(dirname "$BASH_BIN")
else
  CASE_LAUNCHER_PATH=$CASE_BIN:$CASE_DIR/tools
fi
env -u ZHIPU_API_KEY -u DEEPSEEK_API_KEY -u XDG_CONFIG_HOME -u XDG_DATA_HOME HOME="$CASE_HOME" \
  ZHIPU_API_KEY=test-env-key CLAUDE_LOG="$LOG_FILE" \
  PATH="$CASE_LAUNCHER_PATH" "$CASE_BIN/claude-glm" task \
  > "$CASE_DIR/launcher.out" 2> "$CASE_DIR/launcher.err"
RUN_EXIT=$?
expect_exit 0 "a launcher uses the claude in its own directory"
expect_log_has "$LOG_FILE" "arg=<task>" "the same-directory claude gets the arguments"
expect_log_has "$LOG_FILE" "same-dir=1" "the same-directory claude is the one that ran"

if [ "$FAILED" -eq 0 ]; then
  printf 'Summary: %d passed, 0 failed\n' "$PASSED"
else
  printf 'Summary: %d passed, %d failed\n' "$PASSED" "$FAILED"
fi
exit "$FAILED"

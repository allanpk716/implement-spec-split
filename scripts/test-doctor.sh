#!/usr/bin/env bash
# Isolated integration tests for scripts/doctor.sh.

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
DOCTOR=$ROOT/scripts/doctor.sh
# The skill links are directory links: a symlink here, a junction on Windows
# (Git Bash's `ln -s` deep-copies a directory there). The platform library is
# the one place that decides (票 #112).
# shellcheck source=lib-platform.sh
. "$ROOT/scripts/lib-platform.sh"
NODE_BIN=$(command -v node)
GIT_BIN=$(command -v git)
# The skills this checkout has, read the way test-install.sh reads them: every
# git-tracked SKILL.md, named by its frontmatter name. doctor runs install.sh
# --check (规格 #58 票 #65), which expects a link for each under ~/.claude/skills,
# so new_case links them all into the case's HOME, pointing at this checkout.
SKILL_LINKS=$(git -C "$ROOT" ls-files | grep -E '(^|/)SKILL\.md$' | while IFS= read -r f; do
  if [ "$f" = SKILL.md ]; then d=.; else d=${f%/SKILL.md}; fi
  n=$(tr -d '\r' < "$ROOT/$f" | sed -n 's/^name:[[:space:]]*//p' | head -n 1)
  printf '%s %s\n' "$n" "$d"
done)
WORK=$(mktemp -d)
# Physical form (pwd -P, 票 #291): doctor's hints carry the physical spelling
# its platform helpers derive (`pwd -P` via platform_physicalize), so the
# fixtures and the expected strings are built from the same form. On Git Bash
# that is /c/... even for a directory made under the /tmp mount.
WORK=$(cd "$WORK" && pwd -P)
CASE_INDEX=0
FAILED=0
PASSED=0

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

new_case() {
  CASE_INDEX=$((CASE_INDEX + 1))
  CASE_DIR=$WORK/case-$CASE_INDEX
  CASE_HOME=$CASE_DIR/home
  CASE_CLAUDE=$CASE_HOME/.claude
  CASE_CODEX=$CASE_HOME/.codex
  CASE_BIN=$CASE_DIR/bin
  CASE_SAFE_BIN=$CASE_DIR/bin-without-codex
  CASE_DOCTOR_PATH=
  CASE_DOCTOR_ENV=
  CASE_DOCTOR=$DOCTOR
  mkdir -p "$CASE_CLAUDE/state" "$CASE_CLAUDE/plugins" "$CASE_CODEX" "$CASE_BIN"
  mkdir -p "$CASE_SAFE_BIN"
  # install.sh --check reads `git ls-files`, and the restricted PATHs below
  # (a PATH without codex, without the machine's launchers) must still reach
  # git: link just git in instead of adding its directory, which may also hold
  # codex on a developer machine (票 #267). On Windows git lives outside
  # /usr/bin, so the POSIX layout cannot be assumed.
  ln -sf "$GIT_BIN" "$CASE_SAFE_BIN/git"
  cat > "$CASE_BIN/codex" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "--version" ]; then
  echo "${FAKE_CODEX_VERSION:-0.163.0}"
  exit 0
fi
exit 1
EOF
  chmod +x "$CASE_BIN/codex"
  # The keeper check (规格 #104 票 #111, 规格 #197 票 #201) reads the per-user
  # schedule: the plist under the case's HOME on macOS, `schtasks /Query` on
  # Windows. This fake answers the query from <case>/tasks (no task = exit 1, as
  # schtasks does); `/XML` returns the same file, whose content the case writes
  # as a real Task Scheduler XML, unless <name>.xml-fail marks the XML query as
  # failing. Windows cases stay deterministic and nothing on the machine is read.
  cat > "$CASE_BIN/schtasks" <<'EOF'
#!/usr/bin/env bash
# fake schtasks: /Query /TN <name> [ /XML ] answers from <case>/tasks/<name>
dir=$(cd "$(dirname "$0")/.." && pwd)
name= query=0 xml=0
while [ $# -gt 0 ]; do
  case "$1" in
    /Query|//Query) query=1 ;;
    /TN|//TN) name=${2:-}; shift ;;
    /XML|//XML) xml=1 ;;
  esac
  shift
done
[ "$query" -eq 1 ] || exit 1
if [ -n "$name" ] && [ -f "$dir/tasks/$name" ]; then
  if [ "$xml" -eq 1 ] && [ -f "$dir/tasks/$name.xml-fail" ]; then
    printf 'ERROR: The task XML could not be read.\n' >&2
    exit 1
  fi
  cat "$dir/tasks/$name"
  exit 0
fi
printf 'ERROR: The system cannot find the file specified.\n' >&2
exit 1
EOF
  chmod +x "$CASE_BIN/schtasks"
  cat > "$CASE_SAFE_BIN/node" <<EOF
#!/usr/bin/env bash
exec "$NODE_BIN" "\$@"
EOF
  chmod +x "$CASE_SAFE_BIN/node"
  printf '%s\n' '{"version":1,"plugins":{"mattpocock-skills@mattpocock":[]}}' > "$CASE_CLAUDE/plugins/installed_plugins.json"
  printf '%s\n' 'model_provider = "custom"' > "$CASE_CODEX/config.toml"
  printf '\n%s\n' '[model_providers.custom]' >> "$CASE_CODEX/config.toml"
  printf '%s\n' 'name = "custom"' >> "$CASE_CODEX/config.toml"
  printf '%s\n' 'base_url = "https://api.example.invalid/v1"' >> "$CASE_CODEX/config.toml"
  printf '%s\n' 'wire_api = "responses"' >> "$CASE_CODEX/config.toml"
  printf '<!-- opus-codex-division: v3 -->\n' > "$CASE_CLAUDE/CLAUDE.md"
  hook_settings "$ROOT/hooks/delegate-guard.js" 'Edit|Write|NotebookEdit|Bash' > "$CASE_CLAUDE/settings.json"
  with_subagent_guard "$ROOT/hooks/subagent-guard.js" 'Agent|Task'
  # Every skill linked the way install.sh would link it, into this checkout.
  # Read-only for the checkout: doctor only ever runs install.sh --check. 5g
  # replaces the root skill's link with a real copy and removes the link first.
  mkdir -p "$CASE_CLAUDE/skills"
  while IFS=' ' read -r n d; do
    [ -n "$n" ] || continue
    if [ "$d" = . ]; then t=$ROOT; else t=$ROOT/$d; fi
    platform_link_dir "$t" "$CASE_CLAUDE/skills/$n"
  done <<< "$SKILL_LINKS"
}

# A fake uname answering -s with the given string, as Git Bash would: the keeper
# check (票 #111) reads the platform the way install.sh does.
fake_uname() { # string
  cat > "$CASE_BIN/uname" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = "-s" ]; then printf '%s\n' "$1"; exit 0; fi
/bin/uname "\$@"
EOF
  chmod +x "$CASE_BIN/uname"
}

# A fake git whose `rev-parse --git-common-dir` answers <dir>, so the main
# checkout the keeper reinstall command is derived from (票 #201) is a fixture
# and not the machine the tests run on. Every other call reaches the real git.
fake_git_common_dir() { # dir
  local real_git
  real_git=$(command -v git)
  cat > "$CASE_BIN/git" <<EOF
#!/usr/bin/env bash
has_rev=0 has_common=0
for a in "\$@"; do
  [ "\$a" = rev-parse ] && has_rev=1
  [ "\$a" = --git-common-dir ] && has_common=1
done
if [ "\$has_rev" -eq 1 ] && [ "\$has_common" -eq 1 ]; then
  printf '%s\n' '$1'
  exit 0
fi
exec '$real_git' "\$@"
EOF
  chmod +x "$CASE_BIN/git"
}

# keeper_main_fixture: the main checkout the keeper reinstall hint is derived
# from (票 #201), as a fixture rather than the machine the tests run on:
# <case>/main with a fake git answering <case>/main/.git for --git-common-dir.
# Sets KEEPER_MAIN; a case that needs files there makes them itself. The fake
# git answers only --git-common-dir; --git-dir goes to the real git, and
# platform_is_linked_worktree judges the case linked only because the fixture
# directory differs from the real git dir. Keep that premise when changing the
# fixture (规格 #197 复审收尾 Standards 5).
keeper_main_fixture() {
  KEEPER_MAIN=$CASE_DIR/main
  mkdir -p "$KEEPER_MAIN/.git"
  # platform_main_checkout accepts the parent of `<main>/.git` only when it
  # looks like a checkout; install.sh is the marker (规格 #197 审查取舍项 2).
  printf '#!/usr/bin/env bash\n' > "$KEEPER_MAIN/install.sh"
  fake_git_common_dir "$KEEPER_MAIN/.git"
}

# make_checkout <dir>: a real, self-contained checkout of this tree, one file
# per tracked path and a fixture commit (no fake git). The keeper cases run
# doctor from it so `git rev-parse --git-common-dir` answers for real: a plain
# checkout says the relative `.git` doctor has to resolve against SKILL_DIR.
make_checkout() { # dir
  local dir=$1 f
  mkdir -p "$dir"
  git -C "$ROOT" -c core.quotePath=false ls-files | while IFS= read -r f; do
    [ -n "$f" ] || continue
    mkdir -p "$dir/$(dirname "$f")"
    cp "$ROOT/$f" "$dir/$f"
  done
  git -C "$dir" init -q
  git -C "$dir" add -A
  git -C "$dir" -c user.name='fixture' -c user.email='fixture@example.invalid' \
    -c commit.gpgsign=false -c core.hooksPath=/dev/null \
    commit -q -m 'fixture: checkout'
}

# A fake cygpath that translates the native paths a Windows keeper task stores
# (`cygpath -u`) into this case's POSIX paths, and fails every other request so
# callers fall back to the path as given (票 #201: native path -> POSIX path).
fake_cygpath() { # native-path posix-path
  [ -f "$CASE_DIR/cygpath.map" ] || : > "$CASE_DIR/cygpath.map"
  printf '%s\t%s\n' "$1" "$2" >> "$CASE_DIR/cygpath.map"
  cat > "$CASE_BIN/cygpath" <<'EOF'
#!/usr/bin/env bash
dir=$(cd "$(dirname "$0")/.." && pwd)
mode=${1:-} target=${2:-}
if [ "$mode" = -u ]; then
  while IFS="$(printf '\t')" read -r from to; do
    if [ "$from" = "$target" ]; then printf '%s\n' "$to"; exit 0; fi
  done < "$dir/cygpath.map"
fi
exit 1
EOF
  chmod +x "$CASE_BIN/cygpath"
}

# write_keeper_plist [script-path]: a launchd plist shaped the way install.sh
# --keeper writes it. With a script path it carries ProgramArguments pointing
# at it; without one it is a plist that exists but has no ProgramArguments, so
# the keeper check cannot read a script path.
write_keeper_plist() { # [script-path]
  mkdir -p "$CASE_HOME/Library/LaunchAgents"
  {
    printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>'
    printf '%s\n' '<plist version="1.0">'
    printf '%s\n' '<dict>'
    printf '%s\n' '  <key>Label</key>'
    printf '%s\n' '  <string>io.github.implement-spec-split.keeper</string>'
    if [ $# -gt 0 ]; then
      printf '%s\n' '  <key>ProgramArguments</key>'
      printf '%s\n' '  <array>'
      printf '%s\n' '    <string>/bin/bash</string>'
      printf '    <string>%s</string>\n' "$1"
      printf '%s\n' '    <string>--once</string>'
      printf '%s\n' '  </array>'
    fi
    printf '%s\n' '</dict>'
    printf '%s\n' '</plist>'
  } > "$CASE_HOME/Library/LaunchAgents/io.github.implement-spec-split.keeper.plist"
}

# write_keeper_task [arguments-text]: an schtasks task shaped like a real Task
# Scheduler XML export. With arguments text it carries <Arguments>; without one
# the task exists but has no <Arguments>, so the keeper check cannot read a
# script path.
write_keeper_task() { # [arguments-text]
  mkdir -p "$CASE_DIR/tasks"
  {
    printf '%s\n' '<?xml version="1.0" encoding="UTF-16"?>'
    printf '%s\n' '<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">'
    printf '%s\n' '  <Actions Context="Author">'
    printf '%s\n' '    <Exec>'
    printf '%s\n' '      <Command>C:/Program Files/Git/bin/bash.exe</Command>'
    if [ $# -gt 0 ]; then
      printf '      <Arguments>%s</Arguments>\n' "$1"
    fi
    printf '%s\n' '    </Exec>'
    printf '%s\n' '  </Actions>'
    printf '%s\n' '</Task>'
  } > "$CASE_DIR/tasks/io.github.implement-spec-split.keeper"
}

# Writes the stage route table the way `stage-route.sh preset
# no-claude-subscription` leaves it (票 #106; glm-5.3 since 规格 #167 票 #172):
# design, review and diagnosis on claude-glm/glm-5.3/high, no expiry, every
# other stage on its default.
write_no_subscription_preset() {
  printf 'design=claude-glm/glm-5.3/high\nreview=claude-glm/glm-5.3/high\ndiagnosis=claude-glm/glm-5.3/high\n' \
    > "$CASE_CLAUDE/state/stage-route"
}

# The table the preset wrote before 规格 #167 (票 #172): the same three lines
# on glm-5.4. It no longer counts as the preset on, and doctor names it.
write_old_no_subscription_preset() {
  printf 'design=claude-glm/glm-5.4/high\nreview=claude-glm/glm-5.4/high\ndiagnosis=claude-glm/glm-5.4/high\n' \
    > "$CASE_CLAUDE/state/stage-route"
}

# Three manually set glm-5.4 lines, each with an expiry. The preset never
# writes an expiry, so this is neither the preset on nor the old preset form.
write_timed_old_no_subscription_preset() {
  local until
  until=$(node -e 'console.log(Math.floor((Date.now() + 60 * 60000) / 1000))')
  printf 'design=claude-glm/glm-5.4/high@%s\nreview=claude-glm/glm-5.4/high@%s\ndiagnosis=claude-glm/glm-5.4/high@%s\n' "$until" "$until" "$until" \
    > "$CASE_CLAUDE/state/stage-route"
}

hook_settings() {
  HOOK_PATH=$1 MATCHER=$2 NODE_CMD=${3:-node} node - <<'NODE'
const path = require('path');
const hookPath = process.env.HOOK_PATH;
const normalized = process.platform === 'win32' && /^\/[A-Za-z]\//.test(hookPath)
  ? hookPath.replace(/^\/([A-Za-z])\//, '$1:/')
  : hookPath;
process.stdout.write(JSON.stringify({
  hooks: {
    PreToolUse: [{
      matcher: process.env.MATCHER,
      hooks: [{type: 'command', command: `${process.env.NODE_CMD} "${normalized}"`, timeout: 5}],
    }],
  },
}, null, 2) + '\n');
NODE
}

# Appends a subagent-guard PreToolUse entry (规格 #26) to the case's
# settings.json; a case written with hook_settings alone has delegate-guard only.
with_subagent_guard() { # path matcher [node-cmd]
  SETTINGS=$CASE_CLAUDE/settings.json HOOK_PATH=$1 MATCHER=$2 NODE_CMD=${3:-node} node - <<'NODE'
const fs = require('fs');
const file = process.env.SETTINGS;
const hookPath = process.env.HOOK_PATH;
const normalized = process.platform === 'win32' && /^\/[A-Za-z]\//.test(hookPath)
  ? hookPath.replace(/^\/([A-Za-z])\//, '$1:/')
  : hookPath;
let root = {};
try { root = JSON.parse(fs.readFileSync(file, 'utf8')); } catch {}
root.hooks = root.hooks || {};
root.hooks.PreToolUse = Array.isArray(root.hooks.PreToolUse) ? root.hooks.PreToolUse : [];
root.hooks.PreToolUse.push({
  matcher: process.env.MATCHER,
  hooks: [{type: 'command', command: `${process.env.NODE_CMD} "${normalized}"`, timeout: 5}],
});
fs.writeFileSync(file, JSON.stringify(root, null, 2) + '\n');
NODE
}

# Writes the settings.json of hooks/README.md's snippets: both hooks registered
# as `node ~/.claude/skills/implement-spec-split/hooks/<script>`, the ~ unquoted
# (the shell that runs the hook expands it), with the README's matchers.
tilde_hook_settings() {
  SETTINGS=$CASE_CLAUDE/settings.json node - <<'NODE'
const fs = require('fs');
const dir = '~/.claude/skills/implement-spec-split/hooks/';
const entry = (matcher, script) => ({
  matcher,
  hooks: [{type: 'command', command: `node ${dir}${script}`, timeout: 5}],
});
fs.writeFileSync(process.env.SETTINGS, JSON.stringify({
  hooks: {PreToolUse: [entry('Edit|Write|NotebookEdit|Bash', 'delegate-guard.js'), entry('Agent|Task', 'subagent-guard.js')]},
}, null, 2) + '\n');
NODE
}

# Drops the matcher of PreToolUse entry <n> (0-based): a hook registered for
# every tool (Claude Code reads a missing matcher as all tools) is recorded
# with an empty first column.
without_matcher() { # n
  INDEX=$1 SETTINGS=$CASE_CLAUDE/settings.json node - <<'NODE'
const fs = require('fs');
const root = JSON.parse(fs.readFileSync(process.env.SETTINGS, 'utf8'));
delete root.hooks.PreToolUse[Number(process.env.INDEX)].matcher;
fs.writeFileSync(process.env.SETTINGS, JSON.stringify(root, null, 2) + '\n');
NODE
}

# The locations install.sh reads (规格 #58 票 #65) are the case's own unless a
# case points them elsewhere: CASE_ISS_SKILLS_DIR / CASE_ISS_SETTINGS hold
# decoys in the test that doctor hands install.sh its own values, and
# CASE_ISS_EXPECTATIONS swaps in a fixture expectation list (empty = the
# built-in one). DELEGATE_GUARD_DISABLE is dropped: a dispatched session may
# carry DELEGATE_GUARD_DISABLE=1, and with it the guard allows every write, so
# the delegate-guard smoke test would read as a failure in every case.
# The launcher checks of 票 #109 read PATH and the key environment: the cases
# control both. ZHIPU_API_KEY / DEEPSEEK_API_KEY / XDG_CONFIG_HOME /
# ISS_BIN_DIR from the calling session would otherwise leak in, and after
# install.sh has run once claude-glm is on the machine's PATH; CASE_DOCTOR_ENV
# sets a variable for one case (a key), CASE_DOCTOR_PATH replaces PATH.
run_doctor() {
  local args=("$@")
  # shellcheck disable=SC2086
  env -u DELEGATE_GUARD_DISABLE -u ZHIPU_API_KEY -u DEEPSEEK_API_KEY -u XDG_CONFIG_HOME -u ISS_BIN_DIR -u ISS_LAUNCHER_DATA_DIR \
    HOME="$CASE_HOME" CLAUDE_CONFIG_DIR="$CASE_CLAUDE" CODEX_HOME="$CASE_CODEX" PATH="${CASE_DOCTOR_PATH:-$CASE_BIN:$PATH}" \
    ISS_SKILLS_DIR="${CASE_ISS_SKILLS_DIR:-$CASE_CLAUDE/skills}" ISS_CLAUDE_SETTINGS="${CASE_ISS_SETTINGS:-$CASE_CLAUDE/settings.json}" \
    ISS_CONFIG_EXPECTATIONS_FILE="${CASE_ISS_EXPECTATIONS-}" ${CASE_DOCTOR_ENV:-} \
    bash "$CASE_DOCTOR" "${args[@]}" > "$CASE_DIR/doctor.out" 2> "$CASE_DIR/doctor.err"
  RUN_EXIT=$?
}

run_doctor_without_codex() {
  local args=("$@")
  # shellcheck disable=SC2086
  env -u DELEGATE_GUARD_DISABLE -u ZHIPU_API_KEY -u DEEPSEEK_API_KEY -u XDG_CONFIG_HOME -u ISS_BIN_DIR -u ISS_LAUNCHER_DATA_DIR \
    HOME="$CASE_HOME" CLAUDE_CONFIG_DIR="$CASE_CLAUDE" CODEX_HOME="$CASE_CODEX" NODE_BIN="$NODE_BIN" \
    PATH="$CASE_SAFE_BIN:/usr/bin:/bin" \
    ISS_SKILLS_DIR="${CASE_ISS_SKILLS_DIR:-$CASE_CLAUDE/skills}" ISS_CLAUDE_SETTINGS="${CASE_ISS_SETTINGS:-$CASE_CLAUDE/settings.json}" \
    ISS_CONFIG_EXPECTATIONS_FILE="${CASE_ISS_EXPECTATIONS-}" ${CASE_DOCTOR_ENV:-} \
    bash "$CASE_DOCTOR" "${args[@]}" > "$CASE_DIR/doctor.out" 2> "$CASE_DIR/doctor.err"
  RUN_EXIT=$?
}

expect_exit() {
  local expected=$1 name=$2
  if [ "$RUN_EXIT" -eq "$expected" ]; then
    record PASS "$name"
  else
    record FAIL "$name" "exit=$RUN_EXIT, expected=$expected; $(tail -n 2 "$CASE_DIR/doctor.err" 2>/dev/null)"
  fi
}

# The needle TEXT is handed to node through the environment, and MSYS rewrites
# environment values that begin with `/` into a Windows form before a native
# program reads them -- a needle like /tmp/... or /c/... would arrive spelled
# as a path under the Git installation root and never match the JSON (票 #291).
# MSYS2_ENV_CONV_EXCL excludes exactly the needle variables; OUT_FILE stays on
# the conversion path, where the rewrite is what makes it readable at all.
# The exclusion list is semicolon-separated (msys2 environ.cc splits it on
# ';'); the r0 colon spelling named one never-matching token, so the needles
# kept arriving rewritten and every hint assertion stayed red on Windows
# (票 #302 平台 CI fix r1).
expect_has() {
  local level=$1 text=$2 name=$3
  MSYS2_ENV_CONV_EXCL='TEXT;LEVEL' OUT_FILE=$CASE_DIR/doctor.out LEVEL=$level TEXT=$text node - <<'NODE' && record PASS "$name" || record FAIL "$name" "missing [$level] $text"
const out = JSON.parse(require('fs').readFileSync(process.env.OUT_FILE, 'utf8'));
process.exit(out.checks.some(c => c.level === process.env.LEVEL && c.message.includes(process.env.TEXT)) ? 0 : 1);
NODE
}

expect_hint() {
  local level=$1 text=$2 name=$3
  MSYS2_ENV_CONV_EXCL='TEXT;LEVEL' OUT_FILE=$CASE_DIR/doctor.out LEVEL=$level TEXT=$text node - <<'NODE' && record PASS "$name" || record FAIL "$name" "missing [$level] hint $text"
const out = JSON.parse(require('fs').readFileSync(process.env.OUT_FILE, 'utf8'));
process.exit(out.checks.some(c => c.level === process.env.LEVEL && (c.hint || '').includes(process.env.TEXT)) ? 0 : 1);
NODE
}

expect_none() {
  local level=$1 name=$2
  OUT_FILE=$CASE_DIR/doctor.out LEVEL=$level node - <<'NODE' && record PASS "$name" || record FAIL "$name" "unexpected [$level]"
const out = JSON.parse(require('fs').readFileSync(process.env.OUT_FILE, 'utf8'));
process.exit(out.checks.some(c => c.level === process.env.LEVEL) ? 1 : 0);
NODE
}

expect_without() {
  local level=$1 text=$2 name=$3
  # Same needle protection as expect_has/expect_hint above (票 #291).
  MSYS2_ENV_CONV_EXCL='TEXT;LEVEL' OUT_FILE=$CASE_DIR/doctor.out LEVEL=$level TEXT=$text node - <<'NODE' && record PASS "$name" || record FAIL "$name" "unexpected [$level] $text"
const out = JSON.parse(require('fs').readFileSync(process.env.OUT_FILE, 'utf8'));
process.exit(out.checks.some(c => c.level === process.env.LEVEL && c.message.includes(process.env.TEXT)) ? 1 : 0);
NODE
}

# summary counts every check by level, the install check's rows included.
expect_summary() { # name
  OUT_FILE=$CASE_DIR/doctor.out node - <<'NODE' && record PASS "$1" || record FAIL "$1" "summary does not match the checks"
const out = JSON.parse(require('fs').readFileSync(process.env.OUT_FILE, 'utf8'));
const tally = {pass: 0, warn: 0, fail: 0, info: 0};
for (const c of out.checks) tally[c.level.toLowerCase()] += 1;
process.exit(Object.keys(tally).every(k => tally[k] === out.summary[k]) ? 0 : 1);
NODE
}

# Everything under the case's HOME -- settings.json and the skills directory
# included -- as one line per entry: kind, path, link text or content hash.
# Compared before and after doctor ran (规格 #58 票 #65: doctor changes nothing).
snapshot_home() {
  HOME_DIR=$CASE_HOME node - <<'NODE'
const fs = require('fs'), path = require('path'), crypto = require('crypto');
const root = process.env.HOME_DIR, lines = [];
const walk = dir => {
  for (const name of fs.readdirSync(dir).sort()) {
    const full = path.join(dir, name), rel = path.relative(root, full), st = fs.lstatSync(full);
    if (st.isSymbolicLink()) lines.push(`l ${rel} -> ${fs.readlinkSync(full)}`);
    else if (st.isDirectory()) { lines.push(`d ${rel}`); walk(full); }
    else lines.push(`f ${rel} ${crypto.createHash('sha256').update(fs.readFileSync(full)).digest('hex')}`);
  }
};
walk(root);
console.log(lines.join('\n'));
NODE
}

remember_home() { HOME_BEFORE=$(snapshot_home); }

expect_home_unchanged() { # name
  local now
  now=$(snapshot_home)
  if [ "$now" = "$HOME_BEFORE" ]; then
    record PASS "$1"
  else
    record FAIL "$1" "$(diff <(printf '%s\n' "$HOME_BEFORE") <(printf '%s\n' "$now") | head -n 6 | tr '\n' '|')"
  fi
}

# install.sh in install mode backs settings.json up to <its directory>/backups/;
# doctor never runs that mode, so the directory must not appear.
expect_no_backups() { # name
  if [ -e "$CASE_CLAUDE/backups" ]; then
    record FAIL "$1" "$CASE_CLAUDE/backups exists"
  else
    record PASS "$1"
  fi
}

free_port() {
  node -e 'const n=require("net"),s=n.createServer();s.listen(0,"127.0.0.1",()=>{console.log(s.address().port);s.close()})'
}

start_listener() {
  LISTEN_PORT=$1
  LISTEN_PID_FILE=$CASE_DIR/listener.pid
  PORT=$LISTEN_PORT node - > "$CASE_DIR/listener.ready" <<'NODE' &
const net = require('net');
const server = net.createServer();
server.listen(Number(process.env.PORT), '127.0.0.1', () => console.log('ready'));
NODE
  LISTENER_PID=$!
  printf '%s\n' "$LISTENER_PID" > "$LISTEN_PID_FILE"
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    [ -s "$CASE_DIR/listener.ready" ] && break
    sleep 0.1
  done
}

stop_listener() {
  if [ -f "$LISTEN_PID_FILE" ]; then
    kill "$(cat "$LISTEN_PID_FILE")" 2>/dev/null || true
    wait "$(cat "$LISTEN_PID_FILE")" 2>/dev/null || true
  fi
}

# 1. Correct full configuration.
new_case
run_doctor --json
expect_exit 0 "full configuration has no FAIL exit"
expect_none FAIL "full configuration has no FAIL"
expect_has PASS "覆盖 Edit 和 Write" "full configuration matcher covers Edit and Write"
expect_has PASS "覆盖 Bash" "full configuration matcher covers Bash"
expect_has PASS "delegate-guard 冒烟测试" "full configuration smoke hook"
expect_has PASS "已注册 subagent-guard" "full configuration registers subagent-guard"
expect_has PASS "subagent-guard matcher 覆盖 Agent" "full configuration subagent-guard matcher covers Agent"
expect_has PASS "subagent-guard 冒烟测试" "full configuration subagent-guard smoke"
# The install check (规格 #58 票 #65): every skill linked, the expectation met,
# so one PASS, and summary counts it. The skill directory is this checkout, not
# ~/.claude/skills/implement-spec-split, so that WARN's hint names install.sh.
expect_has PASS "本机安装与仓库期望一致" "full configuration: the install check passes"
expect_summary "full configuration: summary counts every check, the install check included"
expect_hint WARN "运行 install.sh 建链" "the skill-directory hint points at install.sh"

# 2. Stage 3 entirely absent.
new_case
rm -f "$CASE_CLAUDE/settings.json" "$CASE_CLAUDE/CLAUDE.md"
run_doctor --json
expect_exit 0 "unconfigured stage 3 has no FAIL exit"
expect_none FAIL "unconfigured stage 3 has no FAIL"
expect_has INFO "阶段 3 未配置" "unconfigured stage 3 reports INFO"

# 3. Hook only.
new_case
rm -f "$CASE_CLAUDE/CLAUDE.md"
run_doctor --json
expect_exit 1 "half-configured stage 3 exits 1"
expect_has FAIL "只配置了一半" "half-configured stage 3 reports FAIL"

# 4. Hook path does not exist.
new_case
hook_settings "$CASE_DIR/missing/delegate-guard.js" 'Edit|Write|NotebookEdit' > "$CASE_CLAUDE/settings.json"
run_doctor --json
expect_exit 1 "missing hook path exits 1"
expect_has FAIL "delegate-guard.js 不存在" "missing hook path reports FAIL"

# 5. Matcher only covers Bash.
new_case
hook_settings "$ROOT/hooks/delegate-guard.js" 'Bash' > "$CASE_CLAUDE/settings.json"
run_doctor --json
expect_exit 1 "Bash-only matcher exits 1"
expect_has FAIL "未同时覆盖 Edit 和 Write" "Bash-only matcher reports FAIL"

# 5b. Hook command runs node by absolute path (Homebrew on macOS).
new_case
hook_settings "$ROOT/hooks/delegate-guard.js" 'Edit|Write|NotebookEdit' /opt/homebrew/bin/node > "$CASE_CLAUDE/settings.json"
run_doctor --json
expect_has PASS "delegate-guard.js 存在" "absolute node path in hook command is parsed"

# 5c. Matcher covers Edit and Write but not Bash (local install drift).
new_case
hook_settings "$ROOT/hooks/delegate-guard.js" 'Edit|Write|NotebookEdit' > "$CASE_CLAUDE/settings.json"
SETTINGS_BEFORE=$(cat "$CASE_CLAUDE/settings.json")
# The install check (规格 #58 票 #65) reports the same drift as a FAIL of its
# own -- install.sh would add Bash after a backup -- next to doctor's own check.
remember_home
run_doctor --json
expect_exit 1 "matcher without Bash exits 1"
expect_has PASS "覆盖 Edit 和 Write" "matcher without Bash still passes the Edit and Write check"
expect_has FAIL "未覆盖 Bash" "matcher without Bash reports FAIL"
expect_hint FAIL "hooks/README.md" "matcher without Bash hints at hooks/README.md"
expect_hint FAIL "docs/setup.md" "matcher without Bash hints at docs/setup.md"
expect_has FAIL "delegate-guard-matcher 未满足" "matcher without Bash: the install check reports FAIL too"
expect_hint FAIL "运行 install.sh（落地时会自动运行）" "matcher without Bash: the install check hints at install.sh"
expect_summary "matcher without Bash: summary counts every check, the install check included"
if [ "$(cat "$CASE_CLAUDE/settings.json")" = "$SETTINGS_BEFORE" ]; then
  record PASS "doctor leaves settings.json unchanged"
else
  record FAIL "doctor leaves settings.json unchanged" "settings.json was modified"
fi
expect_home_unchanged "matcher without Bash: doctor leaves the whole HOME byte for byte unchanged"
expect_no_backups "matcher without Bash: doctor creates no backups directory"

# 5d. delegate-guard only: an install from before 规格 #26 has no
# subagent-guard; that is a WARN, never a FAIL.
new_case
hook_settings "$ROOT/hooks/delegate-guard.js" 'Edit|Write|NotebookEdit|Bash' > "$CASE_CLAUDE/settings.json"
run_doctor --json
expect_exit 0 "without subagent-guard has no FAIL exit"
expect_none FAIL "without subagent-guard reports no FAIL"
expect_has WARN "未注册 subagent-guard" "without subagent-guard reports WARN"
expect_hint WARN "docs/setup.md" "without subagent-guard hints at docs/setup.md"

# 5e. subagent-guard on a matcher that does not cover Agent: it never fires.
new_case
hook_settings "$ROOT/hooks/delegate-guard.js" 'Edit|Write|NotebookEdit|Bash' > "$CASE_CLAUDE/settings.json"
with_subagent_guard "$ROOT/hooks/subagent-guard.js" 'Task'
run_doctor --json
expect_exit 1 "subagent-guard matcher without Agent exits 1"
expect_has PASS "已注册 subagent-guard" "subagent-guard matcher without Agent is still registered"
expect_has FAIL "未覆盖 Agent" "subagent-guard matcher without Agent reports FAIL"
expect_hint FAIL "hooks/README.md" "subagent-guard matcher without Agent hints at hooks/README.md"

# 5f. subagent-guard path does not exist.
new_case
hook_settings "$ROOT/hooks/delegate-guard.js" 'Edit|Write|NotebookEdit|Bash' > "$CASE_CLAUDE/settings.json"
with_subagent_guard "$CASE_DIR/missing/subagent-guard.js" 'Agent|Task'
run_doctor --json
expect_exit 1 "missing subagent-guard path exits 1"
expect_has FAIL "subagent-guard.js 不存在" "missing subagent-guard path reports FAIL"

# 5g. Hooks registered the way hooks/README.md's snippets have them: `node ~/…`
# with the ~ unquoted. The hook runs (the shell expands it), so doctor expands
# it too and judges the files present instead of "does not exist". The hooks
# live in a real copy of the skill directory, so the fixture's link goes first:
# through it, mkdir -p would land in this checkout's hooks/ and cp would write
# there. rm takes the link, never its target. The copy is not the main
# checkout, which the install check reports as a WARN (install.sh never touches
# a real directory), not a FAIL.
new_case
if platform_is_dir_link "$CASE_CLAUDE/skills/implement-spec-split"; then platform_unlink_dir "$CASE_CLAUDE/skills/implement-spec-split"; fi
mkdir -p "$CASE_CLAUDE/skills/implement-spec-split/hooks"
cp "$ROOT/hooks/delegate-guard.js" "$ROOT/hooks/lib-shell.js" "$ROOT/hooks/lib-transcript.js" \
  "$ROOT/hooks/subagent-guard.js" "$CASE_CLAUDE/skills/implement-spec-split/hooks/"
tilde_hook_settings
run_doctor --json
expect_exit 0 "hooks registered with ~/ have no FAIL exit"
expect_none FAIL "hooks registered with ~/ report no FAIL"
expect_has PASS "delegate-guard.js 存在" "a ~/ delegate-guard.js path is judged present"
expect_has PASS "subagent-guard.js 存在" "a ~/ subagent-guard.js path is judged present"
expect_has PASS "delegate-guard 冒烟测试" "a ~/ delegate-guard.js path runs for the smoke test"
expect_has PASS "subagent-guard 冒烟测试" "a ~/ subagent-guard.js path runs for the smoke test"
expect_has WARN "是真实目录不是软链" "a ~/ skill directory is a real copy: the install check reports WARN, not FAIL"

# 5h. A PreToolUse entry without a matcher is recorded with an empty first
# column: the command must stay in its own column and the hook read as
# registered (a tab separator folded the two and called it unregistered). The
# blank matcher is every tool, so the coverage checks pass too, and doctor
# must not die on the empty pattern list.
new_case
without_matcher 1
run_doctor --json
expect_exit 0 "subagent-guard without a matcher has no FAIL exit"
expect_none FAIL "subagent-guard without a matcher reports no FAIL"
expect_has PASS "已注册 subagent-guard" "subagent-guard without a matcher is still registered"
expect_has PASS "subagent-guard.js 存在" "subagent-guard without a matcher: its command is still read"
expect_has PASS "subagent-guard matcher 覆盖 Agent" "a blank matcher covers Agent"
expect_without WARN "未注册 subagent-guard" "subagent-guard without a matcher is not called unregistered"

# 5i. delegate-guard registered without a matcher: every tool, so all three
# coverage checks pass.
new_case
without_matcher 0
run_doctor --json
expect_exit 0 "delegate-guard without a matcher has no FAIL exit"
expect_none FAIL "delegate-guard without a matcher reports no FAIL"
expect_has PASS "覆盖 Edit 和 Write" "a blank matcher covers Edit and Write"
expect_has PASS "覆盖 Bash" "a blank matcher covers Bash"
expect_has PASS "delegate-guard.js 存在" "delegate-guard without a matcher: its command is still read"

# 6. Installed rule version is v0.
new_case
printf '<!-- opus-codex-division: v0 -->\n' > "$CASE_CLAUDE/CLAUDE.md"
run_doctor --json
expect_exit 0 "stale rule version exits 0"
expect_has WARN "模板是 v3" "stale rule version reports WARN"

# 7. Unverified codex version.
new_case
run_doctor --json
FAKE_CODEX_VERSION=0.170.0 run_doctor --json
expect_exit 0 "codex 0.170.0 exits 0"
expect_has WARN "未经验证" "codex 0.170.0 reports WARN"

# 8. codex absent while stage 3 configured.
new_case
rm -f "$CASE_BIN/codex"
run_doctor_without_codex --json
expect_exit 1 "missing codex with stage 3 exits 1"
expect_has FAIL "codex 未安装" "missing codex with stage 3 reports FAIL"

# 9. codex absent without stage 3.
new_case
rm -f "$CASE_BIN/codex" "$CASE_CLAUDE/settings.json" "$CASE_CLAUDE/CLAUDE.md"
run_doctor_without_codex --json
expect_exit 0 "missing codex without stage 3 exits 0"
expect_none FAIL "missing codex without stage 3 has no FAIL"
expect_has WARN "codex 未安装" "missing codex without stage 3 reports WARN"

# 10. Loopback URL on an idle port.
new_case
IDLE_PORT=$(free_port)
printf '%s\n' "base_url = 'http://127.0.0.1:$IDLE_PORT/v1'" > "$CASE_CODEX/config.toml"
printf '\n%s\n' '[model_providers.custom]' >> "$CASE_CODEX/config.toml"
printf '%s\n' 'name = "custom"' >> "$CASE_CODEX/config.toml"
printf '%s\n' "base_url = 'http://127.0.0.1:$IDLE_PORT/v1'" >> "$CASE_CODEX/config.toml"
run_doctor --json
expect_exit 1 "idle local proxy exits 1"
expect_has FAIL "本地代理" "idle local proxy reports FAIL"

# 11. Loopback URL on a listening port.
new_case
LIVE_PORT=$(free_port)
start_listener "$LIVE_PORT"
printf '\n%s\n' '[model_providers.custom]' > "$CASE_CODEX/config.toml"
printf '%s\n' 'name = "custom"' >> "$CASE_CODEX/config.toml"
printf '%s\n' "base_url = 'http://127.0.0.1:$LIVE_PORT/v1'" >> "$CASE_CODEX/config.toml"
run_doctor --json
expect_exit 0 "listening local proxy exits 0"
expect_has PASS "可达" "listening local proxy reports PASS"
stop_listener

# 12. Preflight disabled.
new_case
CODEX_WORKER_PREFLIGHT=off run_doctor --json
expect_exit 0 "disabled preflight exits 0"
expect_has INFO "预检已通过环境变量关闭" "disabled preflight reports INFO"

# 13. Unexpired override.
new_case
node -e 'console.log(Math.floor((Date.now() + 60 * 60000) / 1000))' > "$CASE_CLAUDE/state/allow-direct-edit"
run_doctor --json
expect_exit 0 "active override exits 0"
expect_has WARN "例外开关绕过" "active override reports WARN"

# 14. Today's hook error log.
new_case
date -u '+%Y-%m-%dT%H:%M:%SZ error delegate-guard failed open: test' > "$CASE_CLAUDE/state/delegate-guard.log"
run_doctor --json
expect_exit 0 "recent hook error exits 0"
expect_has WARN "有 error" "recent hook error reports WARN"

# 15. Plugin file absent.
new_case
rm -f "$CASE_CLAUDE/plugins/installed_plugins.json"
run_doctor --json
expect_exit 0 "missing plugin file exits 0"
expect_has WARN "未找到 mattpocock-skills" "missing plugin file reports WARN"

# 16. English output contains no CJK characters.
new_case
run_doctor --json --lang en
expect_exit 0 "English output exits 0"
OUT_FILE=$CASE_DIR/doctor.out node - <<'NODE' && record PASS "English output has no Chinese" || record FAIL "English output has no Chinese" "CJK character found"
const out = require('fs').readFileSync(process.env.OUT_FILE, 'utf8');
process.exit(/[\u3400-\u9fff]/.test(out) ? 1 : 0);
NODE

# 17. Unknown argument.
new_case
run_doctor --unknown
expect_exit 64 "unknown argument exits 64"

# The install check (规格 #58 票 #65): doctor runs install.sh --check --json,
# which is read-only, and translates what it finds. A skill link install.sh
# would make is a WARN that points at install.sh; doctor itself leaves the
# link missing and everything under the HOME as it was.

# 18. One skill link missing.
new_case
platform_unlink_dir "$CASE_CLAUDE/skills/grill-router"
remember_home
run_doctor --json
expect_exit 0 "a missing skill link exits 0"
expect_has WARN "grill-router 未安装" "a missing skill link is reported as WARN"
expect_hint WARN "运行 install.sh（落地时会自动运行）" "a missing skill link hints at install.sh"
expect_none FAIL "a missing skill link is no FAIL"
expect_without PASS "本机安装与仓库期望一致" "a missing skill link: the install check does not pass"
expect_summary "a missing skill link: summary counts every check, the install check included"
expect_home_unchanged "a missing skill link: doctor leaves the whole HOME byte for byte unchanged"
expect_no_backups "a missing skill link: doctor creates no backups directory"

# 19. A skill link pointing at another checkout (another clone).
new_case
mkdir -p "$CASE_DIR/other-checkout/grill-router"
platform_unlink_dir "$CASE_CLAUDE/skills/grill-router"
platform_link_dir "$CASE_DIR/other-checkout/grill-router" "$CASE_CLAUDE/skills/grill-router"
remember_home
run_doctor --json
expect_exit 0 "a skill link pointing elsewhere exits 0"
expect_has WARN "grill-router 软链指错" "a skill link pointing elsewhere is reported as WARN"
expect_hint WARN "运行 install.sh（落地时会自动运行）" "a skill link pointing elsewhere hints at install.sh"
expect_none FAIL "a skill link pointing elsewhere is no FAIL"
expect_home_unchanged "a skill link pointing elsewhere: doctor leaves the link alone"

# 20. doctor hands install.sh its own settings.json and skills directory: the
# values of ISS_SKILLS_DIR / ISS_CLAUDE_SETTINGS in doctor's environment (an
# empty skills directory; a settings.json whose hook matcher lacks Bash) are
# not what gets checked.
new_case
mkdir -p "$CASE_DIR/decoy/skills"
printf '%s\n' '{"hooks":{"PreToolUse":[{"matcher":"Edit|Write","hooks":[{"type":"command","command":"node \"/nowhere/delegate-guard.js\""}]}]}}' > "$CASE_DIR/decoy/settings.json"
CASE_ISS_SKILLS_DIR=$CASE_DIR/decoy/skills CASE_ISS_SETTINGS=$CASE_DIR/decoy/settings.json run_doctor --json
expect_exit 0 "outer ISS_* values do not make doctor check the wrong places"
expect_has PASS "本机安装与仓库期望一致" "doctor passes its own skills directory and settings.json to install.sh"
expect_without WARN "未安装" "an outer ISS_SKILLS_DIR is not what doctor checks"
expect_none FAIL "an outer ISS_CLAUDE_SETTINGS is not what doctor checks"

# 21. install.sh cannot run (its expectation list is unreadable: exit 2): one
# WARN says the install state is unknown, and doctor carries on.
new_case
CASE_ISS_EXPECTATIONS=$CASE_DIR/no-such-expectations.json run_doctor --json
expect_exit 0 "install.sh exiting 2 is a WARN, not a crash"
expect_has WARN "install.sh --check 跑不起来" "install.sh exiting 2 is reported as WARN"
expect_none FAIL "install.sh exiting 2 is no FAIL"
expect_without PASS "本机安装与仓库期望一致" "install.sh exiting 2: the install check does not pass"

# 22. An unexecuted loosening (a fixture expectation list with a loosen item:
# NotebookEdit must not be in the matcher). install.sh never applies it, so the
# hint does not promise that running install.sh will.
new_case
cat > "$CASE_DIR/loosen.json" <<'JSON'
[{"id":"no-notebook-edit","direction":"loosen","check":{"type":"preToolUseMatcher","hook":"delegate-guard.js","exclude":["NotebookEdit"]},"fix":"append-matcher-tools"}]
JSON
CASE_ISS_EXPECTATIONS=$CASE_DIR/loosen.json run_doctor --json
expect_exit 0 "an unexecuted loosening exits 0"
expect_has WARN "放宽项 no-notebook-edit 未执行" "an unexecuted loosening is reported as WARN"
expect_hint WARN "手工" "an unexecuted loosening points at a manual change, not at install.sh"
expect_none FAIL "an unexecuted loosening is no FAIL"

# The No-subscription preset (票 #106). With the stage routes on the preset the
# machine has no official claude route, so a global CLAUDE.md without the
# official division marker is not half-configured, and a GLM division marker
# (train3060's `glm-agent-division: v2`) is neither a missing marker nor a
# template that is out of date. With the preset off both stay as they were.

# 23. Preset on, no global CLAUDE.md at all.
new_case
rm -f "$CASE_CLAUDE/CLAUDE.md"
write_no_subscription_preset
run_doctor --json
expect_exit 0 "preset on without CLAUDE.md has no FAIL exit"
expect_none FAIL "preset on without CLAUDE.md reports no FAIL"
expect_without FAIL "缺少全局 CLAUDE.md 分工标记" "preset on without CLAUDE.md is not half-configured"

# 24. Preset on, the GLM division marker train3060 keeps.
new_case
printf '<!-- glm-agent-division: v2 -->\n' > "$CASE_CLAUDE/CLAUDE.md"
write_no_subscription_preset
run_doctor --json
expect_exit 0 "preset on with the GLM marker has no FAIL exit"
expect_none FAIL "preset on with the GLM marker reports no FAIL"
expect_without FAIL "缺少全局 CLAUDE.md 分工标记" "preset on with the GLM marker is not half-configured"
expect_without WARN "模板是" "preset on with the GLM marker is not a stale template"

# 25. Preset off, the GLM division marker: the original verdict stands.
new_case
printf '<!-- glm-agent-division: v2 -->\n' > "$CASE_CLAUDE/CLAUDE.md"
run_doctor --json
expect_exit 1 "preset off with the GLM marker still exits 1"
expect_has FAIL "只配置了一半" "preset off with the GLM marker is still half-configured"

# 26. Preset off, no global CLAUDE.md: the original verdict stands (case 3).
new_case
rm -f "$CASE_CLAUDE/CLAUDE.md"
run_doctor --json
expect_exit 1 "preset off without CLAUDE.md still exits 1"
expect_has FAIL "只配置了一半" "preset off without CLAUDE.md is still half-configured"

# 27. Preset on, the official marker in place and current: the version is still
# judged by the official marker, so it passes as before.
new_case
write_no_subscription_preset
run_doctor --json
expect_exit 0 "preset on with a current official marker exits 0"
expect_has PASS "全局分工规则版本为 v3" "preset on with a current official marker still passes the version check"
expect_without WARN "旧版" "the current preset table is not reported as the old form"

# 27a. The old preset table (three glm-5.4 lines) no longer counts as the
# preset on: doctor names it and gives the switch command, and the
# half-configured check stands as it would without the preset.
new_case
rm -f "$CASE_CLAUDE/CLAUDE.md"
write_old_no_subscription_preset
run_doctor --json
expect_exit 1 "an old preset table without CLAUDE.md still exits 1"
expect_has WARN "旧版" "an old preset table is reported as the old form"
expect_has WARN "手工设置的 glm-5.4 三行（任意 effort、未写到期字段）也会触发本告警" "the old-form warning notes a manually set untimed glm-5.4 table triggers it too"
expect_hint WARN "stage-route.sh preset no-claude-subscription" "the old preset warning gives the switch command"
expect_has FAIL "只配置了一半" "an old preset table still triggers the half-configured check"

# 27b. The old preset table with the official current marker: no FAIL, the
# old-form warning still stands.
new_case
write_old_no_subscription_preset
run_doctor --json
expect_exit 0 "an old preset table with a current official marker exits 0"
expect_has WARN "旧版" "an old preset table with the official marker is still reported as the old form"
expect_hint WARN "stage-route.sh preset no-claude-subscription" "the old-form warning still gives the switch command"

# 27c. Three manually set glm-5.4 lines, each with an expiry: the preset never
# writes an expiry, so a timed table is a manual setting. It is neither the
# preset on nor the old form: no old-form WARN, and the half-configured check
# stands as without the preset.
new_case
rm -f "$CASE_CLAUDE/CLAUDE.md"
write_timed_old_no_subscription_preset
run_doctor --json
expect_exit 1 "a timed glm-5.4 table without CLAUDE.md still exits 1"
expect_without WARN "旧版" "a timed glm-5.4 table is not reported as the old form"
expect_has FAIL "只配置了一半" "a timed glm-5.4 table still triggers the half-configured check"


# --- 28. The launchers and the key (规格 #104 票 #109) ------------------------
# doctor reports three things and points at the repair: the three launchers on
# PATH, openclaude wired to claude-flash, and the ZHIPU key (environment
# variable or the conventional file). None of them is a FAIL. install.sh's own
# launcher rows are skipped, so a missing launcher in --check never becomes the
# unknown-group FAIL the translation would otherwise produce.

# 28a. Nothing installed: a PATH without the machine's own launchers and
# openclaude (but with node, codex and the tools), a HOME without a key.
new_case
CASE_DOCTOR_PATH="$CASE_BIN:$CASE_SAFE_BIN:/usr/bin:/bin" run_doctor --json
expect_exit 0 "without launchers or a key there is no FAIL exit"
expect_none FAIL "install.sh launcher rows are skipped by doctor, not turned into FAILs"
expect_has WARN "启动器不在 PATH 上" "missing launchers are a WARN"
expect_hint WARN "install.sh" "missing launchers point at install.sh"
expect_has WARN "缺 claude-glm、claude-flash、claude-deepseek" "the missing-launcher row names all three"
expect_has WARN "openclaude 不在 PATH 上" "an absent openclaude is a WARN"
expect_hint WARN "指向 claude-flash 的垫片" "an absent openclaude points at the shim install.sh makes"
expect_has WARN "claude-glm / claude-flash 没有可用密钥" "no key anywhere is a WARN"
expect_hint WARN "ZHIPU_API_KEY" "the missing-key row gives the environment-variable way"
expect_hint WARN "/implement-spec-split/keys/zhipu" "the missing-key row gives the key-file way"
expect_has INFO "claude-deepseek 没有配置密钥" "the optional DeepSeek key is only an INFO"
expect_summary "launcher checks: summary counts every check"

# 28b. Installed and wired: the three launchers on PATH, our openclaude shim,
# the key in the environment.
new_case
for name in claude-glm claude-flash claude-deepseek; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$CASE_BIN/$name"
  chmod +x "$CASE_BIN/$name"
done
printf '#!/usr/bin/env bash\n# installed by implement-spec-split: openclaude -> claude-flash\nexec claude-flash "$@"\n' > "$CASE_BIN/openclaude"
chmod +x "$CASE_BIN/openclaude"
CASE_DOCTOR_ENV="ZHIPU_API_KEY=test-key" run_doctor --json
expect_exit 0 "launchers, openclaude and a key have no FAIL exit"
expect_has PASS "启动器都在 PATH 上" "the three launchers on PATH are a PASS"
expect_has PASS "openclaude 接到 claude-flash" "our openclaude shim is a PASS"
expect_has PASS "密钥来自 ZHIPU_API_KEY" "the key in the environment is a PASS"
expect_without WARN "启动器不在 PATH 上" "installed launchers are not called missing"

# 28c. A real openclaude that is not ours: WARN with the Orca command override,
# never changed.
new_case
for name in claude-glm claude-flash claude-deepseek; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$CASE_BIN/$name"
  chmod +x "$CASE_BIN/$name"
done
printf '#!/usr/bin/env bash\nexec something-else "$@"\n' > "$CASE_BIN/openclaude"
chmod +x "$CASE_BIN/openclaude"
cp "$CASE_BIN/openclaude" "$CASE_DIR/openclaude.before"
CASE_DOCTOR_ENV="ZHIPU_API_KEY=test-key" run_doctor --json
expect_has WARN "openclaude 没有接到 claude-flash" "a foreign openclaude is a WARN"
expect_hint WARN "Orca 设置 → Agents → OpenClaude 的命令覆盖" "a foreign openclaude points at the Orca command override"
if cmp -s "$CASE_BIN/openclaude" "$CASE_DIR/openclaude.before"; then
  record PASS "doctor leaves a foreign openclaude alone"
else
  record FAIL "doctor leaves a foreign openclaude alone" "$(cat "$CASE_BIN/openclaude")"
fi

# 28d. The key from the conventional file (no environment variable).
new_case
mkdir -p "$CASE_HOME/.config/implement-spec-split/keys"
printf 'file-key\n' > "$CASE_HOME/.config/implement-spec-split/keys/zhipu"
run_doctor --json
expect_has PASS "密钥来自" "the key in the conventional file is a PASS"
expect_without WARN "没有可用密钥" "a key file is not called missing"

# --- 29. keeper (规格 #104 票 #111, 规格 #197 票 #201) -----------------------
# keeper is opt-in: no schedule is a WARN with the command that installs it. A
# schedule whose registered script is gone is a FAIL (票 #201); a schedule whose
# script path cannot be read is a WARN, never a false PASS.

# 29a. macOS, nothing installed (the case's HOME has no plist). The platform is
# pinned instead of read from the host: the keeper schedule is a launchd plist
# on macOS and an schtasks task on Windows (29c), while Linux has no keeper
# mechanism at all (29d). An unpinned case would assert the macOS advice on a
# Linux runner, where doctor rightly reports the unsupported platform.
new_case
fake_uname Darwin
run_doctor --json
expect_exit 0 "without keeper there is no FAIL exit"
expect_none FAIL "a missing keeper is no FAIL"
# The title and the hint name the main checkout's rerun command, spelled
# `bash "<main>/install.sh" --keeper` when the main checkout can be told (the
# literal form only otherwise), under one wording (规格 #197 拍板修复 Standards
# 5). This case has no fake git, so the expected main checkout is computed from
# git directly -- the parent of `rev-parse --path-format=absolute
# --git-common-dir` when it ends in `.git`, the checkout itself otherwise, the
# two cases platform_main_checkout now separates (拍板 A) -- rather than by
# calling the function under test, which would make the assertion true even if
# that derivation broke and always answered nothing (规格 #197 审查三轮
# Standards 3).
KEEPER_MISSING_MAIN=
if KEEPER_MISSING_COMMON=$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) \
  && KEEPER_MISSING_GITDIR=$(git -C "$ROOT" rev-parse --path-format=absolute --git-dir 2>/dev/null); then
  KEEPER_MISSING_COMMON=$(cd "$KEEPER_MISSING_COMMON" 2>/dev/null && pwd -P) || KEEPER_MISSING_COMMON=
  KEEPER_MISSING_GITDIR=$(cd "$KEEPER_MISSING_GITDIR" 2>/dev/null && pwd -P) || KEEPER_MISSING_GITDIR=
  if [ -n "$KEEPER_MISSING_COMMON" ] && [ -n "$KEEPER_MISSING_GITDIR" ]; then
    if [ "$KEEPER_MISSING_GITDIR" = "$KEEPER_MISSING_COMMON" ]; then
      # not a linked worktree: this checkout's physical toplevel is its own main
      # checkout, provided it looks like one (install.sh is there) (拍板 A)
      KEEPER_MISSING_TOP=$(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null) || KEEPER_MISSING_TOP=
      if [ -n "$KEEPER_MISSING_TOP" ]; then
        KEEPER_MISSING_TOP=$(cd "$KEEPER_MISSING_TOP" 2>/dev/null && pwd -P) || KEEPER_MISSING_TOP=
        if [ -n "$KEEPER_MISSING_TOP" ] && [ -f "$KEEPER_MISSING_TOP/install.sh" ]; then
          KEEPER_MISSING_MAIN=$KEEPER_MISSING_TOP
        fi
      fi
    else
      case "$KEEPER_MISSING_COMMON" in
        */.git)
          KEEPER_MISSING_PARENT=${KEEPER_MISSING_COMMON%/.git}
          [ -f "$KEEPER_MISSING_PARENT/install.sh" ] && KEEPER_MISSING_MAIN=$KEEPER_MISSING_PARENT
          ;;
      esac
    fi
  fi
fi
if [ -n "$KEEPER_MISSING_MAIN" ]; then
  expect_has WARN "无人值守落地建议装 keeper：bash \"$KEEPER_MISSING_MAIN/install.sh\" --keeper" "a missing keeper is a WARN with the exact advice"
  expect_hint WARN "bash \"$KEEPER_MISSING_MAIN/install.sh\" --keeper" "the missing keeper's hint is the install command in the main checkout"
else
  expect_has WARN "无人值守落地建议装 keeper：./install.sh --keeper" "a missing keeper is a WARN with the exact advice"
  expect_hint WARN "在主 checkout 里运行 ./install.sh --keeper" "the missing keeper's hint is the install command in the main checkout"
fi

# 29b. macOS, the launchd plist in place and its script intact.
new_case
fake_uname Darwin
KEEPER_SCRIPTS=$CASE_DIR/main/scripts
mkdir -p "$KEEPER_SCRIPTS"
printf '#!/usr/bin/env bash\n' > "$KEEPER_SCRIPTS/keeper.sh"
write_keeper_plist "$KEEPER_SCRIPTS/keeper.sh"
run_doctor --json
expect_exit 0 "macOS: an intact keeper script is no FAIL exit"
expect_none FAIL "macOS: an intact keeper script is no FAIL"
expect_has PASS "keeper 定时任务已安装" "macOS: an installed keeper plist with an existing script is a PASS"
expect_without WARN "建议装 keeper" "macOS: an installed keeper is not called missing"
expect_without WARN "无法核对 keeper 登记的脚本路径" "macOS: an intact plist is verified, not unreadable"

# 29c. Windows: the scheduled task, absent and present (with its script intact).
new_case
fake_uname MINGW64_NT-10.0-19045
run_doctor --json
expect_none FAIL "Windows: a missing keeper task is no FAIL"
expect_has WARN "建议装 keeper" "Windows: a missing keeper task is a WARN"
KEEPER_SCRIPTS=$CASE_DIR/main/scripts
mkdir -p "$KEEPER_SCRIPTS"
printf '#!/usr/bin/env bash\n' > "$KEEPER_SCRIPTS/keeper.sh"
fake_cygpath 'C:\case\main\scripts\keeper.sh' "$KEEPER_SCRIPTS/keeper.sh"
write_keeper_task '"C:/Program Files/Git/bin/bash.exe" "C:\case\main\scripts\keeper.sh" --once'
run_doctor --json
expect_exit 0 "Windows: an intact keeper task is no FAIL exit"
expect_none FAIL "Windows: an intact keeper task is no FAIL"
expect_has PASS "keeper 定时任务已安装" "Windows: the keeper scheduled task with an existing script is a PASS"
expect_without WARN "建议装 keeper" "Windows: an installed keeper task is not called missing"
expect_without WARN "无法核对 keeper 登记的脚本路径" "Windows: an intact task XML is verified, not unreadable"

# 29c2. Windows, <Arguments> is not valid UTF-8 (GBK bytes on a Chinese code
# page): the fragment cannot be decoded strictly, so the row is the usual WARN
# -- never a FAIL for a missing script, never a false PASS (规格 #197 审查取舍项
# 3 结论 D).
new_case
fake_uname MINGW64_NT-10.0-19045
keeper_main_fixture
GBK_BYTES=$(printf '\xd5\xc5\xc8\xfd')
# A real path shape with GBK bytes where the Chinese directory is, and a
# keeper.sh basename: under the old utf8 read it would be a garbled but
# keeper.sh-looking path, which is the false FAIL this test pins.
write_keeper_task "\"C:/Program Files/Git/bin/bash.exe\" \"C:\\case\\${GBK_BYTES}\\scripts\\keeper.sh\" --once"
run_doctor --json
expect_exit 0 "Windows: GBK bytes in Arguments are a WARN exit"
expect_has WARN "无法核对 keeper 登记的脚本路径" "Windows: undecodable Arguments cannot be verified"
expect_without FAIL "keeper 定时任务登记的脚本不存在" "Windows: undecodable Arguments is not a missing-script FAIL"
expect_without PASS "keeper 定时任务已安装" "Windows: undecodable Arguments is not a false PASS"

# 29c3. Windows, <Arguments> is valid UTF-8 with a Chinese path but the script is
# gone. That path is non-ASCII, so by 1A it is not reliably "missing" (a GBK path
# decodes the same way): the row is the WARN, never a false FAIL or a false PASS
# (规格 #197 审查取舍项 1A).
new_case
fake_uname MINGW64_NT-10.0-19045
keeper_main_fixture
fake_cygpath 'C:\case\中文\scripts\keeper.sh' "$CASE_DIR/中文/scripts/keeper.sh"
write_keeper_task '"C:/Program Files/Git/bin/bash.exe" "C:\case\中文\scripts\keeper.sh" --once'
run_doctor --json
expect_exit 0 "Windows: a valid UTF-8 Chinese path to a deleted script is a WARN exit"
expect_has WARN "无法核对 keeper 登记的脚本路径" "Windows: a non-ASCII path that is gone cannot be called missing"
expect_without FAIL "keeper 定时任务登记的脚本不存在" "Windows: a non-ASCII path that is gone is not a FAIL"
expect_hint WARN "$KEEPER_MAIN/install.sh" "Windows: a non-ASCII path that is gone still gives the reinstall hint"
expect_without PASS "keeper 定时任务已安装" "Windows: a non-ASCII path that is gone is not a false PASS"

# 29c4. Windows, <Arguments> carries GBK bytes that happen to be valid UTF-8
# two-byte sequences (lead 0xC0-0xDF, trail 0x80-0xBF): strict decoding
# "succeeds" on a garbled non-ASCII path that does not exist. This is the false
# FAIL 1A removes -- the row is the WARN, never a missing-script FAIL
# (规格 #197 审查取舍项 1A).
new_case
fake_uname MINGW64_NT-10.0-19045
keeper_main_fixture
GBK_AS_UTF8=$(printf '\xd1\xa7\xcf\xb0')
fake_cygpath "C:\\case\\${GBK_AS_UTF8}\\scripts\\keeper.sh" "$CASE_DIR/乱码/scripts/keeper.sh"
write_keeper_task "\"C:/Program Files/Git/bin/bash.exe\" \"C:\\case\\${GBK_AS_UTF8}\\scripts\\keeper.sh\" --once"
run_doctor --json
expect_exit 0 "Windows: GBK bytes that decode as UTF-8 are a WARN exit"
expect_has WARN "无法核对 keeper 登记的脚本路径" "Windows: a garbled non-ASCII path cannot be verified"
expect_without FAIL "keeper 定时任务登记的脚本不存在" "Windows: a garbled non-ASCII path is not a false FAIL"
expect_without PASS "keeper 定时任务已安装" "Windows: a garbled non-ASCII path is not a false PASS"

# 29d. Linux: no keeper mechanism, so doctor reports it as unsupported (INFO)
# and never asks for an install that does not exist there.
new_case
fake_uname Linux
run_doctor --json
expect_exit 0 "Linux: no keeper mechanism is no FAIL exit"
expect_none FAIL "Linux: no keeper mechanism is no FAIL"
expect_has INFO "keeper 只在 macOS 和 Windows 上有安装方式" "Linux: keeper is reported as unsupported"
expect_without WARN "建议装 keeper" "Linux: an unsupported keeper is not called missing"

# 29e. macOS: the plist is there but its keeper script was deleted (a worktree
# that is gone). doctor FAILs and gives the reinstall command derived from the
# physical git-common-dir (here a fixture: <case>/main/.git -> <case>/main).
new_case
fake_uname Darwin
keeper_main_fixture
write_keeper_plist "$KEEPER_MAIN/scripts/keeper.sh"
run_doctor --json
expect_exit 1 "macOS: a plist pointing at a deleted keeper script fails doctor"
expect_has FAIL "keeper 定时任务登记的脚本不存在" "macOS: the missing keeper script is a FAIL"
expect_has FAIL "$KEEPER_MAIN/scripts/keeper.sh" "macOS: the FAIL names the missing script"
expect_hint FAIL "$KEEPER_MAIN/install.sh" "macOS: the FAIL gives the reinstall command from the main checkout"
expect_without PASS "keeper 定时任务已安装" "macOS: a missing script is not a false PASS"

# 29f. macOS: the plist exists but has no ProgramArguments, so the script path
# cannot be read. That is a WARN with the reinstall command, never a PASS.
new_case
fake_uname Darwin
keeper_main_fixture
write_keeper_plist
run_doctor --json
expect_exit 0 "macOS: an unreadable plist is a WARN exit"
expect_has WARN "无法核对 keeper 登记的脚本路径" "macOS: a plist without ProgramArguments cannot be verified"
expect_hint WARN "$KEEPER_MAIN/install.sh" "macOS: the unreadable plist's hint is the reinstall command"
expect_without WARN "建议装 keeper" "macOS: an existing plist is not called missing"
expect_without PASS "keeper 定时任务已安装" "macOS: an unreadable plist is not a false PASS"

# 29g. macOS: ProgramArguments is there but names no keeper.sh, so the script
# path still cannot be read (same WARN, not a PASS).
new_case
fake_uname Darwin
keeper_main_fixture
write_keeper_plist "/bin/bash"
run_doctor --json
expect_has WARN "无法核对 keeper 登记的脚本路径" "macOS: ProgramArguments without keeper.sh cannot be verified"
expect_hint WARN "$KEEPER_MAIN/install.sh" "macOS: the no-keeper entry's hint is the reinstall command"
expect_without PASS "keeper 定时任务已安装" "macOS: no keeper.sh entry is not a false PASS"

# 29h. Windows: the task is there but its keeper script was deleted. The native
# path from <Arguments> is translated to POSIX with the case's fake cygpath and
# FAILs; the hint is the reinstall command from the derived main checkout.
new_case
fake_uname MINGW64_NT-10.0-19045
keeper_main_fixture
mkdir -p "$KEEPER_MAIN/scripts"
fake_cygpath 'C:\case\main\scripts\keeper.sh' "$KEEPER_MAIN/scripts/keeper.sh"
write_keeper_task '"C:/Program Files/Git/bin/bash.exe" "C:\case\main\scripts\keeper.sh" --once'
run_doctor --json
expect_exit 1 "Windows: a task pointing at a deleted keeper script fails doctor"
expect_has FAIL "keeper 定时任务登记的脚本不存在" "Windows: the missing keeper script is a FAIL"
expect_hint FAIL "$KEEPER_MAIN/install.sh" "Windows: the FAIL gives the reinstall command from the main checkout"
expect_without PASS "keeper 定时任务已安装" "Windows: a missing script is not a false PASS"

# 29i. Windows: the task XML has no <Arguments>, so the script path cannot be
# read. WARN with the reinstall command, never a PASS.
new_case
fake_uname MINGW64_NT-10.0-19045
keeper_main_fixture
write_keeper_task
run_doctor --json
expect_exit 0 "Windows: a task XML without Arguments is a WARN exit"
expect_has WARN "无法核对 keeper 登记的脚本路径" "Windows: a task XML without Arguments cannot be verified"
expect_hint WARN "$KEEPER_MAIN/install.sh" "Windows: the unreadable task's hint is the reinstall command"
expect_without PASS "keeper 定时任务已安装" "Windows: an unreadable task is not a false PASS"

# 29j. Windows: /Query answers (the task exists) but /XML fails -- still a WARN,
# not a PASS.
new_case
fake_uname MINGW64_NT-10.0-19045
keeper_main_fixture
write_keeper_task '"C:/Program Files/Git/bin/bash.exe" "C:\case\main\scripts\keeper.sh" --once'
: > "$CASE_DIR/tasks/io.github.implement-spec-split.keeper.xml-fail"
run_doctor --json
expect_exit 0 "Windows: a failing /XML query is a WARN exit"
expect_has WARN "无法核对 keeper 登记的脚本路径" "Windows: a failing /XML query cannot be verified"
expect_hint WARN "$KEEPER_MAIN/install.sh" "Windows: the /XML failure's hint is the reinstall command"
expect_without PASS "keeper 定时任务已安装" "Windows: a failing /XML query is not a false PASS"

# 29k. The main checkout cannot be derived (the common dir does not end in
# .git), so the reinstall hint falls back to the literal command.
new_case
fake_uname Darwin
mkdir -p "$CASE_DIR/notgit"
fake_git_common_dir "$CASE_DIR/notgit"
write_keeper_plist "$CASE_DIR/main/scripts/keeper.sh"
run_doctor --json
expect_exit 1 "macOS: a missing script still FAILs when the main checkout is unknown"
expect_has FAIL "keeper 定时任务登记的脚本不存在" "macOS: the missing keeper script is a FAIL here too"
expect_hint FAIL "在主 checkout 里运行 ./install.sh --keeper" "macOS: an underivable main checkout falls back to the literal command"
expect_without PASS "keeper 定时任务已安装" "macOS: no false PASS when the main checkout is unknown"

# 29l. A real checkout, no fake git: doctor runs from a plain checkout of this
# tree, where `git rev-parse --git-common-dir` answers the relative `.git` the
# derivation has to resolve against SKILL_DIR, and the reinstall hint names that
# checkout. The keeper script is gone, so the row is a FAIL.
new_case
fake_uname Darwin
make_checkout "$CASE_DIR/checkout"
# The derivation makes the common dir physical (`pwd -P`), so on macOS the
# hint names /private/var/... even when $CASE_DIR is spelled /var/...
CHECKOUT_PHYS=$(cd "$CASE_DIR/checkout" && pwd -P)
CASE_DOCTOR=$CASE_DIR/checkout/scripts/doctor.sh
write_keeper_plist "$CASE_DIR/gone/scripts/keeper.sh"
run_doctor --json
expect_exit 1 "a real checkout: a plist pointing at a deleted keeper script fails doctor"
expect_has FAIL "keeper 定时任务登记的脚本不存在" "a real checkout: the missing keeper script is a FAIL"
expect_has FAIL "$CASE_DIR/gone/scripts/keeper.sh" "a real checkout: the FAIL names the missing script"
expect_hint FAIL "bash \"$CHECKOUT_PHYS/install.sh\" --keeper" "a real checkout: the hint is the reinstall command derived from real git"
expect_without PASS "keeper 定时任务已安装" "a real checkout: a missing script is not a false PASS"

# 29m. A character reference outside Unicode in the plist is a decode failure,
# so the row is the usual WARN -- and no node stack leaks onto doctor's stderr.
new_case
fake_uname Darwin
keeper_main_fixture
write_keeper_plist "$KEEPER_MAIN/scripts/keeper.sh&#x110000;"
run_doctor --json
expect_exit 0 "an out-of-range character reference is a WARN exit"
expect_has WARN "无法核对 keeper 登记的脚本路径" "an out-of-range character reference cannot be verified"
expect_without PASS "keeper 定时任务已安装" "an out-of-range character reference is not a false PASS"
if grep -Fq 'RangeError' "$CASE_DIR/doctor.err"; then
  record FAIL "an out-of-range character reference prints no stack trace" "$(head -c 300 "$CASE_DIR/doctor.err")"
else
  record PASS "an out-of-range character reference prints no stack trace"
fi

# 29n. A linked worktree of a bare repository: `git rev-parse --git-common-dir`
# answers `/x/repo.git`, which has no `/.git` at the end, so the main checkout
# cannot be derived. The reinstall hint falls back to the literal command and
# never names the nonexistent `<bare>.git/install.sh` (规格 #197 审查取舍项 2).
new_case
fake_uname Darwin
make_checkout "$CASE_DIR/checkout"
git clone -q --bare "$CASE_DIR/checkout" "$CASE_DIR/bare.git"
git -C "$CASE_DIR/bare.git" branch doctor-bare HEAD
git -C "$CASE_DIR/bare.git" -c core.hooksPath=/dev/null worktree add -q "$CASE_DIR/linked" doctor-bare
CASE_DOCTOR=$CASE_DIR/linked/scripts/doctor.sh
write_keeper_plist "$CASE_DIR/gone/scripts/keeper.sh"
run_doctor --json
expect_exit 1 "bare worktree: a plist pointing at a deleted keeper script fails doctor"
expect_has FAIL "keeper 定时任务登记的脚本不存在" "bare worktree: the missing keeper script is a FAIL"
expect_hint FAIL "在主 checkout 里运行 ./install.sh --keeper" "bare worktree: an underivable main checkout falls back to the literal command"
if grep -Fq "$CASE_DIR/bare.git/install.sh" "$CASE_DIR/doctor.out"; then
  record FAIL "bare worktree: the hint names no nonexistent bare-repo path"
else
  record PASS "bare worktree: the hint names no nonexistent bare-repo path"
fi

# 29o. A checkout whose git dir is elsewhere (--separate-git-dir): it is not a
# linked worktree, so it is its own main checkout; the hint names that
# checkout's install.sh, never `<gitdir>/install.sh` (规格 #197 审查取舍项 2、
# 拍板 A).
new_case
fake_uname Darwin
make_checkout "$CASE_DIR/plain"
git -c core.hooksPath=/dev/null clone -q --separate-git-dir "$CASE_DIR/gitdir" "$CASE_DIR/plain" "$CASE_DIR/sep"
CASE_DOCTOR=$CASE_DIR/sep/scripts/doctor.sh
SEP_PHYS=$(cd "$CASE_DIR/sep" && pwd -P)
write_keeper_plist "$CASE_DIR/gone/scripts/keeper.sh"
run_doctor --json
expect_exit 1 "separate git dir: a plist pointing at a deleted keeper script fails doctor"
expect_has FAIL "keeper 定时任务登记的脚本不存在" "separate git dir: the missing keeper script is a FAIL"
expect_hint FAIL "bash \"$SEP_PHYS/install.sh\" --keeper" "separate git dir: the hint is the checkout's own install command"
if grep -Fq "$CASE_DIR/gitdir/install.sh" "$CASE_DIR/doctor.out"; then
  record FAIL "separate git dir: the hint names no nonexistent git-dir path"
else
  record PASS "separate git dir: the hint names no nonexistent git-dir path"
fi

# 29p. A real linked worktree of a plain checkout (`git worktree add`): its
# physical git common dir is `<main>/.git`, so the reinstall hint is the main
# checkout's command, not the linked worktree's own (规格 #197 拍板修复 Spec 3).
new_case
fake_uname Darwin
make_checkout "$CASE_DIR/main"
git -C "$CASE_DIR/main" -c core.hooksPath=/dev/null worktree add -q "$CASE_DIR/linked" -b doctor-linked
CASE_DOCTOR=$CASE_DIR/linked/scripts/doctor.sh
MAIN_PHYS=$(cd "$CASE_DIR/main" && pwd -P)
write_keeper_plist "$CASE_DIR/gone/scripts/keeper.sh"
run_doctor --json
expect_exit 1 "real linked worktree: a plist pointing at a deleted keeper script fails doctor"
expect_has FAIL "keeper 定时任务登记的脚本不存在" "real linked worktree: the missing keeper script is a FAIL"
expect_hint FAIL "bash \"$MAIN_PHYS/install.sh\" --keeper" "real linked worktree: the hint is derived from the main checkout"
if grep -Fq "$CASE_DIR/linked/install.sh" "$CASE_DIR/doctor.out"; then
  record FAIL "real linked worktree: the hint does not point at the worktree itself"
else
  record PASS "real linked worktree: the hint does not point at the worktree itself"
fi
expect_without PASS "keeper 定时任务已安装" "real linked worktree: a missing script is not a false PASS"

# 29q. A copy of this checkout living as a plain subdirectory of another git
# repository (dotfiles, a git-managed ~/.claude): from the copy,
# `git rev-parse --show-toplevel` answers the enclosing repository's root, which
# is not a checkout and has no install.sh. platform_main_checkout must answer
# nothing there, so the keeper hint falls back to the literal command and never
# names the enclosing repository's install.sh (规格 #197 复审收尾 取舍 2A).
new_case
fake_uname Darwin
OUTER=$CASE_DIR/outer
INNER=$OUTER/inner
mkdir -p "$INNER"
while IFS= read -r f; do
  [ -n "$f" ] || continue
  mkdir -p "$INNER/$(dirname "$f")"
  cp "$ROOT/$f" "$INNER/$f"
done < <(git -C "$ROOT" ls-files)
git -C "$OUTER" init -q
git -C "$OUTER" add -A
git -C "$OUTER" -c user.name='fixture' -c user.email='fixture@example.invalid' \
  -c commit.gpgsign=false -c core.hooksPath=/dev/null \
  commit -q -m 'fixture: enclosing repository'
CASE_DOCTOR=$INNER/scripts/doctor.sh
OUTER_PHYS=$(cd "$OUTER" && pwd -P)
run_doctor --json
expect_has WARN "无人值守落地建议装 keeper：./install.sh --keeper" "a copy in an enclosing repo: a missing keeper falls back to the literal command"
expect_hint WARN "在主 checkout 里运行 ./install.sh --keeper" "a copy in an enclosing repo: the hint is the literal command"
if grep -Fq -- "$OUTER_PHYS/install.sh" "$CASE_DIR/doctor.out"; then
  record FAIL "a copy in an enclosing repo: the hint names no enclosing-repo install.sh"
else
  record PASS "a copy in an enclosing repo: the hint names no enclosing-repo install.sh"
fi

if [ "$FAILED" -eq 0 ]; then
  printf 'Summary: %d passed, 0 failed\n' "$PASSED"
else
  printf 'Summary: %d passed, %d failed\n' "$PASSED" "$FAILED"
fi
printf 'DOCTOR_COUNT=%d\n' "$PASSED"
[ "$FAILED" -eq 0 ] || printf 'DOCTOR_FAILED=%d\n' "$FAILED"

WORK=$WORK node - <<'NODE'
const fs = require('fs');
fs.rmSync(process.env.WORK, {recursive: true, force: true});
NODE
exit "$FAILED"

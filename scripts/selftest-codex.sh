#!/usr/bin/env bash
# Self-test for the codex External worker backend.
#
# Usage: scripts/selftest-codex.sh [--model <id>] [--only L1|V1|V2|V3]
#
# V1 uses a deterministic fake codex and costs no tokens. V2 uses real codex-cli
# against local mock Responses servers and costs no GLM tokens. L1 and V3 use real GLM
# through the author's Ferryman proxy and do cost tokens. Scratch dirs live under
# ~/.cache/implement-spec-split-selftest-codex/<timestamp>-<pid> and are removed only after a
# successful token-free level; a failed level keeps its artifacts for diagnosis.
#
# The model under test follows the Stage route table rules (ADR 0004):
#   1. --model given: that model is tested, and the table is kept out of the test
#      (ISS_STAGE_ROUTE_FILE points at /dev/null, a table with no line: every stage on
#      its default), so the explicit value is what codex gets: a route off the default
#      would override it.
#   2. no --model: the model is the implementation stage's effective route
#      (stage-route.sh --print implementation model) and the table is not isolated. L1 is
#      a manual diagnostic now, not a Run step; when diagnosing a failed step-2 dispatch,
#      pass the research stage's model explicitly with --model.
#   3. V1, V2 and V3 always keep the wrapper away from the real table; the V1 route
#      cases point ISS_STAGE_ROUTE_FILE at a scratch file one call at a time. L1 restores
#      the table file rule 1 or 2 decided on, so a whole-suite run keeps that rule for L1.
#      V1 also runs under a scratch HOME, so nothing it starts can read or migrate the
#      real ~/.claude/state, whichever table file is in effect at that moment.

set -u
HERE=$(cd "$(dirname "$0")" && pwd)
# The platform library answers how a path at a native boundary is spelled; the V1
# checks compare paths the worker recorded (a codex home, a prompt's run-dir line)
# against ones the test computed, so both sides of each comparison ask the same
# helper (ADR 0005, 票 #266 与 #285).
# shellcheck source=lib-platform.sh
. "$HERE/lib-platform.sh"
WORKER="$HERE/codex-worker.sh"
PROGRESS="$HERE/progress.sh"
FAKE="$HERE/testing/fake-codex.sh"
MODEL=""
GOT_MODEL=false
ONLY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --model) MODEL="$2"; GOT_MODEL=true; shift 2 ;;
    --only) ONLY="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 64 ;;
  esac
done
case "${ONLY:-all}" in L1|V1|V2|V3|all) ;; *) echo "--only must be L1, V1, V2, or V3" >&2; exit 64 ;; esac

# Every level drives scripts/codex-worker.sh directly and must see the same worker
# behavior a normal shell sees. That includes the flash guard: codex-worker.sh
# refuses to start a worker in a flash session (FLASH_ORCHESTRATOR=1) without
# WORKER_ALLOW_FLASH=1, so V1 cannot run there either. The unified entry
# (scripts/test-all.sh) and release.sh skip V1 in a flash session with a line
# saying so (MAINTAINING 第 66 条 (e)); V1 is covered by CI and the non-flash
# full run. This harness never drops the variable itself (票 #112).

ROOT="$HOME/.cache/implement-spec-split-selftest-codex/$(date +%Y%m%d-%H%M%S)-$$"
if $GOT_MODEL; then
  # Rule 1: test the explicit model, isolated from the machine's real route table.
  export ISS_STAGE_ROUTE_FILE=/dev/null
else
  # Rule 2: no --model tests the implementation stage's effective model. The route is
  # defined only in stage-route.sh; an empty answer must not become `--model ""`.
  MODEL=$("$HERE/stage-route.sh" --print implementation model 2>/dev/null || true)
  [ -n "$MODEL" ] || { echo "stage-route.sh --print implementation model returned nothing" >&2; exit 64; }
fi
# The table file as rule 1 or 2 left it. V1, V2 and V3 isolate themselves from the real
# table for their own duration; L1 follows rule 1/2 and restores this before it runs, so a
# whole-suite run does not carry the V1/V2 isolation into L1.
CALLER_STAGE_ROUTE_FILE=${ISS_STAGE_ROUTE_FILE-__unset__}
use_caller_route_file() {
  if [ "$CALLER_STAGE_ROUTE_FILE" = __unset__ ]; then unset ISS_STAGE_ROUTE_FILE
  else export ISS_STAGE_ROUTE_FILE="$CALLER_STAGE_ROUTE_FILE"; fi
}
mkdir -p "$ROOT"
export ISS_STATE_DIR="$ROOT/worker-state"
FAILS=0
CLEAN_PIDS=()
CLEAN_WIN=()
mkdir -p "$ROOT/v1"
printf 'Say hello.\n' > "$ROOT/brief.md"
pass() { echo "  PASS $*"; }
fail() { echo "  FAIL $*"; FAILS=$((FAILS + 1)); }
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then pass "$d"; else fail "$d"; fi; }
json() { node -e 'const s=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));console.log(s[process.argv[2]])' "$(cygpath -m "$1" 2>/dev/null || echo "$1")" "$2"; }
status_is() { local run="$1" want="$2"; [ "$(json "$run/status.json" status)" = "$want" ]; }
changed_has() { local run="$1" want="$2"; CHANGED_FILE="$(cygpath -m "$run/status.json" 2>/dev/null || echo "$run/status.json")" CHANGED_WANT="$want" node -e 'const s=JSON.parse(require("fs").readFileSync(process.env.CHANGED_FILE,"utf8"));process.exit(s.changed_paths.includes(process.env.CHANGED_WANT)?0:1)'; }
alive() { PID_W="$1" node -e 'try{process.kill(+process.env.PID_W,0);process.exit(0)}catch{process.exit(1)}'; }
start_identifier() {
  local pid="$1" stat="" rest start
  if [ -r "/proc/$pid/stat" ]; then
    stat=$(cat "/proc/$pid/stat" 2>/dev/null || true)
    rest=${stat##*) }
    read -r -a fields <<< "$rest"
    start=${fields[19]}
    [[ "$start" =~ ^[0-9]+$ ]] && echo "$start"
  else
    ps -o lstart= -p "$pid" 2>/dev/null | tr -d '[:space:]'
  fi
}
kill_tree_test() {
  local pid="$1" winpid
  # A pid file the worker never wrote makes a case fall through to 0, and kill(1)
  # reads pid 0 as "the calling process group": kill -TERM 0 there would take the
  # caller's shell down with it. Only a positive integer names a tree to kill.
  [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
  if [ -r "/proc/$$/winpid" ] && command -v taskkill >/dev/null 2>&1; then
    winpid="$pid"
    taskkill //T //F //PID "$winpid" >/dev/null 2>&1 || true
    return
  fi
  local pid_output child i alive=""
  pid_output=$(PID_ROOT="$pid" node -e '
    const {spawnSync} = require("child_process");
    const table = spawnSync("ps", ["-A", "-o", "pid=", "-o", "ppid="], {encoding: "utf8"});
    if (table.error || table.status !== 0) process.exit(1);
    const children = new Map();
    for (const line of String(table.stdout || "").split("\n")) {
      const match = line.trim().match(/^(\d+)\s+(\d+)$/);
      if (!match) continue;
      children.set(+match[2], [...(children.get(+match[2]) || []), +match[1]]);
    }
    const root = +process.env.PID_ROOT, seen = new Set([root]), queue = [root], out = [root];
    while (queue.length) {
      for (const child of children.get(queue.shift()) || []) {
        if (seen.has(child)) continue;
        seen.add(child); queue.push(child); out.push(child);
      }
    }
    console.log(out.join(" "));
  ' 2>/dev/null || true)
  local pids=()
  [ -n "$pid_output" ] && read -r -a pids <<< "$pid_output"
  for child in ${pids[@]+"${pids[@]}"}; do kill -TERM "$child" 2>/dev/null || true; done
  for i in 1 2 3 4 5 6 7 8 9 10; do
    alive=""
    for child in ${pids[@]+"${pids[@]}"}; do kill -0 "$child" 2>/dev/null && alive=1; done
    [ -z "$alive" ] && return 0
    sleep 1
  done
  for child in ${pids[@]+"${pids[@]}"}; do kill -KILL "$child" 2>/dev/null || true; done
  sleep 1
  alive=""
  for child in ${pids[@]+"${pids[@]}"}; do kill -0 "$child" 2>/dev/null && alive=1; done
  [ -z "$alive" ]
}
cleanup() {
  for p in ${CLEAN_WIN[@]+"${CLEAN_WIN[@]}"}; do taskkill //T //F //PID "$p" >/dev/null 2>&1 || true; done
  for p in ${CLEAN_PIDS[@]+"${CLEAN_PIDS[@]}"}; do kill_tree_test "$p" 2>/dev/null || true; done
}
trap cleanup EXIT

write_config() {
  local home="$1" url="$2" quote="${3:-\"}"
  mkdir -p "$home"
  printf '[model_providers.custom]\nname = "custom"\nbase_url = %s%s%s\n' "$quote" "$url" "$quote" > "$home/config.toml"
}

if { [ -z "$ONLY" ] || [ "$ONLY" = V1 ]; } && [ "${FLASH_ORCHESTRATOR:-}" != 1 ]; then
  echo "V1 fake codex"
  CODEX_WORKER_HOME="$ROOT/v1-home"; mkdir -p "$CODEX_WORKER_HOME/sessions" "$ROOT/v1"
  cat > "$CODEX_WORKER_HOME/config.toml" <<'EOF'
[model_providers.custom]
name = "custom"
base_url = "https://api.example.invalid/v1"

[mcp_servers.alpha]
command = "alpha"

[mcp_servers."beta-two"]
command = "beta-two"

[mcp_servers."beta-two".env]
BETA = "two"

[mcp_servers.gamma]
command = "gamma"

[mcp_servers."unsafe service"]
command = "unsafe"
EOF
  export CODEX_WORKER_HOME CODEX_WORKER_CODEX="$FAKE" CODEX_WORKER_SKIP_PREFLIGHT=1 CODEX_WORKER_POLL=1
  # Rule 3: every V1 case but the route cases below runs with the route table isolated.
  # The level also runs under a scratch HOME: without ISS_STAGE_ROUTE_FILE stage-route.sh
  # reads the table, and on a machine that has none yet runs its first-time migration,
  # from $HOME/.claude/state, so the scratch HOME keeps even a dispatch that lost the
  # variable away from the real one. The real HOME comes back when the level ends.
  export ISS_STAGE_ROUTE_FILE=/dev/null
  V1_CALLER_HOME=$HOME; export HOME="$ROOT/v1-shell-home"; mkdir -p "$HOME"
  export FAKE_CODEX_PID_LOG="$ROOT/fake-pids.log"
  export FAKE_CODEX_HOME_LOG="$ROOT/fake-codex-homes.log"
  BRIEF="$ROOT/brief.md"
  run_case() {
    local name="$1" scenario="$2" run="$ROOT/$3"; shift 3
    FAKE_CODEX_SCENARIO="$scenario" "$WORKER" --cwd "$ROOT/v1" --brief "$BRIEF" --run-dir "$run" --model "$MODEL" --retries 0 --time-limit 120 --idle-timeout 20 "$@" >/dev/null
    CASE_EXIT=$?
  }
  codex_home_for_platform() { # <path>: the form the worker recorded it in
    platform_native_path "$1"
  }
  # A prompt's run-dir line must be 运行目录：<pwd> and precede the Brief. On a failure
  # the aggregate FAIL line says nothing about why, so print the prompt's actual line
  # value and the check's expected value as JSON (visible escapes such as "\" and "\r")
  # and as hex: a Windows forward-vs-back-slash or CRLF mismatch shows byte for byte
  # (票 #266 path family, ADR 0005). A passing check prints nothing extra.
  run_dir_diag() {
    node -e '
      const fs = require("fs");
      const prompt = process.argv[1], expected = process.argv[2];
      const lines = fs.readFileSync(prompt, "utf8").split("\n");
      const line = lines.find(l => l.startsWith("运行目录：")) ?? "";
      const actual = line.slice("运行目录：".length);
      const hex = s => Buffer.from(s, "utf8").toString("hex");
      console.log("      run-dir line (JSON): " + JSON.stringify(line));
      console.log("      run-dir actual value (JSON): " + JSON.stringify(actual));
      console.log("      run-dir actual value (hex): " + hex(actual));
      console.log("      run-dir expected pwd (JSON): " + JSON.stringify(expected));
      console.log("      run-dir expected pwd (hex): " + hex(expected));
    ' "$1" "$2"
  }
  check_prompt_run_dir() {
    local description="$1" prompt="$2" expected="$3"
    # The comparison itself is prompt_states_run_dir's: both spellings normalized
    # through the platform boundary (票 #285). Only a failure prints the diagnostic
    # (票 #269): raw line value and expected pwd as JSON and hex, byte for byte.
    if prompt_states_run_dir "$prompt" "$expected"; then
      pass "$description"
    else
      fail "$description"
      run_dir_diag "$prompt" "$expected"
    fi
  }
  # The prompt line and the expected pwd are two spellings of one directory (the
  # worker's cd/pwd and the test's; on win32 a POSIX "/c/…" against a native
  # "C:/…"). Normalize both through the platform boundary before comparing, so
  # neither side is assumed to be the one that needs converting (票 #285).
  prompt_states_run_dir() { # <prompt> <expected pwd>
    local prompt="$1" expected="$2" actual at brief line
    line=$(grep -n -m1 '^运行目录：' "$prompt") || return 1
    at=${line%%:*}
    actual=${line#*:}
    actual=${actual#运行目录：}
    brief=$(grep -n -m1 -F 'Say hello.' "$prompt" | cut -d: -f1)
    [ -n "$at" ] && [ -n "$brief" ] && [ "$at" -lt "$brief" ] || return 1
    [ "$(platform_native_path "$actual")" = "$(platform_native_path "$expected")" ]
  }
  # Historical note: 83ac537's red run passed the "./route" spelling as a skip
  # argument to the then three-argument version of this function; the signature
  # has since narrowed to <root> <want model> and that argument is gone (票 #285).
  codex_args_on_model() { # <root> <want model>
    node -e '
      const fs = require("fs"), path = require("path");
      const root = process.argv[1], want = process.argv[2];
      const bad = [];
      const walk = d => {
        for (const e of fs.readdirSync(d, {withFileTypes: true})) {
          const p = path.join(d, e.name);
          if (e.isDirectory()) { if (path.relative(root, p) !== "route") walk(p); continue; }
          if (e.name !== "fake-codex-args.jsonl") continue;
          for (const line of fs.readFileSync(p, "utf8").split("\n").filter(Boolean)) {
            const a = JSON.parse(line), i = a.indexOf("-m");
            if (a[i + 1] !== want) bad.push(p + ": " + a[i + 1]);
          }
        }
      };
      walk(root);
      if (bad.length) console.error(bad.join("\n"));
      process.exit(bad.length ? 1 : 0);
    ' "$1" "$2"
  }

  run_case ok ok ok-run --idle-timeout 20
  check "ok exit code (got $CASE_EXIT)" test "$CASE_EXIT" -eq 0
  check "ok exit artifacts" test -s "$ROOT/ok-run/result.md" -a -s "$ROOT/ok-run/status.json" -a -s "$ROOT/ok-run/resume.json"
  check "ok session id" test "$(json "$ROOT/ok-run/status.json" session_id)" != ""
  check "ok progress finished" bash -c "'$PROGRESS' '$ROOT/ok-run' | grep -q '^state: finished: ok' && '$PROGRESS' '$ROOT/ok-run' | grep -q 'npm test'"
  check "ok progress unwraps command and prints it once" bash -c "test \"\$('$PROGRESS' '$ROOT/ok-run' 20 | grep -Fc '\$ npm test  -> exit 0')\" -eq 1"

  check "codex child uses CODEX_WORKER_HOME" test "$(tail -n 1 "$ROOT/fake-codex-homes.log")" = "$(codex_home_for_platform "$CODEX_WORKER_HOME")"
  check "resume state records codex home" test "$(json "$ROOT/ok-run/resume.json" codex_home)" = "$(codex_home_for_platform "$CODEX_WORKER_HOME")"

  env CODEX_WORKER_HOME="$ROOT/missing-worker-home" FAKE_CODEX_HOME_LOG="$ROOT/missing-worker-home.log" \
    "$WORKER" --cwd "$ROOT/v1" --brief "$BRIEF" --run-dir "$ROOT/missing-worker-run" \
    --model "$MODEL" --retries 0 --time-limit 120 --idle-timeout 20 >/dev/null 2>"$ROOT/missing-worker.err"
  MISSING_HOME_EXIT=$?
  check "missing CODEX_WORKER_HOME exits nonzero" test "$MISSING_HOME_EXIT" -ne 0
  check "missing CODEX_WORKER_HOME does not start codex" bash -c "! test -s '$ROOT/missing-worker-home.log' && ! test -e '$ROOT/missing-worker-run/fake-codex-args.jsonl'"

  FALLBACK_HOME="$ROOT/fallback-shell-home"; LEGACY_HOME="$FALLBACK_HOME/.codex"
  mkdir -p "$FALLBACK_HOME" "$LEGACY_HOME"
  env -u CODEX_WORKER_HOME HOME="$FALLBACK_HOME" CODEX_HOME="$LEGACY_HOME" \
    FAKE_CODEX_HOME_LOG="$ROOT/fallback-codex-home.log" FAKE_CODEX_SCENARIO=ok \
    "$WORKER" --cwd "$ROOT/v1" --brief "$BRIEF" --run-dir "$ROOT/fallback-home-run" \
    --model "$MODEL" --retries 0 --time-limit 120 --idle-timeout 20 >/dev/null 2>"$ROOT/fallback-home.err"
  FALLBACK_EXIT=$?
  check "legacy CODEX_HOME fallback succeeds" test "$FALLBACK_EXIT" -eq 0
  check "legacy fallback is passed to codex" test "$(cat "$ROOT/fallback-codex-home.log")" = "$(codex_home_for_platform "$LEGACY_HOME")"
  check "legacy fallback warns on stderr" grep -Fq "scripts/setup-worker-home.sh" "$ROOT/fallback-home.err"
  check "legacy fallback warns in stderr.log" grep -Fq "scripts/setup-worker-home.sh" "$ROOT/fallback-home-run/stderr.log"

  DEFAULT_HOME="$ROOT/default-shell-home"; DECOY_LEGACY="$DEFAULT_HOME/.codex"; ACTUAL_WORKER_HOME="$DEFAULT_HOME/.codex-worker"
  mkdir -p "$DEFAULT_HOME" "$DECOY_LEGACY" "$ACTUAL_WORKER_HOME/sessions"
  env -u CODEX_WORKER_HOME HOME="$DEFAULT_HOME" CODEX_HOME="$DECOY_LEGACY" \
    FAKE_CODEX_HOME_LOG="$ROOT/default-worker-codex-home.log" FAKE_CODEX_SCENARIO=ok \
    "$WORKER" --cwd "$ROOT/v1" --brief "$BRIEF" --run-dir "$ROOT/default-worker-run" \
    --model "$MODEL" --retries 0 --time-limit 120 --idle-timeout 20 >/dev/null 2>"$ROOT/default-worker.err"
  DEFAULT_HOME_EXIT=$?
  check "existing worker home wins CODEX_HOME" test "$DEFAULT_HOME_EXIT" -eq 0 -a "$(cat "$ROOT/default-worker-codex-home.log")" = "$(codex_home_for_platform "$ACTUAL_WORKER_HOME")"
  check "existing worker home is recorded" test "$(json "$ROOT/default-worker-run/resume.json" codex_home)" = "$(codex_home_for_platform "$ACTUAL_WORKER_HOME")"

  assert_mcp_args() {
    local file="$1" want="$2"
    MCP_ARGS_FILE="$(cygpath -m "$file" 2>/dev/null || echo "$file")" MCP_WANT="$want" node -e '
      const fs = require("fs");
      const rows = fs.readFileSync(process.env.MCP_ARGS_FILE, "utf8").trim().split(/\r?\n/).map(JSON.parse);
      const actual = [...new Set(rows.flatMap(args => {
        const found = [];
        for (let i = 0; i < args.length - 1; i++) if (args[i] === "-c" && args[i + 1].startsWith("mcp_servers.")) found.push(args[i + 1].slice("mcp_servers.".length, -".enabled=false".length));
        return found;
      }))].sort();
      const want = (process.env.MCP_WANT || "").split(",").filter(Boolean).sort();
      process.exit(JSON.stringify(actual) === JSON.stringify(want) ? 0 : 1);
    '
  }

  run_case mcp-default ok mcp-default-run
  check "MCP disabled by default" assert_mcp_args "$ROOT/mcp-default-run/fake-codex-args.jsonl" "alpha,beta-two,gamma"
  check "MCP subtable is not disabled twice" bash -c "test \"\$(grep -o 'mcp_servers\.beta-two\.enabled=false' '$ROOT/mcp-default-run/fake-codex-args.jsonl' | wc -l)\" -eq 1"
  check "unsafe MCP name stays enabled with warning" bash -c "test \"\$(grep -c 'mcp_servers\.unsafe' '$ROOT/mcp-default-run/fake-codex-args.jsonl')\" -eq 0 && grep -q \"unsafe service.*leaving it enabled\" '$ROOT/mcp-default-run/stderr.log'"
  run_case mcp-all ok mcp-all-run --mcp all
  check "MCP all has no overrides" assert_mcp_args "$ROOT/mcp-all-run/fake-codex-args.jsonl" ""
  run_case mcp-selected ok mcp-selected-run --mcp alpha,gamma
  check "MCP selection disables the rest" assert_mcp_args "$ROOT/mcp-selected-run/fake-codex-args.jsonl" "beta-two"
  run_case mcp-unknown ok mcp-unknown-run --mcp nope 2>"$ROOT/mcp-unknown.err"
  MU=$CASE_EXIT
  check "MCP unknown name exits 64 (got $MU)" test "$MU" -eq 64
  check "MCP unknown error lists services" bash -c "grep -q 'available MCP services: alpha, beta-two, gamma, unsafe service' '$ROOT/mcp-unknown.err'"
  check "MCP prompt has efficiency preamble before Brief" node -e '
    const fs = require("fs"), p = fs.readFileSync(process.argv[1], "utf8");
    const efficiency = "效率要求：互相独立的查看、搜索、测试命令放在同一轮里并行调用，不要一次只读一个文件。需要摸清几个互不依赖的模块、或跑几组互不相干的检查时，用 spawn_agent 开 explorer 子代理并行勘察：每个子代理给清楚范围和要回报的内容，等它们都完成再继续。修改文件、git 操作只由你自己做，不交给子代理。任务很小时不要开子代理。";
    const at = p.indexOf(efficiency), brief = p.indexOf("Say hello.");
    process.exit(at >= 0 && brief >= 0 && at < brief ? 0 : 1);
  ' "$ROOT/mcp-default-run/prompt-1.md"
  check_prompt_run_dir "implement prompt states run dir before Brief" \
    "$ROOT/mcp-default-run/prompt-1.md" "$(cd "$ROOT/mcp-default-run" && pwd)"

  free_port() {
    node -e 'const n=require("net"),s=n.createServer();s.listen(0,"127.0.0.1",()=>{const p=s.address().port;s.close(()=>console.log(p))})'
  }
  start_listener() {
    local marker="$1" pid port i
    node -e 'const n=require("net"),s=n.createServer(c=>{});s.listen(0,"127.0.0.1",()=>console.log(s.address().port))' > "$marker" &
    pid=$!
    [ -r "/proc/$pid/winpid" ] && CLEAN_WIN+=("$(cat "/proc/$pid/winpid")")
    LISTENER_PID=$pid
    for i in 1 2 3 4 5; do [ -s "$marker" ] && break; sleep 1; done
    port=$(cat "$marker" 2>/dev/null || echo "")
    [ -n "$port" ]
  }
  preflight_case() {
    local name="$1" home="$2"; shift 2
    env FAKE_CODEX_SCENARIO=ok CODEX_WORKER_SKIP_PREFLIGHT=0 CODEX_WORKER_HOME="$home" "$@" \
      "$WORKER" --cwd "$ROOT/v1" --brief "$BRIEF" --run-dir "$ROOT/$name" --model "$MODEL" \
      --retries 0 --time-limit 120 --idle-timeout 20 >/dev/null
    P_EXIT=$?
  }

  P1_HOME="$ROOT/p1-home"; write_config "$P1_HOME" "https://api.example.invalid/v1"
  preflight_case p1-remote "$P1_HOME"
  check "P1 remote endpoint skips probe and succeeds (got $P_EXIT)" bash -c "test $P_EXIT -eq 0 && grep -q 'preflight skipped: remote endpoint' '$ROOT/p1-remote/stderr.log'"
  P2_PORT=$(free_port); P2_HOME="$ROOT/p2-home"; write_config "$P2_HOME" "http://127.0.0.1:$P2_PORT/v1"
  preflight_case p2-closed "$P2_HOME"
  check "P2 closed local port exits transient (got $P_EXIT)" bash -c "test $P_EXIT -eq 4 && grep -q '$P2_PORT.*is not listening' '$ROOT/p2-closed/status.json'"
  check "P2 status is transient" status_is "$ROOT/p2-closed" transient
  P3_HOME="$ROOT/p3-home"; write_config "$P3_HOME" "http://localhost:0/v1"
  start_listener "$ROOT/p3.port" || fail "P3 could not start TCP listener"
  P3_PORT=$(cat "$ROOT/p3.port")
  P3_CONFIG="$P3_HOME/config.toml"
  sed "s/:0\/v1/:$P3_PORT\/v1/" "$P3_CONFIG" > "$P3_CONFIG.tmp" && mv "$P3_CONFIG.tmp" "$P3_CONFIG"
  preflight_case p3-open "$P3_HOME"
  check "P3 open local port succeeds (got $P_EXIT)" test "$P_EXIT" -eq 0
  kill "$LISTENER_PID" 2>/dev/null || true; wait "$LISTENER_PID" 2>/dev/null || true
  P4_PORT=$(free_port); P4_HOME="$ROOT/p4-home"; write_config "$P4_HOME" "https://api.example.invalid/v1"
  preflight_case p4-explicit "$P4_HOME" CODEX_WORKER_PREFLIGHT="127.0.0.1:$P4_PORT"
  check "P4 explicit address overrides config (got $P_EXIT)" test "$P_EXIT" -eq 4
  P5_PORT=$(free_port); P5_HOME="$ROOT/p5-home"; write_config "$P5_HOME" "http://127.0.0.1:$P5_PORT/v1"
  preflight_case p5-off "$P5_HOME" CODEX_WORKER_PREFLIGHT=off
  check "P5 explicit off skips probe (got $P_EXIT)" test "$P_EXIT" -eq 0
  P6_PORT=$(free_port); P6_HOME="$ROOT/p6-home"; write_config "$P6_HOME" "http://127.0.0.1:$P6_PORT/v1"
  preflight_case p6-legacy-off "$P6_HOME" CODEX_WORKER_SKIP_PREFLIGHT=1
  check "P6 legacy skip alias works (got $P_EXIT)" test "$P_EXIT" -eq 0
  P7_HOME="$ROOT/p7-home"; write_config "$P7_HOME" "https://api.example.invalid/v1"
  preflight_case p7-invalid "$P7_HOME" CODEX_WORKER_PREFLIGHT=nonsense
  check "P7 invalid explicit address exits usage error (got $P_EXIT)" test "$P_EXIT" -eq 64
  P8_HOME="$ROOT/p8-home"; mkdir -p "$P8_HOME"
  env -u CODEX_WORKER_PREFLIGHT -u CODEX_WORKER_SKIP_PREFLIGHT CODEX_WORKER_HOME="$P8_HOME" \
    FAKE_CODEX_SCENARIO=ok "$WORKER" --cwd "$ROOT/v1" --brief "$BRIEF" --run-dir "$ROOT/p8-no-config" \
    --model "$MODEL" --retries 0 --time-limit 120 --idle-timeout 20 >/dev/null
  P_EXIT=$?
  check "P8 no configuration skips probe and succeeds (got $P_EXIT)" bash -c "test $P_EXIT -eq 0 && grep -q 'preflight skipped: no base_url found' '$ROOT/p8-no-config/stderr.log'"
  P9_HOME="$ROOT/p9-home"; write_config "$P9_HOME" "https://127.0.0.1/v1"
  preflight_case p9-https "$P9_HOME"
  check "P9 https defaults to local port 443 (got $P_EXIT)" bash -c "test $P_EXIT -eq 4 && grep -q '127.0.0.1:443' '$ROOT/p9-https/status.json'"
  P10_PORT=$(free_port); P10_HOME="$ROOT/p10-home"; write_config "$P10_HOME" "https://api.example.invalid/v1"
  preflight_case p10-base-url "$P10_HOME" CODEX_WORKER_BASE_URL="http://127.0.0.1:$P10_PORT/v1"
  check "P10 BASE_URL overrides config (got $P_EXIT)" test "$P_EXIT" -eq 4
  P11_PORT=$(free_port); P11_HOME="$ROOT/p11-home"; write_config "$P11_HOME" "http://127.0.0.1:$P11_PORT/v1" "'"
  preflight_case p11-single-quote "$P11_HOME"
  check "P11 single-quoted config URL is parsed (got $P_EXIT)" test "$P_EXIT" -eq 4

  run_case 401 401 auth-run
  check "401 exit code (got $CASE_EXIT)" test "$CASE_EXIT" -eq 2
  check "401 status auth" status_is "$ROOT/auth-run" auth
  check "401 not retried" test "$(json "$ROOT/auth-run/status.json" attempts)" -eq 1
  FAKE_CODEX_SCENARIO=429-then-ok "$WORKER" --cwd "$ROOT/v1" --brief "$BRIEF" --run-dir "$ROOT/retry-run" --model "$MODEL" --retries 2 --retry-wait 1 --time-limit 120 --idle-timeout 20 >/dev/null
  R=$?; check "429 retry exit code (got $R)" test "$R" -eq 0
  check "429 retry succeeds with 3 attempts" test "$(json "$ROOT/retry-run/status.json" attempts)" -eq 3
  check "retry prompt omits efficiency preamble" bash -c "! grep -q '^效率要求：' '$ROOT/retry-run/prompt-2.md'"
  check "retry prompt omits run dir" bash -c "! grep -q '^运行目录：' '$ROOT/retry-run/prompt-2.md'"
  run_case 429-forever 429-forever quota-run
  check "429 forever exit code (got $CASE_EXIT)" test "$CASE_EXIT" -eq 4
  check "429 final error names quota ambiguity" bash -c "grep -q 'quota exhausted' '$ROOT/quota-run/status.json'"
  check "429 final error keeps original message" bash -c "grep -q '429 Too Many Requests' '$ROOT/quota-run/status.json'"
  run_case network network-wait network-run
  check "network wait exit code (got $CASE_EXIT)" test "$CASE_EXIT" -eq 4
  check "network wait reports endpoint" bash -c "grep -q 'endpoint unreachable' '$ROOT/network-run/status.json'"
  run_case reconnect reconnect-only reconnect-run
  check "reconnect exit code (got $CASE_EXIT)" test "$CASE_EXIT" -eq 7
  check "reconnect errors do not reset idle" test "$(json "$ROOT/reconnect-run/status.json" status)" = stalled
  run_case silent silent silent-run
  check "silent exit code (got $CASE_EXIT)" test "$CASE_EXIT" -eq 7
  check "silent run stalls" test "$(json "$ROOT/silent-run/status.json" status)" = stalled

  FAKE_CODEX_SCENARIO=busy-forever "$WORKER" --cwd "$ROOT/v1" --brief "$BRIEF" --run-dir "$ROOT/time-run" --model "$MODEL" --retries 0 --time-limit 6 --idle-timeout 20 >/dev/null
  TR=$?; check "busy run hits Time limit (exit $TR)" test "$TR" -eq 5
  OLD_SESSION=$(json "$ROOT/time-run/status.json" session_id)
  RESUME_SAVED_HOME=$(codex_home_for_platform "$CODEX_WORKER_HOME")
  ALTERNATE_WORKER_HOME="$ROOT/alternate-worker-home"; mkdir -p "$ALTERNATE_WORKER_HOME/sessions"
  CODEX_WORKER_HOME="$ALTERNATE_WORKER_HOME" FAKE_CODEX_HOME_LOG="$ROOT/resume-codex-home.log" \
    FAKE_CODEX_ARGS_LOG="$ROOT/resume-args.jsonl" FAKE_CODEX_SCENARIO=ok \
    "$WORKER" --resume --run-dir "$ROOT/time-run" --retries 0 --time-limit 30 --idle-timeout 20 >/dev/null
  RR=$?; check "resume exit code (got $RR)" test "$RR" -eq 0
  check "resume segments = 2" test "$(json "$ROOT/time-run/status.json" segments)" -eq 2
  check "resume uses saved codex home" test "$(cat "$ROOT/resume-codex-home.log")" = "$RESUME_SAVED_HOME"
  check "resume keeps saved codex home in state" test "$(json "$ROOT/time-run/resume.json" codex_home)" = "$RESUME_SAVED_HOME"
  RESUME_ID="$OLD_SESSION" node -e 'const a=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));const id=process.env.RESUME_ID,r=a.indexOf("resume");if(r<0||a[r+1]!==id||a.slice(r+2).join(" ")!=="-")process.exit(1);for(const f of ["--json","-m","-o","-C","--dangerously-bypass-approvals-and-sandbox","--disable"])if(a.indexOf(f)>r)process.exit(1)' "$ROOT/resume-args.jsonl"
  check "resume argv order and thread are valid" test $? -eq 0
  check "default resume prompt omits efficiency preamble" bash -c "! grep -q '^效率要求：' '$ROOT/time-run/prompt-2.md'"
  check "default resume prompt omits run dir" bash -c "! grep -q '^运行目录：' '$ROOT/time-run/prompt-2.md'"

  # harness (规格 #198): the codex path records it; a state file from before the key (no
  # harness) resumes as codex; an unknown value is a usage error, not a silent fallback.
  check "codex status records harness codex" test "$(json "$ROOT/ok-run/status.json" harness)" = codex
  check "codex resume.json records harness codex" test "$(json "$ROOT/ok-run/resume.json" harness)" = codex
  FAKE_CODEX_SCENARIO=busy-forever "$WORKER" --cwd "$ROOT/v1" --brief "$BRIEF" --run-dir "$ROOT/harness-missing-run" \
    --model "$MODEL" --retries 0 --time-limit 6 --idle-timeout 20 >/dev/null
  HM_SETUP=$?; check "missing-harness setup times out (got $HM_SETUP)" test "$HM_SETUP" -eq 5
  node -e 'const fs=require("fs"),p=process.argv[1],s=JSON.parse(fs.readFileSync(p,"utf8"));delete s.harness;fs.writeFileSync(p,JSON.stringify(s,null,2)+"\n")' "$ROOT/harness-missing-run/resume.json"
  FAKE_CODEX_SCENARIO=ok FAKE_CODEX_ARGS_LOG="$ROOT/harness-missing-resume-args.jsonl" \
    "$WORKER" --resume --run-dir "$ROOT/harness-missing-run" --retries 0 --time-limit 30 --idle-timeout 20 >/dev/null
  HM_RESUME=$?; check "missing harness resumes as codex (got $HM_RESUME)" test "$HM_RESUME" -eq 0
  check "missing harness resume runs codex" test -s "$ROOT/harness-missing-resume-args.jsonl"
  check "missing harness resume status records codex" test "$(json "$ROOT/harness-missing-run/status.json" harness)" = codex
  node -e 'const fs=require("fs"),p=process.argv[1],s=JSON.parse(fs.readFileSync(p,"utf8"));s.harness="bogus";fs.writeFileSync(p,JSON.stringify(s,null,2)+"\n")' "$ROOT/harness-missing-run/resume.json"
  FAKE_CODEX_ARGS_LOG="$ROOT/harness-invalid-args.jsonl" \
    "$WORKER" --resume --run-dir "$ROOT/harness-missing-run" --retries 0 --time-limit 30 --idle-timeout 20 >/dev/null 2>"$ROOT/harness-invalid.err"
  HM_INVALID=$?; check "invalid harness exits 64 (got $HM_INVALID)" test "$HM_INVALID" -eq 64
  check "invalid harness names the closed set" grep -q 'harness must be codex or claude' "$ROOT/harness-invalid.err"
  check "invalid harness does not start codex" bash -c "! test -e '$ROOT/harness-invalid-args.jsonl'"

  FAKE_CODEX_SCENARIO=busy-forever "$WORKER" --cwd "$ROOT/v1" --brief "$BRIEF" --run-dir "$ROOT/mcp-resume-run" \
    --model "$MODEL" --retries 0 --time-limit 6 --idle-timeout 20 --mcp beta-two >/dev/null
  MR=$?; check "MCP resume setup times out (got $MR)" test "$MR" -eq 5
  check "MCP selection saved" test "$(json "$ROOT/mcp-resume-run/resume.json" mcp)" = beta-two
  FAKE_CODEX_SCENARIO=ok "$WORKER" --resume --run-dir "$ROOT/mcp-resume-run" --retries 0 --time-limit 30 --idle-timeout 20 >/dev/null
  MRR=$?; check "MCP resume succeeds (got $MRR)" test "$MRR" -eq 0
  check "MCP resume reuses selection" assert_mcp_args "$ROOT/mcp-resume-run/fake-codex-args.jsonl" "alpha,gamma"
  "$WORKER" --resume --run-dir "$ROOT/mcp-resume-run" --mcp alpha >/dev/null 2>&1
  MRU=$?; check "resume rejects explicit MCP (got $MRU)" test "$MRU" -eq 64

  new_readonly_repo() {
    local repo="$ROOT/$1"
    mkdir -p "$repo"
    git -C "$repo" init -q -b main
    git -C "$repo" config user.name selftest
    git -C "$repo" config user.email selftest@example.invalid
    printf 'tracked\n' > "$repo/tracked.txt"
    git -C "$repo" add tracked.txt
    git -C "$repo" commit -q -m init
  }
  readonly_case() {
    local scenario="$1" repo="$2" run="$3"; shift 3
    FAKE_CODEX_SCENARIO="$scenario" "$WORKER" --cwd "$ROOT/$repo" --brief "$BRIEF" --run-dir "$ROOT/$run" \
      --model "$MODEL" --retries 0 --time-limit 120 --idle-timeout 20 --read-only "$@" >/dev/null
    RO_EXIT=$?
  }

  new_readonly_repo ro-clean-repo
  readonly_case read-only-clean ro-clean-repo ro-clean-run
  check "read-only clean exit code (got $RO_EXIT)" test "$RO_EXIT" -eq 0
  check "read-only clean has no violation" test "$(json "$ROOT/ro-clean-run/status.json" read_only_violation)" = false
  check "read-only clean prompt starts with instruction" bash -c "head -1 '$ROOT/ro-clean-run/prompt-1.md' | grep -q '^本任务只读'"
  check "read-only efficiency prompt precedes Brief" node -e '
    const fs = require("fs"), p = fs.readFileSync(process.argv[1], "utf8");
    const at = [p.indexOf("本任务只读"), p.indexOf("效率要求："), p.indexOf("Say hello.")];
    process.exit(at.slice(1).every((value, i) => value >= 0 && value > at[i]) ? 0 : 1);
  ' "$ROOT/ro-clean-run/prompt-1.md"
  check_prompt_run_dir "read-only prompt states run dir before Brief" \
    "$ROOT/ro-clean-run/prompt-1.md" "$(cd "$ROOT/ro-clean-run" && pwd)"

  new_readonly_repo ro-large-repo
  for i in $(seq 1 2000); do
    printf 'large workspace\n' > "$ROOT/ro-large-repo/$(printf 'untracked-with-a-fairly-long-name-%04d.txt' "$i")"
  done
  readonly_case read-only-clean ro-large-repo ro-large-clean-run
  check "read-only large clean exit code (got $RO_EXIT)" test "$RO_EXIT" -eq 0
  check "read-only large clean has no violation" test "$(json "$ROOT/ro-large-clean-run/status.json" read_only_violation)" = false
  FAKE_CODEX_TARGET=created-by-fake.txt readonly_case read-only-untracked ro-large-repo ro-large-untracked-run
  check "read-only large untracked change exits 8 (got $RO_EXIT)" test "$RO_EXIT" -eq 8
  check "read-only large untracked path reported" changed_has "$ROOT/ro-large-untracked-run" created-by-fake.txt

  new_readonly_repo ro-tracked-repo
  readonly_case read-only-tracked ro-tracked-repo ro-tracked-run
  check "read-only tracked change exits 8 (got $RO_EXIT)" test "$RO_EXIT" -eq 8
  check "read-only tracked change status" status_is "$ROOT/ro-tracked-run" violation
  check "read-only tracked path reported" changed_has "$ROOT/ro-tracked-run" tracked.txt

  new_readonly_repo ro-untracked-repo
  FAKE_CODEX_TARGET=untracked.txt readonly_case read-only-untracked ro-untracked-repo ro-untracked-run
  check "read-only untracked change exits 8 (got $RO_EXIT)" test "$RO_EXIT" -eq 8
  check "read-only untracked path reported" changed_has "$ROOT/ro-untracked-run" untracked.txt

  new_readonly_repo ro-dirty-repo
  printf 'pre-dirty\n' >> "$ROOT/ro-dirty-repo/tracked.txt"
  readonly_case read-only-dirty-more ro-dirty-repo ro-dirty-run
  check "read-only dirty-file change exits 8 (got $RO_EXIT)" test "$RO_EXIT" -eq 8
  check "read-only dirty-file path reported" changed_has "$ROOT/ro-dirty-run" tracked.txt

  new_readonly_repo ro-commit-repo
  readonly_case read-only-commit ro-commit-repo ro-commit-run
  check "read-only commit exits 8 (got $RO_EXIT)" test "$RO_EXIT" -eq 8
  check "read-only commit reports HEAD" changed_has "$ROOT/ro-commit-run" "<HEAD>"

  new_readonly_repo ro-break-repo
  CODEX_WORKER_TEST_BREAK_FINGERPRINT_END=1 FAKE_CODEX_SCENARIO=read-only-clean \
    "$WORKER" --cwd "$ROOT/ro-break-repo" --brief "$BRIEF" --run-dir "$ROOT/ro-break-run" \
    --model "$MODEL" --retries 0 --time-limit 120 --idle-timeout 20 --read-only >/dev/null
  RB=$?; check "read-only broken end fingerprint exits 8 (got $RB)" test "$RB" -eq 8
  check "read-only broken end fingerprint is a violation" status_is "$ROOT/ro-break-run" violation
  check "read-only broken end fingerprint path reported" changed_has "$ROOT/ro-break-run" "<fingerprint>"
  check "read-only broken end fingerprint logs reason" bash -c "grep -q 'read-only fingerprint check failed' '$ROOT/ro-break-run/stderr.log'"

  mkdir -p "$ROOT/ro-not-git"
  "$WORKER" --cwd "$ROOT/ro-not-git" --brief "$BRIEF" --run-dir "$ROOT/ro-not-git-run" --read-only >/dev/null 2>&1
  NG=$?; check "read-only non-git cwd exits 64 (got $NG)" test "$NG" -eq 64

  new_readonly_repo ro-resume-repo
  FAKE_CODEX_SCENARIO=busy-forever "$WORKER" --cwd "$ROOT/ro-resume-repo" --brief "$BRIEF" --run-dir "$ROOT/ro-resume-run" \
    --model "$MODEL" --retries 0 --time-limit 2 --idle-timeout 20 --read-only >/dev/null
  RT=$?; check "read-only timeout keeps exit 5 (got $RT)" test "$RT" -eq 5
  check "read-only timeout records no violation" test "$(json "$ROOT/ro-resume-run/status.json" read_only_violation)" = false
  FAKE_CODEX_SCENARIO=read-only-tracked "$WORKER" --resume --run-dir "$ROOT/ro-resume-run" --retries 0 --time-limit 30 --idle-timeout 20 >/dev/null
  RR=$?; check "read-only resume violation exits 8 (got $RR)" test "$RR" -eq 8
  check "read-only resume reports path" changed_has "$ROOT/ro-resume-run" tracked.txt
  check "read-only resume prompt avoids commit instruction" bash -c "! grep -q 'commit the work' '$ROOT/ro-resume-run/prompt-2.md' && grep -q '继续完成调查，不要修改任何文件' '$ROOT/ro-resume-run/prompt-2.md'"
  "$WORKER" --resume --run-dir "$ROOT/ro-resume-run" --read-only >/dev/null 2>&1
  RRO=$?; check "resume rejects repeated read-only (got $RRO)" test "$RRO" -eq 64

  new_readonly_repo ro-missing-baseline-repo
  FAKE_CODEX_SCENARIO=busy-forever "$WORKER" --cwd "$ROOT/ro-missing-baseline-repo" --brief "$BRIEF" --run-dir "$ROOT/ro-missing-baseline-run" \
    --model "$MODEL" --retries 0 --time-limit 2 --idle-timeout 20 --read-only >/dev/null
  MB=$?; check "read-only missing-baseline timeout exits 5 (got $MB)" test "$MB" -eq 5
  rm "$ROOT/ro-missing-baseline-run/fingerprint-start.json"
  "$WORKER" --resume --run-dir "$ROOT/ro-missing-baseline-run" --retries 0 --time-limit 30 --idle-timeout 20 >/dev/null 2>&1
  MR=$?; check "read-only resume without baseline exits 64 (got $MR)" test "$MR" -eq 64

  check "non-read-only status omits fields" bash -c "node -e 'const s=JSON.parse(require(\"fs\").readFileSync(process.argv[1],\"utf8\"));process.exit([\"read_only\",\"read_only_violation\",\"changed_paths\"].some(k=>Object.hasOwn(s,k))?1:0)' \"\$(cygpath -m '$ROOT/ok-run/status.json' 2>/dev/null || echo '$ROOT/ok-run/status.json')\""

  "$WORKER" --resume --run-dir "$ROOT/no-state" >/dev/null 2>&1; check "resume without state exits 64" test $? -eq 64
  "$WORKER" --resume --run-dir "$ROOT/no-such-run" >/dev/null 2>&1; check "resume missing run exits 64" test $? -eq 64
  "$WORKER" --resume --run-dir "$ROOT/ok-run" --cwd "$ROOT/v1" >/dev/null 2>&1; check "resume rejects cwd" test $? -eq 64
  LOST="$ROOT/lost-run"; mkdir -p "$LOST"
  node -e 'const p=process.argv[1],f=require("fs");const id="11111111-2222-3333-4444-555555555555";f.writeFileSync(p+"/resume.json",JSON.stringify({cwd:p,model:"glm-5.4",skills:[],thinking:"",add_dirs:[],session_id:id,base_head:"",segments:1,attempts:1}))' "$LOST"
  FAKE_CODEX_ARGS_LOG="$ROOT/lost-args.jsonl" "$WORKER" --resume --run-dir "$LOST" >/dev/null 2>&1
  BR=$?; check "missing rollout exits 64 without codex" bash -c "test $BR -eq 64 && ! test -s '$ROOT/lost-args.jsonl'"
  MISSING_SAVED_HOME="$ROOT/missing-saved-home"; mkdir -p "$MISSING_SAVED_HOME"
  node -e 'const p=process.argv[1],f=require("fs");const id="11111111-2222-3333-4444-555555555555";f.writeFileSync(p+"/resume.json",JSON.stringify({cwd:p,model:"glm-5.4",skills:[],thinking:"",add_dirs:[],session_id:id,base_head:"",segments:1,attempts:1,codex_home:process.argv[2]},null,2))' "$LOST" "$MISSING_SAVED_HOME"
  FAKE_CODEX_ARGS_LOG="$ROOT/missing-saved-args.jsonl" "$WORKER" --resume --run-dir "$LOST" >/dev/null 2>&1
  MH=$?; check "missing saved codex home exits 64 without codex" bash -c "test $MH -eq 64 && ! test -s '$ROOT/missing-saved-args.jsonl'"
  node -e 'const p=process.argv[1],f=require("fs");const s=JSON.parse(f.readFileSync(p+"/resume.json"));delete s.codex_home;f.writeFileSync(p+"/resume.json",JSON.stringify(s,null,2))' "$ROOT/ok-run"
  FAKE_CODEX_HOME_LOG="$ROOT/legacy-resume-home.log" FAKE_CODEX_SCENARIO=ok "$WORKER" --resume --run-dir "$ROOT/ok-run" --retries 0 --time-limit 30 --idle-timeout 20 >/dev/null
  LR=$?; check "legacy resume state without codex home succeeds" test "$LR" -eq 0
  check "legacy resume records resolved codex home" test "$(json "$ROOT/ok-run/resume.json" codex_home)" = "$(codex_home_for_platform "$CODEX_WORKER_HOME")"
  node -e 'const p=process.argv[1],f=require("fs");const s=JSON.parse(f.readFileSync(p+"/resume.json"));s.session_id="11111111-2222-3333-4444-555555555555";f.writeFileSync(p+"/resume.json",JSON.stringify(s,null,2))' "$ROOT/ok-run"
  "$WORKER" --resume --run-dir "$ROOT/ok-run" >/dev/null 2>&1
  sleep 1
  check "bad resume keeps finished progress state" bash -c "'$PROGRESS' '$ROOT/ok-run' | grep -q '^state: finished: ok'"

  GRAND_PID_FILE="$ROOT/grandchild.pid"
  FAKE_CODEX_GRANDCHILD_MARKER="$GRAND_PID_FILE" FAKE_CODEX_SCENARIO=grandchild "$WORKER" --cwd "$ROOT/v1" --brief "$BRIEF" --run-dir "$ROOT/grand-run" --model "$MODEL" --retries 0 --time-limit 60 --idle-timeout 6 >/dev/null
  GR=$?; check "grandchild case exit code (got $GR)" test "$GR" -eq 7
  GP=$(cat "$GRAND_PID_FILE" 2>/dev/null); sleep 2
  if alive "$GP"; then fail "grandchild survived tree kill"; else pass "grandchild killed with tree"; fi
  check "kill confirmation logged" bash -c "grep -q '^kill confirmed:' '$ROOT/grand-run/stderr.log'"

  run_case stdin stdin-echo stdin-run
  check "stdin echo exit code (got $CASE_EXIT)" test "$CASE_EXIT" -eq 0
  check "prompt reached codex through finite stdin" grep -q "Say hello" "$ROOT/stdin-run/result.md"
  run_case salvage answered-not-completed salvage-run
  check "salvage exit code (got $CASE_EXIT)" test "$CASE_EXIT" -eq 7
  check "idle salvage saved final reply" bash -c "grep -q 'final answer' '$ROOT/salvage-run/result.md' && grep -q 'already gave a final reply' '$ROOT/salvage-run/status.json'"
  run_case commentary commentary-then-hang commentary-run
  check "commentary case exit code (got $CASE_EXIT)" test "$CASE_EXIT" -eq 7
  check "commentary has no salvage error" bash -c "! grep -q 'final reply' '$ROOT/commentary-run/status.json'"
  check "commentary result_file is null" test "$(json "$ROOT/commentary-run/status.json" result_file)" = null

  FAKE_CODEX_SCENARIO=busy-forever "$WORKER" --cwd "$ROOT/v1" --brief "$BRIEF" --run-dir "$ROOT/dead-run" --model "$MODEL" --retries 0 --time-limit 120 --idle-timeout 20 >/dev/null &
  WPID=$!
  for _ in 1 2 3 4 5; do [ -s "$ROOT/dead-run/pid" ] && break; sleep 1; done
  WWIN=$(awk '{print $1}' "$ROOT/dead-run/pid" 2>/dev/null || echo 0)
  kill_tree_test "$WWIN"
  wait $WPID >/dev/null 2>&1
  FWIN=$(tail -1 "$ROOT/fake-pids.log" 2>/dev/null || echo 0); kill_tree_test "$FWIN"
  sleep 1
  check "progress reports dead wrapper" bash -c "'$PROGRESS' '$ROOT/dead-run' | grep -q '^state: dead'"

  if [ -r /proc/$$/winpid ]; then
    node -e "setTimeout(()=>{},60000)" &
    REUSE_PID=$!
    for _ in 1 2 3 4 5; do [ -r /proc/$REUSE_PID/winpid ] && break; sleep 1; done
    REUSE_WIN=$(cat "/proc/$REUSE_PID/winpid" 2>/dev/null || echo 0)
    [ -n "$REUSE_WIN" ] && [ "$REUSE_WIN" != 0 ] && CLEAN_WIN+=("$REUSE_WIN")
    REUSE_TICKS=$(powershell.exe -NoProfile -Command "(Get-Process -Id $REUSE_WIN).StartTime.ToUniversalTime().Ticks" 2>/dev/null | tr -d '\r')
  else
    sleep 300 &
    REUSE_PID=$!
    REUSE_WIN=$REUSE_PID
    CLEAN_PIDS+=("$REUSE_PID")
    REUSE_TICKS=$(start_identifier "$REUSE_PID")
  fi
  printf '%s %s\n' "$REUSE_WIN" "$REUSE_TICKS" > "$ROOT/stdin-run/pid"
  touch "$ROOT/stdin-run/status.json"
  check "recycled live pid cannot override finished state" bash -c "'$PROGRESS' '$ROOT/stdin-run' | grep -q '^state: finished: ok'"

  mkdir -p "$ROOT/pid-reuse-run"
  printf '%s 1\n' "$REUSE_WIN" > "$ROOT/pid-reuse-run/pid"
  check "live pid with wrong start ticks is dead" bash -c "'$PROGRESS' '$ROOT/pid-reuse-run' | grep -q '^state: dead'"
  printf '%s %s\n' "$REUSE_WIN" "$REUSE_TICKS" > "$ROOT/pid-reuse-run/pid"
  check "live pid with matching start ticks is running" bash -c "'$PROGRESS' '$ROOT/pid-reuse-run' | grep -q '^state: running'"
  kill_tree_test "$REUSE_WIN"

  # Stage route (ADR 0004). Each case points ISS_STAGE_ROUTE_FILE at a scratch file for
  # one wrapper call; every other V1 case above stays isolated from the real table.
  ROUTE_DIR="$ROOT/route"; mkdir -p "$ROUTE_DIR"
  ROUTE_FILE="$ROUTE_DIR/stage-route"
  route_run() {
    # <name> <table file> <content: '-' leaves the file alone, '' removes it> [wrapper args]
    # ROUTE_CWD overrides the worktree (a --read-only dispatch needs a Git one),
    # ROUTE_HOME the worker home, ROUTE_SCENARIO the fake codex scenario, ROUTE_BIN the
    # table script the wrapper reads, FAKE_ROUTE_MODE what that stand-in answers and
    # ROUTE_ENV extra `env` arguments for one call (a key to pass or to unset).
    local name="$1" file="$2" state="$3"; shift 3
    if [ "$state" = - ]; then :; elif [ -z "$state" ]; then rm -f "$file"; else printf '%s\n' "$state" > "$file"; fi
    env ${ROUTE_ENV[@]+"${ROUTE_ENV[@]}"} ISS_STAGE_ROUTE_FILE="$file" CODEX_WORKER_HOME="${ROUTE_HOME:-$CODEX_WORKER_HOME}" \
      CODEX_WORKER_STAGE_ROUTE="${ROUTE_BIN:-$HERE/stage-route.sh}" FAKE_ROUTE_MODE="${FAKE_ROUTE_MODE:-}" \
      FAKE_CODEX_SCENARIO="${ROUTE_SCENARIO:-ok}" FAKE_CODEX_ARGS_LOG="$ROUTE_DIR/$name.args.jsonl" \
      "$WORKER" --cwd "${ROUTE_CWD:-$ROOT/v1}" --brief "$BRIEF" --run-dir "$ROUTE_DIR/$name" --retries 0 --time-limit 120 --idle-timeout 20 "$@" \
      >"$ROUTE_DIR/$name.out" 2>"$ROUTE_DIR/$name.err"
    ROUTE_EXIT=$?
  }
  ran_arg() {
    # The value after the first <flag> in the last codex invocation of a route run.
    node -e 'const a=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8").trim().split(/\r?\n/).pop());const i=a.indexOf(process.argv[2]);process.stdout.write(i<0?"<none>":a[i+1])' \
      "$(codex_home_for_platform "$ROUTE_DIR/$1/fake-codex-args.jsonl")" "$2"
  }
  ran_model() { ran_arg "$1" -m; }
  ran_effort() {
    node -e 'const a=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8").trim().split(/\r?\n/).pop());const c=a.find(x=>x.startsWith("model_reasoning_effort="));process.stdout.write(c?c.slice("model_reasoning_effort=".length):"<none>")' \
      "$(codex_home_for_platform "$ROUTE_DIR/$1/fake-codex-args.jsonl")"
  }
  notice_lines() { local n; n=$(grep -Fc "$1" "$2" 2>/dev/null) || n=0; printf '%s\n' "$n"; }
  ran_has() {
    # Succeeds when the last codex invocation of a route run has the argument $2.
    node -e 'const a=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8").trim().split(/\r?\n/).pop());process.exit(a.includes(process.argv[2])?0:1)' \
      "$(codex_home_for_platform "$ROUTE_DIR/$1/fake-codex-args.jsonl")" "$2"
  }

  # A route off the default overrides an explicit --model and --thinking and says so.
  route_run override "$ROUTE_FILE" implementation=codex-glm/glm-5.3/medium --model glm-5.4
  RO=$ROUTE_EXIT
  check "route off the default overrides --model (exit $RO)" test "$RO" -eq 0 -a "$(ran_model override)" = glm-5.3
  check "route effort reaches codex" test "$(ran_effort override)" = medium
  check "route line appears exactly once on stderr" test "$(notice_lines '阶段路由生效' "$ROUTE_DIR/override.err")" = 1
  check "route line names the stage, the route and the overridden --model" bash -c "grep -Fq '阶段路由生效：实现（implementation）：codex-glm / glm-5.3 / medium' '$ROUTE_DIR/override.err' && grep -Fq '覆盖 --model glm-5.4' '$ROUTE_DIR/override.err' && grep -Fq '复位 /grill-router use implementation=claude-glm/glm-5.3/high' '$ROUTE_DIR/override.err'"
  check "route line is in the run dir's stderr.log exactly once" test "$(notice_lines '阶段路由生效' "$ROUTE_DIR/override/stderr.log")" = 1
  check "status.json records the routed model, effort and profile" test "$(json "$ROUTE_DIR/override/status.json" model)" = glm-5.3 -a "$(json "$ROUTE_DIR/override/status.json" thinking)" = medium -a "$(json "$ROUTE_DIR/override/status.json" profile)" = codex-glm
  check "resume.json records the routed model, effort and profile" test "$(json "$ROUTE_DIR/override/resume.json" model)" = glm-5.3 -a "$(json "$ROUTE_DIR/override/resume.json" thinking)" = medium -a "$(json "$ROUTE_DIR/override/resume.json" profile)" = codex-glm
  route_run override-no-model "$ROUTE_FILE" implementation=codex-glm/glm-5.3/medium
  RO=$ROUTE_EXIT
  check "route off the default applies without --model (exit $RO)" test "$RO" -eq 0 -a "$(ran_model override-no-model)" = glm-5.3 -a "$(ran_effort override-no-model)" = medium
  check "route line without --model has no override part" bash -c "test \"\$(grep -Fc '阶段路由生效' '$ROUTE_DIR/override-no-model.err')\" -eq 1 && ! grep -Fq '覆盖 --model' '$ROUTE_DIR/override-no-model.err'"
  route_run override-thinking "$ROUTE_FILE" implementation=codex-glm/glm-5.3/medium --thinking low
  RO=$ROUTE_EXIT
  check "route off the default overrides --thinking (exit $RO)" test "$RO" -eq 0 -a "$(ran_effort override-thinking)" = medium
  check "route line names the overridden --thinking" grep -Fq '覆盖 --thinking low' "$ROUTE_DIR/override-thinking.err"
  route_run override-until "$ROUTE_FILE" 'implementation=codex-glm/glm-5.4/high@4102444800' --model glm-5.3
  RO=$ROUTE_EXIT
  check "route with an expiry runs the routed model (exit $RO)" test "$RO" -eq 0 -a "$(ran_model override-until)" = glm-5.4
  check "route line shows the expiry and the reset command" bash -c "grep -Eq '到期 [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2} [+-][0-9]{2}:[0-9]{2}；复位 /grill-router use implementation=claude-glm/glm-5.3/high' '$ROUTE_DIR/override-until.err'"

  # --read-only dispatches read the research stage, every other dispatch implementation.
  ROUTE_CWD="$ROOT/ro-clean-repo"
  route_run stage-research "$ROUTE_FILE" research=codex-glm/glm-5.4/high --read-only
  RO=$ROUTE_EXIT
  check "a --read-only dispatch runs on the research route (exit $RO)" test "$RO" -eq 0 -a "$(ran_model stage-research)" = glm-5.4 -a "$(ran_effort stage-research)" = high
  check "the research route line names the research stage and its reset command" bash -c "grep -Fq '阶段路由生效：调研起草（research）：codex-glm / glm-5.4 / high' '$ROUTE_DIR/stage-research.err' && grep -Fq '复位 /grill-router use research=codex-glm/glm-5.3/high' '$ROUTE_DIR/stage-research.err'"
  check "the research route's profile is recorded" test "$(json "$ROUTE_DIR/stage-research/status.json" profile)" = codex-glm
  route_run stage-implementation-2 "$ROUTE_FILE" implementation=codex-glm/glm-5.3/medium --read-only
  RO=$ROUTE_EXIT
  check "an implementation route does not reach a --read-only dispatch (exit $RO)" test "$RO" -eq 0 -a "$(ran_model stage-implementation-2)" = glm-5.3 -a "$(ran_effort stage-implementation-2)" = high -a "$(notice_lines '阶段路由生效' "$ROUTE_DIR/stage-implementation-2.err")" = 0
  ROUTE_CWD=
  route_run stage-implementation "$ROUTE_FILE" research=codex-glm/glm-5.4/high
  RO=$ROUTE_EXIT
  check "a dispatch without --read-only stays on the implementation route (exit $RO)" test "$RO" -eq 0 -a "$(ran_model stage-implementation)" = glm-5.3 -a "$(notice_lines '阶段路由生效' "$ROUTE_DIR/stage-implementation.err")" = 0

  # The default route: nothing is overridden, one line says it is the default, and an
  # explicit --model / --thinking is what codex runs on.
  route_run default-model "$ROUTE_FILE" '' --model glm-5.4
  RO=$ROUTE_EXIT
  check "without a table an explicit --model is honoured (exit $RO)" test "$RO" -eq 0 -a "$(ran_model default-model)" = glm-5.4 -a "$(ran_effort default-model)" = high
  check "no line says a route is in effect" test "$(notice_lines '阶段路由生效' "$ROUTE_DIR/default-model.err")" = 0
  check "the default route line names the default and the --model in effect" grep -Fq '阶段路由：实现（implementation）：claude-glm / glm-5.3 / high（默认）；--model glm-5.4 生效' "$ROUTE_DIR/default-model.err"
  check "the default route line is in stderr.log too" grep -Fq '阶段路由：实现（implementation）：claude-glm / glm-5.3 / high（默认）' "$ROUTE_DIR/default-model/stderr.log"
  check "status.json records the explicit model on the default route" test "$(json "$ROUTE_DIR/default-model/status.json" model)" = glm-5.4 -a "$(json "$ROUTE_DIR/default-model/status.json" thinking)" = high -a "$(json "$ROUTE_DIR/default-model/status.json" profile)" = claude-glm
  route_run default "$ROUTE_FILE" ''
  RO=$ROUTE_EXIT
  check "without a table the default route runs (exit $RO)" test "$RO" -eq 0 -a "$(ran_model default)" = glm-5.3 -a "$(ran_effort default)" = high
  check "the default route line is the only route line" bash -c "test \"\$(grep -c 'codex-worker: 阶段路由' '$ROUTE_DIR/default.err')\" -eq 1"
  route_run default-thinking "$ROUTE_FILE" '' --thinking low
  RO=$ROUTE_EXIT
  check "an explicit --thinking is honoured on the default route (exit $RO)" test "$RO" -eq 0 -a "$(ran_effort default-thinking)" = low
  check "the default route line names the --thinking in effect" grep -Fq '（默认）；--thinking low 生效' "$ROUTE_DIR/default-thinking.err"

  # Dispatch-time catalog check: the route line names a model the worker home's
  # catalog (model_catalog_json in its config.toml) does not list, and says nothing
  # about one it does list.
  CATALOG_HOME="$ROUTE_DIR/catalog-home"; mkdir -p "$CATALOG_HOME/sessions"
  printf 'model_catalog_json = "%s/models.json"\n\n[model_providers.custom]\nname = "custom"\nbase_url = "https://api.example.invalid/v1"\n' \
    "$(codex_home_for_platform "$CATALOG_HOME")" > "$CATALOG_HOME/config.toml"
  printf '{"models":[{"slug":"glm-5.4"},{"slug":"glm-5.3"}]}\n' > "$CATALOG_HOME/models.json"
  ROUTE_HOME="$CATALOG_HOME"
  route_run catalog-listed "$ROUTE_FILE" implementation=codex-glm/glm-5.3/medium
  RO=$ROUTE_EXIT
  check "a routed model inside the worker catalog runs (exit $RO)" test "$RO" -eq 0 -a "$(ran_model catalog-listed)" = glm-5.3
  check "the route line does not question a model inside the worker catalog" bash -c "test \"\$(grep -Fc '阶段路由生效' '$ROUTE_DIR/catalog-listed.err')\" -eq 1 && ! grep -Fq '不在 worker 目录' '$ROUTE_DIR/catalog-listed.err'"
  printf '{"models":[{"slug":"glm-5.4"}]}\n' > "$CATALOG_HOME/models.json"
  route_run catalog-missing "$ROUTE_FILE" implementation=codex-glm/glm-5.3/medium
  RO=$ROUTE_EXIT
  check "a routed model outside the worker catalog still runs (exit $RO)" test "$RO" -eq 0 -a "$(ran_model catalog-missing)" = glm-5.3
  check "the route line names a model outside the worker catalog" bash -c "test \"\$(grep -Fc '阶段路由生效' '$ROUTE_DIR/catalog-missing.err')\" -eq 1 && grep -Fq '不在 worker 目录，L1 未验' '$ROUTE_DIR/catalog-missing.err'"
  check "the route line puts the catalog note before the reset command" grep -Fq '不在 worker 目录，L1 未验；复位 /grill-router use implementation=claude-glm/glm-5.3/high' "$ROUTE_DIR/catalog-missing.err"
  printf '{"models":[{"slug":"glm-5.4"}]}\n' > "$CATALOG_HOME/models.json"
  route_run catalog-default "$ROUTE_FILE" ''
  RO=$ROUTE_EXIT
  check "the default route line carries the catalog note too (exit $RO)" bash -c "test $RO -eq 0 && grep -Fq 'claude-glm / glm-5.3 / high（默认）；不在 worker 目录，L1 未验' '$ROUTE_DIR/catalog-default.err'"
  ROUTE_HOME=

  # An expired route, an unknown line and an unreadable table all mean the default
  # again; the table's own hint about the last two reaches stderr and stderr.log.
  route_run expired "$ROUTE_FILE" 'implementation=codex-glm/glm-5.3/high@1000000000'
  RO=$ROUTE_EXIT
  check "an expired route runs on the default (exit $RO)" test "$RO" -eq 0 -a "$(ran_model expired)" = glm-5.3 -a "$(ran_effort expired)" = high
  check "an expired route has no line in effect" test "$(notice_lines '阶段路由生效' "$ROUTE_DIR/expired.err")" = 0 -a "$(notice_lines '阶段路由生效' "$ROUTE_DIR/expired/stderr.log")" = 0
  check "an expired route records the default route" test "$(json "$ROUTE_DIR/expired/status.json" model)" = glm-5.3 -a "$(json "$ROUTE_DIR/expired/status.json" thinking)" = high -a "$(json "$ROUTE_DIR/expired/status.json" profile)" = claude-glm
  route_run unknown "$ROUTE_FILE" implementation=codex-glm/gpt-x/high
  RO=$ROUTE_EXIT
  check "an unknown line runs on the default (exit $RO)" test "$RO" -eq 0 -a "$(ran_model unknown)" = glm-5.3 -a "$(notice_lines '阶段路由生效' "$ROUTE_DIR/unknown.err")" = 0
  check "the table's hint about an unknown line reaches stderr and stderr.log" bash -c "grep -Fq '不在已验证目录' '$ROUTE_DIR/unknown.err' && grep -Fq '不在已验证目录' '$ROUTE_DIR/unknown/stderr.log'"
  route_run broken "$ROUTE_FILE" $'garbage\nnot key value\n'
  RO=$ROUTE_EXIT
  check "an unreadable table runs on the default (exit $RO)" test "$RO" -eq 0 -a "$(ran_model broken)" = glm-5.3 -a "$(notice_lines '阶段路由生效' "$ROUTE_DIR/broken.err")" = 0
  check "the table's hint about an unreadable table reaches stderr and stderr.log" bash -c "grep -Fq '无法解析' '$ROUTE_DIR/broken.err' && grep -Fq '无法解析' '$ROUTE_DIR/broken/stderr.log'"
  # A line in effect that names the default model and effort counts as the default.
  route_run same-as-default "$ROUTE_FILE" implementation=codex-glm/glm-5.3/high --model glm-5.4
  RO=$ROUTE_EXIT
  check "a route on the default model and effort honours --model (exit $RO)" test "$RO" -eq 0 -a "$(ran_model same-as-default)" = glm-5.4 -a "$(notice_lines '阶段路由生效' "$ROUTE_DIR/same-as-default.err")" = 0
  # Once the implementation stage is back on its default, --model is honoured again.
  route_run reset "$ROUTE_FILE" $'research=codex-glm/glm-5.3/high\n' --model glm-5.4
  RO=$ROUTE_EXIT
  check "after the implementation route is reset --model is honoured again (exit $RO)" test "$RO" -eq 0 -a "$(ran_model reset)" = glm-5.4 -a "$(notice_lines '阶段路由生效' "$ROUTE_DIR/reset.err")" = 0

  # A route codex cannot run is a usage error that names the route and the reset
  # command: codex is not started.
  route_run refusal-effort "$ROUTE_FILE" implementation=claude-glm/glm-5.4/max
  RO=$ROUTE_EXIT
  check "a route effort codex-glm does not take exits 64 without starting codex (got $RO)" bash -c "test $RO -eq 64 && ! test -e '$ROUTE_DIR/refusal-effort/fake-codex-args.jsonl'"
  check "the refusal names the route, the effort and the reset command" bash -c "grep -Fq '实现（implementation）阶段是 claude-glm / glm-5.4 / max' '$ROUTE_DIR/refusal-effort.err' && grep -Fq '思考强度 max' '$ROUTE_DIR/refusal-effort.err' && grep -Fq '复位：/grill-router use implementation=claude-glm/glm-5.3/high' '$ROUTE_DIR/refusal-effort.err'"
  # A model outside codex-glm's combinations cannot be put in the table while the
  # catalog stands, so a stand-in table script answers one.
  FAKE_ROUTE="$ROUTE_DIR/fake-stage-route.sh"
  cat > "$FAKE_ROUTE" <<EOF
#!/usr/bin/env bash
# Stands in for scripts/stage-route.sh: answers from FAKE_ROUTE_MODE for the dispatch's
# own table, and defers to the real script for the default route (the wrapper reads it
# from /dev/null) and for a table file that does not exist.
case "\$ISS_STAGE_ROUTE_FILE" in /dev/null) exec "$HERE/stage-route.sh" "\$@" ;; esac
[ -e "\$ISS_STAGE_ROUTE_FILE" ] || exec "$HERE/stage-route.sh" "\$@"
case "\${FAKE_ROUTE_MODE:-}" in
  empty) exit 0 ;;
  fail) echo "stage-route: boom" >&2; exit 66 ;;
  opus) case "\$3" in profile) echo claude ;; model) echo opus ;; effort) echo high ;; esac; exit 0 ;;
  deepseek-opus) case "\$3" in profile) echo codex-deepseek ;; model) echo opus ;; effort) echo high ;; esac; exit 0 ;;
esac
exec "$HERE/stage-route.sh" "\$@"
EOF
  chmod +x "$FAKE_ROUTE"
  ROUTE_BIN="$FAKE_ROUTE"; FAKE_ROUTE_MODE=opus
  route_run refusal-model "$ROUTE_FILE" implementation=claude/opus/high
  RO=$ROUTE_EXIT
  check "a route model outside codex-glm's combinations exits 64 without starting codex (got $RO)" bash -c "test $RO -eq 64 && ! test -e '$ROUTE_DIR/refusal-model/fake-codex-args.jsonl'"
  check "the refusal names the route, the model and the reset command" bash -c "grep -Fq '实现（implementation）阶段是 claude / opus / high' '$ROUTE_DIR/refusal-model.err' && grep -Fq '模型 opus' '$ROUTE_DIR/refusal-model.err' && grep -Fq '复位：/grill-router use implementation=claude-glm/glm-5.3/high' '$ROUTE_DIR/refusal-model.err'"
  # When the table cannot answer, the run is a usage error too: codex is never
  # started without a route.
  FAKE_ROUTE_MODE=empty
  route_run read-empty "$ROUTE_FILE" implementation=codex-glm/glm-5.3/medium
  RO=$ROUTE_EXIT
  check "a table script that prints nothing exits 64 without starting codex (got $RO)" bash -c "test $RO -eq 64 && ! test -e '$ROUTE_DIR/read-empty/fake-codex-args.jsonl'"
  check "the error names the field that came back empty" grep -Fq -- '--print implementation profile returned nothing' "$ROUTE_DIR/read-empty.err"
  FAKE_ROUTE_MODE=fail
  route_run read-fail "$ROUTE_FILE" implementation=codex-glm/glm-5.3/medium
  RO=$ROUTE_EXIT
  check "a table script that fails exits 64 without starting codex (got $RO)" bash -c "test $RO -eq 64 && ! test -e '$ROUTE_DIR/read-fail/fake-codex-args.jsonl'"
  check "the error names the table script's exit code" grep -Fq -- '--print implementation profile exited 66' "$ROUTE_DIR/read-fail.err"
  ROUTE_BIN=; FAKE_ROUTE_MODE=

  # An explicit empty --model or --thinking never reaches codex.
  "$WORKER" --cwd "$ROOT/v1" --brief "$BRIEF" --run-dir "$ROUTE_DIR/empty-model" --model "" --retries 0 --time-limit 120 --idle-timeout 20 >/dev/null 2>"$ROUTE_DIR/empty-model.err"
  EM=$?
  check "an explicit empty --model exits 64 without starting codex (got $EM)" bash -c "test $EM -eq 64 && ! test -e '$ROUTE_DIR/empty-model/fake-codex-args.jsonl'"
  check "an explicit empty --model names the argument" grep -q -- '--model must not be empty' "$ROUTE_DIR/empty-model.err"
  "$WORKER" --cwd "$ROOT/v1" --brief "$BRIEF" --run-dir "$ROUTE_DIR/empty-thinking" --thinking "" --retries 0 --time-limit 120 --idle-timeout 20 >/dev/null 2>"$ROUTE_DIR/empty-thinking.err"
  ET=$?
  check "an explicit empty --thinking exits 64 without starting codex (got $ET)" bash -c "test $ET -eq 64 && ! test -e '$ROUTE_DIR/empty-thinking/fake-codex-args.jsonl'"
  check "an explicit empty --thinking names the argument" grep -q -- '--thinking must not be empty' "$ROUTE_DIR/empty-thinking.err"

  # Rule 1 and rule 2: with --model this selftest isolates the table, so the explicit
  # model is what codex gets even on a machine whose route is off the default; without
  # --model the wrapper takes the route from the table file the caller named.
  printf 'implementation=codex-glm/glm-5.3/medium\n' > "$ROUTE_DIR/outer.table"
  route_run rule1 /dev/null - --model glm-5.4
  RO=$ROUTE_EXIT
  check "rule 1: an explicit --model is isolated from a routed machine (exit $RO)" test "$RO" -eq 0 -a "$(ran_model rule1)" = glm-5.4 -a "$(ran_effort rule1)" = high -a "$(notice_lines '阶段路由生效' "$ROUTE_DIR/rule1.err")" = 0
  route_run rule2 "$ROUTE_DIR/outer.table" -
  RO=$ROUTE_EXIT
  check "rule 2: without --model the wrapper runs on the table's route (exit $RO, -m $(ran_model rule2))" test "$RO" -eq 0 -a "$(ran_model rule2)" = glm-5.3 -a "$(ran_effort rule2)" = medium -a "$(notice_lines '阶段路由生效' "$ROUTE_DIR/rule2.err")" = 1
  # A whole-suite run must not carry the V1/V2 isolation into L1: the L1 block restores
  # the table file rule 1 or 2 decided on at the entry. The probes run in a subshell, so
  # this level's own isolation, exported above, is never lifted in the parent shell; the
  # subshell exits with the number of probes that failed, to keep the count.
  L1_ISO_FAILS=$FAILS
  (
    CALLER_STAGE_ROUTE_FILE="$ROUTE_DIR/outer.table"; use_caller_route_file
    check "L1 restores a caller's table file" test "${ISS_STAGE_ROUTE_FILE:-}" = "$ROUTE_DIR/outer.table"
    CALLER_STAGE_ROUTE_FILE=__unset__; use_caller_route_file
    check "L1 drops the isolation when the caller set no table file" test "${ISS_STAGE_ROUTE_FILE+set}" != set
    exit $((FAILS - L1_ISO_FAILS))
  )
  L1_ISO_FAILED=$?; FAILS=$((FAILS + L1_ISO_FAILED))

  # A Resume keeps the first segment's model, effort and profile and prints no route
  # line, even when the table has since moved to another route; state saved before the
  # route table existed resumes the same way.
  ROUTE_SCENARIO=busy-forever
  route_run resume "$ROUTE_FILE" implementation=codex-glm/glm-5.3/medium --time-limit 6
  ROUTE_SCENARIO=ok
  RS=$ROUTE_EXIT
  check "routed first segment times out (got $RS)" test "$RS" -eq 5
  check "first segment saved the routed model, effort and profile" test "$(json "$ROUTE_DIR/resume/resume.json" model)" = glm-5.3 -a "$(json "$ROUTE_DIR/resume/resume.json" thinking)" = medium -a "$(json "$ROUTE_DIR/resume/resume.json" profile)" = codex-glm
  printf '%s\n' 'implementation=codex-glm/glm-5.4/xhigh' > "$ROUTE_FILE"
  env ISS_STAGE_ROUTE_FILE="$ROUTE_FILE" FAKE_CODEX_SCENARIO=ok FAKE_CODEX_ARGS_LOG="$ROUTE_DIR/resume-resumed.args.jsonl" \
    "$WORKER" --resume --run-dir "$ROUTE_DIR/resume" --retries 0 --time-limit 30 --idle-timeout 20 >"$ROUTE_DIR/resume-resumed.out" 2>"$ROUTE_DIR/resume-resumed.err"
  RR=$?
  check "resume under another route exit code (got $RR)" test "$RR" -eq 0
  check "resume keeps the first segment's model and effort" test "$(ran_model resume)" = glm-5.3 -a "$(ran_effort resume)" = medium
  check "resume prints no route line" bash -c "test \"\$(grep -c 'codex-worker: 阶段路由' '$ROUTE_DIR/resume-resumed.err')\" -eq 0"
  check "status.json after the resume keeps the first segment's route" test "$(json "$ROUTE_DIR/resume/status.json" model)" = glm-5.3 -a "$(json "$ROUTE_DIR/resume/status.json" thinking)" = medium -a "$(json "$ROUTE_DIR/resume/status.json" profile)" = codex-glm
  node -e 'const p=process.argv[1],f=require("fs");const s=JSON.parse(f.readFileSync(p+"/resume.json"));delete s.profile;s.thinking="";f.writeFileSync(p+"/resume.json",JSON.stringify(s,null,2))' "$ROUTE_DIR/default"
  env ISS_STAGE_ROUTE_FILE="$ROUTE_FILE" FAKE_CODEX_SCENARIO=ok "$WORKER" --resume --run-dir "$ROUTE_DIR/default" --retries 0 --time-limit 30 --idle-timeout 20 >/dev/null 2>"$ROUTE_DIR/legacy-resume.err"
  LR=$?
  LR_LINES=$(grep -c 'codex-worker: 阶段路由' "$ROUTE_DIR/legacy-resume.err")
  check "legacy resume state without a profile resumes without reading the table (got $LR)" test "$LR" -eq 0 -a "$(json "$ROUTE_DIR/default/status.json" profile)" = "" -a "$(json "$ROUTE_DIR/default/status.json" model)" = glm-5.3 -a "$(json "$ROUTE_DIR/default/status.json" thinking)" = "" -a "$LR_LINES" -eq 0

  # The codex-deepseek profile (issue #102): codex runs on the deepseek provider, the key
  # comes from DEEPSEEK_API_KEY, and the codex-glm cases above still run on custom.
  ROUTE_ENV=(DEEPSEEK_API_KEY=selftest-deepseek-key)
  route_run deepseek "$ROUTE_FILE" implementation=codex-deepseek/deepseek-flash/low
  RO=$ROUTE_EXIT
  check "a codex-deepseek route runs on the deepseek provider (exit $RO)" test "$RO" -eq 0 -a "$(ran_model deepseek)" = deepseek-flash -a "$(ran_effort deepseek)" = low
  check "codex-deepseek passes model_provider=deepseek" ran_has deepseek model_provider=deepseek
  check "codex-deepseek passes no model_provider=custom" bash -c "! grep -q 'model_provider=custom' '$ROUTE_DIR/deepseek.args.jsonl'"
  check "codex-deepseek sets its provider's stream limits" bash -c "grep -q 'model_providers.deepseek.stream_idle_timeout_ms=120000' '$ROUTE_DIR/deepseek.args.jsonl' && grep -q 'model_providers.deepseek.stream_max_retries=2' '$ROUTE_DIR/deepseek.args.jsonl'"
  check "codex-deepseek status.json records profile, model and effort" test "$(json "$ROUTE_DIR/deepseek/status.json" profile)" = codex-deepseek -a "$(json "$ROUTE_DIR/deepseek/status.json" model)" = deepseek-flash -a "$(json "$ROUTE_DIR/deepseek/status.json" thinking)" = low
  check "codex-deepseek resume.json records profile, model and effort" test "$(json "$ROUTE_DIR/deepseek/resume.json" profile)" = codex-deepseek -a "$(json "$ROUTE_DIR/deepseek/resume.json" model)" = deepseek-flash -a "$(json "$ROUTE_DIR/deepseek/resume.json" thinking)" = low
  check "codex-deepseek says the route on stderr" grep -Fq '阶段路由生效：实现（implementation）：codex-deepseek / deepseek-flash / low' "$ROUTE_DIR/deepseek.err"
  check "codex-deepseek says the route in stderr.log" grep -Fq '阶段路由生效：实现（implementation）：codex-deepseek / deepseek-flash / low' "$ROUTE_DIR/deepseek/stderr.log"

  # DEEPSEEK_BASE_URL sets the provider's endpoint; CODEX_WORKER_BASE_URL keeps priority.
  ROUTE_ENV=(DEEPSEEK_API_KEY=selftest-deepseek-key DEEPSEEK_BASE_URL=https://api.deepseek.com)
  route_run deepseek-url "$ROUTE_FILE" implementation=codex-deepseek/deepseek-flash/low
  check "DEEPSEEK_BASE_URL reaches the deepseek provider (exit $ROUTE_EXIT)" bash -c "test $ROUTE_EXIT -eq 0 && grep -q 'model_providers.deepseek.base_url=' '$ROUTE_DIR/deepseek-url.args.jsonl' && grep -q 'https://api.deepseek.com' '$ROUTE_DIR/deepseek-url.args.jsonl'"
  ROUTE_ENV=(DEEPSEEK_API_KEY=selftest-deepseek-key DEEPSEEK_BASE_URL=https://api.deepseek.com CODEX_WORKER_BASE_URL=http://127.0.0.1:1/v1)
  route_run deepseek-url-hook "$ROUTE_FILE" implementation=codex-deepseek/deepseek-flash/low
  check "CODEX_WORKER_BASE_URL keeps priority over DEEPSEEK_BASE_URL (exit $ROUTE_EXIT)" bash -c "test $ROUTE_EXIT -eq 0 && grep -q 'model_providers.deepseek.base_url=' '$ROUTE_DIR/deepseek-url-hook.args.jsonl' && grep -q 'http://127.0.0.1:1/v1' '$ROUTE_DIR/deepseek-url-hook.args.jsonl' && ! grep -q 'api.deepseek.com' '$ROUTE_DIR/deepseek-url-hook.args.jsonl'"

  # Without DEEPSEEK_API_KEY the route is a usage error and codex is not started.
  ROUTE_ENV=(-u DEEPSEEK_API_KEY)
  route_run deepseek-no-key "$ROUTE_FILE" implementation=codex-deepseek/deepseek-flash/low
  check "a codex-deepseek route without DEEPSEEK_API_KEY exits 64 without starting codex (got $ROUTE_EXIT)" bash -c "test $ROUTE_EXIT -eq 64 && ! test -e '$ROUTE_DIR/deepseek-no-key/fake-codex-args.jsonl'"
  check "the missing-key error names DEEPSEEK_API_KEY" grep -Fq 'needs DEEPSEEK_API_KEY in the environment' "$ROUTE_DIR/deepseek-no-key.err"
  ROUTE_ENV=

  # A model outside codex-deepseek's combinations is refused before codex starts: the
  # stand-in table answers codex-deepseek / opus.
  ROUTE_BIN="$FAKE_ROUTE"; FAKE_ROUTE_MODE=deepseek-opus
  ROUTE_ENV=(DEEPSEEK_API_KEY=selftest-deepseek-key)
  route_run refusal-deepseek-model "$ROUTE_FILE" implementation=codex-deepseek/opus/high
  check "a model outside codex-deepseek's combinations exits 64 without starting codex (got $ROUTE_EXIT)" bash -c "test $ROUTE_EXIT -eq 64 && ! test -e '$ROUTE_DIR/refusal-deepseek-model/fake-codex-args.jsonl'"
  check "the refusal names the codex-deepseek route and the model" bash -c "grep -Fq '实现（implementation）阶段是 codex-deepseek / opus / high' '$ROUTE_DIR/refusal-deepseek-model.err' && grep -Fq '模型 opus 不在 codex-deepseek 档案的已验证组合里' '$ROUTE_DIR/refusal-deepseek-model.err'"
  ROUTE_BIN=; FAKE_ROUTE_MODE=; ROUTE_ENV=

  # A Resume keeps the first segment's codex-deepseek provider.
  ROUTE_ENV=(DEEPSEEK_API_KEY=selftest-deepseek-key)
  ROUTE_SCENARIO=busy-forever
  route_run deepseek-resume "$ROUTE_FILE" implementation=codex-deepseek/deepseek-flash/low --time-limit 6
  ROUTE_SCENARIO=ok
  check "routed codex-deepseek first segment times out (got $ROUTE_EXIT)" test "$ROUTE_EXIT" -eq 5
  check "first segment saved the codex-deepseek profile" test "$(json "$ROUTE_DIR/deepseek-resume/resume.json" profile)" = codex-deepseek -a "$(json "$ROUTE_DIR/deepseek-resume/resume.json" model)" = deepseek-flash
  env ISS_STAGE_ROUTE_FILE="$ROUTE_FILE" DEEPSEEK_API_KEY=selftest-deepseek-key FAKE_CODEX_SCENARIO=ok \
    "$WORKER" --resume --run-dir "$ROUTE_DIR/deepseek-resume" --retries 0 --time-limit 30 --idle-timeout 20 >"$ROUTE_DIR/deepseek-resume-resumed.out" 2>"$ROUTE_DIR/deepseek-resume-resumed.err"
  RR=$?
  check "codex-deepseek resume exit code (got $RR)" test "$RR" -eq 0
  check "codex-deepseek resume keeps model_provider=deepseek" ran_has deepseek-resume model_provider=deepseek
  check "codex-deepseek resume keeps the model" test "$(ran_model deepseek-resume)" = deepseek-flash
  ROUTE_ENV=

  # A claude-deepseek implementation route (the Orca workers' launcher) runs here as
  # codex-deepseek: same model and effort on the deepseek provider, while status.json
  # keeps the table's entry. Before this, it fell to codex-glm and exited 64.
  ROUTE_ENV=(DEEPSEEK_API_KEY=selftest-deepseek-key)
  route_run claude-deepseek "$ROUTE_FILE" implementation=claude-deepseek/deepseek-flash/high
  RO=$ROUTE_EXIT
  check "a claude-deepseek route runs codex on deepseek-flash (exit $RO)" test "$RO" -eq 0 -a "$(ran_model claude-deepseek)" = deepseek-flash -a "$(ran_effort claude-deepseek)" = high
  check "claude-deepseek passes model_provider=deepseek" ran_has claude-deepseek model_provider=deepseek
  check "claude-deepseek passes no model_provider=custom" bash -c "! grep -q 'model_provider=custom' '$ROUTE_DIR/claude-deepseek.args.jsonl'"
  check "claude-deepseek status.json records the table's profile" test "$(json "$ROUTE_DIR/claude-deepseek/status.json" profile)" = claude-deepseek -a "$(json "$ROUTE_DIR/claude-deepseek/status.json" model)" = deepseek-flash
  ROUTE_ENV=(-u DEEPSEEK_API_KEY)
  route_run claude-deepseek-no-key "$ROUTE_FILE" implementation=claude-deepseek/deepseek-flash/high
  check "a claude-deepseek route without DEEPSEEK_API_KEY exits 64 without starting codex (got $ROUTE_EXIT)" bash -c "test $ROUTE_EXIT -eq 64 && ! test -e '$ROUTE_DIR/claude-deepseek-no-key/fake-codex-args.jsonl'"
  ROUTE_ENV=

  # The codex-glm path is untouched: the cases above still run on the custom provider.
  check "a codex-glm route keeps model_provider=custom" ran_has override model_provider=custom
  check "a codex-glm route has no deepseek provider argument" bash -c "! grep -q 'model_providers.deepseek' '$ROUTE_DIR/override.args.jsonl'"

  # --- claude-type headless research path (规格 #198 票 #202) ---
  # A fresh --read-only dispatch whose route profile is claude-type (claude, claude-glm,
  # claude-flash; not claude-deepseek) runs the claude launcher headless instead of
  # mapping the route back to codex. The fake stage-route answers the dispatch's own
  # table; it defers to the real script for the default route (/dev/null), so the
  # default stays the real one. The fake claude-glm speaks the claude stream-json shape
  # the worker normalizes into thread./turn./item. events.
  CLAUDE_DIR="$ROUTE_DIR/claude"; mkdir -p "$CLAUDE_DIR/bin"
  cat > "$CLAUDE_DIR/bin/fake-claude.js" <<'CLAUDEEOF'
#!/usr/bin/env node
const fs = require("fs");
const args = process.argv.slice(2);
if (process.env.FAKE_CLAUDE_ARGS_LOG) fs.appendFileSync(process.env.FAKE_CLAUDE_ARGS_LOG, JSON.stringify(args) + "\n");
if (process.env.FAKE_CLAUDE_LAUNCHER_LOG) fs.appendFileSync(process.env.FAKE_CLAUDE_LAUNCHER_LOG, String(process.env.CLAUDE_FAKE_LAUNCHER || "") + "\n");
// The prompt is the stdin file, never an argv element (规格 #198). Reading it here
// makes a regression to argv fail loudly: argv cannot reach this check.
const prompt = fs.readFileSync(0, "utf8");
if (process.env.FAKE_CLAUDE_PROMPT_LOG) fs.appendFileSync(process.env.FAKE_CLAUDE_PROMPT_LOG, JSON.stringify(prompt) + "\n");
if (!prompt) { console.error("fake claude: no prompt on stdin"); process.exit(2); }
// The official claude profile must arrive with the inherited ANTHROPIC_* settings
// cleared; record what is still set so the test can tell (规格 #198).
if (process.env.FAKE_CLAUDE_ENV_LOG) {
  const still = Object.keys(process.env)
    .filter(k => /^ANTHROPIC_|^CLAUDE_CODE_SUBAGENT_MODEL/.test(k) || k === "FLASH_ORCHESTRATOR")
    .sort();
  fs.appendFileSync(process.env.FAKE_CLAUDE_ENV_LOG, still.join(",") + "\n");
}
let count = 0;
if (process.env.FAKE_CLAUDE_COUNTER) {
  try { count = +fs.readFileSync(process.env.FAKE_CLAUDE_COUNTER, "utf8") || 0; } catch {}
  count++; fs.writeFileSync(process.env.FAKE_CLAUDE_COUNTER, String(count));
}
// A --resume continues the same claude session: the wrapper passes --resume <id> and the
// fake answers with that id in its init event, so the same session never forks.
const resumeAt = args.findIndex(a => a === "-r" || a === "--resume");
const resumeId = resumeAt >= 0 ? String(args[resumeAt + 1] || "") : "";
const scenario = process.env.FAKE_CLAUDE_SCENARIO || "ok";
const sid = resumeId || ("claude-sess-" + process.pid + "-" + Date.now());
const emit = e => process.stdout.write(JSON.stringify(e) + "\n");
const init = () => emit({type: "system", subtype: "init", session_id: sid, tools: ["Bash", "Read", "Grep", "Glob"]});
const say = (text, id) => emit({type: "assistant", session_id: sid, message: {id: id || ("msg_" + process.pid), role: "assistant", content: [{type: "text", text: text}]}});
const tool = (id, name, input) => emit({type: "assistant", session_id: sid, message: {id: id + "_m", role: "assistant", content: [{type: "tool_use", id: id, name: name, input: input}]}});
const toolResult = (id, content, isError) => emit({type: "user", session_id: sid, message: {role: "user", content: [{type: "tool_result", tool_use_id: id, content: content, is_error: !!isError}]}});
const finish = text => emit({type: "result", subtype: "success", is_error: false, result: text, session_id: sid, usage: {input_tokens: 100, output_tokens: 10}});
const fail = message => emit({type: "result", subtype: "error", is_error: true, result: message, session_id: sid});
const mutate = kind => {
  if (kind === "untracked") fs.writeFileSync("untracked.txt", "untracked\n");
  else fs.appendFileSync("tracked.txt", "changed by fake claude\n");
};
const okBody = () => { tool("toolu_1", "Bash", {command: "npm test"}); toolResult("toolu_1", "ok", false); say("done", "msg_done"); finish("done"); };
const okRun = () => { init(); okBody(); };
if (scenario === "ok" || scenario === "read-only-clean") okRun();
else if (scenario === "read-only-untracked") { mutate("untracked"); okRun(); }
else if (scenario === "read-only-tracked") { mutate("tracked"); okRun(); }
else if (scenario === "auth") { init(); fail("unexpected status 401 Unauthorized"); process.exit(1); }
else if (scenario === "mixed-auth-timeout") { init(); fail("unexpected status 401 Unauthorized; request timed out"); process.exit(1); }
else if (scenario === "ok-empty") { init(); finish(""); }
else if (scenario === "result-429") { init(); fail("API Error: 429 Too Many Requests"); process.exit(1); }
else if (scenario === "network-stderr") { init(); console.error("API Error: Connection error (ECONNRESET) while contacting the API"); process.exit(1); }
// Multi-line stderr: the earlier lines name a network error and a 5xx, the last line
// names no failure class. Only the last line may classify (docs/codex-backend.md), so
// this is an ordinary error (6), not a transient retry.
else if (scenario === "multiline-stderr-plain-last") { init(); console.error("API Error: 503 Service Unavailable"); console.error("connection reset while reading the response"); console.error("claude: could not start the project"); process.exit(1); }
else if (scenario === "retry-then-ok") { init(); if (count <= 2) { fail("API Error: 429 Too Many Requests"); process.exit(1); } okBody(); }
else if (scenario === "silent") { init(); setInterval(() => {}, 1000); }
else if (scenario === "answered-not-completed") { init(); say("final answer", "msg_final"); setInterval(() => {}, 1000); }
else if (scenario === "busy-forever") { init(); let n = 0; setInterval(() => { n += 1; emit({type: "assistant", session_id: sid, message: {id: "msg_b" + n, role: "assistant", content: [{type: "text", text: "working " + n}]}}); }, 300); }
else { console.error("unknown FAKE_CLAUDE_SCENARIO: " + scenario); process.exit(2); }
CLAUDEEOF
  for cb in claude claude-glm; do
    printf '#!/usr/bin/env bash\nCLAUDE_FAKE_LAUNCHER=%s exec node "$(dirname "$0")/fake-claude.js" "$@"\n' "$cb" > "$CLAUDE_DIR/bin/$cb"
    chmod +x "$CLAUDE_DIR/bin/$cb"
  done
  # claude-flash is faithful to launchers/claude-launcher.sh: flash.env sets bypass=1, so
  # it appends --dangerously-skip-permissions when the caller did not already pass it. The
  # V1 case then checks the wrapper's --disallowedTools still reaches the launcher's argv.
  cat > "$CLAUDE_DIR/bin/claude-flash" <<'FLASHEOF'
#!/usr/bin/env bash
has=
for a in "$@"; do if [ "$a" = --dangerously-skip-permissions ]; then has=1; fi; done
if [ -n "$has" ]; then
  CLAUDE_FAKE_LAUNCHER=claude-flash exec node "$(dirname "$0")/fake-claude.js" "$@"
fi
CLAUDE_FAKE_LAUNCHER=claude-flash exec node "$(dirname "$0")/fake-claude.js" "$@" --dangerously-skip-permissions
FLASHEOF
  chmod +x "$CLAUDE_DIR/bin/claude-flash"
  CLAUDE_FAKE_ROUTE="$CLAUDE_DIR/fake-stage-route.sh"
  cat > "$CLAUDE_FAKE_ROUTE" <<EOF
#!/usr/bin/env bash
case "\$ISS_STAGE_ROUTE_FILE" in /dev/null) exec "$HERE/stage-route.sh" "\$@" ;; esac
[ -e "\$ISS_STAGE_ROUTE_FILE" ] || exec "$HERE/stage-route.sh" "\$@"
case "\${FAKE_ROUTE_MODE:-}" in
  claude-research) case "\$3" in profile) echo claude-glm ;; model) echo glm-5.3 ;; effort) echo high ;; until) : ;; esac; exit 0 ;;
  claude-flash) case "\$3" in profile) echo claude-flash ;; model) echo glm-5.3-flash ;; effort) echo high ;; until) : ;; esac; exit 0 ;;
  claude-opus) case "\$3" in profile) echo claude ;; model) echo opus ;; effort) echo high ;; until) : ;; esac; exit 0 ;;
  claude-deepseek) case "\$3" in profile) echo claude-deepseek ;; model) echo deepseek-flash ;; effort) echo high ;; until) : ;; esac; exit 0 ;;
esac
exec "$HERE/stage-route.sh" "\$@"
EOF
  chmod +x "$CLAUDE_FAKE_ROUTE"
  CLAUDE_ROUTE_TABLE="$CLAUDE_DIR/stage-route"
  printf 'research=claude-glm/glm-5.3/high\n' > "$CLAUDE_ROUTE_TABLE"
  CLAUDE_RUN_ENV=()
  claude_run() {
    # <name> <scenario> <repo> [wrapper args...]; CLAUDE_RUN_ENV passes extra env.
    local name="$1" scenario="$2" repo="$3"; shift 3
    env PATH="$CLAUDE_DIR/bin:$PATH" \
      ISS_STAGE_ROUTE_FILE="$CLAUDE_ROUTE_TABLE" \
      CODEX_WORKER_HOME="$CODEX_WORKER_HOME" \
      CODEX_WORKER_STAGE_ROUTE="$CLAUDE_FAKE_ROUTE" \
      FAKE_ROUTE_MODE="${FAKE_ROUTE_MODE:-claude-research}" \
      FAKE_CLAUDE_SCENARIO="$scenario" \
      FAKE_CLAUDE_ARGS_LOG="$CLAUDE_DIR/$name.claude-args.jsonl" \
      FAKE_CLAUDE_LAUNCHER_LOG="$CLAUDE_DIR/$name.launcher" \
      FAKE_CLAUDE_PROMPT_LOG="$CLAUDE_DIR/$name.claude-prompt.jsonl" \
      FAKE_CLAUDE_ENV_LOG="$CLAUDE_DIR/$name.claude-env.log" \
      FAKE_CLAUDE_COUNTER="$CLAUDE_DIR/$name.claude-counter" \
      FAKE_CODEX_SCENARIO=ok \
      FAKE_CODEX_ARGS_LOG="$CLAUDE_DIR/$name.codex-args.jsonl" \
      ${CLAUDE_RUN_ENV[@]+"${CLAUDE_RUN_ENV[@]}"} \
      "$WORKER" --cwd "$ROOT/$repo" --brief "$BRIEF" --run-dir "$CLAUDE_DIR/$name" \
        --retries 0 --read-only "$@" >/dev/null 2>"$CLAUDE_DIR/$name.err"
    CLAUDE_EXIT=$?
  }
  carg() {
    node -e 'const a=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8").trim().split(/\r?\n/).pop());const i=a.indexOf(process.argv[2]);process.stdout.write(i<0?"<none>":a[i+1])' \
      "$(codex_home_for_platform "$CLAUDE_DIR/$1.claude-args.jsonl")" "$2"
  }
  chas() {
    node -e 'const a=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8").trim().split(/\r?\n/).pop());process.exit(a.includes(process.argv[2])?0:1)' \
      "$(codex_home_for_platform "$CLAUDE_DIR/$1.claude-args.jsonl")" "$2"
  }
  clauncher() { cat "$CLAUDE_DIR/$1.launcher" 2>/dev/null; }
  # The prompt the fake read from stdin on its latest invocation; C1 moved it off argv.
  cprompt_has() {
    node -e '
      const fs = require("fs");
      const rows = fs.readFileSync(process.argv[1], "utf8").trim().split(/\r?\n/);
      const prompt = JSON.parse(rows[rows.length - 1]);
      process.exit(String(prompt).includes(process.argv[2]) ? 0 : 1);
    ' "$(codex_home_for_platform "$CLAUDE_DIR/$1.claude-prompt.jsonl")" "$2"
  }
  # The inherited ANTHROPIC_*/CLAUDE_CODE_SUBAGENT_MODEL variables the fake still saw.
  cenv_still() { cat "$CLAUDE_DIR/$1.claude-env.log" 2>/dev/null; }
  claude_resume() {
    # <name> <scenario> [wrapper args...]: --resume the run dir a prior claude_run made.
    local name="$1" scenario="$2"; shift 2
    env PATH="$CLAUDE_DIR/bin:$PATH" \
      ISS_STAGE_ROUTE_FILE="$CLAUDE_ROUTE_TABLE" \
      CODEX_WORKER_HOME="$CODEX_WORKER_HOME" \
      CODEX_WORKER_STAGE_ROUTE="$CLAUDE_FAKE_ROUTE" \
      FAKE_ROUTE_MODE="${FAKE_ROUTE_MODE:-claude-research}" \
      FAKE_CLAUDE_SCENARIO="$scenario" \
      FAKE_CLAUDE_ARGS_LOG="$CLAUDE_DIR/$name.claude-args.jsonl" \
      FAKE_CLAUDE_LAUNCHER_LOG="$CLAUDE_DIR/$name.launcher" \
      FAKE_CLAUDE_PROMPT_LOG="$CLAUDE_DIR/$name.claude-prompt.jsonl" \
      FAKE_CLAUDE_ENV_LOG="$CLAUDE_DIR/$name.claude-env.log" \
      FAKE_CLAUDE_COUNTER="$CLAUDE_DIR/$name.claude-counter" \
      ${CLAUDE_RUN_ENV[@]+"${CLAUDE_RUN_ENV[@]}"} \
      "$WORKER" --resume --run-dir "$CLAUDE_DIR/$name" --retries 0 --time-limit 30 --idle-timeout 20 "$@" \
        >/dev/null 2>"$CLAUDE_DIR/$name.err"
    CLAUDE_EXIT=$?
  }

  new_readonly_repo claude-clean-repo
  new_readonly_repo claude-untracked-repo
  new_readonly_repo claude-tracked-repo

  claude_run claude-ok ok claude-clean-repo --time-limit 60 --idle-timeout 20
  check "claude research clean run exits 0 (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 0
  check "claude research runs the claude-glm launcher" test "$(clauncher claude-ok)" = claude-glm
  check "claude research never starts codex" bash -c "! test -e '$CLAUDE_DIR/claude-ok.codex-args.jsonl'"
  check "claude receives -p (headless print mode)" chas claude-ok -p
  check "claude receives the routed model with the glm [1m] suffix" test "$(carg claude-ok --model)" = 'glm-5.3[1m]'
  check "claude receives the routed thinking effort" test "$(carg claude-ok --effort)" = high
  check "claude status records harness claude" test "$(json "$CLAUDE_DIR/claude-ok/status.json" harness)" = claude
  check "claude status records the routed model, profile and thinking" test "$(json "$CLAUDE_DIR/claude-ok/status.json" model)" = glm-5.3 -a "$(json "$CLAUDE_DIR/claude-ok/status.json" profile)" = claude-glm -a "$(json "$CLAUDE_DIR/claude-ok/status.json" thinking)" = high
  check "claude resume.json records harness claude" test "$(json "$CLAUDE_DIR/claude-ok/resume.json" harness)" = claude
  check "claude status session id is recorded" test "$(json "$CLAUDE_DIR/claude-ok/status.json" session_id)" != ""
  check "claude status result_file points at result.md" bash -c "node -e 'const s=JSON.parse(require(\"fs\").readFileSync(process.argv[1],\"utf8\"));process.exit(typeof s.result_file===\"string\" && s.result_file.endsWith(\"/result.md\")?0:1)' \"\$(cygpath -m '$CLAUDE_DIR/claude-ok/status.json' 2>/dev/null || echo '$CLAUDE_DIR/claude-ok/status.json')\""
  check "claude result.md holds the final reply" grep -q '^done$' "$CLAUDE_DIR/claude-ok/result.md"
  check "claude progress reports finished ok" bash -c "'$PROGRESS' '$CLAUDE_DIR/claude-ok' | grep -q '^state: finished: ok'"
  check "claude progress shows the normalized command" bash -c "'$PROGRESS' '$CLAUDE_DIR/claude-ok' | grep -q 'npm test'"
  check "claude read-only forbids Edit" chas claude-ok Edit
  check "claude read-only forbids Write" chas claude-ok Write
  check "claude read-only forbids NotebookEdit" chas claude-ok NotebookEdit
  check "claude read-only keeps general Bash allowed" chas claude-ok Bash
  check "claude headless permission prompts are denied" test "$(carg claude-ok --permission-prompts)" = none
  check "claude MCP is off by default with strict config" chas claude-ok --strict-mcp-config
  check "claude MCP default passes an empty config" test "$(carg claude-ok --mcp-config)" = '{"mcpServers":{}}'
  # C1: the prompt arrives on stdin, not argv (claude's variadic options had been eating it).
  check "claude receives the prompt on stdin" cprompt_has claude-ok '本任务只读'
  check "claude prompt is not an argv element" bash -c "! grep -q '本任务只读' '$CLAUDE_DIR/claude-ok.claude-args.jsonl'"
  # The preamble is per harness: the claude path keeps the neutral wording, the codex
  # path keeps the measured spawn_agent wording (see the MCP preamble check above).
  check "claude prompt uses the harness-neutral efficiency preamble" cprompt_has claude-ok '如果当前环境提供子代理一类的工具'
  check "claude prompt omits the codex-only spawn_agent wording" bash -c "! grep -q 'spawn_agent' '$CLAUDE_DIR/claude-ok.claude-prompt.jsonl'"

  # implementation (no --read-only) stays on codex even when the fake table answers a
  # claude-type profile: the fake claude must never be called.
  env PATH="$CLAUDE_DIR/bin:$PATH" ISS_STAGE_ROUTE_FILE="$CLAUDE_ROUTE_TABLE" \
    CODEX_WORKER_HOME="$CODEX_WORKER_HOME" CODEX_WORKER_STAGE_ROUTE="$CLAUDE_FAKE_ROUTE" FAKE_ROUTE_MODE=claude-research \
    FAKE_CLAUDE_SCENARIO=ok FAKE_CLAUDE_ARGS_LOG="$CLAUDE_DIR/claude-impl.claude-args.jsonl" \
    FAKE_CODEX_SCENARIO=ok FAKE_CODEX_ARGS_LOG="$CLAUDE_DIR/claude-impl.codex-args.jsonl" \
    "$WORKER" --cwd "$ROOT/claude-clean-repo" --brief "$BRIEF" --run-dir "$CLAUDE_DIR/claude-impl" \
      --retries 0 --time-limit 60 --idle-timeout 20 >/dev/null 2>"$CLAUDE_DIR/claude-impl.err"
  IMPL_EXIT=$?
  check "implementation with a claude-type route still runs codex (got $IMPL_EXIT)" bash -c "test $IMPL_EXIT -eq 0 && test -s '$CLAUDE_DIR/claude-impl.codex-args.jsonl' && ! test -e '$CLAUDE_DIR/claude-impl.claude-args.jsonl'"

  # claude-deepseek research keeps the existing mapping to codex-deepseek.
  FAKE_ROUTE_MODE=claude-deepseek
  CLAUDE_RUN_ENV=(DEEPSEEK_API_KEY=selftest-deepseek-key)
  claude_run claude-deepseek ok claude-clean-repo --time-limit 60 --idle-timeout 20
  check "claude-deepseek research exits 0 (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 0
  check "claude-deepseek research still runs codex-deepseek" bash -c "test -s '$CLAUDE_DIR/claude-deepseek.codex-args.jsonl' && ! test -e '$CLAUDE_DIR/claude-deepseek.claude-args.jsonl' && grep -q 'model_provider=deepseek' '$CLAUDE_DIR/claude-deepseek.codex-args.jsonl' && grep -q 'deepseek-flash' '$CLAUDE_DIR/claude-deepseek.codex-args.jsonl'"
  CLAUDE_RUN_ENV=(); FAKE_ROUTE_MODE=

  # The claude (official) profile carries no [1m] suffix, runs the claude launcher, and
  # must not inherit a GLM-driven session's ANTHROPIC_*/subagent settings (规格 #198;
  # opus-review.sh clears the same set through lib-claude-exit.sh).
  FAKE_ROUTE_MODE=claude-opus
  CLAUDE_RUN_ENV=(ANTHROPIC_BASE_URL=https://glm-proxy.invalid/v1 ANTHROPIC_AUTH_TOKEN=fake-glm-token \
    ANTHROPIC_API_KEY=fake-glm-key ANTHROPIC_MODEL=glm-5.4 ANTHROPIC_DEFAULT_OPUS_MODEL=glm-5.4 \
    ANTHROPIC_DEFAULT_SONNET_MODEL=glm-5.3-flash ANTHROPIC_DEFAULT_HAIKU_MODEL=glm-5.3-flash \
    ANTHROPIC_DEFAULT_AGENT_MODEL=glm-5.4 CLAUDE_CODE_SUBAGENT_MODEL=glm-5.4 \
    CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1 FLASH_ORCHESTRATOR=)
  claude_run claude-opus ok claude-clean-repo --time-limit 60 --idle-timeout 20
  check "claude profile research runs the claude launcher (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 0 -a "$(clauncher claude-opus)" = claude
  check "claude profile passes opus without the glm suffix" test "$(carg claude-opus --model)" = opus
  check "claude profile clears inherited ANTHROPIC and subagent settings" test -z "$(cenv_still claude-opus)"
  CLAUDE_RUN_ENV=(); FAKE_ROUTE_MODE=

  # Read-only is a hard constraint: a clean run exits 0; a workspace change exits 8,
  # marks read_only_violation and lists the path.
  claude_run claude-untracked read-only-untracked claude-untracked-repo --time-limit 60 --idle-timeout 20
  check "claude read-only untracked change exits 8 (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 8
  check "claude read-only untracked status is violation" status_is "$CLAUDE_DIR/claude-untracked" violation
  check "claude read-only untracked path reported" changed_has "$CLAUDE_DIR/claude-untracked" untracked.txt
  claude_run claude-tracked read-only-tracked claude-tracked-repo --time-limit 60 --idle-timeout 20
  check "claude read-only tracked change exits 8 (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 8
  check "claude read-only tracked path reported" changed_has "$CLAUDE_DIR/claude-tracked" tracked.txt

  # Event-stream compatibility: claude progress counts drive idle/time-limit, and a
  # normal busy claude is not mistaken for a stall.
  claude_run claude-silent silent claude-clean-repo --time-limit 60 --idle-timeout 2
  check "claude silent run stalls on idle (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 7
  check "claude silent run status is stalled" status_is "$CLAUDE_DIR/claude-silent" stalled
  check "claude silent stall says no claude progress" grep -q 'no claude progress' "$CLAUDE_DIR/claude-silent/status.json"
  check "claude unsalvaged stall leaves no result.md" test ! -e "$CLAUDE_DIR/claude-silent/result.md"
  claude_run claude-busy busy-forever claude-clean-repo --time-limit 5 --idle-timeout 2
  check "claude progress keeps a busy run alive to Time limit (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 5
  check "claude busy run status is timeout" status_is "$CLAUDE_DIR/claude-busy" timeout
  check "claude timeout says claude did not finish" grep -q 'claude did not finish' "$CLAUDE_DIR/claude-busy/status.json"
  check "claude timed-out attempt leaves no result.md" test ! -e "$CLAUDE_DIR/claude-busy/result.md"
  claude_run claude-salvage answered-not-completed claude-clean-repo --time-limit 60 --idle-timeout 2
  check "claude idle salvage keeps exit 7 (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 7
  check "claude idle salvage saved the final reply" grep -q 'final answer' "$CLAUDE_DIR/claude-salvage/result.md"
  check "claude idle salvage records the salvaged status" bash -c "grep -q 'already gave a final reply' '$CLAUDE_DIR/claude-salvage/status.json'"
  claude_run claude-auth auth claude-clean-repo --time-limit 60 --idle-timeout 20
  check "claude result error classifies as auth (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 2
  check "claude auth status" status_is "$CLAUDE_DIR/claude-auth" auth
  # C2: a failed attempt writes no result.md, so it cannot be mistaken for a report.
  check "claude auth failure leaves no result.md" test ! -e "$CLAUDE_DIR/claude-auth/result.md"
  check "claude auth status result_file is null" test "$(json "$CLAUDE_DIR/claude-auth/status.json" result_file)" = null

  # --mcp three states on the claude path.
  claude_run claude-mcp-all ok claude-clean-repo --time-limit 60 --idle-timeout 20 --mcp all
  check "claude --mcp all exits 0 (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 0
  check "claude --mcp all passes no strict config" bash -c "test $CLAUDE_EXIT -eq 0 && ! grep -q 'strict-mcp-config' '$CLAUDE_DIR/claude-mcp-all.claude-args.jsonl' && ! grep -q 'mcp-config' '$CLAUDE_DIR/claude-mcp-all.claude-args.jsonl'"
  claude_run claude-mcp-named ok claude-clean-repo --time-limit 60 --idle-timeout 20 --mcp alpha
  check "claude named --mcp exits 64 (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 64
  check "claude named --mcp does not start claude" bash -c "! test -e '$CLAUDE_DIR/claude-mcp-named.claude-args.jsonl'"
  check "claude named --mcp names the follow-up ticket" grep -q 'follow-up ticket' "$CLAUDE_DIR/claude-mcp-named.err"

  # --add-dir is not silently dropped on the claude path: like a named --mcp it is a
  # usage error (exit 64), because build_claude_args has no slot to pass it.
  claude_run claude-add-dir ok claude-clean-repo --time-limit 60 --idle-timeout 20 --add-dir "$ROOT/claude-clean-repo"
  check "claude --add-dir exits 64 (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 64
  check "claude --add-dir does not start claude" bash -c "! test -e '$CLAUDE_DIR/claude-add-dir.claude-args.jsonl'"
  check "claude --add-dir names the unsupported flag" grep -q -- '--add-dir is not supported' "$CLAUDE_DIR/claude-add-dir.err"

  # --- claude Resume and failure/retry classification (规格 #198 票 #203) ---
  # A --resume continues the same claude session: the wrapper passes claude's
  # --resume <session-id>, keeps the first segment's model/effort/profile, read-only
  # baseline and MCP selection, and continues attempt numbering and new_commits.
  new_readonly_repo claude-resume-repo
  claude_run claude-resume busy-forever claude-resume-repo --time-limit 5 --idle-timeout 20
  CLAUDE_FIRST_EXIT=$CLAUDE_EXIT
  CLAUDE_OLD_SESSION=$(json "$CLAUDE_DIR/claude-resume/status.json" session_id)
  CLAUDE_FIRST_BASE_HEAD=$(json "$CLAUDE_DIR/claude-resume/resume.json" base_head)
  check "claude first segment times out (got $CLAUDE_FIRST_EXIT)" test "$CLAUDE_FIRST_EXIT" -eq 5
  check "claude first segment saved a claude session" test -n "$CLAUDE_OLD_SESSION"
  check "claude first segment saved harness, model, effort and profile" test "$(json "$CLAUDE_DIR/claude-resume/resume.json" harness)" = claude -a "$(json "$CLAUDE_DIR/claude-resume/resume.json" model)" = glm-5.3 -a "$(json "$CLAUDE_DIR/claude-resume/resume.json" thinking)" = high -a "$(json "$CLAUDE_DIR/claude-resume/resume.json" profile)" = claude-glm
  check "claude first segment saved the read-only baseline" test -s "$CLAUDE_DIR/claude-resume/fingerprint-start.json"

  claude_resume claude-resume ok
  check "claude resume exit code (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 0
  check "claude resume continues the same session" test "$(json "$CLAUDE_DIR/claude-resume/status.json" session_id)" = "$CLAUDE_OLD_SESSION"
  check "claude resume passes --resume with the saved session id" test "$(carg claude-resume --resume)" = "$CLAUDE_OLD_SESSION"
  check "claude resume never starts codex" bash -c "! test -e '$CLAUDE_DIR/claude-resume.codex-args.jsonl'"
  check "claude resume keeps harness claude" test "$(json "$CLAUDE_DIR/claude-resume/status.json" harness)" = claude
  check "claude resume keeps the first segment's model with the [1m] suffix" test "$(carg claude-resume --model)" = 'glm-5.3[1m]'
  check "claude resume keeps the first segment's effort" test "$(carg claude-resume --effort)" = high
  check "claude resume records the first segment's model and profile" test "$(json "$CLAUDE_DIR/claude-resume/status.json" model)" = glm-5.3 -a "$(json "$CLAUDE_DIR/claude-resume/status.json" profile)" = claude-glm -a "$(json "$CLAUDE_DIR/claude-resume/status.json" thinking)" = high
  check "claude resume increases segments to two" test "$(json "$CLAUDE_DIR/claude-resume/status.json" segments)" -eq 2
  check "claude resume continues the segment attempt count" test "$(json "$CLAUDE_DIR/claude-resume/status.json" attempts)" -eq 1
  check "claude resume continues the global attempt count" test "$(json "$CLAUDE_DIR/claude-resume/resume.json" attempts)" -eq 2
  check "claude resume keeps the first segment's base_head" test "$(json "$CLAUDE_DIR/claude-resume/resume.json" base_head)" = "$CLAUDE_FIRST_BASE_HEAD"
  check "claude resume counts new commits from the first base_head" test "$(json "$CLAUDE_DIR/claude-resume/status.json" new_commits)" -eq 0
  check "claude resume reuses the default MCP-off selection" chas claude-resume --strict-mcp-config
  check "claude resume prompt keeps the read-only instruction" bash -c "grep -q '本任务只读' '$CLAUDE_DIR/claude-resume/prompt-2.md' && grep -q '继续完成调查' '$CLAUDE_DIR/claude-resume/prompt-2.md'"
  check "claude resume receives the resume prompt on stdin" cprompt_has claude-resume '继续完成调查'
  check "claude resume result.md holds the resumed reply" grep -q '^done$' "$CLAUDE_DIR/claude-resume/result.md"

  # An --mcp all selection is saved and reused by the Resume: the resumed invocation carries
  # no --strict-mcp-config.
  new_readonly_repo claude-resume-mcp-repo
  claude_run claude-resume-mcp busy-forever claude-resume-mcp-repo --time-limit 5 --idle-timeout 20 --mcp all
  check "claude mcp-all resume setup times out (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 5
  check "claude mcp-all selection is saved" test "$(json "$CLAUDE_DIR/claude-resume-mcp/resume.json" mcp)" = all
  claude_resume claude-resume-mcp ok
  check "claude mcp-all resume exits 0 (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 0
  check "claude mcp-all resume reuses --mcp all (no strict config)" node -e '
    const fs = require("fs");
    const a = JSON.parse(fs.readFileSync(process.argv[1], "utf8").trim().split(/\r?\n/).pop());
    process.exit(a.includes("--strict-mcp-config") ? 1 : 0);
  ' "$(codex_home_for_platform "$CLAUDE_DIR/claude-resume-mcp.claude-args.jsonl")"

  # A Resume rejects the same fresh-run-only arguments on the claude path.
  "$WORKER" --resume --run-dir "$CLAUDE_DIR/claude-resume" --model glm-5.4 >/dev/null 2>&1
  check "claude resume rejects --model" test $? -eq 64
  "$WORKER" --resume --run-dir "$CLAUDE_DIR/claude-resume" --thinking low >/dev/null 2>&1
  check "claude resume rejects --thinking" test $? -eq 64
  "$WORKER" --resume --run-dir "$CLAUDE_DIR/claude-resume" --read-only >/dev/null 2>&1
  check "claude resume rejects --read-only" test $? -eq 64
  "$WORKER" --resume --run-dir "$CLAUDE_DIR/claude-resume" --mcp alpha >/dev/null 2>&1
  check "claude resume rejects --mcp" test $? -eq 64

  # Read-only is still a hard constraint after a Resume: a workspace change on the
  # resumed segment exits 8, marks read_only_violation and lists the path.
  new_readonly_repo claude-resume-ro-repo
  claude_run claude-resume-ro busy-forever claude-resume-ro-repo --time-limit 5 --idle-timeout 20
  check "claude read-only resume setup times out (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 5
  claude_resume claude-resume-ro read-only-tracked
  check "claude read-only resume violation exits 8 (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 8
  check "claude read-only resume status is violation" status_is "$CLAUDE_DIR/claude-resume-ro" violation
  check "claude read-only resume reports the changed path" changed_has "$CLAUDE_DIR/claude-resume-ro" tracked.txt

  # Failure classification matches the codex exit-code table: a network error on stderr
  # (no result event) and a 429 result error are both transient (exit 4).
  claude_run claude-network network-stderr claude-clean-repo --time-limit 60 --idle-timeout 20
  check "claude network error on stderr exits transient (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 4
  check "claude network error status is transient" status_is "$CLAUDE_DIR/claude-network" transient
  # Multi-line stderr classifies by its last non-empty line only: earlier network / 5xx
  # lines must not turn a plain launch failure into a transient retry.
  claude_run claude-multiline-stderr multiline-stderr-plain-last claude-clean-repo --time-limit 60 --idle-timeout 20
  check "claude multi-line stderr with a plain last line exits error (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 6
  check "claude multi-line stderr with a plain last line is not transient" status_is "$CLAUDE_DIR/claude-multiline-stderr" error
  check "claude multi-line stderr keeps the last line as the reason" grep -q 'could not start the project' "$CLAUDE_DIR/claude-multiline-stderr/status.json"
  claude_run claude-429 result-429 claude-clean-repo --time-limit 60 --idle-timeout 20
  check "claude 429 result error exits transient (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 4
  check "claude 429 result error status is transient" status_is "$CLAUDE_DIR/claude-429" transient
  # A message naming both an auth failure and a timeout keeps this path's order (auth,
  # then quota, then transient): auth wins, matching the path before the shared library.
  claude_run claude-mixed-auth-timeout mixed-auth-timeout claude-clean-repo --time-limit 60 --idle-timeout 20
  check "claude auth plus timeout stays auth (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 2
  check "claude auth plus timeout status is auth" status_is "$CLAUDE_DIR/claude-mixed-auth-timeout" auth

  # An ok turn whose final text is empty still creates result.md, so result_file names a
  # real file (the same shape as codex's -o on an ok turn).
  claude_run claude-ok-empty ok-empty claude-clean-repo --time-limit 60 --idle-timeout 20
  check "claude ok with empty text exits 0 (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 0
  check "claude ok with empty text creates result.md" test -f "$CLAUDE_DIR/claude-ok-empty/result.md"
  CLAUDE_EMPTY_RESULT=$(json "$CLAUDE_DIR/claude-ok-empty/status.json" result_file)
  check "claude ok with empty text keeps result_file on disk" test -n "$CLAUDE_EMPTY_RESULT" -a "$CLAUDE_EMPTY_RESULT" != null -a -f "$CLAUDE_EMPTY_RESULT"

  # claude-flash's launcher adds --dangerously-skip-permissions (flash.env bypass=1). The
  # wrapper must still pass --disallowedTools, so read-only keeps its tool ban on this
  # launcher's argv. Whether the real CLI honors the ban under bypass is ticket #187.
  FAKE_ROUTE_MODE=claude-flash
  claude_run claude-flash-bypass ok claude-clean-repo --time-limit 60 --idle-timeout 20
  FAKE_ROUTE_MODE=claude-research
  check "claude-flash bypass run exits 0 (got $CLAUDE_EXIT)" test "$CLAUDE_EXIT" -eq 0
  check "claude-flash launcher appended bypass" chas claude-flash-bypass --dangerously-skip-permissions
  check "claude-flash bypass still gets the disallowed tools" node -e '
    const fs = require("fs");
    const rows = fs.readFileSync(process.argv[1], "utf8").trim().split(/\r?\n/);
    const a = JSON.parse(rows[rows.length - 1]);
    const i = a.indexOf("--disallowedTools");
    const want = ["Edit", "Write", "NotebookEdit", "MultiEdit"];
    process.exit(i >= 0 && JSON.stringify(a.slice(i + 1, i + 1 + want.length)) === JSON.stringify(want) ? 0 : 1);
  ' "$(codex_home_for_platform "$CLAUDE_DIR/claude-flash-bypass.claude-args.jsonl")"

  # Retry: transient errors are retried up to --retries, attempt counts advance, and
  # each retry resumes the session the first attempt created.
  env PATH="$CLAUDE_DIR/bin:$PATH" ISS_STAGE_ROUTE_FILE="$CLAUDE_ROUTE_TABLE" \
    CODEX_WORKER_HOME="$CODEX_WORKER_HOME" CODEX_WORKER_STAGE_ROUTE="$CLAUDE_FAKE_ROUTE" FAKE_ROUTE_MODE=claude-research \
    FAKE_CLAUDE_SCENARIO=retry-then-ok FAKE_CLAUDE_ARGS_LOG="$CLAUDE_DIR/claude-retry.claude-args.jsonl" \
    FAKE_CLAUDE_COUNTER="$CLAUDE_DIR/claude-retry.claude-counter" \
    "$WORKER" --cwd "$ROOT/claude-clean-repo" --brief "$BRIEF" --run-dir "$CLAUDE_DIR/claude-retry" \
      --retries 2 --retry-wait 1 --time-limit 120 --idle-timeout 20 --read-only >/dev/null 2>"$CLAUDE_DIR/claude-retry.err"
  CLRETRY=$?
  check "claude transient retry succeeds (got $CLRETRY)" test "$CLRETRY" -eq 0
  check "claude retry counts three attempts" test "$(json "$CLAUDE_DIR/claude-retry/status.json" attempts)" -eq 3
  check "claude retry resumes the same session on every retry" node -e '
    const fs = require("fs");
    const rows = fs.readFileSync(process.argv[1], "utf8").trim().split(/\r?\n/).map(JSON.parse);
    const st = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
    if (rows.length < 3) process.exit(1);
    if (rows[0].includes("--resume") || rows[0].includes("-r")) process.exit(1);
    const second = rows[1].indexOf("--resume"), third = rows[2].indexOf("--resume");
    if (second < 0 || third < 0) process.exit(1);
    const id = rows[1][second + 1];
    if (!id || rows[2][third + 1] !== id) process.exit(1);
    if (st.session_id !== id) process.exit(1);
  ' "$(codex_home_for_platform "$CLAUDE_DIR/claude-retry.claude-args.jsonl")" "$(codex_home_for_platform "$CLAUDE_DIR/claude-retry/status.json")"

  # 票 #285 path-shape cases. Each comparison's two sides are spelled by different
  # sources: the model walk joins names with path.join while the route path came from
  # cygpath -m (on win32 "C:\…" vs "C:/…"), and the worker's run-dir line and the
  # test's expected pwd are two cd/pwd spellings of one directory (a POSIX "/c/…" vs
  # a native "C:/…"). The comparison must hold when the spellings differ. The MINGW
  # fixture is a second copy of the same shape as the one in test-design-session.sh
  # (fake uname + fake cygpath -m), kept separate rather than merged: the behaviors
  # have diverged (this one only maps /c/* to C:/…, that one prefixes C: on every
  # -m argument); it lives only ahead of PATH for these cases.
  MINGW_BIN="$ROOT/mingw-bin"; mkdir -p "$MINGW_BIN"
  cat > "$MINGW_BIN/uname" <<'EOF'
#!/usr/bin/env bash
printf 'MINGW64_NT-10.0-19045\n'
EOF
  cat > "$MINGW_BIN/cygpath" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "-m" ]; then
  case "${2:-}" in
    /c/*) printf 'C:%s\n' "${2#/c}" ;;
    *) printf '%s\n' "${2:-}" ;;
  esac
else
  printf '%s\n' "${2:-}"
fi
EOF
  chmod +x "$MINGW_BIN/uname" "$MINGW_BIN/cygpath"
  with_mingw_path() { PATH="$MINGW_BIN:$PATH" "$@"; }
  not() { ! "$@"; }

  RUN_DIR_SHAPE="$ROOT/run-dir-shape"; mkdir -p "$RUN_DIR_SHAPE"
  printf '运行目录：/c/foo/run\n效率要求：只读。\nSay hello.\n' > "$RUN_DIR_SHAPE/prompt-ok.md"
  check "run-dir check compares the worker's POSIX form with the native form" \
    with_mingw_path prompt_states_run_dir "$RUN_DIR_SHAPE/prompt-ok.md" "C:/foo/run"
  printf 'Say hello.\n运行目录：/c/foo/run\n' > "$RUN_DIR_SHAPE/prompt-late.md"
  check "run-dir check still requires the line before the Brief" \
    not with_mingw_path prompt_states_run_dir "$RUN_DIR_SHAPE/prompt-late.md" "C:/foo/run"
  printf '运行目录：/c/foo/other\nSay hello.\n' > "$RUN_DIR_SHAPE/prompt-wrong.md"
  check "run-dir check still rejects a different directory" \
    not with_mingw_path prompt_states_run_dir "$RUN_DIR_SHAPE/prompt-wrong.md" "C:/foo/run"
  printf '运行目录：C:/foo/run\n效率要求：只读。\nSay hello.\n' > "$RUN_DIR_SHAPE/prompt-ok-mirror.md"
  check "run-dir check compares the worker's native form with the POSIX form" \
    with_mingw_path prompt_states_run_dir "$RUN_DIR_SHAPE/prompt-ok-mirror.md" "/c/foo/run"

  # The fixture lives under $ROOT/route so the aggregate walk below, which skips
  # that directory, never counts it. Its own root is the nested model-shape dir,
  # passed through codex_home_for_platform like every other path node reads.
  MODEL_SHAPE="$ROUTE_DIR/model-shape"
  mkdir -p "$MODEL_SHAPE/default" "$MODEL_SHAPE/route/claude/deepseek"
  printf '[ "-m", "%s" ]\n' "$MODEL" > "$MODEL_SHAPE/default/fake-codex-args.jsonl"
  printf '[ "-m", "not-the-model-under-test" ]\n' > "$MODEL_SHAPE/route/claude/deepseek/fake-codex-args.jsonl"
  check "model walk skips the route directory by relative name, not by spelling" \
    codex_args_on_model "$(codex_home_for_platform "$MODEL_SHAPE")" "$MODEL"
  check "model walk still catches a mismatch outside route" \
    not codex_args_on_model "$(codex_home_for_platform "$MODEL_SHAPE")" "not-the-model-under-test"

  # Rule 3: every other V1 case ran codex on $MODEL, whatever the machine's table says.
  # On a mismatch print the offending case paths and their model values (the walk in
  # codex_args_on_model already computes them; they used to go to a discarded stderr,
  # and its route skip is by relative name, so route fixtures never enter the list).
  # A clean run prints nothing but the PASS line, so the PASS path is unchanged.
  V1_MODEL_MISMATCH=$(codex_args_on_model "$(codex_home_for_platform "$ROOT")" "$MODEL" 2>&1)
  V1_MODEL_CHECK_RC=$?
  if [ "$V1_MODEL_CHECK_RC" -eq 0 ]; then
    pass "every existing V1 case ran codex on \$MODEL ($MODEL)"
  else
    fail "every existing V1 case ran codex on \$MODEL ($MODEL)"
    printf '      cases not on %s (path: model):\n' "$MODEL"
    printf '%s\n' "$V1_MODEL_MISMATCH" | sed 's/^/        /'
  fi
  # The levels below run the real codex: back on the real HOME, and without the
  # V1 fake still exported — a leaked CODEX_WORKER_CODEX would make V2/L1/V3 run
  # the fake codex and never reach their provider, and the leaked scratch worker
  # home and test hooks would follow them too (票 #112).
  HOME=$V1_CALLER_HOME
  unset CODEX_WORKER_HOME CODEX_WORKER_CODEX CODEX_WORKER_SKIP_PREFLIGHT CODEX_WORKER_POLL
fi

# A flash session cannot run V1: codex-worker.sh refuses (exit 64) and V1 drives
# it directly. Say so and exit 0 rather than fail every check; the unified entry
# and release.sh skip the same entry (票 #112).
if { [ -z "$ONLY" ] || [ "$ONLY" = V1 ]; } && [ "${FLASH_ORCHESTRATOR:-}" = 1 ]; then
  echo "SKIP V1 fake codex (flash session: codex-worker.sh refuses to start with FLASH_ORCHESTRATOR=1; run outside a flash session, where CI and the non-flash full run cover V1)"
fi

if [ -z "$ONLY" ] || [ "$ONLY" = V2 ]; then
  echo "V2 real codex + mock provider"
  # Rule 3: V2 passes --model "$MODEL" explicitly and stays isolated from the real table.
  export ISS_STAGE_ROUTE_FILE=/dev/null
  V2_HOME="$ROOT/v2-home"; write_config "$V2_HOME" "http://127.0.0.1:1/v1"
  V2_WORKER_HOME="$V2_HOME"
  if command -v cygpath >/dev/null 2>&1; then V2_WORKER_HOME=$(cygpath -m "$V2_HOME"); fi
  export CODEX_WORKER_HOME="$V2_WORKER_HOME"
  PORT=$(node -e 'const n=require("net");const s=n.createServer();s.listen(0,"127.0.0.1",()=>{console.log(s.address().port);s.close()})')
  MOCK="$ROOT/mock"; mkdir -p "$MOCK"
  start_mock() {
    local mode="$1" port="$2"; shift 2
    node "$HERE/testing/mock-responses.js" "$port" "$mode" "$@" > "$MOCK/$mode-$port.log" 2>&1 &
    CLEAN_PIDS+=($!)
    [ -r /proc/$!/winpid ] && CLEAN_WIN+=("$(cat /proc/$!/winpid)")
    local i; for i in 1 2 3 4 5 6 7 8 9 10; do grep -q listening "$MOCK/$mode-$port.log" && return 0; sleep 1; done
    return 1
  }
  v2() { local name="$1" run="$ROOT/$2"; shift 2; "$@" --cwd "$ROOT/v1" --brief "$ROOT/brief.md" --run-dir "$run" --model "$MODEL" --retries 0 >/dev/null; }
  start_mock status "$PORT" 429 '{"error":{"code":"1302","message":"rate limit"}}'
  CODEX_WORKER_BASE_URL="http://127.0.0.1:$PORT/v1" CODEX_WORKER_SKIP_PREFLIGHT=0 "$WORKER" --cwd "$ROOT/v1" --brief "$ROOT/brief.md" --run-dir "$ROOT/v2-429" --model "$MODEL" --retries 0 --time-limit 120 --idle-timeout 60 >/dev/null
  R=$?; check "mock 429 exits transient (got $R)" test "$R" -eq 4; check "mock 429 names quota" bash -c "grep -q 'quota exhausted' '$ROOT/v2-429/status.json'"
  PORT2=$((PORT + 1)); start_mock status "$PORT2" 401 '{"error":{"message":"unauthorized"}}'
  CODEX_WORKER_BASE_URL="http://127.0.0.1:$PORT2/v1" "$WORKER" --cwd "$ROOT/v1" --brief "$ROOT/brief.md" --run-dir "$ROOT/v2-401" --model "$MODEL" --retries 0 --time-limit 120 --idle-timeout 60 >/dev/null
  R=$?; check "mock 401 exits auth (got $R)" test "$R" -eq 2
  CLOSED=$((PORT + 20)); T0=$(date +%s)
  CODEX_WORKER_BASE_URL="http://127.0.0.1:$CLOSED/v1" CODEX_WORKER_SKIP_PREFLIGHT=1 "$WORKER" --cwd "$ROOT/v1" --brief "$ROOT/brief.md" --run-dir "$ROOT/v2-closed" --model "$MODEL" --retries 0 --time-limit 150 --idle-timeout 150 >/dev/null
  R=$?; T1=$(date +%s); check "closed proxy detected within 150s ($((T1-T0))s)" bash -c "test $R -eq 4 && test $((T1-T0)) -le 150"
  PORT3=$((PORT + 2)); start_mock sse-hang "$PORT3"
  T2=$(date +%s)
  CODEX_WORKER_BASE_URL="http://127.0.0.1:$PORT3/v1" "$WORKER" --cwd "$ROOT/v1" --brief "$ROOT/brief.md" --run-dir "$ROOT/v2-sse" --model "$MODEL" --retries 0 --time-limit 600 --idle-timeout 600 >/dev/null
  R=$?; T3=$(date +%s); SSE=$((T3-T2))
  check "sse hang exits codex transient (got $R)" test "$R" -eq 4
  check "sse hang mentions stream idle/disconnection" bash -c "grep -Eiq 'stream|idle|disconnect' '$ROOT/v2-sse/status.json'"
  check "sse hang bounded by codex retry budget (${SSE}s)" test "$SSE" -le 480
  CODEX_WORKER_BASE_URL="http://127.0.0.1:$CLOSED/v1" CODEX_WORKER_SKIP_PREFLIGHT=0 "$WORKER" --cwd "$ROOT/v1" --brief "$ROOT/brief.md" --run-dir "$ROOT/v2-preflight" --model "$MODEL" --retries 0 >/dev/null
  R=$?; check "preflight failure is immediate transient (got $R)" test "$R" -eq 4
fi

if [ -z "$ONLY" ] || [ "$ONLY" = L1 ]; then
  echo "L1 real GLM (not run by agent)"
  # L1 follows rule 1/2, not the V1/V2/V3 isolation: put back the table file the entry decided on.
  use_caller_route_file
  mkdir -p "$ROOT/l1"; printf 'Reply with exactly the word: ok. Do not use any tools.\n' > "$ROOT/l1.brief"
  "$WORKER" --cwd "$ROOT/l1" --brief "$ROOT/l1.brief" --run-dir "$ROOT/l1-run" --model "$MODEL" --time-limit 120 --idle-timeout 30 --retries 0 >/dev/null
  [ $? -eq 0 ] && pass "codex answered on $MODEL" || fail "codex L1 failed"
fi

if [ -z "$ONLY" ] || [ "$ONLY" = V3 ]; then
  echo "V3 real GLM integration (not run by agent)"
  # Rule 3: V3 always passes --model "$MODEL" explicitly, so it is isolated from the real table like rule 1.
  export ISS_STAGE_ROUTE_FILE=/dev/null
  TDD_SKILL=$(ls -d "$HOME"/.claude/plugins/cache/mattpocock/mattpocock-skills/*/skills/*/tdd 2>/dev/null | sort -V | tail -1)
  [ -n "$TDD_SKILL" ] || TDD_SKILL="$HOME/.agents/skills/tdd"
  [ -d "$TDD_SKILL" ] || fail "tdd skill not found"
  REPO="$ROOT/v3-repo"; mkdir -p "$REPO"
  (
    cd "$REPO" && git init -q -b main
    printf '{"name":"codex-selftest","private":true,"scripts":{"test":"node --test"}}\n' > package.json
    printf 'node_modules/\n' > .gitignore
    printf '# selftest\n\nEvery commit message must start with `[selftest]`.\n' > CLAUDE.md
    git add -A && git commit -q -m "init" && git branch integration
    git worktree add -q "$ROOT/v3-clamp" -b clamp integration
    git worktree add -q "$ROOT/v3-resume" -b resume integration
    git worktree add -q "$ROOT/v3-parallel-1" -b parallel-1 integration
    git worktree add -q "$ROOT/v3-parallel-2" -b parallel-2 integration
  )
  cat > "$ROOT/clamp.brief" <<'EOF'
# Add `clamp`
Create `clamp.js` exporting `clamp(value, min, max)`, throwing RangeError when min > max.
Use node:test/node:assert in `clamp.test.js`, run `npm test`, and leave one clean commit.
EOF
  "$WORKER" --cwd "$ROOT/v3-clamp" --brief "$ROOT/clamp.brief" --run-dir "$ROOT/v3-clamp-run" --skill "$TDD_SKILL" --model "$MODEL" --time-limit 900 --idle-timeout 180 >/dev/null
  V3=$?
  check "V3 clamp exit 0 (got $V3)" test "$V3" -eq 0
  check "V3 clamp has new commits" test "$(json "$ROOT/v3-clamp-run/status.json" new_commits)" -ge 1
  check "V3 clamp clean and tested" bash -c "cd '$ROOT/v3-clamp' && test -z \"\$(git status --porcelain)\" && node --test"
  check "V3 SKILL.md was read" bash -c "grep -Eiq 'tdd.{0,80}SKILL.md|SKILL.md.{0,80}tdd' '$ROOT/v3-clamp-run/events.jsonl'"
  check "V3 CLAUDE commit rule obeyed" bash -c "git -C '$ROOT/v3-clamp' log --format=%s -1 | grep -q '^\[selftest\]'"

  cat > "$ROOT/str.brief" <<'EOF'
# Add string helpers
In `str.js`, implement and test `initials`, `truncate`, `slug`, and `pluralize` with
node:test/node:assert. Work test-first and leave one clean commit.
EOF
  "$WORKER" --cwd "$ROOT/v3-resume" --brief "$ROOT/str.brief" --run-dir "$ROOT/v3-resume-run" --skill "$TDD_SKILL" --model "$MODEL" --time-limit 10 --idle-timeout 180 >/dev/null
  check "V3 resume segment 1 timed out" test "$(json "$ROOT/v3-resume-run/status.json" status)" = timeout
  "$WORKER" --resume --run-dir "$ROOT/v3-resume-run" --time-limit 900 --idle-timeout 180 >/dev/null
  check "V3 resume finishes with two segments" test "$(json "$ROOT/v3-resume-run/status.json" segments)" -eq 2
  check "V3 resume has new commits" test "$(json "$ROOT/v3-resume-run/status.json" new_commits)" -ge 1
  check "V3 resume work tested" bash -c "cd '$ROOT/v3-resume' && node --test"

  for n in 1 2; do
    "$WORKER" --cwd "$ROOT/v3-parallel-$n" --brief "$ROOT/clamp.brief" --run-dir "$ROOT/v3-parallel-$n-run" --skill "$TDD_SKILL" --model "$MODEL" --time-limit 900 --idle-timeout 180 >/dev/null &
    eval "PAR_PID_$n=$!"
  done
  PROGRESS_SAW_RUNNING=false
  while kill -0 "$PAR_PID_1" 2>/dev/null || kill -0 "$PAR_PID_2" 2>/dev/null; do
    if [ -s "$ROOT/v3-parallel-1-run/pid" ] && "$PROGRESS" "$ROOT/v3-parallel-1-run" 3 2>/dev/null | grep -q '^state: running'; then PROGRESS_SAW_RUNNING=true; break; fi
    sleep 2
  done
  wait "$PAR_PID_1"; P1=$?; wait "$PAR_PID_2"; P2=$?
  check "V3 parallel workers both pass ($P1/$P2)" test "$P1" -eq 0 -a "$P2" -eq 0
  for n in 1 2; do
    check "V3 parallel run $n has commits" test "$(json "$ROOT/v3-parallel-$n-run/status.json" new_commits)" -ge 1
    check "V3 parallel run $n is clean" test -z "$(git -C "$ROOT/v3-parallel-$n" status --porcelain)"
  done
  check "V3 progress showed running worker" test "$PROGRESS_SAW_RUNNING" = true
  check "V3 no codex storage lock errors" bash -c "! grep -Eiq 'sqlite|database is locked' '$ROOT'/v3-parallel-*-run/stderr.log"
fi

echo
if [ "$FAILS" -eq 0 ]; then
  if [ -z "$ONLY" ] || [ "$ONLY" = V1 ] || [ "$ONLY" = V2 ]; then rm -rf "$ROOT"; fi
  echo "OK: all checks passed"
else
  echo "FAILED: $FAILS check(s). Scratch kept: $ROOT"; exit 1
fi

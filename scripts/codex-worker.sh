#!/usr/bin/env bash
# Run one External worker: a headless agent process (codex, or on the research path the
# claude CLI) inside a worktree, with a Brief. Terms follow GLOSSARY.md.
#
# The entry is named codex-worker.sh for history: it is still the single External worker
# entry, and it still runs codex for implementation and for codex-type research. A fresh
# --read-only dispatch whose Stage route profile is claude-type is the one exception: it
# runs the claude launcher headless (see "The claude path" below), which is why the name
# says codex while the file can drive a claude harness too. When the route table cannot
# name a claude profile for research (today's verified catalog has no research claude
# row), the dispatch runs codex exactly as before.
#
# Usage:
#   codex-worker.sh --cwd <worktree> --brief <file> --run-dir <dir>
#                    [--model <id>] [--time-limit 1800] [--idle-timeout 600]
#                    [--retries 2] [--retry-wait 60]
#                    [--thinking <low|medium|high|xhigh>] [--skill <dir>]...
#                    [--add-dir <dir>]...
#                    [--read-only] [--mcp <名字[,名字…]|all>]... [--no-slot]
#   codex-worker.sh --resume --run-dir <dir> [--time-limit ..] [--idle-timeout ..]
#                    [--retries ..] [--retry-wait ..] [--no-slot]
#
# The model (-m, or --model on the claude path) and the reasoning effort come from the
# Stage route table (GLOSSARY.md "Stage route", ADR 0004; scripts/stage-route.sh,
# ~/.claude/state/stage-route): a dispatch with --read-only is the research stage, any
# other the implementation stage. A fresh --read-only dispatch whose route profile is
# claude-type (claude, claude-glm, claude-flash; not claude-deepseek) runs that claude
# launcher headless (see "The claude path" below). Every other route runs codex: codex-glm
# through the codex-glm Launcher profile, and the implementation stage's claude-type
# profiles mapped back to codex-glm, since implementation still runs codex. codex-deepseek
# and claude-deepseek run codex on the DeepSeek provider (`[model_providers.deepseek]` in
# the worker home's config.toml, the key read from DEEPSEEK_API_KEY in the environment);
# the wrapper takes from the route its model and effort, and from a DeepSeek route its
# provider too. A route whose model or effort the codex profile does not take is a usage
# error (exit 64) that names the route and its reset command (/grill-router); the claude
# path trusts the route stage-route.sh already validated. Priority: the route when it is
# not the stage's default (its model or effort differs from the default's; every claude
# research route counts as off the default, since the research default is codex-glm), then
# an explicit --model / --thinking, then the default route. On every fresh run one line on
# stderr (also appended to the run dir's stderr.log) names the route; off the default it
# also names any overridden --model / --thinking, the expiry and the reset command.
# status.json and resume.json record the route in effect, as the table names it (profile,
# model, effort): on the codex path profile is the table's entry (research defaults to
# codex-glm; only a --read-only dispatch whose route is claude-type runs the claude path),
# not the launcher that ran; on the claude path it is the launcher that ran. A Resume does
# not read the table: it keeps what the first segment saved, provider included, and on each
# harness it continues the same session (codex its thread, the claude path its session).
#
# --time-limit is one segment's hard budget:
# it spans every attempt and retry wait since the segment started, and each attempt gets
# only the remainder. --idle-timeout is per attempt and counts only progress lines, meaning
# event types beginning thread., turn. or item.; on the claude path the wrapper normalizes
# claude's stream-json events into those same shapes, so claude's normal progress counts
# too. Top-level error lines such as "Reconnecting..." never reset it (F4). Three "waiting
# for network" errors since the last progress line mean the proxy is unreachable and are
# classified transient.
#
# --resume continues the same codex thread or claude session in the same worktree and run
# dir. It rejects --cwd, --brief, --model, --skill, --thinking, --add-dir and --mcp, loads
# resume.json, and refuses unless the saved session_id is non-empty. On the codex path it
# also refuses unless a rollout filename containing the id exists under the recorded codex
# home's sessions directory; the claude path skips that file check because the claude CLI
# owns its session store (a missing claude session fails inside the CLI on --resume rather
# than starting a fresh one). Resume uses resume.json's codex_home even when
# CODEX_WORKER_HOME changes; old state without that field follows the fresh-run home
# resolution order. A Resume gets new Time limit, Idle timeout and retry budgets; attempt
# numbering and new_commits continue from segment one.
#
# --read-only is codex-worker-only. The wrapper records a workspace fingerprint before
# segment one, prefixes every attempt prompt with a read-only instruction, and compares a
# fresh fingerprint after every segment. The fingerprint covers HEAD, the binary diff of
# every tracked change, and the hash of every untracked non-ignored file; files ignored by
# Git are intentionally not checked. Resume inherits the read-only setting and the first
# segment's baseline fingerprint, and rejects another --read-only like other fresh-run-only
# arguments.
#
# --mcp controls the MCP services defined in the worker home's config.toml.
# Without it every service is disabled with mcp_servers.<name>.enabled=false (services whose
# names are not bare TOML keys stay enabled and are warned about in stderr.log). --mcp all
# keeps the configured behavior; named selections keep only those services. Resume reuses the
# first segment's selection and rejects another --mcp. The claude path has its own three
# states: no --mcp passes --strict-mcp-config with an empty config ({"mcpServers":{}}), so
# no MCP server loads; --mcp all passes neither flag and uses the launcher's configured MCP;
# a named selection is a usage error (exit 64) saying a later ticket will add it.
#
# The claude path (fresh --read-only dispatch on a claude-type route) starts
# <profile> -p --model <model>[1m] --effort <effort> with --output-format stream-json
# --verbose, so the wrapper can translate the stream into the same thread./turn./item.
# events the codex path reads (attempt-<attempt>.jsonl, events.jsonl and watch.json keep
# their shapes, so progress.sh is unchanged). The prompt goes in on stdin from
# prompt-<attempt>.md, not as an argv element: claude's variadic options would swallow it
# and Windows argv is capped. Read-only is a hard constraint enforced two
# ways: the headless permission mode --permission-prompts none pre-approves the tools in
# --allowedTools (Read, Grep, Glob, WebFetch, WebSearch, Skill, Agent and general Bash --
# research needs gh, rg and git log) and forbids Edit, Write, NotebookEdit and MultiEdit
# with --disallowedTools; anything else the run asks for is denied. Bash can still write,
# so the workspace fingerprint and exit 8 remain the backstop. A completed attempt's final
# result event becomes result.md and result_file keeps its codex contract; an ok turn whose
# final text is empty still creates an empty result.md so result_file never dangles. A
# failed or timed-out attempt writes no result.md, and an idle timeout salvages a final
# reply the same way. --add-dir exits 64 on the claude path (the launcher takes only the
# argv build_claude_args builds, and no read-only caller sends one yet). status.json and
# resume.json carry a `harness` key (codex or claude) that a Resume restores. The claude
# path classifies failures with the same exit codes as codex (auth 2; rate limit or quota,
# including 429, 4; other network and 5xx errors 4; Time limit 5; stalled 7; read-only
# violation 8; usage 64), reading network errors from claude's result events and from the
# last line of the stderr it writes; the text rules live in lib-claude-exit.sh, shared with
# opus-review.sh.
#
# Run-dir files: brief.md; prompt-<attempt>.md (the finite stdin prompt, F8);
# attempt-<attempt>.jsonl; on the claude path attempt-<attempt>.claude.jsonl holds the raw
# claude stream-json before normalization, attempt-<attempt>.claude.err its stderr, and
# attempt-<attempt>.claude.cmds.json the tool_use id -> command map; accumulated
# events.jsonl; stderr.log; resume.json; status.json; queued while slot-waiting; result.md
# (codex -o output, the claude final result text, or a salvaged final agent_message);
# fingerprint-start.json and fingerprint-end.json in read-only mode (the first-segment
# baseline and each segment's final fingerprint); pid (this wrapper's Windows pid and
# Windows start ticks, or its POSIX pid and process start identity, so progress.sh cannot
# mistake a recycled pid for this worker); watch.json (live watchdog state); and an empty
# sessions/ (a legacy slot of the retired pi worker's run-dir layout, 规格 #26; codex's
# authoritative rollout stays under its home directory).
#
# Exit codes: 0 ok | 2 auth | 3 quota (documented for contract compatibility; codex
# event classification never distinguishes quota from 429) | 4 transient, retries used
# up or proxy unavailable | 5 Time limit reached (Resumable) | 6 other error | 7 stalled,
# not Resumable | 8 read-only violation | 64 bad usage. status.json's attempts and
# duration_s cover only the current segment; segments increases once per Resume;
# new_commits counts from the first segment's base_head; result_file is set for ok and for
# a stalled attempt whose final agent_message was salvaged. In read-only mode status.json
# also has read_only, read_only_violation, and sorted changed_paths (capped at 50 entries
# plus a "<+N more>" marker; "<HEAD>" when HEAD changed). A violation changes only ok to
# violation/exit 8; timeout, stalled, error, and other statuses keep their existing exit
# codes while still recording the violation.
#
# Salvage applies only when the last progress event is a completed agent_message and no
# command_execution remains in flight (#391). Otherwise an Idle timeout is a plain stall.
# The wrapper launches codex through exec with no MSYS program in between (F9-F11), uses
# event-based classification rather than codex's exit code (F1-F3), and confirms tree kills
# by liveness rather than localized taskkill output; POSIX kills collect the full descendant
# set before signalling so re-parented children cannot escape.
#
# codex 0.163 still has a built-in command policy that can reject rm -rf and
# Remove-Item -Recurse even with --dangerously-bypass-approvals-and-sandbox; Briefs
# should avoid asking workers to issue broad recursive deletes.
#
# Never trust "ok" alone: it only means codex emitted turn.completed. The caller must
# still inspect the worktree and rerun acceptance tests.
#
# CODEX_WORKER_PREFLIGHT configures the TCP preflight, in priority order:
# "off" skips it; "<host>:<port>" probes that explicit address; otherwise the target is
# derived from CODEX_WORKER_BASE_URL or the custom provider base_url in
# the worker home's config.toml. A derived target is probed only when its host
# is a loopback address (127.0.0.1, localhost, ::1, or another 127.* address), with the
# URL scheme supplying port 80 for http and 443 for https when no port is present.
# CODEX_WORKER_SKIP_PREFLIGHT=1 is the legacy alias for CODEX_WORKER_PREFLIGHT=off.
#
# Worker home resolution happens once: explicitly set CODEX_WORKER_HOME must exist;
# otherwise $HOME/.codex-worker is preferred, and only when it is absent does the wrapper
# fall back to ${CODEX_HOME:-$HOME/.codex} with a setup warning. Fresh state records the
# absolute home as resume.json's codex_home, and codex itself always receives that home in
# CODEX_HOME.
#
# Test hooks: CODEX_WORKER_CODEX swaps the codex executable; CODEX_WORKER_BASE_URL swaps
# the provider endpoint; CODEX_WORKER_POLL overrides the watchdog interval. TEST ONLY:
# CODEX_WORKER_TEST_BREAK_FINGERPRINT_END=1 makes the end-of-segment fingerprint fail;
# CODEX_WORKER_STAGE_ROUTE swaps the Stage route table script (stage-route.sh).

set -u

HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=lib-platform.sh
. "$HERE/lib-platform.sh"
STAGE_ROUTE="${CODEX_WORKER_STAGE_ROUTE:-$HERE/stage-route.sh}"

# The default model is defined only in the Stage route table (stage-route.sh); a fresh
# run asks for it in resolve_stage_route below. An explicit --model fills this in first.
MODEL=""
TIME_LIMIT=1800
IDLE_TIMEOUT=600
RETRIES=2
RETRY_WAIT=60
THINKING=""
ROUTE_PROFILE=""
HARNESS="codex"
# The one place that decides which harness is running: every branch that needs to know
# asks this predicate instead of comparing $HARNESS to a literal.
# HARNESS's default above is also the single default for state written without the key.
running_claude() { [ "$HARNESS" = claude ]; }
CWD=""
BRIEF=""
RUN_DIR=""
SKILLS=()
ADD_DIRS=()
MCP_REQUESTS=()
MCP_SERVERS=()
MCP=""
RESUME=false
READ_ONLY=false
NO_SLOT=false
GOT_CWD=false GOT_BRIEF=false GOT_MODEL=false GOT_THINKING=false GOT_SKILL=false GOT_ADD_DIR=false
GOT_READ_ONLY=false
GOT_MCP=false

die() { echo "codex-worker: $*" >&2; exit 64; }

# shellcheck source=lib-workers.sh
source "$HERE/lib-workers.sh"
# shellcheck source=lib-claude-exit.sh
source "$HERE/lib-claude-exit.sh"
# shellcheck source=lib-model-arg.sh
source "$HERE/lib-model-arg.sh"

while [ $# -gt 0 ]; do
  case "$1" in
    --cwd) CWD="$2"; GOT_CWD=true; shift 2 ;;
    --brief) BRIEF="$2"; GOT_BRIEF=true; shift 2 ;;
    --run-dir) RUN_DIR="$2"; shift 2 ;;
    --model) MODEL="$2"; GOT_MODEL=true; shift 2 ;;
    --time-limit) TIME_LIMIT="$2"; shift 2 ;;
    --idle-timeout) IDLE_TIMEOUT="$2"; shift 2 ;;
    --retries) RETRIES="$2"; shift 2 ;;
    --retry-wait) RETRY_WAIT="$2"; shift 2 ;;
    --thinking) THINKING="$2"; GOT_THINKING=true; shift 2 ;;
    --skill) SKILLS+=("$2"); GOT_SKILL=true; shift 2 ;;
    --add-dir) ADD_DIRS+=("$2"); GOT_ADD_DIR=true; shift 2 ;;
    --mcp) MCP_REQUESTS+=("$2"); GOT_MCP=true; shift 2 ;;
    --resume) RESUME=true; shift ;;
    --read-only) READ_ONLY=true; GOT_READ_ONLY=true; shift ;;
    --no-slot) NO_SLOT=true; shift ;;
    *) die "unknown argument: $1" ;;
  esac
done

# A flash Orchestrator must not start External workers on its own: its
# implementing roles are Orca workers the dispatch module starts (规格 #26). The
# two opt-ins are the step-2 exploration dispatch of /implement-spec-split and
# find-next's codex-worker steps (flash mode dispatches them all as --worker
# codex), each setting WORKER_ALLOW_FLASH=1 for that single call (2026-11-21;
# reworded 2026-11-28).
if [ "${FLASH_ORCHESTRATOR:-}" = 1 ] && [ "${WORKER_ALLOW_FLASH:-}" != 1 ]; then
  die "refusing to run in a flash session (FLASH_ORCHESTRATOR=1): implement Specs with /implement-spec-split <n>; only its step-2 exploration dispatch and find-next's --worker codex dispatches set WORKER_ALLOW_FLASH=1"
fi

if $RESUME; then
  [ -n "$RUN_DIR" ] || die "--resume needs --run-dir"
  [ -d "$RUN_DIR" ] || die "--resume: run dir not found: $RUN_DIR"
  [ -f "$RUN_DIR/resume.json" ] || die "--resume: no saved Resume state (resume.json) in $RUN_DIR; not starting a fresh session"
  $GOT_CWD && die "--resume reuses the saved worktree; do not pass --cwd"
  $GOT_BRIEF && die "--resume continues with a Resume prompt; do not pass --brief"
  $GOT_MODEL && die "--resume reuses the saved model; do not pass --model"
  $GOT_SKILL && die "--resume reuses the saved skills; do not pass --skill"
  $GOT_THINKING && die "--resume reuses the saved thinking level; do not pass --thinking"
  $GOT_ADD_DIR && die "--resume reuses the saved add dirs; do not pass --add-dir"
  $GOT_READ_ONLY && die "--resume reuses the saved read-only setting; do not pass --read-only"
  $GOT_MCP && die "--resume reuses the saved MCP selection; do not pass --mcp"
else
  [ -n "$CWD" ] && [ -d "$CWD" ] || die "--cwd must be an existing directory"
  [ -n "$BRIEF" ] && [ -f "$BRIEF" ] || die "--brief must be an existing file"
  [ -n "$RUN_DIR" ] || die "--run-dir is required"
  if $READ_ONLY; then
    [ "$(git -C "$CWD" rev-parse --is-inside-work-tree 2>/dev/null)" = true ] || die "--read-only requires --cwd to be a Git worktree"
    git -C "$CWD" rev-parse --verify HEAD >/dev/null 2>&1 || die "--read-only requires a Git worktree with a HEAD commit"
  fi
fi

normalize_mcp_selection() {
  local request parts part existing seen has_all joined="" duplicate
  for request in ${MCP_REQUESTS[@]+"${MCP_REQUESTS[@]}"}; do
    IFS=',' read -r -a parts <<< "$request"
    for part in ${parts[@]+"${parts[@]}"}; do
      [ -n "$part" ] || die "--mcp must be <name[,name...]|all>, not an empty name"
      [ "$part" = all ] && has_all=true
      [ "${has_all:-false}" = true ] && continue
      duplicate=false
      if [ -n "$joined" ]; then
        IFS=',' read -r -a seen <<< "$joined"
        for existing in ${seen[@]+"${seen[@]}"}; do
          [ "$existing" = "$part" ] && duplicate=true
        done
      fi
      $duplicate || joined="${joined:+$joined,}$part"
    done
  done
  if [ "${has_all:-false}" = true ]; then MCP=all; else MCP="$joined"; fi
}
normalize_mcp_selection

run_codex() {
  WATCHDOG=""; PROXY_DOWN=false
  local deadline=$((SEG_START + TIME_LIMIT))
  if [ "$(date +%s)" -ge "$deadline" ]; then
    echo "=== segment Time limit spent before attempt $ATTEMPT $(date -Iseconds) ===" >> "$STDERR"
    : > "$ATTEMPT_EVENTS"; WATCHDOG="time-limit"; return
  fi
  ATTEMPT_START=$(date +%s); LAST_PROGRESS_AT=$ATTEMPT_START; PROGRESS_LINES=0
  local cmd_args=("${ARGS[@]}") now progress waiting thread idle_for
  if [ "$USE_THREAD" = true ] && [ -n "$SESSION_ID" ]; then cmd_args+=(resume "$SESSION_ID" -); else cmd_args+=(-); fi
  (cd "$CWD" && CODEX_HOME="$CODEX_HOME_FOR_CODEX" exec "$CODEX_BIN" exec "${cmd_args[@]}" < "$PROMPT_FILE" > "$ATTEMPT_EVENTS" 2>>"$STDERR") &
  CODEX_PID=$!
  while kill -0 "$CODEX_PID" 2>/dev/null; do
    sleep "$POLL"; now=$(date +%s)
    IFS=$'\t' read -r progress waiting thread < <(event_stats "$ATTEMPT_EVENTS")
    if [ -n "${thread:-}" ] && [ "$thread" != "$SESSION_ID" ]; then SESSION_ID="$thread"; write_state; fi
    if [ "${progress:-0}" -gt "$PROGRESS_LINES" ]; then PROGRESS_LINES=$progress; LAST_PROGRESS_AT=$now; fi
    write_watch "$now"
    if [ "$now" -ge "$deadline" ]; then WATCHDOG="time-limit"; break; fi
    idle_for=$((now - LAST_PROGRESS_AT))
    if [ "$idle_for" -ge "$IDLE_TIMEOUT" ]; then WATCHDOG="idle"; break; fi
    if [ "${waiting:-0}" -ge 3 ]; then WATCHDOG="proxy"; PROXY_DOWN=true; break; fi
  done
  if [ -n "$WATCHDOG" ]; then
    echo "=== watchdog killed codex ($WATCHDOG) $(date -Iseconds) ===" >> "$STDERR"
    kill_tree "$CODEX_PID"
  fi
  wait "$CODEX_PID"; CODEX_EXIT=$?
}

# One claude attempt: run the routed launcher headless, translating its stream-json output
# into the codex-shaped events the idle/time-limit watchdog, salvage and classify already
# read. The launcher runs from Bash (as opus-review.sh does) so kill_tree covers it; the
# translation happens in this loop's poll and once more after the process ends. The prompt
# goes in on stdin (a file, F8-style), never as an argv element: claude's variadic options
# (--mcp-config, --allowedTools, --disallowedTools) would otherwise swallow it, and Windows
# argv is capped at 32767 characters. stdin also works with --resume: the wrapper still
# passes the saved session id. On the official `claude` launcher the inherited ANTHROPIC_*
# mappings are cleared first (claude_clean_anthropic_env, lib-claude-exit.sh), so a
# GLM-driven session does not make a claude-named research run talk to GLM.
run_attempt_claude() {
  WATCHDOG=""; PROXY_DOWN=false
  local deadline=$((SEG_START + TIME_LIMIT))
  if [ "$(date +%s)" -ge "$deadline" ]; then
    echo "=== segment Time limit spent before attempt $ATTEMPT $(date -Iseconds) ===" >> "$STDERR"
    : > "$ATTEMPT_EVENTS"; CLAUDE_ATTEMPT_STDERR=""; WATCHDOG="time-limit"; return
  fi
  ATTEMPT_START=$(date +%s); LAST_PROGRESS_AT=$ATTEMPT_START; PROGRESS_LINES=0
  local raw="$RUN_DIR/attempt-$ATTEMPT.claude.jsonl" errfile="$RUN_DIR/attempt-$ATTEMPT.claude.err" \
        cmds="$RUN_DIR/attempt-$ATTEMPT.claude.cmds.json" \
        offset=0 now progress waiting thread idle_for claude_args
  : > "$ATTEMPT_EVENTS"; : > "$raw"; : > "$errfile"; rm -f "$cmds"
  CLAUDE_ATTEMPT_STDERR="$errfile"
  # Continue the same claude session: a resumed segment's first attempt carries the saved
  # session id, and a retry within a segment carries the session the first attempt created
  # (the claude analogue of the codex thread resume). A plain fresh attempt starts a new one.
  claude_args=("${CLAUDE_ARGS[@]}")
  if [ "$SEG_ATTEMPT" -eq 1 ]; then
    $RESUME && [ -n "$SESSION_ID" ] && claude_args+=(--resume "$SESSION_ID")
  else
    [ -n "$SESSION_ID" ] && claude_args+=(--resume "$SESSION_ID")
  fi
  if [ "$CLAUDE_BIN" = claude ]; then
    ( claude_clean_anthropic_env; cd "$CWD" && exec "$CLAUDE_BIN" "${claude_args[@]}" ) \
      < "$PROMPT_FILE" > "$raw" 2>"$errfile" &
  else
    ( cd "$CWD" && exec "$CLAUDE_BIN" "${claude_args[@]}" ) \
      < "$PROMPT_FILE" > "$raw" 2>"$errfile" &
  fi
  CLAUDE_PID=$!
  while kill -0 "$CLAUDE_PID" 2>/dev/null; do
    sleep "$POLL"; now=$(date +%s)
    offset=$(claude_translate "$raw" "$ATTEMPT_EVENTS" "$cmds" "$offset")
    IFS=$'\t' read -r progress waiting thread < <(event_stats "$ATTEMPT_EVENTS")
    if [ -n "${thread:-}" ] && [ "$thread" != "$SESSION_ID" ]; then SESSION_ID="$thread"; write_state; fi
    if [ "${progress:-0}" -gt "$PROGRESS_LINES" ]; then PROGRESS_LINES=$progress; LAST_PROGRESS_AT=$now; fi
    write_watch "$now"
    if [ "$now" -ge "$deadline" ]; then WATCHDOG="time-limit"; break; fi
    idle_for=$((now - LAST_PROGRESS_AT))
    if [ "$idle_for" -ge "$IDLE_TIMEOUT" ]; then WATCHDOG="idle"; break; fi
  done
  if [ -n "$WATCHDOG" ]; then
    echo "=== watchdog killed claude ($WATCHDOG) $(date -Iseconds) ===" >> "$STDERR"
    kill_tree "$CLAUDE_PID"
  fi
  wait "$CLAUDE_PID"; CODEX_EXIT=$?
  # The per-attempt stderr is kept for failure classification; copy it into stderr.log too.
  cat "$errfile" >> "$STDERR"
  claude_translate "$raw" "$ATTEMPT_EVENTS" "$cmds" "$offset" >/dev/null
  # result.md is written only when this attempt completed: a failed, timed-out or
  # unsalvaged attempt must not leave an empty or half file for stage-dispatch.sh's
  # result.md fallback to mistake for a report.
}

salvage_reply() {
  local tmp="$RUN_DIR/.salvage-text" ok
  ok=$(SALVAGE_OUT="$(winpath "$tmp")" EVENT_FILE="$(winpath "$ATTEMPT_EVENTS")" node -e '
    const fs = require("fs"); let msg = null, lastProgress = null;
    const open = new Set();
    try {
      for (const line of fs.readFileSync(process.env.EVENT_FILE, "utf8").split("\n")) {
        if (!line) continue;
        try { const e = JSON.parse(line);
          if (/^(?:thread|turn|item)\./.test(String(e.type || ""))) lastProgress = e;
          if (e.type === "item.started" && e.item?.id && e.item.type === "command_execution") open.add(e.item.id);
          if (e.type === "item.completed" && e.item?.id) open.delete(e.item.id);
          if (e.type === "item.completed" && e.item?.type === "agent_message") msg = String(e.item.text || "");
        } catch {}
      }
    } catch {}
    const lastIsReply = lastProgress?.type === "item.completed" &&
      lastProgress.item?.type === "agent_message";
    const salvable = msg !== null && lastIsReply && open.size === 0;
    if (salvable) fs.writeFileSync(process.env.SALVAGE_OUT, msg);
    process.stdout.write(salvable ? "yes" : "no");
  ')
  if [ "$ok" = yes ]; then
    # write_result refuses an empty source; a salvaged empty reply still gets a
    # newline-only result.md so status.json's result_file points at a real file.
    write_result "$RUN_DIR/result.md" "$tmp" || printf '\n' > "$RUN_DIR/result.md"
    rm -f "$tmp"
    echo yes
  else
    rm -f "$tmp"
    echo no
  fi
}

# Classifies one attempt: $1 the attempt events, $2 the process exit code, $3 the harness
# (codex or claude, default codex) and $4 an optional file of text the claude CLI wrote to
# stderr. The codex branch is unchanged. The claude branch reads the same exit-code table:
# auth 2; rate limit or quota (429, 402, usage limit, too many requests) 4; other network
# and 5xx errors 4; anything else 6. Its text rules are not a second copy: the Node part
# only extracts the text, and lib-claude-exit.sh classifies it with the worker-order group
# (auth before quota before transient, the order this path always used). A quota there
# becomes the codex transient code 4, so claude's 429 keeps behaving like codex's.
classify() {
  local harness="${3:-codex}" text_path="${4:-}" text_env="" result cls msg thread display errline class
  [ -n "$text_path" ] && text_env="$(winpath "$text_path")"
  result=$(EVENT_FILE="$(winpath "$1")" CODEX_EXIT="$2" CLASSIFY_HARNESS="$harness" CLASSIFY_TEXT="$text_env" node -e '
    const fs = require("fs"); let lines = [];
    try { lines = fs.readFileSync(process.env.EVENT_FILE, "utf8").split("\n").filter(Boolean); } catch {}
    let failed = null, completed = false, lastError = "", thread = "";
    for (const line of lines) {
      let e; try { e = JSON.parse(line); } catch { continue; }
      if (e.type === "thread.started" && e.thread_id) thread = String(e.thread_id);
      if (e.type === "turn.completed") completed = true;
      if (e.type === "turn.failed") failed = e;
      if (e.type === "error") lastError = String(e.message || "");
    }
    if (completed) { console.log("ok\x1f\x1f" + thread); process.exit(0); }
    const harness = process.env.CLASSIFY_HARNESS || "codex";
    const clean = v => String(v || "").replace(/\s+/g, " ");
    const lastLine = text => text.split("\n").map(s => s.trim()).filter(Boolean).pop() || "";
    if (harness === "claude") {
      // The text classifies in Bash (lib-claude-exit.sh): emit the text, the display line
      // and, for the generic message, the last error line. claude-failed keeps the failure
      // message as the reason; claude-text is a run that died without a result event.
      const sep = "\x1f";
      if (failed) {
        const msg = failed.error ? clean(failed.error.message) : "";
        console.log(["claude-failed", msg, thread, msg, msg].join(sep)); process.exit(0);
      }
      let text = lastError;
      try { text += "\n" + fs.readFileSync(process.env.CLASSIFY_TEXT || "", "utf8"); } catch {}
      console.log(["claude-text", clean(text), thread, clean(lastLine(text)).slice(0, 300), clean(lastLine(lastError))].join(sep));
      process.exit(0);
    }
    if (failed) {
      const msg = failed.error ? clean(failed.error.message) : "";
      let cls = "error";
      if (/\b40[13]\b|身份验证|unauthori[sz]ed|invalid api key/i.test(msg)) cls = "auth";
      else if (/\b429\b/.test(msg)) cls = "transient429";
      else if (/stream disconnected|idle timeout|timed out|timeout|network|connection|ECONN|\b5\d\d\b/i.test(msg)) cls = "transient";
      console.log(cls + "\x1f" + msg + "\x1f" + thread); process.exit(0);
    }
    const suffix = lastError ? " (last error: " + lastError + ")" : "";
    console.log("error\x1fcodex exited " + process.env.CODEX_EXIT + " without turn.completed/turn.failed" + suffix + "\x1f" + thread);
  ')
  IFS=$'\037' read -r cls msg thread display errline <<< "$result"
  case "$cls" in
    claude-failed|claude-text)
      if [ "$cls" = claude-text ]; then local kind=claude-text; else local kind=claude-failed; fi
      # A claude-text run has no result event: classify the last non-empty stderr line
      # only (the display field), the contract docs/codex-backend.md states. Sending the
      # whole stderr would let a stack frame such as file.js:512:7 read as a 5xx or a bare
      # "network" turn an ordinary failure into a transient retry.
      if [ "$kind" = claude-text ]; then
        class=$(printf '%s' "$display" | claude_exit_class_worker)
      else
        class=$(printf '%s' "$msg" | claude_exit_class_worker)
      fi
      case "$class" in quota) class=transient ;; esac
      if [ "$class" = error ]; then
        cls=error
        if [ "$kind" = claude-text ]; then
          # Keep the reason: claude's event stream never carries an "error" line, so the
          # last stderr line (display) is where a launch or key failure shows up.
          msg="claude exited $2 without turn.completed/turn.failed${display:+ (stderr: $display)}"
        fi
      else
        cls=$class
        msg=$display
      fi
      ;;
  esac
  printf '%s\x1f%s\x1f%s' "${cls:-error}" "$msg" "$thread"
}

RETRY_PROMPT="The previous attempt was interrupted by an API error. Continue the task from where you left off, then finish with the report the brief asks for."
RESUME_PROMPT="You were paused because you reached the time limit. If the Brief allows commits, first commit the work that is done and passes its tests; if it says not to commit, keep everything uncommitted. Then continue the remaining work. If you still cannot finish, list the unfinished acceptance criteria in your final report."
READ_ONLY_PROMPT="本任务只读。不要修改、新建或删除任何文件；不要执行 git commit、git stash、git checkout 或 git reset；只运行查看、搜索和已有测试这类命令。请把结论写在最终回复里。"
READ_ONLY_RESUME_PROMPT="你因为到达时间上限被暂停。请继续完成调查，不要修改任何文件；如果仍然无法完成，请按 Brief 要求的报告格式给出目前的结论，并写明还没有确认的部分。"
# The efficiency preamble is chosen by harness: the codex path keeps the wording measured
# on 530 sessions (spawn_agent / explorer subagents); claude has a different subagent tool
# and no measured wording, so it gets a neutral one.
EFFICIENCY_PROMPT_CODEX="效率要求：互相独立的查看、搜索、测试命令放在同一轮里并行调用，不要一次只读一个文件。需要摸清几个互不依赖的模块、或跑几组互不相干的检查时，用 spawn_agent 开 explorer 子代理并行勘察：每个子代理给清楚范围和要回报的内容，等它们都完成再继续。修改文件、git 操作只由你自己做，不交给子代理。任务很小时不要开子代理。"
EFFICIENCY_PROMPT_CLAUDE="效率要求：互相独立的查看、搜索、测试命令放在同一轮里并行调用，不要一次只读一个文件。需要摸清几个互不依赖的模块、或跑几组互不相干的检查时，可以并行发起多个独立的勘察；如果当前环境提供子代理一类的工具，就用它们各自负责一块，每次给清楚范围和要回报的内容，等全部完成再继续。修改文件、git 操作只由你自己做，不交给并行勘察。任务很小时不要这样做。"

winpid_alive() { PID_W="$1" node -e 'try{process.kill(+process.env.PID_W,0);process.exit(0)}catch{process.exit(1)}'; }

posix_start_id() {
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

kill_tree() {
  local winpid=""
  [ -r "/proc/$1/winpid" ] && winpid=$(cat "/proc/$1/winpid")
  if [ -n "$winpid" ] && command -v taskkill >/dev/null 2>&1; then
    taskkill //T //F //PID "$winpid" >/dev/null 2>&1 || true
    local i
    for i in 1 2 3 4 5 6 7 8 9 10; do
      sleep 1
      if ! winpid_alive "$winpid"; then echo "kill confirmed: winpid $winpid" >> "$STDERR"; return 0; fi
    done
    taskkill //T //F //PID "$winpid" >/dev/null 2>&1 || true
    sleep 1
    if winpid_alive "$winpid"; then echo "kill FAILED: winpid $winpid still alive" >> "$STDERR"; return 1; fi
    echo "kill confirmed: winpid $winpid" >> "$STDERR"
  else
    local root="$1" pid_output child i alive
    [[ "$root" =~ ^[0-9]+$ ]] || { echo "kill FAILED: pid $root still alive" >> "$STDERR"; return 1; }
    # Resolve the entire tree before signalling: once a parent dies, its children are
    # re-parented and can no longer be found through the original root.
    pid_output=$(PID_ROOT="$root" node -e '
      const {spawnSync} = require("child_process");
      const table = spawnSync("ps", ["-A", "-o", "pid=", "-o", "ppid="], {encoding: "utf8"});
      if (table.error || table.status !== 0) process.exit(1);
      const children = new Map();
      for (const line of String(table.stdout || "").split("\n")) {
        const match = line.trim().match(/^(\d+)\s+(\d+)$/);
        if (!match) continue;
        const parent = +match[2], child = +match[1];
        children.set(parent, [...(children.get(parent) || []), child]);
      }
      const root = +process.env.PID_ROOT, seen = new Set([root]), queue = [root], out = [root];
      while (queue.length) {
        for (const pid of children.get(queue.shift()) || []) {
          if (seen.has(pid)) continue;
          seen.add(pid); queue.push(pid); out.push(pid);
        }
      }
      console.log(out.join(" "));
    ' 2>/dev/null || true)
    local pids=()
    [ -n "$pid_output" ] && read -r -a pids <<< "$pid_output"
    [ ${#pids[@]} -eq 0 ] && pids=("$root")  # ps failed: still kill and confirm the root
    for child in ${pids[@]+"${pids[@]}"}; do kill -TERM "$child" 2>/dev/null || true; done
    for i in 1 2 3 4 5 6 7 8 9 10; do
      alive=""
      for child in ${pids[@]+"${pids[@]}"}; do kill -0 "$child" 2>/dev/null && alive=1; done
      [ -z "$alive" ] && break
      sleep 1
    done
    for child in ${pids[@]+"${pids[@]}"}; do kill -KILL "$child" 2>/dev/null || true; done
    sleep 1
    wait "$root" 2>/dev/null || true
    alive=""
    for child in ${pids[@]+"${pids[@]}"}; do kill -0 "$child" 2>/dev/null && alive=1; done
    if [ -n "$alive" ]; then
      echo "kill FAILED: pid $root still alive" >> "$STDERR"; return 1
    fi
    echo "kill confirmed: pid $root (+$((${#pids[@]} - 1)) descendants)" >> "$STDERR"
  fi
}

event_stats() {
  EVENT_FILE="$(winpath "$1")" node -e '
    const fs = require("fs");
    let progress = 0, waiting = 0, thread = "";
    try {
      for (const line of fs.readFileSync(process.env.EVENT_FILE, "utf8").split("\n")) {
        if (!line) continue;
        let e; try { e = JSON.parse(line); } catch { continue; }
        const type = String(e.type || "");
        if (/^(?:thread|turn|item)\./.test(type)) { progress++; waiting = 0; }
        else if (e.type === "error" && /waiting for network/i.test(String(e.message || ""))) waiting++;
        if (e.type === "thread.started" && e.thread_id) thread = String(e.thread_id);
      }
    } catch {}
    process.stdout.write(progress + "\t" + waiting + "\t" + thread);
  '
}

# Translates complete claude stream-json lines from <raw> into codex-shaped events
# appended to <events>, reading from byte <offset>; prints the next byte offset, leaving a
# trailing partial line for the next call. system init becomes thread.started, assistant
# text becomes item.completed agent_message, tool_use/tool_result become command_execution
# start/complete, and result becomes turn.completed or turn.failed. The tool_use id ->
# command map lives in <cmds> across polls, so each poll reads only the new bytes instead of
# rebuilding the whole map from the raw file (which is O(n²) on a long run).
claude_translate() {
  CLAUDE_RAW="$(winpath "$1")" CLAUDE_EVENTS_FILE="$(winpath "$2")" CLAUDE_CMDS_FILE="$(winpath "$3")" \
  CLAUDE_OFFSET="${4:-0}" node -e '
    const fs = require("fs");
    let raw;
    try { raw = fs.readFileSync(process.env.CLAUDE_RAW); }
    catch { process.stdout.write("0"); process.exit(0); }
    let offset = +process.env.CLAUDE_OFFSET || 0;
    if (offset > raw.length) offset = 0;
    const nl = raw.lastIndexOf(10);
    if (nl < offset) { process.stdout.write(String(offset)); process.exit(0); }
    const text = raw.slice(offset, nl + 1).toString("utf8");
    const blocks = msg => (msg && Array.isArray(msg.content)) ? msg.content : [];
    const toolCommand = b => {
      const name = String(b.name || "tool");
      const input = (b.input && typeof b.input === "object") ? b.input : {};
      return typeof input.command === "string" ? input.command : name + " " + JSON.stringify(input);
    };
    // commands named in earlier poll windows, so a tool_result completes the item with the
    // same command progress.sh shows; this segment is added before it is translated.
    let cmdById;
    try { cmdById = new Map(Object.entries(JSON.parse(fs.readFileSync(process.env.CLAUDE_CMDS_FILE, "utf8")))); }
    catch { cmdById = new Map(); }
    for (const line of text.split("\n")) {
      if (!line) continue;
      let e; try { e = JSON.parse(line); } catch { continue; }
      if (e.type === "assistant") for (const b of blocks(e.message)) if (b && b.type === "tool_use" && b.id) cmdById.set(String(b.id), toolCommand(b));
    }
    const out = [];
    const push = o => out.push(JSON.stringify(o));
    let seq = 0;
    for (const line of text.split("\n")) {
      if (!line) continue;
      let e; try { e = JSON.parse(line); } catch { continue; }
      const type = String(e.type || "");
      if (type === "system" && e.subtype === "init") {
        if (e.session_id) push({type: "thread.started", thread_id: String(e.session_id)});
        continue;
      }
      if (type === "assistant" || type === "user") {
        for (const b of blocks(e.message)) {
          if (!b || typeof b !== "object") continue;
          if (b.type === "text" && typeof b.text === "string") {
            const id = "msg-" + ((e.message && e.message.id) || ("seq" + (++seq))) + "-text";
            push({type: "item.completed", item: {id: id, type: "agent_message", text: b.text}});
          } else if (b.type === "tool_use") {
            const id = String(b.id || ("tool-" + (++seq)));
            push({type: "item.started", item: {id: id, type: "command_execution", command: toolCommand(b), status: "in_progress"}});
          } else if (b.type === "tool_result") {
            const content = typeof b.content === "string" ? b.content : JSON.stringify(b.content || "");
            const tid = String(b.tool_use_id || ("tool-" + (++seq)));
            push({type: "item.completed", item: {id: tid, type: "command_execution", command: cmdById.get(tid) || "", exit_code: b.is_error ? 1 : 0, status: "completed", aggregated_output: content}});
          }
        }
        continue;
      }
      if (type === "result") {
        if (e.is_error) {
          const msg = typeof e.result === "string" ? e.result : (e.error ? String(e.error.message || e.error) : "claude reported an error");
          push({type: "turn.failed", error: {message: msg}});
        } else {
          const usage = e.usage || {};
          push({type: "turn.completed", usage: {input_tokens: +usage.input_tokens || 0, output_tokens: +usage.output_tokens || 0}});
        }
        continue;
      }
    }
    if (out.length) fs.appendFileSync(process.env.CLAUDE_EVENTS_FILE, out.join("\n") + "\n");
    if (cmdById.size) fs.writeFileSync(process.env.CLAUDE_CMDS_FILE, JSON.stringify(Object.fromEntries(cmdById)));
    process.stdout.write(String(nl + 1));
  '
}

# Writes a final reply into <out>, reading the reply from the file <src> so the whole
# reply never travels through an environment variable (which has a platform-dependent
# size cap). It does not create an empty or half result.md: an empty (or missing) source
# returns 1. salvage_reply handles the one deliberate exception -- a salvaged empty reply
# gets a newline-only result.md, so a salvaged attempt's result_file still names a real
# file. The codex path's salvage and the claude path's completed run share this writer.
write_result() {
  local out="$1" src="$2"
  [ -f "$src" ] || return 1
  [ -s "$src" ] || return 1
  RESULT_OUT="$(winpath "$out")" RESULT_SRC="$(winpath "$src")" node -e '
    const fs = require("fs");
    const t = fs.readFileSync(process.env.RESULT_SRC, "utf8");
    if (!t) process.exit(1);
    fs.writeFileSync(process.env.RESULT_OUT, t.endsWith("\n") ? t : t + "\n");
  '
}

# Extracts the claude run's final reply (the last result event's text, or else the last
# assistant text) into a scratch file and writes it through write_result. Only the
# successful attempt calls this; a stalled attempt is salvaged by salvage_reply from the
# normalized events. An ok turn always leaves result.md: when the final text is empty,
# write_result returns 1 and this creates an empty result.md so result_file never dangles
# (the same shape as codex's -o, which writes the file on an ok turn).
claude_result() {
  local src="$RUN_DIR/.claude-result"
  CLAUDE_RAW="$(winpath "$1")" node -e '
    const fs = require("fs");
    let text = "";
    try {
      for (const line of fs.readFileSync(process.env.CLAUDE_RAW, "utf8").split("\n")) {
        if (!line.trim()) continue;
        let e; try { e = JSON.parse(line); } catch { continue; }
        if (e.type === "result" && typeof e.result === "string") text = e.result;
        else if (e.type === "assistant" && e.message && Array.isArray(e.message.content)) {
          for (const b of e.message.content) if (b && b.type === "text" && typeof b.text === "string") text = b.text;
        }
      }
    } catch {}
    process.stdout.write(text);
  ' > "$src"
  write_result "$2" "$src" || : > "$2"
  rm -f "$src"
}

write_watch() {
  WATCH_SEGMENT="$SEGMENTS" WATCH_ATTEMPT="$ATTEMPT" WATCH_FILE="$(winpath "$ATTEMPT_EVENTS")" \
  WATCH_STARTED="$ATTEMPT_START" WATCH_PROGRESS="$LAST_PROGRESS_AT" WATCH_LINES="$PROGRESS_LINES" \
  WATCH_NOW="$1" RUN_DIR_W="$(winpath "$RUN_DIR")" node -e '
    const e = process.env;
    const j = {segment:+e.WATCH_SEGMENT, attempt:+e.WATCH_ATTEMPT, attempt_file:e.WATCH_FILE,
      started_at:+e.WATCH_STARTED, last_progress_at:+e.WATCH_PROGRESS,
      progress_lines:+e.WATCH_LINES, now:+e.WATCH_NOW};
    require("fs").writeFileSync(e.RUN_DIR_W + "/watch.json", JSON.stringify(j) + "\n");
  '
}

command -v node >/dev/null || die "node not found on PATH"
CODEX_BIN="${CODEX_WORKER_CODEX:-codex}"

# A path handed to native node goes through the platform library, the one
# place that knows the native spelling (ADR 0005, 票 #266). Pure forwarder to
# platform_native_path -- do not add logic here. With every call site in this
# file handing a path to node, inlining the library call would touch all of
# them for no behaviour change, so the short name stays (票 #253 审查 4).
winpath() { platform_native_path "$1"; }

configured_mcp_servers() {
  CODEX_CONFIG="$(winpath "$WORKER_HOME/config.toml")" node -e '
    const fs = require("fs");
    let text;
    try { text = fs.readFileSync(process.env.CODEX_CONFIG, "utf8"); }
    catch { process.exit(0); }
    const names = new Set();
    for (const line of text.split(/\r?\n/)) {
      const match = line.match(/^\s*\[\s*mcp_servers\s*\.\s*(?:"((?:\\.|[^"\\])*)"|\x27([^\x27]*)\x27|([A-Za-z0-9_-]+))\s*\]\s*(?:#.*)?$/);
      if (!match) continue;
      let name;
      if (match[3]) name = match[3];
      else if (match[2] !== undefined) name = match[2];
      else {
        try { name = JSON.parse("\"" + match[1] + "\""); }
        catch { name = match[1]; }
      }
      names.add(name);
    }
    process.stdout.write([...names].join("\n") + (names.size ? "\n" : ""));
  '
}

append_mcp_overrides() {
  local name selected available="" unknown="" keep
  IFS=',' read -r -a MCP_SELECTED <<< "$MCP"
  MCP_SERVERS=()
  while IFS= read -r name; do
    [ -n "$name" ] && MCP_SERVERS+=("$name")
  done < <(configured_mcp_servers)

  [ "$MCP" = all ] && return 0
  for name in ${MCP_SERVERS[@]+"${MCP_SERVERS[@]}"}; do available="${available:+$available, }$name"; done
  for selected in ${MCP_SELECTED[@]+"${MCP_SELECTED[@]}"}; do
    keep=false
    for name in ${MCP_SERVERS[@]+"${MCP_SERVERS[@]}"}; do
      [ "$name" = "$selected" ] && keep=true
    done
    $keep || unknown="${unknown:+$unknown, }$selected"
  done
  [ -z "$unknown" ] || die "--mcp has unknown service(s): $unknown; available MCP services: ${available:-none}"

  for name in ${MCP_SERVERS[@]+"${MCP_SERVERS[@]}"}; do
    keep=false
    for selected in ${MCP_SELECTED[@]+"${MCP_SELECTED[@]}"}; do
      [ "$name" = "$selected" ] && keep=true
    done
    if $keep; then continue; fi
    if [[ "$name" =~ ^[A-Za-z0-9_-]+$ ]]; then
      ARGS+=(-c "mcp_servers.$name.enabled=false")
    else
      echo "codex-worker: MCP service '$name' has a name that cannot be safely disabled; leaving it enabled" >> "$STDERR"
    fi
  done
}

# The argv of the claude path: the routed launcher headless with the routed model and
# effort, read-only tool rules, and the --mcp three states. --add-dir is a usage error
# here (exit 64): this argv has no slot for it yet. The model goes through lib-model-arg.sh's
# model_arg, the same [1m] rule stage-route.sh's --launch uses. Bash is allowed on purpose
# (research needs gh, rg and git log); the workspace fingerprint and exit 8 are the backstop
# for anything Bash writes.
CLAUDE_ARGS=()
CLAUDE_BIN=""
CLAUDE_ATTEMPT_STDERR=""
build_claude_args() {
  CLAUDE_BIN="$ROUTE_PROFILE"
  if [ "${#ADD_DIRS[@]}" -gt 0 ]; then
    die "--add-dir is not supported on the claude (research) path yet: the launcher takes only the argv build_claude_args builds; a follow-up ticket will add it"
  fi
  command -v "$CLAUDE_BIN" >/dev/null ||
    die "claude launcher not found on PATH: $CLAUDE_BIN (route profile ${ROUTE_PROFILE}); not starting claude"
  CLAUDE_ARGS=(-p --model "$(model_arg "$ROUTE_PROFILE" "$MODEL")" --effort "$THINKING"
    --output-format stream-json --verbose
    --permission-prompts none
    --allowedTools Bash Read Grep Glob WebFetch WebSearch Skill Agent
    --disallowedTools Edit Write NotebookEdit MultiEdit)
  case "$MCP" in
    "") CLAUDE_ARGS+=(--strict-mcp-config --mcp-config '{"mcpServers":{}}') ;;
    all) : ;;
    *) die "--mcp with named services is not supported on the claude (research) path yet: only --mcp all or no --mcp work here; a follow-up ticket will add named selections" ;;
  esac
}

workspace_fingerprint() {
  local target_file="$2" target_name
  target_name=$(basename "$target_file")
  if [ "$target_name" = fingerprint-end.json ] && [ "${CODEX_WORKER_TEST_BREAK_FINGERPRINT_END:-0}" = 1 ]; then
    echo "workspace fingerprint failed: test hook requested end fingerprint failure" >&2
    return 1
  fi
  FINGERPRINT_CWD="$(winpath "$1")" FINGERPRINT_FILE="$(winpath "$target_file")" node -e '
    const {spawnSync} = require("child_process");
    const crypto = require("crypto");
    const cwd = process.env.FINGERPRINT_CWD;
    const run = (args, binary = false, input = "") => {
      const r = spawnSync("git", args, {cwd, encoding: binary ? "buffer" : "utf8", input, maxBuffer: 64 * 1024 * 1024});
      if (r.status !== 0) throw new Error("git " + args.join(" ") + ": " + String(r.stderr || "").trim());
      return r.stdout || Buffer.alloc(0);
    };
    const splitNul = b => String(b).split("\0").filter(Boolean);
    const snapshot = () => {
      const head = run(["rev-parse", "HEAD"], true).toString("utf8").trim();
      const tracked = {};
      for (const file of splitNul(run(["diff", "--name-only", "-z", "HEAD"]))) {
        const diff = run(["diff", "HEAD", "--binary", "--", file], true);
        tracked[file] = crypto.createHash("sha256").update(diff).digest("hex");
      }
      const untracked = {};
      const untrackedFiles = splitNul(run(["ls-files", "--others", "--exclude-standard", "-z"]));
      if (untrackedFiles.some(file => file.includes("\n"))) {
        for (const file of untrackedFiles) {
          untracked[file] = run(["hash-object", "--", file], true).toString("utf8").trim();
        }
      } else if (untrackedFiles.length > 0) {
        const hashes = run(["hash-object", "--stdin-paths"], false, untrackedFiles.join("\n") + "\n").trim().split(/\r?\n/);
        if (hashes.length !== untrackedFiles.length) throw new Error("git hash-object returned an unexpected hash count");
        untrackedFiles.forEach((file, i) => untracked[file] = hashes[i]);
      }
      return {version: 1, head, tracked, untracked};
    };
    let value, error;
    for (let i = 0; i < 3; i++) {
      try { value = snapshot(); break; }
      catch (err) { error = err; Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 50); }
    }
    if (!value) { console.error("workspace fingerprint failed: " + error.message); process.exit(1); }
    require("fs").writeFileSync(process.env.FINGERPRINT_FILE, JSON.stringify(value));
  '
}

read_only_result() {
  READ_ONLY_START="$(winpath "$1")" READ_ONLY_NOW="$(winpath "$2")" node -e '
    const fs = require("fs");
    const before = JSON.parse(fs.readFileSync(process.env.READ_ONLY_START, "utf8"));
    const after = JSON.parse(fs.readFileSync(process.env.READ_ONLY_NOW, "utf8"));
    const changed = new Set();
    const tracked = new Set([...Object.keys(before.tracked || {}), ...Object.keys(after.tracked || {})]);
    for (const p of tracked) if ((before.tracked || {})[p] !== (after.tracked || {})[p]) changed.add(p);
    const untracked = new Set([...Object.keys(before.untracked || {}), ...Object.keys(after.untracked || {})]);
    for (const p of untracked) if ((before.untracked || {})[p] !== (after.untracked || {})[p]) changed.add(p);
    if (before.head !== after.head) changed.add("<HEAD>");
    const list = [...changed].sort(); // capped: the list travels through env vars to write_status
    const shown = list.length > 50 ? [...list.slice(0, 50), "<+" + (list.length - 50) + " more>"] : list;
    process.stdout.write((changed.size > 0 ? "true" : "false") + "\t" + JSON.stringify(shown));
  '
}

evaluate_read_only() {
  local result
  if ! workspace_fingerprint "$CWD" "$RUN_DIR/fingerprint-end.json"; then
    READ_ONLY_VIOLATION=true
    CHANGED_PATHS='["<fingerprint>"]'
    echo "=== read-only fingerprint check failed $(date -Iseconds) ===" >> "$STDERR"
    return
  fi
  if ! result=$(read_only_result "$RUN_DIR/fingerprint-start.json" "$RUN_DIR/fingerprint-end.json"); then
    READ_ONLY_VIOLATION=true; CHANGED_PATHS='["<fingerprint>"]'
    echo "=== read-only fingerprint comparison failed $(date -Iseconds) ===" >> "$STDERR"
    return
  fi
  IFS=$'\t' read -r READ_ONLY_VIOLATION CHANGED_PATHS <<< "$result"
  if ! RESULT_VALUE="$result" node -e '
    const parts = process.env.RESULT_VALUE.split("\t");
    if (parts.length !== 2 || !["true", "false"].includes(parts[0])) process.exit(1);
    if (!Array.isArray(JSON.parse(parts[1]))) process.exit(1);
  '; then
    READ_ONLY_VIOLATION=true; CHANGED_PATHS='["<fingerprint>"]'
    echo "=== read-only fingerprint comparison produced invalid output $(date -Iseconds) ===" >> "$STDERR"
  fi
}

mkdir -p "$RUN_DIR"
RUN_DIR=$(cd "$RUN_DIR" && pwd)
EVENTS="$RUN_DIR/events.jsonl"
STDERR="$RUN_DIR/stderr.log"
STATE_FILE="$RUN_DIR/resume.json"
POLL="${CODEX_WORKER_POLL:-5}"
[[ "$POLL" =~ ^[1-9][0-9]*$ ]] || die "CODEX_WORKER_POLL must be a positive integer"

absolute_home() {
  node -e 'console.log(require("path").resolve(process.argv[1]))' "$1"
}

resolve_worker_home() {
  if [ "${CODEX_WORKER_HOME+set}" = set ]; then
    [ -n "$CODEX_WORKER_HOME" ] || die "CODEX_WORKER_HOME must not be empty"
    [ -d "$CODEX_WORKER_HOME" ] || die "CODEX_WORKER_HOME directory does not exist: $CODEX_WORKER_HOME"
    WORKER_HOME=$(absolute_home "$CODEX_WORKER_HOME")
    return
  fi
  if [ -d "$HOME/.codex-worker" ]; then
    WORKER_HOME=$(absolute_home "$HOME/.codex-worker")
    return
  fi
  WORKER_HOME=$(absolute_home "${CODEX_HOME:-$HOME/.codex}")
  WORKER_HOME_WARNING="no worker home found; falling back to the legacy CODEX_HOME. Run scripts/setup-worker-home.sh to create a worker home."
}

# One line to the caller's stderr and to the run dir's stderr.log: a background
# Bash's stderr is fleeting, the run dir is what a person reads later.
emit_notice() {
  echo "codex-worker: $*" >&2
  if [ -w "$STDERR" ]; then
    echo "codex-worker: $*" >> "$STDERR"
  fi
}

emit_worker_home_warning() {
  # The claude path does not read the codex worker home, so its absence is not news.
  running_claude && return 0
  [ -n "$WORKER_HOME_WARNING" ] || return 0
  emit_notice "warning: $WORKER_HOME_WARNING"
}

format_until() {
  node -e '
    const date = new Date(Number(process.argv[1]) * 1000);
    const pad = (n) => String(n).padStart(2, "0");
    const offset = -date.getTimezoneOffset();
    const sign = offset >= 0 ? "+" : "-";
    const zone = sign + pad(Math.floor(Math.abs(offset) / 60)) + ":" + pad(Math.abs(offset) % 60);
    console.log(`${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ` +
      `${pad(date.getHours())}:${pad(date.getMinutes())} ${zone}`);
  ' "$1" 2>/dev/null || printf '@%s' "$1"
}

# What the codex Launcher profiles run, mirroring their lines of the verified
# catalog in stage-route.sh: the models listed for each and the efforts they take
# (codex has no max). Keep the two in step.
CODEX_PROFILE_MODELS='glm-5.3 glm-5.4'
CODEX_DEEPSEEK_PROFILE_MODELS='deepseek-flash'
CODEX_PROFILE_EFFORTS='low medium high xhigh'

# Prints yes, no or unknown: is $1 listed in the worker home's model catalog, the file
# named by model_catalog_json in its config.toml? unknown means the catalog cannot be
# read, and the caller skips the check then. A dispatch-time hint only (a failure
# attribution, never a refusal): the table's verified catalog is the repository's own
# global whitelist and does not look at this machine; the two coexist.
catalog_status() {
  WORKER_HOME_W="$(winpath "$WORKER_HOME")" CATALOG_MODEL="$1" node -e '
    const fs = require("fs"), path = require("path"), os = require("os");
    const unknown = () => { console.log("unknown"); process.exit(0); };
    let text;
    try { text = fs.readFileSync(path.join(process.env.WORKER_HOME_W, "config.toml"), "utf8"); }
    catch { unknown(); }
    let catalog = null;
    for (const line of text.split(/\r?\n/)) {
      if (/^\s*\[/.test(line)) break; // model_catalog_json is a root key
      const match = line.match(/^\s*model_catalog_json\s*=\s*(?:"((?:\\.|[^"\\])*)"|\x27([^\x27]*)\x27|([^#\s]+))\s*(?:#.*)?$/);
      if (!match) continue;
      if (match[3] !== undefined) catalog = match[3];
      else if (match[2] !== undefined) catalog = match[2];
      else { try { catalog = JSON.parse("\"" + match[1] + "\""); } catch { catalog = match[1]; } }
    }
    if (!catalog) unknown();
    if (catalog === "~" || catalog.startsWith("~/")) catalog = path.join(os.homedir(), catalog.slice(1));
    let data;
    try { data = JSON.parse(fs.readFileSync(catalog, "utf8")); }
    catch { unknown(); }
    // The catalog is {"models": [{"slug": ...}]} today; walking every string keeps the
    // check honest if the entry key changes.
    const names = new Set();
    const walk = value => {
      if (typeof value === "string") names.add(value);
      else if (Array.isArray(value)) value.forEach(walk);
      else if (value && typeof value === "object") Object.values(value).forEach(walk);
    };
    walk(data);
    console.log(names.has(process.env.CATALOG_MODEL) ? "yes" : "no");
  ' 2>/dev/null || echo unknown
}

# The Stage route of a fresh run (GLOSSARY.md "Stage route", ADR 0004): research with
# --read-only, implementation otherwise. Reads the route into ROUTE_PROFILE, ROUTE_MODEL,
# ROUTE_EFFORT and ROUTE_UNTIL, then sets MODEL and THINKING to what codex is started
# on, and says the route on stderr and in stderr.log. stage-route.sh is a hard
# dependency on purpose: when it cannot answer, the run exits 64 here rather than start
# codex without a route.
ROUTE_TABLE=
ROUTE_STAGE=
ROUTE_VALUE=
route_read() {
  # Reads one field of ROUTE_STAGE's route into ROUTE_VALUE from ROUTE_TABLE: the
  # dispatch's own table, or /dev/null for the stage's default route (a table without a
  # line reads as the default). The table's hints go to $2. `until` may be empty; every
  # other field must have a value.
  local field=$1
  ROUTE_VALUE=$(ISS_STAGE_ROUTE_FILE="$ROUTE_TABLE" "$STAGE_ROUTE" --print "$ROUTE_STAGE" "$field" 2>"$2") ||
    die "$STAGE_ROUTE --print $ROUTE_STAGE $field exited $? for $ROUTE_TABLE; not starting codex without a route"
  [ -n "$ROUTE_VALUE" ] || [ "$field" = until ] ||
    die "$STAGE_ROUTE --print $ROUTE_STAGE $field returned nothing for $ROUTE_TABLE; not starting codex without a route"
}

resolve_stage_route() {
  local hints default_route default_model default_effort label line notes= why= off_default=false route_profile route_profile_models
  if $READ_ONLY; then ROUTE_STAGE=research; label='调研起草（research）'
  else ROUTE_STAGE=implementation; label='实现（implementation）'; fi
  ROUTE_TABLE=${ISS_STAGE_ROUTE_FILE:-$HOME/.claude/state/stage-route}
  hints=$(mktemp "$RUN_DIR/route-hints.XXXXXX") || die "cannot write a temporary file in $RUN_DIR"
  route_read profile "$hints"
  ROUTE_PROFILE=$ROUTE_VALUE
  # The table's own hints (an unknown or unreadable line) explain a fallback to the
  # default; the run dir should hold them too.
  if [ -s "$hints" ]; then
    cat "$hints" >&2
    cat "$hints" >> "$STDERR" 2>/dev/null
  fi
  rm -f "$hints"
  route_read model /dev/null; ROUTE_MODEL=$ROUTE_VALUE
  route_read effort /dev/null; ROUTE_EFFORT=$ROUTE_VALUE
  route_read until /dev/null; ROUTE_UNTIL=$ROUTE_VALUE
  # /dev/null is a table that is there but holds no line, so every stage reads as its
  # default; a path that does not exist would make stage-route.sh run its first-run
  # migration and write a table there.
  ROUTE_TABLE=/dev/null
  route_read profile /dev/null; default_route=$ROUTE_VALUE
  route_read model /dev/null; default_model=$ROUTE_VALUE
  route_read effort /dev/null; default_effort=$ROUTE_VALUE
  default_route="$default_route/$default_model/$default_effort"
  # The claude path: a fresh --read-only dispatch whose route profile is claude-type
  # (claude, claude-glm, claude-flash; claude-deepseek stays mapped to codex-deepseek)
  # runs the claude launcher headless instead of mapping the profile back to codex. The
  # route stage-route.sh printed is already validated against its verified catalog, so
  # the claude path does not re-check the model and effort here (no second copy of the
  # list). Every other route runs codex: a claude-type profile maps to the codex profile
  # of its provider family, claude-deepseek as codex-deepseek and every other as
  # codex-glm, and the model and effort must be ones that profile takes.
  case "$ROUTE_PROFILE" in
    codex-deepseek|claude-deepseek) route_profile=codex-deepseek; route_profile_models=$CODEX_DEEPSEEK_PROFILE_MODELS ;;
    claude|claude-glm|claude-flash)
      # resolve_stage_route runs only on a fresh run; a Resume restores HARNESS from
      # resume.json and never calls it.
      if $READ_ONLY; then
        HARNESS=claude
      else
        route_profile=codex-glm; route_profile_models=$CODEX_PROFILE_MODELS
      fi ;;
    *) route_profile=codex-glm; route_profile_models=$CODEX_PROFILE_MODELS ;;
  esac
  if ! running_claude; then
    case " $route_profile_models " in
      *" $ROUTE_MODEL "*) ;;
      *) why="模型 $ROUTE_MODEL 不在 ${route_profile} 档案的已验证组合里（${route_profile_models// /, }）" ;;
    esac
    if [ -z "$why" ]; then
      case " $CODEX_PROFILE_EFFORTS " in
        *" $ROUTE_EFFORT "*) ;;
        *) why="思考强度 $ROUTE_EFFORT 不是 ${route_profile} 接受的（${CODEX_PROFILE_EFFORTS// /, }）" ;;
      esac
    fi
    [ -z "$why" ] ||
      die "路由的${label}阶段是 ${ROUTE_PROFILE} / ${ROUTE_MODEL} / ${ROUTE_EFFORT}：${why}，codex worker 跑不了；不启动 codex。复位：/grill-router use ${ROUTE_STAGE}=${default_route}"
  fi
  if running_claude || [ "$ROUTE_MODEL" != "$default_model" ] || [ "$ROUTE_EFFORT" != "$default_effort" ]; then
    # Off the default: the route wins over an explicit --model / --thinking.
    off_default=true
    if $GOT_MODEL; then notes="覆盖 --model $MODEL"; fi
    if $GOT_THINKING; then notes="${notes:+${notes}；}覆盖 --thinking $THINKING"; fi
    MODEL="$ROUTE_MODEL"; THINKING="$ROUTE_EFFORT"
    # The route is written the way stage-route.sh's status line writes it.
    line="阶段路由生效：${label}：${ROUTE_PROFILE} / ${ROUTE_MODEL} / ${ROUTE_EFFORT}"
    case "$ROUTE_UNTIL" in
      ''|*[!0-9]*) ;;
      *) notes="${notes:+${notes}；}到期 $(format_until "$ROUTE_UNTIL")" ;;
    esac
  else
    $GOT_MODEL || MODEL="$ROUTE_MODEL"
    $GOT_THINKING || THINKING="$ROUTE_EFFORT"
    line="阶段路由：${label}：${ROUTE_PROFILE} / ${ROUTE_MODEL} / ${ROUTE_EFFORT}（默认）"
    if $GOT_MODEL; then notes="--model $MODEL 生效"; fi
    if $GOT_THINKING; then notes="${notes:+${notes}；}--thinking $THINKING 生效"; fi
  fi
  # The catalog hint of the worker home: said per dispatch when the model codex is
  # started on is not in it. Information only; the reset command stays the last part.
  # The claude path is not codex and does not ask this catalog.
  if ! running_claude && [ "$(catalog_status "$MODEL")" = no ]; then
    notes="${notes:+${notes}；}不在 worker 目录，L1 未验"
  fi
  if $off_default; then
    notes="${notes:+${notes}；}复位 /grill-router use ${ROUTE_STAGE}=${default_route}"
  fi
  emit_notice "${line}${notes:+；$notes}"
}

write_state() {
  local skills_nl="" add_nl="" s
  for s in ${SKILLS[@]+"${SKILLS[@]}"}; do skills_nl+="$(winpath "$s")"$'\n'; done
  for s in ${ADD_DIRS[@]+"${ADD_DIRS[@]}"}; do add_nl+="$(winpath "$s")"$'\n'; done
  RUN_DIR_W="$(winpath "$RUN_DIR")" CWD_W="$(winpath "$CWD")" MODEL="$MODEL" THINKING="$THINKING" \
  ROUTE_PROFILE="$ROUTE_PROFILE" HARNESS="$HARNESS" \
  SESSION_ID="$SESSION_ID" BASE_HEAD="$BASE_HEAD" SEGMENTS="$SEGMENTS" ATTEMPTS="$ATTEMPT" \
  CODEX_HOME_W="$(winpath "$WORKER_HOME")" \
  READ_ONLY="$READ_ONLY" \
  MCP="$MCP" \
  SKILLS_NL="$skills_nl" ADD_NL="$add_nl" \
  node -e '
    const e = process.env;
    const s = {
      cwd: e.CWD_W, model: e.MODEL,
      skills: (e.SKILLS_NL || "").split("\n").filter(Boolean),
      thinking: e.THINKING || "", profile: e.ROUTE_PROFILE || "",
      harness: e.HARNESS,
      add_dirs: (e.ADD_NL || "").split("\n").filter(Boolean),
      session_id: e.SESSION_ID, base_head: e.BASE_HEAD || "", segments: +e.SEGMENTS,
      attempts: +e.ATTEMPTS,
      codex_home: e.CODEX_HOME_W,
      read_only: e.READ_ONLY === "true",
      mcp: e.MCP || "",
    };
    require("fs").writeFileSync(e.RUN_DIR_W + "/resume.json", JSON.stringify(s, null, 2) + "\n");
  '
}

WORKER_HOME=""
WORKER_HOME_WARNING=""
CODEX_HOME_FOR_CODEX=""
if ! $RESUME; then resolve_worker_home; fi

if $RESUME; then
  STATE_OUT=$(node -e '
    const fs = require("fs");
    let s;
    try { s = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); }
    catch (err) { console.error("bad resume.json: " + err.message); process.exit(1); }
    for (const k of ["cwd", "model", "skills", "thinking", "add_dirs", "session_id", "base_head", "segments", "attempts"]) {
      if (!(k in s)) { console.error("resume.json: missing " + k); process.exit(1); }
    }
    const clean = v => String(v).replace(/[\t\n\r]+/g, " ");
    const str = (v, k) => {
      if (typeof v !== "string") { console.error("resume.json: " + k + " must be a string"); process.exit(1); }
      return clean(v);
    };
    const int = (v, k, min) => {
      if (!Number.isInteger(v) || v < min) { console.error("resume.json: " + k + " must be an integer >= " + min); process.exit(1); }
      return String(v);
    };
    if (!Array.isArray(s.skills) || !Array.isArray(s.add_dirs)) { console.error("resume.json: skills/add_dirs must be arrays"); process.exit(1); }
    let readOnly = false;
    if ("read_only" in s) {
      if (typeof s.read_only !== "boolean") { console.error("resume.json: read_only must be a boolean"); process.exit(1); }
      readOnly = s.read_only;
    }
    let mcp = "";
    if ("mcp" in s) {
      if (typeof s.mcp !== "string") { console.error("resume.json: mcp must be a string"); process.exit(1); }
      mcp = clean(s.mcp);
    }
    // State saved before the Stage route table has no profile: it resumes with none.
    let profile = "";
    if ("profile" in s) {
      if (typeof s.profile !== "string") { console.error("resume.json: profile must be a string"); process.exit(1); }
      profile = clean(s.profile);
    }
    let codexHome = "";
    if ("codex_home" in s) {
      if (typeof s.codex_home !== "string" || !s.codex_home.trim()) {
        console.error("resume.json: codex_home must be a non-empty string");
        process.exit(1);
      }
      codexHome = clean(s.codex_home);
    }
    // State saved before ticket #202 has no harness. It must not default here: the single
    // default is HARNESS=codex in the shell, so leave the line out and let the shell keep
    // its value (one place for the default).
    let harness = "";
    if ("harness" in s) {
      if (s.harness !== "codex" && s.harness !== "claude") {
        console.error("resume.json: harness must be codex or claude");
        process.exit(1);
      }
      harness = s.harness;
    }
    const out = [
      "cwd\t" + str(s.cwd, "cwd"), "model\t" + str(s.model, "model"),
      "thinking\t" + str(s.thinking, "thinking"), "profile\t" + profile,
      "session_id\t" + str(s.session_id, "session_id"),
      "base_head\t" + str(s.base_head, "base_head"), "segments\t" + int(s.segments, "segments", 1),
      "attempts\t" + int(s.attempts, "attempts", 0),
      "read_only\t" + (readOnly ? "true" : "false"),
      "mcp\t" + mcp,
      "codex_home\t" + codexHome,
    ];
    if (harness) out.push("harness\t" + harness);
    for (const sk of s.skills) out.push("skill\t" + str(sk, "skills[]"));
    for (const ad of s.add_dirs) out.push("add\t" + str(ad, "add_dirs[]"));
    console.log(out.join("\n"));
  ' "$(winpath "$STATE_FILE")") || die "--resume: $STATE_FILE is not valid Resume state"
  SKILLS=(); ADD_DIRS=()
  while IFS=$'\t' read -r k v; do
    case "$k" in
      cwd) CWD="$v" ;; model) MODEL="$v" ;; thinking) THINKING="$v" ;; profile) ROUTE_PROFILE="$v" ;;
      harness) HARNESS="$v" ;;
      session_id) SESSION_ID="$v" ;; base_head) BASE_HEAD="$v" ;;
      segments) SEGMENTS="$v" ;; attempts) ATTEMPT="$v" ;;
      read_only) READ_ONLY="$v" ;;
      mcp) MCP="$v" ;;
      codex_home) WORKER_HOME="$v" ;;
      skill) [ -n "$v" ] && SKILLS+=("$v") ;; add) [ -n "$v" ] && ADD_DIRS+=("$v") ;;
    esac
  done <<< "$STATE_OUT"
  if [ -n "$MCP" ]; then MCP_REQUESTS=("$MCP"); else MCP_REQUESTS=(); fi
  normalize_mcp_selection
  [ -d "$CWD" ] || die "--resume: saved worktree does not exist: $CWD"
  [ -n "$SESSION_ID" ] || die "--resume: saved session_id is empty"
  if $READ_ONLY; then
    FINGERPRINT_START="$(winpath "$RUN_DIR/fingerprint-start.json")" node -e '
      const fs = require("fs");
      const object = v => v && typeof v === "object" && !Array.isArray(v);
      let value;
      try { value = JSON.parse(fs.readFileSync(process.env.FINGERPRINT_START, "utf8")); }
      catch { process.exit(1); }
      if (!object(value) || typeof value.head !== "string" || !object(value.tracked) || !object(value.untracked)) process.exit(1);
    ' || die "read-only baseline fingerprint missing or invalid"
  fi
  if [ -n "$WORKER_HOME" ]; then
    # The claude path does not read the codex home; only codex requires it to still exist.
    if ! running_claude; then
      [ -d "$WORKER_HOME" ] || die "--resume: saved codex_home directory does not exist: $WORKER_HOME"
    fi
  else
    resolve_worker_home
  fi
  CODEX_HOME_FOR_CODEX="$(winpath "$WORKER_HOME")"
  emit_worker_home_warning
  # The rollout check is codex-specific: codex writes a rollout under the worker home, while
  # the claude CLI owns its session store elsewhere (it is not under the worker home, and its
  # location follows the CLI's own config, not codex_home). The claude path therefore skips
  # this file check. Passed `--resume <session-id>`, claude fails inside the CLI when the
  # session is gone instead of silently starting a fresh one, and the wrapper keeps the saved
  # id, so a missing claude session cannot turn into a new session.
  if ! running_claude; then
    SESSIONS_DIR="$WORKER_HOME/sessions"
    ROLLOUT_FOUND=$(node -e '
      const fs = require("fs"), path = require("path");
      const root = process.argv[1], id = process.argv[2];
      let found = false;
      const walk = d => {
        if (found) return;
        let entries;
        try { entries = fs.readdirSync(d, {withFileTypes: true}); } catch { return; }
        for (const ent of entries) {
          const p = path.join(d, ent.name);
          if (ent.isDirectory()) walk(p);
          else if (ent.isFile() && ent.name.includes(id)) { found = true; return; }
        }
      };
      walk(root); process.stdout.write(found ? "yes" : "no");
    ' "$(winpath "$SESSIONS_DIR")" "$SESSION_ID")
    [ "$ROLLOUT_FOUND" = yes ] || die "--resume: no codex rollout file for session $SESSION_ID under $SESSIONS_DIR; not starting a fresh session"
  fi
else
  [ "$BRIEF" -ef "$RUN_DIR/brief.md" ] || cp "$BRIEF" "$RUN_DIR/brief.md"
  mkdir -p "$RUN_DIR/sessions"; : > "$EVENTS"; : > "$STDERR"
  SESSION_ID=""
  BASE_HEAD=$(git -C "$CWD" rev-parse HEAD 2>/dev/null || echo "")
  if $READ_ONLY; then workspace_fingerprint "$CWD" "$RUN_DIR/fingerprint-start.json" || die "--read-only: could not fingerprint $CWD"; fi
  SEGMENTS=1; ATTEMPT=0
  CODEX_HOME_FOR_CODEX="$(winpath "$WORKER_HOME")"
  resolve_stage_route
  # Never start codex on an empty -m or effort: an explicit `--model ""` / `--thinking ""`
  # while the stage is on its default route.
  [ -n "$MODEL" ] || die "--model must not be empty"
  [ -n "$THINKING" ] || die "--thinking must not be empty"
  write_state
  emit_worker_home_warning
fi

# The provider the route's profile runs on: every route the wrapper runs through
# codex-glm on the machine's `custom` provider, codex-deepseek (and claude-deepseek,
# which the wrapper runs as codex-deepseek) on the `deepseek` provider (its block lives in the worker home's config.toml; the key comes from
# DEEPSEEK_API_KEY in the environment through env_key). A Resume keeps the profile the
# first segment saved, so it keeps its provider too.
PROVIDER=custom
PROVIDER_TABLE=model_providers.custom
if ! running_claude; then
  case "$ROUTE_PROFILE" in
    codex-deepseek|claude-deepseek)
      PROVIDER=deepseek
      PROVIDER_TABLE=model_providers.deepseek
      [ -n "${DEEPSEEK_API_KEY:-}" ] ||
        die "the route is ${ROUTE_PROFILE} / ${ROUTE_MODEL} / ${ROUTE_EFFORT} and needs DEEPSEEK_API_KEY in the environment (the deepseek provider reads it through env_key); not starting codex"
      ;;
  esac
fi

# Publish liveness only after usage, Resume state and rollout validation have passed.
# The optional second field identifies this process instance; Windows reuses pids.
if [ -r /proc/$$/winpid ]; then
  WORKER_WINPID=$(cat /proc/$$/winpid)
  WORKER_START_TICKS=$(powershell.exe -NoProfile -Command "(Get-Process -Id $WORKER_WINPID).StartTime.ToUniversalTime().Ticks" 2>/dev/null | tr -d '\r')
  if [[ "$WORKER_START_TICKS" =~ ^[0-9]+$ ]]; then echo "$WORKER_WINPID $WORKER_START_TICKS" > "$RUN_DIR/pid"
  else echo "$WORKER_WINPID" > "$RUN_DIR/pid"; fi
else
  WORKER_START_ID=$(posix_start_id $$)
  if [ -n "$WORKER_START_ID" ]; then echo "$$ $WORKER_START_ID" > "$RUN_DIR/pid"
  else echo $$ > "$RUN_DIR/pid"; fi
fi

write_status() {
  HEAD_NOW=$(git -C "$CWD" rev-parse HEAD 2>/dev/null || echo "")
  COMMITS=0
  [ -n "$BASE_HEAD" ] && COMMITS=$(git -C "$CWD" rev-list --count "$BASE_HEAD..HEAD" 2>/dev/null || echo 0)
  DIRTY=false
  [ -n "$(git -C "$CWD" status --porcelain 2>/dev/null)" ] && DIRTY=true
  STATUS="$STATUS" ERROR="$ERROR" ATTEMPTS="${SEG_ATTEMPT:-0}" SEGMENTS="$SEGMENTS" \
  DURATION="$((END - START))" MODEL="$MODEL" THINKING="$THINKING" ROUTE_PROFILE="$ROUTE_PROFILE" HARNESS="$HARNESS" \
  SESSION_ID="$SESSION_ID" BASE_HEAD="$BASE_HEAD" \
  HEAD_NOW="$HEAD_NOW" COMMITS="$COMMITS" DIRTY="$DIRTY" SALVAGED="${SALVAGED:-false}" \
  READ_ONLY="$READ_ONLY" READ_ONLY_VIOLATION="${READ_ONLY_VIOLATION:-false}" CHANGED_PATHS="${CHANGED_PATHS:-[]}" \
  WORKER_SLOT="${WORKER_SLOT:-}" QUEUED_SECONDS="${QUEUED_SECONDS:-0}" \
  RUN_DIR_W="$(winpath "$RUN_DIR")" CWD_W="$(winpath "$CWD")" \
  node -e '
    const e = process.env;
    const s = {
      status: e.STATUS, error: e.ERROR || null, attempts: +e.ATTEMPTS, segments: +e.SEGMENTS,
      duration_s: +e.DURATION, model: e.MODEL, thinking: e.THINKING || "", profile: e.ROUTE_PROFILE || "",
      harness: e.HARNESS,
      session_id: e.SESSION_ID, cwd: e.CWD_W,
      run_dir: e.RUN_DIR_W, base_head: e.BASE_HEAD, head: e.HEAD_NOW,
      new_commits: +e.COMMITS, dirty: e.DIRTY === "true",
      result_file: (e.STATUS === "ok" || e.SALVAGED === "true") ? e.RUN_DIR_W + "/result.md" : null,
      slot: e.WORKER_SLOT ? +e.WORKER_SLOT : null,
      queued_seconds: +e.QUEUED_SECONDS || 0,
    };
    if (e.READ_ONLY === "true") {
      s.read_only = true;
      s.read_only_violation = e.READ_ONLY_VIOLATION === "true";
      s.changed_paths = JSON.parse(e.CHANGED_PATHS || "[]");
    }
    const out = JSON.stringify(s, null, 2);
    require("fs").writeFileSync(e.RUN_DIR_W + "/status.json", out + "\n");
    console.log(out);
  '
}

WORKER_SLOT=""
QUEUED_SECONDS=0
release_worker_slot() {
  if [ -n "$WORKER_SLOT" ]; then
    "$HERE/lock.sh" slot-release glm-workers "$WORKER_SLOT" --owner-pid "$$" >/dev/null 2>&1 || true
    WORKER_SLOT=""
  fi
}

worker_exit() {
  local rc="$1"
  trap - EXIT HUP INT TERM
  release_worker_slot
  exit "$rc"
}
trap 'worker_exit $?' EXIT
trap 'worker_exit 129' HUP
trap 'worker_exit 130' INT
trap 'worker_exit 143' TERM

acquire_worker_slot() {
  rm -f "$RUN_DIR/queued"
  if $NO_SLOT || [ "${ISS_WORKER_SLOTS:-1}" = 0 ]; then return 0; fi
  local max="" output rc queued_at
  max=$(iss_max_workers) || exit $?
  queued_at=$(date +%s)
  printf '%s\n' "$queued_at" > "$RUN_DIR/queued"
  echo "=== waiting for worker slot $(date -Iseconds) ===" >> "$STDERR"
  while :; do
    output=$("$HERE/lock.sh" slot-acquire glm-workers --max "$max" --wait 0 --owner-pid "$$" 2>>"$STDERR")
    rc=$?
    if [ "$rc" -eq 0 ] && [[ "$output" =~ ^[1-9][0-9]*$ ]]; then
      WORKER_SLOT="$output"
      break
    fi
    if [ "$rc" -ne 2 ]; then
      QUEUED_SECONDS=$(( $(date +%s) - queued_at ))
      WORKER_SLOT=""
      rm -f "$RUN_DIR/queued"
      echo "worker 槽位不可用（退出码 ${rc}），本次不占槽位继续运行" >> "$STDERR"
      return 0
    fi
    sleep "${ISS_WORKER_SLOT_POLL:-1}"
  done
  QUEUED_SECONDS=$(( $(date +%s) - queued_at ))
  rm -f "$RUN_DIR/queued"
  echo "拿到 worker 槽位 $WORKER_SLOT" >> "$STDERR"
}

acquire_worker_slot

BASE_URL="${CODEX_WORKER_BASE_URL:-}"
PROXY_HOST=""; PROXY_PORT=""
# The TCP preflight guards the codex provider endpoint; the claude path has no codex
# provider, so it never probes.
if running_claude; then
  PREFLIGHT_RESULT="skip"
elif [ -n "${CODEX_WORKER_PREFLIGHT:-}" ]; then
  if [ "$CODEX_WORKER_PREFLIGHT" = off ]; then
    PREFLIGHT_RESULT="skip"
  else
    PREFLIGHT_RESULT=$(node -e '
      const value = process.argv[1];
      const match = value.match(/^\[?([^\]]+?)\]?:(\d+)$/);
      if (!match || !match[1] || !/^\d+$/.test(match[2]) || +match[2] < 1 || +match[2] > 65535) process.exit(1);
      console.log(["target", match[1].replace(/^\[|\]$/g, ""), match[2]].join("\t"));
    ' "$CODEX_WORKER_PREFLIGHT") || die "CODEX_WORKER_PREFLIGHT must be off or <host>:<port>"
  fi
elif [ "${CODEX_WORKER_SKIP_PREFLIGHT:-0}" = 1 ]; then
  PREFLIGHT_RESULT="skip"
elif [ -n "$BASE_URL" ]; then
  PREFLIGHT_RESULT=$(node -e '
    let url;
    try { url = new URL(process.argv[1]); } catch { process.exit(2); }
    const port = url.port || (url.protocol === "https:" ? 443 : 80);
    const host = url.hostname.replace(/^\[|\]$/g, "");
    const loopback = host === "localhost" || host === "::1" || host.startsWith("127.");
    console.log([loopback ? "target" : "skip", host, String(port)].join("\t"));
  ' "$BASE_URL") || die "CODEX_WORKER_BASE_URL is not a valid URL"
else
  PREFLIGHT_RESULT=$(CODEX_CONFIG="$(winpath "$WORKER_HOME/config.toml")" PROVIDER_NAME="$PROVIDER" node -e '
    const fs = require("fs");
    let text;
    try { text = fs.readFileSync(process.env.CODEX_CONFIG, "utf8"); }
    catch { console.log("skip\tno-base-url"); process.exit(0); }
    const lines = text.split(/\r?\n/);
    const section = "[model_providers." + process.env.PROVIDER_NAME + "]";
    let inSection = false, value = null;
    for (const line of lines) {
      if (/^\s*\[/.test(line)) {
        if (inSection) break;
        inSection = line.trim() === section;
      } else if (inSection) {
        const match = line.match(/^\s*base_url\s*=\s*(["'\''"])(.*?)\1\s*(?:#.*)?$/);
        if (match) value = match[2];
      }
    }
    if (value === null) { console.log("skip\tno-base-url"); process.exit(0); }
    let url;
    try { url = new URL(value); } catch { console.error(process.env.PROVIDER_NAME + ".base_url in config.toml is not a valid URL"); process.exit(1); }
    const port = url.port || (url.protocol === "https:" ? 443 : 80);
    const host = url.hostname.replace(/^\[|\]$/g, "");
    const loopback = host === "localhost" || host === "::1" || host.startsWith("127.");
    console.log([loopback ? "target" : "skip", host, String(port)].join("\t"));
  ') || die "could not read the codex custom provider base_url"
fi
IFS=$'\t' read -r PREFLIGHT_ACTION PREFLIGHT_HOST PREFLIGHT_PORT <<< "$PREFLIGHT_RESULT"
case "$PREFLIGHT_ACTION" in
  target)
    PROXY_HOST="$PREFLIGHT_HOST"; PROXY_PORT="$PREFLIGHT_PORT"
    ;;
  skip)
    if [ "$PREFLIGHT_HOST" = "no-base-url" ]; then echo "preflight skipped: no base_url found" >> "$STDERR"
    elif [ -n "$PREFLIGHT_HOST" ]; then echo "preflight skipped: remote endpoint $PREFLIGHT_HOST" >> "$STDERR"; fi
    ;;
  *) die "invalid preflight result" ;;
esac
if [ -n "$PROXY_HOST" ]; then
  PROXY_HOST="$PROXY_HOST" PROXY_PORT="$PROXY_PORT" node -e '
    const net = require("net"), s = net.connect({host: process.env.PROXY_HOST, port: +process.env.PROXY_PORT});
    const done = ok => { s.destroy(); process.exit(ok ? 0 : 1); };
    s.once("connect", () => done(true)); s.once("error", () => done(false));
    setTimeout(() => done(false), 3000).unref();
  ' || {
    STATUS=transient; ERROR="local proxy at $PROXY_HOST:$PROXY_PORT is not listening"; EXIT_CODE=4; SALVAGED=false
    END=$(date +%s); START=$END; write_status; exit "$EXIT_CODE"
  }
fi

if $RESUME; then SEGMENTS=$((SEGMENTS + 1)); write_state; fi

if running_claude; then
  build_claude_args
else
  # The claude path never needs codex, so this check sits in the codex branch only.
  command -v "$CODEX_BIN" >/dev/null ||
    die "codex not found on PATH (CODEX_WORKER_CODEX=${CODEX_WORKER_CODEX:-unset})"
  ARGS=(--json --dangerously-bypass-approvals-and-sandbox --skip-git-repo-check
        -m "$MODEL" -c "model_provider=$PROVIDER"
        -c 'project_doc_fallback_filenames=["CLAUDE.md"]' --disable hooks
        -c "$PROVIDER_TABLE.stream_idle_timeout_ms=120000"
        -c "$PROVIDER_TABLE.stream_max_retries=2"
        -o "$(winpath "$RUN_DIR/result.md")" -C "$(winpath "$CWD")")
  [ -n "$THINKING" ] && ARGS+=(-c "model_reasoning_effort=$THINKING")
  for d in ${ADD_DIRS[@]+"${ADD_DIRS[@]}"}; do ARGS+=(--add-dir "$(winpath "$d")"); done
  if [ -n "$BASE_URL" ]; then ARGS+=(-c "$PROVIDER_TABLE.base_url=\"$BASE_URL\""); fi
  # The deepseek route's endpoint follows DEEPSEEK_BASE_URL (the provider block in
  # config.toml carries the same value); the CODEX_WORKER_BASE_URL test hook keeps priority.
  if [ "$PROVIDER" = deepseek ] && [ -z "$BASE_URL" ] && [ -n "${DEEPSEEK_BASE_URL:-}" ]; then
    ARGS+=(-c "$PROVIDER_TABLE.base_url=\"$DEEPSEEK_BASE_URL\"")
  fi
  append_mcp_overrides
fi

START=$(date +%s); SEG_START=$START; SEG_ATTEMPT=0
STATUS="error"; ERROR=""; EXIT_CODE=6; SALVAGED=false
READ_ONLY_VIOLATION=false; CHANGED_PATHS="[]"
while :; do
  ATTEMPT=$((ATTEMPT + 1)); SEG_ATTEMPT=$((SEG_ATTEMPT + 1))
  ATTEMPT_EVENTS="$RUN_DIR/attempt-$ATTEMPT.jsonl"; PROMPT_FILE="$RUN_DIR/prompt-$ATTEMPT.md"
  if [ "$SEG_ATTEMPT" -eq 1 ]; then
    USE_THREAD=$RESUME
    if $RESUME; then
      : > "$PROMPT_FILE"
      if $READ_ONLY; then printf '%s\n\n' "$READ_ONLY_PROMPT" >> "$PROMPT_FILE"; fi
      if $READ_ONLY; then printf '%s\n' "$READ_ONLY_RESUME_PROMPT" >> "$PROMPT_FILE"
      else printf '%s\n' "$RESUME_PROMPT" >> "$PROMPT_FILE"; fi
    else
      : > "$PROMPT_FILE"
      if $READ_ONLY; then printf '%s\n\n' "$READ_ONLY_PROMPT" >> "$PROMPT_FILE"; fi
      if running_claude; then printf '%s\n\n' "$EFFICIENCY_PROMPT_CLAUDE" >> "$PROMPT_FILE"
      else printf '%s\n\n' "$EFFICIENCY_PROMPT_CODEX" >> "$PROMPT_FILE"; fi
      for s in ${SKILLS[@]+"${SKILLS[@]}"}; do printf 'Before starting, read %s/SKILL.md and follow it.\n\n' "$(winpath "$s")" >> "$PROMPT_FILE"; done
      printf '运行目录：%s\n' "$RUN_DIR" >> "$PROMPT_FILE"
      cat "$RUN_DIR/brief.md" >> "$PROMPT_FILE"
      printf '\nDo the task described above. Finish with the report it asks for.\n' >> "$PROMPT_FILE"
    fi
  else
    if [ -n "$SESSION_ID" ]; then USE_THREAD=true; else USE_THREAD=false; fi
    : > "$PROMPT_FILE"
    if $READ_ONLY; then printf '%s\n\n' "$READ_ONLY_PROMPT" >> "$PROMPT_FILE"; fi
    printf '%s\n' "$RETRY_PROMPT" >> "$PROMPT_FILE"
  fi
  echo "=== attempt $ATTEMPT (segment $SEGMENTS) $(date -Iseconds) ===" >> "$STDERR"
  if running_claude; then run_attempt_claude; else run_codex; fi
  cat "$ATTEMPT_EVENTS" >> "$EVENTS"; write_state
  if [ "$WATCHDOG" = time-limit ]; then STATUS=timeout; ERROR="Time limit reached: ${HARNESS} did not finish within ${TIME_LIMIT}s"; EXIT_CODE=5; break; fi
  if [ "$WATCHDOG" = idle ]; then
    if [ "$(salvage_reply)" = yes ]; then
      SALVAGED=true
      ERROR="Idle timeout: no ${HARNESS} progress for ${IDLE_TIMEOUT}s; ${HARNESS} already gave a final reply (saved to result.md) but never completed the turn"
    else ERROR="Idle timeout: no ${HARNESS} progress for ${IDLE_TIMEOUT}s"; fi
    STATUS=stalled; EXIT_CODE=7; break
  fi
  if [ "$WATCHDOG" = proxy ]; then
    if [ -n "$PROXY_HOST" ]; then ERROR="endpoint unreachable ($PROXY_HOST:$PROXY_PORT): codex keeps waiting for network"
    else ERROR="endpoint unreachable: codex keeps waiting for network"; fi
    STATUS=transient; EXIT_CODE=4
    if [ "$SEG_ATTEMPT" -le "$RETRIES" ]; then sleep "$((RETRY_WAIT * SEG_ATTEMPT))"; continue; fi
    break
  fi
  # \x1f, unlike tab, is not IFS whitespace: an empty MSG keeps NEW_THREAD in place.
  IFS=$'\037' read -r CLS MSG NEW_THREAD < <(classify "$ATTEMPT_EVENTS" "$CODEX_EXIT" "$HARNESS" "${CLAUDE_ATTEMPT_STDERR:-}")
  [ -n "${NEW_THREAD:-}" ] && SESSION_ID="$NEW_THREAD"; write_state
  case "$CLS" in
    ok)
      if running_claude; then
        claude_result "$RUN_DIR/attempt-$ATTEMPT.claude.jsonl" "$RUN_DIR/result.md" || true
      fi
      STATUS=ok; ERROR=""; EXIT_CODE=0; break ;;
    auth) STATUS=auth; ERROR="$MSG"; EXIT_CODE=2; break ;;
    transient429)
      STATUS=transient; ERROR="429: rate limit or quota exhausted — codex drops the response body, so they cannot be told apart ($MSG)"; EXIT_CODE=4
      [ "$SEG_ATTEMPT" -gt "$RETRIES" ] && break; sleep "$((RETRY_WAIT * SEG_ATTEMPT))" ;;
    transient)
      STATUS=transient; ERROR="$MSG"; EXIT_CODE=4
      [ "$SEG_ATTEMPT" -gt "$RETRIES" ] && break; sleep "$((RETRY_WAIT * SEG_ATTEMPT))" ;;
    *) STATUS=error; ERROR="$MSG"; EXIT_CODE=6; break ;;
  esac
done
END=$(date +%s)
if $READ_ONLY; then
  evaluate_read_only
  if [ "$READ_ONLY_VIOLATION" = true ] && [ "$STATUS" = ok ]; then STATUS=violation; EXIT_CODE=8; fi
fi
write_status
exit "$EXIT_CODE"

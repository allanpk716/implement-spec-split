#!/usr/bin/env bash
# The single source of how a claude launcher's failure text is classified (规格 #198,
# tickets #202/#203). opus-review.sh and codex-worker.sh both source this file.
#
# The two callers had their own check order before this file existed, and merging the
# copies must not change either caller's verdicts. So the order is not shared: each
# caller picks the function below whose order it always used, and the pattern groups are
# named so a reader can see which one belongs to which caller. Only the quota and auth
# groups were identical; the network group differed (opus-review's was the narrower
# one). A message naming several conditions therefore lands where that caller has always
# put it.
#
# Both functions read the text on stdin and print transient, quota, auth or error.
# Callers keep their own exit-code table: opus-review maps quota to 3, codex-worker maps
# quota to its transient code 4, like codex's 429 (codex-worker.sh classify).

# Shared groups.
CLAUDE_EXIT_QUOTA_RE='(^|[^[:alnum:]])(429|402)([^[:alnum:]]|$)|usage limit|quota|rate limit|too many requests'
CLAUDE_EXIT_AUTH_RE='(^|[^[:alnum:]])(401|403)([^[:alnum:]]|$)|authenticat|unauthori[sz]ed|invalid api key|api key|login required|not logged in'
# opus-review's network group: overloads and connection failures only, not plain timeouts.
CLAUDE_EXIT_TRANSIENT_REVIEW_RE='(^|[^[:alnum:]])(529|503)([^[:alnum:]]|$)|overloaded|connection (error|refused|reset)|network error|ENOTFOUND|ECONNREFUSED|ETIMEDOUT'
# codex-worker's network group: the same plus its timeouts, generic network words and 5xx.
CLAUDE_EXIT_TRANSIENT_WORKER_RE='(^|[^[:alnum:]])(529|503)([^[:alnum:]]|$)|overloaded|connection (error|refused|reset)|network error|ENOTFOUND|ECONNREFUSED|ETIMEDOUT|stream disconnected|idle timeout|timed out|timeout|network|connection|ECONN|(^|[^0-9])5[0-9][0-9]([^0-9]|$)'

# opus-review.sh's order: transient, then quota, then auth.
claude_exit_class_review() {
  local text
  text=$(cat)
  if printf '%s' "$text" | grep -Eqi "$CLAUDE_EXIT_TRANSIENT_REVIEW_RE"; then
    printf 'transient'
  elif printf '%s' "$text" | grep -Eqi "$CLAUDE_EXIT_QUOTA_RE"; then
    printf 'quota'
  elif printf '%s' "$text" | grep -Eqi "$CLAUDE_EXIT_AUTH_RE"; then
    printf 'auth'
  else
    printf 'error'
  fi
}

# codex-worker.sh's order on its claude path: auth, then quota, then transient. The
# caller maps the quota result to transient (4), matching codex's 429.
claude_exit_class_worker() {
  local text
  text=$(cat)
  if printf '%s' "$text" | grep -Eqi "$CLAUDE_EXIT_AUTH_RE"; then
    printf 'auth'
  elif printf '%s' "$text" | grep -Eqi "$CLAUDE_EXIT_QUOTA_RE"; then
    printf 'quota'
  elif printf '%s' "$text" | grep -Eqi "$CLAUDE_EXIT_TRANSIENT_WORKER_RE"; then
    printf 'transient'
  else
    printf 'error'
  fi
}

# The official claude profile must not inherit the caller's GLM endpoint, token or model
# mappings: a GLM-driven session would otherwise make a claude-named research run talk to
# GLM. opus-review.sh and codex-worker.sh's claude path share this one list, so a new
# variable to clear is added in one place. GLM launchers set their own mappings, so only
# the official `claude` launcher needs this.
claude_clean_anthropic_env() {
  unset ANTHROPIC_BASE_URL ANTHROPIC_AUTH_TOKEN ANTHROPIC_API_KEY ANTHROPIC_MODEL \
    CLAUDE_CODE_SUBAGENT_MODEL CLAUDE_CODE_SUBAGENT_MODEL_FORCE FLASH_ORCHESTRATOR
  local name rest
  while IFS='=' read -r name rest; do
    if [[ "$name" =~ ^ANTHROPIC_DEFAULT_[A-Za-z0-9_]+_MODEL$ ]]; then unset "$name"; fi
  done < <(env)
}

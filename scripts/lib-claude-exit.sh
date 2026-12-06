#!/usr/bin/env bash
# Single source (MAINTAINING.md 第 95 条) of how a claude launcher's failure text is
# classified. opus-review.sh and codex-worker.sh both source this file; the older copies
# (opus-review's classify_claude_exit greps and codex-worker's inline claudeClass) are gone.
#
# Reads the text on stdin and prints one of transient, quota, auth, error. The checks run
# transient, then quota, then auth, so a message that names several conditions lands in one
# place on both paths (审查 round 1, Standards 第 4 条). The patterns are the union of the two
# former sets, so neither path lost a match. Callers keep their own exit-code table:
# opus-review maps quota to 3, codex-worker maps quota to its transient code 4 like codex's
# 429 (codex-worker.sh classify).
claude_exit_class() {
  local text
  text=$(cat)
  if printf '%s' "$text" | grep -Eqi \
      '(^|[^[:alnum:]])(529|503)([^[:alnum:]]|$)|overloaded|connection (error|refused|reset)|network error|ENOTFOUND|ECONNREFUSED|ETIMEDOUT|stream disconnected|idle timeout|timed out|timeout|network|connection|ECONN|(^|[^0-9])5[0-9][0-9]([^0-9]|$)'; then
    printf 'transient'
  elif printf '%s' "$text" | grep -Eqi \
      '(^|[^[:alnum:]])(429|402)([^[:alnum:]]|$)|usage limit|quota|rate limit|too many requests'; then
    printf 'quota'
  elif printf '%s' "$text" | grep -Eqi \
      '(^|[^[:alnum:]])(401|403)([^[:alnum:]]|$)|authenticat|unauthori[sz]ed|invalid api key|api key|login required|not logged in'; then
    printf 'auth'
  else
    printf 'error'
  fi
}

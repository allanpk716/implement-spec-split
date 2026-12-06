#!/usr/bin/env bash
# Claude Code through one Launcher profile (规格 #104 票 #109, ADR 0005).
#
# install.sh renders this template into <bin>/claude-<profile>, replacing
# @ISS_PROFILE@ and @ISS_DATA_DIR@, and installs the profile's data next to it:
# <data>/<profile>.env, and for a profile that injects, <data>/<profile>/
# settings.json and system-prompt.md. This file is the template; the installed
# copy is the launcher.
#
# What it does, the way the private zsh launchers it replaces did:
#   - the profile's endpoint, key, model tiers, subagent model and marks are
#     exported first, so a management subcommand sees the same account;
#   - a management subcommand (agents, auth, mcp, plugin, update, ...) then goes
#     to the real claude unchanged, with no settings or prompt injected;
#   - any other invocation is a session: claude runs with --settings and
#     --append-system-prompt-file ahead of the user's arguments. A profile with
#     inject=0 (claude-deepseek) runs claude with the arguments alone;
#   - claude-flash adds --dangerously-skip-permissions unless the caller already
#     passed it -- exactly once;
#   - the real claude is resolved from PATH; when the search finds the launcher
#     itself under the name `claude`, its own directory is skipped and the
#     search repeats, so an installed-as-claude launcher cannot call itself. A
#     claude beside the launcher is the real one and is used.
#
# The key: the profile's environment variable first (ZHIPU_API_KEY for
# claude-glm and claude-flash, DEEPSEEK_API_KEY for claude-deepseek), then the
# conventional file ${XDG_CONFIG_HOME:-$HOME/.config}/implement-spec-split/keys/
# <provider> (a file, because a launchd or scheduled process reads no shell
# variables). With neither it exits 1 and prints both ways to set it. The key is
# never printed; only the child process gets it, through the environment.
#
# bash, not the author's zsh, is the point: the same file runs on macOS, Linux
# and Git Bash on Windows (ADR 0005).

# installed by implement-spec-split: claude launcher template
set -u

profile='@ISS_PROFILE@'
data_dir='@ISS_DATA_DIR@'
env_file=$data_dir/$profile.env

# The data belongs to the install: a missing file means install.sh has not run
# (or the checkout moved), not that the caller misconfigured the profile.
if [ ! -r "$env_file" ]; then
  echo "claude-$profile: 缺少启动器数据 ${env_file}；运行仓库里的 ./install.sh 重新安装" >&2
  exit 2
fi
# shellcheck source=/dev/null
. "$env_file"

has_arg() { # value [argument...]
  local want=$1 arg
  shift
  for arg in "$@"; do
    [ "$arg" = "$want" ] && return 0
  done
  return 1
}

# find_claude: the real claude on PATH. The launcher's own directory is left out
# only when the first `claude` found is the launcher itself (someone installed
# the launcher under the name claude), in which case the search repeats without
# that directory. Physical paths are compared (the launcher found through a
# symlinked directory still knows its own directory), empty PATH entries are
# skipped, and a directory that does not exist cannot hold the command anyway.
find_claude() {
  local self dir phys clean found selfref=0
  local -a dirs
  self=$(cd "$(dirname "$0")" 2>/dev/null && pwd -P) || self=
  found=$(command -v claude 2>/dev/null) || found=
  [ -n "$found" ] || return 1
  phys=$(cd "$(dirname "$found")" 2>/dev/null && pwd -P) || phys=
  if [ -n "$self" ] && [ "$phys" = "$self" ] && [ "$(basename "$found")" = claude ]; then
    # Same directory and name fit the self-reference; the file itself decides
    # (a copy of the launcher counts, a real claude beside it does not).
    if [ "$found" -ef "$0" ] || cmp -s "$found" "$0" 2>/dev/null; then selfref=1; fi
  fi
  if [ "$selfref" -eq 0 ]; then
    printf '%s\n' "$found"
    return 0
  fi
  # The found claude is this launcher itself: leave its directory out and look
  # for another one.
  IFS=: read -r -a dirs <<< "${PATH:-}"
  [ ${#dirs[@]} -gt 0 ] || return 1
  clean=
  for dir in "${dirs[@]}"; do
    [ -n "$dir" ] || continue
    phys=$(cd "$dir" 2>/dev/null && pwd -P) || continue
    if [ -n "$self" ] && [ "$phys" = "$self" ]; then continue; fi
    if [ -z "$clean" ]; then clean=$dir; else clean=$clean:$dir; fi
  done
  [ -n "$clean" ] || return 1
  found=$(PATH=$clean; command -v claude 2>/dev/null) || found=
  [ -n "$found" ] || return 1
  printf '%s\n' "$found"
}

key_file_path() {
  printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/implement-spec-split/keys/$key_file"
}

# read_key: sets KEY_VALUE from the environment variable, then the conventional
# file. Missing from both: one message naming the two ways to set it, exit 1.
read_key() {
  local path key=
  path=$(key_file_path)
  key=${!key_env:-}
  if [ -z "$key" ] && [ -r "$path" ]; then
    key=$(tr -d '\r' < "$path")
  fi
  if [ -z "$key" ]; then
    cat >&2 <<EOF
$profile_name: 未设置 ${key_env}，也没有密钥文件 ${path}

设置方法（任选其一）：
  1. 环境变量：export ${key_env}=<key>（写进 shell 的启动文件；launchd 或计划任务拉起的进程要在任务定义里设置）
  2. 密钥文件：把 key 写进 ${path}（目录 700、文件 600，放在仓库外）
EOF
    exit 1
  fi
  KEY_VALUE=$key
}

# apply_profile: the profile's environment, exactly as the session would see it.
apply_profile() {
  export ANTHROPIC_BASE_URL=$endpoint
  export ANTHROPIC_AUTH_TOKEN=$1
  unset ANTHROPIC_API_KEY
  export ANTHROPIC_DEFAULT_OPUS_MODEL=$model_opus
  export ANTHROPIC_DEFAULT_SONNET_MODEL=$model_sonnet
  export ANTHROPIC_DEFAULT_HAIKU_MODEL=$model_haiku
  if [ -n "$subagent_model" ]; then
    export CLAUDE_CODE_SUBAGENT_MODEL=$subagent_model
    if [ -n "$subagent_model_force" ]; then
      export CLAUDE_CODE_SUBAGENT_MODEL_FORCE=$subagent_model_force
    fi
  else
    unset CLAUDE_CODE_SUBAGENT_MODEL CLAUDE_CODE_SUBAGENT_MODEL_FORCE
  fi
  if [ -n "$context_tokens" ]; then export CLAUDE_CODE_MAX_CONTEXT_TOKENS=$context_tokens; fi
  if [ -n "$api_timeout_ms" ]; then export API_TIMEOUT_MS=$api_timeout_ms; fi
  if [ "$disable_claudeai_connectors" = 1 ]; then export ENABLE_CLAUDEAI_MCP_SERVERS=false; fi
  if [ "$delegate_guard_disable" = 1 ]; then export DELEGATE_GUARD_DISABLE=1; fi
  if [ "$flash_orchestrator" = 1 ]; then export FLASH_ORCHESTRATOR=1; fi
}

main() {
  local claude extra_flag=
  claude=$(find_claude) || { echo "$profile_name: 在 PATH 上找不到 claude（启动器自己所在的目录已跳过）" >&2; exit 1; }
  read_key
  apply_profile "$KEY_VALUE"
  # Management subcommands pass through unchanged, with the profile's account
  # but without the session's settings and system prompt (the author's shape).
  case "${1:-}" in
    agents|attach|auth|auto-mode|doctor|gateway|import|install|logs|mcp|plugin|plugins|purge|project|respawn|rm|setup-token|stop|kill|ultrareview|review|update|upgrade)
      exec "$claude" "$@" ;;
  esac
  if [ "$bypass" = 1 ] && ! has_arg --dangerously-skip-permissions "$@"; then
    extra_flag=--dangerously-skip-permissions
  fi
  if [ "$inject" = 1 ]; then
    if [ -n "$extra_flag" ]; then
      exec "$claude" --settings "$data_dir/$profile/settings.json" \
        --append-system-prompt-file "$data_dir/$profile/system-prompt.md" \
        "$@" "$extra_flag"
    fi
    exec "$claude" --settings "$data_dir/$profile/settings.json" \
      --append-system-prompt-file "$data_dir/$profile/system-prompt.md" "$@"
  fi
  if [ -n "$extra_flag" ]; then exec "$claude" "$@" "$extra_flag"; fi
  exec "$claude" "$@"
}

main "$@"

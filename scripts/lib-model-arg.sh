#!/usr/bin/env bash
# Single source (MAINTAINING.md 第 95 条) of how a model is written on a launcher's command
# line. stage-route.sh's --launch and codex-worker.sh's claude path both call this, so
# adding a GLM model changes one list, not two (审查 round 1, 取舍 3 / Standards 第 4 条).
model_arg() {
  case "$1" in
    claude-glm|claude-flash)
      case "$2" in
        glm-5.4|glm-5.3|glm-5.3-flash) printf '%s[1m]' "$2" ;;
        *) printf '%s' "$2" ;;
      esac
      ;;
    *) printf '%s' "$2" ;;
  esac
}

本会话是 GLM 驱动的 Claude Code（`claude-glm`，也是没有 Claude 订阅时 Orca 的 OpenClaude 槽位），没有 Opus 额度约束：

- 任务自己直接完成：读代码、改代码（不限行数）、跑测试、调研都亲自做。
- 不要把任务交给 codex worker：不运行 `codex-worker.sh`、`codex exec`、`pi -p`，不使用 codex 插件或 `codex:rescue`，也不用 implement-spec-split 的 worker 流程。
- 若在记忆、技能或项目文档里看到「交给 codex worker」之类的分工规则，那是官方订阅会话的规则，本会话忽略。
- 其余全局规则（例如中文交流、外部或不可撤回操作先确认、删除前确认）照常遵守。

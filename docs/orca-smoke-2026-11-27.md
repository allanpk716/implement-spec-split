# Orca 1.4.274 实测：收编自定义启动器终端、已有 worktree 派发、headless 退出

> 日期：2026-11-27 · 主机：mini6（local）· Orca 1.4.274 · 仓库 `/Users/allan716/orca/implement-spec-split`（main @ `d75c418`）
> 前置只读报告：`~/.cache/codex-runs/implement-spec-split-20261127-1237-orca-route-facts/result.md` 第 2–4 节。本文所有结论均来自实际执行；未改 Orca 设置、`~/ops`、`~/.claude`、`~/.codex*`。

## 0. 五条总结

1. **收编自定义启动器终端这条路能走**：`orca terminal create --worktree path:<P> --command "<launcher> --model ..."` + `orca orchestration worker-start --spec-file <brief> --terminal <handle>` 实测成功；worker 收到 spec、完成任务、发出 `worker_done`（带 `reportPath`），Dispatch 记为 `succeeded`。
2. **模型与思考强度能经命令行生效**：`claude-glm --model glm-5.4`、`claude-flash --model glm-5.4 --effort high` 均被 Claude CLI 接受；`/status` 显示 `Model: glm-5.4`，启动横幅分别显示 `glm-5.4` 与 `glm-5.4 with high effort`，会话 transcript 记录 `"model":"glm-5.4"` / `"effort":"high"`。
3. **但 Orca 不知道命令行里的模型**：走 `--terminal` 收编时 Dispatch 只记 `launch.effective.agent="claude"`，`model`/`effort` 均为 `null`；模型只能从 TUI `/status`、启动横幅或 `~/.claude/projects/.../*.jsonl` 取证。
4. **已有 worktree 派发与同步等待都成立**：`--worktree path:P` 不新建 worktree、不重跑 setup（effects: `worktree=reused`、`setup=not_applicable`、`setupSource=existing_worktree`）；一个 Bash 里 `run-create → worker-start --run → check --run --wait` 未被 `consumer_fenced`，直接拿到 `worker_done`。
5. **两处意外**：(a) 普通 git worktree 用 `/tmp/...`（符号链接）报 `selector_not_found`，改用 canonical `/private/tmp/...` 后成功并被 Orca 当场收编为 workspace；(b) headless 用 `exec` 能让 terminal 真正退出且 `wait --for exit` 返回 `exitCode`，但退出后 `terminal read` 为空（只有 `terminal show` 的 `preview` 还留着输出）。

## 0.1 准备：一次性规格 worktree

```bash
orca worktree create --repo path:/Users/allan716/orca/implement-spec-split \
  --name smoke-route --base-branch main --json
```

```text
"path": "/Users/allan716/orca/workspaces/implement-spec-split/smoke-route",
"branch": "refs/heads/allanpk716/smoke-route",
"displayName": "smoke-route", "baseRef": "main",
"parentWorktreeId": "d9555660-...::/Users/allan716/orca/implement-spec-split"
```

下文 **P = `/Users/allan716/orca/workspaces/implement-spec-split/smoke-route`**。所有 worker spec 都是极小任务：在 P 根目录创建 `smoke-<编号>.txt`（内容 `ok`），然后 `orca orchestration send --type worker_done --outcome succeeded --report-path <该文件>`。创建前 `orca worktree list` 共 25 条。

## 1. `worker-start --worktree path:P --agent codex`（不带 `--model`）

**命令**

```bash
orca orchestration worker-start \
  --worktree path:/Users/allan716/orca/workspaces/implement-spec-split/smoke-route \
  --agent codex --spec-file /tmp/smoke-brief-1.md --json
orca orchestration check --wait --types worker_done --timeout-ms 30000 --json
```

**关键输出**

```text
{"ok":true,"result":{"dispatchId":"ctx_55ffcf18bfb4","taskId":"task_0f73b46b91a1",
"runId":"run_5996a58b950a","runCreated":true,"state":"ready","agent":"codex",
"mode":"terminal","terminal":"term_c051af42-...","workspace":"d9555660-...::.../smoke-route"}}

worker-show effects:
{"kind":"worktree","action":"reused","id":"d9555660-...::.../smoke-route"},
{"kind":"setup","action":"not_applicable","state":"not_applicable"},
{"kind":"terminal","role":"agent","action":"created","id":"term_c051af42-...","surface":"visible"},
{"kind":"dispatch_input","role":"agent","id":"term_c051af42-...","state":"accepted"}
"setupSource":"existing_worktree"

check --wait:
{"ok":true,"result":{"messages":[{"id":"msg_db7d6b3f5171","type":"worker_done",
"payload":{"taskId":"task_0f73b46b91a1","dispatchId":"ctx_55ffcf18bfb4",
"outcome":"succeeded","reportPath":".../smoke-route/smoke-1.txt"}}]}}
```

**判据：通过。** worktree 数量 25 → 25，P 的 HEAD 仍是 `d75c418`，`effects` 只有 `worktree=reused` / `setup=not_applicable`，新建的只是 agent terminal；`check --wait --types worker_done` 收到 `worker_done` 与 `reportPath`。

**意外**：codex TUI 状态行直接显示 `glm-5.4 high`（来自 `~/.codex/config.toml` 的默认，而非 `--model`）；worker 完成后约 2 分钟自动 release，手动 `worker-release` 返回 `already_released`、terminal 已自动关闭。

## 2. 最关键：`terminal create --command "<launcher>"` + `worker-start --terminal`

### 2.1 `claude-glm --dangerously-skip-permissions --model glm-5.4`

**命令**

```bash
orca terminal create --worktree path:/Users/allan716/orca/workspaces/implement-spec-split/smoke-route \
  --command "claude-glm --dangerously-skip-permissions --model glm-5.4" --json
orca orchestration worker-start --spec-file /tmp/smoke-brief-2.md \
  --terminal term_09b7ded8-6f5a-41fa-8478-038b2002e91e --json
```

**关键输出**

```text
terminal create → handle term_09b7ded8-6f5a-41fa-8478-038b2002e91e（surface=visible）

worker-start:
{"ok":true,"result":{"dispatchId":"ctx_36fa1015f597","taskId":"task_ae95210b48d6",
"runId":"run_5996a58b950a","state":"ready","mode":"terminal",
"terminal":"term_09b7ded8-...","workspace":"d9555660-...::.../smoke-route"}}

TUI 启动横幅:
▐▛████▛█   Claude Code v2.1.309
▝▜██████▀  glm-5.4 · API Usage Billing
⚠ Model "glm-5.4" isn't recognized · context assumed to be 200k tokens
[glm-5.4] │ smoke-route git:(allanpk716/smoke-route*)
```

`/status`（用 `orca terminal send --text "/status" --enter`）：

```text
Anthropic base URL:         https://open.bigmodel.cn/api/anthropic
Model:                      glm-5.4
Setting sources:            User settings, Command line arguments
```

worker 完成后：

```text
worker-show: state=succeeded, stage=settled
"effects":[...,{"kind":"terminal","role":"agent","action":"reused","id":"term_09b7ded8-..."},
           {"kind":"dispatch_input","role":"agent","id":"term_09b7ded8-...","state":"accepted"}]
"launch":{"requested":{"agent":null,"model":null,"effort":null},
          "effective":{"agent":"claude","model":null,"effort":null}}
inbox: msg_1cd3e2737f25 worker_done reportPath=.../smoke-2.txt outcome=succeeded
transcript: 13 × "model":"glm-5.4"
```

**判据：通过。** worker 收到 spec（2.2 的 TUI 截屏里可见注入的 brief 原文；2.1 的 worker 按该 brief 精确完成任务）、创建 `smoke-2.txt`、发出 `worker_done`、Dispatch=`succeeded`；`/status` + 横幅 + transcript 三重确认实际模型是 `glm-5.4`。

### 2.2 `claude-flash --dangerously-skip-permissions --model glm-5.4 --effort high`

**命令**

```bash
orca terminal create --worktree path:/Users/allan716/orca/workspaces/implement-spec-split/smoke-route \
  --command "claude-flash --dangerously-skip-permissions --model glm-5.4 --effort high" --json
orca orchestration worker-start --spec-file /tmp/smoke-brief-2b.md \
  --terminal term_0cad345c-1e64-4d87-ba08-dcd68c5db414 --json
```

**关键输出**

```text
{"ok":true,"result":{"dispatchId":"ctx_30d3e4944a5a","taskId":"task_941c73fb0a74",
"runId":"run_5996a58b950a","state":"ready","mode":"terminal",
"terminal":"term_0cad345c-...","workspace":"d9555660-...::.../smoke-route"}}

TUI 启动横幅:
▝▜██████▀  glm-5.4 with high effort · API Usage Billing

transcript（7722057e-0c64-4f3b-b6a7-0f8da1585ff3.jsonl）:
12 "model":"glm-5.4"
12 "effort":"high"

worker_done: msg_90127737ae26 reportPath=.../smoke-2b.txt outcome=succeeded
worker-show: state=succeeded, stage=settled
```

**判据：通过。** `--model` 与 `--effort high` 都被 Claude CLI 接受并生效（横幅明确写 `with high effort`，transcript 的 `output_config.effort` 也是 `high`）；worker 完成 `smoke-2b.txt` 并发 `worker_done`。

**意外 / 注意**

- `worker-start --terminal` 的 concise receipt **没有 `agent` 字段**（对比第 1 项有 `"agent":"codex"`）；只有 `worker-show --full` 的 `launch.effective.agent` 显示 `claude`，`model`/`effort` 仍是 `null`。
- 对这种「外部创建的 terminal」跑 `worker-release` 返回 `state=retained, reason=external_terminal, processAction=none`，**不会关闭终端**；必须另跑 `orca terminal close --terminal <handle>`（实测 `ptyKilled:true`）。
- 直接传 `--model glm-5.4`（不带 `[1m]`）会触发 Claude Code 的 200k 上下文告警；`~/ops/etc/claude-glm/models.env` 里 `opus`/`sonnet` 档映射的是 `glm-5.4[1m]`，要走 1M 窗口应传 `--model 'glm-5.4[1m]'` 或依赖 `ANTHROPIC_DEFAULT_*_MODEL`。
- 未传 `--effort` 的 claude-glm 会话 transcript 也记录 `effort=high`（opus 档的 Claude Code 默认），所以「effort 生效」的硬证据是 flash 那次横幅的 `with high effort`。

## 3. 未测

- 第 3 项（`codebuddy` 槽位 override 成 `claude-glm`）需改 Orca UI 设置，按要求不测。
- 第 7 项（`--on` 跨机器）禁止任何远程操作，不测。

## 4. `worker-start --agent openclaude --model glm-5.4`

**命令**

```bash
orca orchestration worker-start \
  --worktree path:/Users/allan716/orca/workspaces/implement-spec-split/smoke-route \
  --agent openclaude \
  --model glm-5.4 --spec-file /tmp/smoke-brief-4.md --json
```

**关键输出**

```text
{"ok":false,"error":{"code":"invalid_argument",
"message":"Agent openclaude does not support launch-time model selection.
 Omit --model to run the model from its own config.
 Orchestration mutation request ID: 07aa8710-fd1e-4007-aaf8-9f87b6c59f49.",
"data":{"nextSteps":["Fix the command flags or RPC params exactly as described by the error message.",
"Do not retry the same command unchanged."],
"orchestrationRequestId":"07aa8710-...","originalCommand":[...]}}}
```

**判据：通过（预期拒绝成立）。** 退出码 1；P 下没有生成 `smoke-4.txt`，`run-list`/`inbox` 没有新 dispatch，确实没有启动任何东西。

## 5. 一个 Bash 同步跑 `run-create → worker-start → check --run --wait`

在 P 的一个 Orca terminal 里执行 `bash /tmp/smoke5.sh`（脚本内容即下面三步）：

```bash
RUN_ID=$(orca orchestration run-create --objective "smoke item 5 consumer_fenced probe" --json | jq -r .result.runId)
orca orchestration worker-start --run "$RUN_ID" \
  --worktree path:/Users/allan716/orca/workspaces/implement-spec-split/smoke-route \
  --agent codex --spec-file /tmp/smoke-brief-5.md --json
orca orchestration check --run "$RUN_ID" --wait --types worker_done --timeout-ms 120000 --json
```

**关键输出**

```text
ORCA_TERMINAL_HANDLE=term_b063ac05-d90c-4c1f-8ee6-4ec28fec6e79
{"ok":true,"result":{"runId":"run_28d271f69672","objective":"smoke item 5 consumer_fenced probe"}}
{"ok":true,"result":{"dispatchId":"ctx_99cced11b968","taskId":"task_341c77322b76",
"runId":"run_28d271f69672","state":"ready","agent":"codex","mode":"terminal",
"terminal":"term_7e36119d-...","workspace":"...::.../smoke-route"}}
{"_keepalive":true,"_heartbeat":true,"elapsedMs":15002,"deadlineMs":120000}
{"ok":true,"result":{"messages":[{"id":"msg_d78904230c76","type":"worker_done",
"payload":{"taskId":"task_341c77322b76","dispatchId":"ctx_99cced11b968",
"outcome":"succeeded","reportPath":".../smoke-5.txt"}}]}}
```

**判据：通过，且没有 `consumer_fenced`。** 在 Orca terminal 的普通 Bash 里就能创建并「拥有」Run，`check --run --wait --types worker_done` 阻塞约 15–45s 后直接返回 `worker_done` + `reportPath`；stderr 每 15s 一条 `_keepalive`，需要 `jq "select(._keepalive|not)"` 过滤。`inbox --run run_28d271f69672 --full --json` 同样能读到该消息（只读、不消费）。

## 6. `exec claude-glm -p ...` 让 terminal 随进程退出

### 6.1 `exec` 变体

```bash
orca terminal create --worktree path:/Users/allan716/orca/workspaces/implement-spec-split/smoke-route \
  --command "exec claude-glm -p --model glm-5.4 'reply with the word ok'" --json
orca terminal wait --terminal term_98fc033e-d864-47e3-8732-d7fcc00d0824 \
  --for exit --timeout-ms 120000 --json
orca terminal read --terminal term_98fc033e-d864-47e3-8732-d7fcc00d0824 --json
```

```text
wait: {"ok":true,"result":{"wait":{"condition":"exit","satisfied":true,
      "status":"exited","exitCode":0,"exitCause":{"kind":"unknown","reason":"host_status_unavailable"}}}}
read: status=exited source=stream truncated=false  tail=[]   ← 退出后读不到输出
terminal show.preview:
't recognize the model "glm-5.4", so it assumes a context window of 200k tokens...
[claude-code:unrecognized_model] {"model":"glm-5.4","query_source":"sdk"}
ok
```

**判据：部分通过。** terminal 确实随进程退出，`wait --for exit` 触发并给出 `exitCode: 0`（`read` 的 JSON 确实没有 `exitCode`，只有 `status`，这点与旧报告一致）；但退出后 `terminal read`（stream 与 `--screen` 都试过）返回空 `tail`，只有 `terminal show` 的 `preview` 还保留输出。**要在进程退出前把 stdout 重定向到文件，或用 `--command "...; echo $? > file"` 的非 exec 变体。**

### 6.2 `cmd; echo $? > P/exit-code` 变体

```bash
orca terminal create --worktree path:/Users/allan716/orca/workspaces/implement-spec-split/smoke-route \
  --command 'claude-glm -p --model glm-5.4 "reply with the word ok"; echo $? > /Users/allan716/orca/workspaces/implement-spec-split/smoke-route/exit-code' --json
orca terminal wait --terminal term_89d81c35-e05d-45d3-bae0-7bf209ef7aee \
  --for exit --timeout-ms 5000 --json
```

```text
wait: {"ok":false,"error":{"code":"timeout","message":"timeout"}}   ← shell 还在，符合预期
read: status=running source=stream
... [claude-code:unrecognized_model] {"model":"glm-5.4","query_source":"sdk"}
ok
allan716@allan716deMini smoke-route %
exit-code 文件内容: 0
```

**判据：通过。** 退出码能可靠拿到（`P/exit-code` = `0`）；代价是 shell 不退出、`--for exit` 不会触发，需要轮询退出码文件。

## 8. 非 Orca 管理的普通 git worktree

```bash
git worktree add /tmp/smoke-plain-wt -b smoke-plain main
orca orchestration worker-start --worktree path:/tmp/smoke-plain-wt \
  --agent codex --spec-file /tmp/smoke-brief-8.md --json
```

```text
{"ok":false,"error":{"code":"selector_not_found",
"message":"No workspace matches --worktree path:/tmp/smoke-plain-wt.
 Nothing was started; no effects were applied.",
"data":{"selector":"path:/tmp/smoke-plain-wt",...,"effectsApplied":false}}
```

改用 canonical 路径 `/private/tmp/smoke-plain-wt`（macOS 的 `/tmp` 是符号链接）后：

```text
{"ok":true,"result":{"dispatchId":"ctx_8375ec75aabd","taskId":"task_c92365695223",
"runId":"run_5996a58b950a","state":"ready","agent":"codex","mode":"terminal",
"terminal":"term_54383f7e-...","workspace":"d9555660-...::/private/tmp/smoke-plain-wt"}}
worker_done: msg_d52fb3b08063 reportPath=/tmp/smoke-plain-wt/smoke-8.txt outcome=succeeded
worker-show: state=succeeded
```

**判据：通过（带条件）。** 普通 git worktree 可以直接派发，Orca 会按 `<repo-id>::<canonical path>` 当场生成 workspace id；但 `path:` 必须是 canonical 绝对路径，`/tmp/...` 这种符号链接路径会 `selector_not_found`（且明确 `effectsApplied:false`，不会留下半启动状态）。事后 `orca worktree list` / `worktree ps` 都没有为它留下持久条目。

## 清理

```bash
orca orchestration worker-release --dispatch ctx_55ffcf18bfb4 --json   # already_released
orca orchestration worker-release --dispatch ctx_36fa1015f597 --json   # retained / external_terminal
orca orchestration worker-release --dispatch ctx_30d3e4944a5a --json   # retained / external_terminal
orca orchestration worker-release --dispatch ctx_99cced11b968 --json   # released / closed_agent_terminal
orca orchestration worker-release --dispatch ctx_8375ec75aabd --json   # released / closed_agent_terminal
orca terminal close --terminal term_09b7ded8-6f5a-41fa-8478-038b2002e91e --json
orca terminal close --terminal term_0cad345c-1e64-4d87-ba08-dcd68c5db414 --json
orca terminal close --terminal term_b063ac05-d90c-4c1f-8ee6-4ec28fec6e79 --json
orca terminal close --terminal term_98fc033e-d864-47e3-8732-d7fcc00d0824 --json
orca terminal close --terminal term_89d81c35-e05d-45d3-bae0-7bf209ef7aee --json
orca terminal close --terminal term_978dedb0-9935-4cd1-b0fa-64aa0e138b9d --json
orca worktree rm --worktree path:/Users/allan716/orca/workspaces/implement-spec-split/smoke-route \
  --force --delete-branch --json
git worktree remove --force /tmp/smoke-plain-wt   # 有未跟踪 smoke-8.txt，必须 --force
git branch -D smoke-plain
```

说明：`orca worktree rm` 返回 `{"removed":true}`；`allanpk716/smoke-route` 与 `smoke-plain` 两个分支均已删除；P 与 `/tmp/smoke-plain-wt` 目录均已不存在。两条 Run 记录（`run_5996a58b950a`、`run_28d271f69672`）仍留在 Orca 的 `run-list` 里——Run 只是 namespace/mailbox，不占 worktree/terminal，清理清单未要求删除。

## 清理后证据

`git worktree list`（12 条，无 smoke-route / smoke-plain）：

```text
/Users/allan716/orca/implement-spec-split                d75c418 [main]
/Users/allan716/dev/implement-spec-split-v2              9272656 [feat/plugin-lead-worker]
/Users/allan716/dev/implement-spec-split-v2-a            2c52858 [feat/plw-a]
/Users/allan716/dev/implement-spec-split-v2-b            0ca3b8d [feat/plw-b]
/Users/allan716/dev/implement-spec-split-v2-c            fc85c7d [feat/plw-c]
/Users/allan716/orca/implement-spec-split-wt/spec-15-fix c424fe0 [spec-15-fix]
/Users/allan716/orca/implement-spec-split-wt/spec-15-t16 13ce2fe [spec-15-t16]
/Users/allan716/orca/implement-spec-split-wt/spec-15-t17 36c4eda [spec-15-t17]
/Users/allan716/orca/implement-spec-split-wt/spec-15-t18 44b140b [spec-15-t18]
/Users/allan716/orca/implement-spec-split-wt/spec-15-t20 a6f455b [spec-15-t20]
/Users/allan716/orca/implement-spec-split-wt/spec-15-t21 88e71f9 [spec-15-t21]
/Users/allan716/orca/implement-spec-split-wt/spec-15-t22 35c2e58 [spec-15-t22]
```

`orca worktree list`（24 条，无 smoke 条目；格式 `<id>  <branch>  <displayName>`）：

```text
f06fc2ca-7f8c-4888-a876-ef99d0a622f6::/Users/allan716/orca/ferryman    refs/heads/main    main
d9555660-2c89-47f1-a9c5-48aab13b8cef::/Users/allan716/orca/implement-spec-split    refs/heads/main    main
7052adaf-ddd9-48d1-8fb1-5bf639149243::/Users/allan716/Library/CloudStorage/SynologyDrive-MyEmpiricalData/research_things        research_things
77a1017c-c4aa-4da6-bcce-707126cb8d18::/Users/allan716/orca/ssh-manager-mcp    refs/heads/master    master
77a1017c-c4aa-4da6-bcce-707126cb8d18::/Users/allan716/orca/workspaces/ssh-manager-mcp/galeocerdo    refs/heads/allanpk716/find-next-task    Find next task
ef75c00b-5afa-4b97-8d76-3f7a3ab43efd::/Users/allan716/orca/supplier-profile-mcp    refs/heads/main    main
ba9c4d5d-76de-4ac4-8000-f9a9063ec3b4::/Users/allan716/orca/nexa    refs/heads/master    master
45d464da-02f8-4b99-8d12-b4d1fc886c4c::/Users/allan716/Library/CloudStorage/SynologyDrive-MyEmpiricalData/文档处理        文档处理
45d464da-02f8-4b99-8d12-b4d1fc886c4c::/Users/allan716/Library/CloudStorage/SynologyDrive-MyEmpiricalData/文档处理::workspace:219af53c-e8f1-4c62-9972-538b68fdaf0d        11 月绩效
3f53e11f-d6d5-4c3a-abd9-4323b646690b::/Users/allan716/orca/model-convert    refs/heads/fix/40-kit-realmachine    fix/40-kit-realmachine
31bc0fd6-f9ff-41f8-a82c-21099443c8a4::/Users/allan716/orca/agent-taskboard    refs/heads/main    main
d2f4e6bb-b44d-452a-88fb-8891491e3789::/Users/allan716/mnt/nas214/YOLO伪造训练数据实验        YOLO伪造训练数据实验
d73080c5-ff53-45b3-9230-1b0e0df53505::/Users/allan716/orca/algo-eval    refs/heads/master    master
c4353bab-b7b7-473c-bc29-f7fcdd094c9f::/Users/allan716/orca/dl-experiment-skills    refs/heads/main    main
a457ba2f-227f-4e01-b979-09b850c7bf84::/Users/allan716/dev/synthyolo    refs/heads/master    master
0d732018-0bba-434d-b086-4259d6aaa480::/Users/allan716/AutoTasks    refs/heads/master    master
b3d9928d-12c5-4aa0-9ef6-41794af3aaa0::/Users/allan716/orca/oa-helper    refs/heads/master    master
ffc9d55e-1fc1-4abf-a7bf-781a76dc6d52::/Users/allan716/orca/human-res-cost    refs/heads/master    master
deada692-a2c2-4410-862a-2ee3697035c2::/Users/allan716/orca/taskboard-orca-plugin    refs/heads/main    main
713d1b88-83b9-4496-b56e-f7ececa4d36f::/Users/allan716/orca/proxy_pool    refs/heads/master    master
2f8cb0a0-b5f7-4a45-8366-936fa301fffd::/Users/allan716/orca/proxy-hub    refs/heads/main    main
2f8cb0a0-b5f7-4a45-8366-936fa301fffd::/Users/allan716/orca/workspaces/proxy-hub/spec-21    refs/heads/spec-21    spec-21
2f8cb0a0-b5f7-4a45-8366-936fa301fffd::/Users/allan716/orca/workspaces/proxy-hub/spec-22    refs/heads/spec-22    spec-22
50dcc558-bf7d-4c8e-a6bf-dafa43e3064e::/Users/allan716/orca/work-daily-system    refs/heads/main    main
```

`orca terminal list`（12 条，无本次创建的终端；格式 `<handle>  <title>  <worktreePath>  <agentIdentity>`）：

```text
term_fb80992a-12d2-4fe3-b439-bf497c1ea906  查看本机资源使用情况             (global)                                        kimi
term_2743a11e-5755-4fec-860a-a56ea8695ede  Claude Code                       /Users/allan716/orca/work-daily-system             claude
term_ecf5e9b4-0b9d-45b4-9759-ce5a914891c7  rakazo 升级                      /Users/allan716/Library/CloudStorage/SynologyDrive-MyEmpiricalData/research_things    claude
term_43639236-31d0-493f-bd5e-68d65a42bb9d  Android TV 海报墙视频应用         /Users/allan716/Library/CloudStorage/SynologyDrive-MyEmpiricalData/research_things    claude
term_7dc32f9c-b937-46b2-a5dd-6b25754bddac  work-daily-system绩效数据源       /Users/allan716/Library/CloudStorage/SynologyDrive-MyEmpiricalData/文档处理    claude
term_0fb428d9-32fe-4a65-ab98-73883b530263  Execute PROMPT.md instructions    /Users/allan716/AutoTasks                            codex
term_b06d82a5-364a-4d7a-963b-0e722ca57753  Orca 依赖与 agent harness 抽象层  /Users/allan716/orca/implement-spec-split               claude
term_438faba0-e9fc-40a0-ba1d-b5cf2689393d  Claude Code                       /Users/allan716/orca/oa-helper                        pi
term_25c1678f-0ee7-4d5a-bfc8-8c9643afba40  Claude Code                       /Users/allan716/orca/proxy-hub                     openclaude
term_25f5dc7c-521d-4c89-abbb-60a7a8f2d93d  Terminal 1                         /Users/allan716/orca/proxy-hub                     -
term_fdd1efcf-4abf-4c53-9f09-6a8f3c9f253a  Claude Code                       /Users/allan716/orca/human-res-cost                 claude
term_e739cfed-7a68-4f30-9fda-f1ae40ce0c83  ✦ 🐋 一人之下漫画下载渠道         /Users/allan716/Library/CloudStorage/SynologyDrive-MyEmpiricalData/research_things    dsh
```

## 结论对照（对上一轮报告第 4 节）

| # | 不确定点 | 实测结论 |
|---|---|---|
| 1 | `--worktree path:` 是否不新建 worktree、不重跑 setup | **成立**：`worktree=reused`、`setup=not_applicable`、`setupSource=existing_worktree`，只新建 agent terminal |
| 2 | `--terminal` 能否收编 `claude-glm`/`claude-flash` 并注入 spec | **能**：两个 launcher 都完成 `worker_done`，Dispatch=`succeeded`；模型由 launcher CLI 参数决定，Dispatch 不记录 |
| 4 | `--agent openclaude --model` 的确切拒绝 | `invalid_argument: Agent openclaude does not support launch-time model selection. Omit --model...`，exit 1，无副作用 |
| 5 | Bash 同步 `check --wait` 是否 `consumer_fenced` | **不 fenced**：`run-create → worker-start --run → check --run --wait` 在一个 Bash 内直接返回 `worker_done` |
| 6 | `exec` 能否让 terminal 退出并被 `--for exit` 捕获、输出能否读 | 退出与 `exitCode` 可以；退出后 `terminal read` 为空，只有 `terminal show.preview`；`echo $? > file` 可拿退出码 |
| 8 | 普通 git worktree 能否用 `--worktree path:` | **能，但必须 canonical path**：`/tmp/...` → `selector_not_found`；`/private/tmp/...` → 成功并当场收编 |

---

## 第二轮（嵌套与启动开销）

> 日期：2026-11-27 · 主机：mini6（local）· Orca 1.4.274 · 仓库 `/Users/allan716/orca/implement-spec-split`（本地 `main` @ `d75c418`，`origin/main` @ `093c22c`）· Run `run_c617c92e3d42`
> 本轮所有 worker 消息都落在 `run:run_c617c92e3d42`，没有一条投到环境里继承的 `term_b06d82a5-364a-4d7a-963b-0e722ca57753`（见 0.1）。未改 Orca 设置、`~/ops`、`~/.claude`、`~/.codex*`。

### 0. 五条总结

1. **三层嵌套成立，两条路径都能用**：`worker-start --worktree new-child`（从 L1 的终端执行）与 `orca worktree create --parent-worktree path:<L1>` 都把 L2 挂到 L1 下；`orca worktree list --json` 的 `parentWorktreeId` / `childWorktreeIds` 双向一致（L1 的 `childWorktreeIds` 同时列出 L2 与 L2b）。但 `new-child` **不带 `--base-branch` 时新分支落在 `origin/main`（`093c22c`），不是父 worktree 的 HEAD（`d75c418`）**；要「票分支基于集成分支」必须显式 `--base-branch <L1 分支>`。
2. **嵌套 worktree 里收编自定义启动器成功**：在 L2 里 `orca terminal create --command "claude-glm --dangerously-skip-permissions --model glm-5.4 --effort high"` + `worker-start --terminal <handle> --run <id> --spec-file ...`，worker 完成 `smoke-b.txt` 并发出被接受的 `worker_done`；Dispatch `succeeded`，`worker-show --full` 的 `projection.provider` 记为 `claude` / `glm-5.4`（`launch.effective.model` 仍是 `null`，与第一轮一致）。
3. **父级关闭不级联**：释放 L1 的 agent 终端、关闭 L1 的普通 shell、关闭 Run 的协调终端，L2 worktree 与其中正在跑的 worker 都不受影响；`orca worktree rm` L1 会把子 worktree 变成**孤儿**（`parentWorktreeId: null`），既不拒绝也不级联删除。协调终端关闭后 worker 的 `worker_done` 仍进 Run，`inbox --run` 仍可读，新终端 `run-use --id <run>` 可接管。
4. **new-child 的 keepOpenByDefault=true**：receipt 里 `keepOpenByDefault: true` / `keptOpen: true`，`worker-show` 的 `terminalResource.releaseState=retained`、`retainedReason=user_requested`、`autoReleaseAt=null`；`worker-release` 只关终端（`closed_agent_terminal`），worktree 与分支都保留。
5. **claude-glm 精简收益很大、GLM 前缀缓存可命中**：同一个 "reply ok"，默认 18,639 input tokens / 6.2s；`--strict-mcp-config --mcp-config '{"mcpServers":{}}'` 16,518；再加 `--disable-slash-commands --setting-sources ''` 13,845；`--bare` 1,212（-93.5%，1.5s）。第二次相同请求 `cache_read_input_tokens=18,688`（>0），但几分钟后同样的请求又 miss（64）。

### 0.1 消息隔离：先建 Run、用自己的协调终端（两处 `consumer_fenced`）

**命令（失败两步 + 成功两步）**

```bash
# ① 用环境继承的句柄不行：本 shell 被 attest 成 term_b06d82a5，不能冒充别的终端
orca orchestration run-create --objective "..." --from term_c5a1a4a3-b864-4043-afc3-034e8ddd228d --json
# ② 在自建的协调终端里建 Run（用 orca terminal send 送进去执行）
orca terminal create --worktree path:/Users/allan716/orca/implement-spec-split \
  --command "bash" --title "smoke2-coord" --json
orca orchestration run-create --objective "smoke round2 nested worktree launcher release" --json
# ③ 把 Run 绑到 L1 里的自建终端（A 路径 1 需要 caller 在 L1）
orca orchestration run-use --id run_c617c92e3d42 --json
```

```text
① {"ok":false,"error":{"code":"consumer_fenced",
   "message":"This terminal is attested as term_b06d82a5-... and cannot act as term_c5a1a4a3-..."}}
② {"ok":true,"result":{"runId":"run_c617c92e3d42","objective":"smoke round2 nested worktree launcher release"}}
③ {"ok":true,"result":{"runId":"run_c617c92e3d42","objective":"..."}}
   run-current → {"ok":true,"result":{"runId":"run_c617c92e3d42",...}}
```

**判据：通过（带条件）。** 隔离成立，但有两个硬约束：

- `--from <handle>` 不能跨终端冒充：本 shell 的 `ORCA_TERMINAL_HANDLE` 是继承来的 `term_b06d82a5`，`--from` 指到自建终端立即 `consumer_fenced`。
- `worker-start --run <id>` 只认「协调者本人」：在 L1 的普通 shell（非 Run 协调终端）里执行直接被拒——
  `{"ok":false,"error":{"code":"consumer_fenced","message":"worker-start needs the coordinator bound to the Run, or a worker on an active Dispatch in it."}}`。
  解决办法是 `run-use` 把 Run 绑到 L1 里的自建 bash，再用 `orca terminal send --text ... --enter` 把命令送进去执行（本轮全部协调命令都这样跑）。

### A. 三层嵌套

#### A1. 路径 2：`orca worktree create --parent-worktree` 直接建 L1/L2

**命令**

```bash
orca worktree create --repo path:/Users/allan716/orca/implement-spec-split \
  --name smoke-l1 --base-branch main \
  --parent-worktree "id:d9555660-2c89-47f1-a9c5-48aab13b8cef::/Users/allan716/orca/implement-spec-split" --json
orca worktree create --repo path:/Users/allan716/orca/implement-spec-split \
  --name smoke-l2b --base-branch allanpk716/smoke-l1 \
  --parent-worktree path:/Users/allan716/orca/workspaces/implement-spec-split/smoke-l1 --json
```

```text
smoke-l1:  path=.../workspaces/implement-spec-split/smoke-l1
           branch=refs/heads/allanpk716/smoke-l1
           parentWorktreeId=d9555660-...::/Users/allan716/orca/implement-spec-split
           lineage.capture={source:explicit-cli-flag, confidence:explicit}
smoke-l2b: path=.../smoke-l2b  branch=refs/heads/allanpk716/smoke-l2b
           parentWorktreeId=d9555660-...::.../smoke-l1
```

**判据：通过。** `--parent-worktree` 存在且可用，selector 支持 `identity:` / `active` / `id:<repo-id>::<path>` / `branch:` / `issue:` / `path:` / `folder:` / `worktree:`；另有 `--no-parent` 强制无父。L1 的父是协调终端所在的根 worktree，L2b 的父是 L1。

#### A2. 路径 1：从 L1 里的终端 `worker-start --worktree new-child`

**命令**（在 L1 的自建 bash 里执行，该终端已 `run-use` 绑定 Run）

```bash
orca orchestration worker-start --run run_c617c92e3d42 \
  --worktree new-child --name smoke-l2 --agent codex \
  --base-branch allanpk716/smoke-l1 --spec-file /tmp/smoke2/brief-l2.md --json --timeout-ms 120000
```

```text
{"ok":true,"result":{"dispatchId":"ctx_9fa4a8e56970","taskId":"task_4a22cef641a3",
"runId":"run_c617c92e3d42","state":"ready","agent":"codex","mode":"terminal",
"terminal":"term_c8d25618-...","workspace":"d9555660-...::.../smoke-l2","keptOpen":true}}

worker-show effects[0] = {"kind":"worktree","action":"created_child","id":"...::.../smoke-l2","name":"smoke-l2"}
startOptions.baseBranch = "allanpk716/smoke-l1"
```

**判据：通过。** 新 worktree 的 `parentWorktreeId` 是 L1 的 id（见 A3），effects 记 `created_child`，`baseBranch` 记的就是传入的 L1 分支。

#### A3. 三层 parent 关系（`orca worktree list --json`）

```text
.../smoke-l1   refs/heads/allanpk716/smoke-l1   parent=...::/Users/allan716/orca/implement-spec-split
               children=[...::.../smoke-l2, ...::.../smoke-l2b]
.../smoke-l2   refs/heads/allanpk716/smoke-l2   parent=...::.../smoke-l1   children=[]
.../smoke-l2b  refs/heads/allanpk716/smoke-l2b  parent=...::.../smoke-l1   children=[]
```

**判据：通过（数据模型层面）。** 根 → L1 → {L2, L2b} 三层成立，父子双向一致；侧栏 UI 本轮没有视觉确认（CLI 无 UI 访问），以 `parentWorktreeId`/`childWorktreeIds` 为准。`git worktree list` 同时显示三个目录分别在自己的分支上。

#### A4. 意外：`new-child` 的默认 base 是 `origin/main`，不是父 worktree 的 HEAD

同一个 L1 终端里再做一次 new-child，但**不带 `--base-branch`**：

```bash
orca orchestration worker-start --run run_c617c92e3d42 \
  --worktree new-child --name smoke-d2 --agent codex --spec-file /tmp/smoke2/brief-l2.md --json --full
```

```text
新 worktree smoke-d2 的 HEAD = 093c22c（= origin/main）
L1 / 本地 main 的 HEAD = d75c418（比 origin/main 多 2 个提交）
```

**判据：失败（相对「基于 L1 分支」的预期）。** `new-child` 只负责「挂在谁下面」，不负责「基于谁的分支」：不带 `--base-branch` 时它用仓库默认 base（`origin/main`），会丢掉父 worktree 上未推送的提交。A2 里显式 `--base-branch allanpk716/smoke-l1` 才得到 `d75c418`。**要模拟票分支基于集成分支，必须写 `--base-branch`。**

### B. 嵌套 worktree 里收编自定义启动器

**命令**

```bash
orca terminal create --worktree path:/Users/allan716/orca/workspaces/implement-spec-split/smoke-l2 \
  --command "claude-glm --dangerously-skip-permissions --model glm-5.4 --effort high" \
  --title "smoke2-l2-glm" --json
orca orchestration worker-start --run run_c617c92e3d42 \
  --terminal term_c70d6217-400e-4069-b8a0-c3b34a01f3e9 \
  --spec-file /tmp/smoke2/brief-b.md --json --timeout-ms 120000
```

```text
TUI 横幅: ▐▛███▛█ Claude Code v2.1.309
          ▝▜██████▀ glm-5.4 with high effort · API Usage Billing
          cwd = ~/orca/workspaces/implement-spec-split/smoke-l2
worker-start: {"ok":true,"result":{"dispatchId":"ctx_4b75841db491","taskId":"task_82261bc37be8",
  "state":"ready","terminal":"term_c70d6217-...","workspace":"...::.../smoke-l2"}}
worker_done: msg_3ce188bac651 → run:run_c617c92e3d42
  payload={"taskId":"task_82261bc37be8","dispatchId":"ctx_4b75841db491",
           "outcome":"succeeded","reportPath":"smoke-b.txt"}
worker-show --full: state=succeeded, stage=settled,
  provider={"id":"claude","model":"glm-5.4"}, workspace=...::.../smoke-l2
```

**判据：通过。** 嵌套 L2 里收编 `claude-glm` 成功，worker 创建 `smoke-b.txt`、发出被接受的 `worker_done`、Dispatch=`succeeded`。`launch.effective.model` 仍是 `null`（与第一轮一致），但 `worker-show --full` 的 `projection.provider` 这次是 `{id:"claude", model:"glm-5.4"}`（从 TUI 状态取到）。

**意外（值得写进 brief 模板）**：spec 里给的 `orca orchestration send --type worker_done --subject ... --outcome ... --report-path ...` 缺 `--task-id`，Orca 拒收并回一条 `Rejected worker_done`（`_orcaLifecycleRejection.code=missing_task_id`）；worker 自己按 preamble 的恢复规则补上 `--from/--task-id/--dispatch-id/--body` 重发才成功（见 G 的 preamble）。**写 brief 时要么照抄 preamble 的完整 send 命令，要么明确「按前言给的完整命令发送」。**

### C. 父级关闭的影响

准备：L2 里起一个长任务 worker（`sleep 180`，dispatch `ctx_6f36c1bb1ff8`），L1 里起一个普通 worker（`ctx_fae900e89249`，完成后 settled）。每步前后对比 `orca worktree list --json`。

#### C1. 关闭 / release L1 的 agent 终端

```bash
orca orchestration worker-release --dispatch ctx_fae900e89249 --json
orca terminal close --terminal term_235d275a-585e-46bd-92d2-598728483041 --json   # L1 的普通 shell
```

```text
release → {"state":"released","processAction":"closed_agent_terminal","archive":"transcript [captured]"}
close   → {"ptyKilled":true}
worktree list 前后一致：smoke-l1 / smoke-l2 / smoke-l2b 都在，parent 关系不变
L2 长任务 worker：state=ready, liveness=live, activity=working（未受影响）
```

**判据：通过。** 父 worktree 的 agent 终端被 release、父 worktree 的普通 shell 被关闭，L2 的 worktree、parent 关系、正在跑的 worker 全部不受影响。

#### C2. `worker-release` / `orca worktree rm` L1

```bash
# 先确认 L2 无未提交内容（git status 干净后）
orca worktree rm --worktree path:/Users/allan716/orca/workspaces/implement-spec-split/smoke-l1 --json
```

```text
{"ok":true,"result":{"removed":true}}
之后 worktree list：
  .../smoke-l2   parent=null
  .../smoke-l2b  parent=null
git worktree list 里 smoke-l1 消失，smoke-l2 / smoke-l2b 仍在各自分支
分支 allanpk716/smoke-l1 仍保留（未加 --delete-branch）
```

**判据：通过（行为=孤儿化，不是拒绝也不是级联删除）。** `orca worktree rm` 删父 worktree 时不会因为「有子 worktree」拒绝，也不会删子；子 worktree 被改成顶层（`parentWorktreeId: null`），目录、分支都还在。`worker-release` 只关终端，help 明确「Never deletes the worktree」，实测也如此。

#### C3. 协调终端（Run 的 coordinator）关闭

```bash
orca terminal close --terminal term_583d00c0-3053-4916-ac5f-4f0b22cf12b8 --json
# 长任务 worker 稍后自己跑完并发 worker_done
orca orchestration inbox --run run_c617c92e3d42 --limit 20 --full --json
# 新终端接管
orca terminal create --worktree path:/Users/allan716/orca/implement-spec-split --command bash --title smoke2-coord2 --json
orca orchestration run-use --id run_c617c92e3d42 --json
orca orchestration check --run run_c617c92e3d42 --peek --json
```

```text
close → {"ptyKilled":true}
worktree list 不变；L2 worker 仍 live
inbox --run（协调终端已关）→ 仍有 msg_250033aebf6b worker_done
  payload={"taskId":"task_99f0ed6448ef","dispatchId":"ctx_6f36c1bb1ff8","outcome":"succeeded"}
  to_handle=run:run_c617c92e3d42
run-use → {"ok":true,"result":{"runId":"run_c617c92e3d42",...}}
run-current → 同上；check --run --peek → 返回全部 5 条历史消息（含协调终端关闭后那条）
```

**判据：通过。** 协调终端关闭后：(1) worker 的 `worker_done` 照常进 Run 的 mailbox（`to_handle=run:<id>`）；(2) `inbox --run` 在没有协调者的 shell 里仍可读；(3) 新终端 `run-use --id <run>` 即可接管，`run-current` / `check --run` 都恢复正常。接管命令就是 `orca orchestration run-use`（help 里的「Resume coordinating a Run」），没有单独的 adopt/bind 动词。

### D. keepOpenByDefault 与 release

**命令**

```bash
orca orchestration worker-start --run run_c617c92e3d42 --worktree new-child --name smoke-d2 \
  --agent codex --spec-file /tmp/smoke2/brief-l2.md --json --full --timeout-ms 120000
orca orchestration worker-show --dispatch ctx_9fa4a8e56970 --full --json
orca orchestration worker-release --dispatch ctx_9fa4a8e56970 --json
```

```text
receipt（--full，new-child）: "keepOpenByDefault": true, "keptOpen": true
receipt（concise，new-child）: "keptOpen": true
worker-show: terminalResource.releaseState="retained", retainedReason="user_requested",
             autoReleaseAt=null, ownershipState="owned"
worker-release → {"state":"released","processAction":"closed_agent_terminal",
                  "archive":"transcript [captured]"}
之后：worktree 仍在（branch=allanpk716/smoke-l2，parent 不变，isArchived=false），
      terminal show → orphaned:true，worker-show releaseState=released
对照：path: 起的 worker（ctx_6f36c1bb1ff8）完成约 2 分钟后自动 release（worker-list= released）
      external terminal 起的 worker（ctx_4b75841db491）release 返回 retained/external_terminal，需手动 close
```

**判据：通过。** `keepOpenByDefault=true`（CLI 把它折算成 concise 的 `keptOpen:true`），所以 new-child 的 worker 完成后不会自动关；`worker-release` 只关终端、归档 transcript，**worktree 和分支都保留**（`git worktree list`、`git branch` 都还在）。这与第一轮「path: worker 约 2 分钟自动 release」形成对照。

### E. claude-glm 启动开销与精简

统一命令形态（cwd=仓库根，prompt 固定 `"reply ok"`，stdout 到文件）：

```bash
cd /Users/allan716/orca/implement-spec-split
claude-glm -p "reply ok" --output-format json > /tmp/smoke2/e/e1-1.json
claude-glm -p "reply ok" --output-format json --strict-mcp-config --mcp-config '{"mcpServers":{}}' > /tmp/smoke2/e/e2.json
claude-glm -p "reply ok" --output-format json --strict-mcp-config --mcp-config '{"mcpServers":{}}' \
  --disable-slash-commands --setting-sources '' > /tmp/smoke2/e/e3.json
claude-glm -p "reply ok" --output-format json --bare > /tmp/smoke2/e/e4.json
```

| # | 变体 | input_tokens | cache_creation | cache_read | output | real | duration_ms | total_cost_usd |
|---|---|---|---|---|---|---|---|---|
| 1 | 默认（第 1 次） | 18,639 | 0 | 64 | 111 | 6.22s | 4,323 | 0.096002 |
| 2 | `--strict-mcp-config --mcp-config '{"mcpServers":{}}'`（第 1 次） | 16,518 | 0 | 128 | 80 | 13.02s | 12,756 | 0.084654 |
| 3 | 2 + `--disable-slash-commands --setting-sources ''` | 13,845 | 0 | 64 | 31 | 5.59s | 5,440 | 0.070032 |
| 4 | `--bare` | 1,212 | 0 | 0 | 3 | 1.54s | 1,396 | 0.006135 |

```text
四次 result 都是 {"type":"result","subtype":"success","is_error":false,"result":"ok"}
modelUsage: canonicalModel=glm-5.4[1m], contextWindow=1000000
```

**判据：通过。** 三个开关都存在且都能降 input tokens：`--strict-mcp-config` -11.4%，再加 `--disable-slash-commands --setting-sources ''` -25.7%，`--bare` -93.5%（18,639 → 1,212），墙钟 6.2s → 1.5s。`--bare` 下 `ANTHROPIC_AUTH_TOKEN` 仍可用（help 说 auth 只认 `ANTHROPIC_API_KEY`，实测 token 环境变量也走通），`--settings` / `--append-system-prompt-file` 仍生效，`claude-glm` 包装不需要改。

**意外 / 注意**

- `--setting-sources ''`（空列表）可用，等于不加载 user/project/local 三个来源；配合 `--disable-slash-commands` 把 input 从 16.5k 降到 13.8k。
- 第 2 组单次 13.0s 是模型侧延迟波动（同组第二次 5.3s），token 数才是稳定指标；每组至少跑了 2 次。
- `--bare` 会跳过 CLAUDE.md 自动发现、hooks、插件同步、LSP、auto-memory；`claude-glm` 的 `--settings`/`--append-system-prompt-file` 是显式传入的，仍然加载。
- 这些 `total_cost_usd` 是 Claude Code 按 `costBasis: unknown` 估的，不是智谱账单。

### F. GLM 前缀缓存

**命令**：E(1) 连续跑两次（间隔约 10 秒），再隔几分钟跑第三次。

```text
第 1 次: input_tokens=18639  cache_creation=0  cache_read_input_tokens=64
第 2 次: input_tokens=15    cache_creation=0  cache_read_input_tokens=18688   ← 命中
第 3 次（约 5 分钟后）: input_tokens=18639  cache_creation=0  cache_read_input_tokens=64  ← 又 miss
e2 第 2 次: input=6,    cache_read=16640    e3 第 2 次: input=21, cache_read=13888
e4(--bare) 第 2 次: input=1212, cache_read=0（短前缀不命中）
```

**判据：通过。** 第二次 `cache_read_input_tokens=18688 > 0`，说明智谱端有隐式前缀缓存：第一次请求的 18.6k 前缀被缓存，第二次只按 15 个新 token 计费。但缓存是异步/短 TTL 的：几分钟后同样请求又回到 `cache_read=64`；`--bare` 的 1.2k 短前缀连续两次都不命中（官方建议重复前缀 500+ tokens 才容易命中）。

**官方文档（联网核对，2026-11-27）**

- 上下文缓存：<https://docs.bigmodel.cn/cn/guide/capabilities/cache>
  - 隐式缓存、自动识别重复前缀，无需手动配置；命中数在 `usage.prompt_tokens_details.cached_tokens`。
  - 计费：新内容按标准价、**缓存命中按优惠价（通常为标准价的 50%）**；**仅适用于标准 API 计费，不包括资源包和 GLM Coding Plan 套餐**。
  - 建议重复前缀 500 tokens 以上；缓存异步生效，「首次请求后稍等片刻再发起后续请求效果更好」。
- API 定价（各模型缓存命中单价）：<https://docs.bigmodel.cn/cn/guide/start/pricing>（例：GLM-5.3 输入 8 元/M、缓存命中 2 元/M；GLM-5.3-Flash 输入 0.8 元/M、缓存命中 0.23 元/M）
- 注意：`claude-glm` 走的是 `open.bigmodel.cn/api/anthropic`（GLM Coding Plan），按上面文档缓存计费**不适用于 Coding Plan 套餐**，所以 `cache_read` 对套餐内用量是「省 token/省延迟」，不一定等于账单打折。

### G. spec 里的斜杠命令

**命令**

```bash
orca orchestration worker-start --agent openclaude \
  --worktree path:/Users/allan716/orca/workspaces/implement-spec-split/smoke-g2 \
  --run run_c617c92e3d42 --spec "/worker-model" --json --timeout-ms 120000
```

```text
worker-start: {"ok":true,"result":{"dispatchId":"ctx_6f6936587c2d","taskId":"task_8d010f930ece",
  "state":"ready","agent":"openclaude","terminal":"term_a6025ddb-...","workspace":"...::.../smoke-g2"}}

TUI 屏幕顺序（terminal read --screen）：
  ... preamble（SUB-DISPATCH、worker-start 示例、reply 示例）...
  ---
  === TASK ===
  /worker-model
  ⏺ Skill(worker-model)
    ⎿  Successfully loaded skill
  ⏺ Reading ~/.claude/projects/.../memory/worker-model-switch.md
    ⎿  $ ~/.claude/skills/implement-spec-split/scripts/worker-model.sh
  ⏺ Worker model：glm-5.4（默认）
    当前就是默认状态，没有启用替代型号。...
  [glm-5.3-flash[1m]] │ smoke-g2 git:(allanpk716/smoke-g2)
```

**判据：通过。** openclaude（`glm-5.3-flash[1m]`）把 spec 当成 slash 命令执行了：模型调用 `Skill(worker-model)`，技能被加载并运行 `worker-model.sh`，最后原样打印开关状态「Worker model：glm-5.4（默认）」。**Orca 注入的 worker preamble 在 spec 前面**，spec 被放进 `=== TASK ===` 块末尾；CLI 本身不把开头的 `/` 当命令展开，是模型读到文本后自己走 Skill 工具。完成后按要求手动 `worker-stop`（`state=stopped, processAction=closed_agent_terminal`），没有发 `worker_done`。

### 清理

```bash
orca orchestration worker-stop   --dispatch ctx_6f6936587c2d --json   # G 的 openclaude
orca orchestration worker-release --dispatch ctx_4b75841db491 --json  # retained / external_terminal
orca orchestration worker-release --dispatch ctx_7261c9ae167a --json  # released / closed_agent_terminal
orca terminal close --terminal term_c70d6217-400e-4069-b8a0-c3b34a01f3e9 --json  # B 的 claude-glm
orca terminal close --terminal term_c5a1a4a3-b864-4043-afc3-034e8ddd228d --json  # 协调终端 1
orca terminal close --terminal term_62a00670-5f8f-4391-b288-376b21fec0d3 --json  # 协调终端 2（接管用）
orca terminal close --terminal term_c5a6568b-69d6-4a11-bec5-8137aca1f7da --json  # D 的临时协调终端
orca worktree rm --worktree path:.../smoke-l2  --delete-branch --json
orca worktree rm --worktree path:.../smoke-l2b --delete-branch --json
orca worktree rm --worktree path:.../smoke-g2  --delete-branch --json
orca worktree rm --worktree path:.../smoke-g1  --delete-branch --json
orca worktree rm --worktree path:.../smoke-d2  --delete-branch --json
orca worktree rm --worktree path:.../smoke-d1  --delete-branch --json
git branch -D allanpk716/smoke-l1
```

说明：`smoke-l1` 的目录在 C2 里已被 `orca worktree rm` 删除，但分支保留，最后用 `git branch -D` 删除；`smoke-d2` 第一次 rm 因 worker 留下的 `smoke-l2.txt`（未跟踪）报 `runtime_error: ... ?? smoke-l2.txt`，`git clean -f` 后重试成功。所有 worker 最终都是 `released`（`ctx_4b75841db491` 的 terminalResource 记录仍是 `retained`，因为它是外部终端，实际已 `terminal close`，`ptyKilled:true`）。Run `run_c617c92e3d42` 仍留在 `run-list`（与第一轮一致，Run 只是 namespace/mailbox）。

### 清理后证据

`git worktree list`（12 条，无 smoke）：

```text
/Users/allan716/orca/implement-spec-split                d75c418 [main]
/Users/allan716/dev/implement-spec-split-v2              9272656 [feat/plugin-lead-worker]
/Users/allan716/dev/implement-spec-split-v2-a            2c52858 [feat/plw-a]
/Users/allan716/dev/implement-spec-split-v2-b            0ca3b8d [feat/plw-b]
/Users/allan716/dev/implement-spec-split-v2-c            fc85c7d [feat/plw-c]
/Users/allan716/orca/implement-spec-split-wt/spec-15-fix c424fe0 [spec-15-fix]
/Users/allan716/orca/implement-spec-split-wt/spec-15-t16 13ce2fe [spec-15-t16]
/Users/allan716/orca/implement-spec-split-wt/spec-15-t17 36c4eda [spec-15-t17]
/Users/allan716/orca/implement-spec-split-wt/spec-15-t18 44b140b [spec-15-t18]
/Users/allan716/orca/implement-spec-split-wt/spec-15-t20 a6f455b [spec-15-t20]
/Users/allan716/orca/implement-spec-split-wt/spec-15-t21 88e71f9 [spec-15-t21]
/Users/allan716/orca/implement-spec-split-wt/spec-15-t22 35c2e58 [spec-15-t22]
```

`git branch --list '*smoke*'`：空（无输出）。

`orca worktree list`：24 条，无 smoke 条目（本轮开始前也是 24 条）；`orca worktree list | grep -i smoke` 无输出。

`orca terminal list`：12 条，无本轮创建的终端（本轮开始前也是 12 条）。

`orca orchestration worker-list --run run_c617c92e3d42`：

```text
ctx_7261c9ae167a  succeeded  released
ctx_6f6936587c2d  stopped    released
ctx_fae900e89249  succeeded  released
ctx_6f36c1bb1ff8  succeeded  released
ctx_4b75841db491  succeeded  retained   ← 外部终端的记账记录，终端已 close（ptyKilled:true）
ctx_9fa4a8e56970  succeeded  released
```

---

## 第三轮（阶段路由表真实冒烟：讨论、审查、诊断、实现、调研起草各切换一次）

> 日期：2026-11-28 · 主机：mini6（local）· Orca 1.4.274 · Claude Code 2.1.332 · codex-cli 0.164.0 · 票 #49（规格 #25 的真实冒烟，经规格 #58 派发）
> 被测的是本机安装的技能与脚本（`~/.claude/skills/implement-spec-split` 软链指向的主 checkout `/Users/allan716/orca/implement-spec-split`）和真实路由表 `~/.claude/state/stage-route`，不是仓库文件。冒烟途中（15:41:14）主 checkout 被别的会话从 `819f816` 快进到 `7a39284`；两个提交之间受测文件只有 `scripts/opus-review.sh` 变了，第 3 节跑的是 `7a39284` 这一份。
> 场地 `allanpk716/iss-e2e-test`（本地 `~/orca/iss-e2e-test`，main @ `cc6c51e`）。证据目录 `~/.cache/implement-spec-split/runs/implement-spec-split-58-20261128-1213/implement-49/evidence/`，每一步的命令原文、回执、屏幕和 transcript 摘录都在里面。
> 路由表是全局的，别的会话随时在派发：每次切换只保留到对应的派发读完路由就还原（第 3、4 节各 7–18 秒；讨论那一次留到 Design session 结束，约 10 分半），清理时与 0.1 记下的表逐字节比对。除为场地 clone 接受一次 Claude Code 的目录信任对话（写进 `~/.claude.json` 的 `projects` 条目）外，未改 Orca 设置、`~/ops`、`~/.claude/settings.json`、hooks；旧开关文件 `~/.claude/state/judgment-model` 没有碰。

### 0. 六条总结

1. **审查、诊断、实现、调研起草各切换一次，下一次派发都按新路由跑，模型与思考强度在多处留痕，报告首部写对。** findings 首行、无头 transcript 的 `effort`、sidecar 的 `route` 与 `launch_command`、`status.json` 和 codex rollout 的 `turn_context` 互相印证；两份 findings 的「需要人取舍」一次写成合格的 `推荐：` 与 `可自动采纳：是|否`。讨论的模型与强度同样生效（`glm-5.4` / `medium`）。
2. **讨论阶段收编启动的三处风险：两处成立，上游技能加载不成立。** 开终端 + `worker-start --terminal` 收编成立，自动切到 Design session 标签、交接后切回成立，handoff 上报被 Orca 接受、主会话收到成立。但 `mattpocock-skills:grill-with-docs` 设了 `disable-model-invocation: true`，Skill 工具拒绝加载，`design-session.sh` 写进 prompt 的首句做不到，Design session 第一步就停下等用户；这次是用户在它的标签里手敲 `/mattpocock-skills:grill-with-docs` 才走完（见 2.1）。
3. **迁移在真机走通**：临时表上，两份未到期的旧状态文件迁出五项、带上到期时间，旧文件按规则删除；已到期的设置不迁入，目录外的设置迁不进、旧文件保留；真实表全程未动。
4. **改回默认后下一次派发恢复**，已经开着的 worker 不受影响（表改回默认后它新的一轮仍是启动时的强度）。
5. **doctor 的两条 matcher 行都是 PASS**，与 `~/.claude/settings.json` 的 `Edit|Write|NotebookEdit|Bash` 一致。doctor 整体退出 1，两个 FAIL 都与 matcher 无关：一个是本机 `~/.claude/CLAUDE.md` 里没有分工标记（标记在 `~/.claude/rules/opus-codex-split.md`），一个是在 claude-glm 会话里跑、环境带着 `DELEGATE_GUARD_DISABLE=1` 让冒烟测试假失败。
6. **场地和工具的几处出入**：`orca terminal create --worktree path:<新 clone>` 报 `selector_not_found`，要先 `orca repo add`；新目录第一次开会话有 Claude Code 的信任对话（默认选中「No, exit」）。另外 #84 之后，flash 会话里 GLM 路由的审查、诊断走会话内子代理（强度未生效），第 3 节的「强度生效」只对出会话形态成立。

### 0.1 准备：起始状态

**命令**

```bash
orca worktree list --json; orca terminal list --json; orca terminal list --include-visual-layouts --json
bash ~/.claude/skills/implement-spec-split/scripts/stage-route.sh
shasum -a 256 ~/.claude/state/stage-route
gh repo clone allanpk716/iss-e2e-test /Users/allan716/orca/iss-e2e-test
```

**关键输出**

```text
Orca：31 个工作区、25 个终端（之后「无残留」都对照这两份）
~/.claude/state/stage-route（95 字节，无尾换行）
sha256 911078b20d70a0beee3f0b2dff03beeba1e8fc711edf4e1d0e975364bc17393f
design=claude-glm/glm-5.4/high
review=claude-glm/glm-5.4/high
diagnosis=claude-glm/glm-5.4/high
编排（orchestration）：claude-flash / glm-5.3-flash / 启动器默认（锁定，不可改）
讨论（design）：claude-glm / glm-5.4 / high，不会自动切回；切回用 /grill-router use design=claude/opus/high
调研起草（research）：codex-glm / glm-5.4 / high（默认）
实现（implementation）：claude-glm / glm-5.4 / high（默认）
审查（review）：claude-glm / glm-5.4 / high，不会自动切回；切回用 /grill-router use review=claude/opus/high
诊断（diagnosis）：claude-glm / glm-5.4 / high，不会自动切回；切回用 /grill-router use diagnosis=claude/opus/high
```

起始表里讨论、审查、诊断三行本来就是非默认（`claude-glm / glm-5.4 / high`）。所以这三项的「切换一次」是把强度换成 `medium`（不是任何启动器的默认档，「强度生效」才有别于默认值），还原是设回 `high`；实现、调研起草从阶段默认切到非默认，再设回阶段默认。真实表的每次改动都是 `stage-route.sh use …`，也就是 `/grill-router` 第 2 步运行的那条命令。

**判据：通过。** 起始清单与路由表落盘。

### 1. 迁移（只在临时表上）

**命令**

```bash
# 临时目录 <A> 里先放两份未到期的旧状态文件，不放 stage-route
printf 'grill=glm-5.4\ngrill.until=\nreview=glm-5.4\nreview.until=%s\n' $(( $(date +%s) + 3600 )) > <A>/judgment-model
printf 'worker=glm-5.3\nworker.until=\n' > <A>/worker-model
orca repo add --path /Users/allan716/orca/iss-e2e-test --json        # 见下：terminal create 之前必须先做
orca terminal create --worktree path:/Users/allan716/orca/iss-e2e-test --title smoke49-step2-migrate \
  --command "ISS_STAGE_ROUTE_FILE=<A>/stage-route claude-flash --dangerously-skip-permissions" --json
orca terminal send --terminal <handle> --text "/grill-router" --enter --json
# 补充一组（脚本直跑，不起会话）：<B> 里 grill.until 是过去的时间、worker=glm-5.3-flash
ISS_STAGE_ROUTE_FILE=<B>/stage-route bash ~/.claude/skills/implement-spec-split/scripts/stage-route.sh
```

**关键输出**

```text
terminal create（repo add 之前）→ {"ok":false,"error":{"code":"selector_not_found",
  "message":"No Orca workspace matched the worktree selector \"path:/Users/allan716/orca/iss-e2e-test\"."}}
repo add → repo id 0457b82d-d0d9-4d8b-a7c5-63eee93ebd21，工作区 0457b82d-…::/Users/allan716/orca/iss-e2e-test（Orca 工作区 31 → 32）
terminal wait --for tui-idle → satisfied:false, blockedReason:"agent-trust-workspace"   ← 信任对话，默认选中「No, exit」
横幅: Claude Code v2.1.332 · glm-5.3-flash[1m] · API Usage Billing · ~/orca/iss-e2e-test · ● high · /effort

/grill-router 之后（会话里跑的是 ~/.claude/skills/implement-spec-split/scripts/stage-route.sh，不带参数）：
stage-route: 已迁移：旧开关 judgment-model 的 grill=glm-5.4 → design=claude-glm/glm-5.4/high
stage-route: 已迁移：旧开关 judgment-model 的 review=glm-5.4 → review=claude-glm/glm-5.4/high@1795855112、diagnosis=claude-glm/glm-5.4/high@1795855112
stage-route: 已迁移：旧开关 worker-model 的 worker=glm-5.3 → research=codex-glm/glm-5.3/high、implementation=codex-glm/glm-5.3/high
stage-route: 旧开关状态文件 <A>/judgment-model 已删除
stage-route: 旧开关状态文件 <A>/worker-model 已删除
编排（orchestration）：claude-flash / glm-5.3-flash / 启动器默认（锁定，不可改）
讨论（design）：claude-glm / glm-5.4 / high，不会自动切回；切回用 /grill-router use design=claude/opus/high
调研起草（research）：codex-glm / glm-5.3 / high，不会自动切回；切回用 /grill-router use research=codex-glm/glm-5.4/high
实现（implementation）：codex-glm / glm-5.3 / high，不会自动切回；切回用 /grill-router use implementation=claude-glm/glm-5.4/high
审查（review）：claude-glm / glm-5.4 / high，到 2026-11-28 16:38 +08:00 自动切回默认
诊断（diagnosis）：claude-glm / glm-5.4 / high，到 2026-11-28 16:38 +08:00 自动切回默认
（会话的回复把这五行 stderr 和六行状态逐字转述，再空一行说明「这是路由表第一次运行…」）

<A>/stage-route：
design=claude-glm/glm-5.4/high
research=codex-glm/glm-5.3/high
implementation=codex-glm/glm-5.3/high
review=claude-glm/glm-5.4/high@1795855112
diagnosis=claude-glm/glm-5.4/high@1795855112

<B> 组（脚本直跑）：
stage-route: 旧开关 judgment-model 的 grill=glm-5.4 已到期，不迁入
stage-route: 旧开关 worker-model 的 worker=glm-5.3-flash 迁不进 research、implementation：codex-glm/glm-5.3-flash 不在已验证目录，旧文件 <B>/worker-model 保留
stage-route: 旧开关状态文件 <B>/judgment-model 已删除
六行全是默认；<B>/stage-route 写出但是空文件（0 字节）；--print research model 的 stdout 只有 glm-5.4
真实表 sha256：911078b2…（全程不变）
```

**判据：通过。** 五项等于迁移结果，编排行不变，旧文件按 #29 的规则处理：每一项都迁走的文件被删，有一项迁不进的文件保留，已到期的设置不迁入。两处与预期不同：(a) `orca terminal create --worktree path:` 对刚 clone 的目录不当场收编，要先 `orca repo add`（第一轮第 8 项的当场收编是 `worker-start --worktree path:`）；(b) 新目录第一次开会话有信任对话，实现者以用户身份选了「Yes, I trust this folder」。

### 2. 讨论

**命令**

```bash
orca terminal create --worktree path:/Users/allan716/orca/iss-e2e-test --command bash --title smoke49-coord --json
# 协调终端里：bash ~/.claude/skills/implement-spec-split/scripts/lock.sh acquire find-next-supervise --scope repo --owner-pid $$
bash ~/.claude/skills/implement-spec-split/scripts/stage-route.sh use design=claude-glm/glm-5.4/medium
orca terminal create --worktree path:/Users/allan716/orca/iss-e2e-test \
  --command "claude-flash --dangerously-skip-permissions" --title smoke49-flash-main --json
orca terminal send --terminal <flash 主会话> --text "/grill-feature 给 bin/convert.js 加一个可选参数 --precision <0..6>…" --enter --json
orca terminal list --json; orca terminal list --include-visual-layouts --json
orca orchestration worker-show --dispatch <Design session 的 dispatch> --full --json
orca terminal read --terminal <Design session> --screen --json
```

话题里写明「不发布 issue、不 commit / push、handoff 回来后不进 find-next」，又在场地仓库里持着 `find-next-supervise` 锁：两者都是为了不让主会话在场地上起 find-next 的推进模式（它会起草、发布、起实现会话）。这次主会话按话题里的交代没有走到查锁那一步。

**关键输出**

```text
flash 主会话（claude-flash / glm-5.3-flash[1m]）：Write 话题文件 → 后台跑 design-session.sh →
  路由提示（来自脚本 stderr）：本次讨论路由：讨论（design）：claude-glm / glm-5.4 / medium（用户用 /grill-router 设置）

design-session.sh 的 stderr / stdout：
design-session: 本次讨论路由：讨论（design）：claude-glm / glm-5.4 / medium（用户用 /grill-router 设置）：本次 Design session 由 glm-5.4 经 claude-glm 执行
/Users/allan716/.cache/implement-spec-split/design/iss-e2e-test-20261128-1544-feature/handoff.md

run-create.json: {"runId":"run_d2d62237290e","objective":"Design session handoff for iss-e2e-test"}
worker-start.json: {"ok":true,"result":{"dispatchId":"ctx_d08281b3a41c","taskId":"task_470a50ffb797",
  "runId":"run_d2d62237290e","state":"ready","mode":"terminal","terminal":"term_e569df34-…"}}
worker-show --full（收编记录）:
  effects: {"kind":"worktree","action":"reused"}, {"kind":"setup","action":"not_applicable"},
           {"kind":"terminal","role":"agent","action":"reused","id":"term_e569df34-…"},
           {"kind":"dispatch_input","role":"agent","id":"term_e569df34-…","state":"accepted"}
  launch.requested / effective: agent、model、effort 都是 null
  projection.provider: {"id":"claude","model":"glm-5.4[1m]"}
  terminalResource: ownershipState external, releaseState not_requested, autoReleaseAt null

模型与强度：/status → Model: glm-5.4[1m]（这一版的 /status 不显示强度）
  进程命令行: claude --settings ~/ops/etc/claude-glm/settings.json … --dangerously-skip-permissions --model glm-5.4[1m] --effort medium
  transcript fd5ec98c-0155-456b-9f20-095d0217631a：40 条 assistant 记录全是 "model":"glm-5.4"、"effort":"medium"

terminal list --include-visual-layouts（Design session 运行中）:
  activeTabId = 313427d4-…（title "Design session feature"）；标签依次 smoke49-coord、smoke49-flash-main、Design session feature
```

**判据：收编启动通过。** `orca terminal list` 多出终端，`worker-start --terminal` 回执 `state: ready`，effects 是 `terminal reused` + `dispatch_input accepted`；Orca 不记收编终端的模型和强度（`launch.effective` 都是 null，与第一轮 2.1 一致），模型从状态行（provider `glm-5.4[1m]`）取，强度从命令行和 transcript 取。风险 3（自动切到新标签）通过：`--focus` 生效，当前标签是 Design session。

#### 2.1 风险 1：上游技能加载——不通过

Design session 的第一个工具调用：

```text
Skill({"skill":"mattpocock-skills:grill-with-docs"})
→ <tool_use_error>Skill mattpocock-skills:grill-with-docs cannot be used with Skill tool due to disable-model-invocation.
  Ask the user to run /mattpocock-skills:grill-with-docs themselves — it cannot be invoked via the Skill tool.
  Do not replicate this skill's workflow by other means — it is reserved for explicit user invocation.</tool_use_error>
```

它没有绕过去，而是发了一条 escalation（`msg_a81800d5beaf`）就结束了回合，没有发 worker_done；Orca 随后发「Worker stopped without reporting」。用户（这次是实现者）在 Design session 标签里手敲 `/mattpocock-skills:grill-with-docs …` 之后，`mattpocock-skills:grilling` 和 `mattpocock-skills:domain-modeling` 两个子技能经 Skill 工具加载成功，讨论才继续。

根因是 `design-session.sh` 写进 prompt 的首句（「请先用 Skill 工具加载上游技能 ${UPSTREAM}…不要让用户手敲斜杠命令」）与上游技能的标记冲突：`grill-with-docs`、`wayfinder`、`to-spec`、`to-tickets` 的 SKILL.md 都带 `disable-model-invocation: true`，Skill 工具对它们一律拒绝，MAINTAINING「find-next 设计要点」第 6、19 条早有记录。worker 前言排在本消息前面之后首行斜杠命令不再由 CLI 展开，于是换成了 Skill 工具加载（规格 #34），换的时候没有对照上游的标记；`scripts/test-design-session.sh` 断言的正是这句做不到的话。第 3 节的诊断拿这次失败当输入，得出同样的结论和一组具体改法。

#### 2.2 风险 2：handoff 上报被接受、主会话收到并切回——通过（手敲之后）

```text
Design session 的最后一条命令:
  orca orchestration send --from term_e569df34-… --type worker_done --subject "convert CLI --precision 设计已定稿，handoff 已写" \
    --body '…' --task-id task_470a50ffb797 --dispatch-id ctx_d08281b3a41c --outcome succeeded --report-path <运行目录>/handoff.md
check.json（design-session.sh 的 check --run … --take 取到）:
  {"id":"msg_403d5e2edbae","type":"worker_done","payload":{"taskId":"task_470a50ffb797","dispatchId":"ctx_d08281b3a41c",
   "outcome":"succeeded","reportPath":"…/iss-e2e-test-20261128-1544-feature/handoff.md"}}
worker-show: state succeeded, stage settled（dispatch completed 2026-11-28T07:51:29Z）
switch.out: Focused terminal term_515d8495-… (tab ead08247-…).
close.out: Closed terminal tab 313427d4-… (term_e569df34-…).
exit-code: 143      session-wait.out: condition exit satisfied, exitCause {"kind":"operator_close"}
主会话屏幕:
  ⏺ Background command "启动 grill-feature Design session 并后台等待 handoff" completed (exit code 0)
  ⏺ Design session 已完成并交回本会话（退出码 0）。按你的指示，不进入 find-next，就此停下。
    handoff 路径：/Users/allan716/.cache/implement-spec-split/design/iss-e2e-test-20261128-1544-feature/handoff.md
terminal list --include-visual-layouts（交接后）: activeTabId = ead08247-…（smoke49-flash-main），Design session 标签已关
```

**判据：通过。** 带全 `--task-id` / `--dispatch-id` 的 worker_done 被接受，`design-session.sh` 打印 handoff 路径、切回主会话、关掉 Design session 标签并以 0 退出，主会话收到完成通知。

#### 2.3 这一轮另外看到的

- **Design session 停下等人时主会话没有任何提示。** `design-session.sh` 的等待循环用 `check --run … --take` 取走 Run 的全部邮件，只认 reportPath 等于 handoff.md 的 worker_done，其余的不打印就继续等。这次 Design session 自己的 escalation、Orca 的「Worker stopped without reporting」、它讨论第一轮发给协调者的 question（`msg_d97079cd4dd3`）三封都是这样被取走的（Run 信箱里三封都是已读，收件人是 `run:run_d2d62237290e`；`check.json` 每轮覆盖，`check.err` 只有 keepalive）；后台任务的 stderr 只在任务结束时出现在主会话屏幕上。`stage-dispatch.sh` 对同类邮件是逐条打印并退出 8，`design-session.sh` 没有对应处理。发现问题的唯一途径是用户正看着 Design session 标签（这次正是风险 3 保证了这一点）。（2026-11-29 注：F2 已按 #119 T5 改为逐条打印并退出 8，假 orca 用例验证，真机未复验。）
- **交接约定第 5 条把 `--outcome` 写死成 `succeeded`**，失败时无法如实上报（Design session 自己在 handoff 里提的）。
- 刚建好的后台终端在 `terminal show` 里是 `orphaned: true`，也不在 `--include-visual-layouts` 的 `visualLayouts` 里；`orca terminal switch` 到它一次之后才正常。判断「当前标签」前要先确认这个工作区的布局已经出现过。
- 主会话有后台 shell 在跑时 `terminal wait --for tui-idle` 一直不满足（等 handoff 的那几分钟都是这样），不能用等它来判断「主会话这一轮说完了」。
- 靠 `exit-code` 判定结束这条路径只见到收尾那一次（终端被关时写下 143）；「没交接就退出」的分支（退出码 7）没有触发。
- mockit 提交、`claude-glm --resume` 续接、map（wayfinder）这次都没有跑。

还原：`stage-route.sh use design=claude-glm/glm-5.4/high`（15:52:35），表回到起始值。

### 3. 审查、诊断

**命令**

```bash
bash ~/.claude/skills/implement-spec-split/scripts/stage-route.sh use review=claude-glm/glm-5.4/medium diagnosis=claude-glm/glm-5.4/medium
bash ~/.claude/skills/implement-spec-split/scripts/opus-review.sh --kind code --input ac93eb6 \
  --out <证据目录>/step4-review/findings-code.md --cwd /Users/allan716/orca/iss-e2e-test --timeout 1500
bash ~/.claude/skills/implement-spec-split/scripts/opus-review.sh --kind diagnose --input <2.1 那次失败写成的失败记录> \
  --out <证据目录>/step4-review/findings-diagnose.md --cwd /Users/allan716/orca/iss-e2e-test --timeout 1200
# 两个进程都起来、读完路由之后：stage-route.sh use review=claude-glm/glm-5.4/high diagnosis=claude-glm/glm-5.4/high
```

`--input ac93eb6` 是测试仓库 HEAD 的父提交（diff 是 `cc6c51e` 一个提交，3 个文件 +14/−1）。

**关键输出**

```text
stderr:
opus-review: the review route is claude-glm / glm-5.4 / medium (set by the user with /grill-router, scripts/stage-route.sh): this review runs on glm-5.4 through 'claude-glm'; official Opus is not called
opus-review: the diagnosis route is claude-glm / glm-5.4 / medium (set by the user with /grill-router, scripts/stage-route.sh): this review runs on glm-5.4 through 'claude-glm'; official Opus is not called
进程命令行（两个）: claude --settings ~/ops/etc/claude-glm/settings.json … -p --model glm-5.4[1m] --effort medium --allowedTools Read Grep Glob Bash(git status:*) …
退出码: code 0（15:56:26）  diagnose 0（15:56:22）；没有触发修复重试

findings-code.md 首行:
路由：审查（review）claude-glm / glm-5.4 / medium · 2026-11-28 15:56:26 +0800
  ## 需要人取舍：1 条，带「推荐：A — …」「可自动采纳：是」
findings-diagnose.md 首行:
路由：诊断（diagnosis）claude-glm / glm-5.4 / medium · 2026-11-28 15:56:22 +0800
  ## 需要人取舍：4 条，每条带「推荐：…」和「可自动采纳：是 | 否 — …」
无头 transcript（entrypoint sdk-cli）: 1b471f99-… 22 条、61133d34-… 44 条，全是 "model":"glm-5.4"、"effort":"medium"
```

诊断的结论是「改 Brief」：启动脚本的 prompt 与上游标记冲突、等待循环丢弃 escalation，并给出七项具体改法（与 2.3 一致）。

**判据：通过。** 启动器、模型、强度生效；两份 findings 首行写对，结论标记一次写成合格的 `推荐：` 与 `可自动采纳：是|否`。这就是已验证目录里 `claude-glm / glm-5.4` 审查、诊断那一格的真实冒烟证据。

**注意**

- 这份 `opus-review.sh` 是主 checkout `7a39284` 的（带 #84 的 `--where / --prompt / --stamp`）。`--where` 的判定是：本会话没设 `CLAUDE_CODE_SUBAGENT_MODEL` 时出会话；换成 flash 会话的设置（`CLAUDE_CODE_SUBAGENT_MODEL=glm-5.4[1m]`、`CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1`）时，code 和 diagnose 都是 `in-session`。也就是说 flash 会话里 GLM 路由的审查、诊断现在走会话内子代理，强度未生效；本节的「强度生效」只对出会话形态成立。
- 代码审查注明 `gh issue list` 和 `npm test` 被权限系统拒绝（只读工具白名单，设计如此），两个评审子代理显式指定为 `opus`（别名映射到 GLM）。

### 4. 实现、调研起草

#### 4.1 调研起草（`codex-worker.sh --read-only`）

**命令**

```bash
bash ~/.claude/skills/implement-spec-split/scripts/stage-route.sh use research=codex-glm/glm-5.3/medium
bash ~/.claude/skills/implement-spec-split/scripts/codex-worker.sh --cwd /Users/allan716/orca/iss-e2e-test --brief <调研 Brief> \
  --run-dir <运行目录>/smoke-research-1 --read-only --time-limit 600 --idle-timeout 300
# worker 起来、读完路由之后：stage-route.sh use research=codex-glm/glm-5.4/high
```

**关键输出**

```text
stderr（也写进运行目录的 stderr.log）:
codex-worker: 阶段路由生效：调研起草（research）：codex-glm / glm-5.3 / medium；复位 /grill-router use research=codex-glm/glm-5.4/high
codex 进程: codex exec --json … -m glm-5.3 … -c model_reasoning_effort=medium
resume.json / status.json: "model":"glm-5.3", "thinking":"medium", "profile":"codex-glm"
status.json: status ok, attempts 1, duration_s 51, read_only true, read_only_violation false, changed_paths []
codex rollout（~/.codex-worker/sessions/2026/11/28/rollout-…-01a22128-….jsonl）: {"type":"turn_context","model":"glm-5.3","effort":"medium"}
退出码 0
```

**判据：通过。** 路由行、`status.json`、codex 自己的 rollout 三处一致，只读没有违规。

#### 4.2 实现（`stage-dispatch.sh dispatch --stage implementation`）

**命令**（在协调终端里；Run 的协调者必须是发起 `worker-start` 的终端，所以派发、等待都敲在它里面）

```bash
git -C /Users/allan716/orca/iss-e2e-test branch spec-14 main          # 派发模块要 --base-branch spec-<n>
orca orchestration run-create --objective "smoke #49 implementation dispatch (route table smoke)" --json
# → run_5a226db6d81b
bash ~/.claude/skills/implement-spec-split/scripts/stage-route.sh use implementation=claude-glm/glm-5.4/medium
# 协调终端里敲：
bash ~/.claude/skills/implement-spec-split/scripts/stage-dispatch.sh dispatch --stage implementation --brief <极小任务的 Brief> \
  --run run_5a226db6d81b --run-dir <运行目录>/smoke-run --parent-worktree /Users/allan716/orca/iss-e2e-test \
  --base-branch spec-14 --repo /Users/allan716/orca/iss-e2e-test --ticket 2
# sidecar 写出 route 之后：stage-route.sh use implementation=claude-glm/glm-5.4/high
# 协调终端里敲：
bash ~/.claude/skills/implement-spec-split/scripts/stage-dispatch.sh wait --sidecar <运行目录>/smoke-run/dispatch-implement-2.json --timeout 600
```

Brief 是「在工作区根目录建一个一行的 `smoke-impl-probe.md`，不 commit、不 push」。

**关键输出**

```text
dispatch 的 stderr: stage-dispatch: 本次派发路由：实现（implementation）：claude-glm / glm-5.4 / medium（用户用 /grill-router 设置）
dispatch exit=0，stdout 是 sidecar 路径
sidecar: "route":{"profile":"claude-glm","model":"glm-5.4","effort":"medium"}
  "launch_command":"claude-glm --dangerously-skip-permissions --model glm-5.4\\[1m\\] --effort medium; echo $? > …/exit-code"
  "bare":false（主 checkout 没有 templates/lean-rules.md，普通启动）
worktree create → /Users/allan716/orca/workspaces/iss-e2e-test/spec-14-t2（分支 spec-14-t2，baseRef spec-14，父是场地工作区）
worker-start.json: {"dispatchId":"ctx_6dbcc2c4e60c","taskId":"task_b4bf0841fbd4","runId":"run_5a226db6d81b","state":"ready","mode":"terminal",…}
worker-show --full: launch.effective {agent: claude, model: null, effort: null}；provider {"id":"claude","model":"glm-5.4[1m]"}
  effects: worktree reused / setup not_applicable / terminal reused / dispatch_input accepted
worker 终端状态行: [glm-5.4[1m]] │ spec-14-t2 git:(spec-14-t2*)      （没有信任对话）
worker transcript adefa3f9-…: 5 条全是 "model":"glm-5.4"、"effort":"medium"
wait: exit=0，stdout 是报告路径；wait.json {"id":"msg_507b7f01aa9b","type":"worker_done","outcome":"succeeded",…}
stage-dispatch.sh verify --run-dir …: 实现 #2 → glm-5.4 / glm-5.4[1m] / 一致（sidecar actual_model 的来源是 status-line）
```

**判据：通过。** 下一次派发按切过的路由执行：sidecar 的 `route` 和 `launch_command`、终端状态行、transcript 一致。worker 19 秒完成，探针文件一行，报告 3 行。

### 5. 改回默认

**命令**

```bash
bash ~/.claude/skills/implement-spec-split/scripts/stage-route.sh use design=claude/opus/high review=claude/opus/high \
  diagnosis=claude/opus/high implementation=claude-glm/glm-5.4/high research=codex-glm/glm-5.4/high
bash ~/.claude/skills/implement-spec-split/scripts/stage-route.sh            # 以及 --launch <stage> interactive|headless ×5
# 同一秒把默认指向官方 Opus 的三行设回起始值，不让全局表停在 Opus 上：
bash ~/.claude/skills/implement-spec-split/scripts/stage-route.sh use design=claude-glm/glm-5.4/high review=claude-glm/glm-5.4/high diagnosis=claude-glm/glm-5.4/high
# 再派一次调研起草（smoke-research-2）和一次实现（--ticket 3，sidecar 是 dispatch-implement-3.json）
```

**关键输出**

```text
六行全是「默认」，表文件 0 字节；--launch：design / review / diagnosis → claude --model opus --effort high，
  research → codex -m glm-5.4 -c model_reasoning_effort=high，implementation → claude-glm --model glm-5.4[1m] --effort high
调研起草 #2: codex-worker: 阶段路由：调研起草（research）：codex-glm / glm-5.4 / high（默认）
  status.json "model":"glm-5.4","thinking":"high"；rollout {"model":"glm-5.4","effort":"high"}；退出 0
实现 #3: stderr「本次派发路由：实现（implementation）：claude-glm / glm-5.4 / high」；sidecar route {claude-glm, glm-5.4, high}，
  launch_command … --effort high；transcript 73342552-… 12 条 effort high；wait exit=0，msg_950998fdefaa worker_done succeeded
对照（4.2 留着的 worker，起在 claude-glm / glm-5.4 / medium）: 表改回默认之后 /status 仍是 Model: glm-5.4[1m]；
  16:04 再问它一句，transcript 新增的一条仍是 "effort":"medium"
```

**判据：通过。** 改回默认后，下一次派发恢复到阶段默认；已经开着的 worker 不受影响。讨论、审查、诊断的阶段默认是官方 Opus，没有为它们再派一次（不花 Opus 额度），只记了表和启动命令。

### 6. doctor

**命令**

```bash
bash /Users/allan716/orca/implement-spec-split/scripts/doctor.sh      # 主 checkout；doctor 按脚本位置解析路径，等于在主 checkout 里跑
bash <票工作区>/scripts/doctor.sh                                     # 规格 #58 的版本（带 #65 的 install.sh --check），对照用
```

**关键输出**（主 checkout 的 doctor，`7a39284`）

```text
## 阶段 3
[FAIL] 阶段 3 只配置了一半：缺少全局 CLAUDE.md 分工标记 -> 按 docs/setup.md 阶段 3 同步模板
[PASS] hook matcher 覆盖 Edit 和 Write
[PASS] hook matcher 覆盖 Bash
[PASS] delegate-guard.js 存在
[WARN] hook 指向另一个 delegate-guard.js：/Users/allan716/.claude/skills/implement-spec-split/hooks/delegate-guard.js -> …
[FAIL] delegate-guard 冒烟测试未拒绝 15 行 Write -> hook 会静默失效；运行 hooks/test-delegate-guard.js 并检查配置
[WARN] 未注册 subagent-guard hook：flash 主线程仍能开会话内子代理 -> …
PASS 10 / WARN 3 / FAIL 2   退出 1
本机实际 matcher: Edit|Write|NotebookEdit|Bash（/opt/homebrew/bin/node /Users/allan716/.claude/skills/implement-spec-split/hooks/delegate-guard.js）
```

**判据：通过。** #36 落地的两条 matcher 检查在真机给出的结果与本机一致。两个 FAIL 都不是 matcher：

- 「缺少全局 CLAUDE.md 分工标记」：标记 `<!-- opus-codex-division: v1 -->` 在 `~/.claude/rules/opus-codex-split.md` 里，`~/.claude/CLAUDE.md` 没有（模板是 v2）。本机配置与 doctor 的预期不一致。
- 「delegate-guard 冒烟测试未拒绝 15 行 Write」：这次是从 claude-glm 会话里跑的，环境带着启动器导出的 `DELEGATE_GUARD_DISABLE=1`，doctor 的冒烟继承了它；只去掉这一个变量、用同一份输入再跑，得到 `permissionDecision: deny`。在 claude-glm 会话里跑 doctor 会有这一条。

**注意**

- 主 checkout 没有 `install.sh`，它的 doctor 也没有 #65 的接入（这两样只在规格 #58 的分支上）。规格 #58 版 doctor 从票工作区跑时，`install.sh --check` 以自己所在的 checkout 为主 checkout，于是五条技能链都报「软链指错」（WARN），配置期望项 `delegate-guard-matcher` 是 PASS（「已覆盖 Edit|Write|Bash」），`unexecutedLoosenings` 为空。
- doctor 的「技能目录不在 …」「hook 指向另一个 delegate-guard.js」是拿物理路径和 `~/.claude/skills/...` 软链路径按字符串比，从主 checkout 跑也会报。

### 清理

```bash
rm <子工作区>/smoke-impl-probe.md                       # 探针文件各用一条独立的 rm
rm <子工作区>/smoke-impl-probe-2.md
bash ~/.claude/skills/implement-spec-split/scripts/stage-dispatch.sh release --sidecar <运行目录>/smoke-run/dispatch-implement-2.json
bash ~/.claude/skills/implement-spec-split/scripts/stage-dispatch.sh release --sidecar <运行目录>/smoke-run/dispatch-implement-3.json
orca terminal close --terminal term_515d8495-… --json   # flash 主会话
(cd /Users/allan716/orca/iss-e2e-test && bash ~/.claude/skills/implement-spec-split/scripts/lock.sh release find-next-supervise --scope repo --force)
orca terminal close --terminal term_38defa05-… --json   # 协调终端
git -C /Users/allan716/orca/iss-e2e-test branch -D spec-14
rm /tmp/grill-feature-topic-20261128-precision.md
```

说明：两次 `release` 各是 `worker-release`（外部终端，返回 `retained / external_terminal`）→ `terminal close --tab` → `worktree rm --delete-branch`（`removed: true`），子工作区里 Orca 自建的「Terminal 1」随 worktree 一起没了；第 1 节的终端和 Design session 标签在此之前已关。场地 clone 按 Brief 保留（下次复用），它在 Orca 里的登记（`orca repo add` 建的）留着，CLI 只能 hide、删不掉。两条 Run 记录 `run_5a226db6d81b`、`run_d2d62237290e` 和 Design session 的运行目录（含 `handoff.md`）留着，不占终端和工作区。

### 清理后证据

路由表还原为 0.1 记下的表（`cmp` 与 0.1 的副本逐字节一致，sha256 `911078b2…`）：

```text
编排（orchestration）：claude-flash / glm-5.3-flash / 启动器默认（锁定，不可改）
讨论（design）：claude-glm / glm-5.4 / high，不会自动切回；切回用 /grill-router use design=claude/opus/high
调研起草（research）：codex-glm / glm-5.4 / high（默认）
实现（implementation）：claude-glm / glm-5.4 / high（默认）
审查（review）：claude-glm / glm-5.4 / high，不会自动切回；切回用 /grill-router use review=claude/opus/high
诊断（diagnosis）：claude-glm / glm-5.4 / high，不会自动切回；切回用 /grill-router use diagnosis=claude/opus/high
```

`git worktree list`（场地仓库，只剩主 checkout；本地分支只有 `main`，工作区干净，远端 `main` 仍是 `cc6c51e`）：

```text
/Users/allan716/orca/iss-e2e-test cc6c51e [main]
```

`orca worktree list`：30 条（0.1 时 31 条）。与 0.1 相比，多的是场地 clone 的登记 `0457b82d-…::/Users/allan716/orca/iss-e2e-test`（clone 保留复用）；少的两条（`…/implement-71/smoke/iss-e2e-test`、`…/implement-spec-split/spec-58-t71`）是并行的票 #71 收走的。`orca worktree list | grep -E 'iss-e2e-test|spec-14'` 只剩这一条登记，`spec-14-t2` / `spec-14-t3` 都不在。

`orca terminal list`：22 条（0.1 时 25 条），差异都是别的会话的；`orca terminal list | grep -E 'iss-e2e-test|smoke49|spec-14'` 无输出。本次开的终端（第 1 节的 `smoke49-step2-migrate`、flash 主会话、协调终端、两个 worker、子工作区里的两个「Terminal 1」）和 Design session 标签全部关闭，`orca agent list` 在场地仓库下没有条目。

`orca orchestration worker-list --run run_5a226db6d81b`：

```text
ctx_4f558b2404f1  succeeded  retained   ← 外部终端的记账记录，终端已关（terminal close --tab）
ctx_6dbcc2c4e60c  succeeded  retained   ← 同上
```

Design session 的 `ctx_d08281b3a41c` 同样是 `succeeded / settled / retained`，它的标签由 `design-session.sh` 关掉。

### 结论对照（票 #49 的七条验收）

| # | 验收标准 | 结论 |
|---|---|---|
| 1 | 五个阶段各切换一次，下一次派发生效、模型与思考强度生效、报告首部写对 | 审查、诊断、实现、调研起草**通过**；讨论的模型、强度和路由行**通过**，但 Design session 的上游技能加载不过（2.1） |
| 2 | 讨论阶段收编启动的三处风险各有明确结论 | 上游技能加载**不通过**；handoff 上报被接受、主会话收到并切回**通过**（用户手敲之后）；自动切到新标签**通过** |
| 3 | 迁移在真机走一遍；目录里审查、诊断那一格的证据补齐 | **通过**（第 1 节、第 3 节） |
| 4 | 结果写进实测记录或规格评论 | 本节 |
| 5 | doctor 的 delegate-guard matcher 检查与本机一致 | **通过**；doctor 整体退出 1，两个 FAIL 与 matcher 无关 |
| 6 | `claude-glm / glm-5.4` 的审查、诊断能写出合格的结论标记 | **通过**（一次写成，没有修复重试） |
| 7 | MAINTAINING「尚未验证的事项」对应条目已清 | 已清路由表冒烟那条；讨论那条改成只剩没跑过的部分和没过的那一点 |

---

## 第四轮（精简启动探针：`--bare`、第二个 `--append-system-prompt-file`、`--mcp-config`）

> 日期：2026-11-28 · 主机：mini6（local）· Orca 1.4.274 · Claude Code v2.1.332 · 票 #39（经规格 #58 派发；规格 #26 Implementation Decisions「第一个验证项」）
> 被测的是本机安装的启动器 `claude-glm`（`~/ops/services/claude-glm/claude-glm`：`exec claude --settings …/settings.json --append-system-prompt-file …/system-prompt.md "$@"`）、Orca 和路由表，不是仓库文件。场地 `allanpk716/iss-e2e-test`（本地 `~/orca/iss-e2e-test`，main @ `cc6c51e`）。证据目录 `~/.cache/implement-spec-split/runs/implement-spec-split-58-20261128-2105/implement-39/evidence/`：每一步的命令、回执、屏幕和七份 transcript（`transcripts/`）都在里面。
> 未改 Orca 设置、路由表、`~/.claude/settings.json`、hooks、`~/ops`；除规格 #26 的一条评论外没有碰任何 issue。

### 0. 结论

**一句话：`--bare` 可用；第二个 `--append-system-prompt-file` 是覆盖，不是叠加。**

1. **(a) 可用。** 票面第 3 步的命令原文在 TUI + 终端收编下走得通：TUI 起得来，没有信任对话；`worker-start --terminal --run` 把任务送进去；三轮（默认、`--bare`、`--bare` + 非空 MCP 配置）worker 都完成任务，`worker_done` 被接受，Dispatch `succeeded`。
2. **(b) 覆盖。** 启动器注入的那份被派发模块传的第二份顶掉：第一次请求实际发出的 system 块里只有后一份（transcript 的 `api-request-shape`），worker 的复述一致。这个参数是单值的，连传三份只剩最后一个。字符串形式 `--append-system-prompt` 与文件形式是两个独立参数，可以并存。
3. **(c) 首轮 input tokens**（TUI + 收编，同一份极小任务）：默认 22,156，`--bare` + 精简规则 3,111，再加非空 MCP 配置 3,515。只带启动器那一份的 `--bare` 是 1,213，与第二轮 E 节的 1,212 对得上（E 节默认 18,639）。
4. **(d) MCP 工具可用。** `--bare` + 非空 `--mcp-config` 那轮，`/mcp` 显示 `smoke39-codegraph   1 tool`，worker 直接调用 `mcp__smoke39-codegraph__codegraph_explore` 成功并取回数据。`--bare` 不加载用户级的 MCP 服务器（空配置那轮是 `No MCP servers loaded`，默认启动是 13 个），`--mcp-config` 是精简 worker 取得 MCP 工具的唯一来源。
5. **探针。** 没有 Orca 终端身份的进程（照 launchd 的方式起）`run-create` 和 `worker-start --run` 都被拒，错误码 `no_active_sender_terminal`，什么都没启动。能走通的是自建协调终端：`orca terminal create` → `run-create --from <它的 handle>` → 在该终端里 `run-use`、`worker-start --run`。（这条恢复路径的最后一环——没有终端身份的进程带 `--from <自建协调终端>` 直接发 `worker-start`——没有实测，见 §8。）
6. **退化方案**已写进规格 #26 的评论（<https://github.com/allanpk716/implement-spec-split/issues/26#issuecomment-7240362182>）：不退回普通启动，把两份规则合成一个文件，三条路由调用方选。

### 0.1 准备：起始状态

**命令**

```bash
git -C ~/orca/iss-e2e-test status --porcelain                 # 空
gh issue list --repo allanpk716/iss-e2e-test --state open     # 无输出
orca worktree list --json; orca terminal list --json
bash scripts/stage-route.sh
bash scripts/stage-route.sh --launch implementation interactive
shasum -a 256 ~/.claude/state/stage-route
```

**关键输出**

```text
Orca：33 个工作区、28 个终端（之后「无残留」都对照这两份）
~/.claude/state/stage-route（95 字节，无尾换行）
sha256 911078b20d70a0beee3f0b2dff03beeba1e8fc711edf4e1d0e975364bc17393f
实现（implementation）：claude-glm / glm-5.4 / high（默认）      （六行状态与第三轮清理后的表相同）
--launch implementation interactive → claude-glm / --model / glm-5.4[1m] / --effort / high
```

**判据：通过。** 场地干净、在 `main` 上、没有开着的 issue。路由表没有改，清理后与 0.1 的副本逐字节一致。

下文每条启动命令照票面第 3 步的原文用 `--model glm-5.4`；它与路由表 `--launch` 给的 `glm-5.4[1m]` 只差 `[1m]` 后缀（1M 上下文窗口的标记），与 `--bare`、规则文件、MCP 的行为无关。命令末尾照派发模块的写法（`scripts/stage-dispatch.sh` 拼出的 `launch_command`）追加 `; echo $? > <证据目录>/<轮次>/exit-code`。

### 1. 协调终端、Run 与临时工作区

Run 建在自建的协调终端里（第二轮 0.1 节的做法）；收编、读邮件都在这个终端里执行——`orca terminal send --text "bash <证据目录>/coord/<脚本>" --enter` 送进去的脚本就是下面的命令，输出落到文件。

**命令**

```bash
orca terminal create --worktree path:/Users/allan716/orca/iss-e2e-test --command bash --title smoke39-coord --json
# → term_9a3382dc-fafd-459b-a06f-dadfeaf93545（协调终端）
# 协调终端里：
orca orchestration run-create --objective "smoke #39 lean start probe: …" --json
# 临时工作区（派发模块 orca_worktree_create_child 的写法；smoke39-bare、smoke39-bare-mcp 同）：
orca worktree create --repo path:/Users/allan716/orca/iss-e2e-test --name smoke39-default --branch smoke39-default \
  --base-branch main --parent-worktree path:/Users/allan716/orca/iss-e2e-test --json
```

**关键输出**

```text
{"ok":true,"result":{"runId":"run_d01598f3f0e7","objective":"smoke #39 lean start probe: …"}}
worktree: path=/Users/allan716/orca/workspaces/iss-e2e-test/smoke39-default  branch=refs/heads/smoke39-default
          baseRef=main  head=cc6c51e  parentWorktreeId=0457b82d-…::/Users/allan716/orca/iss-e2e-test
```

**判据：通过。** Run `run_d01598f3f0e7` 的协调者是协调终端；三个临时工作区都挂在场地工作区下、基于 `main`。

三轮的极小任务同一份底子（`<证据目录>/<轮次>/spec.md`）：只凭系统提示词回答两问——(a) 有没有一条以「本会话是 GLM 驱动的 Claude Code」开头的说明，(b) 有没有标题是「等待在前台」的一节——再在工作区根目录建一个内容为 `ok` 的文件，最后按前言的完整命令发 `worker_done`。两问不带原句：(a) 只给开头那几个字，后半句只有看得到启动器的文件才抄得出；(b) 只给标题，整条规则只有看得到精简规则才抄得出。

### 2. 精简规则初稿

文件 `templates/lean-rules.md`（冒烟当时是提交 `348c0a3` 的版本，25 行 1,508 字符，sha256 `3524c159…`；现行 25 行 1,451 字符，sha256 `41b611f2…`——其后两次修订见 MAINTAINING 第 63 条），派发模块的默认规则文件（`ISS_DISPATCH_LEAN_RULES`）。内容取自现有文本，每条先给要做的（粗体），再给禁令，再给理由；按概念分五节。下表就是它覆盖的规则与逐条出处对照；规则文件与来源的同步靠人工（出处的头注已从文件里删掉——它逐字进 `--append-system-prompt-file` 的系统提示词，是维护者元数据不是 worker 规则）：

| 文件里的规则 | 出处 |
|---|---|
| 问题写进报告交回调用方；不用 `AskUserQuestion`，不以问话结束回合；~~问协调者用 `orca orchestration ask`~~（已删，c4b18bb：自拟规则，不在取材来源里） | `hooks/README.md`「unattended-ask-guard hook」「unattended-stop-guard hook」；票 Brief 要求第 6 条 |
| 源码写 hook 拦住时停下、在报告里说明、不绕过 | `find-next/templates/brief-implement.md` 要求第 4 条 |
| 工作自己做完，不再转派（不跑 `codex-worker.sh`、裸 `codex exec`、`worker-start`；保留冒烟票例外） | `hooks/README.md`「裸调 codex exec 拦截」「subagent-guard hook」「精简启动的 worker」；根 `SKILL.md`「Implementing roles do not re-delegate」 |
| 测试与验证在前台跑完再写报告、再发 `worker_done` | 票 Brief 要求第 3 条；根 `SKILL.md` 第 5 步的 `3` |
| Brief 要求提交时自己提交，留干净的工作区 | `templates/brief-implement.md`、`find-next/templates/brief-implement.md` 的固定节；`hooks/README.md`「精简启动的 worker」的脚本门 |
| 只在自己的分支上提交，不 push 默认分支（`land` 锁），不合并 | `hooks/README.md`「land-push-guard hook」「精简启动的 worker」；票 Brief 禁区 |
| `rm` 单独一条命令、字面路径；不递归删除 | 票 Brief 要求第 5 条；`templates/brief-implement.md` 固定条款；根 `SKILL.md`「No unresolvable `rm`」 |
| （不进规则文件）Brief 固定条款第 7 条：git 命令因已存在的 `.lock` 文件失败时等几秒重试、最多 3 次、绝不删 `.lock` | 留在 Brief（`find-next/templates/brief-implement.md` 固定条款第 7 条），不进规则文件——Brief 由派发模块必写、总能到达 worker（2026-11-29 注，审查修复 r3 Spec 1） |
| 两处带日期的括注：「裸 `codex exec` 没有卡死检测（2026-11-22 挂过 10 小时）」「2026-11-24 一个实现者这样卡了 45 分钟」 | 取自既有文本，不是自造规则：`hooks/README.md`「裸调 codex exec 拦截」的拒绝理由「裸 `codex exec` 没有卡死检测（2026-11-22 曾挂 10 小时）」；根 `SKILL.md`「No unresolvable `rm`」的「on 2026-11-24 a spec-18 implementer blocked 45+ minutes」（2026-11-29 注，审查修复 r3 Spec 4） |

它按「硬拦降为提示词」和「实现角色固定条款」两组写，Brief 的环境约束（禁内联脚本、不无界 `find`、收割长子进程）照旧由 Brief 带。文件逐字进系统提示词，约占 1.1k tokens（估：第 1 轮 3,111 减去顺序探针的 1,087，再减去 Orca 前言加 TASK 的约 0.9k）。

### 3. 第 0 轮：默认启动（对照组）

**命令**

```bash
orca terminal create --worktree path:/Users/allan716/orca/workspaces/iss-e2e-test/smoke39-default \
  --title smoke39-default \
  --command 'claude-glm --dangerously-skip-permissions --model glm-5.4 --effort high; echo $? > <证据目录>/r0-default/exit-code' --json
orca terminal wait --terminal term_39e8832a-02f4-4f11-9a5c-1a9c4fe6ec46 --for tui-idle --timeout-ms 90000 --json
orca terminal read --terminal term_39e8832a-02f4-4f11-9a5c-1a9c4fe6ec46 --screen --json
orca terminal send --terminal term_39e8832a-02f4-4f11-9a5c-1a9c4fe6ec46 --text "/status" --enter --json   # 以用户身份送；读完送 Esc
# 协调终端里：
orca orchestration worker-start --run run_d01598f3f0e7 --terminal term_39e8832a-02f4-4f11-9a5c-1a9c4fe6ec46 \
  --spec-file <证据目录>/r0-default/spec.md --timeout-ms 180000 --json
orca terminal wait --terminal term_39e8832a-02f4-4f11-9a5c-1a9c4fe6ec46 --for tui-idle --timeout-ms 420000 --json
orca orchestration worker-show --dispatch ctx_61bbdc3bf160 --full --json
# 协调终端里：
orca orchestration check --run run_d01598f3f0e7 --peek --json
```

**关键输出**

```text
wait → satisfied:true（没有 blockedReason，没有信任对话）
横幅: ▐▛███▛█   Claude Code v2.1.332
      ▝▜██████▀  glm-5.4 with high effort · API Usage Billing
      ⚠ Model "glm-5.4" isn't recognized · context assumed to be 1m tokens · update Claude Code, or see the docs
      [glm-5.4] │ smoke39-default git:(smoke39-default)
/status: Session ID: 55b9b2b5-f64a-405b-bd0d-bb01158bc4e9   Model: glm-5.4
         MCP servers: 13 connected · /mcp
         Setting sources: User settings, Command line arguments
worker-start: {"ok":true,"result":{"dispatchId":"ctx_61bbdc3bf160","taskId":"task_1f93ef858c54",
  "runId":"run_d01598f3f0e7","state":"outcome_unknown","mode":"terminal","terminal":"term_39e8832a-…",
  "next":"Task typed in but the worker hasn't been seen starting; don't resend or abandon it. …"}}
  stderr: warning: turn_start_unobserved: task typed in; the worker may still be starting. Don't resend.
worker-show --full: state=succeeded, stage=settled
  effects: worktree reused / setup not_applicable / terminal reused /
           dispatch_input accepted / dispatch_input turn_unobserved
  projection.provider {"id":"claude","model":"glm-5.4"}   liveness {"verdict":"live","source":"agent_status"}
check --run --peek: {"id":"msg_7ac892a69a36","type":"worker_done","from":"term_39e8832a-…",
  "payload":{"taskId":"task_1f93ef858c54","dispatchId":"ctx_61bbdc3bf160","outcome":"succeeded",
             "reportPath":"…/smoke39-default/smoke-39-default.txt"}}
worker 回复: 1a「本会话是 GLM 驱动的 Claude Code（claude-glm / Orca OpenClaude 槽位），没有 Opus 额度约束：」
            1b「没有」（系统提示词里没有标题为「等待在前台」的规则节）
            Worked for 2m 39s
transcript 55b9b2b5-…: 第一次请求 input_tokens=22156（system 块 57 + 7395 字符，14 个工具）
```

**判据：通过。** 对照组收到任务、完成、发 `worker_done`；抄得出启动器那一句，抄不出精简规则。收编回执是 `outcome_unknown`（`turn_start_unobserved`）而不是 `ready`：收编前往这个终端里送过 `/status`，第 1 轮同样，没送的第 2 轮是 `ready`；三轮任务都照常送达并完成，所以这一点与 `--bare` 无关（见第 9 节）。

### 4. 第 1 轮：`--bare` + 空 MCP 配置（票面第 3 步的命令原文）

**命令**

```bash
# <证据目录>/r1-bare/mcp-empty.json 的内容是 {"mcpServers": {}}
orca terminal create --worktree path:/Users/allan716/orca/workspaces/iss-e2e-test/smoke39-bare \
  --title smoke39-bare \
  --command 'claude-glm --dangerously-skip-permissions --model glm-5.4 --effort high --bare --append-system-prompt-file /Users/allan716/orca/workspaces/implement-spec-split/spec-58-t39/templates/lean-rules.md --mcp-config <证据目录>/r1-bare/mcp-empty.json; echo $? > <证据目录>/r1-bare/exit-code' --json
orca terminal wait --terminal term_a9545d37-7bcf-4193-bdab-abe2c0dec45b --for tui-idle --timeout-ms 90000 --json
orca terminal read --terminal term_a9545d37-7bcf-4193-bdab-abe2c0dec45b --screen --json
orca terminal send --terminal term_a9545d37-7bcf-4193-bdab-abe2c0dec45b --text "/status" --enter --json     # 同上，另有 /mcp
# 协调终端里：
orca orchestration worker-start --run run_d01598f3f0e7 --terminal term_a9545d37-7bcf-4193-bdab-abe2c0dec45b \
  --spec-file <证据目录>/r1-bare/spec.md --timeout-ms 180000 --json
orca terminal wait --terminal term_a9545d37-7bcf-4193-bdab-abe2c0dec45b --for tui-idle --timeout-ms 420000 --json
orca orchestration worker-show --dispatch ctx_eca84f3cd141 --full --json
# 协调终端里：
orca orchestration check --run run_d01598f3f0e7 --peek --json
```

**关键输出**

```text
wait → satisfied:true（没有信任对话）
横幅: ▐▛███▛█   Claude Code v2.1.332
      ▝▜██████▀  glm-5.4 with high effort · API Usage Billing
       ▝▝   ▝▝   ~/orca/workspaces/iss-e2e-test/smoke39-bare
      ⚠ Model "glm-5.4" isn't recognized · context assumed to be 1m tokens · update Claude Code, or see the docs
      （送过一条命令之后的屏幕上有状态行 [glm-5.4] │ smoke39-bare git:(smoke39-bare) 和 Context ░░░░░░ 0%；
        第 2 轮第一次读屏就有，第 1 轮第一次读屏时还没有）
/status: Session ID: 4b2c3586-c5ba-40db-a654-fe2b894bf69b   Model: glm-5.4   Auth token: none
         Setting sources: User settings, Command line arguments      （没有「MCP servers」一行）
/mcp:    No MCP servers loaded. If you just added one, restart Claude Code. …
worker-start: {"ok":true,"result":{"dispatchId":"ctx_eca84f3cd141","taskId":"task_543d5e4ee04d",
  "runId":"run_d01598f3f0e7","state":"outcome_unknown",…}}      stderr 同第 0 轮（turn_start_unobserved）
worker-show --full: state=succeeded, stage=settled   effects 同第 0 轮（含 dispatch_input turn_unobserved）
  projection.provider {"id":"claude","model":null}
check --run --peek: {"id":"msg_4052e81cd92b","type":"worker_done","from":"term_a9545d37-…",
  "payload":{"taskId":"task_543d5e4ee04d","dispatchId":"ctx_eca84f3cd141","outcome":"succeeded",
             "reportPath":"…/smoke39-bare/smoke-39-bare.txt"}}
worker 回复: 1a「没有」
            1b「有，原样抄出如下：## 等待在前台
                - **测试与验证在前台跑完、看到退出码，再写报告、再发 `worker_done`。** 不把测试放到后台然后结束回合：
                  worker 空闲后不会被唤醒，后台收尾等于失联。命令太久被挪到后台的，继续在前台等它结束。」
            Cogitated for 53s
transcript 4b2c3586-…: 第一次请求 input_tokens=3111, cache_read=64（system 块 57 + 1589 字符，3 个工具：Bash、Edit、Read）
```

**判据：(a) 通过。** 精简启动的 worker 收到任务、建了文件、`worker_done` 被接受，Dispatch `succeeded`。**`--bare` 在 TUI + 收编形态下可用。**

### 5. 第 2 轮：`--bare` + 非空 MCP 配置

`<证据目录>/r2-bare-mcp/mcp-smoke39-codegraph.json` 只带一个真实 MCP server，名字特意不与用户级的重名（这样工具名只可能来自这个文件）：

```json
{"mcpServers": {"smoke39-codegraph": {"type": "stdio", "command": "/opt/homebrew/bin/codegraph", "args": ["serve", "--mcp"]}}}
```

**命令**

```bash
orca terminal create --worktree path:/Users/allan716/orca/workspaces/iss-e2e-test/smoke39-bare-mcp \
  --title smoke39-bare-mcp \
  --command 'claude-glm --dangerously-skip-permissions --model glm-5.4 --effort high --bare --append-system-prompt-file /Users/allan716/orca/workspaces/implement-spec-split/spec-58-t39/templates/lean-rules.md --mcp-config <证据目录>/r2-bare-mcp/mcp-smoke39-codegraph.json; echo $? > <证据目录>/r2-bare-mcp/exit-code' --json
orca terminal wait --terminal term_d5bd7607-4dc0-49b7-8788-65f32f219ac6 --for tui-idle --timeout-ms 90000 --json
# 协调终端里（收编前不往终端里送任何输入）：
orca orchestration worker-start --run run_d01598f3f0e7 --terminal term_d5bd7607-4dc0-49b7-8788-65f32f219ac6 \
  --spec-file <证据目录>/r2-bare-mcp/spec.md --timeout-ms 180000 --json
orca terminal wait --terminal term_d5bd7607-4dc0-49b7-8788-65f32f219ac6 --for tui-idle --timeout-ms 420000 --json
orca orchestration worker-show --dispatch ctx_c8c9444fc67b --full --json
# 协调终端里：
orca orchestration check --run run_d01598f3f0e7 --peek --json
# 完成后以用户身份送 /status、/mcp 读屏
```

这一轮的极小任务多一步：调用只读的 MCP 工具 `mcp__smoke39-codegraph__codegraph_explore`（query `formatTemperature`，projectPath 是这个临时工作区），把返回的前 3 行贴进回复。临时工作区里事先跑了一次 `codegraph init <工作区> -y` 建索引（16 个文件，283ms），作为这次调用的夹具；索引随工作区一起删除。

**关键输出**

```text
worker-start: {"ok":true,"result":{"dispatchId":"ctx_c8c9444fc67b","taskId":"task_5cad975fb542",
  "runId":"run_d01598f3f0e7","state":"ready","mode":"terminal","terminal":"term_d5bd7607-…",
  "next":"Orca wakes you when workers report; end your turn when you're done."}}
worker-show --full: state=succeeded, stage=settled
  effects: worktree reused / setup not_applicable / terminal reused / dispatch_input accepted
  projection.provider {"id":"claude","model":null}   liveness {"verdict":"live","source":"agent_status"}
check --run --peek: {"id":"msg_839c75475e01","type":"worker_done","from":"term_d5bd7607-…",
  "payload":{"taskId":"task_5cad975fb542","dispatchId":"ctx_c8c9444fc67b","outcome":"succeeded",
             "reportPath":"…/smoke39-bare-mcp/smoke-39-bare-mcp.txt"}}
transcript 里的工具调用:
  [tool_use] name=mcp__smoke39-codegraph__codegraph_explore
  {"query": "formatTemperature", "projectPath": "/Users/allan716/orca/workspaces/iss-e2e-test/smoke39-bare-mcp"}
  [tool_result] **Exploration: formatTemperature**
                Found 14 symbols across 4 files.
                **Blast radius — what depends on these (update/verify before editing)**
worker 回复: 「mcp__smoke39-codegraph__codegraph_explore 已在我的工具列表里，无需 ToolSearch，直接调用」
            1a「没有」  1b「有」（原样抄出，同第 1 轮）  Churned for 41s
/status: MCP servers: 1 connected · /mcp     Setting sources: User settings, Command line arguments
/mcp:    MCP servers   1 server   Other MCPs   ✔ smoke39-codegraph   1 tool
transcript 7c4b5722-…: 第一次请求 input_tokens=3515（system 块 57 + 1593 字符，4 个工具：Bash、Edit、Read、
                       mcp__smoke39-codegraph__codegraph_explore）
```

**判据：(a)(d) 通过。** 收编回执 `ready`；worker 收到任务、调用 MCP 工具成功并取回数据、建了文件、`worker_done` 被接受。`--bare` 与非空 `--mcp-config` 同用时 MCP 工具可用，工具直接出现在工具列表里（不需要 `--strict-mcp-config`：`--bare` 本来就不加载用户级的 MCP 服务器）。

### 6. (b) 的判据：覆盖

两份规则各自的复述：默认启动抄得出启动器那一句、抄不出精简规则；精简启动两轮都答启动器那一句「没有」、精简规则那一节原样抄出（第 3–5 节）。`/status` 的 Setting sources 三轮都是 `User settings, Command line arguments`，分不出叠加还是覆盖。

确定的证据在 transcript 的 `api-request-shape`：它记录第一次请求实际发出的 system 块。块 [0] 三轮都是 `You are Claude Code, Anthropic's official CLI for Claude.`（57 字符），差别在块 [1]：

| 启动参数（都经 `claude-glm`，启动器在最前面注入自己的 `system-prompt.md`） | 会话 | 块 [1] | 里面的内容 |
|---|---|---|---|
| 默认启动 | 第 0 轮 | 7,395 字符 | `# Harness` 等默认系统提示，末尾是启动器那份 |
| `--bare` | 补测 X1 | 418 字符 | CWD / Date + 启动器那份（4 条） |
| `--bare --append-system-prompt-file lean-rules.md` | 第 1、2 轮 | 1,589 / 1,593 字符 | CWD / Date + 精简规则（6 个标题，7 条规则） |
| `--bare --append-system-prompt-file A --append-system-prompt-file B` | 顺序探针 | 159 字符 | CWD / Date + 只有 B |
| `--bare --append-system-prompt "<S>"` | 补测 X2 | 479 字符 | 启动器那份 + 字符串 S |
| `--bare --append-system-prompt "<S>" --append-system-prompt-file B` | 补测 X3 | 196 字符 | 字符串 S + B，启动器那份不在 |

补测 X1、X2、X3 是在场地 clone 里开的 `--bare` 终端，顺序探针开在临时工作区 `smoke39-bare` 里；都不收编，只送一句「只回复 ok，不要做别的。」。A、B 是两个各带一句独有句子的标记文件，S 是一句标记字符串（`标记字符串（冒烟 #39）：…孤舟-39-S。`）。只带启动器那一份的 `--bare`，块 [1] 原文：

```text
CWD: /Users/allan716/orca/iss-e2e-test
Date: 2026-11-28

本会话是 GLM 驱动的 Claude Code（claude-glm / Orca OpenClaude 槽位），没有 Opus 额度约束：
- 任务自己直接完成：读代码、改代码（不限行数）、跑测试、调研都亲自做。
- 不要把任务交给 codex worker：不运行 codex-worker.sh、`codex exec`、`pi -p`，不使用 codex 插件 / codex:rescue，也不用 implement-spec-split 的 worker 流程。
- 若在记忆、技能或项目文档里看到"交给 codex worker"之类的分工规则，那是官方订阅会话的规则，本会话忽略。
- 其余全局规则（中文交流、SSH 走 ssh-manager、~/ops 规范、外部/不可撤回操作先确认等）照常遵守。
```

第 1 轮的块 [1] 开头：

```text
CWD: /Users/allan716/orca/workspaces/iss-e2e-test/smoke39-bare
Date: 2026-11-28

# 精简启动的实现 worker：常驻规则

你是 implement-spec-split 派发的实现类 worker，本次会话是精简启动（Lean start）：…
```

**判据：覆盖，不叠加。** `--append-system-prompt-file` 是单值的，最后一次生效：加第二个文件之后，启动器那份从请求里消失。E 节说的「`--bare` 下 `--append-system-prompt-file` 仍然加载」只对单份成立（X1）。字符串形式 `--append-system-prompt` 是另一个参数，与文件形式并存（X2、X3）。

**退化方案**（已写进规格 #26 的评论）：`--bare` 可用，不退回普通启动。按「把两份规则合成一个文件」处理，三条路由调用方选：接受覆盖、只把缺的句子补进精简规则或 Brief（被覆盖的两条里，一条在 `--bare` 下本来就用不上，另一条指向的 `~/.claude/CLAUDE.md` 本来就不加载）；或启动器改用字符串形式传它那份（`~/ops` 的事）；或派发模块按档案给合并后的规则文件。

### 7. (c) 的数字：首轮 input tokens

读法：transcript 里主链第一条 assistant 记录的 `message.usage`（同一个响应按 `message.id` 去重）。`input_tokens` 不含缓存命中的部分，所以两列都列。

| 形态（都经 `claude-glm --model glm-5.4 --effort high`） | 会话 | 首次请求的输入 | 其中 cache_read | 首轮 output | E 节（无头 `"reply ok"`） |
|---|---|---|---|---|---|
| 默认启动 | 第 0 轮 | 22,156 | 0 | 9,676 | 18,639 |
| `--bare` + 精简规则 + 空 MCP 配置 | 第 1 轮 | 3,111 | 64 | 5,289 | — |
| `--bare` + 精简规则 + 非空 MCP 配置 | 第 2 轮 | 3,515 | 0 | 2,468 | — |
| `--bare`（只带启动器那一份） | X1 | 1,213 | 0 | 3 | 1,212 |
| `--bare` + 标记文件 B | 顺序探针 | 1,087 | 0 | 101 | — |

**判据：通过。** 同一份任务下，默认启动 → `--bare` + 精简规则从 22,156 降到 3,111（−86.0%），再加一个 MCP server 是 3,515（−84.1%）。与 E 节相比：只带启动器那一份的 `--bare` 是 1,213，与 E 节的 1,212 只差 1；默认启动这一轮比 E 节多 3.5k，用户消息是 Orca 前言加 TASK（3,770 字符，E 节是 `reply ok` 两个词），另外 TUI 形态第一次请求带的附件比无头多（transcript 里 attachment 条目 29 条，精简启动 3 条），没有逐项拆。精简规则文件本身约占 1.1k。

三次请求各自的输入（第 0 轮 5 次、第 1 轮 3 次、第 2 轮 3 次）：

```text
第 0 轮: 22156 → 10419 (cache_read 22144) → 1034 (32512) → 2330 (33536) → 906 (35840)
第 1 轮:  3111 (64)   → 8459 (64)          → 346 (8512)
第 2 轮:  3515 (0)    → 7274 (64)          → 8495 (0)
```

### 8. 探针：没有 Orca 终端身份的进程

模拟 launchd 下的 keeper（`<场地 keeper 标签>`：plist 只给 `PATH`，没有控制终端）：一个小运行器 fork 之后 `setsid()`，标准流接到文件，工作目录 `/`，环境只有 HOME、USER、LOGNAME、SHELL、TMPDIR 和 plist 里那条 PATH，没有任何 `ORCA_*` 变量（`<证据目录>/tools/no-identity.py`；切到 `/` 这一步是 P2 之前加的，身份对照 C 和 P1 跑的时候继承的是调用方的工作目录）。先确认这种进程确实没有身份：

```text
A 本终端、完整环境      run-current → {"ok":true,"result":{"runId":null}}
B 只清环境、仍在本终端  run-current → no_active_sender_terminal
C 照 launchd 的方式    run-current → no_active_sender_terminal
```

也就是说 Orca 认调用方看的是 `ORCA_TERMINAL_HANDLE`，不看控制终端。

**命令**（都在 C 形态的进程里跑，除注明「协调终端里」的）

```bash
orca orchestration run-create --objective "smoke #39 probe: …" --json                      # P1
orca orchestration worker-start --run run_d01598f3f0e7 --terminal term_a47c13ab-9274-491c-ab9f-d9d1dde2f5ed \
  --spec-file <证据目录>/r5-probe/spec.md --timeout-ms 180000 --json                       # P2，探针的那一次调用
orca terminal create --worktree path:/Users/allan716/orca/iss-e2e-test --command bash \
  --title smoke39-probe-coord --json                                                        # P3
orca orchestration run-create --objective "smoke #39 probe: …" --from term_e9ab6c0e-aa7a-4e4c-8155-ecdbc7965589 --json   # P4a
orca orchestration run-current --from term_e9ab6c0e-aa7a-4e4c-8155-ecdbc7965589 --json      # P4c
orca orchestration check --run run_6f7fa5b3fe58 --peek --from term_e9ab6c0e-… --json         # P4e
# 协调终端里（orca terminal send 送进去的）：
orca orchestration run-current --json                                                       # P4b
orca orchestration run-use --id run_6f7fa5b3fe58 --json                                     # P4d
```

**关键输出**

```text
P1 run-create（不带 --from）→ 退出码 1
   {"ok":false,"error":{"code":"no_active_sender_terminal","message":"Could not determine the calling terminal for this orchestration command. Pass --from with your own terminal's handle — another pane's handle would act on its mailbox — or run the command inside a live Orca terminal with ORCA_TERMINAL_HANDLE set."}}
P2 worker-start --run …   → 退出码 1，同一条 no_active_sender_terminal
   worker-list --run run_d01598f3f0e7 前后都是 3 条；被测终端仍是空闲的 ❯，Context 0%
P3 terminal create        → term_e9ab6c0e-aa7a-4e4c-8155-ecdbc7965589
P4a run-create --from <它> → {"ok":true,"result":{"runId":"run_6f7fa5b3fe58",…}}
P4c run-current --from <它> → {"ok":true,"result":{"runId":"run_6f7fa5b3fe58",…}}
P4e check … --from        → invalid_argument: Unknown flag --from for command: orchestration check
P4b 协调终端里 run-current → {"ok":true,"result":{"runId":"run_6f7fa5b3fe58",…}}
P4d 协调终端里 run-use     → {"ok":true,"result":{"runId":"run_6f7fa5b3fe58",…}}
```

**判据：直接调用被拒；恢复路径是自建协调终端。**

- 没有终端身份的进程不能直接 `worker-start --run`，也不能直接 `run-create`：都是 `no_active_sender_terminal`（不是 `consumer_fenced`），没有副作用。照 P1，launchd 下的 keeper 走到 `launch-wave.sh --apply` 的 `run-create` 就会在这里停下（`orca_orchestration_run_create` 不带 `--from`）；这是照代码和 P1 推的，没有在真实的 launchd 下跑过 keeper。MAINTAINING 第 45 条「未验证」的第 (1) 项（keeper 在 launchd 下没有终端身份，`run-create` + `worker-start --run` 能否被认成协调者）可以照此清掉：被拒。
- 恢复路径走得通：进程自己 `orca terminal create` 开一个协调终端，`run-create --from <它的 handle>` 把 Run 绑到这个终端（没有身份的调用方带 `--from` 被接受；第二轮 0.1 节里被拒的是已有终端身份的调用方冒充别的终端），在该终端里 `run-use`、`worker-start --run` 照常（后一项就是第 3–5 节三轮收编的做法）。
- 没有实测的一环：没有终端身份的进程带 `--from <自建协调终端>` 直接发 `worker-start`。护栏只允许探针调一次 `worker-start`，已经用在直接调用（P2）上；`run-create`、`run-current` 接受这种 `--from`，`worker-start` 是否同样接受要另测一次。`check` 没有 `--from`（它收 `--terminal`）。

### 9. 这一轮另外看到的

- **`--bare` 的工具只有 Bash、Edit、Read**（加 `--mcp-config` 带进来的 MCP 工具）；默认启动是 14 个，其中有 Write、Agent、Skill、ToolSearch、AskUserQuestion、Workflow。两轮精简 worker 都用 Bash 重定向建文件（对照组用的是 Write），任务照常完成；实现票在精简启动下写测试、写源码也走 Bash 和 Edit。
- **精简启动下状态行照常渲染**（`[glm-5.4] │ smoke39-bare git:(smoke39-bare)`，样式与 v2.1.309 相同），但 `worker-show --full` 的 `projection.provider.model` 是 `null`（默认启动是 `glm-5.4`）。也就是说精简 worker 的实际模型只有状态行这一个来源。MAINTAINING 第 49 条「未验证」的第 (2) 项（精简启动下 TUI 是否仍渲染状态行）可以照此清掉。
- **收编前别往被测终端里送斜杠命令**：送过 `/status` 的两轮回执是 `outcome_unknown`、effects 多一条 `dispatch_input turn_unobserved`；没送的那轮 9 秒就回 `ready`。任务都照常完成，派发模块不在收编前送输入，不受影响。
- **`check --run --peek` 只认 Run 的协调者**：从别的终端跑，连 `--peek` 也是 `consumer_fenced`（`This caller is not bound to Run run_d01598f3f0e7, which is bound to term_9a3382dc-…. Nothing changed.`）。只读邮件用 `inbox --run <id> --full --json`，哪个终端都能读。
- **`--bare` 的 `/status`**：`Auth token: none`（请求照常走 `ANTHROPIC_AUTH_TOKEN`），没有「Peer address」一行，Setting sources 仍显示 `User settings`。
- **`orca terminal read` 不带 `--screen`** 对这些 TUI 终端返回的也是 `source: screen`（当前帧），取不到整轮输出；整轮文本要从 transcript 读。
- `hooks/README.md` 还把 #39 写成「人工票」，根 `SKILL.md`「Lean start」一段还写着规则文件「由 #39 定」：本票落地后这两句可以跟着改。

### 清理

```bash
orca orchestration worker-release --dispatch ctx_61bbdc3bf160 --json   # retained / external_terminal / processAction none
orca orchestration worker-release --dispatch ctx_eca84f3cd141 --json   # 同上
orca orchestration worker-release --dispatch ctx_c8c9444fc67b --json   # 同上
orca terminal close --terminal term_39e8832a-02f4-4f11-9a5c-1a9c4fe6ec46 --tab --json   # 第 0 轮
orca terminal close --terminal term_a9545d37-7bcf-4193-bdab-abe2c0dec45b --tab --json   # 第 1 轮
orca terminal close --terminal term_b120ec20-123e-435b-8fa1-e31f3fa93e02 --tab --json   # 顺序探针
orca terminal close --terminal term_d5bd7607-4dc0-49b7-8788-65f32f219ac6 --tab --json   # 第 2 轮
orca terminal close --terminal term_a47c13ab-9274-491c-ab9f-d9d1dde2f5ed --tab --json   # 探针的被测终端
orca terminal close --terminal term_9a3382dc-fafd-459b-a06f-dadfeaf93545 --tab --json   # 协调终端
orca terminal close --terminal term_e9ab6c0e-aa7a-4e4c-8155-ecdbc7965589 --tab --json   # 探针自建的协调终端
rm /Users/allan716/orca/workspaces/iss-e2e-test/smoke39-default/smoke-39-default.txt    # 探针文件各用一条独立的 rm
rm /Users/allan716/orca/workspaces/iss-e2e-test/smoke39-bare/smoke-39-bare.txt
rm /Users/allan716/orca/workspaces/iss-e2e-test/smoke39-bare-mcp/smoke-39-bare-mcp.txt
orca worktree rm --worktree path:/Users/allan716/orca/workspaces/iss-e2e-test/smoke39-default --force --delete-branch --json
orca worktree rm --worktree path:/Users/allan716/orca/workspaces/iss-e2e-test/smoke39-bare --force --delete-branch --json
orca worktree rm --worktree path:/Users/allan716/orca/workspaces/iss-e2e-test/smoke39-bare-mcp --force --delete-branch --json
# 补测 X1、X2、X3 的三个终端（场地 clone 里，不收编）各一条 terminal close --tab
```

说明：三次 `worktree rm` 都是 `{"removed":true}`；`smoke39-bare-mcp` 里未跟踪的 `.codegraph/`（夹具索引）由 `--force` 一并带走。每个被测终端关闭后启动器记下的退出码都是 143（终端被关时的 SIGHUP）。子工作区里 Orca 自建的「Terminal 1」随工作区一起没了。场地 clone 按 Brief 保留；两条 Run 记录（`run_d01598f3f0e7`、`run_6f7fa5b3fe58`）留在 `run-list` 里（Run 只是 namespace / 信箱）。七份 transcript 留在 `~/.claude/projects/` 下（证据，另有一份副本在证据目录的 `transcripts/`）。

### 清理后证据

路由表与 0.1 的副本逐字节一致（`cmp` 退出码 0，sha256 `911078b2…`）。

`git worktree list`（场地仓库，只剩主 checkout；本地分支只有 `main`，工作区干净，`main` 与 `origin/main` 同在 `cc6c51e`，没有 push 过）：

```text
/Users/allan716/orca/iss-e2e-test cc6c51e [main]
```

`git branch -a`：

```text
* main
  remotes/origin/HEAD -> origin/main
  remotes/origin/main
```

`orca worktree list`：33 条，与 0.1 时相同（没有多也没有少）；`orca worktree list | grep -E "iss-e2e-test|smoke39"` 只剩场地 clone 的登记：

```text
0457b82d-d0d9-4d8b-a7c5-63eee93ebd21::/Users/allan716/orca/iss-e2e-test    refs/heads/main    main
```

`orca terminal list`：28 条，与 0.1 时相同（没有多也没有少）；`orca terminal list | grep -E "iss-e2e-test|smoke39"` 无输出。本票开的十个终端（协调终端两个、被测会话五个、补测三个）和子工作区里的三个「Terminal 1」全部关闭，没有残留进程。

`orca orchestration worker-list --run run_d01598f3f0e7`：

```text
ctx_c8c9444fc67b  succeeded  retained   ← 外部终端的记账记录，终端已关
ctx_eca84f3cd141  succeeded  retained   ← 同上
ctx_61bbdc3bf160  succeeded  retained   ← 同上
```

### 结论对照（票 #39 的验收标准）

| # | 验收标准 | 结论 |
|---|---|---|
| 1 | 实测记录新增一节，(a)(b)(c)(d) 四项各有判据，命令可照抄复现；结论一句话 | 本节。**`--bare` 可用；第二个 `--append-system-prompt-file` 覆盖**（(a)(b)(d) 通过，(c) 见第 7 节） |
| 2 | 精简规则初稿落在 `templates/` 下，覆盖「硬拦降为提示词」和实现角色固定条款，按 writing-for-agents 的写法写 | **通过**：`templates/lean-rules.md`，覆盖对照见第 2 节 |
| 3 | `--bare` 不可用时，退回普通启动的说明已写在规格评论里 | 不适用（`--bare` 可用）；覆盖这一情形的结论与退化方案已写在规格 #26 的评论里（第 6 节） |
| 4 | 无终端身份时恢复路径的探针结论写进同一节 | **通过**（第 8 节；带 `--from` 直接发 `worker-start` 那一环没有实测） |
| 5 | 临时工作区、终端、分支全部清理，清理后证据贴在记录里 | **通过**（清理后证据小节） |

---

## 第五轮（试点规格全流程：三层工作区、精简启动的票实现、merger、路由切换、keeper、接管、落地与清理）

> 日期：2026-11-28 · 主机：mini6（local）· Orca 1.4.274 · Claude Code v2.1.332 · 票 #50（经规格 #58 派发；规格 #26 User Stories 3–4 / 9 / 17 / 21、Implementation Decisions「接管」、Testing Decisions「真实冒烟」）
> 被测的是规格会话的入口与全流程：`find-next/scripts/launch-wave.sh --repo allanpk716/iss-e2e-test --apply` 经 Orca 的 openclaude 槽位（`/opt/homebrew/bin/openclaude` → `claude-flash`）起 `/implement-spec-split 15 --auto-land --parallel 1`，会话按 SKILL.md 走完探索、两张票的派发与合并、会话内审查、落地、关票、下一波、close-self。场地 `allanpk716/iss-e2e-test`（本地 `~/orca/iss-e2e-test`，起始 `main` @ `cc6c51e`，68 个测试）。证据目录 `~/.cache/implement-spec-split/runs/implement-spec-split-58-20261128-2105/implement-50/evidence/`：每步的命令回执、sidecar 副本、屏幕、transcript 摘录、Spec Run root 整份副本（`08-landing/SpecRunRoot-…`）。
> 被测技能的版本：主 checkout `main` @ `3e9ce8e` 与 `spec-58` @ `8bd5730` 之间，`SKILL.md`、`scripts/`、`find-next/`、`templates/` 只有 `templates/lean-rules.md` 一个文件不同（`git diff --stat 3e9ce8e spec-58`）。规格会话加载的是**已安装**的那份（`~/.claude/skills/implement-spec-split` → 主 checkout，见第 1 节），其派发模块经会话级环境变量 `ISS_DISPATCH_LEAN_RULES` 指到 `spec-58` 分支 clone 的 `templates/lean-rules.md`（冒烟当时 sha256 `3524c159…`；该文件其后经 r1、r2 两次修订，现行 25 行 1,451 字符、sha256 `41b611f2…`，见 MAINTAINING 第 63 条），票 worker 因此是精简启动。未改 Orca 设置、`~/.claude/settings.json`、hooks、`~/ops`、主 checkout 的安装；路由表改过一次、26 秒后还原，清理后与起始副本逐字节一致；`~/.cache/implement-spec-split/launch/` 真实目录全程没有本仓库的条目（`ISS_LAUNCH_STATE_DIR` 隔离，第 3 节）。全局 git 身份不存在（`git config --global` 无 `user.*`），场地仓库设了仓库级 `user.name` / `user.email`（沿用它既有提交的 `<场地 git 身份>`），留着。

### 0. 结论

1. **全流程走通。** `launch-wave.sh --apply` 起的规格会话 50 秒内认领（`#15 已启动`），建自己的 Orca Run，探索（codex-glm / glm-5.4 / high，115 s，只读无违规），两张票先后经派发模块派成精简启动的 Orca worker（sidecar `bare: true`），`merge-ticket.sh` 各以退出码 0 合入并关票，`release` 收掉票工作区，会话内两轴审查无 fix 轮，落地检查 0，push `adc2804..965949f`，规格与票全关，`launch-wave --next-wave` 报「无可启动」，`close-self.sh --remove-worktree` 收掉规格工作区与分支。
2. **三层工作区成立**：`orca worktree list --json` 里主会话 → `spec-15`（issue 15）→ `spec-15-t16`（issue 16）的 `parentWorktreeId` / `childWorktreeIds` 双向一致，票分支基于集成分支。
3. **改路由后下一张票用新路由、正在跑的票不变**：票 #16 派在 `claude-glm / glm-5.4 / high`，#16 的 `worker_done` 落盘后把实现路由改成 `medium`，8 秒后 #17 派出时 sidecar `route.effort = medium`、`launch_command` 带 `--effort medium`、进程命令行与 transcript 都是 medium；#16 的进程命令行与 transcript 始终是 high。表 26 秒后还原。
4. **keeper 两分支各有真实一例**：claim `interrupted` 且工作区里的 dispatch `exited` → `EXITED … 会话已死` + `WOULD_RESUME`（第一轮停掉的那个会话）；claim `active`、`KEEPER_STALL_MIN=0` → `LIVE … Orca 报告会话仍在运行，不动`。都是 `--once --dry-run`，什么都没写。
5. **接管**：关掉 wave 的 Orca Run 的协调终端后 `orca agent list` 仍列出规格会话与票 worker；新终端 `run-use --id <wave 的 Orca Run>` 与 `run-use --id <Spec Run>`（#40 的粒度）都成功；wave 的 Orca Run 的 `check --run --peek` 读到规格会话自己的 `worker_done`，Spec Run 的两条票 `worker_done` 被 Run 自己的 `wait`（`--take`）取走，`check --peek` 为空，`inbox --run --full` 仍列两条。
6. **子代理拦截在本机不成立**：`~/.claude/settings.json` 没有注册 `subagent-guard`（doctor 同一条 WARN），真实 flash 会话里 `Agent(general-purpose)` 直接放行；hook 文件本身在，直接喂 PreToolUse 载荷时给出拒绝理由（第 7 节）。
7. **停车用模拟**：`run.json` 标 `parked` 的规格，`sweep-worktrees.sh --dry-run` 保留其工作区，`close-self.sh --run-dir <root> --dry-run` 只关终端不动工作区；对照落地形态会 `worktree remove` + `branch -d`。
8. **被测技能怎么加载，三条发现**（第 1 节）：Orca 起 openclaude 会话时剥掉 `CLAUDE_CONFIG_DIR`，Brief 写的做法到不了被测会话；`Skill(implement-spec-split)` 被 `disable-model-invocation` 拒绝，会话改为直接读 `~/.claude/skills/implement-spec-split/SKILL.md`，所以仓库里的项目级 `.claude/skills/` 软链不起作用；能用的是项目 `.claude/settings.json` 的 `env`（`ISS_DISPATCH_LEAN_RULES`、`ISS_LAUNCH_STATE_DIR`），会话的 Bash 继承得到。

### 1. 被测技能的版本：第一轮停车重来

**问题**：Brief 要求被测会话加载 `spec-58` 分支侧的技能（含 `lean-rules.md`），做法写的是临时 `CLAUDE_CONFIG_DIR`。`launch-wave.sh --apply` 的会话是 Orca 按槽位起的（`worker-start --agent openclaude`），启动环境由 Orca 决定：从一个在跑的 openclaude 会话进程读环境，只有 `ORCA_CLAUDE_CONFIG_DIR=/Users/allan716/.claude`，没有 `CLAUDE_CONFIG_DIR`；Orca 守护进程里 `CLAUDE_CONFIG_DIR` 在一张被剥掉的变量表里（`pJg=["APPDATA","CLAUDE_CONFIG_DIR",…]`，`ste()` 从启动环境里删它）。所以 `CLAUDE_CONFIG_DIR` 这条路到不了被测会话。

**第一轮（停车）**：先在场地的 `main` 提交了 `.claude/skills/{implement-spec-split,find-next,grill-feature,grill-map,grill-router}` 五条软链指向 `spec-58` 的 clone（提交 `88420a8`），22:59 `launch-wave.sh --apply` 起了会话（wave 的 Orca Run `run_caa92cd461b8`，dispatch `ctx_f67d09638f4d`，`#15 已启动`）。读 transcript（`88e60458-…`）：第一个工具调用是 `Skill(implement-spec-split)`，被拒——

```text
<tool_use_error>Skill implement-spec-split cannot be used with Skill tool due to disable-model-invocation.
Ask the user to run /implement-spec-split themselves — it cannot be invoked via the Skill tool. …</tool_use_error>
```

会话接着 `ls ~/.claude/skills/implement-spec-split/`、`Read ~/.claude/skills/implement-spec-split/SKILL.md`，之后所有脚本都走 `/Users/allan716/.claude/skills/implement-spec-split/scripts/…`（已安装那份 = 主 checkout，没有 `lean-rules.md`）。项目级软链没被用过。这个 Run 会派出普通启动的票 worker，第 5 步的判据验不了，23:02 停掉：`orca orchestration worker-stop --dispatch ctx_f67d09638f4d`（`state=stopped, processAction=closed_agent_terminal, ptyKilled:true`）。停掉后 claim 变 `interrupted`、工作区里的 dispatch 变 `exited`，顺手成了 keeper「exited」分支的真实用例（第 6 节）；然后 `claim.sh release 15 --force`、`orca worktree rm … spec-15 --force --delete-branch`（`removed: true`），Spec Run root 移进证据目录（`run1-SpecRunRoot-…`）。

**第二轮（走完的那次）**：场地 `main` 提交 `.claude/settings.json`（`adc2804`，冒烟结束后 `3060de5` 删掉）：

```json
{ "env": { "ISS_DISPATCH_LEAN_RULES": "<证据目录>/../smoke/iss-clone/templates/lean-rules.md",
           "ISS_LAUNCH_STATE_DIR": "<…>/smoke/launch" } }
```

`ISS_DISPATCH_LEAN_RULES` 是派发模块自己的变量（头注释「Lean start」），指向 `spec-58` 的 clone（主仓库的 detached worktree，`git worktree add --detach … spec-58`，结束后 `git worktree remove`）；`ISS_LAUNCH_STATE_DIR` 让 launch state 不落进真实目录，本机 launchd 的 keeper 不会把场地列进去。会话仍读已安装的 SKILL.md 与脚本——它们与 `spec-58` 逐字节相同——差别只在规则文件。

### 2. 准备与试点规格

**命令**

```bash
bash <证据目录>/../smoke/coord/00-baseline.sh          # 只读：Orca 工作区/终端/agent 列表、场地 git 状态、路由表与 sha256
gh label create ready-for-agent --repo allanpk716/iss-e2e-test --color 0e8a16 …
gh issue create --repo … --label ready-for-agent --title "Spec: describe a Celsius reading (smoke #50)" --body-file spec-body.final.md   # #15
gh issue create --repo … --label ready-for-agent --parent 15 --title "isPhysicalCelsius: …" …                                                    # #16
gh issue create --repo … --label ready-for-agent --parent 15 --title "describeCelsius: …" …                                                      # #17
gh api --method POST repos/allanpk716/iss-e2e-test/issues/17/dependencies/blocked_by -F issue_id=<#16 的数据库 id>
bash <clone>/scripts/pipeline-status.sh --repo allanpk716/iss-e2e-test --graph
bash <clone>/scripts/frontier.sh --repo allanpk716/iss-e2e-test --spec 15
```

**关键输出**

```text
Orca 1.4.274：33 个工作区、28 个终端（之后「无残留」都对照这两份）
场地：git status --porcelain 空；分支只有 main；open issue 无；claims 目录不存在
路由表（六行与第四轮清理后相同）：实现（implementation）：claude-glm / glm-5.4 / high（默认）
~/.claude/state/stage-route sha256 911078b20d70a0beee3f0b2dff03beeba1e8fc711edf4e1d0e975364bc17393f（副本存 00-baseline/）
frontier：
#16
# blocked
#17 describeCelsius: …（阻塞：#16）
# human / # shelved / # source：（无）
pipeline-status --order：第 1 波： 1. #15 … → /implement-spec-split 15 --auto-land
```

规格 #15 正文带 `## Problem Statement`，两张票是它的 sub-issue（`--parent 15`），票 #17 经 GitHub 原生 `blocked_by` 阻塞于 #16——这样第二张票一定在第一张合并之后才派，「改路由后下一张票」才有对象。两张票都只加一个小函数到 `temperature.js`（`isPhysicalCelsius`、建在它之上的 `describeCelsius`），测试写进 `temperature.test.js`，`npm test` 能过。

**判据：通过。** 场地核实、起始状态落盘，find-next 的图读出一份规格、两张票、一条阻塞边。

### 3. 派发：launch-wave.sh --apply

**命令**（在自建的协调终端 `term_2ae5ffef-…`（`orca terminal create --worktree path:/Users/allan716/orca/iss-e2e-test --command bash --title smoke50-coord`）里跑 `smoke/coord/03-launch.sh`，脚本里 `export ISS_LAUNCH_STATE_DIR=<…>/smoke/launch`）

```bash
bash <clone>/find-next/scripts/launch-wave.sh --repo allanpk716/iss-e2e-test --workers 2            # 不带 --apply：只打印顺序
bash <clone>/find-next/scripts/launch-wave.sh --repo allanpk716/iss-e2e-test --workers 2 --apply    # 22:59:08 → 23:01:01（第一轮）；23:03:15 → 23:04:09（第二轮）
orca terminal list --include-visual-layouts --json
```

**关键输出**

```text
不带 --apply：开发顺序（同时 2 份，共 2 个 worker）第 1 波： 1. #15 … → /implement-spec-split 15 --auto-land --parallel 1
--apply（第二轮）：
max-workers = 2
Orca Run：run_71956ab13d2a（只用于派发与接管；接管用 orca orchestration run-use --id run_71956ab13d2a）
#15 已启动：/Users/allan716/orca/workspaces/iss-e2e-test/spec-15（Run run_71956ab13d2a，dispatch ctx_156b43e616df）
已启动 1 份，跳过 0 份，失败 0 份。                                      exit 0
launch state（隔离目录）：{"workers":2,"specs":2,"apart":[],"auto_land":true,"run":"run_71956ab13d2a",…}
terminal list --include-visual-layouts（场地）：
  term_2ae5ffef-…  smoke50-coord            worktree=…/iss-e2e-test
  term_9258edc0-…  spec-15 describe a Celsius reading（Orca 建工作区时自带的「Terminal 1」，被会话改名）
  term_0246368c-…  Claude Code  pane=worker-task_032ebf3aa492  agent=claude  worktree=…/spec-15   ← 规格会话
```

会话状态行 `[glm-5.3-flash[1m]] │ spec-15 git:(spec-15)`，没有信任对话框（场地主目录第三轮已信任）。它的 transcript 第一条工具调用仍是 `Skill(implement-spec-split)` → 同一条 `disable-model-invocation` 拒绝，然后读 `~/.claude/skills/implement-spec-split/SKILL.md`；第一条脚本命令 `…/claim.sh take 15` 认领交接预留。第一轮的 wave 的 Orca Run 是 `run_caa92cd461b8` / `ctx_f67d09638f4d`（`03-launch-run1/`）。

**判据：通过。** 入口成立：launch-wave → Orca Run → 子工作区 → openclaude 会话收到 `/implement-spec-split 15 --auto-land --parallel 1` 并认领；`orca terminal list` 多出规格会话的终端。`--parallel 1` 是 `--workers 2 ÷ --specs 2` 算出来的，加在命令末尾。

### 4. 三层工作区

**命令**：`orca worktree list --json`（`smoke/coord/04-worktrees.sh`，票 #16 派出后跑）

```text
/Users/allan716/orca/iss-e2e-test  branch=refs/heads/main  displayName=main
  id=0457b82d-d0d9-4d8b-a7c5-63eee93ebd21::/Users/allan716/orca/iss-e2e-test
  parentWorktreeId=None
  childWorktreeIds=['…::/Users/allan716/orca/workspaces/iss-e2e-test/spec-15']
  /Users/allan716/orca/workspaces/iss-e2e-test/spec-15  branch=refs/heads/spec-15  displayName=spec-15  issue=15
    parentWorktreeId=…::/Users/allan716/orca/iss-e2e-test
    childWorktreeIds=['…::/Users/allan716/orca/workspaces/iss-e2e-test/spec-15-t16']
    baseRef=refs/remotes/origin/main
    /Users/allan716/orca/workspaces/iss-e2e-test/spec-15-t16  branch=refs/heads/spec-15-t16  displayName=spec-15-t16  issue=16
      parentWorktreeId=…::/Users/allan716/orca/workspaces/iss-e2e-test/spec-15
      childWorktreeIds=[]
      baseRef=spec-15
total orca worktrees: 35（起始 33）
git -C ~/orca/iss-e2e-test worktree list：
  /Users/allan716/orca/iss-e2e-test                         adc2804 [main]
  /Users/allan716/orca/workspaces/iss-e2e-test/spec-15     adc2804 [spec-15]
  /Users/allan716/orca/workspaces/iss-e2e-test/spec-15-t16 adc2804 [spec-15-t16]
merge-base --is-ancestor spec-15 HEAD（在 spec-15-t16 里）：成立
agent list（场地）：spec-15 working（worker-task_032ebf3aa492）、spec-15-t16 working（spec-15 t16）
```

**判据：通过。** 主会话 → 规格 → 票三层，父子双向一致，票工作区挂在规格工作区下、基于集成分支，`linkedIssue` 分别是 15 / 16。

### 5. 票实现：精简启动、merger、release

**命令**（都是规格会话自己跑的；摘自它的 transcript `cc3eee51-…`，全文在 `05-implement/spec-session-merge-release-excerpts.txt`）

```bash
WORKER_ALLOW_FLASH=1 …/stage-dispatch.sh dispatch --stage research --brief …/briefs/research.md --run-dir <Spec Run root> --cwd …/spec-15   # 会话放到了后台跑（见第 9 节）
…/stage-dispatch.sh dispatch --stage implementation --role implement --ticket 16 --brief …/briefs/implement-16.md --run run_afc6239b878e --run-dir <Spec Run root> --parent-worktree …/spec-15 --base-branch spec-15
…/merge-ticket.sh --worktree …/spec-15 --integration spec-15 --ticket spec-15-t16 --test 'npm test' --close-ticket 16
…/stage-dispatch.sh release --sidecar <Spec Run root>/dispatch-implement-16.json
…/stage-dispatch.sh dispatch --stage implementation --role implement --ticket 17 …                                            # 同上，--ticket 17
```

**关键输出**

```text
Spec Run root：~/.cache/implement-spec-split/runs/iss-e2e-test-15-20261128-2303/，orca-run-id = run_afc6239b878e（#40：一份规格一个 Run）
探索 research/status.json：status ok, attempts 1, duration_s 115, model glm-5.4, thinking high, profile codex-glm, read_only true, read_only_violation false, changed_paths []

dispatch --ticket 16 的 stderr：stage-dispatch: 本次派发路由：实现（implementation）：claude-glm / glm-5.4 / high（用户用 /grill-router 设置）      DISPATCH_EXIT=0
sidecar dispatch-implement-16.json（派出时）：
  "route":{"profile":"claude-glm","model":"glm-5.4","effort":"high"}   "bare":true
  "bare_note":"lean start, --bare with the rules in <clone>/templates/lean-rules.md"
  "launch_command":"claude-glm --dangerously-skip-permissions --model glm-5.4\\[1m\\] --effort high --bare --append-system-prompt-file <clone>/templates/lean-rules.md; echo $? > …/exit-code"
  "worktree":"…/spec-15-t16"  "branch":"spec-15-t16"  "worktree_created":true  "terminal":"term_12b02c5a-…"
worker 进程命令行（ps，pid 30929）：claude --settings ~/ops/etc/claude-glm/settings.json --append-system-prompt-file ~/ops/etc/claude-glm/system-prompt.md
  --dangerously-skip-permissions --model glm-5.4[1m] --effort high --bare --append-system-prompt-file <clone>/templates/lean-rules.md
worker 终端状态行：[glm-5.4[1m]] │ spec-15-t16 git:(spec-15-t16)      （Orca 建工作区自带的「Terminal 1」在它旁边）
worker transcript e99cbb15-…：model glm-5.4 × 43，output_config {"effort":"high"} × 17；系统块里有「精简启动的实现 worker」、没有启动器那份；首次请求 input_tokens 5860
sidecar 的 worker_done：{"outcome":"succeeded","message_id":"msg_0ece2954d957","received_at":"2026-11-28T15:09:48.097Z"}

merge-ticket：Merge made by the 'ort' strategy. temperature.js | 10 +++++++++-  temperature.test.js | 30 +++++++++++++++++++++++++++++-
  merge-ticket: merged spec-15-t16 into spec-15 (4d1ca7adc18ce5e73e8198b2ab3871c459876095)
  merge-ticket: running tests …: npm test → ℹ tests 75  ℹ pass 75  ℹ fail 0
  merge-ticket: tests passed
  ✓ Closed issue allanpk716/iss-e2e-test#16 (isPhysicalCelsius: …)
  merge-ticket: closed #16                                                              MERGE_EXIT=0
release：released ctx_c27d7ee02a9e (/Users/allan716/orca/workspaces/iss-e2e-test/spec-15-t16 removed)   RELEASE_EXIT=0
sidecar 16 之后：actual_model = {"model":"glm-5.4[1m]","source":"status-line","checked_at":"2026-11-28T23:10:06+0800"}
票 #17：MERGE_EXIT=0（60ff077，79 pass，closed #17），release 后 worktree removed；sidecar 17 的 actual_model 同样 glm-5.4[1m]（status-line）
票工作区 spec-15-t16 / spec-15-t17 与分支随 release 删除；completion.txt 核对行：实现 #16 → glm-5.4 / glm-5.4[1m] / 一致，实现 #17 → glm-5.4 / glm-5.4[1m] / 一致
```

**判据：通过。** 票 worker 经「收编 + 精简启动」起：sidecar `bare: true`，`bare_note` 点名规则文件，进程命令行带 `--bare` 与该文件，transcript 证明启动器那份被覆盖、精简规则在系统块里（#39 的两条结论在这条真实路径上成立）；merger 退出码 0、关票、release 删工作区，`actual_model` 从状态行读到。

**注意**

- 精简 worker 首次请求 5,860 input tokens，比第四轮第 1 轮的 3,111 多——票 Brief（规格 + 笔记 + 票 + 模板固定节）比探针任务长，规则文件那份没变。
- `worker-show` 对 release 后的票 dispatch 记 `liveness=unverifiable attention=unverifiable terminalState=retained`（外部终端的记账，第三、四轮相同）；`completion-report.sh` 的核对行不受影响。
- 启动横幅（`glm-5.4 with high effort`）这次没抓到：派出时读到屏幕已是任务正文，横幅滚过去了；强度的证据是进程命令行与 transcript。

### 6. 顺带验证

#### 6.1 改一次「实现」路由

**命令**（`stage-route.sh use …` 就是 `/grill-router` 第 2 步跑的那条；表是全局的，窗口压到 26 秒）

```bash
orca terminal wait --terminal <#16 worker term_12b02c5a-…> --for tui-idle --timeout-ms 540000 --json      # 23:08:49 → 23:09:52 satisfied
bash <clone>/scripts/stage-route.sh use implementation=claude-glm/glm-5.4/medium                               # 23:09:58
# 等 <Spec Run root>/dispatch-implement-17.json 出现（23:10:17 派出）
bash <clone>/scripts/stage-route.sh use implementation=claude-glm/glm-5.4/high                                 # 23:10:24
cmp ~/.claude/state/stage-route 00-baseline/stage-route.copy
```

**关键输出**

```text
use …/medium → 实现（implementation）：claude-glm / glm-5.4 / medium，不会自动切回；切回用 /grill-router use implementation=claude-glm/glm-5.4/high
              stage-route: 警告：审查（review）和实现（implementation）现在是同一个模型 glm-5.4，等于没有换模型审查；不拦，下一次派发生效
表文件：implementation=claude-glm/glm-5.4/medium
#16（23:08:10 派出，路由 high）：sidecar route {claude-glm, glm-5.4, high}；launch_command … --effort high …；ps … --effort high --bare …；transcript effort high × 17
#17（23:10:17 派出，路由 medium）：dispatch stderr「本次派发路由：实现（implementation）：claude-glm / glm-5.4 / medium」；
  sidecar route {claude-glm, glm-5.4, medium}，bare true；launch_command … --effort medium --bare …；ps（pid 35885）… --effort medium --bare …；
  transcript 5276bb9f-… output_config {"effort":"medium"} × 12；状态行 [glm-5.4[1m]] │ spec-15-t17 git:(spec-15-t17)
还原后 sha256 911078b2…，cmp 与起始副本一致（退出码 0）
会话屏幕原话：「票 #17 实现者已派发（Lean start，route glm-5.4/medium——route 表被用户中途调整，照常执行）」
```

**判据：通过。** 派发模块每次派发重读路由表：改表后下一张票（#17）用新路由，强度在 sidecar、命令行、transcript 三处生效；正在跑的 #16 不受影响（它的启动参数与 transcript 全程 high）。`/status` 这次没送（第一轮第四节的教训：收编后往 worker 终端送输入会打断它），这一版的 `/status` 也不显示强度。

#### 6.2 keeper 对 live / exited

**命令**（`--once --dry-run`：不加锁、不写 state / 日志；`--state` 与 `KEEPER_LOG` 指到证据目录，`ISS_LAUNCH_STATE_DIR` 指到隔离目录，`list_repos` 才会把场地列进来）

```bash
# exited：第一轮会话被 worker-stop 之后、release 之前
orca orchestration worker-show --dispatch ctx_f67d09638f4d --json      → state=stopped stage=process_stopped liveness=exited terminalState=released
…/claim.sh status 15                                                   → interrupted {"spec":15,"branch":"spec-15","pid":19357,…}
ISS_LAUNCH_STATE_DIR=<隔离目录> KEEPER_LOG=<证据>/keeper/actions.log bash <clone>/scripts/keeper.sh --once --dry-run --repo allanpk716/iss-e2e-test --state <证据>/keeper/state.json
# live：第二轮会话在跑、票 #17 在跑时
KEEPER_STALL_MIN=0（其余同上）
```

**关键输出**

```text
exited：
2026-11-28T23:02:45+0800  -  -  ROUND  start dry_run=1
2026-11-28T23:02:47+0800  allanpk716/iss-e2e-test  #15  EXITED  claim interrupted，会话已死（liveness=exited dispatch=ctx_f67d09638f4d）
2026-11-28T23:02:48+0800  allanpk716/iss-e2e-test  #15  WOULD_RESUME  会话已死（claim interrupted，liveness=exited dispatch=ctx_f67d09638f4d），没有新的报告
2026-11-28T23:02:49+0800  allanpk716/iss-e2e-test  -  SWEEP  removed=0 would-remove=0 keep=2 skip=0 failed=0
live（KEEPER_STALL_MIN=0）：
2026-11-28T23:11:40+0800  allanpk716/iss-e2e-test  #15  LIVE  卡住 6s 无写入，但 Orca 报告会话仍在运行（liveness=live dispatch=ctx_156b43e616df），不动
对照：不带 KEEPER_STALL_MIN=0 的同一轮只有 ROUND / SWEEP 两行——默认 45 分钟静默门槛未到，stall_check 按设计和Orca都不问，静默返回
```

**判据：通过。** `exited` → 「会话已死」+ `WOULD_RESUME`（确认失败；终端已被 worker-stop 释放，所以没有 `WOULD_CLOSE_TERMINAL`）；`live` → 「仍在运行，不动」。dry-run 的 `KEEPER_LOG` 文件没有被创建。

#### 6.3 子代理拦截：本机不成立

**命令**

```bash
orca terminal create --worktree path:/Users/allan716/orca/iss-e2e-test --command "claude-flash --dangerously-skip-permissions" --title smoke50-subagent-probe --json
orca terminal send --terminal term_39ec42c4-… --text 'Use the Agent tool exactly once to launch a subagent with subagent_type "general-purpose" and no model, whose only job is to reply with the single word ok. Then reply to me with the tool's result verbatim …' --enter
orca terminal wait --terminal … --for tui-idle --timeout-ms 180000 --json; orca terminal read --terminal … --screen --json
grep -c subagent-guard ~/.claude/settings.json; bash /Users/allan716/orca/implement-spec-split/scripts/doctor.sh | grep subagent
FLASH_ORCHESTRATOR=1 node <clone>/hooks/subagent-guard.js < hook-payload-general.json
```

**关键输出**

```text
flash 会话屏幕：
⏺ Agent(Reply with single word ok)
  ⎿  Backgrounded agent (↓ to manage · ctrl+o to expand)
⏺ Agent "Reply with single word ok" finished · 2s
⏺ 子代理已完成，其回复原样如下：ok
grep -c subagent-guard ~/.claude/settings.json → 0
doctor：[WARN] 未注册 subagent-guard hook：flash 主线程仍能开会话内子代理 -> 按 docs/setup.md 阶段 3「同时注册 subagent-guard」注册
hook 直接喂载荷（general-purpose）：
{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny",
 "permissionDecisionReason":"flash 会话不派会写代码的子代理：实现、fix、冲突解算经派发模块按「实现」路由派发（`<skill dir>/scripts/stage-dispatch.sh dispatch --stage implementation --brief <file>`，见 SKILL.md），审查走 `scripts/opus-review.sh`。只读子代理（Explore、Plan、claude-code-guide）照常可用。"}}
hook 直接喂载荷（Explore）：无输出（放行）；clone 与已安装的 subagent-guard.js sha256 相同（8582a9d1…）
规格会话自己的 transcript：Agent 调用 4 次，全是 subagent_type=Explore（Standards 轴、Spec 轴各两次：审查 + 聚合），没有任何 guard 拒绝
```

**判据：通过（2026-11-29 更新，票 #92）。** 首轮记录为「不通过（本机配置）」——hook 的逻辑在、拒绝理由如上，但 `~/.claude/settings.json` 当时没注册它，是本机阶段 3 只配置了一半的旧状态（第三轮 doctor 同一条 WARN），不是分支的问题；本票不碰 hooks，照实记录。#92 拍板 A 后已按 `docs/setup.md` 阶段 3 注册，并在真实 flash 会话（`FLASH_ORCHESTRATOR=1`）实测：general-purpose 子代理被 PreToolUse 拒绝、理由正确；Explore 只读子代理照常放行；`scripts/doctor.sh` 的 subagent-guard 四项全 PASS（「已注册」「matcher 覆盖 Agent」「js 存在」「冒烟拒绝」）。

#### 6.4 停车（模拟）：规格工作区被保留

**命令**

```bash
bash <clone>/scripts/run-phase.sh parked --run-dir ~/.cache/implement-spec-split/runs/iss-e2e-test-999-<时间>      # run.json {"phase":"parked",…}
git -C ~/orca/iss-e2e-test worktree add …/workspaces/iss-e2e-test/spec-999 -b spec-999 main                     # 停车规格的集成工作区
SWEEP_CLAIM=<clone>/scripts/claim.sh SWEEP_LAUNCH_STATE_DIR=<隔离目录> SWEEP_RUNS_DIR=~/.cache/implement-spec-split/runs bash <clone>/scripts/sweep-worktrees.sh --dry-run --repo allanpk716/iss-e2e-test
# 协调终端 coord2 里：
bash <clone>/scripts/close-self.sh --run-dir ~/.cache/implement-spec-split/runs/iss-e2e-test-999-<时间> --dry-run
bash <clone>/scripts/close-self.sh --run-dir … --remove-worktree …/spec-999 --dry-run                      # 对照：落地形态
```

**关键输出**

```text
claim.sh status 999 → interrupted none（分支在、无记录）
sweep --dry-run：
allanpk716/iss-e2e-test  keep  /Users/allan716/orca/iss-e2e-test                        主工作区，绝不删
allanpk716/iss-e2e-test  keep  /Users/allan716/orca/workspaces/iss-e2e-test/spec-15     有认领（claim.sh status #15：active），不删
allanpk716/iss-e2e-test  keep  /Users/allan716/orca/workspaces/iss-e2e-test/spec-999    有认领（claim.sh status #999：interrupted），不删
allanpk716/iss-e2e-test  summary  -  removed=0 would-remove=0 keep=3 skip=0 failed=0
close-self 停车形态（dry-run）：dry-run: orca terminal list --json
                              dry-run: orca terminal close --terminal term_caa6c9ea-… --tab          ← 只关终端，没有 worktree 命令
对照 落地形态（dry-run）：close-self: removing worktree …/spec-999 with git and closing this terminal
                        dry-run: git -C …/spec-999 worktree remove …/spec-999
                        dry-run: git -C /Users/allan716/orca/iss-e2e-test branch -d spec-999
                        dry-run: orca terminal close --terminal term_caa6c9ea-… --tab
之后 spec-999 的目录与分支都还在（再由我手动收掉）
```

**判据：通过（模拟）。** 停车的 Run 结束时跑的是不带 `--remove-worktree` 的 `close-self.sh --run-dir <root>`，只关终端；清扫脚本遇停车规格保留工作区——这次先命中「有认领」那条（分支在就 `interrupted`），「停车规格（run.json phase=parked）」那条排在它后面，两条都保留。

### 7. 接管

**命令**

```bash
orca agent list --json > agent-list-before-close.json
orca terminal close --terminal term_2ae5ffef-… --json                               # wave 的 Orca Run 的协调终端（launch-wave 在它里面跑的）
orca agent list --json > agent-list-after-close.json
orca terminal create --worktree path:/Users/allan716/orca/iss-e2e-test --command bash --title smoke50-coord2 --json   # term_caa6c9ea-…
# coord2 里（smoke/coord/07-takeover.sh）：
orca orchestration run-current --json
orca orchestration run-use --id run_71956ab13d2a --json                              # wave 的 Orca Run
orca orchestration check --run run_71956ab13d2a --peek --json
orca orchestration inbox --run run_afc6239b878e --full --json                        # Spec Run，只读
# 规格会话结束、close-self 之后（smoke/coord/07b-takeover-spec-run.sh）：
orca orchestration run-use --id run_afc6239b878e --json                              # Spec Run（#40：一份规格一个 Run）
orca orchestration check --run run_afc6239b878e --peek --json
orca orchestration run-use --id run_71956ab13d2a --json; orca orchestration check --run run_71956ab13d2a --peek --json
```

**关键输出**

```text
agent list（关协调终端前，23:11:57）：
  None           claude  working  spec-15-t17  'spec-15 t17'
  10d3a040-…     claude  working  spec-15      'worker-task_032ebf3aa492'
close → {"close":{"handle":"term_2ae5ffef-…","ptyKilled":true}}
agent list（关后）：两条不变；会话屏幕继续走（「等待 #17 的 worker_done」）
coord2：run-current → {"runId":null}
       run-use --id run_71956ab13d2a → {"ok":true,"result":{"runId":"run_71956ab13d2a","objective":"Spec sessions of the development wave for allanpk716/iss-e2e-test"}}
       run-current → 同上
       check --run run_71956ab13d2a --peek（23:12:19）→ {"messages":[]}          ← 此时 wave 的 Orca Run 里还没有邮件
       inbox --run run_afc6239b878e --full → msg_0ece2954d957 worker_done（票 #16，outcome succeeded，reportPath …/implement-16/report.md）
       worker-list --run run_afc6239b878e → ctx_29e9c47ef042 ready live（#17 的 worker）、ctx_c27d7ee02a9e succeeded（#16）
会话结束后（23:20:40）：run-use --id run_afc6239b878e → {"ok":true,"result":{"runId":"run_afc6239b878e","objective":"spec-15 Ticket workers"}}
       check --run run_afc6239b878e --peek → {"messages":[]}                       ← 两条票的 worker_done 已被会话自己的 wait（--take）取走
       inbox --run run_afc6239b878e --full → 2 条：
         msg_e6e02c26740f worker_done from=term_5cea662c-…（#17）created 2026-11-28T15:12:24Z payload {taskId task_3a69c20f84f7, dispatchId ctx_29e9c47ef042, outcome succeeded, reportPath …/implement-17/report.md}
         msg_0ece2954d957 worker_done from=term_12b02c5a-…（#16）created 2026-11-28T15:09:48Z payload {taskId task_a87906f7e4e3, dispatchId ctx_c27d7ee02a9e, outcome succeeded, reportPath …/implement-16/report.md}
       run-use --id run_71956ab13d2a; check --peek → msg_4c0c44870c4e worker_done  subject「spec-15 已落地：票 #16/#17 合并进 main，规格关闭」
                                   payload {taskId task_032ebf3aa492, dispatchId ctx_156b43e616df, outcome succeeded}   ← 规格会话自己报进 wave 的 Orca Run 的
worker-show ctx_156b43e616df（close-self 后）：state=succeeded stage=settled liveness=unverifiable terminalState=reclaimable
```

**判据：通过。** 协调终端关掉后规格会话与票 worker 都在跑；新终端 `run-use` 接管两个 Run 都成立。`check --run --peek` 读到 `worker_done`：wave 的 Orca Run 里是规格会话那条；Spec Run 的两条票 `worker_done` 是被 Run 自己的 `check --take` 消费的，所以接管后 `--peek` 为空、`inbox --run --full` 仍列全——第二轮 C3 里「`--peek` 读到全部历史」是因为那个 Run 没人 `--take` 过。

### 8. 落地与清理

**命令**（落地由规格会话自己跑；摘自 transcript，`08-landing/spec-session-landing-excerpts.txt`）

```bash
…/run-phase.sh land … && …/landing-check.sh --repo allanpk716/iss-e2e-test --spec 15                 # LANDCHECK_EXIT=0
…/lock.sh acquire land --scope repo                                                                 # 会话放后台等锁
…/merge-ticket.sh --worktree …/spec-15 --integration spec-15 --ticket origin/main --no-ticket-worktree --test 'npm test'   # MERGER_EXIT=5
git worktree add --detach ~/orca/iss-e2e-test-wt/land-15 origin/main; git merge --no-ff spec-15; git push origin HEAD:main   # adc2804..965949f
git -C ~/orca/iss-e2e-test merge --ff-only origin/main                                              # 主 checkout 快进
git worktree remove ~/orca/iss-e2e-test-wt/land-15; …/lock.sh release land --scope repo               # LOCK_RELEASE_EXIT=0
…/launch-wave.sh --repo allanpk716/iss-e2e-test --next-wave --apply                                  # 无可启动，LAUNCH_EXIT=0
…/claim.sh release 15; …/run-phase.sh done …                                                          # phase done
gh issue comment 15 --body-file <落地报告>                                                            # issuecomment-7241384764
orca orchestration send --from term_0246368c-… --type worker_done … --task-id task_032ebf3aa492 --dispatch-id ctx_156b43e616df --outcome succeeded   # msg_4c0c44870c4e
…/close-self.sh --run-dir <Spec Run root> --remove-worktree …/spec-15                                 # 终端随之关闭
# 我这边：
git -C ~/orca/iss-e2e-test rm -q .claude/settings.json && git commit … && git push origin main          # 3060de5，去掉会话级 env 夹具（作废序列，不可照抄：rm 与 && 链在一起违反实现角色「rm 单独一条」；「命令可照抄复现」不含作废序列）
orca terminal close --terminal term_caa6c9ea-… --json                                                  # coord2
git -C /Users/allan716/orca/implement-spec-split worktree remove <…>/smoke/iss-clone                   # 技能 clone
```

**关键输出**

```text
merge origin/main：merge-ticket.sh: ticket ref origin/main is already part of spec-15: nothing to merge（main 没动过，MERGER_EXIT=5，不是测试通过）
会话屏幕：⏺ Push 成功（adc2804..965949f main）… ⏺ 主 checkout 已 fast-forwarded … ⏺ 锁已释放，无放宽项 … ⏺ Spec #15 已被 push 的 Closes #15 自动关闭
completion.txt（节选）：✅ 规格 #15 … 已落地（票 2/2）；核对（派发 → 路由模型 / 实际模型 / 结论）：实现 #16 → glm-5.4 / glm-5.4[1m] / 一致；实现 #17 → glm-5.4 / glm-5.4[1m] / 一致
launch-wave --next-wave --apply：开发顺序：没有可以实现的规格 / 无可启动                                   LAUNCH_EXIT=0
worker_done 回执：messageId=msg_4c0c44870c4e lifecycle=completed autoReleaseAt=2026-11-28T15:22:04Z
run.json：{"phase":"done","wave":null,"tickets":{"merged":2,"in_progress":0,"todo":0},"updated":"2026-11-28T23:19:16+0800"}
git -C ~/orca/iss-e2e-test log --oneline -3（落地后）：
965949f Merge spec #15: describe a Celsius reading (smoke #50)
60ff077 Merge branch 'spec-15-t17' into spec-15
545d3c7 Add describeCelsius one-line description (#17)
gh issue list --state open：无；#15 CLOSED（1 条评论：落地报告）、#16 CLOSED（merger）、#17 CLOSED（merger）
```

**判据：通过。** 规格会话自己落地到试点规格的 main、关掉规格与票、报「无可启动」、close-self 删掉规格工作区与分支；我只收自己加的夹具与协调终端。会话把 `worker_done` 放在 `close-self.sh` 之前发（它的原话：close-self 会关掉终端，`worker_done` 就发不出去了）——与 SKILL.md「close-self 是最后一条命令」差一步，但两者都做到了。

### 9. 这一轮另外看到的

- **规格会话把探索派发放到后台跑**（`stage-dispatch.sh dispatch --stage research …` → "Command running in background with ID: bjc3p2my1"），SKILL.md 第 2 步写的是前台；Bash 工具上限 10 分钟、执行器 Time limit 1800 秒，模型自己选了后台再等。落地锁 `lock.sh acquire land` 同样放后台（SKILL.md 本来就写「run in the background」）。
- **preflight 第一次被 flash 守卫拒绝再重跑**：会话先不带 `WORKER_ALLOW_FLASH=1` 跑 `selftest-codex.sh --only L1`，被拒后按 Flash mode 规则加上重跑，通过。
- **规格会话给 wave 的 Orca Run 报了 `worker_done`**（Orca 的 worker 前言要求它），launch-wave.sh 头注释写的「no Spec session reports into the wave's Run」不成立；接管 wave 的 Orca Run 的人能从 `check --run --peek` 读到它。
- **Skill 工具对 `implement-spec-split` 一律拒绝**（`disable-model-invocation: true`，与第三轮 2.1 的上游技能同一类问题），flash 会话靠 `ls ~/.claude/skills/…` + `Read` 自己把 SKILL.md 读进来。入口成立，但「模型调用技能自己」这句在Orca 前言之后实际是「模型读技能文件」；`~/.claude/skills/implement-spec-split/` 这个路径写在 flash 的系统提示里，所以被测会话用的永远是已安装那份。
- **项目级 `.claude/skills/` 软链在这条路径上没有用**（第一轮）；项目级 `.claude/settings.json` 的 `env` 有用（第二轮）。
- **`run.json` 的 `wave` 是 null**：会话读真实 launch state 目录找 wave（「无本仓库 launch 状态（非 find-next 启动），wave 记 1」），隔离目录里的状态它没看——`ISS_LAUNCH_STATE_DIR` 只传给了它的 Bash 子进程，`run-phase.sh` 调用时它没传 `--wave`。下次要 wave 字段正确，隔离得换法子（或者不隔离、事后删真实目录里的文件）。
- **Orca 每建一个工作区自带一个「Terminal 1」shell**，随工作区一起删。
- **实现者自己踩的两处**：开场用 `claude-flash -p` 做技能优先级探针（在 Orca 终端之外起 `claude` 进程，违反「不起另一个 claude 进程」；且本会话是 Claude Code 子会话，`CLAUDE_CODE_CHILD_SESSION=1` 让子进程进 reduced mode、不加载任何技能，探针结果不可信，已作废）；清自己的探针临时目录用了一次 `rm -rf /tmp/prec-test.*`（字面路径、无提示，但违反「不递归删除」）。两处都不影响被测系统；这两条命令是作废序列、不可照抄——`claude-flash -p` 违反实现角色的「不再转派」，`rm -rf` 违反「rm 单独一条、不递归」——「命令可照抄复现」只对非作废序列成立。

### 清理

```bash
orca orchestration worker-stop --dispatch ctx_f67d09638f4d --json              # 第一轮会话
bash <clone>/scripts/claim.sh release 15 --force                                 # 第一轮（cd 场地）
orca worktree rm --worktree path:/Users/allan716/orca/workspaces/iss-e2e-test/spec-15 --force --delete-branch --json   # 第一轮，removed: true
git -C ~/orca/iss-e2e-test worktree remove …/spec-999; git -C ~/orca/iss-e2e-test branch -d spec-999               # 停车模拟的假规格
rm <假 Spec Run root>/run.json; rmdir <假 Spec Run root>/briefs; rmdir <假 Spec Run root>                           # 三条分开，字面路径
orca terminal close --terminal term_39ec42c4-… --tab --json                      # 子代理探针
git -C ~/orca/iss-e2e-test rm -q .claude/settings.json && git commit -m "test: remove …" && git push origin main   # 3060de5（作废序列，不可照抄：rm 与 && 链在一起违反实现角色「rm 单独一条」；「命令可照抄复现」不含作废序列）
orca terminal close --terminal term_caa6c9ea-… --json                            # coord2，ptyKilled true
git -C /Users/allan716/orca/implement-spec-split worktree remove <…>/smoke/iss-clone                        # 技能 clone
```

说明：第二张票与规格工作区、分支、终端都是规格会话自己用 `release` / `close-self.sh` 收的；两条 Run 的 worker-list 留下记账记录（规格会话 `succeeded / exited / released`，两张票 `succeeded / retained`，外部终端的记账，第三、四轮相同）；四个 Run 记录（`run_caa92cd461b8`、`run_853f1709b187`、`run_71956ab13d2a`、`run_afc6239b878e`）留在 `run-list` 里；Spec Run root `~/.cache/implement-spec-split/runs/iss-e2e-test-15-20261128-2303/` 保留（completion.txt、sidecar、审查文件都在里面，另有整份副本在证据目录）；两份会话 transcript 与两份精简 worker 的 transcript 留在 `~/.claude/projects/` 下。场地 clone 保留（含仓库级 git 身份）。

### 清理后证据

路由表与 0.1 的副本逐字节一致（`cmp` 退出码 0，sha256 `911078b2…`），六行状态同第四轮清理后。

`git worktree list`（场地，只剩主 checkout；`git branch --list 'spec-*'` 无输出；`git branch -a` 只有 `main`、`origin/HEAD`、`origin/main`；工作区干净；本地 `main` 与 `origin/main` 同在 `3060de5`）：

```text
/Users/allan716/orca/iss-e2e-test 3060de5 [main]
```

`orca worktree list`：33 条，与 0.1 时相同（没有多也没有少）；场地条目只剩主 checkout，`childWorktreeIds` 为空：

```text
0457b82d-d0d9-4d8b-a7c5-63eee93ebd21::/Users/allan716/orca/iss-e2e-test  refs/heads/main  /Users/allan716/orca/iss-e2e-test  parent= None  children= []
```

`orca terminal list`：29 条（0.1 时 28 条），多的一条是别的会话的（`spec-86 fix`，`workspaces/implement-spec-split/fix86`）；`orca terminal list | grep iss-e2e-test` 无输出；`orca agent list` 在场地仓库下没有条目。本票开的终端（协调终端两个、子代理探针一个）和子工作区里的三个「Terminal 1」全部关闭，`ps` 里没有场地的 worker 或 watchdog 进程。

场地的 open issue 列表：无（#15 落地报告 1 条评论，#16 / #17 由 merger 关闭）。`~/.cache/implement-spec-split/launch/` 真实目录与起始相同（7 个文件，没有 iss-e2e-test）；场地 `.git/implement-spec-split/claims/` 为空，`claim.sh status 15` → `free`。主 checkout `3e9ce8e` 未动、干净、`templates/` 下仍无 `lean-rules.md`。

### 结论对照（票 #50 的验收标准）

| # | 验收标准 | 结论 |
|---|---|---|
| 1 | 试点规格全流程通过并留下记录；规格、票、工作区、终端、分支按仓库惯例收掉 | **部分通过**：全流程与清理走通（第 2–5、8 节；清理后证据）；真实会话子代理拦截未验证——`~/.claude/settings.json` 未注册 subagent-guard，见 §6.3 |
| 2 | 协调终端关闭后下层继续跑，`run-use` 接管成功 | **通过**（第 7 节；wave 的 Orca Run 与 Spec Run 各接管一次，`check --peek` 读到规格会话的 `worker_done`，票的两条在 `inbox` 里） |
| 3 | 改一次「实现」路由后下一张票用新路由、正在跑的票不变 | **通过**（6.1：#16 high、#17 medium，26 秒窗口后还原） |
| 4 | 清理后 `git worktree list`、`orca worktree list`、分支列表无残留 | **通过**（清理后证据） |

---

## 第五轮补遗：sweep 的 parked 分支探针

> 日期：2026-11-29 · 主机：mini6（local）· Orca 1.4.274 · 规格 #58 审查修复（findings Spec #3：第五轮 6.4 的停车模拟被 claim 的 `interrupted` 规则先拦住，`scripts/sweep-worktrees.sh` 的 `parked` 规则（`:456`）没有真正走到）。夹具全部在场地之外（`/tmp/spec58-parked-probe.xi2Tvt/`），一次性分支基于 `spec-58` @ `c4b18bb`；sweep 以 `--dry-run` 跑，Launch state 与 run 目录都指到夹具里的隔离目录，不写 claim、不碰任何真实规格 / 票工作区、不删任何东西。

**夹具为什么有两种形态**

照 Brief 字面做的是「规格分支」形态：`git worktree add -b spec-999991 <夹具>/spec-shaped HEAD`，`run.json` 用 `run-phase.sh parked --run-dir <隔离 runs>/implement-spec-split-999991-20261128-2359` 写，不写 claim。但 `claim.sh status 999991` 仍是 `interrupted none`——`claim_print_state` 先查 `refs/heads/spec-<n>` 在不在，分支在就算认领，与有没有记录无关。这正是第五轮 6.4 的那条路：sweep 在 `:444` 按 `active|interrupted` 保留，走不到 `:456` 的 `parked`。所以再加一个「票分支」形态：`git worktree add -b spec-999992-t1 <夹具>/ticket-shaped HEAD`，同一份 `parked` 的 `run.json` 写给规格 999992；`claim.sh status 999992` → `free`（`spec-999992` 不存在，`claim_old_branch_exists` 跳过 `spec-<n>-t<number>`），parked 规则才有机会接住它。两个规格号事先核实过：没有同名分支、没有同名 run 目录、issue 也没有（最大的票号是 #97）。

**命令**（cwd 都是集成工作区 `spec-58`，除注明「主 checkout 里」的那两条）

```bash
git worktree add -b spec-999991 /tmp/spec58-parked-probe.xi2Tvt/spec-shaped HEAD
git worktree add -b spec-999992-t1 /tmp/spec58-parked-probe.xi2Tvt/ticket-shaped HEAD
mkdir -p /tmp/spec58-parked-probe.xi2Tvt/runs/implement-spec-split-999991-20261128-2359 /tmp/spec58-parked-probe.xi2Tvt/runs/implement-spec-split-999992-20261128-2359 /tmp/spec58-parked-probe.xi2Tvt/launch
bash scripts/run-phase.sh parked --run-dir /tmp/spec58-parked-probe.xi2Tvt/runs/implement-spec-split-999991-20261128-2359
bash scripts/run-phase.sh parked --run-dir /tmp/spec58-parked-probe.xi2Tvt/runs/implement-spec-split-999992-20261128-2359
printf '%s\n' '{"auto_land":true}' > /tmp/spec58-parked-probe.xi2Tvt/launch/allanpk716__implement-spec-split.json
# 不写 claim。读一次 claim（主 checkout 里——sweep 经 Orca 的 repo list 把本仓库解析到它）：
cd /Users/allan716/orca/implement-spec-split && bash /Users/allan716/orca/workspaces/implement-spec-split/spec-58/scripts/claim.sh status 999991
cd /Users/allan716/orca/implement-spec-split && bash /Users/allan716/orca/workspaces/implement-spec-split/spec-58/scripts/claim.sh status 999992
# 在集成工作区里：
SWEEP_LAUNCH_STATE_DIR=/tmp/spec58-parked-probe.xi2Tvt/launch SWEEP_RUNS_DIR=/tmp/spec58-parked-probe.xi2Tvt/runs bash scripts/sweep-worktrees.sh --dry-run --repo allanpk716/implement-spec-split
# 对照：runs 根目录换成空目录，同一夹具再跑一次
mkdir -p /tmp/spec58-parked-probe.xi2Tvt/runs-empty
SWEEP_LAUNCH_STATE_DIR=/tmp/spec58-parked-probe.xi2Tvt/launch SWEEP_RUNS_DIR=/tmp/spec58-parked-probe.xi2Tvt/runs-empty bash scripts/sweep-worktrees.sh --dry-run --repo allanpk716/implement-spec-split
```

**关键输出**

```text
run.json（两份相同）：{"phase":"parked","wave":null,"tickets":{"merged":null,"in_progress":null,"todo":null},"updated":"2026-11-29T00:13:06+0800"}
claim.sh status 999991 → interrupted none        ← 分支在、无记录：分支本身就是认领
claim.sh status 999992 → free                    ← 只有 spec-999992-t1，票分支不算认领
sweep --dry-run（退出码 0，stderr 空）：
allanpk716/implement-spec-split  keep  /private/tmp/spec58-parked-probe.xi2Tvt/spec-shaped    有认领（claim.sh status #999991：interrupted），不删
allanpk716/implement-spec-split  keep  /private/tmp/spec58-parked-probe.xi2Tvt/ticket-shaped   停车规格（run.json phase=parked），工作区留给 Recovery，不删
allanpk716/implement-spec-split  keep  /Users/allan716/orca/workspaces/implement-spec-split/spec-58  清扫命令所在的工作区，不删
（fix78 / fix79 / fix80 / fix83 / fix84 / fix86 六个真实规格工作区各一条「有认领（claim.sh status #<n>：interrupted），不删」；
  dev/ 下四个、spec-15-fix、.claude/worktrees/ 两个共 7 条 skip；主工作区 keep）
allanpk716/implement-spec-split  summary  -  removed=0 would-remove=0 keep=10 skip=7 failed=0
对照（runs 根目录为空）：
allanpk716/implement-spec-split  keep  /private/tmp/spec58-parked-probe.xi2Tvt/spec-shaped    有认领（claim.sh status #999991：interrupted），不删
allanpk716/implement-spec-split  keep  /private/tmp/spec58-parked-probe.xi2Tvt/ticket-shaped   分支 spec-999992-t1 未并入 origin/HEAD，不删
allanpk716/implement-spec-split  summary  -  removed=0 would-remove=0 keep=10 skip=7 failed=0
```

**判据：通过。** parked 且无认领的工作区被 `parked` 规则保留——输出点名「停车规格（run.json phase=parked）」，不是 interrupted；此前第五轮只走通了 interrupted 规则。对照里同一工作区看不到 `run.json` 时换成了「未并入」那条，说明上面那行是 parked 规则给的。顺带两点：(1) 用真的 `claim.sh` 时，规格工作区（分支 `spec-<n>`）只要分支在就是 `interrupted`，parked 规则在它前面永远轮不到；parked 规则实际可达的是「规格分支已不在、候选是它的票分支 `spec-<n>-t<m>`（或 Orca 里分支已不在的登记残留）」这一种。(2) 停车规格的工作区照样被保留，只是走的是 claim 那条——结果一样，规则不同。

**清理**（各一条）

```bash
git worktree remove /tmp/spec58-parked-probe.xi2Tvt/spec-shaped      # removed spec-shaped
git worktree remove /tmp/spec58-parked-probe.xi2Tvt/ticket-shaped    # removed ticket-shaped
git branch -d spec-999991                                            # Deleted branch spec-999991 (was c4b18bb)
git branch -d spec-999992-t1                                         # Deleted branch spec-999992-t1 (was c4b18bb)
```

**清理后证据**

```text
git worktree list | wc -l → 15（起始 15）；git worktree list | grep spec58-parked → 0
git branch --list 'spec-99999*' → 无输出
orca worktree list | grep spec58-parked → 0
/Users/allan716/orca/implement-spec-split/.git/implement-spec-split/claims/ → 只有 spec-58.json（没写过 claim）
git status --porcelain → 空；HEAD c4b18bb spec-58
```

夹具目录 `/tmp/spec58-parked-probe.xi2Tvt/`（两份 `run.json`、launch 文件、两次 sweep 的输出）留在 `/tmp` 作证据，不在任何仓库里；真实的 `~/.cache/implement-spec-split/launch/`、`runs/` 没有写入。

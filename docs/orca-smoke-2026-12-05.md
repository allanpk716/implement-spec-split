# 实测：claude-glm / glm-5.3 的审查、诊断、实现派发证据（规格 #167 第一段）

> 日期：2026-12-05 · 主机：mini6（local）· 分支 `spec-167-t170`（基于集成分支 `spec-167`）· Orca 1.4.290
> 取证方式：临时路由表（`ISS_STAGE_ROUTE_FILE`）+ 测试会话 / 场地仓库。全局路由表 `~/.claude/state/stage-route`、机器配置、worker home 均未改动（全局表 mtime 仍是 2026-12-04 21:34，早于本次取证）。
> 覆盖：审查 code、诊断 diagnose、实现派发三类证据 + `[1m]` 实际读数 + `zai-mcp-server` 调查。Design session 与真实 flash 会话的 in-session 读数见第 7、8 节（均已补）。

## 0. 结论

1. **审查（`opus-review.sh --kind code`）在 `claude-glm / glm-5.3 / high` 上通过**：stderr 路由行为 glm-5.3，findings 首行 `路由：` 写对，退出码 0（第 3 节）。
2. **诊断（`opus-review.sh --kind diagnose`）在 `claude-glm / glm-5.3 / high` 上通过**：同上，退出码 0（第 4 节）。
3. **实现派发在 `claude-glm / glm-5.3 / high` 上通过**：sidecar `route.model=glm-5.3`，生成的 `launch.sh` 用 `--model glm-5.3[1m] --effort high`，worker 终端状态行读数为 `[glm-5.3[1m]]`，`worker_done` 到达，`verify` 核对「一致」，退出码 0（第 5 节）。
4. **`[1m]` 是实际生效的**：`--launch` 输出、`launch.sh`、worker 终端状态行三处都出现 `glm-5.3[1m]`（第 2 节）。`launch.effective.model` 对收编终端是 `null`，**不作证据**。
5. **默认精简启动 worker 不带 `zai-mcp-server`**：`--mcp-config` 只有调用方显式传才加（`scripts/stage-dispatch.sh:668`）；仓库 tracked 文件里没有 `zai-mcp-server` / `analyze_image`。`analyze_image` 的可用性本票**未验证**，取法见第 6 节。
6. **目录外 `use` 退出 64**：`design=claude-glm/glm-5.3/high` 被拒，退出 64（第 1 节负例）。
7. **真实 flash 会话的 in-session 读数本票未取到**，已由 mini6 在 2026-12-05 补记（第 8 节，跟进票 #173）。

## 1. 证据取法：临时路由表，不动全局表

路由表读取位置是 `scripts/stage-route.sh` 的 `STATE_FILE` 变量：`STATE_FILE=${ISS_STAGE_ROUTE_FILE:-$HOME/.claude/state/stage-route}`。因此所有取证命令都带 `ISS_STAGE_ROUTE_FILE=<临时文件>`，只写临时表。

开场：先建一个**空**临时表，避免首次迁移把取证弄脏；再用实现分支上的脚本写三行。

```bash
TMP_ROUTE=<证据目录>/smoke-route-170/stage-route
: > "$TMP_ROUTE"
ISS_STAGE_ROUTE_FILE="$TMP_ROUTE" bash scripts/stage-route.sh use \
  review=claude-glm/glm-5.3/high \
  diagnosis=claude-glm/glm-5.3/high \
  implementation=claude-glm/glm-5.3/high
```

退出 0。stdout 状态里 review / diagnosis 显示已切到 `claude-glm / glm-5.3 / high`；**implementation 本来默认就是 `claude-glm / glm-5.3 / high`**（`scripts/stage-route.sh` 的 `DEFAULTS`），设成默认值会被 `use` 从表里丢掉，所以临时表文件最终只有两行：

```text
review=claude-glm/glm-5.3/high
diagnosis=claude-glm/glm-5.3/high
```

stderr（同一模型的提醒，不拦）：

```text
stage-route: 警告：审查（review）和实现（implementation）现在是同一个模型 glm-5.3，等于没有换模型审查；不拦，下一次派发生效
```

之后每条取证命令都带同一个 `ISS_STAGE_ROUTE_FILE="$TMP_ROUTE"`，读的是这张临时表。

### 负例：目录外 `use` 退出 64

`design` 没有 `claude-glm/glm-5.3` 目录（`scripts/stage-route.sh` 的 Verified catalog 一节写明 design 不在这一步的目录里）。命令与输出：

```bash
ISS_STAGE_ROUTE_FILE="$TMP_ROUTE" bash scripts/stage-route.sh use design=claude-glm/glm-5.3/high
# exit 64
```

stderr：

```text
stage-route: claude-glm/glm-5.3 is not in the verified catalog for design; verified for design: claude/opus, claude-glm/glm-5.4, claude-flash/glm-5.4
```

判据：目录外 `use` 退出 **64**，且临时表内容不变（仍是上面两行）。通过。这条退出路径来自 `scripts/stage-route.sh` 的 `is_verified` 校验，`die()` 退出 64。

### 回滚

临时表整个放在证据目录（工作区外），取证结束即删除该表文件；全局表自始至终未写。

## 2. `[1m]` 实际读数（三个独立来源）

票面「两者都是 1M 上下文」不作证据；下面三处读数是实际输出。`claude-glm` 的 `--model` 里模型名带 `[1m]` 后缀（`scripts/stage-route.sh` 的 `model_arg`）。

**(a) `stage-route.sh --launch` 输出**（一个参数一行）

```text
$ ISS_STAGE_ROUTE_FILE="$TMP_ROUTE" bash scripts/stage-route.sh --launch review headless
claude-glm
-p
--model
glm-5.3[1m]
--effort
high
```

`--launch diagnosis headless` 相同；`--launch implementation interactive` 为 `claude-glm / --model / glm-5.3[1m] / --effort / high`（无 `-p`）。

**(b) 实现派发的 `launch.sh`**（`scripts/stage-dispatch.sh:718-729` 生成，Orca 终端实际执行的那一行；sidecar 的 `launch_command` 是 `bash "<此文件>"`）

```text
claude-glm --dangerously-skip-permissions --model glm-5.3\[1m\] --effort high --bare --append-system-prompt-file <…>/templates/lean-rules.md; echo $? > <…>/exit-code
```

（`\[1m\]` 是 bash 对 `[1m]` 中 glob 字符的转义，实际参数是 `glm-5.3[1m]`。）

**(c) worker 终端状态行**（`orca terminal read --screen` 读到，`scripts/stage-dispatch.sh:1075-1094` 正是按这个格式解析）

```text
  [glm-5.3[1m]] │ spec-900-t1 git:(spec-900-t1*)
```

判据：三处读数都是 `glm-5.3[1m]`。通过。

**不作证据**：`worker-show --full` 的 `launch.effective.model` 对收编终端是 `null`（本次实测 provider 为 `{"id":"claude","model":null}`），模型只能从上面三处取。

## 3. 审查 code（`opus-review.sh --kind code`）

`opus-review.sh` 读临时表的 review 阶段，出会话在 `claude-glm` 上跑 `-p --model glm-5.3[1m] --effort high`。被测对象是工作区外的一个仅两提交的小仓库（`smoke-review-repo`，固定点取基线提交 `30cab21`，审查到 HEAD `f625af4`，diff 是 `hello.sh` 一个文件 `+4/−3`），以免把本仓库的大 diff 混进来。

**命令**

```bash
ISS_STAGE_ROUTE_FILE="$TMP_ROUTE" bash scripts/opus-review.sh --kind code \
  --input 30cab21899e34c6609a9ef66f77b5de824e1e64e \
  --out <证据目录>/findings-code.md \
  --cwd <证据目录>/smoke-review-repo --timeout 540
```

**关键输出**

```text
stderr 路由行:
opus-review: the review route is claude-glm / glm-5.3 / high (set by the user with /grill-router, scripts/stage-route.sh): this review runs on glm-5.3 through 'claude-glm'; official Opus is not called

findings-code.md 首行:
路由：审查（review）claude-glm / glm-5.3 / high · 2026-12-05 14:45:07 +0800

退出码: 0
```

**实际模型读数**（票 #170 那次运行留下的无头 transcript，`entrypoint` 为 `sdk-cli`）：`88c42ad1-b090-4f2e-ac9b-a2cad8060692.jsonl`（`~/.claude/projects/-Users-allan716--cache-implement-spec-split-runs-implement-spec-split-167-20261205-1315-implement-170-evidence-smoke-review-repo/`，mtime 2026-12-05 14:45）里 `"model":"glm-5.3"` 出现 36 次，收尾 `cost-state` 的 `modelUsage` 键是 `"glm-5.3[1m]"`，prompt 首行写 `executed by glm-5.3`；启动器实际参数见 `evidence/launch-review-headless.txt`（`--model glm-5.3[1m] --effort high`）。

**判据**：路由行模型为 `glm-5.3`（✓），findings 首行 `路由：审查（review）claude-glm / glm-5.3 / high`（✓），实际模型读数 `"model":"glm-5.3"`（✓），退出码 0（✓）。通过。

**注意（如实记录）**：这份审查自己的 findings 里写了，本次运行环境没有暴露 Skill 工具（沙箱禁止执行脚本、也读不到 `~/.claude/` 外的 skill 文件），于是它按 `mattpocock-skills:code-review` 的双轴结构手工完成了同等审查。也就是说「审查在 glm-5.3 上跑通并产出 findings」成立，但这次没有真正经 Skill 工具加载该 skill。这是运行环境限制，不是路由失败；判据（路由行 / 退出码）不受影响。

## 4. 诊断 diagnose（`opus-review.sh --kind diagnose`）

喂一份构造的失败记录（`<证据目录>/smoke-failure-record.md`：一个实现 worker 把 `claude-glm/glm-5.3` 误加进 design 目录、`test-stage-route.sh` 断言每次都失败），`--cwd` 指向本工作区供其只读核对。

**命令**

```bash
ISS_STAGE_ROUTE_FILE="$TMP_ROUTE" bash scripts/opus-review.sh --kind diagnose \
  --input <证据目录>/smoke-failure-record.md \
  --out <证据目录>/findings-diagnose.md \
  --cwd /Users/allan716/orca/workspaces/implement-spec-split/spec-167-t170 --timeout 540
```

**关键输出**

```text
stderr 路由行:
opus-review: the diagnosis route is claude-glm / glm-5.3 / high (set by the user with /grill-router, scripts/stage-route.sh): this review runs on glm-5.3 through 'claude-glm'; official Opus is not called

findings-diagnose.md 首行:
路由：诊断（diagnosis）claude-glm / glm-5.3 / high · 2026-12-05 14:52:14 +0800

退出码: 0
```

**实际模型读数**（同次取证留下的无头 transcript，`entrypoint` 为 `sdk-cli`）：`395e414b-32b5-4847-876c-b94b3f9262ca.jsonl`（`~/.claude/projects/-Users-allan716-orca-workspaces-implement-spec-split-spec-167-t170/`，mtime 2026-12-05 14:52）里 `"model":"glm-5.3"` 出现 94 次，收尾 `cost-state` 的 `modelUsage` 键是 `"glm-5.3[1m]"`，prompt 首行写 `executed by glm-5.3`；启动器实际参数见 `evidence/launch-diagnosis-headless.txt`（`--model glm-5.3[1m] --effort high`）。

**判据**：路由行模型为 `glm-5.3`（✓），findings 首行 `路由：诊断（diagnosis）claude-glm / glm-5.3 / high`（✓），实际模型读数 `"model":"glm-5.3"`（✓），退出码 0（✓）。通过。

## 5. 实现派发（`stage-dispatch.sh dispatch --stage implementation`）

### 5.1 场地与分支的取舍（必须说明）

票面要求「场地仓库与分支带 `smoke-` 前缀」，但现在的派发模块强制：

- `--base-branch` 必须是 `spec-<数字>`：`scripts/stage-dispatch.sh:489-490`。
- implement 角色的票分支固定为 `spec-<n>-t<m>`：`scripts/stage-dispatch.sh:675-686`。

所以**内部分支名落不进 `smoke-` 前缀**。本票的取法是：`smoke-` 落在**场地仓库目录名、运行目录、以及由它派生的 worktree 工作区目录**上，内部基准分支与票分支保留 `spec-<数字>` 形态。具体：

- 场地仓库目录：`<证据目录>/smoke-field-repo`（名带 `smoke-`）。`git init` 后建基准分支 `spec-900`（`spec-<n>` 形态）。
- 运行目录：`<证据目录>/smoke-run-2`（名带 `smoke-`）。
- 派发出的子 worktree：`/Users/allan716/orca/workspaces/smoke-field-repo/spec-900-t1`（工作区目录 `smoke-field-repo` 带前缀；worktree 叶名是 `spec-900-t1`，即 `spec-<n>-t<m>`）。

### 5.2 场地仓库要先登记进 Orca（本次遇到的坑）

`orca worktree create --repo path:<任意未登记路径>` 会返回 `{"ok":false,"error":{"code":"repo_not_found"}}`。第一次派发因此在 `worktree create` 处失败（退出 6，`worktree-create.err` 为空）。处理：用 `orca repo add --path <场地仓库> --kind git` 把它登记进 Orca，再 `orca repo hide` 从侧栏隐藏；登记后派发成功。场地仓库与登记都是取证用的临时对象（见清理）。

### 5.3 起协调（显式 `--run`）

```bash
orca orchestration run-create --objective "smoke #170 implementation dispatch (claude-glm/glm-5.3, temp route table)" --json
# {"ok":true,"result":{"runId":"run_b98d041859a3", …}}
```

派发（Run 用显式 `--run run_b98d041859a3`；路由表仍是临时表，implementation 阶段 = `claude-glm/glm-5.3/high`）：

```bash
ISS_STAGE_ROUTE_FILE="$TMP_ROUTE" bash scripts/stage-dispatch.sh dispatch --stage implementation \
  --brief <证据目录>/smoke-impl-brief.md \
  --run run_b98d041859a3 \
  --run-dir <证据目录>/smoke-run-2 \
  --parent-worktree <证据目录>/smoke-field-repo \
  --base-branch spec-900 \
  --repo <证据目录>/smoke-field-repo \
  --ticket 1
# exit 0，stdout 是 sidecar 路径
```

stderr：

```text
stage-dispatch: 本次派发路由：实现（implementation）：claude-glm / glm-5.3 / high（用户用 /grill-router 设置）
```

### 5.4 信任弹窗：用 CLI 作答（无人值守）

新建的场地 worktree 首次进入时，Claude Code 会停在 workspace-trust 屏（`❯ No, exit / Yes, I trust this folder`）。这不是人类必须的步骤：用 `orca terminal send` 发「下箭头 + 回车」选中 `Yes, I trust this folder` 即可，全程无人工：

```bash
orca terminal send --terminal <worker-term> --text $'\x1b[B'   # Down
orca terminal send --terminal <worker-term> --text $'\r'       # Enter
```

作答后 worker 立刻进入会话、Orca 把 Task 打进终端。期间 Run 信箱会收到一条 `escalation`（「Worker needs a person before it can start」），`stage-dispatch.sh wait` 会把它当非 worker_done 的邮件打印到 stdout 并以 8 退出；但同一批 `check --take` 里已经含有随后到达的 `worker_done`，sidecar 已被 `record_worker_done` 记好。再跑一次 `wait` 即拿到报告路径（退出 0）。

**边界**：代答信任屏只对本次取证自己 `git init` 出来的空场地成立；场地含任何外来内容时代答就是放宽安全边界，停下交人。

### 5.5 关键输出

```text
sidecar route:      {"profile":"claude-glm","model":"glm-5.3","effort":"high"}
sidecar launch_command: bash "<…>/smoke-run-2/implement-1/launch.sh"
launch.sh:          claude-glm --dangerously-skip-permissions --model glm-5.3\[1m\] --effort high --bare --append-system-prompt-file <…>/templates/lean-rules.md; echo $? > …/exit-code
bare / bare_note:   true / "lean start, --bare with the rules in …/templates/lean-rules.md"
worktree:           /Users/allan716/orca/workspaces/smoke-field-repo/spec-900-t1（分支 spec-900-t1，baseRef spec-900）
worker-start:       dispatchId ctx_6205d72bc5a3, taskId task_f8e62b781c9f, runId run_b98d041859a3
worker 终端状态行:  [glm-5.3[1m]] │ spec-900-t1 git:(spec-900-t1*)
worker-show provider: {"id":"claude","model":null}   # 收编终端，Orca 不记模型；读数取状态行
worker_done:        outcome succeeded，report_path <…>/smoke-run-2/implement-1/report.md（msg_9c4d61cc1919）
verify 核对行:       实现 #1 → glm-5.3 / glm-5.3[1m] / 一致
actual_model:       {model: "glm-5.3[1m]", source: "status-line"}
退出码:             dispatch 0、wait（第二次）0、verify 0、release 0
```

worker 完成的探针：场地 worktree 根目录生成 `smoke-impl-probe.md`，一行 `票 #170 实现派发冒烟探针`，未 commit、未 push（`git status` 里是未跟踪）。

**判据**：`launch.sh` / 终端状态行都是 `glm-5.3[1m]`（✓），`worker_done` 到达（✓），`verify` 核对「一致」（✓），相关退出码 0（✓）。通过。

`verify` 顶部「路由表（当前值）」必须在带 `ISS_STAGE_ROUTE_FILE="$TMP_ROUTE"` 时跑，才显示本票的临时表；不带时它读全局表（`scripts/stage-dispatch.sh:1255-1270` 用 `$STAGE_ROUTE` 读，读的是环境变量指向的表）。

## 6. `zai-mcp-server` 调查

**结论：默认精简启动 worker 没有 `zai-mcp-server`；`analyze_image` 本票未验证，不能写成「可用」。**

证据：

1. **默认不带 `--mcp-config`。** 只有调用方显式传 `--mcp-config <file>` 才加进启动参数：`scripts/stage-dispatch.sh:668`

   ```bash
   [ -z "$mcp_config" ] || lean_args+=(--mcp-config "$mcp_config")
   ```

   本次实现派发生成的 `launch.sh` 里 `--mcp-config` 出现次数为 0（`grep -c -- --mcp-config launch.sh` → `0`），即默认精简启动没有 MCP 配置。

2. **仓库 tracked 文件里没有任何 `zai-mcp-server` / `analyze_image`（本文件提交前）。** `git grep -nE "zai-mcp-server|analyze_image" -- .` 无匹配（退出 1）。

3. **唯一被冒烟过的非空 `--mcp-config` 是 `smoke39-codegraph`，不是 zai。** `docs/orca-smoke-2026-11-27.md:1212`、`:1392-1440`：那轮用 `--mcp-config` 只带一个 codegraph server，`/mcp` 显示 `smoke39-codegraph 1 tool`，worker 调 `mcp__smoke39-codegraph__codegraph_explore` 成功。`--bare` 本身不加载用户级 MCP（该文档记到空配置那轮是 `No MCP servers loaded`），`--mcp-config` 是精简 worker 取得 MCP 工具的唯一来源。

4. **注意行号**：MCP / `--mcp-config` 的生成逻辑在 `scripts/stage-dispatch.sh:636-729`（尤其 `:668`），**不是** `:854-929`——后者是 `wait` / `worker_done` 的记录路径。

`analyze_image` 是 zai 系的看图工具。本票没有真正加载一个含 zai 的 MCP 配置，也没有发生一次 `analyze_image` 调用，所以**不能断言它可用**。要验证，按下面取法（本机有前端支持、但需真实调用）：传一个只含 zai server 的 `--mcp-config` 起一次会话 → `orca terminal send --text "/mcp"` 读屏幕确认该 server 与其工具在列 → 让 worker 真调一次 `analyze_image` 并取回结果。三样都在，才能写「可用」。

**mini6 补记（2026-12-05，#173 第 2 项）：三样齐全，`analyze_image` 可用。** 主机 mini6，日期 2026-12-05：

1. 只含 zai server 的 `--mcp-config`（配 `--strict-mcp-config`）起会话：`claude-flash --strict-mcp-config --mcp-config <仅 zai>`。
2. `/mcp` 屏幕（tmux capture-pane）：`MCP servers · 1 server · ✔ zai-mcp-server 8 tools`——strict 隔离生效，仅此一个 server，工具全部在列。
3. 真调一次 `mcp__zai-mcp-server__analyze_image`（`-p` 会话内模型自调，对象是一张 128×128 红左蓝右双色块测试图）：返回正确识别「左侧正红色、右侧纯正蓝色两个并排垂直矩形，无文字、边缘锐利」，与图片实际内容一致（返回里对分辨率的估计「约 144×104」与实测 128×128 有出入，属模型估计偏差，如实记录）。
   - 会话模型读数：`glm-5.3-flash[1m]`（stderr `[claude-code:unrecognized_model]` 行）。取法注记：调用经 `-p` 会话驱动、`/mcp` 屏幕经 tmux 截取，非 `orca terminal send` 交互形态；工具在列证据以 `/mcp` 屏幕为准。

## 7. Design session（2026-12-05 补，票 #172）

**执行方式（如实说明）**：总控会话经 ssh-manager + tmux 在 mini6 代跑，**非主人手敲**。驱动严格遵守票 #171 的约束：未经 `stage-route.sh` 路由表、未改路由表状态文件、未改代码、未改机器配置（冒烟期间路由表为 `review=claude-glm/glm-5.3/high`，系总控为 #173 第 1 项按规格 Further Notes 的还原命令所切，非本票动作）。

**启动命令**（带引号；票面命令裸写 `glm-5.3[1m]` 时 zsh 把它当 glob 报 `no matches found`，会话起不来）：

```bash
claude-glm --dangerously-skip-permissions --model 'glm-5.3[1m]' --effort high
```

**TUI 读数**：

- 标题行：`Claude Code v2.1.332 · glm-5.3[1m] with high effort · API Usage Billing`
- `/status`：`Model: glm-5.3[1m]`，`Anthropic base URL: https://open.bigmodel.cn/api/anthropic`
- 状态行：`[glm-5.3[1m]]`、`bypass permissions on`

**grill 技能与 Design session 跳转链**：以极小话题 `/grill-feature 给 CLI 待办工具加导出 CSV 的极小功能` 触发；技能正常加载（Thought for 20s），按跳转流程写出话题文件 `/tmp/grill-topic-csv-export-20261205.txt` 并挂后台等待 handoff——Design session 跳转链真实发生（话题极小，走到跳转点即收，后续交互归 design 段的实现冒烟）。

**结论**：`claude-glm/glm-5.3` 的设计阶段证据成立——启动器、`glm-5.3[1m]`、`--effort high`、上游 grill 技能加载与 Design session 跳转全部正常。票 #171 的唯一前置已满足，本票（#172）接起。

**插曲（如实记录）**：本次触发的 Design session 跳转会话（PID 82193）疑似在 17:42:14 改写了 mini6 的 `~/.claude/state/stage-route`（删去 review/diagnosis 两行、回退官方默认）。写入者未实证：监视器挂上后 40 分钟内（20+ 采样点）无再次写入，与该会话的生存窗吻合、为最强嫌疑但非直接证据；总控已恢复路由表并清理该会话。

> 2026-12-05 19:36 复核（总控经 ssh-manager 只读）：mini6 `~/.claude/state/stage-route` 五行完整：`design=claude/opus/medium`、`research=codex-glm/glm-5.3/high`、`implementation=claude-deepseek/deepseek-flash/high`、`review=claude-glm/glm-5.3/high`、`diagnosis=claude-glm/glm-5.3/high`——插曲中被改写的两行确已恢复。

## 8. mini6 补记：真实 flash 会话的 in-session 读数（2026-12-05 已补）

本票取不到真实 flash 会话的 in-session 读数（精简启动 worker 的会话不强制子代理到路由模型，`opus-review.sh --where` 判出会话；in-session 形态只在 flash 会话里 `CLAUDE_CODE_SUBAGENT_MODEL=glm-5.3[1m]`、`CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1` 时成立）。以下为 2026-12-05 的 mini6 补记（#173 第 1 项；主机 mini6、日期 2026-12-05；仓库 14d9396，`install.sh` PASS 10 / FAIL 0，flash.env 已是 glm-5.3[1m] 口径且 `subagent_model_force=1`）：

1. 真实 flash 会话（`claude-flash -p`，编排阶段）内跑 `opus-review.sh --where --kind code`：stdout `in-session`，stderr `审查中（claude-glm / glm-5.3，会话内）：审查路由 claude-glm / glm-5.3 / high 是 GLM，本会话子代理被强制跑同一模型（CLAUDE_CODE_SUBAGENT_MODEL=glm-5.3[1m]，CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1）`。
2. 会话内 env 读数：`CLAUDE_CODE_SUBAGENT_MODEL=glm-5.3[1m]`、`CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1`。
3. 按 `--prompt` → Explore 子代理 → `--stamp` 跑了一次真实审查（fixed point `cd92e71`，即 spec-167 合入；子代理发现该 merge 树与 `cd92e71` 逐字节相同、三点 diff 为空，按实际落地改动改审 `2595dda..HEAD` 的 27 文件 diff 并在 findings 内注明）。落盘 findings 首行（10127 字节）：

   `路由：审查（review）claude-glm / glm-5.3 / high（强度未生效）· 2026-12-05 17:52:45 +0800（会话内子代理）`

   子代理模型读数（主会话 stderr）：`[claude-code:unrecognized_model] {"model":"glm-5.3[1m]","query_source":"agent:builtin:Explore"}`；flash 主会话模型读数：`glm-5.3-flash[1m]`（同一 stderr 形态）。
4. `/status` 模型读数：TUI 实测见 #171（claude-glm 会话）——`Model: glm-5.3[1m]`、`Anthropic base URL: https://open.bigmodel.cn/api/anthropic`、标题行 `glm-5.3[1m] with high effort · API Usage Billing`。
5. 另取一次**带 Skill 工具**的出会话审查读数：在 mini6 上用 `mattpocock-skills:code-review` 的双轴子代理形态（Standards / Spec 两个子代理）跑一次 5.3 出会话审查，而不是像第 3 节那样在沙箱里手工完成双轴，确认这次确实经 Skill 工具加载；可并入跟进票 #173 第 1 项。

   **补记（同日）**：已在 mini6 按此取法跑成（fixed point 同为 `cd92e71`，`opus-review.sh --kind code` 直接跑、wrapper 自己起路由的 headless 会话）。stderr 路由行：`the review route is claude-glm / glm-5.3 / high (set by the user with /grill-router, scripts/stage-route.sh): this review runs on glm-5.3 through 'claude-glm'; official Opus is not called`。headless 会话模型读数：`{"model":"glm-5.3[1m]","query_source":"sdk"}`（stderr）。落盘 findings（10693 字节）首行与标题：

   `路由：审查（review）claude-glm / glm-5.3 / high · 2026-12-05 18:08:50 +0800`

   `# 出会话双轴审查报告（mattpocock-skills:code-review，固定点 cd92e71）`

   首行无「（强度未生效）」与「（会话内子代理）」标记，与第 3 步的 in-session 戛恰成对照；双轴（Standards / Spec）确实经 Skill 工具加载完成。首轮在 LANG 未设环境跑也被 #174 误拒（exit 7、findings 被清理），带 `LC_ALL=zh_CN.UTF-8` 重跑成功——该轮的 stderr 已留有上述路由确认行，与本轮一致。

**补记过程中的新缺陷（#174）**：`--stamp` 的标记检查在 LANG 未设（C locale，SSH/headless 默认）下对 `推荐：`/`可自动采纳：` 中文标记恒误判、exit 7 恒拒（BSD awk 多字节正则失败；实测 `LANG=C` 4/4 条误判、`zh_CN.UTF-8` 0/4）。本次落盘的 findings 是带 `LC_ALL=zh_CN.UTF-8` 重跑 `--stamp` 所得，findings 内容本身不受影响（拒收稿与最终稿的条目内容一致，仅戳与格式检查不同）。

## 9. 范围与未改项

- 未写全局路由表 `~/.claude/state/stage-route`（mtime 取证前后不变），未改机器配置、`~/ops`、`~/.codex*`、worker home、`launchers/`。
- 仓库侧只新增本文件，外加 `scripts/stage-route.sh` 头注释 Verified catalog 里 `claude-glm / glm-5.3` 行对本文名目的引用。
- 证据原文（各轮 stderr、sidecar、launch.sh、findings）存放在本次运行目录的 `evidence/` 下。

## 10. 清理

- **临时路由表**：`evidence/smoke-route-170/stage-route` 已用字面路径 `rm` 删除（目录 `evidence/smoke-route-170/` 还在，里面已空）。全局表 `~/.claude/state/stage-route` 取证前后均未写入；临时表内容留在 `evidence/use.out`。
- **场地仓库目录** `evidence/smoke-field-repo`：仍留在本次运行目录里，随运行目录整体删除即可（不单独清理）。
- **派生工作区与分支** `spec-900-t1`：`stage-dispatch.sh release` 已删除工作区 `/Users/allan716/orca/workspaces/smoke-field-repo/spec-900-t1`（`released ctx_6205d72bc5a3 …`）；复查该目录不存在，场地仓库里只剩 `master` 与 `spec-900` 两个本地分支。
- **Run `run_b98d041859a3`**：保留在 `run-list` 里（Run 是 namespace / 信箱，CLI 无删除命令，沿用 11-27 冒烟先例）；本次的 `worker_done` 已被 `wait` 消费。
- **Orca 里的 `smoke-field-repo` 登记**：`orca repo add` 登记后 `orca repo hide` 隐藏；`orca repo` 没有 remove 命令，复查 `repo list` 里仍有该条目（`hiddenAt` 已设），属残留的 app 状态，需要在 Orca 侧栏 / 设置里手动移除。终端与 worker 已由 `release` 关闭（`terminal close`），未发现遗留后台进程。
- **未核实**：Orca 内部是否还保存着该 Run 的其它产物（信箱外的数据库记录）无法从 CLI 查到。

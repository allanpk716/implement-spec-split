# 2026-11-29 冒烟：阶段路由表接 DeepSeek（codex 型 + claude 型）

> 日期：2026-11-29 · 主机：mini6（local）· codex-cli 0.164.0 · 仓库 `/Users/allan716/orca/implement-spec-split`（分支 `spec-102`，基线 `3f93489`）· 票：GitHub #102
> 前置：`DEEPSEEK_API_KEY` / `DEEPSEEK_BASE_URL` / `DEEPSEEK_MODEL` / `DEEPSEEK_REASONING_EFFORT` 四个环境变量在 `~/.zshrc:8-11`；`launchctl getenv DEEPSEEK_API_KEY` 为空，说明它们不在 launchd 环境里，非交互的 launchd 任务看不到。本次所有命令都显式带上这四个变量。

## 0. 结论

1. **codex 型通过。** `codex-worker.sh` 在 `implementation=codex-deepseek/deepseek-flash/low` 上真跑一条「写 `hello.sh` 并运行」的任务：退出 0，`hello.sh` 落盘且可执行，运行输出 `hello`，`status.json` 的 `model` 是 `deepseek-flash`、`thinking` 是 `low`、`profile` 是 `codex-deepseek`。
2. **codex-glm 路径逐字节不变。** 8 组代表性调用（默认、`codex-glm` 路由、显式 `--model`、`--read-only` 调研、`CODEX_WORKER_BASE_URL`、`--mcp`、首段、Resume）改动前后的 codex argv、`status.json` 语义字段逐字节一致（第 1 节）。
3. **claude 型也通过。** `/opt/homebrew/bin/claude-deepseek` 走 DeepSeek 的 Anthropic 兼容端点，同一条 `hello.sh` 冒烟退出 0、产物落盘、输出 `hello`；因此目录里加了 `claude-deepseek/deepseek-flash` 的 implementation 一项，design/review/diagnosis 未冒烟、暂不加。
4. **默认值一个没动。** 六阶段默认路由仍是 GLM / Opus；DeepSeek 只出现在「可以 `/grill-router use ...` 切过去」的已验证目录里。
5. **花费在美分量级。** codex 冒烟 12,860 输入 token（6,784 命中缓存）+ 135 输出；claude 冒烟 1,890 输入 + 2,432 缓存读 + 361 输出。按 deepseek-chat 公开单价估算分别约 $0.0023 和 $0.0011（第 2、3 节）。

## 1. codex-glm 路径不变的对照

**方法。** 改 `scripts/codex-worker.sh` 之前，用假 codex（`scripts/testing/fake-codex.sh`）把 8 组代表性调用的 codex argv 记进 JSONL，同时记下 `status.json`；改完后用同一脚本重跑，逐字节 diff。路径、run dir、时间戳、pid 用 `<WORK>` / `<OUT>` 归一化后比较。

**脚本。** `/tmp/golden-codex-glm/capture.sh`（一次性，未入仓库），对每组调用执行：

```bash
env -u FLASH_ORCHESTRATOR ISS_STAGE_ROUTE_FILE=<table> CODEX_WORKER_HOME=<scratch> \
  CODEX_WORKER_CODEX=scripts/testing/fake-codex.sh CODEX_WORKER_SKIP_PREFLIGHT=1 \
  FAKE_CODEX_SCENARIO=<ok|busy-forever> FAKE_CODEX_ARGS_LOG=<out>.args.jsonl \
  scripts/codex-worker.sh --cwd <cwd> --brief <brief> --run-dir <run> \
    --retries 0 --time-limit 120 --idle-timeout 20 --no-slot [额外参数]
```

**8 组调用。**

| 组 | 路由表 | 额外参数 | 覆盖的路径 |
|---|---|---|---|
| default | `/dev/null`（全默认） | — | implementation 默认 `claude-glm/glm-5.4/high`，经 codex-glm 跑 |
| codex-glm-route | `implementation=codex-glm/glm-5.3/medium` | — | 路由压过默认，`-m glm-5.3` / `medium` |
| default-model | `/dev/null` | `--model glm-5.3` | 默认路由上显式 `--model` |
| research-readonly | `research=codex-glm/glm-5.3/high` | `--read-only` | 调研阶段 + 只读指纹 |
| base-url | `/dev/null` | `CODEX_WORKER_BASE_URL=https://example.invalid/v1` | provider 端点覆盖 |
| mcp | `/dev/null` | `--mcp alpha` | MCP 覆盖参数 |
| resume-first | `/dev/null` | `--time-limit 4`（busy-forever） | 首段超时 |
| resume-second | `/dev/null` | `--resume` | Resume 的 argv 顺序（`resume <thread_id> -` 在 exec 级参数之后） |

**结果。**

```text
$ for f in baseline/*.args.jsonl; do diff -q "$f" "after/$(basename "$f")" || echo DIFF; done
IDENTICAL base-url.args.jsonl
IDENTICAL codex-glm-route.args.jsonl
IDENTICAL default-model.args.jsonl
IDENTICAL default.args.jsonl
IDENTICAL mcp.args.jsonl
IDENTICAL research-readonly.args.jsonl
IDENTICAL resume-first.args.jsonl
IDENTICAL resume-second.args.jsonl
```

`status.json` 的 `status` / `model` / `thinking` / `profile` / `segments` / `read_only` 六个字段也逐组一致，例如：

```text
default            {"status":"ok","model":"glm-5.4","thinking":"high","profile":"claude-glm","segments":1}
codex-glm-route    {"status":"ok","model":"glm-5.3","thinking":"medium","profile":"codex-glm","segments":1}
research-readonly  {"status":"ok","model":"glm-5.3","thinking":"high","profile":"codex-glm","segments":1,"read_only":true}
resume             {"status":"ok","model":"glm-5.4","thinking":"high","profile":"claude-glm","segments":2}
```

`scripts/selftest-codex.sh --only V1` 另有两条断言守住这条边界：`a codex-glm route keeps model_provider=custom`、`a codex-glm route has no deepseek provider argument`。

## 2. codex 型冒烟（真钱）

### 2.1 配置

`~/.codex/config.toml` 追加（备份 `~/.codex/config.toml.bak-deepseek`；worker home `~/.codex-worker/config.toml` 同一段，备份 `config.toml.bak-deepseek`）：

```toml
# ---- DeepSeek (2026-11-29, issue #102): OpenAI Responses API; the key comes from DEEPSEEK_API_KEY (env_key) ----
[model_providers.deepseek]
name = "DeepSeek"
base_url = "https://api.deepseek.com"
env_key = "DEEPSEEK_API_KEY"
wire_api = "responses"
stream_idle_timeout_ms = 120000
stream_max_retries = 2
```

`~/.codex/models.json` 与 `~/.codex-worker/models.json` 各加一条 `deepseek-flash`（`context_window` 1,048,576，`supported_reasoning_levels` low/medium/high/xhigh），否则 codex 会报 `Model metadata for deepseek-flash not found` 并退回 fallback 元数据。key 只经 `env_key` 读环境，`config.toml` 里没有 key 明文。

### 2.2 端点探针（不计费或极少）

```bash
$ curl -sS https://api.deepseek.com/models -H "Authorization: Bearer $DEEPSEEK_API_KEY"
{"object":"list","data":[
 {"id":"deepseek-flash","name":"DeepSeek-V4.1-Flash","context_window":1048576,"max_output_tokens":393216,
  "input_modalities":["text","image"],"effort":{"supported_levels":["low","high","max"],"default_level":"high"},...},
 {"id":"deepseek-v4-pro","name":"DeepSeek-V4-Pro","context_window":1048576,...}]}
```

`POST /responses` 对 `reasoning.effort` 取 low / medium / high / xhigh / max 各发一次 16-token 请求，五次都返回 `status: completed`（max 那次只是 `max_output_tokens` 截断，不是报错）。codex 0.164 的二进制里明确写着 `` `wire_api = "chat"` is no longer supported ``，所以只能用 `responses`。

### 2.3 冒烟命令

临时路由表（不动真实表）：

```bash
SMOKE=/tmp/deepseek-smoke-codex-20261129-102522
printf '%s\n' 'implementation=codex-deepseek/deepseek-flash/low' > "$SMOKE/stage-route"
cat > "$SMOKE/brief.md" <<'BRIEF'
# 任务：最小冒烟

在当前目录创建 `hello.sh`：第一行 `#!/bin/sh`，第二行 `echo hello`。给它加可执行权限，然后运行它，确认输出 `hello`。

只做这一件事，不要创建别的文件，不要改其他东西。最后用一句话报告你做了什么、看到了什么输出。
BRIEF
```

```bash
cd /Users/allan716/orca/workspaces/implement-spec-split/fix102
env -u FLASH_ORCHESTRATOR ISS_STAGE_ROUTE_FILE="$SMOKE/stage-route" \
  DEEPSEEK_API_KEY="$DEEPSEEK_API_KEY" DEEPSEEK_BASE_URL="$DEEPSEEK_BASE_URL" \
  bash scripts/codex-worker.sh --cwd "$SMOKE/cwd" --brief "$SMOKE/brief.md" --run-dir "$SMOKE/run" \
  --time-limit 300 --idle-timeout 120 --retries 0 --no-slot
```

**输出。**

```text
WRAPPER_EXIT=0
---- wrapper.err
codex-worker: 阶段路由生效：实现（implementation）：codex-deepseek / deepseek-flash / low；复位 /grill-router use implementation=claude-glm/glm-5.4/high
---- status.json（节选）
{
  "status": "ok",
  "attempts": 1,
  "segments": 1,
  "duration_s": 5,
  "model": "deepseek-flash",
  "thinking": "low",
  "profile": "codex-deepseek",
  "session_id": "01a2251f-2039-7612-a79b-668d7a8e77f7",
  "new_commits": 0,
  "dirty": false,
  "result_file": ".../run/result.md"
}
---- result.md
我在当前目录创建了 `hello.sh`（内容为 `#!/bin/sh` 和 `echo hello`），并给它添加可执行权限，运行后输出 `hello`。
---- cwd
-rwxr-xr-x  1 allan716  wheel  21 Nov 29 10:25 hello.sh
---- hello.sh
#!/bin/sh
echo hello
---- 运行
$ "$SMOKE/cwd/hello.sh"
hello
hello_exit=0
```

**判据：通过。** 交付产物落盘（`hello.sh`，可执行位在），运行输出 `hello`，`status.json` 的 `model` / `thinking` / `profile` 与路由一致，`attempts` 1、`duration_s` 5。

**token 与花费。** `turn.completed.usage`：

```json
{"input_tokens":12860,"cached_input_tokens":6784,"cache_write_input_tokens":0,
 "output_tokens":135,"reasoning_output_tokens":0}
```

按 DeepSeek 公开的 deepseek-chat 单价估算（输入未命中 $0.27/M、命中 $0.07/M、输出 $1.10/M；deepseek-flash 的实际单价未在文档里查到，这里只给量级）：

```text
(12860-6784) × 0.27/M + 6784 × 0.07/M + 135 × 1.10/M
= 0.00164 + 0.000475 + 0.000149 ≈ $0.0023（约 0.23 美分，¥0.016）
```

## 3. claude 型冒烟（真钱）

### 3.1 启动器

`/opt/homebrew/bin/claude-deepseek`（新建，`zsh -n` 通过）：

```zsh
#!/bin/zsh
# Claude Code 走 DeepSeek：Anthropic 兼容端点，密钥取自 DEEPSEEK_API_KEY（不落盘、不进仓库）。
# 与 claude-glm 同形态（issue #102）：子命令原样透传，只给会话注入 DeepSeek 专用设置。
KEY="${DEEPSEEK_API_KEY:-}"
[[ -n $KEY ]] || { print -u2 "claude-deepseek: 未设置 DEEPSEEK_API_KEY"; exit 1; }
export ANTHROPIC_BASE_URL="https://api.deepseek.com/anthropic"
export ANTHROPIC_AUTH_TOKEN="$KEY"
unset ANTHROPIC_API_KEY
# 端点可用型号（2026-11-29 查 /models）：deepseek-flash、deepseek-v4-pro。
# Claude Code 的 opus / sonnet / haiku 档位都映射到 deepseek-flash；--model 仍可覆盖。
export ANTHROPIC_DEFAULT_OPUS_MODEL="${DEEPSEEK_MODEL:-deepseek-flash}"
export ANTHROPIC_DEFAULT_SONNET_MODEL="${DEEPSEEK_MODEL:-deepseek-flash}"
export ANTHROPIC_DEFAULT_HAIKU_MODEL="${DEEPSEEK_MODEL:-deepseek-flash}"
# 1M 上下文：Claude Code 对非 claude- 模型默认按 200k 算，这里按端点公布的窗口放宽。
export CLAUDE_CODE_MAX_CONTEXT_TOKENS="${CLAUDE_CODE_MAX_CONTEXT_TOKENS:-1000000}"
# 与官方订阅会话区分：不派 codex worker、不受 delegate-guard 行数限制（同 claude-glm）。
export DELEGATE_GUARD_DISABLE=1
case $1 in  # 管理子命令原样透传，只给会话注入 DeepSeek 专用设置
  agents|attach|auth|auto-mode|doctor|gateway|import|install|logs|mcp|plugin|plugins|purge|project|respawn|rm|setup-token|stop|kill|ultrareview|review|update|upgrade) exec /opt/homebrew/bin/claude "$@" ;;
esac
exec /opt/homebrew/bin/claude "$@"
```

端点探针（两种鉴权头都通）：

```bash
$ curl -sS -X POST https://api.deepseek.com/anthropic/v1/messages \
  -H "Authorization: Bearer $DEEPSEEK_API_KEY" -H 'anthropic-version: 2023-06-01' \
  -H 'content-type: application/json' \
  -d '{"model":"deepseek-flash","max_tokens":16,"messages":[{"role":"user","content":"Reply with the single word: ok"}]}'
{"id":"...","type":"message","role":"assistant","model":"deepseek-flash",
 "content":[{"type":"thinking",...},{"type":"text","text":"ok"}],"stop_reason":"end_turn",...}
```

### 3.2 冒烟命令

```bash
SMOKE=/tmp/deepseek-smoke-claude-20261129-102605
mkdir -p "$SMOKE/cwd"
cat > "$SMOKE/brief.md" <<'BRIEF'
在当前目录创建 `hello.sh`：第一行 `#!/bin/sh`，第二行 `echo hello`。给它加可执行权限，然后运行它，确认输出 `hello`。

只做这一件事，不要创建别的文件，不要改其他东西。最后用一句话报告你做了什么、看到了什么输出。
BRIEF
cd "$SMOKE/cwd" && claude-deepseek --model deepseek-flash --dangerously-skip-permissions \
  --output-format json -p "$(cat "$SMOKE/brief.md")" > "$SMOKE/result.json" 2> "$SMOKE/stderr.log"
```

**输出。**

```text
exit=0
---- cwd
-rwxr-xr-x  1 allan716  wheel  21 Nov 29 10:26 hello.sh
---- hello.sh
#!/bin/sh
echo hello
---- 运行
$ "$SMOKE/cwd/hello.sh"
hello
hello_exit=0
---- result.json（节选）
{"duration_api_ms":2928,"stop_reason":"end_turn",
 "total_cost_usd":0.019691,
 "usage":{"input_tokens":1890,"cache_creation_input_tokens":0,"cache_read_input_tokens":2432,
          "output_tokens":361,"output_tokens_details":{"thinking_tokens":96}},
 "modelUsage":{"deepseek-flash":{"inputTokens":1890,"outputTokens":361,
          "cacheReadInputTokens":2432,"costUSD":0.019691,"contextWindow":1000000,
          "maxOutputTokens":32000,"costBasis":"unknown"}},
 "permission_denials":[],"num_turns":3,"subtype":"success",
 "result":"我在当前目录创建了 `hello.sh`，其中第一行是 `#!/bin/sh`，第二行是 `echo hello`，并给它加了可执行权限；运行后输出为 `hello`。"}
---- stderr
[claude-code:unrecognized_model] {"model":"deepseek-flash","query_source":"sdk"}
```

**判据：通过。** 退出 0，`hello.sh` 落盘且可执行，运行输出 `hello`，结果文本与任务一致。`unrecognized_model` 只是 Claude Code 对非 `claude-` 型号的提示，不影响请求。

**token 与花费。** 输入 1,890 + 缓存读 2,432 + 输出 361。按同一套 deepseek-chat 单价估算约 $0.0011（约 0.11 美分）；Claude Code 自己报的 `total_cost_usd: 0.019691` 的 `costBasis` 是 `unknown`（它按内置价目表算，不是 DeepSeek 的实际账单），只作参考。

## 4. 测试

```bash
bash scripts/test-stage-route.sh      # 520 passed, 0 failed（481 基线 + 39 新用例）
bash scripts/test-stage-dispatch.sh   # 592 passed, 0 failed（590 基线 + 2 新用例：claude-deepseek 的 implementation 派发）
bash scripts/selftest-codex.sh --only V1   # 202 checks passed（本次新增 21 项；假 codex，不花 token）
bash scripts/selftest-codex.sh --only L1   # OK: all checks passed（真 GLM，codex answered on glm-5.4）
bash -n scripts/stage-route.sh scripts/codex-worker.sh scripts/selftest-codex.sh
```

端点探针共 7 次，都是 16 token 级的请求：2.2 节 `/models` 1 次、`/responses` 5 次（low / medium / high / xhigh / max 各一次），3.1 节 `/anthropic/v1/messages` 1 次。L1 那一次真 GLM 调用的 token 与成本没有单独记录。

新增用例覆盖：

- `test-stage-route.sh`：`codex-deepseek` 与 `claude-deepseek` 的目录校验（research/implementation 接受、design/review/diagnosis 拒绝、未列模型拒绝、`max` 拒绝）、`--launch` 输出（codex-deepseek 带 `-c model_provider=deepseek`，claude-deepseek 是 `claude-deepseek -p --model ... --effort ...`）。
- `selftest-codex.sh` V1：provider 选择（`model_provider=deepseek`、`model_providers.deepseek.stream_*`、无 `model_provider=custom`）、`DEEPSEEK_BASE_URL` 覆盖与 `CODEX_WORKER_BASE_URL` 优先级、缺 `DEEPSEEK_API_KEY` 退出 64 且不启动 codex、模型不在档案里退出 64、Resume 保持 provider、codex-glm 路径仍走 `custom`。

## 5. 偏离与留待另票

- **改了 `scripts/stage-dispatch.sh`（票面文件清单之外）。** `claude-deepseek` 的 implementation 路由要能被派发模块接受，必须把 `check_interactive_launcher` 的白名单从 `claude|claude-glm|claude-flash` 扩到含 `claude-deepseek`；不改的话 stage-route 接受、派发时以「cannot run an interactive worker」退出 64，目录项不可用。顺带把错误信息里的「codex-glm runs headless」改成「codex profiles run headless」，头注释同步。只改了这一处 + `test-stage-dispatch.sh` 的 2 个对应断言（592 = 590 + 2）。
- **`--launch` 的 codex-deepseek 多一个 `-c model_provider=deepseek`。** 票面的档案表只写了 `-m <model>` 和 `-c model_reasoning_effort=<effort>`；不加 provider 参数的话，`codex --launch` 会落到机器默认的 `custom`（GLM）provider 上，模型名对不上。这是为了让启动命令真的跑在 DeepSeek 上，已在 `stage-route.sh` 头部的档案表里写明。
- **claude 型只加了 implementation 一项。** 冒烟只覆盖了「写一个 hello.sh」这种实现型任务；design/review/diagnosis 要分别起 Design session、跑 `opus-review.sh --kind code|diagnose` 才算验证，本次没做，所以目录里不列。票面允许「先只加 implementation」，这里按这个落地。
- **claude 型冒烟没测 `--effort`。** 3.2 节的命令行只传了 `--model deepseek-flash`，没有像路由的 `--launch` 形态那样带 `--effort <强度>`；`--effort` 对 DeepSeek 的 Anthropic 兼容端点是否生效、生效到什么程度，本次没有验证（已知限制）。
- **`claude-deepseek` 的 design/review/diagnosis、`deepseek-v4-pro`、以及 `max` 强度的实际效果**都留待另票。
- **环境变量来源。** 四个 `DEEPSEEK_*` 只在 `~/.zshrc` 里，`launchctl getenv` 为空；非交互的 launchd 任务（例如常驻的 find-next）如果直接起 worker，会拿不到 key。wrapper 在 `codex-deepseek` 路由上缺 key 时退出 64 并点名 `DEEPSEEK_API_KEY`，不会静默跑到别的 provider 上。要让 launchd 任务也用，需要另外把变量放进 launchd 环境（`launchctl setenv` 或 plist 的 EnvironmentVariables），这不在本票范围。
- **models.json 是机器本地文件。** `deepseek-flash` 的条目加在 `~/.codex/models.json` 与 `~/.codex-worker/models.json`（各备份 `.bak-deepseek`），不在仓库里；重跑 `scripts/setup-worker-home.sh` 会从 `~/.codex/models.json` 复制过去（本次用 `--to /tmp/worker-home-preview` 预览过，diff 只有路径和这一段 provider）。

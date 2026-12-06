# 实测：train3060（Windows 10 + Git Bash）安装与 7 组合最小派发（票 #114 冒烟一）

> 日期：2026-12-06 · 主机：train3060（Win10 Pro 19045，Git Bash 2.45.1，Orca CLI 1.4.290）· 代码基线 main `844913d`（含冒烟现场修复 `90a50b7`）
> 执行方式：经 ssh-manager（mini6 → train3060），全部命令由主会话（claude-flash 总控）执行；密钥全程未回显。
> 临时场地：`C:/Users/allan716/.cache/iss-smoke-114/`（repo=空 git 仓库 + `spec-114` 集成分支；运行目录 `runs/<组合>/`）。路由表经 `stage-route.sh use` 逐组合切换（全局表，冒烟前为 no-claude-subscription 预设）。

## 0. 结论

1. **安装与自检通过**：main ff 到 77ba06e，`install.sh` PASS 7 / WARN 3 / FAIL 0（3 个 WARN 为 grill-feature/grill-map/grill-router 的 junction 在 Git Bash 会话内自动建失败，手工 `mklink /J` 补齐后重跑 install 为 PASS 10 / WARN 0 / FAIL 0）；`doctor.sh` PASS 11 / WARN 2 / FAIL 0（无 FAIL）。
2. **codex 系 3 组合通过**（`codex-worker.sh` 最小 Brief，`status.json` 均 `ok`、exit 0）：codex-glm/glm-5.3、codex-glm/glm-5.4、codex-deepseek/deepseek-flash。worker home 改造为智谱直连（`open.bigmodel.cn/api/v1`，responses）+ `[model_providers.deepseek]` 段（env_key=DEEPSEEK_API_KEY，运行时从 `~/.config/implement-spec-split/keys/deepseek` 注入），均实测可用。
3. **claude 系 Orca worker 链路打通**：claude-glm/glm-5.4 与 claude-deepseek/deepseek-flash 两个组合经 `stage-dispatch.sh dispatch --stage implementation` 完整走通 worktree create → worker-start → launch.sh → claude 执行 → worker_done（Orca dispatch 结算 succeeded）。claude-deepseek 组合的 `wait` 正常收到 worker_done 并打印 report 路径；claude-glm/glm-5.4 组合的 worker_done 实际送达（Orca 侧 succeeded、worker 终端屏幕可见 `lifecycle=completed`）但 `wait` 的 check 轮询未读到（观察项 O4）。
4. **目录门禁按设计工作**：`claude-flash/glm-5.4`（仅 design）与 `claude-flash/glm-5.3-flash`（仅 orchestration 锁定）对 implementation 的 `use` 均被正确拒绝（退出 64，拒绝信息列出合法组合）。两组合的 implementation 派发因此按目录规则「不可跑」而非「失败」；glm-5.3-flash 的编排槽位由 `openclaude` 垫片验证覆盖（doctor PASS「openclaude 接到 claude-flash」）。
5. **两处 Windows/CI 问题当场修复**（`90a50b7`、`844913d`，均已推送并红绿验证）：launcher 同目录 claude.exe 被整目录排除（Windows native 安装形态）；CI 的 design-session 夹具缺假 claude/claude-flash、doctor keeper 断言未固定平台。

## 1. 环境准备

- `git fetch origin && git merge --ff-only origin/main`：77ba06e（#112 已含）。工作区干净。
- `./install.sh`：首跑 PASS 7 / WARN 3 / FAIL 0——三个 WARN 是 junction 建失败（观察项 O1），经 PowerShell `cmd /c mklink /J` 手工补齐 grill-feature/grill-map/grill-router 后重跑：PASS 10 / WARN 0 / FAIL 0。
- `./scripts/doctor.sh`：PASS 11 / WARN 2 / FAIL 0（观察项 O2 的「技能目录」WARN 与紧随的「5 个技能就位」PASS 并存；keeper WARN 按票面不装 keeper，跳过）。

## 2. 密钥与 worker home

- 密钥：mini6 `~/.config/implement-spec-split/keys/{zhipu,deepseek}` 经 ssh-manager `upload_file` 直传 train3060 同路径（2 文件 84 字节，不经命令行）；`icacls /inheritance:r /grant:r allan716:F` 收紧，仅所有者可读。
- worker home：`setup-worker-home.sh` 生成后 config 仍指向 cc-switch 代理 127.0.0.1:15722（脚本只复制不改端点，属预期）；按票面「直连智谱」要求重写为 `base_url = "https://open.bigmodel.cn/api/v1"` + `experimental_bearer_token`（运行时从 keys/zhipu 读）+ `[model_providers.deepseek]`（照 mini6 段落：env_key、responses、stream_idle_timeout_ms=120000、stream_max_retries=2）+ 复制 cc-switch-model-catalog.json。备份 `config.toml.bak-smoke114`。

## 3. codex 系 3 组合（codex-worker.sh）

每组合：`stage-route.sh use implementation=<组合>/high` → `codex-worker.sh --cwd <repo> --brief brief.md --run-dir runs/<组合> --time-limit 900`。任务：运行目录写 hello.txt（内容 ok）、不 commit。

| 组合 | status.json | 证据 |
|---|---|---|
| codex-glm/glm-5.3 | ok，exit 0，model=glm-5.3 | attempts=1，hello.txt 落运行目录 |
| codex-glm/glm-5.4 | ok，exit 0，model=glm-5.4 | attempts=1（glm-5.4 明显慢于 5.3，与既有认知一致） |
| codex-deepseek/deepseek-flash | ok，exit 0，model=deepseek-flash | DEEPSEEK_API_KEY 由环境注入；worker 自行纠错一次 MSYS 路径误写（`C:\c\...` stray 目录，删除被 codex 沙箱拒后绕过），未影响交付（观察项 O5） |

直连智谱端点全链路可用（attempt jsonl 可见 thread.started → agent_message → turn.completed）。

## 4. claude 系 Orca worker（stage-dispatch.sh）

派发前置（本轮现场打通的步骤，规格会话场景由 launch-wave 负责，冒烟手工做了等价动作）：
`orca repo add --path <仓库>`（两个仓库：主 checkout 与临时场地）→ `orca orchestration run-create --objective ... --from <协调终端>` → `orca orchestration run-use --id <run id> --from <协调终端>`；dispatch 与 wait 都在 Orca 协调终端内跑（SSH 直跑 worker-start 报 no_active_sender_terminal / consumer_fenced）。

| 组合 | 结果 | 证据 |
|---|---|---|
| claude-glm/glm-5.4 | ✅ 完整链路 | worktree spec-114-t114-6 建立；worker 终端 `[glm-5.4[1m]]`，21 秒完成；hello.txt=ok；worker_done `msg_3276494c4e3f lifecycle=completed`；Orca dispatch `ctx_486b04249000` 结算 succeeded |
| claude-flash/glm-5.4 | ✅ 门禁正确拒绝 | `use implementation=...` 退出 64：「not in the verified catalog for implementation; use claude-glm/glm-5.4, codex-glm/glm-5.4」 |
| claude-flash/glm-5.3-flash | ✅ 门禁正确拒绝 | 退出 64，拒绝信息列出全部合法 implementation 组合；编排槽位见 doctor PASS「openclaude 接到 claude-flash」 |
| claude-deepseek/deepseek-flash | ✅ 完整链路 + wait 正常 | report.md：hello.txt=ok、仓库零改动；wait 收到 worker_done 打印 report 路径（未超时） |

claude-glm/glm-5.4 的 `release` 被安全机制拒（sidecar 无 worker_done 记录，因 O4）——按 `worker-abandon`（显示 alreadySettled succeeded）+ `orca worktree rm --force` 清理。全部冒烟 worktree（t114~t114-6）与临时终端已清。

## 5. 现场修复（冒烟第 7 步）

1. **`90a50b7` launcher 同目录 claude.exe**：`find_claude()` 原来排除 launcher 自身整个目录；Windows native 安装把 claude.exe 与启动器同装 `~/.local/bin` → 永远找不到（`claude-glm --version` 报「PATH 上找不到 claude」）。修复为先在完整 PATH 找、仅当找到的就是 launcher 自身（同目录+名 claude+`-ef`/`cmp` 同文件或副本）才走原排除回退。test-launchers 91 全绿（新增同目录 stub 用例 + 用例 7 改真自指场景；旧逻辑 3 断言变红）。修复后 train3060 实测 `claude-glm --version` → `2.1.273 (Claude Code)`。
2. **`844913d` CI 两处环境性失败**：test-design-session 夹具缺假 `claude`/`claude-flash`（CI runner 未装，`command -v` 失败 → 135 条失败；夹具补三个假 launcher）；test-doctor 29a/29b 按宿主平台断言 macOS keeper 文案（ubuntu 正确走 Linux INFO 分支被判红；固定 `fake_uname Darwin` + 新增 29d Linux 分支断言）。红绿：HEAD 原脚本 + 干净 PATH 复现 136/3 failed（与 CI 一致），修复后 308/170 全绿。CI 复核见 run（push 844913d 触发）。

## 6. 观察项（未当场修，供后续票参考）

- **O1 junction 自动建失败**：install.sh 在 Git Bash 会话内调 `cmd //c mklink /J` 失败（报错 GBK 乱码，疑似「无效参数/句柄」）；同命令在 PowerShell 会话直接跑成功。SSH 非交互 Git Bash 环境特异。
- **O2 doctor「技能目录」WARN 与 PASS 矛盾**：`[WARN] 技能目录不在 /c/Users/allan716/.claude/skills/implement-spec-split` 与 `[PASS] 本机安装与仓库期望一致（5 个技能就位）` 同屏出现，检测口径不一致。
- **O3 claude trust dialog 的 projects 键格式**：Windows 上 claude 的 `~/.claude.json` projects 键用正斜杠（`C:/Users/...`），反斜杠键不被识别 → 新 worktree 首跑弹信任对话框。无人值守路径需要预写正斜杠键（本次 `hasTrustDialogAccepted`+`hasCompletedProjectOnboarding` 已验证有效）。
- **O4 精简启动 worker 的 worker_done 缝隙**：`--bare` worker 自己 `orca orchestration send --type worker_done`（无 `--to`），Orca 收到并结算 dispatch succeeded，但 stage-dispatch `wait` 的 check 轮询未读到该消息 → wait 超时、sidecar 无 worker_done 记录 → `release` 安全拒绝。claude-deepseek 组合的 worker 则被 wait 正常收到——两 worker 的发送路径存在差异，值得对齐（可能涉及精简启动提示词里 worker_done 的发法）。
- **O5 codex 沙箱拒绝删除 stray**：codex-deepseek worker 曾把 `/c/Users/...` 误写为 `C:\c\Users\...`，自我纠正时的 `Remove-Item` 被 codex 沙箱 policy 拒绝。worker 最终绕过，但暴露 Windows 上 codex worker 的路径习惯与沙箱删除限制的组合风险。
- **O6 active dispatch 挡新 dispatch**：同一 Run 里上一个 dispatch 未结算（wait 超时未 release/abandon）时，新 dispatch 的 worker-start 卡死无输出（~5 分钟）；abandon 后立即恢复。规格会话场景由流程保证结算，冒烟手工场景需注意。

## 7. 待收口

- CI 三平台绿：844913d 的 `tests` workflow run 进行中（此前 77ba06e 的 run 因本文件第 5.2 条失败）。
- #114 验收对照：install/doctor 无 FAIL ✅；7 组合证据 ✅（本文件第 3、4 节）；openclaude 槽位 ✅；CI 三平台绿 ⏳；现场修复提交+测试 ✅（`90a50b7`、`844913d`）。
- 冒烟文档本身即 `docs/orca-smoke-2026-12-06-windows.md`（票面要求的产物）。

---

## 冒烟（二）（2026-12-07）

> 环境：train3060，Windows 10 Pro 19045（i5-10400F）；Orca 1.4.290；Claude Code 2.1.273；测试仓库 [allanpk716/iss-win-smoke-20261207](https://github.com/allanpk716/iss-win-smoke-20261207)（保留）；运行时间 2026-12-07 01:45–05:00 CST。

### 端到端一（默认 GLM 路由）

- **会话与路由**：Orca openclaude（→ `claude-flash`）起主会话发 `/find-next`，`FLASH_ORCHESTRATOR=1`。
- **链路**：拿 `find-next-advance` 锁 → 扫描 → spec 票 #1 拆执行票 #2 → 发布 → `launch-wave` 起 `spec-1` 规格会话 → `spec-1-t2` worktree 实现（`claude-glm` / glm-5.3）→ 审查 3 个 review fix 提交 → merge `33b658a`「add scripts/ok.sh and its test (Closes #1, closes #2)」落测试仓库 `main`，票 #1/#2 全关。
- **交付物**：`scripts/ok.sh` + `scripts/test-ok.sh`（含 CR 剥离、可执行位等 Windows 细节修复）。

### 端到端二（DeepSeek 路由）

- **切路由**：research=`codex-deepseek/deepseek-flash/high`、implementation=`claude-deepseek/deepseek-flash/high`。
- **第一轮 auth 停车**：`codex-deepseek` 需要 `DEEPSEEK_API_KEY` 环境变量（`env_key` 机制），本机只有 `keys/deepseek` 文件（`claude-deepseek` 用）——worker 凭据检查正确拒绝（exit 64），停车纪律完整（零写入、锁释放、报告出票）。
- **恢复**：key 从本地文件 `setx` 成 Windows 用户级变量；`spec-3` 会话经手工 env 注入 + `claude-flash --continue` 恢复（Ferryman「强续」过闸一次）；会话派发时自「从 Windows 用户级环境注入」。
- **第二轮跑通**：拆票 #4 → 审查（会话内 glm-5.3，3 个机械项全处理）→ 发布 → `spec-3` worktree 实现 → merge `f865a50`「add scripts/now.sh and its test (#3, #4)」落 `main`，票 #4 关。
- **还原**：跑完路由已还原（research=`codex-glm/glm-5.3/high`、implementation=`claude-glm/glm-5.3/high`）。

### Design session 验证

- `/grill-feature` 起 Design session：`design-session.sh` 竞态误报 exit 6（`agent_unconfigured`，实际终端已就绪），`--attach` 续等恢复。
- `glm-5.3[1m]` / high 全程：讨论 → 拍板（英文极简根目录 README，不立 ADR、不动术语）→ 规格 #6 发布（`ready-for-agent`）→ 执行票 #7 拆分（README + `scripts/test-readme.sh`）→ `handoff.md` 写出（运行目录 `design/iss-win-smoke-20261207-20261207-0446-feature/`）。

### 观察项

1. **MSYS 参数路径转换**：`.cmd` 垫片裸调 `bash.exe` 把 `/find-next` 改写成 `C:/Program Files/Git/find-next`。已修 spec-188（`15346e1`）：垫片 `set MSYS_NO_PATHCONV=1` + `MSYS2_ARG_CONV_EXCL='*'`；红 746+1 失败 → 绿 747/0，`test-launchers` 91/0；train3060 已装 `.cmd` 就地补丁（落地 main 后重装对齐）。
2. **node 路径错转**：POSIX 路径 `/c/...` 传给 node 被错转成 `C:\c\...`（幻影目录 `C:\c\WorkSpace`、`C:\c\Users\allan716` 即此根因；`C:\c` 是其他工具既有目录，未删）——脚本调用改用 Windows 形式路径（`C:/...`）规避。
3. **key 双来源**：`claude-deepseek`（launcher 读 `keys/deepseek` 文件）与 `codex-deepseek`（codex provider `env_key` 读环境变量）凭据机制不同，装 key 要两处都顾。
4. **auth 停车行为正确**：缺凭据时 worker 启动前拒绝（exit 64）、零写入、锁释放、停车报告出票。
5. **Orca 环境快照**：用户级 `setx` 对运行中的 Orca 及其 fork 的终端不生效；auth 恢复需在目标终端手工注入 env + `claude-flash --continue`。
6. **`/tmp` 映射不一致**：Git Bash `mktemp` 的 `/tmp` 与 node 路径解析不一致（node 读 `/tmp/...` 成 `C:\tmp\...`，实际在 `AppData\Local\Temp`）——命令加 `TMPDIR=C:/Users/allan716/AppData/Local/Temp` 兜底（spec-3 会话自解并记录）。
7. **规格会话退出残留**：spec-3 发完落地报告退出时规格票 #3 未关（#5 清理票拆出时标「不卡规格收尾」但报告口径「剩 #5 待实现」，两处口径不一致）。
8. **`design-session.sh` 启动竞态**：起终端后立即 check 会在启动器加载完成前误报 `agent_unconfigured`（exit 6）——实际已就绪，`--attach` 可续。
9. **GCM `wincredman`（旧观察项沿用）**：在 SSH 非交互会话不可持久化，`git clone`/`push` 要 `gh repo clone` + 仓库级 `credential.helper='!gh auth git-credential'`（本次实测同样命中）。

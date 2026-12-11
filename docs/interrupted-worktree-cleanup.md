# interrupted 工作区的一次性清理清单

`claim.sh status <n>` 仍读 `interrupted` 的规格，它的工作区会一直挡在 `scripts/sweep-worktrees.sh` 的清扫前面：keep 行里的认领理由先于其他判定命中，keeper 每轮都跳过它们，只能由人按这份清单手工清一次。已合入的残留分支不产生 keep 行、不挡 sweep；但分支仍在时 `claim.sh status` 也仍读 `interrupted`。（2026-12-11 注，规格 #281 票 #282/#283：keeper sweep 新增 Landed cleanup 出口——纯规格分支 `spec-<n>` 在 claim 读作 `interrupted` 时，只要规格 issue 已关闭、分支已并入默认分支、工作区干净且无 agent，就先删票工作区、关空闲终端、再删规格工作区与本地分支，不再需要这份清单。本页保留给 issue 仍未关闭、Landed cleanup 不会放行的残留。2026-12-11 注，审查 r3 取舍 3 A：停车（`run.json` phase=parked）后被手工合并并关票的规格不在此列——sweep 在问 gh 之前就按「停车先保留」留下它，Landed cleanup 看不到，需按本页人工清一次。）

触发条件是 `claim=interrupted`：规格已经落地、claim 记录却没释放。本页只做一次现场清理，不改 `sweep-worktrees.sh` / `claim.sh`；它不进 find-next 推进模式的编号步骤。

## 盘点来源

逐仓跑：

```bash
scripts/sweep-worktrees.sh --dry-run --repo <owner/name>
```

从 **keep 行**里取 `claim.sh status #N：interrupted` 的现场列表，keep 理由原文形如 `有认领（claim.sh status #N：interrupted），不删`。同一份 dry-run 的 **skip 行**另取 `-fix` 工作区（理由含「不是规格分支」），见末节。

无工作区的残留分支不在这份 dry-run 输出里——sweep 只枚举 `git worktree list`。在目标仓主检出里跑 `git branch --list 'spec-*'`，减去 `git worktree list` 已列出的分支，余下的就是无工作区的已合入残留分支：列进盘点、不删（保留口径见末节；末节点名的「`claim.sh status` 仍读 `interrupted` 的规格号」正是这批分支）。

本文不写死工作区数量，每次执行现取：数量随现场变化，照抄一个旧数字只会漏掉或误删。

## 证据格式

每个被删工作区一行，七个字段。

| 字段 | 取法 |
| --- | --- |
| 仓库名 | `owner/name` |
| 工作区 | 工作区的绝对路径 |
| 分支（含删除前 SHA） | `git rev-parse <分支>` 的结果，写作 `spec-65@55778bd` 形态 |
| merge-base 结果 | `git merge-base --is-ancestor <分支> origin/<默认分支>` 的退出码与结论 |
| `status --porcelain` 输出 | 该工作区里 `git status --porcelain`，应为空 |
| orca 活终端检查结果 | `orca worktree ps --json` 按下面「清理顺序」第 2 步判定后的结论 |
| 删除时间 | 本地时间，带时区 |

每行末尾写明「干净 + 已合入」的结论。保留的每一项也各一行，写清保留原因（有认领、有活跃终端、parked、未并入、有未提交或未跟踪的更改、无法确认等）。

结果报告是门：报告写完、证据齐了，票下评论才由规格会话在关票前贴。

## 清理顺序

七步按序走完，任一步不放行就保留该项并写进报告，不跳步；第 8 步是可选的收尾。

1. **`status --porcelain` 全空**：工作区里没有未提交或未跟踪的更改。
2. **orca 判活**：跑 `orca worktree ps --json --limit 1000`；`result.truncated === true` → 输出被截断、覆盖范围不可信，保留并报告。worktree 行 `liveTerminalCount > 0` 或 `hasAttachedPty === true` → 活，保留。agent 行按 MAINTAINING 第 68 条的对称规则：`exited` 且终端已关才算不活跃，`done` 仅当 `liveTerminalCount` 与 `hasAttachedPty` 两字段都说终端已关。这条字段级规则的 source of truth 是 `scripts/sweep-worktrees.sh` 里的判活谓词 `hasLiveTerminal` / `noLiveTerminal`（a06f8f5 时的行号 409-418）。`result.hostScope.hostIds` 不含该工作区所在 host → 按无法确认保留并报告（照 `sweep-worktrees.sh` 头注：对某个 host 的空回答不证明它没有 worker；英文原文 an empty answer for a host is not evidence that it has no workers，a06f8f5 时行 45-46）。
3. **parked 检查**：该规格 Spec Run root（`<runs>/<name>-<n>-*/run.json`）的 `run.json` 若写 `phase=parked`，不在范围、保留并报告（读法照 `sweep-worktrees.sh` 的 parked 检查：取该规格最新的 `<runs>/<name>-<n>-*/run.json`）。
4. **merge-base 已并入**：`git merge-base --is-ancestor <分支> origin/<默认分支>` 成立。
5. **`git worktree remove <路径>`**：不带 force。
6. **`git branch -d <分支>`**：在该仓默认分支的 checkout 里跑。`-d` 是 git 的第二道检查，对设了 upstream 的分支看 upstream；「已合入」以 merge-base 为准，默认分支 checkout 只是卫生要求。被拒时保留分支、报告「工作区已删、分支仍在」，不用 `-D`。
7. **sweep 自检**：第 6 步之后跑 `sweep-worktrees.sh --dry-run`，把该规格号的 keep 行 `有认领（claim.sh status #N：interrupted），不删` 逐条对照盘点与报告里列过的保留项（keep 行自带工作区路径——`emit` 打 `repo\taction\tpath\treason` 四列，按路径认）；出现未列过的该规格号 interrupted keep 行，就意味着同一认领下另有工作区存活 → 停下报告。`worktree_clean`、`branch_merged` 两项 sweep 自检对已删工作区自然通过，是预期结果、不是本步的门；本步真正的门是上面这条 keep 行判据。
8. **可选：清掉认领记录**（不是验收门槛）：工作区和分支都删掉后，在目标仓主检出里跑 `bash <skill>/scripts/claim.sh release <n>` 清掉记录文件，`claim.sh status #N` 不再读 `interrupted`；不做这一步也不影响前面的检查与验收。

不绕过任何检查、不用 `-D`、`worktree remove` 不带 force、不 fetch：默认分支引用以本地 `origin/<默认分支>` 为准，与 sweep 一样不先 fetch（取法见 `scripts/sweep-worktrees.sh` 的 `origin_main_ref`）；「同一基线」只指这个不 fetch / 本地引用策略——默认分支本身按下一句只从 `origin/HEAD` 读，比 sweep 的 `origin/HEAD → origin/main → main` 兜底更严，见 MAINTAINING 第 30 条的注。

默认分支读取：一律 `git symbolic-ref refs/remotes/origin/HEAD`；读不到就停下报告，不套 `origin/main → main` 的兜底。

## 回滚

被删的工作区可精确重建到原 tip：

```bash
git branch <分支> <删除前 SHA>
git worktree add <路径> <分支>
```

`<删除前 SHA>` 就是「证据格式」里记下的那个 SHA，不要凭分支名猜。

## -fix 与无工作区分支

- **`-fix` 工作区**：从同一份 dry-run 的 **skip 行**取（理由含「不是规格分支」——它不在 keep 链里），列进盘点但不删，注明「不在本次范围」。
- **无工作区、只有已合入残留分支的 `spec-*`**：同样列进盘点、不删、注明「无工作区、不在本次范围」。结果报告点名 `claim.sh status` 仍读 `interrupted` 的规格号，由 owner 另开票决定。

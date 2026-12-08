# 架构审查跟踪：加深机会（2026-12-07）

这份文档记录 2026-12-07 架构审查找到的加深（deepening）候选，以及每个候选的讨论进度，避免讨论中途丢失上下文。

- 基线提交：`f7c5eec`。所有行号都对应这个提交，代码变了以后要先重新核对再引用。
- 证据来源：一次只读 codex worker 调查，运行目录 `~/.cache/codex-runs/implement-spec-split-20261207-1324-arch-review/result.md`。其中三处由主会话亲自核对过：Pending 谓词的 3 份副本、`wave`/`wave1` 字段漂移、`winpath()` 的 2 份私有副本。
- 可视化报告（临时文件，可能已被系统清掉）：`$TMPDIR/architecture-review-20261207-135440.html`
- 术语：架构词汇沿用 codebase-design 的 module / interface / depth / seam / adapter / leverage / locality；领域名词沿用 `GLOSSARY.md`。
- 约束：不推翻 `docs/adr/` 里的 ADR 0001、0004、0005、0006。

## 进度总览

状态取值：`待讨论` → `讨论中` → `已拍板`（拍板后在「决定」里写结论，相关票写进「票」列）→ `已落地`；拒绝的写 `否决`，并写明理由。

| # | 候选 | 强度 | 状态 | 票 |
|---|---|---|---|---|
| 0 | 现症 bug：`next_wave.wave` / `wave1` 漂移 | bug | 已拍板 | 规格 #222，票 #223 |
| 1 | Spec/Ticket 关系图与 Pending ticket 状态模型 | Strong | 已落地 | 规格 #222，票 #224；规格 #240（原 #218）、规格 #241（原 #219） |
| 2 | Orca worker 生命周期 module | Strong | 已拍板（形态与顺序；已出规格） | 规格 #242（原 #220） |
| 3 | Worker harness module（codex / claude adapter） | Strong | 已拍板（做；待写规格，排在 2、4 与地图 #209 收敛规格落地之后） | #237 |
| 4 | 测试用 fake-orca / fake-gh harness | Worth exploring | 已拍板（排在 2 之后；待写规格） | #221 |
| 5 | Supported platform 路径 module 补齐 | Worth exploring | 已拍板（做；待写规格，排在地图 #209 收敛规格落地之后） | #238 |
| 6 | 决策契约 reader（取代纯钉句） | Worth exploring | 已拍板（做，先试点；待写规格） | #239 |

地图：「状态与 Orca 交互的加深重构地图」#214（grilling 票 #215 第一轮、#216 第二轮、#234/#235/#236 第三轮（候选 3、5、6 迷雾毕业），均已关闭）。

建议顺序：先修 0，再从 1 的 Pending 切片开始做；然后做 2，4 和 2 一起做；6 随时可起草规格；3、5 排在地图 #209 收敛规格落地之后。

## 第一轮待答问题（候选 0 + 1，2026-12-07 提出；同日全部按推荐采纳）

每题回答「是」就采纳推荐方案。

1. **候选 0 单独先修**：单开一张票。`pipeline-status.sh` 在 `wave1` 每一项上加一个机器字段，例如 `partial: true`；`completion-report.sh` 读这个字段，不再正则匹配中文注释。修之前先写一个会失败的测试，证明 bug 存在。推荐：是。理由：用户看得到这个现象，改动小，而且这个字段就是候选 1 的第一块砖。
2. **状态模型的形态**：做成独立的 `scripts/lib-state.js`，各脚本的 node 代码用 `require()` 引用，不再沿用 lib-graph 那种「往 heredoc 前面拼一段 JS 层」的做法，也不做成 bash 库。推荐：是。理由：interface 就是导出的函数，看得见；测试可以直接用 node 调用，不需要假 gh。之后 lib-graph 改成从这个文件取规则。
3. **graph JSON 字段名不动**：`--graph` 输出的 `ready_for_agent`、`wave1` 等字段算公共 interface，保持原样；camelCase 只在模型内部用，在入口处统一转换。推荐：是。理由：读这些字段的地方很多，SKILL.md 里有钉句，改名没有收益。
4. **候选 1 第一刀的范围**：只做 Pending 谓词合一和 `next_wave` 读取收口；Claim、Launch state、worktree 分别作为第二刀、第三刀，各开一张票。推荐：是。理由：第一刀只动 4 个文件左右，回归网用现有的 test-pipeline-status / test-board / test-frontier / test-completion-report。
5. **本文档提交到 main**，之后每拍板一项追加一个提交。推荐：是。

**第一轮结论（2026-12-07，Design session 地图会话）**：Q0–Q5 全部采纳推荐（协调方按全自动策略采纳，可推翻）。Q0 = 地图终点：条目 0–6 各有结论（已拍板并开票/规格，或否决/划出范围）；0 与候选 1 第一刀写成可实现规格；2+4 拍板到可写规格；3、5、6 只需「做 / 不做 / 另开地图」的结论，先作迷雾。

## 第二轮（2026-12-07，R1–R8 全部按推荐采纳，可推翻；地图票 #216）

1. R1 `isPending` 自带 open 判断，已关闭的 Ticket 永远不是 Pending。
2. R2 `graph_node` 保留拼接机制和 `isPending` 这个名字，只把实现换成 require lib-state.js；frontier.sh 和 landing-check.sh 不动。
3. R3 新增 `test-lib-state.sh`（更正，2026-12-07：落地为 `node scripts/test-lib-state.js`，直接调用模块，见规格 #222），同步 test-all.sh 和 MAINTAINING 自测清单。
4. R4 候选 0 和候选 1 第一刀写成一份规格两张票（B 被 A 阻塞）；第二刀和第三刀作为地图实现票。
5. R5 两种 worker_done 口径都是有意的交接契约，不算漂移。decoder 只做归一化，产出 {kind, dispatchId, reportPath, outcome}，匹配策略留在各调用方。
6. R6 新建 `scripts/lib-orca-receipt.js`（worker-show、worker-list 分页、mail 分类）；lib-orca.sh 仍然只是进程 seam，ISS_ORCA 不变。
7. R7 先做 2，契约测试用 `scripts/testing/orca-fixtures/`；再做 4，`scripts/testing/fake-orca.sh` 复用同一批 fixture，并逐个 suite 迁移。
8. R8 候选 3、5、6 留在地图迷雾里，本轮不开票。

---

## 0. 现症 bug：完成报告的「部分等」集合永远为空

- 证据：`scripts/completion-report.sh:416` 读的是 `graph.next_wave.wave`，生产者 `scripts/pipeline-status.sh:1908` 只输出 `wave1`。另外两个消费者 `scripts/board-render.js:131` 和 `find-next/scripts/launch-wave.sh:650` 读的都是 `wave1`。仓库里没有任何代码产出 `.wave` 字段（已用 grep 核实）。
- 叠加问题：completion-report 用正则 `/部分等/` 匹配 `note` 这条中文展示注释，靠它反推「部分等」这个机器事实。
- 未验证：这是静态读代码得出的结论，没有跑过复现；也可能有某份旧格式的 graph 还在被读，需要确认。
- 可能的修法：最小修复是改成读 `wave1`；更彻底的是让生产者输出一个机器可读的 partial 字段（可以并入候选 1 的第一刀）。
- 讨论记录：2026-12-07 复核：`origin/main` 仍是 `f7c5eec`，行号未变；`test-pipeline-status.sh:1775` 等处断言的也都是 `wave1`，静态结论成立。
- 决定：（第一轮 Q1）单开一张票先修。`pipeline-status.sh` 在 `next_wave.wave1` 每项加机器字段 `partial: true|false`（snake_case，见 Q3）；`completion-report.sh` 改读 `wave1[].partial`，不再正则匹配中文 `note`。先写一个会失败的测试证明 bug。
- 票：规格 #222「完成报告「部分等」修复与 Pending ticket 状态模型第一刀」，票 A #223（本修复）；地图实现票 #217。

## 1. Spec/Ticket 关系图与 Pending ticket 状态模型 — Strong（首选）

**涉及**：`scripts/pipeline-status.sh:237-275,645-669,1886-1932,1941-1961,2158-2162`、`scripts/lib-graph.sh:215-231`、`scripts/board-render.js:213-223`、`scripts/completion-report.sh:398-429,554-560`、`scripts/release.sh:638-712`、`scripts/keeper.sh:283-287,992-1044`、`find-next/scripts/launch-wave.sh:340-471,647-652,1152-1175`、`scripts/sweep-worktrees.sh:196-203,573-588`

**问题**：关系图的生产者只输出数据，领域规则散在各个消费者里。
- Pending ticket 谓词有 3 份副本：`pipeline-status.sh:273` 用 camelCase（`readyForAgent`），`lib-graph.sh:229` 和 `board-render.js:222` 用 snake_case（`ready_for_agent`），而且「是不是 open」的判断留给了调用方。
- Claim record 的文本协议有 4 处解析：completion-report、keeper、sweep、launch-wave。
- Launch state 的 `auto_land` 默认值写在 3 处：launch-wave、keeper、sweep。
- worktree porcelain 和 `spec-<n>` 的解析散在 pipeline、keeper、sweep、launch-wave 四个脚本。（2026-12-09，规格 #241 落地：worktree 身份、分支分类与 Spec Run root 的识别 / 排序 / 命名收进 `scripts/lib-state.js` 的 `worktreeIdentities` / `mainWorktree` / `worktreeForSpec` / `branchIdentity` / `specBranchNumber` / `runRootIdentity` / `runRootNames` / `newestRunRoot` / `runRootName`，四个脚本与 run-phase 只保留各自的 I/O。）
- 候选 0 的漂移就是这种形状直接造成的。

**删除测试**：如果删掉完整的状态模型，至少 8 个脚本要重写标签、Claim、Launch state、worktree 的解析。说明这个 module 能挣钱，复杂度应该集中到它这里。

**方案（白话）**：抽出一个纯的状态模型 module，seam 放在「原始 gh / git / 文件数据 → 领域对象」这一层。由它统一负责：标签归一化，Pending / human / shelved / source 判定，`next_wave` 的机器字段，Claim 状态，Launch state 默认值，Run root，worktree 身份。各脚本只保留 I/O 和自己的业务决策。8 个以上消费者都是它的 adapter，所以这是一个真 seam。

**收益**：locality：改一条规则只动一处。leverage：一份实现供 8 个调用方共用。测试可以直接对纯模型断言，不必再搭整套假 gh；字段漂移交给 schema 校验来拦。

**规模**：8–12 个文件，约 1.5k–3k 行。建议分三刀：① Pending 谓词 + `next_wave` 字段；② Claim / Launch state；③ worktree / Run root。

**补充事实（主会话核实）**：现在的共享方式是 `lib-graph.sh` 的 `graph_node`，它把一段 JS 层拼到调用方的 heredoc node 代码前面，再交给 node 执行，见 `scripts/lib-graph.sh:1-30`。只服务 frontier.sh 和 landing-check.sh 两个调用方。~~仓库里还没有生产脚本 `require()` 共享 JS 文件的先例~~（更正，2026-12-07：`scripts/board.sh:174` 已用 `require(path.join(scriptDir, "board-render.js"))` 共享 JS 文件，这就是 Q2 形态的先例；安装是整个技能目录软链，`scripts/` 下新文件自动随带）。

**待讨论问题**：
- [x] 模型用什么形态实现：一个 node 模块（现有逻辑多是内嵌 JS）还是 bash 库？现有 bash 调用方怎么接入？
- [x] snake_case / camelCase 统一成哪种？graph JSON 的字段算不算公共 interface（外部有没有消费者）？
- [x] 第一刀的边界：只做 Pending + wave，还是连 Claim 一起做？
- [x] 怎么证明重构前后行为一致：用现有 test-pipeline-status 和 test-board 当回归网够不够？

**讨论记录**：第一轮 Q2–Q4、第二轮 R1–R4（见上文）。

**决定**：
- （R1–R3）`isPending` 自带 open 判断；lib-graph 保留 graph_node，只换实现来源；新增 `test-lib-state.sh`（更正，2026-12-07：落地为 `node scripts/test-lib-state.js`，直接调用模块，见规格 #222）。
- （Q2）形态：独立 node module `scripts/lib-state.js`，调用方的内嵌 node 代码按脚本目录 `require()`；不做 bash 库、不再往 heredoc 前拼 JS 层；随后 `lib-graph.sh` 的 `isPending` 改从它取。
- （Q3）`--graph` JSON 字段名是公共 interface，保持 snake_case 原样；camelCase 只在模型内部，入口处转换；新增字段沿用 snake_case。
- （Q4）分三刀，各一张票：① Pending 谓词合一（3 份副本 → 1 份）+ `next_wave` 读取收口；② Claim / Launch state；③ worktree / Run root。第一刀回归网 = test-pipeline-status / test-board / test-frontier / test-completion-report。

**票**：第一刀 = 规格 #222，票 B #224（被 #223 阻塞）；第二刀 = 规格 #240（原 #218，被 #217 阻塞）；第三刀 = 规格 #241（原 #219，被 #218／现 #240 阻塞）。

## 2. Orca worker 生命周期 module — Strong

**涉及**：`scripts/lib-orca.sh:1-80,355-628`、`scripts/stage-dispatch.sh:421-444,877-884,947-960,1015-1019,1076-1080`、`scripts/design-session.sh:260-310,585-590,705-746`、`scripts/close-self.sh:488-536`、`scripts/keeper.sh:640-665`

**问题**：`lib-orca.sh` 是真正的进程 seam（只有这一处启动 Orca），但它只负责拼接 CLI 参数，拿到的 JSON 原样返回。解析工作全落在调用方：
- `worker_done` 的分类有两种口径：`stage-dispatch.sh:947` 按 type / dispatchId / outcome 判定；`design-session.sh:585` 则把「带报告路径的消息」当作 worker_done。
- worker-show 的 stage / state / liveness 由 close-self 和 keeper 各解析一份。
- worker-list 的分页也是 close-self 和 keeper 各写一套。
  （2026-12-08，规格 #242 落地：`sweep-worktrees.sh` 也是 worker-show 与 worker-list 页这两类回执的第五个解析点，本轮一并迁到 `scripts/lib-orca-receipt.js` 的 `workerListPage` / `workerShow`；它另外需要的 `result.scope.source` 不在 worker-list 页契约里，留在 sweep 自己读。规格正文写四个调用方，实际五个。）

**删除测试**：删掉分散在各处的 receipt 解析后，复杂度会在 4 个调用方重新出现，说明这部分该上移，而不是简单删除。

**方案**：保留进程 seam 和 `ISS_ORCA`。在它之上加一层 receipt / 生命周期 module，统一产出归一化后的 run、terminal、worker、mail、liveness、settled 事件，4 个调用方只负责把事件映射成自己的退出码。Orca Experimental API 有变化时，只改这里的 decoder。这符合 ADR 0004。

**收益**：mail 分类、分页、liveness 都能单独测，不用每次跑完整的 workflow。

**规模**：5–7 个文件，约 600–1.2k 行。

**待讨论问题**：
- [x] design-session 和 stage-dispatch 的 worker_done 口径不同，是有意设计的交接契约还是漂移？（迁移时必须先定这一点）
- [x] 新 module 是并进 lib-orca.sh，还是另起一个文件？
- [x] 和候选 4（共享 fake）一起做时的顺序。

**讨论记录**：第二轮 R5–R7。核对发现 `design-session.sh` 在 `other_messages` 的注释里写明「不解析 type，带报告路径就是 worker_done」，说明这是有意的。

**决定**：两种口径都保留，作为交接契约。新建 `scripts/lib-orca-receipt.js` 只做归一化（{kind, dispatchId, reportPath, outcome}，外加 worker-show 和 worker-list 分页），匹配策略留在调用方。lib-orca.sh 仍然是进程 seam。先于候选 4 做，契约测试用 `scripts/testing/orca-fixtures/`。

**票**：规格 #242（由原地图实现票 #220 落地）。

## 3. Worker harness module（codex / claude 两个 adapter）— Strong

**涉及**：`scripts/codex-worker.sh:1-60,286-380,606-724,806-830,1023-1124`、`scripts/stage-route.sh:1-70,238-260,518-545`、`scripts/lib-model-arg.sh`、`scripts/lib-claude-exit.sh`、`scripts/opus-review.sh:849,926`、`scripts/selftest-codex.sh:898-1230`、`scripts/test-stage-dispatch.sh:2279-2305`

**问题**：规格 #198 之后，`codex-worker.sh` 一个文件里有两套 harness 生命周期：`run_codex()` 和 `run_attempt_claude()` 各自实现 deadline、progress、watchdog、kill、session 记录；`claude_translate()` 负责把 claude 的事件翻译成 codex 的形状。`lib-claude-exit.sh` 的头注释明说两个调用方的检查顺序不共享。调用方还必须知道 claude 型 research 例外、`[1m]` 后缀、provider 映射这些细节。

**删除测试**：已经存在两个真实 adapter，seam 是真的，只是还没抽出来。

**方案**：把「启动、Resume、观察进度、判定超时或卡死、写 result、分类失败」收进 harness module。上层只提供 Stage route、Brief、run dir 和预算，拿回统一的事件流和 status。codex 和 claude 各做一个 adapter。

**收益**：以后加 harness 或模型只改一个 adapter；selftest 改成断言统一契约。

**规模**：5–8 个文件，约 700–1.2k 行。

**待讨论问题**：
- [ ] 两种失败分类的检查顺序能不能统一？如果不能，就把顺序作为 adapter 的私有细节。
- [ ] 入口名 `codex-worker.sh` 要不要改（改名会牵动大量文档和钉句）？

**讨论记录**：决策票 #234，2026-12-08 按推荐自动拍板（推进器自动拍板，可推翻：推翻 #234 a 改选 B/C/D）。

**决定**：做，留在地图 #214。抽公共 harness contract（启动、Resume、观察进度、判定超时或卡死、写 result、分类失败），codex / claude 各做一个 adapter；两种失败分类的检查顺序不统一，留各自 adapter 私有（公共层只钉最终分类、重试语义和退出码契约）；入口名 `codex-worker.sh` 不改（ADR 0004）。实现排在候选 2、4 落地之后，并排在地图 #209 收敛规格落地之后（进程树族归零 + 平台 CI 证据链到位才验证得了「Windows 进程树行为不变」）。

**票**：#237（需要先写规格；原生 blocked_by → #220、#221）

## 4. 测试用 fake-orca / fake-gh harness — Worth exploring（与 2 同做可升 Strong）

**涉及**：`scripts/test-stage-dispatch.sh`、`scripts/test-design-session.sh`、`scripts/test-close-self.sh`、`scripts/test-keeper.sh`、`scripts/test-board.sh`、`find-next/scripts/test-launch-wave.sh`（合计约 9.8k 行）

**问题**：每个测试文件都自己写一套 fake orca、PATH guard、fixture、调用日志和失败开关。Orca 每加一个命令，就要改 6 处。

**补充事实（主会话核实）**：`scripts/testing/` 下已经有几个共享的假依赖：`fake-gh.sh`（#123 把三份关系图测试收进来了）、`fake-codex.sh` / `fake-codex.js`、`mock-responses.js`。所以 fake gh 已经部分共享，候选 4 实际缺的主要是 **fake orca**，以及 keeper、board 这些还没迁过去的 gh fixture。

**方案**：做一个测试专用的共享 fake harness，fake orca 和 fake gh 是两个 adapter。测试仍然通过 `ISS_ORCA` 或 PATH 调用真实命令，不做函数级 mock，这样依然能证明生产代码没有绕过 seam。各测试文件只描述场景和期望。逐个 suite 迁移。

**待讨论问题**：
- [x] 共享 harness 放在哪里？新增 suite 要同步 `test-all.sh` 和 MAINTAINING 自测清单。
- [x] 能不能和候选 2 的 decoder 共用契约测试？

**讨论记录**：

**决定**：（R7）排在 2 之后。共享 fake 放在 `scripts/testing/fake-orca.sh`，复用 2 的 orca-fixtures；测试仍然通过 ISS_ORCA 或 PATH 调用，逐个 suite 迁移，同步 test-all.sh 和 MAINTAINING 自测清单。

**票**：地图实现票 #221（被 #220 阻塞，待写规格）。

## 5. Supported platform 路径 module 补齐 — Worth exploring

**涉及**：`scripts/lib-platform.sh:1-45,287-340,422-445`、`scripts/codex-worker.sh:739`（`winpath` 被调用 28 次）、`scripts/setup-worker-home.sh:13`、`scripts/doctor.sh:91-101,460-461`、`install.sh:968-987,1282-1284`、`hooks/land-push-guard.js:193-196`

**问题**：`lib-platform.sh` 声称 `platform_native_path` 是唯一的路径转换入口，但 `codex-worker.sh` 和 `setup-worker-home.sh` 里各有一份私有的 `winpath()`。它只看 cygpath 在不在，不判断 OS，语义比 `platform_native_path` 更宽。doctor 里还有第三套归一化逻辑；`MSYS2_ARG_CONV_EXCL` 的知识在 install 和 doctor 各有一份。lib-platform 本身的 interface 也宽而杂。

**方案**：先让两处私有副本改走 `platform_native_path`，再把进程表和目录链接拆成独立的 module。这是向 ADR 0005 靠拢。

**规模**：5–8 个文件，约 300–700 行。范围小，适合当热身。

**待讨论问题**：
- [ ] 「有 cygpath 但不是 Windows 时也转换」是有意为之，还是 bug？
- [ ] 没有 Windows 真机，怎么验证？（依赖 CI 的 Windows job，它不阻塞 Release）

**讨论记录**：决策票 #235，2026-12-08 按推荐自动拍板（推进器自动拍板，可推翻：推翻 #235 a 改选 B/C/D）。

**决定**：做，留在地图 #214。两步收口（先收 winpath，再拆进程表/目录链接 module，doctor 第三套归一化与 `MSYS2_ARG_CONV_EXCL` 知识一并收口）；「有 cygpath 但不是 Windows 也转换」判为漂移不是有意兼容，统一契约 = `platform_native_path`；验证分两段——落地前走地图 #209 的落地前平台 CI 证据链（#211），最终验收以地图 #209 收敛规格落地后的 CI Windows job 跑统一入口全套为准（今天该 job 12 过 / 27 败，所触及六项里五项正红）；train3060 真机冒烟是落地后的可选运维票（MAINTAINING 第 61 条，经 ssh-manager），不作为完成条件。

**票**：#238（需要先写规格；写规格时执行票挂到地图 #209 的收敛规格上）

## 6. 决策契约 reader（取代纯钉句）— Worth exploring

**涉及**：`scripts/test-skill-docs.sh:1-16,258-294,302-315,530-533`、`MAINTAINING.md:361-363,372-380,426`、`scripts/test-all.sh`、`scripts/release.sh:142-159`、`GLOSSARY.md:214-219`

**问题**：`test-skill-docs.sh` 的 interface 是「当前文档里每句话的固定字符串」。规模：约 816 条展开后的断言，653 个不同的字面 needle，其中 135 个不少于 100 字符。近 5 周有 97 个提交改了这个测试，其中 79 个是和 markdown 在同一个提交里改的。MAINTAINING 的编号是位置编号（「谁先合谁的号生效」），撞号要靠人工发现；`f7c5eec` 就刚因为撞号重排过。

**方案**：给决策加稳定的 decision id、active / superseded 状态、required / forbidden token；测试变成查询 reader 的薄 adapter，撞号由 reader 自动检测。命令、退出码、标签名继续精确匹配；长叙述改成按语义覆盖。

**风险**：只有文档、测试、自测和 Release 都消费这个 reader，它才是真 seam；否则它只会变成第三个真相源。建议先拿一组决策做试点。

**待讨论问题**：
- [ ] decision id 写在 MAINTAINING 里（锚点 / 标记）还是另放一个索引？
- [ ] 选哪组决策做试点？
- [ ] 钉句里哪些属于「安全关键、必须逐字」，哪些可以放宽？

**讨论记录**：决策票 #236，2026-12-08 按推荐自动拍板（推进器自动拍板，可推翻：推翻 #236 a 改选 B/C）。

**决定**：做，先试点，留在地图 #214。decision id 锚在 MAINTAINING 对应条目里、不另设索引（另设索引就是第二个事实源）；试点「主 checkout / 运行脚本的 checkout」组（规格 #199 / #225，MAINTAINING 第 74、79 条，约 28 句钉句）；命令、退出码、标签名和安全护栏句必须逐字，步骤叙述与长段落改语义覆盖；文档、test-skill-docs、test-all 自测清单、Release 四端都消费 reader 才算真 seam，试点失败退回纯钉句。

**票**：#239（需要先写规格）

---

## 考虑过但否决的候选

- 只加深 `lib-labels.sh`：里面只有一个数组常量，删掉后复杂度只是回到两处。
- 单独做 Landing lock module：`lock.sh` / `claim.sh` 本身已经够深，剩下的 Claim 文本解析已并入候选 1。
- 单独抽 Release / CI clearance：ADR 0006 已经拍板，近期测试也充分。
- 抽 merge-ticket 的共享计数器：只有一个 adapter，属于假设的 seam。
- 全量生成文档：会削弱人工写作和审查。
- 把所有测试合并成一个大框架：会丢掉各 workflow 的安全断言，只应该共享 fake 依赖。

## 不确定点（来自调查报告）

- 候选 0 的漂移是静态读代码发现的，没有跑过复现。
- design-session 和 stage-dispatch 的 worker_done 口径差异，可能是有意设计的。
- 文档断言的统计来自静态解析和 `git log`，没有执行测试。
- Windows 的 launcher 有一部分依赖 MSYS 的隐式路径转换，没有在真机上验证。
- `ISS_LIB_STATE` 经环境变量把 POSIX 路径交给 node，在 `install.sh` 生成的 `.cmd` 垫片会话（`MSYS_NO_PATHCONV=1`，`install.sh:975`）下是否被转换，没有实证；这是第 78 条的既有加载方式（MAINTAINING），规格 #241 把它扩到了原本纯 bash 的 `scripts/run-phase.sh`。

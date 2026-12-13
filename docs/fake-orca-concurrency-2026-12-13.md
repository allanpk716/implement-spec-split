# 共享 fake Orca 的 Ubuntu 并发认领调查与修复记录（2026-12-13）

这份文档归档规格 #312 / 执行票 #314 的证据闭环：2026-12-07 至 12-12 三次只有 Ubuntu 失败的 main push run（#309 正文），失败签名逐条留档、归因，以及把共享 fake Orca（`scripts/testing/fake-orca.sh`）的条目认领从 `mkdir(1)` 换成 node `fs.mkdirSync` 真 `mkdir(2)` 的修复记录。

- 基线提交：`c74b929`（spec-312 集成分支顶）。文中「修前」的行号都对应这个提交。
- 证据来源：三个 GitHub Actions run 的 `test-evidence-ubuntu-latest` 产物，只读下载，本地存档在实现运行目录（不进仓库）；每个 run 含 `results.jsonl`、`logs/09.log`、`run.json`。
- 历史：同一 `mkdir(1)` 根因在 lock.sh 上已经修过一次（commit `bb61131`，票 #114，`scripts/lock.sh:4-8` 头注与 `lock_mkdir()`）；本票把它修到 fake Orca 的条目认领上，`scripts/lock.sh` 与 `scripts/test-locks.sh` 只参照不改动。
- 结论先行：**三次 run 同一根因**——Ubuntu uutils coreutils 的 `mkdir(1)` 对同一路径的并发创建不互斥，夹具的条目认领与外层巡游锁都用这个命令；这是夹具缺陷，不是产品缺陷，产品断言语义全程未受影响。

## 1. 三个 run 的失败签名（逐条）

三个 run 的 `run.json` 完全同型：`total=42, passed=41, failed=1, skipped=0`，唯一失败套件都是 `bash scripts/test-fake-orca.sh`（`results.jsonl` 第 10 行，suite index 9），唯一失败用例都是 `concurrent calls consume ten distinct entries without loss or duplication`。失败日志段都在各 run `logs/09.log` 的 76-78 行。

### run 48210981884（2026-12-09T02:11:15Z 起）

- 套件：`bash scripts/test-fake-orca.sh`
- 用例：`concurrent calls consume ten distinct entries without loss or duplication`
- 失败签名原文（`results.jsonl` 第 10 行 `failure_signature`）：
  ```
  bash scripts/test-fake-orca.sh:FAIL concurrent calls consume ten distinct entries without loss or duplication: got [answer-1 answer-2 answer-3 answer-4 answer-4 answer-5 answer-6 answer-7 answer-8 answer-8 ]
  ```
- 日志段（`logs/09.log:76-78`）：
  ```
  PASS concurrent calls all exit cleanly
  FAIL concurrent calls consume ten distinct entries without loss or duplication: got [answer-1 answer-2 answer-3 answer-4 answer-4 answer-5 answer-6 answer-7 answer-8 answer-8 ]
  PASS ten concurrent calls write ten log lines
  ```
- 读法：`answer-4`、`answer-8` 各被两次应答，`answer-9`、`answer-10` 落空；10 次调用全部干净退出（stderr 空、退出码 0），calls.log 仍恰好 10 行且不撕裂。
- 产物：run id `48210981884`，产物名 `test-evidence-ubuntu-latest`，文件 `results.jsonl`。

### run 48771921717（2026-12-11T11:19:12Z 起）

- 套件：`bash scripts/test-fake-orca.sh`
- 用例：`concurrent calls consume ten distinct entries without loss or duplication`
- 失败签名原文（`results.jsonl` 第 10 行 `failure_signature`）：
  ```
  bash scripts/test-fake-orca.sh:FAIL concurrent calls consume ten distinct entries without loss or duplication: got [answer-1 answer-2 answer-3 answer-4 answer-5 answer-5 answer-6 answer-7 answer-8 answer-9 ]
  ```
- 日志段（`logs/09.log:76-78`）：
  ```
  PASS concurrent calls all exit cleanly
  FAIL concurrent calls consume ten distinct entries without loss or duplication: got [answer-1 answer-2 answer-3 answer-4 answer-5 answer-5 answer-6 answer-7 answer-8 answer-9 ]
  PASS ten concurrent calls write ten log lines
  ```
- 读法：`answer-5` 重复、`answer-10` 落空；其余同上（干净退出、日志完整）。
- 产物：run id `48771921717`，产物名 `test-evidence-ubuntu-latest`，文件 `results.jsonl`。

### run 48777598262（2026-12-11T11:55:56Z 起）

- 套件：`bash scripts/test-fake-orca.sh`
- 用例：`concurrent calls consume ten distinct entries without loss or duplication`
- 失败签名原文（`results.jsonl` 第 10 行 `failure_signature`）：
  ```
  bash scripts/test-fake-orca.sh:FAIL concurrent calls consume ten distinct entries without loss or duplication: got [answer-1 answer-2 answer-3 answer-3 answer-4 answer-5 answer-6 answer-7 answer-8 answer-9 ]
  ```
- 日志段（`logs/09.log:76-78`）：
  ```
  PASS concurrent calls all exit cleanly
  FAIL concurrent calls consume ten distinct entries without loss or duplication: got [answer-1 answer-2 answer-3 answer-3 answer-4 answer-5 answer-6 answer-7 answer-8 answer-9 ]
  PASS ten concurrent calls write ten log lines
  ```
- 读法：`answer-3` 重复、`answer-10` 落空；其余同上（干净退出、日志完整）。
- 产物：run id `48777598262`，产物名 `test-evidence-ubuntu-latest`，文件 `results.jsonl`。

## 2. 归因：同一根因

**结论：同一根因。** 三条证据：

1. 失败套件完全相同：三个 run 的 42 条自测里唯一失败的都是 `bash scripts/test-fake-orca.sh`，没有任何其他套件失败，也没有任何产品断言失败。
2. 失败用例完全相同：都是并发消费用例 `concurrent calls consume ten distinct entries without loss or duplication`，两侧的邻居用例（`concurrent calls all exit cleanly`、`ten concurrent calls write ten log lines`）都 PASS——失败形态被精确圈定在「哪个调用拿到哪个条目」这一层。
3. 失败形态完全同族：都是「10 次调用全部干净退出、calls.log 恰好 10 行不撕裂，但输出恰好一条 answer 重复、一条 answer 落空」；变化的只是重复的编号（4/5/3），这是竞态随调度漂移的典型特征，不是确定性逻辑错误的特征。

### `mkdir(1)` 非互斥机理

GitHub ubuntu-latest 的 coreutils 是 uutils 实现：多个进程对同一路径并发 `mkdir(1)` 时可以全部成功（exit 0 且目录各自「创建」），而不是恰好一个成功、其余拿到 `EEXIST`。观察记录见 `scripts/lock.sh:4-8` 头注（同根因，lock.sh 上限 100 个 racer 里 61 个同时「成功」）。

修前的 fake Orca 有两处依赖 `mkdir(1)` 的互斥性：

1. **条目认领**（修前 `scripts/testing/fake-orca.sh:236`）：`mkdir "$table_dir/$n"` 成功即认领条目 n。uutils 下两个并发调用可以同时「认领」同一条目——于是同一 answer 被两次应答；它们各自继续走 `n=$((n+1))` 时又在下一条目上重复或跳过，最终恰好表现为一条重复、一条落空。
2. **外层 claim-lock**（修前 `scripts/testing/fake-orca.sh:220-229`）：想用 per-table 的 `mkdir "$table_dir/claim-lock"` 把「巡游 + 写认领」串行化。锁原语和条目认领是同一个 `mkdir(1)`，uutils 下锁也拦不住并发。

### 外层巡游锁（commit `2ef0ab0`）为什么只缩窄窗口而不消除竞态

commit `2ef0ab0`（平台 CI fix r2）看到 ubuntu CI 两次红（run 49029424119 answer-7、49049680745 answer-9）后，加了 per-table 外层锁把巡游串行化。它的意图是「一次只有一个消费者在巡游」；但锁原语仍是 `mkdir(1)`：

- **锁窗口内的交错仍可能发生**：两个并发调用对 `claim-lock` 的 `mkdir` 都返回成功（uutils 非互斥），于是两个消费者同时进入锁内巡游——锁根本没锁上任何东西。
- **即使锁偶尔生效（恰有一个进程真创建了锁目录），锁也只罩住「巡游 + 写认领」这一小段**，锁的获取与释放之间仍有调度间隙；而条目认领本身（`mkdir "$table_dir/$n"`）与外层锁是同一个非互斥原语，锁内巡游若交错，双认领照旧发生。
- **失效模式与观测一致**：锁「偶尔生效」时红率下降（窗口被缩窄，从 2026-12-07 前的两次红收窄到 15 个 run 里的 3 次），但根因没动，红没有消除——这正是「只缩窄窗口而不消除竞态」的含义（规格 #312 Problem Statement、审查 r1、commit bb61131 对 lock.sh 的同一结论）。

所以修复必须换原语：`fs.mkdirSync` 直接发 `mkdir(2)` 系统调用，在 Linux/macOS/Git Bash 上保持互斥（`scripts/lock.sh:60-73` 的 `lock_mkdir()` 已在仓库验证多年）。外层锁随之下删：条目认领原子后，它本身就是 test-and-set 和持久消费记录，巡游交错不再产生双认领，锁只剩每次调用多启动一段重试循环和无 trap 释放时的残留死锁面。

## 3. 复现 / 对照命令

复现不用真 Ubuntu：`scripts/test-fake-orca.sh` 新增的替身回归在 PATH 最前放一个非互斥 `mkdir(1)` 假命令，确定性地模拟 uutils 行为——假 `mkdir` 把全部参数原样交给真 `/bin/mkdir`（所以真的建目录，`mkdir -p` 语义照常工作），然后无视真命令的退出码恒返回 0（所以「目录已存在」探测不到，即非互斥）：

```sh
# 假 mkdir（替身本体，票 #314 的 scripts/test-fake-orca.sh 内同型）
cat > "$STUBBIN/mkdir" <<'EOF'
#!/usr/bin/env bash
/bin/mkdir "$@" >/dev/null 2>&1
exit 0
EOF
chmod +x "$STUBBIN/mkdir"

# 并发调用 fake Orca 时把替身目录放到 PATH 最前
PATH="$STUBBIN:$PATH" bash "$FAKE" repo list --json
```

对照关系：修前实现（外层锁与条目认领都是 `mkdir(1)`）在这个替身下红——替身把两层 `mkdir(1)` 都变成恒成功，认领完全不互斥；修后实现（认领走 node `fs.mkdirSync`，不受 PATH 替身影响）在同一替身下绿。替身必须真的建目录，否则修前 `scripts/testing/fake-orca.sh:202` 的 `mkdir -p "$table_dir"`（建父目录，非认领原语）会先失败，混淆归因。

## 4. 修前失败形态 / 修后行为

- **修前失败形态**：第 1 节的三条签名——`answer-4`/`answer-8` 重复（run 48210981884）、`answer-5` 重复（run 48771921717）、`answer-3` 重复（run 48777598262），各自有一条 answer 落空；全部干净退出、日志完整。替身回归下同族：重复可能更密集（替身把互斥完全关掉，重叠的巡游可以连答同一条目）。
- **修后行为**：
  1. 替身回归绿：非互斥 `mkdir(1)` 替身下并发 10 调用，各得不同条目（不丢、不重）、calls.log 恰好 10 行且每行完整、全部退出 0 且 stderr 空（票 #314 在 `scripts/test-fake-orca.sh` 新增的确定性回归；开发时旧实现在该用例下红，换 `fs.mkdirSync` 后绿）。
  2. 原有并发用例与全量自测不变绿：`bash scripts/test-fake-orca.sh`、`bash scripts/test-locks.sh`、`bash scripts/test-all.sh` 本地全绿；合入 main 后 `test.yml` 的 ubuntu-latest 自动全量 run 通过（规格 #312 的 Ubuntu 验收口径，属 CI clearance，不阻塞本票）。
- 协议、应答内容、钩子边界、调用日志契约、退出码 66/67/68/70/71 语义全部不变；六个 workflow 测试套件的复制方式（每套件只 `cp` 这一个文件为 `$ORCA_BIN/orca`）不动。

## 5. 未覆盖归因项

当前无：三个 run 的产物全部下载成功、全部归因一致、全部指向已坐实的 `mkdir(1)` 根因，止损分支未触发。若后续 ubuntu run 再红且签名不同族（例如双答之外出现撕裂日志、非零退出或别的套件红），那是另一根因，应另开散票回填 #309，不在本文档与本票范围内。

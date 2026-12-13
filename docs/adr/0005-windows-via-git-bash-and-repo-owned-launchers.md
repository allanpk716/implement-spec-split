---
status: accepted
---

# Windows 走 Git Bash、全平台同一条启动路径、启动器归仓库

用户定（2026-11-29，Design session）：本仓库要在 train3060（Windows 10）上跑完整条管线，并为分享给没有作者本机环境的人做准备。当时 #26 之后的 Orca 执行层没有一处 Windows 分支，派发把 bash 语法的命令行直接交给 Orca 终端；默认路由要用的 `claude-glm` / `claude-flash` / `claude-deepseek` 是作者 `~/ops` 下的私有 zsh 脚本，读 `~/ops` 里的配置和密钥。决定：

- **Windows 只支持 Git Bash**：脚本继续是 bash，不做 PowerShell 重写，也不支持 WSL。凡是从 node 或 Orca 调脚本，一律显式写 `bash <脚本>`。路径交给非 MSYS 程序（`orca.exe`、原生 node、codex）之前统一经 `cygpath -m` 转换；平台差异集中放在一个共享库里，各脚本不再各写一套 `uname` 判断。
- **所有平台走同一条启动路径**：派发时把要执行的命令写进运行目录里的启动脚本，交给 Orca 终端的只有一句 `bash "<路径>"`。这句在 bash、PowerShell、cmd 下含义相同。mac 上每天都在走这条路径，等于每天都在测 Windows 用的同一段代码。
- **启动器归仓库**：除官方 `claude` 外的三个 Claude 型启动器由仓库提供，用同一个 bash 模板加每档案一份通用配置生成，由 install 装上 PATH，Windows 上另生成 `.cmd` 垫片。密钥先读环境变量，没有再读仓库外的约定密钥文件（`~/.config/implement-spec-split/keys/<provider>`，600 权限）。只认环境变量不行：macOS 上由 launchd 拉起的进程读不到 shell 里设的变量。作者 `~/ops` 里的版本由仓库版取代。

## Considered Options

- **原生 PowerShell 重写，或者支持 WSL**：否决。约 55 个脚本要维护两份；WSL 里的 Orca 和 Windows 版 Orca 又是两套环境。
- **只给 Windows 加分支，mac 保持原来的命令行**：否决。Windows 那条分支只有 train3060 冒烟时才会走到，会悄悄腐烂。
- **仓库只写启动器契约，每台机器自己实现**：否决。分享出去的人第一步就卡在自己写启动器上，而且默认路由要用的启动器是不是满足契约，没有任何测试能守住。

> 2026-12-13 修订（规格 #312，票 #314）：「路径交给非 MSYS 程序（`orca.exe`、原生 node、codex）之前统一经 `cygpath -m` 转换」有一条有界例外——测试夹具 `scripts/testing/fake-orca.sh` 的条目认领（`claim_mkdir`）直接用 node 的 `fs.mkdirSync` 发真 `mkdir(2)`，路径作为 argv 位置参数传入、不经 `platform_native_path`，靠的是 MSYS 对 argv 的路径转换；调用方设 `MSYS_NO_PATHCONV=1` 时不支持（转换被关掉，认领路径落错盘，夹具按 64 响亮失败接住）。不收进共享库的原因是它的复制契约：六个 workflow 测试套件每套件只 `cp` 这一个文件为 `$ORCA_BIN/orca`，必须保持独立单文件、无仓库内依赖。改这条路径的根因同 lock.sh（uutils `mkdir(1)` 对同一路径的并发创建不互斥，lock.sh 侧已由 commit `bb61131` 修过），证据与归档见 `docs/fake-orca-concurrency-2026-12-13.md`。
